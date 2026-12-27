import Foundation

// Independent, idempotent subscriptions for the two visible media surfaces.
struct MediaPollingPolicy {
    enum Consumer: Hashable { case desktop, hairline, hairlineCompact, dockPreview }
    enum Activity { case ready, idle, unavailable }
    private(set) var consumers: Set<Consumer> = []
    var isActive: Bool { !consumers.isEmpty }
    var needsArtwork: Bool { consumers.contains(.desktop) || consumers.contains(.hairline) }
    mutating func activate(_ consumer: Consumer) -> Bool { consumers.insert(consumer).inserted }
    mutating func deactivate(_ consumer: Consumer) -> Bool { consumers.remove(consumer) != nil }
    func interval(for activity: Activity) -> TimeInterval? {
        guard isActive else { return nil }
        if consumers.contains(.hairline) { return 3 }
        if consumers == [.hairlineCompact] { return activity == .ready ? 10 : 30 }
        switch activity {
        case .ready: return 3
        case .idle: return 6
        case .unavailable: return 12
        }
    }
}

struct MediaCommands {
    let enabled: Set<Int>
    let playing: Bool

    var playPause: Int? {
        if playing { return enabled.contains(1) ? 1 : (enabled.contains(2) ? 2 : nil) }
        return enabled.contains(0) ? 0 : (enabled.contains(2) ? 2 : nil)
    }

    var backward: Int? {
        enabled.contains(5) ? 5 : (enabled.contains(18) ? 18 : nil)
    }

    var forward: Int? {
        enabled.contains(4) ? 4 : (enabled.contains(17) ? 17 : nil)
    }
}

enum MediaFreshness {
    // Safari can keep a paused Now Playing entry after its media tab stops responding.
    // Treat its timestamp as a display hint, not proof that the tab still exists.
    static let pausedSafariLimit: TimeInterval = 15 * 60

    static func isLikelyStale(source: String, playing: Bool, timestamp: String?, now: Date = Date()) -> Bool {
        guard !playing, source == "com.apple.Safari" || source == "com.apple.WebKit.GPU",
              let timestamp, let date = ISO8601DateFormatter().date(from: timestamp) else { return false }
        return now.timeIntervalSince(date) > pausedSafariLimit
    }
}

/// Pinned adapter's newline-delimited stream protocol. Full payload replaces
/// state; diffs merge and null removes keys. An initial diff is never displayed.
struct MediaStreamDecoder {
    private var buffer = Data()
    private var current: [String: Any] = [:]
    private var hasFullFrame = false
    private(set) var overflowed = false
    private let maxBytes = 16 * 1024 * 1024

    mutating func append(_ bytes: Data) -> [[String: Any]] {
        guard !overflowed else { return [] }
        buffer.append(bytes)
        var frames: [[String: Any]] = []
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            guard line.count <= maxBytes else { overflowed = true; break }
            guard let packet = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  packet["type"] as? String == "data",
                  let diff = packet["diff"] as? Bool,
                  let payload = packet["payload"] as? [String: Any] else { continue }
            if !diff { current = [:]; hasFullFrame = true }
            guard hasFullFrame else { continue }
            for (key, value) in payload {
                if value is NSNull { current.removeValue(forKey: key) } else { current[key] = value }
            }
            frames.append(current)
        }
        if buffer.count > maxBytes || overflowed {
            buffer.removeAll(); current.removeAll(); hasFullFrame = false; overflowed = true
        }
        return frames
    }
}

struct MediaControlState: Equatable {
    let source: String
    let itemID: String?
    let title: String
    let playing: Bool
    let elapsed: Double?
    let commands: Set<Int>
}

enum MediaCommandVerification {
    static func canSend(_ command: Int, expected: MediaControlState, current: MediaControlState) -> Bool {
        guard current.source == expected.source, current.source != "Unknown source", current.commands.contains(command) else { return false }
        if command == 0 && current.playing { return false }
        if command == 1 && !current.playing { return false }
        if command == 2 && current.playing != expected.playing { return false }
        if let a = expected.itemID, let b = current.itemID { return a == b }
        return !expected.title.isEmpty && expected.title == current.title
    }
    static func responded(_ command: Int, before: MediaControlState, after: MediaControlState) -> Bool {
        guard before.source == after.source else { return false }
        switch command {
        case 0: return !before.playing && after.playing
        case 1: return before.playing && !after.playing
        case 2: return before.playing != after.playing
        case 4, 5:
            if let a = before.itemID, let b = after.itemID, a != b { return true }
            if !after.title.isEmpty && before.title != after.title { return true }
            if let a = before.elapsed, let b = after.elapsed, a > 3 && b < a - 3 { return true }
            return false
        case 17:
            guard let a = before.elapsed, let b = after.elapsed else { return false }
            return b - a > 5
        case 18:
            guard let a = before.elapsed, let b = after.elapsed else { return false }
            return a - b > 5
        default: return false
        }
    }
}

enum MediaSourceCatalog {
    static let knownSources = ["com.apple.Music", "com.spotify.client", "com.apple.Safari", "com.google.Chrome",
        "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser", "com.apple.podcasts",
        "org.videolan.vlc", "com.colliderli.iina", "com.apple.QuickTimePlayerX"]
    static func canonical(_ source: String) -> String {
        source == "com.apple.WebKit.GPU" ? "com.apple.Safari" : source
    }
    static func matches(_ source: String, preferred: String) -> Bool {
        preferred.isEmpty || canonical(source) == canonical(preferred)
    }

    static func name(_ source: String) -> String {
        switch source {
        case "com.apple.Safari", "com.apple.WebKit.GPU": return "Safari"
        case "com.apple.Music": return "Apple Music"
        case "com.spotify.client": return "Spotify"
        case "com.google.Chrome": return "Google Chrome"
        case "com.microsoft.edgemac": return "Microsoft Edge"
        case "org.mozilla.firefox": return "Firefox"
        case "com.brave.Browser": return "Brave"
        case "com.apple.podcasts": return "Podcasts"
        case "org.videolan.vlc": return "VLC"
        case "com.colliderli.iina": return "IINA"
        case "com.apple.QuickTimePlayerX": return "QuickTime Player"
        case "Unknown source": return source
        default: return source.split(separator: ".").last.map(String.init) ?? source
        }
    }
}

enum MediaTimeline {
    /// Last position actually reported by the player. Never invent or advance
    /// a value when the source provides no finite duration/elapsed pair.
    static func reportedProgress(duration: Double?, elapsed: Double?) -> Double? {
        guard let duration, let elapsed, duration.isFinite, elapsed.isFinite,
              duration > 0, elapsed >= 0, elapsed <= duration else { return nil }
        return elapsed / duration
    }
}
