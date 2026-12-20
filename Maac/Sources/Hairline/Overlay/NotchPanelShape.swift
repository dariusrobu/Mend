import SwiftUI

/// The smooth outline used by the approved SwiftUI preview.
struct NotchPanelShape: InsettableShape {
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        return UnevenRoundedRectangle(topLeadingRadius: 20,
                                      bottomLeadingRadius: 36,
                                      bottomTrailingRadius: 36,
                                      topTrailingRadius: 20).path(in: r)
    }
}
