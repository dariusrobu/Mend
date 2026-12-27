import Foundation
import SwiftUI
@main struct RadialConfigurationTests {
    static func check(_ condition: @autoclosure ()->Bool,_ message:String){
        guard condition() else { fatalError(message) }
    }
    static func main() throws {
        var c=RadialConfiguration.defaults()
        check(c.active.slotCount==6,"legacy simple mode stays six slots")
        check(c.active.visibleSlots.map(\.displayTitle)==["Finder","Safari","Notes","Terminal","Downloads","Settings"],"preserve defaults")
        let legacy=[LegacyRadialSlot(title:"My Folder",symbol:"folder",bundleID:nil,appPath:nil,folderPath:"/tmp")]
        let migrated=RadialConfiguration.defaults(legacy:legacy)
        check(migrated.active.slots[0].kind == .folder && migrated.active.slots[0].target == "/tmp","migration retains targets")
        let p=c.activeIndex;let old=c.active.slots
        c.profiles[p].slotCount=4;c.normalize();check(c.active.visibleSlots.count==4,"four sectors")
        c.profiles[p].slotCount=8;c.normalize();check(c.active.slots==old,"hidden slots survive")
        c.profiles[p].moveSlot(from:0,to:7);check(c.active.slots[7]==old[0],"drag swap")
        c.profiles[p].slots[0].setKind(.submenu)
        c.profiles[p].slots[0].children[0].setKind(.submenu)
        c.normalize();check(c.active.slots[0].children.count==4,"four second-layer slots")
        check(c.active.slots[0].children[0].kind == .empty,"no third-level nesting")
        var w=RadialSlot(kind:.website,target:"https://example.com")
        check(w.canRun,"valid website");w.target="file:///private";check(!w.canRun,"reject unsupported URL scheme")
        w.target="https://";check(!w.canRun,"reject missing host")
        var sys=RadialSlot(kind:.system,target:"System Settings");check(sys.canRun,"allowed system action");sys.target="arbitrary command";check(!sys.canRun,"no arbitrary shell")
        c.delay=5;c.opacity=0;c.submenuDelay=0;c.normalize()
        check(c.delay==1 && c.opacity==0.15 && c.submenuDelay==0.2,"clamp settings")
        var duplicate=c.active;duplicate.id=UUID();duplicate.name="Personal";c.profiles.append(duplicate);c.activeProfileID=duplicate.id
        c.trigger = .sideBack;c.selectionMode = .click
        let encoded=try JSONEncoder().encode(c)
        let recovered=try JSONDecoder().decode(RadialConfiguration.self,from:encoded)
        check(recovered==c && recovered.active.name=="Personal" && recovered.trigger.mouseButton==3,"profiles, actions and triggers persisted")
        for count in [4,6,8] {
            check(RadialGeometry.selection(dx:0,dy:0,count:count)==nil,"center cancels")
            for index in 0..<count{
                let p=RadialGeometry.point(index:index,count:count,radius:118)
                check(RadialGeometry.selection(dx:p.x,dy:-p.y,count:count)==index,"sector selection")
                let shape=RadialSegmentShape(index:index,count:count)
                let path=shape.path(in:CGRect(x:0,y:0,width:330,height:330))
                check(!path.contains(CGPoint(x:165,y:165)),"hollow center")
                check(path.contains(CGPoint(x:165+p.x,y:165+p.y)),"wedge contains its icon")
                check(!path.contains(CGPoint(x:165-p.x,y:165-p.y)),"no opposite wedge")
            }
        }
        check(c.allowsSecondLayer,"existing configuration defaults to enabled")
        check(c.active.secondRing.count == 4,"independent full outer ring")
        let ring=c.active.secondRing
        let children=c.active.slots[0].children
        c.secondLayerEnabled=false;c.normalize()
        check(!c.allowsSecondLayer && c.active.slots[0].children==children && c.active.secondRing==ring,"toggle off preserves submenu")
        let toggled=try JSONDecoder().decode(RadialConfiguration.self,from:JSONEncoder().encode(c))
        check(!toggled.allowsSecondLayer,"disabled preference persists")
        for count in [4,6,8] {for parent in 0..<count {for i in 0..<4 {
            let a=RadialFanGeometry.angle(parent:parent,count:count,child:i)
            check(RadialFanGeometry.child(dx:180*sin(a),dy:180*cos(a),parent:parent,count:count,expanded:false)==i,"peek child hit")
            check(RadialFanGeometry.child(dx:220*sin(a),dy:220*cos(a),parent:parent,count:count,expanded:true)==i,"expanded child hit")
            check(RadialFanGeometry.child(dx:118*sin(a),dy:118*cos(a),parent:parent,count:count,expanded:true)==nil,"root preserved")
            check(RadialFanGeometry.child(dx:220*sin(a),dy:220*cos(a),parent:parent,count:count,expanded:false)==nil,"hidden child outside peek")
        }}}
        check(RadialFanGeometry.hover(dx:0,dy:180,progress:0),"outer lip hover expands even at separator")
        check(RadialFanGeometry.child(dx:0,dy:180,progress:0)==nil,"separator is not an executable action")
        check(RadialFanGeometry.child(dx:194*sin(-RadialFanGeometry.span/8),dy:194*cos(-RadialFanGeometry.span/8),progress:0.5)==1,"animated position hit-testing")
        check(RadialFanGeometry.child(dx:179*sin(-RadialFanGeometry.span/8),dy:179*cos(-RadialFanGeometry.span/8),progress:1)==1,"hover remains selectable after expansion")
        check(RadialGeometry.selection(dx:0,dy:-118,count:6)==nil,"bottom separator is inactive")
        check(!RadialFanGeometry.hover(dx:0,dy:-180,progress:1),"outside the side arc never expands")
        // Actual release gestures use angular selection, independent of painted glass bounds.
        for count in [4,6,8] {
            for i in 0..<count {
                let a=RadialGeometry.angle(index:i,count:count)
                for distance in [28.0,95,160,450] {
                    check(RadialGestureGeometry.choice(dx:sin(a)*distance,dy:cos(a)*distance,count:count,outerUnlocked:false) == .root(i),"short flick selects any distance in its direction")
                }
            }
            check(RadialGestureGeometry.choice(dx:0,dy:0,count:count,outerUnlocked:true)==nil,"returning to center cancels")
        }
        check(RadialGeometry.directionSelection(dx:0,dy:-200,count:6) != nil,"360-degree seam never dead")
        check(!RadialGestureGeometry.outerUnlocked(elapsed:0.19,delay:0.4,enabled:true),"outer remains locked on fast release")
        check(!RadialGestureGeometry.outerUnlocked(elapsed:0.39,delay:0.4,enabled:true),"hold strictly enforced")
        check(RadialGestureGeometry.outerUnlocked(elapsed:0.40,delay:0.4,enabled:true),"long hold unlocks ring")
        check(!RadialGestureGeometry.outerUnlocked(elapsed:5,delay:0.4,enabled:false),"disabled ring cannot unlock")
        for parent:Int? in [nil,0,2,5] {for i in 0..<4 {
            let a=RadialFanGeometry.angle(parent:parent,count:6,child:i)
            check(RadialGestureGeometry.choice(dx:350*sin(a),dy:350*cos(a),count:6,outerUnlocked:true,parent:parent) == .outer(i),"long outward flick can overshoot and still reach every outer slot")
            check(RadialGestureGeometry.choice(dx:120*sin(a),dy:120*cos(a),count:6,outerUnlocked:true,parent:parent) != .outer(i),"near directional gesture preserves main ring")
        }}
        var edited=c.active
        let preserved=edited.slots
        for i in 0..<4 {edited.updateSlot(-1,child:i){slot in slot.setKind(.app);slot.title="Outer \(i)";slot.bundleID="example.outer.\(i)"}}
        edited.normalize()
        check(edited.secondRing.map(\.title)==["Outer 0","Outer 1","Outer 2","Outer 3"],"all four visual outer slots can be assigned independently")
        check(edited.slots==preserved,"outer edits do not mutate root or submenu")
        let persisted=try JSONDecoder().decode(RadialProfile.self,from:JSONEncoder().encode(edited))
        check(persisted.secondRing == edited.secondRing,"all outer slot assignments persist")
        // The visual wheel's drop/tap map must independently select every inner and outer address.
        for count in [4,6,8] {
            for i in 0..<count {
                let a=RadialGeometry.angle(index:i,count:count)
                check(RadialEditorGeometry.address(dx:sin(a)*110,dy:cos(a)*110,diameter:400,count:count,outerEnabled:true,parent:nil) == .root(i),"each root sector has independent hit/drop address")
            }
            for i in 0..<4 {
                let a=RadialFanGeometry.angle(parent:nil,count:count,child:i)
                check(RadialEditorGeometry.address(dx:sin(a)*171,dy:cos(a)*171,diameter:400,count:count,outerEnabled:true,parent:nil) == .outer(i),"each outer sector has independent hit/drop address")
                check(RadialEditorGeometry.address(dx:sin(a)*171,dy:cos(a)*171,diameter:400,count:count,outerEnabled:false,parent:nil)==nil,"hidden outer has no drop target")
                let b=RadialFanGeometry.angle(parent:1,count:count,child:i)
                check(RadialEditorGeometry.address(dx:sin(b)*171,dy:cos(b)*171,diameter:400,count:count,outerEnabled:true,parent:1) == .submenu(1,i),"submenu drag address distinct from global outer")
            }
        }
        check(RadialEditorGeometry.address(dx:0,dy:0,diameter:400,count:6,outerEnabled:true,parent:nil)==nil,"center is not a slot")
        var visual=RadialConfiguration.defaults().active
        let app=RadialSlot(title:"Calendar",kind:.app,symbol:"calendar",bundleID:"com.apple.iCal")
        let drag=RadialEditorDrag(item:app)
        check(RadialEditorDrag.parse(drag.text)?.item==app,"library drag round trip")
        for i in 0..<4{check(visual.put(RadialSlot(title:"App \(i)",kind:.app,bundleID:"test.\(i)"),at:.outer(i)),"each outer accepts library drop")}
        check(visual.secondRing.map(\.title)==["App 0","App 1","App 2","App 3"],"all four drop assignments independent")
        let rootBefore=visual.slots[2],outerBefore=visual.secondRing[3]
        check(visual.swapEditorSlots(.root(2),.outer(3)),"cross ring reorder works")
        check(visual.slots[2]==outerBefore && visual.secondRing[3]==rootBefore,"reorder swaps only two addresses")
        let submenu=RadialSlot(title:"Actions",kind:.submenu,children:(0..<4).map{_ in RadialSlot()})
        check(!visual.put(submenu,at:.outer(0)),"third-level nesting cannot be created via drop")
        check(!visual.put(app,at:.outer(9)),"invalid drop rejected")
        let source=RadialEditorDrag(profileID:visual.id,address:.outer(2));check(RadialEditorDrag.parse(source.text)?.address == .outer(2),"reorder payload preserves outer address")
        check(RadialEditorDrag.parse("hello")==nil,"foreign text ignored")
        var batch=RadialConfiguration.defaults().active
        let first=batch.slots[2],before=batch.slots[3]
        batch.slots[4].setKind(.empty);batch.slots[5].setKind(.empty)
        let items=(0..<4).map{RadialSlot(title:"Batch \($0)",kind:.app,bundleID:"test.batch.\($0)")}
        check(batch.putBatch(items,startingAt:.root(2))==3,"batch replaces explicit first slot and fills empty slots")
        check(batch.slots[2].title=="Batch 0" && batch.slots[3]==before && batch.slots[4].title=="Batch 1" && batch.slots[5].title=="Batch 2","batch never silently overwrites other assignments")
        check(first != batch.slots[2],"explicit replacement allowed")
        let multiPayload=RadialEditorDrag(items:items)
        check(RadialEditorDrag.parse(multiPayload.text)?.items==items,"multi-drag round-trip")
        var systemActions:[RadialSystemAction]=[]
        for action in RadialSystemAction.allCases where action.bundleID == nil {
            check(action.slot.canRun,"valid shared system action")
            RadialRuntime.perform(action.slot,onSystemAction:{systemActions.append($0)})
        }
        check(systemActions.count==11 && systemActions.contains(.brightnessUp) && systemActions.contains(.hairline),"shared controls use callbacks instead of arbitrary commands")
        // Window Snap is a first-class action in any valid Radiaal address.
        let wins=RadialWindowAction.standard
        check(wins.count==15 && Set(wins.map(\.id)).count==wins.count,"stable named window action IDs")
        check(wins.allSatisfy{$0.slot.canRun && $0.slot.kind == .windowSnap},"every default window action can be assigned")
        let snap=RadialWindowAction.standard.first!.slot
        check(visual.put(snap,at:.root(0)) && visual.put(snap,at:.outer(2)),"snap actions root and outer")
        check(visual.put(submenu,at:.root(1)) && visual.put(snap,at:.submenu(1,2)),"snap actions in submenu")
        let snapRoundTrip=try JSONDecoder().decode(RadialProfile.self,from:JSONEncoder().encode(visual))
        check(snapRoundTrip.editorSlot(.root(0))?.target==snap.target && snapRoundTrip.editorSlot(.outer(2))?.target==snap.target && snapRoundTrip.editorSlot(.submenu(1,2))?.target==snap.target,"all window assignments persist")
        let payload=RadialEditorDrag(item:snap)
        check(RadialEditorDrag.parse(payload.text)?.item==snap,"snap action supports direct library drag")
        var invoked:[String]=[]
        RadialRuntime.perform(snap,onWindowSnapAction:{invoked.append($0)})
        check(invoked==[snap.target],"runtime dispatches stable target through injected callback, no actual windows moved")
        let configured=RadialWindowAction(id:"zone:"+UUID().uuidString,title:"My zone",symbol:"rectangle")
        check(configured.slot.canRun,"stable custom zone target syntax")
        RadialRuntime.perform(configured.slot,onWindowSnapAction:{invoked.append($0)})
        check(invoked==[snap.target],"deleted or unavailable zone must not execute")
        RadialRuntime.perform(configured.slot,windowActions:RadialWindowAction.catalog([configured]),onWindowSnapAction:{invoked.append($0)})
        check(invoked==[snap.target,configured.id],"configured zone requires live catalog")
        let invalid=RadialSlot(kind:.windowSnap,target:"zone:../../bin/sh")
        check(!invalid.canRun,"arbitrary targets rejected")
        RadialRuntime.perform(invalid,onWindowSnapAction:{invoked.append($0)})
        check(invoked.count==2,"invalid action cannot dispatch")
        let searchApp=RadialSlot(title:"Visual Studio Code",kind:.app,target:"/Applications/Visual Studio Code.app",bundleID:"com.microsoft.VSCode")
        check(searchApp.matchesLibrarySearch("  studio visual  "),"multi-word app search in any order")
        check(searchApp.matchesLibrarySearch("vscode"),"search matches bundle identifier")
        check(searchApp.matchesLibrarySearch("   "),"blank search shows all apps")
        check(!searchApp.matchesLibrarySearch("Safari"),"search excludes unrelated apps")
        check(RadialSlot(title:"Café",kind:.app,target:"/Applications/Café.app").matchesLibrarySearch("cafe"),"diacritic-insensitive search")
        var slider=c;slider.opacity=0.25
        check(slider.differsOnlyInSliders(from:c),"only continuous sliders debounce persistence")
        slider.enabled.toggle()
        check(!slider.differsOnlyInSliders(from:c),"enable/safety changes persist immediately")
        let suite="Mend.synthetic.radiaal.persistence.\(UUID().uuidString)"
        let defaults=UserDefaults(suiteName:suite)!
        defer{defaults.removePersistentDomain(forName:suite)}
        let store=RadialStore(defaults:defaults)
        store.update{$0.opacity=0.29}
        check(store.configuration.opacity==0.29,"slider appears immediately")
        check(defaults.data(forKey:RadialStore.key)==nil,"slider pending disk save")
        store.flushPendingSave()
        let persistedSlider=try JSONDecoder().decode(RadialConfiguration.self,from:defaults.data(forKey:RadialStore.key)!)
        check(persistedSlider.opacity==0.29,"closing/quit flush persists last slider")
        store.update{$0.enabled=false}
        let persistedEnabled=try JSONDecoder().decode(RadialConfiguration.self,from:defaults.data(forKey:RadialStore.key)!)
        check(!persistedEnabled.enabled,"module off persists immediately")
        // Modifier-only Radiaal is independent from keyed chords sharing modifiers.
        let chord=RadialTrigger.commandShift.modifierChord!
        check(chord.keyCode==nil && RadialTrigger.sideBack.modifierChord==nil,"mouse triggers do not reserve keyboard chords")
        var registry=MendShortcutPolicy()
        registry.replace(owner:.hairline,chords:[MendShortcutChord(keyCode:37,flags:chord.flags)])
        registry.replace(owner:.radiaal,chords:[chord])
        check(registry.canActivate(owner:.radiaal,chord:chord),"keyed shortcut with same modifiers coexists")
        registry.clear(owner:.radiaal);registry.replace(owner:.windowSnap,chords:[chord]);registry.replace(owner:.radiaal,chords:[chord])
        check(!registry.canActivate(owner:.radiaal,chord:chord) && registry.conflict(owner:.radiaal,chord:chord) == .windowSnap,"exact modifier conflict blocks Radiaal")
        registry.clear(owner:.windowSnap);check(registry.canActivate(owner:.radiaal,chord:chord),"release transfers reservation")
        print("Radiaal geometry, directional gestures, hold gate, visual editor drop addresses, all outer slots, migration, window snapping actions, shortcut ownership, persistence and profiles: passed")
    }
}
