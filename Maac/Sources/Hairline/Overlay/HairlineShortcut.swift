import AppKit

/// Hairline uses a public Carbon registration and the shared shortcut policy.
/// A conflict remains visible in Hairline's behavior settings, without changing
/// the user's persisted preference or shadowing an existing Mend shortcut.
@MainActor
final class HairlineShortcutController: NSObject {
    private let binding = MendSingleCarbonShortcut(owner: .hairline, signature: 0x484C4E45)
    var onToggle: (() -> Void)?
    var onStatus: ((String) -> Void)?

    func start() {
        binding.onActivate = { [weak self] in self?.onToggle?() }
        binding.onStatus = { [weak self] value in self?.onStatus?(value) }
        binding.start()
    }

    func stop() { binding.stop() }

    func apply(_ prefs: HairlineInteractionPreferences) {
        let flags: CGEventFlags
        switch prefs.shortcutModifiers {
        case .controlOption: flags = [.maskControl, .maskAlternate]
        case .commandShift: flags = [.maskCommand, .maskShift]
        case .commandOption: flags = [.maskCommand, .maskAlternate]
        case .commandControl: flags = [.maskCommand, .maskControl]
        }
        let chord = MendShortcutChord(keyCode: UInt16(prefs.shortcutKey.keyCode), flags: flags)
        binding.apply(enabled: prefs.shortcut, chord: chord, label: prefs.shortcutModifiers.rawValue + prefs.shortcutKey.rawValue)
    }
}
