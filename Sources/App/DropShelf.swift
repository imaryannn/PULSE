import AppKit
import AVFoundation
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class IslandFileActions: ObservableObject {
    enum Phase: Equatable { case target, preparing, ready, preview, info, resize, crop, pdfPages, mergeOrder, trim, exporting, failed }

    @Published private(set) var phase = Phase.target
    @Published private(set) var files: [URL] = []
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
        case .target, .preparing, .exporting, .failed: 48
        case .ready: isPDF ? 222 : canPreview || isMovie || canMerge ? 180 : 136
        case .info: 112
        case .resize: 178
        case .crop: 400
        case .mergeOrder: 220
        case .pdfPages: 259
        case .trim: 341
        case .preview: 238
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
        guard isImage, let file = primary else { return }
        feedback = ""
        imageSize = IslandFileExport.dimensions(file)
        chooseLongEdge(1600)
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
        guard let size = resizedSize else { return }
        export(.resizeJPEG, edit: IslandImageEdit(longEdge: Int(max(size.width, size.height))))
    }

    func saveCrop() {
        guard cropImage != nil else { return }
        export(.cropPNG, edit: IslandImageEdit(crop: cropRatio, position: cropPosition, customRect: customCrop))
    }

    func showInfo() { feedback = ""; set(.info) }
    func editOriginalAgain() { output = nil; feedback = ""; set(.ready) }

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
        guard let output else { return }
        let board = NSPasteboard.general
        board.clearContents()
        feedback = board.writeObjects([output as NSURL]) ? "Copy ready to paste" : "Couldn’t copy file"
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

    func showMergeOrder() { guard canCollectPDFs else { return }; feedback = ""; set(.mergeOrder) }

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
        files.swapAt(index, target)
    }

    func export(_ job: IslandExport, edit: IslandImageEdit = .init()) {
        guard !isConverting, !files.isEmpty else { return }
        let inputs = files
        let returnPage: Phase = phase
        output = nil
        feedback = ""
        set(.exporting)
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Result { try IslandFileExport.run(job, inputs, edit: edit) } }.value
            guard let self, self.phase == .exporting else { return }
            switch result {
            case .success(let output):
                self.output = output
                self.feedback = "Saved beside the original"
                self.set(.ready)
            case .failure(let error):
                self.feedback = error.localizedDescription
                self.set(returnPage)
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
        reset()
        files = urls
        set(.ready)
    }

    func accept(_ providers: [NSItemProvider]) -> Bool {
        guard phase != .preparing, !isConverting else { return false }
        let providers = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !providers.isEmpty else { return false }
        work?.cancel()
        let appendingPDFs = phase == .mergeOrder
        let existing = appendingPDFs ? files : []
        feedback = ""
        thumbnail = nil
        output = nil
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
            if appendingPDFs {
                let pdfs = urls.filter { self.type($0)?.conforms(to: .pdf) == true && !existing.contains($0) }
                self.files = existing + pdfs
                if pdfs.isEmpty { self.feedback = "Drop another PDF to add it" }
                self.set(.mergeOrder)
            } else {
                self.files = urls
                self.set(urls.isEmpty ? .failed : .ready)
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

@MainActor
final class DropShelf {
    private let files = IslandFileActions()
    private let notch: NotchController
    private var dragMonitor: Any?
    private var dragChangeCountAtMouseDown: Int?
    private var timer: Timer?
    private var sticky = false
    private var insideSince = Date.distantPast

    init(notch: NotchController) {
        self.notch = notch
        files.updateLayout = { [weak self] phase in
            guard let self else { return }
            self.insideSince = Date()
            if phase == .ready || phase == .preview || phase == .resize || phase == .crop || phase == .pdfPages || phase == .trim || phase == .info || phase == .mergeOrder || phase == .exporting {
                self.sticky = true
            }
            self.applySize()
        }
        files.resizing = { [weak self] in self?.applySize() }
    }

    private func applySize() {
        notch.resizeIslandFiles(height: files.compact ? 0 : files.expandedHeight)
    }

    func start() {
        guard dragMonitor == nil else { return }
        // macOS can retain the last file drag on the drag pasteboard.
        // A fresh drag must publish new data after this gesture begins.
        dragChangeCountAtMouseDown = nil
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated {
                switch event.type {
                case .leftMouseDown: self?.dragChangeCountAtMouseDown = NSPasteboard(name: .drag).changeCount
                case .leftMouseDragged: self?.watchDrag()
                case .leftMouseUp: self?.dragChangeCountAtMouseDown = nil
                default: break
                }
            }
        }
    }

    func stop() {
        if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        dragMonitor = nil
        dragChangeCountAtMouseDown = nil
        hide()
    }

    func open() {
        let pointer = NSEvent.mouseLocation
        if let display = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            show(on: display, sticky: true)
        }
    }

    func openSelection(_ urls: [URL], on screen: NSScreen?) {
        guard !files.isConverting, files.phase != .preparing, !urls.isEmpty,
              let display = screen ?? NSScreen.main else { return }
        show(on: display, sticky: true)
        guard notch.shelfFrame != nil else { return }
        files.selectFromStudio(urls)
    }

    private func watchDrag() {
        let dragBoard = NSPasteboard(name: .drag)
        guard let baseline = dragChangeCountAtMouseDown, dragBoard.changeCount != baseline,
              dragBoard.types?.contains(.fileURL) == true else { return }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              abs(pointer.x - screen.frame.midX) < 142,
              screen.frame.maxY - pointer.y <= 69 else { return }
        if notch.shelfFrame != nil, files.phase != .target { return }
        if notch.shelfFrame?.contains(pointer) == true { insideSince = Date() }
        else { show(on: screen, sticky: false) }
    }

    private func show(on screen: NSScreen, sticky: Bool) {
        if notch.shelfFrame == nil { files.reset() }
        guard notch.presentShelf(on: screen, allowFallback: sticky, makeContent: { [weak self] inset, expandedWidth, maxHeight in
            guard let self else { return NSView() }
            let hosting = NSHostingView(rootView: IslandFileView(
                flow: self.files, hardwareInset: inset, expandedWidth: expandedWidth,
                maxPanelHeight: maxHeight, dismiss: { [weak self] in self?.hide() }
            ))
            // The host must not publish minimum or ideal content dimensions to the panel.
            hosting.sizingOptions = []
            return hosting
        }) else { return }
        self.sticky = sticky || self.sticky
        if sticky { files.setCompact(false) }
        insideSince = Date()
        guard timer == nil else { return }
        let expiry = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let frame = self.notch.shelfFrame else { self.hide(); return }
                if frame.insetBy(dx: -5, dy: -5).contains(NSEvent.mouseLocation) {
                    self.insideSince = Date()
                    self.files.setCompact(false)
                } else if Date().timeIntervalSince(self.insideSince) > 0.19 {
                    switch self.files.phase {
                    case .target, .failed:
                        if !self.sticky || Date().timeIntervalSince(self.insideSince) > 1.5 { self.hide() }
                        else { self.files.setCompact(true) }
                    case .preparing, .ready, .preview, .resize, .crop, .pdfPages, .trim, .info, .mergeOrder, .exporting:
                        self.files.setCompact(true)
                    }
                }
            }
        }
        timer = expiry
        RunLoop.main.add(expiry, forMode: .common)
    }

    private func hide() {
        timer?.invalidate()
        timer = nil
        sticky = false
        notch.dismissShelf()
        files.reset()
    }
}

private struct FileIslandOutline: Shape {
    let compactHeight: CGFloat

    func path(in rect: CGRect) -> Path {
        // Read the actual animated window height. The compact content flag changes
        // before the window shrinks, so it must not drive the silhouette.
        let progress = min(1, max(0, (rect.height - compactHeight) / 136))
        let eased = progress * progress * (3 - 2 * progress)
        let radius = 9 + (24 - 9) * eased
        return UnevenRoundedRectangle(topLeadingRadius: 0,
                                      bottomLeadingRadius: radius,
                                      bottomTrailingRadius: radius,
                                      topTrailingRadius: 0).path(in: rect)
    }
}

private struct IslandFileView: View {
    @ObservedObject var flow: IslandFileActions
    let hardwareInset: CGFloat
    let expandedWidth: CGFloat
    let maxPanelHeight: CGFloat
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var targeted = false

    var body: some View {
        GeometryReader { viewport in
            ZStack(alignment: .top) {
                if flow.compact {
                    HStack {
                        Spacer()
                        Image(systemName: flow.phase == .exporting || flow.phase == .preparing ? "hourglass" : "document.fill")
                            .font(.system(size: 10, weight: .medium))
                            .accessibilityLabel("File actions. Move the pointer here to expand.")
                    }
                    .padding(.trailing, 12)
                    .frame(width: viewport.size.width, height: hardwareInset > 0 ? hardwareInset : 32)
                    .transition(.opacity)
                } else {
                    expandedContent
                        .frame(width: expandedWidth,
                               height: min(flow.expandedHeight, max(0, maxPanelHeight - hardwareInset)),
                               alignment: .top)
                        .padding(.top, hardwareInset)
                        .transition(.opacity)
                }
            }
            // The viewport grows down from the notch; never reflow the content
            // against intermediate window dimensions or center it vertically.
            .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: flow.compact)
        }
        .foregroundStyle(.white)
        .background(.black)
        .clipShape(shape)
        .contentShape(shape)
        .onDrop(of: [.fileURL], delegate: ShelfDropTarget(targeted: $targeted, accept: flow.accept))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: targeted)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var expandedContent: some View {
            switch flow.phase {
            case .target:
                HStack(spacing: 9) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(targeted ? .green : .white)
                    Text(targeted ? "Release to prepare" : "File actions")
                        .font(.system(size: 12, weight: .semibold))
                    if !targeted { closeButton }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .preparing:
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small).tint(.white).accessibilityHidden(true)
                    Text("Preparing…").font(.system(size: 12, weight: .semibold))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                actions
            case .info:
                VStack(alignment: .leading, spacing: 8) {
                    bar("File Info")
                    ForEach(flow.detailLines, id: \.self) { line in
                        Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 16).padding(.top, 8)
            case .resize:
                resizePanel
            case .crop:
                cropPanel
            case .mergeOrder:
                mergeOrder
            case .pdfPages:
                pdfPagePicker
            case .trim:
                trimPanel
            case .exporting:
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small).tint(.white).accessibilityHidden(true)
                    Text("Saving a copy…").font(.system(size: 12, weight: .semibold))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .preview:
                VStack(spacing: 8) {
                    HStack {
                        Button(action: flow.finishPreview) { Image(systemName: "chevron.left") }
                            .buttonStyle(.plain).accessibilityLabel("Back to file actions")
                        Spacer()
                        Text(flow.primary?.lastPathComponent ?? "Preview").font(.system(size: 12, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        closeButton
                    }
                    if let thumbnail = flow.thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFit().frame(maxHeight: 184)
                    } else if !flow.feedback.isEmpty {
                        Text(flow.feedback).font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 17).padding(.vertical, 8)
            case .failed:
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle")
                    Text("Couldn’t read the file").font(.system(size: 12, weight: .semibold))
                    closeButton
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
    }

    private var shape: FileIslandOutline {
        FileIslandOutline(compactHeight: hardwareInset > 0 ? hardwareInset : 32)
    }

    private var actions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                if let file = flow.output ?? (flow.files.count == 1 ? flow.primary : nil) {
                    ShelfFileDragRow(file: file).id(file).frame(height: 30)
                } else {
                    Label("\(flow.files.count) files", systemImage: "document.on.document")
                        .font(.system(size: 13, weight: .semibold))
                }
                Spacer(minLength: 0)
                closeButton
            }
            if let result = flow.output {
                toolRow {
                    tile("Reveal Copy", detail: "Show in Finder", icon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([result])
                    }
                    tile("Copy Result", detail: "Ready to paste", icon: "document.on.document", run: flow.copyOutput)
                }
                if flow.isImage {
                    utility("Edit Original Again", icon: "arrow.uturn.backward", run: flow.editOriginalAgain)
                }
            } else if flow.isMovie {
                toolRow {
                    tile("Trim Video", detail: "Choose start and end", icon: "scissors", run: flow.showTrim)
                    tile("Extract MP3", detail: "Audio only", icon: "waveform") { flow.export(.mp3) }
                }
                toolRow {
                    tile("Export MP4", detail: "H.264", icon: "film") { flow.export(.h264) }
                    tile("Export HEVC", detail: "H.265 in MP4", icon: "film.stack") { flow.export(.hevc) }
                }
            } else if flow.isImage {
                toolRow {
                    tile("Preview", detail: "View image", icon: "eye", run: flow.showPreview)
                    tile("Save PNG", detail: "Lossless copy", icon: "photo") { flow.export(.png) }
                }
                toolRow {
                    tile("Resize Image", detail: "Choose size", icon: "arrow.down.right.and.arrow.up.left", run: flow.showResize)
                    tile("Crop Image", detail: "Reframe photo", icon: "crop", run: flow.showCrop)
                }
            } else if flow.canMerge {
                toolRow {
                    tile("Merge PDFs", detail: "Choose page order", icon: "document.on.document", run: flow.showMergeOrder)
                    tile("Copy Files", detail: "Keep them separate", icon: "clipboard", run: flow.copyFiles)
                }
            } else if flow.isPDF {
                toolRow {
                    tile("Preview", detail: "View first page", icon: "eye", run: flow.showPreview)
                    tile("Extract Pages", detail: "Choose any pages", icon: "document") { flow.showPDFPages(for: .extractPDF) }
                }
                toolRow {
                    tile("PDF to PNG", detail: "Lossless images", icon: "photo") { flow.showPDFPages(for: .pagesPNG) }
                    tile("PDF to JPG", detail: "Smaller images", icon: "photo.on.rectangle") { flow.showPDFPages(for: .pagesJPEG) }
                }
                toolRow {
                    tile("Merge PDFs", detail: "Add more PDFs", icon: "square.on.square", run: flow.showMergeOrder)
                    tile("Rotate Pages", detail: "Choose direction", icon: "rotate.right") { flow.showPDFPages(for: .rotatePDF) }
                }
            }
            HStack(spacing: 13) {
                utility("Copy File", icon: "document.on.document", run: flow.copyFiles)
                utility("Copy Path", icon: "link", run: flow.copyPaths)
                if flow.isImage && flow.output == nil {
                    utility("Save JPEG", icon: "photo.on.rectangle") { flow.export(.jpeg) }
                }
                if flow.isPDF && flow.output == nil { utility("Split PDF", icon: "square.split.2x1") { flow.showPDFPages(for: .splitPDF) } }
                if flow.isMovie && flow.output == nil { utility("720p", icon: "arrow.down.right.and.arrow.up.left") { flow.export(.smallMP4) } }
                utility("Info", icon: "info.circle", run: flow.showInfo)
                Spacer(minLength: 0)
            }.padding(.horizontal, 5)
            if !flow.feedback.isEmpty { hint("") }
        }.padding(.horizontal, 14).padding(.top, 5)
    }

    private func toolRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6, content: content)
    }

    private func tile(_ label: String, detail: String, icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.83)).frame(width: 21)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 38)
            .background(.white.opacity(0.095), in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func utility(_ label: String, icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(label, systemImage: icon).font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.76)).padding(.vertical, 4)
        }.buttonStyle(.plain)
    }

    private var resizePanel: some View {
        VStack(spacing: 8) {
            bar("Resize Image")
            if let output = flow.resizedSize {
                HStack {
                    Text("\(Int(output.width)) × \(Int(output.height)) px")
                        .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    Spacer()
                    Text("\(Int(flow.resizePercent.rounded()))%").font(.system(size: 12)).monospacedDigit()
                }
                StudioLevelControl(title: "Resize percentage", value: $flow.resizePercent, range: 1...100)
                    .frame(height: 22)
                HStack(spacing: 8) {
                    action("50%", icon: "percent") { flow.resizePercent = 50 }
                    action("800 px", icon: "arrow.down.left") { flow.chooseLongEdge(800) }
                    action("1600 px", icon: "arrow.down.left") { flow.chooseLongEdge(1600) }
                    action("2400 px", icon: "arrow.down.left") { flow.chooseLongEdge(2400) }
                }
                action("Save JPEG Copy", icon: "checkmark", run: flow.saveResize)
                if !flow.feedback.isEmpty { hint("") }
            } else {
                hint("Image dimensions unavailable")
            }
        }.padding(.horizontal, 15).padding(.vertical, 6)
    }

    private var cropPanel: some View {
        VStack(spacing: 7) {
            bar("Crop Image")
            HStack(spacing: 6) {
                ForEach(IslandCrop.allCases) { ratio in
                    Button { flow.chooseCropRatio(ratio) } label: {
                        Text(ratio.rawValue).font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 25)
                            .background(.white.opacity(flow.cropRatio == ratio ? 0.23 : 0.085), in: Capsule())
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(flow.cropRatio == ratio ? .isSelected : [])
                }
            }
            Group {
                if let image = flow.cropImage {
                    if flow.cropRatio == .custom {
                        IslandCustomCropPreview(image: image, crop: $flow.customCrop)
                    } else {
                        IslandCropPreview(image: image, ratio: flow.cropRatio.ratio, position: $flow.cropPosition)
                    }
                } else if !flow.feedback.isEmpty {
                    Text(flow.feedback).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small).tint(.white)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Text(flow.cropRatio == .custom ? "Drag corners to resize · drag the box to move" : "Drag the photo to reframe")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                utility("Reset", icon: "arrow.counterclockwise", run: flow.resetCropFrame)
            }
            action("Save PNG Crop", icon: "checkmark", run: flow.saveCrop)
                .disabled(flow.cropImage == nil)
        }.padding(.horizontal, 18).padding(.vertical, 8)
    }

    private var trimPanel: some View {
        VStack(spacing: 8) {
            bar("Trim Video")
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.08))
                if let frame = flow.videoFrame {
                    Image(decorative: frame, scale: 1).resizable().scaledToFit()
                } else if flow.checkingVideo {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "film").font(.system(size: 29)).foregroundStyle(.secondary)
                }
            }.frame(maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 11))
            if flow.videoDuration > 0 {
                IslandTrimFilmstrip(frames: flow.trimFrames, duration: flow.videoDuration,
                                     start: flow.trimStart, end: flow.trimEnd,
                                     updateStart: flow.updateTrimStart, updateEnd: flow.updateTrimEnd,
                                     moveRange: flow.moveTrimSelection, scrub: flow.scrubTrim)
                HStack(spacing: 7) {
                    Text(timeCode(flow.trimStart)).foregroundStyle(.secondary)
                    Spacer()
                    Text("Clip \(timeCode(flow.trimEnd - flow.trimStart))")
                        .foregroundStyle(.yellow)
                    Spacer()
                    Text(timeCode(flow.trimEnd)).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Drag the handles to trim").foregroundStyle(.secondary)
                    Spacer()
                    utility("Reset", icon: "arrow.counterclockwise", run: flow.resetTrim)
                }
                action("Save Trimmed MP4", icon: "checkmark", run: flow.saveTrim)
            }
            if !flow.feedback.isEmpty { hint("") }
        }.font(.system(size: 11, weight: .medium)).monospacedDigit()
            .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func timeCode(_ time: Double) -> String {
        let hundredths = Int(max(0, min(360_000, time)) * 100)
        return String(format: "%d:%02d.%02d", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
    }

    private var pdfPagePicker: some View {
        VStack(spacing: 8) {
            bar(flow.pdfJob.rawValue)
            if let count = flow.pdfCount {
                if flow.pdfJob == .splitPDF {
                    VStack(spacing: 10) {
                        Image(systemName: "square.split.2x1").font(.system(size: 24, weight: .medium))
                        Text("\(count) pages → \(count) separate PDFs")
                        Text("Saves them together in a new folder.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    HStack {
                        Text("\(flow.selectedPages.count) of \(count) selected").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        utility("Select All", icon: "checkmark.circle", run: flow.selectAllPDFPages)
                        utility("Clear", icon: "xmark.circle", run: flow.clearPDFPages)
                    }
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 8), spacing: 5) {
                            ForEach(1...count, id: \.self) { page in
                                Button { flow.togglePage(page) } label: {
                                    Text(String(page)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                        .frame(maxWidth: .infinity, minHeight: 26)
                                        .foregroundStyle(flow.selectedPages.contains(page) ? .black : .white)
                                        .background(flow.selectedPages.contains(page) ? .white : .white.opacity(0.12),
                                                    in: RoundedRectangle(cornerRadius: 6))
                                }.buttonStyle(.plain)
                                    .accessibilityLabel("Page \(page)")
                                    .accessibilityAddTraits(flow.selectedPages.contains(page) ? .isSelected : [])
                            }
                        }
                    }
                    if flow.pdfJob == .rotatePDF {
                        HStack {
                            Button("90° Left") { flow.rotateLeft = true }.buttonStyle(.bordered)
                                .accessibilityAddTraits(flow.rotateLeft ? .isSelected : [])
                            Button("90° Right") { flow.rotateLeft = false }.buttonStyle(.bordered)
                                .accessibilityAddTraits(flow.rotateLeft ? [] : .isSelected)
                            Spacer()
                            Text(flow.rotateLeft ? "Turn left" : "Turn right").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }
                if !flow.feedback.isEmpty { hint("") }
                action(flow.pdfJob == .splitPDF ? "Split into Folder" : "Save Copy",
                       icon: "checkmark", run: flow.savePDFPages)
                    .disabled(flow.pdfJob != .splitPDF && flow.selectedPages.isEmpty)
            } else if !flow.feedback.isEmpty {
                Text(flow.feedback).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            } else {
                ProgressView().controlSize(.small).tint(.white).frame(maxHeight: .infinity)
            }
        }.padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var mergeOrder: some View {
        VStack(spacing: 7) {
            bar("Merge order")
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(flow.files.indices, id: \.self) { index in
                        HStack(spacing: 6) {
                            Text("\(index + 1)").foregroundStyle(.secondary).frame(width: 18)
                            Text(flow.files[index].lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Button { flow.shift(index, by: -1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(.plain).disabled(index == 0).accessibilityLabel("Move PDF up")
                            Button { flow.shift(index, by: 1) } label: { Image(systemName: "chevron.down") }
                                .buttonStyle(.plain).disabled(index == flow.files.count - 1).accessibilityLabel("Move PDF down")
                        }
                        .font(.system(size: 11)).padding(5)
                    }
                }
            }
            action("Save Merged PDF", icon: "square.on.square") { flow.export(.pdf) }.disabled(!flow.canMerge)
            hint(flow.canMerge ? "Saves near the first PDF" : "Drop more PDFs onto this Island")
        }.padding(.horizontal, 14).padding(.vertical, 6)
    }

    private func bar(_ title: String) -> some View {
        HStack {
            Button(action: flow.finishPreview) { Image(systemName: "chevron.left") }
                .buttonStyle(.plain).accessibilityLabel("Back to file actions")
            Spacer()
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            closeButton
        }
    }

    private func hint(_ fallback: String) -> some View {
        Text(flow.feedback.isEmpty ? fallback : flow.feedback)
            .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            .frame(height: 15).lineLimit(1)
    }

    private func action(_ label: String, icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(label, systemImage: icon)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 31)
                .background(.white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private var closeButton: some View {
        Button(action: dismiss) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 16))
                .symbolRenderingMode(.hierarchical).frame(width: 25, height: 25)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close file actions")
    }
}

private struct IslandCropPreview: View {
    let image: CGImage
    let ratio: Double
    @Binding var position: CGPoint
    @State private var initial: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let width = min(geometry.size.width, geometry.size.height * ratio)
            let height = width / ratio
            let scale = max(width / CGFloat(image.width), height / CGFloat(image.height))
            let scaledW = CGFloat(image.width) * scale
            let scaledH = CGFloat(image.height) * scale
            let travelX = max(0, scaledW - width)
            let travelY = max(0, scaledH - height)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: scaledW, height: scaledH)
                    .offset(x: -position.x * travelX, y: -position.y * travelY)
                Path { grid in
                    for i in 1...2 {
                        let fraction = CGFloat(i) / 3
                        grid.move(to: CGPoint(x: width * fraction, y: 0))
                        grid.addLine(to: CGPoint(x: width * fraction, y: height))
                        grid.move(to: CGPoint(x: 0, y: height * fraction))
                        grid.addLine(to: CGPoint(x: width, y: height * fraction))
                    }
                }.stroke(.white.opacity(0.48), lineWidth: 0.6)
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .clipped()
            .overlay { Rectangle().strokeBorder(.white.opacity(0.7), lineWidth: 1) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let origin = initial ?? position
                if initial == nil { initial = origin }
                position = CGPoint(x: travelX > 0.1 ? min(1, max(0, origin.x - drag.translation.width / travelX)) : 0.5,
                                   y: travelY > 0.1 ? min(1, max(0, origin.y - drag.translation.height / travelY)) : 0.5)
            }.onEnded { _ in initial = nil })
            .accessibilityLabel("Crop preview. Drag the image to reframe.")
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }
}

private struct IslandCustomCropPreview: View {
    let image: CGImage
    @Binding var crop: CGRect
    @State private var gestureStart: CGRect?
    private let coordinateName = "Crop photo"
    private enum Corner: String, CaseIterable, Hashable {
        case topLeft = "top left", topRight = "top right", bottomLeft = "bottom left", bottomRight = "bottom right"
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = max(0.01, min((geometry.size.width - 24) / CGFloat(image.width),
                                      (geometry.size.height - 24) / CGFloat(image.height)))
            let width = CGFloat(image.width) * scale
            let height = CGFloat(image.height) * scale
            let box = CGRect(x: crop.minX * width, y: crop.minY * height,
                             width: crop.width * width, height: crop.height * height)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable().frame(width: width, height: height)
                    .accessibilityHidden(true)
                Path { path in
                    path.addRect(CGRect(x: 0, y: 0, width: width, height: height))
                    path.addRect(box)
                }.fill(.black.opacity(0.63), style: FillStyle(eoFill: true)).allowsHitTesting(false)
                Path { grid in
                    grid.addRect(box)
                    for i in 1...2 {
                        let p = CGFloat(i) / 3
                        grid.move(to: CGPoint(x: box.minX + box.width * p, y: box.minY))
                        grid.addLine(to: CGPoint(x: box.minX + box.width * p, y: box.maxY))
                        grid.move(to: CGPoint(x: box.minX, y: box.minY + box.height * p))
                        grid.addLine(to: CGPoint(x: box.maxX, y: box.minY + box.height * p))
                    }
                }.stroke(.white.opacity(0.87), lineWidth: 0.8).allowsHitTesting(false)

                Rectangle().fill(.clear).frame(width: box.width, height: box.height)
                    .contentShape(Rectangle())
                    .position(x: box.midX, y: box.midY)
                    .gesture(editorDrag(width: width, height: height))
                    .accessibilityLabel("Selected crop area. Drag to move.")

                ForEach(Corner.allCases, id: \.self) { corner in
                    let x = corner == .topLeft || corner == .bottomLeft ? box.minX : box.maxX
                    let y = corner == .topLeft || corner == .topRight ? box.minY : box.maxY
                    Circle().fill(.white)
                        .overlay { Circle().strokeBorder(.black.opacity(0.65), lineWidth: 1) }
                        .frame(width: 10, height: 10)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                        .position(x: x, y: y)
                        .gesture(editorDrag(width: width, height: height, corner: corner))
                        .accessibilityLabel("Resize crop at " + corner.rawValue)
                }
            }
            .frame(width: width, height: height)
            .coordinateSpace(name: coordinateName)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
    }

    private func editorDrag(width: CGFloat, height: CGFloat, corner: Corner? = nil) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateName))
            .onChanged { drag in
                let start = gestureStart ?? crop
                if gestureStart == nil { gestureStart = start }
                let dx = drag.translation.width / max(1, width)
                let dy = drag.translation.height / max(1, height)
                guard let corner else {
                    crop.origin = CGPoint(x: min(1 - start.width, max(0, start.minX + dx)),
                                          y: min(1 - start.height, max(0, start.minY + dy)))
                    return
                }
                let minW = min(0.25, max(0.025, 24 / width))
                let minH = min(0.25, max(0.025, 24 / height))
                let left = corner == .topLeft || corner == .bottomLeft
                let upper = corner == .topLeft || corner == .topRight
                let x0 = left ? min(start.maxX - minW, max(0, start.minX + dx)) : start.minX
                let x1 = left ? start.maxX : max(start.minX + minW, min(1, start.maxX + dx))
                let y0 = upper ? min(start.maxY - minH, max(0, start.minY + dy)) : start.minY
                let y1 = upper ? start.maxY : max(start.minY + minH, min(1, start.maxY + dy))
                crop = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            }.onEnded { _ in gestureStart = nil }
    }
}

private struct ShelfDropTarget: DropDelegate {
    @Binding var targeted: Bool
    var accept: ([NSItemProvider]) -> Bool

    func dropEntered(info: DropInfo) { targeted = true }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }
    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        return accept(info.itemProviders(for: [.fileURL]))
    }
}

private struct ShelfFileDragRow: NSViewRepresentable {
    let file: URL
    func makeNSView(context: Context) -> ShelfFileRow { ShelfFileRow(file: file) }
    func updateNSView(_ view: ShelfFileRow, context: Context) {}
}

private final class ShelfFileRow: NSView, NSDraggingSource {
    private let file: URL
    private var downPoint: NSPoint?
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")

    init(file: URL) {
        self.file = file
        super.init(frame: .zero)
        icon.image = NSWorkspace.shared.icon(forFile: file.path)
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.stringValue = file.lastPathComponent
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingMiddle
        title.cell?.truncatesLastVisibleLine = true
        addSubview(icon)
        addSubview(title)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel("\(file.lastPathComponent), drag file out")
        toolTip = file.lastPathComponent
    }

    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        icon.frame = NSRect(x: 6, y: (bounds.height - 20) / 2, width: 20, height: 20)
        title.frame = NSRect(x: 35, y: (bounds.height - 17) / 2, width: max(0, bounds.width - 38), height: 17)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { downPoint = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { downPoint = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let downPoint, hypot(event.locationInWindow.x - downPoint.x, event.locationInWindow.y - downPoint.y) > 4 else { return }
        self.downPoint = nil
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let point = convert(event.locationInWindow, from: nil)
        let preview = icon.image ?? NSImage()
        item.setDraggingFrame(NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: preview)
        let drag = beginDraggingSession(with: [item], event: event, source: self)
        drag.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}
