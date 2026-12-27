import Foundation
import SwiftUI

@MainActor
final class MendLateralPanelStore: ObservableObject {
    @Published private(set) var options: MendLateralPanelOptions
    @Published private(set) var recoveryRequired = false
    @Published var shortcutStatus = "Off"
    private let defaults: UserDefaults
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: MendLateralPanelOptions.key) {
            if var decoded = try? JSONDecoder().decode(MendLateralPanelOptions.self,from:data),decoded.version == 1 {
                decoded.normalize(); options = decoded
            } else {
                // Corrupt/future settings remain untouched. Don't present an
                // unexpectedly enabled panel from uncertain persisted data.
                options = MendLateralPanelOptions(); recoveryRequired = true
            }
        } else { options = MendLateralPanelOptions.migrated(defaults:defaults) }
    }
    func update(_ change: (inout MendLateralPanelOptions) -> Void) {
        guard !recoveryRequired else { return }
        var next = options; change(&next); next.normalize()
        guard next != options else { return }
        options = next
        if let data = try? JSONEncoder().encode(next) { defaults.set(data,forKey:MendLateralPanelOptions.key) }
        onChange?()
    }
    func binding<T>(_ key: WritableKeyPath<MendLateralPanelOptions,T>) -> Binding<T> {
        Binding(get:{self.options[keyPath:key]},set:{value in self.update{ $0[keyPath:key]=value }})
    }
}
