import AppKit
import Combine
import SwiftUI

@MainActor
final class OverlayUI: ObservableObject {
    @Published var tab: HairlineTab = .home
    @Published var isDragging = false
    @Published var expanded = false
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
        sender.draggingSource is ShelfNativeTableView || sender.draggingSource is ShelfChipView
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isShelfDrag(sender) {
            HairlineLog.record("drop.ignore_internal_shelf_drag zone=\(diagnosticName)")
            return []
        }
        let files = localFiles(sender)
        HairlineLog.record("drop.enter zone=\(diagnosticName) localFiles=\(files.count) names=\(files.map(\.lastPathComponent))")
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
        HairlineLog.record("drop.perform zone=\(diagnosticName) result=accepted paths=\(files.map(\.path))")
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
    override func draw(_ dirtyRect: NSRect) {
        let body = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor(calibratedWhite: 0.16, alpha: 0.93).setFill()
        body.fill()
        NSColor(calibratedWhite: 1, alpha: 0.22).setStroke()
        body.lineWidth = 1
        body.stroke()
        let accent = NSBezierPath(roundedRect: NSRect(x: bounds.midX - 18, y: 3,
                                                     width: 36, height: 2), xRadius: 1, yRadius: 1)
        NSColor(calibratedWhite: 0.82, alpha: 0.9).setFill()
        accent.fill()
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
    private let reminders = ReminderStore()
    private let settings: HairlineSettings
    private let line = HairlinePanel(contentRect: NSRect(x: 0, y: 0, width: 68, height: 12),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let panel = HairlinePanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 238),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var hoverTimer: Timer?
    private var closeTimer: Timer?
    private var panelWasOpen = false
    private var subscriptions = Set<AnyCancellable>()

    init(shelf: ShelfStore, calendar: CalendarStore, media: SystemMediaStore,
         weather: WeatherStore, settings: HairlineSettings) {
        self.shelf = shelf
        self.calendar = calendar
        self.media = media
        self.weather = weather
        self.settings = settings
        let lineView = HairlineLineView(frame: NSRect(x: 0, y: 0, width: 68, height: 12))
        let panelView = FileDropView(frame: NSRect(x: 0, y: 0, width: 620, height: 238))
        lineView.diagnosticName = "line"
        panelView.diagnosticName = "panel"
        let content = CompactHairlineContent(ui: ui, shelf: shelf, calendar: calendar, media: media,
                                      weather: weather, reminders: reminders,
                                      layoutChanged: { [weak self] in self?.sync() },
                                      close: { [weak self] in self?.close() },
                                      showSettings: { [weak self] in self?.showSettings?() },
                                      dragStart: { [weak self] in self?.shelfDragStarted() },
                                      dragEnd: { [weak self] in self?.dragEnded() })
        let host = NSHostingView(rootView: content)
        let backdrop = NotchMaterialView(frame: panelView.bounds)
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: .darkAqua)
        backdrop.wantsLayer = true
        backdrop.layer?.masksToBounds = true
        backdrop.autoresizingMask = [.width, .height]
        panelView.addSubview(backdrop)
        host.frame = backdrop.bounds
        host.autoresizingMask = [.width, .height]
        backdrop.addSubview(host)
        line.contentView = lineView
        panel.contentView = panelView
        for window in [line, panel] {
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .transient]
        }
        panel.hasShadow = true
        lineView.entered = { [weak self] in self?.lineEntered() }
        lineView.exited = { [weak self] in self?.lineExited() }
        panelView.entered = { [weak self] in self?.panelEntered() }
        panelView.exited = { [weak self] in self?.panelExited() }
        for view in [lineView as FileDropView, panelView] {
            view.dragStarted = { [weak self] in self?.dragStarted() }
            view.dragEnded = { [weak self] in self?.dragEnded() }
            view.dropped = { [weak self] files in self?.drop(files) }
        }
        panel.escapeHandler = { [weak self] in self?.close() }
        settings.onChange = { [weak self] in self?.reposition() }
        media.$status.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizeOpenPanel() }
        }.store(in: &subscriptions)
        calendar.$days.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizeOpenPanel() }
        }.store(in: &subscriptions)
        shelf.$items.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizeOpenPanel() }
        }.store(in: &subscriptions)
        ui.$selectedDate.sink { [weak self] _ in
            DispatchQueue.main.async { self?.resizeOpenPanel() }
        }.store(in: &subscriptions)
        reposition()
        line.orderFrontRegardless()
    }

    func reposition() {
        guard let screen = settings.screen() else { return }
        let area = screen.frame
        let lineBottom = area.maxY - line.frame.height
        line.setFrameOrigin(NSPoint(x: area.midX - line.frame.width / 2, y: lineBottom))
        panel.setFrameOrigin(NSPoint(x: area.midX - panel.frame.width / 2,
                                     y: area.maxY - panel.frame.height))
    }

    func openFromMenu() { state.openExplicitly(); sync() }

    private func lineEntered() {
        state.lineEntered()
        closeTimer?.invalidate()
        hoverTimer?.invalidate()
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.state.openAfterHover()
                self?.sync()
            }
        }
    }
    private func lineExited() {
        state.lineExited()
        hoverTimer?.invalidate()
        scheduleClose()
    }
    private func panelEntered() { state.panelEntered(); closeTimer?.invalidate() }
    private func panelExited() { state.panelExited(); scheduleClose() }
    private func dragStarted() {
        HairlineLog.record("overlay.dragStarted keeping_panel_open=true")
        state.dragStarted()
        ui.isDragging = true
        ui.tab = .shelf
        hoverTimer?.invalidate()
        closeTimer?.invalidate()
        sync()
    }
    private func shelfDragStarted() {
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
        scheduleClose()
    }
    private func drop(_ files: [URL]) {
        shelf.add(files)
        state.dragEnded()
        ui.isDragging = false
        ui.tab = .shelf
        sync()
        scheduleClose()
    }
    private func scheduleClose() {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.state.closeAfterDelay()
                self?.sync()
            }
        }
    }
    func close() { state.escape(); sync() }
    private func resizeOpenPanel() {
        guard state.isOpen, ui.tab == .home else { return }
        let size = HomePresentation.size(media: media, calendar: calendar,
                                         shelf: shelf, isDragging: ui.isDragging,
                                         selectedDate: ui.selectedDate)
        guard panel.frame.size != size else { return }
        panel.setContentSize(size)
        reposition()
    }
    private func sync() {
        if state.isOpen {
            let justOpened = !panelWasOpen
            panelWasOpen = true
            ui.expanded = state.isExpanded
            let size: NSSize = ui.tab == .home
                ? HomePresentation.size(media: media, calendar: calendar,
                                        shelf: shelf, isDragging: ui.isDragging,
                                        selectedDate: ui.selectedDate)
                : NSSize(width: 480, height: 342)
            if panel.frame.size != size { panel.setContentSize(size) }
            reposition()
            shelf.refreshExistence()
            calendar.preparePreview()
            calendar.refreshIfStale(maxAge: justOpened ? 1 : 10)
            media.activate()
            weather.refreshIfStale()
            if justOpened { reminders.refresh(on: ui.selectedDate) }
            panel.orderFrontRegardless()
        } else {
            panelWasOpen = false
            ui.expanded = false
            ui.tab = .home
            media.deactivate()
            panel.orderOut(nil)
            line.orderFrontRegardless()
        }
    }
}
