import Foundation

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
