import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

@MainActor final class ExtendedDockItemCache {
    static let shared=ExtendedDockItemCache()
        private var names=ExtendedDockPathCache<String>()
    // Empty string represents a missing identifier without repeating bundle I/O.
    private var identifiers=ExtendedDockPathCache<String>()
    func icon(_ path:String)->NSImage{MendApplicationIndex.shared.visibleIcon(forPath:path)}
    func name(_ path:String)->String{names.value(for:path){FileManager.default.displayName(atPath:path)}}
    func bundleID(_ path:String)->String?{
        let id=identifiers.value(for:path){Bundle(url:URL(fileURLWithPath:path))?.bundleIdentifier ?? ""}
        return id.isEmpty ? nil:id
    }
}

@MainActor private final class ExtendedDockDropView:NSView {
    var receive:(([URL],CGPoint)->Bool)?
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) ? .copy : []
    }
    override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool { true }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        let objects = sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) ?? []
        let urls = objects.compactMap {$0 as? URL}
        return receive?(urls,convert(sender.draggingLocation,from:nil)) ?? false
    }
}
@MainActor private final class ExtendedDockDragButton:NSButton,NSDraggingSource {
    var pinnedPath:String?
    private var pressLocation:CGPoint?
    override func mouseDown(with event:NSEvent) {
        guard pinnedPath != nil else {super.mouseDown(with:event);return}
        pressLocation=event.locationInWindow
    }
    override func mouseDragged(with event:NSEvent) {
        guard let pinnedPath,let origin=pressLocation,
              hypot(event.locationInWindow.x-origin.x,event.locationInWindow.y-origin.y)>5 else{return}
        pressLocation=nil
        let item=NSDraggingItem(pasteboardWriter:URL(fileURLWithPath:pinnedPath) as NSURL)
        item.setDraggingFrame(bounds,contents:image)
        beginDraggingSession(with:[item],event:event,source:self)
    }
    override func mouseUp(with event:NSEvent) {
        guard pressLocation != nil else{return}
        pressLocation=nil
        if bounds.contains(convert(event.locationInWindow,from:nil)),let action { NSApp.sendAction(action,to:target,from:self) }
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation {.copy}
}

@MainActor private final class ExtendedDockPanel:NSPanel{
    var scrollHandler:((NSEvent)->Bool)?
    override func sendEvent(_ event:NSEvent){
        if event.type == .scrollWheel,scrollHandler?(event) == true{return}
        super.sendEvent(event)
    }
}

@MainActor final class ExtendedDockController:NSObject,NSWindowDelegate {
    private var options=ExtendedDockOptions.load()
    private var panel:NSPanel?
    private var settings:NSWindow?
    private var timer:Timer?
    private var layout:ExtendedDockLayout?
    private var lastGeometry=Date.distantPast
    private var visibility = ExtendedDockVisibility()
    private var fullscreen = false
    private var spaceTransitionUntil = Date.distantPast
    private var fastTimer = false
    private var selectedScreenID: UInt32?
    private var nativeEdgeBands:[(UInt32,CGRect)]=[]
    private var observedFrames:[(UInt32,CGRect)]=[]
    private var lastPointerInside=false
    private var lastNativeFrame: CGRect?
    private var nativeFramesSnapshot:[CGRect]=[]
    private var nativeProbeBusy=false
    private var nativeProbeEpoch=0
    private var lastNativeProbe=Date.distantPast
    private let nativeWorker=DispatchQueue(label:"mend.extended-dock.native",qos:.utility)
    private var lastDockGeometryCheck = Date.distantPast
    private var mouseObserver: Any?
    private var localMouseObserver: Any?
    private var buttons:[NSButton]=[]
    private var indicators:[Int:NSView]=[:]
    private var glassView:NSVisualEffectView?
    private var lastMagnification:ExtendedDockMagnification?
    private var lastHoverUpdate=Date.distantPast
    private var displayObserver:NSObjectProtocol?
    private var workspaceObservers:[NSObjectProtocol]=[]
    private var lastRunning=Set<String>()
    private var displayedPaths:[String]=[]
    private var visibleCount=0
    private var hasOverflow=false
    private var scrollState=ExtendedDockScrollState()
    private var scrollThumb:NSView?
    private var pendingAppearance:Task<Void,Never>?
    private var pendingGeometry:Task<Void,Never>?
    private var pendingWorkspaceRefresh:Task<Void,Never>?
    private var pickerActive=false
    private var pickerPaused=false
    private var eligibilityPaths:[String]=[]
    private var eligibilityNativePaths=Set<String>()
    private var eligibilityNativeIDs=Set<String>()
    private var eligibilityResult:[String]=[]
    private lazy var dockPrefs=UserDefaults(suiteName:"com.apple.dock")
    var isEnabled:Bool {options.enabled}
    func start(){
        guard displayObserver==nil,options.enabled,!options.paths.isEmpty else{return}
        displayObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.spaceChanged()}}
        for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification,NSWorkspace.didActivateApplicationNotification]{workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:name,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.workspaceChanged()}})}
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.spaceChanged()}})
        mouseObserver=NSEvent.addGlobalMonitorForEvents(matching:[.mouseMoved,.leftMouseDragged]){[weak self] _ in self?.mouseNearDock()}
        localMouseObserver=NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseDragged,.mouseExited]){[weak self] event in
            self?.mouseNearDock()
            return event
        }
        refresh(force:true)
    }
    func stop(){pendingAppearance?.cancel();pendingAppearance=nil;pendingGeometry?.cancel();pendingGeometry=nil;pendingWorkspaceRefresh?.cancel();pendingWorkspaceRefresh=nil;options.save();if let mouseObserver {NSEvent.removeMonitor(mouseObserver);self.mouseObserver=nil};if let localMouseObserver {NSEvent.removeMonitor(localMouseObserver);self.localMouseObserver=nil};lastMagnification=nil;buttons=[];indicators=[:];scrollThumb=nil;scrollState.reset();glassView=nil;lastNativeFrame=nil;nativeEdgeBands=[];observedFrames=[];lastPointerInside=false;displayedPaths=[];lastRunning=[];eligibilityPaths=[];eligibilityNativePaths=[];eligibilityNativeIDs=[];eligibilityResult=[];nativeProbeEpoch += 1;nativeProbeBusy=false;nativeFramesSnapshot=[];lastNativeProbe=Date.distantPast;timer?.invalidate();timer=nil;retirePanel();layout=nil;visibility.reset();fullscreen=false;spaceTransitionUntil = .distantPast;selectedScreenID=nil;if let displayObserver{NotificationCenter.default.removeObserver(displayObserver);self.displayObserver=nil};for token in workspaceObservers{NSWorkspace.shared.notificationCenter.removeObserver(token)};workspaceObservers=[]}
    private func configureTimer(fast: Bool) {
        guard fast else { timer?.invalidate(); timer=nil; fastTimer=false; return }
        guard timer == nil || !fastTimer else { return }
        timer?.invalidate(); fastTimer = true
        timer=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true){[weak self] _ in Task{@MainActor in self?.tick()}}
        timer?.tolerance=0.05
    }
    private var effectiveAutoHide=false
    private var effectiveMagnification=true
    private var effectiveScale:CGFloat=1.6
    private func refreshNativeBehavior(){
        effectiveAutoHide=options.matchNativeBehavior==true ? (dockPrefs?.bool(forKey:"autohide") ?? false):options.autoHide
        effectiveMagnification=options.matchNativeBehavior==true ? (dockPrefs?.bool(forKey:"magnification") ?? false):(options.magnificationEnabled ?? true)
        effectiveScale=CGFloat(options.magnificationScale ?? 1.6)
        if options.matchNativeBehavior==true {
            let tile=dockPrefs?.double(forKey:"tilesize") ?? 0,large=dockPrefs?.double(forKey:"largesize") ?? 0
            if tile>0,large>0{effectiveScale=CGFloat(min(2,max(1.1,large/tile)))}
        }
    }
    private func effectivePosition(_ orientation:String)->ExtendedDockPosition {
        guard options.matchNativeBehavior == true else{return options.position}
        if orientation=="left"{return .leftEdge};if orientation=="right"{return .rightEdge}
        return options.position == .besideRight || options.position == .rightEdge ? .besideRight:.besideLeft
    }
    private func spaceChanged() {
        guard !pickerPaused,!pickerActive,options.enabled else{return}
        // Hide immediately for a real Space/display transition, but coalesce
        // the burst of system callbacks and reuse the existing panel whenever
        // the final geometry is unchanged.
        if spaceTransitionUntil<=Date(){visibility.reset();panel?.orderOut(nil)}
        spaceTransitionUntil=Date().addingTimeInterval(0.35)
        pendingGeometry?.cancel()
        pendingGeometry=Task{[weak self] in
            try? await Task.sleep(nanoseconds:180_000_000)
            guard !Task.isCancelled,let self else{return}
            self.pendingGeometry=nil;self.refresh(force:false)
        }
        configureTimer(fast:true)
    }
    private func workspaceChanged(){
        guard !pickerPaused,!pickerActive,options.enabled else{return}
        pendingWorkspaceRefresh?.cancel()
        pendingWorkspaceRefresh=Task{[weak self] in
            try? await Task.sleep(nanoseconds:180_000_000)
            guard !Task.isCancelled,let self else{return}
            self.pendingWorkspaceRefresh=nil
            if self.pendingGeometry==nil{self.refresh(force:false)}
        }
    }
    private func fullscreenOnDisplay(_ screen: NSScreen) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return fullscreen }
        let display = CGDisplayBounds(CGDirectDisplayID(screenID(screen)))
        guard !display.isEmpty else { return false }
        return windows.contains { item in
            guard let pid=(item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  (item[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds=item[kCGWindowBounds as String] as? [String:Any],
                  let rect=CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return false }
            return ExtendedDockVisibility.coversDisplay(window:rect,display:display)
        }
    }
    private func screenID(_ screen:NSScreen)->UInt32{(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0}
    private func selectedScreen(nativeFrames:[CGRect],orientation:String)->NSScreen? {
        let screens=NSScreen.screens
        let displays=screens.map{NativeDockDisplay(id:screenID($0),frame:$0.frame,visible:$0.visibleFrame)}
        let id=NativeDockDisplaySelection.resolve(displays:displays,requested:options.selectedDisplay,previous:selectedScreenID,primary:CGMainDisplayID(),nativeFrames:nativeFrames,orientation:orientation)
        return screens.first{screenID($0)==id}
    }
    nonisolated private func axAttribute(_ e:AXUIElement,_ key:String)->CFTypeRef?{var raw:CFTypeRef?;AXUIElementSetMessagingTimeout(e,0.12);guard AXUIElementCopyAttributeValue(e,key as CFString,&raw) == .success else{return nil};return raw}
    nonisolated private func axFrame(_ e:AXUIElement,top:CGFloat)->CGRect?{guard let p=axAttribute(e,kAXPositionAttribute as String),let s=axAttribute(e,kAXSizeAttribute as String),CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID() else{return nil};var point=CGPoint.zero,size=CGSize.zero;guard AXValueGetValue(p as! AXValue,.cgPoint,&point),AXValueGetValue(s as! AXValue,.cgSize,&size) else{return nil};return CGRect(x:point.x,y:top-point.y-size.height,width:size.width,height:size.height)}
    private func requestNativeFrames() {
        guard !nativeProbeBusy,Date().timeIntervalSince(lastNativeProbe)>0.6,
              AXIsProcessTrusted(),let app=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first else{return}
        nativeProbeBusy=true;lastNativeProbe=Date()
        let pid=app.processIdentifier,epoch=nativeProbeEpoch
        let top=NSScreen.screens.first(where:{screenID($0)==CGMainDisplayID()})?.frame.maxY ?? 0
        nativeWorker.async{[weak self] in
            guard let self else{return}
            let root=AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root,0.12)
            let frames=(self.axAttribute(root,kAXChildrenAttribute as String) as? [AXUIElement] ?? []).prefix(40)
                .filter{(self.axAttribute($0,kAXRoleAttribute as String) as? String)=="AXList"}
                .compactMap{self.axFrame($0,top:top)}
            DispatchQueue.main.async{[weak self] in
                guard let self,self.nativeProbeEpoch==epoch else{return}
                self.nativeProbeBusy=false
                guard self.options.enabled,!self.pickerPaused,!self.pickerActive else{return}
                if frames != self.nativeFramesSnapshot{self.nativeFramesSnapshot=frames;self.refresh(force:false,probeNative:false)}
            }
        }
    }
    private func nativeFrame(screen:NSScreen,frames:[CGRect],orientation:String)->CGRect? {
        if let actual=frames.compactMap({NativeDockGeometry.anchored($0,screen:screen.frame,orientation:orientation)}).first{return actual}
        // With an explicitly chosen different monitor, do not invent a Dock
        // there if real geometry places it on another display.
        if !frames.isEmpty,NSScreen.screens.contains(where:{other in
            frames.contains{NativeDockGeometry.anchored($0,screen:other.frame,orientation:orientation) != nil}
        }) {return nil}
        let display=NativeDockDisplay(id:screenID(screen),frame:screen.frame,visible:screen.visibleFrame)
        guard options.selectedDisplay==0 || display.reservedEdge(orientation:orientation)>20 || screenID(screen)==CGMainDisplayID() else{return nil}
        let size=CGFloat(max(32,dockPrefs?.integer(forKey:"tilesize") ?? 48))
        let apps=dockPrefs?.array(forKey:"persistent-apps")?.count ?? 10,others=dockPrefs?.array(forKey:"persistent-others")?.count ?? 3
        let recent=(dockPrefs?.bool(forKey:"show-recents") ?? true) ? 3:0
        let count=apps+others+recent+4,thickness=size+24
        if orientation=="left" || orientation=="right" {let length=min(screen.frame.height-12,CGFloat(count)*(size+8));return CGRect(x:orientation=="left" ? screen.frame.minX:screen.frame.maxX-thickness,y:screen.frame.midY-length/2,width:thickness,height:length)}
        let length=min(screen.frame.width-12,CGFloat(count)*(size+8)+20)
        return CGRect(x:screen.frame.midX-length/2,y:screen.frame.minY,width:length,height:thickness)
    }
    private func eligiblePaths(_ paths:[String])->[String]{
        let items=dockPrefs?.array(forKey:"persistent-apps") as? [[String:Any]] ?? []
        var pathsInDock=Set<String>(),idsInDock=Set<String>()
        for item in items {guard let tile=item["tile-data"] as? [String:Any] else{continue};if let id=tile["bundle-identifier"] as? String{idsInDock.insert(id)};if let file=tile["file-data"] as? [String:Any],let raw=file["_CFURLString"] as? String{if let u=URL(string:raw),u.isFileURL{pathsInDock.insert(u.path)}else if raw.hasPrefix("/"){pathsInDock.insert(raw)}}}
        if eligibilityPaths==paths && eligibilityNativePaths==pathsInDock && eligibilityNativeIDs==idsInDock{return eligibilityResult}
        eligibilityPaths=paths;eligibilityNativePaths=pathsInDock;eligibilityNativeIDs=idsInDock
        eligibilityResult=ExtendedDockOptions.eligiblePaths(paths,nativePaths:pathsInDock,nativeIDs:idsInDock,bundleID:{ExtendedDockItemCache.shared.bundleID($0)})
        return eligibilityResult
    }
    private func runningIDs()->Set<String>{Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))}
    private func mouseNearDock() {
        guard !pickerPaused,!pickerActive,options.enabled,!options.paths.isEmpty else{return}
        let p=NSEvent.mouseLocation
        let inside=layout?.activationZone().contains(p)==true || panel?.frame.insetBy(dx:-5,dy:-5).contains(p)==true
        let pointed=nativeEdgeBands.first(where:{$0.1.contains(p)})
        // Away from any dock edge or active surface, do not inspect displays,
        // preferences, timers, or AX on every global mouse movement.
        guard inside || lastPointerInside || pointed != nil else{return}
        let wasInside=lastPointerInside;lastPointerInside=inside
        let now=Date()
        if inside || wasInside {
            if effectiveAutoHide || fullscreen || panel?.isVisible != true { updateVisibility(now:now) }
            else{updateMagnification()}
        }
        guard let pointed,now.timeIntervalSince(lastDockGeometryCheck)>0.65 else{return}
        lastDockGeometryCheck=now
        guard let display=observedFrames.first(where:{$0.0==pointed.0}) else{return}
        let orientation=dockPrefs?.string(forKey:"orientation") ?? "bottom"
        let nearEdge:Bool = orientation=="left" ? p.x-display.1.minX<90 :
            orientation=="right" ? display.1.maxX-p.x<90 : p.y-display.1.minY<90
        guard nearEdge else{return}
        if pointed.0 != selectedScreenID || now.timeIntervalSince(lastGeometry)>1.5 { refresh(force:false) }
    }
    private func tick() {
        guard !pickerPaused,!pickerActive,options.enabled,pendingGeometry==nil else { return }
        let now=Date()
        if spaceTransitionUntil != .distantPast && now >= spaceTransitionUntil {
            if now >= spaceTransitionUntil { spaceTransitionUntil = .distantPast }
            refresh(force:false)
        } else { updateVisibility(now:now) }
    }
    private func updateVisibility(now: Date = Date()) {
        guard let panel,let layout else { return }
        let p=NSEvent.mouseLocation
        let transitioning = now < spaceTransitionUntil
        let show=visibility.update(autoHide:effectiveAutoHide,fullscreen:fullscreen,transitioning:transitioning,
                                   atEdge:layout.revealZone().contains(p),
                                   inside:layout.activationZone().contains(p) || panel.frame.insetBy(dx:-5,dy:-5).contains(p),
                                   now:now.timeIntervalSinceReferenceDate)
        if show && !panel.isVisible { panel.orderFrontRegardless() }
        else if !show && panel.isVisible { panel.orderOut(nil); applyMagnification(nil) }
        if show { updateMagnification() }
        let auto = effectiveAutoHide || fullscreen
        let atEdge = layout.revealZone().contains(p)
        let inside = layout.activationZone().contains(p) || panel.frame.insetBy(dx:-5,dy:-5).contains(p)
        // Dwell/dismiss need a short timer only during an actual transition.
        configureTimer(fast:transitioning || (auto && ((!show && atEdge) || (show && !inside))))
    }
    private func refresh(force:Bool,probeNative:Bool=true) {
        guard !pickerPaused,!pickerActive else{return}
        guard options.enabled,!options.paths.isEmpty else{retirePanel();configureTimer(fast:false);return}
        refreshNativeBehavior()
        let orientation=dockPrefs?.string(forKey:"orientation") ?? "bottom"
        // Actual edge cache rebuilt only on geometry refresh. Include all
        // physical edges so changing Dock orientation takes effect on hover.
        observedFrames=NSScreen.screens.map{(screenID($0),$0.frame)}
        nativeEdgeBands=observedFrames.flatMap{ item -> [(UInt32,CGRect)] in
            let f=item.1,d:CGFloat=90,id=item.0
            return [(id,CGRect(x:f.minX,y:f.minY,width:min(d,f.width),height:f.height)),
                    (id,CGRect(x:max(f.minX,f.maxX-d),y:f.minY,width:min(d,f.width),height:f.height)),
                    (id,CGRect(x:f.minX,y:f.minY,width:f.width,height:min(d,f.height)))]
        }
        let allowed=eligiblePaths(options.paths)
        let pinsChanged=allowed != displayedPaths
        displayedPaths=allowed
        if allowed.isEmpty {
            retirePanel();layout=nil;buttons=[];indicators=[:];glassView=nil;lastMagnification=nil;scrollThumb=nil;scrollState.reset();configureTimer(fast:false);return
        }
        if probeNative { requestNativeFrames() }
        let frames=nativeFramesSnapshot
        guard let screen=selectedScreen(nativeFrames:frames,orientation:orientation) else {panel?.orderOut(nil);return}
        let id=screenID(screen)
        if selectedScreenID != id { selectedScreenID=id;visibility.reset();panel?.orderOut(nil);Diagnostics.log("EXTENDED_DOCK display changed id=\(id)") }
        lastGeometry=Date();fullscreen=fullscreenOnDisplay(screen)
        let native=nativeFrame(screen:screen,frames:frames,orientation:orientation);lastNativeFrame=native;let nativeSize=dockPrefs?.integer(forKey:"tilesize") ?? 0;let icon=options.matchNativeSize && nativeSize>0 ? CGFloat(min(72,max(26,nativeSize))):CGFloat(options.iconSize)
        let fit=ExtendedDockFit.make(screen:screen.frame,visible:screen.visibleFrame,native:native,position:effectivePosition(orientation),count:displayedPaths.count,iconSize:icon,spacing:CGFloat(options.spacing),mode:options.fitMode ?? .adaptive)
        let new=fit.layout,running=runningIDs().intersection(Set(displayedPaths.compactMap{ExtendedDockItemCache.shared.bundleID($0)}))
        let changed=layout?.frame != new.frame || layout?.position != new.position || lastRunning != running || pinsChanged || visibleCount != fit.visibleCount || hasOverflow != fit.hasOverflow
        visibleCount=fit.visibleCount;hasOverflow=fit.hasOverflow;layout=new;lastRunning=running
        if options.fitMode == .scroll {scrollState.reconcile(total:displayedPaths.count,visible:visibleCount)}
        else{scrollState.reset()}
        if force || changed || panel==nil { retirePanel();panel=makePanel(layout:new,running:running) }
        updateVisibility()
    }
    private func retirePanel() {
        guard let retiring=panel else{return}
        retiring.orderOut(nil);panel=nil
        DispatchQueue.main.async{retiring.contentView=nil;retiring.close()}
    }
    private func makePanel(layout:ExtendedDockLayout,running:Set<String>)->NSPanel {
        buttons=[];indicators=[:];scrollThumb=nil;lastMagnification=nil
        let popup=ExtendedDockPanel(contentRect:layout.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        popup.isOpaque=false;popup.backgroundColor = .clear;popup.hasShadow=true;popup.level = .statusBar;popup.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle];popup.isReleasedWhenClosed=false;popup.hidesOnDeactivate=false;popup.acceptsMouseMovedEvents=true
        let glass=NSVisualEffectView(frame:CGRect(origin:.zero,size:layout.frame.size));glass.material = .popover;glass.state = .active;glass.blendingMode = .behindWindow;glass.wantsLayer=true;glass.layer?.cornerRadius=CGFloat(options.cornerRadius);glass.layer?.masksToBounds=true;glass.layer?.borderWidth=0.8;glass.layer?.borderColor=NSColor.white.withAlphaComponent(0.27).cgColor;glass.alphaValue=CGFloat(options.opacity)
        let root=ExtendedDockDropView(frame:CGRect(origin:.zero,size:layout.frame.size))
        root.registerForDraggedTypes([.fileURL])
        root.receive={[weak self] urls,point in self?.receiveDrop(urls,at:point) ?? false}
        root.addSubview(glass);glassView=glass;popup.contentView=root
        popup.scrollHandler={[weak self] event in self?.handleScroll(event) ?? false}
        populateItems(root:root,layout:layout,running:running)
        popup.setFrame(layout.frame,display:false);return popup
    }
    private func populateItems(root:NSView,layout:ExtendedDockLayout,running:Set<String>){
        buttons.forEach{$0.removeFromSuperview()};indicators.values.forEach{$0.removeFromSuperview()};scrollThumb?.removeFromSuperview()
        buttons=[];indicators=[:];scrollThumb=nil
        let indices=scrollState.range(total:displayedPaths.count,visible:visibleCount)
        for (i,absoluteIndex) in indices.enumerated(){let path=displayedPaths[absoluteIndex];let box=lastMagnification?.tiles[i] ?? layout.tileFrame(i);let icon=ExtendedDockItemCache.shared.icon(path);let button=ExtendedDockDragButton(frame:box);button.image=icon;button.target=self;button.action=#selector(openItem(_:));button.pinnedPath=path;button.frame=box;button.imageScaling = .scaleProportionallyUpOrDown;button.isBordered=false;button.bezelStyle = .inline;button.tag=absoluteIndex;button.toolTip=ExtendedDockItemCache.shared.name(path);button.setAccessibilityLabel(ExtendedDockItemCache.shared.name(path));let menu=NSMenu();let remove=NSMenuItem(title:"Remove from Extended Dock",action:#selector(removeItem(_:)),keyEquivalent:"");remove.target=self;remove.representedObject=path;menu.addItem(remove);button.menu=menu;root.addSubview(button);buttons.append(button)
            if options.indicators,let id=ExtendedDockItemCache.shared.bundleID(path),running.contains(id){let mark=NSView(frame:layout.vertical ? CGRect(x:3,y:box.midY-2,width:4,height:4):CGRect(x:box.midX-2,y:4,width:4,height:4));mark.wantsLayer=true;mark.layer?.cornerRadius=2;mark.layer?.backgroundColor=NSColor.labelColor.withAlphaComponent(0.85).cgColor;root.addSubview(mark);indicators[i]=mark}
        }
        if hasOverflow{
            let more=NSButton(image:NSImage(systemSymbolName:"ellipsis",accessibilityDescription:"More apps") ?? NSImage(),target:self,action:#selector(showOverflow(_:)))
            more.frame=lastMagnification?.tiles[visibleCount] ?? layout.tileFrame(visibleCount)
            more.isBordered=false;more.bezelStyle = .inline;more.contentTintColor = .labelColor
            more.imageScaling = .scaleProportionallyDown
            more.toolTip="More apps (\(displayedPaths.count-visibleCount))"
            more.setAccessibilityLabel("More apps")
            root.addSubview(more);buttons.append(more)
        }
        if options.fitMode == .scroll,visibleCount<displayedPaths.count{
            let thumb=NSView()
            thumb.wantsLayer=true;thumb.layer?.cornerRadius=1;thumb.layer?.backgroundColor=NSColor.secondaryLabelColor.withAlphaComponent(0.65).cgColor
            root.addSubview(thumb);scrollThumb=thumb
            updateScrollThumb(frame:lastMagnification?.glass ?? CGRect(origin:.zero,size:layout.frame.size))
        }
    }
    private func receiveDrop(_ urls:[URL],at point:CGPoint)->Bool {
        let paths=urls.filter{ $0.isFileURL && FileManager.default.fileExists(atPath:$0.path) }.map(\.path)
        guard !paths.isEmpty else{return false}
        var next=options
        let target=buttons.first(where:{$0.frame.contains(point)}).flatMap{ displayedPaths.indices.contains($0.tag) && ($0 is ExtendedDockDragButton) ? displayedPaths[$0.tag] : nil }
        if let source=paths.first,paths.count==1,next.paths.contains(source) {
            if let target{next.paths=ExtendedDockPinEdit.move(source,before:target,in:next.paths)}
            else{next.paths.removeAll{$0==source};next.paths.append(source)}
        }else{
            next.paths=ExtendedDockPinEdit.append(paths,to:next.paths,eligible:eligiblePaths)
            if let target{for source in paths{next.paths=ExtendedDockPinEdit.move(source,before:target,in:next.paths)}}
        }
        guard next != options else{return false}
        apply(next);return true
    }
    private func handleScroll(_ event:NSEvent)->Bool{
        guard options.fitMode == .scroll,visibleCount<displayedPaths.count,
              let layout,let root=panel?.contentView else{return false}
        if event.phase == .began{scrollState.resetGesture()}
        let horizontal=event.scrollingDeltaX,vertical=event.scrollingDeltaY
        let raw=layout.vertical ? (abs(vertical)>=abs(horizontal) ? vertical:horizontal):(abs(horizontal)>=abs(vertical) ? horizontal:vertical)
        if scrollState.advance(delta:-raw,precise:event.hasPreciseScrollingDeltas,total:displayedPaths.count,visible:visibleCount){
            populateItems(root:root,layout:layout,running:lastRunning)
        }
        return true
    }
    private func updateScrollThumb(frame:CGRect){
        guard let thumb=scrollThumb,let layout,displayedPaths.count>visibleCount else{return}
        let ratio=CGFloat(visibleCount)/CGFloat(displayedPaths.count)
        let progress=CGFloat(scrollState.offset)/CGFloat(max(1,displayedPaths.count-visibleCount))
        let length=(layout.vertical ? frame.height:frame.width)-16
        let span=max(4,length*ratio),travel=max(0,length-span)
        thumb.frame=layout.vertical ? CGRect(x:1.5,y:8+travel*(1-progress),width:2,height:span):CGRect(x:8+travel*progress,y:1.5,width:span,height:2)
    }
    private func updateMagnification(){
        guard let panel,let layout,panel.isVisible else{return}
        let now=Date()
        let p=NSEvent.mouseLocation
        let active=effectiveMagnification &&
            (layout.frame.insetBy(dx:-1,dy:-1).contains(p) || panel.frame.insetBy(dx:-1,dy:-1).contains(p))
        if !active,lastMagnification?.frame == layout.frame {return}
        guard !active || now.timeIntervalSince(lastHoverUpdate)>=1.0/60 else{return}
        lastHoverUpdate=now
        applyMagnification(active ? p:nil)
    }
    private func applyMagnification(_ pointer:CGPoint?){
        guard let panel,let layout else{return}
        let result=layout.magnified(pointer:pointer,maximum:effectiveScale,native:lastNativeFrame)
        guard result != lastMagnification else{return}
        lastMagnification=result
        // Resize the entire glass container with its app icons and hit targets.
        // No icon protrudes outside the glass, including on vertical Docks.
        panel.setFrame(result.frame,display:false)
        panel.contentView?.frame=CGRect(origin:.zero,size:result.frame.size)
        glassView?.frame=result.glass
        updateScrollThumb(frame:result.glass)
        for (i,box) in result.tiles.enumerated() where buttons.indices.contains(i){
            buttons[i].frame=box
            if let mark=indicators[i]{
                mark.frame=layout.vertical ? CGRect(x:result.glass.minX+3,y:box.midY-2,width:4,height:4):CGRect(x:box.midX-2,y:4,width:4,height:4)
            }
        }
    }
    @objc private func showOverflow(_ sender:NSButton){
        let menu=NSMenu()
        for path in displayedPaths.dropFirst(visibleCount){
            let item=NSMenuItem(title:ExtendedDockItemCache.shared.name(path),action:#selector(openOverflowItem(_:)),keyEquivalent:"")
            item.target=self;item.representedObject=path
            if let icon=ExtendedDockItemCache.shared.icon(path).copy() as? NSImage{icon.size=NSSize(width:18,height:18);item.image=icon}
            menu.addItem(item)
        }
        menu.popUp(positioning:nil,at:CGPoint(x:sender.bounds.midX,y:sender.bounds.maxY),in:sender)
    }
    @objc private func openOverflowItem(_ sender:NSMenuItem){
        guard let path=sender.representedObject as? String,displayedPaths.contains(path) else{return}
        let url=URL(fileURLWithPath:path)
        if FileManager.default.fileExists(atPath:path){NSWorkspace.shared.open(url)}else{NSSound.beep()}
    }
    @objc private func openItem(_ sender:NSButton){
        guard displayedPaths.indices.contains(sender.tag) else{return}
        let url=URL(fileURLWithPath:displayedPaths[sender.tag]);var directory:ObjCBool=false
        guard FileManager.default.fileExists(atPath:url.path,isDirectory:&directory) else{NSSound.beep();return}
        if directory.boolValue,url.pathExtension.lowercased() != "app" {showStack(url,anchor:sender)}
        else{NSWorkspace.shared.open(url)}
    }
    private func showStack(_ folder:URL,anchor:NSButton) {
        DispatchQueue.global(qos:.userInitiated).async{[weak self,weak anchor] in
            let contents=(try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? []
            let urls=Array(contents.sorted(by:{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}).prefix(80))
            DispatchQueue.main.async{[weak self,weak anchor] in
                guard let self,let anchor,self.options.enabled,anchor.window===self.panel else{return}
                let menu=NSMenu(title:folder.lastPathComponent)
                let open=NSMenuItem(title:"Open in Finder",action:#selector(ExtendedDockController.openStackEntry(_:)),keyEquivalent:"")
                open.target=self;open.representedObject=folder;menu.addItem(open);menu.addItem(.separator())
                for url in urls {
                    let item=NSMenuItem(title:FileManager.default.displayName(atPath:url.path),action:#selector(ExtendedDockController.openStackEntry(_:)),keyEquivalent:"")
                    item.target=self;item.representedObject=url
                    if let image=ExtendedDockItemCache.shared.icon(url.path).copy() as? NSImage{image.size=NSSize(width:18,height:18);item.image=image}
                    menu.addItem(item)
                }
                menu.popUp(positioning:nil,at:CGPoint(x:anchor.bounds.midX,y:anchor.bounds.maxY),in:anchor)
            }
        }
    }
    @objc private func openStackEntry(_ item:NSMenuItem){if let url=item.representedObject as? URL{NSWorkspace.shared.open(url)}}
    @objc private func removeItem(_ sender:NSMenuItem){guard let p=sender.representedObject as? String else{return};var updated=options;updated.paths.removeAll{$0==p};apply(updated);settings?.contentView=NSHostingView(rootView:settingsView())}
    var settingsConfiguration:ExtendedDockOptions{options}
    func settingsDisplays()->[(UInt32,String)]{NSScreen.screens.map{(screenID($0),$0.localizedName)}}
    func applySettings(_ newOptions:ExtendedDockOptions){apply(newOptions)}
    func eligibleSettingsPaths(_ paths:[String])->[String]{eligiblePaths(paths)}
    func browseSettingsItems(completion:@escaping ([String])->Void){browseItems(completion:completion)}
    var nativePreviewConfiguration:NativeDockPreviewConfiguration {
        let prefs=dockPrefs
        let items=prefs?.array(forKey:"persistent-apps") as? [[String:Any]] ?? []
        var paths=["/System/Library/CoreServices/Finder.app"]
        for item in items {
            guard let tile=item["tile-data"] as? [String:Any],let file=tile["file-data"] as? [String:Any],let raw=file["_CFURLString"] as? String else{continue}
            if let url=URL(string:raw),url.isFileURL{paths.append(url.path)}else if raw.hasPrefix("/"){paths.append(raw)}
        }
        var seen=Set<String>();paths=paths.filter{seen.insert($0).inserted}
        if paths.count==1 && items.isEmpty{paths += ["/Applications/Safari.app","/System/Applications/Calendar.app","/System/Applications/Notes.app"]}
        let size=prefs?.integer(forKey:"tilesize") ?? 0
        return NativeDockPreviewConfiguration(paths:paths,orientation:prefs?.string(forKey:"orientation") ?? "bottom",tileSize:CGFloat(size>0 ? min(72,max(26,size)):48))
    }
    func setPickerPaused(_ paused:Bool){
        guard pickerPaused != paused else{return}
        pickerPaused=paused
        if paused{pendingGeometry?.cancel();pendingGeometry=nil;pendingWorkspaceRefresh?.cancel();pendingWorkspaceRefresh=nil;spaceTransitionUntil = .distantPast;visibility.reset();panel?.orderOut(nil);applyMagnification(nil)}
        else if !pickerActive{refresh(force:false)}
    }
    private func browseItems(completion:@escaping ([String])->Void){
        guard !pickerActive else{return}
        pickerActive=true
        let picker=NSOpenPanel();picker.title="Add to Extended Dock";picker.prompt="Add"
        picker.allowsMultipleSelection=true;picker.canChooseFiles=true;picker.canChooseDirectories=true
        picker.treatsFilePackagesAsDirectories=false;picker.directoryURL=URL(fileURLWithPath:"/Applications")
        let finish:(NSApplication.ModalResponse)->Void={[weak self] result in
            Task{@MainActor in
                guard let self else{return}
                self.pickerActive=false
                if result == .OK{completion(picker.urls.map(\.path))}
                self.refresh(force:false)
            }
        }
        MendNativePicker.present(picker,owner:NSApp.keyWindow ?? settings,completion:finish)
    }
    private func apply(_ value:ExtendedDockOptions){
        var n=value;n.normalize()
        guard n != options else{return}
        pendingAppearance?.cancel();pendingAppearance=nil
        if options.fitMode != n.fitMode {scrollState.reset()}
        if options.selectedDisplay != n.selectedDisplay {selectedScreenID=nil}
        let restart=options.enabled != n.enabled || options.autoHide != n.autoHide || options.paths.isEmpty != n.paths.isEmpty
        options=n
        NotificationCenter.default.post(name:DockSettingsUpdates.extended,object:nil)
        if restart{options.save();stop();start();return}
        // Coalesce slider and selection changes. The in-window preview remains
        // immediate; the native panel is rebuilt once after a short quiet period.
        pendingAppearance=Task{[weak self] in
            try? await Task.sleep(nanoseconds:80_000_000)
            guard !Task.isCancelled,let self else{return}
            self.options.save();self.refresh(force:true);self.pendingAppearance=nil
        }
    }
    private func settingsView()->ExtendedDockSettings{
        ExtendedDockSettings(options:options,displays:NSScreen.screens.map{(screenID($0),$0.localizedName)},onChange:{[weak self] in self?.apply($0)},add:{[weak self] completion in self?.browseItems(completion:completion)},eligible:{[weak self] paths in self?.eligiblePaths(paths) ?? []})
    }
    @objc func openSettings(){if settings==nil {let w=NSWindow(contentRect:CGRect(x:0,y:0,width:530,height:650),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false);w.title="Extended Dock";w.delegate=self;w.isReleasedWhenClosed=false;w.center();settings=w};settings?.contentView=NSHostingView(rootView:settingsView());settings?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)} 
    func windowWillClose(_ notification:Notification){
        guard let window=notification.object as? NSWindow,settings===window else{return}
        settings=nil
        DispatchQueue.main.async{window.contentView=nil;window.delegate=nil}
    }

}
