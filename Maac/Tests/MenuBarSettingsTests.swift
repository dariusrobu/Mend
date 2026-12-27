import Foundation
import AppKit

@main struct MenuBarSettingsTests {
    @MainActor static func main() {
        let synthetic = NSImage(size:NSSize(width:256,height:256),flipped:false) { rect in
            NSColor.systemBlue.setFill(); NSBezierPath(rect:rect).fill(); return true
        }
        let thumbnail = MenuBarController.thumbnail(synthetic)
        precondition(thumbnail?.size == NSSize(width:32,height:32))
        precondition(thumbnail?.representations.count == 1)
        precondition(thumbnail?.representations.first?.pixelsWide == 64)
        precondition(thumbnail?.representations.first?.pixelsHigh == 64)
        precondition(thumbnail?.tiffRepresentation?.isEmpty == false)

        let choices = [MenuBarChoice(bundleID: "test.alpha", name: "Alpha", running: true),
                       MenuBarChoice(bundleID: "test.beta", name: "Beta", running: false),
                       MenuBarChoice(bundleID: "test.gamma", name: "Gamma", running: true)]
        let saved: Set<String> = ["test.beta", "test.offline"]
        precondition(MenuBarSelection.group(choices, hiddenIDs: saved, hidden: true).map(\.id) == ["test.beta"])
        precondition(MenuBarSelection.group(choices, hiddenIDs: saved, hidden: false).map(\.id) == ["test.alpha", "test.gamma"])
        precondition(MenuBarSelection.group(choices, hiddenIDs: saved, hidden: false, search: " GAMMA ").map(\.id) == ["test.gamma"])
        precondition(MenuBarSelection.group(choices, hiddenIDs: saved, hidden: true, search: "test.bet").map(\.id) == ["test.beta"])
        let moved = MenuBarSelection.placing("test.alpha", hidden: true, choices: choices, current: saved)
        precondition(moved == ["test.alpha", "test.beta", "test.offline"])
        precondition(MenuBarSelection.placing("test.alpha", hidden: true, choices: choices, current: moved) == moved)
        precondition(MenuBarSelection.placing("test.alpha", hidden: false, choices: choices, current: moved) == saved)
        precondition(MenuBarSelection.placing("unrecognized", hidden: true, choices: choices, current: saved) == saved)
        precondition(MenuBarSelection.draggedID(MenuBarSelection.dragPrefix + "test.gamma") == "test.gamma")
        precondition(MenuBarSelection.draggedID("test.alpha") == nil)
        precondition(MenuBarSelection.draggedID(MenuBarSelection.dragPrefix) == nil)
        var config = MenuBarConfiguration(hidden: ["test.alpha"], alwaysHidden: ["test.beta"])
        let group = MenuBarGroup(name: "Network")
        config.groups.append(group)
        config.assign("test.alpha", group: group.id)
        config.assign("test.beta", group: group.id)
        precondition(config.groups.first?.members == ["test.alpha", "test.beta"])
        config.move("test.alpha", to: .alwaysHidden)
        precondition(config.zone(of: "test.alpha") == .alwaysHidden && !config.hidden.contains("test.alpha"))
        config.move("test.alpha", to: .visible)
        precondition(config.groups.first?.members == ["test.beta"])
        config.move("test.gamma", to: .hidden)
        precondition(config.hiddenNow(cleanupActive: false, regularRevealed: false, temporarilyRevealed: []) == [])
        precondition(config.hiddenNow(cleanupActive: true, regularRevealed: false, temporarilyRevealed: []) == ["test.beta", "test.gamma"])
        precondition(config.hiddenNow(cleanupActive: true, regularRevealed: true, temporarilyRevealed: []) == ["test.beta"])
        precondition(config.hiddenNow(cleanupActive: true, regularRevealed: false, temporarilyRevealed: ["test.beta"]) == ["test.gamma"])
        precondition(config.toggledRevealed(["test.beta"], current: []) == ["test.beta"])
        precondition(config.toggledRevealed(["test.beta"], current: ["test.beta", "test.gamma"]) == ["test.gamma"])
        precondition(config.toggledRevealed(["test.beta", "test.gamma"], current: ["test.beta"]) == ["test.beta", "test.gamma"])
        precondition(config.toggledRevealed(["test.beta", "test.gamma"], current: ["test.beta", "test.gamma"]) == [])
        precondition(config.toggledRevealed(["test.unknown"], current: ["test.beta"]) == ["test.beta"])
        let snapshot = MenuBarSettingsSnapshot(revealed: false, config: config, cleanupActive: true, temporarilyRevealed: ["test.beta"])
        precondition(snapshot.isGroupRevealed(["test.beta"]) && !snapshot.isGroupRevealed(["test.beta", "test.gamma"]))
        config.reorder("test.gamma", before: "test.alpha", known: choices.map(\.id))
        precondition(config.ordered(choices.map(\.id)) == ["test.gamma", "test.alpha", "test.beta"])
        config.reorder("test.gamma", before: nil, known: choices.map(\.id))
        precondition(config.ordered(choices.map(\.id)) == ["test.alpha", "test.beta", "test.gamma"])
        config.reorder("test.alpha", before: "test.unknown", known: choices.map(\.id))
        precondition(config.ordered(choices.map(\.id)) == ["test.alpha", "test.beta", "test.gamma"])
        config.secondaryStyle = .glass; config.hideAfterUse = false
        precondition(config.effectiveStyle == .glass && !config.automaticallyHideUsedItem)
        config.move("com.apple.Finder", to: .alwaysHidden)
        config.move("mend.self", to: .hidden)
        config.normalize(own: "mend.self")
        precondition(!config.concealed.contains("mend.self") && !config.concealed.contains("com.apple.Finder"))
        let suite = "mend-menuu-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["test.legacy"], forKey: "hiddenBundles")
        precondition(MenuBarConfiguration.load(defaults: defaults, own: "mend.self").hidden == ["test.legacy"])
        config.save(defaults: defaults)
        precondition(MenuBarConfiguration.load(defaults: defaults, own: "mend.self") == config)
        var policy = MendShortcutPolicy()
        policy.replace(owner: .windowSnap, chords: [config.chord])
        policy.replace(owner: .menuBar, chords: [config.chord])
        precondition(policy.conflict(owner: .menuBar, chord: config.chord) == .windowSnap)
        policy.clear(owner: .windowSnap)
        precondition(policy.canActivate(owner: .menuBar, chord: config.chord))
        print("Menu Bar visual grouping, search, click/drop assignment, unknown drag rejection and preservation of offline selections: passed")
    }
}
