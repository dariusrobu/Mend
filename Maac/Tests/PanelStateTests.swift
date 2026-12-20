import Foundation

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}

@main
struct PanelStateTests {
    static func main() {
        var state = PanelState()
        state.lineEntered()
        check(!state.isOpen, "hover must wait for debounce")
        state.lineExited()
        state.openAfterHover()
        check(!state.isOpen, "passing the line must not open the panel")

        state.lineEntered()
        state.openAfterHover()
        check(state.isOpen, "dwell opens panel")
        check(state.isExpanded, "hover opens the full media and calendar panel")
        state.expand()
        check(state.isExpanded, "click expands panel")
        state.lineExited()
        state.panelEntered()
        state.closeAfterDelay()
        check(state.isOpen, "crossing into panel keeps it open")

        state.panelExited()
        state.dragStarted()
        state.closeAfterDelay()
        check(state.isOpen, "drag keeps panel open")
        state.dragEnded()
        state.closeAfterDelay()
        check(!state.isOpen, "panel closes after drag and exit")

        state.openExplicitly()
        check(state.isExpanded, "menu opens expanded panel")
        state.escape()
        check(!state.isOpen, "Escape closes panel")
        check(!state.isExpanded, "Escape clears expanded state")
        print("PanelState tests passed")
    }
}
