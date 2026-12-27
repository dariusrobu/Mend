import AppKit
import EventKit
import Foundation

enum AgendaConsumer: CaseIterable, Hashable { case calendar, reminders }
enum AgendaAuthorization: Equatable { case notDetermined, authorized, denied }

/// The native request callback can report success before the static status
/// reflects it. Honor that explicit OS confirmation only for the lifetime of
/// this particular EventKit store. Never persist it or override denial.
/// A later authoritative status supersedes and clears any provisional grant.
struct AgendaSessionAuthorization {
    private var grants = Set<AgendaConsumer>()

    mutating func recordCallback(_ consumer: AgendaConsumer, granted: Bool, raw: AgendaAuthorization) {
        if granted && raw == .notDetermined { grants.insert(consumer) }
        else { grants.remove(consumer) }
    }
    mutating func resolve(_ consumer: AgendaConsumer, raw: AgendaAuthorization) -> AgendaAuthorization {
        guard raw == .notDetermined else {
            grants.remove(consumer)
            return raw
        }
        return grants.contains(consumer) ? .authorized : .notDetermined
    }
    func isProvisional(_ consumer: AgendaConsumer) -> Bool { grants.contains(consumer) }
    @discardableResult
    mutating func discard(_ consumer: AgendaConsumer) -> Bool { grants.remove(consumer) != nil }
}


@MainActor
enum AgendaPrivacySettings {
    static func open(_ consumer: AgendaConsumer) {
        let pane = consumer == .calendar ? "Privacy_Calendars" : "Privacy_Reminders"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)"),
           NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}

enum ReminderCreationResult: Equatable {
    case created, permissionDenied, noWritableDefaultList, invalidTitle, saveFailed, busy

    var errorMessage: String? {
        switch self {
        case .created: return nil
        case .permissionDenied: return "Reminders access is not allowed. Check Hairline Settings."
        case .noWritableDefaultList: return "No writable default reminder list. Choose a default list in Apple Reminders and try again."
        case .invalidTitle: return "Enter a title between 1 and 500 characters."
        case .saveFailed: return "Could not save this reminder. Please try again."
        case .busy: return "A reminder is being saved. Please wait."
        }
    }
}

enum ReminderCompletionResult: Equatable {
    case completed, alreadyCompleted, permissionDenied, notFound, readOnly, saveFailed

    var errorMessage: String? {
        switch self {
        case .completed, .alreadyCompleted: return nil
        case .permissionDenied: return "Reminders access is not allowed. Check System Settings."
        case .notFound: return "This reminder is no longer available. Refresh and try again."
        case .readOnly: return "This reminder belongs to a read-only list."
        case .saveFailed: return "Could not complete the reminder. It has not been removed from Hairline. Try again."
        }
    }
}

struct AgendaCalendarChoice: Equatable {
    let calendarIdentifier: String
    let title: String
}
struct AgendaCalendarSnapshot {
    let calendars: [AgendaCalendarChoice]
    let events: [CalendarEntry]
}

/// The cancellation token hides EventKit's opaque fetch request from the model.
@MainActor
final class AgendaFetchCancellation {
    private var cancelAction: (() -> Void)?
    init(_ cancel: @escaping () -> Void) { cancelAction = cancel }
    func cancel() { let action = cancelAction; cancelAction = nil; action?() }
}

/// EventKit boundary. Reads are passive; writes only follow an explicit
/// per-item checkbox or explicit Add Reminder/Add Event Save action. Tests
/// use synthetic data.
@MainActor
protocol AgendaEventProviding: AnyObject {
    var onChange: (() -> Void)? { get set }
    func setObservingChanges(_ value: Bool)
    func authorization(for consumer: AgendaConsumer) -> AgendaAuthorization
    func isSessionGrant(for consumer: AgendaConsumer) -> Bool
    @discardableResult func discardSessionGrantAfterFailedRead(for consumer: AgendaConsumer) -> Bool
    func requestAccess(for consumer: AgendaConsumer, completion: @escaping @MainActor @Sendable (Bool, Error?) -> Void)
    func calendarSnapshot(from start: Date, to end: Date, selectedIDs: Set<String>) -> AgendaCalendarSnapshot
    func fetchReminders(calendar: Calendar,
                        completion: @escaping @MainActor @Sendable ([ReminderEntry]?) -> Void) -> AgendaFetchCancellation?
    func completeReminder(id: String) async -> ReminderCompletionResult
    func createReminder(_ input: ReminderCreationInput) async -> ReminderCreationResult
    func eventCreationTargets(selectedIDs: Set<String>) -> EventCreationTargets
    func createEvent(_ input: EventCreationInput) async -> EventCreationResult
}

extension AgendaEventProviding {
    // Test/synthetic providers need no OS notification observer.
    func setObservingChanges(_ value: Bool) {}
}

/// One lazy EventKit store and one notification observer for the entire Hairline
/// agenda. All returned UI data are immutable values; stale EK objects never
/// escape the provider. No database or permission query occurs at startup.
@MainActor
final class LiveAgendaEventProvider: AgendaEventProviding {
    var onChange: (() -> Void)?
    private var store: EKEventStore?
    private var observer: NSObjectProtocol?
    private var observingChanges = true
    private var sessionAuthorization = AgendaSessionAuthorization()

    private func eventStore() -> EKEventStore {
        if let store { return store }
        let eventStore = EKEventStore()
        store = eventStore
        installObserverIfNeeded()
        return eventStore
    }

    /// Retain the EventKit store and its in-memory permission state when
    /// merely hidden, but detach the broad notification subscription when no
    /// consumer is visible. Explicit permission/creation operations remain
    /// valid; reopening callers always mark their cached snapshot dirty.
    func setObservingChanges(_ value: Bool) {
        guard observingChanges != value else { return }
        observingChanges = value
        if value { installObserverIfNeeded() }
        else if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    private func installObserverIfNeeded() {
        guard observingChanges, store != nil, observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged,
                                                          object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.observingChanges else { return }
                self.onChange?()
            }
        }
        HairlineLog.record("agenda.eventkit observer_registered=true scope=all_stores")
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func rawAuthorization(for consumer: AgendaConsumer) -> AgendaAuthorization {
        let type: EKEntityType = consumer == .calendar ? .event : .reminder
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess, .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }
    func authorization(for consumer: AgendaConsumer) -> AgendaAuthorization {
        sessionAuthorization.resolve(consumer, raw: rawAuthorization(for: consumer))
    }
    func isSessionGrant(for consumer: AgendaConsumer) -> Bool {
        _ = authorization(for: consumer)
        return sessionAuthorization.isProvisional(consumer)
    }
    @discardableResult
    func discardSessionGrantAfterFailedRead(for consumer: AgendaConsumer) -> Bool {
        _ = authorization(for: consumer)
        let discarded = sessionAuthorization.discard(consumer)
        if discarded { HairlineLog.record("agenda.\(consumer) session_grant_discarded reason=read_failed") }
        return discarded
    }
    func requestAccess(for consumer: AgendaConsumer, completion: @escaping @MainActor @Sendable (Bool, Error?) -> Void) {
        // This method is reached only from an explicit Enable button. Bring
        // the regular app forward so a privacy prompt is not hidden behind the
        // nonactivating Hairline panel; no automatic activation on a read.
        NSApplication.shared.activate(ignoringOtherApps: true)
        HairlineLog.record("agenda.\(consumer) permission_request")
        let store = eventStore()
        let callback: @Sendable (Bool, Error?) -> Void = { [weak self] granted, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let raw = self.rawAuthorization(for: consumer)
                self.sessionAuthorization.recordCallback(consumer, granted: granted && error == nil, raw: raw)
                let effective = self.authorization(for: consumer)
                HairlineLog.record("agenda.\(consumer) permission_result granted=\(granted) error=\(error != nil) raw=\(raw) effective=\(effective) session_grant=\(self.sessionAuthorization.isProvisional(consumer))")
                completion(granted && error == nil && effective == .authorized, error)
            }
        }
        switch consumer {
        case .calendar: store.requestFullAccessToEvents(completion: callback)
        case .reminders: store.requestFullAccessToReminders(completion: callback)
        }
    }
    func calendarSnapshot(from start: Date, to end: Date, selectedIDs: Set<String>) -> AgendaCalendarSnapshot {
        guard authorization(for: .calendar) == .authorized else { return AgendaCalendarSnapshot(calendars: [], events: []) }
        let store = eventStore()
        // Re-read calendar objects on every invalidation. Do not refresh remote
        // sources or create recurring timers; EventKit posts changes when synced.
        let calendars = store.calendars(for: .event).sorted {
            let comparison = $0.title.localizedStandardCompare($1.title)
            if comparison == .orderedSame { return $0.calendarIdentifier < $1.calendarIdentifier }
            return comparison == .orderedAscending
        }
        let choices = calendars.map { AgendaCalendarChoice(calendarIdentifier: $0.calendarIdentifier, title: $0.title) }
        let selected = calendars.filter { selectedIDs.contains($0.calendarIdentifier) }
        guard !selected.isEmpty else { return AgendaCalendarSnapshot(calendars: choices, events: []) }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: selected)
        let events = store.events(matching: predicate).map { event in
            // Recurring instances may share an identifier; discriminate by start.
            CalendarEntry(id: "\(event.eventIdentifier ?? event.calendarItemIdentifier):\(event.startDate.timeIntervalSinceReferenceDate)",
                          title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                          calendarName: event.calendar.title, allDay: event.isAllDay)
        }
        return AgendaCalendarSnapshot(calendars: choices, events: events)
    }
    func fetchReminders(calendar: Calendar,
                        completion: @escaping @MainActor @Sendable ([ReminderEntry]?) -> Void) -> AgendaFetchCancellation? {
        guard authorization(for: .reminders) == .authorized else { completion(nil); return nil }
        let store = eventStore()
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let request = store.fetchReminders(matching: predicate) { reminders in
            let values = reminders?.compactMap { reminder -> ReminderEntry? in
                guard !reminder.isCompleted else { return nil }
                let resolved = ReminderEntry.resolveDue(reminder.dueDateComponents, localCalendar: calendar)
                return ReminderEntry(id: reminder.calendarItemIdentifier, title: reminder.title ?? "Untitled reminder",
                                     due: resolved.date, hasTime: resolved.hasTime)
            }
            Task { @MainActor in completion(values) }
        }
        return AgendaFetchCancellation { store.cancelFetchRequest(request) }
    }
    /// Only ReminderStore's explicit per-row action calls this method.
    /// No new reminder is created, and no title, due date, list or notes changed.
    func completeReminder(id: String) async -> ReminderCompletionResult {
        guard authorization(for: .reminders) == .authorized else { return .permissionDenied }
        let store = eventStore()
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder,
              reminder.calendarItemIdentifier == id, reminder.refresh() else {
            return .notFound
        }
        guard authorization(for: .reminders) == .authorized else { return .permissionDenied }
        if reminder.isCompleted { return .alreadyCompleted }
        guard reminder.calendar?.allowsContentModifications == true else { return .readOnly }
        // EventKit manages completionDate when isCompleted becomes true.
        reminder.isCompleted = true
        do {
            try store.save(reminder, commit: true)
            HairlineLog.record("agenda.reminders completion_saved")
            return .completed
        } catch {
            // Discard only this object's dirty in-memory state, never reset
            // TCC or commit any unrelated changes.
            reminder.rollback()
            let denied = authorization(for: .reminders) != .authorized
            HairlineLog.record("agenda.reminders completion_failed permission_denied=\(denied)")
            return denied ? .permissionDenied : .saveFailed
        }
    }

    /// Create exactly one reminder in the person's existing default list.
    /// No new list, event, alarm or other record is invented.
    func createReminder(_ input: ReminderCreationInput) async -> ReminderCreationResult {
        guard input.isValid else { return .invalidTitle }
        guard authorization(for: .reminders) == .authorized else { return .permissionDenied }
        let store = eventStore()
        guard let list = store.defaultCalendarForNewReminders(),
              list.allowsContentModifications,
              list.allowedEntityTypes.contains(.reminder) else { return .noWritableDefaultList }
        guard authorization(for: .reminders) == .authorized else { return .permissionDenied }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = input.title
        reminder.dueDateComponents = input.due
        do {
            try store.save(reminder, commit: true)
            HairlineLog.record("agenda.reminders creation_saved has_date=\(input.due != nil) has_time=\(input.due?.hour != nil)")
            return .created
        } catch {
            // The new object is not retained or reused. Reset discards only
            // this object's uncommitted state, not the EventKit store or TCC.
            reminder.reset()
            let denied = authorization(for: .reminders) != .authorized
            HairlineLog.record("agenda.reminders creation_failed permission_denied=\(denied)")
            return denied ? .permissionDenied : .saveFailed
        }
    }

    /// Read writable event calendars only when Add Event is explicitly opened.
    func eventCreationTargets(selectedIDs: Set<String>) -> EventCreationTargets {
        guard authorization(for: .calendar) == .authorized else { return EventCreationTargets(choices: [], preferredID: nil) }
        let store = eventStore()
        let choices = store.calendars(for: .event)
            .filter { $0.allowsContentModifications && $0.allowedEntityTypes.contains(.event) }
            .map { AgendaCalendarChoice(calendarIdentifier: $0.calendarIdentifier, title: $0.title) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return EventCreationTargets.select(choices: choices, selectedIDs: selectedIDs,
                                           systemDefaultID: store.defaultCalendarForNewEvents?.calendarIdentifier)
    }

    /// Save a single new event, exact user-confirmed calendar and time only.
    /// Never change calendar selection, existing events or add attendees.
    func createEvent(_ input: EventCreationInput) async -> EventCreationResult {
        guard input.isValid else { return .invalidInput }
        guard authorization(for: .calendar) == .authorized else { return .permissionDenied }
        let store = eventStore()
        guard let calendar = store.calendar(withIdentifier: input.calendarID),
              calendar.allowsContentModifications,
              calendar.allowedEntityTypes.contains(.event) else { return .calendarUnavailable }
        guard authorization(for: .calendar) == .authorized else { return .permissionDenied }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = input.title
        event.startDate = input.start
        event.endDate = input.end
        event.isAllDay = input.allDay
        do {
            try store.save(event, span: .thisEvent, commit: true)
            HairlineLog.record("agenda.calendar creation_saved all_day=\(input.allDay)")
            return .created
        } catch {
            event.reset()
            let denied = authorization(for: .calendar) != .authorized
            HairlineLog.record("agenda.calendar creation_failed permission_denied=\(denied)")
            return denied ? .permissionDenied : .saveFailed
        }
    }

}

/// Coalesce EventKit's broad change notifications once across both consumers.
/// Hidden consumers become dirty but never fetch; opening them drains the dirty
/// state once. Explicit navigation and manual refresh can drain immediately.
@MainActor
final class AgendaRefreshCoordinator {
    let provider: AgendaEventProviding
    private var dirty = Set(AgendaConsumer.allCases)
    private var visible = Set<AgendaConsumer>()
    private var refetch: [AgendaConsumer: () -> Void] = [:]
    private var invalidate: [AgendaConsumer: () -> Void] = [:]
    private var pending: Task<Void, Never>?
    private let debounceNanoseconds: UInt64
    private var notificationCount = 0

    init(provider: AgendaEventProviding? = nil, debounceNanoseconds: UInt64 = 400_000_000) {
        self.provider = provider ?? LiveAgendaEventProvider()
        self.debounceNanoseconds = debounceNanoseconds
        self.provider.onChange = { [weak self] in self?.sourceChanged() }
        self.provider.setObservingChanges(false)
    }
    deinit { pending?.cancel() }

    func register(_ consumer: AgendaConsumer, invalidated: (() -> Void)? = nil,
                  refresh: @escaping () -> Void) {
        refetch[consumer] = refresh
        invalidate[consumer] = invalidated
    }
    func setVisible(_ consumer: AgendaConsumer, _ value: Bool) {
        if value {
            let wasEmpty = visible.isEmpty
            if visible.insert(consumer).inserted {
                if wasEmpty { provider.setObservingChanges(true) }
                if provider is LiveAgendaEventProvider {
                    HairlineLog.record("agenda.\(consumer) visible=true")
                }
                refreshIfDirty(consumer)
            }
        } else {
            guard visible.remove(consumer) != nil else { return }
            if provider is LiveAgendaEventProvider {
                HairlineLog.record("agenda.\(consumer) visible=false")
            }
            if visible.isEmpty {
                pending?.cancel(); pending = nil
                provider.setObservingChanges(false)
                dirty.formUnion(AgendaConsumer.allCases)
            }
        }
    }
    func markDirty(_ consumer: AgendaConsumer, immediate: Bool = false) {
        dirty.insert(consumer)
        if immediate { refreshIfDirty(consumer) }
    }
    func refreshIfDirty(_ consumer: AgendaConsumer) {
        guard visible.contains(consumer), let handler = refetch[consumer], dirty.remove(consumer) != nil else { return }
        handler()
    }
    private func sourceChanged() {
        guard !visible.isEmpty else { dirty.formUnion(AgendaConsumer.allCases); return }
        notificationCount &+= 1
        if provider is LiveAgendaEventProvider, pending == nil {
            HairlineLog.record("agenda.eventkit notification count=\(notificationCount) visible_consumers=\(visible.count)")
        }
        dirty.formUnion(AgendaConsumer.allCases)
        // Canceled, stale same-day responses must not publish during debounce.
        for consumer in visible { invalidate[consumer]?() }
        pending?.cancel()
        guard !visible.isEmpty else { pending = nil; return }
        let delay = debounceNanoseconds
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            if self.provider is LiveAgendaEventProvider {
                HairlineLog.record("agenda.eventkit drain notifications_total=\(self.notificationCount) visible_consumers=\(self.visible.count)")
            }
            for consumer in AgendaConsumer.allCases { self.refreshIfDirty(consumer) }
        }
    }
}
