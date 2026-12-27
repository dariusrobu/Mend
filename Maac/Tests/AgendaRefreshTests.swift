import Foundation
import Combine

@MainActor
private final class FakeAgendaProvider: AgendaEventProviding {
    final class Request {
        let completion: @MainActor @Sendable ([ReminderEntry]?) -> Void
        var cancelled = false
        init(completion: @escaping @MainActor @Sendable ([ReminderEntry]?) -> Void) {
            self.completion = completion
        }
    }
    var onChange: (() -> Void)?
    var observationChanges: [Bool] = []
    func setObservingChanges(_ value: Bool) { observationChanges.append(value) }
    var permissions: [AgendaConsumer: AgendaAuthorization] = [.calendar: .authorized, .reminders: .authorized]
    var requests: [Request] = []
    var calendarQueries: [(Date, Date, Set<String>)] = []
    var events: [CalendarEntry] = []
    var accessRequests: [AgendaConsumer] = []
    var completionIDs: [String] = []
    var creationInputs: [ReminderCreationInput] = []
    var creationCallback: CheckedContinuation<ReminderCreationResult, Never>?
    var eventCreationInputs: [EventCreationInput] = []
    var eventCreationCallback: CheckedContinuation<EventCreationResult, Never>?
    var writableEventCalendars = [AgendaCalendarChoice(calendarIdentifier: "fake-calendar", title: "Synthetic"), AgendaCalendarChoice(calendarIdentifier: "other-calendar", title: "Other")]
    var defaultEventCalendarID: String? = "other-calendar"
    var completionCallbacks: [String: CheckedContinuation<ReminderCompletionResult, Never>] = [:]
    var accessCallbacks: [AgendaConsumer: @MainActor @Sendable (Bool, Error?) -> Void] = [:]
    private var sessionAuthorization = AgendaSessionAuthorization()
    func authorization(for consumer: AgendaConsumer) -> AgendaAuthorization {
        sessionAuthorization.resolve(consumer, raw: permissions[consumer] ?? .notDetermined)
    }
    func isSessionGrant(for consumer: AgendaConsumer) -> Bool {
        _ = authorization(for: consumer)
        return sessionAuthorization.isProvisional(consumer)
    }
    func discardSessionGrantAfterFailedRead(for consumer: AgendaConsumer) -> Bool {
        _ = authorization(for: consumer)
        return sessionAuthorization.discard(consumer)
    }
    func requestAccess(for consumer: AgendaConsumer, completion: @escaping @MainActor @Sendable (Bool, Error?) -> Void) {
        accessRequests.append(consumer); accessCallbacks[consumer] = completion
    }
    func calendarSnapshot(from start: Date, to end: Date, selectedIDs: Set<String>) -> AgendaCalendarSnapshot {
        precondition(authorization(for: .calendar) == .authorized)
        calendarQueries.append((start, end, selectedIDs))
        return AgendaCalendarSnapshot(calendars: [AgendaCalendarChoice(calendarIdentifier: "fake-calendar", title: "Synthetic")],
                                      events: selectedIDs.contains("fake-calendar") ? events.filter { $0.start < end && $0.end > start } : [])
    }
    func fetchReminders(calendar: Calendar,
                        completion: @escaping @MainActor @Sendable ([ReminderEntry]?) -> Void) -> AgendaFetchCancellation? {
        precondition(authorization(for: .reminders) == .authorized)
        let request = Request(completion: completion)
        requests.append(request)
        return AgendaFetchCancellation { request.cancelled = true }
    }
    func completeReminder(id: String) async -> ReminderCompletionResult {
        guard authorization(for: .reminders) == .authorized else { return .permissionDenied }
        completionIDs.append(id)
        return await withCheckedContinuation { completionCallbacks[id] = $0 }
    }
    func createReminder(_ input: ReminderCreationInput) async -> ReminderCreationResult {
        guard authorization(for: .reminders) == .authorized else { return .permissionDenied }
        creationInputs.append(input)
        return await withCheckedContinuation { creationCallback = $0 }
    }
    func eventCreationTargets(selectedIDs: Set<String>) -> EventCreationTargets {
        guard authorization(for: .calendar) == .authorized else { return EventCreationTargets(choices: [], preferredID: nil) }
        return EventCreationTargets.select(choices: writableEventCalendars, selectedIDs: selectedIDs, systemDefaultID: defaultEventCalendarID)
    }
    func createEvent(_ input: EventCreationInput) async -> EventCreationResult {
        guard authorization(for: .calendar) == .authorized else { return .permissionDenied }
        eventCreationInputs.append(input)
        return await withCheckedContinuation { eventCreationCallback = $0 }
    }
    func finishEventCreation(_ result: EventCreationResult) {
        let callback = eventCreationCallback
        eventCreationCallback = nil
        callback?.resume(returning: result)
    }
    func finishCreation(_ result: ReminderCreationResult) {
        let callback = creationCallback
        creationCallback = nil
        callback?.resume(returning: result)
    }
    func finishCompletion(_ id: String, result: ReminderCompletionResult) {
        completionCallbacks.removeValue(forKey: id)?.resume(returning: result)
    }
    func changed() { onChange?() }
    func complete(_ index: Int, with entries: [ReminderEntry]?) { requests[index].completion(entries) }
    func grant(_ consumer: AgendaConsumer, laggingStatus: Bool = false) {
        if !laggingStatus { permissions[consumer] = .authorized }
        sessionAuthorization.recordCallback(consumer, granted: true, raw: permissions[consumer] ?? .notDetermined)
        accessCallbacks.removeValue(forKey: consumer)?(authorization(for: consumer) == .authorized, nil)
    }
}

@main
struct AgendaRefreshTests {
    @MainActor static func main() async {
        let suiteName = "Mend.synthetic.agenda.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(["fake-calendar"], forKey: "hairline.selectedCalendars")
        let date = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: date)!
        let nextMonth = Calendar.current.date(byAdding: .month, value: 1, to: date)!
        func event(_ id: String, _ title: String, hour: Int) -> CalendarEntry {
            CalendarEntry(id: id, title: title, start: date.addingTimeInterval(Double(hour * 3600)),
                          end: date.addingTimeInterval(Double((hour + 1) * 3600)), calendarName: "Synthetic", allDay: false)
        }
        func reminder(_ id: String, _ title: String, day: Date = date) -> ReminderEntry {
            ReminderEntry(id: id, title: title, due: day.addingTimeInterval(3600), hasTime: true)
        }
        func until(_ condition: () -> Bool, _ message: String) async {
            for _ in 0..<120 {
                if condition() { return }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            precondition(condition(), message)
        }
        let provider = FakeAgendaProvider()
        let agenda = AgendaRefreshCoordinator(provider: provider, debounceNanoseconds: 60_000_000)
        let calendars = CalendarStore(agenda: agenda, defaults: defaults)
        let reminders = ReminderStore(agenda: agenda)
        provider.events = [event("a", "Original", hour: 9)]
        precondition(provider.calendarQueries.isEmpty && provider.requests.isEmpty && provider.accessRequests.isEmpty, "startup is read-free/prompt-free")
        precondition(provider.observationChanges == [false], "no notification observer before first visible consumer")
        calendars.setVisible(true, around: date)
        reminders.setVisible(true, on: date)
        precondition(provider.calendarQueries.count == 1 && provider.requests.count == 1)
        precondition(provider.observationChanges == [false,true], "one observer for both surfaces")
        let before = reminder("r1", "Original reminder")
        let completing = reminder("r2", "Will complete")
        provider.complete(0, with: [before, completing])
        precondition(reminders.entries == [before, completing])
        var calendarUpdates = 0, reminderUpdates = 0
        let c1 = calendars.$days.dropFirst().sink { _ in calendarUpdates += 1 }
        let c2 = reminders.$entries.dropFirst().sink { _ in reminderUpdates += 1 }
        let edited = reminder("r1", "Edited reminder")
        let added = reminder("r3", "Added reminder")
        provider.events = [event("a", "Edited", hour: 10), event("b", "Added", hour: 12)]
        provider.changed(); provider.changed(); provider.changed()
        // Re-running overlay sync while visible must not bypass the debounce.
        calendars.setVisible(true, around: date)
        reminders.setVisible(true, on: date)
        precondition(provider.calendarQueries.count == 1 && provider.requests.count == 1)
        await until({ provider.calendarQueries.count == 2 && provider.requests.count == 2 }, "one debounced batch for a burst")
        provider.complete(1, with: [edited, added])
        precondition(calendars.days.flatMap(\.entries).map(\.title) == ["Edited", "Added"])
        precondition(reminders.entries == [edited, added] && !reminders.entries.contains(completing), "completed reminder removed, edited/added visible")
        precondition(calendarUpdates == 1 && reminderUpdates == 1)
        // A notification with the same values should not trigger SwiftUI redraws.
        provider.changed()
        await until({ provider.calendarQueries.count == 3 && provider.requests.count == 3 }, "second change batch")
        provider.complete(2, with: [edited, added])
        precondition(calendarUpdates == 1 && reminderUpdates == 1, "equal snapshots do not republish")
        // Same-day cancellation race: a stale callback cannot overwrite a newer fetch.
        reminders.refresh(on: date)
        precondition(provider.requests.count == 4)
        provider.changed(); provider.changed()
        precondition(provider.requests[3].cancelled)
        await until({ provider.requests.count == 5 && provider.calendarQueries.count == 4 }, "refetch after invalidation")
        let latest = reminder("r1", "Latest")
        provider.complete(4, with: [latest])
        provider.complete(3, with: [before])
        precondition(reminders.entries == [latest], "older same-day callback ignored")
        // The Calendar detail keeps calendar visible but reminders are Home-only.
        reminders.setVisible(false, on: date)
        precondition(provider.observationChanges == [false,true], "calendar still visible")
        provider.changed()
        await until({ provider.calendarQueries.count == 5 }, "calendar detail refresh")
        precondition(provider.requests.count == 5, "reminders hidden on detail do not fetch")
        calendars.setVisible(false, around: date)
        precondition(provider.observationChanges == [false,true,false], "last hidden consumer detaches observer")
        provider.changed(); provider.changed()
        try? await Task.sleep(nanoseconds: 190_000_000)
        precondition(provider.calendarQueries.count == 5 && provider.requests.count == 5, "both hidden: no query")
        calendars.setVisible(true, around: date)
        precondition(provider.observationChanges == [false,true,false,true], "reopen reattaches once")
        precondition(provider.calendarQueries.count == 6 && provider.requests.count == 5, "dirty calendar refreshes only when shown")
        reminders.setVisible(true, on: date)
        precondition(provider.requests.count == 6, "dirty reminders catch up only when shown")
        // Close before fetch completion: canceled result cannot publish while hidden.
        reminders.setVisible(false, on: date)
        precondition(provider.requests[5].cancelled)
        provider.complete(5, with: [before])
        precondition(reminders.entries == [latest])
        reminders.setVisible(true, on: date)
        precondition(provider.requests.count == 7)
        provider.complete(6, with: [latest])
        // Duplicate sync without data changes should do zero reads.
        calendars.setVisible(true, around: date); reminders.setVisible(true, on: date)
        precondition(provider.calendarQueries.count == 6 && provider.requests.count == 7)
        // Day navigation reuses month data; month range changes query once.
        calendars.setVisible(true, around: nextDay)
        precondition(provider.calendarQueries.count == 6)
        calendars.setVisible(true, around: nextMonth)
        precondition(provider.calendarQueries.count == 7)
        // A single fetch contains all days. Navigating while in flight neither
        // cancels nor duplicates the query; the callback projects the latest day.
        reminders.refresh(on: date)
        reminders.setVisible(true, on: nextDay)
        precondition(provider.requests.count == 8 && !provider.requests[7].cancelled)
        let tomorrow = reminder("r4", "Tomorrow", day: nextDay)
        provider.complete(7, with: [tomorrow, before])
        precondition(reminders.entries == [tomorrow])
        reminders.setVisible(true, on: date)
        precondition(provider.requests.count == 8 && reminders.entries == [before])
        reminders.setVisible(true, on: nextDay)
        // Revocation must clear visible data and skip reads.
        provider.permissions[.calendar] = .denied; provider.permissions[.reminders] = .denied
        provider.changed()
        await until({ calendars.status == .denied && reminders.status == .denied }, "permission revocation seen")
        precondition(calendars.days.isEmpty && calendars.calendars.isEmpty && reminders.entries.isEmpty)
        precondition(provider.calendarQueries.count == 7 && provider.requests.count == 8)
        calendars.setVisible(false, around: date); reminders.setVisible(false, on: date)
        provider.permissions[.calendar] = .authorized; provider.permissions[.reminders] = .authorized
        calendars.setVisible(true, around: date); reminders.setVisible(true, on: date)
        precondition(provider.calendarQueries.count == 8 && provider.requests.count == 9, "restored permission rereads on open")
        provider.complete(8, with: [latest])
        // Failed data reads retain existing items, then retry once on reopen.
        reminders.refresh(on: date)
        provider.complete(9, with: nil)
        precondition(reminders.status == .failed && reminders.entries == [latest])
        reminders.setVisible(false, on: date); reminders.setVisible(true, on: date)
        precondition(provider.requests.count == 11)
        provider.complete(10, with: [added])
        precondition(reminders.status == .ready && reminders.entries == [added])
        _ = [c1, c2]

        let deniedProvider = FakeAgendaProvider()
        deniedProvider.permissions = [.calendar: .notDetermined, .reminders: .notDetermined]
        let newAgenda = AgendaRefreshCoordinator(provider: deniedProvider, debounceNanoseconds: 60_000_000)
        let newCalendar = CalendarStore(agenda: newAgenda, defaults: defaults)
        let newReminders = ReminderStore(agenda: newAgenda)
        newCalendar.setVisible(true, around: date); newReminders.setVisible(true, on: date)
        precondition(deniedProvider.accessRequests.isEmpty && deniedProvider.requests.isEmpty && deniedProvider.calendarQueries.isEmpty, "opening does not request unapproved permissions")
        newCalendar.activate(); newReminders.activate(on: date)
        precondition(deniedProvider.accessRequests == [.calendar, .reminders])
        newCalendar.setVisible(false, around: date); newReminders.setVisible(false, on: date)
        deniedProvider.grant(.calendar); deniedProvider.grant(.reminders)
        precondition(deniedProvider.calendarQueries.isEmpty && deniedProvider.requests.isEmpty, "permission completion while hidden does not fetch")
        newCalendar.setVisible(true, around: date); newReminders.setVisible(true, on: date)
        precondition(deniedProvider.calendarQueries.count == 1 && deniedProvider.requests.count == 1)
        // OS notifications can be missed while hidden or across provider stores.
        // Reopen must perform exactly one fetch per consumer even without them.
        let silent = FakeAgendaProvider()
        let silentAgenda = AgendaRefreshCoordinator(provider: silent, debounceNanoseconds: 60_000_000)
        let silentCalendar = CalendarStore(agenda: silentAgenda, defaults: defaults)
        let silentReminders = ReminderStore(agenda: silentAgenda)
        silentCalendar.setVisible(true, around: date)
        silentReminders.setVisible(true, on: date)
        silent.complete(0, with: [before])
        silentCalendar.setVisible(false, around: date)
        silentReminders.setVisible(false, on: date)
        silent.events = [event("b", "Missed notification", hour: 12)]
        silentCalendar.setVisible(true, around: date)
        silentReminders.setVisible(true, on: date)
        precondition(silent.calendarQueries.count == 2 && silent.requests.count == 2, "each true reopen refreshes immediately without a notification")
        silent.complete(1, with: [edited])
        precondition(silentCalendar.days.flatMap(\.entries).map(\.title) == ["Missed notification"])
        precondition(silentReminders.entries == [edited])
        for _ in 0..<4 {
            silentCalendar.setVisible(true, around: date)
            silentReminders.setVisible(true, on: date)
        }
        precondition(silent.calendarQueries.count == 2 && silent.requests.count == 2, "duplicate layout sync still read-free")
        // Privacy settings can be opened while the agenda is hidden. Checking
        // status reads no content, requests no permission, and tracks changes.
        let privacy = FakeAgendaProvider()
        privacy.permissions = [.calendar: .notDetermined, .reminders: .notDetermined]
        let permissionAgenda = AgendaRefreshCoordinator(provider: privacy, debounceNanoseconds: 60_000_000)
        let permissionCalendar = CalendarStore(agenda: permissionAgenda, defaults: defaults)
        let permissionReminders = ReminderStore(agenda: permissionAgenda)
        permissionCalendar.refreshPermissionStatus(); permissionReminders.refreshPermissionStatus()
        precondition(permissionCalendar.permission == .notDetermined && permissionReminders.permission == .notDetermined)
        precondition(privacy.requests.isEmpty && privacy.calendarQueries.isEmpty && privacy.accessRequests.isEmpty)
        permissionReminders.activate(on: date)
        permissionReminders.activate(on: date)
        precondition(privacy.accessRequests == [.reminders], "duplicate explicit request is suppressed")
        privacy.grant(.reminders)
        precondition(permissionReminders.permission == .authorized && privacy.requests.isEmpty)
        privacy.permissions[.calendar] = .denied
        permissionCalendar.refreshPermissionStatus()
        precondition(permissionCalendar.permission == .denied)
        privacy.permissions[.calendar] = .authorized
        permissionCalendar.refreshPermissionStatus()
        precondition(permissionCalendar.permission == .authorized && privacy.calendarQueries.isEmpty)
        permissionCalendar.setVisible(true, around: date); permissionReminders.setVisible(true, on: date)
        precondition(privacy.calendarQueries.count == 1 && privacy.requests.count == 1)
        permissionCalendar.refreshPermissionStatus(); permissionReminders.refreshPermissionStatus()
        precondition(privacy.calendarQueries.count == 1 && privacy.requests.count == 1, "same permission: no refetch")
        // Reproduces native granted=true with the static API lagging at
        // notDetermined. The same provider honors the callback and reads only
        // through its normal EventKit-equivalent interface, never bypasses denial.
        let lagging = FakeAgendaProvider()
        lagging.permissions = [.calendar: .notDetermined, .reminders: .notDetermined]
        let laggingAgenda = AgendaRefreshCoordinator(provider: lagging, debounceNanoseconds: 60_000_000)
        let laggingCalendar = CalendarStore(agenda: laggingAgenda, defaults: defaults)
        let laggingReminders = ReminderStore(agenda: laggingAgenda)
        laggingCalendar.setVisible(true, around: date)
        laggingReminders.setVisible(true, on: date)
        laggingReminders.activate(on: date)
        lagging.grant(.reminders, laggingStatus: true)
        precondition(laggingReminders.permission == .authorized && laggingReminders.permissionIsSessionGrant)
        precondition(laggingCalendar.permission == .notDetermined, "grant is isolated to the confirmed entity")
        precondition(lagging.requests.count == 1)
        lagging.complete(0, with: [latest])
        laggingReminders.activate(on: date); laggingReminders.activate(on: date)
        precondition(lagging.accessRequests == [.reminders] && lagging.requests.count == 1, "verified callback suppresses repeat request")
        precondition(laggingReminders.entries == [latest])
        laggingReminders.refresh(on: date)
        lagging.complete(1, with: nil)
        precondition(laggingReminders.permissionReadFailed && laggingReminders.permission == .notDetermined)
        precondition(!laggingReminders.permissionIsSessionGrant && laggingReminders.entries.isEmpty)
        laggingReminders.refreshPermissionStatus()
        precondition(laggingReminders.status == .failed && lagging.requests.count == 2, "failed provisional read stops and requests explicit action")
        laggingReminders.activate(on: date)
        lagging.grant(.reminders, laggingStatus: true)
        lagging.complete(2, with: [latest])
        lagging.permissions[.reminders] = .denied
        laggingReminders.refreshPermissionStatus()
        precondition(laggingReminders.permission == .denied && !laggingReminders.permissionIsSessionGrant && laggingReminders.entries.isEmpty)
        let requestsBeforeRevocation = lagging.requests.count
        laggingReminders.activate(on: date)
        precondition(lagging.requests.count == requestsBeforeRevocation, "denial cannot be overridden")
        // A later authoritative grant supersedes provisional state; a later
        // return to notDetermined cannot resurrect that old callback.
        var resolution = AgendaSessionAuthorization()
        resolution.recordCallback(.calendar, granted: true, raw: .denied)
        precondition(resolution.resolve(.calendar, raw: .denied) == .denied)
        resolution.recordCallback(.calendar, granted: true, raw: .notDetermined)
        precondition(resolution.resolve(.calendar, raw: .notDetermined) == .authorized)
        precondition(resolution.resolve(.calendar, raw: .authorized) == .authorized && !resolution.isProvisional(.calendar))
        precondition(resolution.resolve(.calendar, raw: .notDetermined) == .notDetermined)
        // All incomplete categories: today, overdue, no date, upcoming;
        // selected future date never repeats today's overdue/no-date tasks.
        let categoryProvider = FakeAgendaProvider()
        let categoryAgenda = AgendaRefreshCoordinator(provider: categoryProvider, debounceNanoseconds: 60_000_000)
        let categoryReminders = ReminderStore(agenda: categoryAgenda, now: { date })
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: date)!
        let late = reminder("overdue", "Synthetic overdue", day: yesterday)
        let undated = ReminderEntry(id: "undated", title: "Synthetic no date", due: nil, hasTime: false)
        let done = ReminderEntry(id: "completed", title: "Synthetic completed", due: date, hasTime: false, isCompleted: true)
        let allDay = ReminderEntry(id: "all-day", title: "Synthetic all day", due: date, hasTime: false)
        categoryReminders.setVisible(true, on: date)
        categoryProvider.complete(0, with: [before, late, undated, tomorrow, done, allDay, before])
        precondition(categoryReminders.entries.map(\.id) == ["all-day", "r1"])
        precondition(categoryReminders.overdueEntries == [late] && categoryReminders.undatedEntries == [undated])
        precondition(categoryReminders.upcomingCount == 1 && categoryReminders.totalCount == 5 && categoryReminders.hasSnapshot)
        categoryReminders.setVisible(true, on: nextDay)
        precondition(categoryReminders.entries == [tomorrow] && categoryReminders.overdueEntries.isEmpty && categoryReminders.undatedEntries.isEmpty)
        categoryReminders.setVisible(true, on: yesterday)
        precondition(categoryReminders.entries == [late] && categoryReminders.undatedEntries.isEmpty)
        categoryReminders.setVisible(true, on: date)
        precondition(categoryProvider.requests.count == 1 && categoryReminders.undatedEntries == [undated])
        categoryProvider.changed()
        await until({ categoryProvider.requests.count == 2 }, "one query for all groups")
        categoryProvider.complete(1, with: [])
        precondition(categoryReminders.hasSnapshot && categoryReminders.totalCount == 0 && categoryReminders.entries.isEmpty && categoryReminders.overdueEntries.isEmpty && categoryReminders.undatedEntries.isEmpty)
        // Gregorian floating date and explicit remote time zone (crosses local
        // midnight) must not misclassify date-only vs timed reminders.
        var bucharest = Calendar(identifier: .gregorian)
        bucharest.timeZone = TimeZone(identifier: "Europe/Bucharest")!
        let localMidnight = bucharest.date(from: DateComponents(year: 2027, month: 1, day: 10))!
        let dateOnly = ReminderEntry.resolveDue(DateComponents(timeZone: TimeZone(identifier: "America/Los_Angeles"), year: 2027, month: 1, day: 10), localCalendar: bucharest)
        precondition(dateOnly.date == localMidnight && !dateOnly.hasTime)
        let timed = ReminderEntry.resolveDue(DateComponents(timeZone: TimeZone(identifier: "America/Los_Angeles"), year: 2027, month: 1, day: 9, hour: 23, minute: 30), localCalendar: bucharest)
        precondition(timed.hasTime && bucharest.isDate(timed.date!, inSameDayAs: localMidnight))
        let floating = ReminderEntry.resolveDue(DateComponents(year: 2027, month: 1, day: 10, hour: 8), localCalendar: bucharest)
        precondition(floating.hasTime && bucharest.component(.hour, from: floating.date!) == 8)
        precondition(ReminderEntry.resolveDue(nil, localCalendar: bucharest).date == nil)
        // Per-row write tests use a synthetic provider only. Check explicit
        // stable ID, pending/no optimistic deletion, duplicate suppression,
        // confirmed refresh, failure retention, stale row/permission rejection.
        let writer = FakeAgendaProvider()
        let writerAgenda = AgendaRefreshCoordinator(provider: writer, debounceNanoseconds: 60_000_000)
        let writerStore = ReminderStore(agenda: writerAgenda, now: { date })
        writerStore.setVisible(true, on: date)
        writer.complete(0, with: [before, late, undated])
        writerStore.complete("unlisted")
        precondition(writer.completionIDs.isEmpty)
        writerStore.complete(before.id)
        writerStore.complete(before.id)
        precondition(writerStore.pendingCompletionIDs == [before.id] && writerStore.entries == [before])
        await until({ writer.completionIDs.count == 1 }, "only one explicit request")
        precondition(writer.completionIDs == [before.id] && writer.requests.count == 1)
        writer.finishCompletion(before.id, result: .completed)
        await until({ writerStore.pendingCompletionIDs.isEmpty && writer.requests.count == 2 }, "confirmed commit triggers one refresh")
        precondition(writerStore.entries.isEmpty && writerStore.overdueEntries == [late] && writerStore.undatedEntries == [undated])
        writer.complete(1, with: [late, undated])
        writerStore.complete(before.id)
        precondition(writer.completionIDs.count == 1, "completed/stale row cannot write")
        // A failed save must not remove the row, and must expose a clear error.
        writerStore.complete(undated.id)
        await until({ writer.completionIDs.count == 2 }, "explicit no-date checkbox")
        precondition(writerStore.undatedEntries == [undated])
        writer.finishCompletion(undated.id, result: .saveFailed)
        await until({ writerStore.pendingCompletionIDs.isEmpty }, "failure delivered")
        precondition(writerStore.undatedEntries == [undated] && writerStore.completionError != nil)
        precondition(writer.requests.count == 2)
        writerStore.dismissCompletionError()
        precondition(writerStore.completionError == nil)
        writerStore.complete(late.id)
        // Revocation occurs between the click and provider invocation.
        writer.permissions[.reminders] = .denied
        await until({ writerStore.pendingCompletionIDs.isEmpty }, "revocation detected")
        precondition(writer.completionIDs.count == 2 && writerStore.permission == .denied)
        precondition(writerStore.entries.isEmpty && writerStore.overdueEntries.isEmpty && writerStore.undatedEntries.isEmpty)
        writerStore.complete(undated.id)
        precondition(writer.completionIDs.count == 2, "revoked access cannot write")
        // Already-completed race is treated as confirmed, then re-reads.
        writer.permissions[.reminders] = .authorized
        writerStore.refreshPermissionStatus()
        precondition(writer.requests.count == 3)
        writer.complete(2, with: [undated])
        writerStore.complete(undated.id)
        await until({ writer.completionIDs.count == 3 }, "new authorized request")
        writer.finishCompletion(undated.id, result: .alreadyCompleted)
        await until({ writer.requests.count == 4 && writerStore.pendingCompletionIDs.isEmpty }, "already completed refresh")
        precondition(writerStore.undatedEntries.isEmpty)
        writer.complete(3, with: [])
        // Agenda display preferences are independently opt-in and persist;
        // never show unrelated overdue/undated tasks on any non-Today date.
        let initialOptions = ReminderDisplayOptions(defaults: defaults)
        precondition(!initialOptions.showOverdue && !initialOptions.showUndated)
        var options = ReminderDisplayOptions(showOverdue: true)
        options.save(to: defaults)
        precondition(ReminderDisplayOptions(defaults: defaults) == options)
        precondition(options.showsOverdue(on: date, now: date, calendar: .current) && !options.showsUndated(on: date, now: date, calendar: .current))
        precondition(!options.showsOverdue(on: nextDay, now: date, calendar: .current))
        options = ReminderDisplayOptions(showUndated: true)
        options.save(to: defaults)
        precondition(ReminderDisplayOptions(defaults: defaults) == options)
        precondition(!options.showsOverdue(on: date, now: date, calendar: .current) && options.showsUndated(on: date, now: date, calendar: .current))
        precondition(!options.showsUndated(on: yesterday, now: date, calendar: .current))
        // Creation tests exclusively use the fake provider. Opening a composer,
        // editing fields and canceling never create anything. Save validates a
        // single trimmed title and selected date and suppresses duplicate clicks.
        let creator = FakeAgendaProvider()
        let creationAgenda = AgendaRefreshCoordinator(provider: creator, debounceNanoseconds: 60_000_000)
        let creationStore = ReminderStore(agenda: creationAgenda)
        let creationModel = ReminderComposerModel(store: creationStore, selectedDate: date)
        precondition(creator.creationInputs.isEmpty && creator.requests.isEmpty && !creationModel.canSave)
        creationModel.title = "   "
        creationModel.submit()
        precondition(creationModel.error != nil && creator.creationInputs.isEmpty)
        creationModel.title = String(repeating: "x", count: 501)
        precondition(!creationModel.canSave)
        creationModel.title = "  Synthetic reminder  "
        precondition(creationModel.canSave && creationModel.input?.title == "Synthetic reminder")
        let dayOnlyInput = creationModel.input!
        precondition(dayOnlyInput.due?.hour == nil && dayOnlyInput.due?.day == Calendar.current.component(.day, from: date))
        creationModel.includeTime = true
        precondition(creationModel.input?.due?.hour == 9 && creationModel.input?.due?.timeZone != nil)
        creationModel.includeDate = false
        precondition(creationModel.input?.due == nil, "no date even if time was previously selected")
        creationModel.includeDate = true
        creationModel.includeTime = false
        creationModel.submit(); creationModel.submit()
        precondition(creationModel.isSaving && !creationModel.canSave)
        await until({ creator.creationInputs.count == 1 }, "single explicit Save")
        precondition(creator.creationInputs == [dayOnlyInput])
        creator.finishCreation(.noWritableDefaultList)
        await until({ !creationModel.isSaving }, "default-list error")
        precondition(creationModel.error != nil && !creationModel.saved && creator.requests.isEmpty)
        creationModel.submit()
        await until({ creator.creationInputs.count == 2 }, "explicit retry only")
        creator.finishCreation(.created)
        await until({ creationModel.saved }, "confirmed save")
        precondition(creator.requests.isEmpty, "hidden panel is not read after creation")
        creationModel.submit()
        precondition(creator.creationInputs.count == 2, "cannot save a completed composer twice")
        creationStore.setVisible(true, on: date)
        precondition(creator.requests.count == 1, "success marks agenda dirty; reopening refreshes")
        creator.complete(0, with: [before])
        let deniedCreation = ReminderComposerModel(store: creationStore, selectedDate: date)
        deniedCreation.title = "Synthetic denied"
        deniedCreation.submit()
        creator.permissions[.reminders] = .denied
        await until({ !deniedCreation.isSaving }, "access denial before save")
        precondition(creator.creationInputs.count == 2 && deniedCreation.error != nil && !deniedCreation.saved)
        creator.permissions[.reminders] = .authorized
        creationStore.refreshPermissionStatus()
        precondition(creator.requests.count == 2)
        creator.complete(1, with: [before])
        let visibleCreation = ReminderComposerModel(store: creationStore, selectedDate: nextDay)
        visibleCreation.title = "Synthetic visible creation"
        visibleCreation.submit()
        await until({ creator.creationInputs.count == 3 }, "visible save")
        creator.finishCreation(.created)
        await until({ visibleCreation.saved && creator.requests.count == 3 }, "visible success refetches exactly once")
        creator.complete(2, with: [before, tomorrow])
        // Event creation: opening/typing alone never writes, exact writable
        // destination and selected date, duration, all-day interval, explicit
        // duplicate suppression, failures/revocation and success refresh.
        let eventWriter = FakeAgendaProvider()
        let eventCreationAgenda = AgendaRefreshCoordinator(provider: eventWriter, debounceNanoseconds: 60_000_000)
        let eventCreationStore = CalendarStore(agenda: eventCreationAgenda, defaults: defaults)
        let eventModel = EventComposerModel(store: eventCreationStore, selectedDate: date)
        precondition(eventModel.calendarID == "fake-calendar" && eventModel.destinationVisible)
        precondition(eventWriter.eventCreationInputs.isEmpty && eventWriter.calendarQueries.isEmpty)
        eventModel.submit()
        precondition(!eventModel.canSave && eventModel.error != nil)
        eventModel.title = "  Synthetic event  "
        precondition(eventModel.canSave && eventModel.input?.title == "Synthetic event")
        let timedInput = eventModel.input!
        precondition(timedInput.calendarID == "fake-calendar" && !timedInput.allDay)
        precondition(timedInput.end.timeIntervalSince(timedInput.start) == 3600 && Calendar.current.isDate(timedInput.start, inSameDayAs: date))
        eventModel.allDay = true
        precondition(eventModel.input?.start == date && eventModel.input?.end == nextDay && eventModel.input?.allDay == true)
        eventModel.allDay = false
        eventModel.submit(); eventModel.submit()
        await until({ eventWriter.eventCreationInputs.count == 1 }, "single explicit event Save")
        precondition(eventWriter.eventCreationInputs == [timedInput] && eventModel.isSaving)
        eventWriter.finishEventCreation(.saveFailed)
        await until({ !eventModel.isSaving }, "event failure retained")
        precondition(eventModel.error != nil && !eventModel.saved && eventWriter.calendarQueries.isEmpty)
        eventModel.submit()
        await until({ eventWriter.eventCreationInputs.count == 2 }, "explicit event retry")
        eventWriter.finishEventCreation(.created)
        await until({ eventModel.saved }, "confirmed event save")
        precondition(eventWriter.calendarQueries.isEmpty)
        eventModel.submit()
        precondition(eventWriter.eventCreationInputs.count == 2)
        eventCreationStore.setVisible(true, around: date)
        precondition(eventWriter.calendarQueries.count == 1)
        let deniedEvent = EventComposerModel(store: eventCreationStore, selectedDate: date)
        deniedEvent.title = "Denied event"
        deniedEvent.submit()
        eventWriter.permissions[.calendar] = .denied
        await until({ !deniedEvent.isSaving }, "revoked event permission")
        precondition(eventWriter.eventCreationInputs.count == 2 && deniedEvent.error != nil && !deniedEvent.saved)
        eventWriter.permissions[.calendar] = .authorized
        eventCreationStore.refreshPermissionStatus()
        precondition(eventWriter.calendarQueries.count == 2)
        let visibleEvent = EventComposerModel(store: eventCreationStore, selectedDate: date)
        visibleEvent.title = "Visible event"
        visibleEvent.calendarID = "other-calendar"
        precondition(!visibleEvent.destinationVisible)
        visibleEvent.submit()
        await until({ eventWriter.eventCreationInputs.count == 3 }, "explicit other calendar")
        precondition(eventWriter.eventCreationInputs.last?.calendarID == "other-calendar")
        eventWriter.finishEventCreation(.created)
        await until({ visibleEvent.saved && eventWriter.calendarQueries.count == 3 }, "visible save refresh")
        precondition(eventCreationStore.selectedIDs == ["fake-calendar"], "no silent calendar selection")
        // Writable-only list can disappear between open and Save.
        let unavailable = EventComposerModel(store: eventCreationStore, selectedDate: date)
        unavailable.title = "Unavailable calendar"
        unavailable.submit()
        await until({ eventWriter.eventCreationInputs.count == 4 }, "explicit selected target")
        eventWriter.writableEventCalendars = []
        eventWriter.finishEventCreation(.calendarUnavailable)
        await until({ !unavailable.isSaving }, "calendar unavailable")
        precondition(unavailable.choices.isEmpty && !unavailable.canSave && unavailable.error != nil)
        print("Hairline agenda refresh tests passed (synthetic provider only: debounce, visibility, add/edit/complete, races, authorization, retries)")
    }
}
