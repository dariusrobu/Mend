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
        var parsed=0
        let lazy=[own,foreign,covered].lazy.map{item -> SnapWindowSnapshot in parsed+=1;return item}
        check(SnapWindowLookupGeometry.candidate(at:pointer,frontToBack:lazy,ownPID:100)==nil && parsed==1,"lazy Quartz lookup stops at first obstructing window")
        print("Window snap geometry, adjacent resize, foreign window identity and AX lookup safety tests passed")
    }
}
