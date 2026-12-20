import AppKit
import ApplicationServices

private enum Navigation: Int {
    case back = 3
    case forward = 4

    var keyCode: CGKeyCode {
        switch self {
        case .back: return 33     // [ on the US keyboard layout
        case .forward: return 30  // ] on the US keyboard layout
        }
    }
}

private final class MouseButtonMonitor {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var m5DownLocation: CGPoint?
    private var m5HorizontalDelta: CGFloat = 0
    private var m5VerticalDelta: CGFloat = 0
    private var lastHorizontalMovement: CGFloat = 0
    private var lastReportedMovement = 0
    private var didTriggerM5Gesture = false
    private var m4IsDown = false
    private var didHorizontalScroll = false
    private let swipeDistance: CGFloat = 60
    var isReversed = UserDefaults.standard.bool(forKey: "reverseButtons")
    var onStateChange: (() -> Void)?
    var onDiagnostic: ((String) -> Void)?

    var isRunning: Bool {
        guard let eventTap else { return false }
        return CGEvent.tapIsEnabled(tap: eventTap)
    }
    private var gestureButton: Navigation { isReversed ? .back : .forward }
    private var scrollButton: Navigation { isReversed ? .forward : .back }

    func start() {
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: true)
            onStateChange?()
            return
        }

        let mask = (CGEventMask(1) << CGEventType.otherMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.otherMouseUp.rawValue)
            | (CGEventMask(1) << CGEventType.otherMouseDragged.rawValue)
            | (CGEventMask(1) << CGEventType.mouseMoved.rawValue)
            | (CGEventMask(1) << CGEventType.scrollWheel.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<MouseButtonMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                return monitor.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            onDiagnostic?("Event tap unavailable; check macOS permissions")
            onStateChange?()
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        onDiagnostic?(isRunning ? "Listening; press a side button" : "Event tap disabled by macOS")
        onStateChange?()
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        runLoopSource = nil
        eventTap = nil
        m5DownLocation = nil
        didTriggerM5Gesture = false
        m5HorizontalDelta = 0
        m5VerticalDelta = 0
        m4IsDown = false
        didHorizontalScroll = false
        onStateChange?()
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            onDiagnostic?(type == .tapDisabledByTimeout ? "Event tap timed out; retrying" : "Event tap disabled; retrying")
            m5DownLocation = nil
            didTriggerM5Gesture = false
            m5HorizontalDelta = 0
            m5VerticalDelta = 0
            m4IsDown = false
            didHorizontalScroll = false
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        if type == .scrollWheel {
            if m4IsDown { redirectScrollHorizontally(event) }
            return Unmanaged.passUnretained(event)
        }

        if type == .mouseMoved {
            trackM5Movement(event)
            return Unmanaged.passUnretained(event)
        }

        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        if type == .otherMouseDown {
            onDiagnostic?("Side button \(button) pressed")
        } else if type == .otherMouseUp {
            onDiagnostic?("Side button \(button) released")
        }
        guard let navigation = Navigation(rawValue: Int(button)) else {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .otherMouseDown:
            if navigation == gestureButton {
                m5DownLocation = event.location
                didTriggerM5Gesture = false
                m5HorizontalDelta = 0
                m5VerticalDelta = 0
                lastHorizontalMovement = 0
                lastReportedMovement = 0
                onDiagnostic?("M5 pressed")
                return Unmanaged.passUnretained(event)
            } else {
                m4IsDown = true
                didHorizontalScroll = false
                onDiagnostic?("M4 pressed")
                return nil
            }
        case .otherMouseDragged:
            if navigation == gestureButton {
                trackM5Movement(event)
            }
            return Unmanaged.passUnretained(event)
        case .otherMouseUp:
            if navigation == gestureButton {
                if m5DownLocation != nil && !didTriggerM5Gesture {
                    sendNavigation(for: navigation)
                    onDiagnostic?("M5 released; moved \(Int(lastHorizontalMovement)) horizontal")
                }
                m5DownLocation = nil
                didTriggerM5Gesture = false
                m5HorizontalDelta = 0
                m5VerticalDelta = 0
                return Unmanaged.passUnretained(event)
            }
            if navigation == scrollButton {
                if m4IsDown && !didHorizontalScroll {
                    sendNavigation(for: navigation)
                    onDiagnostic?("M4 click: Back")
                }
                m4IsDown = false
                didHorizontalScroll = false
            }
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func redirectScrollHorizontally(_ event: CGEvent) {
        let line = event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let point = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let fixed = event.getIntegerValueField(.scrollWheelEventFixedPtDeltaAxis1)
        guard line != 0 || point != 0 || fixed != 0 else { return }

        event.setIntegerValueField(.scrollWheelEventDeltaAxis2,
                                   value: event.getIntegerValueField(.scrollWheelEventDeltaAxis2) + line)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2,
                                   value: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) + point)
        event.setIntegerValueField(.scrollWheelEventFixedPtDeltaAxis2,
                                   value: event.getIntegerValueField(.scrollWheelEventFixedPtDeltaAxis2) + fixed)
        event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        event.setIntegerValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        didHorizontalScroll = true
        onDiagnostic?(line > 0 || point > 0 || fixed > 0 ? "M4 scroll: left" : "M4 scroll: right")
    }

    private func trackM5Movement(_ event: CGEvent) {
        guard let start = m5DownLocation, !didTriggerM5Gesture else { return }
        m5HorizontalDelta += CGFloat(event.getIntegerValueField(.mouseEventDeltaX))
        m5VerticalDelta += CGFloat(event.getIntegerValueField(.mouseEventDeltaY))
        let location = event.location
        let locationHorizontal = location.x - start.x
        let locationVertical = location.y - start.y
        let horizontal = abs(m5HorizontalDelta) > abs(locationHorizontal) ? m5HorizontalDelta : locationHorizontal
        let vertical = abs(m5VerticalDelta) > abs(locationVertical) ? m5VerticalDelta : locationVertical
        lastHorizontalMovement = horizontal

        let movementBucket = Int(max(abs(horizontal), abs(vertical)) / 20)
        if movementBucket > lastReportedMovement {
            lastReportedMovement = movementBucket
            onDiagnostic?("M5 movement: \(Int(horizontal)) horizontal, \(Int(vertical)) vertical")
        }
        let up = vertical <= -swipeDistance && -vertical > abs(horizontal) * 1.25
        let sideways = abs(horizontal) >= swipeDistance && abs(horizontal) > abs(vertical) * 1.25
        guard up || sideways else { return }

        didTriggerM5Gesture = true
        let keyCode: CGKeyCode = up ? 126 : (horizontal < 0 ? 123 : 124) // Up, Left, Right
        sendSpaceShortcut(keyCode: keyCode)
    }

    private func sendNavigation(for button: Navigation) {
        let direction: Navigation = (button == .back) != isReversed ? .back : .forward
        sendShortcut(keyCode: direction.keyCode, flags: .maskCommand)
    }

    private func sendShortcut(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func sendSpaceShortcut(keyCode: CGKeyCode) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let controlDown = CGEvent(keyboardEventSource: source, virtualKey: 59, keyDown: true),
              let arrowDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let arrowUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false),
              let controlUp = CGEvent(keyboardEventSource: source, virtualKey: 59, keyDown: false) else {
            onDiagnostic?("Could not create Space shortcut")
            return
        }

        let arrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
        controlDown.flags = .maskControl
        arrowDown.flags = arrowFlags
        arrowUp.flags = arrowFlags
        controlUp.flags = []
        controlDown.post(tap: .cghidEventTap)
        arrowDown.post(tap: .cghidEventTap)
        arrowUp.post(tap: .cghidEventTap)
        controlUp.post(tap: .cghidEventTap)
        let direction = keyCode == 126 ? "Up" : (keyCode == 123 ? "Left" : "Right")
        onDiagnostic?("Posted Control-\(direction)")
    }
}

final class MouseController: NSObject {
    private let monitor = MouseButtonMonitor()
    var onStateChange: (() -> Void)?
    var isRunning: Bool { monitor.isRunning }
    var isReversed: Bool { monitor.isReversed }
    private(set) var diagnostic = "Checking mouse access…"
    private var permissionTimer: Timer?

    func start() {
        monitor.onStateChange = { [weak self] in self?.updateStatus() }
        monitor.onDiagnostic = { [weak self] message in
            self?.diagnostic = message
            self?.onStateChange?()
        }
        updateStatus()
        requestPermissionAndStart()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, !self.monitor.isRunning, AXIsProcessTrusted() else { return }
            self.monitor.start()
        }
    }

    func requestPermissionAndStart() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { monitor.start() }
        updateStatus()
    }

    private func updateStatus() {
        if monitor.isRunning {
            if diagnostic == "Checking mouse access…" { diagnostic = "Mouse buttons active" }
        } else if AXIsProcessTrusted() {
            diagnostic = "Mouse monitoring unavailable"
        } else {
            diagnostic = "Mouse input blocked; enable Mend access"
        }
        onStateChange?()
    }

    @objc func toggleReverse() {
        monitor.isReversed.toggle()
        UserDefaults.standard.set(monitor.isReversed, forKey: "reverseButtons")
        updateStatus()
    }

    @objc func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        requestPermissionAndStart()
    }

    func stop() {
        permissionTimer?.invalidate()
        monitor.stop()
    }
}
