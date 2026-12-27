import Foundation
import Darwin

/// Darwin getifaddrs exposes 32-bit if_data byte counters. NET_RT_IFLIST2
/// returns if_msghdr2 / if_data64, keeping the full byte count across 4 GiB.
struct SystemMonitorNetwork {
    static func counters() -> [String: MonitorInterfaceCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        for _ in 0..<2 {
            var size = 0
            guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0, size < 32 * 1024 * 1024 else { return nil }
            var data = Data(count: size)
            let status = data.withUnsafeMutableBytes { raw in sysctl(&mib, UInt32(mib.count), raw.baseAddress, &size, nil, 0) }
            guard status == 0 else { continue }
            guard size <= data.count else { continue }
            return data.withUnsafeBytes { raw -> [String: MonitorInterfaceCounters]? in
                var result: [String: MonitorInterfaceCounters] = [:]
                var offset = 0
                while offset + 4 <= size {
                    let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                    guard length >= 4, offset + length <= size else { return nil }
                    if raw[offset + 3] == UInt8(RTM_IFINFO2), length >= MemoryLayout<if_msghdr2>.size {
                        let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                        var name = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                        if if_indextoname(UInt32(header.ifm_index), &name) != nil {
                            let label = String(cString: name)
                            // Count active physical Ethernet/Wi-Fi only. VPN tunnels and
                            // loopback would double-count tunneled traffic or local IPC.
                            if label.hasPrefix("en"), header.ifm_flags & IFF_UP != 0, header.ifm_flags & IFF_RUNNING != 0 {
                                result[label] = .init(received: header.ifm_data.ifi_ibytes, sent: header.ifm_data.ifi_obytes)
                            }
                        }
                    }
                    offset += length
                }
                return result
            }
        }
        return nil
    }
}
