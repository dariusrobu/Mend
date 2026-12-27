import AppKit
import SwiftUI

/// Uses a disposable defaults suite, does not start Edge or any service,
/// and renders the actual editor offscreen.
@main struct EdgeEditorVisualHost {
    @MainActor static func main() {
        let suite = "Mend.Edge.VisualTest." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let store = MendLateralPanelStore(defaults: defaults)
        store.update {
            $0.enabled = true; $0.side = .right; $0.visibility = .click
            $0.updateSection(.apps) { $0.enabled = true }
            $0.updateSection(.shelf) { $0.enabled = true }
            $0.updateSection(.controls) { $0.enabled = true }
            $0.updateSection(.glance) { $0.enabled = false }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let view = NSHostingView(rootView: MendLateralPanelEditor(store: store).frame(width: 860, height: 610))
        view.frame = CGRect(x: 0, y: 0, width: 860, height: 610)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        DispatchQueue.main.asyncAfter(deadline: .now()+0.2) {
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Edge editor could not render") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("No PNG") }
            let target = CommandLine.arguments.dropFirst().first ?? "build-hairline41-tests/edge-preview.png"
            try! png.write(to: URL(fileURLWithPath: target))
            defaults.removePersistentDomain(forName: suite)
            print("Edge editor rendered successfully at 860 × 610")
            app.terminate(nil)
        }
        app.run()
        _ = window
    }
}
