import Foundation

struct MonitorInterfaceCounters: Equatable {
    var received: UInt64
    var sent: UInt64
}

/// Rate is based on monotonic elapsed time and per-interface 64-bit counters.
/// New/removed/reset interfaces cannot generate a synthetic traffic spike.
struct MonitorRateAccumulator {
    private var previous: [String: MonitorInterfaceCounters] = [:]
    private var previousTime: Double?
    mutating func reset() { previous = [:]; previousTime = nil }
    mutating func sample(_ counters: [String: MonitorInterfaceCounters], at now: Double) -> (Double?, Double?) {
        defer { previous = counters; previousTime = now }
        guard let then = previousTime, now > then, now - then <= 120 else { return (nil, nil) }
        var received: Double = 0, sent: Double = 0, valid = false
        for (name, value) in counters {
            guard let before = previous[name], value.received >= before.received, value.sent >= before.sent else { continue }
            received += Double(value.received - before.received); sent += Double(value.sent - before.sent); valid = true
        }
        guard valid else { return (nil, nil) }
        return (received / (now - then), sent / (now - then))
    }
}

enum MonitorMetric: String, CaseIterable, Codable, Identifiable {
    case cpu, ram, gpu, network, battery, storage, power
    var id: String { rawValue }
    var title: String {
        switch self { case .cpu: "CPU"; case .ram: "RAM"; case .gpu: "GPU"; case .network: "Network"; case .battery: "Battery"; case .storage: "Storage"; case .power: "Power" }
    }
    var icon: String {
        switch self { case .cpu: "cpu"; case .ram: "memorychip"; case .gpu: "square.stack.3d.up"; case .network: "arrow.up.arrow.down"; case .battery: "battery.75percent"; case .storage: "internaldrive"; case .power: "bolt" }
    }
}

enum MonitorDisplay: String, CaseIterable, Codable, Identifiable {
    case text, graph
    var id: String { rawValue }
    var title: String { self == .text ? "Text" : "Mini graph" }
}

/// Eight discrete levels give a legible 16-point menu-bar chart. Missing
/// readings remain missing, never rendered as synthetic zero utilization.
struct MonitorMiniGraph {
    static let count = 8
    static func levels(_ samples: [Double?], percentage: Bool) -> [Int?] {
        let recent = Array(samples.suffix(count))
        let valid = recent.compactMap { $0 }.filter { $0.isFinite && $0 >= 0 }
        let ceiling = percentage ? 100.0 : max(1, valid.max() ?? 1)
        let values = recent.map { sample -> Int? in
            guard let sample, sample.isFinite, sample >= 0 else { return nil }
            return Int((min(1, sample / ceiling) * 7).rounded())
        }
        return Array(repeating:nil,count:max(0,count-values.count)) + values
    }
    static func signature(_ levels:[Int?]) -> String {
        levels.map { $0.map(String.init) ?? "-" }.joined()
    }
}

enum MonitorRateUnit: String, CaseIterable, Codable, Identifiable {
    case bytes, bits
    var id: String { rawValue }
    var title: String { self == .bytes ? "Bytes/s" : "Bits/s" }
    func format(_ rate: Double?) -> String {
        guard let rate, rate.isFinite, rate >= 0 else { return "—" }
        let value = rate * (self == .bits ? 8 : 1)
        let units = self == .bits ? ["b/s", "kb/s", "Mb/s", "Gb/s"] : ["B/s", "kB/s", "MB/s", "GB/s"]
        var x = value, index = 0
        while x >= 1000 && index < units.count - 1 { x /= 1000; index += 1 }
        return String(format: index == 0 ? "%.0f %@" : "%.1f %@", x, units[index])
    }
}

struct MonitorPreferences: Codable, Equatable {
    var statusVisible = false
    var metrics: [MonitorMetric] = [.cpu, .ram, .gpu]
    var display: MonitorDisplay = .text
    var rateUnit: MonitorRateUnit = .bytes
    var alerts = false
    var notifications = false
    var threshold = 90.0
    // Optional keys allow previous version settings to decode unchanged.
    var refreshSeconds: Int?
    var minimalMode: Bool?
    var storageAlerts: Bool?
    var minimumFreeGB: Double?
    var cadence: Int { refreshSeconds ?? 5 }
    var isMinimal: Bool { minimalMode ?? false }
    var monitorsStorage: Bool { storageAlerts ?? false }
    var storageThreshold: Double { minimumFreeGB ?? 10 }
    var wantsAlerts: Bool { alerts || monitorsStorage }
    mutating func sanitize() {
        var seen = Set<MonitorMetric>(); metrics = metrics.filter { seen.insert($0).inserted }
        threshold = threshold.isFinite ? min(99, max(50, threshold)) : 90
        if let refreshSeconds, ![1, 2, 5, 10, 15, 30].contains(refreshSeconds) { self.refreshSeconds = 5 }
        if let minimumFreeGB { self.minimumFreeGB = minimumFreeGB.isFinite ? min(500, max(1, minimumFreeGB)) : 10 }
        if !wantsAlerts { notifications = false }
    }
}

struct MonitorAlertGate {
    private var since: Double?
    private var lastAlert: Double?
    mutating func reset() { since = nil; lastAlert = nil }
    mutating func breakContinuity() { since = nil }
    mutating func sample(high: Bool, now: Double) -> Bool {
        guard high else { since = nil; return false }
        if since == nil { since = now }
        guard let since, now - since >= 30, lastAlert.map({ now - $0 >= 300 }) ?? true else { return false }
        lastAlert = now; return true
    }
}

/// Pure demand policy: hidden consumers and disabled monitoring cost no timer wake.
struct MonitorDemand: Equatable {
    var metrics: Set<MonitorMetric> = []
    var processes = false
    var seconds: Int = 0

    static func resolve(preferences p: MonitorPreferences, detail: Bool, consumers: Set<MonitorMetric>, pulseEnabled: Bool = true) -> Self {
        var metrics = consumers
        if pulseEnabled && p.statusVisible { metrics.formUnion(p.metrics) }
        if pulseEnabled && p.alerts { metrics.formUnion([.cpu, .ram]) }
        if pulseEnabled && p.monitorsStorage { metrics.insert(.storage) }
        if pulseEnabled && detail { metrics.formUnion(MonitorMetric.allCases) }
        guard !metrics.isEmpty else { return .init() }
        let seconds = pulseEnabled && detail ? min(p.cadence, 10) : (((pulseEnabled && p.statusVisible) || !consumers.isEmpty) ? p.cadence : max(15, p.cadence))
        return .init(metrics: metrics, processes: pulseEnabled && detail && !p.isMinimal, seconds: seconds)
    }
}

/// Storage is sampled infrequently; use a distinct throttle from CPU/RAM to
/// avoid hiding one problem behind the other and send at most once per 5 min.
struct MonitorStorageAlertGate {
    private var lastAlert: Double?
    mutating func reset() { lastAlert = nil }
    mutating func sample(low: Bool, now: Double) -> Bool {
        guard low else { lastAlert = nil; return false }
        guard lastAlert.map({ now - $0 >= 300 }) ?? true else { return false }
        lastAlert = now; return true
    }
}

/// Serial sampler -> main actor bridge. Only one delivery can be queued;
/// latest detailed snapshot wins, a bounded compact history preserves
/// measured graph/alert samples across short main-thread stalls.
final class MonitorSampleMailbox<Sample>: @unchecked Sendable {
    struct Batch {
        var generation: Int
        var latest: Sample
        var compact: [Sample]
        var truncated: Bool
    }
    private let lock = NSLock()
    private let limit: Int
    private var pending: Batch?
    private var scheduled = false

    init(limit: Int = 60) { self.limit = max(1,limit) }

    /// True means the caller must enqueue a main delivery. Subsequent offers
    /// replace its payload, not enqueue additional closures.
    func offer(generation: Int, latest: Sample, compact: Sample) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if pending?.generation == generation {
            pending!.latest = latest
            pending!.compact.append(compact)
            if let count = pending?.compact.count, count > limit {
                pending!.compact.removeFirst(count-limit); pending!.truncated = true
            }
        } else {
            pending = Batch(generation:generation, latest:latest, compact:[compact], truncated:false)
        }
        guard !scheduled else { return false }
        scheduled = true; return true
    }

    /// The main delivery takes the newest contents atomically. An offer while
    /// it processes may enqueue one more delivery, never an unbounded queue.
    func take() -> Batch? {
        lock.lock(); defer { lock.unlock() }
        let batch = pending
        pending = nil; scheduled = false
        return batch
    }

    /// On teardown, drop retained data but keep the posted delivery flag.
    /// Its callback will either drain nothing or a new-generation batch.
    func discard() {
        lock.lock(); pending = nil; lock.unlock()
    }
}
