import AppKit
import CoreBluetooth
import IOKit.ps
import SwiftUI

struct MendBatteryRow: Identifiable, Equatable {
    let id: String
    let name: String
    let percent: Int?
    let charging: Bool
    let symbol: String
}

@MainActor
final class MendDesktopBatteriesStore: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var rows: [MendBatteryRow] = []
    private var central: CBCentralManager?
    private var timer: Timer?
    private var active = false
    private var generation = 0
    private var powerProcess: Process?
    private var powerRequestInFlight = false
    private var powerReadings: [AccessoryPowerReading] = []
    private var powerReadAt: Date?
    private var connectedRows: [MendBatteryRow] = []
    private let batteryService = CBUUID(string: "180F")

    private struct AccessoryPowerReading {
        let id: String
        let name: String
        let percent: Int
        let charging: Bool
    }

    func activate() {
        guard !active else { return }
        active = true
        generation += 1
        central = CBCentralManager(delegate: self, queue: .main)
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer?.tolerance = 6
    }

    func deactivate() {
        active = false
        generation += 1
        timer?.invalidate()
        timer = nil
        if powerProcess?.isRunning == true { powerProcess?.terminate() }
        powerProcess = nil
        powerRequestInFlight = false
        powerReadings = []
        powerReadAt = nil
        connectedRows = []
        central?.delegate = nil
        central = nil
        rows = []
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    private func refresh() {
        guard active else { return }
        var result = powerSources()
        if let central, central.state == .poweredOn {
            let peripherals = central.retrieveConnectedPeripherals(withServices: [batteryService])
            var seenIDs = Set<String>()
            for peripheral in peripherals {
                let id = peripheral.identifier.uuidString
                guard seenIDs.insert(id).inserted else { continue }
                let name = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                result.append(MendBatteryRow(id: "ble:\(id)",
                                             name: name?.isEmpty == false ? name! : "Bluetooth accessory",
                                             percent: nil, charging: false,
                                             symbol: "dot.radiowaves.left.and.right"))
            }
        }
        connectedRows = result
        publishRows()
        requestPowerRead()
    }

    private func publishRows() {
        let readings = powerReadAt.map { Date().timeIntervalSince($0) < 90 ? powerReadings : [] } ?? []
        let bluetoothCounts = Dictionary(connectedRows.filter { $0.id.hasPrefix("ble:") }.map(\.name)
            .map { ($0, 1) }, uniquingKeysWith: +)
        let readingCounts = Dictionary(readings.map { ($0.name, 1) }, uniquingKeysWith: +)
        let readingIDCounts = Dictionary(readings.map { ($0.id, 1) }, uniquingKeysWith: +)
        var result = connectedRows.map { row in
            guard row.id.hasPrefix("ble:"), bluetoothCounts[row.name] == 1,
                  readingCounts[row.name] == 1,
                  let reading = readings.first(where: { $0.name == row.name }),
                  readingIDCounts[reading.id] == 1 else { return row }
            return MendBatteryRow(id: row.id, name: row.name, percent: reading.percent,
                                  charging: reading.charging, symbol: row.symbol)
        }
        let powerSourceNames = Set(connectedRows.filter { $0.id.hasPrefix("ups:") }.map(\.name))
        for reading in readings {
            guard bluetoothCounts[reading.name] == nil,
                  !powerSourceNames.contains(reading.name),
                  readingIDCounts[reading.id] == 1 else { continue }
            result.append(MendBatteryRow(id: "pmset:\(reading.id)", name: reading.name,
                                         percent: reading.percent, charging: reading.charging,
                                         symbol: "dot.radiowaves.left.and.right"))
        }
        if rows != result { rows = result }
    }

    private func requestPowerRead() {
        guard active, !powerRequestInFlight else { return }
        powerRequestInFlight = true
        let currentGeneration = generation
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "accps"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        powerProcess = process
        DispatchQueue.global(qos: .utility).async { [weak self] in
            do {
                try process.run()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
                    if process.isRunning { process.terminate() }
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let readings = process.terminationStatus == 0 ? Self.parsePowerReport(data) : []
                Task { @MainActor [weak self] in
                    guard let self, self.active, self.generation == currentGeneration else { return }
                    self.powerProcess = nil
                    self.powerRequestInFlight = false
                    self.powerReadings = readings
                    self.powerReadAt = Date()
                    self.publishRows()
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.active, self.generation == currentGeneration else { return }
                    self.powerProcess = nil
                    self.powerRequestInFlight = false
                    self.powerReadings = []
                    self.powerReadAt = nil
                    self.publishRows()
                }
            }
        }
    }

    nonisolated private static func parsePowerReport(_ data: Data) -> [AccessoryPowerReading] {
        guard let text = String(data: data, encoding: .utf8),
              let pattern = try? NSRegularExpression(pattern: #"^\s*-(.+?)\s+\(id=(\d+)\)\s+(\d{1,3})%;(.*)$"#) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { line -> AccessoryPowerReading? in
            let value = String(line)
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            guard let match = pattern.firstMatch(in: value, range: range), match.range == range,
                  let nameRange = Range(match.range(at: 1), in: value),
                  let idRange = Range(match.range(at: 2), in: value),
                  let percentRange = Range(match.range(at: 3), in: value),
                  let statusRange = Range(match.range(at: 4), in: value),
                  let percent = Int(value[percentRange]), percent <= 100 else { return nil }
            let name = value[nameRange].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !name.hasPrefix("InternalBattery") else { return nil }
            let status = value[statusRange].split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return AccessoryPowerReading(id: String(value[idRange]), name: name, percent: percent,
                                         charging: status.contains("charging"))
        }
    }

    private func powerSources() -> [MendBatteryRow] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [Any] else { return [] }
        var mac: MendBatteryRow?
        var accessories: [MendBatteryRow] = []
        for source in sources {
            guard let detail = IOPSGetPowerSourceDescription(info, source as CFTypeRef)?.takeUnretainedValue()
                    as? [String: Any],
                  detail["Is Present"] as? Bool != false,
                  detail["Power Source State"] as? String != "Off Line" else { continue }
            let type = detail["Type"] as? String
            guard type == "InternalBattery" || type == "UPS" else { continue }
            let current = (detail["Current Capacity"] as? NSNumber)?.doubleValue
            let maximum = (detail["Max Capacity"] as? NSNumber)?.doubleValue
            let percent: Int? = {
                guard let current, let maximum, maximum > 0, current >= 0, current <= maximum else { return nil }
                return Int((current / maximum * 100).rounded())
            }()
            let charging = detail["Is Charging"] as? Bool == true
            if type == "InternalBattery" {
                mac = MendBatteryRow(id: "mac", name: "Mac", percent: percent,
                                     charging: charging, symbol: "laptopcomputer")
            } else {
                let name = (detail["Name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let label = name?.isEmpty == false ? name! : "UPS"
                let identifier = detail["Hardware Serial Number"] as? String ?? label
                accessories.append(MendBatteryRow(id: "ups:\(identifier)", name: label,
                                                 percent: percent, charging: charging,
                                                 symbol: "powerplug"))
            }
        }
        accessories.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (mac.map { [$0] } ?? []) + accessories
    }
}

struct MendDesktopBatteriesView: View {
    @ObservedObject var store: MendDesktopBatteriesStore

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("BATTERIES")
                .font(.system(size: 10, weight: .semibold)).tracking(1.4)
                .foregroundStyle(.white.opacity(0.75))
            ForEach(store.rows) { row in
                HStack(spacing: 9) {
                    Image(systemName: row.symbol)
                        .font(.system(size: 13)).frame(width: 19)
                        .foregroundStyle(.white.opacity(0.78))
                    Text(row.name).lineLimit(1)
                    Spacer(minLength: 4)
                    if row.charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10))
                    }
                    Text(row.percent.map { "\($0)%" } ?? "—")
                        .monospacedDigit()
                }
                .font(.system(size: 14, weight: .medium))
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
        .frame(width: 280, alignment: .leading)
    }
}
