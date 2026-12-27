import Foundation
import CoreGraphics
import Carbon

/// Every global trigger is owned by a feature, rather than by a settings UI.
/// Mouse-generated shortcuts are outputs, not reservations for global input.
enum MendShortcutOwner: String, CaseIterable, Hashable {
    case hairline, launchpad, windowSnap, radiaal, menuBar, backForth, edge, awake, brightness
    var displayName: String {
        switch self {
        case .hairline: return "Hairline"
        case .launchpad: return "Classic Launchpad"
        case .windowSnap: return "Window Snapping"
        case .radiaal: return "Radiaal"
        case .menuBar: return "Menu Bar"
        case .backForth: return "BackForth emergency stop"
        case .edge: return "Edge"
        case .awake: return "Awake"
        case .brightness: return "Display Brightness"
        }
    }
}

/// Canonical physical key and exact modifiers. Device-dependent bits, Caps Lock,
/// Fn and numeric keypad flags do not create a second reservation for a chord.
/// A modifier-only hold uses nil keyCode, not a fabricated key code.
struct MendShortcutChord: Hashable {
    static let significantFlags: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
    let keyCode: UInt16?
    private let modifierMask: UInt64
    var flags: CGEventFlags { CGEventFlags(rawValue: modifierMask) }
    var isValid: Bool { modifierMask != 0 && (keyCode.map { $0 <= 127 } ?? true) }

    init(keyCode: UInt16, flags: CGEventFlags) {
        self.keyCode = keyCode
        modifierMask = flags.intersection(Self.significantFlags).rawValue
    }
    init(modifierOnly flags: CGEventFlags) {
        keyCode = nil
        modifierMask = flags.intersection(Self.significantFlags).rawValue
    }
    init(keyCode: UInt16, carbonModifiers: UInt32) {
        var flags: CGEventFlags = []
        if carbonModifiers & UInt32(cmdKey) != 0 { flags.insert(.maskCommand) }
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.maskControl) }
        if carbonModifiers & UInt32(optionKey) != 0 { flags.insert(.maskAlternate) }
        if carbonModifiers & UInt32(shiftKey) != 0 { flags.insert(.maskShift) }
        self.init(keyCode: keyCode, flags: flags)
    }
    var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.maskCommand) { mask |= UInt32(cmdKey) }
        if flags.contains(.maskControl) { mask |= UInt32(controlKey) }
        if flags.contains(.maskAlternate) { mask |= UInt32(optionKey) }
        if flags.contains(.maskShift) { mask |= UInt32(shiftKey) }
        return mask
    }
}

/// Pure policy, isolated from Carbon and event taps. First owner of an exact
/// chord retains it until it releases that chord. Blocked requests queue in
/// chronological order; preference changes are never silently overwritten.
/// Keyed chords may share modifiers with hold gestures: the latter CANCEL on
/// keyboard activity (including a Carbon hotkey activation) before selection.
struct MendShortcutPolicy: Equatable {
    private var claimants: [MendShortcutChord: [MendShortcutOwner]] = [:]

    mutating func replace(owner: MendShortcutOwner, chords: [MendShortcutChord]) {
        let requested = Set(chords.filter(\.isValid))
        for chord in Array(claimants.keys) where !requested.contains(chord) {
            claimants[chord]?.removeAll { $0 == owner }
            if claimants[chord]?.isEmpty == true { claimants.removeValue(forKey: chord) }
        }
        for chord in chords where requested.contains(chord) {
            if claimants[chord]?.contains(owner) != true { claimants[chord, default: []].append(owner) }
        }
    }
    mutating func clear(owner: MendShortcutOwner) { replace(owner: owner, chords: []) }
    func owner(of chord: MendShortcutChord) -> MendShortcutOwner? { claimants[chord]?.first }
    func canActivate(owner: MendShortcutOwner, chord: MendShortcutChord) -> Bool {
        self.owner(of: chord) == owner
    }
    func conflict(owner: MendShortcutOwner, chord: MendShortcutChord) -> MendShortcutOwner? {
        guard let winner = self.owner(of: chord), winner != owner else { return nil }
        return winner
    }
}

/// Process-local registry. All requests are serialized and notifications are
/// dispatched outside the lock. Controllers may reconcile registrations on the
/// next main-loop turn without recursive settings changes. Runtime handlers
/// must recheck canActivate before executing queued actions.
final class MendShortcutRegistry: NSObject {
    static let shared = MendShortcutRegistry()
    static let didChange = Notification.Name("MendShortcutRegistry.didChange")
    static let keyedDidActivate = Notification.Name("MendShortcutRegistry.keyedDidActivate")
    private let lock = NSLock()
    private var policy = MendShortcutPolicy()
    private var notificationPending = false

    func replace(owner: MendShortcutOwner, chords: [MendShortcutChord]) {
        lock.lock()
        let previous = policy
        policy.replace(owner: owner, chords: chords)
        let shouldPost = previous != policy && !notificationPending
        if shouldPost { notificationPending = true }
        lock.unlock()
        if shouldPost {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock(); self.notificationPending = false; self.lock.unlock()
                NotificationCenter.default.post(name: Self.didChange, object: self)
            }
        }
    }
    func clear(owner: MendShortcutOwner) { replace(owner: owner, chords: []) }
    func canActivate(owner: MendShortcutOwner, chord: MendShortcutChord) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return policy.canActivate(owner: owner, chord: chord)
    }
    func conflict(owner: MendShortcutOwner, chord: MendShortcutChord) -> MendShortcutOwner? {
        lock.lock(); defer { lock.unlock() }
        return policy.conflict(owner: owner, chord: chord)
    }

    /// Call on the main thread immediately before executing a *keyed* action.
    /// A Carbon hotkey may consume the NSEvent keyDown, so Radiaal also listens
    /// to this explicit cancellation signal. No modifier-only hold is emitted.
    @discardableResult
    func notifyKeyedActivation(owner: MendShortcutOwner, chord: MendShortcutChord) -> Bool {
        guard chord.keyCode != nil, canActivate(owner: owner, chord: chord) else { return false }
        NotificationCenter.default.post(name: Self.keyedDidActivate, object: self,
                                        userInfo: ["owner": owner, "chord": chord])
        return true
    }
}

/// Shared Carbon registration lifecycle for features with exactly one keyed
/// hotkey. Reserve before registering; never register a blocked chord. The
/// event ID changes on every registration so queued old callbacks cannot fire
/// a newly configured shortcut. Reconcile only on actual ownership changes.
@MainActor
final class MendSingleCarbonShortcut: NSObject {
    private let owner: MendShortcutOwner
    private let signature: OSType
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var nextID: UInt32 = 0
    private var activeID: UInt32?
    private var registryObserver: NSObjectProtocol?
    private var enabled = false
    private var requestedChord: MendShortcutChord?
    private var label = ""
    private var attemptedChord: MendShortcutChord?
    private var lastStatus: String?
    var onActivate: (() -> Void)?
    var onStatus: ((String) -> Void)?

    init(owner: MendShortcutOwner, signature: OSType) {
        self.owner = owner; self.signature = signature
        super.init()
    }

    func start() {
        guard handler == nil else { return }
        if registryObserver == nil {
            registryObserver = NotificationCenter.default.addObserver(forName: MendShortcutRegistry.didChange, object: MendShortcutRegistry.shared, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.reconcile() }
            }
        }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID(signature: 0, id: 0)
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            let shortcut = Unmanaged<MendSingleCarbonShortcut>.fromOpaque(userData).takeUnretainedValue()
            guard result == noErr, id.signature == shortcut.signature else { return OSStatus(eventNotHandledErr) }
            let identifier = id.id
            Task { @MainActor [weak shortcut] in shortcut?.activate(id: identifier) }
            return noErr
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType,
                                         Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status != noErr { report("Unavailable: macOS shortcut support could not start.") }
        publishReservation()
        reconcile()
    }

    func apply(enabled: Bool, chord: MendShortcutChord?, label: String) {
        guard self.enabled != enabled || requestedChord != chord || self.label != label else { return }
        unregister()
        self.enabled = enabled; requestedChord = chord; self.label = label
        attemptedChord = nil
        publishReservation()
        reconcile()
    }

    private func publishReservation() {
        let desired = enabled && handler != nil ? requestedChord.flatMap { $0.isValid && $0.keyCode != nil ? $0 : nil } : nil
        MendShortcutRegistry.shared.replace(owner: owner, chords: desired.map { [$0] } ?? [])
    }

    private func reconcile() {
        guard enabled else { unregister(); attemptedChord = nil; report("Off"); return }
        guard handler != nil else { report("Unavailable: macOS shortcut support could not start."); return }
        guard let chord = requestedChord, chord.isValid, let code = chord.keyCode else { report("Unavailable: choose a valid modifier and key."); return }
        if let conflict = MendShortcutRegistry.shared.conflict(owner: owner, chord: chord) {
            unregister(); attemptedChord = nil
            report("Conflict: \(conflict.displayName) already uses \(label). Choose another shortcut or turn off that binding.")
            return
        }
        guard MendShortcutRegistry.shared.canActivate(owner: owner, chord: chord) else { unregister(); attemptedChord = nil; return }
        if hotKey != nil { report("Active: \(label)"); return }
        guard attemptedChord != chord else { return }
        attemptedChord = chord
        nextID &+= 1
        if nextID == 0 { nextID = 1 }
        let identifier = nextID
        let result = RegisterEventHotKey(UInt32(code), chord.carbonModifiers, EventHotKeyID(signature: signature, id: identifier),
                                         GetApplicationEventTarget(), 0, &hotKey)
        if result == noErr, hotKey != nil {
            activeID = identifier
            report("Active: \(label)")
        } else {
            unregister()
            report("Unavailable: \(label) may be reserved by macOS or another app. Choose another shortcut.")
        }
    }
    private func report(_ value: String) {
        guard lastStatus != value else { return }
        lastStatus = value
        onStatus?(value)
    }
    private func activate(id: UInt32) {
        guard activeID == id, hotKey != nil, let chord = requestedChord,
              MendShortcutRegistry.shared.notifyKeyedActivation(owner: owner, chord: chord) else { return }
        onActivate?()
    }
    private func unregister() {
        activeID = nil
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
    }
    func stop() {
        unregister()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver); self.registryObserver = nil }
        enabled = false; requestedChord = nil; attemptedChord = nil; lastStatus = nil
        MendShortcutRegistry.shared.clear(owner: owner)
    }
    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
        MendShortcutRegistry.shared.clear(owner: owner)
    }
}
