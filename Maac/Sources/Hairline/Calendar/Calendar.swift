import EventKit
import SwiftUI

struct CalendarEntry: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let calendarName: String
    let allDay: Bool
}

struct CalendarDay: Identifiable {
    let date: Date
    let entries: [CalendarEntry]
    var id: Date { date }
}

enum CalendarGrouping {
    static func group(_ entries: [CalendarEntry], calendar: Calendar = .current) -> [CalendarDay] {
        let grouped = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.start) }
        return grouped.keys.sorted().map { day in
            CalendarDay(date: day, entries: grouped[day]!.sorted { $0.start < $1.start })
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
    enum Status { case inactive, loading, ready, denied, failed(String) }
    @Published private(set) var status: Status = .inactive
    @Published private(set) var calendars: [EKCalendar] = []
    @Published private(set) var days: [CalendarDay] = []
    @Published private(set) var selectedIDs = Set(UserDefaults.standard.stringArray(forKey: "hairline.selectedCalendars") ?? [])
    private var store: EKEventStore?
    private var focusedDate = Date()
    private var storeObserver: NSObjectProtocol?
    private var pendingChangeRefresh: Task<Void, Never>?
    private var lastRefresh = Date.distantPast

    private func useStore(_ eventStore: EKEventStore) {
        if let storeObserver { NotificationCenter.default.removeObserver(storeObserver) }
        store = eventStore
        storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleChangeRefresh() }
        }
        HairlineLog.record("calendar.store observing_changes=true")
    }

    private func scheduleChangeRefresh() {
        HairlineLog.record("calendar.change received")
        pendingChangeRefresh?.cancel()
        pendingChangeRefresh = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            guard case .ready = self.status else { return }
            self.loadCalendars(reason: "event_store_changed")
        }
    }

    func refreshIfStale(maxAge: TimeInterval = 10) {
        guard case .ready = status else { return }
        guard Date().timeIntervalSince(lastRefresh) >= maxAge else { return }
        refresh(reason: "panel_open")
    }

    func preparePreview() {
        guard case .inactive = status else { return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            useStore(EKEventStore())
            loadCalendars(reason: "existing_permission")
        default:
            break
        }
    }

    func activate() {
        guard case .inactive = status else { refresh(); return }
        status = .loading
        let eventStore = EKEventStore()
        useStore(eventStore)
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized: loadCalendars(reason: "activate")
        case .notDetermined:
            eventStore.requestFullAccessToEvents { [weak self] granted, error in
                Task { @MainActor in
                    guard let self else { return }
                    if granted { self.loadCalendars(reason: "permission_granted") }
                    else { self.status = error.map { .failed($0.localizedDescription) } ?? .denied }
                }
            }
        default: status = .denied
        }
    }

    func toggle(_ id: String) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) }
        else { selectedIDs.insert(id) }
        UserDefaults.standard.set(Array(selectedIDs), forKey: "hairline.selectedCalendars")
        refresh(reason: "selection_changed")
    }

    private func loadCalendars(reason: String) {
        guard let store else { return }
        store.refreshSourcesIfNecessary()
        calendars = store.calendars(for: .event).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        HairlineLog.record("calendar.calendars reason=\(reason) available=\(calendars.count) selected=\(selectedIDs.count) matching=\(calendars.filter { selectedIDs.contains($0.calendarIdentifier) }.count)")
        status = .ready
        refresh(reason: reason)
    }

    func refresh(around date: Date? = nil, reason: String = "manual") {
        if let date { focusedDate = date }
        guard case .ready = status, let store else { return }
        let chosen = calendars.filter { selectedIDs.contains($0.calendarIdentifier) }
        guard !chosen.isEmpty else {
            days = []
            lastRefresh = Date()
            HairlineLog.record("calendar.refresh reason=\(reason) result=no_selected_calendars available=\(calendars.count) selected=\(selectedIDs.count)")
            return
        }
        let visible = CalendarMonth.days(containing: focusedDate)
        guard let start = visible.first,
              let last = visible.last,
              let end = Calendar.current.date(byAdding: .day, value: 1, to: last) else { return }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: chosen)
        let entries = store.events(matching: predicate).map { event in
            CalendarEntry(id: event.eventIdentifier ?? UUID().uuidString,
                          title: event.title ?? "Untitled", start: event.startDate, end: event.endDate,
                          calendarName: event.calendar.title, allDay: event.isAllDay)
        }
        days = CalendarGrouping.group(entries)
        lastRefresh = Date()
        HairlineLog.record("calendar.refresh reason=\(reason) chosen=\(chosen.count) events=\(entries.count) days=\(days.count) rangeStart=\(start.ISO8601Format()) rangeEnd=\(end.ISO8601Format())")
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
            case .inactive, .loading:
                ProgressView("Checking Calendar access…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .denied:
                ContentUnavailableView("Calendar access denied", systemImage: "calendar.badge.exclamationmark", description: Text("Shelf and Now Playing still work. You can change access in System Settings."))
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
