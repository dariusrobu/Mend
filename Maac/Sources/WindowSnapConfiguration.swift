import AppKit
import CoreGraphics
import Foundation

/// Coordinates are relative to the visible screen (0...1), using AppKit's
/// bottom-left origin. No absolute pixel values are persisted.
struct SnapLayoutZone: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let minimumExtent = 0.08

    mutating func normalize() {
        let minimum = Self.minimumExtent
        width = min(1, max(minimum, width.isFinite ? width : minimum))
        height = min(1, max(minimum, height.isFinite ? height : minimum))
        x = min(1 - width, max(0, x.isFinite ? x : 0))
        y = min(1 - height, max(0, y.isFinite ? y : 0))
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = "Zone" }
    }

    func frame(in visible: CGRect, gap: CGFloat = 0) -> CGRect {
        var zone = self
        zone.normalize()
        let left = visible.minX + (visible.width * CGFloat(zone.x)).rounded()
        let right = visible.minX + (visible.width * CGFloat(zone.x + zone.width)).rounded()
        let bottom = visible.minY + (visible.height * CGFloat(zone.y)).rounded()
        let top = visible.minY + (visible.height * CGFloat(zone.y + zone.height)).rounded()
        let rect = CGRect(x: left, y: bottom, width: max(0, right - left), height: max(0, top - bottom))
        // Adjacent zones each give up half the gap. Limit the inset to avoid
        // disappearing zones on tiny or unusual displays.
        let inset = max(0, gap.isFinite ? gap / 2 : 0)
        return rect.insetBy(dx: min(inset, max(0, (rect.width - 1) / 2)),
                           dy: min(inset, max(0, (rect.height - 1) / 2)))
    }
}

struct SnapLayout: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var zones: [SnapLayoutZone]

    var isPreset: Bool { Self.presets.contains { $0.id == id } }

    mutating func normalize() {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { name = "Custom layout" }
        var seen = Set<String>()
        zones = Array(zones.filter { seen.insert($0.id).inserted }.prefix(12))
        if zones.isEmpty { zones = [.init(name: "Zone 1", x: 0, y: 0, width: 1, height: 1)] }
        for i in zones.indices { zones[i].normalize() }
    }

    func duplicated(name: String? = nil) -> SnapLayout {
        SnapLayout(name: name ?? self.name + " copy", zones: zones.map { zone in
            var copy = zone; copy.id = UUID().uuidString; return copy
        })
    }

    static let presets: [SnapLayout] = [
        .init(id: "preset-halves", name: "50 / 50", zones: [
            .init(id: "preset-halves-left", name: "Left", x: 0, y: 0, width: 0.5, height: 1),
            .init(id: "preset-halves-right", name: "Right", x: 0.5, y: 0, width: 0.5, height: 1)]),
        .init(id: "preset-7030", name: "70 / 30", zones: [
            .init(id: "preset-7030-left", name: "Main", x: 0, y: 0, width: 0.7, height: 1),
            .init(id: "preset-7030-right", name: "Side", x: 0.7, y: 0, width: 0.3, height: 1)]),
        .init(id: "preset-thirds", name: "Three columns", zones: [
            .init(id: "preset-thirds-left", name: "Left", x: 0, y: 0, width: 1.0/3, height: 1),
            .init(id: "preset-thirds-center", name: "Center", x: 1.0/3, y: 0, width: 1.0/3, height: 1),
            .init(id: "preset-thirds-right", name: "Right", x: 2.0/3, y: 0, width: 1.0/3, height: 1)]),
        .init(id: "preset-quadrants", name: "Four quadrants", zones: [
            .init(id: "preset-quadrants-top-left", name: "Top left", x: 0, y: 0.5, width: 0.5, height: 0.5),
            .init(id: "preset-quadrants-top-right", name: "Top right", x: 0.5, y: 0.5, width: 0.5, height: 0.5),
            .init(id: "preset-quadrants-bottom-left", name: "Bottom left", x: 0, y: 0, width: 0.5, height: 0.5),
            .init(id: "preset-quadrants-bottom-right", name: "Bottom right", x: 0.5, y: 0, width: 0.5, height: 0.5)])
    ]
}

enum SnapActivation: String, Codable, CaseIterable, Identifiable {
    case edge, modifier, both
    var id: String { rawValue }
    var label: String {
        switch self { case .edge: return "Screen edges"; case .modifier: return "Hold a key"; case .both: return "Edges + key" }
    }
}

enum SnapModifier: String, Codable, CaseIterable, Identifiable {
    case shift, control, option, command, controlOption, controlShift, commandOption, commandShift
    var id: String { rawValue }
    var flags: CGEventFlags {
        switch self {
        case .shift: return .maskShift
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .command: return .maskCommand
        case .controlOption: return [.maskControl, .maskAlternate]
        case .controlShift: return [.maskControl, .maskShift]
        case .commandOption: return [.maskCommand, .maskAlternate]
        case .commandShift: return [.maskCommand, .maskShift]
        }
    }
    var label: String {
        switch self {
        case .shift: return "⇧ Shift"; case .control: return "⌃ Control"; case .option: return "⌥ Option"; case .command: return "⌘ Command"
        case .controlOption: return "⌃⌥ Control + Option"; case .controlShift: return "⌃⇧ Control + Shift"
        case .commandOption: return "⌘⌥ Command + Option"; case .commandShift: return "⌘⇧ Command + Shift"
        }
    }
    static let activationChoices: [Self] = [.shift, .control, .option, .command]
    static let shortcutChoices: [Self] = [.controlOption, .controlShift]
}

struct SnapShortcut: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var keyCode: UInt16
    var modifier: SnapModifier
    /// A globally unique SnapLayoutZone ID, or the special action "undo".
    var action: String
}

struct SnapSettings: Codable, Equatable {
    var gap: Double = 0
    var activation: SnapActivation = .edge
    var modifier: SnapModifier = .shift
    var snapAssist = false
    var synchronizedResize = false
    var layouts: [SnapLayout] = SnapLayout.presets
    var displayLayouts: [String: String] = [:]
    var shortcuts: [SnapShortcut] = []

    func layout(forDisplay displayID: String) -> SnapLayout? {
        displayLayouts[displayID].flatMap { id in layouts.first { $0.id == id } }
    }

    static func displayID(_ screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return "default-display" }
        let id = CGDirectDisplayID(number.uint32Value)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
           let string = CFUUIDCreateString(kCFAllocatorDefault, uuid) {
            return string as String
        }
        return "display-\(id)"
    }

    mutating func normalize() {
        gap = min(40, max(0, gap.isFinite ? gap : 0))
        if !SnapModifier.activationChoices.contains(modifier) { modifier = .shift }
        // Keep preset IDs and zone IDs stable. Never alter custom layouts when
        // a monitor is unplugged; the assignment remains until reconnect.
        var seen = Set(SnapLayout.presets.map(\.id))
        var zoneIDs = Set(SnapLayout.presets.flatMap { $0.zones.map(\.id) })
        var customs: [SnapLayout] = []
        for var layout in layouts where seen.insert(layout.id).inserted {
            for i in layout.zones.indices {
                if !zoneIDs.insert(layout.zones[i].id).inserted { layout.zones[i].id = UUID().uuidString; zoneIDs.insert(layout.zones[i].id) }
            }
            layout.normalize()
            customs.append(layout)
            if customs.count == 30 { break }
        }
        layouts = SnapLayout.presets + customs
        let layoutIDs = Set(layouts.map(\.id))
        displayLayouts = displayLayouts.filter { layoutIDs.contains($0.value) }
        let validActions = Set(layouts.flatMap { $0.zones.map(\.id) }).union(["undo", "workspace-save"])
        var keyPairs = Set<String>()
        var shortcutIDs = Set<String>()
        shortcuts = Array(shortcuts.filter {
            validActions.contains($0.action) && SnapModifier.shortcutChoices.contains($0.modifier) &&
            keyPairs.insert("\($0.modifier.rawValue)-\($0.keyCode)").inserted && shortcutIDs.insert($0.id).inserted
        }.prefix(32))
    }
}

enum WindowSnapPreferences {
    static let key = "mend.windowSnap.settings.v2"
    static func load(defaults: UserDefaults = .standard) -> SnapSettings {
        guard let data = defaults.data(forKey: key), var value = try? JSONDecoder().decode(SnapSettings.self, from: data) else { return SnapSettings() }
        value.normalize()
        return value
    }
    static func save(_ settings: SnapSettings, defaults: UserDefaults = .standard) {
        var value = settings; value.normalize()
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}
