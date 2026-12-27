import Foundation
@main struct BackForthPreferencesTests {
    static func main() {
        let name = "Mend.synthetic.backforth.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        var p = BackForthPreferences.load(from: d)
        precondition(p.horizontalScroll && p.spaceGestures && p.gestureDistance == 60)
        p.distance = 500; precondition(p.gestureDistance == 120)
        p.distance = 12; precondition(p.gestureDistance == 30)
        p.distance = 50; p.spaceGestures = false; p.horizontalScroll = false; p.save(to: d)
        precondition(BackForthPreferences.load(from: d) == p)
        // Old JSON keeps its exact existing button behavior until opting into custom mappings.
        let old=Data("{\"horizontalScroll\":true,\"spaceGestures\":true,\"distance\":60}".utf8)
        let migrated=try! JSONDecoder().decode(BackForthPreferences.self,from:old)
        precondition(!migrated.customizing)
        precondition(migrated.effectiveMapping(.m4,reversed:false).click.action == .back)
        precondition(migrated.effectiveMapping(.m4,reversed:false).scrollUp.action == .horizontalScroll)
        precondition(migrated.effectiveMapping(.m5,reversed:false).moveUp.action == .missionControl)
        precondition(migrated.effectiveMapping(.m4,reversed:true).click.action == .forward)
        precondition(migrated.effectiveMapping(.m5,reversed:true).click.action == .back)
        var custom=migrated;var map=BackForthMapping();map.click=BackForthBinding(action:.launchpad);custom.setMapping(map,for:.m4)
        precondition(custom.effectiveMapping(.m4,reversed:false).click.action == .back)
        custom.customEnabled=true;custom.exclusions=[BackForthExclusion(bundleID:"example.app",name:"Example")];custom.save(to:d)
        precondition(custom.effectiveMapping(.m4,reversed:false).click.action == .launchpad)
        precondition(BackForthPreferences.load(from:d)==custom)
        precondition(!BackForthMapping().needsInterception,"fully native mapping must pass through")
        let click=BackForthBinding(action:.back),double=BackForthBinding(action:.hairline),hold=BackForthBinding(action:.radiaal)
        map.click=click;map.doubleClick=double;map.hold=hold
        map.moveLeft=BackForthBinding(action:.spaceLeft);map.scrollUp=BackForthBinding(action:.horizontalScroll);map.scrollDown=BackForthBinding(action:.volumeDown)
        var e=BackForthGestureEngine()
        precondition(e.down(.m4,at:0,mapping:map).isEmpty)
        precondition(e.up(.m4,at:0.1).isEmpty,"single click waits only if double mapped")
        precondition(e.advance(0.34).isEmpty)
        precondition(e.advance(0.36)==[.action(click,.trigger)])
        precondition(e.nextDeadline==nil,"no idle timer")
        _=e.down(.m4,at:1,mapping:map);_=e.up(.m4,at:1.04);_=e.down(.m4,at:1.15,mapping:map)
        precondition(e.up(.m4,at:1.2)==[.action(double,.trigger)],"two clicks trigger double only")
        precondition(e.advance(2).isEmpty)
        _=e.down(.m4,at:3,mapping:map)
        precondition(e.advance(3.41)==[.action(hold,.pressed)])
        precondition(e.advance(3.6).isEmpty)
        precondition(e.up(.m4,at:3.7)==[.action(hold,.released)],"Radiaal releases exactly once")
        _=e.down(.m4,at:4,mapping:map)
        precondition(e.move(dx:-70,dy:3,at:4.1)==[.action(map.moveLeft,.trigger)])
        precondition(e.move(dx:-100,dy:0,at:4.2).isEmpty)
        precondition(e.up(.m4,at:4.5).isEmpty,"motion suppresses hold and click")
        _=e.down(.m4,at:5,mapping:map)
        let h=e.scroll(up:true,at:5.1);precondition(h.consume && h.effects==[.horizontalScroll])
        let v=e.scroll(up:false,at:5.2);precondition(v.consume && v.effects==[.action(map.scrollDown,.trigger)])
        precondition(e.scroll(up:false,at:5.21).effects.isEmpty,"scroll action rate limited")
        precondition(e.up(.m4,at:5.6).isEmpty,"scroll suppresses hold and click")
        _=e.down(.m4,at:6,mapping:map);_=e.down(.m5,at:6.01,mapping:map)
        precondition(e.advance(6.5)==[.action(hold,.pressed)],"one Radiaal press even if both buttons held")
        precondition(e.cancel()==[.action(hold,.cancelled)],"pause or disconnect cancels one active Radiaal")
        precondition(e.nextDeadline==nil && !e.hasPressed && e.up(.m4,at:6.6).isEmpty)
        map.doubleClick = .none;map.hold = .none;map.click = .native
        _=e.down(.m5,at:7,mapping:map);precondition(e.up(.m5,at:7.01)==[.nativeClick(.m5)],"native click replay only once when another gesture needs interception")
        _=e.down(.m4,at:8,mapping:map);_=e.cancel();precondition(e.advance(9).isEmpty)
        // A physical hold can last longer than the plain hold timeout when
        // no standalone hold action is assigned, and mouse drivers may report
        // either raw deltas or absolute cursor movement.
        let legacy=migrated.effectiveMapping(.m5,reversed:false)
        for (point,action) in [(CGPoint(x:25,y:100),BackForthAction.spaceLeft),(CGPoint(x:175,y:100),.spaceRight),(CGPoint(x:100,y:25),.missionControl)]{
            _=e.down(.m5,at:10,mapping:legacy,location:CGPoint(x:100,y:100))
            precondition(e.advance(11).isEmpty)
            precondition(e.move(dx:0,dy:0,at:11.1,location:point)==[.action(BackForthBinding(action:action),.trigger)])
            precondition(e.move(dx:0,dy:0,at:11.2,location:point).isEmpty)
            precondition(e.up(.m5,at:11.3).isEmpty)
        }
        _=e.down(.m5,at:12,mapping:legacy,location:CGPoint(x:100,y:100))
        precondition(e.move(dx:35,dy:0,at:12.1,location:CGPoint(x:135,y:100)).isEmpty,"raw and absolute motion must not be double-counted")
        precondition(e.move(dx:30,dy:0,at:12.2,location:CGPoint(x:165,y:100))==[.action(legacy.moveRight,.trigger)])
        precondition(e.up(.m5,at:12.3).isEmpty)
        precondition(BackForthMotionDirection.detect(dx:59,dy:0,distance:60)==nil)
        precondition(BackForthMotionDirection.detect(dx:-61,dy:2,distance:60) == .left)
        precondition(BackForthMotionDirection.detect(dx:60,dy:60,distance:60)==nil)
        precondition(BackForthMotionDirection.detect(dx:0,dy:-70,distance:60) == .up)
        var modifier=BackForthModifiedScroll(enabled:true,modifier:.option,up:BackForthBinding(action:.volumeUp),down:BackForthBinding(action:.volumeDown))
        precondition(modifier.binding(flags:1<<19,upwards:true)?.action == .volumeUp)
        precondition(modifier.binding(flags:(1<<19)|(1<<20),upwards:true)==nil,"multi-key Radiaal not intercepted")
        modifier.enabled=false
        precondition(modifier.binding(flags:1<<19,upwards:true)==nil,"disabled modifier is native")
        precondition(migrated.modifiedScroll==nil,"new setting does not invalidate v1 preferences")
        var timing=migrated;timing.distance=72;timing.holdSeconds=0.55
        precondition(timing.differsOnlyInTiming(from:migrated),"slider changes debounce without changing runtime immediately")
        timing.customEnabled=true
        precondition(!timing.differsOnlyInTiming(from:migrated),"routing preference must save at once")
        var deadlines=BackForthGestureEngine()
        var timedMap=BackForthMapping();timedMap.hold=BackForthBinding(action:.radiaal)
        _=deadlines.down(.m4,at:1,mapping:timedMap);_=deadlines.down(.m5,at:1.2,mapping:timedMap)
        precondition(deadlines.nextDeadline==1.4,"minimum deadline unchanged without array allocation")
        _=deadlines.cancel();precondition(deadlines.nextDeadline==nil)
        print("BackForth preferences, legacy mapping, click/double/hold/motion/scroll, native replay and cancellation tests passed")
    }
}
