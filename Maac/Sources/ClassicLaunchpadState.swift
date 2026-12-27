import Foundation

/// Every identifier is stable across reopens; unavailable apps stay in the model so
/// reconnecting a volume or reinstalling an app restores its old position.
struct LaunchpadFolder: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var apps: [String]
}

enum LaunchpadMode: String, Codable, CaseIterable, Identifiable {
    case fullscreen = "Full screen", compact = "Compact"
    var id: Self { self }
}
enum LaunchpadBackground: String, Codable, CaseIterable, Identifiable {
    case wallpaper = "Blurred desktop wallpaper", material = "macOS blur", dark = "Solid charcoal", custom = "Custom wallpaper"
    var id: Self { self }
}
enum LaunchpadSort: String, Codable, CaseIterable, Identifiable {
    case manual = "Manual", ascending = "A–Z", descending = "Z–A"
    var id: Self { self }
}
enum LaunchpadCorner: String, Codable, CaseIterable, Identifiable {
    case off = "Off", topLeft = "Top left", topRight = "Top right", bottomLeft = "Bottom left", bottomRight = "Bottom right"
    var id: Self { self }
}
enum LaunchpadModifiers: String, Codable, CaseIterable, Identifiable {
    case commandShift = "⌘⇧", controlOption = "⌃⌥", commandOption = "⌘⌥", commandControl = "⌘⌃"
    var id: Self { self }
}

struct LaunchpadOptions: Codable, Equatable {
    var mode: LaunchpadMode = .fullscreen
    var background: LaunchpadBackground = .wallpaper
    var customWallpaperPath: String = ""
    var automaticGrid = true
    var columns = 6
    var rows = 4
    var iconPercent = 100.0
    var sorting: LaunchpadSort = .manual
    var showFavorites = false
    var showRecents = false
    var showNew: Bool? = false
    var keyboardEnabled = true
    var shortcutKey = "L"
    var shortcutModifiers: LaunchpadModifiers = .commandShift
    var corner: LaunchpadCorner = .off
}

struct LaunchpadLibrary: Codable, Equatable {
    var initialized = false
    var order: [String] = []
    var folders: [LaunchpadFolder] = []
    var hidden: [String] = []
    var favorites: [String] = []
    var recents: [String] = []
    var newlyDiscovered: [String]? = []

    mutating func reconcile(appIDs: [String], utilityIDs: [String]) {
        if !initialized {
            let utilities = Set(utilityIDs)
            order = appIDs.filter { !utilities.contains($0) }
            if !utilityIDs.isEmpty {
                let folder = LaunchpadFolder(id: "folder:utilities", name: "Utilities", apps: utilityIDs)
                folders = [folder]
                order.append(folder.id)
            }
            initialized = true
        } else {
            let known = Set(order + folders.flatMap(\.apps))
            let added = appIDs.filter { !known.contains($0) }
            order.append(contentsOf: added)
            newlyDiscovered = Array((added + (newlyDiscovered ?? []).filter { !added.contains($0) }).prefix(48))
        }
    }

    @discardableResult
    mutating func createFolder(_ name: String) -> String? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let folder = LaunchpadFolder(id: "folder:" + UUID().uuidString, name: String(title.prefix(60)), apps: [])
        folders.append(folder)
        order.append(folder.id)
        return folder.id
    }
    /// Atomically create a folder at the drop target’s old position. The target
    /// stays first in the new folder; dropping never depends on a modal dialog.
    @discardableResult
    mutating func group(_ source: String, onto target: String, name: String = "New Folder") -> String? {
        guard source != target, !source.hasPrefix("folder:"), !target.hasPrefix("folder:"),
              order.contains(source), order.contains(target), let id = createFolder(name) else { return nil }
        move(id, before: target, inFolder: nil)
        moveIntoFolder(target, folderID: id)
        moveIntoFolder(source, folderID: id)
        return id
    }

    mutating func renameFolder(_ id: String, name: String) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].name = String(title.prefix(60))
    }
    mutating func removeFolder(_ id: String) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        let contents = folders.remove(at: i).apps
        if let position = order.firstIndex(of: id) {
            order.remove(at: position)
            order.insert(contentsOf: contents, at: position)
        } else { order.append(contentsOf: contents) }
    }
    mutating func moveIntoFolder(_ id: String, folderID: String) {
        guard !id.hasPrefix("folder:"), contains(id), let index = folders.firstIndex(where: { $0.id == folderID }) else { return }
        if folders[index].apps.contains(id) { return }
        detach(id, preservingFolder: folderID)
        guard let destination = folders.firstIndex(where: { $0.id == folderID }) else { return }
        folders[destination].apps.append(id)
    }

    /// Put an app back beside its former folder. If it was the last actual
    /// member, detach deletes the now-empty folder and the app takes its slot.
    /// A folder with one member remains intact; hidden/unavailable members count.
    mutating func moveToRoot(_ id: String) {
        guard !id.hasPrefix("folder:"), !order.contains(id), let parent = folders.first(where: { $0.apps.contains(id) }) else { return }
        let oldIndex = order.firstIndex(of: parent.id) ?? order.count
        detach(id)
        let newIndex = order.firstIndex(of: parent.id).map { $0 + 1 } ?? min(oldIndex, order.count)
        order.insert(id, at: newIndex)
    }
    mutating func move(_ source: String, before target: String, inFolder folderID: String?) {
        guard source != target, contains(source) else { return }
        if let folderID {
            guard !source.hasPrefix("folder:"), let idx = folders.firstIndex(where: { $0.id == folderID }), folders[idx].apps.contains(target) else { return }
            detach(source, preservingFolder: folderID)
            guard let idx = folders.firstIndex(where: { $0.id == folderID }), let targetIndex = folders[idx].apps.firstIndex(of: target) else { return }
            folders[idx].apps.insert(source, at: targetIndex)
        } else {
            guard let targetIndex = order.firstIndex(of: target) else { return }
            detach(source)
            // Target can be the source's now-empty former folder; in that case
            // restore the app exactly where the former folder existed.
            order.insert(source, at: order.firstIndex(of: target) ?? min(targetIndex, order.count))
        }
    }
    mutating func moveAfter(_ source: String, target: String, inFolder folderID: String?) {
        guard source != target, contains(source) else { return }
        if let folderID {
            guard !source.hasPrefix("folder:"), let idx = folders.firstIndex(where: { $0.id == folderID }), folders[idx].apps.contains(target) else { return }
            detach(source, preservingFolder: folderID)
            guard let idx = folders.firstIndex(where: { $0.id == folderID }), let targetIndex = folders[idx].apps.firstIndex(of: target) else { return }
            folders[idx].apps.insert(source, at: targetIndex + 1)
        } else {
            guard let oldIndex = order.firstIndex(of: target) else { return }
            detach(source)
            order.insert(source, at: order.firstIndex(of: target).map { $0 + 1 } ?? min(oldIndex, order.count))
        }
    }
    /// If a user drags while alphabetical sorting is enabled, freeze the
    /// visible sequence as the new manual order without discarding unavailable
    /// or hidden IDs that still belong to that container.
    mutating func adoptVisibleOrder(_ visible: [String], inFolder folderID: String?) {
        let existing: [String]
        if let folderID {
            guard let folder = folders.first(where: { $0.id == folderID }) else { return }
            existing = folder.apps
        } else { existing = order }
        let allowed = Set(existing)
        var seen = Set<String>()
        let proposed = visible.filter { allowed.contains($0) && seen.insert($0).inserted }
        let matched = Set(proposed)
        var iterator = proposed.makeIterator()
        let reordered = existing.map { matched.contains($0) ? (iterator.next() ?? $0) : $0 }
        if let folderID, let i = folders.firstIndex(where: { $0.id == folderID }) { folders[i].apps = reordered }
        else if folderID == nil { order = reordered }
    }
    mutating func hide(_ id: String, hidden value: Bool) {
        guard !id.hasPrefix("folder:") else { return }
        hidden.removeAll { $0 == id }
        if value { hidden.append(id) }
    }
    mutating func toggleFavorite(_ id: String) {
        if favorites.contains(id) { favorites.removeAll { $0 == id } } else { favorites.append(id) }
    }
    mutating func recordLaunch(_ id: String) {
        recents.removeAll { $0 == id }
        recents.insert(id, at: 0)
        newlyDiscovered?.removeAll { $0 == id }
        recents = Array(recents.prefix(48))
    }
    private func contains(_ id: String) -> Bool {
        order.contains(id) || folders.contains { $0.apps.contains(id) }
    }
    private mutating func detach(_ id: String, preservingFolder: String? = nil) {
        order.removeAll { $0 == id }
        // Only prune folders made empty by this removal, not an intentionally
        // empty folder the user just created. Avoid deleting the destination
        // folder when reordering within it.
        let emptied = Set(folders.filter { $0.id != preservingFolder && $0.apps.contains(id) && $0.apps.allSatisfy { $0 == id } }.map(\.id))
        for i in folders.indices { folders[i].apps.removeAll { $0 == id } }
        folders.removeAll { emptied.contains($0.id) }
        order.removeAll { emptied.contains($0) }
    }
}

/// Shared by the actual drop delegate and the deterministic tests. Central icon
/// region groups apps; the outer strips remain available for spatial reordering.
enum LaunchpadDropZone: Equatable {
    case before, center, after
    static func resolve(x: CGFloat, width: CGFloat, canGroup: Bool) -> Self {
        guard width.isFinite && width > 0 && x.isFinite else { return .before }
        let position = x / width
        if canGroup && position >= 0.18 && position <= 0.82 { return .center }
        return position < 0.5 ? .before : .after
    }
}
