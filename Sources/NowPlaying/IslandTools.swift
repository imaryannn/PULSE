import AppKit
import EventKit
import SwiftUI

enum IslandTool: String, CaseIterable, Identifiable {
    case music = "Music", calendar = "Calendar", timer = "Timer", stopwatch = "Stopwatch", prompter = "Teleprompter"
    var id: Self { self }
    var icon: String {
        switch self {
        case .music: return "music.note"
        case .calendar: return "calendar"
        case .timer: return "timer"
        case .stopwatch: return "stopwatch"
        case .prompter: return "text.alignleft"
        }
    }
    var height: CGFloat {
        switch self {
        case .music: return 122
        case .calendar: return 365
        case .timer: return 208
        case .stopwatch: return 235
        case .prompter: return 318
        }
    }
}

@MainActor
final class IslandToolsModel: ObservableObject {
    @Published private(set) var page = IslandTool.music
    @Published var isCollapsing = false
    @Published var audioAvailable = false
    var prefersQuickTools = false
    @Published var month = Date()
    @Published var selectedCalendarDay = Date()
    @Published private(set) var timerSeconds: TimeInterval = 300
    @Published private(set) var timerRemaining: TimeInterval = 300
    @Published private(set) var timerUntil: Date?
    @Published private(set) var timerDone = false
    @Published private(set) var stopwatchStart: Date?
    @Published private(set) var stopwatchStored: TimeInterval = 0
    @Published private(set) var laps: [TimeInterval] = []
    @Published var script = ""
    @Published private(set) var promptStarted: Date?
    @Published private(set) var promptReading = false
    @Published private(set) var promptOffset: Double = 0
    @Published private(set) var promptSpeed: Double = 32
    @Published var promptFontSize: Double = 22
    @Published var promptMirrored = false
    var pageChanged: ((IslandTool) -> Void)?
    private var timerCompletion: Timer?

    func select(_ newPage: IslandTool) {
        guard page != newPage else { return }
        if page == .prompter { pausePrompt() }
        if newPage != .music { prefersQuickTools = false }
        page = newPage
        pageChanged?(newPage)
    }

    func step(_ direction: Int) {
        let pages = IslandTool.allCases
        guard let index = pages.firstIndex(of: page) else { return }
        let next = index + direction
        if pages.indices.contains(next) { select(pages[next]) }
    }

    func changeMonth(_ delta: Int) {
        if let date = Calendar.current.date(byAdding: .month, value: delta, to: month) { month = date }
    }

    func chooseTimer(_ minutes: Int) {
        timerCompletion?.invalidate()
        timerUntil = nil
        timerDone = false
        timerSeconds = Double(minutes * 60)
        timerRemaining = timerSeconds
    }

    func remaining(_ now: Date) -> Double {
        timerUntil.map { max(0, $0.timeIntervalSince(now)) } ?? timerRemaining
    }

    func toggleTimer() {
        if timerUntil != nil {
            timerRemaining = remaining(Date())
            timerUntil = nil
            timerCompletion?.invalidate()
            return
        }
        timerDone = false
        if timerRemaining <= 0 { timerRemaining = timerSeconds }
        let deadline = Date().addingTimeInterval(timerRemaining)
        timerUntil = deadline
        timerCompletion?.invalidate()
        let finish = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.completeTimer() }
        }
        timerCompletion = finish
        RunLoop.main.add(finish, forMode: .common)
    }

    func resetTimer() { chooseTimer(Int(timerSeconds / 60)) }

    private func completeTimer() {
        guard timerUntil != nil else { return }
        timerRemaining = 0
        timerUntil = nil
        timerDone = true
        timerCompletion = nil
        if let sound = NSSound(named: NSSound.Name("Glass")) { sound.play() }
    }

    func stopwatchElapsed(_ now: Date) -> Double {
        stopwatchStored + (stopwatchStart.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    func toggleStopwatch() {
        if stopwatchStart == nil { stopwatchStart = Date() }
        else {
            stopwatchStored = stopwatchElapsed(Date())
            stopwatchStart = nil
        }
    }

    func recordLap() {
        guard stopwatchStart != nil else { return }
        laps.append(stopwatchElapsed(Date()))
    }

    func resetStopwatch() { stopwatchStart = nil; stopwatchStored = 0; laps.removeAll() }

    func pasteScript() {
        if let copied = NSPasteboard.general.string(forType: .string), !copied.isEmpty {
            script = copied
            resetPrompt()
        }
    }

    func promptPosition(_ now: Date) -> Double {
        promptOffset + (promptStarted.map { max(0, now.timeIntervalSince($0)) * promptSpeed } ?? 0)
    }

    func pausePrompt() {
        promptOffset = promptPosition(Date())
        promptStarted = nil
    }

    func togglePrompt() {
        if promptStarted == nil {
            guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            promptReading = true
            promptStarted = Date()
        } else { pausePrompt() }
    }

    func editPrompt() {
        pausePrompt()
        promptReading = false
    }

    func resetPrompt() { promptStarted = nil; promptOffset = 0 }
    func changeSpeed(_ value: Double) {
        if promptStarted != nil {
            promptOffset = promptPosition(Date())
            promptStarted = Date()
        }
        promptSpeed = value
    }

    static func clock(_ value: Double, fractions: Bool = false) -> String {
        let cs = Int(max(0, min(359999.99, value)) * 100)
        let minutes = cs / 6000
        let full = String(format: "%02d:%02d", minutes, cs / 100 % 60)
        return fractions ? full + String(format: ".%02d", cs % 100) : full
    }
}

struct IslandToolsView: View {
    @ObservedObject var model: IslandToolsModel
    var inset: CGFloat
    var focusEditor: () -> Void
    var close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var agenda = IslandAgenda()
    @State private var contentVisible = false
    @State private var promptOptionsVisible = false

    var body: some View {
        VStack(spacing: 9) {
            Group {
                switch model.page {
                case .music: quickToolsPage
                case .calendar: IslandCalendarFade { calendarPage }
                case .timer: timerPage
                case .stopwatch: stopwatchPage
                case .prompter: prompterPage
                }
            }
            .id(model.page)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if model.page != .music {
                HStack(spacing: 7) {
                    ForEach(IslandTool.allCases) { page in
                        Button { model.select(page) } label: {
                            Circle()
                                .fill(page == model.page ? Color.white.opacity(0.85) : Color.white.opacity(0.28))
                                .frame(width: 4, height: 4).frame(width: 14, height: 12)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(page == .music && !model.audioAvailable ? "Quick Tools" : page.rawValue)
                            .accessibilityAddTraits(page == model.page ? .isSelected : [])
                            .help(page == .music && !model.audioAvailable ? "Quick Tools" : page.rawValue)
                    }
                }.disabled(model.isCollapsing)
            }
        }
        .onExitCommand(perform: close)
        .padding(.horizontal, 17).padding(.bottom, 10).padding(.top, inset + 9)
        // Animate content only. The black silhouette stays opaque underneath.
        .opacity(!model.isCollapsing && contentVisible ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { contentVisible = true }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.19), value: model.isCollapsing)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: model.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background(.black)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: inset > 0 ? 0 : 20,
                                         bottomLeadingRadius: 24, bottomTrailingRadius: 24,
                                         topTrailingRadius: inset > 0 ? 0 : 20))
        .preferredColorScheme(.dark)
    }

    private var quickToolsPage: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Quick Tools")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 7)
            HStack(spacing: 5) {
                ForEach(IslandTool.allCases.filter { $0 != .music }) { tool in
                    Button { model.select(tool) } label: {
                        VStack(spacing: 5) {
                            Image(systemName: tool.icon)
                                .font(.system(size: 16, weight: .medium))
                                .frame(height: 20)
                            Text(tool.rawValue)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, minHeight: 53)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.rawValue)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var calendarPage: some View {
        let cal = Calendar.current
        let days = cal.range(of: .day, in: .month, for: model.month)?.count ?? 0
        let start = cal.dateInterval(of: .month, for: model.month)?.start ?? model.month
        let offset = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        return VStack(spacing: 6) {
            HStack {
                Text(model.month.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                iconButton("Previous month", icon: "chevron.left") { model.changeMonth(-1) }
                iconButton("Today", icon: "dot.circle") { model.month = Date(); model.selectedCalendarDay = Date() }
                iconButton("Next month", icon: "chevron.right") { model.changeMonth(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                ForEach(0..<7, id: \.self) { index in
                    Text(symbols[(index + cal.firstWeekday - 1) % 7])
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
                ForEach(0..<(offset + days), id: \.self) { index in
                    if index < offset {
                        Color.clear.frame(height: 23).accessibilityHidden(true)
                    } else if let day = cal.date(byAdding: .day, value: index - offset, to: start) {
                        let selected = cal.isDate(day, inSameDayAs: model.selectedCalendarDay)
                        let today = cal.isDateInToday(day)
                        Button {
                            model.selectedCalendarDay = day
                        } label: {
                            Text(String(index - offset + 1))
                                .font(.system(size: 11, weight: today || selected ? .bold : .medium)).monospacedDigit()
                                .foregroundStyle(selected ? .black : .white)
                                .frame(width: 23, height: 23)
                                .background(selected ? .white : today ? .white.opacity(0.16) : .clear, in: Circle())
                                .contentShape(Circle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            Divider().overlay(.white.opacity(0.12))
            agendaPanel
        }
        .onAppear { agenda.refresh(for: model.selectedCalendarDay) }
        .onChange(of: model.selectedCalendarDay) { _, day in agenda.refresh(for: day) }
        .onDisappear { agenda.stopObserving() }
    }

    private var agendaPanel: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(model.selectedCalendarDay.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                if agenda.canRead {
                    iconButton("Refresh calendar events", icon: "arrow.clockwise") { agenda.refresh(for: model.selectedCalendarDay) }
                }
            }
            if agenda.canRead {
                if agenda.loading {
                    ProgressView().controlSize(.small).accessibilityLabel("Loading events")
                } else if agenda.entries.isEmpty {
                    Label("No events scheduled", systemImage: "calendar")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.vertical, 5)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(agenda.entries) { entry in
                                HStack(spacing: 8) {
                                    Circle().fill(.white.opacity(0.55)).frame(width: 4, height: 4)
                                    Text(entry.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                    Spacer(minLength: 5)
                                    Text(entry.isAllDay ? "All day" : entry.start.formatted(.dateTime.hour().minute()))
                                        .font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } else {
                HStack {
                    Text(agenda.error ?? (agenda.access == .denied || agenda.access == .restricted
                                         ? "Calendar access is off." : "Allow Calendar access to show your events."))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if agenda.access == .denied || agenda.access == .restricted {
                        capsule("Calendar Settings", icon: "gearshape") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } else {
                        capsule(agenda.requesting ? "Requesting…" : "Enable Calendar Access", icon: "calendar") {
                            agenda.requestAccess()
                        }.disabled(agenda.requesting)
                    }
                }
            }
        }.padding(.horizontal, 3).frame(maxWidth: .infinity, minHeight: 65, maxHeight: 94, alignment: .topLeading)
    }

    private var timerPage: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { clock in
            let remaining = model.remaining(clock.date)
            VStack(spacing: 8) {
                Text(model.timerDone ? "Timer complete" : "Timer").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Text(IslandToolsModel.clock(ceil(remaining)))
                    .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(model.timerDone ? .orange : .white)
                HStack(spacing: 7) {
                    ForEach([1, 5, 10, 25], id: \.self) { minutes in
                        Button("\(minutes)m") { model.chooseTimer(minutes) }
                            .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.white.opacity(model.timerSeconds == Double(minutes * 60) ? 0.22 : 0.09), in: Capsule())
                            .accessibilityAddTraits(model.timerSeconds == Double(minutes * 60) ? .isSelected : [])
                    }
                }
                HStack(spacing: 8) {
                    capsule(model.timerUntil != nil ? "Pause" : remaining != model.timerSeconds && remaining > 0 ? "Resume" : "Start",
                            icon: model.timerUntil == nil ? "play.fill" : "pause.fill", prominent: true, run: model.toggleTimer)
                    capsule("Reset", icon: "arrow.counterclockwise", run: model.resetTimer)
                }
            }.frame(maxWidth: .infinity)
        }
    }

    private var stopwatchPage: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: model.stopwatchStart == nil)) { clock in
            VStack(spacing: 8) {
                Text("Stopwatch").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Text(IslandToolsModel.clock(model.stopwatchElapsed(clock.date), fractions: true))
                    .font(.system(size: 33, weight: .semibold, design: .rounded)).monospacedDigit()
                HStack(spacing: 8) {
                    capsule(model.stopwatchStart == nil ? "Start" : "Stop",
                            icon: model.stopwatchStart == nil ? "play.fill" : "stop.fill", prominent: true, run: model.toggleStopwatch)
                    capsule("Lap", icon: "flag", run: model.recordLap).disabled(model.stopwatchStart == nil)
                    capsule("Reset", icon: "arrow.counterclockwise", run: model.resetStopwatch)
                }
                if let lap = model.laps.last {
                    let previous = model.laps.dropLast().last ?? 0
                    Text("Lap \(model.laps.count)   \(IslandToolsModel.clock(lap - previous, fractions: true))")
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity)
        }
    }

    private var prompterPage: some View {
        VStack(spacing: 10) {
            if model.promptReading {
                IslandPromptPlayback(model: model)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Script").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Button(action: model.pasteScript) {
                            Label("Paste", systemImage: "clipboard")
                                .font(.system(size: 11, weight: .medium))
                        }.buttonStyle(.plain)
                    }
                    ZStack(alignment: .topLeading) {
                        if model.script.isEmpty {
                            Text("Paste or type your script")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 5).padding(.top, 8)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $model.script)
                            .font(.system(size: 17))
                            .scrollContentBackground(.hidden)
                            .accessibilityLabel("Teleprompter script")
                            .simultaneousGesture(TapGesture().onEnded(focusEditor))
                            .onChange(of: model.script) { _, _ in model.resetPrompt() }
                    }
                }
                .padding(12)
                .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
            }
            if promptOptionsVisible {
                HStack(spacing: 8) {
                    Text("Text size").font(.system(size: 10, weight: .medium))
                    Slider(value: $model.promptFontSize, in: 16...38, step: 1)
                        .tint(.white).frame(width: 80).accessibilityLabel("Teleprompter text size")
                    Text("\(Int(model.promptFontSize))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Toggle("Mirror", isOn: $model.promptMirrored)
                        .toggleStyle(.checkbox).font(.system(size: 11))
                }
                .padding(.horizontal, 8)
            }
            HStack(spacing: 10) {
                let playing = model.promptStarted != nil
                let title = playing ? "Pause" : (model.promptReading && model.promptOffset > 0 ? "Resume" : "Read")
                capsule(title, icon: playing ? "pause.fill" : "play.fill",
                        prominent: true, run: model.togglePrompt)
                    .disabled(model.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if model.promptReading {
                    iconButton("Restart script", icon: "arrow.counterclockwise", run: model.resetPrompt)
                        .help("Restart script")
                    iconButton("Edit script", icon: "pencil", run: model.editPrompt)
                        .help("Edit script")
                }
                iconButton("Text size and mirror", icon: "textformat.size") {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { promptOptionsVisible.toggle() }
                }
                .help("Text size and mirror")
                .accessibilityAddTraits(promptOptionsVisible ? .isSelected : [])
                Spacer(minLength: 8)
                Image(systemName: "gauge.with.dots.needle.50percent").font(.system(size: 12))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                Slider(value: Binding(get: { model.promptSpeed }, set: model.changeSpeed), in: 12...100)
                    .tint(.white).frame(width: 76).accessibilityLabel("Scroll speed")
            }
        }
    }

    private func capsule(_ title: String, icon: String, prominent: Bool = false, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(prominent ? .black : .white).lineLimit(1)
                .padding(.horizontal, 10).frame(height: 26)
                .background(prominent ? .white : .white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    private func iconButton(_ label: String, icon: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .frame(width: 23, height: 23).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

// Let the outer Island expand behind the calendar instead of clipping
// visible rows as the panel grows. No offset or movement on the calendar itself.
private struct IslandCalendarFade<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .opacity(shown || reduceMotion ? 1 : 0)
            .allowsHitTesting(shown || reduceMotion)
            .accessibilityHidden(!shown && !reduceMotion)
            .transition(.asymmetric(insertion: .identity,
                                    removal: .opacity.animation(.easeOut(duration: 0.14))))
            .task {
                guard !reduceMotion else { return }
                do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
                withAnimation(.easeOut(duration: 0.19)) { shown = true }
            }
    }
}

private struct IslandPromptPlayback: View {
    @ObservedObject var model: IslandToolsModel
    @State private var textHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1 / 60, paused: model.promptStarted == nil)) { tick in
                let end = max(0, textHeight - geometry.size.height + 30)
                let y = min(end, model.promptPosition(tick.date))
                Text(model.script).font(.system(size: model.promptFontSize, weight: .medium))
                    .lineSpacing(8).fixedSize(horizontal: false, vertical: true)
                    .frame(width: max(1, geometry.size.width - 24), alignment: .leading)
                    .background(GeometryReader { proxy in
                        Color.clear.onAppear { textHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { _, value in textHeight = value }
                    })
                    .offset(x: 12, y: 12 - y)
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            }
        }
        .scaleEffect(x: model.promptMirrored ? -1 : 1, y: 1)
        .mask(alignment: .center) {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .black, location: 0.06),
                                   .init(color: .black, location: 0.86),
                                   .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}
