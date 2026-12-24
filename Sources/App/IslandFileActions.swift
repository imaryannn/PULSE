import AppKit
import AVFoundation
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class IslandFileActions: ObservableObject {
    enum Phase: Equatable { case target, preparing, ready, preview, info, resize, crop, pdfPages, mergeOrder, fileList, trim, fitUpload, exporting, failed }
    enum Kind: String, CaseIterable, Identifiable {
        case images = "Images", pdfs = "PDFs", movies = "Videos", other = "Other files"
        var id: Self { self }
        var icon: String {
            switch self { case .images: "photo"; case .pdfs: "doc.richtext"; case .movies: "film"; case .other: "doc" }
        }
        static func of(_ file: URL) -> Kind {
            guard let type = UTType(filenameExtension: file.pathExtension) else { return .other }
            if type.conforms(to: .pdf) { return .pdfs }
            if type.conforms(to: .image) { return .images }
            if type.conforms(to: .movie) { return .movies }
            return .other
        }
    }

    @Published private(set) var phase = Phase.target
    @Published private(set) var files: [URL] = []
    @Published private(set) var allFiles: [URL] = []
    @Published private(set) var outputs: [URL] = []
    @Published private(set) var failures: [String] = []
    @Published private(set) var exportProgress = ""
    @Published private(set) var fittedSizes: [URL: Int] = [:]
    @Published private(set) var rasterizedUploads: Set<URL> = []
    @Published var uploadLimit = "500"
    @Published var uploadUnit = UploadUnit.kb
    @Published var uploadFormat = IslandUploadSpec.Format.jpeg
    @Published var uploadExactPixels = false { didSet { if phase == .fitUpload { resizing?() } } }
    @Published var uploadWidth = ""
    @Published var uploadHeight = ""
    @Published var uploadFraming = IslandUploadSpec.Framing.crop
    @Published var uploadAllowRasterPDF = false

    enum UploadUnit: String, CaseIterable, Identifiable {
        case kb = "KB", mb = "MB"
        var id: Self { self }
        var multiplier: Double { self == .kb ? 1000 : 1_000_000 }
    }

    var canFitUpload: Bool { allImages || canCollectPDFs }
    var uploadSpec: IslandUploadSpec? {
        guard canFitUpload, let value = Double(uploadLimit.trimmingCharacters(in: .whitespacesAndNewlines)),
              value.isFinite, value > 0, value * uploadUnit.multiplier <= 500_000_000 else { return nil }
        var spec = IslandUploadSpec(maximumBytes: Int((value * uploadUnit.multiplier).rounded(.down)), format: uploadFormat)
        if allImages && uploadExactPixels {
            guard let width = Int(uploadWidth), let height = Int(uploadHeight) else { return nil }
            spec.width = width
            spec.height = height
            spec.framing = uploadFraming
        }
        spec.allowRasterPDF = canCollectPDFs && uploadAllowRasterPDF
        return spec.isValid ? spec : nil
    }
    var uploadInputSummary: String {
        if batch { return "Limit applies to each of \(files.count) files" }
        guard let primary, let bytes = IslandUploadFit.byteCount(primary) else { return "Choose a maximum file size" }
        return "Original: " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    func showFitUpload() {
        guard canFitUpload else { return }
        feedback = ""
        set(.fitUpload)
    }
    func chooseUploadLimit(_ value: String, unit: UploadUnit) {
        uploadLimit = value
        uploadUnit = unit
    }
    func saveFitUpload() {
        guard !isConverting, let spec = uploadSpec, !files.isEmpty else { return }
        let inputs = files
        clearResults()
        let token = UUID()
        exportToken = token
        set(.exporting)
        Task { @MainActor [weak self] in
            guard let self else { return }
            for (index, file) in inputs.enumerated() {
                guard self.exportToken == token else { return }
                self.exportProgress = inputs.count > 1 ? "Fitting \(index + 1) of \(inputs.count)…" : "Fitting under your limit…"
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try IslandUploadFit.run(file, spec: spec) }
                }.value
                guard self.exportToken == token else { return }
                switch result {
                case .success(let fitted):
                    self.outputs.append(fitted.url)
                    self.fittedSizes[fitted.url] = fitted.bytes
                    if fitted.rasterizedPDF { self.rasterizedUploads.insert(fitted.url) }
                case .failure(let error):
                    self.failures.append("\(file.lastPathComponent): \(error.localizedDescription)")
                }
            }
            if inputs.count == 1, let failure = self.failures.first {
                self.failures = []
                self.feedback = failure
                self.set(.fitUpload)
                return
            }
            self.output = self.outputs.count == 1 ? self.outputs.first : nil
            if inputs.count == 1, let output = self.output, let bytes = self.fittedSizes[output] {
                self.feedback = "\(bytes.formatted()) / \(spec.maximumBytes.formatted()) bytes · fits" +
                    (self.rasterizedUploads.contains(output) ? " · image-only PDF" : "")
            } else {
                self.feedback = "\(self.outputs.count) fit · \(self.failures.count) failed · max \(spec.maximumBytes.formatted()) bytes"
            }
            self.set(.ready)
        }
    }
    private var exportToken = UUID()
    var scoped: Bool { files.count < allFiles.count }
    var groups: [Kind] { Kind.allCases.filter { kind in files.contains { Kind.of($0) == kind } } }
    func count(_ kind: Kind) -> Int { files.filter { Kind.of($0) == kind }.count }
    var allImages: Bool { groups == [.images] }
    var allMovies: Bool { groups == [.movies] }
    var hasResults: Bool { !outputs.isEmpty || !failures.isEmpty }
    var canOrder: Bool { canCollectPDFs || allImages }
    var orderImages: Bool { allImages }
    var batch: Bool { files.count > 1 }
    private func unique(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter(\.isFileURL).map(\.standardizedFileURL).filter { seen.insert($0).inserted }
    }
    private func clearResults() {
        outputs = []
        fittedSizes = [:]
        rasterizedUploads = []
        failures = []
        output = nil
        exportProgress = ""
        feedback = ""
    }
    private func activate(_ urls: [URL]) {
        trimPreview?.cancel()
        filmstripTask?.cancel()
        thumbnail = nil
        cropImage = nil
        clearResults()
        files = urls
        set(urls.isEmpty ? .failed : .ready)
    }
    func selectGroup(_ kind: Kind) { activate(allFiles.filter { Kind.of($0) == kind }) }
    func selectFile(_ file: URL) { guard allFiles.contains(file) else { return }; activate([file]) }
    func showAllFiles() { activate(allFiles) }
    func showFileList() { feedback = ""; set(.fileList) }
    func removeFile(_ file: URL) {
        allFiles.removeAll { $0 == file }
        files.removeAll { $0 == file }
        if files.isEmpty { activate(allFiles) }
        else { set(.fileList) }
    }
    @Published private(set) var thumbnail: NSImage?
    @Published private(set) var feedback = ""
    @Published private(set) var compact = false
    @Published private(set) var output: URL?
    var resizing: (() -> Void)?
    var isConverting: Bool { phase == .exporting }
    var canCollectPDFs: Bool { !files.isEmpty && files.allSatisfy { type($0)?.conforms(to: .pdf) == true } }
    var canMerge: Bool { files.count > 1 && canCollectPDFs }
    var isPDF: Bool { files.count == 1 && primary.map { type($0)?.conforms(to: .pdf) == true } == true }
    var isImage: Bool { files.count == 1 && primary.map { type($0)?.conforms(to: .image) == true } == true }
    var isMovie: Bool { files.count == 1 && primary.map { type($0)?.conforms(to: .movie) == true } == true }

    var expandedHeight: CGFloat {
        switch phase {
        case .target, .preparing, .exporting, .failed: return 48
        case .ready:
            if hasResults && (outputs.count > 1 || !failures.isEmpty) { return 266 + (scoped ? 26 : 0) }
            if batch { return (groups.count > 1 ? 266 : 250) + (scoped ? 26 : 0) + (canFitUpload && !hasResults ? 48 : 0) }
            return (isPDF ? 222 : canPreview || isMovie ? 180 : 136) + (scoped ? 30 : 0) + (canFitUpload && !hasResults ? 48 : 0)
        case .fileList: return 258
        case .fitUpload: return (allImages ? (uploadExactPixels ? 365 : 285) : 295) + (feedback.isEmpty ? 0 : 24)
        case .info: return 112
        case .resize: return 178
        case .crop: return 400
        case .mergeOrder: return 220
        case .pdfPages: return 259
        case .trim: return 341
        case .preview: return 238
        }
    }

    private func type(_ file: URL) -> UTType? { UTType(filenameExtension: file.pathExtension) }

    func setCompact(_ value: Bool) {
        guard compact != value else { return }
        compact = value
        resizing?()
    }

    @Published var resizePercent: Double = 50
    @Published private(set) var imageSize: CGSize?
    @Published var cropRatio = IslandCrop.custom
    @Published var customCrop = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
    @Published var cropPosition = CGPoint(x: 0.5, y: 0.5)
    @Published private(set) var cropImage: CGImage?

    var resizedSize: CGSize? {
        guard let size = imageSize, size.width > 0, size.height > 0 else { return nil }
        let maxEdge = max(size.width, size.height)
        let scale = max(1, (maxEdge * resizePercent / 100).rounded()) / maxEdge
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
    }

    func chooseLongEdge(_ pixels: Int) {
        guard let size = imageSize else { return }
        resizePercent = min(100, max(1, 100 * Double(pixels) / max(size.width, size.height)))
    }

    func showResize() {
        guard allImages, let file = primary else { return }
        feedback = ""
        imageSize = IslandFileExport.dimensions(file)
        if batch { resizePercent = 50 } else { chooseLongEdge(1600) }
        set(.resize)
    }

    func showCrop() {
        guard isImage, let file = primary else { return }
        feedback = ""
        cropRatio = .custom
        resetCropFrame()
        cropImage = nil
        set(.crop)
        Task { @MainActor [weak self] in
            let image = await Task.detached(priority: .userInitiated) { IslandFileExport.imagePreview(file) }.value
            guard let self, self.phase == .crop, self.primary == file else { return }
            self.cropImage = image
            if image == nil { self.feedback = "Couldn’t open image" }
        }
    }

    func chooseCropRatio(_ ratio: IslandCrop) {
        guard cropRatio != ratio else { return }
        cropRatio = ratio
        if ratio != .custom { cropPosition = CGPoint(x: 0.5, y: 0.5) }
    }

    func resetCropFrame() {
        cropPosition = CGPoint(x: 0.5, y: 0.5)
        customCrop = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
    }

    func saveResize() {
        if batch {
            export(.resizeJPEG, edit: IslandImageEdit(resizePercent: resizePercent))
        } else if let size = resizedSize {
            export(.resizeJPEG, edit: IslandImageEdit(longEdge: Int(max(size.width, size.height))))
        }
    }

    func saveCrop() {
        guard cropImage != nil else { return }
        export(.cropPNG, edit: IslandImageEdit(crop: cropRatio, position: cropPosition, customRect: customCrop))
    }

    func showInfo() { feedback = ""; set(.info) }
    func editOriginalAgain() { clearResults(); set(.ready) }

    var detailLines: [String] {
        guard let file = output ?? primary else { return [] }
        if files.count > 1, output == nil { return ["\(files.count) selected files"] }
        let details = try? file.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        var lines = [details?.isDirectory == true ? "Folder" : (type(file)?.localizedDescription ?? "File")]
        if let bytes = details?.fileSize, details?.isDirectory != true {
            lines.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        }
        return lines
    }

    func copyOutput() {
        guard !outputs.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        feedback = board.writeObjects(outputs.map { $0 as NSURL }) ? "Copies ready to paste" : "Couldn’t copy files"
    }
    @Published private(set) var videoDuration = 0.0
    @Published private(set) var trimStart = 0.0
    @Published private(set) var trimEnd = 0.0
    @Published private(set) var videoFrame: CGImage?
    @Published private(set) var trimFrames = Array<CGImage?>(repeating: nil, count: 9)
    @Published private(set) var checkingVideo = false
    private var trimPreview: Task<Void, Never>?
    private var filmstripTask: Task<Void, Never>?

    func showTrim() {
        guard isMovie, let file = primary else { return }
        trimPreview?.cancel()
        filmstripTask?.cancel()
        trimFrames = Array(repeating: nil, count: 9)
        videoDuration = 0
        trimStart = 0
        trimEnd = 0
        videoFrame = nil
        feedback = ""
        checkingVideo = true
        set(.trim)
        Task { @MainActor [weak self] in
            let duration = try? await AVURLAsset(url: file).load(.duration).seconds
            guard let self, self.phase == .trim, self.primary == file else { return }
            self.checkingVideo = false
            guard let duration, duration.isFinite, duration >= 0.04 else {
                self.feedback = "Can’t read the duration of this video"
                return
            }
            self.videoDuration = duration
            self.trimEnd = duration
            self.requestFrame(at: 0)
            self.loadFilmstrip(for: file, duration: duration)
        }
    }

    func updateTrimStart(_ value: Double) {
        let minimum = min(0.10, videoDuration)
        trimStart = max(0, min(value, trimEnd - minimum))
        requestFrame(at: trimStart)
    }

    func updateTrimEnd(_ value: Double) {
        let minimum = min(0.10, videoDuration)
        trimEnd = min(videoDuration, max(value, trimStart + minimum))
        requestFrame(at: trimEnd)
    }

    func moveTrimSelection(start: Double, end: Double, delta: Double) {
        let length = end - start
        guard videoDuration > 0, length > 0 else { return }
        trimStart = min(max(0, videoDuration - length), max(0, start + delta))
        trimEnd = trimStart + length
        requestFrame(at: trimStart)
    }

    func scrubTrim(at time: Double) { requestFrame(at: max(0, min(videoDuration, time))) }

    private func loadFilmstrip(for file: URL, duration: Double) {
        let count = trimFrames.count
        filmstripTask = Task { @MainActor [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 180, height: 120)
            let tolerance = CMTime(seconds: min(0.25, duration / 30), preferredTimescale: 600)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            for i in 0..<count {
                guard !Task.isCancelled, self?.phase == .trim, self?.primary == file else { return }
                let step = duration / Double(count)
                let seconds = (Double(i) + 0.5) * step
                let result = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
                guard !Task.isCancelled, let self, self.phase == .trim, self.primary == file else { return }
                if let result { self.trimFrames[i] = result.image }
            }
        }
    }

    func resetTrim() {
        trimStart = 0
        trimEnd = videoDuration
        requestFrame(at: 0)
    }

    func saveTrim() {
        guard videoDuration > 0 else { return }
        export(.trimMP4, edit: IslandImageEdit(trimStart: trimStart, trimEnd: trimEnd))
    }

    private func requestFrame(at time: Double) {
        guard let file = primary else { return }
        trimPreview?.cancel()
        let seconds = min(max(0, videoDuration - 0.045), time)
        trimPreview = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard !Task.isCancelled else { return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 560, height: 360)
            let near = CMTime(seconds: 0.10, preferredTimescale: 600)
            generator.requestedTimeToleranceBefore = near
            generator.requestedTimeToleranceAfter = near
            let result = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
            guard let self, !Task.isCancelled, self.phase == .trim, self.primary == file else { return }
            if let result { self.videoFrame = result.image }
        }
    }

    @Published private(set) var pdfJob = IslandExport.extractPDF
    @Published private(set) var pdfCount: Int?
    @Published private(set) var selectedPages: Set<Int> = []
    @Published var rotateLeft = false

    func showMergeOrder() { guard canOrder else { return }; feedback = ""; set(.mergeOrder) }

    func showPDFPages(for job: IslandExport) {
        guard isPDF, let file = primary else { return }
        pdfJob = job
        pdfCount = nil
        selectedPages = []
        rotateLeft = false
        feedback = ""
        set(.pdfPages)
        Task { @MainActor [weak self] in
            let count = await Task.detached(priority: .userInitiated) { IslandFileExport.pdfPageCount(file) }.value
            guard let self, self.phase == .pdfPages, self.primary == file else { return }
            self.pdfCount = count
            if count == nil { self.feedback = "Can’t read a locked or invalid PDF" }
            else if job == .splitPDF { self.selectedPages = Set(1...(count ?? 1)) }
            else { self.selectedPages = [1] }
        }
    }

    func togglePage(_ page: Int) {
        if !selectedPages.insert(page).inserted { selectedPages.remove(page) }
    }

    func selectAllPDFPages() {
        if let pdfCount { selectedPages = Set(1...pdfCount) }
    }

    func clearPDFPages() { selectedPages = [] }

    func savePDFPages() {
        guard pdfCount != nil, pdfJob == .splitPDF || !selectedPages.isEmpty else { return }
        export(pdfJob, edit: IslandImageEdit(pages: selectedPages.sorted(), turnDegrees: rotateLeft ? -90 : 90))
    }

    func shift(_ index: Int, by delta: Int) {
        let target = index + delta
        guard files.indices.contains(index), files.indices.contains(target) else { return }
        let first = files[index], second = files[target]
        files.swapAt(index, target)
        if let a = allFiles.firstIndex(of: first), let b = allFiles.firstIndex(of: second) {
            allFiles.swapAt(a, b)
        }
    }

    func export(_ job: IslandExport, edit: IslandImageEdit = .init()) {
        guard !isConverting, !files.isEmpty else { return }
        let inputs = files
        guard inputs.count == 1 || job.supportsBatchCopies || job == .pdf || job == .imagesPDF else { return }
        let returnPage: Phase = phase
        clearResults()
        let token = UUID()
        exportToken = token
        set(.exporting)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if inputs.count > 1 && job.supportsBatchCopies {
                for (index, file) in inputs.enumerated() {
                    guard self.exportToken == token else { return }
                    self.exportProgress = "Saving \(index + 1) of \(inputs.count)…"
                    let result = await Task.detached(priority: .userInitiated) {
                        Result { try IslandFileExport.runBatchCopy(job, file: file, edit: edit) }
                    }.value
                    guard self.exportToken == token else { return }
                    switch result {
                    case .success(let url): self.outputs.append(url)
                    case .failure(let error): self.failures.append("\(file.lastPathComponent): \(error.localizedDescription)")
                    }
                }
                self.output = self.outputs.count == 1 ? self.outputs.first : nil
                self.feedback = "\(self.outputs.count) saved, \(self.failures.count) failed"
                self.set(.ready)
            } else {
                let result = await Task.detached(priority: .userInitiated) { Result { try IslandFileExport.run(job, inputs, edit: edit) } }.value
                guard self.exportToken == token, self.phase == .exporting else { return }
                switch result {
                case .success(let output):
                    self.output = output
                    self.outputs = [output]
                    self.feedback = "Saved beside the original"
                    self.set(.ready)
                case .failure(let error):
                    self.feedback = error.localizedDescription
                    self.set(returnPage)
                }
            }
        }
    }

    var updateLayout: ((Phase) -> Void)?
    private var work: Task<Void, Never>?

    var primary: URL? { files.first }
    var canPreview: Bool {
        guard files.count == 1, let file = primary, let type = UTType(filenameExtension: file.pathExtension) else {
            return false
        }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    func reset() {
        work?.cancel()
        work = nil
        trimPreview?.cancel()
        trimPreview = nil
        filmstripTask?.cancel()
        filmstripTask = nil
        videoFrame = nil
        files = []
        allFiles = []
        exportToken = UUID()
        clearResults()
        thumbnail = nil
        cropImage = nil
        imageSize = nil
        feedback = ""
        output = nil
        compact = false
        set(.target)
    }

    func selectFromStudio(_ urls: [URL]) {
        guard phase != .preparing, !isConverting, !urls.isEmpty else { return }
        allFiles = unique(allFiles + urls)
        activate(allFiles)
    }

    func accept(_ providers: [NSItemProvider]) -> Bool {
        guard phase != .preparing, !isConverting else { return false }
        let providers = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !providers.isEmpty else { return false }
        work?.cancel()
        let ordering = phase == .mergeOrder
        let orderedKind: Kind = orderImages ? .images : .pdfs
        let existing = allFiles
        let orderedFiles = files
        feedback = ""
        thumbnail = nil
        clearResults()
        set(.preparing)
        work = Task { @MainActor [weak self] in
            async let settle: Void = Self.briefTransition()
            var urls: [URL] = []
            for provider in providers {
                guard !Task.isCancelled else { return }
                if let file = await Self.readURL(provider), !urls.contains(file) { urls.append(file) }
            }
            _ = await settle
            guard let self, !Task.isCancelled else { return }
            self.allFiles = self.unique(existing + urls)
            if ordering {
                let additions = self.allFiles.filter { Kind.of($0) == orderedKind && !orderedFiles.contains($0) }
                self.files = orderedFiles + additions
                if self.allFiles.count > self.files.count { self.feedback = "Other files kept in selection" }
                self.set(.mergeOrder)
            } else {
                self.activate(self.allFiles)
                if urls.isEmpty && !existing.isEmpty { self.feedback = "Couldn’t read the new files" }
            }
        }
        return true
    }

    func copyFiles() {
        guard !files.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        let written = board.writeObjects(files.map { $0 as NSURL })
        feedback = written ? "Copied" : "Couldn’t copy"
    }

    func copyPaths() {
        guard !files.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        let written = board.setString(files.map(\.path).joined(separator: "\n"), forType: .string)
        feedback = written ? "Path copied" : "Couldn’t copy"
    }

    func showPreview() {
        guard canPreview, let file = primary else { return }
        thumbnail = nil
        feedback = ""
        set(.preview)
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 356, height: 180),
                                                  scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, self.phase == .preview, self.primary == file else { return }
                self.thumbnail = result?.nsImage
                if result == nil { self.feedback = "Preview unavailable" }
            }
        }
    }

    func finishPreview() {
        thumbnail = nil
        feedback = ""
        set(.ready)
    }

    private func set(_ next: Phase) {
        phase = next
        updateLayout?(next)
    }

    private static func briefTransition() async {
        try? await Task.sleep(nanoseconds: 320_000_000)
    }

    private static func readURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { value, _ in
                let url: URL?
                if let direct = value as? URL { url = direct }
                else if let data = value as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else { url = nil }
                continuation.resume(returning: url.flatMap { $0.isFileURL ? $0.standardizedFileURL : nil })
            }
        }
    }
}
