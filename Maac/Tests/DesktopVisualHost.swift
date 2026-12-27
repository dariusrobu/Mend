import AppKit
import SwiftUI

/// Standalone rendering fixture. Defaults are process-local registration values,
/// no widgets/controllers/providers are activated, no window is shown.
@main struct DesktopVisualHost {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        UserDefaults.standard.register(defaults: [
            "mend.desktop.clockEnabled": true,
            "mend.desktop.calendarEnabled": true,
            "mend.desktop.nextEventEnabled": true,
            "mend.desktop.nowPlayingEnabled": true,
            "mend.desktop.batteriesEnabled": true,
            "mend.desktop.weatherEnabled": true,
            "mend.desktop.lateralPanel.enabled": true,
            "mend.desktop.lateralPanel.side": "right"
        ])
        var doc = MendDesktopSceneDocument()
        for display in MendDesktopDisplayInfo.connected() {
            doc.connect(id: display.id, name: display.name, size: display.visible.size)
        }
        if let first = MendDesktopDisplayInfo.connected().first {
            var scene = doc.displays[first.id]!
            scene.grid = true
            let kinds: [(MendDesktopWidgetKind, MendDesktopRect)] = [
                (.clock,.init(x:0.31,y:0.04,width:0.36,height:0.19)),
                (.calendar,.init(x:0.76,y:0.04,width:0.21,height:0.40)),
                (.weather,.init(x:0.03,y:0.04,width:0.23,height:0.19)),
                (.note,.init(x:0.03,y:0.31,width:0.26,height:0.33)),
                (.reminders,.init(x:0.35,y:0.32,width:0.30,height:0.32)),
                (.nowPlaying,.init(x:0.03,y:0.75,width:0.36,height:0.21)),
                (.systemGlance,.init(x:0.71,y:0.72,width:0.26,height:0.24))
            ]
            for (kind,rect) in kinds {
                var item = MendDesktopWidget(kind:kind,rect:rect)
                if kind == .clock { item.appearance = .legacy }
                scene.widgets.append(item)
            }
            doc.displays[first.id] = scene
        }
        if let data = try? JSONEncoder().encode(doc) {
            UserDefaults.standard.register(defaults: [MendDesktopSceneStore.key: data])
        }
        let settings = MendDesktopSettings()
        let width = Double(CommandLine.arguments.dropFirst().first ?? "920") ?? 920
        let height = Double(CommandLine.arguments.dropFirst(2).first ?? "620") ?? 620
        let mode = MendDesktopEditorPage(rawValue: CommandLine.arguments.dropFirst(3).first ?? "Widgets") ?? .widgets
        let root = MendDesktopSettingsView(settings: settings, initialPage: mode).frame(width: width, height: height)
        let view = NSHostingView(rootView: root)
        view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        DispatchQueue.main.asyncAfter(deadline: .now()+0.3) {
            view.layoutSubtreeIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Desktop bitmap failed") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Desktop PNG failed") }
            try! png.write(to: URL(fileURLWithPath: "/tmp/Mend-Desktop-Visual-\(Int(width))-\(mode.rawValue.replacingOccurrences(of: " ", with: "-")).png"))
            print("Desktop settings preview rendered at \(Int(width))×\(Int(height))")
            app.terminate(nil)
        }
        app.run()
        _ = window
    }
}
