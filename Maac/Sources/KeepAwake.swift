import AppKit
import Combine
import IOKit.pwr_mgt
import IOKit.ps
import Darwin.libproc
import Carbon

@MainActor
final class KeepAwakeController: NSObject, ObservableObject {
    var onChange: (() -> Void)?
    @Published private(set) var preferences: KeepAwakePreferences
    @Published private(set) var power = KeepAwakePower()
    @Published private(set) var status = "Off"
    @Published private(set) var isActive = false
    @Published private(set) var automatic = false
    @Published private(set) var shortcutStatus = "Off"
    @Published private(set) var processes: [KeepAwakeProcessIdentity] = []
    @Published private(set) var loadingProcesses = false
    private var processSession: KeepAwakeProcessIdentity?
    private var processSource: DispatchSourceProcess?
    private var processCheck: Timer?
    private var processGeneration = 0
    private let processQueue = DispatchQueue(label: "mend.awake.process", qos: .utility)
    private let shortcut = MendSingleCarbonShortcut(owner: .awake, signature: 0x4D4D4157)
    private var sleeping = false
    private var lifecycle = 0
    private let defaults: UserDefaults
    private let preferencesKey = "mend.keepAwake.preferences.v1"
    private var assertion: IOPMAssertionID = 0
    private var assertionMode: KeepAwakeMode?
    private var deadline: Date?
    private var timer: Timer?
    private var powerSource: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var matchingAppNames: [String] = []
    private var gate = KeepAwakePolicy.AutomaticGate()
    private var error: String?
    private var initialized = false
    private var powerMonitorAvailable: Bool { powerSource != nil }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var p = defaults.data(forKey: preferencesKey).flatMap { try? JSONDecoder().decode(KeepAwakePreferences.self,from:$0) } ?? KeepAwakePreferences()
        p.normalize(); preferences = p
        super.init()
    }
    func beginObserving() {
        guard !initialized else { return }; initialized = true; sleeping = false; lifecycle += 1
        let cycle = lifecycle
        shortcut.onActivate = { [weak self] in self?.toggleSession() }
        shortcut.onStatus = { [weak self] value in self?.shortcutStatus = value }
        updateShortcut()
        // The power framework delivers change notifications on this runloop.
        // No idle polling or helper processes are needed.
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let controller = Unmanaged<KeepAwakeController>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor [weak controller] in controller?.refresh() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            powerSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification,NSWorkspace.didWakeNotification] {
            observers.append(nc.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.initialized, self.lifecycle == cycle else { return }
                    if name == NSWorkspace.willSleepNotification {
                        self.sleeping = true
                        // A manual or system sleep wins; no automatic rule can
                        // reacquire the same session silently after waking.
                        self.gate.stop(match: self.match()); self.release(); self.publish()
                        return
                    }
                    if name == NSWorkspace.didWakeNotification { self.sleeping = false }
                    self.refresh()
                }
            })
        }
        configureAppObservers(); refresh()
    }
    func updatePreferences(_ change: (inout KeepAwakePreferences) -> Void) {
        var p = preferences; change(&p); p.normalize()
        guard p != preferences else { return }
        preferences = p
        configureAppObservers()
        updateShortcut()
        if let encoded = try? JSONEncoder().encode(p) { defaults.set(encoded,forKey:preferencesKey) }
        refresh()
    }
    private func updateShortcut() {
        guard initialized && preferences.usesShortcut else {
            shortcut.stop(); shortcutStatus = "Off"; return
        }
        shortcut.start()
        shortcut.apply(enabled:true, chord: .init(keyCode: UInt16(kVK_ANSI_A), flags: [.maskControl, .maskAlternate]), label: "⌃⌥A")
    }
    func startSelected() { start(minutes: preferences.indefinite ? nil : preferences.minutes) }
    func toggleSession() { if isActive { stop() } else { startSelected() } }
    func start(minutes: Int?) {
        guard initialized, !sleeping else { return }
        cancelProcessSession()
        refreshPower()
        if initialized && !powerMonitorAvailable && (preferences.batteryProtection || preferences.onlyOnPower) {
            release(); error = "Power monitoring unavailable"; publish(); return
        }
        if let blocked = KeepAwakePolicy.block(preferences,power:power) {
            release(); error = blocked; publish(); return
        }
        error = nil
        if !acquire() { publish(); return }
        automatic = false
        deadline = minutes.map { Date().addingTimeInterval(Double(min(1440,max(1,$0)))*60) }
        scheduleDeadline(); publish()
    }
    func stop() {
        gate.stop(match: match())
        release(); error = nil; publish()
    }
    func shutdown() {
        guard initialized else { return }; initialized = false; lifecycle += 1; sleeping = false
        shortcut.stop(); shortcutStatus = "Off"; clearProcessChoices()
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(),powerSource,.commonModes); self.powerSource = nil }
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll(); configureAppObservers(); matchingAppNames = []; release(); error = nil; publish()
    }
    private func refreshPower() {
        var next = KeepAwakePower()
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            if let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? {
                next.source = source == "AC Power" ? .external : (source == "Battery Power" || source == "UPS Power" ? .battery : .unknown)
            }
            if let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [Any] {
                for item in list {
                    guard let d = IOPSGetPowerSourceDescription(info,item as CFTypeRef)?.takeUnretainedValue() as? [String:Any],
                          d["Type"] as? String == "InternalBattery", d["Is Present"] as? Bool != false,
                          let current = (d["Current Capacity"] as? NSNumber)?.doubleValue,
                          let capacity = (d["Max Capacity"] as? NSNumber)?.doubleValue, capacity > 0, current.isFinite, capacity.isFinite else { continue }
                    next.percent = Int(min(100, max(0,current/capacity*100)).rounded()); break
                }
            }
        }
        if next != power { power = next }
    }
    private func configureAppObservers() {
        let center = NSWorkspace.shared.notificationCenter
        guard initialized, !preferences.apps.isEmpty else {
            for observer in appObservers { center.removeObserver(observer) }
            appObservers.removeAll(); matchingAppNames = []; return
        }
        guard appObservers.isEmpty else { return }
        let cycle = lifecycle
        for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification] {
            appObservers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] notification in
                let bundle = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                Task { @MainActor in
                    guard let self, self.initialized, self.lifecycle == cycle, !self.preferences.apps.isEmpty else { return }
                    // If the event identifies an unrelated app, it cannot
                    // change the configured automatic app rule.
                    if let bundle, !self.preferences.apps.contains(where: { $0.id == bundle }) { return }
                    self.refresh()
                }
            })
        }
    }
    private func match() -> Bool {
        let running = preferences.apps.isEmpty ? Set<String>() : Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        matchingAppNames = preferences.apps.filter { running.contains($0.id) }.map(\.name)
        return KeepAwakePolicy.automaticMatch(preferences,power:power,running:running)
    }
    private func refresh() {
        guard initialized, !sleeping else { return }
        refreshPower()
        let matching = match()
        if let deadline, Date() >= deadline {
            gate.stop(match: matching); release()
        }
        let blocked = !powerMonitorAvailable && (preferences.batteryProtection || preferences.onlyOnPower || preferences.automaticOnPower) ? "Power monitoring unavailable" : KeepAwakePolicy.block(preferences,power:power)
        let autoReady = gate.shouldStart(match: matching,allowed: blocked == nil)
        if let blocked {
            if isActive { gate.stop(match: matching); release(); error = blocked }
        } else {
            if automatic && !autoReady { release(); error = nil }
            if assertion != 0 && assertionMode != preferences.mode { _ = acquire() }
            if assertion == 0 && autoReady {
                error = nil
                if acquire() { automatic = true }
            } else if assertion == 0, error != nil { error = nil }
        }
        scheduleDeadline(); publish()
    }
    private func acquire() -> Bool {
        if assertion != 0 && assertionMode == preferences.mode { return true }
        var newAssertion: IOPMAssertionID = 0
        let type = preferences.mode == .display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        let result = IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),"Mend Keep Awake session" as CFString,&newAssertion)
        guard result == kIOReturnSuccess, newAssertion != 0 else {
            release(); error = "Could not keep Mac awake"; return false
        }
        if assertion != 0 { IOPMAssertionRelease(assertion) }
        assertion = newAssertion; assertionMode = preferences.mode
        if !isActive { isActive = true }; return true
    }
    private func release() {
        timer?.invalidate(); timer = nil
        cancelProcessSession()
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        assertionMode = nil; deadline = nil
        if automatic { automatic = false }; if isActive { isActive = false }
    }
    private func scheduleDeadline() {
        guard let deadline, isActive else { timer?.invalidate(); timer = nil; return }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { gate.stop(match:match()); release(); return }
        // Wake only at the next visible minute boundary or actual deadline.
        let delta = remaining.truncatingRemainder(dividingBy:60)
        let interval = min(remaining,delta > 0.05 ? delta : 60)
        let nextFire = Date().addingTimeInterval(max(0.05,interval))
        if let timer, timer.isValid, abs(timer.fireDate.timeIntervalSince(nextFire)) < 0.1 { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval:max(0.05,interval),repeats:false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }
    nonisolated private static func identity(_ pid: pid_t) -> KeepAwakeProcessIdentity? {
        guard pid > 1, pid != getpid() else { return nil }
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size, bsd.pbi_uid == getuid() else { return nil }
        var nameBuffer = [CChar](repeating: 0, count: 256)
        let count = nameBuffer.withUnsafeMutableBufferPointer { proc_name(pid, $0.baseAddress, UInt32($0.count)) }
        let name = count > 0 ? String(cString: nameBuffer) : "PID \(pid)"
        return .init(pid: pid, startedSeconds: UInt64(bsd.pbi_start_tvsec), startedMicroseconds: UInt64(bsd.pbi_start_tvusec), name: name)
    }
    nonisolated private static func processChoices() -> [KeepAwakeProcessIdentity] {
        let needed = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard needed > 0 else { return [] }
        var pids = [pid_t](repeating:0,count:Int(needed)/MemoryLayout<pid_t>.size + 32)
        let size = pids.withUnsafeMutableBytes { proc_listpids(UInt32(PROC_UID_ONLY), getuid(), $0.baseAddress, Int32($0.count)) }
        guard size > 0 else { return [] }
        return pids.prefix(Int(size)/MemoryLayout<pid_t>.size).compactMap(identity).sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.pid < $1.pid : comparison == .orderedAscending
        }
    }
    func clearProcessChoices() {
        processGeneration += 1; processes = []; loadingProcesses = false
    }
    func loadProcessChoices() {
        guard initialized, !loadingProcesses else { return }
        processGeneration += 1; let generation = processGeneration
        loadingProcesses = true
        processQueue.async { [weak self] in
            let result = Self.processChoices()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.initialized, self.processGeneration == generation else { return }
                self.processes = result; self.loadingProcesses = false
            }
        }
    }
    func startProcess(_ process: KeepAwakeProcessIdentity) {
        guard initialized, !sleeping else { return }
        guard process.matches(Self.identity(process.pid)) else {
            error = "Selected process has finished"; publish(); return
        }
        start(minutes: nil)
        guard isActive else { return }
        processSession = process
        let source = DispatchSource.makeProcessSource(identifier: process.pid, eventMask: .exit, queue: processQueue)
        source.setEventHandler { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.processFinished(process) }
        }
        processSource = source; source.resume()
        // Verify identity after registration to close the exit/PID reuse race.
        if !process.matches(Self.identity(process.pid)) { processFinished(process); return }
        // Some OS versions reject exit observation for individual processes.
        // A sparse read-only check exists only for this ongoing session.
        let queue = processQueue
        let check = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            queue.async { [weak self] in
                guard !process.matches(Self.identity(process.pid)) else { return }
                DispatchQueue.main.async { [weak self] in self?.processFinished(process) }
            }
        }
        check.tolerance = 5; RunLoop.main.add(check, forMode: .common)
        processCheck = check
        clearProcessChoices(); publish()
    }
    private func processFinished(_ process: KeepAwakeProcessIdentity) {
        guard let current = processSession, current.matches(process) else { return }
        gate.stop(match: match()); release(); error = nil; publish()
    }
    private func cancelProcessSession() {
        processCheck?.invalidate(); processCheck = nil
        processSource?.cancel(); processSource = nil; processSession = nil
    }
    private func publish() {
        let next: String
        if let error { next = error }
        else if !isActive { next = "Off" }
        else if let processSession { next = "On · \(processSession.name) (PID \(processSession.pid))" }
        else if automatic {
            next = "On · " + (matchingAppNames.isEmpty ? "External power" : matchingAppNames.joined(separator: ", "))
        }
        else if let deadline { next = "On · \(max(0,Int(ceil(deadline.timeIntervalSinceNow/60)))) min remaining" }
        else { next = "On until stopped" }
        if next != status { status = next; onChange?() }
    }
}
