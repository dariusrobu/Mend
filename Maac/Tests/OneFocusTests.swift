import Foundation
import AppKit

@main
struct OneFocusTests {
    @MainActor static func main() {
        let suite = "Mend.OneFocus.Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = OneThingFeature(defaults: defaults)
        assert(controller.visible && controller.style == .standard && controller.tint == .system)
        assert(controller.text.isEmpty && controller.menuBarTitle.isEmpty)
        var changes = 0
        controller.onChange = { changes += 1 }
        controller.setPriority("  Prepare\nMend release  ")
        assert(controller.text == "Prepare Mend release")
        assert(controller.menuBarTitle == controller.text)
        controller.setPriority("Prepare Mend release")
        assert(changes == 1)
        controller.setStyle(.compact)
        assert(controller.menuBarTitle == "Prepare Mend relea…")
        controller.setTint(.accent)
        assert(controller.customAccent == nil)
        let accent = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 0.3)
        controller.setCustomAccent(accent)
        assert(controller.customAccent?.hex == "#336699")
        assert(controller.accentColor.alphaComponent == 1)
        let colorChange = changes
        controller.setCustomAccent(accent)
        assert(changes == colorChange)
        assert(OneFocusAccent(hex: "#xyzxyz") == nil)
        controller.setVisible(false)
        assert(controller.menuBarTitle.isEmpty && controller.menuBarTooltip == "Mend")
        assert(controller.text == "Prepare Mend release")
        let restored = OneThingFeature(defaults: defaults)
        assert(restored.text == controller.text && !restored.visible && restored.style == .compact && restored.tint == .accent)
        assert(restored.customAccent?.hex == "#336699")
        restored.setCustomAccent(nil)
        assert(restored.customAccent == nil && defaults.object(forKey: OneThingFeature.accentKey) == nil)
        restored.setVisible(true)
        assert(restored.menuBarTitle == "Prepare Mend relea…")
        restored.setEnabled(false)
        assert(restored.menuBarTitle.isEmpty && restored.visible && restored.text == "Prepare Mend release")
        restored.setEnabled(true)
        assert(restored.menuBarTitle == "Prepare Mend relea…")
        restored.setPriority(String(repeating: "🧑🏽‍💻", count: 170))
        assert(restored.text.count == 160 && restored.menuBarTitle.count == 19)
        restored.clear()
        assert(defaults.object(forKey: OneThingFeature.preferenceKey) as? String == "")
        assert(OneThingFeature(defaults: defaults).text.isEmpty)
        print("OneFocus: persistence, optional visibility, truncation, clear, and callbacks passed")
    }
}
