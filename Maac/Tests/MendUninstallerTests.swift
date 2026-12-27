import Foundation

@main struct MendUninstallerTests {
    static func main() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.path.hasPrefix("/var/") ? URL(fileURLWithPath: "/private" + fm.temporaryDirectory.path) : fm.temporaryDirectory
        let root = temp.appendingPathComponent("mend-uninstall-fixture-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let home = root.appendingPathComponent("home")
        let apps = root.appendingPathComponent("Applications")
        let system = root.appendingPathComponent("Library")
        let lib = home.appendingPathComponent("Library")
        let app = apps.appendingPathComponent("Example.app")
        let support = lib.appendingPathComponent("Application Support/com.example.App")
        let cache = lib.appendingPathComponent("Caches/com.example.App")
        let prefs = lib.appendingPathComponent("Preferences/com.example.App.plist")
        let other = lib.appendingPathComponent("Caches/com.example.App2")
        let group = lib.appendingPathComponent("Group Containers/com.example.App")
        let userDocs = lib.appendingPathComponent("Containers/com.example.App/Data/Documents")
        let fakeJob = lib.appendingPathComponent("LaunchAgents/com.example.App.fake.plist")
        let validJob = lib.appendingPathComponent("LaunchAgents/com.example.App.worker.plist")
        let symlink = lib.appendingPathComponent("Logs/com.example.App")
        let protected = home.appendingPathComponent("Documents")
        func dir(_ url: URL) throws { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        func file(_ url: URL, _ text: String = "fixture") throws {
            try dir(url.deletingLastPathComponent()); try Data(text.utf8).write(to: url)
        }
        func plist(_ value: [String: Any], at url: URL) throws {
            try dir(url.deletingLastPathComponent())
            try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0).write(to: url)
        }
        try plist(["CFBundleIdentifier": "com.example.App", "CFBundleName": "Example"], at: app.appendingPathComponent("Contents/Info.plist"))
        try file(cache.appendingPathComponent("cache.dat"))
        try file(support.appendingPathComponent("settings.dat"))
        try file(prefs); try file(other.appendingPathComponent("sibling.dat"))
        try file(group.appendingPathComponent("shared.dat")); try file(userDocs.appendingPathComponent("mine.txt"))
        try file(protected.appendingPathComponent("secret.txt"))
        try dir(symlink.deletingLastPathComponent()); try fm.createSymbolicLink(at: symlink, withDestinationURL: protected)
        try plist(["Label": "com.example.App.fake", "Program": "/usr/bin/true"], at: fakeJob)
        try plist(["Label": "com.example.App.worker", "Program": app.appendingPathComponent("Contents/MacOS/worker").path], at: validJob)
        let scanner = MendUninstallScanner(home: home, applicationRoots: [apps], systemLibrary: system,
                                            protectedBundleID: "com.robu.Maac")
        let report = try scanner.scan(app)
        func path(_ url: URL) -> String { let p = url.path; return p.hasPrefix("/private/var/") ? String(p.dropFirst("/private".count)) : p }
        let paths = Set(report.candidates.map { path($0.url) })
        
        precondition(paths.contains(path(app)) && paths.contains(path(cache)) && paths.contains(path(prefs)) && paths.contains(path(support)) && paths.contains(path(validJob)))
        precondition(!paths.contains(path(other)) && !paths.contains(path(group)) && !paths.contains(path(symlink)) && !paths.contains(path(fakeJob)))
        precondition(!report.candidates.contains(where: { $0.category == .container }))
        precondition(report.warnings.contains(where: { $0.contains("possible personal") }))
        precondition(report.blockedReason == nil)
        precondition(report.candidates.first?.category == .application)
        precondition(report.candidates.first(where: { $0.category == .support })?.category.initiallySelected == false)
        let shared = try scanner.scan(app, sharedBundleID: true)
        precondition(shared.candidates.count == 1)
        let selected = Set([path(app), path(cache)])
        var moved: [URL] = []
        let result = try scanner.execute(report, selected: selected) { moved.append($0) }
        precondition(moved.map(path) == [path(app), path(cache)] && result.moved == moved && result.failures.isEmpty)
        precondition(fm.fileExists(atPath: path(app)) && fm.fileExists(atPath: path(protected)))
        do {
            _ = try scanner.execute(report, selected: [path(app), path(protected)]) { _ in fatalError("Unknown path must never be moved") }
            fatalError("Unreviewed path accepted")
        } catch MendUninstallFailure.changed {}
        do {
            _ = try scanner.execute(report, selected: [path(cache)]) { _ in fatalError("Missing selected app") }
            fatalError("Data-only selection accepted")
        } catch MendUninstallFailure.appNotSelected {}
        // Replacing a reviewed candidate must invalidate the review.
        try fm.moveItem(at: cache, to: cache.deletingLastPathComponent().appendingPathComponent("old"))
        try file(cache.appendingPathComponent("replacement"))
        do {
            _ = try scanner.execute(report, selected: selected) { _ in fatalError("Changed path must not be moved") }
            fatalError("Changed inode accepted")
        } catch MendUninstallFailure.changed {}
        // Bundle move failure must leave all related data untouched.
        let rescanned = try scanner.scan(app)
        moved = []
        let failed = try scanner.execute(rescanned, selected: selected) { url in
            moved.append(url); throw CocoaError(.fileWriteNoPermission)
        }
        precondition(moved.map(path) == [path(app)] && failed.moved.isEmpty && failed.failures.count == 1)
        // A selected Electron app can have a validated name-based root,
        // nested Chromium caches, and sandbox caches with personal Documents.
        let electron = apps.appendingPathComponent("ElectronExample.app")
        let eid = "com.example.Electron"
        try plist(["CFBundleIdentifier": eid, "CFBundleName": "ElectronExample", "CFBundleDisplayName": "Example Work"],
                  at: electron.appendingPathComponent("Contents/Info.plist"))
        let helper = electron.appendingPathComponent("Contents/Frameworks/Example Helper.app/Contents/Info.plist")
        try plist(["CFBundleIdentifier": eid + ".helper"], at: helper)
        let helperCache = lib.appendingPathComponent("Caches/\(eid).helper")
        let nameCache = lib.appendingPathComponent("Caches/Example Work")
        let dataRoot = lib.appendingPathComponent("Application Support/Example Work")
        let electronCache = dataRoot.appendingPathComponent("Cache")
        let chromiumCache = dataRoot.appendingPathComponent("Default/Code Cache")
        let profileCache = dataRoot.appendingPathComponent("Profile 2/GPUCache")
        let partitionCache = dataRoot.appendingPathComponent("Partitions/account/Network/Cache")
        let localState = dataRoot.appendingPathComponent("Local Storage/user-state")
        let offlineState = dataRoot.appendingPathComponent("Service Worker/CacheStorage/important")
        let sandboxCache = lib.appendingPathComponent("Containers/\(eid)/Data/Library/Caches")
        let sandboxDocs = lib.appendingPathComponent("Containers/\(eid)/Data/Documents/personal.txt")
        let similarCache = lib.appendingPathComponent("Caches/\(eid)Plus")
        let unverifiedHelperCache = lib.appendingPathComponent("Caches/\(eid).notEmbedded")
        for root in [helperCache, nameCache, electronCache, chromiumCache, profileCache, partitionCache, sandboxCache, similarCache, unverifiedHelperCache] {
            try file(root.appendingPathComponent("cache.dat"))
        }
        try file(localState); try file(offlineState); try file(sandboxDocs)
        try fm.createSymbolicLink(at: dataRoot.appendingPathComponent("ShaderCache"), withDestinationURL: protected)
        let eReport = try scanner.scan(electron)
        let eRows = Set(eReport.candidates.filter { $0.category == .cache }.map(\.id))
        let allCaches = [helperCache, nameCache, electronCache, chromiumCache, profileCache, partitionCache, sandboxCache]
        precondition(allCaches.allSatisfy { eRows.contains(path($0)) })
        precondition(!eRows.contains(path(similarCache)) && !eRows.contains(path(unverifiedHelperCache)))
        precondition(!eReport.candidates.contains { $0.id == path(localState) || $0.id == path(offlineState) || $0.category == .container })
        precondition(eReport.defaultSelection.contains(path(electronCache)) && !eReport.defaultSelection.contains(path(dataRoot)))
        let parentSelected = eReport.selecting(path(dataRoot), included: true, from: eReport.defaultSelection)
        precondition(parentSelected.contains(path(dataRoot)) && !parentSelected.contains(path(electronCache)) &&
                     !parentSelected.contains(path(chromiumCache)) && parentSelected.contains(path(sandboxCache)))
        let childSelected = eReport.selecting(path(electronCache), included: true, from: parentSelected)
        precondition(childSelected.contains(path(electronCache)) && !childSelected.contains(path(dataRoot)))
        // A global budget protects CPU on large Electron cache trees without
        // weakening review safeguards: partial cache sizes are clearly marked
        // and app-data parents without a complete personal-data audit are kept.
        var boundedScanner = scanner
        boundedScanner.totalSizeEntryLimit = 1
        let bounded = try boundedScanner.scan(electron)
        precondition(bounded.warnings.contains(where: { $0.contains("file-size budget") }))
        precondition(bounded.candidates.contains(where: { $0.category == .cache && !$0.sizeComplete }))
        precondition(!bounded.candidates.contains(where: { $0.id == path(dataRoot) || $0.category == .container }))
        do {
            // Callers cannot bypass mutual exclusion by supplying both parent
            // and child path. The move closure must never execute.
            _ = try scanner.execute(eReport, selected: [path(electron), path(dataRoot), path(electronCache)]) { _ in
                fatalError("Overlapping parent and child must not move")
            }
            fatalError("Overlapping selection accepted")
        } catch MendUninstallFailure.changed {}
        // A different installed app sharing an exact display name suppresses
        // name-matched caches without removing verified bundle-ID caches.
        let collision = apps.appendingPathComponent("Other.app")
        try plist(["CFBundleIdentifier": "com.other.App", "CFBundleDisplayName": "Example Work"],
                  at: collision.appendingPathComponent("Contents/Info.plist"))
        let conflictReport = try scanner.scan(electron)
        precondition(!conflictReport.candidates.contains { $0.id == path(nameCache) || $0.id == path(electronCache) })
        precondition(conflictReport.candidates.contains { $0.id == path(sandboxCache) })
        try fm.removeItem(at: collision)

        // No real Trash action: move the synthetic application and its
        // reviewed caches inside the test fixture and verify original paths.
        let verifiedReport = try scanner.scan(electron)
        let verifiedSelection = verifiedReport.defaultSelection
        let simulatedTrash = root.appendingPathComponent("SimulatedTrash")
        try dir(simulatedTrash)
        let verified = try scanner.execute(verifiedReport, selected: verifiedSelection, verifyOriginalGone: true) { url in
            try fm.moveItem(at: url, to: simulatedTrash.appendingPathComponent(UUID().uuidString))
        }
        precondition(verified.failures.isEmpty && verified.remainingAfterMove.isEmpty)
        precondition(verified.moved.count == verifiedSelection.count)
        precondition(allCaches.allSatisfy { !fm.fileExists(atPath: $0.path) })
        precondition(fm.fileExists(atPath: localState.path) && fm.fileExists(atPath: offlineState.path) &&
                     fm.fileExists(atPath: sandboxDocs.path) && fm.fileExists(atPath: protected.path))
        precondition(fm.fileExists(atPath: similarCache.path) && fm.fileExists(atPath: unverifiedHelperCache.path))
        try file(app.appendingPathComponent("Contents/Library/SystemExtensions/driver.systemextension"))
        let official = try scanner.scan(app)
        precondition(official.blockedReason != nil && official.candidates.count == 1)
        do {
            _ = try scanner.execute(official, selected: [path(app)]) { _ in fatalError("Official uninstaller required") }
            fatalError("Privileged system component accepted")
        } catch MendUninstallFailure.blocked {}
        print("Mend Uninstaller: selected-app discovery, exact names/IDs, Electron and sandbox caches, helper and sibling protection, overlapping rows, verified synthetic Trash PASS")
    }
}

