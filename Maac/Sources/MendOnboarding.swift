import AppKit
import ApplicationServices
import SwiftUI

/// A quick setting is a real preference, but is only written on Finish.
@MainActor
struct MendSetupToggle: Identifiable {
    let id: String
    let feature: MendFeature?
    let title: String
    let read: () -> Bool
    let apply: (Bool) -> Void
}

/// Local staging, no background work. Sample demonstrations never manipulate
/// real apps, windows, files, audio or permissions.
@MainActor
struct MendOnboardingView: View {
    @State private var state = MendOnboardingState()
    @State private var draft = MendSetupDraft()
    @State private var initialized = false
    @State private var welcomeMenuOpen = false
    @State private var accessibilityGranted = AXIsProcessTrusted()
    @State private var captureGranted = CGPreflightScreenCaptureAccess()
    @ObservedObject var model: MendSettingsHubModel
    let quickOptions: [MendSetupToggle]
    let openAccessibility: () -> Void
    let requestThumbnails: () -> Void
    let finish: (Bool) -> Void
    let configure: (MendFeature) -> Void

    private let groups: [(String, [MendFeature])] = [
        ("Move faster", [.radiaal, .launchpad, .snapping, .dock, .extendedDock, .mouse]),
        ("Make it yours", [.hairline, .desktop, .edge, .menuBar, .focus]),
        ("Everyday controls", [.awake, .monitor, .audioMixer, .brightness, .uninstaller])
    ]
    private var selected: [MendFeature] { groups.flatMap { $0.1 }.filter { draft.selected.contains($0.rawValue) } }
    private var chosen: MendFeature? { selected.first { $0.rawValue == state.currentToolID } }
    private var title: String {
        switch state.page {
        case .welcome: "Make your Mac yours."
        case .choose: "Choose your tools."
        case .personalize: "Make them feel right."
        case .permissions: "You're ready."
        }
    }
    private var subtitle: String {
        switch state.page {
        case .welcome: "A few thoughtful tools. One beautifully simple Mac."
        case .choose: "Pick only what you need. Everything else can stay off."
        case .personalize: "Tool \(state.toolIndex + 1) of \(state.toolIDs.count). Try it, adjust what you need, then continue."
        case .permissions: "Review your choices. Allow access only where you need it."
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.title3.weight(.semibold))
                Text("Mend").font(.headline)
                Spacer()
                Text("\(state.page.rawValue + 1) of \(MendOnboardingState.Page.allCases.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    ForEach(MendOnboardingState.Page.allCases, id: \.rawValue) { page in
                        Capsule().fill(page.rawValue <= state.page.rawValue ? Color.accentColor : Color.secondary.opacity(0.18)).frame(width: 19, height: 4)
                    }
                }
            }.padding(.horizontal, 28).padding(.top, 20)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 34, weight: .semibold)).tracking(-1.3)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch state.page {
                    case .welcome: welcome
                    case .choose: chooser
                    case .personalize: personalization
                    case .permissions: permissions
                    }
                }.padding(.horizontal, 28).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading)
            }.id("\(state.page.rawValue)-\(state.currentToolID ?? "page")")
            Divider()
            HStack(spacing: 12) {
                Button("Skip setup") { finish(false) }.buttonStyle(.plain).foregroundStyle(.secondary)
                Spacer()
                if state.page != .welcome { Button("Back") { state.back() }.controlSize(.large) }
                if state.isLast {
                    Button("Finish setup") { apply(); finish(false) }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                } else {
                    Button(state.page == .welcome ? "Get started" : state.page == .personalize ? (state.isLastTool ? "Review & permissions" : "Next tool") : "Continue") {
                        state.next(selectedToolIDs: selected.map(\.rawValue))
                    }.buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
                }
            }.padding(20)
        }.frame(minWidth: 700, minHeight: 590).background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            guard !initialized else { return }
            initialized = true
            draft = .init(selected: Set(MendFeature.allCases.filter { model.enabled($0) }.map(\.rawValue)),
                          options: Dictionary(uniqueKeysWithValues: quickOptions.map { ($0.id, $0.read()) }))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshPermissions() }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 22).fill(LinearGradient(colors: [Color.accentColor.opacity(0.19), Color.secondary.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
                VStack(spacing: 14) {
                    HStack {
                        Text("9:41").font(.caption.monospacedDigit())
                        Spacer()
                        Capsule().fill(Color.primary.opacity(0.75)).frame(width: 77,height: 7)
                        Spacer()
                        Button { welcomeMenuOpen.toggle() } label: { Image(systemName: "m.square.fill").font(.title2) }.buttonStyle(.plain).help("Try opening Mend")
                    }
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 13).fill(.regularMaterial)
                            .overlay { VStack(alignment: .leading, spacing: 10) {
                                HStack { Circle().fill(.red.opacity(0.65)); Circle().fill(.yellow.opacity(0.65)); Circle().fill(.green.opacity(0.65)); Spacer() }.frame(height: 8)
                                Text("Your workspace").font(.headline)
                                HStack { RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.22)); RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.14)) }
                            }.padding(17) }
                        VStack(spacing: 9) {
                            Label("Today", systemImage: "calendar").font(.headline)
                            Text("10:42").font(.system(size: 26,weight: .light,design: .rounded)).monospacedDigit()
                            Label("25:00", systemImage: "timer").font(.caption)
                        }.padding(13).frame(width: 120).background(.regularMaterial,in: RoundedRectangle(cornerRadius: 13))
                    }.frame(height: 132)
                    HStack(spacing: 10) {
                        ForEach(["safari","envelope.fill","calendar","music.note","folder.fill"], id: \.self) { icon in
                            Image(systemName: icon).font(.title2).frame(width: 38,height: 38).background(.regularMaterial,in: RoundedRectangle(cornerRadius: 10))
                        }
                    }.padding(7).background(.thinMaterial,in: RoundedRectangle(cornerRadius: 16))
                }.padding(20)
                if welcomeMenuOpen {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Settings", systemImage: "gearshape")
                        Label("Get Started", systemImage: "sparkles")
                        Divider()
                        Label("Quick actions", systemImage: "bolt")
                    }.font(.caption).padding(12).background(.regularMaterial,in: RoundedRectangle(cornerRadius: 10)).frame(width: 155)
                        .padding(.top, 54).padding(.trailing, 22)
                        .allowsHitTesting(false)
                }
            }.frame(height: 270)
            HStack(alignment: .top, spacing: 18) {
                welcomeBenefit("slider.horizontal.3", "Your choice", "Turn on just the tools you use.")
                welcomeBenefit("hand.tap", "Learn by doing", "Try safe, interactive examples.")
                welcomeBenefit("leaf", "Light on resources", "Disabled tools stay out of the way.")
            }
            Text("Click the M icon in the example. You can reopen this guide from Mend's menu at any time.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func welcomeBenefit(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading,spacing: 5) {
            Image(systemName: icon).font(.title2).foregroundStyle(Color.accentColor)
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var chooser: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(draft.selected.count) of \(MendFeature.allCases.count) selected").font(.headline.monospacedDigit())
                Spacer()
                Button("Essentials") { draft.selected = Set([MendFeature.hairline, .radiaal, .launchpad, .snapping, .dock].map(\.rawValue)) }
                Button("Current") { draft.selected = Set(MendFeature.allCases.filter { model.enabled($0) }.map(\.rawValue)) }
                Button("All") { draft.selected = Set(MendFeature.allCases.map(\.rawValue)) }
                Button("None") { draft.selected = [] }
            }.controlSize(.small)
            ForEach(groups.indices, id: \.self) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(groups[group].0).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible(),spacing: 8),GridItem(.flexible(),spacing: 8)],spacing: 7) {
                        ForEach(groups[group].1) { feature in
                            let enabled = draft.selected.contains(feature.rawValue)
                            Button {
                                draft.toggle(feature.rawValue)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: feature.icon).foregroundStyle(Color.accentColor).frame(width: 25)
                                    Text(feature == .dock ? "Dock Windows" : feature.title).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(enabled ? Color.accentColor : Color.secondary.opacity(0.55)).font(.title3)
                                }.padding(.horizontal, 10).frame(height: 40)
                                    .background(enabled ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.055),in: RoundedRectangle(cornerRadius: 9))
                                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(enabled ? Color.accentColor.opacity(0.35) : Color.clear) }
                            }.buttonStyle(.plain).accessibilityAddTraits(enabled ? .isSelected : []).help(feature.detail)
                        }
                    }
                }
            }
        }
    }
    @ViewBuilder private var personalization: some View {
        if let feature = chosen {
            HStack(alignment: .top, spacing: 14) {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(Array(selected.enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 8) {
                                    Image(systemName: item.icon).frame(width: 20).foregroundStyle(Color.accentColor)
                                    Text(item == .dock ? "Dock Windows" : item.title).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if index < state.toolIndex {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.secondary)
                                    } else if feature == item {
                                        Image(systemName: "chevron.right").foregroundStyle(Color.accentColor)
                                    }
                                }.font(.subheadline).padding(9)
                                    .background(feature == item ? Color.accentColor.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                    .accessibilityAddTraits(feature == item ? .isSelected : [])
                                    .id(item.rawValue)
                            }
                        }.padding(5)
                    }
                    .onAppear { reader.scrollTo(feature.rawValue, anchor: .center) }
                    .onChange(of: feature) { _, value in reader.scrollTo(value.rawValue, anchor: .center) }
                }.frame(width: 175).frame(maxHeight: 365).background(Color.secondary.opacity(0.055),in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(feature == .dock ? "Dock Windows" : feature.title).font(.title2.weight(.semibold))
                        Spacer()
                        Text("\(state.toolIndex + 1) / \(state.toolIDs.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Text(instruction(for: feature)).font(.subheadline).foregroundStyle(.secondary)
                    MendTutorialPreview(feature: feature).id(feature)
                    let options = quickOptions.filter { $0.feature == feature }
                    if !options.isEmpty {
                        Text("QUICK SETTINGS").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],spacing: 8) {
                            ForEach(options) { option in quickToggle(option) }
                        }
                    }
                    HStack {
                        Label("Practice preview",systemImage: "hand.tap").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("More settings…") { configure(feature) }.controlSize(.small)
                    }
                    Text("Quick settings are saved when you finish. More settings opens the real editor, where changes apply immediately.").font(.caption2).foregroundStyle(.secondary)
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.secondary.opacity(0.055),in: RoundedRectangle(cornerRadius: 14))
            }
        } else {
            ContentUnavailableView("No tools selected",systemImage: "checkmark.circle",description: Text("You can enable tools any time in Settings."))
        }
    }
    private func instruction(for feature: MendFeature) -> String {
        switch feature {
        case .radiaal: "Hold your configured trigger, move toward a direction, then release. Hold longer to reveal the optional outer ring."
        case .launchpad: "Open LaunchGrid from M or your shortcut. Start typing to find an app; drag one app onto another to create a folder."
        case .snapping: "Drag a window to an edge or use your configured key. Pick a layout and save a workspace to reuse later."
        case .dock: "Hover over an app in the Dock to see its windows. Select a window to bring it forward; media controls appear for supported players."
        case .extendedDock: "Pin apps, files and folders that aren't in your Apple Dock. Choose the side and fit in Settings."
        case .mouse: "Make the side buttons useful: horizontal scroll, Spaces, or custom gestures. Assign actions in BackForth settings."
        case .hairline: "Reveal the top edge by hovering or clicking. Choose what appears in your agenda, media player, timer and shelf."
        case .desktop: "Choose desktop widgets, then drag and resize them in the visual editor. Each display can have its own layout."
        case .edge: "Keep shortcuts at the edge of your display. Reveal the panel when needed or set it to stay visible."
        case .menuBar: "Group menu-bar icons you rarely use. Reveal hidden icons when you need them."
        case .focus: "Keep one daily priority visible from Mend's menu bar. Edit or clear it whenever you want."
        case .awake: "Choose a duration and keep the Mac awake. The display is optional; closing the lid still allows normal sleep."
        case .monitor: "Choose a compact text or graph glance. Open Pulse for detailed system resources."
        case .audioMixer: "Adjust supported app audio sessions independently, or change the output volume. Add a dedicated menu-bar control."
        case .brightness: "Adjust compatible displays separately; optional software dimming is available for unsupported hardware."
        case .uninstaller: "Choose an app, review its related files, and move only the selected items to Trash."
        }
    }
    private func quickToggle(_ option: MendSetupToggle) -> some View {
        Toggle(option.title, isOn: Binding(get: { draft.options[option.id] ?? false },
                                            set: { draft.options[option.id] = $0 }))
            .toggleStyle(.switch).controlSize(.small).font(.caption)
    }
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "checkmark.seal.fill").font(.system(size: 40)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading,spacing: 4) {
                    Text("\(selected.count) tools selected").font(.title2.weight(.semibold))
                    Text(selected.isEmpty ? "All modules will be off. Enable them any time in Settings." : selected.map { $0 == .dock ? "Dock Windows" : $0.title }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(15).background(.thinMaterial,in: RoundedRectangle(cornerRadius: 14))
            if selected.contains(where: { [.mouse,.snapping,.radiaal,.dock,.menuBar,.extendedDock].contains($0) }) {
                permissionRow("Accessibility / Device Control", "Needed for supported window actions, mouse gestures and global shortcuts.", "hand.raised", accessibilityGranted, "Open System Settings", openAccessibility)
            }
            if selected.contains(.dock) {
                permissionRow("Screen Recording", "Optional: enables real window thumbnails. Titles and app icons work without it.", "rectangle.inset.filled.and.person.filled", captureGranted, "Enable thumbnails", requestThumbnails)
            }
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield").font(.title2).frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Other permissions are requested when needed").font(.headline)
                    Text("Calendar, Reminders, Location and Audio can be granted later in the relevant feature.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(12).background(Color.secondary.opacity(0.055),in: RoundedRectangle(cornerRadius: 12))
            ForEach(quickOptions.filter { $0.feature == nil }) { option in quickToggle(option) }
            Text("Finish applies your staged choices. Skip or close to discard them; permissions and edits made in full Settings are separate.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func permissionRow(_ name: String, _ detail: String, _ symbol: String, _ granted: Bool, _ actionTitle: String, _ action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if granted { Label("Granted", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
            else { Button(actionTitle) { action() }.controlSize(.small) }
        }.padding(12).background(Color.secondary.opacity(0.055),in: RoundedRectangle(cornerRadius: 12))
    }
    private func apply() {
        // Use the live value when untouched, so changes made in full Settings
        // during the tour are not overwritten. Disable first, configure next,
        // enable last to avoid work for modules the user doesn't want.
        let changes = draft.moduleChanges
        for feature in MendFeature.allCases where changes[feature.rawValue] == false {
            model.setModuleEnabled(feature, false)
        }
        for option in quickOptions {
            if let value = draft.optionChanges[option.id],
               option.feature.map({ draft.selected.contains($0.rawValue) }) ?? true {
                option.apply(value)
            }
        }
        for feature in MendFeature.allCases where changes[feature.rawValue] == true {
            model.setModuleEnabled(feature, true)
        }
    }
    private func refreshPermissions() { accessibilityGranted = AXIsProcessTrusted(); captureGranted = CGPreflightScreenCaptureAccess() }
}

// All practice controls are local, synthetic SwiftUI state. No global
// shortcuts, actual window operations, media taps, file reads or timers.
private struct MendTutorialPreview: View {
    let feature: MendFeature
    @State private var active = false
    @State private var choice = 0
    @State private var value = 0.65
    @State private var query = ""
    @State private var checked = true
    private var action: String {
        switch feature {
        case .radiaal: "Choose a direction"
        case .launchpad: "Try searching for Mail"
        case .snapping: "Choose a window layout"
        case .dock: "Select a Dock icon"
        case .extendedDock: "Pin a sample item"
        case .mouse: "Choose an action for a side button"
        case .hairline: "Click the top edge"
        case .desktop: "Show or hide a widget"
        case .edge: "Reveal the side panel"
        case .menuBar: "Reveal the hidden menu icons"
        case .focus: "Type a sample priority"
        case .awake: "Choose a duration"
        case .monitor: "Switch your glance style"
        case .audioMixer: "Move the sample app volume slider"
        case .brightness: "Adjust sample display brightness"
        case .uninstaller: "Review and select sample files"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(action, systemImage: "hand.point.up.left").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            demo
                .frame(maxWidth: .infinity, minHeight: 128)
        }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))
    }
    @ViewBuilder private var demo: some View {
        switch feature {
        case .radiaal:
            ZStack {
                Circle().strokeBorder(.secondary.opacity(0.2), lineWidth: 18).frame(width: 118, height: 118)
                ForEach(Array(["safari", "envelope", "folder", "calendar"].enumerated()), id: \.offset) { i, icon in
                    Button { choice = i; active = true } label: {
                        Image(systemName: icon).foregroundStyle(active && choice == i ? Color.white : Color.primary)
                            .frame(width: 34, height: 34)
                            .background(active && choice == i ? Color.accentColor : Color.secondary.opacity(0.15), in: Circle())
                    }.buttonStyle(.plain)
                        .offset(x: i == 1 ? 46 : i == 3 ? -46 : 0, y: i == 0 ? -46 : i == 2 ? 46 : 0)
                }
                Image(systemName: active ? "checkmark" : "cursorarrow").font(.caption.weight(.semibold))
            }.frame(height: 135)
        case .launchpad:
            VStack(spacing: 8) {
                TextField("Search apps", text: $query).textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    ForEach(["Safari", "Mail", "Calendar", "Files"].filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { app in
                        VStack(spacing: 3) { Image(systemName: app == "Mail" ? "envelope.fill" : app == "Safari" ? "safari.fill" : app == "Calendar" ? "calendar" : "folder.fill").font(.title2).foregroundStyle(Color.accentColor)
                            Text(app).font(.caption2)
                        }.frame(maxWidth: .infinity)
                    }
                }.frame(height: 55)
            }
        case .snapping:
            VStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(.secondary.opacity(0.12)).frame(height: 76)
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4).fill(choice == 1 ? Color.clear : Color.accentColor.opacity(0.5))
                        RoundedRectangle(cornerRadius: 4).fill(choice == 0 ? Color.clear : Color.accentColor.opacity(0.32))
                    }.frame(height: 68).padding(4)
                }
                Picker("Layout", selection: $choice) { Text("Left").tag(0); Text("Right").tag(1); Text("Both").tag(2) }.labelsHidden().pickerStyle(.segmented)
            }
        case .dock, .extendedDock:
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(Array(["safari", "envelope", "folder"].enumerated()), id: \.offset) { i, icon in
                        Button { choice = i; active = true } label: {
                            Image(systemName: icon).font(.title2).frame(width: 36, height: 35)
                                .background(active && i == choice ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                    }
                    if feature == .extendedDock {
                        Button { checked.toggle() } label: { Image(systemName: checked ? "doc.fill" : "plus").frame(width: 36, height: 35) }.buttonStyle(.bordered)
                    }
                }.padding(6).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                if feature == .dock {
                    HStack(spacing: 5) { ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(active ? 0.22 : 0.08)).overlay { Image(systemName: "macwindow").font(.caption) }.frame(width: 48, height: 30)
                    } }.opacity(active ? 1 : 0.4)
                } else { Text(checked ? "Sample document pinned" : "Sample document removed").font(.caption) }
            }
        case .mouse:
            VStack(spacing: 8) {
                Image(systemName: "computermouse.fill").font(.system(size: 43)).foregroundStyle(Color.accentColor)
                Picker("Side button", selection: $choice) { Text("Back").tag(0); Text("Forward").tag(1); Text("Radiaal").tag(2) }.pickerStyle(.segmented)
            }
        case .hairline:
            VStack(spacing: 8) {
                Button { active.toggle() } label: { Capsule().fill(Color.primary.opacity(0.7)).frame(width: 83, height: 9).padding(8) }.buttonStyle(.plain).accessibilityLabel("Expand Hairline preview")
                if active {
                    VStack(spacing: 8) {
                        HStack { Text("Today").font(.headline); Spacer(); Label("25:00", systemImage: "timer") }
                        HStack { Label("Agenda", systemImage: "calendar"); Spacer(); Label("Now Playing", systemImage: "music.note") }.font(.caption)
                    }.padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                } else { Text("A quiet indicator until you need it.").font(.caption).foregroundStyle(.secondary) }
            }
        case .desktop:
            VStack(spacing: 8) {
                HStack(spacing: 7) {
                    Label("10:42", systemImage: "clock").padding(9).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                    if checked { Label("Calendar", systemImage: "calendar").padding(9).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8)) }
                }.font(.caption)
                Toggle("Calendar widget", isOn: $checked).controlSize(.small)
            }
        case .edge, .menuBar:
            VStack(spacing: 9) {
                HStack {
                    if feature == .edge {
                        RoundedRectangle(cornerRadius: 5).fill(.secondary.opacity(0.12)).frame(width: 83, height: 50)
                        if active { VStack { Image(systemName: "folder"); Image(systemName: "clock") }.padding(8).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 7)) }
                    } else {
                        Image(systemName: "wifi"); Image(systemName: "battery.75percent")
                        if active { Image(systemName: "music.note"); Image(systemName: "cloud") }
                    }
                }.font(.title3)
                Button(active ? "Hide" : "Reveal") { active.toggle() }.buttonStyle(.borderedProminent).controlSize(.small)
            }
        case .focus:
            VStack(alignment: .leading, spacing: 8) {
                HStack { Image(systemName: "scope"); Text(query.isEmpty ? "Today's one priority" : query).lineLimit(1) }.font(.headline).foregroundStyle(Color.accentColor)
                TextField("e.g. Finish the report", text: $query).textFieldStyle(.roundedBorder)
            }
        case .awake:
            VStack(spacing: 9) {
                Label(active ? "Staying awake" : "Off", systemImage: "cup.and.saucer.fill").foregroundStyle(Color.accentColor)
                Picker("Duration", selection: $choice) { Text("30 min").tag(0); Text("1 hour").tag(1); Text("2 hours").tag(2) }.labelsHidden().pickerStyle(.segmented)
                Button(active ? "Stop" : "Start example") { active.toggle() }.controlSize(.small)
            }
        case .monitor:
            VStack(spacing: 9) {
                if active {
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(Array([25, 30, 18, 38, 48, 36, 27, 44].enumerated()), id: \.offset) { _, height in
                            RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.6)).frame(width: 9, height: CGFloat(height))
                        }
                    }.frame(height: 49, alignment: .bottom)
                } else { Text("CPU  12%     RAM  42%").font(.headline.monospacedDigit()).frame(height: 49) }
                Button(active ? "Show text" : "Show graph") { active.toggle() }.controlSize(.small)
            }
        case .audioMixer, .brightness:
            VStack(spacing: 11) {
                HStack { Label(feature == .audioMixer ? "Sample music app" : "Sample display", systemImage: feature.icon); Spacer(); Text("\(Int(value*100))%").monospacedDigit() }.font(.caption)
                Slider(value: $value, in: 0...1)
                if feature == .brightness {
                    RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.2 + value*0.7)).frame(height: 42)
                } else { Text("Move the slider without changing real audio.").font(.caption2).foregroundStyle(.secondary) }
            }
        case .uninstaller:
            VStack(alignment: .leading, spacing: 7) {
                Label("Example.app", systemImage: "app.fill").font(.headline)
                Toggle("Application cache", isOn: $checked).controlSize(.small)
                Toggle("Example preferences", isOn: $active).controlSize(.small)
                Text("Nothing is deleted in this tutorial.").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
