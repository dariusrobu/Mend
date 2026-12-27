import AppKit
import SwiftUI
import CoreAudio
import AudioToolbox
import AVFoundation
import os.lock

// Original implementation of Apple's CoreAudio HAL tap API (macOS 14.2+).
// See https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps
// No audio is stored; taps exist only when an active stream is intentionally attenuated.

struct MendAudioDevice: Identifiable, Equatable {
    let id: AudioObjectID
    let uid: String
    let name: String
}
struct MendAudioApplication: Identifiable, Equatable {
    let id: String
    let name: String
    let processes: [AudioObjectID]
    let activeProcesses: [AudioObjectID]
    var running: Bool { !activeProcesses.isEmpty }
    var controllable: Bool = false
}
private struct MendAudioSnapshot: Equatable {
    var devices: [MendAudioDevice] = []
    var current: AudioObjectID = 0
    var master: Double?
    var masterMuted: Bool?
    var applications: [MendAudioApplication] = []
    var applied: Set<String> = []
    var errors: [String: String] = [:]
}
private enum MendHAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }
    static func value<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                         _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                         _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
                         initial: T) -> T? {
        var address = address(selector, scope, element)
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &result) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        return status == noErr && size == MemoryLayout<T>.size ? result : nil
    }
    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var ref: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ref) == noErr else { return nil }
        return ref as String?
    }
    static func ids(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = address(selector, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size > 0, size <= 1_000_000, Int(size) % MemoryLayout<AudioObjectID>.size == 0 else { return [] }
        var list = Array(repeating: AudioObjectID(0), count: Int(size) / MemoryLayout<AudioObjectID>.size)
        let status = list.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr else { return [] }
        return Array(list.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }
    static func set<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                       _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain, value: T) -> Bool {
        var address = address(selector, scope, element)
        var writable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(id, &address, &writable) == noErr, writable.boolValue else { return false }
        var mutable = value
        return withUnsafePointer(to: &mutable) {
            AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size), $0) == noErr
        }
    }
    static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> [UInt32] {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size, size < 65_536 else { return [] }
        let memory = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { memory.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, memory) == noErr else { return [] }
        let list = UnsafeMutableAudioBufferListPointer(memory.assumingMemoryBound(to: AudioBufferList.self))
        return list.map(\.mNumberChannels)
    }
    static func outputDevices() -> [MendAudioDevice] {
        ids(system, kAudioHardwarePropertyDevices).compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID), !uid.hasPrefix("com.robu.Mend.AudioTap."),
                  channels(id, kAudioObjectPropertyScopeOutput).reduce(0, +) > 0,
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return MendAudioDevice(id: id, uid: uid, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func defaultOutput() -> AudioObjectID {
        value(system, kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID(0)) ?? 0
    }
    static func canSet(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       _ scope: AudioObjectPropertyScope, _ channel: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> Bool {
        var address = address(selector, scope, channel)
        var writable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(id, &address, &writable) == noErr && writable.boolValue
    }
    static func volume(_ id: AudioObjectID) -> Double? {
        if canSet(id, kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput),
           let v = value(id, kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, initial: Float32(0)) { return Double(v) }
        let count = min(32, channels(id, kAudioObjectPropertyScopeOutput).reduce(0,+))
        guard count > 0 else { return nil }
        let values = (1...count).compactMap { channel -> Float32? in
            guard canSet(id, kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, channel) else { return nil }
            return value(id, kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, channel, initial: Float32(0))
        }
        return values.isEmpty ? nil : Double(values.reduce(0,+)) / Double(values.count)
    }
    static func setVolume(_ id: AudioObjectID, _ amount: Double) -> Bool {
        let v = Float32(min(1, max(0, amount)))
        if set(id, kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, value: v) { return true }
        let count = min(32, channels(id, kAudioObjectPropertyScopeOutput).reduce(0,+))
        guard count > 0 else { return false }
        var any = false
        for channel in 1...count {
            if set(id, kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, channel, value: v) { any = true }
        }
        return any
    }
    static func mute(_ id: AudioObjectID) -> Bool? {
        guard canSet(id, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput) else { return nil }
        return value(id, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, initial: UInt32(0)).map { $0 != 0 }
    }
    static func setMute(_ id: AudioObjectID, _ mute: Bool) -> Bool {
        set(id, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, value: UInt32(mute ? 1 : 0))
    }
    @available(macOS 14.2, *)
    static func processes(bundleFilter: Set<String>?, includeNames: Bool) -> [MendAudioApplication] {
        if let bundleFilter, bundleFilter.isEmpty { return [] }
        var grouped: [String: (name: String, processes: [AudioObjectID], active: [AudioObjectID])] = [:]
        let thisPID = ProcessInfo.processInfo.processIdentifier
        for process in ids(system, kAudioHardwarePropertyProcessObjectList) {
            // While the menu/settings are hidden, skip metadata and running-state
            // reads for every bundle without a saved non-unity level.
            guard let bundle = string(process, kAudioProcessPropertyBundleID), !bundle.isEmpty,
                  bundleFilter?.contains(bundle) ?? true,
                  let pid = value(process, kAudioProcessPropertyPID, initial: pid_t(0)),
                  pid > 0, pid != thisPID else { continue }
            let running = value(process, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) == 1
            var previous = grouped[bundle] ?? (bundle, [], [])
            if includeNames, running, previous.name == bundle {
                // Group names stay truthful even for helper audio processes.
                previous.name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? bundle
            }
            previous.processes.append(process)
            if running { previous.active.append(process) }
            grouped[bundle] = previous
        }
        let apps = grouped.map { MendAudioApplication(id: $0.key, name: $0.value.name, processes: $0.value.processes.sorted(), activeProcesses: $0.value.active.sorted()) }
        return includeNames ? apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : apps
    }
}

// A tap-only aggregate contains no physical input whatsoever. Playback uses a
// separate output-only AVAudioEngine, including on duplex hardware.
@available(macOS 14.2, *)
private final class MendAudioTap {
    private var tap: AudioObjectID = 0
    private var aggregate: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    private var started = false
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var ring: MendAudioRenderRing?
    private var observer: NSObjectProtocol?
    private let initialGain: Float
    let processes: [AudioObjectID]
    let device: AudioObjectID
    private let onFailure: () -> Void
    private var lastActivity: (writes: UInt64, reads: UInt64) = (0,0)
    private var stalledTicks = 0

    init(processes: [AudioObjectID], device: MendAudioDevice, gain: Float, onFailure: @escaping () -> Void) throws {
        self.processes = processes
        self.device = device.id
        self.initialGain = gain
        self.onFailure = onFailure
        do { try start() } catch { stop(); throw error }
    }
    func update(_ next: Float) { ring?.update(next) }
    private func start() throws {
        guard !processes.isEmpty, MendHAL.defaultOutput() == device else { throw Failure("No active process on the selected output") }
        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Mend application volume"
        description.uuid = UUID()
        description.isPrivate = true
        // Native route restored when IO stops or the process exits.
        description.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(description, &tap), "Create per-app tap")
        guard let format = MendHAL.value(tap, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription()),
              format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32,
              format.mChannelsPerFrame == 2, format.mSampleRate >= 8_000, format.mSampleRate <= 192_000,
              let sourceFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.mSampleRate,
                                               channels: 2, interleaved: false) else {
            throw Failure("This application's audio format is unsupported")
        }
        // Apple's tap sample: an aggregate of just one private process tap.
        // Never include a physical subdevice or microphone.
        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Mend private input tap",
            kAudioAggregateDeviceUIDKey: "com.robu.Mend.AudioTap." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
            kAudioAggregateDeviceTapAutoStartKey: true
        ]
        try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregate), "Create private tap input")
        var tapListAddress = MendHAL.address(kAudioAggregateDevicePropertyTapList)
        var tapList: CFArray?
        var listSize = UInt32(MemoryLayout<CFArray?>.size)
        guard AudioObjectGetPropertyData(aggregate, &tapListAddress, 0, nil, &listSize, &tapList) == noErr,
              let attached = tapList as? [String],
              attached.map({ $0.lowercased() }) == [description.uuid.uuidString.lowercased()] else {
            throw Failure("The private input did not attach the expected application tap")
        }
        let input = MendHAL.channels(aggregate, kAudioObjectPropertyScopeInput)
        let output = MendHAL.channels(aggregate, kAudioObjectPropertyScopeOutput)
        guard (input == [2] || input == [1,1]), output.reduce(0,+) == 0 else {
            throw Failure("The application tap input layout is unsupported")
        }
        let inputs = MendHAL.ids(aggregate, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)
        guard !inputs.isEmpty, inputs.allSatisfy({ id in
            guard let f = MendHAL.value(id, kAudioStreamPropertyVirtualFormat, initial: AudioStreamBasicDescription()) else { return false }
            return f.mFormatID == kAudioFormatLinearPCM && f.mBitsPerChannel == 32 &&
                f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && abs(f.mSampleRate-format.mSampleRate) < 1
        }) else { throw Failure("The private tap requires matching Float32 audio") }

        let bridge = MendAudioRenderRing(capacity: Int(format.mSampleRate / 5),
                                         prefill: max(256, Int(format.mSampleRate / 100)), gain: initialGain)
        ring = bridge
        let playback = AVAudioEngine()
        let node = AVAudioSourceNode(format: sourceFormat) { silence, _, frames, buffers in
            let audible = bridge.render(buffers, frameCount: Int(frames))
            silence.pointee = ObjCBool(!audible)
            return noErr
        }
        engine = playback; sourceNode = node
        playback.attach(node)
        playback.connect(node, to: playback.mainMixerNode, format: sourceFormat)
        // Explicitly bind this engine to the original default output. This does not
        // change the system default or enable the engine's hardware input.
        guard let audioUnit = playback.outputNode.audioUnit else { throw Failure("No playback output") }
        var expected = device, prior = AudioObjectID(0), priorSize = UInt32(MemoryLayout<AudioObjectID>.size)
        if AudioUnitGetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &prior, &priorSize) != noErr || prior != device {
            try check(AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                           &expected, UInt32(MemoryLayout<AudioObjectID>.size)), "Select private playback device")
        }
        playback.prepare()
        do { try playback.start() } catch { throw Failure("Playback unavailable: \(error.localizedDescription)") }
        var actual = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard playback.isRunning,
              AudioUnitGetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &actual, &size) == noErr,
              actual == device, MendHAL.defaultOutput() == device else {
            throw Failure("Playback did not reach the original output; native audio is unchanged")
        }

        // Start muted capture only AFTER the replacement playback engine is running.
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, source, _, _, _ in
            bridge.write(source)
        }, "Create tap reader")
        guard let proc else { throw Failure("No application tap reader") }
        try check(AudioDeviceStart(aggregate, proc), "Begin application audio; check System Audio Recording permission")
        started = true
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: playback, queue: nil) { [weak self] _ in
            // Device changes invalidate the tap route. Tear down on control queue,
            // never try to repair an engine from a real-time callback.
            self?.onFailure()
        }
    }
    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        // Release source mute FIRST, before stopping replacement playback.
        if let proc {
            if started { _ = AudioDeviceStop(aggregate, proc) }
            _ = AudioDeviceDestroyIOProcID(aggregate, proc)
        }
        started = false; proc = nil
        if aggregate != 0 { _ = AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != 0 { _ = AudioHardwareDestroyProcessTap(tap); tap = 0 }
        engine?.stop()
        if let engine, let sourceNode { engine.detach(sourceNode) }
        sourceNode = nil; engine = nil; ring = nil
    }
    var healthy: Bool {
        guard started, engine?.isRunning == true, let ring else { return false }
        let current = ring.activity()
        if current.writes == lastActivity.writes || current.reads == lastActivity.reads { stalledTicks += 1 }
        else { stalledTicks = 0 }
        lastActivity = current
        // Both callbacks must continue; stop native mute promptly on a dead route.
        return stalledTicks < 3
    }
    deinit { stop() }
    private func check(_ rc: OSStatus, _ operation: String) throws {
        guard rc == noErr else { throw Failure("\(operation) (\(rc))") }
    }
    struct Failure: LocalizedError {
        let message: String
        init(_ text: String) { message = text }
        var errorDescription: String? { message }
    }
}

private final class MendAudioBackend {
    private let queue = DispatchQueue(label: "com.robu.Mend.audio-control", qos: .userInitiated)
    private var levels: [String: MendAppAudioLevel] = [:]
    private var running = false
    private var visible = false
    private var taps: [String: AnyObject] = [:]
    private var failures: [String: String] = [:]
    private var listeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var discoveryListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var processListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var masterListeners: [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var pending: DispatchWorkItem?
    private var pendingDemand: MendAudioRefreshDemand = []
    private var observedProcessIDs: Set<AudioObjectID> = []
    private var knownDevices: [MendAudioDevice] = []
    private var lastPublished: MendAudioSnapshot?
    private var knownApplications: [MendAudioApplication] = []
    private var knownOutput: AudioObjectID = 0
    private var previousMaster: Double?
    private var previousMute: Bool?
    private var watchdog: DispatchSourceTimer?
    private var tapTokens: [String: UUID] = [:]
    var deliver: ((MendAudioSnapshot) -> Void)?
    var userHUD: ((Double) -> Void)?
    func start(_ preferences: [String: MendAppAudioLevel]) {
        queue.async { [self] in
            guard !running else { return }
            levels = preferences
            running = true
            add(MendHAL.system, MendHAL.address(kAudioHardwarePropertyDefaultOutputDevice), demand: .topology, into: &listeners)
            add(MendHAL.system, MendHAL.address(kAudioHardwarePropertyDevices), demand: .topology, into: &listeners)
            refresh(.all)
        }
    }
    func stop() {
        queue.async { [self] in teardown() }
    }
    private func teardown() {
        running = false; visible = false; pending?.cancel(); pending = nil; pendingDemand = []
        stopAllTaps()
        stopWatchdog()
        previousMaster = nil; previousMute = nil
        remove(&listeners); remove(&discoveryListeners); remove(&processListeners); remove(&masterListeners)
        knownApplications = []; knownDevices = []; knownOutput = 0; failures = [:]; levels = [:]
        observedProcessIDs = []; lastPublished = nil
    }
    func setVisible(_ value: Bool) {
        queue.async { [self] in
            guard running, visible != value else { return }
            visible = value
            schedule([.sessions,.presentation])
        }
    }
    private var adjustedIDs: Set<String> { Set(levels.compactMap { $0.value.needsTap ? $0.key : nil }) }
    func reload(_ preferences: [String: MendAppAudioLevel], explicitRetry: String? = nil) {
        queue.async { [self] in
            guard running, levels != preferences || explicitRetry != nil else { return }
            let before = adjustedIDs
            let hasTap = explicitRetry.flatMap { taps[$0] } != nil
            levels = preferences
            let after = adjustedIDs
            if let explicitRetry { failures.removeValue(forKey: explicitRetry) }
            failures = failures.filter { after.contains($0.key) }
            if #available(macOS 14.2, *) {
                for (id, object) in taps {
                    guard let tap = object as? MendAudioTap else { continue }
                    let level = levels[id] ?? MendAppAudioLevel()
                    if level.needsTap { tap.update(level.gain) }
                    else { tap.stop(); taps[id] = nil; tapTokens[id] = nil }
                }
            }
            updateWatchdog()
            if MendAudioDiscoveryPolicy.shouldReconcile(old: before, new: after, hasTap: hasTap,
                                                         explicitRetry: explicitRetry != nil) {
                schedule([.sessions,.presentation])
            } else {
                // In-place renderer gain update; no HAL process/device walk.
                publish()
            }
        }
    }
    func userRefresh() {
        queue.async { [self] in schedule(.all) }
    }
    func retry(_ id: String) {
        queue.async { [self] in failures.removeValue(forKey: id); schedule([.sessions,.presentation]) }
    }
    func master(_ volume: Double) {
        queue.async { [self] in
            guard running else { return }
            _ = MendHAL.setVolume(MendHAL.defaultOutput(), volume)
            schedule(.master)
        }
    }
    func step(_ delta: Double) {
        queue.async { [self] in
            guard running else { return }
            let id = MendHAL.defaultOutput()
            guard let v = MendHAL.volume(id) else { return }
            let next = min(1, max(0, v + delta))
            _ = MendHAL.setVolume(id, next)
            schedule(.master)
        }
    }
    func toggleMute() {
        queue.async { [self] in
            guard running else { return }
            let id = MendHAL.defaultOutput()
            guard let muted = MendHAL.mute(id) else { return }
            _ = MendHAL.setMute(id, !muted)
            schedule(.master)
        }
    }
    func selectOutput(_ id: AudioObjectID) {
        queue.async { [self] in
            guard running, knownDevices.contains(where: { $0.id == id }) else { return }
            stopAllTaps() // Fail-open before changing the route.
            failures.removeAll()
            _ = MendHAL.set(MendHAL.system, kAudioHardwarePropertyDefaultOutputDevice, value: id)
            schedule(.topology)
        }
    }
    private func schedule(_ demand: MendAudioRefreshDemand) {
        guard running else { return }
        pendingDemand.formUnion(demand)
        guard pending == nil else { return }
        let next = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            self.pending = nil
            let requested = self.pendingDemand
            self.pendingDemand = []
            self.refresh(requested)
        }
        pending = next
        // At most one coalesced work item, never a polling timer.
        queue.asyncAfter(deadline: .now() + .milliseconds(90), execute: next)
    }
    private func add(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress, demand: MendAudioRefreshDemand,
                     into list: inout [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]) {
        var address = address
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.schedule(demand) }
        if AudioObjectAddPropertyListenerBlock(id, &address, queue, block) == noErr { list.append((id,address,block)) }
    }
    @available(macOS 14.2, *)
    private func updateProcessListeners(_ requested: Set<AudioObjectID>) {
        // Preserve unchanged listeners. Remember attempted IDs even on unsupported
        // selectors to avoid retry churn for every unrelated audio event.
        guard requested != observedProcessIDs else { return }
        for (id, addr, block) in processListeners where !requested.contains(id) {
            var a = addr
            _ = AudioObjectRemovePropertyListenerBlock(id, &a, queue, block)
        }
        processListeners.removeAll { !requested.contains($0.0) }
        for id in requested.subtracting(observedProcessIDs) {
            add(id, MendHAL.address(kAudioProcessPropertyIsRunningOutput), demand: .sessions, into: &processListeners)
            add(id, MendHAL.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput), demand: .sessions, into: &processListeners)
        }
        observedProcessIDs = requested
    }
    private func remove(_ list: inout [(AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]) {
        for (id, addr, block) in list {
            var addr = addr
            _ = AudioObjectRemovePropertyListenerBlock(id, &addr, queue, block)
        }
        list.removeAll()
    }
    private func stopAllTaps() {
        if #available(macOS 14.2, *) {
            for object in taps.values { (object as? MendAudioTap)?.stop() }
        }
        taps.removeAll(); tapTokens.removeAll()
        stopWatchdog()
    }
    private func stopWatchdog() {
        watchdog?.cancel(); watchdog = nil
    }
    private func updateWatchdog() {
        // Only while a changed active session is actually tapped, to fail open
        // if replacement playback unexpectedly stops without a notification.
        guard !taps.isEmpty else { stopWatchdog(); return }
        guard watchdog == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now()+1, repeating: .seconds(1), leeway: .milliseconds(500))
        source.setEventHandler { [weak self] in
            guard let self, self.running else { return }
            var changed = false
            if #available(macOS 14.2, *) {
                for (id, object) in self.taps {
                    if let tap = object as? MendAudioTap, !tap.healthy {
                        tap.stop(); self.taps[id] = nil; self.tapTokens[id] = nil
                        self.failures[id] = "Playback stopped; native audio restored."
                        changed = true
                    }
                }
            }
            if self.taps.isEmpty { self.stopWatchdog() }
            if changed { self.schedule(.presentation) }
        }
        watchdog = source; source.resume()
    }
    private func refresh(_ requested: MendAudioRefreshDemand) {
        guard running else { return }
        var demand = requested
        if demand.contains(.topology) {
            let output = MendHAL.defaultOutput()
            let devices = MendHAL.outputDevices()
            if knownDevices != devices {
                knownDevices = devices
                demand.formUnion(.sessions)
            }
            if output != knownOutput {
                stopAllTaps(); failures.removeAll()
                remove(&masterListeners)
                knownOutput = output
                previousMaster = nil; previousMute = nil
                demand.formUnion([.master,.sessions])
                if output != 0 {
                    let channels = min(32, MendHAL.channels(output, kAudioObjectPropertyScopeOutput).reduce(0,+))
                    for selector in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
                        add(output, MendHAL.address(selector, kAudioObjectPropertyScopeOutput), demand: .master, into: &masterListeners)
                        if channels > 0 {
                            for channel in 1...channels {
                                add(output, MendHAL.address(selector, kAudioObjectPropertyScopeOutput, channel), demand: .master, into: &masterListeners)
                            }
                        }
                    }
                    add(output, MendHAL.address(kAudioDevicePropertyStreamConfiguration,kAudioObjectPropertyScopeOutput),
                        demand: [.topology,.master], into: &masterListeners)
                }
            }
        }
        let output = knownOutput
        if demand.contains(.sessions), #available(macOS 14.2, *) {
            let adjusted = adjustedIDs
            let wants = MendAudioDiscoveryPolicy.wantsSessions(visible: visible, adjusted: adjusted)
            if wants {
                if discoveryListeners.isEmpty {
                    add(MendHAL.system, MendHAL.address(kAudioHardwarePropertyProcessObjectList), demand: .sessions, into: &discoveryListeners)
                }
            } else if !discoveryListeners.isEmpty { remove(&discoveryListeners) }
            let apps = wants ? MendHAL.processes(bundleFilter: MendAudioDiscoveryPolicy.bundleFilter(visible: visible, adjusted: adjusted),
                                                 includeNames: visible) : []
            updateProcessListeners(Set(apps.flatMap(\.processes)))
            let availableOutputs = Set(knownDevices.map(\.id))
            var target: [String:[AudioObjectID]] = [:]
            let activeRows = apps.filter(\.running).map { app in
                var presentation = app
                let active = app.activeProcesses
                let compatible = active.filter {
                    MendAudioTapPolicy.compatibleRoute(processDevices: MendHAL.ids($0, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput),
                                                       outputDevices: availableOutputs, defaultOutput: output)
                }
                presentation.controllable = !active.isEmpty && compatible.count == active.count
                if presentation.controllable, adjusted.contains(app.id) { target[app.id] = compatible }
                return presentation
            }
            // Hidden UI retains no row snapshot; processing still honors saved levels.
            knownApplications = visible ? Array(activeRows.prefix(64)) : []
            for (id, object) in taps {
                guard let tap = object as? MendAudioTap else { continue }
                if target[id] != tap.processes || tap.device != output { tap.stop(); taps[id] = nil; tapTokens[id] = nil }
            }
            if let device = knownDevices.first(where: { $0.id == output }) {
                for (id, processes) in target where taps[id] == nil && failures[id] == nil {
                    do {
                        guard taps.count < 6 else { failures[id] = "Six active app controls are already in use."; continue }
                        let token = UUID()
                        let instance = try MendAudioTap(processes: processes, device: device, gain: levels[id]?.gain ?? 1) { [weak self] in
                            guard let self else { return }
                            self.queue.async {
                                guard self.tapTokens[id] == token, let tap = self.taps.removeValue(forKey: id) as? MendAudioTap else { return }
                                self.tapTokens[id] = nil
                                tap.stop()
                                self.failures[id] = "Output configuration changed; native audio restored."
                                self.updateWatchdog(); self.schedule(.presentation)
                            }
                        }
                        taps[id] = instance; tapTokens[id] = token
                    } catch { failures[id] = error.localizedDescription }
                }
            }
            updateWatchdog()
        }
        if demand.contains(.master) {
            let master = MendHAL.volume(output), muted = MendHAL.mute(output)
            if let master, let old = previousMaster, abs(master - old) >= 0.001 || (previousMute != muted) {
                userHUD?(muted == true ? 0 : master)
            }
            previousMaster = master; previousMute = muted
        }
        publish()
    }
    private func publish() {
        let visibleIDs = Set(knownApplications.map(\.id))
        let snapshot = MendAudioSnapshot(devices: knownDevices, current: knownOutput, master: previousMaster,
                                         masterMuted: previousMute, applications: knownApplications,
                                         applied: Set(taps.keys), errors: failures.filter { visibleIDs.contains($0.key) })
        guard snapshot != lastPublished else { return }
        lastPublished = snapshot
        deliver?(snapshot)
    }
}

@MainActor
final class MendAudioMixer: ObservableObject {
    static let shared = MendAudioMixer()
    private static let enabledKey = "mend.audioMixer.enabled"
    private static let levelsKey = "mend.audioMixer.levels.v1"
    private static let menuBarKey = "mend.audioMixer.menuBarIcon"
    @Published private(set) var showMenuBarIcon = UserDefaults.standard.bool(forKey: MendAudioMixer.menuBarKey)
    @Published private(set) var enabled = false
    @Published private(set) var devices: [MendAudioDevice] = []
    @Published private(set) var currentOutput: AudioObjectID = 0
    @Published private(set) var masterVolume: Double?
    @Published private(set) var masterMuted: Bool?
    @Published private(set) var applications: [MendAudioApplication] = []
    @Published private(set) var levels: [String: MendAppAudioLevel] = [:]
    @Published private(set) var applied: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    private var backend: MendAudioBackend?
    private var views = 0
    private var pendingSave: DispatchWorkItem?
    private init() {}
    func restoreEnabled() { if UserDefaults.standard.bool(forKey: Self.enabledKey) { setEnabled(true) } }
    func setMenuBarIcon(_ visible: Bool) {
        guard showMenuBarIcon != visible else { return }
        showMenuBarIcon = visible
        UserDefaults.standard.set(visible, forKey: Self.menuBarKey)
    }
    func setEnabled(_ next: Bool) {
        guard next != enabled else { return }
        enabled = next
        UserDefaults.standard.set(next, forKey: Self.enabledKey)
        if next {
            if let data = UserDefaults.standard.data(forKey: Self.levelsKey),
               let decoded = try? JSONDecoder().decode([String: MendAppAudioLevel].self, from: data) { levels = decoded }
            let worker = MendAudioBackend()
            worker.deliver = { [weak self, weak worker] snapshot in
                Task { @MainActor in
                    guard let self, self.enabled, self.backend === worker else { return }
                    if self.devices != snapshot.devices { self.devices = snapshot.devices }
                    if self.currentOutput != snapshot.current { self.currentOutput = snapshot.current }
                    if self.masterVolume != snapshot.master { self.masterVolume = snapshot.master }
                    if self.masterMuted != snapshot.masterMuted { self.masterMuted = snapshot.masterMuted }
                    if self.applications != snapshot.applications { self.applications = snapshot.applications }
                    if self.applied != snapshot.applied { self.applied = snapshot.applied }
                    if self.errors != snapshot.errors { self.errors = snapshot.errors }
                }
            }
            worker.userHUD = { [weak self] level in
                Task { @MainActor in
                    guard self?.enabled == true else { return }
                    HairlineHUD.show(kind: .volume, level: level)
                }
            }
            backend = worker; worker.start(levels); worker.setVisible(views > 0)
        } else {
            flushLevels()
            backend?.stop(); backend = nil
            devices = []; applications = []; applied = []; errors = [:]; masterVolume = nil; masterMuted = nil
            currentOutput = 0; levels = [:]
        }
    }
    func shutdown() {
        if enabled || pendingSave != nil { flushLevels() }
        // The HAL destroys private taps/aggregates on process exit. Never block app
        // termination on a hardware callback or an unresolved permission prompt.
        backend?.stop(); backend = nil
    }
    private func flushLevels() {
        pendingSave?.cancel(); pendingSave = nil
        UserDefaults.standard.set(try? JSONEncoder().encode(levels), forKey: Self.levelsKey)
    }
    private func scheduleLevelSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { @MainActor [weak self] in self?.flushLevels() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: work)
    }
    func showDetails() {
        let wasHidden = views == 0
        views += 1
        if wasHidden { backend?.setVisible(true) }
    }
    func hideDetails() {
        guard views > 0 else { return }
        views -= 1
        if views == 0 { backend?.setVisible(false) }
    }
    func updateApp(_ id: String, level: MendAppAudioLevel) {
        guard enabled else { return }
        let sanitized = MendAppAudioLevel(volume: MendAudioTapPolicy.normalized(level.volume), muted: level.muted)
        if sanitized.needsTap { levels[id] = sanitized } else { levels[id] = nil }
        scheduleLevelSave()
        backend?.reload(levels, explicitRetry: id)
    }
    func resetApp(_ id: String) { updateApp(id, level: MendAppAudioLevel()) }
    func refresh() { backend?.userRefresh() }
    func retry(_ id: String) { backend?.retry(id) }
    func setMasterVolume(_ value: Double) { guard enabled else { return }; backend?.master(value) }
    func selectOutput(_ id: AudioObjectID) { backend?.selectOutput(id) }
    func toggleMasterMute() { backend?.toggleMute() }
    func step(_ delta: Double) { backend?.step(delta) }
}

// Common native row in full Settings and compact menu; no duplicate service.
private struct MendAudioOutputControls: View {
    @ObservedObject var model: MendAudioMixer
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !compact {
            HStack(spacing: 8) {
                Image(systemName: "hifispeaker.fill").font(.system(size: 13)).foregroundStyle(.secondary)
                Text("Output").fontWeight(.medium)
                Spacer(minLength: 4)
                if !model.devices.isEmpty {
                    Picker("Output device", selection: Binding(get: { model.currentOutput }, set: model.selectOutput)) {
                        ForEach(model.devices) { Text($0.name).tag($0.id) }
                    }.labelsHidden().controlSize(.small).accessibilityLabel("Audio output device")
                } else { Text("No device").foregroundStyle(.secondary) }
            }
            }
            if let volume = model.masterVolume {
                HStack(spacing: 9) {
                    Button(action: model.toggleMasterMute) {
                        Image(systemName: model.masterMuted == true ? "speaker.slash.fill" : "speaker.wave.1.fill")
                            .frame(width: 20)
                    }.buttonStyle(.borderless).disabled(model.masterMuted == nil).accessibilityLabel("Mute system")
                    Slider(value: Binding(get: { model.masterVolume ?? volume }, set: model.setMasterVolume), in: 0...1)
                        .controlSize(.small).accessibilityLabel("System output volume")
                    Text("\(Int((volume*100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            } else {
                Label("Hardware volume is not available on this output", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MendAudioSessionRow: View {
    @ObservedObject var model: MendAudioMixer
    let app: MendAudioApplication
    let compact: Bool
    private var requested: MendAppAudioLevel { model.levels[app.id] ?? MendAppAudioLevel() }
    private var error: String? { model.errors[app.id] }
    private var canAdjust: Bool { app.controllable && error == nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(Color.green).frame(width: 5, height: 5).accessibilityHidden(true)
                Text(app.name).fontWeight(.medium).lineLimit(1)
                Spacer()
                if model.applied.contains(app.id) {
                    Text("Adjusted").font(.caption2).foregroundStyle(.secondary)
                } else if requested.needsTap && canAdjust {
                    Text("Applying…").font(.caption2).foregroundStyle(.secondary)
                }
                if requested.needsTap && !compact {
                    Button("Reset") { model.resetApp(app.id) }.buttonStyle(.borderless).controlSize(.small)
                }
            }
            if !app.controllable {
                Label("Output route unavailable", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .help("This session does not have a verified route to the selected output. Native playback remains unchanged.")
            } else if let error {
                Text(error).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text("Native volume unchanged").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry") { model.retry(app.id) }.controlSize(.small).buttonStyle(.borderless)
                    Button("Reset") { model.resetApp(app.id) }.controlSize(.small).buttonStyle(.borderless)
                }
            } else {
                HStack(spacing: 9) {
                    Button {
                        var next = requested; next.muted.toggle()
                        model.updateApp(app.id, level: next)
                    } label: { Image(systemName: requested.muted ? "speaker.slash.fill" : "speaker.wave.1").frame(width: 20) }
                    .buttonStyle(.borderless).accessibilityLabel("Mute \(app.name)")
                    Slider(value: Binding(get: { requested.volume }, set: {
                        var next = requested; next.volume = $0; model.updateApp(app.id, level: next)
                    }), in: 0...1).controlSize(.small).accessibilityLabel("\(app.name) gain")
                    Text(requested.muted ? "Mute" : "\(Int((requested.volume * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
        }
    }
}

struct MendAudioMixerSettings: View {
    @ObservedObject private var model = MendAudioMixer.shared
    let showEnableToggle: Bool
    init(showEnableToggle: Bool = false) { self.showEnableToggle = showEnableToggle }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showEnableToggle {
                Toggle("Enable audio mixer", isOn: Binding(get: { model.enabled }, set: model.setEnabled)).font(.headline)
            }
            if model.enabled {
                Toggle("Show Audio Mixer in menu bar", isOn: Binding(get: { model.showMenuBarIcon }, set: model.setMenuBarIcon))
                MendAudioOutputControls(model: model)
                    .padding(12).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                if #available(macOS 14.2, *) {
                    HStack { Text("Active audio sessions").font(.headline); Spacer(); Button("Refresh", action: model.refresh).controlSize(.small) }
                    if model.applications.isEmpty {
                        Text("No active output streams. Start playback in an app to control its volume.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(model.applications) { app in
                        MendAudioSessionRow(model: model, app: app, compact: false)
                            .padding(10).background(.quaternary.opacity(0.20), in: RoundedRectangle(cornerRadius: 10))
                    }
                    Text("Shows active output streams (an app can emit silence). Per-app adjustment requires System Audio Recording permission. Nothing is recorded or kept. Unsupported routes and failed controls leave native playback unchanged.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !model.levels.isEmpty {
                        Button("Reset saved application levels") {
                            for id in Array(model.levels.keys) { model.resetApp(id) }
                        }.controlSize(.small)
                    }
                } else { Text("Application controls require macOS 14.2 or newer.").font(.caption).foregroundStyle(.secondary) }
            } else { Text("Audio Mixer is disabled. No taps or listeners are active.").font(.caption).foregroundStyle(.secondary) }
        }.onAppear { model.showDetails() }.onDisappear { model.hideDetails() }
    }
}

struct MendAudioMixerQuickView: View {
    @ObservedObject private var model = MendAudioMixer.shared
    private var rowsHeight: CGFloat {
        MendAudioQuickLayout.rowsHeight(model.applications.map { app in
            if !app.controllable { return .unavailable }
            if model.errors[app.id] != nil { return .error }
            return .adjustable
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.enabled {
                MendAudioOutputControls(model: model, compact: true)
                Divider()
                HStack {
                    Text("Active audio").font(.subheadline.weight(.semibold))
                    Spacer()
                    if !model.applications.isEmpty {
                        Text("\(model.applications.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                if model.applications.isEmpty {
                    Text("No active audio sessions").font(.caption).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(model.applications) { app in
                                MendAudioSessionRow(model: model, app: app, compact: true)
                                    .frame(minHeight: 34, alignment: .topLeading)
                            }
                        }
                    }.frame(height: min(220, rowsHeight))
                    .scrollIndicators(rowsHeight > 220 ? .visible : .hidden)
                }
            } else { Text("Audio Mixer is disabled").font(.caption).foregroundStyle(.secondary) }
        }.padding(12).frame(width: 310, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear { model.showDetails() }.onDisappear { model.hideDetails() }
    }
}
