import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum BackForthPage:String,CaseIterable,Identifiable {case buttons="Side buttons",scroll="Scroll wheel",exclusions="Exceptions";var id:String{rawValue}}
@MainActor struct BackForthSettingsView: View {
    let controller:MouseController
    @State private var preferences:BackForthPreferences
    @State private var reversed:Bool
    @State private var selected:BackForthButton = .m4
    @State private var page:BackForthPage = .buttons
    @State private var gear=false
    @State private var confirmReset=false
    @State private var recording:BackForthGesture?=nil
    @State private var recorder:Any?=nil
    @State private var enabled:Bool
    @State private var testDirection:BackForthMotionDirection?=nil
    @State private var testTranslation=CGSize.zero
    @State private var liveTest=false
    @State private var testDistance:Double=0
    @State private var shortcutIssue:String?=nil
    @State private var diagnostic:String
    init(controller:MouseController){self.controller=controller;_preferences=State(initialValue:controller.preferences);_reversed=State(initialValue:controller.isReversed);_enabled=State(initialValue:controller.isEnabled);_diagnostic=State(initialValue:controller.diagnostic)}
    private var mapping:BackForthMapping{preferences.effectiveMapping(selected,reversed:reversed)}
    private var customizing:Binding<Bool>{Binding(get:{preferences.customizing},set:{preferences.customEnabled=$0})}
    var body:some View {
        VStack(spacing:0){
            HStack(spacing:12){Image(systemName:"computermouse.fill").font(.system(size:21,weight:.semibold)).foregroundStyle(Color.accentColor).frame(width:38,height:38)
                VStack(alignment:.leading,spacing:3){Text("BackForth").font(.system(size:26,weight:.semibold));Text("Make your mouse work your way.").font(.subheadline).foregroundStyle(.secondary)}
                Spacer();Toggle("Enabled",isOn:$enabled).toggleStyle(.switch).controlSize(.small);Button("Permissions"){controller.requestPermissionAndStart();controller.openAccessibilitySettings()};Button{gear.toggle()}label:{Image(systemName:"gearshape").font(.title3)}.controlSize(.large).popover(isPresented:$gear){advanced.frame(width:360)}
            }.padding(.horizontal,22).padding(.vertical,16)
            Divider()
            HStack{Picker("Section",selection:$page){ForEach(BackForthPage.allCases){Text($0.rawValue).tag($0)}}.labelsHidden().pickerStyle(.segmented).frame(maxWidth:380);Spacer();Toggle("Customize side buttons",isOn:customizing).toggleStyle(.switch).controlSize(.small)}.padding(14)
            Divider()
            switch page{case .buttons:buttons;case .scroll:ScrollView{VStack(alignment:.leading,spacing:18){BackForthScrollSettingsView();modifiedScrollEditor}.padding(.horizontal,18).padding(.vertical,10)}.frame(maxHeight:.infinity);case .exclusions:exceptions}
            Divider()
            HStack(spacing:8){Image(systemName:"checkmark.circle.fill").foregroundStyle(.green);Text("Changes saved automatically").foregroundStyle(.secondary);Spacer();Text(diagnostic).foregroundStyle(.secondary).lineLimit(1)}.font(.caption).padding(12)
        }.frame(minWidth:700,minHeight:465).background(Color(nsColor:.windowBackgroundColor))
        .onChange(of:preferences){_,v in controller.updatePreferences(v)}
        .onChange(of:enabled){_,v in if controller.isEnabled != v{controller.setEnabled(v)};diagnostic=controller.diagnostic}
        .onReceive(NotificationCenter.default.publisher(for:MouseController.didChange)){_ in enabled=controller.isEnabled;diagnostic=controller.diagnostic;if !controller.isRunning && liveTest{liveTest=false;controller.setGestureTest(nil)}}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in reversed=controller.isReversed;preferences=controller.preferences}
        .onDisappear{stopRecording();liveTest=false;controller.setGestureTest(nil);controller.flushTimingPreferences()}
        .onChange(of:page){_,_ in stopRecording();liveTest=false;controller.setGestureTest(nil)}
        .onChange(of:selected){_,_ in if !liveTest{testDirection=nil;testTranslation = .zero}}
        .confirmationDialog("Reset BackForth settings?",isPresented:$confirmReset,titleVisibility:.visible){Button("Reset settings",role:.destructive){controller.resetPreferences();preferences=controller.preferences;reversed=controller.isReversed}}
    }
    private var buttons:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:14){Text("YOUR MOUSE").font(.caption.weight(.semibold)).tracking(1).foregroundStyle(.secondary)
                GeometryReader{g in
                    ZStack{RoundedRectangle(cornerRadius:20).fill(Color.primary.opacity(0.055));ZStack(alignment:.top){RoundedRectangle(cornerRadius:74).fill(Color(nsColor:.controlBackgroundColor)).frame(width:146,height:238).overlay(RoundedRectangle(cornerRadius:74).stroke(Color.primary.opacity(0.18),lineWidth:1));Rectangle().fill(Color.primary.opacity(0.12)).frame(width:1,height:82);Capsule().fill(.secondary).frame(width:13,height:37).padding(.top,30);VStack(spacing:10){sideButton(.m5);sideButton(.m4)}.offset(x:-73,y:80)}.scaleEffect(min(1,max(0.45,min(g.size.height/250,g.size.width/185))))}
                    .frame(width:g.size.width,height:g.size.height)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                HStack{Button("Swap M4 / M5",systemImage:"arrow.left.arrow.right"){controller.toggleReverse();reversed=controller.isReversed;preferences=controller.preferences}.buttonStyle(.borderless);Spacer()}
                gestureTest
                Text("Emergency stop: \(MouseController.emergencyLabel)").font(.caption.weight(.medium)).foregroundStyle(.orange)
                Text("Select either side button to change its actions.").font(.caption).foregroundStyle(.secondary)
            }.padding(17).frame(width:260)
            Divider()
            ScrollView{VStack(alignment:.leading,spacing:13){
                HStack{VStack(alignment:.leading,spacing:3){Text("\(selected.label) actions").font(.title2.bold());Text(preferences.customizing ? "Choose what each gesture does.":"Choose an action to enable customization.").font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:"computermouse").foregroundStyle(.secondary)}
                if controller.radialButton == selected.rawValue {Label("Radiaal owns this physical mouse button. Choose a different Radiaal trigger to use BackForth here.",systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)}
                if let shortcutIssue{Text(shortcutIssue).font(.caption).foregroundStyle(.orange)}
                section("PRESS",gestures:[.click,.doubleClick,.hold]);section("HOLD + MOVE",gestures:[.moveLeft,.moveRight,.moveUp,.moveDown]);section("HOLD + SCROLL",gestures:[.scrollUp,.scrollDown])
                Text("Motion or scroll before the hold threshold wins; a completed hold runs once. Radiaal hold starts the wheel and release selects the action.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }.padding(18)}.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(maxHeight:.infinity)
    }
    private var gestureTest:some View {
        VStack(alignment:.leading,spacing:5){
            HStack{Text("HOLD + MOVE TEST").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer();Toggle("Live",isOn:$liveTest).toggleStyle(.switch).controlSize(.mini).disabled(!controller.isRunning)
                    .help("Test physical M4/M5 gestures without executing actions.").onChange(of:liveTest){_,on in
                        testDirection=nil;testDistance=0
                        if on {controller.setGestureTest{button,direction,distance in
                            if selected != button{selected=button}
                            testDirection=direction;testDistance=distance
                        }}else{controller.setGestureTest(nil)}
                    }
            }
            ZStack{
                RoundedRectangle(cornerRadius:10).fill(Color.primary.opacity(0.06))
                VStack(spacing:4){
                    Image(systemName:testDirection.map{ "arrow."+($0 == .up ? "up":$0 == .down ? "down":$0 == .left ? "left":"right") } ?? "cursorarrow.motionlines")
                        .font(.title2).foregroundStyle(testDirection == nil ? Color.secondary:Color.accentColor)
                    Text(testDirection.map{mapping[$0.gesture].action.label} ?? (liveTest ? "Hold M4/M5 and move":"Drag to test direction")).font(.caption).lineLimit(1)
                    Text("\(Int(liveTest ? testDistance:hypot(testTranslation.width,testTranslation.height))) / \(Int(preferences.gestureDistance)) pt").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }.padding(7)
            }.frame(height:78).contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{value in
                guard !liveTest else{return}
                testTranslation=value.translation
                testDirection=BackForthMotionDirection.detect(dx:value.translation.width,dy:value.translation.height,distance:preferences.gestureDistance)
            })
            Text("Preview only: no shortcuts or actions are sent.").font(.caption2).foregroundStyle(.secondary)
        }
    }
    private var modifiedScrollEditor:some View{
        let p=preferences.modifiedScroll ?? BackForthModifiedScroll()
        func binding<T>(_ key:WritableKeyPath<BackForthModifiedScroll,T>)->Binding<T>{Binding(get:{(preferences.modifiedScroll ?? BackForthModifiedScroll())[keyPath:key]},set:{v in var x=preferences.modifiedScroll ?? BackForthModifiedScroll();x[keyPath:key]=v;preferences.modifiedScroll=x})}
        let actions=BackForthAction.allCases.filter{![.native,.horizontalScroll,.keyboardShortcut].contains($0)}
        return VStack(alignment:.leading,spacing:10){
            Toggle("Keyboard modifier + wheel",isOn:binding(\.enabled)).font(.headline)
            Picker("Modifier",selection:binding(\.modifier)){ForEach(BackForthScrollModifier.allCases){Text($0.label).tag($0)}}
            ForEach([true,false],id:\.self){upwards in
                let key:WritableKeyPath<BackForthModifiedScroll,BackForthBinding>=upwards ? \.up:\.down
                Picker(upwards ? "Scroll up":"Scroll down",selection:Binding(get:{(preferences.modifiedScroll ?? BackForthModifiedScroll())[keyPath:key].action},set:{v in var x=preferences.modifiedScroll ?? BackForthModifiedScroll();x[keyPath:key]=BackForthBinding(action:v);preferences.modifiedScroll=x})){ForEach(actions){Text($0.label).tag($0)}}
            }
            Text("Only exact single-modifier, discrete mouse-wheel events are eligible. Trackpad and multi-key gestures remain native.").font(.caption).foregroundStyle(.secondary)
        }.padding(12).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
            // The master switch remains usable when off; other fields may be edited in advance.
            .opacity(p.enabled ? 1:0.80)
    }
    private func section(_ title:String,gestures:[BackForthGesture])->some View {
        VStack(alignment:.leading,spacing:7){Text(title).font(.system(size:10,weight:.semibold)).tracking(0.8).foregroundStyle(.secondary)
            ForEach(gestures){gesture in actionRow(gesture)}
        }
    }
    private func actionRow(_ gesture:BackForthGesture)->some View {
        let binding=mapping[gesture]
        return HStack(spacing:8){Text(gesture.label).font(.subheadline.weight(.medium)).frame(maxWidth:.infinity,alignment:.leading)
            if binding.action == .keyboardShortcut{Button(recording == gesture ? "Press shortcut…":(binding.shortcut?.label ?? "Record…")){record(gesture)}.controlSize(.small).help("Press Escape to cancel recording")}
            Menu{ForEach(gesture.choices){action in Button{var m=mapping;m[gesture]=BackForthBinding(action:action,shortcut:action == .keyboardShortcut ? binding.shortcut:nil);preferences.setMapping(m,for:selected);preferences.customEnabled=true;if action == .keyboardShortcut{record(gesture)}}label:{Label(action.label,systemImage:action.symbol)}}}label:{HStack{Image(systemName:binding.action.symbol).foregroundStyle(binding.action == .none ? Color.secondary:Color.accentColor);Text(binding.action.label).lineLimit(1);Spacer(minLength:2)}.frame(width:151,alignment:.leading)}.menuStyle(.borderlessButton).fixedSize(horizontal:true,vertical:false)
        }.padding(9).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).stroke(Color.primary.opacity(0.08)))
    }
    private func sideButton(_ button:BackForthButton)->some View {
        Button{stopRecording();selected=button}label:{HStack(spacing:7){Text(button.label).font(.system(size:11,weight:.semibold,design:.monospaced));Capsule().fill(selected==button ? Color.accentColor:Color.secondary.opacity(0.65)).frame(width:22,height:29)}.padding(5).background(selected==button ? Color.accentColor.opacity(0.12):.clear,in:RoundedRectangle(cornerRadius:7))}.buttonStyle(.plain).accessibilityLabel(button.label)
    }
    private var advanced:some View {
        VStack(alignment:.leading,spacing:13){Text("Gesture timing").font(.headline)
            HStack{Text("Hold delay");Slider(value:Binding(get:{preferences.holdDelay},set:{preferences.holdSeconds=$0}),in:0.15...1,step:0.05);Text(String(format:"%.2fs",preferences.holdDelay)).monospacedDigit().frame(width:45)}
            HStack{Text("Double-click");Slider(value:Binding(get:{preferences.doubleDelay},set:{preferences.doubleSeconds=$0}),in:0.15...0.6,step:0.05);Text(String(format:"%.2fs",preferences.doubleDelay)).monospacedDigit().frame(width:45)}
            HStack{Text("Move distance");Slider(value:$preferences.distance,in:BackForthPreferences.distanceRange,step:5);Text("\(Int(preferences.gestureDistance)) pt").monospacedDigit().frame(width:48)}
            Text("Shorter timing and distance respond faster. Your default side-button actions remain active until you enable customization.").font(.caption).foregroundStyle(.secondary)
            Divider();Button("Reset BackForth",role:.destructive){gear=false;confirmReset=true}.buttonStyle(.borderless)
        }.padding(18)
    }
    private var exceptions:some View {
        VStack(alignment:.leading,spacing:14){HStack{VStack(alignment:.leading,spacing:4){Text("Native behavior in these apps").font(.title2.bold());Text("BackForth leaves their mouse events alone, including scroll changes.").font(.caption).foregroundStyle(.secondary)};Spacer();Menu("Add application…"){
            ForEach(NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && $0.bundleIdentifier != nil && $0.bundleIdentifier != Bundle.main.bundleIdentifier},id:\.processIdentifier){app in Button(app.localizedName ?? app.bundleIdentifier ?? "Application"){if let id=app.bundleIdentifier{addException(id,app.localizedName ?? id)}}};Divider();Button("Browse…"){browseException()}
        }}
        ScrollView{VStack(spacing:8){ForEach(preferences.excludedApps){app in HStack{Image(systemName:"app");Text(app.name);Spacer();Button{preferences.exclusions=preferences.excludedApps.filter{$0.id != app.id}}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless)}.padding(10).background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:9))};if preferences.excludedApps.isEmpty{Text("No exceptions yet").foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:120)}}}.frame(maxHeight:.infinity)
        }.padding(20).frame(maxHeight:.infinity)
    }
    private func addException(_ id:String,_ name:String){guard !preferences.excludedApps.contains(where:{$0.bundleID==id})else{return};preferences.exclusions=preferences.excludedApps+[BackForthExclusion(bundleID:id,name:name)]}
    private func browseException(){let panel=NSOpenPanel();panel.allowedContentTypes=[.applicationBundle];panel.canChooseDirectories=false;panel.canChooseFiles=true;panel.allowsMultipleSelection=false;panel.directoryURL=URL(fileURLWithPath:"/Applications");MendNativePicker.present(panel){result in guard result == .OK,let url=panel.url,let id=Bundle(url:url)?.bundleIdentifier else{return};addException(id,url.deletingPathExtension().lastPathComponent)}}
    private func record(_ gesture:BackForthGesture){
        stopRecording();recording=gesture;let button=selected
        recorder=NSEvent.addLocalMonitorForEvents(matching:.keyDown){event in
            if event.keyCode==53{stopRecording();return nil}
            let flags=event.modifierFlags.intersection([.command,.option,.control,.shift])
            // Require a modifier so ordinary typing cannot silently become a shortcut.
            guard !flags.isEmpty else{return nil}
            let names:[(NSEvent.ModifierFlags,String)]=[(.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.command,"⌘")]
            let key=event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)"
            let chord=MendShortcutChord(keyCode:event.keyCode,flags:CGEventFlags(rawValue:UInt64(flags.rawValue)))
            if chord == MouseController.emergencyChord || MendShortcutRegistry.shared.conflict(owner:.backForth,chord:chord) != nil {shortcutIssue="That shortcut belongs to another Mend feature or emergency stop.";stopRecording();return nil}
            shortcutIssue=nil
            var m=preferences.mapping(button,reversed:reversed);m[gesture]=BackForthBinding(action:.keyboardShortcut,shortcut:BackForthShortcut(keyCode:event.keyCode,flags:UInt64(flags.rawValue),label:names.filter{flags.contains($0.0)}.map(\.1).joined()+key));preferences.setMapping(m,for:button);preferences.customEnabled=true;stopRecording();return nil
        }
    }
    private func stopRecording(){if let recorder{NSEvent.removeMonitor(recorder)};recorder=nil;recording=nil}
}
