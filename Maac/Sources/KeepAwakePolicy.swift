import Foundation

enum KeepAwakeMode: String, Codable, CaseIterable, Identifiable {
    case system, display
    var id: String { rawValue }
    var title: String { self == .system ? "Mac only" : "Mac + display" }
}
struct KeepAwakeApp: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var path: String
}
struct KeepAwakePreferences: Codable, Equatable {
    var minutes = 30
    var indefinite = false
    var mode: KeepAwakeMode = .system
    var onlyOnPower = false
    var batteryProtection = true
    var minimumBattery = 20
    var automaticOnPower = false
    var apps: [KeepAwakeApp] = []
    var shortcutEnabled: Bool?
    var usesShortcut: Bool { shortcutEnabled ?? false }
    mutating func normalize() {
        minutes = min(1440,max(1,minutes)); minimumBattery = min(80,max(5,minimumBattery))
        var ids = Set<String>()
        apps = Array(apps.filter { !$0.id.isEmpty && ids.insert($0.id).inserted }.prefix(24))
    }
}
struct KeepAwakePower: Equatable {
    enum Source: String { case external, battery, unknown }
    var source: Source = .unknown
    var percent: Int?
    var description: String {
        switch source {
        case .external: return "Power connected"
        case .battery: return percent.map { "Battery · \($0)%" } ?? "Battery level unavailable"
        case .unknown: return "Power source unavailable"
        }
    }
}
struct KeepAwakePolicy {
    static func block(_ p: KeepAwakePreferences, power: KeepAwakePower) -> String? {
        if p.onlyOnPower && power.source != .external { return "Connect external power" }
        if p.batteryProtection && power.source == .unknown { return "Power source unavailable" }
        if p.batteryProtection && power.source == .battery {
            guard let percent = power.percent else { return "Battery level unavailable" }
            if percent <= p.minimumBattery { return "Battery safeguard · \(percent)%" }
        }
        return nil
    }
    static func automaticMatch(_ p: KeepAwakePreferences,power: KeepAwakePower,running: Set<String>) -> Bool {
        (p.automaticOnPower && power.source == .external) || p.apps.contains { running.contains($0.id) }
    }
    // A user stop or expiration wins over an already-matching automatic rule.
    // The automatic rule can start again only after it becomes false, then true.
    struct AutomaticGate {
        private(set) var suppressed = false
        mutating func stop(match: Bool) { suppressed = match }
        mutating func shouldStart(match: Bool, allowed: Bool) -> Bool {
            if !match { suppressed = false }
            return match && allowed && !suppressed
        }
    }
}

/// PID alone is not a process identity: a completed render may have its PID
/// reused by an unrelated process before Mend receives its exit notification.
struct KeepAwakeProcessIdentity: Equatable, Hashable, Identifiable {
    var pid: Int32
    var startedSeconds: UInt64
    var startedMicroseconds: UInt64
    var name: String
    var id: Int32 { pid }
    func matches(_ other: Self?) -> Bool {
        guard let other else { return false }
        return pid == other.pid && startedSeconds == other.startedSeconds && startedMicroseconds == other.startedMicroseconds
    }
}
