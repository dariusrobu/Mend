import AppKit

/// Tracks overlapping picker scopes. Only first open and final completion
/// change monitor state; duplicate callbacks never resume a later picker.
struct MendPickerScopes {
    private var sessions = Set<UUID>()
    var isActive: Bool { !sessions.isEmpty }
    mutating func begin(_ id: UUID) -> Bool {
        let wasActive = isActive
        sessions.insert(id)
        return !wasActive && isActive
    }
    func contains(_ id: UUID) -> Bool { sessions.contains(id) }
    mutating func end(_ id: UUID) -> Bool {
        guard sessions.remove(id) != nil else { return false }
        return !isActive
    }
}

/// Keep permission-management and native picker interactions independent.
struct MendInputPausePolicy {
    var nativePickerActive = false
    var frontmostBundle: String?
    var isSystemPermissionApp: Bool {
        guard let id = frontmostBundle?.lowercased() else { return false }
        return ["com.apple.systempreferences", "com.apple.securityagent",
                "com.apple.coreservicesuiagent"].contains(id)
    }
    var shouldPause: Bool { nativePickerActive || isSystemPermissionApp }
}

/// A native file picker temporarily suspends global Mend input/preview work.
/// No permission prompts, persisted settings, or other applications are altered.
@MainActor enum MendNativePicker {
    private static var scopes = MendPickerScopes()
    static var isActive: Bool { scopes.isActive }
    static var onPauseChanged: ((Bool) -> Void)?

    static func present(_ panel: NSOpenPanel, owner: NSWindow? = nil,
                        completion: @escaping (NSApplication.ModalResponse) -> Void) {
        let session = UUID()
        if scopes.begin(session) { onPauseChanged?(true) }
        let finish: (NSApplication.ModalResponse) -> Void = { result in
            guard scopes.contains(session) else { return }
            // Persist only explicit selections, then resume monitoring even for cancel.
            completion(result)
            if scopes.end(session) { onPauseChanged?(false) }
        }
        if let owner = owner ?? NSApp.keyWindow, owner !== panel, owner.isVisible, owner.attachedSheet == nil {
            panel.beginSheetModal(for: owner, completionHandler: finish)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: finish)
        }
    }
}
