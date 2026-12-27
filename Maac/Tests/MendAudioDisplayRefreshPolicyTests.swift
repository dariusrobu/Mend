import Foundation

@main
struct MendAudioDisplayRefreshPolicyTests {
    static func main() {
        let volume: MendAudioRefreshDemand = .master
        assert(!volume.contains(.topology) && !volume.contains(.sessions))
        var coalesced: MendAudioRefreshDemand = .master
        coalesced.formUnion(.sessions)
        coalesced.formUnion(.presentation)
        assert(coalesced == [.master,.sessions,.presentation])
        assert(!MendAudioDiscoveryPolicy.wantsSessions(visible: false, adjusted: []))
        assert(MendAudioDiscoveryPolicy.wantsSessions(visible: true, adjusted: []))
        assert(MendAudioDiscoveryPolicy.wantsSessions(visible: false, adjusted: ["saved.bundle"]))
        assert(MendAudioDiscoveryPolicy.bundleFilter(visible: false, adjusted: ["saved.bundle"]) == ["saved.bundle"])
        assert(MendAudioDiscoveryPolicy.bundleFilter(visible: true, adjusted: ["saved.bundle"]) == nil)
        assert(!MendAudioDiscoveryPolicy.shouldReconcile(old: ["a"], new: ["a"], hasTap: true, explicitRetry: true))
        assert(MendAudioDiscoveryPolicy.shouldReconcile(old: ["a"], new: ["a"], hasTap: false, explicitRetry: true))
        assert(MendAudioDiscoveryPolicy.shouldReconcile(old: [], new: ["a"], hasTap: false, explicitRetry: false))
        assert(MendAudioDiscoveryPolicy.shouldReconcile(old: ["a"], new: [], hasTap: true, explicitRetry: false))
        assert(!MendBrightnessPolicy.shouldProbe(force: false, sameConnectedDisplay: true, knownHardware: false))
        assert(MendBrightnessPolicy.shouldProbe(force: true, sameConnectedDisplay: true, knownHardware: false))
        assert(MendBrightnessPolicy.shouldProbe(force: false, sameConnectedDisplay: false, knownHardware: false))
        assert(MendBrightnessPolicy.shouldProbe(force: false, sameConnectedDisplay: true, knownHardware: true))
        print("Audio refresh domains, hidden discovery/gain-only policy, and display probe gating passed")
    }
}
