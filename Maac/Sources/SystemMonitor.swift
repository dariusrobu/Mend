import AppKit
import SwiftUI
import IOKit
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
}

final class SystemSampler {
    private var lastCPU: (UInt64, UInt64)?
    private var lastNetwork: (Date, UInt64, UInt64)?
    private var lastProcessCPU: [pid_t: UInt64] = [:]
    private var lastProcessTime: Date?
    private let timebase: mach_timebase_info_data_t = {
        var value = mach_timebase_info_data_t()
        mach_timebase_info(&value)
        return value
    }()

    func sample() -> MonitorSnapshot {
        var result = MonitorSnapshot()
        result.cpu = cpuUsage()
        result.memory = memoryUsage()
        result.gpu = gpuUsage()
        let power = powerUsage()
        result.powerWatts = power.0
        result.powerLabel = power.1
        let network = networkSpeed()
        result.download = network.0
        result.upload = network.1
        result.processes = processLoads()
        return result
    }

    private func cpuUsage() -> Double? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        let user = UInt64(ticks.0), system = UInt64(ticks.1)
        let idle = UInt64(ticks.2), nice = UInt64(ticks.3)
        let busy = user + system + nice
        let total = busy + idle
        defer { lastCPU = (busy, total) }
        guard let lastCPU, total > lastCPU.1 else { return nil }
        return min(100, max(0, Double(busy - lastCPU.0) / Double(total - lastCPU.1) * 100))
    }

    private func memoryUsage() -> Double? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let total = ProcessInfo.processInfo.physicalMemory
        // Inactive and cached pages are reclaimable; count active, wired, and compressed pages.
        let usedPages = UInt64(info.active_count) + UInt64(info.wire_count) + UInt64(info.compressor_page_count)
        let used = usedPages * UInt64(vm_kernel_page_size)
        guard total > 0 else { return nil }
        return min(100, max(0, Double(min(total, used)) / Double(total) * 100))
    }

    private func gpuUsage() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let properties = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
              let value = properties["Device Utilization %"] as? NSNumber else { return nil }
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

    private func networkSpeed() -> (Double?, Double?) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return (nil, nil) }
        defer { freeifaddrs(head) }
        var received: UInt64 = 0, sent: UInt64 = 0
        var cursor = head
        while let address = cursor {
            let item = address.pointee
            let flags = Int32(item.ifa_flags)
            let name = String(cString: item.ifa_name)
            if flags & IFF_UP != 0 && flags & IFF_RUNNING != 0 && name.hasPrefix("en"),
               item.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
               let data = item.ifa_data?.assumingMemoryBound(to: if_data.self) {
                received += UInt64(data.pointee.ifi_ibytes)
                sent += UInt64(data.pointee.ifi_obytes)
            }
            cursor = item.ifa_next
        }
        let now = Date()
        defer { lastNetwork = (now, received, sent) }
        guard let lastNetwork, received >= lastNetwork.1, sent >= lastNetwork.2 else { return (nil, nil) }
        let seconds = now.timeIntervalSince(lastNetwork.0)
        guard seconds > 0 else { return (nil, nil) }
        return (Double(received - lastNetwork.1) / seconds, Double(sent - lastNetwork.2) / seconds)
    }

    private func processLoads() -> [ProcessLoad] {
        let needed = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard needed > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(needed) / MemoryLayout<pid_t>.size + 64)
        let bytes = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0 else { return [] }
        let now = Date()
        let interval = lastProcessTime.map { now.timeIntervalSince($0) } ?? 0
        var nextTimes: [pid_t: UInt64] = [:]
        var result: [ProcessLoad] = []
        for pid in pids.prefix(Int(bytes) / MemoryLayout<pid_t>.size) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            let total = info.pti_total_user + info.pti_total_system
            nextTimes[pid] = total
            var nameBuffer = [CChar](repeating: 0, count: 256)
            let nameLength = nameBuffer.withUnsafeMutableBufferPointer {
                proc_name(pid, $0.baseAddress, UInt32($0.count))
            }
            let name = nameLength > 0 ? String(cString: nameBuffer) : "PID \(pid)"
            let cpu: Double
            if interval > 0, let previous = lastProcessCPU[pid], total >= previous {
                let nanoseconds = Double(total - previous) * Double(timebase.numer) / Double(timebase.denom)
                cpu = nanoseconds / (interval * 1_000_000_000) * 100
            } else {
                cpu = 0
            }
            result.append(ProcessLoad(id: Int(pid), name: name, cpu: cpu, memoryBytes: info.pti_resident_size))
        }
        lastProcessCPU = nextTimes
        lastProcessTime = now
        return result
    }
}

@MainActor
final class SystemMonitor: ObservableObject {
    @Published private(set) var snapshot = MonitorSnapshot()
    @Published private(set) var history: [Double] = []
    var onUpdate: (() -> Void)?
    private let sampler = SystemSampler()
    private let queue = DispatchQueue(label: "com.robu.Maac.system-monitor", qos: .utility)
    private var timer: DispatchSourceTimer?

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(4))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let value = self.sampler.sample()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.snapshot = value
                if let watts = value.powerWatts {
                    self.history.append(watts)
                    if self.history.count > 45 { self.history.removeFirst() }
                }
                self.onUpdate?()
            }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() { timer?.cancel(); timer = nil }
}

private struct PowerLine: View {
    let values: [Double]
    var body: some View {
        GeometryReader { proxy in
            let maxValue = max(20, (values.max() ?? 0) * 1.15)
            Path { path in
                for (index, value) in values.enumerated() {
                    let x = proxy.size.width * CGFloat(index) / CGFloat(max(1, values.count - 1))
                    let y = proxy.size.height * (1 - CGFloat(value / maxValue))
                    if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
    }
}

struct SystemMonitorDetailsView: View {
    @ObservedObject var monitor: SystemMonitor

    private func speed(_ value: Double?) -> String {
        guard let value else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .decimal) + "/s"
    }

    private func processRow(_ process: ProcessLoad, isCPU: Bool) -> some View {
        HStack(spacing: 8) {
            Text(process.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(isCPU ? String(format: "%.1f%%", process.cpu) : ByteCountFormatter.string(fromByteCount: Int64(process.memoryBytes), countStyle: .memory))
                .monospacedDigit()
        }
    }

    var body: some View {
        let cpu = Array(monitor.snapshot.processes.sorted { $0.cpu > $1.cpu }.prefix(3))
        let ram = Array(monitor.snapshot.processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(3))
        return VStack(alignment: .leading, spacing: 8) {
            Text("TOP CPU PROCESSES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                if cpu.isEmpty { Text("No process data yet") }
                else { ForEach(cpu) { processRow($0, isCPU: true) } }
            }.frame(height: 51, alignment: .top)
            Text("TOP RAM PROCESSES").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                if ram.isEmpty { Text("No process data yet") }
                else { ForEach(ram) { processRow($0, isCPU: false) } }
            }.frame(height: 51, alignment: .top)
            Text("Per-app GPU usage unavailable")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
            Divider()
            HStack {
                Text(monitor.snapshot.powerLabel)
                Spacer()
                Text(monitor.snapshot.powerWatts.map { String(format: "%.1f W", $0) } ?? "—")
                    .monospacedDigit()
            }
            PowerLine(values: monitor.history).frame(height: 42)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.72))
            HStack {
                Text("↓ " + speed(monitor.snapshot.download))
                Spacer()
                Text("↑ " + speed(monitor.snapshot.upload))
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 280, height: 286)
    }
}
