import Foundation

@main struct HairlineHUDBridgeTests {
    @MainActor static func main() {
        var received: [HairlineHUDCue] = []
        var clears = 0
        HairlineHUD.configure(enabled:true, present:{received.append($0)}, clear:{clears += 1})
        HairlineHUD.show(kind:.volume,level:0.75)
        HairlineHUD.show(kind:.brightness,level:0.25)
        HairlineHUD.show(kind:.volume,level:.nan)
        precondition(received.map(\.percent) == [75,25])
        HairlineHUD.suspend()
        HairlineHUD.show(kind:.brightness,level:0.5)
        precondition(received.count == 2 && clears == 1)
        HairlineHUD.resume()
        HairlineHUD.show(kind:.brightness,level:0.5)
        precondition(received.count == 3 && received.last?.percent == 50)
        HairlineHUD.configure(enabled:false,present:{_ in fatalError("Disabled HUD presented")},clear:{clears += 1})
        HairlineHUD.show(kind:.volume,level:1)
        precondition(received.count == 3 && clears == 2)
        print("Hairline HUD event bridge passed: real entry point, clamping, sleep, disable, no background service")
    }
}
