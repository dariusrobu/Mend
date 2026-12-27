import Foundation
import CoreGraphics
import Carbon

/// Two fixed, opt-in Carbon shortcuts. No event tap and no recurring input polling.
/// The shared Mend registry reserves both chords atomically under one owner.
@MainActor
final class MendBrightnessShortcut: NSObject {
    private static let specs: [(MendShortcutChord, Double, String)] = [
        (.init(keyCode: UInt16(kVK_UpArrow), flags: [.maskControl, .maskAlternate]), 0.0625, "⌃⌥↑"),
        (.init(keyCode: UInt16(kVK_DownArrow), flags: [.maskControl, .maskAlternate]), -0.0625, "⌃⌥↓")
    ]
    private let signature: OSType = 0x4D444252 // MDBR
    private var handler: EventHandlerRef?
    private var registryObserver: NSObjectProtocol?
    private var active: [MendShortcutChord: (ref: EventHotKeyRef, id: UInt32)] = [:]
    private var attempted: Set<MendShortcutChord> = []
    private var nextID: UInt32 = 0
    var onStep: ((Double) -> Void)?
    var onStatus: ((String) -> Void)?

    func start() {
        guard handler == nil else { return }
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKey = EventHotKeyID(signature: 0, id: 0)
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let controller = Unmanaged<MendBrightnessShortcut>.fromOpaque(userData).takeUnretainedValue()
            guard result == noErr, hotKey.signature == controller.signature else { return OSStatus(eventNotHandledErr) }
            let identifier = hotKey.id
            Task { @MainActor [weak controller] in controller?.activate(identifier) }
            return noErr
        }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType,
                                         Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr, handler != nil else {
            onStatus?("Unavailable: Can't register macOS shortcuts.")
            return
        }
        registryObserver = NotificationCenter.default.addObserver(forName: MendShortcutRegistry.didChange,
                                      object: MendShortcutRegistry.shared, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconcile() }
        }
        MendShortcutRegistry.shared.replace(owner: .brightness, chords: Self.specs.map(\.0))
        reconcile()
    }
    private func reconcile() {
        guard handler != nil else { return }
        var messages: [String] = []
        for (chord, _, label) in Self.specs {
            if let conflict = MendShortcutRegistry.shared.conflict(owner: .brightness, chord: chord) {
                if let old = active.removeValue(forKey: chord) { UnregisterEventHotKey(old.ref) }
                attempted.remove(chord)
                messages.append("\(label) conflicts with \(conflict.displayName)")
                continue
            }
            guard MendShortcutRegistry.shared.canActivate(owner: .brightness, chord: chord), let key = chord.keyCode else { continue }
            if active[chord] != nil { messages.append("\(label) active"); continue }
            if attempted.contains(chord) { messages.append("\(label) unavailable in macOS"); continue }
            attempted.insert(chord)
            nextID &+= 1; if nextID == 0 { nextID = 1 }
            var reference: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(key), chord.carbonModifiers, EventHotKeyID(signature: signature, id: nextID),
                                             GetApplicationEventTarget(), 0, &reference)
            if result == noErr, let reference {
                active[chord] = (reference, nextID)
                messages.append("\(label) active")
            } else { messages.append("\(label) unavailable in macOS") }
        }
        onStatus?(messages.joined(separator: " • "))
    }
    private func activate(_ id: UInt32) {
        guard let chord = active.first(where: { $0.value.id == id })?.key,
              let spec = Self.specs.first(where: { $0.0 == chord }),
              MendShortcutRegistry.shared.notifyKeyedActivation(owner: .brightness, chord: chord) else { return }
        onStep?(spec.1)
    }
    func stop() {
        for entry in active.values { UnregisterEventHotKey(entry.ref) }
        active.removeAll(); attempted.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver); self.registryObserver = nil }
        MendShortcutRegistry.shared.clear(owner: .brightness)
        onStatus?("Off")
    }
    deinit {
        for entry in active.values { UnregisterEventHotKey(entry.ref) }
        if let handler { RemoveEventHandler(handler) }
        if let registryObserver { NotificationCenter.default.removeObserver(registryObserver) }
        MendShortcutRegistry.shared.clear(owner: .brightness)
    }
}
