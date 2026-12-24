import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

struct IslandUploadSpec: Sendable {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case jpeg = "JPEG", png = "PNG"
        var id: Self { self }
        var suffix: String { self == .jpeg ? "jpg" : "png" }
        var type: UTType { self == .jpeg ? .jpeg : .png }
    }

    enum Framing: String, CaseIterable, Identifiable, Sendable {
        case crop = "Crop", pad = "Pad"
        var id: Self { self }
    }

    var maximumBytes: Int
    var format: Format = .jpeg
    var width: Int? = nil
    var height: Int? = nil
    var framing: Framing = .crop
    var allowRasterPDF = false

    var isValid: Bool {
        guard (1...500_000_000).contains(maximumBytes) else { return false }
        switch (width, height) {
        case (nil, nil): return true
        case let (w?, h?): return (1...10_000).contains(w) && (1...10_000).contains(h) && w <= 24_000_000 / h
        default: return false
        }
    }
}

struct IslandUploadResult: Sendable {
    let url: URL
    let bytes: Int
    let rasterizedPDF: Bool
}

enum IslandUploadFit {
    private struct Issue: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func byteCount(_ file: URL) -> Int? {
        guard let values = try? FileManager.default.attributesOfItem(atPath: file.path),
              values[.type] as? FileAttributeType == .typeRegular else { return nil }
        return (values[.size] as? NSNumber)?.intValue
    }

    static func run(_ file: URL, spec: IslandUploadSpec) throws -> IslandUploadResult {
        guard spec.isValid, file.isFileURL, let bytes = byteCount(file) else {
            throw Issue("Choose a valid file, limit and dimensions")
        }
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("pulse-fit-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }

        let type = UTType(filenameExtension: file.pathExtension)
        let suffix: String
        let temp: URL
        var rasterizedPDF = false
        if type?.conforms(to: .pdf) == true {
            suffix = "pdf"
            temp = scratch.appendingPathComponent("result.pdf")
            guard let pdf = PDFDocument(url: file), !pdf.isLocked, pdf.pageCount > 0 else {
                throw Issue("Can’t read a locked or invalid PDF")
            }
            if bytes <= spec.maximumBytes {
                try fm.copyItem(at: file, to: temp)
            } else {
                guard !pdf.isEncrypted, let document = CGPDFDocument(file as CFURL), document.allowsCopying else {
                    throw Issue("Protected PDFs cannot be recompressed")
                }
                guard pdf.pageCount <= 150 else {
                    throw Issue("PDF is too long to safely compress; split it first")
                }
                for index in 0..<pdf.pageCount {
                    guard let page = pdf.page(at: index), page.annotations.allSatisfy({ $0.type == "Link" }) else {
                        throw Issue("PDF has forms or annotations that may be lost. Use a larger limit or flatten a copy first.")
                    }
                }
                let nativeFit = pdf.write(to: temp, withOptions: [
                    .saveImagesAsJPEGOption: true,
                    .optimizeImagesForScreenOption: true
                ]) && (byteCount(temp) ?? Int.max) <= spec.maximumBytes &&
                    preservesPDFContent(pdf, copy: PDFDocument(url: temp))
                if !nativeFit {
                    guard spec.allowRasterPDF else {
                        throw Issue("Can’t reach the limit while retaining PDF text and links. Allow image-only copies or choose a larger limit.")
                    }
                    guard let data = try fitPDF(document, maximumBytes: spec.maximumBytes) else {
                        throw Issue("Can’t reach this limit at a usable PDF resolution. Try a larger limit or split the PDF.")
                    }
                    try data.write(to: temp, options: .atomic)
                    rasterizedPDF = true
                    guard PDFDocument(url: temp)?.pageCount == pdf.pageCount else {
                        throw Issue("Couldn’t verify every page of the PDF copy")
                    }
                }
            }
        } else if type?.conforms(to: .image) == true {
            suffix = spec.format.suffix
            temp = scratch.appendingPathComponent("result." + suffix)
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) == 1,
                  let size = IslandFileExport.dimensions(file), size.width > 0, size.height > 0,
                  size.width * size.height <= 80_000_000 else {
                throw Issue("Choose a readable still image below 80 megapixels")
            }
            if spec.width == nil && bytes <= spec.maximumBytes && (CGImageSourceGetType(source) as String?) == spec.format.type.identifier {
                try fm.copyItem(at: file, to: temp)
            } else {
                guard let data = fitImage(source, size: size, spec: spec) else {
                    throw Issue(spec.width != nil ? "This image can’t fit the limit at those exact dimensions. Try JPEG, a larger limit or smaller dimensions." :
                                "Can’t reach this size limit. Try a larger limit or JPEG.")
                }
                try data.write(to: temp)
            }
            if let width = spec.width, let height = spec.height {
                guard IslandFileExport.dimensions(temp) == CGSize(width: width, height: height) else {
                    throw Issue("Couldn’t verify the requested pixel dimensions")
                }
            }
        } else {
            throw Issue("Fit My Upload supports still images and PDFs")
        }

        guard let finalBytes = byteCount(temp), finalBytes <= spec.maximumBytes, finalBytes > 0 else {
            throw Issue("No copy saved: the result did not meet your size limit")
        }
        let originalName = file.deletingPathExtension().lastPathComponent + " (Upload)"
        for index in 1...999 {
            let name = index == 1 ? originalName : originalName + " " + String(index)
            let destination = file.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(suffix)
            do {
                try fm.copyItem(at: temp, to: destination)
                guard let actual = byteCount(destination), actual == finalBytes, actual <= spec.maximumBytes else {
                    try? fm.removeItem(at: destination)
                    throw Issue("Saved copy could not be verified")
                }
                return IslandUploadResult(url: destination, bytes: actual, rasterizedPDF: rasterizedPDF)
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                continue
            }
        }
        throw Issue("Couldn’t find a free name for the upload copy")
    }

    private static func encode(_ image: CGImage, type: UTType, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        let props: [CFString: Any] = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
        CGImageDestinationAddImage(destination, image, props as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func render(_ image: CGImage, width: Int, height: Int, spec: IslandUploadSpec) -> CGImage? {
        let alpha = spec.format == .png
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue) else { return nil }
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        if alpha { ctx.clear(canvas) }
        else { ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(canvas) }
        let sx = CGFloat(width) / CGFloat(image.width), sy = CGFloat(height) / CGFloat(image.height)
        let scale = spec.framing == .crop ? max(sx, sy) : min(sx, sy)
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h))
        return ctx.makeImage()
    }

    private static func fitImage(_ source: CGImageSource, size: CGSize, spec: IslandUploadSpec) -> Data? {
        let maxEdge = max(size.width, size.height)
        let decodeEdge = min(maxEdge, 6000)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: decodeEdge
        ]
        guard let sourceImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let scales: [Double] = spec.width == nil ? [1, 0.85, 0.7, 0.55, 0.4, 0.28, 0.18, 0.1, 0.05, 0.02, 0.005, 0] : [1]
        for scale in scales {
            let width = spec.width ?? max(1, Int((Double(sourceImage.width) * scale).rounded()))
            let height = spec.height ?? max(1, Int((Double(sourceImage.height) * scale).rounded()))
            let candidate: Data? = autoreleasepool {
                guard let image = render(sourceImage, width: width, height: height, spec: spec) else { return nil }
                if spec.format == .png {
                    guard let data = encode(image, type: .png, quality: 1), data.count <= spec.maximumBytes else { return nil }
                    return data
                }
                if let high = encode(image, type: .jpeg, quality: 0.95), high.count <= spec.maximumBytes { return high }
                var lo = spec.width == nil && scale > 0 ? 0.32 : 0.02
                var hi = 0.95
                guard var best = encode(image, type: .jpeg, quality: lo), best.count <= spec.maximumBytes else { return nil }
                for _ in 0..<6 {
                    let middle = (lo + hi) / 2
                    if let data = encode(image, type: .jpeg, quality: middle), data.count <= spec.maximumBytes {
                        best = data
                        lo = middle
                    } else { hi = middle }
                }
                return best
            }
            if let candidate { return candidate }
        }
        return nil
    }

    private static func preservesPDFContent(_ original: PDFDocument, copy: PDFDocument?) -> Bool {
        guard let copy, copy.pageCount == original.pageCount else { return false }
        for i in 0..<original.pageCount {
            guard let before = original.page(at: i), let after = copy.page(at: i) else { return false }
            if (before.string ?? "") != (after.string ?? "") || before.annotations.count != after.annotations.count {
                return false
            }
            let a = before.bounds(for: .cropBox).size, b = after.bounds(for: .cropBox).size
            if abs(a.width - b.width) > 0.1 || abs(a.height - b.height) > 0.1 { return false }
            func linkPage(_ annotation: PDFAnnotation, in document: PDFDocument) -> Int? {
                guard let page = annotation.destination?.page else { return nil }
                return document.index(for: page)
            }
            for (oldAnnotation, newAnnotation) in zip(before.annotations, after.annotations) {
                if oldAnnotation.type != newAnnotation.type || oldAnnotation.url != newAnnotation.url ||
                    linkPage(oldAnnotation, in: original) != linkPage(newAnnotation, in: copy) {
                    return false
                }
            }
        }
        return true
    }

    private static func fitPDF(_ document: CGPDFDocument, maximumBytes: Int) throws -> Data? {
        let presets: [(Int, Double)] = [(2000, 0.86), (1650, 0.77), (1350, 0.69), (1080, 0.60),
                                        (820, 0.51), (620, 0.43), (460, 0.34), (360, 0.25)]
        for (edge, quality) in presets {
            if let candidate = try rasterPDF(document, maxEdge: edge, quality: quality, limit: maximumBytes) {
                return candidate
            }
        }
        return nil
    }

    private static func rasterPDF(_ document: CGPDFDocument, maxEdge: Int, quality: Double, limit: Int) throws -> Data? {
        var data = Data("%PDF-1.4\n".utf8)
        data.append(contentsOf: [0x25, 0xe2, 0xe3, 0xcf, 0xd3, 0x0a])
        var offsets: [Int] = [0]
        func write(_ value: String) { data.append(Data(value.utf8)) }
        func begin(_ id: Int) {
            offsets.append(data.count)
            write("\(id) 0 obj\n")
        }
        func end() { write("\nendobj\n") }
        func number(_ value: CGFloat) -> String {
            String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
        }
        let pages = document.numberOfPages
        begin(1); write("<< /Type /Catalog /Pages 2 0 R >>"); end()
        begin(2)
        let kids = (0..<pages).map { "\(3 + $0 * 3) 0 R" }.joined(separator: " ")
        write("<< /Type /Pages /Count \(pages) /Kids [\(kids)] >>"); end()

        for index in 0..<pages {
            guard let page = document.page(at: index + 1) else { throw Issue("Couldn’t read PDF page \(index + 1)") }
            let box = page.getBoxRect(.cropBox)
            let rotated = abs(page.rotationAngle) % 180 == 90
            let w = rotated ? box.height : box.width, h = rotated ? box.width : box.height
            guard w.isFinite, h.isFinite, w > 0, h > 0, max(w, h) <= 100_000 else {
                throw Issue("Invalid dimensions for PDF page \(index + 1)")
            }
            let scale = min(CGFloat(maxEdge) / max(w, h), 2.5)
            let pixelW = max(1, Int((w * scale).rounded())), pixelH = max(1, Int((h * scale).rounded()))
            let jpeg: Data? = autoreleasepool {
                guard let ctx = CGContext(data: nil, width: pixelW, height: pixelH, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                let target = CGRect(x: 0, y: 0, width: pixelW, height: pixelH)
                ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(target)
                ctx.concatenate(page.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true))
                ctx.drawPDFPage(page)
                guard let image = ctx.makeImage() else { return nil }
                return encode(image, type: .jpeg, quality: quality)
            }
            guard let jpeg else { throw Issue("Couldn’t render PDF page \(index + 1)") }
            guard data.count + jpeg.count < limit else { return nil }
            let id = 3 + index * 3
            begin(id)
            write("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(number(w)) \(number(h))] /Resources << /XObject << /Im0 \(id + 2) 0 R >> >> /Contents \(id + 1) 0 R >>")
            end()
            let content = "q\n\(number(w)) 0 0 \(number(h)) 0 0 cm\n/Im0 Do\nQ\n"
            begin(id + 1)
            write("<< /Length \(content.utf8.count) >>\nstream\n\(content)endstream"); end()
            begin(id + 2)
            write("<< /Type /XObject /Subtype /Image /Width \(pixelW) /Height \(pixelH) /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length \(jpeg.count) >>\nstream\n")
            data.append(jpeg)
            write("\nendstream"); end()
            guard data.count < limit else { return nil }
        }
        let xref = data.count
        write("xref\n0 \(offsets.count)\n0000000000 65535 f \n")
        for offset in offsets.dropFirst() {
            write(String(format: "%010lld 00000 n \n", Int64(offset)))
        }
        write("trailer\n<< /Size \(offsets.count) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n")
        return data.count <= limit ? data : nil
    }
}
