import AppKit
import SwiftUI

enum MendFeature: String, CaseIterable, Identifiable {
    case hairline, radiaal, dock, extendedDock, mouse, snapping, launchpad, menuBar, desktop, awake, focus, monitor, edge, audioMixer, brightness, uninstaller
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hairline: "Hairline"
        case .radiaal: "Radiaal"
        case .dock: "Dock & Extended Dock"
        case .extendedDock: "Extended Dock"
        case .mouse: "BackForth"
        case .snapping: "Snap"
        case .launchpad: "LaunchGrid"
        case .menuBar: "Menuu"
        case .desktop: "Widgets"
        case .awake: "Awake"
        case .focus: "OneFocus"
        case .monitor: "Pulse"
        case .edge: "Edge"
        case .audioMixer: "Audio Mixer"
        case .brightness: "Display Brightness"
        case .uninstaller: "Uninstaller"
        }
    }
    var icon: String {
        switch self {
        case .hairline: "rectangle.topthird.inset.filled"
        case .radiaal: "circle.dotted.circle.fill"
        case .dock: "macwindow.on.rectangle"
        case .extendedDock: "dock.rectangle"
        case .mouse: "computermouse"
        case .snapping: "rectangle.split.2x1"
        case .launchpad: "square.grid.3x3"
        case .menuBar: "menubar.rectangle"
        case .desktop: "display"
        case .awake: "cup.and.saucer"
        case .focus: "scope"
        case .monitor: "waveform.path.ecg"
        case .edge: "sidebar.right"
        case .audioMixer: "slider.horizontal.3"
        case .brightness: "sun.max"
        case .uninstaller: "trash"
        }
    }
    var detail: String {
        switch self {
        case .hairline: "Your glanceable space above the desktop."
        case .radiaal: "Launch apps with a single directional gesture."
        case .dock: "Manage open windows and your own Dock shortcuts together."
        case .extendedDock: "A second Dock for your own shortcuts."
        case .mouse: "Side buttons, gestures and horizontal scrolling."
        case .snapping: "Drag into a layout without automatic tiling."
        case .launchpad: "A familiar app library, made yours."
        case .menuBar: "Keep only the icons you need in sight."
        case .desktop: "Place useful widgets on your desktop."
        case .awake: "Stay awake for a chosen duration."
        case .focus: "One priority in your menu bar."
        case .monitor: "Accurate, glanceable system metrics."
        case .edge: "A quick-access shelf and controls at your screen edge."
        case .audioMixer: "Control each app and your output independently."
        case .brightness: "Adjust each display independently."
        case .uninstaller: "Review related app files before moving them to Trash."
        }
    }
}

@MainActor
final class MendSettingsHubModel: ObservableObject {
    struct Snapshot: Equatable {
        var reversed = false
        var mouseReady = false
        var snapping = true
        var previews = true
        var menuHidden = false
        var menuCanHide = false
        var awake = false
        var awakeStatus = "Off"
        var priority = ""
    }
    @Published private(set) var snapshot = Snapshot()
    @Published var selectedFeature: MendFeature = .hairline
    @Published var moduleStates: [MendFeature: Bool] = [:]
    var setModuleEnabled: (MendFeature, Bool) -> Void = { _, _ in }
    var showOnboarding: () -> Void = {}
    func enabled(_ feature: MendFeature) -> Bool { moduleStates[feature] ?? false }
    @Published var dockIconVisible = true
    @Published var dockIconError: String?
    @Published var dockIconNotice: String?
    var setDockIconVisible: (Bool) -> Void = { _ in }
    var awakeController: KeepAwakeController?
    var focusController: OneThingFeature?
    var monitorController: SystemMonitor?
    var open: (MendFeature) -> Void = { _ in }
    var reverse: () -> Void = {}
    var toggleSnapping: () -> Void = {}
    var togglePreviews: () -> Void = {}
    var toggleMenu: () -> Void = {}
    var awakeFor: (Int?) -> Void = { _ in }
    var stopAwake: () -> Void = {}
    var clearPriority: () -> Void = {}
    func update(_ next: Snapshot) { if next != snapshot { snapshot = next } }
}

struct MendSettingsHubView: View {
    @ObservedObject var model: MendSettingsHubModel
    private var selected: MendFeature { model.selectedFeature }
    @State private var snapExample: SnapZone = .leftHalf
    private let all = MendFeature.allCases.filter { $0 != .extendedDock }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Mend").font(.system(size: 28, weight: .semibold)).padding(.bottom, 2)
                    Text("Make your Mac yours.").font(.caption).foregroundStyle(.secondary).padding(.bottom, 14)
                    ForEach(all) { feature in
                        Button {
                            model.selectedFeature = feature
                        } label: {
                            Label(feature.title, systemImage: feature.icon)
                                .font(.system(size: 13, weight: selected == feature ? .semibold : .regular))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(selected == feature ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Divider().padding(.vertical, 8)
                    Text("General").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Button(action: model.showOnboarding) { Label("Get Started", systemImage: "questionmark.circle") }.buttonStyle(.plain).padding(.vertical, 4)
                    Toggle("Show Mend in Dock", isOn: Binding(get: { model.dockIconVisible }, set: model.setDockIconVisible))
                        .toggleStyle(.switch).font(.system(size: 12))
                    Text("Always available from the menu bar.").font(.caption2).foregroundStyle(.secondary)
                    if let message = model.dockIconError { Text(message).font(.caption2).foregroundStyle(.red) }
                    if let notice = model.dockIconNotice { Text(notice).font(.caption2).foregroundStyle(.secondary) }
                }.padding(16)
            }.frame(width: 212).background(.regularMaterial)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(selected.title, systemImage: selected.icon).font(.system(size: 28, weight: .semibold))
                    Text(selected.detail).foregroundStyle(.secondary)
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Enable \(selected.title)").font(.headline)
                            Text(model.enabled(selected) ? "Available from shortcuts and quick actions." : "Disabled. No background work for this feature.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(get: { model.enabled(selected) }, set: { model.setModuleEnabled(selected, $0) }))
                            .toggleStyle(.switch).labelsHidden().accessibilityLabel("Enable \(selected.title)")
                    }.padding(14).background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                    if selected == .audioMixer {
                        MendAudioMixerSettings()
                    } else if selected == .brightness {
                        MendDisplayBrightnessSettings()
                    } else if selected == .focus, let controller = model.focusController {
                        OneFocusSettings(controller: controller).disabled(!model.enabled(.focus))
                    } else if selected == .monitor, let controller = model.monitorController {
                        SystemMonitorSettings(monitor: controller).disabled(!model.enabled(.monitor))
                    } else {
                        preview.frame(height: 236)
                        controls
                    }
                    Spacer(minLength: 0)
                }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(minWidth: 720, minHeight: 575).background(Color(nsColor: .windowBackgroundColor))
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20).fill(Color(nsColor: .controlBackgroundColor))
            RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.09))
            switch selected {
            case .hairline:
                VStack(spacing: 9) {
                    Capsule().fill(.primary.opacity(0.65)).frame(width: 76, height: 5)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack { Text("9:41").font(.title2.bold()); Spacer(); Label("25:00", systemImage: "timer") }
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 5) { Label("Agenda", systemImage: "calendar").font(.caption.bold()); Text("Today").font(.caption); Text("•  Your next event").font(.caption2) }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "music.note").font(.title2).frame(width: 46, height: 46).background(.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                            Image(systemName: "play.fill")
                        }
                    }.padding(18).frame(width: 300).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            case .radiaal:
                ZStack {
                    Circle().strokeBorder(.primary.opacity(0.14), lineWidth: 28).frame(width: 146)
                    ForEach(0..<6) { i in
                        let angle = Double(i) * .pi / 3 - .pi / 2
                        Image(systemName: ["safari", "folder", "music.note", "terminal", "calendar", "gearshape"][i])
                            .font(.system(size: 20)).frame(width: 40, height: 40)
                            .background(.regularMaterial, in: Circle())
                            .offset(x: cos(angle) * 67, y: sin(angle) * 67)
                    }
                    Image(systemName: "cursorarrow").font(.title2)
                }
            case .dock, .extendedDock:
                VStack(spacing: 8) {
                    if selected == .dock {
                        HStack(spacing: 8) { ForEach(0..<3) { i in
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 5).fill(.secondary.opacity(0.19)).overlay(Image(systemName: "macwindow").font(.title))
                                Text("Window \(i + 1)").font(.caption2)
                            }.padding(8).frame(width: 104, height: 83).background(.regularMaterial,in: RoundedRectangle(cornerRadius: 10))
                        }}
                    }
                    HStack(spacing: 8) {
                        dockStrip(["folder.fill", "safari", "music.note", "terminal"])
                        if selected == .dock || selected == .extendedDock { dockStrip(["calendar", "hammer.fill"]).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2)) }
                    }
                }
            case .mouse:
                HStack(spacing: 22) {
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 44).fill(.regularMaterial).frame(width: 104, height: 156)
                        RoundedRectangle(cornerRadius: 44).strokeBorder(.primary.opacity(0.21)).frame(width: 104, height: 156)
                        Capsule().fill(.secondary).frame(width: 8, height: 32).padding(.top, 14)
                        VStack(spacing: 7) { Capsule().fill(Color.accentColor).frame(width: 12, height: 25); Capsule().fill(Color.accentColor.opacity(0.5)).frame(width: 12, height: 25) }.offset(x: -48, y: 48)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        Label(model.snapshot.reversed ? "Back · Spaces" : "Back · horizontal scroll", systemImage: "button.horizontal")
                        Label(model.snapshot.reversed ? "Forward · horizontal scroll" : "Forward · Spaces", systemImage: "button.horizontal.fill")
                        Button("Swap buttons", action: model.reverse).buttonStyle(.bordered)
                    }.font(.caption)
                }
            case .snapping:
                VStack(spacing: 10) {
                    GeometryReader { geo in
                        let frame = CGRect(origin: .zero, size: geo.size)
                        let zone = snapExample.frame(in: frame)
                        RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.08))
                        RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.3)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor))
                            .frame(width: zone.width - 6, height: zone.height - 6).position(x: zone.midX, y: frame.height - zone.midY)
                    }.frame(width: 265, height: 143)
                    HStack { ForEach([SnapZone.leftHalf, .rightHalf, .leftThird, .centerThird, .rightThird, .topLeft, .topRight], id: \.rawValue) { zone in
                        Button { snapExample = zone } label: {
                            GeometryReader { geo in
                                let frame = CGRect(origin: .zero, size: geo.size)
                                let r = zone.frame(in: frame)
                                RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary)
                                Rectangle().fill(snapExample == zone ? Color.accentColor : .secondary.opacity(0.6))
                                    .frame(width: r.width, height: r.height).position(x: r.midX, y: frame.height - r.midY)
                            }.frame(width: 26, height: 17)
                        }.buttonStyle(.borderless).help(zone.rawValue)
                    }}
                }
            case .launchpad:
                VStack(spacing: 12) {
                    Capsule().fill(.primary.opacity(0.15)).frame(width: 120, height: 12)
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 12), count: 6), spacing: 12) {
                        ForEach(0..<18) { i in
                            Image(systemName: ["safari", "folder", "music.note", "photo", "calendar", "gearshape"][i % 6]).font(.title3).frame(width: 36, height: 36).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }
            case .menuBar:
                HStack(spacing: 13) {
                    Image(systemName: "apple.logo")
                    Spacer()
                    ForEach(["wifi", "battery.75percent", "bluetooth", "speaker.wave.2"], id: \.self) { Image(systemName: $0) }
                    Image(systemName: model.snapshot.menuHidden ? "eye.slash.fill" : "eye.fill").foregroundStyle(Color.accentColor)
                    Text("9:41")
                }.font(.caption).padding(14).background(.regularMaterial,in: RoundedRectangle(cornerRadius: 10)).padding(18)
            case .desktop:
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.12)).frame(width: 320, height: 180)
                    VStack { HStack { Label("12°", systemImage: "cloud.sun"); Spacer(); Text("9:41").font(.title.bold()); Spacer(); Image(systemName: "calendar").font(.title) }; Spacer(); HStack { Label("Now Playing", systemImage: "play.circle"); Spacer(); Label("Battery", systemImage: "battery.75percent") } }.font(.caption).padding(26).frame(width: 320, height: 180)
                }
            case .awake:
                VStack(spacing: 12) { Image(systemName: model.snapshot.awake ? "sun.max.fill" : "moon.zzz").font(.system(size: 60, weight: .light)).foregroundStyle(Color.accentColor); Text(model.snapshot.awakeStatus).font(.headline) }
            case .monitor:
                VStack(spacing: 8) { Image(systemName: "waveform.path.ecg").font(.system(size: 42)); Text("System Monitor").font(.headline) }
            case .edge:
                VStack(spacing: 8) { Image(systemName: "sidebar.right").font(.system(size: 54, weight: .light)); Text("Shelf · Quick Launch · Controls").font(.caption) }
            case .audioMixer:
                VStack(spacing: 8) { Image(systemName: "slider.horizontal.3").font(.system(size: 54, weight: .light)); Text("Independent app volume").font(.caption) }
            case .brightness:
                VStack(spacing: 8) { Image(systemName: "sun.max").font(.system(size: 54, weight: .light)); Text("Per-display brightness").font(.caption) }
            case .uninstaller:
                VStack(spacing: 8) { Image(systemName: "trash").font(.system(size: 54, weight: .light)); Text("Review before moving files to Trash").font(.caption) }
            case .focus:
                VStack(spacing: 14) {
                    HStack { Image(systemName: "scope"); Text(model.snapshot.priority.isEmpty ? "Your one priority" : model.snapshot.priority).lineLimit(1) }.font(.headline).padding(13).background(.regularMaterial, in: Capsule())
                    Text("One thing at a time.").foregroundStyle(.secondary)
                }.padding()
            }
        }
        .accessibilityLabel("\(selected.title) visual preview")
    }

    private func dockStrip(_ icons: [String]) -> some View {
        HStack(spacing: 8) { ForEach(icons, id: \.self) { i in
            Image(systemName: i).font(.title2).frame(width: 33, height: 33).background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        }}.padding(9).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var controls: some View {
        switch selected {
        case .mouse:
            HStack { Label(model.snapshot.mouseReady ? "Mouse access enabled" : "Mouse access required", systemImage: model.snapshot.mouseReady ? "checkmark.circle.fill" : "exclamationmark.circle"); Spacer(); Button("Customize BackForth") { model.open(.mouse) }.buttonStyle(.borderedProminent) }
                .foregroundStyle(.secondary)
            Text("Customize side buttons, horizontal scrolling and gesture sensitivity in the visual editor.").font(.caption).foregroundStyle(.secondary)
        case .snapping:
            Button("Customize Window Snapping") { model.open(.snapping) }.buttonStyle(.borderedProminent)
            Text("Choose a layout above to see where a window goes. Drag a real window to an edge or corner to snap it.").font(.caption).foregroundStyle(.secondary)
        case .awake:
            if let controller = model.awakeController { KeepAwakeSettings(controller:controller).disabled(!model.enabled(.awake)) }
        case .focus:
            HStack { Button("Edit priority") { model.open(.focus) }.buttonStyle(.borderedProminent); Button("Clear", action: model.clearPriority).disabled(model.snapshot.priority.isEmpty) }
        case .menuBar:
            HStack { Button("Choose icons") { model.open(.menuBar) }.buttonStyle(.borderedProminent); Button(model.snapshot.menuHidden ? "Reveal" : "Hide selected", action: model.toggleMenu).disabled(!model.snapshot.menuCanHide) }
        case .uninstaller:
            Button("Review an application…") { model.open(.uninstaller) }.buttonStyle(.borderedProminent).disabled(!model.enabled(.uninstaller))
            Text("No files are moved without review and confirmation.").font(.caption).foregroundStyle(.secondary)
        case .dock:
            Toggle("Extended Dock", isOn: Binding(get: { model.enabled(.extendedDock) }, set: { model.setModuleEnabled(.extendedDock, $0) }))
            Button("Customize Dock") { model.open(.dock) }.buttonStyle(.borderedProminent)
        default:
            Button("Customize \(selected.title)") { model.open(selected) }.buttonStyle(.borderedProminent)
            Text("Change the appearance and behavior in its live editor.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
