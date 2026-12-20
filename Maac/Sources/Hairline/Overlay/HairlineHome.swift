import AppKit
import SwiftUI

@MainActor
enum HomePresentation {
    private(set) static var hasOpenedHome = false

    static func selectTodayOnFirstOpen(ui: OverlayUI, calendar: CalendarStore, reminders: ReminderStore) {
        guard !hasOpenedHome else { return }
        hasOpenedHome = true
        ui.selectedDate = Calendar.current.startOfDay(for: Date())
        calendar.refresh(around: ui.selectedDate, reason: "home_initial_open")
        reminders.refresh(on: ui.selectedDate)
    }

    static func size(media: SystemMediaStore, calendar: CalendarStore,
                     shelf: ShelfStore, isDragging: Bool, selectedDate: Date) -> NSSize {
        NSSize(width: 960, height: 360 + (shelf.items.isEmpty ? 0 : 82))
    }
}

struct HairlineHome: View {
    @ObservedObject var ui: OverlayUI
    @ObservedObject var shelf: ShelfStore
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var media: SystemMediaStore
    @ObservedObject var weather: WeatherStore
    @ObservedObject var reminders: ReminderStore
    let isDragging: Bool
    let open: (HairlineTab) -> Void
    let showSettings: () -> Void
    let dragStart: () -> Void
    let dragEnd: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(alignment: .top, spacing: 28) {
                agenda
                    .frame(width: 448, height: 260, alignment: .top)
                Rectangle().fill(.white.opacity(0.13))
                    .frame(width: 1, height: 260)
                player
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 18)
            }
            .padding(.horizontal, 48)
            .frame(height: 280, alignment: .top)
            if !shelf.items.isEmpty {
                Rectangle().fill(.white.opacity(0.11))
                    .frame(height: 1).padding(.horizontal, 46)
                shelfContent
                    .padding(.horizontal, 46)
                    .frame(height: 81)
            }
        }
        .onAppear {
            if ui.expanded { HomePresentation.selectTodayOnFirstOpen(ui: ui, calendar: calendar, reminders: reminders) }
        }
        .onChange(of: ui.expanded) { _, isOpen in
            if isOpen { HomePresentation.selectTodayOnFirstOpen(ui: ui, calendar: calendar, reminders: reminders) }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Spacer()
            weatherPreview
            Button(action: showSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 18))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Settings")
        }
        .padding(.horizontal, 48)
        .frame(height: 80)
    }

    private var weatherPreview: some View {
        HStack(spacing: 9) {
            switch weather.status {
            case .ready(let reading):
                Image(systemName: reading.symbol)
                    .font(.system(size: 25)).foregroundStyle(.white.opacity(0.9))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(reading.temperature.rounded()))° · \(reading.description)")
                        .font(.system(size: 13, weight: .medium))
                    if let probability = reading.precipitationProbability {
                        Text("Precipitation \(probability)%")
                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                    }
                    Text("Open-Meteo")
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.48))
                }
            case .inactive, .denied:
                Button { weather.activate() } label: {
                    Label("Enable weather", systemImage: "cloud.sun")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.58))
                }.buttonStyle(.plain)
            case .loading:
                ProgressView().controlSize(.small)
            case .unavailable:
                Button { weather.refreshIfStale() } label: {
                    Label("Retry weather", systemImage: "cloud.slash")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.58))
                }.buttonStyle(.plain)
            }
        }
    }

    private var player: some View {
        HStack(spacing: 14) {
            if track != nil {
                Button { open(.media) } label: { artwork }.buttonStyle(.plain)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 23, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.58))
                    .frame(width: 104, height: 104)
                    .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 13))
            }
            VStack(alignment: .leading, spacing: 5) {
                Button { open(.media) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(track?.title ?? "Nothing playing")
                            .font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        Text(track?.artist.isEmpty == false ? track!.artist : mediaSubtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.54)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                if let track {
                    HStack(spacing: 16) {
                        if let command = track.controls.backward {
                            control(command, symbol: command == 18 ? "gobackward.15" : "backward.end.fill",
                                    label: command == 18 ? "Back 15 seconds" : "Previous track")
                        }
                        if let command = track.controls.playPause {
                            control(command, symbol: track.playing ? "pause.fill" : "play.fill",
                                    label: track.playing ? "Pause" : "Play")
                        }
                        if let command = track.controls.forward {
                            control(command, symbol: command == 17 ? "goforward.15" : "forward.end.fill",
                                    label: command == 17 ? "Forward 15 seconds" : "Next track")
                        }
                    }.padding(.top, 11)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var artwork: some View {
        Group {
            if let image = track?.artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 24, weight: .ultraLight))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.08))
            }
        }
        .frame(width: 104, height: 104).clipped()
        .clipShape(RoundedRectangle(cornerRadius: 13))
    }

    private var mediaSubtitle: String {
        switch media.status {
        case .loading: "Checking playback…"
        case .unavailable: "Playback unavailable"
        default: "Open a song or video"
        }
    }

    private func control(_ command: Int, symbol: String, label: String) -> some View {
        Button { media.send(command) } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
                .frame(width: 24, height: 25).contentShape(Rectangle())
        }
        .buttonStyle(HairlinePressStyle())
        .disabled(media.busyCommand != nil)
        .help(label).accessibilityLabel(label)
    }

    private var agenda: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(ui.selectedDate.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: 21, weight: .semibold))
                Spacer()
                weekButton(-1, symbol: "chevron.left", label: "Previous week")
                weekButton(1, symbol: "chevron.right", label: "Next week")
            }
            HStack(spacing: 2) {
                ForEach(CalendarWeek.days(containing: ui.selectedDate), id: \.self) { date in
                    let isSelected = Calendar.current.isDate(date, inSameDayAs: ui.selectedDate)
                    let hasEvents = !CalendarDaySelection.events(on: date, from: calendar.days).isEmpty
                    Button {
                        let changedMonth = !Calendar.current.isDate(date, equalTo: ui.selectedDate, toGranularity: .month)
                        ui.selectedDate = date
                        if changedMonth { calendar.refresh(around: date, reason: "week_day_selection") }
                        reminders.refresh(on: date)
                    } label: {
                        VStack(spacing: 3) {
                            Text(date.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(.white.opacity(isSelected ? 0.8 : 0.42))
                            Text(date.formatted(.dateTime.day()))
                                .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(.white.opacity(isSelected ? 0.96 : 0.65))
                            Circle().fill(.white.opacity(hasEvents ? 0.7 : 0))
                                .frame(width: 3, height: 3)
                        }
                        .frame(maxWidth: .infinity).frame(height: 57)
                        .background(isSelected ? .white.opacity(0.10) : .clear, in: Capsule())
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                }
            }
            .frame(maxWidth: .infinity)
            Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if agendaItems.isEmpty {
                        Button { open(.calendar) } label: {
                            Text(calendarMessage)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.48))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 55)
                        }.buttonStyle(.plain)
                    } else {
                        ForEach(agendaItems) { item in
                            switch item {
                            case .event(let event):
                                Button { open(.calendar) } label: { eventRow(event) }
                                    .buttonStyle(.plain)
                            case .reminder(let reminder):
                                reminderRow(reminder)
                            }
                        }
                    }
                    if case .inactive = reminders.status {
                        Button { reminders.activate(on: ui.selectedDate) } label: {
                            Label("Enable Reminders", systemImage: "circle.dotted")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.55))
                                .frame(height: 32)
                        }.buttonStyle(.plain)
                    }
                    if case .denied = reminders.status {
                        Text("Reminders access denied")
                            .font(.system(size: 10)).foregroundStyle(.white.opacity(0.44))
                            .frame(height: 28)
                    }
                }
            }
            .scrollIndicators(.visible)
            .frame(height: 139)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func eventRow(_ event: CalendarEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 15)).frame(width: 22)
            Text(event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                .frame(width: 54, alignment: .leading)
            Text(event.title)
                .font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 41)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
    }

    private func reminderRow(_ reminder: ReminderEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "circle")
                .font(.system(size: 15)).frame(width: 22)
            Text(reminder.hasTime ? reminder.due.formatted(date: .omitted, time: .shortened) : "All day")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                .frame(width: 54, alignment: .leading)
            Text(reminder.title)
                .font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 41)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
    }

    private func weekButton(_ delta: Int, symbol: String, label: String) -> some View {
        Button {
            ui.selectedDate = CalendarWeek.shifted(ui.selectedDate, weeks: delta)
            calendar.refresh(around: ui.selectedDate, reason: "week_navigation")
            reminders.refresh(on: ui.selectedDate)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.64))
                .frame(width: 23, height: 21)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private var calendarMessage: String {
        switch calendar.status {
        case .inactive: "Connect Calendar"
        case .loading: "Loading calendars…"
        case .denied: "Calendar access denied"
        case .failed: "Calendar unavailable"
        case .ready: calendar.selectedIDs.isEmpty ? "Choose calendars" : "Nothing on this day"
        }
    }

    private var selectedDayEvents: [CalendarEntry] {
        CalendarDaySelection.events(on: ui.selectedDate, from: calendar.days)
    }

    private enum AgendaItem: Identifiable {
        case event(CalendarEntry), reminder(ReminderEntry)
        var id: String {
            switch self {
            case .event(let event): "event-\(event.id)"
            case .reminder(let reminder): "reminder-\(reminder.id)"
            }
        }
        var date: Date {
            switch self {
            case .event(let event): event.start
            case .reminder(let reminder): reminder.due
            }
        }
    }

    private var agendaItems: [AgendaItem] {
        let events = selectedDayEvents.map(AgendaItem.event)
        let due = reminders.entries.filter { Calendar.current.isDate($0.due, inSameDayAs: ui.selectedDate) }
            .map(AgendaItem.reminder)
        return (events + due).sorted { $0.date < $1.date }
    }

    private var shelfContent: some View {
        HStack(spacing: 18) {
            Button { open(.shelf) } label: {
                Label("Shelf", systemImage: "doc.on.doc")
                    .font(.system(size: 14, weight: .medium))
            }.buttonStyle(.plain)
            ShelfHorizontalStrip(items: shelf.items, dragStarted: dragStart,
                                 dragEnded: dragEnd, accepted: { shelf.remove($0) })
                .frame(height: 50)
        }
    }

    private var track: MediaSnapshot? {
        if case .ready(let value) = media.status { return value }
        return nil
    }
}
