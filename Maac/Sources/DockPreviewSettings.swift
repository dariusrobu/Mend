import SwiftUI
import AppKit
import ApplicationServices

struct DockPreviewSettings:View {
    @State var options:DockPreviewOptions
    let onChange:(DockPreviewOptions)->Void
    let preview:()->Void
    let requestAccessibility:()->Void
    let requestCapture:()->Void
    @State private var advancedExpanded=false
    @State private var access=DockPreviewAccessStatus(accessibility:AXIsProcessTrusted(),screenRecording:CGPreflightScreenCaptureAccess())
    var body:some View {
        ScrollView {
        VStack(alignment:.leading,spacing:18){
            HStack{
                VStack(alignment:.leading,spacing:4){
                    Text("Dock previews").font(.title2.weight(.semibold))
                    Text("Keep the native Dock. Make its window previews yours.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Preview new style",action:preview).buttonStyle(.borderedProminent)
            }
            Button(action:preview){inlinePreview}.buttonStyle(.plain).help("Open an interactive sample of the actual Dock window preview")
            GroupBox("Permissions") {
                VStack(alignment:.leading,spacing:10) {
                    HStack {
                        Image(systemName:access.canShowWindows ? "checkmark.circle.fill":"exclamationmark.triangle.fill")
                            .foregroundStyle(access.canShowWindows ? Color.green:Color.orange)
                        Text(access.canShowWindows ? "Accessibility enabled":"Accessibility required")
                        Spacer()
                        if !access.canShowWindows { Button("Enable Accessibility…") { requestAccessibility();refreshAccess() } }
                    }
                    Text(access.canShowWindows ? "Hover over an open app in the Apple Dock to see its windows." : "Enable Mend in System Settings → Privacy & Security → Accessibility. Dock hover cannot work without this permission; the sample preview does.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                    if !access.canShowWindows || !access.screenRecording {
                        VStack(alignment:.leading,spacing:4) {
                            Text("Authorize the currently running copy of Mend, not a different installed build. macOS may treat those copies separately.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            Text(Bundle.main.bundleURL.path).font(.caption2.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled).lineLimit(3)
                            Button("Reveal this Mend app in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                        }
                    }
                    HStack {
                        Image(systemName:access.screenRecording ? "checkmark.circle.fill":"info.circle")
                            .foregroundStyle(access.screenRecording ? Color.green:Color.secondary)
                        Text(access.screenRecording ? "Screen Recording enabled":"Screen Recording optional")
                        Spacer()
                        if !access.screenRecording { Button("Enable thumbnails…") { requestCapture();refreshAccess() } }
                    }
                    Text("Window titles and controls work without recording. Real window images require Screen & System Audio Recording.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.padding(9)
            }
            GroupBox("Appearance"){
                VStack(alignment:.leading,spacing:12){
                    HStack{
                        Image(systemName:"rectangle.on.rectangle").font(.system(size:16))
                        Text("Preview size")
                        Slider(value:$options.cardWidth,in:136...300,step:4)
                        Text("\(Int(options.cardWidth)) pt").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Toggle("Show window titles",isOn:$options.showTitles)
                    Toggle("Show window thumbnails",isOn:$options.showThumbnails)
                    Toggle("Show window controls",isOn:$options.showActions)
                    Toggle("Media controls on hover",isOn:Binding(get:{options.showMediaControls ?? true},set:{options.showMediaControls=$0}))
                    if options.showMediaControls ?? true {
                        HStack(spacing:10){Label("Active player",systemImage:"waveform").font(.caption);Spacer();Image(systemName:"backward.end.fill");Image(systemName:"playpause.fill");Image(systemName:"forward.end.fill")}.foregroundStyle(.secondary).font(.caption)
                    }
                }.padding(9)
            }
            DisclosureGroup("Advanced behaviour",isExpanded:$advancedExpanded){
                VStack(alignment:.leading,spacing:10){
                    Toggle("Refresh thumbnails while visible",isOn:$options.liveRefresh).disabled(!options.showThumbnails)
                    Toggle("Show minimized windows",isOn:$options.showMinimized)
                    Toggle("Only apps with multiple windows",isOn:Binding(get:{options.multipleWindowsOnly ?? false},set:{options.multipleWindowsOnly=$0}))
                    Toggle("Only current display",isOn:Binding(get:{options.currentDisplayOnly ?? false},set:{options.currentDisplayOnly=$0}))
                    Toggle("Only visible windows in current Space",isOn:Binding(get:{options.currentSpaceOnly ?? false},set:{options.currentSpaceOnly=$0}))
                    Toggle("Click active Dock app to minimize / restore",isOn:Binding(get:{options.clickActiveToMinimize ?? false},set:{options.clickActiveToMinimize=$0}))
                    Text("Current Space excludes minimized windows whose Space is unavailable through public macOS APIs.").font(.caption2).foregroundStyle(.secondary)
                    HStack{Text("Hover delay");Slider(value:$options.hoverDelay,in:0.1...1.5,step:0.05);Text(String(format:"%.2f s",options.hoverDelay)).monospacedDigit()}
                    HStack{Text("Hide delay");Slider(value:$options.dismissDelay,in:0.2...1.5,step:0.05);Text(String(format:"%.2f s",options.dismissDelay)).monospacedDigit()}
                    TextField("Excluded app names or bundle IDs, separated by commas",text:$options.exclusions)
                }.padding(9)
            }
            HStack{
                Button("Check permissions",action:refreshAccess)
                Spacer()
                Button("Reset defaults"){options=DockPreviewOptions()}
            }
            Text("Window titles still work without screen recording. Mend captures only while a preview is visible.").font(.caption).foregroundStyle(.secondary)
        }.padding(24)
        }.frame(minWidth:520,minHeight:580)
        .onAppear(perform:refreshAccess)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in refreshAccess()}
        .onChange(of:options){_,new in onChange(new)}
    }
    private var inlinePreview:some View {
        let width=min(185,max(94,options.cardWidth*0.68))
        return VStack(alignment:.leading,spacing:8) {
            HStack{Image(systemName:"macwindow.on.rectangle");Text("Window previews").font(.caption.weight(.semibold));Spacer();Text("2 windows").font(.caption).foregroundStyle(.secondary)}
            HStack(spacing:8){
                ForEach(0..<2){index in
                    VStack(alignment:.leading,spacing:5){
                        ZStack{
                            RoundedRectangle(cornerRadius:7).fill(Color.primary.opacity(0.08))
                            if options.showThumbnails{
                                VStack(alignment:.leading,spacing:5){
                                    HStack{Capsule().fill(.red.opacity(0.8)).frame(width:5,height:5);Circle().fill(.yellow.opacity(0.8)).frame(width:5,height:5);Circle().fill(.green.opacity(0.8)).frame(width:5,height:5);Spacer()}
                                    HStack(alignment:.top,spacing:5){RoundedRectangle(cornerRadius:3).fill(Color.primary.opacity(0.09)).frame(width:width*0.2);VStack(spacing:4){ForEach(0..<3){_ in RoundedRectangle(cornerRadius:2).fill(Color.primary.opacity(0.15))}}}
                                }.padding(9)
                            }else{Image(systemName:"macwindow").font(.system(size:26)).foregroundStyle(.secondary)}
                        }.frame(height:width*0.57)
                        if options.showTitles{Text(index==0 ? "Project overview":"Design workspace").font(.caption).lineLimit(1)}
                        if options.showActions{HStack(spacing:11){Image(systemName:"xmark");Image(systemName:"minus");Image(systemName:"arrow.up.left.and.arrow.down.right")}.font(.caption2).foregroundStyle(.secondary)}
                    }.padding(7).frame(width:width)
                        .background(Color.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
                }
            }
        }.padding(12).background(.ultraThinMaterial,in:RoundedRectangle(cornerRadius:14)).frame(maxWidth:.infinity)
    }
    private func refreshAccess(){
        access=DockPreviewAccessStatus(accessibility:AXIsProcessTrusted(),screenRecording:CGPreflightScreenCaptureAccess())
    }
}

// Both features share this page. The underlying native window controller and
// Extended Dock controller retain independent preferences and lifecycle.
enum DockSettingsUpdates {
    static let preview=Notification.Name("MendDockPreviewSettingsChanged")
    static let extended=Notification.Name("MendExtendedDockSettingsChanged")
}
struct NativeDockPreviewConfiguration {
    let paths:[String]
    let orientation:String
    let tileSize:CGFloat
}

@MainActor struct UnifiedDockSettingsView: View {
    @State var previewOptions:DockPreviewOptions
    @State var extendedOptions:ExtendedDockOptions
    @State var previewEnabled:Bool
    let native:NativeDockPreviewConfiguration
    let displays:[(UInt32,String)]
    let applyPreview:(DockPreviewOptions)->Void
    let setPreviewEnabled:(Bool)->Void
    let applyExtended:(ExtendedDockOptions)->Void
    let readPreview:()->(DockPreviewOptions,Bool)
    let readExtended:()->ExtendedDockOptions
    let preview:()->Void
    let requestAccessibility:()->Void
    let requestCapture:()->Void
    let browse:(@escaping ([String])->Void)->Void
    let eligible:([String])->[String]
    @State private var inspector=0
    @State private var category=0
    @State private var search=""
    @State var library:[String]=[]
    @State private var selectedPin:String?
    @State private var message="Drag items into Extended Dock, or click to add."
    @State private var previewAdvanced=false
    @State private var extendedAdvanced=false
    @State private var access=DockPreviewAccessStatus(accessibility:AXIsProcessTrusted(),screenRecording:CGPreflightScreenCaptureAccess())
    private var nativePaths:Set<String>{Set(native.paths)}

    var body:some View {
        VStack(spacing:0){
            header
            Divider()
            HStack(spacing:0){
                ScrollView {
                    VStack(alignment:.leading,spacing:15){
                        HStack {
                            Text("LIVE LAYOUT").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                            Spacer()
                            Text("Apple Dock + Extended Dock").font(.caption).foregroundStyle(.secondary)
                        }
                        CombinedDockCanvas(previewOptions:previewOptions,extended:extendedOptions,previewEnabled:previewEnabled,native:native,selectedPin:selectedPin,selectPin:{path in selectedPin=path;inspector=0},selectNative:{inspector=1})
                            .frame(height:286)
                            .dropDestination(for:URL.self){urls,_ in addPaths(urls.filter(\.isFileURL).map(\.path));return urls.contains(where:\.isFileURL)}
                        HStack{Label("Apple Dock",systemImage:"dock.rectangle");Spacer();Label("Extended Dock",systemImage:"square.dashed").foregroundStyle(extendedOptions.enabled ? Color.accentColor:Color.secondary)}.font(.caption)
                        Picker("Extended position",selection:$extendedOptions.position){
                            Text("Before Dock").tag(ExtendedDockPosition.besideLeft)
                            Text("After Dock").tag(ExtendedDockPosition.besideRight)
                            Text("Left edge").tag(ExtendedDockPosition.leftEdge)
                            Text("Right edge").tag(ExtendedDockPosition.rightEdge)
                        }.pickerStyle(.segmented).labelsHidden()
                        pinEditor
                    }.padding(20)
                }.frame(minWidth:440,maxWidth:.infinity)
                Divider()
                VStack(alignment:.leading,spacing:0){
                    Picker("Editor",selection:$inspector){Text("Library").tag(0);Text("Window previews").tag(1);Text("Extended Dock").tag(2)}
                        .pickerStyle(.segmented).labelsHidden().padding(16)
                    Divider()
                    ScrollView {
                        if inspector==0{libraryPane}
                        else if inspector==1{previewPane}
                        else{extendedPane}
                    }
                }.frame(minWidth:315,idealWidth:390,maxWidth:440)
            }
            Divider()
            HStack{Image(systemName:"checkmark.circle.fill").foregroundStyle(.green);Text("Changes saved automatically").foregroundStyle(.secondary);Spacer();Text("Drag · drop · reorder").foregroundStyle(.secondary)}.font(.caption).padding(14)
        }.frame(minWidth:780,minHeight:590)
        .onAppear{loadLibrary();refreshAccess()}
        .onChange(of:previewOptions){_,v in applyPreview(v)}
        .onChange(of:previewEnabled){_,v in setPreviewEnabled(v)}
        .onChange(of:extendedOptions){_,v in applyExtended(v);if let selectedPin,!v.paths.contains(selectedPin){self.selectedPin=nil}}
        .onReceive(NotificationCenter.default.publisher(for:DockSettingsUpdates.preview)){_ in
            let (options,enabled)=readPreview();if options != previewOptions{previewOptions=options};if enabled != previewEnabled{previewEnabled=enabled}
        }
        .onReceive(NotificationCenter.default.publisher(for:DockSettingsUpdates.extended)){_ in
            let options=readExtended();if options != extendedOptions{extendedOptions=options}
        }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in refreshAccess()}
    }
    private var header:some View{
        HStack(spacing:12){
            Image(systemName:"dock.rectangle").font(.system(size:25,weight:.medium)).foregroundStyle(.white).frame(width:38,height:38).background(Color.accentColor,in:RoundedRectangle(cornerRadius:11))
            VStack(alignment:.leading,spacing:4){Text("Dock").font(.system(size:26,weight:.semibold,design:.rounded));Text("Your windows and shortcuts, together.").foregroundStyle(.secondary)}
            Spacer()
            VStack(alignment:.leading,spacing:7){Toggle("Window previews",isOn:$previewEnabled).toggleStyle(.switch);Toggle("Extended Dock",isOn:$extendedOptions.enabled).toggleStyle(.switch)}.font(.caption)
            Button("Preview",systemImage:"play.circle",action:preview).buttonStyle(.bordered).help("Show the actual window preview panel with sample windows")
        }.padding(20)
    }
    private var pinEditor:some View{
        VStack(alignment:.leading,spacing:9){
            HStack{Text("Extended Dock items").font(.headline);Text("\(extendedOptions.paths.count)/15").font(.caption.monospacedDigit()).foregroundStyle(.secondary);Spacer();Button("Add",systemImage:"plus"){inspector=0;category=0;search=""}.disabled(extendedOptions.paths.count>=15)}
            if extendedOptions.paths.isEmpty {
                Text("Add from the library or drop an app or folder from Finder.").font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:56)
                    .background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:9))
            }else{
                LazyVGrid(columns:[GridItem(.adaptive(minimum:69),spacing:7)],spacing:7){
                    ForEach(extendedOptions.paths,id:\.self){path in
                        Button{selectedPin=path;inspector=0}label:{
                            VStack(spacing:5){Image(nsImage:ExtendedDockItemCache.shared.icon(path)).resizable().scaledToFit().frame(width:29,height:29);Text(ExtendedDockItemCache.shared.name(path)).font(.caption2).lineLimit(1)}
                                .frame(maxWidth:.infinity,minHeight:58).padding(4)
                                .background(selectedPin==path ? Color.accentColor.opacity(0.13):Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:8))
                                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(selectedPin==path ? Color.accentColor:Color.primary.opacity(0.08)))
                        }.buttonStyle(.plain).draggable(path)
                            .dropDestination(for:String.self){paths,_ in
                                guard let source=paths.first,extendedOptions.paths.contains(source) else{return false}
                                extendedOptions.paths=ExtendedDockPinEdit.move(source,before:path,in:extendedOptions.paths);return true
                            }
                            .dropDestination(for:URL.self){urls,_ in
                                guard let url=urls.first,url.isFileURL else{return false}
                                let before=extendedOptions.paths
                                extendedOptions.paths=ExtendedDockPinEdit.replace(path,with:url.path,in:before,eligible:eligible)
                                if before != extendedOptions.paths{selectedPin=url.path;message="Replaced item.";return true}
                                message="That item is already pinned or in Apple Dock.";return false
                            }
                    }
                }
            }
            if let path=selectedPin,let i=extendedOptions.paths.firstIndex(of:path){
                HStack(spacing:9){Image(nsImage:ExtendedDockItemCache.shared.icon(path)).resizable().scaledToFit().frame(width:27,height:27)
                    VStack(alignment:.leading,spacing:2){Text(ExtendedDockItemCache.shared.name(path)).font(.subheadline.weight(.semibold)).lineLimit(1);Text("Drag to reorder or drop a replacement.").font(.caption2).foregroundStyle(.secondary)}
                    Spacer()
                    Button{extendedOptions.paths.swapAt(i,i-1)}label:{Image(systemName:"chevron.left")}.disabled(i==0).help("Move earlier")
                    Button{extendedOptions.paths.swapAt(i,i+1)}label:{Image(systemName:"chevron.right")}.disabled(i==extendedOptions.paths.count-1).help("Move later")
                    Button{extendedOptions.paths.removeAll{$0==path};selectedPin=nil}label:{Image(systemName:"trash")}.help("Remove item")
                }.buttonStyle(.borderless).padding(9).background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.primary.opacity(0.09)))
            }
        }
    }
    private var libraryPane:some View{
        VStack(alignment:.leading,spacing:13){
            Text("Add to Extended Dock").font(.headline)
            Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack{Image(systemName:"magnifyingglass").foregroundStyle(.secondary);TextField("Search apps…",text:$search).textFieldStyle(.plain);if !search.isEmpty{Button{search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).foregroundStyle(.secondary)}}.padding(9).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.primary.opacity(0.10)))
            Picker("Library category",selection:$category){Text("Apps").tag(0);Text("Files").tag(1);Text("Folders").tag(2)}.pickerStyle(.segmented).labelsHidden()
            if category==0 {
                Text("APPLICATIONS").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                let paths=library.filter{path in !nativePaths.contains(path) && !extendedOptions.paths.contains(path) && (search.isEmpty || URL(fileURLWithPath:path).lastPathComponent.localizedCaseInsensitiveContains(search))}
                if paths.isEmpty{Text("No matching apps available.").font(.caption).foregroundStyle(.secondary)}
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:7),count:3),spacing:7){
                    ForEach(paths,id:\.self){path in
                        Button{addPaths([path])}label:{VStack(spacing:6){Image(nsImage:ExtendedDockItemCache.shared.icon(path)).resizable().scaledToFit().frame(width:30,height:30);Text(URL(fileURLWithPath:path).deletingPathExtension().lastPathComponent).font(.caption2).lineLimit(1)}.frame(maxWidth:.infinity,minHeight:61).padding(4).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.primary.opacity(0.09)))}.buttonStyle(.plain).draggable(URL(fileURLWithPath:path)).disabled(extendedOptions.paths.count>=15)
                    }
                }
            }else{
                VStack(spacing:10){Image(systemName:category==1 ? "doc.on.doc":"folder").font(.system(size:34)).foregroundStyle(.secondary);Text(category==1 ? "Choose a file or drag it here.":"Choose a folder or drag it here.").font(.caption).foregroundStyle(.secondary);Button("Browse…"){browse{paths in addPaths(paths)}}}.frame(maxWidth:.infinity,minHeight:145).background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:12))
                    .dropDestination(for:URL.self){urls,_ in addPaths(urls.filter(\.isFileURL).map(\.path));return true}
            }
            Button{browse{paths in addPaths(paths)}}label:{HStack{Image(systemName:"folder.badge.plus");Text("Browse other files or folders…");Spacer();Image(systemName:"chevron.right").font(.caption)}}.buttonStyle(.plain).padding(11).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).strokeBorder(.primary.opacity(0.10))).disabled(extendedOptions.paths.count>=15)
        }.padding(16)
    }
    private var previewPane:some View{
        VStack(alignment:.leading,spacing:13){
            Text("Native Dock window previews").font(.headline)
            Text("Adjust the preview cards shown when hovering over an open application.").font(.caption).foregroundStyle(.secondary)
            GroupBox("Appearance"){
                VStack(alignment:.leading,spacing:10){
                    slider("Preview size",value:$previewOptions.cardWidth,range:136...300,step:4,unit:"pt")
                    Toggle("Show window titles",isOn:$previewOptions.showTitles)
                    Toggle("Show window thumbnails",isOn:$previewOptions.showThumbnails)
                    Toggle("Show window controls",isOn:$previewOptions.showActions)
                    Toggle("Media controls on hover",isOn:Binding(get:{previewOptions.showMediaControls ?? true},set:{previewOptions.showMediaControls=$0}))
                    if previewOptions.showMediaControls ?? true {
                        HStack(spacing:10){Label("Active player",systemImage:"waveform").font(.caption);Spacer();Image(systemName:"backward.end.fill");Image(systemName:"playpause.fill");Image(systemName:"forward.end.fill")}.foregroundStyle(.secondary).font(.caption)
                    }
                }.padding(8)
            }
            DisclosureGroup("Advanced behaviour",isExpanded:$previewAdvanced){
                VStack(alignment:.leading,spacing:10){
                    Toggle("Refresh thumbnails while visible",isOn:$previewOptions.liveRefresh).disabled(!previewOptions.showThumbnails)
                    Toggle("Show minimized windows",isOn:$previewOptions.showMinimized)
                    Toggle("Only apps with multiple windows",isOn:Binding(get:{previewOptions.multipleWindowsOnly ?? false},set:{previewOptions.multipleWindowsOnly=$0}))
                    Toggle("Only current display",isOn:Binding(get:{previewOptions.currentDisplayOnly ?? false},set:{previewOptions.currentDisplayOnly=$0}))
                    Toggle("Only visible windows in current Space",isOn:Binding(get:{previewOptions.currentSpaceOnly ?? false},set:{previewOptions.currentSpaceOnly=$0}))
                    Toggle("Click active Dock app to minimize / restore",isOn:Binding(get:{previewOptions.clickActiveToMinimize ?? false},set:{previewOptions.clickActiveToMinimize=$0}))
                    Text("Current Space excludes minimized windows whose Space is unavailable through public macOS APIs.").font(.caption2).foregroundStyle(.secondary)
                    HStack{Text("Hover delay");Slider(value:$previewOptions.hoverDelay,in:0.1...1.5,step:0.05);Text(String(format:"%.2f s",previewOptions.hoverDelay)).monospacedDigit()}
                    HStack{Text("Hide delay");Slider(value:$previewOptions.dismissDelay,in:0.2...1.5,step:0.05);Text(String(format:"%.2f s",previewOptions.dismissDelay)).monospacedDigit()}
                    TextField("Excluded app names or bundle IDs",text:$previewOptions.exclusions)
                    Button("Reset window preview defaults"){previewOptions=DockPreviewOptions()}
                }.padding(.top,8)
            }
            permissionPane
        }.padding(16)
    }
    private var permissionPane:some View{
        GroupBox("Permissions"){
            VStack(alignment:.leading,spacing:9){
                HStack{Label(access.canShowWindows ? "Accessibility enabled":"Accessibility required",systemImage:access.canShowWindows ? "checkmark.circle.fill":"exclamationmark.triangle.fill").foregroundStyle(access.canShowWindows ? Color.green:Color.orange);Spacer();if !access.canShowWindows{Button("Enable…"){requestAccessibility();refreshAccess()}}}
                HStack{Label(access.screenRecording ? "Screen Recording enabled":"Screen Recording optional",systemImage:access.screenRecording ? "checkmark.circle.fill":"info.circle").foregroundStyle(access.screenRecording ? Color.green:Color.secondary);Spacer();if !access.screenRecording{Button("Enable…"){requestCapture();refreshAccess()}}}
                if !access.canShowWindows || !access.screenRecording{
                    Text("Authorize this running Mend build. Window titles and controls need Accessibility; real thumbnails need Screen Recording.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Text(Bundle.main.bundleURL.path).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                    Button("Reveal this Mend app in Finder"){NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])}
                }
                Button("Check permissions",action:refreshAccess)
            }.padding(8)
        }
    }
    private var extendedPane:some View{
        VStack(alignment:.leading,spacing:13){
            Text("Extended Dock options").font(.headline)
            GroupBox("Position & fit"){
                VStack(alignment:.leading,spacing:10){
                    Picker("Display",selection:$extendedOptions.selectedDisplay){Text("Follow Apple Dock").tag(UInt32(0));ForEach(displays,id:\.0){d in Text(d.1).tag(d.0)}}
                    Picker("When apps don't fit",selection:Binding(get:{extendedOptions.fitMode ?? .adaptive},set:{extendedOptions.fitMode=$0})){ForEach(ExtendedDockFitMode.allCases){mode in Text(mode.label).tag(mode)}}.pickerStyle(.segmented).labelsHidden()
                    Text((extendedOptions.fitMode ?? .adaptive).detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    Toggle("Automatically hide on desktop",isOn:$extendedOptions.autoHide)
                    Text("In fullscreen, move your pointer to its screen edge to reveal Extended Dock.").font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }
            GroupBox("Appearance"){
                VStack(alignment:.leading,spacing:10){
                    Toggle("Match Apple Dock icon size",isOn:$extendedOptions.matchNativeSize);Toggle("Follow Apple Dock position, magnification & auto-hide",isOn:Binding(get:{extendedOptions.matchNativeBehavior ?? false},set:{extendedOptions.matchNativeBehavior=$0}))
                    slider("Icon size",value:$extendedOptions.iconSize,range:26...72,unit:"pt").disabled(extendedOptions.matchNativeSize)
                    Toggle("Magnify apps on hover",isOn:Binding(get:{extendedOptions.magnificationEnabled ?? true},set:{extendedOptions.magnificationEnabled=$0}))
                    HStack{Text("Magnification");Slider(value:Binding(get:{extendedOptions.magnificationScale ?? 1.6},set:{extendedOptions.magnificationScale=$0}),in:1.1...2,step:0.05);Text("\(Int((extendedOptions.magnificationScale ?? 1.6)*100))%").monospacedDigit().frame(width:44)}.disabled(!(extendedOptions.magnificationEnabled ?? true))
                    Toggle("Show running app indicators",isOn:$extendedOptions.indicators)
                }.padding(8)
            }
            DisclosureGroup("Advanced appearance",isExpanded:$extendedAdvanced){
                VStack(alignment:.leading,spacing:10){
                    slider("Spacing",value:$extendedOptions.spacing,range:0...16,unit:"pt")
                    slider("Corner radius",value:$extendedOptions.cornerRadius,range:4...30,unit:"pt")
                    HStack{Text("Opacity");Slider(value:$extendedOptions.opacity,in:0.35...1);Text("\(Int(extendedOptions.opacity*100))%").monospacedDigit().frame(width:44)}
                    HStack{Text("Magnification presets").font(.caption);ForEach([1.25,1.5,1.75],id:\.self){amount in Button("\(Int(amount*100))%"){extendedOptions.magnificationScale=amount}}}.disabled(!(extendedOptions.magnificationEnabled ?? true))
                    Button("Reset appearance"){let d=ExtendedDockOptions();extendedOptions.iconSize=d.iconSize;extendedOptions.spacing=d.spacing;extendedOptions.cornerRadius=d.cornerRadius;extendedOptions.opacity=d.opacity;extendedOptions.matchNativeSize=d.matchNativeSize;extendedOptions.indicators=d.indicators;extendedOptions.magnificationEnabled=d.magnificationEnabled;extendedOptions.magnificationScale=d.magnificationScale}
                }.padding(.top,8)
            }
        }.padding(16)
    }
    private func slider(_ label:String,value:Binding<Double>,range:ClosedRange<Double>,step:Double=1,unit:String)->some View{
        HStack{Text(label);Slider(value:value,in:range,step:step);Text("\(Int(value.wrappedValue)) \(unit)").monospacedDigit().frame(width:50)}
    }
    private func addPaths(_ paths:[String]){
        guard !paths.isEmpty else{return};let previous=extendedOptions.paths
        extendedOptions.paths=ExtendedDockPinEdit.append(paths,to:previous,eligible:eligible)
        let count=extendedOptions.paths.count-previous.count
        if count>0{selectedPin=extendedOptions.paths.last;message="Added \(count) item\(count==1 ? "":"s")."}
        else{message="Already pinned, in Apple Dock, or no available slot."}
    }
    private func loadLibrary(){
        guard library.isEmpty else{return}
        let dirs=["/Applications","/System/Applications","/System/Applications/Utilities",FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var all=Set<String>()
        for dir in dirs{for name in (try? FileManager.default.contentsOfDirectory(atPath:dir)) ?? [] where name.hasSuffix(".app"){all.insert(URL(fileURLWithPath:dir).appendingPathComponent(name).path)}}
        library=all.sorted{URL(fileURLWithPath:$0).lastPathComponent.localizedStandardCompare(URL(fileURLWithPath:$1).lastPathComponent) == .orderedAscending}
    }
    private func refreshAccess(){access=DockPreviewAccessStatus(accessibility:AXIsProcessTrusted(),screenRecording:CGPreflightScreenCaptureAccess())}
}

/// The sample screen uses the same fit/magnification math as the running Dock.
/// Both strips are rendered in one coordinate system, including vertical placement.
@MainActor private struct CombinedDockCanvas:View{
    let previewOptions:DockPreviewOptions
    let extended:ExtendedDockOptions
    let previewEnabled:Bool
    let native:NativeDockPreviewConfiguration
    let selectedPin:String?
    let selectPin:(String)->Void
    let selectNative:()->Void
    @State private var pointer:CGPoint?
    var body:some View{
        GeometryReader{geo in
            let scale:CGFloat=0.5
            let screen=CGRect(origin:.zero,size:CGSize(width:max(1,geo.size.width/scale),height:max(1,geo.size.height/scale)))
            let nativeVertical=native.orientation=="left" || native.orientation=="right"
            let nativeItems=Array(native.paths.prefix(5))
            let thickness=native.tileSize+20
            let length=min((nativeVertical ? screen.height:screen.width)*0.63,CGFloat(nativeItems.count+1)*(native.tileSize+8)+20)
            let nativeFrame=nativeVertical ? CGRect(x:native.orientation=="right" ? screen.maxX-thickness-10:10,y:screen.midY-length/2,width:thickness,height:length):CGRect(x:screen.midX-length/2,y:10,width:length,height:thickness)
            let fit=ExtendedDockFit.make(screen:screen,visible:screen,native:nativeFrame,position:extended.position,count:max(1,extended.paths.count),iconSize:extended.matchNativeSize ? native.tileSize:CGFloat(extended.iconSize),spacing:CGFloat(extended.spacing),mode:extended.fitMode ?? .adaptive)
            let globalPointer=pointer.map{CGPoint(x:$0.x/scale,y:(geo.size.height-$0.y)/scale)}
            let hover=globalPointer.flatMap{p in fit.layout.frame.insetBy(dx:-10,dy:-30).contains(p) && (extended.magnificationEnabled ?? true) ? p:nil}
            let extendedGeometry=fit.layout.magnified(pointer:hover,maximum:CGFloat(extended.magnificationScale ?? 1.6),native:nativeFrame)
            ZStack(alignment:.topLeading){
                RoundedRectangle(cornerRadius:18).fill(Color(nsColor:.controlBackgroundColor))
                RoundedRectangle(cornerRadius:18).fill(LinearGradient(colors:[Color.blue.opacity(0.09),Color.cyan.opacity(0.025)],startPoint:.topLeading,endPoint:.bottomTrailing))
                VStack(alignment:.leading,spacing:4){Text("Preview").font(.caption.weight(.medium));Text("Illustrative desktop · settings update live").font(.caption2).foregroundStyle(.secondary)}.padding(13)
                if previewEnabled {
                    windowCards(width:min(geo.size.width-22,CGFloat(previewOptions.cardWidth*0.9*2+30)))
                        .position(x:geo.size.width/2,y:geo.size.height*0.41)
                }
                Button(action:selectNative){nativeBar(items:nativeItems,vertical:nativeVertical,frame:nativeFrame,scale:scale)}.buttonStyle(.plain)
                    .frame(width:nativeFrame.width*scale,height:nativeFrame.height*scale)
                    .position(x:nativeFrame.midX*scale,y:geo.size.height-nativeFrame.midY*scale)
                if extended.enabled {
                    if extended.paths.isEmpty{
                        RoundedRectangle(cornerRadius:9).strokeBorder(Color.accentColor,style:StrokeStyle(lineWidth:1,dash:[4]))
                            .overlay(Image(systemName:"plus").foregroundStyle(Color.accentColor))
                            .frame(width:fit.layout.frame.width*scale,height:fit.layout.frame.height*scale)
                            .position(x:fit.layout.frame.midX*scale,y:geo.size.height-fit.layout.frame.midY*scale)
                    }else{
                        RoundedRectangle(cornerRadius:CGFloat(extended.cornerRadius)*scale).fill(.ultraThinMaterial.opacity(extended.opacity))
                            .overlay(RoundedRectangle(cornerRadius:CGFloat(extended.cornerRadius)*scale).strokeBorder(Color.accentColor.opacity(0.8),lineWidth:1.1))
                            .frame(width:extendedGeometry.glass.width*scale,height:extendedGeometry.glass.height*scale)
                            .position(x:(extendedGeometry.frame.minX+extendedGeometry.glass.midX)*scale,y:geo.size.height-(extendedGeometry.frame.minY+extendedGeometry.glass.midY)*scale)
                        ForEach(0..<min(fit.visibleCount,extended.paths.count),id:\.self){i in
                            let path=extended.paths[i],box=extendedGeometry.tiles[i]
                            Button{selectPin(path)}label:{Image(nsImage:ExtendedDockItemCache.shared.icon(path)).resizable().scaledToFit().padding(1).overlay(RoundedRectangle(cornerRadius:5).strokeBorder(selectedPin==path ? Color.accentColor:Color.clear,lineWidth:1.4))}.buttonStyle(.plain)
                                .frame(width:box.width*scale,height:box.height*scale)
                                .position(x:(extendedGeometry.frame.minX+box.midX)*scale,y:geo.size.height-(extendedGeometry.frame.minY+box.midY)*scale)
                            if extended.indicators{Circle().fill(.primary.opacity(0.65)).frame(width:2,height:2).position(x:(extendedGeometry.frame.minX+box.midX)*scale,y:geo.size.height-(extendedGeometry.frame.minY+4)*scale)}
                        }
                        if fit.hasOverflow,extendedGeometry.tiles.indices.contains(fit.visibleCount){let box=extendedGeometry.tiles[fit.visibleCount];Image(systemName:"ellipsis.circle").foregroundStyle(.secondary).font(.system(size:box.width*scale*0.65)).position(x:(extendedGeometry.frame.minX+box.midX)*scale,y:geo.size.height-(extendedGeometry.frame.minY+box.midY)*scale)}
                    }
                }
                if !extended.enabled{Text("Extended Dock is off").font(.caption2).foregroundStyle(.secondary).position(x:geo.size.width/2,y:geo.size.height-66)}
            }.clipShape(RoundedRectangle(cornerRadius:18)).overlay(RoundedRectangle(cornerRadius:18).strokeBorder(.primary.opacity(0.08)))
                .onContinuousHover{phase in switch phase{case .active(let p):pointer=p;case .ended:pointer=nil}}
                .accessibilityLabel("Combined Apple Dock and Extended Dock preview")
        }
    }
    private func nativeBar(items:[String],vertical:Bool,frame:CGRect,scale:CGFloat)->some View{
        let axis=(vertical ? frame.height:frame.width)*scale
        let cross=(vertical ? frame.width:frame.height)*scale
        let size=max(8,min(cross-8,(axis-18)/CGFloat(items.count+1)-3))
        return Group{
            if vertical{VStack(spacing:3){nativeIcons(items,size:size);Divider().frame(width:size);Image(systemName:"trash.fill").font(.system(size:size*0.65)).frame(width:size,height:size)}}
            else{HStack(spacing:3){nativeIcons(items,size:size);Divider().frame(height:size);Image(systemName:"trash.fill").font(.system(size:size*0.65)).frame(width:size,height:size)}}
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(.regularMaterial,in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).strokeBorder(.primary.opacity(0.14)))
    }
    private func nativeIcons(_ items:[String],size:CGFloat)->some View{
        ForEach(items,id:\.self){path in Image(nsImage:ExtendedDockItemCache.shared.icon(path)).resizable().scaledToFit().frame(width:size,height:size)}
    }
    private func windowCards(width:CGFloat)->some View{
        Button(action:selectNative){VStack(alignment:.leading,spacing:7){
            HStack(spacing:5){Image(systemName:"macwindow.on.rectangle");Text("Window previews").font(.caption.weight(.semibold));Spacer();Text("2 windows").font(.caption2).foregroundStyle(.secondary)}
            HStack(spacing:6){ForEach(0..<2){i in
                VStack(alignment:.leading,spacing:4){
                    RoundedRectangle(cornerRadius:6).fill(Color.primary.opacity(0.10)).overlay{
                        if previewOptions.showThumbnails{
                            VStack(spacing:4){HStack(spacing:2){Circle().fill(.red.opacity(0.8)).frame(width:4,height:4);Circle().fill(.yellow.opacity(0.8)).frame(width:4,height:4);Circle().fill(.green.opacity(0.8)).frame(width:4,height:4);Spacer()};HStack(spacing:3){RoundedRectangle(cornerRadius:2).fill(Color.primary.opacity(0.10)).frame(width:17);VStack(spacing:3){ForEach(0..<3){_ in RoundedRectangle(cornerRadius:2).fill(Color.primary.opacity(0.15))}}}}.padding(7)
                        }else{Image(systemName:"macwindow").foregroundStyle(.secondary)}
                    }.frame(height:min(77,max(32,width*0.21)))
                    if previewOptions.showTitles{Text(i==0 ? "Project overview":"Design workspace").font(.caption2).lineLimit(1)}
                    if previewOptions.showActions{HStack(spacing:9){Image(systemName:"xmark");Image(systemName:"minus");Image(systemName:"arrow.up.left.and.arrow.down.right")}.font(.caption2).foregroundStyle(.secondary)}
                }.padding(5).frame(maxWidth:.infinity).background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:7))
            }}
        }.padding(9).frame(width:width).background(.regularMaterial,in:RoundedRectangle(cornerRadius:11)).overlay(RoundedRectangle(cornerRadius:11).strokeBorder(.primary.opacity(0.13)))}.buttonStyle(.plain)
    }
}
