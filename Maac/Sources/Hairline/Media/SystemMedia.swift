import AppKit
import SwiftUI
import ImageIO

struct MediaSnapshot: Equatable {
    let source: String
    let title: String
    let artist: String
    let artwork: NSImage?
    let sourceIcon: NSImage?
    let playing: Bool
    let commands: Set<Int>
    let duration: Double?
    let elapsed: Double?
    let timestamp: String?
    let processID: Int?
    let itemID: String?

    func replacingArtwork(_ value: NSImage?, sourceIcon icon: NSImage? = nil, keepSourceIcon: Bool = true) -> Self {
        Self(source: source, title: title, artist: artist, artwork: value, sourceIcon: keepSourceIcon ? sourceIcon : icon,
             playing: playing, commands: commands, duration: duration, elapsed: elapsed, timestamp: timestamp,
             processID: processID, itemID: itemID)
    }

    var controls: MediaCommands { MediaCommands(enabled: commands, playing: playing) }
    var sourceName: String { MediaSourceCatalog.name(source) }
    var controlState: MediaControlState {
        MediaControlState(source: source, itemID: itemID, title: title, playing: playing,
                          elapsed: elapsed, commands: commands)
    }
}

@MainActor
final class SystemMediaStore: ObservableObject {
    private struct MediaError: Error { let message: String }
    enum Status: Equatable { case inactive, loading, empty, unavailable(String), ready(MediaSnapshot) }
    @Published private(set) var status: Status = .inactive
    @Published private(set) var busyCommand: Int?
    @Published private(set) var commandIssue: String?
    private var timer: Timer?
    private var policy = MediaPollingPolicy()
    private var generation = 0
    private var inFlight = false
    private var cachedArtworkEncoded: String?
    private var artworkTask: Task<Void, Never>?
    private var cachedArtwork: NSImage?
    private var cachedSource: String?
    private var cachedSourceIcon: NSImage?
    private var streamProcess: Process?
    private var streamOutput: Pipe?
    private var streamDecoder = MediaStreamDecoder()
    private var streamStartup: DispatchWorkItem?
    private var streamSawFrame = false
    private var diagnosticStatus = ""

    private var scriptURL: URL { Bundle.main.resourceURL!.appendingPathComponent("mediaremote-adapter.pl") }
    private var frameworkURL: URL { Bundle.main.resourceURL!.appendingPathComponent("MediaRemoteAdapter.framework") }
    private var adapterExists: Bool {
        FileManager.default.fileExists(atPath: scriptURL.path) && FileManager.default.fileExists(atPath: frameworkURL.path)
    }
    /// A compact text-only consumer never receives artwork from the adapter.
    /// Full-size artwork thumbnail decoding is isolated from the event loop,
    /// bounded and stale generations cannot publish after mode/source changes.
    private func artwork(from encoded: String?) -> NSImage? {
        guard policy.needsArtwork, let encoded, encoded.utf8.count <= 8 * 1024 * 1024 else {
            artworkTask?.cancel(); artworkTask = nil
            cachedArtworkEncoded = nil; cachedArtwork = nil
            return nil
        }
        if encoded == cachedArtworkEncoded { return cachedArtwork }
        artworkTask?.cancel()
        cachedArtworkEncoded = encoded
        cachedArtwork = nil
        let token = generation
        artworkTask = Task { [weak self] in
            let thumbnail = await Task.detached(priority: .utility) { () -> CGImage? in
                guard let data = Data(base64Encoded: encoded),
                      let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 440,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary)
            }.value
            guard let self, !Task.isCancelled, self.generation == token,
                  self.policy.needsArtwork, self.cachedArtworkEncoded == encoded,
                  let thumbnail, case .ready(let track) = self.status else { return }
            let image = NSImage(cgImage: thumbnail, size: .zero)
            self.cachedArtwork = image
            self.publish(.ready(track.replacingArtwork(image)))
        }
        return nil
    }
    private func icon(for source: String) -> NSImage? {
        guard policy.needsArtwork else { return nil }
        if cachedSource == source { return cachedSourceIcon }
        cachedSource = source
        let bundleID = source == "com.apple.WebKit.GPU" ? "com.apple.Safari" : source
        cachedSourceIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        return cachedSourceIcon
    }

    func snapshot(preferredSource: String) -> MediaSnapshot? {
        if case .ready(let track) = status, MediaSourceCatalog.matches(track.source, preferred: preferredSource) { return track }
        return nil
    }
    @discardableResult
    func openSource(_ track: MediaSnapshot) -> Bool {
        let source = MediaSourceCatalog.canonical(track.source)
        guard source != "Unknown source" else { return false }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: source).first {
            return app.activate(options: [])
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source) else { return false }
        return NSWorkspace.shared.open(url)
    }

    func activate(for consumer: MediaPollingPolicy.Consumer) {
        let wasActive = policy.isActive
        let artworkMode = policy.needsArtwork
        guard policy.activate(consumer) else { return }
        HairlineLog.record("media.activate consumer=\(consumer)")
        if wasActive && artworkMode != policy.needsArtwork { stopStream() }
        if !wasActive || streamProcess == nil { startStream() }
    }

    func deactivate(for consumer: MediaPollingPolicy.Consumer) {
        let artworkMode = policy.needsArtwork
        guard policy.deactivate(consumer) else { return }
        if policy.isActive {
            if artworkMode && !policy.needsArtwork {
                clearArtwork()
                if case .ready(let track) = status { publish(.ready(track.replacingArtwork(nil, keepSourceIcon: false))) }
                stopStream(); startStream()
            }
            configureFallbackTimer()
            return
        }
        generation += 1
        inFlight = false
        stopStream()
        timer?.invalidate(); timer = nil
        clearArtwork()
        diagnosticStatus = ""
        if busyCommand != nil { busyCommand = nil }
        if commandIssue != nil { commandIssue = nil }
        publish(.inactive)
    }

    private func clearArtwork() {
        artworkTask?.cancel(); artworkTask = nil
        cachedArtworkEncoded = nil; cachedArtwork = nil; cachedSource = nil; cachedSourceIcon = nil
    }

    private func publish(_ value: Status) { if status != value { status = value } }

    /// The pinned adapter implements a native event-driven JSON stream.
    /// Exactly one shared process while either consumer is active; periodic
    /// snapshots only on fallback when native streaming fails.
    private func startStream() {
        guard policy.isActive, streamProcess == nil else { return }
        guard adapterExists else {
            publish(.unavailable("MediaRemote adapter is missing from this build."))
            configureFallbackTimer()
            return
        }
        timer?.invalidate(); timer = nil
        streamDecoder = MediaStreamDecoder()
        streamSawFrame = false
        let token = generation
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [scriptURL.path, frameworkURL.path, "stream", "--debounce=150"] + (policy.needsArtwork ? [] : ["--no-artwork"])
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            let bytes = handle.availableData
            if bytes.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { [weak self, weak process] in
                guard let self, let process, self.generation == token, self.streamProcess === process else { return }
                self.consumeStream(bytes)
            }
        }
        process.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token, self.streamProcess === ended else { return }
                self.streamFailed(reason: "exited")
            }
        }
        do {
            try process.run()
            streamProcess = process
            streamOutput = pipe
            if case .inactive = status { publish(.loading) }
            HairlineLog.record("media.stream started")
            let startup = DispatchWorkItem { [weak self, weak process] in
                guard let self, let process, self.generation == token, self.streamProcess === process,
                      !self.streamSawFrame else { return }
                self.streamFailed(reason: "startup_timeout")
            }
            streamStartup = startup
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: startup)
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            HairlineLog.record("media.stream fallback reason=launch_failed")
            refresh()
            configureFallbackTimer()
        }
    }
    private func consumeStream(_ bytes: Data) {
        let frames = streamDecoder.append(bytes)
        if streamDecoder.overflowed { streamFailed(reason: "oversized_frame"); return }
        guard let latest = frames.last else { return }
        if !streamSawFrame {
            streamSawFrame = true
            streamStartup?.cancel(); streamStartup = nil
            HairlineLog.record("media.stream initial_snapshot")
        }
        apply(latest)
    }
    private func stopStream() {
        streamStartup?.cancel(); streamStartup = nil
        streamOutput?.fileHandleForReading.readabilityHandler = nil
        streamOutput = nil
        let prior = streamProcess
        streamProcess = nil
        if let prior, prior.isRunning { prior.terminate() }
        streamDecoder = MediaStreamDecoder()
        streamSawFrame = false
    }
    private func streamFailed(reason: String) {
        stopStream()
        HairlineLog.record("media.stream fallback reason=\(reason)")
        if policy.isActive { refresh(); configureFallbackTimer() }
    }

    private func configureFallbackTimer() {
        guard streamProcess == nil, policy.isActive else { timer?.invalidate(); timer = nil; return }
        let activity: MediaPollingPolicy.Activity
        switch status {
        case .ready: activity = .ready
        case .unavailable: activity = .unavailable
        default: activity = .idle
        }
        guard let interval = policy.interval(for: activity) else { return }
        if timer?.timeInterval == interval { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = interval * 0.1
    }

    private static func controlState(from object: [String: Any]) -> MediaControlState? {
        guard let title = object["title"] as? String, !title.isEmpty else { return nil }
        let source = (object["parentApplicationBundleIdentifier"] as? String)
            ?? (object["bundleIdentifier"] as? String) ?? "Unknown source"
        let rawCommands = object["supportedCommands"] as? [[String: Any]] ?? []
        let commands = Set(rawCommands.compactMap { item -> Int? in
            guard item["enabled"] as? Bool == true else { return nil }
            return item["id"] as? Int
        })
        return MediaControlState(source: source, itemID: object["uniqueIdentifier"].flatMap { $0 is NSNull ? nil : String(describing: $0) },
                                 title: title, playing: object["playing"] as? Bool ?? false,
                                 elapsed: object["elapsedTime"] as? Double, commands: commands)
    }

    private func apply(_ object: [String: Any]) {
        guard let control = Self.controlState(from: object),
              !MediaFreshness.isLikelyStale(source: control.source, playing: control.playing,
                                            timestamp: object["timestamp"] as? String) else {
            if diagnosticStatus != "empty" { HairlineLog.record("media.snapshot empty"); diagnosticStatus = "empty" }
            clearArtwork()
            publish(.empty)
            return
        }
        if case .ready(let previous) = status,
           (previous.source != control.source || previous.title != control.title || previous.playing != control.playing),
           commandIssue != nil { commandIssue = nil }
        let diagnostic = "ready|\(control.playing)|\(control.commands.sorted())"
        if diagnostic != diagnosticStatus {
            // No media title/artist, item ID, process ID, timestamps or raw
            // adapter output in persistent diagnostics.
            HairlineLog.record("media.snapshot ready playing=\(control.playing) enabled_commands=\(control.commands.sorted())")
            diagnosticStatus = diagnostic
        }
        publish(.ready(MediaSnapshot(source: control.source, title: control.title,
            artist: object["artist"] as? String ?? "", artwork: artwork(from: object["artworkData"] as? String),
            sourceIcon: icon(for: control.source), playing: control.playing, commands: control.commands,
            duration: object["duration"] as? Double, elapsed: control.elapsed, timestamp: object["timestamp"] as? String,
            processID: object["processIdentifier"] as? Int, itemID: control.itemID)))
    }

    func refresh() {
        guard policy.isActive, !inFlight else { return }
        guard streamProcess == nil else { return }
        guard adapterExists else { publish(.unavailable("Playback adapter unavailable.")); configureFallbackTimer(); return }
        inFlight = true
        let token = generation
        if case .inactive = status { publish(.loading) }
        run([scriptURL.path, frameworkURL.path, "get"] + (policy.needsArtwork ? [] : ["--no-artwork"])) { [weak self] result in
            guard let self, self.policy.isActive, self.generation == token else { return }
            self.inFlight = false
            guard self.streamProcess == nil else { return }
            switch result {
            case .failure:
                self.publish(.unavailable("Playback unavailable. Open your media player and retry."))
                HairlineLog.record("media.fallback query_failed")
            case .success(let data):
                let object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
                self.apply(object)
            }
            self.configureFallbackTimer()
        }
    }

    func send(_ command: Int) {
        guard policy.isActive, case .ready(let snapshot) = status,
              snapshot.commands.contains(command), busyCommand == nil else { return }
        let expected = snapshot.controlState
        let token = generation
        commandIssue = nil; busyCommand = command
        // Explicit click only: recheck the player/item and supported command.
        // The adapter's global command isn't targetable.
        probe { [weak self] current in
            guard let self, self.policy.isActive, self.generation == token else { return }
            guard let current, MediaCommandVerification.canSend(command, expected: expected, current: current) else {
                self.busyCommand = nil
                self.commandIssue = "Playback changed or the control is unavailable. Try again."
                self.refresh()
                return
            }
            self.run([self.scriptURL.path, self.frameworkURL.path, "send", String(command)]) { [weak self] result in
                guard let self, self.policy.isActive, self.generation == token else { return }
                switch result {
                case .failure:
                    self.busyCommand = nil
                    self.commandIssue = "Could not send this playback command."
                    HairlineLog.record("media.command failed id=\(command)")
                case .success:
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        self?.verify(command, before: current, attempt: 1, generation: token)
                    }
                }
            }
        }
    }

    /// A Radiaal action is explicit user interaction. Do not start a
    /// persistent media stream just to deliver a single playback command.
    func performQuickAction(_ requested: Int) {
        guard [2, 4, 5].contains(requested), adapterExists, busyCommand == nil else { return }
        let token = generation
        busyCommand = requested
        commandIssue = nil
        probe { [weak self] expected in
            guard let self, self.generation == token else { return }
            guard let expected else { self.busyCommand = nil; return }
            let commands = MediaCommands(enabled: expected.commands, playing: expected.playing)
            let selected: Int? = requested == 2 ? commands.playPause :
                requested == 4 ? commands.forward : commands.backward
            guard let command = selected else { self.busyCommand = nil; return }
            self.probe { [weak self] current in
                guard let self, self.generation == token else { return }
                guard let current, MediaCommandVerification.canSend(command, expected: expected, current: current) else {
                    self.busyCommand = nil; return
                }
                self.run([self.scriptURL.path, self.frameworkURL.path, "send", String(command)]) { [weak self] _ in
                    guard let self, self.generation == token else { return }
                    self.busyCommand = nil
                    if self.policy.isActive { self.refresh() }
                }
            }
        }
    }

    private func probe(_ completion: @escaping (MediaControlState?) -> Void) {
        run([scriptURL.path, frameworkURL.path, "get", "--no-artwork"]) { result in
            if case .success(let data) = result,
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                completion(Self.controlState(from: object))
            } else { completion(nil) }
        }
    }

    private func verify(_ command: Int, before: MediaControlState, attempt: Int, generation token: Int) {
        guard policy.isActive, generation == token else { return }
        probe { [weak self] after in
            guard let self, self.policy.isActive, self.generation == token else { return }
            let changed = after.map { MediaCommandVerification.responded(command, before: before, after: $0) } ?? false
            if !changed && attempt == 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.verify(command, before: before, attempt: 2, generation: token)
                }
                return
            }
            self.busyCommand = nil
            HairlineLog.record("media.command result id=\(command) confirmed=\(changed)")
            if !changed { self.commandIssue = "The player did not confirm the command. Open its media tab and retry." }
            self.refresh()
        }
    }

    private func run(_ arguments: [String], completion: @escaping (Result<Data, MediaError>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let result: Result<Data, MediaError>
            do {
                try process.run()
                let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 6, execute: timeout)
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                timeout.cancel()
                if process.terminationStatus == 0 { result = .success(data) }
                else { result = .failure(MediaError(message: "Media adapter command failed.")) }
            } catch { result = .failure(MediaError(message: "Media adapter unavailable.")) }
            Task { @MainActor in completion(result) }
        }
    }
}

struct SystemMediaView: View {
    @ObservedObject var store: SystemMediaStore
    var preferredSource = ""
    private var selectedStatus: SystemMediaStore.Status {
        if case .ready = store.status, store.snapshot(preferredSource: preferredSource) == nil { return .empty }
        return store.status
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(HairlineStyle.accent)
                Text("NOW PLAYING").font(.system(size: 11, weight: .semibold)).tracking(1.7)
                Spacer()
            }
            switch selectedStatus {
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
                    Button { store.openSource(track) } label: { artwork(track).frame(width: 96, height: 96) }
                        .buttonStyle(.plain).help("Open " + track.sourceName)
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
            } else if let icon = track.sourceIcon {
                Image(nsImage: icon).resizable().scaledToFit().padding(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(HairlineStyle.accent.opacity(0.10))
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
