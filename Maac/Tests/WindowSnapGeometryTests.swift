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
        print("Window snap geometry tests passed")
    }
}
