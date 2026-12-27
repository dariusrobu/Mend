import Foundation
import CoreGraphics

enum MendLateralSide: String, Codable, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
enum MendLateralAlignment: String, Codable, CaseIterable, Identifiable {
    case top, middle, bottom
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
enum MendLateralVisibility: String, Codable, CaseIterable, Identifiable {
    case permanent, hover, click, shortcut
    var id: String { rawValue }
    var title: String {
        switch self {
        case .permanent: "Always visible"
        case .hover: "Hover"
        case .click: "Click edge tab"
        case .shortcut: "Keyboard shortcut"
        }
    }
    var symbol: String {
        switch self {
        case .permanent: "rectangle.righthalf.inset.filled"
        case .hover: "cursorarrow.motionlines"
        case .click: "cursorarrow.click"
        case .shortcut: "keyboard"
        }
    }
    func instruction(side: MendLateralSide) -> String {
        switch self {
        case .permanent: "Edge stays visible on your selected side."
        case .hover: "Move the pointer over the slim tab at the " + side.rawValue + " edge. Move away to hide it."
        case .click: "Click the slim tab at the " + side.rawValue + " edge. Use Close on the panel to hide it."
        case .shortcut: "Press the shortcut to open or close Edge from any app."
        }
    }
}
enum MendLateralShortcutKey: String, Codable, CaseIterable, Identifiable {
    case e = "E", g = "G", b = "B", f10 = "F10"
    var id: String { rawValue }
    var keyCode: UInt16 {
        switch self { case .e: 14; case .g: 5; case .b: 11; case .f10: 109 }
    }
}
enum MendLateralShortcutModifiers: String, Codable, CaseIterable, Identifiable {
    case controlOption = "⌃⌥", commandShift = "⌘⇧", commandOption = "⌘⌥", commandControl = "⌃⌘"
    var id: String { rawValue }
    var flags: CGEventFlags {
        switch self {
        case .controlOption: [.maskControl, .maskAlternate]
        case .commandShift: [.maskCommand, .maskShift]
        case .commandOption: [.maskCommand, .maskAlternate]
        case .commandControl: [.maskCommand, .maskControl]
        }
    }
}
enum MendLateralSurface: String, Codable, CaseIterable, Identifiable {
    case glass, transparent, solid
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
enum MendLateralSectionKind: String, Codable, CaseIterable, Identifiable {
    case apps, folders, files, links, glance, shelf, controls
    var id: String { rawValue }
    var title: String {
        switch self {
        case .apps: "Quick Launch"
        case .folders: "Folders"
        case .files: "Files"
        case .links: "Links"
        case .glance: "System Glance"
        case .shelf: "Shared Shelf"
        case .controls: "Quick Controls"
        }
    }
    var explanation: String {
        switch self {
        case .apps: "Favorite apps, one click away"
        case .folders: "Open your project and other folders"
        case .files: "Open individual files"
        case .links: "Open favorite websites"
        case .glance: "Live system metrics when visible"
        case .shelf: "The same temporary file shelf as Hairline"
        case .controls: "Timer, volume and brightness"
        }
    }
    var acceptsReferences: Bool { [.apps, .folders, .files, .links].contains(self) }
    var symbol: String {
        switch self {
        case .apps: "app.dashed"
        case .folders: "folder.fill"
        case .files: "doc.fill"
        case .links: "link"
        case .glance: "gauge.with.dots.needle.67percent"
        case .shelf: "tray.and.arrow.down"
        case .controls: "slider.horizontal.3"
        }
    }
}
enum MendLateralMetric: String, Codable, CaseIterable, Identifiable {
    case cpu, ram, gpu, storage, power, download, upload, battery, swap, thermal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .ram: "RAM"
        case .gpu: "GPU"
        case .storage: "Storage"
        case .power: "Power"
        case .download: "Download"
        case .upload: "Upload"
        case .battery: "Battery"
        case .swap: "Swap"
        case .thermal: "Thermal"
        }
    }
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .ram: "memorychip"
        case .gpu: "display"
        case .storage: "internaldrive"
        case .power: "bolt"
        case .download: "arrow.down"
        case .upload: "arrow.up"
        case .battery: "battery.75percent"
        case .swap: "arrow.left.arrow.right"
        case .thermal: "thermometer.medium"
        }
    }
}

struct MendLateralItem: Codable, Equatable, Identifiable {
    var id = UUID()
    var value: String
    var name: String
    var section: MendLateralSectionKind

    static func make(section: MendLateralSectionKind, value: String, name: String = "") -> Self? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 16_384, section.acceptsReferences else { return nil }
        let url: URL
        let inferred: String
        if section == .links {
            guard let parsed = URLComponents(string: value),
                  let scheme = parsed.scheme?.lowercased(), ["https","http"].contains(scheme),
                  let host = parsed.host, !host.isEmpty, parsed.user == nil, parsed.password == nil,
                  let target = parsed.url else { return nil }
            url = target; inferred = host
        } else {
            guard value.hasPrefix("/") else { return nil }
            url = URL(fileURLWithPath: value).standardizedFileURL
            // A saved path is a reference. Never enumerate, move or delete the file.
            inferred = section == .apps ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
        }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(value: section == .links ? url.absoluteString : url.path,
                    name: String((label.isEmpty ? inferred : label).prefix(120)), section: section)
    }

    var target: URL? {
        guard let checked = Self.make(section: section, value: value, name: name) else { return nil }
        return section == .links ? URL(string: checked.value) : URL(fileURLWithPath: checked.value)
    }
}

struct MendLateralSection: Codable, Equatable, Identifiable {
    var kind: MendLateralSectionKind
    var enabled = false
    var collapsed = false
    var items: [MendLateralItem] = []
    var id: MendLateralSectionKind { kind }
}

struct MendLateralPanelOptions: Codable, Equatable {
    static let key = "mend.desktop.lateralPanel.v1"
    static let widthRange = 76.0...240.0
    static let revealRange = 0.0...0.8
    static let hideRange = 0.1...2.0
    var version = 1
    var enabled = false
    /// nil means primary; never overwrite a configured disconnected ID.
    var displayID: String?
    var displayName: String?
    var side: MendLateralSide = .right
    var alignment: MendLateralAlignment = .middle
    var width = 112.0
    var visibility: MendLateralVisibility = .permanent
    // Optional fields preserve the original v1 Codable document.
    var shortcutKey: MendLateralShortcutKey? = nil
    var shortcutModifiers: MendLateralShortcutModifiers? = nil
    var resolvedShortcutKey: MendLateralShortcutKey { shortcutKey ?? .e }
    var resolvedShortcutModifiers: MendLateralShortcutModifiers { shortcutModifiers ?? .controlOption }
    var aboveApps = false
    var hideFullscreen = true
    var revealDelay = 0.12
    var hideDelay = 0.4
    var showLabels = false
    var surface: MendLateralSurface = .glass
    var opacity = 0.88
    var metrics: [MendLateralMetric] = [.cpu,.ram,.gpu]
    var sections: [MendLateralSection] = [
        .init(kind: .apps, enabled: true), .init(kind: .folders), .init(kind: .files),
        .init(kind: .links), .init(kind: .glance, enabled: true)
    ]

    var visibleSections: [MendLateralSection] { sections.filter(\.enabled) }
    var shouldPresent: Bool { enabled && !visibleSections.isEmpty }
    var overlaysApps: Bool { visibility != .permanent || aboveApps }
    var wantsStorage: Bool {
        visibleSections.contains { $0.kind == .glance && !$0.collapsed } && metrics.contains(.storage)
    }
    func section(_ kind: MendLateralSectionKind) -> MendLateralSection {
        sections.first(where: { $0.kind == kind }) ?? .init(kind: kind)
    }
    mutating func updateSection(_ kind: MendLateralSectionKind, _ update: (inout MendLateralSection) -> Void) {
        if let index = sections.firstIndex(where: { $0.kind == kind }) { update(&sections[index]) }
    }
    mutating func moveSection(_ kind: MendLateralSectionKind, by delta: Int) {
        guard let index = sections.firstIndex(where: { $0.kind == kind }), sections.indices.contains(index+delta) else { return }
        sections.swapAt(index,index+delta)
    }
    mutating func addItem(_ item: MendLateralItem) {
        updateSection(item.section) { section in
            guard section.items.count < 64, !section.items.contains(where: { $0.value == item.value }) else { return }
            section.items.append(item); section.enabled = true; section.collapsed = false
        }
    }
    mutating func moveItem(_ id: UUID, in kind: MendLateralSectionKind, by delta: Int) {
        updateSection(kind) { section in
            guard let index = section.items.firstIndex(where: { $0.id == id }), section.items.indices.contains(index+delta) else { return }
            section.items.swapAt(index,index+delta)
        }
    }
    mutating func normalize() {
        func bounded(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(range.upperBound,max(range.lowerBound,value)) : fallback
        }
        width = bounded(width,Self.widthRange,112)
        revealDelay = bounded(revealDelay,Self.revealRange,0.12)
        hideDelay = bounded(hideDelay,Self.hideRange,0.4)
        opacity = bounded(opacity,0.12...1,0.88)
        displayID = displayID.flatMap { $0.isEmpty ? nil : String($0.prefix(300)) }
        displayName = displayName.map { String($0.prefix(120)) }
        var seenMetrics = Set<MendLateralMetric>()
        metrics = metrics.filter { seenMetrics.insert($0).inserted }
        var seen = Set<MendLateralSectionKind>()
        sections = sections.filter { seen.insert($0.kind).inserted }
        for kind in MendLateralSectionKind.allCases where !seen.contains(kind) { sections.append(.init(kind:kind)) }
        var itemIDs = Set<UUID>()
        for index in sections.indices {
            let kind = sections[index].kind
            guard kind.acceptsReferences else { sections[index].items=[]; continue }
            var paths = Set<String>()
            sections[index].items = Array(sections[index].items.compactMap { item -> MendLateralItem? in
                guard item.section == kind, let valid = MendLateralItem.make(section:kind,value:item.value,name:item.name),
                      paths.insert(valid.value).inserted,itemIDs.insert(item.id).inserted else { return nil }
                var result = valid; result.id = item.id; return result
            }.prefix(64))
        }
    }
    static func migrated(defaults: UserDefaults) -> Self {
        var result = Self()
        let prefix = "mend.desktop.lateralPanel."
        result.enabled = defaults.bool(forKey:prefix+"enabled")
        result.side = MendLateralSide(rawValue:defaults.string(forKey:prefix+"side") ?? "") ?? .right
        result.alignment = MendLateralAlignment(rawValue:defaults.string(forKey:prefix+"vertical") ?? "") ?? .middle
        // New installs get a slightly roomier optional panel; the upgraded
        // one preserves the explicitly selected legacy width and layering.
        if defaults.object(forKey:prefix+"size") != nil || result.enabled {
            result.width = defaults.string(forKey:prefix+"size") == "large" ? 88 : 76
        }
        let quick = defaults.object(forKey:prefix+"quickActive") == nil || defaults.bool(forKey:prefix+"quickActive")
        let glance = defaults.object(forKey:prefix+"glanceActive") == nil || defaults.bool(forKey:prefix+"glanceActive")
        let paths = defaults.stringArray(forKey:prefix+"quickApps") ?? []
        result.updateSection(.apps) { section in
            section.enabled = quick
            section.items = paths.compactMap { MendLateralItem.make(section:.apps,value:$0) }
        }
        result.updateSection(.glance) { $0.enabled = glance }
        result.metrics = (defaults.stringArray(forKey:prefix+"metrics") ?? ["cpu","ram","gpu"]).compactMap(MendLateralMetric.init(rawValue:))
        if defaults.stringArray(forKey:prefix+"order")?.first == "glance" {
            result.sections = [result.section(.glance),result.section(.apps),result.section(.folders),result.section(.files),result.section(.links)]
        }
        result.normalize()
        return result
    }
}

enum MendLateralDisplaySelection {
    static func resolve(requested: String?, connected: [String], primary: String?) -> String? {
        if let requested, connected.contains(requested) { return requested }
        if let primary, connected.contains(primary) { return primary }
        return connected.first
    }
}
enum MendLateralPanelGeometry {
    static func estimatedHeight(_ config: MendLateralPanelOptions) -> CGFloat {
        var height: CGFloat = 16
        for section in config.visibleSections {
            height += 25
            if !section.collapsed {
                if section.kind == .glance { height += CGFloat(max(1,config.metrics.count))*40 }
                else if section.kind == .shelf { height += 120 }
                else if section.kind == .controls { height += 106 }
                else { height += CGFloat(max(1,section.items.count)) * (config.width < 122 && config.showLabels ? 58 : 44) }
            }
            height += 5
        }
        return max(40,height)
    }
    static func frame(visible: CGRect, config: MendLateralPanelOptions) -> CGRect {
        guard !visible.isEmpty else { return .zero }
        let width = min(max(1,visible.width),config.width)
        let height = min(visible.height,estimatedHeight(config))
        let x = config.side == .left ? visible.minX : visible.maxX-width
        let y: CGFloat = switch config.alignment {
        case .top: visible.maxY-height
        case .middle: visible.midY-height/2
        case .bottom: visible.minY
        }
        return CGRect(x:x,y:y,width:width,height:height)
    }
    static func hotspot(frame: CGRect, side: MendLateralSide) -> CGRect {
        // Use the safe visible edge, not the physical side that may already
        // be occupied by a native left/right Dock or another display.
        let width = min(7,frame.width)
        let height = min(48, frame.height)
        return CGRect(x:side == .left ? frame.minX : frame.maxX-width,
                      y:frame.midY-height/2,width:width,height:height)
    }
    static func coversDisplay(window: CGRect, display: CGRect) -> Bool {
        guard !display.isEmpty, !window.isEmpty else { return false }
        let overlap = window.intersection(display)
        return overlap.width >= display.width-3 && overlap.height >= display.height-3 &&
            abs(window.minX-display.minX) <= 5 && abs(window.minY-display.minY) <= 5 &&
            abs(window.maxX-display.maxX) <= 5 && abs(window.maxY-display.maxY) <= 5
    }
}
/// Hidden shortcut-only panels have no visible surface to suppress. The
/// next explicit reveal is nevertheless checked against current fullscreen.
enum MendEdgeFullscreenPolicy {
    static func needsBackgroundCheck(config: MendLateralPanelOptions, shown: Bool, manuallyHidden: Bool) -> Bool {
        guard config.shouldPresent && config.hideFullscreen else { return false }
        if shown { return true }
        switch config.visibility {
        case .shortcut: return false
        case .permanent: return !manuallyHidden
        case .hover, .click: return true // edge tab must be hidden in fullscreen
        }
    }
    static let activationDelay: TimeInterval = 0.18
    static let spaceDelay: TimeInterval = 0.40
}

enum MendLateralPointerIntent: Equatable { case reveal, keep, hide, idle }
enum MendLateralHoverPolicy {
    static func intent(config: MendLateralPanelOptions, fullscreen: Bool, visible: Bool, point: CGPoint, frame: CGRect) -> MendLateralPointerIntent {
        guard config.shouldPresent, config.visibility == .hover, !frame.isEmpty,
              !(fullscreen && config.hideFullscreen) else { return visible ? .hide : .idle }
        let edge = MendLateralPanelGeometry.hotspot(frame:frame,side:config.side)
        if visible { return frame.insetBy(dx:-3,dy:-3).contains(point) || edge.contains(point) ? .keep : .hide }
        return edge.contains(point) ? .reveal : .idle
    }
}
