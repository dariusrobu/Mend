import Foundation
import CoreGraphics

@main
struct WindowSnapWorkspacesTests {
    static func main() {
        let left = WindowSnapWorkspaceDisplay(id: "left", visible: CGRect(x: -1600, y: 30, width: 1600, height: 900))
        let primary = WindowSnapWorkspaceDisplay(id: "primary", visible: CGRect(x: 0, y: 24, width: 1200, height: 760))
        let window = CGRect(x: -1580, y: 65, width: 780, height: 800)
        precondition(WindowSnapWorkspacePolicy.bestDisplay(for: window, in: [left, primary]) == left)
        let normalized = WindowSnapWorkspaceFrame(window, relativeTo: left.visible)!
        precondition(normalized.valid)
        precondition(WindowSnapWorkspacePolicy.close(normalized.resolve(in: left.visible)!, window))
        let item = WindowSnapWorkspaceWindow(bundleID: "com.example.editor", appName: "Editor", title: "Test", occurrence: 0, displayID: left.id, frame: normalized)
        precondition(WindowSnapWorkspacePolicy.destination(for: item, in: [primary]) == nil)
        let rotated = WindowSnapWorkspaceDisplay(id: left.id, visible: CGRect(x: 1200, y: -300, width: 720, height: 1300))
        let result = WindowSnapWorkspacePolicy.destination(for: item, in: [primary, rotated])!
        precondition(rotated.visible.contains(result), "relative layout should fit a reconnected/rotated display")
        let clamped = WindowSnapWorkspaceFrame(CGRect(x: -2200, y: 5, width: 2000, height: 1100), relativeTo: left.visible)!
        precondition(clamped.resolve(in: left.visible) == left.visible)
        precondition(WindowSnapWorkspaceFrame(.zero, relativeTo: left.visible) == nil)
        precondition(WindowSnapWorkspacePolicy.match(title: "Test", occurrence: 0, expectedCount: 2, candidates: ["Other", "Test"], used: []) == 1)
        precondition(WindowSnapWorkspacePolicy.match(title: "Test", occurrence: 0, expectedCount: 2, candidates: ["Test", "Test"], used: []) == nil)
        precondition(WindowSnapWorkspacePolicy.match(title: "Old", occurrence: 0, expectedCount: 1, candidates: ["New"], used: []) == 0)
        precondition(WindowSnapWorkspacePolicy.match(title: "", occurrence: 0, expectedCount: 2, candidates: ["", ""], used: []) == nil)
        precondition(WindowSnapWorkspacePolicy.match(title: "Test", occurrence: 0, expectedCount: 2, candidates: ["Other", "Test"], used: [1]) == nil)
        precondition(!WindowSnapWorkspacePolicy.close(window, window.offsetBy(dx: 20, dy: 0)))
        let isolated = "WindowSnapWorkspacesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: isolated)!
        defer { defaults.removePersistentDomain(forName: isolated) }
        let saved = WindowSnapSavedWorkspace(name: "Work", windows: [item])
        WindowSnapWorkspacePersistence.save([saved], defaults: defaults)
        precondition(WindowSnapWorkspacePersistence.load(defaults: defaults) == [saved])
        WindowSnapWorkspacePersistence.save([], defaults: defaults)
        precondition(WindowSnapWorkspacePersistence.load(defaults: defaults).isEmpty)
        precondition(WindowSnapWorkspacePolicy.topologyKey(["left","primary","left"]) == "left|primary")
        precondition(WindowSnapWorkspacePolicy.matchIdentity(document:"file:///a",identifier:nil,candidates:[("file:///b",nil),("file:///a",nil)],used:[])==1)
        precondition(WindowSnapWorkspacePolicy.matchIdentity(document:"file:///a",identifier:nil,candidates:[("file:///a",nil),("file:///a",nil)],used:[])==nil)
        let topology = WindowSnapSavedWorkspace(name:"Work",windows:[item],connectedDisplayIDs:["primary","left"])
        precondition(topology.topologyKey=="left|primary")
        precondition(saved.topologyKey=="left")
        print("Workspace geometry, missing-display policy, unambiguous matching, undo tolerance and isolated persistence passed")
    }
}
