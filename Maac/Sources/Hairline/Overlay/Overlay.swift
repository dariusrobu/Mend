import AppKit
import Combine
import CoreGraphics
import SwiftUI

@MainActor
final class OverlayUI: ObservableObject {
    @Published var tab: HairlineTab = .home
    @Published var isDragging = false
    @Published var expanded = false
    @Published var timerExpanded = false
    @Published var glanceExpanded = false
    @Published var detailSize = NSSize(width: 480, height: 342)
    @Published var homePlan = HairlineLayoutPlan(preferences: HairlineLayoutPreferences(), displayWidth: 1440, displayHeight: 900)
    @Published var selectedDate = Calendar.current.startOfDay(for: Date())
}

final class HairlinePanel: NSPanel {
    var escapeHandler: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { escapeHandler?() }
        else { super.keyDown(with: event) }
    }
}

final class NotchMaterialView: NSVisualEffectView {
    override func layout() {
        super.layout()
        guard let layer else { return }
        let mask = CAShapeLayer()
        mask.frame = bounds
        var transform = CGAffineTransform(translationX: 0, y: bounds.height)
            .scaledBy(x: 1, y: -1)
        mask.path = NotchPanelShape().path(in: CGRect(origin: .zero, size: bounds.size))
            .cgPath.copy(using: &transform)
        layer.mask = mask
    }
}

protocol ShelfInternalDragSource: AnyObject {}
extension ShelfNativeTableView: ShelfInternalDragSource {}
extension ShelfChipView: ShelfInternalDragSource {}

class FileDropView: NSView {
    var diagnosticName = "drop-zone"
    var entered: (() -> Void)?
    var exited: (() -> Void)?
    var dragStarted: (() -> Void)?
    var dragEnded: (() -> Void)?
    var dropped: (([URL]) -> Void)?
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { entered?() }
    override func mouseExited(with event: NSEvent) { exited?() }

    private func localFiles(_ sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                               options: [.urlReadingFileURLsOnly: true]) ?? [])
            .compactMap { $0 as? URL }.filter(\.isFileURL)
    }

    private func isShelfDrag(_ sender: NSDraggingInfo) -> Bool {
        sender.draggingSource is ShelfInternalDragSource
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isShelfDrag(sender) {
            HairlineLog.record("drop.ignore_internal_shelf_drag zone=\(diagnosticName)")
            return []
        }
        let files = localFiles(sender)
        HairlineLog.record("drop.enter zone=\(diagnosticName) localFiles=\(files.count)")
        guard !files.isEmpty else { return [] }
        dragStarted?()
        return .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isShelfDrag(sender) { return [] }
        return localFiles(sender).isEmpty ? [] : .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if isShelfDrag(sender) { return false }
        let files = localFiles(sender)
        HairlineLog.record("drop.prepare zone=\(diagnosticName) localFiles=\(files.count)")
        return !files.isEmpty
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if isShelfDrag(sender) { return false }
        let files = localFiles(sender)
        guard !files.isEmpty else {
            HairlineLog.record("drop.perform zone=\(diagnosticName) result=rejected reason=no_local_files")
            return false
        }
        HairlineLog.record("drop.perform zone=\(diagnosticName) result=accepted")
        dropped?(files)
        return true
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        if isShelfDrag(sender) { return }
        HairlineLog.record("drop.ended zone=\(diagnosticName)")
        dragEnded?()
    }
}

final class HairlineLineView: FileDropView {
    var clicked: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseUp(with event: NSEvent) { clicked?() }
    var indicatorText = "" {
        didSet { if oldValue != indicatorText { needsDisplay = true } }
    }
    var hudCue: HairlineHUDCue? {
        didSet {
            if oldValue != hudCue {
                setAccessibilityLabel(hudCue?.accessibilityTitle ?? "Hairline")
                needsDisplay = true
            }
        }
    }
    static let hudSize = NSSize(width: 158, height: 24)
    static let indicatorFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let body = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor(calibratedWhite: 0.12, alpha: 0.91).setFill()
        body.fill()
        NSColor(calibratedWhite: 1, alpha: 0.24).setStroke()
        body.lineWidth = 0.8
        body.stroke()
        if let hudCue {
            drawHUD(hudCue)
        } else if indicatorText.isEmpty {
            let accent = NSBezierPath(roundedRect: NSRect(x: bounds.midX - 18, y: 3,
                                                         width: 36, height: 2), xRadius: 1, yRadius: 1)
            NSColor(calibratedWhite: 0.82, alpha: 0.9).setFill()
            accent.fill()
        } else {
            let attributes: [NSAttributedString.Key: Any] = [.font: Self.indicatorFont, .foregroundColor: NSColor.white.withAlphaComponent(0.9)]
            let value = NSAttributedString(string: indicatorText, attributes: attributes)
            let size = value.size()
            value.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2))
        }
    }
    private func drawHUD(_ cue: HairlineHUDCue) {
        let iconRect = CGRect(x: 10, y: (bounds.height - 14) / 2, width: 14, height: 14)
        if let image = NSImage(systemSymbolName: cue.kind.icon, accessibilityDescription: cue.kind.label)?
            .withSymbolConfiguration(.init(paletteColors: [.white.withAlphaComponent(0.9)])) {
            image.draw(in: iconRect)
        }
        let text = NSAttributedString(string: String(cue.percent) + "%", attributes: [
            .font: Self.indicatorFont, .foregroundColor: NSColor.white.withAlphaComponent(0.9)])
        let textSize = text.size()
        let textX = bounds.maxX - textSize.width - 10
        text.draw(at: CGPoint(x: textX, y: (bounds.height - textSize.height) / 2))
        let track = CGRect(x: 31, y: bounds.midY - 2, width: max(0, textX - 40), height: 4)
        guard track.width > 0 else { return }
        NSColor.white.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        if cue.level > 0 {
            NSColor.white.withAlphaComponent(0.92).setFill()
            let filled = CGRect(origin: track.origin, size: CGSize(width: track.width * cue.level, height: track.height))
            NSBezierPath(roundedRect: filled, xRadius: min(2, filled.width / 2), yRadius: 2).fill()
        }
    }

}

@MainActor
final class OverlayCoordinator {
    let ui = OverlayUI()
    var showSettings: (() -> Void)?
    private var state = PanelState()
    private let shelf: ShelfStore
    private let calendar: CalendarStore
    private let media: SystemMediaStore
    private let weather: WeatherStore
    let reminders: ReminderStore
    private let settings: HairlineSettings
    private let monitor: SystemMonitor
    private let clock = HairlineClockStore()
    private let timer = HairlineTimerStore.shared
    private weak var nativeBackdrop: NotchMaterialView?
    private var enabled = true
    private var indicatorDay: Date?
    private var hud = HairlineIndicatorHUDState()
    private var hudExpiry: DispatchWorkItem?
    private var layoutRefreshPending = false
    private var lastMediaLayoutKey: String?
    private var lastMediaIndicatorKey: String?
    private let shortcut = HairlineShortcutController()
    private var workspaceObservers: [NSObjectProtocol] = []
    private enum Suspension: Hashable { case systemSleep, displaySleep, inactiveSession }
    private var suspensions = Set<Suspension>()
    private var fullscreenOnSelectedDisplay = false
    private var lastDisplayID: UInt32?
    private var lastInteraction: HairlineInteractionPreferences?
    // No native window/hosting graph exists for a disabled feature. The
    // collapsed line is small and retained only while enabled; the expanded
    // panel is created on first real use and discarded after a short idle grace.
    private var line: HairlinePanel?
    private var panel: HairlinePanel?
    private var panelReleaseJob: DispatchWorkItem?
    private var hoverTimer: Timer?
    private var closeTimer: Timer?
    private var subscriptions = Set<AnyCancellable>()
    private var reminderWindow: NSWindow?
    private var reminderComposer: ReminderComposerModel?
    private var eventWindow: NSWindow?
    private var eventComposer: EventComposerModel?

    init(shelf: ShelfStore, calendar: CalendarStore, media: SystemMediaStore,
         weather: WeatherStore, settings: HairlineSettings, monitor: SystemMonitor, initiallyEnabled: Bool = true) {
        self.enabled = initiallyEnabled
        self.monitor = monitor
        self.shelf = shelf
        self.calendar = calendar
        self.reminders = ReminderStore(agenda: calendar.agenda)
        self.media = media
        self.weather = weather
        self.settings = settings
        shortcut.onToggle = { [weak self] in self?.toggleFromTrigger() }
        shortcut.onStatus = { [weak self] status in self?.settings.shortcutStatus = status }
        settings.onChange = { [weak self] in self?.settingsChanged() }
        if enabled {
            installSubscriptions()
            shortcut.start()
            configureWorkspaceObservers()
        }
        configureHUDBridge()
        if enabled { settingsChanged() }
    }

    private func installSubscriptions() {
        guard subscriptions.isEmpty else { return }
        ui.$selectedDate.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.enabled, self.state.isOpen else { return }
                self.syncAgendaVisibility(); self.scheduleLayoutRefresh()
            }
        }.store(in: &subscriptions)
        clock.$now.sink { [weak self] _ in
            guard self?.enabled == true else { return }
            DispatchQueue.main.async { self?.clockChanged() }
        }.store(in: &subscriptions)
        timer.$compactDisplay.removeDuplicates().sink { [weak self] _ in
            guard self?.enabled == true, self?.settings.layout.hasTimerIndicator == true else { return }
            DispatchQueue.main.async { self?.refreshIndicator() }
        }.store(in: &subscriptions)
        // Recompute height only when actual visible counts/availability change.
        // No content polling, no resizing while hidden, and burst updates
        // coalesce into one native window change.
        calendar.$days.sink { [weak self] _ in
            self?.scheduleLayoutRefresh()
            if self?.enabled == true && self?.settings.layout.hasEventIndicator == true {
                DispatchQueue.main.async { self?.refreshIndicator() }
            }
        }.store(in: &subscriptions)
        calendar.$permission.removeDuplicates().sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        reminders.$entries.sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        reminders.$overdueEntries.sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        reminders.$undatedEntries.sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        reminders.$permission.removeDuplicates().sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        reminders.$status.removeDuplicates().sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        reminders.$completionError.removeDuplicates().sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        shelf.$items.map(\.count).removeDuplicates().sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        media.$status.sink { [weak self] status in
            guard let self, self.enabled else { return }
            if self.state.isOpen && self.settings.layout.enabled.contains(.media) {
                let key: String
                if case .ready(let track) = status {
                    key = track.source + "|" + String(MediaTimeline.reportedProgress(duration: track.duration, elapsed: track.elapsed) != nil)
                } else { key = "" }
                if self.lastMediaLayoutKey != key {
                    self.lastMediaLayoutKey = key
                    self.scheduleLayoutRefresh()
                }
            }
            if self.settings.layout.hasMediaIndicator && self.presentationAllowed {
                let key: String
                if case .ready(let track) = status, track.playing {
                    key = track.source + "|" + track.title
                } else { key = "" }
                if self.lastMediaIndicatorKey != key {
                    self.lastMediaIndicatorKey = key
                    DispatchQueue.main.async { [weak self] in self?.refreshIndicator() }
                }
            }
        }.store(in: &subscriptions)
        media.$commandIssue.removeDuplicates().sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        ui.$timerExpanded.removeDuplicates().sink { [weak self] _ in self?.scheduleLayoutRefresh() }.store(in: &subscriptions)
        ui.$glanceExpanded.removeDuplicates().sink { [weak self] expanded in
            self?.scheduleLayoutRefresh()
            self?.syncGlanceActivity(expanded: expanded)
        }.store(in: &subscriptions)
    }

    private func configureWindow(_ window: HairlinePanel, shadow: Bool) {
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isReleasedWhenClosed = false
        window.hasShadow = shadow
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }

    private func configureDrop(_ view: FileDropView) {
        view.dragStarted = { [weak self] in self?.dragStarted() }
        view.dragEnded = { [weak self] in self?.dragEnded() }
        view.dropped = { [weak self] files in self?.drop(files) }
    }

    private func ensureLine() -> HairlinePanel {
        if let line { return line }
        let window = HairlinePanel(contentRect: NSRect(x: 0, y: 0, width: 68, height: 12),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configureWindow(window, shadow: false)
        let view = HairlineLineView(frame: CGRect(x: 0, y: 0, width: 68, height: 12))
        view.diagnosticName = "line"
        view.entered = { [weak self] in self?.lineEntered() }
        view.exited = { [weak self] in self?.lineExited() }
        view.clicked = { [weak self] in
            guard let self, self.settings.interaction.click else { return }
            self.toggleFromTrigger()
        }
        configureDrop(view)
        window.contentView = view
        line = window
        return window
    }

    private func ensureExpandedPanel() -> HairlinePanel {
        panelReleaseJob?.cancel(); panelReleaseJob = nil
        if let panel { return panel }
        let frame = CGRect(x: 0, y: 0, width: 620, height: 238)
        let window = HairlinePanel(contentRect: frame,
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configureWindow(window, shadow: true)
        let panelView = FileDropView(frame: frame)
        panelView.diagnosticName = "panel"
        let content = CompactHairlineContent(ui: ui, shelf: shelf, calendar: calendar, media: media,
                                      weather: weather, reminders: reminders, settings: settings,
                                      clock: clock, timer: timer, monitor: monitor,
                                      layoutChanged: { [weak self] in self?.sync() },
                                      close: { [weak self] in self?.close() },
                                      showSettings: { [weak self] in self?.showSettings?() },
                                      addReminder: { [weak self] in self?.showReminderComposer() },
                                      addEvent: { [weak self] in self?.showEventComposer() },
                                      dragStart: { [weak self] in self?.shelfDragStarted() },
                                      dragEnd: { [weak self] in self?.dragEnded() })
        let host = NSHostingView(rootView: content)
        let backdrop = NotchMaterialView(frame: panelView.bounds)
        nativeBackdrop = backdrop
        backdrop.material = .hudWindow
        backdrop.alphaValue = CGFloat(settings.layout.clampedGlassOpacity)
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: .darkAqua)
        backdrop.wantsLayer = true
        backdrop.layer?.masksToBounds = true
        backdrop.autoresizingMask = [.width, .height]
        panelView.addSubview(backdrop)
        host.frame = panelView.bounds
        host.autoresizingMask = [.width, .height]
        host.appearance = NSAppearance(named: .darkAqua)
        panelView.addSubview(host)
        panelView.entered = { [weak self] in self?.panelEntered() }
        panelView.exited = { [weak self] in self?.panelExited() }
        configureDrop(panelView)
        window.escapeHandler = { [weak self] in self?.close() }
        window.contentView = panelView
        panel = window
        return window
    }

    private func releaseExpandedPanel() {
        panelReleaseJob?.cancel(); panelReleaseJob = nil
        guard let old = panel else { return }
        // Cut the SwiftUI hosting/backdrop ownership explicitly. Never close
        // user-owned reminder/event composer windows as part of idle eviction.
        panel = nil; nativeBackdrop = nil
        old.orderOut(nil)
        old.contentView = nil
        old.close()
    }

    private func releaseLine() {
        guard let old = line else { return }
        line = nil
        old.orderOut(nil); old.contentView = nil; old.close()
    }

    private func schedulePanelRelease() {
        guard panel != nil, panelReleaseJob == nil, !state.isOpen, !state.dragging else { return }
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.panelReleaseJob = nil
            guard !self.state.isOpen && !self.state.dragging else { return }
            self.releaseExpandedPanel()
        }
        panelReleaseJob = job
        // Users often reopen while crossing the line; avoid repeatedly
        // creating AppKit/SwiftUI windows within a short interaction burst.
        DispatchQueue.main.asyncAfter(deadline: .now()+15, execute: job)
    }

    deinit {
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        hoverTimer?.invalidate(); closeTimer?.invalidate(); hudExpiry?.cancel(); panelReleaseJob?.cancel()
    }

    /// Turning the feature off drops every global observer, shortcut, visible
    /// consumer and panel. Existing persisted timer deadlines remain intact.
    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        configureHUDBridge()
        if value {
            installSubscriptions()
            shortcut.start(); lastInteraction = nil
            configureWorkspaceObservers()
            settingsChanged()
        } else {
            shortcut.stop()
            subscriptions.removeAll()
            lastMediaLayoutKey = nil; lastMediaIndicatorKey = nil
            for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
            workspaceObservers.removeAll()
            suspensions.removeAll()
            state.escape()
            state.dragEnded(); ui.isDragging = false
            hoverTimer?.invalidate(); hoverTimer = nil
            closeTimer?.invalidate(); closeTimer = nil
            sync()
        }
    }

    private func configureHUDBridge() {
        HairlineHUD.configure(enabled: enabled, present: { [weak self] cue in self?.showIndicatorHUD(cue) },
                              clear: { [weak self] in self?.clearIndicatorHUD() })
    }

    private func showIndicatorHUD(_ cue: HairlineHUDCue) {
        guard presentationAllowed, settings.layout.allowsHUD(cue.kind) else { return }
        hudExpiry?.cancel()
        let revision = hud.present(cue)
        refreshIndicator()
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.hud.expire(revision: revision) else { return }
            self.hudExpiry = nil
            self.refreshIndicator()
        }
        hudExpiry = job
        DispatchQueue.main.asyncAfter(deadline: .now()+1.25, execute: job)
    }

    private func clearIndicatorHUD() {
        hudExpiry?.cancel(); hudExpiry = nil
        hud.clear(); refreshIndicator()
    }

    private func showReminderComposer() {
        reminders.refreshPermissionStatus()
        guard reminders.permission == .authorized else { return }
        if let window = reminderWindow, window.isVisible || reminderComposer?.isSaving == true {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let model = ReminderComposerModel(store: reminders, selectedDate: ui.selectedDate)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 410, height: 325),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Add Reminder — Mend"
        window.isReleasedWhenClosed = false
        model.onSaved = { [weak self, weak window, weak model] in
            window?.close()
            guard let self else { return }
            if let model, model.includeDate {
                self.ui.selectedDate = Calendar.current.startOfDay(for: model.date)
            }
            self.openFromMenu()
        }
        window.contentView = NSHostingView(rootView: ReminderComposerView(model: model, close: { [weak window] in window?.close() }))
        reminderComposer = model
        reminderWindow = window
        close()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showEventComposer() {
        calendar.refreshPermissionStatus()
        guard calendar.permission == .authorized else { return }
        if let window = eventWindow, window.isVisible || eventComposer?.isSaving == true {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let model = EventComposerModel(store: calendar, selectedDate: ui.selectedDate)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 340),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Add Event — Mend"
        window.isReleasedWhenClosed = false
        model.onSaved = { [weak self, weak window, weak model] in
            window?.close()
            guard let self else { return }
            if let model { self.ui.selectedDate = Calendar.current.startOfDay(for: model.start) }
            self.openFromMenu()
        }
        window.contentView = NSHostingView(rootView: EventComposerView(model: model, close: { [weak window] in window?.close() }))
        eventComposer = model
        eventWindow = window
        close()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func scheduleLayoutRefresh() {
        guard enabled, state.isOpen, ui.tab == .home, !layoutRefreshPending else { return }
        layoutRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.layoutRefreshPending = false
            if self.state.isOpen && self.ui.tab == .home { self.reposition() }
        }
    }

    private func contentState() -> HairlineContentState {
        let selected = ui.selectedDate
        let now = Date()
        let prefs = settings.layout
        let options = settings.reminderDisplayOptions
        let agendaEnabled = prefs.enabled.contains(.agenda)
        let due = agendaEnabled ? reminders.entries.filter { item in
            item.due.map { Calendar.current.isDate($0, inSameDayAs: selected) } ?? false
        }.count : 0
        let overdue = agendaEnabled && options.showsOverdue(on: selected, now: now, calendar: .current) ? reminders.overdueEntries.count : 0
        let undated = agendaEnabled && options.showsUndated(on: selected, now: now, calendar: .current) ? reminders.undatedEntries.count : 0
        let extras = (overdue > 0 ? 1 : 0) + (undated > 0 ? 1 : 0) + (due > 0 && (overdue > 0 || undated > 0) ? 1 : 0)
        let permissionRows = (calendar.permission == .authorized ? 0 : 1)
            + ((reminders.permission == .authorized && reminders.status != .failed) ? 0 : 1)
        let mediaState: (ready: Bool, progress: Bool) = {
            if let track = media.snapshot(preferredSource: prefs.preferredMediaSource) { return (true, MediaTimeline.reportedProgress(duration: track.duration, elapsed: track.elapsed) != nil) }
            return (false, false)
        }()
        return HairlineContentState(calendarCount: agendaEnabled ? CalendarDaySelection.events(on: selected, from: calendar.days).count : 0,
                                    reminderCount: due + overdue + undated, reminderGroupHeaders: extras,
                                    permissionRows: agendaEnabled ? permissionRows : 0,
                                    completionError: agendaEnabled && reminders.completionError != nil,
                                    mediaReady: mediaState.ready, mediaHasProgress: mediaState.progress,
                                    mediaHasError: media.commandIssue != nil, shelfCount: shelf.items.count,
                                    timerExpanded: ui.timerExpanded, glanceExpanded: ui.glanceExpanded)
    }

    private var presentationAllowed: Bool {
        enabled && HairlinePresentationGate.allows(screenAvailable: settings.screen() != nil,
                                        suspended: !suspensions.isEmpty,
                                        fullscreen: fullscreenOnSelectedDisplay,
                                        preferences: settings.interaction)
    }

    func screenChanged() {
        guard enabled else { return }
        settings.updateActiveDisplay()
        let display = settings.screen().flatMap(HairlineSettings.id)
        if display != lastDisplayID {
            lastDisplayID = display
            state.escape()
            hoverTimer?.invalidate(); hoverTimer = nil
            closeTimer?.invalidate(); closeTimer = nil
        }
        refreshFullscreen()
        sync()
    }

    private func settingsChanged() {
        guard enabled else { return }
        let prefs = settings.interaction
        if lastInteraction != prefs {
            let previous = lastInteraction
            lastInteraction = prefs
            shortcut.apply(prefs)
            // Changing the trigger cancels any queued old-delay hover/close.
            hoverTimer?.invalidate(); hoverTimer = nil
            closeTimer?.invalidate(); closeTimer = nil
            if previous?.fullscreen != prefs.fullscreen { refreshFullscreen() }
            if prefs.autoHide && state.isOpen && !state.overLine && !state.overPanel && !state.dragging {
                scheduleClose()
            }
        }
        screenChanged()
    }

    private func configureWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        func watch(_ name: Notification.Name, action: @escaping @MainActor (OverlayCoordinator) -> Void) {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.enabled else { return }
                    action(self)
                }
            })
        }
        watch(NSWorkspace.activeSpaceDidChangeNotification) {
            $0.state.escape()
            $0.hoverTimer?.invalidate(); $0.closeTimer?.invalidate()
            $0.refreshFullscreen(); $0.sync()
        }
        watch(NSWorkspace.didActivateApplicationNotification) {
            if $0.settings.updateActiveDisplay() { $0.screenChanged(); return }
            if !$0.settings.interaction.fullscreen {
                $0.refreshFullscreen()
                if !$0.presentationAllowed || $0.line?.isVisible != true { $0.sync() }
            }
        }
        watch(NSWorkspace.willSleepNotification) { $0.suspend(.systemSleep) }
        watch(NSWorkspace.didWakeNotification) { $0.resume(.systemSleep) }
        watch(NSWorkspace.screensDidSleepNotification) { $0.suspend(.displaySleep) }
        watch(NSWorkspace.screensDidWakeNotification) { $0.resume(.displaySleep) }
        watch(NSWorkspace.sessionDidResignActiveNotification) { $0.suspend(.inactiveSession) }
        watch(NSWorkspace.sessionDidBecomeActiveNotification) { $0.resume(.inactiveSession) }
    }
    private func suspend(_ reason: Suspension) {
        guard suspensions.insert(reason).inserted else { return }
        state.escape()
        HairlineHUD.suspend()
        hoverTimer?.invalidate(); hoverTimer = nil
        closeTimer?.invalidate(); closeTimer = nil
        sync()
    }
    private func resume(_ reason: Suspension) {
        guard suspensions.remove(reason) != nil else { return }
        if suspensions.isEmpty { HairlineHUD.resume() }
        screenChanged()
    }

    private func refreshFullscreen() {
        // Default fullscreen support uses public auxiliary-window behavior
        // and never scans windows. The optional hide rule performs a bounded
        // geometry-only check on screen/Space/app events, not a timer.
        guard !settings.interaction.fullscreen,
              let screen = settings.screen(), let id = HairlineSettings.id(screen),
              let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            fullscreenOnSelectedDisplay = false
            return
        }
        let display = CGDisplayBounds(CGDirectDisplayID(id))
        fullscreenOnSelectedDisplay = info.contains { item in
            guard (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == frontmost.processIdentifier,
                  (item[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = item[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return false }
            return HairlinePresentationGate.matchesFullscreen(window: rect, display: display)
        }
    }

    func reposition() {
        guard enabled, let screen = settings.screen(), let line else { return }
        let area = screen.frame
        let safeTop = screen.safeAreaInsets.top
        if !state.isOpen {
            let layout = HairlineAnchorLayout(screen: area, safeTop: safeTop, lineSize: line.frame.size, panelSize: .zero)
            if line.frame != layout.line { line.setFrame(layout.line, display: false) }
            return
        }
        let availableHeight = max(120, min(screen.visibleFrame.height, area.height - safeTop - line.frame.height - 2))
        let plan = HairlineLayoutPlan(preferences: settings.layout, displayWidth: area.width,
                                      displayHeight: availableHeight, content: contentState())
        if ui.homePlan != plan { ui.homePlan = plan }
        let detail = NSSize(width: min(480, max(120, area.width - 24)),
                            height: min(342, availableHeight))
        if ui.detailSize != detail { ui.detailSize = detail }
        let size = ui.tab == .home ? NSSize(width: plan.width, height: plan.height) : detail
        let layout = HairlineAnchorLayout(screen: area, safeTop: safeTop, lineSize: line.frame.size, panelSize: size)
        if line.frame != layout.line { line.setFrame(layout.line, display: false) }
        if state.isOpen, let panel, panel.frame != layout.panel { panel.setFrame(layout.panel, display: false) }
    }

    private func refreshIndicator() {
        guard presentationAllowed, let line, let view = line.contentView as? HairlineLineView else { return }
        let prefs = settings.layout
        if let cue = hud.cue, prefs.allowsHUD(cue.kind) {
            view.hudCue = cue
            if line.frame.size != HairlineLineView.hudSize {
                line.setContentSize(HairlineLineView.hudSize); reposition()
            }
            return
        }
        view.hudCue = nil
        var fragments: [String] = []
        if prefs.hasClockIndicator {
            if prefs.indicatorTime { fragments.append(clock.now.formatted(date: .omitted, time: .shortened)) }
            if prefs.indicatorDate { fragments.append(clock.now.formatted(.dateTime.month(.abbreviated).day())) }
        }
        let mediaTitle = (prefs.hasMediaIndicator ? media.snapshot(preferredSource: prefs.preferredMediaSource) : nil).flatMap { $0.playing ? String($0.title.prefix(23)) : nil } ?? ""
        let now = clock.now
        let upcoming = prefs.hasEventIndicator && calendar.permission == .authorized ?
            calendar.days.flatMap(\.entries).filter { !$0.allDay && $0.start >= now }.min(by: { $0.start < $1.start }) : nil
        let event = upcoming.map {
            $0.start.formatted(date: Calendar.current.isDate($0.start, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
                + " " + String($0.title.prefix(17))
        } ?? ""
        let full = prefs.retractedItems(timer: timer.compactDisplay, media: mediaTitle, event: event, clock: fragments)
            .joined(separator: "  ·  ")
        let maxWidth = min(360, max(150, (settings.screen()?.frame.width ?? 1440) * 0.4))
        let attributes: [NSAttributedString.Key: Any] = [.font: HairlineLineView.indicatorFont]
        var text = full
        if (text as NSString).size(withAttributes: attributes).width + 22 > maxWidth {
            while !text.isEmpty && ((text + "…") as NSString).size(withAttributes: attributes).width + 22 > maxWidth {
                text.removeLast()
            }
            text += "…"
        }
        if view.indicatorText != text { view.indicatorText = text }
        let width = text.isEmpty ? 68 : min(maxWidth, ceil((text as NSString).size(withAttributes: attributes).width) + 22)
        let size = NSSize(width: width, height: text.isEmpty ? 12 : 22)
        if line.frame.size != size { line.setContentSize(size); reposition() }
    }

    private func clockChanged() {
        // Only re-anchor the compact calendar on the day boundary. Events
        // themselves refresh from EventKit notifications, not a minute poll.
        if !state.isOpen && settings.layout.hasEventIndicator && enabled {
            let day = Calendar.current.startOfDay(for: clock.now)
            if day != indicatorDay {
                indicatorDay = day
                syncAgendaVisibility()
            }
        }
        refreshIndicator()
    }

    func openFromMenu() {
        if enabled && settings.updateActiveDisplay() { screenChanged() }
        guard presentationAllowed else { return }
        state.openExplicitly()
        sync()
    }

    private func toggleFromTrigger() {
        if enabled && !state.isOpen && settings.updateActiveDisplay() { screenChanged() }
        guard presentationAllowed else { return }
        hoverTimer?.invalidate(); hoverTimer = nil
        closeTimer?.invalidate(); closeTimer = nil
        state.toggleExplicitly()
        sync()
    }

    private func lineEntered() {
        guard presentationAllowed else { return }
        state.lineEntered()
        closeTimer?.invalidate(); closeTimer = nil
        hoverTimer?.invalidate(); hoverTimer = nil
        guard settings.interaction.hover, !state.isOpen else { return }
        if settings.interaction.openSeconds == 0 {
            state.openAfterHover(); sync(); return
        }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: settings.interaction.openSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.presentationAllowed, self.settings.interaction.hover else { return }
                self.state.openAfterHover()
                self.sync()
            }
        }
    }
    private func lineExited() {
        state.lineExited()
        hoverTimer?.invalidate(); hoverTimer = nil
        scheduleClose()
    }
    private func panelEntered() { state.panelEntered(); closeTimer?.invalidate(); closeTimer = nil }
    private func panelExited() { state.panelExited(); scheduleClose() }
    private func dragStarted() {
        guard presentationAllowed else { return }
        HairlineLog.record("overlay.dragStarted keeping_panel_open=true")
        state.dragStarted()
        ui.isDragging = true
        ui.tab = .shelf
        hoverTimer?.invalidate()
        closeTimer?.invalidate()
        sync()
    }
    private func shelfDragStarted() {
        guard presentationAllowed else { return }
        HairlineLog.record("overlay.shelfDragStarted keeping_panel_open=true")
        state.dragStarted()
        ui.isDragging = true
        closeTimer?.invalidate()
        sync()
    }
    private func dragEnded() {
        HairlineLog.record("overlay.dragEnded scheduling_close=true")
        state.dragEnded()
        ui.isDragging = false
        if !state.isOpen { schedulePanelRelease() }
        scheduleClose()
    }
    private func drop(_ files: [URL]) {
        guard presentationAllowed else { return }
        shelf.add(files)
        state.dragEnded()
        ui.isDragging = false
        ui.tab = .shelf
        sync()
        scheduleClose()
    }
    private func scheduleClose() {
        closeTimer?.invalidate(); closeTimer = nil
        guard state.isOpen, settings.interaction.autoHide else { return }
        // Keep a minimum one-shot 50ms bridge when zero is selected, so
        // crossing the 2pt line-to-panel gap does not collapse prematurely.
        let delay = max(0.05, settings.interaction.closeSeconds)
        closeTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.state.closeAfterDelay(autoHide: self.settings.interaction.autoHide)
                self.sync()
            }
        }
    }

    func close() {
        hoverTimer?.invalidate(); hoverTimer = nil
        closeTimer?.invalidate(); closeTimer = nil
        state.escape()
        sync()
    }
    private var moduleActivity: HairlineModuleActivity {
        HairlineModuleActivity(preferences: settings.layout, open: state.isOpen, tab: ui.tab)
    }
    /// Centralize lifecycle and selected-date changes. Hidden/disabled agenda
    /// consumers do not fetch, and unrelated cards never activate their stores.
    private func syncAgendaVisibility() {
        let activity = moduleActivity
        let date = state.isOpen ? ui.selectedDate : Date()
        calendar.setVisible(presentationAllowed && activity.calendar, around: date)
        reminders.setVisible(presentationAllowed && activity.reminders, on: ui.selectedDate)
    }

    private func syncGlanceActivity(expanded: Bool? = nil) {
        let visible = presentationAllowed && moduleActivity.glance
        let details = expanded ?? ui.glanceExpanded
        let metrics: Set<MonitorMetric> = details ? [.cpu, .ram, .gpu, .network, .power] : [.cpu, .ram, .gpu]
        monitor.setMetricsVisible(visible, consumer: "hairline", metrics: metrics)
    }

    private func syncModuleActivity() {
        let activity = moduleActivity
        syncAgendaVisibility()
        let active = presentationAllowed
        let expandedMedia = active && activity.media && state.isOpen
        let compactMedia = active && activity.media && !state.isOpen
        if expandedMedia { media.activate(for: .hairline) }
        if compactMedia { media.activate(for: .hairlineCompact) }
        if !expandedMedia { media.deactivate(for: .hairline) }
        if !compactMedia { media.deactivate(for: .hairlineCompact) }
        weather.setVisible(active && activity.weather)
        clock.setActive(activity.clock && presentationAllowed)
        timer.soundEnabled = enabled && settings.layout.timerSound
        timer.setPresentation(presentationAllowed ? activity.timer : .hidden)
        shelf.setVisible(active && activity.shelf, consumer: "hairline")
        syncGlanceActivity()
        // System Glance is mounted only when visible by SwiftUI and uses the
        // already-running SystemMonitor. No additional sampler is created.
        let shouldBlur = active && state.isOpen && settings.layout.surface == .glass && !MendSurfaceStyle.reduceTransparency
        if nativeBackdrop?.alphaValue != CGFloat(settings.layout.clampedGlassOpacity) {
            nativeBackdrop?.alphaValue = CGFloat(settings.layout.clampedGlassOpacity)
        }
        nativeBackdrop?.blendingMode = shouldBlur ? .behindWindow : .withinWindow
        nativeBackdrop?.state = shouldBlur ? .active : .inactive
        nativeBackdrop?.isHidden = !shouldBlur
        refreshIndicator()
    }

    private func sync() {
        guard presentationAllowed else {
            if hud.cue != nil { clearIndicatorHUD() }
            if state.isOpen { state.escape() }
            if ui.expanded { ui.expanded = false }
            if ui.timerExpanded { ui.timerExpanded = false }
            if ui.glanceExpanded { ui.glanceExpanded = false }
            if ui.tab != .home { ui.tab = .home }
            syncModuleActivity()
            panel?.orderOut(nil)
            line?.orderOut(nil)
            if !enabled || !suspensions.isEmpty {
                // AppKit/SwiftUI release only on real disable or system
                // suspension, not transient fullscreen monitoring.
                state.dragEnded(); ui.isDragging = false
                releaseExpandedPanel()
                releaseLine()
            } else { schedulePanelRelease() }
            return
        }
        let line = ensureLine()
        if state.isOpen {
            if !settings.layout.enabled.contains(.timer) && ui.timerExpanded { ui.timerExpanded = false }
            if !settings.layout.enabled.contains(.systemGlance) && ui.glanceExpanded { ui.glanceExpanded = false }
            if ui.tab == .home { HomePresentation.selectTodayOnFirstOpen(ui: ui) }
            if (ui.tab == .calendar && !settings.layout.enabled.contains(.agenda)) ||
               (ui.tab == .media && !settings.layout.enabled.contains(.media)) { ui.tab = .home }
            if !ui.expanded { ui.expanded = true }
            let panel = ensureExpandedPanel()
            reposition()
            syncModuleActivity()
            if !line.isVisible { line.orderFrontRegardless() }
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else {
            if ui.expanded { ui.expanded = false }
            if ui.timerExpanded { ui.timerExpanded = false }
            if ui.glanceExpanded { ui.glanceExpanded = false }
            if ui.tab != .home { ui.tab = .home }
            syncModuleActivity()
            panel?.orderOut(nil)
            reposition()
            if !line.isVisible { line.orderFrontRegardless() }
            schedulePanelRelease()
        }
    }
}
