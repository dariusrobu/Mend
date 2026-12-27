import Foundation

/// Shared services publish user-initiated level changes here. Hairline itself
/// renders them in the existing retracted indicator: no second window,
/// audio/display service, animation loop, keyboard interceptor or polling.
@MainActor
enum HairlineHUD {
    typealias Kind = HairlineHUDKind
    private static var present: ((HairlineHUDCue) -> Void)?
    private static var clear: (() -> Void)?
    private static var suspended = false

    static func configure(enabled: Bool, present handler: @escaping (HairlineHUDCue) -> Void, clear dismiss: @escaping () -> Void) {
        present = enabled ? handler : nil
        clear = enabled ? dismiss : nil
        suspended = false
        if !enabled { dismiss() }
    }

    static func suspend() { suspended = true; clear?() }
    static func resume() { suspended = false }

    static func show(kind: Kind, level: Double) {
        guard !suspended, let cue = HairlineHUDCue(kind: kind, level: level) else { return }
        present?(cue)
    }
}
