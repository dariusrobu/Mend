import Foundation

@main struct MendPickerScopesTests {
    static func main() {
        var scopes = MendPickerScopes()
        let a = UUID(), b = UUID(), c = UUID()
        precondition(!scopes.isActive)
        precondition(scopes.begin(a) && scopes.isActive)
        precondition(!scopes.begin(a) && scopes.contains(a))
        precondition(!scopes.begin(b) && scopes.contains(b))
        precondition(!scopes.end(a) && scopes.isActive)
        precondition(!scopes.end(a) && scopes.isActive)
        precondition(scopes.end(b) && !scopes.isActive)
        precondition(scopes.begin(c) && scopes.isActive)
        precondition(!scopes.end(b) && scopes.isActive)
        precondition(scopes.end(c) && !scopes.isActive)
        var policy = MendInputPausePolicy()
        precondition(!policy.shouldPause)
        policy.frontmostBundle = "com.apple.systempreferences"
        precondition(policy.shouldPause)
        policy.nativePickerActive = true
        policy.frontmostBundle = "com.apple.finder"
        precondition(policy.shouldPause, "switching away must not resume a native picker")
        policy.nativePickerActive = false
        precondition(!policy.shouldPause)
        policy.frontmostBundle = "com.apple.SecurityAgent"
        precondition(policy.shouldPause)
        policy.nativePickerActive = true
        policy.nativePickerActive = false
        precondition(policy.shouldPause, "closing a picker must not resume during a permission dialog")
        policy.frontmostBundle = "com.apple.Safari"
        precondition(!policy.shouldPause)
        print("Native picker scopes and permission-app input pause tests passed")
    }
}
