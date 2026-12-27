import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension MendDesktopRGBA {
    var color: Color { Color(red: red, green: green, blue: blue) }
    init(color: Color) {
        let rgb = NSColor(color).usingColorSpace(.deviceRGB) ?? .white
        self.init(red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    }
}
extension MendDesktopFont {
    var design: Font.Design {
        switch self { case .system: .default; case .rounded: .rounded; case .serif: .serif; case .monospaced: .monospaced }
    }
}
extension MendDesktopAppearance {
    func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: font.design)
    }
}

struct MendDesktopSceneEditor: View {
    @ObservedObject var store: MendDesktopSceneStore
    @State private var displays = MendDesktopDisplayInfo.connected()
    @State private var displayID = ""
    @State private var selectedID: UUID?
    @State private var showLibrary = true
    @State private var query = ""
    @State private var confirmSharedReseed = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "display").foregroundStyle(Color.accentColor)
                Picker("Monitor", selection: $displayID) {
                    ForEach(displayChoices, id: \.self) { id in
                        Text(displayLabel(id)).tag(id)
                    }
                }.labelsHidden().frame(maxWidth: 250)
                if !displayID.isEmpty && !displays.contains(where: { $0.id == displayID }) {
                    Text("Disconnected").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let scene = store.scene(for: displayID) {
                    Toggle("Grid", isOn: Binding(get: { scene.grid }, set: { value in store.mutate(displayID, layout: false) { $0.grid = value } }))
                    Toggle("Snap", isOn: Binding(get: { scene.snap }, set: { value in store.mutate(displayID, layout: false) { $0.snap = value } }))
                }
            }.padding(.horizontal, 20).padding(.vertical, 11)
            Divider()
            HStack(spacing: 10) {
                Toggle("Same widgets on every monitor", isOn: Binding(
                    get: { store.document.mirrorsWidgets },
                    set: { enabled in
                        selectedID = nil; showLibrary = true
                        store.setMirrorsWidgets(enabled, sourceID: displayID)
                    })).toggleStyle(.switch).disabled(displayID.isEmpty || store.recoveryRequired)
                Spacer()
                if store.document.mirrorsWidgets {
                    Text("Shared layout · independent layouts preserved").font(.caption).foregroundStyle(.secondary)
                    Button("Copy this monitor’s saved layout…") { confirmSharedReseed = true }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            }.padding(.horizontal, 20).padding(.vertical, 9)
            Divider()
            if store.recoveryRequired {
                ContentUnavailableView("Layout unavailable", systemImage: "exclamationmark.triangle", description: Text("The saved layout could not be decoded. It is being preserved; no automatic overwrite."))
            } else if let scene = store.scene(for: displayID) {
                GeometryReader { geo in
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text(store.document.mirrorsWidgets ? "SHARED LAYOUT" : "LIVE LAYOUT").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(scene.widgets.count) widgets").font(.caption).foregroundStyle(.secondary)
                                }
                                MendDesktopCanvas(scene: scene, selectedID: selectedID, select: choose,
                                                  move: { id, rect in store.mutate(displayID) { $0.setRect(id, rect) } },
                                                  add: { kind, center in add(kind, at: center) })
                                    .aspectRatio(max(0.65, min(2.6, scene.width / max(1, scene.height))), contentMode: .fit)
                                    .padding(6).background(Color(nsColor: .labelColor).opacity(0.85), in: RoundedRectangle(cornerRadius: 13))
                                HStack {
                                    Label("Drag to move · corner to resize", systemImage: "cursorarrow.rays")
                                    Spacer()
                                    Text("Changes apply on release")
                                }.font(.caption).foregroundStyle(.secondary)
                                if let chosen = selected, let stack = chosen.stackID {
                                    HStack {
                                        Text("STACK").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                        ForEach(scene.stackMembers(of: chosen)) { member in
                                            Button(member.kind.title) {
                                                store.mutate(displayID) { $0.activeStackWidgets[stack] = member.id }
                                                choose(member.id)
                                            }.buttonStyle(.borderedProminent).tint(scene.activeStackWidgets[stack] == member.id ? .accentColor : .secondary.opacity(0.55))
                                        }
                                    }.lineLimit(1)
                                }
                            }.padding(18)
                        }.frame(width: geo.size.width * 0.62)
                        Divider()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 13) {
                                HStack {
                                    Text(showLibrary ? "Widget Library" : "Widget Inspector").font(.title2.weight(.semibold))
                                    Spacer(minLength: 4)
                                    Button {
                                        showLibrary.toggle()
                                    } label: { Image(systemName: showLibrary ? "slider.horizontal.3" : "plus").font(.system(size: 16, weight: .semibold)) }
                                        .disabled(showLibrary && selected == nil)
                                        .help(showLibrary ? "Configure selected widget" : "Add a widget")
                                }
                                if showLibrary { library }
                                else if let widget = selected { inspector(widget, scene: scene) }
                                else { Text("Select a widget on the monitor.").foregroundStyle(.secondary); Button("Browse widgets") { showLibrary = true } }
                            }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else { ContentUnavailableView("No display", systemImage: "display", description: Text("Connect a display to configure its widgets.")) }
        }
        .onAppear { syncDisplays() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in syncDisplays() }
        .onChange(of: displayID) { _, _ in selectedID = nil; showLibrary = true }
        .alert("Replace shared layout?", isPresented: $confirmSharedReseed) {
            Button("Cancel", role: .cancel) {}
            Button("Copy saved layout") {
                store.reseedSharedLayout(from: displayID); selectedID = nil; showLibrary = true
            }
        } message: {
            Text("Copy the independent layout saved for this monitor into the shared layout. The independent layouts remain unchanged.")
        }
    }

    private var displayChoices: [String] {
        let connected = displays.map(\.id)
        return connected + store.document.displays.keys.filter { !connected.contains($0) }.sorted()
    }
    private func displayLabel(_ id: String) -> String {
        if let display = displays.first(where: { $0.id == id }) { return display.name }
        return (store.document.displays[id]?.name ?? "Display") + " (offline)"
    }
    private var selected: MendDesktopWidget? {
        guard let selectedID else { return nil }
        return store.widget(selectedID, in: displayID)
    }
    private func syncDisplays() {
        displays = MendDesktopDisplayInfo.connected(); store.connect(displays)
        if displayID.isEmpty || !displayChoices.contains(displayID) { displayID = displays.first?.id ?? displayChoices.first ?? "" }
    }
    private func choose(_ id: UUID) { selectedID = id; showLibrary = false }
    private func add(_ kind: MendDesktopWidgetKind, at center: CGPoint? = nil) {
        let target = center ?? store.scene(for: displayID)?.freeCenter(for: kind) ?? CGPoint(x: 0.5, y: 0.5)
        if let id = store.add(kind, to: displayID, center: target) { choose(id) }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Click to add, or drag to a position.").font(.callout).foregroundStyle(.secondary)
            TextField("Search widgets", text: $query).textFieldStyle(.roundedBorder)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], spacing: 8) {
                ForEach(MendDesktopWidgetKind.availableKinds.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { kind in
                    Button { add(kind) } label: {
                        VStack(spacing: 7) {
                            Image(systemName: kind.symbol).font(.system(size: 21, weight: .medium)).foregroundStyle(Color.accentColor)
                            Text(kind.title).font(.caption.weight(.medium)).lineLimit(1)
                        }.frame(maxWidth: .infinity, minHeight: 55)
                            .padding(6).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.1)))
                    }.buttonStyle(.plain)
                        .draggable("MendDesktopKind:" + kind.rawValue)
                }
            }
        }
    }

    private func binding<T>(_ widget: MendDesktopWidget, _ key: WritableKeyPath<MendDesktopWidget,T>, debounce: Bool = false) -> Binding<T> {
        Binding(get: { store.widget(widget.id, in: displayID)?[keyPath: key] ?? widget[keyPath: key] },
                set: { value in store.updateWidget(widget.id, in: displayID, debounce: debounce) { $0[keyPath: key] = value } })
    }

    @ViewBuilder private func inspector(_ widget: MendDesktopWidget, scene: MendDesktopDisplayScene) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(widget.kind.title, systemImage: widget.kind.symbol).font(.headline).foregroundStyle(Color.accentColor)
            TextField("Optional title", text: binding(widget, \.label, debounce: true)).textFieldStyle(.roundedBorder)
            Toggle("Lock position and size", isOn: Binding(get: { widget.isPositionLocked }, set: { value in store.updateWidget(widget.id, in: displayID) { $0.positionLocked = value } }))
            Text("Appearance").font(.subheadline.weight(.semibold))
            HStack(spacing: 5) {
                ForEach(MendDesktopSurface.allCases) { surface in
                    Button { store.updateWidget(widget.id, in: displayID) { $0.appearance.surface = surface } } label: {
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(surface == .cardless ? .clear : surface == .solid ? Color.secondary.opacity(0.8) : Color.secondary.opacity(surface == .glass ? 0.4 : 0.16))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.5)))
                                .frame(height: 27)
                            Text(surface.title).font(.system(size: 9)).lineLimit(1)
                        }.frame(maxWidth: .infinity)
                            .padding(4).background(widget.appearance.surface == surface ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
            }
            Picker("Font", selection: Binding(get: { widget.appearance.font }, set: { value in store.updateWidget(widget.id, in: displayID) { $0.appearance.font = value } })) {
                ForEach(MendDesktopFont.allCases) { Text($0.title).tag($0) }
            }
            HStack {
                ColorPicker("Text", selection: Binding(get: { widget.appearance.text.color }, set: { value in store.updateWidget(widget.id, in: displayID, debounce: true) { $0.appearance.text = MendDesktopRGBA(color: value) } }), supportsOpacity: false)
                Spacer()
                ColorPicker("Card", selection: Binding(get: { widget.appearance.background.color }, set: { value in store.updateWidget(widget.id, in: displayID, debounce: true) { $0.appearance.background = MendDesktopRGBA(color: value) } }), supportsOpacity: false)
                    .disabled(widget.appearance.surface == .cardless)
            }
            HStack { Text("Card opacity"); Spacer(); Text("\(Int(widget.appearance.opacity*100))%").foregroundStyle(.secondary).monospacedDigit() }.font(.caption)
            Slider(value: Binding(get: { widget.appearance.opacity }, set: { value in store.updateWidget(widget.id, in: displayID, debounce: true) { $0.appearance.opacity = value } }), in: 0.08...1)
                .disabled(widget.appearance.surface == .cardless)
            Menu("Use this appearance…") {
                Button(store.document.mirrorsWidgets ? "For new shared widgets" : "For new widgets on this display") { store.mutate(displayID, layout: false) { $0.useAppearance(widget.appearance, applyToExisting: false) } }
                Button(store.document.mirrorsWidgets ? "Apply to all shared widgets" : "Apply to all widgets on this display") { store.mutate(displayID, layout: false) { $0.useAppearance(widget.appearance, applyToExisting: true) } }
            }
            Divider()
            widgetContentSettings(widget)
            Divider()
            HStack {
                Text("Stack")
                Spacer()
                Menu("Stack with…") {
                    ForEach(scene.widgets.filter { $0.id != widget.id && ($0.stackID == nil || $0.stackID != widget.stackID) }) { other in
                        Button(other.label.isEmpty ? other.kind.title : other.label) { store.mutate(displayID) { $0.stack(widget.id, with: other.id) } }
                    }
                }.disabled(scene.widgets.count < 2 || !scene.canMove(widget))
            }
            if widget.stackID != nil { Button("Remove from stack") { store.mutate(displayID) { $0.unstack(widget.id) } }.disabled(!scene.canMove(widget)) }
            Button(role: .destructive) {
                store.mutate(displayID) { $0.remove(widget.id) }
                selectedID = nil; showLibrary = true
            } label: { Label("Remove widget", systemImage: "trash") }
            Text("Removing a widget does not delete any referenced files.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func widgetContentSettings(_ widget: MendDesktopWidget) -> some View {
        switch widget.kind {
        case .clock:
            Picker("Clock style", selection: Binding(get: { store.widget(widget.id, in: displayID)?.effectiveClockStyle ?? widget.effectiveClockStyle }, set: { value in store.updateWidget(widget.id, in: displayID) { $0.clockStyle = value } })) {
                ForEach(MendDesktopClockStyle.allCases) { style in Text(style.title).tag(style) }
            }.pickerStyle(.segmented)
        case .note:
            TextEditor(text: binding(widget, \.note, debounce: true)).font(.body).frame(minHeight: 100)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.secondary.opacity(0.2)))
        case .life:
            MendDesktopLifeInspector(options: Binding(get: { store.widget(widget.id, in: displayID)?.life ?? MendDesktopLifeOptions() },
                                                      set: { value in store.updateWidget(widget.id, in: displayID) { $0.life = value } }))
                .id(widget.id)
        case .countdown:
            DatePicker("Target date", selection: binding(widget, \.countdown), displayedComponents: [.date, .hourAndMinute])
        case .compass:
            Text("Manual orientation (Mac heading hardware is not available).").font(.caption).foregroundStyle(.secondary)
            Stepper("Direction: \(widget.compassAngle)°", value: binding(widget, \.compassAngle), in: 0...359, step: 5)
        case .timer:
            MendDesktopSharedTimerSettings(timer: HairlineTimerStore.shared)
        case .pomodoro:
            Stepper("Duration: \(widget.timer.minutes) min", value: Binding(get: { widget.timer.minutes }, set: { value in store.updateWidget(widget.id, in: displayID) { $0.timer.setMinutes(value) } }), in: 1...180)
                .disabled(widget.timer.isRunning(at: Date()))
        case .quickLaunch, .pinnedItems, .photoFrame:
            Text(widget.kind == .photoFrame ? "Choose a local image." : "Choose references only; originals stay in place.").font(.caption).foregroundStyle(.secondary)
            ForEach(widget.references) { ref in
                HStack { Text(ref.name).lineLimit(1); Spacer(); Button { store.updateWidget(widget.id, in: displayID) { $0.references.removeAll { $0.path == ref.path } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless) }
            }
            Button { chooseReferences(widget) } label: { Label(widget.kind == .photoFrame ? "Choose Image…" : "Add Items…", systemImage: "plus") }
        case .reminders:
            Text("Today's reminders. Complete items or add new ones from the widget.").font(.caption).foregroundStyle(.secondary)
        case .calendar:
            Text("Browse months and choose a date to view its events.").font(.caption).foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }

    private func chooseReferences(_ widget: MendDesktopWidget) {
        let targetDisplay = displayID
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = widget.kind != .photoFrame
        panel.allowsMultipleSelection = widget.kind != .photoFrame
        if widget.kind == .photoFrame { panel.allowedContentTypes = [.image] }
        MendNativePicker.present(panel) { response in
            guard response == .OK else { return }
            let paths = panel.urls.filter(\.isFileURL).map(\.path)
            guard !paths.isEmpty else { return }
            store.updateWidget(widget.id, in: targetDisplay) { value in
                if widget.kind == .photoFrame { value.references = [MendDesktopReference(path: paths[0])] }
                else { value.references += paths.map { MendDesktopReference(path: $0) } }
            }
        }
    }
}

private struct MendDesktopSharedTimerSettings: View {
    @ObservedObject var timer: HairlineTimerStore
    var body: some View {
        Stepper("Duration: \(timer.state.duration / 60) min", value: Binding(get: { timer.state.duration / 60 }, set: { timer.setMinutes($0) }), in: 1...180)
            .disabled(timer.state.running)
        Text("Shared with Hairline and other Timer widgets.").font(.caption).foregroundStyle(.secondary)
    }
}

struct MendDesktopCanvas: View {
    let scene: MendDesktopDisplayScene
    let selectedID: UUID?
    let select: (UUID) -> Void
    let move: (UUID, MendDesktopRect) -> Void
    let add: (MendDesktopWidgetKind, CGPoint) -> Void
    var decorative = false
    @State private var draft: MendDesktopRect?
    @State private var editing: UUID?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if !decorative {
                    LinearGradient(colors: [Color(red: 0.12, green: 0.28, blue: 0.43), Color(red: 0.43, green: 0.50, blue: 0.69)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                if scene.grid && !decorative {
                    Path { p in
                        for i in 1..<40 {
                            let x = geo.size.width * CGFloat(i)/40, y = geo.size.height * CGFloat(i)/40
                            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: geo.size.height))
                            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y))
                        }
                    }.stroke(.white.opacity(0.15), lineWidth: 0.5).allowsHitTesting(false)
                }
                ForEach(scene.visibleWidgets) { item in
                    let rect = editing == item.id ? draft ?? item.rect : item.rect
                    tile(item, rect: rect, canvas: geo.size)
                        .frame(width: max(1, rect.width*geo.size.width), height: max(1, rect.height*geo.size.height))
                        .position(x: (rect.x+rect.width/2)*geo.size.width, y: (rect.y+rect.height/2)*geo.size.height)
                        .zIndex(selectedID == item.id ? 2 : 1)
                }
                if scene.widgets.isEmpty && !decorative {
                    VStack(spacing: 7) {
                        Image(systemName: "plus.square.dashed").font(.title)
                        Text("Drag a widget here").font(.callout)
                    }.foregroundStyle(.white.opacity(0.75)).frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 9))
                .coordinateSpace(name: "MendDesktopCanvas")
                .dropDestination(for: String.self) { items, location in
                    guard let text = items.first, text.hasPrefix("MendDesktopKind:"),
                          let kind = MendDesktopWidgetKind(rawValue: String(text.dropFirst("MendDesktopKind:".count))),
                          geo.size.width > 0, geo.size.height > 0 else { return false }
                    add(kind, CGPoint(x: location.x/geo.size.width, y: location.y/geo.size.height)); return true
                }
        }
    }
    private func tile(_ widget: MendDesktopWidget, rect: MendDesktopRect, canvas: CGSize) -> some View {
        let selected = selectedID == widget.id
        return ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 7)
                .fill(widget.appearance.surface == .cardless ? .clear : widget.appearance.background.color.opacity(widget.appearance.surface == .transparent ? widget.appearance.opacity*0.18 : widget.appearance.opacity))
            tileContent(widget)
                .foregroundStyle(widget.appearance.text.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { select(widget.id) }
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("MendDesktopCanvas")).onChanged { drag in
                    select(widget.id)
                    guard scene.canMove(widget) else { return }
                    editing = widget.id
                    var next = widget.rect
                    next.x += drag.translation.width / max(1, canvas.width)
                    next.y += drag.translation.height / max(1, canvas.height)
                    draft = scene.adjustedRect(widget.id, next)
                }.onEnded { _ in
                    if let draft { move(widget.id, draft) }
                    editing = nil; draft = nil
                })
            if selected && scene.canMove(widget) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white).padding(5).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4))
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("MendDesktopCanvas")).onChanged { drag in
                        editing = widget.id
                        var next = widget.rect
                        next.width += drag.translation.width / max(1, canvas.width)
                        next.height += drag.translation.height / max(1, canvas.height)
                        next.width = min(1-next.x, next.width); next.height = min(1-next.y, next.height)
                        draft = scene.adjustedRect(widget.id, next)
                    }.onEnded { _ in
                        if let draft { move(widget.id, draft) }
                        editing = nil; draft = nil
                    })
            } else if selected {
                Image(systemName: "lock.fill").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white)
                    .padding(5).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
            }
        }.overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.accentColor : .white.opacity(0.25), lineWidth: selected ? 2 : 1))
            .accessibilityLabel(widget.kind.title + ", move or resize")
    }
    @ViewBuilder private func tileContent(_ widget: MendDesktopWidget) -> some View {
        let largeLabel: String = switch widget.kind {
        case .clock: "9:41"
        case .timer, .pomodoro: "25:00"
        case .countdown: "3d 5h"
        case .life: "Life"
        case .weather: "18°"
        case .storage: "128 GB"
        case .batteries: "88%"
        case .compass: "N"
        case .systemGlance: "CPU 18%"
        default: widget.label.isEmpty ? widget.kind.title : widget.label
        }
        GeometryReader { geo in
            let fontSize = min(19, max(8, geo.size.height*0.26))
            VStack(spacing: 2) {
                switch widget.kind {
                case .clock where widget.effectiveClockStyle == .analog:
                    MendDesktopAnalogClockFace(date: Date(), color: widget.appearance.text.color)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .life:
                    Text("Life").font(widget.appearance.font(min(10,fontSize),weight:.semibold)).lineLimit(1)
                    if let options = widget.life, let progress = MendDesktopLifeProgress.calculate(options) {
                        Text(String(format: "%.1f%%", progress.percentElapsed))
                            .font(widget.appearance.font(min(12,fontSize),weight:.semibold)).lineLimit(1)
                        if options.mode == .grid {
                            MendDesktopLifeGrid(progress: progress, remainingColor: widget.appearance.text.color.opacity(0.15))
                                .frame(maxWidth: 80, maxHeight: 22)
                        }
                    } else {
                        Image(systemName: "square.grid.3x3.fill").font(.system(size: 12))
                    }
                case .calendar:
                    Text("Calendar").font(widget.appearance.font(min(10,fontSize),weight:.semibold)).lineLimit(1)
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:1),count:7),spacing:2) {
                        ForEach(0..<21,id:\.self) { i in
                            Circle().fill(i==10 ? Color.accentColor : widget.appearance.text.color.opacity(0.45)).frame(width:3,height:3)
                        }
                    }.frame(maxWidth:45)
                case .nowPlaying:
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 3).fill(widget.appearance.text.color.opacity(0.20))
                            .overlay(Image(systemName:"music.note").font(.system(size:8))).frame(width:17,height:17)
                        VStack(alignment:.leading,spacing:2) {
                            Text("Now Playing").font(widget.appearance.font(9,weight:.semibold)).lineLimit(1)
                            Capsule().fill(widget.appearance.text.color.opacity(0.45)).frame(height:2)
                        }.frame(maxWidth:45)
                    }
                case .note, .reminders:
                    Label(widget.label.isEmpty ? widget.kind.title : widget.label,systemImage:widget.kind.symbol)
                        .font(widget.appearance.font(min(11,fontSize),weight:.semibold)).lineLimit(1)
                    ForEach(0..<2,id:\.self) { _ in
                        Capsule().fill(widget.appearance.text.color.opacity(0.34)).frame(width:min(50,geo.size.width*0.6),height:2)
                    }
                default:
                    Image(systemName:widget.kind.symbol).font(widget.appearance.font(min(12,fontSize),weight:.medium))
                    Text(largeLabel).font(widget.appearance.font(fontSize,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.4)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).padding(2)
        }.clipped()
    }

}
