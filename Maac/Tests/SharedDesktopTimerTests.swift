import Foundation
import CoreGraphics

@main struct SharedDesktopTimerTests {
    @MainActor static func main() throws {
        let suite = "SharedDesktopTimerTest-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        var document = MendDesktopSceneDocument()
        document.connect(id:"test",name:"Test",size:CGSize(width:1440,height:900))
        var scene = document.displays["test"]!
        _ = scene.add(.timer,at:CGPoint(x:0.5,y:0.5))
        scene.widgets[0].timer.setMinutes(12)
        document.displays["test"] = scene
        defaults.set(try JSONEncoder().encode(document),forKey:"mend.desktop.scenes.v1")
        let timer = HairlineTimerStore(defaults:defaults)
        let hairline = timer, desktop = timer
        precondition(hairline.state.duration == 720 && desktop.remaining == 720)
        desktop.setMinutes(17)
        precondition(hairline.state.duration == 1020 && hairline.display == "17:00")
        desktop.setDesktopVisible(true); hairline.setPresentation(.hidden)
        desktop.start()
        precondition(hairline.state.running && hairline.state.deadline == desktop.state.deadline)
        hairline.setMinutes(1); precondition(desktop.state.duration == 1020)
        hairline.pause(); precondition(!desktop.state.running)
        desktop.reset(); precondition(hairline.remaining == 1020)
        desktop.setDesktopVisible(false); hairline.setPresentation(.hidden)
        let reloaded = HairlineTimerStore(defaults:defaults)
        precondition(reloaded.state.duration == 1020 && reloaded.remaining == 1020)
        print("Shared Desktop Timer tests passed: legacy migration, shared duration, start/pause/reset and restart persistence")
    }
}
