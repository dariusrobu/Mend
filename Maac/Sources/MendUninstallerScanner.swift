import Foundation

/// Deliberately narrower than feherk/AppCleaner. Related paths use exact
/// identifiers, verified embedded helper identifiers, unique exact app names,
/// and explicitly recognized app-specific cache subtrees. Never vendor-prefix
/// or substring matches, shared Group Containers, or personal folders.
/// Reference: https://github.com/feherk/AppCleaner/blob/main/AppCleaner/Services/ComponentFinder.swift (MIT).
/// Independent implementation: no broad orphan or disk cleanup.
struct MendUninstallIdentity: Equatable, Sendable {
    let device: UInt64
    let inode: UInt64
    init?(_ url: URL, fileManager: FileManager = .default) {
        guard let a = try? fileManager.attributesOfItem(atPath: url.path),
              a[.type] as? FileAttributeType != .typeSymbolicLink,
              let d = a[.systemNumber] as? NSNumber,
              let i = a[.systemFileNumber] as? NSNumber else { return nil }
        device = d.uint64Value; inode = i.uint64Value
    }
}
enum MendUninstallCategory: String, Sendable, Codable {
    case application = "Application"
    case cache = "Cache"
    case preferences = "Preferences"
    case state = "Saved state"
    case support = "Application data"
    case container = "Private container"
    case logs = "Logs"
    case launchAgent = "User launch agent"
    var initiallySelected: Bool {
        switch self {
        case .application, .cache, .state, .logs: return true
        default: return false
        }
    }
    var mayContainUserData: Bool {
        switch self {
        case .support, .container, .preferences: return true
        default: return false
        }
    }
}
struct MendUninstallCandidate: Identifiable, Equatable, Sendable {
    let url: URL
    let category: MendUninstallCategory
    let identity: MendUninstallIdentity
    let estimatedBytes: Int64
    let sizeComplete: Bool
    let evidence: String
    var id: String { url.path }
}
struct MendUninstallPlan: Sendable {
    let app: URL
    let appName: String
    let bundleID: String
    let candidates: [MendUninstallCandidate]
    let blockedReason: String?
    let warnings: [String]

    static func overlaps(_ first: String, _ second: String) -> Bool {
        first == second || first.hasPrefix(second + "/") || second.hasPrefix(first + "/")
    }
    func selecting(_ candidateID: String, included: Bool, from old: Set<String>) -> Set<String> {
        guard candidates.contains(where: { $0.id == candidateID }) else { return old }
        if !included { return candidateID == app.path ? old : old.subtracting([candidateID]) }
        var result = Set(old.filter { !Self.overlaps($0, candidateID) })
        result.insert(candidateID)
        return result
    }
    var defaultSelection: Set<String> {
        candidates.filter { $0.category.initiallySelected }.reduce(into: Set<String>()) {
            $0 = selecting($1.id, included: true, from: $0)
        }
    }
}
enum MendUninstallFailure: LocalizedError {
    case invalidApplication, protectedApplication, changed, blocked(String), appNotSelected, cancelled
    var errorDescription: String? {
        switch self {
        case .invalidApplication: return "Choose an installed third-party .app in Applications."
        case .protectedApplication: return "System apps, this running application, aliases and symlinks are protected."
        case .changed: return "An app or reviewed file changed after scanning. Review again before moving anything."
        case .blocked(let reason): return reason
        case .appNotSelected: return "The selected application must be included."
        case .cancelled: return "The scan was cancelled."
        }
    }
}
struct MendUninstallResult: Sendable {
    var moved: [URL] = []
    var failures: [String] = []
    var remainingAfterMove: [URL] = []
}
/// Selected-app-only scan. FileManager is dependency-injectable so tests use a
/// synthetic home and a fake Trash action, never a real application or user data.
struct MendUninstallScanner: Sendable {
    var home: URL = FileManager.default.homeDirectoryForCurrentUser
    var applicationRoots: [URL] = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                                  FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)]
    var systemLibrary: URL = URL(fileURLWithPath: "/Library", isDirectory: true)
    var protectedBundleID: String? = Bundle.main.bundleIdentifier
    var sizeEntryLimit = 100_000
    /// One review's total recursive size/audit budget. Cache estimates become
    /// partial when exhausted; app data requiring a complete audit is kept.
    var totalSizeEntryLimit = 240_000

    private var library: URL { home.appendingPathComponent("Library", isDirectory: true) }
    private func stablePath(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        // Darwin's standard /var and /private/var spelling may differ
        // between a constructed and enumerated URL. Do not equate any other
        // symlink aliases.
        return path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count)) : path
    }
    private func beneath(_ url: URL, _ root: URL) -> Bool {
        let base = stablePath(root)
        return stablePath(url).hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }
    private func unlinked(_ url: URL) -> Bool {
        stablePath(url) == stablePath(url.resolvingSymlinksInPath())
    }
    private func validIdentifier(_ id: String) -> Bool {
        guard id.count <= 255, id.split(separator: ".", omittingEmptySubsequences: false).count >= 2 else { return false }
        return !id.split(separator: ".", omittingEmptySubsequences: false).contains(where: { $0.isEmpty }) &&
            id.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_").contains($0) }
    }
    private func info(_ app: URL) -> [String: Any]? {
        let url = app.appendingPathComponent("Contents/Info.plist")
        guard unlinked(url), let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= 4_000_000,
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), data.count <= 4_000_000,
              let value = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        return value as? [String: Any]
    }
    private func verifyApp(_ input: URL) throws -> (URL, String, [String: Any]) {
        let app = URL(fileURLWithPath: stablePath(input))
        guard app.isFileURL, app.pathExtension.lowercased() == "app",
              applicationRoots.contains(where: { beneath(app, $0.standardizedFileURL) }),
              let attrs = try? FileManager.default.attributesOfItem(atPath: app.path),
              attrs[.type] as? FileAttributeType == .typeDirectory,
              let value = info(app), let id = value["CFBundleIdentifier"] as? String,
              validIdentifier(id) else { throw MendUninstallFailure.invalidApplication }
        let lower = id.lowercased()
        guard unlinked(app), !lower.hasPrefix("com.apple."), lower != protectedBundleID?.lowercased() else {
            throw MendUninstallFailure.protectedApplication
        }
        // A nested helper inside another .app is not an independently installed app.
        guard !app.deletingLastPathComponent().pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) else {
            throw MendUninstallFailure.protectedApplication
        }
        return (app, id, value)
    }
    private func jobInfo(_ url: URL) -> [String: Any]? {
        guard unlinked(url), let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= 1_000_000,
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), data.count <= 1_000_000,
              let p = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        return p as? [String: Any]
    }
    private func ownsJob(_ url: URL, app: URL, bundleID: String) -> Bool {
        guard let job = jobInfo(url), let label = job["Label"] as? String,
              label == bundleID || label.hasPrefix(bundleID + ".") else { return false }
        let program = (job["Program"] as? String) ?? (job["ProgramArguments"] as? [String])?.first
        guard let program, program.hasPrefix("/") else { return false }
        let target = URL(fileURLWithPath: program).standardizedFileURL
        return beneath(target.resolvingSymlinksInPath(), app)
    }
    private func jobURLs(_ root: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { $0.pathExtension == "plist" && unlinked($0) }
    }
    /// Stop rather than guess for system extensions, privileged helpers or jobs.
    private func officialReason(app: URL, bundleID: String, info: [String: Any]) -> String? {
        let fm = FileManager.default
        if let helpers = info["SMPrivilegedExecutables"] as? [String: Any], !helpers.isEmpty {
            return "This app declares privileged helpers. Use its vendor's official uninstaller."
        }
        let paths = ["Contents/Library/SystemExtensions", "Contents/Library/DriverExtensions",
                     "Contents/Library/LaunchServices", "Contents/Library/LaunchDaemons", "Contents/Library/PrivilegedHelperTools"]
        for path in paths {
            let root = app.appendingPathComponent(path)
            if let contents = try? fm.contentsOfDirectory(atPath: root.path), !contents.isEmpty {
                return "This app includes system or privileged components. Use its vendor's official uninstaller."
            }
        }
        for directory in ["LaunchAgents", "LaunchDaemons"] {
            let root = systemLibrary.appendingPathComponent(directory)
            if jobURLs(root).contains(where: {
                let name = $0.deletingPathExtension().lastPathComponent
                return name == bundleID || (name.hasPrefix(bundleID + ".") && ownsJob($0, app: app, bundleID: bundleID))
            }) {
                return "A system-wide launch job is associated with this app. Use its vendor's official uninstaller."
            }
        }
        let helper = systemLibrary.appendingPathComponent("PrivilegedHelperTools")
        if let children = try? fm.contentsOfDirectory(atPath: helper.path),
           children.contains(where: { $0 == bundleID || $0.hasPrefix(bundleID + ".") }) {
            return "A privileged helper is installed. Use its vendor's official uninstaller."
        }
        // A same-folder vendor uninstall application is handled by the
        // vendor. We never launch code with elevated privileges.
        let stem = app.deletingPathExtension().lastPathComponent
        let parent = app.deletingLastPathComponent()
        for candidate in ["Uninstall " + stem + ".app", stem + " Uninstaller.app"] {
            if fm.fileExists(atPath: parent.appendingPathComponent(candidate).path) {
                return "A possible vendor uninstaller is installed beside this app. Use its official instructions."
            }
        }
        // Do not execute arbitrary vendor code; advise the explicit vendor UI.
        for directory in ["Contents/Resources", "Contents/Helpers", "Contents/Library"] {
            if let children = try? fm.contentsOfDirectory(atPath: app.appendingPathComponent(directory).path),
               children.contains(where: { ($0.lowercased().hasPrefix("uninstall") || $0.lowercased().hasSuffix("uninstaller.app")) && !$0.hasSuffix(".strings") }) {
                return "A possible vendor uninstaller is bundled. Review the vendor's instructions before removing this app."
            }
        }
        return nil
    }
    /// Logical-byte estimate, bounded and cancellable. Never traverse symlinks.
    /// Data folders with recognizable personal directories are kept out.
    private func footprint(_ url: URL, checkPersonal: Bool, budget: inout Int) -> (Int64, Bool, Bool) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let root = try? url.resourceValues(forKeys: keys), root.isSymbolicLink != true else { return (0, false, false) }
        guard root.isDirectory == true else { return (Int64(root.fileSize ?? 0), true, false) }
        var complete = true, count = 0, bytes: Int64 = 0
        let reserved = Set(["documents", "desktop", "downloads", "pictures", "movies", "music"])
        guard let iterator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in complete = false; return true }) else {
            return (0, false, false)
        }
        for case let child as URL in iterator {
            count += 1
            if Task.isCancelled || count > max(1, sizeEntryLimit) || budget <= 0 { complete = false; break }
            budget -= 1
            guard let values = try? child.resourceValues(forKeys: keys) else { complete = false; continue }
            if values.isSymbolicLink == true { iterator.skipDescendants(); continue }
            if values.isDirectory == true {
                if checkPersonal && reserved.contains(child.lastPathComponent.lowercased()) {
                    // One shallow item proves the folder is non-empty; never
                    // allocate a potentially huge directory listing.
                    var unreadable = false
                    guard let items = FileManager.default.enumerator(at: child, includingPropertiesForKeys: nil,
                        options: [.skipsSubdirectoryDescendants], errorHandler: { _, _ in unreadable = true; return false })
                    else { return (bytes, false, true) }
                    if items.nextObject() != nil || unreadable { return (bytes, false, true) }
                }
                continue
            }
            if let size = values.fileSize, size > 0 { bytes = min(Int64.max - Int64(size), bytes) + Int64(size) }
        }
        return (bytes, complete, false)
    }
    private func appNames(_ app: URL, metadata: [String: Any]) -> Set<String> {
        let names = [app.deletingPathExtension().lastPathComponent,
                     metadata["CFBundleName"] as? String ?? "",
                     metadata["CFBundleDisplayName"] as? String ?? ""]
        let generic = Set(["app", "application", "electron", "helper", "launcher", "browser", "chrome helper",
                           "cache", "caches", "logs", "preferences", "documents", "desktop", "downloads", "music",
                           "pictures", "movies", "containers", "group containers", "library", "application support",
                           "com", "org", "net", "default", "profiles"])
        return Set(names.filter {
            $0.count >= 3 && $0.count <= 120 && !$0.hasPrefix(".") &&
                !$0.contains("/") && !$0.contains(":") && !generic.contains($0.lowercased())
        })
    }

    /// One bounded, on-demand metadata pass to establish exact-name ownership.
    /// No other app's contents, caches, personal data or executable are read.
    /// If inventory cannot be established, suppress name-based candidates.
    private func installedMetadata(excluding selected: URL) -> (Set<String>, Set<String>, Bool) {
        let fm = FileManager.default
        var names = Set<String>(), ids = Set<String>(), count = 0, complete = true
        for root in applicationRoots where fm.fileExists(atPath: root.path) {
            guard unlinked(root), let iterator = fm.enumerator(at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles],
                errorHandler: { _, _ in complete = false; return false }) else { complete = false; continue }
            for case let url as URL in iterator {
                count += 1
                if count > 12_000 || Task.isCancelled { return (names, ids, false) }
                guard let resources = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                    complete = false; continue
                }
                if resources.isSymbolicLink == true {
                    if url.pathExtension.lowercased() == "app" {
                        names.insert(url.deletingPathExtension().lastPathComponent.lowercased())
                    }
                    iterator.skipDescendants(); continue
                }
                if url.pathExtension.lowercased() == "app" {
                    iterator.skipDescendants()
                    if stablePath(url) == stablePath(selected) { continue }
                    // Metadata is enough to reject an exact app-name collision.
                    names.insert(url.deletingPathExtension().lastPathComponent.lowercased())
                    guard let metadata = info(url) else { complete = false; continue }
                    names.formUnion(appNames(url, metadata: metadata).map { $0.lowercased() })
                    if let id = metadata["CFBundleIdentifier"] as? String { ids.insert(id) }
                } else if resources.isDirectory == true && iterator.level >= 4 {
                    iterator.skipDescendants()
                }
            }
        }
        return (names, ids, complete)
    }

    /// Recognize helper bundle IDs only from actual nested bundle metadata and
    /// only in the selected application's own identifier namespace.
    private func embeddedIdentifiers(app: URL, bundleID: String, siblingIDs: Set<String>) -> Set<String> {
        var result = Set<String>(), count = 0
        for folder in ["Contents/Frameworks", "Contents/PlugIns", "Contents/XPCServices", "Contents/Helpers", "Contents/Library/LoginItems"] {
            let base = app.appendingPathComponent(folder)
            guard unlinked(base), let iterator = FileManager.default.enumerator(at: base,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in iterator {
                count += 1
                if count > 8_000 || Task.isCancelled { return result }
                guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { continue }
                if values.isSymbolicLink == true { iterator.skipDescendants(); continue }
                if ["app", "xpc", "appex"].contains(url.pathExtension.lowercased()) {
                    iterator.skipDescendants()
                    if let child = info(url)?["CFBundleIdentifier"] as? String,
                       validIdentifier(child), child.hasPrefix(bundleID + "."), !siblingIDs.contains(child) {
                        result.insert(child)
                    }
                } else if values.isDirectory == true && iterator.level >= 7 { iterator.skipDescendants() }
            }
        }
        return result
    }

    /// Chromium/Electron store cache leaves inside app data. Do not remove
    /// Local Storage, IndexedDB, Service Worker/offline data, Cookies, profiles,
    /// or an entire vendor directory merely because one cache is there.
    private func cacheLeaves(_ ownedRoot: URL) -> [URL] {
        let fm = FileManager.default
        guard unlinked(ownedRoot), fm.fileExists(atPath: ownedRoot.path) else { return [] }
        let leaves = ["Cache", "Caches", "Code Cache", "GPUCache", "ShaderCache",
                      "GrShaderCache", "DawnGraphiteCache", "DawnWebGPUCache", "Network/Cache"]
        var roots = [ownedRoot]
        if let children = fm.enumerator(at: ownedRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) {
            var count = 0
            for case let child as URL in children {
                count += 1
                guard count <= 100, !Task.isCancelled else { break }
                let name = child.lastPathComponent
                let profileNumber = name.hasPrefix("Profile ") && !name.dropFirst(8).isEmpty &&
                    name.dropFirst(8).allSatisfy(\.isNumber)
                if name == "Default" || profileNumber || name == "Guest Profile" || name == "System Profile" {
                    if unlinked(child), (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        roots.append(child)
                    }
                }
            }
        }
        // Electron persistent partitions are private to the verified app root.
        let partitions = ownedRoot.appendingPathComponent("Partitions")
        if unlinked(partitions),
           let children = fm.enumerator(at: partitions, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) {
            var count = 0
            for case let child as URL in children {
                count += 1
                guard count <= 40, !Task.isCancelled else { break }
                if unlinked(child), (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { roots.append(child) }
            }
        }
        return roots.flatMap { root in leaves.map { root.appendingPathComponent($0) } }
            .filter { $0.path != ownedRoot.path && unlinked($0) && fm.fileExists(atPath: $0.path) }
    }
    func scan(_ input: URL, sharedBundleID: Bool = false, estimateSizes: Bool = true,
              selectedOnly: Set<String>? = nil) throws -> MendUninstallPlan {
        let (app, bundleID, plist) = try verifyApp(input)
        let name = (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? app.deletingPathExtension().lastPathComponent
        var rows: [MendUninstallCandidate] = []
        var warnings: [String] = []
        let fm = FileManager.default
        var offeredPaths = Set<String>()
        var searchedCacheRoots = Set<String>()
        var budget = max(0, totalSizeEntryLimit)
        func offer(_ url: URL, _ category: MendUninstallCategory, evidence: String = "Exact bundle identifier") {
            let canonical = stablePath(url)
            guard !Task.isCancelled, !offeredPaths.contains(canonical),
                  selectedOnly?.contains(canonical) ?? true,
                  fm.fileExists(atPath: url.path), unlinked(url),
                  let identity = MendUninstallIdentity(url) else { return }
            // Never descend outside the chosen user's private Library.
            guard category == .application || beneath(url, library) else { return }
            let checkPersonal = category == .container || category == .support
            let (bytes, complete, containsPersonal) = (estimateSizes || checkPersonal) ? footprint(url, checkPersonal: checkPersonal, budget: &budget) : (0, false, false)
            if checkPersonal && (containsPersonal || !complete) {
                warnings.append("Kept possible personal or unreviewable data: " + url.path)
                return
            }
            let reviewedURL = URL(fileURLWithPath: stablePath(url))
            offeredPaths.insert(canonical)
            rows.append(MendUninstallCandidate(url: reviewedURL, category: category, identity: identity,
                                               estimatedBytes: bytes, sizeComplete: complete, evidence: evidence))
        }
        func offerCacheLeaves(_ root: URL, evidence: String) {
            guard !Task.isCancelled, searchedCacheRoots.insert(stablePath(root)).inserted else { return }
            for leaf in cacheLeaves(root) { offer(leaf, .cache, evidence: evidence) }
        }
        offer(app, .application, evidence: "Selected installed application")
        guard rows.first?.category == .application else { throw MendUninstallFailure.invalidApplication }
        let official = officialReason(app: app, bundleID: bundleID, info: plist)
        if sharedBundleID {
            warnings.append("Another copy has this bundle identifier; shared app data will not be offered.")
        } else if official == nil {
            let inventory = installedMetadata(excluding: app)
            let duplicateInRoots = inventory.1.contains(bundleID)
            if duplicateInRoots {
                warnings.append("Another installed copy uses this bundle identifier; shared app data is kept.")
                return MendUninstallPlan(app: app, appName: name, bundleID: bundleID, candidates: rows,
                                         blockedReason: official, warnings: warnings)
            }
            let candidates = appNames(app, metadata: plist)
            let verifiedNames = inventory.2 ? candidates.filter { !inventory.0.contains($0.lowercased()) } : []
            if !inventory.2 {
                warnings.append("App-name ownership could not be verified; name-only cache paths are kept.")
            }
            for candidate in candidates.subtracting(verifiedNames) {
                warnings.append("Kept possible shared app-name data: " + candidate)
            }
            let exact: [(String, String, MendUninstallCategory)] = [
                ("Caches", bundleID, .cache), ("Preferences", bundleID + ".plist", .preferences),
                ("Preferences/ByHost", bundleID + ".plist", .preferences),
                ("Saved Application State", bundleID + ".savedState", .state),
                ("Application Support", bundleID, .support), ("Containers", bundleID, .container),
                ("Logs", bundleID, .logs), ("HTTPStorages", bundleID, .support),
                ("HTTPStorages", bundleID + ".binarycookies", .preferences), ("WebKit", bundleID, .support),
                ("Cookies", bundleID + ".binarycookies", .preferences)
            ]
            // Cache children are listed even when a sandbox container contains
            // Documents and therefore cannot be removed as an entirety.
            let verifiedHelpers = inventory.2 ? embeddedIdentifiers(app: app, bundleID: bundleID, siblingIDs: inventory.1) : []
            let ids = Set([bundleID]).union(verifiedHelpers)
            for id in ids.sorted() {
                let evidence = id == bundleID ? "Exact bundle identifier" : "Verified embedded helper identifier"
                offer(library.appendingPathComponent("Caches").appendingPathComponent(id), .cache, evidence: evidence)
                offer(library.appendingPathComponent("Containers").appendingPathComponent(id).appendingPathComponent("Data/Library/Caches"),
                      .cache, evidence: evidence + " · sandbox cache")
                let support = library.appendingPathComponent("Application Support").appendingPathComponent(id)
                offerCacheLeaves(support, evidence: evidence + " · app data cache")
            }
            // Exact unique app names account for most Electron cache layouts.
            // App data parents stay unchecked; their cache children are selected.
            for appName in verifiedNames.sorted() where appName != bundleID {
                offer(library.appendingPathComponent("Caches").appendingPathComponent(appName),
                      .cache, evidence: "Validated unique app name · cache")
                let support = library.appendingPathComponent("Application Support").appendingPathComponent(appName)
                offerCacheLeaves(support, evidence: "Validated unique app name · cache subtree")
                offer(support, .support, evidence: "Validated unique app name · app data")
                offer(library.appendingPathComponent("Logs").appendingPathComponent(appName),
                      .logs, evidence: "Validated unique app name")
            }
            // Curated vendor subpaths tied to exact browser bundle IDs; never
            // sweep the parent vendor folder, other browser editions or profiles.
            let browserPaths: [String: String] = [
                "com.google.Chrome": "Google/Chrome",
                "com.google.Chrome.canary": "Google/Chrome Canary",
                "com.microsoft.edgemac": "Microsoft Edge",
                "com.brave.Browser": "BraveSoftware/Brave-Browser",
                "org.mozilla.firefox": "Firefox"
            ]
            if let browser = browserPaths[bundleID] {
                offer(library.appendingPathComponent("Caches").appendingPathComponent(browser), .cache,
                      evidence: "Known exact application cache location")
                let support = library.appendingPathComponent("Application Support").appendingPathComponent(browser)
                offerCacheLeaves(support, evidence: "Known exact browser cache subtree")
            }
            for (folder, filename, category) in exact {
                offer(library.appendingPathComponent(folder).appendingPathComponent(filename), category)
            }
            // Preferences/ByHost filenames have a host UUID, not a vendor prefix.
            let byHost = library.appendingPathComponent("Preferences/ByHost")
            for url in jobURLs(byHost) {
                let name = url.deletingPathExtension().lastPathComponent
                let prefix = bundleID + "."
                guard name.hasPrefix(prefix), UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { continue }
                if !rows.contains(where: { $0.url == url }) { offer(url, .preferences) }
            }
            for url in jobURLs(library.appendingPathComponent("LaunchAgents"))
            where (url.deletingPathExtension().lastPathComponent == bundleID ||
                   url.deletingPathExtension().lastPathComponent.hasPrefix(bundleID + ".")) && ownsJob(url, app: app, bundleID: bundleID) {
                offer(url, .launchAgent)
            }
        }
        if Task.isCancelled { throw MendUninstallFailure.cancelled }
        if budget <= 0 { warnings.append("Bounded review reached its file-size budget; estimates may be partial and any unreviewable app data was kept.") }
        return MendUninstallPlan(app: app, appName: name, bundleID: bundleID, candidates: rows,
                                 blockedReason: official, warnings: warnings)
    }
    /// Revalidate the selected app and each reviewed path before any destructive
    /// operation. An injected mover is used in tests; the UI supplies trashItem.
    func execute(_ plan: MendUninstallPlan, selected: Set<String>, sharedBundleID: Bool = false,
                 verifyOriginalGone: Bool = false,
                 moveToTrash: (URL) throws -> Void) throws -> MendUninstallResult {
        guard plan.blockedReason == nil else { throw MendUninstallFailure.blocked(plan.blockedReason!) }
        guard selected.contains(plan.app.path) else { throw MendUninstallFailure.appNotSelected }
        let refreshed = try scan(plan.app, sharedBundleID: sharedBundleID, estimateSizes: false, selectedOnly: selected)
        guard refreshed.bundleID == plan.bundleID, refreshed.blockedReason == nil else { throw MendUninstallFailure.changed }
        let reviewed = plan.candidates.filter { selected.contains($0.id) }
        let currentByID = Dictionary(refreshed.candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A selected ancestor is always discoverable by walking its finite
        // path components; no pairwise comparisons over every reviewed file.
        let hasOverlap = reviewed.contains { candidate in
            var ancestor = candidate.url.deletingLastPathComponent()
            while ancestor.path != "/" && !ancestor.path.isEmpty {
                if selected.contains(stablePath(ancestor)) { return true }
                let parent = ancestor.deletingLastPathComponent()
                if parent.path == ancestor.path { break }
                ancestor = parent
            }
            return false
        }
        guard reviewed.count == selected.count, !hasOverlap,
              reviewed.allSatisfy({ candidate in
                  guard let match = currentByID[candidate.id] else { return false }
                  return match.category == candidate.category && match.identity == candidate.identity
              }) else { throw MendUninstallFailure.changed }
        var result = MendUninstallResult()
        for candidate in reviewed {
            guard unlinked(candidate.url), MendUninstallIdentity(candidate.url) == candidate.identity else {
                result.failures.append(candidate.url.path + ": changed after review"); break
            }
            do {
                try moveToTrash(candidate.url)
                result.moved.append(candidate.url)
                if verifyOriginalGone {
                    do {
                        _ = try FileManager.default.attributesOfItem(atPath: candidate.url.path)
                        result.remainingAfterMove.append(candidate.url)
                    } catch let error as CocoaError {
                        if error.code != .fileNoSuchFile && error.code != .fileReadNoSuchFile {
                            result.remainingAfterMove.append(candidate.url)
                        }
                    } catch { result.remainingAfterMove.append(candidate.url) }
                }
            } catch {
                result.failures.append(candidate.url.path + ": " + error.localizedDescription)
                if candidate.category == .application { break } // never remove data after bundle move failure
            }
        }
        return result
    }
}

