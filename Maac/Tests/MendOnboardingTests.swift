import Foundation
@main struct MendOnboardingTests {
    static func main() {
        var state = MendOnboardingState()
        precondition(state.page == .welcome)
        state.back(); precondition(state.page == .welcome)
        state.next()
        precondition(state.page == .choose)
        let allTools = (1...16).map { "tool-\($0)" }
        state.next(selectedToolIDs: allTools)
        for (index, tool) in allTools.enumerated() {
            precondition(state.page == .personalize && state.currentToolID == tool)
            precondition(state.toolIndex == index)
            precondition(state.isLastTool == (index == allTools.count - 1))
            precondition(!state.isLast)
            state.next()
        }
        precondition(state.isLast)
        state.next(); precondition(state.isLast)
        state.back(); precondition(state.currentToolID == allTools.last)
        state.back(); precondition(state.currentToolID == allTools[14])
        for _ in 0...14 { state.back() }
        precondition(state.page == .choose)
        state.next(selectedToolIDs: ["dock", "hairline", "dock"])
        precondition(state.currentToolID == "dock")
        state.next(); precondition(state.currentToolID == "hairline")
        state.next(); precondition(state.isLast)
        state.back(); state.back(); state.back()
        precondition(state.page == .choose)
        state.next(selectedToolIDs: [])
        precondition(state.isLast && state.currentToolID == nil)
        state.back(); precondition(state.page == .choose)
        state.next(selectedToolIDs: ["hairline"])
        precondition(state.isLastTool)
        state.next(); precondition(state.isLast)
        precondition(MendOnboardingState.shouldPresent(completedVersion: 0))
        precondition(MendOnboardingState.shouldPresent(completedVersion: 1))
        precondition(!MendOnboardingState.shouldPresent(completedVersion: MendOnboardingState.version))
        precondition(!MendOnboardingState.shouldPresent(completedVersion: MendOnboardingState.version + 1))
        precondition(!MendOnboardingState.shouldPresent(completedVersion: 2))
        var draft = MendSetupDraft(selected: ["hairline","dock"], options: ["a": true, "b": false])
        precondition(draft.moduleChanges.isEmpty && draft.optionChanges.isEmpty)
        draft.toggle("dock"); draft.toggle("snap")
        draft.options["a"] = false
        precondition(draft.moduleChanges == ["dock": false, "snap": true])
        precondition(draft.optionChanges == ["a": false])
        draft.toggle("dock"); draft.toggle("snap"); draft.options["a"] = true
        precondition(draft.moduleChanges.isEmpty && draft.optionChanges.isEmpty)
        print("MendOnboardingTests passed")
    }
}
