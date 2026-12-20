import AppKit
import SwiftUI

@MainActor
final class HairlineSettings: ObservableObject {
    @Published var displayID: UInt32? {
        didSet {
            if let displayID { UserDefaults.standard.set(Int(displayID), forKey: "hairline.displayID") }
            else { UserDefaults.standard.removeObject(forKey: "hairline.displayID") }
            onChange?()
        }
    }
    var onChange: (() -> Void)?

    init() {
        let value = UserDefaults.standard.integer(forKey: "hairline.displayID")
        displayID = value == 0 ? nil : UInt32(value)
    }

    func screen() -> NSScreen? {
        if let displayID, let selected = NSScreen.screens.first(where: { Self.id($0) == displayID }) { return selected }
        return NSScreen.main ?? NSScreen.screens.first
    }

    static func id(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

struct HairlineSettingsView: View {
    @ObservedObject var settings: HairlineSettings

    var body: some View {
        Form {
            Picker("Display", selection: Binding(
                get: { settings.displayID ?? 0 },
                set: { settings.displayID = $0 == 0 ? nil : $0 }
            )) {
                Text("Main display (fallback)").tag(UInt32(0))
                ForEach(NSScreen.screens, id: \.self) { screen in
                    if let id = HairlineSettings.id(screen) {
                        Text(screen.localizedName).tag(id)
                    }
                }
            }
            Text("Hairline shows one pill on the selected display. If that display disconnects, it uses the main display.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Calendar asks for access only when you open its tab. Now Playing reads system media metadata when its tab is open.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(22)
        .frame(width: 440, height: 190)
    }
}
