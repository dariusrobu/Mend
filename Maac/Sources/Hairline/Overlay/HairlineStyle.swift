import SwiftUI
import AppKit

enum MendSurfaceStyle {
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    static func shortPanel(_ shape: some Shape = RoundedRectangle(cornerRadius: 16)) -> some View {
        shape.fill(reduceTransparency ? Color(nsColor: .windowBackgroundColor).opacity(0.96) : Color(nsColor: .windowBackgroundColor).opacity(0.64))
            .overlay(shape.stroke(Color(nsColor: .separatorColor).opacity(0.48), lineWidth: 0.8))
    }

    static func dense(_ shape: some Shape = RoundedRectangle(cornerRadius: 16)) -> some View {
        shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.94))
            .overlay(shape.stroke(Color(nsColor: .separatorColor).opacity(0.42), lineWidth: 0.8))
    }

    static var text: Color { Color(nsColor: .labelColor) }
}

enum HairlineStyle {
    // Very light neutral contrast veil, not an opaque panel. Native clear glass below.
    static let smokedGlass = Color(red: 0.035, green: 0.039, blue: 0.049)
    static let solidPanel = Color(red: 0.065, green: 0.07, blue: 0.085)
    static func panelFill(solid: Bool, strength: Double) -> Color {
        solid ? solidPanel : smokedGlass.opacity(strength)
    }
    @ViewBuilder
    static func glassSurface<S: InsettableShape>(_ shape: S, solid: Bool, strength: Double) -> some View {
        if solid {
            shape.fill(solidPanel)
                .overlay { shape.strokeBorder(.white.opacity(0.13), lineWidth: 0.8) }
        } else {
            // The blurred native backdrop is a separate layer behind the controls.
            // Avoid an opaque glass material drawn inside the hosting view.
            shape.fill(smokedGlass.opacity(strength))
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.06), .white.opacity(0.14)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 0.8)
                }
        }
    }
    static let accent = Color(nsColor: .labelColor).opacity(0.82)
    static let card = Color(nsColor: .windowBackgroundColor).opacity(0.24)
    static let hairline = Color(nsColor: .separatorColor).opacity(0.48)
}

struct HairlinePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(MendSurfaceStyle.reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
