import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MendLateralPanelEditor: View {
    @ObservedObject var store:MendLateralPanelStore
    @State private var displays = MendDesktopDisplayInfo.connected()
    @State private var expanded:Set<MendLateralSectionKind> = [.apps]
    @State private var showApps=false
    @State private var appQuery=""
    @State private var appLibrary:[MendLateralItem]=[]
    @State private var libraryLoaded=false
    @State private var libraryLoading=false
    @State private var linkAddress=""
    @State private var linkName=""
    @State private var linkError:String?

    var body: some View {
        if store.recoveryRequired {
            ContentUnavailableView("Panel settings unavailable",systemImage:"exclamationmark.triangle",
                                   description:Text("The saved layout could not be decoded. It is being preserved without automatic overwrite."))
        } else {
            VStack(spacing:0) {
                HStack(spacing:12) {
                    Image(systemName:"sidebar.right")
                        .font(.system(size: 21, weight: .semibold)).foregroundStyle(Color.accentColor)
                        .frame(width: 40, height: 40)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Edge").font(.title2.weight(.semibold))
                        Text(store.options.enabled ? (store.options.visibleSections.isEmpty ? "Choose at least one section to display." : "Your quick-access side panel.") : "Turn on to show a side panel. Your layout stays saved when off.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Toggle("Enable Edge",isOn:store.binding(\.enabled)).toggleStyle(.switch)
                }.padding(.horizontal,18).padding(.vertical,11)
                Divider()
                GeometryReader { geo in
                    HStack(alignment:.top,spacing:0) {
                        ScrollView {
                            VStack(alignment:.leading,spacing:12) {
                                behaviorControls
                                preview
                                appearanceControls
                            }.padding(16)
                        }.frame(width:geo.size.width*0.52)
                        Divider()
                        ScrollView {
                            VStack(alignment:.leading,spacing:11) {
                                HStack {
                                    Text("3. What appears").font(.title2.weight(.semibold))
                                    Spacer(minLength: 3)
                                    Text(String(store.options.visibleSections.count) + " shown").font(.caption).foregroundStyle(.secondary)
                                }
                                Text("Turn on a section, then choose its content. Use the up/down arrows to arrange it.").font(.callout).foregroundStyle(.secondary)
                                ForEach(store.options.sections) { section in sectionCard(section) }
                                Text("Quick shortcuts are independent of Extended Dock. Removing a reference never deletes its original.")
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            }.padding(17).frame(maxWidth:.infinity,alignment:.leading)
                        }
                    }
                }
            }
            .onAppear { displays=MendDesktopDisplayInfo.connected() }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)) { _ in
                displays=MendDesktopDisplayInfo.connected()
            }
        }
    }

    private var resolvedDisplay:MendDesktopDisplayInfo? {
        let id=MendLateralDisplaySelection.resolve(requested:store.options.displayID,connected:displays.map(\.id),primary:displays.first?.id)
        return displays.first(where:{$0.id==id})
    }
    private var preview:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("2. Where it appears").font(.title2.weight(.semibold))
            Picker("Display",selection:Binding(get:{store.options.displayID ?? ""},set:{ id in
                store.update { config in
                    config.displayID=id.isEmpty ? nil : id
                    config.displayName=displays.first(where:{$0.id==id})?.name
                }
            })) {
                Text("Primary display").tag("")
                ForEach(displays) { display in Text(display.name).tag(display.id) }
                if let requested=store.options.displayID,!displays.contains(where:{$0.id==requested}) {
                    Text((store.options.displayName ?? "Selected display")+" (offline)").tag(requested)
                }
            }
            Text("Choose a side and position in the preview or with the controls below.").font(.caption).foregroundStyle(.secondary)
            if let requested=store.options.displayID,!displays.contains(where:{$0.id==requested}) {
                Label("Using primary until the selected display returns.",systemImage:"info.circle")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            MendLateralPlacementPreview(options:store.options,display:resolvedDisplay,place:{ side, alignment in
                store.update { $0.side=side;$0.alignment=alignment }
            })
            HStack {
                Text("Width").foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(store.options.width.rounded())) pt").monospacedDigit()
            }.font(.caption)
            Slider(value:store.binding(\.width),in:MendLateralPanelOptions.widthRange,step:4)
            HStack {
                Text("Side").font(.caption).foregroundStyle(.secondary).frame(width: 62, alignment:.leading)
                Picker("Side",selection:store.binding(\.side)) {
                    ForEach(MendLateralSide.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
            }
            HStack {
                Text("Position").font(.caption).foregroundStyle(.secondary).frame(width: 62, alignment:.leading)
                Picker("Position",selection:store.binding(\.alignment)) {
                    ForEach(MendLateralAlignment.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
            }
        }
    }

    private var behaviorControls:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("1. How to open Edge").font(.title2.weight(.semibold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                ForEach(MendLateralVisibility.allCases) { mode in
                    let selected = store.options.visibility == mode
                    Button { store.update { $0.visibility = mode } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.symbol).font(.system(size: 13))
                            Text(mode.title).font(.caption.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if selected { Image(systemName: "checkmark.circle.fill").font(.caption) }
                        }.padding(.horizontal, 7).frame(minHeight: 34)
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                            .background(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? Color.accentColor : .clear))
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text(store.options.visibility.instruction(side: store.options.side))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if store.options.visibility == .hover {
                HStack {
                    Text("Reveal delay");Spacer()
                    Text(String(format:"%.2f s",store.options.revealDelay)).monospacedDigit()
                }.font(.caption).foregroundStyle(.secondary)
                Slider(value:store.binding(\.revealDelay),in:MendLateralPanelOptions.revealRange,step:0.05)
                HStack {
                    Text("Auto-hide delay");Spacer()
                    Text(String(format:"%.1f s",store.options.hideDelay)).monospacedDigit()
                }.font(.caption).foregroundStyle(.secondary)
                Slider(value:store.binding(\.hideDelay),in:MendLateralPanelOptions.hideRange,step:0.1)

            } else if store.options.visibility == .shortcut {
                Picker("Modifier", selection: Binding(get: { store.options.resolvedShortcutModifiers }, set: { value in store.update { $0.shortcutModifiers = value } })) {
                    ForEach(MendLateralShortcutModifiers.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Key", selection: Binding(get: { store.options.resolvedShortcutKey }, set: { value in store.update { $0.shortcutKey = value } })) {
                    ForEach(MendLateralShortcutKey.allCases) { Text($0.rawValue).tag($0) }
                }
                Text(store.shortcutStatus).font(.caption).foregroundStyle(.secondary)
            } else if store.options.visibility == .permanent {
                Toggle("Keep above app windows",isOn:store.binding(\.aboveApps))
                Text(store.options.aboveApps ? "The panel floats above normal app windows." : "The panel stays on the desktop, behind normal app windows.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Label("You can also open or hide Edge from Mend's menu bar.", systemImage: "menubar.rectangle")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(12)
            .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:11))
    }

    private var appearanceControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Appearance & behavior").font(.headline)
            Toggle("Hide in fullscreen",isOn:store.binding(\.hideFullscreen))
            Toggle("Show item labels",isOn:store.binding(\.showLabels))
            Divider()
            Text("Surface").font(.headline)
            Picker("Surface",selection:store.binding(\.surface)) {
                ForEach(MendLateralSurface.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                Text("Opacity");Spacer()
                Text("\(Int(store.options.opacity*100))%").monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
            Slider(value:store.binding(\.opacity),in:0.12...1,step:0.02)
        }
        .padding(12)
        .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:11))
    }

    private func sectionCard(_ section:MendLateralSection) -> some View {
        let index=store.options.sections.firstIndex(where:{$0.kind==section.kind}) ?? 0
        return VStack(alignment:.leading,spacing:8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName:section.kind.symbol)
                    .foregroundStyle(section.enabled ? Color.accentColor : Color.secondary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(section.kind.title).font(.headline).lineLimit(1)
                    Text(section.kind.explanation).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 2)
                Toggle("Show "+section.kind.title,isOn:Binding(get:{store.options.section(section.kind).enabled},
                      set:{value in
                        store.update{$0.updateSection(section.kind){$0.enabled=value}}
                        if value { expanded.insert(section.kind) }
                      }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .help(section.enabled ? "Hide this section" : "Show this section")
            }
            HStack(spacing: 8) {
                    Button {
                        if expanded.contains(section.kind) { expanded.remove(section.kind) } else { expanded.insert(section.kind) }
                    } label: {
                        Label(expanded.contains(section.kind) ? "Hide options" : "Edit", systemImage: expanded.contains(section.kind) ? "chevron.up" : "gearshape")
                    }.buttonStyle(.borderless)
                    Spacer(minLength: 0)
                    if section.enabled {
                        Button {
                            store.update { config in config.updateSection(section.kind) { $0.collapsed.toggle() } }
                        } label: { Label(section.collapsed ? "Expand" : "Collapse", systemImage: section.collapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical") }
                            .buttonStyle(.borderless).help(section.collapsed ? "Expand on Edge" : "Collapse on Edge")
                        Button { store.update { $0.moveSection(section.kind,by:-1) } } label:{Image(systemName:"chevron.up")}
                            .buttonStyle(.borderless).disabled(index==0).help("Move section up")
                        Button { store.update { $0.moveSection(section.kind,by:1) } } label:{Image(systemName:"chevron.down")}
                            .buttonStyle(.borderless).disabled(index==store.options.sections.count-1).help("Move section down")
                    }
                }.font(.caption)
            if expanded.contains(section.kind) {
                if section.kind == .glance { metricEditor }
                else if section.kind == .shelf {
                    Text("Same files as Hairline Shelf. Drag files onto the visible panel to pin a reference, or remove just the reference.").font(.caption).foregroundStyle(.secondary)
                } else if section.kind == .controls {
                    Text("Volume and brightness controls appear when their modules are enabled. The timer is shared with Hairline and Desktop.").font(.caption).foregroundStyle(.secondary)
                } else { itemEditor(section) }
            }
        }.padding(11)
            .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.primary.opacity(0.08)))
            .dropDestination(for:URL.self) { URLs,_ in
                guard section.kind.acceptsReferences else { return false }
                let items=URLs.compactMap { url -> MendLateralItem? in
                    if section.kind == .links { return MendLateralItem.make(section:.links,value:url.absoluteString) }
                    guard url.isFileURL, section.kind != .apps || url.pathExtension.lowercased()=="app" else { return nil }
                    if section.kind == .folders && !url.hasDirectoryPath { return nil }
                    return MendLateralItem.make(section:section.kind,value:url.path)
                }
                guard !items.isEmpty else { return false }
                store.update { config in for item in items { config.addItem(item) } }
                return true
            }
    }

    private var metricEditor:some View {
        LazyVGrid(columns:[GridItem(.adaptive(minimum:112),spacing:5)],spacing:6) {
            ForEach(MendLateralMetric.allCases) { metric in
                Toggle(isOn:Binding(get:{store.options.metrics.contains(metric)},set:{ active in
                    store.update { config in
                        if active && !config.metrics.contains(metric) { config.metrics.append(metric) }
                        else if !active { config.metrics.removeAll{$0==metric} }
                    }
                })) { Label(metric.title,systemImage:metric.symbol).font(.caption) }
                .toggleStyle(.checkbox)
            }
        }.padding(.top,3)
    }

    private func itemEditor(_ section:MendLateralSection) -> some View {
        VStack(alignment:.leading,spacing:6) {
            if section.items.isEmpty {
                Text("No "+section.kind.title.lowercased()+" yet.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(section.items.enumerated()),id:\.element.id) { index,item in
                HStack(spacing:6) {
                    Image(systemName:section.kind.symbol).font(.caption).foregroundStyle(.secondary).frame(width:16)
                    Text(item.name).font(.caption).lineLimit(1)
                    Spacer(minLength:3)
                    Button { store.update{$0.moveItem(item.id,in:section.kind,by:-1)} } label:{Image(systemName:"chevron.up")}
                        .buttonStyle(.borderless).disabled(index==0).help("Move item up")
                    Button { store.update{$0.moveItem(item.id,in:section.kind,by:1)} } label:{Image(systemName:"chevron.down")}
                        .buttonStyle(.borderless).disabled(index==section.items.count-1).help("Move item down")
                    Button { store.update{$0.updateSection(section.kind){$0.items.removeAll{$0.id==item.id}}} } label:{Image(systemName:"minus.circle")}
                        .buttonStyle(.borderless).help("Remove reference")
                }
                .help(item.value)
            }

            if section.kind == .apps {
                HStack {
                    Button { showApps.toggle(); if showApps { loadAppLibrary() } } label:{Label("Add apps",systemImage:"plus")}
                    Button("Browse…") { choose(.apps) }.buttonStyle(.link)
                }
                if showApps { appBrowser }
            } else if section.kind == .links {
                TextField("https://example.com",text:$linkAddress).textFieldStyle(.roundedBorder)
                HStack {
                    TextField("Label (optional)",text:$linkName).textFieldStyle(.roundedBorder)
                    Button("Add") { addLink() }.disabled(linkAddress.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                if let linkError { Text(linkError).font(.caption2).foregroundStyle(.red) }
            } else {
                Button { choose(section.kind) } label: { Label(section.kind == .folders ? "Add folders…" : "Add files…",systemImage:"plus") }
            }
        }
    }

    private var appBrowser:some View {
        VStack(alignment:.leading,spacing:5) {
            TextField("Search installed apps",text:$appQuery).textFieldStyle(.roundedBorder)
            if libraryLoading { ProgressView().controlSize(.small) }
            else {
                let found=appLibrary.filter{appQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(appQuery)}
                if found.isEmpty { Text("No matching apps").font(.caption).foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3) {
                        ForEach(found) { item in
                            let added=store.options.section(.apps).items.contains{$0.value==item.value}
                            Button {
                                store.update{$0.addItem(item)}
                            } label: {
                                HStack {
                                    Image(systemName:added ? "checkmark.circle.fill":"plus.circle").foregroundStyle(added ? .green : Color.accentColor)
                                    Text(item.name).lineLimit(1);Spacer()
                                }.font(.caption).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(added)
                        }
                    }
                }.frame(maxHeight:150)
            }
        }
        .padding(7).background(Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:7))
    }

    private func loadAppLibrary() {
        guard !libraryLoaded,!libraryLoading else { return }
        libraryLoading=true
        // Explicit settings request uses the same indexed app catalog as
        // LaunchGrid and Radiaal. No separate filesystem enumeration.
        MendApplicationIndex.shared.requestApps { apps, _ in
            appLibrary = Array(apps.prefix(400).compactMap {
                MendLateralItem.make(section: .apps, value: $0.url.path, name: $0.name)
            })
            libraryLoaded = true
            libraryLoading = false
        }
    }
    private func choose(_ kind:MendLateralSectionKind) {
        let panel=NSOpenPanel()
        panel.allowsMultipleSelection=true
        panel.canChooseDirectories=kind == .folders
        panel.canChooseFiles=kind != .folders
        if kind == .apps { panel.allowedContentTypes=[.application] }
        MendNativePicker.present(panel) { response in
            guard response == .OK else { return }
            let items=panel.urls.compactMap { MendLateralItem.make(section:kind,value:$0.path) }
            store.update { config in for item in items { config.addItem(item) } }
        }
    }
    private func addLink() {
        guard let item=MendLateralItem.make(section:.links,value:linkAddress,name:linkName) else {
            linkError="Enter a valid http:// or https:// address.";return
        }
        store.update{$0.addItem(item)};linkAddress="";linkName="";linkError=nil
    }
}

struct MendLateralPlacementPreview:View {
    let options:MendLateralPanelOptions
    let display:MendDesktopDisplayInfo?
    let place:(MendLateralSide,MendLateralAlignment)->Void
    var body: some View {
        let displaySize=display?.visible.size ?? CGSize(width:1440,height:900)
        let ratio=max(0.7,min(2.6,displaySize.width/max(1,displaySize.height)))
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors:[Color(red:0.15,green:0.25,blue:0.43),Color(red:0.39,green:0.45,blue:0.62)],startPoint:.topLeading,endPoint:.bottomTrailing)
                VStack(spacing:0) {
                    HStack {
                        Image(systemName:"apple.logo");Text("Finder")
                        Spacer();Image(systemName:"wifi");Image(systemName:"battery.100percent");Text("9:41")
                    }.font(.system(size:8)).padding(5).background(.black.opacity(0.2))
                    Spacer()
                    HStack(spacing:3) {
                        ForEach(["face.smiling.inverse","safari","envelope.fill","calendar","music.note"],id:\.self) { icon in
                            Image(systemName:icon).font(.system(size:12)).frame(width:19,height:19)
                                .background(.white.opacity(0.15),in:RoundedRectangle(cornerRadius:4))
                        }
                    }.padding(4).background(.white.opacity(0.15),in:RoundedRectangle(cornerRadius:7)).padding(.bottom,5)
                }
                previewPanel(geo.size,displaySize:displaySize)
                ForEach(MendLateralSide.allCases) { side in
                    ForEach(MendLateralAlignment.allCases) { alignment in
                        let selected=side==options.side && alignment==options.alignment
                        Button { place(side,alignment) } label: {
                            RoundedRectangle(cornerRadius:4).fill(selected ? Color.accentColor : .white.opacity(0.16))
                                .overlay(Image(systemName:selected ? "checkmark" : side == .left ? "sidebar.left" : "sidebar.right").font(.system(size:8,weight:.semibold)))
                                .frame(width:17,height:24)
                        }.buttonStyle(.plain)
                            .help("Place \(side.rawValue), \(alignment.rawValue)")
                            .position(x:side == .left ? 9 : geo.size.width-9,y:alignment == .top ? 28 : alignment == .middle ? geo.size.height/2 : geo.size.height-28)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius:9))
        }
        .aspectRatio(ratio,contentMode:.fit)
        .padding(6).background(Color(nsColor:.labelColor).opacity(0.8),in:RoundedRectangle(cornerRadius:13))
        .foregroundStyle(.white)
    }

    private func previewPanel(_ size:CGSize,displaySize:CGSize) -> some View {
        let width=max(25,min(size.width*0.27,options.width/displaySize.width*size.width))
        let height=max(30,min(size.height-18,MendLateralPanelGeometry.estimatedHeight(options)/displaySize.height*size.height))
        let y=options.alignment == .top ? 17+height/2 : options.alignment == .middle ? size.height/2 : size.height-height/2-5
        let x=options.side == .left ? width/2+17 : size.width-width/2-17
        return VStack(spacing:2) {
            if options.visibleSections.isEmpty { Image(systemName:"plus").font(.system(size:9)) }
            ForEach(options.visibleSections) { section in
                VStack(spacing:2) {
                    Image(systemName:section.kind.symbol).font(.system(size:8,weight:.semibold)).opacity(0.8)
                    if !section.collapsed {
                        if section.kind == .glance {
                            ForEach(options.metrics.prefix(3)) { metric in
                                Image(systemName:metric.symbol).font(.system(size:8))
                            }
                        } else {
                            ForEach(section.items.prefix(3)) { item in Image(systemName:item.section.symbol).font(.system(size:10)) }
                        }
                    }
                }
            }
        }
        .frame(width:width,height:height)
        .background(.black.opacity(options.surface == .transparent ? options.opacity*0.18:options.opacity*0.54),in:RoundedRectangle(cornerRadius:6))
        .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(.white.opacity(0.3)))
        .opacity(options.enabled ? 1:0.55)
        .clipped()
        .position(x:x,y:min(size.height-height/2,max(height/2,y)))
        .allowsHitTesting(false)
    }
}
