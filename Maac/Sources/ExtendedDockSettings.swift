import SwiftUI
import AppKit
struct ExtendedDockSettings:View {
    @State var options:ExtendedDockOptions
    @State private var previewHover:CGPoint?
    @State private var showQuickAdd=false
    @State private var search=""
    @State private var candidateApps:[String]=[]
    @State private var editMessage:String?
    @State private var advancedExpanded=false
    let displays:[(UInt32,String)]
    let onChange:(ExtendedDockOptions)->Void
    let add:(@escaping ([String])->Void)->Void
    let eligible:([String])->[String]
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16){
                HStack{VStack(alignment:.leading,spacing:4){Text("Extended Dock").font(.title2.bold());Text("A second Dock, without replacing Apple’s.").foregroundStyle(.secondary)};Spacer();Toggle("Enabled",isOn:$options.enabled).toggleStyle(.switch).labelsHidden()}
                VStack(spacing:4) {
                    visualPreview
                    Text("Hover to preview magnification or drop apps and folders here.").font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical,4)
                    .dropDestination(for:URL.self){urls,_ in
                        let paths=urls.filter(\.isFileURL).map(\.path);guard !paths.isEmpty else{return false}
                        appendPaths(paths);return true
                    }
                pinnedItems
                GroupBox("Position") {VStack(alignment:.leading,spacing:12){Picker("Placement",selection:$options.position){ForEach(ExtendedDockPosition.allCases){Text($0.label).tag($0)}};Picker("Display",selection:$options.selectedDisplay){Text("Follow Apple Dock").tag(UInt32(0));ForEach(displays,id:\.0){d in Text(d.1).tag(d.0)}};Toggle("Automatically hide on desktop",isOn:$options.autoHide);Text("In fullscreen, Extended Dock always hides until you move the pointer to its screen edge.").font(.caption).foregroundStyle(.secondary);Text("Follow Apple Dock stays on its monitor, even when you focus another display. Choose a specific display to pin it there.").font(.caption).foregroundStyle(.secondary)}.padding(9)}
                fitSettings
                DisclosureGroup("Advanced appearance",isExpanded:$advancedExpanded){
                    VStack(alignment:.leading,spacing:12){
                        GroupBox("Appearance") {VStack(alignment:.leading,spacing:10){Toggle("Match Apple Dock icon size",isOn:$options.matchNativeSize);Toggle("Follow Apple Dock position, magnification & auto-hide",isOn:Binding(get:{options.matchNativeBehavior ?? false},set:{options.matchNativeBehavior=$0}));slider("Icon size",$options.iconSize,26...72,"pt").disabled(options.matchNativeSize);slider("Spacing",$options.spacing,0...16,"pt");slider("Corner radius",$options.cornerRadius,4...30,"pt");HStack{Text("Opacity");Slider(value:$options.opacity,in:0.35...1);Text("\(Int(options.opacity*100))%").monospacedDigit().frame(width:45)};Toggle("Show running app indicators",isOn:$options.indicators)}.padding(9)}
                        magnificationSettings
                    }.padding(.top,8)
                }
                HStack{Text("Changes appear immediately when enabled.").font(.caption).foregroundStyle(.secondary);Spacer();Button("Reset appearance"){let d=ExtendedDockOptions();options.iconSize=d.iconSize;options.spacing=d.spacing;options.cornerRadius=d.cornerRadius;options.opacity=d.opacity;options.matchNativeSize=d.matchNativeSize;options.indicators=d.indicators;options.magnificationEnabled=d.magnificationEnabled;options.magnificationScale=d.magnificationScale}}
            }.padding(24)
        }.frame(minWidth:530,minHeight:620).onChange(of:options){_,v in onChange(v)}
    }
    private var pinnedItems:some View {
        GroupBox {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Text("Pinned apps and folders").font(.headline)
                    Text("\(options.paths.count)/15").monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {search="";showQuickAdd=true;loadCandidates()} label:{Label("Add app",systemImage:"plus")}
                        .buttonStyle(.borderedProminent).disabled(options.paths.count>=15)
                        .popover(isPresented:$showQuickAdd,arrowEdge:.bottom){quickAddView}
                    Button("Browse…"){add{paths in appendPaths(paths)}}.disabled(options.paths.count>=15)
                }
                if options.paths.isEmpty {
                    Text("Add your favourite apps or folders. Use Browse for a file or folder not listed.")
                        .font(.caption).foregroundStyle(.secondary)
                }else{
                    ForEach(Array(options.paths.enumerated()),id:\.element){i,path in
                        HStack(spacing:9){
                            Image(nsImage:ExtendedDockItemCache.shared.icon(path)).resizable().frame(width:26,height:26)
                            Text(ExtendedDockItemCache.shared.name(path)).lineLimit(1)
                            Spacer()
                            Button{options.paths.swapAt(i,i-1)}label:{Image(systemName:"chevron.up")}.disabled(i==0).help("Move earlier")
                            Button{options.paths.swapAt(i,i+1)}label:{Image(systemName:"chevron.down")}.disabled(i==options.paths.count-1).help("Move later")
                            Button{options.paths.remove(at:i)}label:{Image(systemName:"minus.circle")}.help("Remove")
                        }.buttonStyle(.borderless).padding(.vertical,2)
                            .contentShape(Rectangle()).draggable(path)
                            .dropDestination(for:String.self){items,_ in
                                guard let source=items.first,options.paths.contains(source) else{return false}
                                options.paths=ExtendedDockPinEdit.move(source,before:path,in:options.paths);return true
                            }
                    }
                }
                if let editMessage{Text(editMessage).font(.caption).foregroundStyle(.secondary)}
                Text("Drag rows to reorder. Apps already in Apple's Dock and duplicates are skipped.").font(.caption).foregroundStyle(.secondary)
            }.padding(9)
        }
    }
    private func appendPaths(_ paths:[String]){
        let before=options.paths.count
        options.paths=ExtendedDockPinEdit.append(paths,to:options.paths,eligible:eligible)
        let added=options.paths.count-before
        editMessage=added==0 ? "Already pinned, in Apple Dock, or no available slot.":"Added \(added) item\(added == 1 ? "":"s")."
    }
    private func loadCandidates(){
        guard candidateApps.isEmpty else{return}
        // Only enumerate direct application folders once. No icon generation
        // and no deep scan of app bundles, so this picker opens instantly.
        let dirs=["/Applications","/System/Applications","/System/Applications/Utilities",FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var found=Set<String>()
        for dir in dirs {
            for name in (try? FileManager.default.contentsOfDirectory(atPath:dir)) ?? [] where name.hasSuffix(".app") {
                found.insert(URL(fileURLWithPath:dir).appendingPathComponent(name).path)
            }
        }
        candidateApps=found.sorted{URL(fileURLWithPath:$0).lastPathComponent.localizedStandardCompare(URL(fileURLWithPath:$1).lastPathComponent) == .orderedAscending}
    }
    private var quickAddView:some View{
        VStack(alignment:.leading,spacing:10){
            Text("Quick add").font(.headline)
            TextField("Search applications",text:$search).textFieldStyle(.roundedBorder)
            ScrollView{
                LazyVStack(alignment:.leading,spacing:4){
                    ForEach(candidateApps.filter{path in !options.paths.contains(path) && (search.isEmpty || URL(fileURLWithPath:path).lastPathComponent.localizedCaseInsensitiveContains(search))},id:\.self){path in
                        Button{
                            appendPaths([path])
                            if options.paths.contains(path){showQuickAdd=false}
                        }label:{HStack{Text(URL(fileURLWithPath:path).deletingPathExtension().lastPathComponent).lineLimit(1);Spacer();Image(systemName:"plus.circle").foregroundStyle(.secondary)}.contentShape(Rectangle())}
                        .buttonStyle(.plain).padding(6)
                    }
                }
            }.frame(height:230)
            if let editMessage{Text(editMessage).font(.caption).foregroundStyle(.secondary)}
            Button("Browse files or folders…"){showQuickAdd=false;add{paths in appendPaths(paths)}}
        }.padding(14).frame(width:310)
    }
    private var fitSettings:some View{
        GroupBox("When apps don't fit"){
            VStack(alignment:.leading,spacing:8){
                Picker("Fit mode",selection:Binding(get:{options.fitMode ?? .adaptive},set:{options.fitMode=$0})){
                    ForEach(ExtendedDockFitMode.allCases){mode in Text(mode.label).tag(mode)}
                }.pickerStyle(.segmented).labelsHidden()
                Text((options.fitMode ?? .adaptive).detail).font(.caption).foregroundStyle(.secondary)
            }.padding(9)
        }
    }
    private var magnificationSettings:some View {
        GroupBox("Magnification"){
            VStack(alignment:.leading,spacing:10){
                Toggle("Magnify apps on hover",isOn:Binding(get:{options.magnificationEnabled ?? true},set:{options.magnificationEnabled=$0}))
                HStack{
                    Text("Maximum size")
                    Slider(value:Binding(get:{options.magnificationScale ?? 1.6},set:{options.magnificationScale=$0}),in:1.1...2,step:0.05)
                    Text("\(Int((options.magnificationScale ?? 1.6)*100))%").monospacedDigit().frame(width:48)
                }.disabled(!(options.magnificationEnabled ?? true))
                HStack {
                    Text("Presets").font(.caption).foregroundStyle(.secondary)
                    ForEach([1.25,1.5,1.75],id:\.self){amount in
                        Button("\(Int(amount*100))%"){options.magnificationScale=amount}
                            .buttonStyle(.bordered)
                            .tint(abs((options.magnificationScale ?? 1.6)-amount)<0.01 ? .accentColor:.secondary)
                    }
                }.disabled(!(options.magnificationEnabled ?? true))
            }.padding(9)
        }
    }
    private var visualPreview:some View {
        let items=Array(options.paths.prefix(5))
        return GeometryReader{proxy in
            let screen=CGRect(origin:.zero,size:proxy.size)
            let baseSize=min(CGFloat(options.iconSize),min(44,max(22,(proxy.size.width-44)/CGFloat(items.count+2))))
            let layout=ExtendedDockLayout(screen:screen,visible:screen,native:nil,position:.besideLeft,count:items.count,iconSize:baseSize,spacing:CGFloat(options.spacing))
            let point=previewHover.map{CGPoint(x:$0.x,y:proxy.size.height-$0.y)}
            let hover=point.flatMap{p in
                layout.frame.insetBy(dx:-12,dy:-32).contains(p) && (options.magnificationEnabled ?? true) ? p:nil
            }
            let geometry=layout.magnified(pointer:hover,maximum:CGFloat(options.magnificationScale ?? 1.6),native:nil)
            ZStack(alignment:.topLeading){
                if items.isEmpty{
                    Text("Add items to preview your Dock.").font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    RoundedRectangle(cornerRadius:CGFloat(options.cornerRadius))
                        .fill(.ultraThinMaterial.opacity(options.opacity))
                        .overlay(RoundedRectangle(cornerRadius:CGFloat(options.cornerRadius)).strokeBorder(.primary.opacity(0.15),lineWidth:1))
                        .frame(width:geometry.glass.width,height:geometry.glass.height)
                        .position(x:geometry.frame.minX+geometry.glass.midX,y:proxy.size.height-geometry.frame.minY-geometry.glass.midY)
                    ForEach(Array(items.enumerated()),id:\.element){i,path in
                        let rect=geometry.tiles[i]
                        Image(nsImage:ExtendedDockItemCache.shared.icon(path)).resizable().aspectRatio(contentMode:.fit)
                            .frame(width:rect.width,height:rect.height)
                            .position(x:geometry.frame.minX+rect.midX,y:proxy.size.height-geometry.frame.minY-rect.midY)
                        if options.indicators {
                            Circle().fill(Color.primary.opacity(0.65)).frame(width:3,height:3)
                                .position(x:geometry.frame.minX+rect.midX,y:proxy.size.height-geometry.frame.minY-5)
                        }
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .contentShape(Rectangle())
                .onContinuousHover{phase in
                    switch phase{
                    case .active(let location):previewHover=location
                    case .ended:previewHover=nil
                    }
                }
        }.frame(height:126).accessibilityLabel("Interactive Dock appearance preview")
    }
    private func slider(_ label:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ unit:String)->some View{HStack{Text(label);Slider(value:value,in:range,step:1);Text("\(Int(value.wrappedValue)) \(unit)").monospacedDigit().frame(width:55)}}
}
