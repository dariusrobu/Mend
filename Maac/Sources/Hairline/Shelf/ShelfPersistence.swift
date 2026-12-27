import Foundation

struct ShelfReference: Codable, Equatable, Identifiable {
    let id: UUID
    var url: URL
    var bookmark: Data?

    init(id: UUID = UUID(), url: URL, bookmark: Data? = nil) {
        self.id = id
        self.url = url.standardizedFileURL
        self.bookmark = bookmark
    }

    /// Keep a private local bookmark to the original, not a copied file.
    /// No filesystem change is performed by creating a reference.
    static func original(_ url: URL) -> Self {
        let standardized = url.standardizedFileURL
        let bookmark = try? standardized.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)
        return Self(url: standardized, bookmark: bookmark)
    }

    mutating func resolve() -> Bool {
        if FileManager.default.fileExists(atPath: url.path) { return true }
        guard let bookmark else { return false }
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                      relativeTo: nil, bookmarkDataIsStale: &stale),
              resolved.isFileURL,
              FileManager.default.fileExists(atPath: resolved.path) else { return false }
        url = resolved.standardizedFileURL
        if stale {
            self.bookmark = (try? url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil)) ?? bookmark
        }
        return true
    }
}

struct ShelfManifest: Codable, Equatable {
    static let key = "hairline.shelf.v1"
    private(set) var references: [ShelfReference] = []
    mutating func append(_ reference: ShelfReference) -> Bool {
        guard reference.url.isFileURL, !references.contains(where: { $0.id == reference.id || $0.url == reference.url }) else { return false }
        references.append(reference)
        return true
    }
    mutating func update(_ reference: ShelfReference) {
        guard let index = references.firstIndex(where: { $0.id == reference.id }) else { return }
        references[index] = reference
    }
    /// Removes references only; intentionally no file deletion/move API.
    mutating func remove(_ ids: Set<UUID>) { references.removeAll { ids.contains($0.id) } }
    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let manifest = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        var clean = Self()
        for reference in manifest.references { _ = clean.append(reference) }
        return clean
    }
    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}


/// Shared visibility demand from Hairline and Edge. Reopening the first surface
/// begins one resolution; closing the last cancels it. Other consumers are not
/// disrupted by a single surface changing visibility.
struct ShelfVisibilityDemand: Equatable {
    enum Transition: Equatable { case unchanged, firstVisible, lastHidden }
    private var consumers = Set<String>()
    var isVisible: Bool { !consumers.isEmpty }
    mutating func setVisible(_ value: Bool, consumer: String) -> Transition {
        let wasVisible = isVisible
        if value { consumers.insert(consumer) } else { consumers.remove(consumer) }
        if wasVisible != isVisible { return isVisible ? .firstVisible : .lastHidden }
        return .unchanged
    }
}
