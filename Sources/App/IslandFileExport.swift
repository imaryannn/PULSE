import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum IslandExport: String, Sendable {
    case png = "PNG", jpeg = "JPEG", pdf = "PDF", mp3 = "MP3", h264 = "H.264", hevc = "HEVC"
    case resizeJPEG = "Resize JPEG", cropPNG = "Crop PNG", firstPage = "First PDF Page", smallMP4 = "720p MP4", trimMP4 = "Trim Video"
    case imagesPDF = "Images to PDF"
    case extractPDF = "Extract Pages", rotatePDF = "Rotate Pages", splitPDF = "Split PDF"
    case pagesPNG = "PDF to PNG", pagesJPEG = "PDF to JPG"
    var supportsBatchCopies: Bool {
        switch self {
        case .png, .jpeg, .resizeJPEG, .mp3, .h264, .hevc, .smallMP4, .splitPDF, .pagesPNG, .pagesJPEG: return true
        default: return false
        }
    }
    var suffix: String {
        switch self {
        case .png, .cropPNG, .pagesPNG: return "png"
        case .jpeg, .resizeJPEG, .pagesJPEG: return "jpg"
        case .pdf, .imagesPDF, .firstPage, .extractPDF, .rotatePDF, .splitPDF: return "pdf"
        case .mp3: return "mp3"
        case .h264, .hevc, .smallMP4, .trimMP4: return "mp4"
        }
    }
}

enum IslandCrop: String, CaseIterable, Identifiable, Sendable {
    case custom = "Custom", square = "1:1", wide = "16:9", portrait = "4:5"
    var id: Self { self }
    var ratio: Double {
        switch self {
        case .custom, .square: return 1
        case .wide: return 16.0 / 9
        case .portrait: return 4.0 / 5
        }
    }
}

struct IslandImageEdit: Sendable {
    var longEdge = 1600
    var resizePercent: Double? = nil
    var crop = IslandCrop.square
    var position = CGPoint(x: 0.5, y: 0.5)
    var customRect = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
    var pages: [Int] = []
    var turnDegrees = 90
    var trimStart = 0.0
    var trimEnd = 0.0
}

enum IslandFileExport {
    private struct Issue: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static var ffmpeg: URL? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
            .first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    static func run(_ job: IslandExport, _ inputs: [URL], edit: IslandImageEdit = .init()) throws -> URL {
        guard let first = inputs.first, inputs.allSatisfy(\.isFileURL) else { throw Issue("No local file selected") }
        guard inputs.count == 1 || job == .pdf || job == .imagesPDF else {
            throw Issue("Choose a batch action for multiple files")
        }
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("pulse-export-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let isDirectory = job == .splitPDF || ((job == .pagesPNG || job == .pagesJPEG) && Set(edit.pages).count > 1)
        let base = work.appendingPathComponent("result", isDirectory: isDirectory)
        let temp = isDirectory ? base : base.appendingPathExtension(job.suffix)
        if isDirectory { try fm.createDirectory(at: temp, withIntermediateDirectories: false) }
        switch job {
        case .png, .jpeg, .resizeJPEG, .cropPNG: try image(first, to: temp, job: job, edit: edit)
        case .pdf: try merge(inputs, to: temp)
        case .imagesPDF: try imagesToPDF(inputs, to: temp)
        case .firstPage: try extractFirstPage(first, to: temp)
        case .extractPDF, .rotatePDF, .splitPDF, .pagesPNG, .pagesJPEG:
            try editPDF(first, to: temp, job: job, edit: edit, directory: isDirectory)
        case .mp3, .h264, .hevc, .smallMP4, .trimMP4: try media(first, to: temp, job: job, edit: edit)
        }
        let folder = first.deletingLastPathComponent()
        let baseName = job == .pdf ? "Merged" : job == .imagesPDF ? "Images" : first.deletingPathExtension().lastPathComponent
        let stem: String
        switch job {
        case .h264: stem = baseName + " (H.264)"
        case .hevc: stem = baseName + " (HEVC)"
        case .smallMP4: stem = baseName + " (720p)"
        case .trimMP4: stem = baseName + " (Trimmed)"
        case .resizeJPEG: stem = baseName + " (Resized)"
        case .cropPNG: stem = baseName + " (Cropped)"
        case .firstPage: stem = baseName + " (Page 1)"
        case .extractPDF: stem = baseName + " (Selected Pages)"
        case .rotatePDF: stem = baseName + " (Rotated)"
        case .splitPDF: stem = baseName + " (Split Pages)"
        case .pagesPNG, .pagesJPEG: stem = baseName + (isDirectory ? " (\(job.suffix.uppercased()) Pages)" : " (Page \(edit.pages.first ?? 1))")
        default: stem = baseName
        }
        for n in 1...999 {
            let name = n == 1 ? stem : "\(stem) \(n)"
            let entry = folder.appendingPathComponent(name, isDirectory: isDirectory)
            let output = isDirectory ? entry : entry.appendingPathExtension(job.suffix)
            do {
                try fm.copyItem(at: temp, to: output)
                return output
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                continue
            }
        }
        throw Issue("Couldn’t find an unused output name")
    }

    static func dimensions(_ url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation) ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    static func imagePreview(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 1200]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func image(_ url: URL, to output: URL, job: IslandExport, edit: IslandImageEdit) throws {
        let png = job == .png || job == .cropPNG
        let resize = job == .resizeJPEG
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, height <= 80_000_000 / width else {
            throw Issue("Couldn’t read this image or it’s too large")
        }
        guard CGImageSourceGetCount(source) == 1 else { throw Issue("Only still images can be converted") }
        let longest = max(width, height)
        let requested = edit.resizePercent.map { Int((Double(longest) * min(100, max(1, $0)) / 100).rounded()) } ?? edit.longEdge
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceCreateThumbnailWithTransform: true,
                                       kCGImageSourceThumbnailMaxPixelSize: resize ? min(max(1, requested), longest) : longest]
        guard let original = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Issue("Couldn’t decode this image")
        }
        var image = original
        if job == .cropPNG {
            let w = Double(original.width), h = Double(original.height)
            let bounds = CGRect(x: 0, y: 0, width: w, height: h)
            let rect: CGRect
            if edit.crop == .custom {
                let selected = edit.customRect.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                guard !selected.isNull, !selected.isEmpty else { throw Issue("Choose an area to crop") }
                rect = CGRect(x: selected.minX * w, y: selected.minY * h,
                              width: selected.width * w, height: selected.height * h).integral.intersection(bounds)
            } else {
                let cropW = max(1, floor(min(w, h * edit.crop.ratio)))
                let cropH = max(1, floor(min(h, w / edit.crop.ratio)))
                let x = floor((w - cropW) * min(1, max(0, edit.position.x)))
                let y = floor((h - cropH) * min(1, max(0, edit.position.y)))
                rect = CGRect(x: x, y: y, width: cropW, height: cropH)
            }
            guard let cropped = original.cropping(to: rect) else {
                throw Issue("Couldn’t crop this image")
            }
            image = cropped
        }
        if !png, let ctx = CGContext(data: nil, width: original.width, height: original.height,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            let area = CGRect(x: 0, y: 0, width: original.width, height: original.height)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(area)
            ctx.draw(original, in: area)
            if let flattened = ctx.makeImage() { image = flattened }
        }
        let uti = png ? UTType.png.identifier : UTType.jpeg.identifier
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, uti as CFString, 1, nil) else {
            throw Issue("Couldn’t create the image copy")
        }
        let properties: [CFString: Any] = png ? [:] : [kCGImageDestinationLossyCompressionQuality: resize ? 0.78 : 0.92]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Issue("Couldn’t save the image copy") }
    }

    private static func imagesToPDF(_ files: [URL], to output: URL) throws {
        guard !files.isEmpty, let context = CGContext(output as CFURL, mediaBox: nil, nil) else {
            throw Issue("Couldn’t create the PDF")
        }
        defer { context.closePDF() }
        for file in files {
            try autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      CGImageSourceGetCount(source) == 1,
                      let size = dimensions(file), size.width > 0, size.height > 0,
                      size.width * size.height <= 80_000_000 else {
                    throw Issue("Can’t read \(file.lastPathComponent) as a still image")
                }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height)
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    throw Issue("Couldn’t decode \(file.lastPathComponent)")
                }
                let scale = min(1, 1440.0 / Double(max(image.width, image.height)))
                var bounds = CGRect(x: 0, y: 0, width: Double(image.width) * scale, height: Double(image.height) * scale)
                let box = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
                context.beginPDFPage([kCGPDFContextMediaBox: box] as CFDictionary)
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(bounds)
                context.draw(image, in: bounds)
                context.endPDFPage()
            }
        }
    }

    static func runBatchCopy(_ job: IslandExport, file: URL, edit: IslandImageEdit) throws -> URL {
        guard job.supportsBatchCopies else { throw Issue("Unsupported batch action") }
        var settings = edit
        if job == .pagesPNG || job == .pagesJPEG {
            guard let count = pdfPageCount(file) else { throw Issue("Can’t read this PDF") }
            settings.pages = Array(1...count)
        }
        return try run(job, [file], edit: settings)
    }

    private static func merge(_ files: [URL], to output: URL) throws {
        guard files.count > 1 else { throw Issue("Drop two or more PDFs to merge") }
        let merged = PDFDocument()
        for file in files {
            guard let input = PDFDocument(url: file), !input.isLocked, input.pageCount > 0 else {
                throw Issue("Can’t merge a locked or unreadable PDF")
            }
            for index in 0..<input.pageCount {
                guard let page = input.page(at: index)?.copy() as? PDFPage else {
                    throw Issue("Couldn’t copy a page; no output was saved")
                }
                merged.insert(page, at: merged.pageCount)
            }
        }
        guard merged.pageCount > 0, merged.write(to: output) else { throw Issue("Couldn’t save the merged PDF") }
    }

    static func pdfPageCount(_ file: URL) -> Int? {
        guard let document = PDFDocument(url: file), !document.isLocked, document.pageCount > 0 else { return nil }
        return document.pageCount
    }

    private static func editPDF(_ file: URL, to output: URL, job: IslandExport,
                                edit: IslandImageEdit, directory: Bool) throws {
        guard let source = PDFDocument(url: file), !source.isLocked, source.pageCount > 0 else {
            throw Issue("Can’t read this PDF")
        }
        let picks = Array(Set(edit.pages)).sorted()
        guard job == .splitPDF || (!picks.isEmpty && picks.allSatisfy({ $0 > 0 && $0 <= source.pageCount })) else {
            throw Issue("Select valid pages first")
        }
        func page(_ n: Int) throws -> PDFPage {
            guard let page = source.page(at: n - 1)?.copy() as? PDFPage else { throw Issue("Couldn’t read page \(n)") }
            return page
        }
        func name(_ n: Int, _ suffix: String) -> URL {
            output.appendingPathComponent(String(format: "Page %04d", n)).appendingPathExtension(suffix)
        }
        switch job {
        case .extractPDF, .rotatePDF:
            let result = PDFDocument()
            let selected = Set(picks)
            for n in (job == .rotatePDF ? Array(1...source.pageCount) : picks) {
                let copy = try page(n)
                if job == .rotatePDF && selected.contains(n) {
                    let turn = edit.turnDegrees < 0 ? -90 : 90
                    copy.rotation = ((copy.rotation + turn) % 360 + 360) % 360
                }
                result.insert(copy, at: result.pageCount)
            }
            guard result.write(to: output) else { throw Issue("Couldn’t save a PDF copy") }
        case .splitPDF:
            for n in 1...source.pageCount {
                let result = PDFDocument()
                result.insert(try page(n), at: 0)
                guard result.write(to: name(n, "pdf")) else { throw Issue("Couldn’t save page \(n)") }
            }
        case .pagesPNG, .pagesJPEG:
            let png = job == .pagesPNG
            for n in picks {
                guard let pdfPage = source.page(at: n - 1) else { throw Issue("Couldn’t read page \(n)") }
                let bounds = pdfPage.bounds(for: .cropBox)
                let longest = max(bounds.width, bounds.height)
                guard longest.isFinite, longest > 0, min(bounds.width, bounds.height) > 0 else {
                    throw Issue("Page \(n) has invalid dimensions")
                }
                let scale = min(2, 3200 / longest)
                let perPageSize = CGSize(width: max(1, (bounds.width * scale).rounded()),
                                         height: max(1, (bounds.height * scale).rounded()))
                let thumb = pdfPage.thumbnail(of: perPageSize, for: .cropBox)
                guard let tiff = thumb.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
                      let data = bitmap.representation(using: png ? .png : .jpeg,
                                                       properties: png ? [:] : [.compressionFactor: 0.92]) else {
                    throw Issue("Couldn’t render page \(n)")
                }
                try data.write(to: directory ? name(n, job.suffix) : output, options: .withoutOverwriting)
            }
        default: throw Issue("Unsupported PDF action")
        }
    }

    private static func extractFirstPage(_ file: URL, to output: URL) throws {
        guard let document = PDFDocument(url: file), !document.isLocked,
              let page = document.page(at: 0)?.copy() as? PDFPage else {
            throw Issue("Can’t read the first page of this PDF")
        }
        let result = PDFDocument()
        result.insert(page, at: 0)
        guard result.write(to: output) else { throw Issue("Couldn’t save the PDF preview page") }
    }

    private static func media(_ file: URL, to output: URL, job: IslandExport, edit: IslandImageEdit) throws {
        guard let ffmpeg else { throw Issue("Video and audio actions require FFmpeg") }
        let process = Process()
        process.executableURL = ffmpeg
        var args = ["-nostdin", "-hide_banner", "-v", "error", "-protocol_whitelist", "file,pipe"]
        if job == .trimMP4 {
            guard edit.trimStart.isFinite, edit.trimEnd.isFinite, edit.trimStart >= 0,
                  edit.trimEnd - edit.trimStart >= 0.035 else { throw Issue("Choose a valid start and end") }
            args += ["-ss", String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), edit.trimStart)]
        }
        args += ["-i", file.path]
        if job == .trimMP4 {
            args += ["-t", String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), edit.trimEnd - edit.trimStart)]
        }
        if job == .mp3 {
            args += ["-map", "0:a:0", "-vn", "-codec:a", "libmp3lame", "-q:a", "2"]
        } else {
            let scale = job == .smallMP4 ? "scale=-2:'max(2,trunc(min(720,ih)/2)*2)',pad=ceil(iw/2)*2:ceil(ih/2)*2" :
                "pad=ceil(iw/2)*2:ceil(ih/2)*2"
            args += ["-map", "0:v:0", "-map", "0:a?", "-vf", scale,
                     "-codec:v", job == .hevc ? "libx265" : "libx264", "-preset", "fast",
                     "-crf", job == .smallMP4 ? "26" : job == .hevc ? "24" : "20",
                     "-pix_fmt", "yuv420p", "-codec:a", "aac", "-b:a", job == .smallMP4 ? "128k" : "192k", "-movflags", "+faststart"]
            if job == .hevc { args += ["-tag:v", "hvc1"] }
        }
        process.arguments = args + ["-n", output.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Issue(job == .mp3 ? "No audio track, or MP3 export failed" : "Couldn’t export this video")
        }
    }
}
