import EventKit
import SwiftUI

struct CalendarEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let calendarName: String
    let allDay: Bool
}

enum NextEventRefreshPolicy {
    static func shouldRefresh(now: Date, lastRefresh: Date, nextEnd: Date?, interval: TimeInterval = 300) -> Bool {
        if let nextEnd, nextEnd <= now { return true }
        let age = now.timeIntervalSince(lastRefresh)
        return age < 0 || age >= interval
    }
}

struct CalendarDay: Identifiable, Equatable {
    let date: Date
    let entries: [CalendarEntry]
    var id: Date { date }
}

enum CalendarGrouping {
    static func group(_ entries: [CalendarEntry], calendar: Calendar = .current) -> [CalendarDay] {
        let grouped = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.start) }
        return grouped.keys.sorted().map { day in
            CalendarDay(date: day, entries: grouped[day]!.sorted {
                if $0.start != $1.start { return $0.start < $1.start }
                return $0.id < $1.id
            })
        }
    }

    static func sample(now: Date = Date(), calendar: Calendar = .current) -> [CalendarEntry] {
        let today = calendar.startOfDay(for: now)
        return [
            CalendarEntry(id: "sample-1", title: "Project review", start: today.addingTimeInterval(10 * 3600), end: today.addingTimeInterval(11 * 3600), calendarName: "Sample", allDay: false),
            CalendarEntry(id: "sample-2", title: "Coffee break", start: today.addingTimeInterval(14 * 3600), end: today.addingTimeInterval(14.5 * 3600), calendarName: "Sample", allDay: false),
            CalendarEntry(id: "sample-3", title: "Planning", start: today.addingTimeInterval(86400 + 9 * 3600), end: today.addingTimeInterval(86400 + 10 * 3600), calendarName: "Sample", allDay: false)
        ]
    }
}

enum CalendarWeek {
    static func days(containing date: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start
            ?? calendar.startOfDay(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    static func shifted(_ date: Date, weeks: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .weekOfYear, value: weeks, to: date) ?? date
    }
}

enum CalendarMonth {
    static func days(containing date: Date, calendar: Calendar = .current) -> [Date] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let week = calendar.dateInterval(of: .weekOfYear, for: month.start) else { return [] }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }
}

enum CalendarDaySelection {
    static func events(on date: Date, from days: [CalendarDay], calendar: Calendar = .current) -> [CalendarEntry] {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return days.flatMap(\.entries)
            .filter { $0.start < end && $0.end > start }
            .sorted {
                if $0.allDay != $1.allDay { return $0.allDay }
                if $0.start != $1.start { return $0.start < $1.start }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }
}

@MainActor
final class CalendarStore: ObservableObject {
    enum Status: Equatable { case inactive, loading, ready, denied, failed(String) }
    @Published private(set) var status: Status = .inactive
    @Published private(set) var permission: AgendaAuthorization?
    @Published private(set) var permissionIsSessionGrant = false
    @Published private(set) var calendars: [AgendaCalendarChoice] = []
    @Published private(set) var days: [CalendarDay] = []
    @Published private(set) var selectedIDs: Set<String>
    let agenda: AgendaRefreshCoordinator
    private let defaults: UserDefaults
    private var focusedDate = Date()
    private var isVisible = false
    private var requestingAccess = false
    private var eventCreationInProgress = false

    init(agenda: AgendaRefreshCoordinator? = nil, defaults: UserDefaults = .standard) {
        self.agenda = agenda ?? AgendaRefreshCoordinator()
        self.defaults = defaults
        selectedIDs = Set(defaults.stringArray(forKey: "hairline.selectedCalendars") ?? [])
        self.agenda.register(.calendar) { [weak self] in self?.loadSnapshot() }
    }

    /// The overlay is the only visibility owner. Its Home and Calendar detail
    /// both need the same cached calendar range; other tabs/hidden need none.
    func setVisible(_ visible: Bool, around date: Date) {
        let newlyVisible = visible && !isVisible
        isVisible = visible
        let rangeChanged = updateDate(date)
        if !visible {
            agenda.setVisible(.calendar, false)
            return
        }
        let authorizationChanged = syncAuthorization()
        if authorizationChanged { agenda.markDirty(.calendar) }
        // Always catch up once on a true reopen, even if a notification was missed.
        // Repeated layout sync while already open still does not fetch.
        if newlyVisible {
            agenda.markDirty(.calendar)
        }
        agenda.setVisible(.calendar, true)
        if !newlyVisible && (rangeChanged || authorizationChanged) { agenda.refreshIfDirty(.calendar) }
    }

    func activate() {
        switch agenda.provider.authorization(for: .calendar) {
        case .authorized:
            if syncAuthorization() { agenda.markDirty(.calendar) }
            agenda.refreshIfDirty(.calendar)
        case .notDetermined:
            guard !requestingAccess else { return }
            requestingAccess = true
            setStatus(.loading)
            agenda.provider.requestAccess(for: .calendar) { [weak self] granted, error in
                guard let self else { return }
                self.requestingAccess = false
                if granted && self.agenda.provider.authorization(for: .calendar) == .authorized {
                    _ = self.syncAuthorization()
                    self.agenda.markDirty(.calendar, immediate: true)
                } else {
                    _ = self.syncAuthorization()
                    self.setStatus(error.map { .failed($0.localizedDescription) } ?? .denied)
                }
            }
        case .denied:
            _ = syncAuthorization()
        }
    }

    /// Called only when the user explicitly opens the Add Event composer.
    func eventCreationTargets() -> EventCreationTargets {
        refreshPermissionStatus()
        guard permission == .authorized else { return EventCreationTargets(choices: [], preferredID: nil) }
        return agenda.provider.eventCreationTargets(selectedIDs: selectedIDs)
    }

    /// The composer may be visible while the hover panel is hidden.
    /// No calendar data is written until the explicit Save action.
    func createEvent(_ input: EventCreationInput) async -> EventCreationResult {
        guard input.isValid else { return .invalidInput }
        guard !eventCreationInProgress else { return .busy }
        _ = syncAuthorization()
        guard permission == .authorized else { return .permissionDenied }
        eventCreationInProgress = true
        defer { eventCreationInProgress = false }
        let result = await agenda.provider.createEvent(input)
        _ = syncAuthorization()
        if result == .created { agenda.markDirty(.calendar, immediate: true) }
        return result
    }

    /// The manual refresh button and calendar-selection changes are intentional
    /// immediate refreshes. Hidden calls only mark the range dirty.
    func refresh(around date: Date? = nil, reason: String = "manual") {
        if let date { updateDate(date) }
        if isVisible { _ = syncAuthorization() }
        agenda.markDirty(.calendar, immediate: true)
    }
    func toggle(_ id: String) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) }
        else { selectedIDs.insert(id) }
        defaults.set(Array(selectedIDs), forKey: "hairline.selectedCalendars")
        refresh(reason: "selection_changed")
    }

    @discardableResult
    private func updateDate(_ date: Date) -> Bool {
        let changed = !Calendar.current.isDate(focusedDate, equalTo: date, toGranularity: .month)
        let dayChanged = !Calendar.current.isDate(focusedDate, inSameDayAs: date)
        focusedDate = date
        if dayChanged && !changed && isVisible && permission == .authorized && agenda.provider is LiveAgendaEventProvider {
            HairlineLog.record("agenda.calendar selected_day_events=\(CalendarDaySelection.events(on: focusedDate, from: days).count)")
        }
        if changed { agenda.markDirty(.calendar) }
        return changed
    }
    /// Recheck privacy status on an explicit settings visit or return from
    /// System Settings. Hidden agenda stores never read any event content.
    func refreshPermissionStatus() {
        if syncAuthorization() { agenda.markDirty(.calendar, immediate: true) }
    }

    @discardableResult
    private func syncAuthorization() -> Bool {
        let current = agenda.provider.authorization(for: .calendar)
        let changed = current != permission
        if changed { permission = current }
        let session = agenda.provider.isSessionGrant(for: .calendar)
        if permissionIsSessionGrant != session { permissionIsSessionGrant = session }
        if changed && agenda.provider is LiveAgendaEventProvider {
            HairlineLog.record("agenda.calendar authorization=\(current)")
        }
        switch current {
        case .authorized: setStatus(.ready)
        case .notDetermined:
            if !requestingAccess { setStatus(.inactive); clearData() }
        case .denied:
            if !requestingAccess { setStatus(.denied) }
            clearData()
        }
        return changed
    }
    private func setStatus(_ updated: Status) { if status != updated { status = updated } }
    private func clearData() {
        if !days.isEmpty { days = [] }
        if !calendars.isEmpty { calendars = [] }
    }
    private func loadSnapshot() {
        guard isVisible else { return }
        _ = syncAuthorization()
        guard permission == .authorized else { return }
        let visible = CalendarMonth.days(containing: focusedDate)
        guard let start = visible.first, let last = visible.last,
              let end = Calendar.current.date(byAdding: .day, value: 1, to: last) else { return }
        let snapshot = agenda.provider.calendarSnapshot(from: start, to: end, selectedIDs: selectedIDs)
        let updatedDays = CalendarGrouping.group(snapshot.events)
        let changed = calendars != snapshot.calendars || days != updatedDays
        if calendars != snapshot.calendars { calendars = snapshot.calendars }
        if days != updatedDays { days = updatedDays }
        if agenda.provider is LiveAgendaEventProvider {
            HairlineLog.record("agenda.calendar fetched calendars=\(calendars.count) events=\(snapshot.events.count) selected_day_events=\(CalendarDaySelection.events(on: focusedDate, from: days).count) changed=\(changed)")
        }
    }

#if DEBUG
    func setPreviewEvents(_ entries: [CalendarEntry]) {
        days = CalendarGrouping.group(entries)
        status = .ready
        selectedIDs = ["preview"]
    }
#endif
}

struct HairlineCalendarView: View {
    @ObservedObject var store: CalendarStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "calendar").foregroundStyle(HairlineStyle.accent)
                Text("CALENDAR").font(.system(size: 11, weight: .semibold)).tracking(1.7)
                Spacer()
                Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).help("Refresh events")
            }
            switch store.status {
            case .inactive:
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.plus").font(.title2)
                    Text("Connect Calendar").font(.headline)
                    Text("Allow access to see events and add an event when you click Save.").font(.caption).foregroundStyle(.secondary)
                    Button("Enable Calendar") { store.activate() }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loading:
                ProgressView("Waiting for Calendar permission…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .denied:
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.exclamationmark").font(.title2)
                    Text("Calendar access not allowed").font(.headline)
                    Button("Open System Settings") { AgendaPrivacySettings.open(.calendar) }
                    Text("Privacy & Security → Calendars → Mend → Full Access").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let reason):
                ContentUnavailableView("Calendar unavailable", systemImage: "calendar.badge.exclamationmark", description: Text(reason))
            case .ready:
                ScrollView {
                    VStack(alignment: .leading, spacing: 13) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SHOW CALENDARS").font(.system(size: 10, weight: .semibold))
                                .tracking(1.3).foregroundStyle(.secondary)
                            ForEach(store.calendars, id: \.calendarIdentifier) { calendar in
                                Toggle(calendar.title, isOn: Binding(
                                    get: { store.selectedIDs.contains(calendar.calendarIdentifier) },
                                    set: { _ in store.toggle(calendar.calendarIdentifier) }
                                )).toggleStyle(.checkbox)
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(HairlineStyle.card, in: RoundedRectangle(cornerRadius: 14))
                        if store.selectedIDs.isEmpty {
                            Text("Select a calendar to see upcoming events.").foregroundStyle(.secondary)
                        } else if store.days.isEmpty {
                            Text("No events in the next 14 days.").foregroundStyle(.secondary)
                        }
                        ForEach(store.days) { day in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(day.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(HairlineStyle.accent)
                                ForEach(day.entries) { event in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text(event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                            .frame(width: 65, alignment: .leading)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(event.title).lineLimit(2)
                                            Text(event.calendarName).font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            .padding(13)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(HairlineStyle.card, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
            }
        }
        .padding(18)
    }
}
