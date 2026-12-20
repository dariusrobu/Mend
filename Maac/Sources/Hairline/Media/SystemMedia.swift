import AppKit
import SwiftUI

struct MediaSnapshot {
    let source: String
    let title: String
    let artist: String
    let artwork: NSImage?
    let playing: Bool
    let commands: Set<Int>
    let duration: Double?
    let elapsed: Double?
    let timestamp: String?
    let processID: Int?
    let itemID: String?

    var controls: MediaCommands { MediaCommands(enabled: commands, playing: playing) }
    var sourceName: String {
        switch source {
        case "com.apple.Safari", "com.apple.WebKit.GPU": return "Safari"
        case "com.apple.Music": return "Apple Music"
        case "com.spotify.client": return "Spotify"
        default: return source.split(separator: ".").last.map(String.init) ?? source
        }
    }
}

@MainActor
final class SystemMediaStore: ObservableObject {
    private struct MediaError: Error { let message: String }
    enum Status { case inactive, loading, empty, unavailable(String), ready(MediaSnapshot) }
    @Published private(set) var status: Status = .inactive
    @Published private(set) var busyCommand: Int?
    @Published private(set) var commandIssue: String?
    private var timer: Timer?
    private var inFlight = false
    private var lastDiagnosticState: String?

    private var scriptURL: URL { Bundle.main.resourceURL!.appendingPathComponent("mediaremote-adapter.pl") }
    private var frameworkURL: URL { Bundle.main.resourceURL!.appendingPathComponent("MediaRemoteAdapter.framework") }

    func activate() {
        guard timer == nil else { return }
        HairlineLog.record("media.activate")
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func deactivate() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        guard !inFlight else { return }
        guard FileManager.default.fileExists(atPath: scriptURL.path),
              FileManager.default.fileExists(atPath: frameworkURL.path) else {
            HairlineLog.record("media.refresh failed reason=adapter_missing")
            status = .unavailable("MediaRemote adapter is missing from this build.")
            return
        }
        inFlight = true
        if case .inactive = status { status = .loading }
        run([scriptURL.path, frameworkURL.path, "get"]) { [weak self] result in
            guard let self else { return }
            self.inFlight = false
            switch result {
            case .failure(let error):
                HairlineLog.record("media.refresh failed reason=\(error.message)")
                self.status = .unavailable(error.message)
            case .success(let data):
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let title = object["title"] as? String else {
                    self.commandIssue = nil
                    if self.lastDiagnosticState != "empty" {
                        HairlineLog.record("media.refresh empty")
                        self.lastDiagnosticState = "empty"
                    }
                    self.status = .empty
                    return
                }
                let rawCommands = object["supportedCommands"] as? [[String: Any]] ?? []
                let commands = Set(rawCommands.compactMap { item -> Int? in
                    guard item["enabled"] as? Bool == true else { return nil }
                    return item["id"] as? Int
                })
                let artwork = (object["artworkData"] as? String)
                    .flatMap { Data(base64Encoded: $0) }.flatMap { NSImage(data: $0) }
                let source = (object["parentApplicationBundleIdentifier"] as? String)
                    ?? (object["bundleIdentifier"] as? String) ?? "Unknown source"
                let playing = object["playing"] as? Bool ?? false
                if MediaFreshness.isLikelyStale(source: source, playing: playing,
                                               timestamp: object["timestamp"] as? String) {
                    if self.lastDiagnosticState != "stale:\(source)" {
                        HairlineLog.record("media.refresh stale_paused_source=\(source) timestamp=\(object["timestamp"] ?? "unknown") thresholdSeconds=\(Int(MediaFreshness.pausedSafariLimit)) action=hide_unresponsive_candidate")
                        self.lastDiagnosticState = "stale:\(source)"
                    }
                    self.commandIssue = nil
                    self.status = .empty
                    return
                }
                if case .ready(let previous) = self.status,
                   (previous.source != source || previous.title != title || previous.playing != playing) {
                    self.commandIssue = nil
                }
                let timestamp = object["timestamp"] as? String
                let processID = object["processIdentifier"] as? Int
                let itemID = object["uniqueIdentifier"].map { String(describing: $0) }
                let age = timestamp.flatMap { ISO8601DateFormatter().date(from: $0) }
                    .map { Int(Date().timeIntervalSince($0)) }
                let diagnosticState = "\(source)|\(title)|\(object["playing"] ?? "unknown")|\(commands.sorted())"
                if self.lastDiagnosticState != diagnosticState {
                    self.commandIssue = nil
                    let mapping = MediaCommands(enabled: commands, playing: playing)
                    HairlineLog.record("media.refresh ready source=\(source) pid=\(processID.map(String.init) ?? "nil") itemID=\(itemID ?? "nil") title=\(title) playing=\(playing) elapsed=\(object["elapsedTime"] ?? "nil") timestamp=\(timestamp ?? "nil") ageSeconds=\(age.map(String.init) ?? "nil") enabled=\(commands.sorted()) playPause=\(mapping.playPause.map(String.init) ?? "nil") backward=\(mapping.backward.map(String.init) ?? "nil") forward=\(mapping.forward.map(String.init) ?? "nil")")
                    self.lastDiagnosticState = diagnosticState
                }
                self.status = .ready(MediaSnapshot(
                    source: source,
                    title: title,
                    artist: object["artist"] as? String ?? "",
                    artwork: artwork,
                    playing: playing,
                    commands: commands,
                    duration: object["duration"] as? Double,
                    elapsed: object["elapsedTime"] as? Double,
                    timestamp: timestamp,
                    processID: processID,
                    itemID: itemID
                ))
            }
        }
    }

    func send(_ command: Int) {
        guard case .ready(let snapshot) = status else {
            HairlineLog.record("media.command ignored id=\(command) reason=no_ready_track")
            return
        }
        guard snapshot.commands.contains(command) else {
            HairlineLog.record("media.command ignored id=\(command) reason=unsupported enabled=\(snapshot.commands.sorted())")
            return
        }
        guard busyCommand == nil else { return }
        let requestID = String(UUID().uuidString.prefix(8))
        commandIssue = nil
        busyCommand = command
        let pid = snapshot.processID.map { String($0) } ?? "nil"
        let elapsed = snapshot.elapsed.map { String($0) } ?? "nil"
        HairlineLog.record("media.command requested request=\(requestID) id=\(command) source=\(snapshot.source) pid=\(pid) itemID=\(snapshot.itemID ?? "nil") playing=\(snapshot.playing) elapsed=\(elapsed) timestamp=\(snapshot.timestamp ?? "nil")")
        run([scriptURL.path, frameworkURL.path, "send", String(command)], diagnostic: true) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.busyCommand = nil
                HairlineLog.record("media.command failed request=\(requestID) id=\(command) reason=\(error.message)")
                self.status = .unavailable(error.message)
            case .success:
                HairlineLog.record("media.command adapter_accepted request=\(requestID) id=\(command) player_response=unknown")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.verify(command, against: snapshot, requestID: requestID, attempt: 1)
                }
            }
        }
    }

    private func verify(_ command: Int, against previous: MediaSnapshot, requestID: String, attempt: Int) {
        run([scriptURL.path, frameworkURL.path, "get", "--no-artwork"], diagnostic: true) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.busyCommand = nil
                HairlineLog.record("media.command verification_failed request=\(requestID) attempt=\(attempt) id=\(command) reason=\(error.message)")
                self.commandIssue = "Could not verify playback. Try again in the player."
            case .success(let data):
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.busyCommand = nil
                    self.commandIssue = "The player stopped reporting playback."
                    HairlineLog.record("media.command unconfirmed request=\(requestID) attempt=\(attempt) id=\(command) reason=no_current_media")
                    self.refresh()
                    return
                }
                let playing = object["playing"] as? Bool ?? false
                let title = object["title"] as? String ?? ""
                let elapsed = object["elapsedTime"] as? Double ?? 0
                let source = (object["parentApplicationBundleIdentifier"] as? String)
                    ?? (object["bundleIdentifier"] as? String) ?? "unknown"
                let processID = object["processIdentifier"] as? Int
                let itemID = object["uniqueIdentifier"].map { String(describing: $0) }
                let timestamp = object["timestamp"] as? String
                let sameSource = source == previous.source
                let changed: Bool
                switch command {
                case 0, 1, 2: changed = sameSource && playing != previous.playing
                default: changed = sameSource && (title != previous.title || abs(elapsed - (previous.elapsed ?? 0)) > 2)
                }
                let fields = [
                    "request=\(requestID)", "attempt=\(attempt)", "id=\(command)",
                    "source=\(source)", "sameSource=\(sameSource)",
                    "pid=\(processID.map { String($0) } ?? "nil")", "itemID=\(itemID ?? "nil")",
                    "title=\(title)", "playingBefore=\(previous.playing)", "playingAfter=\(playing)",
                    "elapsedBefore=\(previous.elapsed.map { String($0) } ?? "nil")", "elapsedAfter=\(elapsed)",
                    "timestampBefore=\(previous.timestamp ?? "nil")", "timestampAfter=\(timestamp ?? "nil")",
                    "changed=\(changed)"
                ]
                HairlineLog.record("media.command probe " + fields.joined(separator: " "))
                if !changed && attempt == 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                        self?.verify(command, against: previous, requestID: requestID, attempt: 2)
                    }
                    return
                }
                self.busyCommand = nil
                HairlineLog.record("media.command final request=\(requestID) id=\(command) result=\(changed ? "player_responded" : "player_did_not_respond")")
                if !changed { self.commandIssue = "The player did not respond. Open its media tab and retry." }
                self.refresh()
            }
        }
    }

    private func run(_ arguments: [String], diagnostic: Bool = false,
                     completion: @escaping (Result<Data, MediaError>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let operation = arguments.dropFirst(2).joined(separator: " ")
            let startedAt = Date()
            if diagnostic { HairlineLog.record("media.adapter.start operation=\(operation)") }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = arguments
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            let result: Result<Data, MediaError>
            do {
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                let errorData = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if diagnostic {
                    let stderr = String(data: errorData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    HairlineLog.record("media.adapter.exit operation=\(operation) pid=\(process.processIdentifier) exit=\(process.terminationStatus) durationMs=\(Int(Date().timeIntervalSince(startedAt) * 1000)) stdoutBytes=\(data.count) stderr=\(String(stderr.prefix(500)))")
                }
                if process.terminationStatus == 0 { result = .success(data) }
                else {
                    let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    result = .failure(MediaError(message: message?.isEmpty == false ? message! : "MediaRemote adapter exited with code \(process.terminationStatus)."))
                }
            } catch {
                if diagnostic { HairlineLog.record("media.adapter.launch_failed operation=\(operation) reason=\(error.localizedDescription)") }
                result = .failure(MediaError(message: error.localizedDescription))
            }
            Task { @MainActor in completion(result) }
        }
    }
}

struct SystemMediaView: View {
    @ObservedObject var store: SystemMediaStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(HairlineStyle.accent)
                Text("NOW PLAYING").font(.system(size: 11, weight: .semibold)).tracking(1.7)
                Spacer()
            }
            switch store.status {
            case .inactive, .loading:
                ProgressView("Checking system playback…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .empty:
                emptyState("Nothing playing", "Start audio or video in Safari, Music, Spotify, or another app.")
            case .unavailable(let reason):
                emptyState("Playback unavailable", reason)
            case .ready(let track):
                if let issue = store.commandIssue {
                    Text(issue).font(.caption).foregroundStyle(HairlineStyle.accent).lineLimit(2)
                }
                HStack(spacing: 13) {
                    artwork(track).frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(track.sourceName.uppercased())
                            .font(.system(size: 10, weight: .bold)).tracking(1.5)
                            .foregroundStyle(HairlineStyle.accent)
                        Text(track.title).font(.system(size: 17, weight: .semibold))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(track.artist.isEmpty ? "Media playback" : track.artist)
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HairlineStyle.card, in: RoundedRectangle(cornerRadius: 19))
                timeline(track)
                HStack(spacing: 18) {
                    Spacer()
                    if let command = track.controls.backward {
                        control(command, symbol: command == 18 ? "gobackward.15" : "backward.end.fill",
                                description: command == 18 ? "Back 15 seconds" : "Previous track")
                    }
                    Button {
                        if let command = track.controls.playPause { store.send(command) }
                    } label: {
                        Group {
                            if let command = track.controls.playPause, store.busyCommand == command {
                                ProgressView().controlSize(.small).tint(.white)
                            } else {
                                Image(systemName: track.playing ? "pause.fill" : "play.fill")
                                    .font(.system(size: 16, weight: .medium))
                            }
                        }
                            .frame(width: 40, height: 40)
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(HairlinePressStyle())
                    .disabled(track.controls.playPause == nil || store.busyCommand != nil)
                    .help(track.controls.playPause == nil ? "Playback control unavailable for this source" : (track.playing ? "Pause" : "Play"))
                    if let command = track.controls.forward {
                        control(command, symbol: command == 17 ? "goforward.15" : "forward.end.fill",
                                description: command == 17 ? "Forward 15 seconds" : "Next track")
                    }
                    Spacer()
                }
                Spacer(minLength: 0)
            }
        }.padding(16)
    }

    private func artwork(_ track: MediaSnapshot) -> some View {
        Group {
            if let image = track.artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 30, weight: .light))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(HairlineStyle.accent.opacity(0.15))
            }
        }
        .frame(width: 96, height: 96)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private func timeline(_ track: MediaSnapshot) -> some View {
        if let duration = track.duration, duration > 0, let elapsed = track.elapsed {
            let fraction = min(max(elapsed / duration, 0), 1)
            VStack(spacing: 5) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(HairlineStyle.accent)
                            .frame(width: max(4, geometry.size.width * fraction))
                    }
                }.frame(height: 4)
                HStack {
                    Text(time(elapsed))
                    Spacer()
                    Text(time(duration))
                }.font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func time(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        return "\(value / 60):\(String(format: "%02d", value % 60))"
    }

    private func control(_ id: Int, symbol: String, description: String) -> some View {
        Button { store.send(id) } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 40, height: 40)
        }
        .buttonStyle(HairlinePressStyle())
        .disabled(store.busyCommand != nil)
        .help(description)
    }

    private func emptyState(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 11) {
            Image(systemName: "music.note")
                .font(.system(size: 27, weight: .light))
                .foregroundStyle(HairlineStyle.accent)
                .frame(width: 62, height: 62)
                .background(HairlineStyle.card, in: RoundedRectangle(cornerRadius: 18))
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 280)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
