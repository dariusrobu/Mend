import SwiftUI

/// Lightweight vector face, sharing the existing minute-based clock timeline.
struct MendDesktopAnalogClockFace: View {
    let date: Date
    let color: Color
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            guard side > 4 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = side * 0.46
            let outline = Path(ellipseIn: CGRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r))
            context.stroke(outline, with: .color(color.opacity(0.32)), lineWidth: max(0.5, side*0.012))
            func point(_ angle: Double, _ radius: CGFloat) -> CGPoint {
                CGPoint(x: center.x + CGFloat(sin(angle))*radius, y: center.y - CGFloat(cos(angle))*radius)
            }
            for i in 0..<12 {
                let a = Double(i) * .pi / 6
                var mark = Path(); mark.move(to: point(a, r*0.92)); mark.addLine(to: point(a, r*(i % 3 == 0 ? 0.77 : 0.84)))
                context.stroke(mark, with: .color(color.opacity(i % 3 == 0 ? 0.95 : 0.65)), style: StrokeStyle(lineWidth: max(0.5, side*(i % 3 == 0 ? 0.025 : 0.015)), lineCap: .round))
            }
            let c = Calendar.autoupdatingCurrent.dateComponents([.hour,.minute], from: date)
            let minute = Double(c.minute ?? 0)
            let hour = Double((c.hour ?? 0) % 12) + minute/60
            func hand(_ angle: Double, _ length: CGFloat, _ width: CGFloat) {
                var path = Path(); path.move(to: center); path.addLine(to: point(angle, r*length))
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: max(0.7, side*width), lineCap: .round))
            }
            hand(hour * .pi / 6, 0.51, 0.045)
            hand(minute * .pi / 30, 0.72, 0.027)
            let hub = side*0.035
            context.fill(Path(ellipseIn: CGRect(x: center.x-hub, y: center.y-hub, width: 2*hub, height: 2*hub)), with: .color(color))
        }.accessibilityLabel(date.formatted(.dateTime.hour().minute()))
    }
}
