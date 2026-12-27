import AppKit
import SwiftUI
import Carbon

private struct SnapShortcutKey: Identifiable {
    let name: String
    let code: UInt16
    var id: UInt16 { code }
    init(_ name: String, _ code: Int) { self.name = name; self.code = UInt16(code) }
    static let choices: [Self] = [
        .init("1", kVK_ANSI_1), .init("2", kVK_ANSI_2), .init("3", kVK_ANSI_3),
        .init("4", kVK_ANSI_4), .init("5", kVK_ANSI_5), .init("6", kVK_ANSI_6),
        .init("7", kVK_ANSI_7), .init("8", kVK_ANSI_8), .init("9", kVK_ANSI_9),
        .init("0", kVK_ANSI_0), .init("←", kVK_LeftArrow), .init("→", kVK_RightArrow),
        .init("↑", kVK_UpArrow), .init("↓", kVK_DownArrow), .init("Z", kVK_ANSI_Z), .init("S", kVK_ANSI_S), .init("W", kVK_ANSI_W)
    ]
}

/// Visual configuration never moves real windows. The controller applies settings
/// on its existing input path, and only explicit Undo/workspace actions move windows.
@MainActor
struct WindowSnapSettingsView: View {
    @State private var settings: SnapSettings
    private let onChange: (SnapSettings) -> Void
    private let onUndo: () -> Void
    private let shortcutStatus: (SnapShortcut) -> String?
    @State private var shortcutRevision = 0
    @State private var section: Section = .layouts
    @State private var advanced = false
    @StateObject private var workspaceStore: WindowSnapWorkspaceStore
    @State private var displayID: String
    @State private var selectedZoneID: String?
    @State private var shortcutAction = "preset-halves-left"
    @State private var shortcutLayoutID = "preset-halves"
    @State private var shortcutKey = UInt16(kVK_ANSI_1)
    @State private var shortcutModifier = SnapModifier.controlOption
    @State private var pendingDelete = false

    private enum Section: String, CaseIterable, Identifiable {
        case layouts = "Layouts", shortcuts = "Keyboard", workspaces = "Workspaces"
        var id: Self { self }
    }

    init(initial: SnapSettings, workspaceStore: WindowSnapWorkspaceStore? = nil, onChange: @escaping (SnapSettings) -> Void, onUndo: @escaping () -> Void = {}, shortcutStatus: @escaping (SnapShortcut) -> String? = { _ in nil }) {
        _workspaceStore = StateObject(wrappedValue: workspaceStore ?? WindowSnapWorkspaceStore())
        _settings = State(initialValue: initial)
        _displayID = State(initialValue: (NSScreen.main ?? NSScreen.screens.first).map(SnapSettings.displayID) ?? "default-display")
        self.onChange = onChange
        self.onUndo = onUndo
        self.shortcutStatus = shortcutStatus
    }

    private var screen: NSScreen? { NSScreen.screens.first { SnapSettings.displayID($0) == displayID } }
    private var assignedLayout: SnapLayout? { settings.layout(forDisplay: displayID) }
    private var layout: SnapLayout { assignedLayout ?? SnapLayout.presets[0] }
    private var isEditable: Bool { assignedLayout.map { !$0.isPreset } ?? false }
    private var selectedZone: SnapLayoutZone? { layout.zones.first { $0.id == selectedZoneID } }
    private var usableScreen: CGSize { screen?.visibleFrame.size ?? CGSize(width: 1440, height: 900) }

    private func update(_ body: (inout SnapSettings) -> Void) {
        var new = settings; body(&new); new.normalize()
        guard new != settings else { return }
        settings = new
        onChange(new)
    }
    private func editLayout(_ body: (inout SnapLayout) -> Void) {
        guard isEditable, let id = assignedLayout?.id else { return }
        update { s in if let index = s.layouts.firstIndex(where: { $0.id == id }) { body(&s.layouts[index]) } }
    }
    private func editZone(_ id: String, _ body: (inout SnapLayoutZone) -> Void) {
        editLayout { l in if let i = l.zones.firstIndex(where: { $0.id == id }) { body(&l.zones[i]) } }
    }
    private func assign(_ id: String) {
        update { s in if id.isEmpty { s.displayLayouts.removeValue(forKey: displayID) } else { s.displayLayouts[displayID] = id } }
        selectedZoneID = layout.zones.first?.id
    }
    private func duplicateLayout() {
        let copy = layout.duplicated(name: isEditable ? nil : "Custom \(settings.layouts.filter { !$0.isPreset }.count + 1)")
        update { s in s.layouts.append(copy); s.displayLayouts[displayID] = copy.id }
        selectedZoneID = copy.zones.first?.id
    }
    private func addZone() {
        guard isEditable, layout.zones.count < 12 else { return }
        let z = SnapLayoutZone(name: "Zone \(layout.zones.count + 1)", x: 0.25, y: 0.25, width: 0.50, height: 0.50)
        editLayout { $0.zones.append(z) }
        selectedZoneID = z.id
    }
    private func removeZone() {
        guard isEditable, let id = selectedZoneID, layout.zones.count > 1 else { return }
        editLayout { $0.zones.removeAll { $0.id == id } }
        selectedZoneID = layout.zones.first?.id
    }
    private func deleteLayout() {
        guard isEditable, let id = assignedLayout?.id else { return }
        update { $0.layouts.removeAll { $0.id == id } }
        selectedZoneID = layout.zones.first?.id
    }
    private func binding<T>(_ key: WritableKeyPath<SnapSettings, T>) -> Binding<T> {
        Binding(get: { settings[keyPath: key] }, set: { v in update { $0[keyPath: key] = v } })
    }
    private func chooseDisplayIfNeeded() {
        if screen == nil { displayID = (NSScreen.main ?? NSScreen.screens.first).map(SnapSettings.displayID) ?? "default-display" }
        selectedZoneID = layout.zones.first?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.split.2x1")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Window Snapping").font(.system(size: 26, weight: .semibold, design: .rounded))
                    Text("Arrange windows the way you like.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 285)
                Button(action: onUndo) { Label("Undo snap", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.bordered).help("Restore the last snapped window")
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            switch section {
            case .layouts:
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        layoutPane.frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        inspector.frame(width: min(328, max(268, geo.size.width * 0.38)))
                    }
                }
            case .shortcuts:
                shortcutsPane.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .workspaces:
                WindowSnapWorkspacesView(store: workspaceStore,
                    shortcutLabel: settings.shortcuts.first(where: { $0.action == "workspace-save" }).map(shortcutLabel),
                    configureShortcut: { shortcutAction = "workspace-save"; section = .shortcuts }).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Label("Changes saved automatically", systemImage: "checkmark.circle.fill")
                Spacer()
                Text("Only moves windows when you ask.")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 11)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 720, minHeight: 490)
        .onAppear { chooseDisplayIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: MendShortcutRegistry.didChange)) { _ in shortcutRevision &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: WindowSnapController.shortcutStatusChanged)) { _ in shortcutRevision &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in chooseDisplayIfNeeded() }
        .onChange(of: displayID) { _, _ in selectedZoneID = layout.zones.first?.id }
        .onChange(of: settings.layouts) { _, _ in
            if !settings.layouts.contains(where: { $0.id == shortcutLayoutID }) { shortcutLayoutID = SnapLayout.presets[0].id }
            if !shortcutActions.contains(where: { $0.id == shortcutAction }) { shortcutAction = "undo" }
        }
        .onChange(of: shortcutLayoutID) { _, value in shortcutAction = settings.layouts.first { $0.id == value }?.zones.first?.id ?? "undo" }
        .confirmationDialog("Delete this custom layout?", isPresented: $pendingDelete) {
            Button("Delete layout", role: .destructive, action: deleteLayout)
        } message: { Text("Displays using this layout will return to the original selector. Shortcuts for its zones will be removed.") }
    }

    private var layoutPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Choose a layout").font(.title2.weight(.semibold))
                        Text("Pick how windows fit on this display.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Display", selection: $displayID) {
                        ForEach(NSScreen.screens, id: \.self) { screen in
                            Text(screen.localizedName).tag(SnapSettings.displayID(screen))
                        }
                        if NSScreen.screens.isEmpty { Text("Default display").tag("default-display") }
                    }.labelsHidden().frame(maxWidth: 180)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], spacing: 8) {
                    layoutCard(id: "", title: "Classic", preset: nil)
                    ForEach(settings.layouts) { item in
                        layoutCard(id: item.id, title: item.name, preset: item)
                    }
                }
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text(isEditable ? "Edit your layout" : "Layout preview").font(.headline)
                        Spacer()
                        if assignedLayout != nil {
                            Button { duplicateLayout() } label: { Label(isEditable ? "Duplicate" : "Edit", systemImage: isEditable ? "square.on.square" : "pencil") }
                                .disabled(settings.layouts.count >= 34)
                        }
                    }
                    if assignedLayout == nil {
                        VStack(spacing: 10) {
                            Image(systemName: "macwindow").font(.system(size: 36, weight: .light)).foregroundStyle(Color.accentColor)
                                .overlay(alignment: .topTrailing) { Image(systemName: "arrow.up.right.circle.fill").foregroundStyle(Color.accentColor).offset(x: 8, y: -4) }
                            Text("Classic snapping").font(.headline)
                            Text("Drag a window to an edge and choose where it goes.").font(.subheadline).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity, minHeight: 190)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                        Button { duplicateLayout() } label: { Label("Create a custom layout", systemImage: "plus") }
                            .buttonStyle(.bordered).disabled(settings.layouts.count >= 34)
                    } else {
                        SnapEditorCanvas(layout: layout, visibleScreen: usableScreen, gap: CGFloat(settings.gap), editable: isEditable,
                            selectedZoneID: isEditable ? selectedZoneID : nil, onSelect: { selectedZoneID = $0 }, onCommit: { newZone in
                                editZone(newZone.id) { $0 = newZone }
                            })
                            .id("\(displayID)-\(layout.id)")
                            .frame(height: 208)
                            .padding(10)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                        if isEditable {
                            HStack {
                                TextField("Layout name", text: Binding(get: { layout.name }, set: { new in editLayout { $0.name = new } }))
                                Spacer()
                                Button(action: addZone) { Label("Add area", systemImage: "plus") }.disabled(layout.zones.count >= 12)
                                Button(action: removeZone) { Image(systemName: "minus.circle") }.disabled(layout.zones.count <= 1 || selectedZone == nil)
                                    .help("Remove selected area")
                                Button(role: .destructive) { pendingDelete = true } label: { Image(systemName: "trash") }.help("Delete custom layout")
                            }
                            if let zone = selectedZone {
                                TextField("Area name", text: Binding(get: { selectedZone?.name ?? "" }, set: { v in editZone(zone.id) { $0.name = v } }))
                            }
                            Text("Drag an area to move it. Pull its corner to resize.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.padding(14).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.08)))
            }.padding(20)
        }
    }

    private func layoutCard(id: String, title: String, preset: SnapLayout?) -> some View {
        let active = (assignedLayout?.id ?? "") == id
        return Button { assign(id) } label: {
            VStack(spacing: 8) {
                if let preset {
                    GeometryReader { geo in
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06))
                            ForEach(preset.zones) { z in
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.accentColor.opacity(active ? 0.26 : 0.13))
                                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor.opacity(active ? 0.75 : 0.32)))
                                    .frame(width: max(1, geo.size.width * z.width - 3), height: max(1, geo.size.height * z.height - 3))
                                    .position(x: geo.size.width * (z.x + z.width / 2), y: geo.size.height * (1 - z.y - z.height / 2))
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 6))
                    }.frame(height: 44)
                } else {
                    Image(systemName: "rectangle.dashed").font(.system(size: 26, weight: .light))
                        .foregroundStyle(active ? Color.accentColor : Color.secondary).frame(height: 44)
                }
                Text(title).font(.caption.weight(.medium)).lineLimit(1)
            }.padding(9).frame(maxWidth: .infinity)
                .background(active ? Color.accentColor.opacity(0.09) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: active ? 2 : 1))
                .overlay(alignment: .topTrailing) {
                    if active { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accentColor).padding(5) }
                }
        }.buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("How to snap").font(.title2.weight(.semibold))
                    Text("Choose when the layout appears.").font(.subheadline).foregroundStyle(.secondary)
                    ForEach(SnapActivation.allCases) { mode in
                        Button { update { $0.activation = mode } } label: {
                            HStack(spacing: 9) {
                                Image(systemName: mode == .edge ? "arrow.up.left.and.arrow.down.right" : mode == .modifier ? "keyboard" : "cursorarrow.rays")
                                    .font(.system(size: 15)).foregroundStyle(Color.accentColor).frame(width: 23)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mode.label).font(.subheadline.weight(.medium))
                                    Text(mode == .edge ? "Drag to a screen edge" : mode == .modifier ? "Hold a key while dragging" : "Use either method")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: settings.activation == mode ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(settings.activation == mode ? Color.accentColor : Color.secondary)
                            }.padding(10).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(settings.activation == mode ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.08)))
                        }.buttonStyle(.plain)
                    }
                    if settings.activation != .edge {
                        Picker("Hold", selection: binding(\.modifier)) {
                            ForEach(SnapModifier.activationChoices) { Text($0.label).tag($0) }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Space between windows").font(.headline)
                        Spacer()
                        Text("\(Int(settings.gap)) pt").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Slider(value: binding(\.gap), in: 0...40, step: 1)
                    HStack(spacing: max(2, settings.gap * 0.35)) {
                        ForEach(0..<2, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.16)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor.opacity(0.35)))
                        }
                    }.padding(8).frame(height: 44).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                    DisclosureGroup("More options", isExpanded: $advanced) {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("Suggest the next window", isOn: binding(\.snapAssist)).toggleStyle(.switch)
                            Text("Pick another app for the empty area.").font(.caption).foregroundStyle(.secondary)
                            Toggle("Resize windows together", isOn: binding(\.synchronizedResize)).toggleStyle(.switch)
                            Text("Nearby windows adjust after you resize.").font(.caption).foregroundStyle(.secondary)
                        }.padding(.top, 8)
                    }.padding(.top, 5)
                }
            }.padding(20)
        }.background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private var shortcutActions: [(id: String, label: String)] {
        [("undo", "Undo last snap"), ("workspace-save", "Save current setup")] + settings.layouts.flatMap { layout in layout.zones.map { ($0.id, layout.name + " · " + $0.name) } }
    }
    private func shortcutLabel(_ shortcut: SnapShortcut) -> String {
        shortcut.modifier.label + " + " + (SnapShortcutKey.choices.first { $0.code == shortcut.keyCode }?.name ?? "Key \(shortcut.keyCode)")
    }
    private var shortcutConflict: String? {
        _ = shortcutRevision
        if let existing = settings.shortcuts.first(where: { $0.keyCode == shortcutKey && $0.modifier == shortcutModifier }) {
            return "Already assigned to " + (shortcutActions.first { $0.id == existing.action }?.label ?? "another action") + "."
        }
        let chord = MendShortcutChord(keyCode: shortcutKey, flags: shortcutModifier.flags)
        return MendShortcutRegistry.shared.conflict(owner: .windowSnap, chord: chord).map { "Already used by \($0.displayName)." }
    }
    private var shortcutsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Create a keyboard shortcut").font(.title2.weight(.semibold))
                        Text("Move a window, undo a snap, or save your current setup.").foregroundStyle(.secondary).font(.subheadline)
                    }
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("1. Pick an action").font(.headline)
                        Spacer()
                        Picker("Layout", selection: $shortcutLayoutID) {
                            ForEach(settings.layouts) { Text($0.name).tag($0.id) }
                        }.labelsHidden().frame(maxWidth: 200)
                        Button { shortcutAction = "undo" } label: {
                            Label("Undo", systemImage: shortcutAction == "undo" ? "checkmark.circle.fill" : "arrow.uturn.backward")
                        }.buttonStyle(.bordered)
                    }
                    HStack {
                        Button { shortcutAction = "workspace-save" } label: {
                            Label("Save current setup", systemImage: shortcutAction == "workspace-save" ? "checkmark.circle.fill" : "square.and.arrow.down")
                        }.buttonStyle(.bordered)
                        if shortcutAction == "workspace-save" {
                            Text("Opens a small naming window.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Choose position") { shortcutAction = settings.layouts.first(where: { $0.id == shortcutLayoutID })?.zones.first?.id ?? "undo" }
                        }
                    }
                    if let chosen = settings.layouts.first(where: { $0.id == shortcutLayoutID }), shortcutAction != "workspace-save" {
                        SnapEditorCanvas(layout: chosen, visibleScreen: CGSize(width: 1440, height: 900), gap: 8, editable: false,
                            selectedZoneID: shortcutAction, onSelect: { shortcutAction = $0 }, onCommit: { _ in })
                            .frame(height: 190)
                            .padding(9).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                    }
                    Text("Selected: " + (shortcutActions.first { $0.id == shortcutAction }?.label ?? "Choose a position"))
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                    Divider()
                    Text("2. Choose your keys").font(.headline)
                    HStack {
                        Picker("Hold", selection: $shortcutModifier) {
                            ForEach(SnapModifier.shortcutChoices) { Text($0.label).tag($0) }
                        }
                        Picker("Key", selection: $shortcutKey) {
                            ForEach(SnapShortcutKey.choices) { Text($0.name).tag($0.code) }
                        }.frame(maxWidth: 125)
                        Spacer()
                        Button { update { $0.shortcuts.append(.init(keyCode: shortcutKey, modifier: shortcutModifier, action: shortcutAction)) } } label: {
                            Label("Save shortcut", systemImage: "plus")
                        }.buttonStyle(.borderedProminent).disabled(shortcutConflict != nil || settings.shortcuts.count >= 32)
                    }
                    if let conflict = shortcutConflict {
                        Text(conflict).font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(16).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
                if settings.shortcuts.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "keyboard").font(.system(size: 26)).foregroundStyle(.secondary)
                        Text("No shortcuts yet").font(.headline)
                        Text("Add a shortcut above to get started.").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity).padding(.vertical, 38)
                }
                ForEach(settings.shortcuts) { shortcut in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(shortcutActions.first { $0.id == shortcut.action }?.label ?? "Unknown zone")
                            if let status = shortcutStatus(shortcut) { Text(status).font(.caption).foregroundStyle(.orange) }
                        }
                        Spacer()
                        Text(shortcutLabel(shortcut))
                            .font(.caption.monospaced()).padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                        Button { update { $0.shortcuts.removeAll { $0.id == shortcut.id } } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.borderless).help("Remove shortcut")
                    }.padding(12).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                }
            }.padding(24)
        }
    }
}

private struct SnapEditorCanvas: View {
    let layout: SnapLayout
    let visibleScreen: CGSize
    let gap: CGFloat
    let editable: Bool
    let selectedZoneID: String?
    let onSelect: (String) -> Void
    let onCommit: (SnapLayoutZone) -> Void
    @State private var draft: SnapLayoutZone?

    private func canvasRect(_ z: SnapLayoutZone, size: CGSize, gap: CGFloat) -> CGRect {
        let rect = z.frame(in: CGRect(origin: .zero, size: size), gap: gap)
        return CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
    }
    private func moved(_ z: SnapLayoutZone, by delta: CGSize, size: CGSize) -> SnapLayoutZone {
        var n = z
        n.x = ((z.x + Double(delta.width / size.width)) * 100).rounded() / 100
        n.y = ((z.y - Double(delta.height / size.height)) * 100).rounded() / 100
        n.normalize()
        return n
    }
    private func resized(_ z: SnapLayoutZone, by delta: CGSize, size: CGSize) -> SnapLayoutZone {
        var n = z
        let top = z.y + z.height
        n.width = min(1 - z.x, max(SnapLayoutZone.minimumExtent, ((z.width + Double(delta.width / size.width)) * 100).rounded() / 100))
        n.height = min(top, max(SnapLayoutZone.minimumExtent, ((z.height + Double(delta.height / size.height)) * 100).rounded() / 100))
        n.y = top - n.height
        n.normalize()
        return n
    }

    var body: some View {
        GeometryReader { geo in
            let scale = max(0.01, min((geo.size.width - 6) / max(1, visibleScreen.width), (geo.size.height - 6) / max(1, visibleScreen.height)))
            let size = CGSize(width: visibleScreen.width * scale, height: visibleScreen.height * scale)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [Color(nsColor: .windowBackgroundColor), Color.secondary.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.14)))
                ForEach(layout.zones) { zone in
                    let z = draft?.id == zone.id ? draft! : zone
                    let rect = canvasRect(z, size: size, gap: gap * scale)
                    tile(zone: zone, shown: z, rect: rect, size: size)
                        .position(x: rect.midX, y: rect.midY)
                        .zIndex(selectedZoneID == zone.id ? 1 : 0)
                }
            }
            .coordinateSpace(name: "snapCanvas")
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tile(zone: SnapLayoutZone, shown: SnapLayoutZone, rect: CGRect, size: CGSize) -> some View {
        let selected = selectedZoneID == zone.id
        return ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.accentColor.opacity(selected ? 0.22 : 0.11))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor.opacity(selected ? 0.95 : 0.48), lineWidth: selected ? 2 : 1))
                .overlay {
                    if rect.width >= 42 && rect.height >= 30 {
                        VStack(spacing: 3) {
                            Text(shown.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            if rect.height >= 52 && rect.width >= 65 {
                                Text("\(Int(shown.width * 100)) × \(Int(shown.height * 100))%").font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
                            }
                        }.padding(3).allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { onSelect(zone.id) }
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("snapCanvas"))
                    .onChanged { v in guard editable else { return }; onSelect(zone.id); draft = moved(zone, by: v.translation, size: size) }
                    .onEnded { v in guard editable else { return }; draft = nil; onCommit(moved(zone, by: v.translation, size: size)) })
            if selected && editable {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: min(20, rect.width), height: min(20, rect.height))
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("snapCanvas"))
                        .onChanged { v in draft = resized(zone, by: v.translation, size: size) }
                        .onEnded { v in draft = nil; onCommit(resized(zone, by: v.translation, size: size)) })
                    .help("Resize zone")
            }
        }.frame(width: max(1, rect.width - 2), height: max(1, rect.height - 2))
        .accessibilityLabel(shown.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
