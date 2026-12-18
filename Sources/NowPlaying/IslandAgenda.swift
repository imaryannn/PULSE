import Combine
import EventKit
import Foundation

struct IslandAgendaEntry: Identifiable, Sendable {
    let id: String
    let title: String
    let start: Date
    let isAllDay: Bool
}

// EventKit reads can touch disk. Keep its read store on a serial queue
// and send only value types back to the main-actor view model.
private final class IslandAgendaReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "pulse.island.agenda", qos: .userInitiated)
    private lazy var store = EKEventStore()

    func entries(from start: Date, to end: Date) async -> [IslandAgendaEntry] {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let query = store.predicateForEvents(withStart: start, end: end, calendars: nil)
                let entries = store.events(matching: query)
                    .sorted { if $0.isAllDay != $1.isAllDay { return $0.isAllDay }; return $0.startDate < $1.startDate }
                    .map {
                        IslandAgendaEntry(id: ($0.eventIdentifier ?? $0.calendarItemIdentifier) + ":" + String($0.startDate.timeIntervalSince1970),
                                          title: $0.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "Untitled event",
                                          start: $0.startDate, isAllDay: $0.isAllDay)
                    }
                continuation.resume(returning: entries)
            }
        }
    }
}

@MainActor
final class IslandAgenda: ObservableObject {
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var entries: [IslandAgendaEntry] = []
    @Published private(set) var requesting = false
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private lazy var store = EKEventStore()
    private var date = Date()
    private var changes: AnyCancellable?
    private let reader = IslandAgendaReader()
    private var refreshTask: Task<Void, Never>?

    var canRead: Bool { access == .fullAccess }

    func refresh(for day: Date) {
        refreshTask?.cancel()
        date = day
        access = EKEventStore.authorizationStatus(for: .event)
        guard canRead else { loading = false; entries = []; return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            loading = false
            entries = []
            return
        }
        entries = []
        loading = true
        refreshTask = Task { [weak self, reader] in
            guard !Task.isCancelled else { return }
            let result = await reader.entries(from: start, to: end)
            guard !Task.isCancelled, let self else { return }
            self.entries = result
            self.loading = false
        }
        if changes == nil {
            changes = NotificationCenter.default.publisher(for: .EKEventStoreChanged)
                .receive(on: DispatchQueue.main).sink { [weak self] _ in
                    guard let self else { return }
                    self.refresh(for: self.date)
                }
        }
    }

    func requestAccess() {
        guard !requesting else { return }
        requesting = true
        error = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.requesting = false; self.refresh(for: self.date) }
            do { _ = try await self.store.requestFullAccessToEvents() }
            catch { self.error = "Calendar access couldn’t be enabled." }
        }
    }

    func stopObserving() {
        refreshTask?.cancel()
        refreshTask = nil
        loading = false
        changes?.cancel()
        changes = nil
        entries = []
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
