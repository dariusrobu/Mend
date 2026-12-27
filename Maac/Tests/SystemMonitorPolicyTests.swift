import Foundation

@main
struct SystemMonitorPolicyTests {
    static func main() {
        var rates = MonitorRateAccumulator()
        let huge: UInt64 = 8_000_000_000
        assert(rates.sample(["en0": .init(received: huge, sent: huge)], at: 1).0 == nil)
        let second = rates.sample(["en0": .init(received: huge+5_000_000, sent: huge+250_000), "en1": .init(received: huge, sent: huge)], at: 3)
        assert(second.0 == 2_500_000 && second.1 == 125_000)
        let reset = rates.sample(["en0": .init(received: 12, sent: 9), "en1": .init(received: huge+100, sent: huge+200)], at: 4)
        assert(reset.0 == 100 && reset.1 == 200)
        assert(rates.sample(["en2": .init(received: huge, sent: huge)], at: 5).0 == nil)
        assert(rates.sample(["en2": .init(received: huge+1000, sent: huge+1000)], at: 400).0 == nil)
        rates.reset(); assert(rates.sample(["en0": .init(received: huge, sent: huge)], at: 401).0 == nil)
        assert(MonitorRateUnit.bytes.format(1_000_000) == "1.0 MB/s")
        assert(MonitorRateUnit.bits.format(1_000_000) == "8.0 Mb/s")
        assert(MonitorRateUnit.bytes.format(nil) == "—")
        assert(MonitorMiniGraph.levels([0,50,100,nil,Double.nan],percentage:true) == [nil,nil,nil,0,4,7,nil,nil])
        assert(MonitorMiniGraph.levels([10,20,40],percentage:false).suffix(3) == [2,4,7])
        assert(MonitorMiniGraph.levels([Double.infinity,-1],percentage:false).allSatisfy { $0 == nil })
        assert(MonitorMiniGraph.signature([nil,0,7]) == "-07")
        var p = MonitorPreferences(); p.metrics = [.cpu,.cpu,.network]; p.alerts = false; p.notifications = true; p.threshold = 1000; p.sanitize()
        assert(p.metrics == [.cpu,.network] && !p.notifications && p.threshold == 99)
        assert(try! JSONDecoder().decode(MonitorPreferences.self, from: JSONEncoder().encode(p)) == p)
        var gate = MonitorAlertGate(); assert(!gate.sample(high: true, now: 0)); assert(!gate.sample(high: true, now: 29)); assert(gate.sample(high: true, now: 30)); assert(!gate.sample(high: true, now: 100)); assert(gate.sample(high: true, now: 330)); assert(!gate.sample(high: false, now: 331))
        let none = MonitorPreferences()
        assert(MonitorDemand.resolve(preferences: none, detail: false, consumers: []) == MonitorDemand())
        assert(MonitorDemand.resolve(preferences: none, detail: false, consumers: [.cpu]).metrics == [.cpu])
        assert(!MonitorDemand.resolve(preferences: none, detail: false, consumers: [.cpu]).processes)
        assert(MonitorDemand.resolve(preferences: none, detail: true, consumers: []).processes)
        var textMode = none; textMode.statusVisible = true
        var graphMode = textMode; graphMode.display = .graph
        assert(MonitorDemand.resolve(preferences:textMode,detail:false,consumers:[]) == MonitorDemand.resolve(preferences:graphMode,detail:false,consumers:[]))
        var minimal = none; minimal.minimalMode = true
        assert(!MonitorDemand.resolve(preferences: minimal, detail: true, consumers: []).processes)
        minimal.storageAlerts = true; minimal.minimumFreeGB = 12; minimal.refreshSeconds = 1
        let alertDemand = MonitorDemand.resolve(preferences: minimal, detail:false,consumers: [])
        assert(alertDemand.metrics == [.storage] && alertDemand.seconds >= 15)
        assert(MonitorDemand.resolve(preferences: minimal, detail:true,consumers:[],pulseEnabled:false) == MonitorDemand())
        assert(MonitorDemand.resolve(preferences: minimal, detail:true,consumers:[.cpu],pulseEnabled:false).metrics == [.cpu])
        var storageGate = MonitorStorageAlertGate()
        assert(storageGate.sample(low:true,now:0))
        assert(!storageGate.sample(low:true,now:50))
        assert(storageGate.sample(low:true,now:300))
        assert(!storageGate.sample(low:false,now:301))
        assert(storageGate.sample(low:true,now:302))
        let mailbox = MonitorSampleMailbox<Int>(limit:3)
        assert(mailbox.offer(generation:1,latest:10,compact:1))
        assert(!mailbox.offer(generation:1,latest:20,compact:2))
        assert(!mailbox.offer(generation:1,latest:30,compact:3))
        assert(!mailbox.offer(generation:1,latest:40,compact:4))
        let batch = mailbox.take()!
        assert(batch.latest == 40 && batch.compact == [2,3,4] && batch.truncated)
        assert(mailbox.offer(generation:2,latest:50,compact:5))
        mailbox.discard()
        assert(!mailbox.offer(generation:3,latest:60,compact:6))
        assert(mailbox.take()?.generation == 3)
        assert(mailbox.offer(generation:3,latest:70,compact:7))
        assert(mailbox.take()?.latest == 70)
        var continuity = MonitorAlertGate()
        assert(!continuity.sample(high:true,now:0))
        assert(continuity.sample(high:true,now:30))
        continuity.breakContinuity()
        assert(!continuity.sample(high:true,now:31))
        assert(!continuity.sample(high:true,now:61)) // preserve cooldown
        // Verify the live public route table returns true 64-bit counters, without transmitting traffic.
        if let counters = SystemMonitorNetwork.counters() { for (name, value) in counters.sorted(by: { $0.key < $1.key }) { print("\(name): received=\(value.received) sent=\(value.sent)") } }
        else { fatalError("Unable to read route table") }
        print("Monitor rate, unit, reset, alert, and settings tests passed")
    }
}
