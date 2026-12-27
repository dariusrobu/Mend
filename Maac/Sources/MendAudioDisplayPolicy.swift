import Foundation

struct MendAppAudioLevel: Codable, Equatable {
    var volume: Double = 1
    var muted: Bool = false
    var gain: Float { muted ? 0 : Float(MendAudioTapPolicy.normalized(volume)) }
    var needsTap: Bool { gain < 0.999 }
}
enum MendAudioTapPolicy {
    static func normalized(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 1
    }
    static func compatibleRoute(processDevices: [UInt32], outputDevices: Set<UInt32>, defaultOutput: UInt32) -> Bool {
        defaultOutput != 0 && Set(processDevices).intersection(outputDevices) == [defaultOutput]
    }
    static func wantsTap(enabled: Bool, level: MendAppAudioLevel, running: Bool, routesToOutput: Bool) -> Bool {
        enabled && level.needsTap && running && routesToOutput
    }
}

/// Independent HAL refresh domains. A master-volume event must not discover
/// devices or applications; gain-only writes to existing taps need no discovery.
struct MendAudioRefreshDemand: OptionSet {
    let rawValue: UInt8
    static let topology = Self(rawValue: 1 << 0)
    static let master = Self(rawValue: 1 << 1)
    static let sessions = Self(rawValue: 1 << 2)
    static let presentation = Self(rawValue: 1 << 3)
    static let all: Self = [.topology, .master, .sessions, .presentation]
}
enum MendAudioDiscoveryPolicy {
    static func wantsSessions(visible: Bool, adjusted: Set<String>) -> Bool { visible || !adjusted.isEmpty }
    static func bundleFilter(visible: Bool, adjusted: Set<String>) -> Set<String>? {
        visible ? nil : adjusted
    }
    static func shouldReconcile(old: Set<String>, new: Set<String>, hasTap: Bool, explicitRetry: Bool) -> Bool {
        old != new || (!hasTap && explicitRetry)
    }
}

enum MendBrightnessPolicy {
    /// Screen-parameter notifications can be frequent (resolution/Spaces).
    /// Do not reissue DDC discovery on a known unsupported connection unless
    /// the device identity changes or the user explicitly checks hardware.
    static func shouldProbe(force: Bool, sameConnectedDisplay: Bool, knownHardware: Bool) -> Bool {
        force || !sameConnectedDisplay || knownHardware
    }
    static func normalized(_ value: Double, software: Bool) -> Double {
        value.isFinite ? min(1, max(software ? 0.15 : 0.05, value)) : 1
    }
    static func shouldRestore(actual: Double, lastApplied: Double) -> Bool {
        actual.isFinite && lastApplied.isFinite && abs(actual - lastApplied) < 0.04
    }
}

enum MendDDCBrightnessPacket {
    static func get() -> [UInt8] { packet([0x51, 0x82, 0x01, 0x10]) }
    static func set(_ value: UInt16) -> [UInt8] {
        packet([0x51,0x84,0x03,0x10,UInt8(truncatingIfNeeded: value >> 8),UInt8(truncatingIfNeeded: value)])
    }
    private static func packet(_ bytes: [UInt8]) -> [UInt8] { bytes + [bytes.reduce(0x6e, ^)] }
    static func parse(_ reply: [UInt8]) -> (maximum: UInt16, current: UInt16)? {
        // VESA Get VCP Feature reply, eleven bytes with destination 0x50 in checksum.
        guard reply.count == 11, reply[0] == 0x6e, reply[1] == 0x88, reply[2] == 0x02,
              reply[3] == 0, reply[4] == 0x10, reply.reduce(0x50, ^) == 0 else { return nil }
        let max = UInt16(reply[6]) << 8 | UInt16(reply[7])
        let current = UInt16(reply[8]) << 8 | UInt16(reply[9])
        guard max > 0, current <= max else { return nil }
        return (max, current)
    }
}


// Compact pop-up: size by the actual active rows, not a hard-coded empty panel.
enum MendAudioQuickLayout {
    enum Row { case adjustable, unavailable, error }
    static func rowsHeight(_ rows: [Row]) -> CGFloat {
        guard !rows.isEmpty else { return 0 }
        return rows.reduce(CGFloat(0)) { height, row in
            height + (row == .adjustable ? 46 : row == .unavailable ? 34 : 86)
        } + CGFloat(rows.count - 1) * 7
    }
}
