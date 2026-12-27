import AppKit
import ApplicationServices

private final class MouseButtonMonitor {
    private static let syntheticMarker:Int64=0x4D454E44424632
    private var eventTap:CFMachPort?
    private var runLoopSource:CFRunLoopSource?
    private var pickerPaused=false
    private var engine=BackForthGestureEngine()
    private var deadlineTimer:Timer?
    private var timerDeadline:Double?
    private let scrollEngine=BackForthScrollEngine(observeChanges:false)
    private var lastModifiedScroll = -Double.infinity
    private var safetyTripped=false
    private let ownBundle=Bundle.main.bundleIdentifier
    private var testPress:(button:BackForthButton,origin:CGPoint)?
    private var lastTestDirection:BackForthMotionDirection?
    private var lastTestFeedback = -Double.infinity
    private var testCallback:((BackForthButton,BackForthMotionDirection?,Double)->Void)?
    func setGestureTest(_ callback:((BackForthButton,BackForthMotionDirection?,Double)->Void)?){
        if let old=testPress{ignoredRelease.insert(old.button)}
        reset();testPress=nil;lastTestDirection=nil;testCallback=callback
    }
    private var replay:[BackForthButton:(CGPoint,CGEventFlags)]=[:]
    private var ignoredRelease=Set<BackForthButton>()
    private var frontBundle:String?=nil
    private var generation=0
    var preferences=BackForthPreferences.load(from:.standard) {didSet{if oldValue != preferences{reset();configureEngine();cacheRouting()}}}
    var isReversed=UserDefaults.standard.bool(forKey:"reverseButtons") {didSet{if oldValue != isReversed{reset();cacheRouting()}}}
    var onStateChange:(()->Void)?
    var onDiagnostic:((String)->Void)?
    var onSafetyTrip:((String)->Void)?
    var onMendAction:((BackForthAction,BackForthActionPhase)->Void)?
    var nativeRadiaalButtonProvider:(()->Int?)?
    var isRunning:Bool{guard let eventTap,CFMachPortIsValid(eventTap) else{return false};return CGEvent.tapIsEnabled(tap:eventTap)}
    private var excluded=false
    private var excludedIDs=Set<String>()
    private var m4Mapping=BackForthMapping(),m5Mapping=BackForthMapping()
    private func cacheRouting(){
        excludedIDs=Set(preferences.excludedApps.map(\.bundleID))
        excluded=frontBundle.map{excludedIDs.contains($0)} ?? false
        m4Mapping=preferences.effectiveMapping(.m4,reversed:isReversed)
        m5Mapping=preferences.effectiveMapping(.m5,reversed:isReversed)
    }
    private var now:Double{ProcessInfo.processInfo.systemUptime}
    func setFrontBundle(_ bundle:String?){guard frontBundle != bundle else{return};frontBundle=bundle;excluded=bundle.map{excludedIDs.contains($0)} ?? false;if let old=testPress{ignoredRelease.insert(old.button);testPress=nil};reset()}
    private func configureEngine(){engine.holdDelay=preferences.holdDelay;engine.doubleDelay=preferences.doubleDelay;engine.distance=preferences.gestureDistance}
    func start(){
        guard !pickerPaused,!safetyTripped else{return}
        configureEngine();cacheRouting();scrollEngine.startObserving()
        if let tap=eventTap,CFMachPortIsValid(tap){CGEvent.tapEnable(tap:tap,enable:true);onStateChange?();return}
        removeTap()
        let mask:CGEventMask=[CGEventType.otherMouseDown,.otherMouseUp,.otherMouseDragged,.mouseMoved,.scrollWheel].reduce(0){$0 | (CGEventMask(1)<<$1.rawValue)}
        guard let tap=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:{_,type,event,info in
            guard let info else{return Unmanaged.passUnretained(event)}
            return Unmanaged<MouseButtonMonitor>.fromOpaque(info).takeUnretainedValue().handle(type:type,event:event)
        },userInfo:Unmanaged.passUnretained(self).toOpaque())else{onDiagnostic?("Event tap unavailable; check macOS permissions");onStateChange?();return}
        eventTap=tap;let source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0);runLoopSource=source
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes);CGEvent.tapEnable(tap:tap,enable:true)
        onDiagnostic?(isRunning ? "Mouse access enabled":"Mouse monitoring unavailable");onStateChange?()
    }
    private func removeTap(){
        if let source=runLoopSource{CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes)}
        if let tap=eventTap{CGEvent.tapEnable(tap:tap,enable:false)}
        runLoopSource=nil;eventTap=nil
    }
    func stop(){reset();testPress=nil;testCallback=nil;ignoredRelease.removeAll();removeTap();scrollEngine.stopObserving();onStateChange?()}
    func clearSafetyTrip(){safetyTripped=false}
    func setPickerPaused(_ paused:Bool){
        guard pickerPaused != paused else{return};pickerPaused=paused;reset();ignoredRelease.removeAll()
        // Release the interception port rather than re-enabling a stale tap
        // after a privacy permission changes. The controller starts a fresh
        // tap only after checking current trust on resume.
        if paused { removeTap();scrollEngine.stopObserving() }
    }
    private func reset(){
        for b in BackForthButton.allCases where engine.isPressed(b){ignoredRelease.insert(b)}
        generation &+= 1;deliver(engine.cancel());deadlineTimer?.invalidate();deadlineTimer=nil;timerDeadline=nil;replay.removeAll();scrollEngine.cancel()
    }
    private func scheduleDeadline(){
        let deadline=engine.nextDeadline
        guard deadline != timerDeadline else{return}
        deadlineTimer?.invalidate();deadlineTimer=nil;timerDeadline=deadline
        guard let deadline else{return}
        let timer=Timer(timeInterval:max(0.001,deadline-now),repeats:false){[weak self] _ in
            guard let self else{return};self.timerDeadline=nil;self.deadlineTimer=nil
            self.deliver(self.engine.advance(self.now));self.scheduleDeadline()
        };RunLoop.main.add(timer,forMode:.common);deadlineTimer=timer
    }
    private func handle(type:CGEventType,event:CGEvent)->Unmanaged<CGEvent>? {
        let passthrough=Unmanaged.passUnretained(event)
        guard !pickerPaused,!safetyTripped else{return passthrough}
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS disabled the tap for a reason. Fail open rather than
            // automatically re-enabling a possibly stalled interception loop.
            safetyTripped=true
            if let tap=eventTap{CGEvent.tapEnable(tap:tap,enable:false)}
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.stop();self.onSafetyTrip?("Mouse event tap stopped by macOS; BackForth disabled for safety.")
            }
            return passthrough
        }
        // At high mouse report rates almost every callback is ordinary pointer
        // motion. With no side press, test or smooth tail it is provably native.
        // Leave the existing tap mask/interception behavior unchanged.
        if (type == .mouseMoved || type == .otherMouseDragged),
           testPress == nil,!engine.hasPressed,!scrollEngine.hasPendingMotion{return passthrough}
        let marker=event.getIntegerValueField(.eventSourceUserData)
        if marker==Self.syntheticMarker || BackForthScrollEngine.isSyntheticMarker(marker){return passthrough}
        if let callback=testCallback {
            // Live diagnostic only targets Mend itself; no actions are sent
            // and even the regular gesture engine is bypassed while testing.
            if type == .otherMouseUp,let button=BackForthButton(rawValue:Int(event.getIntegerValueField(.mouseEventButtonNumber))),ignoredRelease.remove(button) != nil {return nil}
            guard let ownBundle,frontBundle == ownBundle else{return passthrough}
            if type == .otherMouseDown,let button=BackForthButton(rawValue:Int(event.getIntegerValueField(.mouseEventButtonNumber))){
                if let old=testPress,old.button != button{ignoredRelease.insert(old.button)}
                testPress=(button,event.location);lastTestDirection=nil;lastTestFeedback=now
                DispatchQueue.main.async{callback(button,nil,0)}
                return nil
            }
            if let press=testPress {
                if type == .mouseMoved || type == .otherMouseDragged || type == .otherMouseUp {
                    let dx=Double(event.location.x-press.origin.x),dy=Double(event.location.y-press.origin.y)
                    let direction=BackForthMotionDirection.detect(dx:dx,dy:dy,distance:preferences.gestureDistance)
                    if direction != lastTestDirection || now-lastTestFeedback>=0.05 || type == .otherMouseUp {
                        lastTestDirection=direction;lastTestFeedback=now
                        DispatchQueue.main.async{callback(press.button,direction,hypot(dx,dy))}
                    }
                    if type == .otherMouseUp {
                        if event.getIntegerValueField(.mouseEventButtonNumber)==Int64(press.button.rawValue){testPress=nil;return nil}
                        return passthrough
                    }
                    if type == .otherMouseDragged {event.type = .mouseMoved}
                }
            }
            return passthrough
        }
        if type == .scrollWheel {
            if excluded{return passthrough}
            if engine.hasPressed {
                let delta=event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                let line=event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
                let value=delta != 0 ? delta:Double(line)
                if value != 0 {
                    let result=engine.scroll(up:value>0,at:now);scheduleDeadline()
                    if result.effects.contains(.horizontalScroll){scrollEngine.cancel();redirectScrollHorizontally(event);deliver(result.effects.filter{$0 != .horizontalScroll});return passthrough}
                    deliver(result.effects)
                    if result.consume{scrollEngine.cancel();return nil}
                }
            }
            if !engine.hasPressed,let modified=preferences.modifiedScroll {
                let v=event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
                let line=event.getIntegerValueField(.scrollWheelEventDeltaAxis1)
                let value=v != 0 ? v:Double(line)
                if value != 0, BackForthScrollMath.isDiscrete(continuous:event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,phase:event.getIntegerValueField(.scrollWheelEventScrollPhase),momentum:event.getIntegerValueField(.scrollWheelEventMomentumPhase),modified:false),
                   frontBundle != ownBundle,
                   let binding=modified.binding(flags:event.flags.rawValue,upwards:value>0) {
                    if now-lastModifiedScroll>=0.075{lastModifiedScroll=now;deliver([.action(binding,.trigger)])}
                    scrollEngine.cancel();return nil
                }
            }
            return scrollEngine.handle(event)
        }
        if type == .mouseMoved || type == .otherMouseDragged {
            if scrollEngine.hasPendingMotion{scrollEngine.cancelIfPointerMoved(event.location)}
            if engine.hasPressed && !excluded {
                let dx=Double(event.getIntegerValueField(.mouseEventDeltaX)),dy=Double(event.getIntegerValueField(.mouseEventDeltaY))
                deliver(engine.move(dx:dx,dy:dy,at:now,location:event.location));scheduleDeadline()
            }
            // Keep pointer motion while suppressing an orphan side-button drag when
            // its physical down was intercepted by BackForth.
            if type == .otherMouseDragged,let b=BackForthButton(rawValue:Int(event.getIntegerValueField(.mouseEventButtonNumber))),engine.isPressed(b){event.type = .mouseMoved}
            return passthrough
        }
        guard let b=BackForthButton(rawValue:Int(event.getIntegerValueField(.mouseEventButtonNumber)))else{return passthrough}
        if type == .otherMouseUp {
            if ignoredRelease.remove(b) != nil {return nil}
            guard engine.isPressed(b) else{return passthrough}
            replay[b]=(event.location,event.flags)
            deliver(engine.up(b,at:now));scheduleDeadline();return nil
        }
        if type == .otherMouseDown {
            // A second down without up is a reconnect/driver loss, not a held
            // gesture from the previous device. Recover without executing it.
            if engine.isPressed(b){reset()}
            ignoredRelease.remove(b)
            guard !excluded else{return passthrough}
            // A direct Radiaal trigger owns its physical button regardless
            // of legacy/custom mapping; only one handler may consume it.
            if nativeRadiaalButtonProvider?()==b.rawValue{return passthrough}
            let mapping=b == .m4 ? m4Mapping:m5Mapping
            guard mapping.needsInterception else{return passthrough}
            scrollEngine.cancel();deliver(engine.down(b,at:now,mapping:mapping,location:event.location));scheduleDeadline();return nil
        }
        return passthrough
    }
    private func redirectScrollHorizontally(_ event:CGEvent){
        for (vertical,horizontal):(CGEventField,CGEventField) in [(.scrollWheelEventDeltaAxis1,.scrollWheelEventDeltaAxis2),(.scrollWheelEventPointDeltaAxis1,.scrollWheelEventPointDeltaAxis2),(.scrollWheelEventFixedPtDeltaAxis1,.scrollWheelEventFixedPtDeltaAxis2)] {
            event.setIntegerValueField(horizontal,value:event.getIntegerValueField(horizontal)+event.getIntegerValueField(vertical));event.setIntegerValueField(vertical,value:0)
        }
    }
    private func deliver(_ effects:[BackForthEffect]) {
        // The global event tap only changes tiny state. GUI activation, media events,
        // and any synthetic click/shortcut are posted after the tap callback returns.
        let epoch=generation
        for effect in effects {
            switch effect {
            case .nativeClick(let button):
                guard let snapshot=replay[button] else{continue}
                DispatchQueue.main.async{[weak self] in guard let self,self.generation==epoch else{return};self.postNativeClick(button,snapshot:snapshot)}
            case .action(let binding,let phase):DispatchQueue.main.async{[weak self] in guard let self,phase == .cancelled || self.generation == epoch else{return};self.perform(binding,phase:phase)}
            case .horizontalScroll:break
            }
        }
    }
    private func postNativeClick(_ button:BackForthButton,snapshot:(CGPoint,CGEventFlags)){
        guard !pickerPaused,let b=CGMouseButton(rawValue:UInt32(button.rawValue))else{return}
        let source=CGEventSource(stateID:.privateState)
        for type:CGEventType in [.otherMouseDown,.otherMouseUp] {
            guard let e=CGEvent(mouseEventSource:source,mouseType:type,mouseCursorPosition:snapshot.0,mouseButton:b)else{continue}
            e.setIntegerValueField(.eventSourceUserData,value:Self.syntheticMarker);e.flags=snapshot.1;e.setIntegerValueField(.mouseEventClickState,value:1);e.post(tap:.cgSessionEventTap)
        }
    }
    private func perform(_ binding:BackForthBinding,phase:BackForthActionPhase){
        if [.radiaal,.hairline,.launchpad].contains(binding.action){
            if !pickerPaused || phase == .cancelled {onMendAction?(binding.action,phase)};return
        }
        guard phase == .trigger,!pickerPaused else{return}
        switch binding.action {
        case .back:shortcut(33,.maskCommand)
        case .forward:shortcut(30,.maskCommand)
        case .missionControl:spaceShortcut(126)
        case .spaceLeft:spaceShortcut(123)
        case .spaceRight:spaceShortcut(124)
        case .zoomIn:shortcut(24,.maskCommand)
        case .zoomOut:shortcut(27,.maskCommand)
        case .screenshot:shortcut(21,[.maskCommand,.maskShift])
        case .keyboardShortcut:
            if let s=binding.shortcut {
                let flags=CGEventFlags(rawValue:s.flags),chord=MendShortcutChord(keyCode:s.keyCode,flags:flags)
                // Never synthesize a shortcut owned by another active Mend
                // feature (or the emergency BackForth kill switch).
                if chord == MouseController.emergencyChord || MendShortcutRegistry.shared.conflict(owner:.backForth,chord:chord) != nil{return}
                shortcut(s.keyCode,flags)
            }
        case .volumeUp:mediaKey(0)
        case .volumeDown:mediaKey(1)
        case .mute:mediaKey(7)
        case .playPause:mediaKey(16)
        case .nextTrack:mediaKey(17)
        case .previousTrack:mediaKey(18)
        default:break
        }
    }
    // Mission Control/Spaces are system shortcuts. Restore the explicit
    // modifier sequence used by the earlier working BackForth implementation.
    // If Control is physically held, do not synthesize a release for it.
    private func spaceShortcut(_ code:UInt16){
        let source=CGEventSource(stateID:.hidSystemState)
        let physicalFlags=CGEventSource.flagsState(.hidSystemState)
        let controlWasDown=physicalFlags.contains(.maskControl)
        guard let controlDown=CGEvent(keyboardEventSource:source,virtualKey:59,keyDown:true),
              let arrowDown=CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:true),
              let arrowUp=CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:false),
              let controlUp=CGEvent(keyboardEventSource:source,virtualKey:59,keyDown:false) else{return}
        controlDown.flags=physicalFlags.union(.maskControl)
        arrowDown.flags=physicalFlags.union([.maskControl,.maskSecondaryFn,.maskNumericPad])
        arrowUp.flags=arrowDown.flags
        controlUp.flags=physicalFlags
        let events=controlWasDown ? [arrowDown,arrowUp] : [controlDown,arrowDown,arrowUp,controlUp]
        for e in events {e.setIntegerValueField(.eventSourceUserData,value:Self.syntheticMarker);e.post(tap:.cghidEventTap)}
    }
    private func shortcut(_ code:UInt16,_ flags:CGEventFlags){
        let source=CGEventSource(stateID:.privateState)
        for down in [true,false]{guard let event=CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:down)else{continue};event.flags=flags;event.setIntegerValueField(.eventSourceUserData,value:Self.syntheticMarker);event.post(tap:.cghidEventTap)}
    }
    private func mediaKey(_ key:Int){
        for state in [0xA,0xB] {let data=(key<<16)|(state<<8)
            if let e=NSEvent.otherEvent(with:.systemDefined,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,subtype:8,data1:data,data2:-1)?.cgEvent{e.setIntegerValueField(.eventSourceUserData,value:Self.syntheticMarker);e.post(tap:.cghidEventTap)}
        }
    }
}

@MainActor final class MouseController:NSObject {
    nonisolated static let emergencyChord=MendShortcutChord(keyCode:53,flags:[.maskControl,.maskAlternate,.maskShift])
    static let emergencyLabel="⌃⌥⇧ Esc"
    static let didChange=Notification.Name("MendBackForthStatusChanged")
    private static let enabledKey="mend.backforth.moduleEnabled"
    private let monitor=MouseButtonMonitor()
    private let emergency=MendSingleCarbonShortcut(owner:.backForth,signature:0x4D42464B)
    var onStateChange:(()->Void)?
    var onMendAction:((BackForthAction,BackForthActionPhase)->Void)?{didSet{monitor.onMendAction=onMendAction}}
    var nativeRadiaalButtonProvider:(()->Int?)?{didSet{monitor.nativeRadiaalButtonProvider=nativeRadiaalButtonProvider}}
    var isRunning:Bool{monitor.isRunning}
    var isEnabled:Bool{UserDefaults.standard.object(forKey:Self.enabledKey) as? Bool ?? true}
    var isReversed:Bool{monitor.isReversed}
    var preferences:BackForthPreferences{monitor.preferences}
    var radialButton:Int?{nativeRadiaalButtonProvider?()}
    private(set)var diagnostic="Checking mouse access…"
    private var safetyMessage:String?
    private struct PublishedStatus:Equatable {
        var enabled:Bool;var running:Bool;var reversed:Bool;var diagnostic:String
    }
    private var publishedStatus:PublishedStatus?
    private var emergencyReady=false
    private var started=false
    private var pickerPaused=false
    private var sleeping=false
    private var observers:[NSObjectProtocol]=[]
    private var pendingTimingSave:DispatchWorkItem?
    private var timingSaveGeneration=0
    func updatePreferences(_ preferences:BackForthPreferences){
        let previous=monitor.preferences
        guard preferences != previous else{return}
        monitor.preferences=preferences
        if preferences.differsOnlyInTiming(from:previous){
            pendingTimingSave?.cancel();timingSaveGeneration &+= 1
            let generation=timingSaveGeneration
            let work=DispatchWorkItem{[weak self] in
                guard let self,self.timingSaveGeneration == generation else{return}
                self.flushTimingPreferences()
            }
            pendingTimingSave=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:work)
        }else{flushTimingPreferences()}
        updateStatus()
    }
    func flushTimingPreferences(){
        timingSaveGeneration &+= 1;pendingTimingSave?.cancel();pendingTimingSave=nil
        monitor.preferences.save(to:.standard)
    }
    func resetPreferences(){monitor.isReversed=false;UserDefaults.standard.set(false,forKey:"reverseButtons");updatePreferences(BackForthPreferences());updateStatus()}
    func setEnabled(_ enabled:Bool){
        UserDefaults.standard.set(enabled,forKey:Self.enabledKey)
        if enabled{safetyMessage=nil;monitor.clearSafetyTrip();start()}
        else{stop()}
        updateStatus()
    }
    func start(){
        guard isEnabled,!started else{updateStatus();return};started=true
        monitor.onStateChange={[weak self] in self?.updateStatus()}
        monitor.onDiagnostic={[weak self] message in self?.diagnostic=message}
        monitor.onSafetyTrip={[weak self] message in self?.emergencyDisable(message)}
        emergency.onActivate={[weak self] in self?.emergencyDisable("BackForth stopped by emergency shortcut. Enable it again in Settings.")}
        emergency.onStatus={[weak self] status in
            guard let self else{return}
            self.emergencyReady=status.hasPrefix("Active:")
            if !self.emergencyReady{self.monitor.stop()}
            else{self.resumeIfPermitted()}
            self.updateStatus()
        }
        let workspace=NSWorkspace.shared
        monitor.setFrontBundle(workspace.frontmostApplication?.bundleIdentifier)
        observers.append(workspace.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){[weak self] note in
            let bundle=(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated{self?.monitor.setFrontBundle(bundle);self?.resumeIfPermitted()}
        })
        observers.append(workspace.notificationCenter.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main){[weak self] _ in MainActor.assumeIsolated{self?.sleeping=true;self?.monitor.stop()}})
        observers.append(workspace.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main){[weak self] _ in MainActor.assumeIsolated{self?.sleeping=false;self?.resumeIfPermitted()}})
        observers.append(workspace.notificationCenter.addObserver(forName:NSWorkspace.sessionDidResignActiveNotification,object:nil,queue:.main){[weak self] _ in MainActor.assumeIsolated{self?.sleeping=true;self?.monitor.stop()}})
        observers.append(workspace.notificationCenter.addObserver(forName:NSWorkspace.sessionDidBecomeActiveNotification,object:nil,queue:.main){[weak self] _ in MainActor.assumeIsolated{self?.sleeping=false;self?.resumeIfPermitted()}})
        emergency.start();emergency.apply(enabled:true,chord:Self.emergencyChord,label:Self.emergencyLabel)
        resumeIfPermitted();updateStatus()
    }
    private func resumeIfPermitted(){
        guard started,isEnabled,emergencyReady,!pickerPaused,!sleeping else{return}
        if AXIsProcessTrusted(){if !monitor.isRunning{monitor.start()}}
        else if monitor.isRunning{monitor.stop()}
    }
    private func emergencyDisable(_ message:String){
        safetyMessage=message;setEnabled(false)
    }
    func setGestureTest(_ callback:((BackForthButton,BackForthMotionDirection?,Double)->Void)?){monitor.setGestureTest(callback)}
    func requestPermissionAndStart(){
        guard isEnabled,!pickerPaused,!sleeping else{return}
        if !started{start()}
        let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options){resumeIfPermitted()};updateStatus()
    }
    private func updateStatus(){
        let enabled=isEnabled,running=monitor.isRunning
        if !enabled{diagnostic=safetyMessage ?? "BackForth off"}
        else if pickerPaused{diagnostic="Mouse controls paused during system permissions or file selection"}
        else if !emergencyReady{diagnostic="Emergency shortcut unavailable; interception kept off"}
        else if running{diagnostic=preferences.customizing ? "Custom mouse gestures active":"Default BackForth gestures"}
        else if AXIsProcessTrusted(){diagnostic="Mouse monitoring unavailable"}
        else{diagnostic="Mouse input blocked; enable Mend access"}
        let status=PublishedStatus(enabled:enabled,running:running,reversed:isReversed,diagnostic:diagnostic)
        // The global menu has no timing slider values; publishing each drag
        // sample needlessly rebuilt settings/menu snapshots.
        guard status != publishedStatus else{return}
        publishedStatus=status
        onStateChange?();NotificationCenter.default.post(name:Self.didChange,object:self)
    }
    @objc func toggleReverse(){
        var p=preferences
        if !p.customizing{monitor.isReversed.toggle();UserDefaults.standard.set(monitor.isReversed,forKey:"reverseButtons");updateStatus();return}
        var a=p.mapping(.m4,reversed:isReversed),b=p.mapping(.m5,reversed:isReversed)
        if a.click.action == .native{a.click=BackForthBinding(action:.back)}
        if b.click.action == .native{b.click=BackForthBinding(action:.forward)}
        p.customEnabled=true;p.setMapping(b,for:.m4);p.setMapping(a,for:.m5)
        monitor.isReversed.toggle();UserDefaults.standard.set(monitor.isReversed,forKey:"reverseButtons");updatePreferences(p)
    }
    @objc func openAccessibilitySettings(){if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"){NSWorkspace.shared.open(url)}}
    func setPickerPaused(_ paused:Bool){guard pickerPaused != paused else{return};pickerPaused=paused;monitor.setPickerPaused(paused);if !paused{resumeIfPermitted()};updateStatus()}
    func stop(){
        if pendingTimingSave != nil{flushTimingPreferences()}
        guard started || monitor.isRunning else{return};started=false;emergencyReady=false
        emergency.onStatus=nil;emergency.stop();observers.forEach{NSWorkspace.shared.notificationCenter.removeObserver($0)};observers=[];monitor.stop()
    }
}
