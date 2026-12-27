import AppKit
import Combine
import SwiftUI

@MainActor
final class HairlineSettings: ObservableObject {
    @Published var displayMode: HairlineDisplayMode {
        didSet {
            guard oldValue != displayMode else { return }
            UserDefaults.standard.set(displayMode.rawValue, forKey: "hairline.displayMode")
            updateActiveDisplay()
            onChange?()
        }
    }
    private var activeDisplayID: UInt32?
    @Published var displayID: UInt32? {
        didSet {
            if let displayID { UserDefaults.standard.set(Int(displayID), forKey: "hairline.displayID") }
            else { UserDefaults.standard.removeObject(forKey: "hairline.displayID") }
            onChange?()
        }
    }
    @Published var reminderDisplayOptions: ReminderDisplayOptions {
        didSet { reminderDisplayOptions.save(to: .standard); onChange?() }
    }
    @Published var layout: HairlineLayoutPreferences {
        didSet {
            guard oldValue != layout else { return }
            layout.save(to: .standard)
            onChange?()
        }
    }
    @Published var interaction: HairlineInteractionPreferences {
        didSet {
            guard oldValue != interaction else { return }
            interaction.save(to: .standard)
            onChange?()
        }
    }
    @Published var shortcutStatus = "Off"
    var onChange: (() -> Void)?

    init() {
        let value = UserDefaults.standard.integer(forKey: "hairline.displayID")
        let savedDisplayID = value > 0 && value <= Int(UInt32.max) ? UInt32(value) : nil
        displayID = savedDisplayID
        displayMode = HairlineDisplayMode(rawValue: UserDefaults.standard.string(forKey: "hairline.displayMode") ?? "") ?? (savedDisplayID == nil ? .primary : .fixed)
        activeDisplayID = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }).flatMap(Self.id)
        reminderDisplayOptions = ReminderDisplayOptions(defaults: .standard)
        layout = HairlineLayoutPreferences.load(from: .standard)
        interaction = HairlineInteractionPreferences.load(from: .standard)
    }

    @discardableResult
    func updateActiveDisplay() -> Bool {
        guard displayMode == .active,
              let id = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }).flatMap(Self.id),
              id != activeDisplayID else { return false }
        activeDisplayID = id
        return true
    }
    func screen() -> NSScreen? {
        let screens = NSScreen.screens
        let resolved = HairlineDisplaySelection.resolve(mode: displayMode, fixed: displayID, active: activeDisplayID, connected: screens.compactMap(Self.id))
        return screens.first(where: { Self.id($0) == resolved }) ?? screens.first ?? NSScreen.main
    }

    static func id(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

struct HairlineSettingsView: View {
    @ObservedObject var settings: HairlineSettings
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var reminders: ReminderStore
    @State private var selectedModule: HairlineModule = .agenda
    @State private var advanced = false
    @State private var showAccess = false
    @State private var previewOpen = true
    @State private var previewMedia = true
    @State private var draggedModule: HairlineModule?
    @State private var dragTarget: HairlineModule?

    private var movable: [HairlineModule] { settings.layout.order.filter { !$0.isHeaderOrFooter } }
    private var headerModules: [HairlineModule] { [.clock, .weather, .timer, .systemGlance] }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.topthird.inset.filled")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Hairline").font(.system(size: 23, weight: .semibold))
                    Text("Your day, just a glance away.").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button { advanced.toggle() } label: { Label("Behavior", systemImage: "gearshape") }
                    .popover(isPresented: $advanced, arrowEdge: .bottom) {
                        behaviorSettings.frame(width: 390, height: 520)
                    }
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            GeometryReader { geo in
                let inspectorWidth = min(340, max(270, geo.size.width * 0.36))
                HStack(spacing: 0) {
                    previewPane.frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    inspector.frame(width: inspectorWidth)
                }
            }
            Divider()
            HStack {
                Label("Changes saved automatically", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Preview uses sample data").foregroundStyle(.secondary)
            }.font(.caption).padding(.horizontal, 22).padding(.vertical, 10)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 720, idealWidth: 940, minHeight: 520, idealHeight: 690)
        .onAppear { refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if (note.object as? NSWindow)?.title == "Hairline Settings — Mend" { refreshPermissions() }
        }
    }

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Live layout").font(.headline)
                    Text(previewOpen ? "Select a module in the preview to edit it." : "Customize the compact indicator.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Picker("", selection: $previewOpen) {
                    Text("Expanded").tag(true)
                    Text("Retracted").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 175)
            }
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    previewWallpaper
                    livePreview(available: geo.size)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.13), lineWidth: 1) }
            }
            .frame(minHeight: 125)
            appearance
        }.padding(18)
    }

    private var previewWallpaper: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.12, green: 0.18, blue: 0.3),
                                    Color(red: 0.19, green: 0.34, blue: 0.49),
                                    Color(red: 0.41, green: 0.22, blue: 0.36)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.32, green: 0.55, blue: 0.73).opacity(0.85), .clear],
                           center: .bottomLeading, startRadius: 16, endRadius: 320)
            RadialGradient(colors: [Color(red: 0.62, green: 0.26, blue: 0.48).opacity(0.60), .clear],
                           center: .topTrailing, startRadius: 6, endRadius: 260)
            VStack {
                HStack(spacing: 6) {
                    Image(systemName: "apple.logo")
                    Text("Finder").fontWeight(.semibold)
                    Text("File").opacity(0.8)
                    Text("Edit").opacity(0.8)
                    Spacer()
                    Image(systemName: "wifi")
                    Image(systemName: "battery.100percent")
                }.font(.system(size: 9)).foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12).frame(height: 22).background(.black.opacity(0.18))
                Spacer()
                HStack(spacing: 5) {
                    ForEach(["folder.fill", "safari", "music.note", "calendar", "gearshape.fill"], id: \.self) { icon in
                        Image(systemName: icon).font(.system(size: 11)).frame(width: 22, height: 22)
                            .foregroundStyle(.white.opacity(0.8))
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    }
                }.padding(5).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 10)).padding(.bottom, 7)
            }
        }
    }

    private func livePreview(available: CGSize) -> some View {
        let screen = settings.screen()?.frame.size ?? CGSize(width: 1440, height: 900)
        let sample = HairlineContentState(calendarCount: 2, reminderCount: 1,
                                          mediaReady: previewMedia, mediaHasProgress: previewMedia, shelfCount: 2)
        let plan = HairlineLayoutPlan(preferences: settings.layout, displayWidth: Double(screen.width),
                                      displayHeight: Double(screen.height), content: sample)
        let naturalHeight = previewOpen ? plan.height + 16 : 30
        let scale = max(0.15, min(0.95, (available.width - 24) / plan.width,
                                (available.height - 58) / naturalHeight))
        return VStack(spacing: 3) {
            Text(previewIndicator).font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 15).padding(.vertical, 3)
                .background(.black.opacity(0.65), in: Capsule())
                .onTapGesture { previewOpen.toggle() }
                .accessibilityAddTraits(.isButton)
            if previewOpen { panelPreview(plan) }
        }
        .frame(width: plan.width, height: naturalHeight, alignment: .top)
        .scaleEffect(scale, anchor: .top)
        .frame(width: available.width, height: naturalHeight * scale, alignment: .top)
        .padding(.top, 23)
    }

    private var previewIndicator: String {
        var items: [String] = []
        if settings.layout.enabled.contains(.clock) {
            if settings.layout.indicatorTime { items.append("12:45") }
            if settings.layout.indicatorDate { items.append("Dec 26") }
        }
        let content = settings.layout.retractedItems(timer: "25m", media: "Afterglow", event: "14:00 Project review", clock: items)
        return content.isEmpty ? "━━━━" : content.joined(separator: "  ·  ")
    }

    private func panelPreview(_ plan: HairlineLayoutPlan) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 3) {
                if plan.wrapsHeader {
                    HStack { previewClock; Spacer(); previewActions }
                    HStack { previewWeather; Spacer(); previewTimer; previewGlance }
                } else {
                    HStack(spacing: 9) { previewClock; Spacer(minLength: 3); previewWeather; previewTimer; previewGlance; previewActions }
                }
            }.padding(.horizontal, plan.padding).frame(height: plan.headerHeight)
            if settings.layout.visibleModules.isEmpty {
                Text("Choose modules to show").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            ForEach(plan.rows) { row in
                Rectangle().fill(.white.opacity(0.15)).frame(height: 0.75)
                    .padding(.horizontal, plan.padding)
                HStack(alignment: .top, spacing: 11) {
                    ForEach(row.modules, id: \.self) { module in
                        if module != row.modules.first { Rectangle().fill(.white.opacity(0.16)).frame(width: 0.75).padding(.vertical, 8) }
                        previewModule(module, paired: row.isPaired)
                            .padding(4)
                            .frame(width: module == .media && row.isPaired ? plan.mediaColumnWidth : nil)
                            .frame(maxWidth: module == .media && row.isPaired ? nil : .infinity)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .contentShape(Rectangle()).overlay { selectionOutline(module) }
                            .onTapGesture { selectedModule = module }
                    }
                }
                .padding(.horizontal, plan.padding).padding(.vertical, 5)
                .frame(height: row.height, alignment: .top)
            }
        }
        .padding(.bottom, plan.padding)
        .frame(width: plan.width, height: plan.height, alignment: .top)
        .clipped()
        .foregroundStyle(.white)
        .background {
            let shape = RoundedRectangle(cornerRadius: 18)
            if settings.layout.surface == .glass && !MendSurfaceStyle.reduceTransparency {
                shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark).opacity(settings.layout.clampedGlassOpacity)
            }
            HairlineStyle.glassSurface(shape, solid: settings.layout.surface == .solid || MendSurfaceStyle.reduceTransparency,
                                       strength: settings.layout.clampedGlassTint)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func selectionOutline(_ module: HairlineModule) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .strokeBorder(selectedModule == module ? Color.accentColor : .clear, lineWidth: 2)
            .allowsHitTesting(false)
    }

    @ViewBuilder private var previewClock: some View {
        if settings.layout.enabled.contains(.clock) {
            HStack(spacing: 7) {
                Text("12:45").font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("Sat, Dec 26").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
            }.padding(4).overlay { selectionOutline(.clock) }.onTapGesture { selectedModule = .clock }
        } else { Capsule().fill(.white.opacity(0.5)).frame(width: 24, height: 3) }
    }
    @ViewBuilder private var previewWeather: some View {
        if settings.layout.enabled.contains(.weather) { previewPill(.weather, title: "3°", icon: "cloud.sun") }
    }
    @ViewBuilder private var previewTimer: some View {
        if settings.layout.enabled.contains(.timer) { previewPill(.timer, title: "25:00", icon: "timer") }
    }
    @ViewBuilder private var previewGlance: some View {
        if settings.layout.enabled.contains(.systemGlance) { previewPill(.systemGlance, title: "CPU 12% · RAM 42%", icon: "gauge.with.dots.needle.67percent") }
    }
    private func previewPill(_ module: HairlineModule, title: String, icon: String) -> some View {
        Label(title, systemImage: icon).font(.system(size: 11, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 7).frame(height: 25).background(.white.opacity(0.075), in: Capsule())
            .overlay { selectionOutline(module) }.onTapGesture { selectedModule = module }
    }
    private var previewActions: some View {
        HStack(spacing: 9) {
            if settings.layout.enabled.contains(.shelf) {
                Image(systemName: "tray.and.arrow.down").padding(4).overlay { selectionOutline(.shelf) }
                    .onTapGesture { selectedModule = .shelf }
            }
            Image(systemName: "gearshape")
            Image(systemName: "xmark")
        }.font(.system(size: 13))
    }

    @ViewBuilder private func previewModule(_ module: HairlineModule, paired: Bool) -> some View {
        switch module {
        case .agenda: previewAgenda
        case .media: previewPlayer(paired: paired)
        case .shelf:
            VStack(alignment: .leading, spacing: 5) {
                Label("Shelf", systemImage: "tray").font(.system(size: 12, weight: .semibold))
                HStack(spacing: 8) {
                    ForEach(["Notes.pdf", "Photo.jpg"], id: \.self) { item in
                        Label(item, systemImage: "doc.fill").font(.system(size: 10))
                            .padding(6).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                    }
                    Spacer()
                    Image(systemName: "airplay")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        default: EmptyView()
        }
    }

    private var previewAgenda: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("December 2026").font(.system(size: 17, weight: .semibold))
                Spacer(minLength: 0)
                Image(systemName: "arrow.clockwise")
                Image(systemName: "chevron.left")
                Image(systemName: "chevron.right")
            }.font(.system(size: 12))
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { index in
                    VStack(spacing: 3) {
                        Text(["M","T","W","T","F","S","S"][index]).font(.system(size: 8))
                        Text(String(21 + index)).font(.system(size: 11, weight: index == 5 ? .bold : .medium))
                        Circle().fill(index == 5 || index == 2 ? .white.opacity(0.7) : .clear).frame(width: 3, height: 3)
                    }.frame(maxWidth: .infinity).frame(height: 46)
                        .background(index == 5 ? .white.opacity(0.17) : .clear, in: Capsule())
                }
            }
            Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
            HStack { Label("Calendar Events", systemImage: "calendar").font(.system(size: 12, weight: .semibold)); Spacer(); Image(systemName: "plus.circle.fill") }
            previewEvent("Project review", time: "14:00", color: .blue)
            previewEvent("Design session", time: "16:30", color: .orange)
            Rectangle().fill(.white.opacity(0.13)).frame(height: 1)
            HStack { Label("Reminders", systemImage: "checklist").font(.system(size: 12, weight: .semibold)); Spacer(); Image(systemName: "plus.circle.fill") }
            HStack { Image(systemName: "circle"); Text("Review the weekly plan"); Spacer() }
                .font(.system(size: 11))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func previewEvent(_ title: String, time: String, color: Color) -> some View {
        HStack {
            Capsule().fill(color).frame(width: 3, height: 18)
            Text(title).font(.system(size: 11, weight: .medium))
            Spacer()
            Text(time).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
        }
    }

    private var artwork: some View {
        ZStack {
            LinearGradient(colors: [.orange.opacity(0.9), .pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().strokeBorder(.white.opacity(0.3), lineWidth: 7).padding(10)
            Image(systemName: "waveform").font(.system(size: 25, weight: .light)).foregroundStyle(.white.opacity(0.8))
        }.clipShape(RoundedRectangle(cornerRadius: 9))
    }
    private var transport: some View {
        HStack(spacing: 17) {
            Image(systemName: "backward.end.fill")
            Image(systemName: "pause.fill")
            Image(systemName: "forward.end.fill")
        }.font(.system(size: 15))
    }

    @ViewBuilder private func previewPlayer(paired: Bool) -> some View {
        if !previewMedia {
            VStack(spacing: 5) {
                Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(.white.opacity(0.5))
                Text("Nothing playing").font(.system(size: 12))
            }.frame(maxWidth: .infinity)
        } else if paired {
            VStack(spacing: 5) {
                HStack { Label("Now Playing", systemImage: "music.note"); Spacer(); Text("Music").opacity(0.55) }
                    .font(.system(size: 10, weight: .medium)).lineLimit(1)
                artwork.frame(width: 90, height: 90).padding(.vertical, 3)
                Text("Afterglow").font(.system(size: 12, weight: .semibold))
                Text("Sample Artist").font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                transport.padding(.top, 4)
                progress.padding(.horizontal, 6)
            }.frame(maxWidth: .infinity)
        } else {
            VStack(spacing: 5) {
                HStack(spacing: 10) {
                    artwork.frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Afterglow").font(.system(size: 14, weight: .semibold))
                        Text("Sample Artist · Music").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                    }
                    Spacer()
                    transport
                }
                progress
            }.frame(maxWidth: .infinity)
        }
    }
    private var progress: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.16))
            Capsule().fill(.white.opacity(0.7)).frame(width: 45)
        }.frame(height: 3)
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Text("Appearance").font(.headline)
                Spacer()
                Text("Surface").font(.caption).foregroundStyle(.secondary)
                Picker("", selection: $settings.layout.surface) {
                    ForEach(HairlineLayoutPreferences.Surface.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 130)
            }
            if settings.layout.surface == .glass {
                HStack {
                    Text("Glass opacity").font(.caption).frame(width: 84, alignment: .leading)
                    Slider(value: $settings.layout.glassOpacity, in: HairlineLayoutPreferences.glassOpacityRange, step: 0.01)
                    Text("\(Int((settings.layout.clampedGlassOpacity * 100).rounded()))%").monospacedDigit()
                        .font(.caption).foregroundStyle(.secondary).frame(width: 35, alignment: .trailing)
                }
                HStack {
                    Text("Contrast tint").font(.caption).frame(width: 84, alignment: .leading)
                    Slider(value: $settings.layout.glassTintStrength, in: HairlineLayoutPreferences.glassTintRange, step: 0.01)
                    Text("\(Int(settings.layout.clampedGlassTint * 100))%").monospacedDigit()
                        .font(.caption).foregroundStyle(.secondary).frame(width: 35, alignment: .trailing)
                }
                Button("Restore original glass") { settings.layout.restoreGlassAppearance() }
                    .buttonStyle(.link).font(.caption)
            }
            HStack {
                Text("Density").font(.caption).frame(width: 84, alignment: .leading)
                Picker("", selection: $settings.layout.density) {
                    ForEach(HairlineLayoutPreferences.Density.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }
            HStack {
                Text("Display").font(.caption).frame(width: 84, alignment: .leading)
                Picker("", selection: $settings.displayMode) {
                    ForEach(HairlineDisplayMode.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }
            if settings.displayMode == .active {
                Text("Follows the active pointer display on app activation, display change or shortcut.").font(.caption2).foregroundStyle(.secondary)
            }
            if settings.displayMode == .fixed {
                Picker("Fixed monitor", selection: Binding(
                    get: { settings.displayID ?? 0 },
                    set: { settings.displayID = $0 == 0 ? nil : $0 }
                )) {
                    Text("Primary fallback").tag(UInt32(0))
                    ForEach(NSScreen.screens, id: \.self) { screen in
                        if let id = HairlineSettings.id(screen) { Text(screen.localizedName).tag(id) }
                    }
                    if let id = settings.displayID, !NSScreen.screens.contains(where: { HairlineSettings.id($0) == id }) {
                        Text("Selected monitor (offline)").tag(id)
                    }
                }
            }
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if previewOpen {
                    Text("Modules").font(.headline)
                    Text("Turn modules on or off. Drag the handles or use the arrows to reorder panel modules.").font(.caption).foregroundStyle(.secondary)
                    Text("IN THE HEADER").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(headerModules) { module in moduleRow(module) }
                    Text("IN THE PANEL").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 2)
                    ForEach(movable) { module in moduleRow(module) }
                    Divider().padding(.vertical, 3)
                    moduleOptions
                } else {
                    Text("Retracted indicator").font(.headline)
                    Text("Choose what appears while Hairline is closed. The running timer stays visible when enabled.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Time", isOn: Binding(get: { settings.layout.hasClockIndicator && settings.layout.indicatorTime }, set: { settings.layout.setIndicator(.clock, time: $0) }))
                    Toggle("Date", isOn: Binding(get: { settings.layout.hasClockIndicator && settings.layout.indicatorDate }, set: { settings.layout.setIndicator(.clock, date: $0) }))
                    Toggle("Running timer", isOn: Binding(get: { settings.layout.hasTimerIndicator }, set: { settings.layout.setIndicator(.timer, timer: $0) }))
                    Toggle("Now Playing", isOn: Binding(get: { settings.layout.hasMediaIndicator }, set: {
                        settings.layout.indicatorMedia = $0
                        if $0 { settings.layout.set(.media, enabled: true) }
                    }))
                    Toggle("Next calendar event", isOn: Binding(get: { settings.layout.hasEventIndicator }, set: {
                        settings.layout.indicatorEvent = $0
                        if $0 { settings.layout.set(.agenda, enabled: true) }
                    }))
                    Divider().padding(.vertical, 3)
                    Text("Priority").font(.headline)
                    Text("Your priority selects the first available smart item. An enabled active timer always stays visible beside it.").font(.caption).foregroundStyle(.secondary)
                    ForEach(settings.layout.compactPriority) { item in
                        HStack {
                            Text(item.title)
                            Spacer()
                            Button { settings.layout.moveCompactItem(item, by: -1) } label: { Image(systemName: "chevron.up") }
                                .buttonStyle(.borderless).disabled(settings.layout.compactPriority.first == item)
                            Button { settings.layout.moveCompactItem(item, by: 1) } label: { Image(systemName: "chevron.down") }
                                .buttonStyle(.borderless).disabled(settings.layout.compactPriority.last == item)
                        }
                    }
                    Divider().padding(.vertical, 3)
                    Text("Temporary controls").font(.headline)
                    Toggle("Volume changes", isOn: $settings.layout.volumeHUD)
                    Toggle("Brightness changes", isOn: $settings.layout.brightnessHUD)
                    Text("The retracted Hairline briefly displays the level, then returns to your timer or other indicator. Requires the respective control module.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button { HairlineHUD.show(kind: .volume, level: 0.62) } label: { Label("Test volume", systemImage: "speaker.wave.2") }
                            .disabled(!settings.layout.volumeHUD)
                        Button { HairlineHUD.show(kind: .brightness, level: 0.78) } label: { Label("Test display", systemImage: "sun.max") }
                            .disabled(!settings.layout.brightnessHUD)
                    }.buttonStyle(.bordered).controlSize(.small)
                    Text("Tests display a sample level; they do not change hardware. The timer shows seconds below one minute. Done disappears after 30 seconds.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .topLeading)
        }.scrollIndicators(.visible)
    }

    private func moduleRow(_ module: HairlineModule) -> some View {
        let enabled = settings.layout.enabled.contains(module)
        let selected = selectedModule == module
        return HStack(spacing: 8) {
            Button { selectedModule = module } label: {
                HStack(spacing: 7) {
                    Image(systemName: module.icon).frame(width: 19)
                        .foregroundStyle(enabled ? Color.accentColor : .secondary)
                    Text(module.title).font(.system(size: 12, weight: selected ? .semibold : .regular)).lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Toggle(module.title, isOn: Binding(get: { enabled }, set: {
                settings.layout.set(module, enabled: $0)
                selectedModule = module
            })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            if !module.isHeaderOrFooter {
                let index = movable.firstIndex(of: module) ?? 0
                HStack(spacing: 4) {
                    Button { settings.layout.move(module, by: -1); selectedModule = module } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).disabled(index == 0).help("Move up")
                    Button { settings.layout.move(module, by: 1); selectedModule = module } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).disabled(index == movable.count - 1).help("Move down")
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        .frame(width: 20, height: 30).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                            .onChanged { value in
                                draggedModule = module
                                dragTarget = settings.layout.bodyModuleDestination(module, movement: Double(value.translation.height))
                            }
                            .onEnded { value in
                                if let target = settings.layout.bodyModuleDestination(module, movement: Double(value.translation.height)) {
                                    settings.layout.move(module, to: target)
                                    selectedModule = module
                                }
                                draggedModule = nil; dragTarget = nil
                            })
                        .help("Drag up or down to reorder")
                }.font(.system(size: 10))
            }
        }
        .padding(.horizontal, 8).frame(height: 33)
        .background(selected ? Color.accentColor.opacity(0.11) : Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(dragTarget == module && draggedModule != module ? Color.accentColor : selected ? Color.accentColor.opacity(0.55) : .clear, lineWidth: dragTarget == module ? 2 : 1).allowsHitTesting(false) }
        .opacity(draggedModule == module ? 0.6 : 1)
    }

    @ViewBuilder private var moduleOptions: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(selectedModule.title, systemImage: selectedModule.icon).font(.headline)
                Spacer()
                if !selectedModule.isHeaderOrFooter {
                    let index = movable.firstIndex(of: selectedModule) ?? 0
                    Button { settings.layout.move(selectedModule, by: -1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).disabled(index == 0).help("Move up")
                    Button { settings.layout.move(selectedModule, by: 1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).disabled(index == movable.count - 1).help("Move down")
                }
            }
            switch selectedModule {
            case .clock:
                Toggle("Show time when retracted", isOn: $settings.layout.indicatorTime)
                Toggle("Show date when retracted", isOn: $settings.layout.indicatorDate)
            case .timer:
                Toggle("Show running timer when retracted", isOn: Binding(get: { settings.layout.hasTimerIndicator }, set: { settings.layout.setIndicator(.timer, timer: $0) }))
                Toggle("Play a sound when finished", isOn: $settings.layout.timerSound)
                Text("Seconds appear under one minute. Done disappears after 30 seconds.").font(.caption).foregroundStyle(.secondary)
            case .agenda:
                Toggle("Show overdue reminders on Today", isOn: $settings.reminderDisplayOptions.showOverdue)
                Toggle("Show undated reminders on Today", isOn: $settings.reminderDisplayOptions.showUndated)
                DisclosureGroup("Calendar & Reminders access", isExpanded: $showAccess) { permissionSettings.padding(.top, 6) }
            case .media:
                Toggle("Hide inactive Now Playing", isOn: $settings.layout.hideInactiveMedia)
                Picker("Playback source", selection: $settings.layout.preferredMediaSource) {
                    Text("Automatic (system)").tag("")
                    ForEach(MediaSourceCatalog.knownSources, id: \.self) { source in
                        Text(MediaSourceCatalog.name(source)).tag(source)
                    }
                    if !settings.layout.preferredMediaSource.isEmpty && !MediaSourceCatalog.knownSources.contains(settings.layout.preferredMediaSource) {
                        Text(MediaSourceCatalog.name(settings.layout.preferredMediaSource)).tag(settings.layout.preferredMediaSource)
                    }
                }
                if !settings.layout.preferredMediaSource.isEmpty {
                    Button("Open selected player") {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: settings.layout.preferredMediaSource) {
                            NSWorkspace.shared.open(url)
                        }
                    }.buttonStyle(.link)
                }
                Text("The system reports one active player. A selected source is displayed only when it is the system’s current player; no command is redirected to another app.").font(.caption).foregroundStyle(.secondary)
                Toggle("Simulate playback in preview", isOn: $previewMedia).font(.caption)
            case .shelf:
                Text("Keep file references on Hairline, then preview or share them with AirDrop. Original files stay untouched.").font(.caption).foregroundStyle(.secondary)
            case .weather:
                Text("Local weather appears in the header when available.").font(.caption).foregroundStyle(.secondary)
            case .systemGlance:
                Text("CPU and RAM appear in the header. Click the header in Hairline to expand system details.").font(.caption).foregroundStyle(.secondary)
            case .focus: EmptyView()
            }
        }
        .font(.system(size: 12))
        .disabled(!settings.layout.enabled.contains(selectedModule) && selectedModule != .agenda && selectedModule != .media)
    }

    private var permissionSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            permissionRow(.calendar, permission: calendar.permission, sessionGrant: calendar.permissionIsSessionGrant,
                          readFailed: false, requesting: calendar.status == .loading) { calendar.activate() }
            Divider()
            permissionRow(.reminders, permission: reminders.permission, sessionGrant: reminders.permissionIsSessionGrant,
                          readFailed: reminders.permissionReadFailed, requesting: reminders.status == .loading) { reminders.activate() }
            Text("Hairline reads only events and incomplete reminders when visible. It creates items only when you save and completes reminders only when you check them. It never deletes items.").font(.caption).foregroundStyle(.secondary)
            Button("Check permissions again") { refreshPermissions() }.buttonStyle(.link)
        }
    }

    private var behaviorSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Behavior").font(.title2.bold())
                Text("Open Hairline").font(.headline)
                Toggle("Open on hover", isOn: $settings.interaction.hover)
                Toggle("Toggle by clicking the hairline", isOn: $settings.interaction.click)
                Toggle("Global keyboard shortcut", isOn: $settings.interaction.shortcut)
                HStack {
                    Picker("Modifiers", selection: $settings.interaction.shortcutModifiers) {
                        ForEach(HairlineShortcutModifiers.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Key", selection: $settings.interaction.shortcutKey) {
                        ForEach(HairlineShortcutKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }.disabled(!settings.interaction.shortcut)
                Text(settings.shortcutStatus).font(.caption)
                    .foregroundStyle(settings.shortcutStatus.hasPrefix("Conflict:") || settings.shortcutStatus.hasPrefix("Unavailable:") ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                Text("Timing").font(.headline)
                Stepper(value: $settings.interaction.openDelay, in: 0...1200, step: 50) {
                    Text("Hover delay: \(settings.interaction.openDelay) ms")
                }.disabled(!settings.interaction.hover)
                Toggle("Auto-hide after leaving Hairline", isOn: $settings.interaction.autoHide)
                Stepper(value: $settings.interaction.closeDelay, in: 0...2500, step: 50) {
                    Text("Close delay: \(settings.interaction.closeDelay) ms")
                }.disabled(!settings.interaction.autoHide)
                Text("If auto-hide is off, close using the line, shortcut, close button or Escape when focused.").font(.caption).foregroundStyle(.secondary)
                Divider()
                Text("Displays & Spaces").font(.headline)
                Toggle("Show Hairline in fullscreen apps", isOn: $settings.interaction.fullscreen)
                Text("Hairline follows the chosen display, stays below a physical notch, falls back if the display disconnects and hides when the display sleeps or the session locks. The Mend menu can always open Hairline.").font(.caption).foregroundStyle(.secondary)
            }.padding(20)
        }
    }

    private func refreshPermissions() {
        calendar.refreshPermissionStatus()
        reminders.refreshPermissionStatus()
    }

    private func permissionRow(_ consumer: AgendaConsumer, permission: AgendaAuthorization?,
                               sessionGrant: Bool, readFailed: Bool, requesting: Bool, enable: @escaping () -> Void) -> some View {
        let name = consumer == .calendar ? "Calendar" : "Reminders"
        let icon = consumer == .calendar ? "calendar" : "checklist"
        return VStack(alignment: .leading, spacing: 6) {
            Label(name, systemImage: icon).font(.subheadline.bold())
            switch permission {
            case .authorized:
                Label(sessionGrant ? "Granted for this session" : "Full Access granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).font(.caption)
            case .denied:
                Text("Not allowed. Enable Full Access in Privacy & Security.").font(.caption).foregroundStyle(.secondary)
                Button("Open System Settings") { AgendaPrivacySettings.open(consumer) }
            case .notDetermined, nil:
                Text(requesting ? "Waiting for your approval…" : readFailed ? "Access could not be verified" : "Not connected")
                    .font(.caption).foregroundStyle(.secondary)
                if readFailed { Button("Open System Settings") { AgendaPrivacySettings.open(consumer) } }
                Button(readFailed ? "Retry" : "Enable") { enable() }
                    .buttonStyle(.borderedProminent).disabled(requesting).accessibilityLabel("Enable \(name)")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
