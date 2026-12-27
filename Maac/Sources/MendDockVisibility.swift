import Foundation

/// Apply the native accessory/regular activation policy first, and only persist
/// a new preference when macOS accepts it. Never modifies the user's Dock pins.
struct MendDockVisibility {
    static let key = "mend.showDockIcon"
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var preferred: Bool { defaults.object(forKey: Self.key) == nil ? true : defaults.bool(forKey: Self.key) }
    @discardableResult
    func set(_ visible: Bool, apply: (Bool) -> Bool) -> Bool {
        guard apply(visible) else { return false }
        defaults.set(visible, forKey: Self.key)
        return true
    }
    /// Dock aliases are independent from an application's activation policy.
    /// Inspect only; do not write the Dock preference domain or change pins.
    static func residualDockMessage(bundleID:String?,bundleURL:URL,
                                    dockDefaults:UserDefaults? = UserDefaults(suiteName:"com.apple.dock")) -> String? {
        guard let dockDefaults else{return nil}
        let pinned = dockDefaults.array(forKey:"persistent-apps") as? [[String:Any]] ?? []
        let recent = dockDefaults.array(forKey:"recent-apps") as? [[String:Any]] ?? []
        if containsOwnTile(pinned,bundleID:bundleID,bundleURL:bundleURL) {
            return "Mend is pinned in the macOS Dock. Remove its Dock alias once (right-click → Options → Remove from Dock). Mend stays available in the menu bar."
        }
        if containsOwnTile(recent,bundleID:bundleID,bundleURL:bundleURL) {
            return "macOS is keeping a recent-app alias for Mend. Right-click that alias and choose Remove from Dock if available."
        }
        return nil
    }
    static func containsOwnTile(_ items:[[String:Any]],bundleID:String?,bundleURL:URL)->Bool {
        items.contains { item in
            guard let tile=item["tile-data"] as? [String:Any] else{return false}
            if let id=tile["bundle-identifier"] as? String,let bundleID,!bundleID.isEmpty,id==bundleID{return true}
            guard let file=tile["file-data"] as? [String:Any],let raw=file["_CFURLString"] as? String else{return false}
            let url=raw.hasPrefix("/") ? URL(fileURLWithPath:raw):URL(string:raw)
            return url?.isFileURL==true && url?.standardizedFileURL.resolvingSymlinksInPath().path==bundleURL.standardizedFileURL.resolvingSymlinksInPath().path
        }
    }

}
