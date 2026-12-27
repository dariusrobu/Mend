import AppKit
import ApplicationServices

enum BackForthScrollMode: String, Codable, CaseIterable, Identifiable {
    case system, linear, smooth
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "System"
        case .linear: return "Linear"
        case .smooth: return "Smooth"
        }
    }
    var explanation: String {
        switch self {
        case .system: return "Keep the wheel's macOS scroll behavior, with optional speed and direction changes."
        case .linear: return "Use a fixed step per wheel report instead of amplified steps."
        case .smooth: return "Spread wheel movement into short, eased pixel steps."
        }
    }
}

/// Separate storage: old BackForth side-button preferences are unchanged.
/// Entire wheel customization is opt-in and does not change system defaults.
struct BackForthScrollPreferences: Codable, Equatable {
    static let key = "mend.backforth.wheel.v1"
    static let changed = Notification.Name("MendBackForthScrollPreferencesChanged")
    static let speedRange = 0.5...3.0
    var enabled = false
    var mode: BackForthScrollMode = .system
    var reverseMouse = false
    var speed = 1.0

    var factor: Double {
        let clamped = speed.isFinite ? min(Self.speedRange.upperBound, max(Self.speedRange.lowerBound, speed)) : 1
        return reverseMouse ? -clamped : clamped
    }
    var normalizedSpeed: Double { abs(factor) }
    var hasEffect: Bool { enabled && (mode != .system || reverseMouse || abs(normalizedSpeed - 1) > 0.0001) }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        var result = value
        result.speed = value.normalizedSpeed
        return result
    }
    func save(to defaults: UserDefaults = .standard) {
        var normalized = self
        normalized.speed = normalizedSpeed
        guard let data = try? JSONEncoder().encode(normalized) else { return }
        defaults.set(data, forKey: Self.key)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}

struct BackForthWheelDelta: Equatable {
    var lines: Int64
    var points: Int64
    var fixed: Double
    static let zero = Self(lines: 0, points: 0, fixed: 0)

    var sign: Int64 {
        // Prefer the actual point delta; some legacy mice only provide lines.
        let value = points != 0 ? Double(points) : fixed != 0 ? fixed : Double(lines)
        return value > 0 ? 1 : value < 0 ? -1 : 0
    }
}

enum BackForthScrollMath {
    static let pixelStep = 12.0
    /// Converts only discrete line wheel reports; touch gestures, momentum and
    /// high-resolution devices that expose continuous data are intentionally untouched.
    static func isDiscrete(continuous: Bool, phase: Int64, momentum: Int64, modified: Bool) -> Bool {
        !continuous && phase == 0 && momentum == 0 && !modified
    }

    static func scaled(_ delta: BackForthWheelDelta, factor: Double, linear: Bool) -> BackForthWheelDelta {
        guard delta.sign != 0, factor.isFinite else { return .zero }
        let base = linear ? BackForthWheelDelta(lines: delta.sign, points: delta.sign * Int64(pixelStep), fixed: Double(delta.sign)) : delta
        return BackForthWheelDelta(
            lines: roundedBounded(Double(base.lines) * factor, retainNonzero: base.lines != 0),
            points: roundedBounded(Double(base.points) * factor, retainNonzero: base.points != 0),
            fixed: max(-32767, min(32767, base.fixed * factor))
        )
    }

    static func pixels(_ delta: BackForthWheelDelta, factor: Double) -> Int {
        let value = delta.points != 0 ? Double(delta.points) : delta.fixed != 0 ? delta.fixed * pixelStep : Double(delta.lines) * pixelStep
        return Int(roundedBounded(value * factor, retainNonzero: value != 0, limit: 1400))
    }

    private static func roundedBounded(_ value: Double, retainNonzero: Bool, limit: Double = 32767) -> Int64 {
        guard value.isFinite else { return 0 }
        let rounded = min(limit, max(-limit, value.rounded()))
        if retainNonzero && rounded == 0 && value != 0 { return value > 0 ? 1 : -1 }
        return Int64(rounded)
    }
}

/// At most six timer steps after the initial immediate step. No perpetual
/// timers, no unbounded queue of old wheel input, and no fabricated momentum.
struct BackForthSmoothBuffer {
    static let frames = 7
    static let cap = 1400
    private(set) var vertical = 0
    private(set) var horizontal = 0
    private(set) var remainingFrames = 0
    var isEmpty: Bool { vertical == 0 && horizontal == 0 }

    mutating func enqueue(vertical: Int, horizontal: Int) {
        func bounded(_ old: Int, _ new: Int) -> Int {
            let input = min(Self.cap, max(-Self.cap, new))
            return min(Self.cap, max(-Self.cap, old + input))
        }
        self.vertical = bounded(self.vertical, vertical)
        self.horizontal = bounded(self.horizontal, horizontal)
        remainingFrames = Self.frames
    }
    mutating func next() -> (vertical: Int, horizontal: Int) {
        guard !isEmpty else { cancel(); return (0, 0) }
        let isLast = remainingFrames <= 1
        func step(_ pending: Int) -> Int {
            if isLast { return pending }
            let magnitude = Int(ceil(Double(abs(pending)) * 0.33))
            return pending < 0 ? -magnitude : magnitude
        }
        let v = step(vertical), h = step(horizontal)
        vertical -= v; horizontal -= h
        remainingFrames -= 1
        if isEmpty { remainingFrames = 0 }
        return (v, h)
    }
    mutating func cancel() {
        vertical = 0; horizontal = 0; remainingFrames = 0
    }
}

/// Runs in the existing BackForth main run loop event tap. This deliberately
/// avoids a second global tap, new permission requests, or OS preference writes.
final class BackForthScrollEngine {
    // MENDSCRL. Tagged pixel replacements are never interpreted as physical input.
    private static let tag: Int64 = 0x4D454E445343524C
    private static let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
    private var preferences: BackForthScrollPreferences
    private var preferenceObserver: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var sweepTimer: Timer?
    private var buffer = BackForthSmoothBuffer()
    private var origin: CGPoint?
    private var flags: CGEventFlags = []
    private var frontmostPID: pid_t?
    private var activePID:pid_t?
    private let ownPID=ProcessInfo.processInfo.processIdentifier
    var hasPendingMotion:Bool{!buffer.isEmpty}
    private var eventTarget: Int64 = 0
    private var eventWindow: Int64 = 0
    private var eventSourcePID: Int64 = 0
    private var eventSourceState: Int64 = 0
    private var wheelSource: CGEventSource?

    init(preferences: BackForthScrollPreferences = .load(), observeChanges: Bool = true) {
        self.preferences = preferences
        if observeChanges{startObserving()}
    }
    func startObserving(){
        guard preferenceObserver == nil else{return}
        preferences=BackForthScrollPreferences.load()
        activePID=NSWorkspace.shared.frontmostApplication?.processIdentifier
        preferenceObserver = NotificationCenter.default.addObserver(forName: BackForthScrollPreferences.changed, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.cancel()
            self.preferences = BackForthScrollPreferences.load()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.cancel()
                if note.name == NSWorkspace.didActivateApplicationNotification {
                    self?.activePID=(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                }
            })
        }
    }
    func stopObserving(){
        cancel()
        if let preferenceObserver{NotificationCenter.default.removeObserver(preferenceObserver)}
        preferenceObserver=nil
        for observer in workspaceObservers{NSWorkspace.shared.notificationCenter.removeObserver(observer)}
        workspaceObservers=[]
    }
    deinit {stopObserving()}

    static func isSyntheticMarker(_ marker:Int64)->Bool{marker == tag}
    static func isSynthetic(_ event: CGEvent) -> Bool {
        isSyntheticMarker(event.getIntegerValueField(.eventSourceUserData))
    }

    func handle(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard preferences.hasEffect, !Self.isSynthetic(event) else { return Unmanaged.passUnretained(event) }
        let modified = !event.flags.intersection(Self.modifiers).isEmpty
        guard BackForthScrollMath.isDiscrete(
            continuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
            phase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
            momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
            modified: modified
        ) else {
            // New real trackpad/gesture/modifier activity takes precedence.
            cancel()
            return Unmanaged.passUnretained(event)
        }

        // Keep native scrolling in Mend itself, including settings controls
        // and panels whose target PID is already available in the event.
        let currentPID = activePID
        let target = event.getIntegerValueField(.eventTargetUnixProcessID)
        if currentPID == ownPID || target == Int64(ownPID) {
            cancel()
            return Unmanaged.passUnretained(event)
        }

        let vertical = BackForthWheelDelta(lines: event.getIntegerValueField(.scrollWheelEventDeltaAxis1),
                                          points: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
                                          fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1))
        let horizontal = BackForthWheelDelta(lines: event.getIntegerValueField(.scrollWheelEventDeltaAxis2),
                                            points: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2),
                                            fixed: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2))
        guard vertical.sign != 0 || horizontal.sign != 0 else { return Unmanaged.passUnretained(event) }

        if preferences.mode != .smooth {
            let v = BackForthScrollMath.scaled(vertical, factor: preferences.factor, linear: preferences.mode == .linear)
            let h = BackForthScrollMath.scaled(horizontal, factor: preferences.factor, linear: preferences.mode == .linear)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: v.lines)
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: h.lines)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: v.points)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: h.points)
            // CoreGraphics exposes fixed-point deltas as converted doubles.
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: v.fixed)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: h.fixed)
            return Unmanaged.passUnretained(event)
        }

        let v = BackForthScrollMath.pixels(vertical, factor: preferences.factor)
        let h = BackForthScrollMath.pixels(horizontal, factor: preferences.factor)
        // Do not mix pending scroll between different pointer positions or apps.
        cancelIfPointerMoved(event.location)
        let window = event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)
        let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
        let sourceState = event.getIntegerValueField(.eventSourceStateID)
        if currentPID != frontmostPID || event.flags != flags || eventTarget != target || eventWindow != window
            || eventSourcePID != sourcePID || eventSourceState != sourceState { cancel() }
        origin = event.location
        flags = event.flags
        frontmostPID = currentPID
        eventTarget = target
        eventWindow = window
        eventSourcePID = sourcePID
        eventSourceState = sourceState
        wheelSource = CGEventSource(event: event)
        buffer.enqueue(vertical: v, horizontal: h)
        let step = buffer.next()
        guard step.vertical != 0 || step.horizontal != 0,
              let replacement = pixelEvent(vertical: step.vertical, horizontal: step.horizontal) else {
            cancel()
            return Unmanaged.passUnretained(event)
        }
        replacement.timestamp = event.timestamp
        if !buffer.isEmpty { startTimerIfNeeded() }
        else { cancel() }
        // Immediate replacement keeps first response fast and retains the
        // original event's location/flags; the timer emits only the remainder.
        return Unmanaged.passRetained(replacement)
    }

    func cancelIfPointerMoved(_ location: CGPoint) {
        guard let origin else { return }
        if hypot(location.x - origin.x, location.y - origin.y) > 6 { cancel() }
    }

    func cancel() {
        sweepTimer?.invalidate()
        sweepTimer = nil
        buffer.cancel()
        origin = nil
        frontmostPID = nil
        eventTarget = 0
        eventWindow = 0
        eventSourcePID = 0
        eventSourceState = 0
        wheelSource = nil
    }

    private func pixelEvent(vertical: Int, horizontal: Int) -> CGEvent? {
        guard let origin, let event = CGEvent(scrollWheelEvent2Source: wheelSource, units: .pixel, wheelCount: 2,
                                               wheel1: Int32(vertical), wheel2: Int32(horizontal), wheel3: 0) else { return nil }
        event.location = origin
        event.flags = flags
        if eventTarget > 0 { event.setIntegerValueField(.eventTargetUnixProcessID, value: eventTarget) }
        if eventWindow > 0 { event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: eventWindow) }
        event.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        return event
    }

    private func startTimerIfNeeded() {
        guard sweepTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.002
        sweepTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        guard !buffer.isEmpty, let frontmostPID, activePID == frontmostPID else {
            cancel(); return
        }
        if let position = CGEvent(source: nil)?.location {
            cancelIfPointerMoved(position)
            guard !buffer.isEmpty else { return }
        }
        let step = buffer.next()
        guard let event = pixelEvent(vertical: step.vertical, horizontal: step.horizontal) else { cancel(); return }
        // The event's original location and target hints are retained; use
        // normal WindowServer routing, never force a different PID or window.
        event.post(tap: .cghidEventTap)
        if buffer.isEmpty { cancel() }
    }
}
