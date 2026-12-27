import Foundation

@main
struct MendDockVisibilityTests {
    static func main() {
        let suite = "Mend.DockVisibility.Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let visibility = MendDockVisibility(defaults: defaults)
        assert(visibility.preferred)
        assert(!visibility.set(false) { _ in false })
        assert(visibility.preferred)
        assert(visibility.set(false) { !$0 })
        assert(!MendDockVisibility(defaults: defaults).preferred)
        assert(!visibility.set(true) { _ in false })
        assert(!visibility.preferred)
        assert(visibility.set(true) { $0 })
        assert(visibility.preferred)
        let url=URL(fileURLWithPath:"/Applications/Mend.app")
        let unrelated:[String:Any]=["tile-data":["bundle-identifier":"com.example.other","file-data":["_CFURLString":"file:///Applications/Other.app/"]]]
        let ownID:[String:Any]=["tile-data":["bundle-identifier":"com.robu.Maac","file-data":["_CFURLString":"file:///Other/Mend.app/"]]]
        let ownPath:[String:Any]=["tile-data":["file-data":["_CFURLString":"file:///Applications/Mend.app/"]]]
        let sameNameOtherPath:[String:Any]=["tile-data":["file-data":["_CFURLString":"file:///Other/Mend.app/"]]]
        assert(!MendDockVisibility.containsOwnTile([unrelated,sameNameOtherPath],bundleID:"com.robu.Maac",bundleURL:url))
        assert(MendDockVisibility.containsOwnTile([unrelated,ownID],bundleID:"com.robu.Maac",bundleURL:url))
        assert(MendDockVisibility.containsOwnTile([ownPath],bundleID:nil,bundleURL:url))
        defaults.set([unrelated,ownID],forKey:"persistent-apps")
        assert(MendDockVisibility.residualDockMessage(bundleID:"com.robu.Maac",bundleURL:url,dockDefaults:defaults)?.contains("pinned")==true)
        defaults.set([unrelated],forKey:"persistent-apps")
        defaults.set([ownPath],forKey:"recent-apps")
        assert(MendDockVisibility.residualDockMessage(bundleID:"com.robu.Maac",bundleURL:url,dockDefaults:defaults)?.contains("recent-app")==true)
        print("Dock visibility: defaults, persistence, native policy rejection passed")
    }
}
