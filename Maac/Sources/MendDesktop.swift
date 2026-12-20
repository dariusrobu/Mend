import AppKit
import Combine
import EventKit
import SwiftUI
import UniformTypeIdentifiers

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

private enum MendPanelSize: String, CaseIterable, Identifiable {
    case compact, large
    var id: String { rawValue }
    var title: String { self == .compact ? "Compact" : "Large" }
}

private enum MendPanelSide: String, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
}

private enum MendPanelVertical: String, CaseIterable, Identifiable {
    case top, middle, bottom
    var id: String { rawValue }
}

private enum MendGlanceMetric: String, CaseIterable, Identifiable {
    case cpu, ram, gpu, storage
    var id: String { rawValue }
    var title: String { rawValue.uppercased() }
    var symbol: String { switch self { case .cpu: "cpu"; case .ram: "memorychip"; case .gpu: "display"; case .storage: "internaldrive" } }
}

private struct MendQuickApp: Identifiable, Hashable {
    let path: String
    let name: String
    var id: String { path }
}

private enum MendWallpaperVariant {
    case light, dark
}

@MainActor
final class MendDesktopSettings: ObservableObject {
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
    @Published var lateralPanelEnabled: Bool {
        didSet { UserDefaults.standard.set(lateralPanelEnabled, forKey: "mend.desktop.lateralPanel.enabled"); onChange?() }
    }
    @Published fileprivate var lateralPanelSide: MendPanelSide {
        didSet { UserDefaults.standard.set(lateralPanelSide.rawValue, forKey: "mend.desktop.lateralPanel.side"); onChange?() }
    }
    @Published fileprivate var lateralPanelVertical: MendPanelVertical {
        didSet { UserDefaults.standard.set(lateralPanelVertical.rawValue, forKey: "mend.desktop.lateralPanel.vertical"); onChange?() }
    }
    @Published fileprivate var lateralPanelSize: MendPanelSize {
        didSet { UserDefaults.standard.set(lateralPanelSize.rawValue, forKey: "mend.desktop.lateralPanel.size"); onChange?() }
    }
    @Published fileprivate var lateralQuickApps: [MendQuickApp] {
        didSet { UserDefaults.standard.set(lateralQuickApps.map(\.path), forKey: "mend.desktop.lateralPanel.quickApps"); onChange?() }
    }
    @Published fileprivate var lateralMetrics: [MendGlanceMetric] {
        didSet { UserDefaults.standard.set(lateralMetrics.map(\.rawValue), forKey: "mend.desktop.lateralPanel.metrics"); onChange?() }
    }
    @Published fileprivate var lateralQuickActive: Bool {
        didSet { UserDefaults.standard.set(lateralQuickActive, forKey: "mend.desktop.lateralPanel.quickActive"); onChange?() }
    }
    @Published fileprivate var lateralGlanceActive: Bool {
        didSet { UserDefaults.standard.set(lateralGlanceActive, forKey: "mend.desktop.lateralPanel.glanceActive"); onChange?() }
    }
    @Published fileprivate var lateralOrder: [String] {
        didSet { UserDefaults.standard.set(lateralOrder, forKey: "mend.desktop.lateralPanel.order") }
    }
    @Published var followSystemWallpaper: Bool {
        didSet {
            guard followSystemWallpaper != oldValue else { return }
            UserDefaults.standard.set(followSystemWallpaper, forKey: "mend.desktop.followSystemWallpaper")
            onWallpaperChange?()
        }
    }
    @Published private(set) var lightWallpaperURL: URL? {
        didSet { saveWallpaper(lightWallpaperURL, forKey: "mend.desktop.lightWallpaperPath") }
    }
    @Published private(set) var darkWallpaperURL: URL? {
        didSet { saveWallpaper(darkWallpaperURL, forKey: "mend.desktop.darkWallpaperPath") }
    }
    var onChange: (() -> Void)?
    var onWallpaperChange: (() -> Void)?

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
        lateralPanelEnabled = defaults.bool(forKey: "mend.desktop.lateralPanel.enabled")
        lateralPanelSide = MendPanelSide(rawValue: defaults.string(forKey: "mend.desktop.lateralPanel.side") ?? "") ?? .right
        lateralPanelVertical = MendPanelVertical(rawValue: defaults.string(forKey: "mend.desktop.lateralPanel.vertical") ?? "") ?? .middle
        lateralPanelSize = MendPanelSize(rawValue: defaults.string(forKey: "mend.desktop.lateralPanel.size") ?? "") ?? .compact
        lateralQuickActive = defaults.object(forKey: "mend.desktop.lateralPanel.quickActive") == nil ? true : defaults.bool(forKey: "mend.desktop.lateralPanel.quickActive")
        lateralGlanceActive = defaults.object(forKey: "mend.desktop.lateralPanel.glanceActive") == nil ? true : defaults.bool(forKey: "mend.desktop.lateralPanel.glanceActive")
        let savedPaths = defaults.stringArray(forKey: "mend.desktop.lateralPanel.quickApps") ?? []
        lateralQuickApps = savedPaths.compactMap { path in
            guard let bundle = Bundle(url: URL(fileURLWithPath: path)) else { return nil }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            return MendQuickApp(path: path, name: name)
        }
        lateralMetrics = (defaults.stringArray(forKey: "mend.desktop.lateralPanel.metrics") ?? ["cpu", "ram", "gpu"])
            .compactMap(MendGlanceMetric.init(rawValue:))
        lateralOrder = defaults.stringArray(forKey: "mend.desktop.lateralPanel.order") ?? ["quick", "glance"]
        followSystemWallpaper = defaults.bool(forKey: "mend.desktop.followSystemWallpaper")
        lightWallpaperURL = defaults.string(forKey: "mend.desktop.lightWallpaperPath").map { URL(fileURLWithPath: $0) }
        darkWallpaperURL = defaults.string(forKey: "mend.desktop.darkWallpaperPath").map { URL(fileURLWithPath: $0) }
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

    private func saveWallpaper(_ url: URL?, forKey key: String) {
        if let url { UserDefaults.standard.set(url.path, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
        onWallpaperChange?()
    }

    fileprivate func chooseWallpaper(_ variant: MendWallpaperVariant) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.allowsOtherFileTypes = false
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch variant {
                case .light: if self.lightWallpaperURL != url { self.lightWallpaperURL = url }
                case .dark: if self.darkWallpaperURL != url { self.darkWallpaperURL = url }
                }
            }
        }
    }
}

struct MendDesktopSettingsView: View {
    @ObservedObject var settings: MendDesktopSettings

    var body: some View {
        Form {
            positionRow("Clock", enabled: $settings.clockEnabled, position: $settings.clockPosition,
                        size: $settings.clockSize)
            positionRow("Calendar", enabled: $settings.calendarEnabled, position: $settings.calendarPosition,
                        size: $settings.calendarSize)
            Toggle("Next Event", isOn: $settings.nextEventEnabled)
                .disabled(!settings.calendarEnabled)
            positionRow("Now Playing", enabled: $settings.nowPlayingEnabled, position: $settings.nowPlayingPosition,
                        size: $settings.nowPlayingSize)
            positionRow("Batteries", enabled: $settings.batteriesEnabled, position: $settings.batteriesPosition,
                        size: $settings.batteriesSize)
            positionRow("Weather", enabled: $settings.weatherEnabled, position: $settings.weatherPosition,
                        size: $settings.weatherSize)
            Text("Next Event uses system calendars. Now Playing appears when media is available.")
                .font(.caption).foregroundStyle(.secondary)
            Section("Lateral Panel") {
                Toggle("Enable", isOn: $settings.lateralPanelEnabled)
                Picker("Side", selection: $settings.lateralPanelSide) {
                        Text("Left").tag(MendPanelSide.left); Text("Right").tag(MendPanelSide.right)
                }
                Picker("Vertical", selection: $settings.lateralPanelVertical) {
                        Text("Top").tag(MendPanelVertical.top); Text("Middle").tag(MendPanelVertical.middle); Text("Bottom").tag(MendPanelVertical.bottom)
                }
                Picker("Size", selection: $settings.lateralPanelSize) {
                        ForEach(MendPanelSize.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Quick Launch", isOn: $settings.lateralQuickActive)
                if settings.lateralQuickActive { quickAppsEditor }
                Toggle("System Glance", isOn: $settings.lateralGlanceActive)
                if settings.lateralGlanceActive { metricsEditor }
                if settings.lateralQuickActive && settings.lateralGlanceActive {
                    Picker("Section order", selection: Binding(get: { settings.lateralOrder.first ?? "quick" }, set: { first in settings.lateralOrder = [first, first == "quick" ? "glance" : "quick"] })) {
                        Text("Quick Launch first").tag("quick"); Text("System Glance first").tag("glance")
                    }
                }
            }
            Section("Wallpapers") {
                Toggle("Follow System", isOn: $settings.followSystemWallpaper)
                wallpaperRow("Light", url: settings.lightWallpaperURL) { settings.chooseWallpaper(.light) }
                wallpaperRow("Dark", url: settings.darkWallpaperURL) { settings.chooseWallpaper(.dark) }
            }
        }
        .padding(22)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.96))
    }

    private var quickAppsEditor: some View {
        VStack(alignment: .leading) {
            ForEach(Array(settings.lateralQuickApps.enumerated()), id: \.element.id) { index, app in
                HStack {
                    Text(app.name).lineLimit(1)
                    Spacer()
                    Button("↑") { moveApp(index, by: -1) }.disabled(index == 0)
                    Button("↓") { moveApp(index, by: 1) }.disabled(index == settings.lateralQuickApps.count - 1)
                    Button("Remove") { settings.lateralQuickApps.remove(at: index) }
                }
            }
            Button("Add Application…") { chooseApp() }
        }
    }
    private var metricsEditor: some View {
        VStack(alignment: .leading) {
            ForEach(MendGlanceMetric.allCases) { metric in
                Toggle(metric.title, isOn: Binding(get: { settings.lateralMetrics.contains(metric) }, set: { active in
                    if active && !settings.lateralMetrics.contains(metric) { settings.lateralMetrics.append(metric) }
                    if !active { settings.lateralMetrics.removeAll { $0 == metric } }
                }))
            }
        }
    }
    private func moveApp(_ index: Int, by offset: Int) {
        let target = index + offset
        guard settings.lateralQuickApps.indices.contains(target) else { return }
        settings.lateralQuickApps.swapAt(index, target)
    }
    private func chooseApp() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.application]; panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url, let bundle = Bundle(url: url) else { return }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? url.deletingPathExtension().lastPathComponent
            Task { @MainActor in
                guard !settings.lateralQuickApps.contains(where: { $0.path == url.path }) else { return }
                settings.lateralQuickApps.append(MendQuickApp(path: url.path, name: name))
            }
        }
    }

    private func positionRow(_ title: String, enabled: Binding<Bool>,
                             position: Binding<MendDesktopPosition>, size: Binding<MendDesktopSize>) -> some View {
        HStack {
            Toggle(title, isOn: enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker("Position", selection: position) {
                ForEach(MendDesktopPosition.allCases) { anchor in
                    Text(anchor.title).tag(anchor)
                }
            }
            .labelsHidden()
            .frame(width: 125)
            Picker("Size", selection: size) {
                ForEach(MendDesktopSize.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .labelsHidden()
            .frame(width: 73)
        }
        .controlSize(.small)
    }

    private func wallpaperRow(_ title: String, url: URL?, choose: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(url?.lastPathComponent ?? "No image selected")
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Button("Choose…", action: choose)
        }
    }
}

@MainActor
final class MendDesktopController {
    private let systemMonitor: SystemMonitor
    let settings = MendDesktopSettings()
    private let events = MendDesktopEventStore()
    private let media = SystemMediaStore()
    private let batteries = MendDesktopBatteriesStore()
    private var lateralPanelWindow: NSPanel?
    private var weather: WeatherStore?
    private var clockWindow: NSPanel?
    private var calendarWindow: NSPanel?
    private var eventWindow: NSPanel?
    private var playerWindow: NSPanel?
    private var batteriesWindow: NSPanel?
    private var weatherWindow: NSPanel?
    private var mediaObservation: AnyCancellable?
    private var batteriesObservation: AnyCancellable?
    private var screenObservation: NSObjectProtocol?
    private var workspaceObservation: NSObjectProtocol?
    private var appearanceObservation: NSKeyValueObservation?
    private var appliedWallpaperURL: URL?
    private var appliedWallpaperIsDark: Bool?
    private var appliedWallpaperScreenID: UInt32?

    init(systemMonitor: SystemMonitor) {
        self.systemMonitor = systemMonitor
    }

    func start() {
        settings.onChange = { [weak self] in self?.updateFeatures() }
        settings.onWallpaperChange = { [weak self] in self?.applyWallpaperIfNeeded() }
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.applyWallpaperIfNeeded() }
        }
        mediaObservation = media.$status.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.reposition() }
        }
        batteriesObservation = batteries.$rows.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.reposition() }
        }
        screenObservation = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.reposition() } }
        workspaceObservation = NotificationCenter.default.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.reposition() } }
        updateFeatures()
        applyWallpaperIfNeeded()
    }

    private func updateFeatures() {
        if settings.calendarEnabled && settings.nextEventEnabled { events.activate() }
        else { events.deactivate() }
        if settings.nowPlayingEnabled { media.activate() }
        else { media.deactivate() }
        if settings.batteriesEnabled { batteries.activate() }
        else { batteries.deactivate() }
        if !settings.lateralPanelEnabled || (!settings.lateralQuickActive && !settings.lateralGlanceActive) {
            lateralPanelWindow?.orderOut(nil)
        }
        if settings.weatherEnabled {
            if weather == nil {
                let store = WeatherStore()
                weather = store
                store.activate()
            }
        } else {
            weatherWindow?.close()
            weatherWindow = nil
            weather = nil
        }
        reposition()
    }

    func stop() {
        clockWindow?.close()
        calendarWindow?.close()
        eventWindow?.close()
        playerWindow?.close()
        batteriesWindow?.close()
        weatherWindow?.close()
        lateralPanelWindow?.close()
        lateralPanelWindow = nil
        clockWindow = nil
        calendarWindow = nil
        eventWindow = nil
        playerWindow = nil
        batteriesWindow = nil
        weatherWindow = nil
        weather = nil
        events.deactivate()
        media.deactivate()
        batteries.deactivate()
        mediaObservation = nil
        batteriesObservation = nil
        appearanceObservation = nil
        if let screenObservation { NotificationCenter.default.removeObserver(screenObservation); self.screenObservation = nil }
        if let workspaceObservation { NotificationCenter.default.removeObserver(workspaceObservation); self.workspaceObservation = nil }
        settings.onWallpaperChange = nil
    }

    private func applyWallpaperIfNeeded() {
        guard settings.followSystemWallpaper else {
            appliedWallpaperURL = nil
            appliedWallpaperIsDark = nil
            appliedWallpaperScreenID = nil
            return
        }
        guard let screen = NSScreen.screens.first else { return }
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard let url = isDark ? settings.darkWallpaperURL : settings.lightWallpaperURL,
              url.isFileURL,
              let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .jpeg) || type.conforms(to: .png),
              FileManager.default.isReadableFile(atPath: url.path),
              NSImage(contentsOf: url) != nil else { return }
        let screenID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        guard appliedWallpaperURL != url || appliedWallpaperIsDark != isDark || appliedWallpaperScreenID != screenID else { return }
        let workspace = NSWorkspace.shared
        do {
            if workspace.desktopImageURL(for: screen) != url {
                try workspace.setDesktopImageURL(url, for: screen,
                                                 options: workspace.desktopImageOptions(for: screen) ?? [:])
            }
            appliedWallpaperURL = url
            appliedWallpaperIsDark = isDark
            appliedWallpaperScreenID = screenID
        } catch {
            Diagnostics.log("DESKTOP wallpaper apply failed: \(error.localizedDescription)")
        }
    }

    func reposition() {
        guard let screen = NSScreen.screens.first else {
            stop()
            return
        }
        let frame = screen.frame
        let visible = screen.visibleFrame
        updateLateralPanel(screen: screen)
        if settings.clockEnabled {
            let base = NSSize(width: 620, height: 170)
            let scale = scale(for: base, preference: settings.clockSize, in: visible)
            let size = scaled(base, by: scale)
            let window = ensureWindow(clockWindow, baseSize: base, scale: scale,
                                      content: MendDesktopClock())
            clockWindow = window
            window.setFrameOrigin(position(settings.clockPosition, size: size, in: visible,
                                           original: NSPoint(x: frame.midX - size.width / 2,
                                                             y: frame.maxY - 80 - size.height)))
            window.orderFrontRegardless()
        } else {
            clockWindow?.close()
            clockWindow = nil
        }
        let eventVisible = settings.calendarEnabled && settings.nextEventEnabled
        let calendarGroupBase = NSSize(width: 290, height: eventVisible ? 364 : 270)
        let calendarScale = scale(for: calendarGroupBase, preference: settings.calendarSize, in: visible)
        let calendarGroupSize = scaled(calendarGroupBase, by: calendarScale)
        let calendarGroupOrigin = position(settings.calendarPosition, size: calendarGroupSize, in: visible,
                                           original: NSPoint(x: frame.maxX - 40 - calendarGroupSize.width,
                                                             y: frame.maxY - 90 - calendarGroupSize.height))
        if settings.calendarEnabled {
            let window = ensureWindow(calendarWindow, baseSize: NSSize(width: 290, height: 270),
                                      scale: calendarScale, content: MendDesktopCalendar())
            calendarWindow = window
            window.setFrameOrigin(NSPoint(x: calendarGroupOrigin.x,
                                          y: calendarGroupOrigin.y + (eventVisible ? 94 * calendarScale : 0)))
            window.orderFrontRegardless()
        } else {
            calendarWindow?.close()
            calendarWindow = nil
        }
        if eventVisible {
            let window = ensureWindow(eventWindow, baseSize: NSSize(width: 290, height: 84),
                                      scale: calendarScale, content: MendDesktopNextEvent(store: events))
            eventWindow = window
            window.setFrameOrigin(calendarGroupOrigin)
            window.orderFrontRegardless()
        } else {
            eventWindow?.close()
            eventWindow = nil
        }
        if settings.nowPlayingEnabled, case .ready = media.status {
            let base = NSSize(width: 420, height: 154)
            let scale = scale(for: base, preference: settings.nowPlayingSize, in: visible)
            let size = scaled(base, by: scale)
            let window = ensureWindow(playerWindow, baseSize: base, scale: scale,
                                      content: MendDesktopPlayer(store: media), interactive: true)
            playerWindow = window
            window.setFrameOrigin(position(settings.nowPlayingPosition, size: size, in: visible,
                                           original: NSPoint(x: frame.minX + 40, y: frame.minY + 45)))
            window.orderFrontRegardless()
        } else {
            playerWindow?.close()
            playerWindow = nil
        }
        if settings.batteriesEnabled && !batteries.rows.isEmpty {
            let height = CGFloat(30 + batteries.rows.count * 29)
            let base = NSSize(width: 280, height: height)
            let scale = scale(for: base, preference: settings.batteriesSize, in: visible)
            let size = scaled(base, by: scale)
            let window = ensureWindow(batteriesWindow, baseSize: base, scale: scale,
                                      content: MendDesktopBatteriesView(store: batteries))
            batteriesWindow = window
            window.setFrameOrigin(position(settings.batteriesPosition, size: size, in: visible,
                                           original: NSPoint(x: frame.maxX - 40 - size.width, y: frame.minY + 45)))
            window.orderFrontRegardless()
        } else {
            batteriesWindow?.close()
            batteriesWindow = nil
        }
        if settings.weatherEnabled, let weather {
            let base = NSSize(width: 280, height: 130)
            let scale = scale(for: base, preference: settings.weatherSize, in: visible)
            let size = scaled(base, by: scale)
            let window = ensureWindow(weatherWindow, baseSize: base, scale: scale,
                                      content: MendDesktopWeather(store: weather))
            weatherWindow = window
            window.setFrameOrigin(position(settings.weatherPosition, size: size, in: visible,
                                           original: NSPoint(x: frame.minX + 40,
                                                             y: frame.maxY - 90 - size.height)))
            window.orderFrontRegardless()
        } else {
            weatherWindow?.close()
            weatherWindow = nil
        }
    }

    private func updateLateralPanel(screen: NSScreen) {
        guard settings.lateralPanelEnabled,
              settings.lateralQuickActive || settings.lateralGlanceActive else {
            lateralPanelWindow?.close()
            lateralPanelWindow = nil
            return
        }
        let width: CGFloat = settings.lateralPanelSize == .compact ? 76 : 88
        let icon: CGFloat = settings.lateralPanelSize == .compact ? 32 : 36
        let quickHeight = settings.lateralQuickActive ? CGFloat(settings.lateralQuickApps.count) * (icon + 10) : 0
        let glanceHeight = settings.lateralGlanceActive ? CGFloat(settings.lateralMetrics.count) * 45 : 0
        let separator: CGFloat = settings.lateralQuickActive && settings.lateralGlanceActive ? 13 : 0
        let height = min(screen.visibleFrame.height, max(32, 24 + quickHeight + glanceHeight + separator))
        let x = settings.lateralPanelSide == .left ? screen.frame.minX : screen.frame.maxX - width
        let y: CGFloat
        switch settings.lateralPanelVertical {
        case .top: y = screen.visibleFrame.maxY - height
        case .middle: y = screen.visibleFrame.midY - height / 2
        case .bottom: y = screen.visibleFrame.minY
        }
        let rect = NSRect(x: x, y: y, width: width, height: height)
        if lateralPanelWindow?.frame.size != rect.size {
            lateralPanelWindow?.close()
            let panel = NSPanel(contentRect: rect,
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            panel.collectionBehavior = [.moveToActiveSpace, .stationary, .ignoresCycle]
            panel.contentView = NSHostingView(rootView: MendLateralContent(settings: settings, monitor: systemMonitor) { url in
                NSWorkspace.shared.open(url)
            })
            lateralPanelWindow = panel
        }
        lateralPanelWindow?.setFrame(rect, display: true)
        lateralPanelWindow?.orderFrontRegardless()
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

    private func ensureWindow<Content: View>(_ existing: NSPanel?, baseSize: NSSize,
                                              scale: CGFloat, content: Content,
                                              interactive: Bool = false) -> NSPanel {
        let size = scaled(baseSize, by: scale)
        if let existing,
           abs(existing.frame.width - size.width) < 0.5,
           abs(existing.frame.height - size.height) < 0.5 { return existing }
        existing?.close()
        return makeWindow(size: size, content: content, baseSize: baseSize,
                          scale: scale, interactive: interactive)
    }

    private func makeWindow<Content: View>(size: NSSize, content: Content, baseSize: NSSize,
                                           scale: CGFloat, interactive: Bool = false) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        if scale == 1 {
            panel.contentView = NSHostingView(rootView: content)
        } else {
            panel.contentView = NSHostingView(rootView: content
                .frame(width: baseSize.width, height: baseSize.height)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: size.width, height: size.height, alignment: .topLeading))
        }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = !interactive
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + (interactive ? 1 : -1))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return panel
    }
}

private struct MendLateralMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct MendLateralContent: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject var settings: MendDesktopSettings
    @ObservedObject var monitor: SystemMonitor
    @State private var storageAvailable: Int64?
    let launch: (URL) -> Void

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                ForEach(Array(settings.lateralOrder.enumerated()), id: \.element) { index, section in
                    if index == 1 && settings.lateralQuickActive && settings.lateralGlanceActive &&
                        !settings.lateralQuickApps.isEmpty && !settings.lateralMetrics.isEmpty {
                        Rectangle().fill(.white.opacity(0.3)).frame(height: 1).padding(.vertical, 6)
                    }
                    if section == "quick" && settings.lateralQuickActive {
                        VStack(spacing: 10) {
                            ForEach(settings.lateralQuickApps) { app in
                                Button { launch(URL(fileURLWithPath: app.path)) } label: {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                        .resizable().frame(width: iconSize, height: iconSize)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                                .help(app.name)
                                .accessibilityLabel(app.name)
                            }
                        }
                    }
                    if section == "glance" && settings.lateralGlanceActive {
                        VStack(spacing: 8) {
                            ForEach(settings.lateralMetrics) { metric in
                                VStack(spacing: 2) {
                                    Image(systemName: metric.symbol).font(.system(size: 17))
                                    Text(value(for: metric)).font(.system(size: 11)).monospacedDigit().lineLimit(1)
                                        .minimumScaleFactor(0.75)
                                }
                                .frame(maxWidth: .infinity)
                                .help(metric == .storage ? storageTooltip : metric.title)
                                .accessibilityLabel(metric.title + " " + value(for: metric))
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(Color(nsColor: .labelColor))
        .background {
            let shape = UnevenRoundedRectangle(topLeadingRadius: settings.lateralPanelSide == .left ? 0 : 20,
                bottomLeadingRadius: settings.lateralPanelSide == .left ? 0 : 20,
                bottomTrailingRadius: settings.lateralPanelSide == .right ? 0 : 20,
                topTrailingRadius: settings.lateralPanelSide == .right ? 0 : 20)
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(shape.strokeBorder(.white.opacity(0.3), lineWidth: 0.7))
            } else if #available(macOS 26.0, *) {
                shape.fill(.clear).glassEffect(.regular, in: shape)
                    .overlay(shape.strokeBorder(.white.opacity(0.3), lineWidth: 0.7))
            } else {
                MendLateralMaterial().clipShape(shape)
                    .overlay(shape.strokeBorder(.white.opacity(0.3), lineWidth: 0.7))
            }
        }
        .task(id: settings.lateralMetrics.contains(.storage) && settings.lateralGlanceActive) {
            guard settings.lateralMetrics.contains(.storage), settings.lateralGlanceActive else { return }
            while !Task.isCancelled {
                let available = await Task.detached(priority: .utility) { () -> Int64? in
                    let home = FileManager.default.homeDirectoryForCurrentUser
                    return try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                        .volumeAvailableCapacityForImportantUsage
                }.value
                guard !Task.isCancelled else { return }
                storageAvailable = available
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private var iconSize: CGFloat { settings.lateralPanelSize == .compact ? 32 : 36 }
    private var storageValue: String {
        guard let storageAvailable else { return "—" }
        return ByteCountFormatter.string(fromByteCount: storageAvailable, countStyle: .decimal)
    }
    private var storageTooltip: String { storageAvailable == nil ? "Storage unavailable" : storageValue + " available" }
    private func value(for metric: MendGlanceMetric) -> String {
        if metric == .storage { return storageValue }
        let value: Double? = switch metric {
        case .cpu: monitor.snapshot.cpu
        case .ram: monitor.snapshot.memory
        case .gpu: monitor.snapshot.gpu
        case .storage: nil
        }
        guard let value else { return "—" }
        return String(format: "%.0f%%", value)
    }
}

private struct MendDesktopClock: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let time = DateFormatter()
            let date = DateFormatter()
            let _ = configure(time: time, date: date)
            VStack(spacing: 0) {
                Text(time.string(from: context.date))
                    .font(.system(size: 100, weight: .semibold).italic())
                    .monospacedDigit()
                Text(date.string(from: context.date))
                    .font(.system(size: 18, weight: .medium))
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func configure(time: DateFormatter, date: DateFormatter) {
        time.locale = .autoupdatingCurrent
        time.calendar = .autoupdatingCurrent
        time.dateFormat = "HH:mm"
        date.locale = .autoupdatingCurrent
        date.calendar = .autoupdatingCurrent
        date.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
    }
}

private struct MendDesktopWeather: View {
    @ObservedObject var store: WeatherStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch store.status {
            case .ready(let reading):
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: reading.symbol)
                        .font(.system(size: 34, weight: .light))
                    Text(reading.temperature.formatted(.number.precision(.fractionLength(0))) + "°")
                        .font(.system(size: 46, weight: .medium))
                }
                Text(reading.description).font(.system(size: 16, weight: .medium))
                if let probability = reading.precipitationProbability, (0...100).contains(probability) {
                    Text("Precipitation \(probability)%")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
                }
            case .inactive, .loading:
                Image(systemName: "cloud.sun")
                    .font(.system(size: 30, weight: .light))
                Text("Checking weather…").font(.system(size: 14))
            case .denied:
                Image(systemName: "location.slash")
                    .font(.system(size: 30, weight: .light))
                Text("Allow location for Weather").font(.system(size: 14))
            case .unavailable:
                Image(systemName: "cloud")
                    .font(.system(size: 30, weight: .light))
                Text("Weather unavailable").font(.system(size: 14))
            }
            Text("Open-Meteo")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        .frame(width: 280, height: 130, alignment: .topLeading)
    }
}

private struct MendDesktopCalendar: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            MendDesktopCalendarContent(date: context.date)
        }
    }
}

private struct MendDesktopCalendarContent: View {
    let date: Date

    private var calendar: Calendar { .autoupdatingCurrent }
    private var monthStart: Date {
        calendar.date(from: calendar.dateComponents([.era, .year, .month], from: date)) ?? date
    }
    private var days: Range<Int> { calendar.range(of: .day, in: .month, for: monthStart) ?? 1..<29 }
    private var leading: Int { (calendar.component(.weekday, from: monthStart) - calendar.firstWeekday + 7) % 7 }
    private var weekdayNames: [String] {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.calendar = calendar
        let symbols = formatter.veryShortStandaloneWeekdaySymbols ?? []
        return (0..<7).map { symbols.isEmpty ? "" : symbols[(calendar.firstWeekday - 1 + $0) % 7] }
    }
    private var monthName: String {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.calendar = calendar
        formatter.setLocalizedDateFormatFromTemplate("LLLL y")
        return formatter.string(from: monthStart)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(monthName).font(.system(size: 24, weight: .semibold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 6) {
                ForEach(0..<7, id: \.self) { index in
                    Text(weekdayNames[index]).font(.system(size: 12, weight: .medium)).opacity(0.8)
                }
                ForEach(0..<(leading + days.count), id: \.self) { index in
                    dayCell(index)
                }
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
        .frame(width: 290, height: 270, alignment: .topLeading)
    }

    @ViewBuilder private func dayCell(_ index: Int) -> some View {
        if index < leading {
            Color.clear.frame(height: 27)
        } else {
            let day = index - leading + days.lowerBound
            let isToday = calendar.component(.day, from: date) == day
            Text(String(day))
                .font(.system(size: 14, weight: isToday ? .semibold : .regular))
                .frame(width: 27, height: 27)
                .background(isToday ? Color.purple.opacity(0.75) : .clear, in: Circle())
        }
    }
}

@MainActor
private final class MendDesktopEventStore: ObservableObject {
    @Published private(set) var next: CalendarEntry?
    @Published private(set) var message = "Checking Calendar access…"
    private var store: EKEventStore?
    private var observer: NSObjectProtocol?
    private var timer: Timer?

    func activate() {
        guard store == nil else { return }
        let eventStore = EKEventStore()
        store = eventStore
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged,
                                                          object: eventStore, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            refresh()
        case .notDetermined:
            eventStore.requestFullAccessToEvents { [weak self] granted, _ in
                Task { @MainActor in
                    guard let self else { return }
                    if granted { self.refresh() }
                    else { self.message = "Allow Calendar access in System Settings." }
                }
            }
        default:
            message = "Allow Calendar access in System Settings."
        }
    }

    func deactivate() {
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        store = nil
        next = nil
    }

    private func refresh() {
        guard let store else { return }
        store.refreshSourcesIfNecessary()
        let now = Date()
        guard let end = Calendar.autoupdatingCurrent.date(byAdding: .year, value: 1, to: now) else { return }
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        guard let event = store.events(matching: predicate)
            .filter({ $0.endDate > now })
            .min(by: { $0.startDate < $1.startDate }) else {
            next = nil
            message = "No upcoming events"
            return
        }
        next = CalendarEntry(id: event.eventIdentifier ?? UUID().uuidString,
                             title: event.title ?? "Untitled", start: event.startDate,
                             end: event.endDate, calendarName: event.calendar.title,
                             allDay: event.isAllDay)
    }
}

private struct MendDesktopNextEvent: View {
    @ObservedObject var store: MendDesktopEventStore

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("NEXT EVENT")
                .font(.system(size: 10, weight: .semibold)).tracking(1.4)
                .foregroundStyle(.white.opacity(0.75))
            if let event = store.next {
                Text(event.title)
                    .font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text(event.allDay
                     ? event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                     : event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.8))
            } else {
                Text(store.message).font(.system(size: 13)).lineLimit(2)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
        .frame(width: 290, height: 84, alignment: .topLeading)
    }
}

private struct MendDesktopPlayer: View {
    @ObservedObject var store: SystemMediaStore

    private var track: MediaSnapshot? {
        if case .ready(let snapshot) = store.status { return snapshot }
        return nil
    }

    var body: some View {
        if let track {
            HStack(alignment: .top, spacing: 14) {
                artwork(track).frame(width: 110, height: 110)
                VStack(alignment: .leading, spacing: 7) {
                    Text(track.title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    Text(track.artist.isEmpty ? track.sourceName : track.artist)
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
                    progress(track)
                    HStack(spacing: 18) {
                        if let command = track.controls.backward {
                            control(command, symbol: command == 18 ? "gobackward.15" : "backward.end.fill")
                        }
                        if let command = track.controls.playPause {
                            control(command, symbol: track.playing ? "pause.fill" : "play.fill")
                        }
                        if let command = track.controls.forward {
                            control(command, symbol: command == 17 ? "goforward.15" : "forward.end.fill")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
            .padding(.top, 8)
            .frame(width: 420, height: 154, alignment: .topLeading)
        }
    }

    @ViewBuilder private func artwork(_ track: MediaSnapshot) -> some View {
        if let image = track.artwork {
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: 110, height: 110).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
        } else {
            Image(systemName: "music.note")
                .font(.system(size: 36, weight: .light))
                .frame(width: 110, height: 110)
        }
    }

    @ViewBuilder private func progress(_ track: MediaSnapshot) -> some View {
        if let duration = track.duration, duration > 0, let elapsed = track.elapsed {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.35))
                    Capsule().fill(.white)
                        .frame(width: geometry.size.width * min(max(elapsed / duration, 0), 1))
                }
            }
            .frame(height: 4)
        }
    }

    private func control(_ id: Int, symbol: String) -> some View {
        Button { store.send(id) } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.busyCommand != nil)
    }
}
