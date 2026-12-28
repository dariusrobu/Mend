import AppKit

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

@main
struct WindowSnapGeometryTests {
    static func main() {
        for width in [999.0, 1000.0, 1001.0] {
            let visible = CGRect(x: 87, y: 34, width: width, height: 777)
            let leftThird = SnapZone.leftThird.frame(in: visible)
            let centerThird = SnapZone.centerThird.frame(in: visible)
            let rightThird = SnapZone.rightThird.frame(in: visible)
            let leftTwoThirds = SnapZone.leftTwoThirds.frame(in: visible)
            let rightTwoThirds = SnapZone.rightTwoThirds.frame(in: visible)

            check(leftThird.minX == visible.minX, "left column must start at display edge")
            check(leftThird.maxX == centerThird.minX, "left and center columns must meet")
            check(centerThird.maxX == rightThird.minX, "center and right columns must meet")
            check(rightThird.maxX == visible.maxX, "right column must reach display edge")
            check(leftTwoThirds.maxX == rightThird.minX, "left two thirds must meet right third")
            check(leftThird.maxX == rightTwoThirds.minX, "left third must meet right two thirds")
            check([leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds]
                .allSatisfy { $0.minY == visible.minY && $0.maxY == visible.maxY },
                  "column layouts must use the full visible height")
        }
        let screen = CGRect(x: -1200, y: 40, width: 1200, height: 900)
        let old = CGRect(x: -1195, y: 45, width: 590, height: 890)
        let neighbor = CGRect(x: -595, y: 45, width: 590, height: 890)
        let enlarged = CGRect(x: -1195, y: 45, width: 710, height: 890)
        let adjusted = SnapResizeGeometry.neighbor(before: old, after: enlarged, neighbor: neighbor, gap: 10, bounds: screen)
        check(adjusted?.minX == -475 && adjusted?.maxX == -5, "adjacent resize preserves right edge and gap")
        check(SnapResizeGeometry.neighbor(before: old, after: old.offsetBy(dx: 120, dy: 0), neighbor: neighbor, gap: 10, bounds: screen) == nil, "moving a window must not resize its neighbor")
        check(SnapResizeGeometry.neighbor(before: old, after: CGRect(x: old.minX, y: old.minY, width: 1150, height: old.height), neighbor: neighbor, gap: 10, bounds: screen) == nil, "reject unusably narrow neighbor")
        let lower = CGRect(x: -1195, y: 45, width: 1190, height: 400)
        let upper = CGRect(x: -1195, y: 455, width: 1190, height: 480)
        let lowerExpanded = CGRect(x: -1195, y: 45, width: 1190, height: 500)
        check(SnapResizeGeometry.neighbor(before: lower, after: lowerExpanded, neighbor: upper, gap: 10, bounds: screen)?.minY == 555, "vertical neighbor adjusts on offset screen")
        check(SnapResizeGeometry.neighbor(before: old, after: enlarged, neighbor: CGRect(x: -595, y: 1000, width: 590, height: 200), gap: 10, bounds: screen) == nil, "nonadjacent windows unaffected")
        // A system-wide AX point lookup was unsafe when the click belonged to
        // Mend. Quartz snapshots are ordered front-to-back, with no AX objects.
        let origin = CGRect(x: -1200, y: 120, width: 900, height: 700)
        let pointer = CGPoint(x: -1150, y: 145)
        let foreign = SnapWindowSnapshot(id: 20, pid: 200, bounds: origin, layer: 0, alpha: 1, onScreen: true)
        let covered = SnapWindowSnapshot(id: 21, pid: 201, bounds: origin, layer: 0, alpha: 1, onScreen: true)
        let own = SnapWindowSnapshot(id: 30, pid: 100, bounds: origin, layer: 0, alpha: 1, onScreen: true)
        let popup = SnapWindowSnapshot(id: 31, pid: 202, bounds: origin, layer: 12, alpha: 1, onScreen: true)
        let invisible = SnapWindowSnapshot(id: 32, pid: 100, bounds: origin, layer: 12, alpha: 0, onScreen: true)
        let offscreen = SnapWindowSnapshot(id: 33, pid: 100, bounds: origin, layer: 0, alpha: 1, onScreen: false)
        check(SnapWindowLookupGeometry.candidate(at: pointer, frontToBack: [foreign, covered], ownPID: 100) == foreign, "choose the visible frontmost window on an offset display")
        check(SnapWindowLookupGeometry.candidate(at: pointer, frontToBack: [own, foreign], ownPID: 100) == nil, "own settings must not hit-test or snap the covered foreign window")
        check(SnapWindowLookupGeometry.candidate(at: pointer, frontToBack: [popup, foreign], ownPID: 100) == nil, "system popup blocks lookup of windows behind it")
        check(SnapWindowLookupGeometry.candidate(at: pointer, frontToBack: [offscreen, invisible, foreign], ownPID: 100) == foreign, "hidden or transparent windows do not intercept metadata lookup")
        check(SnapWindowLookupGeometry.candidate(at: CGPoint(x: 0, y: 0), frontToBack: [foreign], ownPID: 100) == nil, "no window under this point")
        // Recreate the observed Xiaomi 2560×1440 Dock backing surface.
        let dockLayer = Int(CGWindowLevelForKey(.dockWindow))
        let mainDisplay = SnapCaptureDisplay(bounds: CGRect(x:0,y:0,width:2560,height:1440),
                                             workArea: CGRect(x:0,y:30,width:2560,height:1320))
        let externalDisplay = SnapCaptureDisplay(frame:CGRect(x:2560,y:127,width:1920,height:1080),
                                                 visibleFrame:CGRect(x:2560,y:127,width:1920,height:1080),top:1440)
        check(externalDisplay.bounds == CGRect(x:2560,y:233,width:1920,height:1080), "offset monitor Quartz conversion")
        let mainPointer = CGPoint(x:1300,y:76)
        let dockBacking = SnapWindowSnapshot(id:41,pid:300,bounds:mainDisplay.bounds,layer:dockLayer,alpha:1,onScreen:true)
        let app = SnapWindowSnapshot(id:98,pid:400,bounds:CGRect(x:129,y:60,width:2315,height:1317),layer:0,alpha:1,onScreen:true)
        let behind = SnapWindowSnapshot(id:99,pid:401,bounds:app.bounds,layer:0,alpha:1,onScreen:true)
        let mainOwn = SnapWindowSnapshot(id:100,pid:100,bounds:app.bounds,layer:0,alpha:1,onScreen:true)
        let systemPopup = SnapWindowSnapshot(id:101,pid:500,bounds:app.bounds,layer:12,alpha:1,onScreen:true)
        let fakeDock = SnapWindowSnapshot(id:42,pid:301,bounds:mainDisplay.bounds,layer:dockLayer,alpha:1,onScreen:true)
        let realDockStrip = SnapWindowSnapshot(id:43,pid:300,bounds:CGRect(x:1200,y:60,width:200,height:45),layer:dockLayer,alpha:1,onScreen:true)
        let displays = [mainDisplay, externalDisplay]
        func lookup(_ windows:[SnapWindowSnapshot], at point:CGPoint=mainPointer) -> SnapWindowSnapshot? {
            SnapWindowLookupGeometry.candidate(at:point,frontToBack:windows,ownPID:100,displays:displays,isDockProcess:{$0==300})
        }
        check(SnapWindowLookupGeometry.candidate(at:mainPointer,frontToBack:[dockBacking,app],ownPID:100)==nil, "reproduce B46 rejection")
        check(lookup([dockBacking,app,behind])==app, "skip exact verified Dock backing, recover frontmost window")
        check(lookup([dockBacking,mainOwn,app])==nil, "Mend settings remain an obstruction")
        check(lookup([dockBacking,systemPopup,app])==nil, "system popup remains an obstruction")
        check(lookup([fakeDock,app])==nil, "do not trust arbitrary full-screen layer-20 process")
        check(lookup([realDockStrip,app])==nil, "never skip a real Dock strip")
        check(lookup([dockBacking,app],at:CGPoint(x:1300,y:1360))==nil, "outside usable area the backing still blocks")
        check(lookup([dockBacking])==nil, "backing alone is not a target")
        let secondaryPointer = CGPoint(x:4000,y:615)
        let secondaryApp = SnapWindowSnapshot(id:6491,pid:401,bounds:CGRect(x:3942,y:600,width:920,height:436),layer:0,alpha:1,onScreen:true)
        check(lookup([dockBacking,secondaryApp],at:secondaryPointer)==secondaryApp, "secondary display remains unaffected")
        let secondaryBacking = SnapWindowSnapshot(id:44,pid:300,bounds:externalDisplay.bounds,layer:dockLayer,alpha:1,onScreen:true)
        check(lookup([secondaryBacking,secondaryApp],at:secondaryPointer)==secondaryApp, "verified backing on offset secondary display is also skipped")
        // B48 logs proved cursor sprites at the public cursor level obscure the
        // pointer even when the real window and Dock backing are eligible.
        let cursorLevel = Int(CGWindowLevelForKey(.cursorWindow))
        let cursorBounds = CGRect(x:mainPointer.x-5,y:mainPointer.y-5,width:28,height:40)
        let cursor = SnapWindowSnapshot(id:60,pid:600,bounds:cursorBounds,layer:cursorLevel,alpha:1,onScreen:true,systemCursor:true)
        let secondCursor = SnapWindowSnapshot(id:61,pid:600,bounds:cursorBounds,layer:cursorLevel,alpha:1,onScreen:true,systemCursor:true)
        let fakeCursor = SnapWindowSnapshot(id:62,pid:601,bounds:cursorBounds,layer:cursorLevel,alpha:1,onScreen:true)
        let largeShield = SnapWindowSnapshot(id:63,pid:600,bounds:mainDisplay.bounds,layer:cursorLevel,alpha:1,onScreen:true,systemCursor:true)
        check(lookup([cursor,secondCursor,dockBacking,app,behind])==app, "B49 skips multiple actual WindowServer cursor sprites and verified Dock backing")
        check(lookup([fakeCursor,dockBacking,app])==nil,"unknown cursor-level owner still blocks")
        check(lookup([largeShield,dockBacking,app])==nil,"large cursor-level surface still blocks")
        check(lookup([cursor,dockBacking,mainOwn,app])==nil,"cursor bypass never skips Mend")
        check(lookup([cursor,dockBacking,systemPopup,app])==nil,"cursor bypass never skips popup")
        let secondaryCursor = SnapWindowSnapshot(id:64,pid:600,bounds:CGRect(x:3995,y:610,width:28,height:28),layer:cursorLevel,alpha:1,onScreen:true,systemCursor:true)
        check(lookup([secondaryCursor,secondaryBacking,secondaryApp],at:secondaryPointer)==secondaryApp,"B49 cursor and Dock bypass on offset screen")
        let moved = SnapWindowSnapshot(id: 20, pid: 200, bounds: origin.offsetBy(dx: 30, dy: 80), layer: 0, alpha: 1, onScreen: true)
        let reused = SnapWindowSnapshot(id: 20, pid: 201, bounds: origin, layer: 0, alpha: 1, onScreen: true)
        check(SnapWindowLookupGeometry.current(for: foreign, in: [covered, reused, moved], ownPID: 100) == moved, "resolve stable ID and original process even after movement")
        check(SnapWindowLookupGeometry.current(for: foreign, in: [reused], ownPID: 100) == nil, "never resolve a recycled window ID belonging to a different process")
        check(SnapWindowLookupGeometry.current(for: foreign, in: [moved], ownPID: 200) == nil, "never resolve a local AppKit window")
        let initialFrame = foreign.appKitFrame(top: 900)
        let movedFrame = moved.appKitFrame(top: 900)
        check(initialFrame == CGRect(x: -1200, y: 80, width: 900, height: 700), "retain the initial Quartz frame for Undo and synchronized resize")
        check(movedFrame.minY == initialFrame.minY - 80 && movedFrame.minX == initialFrame.minX + 30, "convert Quartz top-origin movement to AppKit coordinates")
        check(SnapWindowLookupGeometry.matchingIndices(frames: [initialFrame, movedFrame.offsetBy(dx: 1, dy: -2)], against: [movedFrame]) == [1], "match current geometry within bounded tolerance, not stale origin")
        check(SnapWindowLookupGeometry.matchingIndices(frames: [movedFrame, movedFrame], against: [movedFrame]) == [0, 1], "duplicate geometry remains ambiguous and must be rejected by runtime")
        let transitStart = CGRect(x: 200, y: 300, width: 900, height: 600)
        let transitEnd = transitStart.offsetBy(dx: 120, dy: -60)
        let halfway = transitStart.offsetBy(dx: 60, dy: -30)
        check(SnapWindowLookupGeometry.matchingMovingIndices(frames: [halfway, halfway.offsetBy(dx: 0, dy: 80)], before: transitStart, after: transitEnd) == [0], "match asynchronous moving frame only inside its motion corridor")
        check(SnapWindowLookupGeometry.matchingMovingIndices(frames: [halfway, halfway], before: transitStart, after: transitEnd) == [0,1], "ambiguity is retained")
        check(SnapWindowLookupGeometry.matchingMovingIndices(frames: [halfway.insetBy(dx: -10, dy: -10)], before: transitStart, after: transitEnd).isEmpty, "resizing cannot masquerade as window movement")
        check(SnapWindowLookupGeometry.uniqueIdentity(frames:[halfway],samples:[transitStart,transitEnd],phase:.preview)==0,"AX movement between Quartz observations is valid for preview")
        check(SnapWindowLookupGeometry.uniqueIdentity(frames:[transitEnd,halfway],samples:[transitStart,transitEnd],phase:.preview)==nil,"exact endpoint plus motion candidate remains ambiguous")
        check(SnapWindowLookupGeometry.uniqueIdentity(frames:[halfway],samples:[transitStart,transitEnd],phase:.settled)==nil,"never use moving corridor to resize a window")
        check(SnapWindowLookupGeometry.uniqueIdentity(frames:[transitEnd.offsetBy(dx:2,dy:1)],samples:[transitEnd,transitEnd],phase:.settled)==0,"settled exact identity tolerates bounded sampling rounding")
        check(SnapWindowLookupGeometry.uniqueIdentity(frames:[transitEnd,transitEnd],samples:[transitEnd,transitEnd],phase:.settled)==nil,"reject duplicate settled geometry")
        check(SnapWindowLookupGeometry.uniqueIdentity(frames:[transitEnd.offsetBy(dx:20,dy:20)],samples:[transitEnd,transitEnd],phase:.settled)==nil,"do not snap a different same-size window by nearest distance")
        check(SnapWindowLookupGeometry.uniqueIdentity(frames:[halfway],samples:[transitStart,transitStart,transitEnd],phase:.preview)==0,"one fresh sample brackets delayed Quartz movement")
        check(!SnapWindowLookupGeometry.mayResolve(attempts: 2, edgeRelevant: false), "free drag has only two lookup attempts")
        check(SnapWindowLookupGeometry.mayResolve(attempts: 2, edgeRelevant: true) && !SnapWindowLookupGeometry.mayResolve(attempts: 4, edgeRelevant: true), "edge receives a bounded additional retry budget")
        check(!SnapWindowLookupGeometry.shouldResolve(start: pointer, point: pointer), "ordinary click must perform no AX lookup")
        check(!SnapWindowLookupGeometry.shouldResolve(start: pointer, point: CGPoint(x: pointer.x + 15, y: pointer.y)), "small accidental movement is not a drag")
        check(SnapWindowLookupGeometry.shouldResolve(start: pointer, point: CGPoint(x: pointer.x + 16, y: pointer.y)), "only actual pointer travel permits foreign AX lookup")
        let gate = SnapOperationGate()
        gate.set(1); check(gate.allows(1), "current gesture can resolve")
        gate.set(2); check(!gate.allows(1) && gate.allows(2), "release or disable invalidates a queued old AX lookup")
        gate.set(3); check(!gate.allows(2), "settings changes invalidate the old gesture before new work")
        let display=CGRect(x:-1000,y:0,width:1000,height:800)
        let center=CGPoint(x:-500,y:400),edge=CGPoint(x:-990,y:400)
        check(!SnapWindowLookupGeometry.shouldProbePosition(point:center,screenFrame:display,activation:.edge,modifierHeld:false,existingOverlay:false),"ordinary free drag skips AX position probe")
        check(SnapWindowLookupGeometry.shouldProbePosition(point:edge,screenFrame:display,activation:.edge,modifierHeld:false,existingOverlay:false),"edge activation immediately permits position probe")
        check(SnapWindowLookupGeometry.shouldProbePosition(point:center,screenFrame:display,activation:.modifier,modifierHeld:true,existingOverlay:false),"modifier activates on any screen position")
        check(!SnapWindowLookupGeometry.shouldProbePosition(point:edge,screenFrame:display,activation:.modifier,modifierHeld:false,existingOverlay:false),"modifier-only mode never probes inactive edge")
        check(SnapWindowLookupGeometry.shouldProbePosition(point:center,screenFrame:display,activation:.edge,modifierHeld:false,existingOverlay:true),"existing overlay still gets normal position checks and dismissal")
        let usable = CGRect(x: -950, y: 80, width: 950, height: 690)
        let mapped = SnapWindowLookupGeometry.layoutEdgePoint(CGPoint(x: -999, y: 799), visibleFrame: usable)
        check(usable.contains(mapped), "physical edge outside Dock/menu work area must map into the assigned layout")
        check(mapped.x < usable.minX + 1 && mapped.y > usable.maxY - 1, "preserve nearest edge and corner")
        check(SnapWindowLookupGeometry.movedWithoutResizing(before: origin, after: origin.offsetBy(dx: 20, dy: 0)), "release validates real movement")
        check(!SnapWindowLookupGeometry.movedWithoutResizing(before: origin, after: origin), "a click is not a snap")
        check(!SnapWindowLookupGeometry.movedWithoutResizing(before: origin, after: CGRect(x: origin.minX + 20, y: origin.minY, width: origin.width + 20, height: origin.height)), "resizing is not a move")
        var parsed=0
        let lazy=[own,foreign,covered].lazy.map{item -> SnapWindowSnapshot in parsed+=1;return item}
        check(SnapWindowLookupGeometry.candidate(at:pointer,frontToBack:lazy,ownPID:100)==nil && parsed==1,"lazy Quartz lookup stops at first obstructing window")
        print("Window snap geometry, adjacent resize, foreign window identity and AX lookup safety tests passed")
        if CommandLine.arguments.contains("--live-probe") {
            let screens=NSScreen.screens, top=screens.first?.frame.maxY ?? 0
            let capture=screens.map{SnapCaptureDisplay(frame:$0.frame,visibleFrame:$0.visibleFrame,top:top)}
            let windows=SnapQuartzWindows.snapshots(options:[.optionOnScreenOnly,.excludeDesktopElements],relativeTo:kCGNullWindowID)
            if let point = CGEvent(source:nil)?.location {
                let before=SnapWindowLookupGeometry.candidate(at:point,frontToBack:windows,ownPID:SnapQuartzWindows.ownPID,displays:capture,isDockProcess:{NSRunningApplication(processIdentifier:$0)?.bundleIdentifier=="com.apple.dock"})
                let after=SnapQuartzWindows.candidate(at:point,displays:capture,diagnostic:{print("LIVE actual cursor \($0)")})
                print("LIVE actual pointer=\(point) candidate=\(after?.id ?? 0) layer=\(after?.layer ?? -1) synthetic=\(before?.id ?? 0)")
            }
            for display in capture {
                // Pick points inside the usable screen; report only window IDs and layers.
                let a=display.workArea
                for point in [CGPoint(x:a.midX,y:a.minY+46),CGPoint(x:a.midX,y:a.midY)] {
                    let before=SnapWindowLookupGeometry.candidate(at:point,frontToBack:windows,ownPID:SnapQuartzWindows.ownPID)
                    let after=SnapWindowLookupGeometry.candidate(at:point,frontToBack:windows,ownPID:SnapQuartzWindows.ownPID,
                        displays:capture,isDockProcess:{NSRunningApplication(processIdentifier:$0)?.bundleIdentifier=="com.apple.dock"})
                    print("LIVE point=\(point) B46=\(before?.id ?? 0) B47=\(after?.id ?? 0)")
                }
            }
        }
    }
}
