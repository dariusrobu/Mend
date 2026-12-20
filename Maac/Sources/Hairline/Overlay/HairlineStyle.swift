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
