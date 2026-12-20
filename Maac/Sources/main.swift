import AppKit
import ApplicationServices
import SwiftUI

@MainActor
private final class MendApp: NSObject, NSApplicationDelegate {
    private let mouse = MouseController()
    private let windowSnap = WindowSnapController()
    private let menuBar = MenuBarController()
    private let launcher = LauncherController()
    private let classicLaunchpad = ClassicLaunchpadController()
    private let dockWindows = DockWindowsController()
    private let oneThing = OneThingFeature()
    private let systemMonitor = SystemMonitor()
    private let keepAwake = KeepAwakeController()
    private let hairlineShelf = ShelfStore()
    private let hairlineCalendar = CalendarStore()
    private let hairlineMedia = SystemMediaStore()
    private let hairlineWeather = WeatherStore()
    private let hairlineSettings = HairlineSettings()
    private lazy var desktop = MendDesktopController(systemMonitor: systemMonitor)
    private var hairlineOverlay: OverlayCoordinator!
    private var hairlineSettingsWindow: NSWindow?
    private var desktopSettingsWindow: NSWindow?
    private var screenObserver: NSObjectProtocol?
    private var statusItem: NSStatusItem!
    private var quickVisibilityItem: NSStatusItem!
    private var mouseStatus: NSMenuItem!
    private var mouseDiagnostic: NSMenuItem!
    private var reverseItem: NSMenuItem!
    private var visibilityItem: NSMenuItem!
    private var dockWindowsItem: NSMenuItem!
    private var monitorItem: NSMenuItem!
    private var keepAwakeItem: NSMenuItem!
    private var stopAwakeItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Diagnostics.log("START version=\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "unknown") bundle=\(Bundle.main.bundleIdentifier ?? "nil") path=\(Bundle.main.bundleURL.path) macOS=\(ProcessInfo.processInfo.operatingSystemVersionString) accessibility=\(AXIsProcessTrusted()) screens=\(NSScreen.screens.count)")
        NSApp.setActivationPolicy(.regular)
        configureDockIcon()
        hairlineOverlay = OverlayCoordinator(shelf: hairlineShelf, calendar: hairlineCalendar,
                                             media: hairlineMedia, weather: hairlineWeather,
                                             settings: hairlineSettings)
        hairlineOverlay.showSettings = { [weak self] in self?.openHairlineSettings() }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.hairlineOverlay.reposition()
                self?.desktop.reposition()
            }
        }
        HairlineLog.record("embedded.launched bundle=\(Bundle.main.bundleIdentifier ?? "nil")")
        makeMenu()
        desktop.start()
        systemMonitor.onUpdate = { [weak self] in self?.updateMonitorMenu() }
        keepAwake.onChange = { [weak self] in self?.updateMenu() }
        systemMonitor.start()
        oneThing.onChange = { [weak self] in self?.updateMenu() }
        mouse.onStateChange = { [weak self] in self?.updateMenu() }
        menuBar.onStateChange = { [weak self] in self?.updateMenu() }
        menuBar.start()
        launcher.start()
        classicLaunchpad.start()
        dockWindows.start()
        mouse.start()
        windowSnap.start()
        updateMenu()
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
        quickVisibilityItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        quickVisibilityItem.button?.target = self
        quickVisibilityItem.button?.action = #selector(quickToggleMenuBar)
        quickVisibilityItem.isVisible = false
        let menu = NSMenu()
        let monitorHeading = NSMenuItem(title: "SYSTEM MONITOR", action: nil, keyEquivalent: "")
        monitorHeading.isEnabled = false
        menu.addItem(monitorHeading)
        monitorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        let detailsMenu = NSMenu()
        let detailsItem = NSMenuItem()
        let detailsView = NSHostingView(rootView: SystemMonitorDetailsView(monitor: systemMonitor))
        detailsView.frame = NSRect(x: 0, y: 0, width: 280, height: 286)
        detailsItem.view = detailsView
        detailsMenu.addItem(detailsItem)
        monitorItem.submenu = detailsMenu
        menu.addItem(monitorItem)
        menu.addItem(.separator())
        updateMonitorMenu()

        keepAwakeItem = NSMenuItem(title: "Keep Mac Awake: Off", action: nil, keyEquivalent: "")
        let awakeMenu = NSMenu()
        add("For 30 minutes", #selector(keepAwake30), to: awakeMenu, target: self)
        add("For 1 hour", #selector(keepAwake60), to: awakeMenu, target: self)
        add("For 2 hours", #selector(keepAwake120), to: awakeMenu, target: self)
        add("Until stopped", #selector(keepAwakeIndefinitely), to: awakeMenu, target: self)
        awakeMenu.addItem(.separator())
        stopAwakeItem = add("Stop keeping awake", #selector(stopKeepingAwake), to: awakeMenu, target: self)
        keepAwakeItem.submenu = awakeMenu
        menu.addItem(keepAwakeItem)
        menu.addItem(.separator())

        let menuBarMenu = addSubmenu("Menu Bar", to: menu)
        visibilityItem = add("Hide selected menu bar apps", #selector(MenuBarController.toggleReveal), to: menuBarMenu, target: menuBar)
        add("Choose menu bar apps…", #selector(MenuBarController.showManager), to: menuBarMenu, target: menuBar)
        if !VisibilityRestriction.isInstalledInApplications {
            let installNote = NSMenuItem(title: "To enable Hide, run Mend.app from /Applications.", action: nil, keyEquivalent: "")
            installNote.isEnabled = false
            menuBarMenu.addItem(.separator())
            menuBarMenu.addItem(installNote)
        }

        let mouseAndWindowsMenu = addSubmenu("Mouse & Windows", to: menu)
        reverseItem = add("Reverse mouse buttons", #selector(MouseController.toggleReverse), to: mouseAndWindowsMenu, target: mouse)
        dockWindowsItem = add("Dock window previews", #selector(toggleDockWindows), to: mouseAndWindowsMenu, target: self)

        let launcherMenu = addSubmenu("Launcher", to: menu)
        add("Customize launcher…", #selector(LauncherController.openSettings), to: launcherMenu, target: launcher)

        let hairlineMenu = addSubmenu("Hairline", to: menu)
        add("Open Hairline", #selector(openHairline), to: hairlineMenu, target: self)
        add("Hairline Settings…", #selector(openHairlineSettings), to: hairlineMenu, target: self)

        let desktopMenu = addSubmenu("Desktop", to: menu)
        add("Desktop Settings…", #selector(openDesktopSettings), to: desktopMenu, target: self)

        let oneFocusMenu = addSubmenu("OneFocus", to: menu)
        add("Edit One Thing…", #selector(OneThingFeature.edit), to: oneFocusMenu, target: oneThing)
        add("Clear One Thing", #selector(OneThingFeature.clear), to: oneFocusMenu, target: oneThing)

        let permissionsMenu = addSubmenu("Permissions & Privacy", to: menu)
        add("Enable shortcut access…", #selector(LauncherController.requestAccessibility), to: permissionsMenu, target: launcher)
        let systemVersion = ProcessInfo.processInfo.operatingSystemVersion
        let accessSettingsTitle = systemVersion.majorVersion == 27 && systemVersion.minorVersion <= 2
            ? "Open Device Control and Data Access…" : "Open Accessibility Settings…"
        add(accessSettingsTitle, #selector(MouseController.openAccessibilitySettings), to: permissionsMenu, target: mouse)
        let accessDescription = NSMenuItem(title: "Allows mouse control and shortcuts.", action: nil, keyEquivalent: "")
        accessDescription.isEnabled = false
        permissionsMenu.addItem(accessDescription)
        permissionsMenu.addItem(.separator())
        add("Enable window thumbnails…", #selector(DockWindowsController.requestCaptureAccess), to: permissionsMenu, target: dockWindows)
        let captureDescription = NSMenuItem(title: "Screen & System Audio Recording: Dock previews.", action: nil, keyEquivalent: "")
        captureDescription.isEnabled = false
        permissionsMenu.addItem(captureDescription)

        let diagnosticsMenu = addSubmenu("Diagnostics", to: menu)
        mouseStatus = NSMenuItem(title: "Mouse", action: nil, keyEquivalent: "")
        mouseStatus.isEnabled = false
        diagnosticsMenu.addItem(mouseStatus)
        mouseDiagnostic = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        mouseDiagnostic.isEnabled = false
        diagnosticsMenu.addItem(mouseDiagnostic)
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
        updateMonitorMenu()
        keepAwakeItem.title = "Keep Mac Awake: \(keepAwake.status)"
        stopAwakeItem.isEnabled = keepAwake.isActive
        mouseStatus.title = mouse.isRunning ? "Mouse: active" : "Mouse: access needed"
        mouseDiagnostic.title = mouse.diagnostic
        reverseItem.state = mouse.isReversed ? .on : .off
        dockWindowsItem.state = dockWindows.isEnabled ? .on : .off
        visibilityItem.title = menuBar.isHidden ? "Reveal selected menu bar apps" : "Hide selected menu bar apps"
        visibilityItem.isEnabled = menuBar.canToggle
        quickVisibilityItem.isVisible = menuBar.canToggle
        let quickTitle = menuBar.isHidden ? "Reveal selected menu bar apps" : "Hide selected menu bar apps"
        let quickSymbol = menuBar.isHidden ? "eye" : "eye.slash"
        let quickImage = NSImage(systemSymbolName: quickSymbol, accessibilityDescription: quickTitle)
        quickImage?.isTemplate = true
        quickVisibilityItem.button?.image = quickImage
        quickVisibilityItem.button?.toolTip = quickTitle
        let priority = oneThing.text
        if statusItem.button?.image == nil {
            statusItem.button?.title = priority.isEmpty ? "M" : "M  ·  \(oneThing.menuBarTitle)"
        } else {
            statusItem.button?.title = priority.isEmpty ? "" : "  ·  \(oneThing.menuBarTitle)"
        }
        statusItem.button?.toolTip = priority.isEmpty ? "Mend — set your One Thing from the menu" : "Mend — \(priority)"
    }

    private func updateMonitorMenu() {
        guard monitorItem != nil else { return }
        func metric(_ value: Double?) -> String {
            value.map { String(format: "%3.0f%%", $0) } ?? "   —"
        }
        let snapshot = systemMonitor.snapshot
        let title = "CPU \(metric(snapshot.cpu))   RAM \(metric(snapshot.memory))   GPU \(metric(snapshot.gpu))"
        monitorItem.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)]
        )
    }

    @objc private func quickToggleMenuBar() {
        Diagnostics.log("MENUBAR quick status item clicked hidden=\(menuBar.isHidden)")
        menuBar.toggleReveal()
    }

    @objc private func toggleDockWindows() {
        dockWindows.toggle()
        updateMenu()
    }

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

    @objc private func openHairline() { hairlineOverlay.openFromMenu() }

    @objc private func openHairlineSettings() {
        if hairlineSettingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 190),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Hairline Settings — Mend"
            window.contentView = NSHostingView(rootView: HairlineSettingsView(settings: hairlineSettings))
            window.center()
            window.isReleasedWhenClosed = false
            hairlineSettingsWindow = window
        }
        hairlineSettingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openDesktopSettings() {
        if desktopSettingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 620),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "Desktop Settings — Mend"
            window.minSize = NSSize(width: 440, height: 360)
            window.contentView = NSHostingView(rootView: MendDesktopSettingsView(settings: desktop.settings))
            window.center()
            window.isReleasedWhenClosed = false
            desktopSettingsWindow = window
        }
        desktopSettingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        Diagnostics.log("STOP requested")
        mouse.stop()
        windowSnap.stop()
        systemMonitor.stop()
        keepAwake.stop()
        launcher.stop()
        classicLaunchpad.stop()
        dockWindows.stop()
        menuBar.stop()
        hairlineMedia.deactivate()
        desktop.stop()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        classicLaunchpad.open()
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
