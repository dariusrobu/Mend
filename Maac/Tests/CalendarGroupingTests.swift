import Foundation

@main
struct CalendarGroupingTests {
    static func main() {
        let entries = CalendarGrouping.sample(now: Date(timeIntervalSince1970: 1_700_000_000))
        let days = CalendarGrouping.group(entries)
        precondition(days.count == 2, "sample events should span two days")
        precondition(days[0].entries.count == 2, "first day should contain two events")
        precondition(days[0].entries[0].start < days[0].entries[1].start, "events should be chronological")
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let thursday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 17))!
        let week = CalendarWeek.days(containing: thursday, calendar: calendar)
        precondition(week.count == 7, "week navigation should show seven days")
        precondition(calendar.component(.day, from: week[0]) == 14, "week should begin on Monday")
        precondition(calendar.component(.day, from: week[6]) == 20, "week should end on Sunday")
        let month = CalendarMonth.days(containing: thursday, calendar: calendar)
        precondition(month.count == 42, "month view should fill six weeks")
        precondition(calendar.component(.month, from: month[0]) == 11, "month view should include leading days")
        precondition(calendar.component(.month, from: month[41]) == 1, "month view should include trailing days")
        let next = CalendarWeek.shifted(thursday, weeks: 1, calendar: calendar)
        precondition(calendar.component(.day, from: next) == 24, "next week should retain the selected weekday")
        let allDay = CalendarEntry(id: "all-day", title: "All day", start: thursday,
                                   end: calendar.date(byAdding: .day, value: 1, to: thursday)!,
                                   calendarName: "Test", allDay: true)
        let timed = CalendarEntry(id: "timed", title: "Meeting", start: thursday.addingTimeInterval(3600),
                                  end: thursday.addingTimeInterval(7200),
                                  calendarName: "Test", allDay: false)
        let selected = CalendarDaySelection.events(on: thursday,
                                                   from: CalendarGrouping.group([timed, allDay], calendar: calendar),
                                                   calendar: calendar)
        precondition(selected.map(\.id) == ["all-day", "timed"], "all-day events should come first")
        precondition(NextEventRefreshPolicy.shouldRefresh(now: thursday, lastRefresh: .distantPast, nextEnd: nil))
        precondition(!NextEventRefreshPolicy.shouldRefresh(now: thursday, lastRefresh: thursday.addingTimeInterval(-60), nextEnd: timed.end))
        precondition(NextEventRefreshPolicy.shouldRefresh(now: thursday, lastRefresh: thursday.addingTimeInterval(-300), nextEnd: timed.end))
        precondition(NextEventRefreshPolicy.shouldRefresh(now: timed.end, lastRefresh: timed.end.addingTimeInterval(-5), nextEnd: timed.end))
        precondition(NextEventRefreshPolicy.shouldRefresh(now: thursday, lastRefresh: thursday.addingTimeInterval(60), nextEnd: timed.end))
        print("Calendar grouping and next-event refresh policy tests passed")
    }
}
