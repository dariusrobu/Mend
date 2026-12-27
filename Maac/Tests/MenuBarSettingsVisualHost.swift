import AppKit
import SwiftUI

@main struct MenuBarSettingsVisualHost {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let model = MenuBarSettingsModel()
        let examples: [(String, String, String, Bool)] = [
          ("test.calendar", "Calendar", "calendar", true), ("test.chat", "ChatGPT", "bubble.left.and.bubble.right.fill", true),
          ("test.display", "DisplayLink Manager", "display", true), ("test.docker", "Docker", "shippingbox.fill", true),
          ("test.drop", "Dropbox", "tray.fill", true), ("test.github", "GitHub Desktop", "chevron.left.forwardslash.chevron.right", true),
          ("test.music", "Music", "music.note", true), ("test.one", "OneFocus", "scope", false),
          ("test.sync", "Sync Client", "arrow.trianglehead.clockwise", true), ("test.tail", "Tailscale", "point.3.connected.trianglepath.dotted", true),
          ("test.terminal", "Terminal", "terminal.fill", true), ("test.weather", "Weather", "cloud.sun.fill", true)
        ]
        var config = MenuBarConfiguration(hidden: ["test.docker", "test.sync", "test.weather"], alwaysHidden: ["test.one"])
        config.groups = [MenuBarGroup(name: "Network", members: ["test.sync"]), MenuBarGroup(name: "Utilities", members: ["test.docker"])]
        config.presentation = .secondary
        model.update(.init(choices: examples.map { .init(bundleID: $0.0, name: $0.1, running: $0.3) }, hiddenIDs: ["test.docker", "test.one", "test.sync", "test.weather"], revealed: true, installedInApplications: true, available: true, config: config))
        let iconDict = Dictionary(uniqueKeysWithValues: examples.map { example in
            (example.0, NSImage(systemSymbolName: example.2, accessibilityDescription: example.1) ?? NSImage())
        })
        model.updateIcons(iconDict)
        let width: CGFloat = CommandLine.arguments.contains("--compact") ? 740 : 920
        let height: CGFloat = CommandLine.arguments.contains("--compact") ? 500 : 620
        let root = MenuBarSettingsView(model: model).frame(width: width, height: height)
        let view = NSHostingView(rootView: root)
        view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        if CommandLine.arguments.contains("--dark") { view.appearance = NSAppearance(named: .darkAqua) }
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        // Offscreen synthetic preview only. Never starts MenuBarController.
        DispatchQueue.main.asyncAfter(deadline: .now()+0.3) {
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Settings bitmap failed") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Settings PNG failed") }
            let path = CommandLine.arguments.contains("--dark") ? "/tmp/Mend-MenuBar-Visual-Dark.png" : (CommandLine.arguments.contains("--compact") ? "/tmp/Mend-MenuBar-Visual-Compact.png" : "/tmp/Mend-MenuBar-Visual.png")
            try! png.write(to: URL(fileURLWithPath: path))
            print("Synthetic Menu Bar preview rendered: \(path)")
            app.terminate(nil)
        }
        app.run()
        _ = window
    }
}
