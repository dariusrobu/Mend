import AppKit
import ApplicationServices
import UniformTypeIdentifiers

private struct SlotConfiguration: Codable {
    let title: String
    let symbol: String
    let bundleID: String?
    let appPath: String?
    let folderPath: String?
}

private struct RadialAction {
    let title: String
    let symbol: String
    let appIcon: NSImage?
    let run: () -> Void
}

private final class RadialView: NSView {
    var actions: [RadialAction] = [] {
        didSet {
            highlightLevels = Array(repeating: 0, count: actions.count)
            needsDisplay = true
        }
    }
    var selection: Int? { didSet { if oldValue != selection { needsDisplay = true } } }
    private var highlightLevels: [CGFloat] = []

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func advanceHighlight(reduceMotion: Bool) {
        guard highlightLevels.count == actions.count else { return }
        var changed = false
        for index in actions.indices {
            let target: CGFloat = selection == index ? 1 : 0
            let difference = target - highlightLevels[index]
            guard abs(difference) > 0.01 else {
                highlightLevels[index] = target
                continue
            }
            highlightLevels[index] += difference * (reduceMotion ? 1 : 0.30)
            changed = true
        }
        if changed { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !actions.isEmpty else { return }
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let outer: CGFloat = 154
        let inner: CGFloat = 54
        let step = CGFloat.pi * 2 / CGFloat(actions.count)
        let gap: CGFloat = 0.035
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast

        if reduceTransparency {
            let background = NSBezierPath(ovalIn: NSRect(x: center.x - outer, y: center.y - outer,
                                                         width: outer * 2, height: outer * 2))
            NSColor.windowBackgroundColor.setFill()
            background.fill()
        }

        let outerBorder = NSBezierPath(ovalIn: NSRect(x: center.x - outer, y: center.y - outer,
                                                     width: outer * 2, height: outer * 2))
        NSColor.separatorColor.withAlphaComponent(increaseContrast ? 0.65 : 0.35).setStroke()
        outerBorder.lineWidth = 0.8
        outerBorder.stroke()

        for index in actions.indices {
            // The first action is at the top; following actions go clockwise.
            let middle = CGFloat.pi / 2 - CGFloat(index) * step
            let start = middle - step / 2 + gap
            let end = middle + step / 2 - gap
            let highlight = highlightLevels.indices.contains(index) ? highlightLevels[index] : 0
            let segmentOuter = outer + 2 * highlight
            let path = NSBezierPath()
            path.move(to: NSPoint(x: center.x + inner * cos(start), y: center.y + inner * sin(start)))
            path.line(to: NSPoint(x: center.x + segmentOuter * cos(start), y: center.y + segmentOuter * sin(start)))
            path.appendArc(withCenter: center, radius: segmentOuter, startAngle: start * 180 / .pi, endAngle: end * 180 / .pi, clockwise: false)
            path.line(to: NSPoint(x: center.x + inner * cos(end), y: center.y + inner * sin(end)))
            path.appendArc(withCenter: center, radius: inner, startAngle: end * 180 / .pi, endAngle: start * 180 / .pi, clockwise: true)
            path.close()

            NSColor.labelColor.withAlphaComponent(isDark ? 0.065 : 0.045).setFill()
            path.fill()
            NSColor.separatorColor.withAlphaComponent(increaseContrast ? 0.55 : 0.20).setStroke()
            path.lineWidth = 0.6
            path.stroke()
            if highlight > 0.01 {
                NSColor.controlAccentColor.withAlphaComponent(0.10 * highlight).setFill()
                path.fill()
                NSGraphicsContext.saveGraphicsState()
                let glow = NSShadow()
                glow.shadowColor = NSColor.controlAccentColor.withAlphaComponent(0.42 * highlight)
                glow.shadowBlurRadius = 9
                glow.set()
                NSColor.controlAccentColor.withAlphaComponent(0.92 * highlight).setStroke()
                path.lineWidth = 1.45
                path.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }

            let labelRadius: CGFloat = 105
            let labelCenter = NSPoint(x: center.x + labelRadius * cos(middle), y: center.y + labelRadius * sin(middle))
            let iconSize: CGFloat = 36 * (1 + 0.04 * highlight)
            if let icon = actions[index].appIcon {
                icon.draw(in: NSRect(x: labelCenter.x - iconSize / 2, y: labelCenter.y + 1,
                                     width: iconSize, height: iconSize))
            } else if let icon = NSImage(systemSymbolName: actions[index].symbol, accessibilityDescription: actions[index].title)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.labelColor])) {
                let symbolSize = iconSize - 5
                icon.draw(in: NSRect(x: labelCenter.x - symbolSize / 2, y: labelCenter.y + 4,
                                     width: symbolSize, height: symbolSize))
            }
            let style: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.labelColor
            ]
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingTail
            var labelStyle = style
            labelStyle[.paragraphStyle] = paragraph
            let label = NSAttributedString(string: actions[index].title, attributes: labelStyle)
            label.draw(in: NSRect(x: labelCenter.x - 48, y: labelCenter.y - 19, width: 96, height: 18))
        }

        let hub = NSBezierPath(ovalIn: NSRect(x: center.x - inner + 4, y: center.y - inner + 4, width: (inner - 4) * 2, height: (inner - 4) * 2))
        NSColor.windowBackgroundColor.withAlphaComponent(reduceTransparency ? 1 : 0.70).setFill()
        hub.fill()
        NSColor.separatorColor.withAlphaComponent(increaseContrast ? 0.7 : 0.38).setStroke()
        hub.lineWidth = 0.9
        hub.stroke()

        if selection == nil {
            if let mark = NSImage(systemSymbolName: "circle.hexagongrid", accessibilityDescription: "Radiaal")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor])) {
                mark.draw(in: NSRect(x: center.x - 12, y: center.y - 3, width: 24, height: 24))
            }
        }
        let title = selection.map { actions[$0].title } ?? "Cancel"
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: selection == nil ? 10 : 12, weight: .semibold),
            .foregroundColor: selection == nil ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        text.draw(in: NSRect(x: center.x - 45, y: center.y + (selection == nil ? -22 : -9),
                             width: 90, height: 18))
    }
}

final class LauncherController: NSObject {
    private let size: CGFloat = 330
    private let activationDelay: TimeInterval = 0.28
    private let view = RadialView(frame: NSRect(x: 0, y: 0, width: 330, height: 330))
    private let backdrop = NSVisualEffectView(frame: NSRect(x: 11, y: 11, width: 308, height: 308))
    private var panel: NSPanel!
    private var flagsMonitor: Any?
    private var keysMonitor: Any?
    private var localMonitor: Any?
    private var timer: Timer?
    private var pendingSince: Date?
    private var blockedUntilRelease = false
    private var isOpen = false
    private var lastBothModifiers: Bool?
    private var activationPointer = NSPoint.zero
    private let slotsKey = "radiaal.slots.v1"
    private var slots: [SlotConfiguration] = []
    private var settingsWindow: NSWindow?
    private var slotNames: [NSTextField] = []
    private var slotIcons: [NSImageView] = []

    func start() {
        loadSlots()
        Diagnostics.log("RADIAL start accessibility=\(AXIsProcessTrusted()) slots=\(slots.map { "\($0.title):\($0.bundleID ?? $0.folderPath ?? "no target")" })")
        configureActions()
        configurePanel()

        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Diagnostics.log("RADIAL global flagsChanged eventFlags=\(event.modifierFlags.rawValue)")
            self?.updateGesture()
        }
        keysMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Diagnostics.log("RADIAL global keyDown keyCode=\(event.keyCode); gesture cancelled")
            self?.cancelGesture()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            if event.type == .keyDown {
                Diagnostics.log("RADIAL local keyDown keyCode=\(event.keyCode); gesture cancelled")
                self?.cancelGesture()
            } else {
                Diagnostics.log("RADIAL local flagsChanged eventFlags=\(event.modifierFlags.rawValue)")
                self?.updateGesture()
            }
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        Diagnostics.log("RADIAL monitors globalFlags=\(flagsMonitor != nil) globalKeys=\(keysMonitor != nil) local=\(localMonitor != nil) timer=\(timer != nil)")
    }

    func stop() {
        Diagnostics.log("RADIAL stop")
        for monitor in [flagsMonitor, keysMonitor, localMonitor] {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
        timer?.invalidate()
    }

    private func configureActions() {
        view.actions = slots.map { slot in
            if let folderPath = slot.folderPath {
                return RadialAction(title: slot.title, symbol: slot.symbol, appIcon: nil) {
                    let opened = NSWorkspace.shared.open(URL(fileURLWithPath: folderPath, isDirectory: true))
                    Diagnostics.log("RADIAL open folder title=\(slot.title) path=\(folderPath) success=\(opened)")
                }
            }
            let url = appURL(for: slot)
            let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) }
            return RadialAction(title: slot.title, symbol: slot.symbol, appIcon: icon) {
                guard let url else {
                    Diagnostics.log("RADIAL ERROR no application found title=\(slot.title) bundle=\(slot.bundleID ?? "nil") path=\(slot.appPath ?? "nil")")
                    return
                }
                Diagnostics.log("RADIAL launch requested title=\(slot.title) path=\(url.path)")
                NSWorkspace.shared.openApplication(at: url, configuration: .init()) { app, error in
                    Diagnostics.log("RADIAL launch result title=\(slot.title) pid=\(app?.processIdentifier ?? 0) error=\(error.map(String.init(describing:)) ?? "none")")
                }
            }
        }
    }

    private func defaultSlots() -> [SlotConfiguration] {
        func app(_ title: String, _ bundleID: String, _ symbol: String) -> SlotConfiguration {
            SlotConfiguration(title: title, symbol: symbol, bundleID: bundleID, appPath: nil, folderPath: nil)
        }
        return [
            app("Finder", "com.apple.finder", "folder"),
            app("Safari", "com.apple.Safari", "safari"),
            app("Notes", "com.apple.Notes", "note.text"),
            app("Terminal", "com.apple.Terminal", "terminal"),
            SlotConfiguration(title: "Downloads", symbol: "arrow.down.circle", bundleID: nil, appPath: nil,
                              folderPath: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path),
            app("Settings", "com.apple.systempreferences", "gearshape")
        ]
    }

    private func loadSlots() {
        if let data = UserDefaults.standard.data(forKey: slotsKey),
           let saved = try? JSONDecoder().decode([SlotConfiguration].self, from: data),
           saved.count == 6 {
            slots = saved
            Diagnostics.log("RADIAL loaded saved slots")
        } else {
            slots = defaultSlots()
            Diagnostics.log("RADIAL using default slots; saved configuration missing or invalid")
        }
    }

    private func saveSlots() {
        guard let data = try? JSONEncoder().encode(slots) else { return }
        UserDefaults.standard.set(data, forKey: slotsKey)
        configureActions()
        for index in slots.indices { updateSettingsRow(index) }
    }

    private func appURL(for slot: SlotConfiguration) -> URL? {
        if let path = slot.appPath, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        if let bundleID = slot.bundleID {
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        }
        return nil
    }

    private func configurePanel() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            backdrop.blendingMode = .withinWindow
        }
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 154
        backdrop.layer?.masksToBounds = true
        container.addSubview(backdrop)
        container.addSubview(view)
        panel.contentView = container
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    @objc func requestAccessibility() {
        Diagnostics.log("RADIAL accessibility requested current=\(AXIsProcessTrusted())")
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    @objc func openSettings() {
        Diagnostics.log("RADIAL settings opened")
        if settingsWindow == nil { buildSettingsWindow() }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildSettingsWindow() {
        let width: CGFloat = 560
        let height: CGFloat = 465
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Customize Apps"
        window.center()
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let description = NSTextField(labelWithString: "Choose the app opened by each slice. Changes save automatically.")
        description.frame = NSRect(x: 24, y: 423, width: 512, height: 22)
        content.addSubview(description)
        content.wantsLayer = true
        content.layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.96).cgColor

        let positions = ["Top", "Upper right", "Lower right", "Bottom", "Lower left", "Upper left"]
        for index in slots.indices {
            let y = CGFloat(363 - index * 54)
            let position = NSTextField(labelWithString: "\(index + 1). \(positions[index])")
            position.frame = NSRect(x: 24, y: y + 6, width: 120, height: 20)
            content.addSubview(position)

            let icon = NSImageView(frame: NSRect(x: 151, y: y, width: 30, height: 30))
            icon.imageScaling = .scaleProportionallyUpOrDown
            content.addSubview(icon)
            slotIcons.append(icon)

            let name = NSTextField(labelWithString: "")
            name.lineBreakMode = .byTruncatingMiddle
            name.frame = NSRect(x: 191, y: y + 6, width: 228, height: 20)
            content.addSubview(name)
            slotNames.append(name)

            let choose = NSButton(title: "Choose…", target: self, action: #selector(chooseApp(_:)))
            choose.tag = index
            choose.frame = NSRect(x: 437, y: y, width: 99, height: 30)
            content.addSubview(choose)
        }

        let reset = NSButton(title: "Reset Defaults", target: self, action: #selector(resetApps))
        reset.frame = NSRect(x: 24, y: 25, width: 130, height: 30)
        content.addSubview(reset)
        window.contentView = content
        settingsWindow = window
        for index in slots.indices { updateSettingsRow(index) }
    }

    private func updateSettingsRow(_ index: Int) {
        guard slotNames.indices.contains(index), slotIcons.indices.contains(index) else { return }
        let slot = slots[index]
        slotNames[index].stringValue = slot.title
        if let url = appURL(for: slot) {
            slotIcons[index].image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            slotIcons[index].image = NSImage(systemSymbolName: slot.symbol, accessibilityDescription: slot.title)
        }
    }

    @objc private func chooseApp(_ sender: NSButton) {
        guard let settingsWindow else { return }
        let index = sender.tag
        let chooser = NSOpenPanel()
        chooser.message = "Choose an application for \(slots[index].title)'s slice."
        chooser.prompt = "Choose App"
        chooser.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        chooser.allowedContentTypes = [.applicationBundle]
        chooser.canChooseDirectories = false
        chooser.canChooseFiles = true
        chooser.allowsMultipleSelection = false
        chooser.beginSheetModal(for: settingsWindow) { [weak self] result in
            guard result == .OK, let url = chooser.url, let self else { return }
            let bundle = Bundle(url: url)
            let title = (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            self.slots[index] = SlotConfiguration(title: title, symbol: "app.fill",
                                                   bundleID: bundle?.bundleIdentifier, appPath: url.path, folderPath: nil)
            self.saveSlots()
        }
    }

    @objc private func resetApps() {
        slots = defaultSlots()
        saveSlots()
    }

    private func cancelGesture() {
        if pendingSince != nil || isOpen { Diagnostics.log("RADIAL gesture cancelled by another key open=\(isOpen)") }
        if isOpen { finishMenu(execute: false) }
        pendingSince = nil
        blockedUntilRelease = true
    }

    private func updateGesture() {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let both = flags.contains(.maskCommand) && flags.contains(.maskShift)
        if lastBothModifiers != both {
            Diagnostics.log("RADIAL polled modifiers command=\(flags.contains(.maskCommand)) shift=\(flags.contains(.maskShift)) both=\(both) blocked=\(blockedUntilRelease)")
            lastBothModifiers = both
        }
        if both {
            if !blockedUntilRelease && pendingSince == nil && !isOpen {
                pendingSince = Date()
                Diagnostics.log("RADIAL gesture pending; hold both modifiers for \(activationDelay)s")
            }
        } else {
            if isOpen { finishMenu(execute: true) }
            else if pendingSince != nil { Diagnostics.log("RADIAL gesture released before activation delay") }
            pendingSince = nil
            blockedUntilRelease = false
        }
    }

    private func tick() {
        updateGesture()
        if !isOpen, let since = pendingSince, Date().timeIntervalSince(since) >= activationDelay {
            showMenu()
        }
        guard isOpen else { return }
        view.advanceHighlight(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let pointer = NSEvent.mouseLocation
        if hypot(pointer.x - activationPointer.x, pointer.y - activationPointer.y) < 16 {
            view.selection = nil
            return
        }
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let dx = pointer.x - center.x
        let dy = pointer.y - center.y
        let distance = hypot(dx, dy)
        if distance < 52 {
            view.selection = nil
        } else {
            let angle = atan2(dx, dy) // Zero is north; positive values move clockwise.
            let count = view.actions.count
            view.selection = (Int((angle / (2 * .pi) * Double(count) + 0.5).rounded(.down)) + count) % count
        }
    }

    private func showMenu() {
        let pointer = NSEvent.mouseLocation
        activationPointer = pointer
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: pointer.x - size / 2, y: pointer.y - size / 2, width: size, height: size)
        let x = min(max(pointer.x - size / 2, area.minX), area.maxX - size)
        let y = min(max(pointer.y - size / 2, area.minY), area.maxY - size)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        view.selection = nil
        panel.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
        panel.orderFrontRegardless()
        Diagnostics.log("RADIAL panel ordered front visible=\(panel.isVisible) screen=\(screen?.localizedName ?? "nil") pointer=\(pointer) frame=\(panel.frame) accessibility=\(AXIsProcessTrusted())")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                panel.animator().alphaValue = 1
            }
        }
        isOpen = true
        pendingSince = nil
    }

    private func finishMenu(execute: Bool) {
        let selected = view.selection
        Diagnostics.log("RADIAL panel closing execute=\(execute) selected=\(selected.map(String.init) ?? "none") action=\(selected.map { view.actions[$0].title } ?? "none")")
        panel.orderOut(nil)
        panel.alphaValue = 1
        isOpen = false
        view.selection = nil
        if execute, let selected { view.actions[selected].run() }
    }
}

