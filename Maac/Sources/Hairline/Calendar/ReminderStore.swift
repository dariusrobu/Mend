import Foundation
import SwiftUI

struct ReminderEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let due: Date?
    let hasTime: Bool
    var isCompleted = false

    /// EventKit due dates use Gregorian components. Date-only reminders are
    /// local calendar days, not instants that should shift into yesterday.
    /// Timed reminders honor an explicit zone; floating times use the local zone.
    static func resolveDue(_ components: DateComponents?, localCalendar: Calendar) -> (date: Date?, hasTime: Bool) {
        guard var components, components.year != nil, components.month != nil,
              components.day != nil else { return (nil, false) }
        let hasTime = components.hour != nil || components.minute != nil || components.second != nil
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = hasTime ? (components.timeZone ?? localCalendar.timeZone) : localCalendar.timeZone
        components.calendar = gregorian
        components.timeZone = gregorian.timeZone
        if !hasTime { components.hour = 0; components.minute = 0; components.second = 0 }
        return (gregorian.date(from: components), hasTime)
    }
}

struct ReminderDisplayOptions: Equatable {
    var showOverdue = false
    var showUndated = false

    init(showOverdue: Bool = false, showUndated: Bool = false) {
        self.showOverdue = showOverdue
        self.showUndated = showUndated
    }
    init(defaults: UserDefaults) {
        showOverdue = defaults.bool(forKey: "hairline.reminders.showOverdue")
        showUndated = defaults.bool(forKey: "hairline.reminders.showUndated")
    }
    func save(to defaults: UserDefaults) {
        defaults.set(showOverdue, forKey: "hairline.reminders.showOverdue")
        defaults.set(showUndated, forKey: "hairline.reminders.showUndated")
    }
    func showsOverdue(on date: Date, now: Date, calendar: Calendar) -> Bool {
        showOverdue && calendar.isDate(date, inSameDayAs: now)
    }
    func showsUndated(on date: Date, now: Date, calendar: Calendar) -> Bool {
        showUndated && calendar.isDate(date, inSameDayAs: now)
    }
}

struct ReminderAgendaGroups: Equatable {
    var due: [ReminderEntry] = []
    var overdue: [ReminderEntry] = []
    var undated: [ReminderEntry] = []
    var upcomingCount = 0
    var totalCount = 0

    static func normalized(_ entries: [ReminderEntry]) -> [ReminderEntry] {
        var seen = Set<String>()
        return entries.filter { !$0.isCompleted && seen.insert($0.id).inserted }.sorted {
            if $0.due != $1.due { return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            return $0.id < $1.id
        }
    }

    static func group(_ entries: [ReminderEntry], selectedDate: Date, now: Date, calendar: Calendar) -> Self {
        let today = calendar.startOfDay(for: now)
        let selected = calendar.startOfDay(for: selectedDate)
        let isToday = today == selected
        var result = Self()
        for reminder in entries {
            guard !reminder.isCompleted else { continue }
            result.totalCount += 1
            if let date = reminder.due {
                let day = calendar.startOfDay(for: date)
                if day == selected { result.due.append(reminder) }
                else if day < today && isToday { result.overdue.append(reminder) }
                else if day > today { result.upcomingCount += 1 }
            } else if isToday {
                result.undated.append(reminder)
            }
        }
        return result
    }
}

@MainActor
final class ReminderStore: ObservableObject {
    enum Status: Equatable { case inactive, loading, ready, denied, failed }
    @Published private(set) var status: Status = .inactive
    @Published private(set) var permission: AgendaAuthorization?
    @Published private(set) var permissionIsSessionGrant = false
    @Published private(set) var permissionReadFailed = false
    @Published private(set) var entries: [ReminderEntry] = []
    @Published private(set) var overdueEntries: [ReminderEntry] = []
    @Published private(set) var undatedEntries: [ReminderEntry] = []
    @Published private(set) var upcomingCount = 0
    @Published private(set) var totalCount = 0
    @Published private(set) var hasSnapshot = false
    @Published private(set) var pendingCompletionIDs = Set<String>()
    @Published private(set) var completionError: String?
    private var snapshot: [ReminderEntry] = []
    private let agenda: AgendaRefreshCoordinator
    private var request: AgendaFetchCancellation?
    private var generation = 0
    private var inFlightGeneration: Int?
    private var selectedDate = Calendar.current.startOfDay(for: Date())
    private var isVisible = false
    private var requestingAccess = false
    private let now: () -> Date
    private var creationInProgress = false

    init(agenda: AgendaRefreshCoordinator? = nil, now: @escaping () -> Date = Date.init) {
        self.now = now
        self.agenda = agenda ?? AgendaRefreshCoordinator()
        self.agenda.register(.reminders, invalidated: { [weak self] in
            self?.cancelRequest()
        }, refresh: { [weak self] in self?.fetch() })
    }

    func setVisible(_ visible: Bool, on date: Date) {
        let newlyVisible = visible && !isVisible
        isVisible = visible
        if !visible {
            updateDate(date)
            agenda.setVisible(.reminders, false)
            if inFlightGeneration != nil {
                cancelRequest()
                agenda.markDirty(.reminders)
            }
            return
        }
        let authorizationChanged = syncAuthorization()
        updateDate(date)
        if newlyVisible && permission == .authorized { projectSnapshot() }
        if authorizationChanged { agenda.markDirty(.reminders) }
        if newlyVisible {
            agenda.markDirty(.reminders)
        }
        agenda.setVisible(.reminders, true)
        if !newlyVisible && authorizationChanged { agenda.refreshIfDirty(.reminders) }
    }

    func activate() { activate(on: selectedDate) }

    func activate(on date: Date) {
        _ = syncAuthorization()
        updateDate(date)
        switch agenda.provider.authorization(for: .reminders) {
        case .authorized:
            if syncAuthorization() || status == .failed { agenda.markDirty(.reminders) }
            agenda.refreshIfDirty(.reminders)
        case .notDetermined:
            guard !requestingAccess else { return }
            requestingAccess = true
            permissionReadFailed = false
            setStatus(.loading)
            agenda.provider.requestAccess(for: .reminders) { [weak self] granted, error in
                guard let self else { return }
                self.requestingAccess = false
                if granted && self.agenda.provider.authorization(for: .reminders) == .authorized {
                    _ = self.syncAuthorization()
                    self.agenda.markDirty(.reminders, immediate: true)
                } else {
                    _ = self.syncAuthorization()
                    self.setStatus(error == nil ? .denied : .failed)
                }
            }
        case .denied:
            _ = syncAuthorization()
        }
    }

    /// One user click may complete only the specific visible incomplete item.
    /// Keep it displayed and disabled until EventKit confirms the committed save.
    func complete(_ id: String) {
        guard isVisible, !pendingCompletionIDs.contains(id) else { return }
        guard entries.contains(where: { $0.id == id }) ||
                overdueEntries.contains(where: { $0.id == id }) ||
                undatedEntries.contains(where: { $0.id == id }) else { return }
        _ = syncAuthorization()
        guard permission == .authorized else {
            completionError = ReminderCompletionResult.permissionDenied.errorMessage
            return
        }
        completionError = nil
        pendingCompletionIDs.insert(id)
        // Prevent pre-save reads from publishing obsolete data. The refresh
        // following a successful save will re-read the authoritative source.
        cancelRequest()
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Yield once so the pending state can be rendered by SwiftUI.
            await Task.yield()
            let result: ReminderCompletionResult
            if self.agenda.provider.authorization(for: .reminders) == .authorized {
                result = await self.agenda.provider.completeReminder(id: id)
            } else {
                result = .permissionDenied
            }
            self.pendingCompletionIDs.remove(id)
            _ = self.syncAuthorization()
            if let message = result.errorMessage {
                self.completionError = message
                // Do not remove the failed item. A provider may revoke access;
                // syncAuthorization above clears data only if actually revoked.
                if result == .notFound { self.agenda.markDirty(.reminders, immediate: true) }
                return
            }
            // This is a confirmed, committed save (or the item was completed
            // elsewhere), not an optimistic mutation.
            self.snapshot.removeAll { $0.id == id }
            if self.isVisible && self.permission == .authorized { self.projectSnapshot() }
            self.agenda.markDirty(.reminders, immediate: true)
        }
    }

    /// Called only by the explicit composer Save action. The composer can
    /// be open even when the hover panel has closed, so visibility is not
    /// required for this user-initiated write. Reads remain visibility gated.
    func createReminder(_ input: ReminderCreationInput) async -> ReminderCreationResult {
        guard input.isValid else { return .invalidTitle }
        guard !creationInProgress else { return .busy }
        _ = syncAuthorization()
        guard permission == .authorized else { return .permissionDenied }
        creationInProgress = true
        defer { creationInProgress = false }
        cancelRequest()
        let result = await agenda.provider.createReminder(input)
        _ = syncAuthorization()
        if result == .created {
            agenda.markDirty(.reminders, immediate: true)
        }
        return result
    }

    func dismissCompletionError() { completionError = nil }

    func refresh(on date: Date) {
        if isVisible { _ = syncAuthorization() }
        updateDate(date)
        agenda.markDirty(.reminders, immediate: true)
    }

    @discardableResult
    private func updateDate(_ date: Date) -> Bool {
        let day = Calendar.current.startOfDay(for: date)
        guard day != selectedDate else { return false }
        selectedDate = day
        if isVisible && permission == .authorized { projectSnapshot() }
        return true
    }
    /// Recheck privacy status on an explicit settings visit or return from
    /// System Settings. Hidden agenda stores never read any event content.
    func refreshPermissionStatus() {
        if syncAuthorization() { agenda.markDirty(.reminders, immediate: true) }
    }

    @discardableResult
    private func syncAuthorization() -> Bool {
        let current = agenda.provider.authorization(for: .reminders)
        let changed = current != permission
        if changed { permission = current }
        let session = agenda.provider.isSessionGrant(for: .reminders)
        if permissionIsSessionGrant != session { permissionIsSessionGrant = session }
        if changed && agenda.provider is LiveAgendaEventProvider {
            HairlineLog.record("agenda.reminders authorization=\(current)")
        }
        switch current {
        case .authorized:
            if permissionReadFailed { permissionReadFailed = false }
            if status != .failed { setStatus(.ready) }
        case .notDetermined:
            if !requestingAccess { setStatus(permissionReadFailed ? .failed : .inactive); clearData() }
        case .denied:
            if permissionReadFailed { permissionReadFailed = false }
            if !requestingAccess { setStatus(.denied) }
            clearData()
        }
        return changed
    }
    private func setStatus(_ updated: Status) { if status != updated { status = updated } }
    private func clearData() {
        cancelRequest()
        snapshot = []
        if hasSnapshot { hasSnapshot = false }
        if !entries.isEmpty { entries = [] }
        if !overdueEntries.isEmpty { overdueEntries = [] }
        if !undatedEntries.isEmpty { undatedEntries = [] }
        if upcomingCount != 0 { upcomingCount = 0 }
        if totalCount != 0 { totalCount = 0 }
    }

    private func projectSnapshot() {
        let groups = ReminderAgendaGroups.group(snapshot, selectedDate: selectedDate, now: now(), calendar: Calendar.current)
        if entries != groups.due { entries = groups.due }
        if overdueEntries != groups.overdue { overdueEntries = groups.overdue }
        if undatedEntries != groups.undated { undatedEntries = groups.undated }
        if upcomingCount != groups.upcomingCount { upcomingCount = groups.upcomingCount }
        if totalCount != groups.totalCount { totalCount = groups.totalCount }
    }
    private func cancelRequest() {
        // Invalidate before canceling, since EventKit can invoke an old callback
        // after cancellation. A date comparison cannot distinguish same-day jobs.
        generation &+= 1
        inFlightGeneration = nil
        let prior = request
        if prior != nil, agenda.provider is LiveAgendaEventProvider {
            HairlineLog.record("agenda.reminders canceled")
        }
        request = nil
        prior?.cancel()
    }
    private func fetch() {
        guard isVisible else { return }
        _ = syncAuthorization()
        guard permission == .authorized else { return }
        let calendar = Calendar.current
        cancelRequest()
        let token = generation
        inFlightGeneration = token
        if agenda.provider is LiveAgendaEventProvider {
            HairlineLog.record("agenda.reminders fetch_started")
        }
        let newRequest = agenda.provider.fetchReminders(calendar: calendar) { [weak self] results in
            guard let self, self.isVisible, self.inFlightGeneration == token, self.generation == token else { return }
            self.inFlightGeneration = nil
            self.request = nil
            guard self.agenda.provider.authorization(for: .reminders) == .authorized else {
                _ = self.syncAuthorization(); return
            }
            if let results {
                _ = self.syncAuthorization()
                let normalized = ReminderAgendaGroups.normalized(results)
                let changed = self.snapshot != normalized
                if changed { self.snapshot = normalized }
                if !self.hasSnapshot { self.hasSnapshot = true }
                self.projectSnapshot()
                if self.agenda.provider is LiveAgendaEventProvider {
                    HairlineLog.record("agenda.reminders fetched incomplete=\(self.totalCount) due=\(self.entries.count) overdue=\(self.overdueEntries.count) no_date=\(self.undatedEntries.count) upcoming=\(self.upcomingCount) changed=\(changed)")
                }
                self.setStatus(.ready)
            } else {
                // A failed fetch is not evidence that reminders were deleted.
                // Retain the previous snapshot and retry only on a change/reopen/manual request.
                if self.agenda.provider is LiveAgendaEventProvider {
                    HairlineLog.record("agenda.reminders fetch_failed")
                }
                if self.agenda.provider.discardSessionGrantAfterFailedRead(for: .reminders) {
                    self.permissionReadFailed = true
                    _ = self.syncAuthorization()
                    // A provisional OS callback isn't a persistent grant. If
                    // the actual read fails, stop and require explicit action.
                    self.setStatus(.failed)
                } else {
                    self.setStatus(.failed)
                    self.agenda.markDirty(.reminders)
                }
            }
        }
        // Supports deterministic, synchronous test providers as well as EventKit.
        if inFlightGeneration == token { request = newRequest }
    }
}
