import AppKit
import SwiftUI
import Combine
import IOKit
import IOKit.ps
import UserNotifications
import Darwin
import Darwin.libproc

struct ProcessLoad: Identifiable {
    let id: Int
    let name: String
    let cpu: Double
    let memoryBytes: UInt64
}

struct MonitorSnapshot {
    var cpu: Double?
    var memory: Double?
    var gpu: Double?
    var powerWatts: Double?
    var powerLabel = "Power"
    var download: Double?
    var upload: Double?
    var processes: [ProcessLoad] = []
    var memoryUsed: UInt64?
    var memoryTotal: UInt64?
    var swapUsed: UInt64?
    var storageFree: UInt64?
    var storageTotal: UInt64?
    var battery: Double?
    var thermal: String = "—"
    var networkInterfaces: [String] = []
    var sampledAt = Date()
    var sampledUptime = ProcessInfo.processInfo.systemUptime

    func value(_ metric: MonitorMetric) -> Double? {
        switch metric {
        case .cpu: cpu
        case .ram: memory
        case .gpu: gpu
        case .network: download
        case .battery: battery
        case .storage:
            if let storageFree, let storageTotal, storageTotal > 0 { Double(storageTotal - min(storageTotal, storageFree)) / Double(storageTotal) * 100 } else { nil }
        case .power: powerWatts
        }
    }
    func menuGraphValue(_ metric: MonitorMetric) -> Double? {
        switch metric {
        case .network:
            guard let download, let upload else { return nil }
            return download + upload
        case .storage:
            return value(.storage).map { 100 - $0 }  // chart and readout both free
        default: return value(metric)
        }
    }
    func text(_ metric: MonitorMetric, unit: MonitorRateUnit = .bytes) -> String {
        switch metric {
        case .network: return "↓ \(unit.format(download)) ↑ \(unit.format(upload))"
        case .storage: return storageFree.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .decimal) + " free" } ?? "—"
        case .power: return powerWatts.map { String(format: "%.1f W", $0) } ?? "—"
        default: return value(metric).map { String(format: "%.0f%%", $0) } ?? "—"
        }
    }
}

private struct MonitorMenuGraphEntry {
    let name: String
    let reading: String
    let levels: [Int?]
    var signature: String { name + "|" + reading + "|" + MonitorMiniGraph.signature(levels) }
}

private enum MonitorMenuGraphRenderer {
    /// Real AppKit template image: independent of Unicode font selection and
    /// status bar text rendering. Drawn only when a visible graph changes.
    static func image(entries: [MonitorMenuGraphEntry], alert: Bool) -> NSImage? {
        guard !entries.isEmpty else { return nil }
        let titleFont = NSFont.systemFont(ofSize:8,weight:.semibold)
        let readingFont = NSFont.monospacedDigitSystemFont(ofSize:10,weight:.medium)
        let titleAttrs: [NSAttributedString.Key:Any] = [.font:titleFont,.foregroundColor:NSColor.black]
        let readingAttrs: [NSAttributedString.Key:Any] = [.font:readingFont,.foregroundColor:NSColor.black]
        let widths = entries.map { entry in
            ceil(max((entry.name as NSString).size(withAttributes:titleAttrs).width, (entry.reading as NSString).size(withAttributes:readingAttrs).width))
        }
        let graphWidth:CGFloat = 23, spacing:CGFloat = 9, left:CGFloat = alert ? 16 : 1
        let width = left + widths.reduce(0,+) + CGFloat(entries.count)*(graphWidth+4) + CGFloat(max(0,entries.count-1))*spacing + 1
        let image = NSImage(size:NSSize(width:width,height:20),flipped:false) { _ in
            if alert {
                ("!" as NSString).draw(at:NSPoint(x:3,y:3),withAttributes:[.font:NSFont.boldSystemFont(ofSize:13),.foregroundColor:NSColor.black])
            }
            var x = left
            for (index,entry) in entries.enumerated() {
                (entry.name as NSString).draw(at:NSPoint(x:x,y:10),withAttributes:titleAttrs)
                (entry.reading as NSString).draw(at:NSPoint(x:x,y:0),withAttributes:readingAttrs)
                let chartX = x + widths[index] + 4
                // Empty values draw a hollow baseline dot. Actual zero has
                // a solid low bar, visually distinguishing missing telemetry.
                for (i,level) in entry.levels.enumerated() {
                    let barX = chartX + CGFloat(i)*2.8
                    if let level {
                        NSColor.black.setFill()
                        let height:CGFloat = 1.5 + CGFloat(level)*2.15
                        NSBezierPath(roundedRect:NSRect(x:barX,y:1.5,width:2,height:height),xRadius:0.6,yRadius:0.6).fill()
                    } else {
                        NSColor.black.withAlphaComponent(0.22).setFill()
                        NSBezierPath(rect:NSRect(x:barX,y:1.5,width:2,height:0.8)).fill()
                    }
                }
                x += widths[index]+graphWidth+4+spacing
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// All production sampler mutations execute on SystemMonitor's serial utility queue.
final class SystemSampler: @unchecked Sendable {
    private var lastCPU: (UInt64, UInt64)?
    private var networkRates = MonitorRateAccumulator()
    private var lastStorage: (time: Double, free: UInt64?, total: UInt64?)?
    func resetBaselines() { lastCPU = nil; networkRates.reset(); lastProcessCPU.removeAll(); lastProcessTime = nil }
    func transitionDemand(from old:MonitorDemand,to new:MonitorDemand) {
        if old.seconds == 0 || new.seconds == 0 { resetBaselines(); return }
        if !old.metrics.contains(.cpu) || !new.metrics.contains(.cpu) { lastCPU = nil }
        if !old.metrics.contains(.network) || !new.metrics.contains(.network) { networkRates.reset() }
        if !old.processes || !new.processes { lastProcessCPU.removeAll(); lastProcessTime = nil }
    }
    private var lastProcessCPU: [pid_t: (total: UInt64, birth: UInt64, micro: UInt64)] = [:]
    private var lastProcessTime: Double?
    private let timebase: mach_timebase_info_data_t = {
        var value = mach_timebase_info_data_t()
        mach_timebase_info(&value)
        return value
    }()

    func sample(includeProcesses: Bool = false, metrics: Set<MonitorMetric> = Set(MonitorMetric.allCases)) -> MonitorSnapshot {
        var result = MonitorSnapshot()
        if metrics.contains(.cpu) { result.cpu = cpuUsage() } else { lastCPU = nil }
        if metrics.contains(.ram) {
            let memory = memoryUsage()
            result.memory = memory.0; result.memoryUsed = memory.1; result.memoryTotal = memory.2
            result.swapUsed = swapUsed()
        }
        if metrics.contains(.storage) {
            let storage = storageUsage(); result.storageFree = storage.0; result.storageTotal = storage.1
        }
        if metrics.contains(.battery) { result.battery = batteryPercent() }
        if metrics.contains(.power) {
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: result.thermal = "Normal"
            case .fair: result.thermal = "Warm"
            case .serious: result.thermal = "Serious"
            case .critical: result.thermal = "Critical"
            @unknown default: result.thermal = "—"
            }
            let power = powerUsage()
            result.powerWatts = power.0; result.powerLabel = power.1
        }
        if metrics.contains(.gpu) { result.gpu = gpuUsage() }
        if metrics.contains(.network) {
            let network = networkSpeed()
            result.download = network.0; result.upload = network.1; result.networkInterfaces = network.2
        } else { networkRates.reset() }
        if includeProcesses { result.processes = processLoads() }
        else { lastProcessCPU.removeAll(); lastProcessTime = nil }
        return result
    }

    private func cpuUsage() -> Double? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        let user = UInt64(ticks.0), system = UInt64(ticks.1)
        let idle = UInt64(ticks.2), nice = UInt64(ticks.3)
        let busy = user + system + nice
        let total = busy + idle
        defer { lastCPU = (busy, total) }
        guard let lastCPU, total > lastCPU.1, busy >= lastCPU.0 else { return nil }
        return min(100, max(0, Double(busy - lastCPU.0) / Double(total - lastCPU.1) * 100))
    }

    private func memoryUsage() -> (Double?, UInt64?, UInt64?) {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return (nil, nil, nil) }
        let total = ProcessInfo.processInfo.physicalMemory
        // App (internal minus purgeable), wired and compressed RAM. File cache
        // is not included in this estimated used-memory total.
        let internalPages = UInt64(info.internal_page_count)
        let appPages = internalPages - min(internalPages, UInt64(info.purgeable_count))
        let usedPages = appPages + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        let used = usedPages * UInt64(vm_kernel_page_size)
        guard total > 0 else { return (nil, nil, nil) }
        return (min(100, max(0, Double(min(total, used)) / Double(total) * 100)), min(total, used), total)
    }

    private func gpuUsage() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let properties = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
              let value = properties["Device Utilization %"] as? NSNumber else { return nil }
        guard value.doubleValue.isFinite else { return nil }
        return min(100, max(0, value.doubleValue))
    }

    private func powerUsage() -> (Double?, String) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return (nil, "Power") }
        defer { IOObjectRelease(service) }
        guard let properties = IORegistryEntryCreateCFProperty(service, "PowerTelemetryData" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
              let milliwatts = properties["SystemLoad"] as? NSNumber else { return (nil, "Power") }
        let watts = milliwatts.doubleValue / 1000
        guard watts >= 0, watts < 300 else { return (nil, "Power") }
        return (watts, "System draw · estimate")
    }

    private func networkSpeed() -> (Double?, Double?, [String]) {
        guard let counters = SystemMonitorNetwork.counters() else { networkRates.reset(); return (nil, nil, []) }
        let rates = networkRates.sample(counters, at: ProcessInfo.processInfo.systemUptime)
        return (rates.0, rates.1, counters.filter { $0.value.received > 0 || $0.value.sent > 0 }.keys.sorted())
    }

    private func swapUsed() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return usage.xsu_used
    }
    private func storageUsage() -> (UInt64?, UInt64?) {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = lastStorage, now - cached.time < 60 { return (cached.free, cached.total) }
        let result = try? FileManager.default.homeDirectoryForCurrentUser.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        let free = result?.volumeAvailableCapacity.flatMap { $0 >= 0 ? UInt64($0) : nil }
        let total = result?.volumeTotalCapacity.flatMap { $0 > 0 ? UInt64($0) : nil }
        lastStorage = (now, free, total)
        return (free, total)
    }
    private func batteryPercent() -> Double? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? NSNumber, let max = d[kIOPSMaxCapacityKey] as? NSNumber,
                  max.doubleValue > 0 else { continue }
            return min(100, Swift.max(0, current.doubleValue / max.doubleValue * 100))
        }
        return nil
    }

    private func processLoads() -> [ProcessLoad] {
        let needed = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard needed > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(needed) / MemoryLayout<pid_t>.size + 64)
        let bytes = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0 else { return [] }
        let now = ProcessInfo.processInfo.systemUptime
        let interval = lastProcessTime.map { now - $0 } ?? 0
        var nextTimes: [pid_t: (total: UInt64, birth: UInt64, micro: UInt64)] = [:]
        typealias Ranked = (pid:pid_t,cpu:Double,memory:UInt64)
        var cpuLeaders:[Ranked] = [], ramLeaders:[Ranked] = []
        cpuLeaders.reserveCapacity(5); ramLeaders.reserveCapacity(5)
        func insert(_ item:Ranked, into list:inout [Ranked], byCPU:Bool) {
            let index = list.firstIndex { another in
                if byCPU, item.cpu != another.cpu { return item.cpu > another.cpu }
                if !byCPU, item.memory != another.memory { return item.memory > another.memory }
                return item.pid < another.pid
            } ?? list.count
            guard index < 5 else { return }
            list.insert(item,at:index)
            if list.count > 5 { list.removeLast() }
        }
        for pid in pids.prefix(Int(bytes) / MemoryLayout<pid_t>.size) where pid > 0 {
            var info = proc_taskallinfo()
            let size = Int32(MemoryLayout<proc_taskallinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size else { continue }
            let task = info.ptinfo, bsd = info.pbsd
            let total = task.pti_total_user + task.pti_total_system
            let birth = UInt64(bsd.pbi_start_tvsec), micro = UInt64(bsd.pbi_start_tvusec)
            nextTimes[pid] = (total, birth, micro)
            let cpu: Double
            if interval > 0, let previous = lastProcessCPU[pid], total >= previous.total,
               previous.birth == birth, previous.micro == micro {
                let nanoseconds = Double(total - previous.total) * Double(timebase.numer) / Double(timebase.denom)
                cpu = nanoseconds / (interval * 1_000_000_000) * 100
            } else { cpu = 0 }
            let item:Ranked = (pid,cpu,task.pti_resident_size)
            insert(item,into:&cpuLeaders,byCPU:true); insert(item,into:&ramLeaders,byCPU:false)
        }
        lastProcessCPU = nextTimes
        lastProcessTime = now
        // Resolve names only for up to ten leaders instead of every PID.
        let leaders = cpuLeaders + ramLeaders
        var seen = Set<pid_t>()
        return leaders.compactMap { item in
            guard seen.insert(item.pid).inserted else { return nil }
            var nameBuffer = [CChar](repeating: 0, count: 256)
            let length = nameBuffer.withUnsafeMutableBufferPointer { proc_name(item.pid, $0.baseAddress, UInt32($0.count)) }
            let name = length > 0 ? String(cString: nameBuffer) : "PID \(item.pid)"
            return ProcessLoad(id: Int(item.pid), name: name, cpu: item.cpu, memoryBytes: item.memory)
        }

    }
}

@MainActor
final class SystemMonitor: ObservableObject {
    private static let key = "mend.systemMonitor.preferences.v1"
    private struct SampleState {
        var snapshot = MonitorSnapshot()
        var points: [MonitorSnapshot] = []
    }
    @Published private var sampleState = SampleState()
    var snapshot: MonitorSnapshot { sampleState.snapshot }
    // Consumers can project only their visible metrics without observing the
    // entire controller or reintroducing a second @Published sample.
    var snapshotPublisher: AnyPublisher<MonitorSnapshot,Never> {
        $sampleState.map(\.snapshot).eraseToAnyPublisher()
    }
    var points: [MonitorSnapshot] { sampleState.points }
    @Published private(set) var preferences: MonitorPreferences
    @Published private(set) var pressure = "—"
    @Published private(set) var alertMessage: String?
    @Published private(set) var notificationPermission: String?
    @Published private(set) var pulseEnabled = true
    var history: [Double] { points.compactMap(\.powerWatts) }
    var onUpdate: (() -> Void)?
    private let defaults: UserDefaults
    private let sampler = SystemSampler()
    private let mailbox = MonitorSampleMailbox<MonitorSnapshot>()
    private var alertPreferencesChangedAt = 0.0
    private let queue = DispatchQueue(label: "com.robu.Maac.system-monitor", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var observers: [NSObjectProtocol] = []
    private var detailConsumers: Set<String> = []
    private var metricConsumers: [String: Set<MonitorMetric>] = [:]
    private var currentDemand = MonitorDemand()
    private var lastStatusTitle = ""
    private var cachedGraphKey = ""
    private var cachedGraphImage: NSImage?
    private var storageAlertGate = MonitorStorageAlertGate()
    private var loadAlert: String?
    private var storageAlert: String?
    private var generation = 0
    private var running = false
    private var sleeping = false
    private var alertGate = MonitorAlertGate()
    private var notificationRequestGeneration = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var p = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(MonitorPreferences.self, from: $0) } ?? .init()
        p.sanitize(); preferences = p
    }
    func updatePreferences(_ update: (inout MonitorPreferences) -> Void) {
        var p = preferences; update(&p); p.sanitize()
        guard p != preferences else { return }
        if p.alerts != preferences.alerts || p.threshold != preferences.threshold || p.monitorsStorage != preferences.monitorsStorage || p.storageThreshold != preferences.storageThreshold {
            alertPreferencesChangedAt = ProcessInfo.processInfo.systemUptime
        }
        if !p.alerts || p.threshold != preferences.threshold { alertGate.reset(); loadAlert = nil }
        if !p.monitorsStorage || p.storageThreshold != preferences.storageThreshold { storageAlertGate.reset(); storageAlert = nil }
        if !p.wantsAlerts { notificationRequestGeneration += 1 }
        updateAlertMessage()
        preferences = p; defaults.set(try? JSONEncoder().encode(p), forKey: Self.key)
        schedule()
        onUpdate?()
    }
    func setNotifications(_ enabled: Bool) {
        notificationRequestGeneration += 1
        let requestedGeneration = notificationRequestGeneration
        if !enabled { updatePreferences { $0.notifications = false }; notificationPermission = nil; return }
        guard pulseEnabled, preferences.wantsAlerts else { return }
        Task { @MainActor [weak self] in
            let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
            guard let self, self.pulseEnabled, self.preferences.wantsAlerts, self.notificationRequestGeneration == requestedGeneration else { return }
            self.updatePreferences { $0.notifications = allowed }
            self.notificationPermission = allowed ? nil : "Allow notifications in System Settings to receive alerts."
        }
    }
    func setDetailsVisible(_ visible: Bool, consumer: String = "menu") {
        let before = !detailConsumers.isEmpty
        if visible { detailConsumers.insert(consumer) } else { detailConsumers.remove(consumer) }
        if before != !detailConsumers.isEmpty { schedule() }
    }

    /// Hairline, Edge and desktop all register actual visibility here. One
    /// utility queue and one timer sample the union, with no process scan for
    /// lightweight glance widgets. Closing a consumer cancels its demand.
    func setMetricsVisible(_ visible: Bool, consumer: String, metrics: Set<MonitorMetric> = Set(MonitorMetric.allCases)) {
        let old = metricConsumers[consumer]
        if visible && !metrics.isEmpty { metricConsumers[consumer] = metrics }
        else { metricConsumers.removeValue(forKey: consumer) }
        if old != metricConsumers[consumer] { schedule() }
    }

    func setPulseEnabled(_ enabled: Bool) {
        guard pulseEnabled != enabled else { return }
        pulseEnabled = enabled
        alertPreferencesChangedAt = ProcessInfo.processInfo.systemUptime
        if !enabled {
            notificationRequestGeneration += 1
            alertGate.reset(); storageAlertGate.reset()
            loadAlert = nil; storageAlert = nil; updateAlertMessage()
            if !points.isEmpty || !snapshot.processes.isEmpty {
                var state = sampleState
                state.points = []; state.snapshot.processes = []
                sampleState = state
            }
            cachedGraphImage = nil; cachedGraphKey = ""
        }
        schedule(); onUpdate?()
    }

    func start() {
        guard !running else { return }; running = true; sleeping = false
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running else { return }
                self.sleeping = true; self.schedule()
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.running else { return }; self.sleeping = false
                self.alertGate.reset(); self.storageAlertGate.reset(); self.schedule()
            }
        })
        schedule()
    }
    private func configurePressureDemand(_ wanted: Bool) {
        if !wanted {
            pressureSource?.cancel(); pressureSource = nil
            if pressure != "—" { pressure = "—" }
            return
        }
        guard pressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, self.running, let pressureSource = self.pressureSource else { return }
            let flags = pressureSource.data
            let next = flags.contains(.critical) ? "Critical" : flags.contains(.warning) ? "Warning" : "Normal"
            if self.pressure != next { self.pressure = next }
        }
        pressureSource = source; source.resume()
    }
    private func schedule() {
        let consumers = metricConsumers.values.reduce(into: Set<MonitorMetric>()) { $0.formUnion($1) }
        let next = running && !sleeping ? MonitorDemand.resolve(preferences: preferences, detail: !detailConsumers.isEmpty, consumers: consumers, pulseEnabled: pulseEnabled) : MonitorDemand()
        guard next != currentDemand else { return }
        let previous = currentDemand
        currentDemand = next
        generation += 1; timer?.cancel(); timer = nil
        mailbox.discard()
        configurePressureDemand(next.metrics.contains(.ram))
        let sampler = self.sampler
        // Retain still-requested counter baselines through cadence changes;
        // reset removed metrics and stopped process detail on the same queue.
        queue.async { sampler.transitionDemand(from:previous,to:next) }
        guard next.seconds > 0, !next.metrics.isEmpty else {
            if !snapshot.processes.isEmpty || !points.isEmpty {
                var state = sampleState; state.snapshot.processes = []; state.points = []; sampleState = state
            }
            cachedGraphImage = nil; cachedGraphKey = ""; lastStatusTitle = ""
            return
        }
        if !next.processes && !snapshot.processes.isEmpty {
            var state = sampleState; state.snapshot.processes = []; sampleState = state
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let activeGeneration = generation
        timer.schedule(deadline: .now(), repeating: .seconds(next.seconds), leeway: .milliseconds(next.seconds <= 2 ? 200 : 800))
        let mailbox = self.mailbox
        timer.setEventHandler { [weak self] in
            let value = sampler.sample(includeProcesses:next.processes,metrics:next.metrics)
            var compact = value; compact.processes = []; compact.networkInterfaces = []
            guard mailbox.offer(generation:activeGeneration,latest:value,compact:compact) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let batch = mailbox.take(), let self, self.generation == batch.generation else { return }
                self.deliver(batch)
            }
        }
        self.timer = timer; timer.resume()
    }
    private func deliver(_ batch: MonitorSampleMailbox<MonitorSnapshot>.Batch) {
        var state = sampleState
        state.snapshot = batch.latest
        let detailsHistory = pulseEnabled && !preferences.isMinimal && !detailConsumers.isEmpty
        let menuHistory = pulseEnabled && preferences.statusVisible && preferences.display == .graph
        if detailsHistory || menuHistory {
            let limit = detailsHistory ? 60 : MonitorMiniGraph.count
            state.points.append(contentsOf:batch.compact.suffix(limit))
            if state.points.count > limit { state.points.removeFirst(state.points.count-limit) }
        } else { state.points = [] }
        // A single publication carries the reading and its history, instead
        // of invalidating every SwiftUI consumer once for each assignment.
        sampleState = state
        if pulseEnabled && preferences.wantsAlerts {
            if batch.truncated { alertGate.breakContinuity() }
            var notifications: [String:String] = [:]
            for point in batch.compact where point.sampledUptime >= alertPreferencesChangedAt {
                evaluateAlerts(point, pending:&notifications)
            }
            // Coalesce only UI/notification delivery during a stalled main
            // thread. Retain all normal samples and same threshold/cooldown;
            // don't issue a burst of stale warnings after it recovers.
            if let message = notifications["mend.monitor.load"], loadAlert == message { notify(message,id:"mend.monitor.load") }
            if let message = notifications["mend.monitor.storage"], storageAlert == message { notify(message,id:"mend.monitor.storage") }
            updateAlertMessage()
        }
        let title = pulseEnabled && preferences.statusVisible ? statusSignature() : ""
        if title != lastStatusTitle { lastStatusTitle = title; onUpdate?() }
    }
    private func updateAlertMessage() {
        let next = [loadAlert, storageAlert].compactMap { $0 }.joined(separator: " · ")
        let value: String? = next.isEmpty ? nil : next
        if value != alertMessage { alertMessage = value; onUpdate?() }
    }
    private func notify(_ message: String, id: String) {
        guard running, pulseEnabled, preferences.notifications else { return }
        let content = UNMutableNotificationContent(); content.title = "Mend · Pulse"; content.body = message
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
    private func evaluateAlerts(_ value: MonitorSnapshot, pending: inout [String:String]) {
        guard pulseEnabled else { return }
        let now = value.sampledUptime
        if preferences.alerts {
            let cpuHigh = value.cpu.map { $0 >= preferences.threshold } ?? false
            let ramHigh = value.memory.map { $0 >= preferences.threshold } ?? false
            let high = cpuHigh || ramHigh
            if !high { loadAlert = nil }
            if alertGate.sample(high: high, now: now) {
                let message = "\(cpuHigh && ramHigh ? "CPU and RAM" : cpuHigh ? "CPU" : "RAM") above \(Int(preferences.threshold))% for 30 seconds."
                loadAlert = message; pending["mend.monitor.load"] = message
            }
        }
        if preferences.monitorsStorage {
            let free = value.storageFree.map { Double($0) / 1_000_000_000 }
            let low = free.map { $0 <= preferences.storageThreshold } ?? false
            if !low { storageAlert = nil }
            if storageAlertGate.sample(low: low, now: now) {
                let message = String(format: "Storage below %.0f GB free.", preferences.storageThreshold)
                storageAlert = message; pending["mend.monitor.storage"] = message
            }
        }
    }
    func statusTitle() -> String {
        guard pulseEnabled else { return "" }
        return preferences.metrics.map { "\($0.title) \(snapshot.text($0,unit:preferences.rateUnit))" }.joined(separator:"  ·  ")
    }

    private static func graphEntries(metrics:[MonitorMetric], snapshot:MonitorSnapshot, points:[MonitorSnapshot], unit:MonitorRateUnit) -> [MonitorMenuGraphEntry] {
        let samplePoints = points.isEmpty ? [snapshot] : Array(points.suffix(MonitorMiniGraph.count))
        return metrics.map { metric in
            return .init(name: metric == .storage ? "Disk free" : metric == .network ? "Network" : metric.title,
                         reading: snapshot.text(metric,unit:unit),
                         levels: MonitorMiniGraph.levels(samplePoints.map { $0.menuGraphValue(metric) }, percentage: metric != .network && metric != .power))
        }
    }
    private func graphEntries() -> [MonitorMenuGraphEntry] {
        Self.graphEntries(metrics:preferences.metrics,snapshot:snapshot,points:points,unit:preferences.rateUnit)
    }
    private func statusSignature() -> String {
        let text = statusTitle()
        guard preferences.display == .graph else { return text }
        return text + "|" + graphEntries().map(\.signature).joined(separator:";")
    }
    /// Graph mode has a genuine native compact plot, not approximate Unicode
    /// text appended to menu labels. Cache to avoid periodic image allocation
    /// when readings and history levels are unchanged.
    func statusPresentation() -> (title:String,image:NSImage?) {
        let raw = statusTitle()
        let title = raw.isEmpty ? "Pulse" : raw
        let alert = alertMessage != nil
        let fallback = alert ? "⚠  " + title : title
        guard pulseEnabled, preferences.display == .graph, !preferences.metrics.isEmpty else {
            cachedGraphKey = ""; cachedGraphImage = nil
            return (fallback,nil)
        }
        let entries = graphEntries()
        let key = entries.map(\.signature).joined(separator:";") + (alert ? "|alert" : "")
        if key != cachedGraphKey {
            cachedGraphKey = key
            cachedGraphImage = MonitorMenuGraphRenderer.image(entries:entries,alert:alert)
        }
        return (fallback,cachedGraphImage)
    }
    /// Explicitly illustrative comparison in Settings; no sampler is started
    /// to draw these cards, so the appearance is clear even with Pulse off.
    static func appearanceExample(_ display:MonitorDisplay) -> (title:String,image:NSImage?) {
        if display == .text { return ("CPU 24%  ·  RAM 68%",nil) }
        return ("CPU 24%  ·  RAM 68%",exampleGraph)
    }
    private static let exampleGraph: NSImage? = {
        let cpu:[Double] = [12,25,48,68,34,22,49,24]
        let ram:[Double] = [56,60,61,72,65,58,66,68]
        let points = zip(cpu,ram).map { values -> MonitorSnapshot in
            var point = MonitorSnapshot(); point.cpu = values.0; point.memory = values.1; return point
        }
        return MonitorMenuGraphRenderer.image(entries:graphEntries(metrics:[.cpu,.ram],snapshot:points.last!,points:points,unit:.bytes),alert:false)
    }()
    func stop() {
        guard running else { return }
        running = false; generation += 1; timer?.cancel(); timer = nil
        currentDemand = .init(); configurePressureDemand(false)
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }; observers.removeAll()
        notificationRequestGeneration += 1
        alertGate.reset(); storageAlertGate.reset(); loadAlert = nil; storageAlert = nil; updateAlertMessage()
        mailbox.discard(); sampleState = SampleState(); lastStatusTitle = ""; cachedGraphKey = ""; cachedGraphImage = nil
        let sampler = self.sampler
        queue.async { sampler.resetBaselines() }
        onUpdate?()
    }
}
