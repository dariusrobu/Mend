import Foundation

@main
struct ShelfPersistenceTests {
    static func main() throws {
        let suite = "Mend.synthetic.shelf.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MendShelfTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("synthetic-original.txt")
        try Data("fixture".utf8).write(to: source)
        var manifest = ShelfManifest()
        var reference = ShelfReference.original(source)
        precondition(reference.resolve())
        precondition(manifest.append(reference))
        precondition(!manifest.append(ShelfReference.original(source)), "same URL not duplicated")
        manifest.save(to: defaults)
        var restored = ShelfManifest.load(from: defaults)
        precondition(restored.references == manifest.references && restored.references[0].id == reference.id)
        restored.remove([reference.id]); restored.save(to: defaults)
        precondition(ShelfManifest.load(from: defaults).references.isEmpty)
        precondition(FileManager.default.fileExists(atPath: source.path), "reference removal cannot delete original")
        let contents = try Data(contentsOf: source)
        precondition(contents == Data("fixture".utf8))
        let missing = ShelfReference(url: dir.appendingPathComponent("missing"))
        var missingRef = missing
        precondition(!missingRef.resolve())
        precondition(restored.append(missing))
        restored.save(to: defaults)
        precondition(ShelfManifest.load(from: defaults).references == [missing], "missing reference survives restart")
        var demand = ShelfVisibilityDemand()
        precondition(!demand.isVisible && demand.setVisible(false,consumer:"hairline") == .unchanged)
        precondition(demand.setVisible(true,consumer:"hairline") == .firstVisible)
        precondition(demand.setVisible(true,consumer:"edge") == .unchanged)
        precondition(demand.setVisible(false,consumer:"hairline") == .unchanged && demand.isVisible)
        precondition(demand.setVisible(false,consumer:"edge") == .lastHidden && !demand.isVisible)
        precondition(demand.setVisible(false,consumer:"edge") == .unchanged)
        precondition(demand.setVisible(true,consumer:"edge") == .firstVisible)
        print("Shelf reference persistence and original-preservation tests passed")
    }
}
