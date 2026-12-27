import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Ring segments have a hollow center, subtly rounded corners and a small gap.
struct RadialSegmentShape: Shape {
    let index: Int
    let count: Int
    var emphasis: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x:rect.midX,y:rect.midY)
        let outer = min(rect.width,rect.height)/2 - 9 + emphasis*4
        let inner = outer*0.49
        let step = CGFloat(RadialGeometry.span)/CGFloat(max(count,1))
        let middle = -CGFloat.pi/2 - CGFloat(RadialGeometry.span)/2 + (CGFloat(index)+0.5)*step
        let a = middle-step/2+0.026, b = middle+step/2-0.026
        let corner: CGFloat = 4
        func p(_ r:CGFloat,_ t:CGFloat)->CGPoint { CGPoint(x:c.x+r*cos(t),y:c.y+r*sin(t)) }
        var path = Path()
        path.move(to:p(inner+corner,a))
        path.addLine(to:p(outer-corner,a))
        path.addQuadCurve(to:p(outer,a+corner/outer),control:p(outer,a))
        path.addArc(center:c,radius:outer,startAngle:.radians(Double(a+corner/outer)),endAngle:.radians(Double(b-corner/outer)),clockwise:false)
        path.addQuadCurve(to:p(outer-corner,b),control:p(outer,b))
        path.addLine(to:p(inner+corner,b))
        path.addQuadCurve(to:p(inner,b-corner/inner),control:p(inner,b))
        path.addArc(center:c,radius:inner,startAngle:.radians(Double(b-corner/inner)),endAngle:.radians(Double(a+corner/inner)),clockwise:true)
        path.addQuadCurve(to:p(inner+corner,a),control:p(inner,a))
        path.closeSubpath(); return path
    }
}

private enum RadialLibraryTab:String,CaseIterable,Identifiable {case apps="Apps", files="Files", folders="Folders", actions="Actions", shortcuts="Apple Shortcuts";var id:String{rawValue}}
private final class RadialAppLibrary:ObservableObject {
    static let shared=RadialAppLibrary()
    @Published private(set) var apps:[RadialSlot]=[]
    @Published private(set) var loading=false
    private var loaded=false
    func load(){
        guard !loading else{return}
        if let provider=RadialSharedLibrary.applicationProvider {
            loading=true;provider{[weak self] entries in DispatchQueue.main.async{
                guard let self else{return}
                // Index refreshes may reconstruct value models. Preserve IDs so
                // selected apps and visible rows remain stable during search.
                var oldIDs:[String:UUID]=[:]
                for app in self.apps{oldIDs[app.bundleID ?? app.target]=app.id}
                let stable=entries.map{entry -> RadialSlot in var item=entry;if let old=oldIDs[item.bundleID ?? item.target]{item.id=old};return item}
                if self.apps != stable{self.apps=stable}
                self.loading=false;self.loaded=true
            }};return
        }
        guard !loaded else{return};loading=true
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let fm=FileManager.default
            let roots=["/Applications","/Applications/Utilities","/System/Applications","/System/Applications/Utilities",NSHomeDirectory()+"/Applications"]
            var paths=roots.flatMap{root in (try? fm.contentsOfDirectory(at:URL(fileURLWithPath:root),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []}
            paths.append(URL(fileURLWithPath:"/System/Library/CoreServices/Finder.app"))
            // LaunchServices also resolves system apps stored in sealed cryptex locations,
            // such as Safari on newer macOS, without scanning unrelated folders.
            let favorites=["com.apple.Safari","com.apple.Notes","com.apple.iCal","com.apple.calculator","com.apple.Terminal","com.apple.Preview","com.apple.Music","com.apple.systempreferences","com.apple.finder"]
            paths += favorites.compactMap{NSWorkspace.shared.urlForApplication(withBundleIdentifier:$0)}
            var seen=Set<String>()
            let entries=paths.filter{$0.pathExtension.lowercased()=="app"}.compactMap{url->RadialSlot? in
                let bundle=Bundle(url:url),id=bundle?.bundleIdentifier
                guard seen.insert(id ?? url.path).inserted else{return nil}
                let title=(bundle?.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String) ?? (bundle?.object(forInfoDictionaryKey:"CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
                return RadialSlot(title:title,kind:.app,symbol:"app.fill",target:url.path,bundleID:id)
            }.sorted{a,b in
                let left=a.bundleID.flatMap{favorites.firstIndex(of:$0)} ?? favorites.count,right=b.bundleID.flatMap{favorites.firstIndex(of:$0)} ?? favorites.count
                return left != right ? left<right:a.displayTitle.localizedStandardCompare(b.displayTitle) == .orderedAscending
            }
            DispatchQueue.main.async{[weak self] in self?.apps=entries;self?.loading=false;self?.loaded=true}
        }
    }
}
struct RadialSettingsView: View {
    @ObservedObject var store:RadialStore
    let onPreview:(Int?)->Void
    var windowActionCatalog:()->[RadialWindowAction]={[]}
    @State private var windowActions=RadialWindowAction.standard
    @State private var windowOnly=false
    @State private var shortcutConflict:String?=nil
    @ObservedObject private var library=RadialAppLibrary.shared
    @State private var shortcutItems:[RadialSlot]=[]
    @State private var shortcutsLoading=false
    @State private var didLoadShortcuts=false
    @State private var shortcutsFailed=false
    @State private var showAppPicker=false
    @State private var browseAfterAppPickerDismissed=false
    @State private var multiEdit=false
    @State private var selectedApps=Set<UUID>()
    @State private var batchStatus:String?=nil
    @State private var selected:RadialEditorAddress = .root(0)
    @State private var fanParent:Int?=nil
    @State private var tab:RadialLibraryTab = .apps
    @State private var query=""
    @State private var gear=false
    @State private var editDetails=false
    @State private var confirmReset=false
    @State private var confirmDelete=false
    private var config:RadialConfiguration{store.configuration}
    private var profile:RadialProfile{config.active}
    private var slot:RadialSlot{profile.editorSlot(selected) ?? RadialSlot()}
    private var hairline:Color{Color.primary.opacity(0.10)}
    private var tileBackground:Color{Color(nsColor:.controlBackgroundColor)}
    private func setting<T>(_ key:WritableKeyPath<RadialConfiguration,T>)->Binding<T>{Binding(get:{config[keyPath:key]},set:{v in store.update{$0[keyPath:key]=v}})}
    private func editField<T>(_ key:WritableKeyPath<RadialSlot,T>)->Binding<T>{Binding(get:{slot[keyPath:key]},set:{v in let address=selected;store.update{c in c.profiles[c.activeIndex].edit(address){$0[keyPath:key]=v}}})}
    private var outerEnabled:Binding<Bool>{Binding(get:{config.allowsSecondLayer},set:{v in store.update{$0.secondLayerEnabled=v};if !v{select(.root(0))}})}
    private func select(_ address:RadialEditorAddress){
        guard profile.editorSlot(address) != nil else{return}
        selected=address
        switch address {
        case .root(let i):fanParent=profile.slots[i].kind == .submenu && config.allowsSecondLayer ? i:nil
        case .outer:fanParent=nil
        case .submenu(let p,_):fanParent=p
        }
    }
    var body:some View {
        VStack(spacing:0){
            header
            Divider()
            GeometryReader{g in
                HStack(spacing:0){
                    leftPane.frame(width:min(520,max(370,g.size.width*0.54)))
                    Divider()
                    libraryPane.frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
            Divider()
            HStack(spacing:7){Image(systemName:"checkmark.circle.fill").foregroundStyle(.green);Text("Changes saved automatically").foregroundStyle(.secondary);Spacer();Text("Drag · hold · flick · release").foregroundStyle(.secondary)}.font(.caption).padding(.horizontal,22).padding(.vertical,11)
        }.frame(minWidth:760,minHeight:540).background(Color(nsColor:.windowBackgroundColor))
        .onAppear{library.load();refreshWindowActions();refreshShortcutConflict()}
        .onReceive(NotificationCenter.default.publisher(for:NSWindow.didBecomeKeyNotification)){_ in refreshWindowActions();refreshShortcutConflict()}
        .onReceive(NotificationCenter.default.publisher(for:MendShortcutRegistry.didChange)){_ in refreshShortcutConflict()}
        .onChange(of:config.trigger){_,_ in refreshShortcutConflict()}
        .onChange(of:tab){_,value in query="";if value == .shortcuts && !didLoadShortcuts{loadShortcuts()};if value != .apps{multiEdit=false;selectedApps=[]}}
        .onChange(of:config.enabled){_,_ in refreshShortcutConflict()}
        .sheet(isPresented:$showAppPicker,onDismiss:{
            if browseAfterAppPickerDismissed{browseAfterAppPickerDismissed=false;chooseFile(kind:.app)}
        }){
            RadiaalApplicationPicker(library:library,onChoose:{items in assignBatch(items,to:selected);showAppPicker=false},
                onBrowse:{browseAfterAppPickerDismissed=true;showAppPicker=false},onCancel:{showAppPicker=false})
        }
        .confirmationDialog("Reset this profile's layout?",isPresented:$confirmReset,titleVisibility:.visible){
            Button("Reset layout",role:.destructive){store.update{c in let i=c.activeIndex;let d=RadialConfiguration.defaults().active;c.profiles[i].slots=d.slots;c.profiles[i].slotCount=d.slotCount;c.profiles[i].outerSlots=d.outerSlots};select(.root(0))}
        }
        .confirmationDialog("Delete this profile?",isPresented:$confirmDelete,titleVisibility:.visible){
            Button("Delete profile",role:.destructive){store.update{c in guard c.profiles.count>1 else{return};c.profiles.remove(at:c.activeIndex);c.activeProfileID=c.profiles[0].id};select(.root(0))}
        }
    }
    private var header:some View {
        HStack(spacing:12){
            Image(systemName:"circle.dotted.circle.fill").font(.system(size:30,weight:.medium)).foregroundStyle(Color.accentColor)
            VStack(alignment:.leading,spacing:3){Text("Radiaal").font(.system(size:26,weight:.semibold));if let owner=shortcutConflict{Label("Trigger blocked by \(owner)",systemImage:"exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).lineLimit(1)}else{Text("Make every flick count.").font(.subheadline).foregroundStyle(.secondary)}}
            Spacer()
            Toggle("Enabled",isOn:setting(\.enabled)).toggleStyle(.switch).controlSize(.small)
            Button("Preview",systemImage:"play.circle"){onPreview(fanParent)}.controlSize(.large).disabled(!config.enabled)
            Button{gear.toggle()} label:{Image(systemName:"gearshape").font(.system(size:18)).frame(width:22,height:22)}.help("Gesture and appearance settings").controlSize(.large).popover(isPresented:$gear,arrowEdge:.bottom){interaction.frame(width:420)}
        }.padding(.horizontal,23).padding(.vertical,17)
    }
    private var leftPane:some View {
        VStack(spacing:11){
            HStack(spacing:8){
                Menu {ForEach(config.profiles){p in Button{store.update{$0.activeProfileID=p.id};select(.root(0))} label:{if p.id==profile.id{Label(p.name,systemImage:"checkmark")}else{Text(p.name)}}};Divider();Button("New profile"){addProfile(false)};Button("Duplicate profile"){addProfile(true)};Button("Delete profile",role:.destructive){confirmDelete=true}.disabled(config.profiles.count<=1)} label:{Label(profile.name,systemImage:"square.stack").lineLimit(1)}.menuStyle(.borderlessButton).frame(maxWidth:175,alignment:.leading)
                Spacer();Text("Slots").font(.caption).foregroundStyle(.secondary)
                Picker("Slots",selection:Binding(get:{profile.slotCount},set:{n in store.update{c in c.profiles[c.activeIndex].slotCount=n};select(.root(0))})){ForEach([4,6,8],id:\.self){Text("\($0)").tag($0)}}.labelsHidden().pickerStyle(.segmented).frame(width:104)
            }
            ZStack{
                RoundedRectangle(cornerRadius:20).fill(Color.primary.opacity(0.055))
                RadialWheelEditor(profile:profile,selected:selected,fanParent:fanParent,outerEnabled:config.allowsSecondLayer,trigger:config.trigger.label,labels:config.showLabels,select:select,receive:receive).padding(10)
            }.overlay(alignment:.topLeading){Text("LIVE LAYOUT").font(.system(size:10,weight:.semibold)).tracking(1).foregroundStyle(.secondary).padding(13).allowsHitTesting(false)}
            .overlay(alignment:.bottomTrailing){Text(config.allowsSecondLayer ? "Hold longer for outer ring":"Outer ring off").font(.caption2).foregroundStyle(.secondary).padding(13).allowsHitTesting(false)}
            .overlay(alignment:.bottomLeading){if fanParent != nil{Button("Outer ring"){fanParent=nil;select(.outer(0))}.buttonStyle(.borderless).font(.caption).padding(13)}}
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            selectedCard
        }.padding(17).frame(maxHeight:.infinity)
    }
    private var selectedCard:some View {
        HStack(spacing:10){
            RadialEditorIcon(item:slot,size:28)
            VStack(alignment:.leading,spacing:3){Text("\(selected.label) · \(slot.displayTitle)").font(.subheadline.weight(.semibold)).lineLimit(1);Text(slot.kind == .empty ? "Click an item to add it":"Drag any item here to replace it").font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
            Spacer(minLength:5)
            Button{editDetails.toggle()} label:{Image(systemName:"pencil")}.buttonStyle(.borderless).help("Edit selected slot").disabled(slot.kind == .empty).popover(isPresented:$editDetails,arrowEdge:.top){details.frame(width:300)}
            Button{let address=selected;store.update{c in c.profiles[c.activeIndex].edit(address){$0.setKind(.empty)}};select(address)}label:{Image(systemName:"trash")}.buttonStyle(.borderless).help("Clear selected slot").disabled(slot.kind == .empty)
        }.padding(11).background(tileBackground,in:RoundedRectangle(cornerRadius:11)).overlay(RoundedRectangle(cornerRadius:11).stroke(hairline)).onDrop(of:[UTType.fileURL,UTType.plainText],isTargeted:nil){receive($0,selected)}
    }
    private var libraryPane:some View {
        let visibleItems=filtered
        return VStack(alignment:.leading,spacing:11){
            HStack{VStack(alignment:.leading,spacing:3){Text("Add to your wheel").font(.system(size:17,weight:.semibold));Text("Drag to any slot, or click to assign.").font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"circle.grid.2x2").foregroundStyle(.secondary)}
            HStack(spacing:8){Image(systemName:"magnifyingglass").foregroundStyle(.secondary);TextField(tab == .apps ? "Search apps by name…" : "Search \(tab.rawValue.lowercased())…",text:$query).textFieldStyle(.plain).accessibilityLabel("Search \(tab.rawValue)");if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain)}}.padding(10).background(tileBackground,in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(hairline))
            Picker("Library",selection:$tab){ForEach(RadialLibraryTab.allCases){Text($0.rawValue).tag($0)}}.labelsHidden().pickerStyle(.segmented)
            if tab == .actions {
                HStack(spacing:6){
                    Button("All actions"){windowOnly=false}.buttonStyle(.bordered).tint(windowOnly ? nil:Color.accentColor)
                    Button("Window Snapping",systemImage:"rectangle.split.2x1"){windowOnly=true;refreshWindowActions()}.buttonStyle(.bordered).tint(windowOnly ? Color.accentColor:nil)
                }.controlSize(.small)
            }
            if tab == .apps {
                HStack{
                    Toggle("Quick Edit",isOn:$multiEdit).toggleStyle(.switch).controlSize(.small).onChange(of:multiEdit){_,v in if !v{selectedApps=[]}}
                    Spacer()
                    if multiEdit{Button("Add \(selectedApps.count)") {assignBatch(library.apps.filter{selectedApps.contains($0.id)},to:selected);selectedApps=[]}.disabled(selectedApps.isEmpty).buttonStyle(.borderedProminent)}
                }
                if multiEdit{Text("Select multiple apps, then drag or add to the selected ring. Additional apps use empty slots only.").font(.caption2).foregroundStyle(.secondary)}
            }
            if tab == .shortcuts{
                VStack(alignment:.leading,spacing:6){
                    Label("Automations from Apple's Shortcuts app",systemImage:"bolt.fill").font(.caption.weight(.semibold))
                    Text("Create an automation in Shortcuts, then assign it here. Choosing its slot in the Radiaal wheel runs it once. These are not keyboard shortcuts. Adding or previewing a slot never runs it.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    HStack {Text(shortcutsLoading ? "Loading your automations…" : shortcutsFailed ? "Couldn't read Apple Shortcuts." : "\(shortcutItems.count) saved automations").font(.caption2).foregroundStyle(.secondary);Spacer();Button("Open Shortcuts"){openAppleShortcuts()}.controlSize(.small);Button("Refresh"){loadShortcuts()}.disabled(shortcutsLoading).controlSize(.small)}
                }
            }
            if let batchStatus{Text(batchStatus).font(.caption).foregroundStyle(.secondary)}
            Text((tab == .actions && windowOnly ? "WINDOW SNAPPING":tab.rawValue.uppercased())).font(.system(size:10,weight:.semibold)).tracking(0.8).foregroundStyle(.secondary)
            ScrollView{
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:3),spacing:8){
                    ForEach(Array(visibleItems.enumerated()),id:\.offset){_,item in
                        Button{if multiEdit && tab == .apps {if !selectedApps.insert(item.id).inserted{selectedApps.remove(item.id)}}else{assign(item,to:selected)}} label:{VStack(spacing:5){RadialEditorIcon(item:item,size:36);Text(item.displayTitle).font(.system(size:11)).lineLimit(2).multilineTextAlignment(.center).truncationMode(.tail).frame(height:28)}.frame(maxWidth:.infinity).frame(height:80).background(selectedApps.contains(item.id) ? Color.accentColor.opacity(0.18):tileBackground,in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(selectedApps.contains(item.id) ? Color.accentColor:hairline))}.buttonStyle(.plain).help(item.displayTitle).onDrag{
                            let batch=multiEdit && selectedApps.contains(item.id) ? Array(library.apps.filter{selectedApps.contains($0.id)}.prefix(8)):[item]
                            return NSItemProvider(object:(batch.count>1 ? RadialEditorDrag(items:batch).text:RadialEditorDrag(item:item).text) as NSString)
                        }.disabled(item.kind == .submenu && (!selected.mayContainSubmenu || !config.allowsSecondLayer))
                    }
                }.padding(1)
                if visibleItems.isEmpty {VStack(spacing:6){Image(systemName:tab == .apps && library.loading || tab == .shortcuts && shortcutsLoading ? "hourglass":"magnifyingglass").font(.title2).foregroundStyle(.secondary);Text(libraryEmptyMessage).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)}.frame(maxWidth:.infinity,minHeight:120)}
            }.frame(maxHeight:.infinity)
            if tab != .actions && tab != .shortcuts {Button{if tab == .apps{showAppPicker=true;library.load()}else{chooseFile(kind:tab == .folders ? .folder:.file)}}label:{HStack{Image(systemName:"folder.badge.plus");Text(tab == .apps ? "Choose apps…":tab == .folders ? "Browse other folders…":"Browse other files…").font(.caption.weight(.medium));Spacer();Image(systemName:"chevron.right").font(.caption)}}.buttonStyle(.plain).padding(11).background(tileBackground,in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(hairline))}
            Divider()
            HStack{Image(systemName:"circle.dotted").foregroundStyle(Color.accentColor);Text("Outer ring").font(.subheadline.weight(.medium));Spacer();Toggle("Outer ring",isOn:outerEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)}.padding(.vertical,3)
        }.padding(20)
    }
    private var libraryEmptyMessage:String{
        if tab == .apps && library.loading{return "Loading installed apps…"}
        if tab == .shortcuts{
            if shortcutsLoading{return "Loading Apple Shortcuts…"}
            if shortcutsFailed{return "Open Shortcuts and refresh when you're ready."}
            if shortcutItems.isEmpty{return "No saved automations. Create one in the Shortcuts app, then refresh."}
        }
        if tab == .files && query.isEmpty{return "Browse or drop a file to add it to your wheel."}
        return "No matching items"
    }
    private func openAppleShortcuts(){
        if let app=NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.shortcuts"){
            NSWorkspace.shared.openApplication(at:app,configuration:.init()){_,_ in}
        }
    }
    private var allAssigned:[RadialSlot]{config.profiles.flatMap{$0.slots + $0.secondRing + $0.slots.flatMap(\.children)}}
    private var filtered:[RadialSlot]{
        let base:[RadialSlot]
        switch tab {
        case .apps:base=library.apps
        case .shortcuts:base=shortcutItems
        case .files:base=allAssigned.filter{$0.kind == .file && $0.canRun}
        case .folders:
            base=["Desktop","Documents","Downloads","Movies","Music","Pictures"].map{RadialSlot(title:$0,kind:.folder,symbol:"folder",target:NSHomeDirectory()+"/"+$0)}+allAssigned.filter{$0.kind == .folder && $0.canRun}
        case .actions:
            let snap=windowActions.map(\.slot)
            let general=RadialSystemAction.allCases.map(\.slot)+[RadialSlot(title:"Website",kind:.website,symbol:"link"),RadialSlot(title:"Apple Shortcut (by name)",kind:.shortcut,symbol:"bolt"),RadialSlot(title:"Second layer",kind:.submenu,symbol:"circle.grid.2x2",children:(0..<4).map{_ in RadialSlot()})]
            base=windowOnly ? snap:general+snap
        }
        var seen=Set<String>();return base.filter{item in seen.insert(item.kind.rawValue+"|"+item.target+"|"+(item.bundleID ?? "")+"|"+(item.target.isEmpty ? item.title:"")).inserted && item.matchesLibrarySearch(query)}
    }
    private func refreshWindowActions(){let catalog=RadialWindowAction.catalog(windowActionCatalog());if catalog != windowActions{windowActions=catalog}}
    private func refreshShortcutConflict(){shortcutConflict=config.enabled ? config.trigger.modifierChord.flatMap{MendShortcutRegistry.shared.conflict(owner:.radiaal,chord:$0)?.displayName}:nil}
    private var interaction:some View {
        VStack(alignment:.leading,spacing:14){
            Text("Gesture & appearance").font(.headline)
            Picker("Open with",selection:setting(\.trigger)){ForEach(RadialTrigger.allCases){Text($0.label).tag($0)}}
            if let owner=shortcutConflict{Label("This modifier hold belongs to \(owner). Choose another trigger; your saved layout is unchanged.",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
            Picker("Choose action",selection:setting(\.selectionMode)){ForEach(RadialSelectionMode.allCases){Text($0.label).tag($0)}}.pickerStyle(.segmented)
            Text("Hold, flick, release. A longer hold unlocks the outer ring; return to center to cancel.").font(.caption).foregroundStyle(.secondary)
            HStack{Text("Show after");Slider(value:setting(\.delay),in:0.12...1,step:0.02);Text(String(format:"%.2f s",config.delay)).monospacedDigit().frame(width:56)}
            HStack{Text("Outer hold");Slider(value:setting(\.submenuDelay),in:0.2...1.2,step:0.05);Text(String(format:"%.2f s",config.submenuDelay)).monospacedDigit().frame(width:56)}.disabled(!config.allowsSecondLayer)
            Divider();Toggle("Show labels",isOn:setting(\.showLabels));HStack{Text("Glass opacity");Slider(value:setting(\.opacity),in:0.15...0.9);Text("\(Int(config.opacity*100))%").monospacedDigit().frame(width:42)}
            TextField("Profile name",text:Binding(get:{profile.name},set:{v in store.update{c in c.profiles[c.activeIndex].name=v}}))
            Button("Reset this layout",role:.destructive){gear=false;confirmReset=true}.buttonStyle(.borderless)
        }.padding(18)
    }
    private var details:some View {
        VStack(alignment:.leading,spacing:12){Text(selected.label).font(.headline);TextField("Display name",text:editField(\.title))
            switch slot.kind {
            case .website:TextField("https://example.com",text:editField(\.target));Text("Use a valid HTTPS or HTTP link.").font(.caption).foregroundStyle(.secondary)
            case .shortcut:TextField("Exact Shortcut name",text:editField(\.target));Text("Enter the name of an automation in Apple's Shortcuts app. It runs only when you activate this wheel slot, not when you edit or preview it.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            case .system:Picker("Action",selection:Binding(get:{slot.target},set:{target in if let action=RadialSystemAction(rawValue:target){assign(action.slot,to:selected)}})){ForEach(RadialSystemAction.allCases){Text($0.rawValue).tag($0.rawValue)}}
            case .windowSnap:
                Picker("Window action",selection:Binding(get:{slot.target},set:{target in
                    guard let chosen=windowActions.first(where:{$0.id==target})else{return};assign(chosen.slot,to:selected)
                })){
                    if !windowActions.contains(where:{$0.id==slot.target}){Text("Unavailable zone").tag(slot.target)}
                    ForEach(windowActions){Text($0.title).tag($0.id)}
                }
                Text("Applies to the focused window when you choose this Radiaal slot.").font(.caption).foregroundStyle(.secondary)
                if !windowActions.contains(where:{$0.id==slot.target}){Label("This zone no longer exists. Choose another action.",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)}
            case .app,.file,.folder:Text(slot.target.isEmpty ? slot.bundleID ?? "":slot.target).font(.caption).lineLimit(3).truncationMode(.middle).foregroundStyle(.secondary)
            default:EmptyView()
            }
            if !slot.canRun && [.website,.shortcut].contains(slot.kind){Label("Enter a target before using this action",systemImage:"info.circle").font(.caption).foregroundStyle(.secondary)}
            Button("Done"){editDetails=false}.keyboardShortcut(.defaultAction)
        }.padding(17)
    }
    private func addProfile(_ duplicate:Bool){store.update{c in var p=duplicate ? c.active:RadialConfiguration.defaults().active;p.id=UUID();p.name=duplicate ? c.active.name+" copy":"Profile \(c.profiles.count+1)";c.profiles.append(p);c.activeProfileID=p.id};select(.root(0))}
    private func assign(_ item:RadialSlot,to address:RadialEditorAddress){
        guard address.mayContainSubmenu || item.kind != .submenu,config.allowsSecondLayer || item.kind != .submenu else{return}
        if item.kind == .windowSnap && !windowActions.contains(where:{$0.id==item.target}){return}
        store.update{c in _=c.profiles[c.activeIndex].put(item,at:address)};select(address)
        if [.website,.shortcut].contains(item.kind) && !item.canRun{editDetails=true}
    }
    private func assignBatch(_ items:[RadialSlot],to address:RadialEditorAddress){
        guard !items.isEmpty else{return}
        var assigned=0
        store.update{c in assigned=c.profiles[c.activeIndex].putBatch(items,startingAt:address)}
        select(address);batchStatus=assigned<items.count ? "Added \(assigned) of \(items.count). Clear slots to add the rest.":"Added \(assigned) item\(assigned == 1 ? "" : "s")."
    }
    private func loadShortcuts(){
        guard !shortcutsLoading else{return};shortcutsLoading=true;shortcutsFailed=false
        DispatchQueue.global(qos:.utility).async {
            let task=Process(),pipe=Pipe()
            task.executableURL=URL(fileURLWithPath:"/usr/bin/shortcuts");task.arguments=["list"];task.standardOutput=pipe;task.standardError=FileHandle.nullDevice
            var names:[String]=[],succeeded=false
            if (try? task.run()) != nil {
                DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+6){if task.isRunning{task.terminate()}}
                let data=pipe.fileHandleForReading.readDataToEndOfFile();task.waitUntilExit()
                if task.terminationStatus==0 {
                    succeeded=true;names=(String(data:data,encoding:.utf8) ?? "").split(whereSeparator:{ $0.isNewline }).map(String.init).filter{!$0.isEmpty}
                }
            }
            let items=names.prefix(500).map{RadialSlot(title:$0,kind:.shortcut,symbol:"bolt",target:$0)}
            let failed = !succeeded
            DispatchQueue.main.async{if !failed{shortcutItems=items};shortcutsFailed=failed;shortcutsLoading=false;didLoadShortcuts=true}
        }
    }
    private func chooseFile(kind:RadialKind){
        let panel=NSOpenPanel();panel.canChooseFiles=kind != .folder;panel.canChooseDirectories=kind == .folder;panel.allowsMultipleSelection=true
        if kind == .app {panel.allowedContentTypes=[.applicationBundle];panel.directoryURL=URL(fileURLWithPath:"/Applications")}
        let address=selected,id=profile.id
        MendNativePicker.present(panel){result in guard result == .OK,store.configuration.activeProfileID==id else{return};assignURLs(panel.urls,address:address,profileID:id)}
    }
    private func assignURLs(_ urls:[URL],address:RadialEditorAddress,profileID:UUID){
        let files=Array(urls.filter(\.isFileURL).prefix(8))
        guard !files.isEmpty else{return}
        DispatchQueue.global(qos:.userInitiated).async {
            let items=files.map{url in
                let app=url.pathExtension.lowercased()=="app",dir=(try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) ?? false,bundle=app ? Bundle(url:url):nil
                let kind:RadialKind=app ? .app:(dir ? .folder:.file)
                let name=app ? ((bundle?.object(forInfoDictionaryKey:"CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent):url.lastPathComponent
                return RadialSlot(title:name,kind:kind,symbol:kind.symbol,target:url.path,bundleID:bundle?.bundleIdentifier)
            }
            DispatchQueue.main.async{guard store.configuration.activeProfileID==profileID else{return};assignBatch(items,to:address)}
        }
    }
    private func receive(_ providers:[NSItemProvider],_ address:RadialEditorAddress)->Bool{
        let id=profile.id
        let files=Array(providers.filter{$0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)}.prefix(8))
        if !files.isEmpty{
            let batch=RadialDropBatch(count:files.count)
            for (index,provider) in files.enumerated(){provider.loadItem(forTypeIdentifier:UTType.fileURL.identifier,options:nil){item,_ in
                let url=(item as? URL) ?? (item as? Data).flatMap{URL(dataRepresentation:$0,relativeTo:nil)} ?? (item as? String).flatMap(URL.init(string:))
                if let resolved=batch.finish(index,url){DispatchQueue.main.async{assignURLs(resolved,address:address,profileID:id)}}
            }}
            return true
        }
        if let p=providers.first(where:{$0.canLoadObject(ofClass:NSString.self)}){_=p.loadObject(ofClass:NSString.self){str,_ in guard let value=str as? String,let payload=RadialEditorDrag.parse(value) else{return};DispatchQueue.main.async{guard store.configuration.activeProfileID==id else{return};if let items=payload.items{assignBatch(items,to:address)}else if let item=payload.item{assign(item,to:address)}else if payload.profileID==id,let from=payload.address{store.update{c in _=c.profiles[c.activeIndex].swapEditorSlots(from,address)};select(address)}}};return true}
        return false
    }

}

/// Explicit searchable picker for users who prefer a list to the wheel grid.
/// It observes the same cache and never scans on each query keystroke.
private struct RadiaalApplicationPicker:View {
    @ObservedObject var library:RadialAppLibrary
    let onChoose:([RadialSlot])->Void
    let onBrowse:()->Void
    let onCancel:()->Void
    @State private var query=""
    @State private var selection=Set<UUID>()
    @FocusState private var searchFocused:Bool
    private var filtered:[RadialSlot]{library.apps.filter{$0.matchesLibrarySearch(query)}}
    var body:some View {
        let matching=filtered
        VStack(alignment:.leading,spacing:12){
            HStack {Label("Choose apps",systemImage:"app.dashed").font(.title2.weight(.semibold));Spacer();Text("\(selection.count) selected").font(.caption).foregroundStyle(.secondary)}
            Text("Select apps from the installed application index, or browse Finder for a different location.").font(.caption).foregroundStyle(.secondary)
            HStack(spacing:8) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search installed apps…",text:$query).textFieldStyle(.plain).focused($searchFocused).accessibilityLabel("Search installed apps")
                if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}.buttonStyle(.plain).help("Clear search")}
            }.padding(9).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9))
            if matching.isEmpty {
                VStack(spacing:5){Image(systemName:library.loading ? "hourglass":"magnifyingglass").font(.title3);Text(library.loading ? "Loading installed apps…":"No matching apps")}.foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)
            }else{
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3){
                        ForEach(matching){app in
                            Button{
                                if !selection.insert(app.id).inserted{selection.remove(app.id)}
                            }label:{
                                HStack(spacing:10){RadialEditorIcon(item:app,size:25);VStack(alignment:.leading){Text(app.displayTitle).foregroundStyle(.primary);Text(app.bundleID ?? URL(fileURLWithPath:app.target).lastPathComponent).font(.caption2).foregroundStyle(.secondary).lineLimit(1)};Spacer();Image(systemName:selection.contains(app.id) ? "checkmark.circle.fill":"circle").foregroundStyle(selection.contains(app.id) ? Color.accentColor:Color.secondary)}
                                    .padding(6).contentShape(Rectangle()).background(selection.contains(app.id) ? Color.accentColor.opacity(0.10):Color.clear,in:RoundedRectangle(cornerRadius:6))
                            }.buttonStyle(.plain).disabled(selection.count>=8 && !selection.contains(app.id))
                        }
                    }
                }
            }
            Divider()
            HStack{
                Button("Browse Finder…",systemImage:"folder"){onBrowse()}
                Spacer()
                Button("Cancel"){onCancel()}.keyboardShortcut(.cancelAction)
                Button(selection.count<=1 ? "Add app":"Add \(selection.count) apps"){onChoose(library.apps.filter{selection.contains($0.id)})}.disabled(selection.isEmpty).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width:480,height:480)
         .onAppear{searchFocused=true}
    }
}

/// Finder's provider callbacks can arrive out of order or on different queues.
private final class RadialDropBatch {
    private let lock=NSLock();private var results:[URL?];private var remaining:Int
    init(count:Int){results=Array(repeating:nil,count:count);remaining=count}
    func finish(_ index:Int,_ url:URL?)->[URL]? {
        lock.lock();defer{lock.unlock()}
        guard remaining>0,results.indices.contains(index) else{return nil}
        results[index]=url;remaining-=1
        return remaining == 0 ? results.compactMap{$0}:nil
    }
}
private struct RadialEditorIcon:View {
    let item:RadialSlot;let size:CGFloat
    @ObservedObject private var icons=RadialIconCache.shared
    var body:some View{Group{if let icon=RadialRuntime.icon(item){Image(nsImage:icon).resizable().scaledToFit()}else{Image(systemName:item.symbol).font(.system(size:size*0.60,weight:.medium)).foregroundStyle(item.kind == .empty ? Color.secondary:Color.primary)}}.frame(width:size,height:size)}
}
private struct RadialEditorSector:Shape {
    let index:Int;let count:Int;let fan:Bool;let parent:Int?
    func path(in rect:CGRect)->Path {
        let diameter=min(rect.width,rect.height),c=CGPoint(x:rect.midX,y:rect.midY)
        let outer=diameter*(fan ? RadialEditorGeometry.outerEnd:RadialEditorGeometry.rootOuter),inner=diameter*(fan ? RadialEditorGeometry.outerStart:RadialEditorGeometry.rootInner)
        let a=(fan ? RadialFanGeometry.angle(parent:parent,count:count,child:index):RadialGeometry.angle(index:index,count:count))-Double.pi/2
        let step=fan ? RadialFanGeometry.span/4:RadialGeometry.span/Double(count)
        let lo=a-step/2+0.026,hi=a+step/2-0.026
        func p(_ r:CGFloat,_ t:Double)->CGPoint{CGPoint(x:c.x+r*cos(t),y:c.y+r*sin(t))}
        var path=Path();path.move(to:p(inner,lo));path.addLine(to:p(outer,lo));path.addArc(center:c,radius:outer,startAngle:.radians(lo),endAngle:.radians(hi),clockwise:false);path.addLine(to:p(inner,hi));path.addArc(center:c,radius:inner,startAngle:.radians(hi),endAngle:.radians(lo),clockwise:true);path.closeSubpath();return path
    }
}
private struct RadialWheelEditor:View {
    let profile:RadialProfile;let selected:RadialEditorAddress;let fanParent:Int?;let outerEnabled:Bool;let trigger:String;let labels:Bool
    let select:(RadialEditorAddress)->Void;let receive:([NSItemProvider],RadialEditorAddress)->Bool
    private var addresses:[RadialEditorAddress]{profile.visibleSlots.indices.map{.root($0)}+(outerEnabled ? (0..<4).map{i in fanParent.map{.submenu($0,i)} ?? .outer(i)}:[])}
    private func isFan(_ address:RadialEditorAddress)->Bool{!address.mayContainSubmenu}
    private func index(_ address:RadialEditorAddress)->Int{switch address{case .root(let i),.outer(let i),.submenu(_,let i):return i}}
    private func hit(_ p:CGPoint,size:CGSize)->RadialEditorAddress?{RadialEditorGeometry.address(dx:Double(p.x-size.width/2),dy:Double(size.height/2-p.y),diameter:Double(min(size.width,size.height)),count:profile.slotCount,outerEnabled:outerEnabled,parent:fanParent)}
    var body:some View {
        GeometryReader{g in
            let diameter=min(g.size.width,g.size.height)
            ZStack{
                Circle().strokeBorder(Color.primary.opacity(0.10),style:StrokeStyle(lineWidth:1,dash:[3,5])).frame(width:diameter*0.97,height:diameter*0.97).allowsHitTesting(false)
                ForEach(addresses,id:\.self){address in
                    let shape=RadialEditorSector(index:index(address),count:profile.slotCount,fan:isFan(address),parent:fanParent)
                    shape.fill(selected==address ? Color.accentColor.opacity(0.18):Color(nsColor:.controlBackgroundColor).opacity(isFan(address) ? 0.72:1)).overlay(shape.stroke(selected==address ? Color.accentColor:Color.primary.opacity(0.09),lineWidth:selected==address ? 1.8:0.8)).allowsHitTesting(false)
                }
                Color.clear.contentShape(Rectangle()).onTapGesture(coordinateSpace:.local){p in if let address=hit(p,size:g.size){select(address)}}
                ForEach(addresses,id:\.self){address in
                    let fan=isFan(address),i=index(address),a=fan ? RadialFanGeometry.angle(parent:fanParent,count:profile.slotCount,child:i):RadialGeometry.angle(index:i,count:profile.slotCount)
                    let radius=diameter*(fan ? 0.428:0.272),item=profile.editorSlot(address) ?? RadialSlot()
                    Button{select(address)}label:{VStack(spacing:3){RadialEditorIcon(item:item,size:fan ? 28:(profile.slotCount==8 ? 35:42));if labels && !fan{Text(item.displayTitle).font(.system(size:9)).lineLimit(1).frame(width:62)}}.frame(width:fan ? 38:64,height:fan ? 38:60).contentShape(Rectangle())}.buttonStyle(.plain).help("\(address.label) · \(item.displayTitle)").accessibilityLabel("\(address.label), \(item.displayTitle)").onDrag{NSItemProvider(object:RadialEditorDrag(profileID:profile.id,address:address).text as NSString)}.position(x:g.size.width/2+radius*sin(a),y:g.size.height/2-radius*cos(a))
                }
                VStack(spacing:5){Image(systemName:"cursorarrow.motionlines").font(.system(size:21)).foregroundStyle(.secondary);Text(trigger).font(.system(size:17,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.5);Text("Hold & flick").font(.caption2).foregroundStyle(.secondary)}.frame(width:diameter*0.27).allowsHitTesting(false)
            }.onDrop(of:[UTType.fileURL,UTType.plainText],delegate:RadialWheelDropDelegate(hit:{hit($0,size:g.size)},receive:receive))
        }
    }
}
private struct RadialWheelDropDelegate:DropDelegate {
    let hit:(CGPoint)->RadialEditorAddress?;let receive:([NSItemProvider],RadialEditorAddress)->Bool
    func validateDrop(info:DropInfo)->Bool{info.hasItemsConforming(to:[UTType.fileURL,UTType.plainText])}
    func dropUpdated(info:DropInfo)->DropProposal?{DropProposal(operation:hit(info.location) == nil ? .forbidden:.copy)}
    func performDrop(info:DropInfo)->Bool{guard let address=hit(info.location) else{return false};return receive(info.itemProviders(for:[UTType.fileURL,UTType.plainText]),address)}
}
