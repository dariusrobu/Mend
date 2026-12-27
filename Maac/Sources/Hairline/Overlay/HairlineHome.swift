import AppKit
import SwiftUI

@MainActor
enum HomePresentation {
    private(set) static var hasOpenedHome = false
    static func selectTodayOnFirstOpen(ui: OverlayUI) {
        guard !hasOpenedHome else { return }
        hasOpenedHome = true
        let today = Calendar.current.startOfDay(for: Date())
        if ui.selectedDate != today { ui.selectedDate = today }
    }
}

struct HairlineHome: View {
    @ObservedObject var ui: OverlayUI
    let shelf: ShelfStore
    let calendar: CalendarStore
    let media: SystemMediaStore
    let weather: WeatherStore
    let reminders: ReminderStore
    @ObservedObject var settings: HairlineSettings
    let clock: HairlineClockStore
    let timer: HairlineTimerStore
    let monitor: SystemMonitor
    let open: (HairlineTab) -> Void
    let showSettings: () -> Void
    let close: () -> Void
    let addReminder: () -> Void
    let addEvent: () -> Void
    let dragStart: () -> Void
    let dragEnd: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            if !ui.homePlan.rows.isEmpty {
                ScrollView(.vertical) {
                    LazyVStack(spacing: ui.homePlan.spacing) {
                        ForEach(ui.homePlan.rows) { row in
                            contentRow(row)
                                .frame(maxWidth: .infinity)
                                .frame(height: row.height, alignment: .top)
                                .overlay(alignment: .top) {
                                    Rectangle().fill(.white.opacity(0.11)).frame(height: 0.7)
                                }
                        }
                    }
                    .padding(.horizontal, ui.homePlan.padding)
                }.scrollIndicators(.visible)
                    .padding(.bottom, ui.homePlan.spacing)
            } else if settings.layout.visibleModules.isEmpty {
                Button("Choose modules", action: showSettings).buttonStyle(.bordered)
                    .frame(maxWidth: .infinity).frame(height: 52)
            }
        }
        .padding(.bottom, ui.homePlan.padding)
        .foregroundStyle(.white)
    }

    private var header: some View {
        VStack(spacing: 3) {
            if ui.homePlan.wrapsHeader {
                HStack(spacing: 8) {
                    clockHeader
                    Spacer(minLength: 3)
                    headerActions
                }
                HStack(spacing: 8) {
                    headerWeather
                    Spacer(minLength: 3)
                    timerPill
                    glancePill
                }
            } else {
                HStack(spacing: 8) {
                    clockHeader
                    Spacer(minLength: 3)
                    headerWeather
                    timerPill
                    glancePill
                    headerActions
                }
            }
        }
        .padding(.horizontal, ui.homePlan.padding).frame(height: ui.homePlan.headerHeight)
    }

    @ViewBuilder private var clockHeader: some View {
        if settings.layout.enabled.contains(.clock) { HairlineClockHeader(clock: clock) }
        else { Capsule().fill(.white.opacity(0.5)).frame(width: 24, height: 3) }
    }
    @ViewBuilder private var headerWeather: some View {
        if settings.layout.enabled.contains(.weather) { HairlineWeatherCard(weather: weather) }
    }
    @ViewBuilder private var timerPill: some View {
        if settings.layout.enabled.contains(.timer) {
            HairlineTimerPill(timer: timer, expanded: ui.timerExpanded) { ui.timerExpanded.toggle() }
        }
    }
    @ViewBuilder private var glancePill: some View {
        if settings.layout.enabled.contains(.systemGlance) {
            Button { ui.glanceExpanded.toggle() } label: {
                HairlineGlanceHeader(monitor: monitor)
            }.buttonStyle(.plain)
                .help(ui.glanceExpanded ? "Hide system details" : "Show system details")
                .accessibilityLabel("System Glance")
        }
    }
    private var headerActions: some View {
        HStack(spacing: 4) {
            if settings.layout.enabled.contains(.shelf) {
                Button { open(.shelf) } label: {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 14))
                        .frame(width: 23, height: 25).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Shelf — drop files on Hairline").accessibilityLabel("Open Shelf")
            }
            Button(action: showSettings) {
                Image(systemName: "gearshape").font(.system(size: 16))
                    .frame(width: 25, height: 25).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Hairline Settings").accessibilityLabel("Hairline Settings")
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                    .frame(width: 23, height: 25).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Close Hairline").accessibilityLabel("Close Hairline")
        }
    }

    @ViewBuilder private func contentRow(_ row: HairlineLayoutPlan.Row) -> some View {
        if row.isPaired {
            HStack(alignment: .top, spacing: 11) {
                ForEach(row.modules, id: \.self) { module in
                    if module != row.modules.first {
                        Rectangle().fill(.white.opacity(0.12)).frame(width: 0.7)
                            .padding(.vertical, 9)
                    }
                    if module == .media {
                        section(module, compact: true)
                            .frame(width: ui.homePlan.mediaColumnWidth)
                    } else {
                        section(module, compact: true)
                            .frame(maxWidth: .infinity)
                    }
                }
            }.frame(maxHeight: .infinity, alignment: .top)
        } else {
            section(row.modules[0])
        }
    }

    @ViewBuilder private func section(_ module: HairlineModule, compact: Bool = false) -> some View {
        switch module {
        case .agenda:
            HairlineAgendaCard(ui: ui, calendar: calendar, reminders: reminders,
                               settings: settings, open: open, addReminder: addReminder, addEvent: addEvent,
                               compact: compact)
                .padding(.top, 6)
        case .media:
            HairlineMediaCard(media: media, open: open, compact: compact, preferredSource: settings.layout.preferredMediaSource).padding(.top, 5)
        case .timer:
            HairlineTimerSection(timer: timer).padding(.top, 6)
        case .systemGlance:
            HairlineGlanceDetails(monitor: monitor).padding(.top, 6)
        case .shelf:
            HairlineShelfCard(shelf: shelf, open: open, dragStart: dragStart, dragEnd: dragEnd)
                .padding(.top, 4)
        default: EmptyView()
        }
    }
}

private struct HairlineClockHeader: View {
    @ObservedObject var clock: HairlineClockStore
    var body: some View {
        HStack(spacing: 8) {
            Text(clock.now.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(clock.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
    }
}

private struct HairlineTimerPill: View {
    @ObservedObject var timer: HairlineTimerStore
    let expanded: Bool
    let toggle: () -> Void
    private var label: String {
        if timer.state.finished { return timer.compactDisplay == "Done" ? "Done" : "Timer" }
        if timer.state.running || timer.remaining < timer.state.duration { return timer.display }
        return "Timer"
    }
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                Image(systemName: "timer").font(.system(size: 12))
                Text(label).font(.system(size: 11, weight: .medium, design: .monospaced))
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 8))
            }.padding(.horizontal, 7).frame(height: 25)
                .background(.white.opacity(0.075), in: Capsule())
        }.buttonStyle(.plain).help("Timer controls").accessibilityLabel("Toggle timer controls")
    }
}

private struct HairlineTimerSection: View {
    @ObservedObject var timer: HairlineTimerStore
    @State private var draft = ""
    @FocusState private var editingMinutes: Bool
    private var validMinutes: Int? { HairlineTimerState.parseMinutes(draft) }
    private func syncDraft() { draft = String(timer.state.duration / 60) }
    @discardableResult private func commit() -> Bool {
        guard !timer.state.running, let minutes = validMinutes else { return false }
        if minutes != timer.state.duration / 60 { timer.setMinutes(minutes) }
        syncDraft()
        return true
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Timer", systemImage: "timer")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            HStack(spacing: 10) {
                Button { if !timer.state.running { editingMinutes = true } } label: {
                    Text(timer.state.finished ? "Done" : timer.display)
                        .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                        .frame(minWidth: 75, alignment: .leading)
                }.buttonStyle(.plain)
                    .disabled(timer.state.running)
                    .help("Click to enter the timer duration in minutes")
                HStack(spacing: 3) {
                    TextField("Minutes", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .frame(width: 43)
                        .focused($editingMinutes)
                        .accessibilityLabel("Timer minutes")
                        .onSubmit { if commit() { editingMinutes = false } }
                        .onExitCommand { syncDraft(); editingMinutes = false }
                    Text("min").font(.caption).foregroundStyle(.secondary)
                    Stepper("", value: Binding(get: { validMinutes ?? timer.state.duration / 60 },
                        set: { timer.setMinutes($0); syncDraft() }), in: 1...180)
                        .labelsHidden().controlSize(.small)
                }.disabled(timer.state.running)
                    .help("Enter 1–180 minutes and press Return or Start")
                    .overlay(alignment: .bottom) {
                        if !timer.state.running && editingMinutes && validMinutes == nil {
                            Text("1–180 min").font(.system(size: 9))
                                .foregroundStyle(.orange).offset(y: 13)
                        }
                    }
                Spacer(minLength: 0)
                Button(timer.state.running ? "Pause" : timer.remaining < timer.state.duration && !timer.state.finished ? "Resume" : "Start") {
                    if timer.state.running { timer.pause() }
                    else if commit() { editingMinutes = false; timer.start() }
                }.buttonStyle(.borderedProminent).controlSize(.small)
                    .disabled(!timer.state.running && validMinutes == nil)
                Button { timer.reset(); syncDraft(); editingMinutes = false } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.bordered).controlSize(.small).help("Reset timer")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .onAppear { syncDraft() }
            .onChange(of: timer.state.duration) { _, _ in if !editingMinutes { syncDraft() } }
            .onChange(of: timer.state.running) { _, running in if running { editingMinutes = false; syncDraft() } }
            .onChange(of: editingMinutes) { old, current in
                if old && !current { if !commit() { syncDraft() } }
            }
    }
}

private struct HairlineGlanceHeader: View {
    @ObservedObject var monitor: SystemMonitor
    private func percent(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))%" } ?? "—" }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                Text("CPU \(percent(monitor.snapshot.cpu))")
                Text("RAM \(percent(monitor.snapshot.memory))")
                Text("GPU \(percent(monitor.snapshot.gpu))")
            }
            HStack(spacing: 4) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                Text(percent(monitor.snapshot.cpu))
            }
        }
        .font(.system(size: 9, weight: .medium, design: .monospaced))
        .foregroundStyle(.white.opacity(0.8)).lineLimit(1)
    }
}

private struct HairlineGlanceDetails: View {
    @ObservedObject var monitor: SystemMonitor
    private func percent(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))%" } ?? "—" }
    private func speed(_ value: Double?) -> String {
        guard let value else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(max(0, value)), countStyle: .decimal) + "/s"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("CPU \(percent(monitor.snapshot.cpu))")
                Spacer()
                Text("RAM \(percent(monitor.snapshot.memory))")
                Spacer()
                Text("GPU \(percent(monitor.snapshot.gpu))")
            }.font(.system(size: 12, weight: .medium, design: .monospaced))
            HStack(spacing: 12) {
                Label(speed(monitor.snapshot.download), systemImage: "arrow.down")
                Label(speed(monitor.snapshot.upload), systemImage: "arrow.up")
                Spacer(minLength: 0)
                Text(monitor.snapshot.powerWatts.map { String(format: "%.1f W", $0) } ?? "Power —")
            }.font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.65))
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

private struct HairlineWeatherCard: View {
    @ObservedObject var weather: WeatherStore
    var body: some View {
        HStack(spacing: 5) {
            switch weather.status {
            case .ready(let reading):
                Image(systemName: reading.symbol).font(.system(size: 16))
                Text("\(Int(reading.temperature.rounded()))°").font(.system(size: 13, weight: .semibold))
                Text(reading.description).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            case .inactive, .denied:
                Button { weather.activate() } label: {
                    Label("Weather", systemImage: "cloud.sun").font(.system(size: 11))
                }.buttonStyle(.plain).help("Enable weather")
            case .loading: ProgressView().controlSize(.small)
            case .unavailable:
                Button { weather.refreshIfStale() } label: {
                    Label("Retry", systemImage: "cloud.slash").font(.system(size: 11))
                }.buttonStyle(.plain)
            }
        }.help("Local weather · Open-Meteo")
    }
}

private struct HairlineMediaCard: View {
    @ObservedObject var media: SystemMediaStore
    let open: (HairlineTab) -> Void
    var compact = false
    var preferredSource = ""
    private var track: MediaSnapshot? { media.snapshot(preferredSource: preferredSource) }
    private func openPlayer() {
        if let track, media.openSource(track) { return }
        open(.media)
    }
    var body: some View {
        Group {
            if compact { compactPlayer }
            else { widePlayer }
        }
    }

    private var compactPlayer: some View {
        VStack(alignment: .center, spacing: 5) {
            HStack(spacing: 5) {
                Button { open(.media) } label: { Label("Now Playing", systemImage: "music.note") }
                    .buttonStyle(.plain)
                    .help("Playback details")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.77))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let track {
                    Text(track.sourceName)
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
            }
            Button(action: openPlayer) { cover }
                .buttonStyle(.plain).help(track.map { "Open " + $0.sourceName } ?? "Playback details")
                .padding(.top, 3)
            if let track {
                Text(track.title).font(.system(size: 12, weight: .semibold))
                    .lineLimit(2).multilineTextAlignment(.center)
                Text(track.artist.isEmpty ? track.sourceName : track.artist)
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                playbackControls(track, spacing: 12)
                progressBar(track)
            } else {
                Text("Nothing playing").font(.system(size: 12, weight: .medium))
                Text("Open a song or video").font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            if let issue = media.commandIssue {
                Text(issue).font(.system(size: 9)).foregroundStyle(.white.opacity(0.68)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 5)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var widePlayer: some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                Button(action: openPlayer) { cover }.buttonStyle(.plain).help(track.map { "Open " + $0.sourceName } ?? "Playback details")
                VStack(alignment: .leading, spacing: 3) {
                    if let track {
                        Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(track.artist.isEmpty ? track.sourceName : track.artist)
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        if !track.artist.isEmpty {
                            Text(track.sourceName).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                        }
                    } else {
                        Text("Nothing playing").font(.system(size: 12, weight: .medium))
                        Text("Open a song or video").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer(minLength: 0)
                Button { open(.media) } label: { Image(systemName: "ellipsis.circle") }
                    .buttonStyle(.plain).help("Playback details")
            }
            if let track {
                playbackControls(track, spacing: 18)
                progressBar(track)
            }
            if let issue = media.commandIssue {
                Text(issue).font(.system(size: 9)).foregroundStyle(.white.opacity(0.68)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
    private func playbackControls(_ track: MediaSnapshot, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Spacer(minLength: 0)
            if let command = track.controls.backward {
                control(command, symbol: command == 18 ? "gobackward.15" : "backward.end.fill", label: "Back / Previous")
            }
            if let command = track.controls.playPause {
                control(command, symbol: track.playing ? "pause.fill" : "play.fill", label: track.playing ? "Pause" : "Play")
            }
            if let command = track.controls.forward {
                control(command, symbol: command == 17 ? "goforward.15" : "forward.end.fill", label: "Forward / Next")
            }
            Spacer(minLength: 0)
        }.frame(height: 27)
    }

    @ViewBuilder private func progressBar(_ track: MediaSnapshot) -> some View {
        if let fraction = MediaTimeline.reportedProgress(duration: track.duration, elapsed: track.elapsed) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.12))
                    Capsule().fill(.white.opacity(0.75)).frame(width: geo.size.width * fraction)
                }
            }.frame(height: 3).help("Last playback position reported by the player")
        }
    }

    private var cover: some View {
        Group {
            if let artwork = track?.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else if let icon = track?.sourceIcon {
                Image(nsImage: icon).resizable().scaledToFit().padding(8)
            } else {
                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: compact ? (track == nil ? 48 : 100) : 64,
               height: compact ? (track == nil ? 48 : 100) : 64).clipped()
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
    private func control(_ command: Int, symbol: String, label: String) -> some View {
        Button { media.send(command) } label: {
            Group {
                if media.busyCommand == command { ProgressView().controlSize(.small) }
                else { Image(systemName: symbol).font(.system(size: 15, weight: .medium)) }
            }.frame(width: 28, height: 30).contentShape(Rectangle())
        }.buttonStyle(HairlinePressStyle())
            .disabled(media.busyCommand != nil)
            .help(label).accessibilityLabel(label)
    }
}

private struct HairlineAgendaCard: View {
    @ObservedObject var ui: OverlayUI
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var reminders: ReminderStore
    @ObservedObject var settings: HairlineSettings
    let open: (HairlineTab) -> Void
    let addReminder: () -> Void
    let addEvent: () -> Void
    var compact = false
    var body: some View { agenda }
    private var agenda: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(ui.selectedDate.formatted(.dateTime.month(.wide).year()))
                    .font(.system(size: compact ? 17 : 21, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 2)
                Button {
                    calendar.refresh(around: ui.selectedDate)
                    reminders.refresh(on: ui.selectedDate)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh Calendar and Reminders")
                .accessibilityLabel("Refresh Calendar and Reminders")
                weekButton(-1, symbol: "chevron.left", label: "Previous week")
                weekButton(1, symbol: "chevron.right", label: "Next week")
            }
            HStack(spacing: 2) {
                ForEach(CalendarWeek.days(containing: ui.selectedDate), id: \.self) { date in
                    let isSelected = Calendar.current.isDate(date, inSameDayAs: ui.selectedDate)
                    let hasEvents = !CalendarDaySelection.events(on: date, from: calendar.days).isEmpty
                    Button {
                        if ui.selectedDate != date { ui.selectedDate = date }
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
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(isSelected ? .white.opacity(0.10) : .clear, in: Capsule())
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                }
            }
            .frame(maxWidth: .infinity)
            Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
            calendarSection
            Rectangle().fill(.white.opacity(0.10)).frame(height: 1)
            remindersSection
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Keep both data sources visible even on a day with a long reminder list.
    /// Each section has its own scrolling area, and Calendar retains its
    /// separate tab for calendar selection and the wider date range.
    private var calendarSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: "calendar").font(.system(size: 12))
                Text("Calendar Events").font(.system(size: 12, weight: .semibold))
                if calendar.permission == .authorized {
                    Text("\(selectedDayEvents.count)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Button { open(.calendar) } label: {
                    Text(compact ? "Calendars" : "Choose calendars").font(.system(size: 10)).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 8))
                }.buttonStyle(.plain)
                    .help("Calendar details and calendar selection")
                    .foregroundStyle(.white.opacity(0.65))
                if calendar.permission == .authorized {
                    Button(action: addEvent) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 26, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Add Event")
                    .accessibilityLabel("Add Event")
                }
            }
            if let action = permissionAction(for: .calendar) {
                action
            } else if selectedDayEvents.isEmpty {
                Text(calendarMessage)
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 24)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(selectedDayEvents) { event in
                            Button { open(.calendar) } label: { eventRow(event) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.visible)
                .frame(height: min(82, Double(selectedDayEvents.count) * 31))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: "checklist").font(.system(size: 12))
                Text("Reminders").font(.system(size: 12, weight: .semibold))
                if reminders.permission == .authorized && reminders.hasSnapshot {
                    Text("\(visibleReminderCount)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 3)
                if reminders.permission == .authorized {
                    Text(reminderSummary)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58)).lineLimit(1)
                    Button(action: addReminder) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 26, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Add Reminder")
                    .accessibilityLabel("Add Reminder")
                }
            }
            if let message = reminders.completionError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(message).font(.system(size: 10)).lineLimit(2)
                    Spacer(minLength: 0)
                    Button { reminders.dismissCompletionError() } label: {
                        Image(systemName: "xmark").font(.system(size: 10))
                    }.buttonStyle(.plain).accessibilityLabel("Dismiss reminder error")
                }
                .foregroundStyle(.white.opacity(0.9))
            }
            if let action = permissionAction(for: .reminders) { action }
            if reminders.permission == .authorized {
                if visibleReminderCount == 0 {
                    Text(reminders.status == .failed ? "Unable to load reminders" : !reminders.hasSnapshot ? "Loading reminders…" : reminders.totalCount == 0 ? "No incomplete reminders" : "No reminders for this day")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 24)
                } else {
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if !selectedDayReminders.isEmpty && (!todayOverdue.isEmpty || !todayUndated.isEmpty) {
                                reminderSectionHeader("Due", count: selectedDayReminders.count)
                            }
                            ForEach(selectedDayReminders) { reminderRow($0) }
                            if !todayOverdue.isEmpty {
                                reminderSectionHeader("Overdue", count: todayOverdue.count)
                                ForEach(todayOverdue) { reminderRow($0, showDate: true) }
                            }
                            if !todayUndated.isEmpty {
                                reminderSectionHeader("No Date", count: todayUndated.count)
                                ForEach(todayUndated) { reminderRow($0) }
                            }
                        }
                    }.scrollIndicators(.visible)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var selectedDayReminders: [ReminderEntry] {
        reminders.entries.filter { item in
            item.due.map { Calendar.current.isDate($0, inSameDayAs: ui.selectedDate) } ?? false
        }
    }
    private var todayOverdue: [ReminderEntry] {
        settings.reminderDisplayOptions.showsOverdue(on: ui.selectedDate, now: Date(), calendar: .current) ? reminders.overdueEntries : []
    }
    private var todayUndated: [ReminderEntry] {
        settings.reminderDisplayOptions.showsUndated(on: ui.selectedDate, now: Date(), calendar: .current) ? reminders.undatedEntries : []
    }
    private var visibleReminderCount: Int { selectedDayReminders.count + todayOverdue.count + todayUndated.count }

    /// Keep connection actions outside the scrolling event list. Access can
    /// always be granted even when a busy day fills the agenda.
    private func permissionAction(for consumer: AgendaConsumer) -> AnyView? {
        let permission = consumer == .calendar ? calendar.permission : reminders.permission
        let loading = consumer == .calendar ? calendar.status == .loading : reminders.status == .loading
        let name = consumer == .calendar ? "Calendar" : "Reminders"
        switch permission {
        case .notDetermined, nil:
            if loading {
                return AnyView(HStack {
                    ProgressView().controlSize(.small)
                    Text("Waiting for \(name) permission…").font(.system(size: 11))
                    Spacer()
                }.frame(height: 22))
            }
            if consumer == .reminders && reminders.permissionReadFailed {
                return AnyView(Button { AgendaPrivacySettings.open(.reminders) } label: {
                    Label("Reminders access not verified · Open System Settings", systemImage: "lock")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).frame(height: 25)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain))
            }
            return AnyView(Button {
                if consumer == .calendar { calendar.activate() }
                else { reminders.activate(on: ui.selectedDate) }
            } label: {
                Label("Enable \(name)", systemImage: "plus.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).frame(height: 25)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain))
        case .denied:
            return AnyView(Button { AgendaPrivacySettings.open(consumer) } label: {
                Label("\(name): Open System Settings", systemImage: "lock")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).frame(height: 25)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain))
        case .authorized:
            if consumer == .reminders && reminders.status == .failed {
                return AnyView(Button { reminders.refresh(on: ui.selectedDate) } label: {
                    Label("Retry Reminders", systemImage: "arrow.clockwise")
                        .font(.system(size: 11)).frame(height: 22)
                }.buttonStyle(.plain))
            }
            return nil
        }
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
        .frame(height: 31)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
    }

    private var reminderSummary: String {
        if reminders.status == .failed { return "Reminders unavailable" }
        guard reminders.hasSnapshot else { return "Loading…" }
        var counts: [String] = []
        let options = settings.reminderDisplayOptions
        if options.showsOverdue(on: ui.selectedDate, now: Date(), calendar: .current) {
            counts.append("\(todayOverdue.count) overdue")
        }
        if options.showsUndated(on: ui.selectedDate, now: Date(), calendar: .current) {
            counts.append("\(todayUndated.count) no date")
        }
        return counts.joined(separator: " · ")
    }

    private func reminderSectionHeader(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.system(size: 11, weight: .semibold))
            Text("\(count)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            Spacer()
        }
        .padding(.top, 8).padding(.bottom, 3)
        .foregroundStyle(.white.opacity(0.84))
    }

    private func reminderRow(_ reminder: ReminderEntry, showDate: Bool = false) -> some View {
        HStack(spacing: 12) {
            Button { reminders.complete(reminder.id) } label: {
                Group {
                    if reminders.pendingCompletionIDs.contains(reminder.id) {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "circle")
                            .font(.system(size: 17, weight: .medium))
                    }
                }
                .frame(width: 24, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(reminders.pendingCompletionIDs.contains(reminder.id) || reminders.permission != .authorized)
            .help("Mark complete in Apple Reminders")
            .accessibilityLabel("Complete reminder: \(reminder.title)")
            Text(reminder.due.map { due in
                showDate ? due.formatted(.dateTime.month(.abbreviated).day()) :
                    (reminder.hasTime ? due.formatted(date: .omitted, time: .shortened) : "All day")
            } ?? "No date")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                .frame(width: 54, alignment: .leading)
            Text(reminder.title)
                .font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(height: 31)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
    }

    private func weekButton(_ delta: Int, symbol: String, label: String) -> some View {
        Button {
            ui.selectedDate = CalendarWeek.shifted(ui.selectedDate, weeks: delta)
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
        case .ready: calendar.selectedIDs.isEmpty ? "Choose calendars to see events" : "No calendar events for this day"
        }
    }

    private var selectedDayEvents: [CalendarEntry] {
        CalendarDaySelection.events(on: ui.selectedDate, from: calendar.days)
    }

}

private struct HairlineShelfCard: View {
    @ObservedObject var shelf: ShelfStore
    let open: (HairlineTab) -> Void
    let dragStart: () -> Void
    let dragEnd: () -> Void
    var body: some View {
        if shelf.items.isEmpty {
            Button { open(.shelf) } label: {
                Label("Shelf · Drop files here", systemImage: "tray.and.arrow.down")
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.buttonStyle(.plain)
        } else { shelfContent }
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

}
