import Foundation
@main struct KeepAwakePolicyTests {
    static func main() throws {
        var p = KeepAwakePreferences()
        let ac = KeepAwakePower(source:.external,percent:10)
        let low = KeepAwakePower(source:.battery,percent:20)
        let ok = KeepAwakePower(source:.battery,percent:50)
        precondition(KeepAwakePolicy.block(p,power:ac) == nil)
        precondition(KeepAwakePolicy.block(p,power:low) != nil)
        precondition(KeepAwakePolicy.block(p,power:ok) == nil)
        precondition(KeepAwakePolicy.block(p,power:.init(source:.unknown,percent:nil)) != nil)
        let proc = KeepAwakeProcessIdentity(pid: 123, startedSeconds: 100, startedMicroseconds: 1, name: "Render")
        precondition(proc.matches(.init(pid: 123, startedSeconds: 100, startedMicroseconds: 1, name: "Renamed")))
        precondition(!proc.matches(.init(pid: 123, startedSeconds: 101, startedMicroseconds: 1, name: "Render")))
        precondition(!proc.matches(nil))
        p.shortcutEnabled = true; precondition(p.usesShortcut)
        precondition(KeepAwakePolicy.block(p,power:.init(source:.battery,percent:nil)) != nil)
        p.onlyOnPower = true; precondition(KeepAwakePolicy.block(p,power:ok) != nil)
        p.onlyOnPower = false; p.automaticOnPower = true
        precondition(KeepAwakePolicy.automaticMatch(p,power:ac,running:[]))
        precondition(!KeepAwakePolicy.automaticMatch(p,power:ok,running:[]))
        p.apps = [.init(id:"com.example.work",name:"Work",path:"/Applications/Work.app")]
        precondition(KeepAwakePolicy.automaticMatch(p,power:ok,running:["com.example.work"]))
        var gate = KeepAwakePolicy.AutomaticGate()
        precondition(gate.shouldStart(match:true,allowed:true)); gate.stop(match:true)
        precondition(!gate.shouldStart(match:true,allowed:true))
        precondition(!gate.shouldStart(match:false,allowed:true))
        precondition(!gate.shouldStart(match:true,allowed:false))
        precondition(gate.shouldStart(match:true,allowed:true))
        p.minutes = 9999; p.minimumBattery = -4; p.apps += p.apps; p.normalize()
        precondition(p.minutes == 1440 && p.minimumBattery == 5 && p.apps.count == 1)
        let decoded = try JSONDecoder().decode(KeepAwakePreferences.self,from:JSONEncoder().encode(p)); precondition(decoded == p)
        print("Keep Awake policy tests passed: power, cutoff, triggers, stop/rearm, bounds, persistence")
    }
}
