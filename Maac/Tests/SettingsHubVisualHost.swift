import AppKit
import SwiftUI

@main struct SettingsHubVisualHost {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = MendSettingsHubModel()
        let root = MendSettingsHubView(model: model).frame(width: 790, height: 650)
        let view = NSHostingView(rootView: root)
        view.frame = NSRect(x: 0, y: 0, width: 790, height: 650)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        // Render synthetic view only, no screen capture and no real prefs changed.
        DispatchQueue.main.asyncAfter(deadline: .now()+0.3) {
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Settings bitmap failed") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Settings PNG failed") }
            try! png.write(to: URL(fileURLWithPath: "/tmp/Mend-SettingsHub-R1.png"))
            print("Settings preview rendered")
            app.terminate(nil)
        }
        app.run()
        _ = window
    }
}
