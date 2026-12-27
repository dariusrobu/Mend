import Foundation
import CoreGraphics

enum HairlineShortcutKey: String, Codable, CaseIterable {
    case h = "H", j = "J", k = "K", l = "L", space = "Space", f8 = "F8", f9 = "F9"
    var keyCode: UInt32 {
        switch self {
        case .h: 4
        case .j: 38
        case .k: 40
        case .l: 37
        case .space: 49
        case .f8: 100
        case .f9: 101
        }
    }
}

enum HairlineShortcutModifiers: String, Codable, CaseIterable {
    case controlOption = "⌃⌥"
    case commandShift = "⌘⇧"
    case commandOption = "⌘⌥"
    case commandControl = "⌃⌘"
}

struct HairlineInteractionPreferences: Codable, Equatable {
    static let key = "hairline.interaction.v1"
    var hover = true
    var click = true
    var shortcut = false
    var shortcutKey: HairlineShortcutKey = .h
    var shortcutModifiers: HairlineShortcutModifiers = .controlOption
    var autoHide = true
    var openDelay = 200
    var closeDelay = 250
    var fullscreen = true

    var openSeconds: TimeInterval { Double(min(1200, max(0, openDelay))) / 1000 }
    var closeSeconds: TimeInterval { Double(min(2500, max(0, closeDelay))) / 1000 }

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let prefs = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return prefs
    }
    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

enum HairlineDisplayMode: String, Codable, CaseIterable, Identifiable {
    case primary, fixed, active
    var id: String { rawValue }
    var title: String {
        switch self { case .primary: "Primary"; case .fixed: "Fixed"; case .active: "Active" }
    }
}
enum HairlineDisplaySelection {
    static func resolve(mode: HairlineDisplayMode, fixed: UInt32?, active: UInt32?, connected: [UInt32]) -> UInt32? {
        let desired: UInt32? = mode == .fixed ? fixed : mode == .active ? active : nil
        if let desired, connected.contains(desired) { return desired }
        return connected.first
    }
}

struct HairlineAnchorLayout: Equatable {
    let line: CGRect
    let panel: CGRect
    init(screen: CGRect, safeTop: Double, lineSize: CGSize, panelSize: CGSize) {
        let inset = min(max(0, safeTop), max(0, screen.height / 3))
        let top = screen.maxY - inset
        let actualLine = CGSize(width: min(lineSize.width, screen.width), height: min(lineSize.height, screen.height))
        let actualPanel = CGSize(width: min(panelSize.width, screen.width), height: min(panelSize.height, max(0, screen.height - inset - actualLine.height - 2)))
        line = CGRect(x: screen.midX - actualLine.width / 2, y: top - actualLine.height,
                      width: actualLine.width, height: actualLine.height)
        panel = CGRect(x: screen.midX - actualPanel.width / 2,
                       y: max(screen.minY, line.minY - 2 - actualPanel.height),
                       width: actualPanel.width, height: actualPanel.height)
    }
}

enum HairlinePresentationGate {
    static func allows(screenAvailable: Bool, suspended: Bool, fullscreen: Bool,
                       preferences: HairlineInteractionPreferences) -> Bool {
        screenAvailable && !suspended && (preferences.fullscreen || !fullscreen)
    }

    /// Full-screen-only suppression uses the frontmost window's geometry, in
    /// Quartz coordinates, without reading window titles or screen pixels.
    static func matchesFullscreen(window: CGRect, display: CGRect, tolerance: Double = 3) -> Bool {
        abs(window.minX - display.minX) <= tolerance &&
            abs(window.minY - display.minY) <= tolerance &&
            abs(window.width - display.width) <= tolerance &&
            abs(window.height - display.height) <= tolerance
    }
}
