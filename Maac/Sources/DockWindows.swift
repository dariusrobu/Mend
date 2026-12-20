import AppKit
import ApplicationServices
import ScreenCaptureKit

private struct DockTarget {
    let app: NSRunningApplication
    let pointer: NSPoint
}

private final class DockWindowEntry {
    let element: AXUIElement
    let title: String
    let frame: CGRect?
    let minimized: Bool
    var image: NSImage?

    init(element: AXUIElement, title: String, frame: CGRect?, minimized: Bool) {
        self.element = element
        self.title = title
        self.frame = frame
        self.minimized = minimized
    }
}

private final class FlippedDockView: NSView {
    override var isFlipped: Bool { true }
}

private final class DockWindowRow: NSView {
    private let imageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let activeDot = NSView()
    private var tracking: NSTrackingArea?
    var onSelect: (() -> Void)?

    init(frame: NSRect, entry: DockWindowEntry, fallbackIcon: NSImage, isFront: Bool) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 9
        imageView.frame = NSRect(x: 8, y: 7, width: 76, height: 44)
        imageView.image = entry.image ?? fallbackIcon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 6
        imageView.layer?.masksToBounds = true
        imageView.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
        addSubview(imageView)

        titleLabel.frame = NSRect(x: 96, y: 27, width: 177, height: 20)
        titleLabel.stringValue = entry.title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle
        addSubview(titleLabel)

        detailLabel.frame = NSRect(x: 96, y: 11, width: 176, height: 15)
        detailLabel.stringValue = entry.minimized ? "Minimized" : (isFront ? "Current window" : "")
        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabelColor
        addSubview(detailLabel)

        activeDot.frame = NSRect(x: 279, y: 27, width: 5, height: 5)
        activeDot.wantsLayer = true
        activeDot.layer?.cornerRadius = 2.5
        activeDot.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        activeDot.isHidden = !isFront
        addSubview(activeDot)
    }

    required init?(coder: NSCoder) { nil }

    func setImage(_ image: NSImage) { imageView.image = image }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        if let tracking { addTrackingArea(tracking) }
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.17).cgColor
    }

    override func mouseExited(with event: NSEvent) { layer?.backgroundColor = nil }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onSelect?() }
    }
}

@MainActor
final class DockWindowsController: NSObject {
    private let preferenceKey = "dockWindowPreviewsEnabled"
    private let panelWidth: CGFloat = 316
    private let rowHeight: CGFloat = 58
    private var timer: Timer?
    private var panel: NSPanel?
    private var rows: [DockWindowRow] = []
    private var entries: [DockWindowEntry] = []
    private var currentPID: pid_t?
    private var pendingPID: pid_t?
    private var pendingSince = Date.distantPast
    private var lastInside = Date.distantPast
    private var generation = 0

    var isEnabled: Bool { UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        Diagnostics.log("DOCK_WINDOWS start enabled=\(isEnabled) accessibility=\(AXIsProcessTrusted()) screenCapture=\(CGPreflightScreenCaptureAccess())")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        hide()
    }

    func toggle() {
        UserDefaults.standard.set(!isEnabled, forKey: preferenceKey)
        if !isEnabled { hide() }
        Diagnostics.log("DOCK_WINDOWS enabled=\(isEnabled)")
    }

    @objc func requestCaptureAccess() {
        let granted = CGRequestScreenCaptureAccess()
        Diagnostics.log("DOCK_WINDOWS screenCaptureRequest granted=\(granted)")
        let alert = NSAlert()
        alert.messageText = granted ? "Window thumbnails enabled" : "Allow Screen Recording for Mend"
        alert.informativeText = granted
            ? "Hover an app in the Dock to see its windows. If thumbnails do not appear yet, restart Mend."
            : "Open System Settings → Privacy & Security → Screen Recording, allow Mend, then restart Mend. Window titles still work without this permission."
        alert.runModal()
    }

    private func poll() {
        guard isEnabled, AXIsProcessTrusted() else { hide(); return }
        let pointer = NSEvent.mouseLocation
        if let panel, panel.isVisible, panel.frame.insetBy(dx: -3, dy: -3).contains(pointer) {
            lastInside = Date()
            return
        }
        if let target = dockTarget(at: pointer) {
            lastInside = Date()
            let pid = target.app.processIdentifier
            if pendingPID != pid {
                pendingPID = pid
                pendingSince = Date()
                if currentPID != pid { hide() }
            }
            if Date().timeIntervalSince(pendingSince) >= 0.28, currentPID != pid {
                show(for: target.app, near: target.pointer)
            }
        } else {
            pendingPID = nil
            if Date().timeIntervalSince(lastInside) > 0.24 { hide() }
        }
    }

    private func dockTarget(at pointer: NSPoint) -> DockTarget? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) else { return nil }
        let edgeDistance = min(pointer.y - screen.frame.minY,
                               pointer.x - screen.frame.minX,
                               screen.frame.maxX - pointer.x)
        guard edgeDistance < 145 else { return nil }
        let quartzPoint = CGEvent(source: nil)?.location ?? CGPoint(x: pointer.x, y: screen.frame.maxY - pointer.y)
        let system = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(quartzPoint.x), Float(quartzPoint.y), &element) == .success else { return nil }
        let dockPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").map(\.processIdentifier))
        for _ in 0..<6 {
            guard let current = element else { break }
            var pid: pid_t = 0
            if AXUIElementGetPid(current, &pid) == .success, dockPIDs.contains(pid) {
                let role = attribute(current, kAXRoleAttribute as String) as? String ?? ""
                if role == "AXDockItem" {
                    let urlValue = attribute(current, "AXURL")
                    let url = urlValue as? URL ?? (urlValue as? String).flatMap { raw in
                        raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : URL(string: raw)
                    }
                    let title = attribute(current, kAXTitleAttribute as String) as? String
                        ?? attribute(current, kAXDescriptionAttribute as String) as? String
                        ?? ""
                    let running = NSWorkspace.shared.runningApplications.first { app in
                        guard app.activationPolicy == .regular else { return false }
                        if let url, let bundleURL = app.bundleURL,
                           bundleURL.standardizedFileURL == url.standardizedFileURL { return true }
                        if let url, let bundleID = Bundle(url: url)?.bundleIdentifier,
                           app.bundleIdentifier == bundleID { return true }
                        return app.localizedName == title
                    }
                    if let running { return DockTarget(app: running, pointer: pointer) }
                }
            }
            if let parent = attribute(current, kAXParentAttribute as String),
               CFGetTypeID(parent) == AXUIElementGetTypeID() {
                element = (parent as! AXUIElement)
            } else {
                element = nil
            }
        }
        return nil
    }

    private func show(for app: NSRunningApplication, near pointer: NSPoint) {
        let windows = accessibleWindows(for: app)
        guard !windows.isEmpty else { hide(); return }
        entries = windows
        currentPID = app.processIdentifier
        generation += 1
        let count = windows.count
        let height = min(CGFloat(count) * rowHeight, rowHeight * 5) + 52
        let popup = NSPanel(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        popup.isOpaque = false
        popup.backgroundColor = .clear
        popup.hasShadow = true
        popup.level = .popUpMenu
        popup.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        popup.isReleasedWhenClosed = false
        popup.acceptsMouseMovedEvents = true

        let surface = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: height))
        surface.material = .popover
        surface.state = .active
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            surface.blendingMode = .withinWindow
        }
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 14
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 0.8
        surface.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
        popup.contentView = surface

        let heading = NSTextField(labelWithString: app.localizedName ?? "Windows")
        heading.frame = NSRect(x: 14, y: height - 32, width: 238, height: 20)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.textColor = .labelColor
        heading.lineBreakMode = .byTruncatingTail
        surface.addSubview(heading)
        let counter = NSTextField(labelWithString: "\(count)")
        counter.frame = NSRect(x: 267, y: height - 31, width: 32, height: 17)
        counter.alignment = .right
        counter.font = .systemFont(ofSize: 11)
        counter.textColor = .secondaryLabelColor
        surface.addSubview(counter)

        let scroll = NSScrollView(frame: NSRect(x: 7, y: 7, width: 302, height: height - 47))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = count > 5
        scroll.autohidesScrollers = true
        let document = FlippedDockView(frame: NSRect(x: 0, y: 0, width: 296, height: CGFloat(count) * rowHeight))
        let icon = app.icon ?? NSWorkspace.shared.icon(forFile: app.bundleURL?.path ?? "/Applications")
        rows = windows.enumerated().map { index, entry in
            let row = DockWindowRow(frame: NSRect(x: 0, y: CGFloat(index) * rowHeight, width: 296, height: rowHeight),
                                    entry: entry, fallbackIcon: icon, isFront: index == 0 && !entry.minimized)
            row.onSelect = { [weak self, weak app] in
                guard let self, let app else { return }
                self.activate(entry, in: app)
            }
            document.addSubview(row)
            return row
        }
        scroll.documentView = document
        surface.addSubview(scroll)
        panel = popup
        position(popup, near: pointer)
        popup.orderFrontRegardless()
        Diagnostics.log("DOCK_WINDOWS show app=\(app.localizedName ?? "unknown") windows=\(count) thumbnails=\(CGPreflightScreenCaptureAccess())")
        if CGPreflightScreenCaptureAccess() { loadThumbnails(for: app, generation: generation) }
    }

    private func position(_ panel: NSPanel, near pointer: NSPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) else { return }
        let bounds = screen.visibleFrame
        var x = pointer.x - panel.frame.width / 2
        var y = pointer.y + 32
        let orientation = UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") ?? "bottom"
        if orientation == "left" {
            x = pointer.x + 32
            y = pointer.y - panel.frame.height / 2
        } else if orientation == "right" {
            x = pointer.x - panel.frame.width - 32
            y = pointer.y - panel.frame.height / 2
        }
        x = max(bounds.minX + 6, min(x, bounds.maxX - panel.frame.width - 6))
        y = max(bounds.minY + 6, min(y, bounds.maxY - panel.frame.height - 6))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func accessibleWindows(for app: NSRunningApplication) -> [DockWindowEntry] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        let values = attribute(element, kAXWindowsAttribute as String) as? [AXUIElement] ?? []
        return values.compactMap { window in
            guard (attribute(window, kAXRoleAttribute as String) as? String) == (kAXWindowRole as String) else { return nil }
            let title = (attribute(window, kAXTitleAttribute as String) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let frame = windowFrame(window)
            guard !title.isEmpty || (frame?.width ?? 0) > 120 else { return nil }
            guard (frame?.width ?? 200) > 100, (frame?.height ?? 100) > 60 else { return nil }
            let minimized = attribute(window, kAXMinimizedAttribute as String) as? Bool ?? false
            return DockWindowEntry(element: window, title: title.isEmpty ? "Untitled window" : title,
                                   frame: frame, minimized: minimized)
        }
    }

    private func windowFrame(_ window: AXUIElement) -> CGRect? {
        guard let rawPosition = attribute(window, kAXPositionAttribute as String),
              let rawSize = attribute(window, kAXSizeAttribute as String),
              CFGetTypeID(rawPosition) == AXValueGetTypeID(),
              CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
        let positionValue = rawPosition as! AXValue
        let sizeValue = rawSize as! AXValue
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &point), AXValueGetValue(sizeValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func activate(_ entry: DockWindowEntry, in app: NSRunningApplication) {
        hide()
        if entry.minimized {
            _ = AXUIElementSetAttributeValue(entry.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        _ = app.activate(options: [])
        let raised = AXUIElementPerformAction(entry.element, kAXRaiseAction as CFString)
        let application = AXUIElementCreateApplication(app.processIdentifier)
        _ = AXUIElementSetAttributeValue(application, kAXFocusedWindowAttribute as CFString, entry.element)
        Diagnostics.log("DOCK_WINDOWS activate app=\(app.localizedName ?? "unknown") raise=\(raised.rawValue)")
    }

    private func loadThumbnails(for app: NSRunningApplication, generation: Int) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                var used = Set<CGWindowID>()
                for (index, entry) in self.entries.enumerated() where index < 12 {
                    guard self.generation == generation, self.currentPID == app.processIdentifier else { return }
                    let candidates = available.windows.filter {
                        $0.owningApplication?.processID == app.processIdentifier && $0.windowLayer == 0 && !used.contains($0.windowID)
                    }
                    guard let match = candidates.min(by: { self.matchScore($0, entry) < self.matchScore($1, entry) }),
                          self.matchScore(match, entry) < 500 else { continue }
                    used.insert(match.windowID)
                    let config = SCStreamConfiguration()
                    config.width = 152
                    config.height = 88
                    config.showsCursor = false
                    let filter = SCContentFilter(desktopIndependentWindow: match)
                    do {
                        let captured = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        guard self.generation == generation, self.rows.indices.contains(index) else { return }
                        let image = NSImage(cgImage: captured, size: NSSize(width: 76, height: 44))
                        entry.image = image
                        self.rows[index].setImage(image)
                    } catch {
                        Diagnostics.log("DOCK_WINDOWS thumbnail failed error=\(error)")
                    }
                }
            } catch {
                Diagnostics.log("DOCK_WINDOWS content unavailable error=\(error)")
            }
        }
    }

    private func matchScore(_ window: SCWindow, _ entry: DockWindowEntry) -> CGFloat {
        let titlePenalty: CGFloat = window.title == entry.title ? 0 : 350
        guard let frame = entry.frame else { return titlePenalty }
        return titlePenalty + abs(window.frame.minX - frame.minX) + abs(window.frame.minY - frame.minY)
            + abs(window.frame.width - frame.width) + abs(window.frame.height - frame.height)
    }

    private func hide() {
        if panel?.isVisible == true { panel?.orderOut(nil) }
        panel = nil
        rows = []
        entries = []
        currentPID = nil
        generation += 1
    }
}
