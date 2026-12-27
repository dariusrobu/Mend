import AppKit
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarChoice: Identifiable, Equatable {
    let bundleID: String
    let name: String
    let running: Bool
    var id: String { bundleID }
}

/// Selection policy independent of WindowServer, for deterministic tests.
enum MenuBarSelection {
    static let dragPrefix = "mend-menu-bar-app:"

    static func group(_ choices: [MenuBarChoice], hiddenIDs: Set<String>, hidden: Bool, search: String = "") -> [MenuBarChoice] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return choices.filter {
            hiddenIDs.contains($0.bundleID) == hidden && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.bundleID.localizedCaseInsensitiveContains(query))
        }
    }

    static func placing(_ id: String, hidden: Bool, choices: [MenuBarChoice], current: Set<String>) -> Set<String> {
        guard choices.contains(where: { $0.bundleID == id }) else { return current }
        var result = current
        if hidden { result.insert(id) } else { result.remove(id) }
        return result
    }

    static func draggedID(_ item: String) -> String? {
        guard item.hasPrefix(dragPrefix) else { return nil }
        let id = String(item.dropFirst(dragPrefix.count))
        return id.isEmpty ? nil : id
    }
}

struct MenuBarSettingsSnapshot: Equatable {
    var choices: [MenuBarChoice] = []
    var hiddenIDs: Set<String> = []
    var revealed = true
    var installedInApplications = true
    var available = true
    var config = MenuBarConfiguration()
    var cleanupActive = false
    var shortcutStatus = "Off"
    var restrictionFailure: String? = nil
    var temporarilyRevealed: Set<String> = []
    var activationNotice: String? = nil
    var openingNativeMenu = false
    var visibleSelections: Set<String> { config.concealed.subtracting(config.hiddenNow(cleanupActive: cleanupActive, regularRevealed: revealed, temporarilyRevealed: temporarilyRevealed)) }
    func isGroupRevealed(_ ids: Set<String>) -> Bool { !ids.isEmpty && ids.isSubset(of: visibleSelections) }
}

@MainActor
final class MenuBarSettingsModel: ObservableObject {
    @Published private(set) var snapshot = MenuBarSettingsSnapshot()
    @Published private(set) var icons: [String: NSImage] = [:]
    var updateConfig: (MenuBarConfiguration) -> Void = { _ in }
    var refresh: () -> Void = {}
    var toggle: () -> Void = {}
    var restoreAll: () -> Void = {}
    var reveal: (Set<String>) -> Void = { _ in }
    var openNative: (String) -> Void = { _ in }

    func update(_ next: MenuBarSettingsSnapshot) {
        guard next != snapshot else { return }
        snapshot = next
    }
    func updateIcons(_ next: [String: NSImage]) {
        guard icons.count != next.count || next.contains(where: { key,image in icons[key] !== image }) else { return }
        icons = next
    }
    func change(_ edit: (inout MenuBarConfiguration) -> Void) {
        var value = snapshot.config; edit(&value); updateConfig(value)
    }
    func place(_ id: String, _ zone: MenuBarZone, before: String? = nil) {
        guard snapshot.choices.contains(where: { $0.id == id }) else { return }
        change {
            $0.move(id, to: zone)
            $0.reorder(id, before: before, known: snapshot.choices.map(\.id))
        }
    }
}

struct MenuBarSettingsView: View {
    @ObservedObject var model: MenuBarSettingsModel
    @State private var search = ""
    @State private var section = "Organize"
    @State private var groupName = ""
    @State private var targeted: MenuBarZone?
    @State private var groupTarget: String?
    @State private var rowTarget: String?
    private var snapshot: MenuBarSettingsSnapshot { model.snapshot }
    private var config: MenuBarConfiguration { snapshot.config }
    private var warning: String? {
        if !snapshot.installedInApplications { return "Install Mend in Applications to enable hiding." }
        if !snapshot.available { return "Hiding is unavailable on this macOS version. Your menu bar stays visible." }
        return snapshot.restrictionFailure
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "menubar.rectangle").font(.system(size: 21, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Menu Bar").font(.system(size: 26, weight: .semibold))
                    Text("Keep what matters visible.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("", selection: $section) {
                    Text("Organize").tag("Organize"); Text("Groups").tag("Groups"); Text("Behavior").tag("Behavior")
                }.pickerStyle(.segmented).frame(width: 250)
                Button(action: model.refresh) { Image(systemName: "arrow.clockwise") }.buttonStyle(.bordered).help("Refresh apps")
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            VStack(alignment: .leading, spacing: 13) {
                visualPreview
                if section == "Organize" {
                    searchField
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(MenuBarZone.allCases) { zone in lane(zone) }
                    }.frame(maxHeight: .infinity)
                } else if section == "Groups" { groupsPane }
                else { behaviorPane }
                if let warning { Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption) }
            }.padding(18).frame(maxHeight: .infinity)
            Divider()
            HStack {
                Label("Changes saved automatically", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                Spacer()
                Button("Restore all", action: model.restoreAll).buttonStyle(.bordered).disabled(!snapshot.cleanupActive)
                Button(snapshot.cleanupActive && !snapshot.revealed ? "Reveal hidden" : "Hide selected", action: model.toggle)
                    .buttonStyle(.borderedProminent).disabled(config.concealed.isEmpty || !snapshot.installedInApplications || !snapshot.available)
            }.font(.caption).padding(.horizontal, 20).padding(.vertical, 11)
        }.frame(minWidth: 740, minHeight: 500).background(Color(nsColor: .windowBackgroundColor))
    }

    private func apps(_ zone: MenuBarZone, filtered: Bool = false) -> [MenuBarChoice] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = snapshot.choices.filter { config.zone(of: $0.id) == zone &&
            (!filtered || q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.id.localizedCaseInsensitiveContains(q)) }
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return config.ordered(items.map(\.id)).compactMap { byID[$0] }
    }

    private var visualPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("MENU BAR PREVIEW").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                Spacer()
                Text("Illustrative app icons").font(.caption).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                HStack(spacing: config.compact ? 6 : 10) {
                    Image(systemName: "apple.logo"); Text("Finder").fontWeight(.semibold)
                    Text("File").foregroundStyle(.secondary); Text("Edit").foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    ForEach(Array(apps(.visible).prefix(6))) { app in MenuBarAppIcon(model: model, app: app, size: 19).help(app.name) }
                    if apps(.visible).count > 6 { Text("+\(apps(.visible).count - 6)").font(.caption2) }
                    Image(systemName: "eye.slash"); Divider().frame(height: 17)
                    Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("9:41").monospacedDigit()
                }.font(.system(size: 12)).padding(10).background(.regularMaterial)
                HStack(spacing: 9) {
                    Label("\(apps(.hidden).count) hidden", systemImage: "eye.slash")
                    ForEach(Array(apps(.hidden).prefix(4))) { app in MenuBarAppIcon(model: model, app: app, size: 17).help(app.name) }
                    Divider().frame(height: 17)
                    Label("\(apps(.alwaysHidden).count) always hidden", systemImage: "lock")
                    Spacer()
                    if config.presentation == .secondary { Label("Secondary bar", systemImage: "rectangle.bottomthird.inset.filled") }
                }.font(.caption).padding(9).foregroundStyle(.secondary)
            }.background(Color.accentColor.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.09)))
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search apps…", text: $search).textFieldStyle(.plain)
            if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
            Spacer()
            Text("Drag to reorder or move").foregroundStyle(.secondary).font(.caption)
        }.padding(9).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
    }

    private func lane(_ zone: MenuBarZone) -> some View {
        let list = apps(zone, filtered: true)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: zone.icon).foregroundStyle(zone == .visible ? Color.accentColor : Color.secondary)
                Text(zone.title).font(.headline).lineLimit(1)
                Spacer(minLength: 2)
                Text("\(apps(zone).count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(zone.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            if list.isEmpty {
                Spacer()
                Label(search.isEmpty ? "Drop apps here" : "No results", systemImage: zone.icon).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView { LazyVStack(spacing: 5) { ForEach(list) { app in row(app, zone: zone) } } }
            }
        }.padding(11).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(targeted == zone ? Color.accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(targeted == zone ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: targeted == zone ? 2 : 1))
            .contentShape(Rectangle())
            .onDrop(of: [UTType.plainText.identifier], isTargeted: Binding(get: { targeted == zone }, set: { v in if v { targeted = zone } else if targeted == zone { targeted = nil } })) { providers in
                accept(providers) { model.place($0, zone) }
            }
    }

    private func row(_ app: MenuBarChoice, zone: MenuBarZone) -> some View {
        HStack(spacing: 6) {
            MenuBarAppIcon(model: model, app: app, size: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                if let group = config.groups.first(where: { $0.members.contains(app.id) }) {
                    Text(group.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                } else if !app.running { Text("Not running").font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 2)
            Menu {
                ForEach(MenuBarZone.allCases.filter { $0 != zone }) { destination in
                    Button { model.place(app.id, destination) } label: { Label(destination.title, systemImage: destination.icon) }
                }
                if zone != .visible && !config.groups.isEmpty {
                    Divider()
                    ForEach(config.groups) { group in Button("Add to " + group.name) { model.change { $0.assign(app.id, group: group.id) } } }
                    Button("No group") { model.change { $0.assign(app.id, group: nil) } }
                }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(.secondary) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.padding(6).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle()).onDrag { NSItemProvider(object: (MenuBarSelection.dragPrefix + app.id) as NSString) }
            .onDrop(of: [UTType.plainText.identifier], isTargeted: Binding(get: { rowTarget == app.id }, set: { v in if v { rowTarget = app.id } else if rowTarget == app.id { rowTarget = nil } })) { providers in
                accept(providers) { id in
                    guard id != app.id else { return }
                    model.place(id, zone, before: app.id)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(rowTarget == app.id ? Color.accentColor : Color.clear))
            .help(app.name + " — drag onto another row to reorder the secondary bar; native macOS icon order is independent.")
    }

    private func accept(_ providers: [NSItemProvider], action: @escaping (String) -> Void) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { item, _ in
            guard let text = item as? String, let id = MenuBarSelection.draggedID(text) else { return }
            Task { @MainActor in action(id) }
        }
        return true
    }

    private var groupsPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Groups").font(.title3.bold())
                        Text("Organize hidden apps by purpose. Reveal or hide each group from the secondary bar.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                HStack {
                    TextField("Group name (e.g. Network)", text: $groupName).textFieldStyle(.roundedBorder)
                    Button("Create group") {
                        let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        model.change { $0.groups.append(MenuBarGroup(name: name)) }; groupName = ""
                    }.buttonStyle(.borderedProminent).disabled(groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || config.groups.count >= 16)
                }
                if config.groups.isEmpty { Text("No groups yet. Create one, then drag or select apps below.").font(.caption).foregroundStyle(.secondary).padding(.vertical, 8) }
                ForEach(config.groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "folder").foregroundStyle(Color.accentColor)
                            MenuBarGroupNameField(name: group.name) { name in
                                model.change { c in if let i = c.groups.firstIndex(where: { $0.id == group.id }) { c.groups[i].name = name } }
                            }
                            Spacer()
                            Text("\(group.members.count)").font(.caption).foregroundStyle(.secondary)
                            Button { model.change { $0.groups.removeAll { $0.id == group.id } } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).help("Remove group; apps remain hidden")
                        }
                        if group.members.isEmpty { Text("Drop hidden apps here").font(.caption).foregroundStyle(.secondary) }
                        else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))], spacing: 6) {
                                ForEach(snapshot.choices.filter { group.members.contains($0.id) }) { app in
                                    HStack {
                                        MenuBarAppIcon(model: model, app: app, size: 23)
                                        Text(app.name).font(.caption).lineLimit(1)
                                        Spacer(minLength: 0)
                                        Button { model.change { $0.assign(app.id, group: nil) } } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }.padding(12).background(groupTarget == group.id ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                        .onDrop(of: [UTType.plainText.identifier], isTargeted: Binding(get: { groupTarget == group.id }, set: { v in if v { groupTarget = group.id } else if groupTarget == group.id { groupTarget = nil } })) { providers in
                            accept(providers) { id in model.change { $0.assign(id, group: group.id) } }
                        }
                }
                Text("Hidden apps").font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180))], spacing: 6) {
                    ForEach(snapshot.choices.filter { config.concealed.contains($0.id) }) { app in row(app, zone: config.zone(of: app.id)) }
                }
            }.padding(2)
        }.frame(maxHeight: .infinity)
    }

    private var behaviorPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("How to reveal icons").font(.headline)
                HStack(spacing: 10) {
                    ForEach(MenuBarPresentation.allCases) { presentation in
                        Button { model.change { $0.presentation = presentation } } label: {
                            HStack {
                                Image(systemName: presentation.icon).font(.title2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(presentation.title).font(.subheadline.weight(.semibold))
                                    Text(presentation == .native ? "Use the original menu bar icons" : "Find apps and reveal them from a panel").font(.caption).foregroundStyle(.secondary)
                                }; Spacer()
                                Image(systemName: config.presentation == presentation ? "checkmark.circle.fill" : "circle")
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(config.presentation == presentation ? Color.accentColor : Color.secondary.opacity(0.15)))
                        }.buttonStyle(.plain)
                    }
                }
                Toggle("Open secondary bar on hover", isOn: Binding(get: { config.hover }, set: { v in model.change { $0.hover = v } }))
                Picker("Automatically hide after", selection: Binding(get: { config.autoHideSeconds }, set: { v in model.change { $0.autoHideSeconds = v } })) {
                    Text("Never").tag(0); ForEach([3,5,10,15,30,60], id: \.self) { Text("\($0) seconds").tag($0) }
                }.frame(maxWidth: 330)
                Picker("Secondary bar style", selection: Binding(get: { config.effectiveStyle }, set: { v in model.change { $0.secondaryStyle = v } })) {
                    ForEach(MenuBarSecondaryStyle.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("Hide individually revealed items after use", isOn: Binding(get: { config.automaticallyHideUsedItem }, set: { v in model.change { $0.hideAfterUse = v } }))
                Toggle("Compact secondary bar", isOn: Binding(get: { config.compact }, set: { v in model.change { $0.compact = v } }))
                Divider()
                Toggle("Global keyboard shortcut", isOn: Binding(get: { config.shortcutEnabled }, set: { v in model.change { $0.shortcutEnabled = v } }))
                if config.shortcutEnabled {
                    HStack {
                        Picker("Hold", selection: Binding(get: { config.shortcutControlShift }, set: { v in model.change { $0.shortcutControlShift = v } })) {
                            Text("Control + Option").tag(false); Text("Control + Shift").tag(true)
                        }
                        Picker("Key", selection: Binding(get: { config.shortcutKey }, set: { v in model.change { $0.shortcutKey = v } })) {
                            ForEach(MenuBarConfiguration.keyChoices, id: \.1) { pair in Text(pair.0).tag(pair.1) }
                        }
                    }.frame(maxWidth: 480)
                    Text(snapshot.shortcutStatus).font(.caption).foregroundStyle(snapshot.shortcutStatus.hasPrefix("Conflict:") || snapshot.shortcutStatus.hasPrefix("Unavailable:") ? Color.orange : Color.secondary)
                }
                Label("Menuu manages apps, not individual native status items. The secondary bar reveals original icons; macOS decides their order and native spacing on every display.", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }.padding(2)
        }.frame(maxHeight: .infinity)
    }
}

private struct MenuBarGroupNameField: View {
    let name: String
    let onRename: (String) -> Void
    @State private var draft: String
    @FocusState private var focused: Bool
    init(name: String, onRename: @escaping (String) -> Void) {
        self.name = name
        self.onRename = onRename
        _draft = State(initialValue: name)
    }
    var body: some View {
        TextField("Name", text: $draft).textFieldStyle(.plain).focused($focused)
            .onSubmit { commit(); focused = false }
            .onChange(of: focused) { _, value in if !value { commit() } }
            .onChange(of: name) { _, value in if !focused { draft = value } }
    }
    private func commit() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { draft = name; return }
        if trimmed != name { onRename(trimmed) }
        draft = trimmed
    }
}

private struct MenuBarAppIcon: View {
    @ObservedObject var model: MenuBarSettingsModel
    let app: MenuBarChoice
    let size: CGFloat
    var body: some View {
        Group {
            if let image = model.icons[app.id] { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
            else { Image(systemName: "app.fill").font(.system(size: size * 0.8)).foregroundStyle(.secondary) }
        }.frame(width: size, height: size)
    }
}

struct MenuBarOverflowView: View {
    @ObservedObject var model: MenuBarSettingsModel
    @State private var search = ""
    @State private var expanded = Set<String>()
    @FocusState private var searchFocused: Bool
    private var config: MenuBarConfiguration { model.snapshot.config }
    private var apps: [MenuBarChoice] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = model.snapshot.choices.filter { config.concealed.contains($0.id) && $0.running && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)) }
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return config.ordered(items.map(\.id)).compactMap { byID[$0] }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: config.compact ? 7 : 12) {
            HStack {
                Label("Menuu", systemImage: "menubar.rectangle").font(.headline)
                Spacer()
                Button("Reveal all", action: model.restoreAll).buttonStyle(.borderless).help("Pause cleanup and restore all original icons")
            }
            TextField("Find hidden app…", text: $search).textFieldStyle(.roundedBorder)
                .focused($searchFocused).onSubmit {
                    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !query.isEmpty else { return }
                    let exact = apps.filter { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame || $0.id == query }
                    if exact.count == 1 { model.openNative(exact[0].id) }
                    else if apps.count == 1 { model.openNative(apps[0].id) }
                }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(config.groups) { group in
                        let members = apps.filter { group.members.contains($0.id) }
                        if !members.isEmpty {
                            HStack {
                                Button {
                                    if expanded.contains(group.id) { expanded.remove(group.id) } else { expanded.insert(group.id) }
                                } label: { Label(group.name, systemImage: expanded.contains(group.id) ? "chevron.down" : "chevron.right") }.buttonStyle(.plain)
                                Spacer()
                                Button(model.snapshot.isGroupRevealed(group.members) ? "Hide" : "Reveal") { model.reveal(group.members) }.buttonStyle(.bordered).controlSize(.small).disabled(model.snapshot.openingNativeMenu)
                            }
                            if expanded.contains(group.id) || !search.isEmpty { iconGrid(members) }
                        }
                    }
                    let grouped = Set(config.groups.flatMap { $0.members })
                    let rest = apps.filter { !grouped.contains($0.id) }
                    if !rest.isEmpty { if !config.groups.isEmpty { Text("Other apps").font(.caption).foregroundStyle(.secondary) }; iconGrid(rest) }
                    if apps.isEmpty { Text("No matching running apps").font(.caption).foregroundStyle(.secondary).padding(10) }
                }
            }.frame(maxHeight: 230)
            if let notice = model.snapshot.activationNotice { Label(notice, systemImage: "info.circle").font(.caption2).foregroundStyle(.secondary) }
            else { Text("Click an app to open its native menu. If unsupported, use its revealed icon above.").font(.caption2).foregroundStyle(.secondary) }
        }.padding(config.compact ? 12 : 16)
            .frame(width: config.compact ? 310 : 360)
            .background {
                switch config.effectiveStyle {
                case .native: Color(nsColor: .windowBackgroundColor)
                case .glass: Rectangle().fill(.ultraThinMaterial)
                case .transparent: Color.clear
                }
            }
            .onAppear { searchFocused = true }
    }
    private func iconGrid(_ apps: [MenuBarChoice]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: config.compact ? 56 : 70), spacing: 5)], spacing: 6) {
            ForEach(apps) { app in
                Button { model.openNative(app.id) } label: {
                    VStack(spacing: 4) {
                        MenuBarAppIcon(model: model, app: app, size: config.compact ? 24 : 30)
                        Text(app.name).font(.caption2).lineLimit(1)
                        if model.snapshot.visibleSelections.contains(app.id) { Image(systemName: "eye").font(.system(size: 9)).foregroundStyle(.secondary).accessibilityLabel("Revealed") }
                    }.frame(maxWidth: .infinity).padding(5)
                }.buttonStyle(.plain).help("Open native menu for " + app.name).disabled(model.snapshot.openingNativeMenu)
                    .contextMenu { Button(model.snapshot.visibleSelections.contains(app.id) ? "Hide icon" : "Reveal icon") { model.reveal([app.id]) } }
            }
        }
    }
}

/// A short-lived cancellation gate for the off-main native AX request.
/// The UI may disable Menuu while that serial queue is still reading AX.
private final class MenuBarActionToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var active: Bool { lock.lock(); defer { lock.unlock() }; return !cancelled }
}

private enum MenuBarNativeActivation {
    enum Result {
        case opened, unsupported, ambiguous, uncertain
        var notice: String? {
            switch self {
            case .opened: return nil
            case .unsupported: return "This app does not expose a compatible menu. Use its revealed icon above."
            case .ambiguous: return "This app has multiple menu icons. Choose the original icon above."
            case .uncertain: return "macOS did not confirm the action. Use the revealed icon if the menu did not open."
            }
        }
    }
    static func open(pid: pid_t, expectedBundle: String, token: MenuBarActionToken) -> Result {
        guard token.active, AXIsProcessTrusted(), pid > 0,
              NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == expectedBundle else { return .unsupported }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.25)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXExtrasMenuBarAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .unsupported }
        let extras = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(extras, 0.25)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(extras, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement], !items.isEmpty else { return .unsupported }
        // Never guess which of several icons belongs to the intended action.
        guard items.count == 1, let item = items.first else { return .ambiguous }
        var owner: pid_t = 0
        guard AXUIElementGetPid(item, &owner) == .success, owner == pid else { return .unsupported }
        AXUIElementSetMessagingTimeout(item, 0.35)
        var actions: CFArray?
        guard AXUIElementCopyActionNames(item, &actions) == .success,
              let names = actions as? [String] else { return .unsupported }
        // Some extras expose ShowMenu rather than Press. Never double-press.
        let action: String
        if names.contains(kAXPressAction) { action = kAXPressAction }
        else if names.contains(kAXShowMenuAction) { action = kAXShowMenuAction }
        else { return .unsupported }
        guard token.active, NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == expectedBundle else { return .unsupported }
        let result = AXUIElementPerformAction(item, action as CFString)
        // CannotComplete may mean the menu opened but the application is modal.
        // Never press again automatically; that could close it or trigger another action.
        if result == .success { return .opened }
        if result == .cannotComplete { return .uncertain }
        return .unsupported
    }
}

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    var onStateChange: (() -> Void)?
    private var manageWindow: NSWindow?
    private let manager = MenuBarSettingsModel()
    private var displayedChoices: [MenuBarChoice] = []
    private let iconQueue = DispatchQueue(label: "mend.menuBar.icons", qos: .userInitiated)
    private var iconGeneration = 0
    private var iconLoadToken: MenuBarActionToken?
    private let bundleID = Bundle.main.bundleIdentifier ?? "com.menuu.app"
    private lazy var config = MenuBarConfiguration.load(defaults: .standard, own: bundleID)
    private var knownNames = UserDefaults.standard.dictionary(forKey: "knownAppNames") as? [String: String] ?? [:]
    private var cleanupActive = false
    private var isRevealed = true
    private var temporary = Set<String>()
    private let restriction = VisibilityRestriction()
    private let shortcut = MendSingleCarbonShortcut(owner: .menuBar, signature: 0x4D4D4E55)
    private var shortcutStatus = "Off"
    private var restrictionFailure: String?
    private var activationNotice: String?
    private var openingNativeMenu = false
    private var nativeMenuTask: Task<Void, Never>?
    private let nativeMenuQueue = DispatchQueue(label: "mend.menuBar.nativeAction", qos: .userInitiated)
    private var hideTask: Task<Void, Never>?
    private var applicationObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    private weak var quickButton: NSStatusBarButton?
    private var trackingArea: NSTrackingArea?
    private var popover: NSPopover?
    private var paused = false
    private var hoverTask: Task<Void, Never>?
    private var started = false
    private var useMonitor: Any?
    private var needsOpeningClick = false
    private var useHideTask: Task<Void, Never>?
    private var overflowPanel: NSPanel?
    private var nativeRequest = UUID()
    private var nativeToken: MenuBarActionToken?

    override init() {
        super.init()
        manager.updateConfig = { [weak self] value in self?.updateConfiguration(value) }
        manager.refresh = { [weak self] in self?.refreshApps() }
        manager.toggle = { [weak self] in self?.toggleReveal() }
        manager.restoreAll = { [weak self] in self?.revealAll() }
        manager.reveal = { [weak self] ids in self?.toggleSelected(ids) }
        manager.openNative = { [weak self] id in self?.openNativeMenu(id) }
        restriction.onFailure = { [weak self] reason in
            guard let self else { return }
            self.restrictionFailure = reason
            self.hideTask?.cancel(); self.cancelNativeRequest(); self.stopWatchingUse()
            self.cleanupActive = false; self.isRevealed = true; self.temporary = []
            self.updateManager(); self.onStateChange?()
        }
        shortcut.onActivate = { [weak self] in self?.quickAction() }
        shortcut.onStatus = { [weak self] status in self?.shortcutStatus = status; self?.updateManager() }
    }

    func start() {
        guard !started else { return }; started = true
        attachQuickButton(quickButton)
        if config.shortcutEnabled { shortcut.start() }
        updateShortcut()
        updateManager()
        // A running app list is needed only for a visible organizer or
        // overflow. The actual concealment mechanism has its own lifecycle.
    }

    private var hasVisibleUI: Bool {
        (manageWindow?.isVisible == true && manageWindow?.isMiniaturized != true) ||
            popover?.isShown == true || overflowPanel?.isVisible == true
    }
    private func ensureUIObservers() {
        guard hasVisibleUI, applicationObserver == nil, terminationObserver == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        applicationObserver = center.addObserver(forName:NSWorkspace.didLaunchApplicationNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.scheduleRefresh() }
        }
        terminationObserver = center.addObserver(forName:NSWorkspace.didTerminateApplicationNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.scheduleRefresh() }
        }
    }
    private func releaseUIResourcesIfHidden(force:Bool = false) {
        guard force || !hasVisibleUI else { return }
        refreshTask?.cancel(); refreshTask = nil
        iconGeneration += 1; iconLoadToken?.cancel(); iconLoadToken = nil
        manager.updateIcons([:])
        let center = NSWorkspace.shared.notificationCenter
        if let applicationObserver { center.removeObserver(applicationObserver) }
        if let terminationObserver { center.removeObserver(terminationObserver) }
        applicationObserver = nil; terminationObserver = nil
    }

    private func scheduleRefresh() {
        guard hasVisibleUI else { return }
        refreshTask?.cancel()
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshApps()
        }
    }

    var isHidden: Bool { cleanupActive && !isRevealed }
    var canToggle: Bool { started && !config.concealed.isEmpty && VisibilityRestriction.canHide }
    var hasSecondary: Bool { canToggle }
    var quickTitle: String {
        if config.presentation == .secondary && cleanupActive { return "Open hidden apps" }
        return isHidden ? "Reveal selected menu bar apps" : "Hide selected menu bar apps"
    }

    func attachQuickButton(_ button: NSStatusBarButton?) {
        if let old = quickButton, let trackingArea { old.removeTrackingArea(trackingArea) }
        quickButton = button
        trackingArea = nil
        if started, let button {
            let tracking = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            button.addTrackingArea(tracking)
            trackingArea = tracking
        }
    }
    @objc(mouseEntered:) func mouseEntered(_ event: NSEvent) {
        guard started, config.hover, isHidden, !paused, popover?.isShown != true, overflowPanel?.isVisible != true else { return }
        hoverTask?.cancel()
        hoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.showOverflow()
        }
    }
    @objc(mouseExited:) func mouseExited(_ event: NSEvent) { hoverTask?.cancel(); hoverTask = nil }

    func setPickerPaused(_ value: Bool) {
        paused = value
        if value { hoverTask?.cancel(); closeOverflow(); cancelNativeRequest(); stopWatchingUse() }
        else if started { scheduleAutoHide() }
    }

    private func updateShortcut() {
        guard started, config.shortcutEnabled else { shortcut.stop(); shortcutStatus = "Off"; return }
        shortcut.start()
        shortcut.apply(enabled: true, chord: config.chord, label: config.shortcutLabel)
    }

    private func updateConfiguration(_ value: MenuBarConfiguration) {
        var next = value
        next.normalize(own: bundleID)
        guard next != config else { return }
        config = next
        config.save(defaults: .standard)
        temporary.formIntersection(config.concealed)
        if config.concealed.isEmpty { cleanupActive = false; isRevealed = true; hideTask?.cancel(); closeOverflow(); stopWatchingUse() }
        updateShortcut()
        applyVisibility()
        if cleanupActive && (isRevealed || !temporary.isEmpty) { scheduleAutoHide() }
        updateManager()
        onStateChange?()
    }

    private func refreshApps(loadIcons:Bool = true) {
        var choices: [String: MenuBarChoice] = [:]
        var paths: [String: String] = [:]
        let previousNames = knownNames
        let runningApps = NSWorkspace.shared.runningApplications
        for app in runningApps {
            guard let id = app.bundleIdentifier, MenuBarConfiguration.canManage(id, own: bundleID) else { continue }
            let name = app.localizedName ?? knownNames[id] ?? id
            knownNames[id] = name
            choices[id] = .init(bundleID: id, name: name, running: true)
            if let path = app.bundleURL?.path { paths[id] = path }
        }
        for id in config.concealed where choices[id] == nil {
            choices[id] = .init(bundleID: id, name: knownNames[id] ?? id, running: false)
        }
        // The only non-running choices are explicitly concealed apps.
        // Names for transient helpers that disappeared are not useful.
        let retained = Set(choices.keys).union(config.concealed)
        knownNames = knownNames.filter { retained.contains($0.key) }
        if previousNames != knownNames { UserDefaults.standard.set(knownNames,forKey:"knownAppNames") }
        let sorted = choices.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.bundleID < $1.bundleID : order == .orderedAscending
        }
        let indexes = config.ordered(sorted.map(\.id))
        displayedChoices = indexes.compactMap { choices[$0] }
        applyVisibility(); updateManager()
        if hasVisibleUI { ensureUIObservers(); if loadIcons { self.loadIcons(paths:paths) } }
    }

    private func updateManager() {
        manager.update(.init(choices: displayedChoices, hiddenIDs: config.concealed, revealed: isRevealed,
            installedInApplications: VisibilityRestriction.isInstalledInApplications, available: VisibilityRestriction.isAvailable,
            config: config, cleanupActive: cleanupActive, shortcutStatus: shortcutStatus, restrictionFailure: restrictionFailure, temporarilyRevealed: temporary, activationNotice: activationNotice, openingNativeMenu: openingNativeMenu))
    }

    /// Store only a small rendered image; NSWorkspace's original icon may
    /// contain multiple large representations. Runs on the serial icon queue.
    nonisolated static func thumbnail(_ source:NSImage) -> NSImage? {
        let pixels = 64
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context = NSGraphicsContext(bitmapImageRep:bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let box = NSRect(x:0,y:0,width:CGFloat(pixels),height:CGFloat(pixels))
        context.cgContext.clear(box)
        let size = source.size
        if size.width > 0 && size.height > 0 {
            let ratio = min(CGFloat(pixels)/size.width,CGFloat(pixels)/size.height)
            let fitted = NSSize(width:size.width*ratio,height:size.height*ratio)
            source.draw(in:NSRect(x:(box.width-fitted.width)/2,y:(box.height-fitted.height)/2,width:fitted.width,height:fitted.height),from:.zero,operation:.sourceOver,fraction:1)
        }
        NSGraphicsContext.restoreGraphicsState()
        bitmap.size = NSSize(width:32,height:32)
        let image = NSImage(size:bitmap.size); image.addRepresentation(bitmap)
        return image
    }

    private func loadIcons(paths: [String: String]) {
        iconLoadToken?.cancel()
        let token = MenuBarActionToken(); iconLoadToken = token
        iconGeneration += 1
        let generation = iconGeneration
        let ids = Set(displayedChoices.map(\.bundleID))
        let existing = manager.icons.filter { ids.contains($0.key) }
        let missing = ids.filter { existing[$0] == nil }
        manager.updateIcons(existing)
        guard !missing.isEmpty else { return }
        iconQueue.async { [weak self] in
            var loaded: [String: NSImage] = [:]
            for id in missing {
                guard token.active else { return }
                autoreleasepool {
                    let path = paths[id] ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:id)?.path
                    if let path, let image = Self.thumbnail(NSWorkspace.shared.icon(forFile:path)) { loaded[id] = image }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard token.active, let self, self.iconGeneration == generation, self.hasVisibleUI else { return }
                self.manager.updateIcons(existing.merging(loaded) { _, latest in latest })
            }
        }
    }

    private func applyVisibility() {
        restriction.hide(config.hiddenNow(cleanupActive: started && cleanupActive, regularRevealed: isRevealed, temporarilyRevealed: temporary))
    }
    private func commitRevealState() {
        applyVisibility(); updateManager(); onStateChange?()
    }
    private func hideSelected() {
        guard canToggle else { return }
        restrictionFailure = nil
        cancelNativeRequest(); stopWatchingUse()
        cleanupActive = true; isRevealed = false; temporary = []
        hideTask?.cancel()
        commitRevealState()
    }
    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard cleanupActive, !openingNativeMenu, (isRevealed || !temporary.isEmpty), config.autoHideSeconds > 0 else { return }
        let seconds = config.autoHideSeconds
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.hideSelected()
        }
    }
    @objc func toggleReveal() {
        guard canToggle, !paused else { return }
        closeOverflow()
        if !cleanupActive || isRevealed || !temporary.isEmpty { hideSelected(); return }
        if config.hidden.isEmpty { showOverflow(); return }
        isRevealed = true
        commitRevealState(); scheduleAutoHide()
    }
    @objc func revealAll() {
        hideTask?.cancel(); hoverTask?.cancel()
        closeOverflow(); cancelNativeRequest(); stopWatchingUse()
        cleanupActive = false; isRevealed = true; temporary = []
        commitRevealState()
    }

    @objc func quickAction() {
        guard canToggle, !paused else { return }
        hoverTask?.cancel()
        if popover?.isShown == true || overflowPanel?.isVisible == true { closeOverflow(); return }
        if !cleanupActive { hideSelected(); return }
        if config.presentation == .secondary { showOverflow() }
        else { toggleReveal() }
    }

    private func closeOverflow() {
        popover?.performClose(nil)
        if let panel = overflowPanel {
            overflowPanel = nil
            panel.close(); panel.contentViewController = nil
        }
        releaseUIResourcesIfHidden()
    }
    @objc func showOverflow() {
        guard !paused, canToggle else { return }
        if !cleanupActive { hideSelected() }
        if popover?.isShown == true || overflowPanel?.isVisible == true { return }
        refreshApps(loadIcons:false)
        let controller = NSHostingController(rootView: MenuBarOverflowView(model: manager))
        let size = NSSize(width: config.compact ? 310 : 360, height: 325)
        if let button = quickButton, let anchorWindow = button.window, !button.isHidden {
            let anchor = anchorWindow.convertToScreen(button.convert(button.bounds, to: nil))
            // A notch or off-screen status item may have a WindowServer frame
            // that intersects no usable menu-bar area.
            if NSScreen.screens.contains(where: {
                $0.frame.intersects(anchor) && $0.frame.contains(NSPoint(x: anchor.midX, y: anchor.midY))
                    && (($0.auxiliaryTopLeftArea?.intersects(anchor) ?? false) || ($0.auxiliaryTopRightArea?.intersects(anchor) ?? false) || $0.safeAreaInsets.top == 0)
            }) && config.effectiveStyle == .native {
                let p = NSPopover()
                p.behavior = .transient; p.animates = false; p.delegate = self
                p.contentViewController = controller; p.contentSize = size
                popover = p
                p.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
                refreshApps(); return
            }
        }
        // Keyboard access still works if the icon is under a notch. Styled
        // panel supports native/glass/transparent surfaces without screenshots.
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        guard let rect = screen?.visibleFrame else { revealAll(); return }
        let w = min(size.width, rect.width), h = min(size.height, rect.height)
        let x = min(max(pointer.x - w / 2, rect.minX + 5), max(rect.minX, rect.maxX - w - 5))
        let y = max(rect.minY, rect.maxY - h - 6)
        let panel = NSPanel(contentRect: NSRect(x:x,y:y,width:w,height:h), styleMask: [.titled,.fullSizeContentView,.closable,.utilityWindow], backing: .buffered, defer: false)
        panel.title = "Menuu"; panel.delegate = self; panel.titlebarAppearsTransparent = true; panel.titleVisibility = .hidden
        panel.isFloatingPanel = true; panel.level = .popUpMenu; panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isOpaque = config.effectiveStyle == .native
        if config.effectiveStyle != .native { panel.backgroundColor = .clear }
        panel.contentViewController = controller
        overflowPanel = panel
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
        refreshApps()
    }

    private func toggleSelected(_ ids: Set<String>) {
        guard canToggle, !paused, !openingNativeMenu else { return }
        let current = config.concealed.subtracting(config.hiddenNow(cleanupActive: cleanupActive, regularRevealed: isRevealed, temporarilyRevealed: temporary))
        stopWatchingUse()
        temporary = config.toggledRevealed(ids, current: current)
        cleanupActive = true; isRevealed = false; activationNotice = nil
        // Keep the secondary bar open so Reveal becomes Hide immediately.
        commitRevealState(); scheduleAutoHide()
    }

    private func cancelNativeRequest() {
        nativeRequest = UUID()
        nativeToken?.cancel(); nativeToken = nil
        nativeMenuTask?.cancel(); nativeMenuTask = nil
        openingNativeMenu = false
    }
    private func stopWatchingUse() {
        useHideTask?.cancel(); useHideTask = nil; needsOpeningClick = false
        if let useMonitor { NSEvent.removeMonitor(useMonitor); self.useMonitor = nil }
    }
    private func watchUse(id: String, mayNeedOpeningClick: Bool = false) {
        stopWatchingUse(); needsOpeningClick = mayNeedOpeningClick
        guard config.automaticallyHideUsedItem, temporary.contains(id) else { return }
        // Listen only for native menu usage after a deliberate individual reveal.
        // This is a listen-only short-lived monitor, never an input interception.
        useMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp, .keyUp]) { [weak self] event in
            if event.type == .keyUp && ![36, 53, 76].contains(event.keyCode) { return }
            let click = event.type == .leftMouseUp || event.type == .rightMouseUp
            Task { @MainActor in
                guard let self, self.started, !self.paused, self.useMonitor != nil, self.temporary.contains(id), !self.openingNativeMenu else { return }
                // On AX fallback the first click may open the revealed icon.
                // Wait for selection/dismissal rather than closing its menu.
                if click && self.needsOpeningClick {
                    self.needsOpeningClick = false; return
                }
                self.useHideTask?.cancel()
                self.useHideTask = Task { @MainActor [weak self] in
                    // Let native menus finish their click/action before reconcealing.
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard !Task.isCancelled, let self else { return }
                    self.temporary.remove(id); self.stopWatchingUse(); self.commitRevealState()
                }
            }
        }
        // Do not keep a monitor installed if the native item was never used.
        useHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled, let self else { return }
            // If no interaction happened, stop observing. Leave the icon
            // available instead of hiding a possibly open native menu.
            self.stopWatchingUse()
        }
    }
    private func openNativeMenu(_ id: String) {
        guard canToggle, !paused, !openingNativeMenu, config.concealed.contains(id),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
              !app.isTerminated else { return }
        let pid = app.processIdentifier
        cancelNativeRequest(); stopWatchingUse()
        let request = nativeRequest
        let token = MenuBarActionToken(); nativeToken = token
        activationNotice = nil; openingNativeMenu = true
        cleanupActive = true; temporary.insert(id); hideTask?.cancel()
        closeOverflow(); commitRevealState()
        nativeMenuTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Wait for that specific restriction transition to settle rather
            // than press a stale AX element while MenuBarAgent is rearranging.
            for _ in 0..<20 {
                guard !Task.isCancelled, self.nativeRequest == request else { return }
                if self.restriction.isSettled { break }
                try? await Task.sleep(nanoseconds: 75_000_000)
            }
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, self.nativeRequest == request else { return }
            guard !self.paused, self.cleanupActive, self.temporary.contains(id), !app.isTerminated else {
                self.openingNativeMenu = false; self.updateManager(); self.scheduleAutoHide(); return
            }
            guard self.restriction.isSettled else {
                // Async assessment update did not finish in time. Reveal
                // everything (fail open) rather than pretend one icon moved.
                self.revealAll()
                self.activationNotice = "macOS did not finish moving icons. All native icons were restored."
                self.updateManager(); return
            }
            guard AXIsProcessTrusted() else {
                self.openingNativeMenu = false
                self.activationNotice = "Native item revealed. Open it above; Accessibility is needed for direct opening."
                self.updateManager(); self.watchUse(id: id, mayNeedOpeningClick: true)
                return
            }
            let result = await withCheckedContinuation { continuation in
                self.nativeMenuQueue.async { continuation.resume(returning: MenuBarNativeActivation.open(pid: pid, expectedBundle: id, token: token)) }
            }
            guard !Task.isCancelled, self.nativeRequest == request else { return }
            self.openingNativeMenu = false; self.activationNotice = result.notice
            self.updateManager()
            if self.config.automaticallyHideUsedItem {
                switch result {
                case .unsupported, .ambiguous: self.watchUse(id: id, mayNeedOpeningClick: true)
                case .opened: self.watchUse(id: id)
                case .uncertain: self.watchUse(id: id, mayNeedOpeningClick: true)
                }
            } else { self.scheduleAutoHide() }
        }
    }
    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        closed.contentViewController = nil; popover = nil
        releaseUIResourcesIfHidden()
    }
    func windowWillClose(_ notification:Notification) {
        guard let window = notification.object as? NSWindow else { return }
        guard window === manageWindow || window === overflowPanel else { return }
        // Release hosts after AppKit's close transition and only if a new
        // open has not immediately brought the same window back.
        DispatchQueue.main.async { [weak self,weak window] in
            guard let self, let window, !window.isVisible else { return }
            if window === self.manageWindow { self.manageWindow = nil }
            else if window === self.overflowPanel { self.overflowPanel = nil }
            else { return }
            window.contentViewController = nil; window.contentView = nil
            self.releaseUIResourcesIfHidden()
        }
    }
    func windowDidMiniaturize(_ notification:Notification) { releaseUIResourcesIfHidden() }
    func windowDidDeminiaturize(_ notification:Notification) {
        if notification.object as? NSWindow === manageWindow { refreshApps() }
    }
    func windowDidResignKey(_ notification:Notification) {
        guard let panel = notification.object as? NSPanel, panel === overflowPanel else { return }
        DispatchQueue.main.async { [weak self,weak panel] in
            guard let self, let panel, panel === self.overflowPanel, !panel.isVisible else { return }
            self.overflowPanel = nil; panel.close(); panel.contentViewController = nil
            self.releaseUIResourcesIfHidden()
        }
    }

    @objc func showManager() {
        revealAll()
        if manageWindow == nil {
            let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1000, height: 750)
            let available = NSSize(width: max(1, screen.width - 48), height: max(1, screen.height - 56))
            let content = NSSize(width: min(940, available.width), height: min(660, available.height))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: content),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Menu Bar — Mend"; window.delegate = self
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: min(740, available.width), height: min(500, available.height))
            let hosting = NSHostingView(rootView: MenuBarSettingsView(model: manager))
            hosting.sizingOptions = []
            window.contentView = hosting
            window.setContentSize(content); window.center(); manageWindow = window
        }
        manageWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        refreshApps()
    }

    func stop() {
        guard started else { return }; started = false
        hoverTask?.cancel(); hideTask?.cancel(); refreshTask?.cancel(); cancelNativeRequest(); stopWatchingUse()
        closeOverflow()
        if let window = manageWindow { manageWindow = nil; window.close(); window.contentView = nil }
        releaseUIResourcesIfHidden(force:true)
        cleanupActive = false; isRevealed = true; temporary = []
        shortcut.stop(); restriction.hide([])
        if let quickButton, let trackingArea { quickButton.removeTrackingArea(trackingArea) }; trackingArea = nil
        displayedChoices = []; updateManager(); onStateChange?()
    }
}
