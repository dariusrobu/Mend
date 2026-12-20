import EventKit
import Foundation

struct ReminderEntry: Identifiable {
    let id: String
    let title: String
    let due: Date
    let hasTime: Bool
}

@MainActor
final class ReminderStore: ObservableObject {
    enum Status { case inactive, loading, ready, denied, failed }
    @Published private(set) var status: Status = .inactive
    @Published private(set) var entries: [ReminderEntry] = []
    private let store = EKEventStore()
    private var request: Any?
    private var queriedDate: Date?

    func activate(on date: Date) {
        guard case .inactive = status else { refresh(on: date); return }
        status = .loading
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .authorized:
            status = .ready
            refresh(on: date)
        case .notDetermined:
            store.requestFullAccessToReminders { [weak self] granted, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.status = granted ? .ready : .denied
                    if granted { self.refresh(on: date) }
                }
            }
        default:
            status = .denied
        }
    }

    func refresh(on date: Date) {
        guard case .ready = status else { return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        queriedDate = start
        if let request { store.cancelFetchRequest(request) }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: start,
                                                               ending: end, calendars: nil)
        request = store.fetchReminders(matching: predicate) { [weak self] reminders in
            let entries = reminders?.compactMap { reminder -> ReminderEntry? in
                guard let components = reminder.dueDateComponents,
                      let due = calendar.date(from: components),
                      due >= start, due < end else { return nil }
                return ReminderEntry(id: reminder.calendarItemIdentifier,
                                     title: reminder.title ?? "Untitled reminder", due: due,
                                     hasTime: components.hour != nil)
            }.sorted { $0.due < $1.due }
            Task { @MainActor [weak self] in
                guard let self, self.queriedDate == start else { return }
                self.request = nil
                if let entries { self.entries = entries }
                else { self.entries = []; self.status = .failed }
            }
        }
    }
}
