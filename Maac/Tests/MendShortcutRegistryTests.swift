import Foundation
import CoreGraphics
import Carbon

@main
struct MendShortcutRegistryTests {
    static func main() {
        let launchpad = MendShortcutChord(keyCode: 37, flags: [.maskCommand, .maskShift])
        let sameViaCarbon = MendShortcutChord(keyCode: 37, carbonModifiers: UInt32(cmdKey | shiftKey))
        let sameWithDeviceFlags = MendShortcutChord(keyCode: 37, flags: [.maskCommand, .maskShift, .maskAlphaShift, .maskSecondaryFn, .maskNumericPad])
        precondition(launchpad == sameViaCarbon && launchpad == sameWithDeviceFlags)
        precondition(launchpad.carbonModifiers == UInt32(cmdKey | shiftKey))
        let radial = MendShortcutChord(modifierOnly: [.maskCommand, .maskShift])
        precondition(radial != launchpad)
        let otherKey = MendShortcutChord(keyCode: 4, flags: [.maskCommand, .maskShift])
        let otherMods = MendShortcutChord(keyCode: 37, flags: [.maskCommand, .maskAlternate])
        var model = MendShortcutPolicy()
        model.replace(owner: .launchpad, chords: [launchpad])
        model.replace(owner: .radiaal, chords: [radial])
        precondition(model.canActivate(owner: .launchpad, chord: launchpad) && model.canActivate(owner: .radiaal, chord: radial))
        model.replace(owner: .hairline, chords: [sameViaCarbon])
        model.replace(owner: .windowSnap, chords: [sameViaCarbon, otherKey, otherMods, radial])
        precondition(model.conflict(owner: .hairline, chord: launchpad) == .launchpad)
        precondition(model.conflict(owner: .windowSnap, chord: radial) == .radiaal)
        precondition(model.canActivate(owner: .windowSnap, chord: otherKey) && model.canActivate(owner: .windowSnap, chord: otherMods))
        model.replace(owner: .launchpad, chords: [launchpad, launchpad])
        precondition(model.canActivate(owner: .launchpad, chord: launchpad))
        model.clear(owner: .launchpad)
        precondition(model.canActivate(owner: .hairline, chord: launchpad))
        model.clear(owner: .hairline)
        precondition(model.canActivate(owner: .windowSnap, chord: launchpad))
        model.clear(owner: .radiaal)
        precondition(model.canActivate(owner: .windowSnap, chord: radial))
        model.replace(owner: .windowSnap, chords: [otherKey])
        precondition(model.owner(of: launchpad) == nil && model.owner(of: radial) == nil && model.canActivate(owner: .windowSnap, chord: otherKey))
        let invalid = MendShortcutChord(keyCode: 4, flags: [])
        model.replace(owner: .hairline, chords: [invalid])
        precondition(!model.canActivate(owner: .hairline, chord: invalid))
        let registry = MendShortcutRegistry()
        let observedChange = TestCounter(), observedActivation = TestCounter()
        let changes = NotificationCenter.default.addObserver(forName: MendShortcutRegistry.didChange, object: registry, queue: nil) { _ in observedChange.count += 1 }
        let activations = NotificationCenter.default.addObserver(forName: MendShortcutRegistry.keyedDidActivate, object: registry, queue: nil) { _ in observedActivation.count += 1 }
        defer { NotificationCenter.default.removeObserver(changes); NotificationCenter.default.removeObserver(activations) }
        registry.replace(owner: .launchpad, chords: [launchpad])
        registry.replace(owner: .hairline, chords: [launchpad])
        registry.replace(owner: .radiaal, chords: [radial])
        precondition(!registry.notifyKeyedActivation(owner: .hairline, chord: launchpad))
        precondition(!registry.notifyKeyedActivation(owner: .radiaal, chord: radial))
        precondition(registry.notifyKeyedActivation(owner: .launchpad, chord: launchpad))
        precondition(observedActivation.count == 1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        precondition(observedChange.count == 1)
        registry.clear(owner: .launchpad)
        precondition(registry.notifyKeyedActivation(owner: .hairline, chord: launchpad))
        precondition(observedActivation.count == 2)
        print("Mend shortcut tests passed: Carbon/Quartz equality, exact conflicts, coexistence of hold + keyed triggers, FIFO recovery, no preference mutation")
    }
}

private final class TestCounter: @unchecked Sendable { var count = 0 }
