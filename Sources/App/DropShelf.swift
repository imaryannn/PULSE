import AppKit
import SwiftUI
import UniformTypeIdentifiers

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
            if phase == .ready || phase == .preview || phase == .resize || phase == .crop || phase == .pdfPages || phase == .trim || phase == .info || phase == .mergeOrder || phase == .fileList || phase == .fitUpload || phase == .exporting {
                self.sticky = true
            }
            self.applySize()
            if phase == .fitUpload { self.notch.focusFileShelf() }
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
        if notch.shelfFrame != nil, files.phase != .target {
            files.setCompact(false)
            insideSince = Date()
            return
        }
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
                    if self.files.phase == .fitUpload && self.notch.fileShelfIsKey { return }
                    switch self.files.phase {
                    case .target, .failed:
                        if !self.sticky || Date().timeIntervalSince(self.insideSince) > 1.5 { self.hide() }
                        else { self.files.setCompact(true) }
                    case .preparing, .ready, .preview, .resize, .crop, .pdfPages, .trim, .info, .mergeOrder, .fileList, .fitUpload, .exporting:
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
            case .fileList:
                fileList
            case .fitUpload:
                fitUploadPanel
            case .pdfPages:
                pdfPagePicker
            case .trim:
                trimPanel
            case .exporting:
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small).tint(.white).accessibilityHidden(true)
                    Text(flow.exportProgress.isEmpty ? "Saving a copy…" : flow.exportProgress).font(.system(size: 12, weight: .semibold))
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
            if flow.scoped {
                HStack {
                    utility("All \(flow.allFiles.count) files", icon: "chevron.left", run: flow.showAllFiles)
                    Spacer()
                }
            }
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
            if flow.hasResults && (flow.outputs.count > 1 || !flow.failures.isEmpty) {
                batchResults
            } else if let result = flow.output {
                toolRow {
                    tile("Reveal Copy", detail: "Show in Finder", icon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([result])
                    }
                    tile("Copy Result", detail: "Ready to paste", icon: "document.on.document", run: flow.copyOutput)
                }
                utility("Back to Actions", icon: "arrow.uturn.backward", run: flow.editOriginalAgain)
            } else if flow.batch {
                batchActions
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
            if flow.canFitUpload && !flow.hasResults {
                tile("Fit My Upload", detail: flow.batch ? "Set a size limit for each file" : "Fit a specific upload size limit",
                     icon: "arrow.down.to.line.compact", run: flow.showFitUpload)
            }
            HStack(spacing: 13) {
                utility(flow.batch ? "Copy Files" : "Copy File", icon: "document.on.document", run: flow.copyFiles)
                utility("Copy Path", icon: "link", run: flow.copyPaths)
                if flow.isImage && flow.output == nil {
                    utility("JPEG", icon: "photo.on.rectangle") { flow.export(.jpeg) }
                    utility("PDF", icon: "doc.richtext") { flow.export(.imagesPDF) }
                }
                if flow.isPDF && flow.output == nil { utility("Split PDF", icon: "square.split.2x1") { flow.showPDFPages(for: .splitPDF) } }
                if flow.isMovie && flow.output == nil { utility("720p", icon: "arrow.down.right.and.arrow.up.left") { flow.export(.smallMP4) } }
                utility("Info", icon: "info.circle", run: flow.showInfo)
                Spacer(minLength: 0)
            }.padding(.horizontal, 5)
            if !flow.feedback.isEmpty && flow.failures.isEmpty { hint("") }
        }.padding(.horizontal, 14).padding(.top, 5)
    }

    private var batchActions: some View {
        VStack(spacing: 7) {
            if flow.groups.count > 1 {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(flow.groups) { kind in
                            tile(kind.rawValue, detail: "\(flow.count(kind)) selected · Choose actions", icon: kind.icon) {
                                flow.selectGroup(kind)
                            }
                        }
                    }
                }.frame(maxHeight: flow.scoped ? 128 : 150)
            } else if flow.allImages {
                toolRow {
                    tile("Images to PDF", detail: "One ordered document", icon: "doc.richtext", run: flow.showMergeOrder)
                    tile("Save PNGs", detail: "Separate copies", icon: "photo") { flow.export(.png) }
                }
                toolRow {
                    tile("Save JPEGs", detail: "Separate copies", icon: "photo.on.rectangle") { flow.export(.jpeg) }
                    tile("Resize All", detail: "Scale each image", icon: "arrow.down.right.and.arrow.up.left", run: flow.showResize)
                }
            } else if flow.canCollectPDFs {
                toolRow {
                    tile("Merge PDFs", detail: "Choose page order", icon: "document.on.document", run: flow.showMergeOrder)
                    tile("Split PDFs", detail: "Each into its own folder", icon: "square.split.2x1") { flow.export(.splitPDF) }
                }
                toolRow {
                    tile("PDFs to PNG", detail: "All pages", icon: "photo") { flow.export(.pagesPNG) }
                    tile("PDFs to JPEG", detail: "All pages", icon: "photo.on.rectangle") { flow.export(.pagesJPEG) }
                }
            } else if flow.allMovies {
                toolRow {
                    tile("Extract MP3s", detail: "Separate audio copies", icon: "waveform") { flow.export(.mp3) }
                    tile("Export MP4s", detail: "H.264 copies", icon: "film") { flow.export(.h264) }
                }
                toolRow {
                    tile("Export HEVC", detail: "H.265 copies", icon: "film.stack") { flow.export(.hevc) }
                    tile("Export 720p", detail: "Smaller videos", icon: "arrow.down.right.and.arrow.up.left") { flow.export(.smallMP4) }
                }
            }
            action("View selected files", icon: "list.bullet", run: flow.showFileList)
            Text("Drop more files or open one to edit individually")
                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var batchResults: some View {
        VStack(spacing: 6) {
            Text(flow.feedback).font(.system(size: 11, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(flow.outputs, id: \.self) { file in
                        HStack {
                            ShelfFileDragRow(file: file).id(file).frame(height: 26)
                            if let bytes = flow.fittedSizes[file] {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text("\(bytes.formatted()) B").font(.system(size: 10, weight: .medium))
                                        .monospacedDigit().foregroundStyle(.green)
                                    if flow.rasterizedUploads.contains(file) {
                                        Text("Image-only PDF").font(.system(size: 9)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    ForEach(Array(flow.failures.enumerated()), id: \.offset) { _, failure in
                        Label(failure, systemImage: "exclamationmark.circle")
                            .font(.system(size: 10)).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !flow.outputs.isEmpty {
                toolRow {
                    tile("Reveal Copies", detail: "Show in Finder", icon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting(flow.outputs)
                    }
                    tile("Copy Results", detail: "Ready to paste", icon: "document.on.document", run: flow.copyOutput)
                }
            }
            utility("Back to Actions", icon: "arrow.uturn.backward", run: flow.editOriginalAgain)
        }
    }

    private var fitUploadPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            bar("Fit My Upload")
            Text(flow.uploadInputSummary).font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Text("Maximum size").font(.system(size: 12, weight: .medium))
                Spacer()
                TextField("500", text: $flow.uploadLimit)
                    .textFieldStyle(.roundedBorder).frame(width: 76)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Maximum file size")
                Picker("Size unit", selection: $flow.uploadUnit) {
                    ForEach(IslandFileActions.UploadUnit.allCases) { unit in
                        Text(unit.rawValue).tag(unit)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 100)
            }
            HStack(spacing: 6) {
                action("50 KB", icon: "arrow.down") { flow.chooseUploadLimit("50", unit: .kb) }
                action("100 KB", icon: "arrow.down") { flow.chooseUploadLimit("100", unit: .kb) }
                action("500 KB", icon: "arrow.down") { flow.chooseUploadLimit("500", unit: .kb) }
                action("1 MB", icon: "arrow.down") { flow.chooseUploadLimit("1", unit: .mb) }
            }
            if flow.allImages {
                HStack {
                    Text("Output format").font(.system(size: 12, weight: .medium))
                    Spacer()
                    Picker("Output format", selection: $flow.uploadFormat) {
                        ForEach(IslandUploadSpec.Format.allCases) { format in Text(format.rawValue).tag(format) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 142)
                }
                Toggle("Exact pixel dimensions", isOn: $flow.uploadExactPixels).toggleStyle(.switch)
                    .font(.system(size: 11, weight: .medium))
                if flow.uploadExactPixels {
                    HStack(spacing: 8) {
                        TextField("Width", text: $flow.uploadWidth)
                            .textFieldStyle(.roundedBorder).accessibilityLabel("Pixel width")
                        Text("×").foregroundStyle(.secondary)
                        TextField("Height", text: $flow.uploadHeight)
                            .textFieldStyle(.roundedBorder).accessibilityLabel("Pixel height")
                        Text("px").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Picker("Framing", selection: $flow.uploadFraming) {
                        ForEach(IslandUploadSpec.Framing.allCases) { framing in Text(framing.rawValue).tag(framing) }
                    }.pickerStyle(.segmented).labelsHidden()
                    Text(flow.uploadFraming == .crop ? "Center crop to fill the requested dimensions." :
                         "Fit the whole image with padding; no stretching.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else {
                Toggle("Allow image-only PDF if needed", isOn: $flow.uploadAllowRasterPDF)
                    .toggleStyle(.switch).font(.system(size: 11, weight: .medium))
                Text("PULSE first tries to keep text and links. Image-only copies lose searchable text and links. Protected PDFs and forms/annotations aren’t recompressed.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !flow.feedback.isEmpty {
                Text(flow.feedback).font(.system(size: 10)).foregroundStyle(.orange)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            } else if let spec = flow.uploadSpec {
                Label("Verified limit: \(spec.maximumBytes.formatted()) bytes", systemImage: "checkmark.shield")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            } else {
                Text("Enter a valid limit and pixel dimensions (if enabled).")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            action(flow.batch ? "Fit \(flow.files.count) Copies" : "Fit & Save Copy", icon: "checkmark", run: flow.saveFitUpload)
                .disabled(flow.uploadSpec == nil)
        }.padding(.horizontal, 15).padding(.vertical, 8)
    }

    private var fileList: some View {
        VStack(spacing: 7) {
            bar("Selected files")
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(flow.files, id: \.self) { file in
                        HStack(spacing: 8) {
                            Button { flow.selectFile(file) } label: {
                                HStack {
                                    Image(systemName: IslandFileActions.Kind.of(file).icon)
                                    Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { flow.removeFile(file) } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                                .accessibilityLabel("Remove " + file.lastPathComponent)
                        }.font(.system(size: 11)).padding(6)
                    }
                }
            }
            hint("Choose a file for crop, trim or page-specific edits")
        }.padding(.horizontal, 14).padding(.vertical, 8)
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
            bar(flow.batch ? "Resize \(flow.files.count) images" : "Resize Image")
            if flow.batch || flow.resizedSize != nil {
                HStack {
                    Text(flow.batch ? "Scale every image" : flow.resizedSize.map { "\(Int($0.width)) × \(Int($0.height)) px" } ?? "")
                        .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    Spacer()
                    Text("\(Int(flow.resizePercent.rounded()))%").font(.system(size: 12)).monospacedDigit()
                }
                StudioLevelControl(title: "Resize percentage", value: $flow.resizePercent, range: 1...100)
                    .frame(height: 22)
                HStack(spacing: 8) {
                    action("50%", icon: "percent") { flow.resizePercent = 50 }
                    if flow.batch {
                        action("25%", icon: "percent") { flow.resizePercent = 25 }
                        action("75%", icon: "percent") { flow.resizePercent = 75 }
                        action("100%", icon: "percent") { flow.resizePercent = 100 }
                    } else {
                        action("800 px", icon: "arrow.down.left") { flow.chooseLongEdge(800) }
                        action("1600 px", icon: "arrow.down.left") { flow.chooseLongEdge(1600) }
                        action("2400 px", icon: "arrow.down.left") { flow.chooseLongEdge(2400) }
                    }
                }
                action(flow.batch ? "Save JPEG Copies" : "Save JPEG Copy", icon: "checkmark", run: flow.saveResize)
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
            bar(flow.orderImages ? "Image page order" : "Merge order")
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(flow.files.indices, id: \.self) { index in
                        HStack(spacing: 6) {
                            Text("\(index + 1)").foregroundStyle(.secondary).frame(width: 18)
                            Text(flow.files[index].lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                            Button { flow.shift(index, by: -1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(.plain).disabled(index == 0).accessibilityLabel("Move file up")
                            Button { flow.shift(index, by: 1) } label: { Image(systemName: "chevron.down") }
                                .buttonStyle(.plain).disabled(index == flow.files.count - 1).accessibilityLabel("Move file down")
                        }
                        .font(.system(size: 11)).padding(5)
                    }
                }
            }
            action(flow.orderImages ? "Create PDF" : "Save Merged PDF", icon: "square.on.square") {
                flow.export(flow.orderImages ? .imagesPDF : .pdf)
            }.disabled(!flow.orderImages && !flow.canMerge)
            hint(flow.orderImages ? "One image per page · saves near first image" :
                 flow.canMerge ? "Saves near the first PDF" : "Drop more PDFs onto this Island")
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
