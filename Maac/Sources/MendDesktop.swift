import AppKit
import Combine
import EventKit
import SwiftUI

private enum MendDesktopPosition: String, CaseIterable, Identifiable {
    case original, topLeft, topCenter, topRight, middleLeft, center, middleRight
    case bottomLeft, bottomCenter, bottomRight

    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Current position"
        case .topLeft: return "Top left"
        case .topCenter: return "Top center"
        case .topRight: return "Top right"
        case .middleLeft: return "Middle left"
        case .center: return "Center"
        case .middleRight: return "Middle right"
        case .bottomLeft: return "Bottom left"
        case .bottomCenter: return "Bottom center"
        case .bottomRight: return "Bottom right"
        }
    }
}

private enum MendDesktopSize: String, CaseIterable, Identifiable {
    case normal, large

    var id: String { rawValue }
    var title: String { self == .normal ? "Normal" : "Large" }
    var factor: CGFloat { self == .normal ? 1 : 1.4 }
}

@MainActor
final class MendDesktopSettings: ObservableObject {
    let scenes = MendDesktopSceneStore()
    @Published var clockEnabled: Bool {
        didSet {
            UserDefaults.standard.set(clockEnabled, forKey: "mend.desktop.clockEnabled")
            onChange?()
        }
    }
    @Published var calendarEnabled: Bool {
        didSet {
            UserDefaults.standard.set(calendarEnabled, forKey: "mend.desktop.calendarEnabled")
            onChange?()
        }
    }
    @Published var nextEventEnabled: Bool {
        didSet {
            UserDefaults.standard.set(nextEventEnabled, forKey: "mend.desktop.nextEventEnabled")
            onChange?()
        }
    }
    @Published var nowPlayingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(nowPlayingEnabled, forKey: "mend.desktop.nowPlayingEnabled")
            onChange?()
        }
    }
    @Published var batteriesEnabled: Bool {
        didSet {
            UserDefaults.standard.set(batteriesEnabled, forKey: "mend.desktop.batteriesEnabled")
            onChange?()
        }
    }
    @Published var weatherEnabled: Bool {
        didSet {
            UserDefaults.standard.set(weatherEnabled, forKey: "mend.desktop.weatherEnabled")
            onChange?()
        }
    }
    @Published fileprivate var clockPosition: MendDesktopPosition {
        didSet { save(clockPosition, forKey: "mend.desktop.clockPosition") }
    }
    @Published fileprivate var calendarPosition: MendDesktopPosition {
        didSet { save(calendarPosition, forKey: "mend.desktop.calendarPosition") }
    }
    @Published fileprivate var nowPlayingPosition: MendDesktopPosition {
        didSet { save(nowPlayingPosition, forKey: "mend.desktop.nowPlayingPosition") }
    }
    @Published fileprivate var batteriesPosition: MendDesktopPosition {
        didSet { save(batteriesPosition, forKey: "mend.desktop.batteriesPosition") }
    }
    @Published fileprivate var weatherPosition: MendDesktopPosition {
        didSet { save(weatherPosition, forKey: "mend.desktop.weatherPosition") }
    }
    @Published fileprivate var clockSize: MendDesktopSize {
        didSet { save(clockSize, forKey: "mend.desktop.clockSize") }
    }
    @Published fileprivate var calendarSize: MendDesktopSize {
        didSet { save(calendarSize, forKey: "mend.desktop.calendarSize") }
    }
    @Published fileprivate var nowPlayingSize: MendDesktopSize {
        didSet { save(nowPlayingSize, forKey: "mend.desktop.nowPlayingSize") }
    }
    @Published fileprivate var batteriesSize: MendDesktopSize {
        didSet { save(batteriesSize, forKey: "mend.desktop.batteriesSize") }
    }
    @Published fileprivate var weatherSize: MendDesktopSize {
        didSet { save(weatherSize, forKey: "mend.desktop.weatherSize") }
    }
    let lateral = MendLateralPanelStore()
    static let widgetsEnabledKey = "mend.desktop.widgetsEnabled"
    @Published var widgetsEnabled: Bool {
        didSet {
            guard widgetsEnabled != oldValue else { return }
            UserDefaults.standard.set(widgetsEnabled, forKey: Self.widgetsEnabledKey)
            onChange?()
        }
    }
    var onChange: (() -> Void)?

    init() {
        clockEnabled = UserDefaults.standard.bool(forKey: "mend.desktop.clockEnabled")
        calendarEnabled = UserDefaults.standard.bool(forKey: "mend.desktop.calendarEnabled")
        nextEventEnabled = UserDefaults.standard.bool(forKey: "mend.desktop.nextEventEnabled")
        nowPlayingEnabled = UserDefaults.standard.bool(forKey: "mend.desktop.nowPlayingEnabled")
        batteriesEnabled = UserDefaults.standard.bool(forKey: "mend.desktop.batteriesEnabled")
        weatherEnabled = UserDefaults.standard.bool(forKey: "mend.desktop.weatherEnabled")
        let defaults = UserDefaults.standard
        clockPosition = MendDesktopPosition(rawValue: defaults.string(forKey: "mend.desktop.clockPosition") ?? "") ?? .original
        calendarPosition = MendDesktopPosition(rawValue: defaults.string(forKey: "mend.desktop.calendarPosition") ?? "") ?? .original
        nowPlayingPosition = MendDesktopPosition(rawValue: defaults.string(forKey: "mend.desktop.nowPlayingPosition") ?? "") ?? .original
        batteriesPosition = MendDesktopPosition(rawValue: defaults.string(forKey: "mend.desktop.batteriesPosition") ?? "") ?? .original
        weatherPosition = MendDesktopPosition(rawValue: defaults.string(forKey: "mend.desktop.weatherPosition") ?? "") ?? .original
        clockSize = MendDesktopSize(rawValue: defaults.string(forKey: "mend.desktop.clockSize") ?? "") ?? .normal
        calendarSize = MendDesktopSize(rawValue: defaults.string(forKey: "mend.desktop.calendarSize") ?? "") ?? .normal
        nowPlayingSize = MendDesktopSize(rawValue: defaults.string(forKey: "mend.desktop.nowPlayingSize") ?? "") ?? .normal
        batteriesSize = MendDesktopSize(rawValue: defaults.string(forKey: "mend.desktop.batteriesSize") ?? "") ?? .normal
        weatherSize = MendDesktopSize(rawValue: defaults.string(forKey: "mend.desktop.weatherSize") ?? "") ?? .normal
        widgetsEnabled = defaults.object(forKey: Self.widgetsEnabledKey) as? Bool ?? true
    }

    private func save(_ position: MendDesktopPosition, forKey key: String) {
        if position == .original { UserDefaults.standard.removeObject(forKey: key) }
        else { UserDefaults.standard.set(position.rawValue, forKey: key) }
        onChange?()
    }

    private func save(_ size: MendDesktopSize, forKey key: String) {
        UserDefaults.standard.set(size.rawValue, forKey: key)
        onChange?()
    }

}

enum MendDesktopEditorPage: String, CaseIterable, Identifiable {
    case widgets = "Widgets"
    case panel = "Edge"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .widgets: "square.grid.3x3"
        case .panel: "sidebar.right"
        }
    }
}

struct MendDesktopSettingsView: View {
    @ObservedObject var settings: MendDesktopSettings
    @State private var page: MendDesktopEditorPage

    init(settings: MendDesktopSettings, initialPage: MendDesktopEditorPage = .widgets) {
        self.settings = settings
        self._page = State(initialValue: initialPage)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 13) {
                Image(systemName: "display").font(.system(size: 24, weight: .semibold))
                    .frame(width: 44, height: 44).foregroundStyle(.white)
                    .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Desktop").font(.system(size: 25, weight: .semibold))
                    Text("Arrange useful information around your workspace.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 10)
                Picker("Editor", selection: $page) {
                    ForEach(MendDesktopEditorPage.allCases) { mode in
                        Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                    }
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 250)
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            if page == .widgets {
                HStack {
                    Toggle("Enable Widgets", isOn: $settings.widgetsEnabled).toggleStyle(.switch)
                    Spacer()
                    if !settings.widgetsEnabled {
                        Text("Layout preserved · Widgets are not running").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal, 22).padding(.vertical, 10)
                Divider()
                MendDesktopSceneEditor(store: settings.scenes)
            } else {
                MendLateralPanelEditor(store: settings.lateral)
            }
            Divider()
            HStack {
                Label("Changes saved automatically", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                Spacer()
                Text(page == .widgets ? "Select · place · resize" : "Place · arrange · collapse").foregroundStyle(.secondary)
            }.font(.caption).padding(.horizontal, 22).padding(.vertical, 11)
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

@MainActor
final class MendDesktopController {
    private let systemMonitor: SystemMonitor
    let settings = MendDesktopSettings()
    private let media: SystemMediaStore
    private var widgets: MendDesktopWidgetRuntime?
    private var lateralPanel: MendLateralPanelController?
    private var screenObservation: NSObjectProtocol?
    private var workspaceObservation: NSObjectProtocol?
    private var lifecycleObservations: [NSObjectProtocol] = []
    private var systemAsleep = false
    private var screensAsleep = false
    private var sessionInactive = false
    private var pendingReposition: DispatchWorkItem?
    private var started = false

    var isWidgetsEnabled: Bool { settings.widgetsEnabled }
    var isEdgeEnabled: Bool { settings.lateral.options.enabled }
    func setWidgetsEnabled(_ value: Bool) { settings.widgetsEnabled = value }
    func setEdgeEnabled(_ value: Bool) { settings.lateral.update { $0.enabled = value } }
    func toggleEdgePanel() {
        guard started, isEdgeEnabled, !systemAsleep, !screensAsleep, !sessionInactive else { return }
        if lateralPanel == nil { performReposition() }
        lateralPanel?.toggleFromMenu()
    }

    init(systemMonitor: SystemMonitor, media: SystemMediaStore) {
        self.systemMonitor = systemMonitor
        self.media = media
    }

    func start() {
        guard !started else { return }
        started = true
        settings.onChange = { [weak self] in self?.reconcileModules() }
        settings.scenes.onLayoutChange = { [weak self] in self?.reposition() }
        settings.lateral.onChange = { [weak self] in self?.reconcileModules() }
        reconcileModules()
    }

    private func installObservations() {
        guard screenObservation == nil else { return }
        screenObservation = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.reposition() } }
        workspaceObservation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.reposition() } }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            lifecycleObservations.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                Task { @MainActor in self?.workspaceLifecycle(notification.name) }
            })
        }
    }
    private func removeObservations() {
        if let screenObservation { NotificationCenter.default.removeObserver(screenObservation); self.screenObservation = nil }
        if let workspaceObservation { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObservation); self.workspaceObservation = nil }
        for observer in lifecycleObservations { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        lifecycleObservations.removeAll()
        systemAsleep = false; screensAsleep = false; sessionInactive = false
    }
    private func closeWidgets() { widgets?.stop(); widgets = nil }
    private func closeEdge() { lateralPanel?.stop(); lateralPanel = nil }

    private func reconcileModules() {
        guard started else { return }
        if !isWidgetsEnabled { closeWidgets() }
        if !isEdgeEnabled { closeEdge() }
        if !isWidgetsEnabled && !isEdgeEnabled {
            pendingReposition?.cancel(); pendingReposition = nil
            removeObservations()
            return
        }
        installObservations()
        reposition()
    }
    private func workspaceLifecycle(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification: systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: screensAsleep = true
        case NSWorkspace.screensDidWakeNotification: screensAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive = false
        default: return
        }
        if systemAsleep || screensAsleep || sessionInactive {
            pendingReposition?.cancel(); pendingReposition = nil
            closeWidgets(); closeEdge()
        } else { reposition() }
    }

    func stop() {
        started = false
        pendingReposition?.cancel(); pendingReposition = nil
        closeWidgets(); closeEdge(); removeObservations()
        settings.scenes.flush()
        settings.onChange = nil; settings.scenes.onLayoutChange = nil; settings.lateral.onChange = nil
    }

    // Display and Space notifications often arrive in bursts. Coalesce
    // them, retain existing hosts, and change frame only when geometry changes.
    func reposition() {
        guard started, isWidgetsEnabled || isEdgeEnabled else { return }
        pendingReposition?.cancel()
        let job = DispatchWorkItem { [weak self] in self?.performReposition() }
        pendingReposition = job
        DispatchQueue.main.asyncAfter(deadline: .now()+0.12, execute: job)
    }

    private func performReposition() {
        pendingReposition = nil
        guard started, !systemAsleep, !screensAsleep, !sessionInactive else { return }
        guard let screen = NSScreen.screens.first else { closeWidgets(); closeEdge(); return }
        if isWidgetsEnabled {
            let displays = MendDesktopDisplayInfo.connected()
            let legacy = settings.scenes.hasSavedDocument || !settings.scenes.document.displays.isEmpty ? [] : legacyWidgets(screen)
            settings.scenes.connect(displays, legacy: legacy)
            // Do not construct calendar, Bluetooth, reminder, or storage
            // providers when no enabled widget is actually on a live display.
            let hasWidgets = displays.contains { !(settings.scenes.scene(for: $0.id)?.visibleWidgets.isEmpty ?? true) }
            if hasWidgets {
                if widgets == nil { widgets = MendDesktopWidgetRuntime(store: settings.scenes, monitor: systemMonitor, media: media) }
                widgets?.sync(lateralStorage: false)
            } else { closeWidgets() }
        } else { closeWidgets() }
        if isEdgeEnabled {
            if lateralPanel == nil { lateralPanel = MendLateralPanelController(store: settings.lateral, monitor: systemMonitor) }
            lateralPanel?.sync(screens: NSScreen.screens)
        } else { closeEdge() }
    }

    /// Migrate the enabled v0 desktop widgets once, without changing any of
    /// the original preference keys. Existing cardless positions and sizes
    /// are projected into each monitor's normalized visible rectangle.
    private func legacyWidgets(_ screen: NSScreen) -> [MendDesktopWidget] {
        let frame = screen.frame, visible = screen.visibleFrame
        var output: [MendDesktopWidget] = []
        func place(_ kind: MendDesktopWidgetKind, _ size: NSSize, _ origin: NSPoint) {
            output.append(MendDesktopWidget(kind: kind, rect: .from(frame: CGRect(origin: origin,size:size), visible: visible),
                                            appearance: .legacy))
        }
        if settings.clockEnabled {
            let base = NSSize(width:620,height:170)
            let size = scaled(base, by: scale(for:base,preference:settings.clockSize,in:visible))
            place(.clock,size,position(settings.clockPosition,size:size,in:visible,
                                      original:NSPoint(x:frame.midX-size.width/2,y:frame.maxY-80-size.height)))
        }
        if settings.calendarEnabled {
            let eventVisible = settings.nextEventEnabled
            let base = NSSize(width:290,height:eventVisible ? 364:270)
            let factor = scale(for:base,preference:settings.calendarSize,in:visible)
            let size = scaled(base,by:factor)
            let origin = position(settings.calendarPosition,size:size,in:visible,
                                  original:NSPoint(x:frame.maxX-40-size.width,y:frame.maxY-90-size.height))
            place(.calendar,scaled(NSSize(width:290,height:270),by:factor),
                  NSPoint(x:origin.x,y:origin.y+(eventVisible ? 94*factor:0)))
            if eventVisible { place(.nextEvent,scaled(NSSize(width:290,height:84),by:factor),origin) }
        }
        if settings.nowPlayingEnabled {
            let base = NSSize(width:420,height:154)
            let size = scaled(base,by:scale(for:base,preference:settings.nowPlayingSize,in:visible))
            place(.nowPlaying,size,position(settings.nowPlayingPosition,size:size,in:visible,original:NSPoint(x:frame.minX+40,y:frame.minY+45)))
        }
        if settings.batteriesEnabled {
            let base = NSSize(width:280,height:117)
            let size = scaled(base,by:scale(for:base,preference:settings.batteriesSize,in:visible))
            place(.batteries,size,position(settings.batteriesPosition,size:size,in:visible,original:NSPoint(x:frame.maxX-40-size.width,y:frame.minY+45)))
        }
        if settings.weatherEnabled {
            let base = NSSize(width:280,height:130)
            let size = scaled(base,by:scale(for:base,preference:settings.weatherSize,in:visible))
            place(.weather,size,position(settings.weatherPosition,size:size,in:visible,original:NSPoint(x:frame.minX+40,y:frame.maxY-90-size.height)))
        }
        return output
    }

    private func position(_ choice: MendDesktopPosition, size: NSSize, in visible: NSRect,
                          original: NSPoint) -> NSPoint {
        let horizontal: CGFloat = 40
        let vertical: CGFloat = 45
        let point: NSPoint
        switch choice {
        case .original: point = original
        case .topLeft: point = NSPoint(x: visible.minX + horizontal, y: visible.maxY - vertical - size.height)
        case .topCenter: point = NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - vertical - size.height)
        case .topRight: point = NSPoint(x: visible.maxX - horizontal - size.width, y: visible.maxY - vertical - size.height)
        case .middleLeft: point = NSPoint(x: visible.minX + horizontal, y: visible.midY - size.height / 2)
        case .center: point = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        case .middleRight: point = NSPoint(x: visible.maxX - horizontal - size.width, y: visible.midY - size.height / 2)
        case .bottomLeft: point = NSPoint(x: visible.minX + horizontal, y: visible.minY + vertical)
        case .bottomCenter: point = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + vertical)
        case .bottomRight: point = NSPoint(x: visible.maxX - horizontal - size.width, y: visible.minY + vertical)
        }
        return NSPoint(x: min(max(point.x, visible.minX), max(visible.minX, visible.maxX - size.width)),
                       y: min(max(point.y, visible.minY), max(visible.minY, visible.maxY - size.height)))
    }

    private func scaled(_ size: NSSize, by factor: CGFloat) -> NSSize {
        NSSize(width: size.width * factor, height: size.height * factor)
    }

    private func scale(for size: NSSize, preference: MendDesktopSize, in visible: NSRect) -> CGFloat {
        min(preference.factor, visible.width / size.width, visible.height / size.height)
    }

}

