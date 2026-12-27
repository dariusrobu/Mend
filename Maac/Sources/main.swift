import AppKit
import ApplicationServices
import SwiftUI
import Combine

@MainActor
private final class MendApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let mouse = MouseController()
    private let windowSnap = WindowSnapController()
    private let workspaceStore = WindowSnapWorkspaceStore()
    private var workspaceQuickSaveWindow: NSWindow?
    private let menuBar = MenuBarController()
    private let launcher = LauncherController()
    private let classicLaunchpad = ClassicLaunchpadController()
    private let dockWindows = DockWindowsController()
    private let extendedDock = ExtendedDockController()
    private let oneThing = OneThingFeature()
    private let systemMonitor = SystemMonitor()
    private let keepAwake = KeepAwakeController()
    private let hairlineShelf = ShelfStore.shared
    private let hairlineCalendar = CalendarStore()
    private let hairlineMedia = SystemMediaStore()
    private let hairlineWeather = WeatherStore()
    private let hairlineSettings = HairlineSettings()
    private lazy var desktop = MendDesktopController(systemMonitor: systemMonitor, media: hairlineMedia)
    private var hairlineOverlay: OverlayCoordinator!
    private var hairlineSettingsWindow: NSWindow?
    private var mouseSettingsWindow: NSWindow?
    private var snappingSettingsWindow: NSWindow?
    private var desktopSettingsWindow: NSWindow?
    private var unifiedDockSettingsWindow: NSWindow?
    private var screenRefreshTask: Task<Void, Never>?
    private var settingsHubWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private let hub = MendSettingsHubModel()
    private let dockVisibility = MendDockVisibility()
    private var screenObserver: NSObjectProtocol?
    private var uninstallObserver: NSObjectProtocol?
    private var moduleObservers = Set<AnyCancellable>()
    private var moduleSwitches: [MendFeature: NSMenuItem] = [:]
    private var quickActionItems: [(MendFeature, NSMenuItem)] = []
    private var topMenu: NSMenu?
    private weak var monitorDetailsMenu: NSMenu?
    private weak var monitorDetailsItem: NSMenuItem?
    private weak var focusQuickMenu: NSMenu?
    private weak var focusQuickItem: NSMenuItem?
    private var audioDetailsPrewarmed = false
    private var audioStatusItem: NSStatusItem?
    private var audioStatusMenu: NSMenu?
    private var audioStatusMenuItem: NSMenuItem?
    private weak var audioStatusOutputItem: NSMenuItem?
    private weak var audioQuickOutputItem: NSMenuItem?
    private var audioStatusPrewarmed = false
    private weak var audioQuickMenu: NSMenu?
    private weak var audioQuickItem: NSMenuItem?
    private weak var brightnessQuickMenu: NSMenu?
    private weak var brightnessQuickItem: NSMenuItem?
    private let moduleDefaults = UserDefaults.standard
    private func savedEnabled(_ feature: MendFeature, fallback: Bool = true) -> Bool {
        moduleDefaults.object(forKey: "mend.modules." + feature.rawValue) as? Bool ?? fallback
    }
    private func recordEnabled(_ feature: MendFeature, _ enabled: Bool) {
        moduleDefaults.set(enabled, forKey: "mend.modules." + feature.rawValue)
    }
    private func featureEnabled(_ feature: MendFeature) -> Bool {
        switch feature {
        case .mouse: return mouse.isEnabled
        case .radiaal: return launcher.isEnabled
        case .snapping: return windowSnap.isEnabled
        case .dock: return dockWindows.isEnabled
        case .extendedDock: return extendedDock.isEnabled
        case .desktop: return desktop.isWidgetsEnabled
        case .edge: return desktop.isEdgeEnabled
        case .audioMixer: return MendAudioMixer.shared.enabled
        case .brightness: return MendDisplayBrightness.shared.enabled
        case .uninstaller: return moduleDefaults.bool(forKey: MendUninstallerController.preferenceKey)
        default: return savedEnabled(feature)
        }
    }
    private func setFeatureEnabled(_ feature: MendFeature, _ value: Bool) {
        guard featureEnabled(feature) != value else { return }
        switch feature {
        case .mouse:
            mouse.setPickerPaused(globalInputPaused); mouse.setEnabled(value)
        case .radiaal:
            launcher.setPickerPaused(globalInputPaused); launcher.setEnabled(value)
            if value { MendApplicationIndex.shared.start(owner: "radiaal") } else { MendApplicationIndex.shared.stop(owner: "radiaal") }
        case .snapping:
            windowSnap.setEnabled(value)
            if value { workspaceStore.startDisplayObservation() } else { workspaceStore.stopDisplayObservation() }
        case .dock:
            if dockWindows.isEnabled != value { dockWindows.toggle() }
        case .extendedDock:
            var options = extendedDock.settingsConfiguration; options.enabled = value; extendedDock.applySettings(options)
        case .hairline:
            recordEnabled(feature, value); hairlineOverlay.setEnabled(value)
        case .launchpad:
            recordEnabled(feature, value)
            if value { classicLaunchpad.start() } else { classicLaunchpad.stop() }
        case .menuBar:
            recordEnabled(feature, value)
            if value { menuBar.start() } else { menuBar.stop() }
        case .desktop:
            desktop.setWidgetsEnabled(value)
        case .edge:
            desktop.setEdgeEnabled(value)
        case .awake:
            recordEnabled(feature, value)
            if value { keepAwake.beginObserving() } else { keepAwake.shutdown() }
        case .focus:
            recordEnabled(feature, value); oneThing.setEnabled(value)
        case .monitor:
            recordEnabled(feature, value); systemMonitor.setPulseEnabled(value)
        case .audioMixer: MendAudioMixer.shared.setEnabled(value)
        case .brightness: MendDisplayBrightness.shared.setEnabled(value)
        case .uninstaller:
            moduleDefaults.set(value, forKey: MendUninstallerController.preferenceKey)
            if !value { MendUninstallerController.shared.disable() }
        }
        updateMenu()
    }
    private func refreshModuleStates() {
        updateAudioStatusItem()
        let states = Dictionary(uniqueKeysWithValues: MendFeature.allCases.map { ($0, featureEnabled($0)) })
        if hub.moduleStates != states { hub.moduleStates = states }
        for (feature, item) in moduleSwitches {
            let state: NSControl.StateValue = states[feature] == true ? .on : .off
            if item.state != state { item.state = state }
        }
        for (feature, item) in quickActionItems {
            let hidden = states[feature] != true
            if item.isHidden != hidden { item.isHidden = hidden }
        }
    }
    @objc private func toggleModule(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let feature = MendFeature(rawValue: id) else { return }
        setFeatureEnabled(feature, !featureEnabled(feature))
    }
    private var permissionAppObserver: NSObjectProtocol?
    private var inputPausePolicy = MendInputPausePolicy()
    private var globalInputPaused = false
    private var statusItem: NSStatusItem!
    private var quickVisibilityItem: NSStatusItem!
    private var mouseStatus: NSMenuItem!
    private var mouseDiagnostic: NSMenuItem!
    private var reverseItem: NSMenuItem!
    private var visibilityItem: NSMenuItem!
    private var dockWindowsItem: NSMenuItem!
    private var monitorItem: NSMenuItem!
    private var monitorStatusItem: NSStatusItem!
    private var keepAwakeItem: NSMenuItem!
    private var stopAwakeItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Diagnostics.log("START version=\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "unknown") build=\(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "unknown") bundle=\(Bundle.main.bundleIdentifier ?? "nil") path=\(Bundle.main.bundleURL.path) macOS=\(ProcessInfo.processInfo.operatingSystemVersionString) accessibility=\(AXIsProcessTrusted()) screens=\(NSScreen.screens.count)")
        if !NSApp.setActivationPolicy(dockVisibility.preferred ? .regular : .accessory) {
            _ = NSApp.setActivationPolicy(.regular)
        }
        if NSApp.activationPolicy() == .regular { configureDockIcon() }
        hairlineOverlay = OverlayCoordinator(shelf: hairlineShelf, calendar: hairlineCalendar,
                                             media: hairlineMedia, weather: hairlineWeather,
                                             settings: hairlineSettings, monitor: systemMonitor, initiallyEnabled: featureEnabled(.hairline))
        hairlineOverlay.showSettings = { [weak self] in self?.openHairlineSettings() }
        hairlineOverlay.setEnabled(featureEnabled(.hairline))
        uninstallObserver = NotificationCenter.default.addObserver(forName: Notification.Name("mend.uninstaller.reviewApplication"), object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, self.featureEnabled(.uninstaller), let url = note.object as? URL else { return }
                MendUninstallerController.shared.open(appURL: url)
            }
        }
        RadialSharedLibrary.applicationProvider = { completion in
            MendApplicationIndex.shared.requestApps { apps, _ in
                completion(apps.map { RadialSlot(title: $0.name, kind: .app, symbol: "app.fill", target: $0.url.path, bundleID: $0.id.hasPrefix("app:") ? String($0.id.dropFirst(4)) : nil) })
            }
        }
        RadialSharedLibrary.iconProvider = { path, completion in
            MendApplicationIndex.shared.icon(forPath: path, completion: completion)
        }
        launcher.onEnabledChange = { [weak self] enabled in
            if enabled { MendApplicationIndex.shared.start(owner: "radiaal") } else { MendApplicationIndex.shared.stop(owner: "radiaal") }
            self?.refreshModuleStates()
        }
        launcher.onSystemAction = { [weak self] action in self?.performSystemAction(action) }
        MendAudioMixer.shared.restoreEnabled()
        MendDisplayBrightness.shared.restoreEnabled()
        MendAudioMixer.shared.$enabled.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.refreshModuleStates() }
        }.store(in: &moduleObservers)
        MendAudioMixer.shared.$showMenuBarIcon.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.updateAudioStatusItem() }
        }.store(in: &moduleObservers)
        MendDisplayBrightness.shared.$enabled.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.refreshModuleStates() }
        }.store(in: &moduleObservers)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleScreenRefresh() }
        }
        MendNativePicker.onPauseChanged = { [weak self] paused in
            guard let self else { return }
            self.inputPausePolicy.nativePickerActive = paused
            self.updateInputPause()
        }
        let workspace = NSWorkspace.shared
        inputPausePolicy.frontmostBundle = workspace.frontmostApplication?.bundleIdentifier
        permissionAppObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.inputPausePolicy.frontmostBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                self.updateInputPause()
            }
        }
        HairlineLog.record("embedded.launched bundle=\(Bundle.main.bundleIdentifier ?? "nil")")
        configureSettingsHub()
        makeMenu()
        updateInputPause()
        desktop.start()
        systemMonitor.onUpdate = { [weak self] in self?.updateMonitorMenu() }
        keepAwake.onChange = { [weak self] in self?.updateMenu() }
        if featureEnabled(.awake) { keepAwake.beginObserving() }
        systemMonitor.setPulseEnabled(featureEnabled(.monitor))
        systemMonitor.start()
        oneThing.setEnabled(featureEnabled(.focus))
        oneThing.onChange = { [weak self] in self?.updateMenu() }
        mouse.onStateChange = { [weak self] in self?.updateMenu() }
        // BackForth dispatches these callbacks in order on the main queue,
        // never from the input tap itself.
        mouse.nativeRadiaalButtonProvider = { [weak self] in self?.launcher.configuredMouseTrigger }
        mouse.onMendAction = { [weak self] action, phase in
            guard let self else { return }
            switch action {
            case .radiaal:
                switch phase {
                case .trigger: self.launcher.openRadial()
                case .pressed: self.launcher.pressBackForthGesture()
                case .released: self.launcher.releaseBackForthGesture()
                case .cancelled: self.launcher.cancelBackForthGesture()
                }
            case .hairline:
                if self.featureEnabled(.hairline), phase == .trigger || phase == .pressed { self.hairlineOverlay.openFromMenu() }
            case .launchpad:
                if self.featureEnabled(.launchpad), phase == .trigger || phase == .pressed { self.classicLaunchpad.toggle() }
            default: break
            }
        }
        menuBar.onStateChange = { [weak self] in self?.updateMenu() }
        windowSnap.onSaveWorkspace = { [weak self] in self?.openQuickWorkspaceSave() }
        launcher.onWindowSnapAction = { [weak self] action in self?.windowSnap.performAction(action) }
        launcher.onWindowSnapCatalog = { [weak self] in
            guard let self else { return [] }
            return self.windowSnap.settings.layouts.filter { !$0.isPreset }.flatMap { layout in
                layout.zones.map { RadialWindowAction(id: "zone:" + $0.id, title: layout.name + " · " + $0.name, symbol: "rectangle.split.2x1") }
            }
        }
        if featureEnabled(.menuBar) { menuBar.start() }
        if featureEnabled(.radiaal) { MendApplicationIndex.shared.start(owner: "radiaal"); launcher.start() }
        if featureEnabled(.launchpad) { classicLaunchpad.start() }
        dockWindows.mediaStore = hairlineMedia
        if featureEnabled(.dock) { dockWindows.start() }
        if featureEnabled(.extendedDock) { extendedDock.start() }
        if featureEnabled(.mouse) { mouse.start() }
        if featureEnabled(.snapping) { windowSnap.start(); workspaceStore.startDisplayObservation() }
        updateMenu()
        if MendOnboardingState.shouldPresent(completedVersion: moduleDefaults.integer(forKey: MendOnboardingState.versionKey)) {
            DispatchQueue.main.async { [weak self] in self?.openOnboarding() }
        }
    }

    private func updateInputPause() {
        let paused = inputPausePolicy.shouldPause
        guard paused != globalInputPaused else { return }
        globalInputPaused = paused
        if featureEnabled(.mouse) { mouse.setPickerPaused(paused) }
        if featureEnabled(.snapping) { windowSnap.setPickerPaused(paused) }
        if featureEnabled(.radiaal) { launcher.setPickerPaused(paused) }
        if featureEnabled(.dock) { dockWindows.setPickerPaused(paused) }
        if featureEnabled(.extendedDock) { extendedDock.setPickerPaused(paused) }
        if featureEnabled(.menuBar) { menuBar.setPickerPaused(paused) }
        if !paused { updateMenu() }
        Diagnostics.log("INPUT_PAUSE monitorsPaused=\(paused)")
    }

    private func scheduleScreenRefresh() {
        screenRefreshTask?.cancel()
        screenRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, let self else { return }
            self.hairlineOverlay.screenChanged()
            self.desktop.reposition()
        }
    }

    private func setDockIconVisible(_ visible: Bool) {
        let settingsWasVisible = settingsHubWindow?.isVisible == true
        let success = dockVisibility.set(visible) { show in
            NSApp.setActivationPolicy(show ? .regular : .accessory)
        }
        // Mend remains reachable from its independent status item in either mode.
        hub.dockIconVisible = NSApp.activationPolicy() == .regular
        hub.dockIconError = success ? nil : "macOS could not change Dock visibility. Try again."
        updateDockIconNotice()
        if success && visible { configureDockIcon() }
        if success && !visible { NSApp.dockTile.contentView = nil }
        if success && settingsWasVisible {
            settingsHubWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func updateDockIconNotice() {
        let notice = hub.dockIconVisible ? nil : MendDockVisibility.residualDockMessage(bundleID: Bundle.main.bundleIdentifier, bundleURL: Bundle.main.bundleURL)
        if hub.dockIconNotice != notice { hub.dockIconNotice = notice }
    }

    private func configureDockIcon() {
        guard let iconURL = Bundle.main.url(forResource: "MendDockIcon", withExtension: "png"),
              let icon = NSImage(contentsOf: iconURL) else { return }
        let tile = NSApp.dockTile
        let imageView = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
        imageView.image = icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.autoresizingMask = [.width, .height]
        tile.contentView = imageView
        tile.display()
    }

    private func makeMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let iconURL = Bundle.main.url(forResource: "MendMenuBarTemplate", withExtension: "png"),
           let icon = NSImage(contentsOf: iconURL) {
            icon.size = NSSize(width: 19, height: 19)
            icon.isTemplate = true
            statusItem.button?.image = icon
            statusItem.button?.imagePosition = .imageLeft
        }
        statusItem.button?.toolTip = "Mend"
        monitorStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        monitorStatusItem.isVisible = false
        monitorStatusItem.button?.target = self
        monitorStatusItem.button?.action = #selector(openSystemMonitorSettings)
        monitorStatusItem.button?.toolTip = "Mend · System Monitor"
        quickVisibilityItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        quickVisibilityItem.button?.target = self
        quickVisibilityItem.button?.action = #selector(quickToggleMenuBar)
        quickVisibilityItem.isVisible = false
        menuBar.attachQuickButton(quickVisibilityItem.button)
        let menu = NSMenu()
        menu.delegate = self
        topMenu = menu
        add("Settings…", #selector(openSettingsHub), to: menu, target: self, key: ",")
        add("Get Started…", #selector(openOnboarding), to: menu, target: self)
        menu.addItem(.separator())
        let quick = NSMenuItem(title: "QUICK ACTIONS", action: nil, keyEquivalent: "")
        quick.isEnabled = false; menu.addItem(quick)
        func action(_ feature: MendFeature, _ title: String, _ selector: Selector, target: AnyObject? = nil, in submenu: NSMenu? = nil) -> NSMenuItem {
            let item = add(title, selector, to: submenu ?? menu, target: target ?? self)
            quickActionItems.append((feature, item)); return item
        }
        _ = action(.hairline, "Open Hairline", #selector(openHairline))
        _ = action(.edge, "Open Edge", #selector(toggleEdge))
        _ = action(.radiaal, "Open Radiaal", #selector(LauncherController.openRadial), target: launcher)
        _ = action(.launchpad, "Open LaunchGrid", #selector(ClassicLaunchpadController.open), target: classicLaunchpad)
        visibilityItem = action(.menuBar, "Reveal menu icons", #selector(MenuBarController.toggleReveal), target: menuBar)
        _ = action(.menuBar, "Open secondary bar", #selector(MenuBarController.showOverflow), target: menuBar)
        _ = action(.snapping, "Undo Last Snap", #selector(undoWindowSnap))
        _ = action(.snapping, "Save current setup…", #selector(quickSaveSetup))
        reverseItem = action(.mouse, "Reverse mouse buttons", #selector(MouseController.toggleReverse), target: mouse)
        _ = action(.uninstaller, "Review app for uninstall…", #selector(openUninstaller))
        let audioItem = NSMenuItem(title: "Audio Mixer", action: nil, keyEquivalent: "")
        let audioMenu = NSMenu(); audioMenu.delegate = self
        let audioViewItem = NSMenuItem(title: "App volumes", action: nil, keyEquivalent: "")
        let audioOutputItem = makeAudioOutputMenuItem()
        audioMenu.addItem(audioOutputItem); audioQuickOutputItem = audioOutputItem
        audioMenu.addItem(audioViewItem); audioQuickMenu = audioMenu; audioQuickItem = audioViewItem
        audioItem.submenu = audioMenu; menu.addItem(audioItem); quickActionItems.append((.audioMixer, audioItem))
        let brightnessItem = NSMenuItem(title: "Display Brightness", action: nil, keyEquivalent: "")
        let brightnessMenu = NSMenu(); brightnessMenu.delegate = self
        let brightnessViewItem = NSMenuItem(title: "Brightness", action: nil, keyEquivalent: "")
        brightnessMenu.addItem(brightnessViewItem); brightnessQuickMenu = brightnessMenu; brightnessQuickItem = brightnessViewItem
        brightnessItem.submenu = brightnessMenu; menu.addItem(brightnessItem); quickActionItems.append((.brightness, brightnessItem))
        keepAwakeItem = NSMenuItem(title: "Awake: Off", action: nil, keyEquivalent: "")
        let awakeMenu = NSMenu()
        add("For 30 minutes", #selector(keepAwake30), to: awakeMenu, target: self)
        add("For 1 hour", #selector(keepAwake60), to: awakeMenu, target: self)
        add("For 2 hours", #selector(keepAwake120), to: awakeMenu, target: self)
        add("Until stopped", #selector(keepAwakeIndefinitely), to: awakeMenu, target: self)
        awakeMenu.addItem(.separator())
        stopAwakeItem = add("Stop keeping awake", #selector(stopKeepingAwake), to: awakeMenu, target: self)
        keepAwakeItem.submenu = awakeMenu; menu.addItem(keepAwakeItem)
        quickActionItems.append((.awake, keepAwakeItem))
        let focusItem = NSMenuItem(title: "OneFocus", action: nil, keyEquivalent: "")
        let focusMenu = NSMenu(); focusMenu.delegate = self
        let editorItem = NSMenuItem(title: "Edit priority", action: nil, keyEquivalent: "")
        focusQuickMenu = focusMenu; focusQuickItem = editorItem
        focusMenu.addItem(editorItem)
        add("Edit priority…", #selector(OneThingFeature.showQuickEditor), to: focusMenu, target: oneThing)
        add("Clear priority", #selector(OneThingFeature.clear), to: focusMenu, target: oneThing)
        focusItem.submenu = focusMenu; menu.addItem(focusItem); quickActionItems.append((.focus, focusItem))
        monitorItem = NSMenuItem(title: "Pulse", action: nil, keyEquivalent: "")
        let detailsMenu = NSMenu(); detailsMenu.delegate = self
        let detailsItem = NSMenuItem(title: "Loading metrics…", action: nil, keyEquivalent: "")
        detailsMenu.addItem(detailsItem); monitorDetailsItem = detailsItem; monitorDetailsMenu = detailsMenu
        monitorItem.submenu = detailsMenu; menu.addItem(monitorItem); quickActionItems.append((.monitor, monitorItem))
        menu.addItem(.separator())
        let modules = addSubmenu("Enable / disable features", to: menu)
        for feature in MendFeature.allCases {
            let label = feature == .dock ? "Dock previews" : feature.title
            let item = add(label, #selector(toggleModule(_:)), to: modules, target: self)
            item.representedObject = feature.rawValue
            moduleSwitches[feature] = item
        }
        dockWindowsItem = moduleSwitches[.dock]
        let diagnosticsMenu = addSubmenu("Diagnostics & Permissions", to: menu)
        mouseStatus = NSMenuItem(title: "Mouse", action: nil, keyEquivalent: ""); mouseStatus.isEnabled = false
        diagnosticsMenu.addItem(mouseStatus)
        mouseDiagnostic = NSMenuItem(title: "", action: nil, keyEquivalent: ""); mouseDiagnostic.isEnabled = false
        diagnosticsMenu.addItem(mouseDiagnostic)
        add("Open Accessibility Settings…", #selector(MouseController.openAccessibilitySettings), to: diagnosticsMenu, target: mouse)
        add("Enable window thumbnails…", #selector(DockWindowsController.requestCaptureAccess), to: diagnosticsMenu, target: dockWindows)
        add("Open Diagnostics Log…", #selector(openDiagnosticsLog), to: diagnosticsMenu, target: self)
        menu.addItem(.separator())
        add("Quit Mend", #selector(quit), to: menu, target: self, key: "q")
        statusItem.menu = menu
    }

    private func addSubmenu(_ title: String, to menu: NSMenu) -> NSMenu {
        let submenu = NSMenu(title: title)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
        return submenu
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu, target: AnyObject, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        menu.addItem(item)
        return item
    }

    private func updateMenu() {
        guard mouseStatus != nil else { return }
        refreshModuleStates()
        updateMonitorMenu()
        if settingsHubWindow?.isVisible == true { updateSettingsHub(refreshStates: false) }
        func setTitle(_ item: NSMenuItem, _ value: String) {
            if item.title != value { item.title = value }
        }
        func setEnabled(_ item: NSMenuItem, _ enabled: Bool) {
            if item.isEnabled != enabled { item.isEnabled = enabled }
        }
        func setState(_ item: NSMenuItem, _ enabled: Bool) {
            let value: NSControl.StateValue = enabled ? .on : .off
            if item.state != value { item.state = value }
        }
        setTitle(keepAwakeItem, "Keep Mac Awake: \(keepAwake.status)")
        setEnabled(stopAwakeItem, keepAwake.isActive)
        setTitle(mouseStatus, mouse.isRunning ? "Mouse: active" : "Mouse: access needed")
        setTitle(mouseDiagnostic, mouse.diagnostic)
        setState(reverseItem, mouse.isReversed)
        setState(dockWindowsItem, dockWindows.isEnabled)
        setTitle(visibilityItem, menuBar.isHidden ? "Reveal selected menu bar apps" : "Hide selected menu bar apps")
        setEnabled(visibilityItem, menuBar.canToggle)
        let visibility = featureEnabled(.menuBar) && menuBar.canToggle
        if quickVisibilityItem.isVisible != visibility { quickVisibilityItem.isVisible = visibility }
        let quickTitle = menuBar.quickTitle
        let quickSymbol = menuBar.isHidden ? "eye" : "eye.slash"
        if quickVisibilityItem.button?.toolTip != quickTitle {
            let quickImage = NSImage(systemSymbolName: quickSymbol, accessibilityDescription: quickTitle)
            quickImage?.isTemplate = true
            quickVisibilityItem.button?.image = quickImage
            quickVisibilityItem.button?.toolTip = quickTitle
        }
        if let button = statusItem.button {
            let priority = featureEnabled(.focus) ? oneThing.menuBarTitle : ""
            let prefix = button.image == nil ? "M" : ""
            let title = priority.isEmpty ? prefix : prefix + "  ·  " + priority
            var attributes: [NSAttributedString.Key: Any] = [:]
            // Native defaults remain untouched unless an appearance is selected.
            if !priority.isEmpty && oneThing.style != .standard {
                attributes[.font] = oneThing.style.nativeFont
            }
            if !priority.isEmpty && oneThing.tint == .accent {
                attributes[.foregroundColor] = oneThing.accentColor
            }
            let desired = NSAttributedString(string: title, attributes: attributes)
            if !button.attributedTitle.isEqual(to: desired) { button.attributedTitle = desired }
            let tooltip = featureEnabled(.focus) ? oneThing.menuBarTooltip : "Mend"
            if button.toolTip != tooltip { button.toolTip = tooltip }
        }
    }

    private func updateAudioStatusItem() {
        let mixer = MendAudioMixer.shared
        if mixer.enabled && mixer.showMenuBarIcon {
            guard audioStatusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let icon = NSImage(systemSymbolName: "speaker.wave.2", accessibilityDescription: "Audio Mixer")
            icon?.isTemplate = true
            item.button?.image = icon
            item.button?.toolTip = "Mend · Audio Mixer"
            let menu = NSMenu(); menu.delegate = self
            let row = NSMenuItem(title: "Audio Mixer", action: nil, keyEquivalent: "")
            let outputItem = makeAudioOutputMenuItem()
            menu.addItem(outputItem); audioStatusOutputItem = outputItem
            menu.addItem(row)
            menu.addItem(.separator())
            let settings = NSMenuItem(title: "Audio Mixer Settings…", action: #selector(openAudioSettings), keyEquivalent: "")
            settings.target = self; menu.addItem(settings)
            audioStatusMenu = menu; audioStatusMenuItem = row
            item.menu = menu; audioStatusItem = item
        } else if let item = audioStatusItem {
            audioStatusMenuItem?.view = nil
            if audioStatusPrewarmed { audioStatusPrewarmed = false; mixer.hideDetails() }
            item.menu = nil
            NSStatusBar.system.removeStatusItem(item)
            audioStatusItem = nil; audioStatusMenu = nil; audioStatusMenuItem = nil; audioStatusOutputItem = nil
        }
    }

    // A native NSMenu submenu owns its own tracking loop. SwiftUI Picker
    // inside NSMenuItem.view cannot reliably open its nested menu on macOS.
    private func makeAudioOutputMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Output Device", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Output Device")
        submenu.delegate = self
        item.submenu = submenu
        refreshAudioOutputMenuItem(item)
        return item
    }
    private func refreshAudioOutputMenuItem(_ item: NSMenuItem) {
        let mixer = MendAudioMixer.shared
        let currentName = mixer.devices.first(where: { $0.id == mixer.currentOutput })?.name
        let name = currentName.map { $0.count > 40 ? String($0.prefix(39)) + "…" : $0 }
        item.title = name.map { "Output: " + $0 } ?? "Output Device"
        item.toolTip = currentName
        guard let submenu = item.submenu else { return }
        submenu.removeAllItems()
        if !mixer.enabled || mixer.devices.isEmpty {
            let unavailable = NSMenuItem(title: "No output devices available", action: nil, keyEquivalent: "")
            unavailable.isEnabled = false
            submenu.addItem(unavailable)
            return
        }
        for device in mixer.devices {
            let choice = NSMenuItem(title: device.name, action: #selector(selectAudioOutputFromMenu(_:)), keyEquivalent: "")
            choice.target = self
            choice.representedObject = NSNumber(value: device.id)
            choice.state = device.id == mixer.currentOutput ? .on : .off
            submenu.addItem(choice)
        }
    }
    @objc private func selectAudioOutputFromMenu(_ sender: NSMenuItem) {
        let mixer = MendAudioMixer.shared
        guard mixer.enabled, let id = (sender.representedObject as? NSNumber)?.uint32Value,
              mixer.devices.contains(where: { $0.id == id }), id != mixer.currentOutput else { return }
        mixer.selectOutput(id)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        // Refresh on opening the device submenu, including devices added while
        // the parent menu was already tracking. No timer or extra subscription.
        if let item = audioQuickOutputItem, menu === item.submenu { refreshAudioOutputMenuItem(item) }
        if let item = audioStatusOutputItem, menu === item.submenu { refreshAudioOutputMenuItem(item) }
    }

    private func makeAudioQuickView() -> NSView {
        let view = NSHostingView(rootView: MendAudioMixerQuickView())
        view.frame = NSRect(x: 0, y: 0, width: 310, height: 110)
        view.layoutSubtreeIfNeeded()
        let measured = view.fittingSize.height
        view.frame.size.height = measured.isFinite ? min(345, max(90, ceil(measured))) : 110
        return view
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === topMenu {
            updateMenu()
            if featureEnabled(.audioMixer), !audioDetailsPrewarmed {
                audioDetailsPrewarmed = true
                MendAudioMixer.shared.showDetails()
            }
        }
        if menu === focusQuickMenu, featureEnabled(.focus) { focusQuickItem?.view = oneThing.makeQuickMenuEditor() }
        if menu === audioQuickMenu, featureEnabled(.audioMixer) {
            if let item = audioQuickOutputItem { refreshAudioOutputMenuItem(item) }
            audioQuickItem?.view = makeAudioQuickView()
        }
        if menu === audioStatusMenu, featureEnabled(.audioMixer) {
            if !audioStatusPrewarmed {
                audioStatusPrewarmed = true
                MendAudioMixer.shared.showDetails()
            }
            if let item = audioStatusOutputItem { refreshAudioOutputMenuItem(item) }
            audioStatusMenuItem?.view = makeAudioQuickView()
        }
        if menu === brightnessQuickMenu, featureEnabled(.brightness) {
            let view = NSHostingView(rootView: MendDisplayBrightnessQuickView())
            view.frame = NSRect(x: 0, y: 0, width: 310, height: 245)
            brightnessQuickItem?.view = view
        }
        if menu === monitorDetailsMenu, featureEnabled(.monitor) {
            systemMonitor.setDetailsVisible(true)
            let detailsView = NSHostingView(rootView: SystemMonitorDetailsView(monitor: systemMonitor))
            detailsView.frame = NSRect(x: 0, y: 0, width: 380, height: 480)
            monitorDetailsItem?.view = detailsView
        }
    }
    func menuDidClose(_ menu: NSMenu) {
        if menu === topMenu, audioDetailsPrewarmed {
            audioDetailsPrewarmed = false
            MendAudioMixer.shared.hideDetails()
        }
        if menu === focusQuickMenu { focusQuickItem?.view = nil }
        if menu === audioQuickMenu { audioQuickItem?.view = nil }
        if menu === audioStatusMenu {
            audioStatusMenuItem?.view = nil
            if audioStatusPrewarmed {
                audioStatusPrewarmed = false
                MendAudioMixer.shared.hideDetails()
            }
        }
        if menu === brightnessQuickMenu { brightnessQuickItem?.view = nil }
        if menu === monitorDetailsMenu {
            systemMonitor.setDetailsVisible(false)
            monitorDetailsItem?.view = nil
        }
    }

    private func updateMonitorMenu() {
        guard monitorItem != nil else { return }
        func metric(_ value: Double?) -> String {
            value.map { String(format: "%3.0f%%", $0) } ?? "   —"
        }
        let snapshot = systemMonitor.snapshot
        let title = "CPU \(metric(snapshot.cpu))   RAM \(metric(snapshot.memory))   GPU \(metric(snapshot.gpu))"
        if monitorItem.attributedTitle?.string != title {
            monitorItem.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)])
        }
        if let item = monitorStatusItem {
            let visible = featureEnabled(.monitor) && systemMonitor.preferences.statusVisible
            if item.isVisible != visible { item.isVisible = visible }
            if visible {
                let presentation = systemMonitor.statusPresentation()
                if let button = item.button {
                    if let image = presentation.image {
                        if button.title != "" { button.title = "" }
                        if button.image !== image { button.image = image }
                        if button.imagePosition != .imageOnly { button.imagePosition = .imageOnly }
                    } else {
                        if button.image != nil { button.image = nil }
                        if button.imagePosition != .noImage { button.imagePosition = .noImage }
                        if button.title != presentation.title { button.title = presentation.title }
                    }
                }
                item.button?.setAccessibilityLabel(presentation.title)
                let tooltip = systemMonitor.alertMessage ?? "\(presentation.title) · Click for details"
                if item.button?.toolTip != tooltip { item.button?.toolTip = tooltip }
            } else if let button = item.button, button.image != nil {
                button.image = nil
            }
        }
    }

    @objc private func quickToggleMenuBar() {
        Diagnostics.log("MENUBAR quick status item clicked hidden=\(menuBar.isHidden)")
        menuBar.quickAction()
    }

    @objc private func toggleDockWindows() {
        dockWindows.toggle()
        updateMenu()
    }

    @objc private func openSystemMonitorSettings() { hub.selectedFeature = .monitor; openSettingsHub() }

    @objc private func openOneFocusSettings() { hub.selectedFeature = .focus; openSettingsHub() }

    @objc private func openAwakeSettings() { hub.selectedFeature = .awake; openSettingsHub() }
    @objc private func keepAwake30() { keepAwake.start(minutes: 30) }
    @objc private func keepAwake60() { keepAwake.start(minutes: 60) }
    @objc private func keepAwake120() { keepAwake.start(minutes: 120) }
    @objc private func keepAwakeIndefinitely() { keepAwake.start(minutes: nil) }
    @objc private func stopKeepingAwake() { keepAwake.stop() }

    @objc private func openDiagnosticsLog() {
        Diagnostics.log("USER opened diagnostics log")
        if !NSWorkspace.shared.open(Diagnostics.url) {
            let alert = NSAlert()
            alert.messageText = "Could not open diagnostics log"
            alert.informativeText = Diagnostics.url.path
            alert.runModal()
        }
    }

    private func configureSettingsHub() {
        hub.setModuleEnabled = { [weak self] feature, value in self?.setFeatureEnabled(feature, value) }
        hub.showOnboarding = { [weak self] in self?.openOnboarding() }
        hub.$selectedFeature.removeDuplicates().sink { [weak self] feature in
            Task { @MainActor in
                guard let self else { return }
                self.systemMonitor.setDetailsVisible(self.settingsHubWindow?.isVisible == true && feature == .monitor && self.featureEnabled(.monitor), consumer: "settings")
            }
        }.store(in: &moduleObservers)
        hub.awakeController = keepAwake
        hub.focusController = oneThing
        hub.monitorController = systemMonitor
        hub.dockIconVisible = NSApp.activationPolicy() == .regular
        updateDockIconNotice()
        hub.setDockIconVisible = { [weak self] value in self?.setDockIconVisible(value) }
        hub.open = { [weak self] feature in
            guard let self else { return }
            switch feature {
            case .hairline: self.openHairlineSettings()
            case .radiaal: self.launcher.openSettings()
            case .dock, .extendedDock: self.openUnifiedDockSettings()
            case .mouse: self.openBackForthSettings()
            case .launchpad: self.classicLaunchpad.openSettings()
            case .menuBar: self.menuBar.showManager()
            case .desktop, .edge: self.openDesktopSettings()
            case .audioMixer: self.openAudioSettings()
            case .brightness: self.openBrightnessSettings()
            case .uninstaller: self.openUninstaller()
            case .focus: self.openOneFocusSettings()
            case .monitor: self.openSystemMonitorSettings()
            case .snapping: self.openWindowSnapSettings()
            case .awake: break
            }
        }
        hub.reverse = { [weak self] in self?.mouse.toggleReverse() }
        hub.toggleSnapping = { [weak self] in
            guard let self else { return }
            self.windowSnap.setEnabled(!self.windowSnap.isEnabled)
            self.updateSettingsHub()
        }
        hub.togglePreviews = { [weak self] in self?.toggleDockWindows() }
        hub.toggleMenu = { [weak self] in self?.menuBar.toggleReveal() }
        hub.awakeFor = { [weak self] minutes in self?.keepAwake.start(minutes: minutes) }
        hub.stopAwake = { [weak self] in self?.keepAwake.stop() }
        hub.clearPriority = { [weak self] in self?.oneThing.clear() }
    }

    private func updateSettingsHub(refreshStates: Bool = true) {
        if refreshStates { refreshModuleStates() }
        hub.update(.init(reversed: mouse.isReversed, mouseReady: mouse.isRunning,
                         snapping: windowSnap.isEnabled, previews: dockWindows.isEnabled,
                         menuHidden: menuBar.isHidden, menuCanHide: menuBar.canToggle,
                         awake: keepAwake.isActive, awakeStatus: keepAwake.status,
                         priority: oneThing.text))
    }

    private func onboardingOptions() -> [MendSetupToggle] {
        var result: [MendSetupToggle] = []
        for module in HairlineModule.available {
            result.append(.init(id: "hairline."+module.rawValue, feature: .hairline, title: module.title,
                read: { [weak self] in self?.hairlineSettings.layout.enabled.contains(module) ?? false },
                apply: { [weak self] value in
                    guard let self else { return }
                    var layout = self.hairlineSettings.layout
                    layout.set(module, enabled: value)
                    self.hairlineSettings.layout = layout
                }))
        }
        result += [
            .init(id: "hairline.hover", feature: .hairline, title: "Open on hover",
                  read: { [weak self] in self?.hairlineSettings.interaction.hover ?? false },
                  apply: { [weak self] value in self?.hairlineSettings.interaction.hover = value }),
            .init(id: "radiaal.outer", feature: .radiaal, title: "Outer ring",
                  read: { [weak self] in self?.launcher.onboardingSecondLayer ?? false },
                  apply: { [weak self] in self?.launcher.setOnboardingSecondLayer($0) }),
            .init(id: "radiaal.labels", feature: .radiaal, title: "Show labels",
                  read: { [weak self] in self?.launcher.onboardingLabels ?? false },
                  apply: { [weak self] in self?.launcher.setOnboardingLabels($0) }),
            .init(id: "dock.clickMinimize", feature: .dock, title: "Click to minimize",
                  read: { [weak self] in self?.dockWindows.onboardingPreviewOptions.clickActiveToMinimize ?? false },
                  apply: { [weak self] value in self?.dockWindows.updateOnboardingPreview { $0.clickActiveToMinimize = value } }),
            .init(id: "dock.media", feature: .dock, title: "Media controls",
                  read: { [weak self] in self?.dockWindows.onboardingPreviewOptions.showMediaControls ?? true },
                  apply: { [weak self] value in self?.dockWindows.updateOnboardingPreview { $0.showMediaControls = value } }),
            .init(id: "dock.thumbnails", feature: .dock, title: "Window thumbnails",
                  read: { [weak self] in self?.dockWindows.onboardingPreviewOptions.showThumbnails ?? false },
                  apply: { [weak self] value in self?.dockWindows.updateOnboardingPreview { $0.showThumbnails = value } }),
            .init(id: "extended.autoHide", feature: .extendedDock, title: "Auto-hide",
                  read: { [weak self] in self?.extendedDock.settingsConfiguration.autoHide ?? false },
                  apply: { [weak self] value in
                      guard let self else { return }; var p = self.extendedDock.settingsConfiguration
                      p.autoHide = value; self.extendedDock.applySettings(p)
                  }),
            .init(id: "extended.magnify", feature: .extendedDock, title: "Magnification",
                  read: { [weak self] in self?.extendedDock.settingsConfiguration.magnificationEnabled ?? true },
                  apply: { [weak self] value in
                      guard let self else { return }; var p = self.extendedDock.settingsConfiguration
                      p.magnificationEnabled = value; self.extendedDock.applySettings(p)
                  }),
            .init(id: "snap.assist", feature: .snapping, title: "Suggest next window",
                  read: { [weak self] in self?.windowSnap.settings.snapAssist ?? false },
                  apply: { [weak self] value in
                      guard let self else { return }; var p = self.windowSnap.settings
                      p.snapAssist = value; self.windowSnap.updateSettings(p)
                  }),
            .init(id: "snap.resize", feature: .snapping, title: "Resize together",
                  read: { [weak self] in self?.windowSnap.settings.synchronizedResize ?? false },
                  apply: { [weak self] value in
                      guard let self else { return }; var p = self.windowSnap.settings
                      p.synchronizedResize = value; self.windowSnap.updateSettings(p)
                  }),
            .init(id: "pulse.status", feature: .monitor, title: "Show in menu bar",
                  read: { [weak self] in self?.systemMonitor.preferences.statusVisible ?? false },
                  apply: { [weak self] value in self?.systemMonitor.updatePreferences { $0.statusVisible = value } }),
            .init(id: "pulse.graph", feature: .monitor, title: "Mini graph",
                  read: { [weak self] in self?.systemMonitor.preferences.display == .graph },
                  apply: { [weak self] value in self?.systemMonitor.updatePreferences { $0.display = value ? .graph : .text } }),
            .init(id: "audio.status", feature: .audioMixer, title: "Show in menu bar",
                  read: { MendAudioMixer.shared.showMenuBarIcon },
                  apply: { MendAudioMixer.shared.setMenuBarIcon($0) }),
            .init(id: "launchgrid.favorites", feature: .launchpad, title: "Show favorites",
                  read: { [weak self] in self?.classicLaunchpad.onboardingOptions.showFavorites ?? false },
                  apply: { [weak self] value in self?.classicLaunchpad.updateOnboardingOptions { $0.showFavorites = value } }),
            .init(id: "launchgrid.recents", feature: .launchpad, title: "Show recent apps",
                  read: { [weak self] in self?.classicLaunchpad.onboardingOptions.showRecents ?? false },
                  apply: { [weak self] value in self?.classicLaunchpad.updateOnboardingOptions { $0.showRecents = value } }),
            .init(id: "mouse.horizontal", feature: .mouse, title: "Horizontal scroll",
                  read: { [weak self] in self?.mouse.preferences.horizontalScroll ?? false },
                  apply: { [weak self] value in
                      guard let self else { return }; var p = self.mouse.preferences
                      p.horizontalScroll = value; self.mouse.updatePreferences(p)
                  }),
            .init(id: "mouse.spaces", feature: .mouse, title: "Space gestures",
                  read: { [weak self] in self?.mouse.preferences.spaceGestures ?? false },
                  apply: { [weak self] value in
                      guard let self else { return }; var p = self.mouse.preferences
                      p.spaceGestures = value; self.mouse.updatePreferences(p)
                  }),
            .init(id: "edge.labels", feature: .edge, title: "Show labels",
                  read: { [weak self] in self?.desktop.settings.lateral.options.showLabels ?? false },
                  apply: { [weak self] value in self?.desktop.settings.lateral.update { $0.showLabels = value } }),
            .init(id: "edge.fullscreen", feature: .edge, title: "Hide in fullscreen",
                  read: { [weak self] in self?.desktop.settings.lateral.options.hideFullscreen ?? true },
                  apply: { [weak self] value in self?.desktop.settings.lateral.update { $0.hideFullscreen = value } }),
            .init(id: "awake.power", feature: .awake, title: "Only on external power",
                  read: { [weak self] in self?.keepAwake.preferences.onlyOnPower ?? false },
                  apply: { [weak self] value in self?.keepAwake.updatePreferences { $0.onlyOnPower = value } }),
            .init(id: "awake.display", feature: .awake, title: "Keep display awake too",
                  read: { [weak self] in self?.keepAwake.preferences.mode == .display },
                  apply: { [weak self] value in self?.keepAwake.updatePreferences { $0.mode = value ? .display : .system } }),
            .init(id: "focus.visible", feature: .focus, title: "Show priority in menu bar",
                  read: { [weak self] in self?.oneThing.visible ?? true },
                  apply: { [weak self] value in self?.oneThing.setVisible(value) }),
            .init(id: "mend.dockIcon", feature: nil, title: "Show Mend in Dock",
                  read: { [weak self] in self?.hub.dockIconVisible ?? true },
                  apply: { [weak self] in self?.setDockIconVisible($0) })
        ]
        return result
    }

    @objc private func openOnboarding() {
        refreshModuleStates()
        if let window = onboardingWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 680),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Mend — Get Started"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 700, height: 590)
        window.contentView = NSHostingView(rootView: MendOnboardingView(model: hub, quickOptions: onboardingOptions(),
            openAccessibility: { [weak self] in self?.mouse.openAccessibilitySettings() },
            requestThumbnails: { [weak self] in self?.dockWindows.requestCaptureAccess() },
            finish: { [weak self] settings in
                guard let self else { return }
                self.onboardingWindow?.close()
                if settings { self.openSettingsHub() }
            }, configure: { [weak self] feature in
                guard let self else { return }
                self.hub.selectedFeature = feature == .extendedDock ? .dock : feature
                self.openSettingsHub()
            }))
        onboardingWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openSettingsHub() {
        updateDockIconNotice()
        if settingsHubWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 790, height: 650),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Mend — Settings"
            window.delegate = self
            window.minSize = NSSize(width: 720, height: 575)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: MendSettingsHubView(model: hub))
            window.center()
            settingsHubWindow = window
        }
        updateSettingsHub()
        settingsHubWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        systemMonitor.setDetailsVisible(hub.selectedFeature == .monitor && featureEnabled(.monitor), consumer: "settings")
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settingsHubWindow { systemMonitor.setDetailsVisible(false, consumer: "settings") }
        if window === onboardingWindow {
            moduleDefaults.set(MendOnboardingState.version, forKey: MendOnboardingState.versionKey)
        }
        // Settings persist automatically in their stores. Release hidden SwiftUI
        // hosts rather than retaining their graphs, images and subscriptions forever.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, !window.isVisible else { return }
            if window === self.onboardingWindow { self.onboardingWindow = nil }
            else if window === self.settingsHubWindow { self.settingsHubWindow = nil }
            else if window === self.hairlineSettingsWindow { self.hairlineSettingsWindow = nil }
            else if window === self.mouseSettingsWindow { self.mouseSettingsWindow = nil }
            else if window === self.snappingSettingsWindow { self.snappingSettingsWindow = nil }
            else if window === self.desktopSettingsWindow { self.desktopSettingsWindow = nil }
            else if window === self.unifiedDockSettingsWindow { self.unifiedDockSettingsWindow = nil }
            else if window === self.workspaceQuickSaveWindow { self.workspaceQuickSaveWindow = nil }
            else { return }
            window.contentView = nil
        }
    }
    func windowDidMiniaturize(_ notification: Notification) {
        if notification.object as? NSWindow === settingsHubWindow { systemMonitor.setDetailsVisible(false, consumer: "settings") }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        if notification.object as? NSWindow === settingsHubWindow { updateSettingsHub() }
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        if notification.object as? NSWindow === settingsHubWindow { systemMonitor.setDetailsVisible(hub.selectedFeature == .monitor && featureEnabled(.monitor), consumer: "settings") }
    }

    @objc private func openHairline() { if featureEnabled(.hairline) { hairlineOverlay.openFromMenu() } }
    @objc private func openAudioSettings() { hub.selectedFeature = .audioMixer; openSettingsHub() }
    @objc private func openBrightnessSettings() { hub.selectedFeature = .brightness; openSettingsHub() }
    @objc private func openUninstaller() {
        guard featureEnabled(.uninstaller) else { hub.selectedFeature = .uninstaller; openSettingsHub(); return }
        MendUninstallerController.shared.open()
    }
    @objc private func quickSaveSetup() { if featureEnabled(.snapping) { openQuickWorkspaceSave() } }
    @objc private func toggleEdge() { desktop.toggleEdgePanel() }

    private func performSystemAction(_ action: RadialSystemAction) {
        switch action {
        case .volumeUp: if featureEnabled(.audioMixer) { MendAudioMixer.shared.step(0.0625) }
        case .volumeDown: if featureEnabled(.audioMixer) { MendAudioMixer.shared.step(-0.0625) }
        case .mute: if featureEnabled(.audioMixer) { MendAudioMixer.shared.toggleMasterMute() }
        case .brightnessUp: if featureEnabled(.brightness) { MendDisplayBrightness.shared.step(0.0625) }
        case .brightnessDown: if featureEnabled(.brightness) { MendDisplayBrightness.shared.step(-0.0625) }
        case .playPause: hairlineMedia.performQuickAction(2)
        case .nextTrack: hairlineMedia.performQuickAction(4)
        case .previousTrack: hairlineMedia.performQuickAction(5)
        case .timer:
            let timer = HairlineTimerStore.shared
            if timer.state.running { timer.pause() } else { timer.start() }
        case .awake: if featureEnabled(.awake) { keepAwake.toggleSession() }
        case .hairline: openHairline()
        case .settings, .activity, .finder, .missionControl: break // Launcher handles app-backed system actions.
        }
    }

    /// Avoid the hosting view's ideal height expanding a settings window off-screen.
    private func visualSettingsWindow<Content: View>(title: String, preferred: NSSize,
                                                      minimum: NSSize, @ViewBuilder content: () -> Content) -> NSWindow {
        let available = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? preferred
        let size = NSSize(width: min(preferred.width, max(320, available.width - 32)),
                          height: min(preferred.height, max(320, available.height - 70)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.delegate = self
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: content())
        host.sizingOptions = []
        window.contentView = host
        window.contentMinSize = NSSize(width: min(size.width, minimum.width), height: min(size.height, minimum.height))
        window.setContentSize(size)
        window.center()
        return window
    }

    @objc private func undoWindowSnap() { windowSnap.undo() }

    private func openQuickWorkspaceSave() {
        guard !globalInputPaused, !workspaceStore.busy else { return }
        if let window = workspaceQuickSaveWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil); return
        }
        workspaceStore.prepareNewCapture()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 350, height: 185),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "Mend — Save setup"
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: WindowSnapQuickSaveView(store: workspaceStore, close: { [weak self] in
            self?.workspaceQuickSaveWindow?.orderOut(nil)
            self?.workspaceQuickSaveWindow = nil
        }))
        workspaceQuickSaveWindow = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openWindowSnapSettings() {
        if snappingSettingsWindow == nil {
            snappingSettingsWindow = visualSettingsWindow(title: "Window Snapping — Mend",
                preferred: NSSize(width: 940, height: 690), minimum: NSSize(width: 760, height: 520)) {
                WindowSnapSettingsView(initial: windowSnap.settings, workspaceStore: workspaceStore, onChange: { [weak self] in self?.windowSnap.updateSettings($0) }, onUndo: { [weak self] in self?.windowSnap.undo() }, shortcutStatus: { [weak self] in self?.windowSnap.shortcutStatus($0) })
            }
        }
        snappingSettingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openBackForthSettings() {
        if mouseSettingsWindow == nil {
            mouseSettingsWindow = visualSettingsWindow(title: "BackForth Settings — Mend", preferred: NSSize(width: 780, height: 530), minimum: NSSize(width: 700, height: 465)) {
                BackForthSettingsView(controller: mouse)
            }
        }
        mouseSettingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openHairlineSettings() {
        hairlineOverlay.close()
        if hairlineSettingsWindow == nil {
            hairlineSettingsWindow = visualSettingsWindow(title: "Hairline Settings — Mend",
                preferred: NSSize(width: 940, height: 690), minimum: NSSize(width: 740, height: 520)) {
                HairlineSettingsView(settings: hairlineSettings, calendar: hairlineCalendar, reminders: hairlineOverlay.reminders)
            }
        }
        hairlineCalendar.refreshPermissionStatus()
        hairlineOverlay.reminders.refreshPermissionStatus()
        hairlineSettingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openDesktopSettings() {
        if desktopSettingsWindow == nil {
            desktopSettingsWindow = visualSettingsWindow(title: "Desktop Settings — Mend",
                preferred: NSSize(width: 920, height: 620), minimum: NSSize(width: 780, height: 500)) {
                MendDesktopSettingsView(settings: desktop.settings)
            }
        }
        desktopSettingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openUnifiedDockSettings() {
        if unifiedDockSettingsWindow == nil {
            unifiedDockSettingsWindow = visualSettingsWindow(title: "Dock & Extended Dock — Mend",
                preferred: NSSize(width: 1000, height: 700), minimum: NSSize(width: 800, height: 540)) {
                dockWindows.unifiedSettingsView(extendedDock: extendedDock)
            }
        }
        unifiedDockSettingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        Diagnostics.log("STOP requested")
        MendNativePicker.onPauseChanged = nil
        if let permissionAppObserver { NSWorkspace.shared.notificationCenter.removeObserver(permissionAppObserver) }
        if let uninstallObserver { NotificationCenter.default.removeObserver(uninstallObserver) }
        moduleObservers.removeAll()
        workspaceStore.stopDisplayObservation()
        MendApplicationIndex.shared.stop(owner: "radiaal")
        MendAudioMixer.shared.shutdown()
        MendDisplayBrightness.shared.shutdown()
        MendUninstallerController.shared.disable()
        hairlineOverlay.setEnabled(false)
        screenRefreshTask?.cancel()
        mouse.stop()
        windowSnap.stop()
        systemMonitor.stop()
        keepAwake.shutdown()
        launcher.stop()
        classicLaunchpad.stop()
        dockWindows.stop()
        extendedDock.stop()
        menuBar.stop()
        hairlineMedia.deactivate(for: .hairline)
        desktop.stop()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsHub()
        return true
    }
}

@MainActor
private func migratePreferences() {
    let defaults = UserDefaults.standard
    let sources: [(String, [String])] = [
        ("com.robu.BackForth", ["reverseButtons"]),
        ("com.menuu.app", ["hiddenBundles", "knownAppNames"]),
        ("app.radiaal.prototype", ["radiaal.slots.v1"]),
        ("com.robu.OneFocus", [OneThingFeature.preferenceKey]),
        ("com.robu.Hairline", ["hairline.selectedCalendars", "hairline.displayID"])
    ]
    for (domain, keys) in sources {
        guard let old = defaults.persistentDomain(forName: domain) else { continue }
        for key in keys where defaults.object(forKey: key) == nil {
            if let value = old[key] { defaults.set(value, forKey: key) }
        }
    }
}

@main
private struct MendEntry {
    static func main() {
        migratePreferences()
        let app = NSApplication.shared
        let delegate = MendApp()
        app.delegate = delegate
        app.run()
    }
}
