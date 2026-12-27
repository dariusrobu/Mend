import Foundation
import CoreGraphics
import Carbon

enum MenuBarZone: String, CaseIterable, Identifiable, Codable {
    case visible, hidden, alwaysHidden
    var id: String { rawValue }
    var title: String { switch self { case .visible: return "Visible"; case .hidden: return "Hidden"; case .alwaysHidden: return "Always Hidden" } }
    var icon: String { switch self { case .visible: return "eye"; case .hidden: return "eye.slash"; case .alwaysHidden: return "lock" } }
    var detail: String {
        switch self { case .visible: return "Stay in your menu bar"; case .hidden: return "Reveal with one click"; case .alwaysHidden: return "Reveal individually or by group" }
    }
}

struct MenuBarGroup: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var members: Set<String> = []
}

enum MenuBarPresentation: String, CaseIterable, Identifiable, Codable {
    case native, secondary
    var id: String { rawValue }
    var title: String { self == .native ? "Reveal in menu bar" : "Secondary bar" }
    var icon: String { self == .native ? "menubar.rectangle" : "rectangle.bottomthird.inset.filled" }
}

enum MenuBarSecondaryStyle: String, Codable, CaseIterable, Identifiable {
    case native, glass, transparent
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct MenuBarConfiguration: Codable, Equatable {
    var hidden: Set<String> = []
    var alwaysHidden: Set<String> = []
    var groups: [MenuBarGroup] = []
    var presentation: MenuBarPresentation = .native
    var hover = false
    var autoHideSeconds = 0
    var compact = false
    var shortcutEnabled = false
    var shortcutKey: UInt16 = UInt16(kVK_ANSI_M)
    var shortcutControlShift = false

    // Optional keys preserve configurations saved by Build 39 and earlier.
    var itemOrder: [String]?
    var secondaryStyle: MenuBarSecondaryStyle?
    var hideAfterUse: Bool?
    var effectiveStyle: MenuBarSecondaryStyle { secondaryStyle ?? .native }
    var automaticallyHideUsedItem: Bool { hideAfterUse ?? true }

    func ordered(_ ids: [String]) -> [String] {
        let rank = Dictionary((itemOrder ?? []).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        return ids.enumerated().sorted {
            let a = rank[$0.element] ?? Int.max, b = rank[$1.element] ?? Int.max
            return a == b ? $0.offset < $1.offset : a < b
        }.map(\.element)
    }
    mutating func reorder(_ id: String, before target: String?, known: [String]) {
        guard known.contains(id), target != id, target == nil || known.contains(target!) else { return }
        var seen = Set<String>()
        var list = ((itemOrder ?? []) + known).filter { seen.insert($0).inserted && $0 != id }
        if let target, let index = list.firstIndex(of: target) { list.insert(id, at: index) }
        else { list.append(id) }
        itemOrder = Array(list.prefix(500))
    }

    static let key = "mend.menuBar.configuration.v1"
    static let keyChoices: [(String, UInt16)] = [
        ("M", UInt16(kVK_ANSI_M)), ("B", UInt16(kVK_ANSI_B)), ("H", UInt16(kVK_ANSI_H)),
        ("U", UInt16(kVK_ANSI_U)), ("Space", UInt16(kVK_Space)), ("1", UInt16(kVK_ANSI_1)),
        ("2", UInt16(kVK_ANSI_2)), ("3", UInt16(kVK_ANSI_3))
    ]
    var chord: MendShortcutChord {
        .init(keyCode: shortcutKey, flags: shortcutControlShift ? [.maskControl, .maskShift] : [.maskControl, .maskAlternate])
    }
    var shortcutLabel: String {
        (shortcutControlShift ? "⌃⇧" : "⌃⌥") + (Self.keyChoices.first(where: { $0.1 == shortcutKey })?.0 ?? "?")
    }
    var concealed: Set<String> { hidden.union(alwaysHidden) }
    static func canManage(_ id: String, own: String) -> Bool {
        !id.isEmpty && id != own && !id.hasPrefix("com.apple.")
    }
    func zone(of id: String) -> MenuBarZone {
        if alwaysHidden.contains(id) { return .alwaysHidden }
        return hidden.contains(id) ? .hidden : .visible
    }
    mutating func move(_ id: String, to zone: MenuBarZone) {
        hidden.remove(id); alwaysHidden.remove(id)
        switch zone {
        case .visible:
            for index in groups.indices { groups[index].members.remove(id) }
        case .hidden: hidden.insert(id)
        case .alwaysHidden: alwaysHidden.insert(id)
        }
    }
    mutating func assign(_ id: String, group: String?) {
        guard concealed.contains(id) || group == nil else { return }
        guard group == nil || groups.contains(where: { $0.id == group }) else { return }
        for index in groups.indices { groups[index].members.remove(id) }
        if let group, let index = groups.firstIndex(where: { $0.id == group }) { groups[index].members.insert(id) }
    }
    mutating func normalize(own: String) {
        hidden = Set(hidden.filter { Self.canManage($0, own: own) })
        alwaysHidden = Set(alwaysHidden.filter { Self.canManage($0, own: own) })
        hidden.subtract(alwaysHidden)
        var used = Set<String>(), ids = Set<String>()
        groups = Array(groups.compactMap { old in
            var group = old
            group.name = String(group.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            guard !group.name.isEmpty, !group.id.isEmpty, ids.insert(group.id).inserted else { return nil }
            group.members.formIntersection(concealed)
            group.members.subtract(used); used.formUnion(group.members)
            return group
        }.prefix(16))
        if let itemOrder {
            var seen = Set<String>()
            self.itemOrder = Array(itemOrder.filter { Self.canManage($0, own: own) && seen.insert($0).inserted }.prefix(500))
        }
        if ![0, 3, 5, 10, 15, 30, 60].contains(autoHideSeconds) { autoHideSeconds = 0 }
        if !Self.keyChoices.contains(where: { $0.1 == shortcutKey }) { shortcutKey = UInt16(kVK_ANSI_M) }
    }
    static func load(defaults: UserDefaults, own: String) -> Self {
        var config = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }
            ?? Self(hidden: Set(defaults.stringArray(forKey: "hiddenBundles") ?? []))
        config.normalize(own: own); return config
    }
    func save(defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
    func hiddenNow(cleanupActive: Bool, regularRevealed: Bool, temporarilyRevealed: Set<String>) -> Set<String> {
        guard cleanupActive else { return [] }
        return (regularRevealed ? alwaysHidden : concealed).subtracting(temporarilyRevealed)
    }
    func toggledRevealed(_ ids: Set<String>, current: Set<String>) -> Set<String> {
        let target = ids.intersection(concealed)
        let visible = current.intersection(concealed)
        if target.isSubset(of: visible) { return visible.subtracting(target) }
        return visible.union(target)
    }

}
