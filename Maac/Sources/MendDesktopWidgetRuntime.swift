import AppKit
import Combine
import EventKit
import ImageIO
import SwiftUI

@MainActor
final class MendDesktopStorageStore: ObservableObject {
    @Published private(set) var available: Int64?
    @Published private(set) var total: Int64?
    private var work: Task<Void, Never>?
    func setVisible(_ visible: Bool) {
        if !visible { work?.cancel(); work = nil; return }
        guard work == nil else { return }
        work = Task { [weak self] in
            while !Task.isCancelled {
                let value = await Task.detached(priority: .utility) { () -> (Int64?, Int64?) in
                    let home = FileManager.default.homeDirectoryForCurrentUser
                    let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
                    return (values?.volumeAvailableCapacityForImportantUsage, values?.volumeTotalCapacity.map(Int64.init))
                }.value
                guard !Task.isCancelled, let self else { return }
                if self.available != value.0 { self.available = value.0 }
                if self.total != value.1 { self.total = value.1 }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

/// One Calendar service for all Desktop Calendar and Next Event widgets.
/// Access is requested only by an explicit enable button.
@MainActor
final class MendDesktopCalendarService: ObservableObject {
    @Published private(set) var permission: AgendaAuthorization = .notDetermined
    @Published private(set) var selectedDate = Calendar.current.startOfDay(for: Date())
    @Published private(set) var entries: [CalendarEntry] = []
    @Published private(set) var next: CalendarEntry?
    private let provider = LiveAgendaEventProvider()
    private var calendarVisible = false
    private var nextVisible = false
    private var timer: Timer?
    private var lastRefresh = Date.distantPast
    private var lastSelectedRefresh = Date.distantPast
    private var selectedIDs: Set<String>?
    private var requesting = false
    private var changeJob: DispatchWorkItem?

    init() {
        provider.onChange = { [weak self] in self?.scheduleRefresh() }
    }
    deinit { timer?.invalidate(); changeJob?.cancel() }

    func setVisible(calendar: Bool, next: Bool) {
        let calendarAppeared = calendar && !calendarVisible
        let nextAppeared = next && !nextVisible
        guard calendar != calendarVisible || next != nextVisible else { return }
        calendarVisible = calendar; nextVisible = next
        provider.setObservingChanges(calendar || next)
        if !next {
            timer?.invalidate(); timer = nil
            if self.next != nil { self.next = nil }
            lastRefresh = .distantPast
        }
        if !calendar {
            if !entries.isEmpty { entries = [] }
            lastSelectedRefresh = .distantPast
        }
        if !calendar && !next {
            changeJob?.cancel(); changeJob = nil; selectedIDs = nil
            return
        }
        if calendarAppeared || nextAppeared { refresh() }
    }

    func requestAccess() {
        refresh()
        guard permission == .notDetermined, !requesting else {
            if permission == .denied { AgendaPrivacySettings.open(.calendar) }
            return
        }
        requesting = true
        provider.requestAccess(for: .calendar) { [weak self] _, _ in
            self?.requesting = false; self?.refresh(force: true)
        }
    }
    func select(_ date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        guard selectedDate != day else { return }
        selectedDate = day
        lastSelectedRefresh = .distantPast
        if permission == .authorized { refreshSelected() }
    }
    private func refreshAuthorization() -> Bool {
        let value = provider.authorization(for: .calendar)
        if permission != value {
            permission = value; selectedIDs = nil
            lastRefresh = .distantPast; lastSelectedRefresh = .distantPast
        }
        guard value == .authorized else {
            if !entries.isEmpty { entries = [] }
            if next != nil { next = nil }
            timer?.invalidate(); timer = nil
            return false
        }
        return true
    }
    /// EventKit invalidations force a query; frequent settings activation may
    /// check permissions but does not rescan the same calendar repeatedly.
    func refresh(force: Bool = false) {
        guard calendarVisible || nextVisible, refreshAuthorization() else { return }
        if force { selectedIDs = nil }
        let now = Date()
        let age = now.timeIntervalSince(lastSelectedRefresh)
        if calendarVisible && (force || age < 0 || age >= 60) { refreshSelected() }
        if nextVisible && (force || NextEventRefreshPolicy.shouldRefresh(now: now, lastRefresh: lastRefresh, nextEnd: next?.end)) {
            refreshNext()
        } else if nextVisible && timer == nil { scheduleNextRefresh() }
    }
    private func scheduleRefresh() {
        guard calendarVisible || nextVisible else { return }
        selectedIDs = nil
        changeJob?.cancel()
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.changeJob = nil
            self.refresh(force: true)
        }
        changeJob = job
        DispatchQueue.main.asyncAfter(deadline: .now()+0.3, execute: job)
    }
    /// Calendar IDs change only on EventKit invalidation/permission changes.
    /// Share the choice lookup across day and next-event queries.
    private func snapshot(_ start: Date, _ end: Date) -> [CalendarEntry] {
        let selected: Set<String>
        if let selectedIDs { selected = selectedIDs }
        else {
            let choices = provider.calendarSnapshot(from: start, to: end, selectedIDs: [])
            selected = Set(choices.calendars.map(\.calendarIdentifier))
            selectedIDs = selected
        }
        guard !selected.isEmpty else { return [] }
        return provider.calendarSnapshot(from: start, to: end, selectedIDs: selected).events
    }
    private func refreshSelected() {
        guard calendarVisible, refreshAuthorization(),
              let end = Calendar.current.date(byAdding: .day, value: 1, to: selectedDate) else { return }
        let rows = snapshot(selectedDate,end).filter { $0.start < end && $0.end > selectedDate }
            .sorted { if $0.allDay != $1.allDay { return $0.allDay }; return $0.start < $1.start }
        lastSelectedRefresh = Date()
        if rows != entries { entries = rows }
    }
    private func refreshNext() {
        guard nextVisible, refreshAuthorization() else { return }
        let now = Date(); lastRefresh = now
        let end = Calendar.current.date(byAdding: .month, value: 1, to: now) ?? now.addingTimeInterval(30*86400)
        let result = snapshot(now, end).filter { $0.end > now }.min { $0.start < $1.start }
        let extendedEnd = Calendar.current.date(byAdding: .year, value: 1, to: now) ?? end
        let updated = result ?? snapshot(end, extendedEnd).filter { $0.end > now }.min { $0.start < $1.start }
        if next != updated { next = updated }
        scheduleNextRefresh()
    }
    /// One wake-up at the next actionable deadline or five-minute fallback,
    /// not a minute tick merely to discover there is nothing to refresh.
    private func scheduleNextRefresh() {
        timer?.invalidate(); timer = nil
        guard nextVisible, permission == .authorized else { return }
        let interval = MendDesktopRefreshSchedule.nextAgendaDelay(now: Date(), lastRefresh: lastRefresh, nextEnd: next?.end)
        let scheduled = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.nextVisible else { return }
                self.timer = nil
                self.refresh(force: true)
            }
        }
        scheduled.tolerance = min(3, interval * 0.1)
        timer = scheduled
    }
}

final class MendDesktopWidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// One bounded thumbnail cache for every widget display. Mirrored photos
/// share decoded pixels and in-flight work instead of decoding per window.
@MainActor
private final class MendDesktopThumbnailCache {
    private let cache = NSCache<NSString, NSImage>()
    private var pending: [String: Task<CGImage?, Never>] = [:]
    private var epoch = UUID()
    init() { cache.countLimit = 12; cache.totalCostLimit = 12 * 1024 * 1024 }
    func image(path: String) async -> NSImage? {
        let key = path as NSString
        if let result = cache.object(forKey: key) { return result }
        let stamp = epoch
        let worker: Task<CGImage?, Never>
        if let existing = pending[path] { worker = existing }
        else {
            worker = Task.detached(priority: .utility) {
                guard !Task.isCancelled,
                      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ] as CFDictionary)
            }
            pending[path] = worker
        }
        let decoded = await worker.value
        guard epoch == stamp else { return nil }
        pending[path] = nil
        if let existing = cache.object(forKey: key) { return existing }
        guard let decoded else { return nil }
        let result = NSImage(cgImage: decoded, size: .zero)
        cache.setObject(result, forKey: key, cost: decoded.bytesPerRow * decoded.height)
        return result
    }
    func clear() {
        epoch = UUID()
        pending.values.forEach { $0.cancel() }
        pending.removeAll(); cache.removeAllObjects()
    }
}

/// A glance renders three integer percentages, not process history, graphs,
/// alert or preference changes. No monitor subscription exists while hidden.
@MainActor
private final class MendDesktopGlanceStore: ObservableObject {
    @Published private(set) var reading: MendDesktopGlanceReading
    private var observation: AnyCancellable?
    init(monitor: SystemMonitor) {
        reading = MendDesktopGlanceReading(cpu: monitor.snapshot.cpu, ram: monitor.snapshot.memory, gpu: monitor.snapshot.gpu)
        observation = monitor.snapshotPublisher
            .map { MendDesktopGlanceReading(cpu: $0.cpu, ram: $0.memory, gpu: $0.gpu) }
            .removeDuplicates()
            .sink { [weak self] value in
                guard let self, self.reading != value else { return }
                self.reading = value
            }
    }
}

@MainActor
final class MendDesktopWidgetRuntime {
    let store: MendDesktopSceneStore
    let monitor: SystemMonitor
    let media: SystemMediaStore
    var timer: HairlineTimerStore { .shared }
    private var batteryProvider: MendDesktopBatteriesStore?
    private var calendarProvider: MendDesktopCalendarService?
    private var reminderProvider: ReminderStore?
    private var storageProvider: MendDesktopStorageStore?
    private var thumbnailProvider: MendDesktopThumbnailCache?
    private var weatherProvider: WeatherStore?
    private var glanceProvider: MendDesktopGlanceStore?
    var batteries: MendDesktopBatteriesStore {
        if let batteryProvider { return batteryProvider }
        let value = MendDesktopBatteriesStore(); batteryProvider = value; return value
    }
    var calendar: MendDesktopCalendarService {
        if let calendarProvider { return calendarProvider }
        let value = MendDesktopCalendarService(); calendarProvider = value; return value
    }
    var reminders: ReminderStore {
        if let reminderProvider { return reminderProvider }
        let value = ReminderStore(); reminderProvider = value; return value
    }
    var storage: MendDesktopStorageStore {
        if let storageProvider { return storageProvider }
        let value = MendDesktopStorageStore(); storageProvider = value; return value
    }
    fileprivate var thumbnails: MendDesktopThumbnailCache {
        if let thumbnailProvider { return thumbnailProvider }
        let value = MendDesktopThumbnailCache(); thumbnailProvider = value; return value
    }
    var weather: WeatherStore {
        if let weatherProvider { return weatherProvider }
        let value = WeatherStore(); weatherProvider = value; return value
    }
    fileprivate var glance: MendDesktopGlanceStore {
        if let glanceProvider { return glanceProvider }
        let value = MendDesktopGlanceStore(monitor: monitor); glanceProvider = value; return value
    }
    private var demand = MendDesktopWidgetDemand()
    private var weatherRefresh: Timer?
    private var panels: [MendDesktopPanelKey: MendDesktopWidgetPanel] = [:]
    private var panelInteractions: [MendDesktopPanelKey: Bool] = [:]
    private var dayObservation: NSObjectProtocol?
    private var activeObservation: NSObjectProtocol?

    init(store: MendDesktopSceneStore, monitor: SystemMonitor, media: SystemMediaStore) {
        self.store = store; self.monitor = monitor; self.media = media
    }
    deinit {
        weatherRefresh?.invalidate()
        if let dayObservation { NotificationCenter.default.removeObserver(dayObservation) }
        if let activeObservation { NotificationCenter.default.removeObserver(activeObservation) }
    }
    private func reconcileObservations() {
        let center = NotificationCenter.default
        if demand.reminders && dayObservation == nil {
            dayObservation = center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.demand.reminders, let reminders = self.reminderProvider else { return }
                    reminders.setVisible(true, on: Date())
                    reminders.refresh(on: Date())
                }
            }
        } else if !demand.reminders, let dayObservation {
            center.removeObserver(dayObservation); self.dayObservation = nil
        }
        if demand.needsActivationObserver && activeObservation == nil {
            activeObservation = center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.demand.agenda { self.calendarProvider?.refresh() }
                    if self.demand.reminders { self.reminderProvider?.refreshPermissionStatus() }
                    if self.demand.weather { self.weatherProvider?.refreshIfStale() }
                }
            }
        } else if !demand.needsActivationObserver, let activeObservation {
            center.removeObserver(activeObservation); self.activeObservation = nil
        }
    }

    func sync(lateralStorage: Bool) {
        let liveScreens = NSScreen.screens
        var placements: [(String, MendDesktopWidget, CGRect, Bool)] = []
        var kinds = Set<MendDesktopWidgetKind>()
        for screen in liveScreens {
            let display = MendDesktopDisplayInfo.id(for: screen)
            guard let scene = store.scene(for: display) else { continue }
            for widget in scene.visibleWidgets {
                kinds.insert(widget.kind)
                let interactive = widget.kind.interactive || widget.stackID != nil
                placements.append((display, widget, widget.rect.frame(in: screen.visibleFrame), interactive))
            }
        }
        let active = Set(placements.map { MendDesktopPanelKey(displayID: $0.0, widgetID: $0.1.id) })
        for id in Array(panels.keys) where !active.contains(id) {
            releasePanel(panels.removeValue(forKey: id)); panelInteractions.removeValue(forKey: id)
            store.retirePresentation(for: id)
        }
        // Release absent hosts first, then release their last provider. Hosts
        // for newly visible widgets are created only after demand is active.
        configure(kinds, lateralStorage: lateralStorage)
        for (display, widget, frame, interactive) in placements {
            let key = MendDesktopPanelKey(displayID: display, widgetID: widget.id)
            let panel: MendDesktopWidgetPanel
            if let existing = panels[key], panelInteractions[key] == interactive { panel = existing }
            else {
                releasePanel(panels.removeValue(forKey: key))
                store.retirePresentation(for: key)
                panel = MendDesktopWidgetPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
                panel.ignoresMouseEvents = !interactive
                panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
                panel.isExcludedFromWindowsMenu = true; panel.setAccessibilityIdentifier(DockInternalDesktopWindowPolicy.widgetIdentifier(widget.id))
                panel.becomesKeyOnlyIfNeeded = widget.kind != .note && widget.kind != .reminders
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + (interactive ? 1 : -1))
                panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
                let host = NSHostingView(rootView: MendDesktopWidgetSurface(runtime: self, store: store,
                    presentation: store.presentation(for: key), displayID: display, widgetID: widget.id))
                host.sizingOptions = []
                panel.contentView = host
                panels[key] = panel; panelInteractions[key] = interactive
            }
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }

    private func configure(_ kinds: Set<MendDesktopWidgetKind>, lateralStorage: Bool) {
        let next = MendDesktopWidgetDemand(kinds: kinds, lateralStorage: lateralStorage)
        let previous = demand
        guard next != previous else { return }
        demand = next
        if next.changed(.nowPlaying, from: previous) {
            if next.contains(.nowPlaying) { media.activate(for: .desktop) }
            else { media.deactivate(for: .desktop) }
        }
        if next.calendar != previous.calendar || next.nextEvent != previous.nextEvent {
            if next.agenda { calendar.setVisible(calendar: next.calendar, next: next.nextEvent) }
            else {
                calendarProvider?.setVisible(calendar: false, next: false)
                calendarProvider = nil
            }
        }
        if next.reminders != previous.reminders {
            if next.reminders { reminders.setVisible(true, on: Date()) }
            else { reminderProvider?.setVisible(false, on: Date()); reminderProvider = nil }
        }
        if next.changed(.batteries, from: previous) {
            if next.contains(.batteries) { batteries.activate() }
            else { batteryProvider?.deactivate(); batteryProvider = nil }
        }
        if next.weather != previous.weather {
            weatherRefresh?.invalidate(); weatherRefresh = nil
            if next.weather {
                weather.setVisible(true)
                weatherRefresh = Timer.scheduledTimer(withTimeInterval: 15*60, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.demand.weather else { return }
                        self.weatherProvider?.refreshIfStale()
                    }
                }
                weatherRefresh?.tolerance = 60
            } else {
                weatherProvider?.setVisible(false); weatherProvider = nil
            }
        }
        if next.changed(.systemGlance, from: previous) {
            let visible = next.contains(.systemGlance)
            monitor.setMetricsVisible(visible, consumer: "desktop.widgets", metrics: [.cpu, .ram, .gpu])
            if visible { _ = glance }
            else { glanceProvider = nil }
        }
        if next.storage != previous.storage {
            if next.storage { storage.setVisible(true) }
            else { storageProvider?.setVisible(false); storageProvider = nil }
        }
        if next.changed(.timer, from: previous) { timer.setDesktopVisible(next.contains(.timer)) }
        if previous.contains(.photoFrame) && !next.contains(.photoFrame) {
            thumbnailProvider?.clear(); thumbnailProvider = nil
        }
        reconcileObservations()
    }

    private func releasePanel(_ panel: MendDesktopWidgetPanel?) {
        guard let panel else { return }
        // Break NSWindow -> NSHostingView -> widget runtime -> window
        // ownership explicitly, including disconnected mirrored displays.
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    func stop() {
        for (key, panel) in panels { releasePanel(panel); store.retirePresentation(for: key) }
        panels.removeAll(); panelInteractions.removeAll()
        configure([], lateralStorage: false); store.flush()
    }
}

private struct MendDesktopMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow; view.blendingMode = .behindWindow; view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct MendDesktopWidgetSurface: View {
    let runtime: MendDesktopWidgetRuntime
    let store: MendDesktopSceneStore
    @ObservedObject var presentation: MendDesktopWidgetPresentation
    let displayID: String
    let widgetID: UUID
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if let widget = presentation.widget {
            VStack(alignment: .leading, spacing: 5) {
                if widget.stackID != nil {
                    HStack {
                        Text(widget.label.isEmpty ? widget.kind.title : widget.label).font(widget.appearance.font(11, weight: .semibold)).lineLimit(1)
                        Spacer()
                        Button { store.mutate(displayID) { $0.selectStack(widgetID, direction: -1) } } label: { Image(systemName: "chevron.left") }
                        Button { store.mutate(displayID) { $0.selectStack(widgetID) } } label: { Image(systemName: "chevron.right") }
                    }.buttonStyle(.plain)
                } else if !widget.label.isEmpty && widget.kind != .note && widget.kind != .countdown {
                    Text(widget.label).font(widget.appearance.font(11, weight: .semibold)).lineLimit(1)
                }
                content(widget).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            .padding(widget.appearance.surface == .cardless ? 2 : 12)
            .foregroundStyle(widget.appearance.text.color)
            .background { background(widget.appearance) }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
    @ViewBuilder private func background(_ appearance: MendDesktopAppearance) -> some View {
        switch appearance.surface {
        case .cardless: Color.clear
        case .transparent: appearance.background.color.opacity(appearance.opacity * 0.22)
        case .solid: appearance.background.color.opacity(appearance.opacity)
        case .glass:
            if reduceTransparency { appearance.background.color }
            else {
                ZStack {
                    MendDesktopMaterial().opacity(appearance.opacity)
                    appearance.background.color.opacity(appearance.opacity * 0.16)
                }.overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.20)))
            }
        }
    }
    @ViewBuilder private func content(_ widget: MendDesktopWidget) -> some View {
        let appearance = widget.appearance
        switch widget.kind {
        case .clock:
            GeometryReader { geo in
                TimelineView(.everyMinute) { ctx in
                    if widget.effectiveClockStyle == .analog {
                        VStack(spacing: 4) {
                            MendDesktopAnalogClockFace(date: ctx.date, color: appearance.text.color)
                            Text(ctx.date, format: .dateTime.weekday(.wide).day().month(.wide))
                                .font(appearance.font(min(15, max(10, geo.size.height*0.12)), weight: .medium)).lineLimit(1)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 0) {
                            Text(ctx.date, format: .dateTime.hour().minute()).font(appearance.font(min(geo.size.width*0.20, geo.size.height*0.58), weight: .semibold)).monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                            Text(ctx.date, format: .dateTime.weekday(.wide).day().month(.wide)).font(appearance.font(15, weight: .medium)).lineLimit(1)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        case .calendar: MendDesktopInteractiveCalendar(service: runtime.calendar, appearance: appearance)
        case .nextEvent: MendDesktopNextEventWidget(service: runtime.calendar, appearance: appearance)
        case .nowPlaying: MendDesktopMediaWidget(media: runtime.media, appearance: appearance)
        case .batteries: MendDesktopBatteryWidget(store: runtime.batteries, appearance: appearance)
        case .weather: MendDesktopWeatherWidget(store: runtime.weather, appearance: appearance)
        case .reminders: MendDesktopRemindersWidget(store: runtime.reminders, appearance: appearance)
        case .note:
            VStack(alignment: .leading, spacing: 5) {
                Text(widget.label.isEmpty ? "Quick Note" : widget.label).font(appearance.font(12, weight: .semibold))
                TextEditor(text: Binding(get: { store.widget(widgetID, in: displayID)?.note ?? widget.note },
                                         set: { value in store.updateWidget(widgetID, in: displayID, debounce: true) { $0.note = value } }))
                    .scrollContentBackground(.hidden).font(appearance.font(15)).foregroundStyle(appearance.text.color)
            }
        case .timer:
            MendDesktopSharedTimerWidget(widget: widget, timer: runtime.timer)
        case .pomodoro:
            MendDesktopTimerWidget(widget: widget) { action in store.updateWidget(widgetID, in: displayID) { action(&$0.timer) } }
        case .countdown: MendDesktopCountdownWidget(widget: widget)
        case .quickLaunch, .pinnedItems: MendDesktopReferenceWidget(widget: widget)
        case .storage: MendDesktopStorageWidget(store: runtime.storage, appearance: appearance)
        case .systemGlance: MendDesktopGlanceWidget(store: runtime.glance, appearance: appearance)
        case .compass: MendDesktopCompassWidget(widget: widget)
        case .photoFrame: MendDesktopPhotoWidget(path: widget.references.first?.path, cache: runtime.thumbnails)
        case .life: MendDesktopLifeWidget(widget: widget)
        }
    }
}

private struct MendDesktopInteractiveCalendar: View {
    @ObservedObject var service: MendDesktopCalendarService
    let appearance: MendDesktopAppearance
    @State private var displayedMonth = Date()
    private let calendar = Calendar.autoupdatingCurrent
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(displayedMonth, format: .dateTime.month(.wide).year()).font(appearance.font(14, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button { shift(1) } label: { Image(systemName: "chevron.right") }
                }.buttonStyle(.plain)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7), spacing: 2) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday-1+i)%7]).font(appearance.font(9, weight: .medium)).opacity(0.7)
                    }
                    ForEach(CalendarMonth.days(containing: displayedMonth, calendar: calendar), id: \.self) { date in
                        let selected = calendar.isDate(date, inSameDayAs: service.selectedDate)
                        Button { service.select(date) } label: {
                            Text(String(calendar.component(.day, from: date))).font(appearance.font(11, weight: selected ? .bold : .regular))
                                .frame(maxWidth: .infinity, minHeight: 16)
                                .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
                                .opacity(calendar.isDate(date, equalTo: displayedMonth, toGranularity: .month) ? 1 : 0.38)
                        }.buttonStyle(.plain)
                    }
                }
                Divider()
                HStack {
                    Text(service.selectedDate, format: .dateTime.day().month(.abbreviated)).font(appearance.font(11, weight: .semibold))
                    Spacer()
                    Button("Today") { displayedMonth = Date(); service.select(Date()) }.font(.caption).buttonStyle(.plain)
                }
                if service.permission != .authorized {
                    Button(service.permission == .denied ? "Calendar Settings" : "Enable Calendar") { service.requestAccess() }.font(.caption)
                } else if service.entries.isEmpty { Text("No events").font(appearance.font(11)).opacity(0.7) }
                else {
                    ForEach(service.entries.prefix(12)) { event in
                        HStack(alignment: .top, spacing: 4) {
                            Text(event.allDay ? "All day" : event.start.formatted(.dateTime.hour().minute())).font(appearance.font(10)).opacity(0.75)
                            Text(event.title).font(appearance.font(11)).lineLimit(2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }.scrollIndicators(.hidden)
            .onAppear { displayedMonth = service.selectedDate }
            .onChange(of: service.selectedDate) { _, value in
                if !calendar.isDate(value, equalTo: displayedMonth, toGranularity: .month) { displayedMonth = value }
            }
    }
    private func shift(_ count: Int) {
        displayedMonth = calendar.date(byAdding: .month, value: count, to: displayedMonth) ?? displayedMonth
        service.select(displayedMonth)
    }
}

private struct MendDesktopNextEventWidget: View {
    @ObservedObject var service: MendDesktopCalendarService
    let appearance: MendDesktopAppearance
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Next event", systemImage: "calendar.badge.clock").font(appearance.font(12, weight: .semibold)).opacity(0.75)
            if let event = service.next {
                Text(event.title).font(appearance.font(17, weight: .semibold)).lineLimit(2)
                Text(event.allDay ? event.start.formatted(.dateTime.weekday().day().month()) : event.start.formatted(.dateTime.weekday().day().month().hour().minute())).font(appearance.font(12))
            } else if service.permission != .authorized {
                Button(service.permission == .denied ? "Calendar Settings" : "Enable Calendar") { service.requestAccess() }
            } else { Text("No upcoming events").font(appearance.font(13)) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct MendDesktopMediaWidget: View {
    @ObservedObject var media: SystemMediaStore
    let appearance: MendDesktopAppearance
    var body: some View {
        if case .ready(let track) = media.status {
            GeometryReader { geo in
                let art = max(28, min(geo.size.height*0.9, geo.size.width*0.31))
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.13))
                        if let image = track.artwork { Image(nsImage: image).resizable().scaledToFill().clipped() }
                        else { Image(systemName: "music.note").font(.title2) }
                    }.frame(width: art, height: art).clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(track.title).font(appearance.font(15, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                        Text(track.artist.isEmpty ? track.sourceName : track.artist).font(appearance.font(11)).lineLimit(1).opacity(0.8)
                        if let duration = track.duration, duration > 0, let elapsed = track.elapsed { ProgressView(value: min(1,max(0,elapsed/duration))).controlSize(.small) }
                        HStack(spacing: 15) {
                            if let id = track.controls.backward { control(id, "backward.end.fill") }
                            if let id = track.controls.playPause { control(id, track.playing ? "pause.fill" : "play.fill") }
                            if let id = track.controls.forward { control(id, "forward.end.fill") }
                        }.buttonStyle(.plain)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else { Label("Nothing playing", systemImage: "music.note").font(appearance.font(14, weight: .medium)).opacity(0.8) }
    }
    private func control(_ id: Int, _ symbol: String) -> some View {
        Button { media.send(id) } label: { Image(systemName: symbol).frame(minWidth: 22, minHeight: 20) }.disabled(media.busyCommand != nil)
    }
}

private struct MendDesktopBatteryWidget: View {
    @ObservedObject var store: MendDesktopBatteriesStore
    let appearance: MendDesktopAppearance
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("Batteries").font(appearance.font(12, weight: .semibold)).opacity(0.85)
                if store.rows.isEmpty { Text("No batteries available").font(appearance.font(11)) }
                ForEach(store.rows) { row in
                    HStack(spacing: 6) {
                        Image(systemName: row.symbol).frame(width: 17)
                        Text(row.name).lineLimit(1)
                        Spacer(minLength: 4)
                        if row.charging { Image(systemName: "bolt.fill") }
                        Text(row.percent.map { "\($0)%" } ?? "—").monospacedDigit()
                    }.font(appearance.font(12))
                }
            }
        }.scrollIndicators(.hidden)
    }
}

private struct MendDesktopWeatherWidget: View {
    @ObservedObject var store: WeatherStore
    let appearance: MendDesktopAppearance
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            switch store.status {
            case .ready(let reading):
                HStack(spacing: 7) {
                    Image(systemName: reading.symbol).font(appearance.font(26))
                    Text("\(Int(reading.temperature.rounded()))°").font(appearance.font(34, weight: .semibold))
                }
                Text(reading.description).font(appearance.font(13, weight: .medium)).lineLimit(1)
                if let rain = reading.precipitationProbability { Text("Precipitation \(rain)%").font(appearance.font(10)) }
                Text("Open-Meteo").font(appearance.font(9)).opacity(0.6)
            case .inactive: Button("Enable Weather") { store.activate() }
            case .loading: ProgressView().controlSize(.small); Text("Checking weather…").font(.caption)
            case .denied:
                Text("Allow location for Weather").font(.caption)
                Button("Location Settings") {
                    let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
                    if !NSWorkspace.shared.open(url) { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app")) }
                }.font(.caption)
            case .unavailable: Text("Weather unavailable").font(.caption); Button("Retry") { store.refreshIfStale() }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct MendDesktopRemindersWidget: View {
    @ObservedObject var store: ReminderStore
    let appearance: MendDesktopAppearance
    @State private var title = ""
    @State private var saving = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Today", systemImage: "checklist").font(appearance.font(13, weight: .semibold))
                Spacer()
                Button { store.refresh(on: Date()) } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
            }
            if store.permission != .authorized {
                Button(store.permission == .denied ? "Reminders Settings" : "Enable Reminders") {
                    store.refreshPermissionStatus()
                    if store.permission == .denied { AgendaPrivacySettings.open(.reminders) }
                    else if store.permission != .authorized { store.activate(on: Date()) }
                }.font(.caption)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        if store.entries.isEmpty && store.hasSnapshot { Text("Nothing due today").font(appearance.font(11)).opacity(0.7) }
                        ForEach(store.entries.prefix(40)) { entry in
                            HStack(alignment: .top, spacing: 6) {
                                Button { store.complete(entry.id) } label: { Image(systemName: store.pendingCompletionIDs.contains(entry.id) ? "clock" : "circle") }
                                    .buttonStyle(.plain).disabled(store.pendingCompletionIDs.contains(entry.id))
                                Text(entry.title).font(appearance.font(12)).lineLimit(2)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.scrollIndicators(.hidden)
                HStack(spacing: 5) {
                    TextField("New reminder", text: $title).textFieldStyle(.roundedBorder).font(.caption)
                    Button { create() } label: { Image(systemName: "plus.circle.fill") }.buttonStyle(.plain)
                        .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let error = error ?? store.completionError { Text(error).font(.caption2).foregroundStyle(.red).lineLimit(2) }
            }
        }
    }
    private func create() {
        guard !saving, let input = ReminderCreationInput.make(title: title, date: Date(), includeDate: true, includeTime: false) else { return }
        saving = true; error = nil
        Task { @MainActor in
            let result = await store.createReminder(input)
            saving = false; error = result.errorMessage
            if result == .created { title = "" }
        }
    }
}

private struct MendDesktopSharedTimerWidget: View {
    let widget: MendDesktopWidget
    @ObservedObject var timer: HairlineTimerStore
    var body: some View {
        VStack(spacing: 5) {
            Text(widget.label.isEmpty ? "TIMER" : widget.label).font(widget.appearance.font(10, weight: .semibold)).tracking(1).opacity(0.7)
            HStack(spacing: 8) {
                durationButton(-1, symbol: "minus.circle", label: "Decrease duration by one minute")
                Text(timer.state.finished ? "Done" : timer.display)
                    .font(widget.appearance.font(34, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                durationButton(1, symbol: "plus.circle", label: "Increase duration by one minute")
            }
            HStack {
                Button(timer.state.running ? "Pause" : timer.remaining < timer.state.duration && !timer.state.finished ? "Resume" : "Start") {
                    timer.state.running ? timer.pause() : timer.start()
                }
                Button { timer.reset() } label: { Image(systemName: "arrow.counterclockwise") }
            }.controlSize(.small)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func durationButton(_ delta: Int, symbol: String, label: String) -> some View {
        Button { timer.setMinutes(timer.state.duration / 60 + delta) } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 24, height: 24)
        }.buttonStyle(.plain)
            .disabled(timer.state.running || (delta < 0 && timer.state.duration <= 60) || (delta > 0 && timer.state.duration >= 180*60))
            .accessibilityLabel(label).help(label)
    }
}

private struct MendDesktopTimerWidget: View {
    let widget: MendDesktopWidget
    let update: ((inout MendDesktopTimerState) -> Void) -> Void
    @State private var now = Date()
    private var state: MendDesktopTimerState { widget.timer }
    private var remaining: Int { state.remaining(at: now) }
    var body: some View {
        VStack(spacing: 5) {
            Text(widget.kind == .pomodoro ? (state.breakPhase ? "BREAK" : "FOCUS") : "TIMER").font(widget.appearance.font(10, weight: .semibold)).tracking(1).opacity(0.7)
            HStack(spacing: 8) {
                durationButton(-1, symbol: "minus.circle", label: "Decrease duration by one minute")
                Text(remaining == 0 ? "Done" : String(format: "%02d:%02d", remaining/60, remaining%60))
                    .font(widget.appearance.font(34, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
                durationButton(1, symbol: "plus.circle", label: "Increase duration by one minute")
            }
            HStack {
                Button(state.isRunning(at: now) ? "Pause" : "Start") {
                    if state.isRunning(at: Date()) { update { $0.pause(at: Date()) } }
                    else { update { $0.start(at: Date()) } }
                    now = Date()
                }
                Button { update { $0.reset() }; now = Date() } label: { Image(systemName: "arrow.counterclockwise") }
                if widget.kind == .pomodoro {
                    Button(state.breakPhase ? "Focus" : "Break") { update { $0.setBreak(!state.breakPhase) }; now = Date() }
                }
            }.controlSize(.small)
        }
        .task(id: state.deadline) {
            now = Date()
            while !Task.isCancelled, state.isRunning(at: now) {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                now = Date()
            }
        }
    }
    private func durationButton(_ delta: Int, symbol: String, label: String) -> some View {
        Button {
            update { $0.adjustMinutes(by: delta, at: Date()) }; now = Date()
        } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .disabled(state.isRunning(at: now) || (delta < 0 && state.minutes <= 1) || (delta > 0 && state.minutes >= 180))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct MendDesktopCountdownWidget: View {
    let widget: MendDesktopWidget
    @State private var now = Date()
    var body: some View {
        let seconds = Int(max(0, min(315_360_000, widget.countdown.timeIntervalSince(now))))
        VStack(spacing: 4) {
            Text(widget.label.isEmpty ? "Countdown" : widget.label).font(widget.appearance.font(13, weight: .semibold)).lineLimit(1)
            Text(seconds == 0 ? "Arrived" : "\(seconds/86400)d \((seconds%86400)/3600)h \((seconds%3600)/60)m")
                .font(widget.appearance.font(29, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.4).lineLimit(1)
            Text(widget.countdown, format: .dateTime.day().month().year()).font(widget.appearance.font(11)).opacity(0.7)
        }
        .task(id: widget.countdown) {
            now = Date()
            while !Task.isCancelled, widget.countdown > now {
                try? await Task.sleep(for: .seconds(min(60, max(1, widget.countdown.timeIntervalSince(now)))))
                guard !Task.isCancelled else { return }
                now = Date()
            }
        }
    }
}

private struct MendDesktopReferenceWidget: View {
    let widget: MendDesktopWidget
    @State private var openError: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(widget.label.isEmpty ? widget.kind.title : widget.label, systemImage: widget.kind.symbol).font(widget.appearance.font(12, weight: .semibold))
            if widget.references.isEmpty { Text("Add items in Desktop Settings").font(widget.appearance.font(11)).opacity(0.75) }
            else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 65), spacing: 5)], spacing: 5) {
                        ForEach(widget.references) { ref in
                            Button {
                                let ok = NSWorkspace.shared.open(URL(fileURLWithPath: ref.path))
                                openError = ok ? nil : "Could not open " + ref.name
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: URL(fileURLWithPath: ref.path).pathExtension.lowercased() == "app" ? "app" : "doc").font(.title3)
                                    Text(ref.name).font(widget.appearance.font(10)).lineLimit(1).minimumScaleFactor(0.6)
                                }.frame(maxWidth: .infinity).padding(5).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain).help(ref.path)
                        }
                    }
                }.scrollIndicators(.hidden)
                if let openError { Text(openError).font(.caption).lineLimit(2).foregroundStyle(.red) }
            }
        }
    }
}

private struct MendDesktopStorageWidget: View {
    @ObservedObject var store: MendDesktopStorageStore
    let appearance: MendDesktopAppearance
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Storage", systemImage: "internaldrive").font(appearance.font(12, weight: .semibold))
            if let free = store.available {
                Text(ByteCountFormatter.string(fromByteCount: free, countStyle: .decimal)).font(appearance.font(26, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                Text("Available on this Mac").font(appearance.font(11)).opacity(0.7)
                if let total = store.total, total > 0 { ProgressView(value: min(1,max(0,1-Double(free)/Double(total)))).controlSize(.small) }
            } else { Text("Storage unavailable").font(.caption) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MendDesktopGlanceWidget: View {
    @ObservedObject var store: MendDesktopGlanceStore
    let appearance: MendDesktopAppearance
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("System Glance", systemImage: "gauge.with.dots.needle.67percent").font(appearance.font(12, weight: .semibold))
            HStack(spacing: 8) {
                metric("CPU", store.reading.cpu); metric("RAM", store.reading.ram); metric("GPU", store.reading.gpu)
            }.frame(maxWidth: .infinity)
        }
    }
    private func metric(_ label: String, _ value: Int?) -> some View {
        VStack(spacing: 3) {
            Text(label).font(appearance.font(10, weight: .medium)).opacity(0.8)
            Text(value.map { "\($0)%" } ?? "—").font(appearance.font(22, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        }.frame(maxWidth: .infinity)
    }
}

private struct MendDesktopCompassWidget: View {
    let widget: MendDesktopWidget
    var body: some View {
        GeometryReader { geo in
            let radius = max(28, min(geo.size.width,geo.size.height-20))
            VStack(spacing: 3) {
                ZStack {
                    Circle().strokeBorder(widget.appearance.text.color.opacity(0.4),lineWidth: 1)
                    ForEach(Array(["N","E","S","W"].enumerated()), id: \.offset) { i, label in
                        Text(label).font(widget.appearance.font(12,weight:.semibold))
                            .offset(x: sin(Double(i) * Double.pi / 2)*radius*0.39, y: -cos(Double(i) * Double.pi / 2)*radius*0.39)
                    }
                    Image(systemName: "location.north.fill").font(.system(size: radius*0.39, weight: .medium)).foregroundStyle(Color.red).rotationEffect(.degrees(Double(widget.compassAngle)))
                }.frame(width:radius,height:radius)
                Text("Manual · \(widget.compassAngle)°").font(widget.appearance.font(10)).opacity(0.75)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
}

private struct MendDesktopPhotoWidget: View {
    let path: String?
    let cache: MendDesktopThumbnailCache
    @State private var image: NSImage?
    var body: some View {
        GeometryReader { geo in
            if let image {
                Image(nsImage: image).resizable().scaledToFit().frame(width: geo.size.width, height: geo.size.height).clipped()
            } else { Label("Choose a local photo", systemImage: "photo").font(.caption).frame(maxWidth: .infinity,maxHeight:.infinity) }
        }
        .task(id: path) {
            image = nil
            guard let path else { return }
            let thumbnail = await cache.image(path: path)
            guard !Task.isCancelled else { return }
            image = thumbnail
        }
    }
}
