import Foundation

enum HairlineTab: String, CaseIterable {
    case home, shelf, calendar, media
}

struct PanelState {
    private(set) var isOpen = false
    private(set) var isExpanded = false
    private(set) var overLine = false
    private(set) var overPanel = false
    private(set) var dragging = false

    mutating func lineEntered() { overLine = true }
    mutating func lineExited() { overLine = false }
    mutating func panelEntered() { overPanel = true }
    mutating func panelExited() { overPanel = false }
    mutating func openAfterHover() { if overLine { isOpen = true; isExpanded = true } }
    mutating func openExplicitly() { isOpen = true; isExpanded = true }
    mutating func expand() { isOpen = true; isExpanded = true }
    mutating func dragStarted() { dragging = true; isOpen = true; isExpanded = true }
    mutating func dragEnded() { dragging = false }
    mutating func closeAfterDelay(autoHide: Bool = true) {
        if autoHide && !overLine && !overPanel && !dragging { isOpen = false; isExpanded = false }
    }
    mutating func toggleExplicitly() {
        if isOpen { escape() } else { openExplicitly() }
    }
    mutating func escape() { isOpen = false; isExpanded = false; overLine = false; overPanel = false }
}
