import Foundation

@main
struct MendAudioDisplayPolicyTests {
    static func main() {
        let unity = MendAppAudioLevel()
        let low = MendAppAudioLevel(volume: 0.2)
        let muted = MendAppAudioLevel(volume: 1, muted: true)
        assert(!unity.needsTap && unity.gain == 1)
        assert(low.needsTap && abs(low.gain - 0.2) < 0.001)
        assert(muted.needsTap && muted.gain == 0)
        assert(MendAppAudioLevel(volume: .nan).gain == 1)
        assert(MendAppAudioLevel(volume: -2).gain == 0)
        assert(MendAppAudioLevel(volume: 2).gain == 1)
        assert(!MendAudioTapPolicy.wantsTap(enabled: false, level: low, running: true, routesToOutput: true))
        assert(!MendAudioTapPolicy.wantsTap(enabled: true, level: unity, running: true, routesToOutput: true))
        assert(!MendAudioTapPolicy.wantsTap(enabled: true, level: low, running: false, routesToOutput: true))
        assert(!MendAudioTapPolicy.wantsTap(enabled: true, level: low, running: true, routesToOutput: false))
        assert(MendAudioTapPolicy.wantsTap(enabled: true, level: low, running: true, routesToOutput: true))
        assert(MendAudioTapPolicy.wantsTap(enabled: true, level: muted, running: true, routesToOutput: true))
        assert(MendAudioTapPolicy.compatibleRoute(processDevices: [8, 99], outputDevices: [8,9], defaultOutput: 8))
        assert(!MendAudioTapPolicy.compatibleRoute(processDevices: [8, 9], outputDevices: [8,9], defaultOutput: 8))
        assert(!MendAudioTapPolicy.compatibleRoute(processDevices: [], outputDevices: [8], defaultOutput: 8))
        assert(!MendAudioTapPolicy.compatibleRoute(processDevices: [9], outputDevices: [8,9], defaultOutput: 8))
        assert(MendAudioQuickLayout.rowsHeight([]) == 0)
        assert(MendAudioQuickLayout.rowsHeight([.unavailable, .unavailable]) == 75)
        assert(MendAudioQuickLayout.rowsHeight([.adjustable, .adjustable]) == 99)
        assert(MendAudioQuickLayout.rowsHeight([.error]) == 86)
        let encoded = try! JSONEncoder().encode(["test.bundle": muted])
        assert(try! JSONDecoder().decode([String:MendAppAudioLevel].self, from: encoded) == ["test.bundle": muted])
        assert(MendBrightnessPolicy.normalized(0, software: true) == 0.15)
        assert(MendBrightnessPolicy.normalized(0, software: false) == 0.05)
        assert(MendBrightnessPolicy.normalized(2, software: false) == 1)
        assert(MendBrightnessPolicy.normalized(.nan, software: true) == 1)
        assert(MendBrightnessPolicy.shouldRestore(actual: 0.51, lastApplied: 0.5))
        assert(!MendBrightnessPolicy.shouldRestore(actual: 0.8, lastApplied: 0.5))
        assert(!MendBrightnessPolicy.shouldRestore(actual: .nan, lastApplied: 0.5))
        assert(MendDDCBrightnessPacket.get() == [0x51, 0x82, 0x01, 0x10, 0xac])
        let packet = MendDDCBrightnessPacket.set(0x0123)
        assert(packet.dropLast() == [0x51,0x84,0x03,0x10,0x01,0x23])
        assert(packet.reduce(0x6e, ^) == 0)
        var reply: [UInt8] = [0x6e,0x88,0x02,0,0x10,0,0,100,0,35]
        reply.append(reply.reduce(0x50,^))
        let parsed = MendDDCBrightnessPacket.parse(reply)
        assert(parsed?.maximum == 100 && parsed?.current == 35)
        assert(MendDDCBrightnessPacket.parse(Array(reply.dropLast())) == nil)
        reply[10] ^= 0x01
        assert(MendDDCBrightnessPacket.parse(reply) == nil)
        reply[10] ^= 0x01
        reply[3] = 1
        reply[10] = reply.dropLast().reduce(0x50,^)
        assert(MendDDCBrightnessPacket.parse(reply) == nil)
        print("Audio gain, tap policy, display restore and DDC packet tests passed")
    }
}
