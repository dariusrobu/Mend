import Foundation

/// Local, staged preferences; untouched values are never written back.
struct MendSetupDraft: Equatable {
    private let initialSelection: Set<String>
    private let initialOptions: [String: Bool]
    var selected: Set<String>
    var options: [String: Bool]
    init(selected: Set<String> = [], options: [String: Bool] = [:]) {
        initialSelection = selected; initialOptions = options
        self.selected = selected; self.options = options
    }
    mutating func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
    var moduleChanges: [String: Bool] {
        Dictionary(uniqueKeysWithValues: initialSelection.symmetricDifference(selected).map { ($0, selected.contains($0)) })
    }
    var optionChanges: [String: Bool] { options.filter { initialOptions[$0.key] != $0.value } }
}

struct MendOnboardingState: Equatable {
    static let versionKey = "mend.onboarding.completedVersion"
    static let version = 3
    enum Page: Int, CaseIterable { case welcome, choose, personalize, permissions }
    private(set) var page: Page = .welcome
    private(set) var toolIDs: [String] = []
    private(set) var toolIndex = 0
    var isLast: Bool { page == .permissions }
    var currentToolID: String? {
        guard page == .personalize, toolIDs.indices.contains(toolIndex) else { return nil }
        return toolIDs[toolIndex]
    }
    var isLastTool: Bool { currentToolID != nil && toolIndex == toolIDs.count - 1 }
    mutating func next(selectedToolIDs: [String] = []) {
        switch page {
        case .welcome: page = .choose
        case .choose:
            var seen = Set<String>()
            toolIDs = selectedToolIDs.filter { seen.insert($0).inserted }
            toolIndex = 0
            page = toolIDs.isEmpty ? .permissions : .personalize
        case .personalize:
            if toolIndex + 1 < toolIDs.count { toolIndex += 1 }
            else { page = .permissions }
        case .permissions: break
        }
    }
    mutating func back() {
        switch page {
        case .welcome: break
        case .choose: page = .welcome
        case .personalize:
            if toolIndex > 0 { toolIndex -= 1 }
            else { page = .choose }
        case .permissions:
            toolIndex = max(0, toolIDs.count - 1)
            page = toolIDs.isEmpty ? .choose : .personalize
        }
    }
    // Existing users who completed the interactive tour don't get forced
    // through setup again. Version 3 is always replayable from Settings.
    static func shouldPresent(completedVersion: Int) -> Bool { completedVersion < 2 }
}
