import AppKit
import ApplicationServices
import Carbon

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
    var selectedRow = 1 { didSet { if oldValue != selectedRow { needsDisplay = true } } }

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

// Pure geometry for adjacent resize. The operation never moves an unrelated window.
enum SnapResizeGeometry {
    static func neighbor(before old: CGRect, after new: CGRect, neighbor: CGRect,
                         gap: CGFloat, bounds: CGRect) -> CGRect? {
        let tolerance: CGFloat = 12
        let minSize: CGFloat = 140
        var result = neighbor
        let horizontalOverlap = min(old.maxY, neighbor.maxY) - max(old.minY, neighbor.minY)
        let verticalOverlap = min(old.maxX, neighbor.maxX) - max(old.minX, neighbor.minX)
        if horizontalOverlap > 50 && abs(old.maxX + gap - neighbor.minX) <= tolerance &&
            abs(new.minX - old.minX) < tolerance && abs(new.maxX - old.maxX) > 3 {
            result.origin.x = new.maxX + gap
            result.size.width = neighbor.maxX - result.minX
        } else if horizontalOverlap > 50 && abs(neighbor.maxX + gap - old.minX) <= tolerance &&
                    abs(new.maxX - old.maxX) < tolerance && abs(new.minX - old.minX) > 3 {
            result.size.width = new.minX - gap - neighbor.minX
        } else if verticalOverlap > 50 && abs(old.maxY + gap - neighbor.minY) <= tolerance &&
                    abs(new.minY - old.minY) < tolerance && abs(new.maxY - old.maxY) > 3 {
            result.origin.y = new.maxY + gap
            result.size.height = neighbor.maxY - result.minY
        } else if verticalOverlap > 50 && abs(neighbor.maxY + gap - old.minY) <= tolerance &&
                    abs(new.maxY - old.maxY) < tolerance && abs(new.minY - old.minY) > 3 {
            result.size.height = new.minY - gap - neighbor.minY
        } else { return nil }
        guard result.width >= minSize, result.height >= minSize, bounds.insetBy(dx: -1, dy: -1).contains(result) else { return nil }
        return result
    }
}

private final class SnapLayoutOverlay: NSPanel {
    private final class Canvas: NSView {
        var zones: [CGRect] = []
        override func draw(_ dirtyRect: NSRect) {
            for (index, rect) in zones.enumerated() {
                let box = NSBezierPath(roundedRect: rect.insetBy(dx: 3, dy: 3), xRadius: 12, yRadius: 12)
                NSColor.controlAccentColor.withAlphaComponent(0.10).setFill(); box.fill()
                NSColor.controlAccentColor.withAlphaComponent(0.65).setStroke(); box.lineWidth = 2; box.stroke()
                let label = "\(index + 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor.labelColor]
                let size = label.size(withAttributes: attrs)
                label.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
            }
        }
    }
    private let canvas = Canvas()
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        backgroundColor = .clear; isOpaque = false; hasShadow = false; ignoresMouseEvents = true
        level = .floating; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = canvas
    }
    func show(_ zones: [CGRect], in frame: CGRect) {
        canvas.zones = zones.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        setFrame(frame, display: true); canvas.needsDisplay = true
        if !isVisible { orderFrontRegardless() }
    }
}

/// A window identity from the public WindowServer metadata API. This holds
/// no AppKit objects or AXUIElements. The original Quartz frame is captured
/// before the user's drag, and the window ID allows a later bounded AX lookup.
struct SnapWindowSnapshot: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect
    let layer: Int
    let alpha: Double
    let onScreen: Bool
    var systemCursor = false

    var visible: Bool {
        onScreen && alpha.isFinite && alpha > 0.01 && id != kCGNullWindowID && pid > 0 &&
            !bounds.isEmpty && bounds.minX.isFinite && bounds.minY.isFinite && bounds.width.isFinite && bounds.height.isFinite
    }
    func appKitFrame(top: CGFloat) -> CGRect {
        CGRect(x: bounds.minX, y: top - bounds.maxY, width: bounds.width, height: bounds.height)
    }
}

/// Immutable Quartz-coordinate display geometry, prepared on the main thread.
struct SnapCaptureDisplay {
    let bounds: CGRect
    let workArea: CGRect

    init(bounds: CGRect, workArea: CGRect) {
        self.bounds = bounds; self.workArea = workArea
    }
    init(frame: CGRect, visibleFrame: CGRect, top: CGFloat) {
        bounds = CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
        workArea = CGRect(x: visibleFrame.minX, y: top - visibleFrame.maxY,
                          width: visibleFrame.width, height: visibleFrame.height)
    }
}

enum SnapWindowLookupGeometry {
    private static let dockBackingLayer = Int(CGWindowLevelForKey(.dockWindow))
    private static let cursorLayer = Int(CGWindowLevelForKey(.cursorWindow))

    /// macOS can publish a full-display Dock backing surface with alpha=1,
    /// even while it accepts no clicks in the usable desktop. Ignore ONLY that
    /// exact surface from the real Dock process and only inside the work area.
    /// A real Dock strip, Mission Control/system popup, Mend panel, or unrelated
    /// window still blocks lookup. Actual AX movement is validated later.
    static func candidate<S:Sequence>(
        at point: CGPoint, frontToBack windows: S, ownPID: pid_t,
        displays: [SnapCaptureDisplay] = [],
        isDockProcess: (pid_t) -> Bool = { _ in false },
        diagnostic: ((String) -> Void)? = nil
    ) -> SnapWindowSnapshot? where S.Element == SnapWindowSnapshot {
        var skipped = 0, cursorSkipped = 0
        for window in windows where window.visible && window.bounds.contains(point) {
            // WindowServer publishes hardware cursor sprites as opaque windows.
            // They cannot receive clicks; skipping them is not skipping popups.
            if window.pid != ownPID, window.layer == cursorLayer, window.systemCursor,
               window.bounds.width <= 256, window.bounds.height <= 256 { cursorSkipped += 1; continue }
            if window.pid != ownPID, window.layer == dockBackingLayer,
               displays.contains(where: {
                   $0.workArea.contains(point) &&
                   abs($0.bounds.minX - window.bounds.minX) <= 1 &&
                   abs($0.bounds.minY - window.bounds.minY) <= 1 &&
                   abs($0.bounds.width - window.bounds.width) <= 1 &&
                   abs($0.bounds.height - window.bounds.height) <= 1
               }), isDockProcess(window.pid) { skipped += 1; continue }
            let eligible = window.pid != ownPID && window.layer == 0
            diagnostic?("candidate=\(eligible ? "yes" : "blocked") layer=\(window.layer) own=\(window.pid == ownPID) dockBackingSkipped=\(skipped) cursorSkipped=\(cursorSkipped)")
            return eligible ? window : nil
        }
        diagnostic?("candidate=none dockBackingSkipped=\(skipped) cursorSkipped=\(cursorSkipped)")
        return nil
    }
    static func current(for original: SnapWindowSnapshot, in windows: [SnapWindowSnapshot], ownPID: pid_t) -> SnapWindowSnapshot? {
        windows.first { $0.id == original.id && $0.pid == original.pid && $0.pid != ownPID && $0.visible && $0.layer == 0 }
    }
    static func matchingIndices(frames: [CGRect], against candidates: [CGRect], tolerance: CGFloat = 3) -> [Int] {
        frames.indices.filter { i in candidates.contains { target in
            let frame = frames[i]
            return abs(frame.minX - target.minX) <= tolerance && abs(frame.minY - target.minY) <= tolerance &&
                abs(frame.width - target.width) <= tolerance && abs(frame.height - target.height) <= tolerance
        } }
    }
    // The AX and WindowServer samples are taken at different times during
    // native dragging. The exact same ID/PID must remain present, and the AX
    // candidate must share dimensions and lie on the bounded sampled motion
    // corridor. This is a preview-only heuristic; actual mutation requires a
    // fresh, settled and unambiguous exact geometry match after mouse-up.
    static func matchingMovingIndices(frames:[CGRect],before:CGRect,after:CGRect,tolerance:CGFloat=5)->[Int] {
        let dx=after.minX-before.minX,dy=after.minY-before.minY
        let travel=hypot(dx,dy)
        guard travel.isFinite,travel>=tolerance,
              abs(before.width-after.width)<=tolerance,abs(before.height-after.height)<=tolerance else{return []}
        return frames.indices.filter{ index in
            let frame=frames[index]
            guard abs(frame.width-before.width)<=tolerance,abs(frame.height-before.height)<=tolerance else{return false}
            let x=frame.minX-before.minX,y=frame.minY-before.minY
            let projection=(x*dx+y*dy)/(travel*travel)
            guard projection>=(-tolerance/travel),projection<=1+tolerance/travel else{return false}
            return hypot(x-projection*dx,y-projection*dy)<=tolerance
        }
    }
    static func framesAgree(_ a:CGRect,_ b:CGRect,tolerance:CGFloat=5)->Bool {
        abs(a.minX-b.minX)<=tolerance && abs(a.minY-b.minY)<=tolerance &&
        abs(a.width-b.width)<=tolerance && abs(a.height-b.height)<=tolerance
    }
    enum IdentityPhase:Equatable {case preview,settled}
    static func identityMatches(frames:[CGRect],samples:[CGRect],phase:IdentityPhase)->[Int] {
        guard let before=samples.first,let after=samples.last else{return []}
        switch phase {
        case .settled:
            // No motion corridor at release. The identified Quartz window must
            // have settled and the AX window must agree with the current frame.
            guard framesAgree(before,after,tolerance:3) else{return []}
            return frames.indices.filter{framesAgree(frames[$0],after)}
        case .preview:
            let exact=matchingIndices(frames:frames,against:samples,tolerance:5)
            let moving=zip(samples,samples.dropFirst()).flatMap{
                matchingMovingIndices(frames:frames,before:$0.0,after:$0.1)
            }
            return Array(Set(exact+moving)).sorted()
        }
    }
    static func uniqueIdentity(frames:[CGRect],samples:[CGRect],phase:IdentityPhase)->Int? {
        let matches=identityMatches(frames:frames,samples:samples,phase:phase)
        return matches.count==1 ? matches.first:nil
    }
    static func mayResolve(attempts:Int,edgeRelevant:Bool)->Bool {
        attempts < (edgeRelevant ? 4:2)
    }
    static func shouldResolve(start: CGPoint, point: CGPoint) -> Bool {
        hypot(point.x - start.x, point.y - start.y) >= 16
    }
    // Physical display edges may lie outside the visible work area (Dock,
    // menu bar). For an assigned layout, project only edge hits onto that area.
    static func layoutEdgePoint(_ point: CGPoint, visibleFrame: CGRect) -> CGPoint {
        guard visibleFrame.width > 2, visibleFrame.height > 2 else { return point }
        return CGPoint(x: min(max(point.x, visibleFrame.minX + 0.5), visibleFrame.maxX - 0.5),
                       y: min(max(point.y, visibleFrame.minY + 0.5), visibleFrame.maxY - 0.5))
    }
    static func movedWithoutResizing(before: CGRect, after: CGRect) -> Bool {
        hypot(after.minX - before.minX, after.minY - before.minY) >= 8 &&
            abs(after.width - before.width) <= 4 && abs(after.height - before.height) <= 4
    }
    static func shouldProbePosition(point:CGPoint,screenFrame:CGRect?,activation:SnapActivation,
                                    modifierHeld:Bool,existingOverlay:Bool)->Bool {
        if existingOverlay{return true}
        guard let screenFrame,screenFrame.contains(point) else{return false}
        if activation != .edge,modifierHeld{return true}
        return activation != .modifier && (point.x<=screenFrame.minX+24 || point.x>=screenFrame.maxX-24)
    }
}

/// Geometry only; independent of Accessibility and Screen Recording. Never
/// read window contents, ask AX to hit-test a point, or inspect a local view.
enum SnapQuartzWindows {
    static let ownPID = ProcessInfo.processInfo.processIdentifier
    private static func snapshot(_ row:[String:Any], options:CGWindowListOption)->SnapWindowSnapshot? {
        guard let windowID=(row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let pid=(row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
              let layer=(row[kCGWindowLayer as String] as? NSNumber)?.intValue,
              let bounds=row[kCGWindowBounds as String] as? [String:Any],
              let rect=CGRect(dictionaryRepresentation:bounds as CFDictionary) else{return nil}
        return SnapWindowSnapshot(id:windowID,pid:pid,bounds:rect,layer:layer,
            alpha:(row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
            onScreen:(row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? options.contains(.optionOnScreenOnly),
            systemCursor:layer == Int(CGWindowLevelForKey(.cursorWindow)) && (row[kCGWindowOwnerName as String] as? String) == "Window Server")
    }
    static func snapshots(options: CGWindowListOption, relativeTo id: CGWindowID) -> [SnapWindowSnapshot] {
        guard let info=CGWindowListCopyWindowInfo(options,id) as? [[String:Any]] else{return []}
        return info.compactMap{snapshot($0,options:options)}
    }
    static func candidate(at point: CGPoint, displays: [SnapCaptureDisplay], diagnostic: ((String) -> Void)? = nil) -> SnapWindowSnapshot? {
        let options:CGWindowListOption=[.optionOnScreenOnly,.excludeDesktopElements]
        guard let info=CGWindowListCopyWindowInfo(options,kCGNullWindowID) as? [[String:Any]] else{diagnostic?("Quartz list unavailable");return nil}
        // Bundle identity is checked only if a potential full-screen Dock backing
        // surface was encountered. No polling, AX hit-test, or app enumeration.
        return SnapWindowLookupGeometry.candidate(at:point,
            frontToBack:info.lazy.compactMap{snapshot($0,options:options)},
            ownPID:ownPID, displays:displays,
            isDockProcess:{ NSRunningApplication(processIdentifier:$0)?.bundleIdentifier == "com.apple.dock" }, diagnostic:diagnostic)
    }
    static func current(for original: SnapWindowSnapshot) -> SnapWindowSnapshot? {
        SnapWindowLookupGeometry.current(for: original, in: snapshots(options: .optionIncludingWindow, relativeTo: original.id), ownPID: ownPID)
    }
}

private struct SnapWindowRecord {
    let element: AXUIElement
    let frame: CGRect
    let title: String
}

private enum SnapAX {
    private static func foreign(_ element: AXUIElement) -> Bool {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && pid > 0 && pid != SnapQuartzWindows.ownPID
    }
    static func attribute(_ window: AXUIElement, _ key: String) -> CFTypeRef? {
        guard foreign(window) else { return nil }
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(window, key as CFString, &result) == .success ? result : nil
    }
    static func prepare(_ element: AXUIElement) {
        guard foreign(element) else { return }
        AXUIElementSetMessagingTimeout(element, 0.15)
    }
    static func isEligible(_ element: AXUIElement) -> Bool {
        guard attribute(element, kAXRoleAttribute as String) as? String == kAXWindowRole as String else { return false }
        if attribute(element, kAXMinimizedAttribute as String) as? Bool == true ||
            attribute(element, "AXFullScreen") as? Bool == true { return false }
        if let subrole = attribute(element, kAXSubroleAttribute as String) as? String, subrole != kAXStandardWindowSubrole as String { return false }
        var position = DarwinBoolean(false), size = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXPositionAttribute as CFString, &position) == .success && position.boolValue &&
            AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &size) == .success && size.boolValue
    }
    static func frame(_ window: AXUIElement, top: CGFloat) -> CGRect? {
        guard let p = attribute(window, kAXPositionAttribute as String), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attribute(window, kAXSizeAttribute as String), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0,
              [point.x, point.y, size.width, size.height].allSatisfy(\.isFinite) else { return nil }
        return CGRect(x: point.x, y: top - point.y - size.height, width: size.width, height: size.height)
    }
    /// Called only after pointer travel. Resolve the SAME foreign window, by
    /// stable Quartz window ID/PID plus uniquely matching AX window geometry.
    /// A window may have moved or resized since mouseDown, so refresh its bounds
    /// before and after bounded AX enumeration. Ambiguity fails closed; do not
    /// guess a window from the current pointer or use system-wide AX hit-testing.
    static func resolve(_ original:SnapWindowSnapshot,top:CGFloat,
                        phase:SnapWindowLookupGeometry.IdentityPhase = .preview,
                        diagnostic:((String)->Void)?=nil,stillCurrent:()->Bool)->SnapWindowRecord? {
        guard original.pid>0,original.pid != SnapQuartzWindows.ownPID,stillCurrent() else{
            diagnostic?("invalid owner or stale gesture");return nil
        }
        guard let current=SnapQuartzWindows.current(for:original) else{
            diagnostic?("original Quartz window unavailable");return nil
        }
        let app=AXUIElementCreateApplication(original.pid)
        prepare(app)
        guard stillCurrent(),let windows=attribute(app,kAXWindowsAttribute as String) as? [AXUIElement] else{
            diagnostic?("AXWindows unavailable or stale gesture");return nil
        }
        guard !windows.isEmpty,windows.count<=30 else{
            diagnostic?("AX window count=\(windows.count) outside bounds");return nil
        }
        let deadline=ProcessInfo.processInfo.systemUptime+0.45
        var elements:[AXUIElement]=[],frames:[CGRect]=[]
        for window in windows {
            guard stillCurrent(),ProcessInfo.processInfo.systemUptime<deadline else{
                diagnostic?("AX geometry enumeration deadline/cancelled frames=\(frames.count)/\(windows.count)");return nil
            }
            var owner:pid_t=0
            guard foreign(window),AXUIElementGetPid(window,&owner) == .success,owner==original.pid else{
                diagnostic?("AX owner mismatch");return nil
            }
            prepare(window)
            if let rect=frame(window,top:top){elements.append(window);frames.append(rect)}
        }
        guard stillCurrent(),let refreshed=SnapQuartzWindows.current(for:original) else{
            diagnostic?("Quartz refresh unavailable or stale");return nil
        }
        var geometry=[current.appKitFrame(top:top),refreshed.appKitFrame(top:top)]
        var matches=SnapWindowLookupGeometry.identityMatches(frames:frames,samples:geometry,phase:phase)
        // One fresh WindowServer observation can bracket an AX position that
        // was newer than Quartz's first response. Only the active drag worker
        // sleeps, never the main/input thread. Never broaden settled matching.
        if phase == .preview,matches.isEmpty,stillCurrent(),ProcessInfo.processInfo.systemUptime+0.02<deadline {
            Thread.sleep(forTimeInterval:0.016)
            if stillCurrent(),let extra=SnapQuartzWindows.current(for:original){
                geometry.append(extra.appKitFrame(top:top))
                matches=SnapWindowLookupGeometry.identityMatches(frames:frames,samples:geometry,phase:phase)
            }
        }
        if matches.count != 1 {
            diagnostic?("AX identity \(matches.isEmpty ? "geometry mismatch" : "ambiguous") phase=\(phase) quartzSamples=\(geometry) axFrames=\(frames)")
            diagnostic?("AX windows=\(windows.count) frames=\(frames.count) matches=\(matches.count) eligible=0 current=\(stillCurrent())")
            return nil
        }
        guard let index=matches.first,stillCurrent(),ProcessInfo.processInfo.systemUptime<deadline,
              isEligible(elements[index]) else{
            diagnostic?("AX identity ineligible/cancelled phase=\(phase)");return nil
        }
        if phase == .settled {
            // Validate again after AX eligibility checks. A later-window or
            // moved-window result is never trusted just because its title/PID matches.
            guard stillCurrent(),let latest=SnapQuartzWindows.current(for:original),
                  let axFrame=frame(elements[index],top:top),
                  SnapWindowLookupGeometry.framesAgree(latest.appKitFrame(top:top),axFrame),
                  SnapWindowLookupGeometry.framesAgree(geometry.last!,latest.appKitFrame(top:top),tolerance:3) else{
                diagnostic?("settled identity changed during validation");return nil
            }
        }
        diagnostic?("AX windows=\(windows.count) frames=\(frames.count) matches=1 eligible=1 phase=\(phase) current=\(stillCurrent())")
        guard stillCurrent() else{return nil}
        return SnapWindowRecord(element:elements[index],frame:original.appKitFrame(top:top),title:"")
    }
    static func resolveAfterRelease(_ original:SnapWindowSnapshot,top:CGFloat,diagnostic:((String)->Void)?,
                                    stillCurrent:()->Bool)->SnapWindowRecord? {
        for attempt in 1...2 {
            guard stillCurrent() else{return nil}
            if attempt>1{Thread.sleep(forTimeInterval:0.08)}
            guard stillCurrent() else{return nil}
            if let record=resolve(original,top:top,phase:.settled,diagnostic:{diagnostic?("attempt=\(attempt) \($0)")},stillCurrent:stillCurrent){
                return record
            }
        }
        return nil
    }
    static func focused(pid: pid_t, top: CGFloat) -> SnapWindowRecord? {
        guard pid > 0, pid != SnapQuartzWindows.ownPID else { return nil }
        let app = AXUIElementCreateApplication(pid); prepare(app)
        guard let element = attribute(app, kAXFocusedWindowAttribute as String), CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        let window = element as! AXUIElement; prepare(window)
        guard isEligible(window), let rect = frame(window, top: top) else { return nil }
        return .init(element: window, frame: rect, title: "")
    }
    static func windows(_ apps: [(pid_t, String)], top: CGFloat, budget: TimeInterval = 1.0) -> [SnapWindowRecord] {
        let deadline = ProcessInfo.processInfo.systemUptime + budget
        var found: [SnapWindowRecord] = []
        for (pid, name) in apps.prefix(30) where pid > 0 && pid != SnapQuartzWindows.ownPID {
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            let app = AXUIElementCreateApplication(pid); prepare(app)
            let windows = attribute(app, kAXWindowsAttribute as String) as? [AXUIElement] ?? []
            for window in windows.prefix(10) {
                guard ProcessInfo.processInfo.systemUptime < deadline, found.count < 24 else { return found }
                prepare(window)
                guard isEligible(window), let rect = frame(window, top: top) else { continue }
                let title = attribute(window, kAXTitleAttribute as String) as? String ?? ""
                found.append(.init(element: window, frame: rect, title: title.isEmpty ? name : "\(name) · \(title)"))
            }
        }
        return found
    }
    static func place(_ window: AXUIElement, rect: CGRect, top: CGFloat) -> Bool {
        prepare(window)
        guard isEligible(window), rect.width >= 100, rect.height >= 100 else { return false }
        var position = CGPoint(x: rect.minX, y: top - rect.maxY), size = rect.size
        guard let positionValue = AXValueCreate(.cgPoint, &position), let sizeValue = AXValueCreate(.cgSize, &size) else { return false }
        let before = frame(window, top: top)
        // Avoid an unnecessary initial resize unless crossing a display.
        if let before, abs(before.midX - rect.midX) > 800 {
            _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        let move = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        let resize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        Diagnostics.log("SNAPTRACE AX place moveStatus=\(move.rawValue) resizeStatus=\(resize.rawValue)")
        if move == .success && resize == .success { return true }
        return false
    }
}

final class SnapOperationGate {
    private let lock = NSLock()
    private var epoch: UInt64 = 0
    func set(_ value: UInt64) { lock.lock(); epoch = value; lock.unlock() }
    func allows(_ value: UInt64) -> Bool { lock.lock(); defer { lock.unlock() }; return epoch == value }
}

final class WindowSnapController: NSObject {
    private struct Drag {
        let record: SnapWindowRecord
        let startPoint: CGPoint
    }
    private struct Target {
        let rect: CGRect
        let screen: NSScreen
        let companions: [CGRect]
    }
    private let queue = DispatchQueue(label: "mend.window-snap.ax", qos: .userInitiated)
    private let captureQueue = DispatchQueue(label: "mend.window-snap.quartz", qos: .userInitiated)
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pickerPaused = false
    private var screenObserver:NSObjectProtocol?
    private var spaceObserver:NSObjectProtocol?
    private var displayScreens:[NSScreen]=[]
    private var captureDisplays:[SnapCaptureDisplay]=[]
    private var displayIDs:[ObjectIdentifier:String]=[:]
    private var primaryTop:CGFloat=0
    private var shortcutHandler: EventHandlerRef?
    private var shortcutObserver: NSObjectProtocol?
    private var registeredShortcuts: [UInt32: (EventHotKeyRef, SnapShortcut)] = [:]
    private var attemptedChords: Set<MendShortcutChord> = []
    private var shortcutErrors: [String: String] = [:]
    private var nextShortcutID: UInt32 = 0
    static let shortcutStatusChanged = Notification.Name("MendWindowSnapShortcutStatus")
    private static let shortcutSignature: OSType = 0x4D534E50
    private func chord(_ shortcut: SnapShortcut) -> MendShortcutChord {
        MendShortcutChord(keyCode: shortcut.keyCode, flags: shortcut.modifier.flags)
    }
    private func publishShortcuts() {
        var chords = isEnabled ? settings.shortcuts.map(chord) : []
        if isEnabled && settings.activation != .edge {
            chords.append(MendShortcutChord(modifierOnly: settings.modifier.flags))
        }
        MendShortcutRegistry.shared.replace(owner: .windowSnap, chords: chords)
    }
    private func installShortcutHandler() {
        if shortcutObserver == nil {
            shortcutObserver = NotificationCenter.default.addObserver(forName: MendShortcutRegistry.didChange, object: MendShortcutRegistry.shared, queue: .main) { [weak self] _ in
                self?.reconcileShortcuts()
            }
        }
        guard shortcutHandler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identity = EventHotKeyID(signature: 0, id: 0)
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &identity) == noErr,
                  identity.signature == WindowSnapController.shortcutSignature else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<WindowSnapController>.fromOpaque(context).takeUnretainedValue()
            let id = identity.id
            DispatchQueue.main.async { [weak controller] in controller?.activateShortcut(id) }
            return noErr
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &type,
                                          Unmanaged.passUnretained(self).toOpaque(), &shortcutHandler)
        if status != noErr { Diagnostics.log("SNAP Carbon handler unavailable: \(status)") }
    }
    private func unregisterShortcuts() {
        for (ref, _) in registeredShortcuts.values { UnregisterEventHotKey(ref) }
        registeredShortcuts.removeAll(); attemptedChords.removeAll(); shortcutErrors.removeAll()
    }
    private func reconcileShortcuts() {
        guard isEnabled, !pickerPaused, AXIsProcessTrusted() else { unregisterShortcuts(); return }
        let eligible = settings.shortcuts.filter { MendShortcutRegistry.shared.canActivate(owner: .windowSnap, chord: chord($0)) }
        for (id, pair) in Array(registeredShortcuts) where !eligible.contains(pair.1) {
            UnregisterEventHotKey(pair.0); registeredShortcuts.removeValue(forKey: id)
            attemptedChords.remove(chord(pair.1))
        }
        attemptedChords.formIntersection(Set(eligible.map(chord)))
        var errors: [String: String] = [:]
        for shortcut in eligible {
            let value = chord(shortcut)
            if registeredShortcuts.values.contains(where: { $0.1 == shortcut }) { continue }
            if attemptedChords.contains(value) {
                if let error = shortcutErrors[shortcut.id] { errors[shortcut.id] = error }
                continue
            }
            attemptedChords.insert(value)
            guard shortcutHandler != nil else { errors[shortcut.id] = "macOS shortcut support is unavailable."; continue }
            nextShortcutID &+= 1
            if nextShortcutID == 0 { nextShortcutID = 1 }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(shortcut.keyCode), value.carbonModifiers,
                EventHotKeyID(signature: Self.shortcutSignature, id: nextShortcutID), GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { registeredShortcuts[nextShortcutID] = (ref, shortcut) }
            else { errors[shortcut.id] = "Reserved by macOS or another app. Choose different keys." }
        }
        shortcutErrors = errors
        NotificationCenter.default.post(name: Self.shortcutStatusChanged, object: nil)
    }
    func shortcutStatus(_ shortcut: SnapShortcut) -> String? {
        if let owner = MendShortcutRegistry.shared.conflict(owner: .windowSnap, chord: chord(shortcut)) {
            return "Already used by \(owner.displayName)."
        }
        return shortcutErrors[shortcut.id]
    }
    private func activateShortcut(_ id: UInt32) {
        guard isEnabled, !pickerPaused, AXIsProcessTrusted(), let shortcut = registeredShortcuts[id]?.1,
              settings.shortcuts.contains(shortcut),
              MendShortcutRegistry.shared.notifyKeyedActivation(owner: .windowSnap, chord: chord(shortcut)) else { return }
        performAction(shortcut.action)
    }
    // B49: retain bounded gesture diagnostics, without the extra event taps,
    // global AppKit monitor or periodic summary timers used by B48.
    private var traceActive = false
    private var traceToken: UInt64 = 0
    private var captureReason = "not started"
    private var gestureDragEvents = 0
    private var positionResult = "not probed"
    private func startTrace() {
        stopTrace()
        traceActive = true; traceToken &+= 1
        let token = traceToken
        Diagnostics.log("SNAPTRACE start AX=\(AXIsProcessTrusted()) listenAccess=\(CGPreflightListenEventAccess()) activation=\(settings.activation.rawValue) screens=\(displayScreens.map{$0.frame}) workAreas=\(displayScreens.map{$0.visibleFrame})")
        DispatchQueue.main.asyncAfter(deadline:.now()+180){[weak self] in
            guard let self, self.traceToken == token else { return }
            self.stopTrace()
        }
    }
    private func stopTrace() { traceActive=false;traceToken &+= 1 }

    private var drag: Drag?
    private var mouseDown = false
    private var generation: UInt64 = 0
    private let gate = SnapOperationGate()
    private var captureBusy = false
    private var capturedWindow: SnapWindowSnapshot?
    private var mouseDownPoint: CGPoint?
    private var lookupBusy = false
    private var lookupAttempts = 0
    private var nextLookupAt:TimeInterval=0
    private var lookupRetryWork:DispatchWorkItem?
    private var positionBusy = false
    private var pendingPoint: CGPoint?
    private var pendingFlags: CGEventFlags = []
    private var lastProbe: TimeInterval = 0
    private var selected: Target?
    private var shownLayoutKey: String?
    private var undoRecords: [[SnapWindowRecord]] = []
    private var preview:SnapPreview?
    private var selector:SnapSelector?
    private var layoutOverlay:SnapLayoutOverlay?
    private func previewPanel()->SnapPreview{if let preview{return preview};let value=SnapPreview();preview=value;return value}
    private func selectorPanel()->SnapSelector{if let selector{return selector};let value=SnapSelector();selector=value;return value}
    private func zonePanel()->SnapLayoutOverlay{if let layoutOverlay{return layoutOverlay};let value=SnapLayoutOverlay();layoutOverlay=value;return value}
    private var assistPanel: NSPanel?
    private var assistActions: [() -> Void] = []
    private(set) var settings = WindowSnapPreferences.load()

    private(set) var isEnabled = UserDefaults.standard.object(forKey: "mend.windowSnap.enabled") as? Bool ?? true
    func updateSettings(_ value: SnapSettings) {
        var validated = value; validated.normalize()
        guard validated != settings else{return}
        settings = validated
        WindowSnapPreferences.save(validated)
        clear()
        unregisterShortcuts()
        publishShortcuts()
        if isEnabled { start() }
    }
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "mend.windowSnap.enabled")
        if enabled { start() } else { stop(); MendShortcutRegistry.shared.clear(owner: .windowSnap) }
    }
    func start() {
        guard isEnabled,!pickerPaused else { return }
        if screenObserver==nil{installDisplayObservation()}
        publishShortcuts()
        installShortcutHandler()
        reconcileShortcuts()
        guard !pickerPaused, tap == nil, AXIsProcessTrusted() else { return }
        let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseDragged.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<WindowSnapController>.fromOpaque(context).takeUnretainedValue()
                controller.handle(type, event: event)
                return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { Diagnostics.log("SNAP event tap unavailable"); return }
        tap = newTap
        let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        Diagnostics.log("SNAP listening")
        startTrace()
    }
    func stop() {
        stopTrace()
        clear(); dismissAssist(); unregisterShortcuts()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        source=nil;tap=nil
        if let shortcutObserver{NotificationCenter.default.removeObserver(shortcutObserver);self.shortcutObserver=nil}
        if let shortcutHandler{RemoveEventHandler(shortcutHandler);self.shortcutHandler=nil}
        if let screenObserver{NotificationCenter.default.removeObserver(screenObserver);self.screenObserver=nil}
        if let spaceObserver{NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver);self.spaceObserver=nil}
        displayScreens=[];captureDisplays=[];displayIDs=[:];primaryTop=0
        // Explicit teardown of the on-demand overlay panels. Close after the
        // current event callback, so no SwiftUI/AppKit view is torn down mid-click.
        let retiring=[preview as NSPanel?,selector as NSPanel?,layoutOverlay as NSPanel?].compactMap{$0}
        preview=nil;selector=nil;layoutOverlay=nil
        DispatchQueue.main.async{for panel in retiring{panel.isReleasedWhenClosed=false;panel.contentView=nil;panel.close()}}
    }
    func setPickerPaused(_ paused: Bool) {
        guard pickerPaused != paused else { return }
        pickerPaused = paused
        if paused { stop() } else { start() }
    }
    private func installDisplayObservation(){
        refreshDisplayTopology()
        screenObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in self?.refreshDisplayTopology()}
        spaceObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main){[weak self] _ in self?.refreshDisplayTopology()}
    }
    private func refreshDisplayTopology(){
        displayScreens=NSScreen.screens
        primaryTop=displayScreens.first?.frame.maxY ?? 0
        captureDisplays=displayScreens.map { SnapCaptureDisplay(frame:$0.frame, visibleFrame:$0.visibleFrame, top:primaryTop) }
        displayIDs=Dictionary(uniqueKeysWithValues:displayScreens.map{(ObjectIdentifier($0),SnapSettings.displayID($0))})
    }
    private var top: CGFloat { displayScreens.isEmpty ? (NSScreen.screens.first?.frame.maxY ?? 0):primaryTop }
    private func appKitPoint(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: top - point.y) }
    private func eligibleApps() -> [(pid_t, String)] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isHidden && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }.map { ($0.processIdentifier, $0.localizedName ?? "App") }
    }
    private func handle(_ type: CGEventType, event: CGEvent) {
        guard !pickerPaused else { return }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Diagnostics.log("SNAPTRACE tail disabled type=\(type.rawValue)")
            clear()
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        // No AX calls in the input callback. The serial worker uses a short timeout
        // and never queues repeated position probes.
        switch type {
        case .leftMouseDown:
            clear()
            mouseDown = true
            let point = event.location
            if let panel = assistPanel, panel.frame.contains(appKitPoint(point)) { captureReason="assist panel";return }
            dismissAssist()
            mouseDownPoint = point
            let serial = generation, gate = self.gate, displays = captureDisplays
            guard !captureBusy else { captureReason="capture worker busy";return }
            captureBusy = true;captureReason="waiting for Quartz"
            // Capture immutable WindowServer metadata quickly on a separate
            // worker. A click must NEVER enter a local AppKit/AX hit test.
            captureQueue.async { [weak self] in
                var reason="stale gesture before capture"
                let snapshot = gate.allows(serial) ? SnapQuartzWindows.candidate(at: point, displays: displays, diagnostic:{reason=$0}) : nil
                let resultReason=reason
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.captureBusy = false
                    guard self.generation == serial, self.mouseDown, !self.pickerPaused, self.isEnabled else { return }
                    self.captureReason=resultReason
                    guard let snapshot else { return }
                    // Confirm this is a regular, live foreign application on
                    // the UI thread, not a system dialog or Mend's own process.
                    guard NSRunningApplication(processIdentifier: snapshot.pid)?.activationPolicy == .regular else {
                        self.captureReason += " nonregular process";return
                    }
                    self.capturedWindow = snapshot
                    self.probeIfNeeded()
                }
            }
        case .leftMouseDragged:
            if traceActive {
                gestureDragEvents += 1
                if gestureDragEvents==1 { Diagnostics.log("SNAPTRACE drag first gesture=\(generation) down=\(mouseDown) capture=\(captureReason)") }
            }
            guard mouseDown else { return }
            pendingPoint = event.location; pendingFlags = event.flags
            probeIfNeeded()
        case .leftMouseUp:
            // Release may arrive before the last throttled AX probe. Recompute
            // the target from the final pointer, then validate the exact dragged
            // window on the worker; never snap a mere click or resize.
            let current = drag, original = capturedWindow, settings = self.settings
            let travelled = mouseDownPoint.map { SnapWindowLookupGeometry.shouldResolve(start: $0, point: event.location) } ?? false
            let point = appKitPoint(event.location)
            let relevant = mouseDown && travelled && selectionCouldBeRelevant(at: point, flags: event.flags)
            if relevant, (current != nil || original != nil) {
                select(at: point, flags: event.flags)
            } else { clearSelection() }
            let target = selected
            if traceActive && (gestureDragEvents>0 || travelled) {
                let screen=displayScreens.first(where:{$0.frame.contains(point)})
                Diagnostics.log("SNAPTRACE release gesture=\(generation) dragEvents=\(gestureDragEvents) down=\(mouseDown) travelled=\(travelled) end=\(point) screen=\(String(describing:screen?.frame)) relevant=\(relevant) capture=\(captureReason) captured=\(original != nil) resolved=\(current != nil) attempts=\(lookupAttempts) position=\(positionResult) target=\(target != nil)")
            }
            if relevant {
                Diagnostics.log("SNAP release captured=\(original != nil) resolved=\(current != nil) target=\(target != nil)")
            }
            clear()
            let serial = generation, top = self.top, gate = self.gate
            if let target,travelled,let original {
                queue.asyncAfter(deadline:.now()+0.06){[weak self] in
                    guard gate.allows(serial) else{return}
                    let record=SnapAX.resolveAfterRelease(original,top:top,diagnostic:{
                        Diagnostics.log("SNAPTRACE release AX gesture=\(serial) \($0)")
                    }){gate.allows(serial)}
                    guard gate.allows(serial) else{return}
                    guard let record else{Diagnostics.log("SNAP release rejected: settled AX identity unresolved");return}
                    guard let finalFrame=SnapAX.frame(record.element,top:top),
                          let finalQuartz=SnapQuartzWindows.current(for:original),
                          SnapWindowLookupGeometry.framesAgree(finalFrame,finalQuartz.appKitFrame(top:top)) else{
                        Diagnostics.log("SNAP release rejected: exact window changed after settled lookup");return
                    }
                    guard SnapWindowLookupGeometry.movedWithoutResizing(before:record.frame,after:finalFrame) else{
                        Diagnostics.log("SNAP release rejected: no movement or window resized");return
                    }
                    DispatchQueue.main.async{
                        guard let self,self.generation==serial,self.isEnabled,!self.pickerPaused else{return}
                        self.apply(record,to:target,origin:record.frame,serial:serial)
                    }
                }
            }else if current != nil,settings.synchronizedResize,let original {
                let screenFrames=displayScreens.map(\.visibleFrame)
                let apps=eligibleApps()
                queue.asyncAfter(deadline:.now()+0.06){[weak self] in
                    guard gate.allows(serial),
                          let record=SnapAX.resolveAfterRelease(original,top:top,diagnostic:{
                              Diagnostics.log("SNAPTRACE resize AX gesture=\(serial) \($0)")
                          },stillCurrent:{gate.allows(serial)}) else{return}
                    DispatchQueue.main.async{
                        guard let self,self.generation==serial,!self.pickerPaused,self.isEnabled else{return}
                        self.resizeNeighbors(record,top:top,screens:screenFrames,apps:apps,gap:CGFloat(settings.gap),serial:serial)
                    }
                }
            }
        default: break
        }
    }
    private func scheduleLookupRetry(serial:UInt64) {
        guard lookupRetryWork==nil,generation==serial,mouseDown,drag==nil,
              let next=pendingPoint,selectionCouldBeRelevant(at:appKitPoint(next),flags:pendingFlags),
              SnapWindowLookupGeometry.mayResolve(attempts:lookupAttempts,edgeRelevant:true) else{return}
        let delay=max(0.01,nextLookupAt-ProcessInfo.processInfo.systemUptime)
        let work=DispatchWorkItem{[weak self] in
            guard let self,self.generation==serial else{return}
            self.lookupRetryWork=nil
            guard self.mouseDown,self.drag==nil,let point=self.pendingPoint,
                  self.selectionCouldBeRelevant(at:self.appKitPoint(point),flags:self.pendingFlags) else{return}
            self.probeIfNeeded()
        }
        lookupRetryWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }

    private func probeIfNeeded() {
        guard mouseDown,let point=pendingPoint,let startPoint=mouseDownPoint,
              SnapWindowLookupGeometry.shouldResolve(start:startPoint,point:point) else{return}
        // No AX lookup on a click. A moving AX window may consume early
        // attempts; keep two more for a real snap target, with cooldown.
        guard let drag else {
            let relevant=selectionCouldBeRelevant(at:appKitPoint(point),flags:pendingFlags)
            guard !lookupBusy,SnapWindowLookupGeometry.mayResolve(attempts:lookupAttempts,edgeRelevant:relevant),
                  let original=capturedWindow else{return}
            let now=ProcessInfo.processInfo.systemUptime
            guard now>=nextLookupAt else{
                if relevant{scheduleLookupRetry(serial:generation)}
                return
            }
            lookupRetryWork?.cancel();lookupRetryWork=nil
            lookupBusy=true;lookupAttempts+=1
            let serial=generation,top=self.top,gate=self.gate,attempt=lookupAttempts,tracing=traceActive
            queue.async{[weak self] in
                let record=SnapAX.resolve(original,top:top,phase:.preview,diagnostic:tracing ? {
                    Diagnostics.log("SNAPTRACE lookup gesture=\(serial) attempt=\(attempt) \($0)")
                }:nil){gate.allows(serial)}
                DispatchQueue.main.async{
                    guard let self else{return}
                    self.lookupBusy=false
                    guard self.generation==serial,self.mouseDown,!self.pickerPaused,self.isEnabled else{
                        self.probeIfNeeded();return
                    }
                    if self.traceActive{Diagnostics.log("SNAPTRACE lookup result gesture=\(serial) resolved=\(record != nil)")}
                    if let record{
                        self.lookupRetryWork?.cancel();self.lookupRetryWork=nil
                        self.drag=Drag(record:record,startPoint:startPoint)
                        self.probeIfNeeded()
                    }else{
                        self.nextLookupAt=ProcessInfo.processInfo.systemUptime+0.12
                        self.scheduleLookupRetry(serial:serial)
                    }
                }
            }
            return
        }
        guard !positionBusy else { return }
        guard selectionCouldBeRelevant(at:appKitPoint(point),flags:pendingFlags) else { clearSelection();return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastProbe >= 0.055 else { return }
        lastProbe = now; positionBusy = true
        let serial = generation, top = self.top, gate = self.gate
        queue.async { [weak self] in
            let current = gate.allows(serial) ? SnapAX.frame(drag.record.element, top: top) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.positionBusy = false
                guard self.generation == serial, self.mouseDown, !self.pickerPaused, let point = self.pendingPoint else { return }
                guard let current else { self.positionResult="AX frame unavailable"; return }
                guard SnapWindowLookupGeometry.movedWithoutResizing(before: drag.record.frame, after: current) else {
                    self.positionResult="not moved or resized"; self.clearSelection(); return
                }
                self.select(at: self.appKitPoint(point), flags: self.pendingFlags)
                self.positionResult=self.selected != nil ? "target selected" : "no target"
            }
        }
    }
    /// Optional edge/modifier previews only need the moving window's current
    /// AX frame when a snap target could actually be shown. Avoid foreign AX
    /// reads for ordinary free drags without delaying first relevant probe.
    private func selectionCouldBeRelevant(at point:CGPoint,flags:CGEventFlags)->Bool {
        let existing=selected != nil || shownLayoutKey != nil || selector?.targetScreen != nil
        if existing{return true}
        let frame=displayScreens.first(where:{$0.frame.contains(point)})?.frame
        return SnapWindowLookupGeometry.shouldProbePosition(point:point,screenFrame:frame,activation:settings.activation,
            modifierHeld:flags.intersection(MendShortcutChord.significantFlags)==settings.modifier.flags,existingOverlay:false)
    }
    private func select(at point: CGPoint, flags: CGEventFlags) {
        guard let screen = displayScreens.first(where: { $0.frame.contains(point) }) else { clearSelection(); return }
        let modifierChord = MendShortcutChord(modifierOnly: settings.modifier.flags)
        let modifier = flags.intersection(MendShortcutChord.significantFlags) == settings.modifier.flags
            && MendShortcutRegistry.shared.canActivate(owner: .windowSnap, chord: modifierChord)
        let modMode = settings.activation != .edge && modifier
        let edgeMode = settings.activation != .modifier
        let display=displayIDs[ObjectIdentifier(screen)] ?? SnapSettings.displayID(screen)
        let assigned = settings.layout(forDisplay: display)
        if modMode, let layout = assigned ?? settings.layouts.first {
            selector?.hide()
            let zones = layout.zones.map { $0.frame(in: screen.visibleFrame, gap: CGFloat(settings.gap)) }
            let key = "\(display)-\(layout.id)"
            if shownLayoutKey != key { zonePanel().show(zones, in: screen.visibleFrame); shownLayoutKey = key }
            if let index = zoneIndex(layout, at: point, on: screen, tolerance: 0) {
                showTarget(rect: zones[index], screen: screen, companions: zones.enumerated().filter { $0.offset != index }.map(\.element))
            } else { selected = nil; preview?.orderOut(nil) }
            return
        }
        guard edgeMode else { clearSelection(); return }
        if let assigned {
            let key = "\(display)-\(assigned.id)"
            if shownLayoutKey == key || edgeSide(at: point, on: screen) != nil {
                selector?.hide()
                let zones = assigned.zones.map { $0.frame(in: screen.visibleFrame, gap: CGFloat(settings.gap)) }
                if shownLayoutKey != key { zonePanel().show(zones, in: screen.visibleFrame); shownLayoutKey = key }
                let hit = edgeSide(at: point, on: screen) != nil
                    ? SnapWindowLookupGeometry.layoutEdgePoint(point, visibleFrame: screen.visibleFrame) : point
                if let index = zoneIndex(assigned, at: hit, on: screen, tolerance: 1) {
                    showTarget(rect: zones[index], screen: screen, companions: zones.enumerated().filter { $0.offset != index }.map(\.element))
                } else { selected = nil; preview?.orderOut(nil) }
                return
            }
        }
        layoutOverlay?.orderOut(nil); shownLayoutKey = nil
        let zone: SnapZone
        if let corner = cornerZone(at: point, on: screen) {
            selector?.hide(); zone = corner
        } else if selector?.targetScreen === screen, let choice = selector?.zone(at: point) { zone = choice }
        else if let side = edgeSide(at: point, on: screen) {
            if selector?.targetScreen !== screen || selector?.side != side { selectorPanel().show(on: screen, side: side, at: point) }
            if let choice = selector?.zone(at: point) { zone = choice }
            else { selector?.selectDefault(); zone = side == .left ? .leftHalf : .rightHalf }
        } else { clearSelection(); return }
        let rect = inset(zone.frame(in: screen.visibleFrame), gap: CGFloat(settings.gap))
        let complementary: [SnapZone]
        switch zone {
        case .leftHalf: complementary = [.rightHalf]
        case .rightHalf: complementary = [.leftHalf]
        case .leftThird: complementary = [.rightTwoThirds]
        case .rightThird: complementary = [.leftTwoThirds]
        case .leftTwoThirds: complementary = [.rightThird]
        case .rightTwoThirds: complementary = [.leftThird]
        case .centerThird: complementary = [.leftThird, .rightThird]
        default: complementary = [.topLeft, .topRight, .bottomLeft, .bottomRight].filter { $0 != zone }
        }
        showTarget(rect: rect, screen: screen, companions: complementary.map { inset($0.frame(in: screen.visibleFrame), gap: CGFloat(settings.gap)) })
    }
    private func zoneIndex(_ layout: SnapLayout, at point: CGPoint, on screen: NSScreen, tolerance: CGFloat) -> Int? {
        let matches = layout.zones.indices.filter {
            layout.zones[$0].frame(in: screen.visibleFrame, gap: 0).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
        // If a customized layout overlaps, select the most specific zone.
        return matches.min {
            layout.zones[$0].width * layout.zones[$0].height < layout.zones[$1].width * layout.zones[$1].height
        }
    }
    private func inset(_ rect: CGRect, gap: CGFloat) -> CGRect {
        let value = max(0, min(gap / 2, min(rect.width, rect.height) / 4))
        return rect.insetBy(dx: value, dy: value)
    }
    private func showTarget(rect: CGRect, screen: NSScreen, companions: [CGRect]) {
        guard rect.width >= 100, rect.height >= 100 else { selected = nil; preview?.orderOut(nil); return }
        if selected?.rect != rect || selected?.screen !== screen {
            selected = Target(rect: rect, screen: screen, companions: companions)
            previewPanel().show(rect)
        }
    }
    private func edgeSide(at point: CGPoint, on screen: NSScreen) -> SnapSide? {
        if point.x <= screen.frame.minX + 24 { return .left }
        if point.x >= screen.frame.maxX - 24 { return .right }
        return nil
    }
    private func cornerZone(at point: CGPoint, on screen: NSScreen) -> SnapZone? {
        guard let side = edgeSide(at: point, on: screen) else { return nil }
        if point.y >= screen.frame.maxY - 110 { return side == .left ? .topLeft : .topRight }
        if point.y <= screen.frame.minY + 110 { return side == .left ? .bottomLeft : .bottomRight }
        return nil
    }
    private func apply(_ record: SnapWindowRecord, to target: Target, origin: CGRect, serial: UInt64) {
        let top = self.top, assist = settings.snapAssist, apps = assist ? eligibleApps() : []
        let gate = self.gate
        queue.async { [weak self] in
            guard gate.allows(serial) else { return }
            let ok = SnapAX.place(record.element, rect: target.rect, top: top)
            Diagnostics.log("SNAP place success=\(ok)")
            let candidates = ok && assist ? SnapAX.windows(apps, top: top) : []
            DispatchQueue.main.async {
                guard let self, ok else { return }
                self.pushUndo([.init(element: record.element, frame: origin, title: record.title)])
                guard self.generation == serial, !self.pickerPaused, self.isEnabled, assist else { return }
                self.showAssist(target, candidates: candidates.filter { !CFEqual($0.element, record.element) }, all: candidates)
            }
        }
    }
    private func pushUndo(_ records: [SnapWindowRecord]) {
        guard !records.isEmpty else { return }
        undoRecords.append(records)
        if undoRecords.count > 16 { undoRecords.removeFirst(undoRecords.count - 16) }
    }
    func undo() {
        guard isEnabled, !pickerPaused, AXIsProcessTrusted(), let records = undoRecords.popLast() else { return }
        let top = self.top
        let screens=displayScreens.map(\.visibleFrame)
        let gate = self.gate, serial = generation
        queue.async {
            for record in records where screens.contains(where: { $0.intersects(record.frame) }) {
                guard gate.allows(serial) else { return }
                _ = SnapAX.place(record.element, rect: record.frame, top: top)
            }
        }
    }
    private func resizeNeighbors(_ record: SnapWindowRecord, top: CGFloat, screens: [CGRect],
                                 apps: [(pid_t, String)], gap: CGFloat, serial: UInt64) {
        queue.async { [weak self] in
            guard let after = SnapAX.frame(record.element, top: top),
                  abs(after.width - record.frame.width) > 4 || abs(after.height - record.frame.height) > 4,
                  let screen = screens.first(where: { $0.contains(CGPoint(x: record.frame.midX, y: record.frame.midY)) }),
                  screen.contains(after) else { return }
            let neighbors = SnapAX.windows(apps, top: top, budget: 0.65)
            let changes = neighbors.compactMap { candidate -> (SnapWindowRecord, CGRect)? in
                guard !CFEqual(record.element, candidate.element), screen.contains(candidate.frame),
                      let next = SnapResizeGeometry.neighbor(before: record.frame, after: after, neighbor: candidate.frame, gap: gap, bounds: screen) else { return nil }
                return (candidate, next)
            }
            DispatchQueue.main.async {
                guard let self, self.generation == serial, !self.pickerPaused, self.isEnabled, !changes.isEmpty else { return }
                let gate = self.gate
                self.queue.async {
                    let adjusted = changes.filter { gate.allows(serial) && SnapAX.place($0.0.element, rect: $0.1, top: top) }.map(\.0)
                    DispatchQueue.main.async { if !adjusted.isEmpty { self.pushUndo([record] + adjusted) } }
                }
            }
        }
    }
    private func showAssist(_ target: Target, candidates: [SnapWindowRecord], all: [SnapWindowRecord]) {
        guard !candidates.isEmpty else { return }
        // Do not cover a window already occupying the complementary zone.
        guard let free = target.companions.first(where: { rect in
            !all.contains { window in
                let overlap = rect.intersection(window.frame)
                return !overlap.isNull && overlap.width * overlap.height > rect.width * rect.height * 0.7
            }
        }) else { return }
        dismissAssist()
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Fill the remaining zone"; panel.isReleasedWhenClosed = false
        panel.level = .floating; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 7
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        let options = Array(candidates.prefix(6))
        for (index, candidate) in options.enumerated() {
            let item = NSButton(title: String(candidate.title.prefix(54)), target: self, action: #selector(chooseAssist(_:)))
            item.bezelStyle = .rounded; item.tag = index
            stack.addArrangedSubview(item)
            assistActions.append { [weak self] in
                guard let self, !self.pickerPaused, self.isEnabled else { return }
                let serial = self.generation
                self.apply(candidate, to: Target(rect: free, screen: target.screen, companions: []), origin: candidate.frame, serial: serial)
            }
        }
        let skip = NSButton(title: "Dismiss", target: self, action: #selector(closeAssist)); stack.addArrangedSubview(skip)
        panel.contentView = stack
        let width = min(max(280, free.width - 30), 420)
        let height = CGFloat(options.count * 35 + 55)
        panel.setFrame(CGRect(x: free.midX - width/2, y: free.midY - height/2, width: width, height: height), display: true)
        assistPanel = panel; panel.orderFrontRegardless()
    }
    @objc private func chooseAssist(_ sender: NSButton) {
        guard assistActions.indices.contains(sender.tag) else { return }
        let action = assistActions[sender.tag]; dismissAssist(); action()
    }
    @objc private func closeAssist() { dismissAssist() }
    private func dismissAssist() {
        if let panel=assistPanel{panel.orderOut(nil);DispatchQueue.main.async{panel.contentView=nil;panel.close()}}
        assistPanel=nil;assistActions=[]
    }
    /// One shared action path for keyboard and Radiaal. AX work never runs in an
    /// input callback, and the window must belong to the currently focused app.
    var onSaveWorkspace: (() -> Void)?
    func performAction(_ action: String) {
        guard isEnabled, !pickerPaused, AXIsProcessTrusted() else { return }
        if action == "workspace-save" { DispatchQueue.main.async { [weak self] in self?.onSaveWorkspace?() }; return }
        if action == "undo" { undo(); return }
        let zoneID = action.hasPrefix("zone:") ? String(action.dropFirst(5)) : action
        let custom = settings.layouts.flatMap(\.zones).first(where: { $0.id == zoneID })
        guard custom != nil || SnapZone(rawValue: action) != nil || ["topHalf", "bottomHalf", "maximize"].contains(action),
              let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != ProcessInfo.processInfo.processIdentifier else { return }
        clear(); dismissAssist()
        let top = self.top, serial = generation
        queue.async { [weak self] in
            guard let record = SnapAX.focused(pid: pid, top: top) else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == serial, self.isEnabled, !self.pickerPaused, AXIsProcessTrusted(),
                      let screen = self.displayScreens.first(where: { $0.frame.contains(CGPoint(x: record.frame.midX, y: record.frame.midY)) }) ?? NSScreen.main else { return }
                let visible = screen.visibleFrame
                let gap = CGFloat(self.settings.gap)
                let rect: CGRect
                if let custom { rect = custom.frame(in: visible, gap: gap) }
                else if let zone = SnapZone(rawValue: action) { rect = zone.frame(in: visible).insetBy(dx: gap / 2, dy: gap / 2) }
                else {
                    switch action {
                    case "topHalf": rect = SnapLayoutZone(name: "Top", x: 0, y: 0.5, width: 1, height: 0.5).frame(in: visible, gap: gap)
                    case "bottomHalf": rect = SnapLayoutZone(name: "Bottom", x: 0, y: 0, width: 1, height: 0.5).frame(in: visible, gap: gap)
                    case "maximize": rect = visible
                    default: return
                    }
                }
                self.apply(record, to: Target(rect: rect, screen: screen, companions: []), origin: record.frame, serial: serial)
            }
        }
    }
    private func clearSelection() {
        selected = nil; shownLayoutKey = nil
        if preview?.isVisible==true {preview?.orderOut(nil)}
        if selector?.isVisible==true {selector?.hide()}
        if layoutOverlay?.isVisible==true {layoutOverlay?.orderOut(nil)}
    }
    private func clear() {
        generation &+= 1
        gate.set(generation)
        drag = nil; capturedWindow = nil; mouseDownPoint = nil; lookupAttempts = 0
        lookupRetryWork?.cancel();lookupRetryWork=nil;nextLookupAt=0
        captureReason="not started";gestureDragEvents=0;positionResult="not probed"
        mouseDown = false; pendingPoint = nil; pendingFlags = []; lastProbe = 0
        clearSelection()
    }
}
