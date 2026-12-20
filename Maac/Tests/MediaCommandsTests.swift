import Foundation

@main
struct MediaCommandsTests {
    static func main() {
        let safariPaused = MediaCommands(enabled: [0, 1, 17, 18], playing: false)
        precondition(safariPaused.playPause == 0)
        precondition(safariPaused.backward == 18 && safariPaused.forward == 17)
        let safariPlaying = MediaCommands(enabled: [0, 1, 17, 18], playing: true)
        precondition(safariPlaying.playPause == 1)
        let toggleOnly = MediaCommands(enabled: [2, 4, 5], playing: true)
        precondition(toggleOnly.playPause == 2)
        precondition(toggleOnly.backward == 5 && toggleOnly.forward == 4)
        precondition(MediaCommands(enabled: [], playing: false).playPause == nil)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let old = ISO8601DateFormatter().string(from: now.addingTimeInterval(-3 * 60 * 60))
        let recent = ISO8601DateFormatter().string(from: now.addingTimeInterval(-60))
        let justUnderLimit = ISO8601DateFormatter().string(from: now.addingTimeInterval(-14 * 60))
        let justOverLimit = ISO8601DateFormatter().string(from: now.addingTimeInterval(-16 * 60))
        precondition(MediaFreshness.isLikelyStale(source: "com.apple.Safari", playing: false, timestamp: old, now: now))
        precondition(!MediaFreshness.isLikelyStale(source: "com.apple.Safari", playing: false, timestamp: recent, now: now))
        precondition(!MediaFreshness.isLikelyStale(source: "com.apple.Safari", playing: false, timestamp: justUnderLimit, now: now))
        precondition(MediaFreshness.isLikelyStale(source: "com.apple.Safari", playing: false, timestamp: justOverLimit, now: now))
        precondition(!MediaFreshness.isLikelyStale(source: "com.apple.Safari", playing: true, timestamp: old, now: now))
        precondition(!MediaFreshness.isLikelyStale(source: "com.apple.Music", playing: false, timestamp: old, now: now))
        print("Media command tests passed")
    }
}
