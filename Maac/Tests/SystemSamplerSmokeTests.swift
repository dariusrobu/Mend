import Foundation
import AppKit

@main struct SystemSamplerSmokeTests {
    @MainActor static func main() {
        let suite = "Mend.Pulse.Presentation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let monitor = SystemMonitor(defaults:defaults)
        let text = monitor.statusPresentation()
        precondition(text.image == nil && text.title.contains("CPU"))
        monitor.updatePreferences { p in p.display = .graph; p.minimalMode = true }
        let graph = monitor.statusPresentation()
        precondition(graph.image?.isTemplate == true && graph.image?.size.height == 20)
        precondition(graph.image?.tiffRepresentation?.isEmpty == false)
        precondition(monitor.statusPresentation().image === graph.image)
        let example = SystemMonitor.appearanceExample(.graph)
        precondition(example.title.contains("24%") && example.image?.tiffRepresentation?.isEmpty == false)
        precondition(SystemMonitor.appearanceExample(.text).image == nil)
        monitor.setPulseEnabled(false)
        precondition(monitor.statusPresentation().image == nil)
        print("Pulse text/graph native presentation, cache, minimal mode and disabled lifecycle passed")
        let sampler = SystemSampler()
        let limited = sampler.sample(metrics: [.ram])
        precondition(limited.memoryTotal == ProcessInfo.processInfo.physicalMemory)
        precondition(limited.gpu == nil && limited.cpu == nil && limited.download == nil && limited.battery == nil && limited.storageFree == nil && limited.processes.isEmpty)
        let start = ProcessInfo.processInfo.systemUptime
        let first = sampler.sample()
        let basicMilliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1000
        precondition(first.cpu == nil && first.download == nil && first.upload == nil)
        precondition(first.memoryTotal == ProcessInfo.processInfo.physicalMemory)
        precondition(first.memory.map { (0...100).contains($0) } ?? false)
        precondition(first.processes.isEmpty)
        _ = sampler.sample(includeProcesses: true)
        Thread.sleep(forTimeInterval: 0.6)
        let detailStart = ProcessInfo.processInfo.systemUptime
        let measured = sampler.sample(includeProcesses: true)
        let detailMilliseconds = (ProcessInfo.processInfo.systemUptime - detailStart) * 1000
        precondition(measured.cpu.map { (0...100).contains($0) } ?? false)
        precondition(measured.download.map { $0.isFinite && $0 >= 0 } ?? true)
        precondition(measured.upload.map { $0.isFinite && $0 >= 0 } ?? true)
        precondition(measured.processes.count <= 10)
        precondition(measured.processes.allSatisfy { $0.cpu.isFinite && $0.cpu >= 0 })
        sampler.resetBaselines()
        let reset = sampler.sample()
        precondition(reset.cpu == nil && reset.download == nil && reset.upload == nil && reset.processes.isEmpty)
        print(String(format: "Live sampler smoke test passed; basic %.2f ms, details %.2f ms (one sample, not whole-app CPU)", basicMilliseconds, detailMilliseconds))
    }
}
