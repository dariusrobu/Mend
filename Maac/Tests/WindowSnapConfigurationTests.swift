import AppKit

@main
struct WindowSnapConfigurationTests {
    static func main() {
        let visible = CGRect(x: -1250, y: -79, width: 1001, height: 777)
        let preset = SnapLayout.presets[2]
        let noGap = preset.zones.map { $0.frame(in: visible, gap: 0) }
        precondition(noGap[0].minX == visible.minX)
        precondition(noGap[0].maxX == noGap[1].minX && noGap[1].maxX == noGap[2].minX)
        precondition(noGap[2].maxX == visible.maxX)
        let gap = preset.zones.map { $0.frame(in: visible, gap: 12) }
        precondition(gap[1].minX - gap[0].maxX == 12)
        let q = SnapLayout.presets[3].zones.map { $0.frame(in: visible, gap: 0) }
        precondition(q[0].minY == q[2].maxY && q[0].maxY == visible.maxY)
        var invalid = SnapLayoutZone(name: " ", x: 2, y: -2, width: -1, height: 5)
        invalid.normalize()
        precondition(invalid.x >= 0 && invalid.x + invalid.width <= 1 && invalid.y == 0 && invalid.height == 1)
        let copy = preset.duplicated()
        precondition(copy.id != preset.id && copy.zones.map(\.id) != preset.zones.map(\.id))
        var settings = SnapSettings()
        precondition(settings.layout(forDisplay: "external") == nil)
        settings.layouts.append(copy)
        settings.displayLayouts = ["external": copy.id, "built-in": preset.id, "invalid": "unknown"]
        settings.gap = 80
        settings.shortcuts = [SnapShortcut(keyCode: 18, modifier: .controlOption, action: copy.zones[0].id),
                              SnapShortcut(keyCode: 18, modifier: .controlOption, action: "undo"),
                              SnapShortcut(keyCode: 19, modifier: .command, action: "undo"),
                              SnapShortcut(keyCode: 20, modifier: .commandOption, action: "missing-zone")]
        settings.normalize()
        precondition(settings.gap == 40 && settings.shortcuts.count == 1)
        precondition(settings.layout(forDisplay: "external")?.id == copy.id && settings.layout(forDisplay: "built-in")?.id == preset.id)
        precondition(settings.layout(forDisplay: "invalid") == nil)
        // Saving a setup is a valid shortcut action and must survive round-trip.
        settings.shortcuts.append(SnapShortcut(keyCode: 1, modifier: .controlShift, action: "workspace-save"))
        settings.shortcuts.append(SnapShortcut(keyCode: 1, modifier: .controlShift, action: "undo"))
        settings.normalize()
        precondition(settings.shortcuts.count == 2 && settings.shortcuts.last?.action == "workspace-save")
        let suite = "mend-window-snap-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        WindowSnapPreferences.save(settings, defaults: defaults)
        precondition(WindowSnapPreferences.load(defaults: defaults) == settings)
        precondition(WindowSnapPreferences.load(defaults: defaults).displayLayouts["external"] == copy.id)
        print("Window Snapping configuration, odd-pixel geometry, gaps, persistence, independent displays and shortcut normalization tests passed")
    }
}
