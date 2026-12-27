import Foundation
import CoreGraphics

@main
struct HairlineInteractionTests {
    static func main() {
        let suite = "Mend.synthetic.interaction.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var prefs = HairlineInteractionPreferences.load(from: defaults)
        precondition(prefs.hover && prefs.click && prefs.autoHide && prefs.fullscreen && !prefs.shortcut)
        prefs.hover = false; prefs.shortcut = true; prefs.shortcutKey = .f8
        prefs.openDelay = 450; prefs.closeDelay = 1000; prefs.autoHide = false; prefs.fullscreen = false
        prefs.save(to: defaults)
        precondition(HairlineInteractionPreferences.load(from: defaults) == prefs)
        precondition(prefs.openSeconds == 0.45 && prefs.closeSeconds == 1)
        prefs.openDelay = -10; prefs.closeDelay = 9999
        precondition(prefs.openSeconds == 0 && prefs.closeSeconds == 2.5)
        var state = PanelState()
        state.toggleExplicitly()
        precondition(state.isOpen)
        state.closeAfterDelay(autoHide: false)
        precondition(state.isOpen, "pinned when auto-hide off")
        state.toggleExplicitly()
        precondition(!state.isOpen)
        state.lineEntered(); state.openAfterHover(); state.lineExited(); state.panelEntered()
        state.closeAfterDelay()
        precondition(state.isOpen)
        state.panelExited(); state.closeAfterDelay()
        precondition(!state.isOpen)
        let screens: [(CGRect, Double)] = [
            (CGRect(x: 0,y: 0,width: 1440,height: 900),0),
            (CGRect(x: 0,y: 0,width: 1512,height: 982),32),
            (CGRect(x: -2560,y: 50,width: 2560,height: 1440),0),
            (CGRect(x: 0,y: -1080,width: 1920,height: 1080),0),
            (CGRect(x: 0,y: 0,width: 320,height: 240),30)]
        for (frame, safe) in screens {
            let layout = HairlineAnchorLayout(screen: frame, safeTop: safe,
                lineSize: CGSize(width: 128,height: 22), panelSize: CGSize(width: 640,height: 500))
            precondition(frame.contains(layout.line) && frame.contains(layout.panel))
            precondition(layout.line.maxY == frame.maxY - safe)
            precondition(layout.panel.maxY <= layout.line.minY - 2)
            precondition(layout.panel.midX == frame.midX && layout.line.midX == frame.midX)
        }
        precondition(!HairlinePresentationGate.allows(screenAvailable: true,suspended: false,fullscreen: true,preferences: prefs))
        precondition(HairlinePresentationGate.allows(screenAvailable: true,suspended: false,fullscreen: false,preferences: prefs))
        precondition(!HairlinePresentationGate.allows(screenAvailable: true,suspended: true,fullscreen: false,preferences: prefs))
        prefs.fullscreen = true
        precondition(HairlinePresentationGate.allows(screenAvailable: true,suspended: false,fullscreen: true,preferences: prefs))
        let display = CGRect(x: -1920,y: 0,width: 1920,height: 1080)
        precondition(HairlinePresentationGate.matchesFullscreen(window: display, display: display))
        precondition(!HairlinePresentationGate.matchesFullscreen(window: display.insetBy(dx: 20,dy: 20), display: display))
        precondition(!HairlinePresentationGate.matchesFullscreen(window: CGRect(x: 0,y: 0,width: 1920,height: 1080), display: display))
        precondition(HairlineDisplaySelection.resolve(mode:.primary, fixed:2, active:3, connected:[1,2,3]) == 1)
        precondition(HairlineDisplaySelection.resolve(mode:.fixed, fixed:2, active:3, connected:[1,2,3]) == 2)
        precondition(HairlineDisplaySelection.resolve(mode:.active, fixed:2, active:3, connected:[1,2,3]) == 3)
        precondition(HairlineDisplaySelection.resolve(mode:.fixed, fixed:2, active:3, connected:[1]) == 1)
        precondition(HairlineDisplaySelection.resolve(mode:.active, fixed:nil, active:nil, connected:[]) == nil)
        print("Hairline interaction tests passed (persistent triggers, autohide, notch/external geometry, fullscreen/suspension gate)")
    }
}
