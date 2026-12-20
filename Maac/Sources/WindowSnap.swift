import AppKit
import ApplicationServices

enum SnapZone: String {
    case leftHalf, rightHalf
    case leftTwoThirds, rightTwoThirds
    case leftThird, centerThird, rightThird
    case topLeft, topRight, bottomLeft, bottomRight

    func frame(in visible: CGRect) -> CGRect {
        let halfWidth = floor(visible.width / 2)
        let halfHeight = floor(visible.height / 2)
        let thirdWidth = floor(visible.width / 3)
        switch self {
        case .leftHalf:
            return CGRect(x: visible.minX, y: visible.minY, width: halfWidth, height: visible.height)
        case .rightHalf:
            return CGRect(x: visible.minX + halfWidth, y: visible.minY,
                          width: visible.width - halfWidth, height: visible.height)
        case .leftTwoThirds:
            return CGRect(x: visible.minX, y: visible.minY,
                          width: thirdWidth * 2, height: visible.height)
        case .rightTwoThirds:
            return CGRect(x: visible.minX + thirdWidth, y: visible.minY,
                          width: visible.width - thirdWidth, height: visible.height)
        case .leftThird:
            return CGRect(x: visible.minX, y: visible.minY,
                          width: thirdWidth, height: visible.height)
        case .centerThird:
            return CGRect(x: visible.minX + thirdWidth, y: visible.minY,
                          width: thirdWidth, height: visible.height)
        case .rightThird:
            return CGRect(x: visible.minX + thirdWidth * 2, y: visible.minY,
                          width: visible.width - thirdWidth * 2, height: visible.height)
        case .topLeft:
            return CGRect(x: visible.minX, y: visible.minY + halfHeight,
                          width: halfWidth, height: visible.height - halfHeight)
        case .topRight:
            return CGRect(x: visible.minX + halfWidth, y: visible.minY + halfHeight,
                          width: visible.width - halfWidth, height: visible.height - halfHeight)
        case .bottomLeft:
            return CGRect(x: visible.minX, y: visible.minY, width: halfWidth, height: halfHeight)
        case .bottomRight:
            return CGRect(x: visible.minX + halfWidth, y: visible.minY,
                          width: visible.width - halfWidth, height: halfHeight)
        }
    }
}

private enum SnapSide { case left, right }

private final class SnapSelectorView: NSView {
    static let rowHeight: CGFloat = 34
    static let labels = ["⅔", "½", "⅓", "⅓ center"]
    var selectedRow = 1 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = bounds.insetBy(dx: 2, dy: 2)
        NSColor.windowBackgroundColor.withAlphaComponent(0.94).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).stroke()
        for row in 0..<Self.labels.count {
            let rect = NSRect(x: 6, y: self.bounds.height - CGFloat(row + 1) * Self.rowHeight,
                              width: self.bounds.width - 12, height: Self.rowHeight)
            if row == selectedRow {
                NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 2), xRadius: 6, yRadius: 6).fill()
            }
            let text = Self.labels[row] as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: row == selectedRow ? .semibold : .regular),
                .foregroundColor: NSColor.labelColor
            ]
            let size = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2),
                      withAttributes: attributes)
        }
    }
}

private final class SnapSelector: NSPanel {
    private let selectorView = SnapSelectorView(frame: .zero)
    private(set) var side: SnapSide?
    private(set) var targetScreen: NSScreen?
    private let width: CGFloat = 112
    private var height: CGFloat { SnapSelectorView.rowHeight * CGFloat(SnapSelectorView.labels.count) }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = selectorView
    }

    func show(on screen: NSScreen, side: SnapSide, at point: CGPoint) {
        self.targetScreen = screen
        self.side = side
        let visible = screen.visibleFrame
        let x = side == .left ? screen.frame.minX + 8 : screen.frame.maxX - width - 8
        let desiredY = point.y - height + SnapSelectorView.rowHeight * 1.5
        let y = min(max(desiredY, visible.minY + 4), visible.maxY - height - 4)
        setFrame(CGRect(x: x, y: y, width: width, height: height), display: true)
        selectorView.selectedRow = 1
        orderFrontRegardless()
    }

    func zone(at point: CGPoint) -> SnapZone? {
        guard let side, frame.contains(point) else { return nil }
        let row = min(3, max(0, Int((frame.maxY - point.y) / SnapSelectorView.rowHeight)))
        selectorView.selectedRow = row
        switch (side, row) {
        case (.left, 0): return .leftTwoThirds
        case (.right, 0): return .rightTwoThirds
        case (.left, 1): return .leftHalf
        case (.right, 1): return .rightHalf
        case (.left, 2): return .leftThird
        case (.right, 2): return .rightThird
        default: return .centerThird
        }
    }

    func selectDefault() { selectorView.selectedRow = 1 }

    func hide() {
        side = nil
        targetScreen = nil
        orderOut(nil)
    }
}

private final class SnapPreview: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = NSView(frame: .zero)
        surface.wantsLayer = true
        surface.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.20).cgColor
        surface.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        surface.layer?.borderWidth = 2
        surface.layer?.cornerRadius = 12
        contentView = surface
    }

    func show(_ rect: CGRect) {
        setFrame(rect.insetBy(dx: 4, dy: 4), display: true)
        orderFrontRegardless()
    }
}

final class WindowSnapController {
    private struct Drag {
        let window: AXUIElement
        let startPoint: CGPoint
        let startWindowPosition: CGPoint
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var drag: Drag?
    private var selectedZone: SnapZone?
    private var selectedScreen: NSScreen?
    private let preview = SnapPreview()
    private let selector = SnapSelector()

    func start() {
        guard tap == nil else { return }
        let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseDragged.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<WindowSnapController>.fromOpaque(context).takeUnretainedValue()
                controller.handle(type, event: event)
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Diagnostics.log("SNAP event tap unavailable")
            return
        }
        tap = newTap
        let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        Diagnostics.log("SNAP listening")
    }

    func stop() {
        clear()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        source = nil
        tap = nil
    }

    private func handle(_ type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            clear()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        switch type {
        case .leftMouseDown:
            clear()
            guard let window = windowAt(event.location), let position = position(of: window),
                  size(of: window) != nil else { return }
            drag = Drag(window: window, startPoint: event.location, startWindowPosition: position)
        case .leftMouseDragged:
            guard let drag, let currentPosition = position(of: drag.window) else {
                clear()
                return
            }
            let moved = hypot(currentPosition.x - drag.startWindowPosition.x,
                              currentPosition.y - drag.startWindowPosition.y)
            let pointerMoved = hypot(event.location.x - drag.startPoint.x,
                                     event.location.y - drag.startPoint.y)
            guard moved >= 8, pointerMoved >= 16 else { clearSelection(); return }
            let point = appKitPoint(event.location)
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
                clearSelection()
                return
            }
            let zone: SnapZone
            if let corner = cornerZone(at: point, on: screen) {
                selector.hide()
                zone = corner
            } else if selector.targetScreen === screen, let choice = selector.zone(at: point) {
                zone = choice
            } else if let side = edgeSide(at: point, on: screen) {
                if selector.targetScreen !== screen || selector.side != side {
                    selector.show(on: screen, side: side, at: point)
                }
                if let choice = selector.zone(at: point) {
                    zone = choice
                } else {
                    selector.selectDefault()
                    zone = side == .left ? .leftHalf : .rightHalf
                }
            } else {
                clearSelection()
                return
            }
            if selectedZone != zone || selectedScreen !== screen {
                selectedZone = zone
                selectedScreen = screen
                preview.show(zone.frame(in: screen.visibleFrame))
            }
        case .leftMouseUp:
            let target = drag?.window
            let zone = selectedZone
            let screen = selectedScreen
            clear()
            if let target, let zone, let screen {
                let rect = zone.frame(in: screen.visibleFrame)
                // Let the application finish its native drag before setting the final frame.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.place(target, in: rect, zone: zone)
                }
            }
        default:
            break
        }
    }

    private func edgeSide(at point: CGPoint, on screen: NSScreen) -> SnapSide? {
        let frame = screen.frame
        let edge: CGFloat = 24
        if point.x <= frame.minX + edge { return .left }
        if point.x >= frame.maxX - edge { return .right }
        return nil
    }

    private func cornerZone(at point: CGPoint, on screen: NSScreen) -> SnapZone? {
        guard let side = edgeSide(at: point, on: screen) else { return nil }
        let frame = screen.frame
        let corner: CGFloat = 110
        if point.y >= frame.maxY - corner { return side == .left ? .topLeft : .topRight }
        if point.y <= frame.minY + corner { return side == .left ? .bottomLeft : .bottomRight }
        return nil
    }

    private func appKitPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    private func windowAt(_ point: CGPoint) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element) == .success else {
            return nil
        }
        for _ in 0..<12 {
            guard let current = element else { return nil }
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &role) == .success,
               (role as? String) == (kAXWindowRole as String) {
                var settable = DarwinBoolean(false)
                guard AXUIElementIsAttributeSettable(current, kAXPositionAttribute as CFString, &settable) == .success,
                      settable.boolValue else { return nil }
                return current
            }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let next = parent, CFGetTypeID(next) == AXUIElementGetTypeID() else { return nil }
            element = (next as! AXUIElement)
        }
        return nil
    }

    private func position(of window: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    private func size(of window: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private func place(_ window: AXUIElement, in rect: CGRect, zone: SnapZone) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        var position = CGPoint(x: rect.minX, y: top - rect.maxY)
        var size = rect.size
        guard let positionValue = AXValueCreate(.cgPoint, &position),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return }
        // Some apps constrain the first resize to the current display.
        _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        let move = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        let resize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        Diagnostics.log("SNAP zone=\(zone.rawValue) move=\(move.rawValue) resize=\(resize.rawValue)")
    }

    private func clearSelection() {
        selectedZone = nil
        selectedScreen = nil
        preview.orderOut(nil)
        selector.hide()
    }

    private func clear() {
        drag = nil
        clearSelection()
    }
}
