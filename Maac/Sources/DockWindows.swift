import AppKit
@preconcurrency import ApplicationServices
import ScreenCaptureKit
import SwiftUI

private final class DockClickGate: @unchecked Sendable {
    private let lock=NSLock()
    private var enabled=true
    func cancel(){lock.lock();enabled=false;lock.unlock()}
    func allowed()->Bool{lock.lock();defer{lock.unlock()};return enabled}
}
private struct DockTarget {
    let app: NSRunningApplication
    let pointer: NSPoint
    let iconFrame:CGRect?
}

private final class DockWindowEntry {
    let element: AXUIElement
    let title: String
    let frame: CGRect?
    let minimized: Bool
    let fullscreen:Bool?
    var image: NSImage?

    init(element: AXUIElement, title: String, frame: CGRect?, minimized: Bool, fullscreen:Bool?=nil) {
        self.element = element
        self.title = title
        self.frame = frame
        self.minimized = minimized
        self.fullscreen=fullscreen
    }
}

private final class FlippedDockView: NSView {
    override var isFlipped: Bool { true }
}

private final class DockWindowRow: NSView {
    private let imageView = NSImageView()
    private let previewRect: NSRect
    private let titleLabel = NSTextField(labelWithString: "")
    private var tracking: NSTrackingArea?
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?
    var onZoom: (() -> Void)?

    init(frame: NSRect, entry: DockWindowEntry, fallbackIcon: NSImage, isFront: Bool, options:DockPreviewOptions,thumbnailHeight:CGFloat) {
        previewRect = NSRect(x:6,y:frame.height-thumbnailHeight-4,width:frame.width-12,height:thumbnailHeight-6)
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        layer?.borderColor = (isFront ? NSColor.controlAccentColor.withAlphaComponent(0.6):NSColor.white.withAlphaComponent(0.16)).cgColor
        layer?.borderWidth = isFront ? 1.15:0.65
        let backdrop=NSView(frame:previewRect);backdrop.wantsLayer=true
        backdrop.layer?.cornerRadius=8
        backdrop.layer?.backgroundColor=NSColor.labelColor.withAlphaComponent(0.07).cgColor
        backdrop.layer?.masksToBounds=true
        addSubview(backdrop)
        imageView.image = entry.image ?? fallbackIcon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 7
        imageView.layer?.masksToBounds = true
        imageView.frame = entry.image == nil ? NSRect(x:previewRect.midX-21,y:previewRect.midY-21,width:42,height:42):previewRect
        addSubview(imageView)

        if options.showTitles {
            let y=options.showActions ? 28.0:7.0
            titleLabel.frame = NSRect(x:10,y:y,width:frame.width-20,height:17)
            titleLabel.stringValue=entry.title
            titleLabel.font = .systemFont(ofSize:12,weight:.medium)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingMiddle
            addSubview(titleLabel)
        }
        if entry.minimized || entry.fullscreen==true {
            let badge=NSTextField(labelWithString:entry.minimized ? "Minimized":"Full screen")
            badge.font = .systemFont(ofSize:10,weight:.medium)
            badge.textColor = .secondaryLabelColor
            badge.frame=NSRect(x:10,y:frame.height-22,width:80,height:15)
            badge.wantsLayer=true
            badge.layer?.backgroundColor=NSColor.windowBackgroundColor.withAlphaComponent(0.8).cgColor
            badge.layer?.cornerRadius=5;addSubview(badge)
        }
        if options.showActions {
            let fullscreenSymbol=entry.fullscreen==true ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right"
            let actions:[(String,String,Selector)] = [("xmark","Close window",#selector(closeWindow)),(entry.minimized ? "arrow.uturn.backward":"minus",entry.minimized ? "Restore window":"Minimize window",#selector(minimizeWindow)),(fullscreenSymbol,entry.fullscreen==true ? "Exit full screen":"Enter full screen / zoom",#selector(zoomWindow))]
            for (i,act) in actions.enumerated() {
                let b=NSButton(image:NSImage(systemSymbolName:act.0,accessibilityDescription:act.1) ?? NSImage(),target:self,action:act.2)
                b.frame=NSRect(x:10+CGFloat(i)*27,y:4,width:25,height:22)
                b.isBordered=false;b.bezelStyle = .inline;b.toolTip=act.1
                b.contentTintColor = .secondaryLabelColor
                addSubview(b)
            }
            if isFront {
                let dot=NSView(frame:NSRect(x:frame.width-15,y:12,width:5,height:5));dot.wantsLayer=true;dot.layer?.cornerRadius=2.5
                dot.layer?.backgroundColor=NSColor.controlAccentColor.cgColor;addSubview(dot)
            }
        }
        setAccessibilityLabel(entry.title)
    }
    required init?(coder: NSCoder) { nil }
    func setImage(_ image: NSImage) {imageView.frame=previewRect;imageView.image=image}
    @objc private func closeWindow(){onClose?()}
    @objc private func minimizeWindow(){onMinimize?()}
    @objc private func zoomWindow(){onZoom?()}
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect:bounds,options:[.mouseEnteredAndExited,.activeAlways],owner:self)
        if let tracking {addTrackingArea(tracking)}
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event:NSEvent){layer?.backgroundColor=NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor}
    override func mouseExited(with event:NSEvent){layer?.backgroundColor=NSColor.white.withAlphaComponent(0.08).cgColor}
    override func mouseUp(with event:NSEvent){if bounds.contains(convert(event.locationInWindow,from:nil)){onSelect?()}}
}

/// Shared Now Playing controls: a command is sent only if this exact app
/// is still the system's actual player. No per-app scripts or second stream.
@MainActor private struct DockMediaControlsView:View {
    @ObservedObject var store:SystemMediaStore
    let bundleID:String
    var body:some View {
        VStack(spacing:2) {
            if let track=store.snapshot(preferredSource:bundleID) {
                HStack(spacing:5) {
                    VStack(alignment:.leading,spacing:2) {
                        Text(track.title.isEmpty ? track.sourceName:track.title).font(.caption.weight(.semibold)).lineLimit(1)
                        if !track.artist.isEmpty {Text(track.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
                    }
                    Spacer(minLength:4)
                    commandButton(track.controls.backward,symbol:track.controls.backward==18 ? "gobackward.15":"backward.end.fill",label:track.controls.backward==18 ? "Back 15 seconds":"Previous track")
                    commandButton(track.controls.playPause,symbol:track.playing ? "pause.fill":"play.fill",label:track.playing ? "Pause":"Play")
                    commandButton(track.controls.forward,symbol:track.controls.forward==17 ? "goforward.15":"forward.end.fill",label:track.controls.forward==17 ? "Forward 15 seconds":"Next track")
                }
                if let issue=store.commandIssue {Text(issue).foregroundStyle(.secondary).font(.caption2).lineLimit(1)}
            }else{
                HStack(spacing:6){
                    Image(systemName:"waveform")
                    switch store.status {
                    case .inactive,.loading:Text("Checking playback…")
                    case .unavailable:Text("Playback unavailable")
                    default:Text("No active media from this app")
                    }
                    Spacer(minLength:0)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal,8).padding(.vertical,4)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:9))
    }
    private func commandButton(_ command:Int?,symbol:String,label:String)->some View {
        Button {
            guard let command,let track=store.snapshot(preferredSource:bundleID),
                  track.commands.contains(command),store.busyCommand==nil else{return}
            store.send(command)
        } label:{
            Group {
                if let command,store.busyCommand==command{ProgressView().controlSize(.mini)}
                else{Image(systemName:symbol).font(.system(size:12,weight:.semibold))}
            }.frame(width:24,height:26)
        }.buttonStyle(.plain).disabled(command==nil || store.busyCommand != nil)
            .help(label).accessibilityLabel(label)
    }
}

@MainActor
final class DockWindowsController: NSObject, NSWindowDelegate {
    private let preferenceKey = "dockWindowPreviewsEnabled"
    private var options = DockPreviewOptions.load()
    var mediaStore:SystemMediaStore?
    private var subscribedMedia=false
    private var settingsWindow:NSWindow?
    private var captureTask:Task<Void,Never>?
    private var captureRefreshWork:DispatchWorkItem?
    private var pointerRestingInPanel=false
    private var windowActionTask:Task<Void,Never>?
    private var pickerPaused=false
    private let fullscreenAttribute="AXFullScreen"
    private var lastCaptureAt=Date.distantPast
    private var previewMode=false
    private var previewUntil=Date.distantPast
    private var timer: Timer?
    private var mouseMonitor: Any?
    private var screenObserver:NSObjectProtocol?
    private var activationBands:[CGRect]=[]
    private var displayFrames:[CGRect]=[]
    private var dockOrientation="bottom"
    private var lastOrientationCheck=Date.distantPast
    private var localMouseMonitor: Any?
    private var clickMonitor: Any?
    private var frontmostObserver: NSObjectProtocol?
    private var lastActivePID: pid_t?
    private var lastActivationAt = Date.distantPast
    private var lastClick: Date = .distantPast
    private var hoverPID: pid_t?
    private var hoverWasActive = false
    private var toggledWindows: [pid_t: [AXUIElement]] = [:]
    private var running = false
    private var clickGate=DockClickGate()
    private let axWorker=DispatchQueue(label:"mend.dock-preview.ax",qos:.userInitiated)
    private var probeBusy=false
    private var probeEpoch=0
    private var lastDockTarget:DockTarget?
    private var windowScanPID:pid_t?
    private var rejectedPID: pid_t?
    private var dismissedUntil: Date = .distantPast
    private var panel: NSPanel?
    private var rows: [DockWindowRow] = []
    private var entries: [DockWindowEntry] = []
    private var currentPID: pid_t?
    private var pendingPID: pid_t?
    private var pendingSince = Date.distantPast
    private var lastInside = Date.distantPast
    private var generation = 0
    private var lastProbePointer: NSPoint?
    private var lastProbeAt = Date.distantPast
    private var lastAccessibility:Bool?

    var isEnabled: Bool { UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true }

    func start() {
        guard !running, isEnabled else { return }
        running = true
        clickGate=DockClickGate()
        lastAccessibility = AXIsProcessTrusted()
        updateActivationBands()
        screenObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.updateActivationBands()}}
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            self?.armNearDock()
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.armNearDock(); return event
        }
        configureClickObservation()
        Diagnostics.log("DOCK_WINDOWS start enabled=\(isEnabled) accessibility=\(AXIsProcessTrusted()) screenCapture=\(CGPreflightScreenCaptureAccess())")
        armNearDock()
    }
    private func configureClickObservation(){
        guard running,options.clickActiveToMinimize==true else {
            if let clickMonitor{NSEvent.removeMonitor(clickMonitor);self.clickMonitor=nil}
            if let frontmostObserver{NSWorkspace.shared.notificationCenter.removeObserver(frontmostObserver);self.frontmostObserver=nil}
            lastActivePID=nil;hoverPID=nil;hoverWasActive=false;toggledWindows.removeAll()
            return
        }
        if frontmostObserver==nil{
            lastActivePID=NSWorkspace.shared.frontmostApplication?.processIdentifier
            frontmostObserver=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){[weak self] notification in
                if let app=notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication{
                    Task{@MainActor in
                        guard let self else{return}
                        if self.lastActivePID != app.processIdentifier {
                            self.lastActivePID=app.processIdentifier;self.lastActivationAt=Date()
                        }
                    }
                }
            }
        }
        // Listen only: never suppress or inject a system Dock click.
        if clickMonitor==nil{
            clickMonitor=NSEvent.addGlobalMonitorForEvents(matching:.leftMouseDown){[weak self] _ in self?.dockClicked()}
        }
    }

    /// Global mouse events take only a few rectangle comparisons. The
    /// native Dock can change orientation without notice, so cache all sides;
    /// actual hit testing still occurs only on the correct current side.
    private func updateActivationBands(){
        displayFrames=NSScreen.screens.map(\.frame)
        dockOrientation=UserDefaults(suiteName:"com.apple.dock")?.string(forKey:"orientation") ?? "bottom"
        lastOrientationCheck=Date()
        activationBands=displayFrames.flatMap{ f -> [CGRect] in
            let d:CGFloat=145
            return [CGRect(x:f.minX,y:f.minY,width:min(d,f.width),height:f.height),
                    CGRect(x:max(f.minX,f.maxX-d),y:f.minY,width:min(d,f.width),height:f.height),
                    CGRect(x:f.minX,y:f.minY,width:f.width,height:min(d,f.height))]
        }
    }
    private func pointerNearDock(_ pointer: NSPoint) -> Bool {
        guard let frame=displayFrames.first(where:{$0.contains(pointer)}) else{return false}
        switch dockOrientation {
        case "left": return pointer.x-frame.minX<145
        case "right": return frame.maxX-pointer.x<145
        default:return pointer.y-frame.minY<145
        }
    }
    private func armNearDock() {
        guard running, !pickerPaused, !previewMode else { return }
        let point=NSEvent.mouseLocation
        if restOverPanel(point:point){return}
        let candidate=activationBands.contains(where:{$0.contains(point)})
        if candidate,Date().timeIntervalSince(lastOrientationCheck)>2 {
            dockOrientation=UserDefaults(suiteName:"com.apple.dock")?.string(forKey:"orientation") ?? "bottom"
            lastOrientationCheck=Date()
        }
        guard (candidate && pointerNearDock(point)) || panel?.isVisible == true || pendingPID != nil else {
            timer?.invalidate(); timer = nil
            return
        }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer?.tolerance = 0.035
    }
    private func dockClicked() {
        let pointer = NSEvent.mouseLocation
        let now = Date()
        guard running, !pickerPaused, !previewMode, options.clickActiveToMinimize == true,
              now.timeIntervalSince(lastClick) > 0.35,
              AXIsProcessTrusted(), pointerNearDock(pointer) else { return }
        // Capture activation state at the click, not when asynchronous AX
        // hit-testing finishes. A click on a different app must remain native.
        let active = lastActivePID
        let stableActive = now.timeIntervalSince(lastActivationAt) > 0.35
        lastClick = now
        let epoch = probeEpoch
        if let target = lastDockTarget, let anchor = target.iconFrame,
           anchor.insetBy(dx: -3, dy: -3).contains(pointer) {
            toggleDockTarget(target, clickAt: now, active: active,
                             stableActive: stableActive, epoch: epoch)
            return
        }
        // A fast click may precede the hover timer. Resolve the real Dock
        // item once, only on the explicit click; no new polling or event
        // suppression and no Accessibility work on the input callback.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let quartz = DockPreviewPlacement.quartzPoint(pointer, primaryTop: top)
        let dockPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").map(\.processIdentifier))
        let apps = NSWorkspace.shared.runningApplications, config = options
        axWorker.async { [weak self] in
            guard let self else { return }
            let target = self.dockTarget(at: pointer, quartzPoint: quartz, primaryTop: top, dockPIDs: dockPIDs, apps: apps, options: config)
            DispatchQueue.main.async { [weak self] in
                guard let self, let target, self.probeEpoch == epoch, self.lastClick == now else { return }
                self.toggleDockTarget(target, clickAt: now, active: active,
                                      stableActive: stableActive, epoch: epoch)
            }
        }
    }

    private func toggleDockTarget(_ target: DockTarget, clickAt: Date, active: pid_t?, stableActive: Bool, epoch: Int) {
        guard running, !pickerPaused, !previewMode, options.clickActiveToMinimize == true,
              probeEpoch == epoch, lastClick == clickAt,
              !target.app.isTerminated else { return }
        let app = target.app
        let pid = app.processIdentifier
        let gate=clickGate
        if let previous = toggledWindows.removeValue(forKey: pid) {
            axWorker.async { [weak self] in
                guard let self else{return}
                for window in previous.prefix(12) {
                    guard gate.allowed() else{return}
                    guard self.attribute(window,kAXMinimizedAttribute as String) as? Bool == true else{continue}
                    _=AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,kCFBooleanFalse)
                }
            }
            return
        }
        guard active == pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              (stableActive || (hoverPID == pid && hoverWasActive)) else { return }
        let context=ownWindowFrames(pid:pid)
        // Do not block or consume the native mouse event. Scan on a bounded worker.
        axWorker.async { [weak self] in
            guard let self else{return}
            let windows=self.accessibleWindows(pid:pid,context:context).filter{!$0.minimized && $0.fullscreen != true}
            DispatchQueue.main.asyncAfter(deadline:.now()+0.16){[weak self] in
                guard let self,self.running,!self.pickerPaused,self.probeEpoch==epoch,self.options.clickActiveToMinimize==true,
                      self.lastClick == clickAt, NSWorkspace.shared.frontmostApplication?.processIdentifier==pid else{return}
                self.axWorker.async{[weak self] in
                    let minimized=windows.prefix(12).compactMap{entry->AXUIElement? in
                        guard gate.allowed() else{return nil}
                        return AXUIElementSetAttributeValue(entry.element,kAXMinimizedAttribute as CFString,kCFBooleanTrue) == .success ? entry.element:nil
                    }
                    DispatchQueue.main.async{
                        guard let self,self.probeEpoch==epoch else{return}
                        Diagnostics.log("DOCK_WINDOWS click minimize candidates=\(windows.count) changed=\(minimized.count)")
                        if !minimized.isEmpty{self.toggledWindows[pid]=minimized}
                        if self.toggledWindows.count>16{self.toggledWindows.removeAll()}
                        self.pendingPID=nil;self.rejectedPID=nil;self.dismissedUntil=Date().addingTimeInterval(0.65);self.hide()
                    }
                }
            }
        }
    }

    func stop() {
        running = false
        clickGate.cancel()
        probeEpoch += 1; probeBusy=false;lastDockTarget=nil;windowScanPID=nil
        timer?.invalidate(); timer = nil
        for token in [mouseMonitor, localMouseMonitor, clickMonitor].compactMap({$0}) { NSEvent.removeMonitor(token) }
        mouseMonitor = nil; localMouseMonitor = nil; clickMonitor = nil
        if let screenObserver {NotificationCenter.default.removeObserver(screenObserver);self.screenObserver=nil}
        activationBands=[];displayFrames=[]
        if let frontmostObserver { NSWorkspace.shared.notificationCenter.removeObserver(frontmostObserver); self.frontmostObserver = nil }
        toggledWindows.removeAll(); lastActivePID = nil
        lastAccessibility = nil
        windowActionTask?.cancel();windowActionTask=nil
        lastProbePointer = nil;pendingPID = nil;rejectedPID = nil
        hide()
    }

    func toggle() {
        UserDefaults.standard.set(!isEnabled, forKey: preferenceKey)
        if isEnabled { start() } else { stop() }
        Diagnostics.log("DOCK_WINDOWS enabled=\(isEnabled)")
        NotificationCenter.default.post(name:DockSettingsUpdates.preview,object:nil)
    }

    func setPickerPaused(_ paused:Bool){
        guard pickerPaused != paused else{return}
        pickerPaused=paused
        clickGate.cancel();clickGate=DockClickGate()
        probeEpoch += 1;probeBusy=false;lastDockTarget=nil;windowScanPID=nil
        pendingPID=nil;lastProbePointer=nil
        if paused{timer?.invalidate();timer=nil;hide()} else {armNearDock()}
    }
    var onboardingPreviewOptions: DockPreviewOptions { options }
    func updateOnboardingPreview(_ edit: (inout DockPreviewOptions) -> Void) {
        var next = options; edit(&next); applyPreviewOptions(next)
    }
    private func applyPreviewOptions(_ newValue:DockPreviewOptions){
        var next=newValue;next.normalize();guard next != options else{return}
        options=next;options.save();configureClickObservation();clickGate.cancel();clickGate=DockClickGate();probeEpoch += 1;probeBusy=false;lastDockTarget=nil;windowScanPID=nil;rejectedPID=nil;pendingPID=nil;hide();armNearDock()
        NotificationCenter.default.post(name:DockSettingsUpdates.preview,object:nil)
    }
    func unifiedSettingsView(extendedDock:ExtendedDockController)->UnifiedDockSettingsView{
        UnifiedDockSettingsView(previewOptions:options,extendedOptions:extendedDock.settingsConfiguration,previewEnabled:isEnabled,
            native:extendedDock.nativePreviewConfiguration,displays:extendedDock.settingsDisplays(),
            applyPreview:{[weak self] value in self?.applyPreviewOptions(value)},
            setPreviewEnabled:{[weak self] enabled in if let self,self.isEnabled != enabled{self.toggle()}},
            applyExtended:{[weak extendedDock] value in extendedDock?.applySettings(value)},
            readPreview:{[weak self] in (self?.options ?? DockPreviewOptions(),self?.isEnabled ?? false)},
            readExtended:{[weak extendedDock] in extendedDock?.settingsConfiguration ?? ExtendedDockOptions()},
            preview:{[weak self] in self?.showDemo()},requestAccessibility:{[weak self] in self?.requestAccessibilityAccess()},requestCapture:{[weak self] in self?.requestCaptureAccess()},
            browse:{[weak extendedDock] completion in extendedDock?.browseSettingsItems(completion:completion)},eligible:{[weak extendedDock] paths in extendedDock?.eligibleSettingsPaths(paths) ?? []})
    }

    @objc func requestAccessibilityAccess() {
        let granted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary)
        Diagnostics.log("DOCK_WINDOWS accessibilityRequest granted=\(granted)")
        if !granted, let settingsURL = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(settingsURL)
        }
        // Force a new target probe after permissions are granted; the running
        // timer also detects the change without restarting the preview feature.
        lastProbePointer=nil;pendingPID=nil;lastAccessibility=nil
    }

    @objc func requestCaptureAccess() {
        let granted = CGRequestScreenCaptureAccess()
        Diagnostics.log("DOCK_WINDOWS screenCaptureRequest granted=\(granted)")
        let alert = NSAlert()
        alert.messageText = granted ? "Window thumbnails enabled" : "Allow Screen Recording for Mend"
        alert.informativeText = granted
            ? "Hover an app in the Dock to see its windows. If thumbnails do not appear yet, restart Mend."
            : "Open System Settings → Privacy & Security → Screen Recording, allow Mend, then restart Mend. Window titles still work without this permission."
        alert.runModal()
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let window=NSWindow(contentRect:NSRect(x:0,y:0,width:520,height:650),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.title="Dock Settings";window.delegate=self;window.isReleasedWhenClosed=false;window.center()
            window.contentView=NSHostingView(rootView:DockPreviewSettings(options:options,onChange:{[weak self] value in
                self?.applyPreviewOptions(value)
            },preview:{[weak self] in self?.showDemo()},requestAccessibility:{[weak self] in self?.requestAccessibilityAccess()},requestCapture:{[weak self] in self?.requestCaptureAccess()}))
            settingsWindow=window
        }
        settingsWindow?.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }

    func windowWillClose(_ notification:Notification){
        guard let window=notification.object as? NSWindow,settingsWindow===window else{return}
        settingsWindow=nil
        DispatchQueue.main.async{window.contentView=nil;window.delegate=nil}
    }

    private func poll() {
        guard !pickerPaused else{return}
        if windowActionTask != nil {return}
        if previewMode {
            if Date() > previewUntil {hide()}
            return
        }
        guard running else { hide();timer?.invalidate();timer=nil;return }
        let pointer = NSEvent.mouseLocation
        let now = Date()
        guard now >= dismissedUntil else { return }
        if !pointerNearDock(pointer), panel?.isVisible != true, pendingPID == nil { timer?.invalidate(); timer = nil; return }
        let trusted=AXIsProcessTrusted()
        if lastAccessibility != trusted {
            lastAccessibility=trusted;pendingPID=nil;rejectedPID=nil;lastDockTarget=nil;lastProbePointer=nil
            Diagnostics.log("DOCK_WINDOWS accessibility changed granted=\(trusted)")
        }
        guard trusted else { hide();timer?.invalidate();timer=nil;return }
        if restOverPanel(point:pointer){return}
        if lastProbePointer == pointer {
            if let target=lastDockTarget { handleTarget(target) }
            else if !probeBusy && panel?.isVisible != true {timer?.invalidate();timer=nil}
            else if !probeBusy && now.timeIntervalSince(lastInside)>options.dismissDelay{hide();timer?.invalidate();timer=nil}
            return
        }
        guard !probeBusy else{return}
        guard pointerNearDock(pointer) else {
            lastProbePointer=pointer;lastDockTarget=nil;handleTarget(nil);return
        }
        lastProbePointer=pointer;lastProbeAt=now;probeBusy=true
        let primaryTop=NSScreen.screens.first?.frame.maxY ?? 0
        let quartzPoint=DockPreviewPlacement.quartzPoint(pointer,primaryTop:primaryTop)
        let dockPIDs=Set(NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").map(\.processIdentifier))
        let apps=NSWorkspace.shared.runningApplications
        let config=options,epoch=probeEpoch
        axWorker.async{[weak self] in
            guard let self else{return}
            let target=self.dockTarget(at:pointer,quartzPoint:quartzPoint,primaryTop:primaryTop,dockPIDs:dockPIDs,apps:apps,options:config)
            DispatchQueue.main.async{[weak self] in
                guard let self,self.probeEpoch==epoch,self.running,!self.pickerPaused else{return}
                self.probeBusy=false
                let current=NSEvent.mouseLocation
                // Pointer may have moved during a sluggish AX response.
                guard abs(current.x-pointer.x)<4,abs(current.y-pointer.y)<4 else{self.lastProbePointer=nil;return}
                self.lastDockTarget=target;self.handleTarget(target)
            }
        }
    }

    private func handleTarget(_ target:DockTarget?) {
        if let target {
            lastInside=Date()
            let pid=target.app.processIdentifier
            if pendingPID != pid {
                if options.clickActiveToMinimize==true{hoverPID=pid;hoverWasActive=(NSWorkspace.shared.frontmostApplication?.processIdentifier == pid)}
                rejectedPID=nil;pendingPID=pid;pendingSince=Date()
                if currentPID != pid {hide()}
            }
            if Date().timeIntervalSince(pendingSince)>=options.hoverDelay,currentPID != pid,rejectedPID != pid {
                show(for:target.app,near:target.pointer,anchor:target.iconFrame)
            }
            if rejectedPID==pid || currentPID==pid {timer?.invalidate();timer=nil}
        }else{
            pendingPID=nil;rejectedPID=nil;hoverPID=nil;hoverWasActive=false
            if Date().timeIntervalSince(lastInside)>options.dismissDelay {hide();timer?.invalidate();timer=nil}
        }
    }

    nonisolated private func dockTarget(at pointer:NSPoint,quartzPoint:CGPoint,primaryTop:CGFloat,
                                       dockPIDs:Set<pid_t>,apps:[NSRunningApplication],options:DockPreviewOptions)->DockTarget? {
        let system=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.12)
        let deadline=Date().addingTimeInterval(0.75)
        var element: AXUIElement?
        if AXUIElementCopyElementAtPosition(system, Float(quartzPoint.x), Float(quartzPoint.y), &element) == .success {
            for _ in 0..<6 {
                guard Date()<deadline, let current = element else { break }
                var pid: pid_t = 0
                if AXUIElementGetPid(current,&pid) == .success,dockPIDs.contains(pid),
                   let app=application(forDockItem:current,apps:apps,options:options) {
                    let anchor=windowFrame(current).map{DockPreviewPlacement.appKitRect($0,primaryTop:primaryTop)}
                    return DockTarget(app:app,pointer:pointer,iconFrame:anchor)
                }
                if let parent = attribute(current,kAXParentAttribute as String),CFGetTypeID(parent)==AXUIElementGetTypeID() {
                    element = (parent as! AXUIElement)
                } else { element=nil }
            }
        }
        // The system-wide hit-test sometimes returns a different overlay or
        // Dock subelement. Inspect the Dock's actual AX item frames instead,
        // but only at the pointer position, not an estimated row of icons.
        for pid in dockPIDs {
            guard Date()<deadline else{return nil}
            let root=AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root,0.12)
            let lists=(attribute(root,kAXChildrenAttribute as String) as? [AXUIElement] ?? []).filter {
                (attribute($0,kAXRoleAttribute as String) as? String) == "AXList"
            }
            for list in lists {
                guard let listFrame=windowFrame(list),listFrame.contains(quartzPoint) else{continue}
                for item in (attribute(list,kAXChildrenAttribute as String) as? [AXUIElement] ?? []).prefix(100) {
                    guard Date()<deadline else{return nil}
                    guard let frame=windowFrame(item),frame.contains(quartzPoint) else{continue}
                    if let app=application(forDockItem:item,apps:apps,options:options){return DockTarget(app:app,pointer:pointer,iconFrame:DockPreviewPlacement.appKitRect(frame,primaryTop:primaryTop))}
                }
            }
        }
        return nil
    }

    nonisolated private func application(forDockItem item:AXUIElement,apps:[NSRunningApplication],options:DockPreviewOptions)->NSRunningApplication? {
        let role=attribute(item,kAXRoleAttribute as String) as? String ?? ""
        let subrole=attribute(item,kAXSubroleAttribute as String) as? String ?? ""
        guard role=="AXDockItem" || subrole=="AXApplicationDockItem" else{return nil}
        let urlValue=attribute(item,"AXURL")
        let url=urlValue as? URL ?? (urlValue as? String).flatMap { raw in
            raw.hasPrefix("/") ? URL(fileURLWithPath:raw):URL(string:raw)
        }
        let title=attribute(item,kAXTitleAttribute as String) as? String
            ?? attribute(item,kAXDescriptionAttribute as String) as? String ?? ""
        let bundleID=url.flatMap { Bundle(url:$0)?.bundleIdentifier }
        let running=apps.first { app in
            guard app.activationPolicy == .regular else{return false}
            if let url,let bundleURL=app.bundleURL,
               bundleURL.standardizedFileURL.resolvingSymlinksInPath()==url.standardizedFileURL.resolvingSymlinksInPath(){return true}
            if let bundleID,app.bundleIdentifier==bundleID{return true}
            return !title.isEmpty && app.localizedName==title
        }
        guard let running,!options.isExcluded(name:running.localizedName,bundleID:running.bundleIdentifier) else{return nil}
        return running
    }

    private func show(for app: NSRunningApplication, near pointer: NSPoint, anchor:CGRect?) {
        let pid=app.processIdentifier
        guard windowScanPID != pid else{return}
        windowScanPID=pid
        let context=ownWindowFrames(pid:pid),epoch=probeEpoch
        axWorker.async{[weak self] in
            guard let self else{return}
            let candidates=self.accessibleWindows(pid:pid,context:context)
            DispatchQueue.main.async{[weak self] in
                guard let self,self.probeEpoch==epoch else{return}
                if self.windowScanPID==pid{self.windowScanPID=nil}
                guard self.running,!self.pickerPaused,self.pendingPID==pid,self.pointerNearDock(NSEvent.mouseLocation) else{return}
                self.present(app:app,near:pointer,anchor:anchor,candidates:candidates)
            }
        }
    }
    private func present(app:NSRunningApplication,near pointer:NSPoint,anchor:CGRect?,candidates raw:[DockWindowEntry]) {
        let candidates=raw.filter {options.showMinimized || !$0.minimized}
        let display = options.currentDisplayOnly == true ? NSScreen.screens.first(where: {$0.frame.contains(pointer)}).flatMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {CGDisplayBounds($0.uint32Value)} } : nil
        if options.currentDisplayOnly == true && display == nil { rejectedPID=app.processIdentifier;hide();return }
        let visibleFrames: [CGRect] = options.currentSpaceOnly == true ?
            (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] ?? []).compactMap {
                guard ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier,
                      ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      let bounds = $0[kCGWindowBounds as String] as? [String:Any] else { return nil }
                return CGRect(dictionaryRepresentation: bounds as CFDictionary)
            } : []
        let filteredWindows = candidates.filter { entry in
            let visible = entry.frame.map { frame in visibleFrames.contains {
                abs($0.minX-frame.minX)<5 && abs($0.minY-frame.minY)<5 && abs($0.width-frame.width)<5 && abs($0.height-frame.height)<5
            }} ?? false
            return DockWindowFilter.include(frame: entry.frame, minimized: entry.minimized, onScreen: visible, display: display, currentSpaceOnly: options.currentSpaceOnly == true)
        }
        // A media player's controls may be visible even when all windows are
        // minimized or the multi-window-only filter hides its cards. Activate
        // only for a supported hovered app or an exact already-known source.
        let sourceID=app.bundleIdentifier.flatMap { id -> String? in
            guard options.showMediaControls ?? true,let mediaStore,
                  (MediaSourceCatalog.knownSources.contains(MediaSourceCatalog.canonical(id)) ||
                   mediaStore.snapshot(preferredSource:id) != nil) else{return nil}
            return id
        }
        let showWindows=DockWindowFilter.shouldShow(count: filteredWindows.count, multipleOnly: options.multipleWindowsOnly == true)
        let windows=showWindows ? filteredWindows:[]
        guard showWindows || sourceID != nil else {
            rejectedPID=app.processIdentifier;hide();return
        }
        if sourceID != nil,let mediaStore,!subscribedMedia{
            subscribedMedia=true;mediaStore.activate(for:.dockPreview)
        }
        entries=windows
        currentPID=app.processIdentifier
        generation += 1
        let bounds=(NSScreen.screens.first(where:{$0.frame.contains(pointer)}) ?? NSScreen.main)?.visibleFrame ?? CGRect(x:0,y:0,width:900,height:600)
        let layout=DockPreviewLayout(count:windows.count,width:bounds.width,height:bounds.height-(sourceID == nil ? 0:58),options:options)
        let popup=makePanel(title:app.localizedName ?? "Windows",icon:app.icon ?? NSWorkspace.shared.icon(forFile:app.bundleURL?.path ?? "/Applications"),windows:windows,layout:layout,app:app,mediaSource:sourceID)
        panel=popup
        position(popup,near:pointer,anchor:anchor)
        popup.orderFrontRegardless()
        Diagnostics.log("DOCK_WINDOWS show layout=cards app=\(app.localizedName ?? "unknown") windows=\(windows.count) columns=\(layout.columns) thumbnails=\(options.showThumbnails && CGPreflightScreenCaptureAccess())")
        lastInside=Date()
        if !windows.isEmpty && options.showThumbnails && CGPreflightScreenCaptureAccess(){loadThumbnails(for:app,generation:generation)}
    }

    private func makePanel(title:String,icon:NSImage,windows:[DockWindowEntry],layout:DockPreviewLayout,app:NSRunningApplication?,mediaSource:String?=nil)->NSPanel {
        let mediaHeight:CGFloat=mediaSource == nil ? 0:58
        let width=mediaSource == nil ? layout.panelWidth:max(260,layout.panelWidth)
        let height=(windows.isEmpty ? 48:layout.panelHeight)+mediaHeight
        let popup=NSPanel(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        popup.isOpaque=false;popup.backgroundColor = .clear;popup.hasShadow=true;popup.level = .popUpMenu
        popup.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        popup.isReleasedWhenClosed=false;popup.acceptsMouseMovedEvents=true
        let surface=NSVisualEffectView(frame:NSRect(x:0,y:0,width:width,height:height))
        surface.material = .popover;surface.state = .active;surface.blendingMode = .behindWindow
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency{surface.blendingMode = .withinWindow}
        surface.wantsLayer=true;surface.layer?.cornerRadius=16;surface.layer?.masksToBounds=true
        surface.layer?.borderWidth=0.8;surface.layer?.borderColor=NSColor.white.withAlphaComponent(0.27).cgColor
        popup.contentView=surface
        let appIcon=NSImageView(frame:NSRect(x:14,y:height-34,width:22,height:22));appIcon.image=icon;appIcon.imageScaling = .scaleProportionallyUpOrDown;surface.addSubview(appIcon)
        let heading=NSTextField(labelWithString:title);heading.frame=NSRect(x:43,y:height-33,width:max(60,width-105),height:21)
        heading.font = .systemFont(ofSize:14,weight:.semibold);heading.textColor = .labelColor;heading.lineBreakMode = .byTruncatingTail;surface.addSubview(heading)
        let counter=NSTextField(labelWithString:"\(windows.count) windows");counter.frame=NSRect(x:width-92,y:height-32,width:80,height:18)
        counter.alignment = .right;counter.font = .systemFont(ofSize:11);counter.textColor = .secondaryLabelColor;surface.addSubview(counter)
        if let mediaSource,let mediaStore {
            let controls=NSHostingView(rootView:DockMediaControlsView(store:mediaStore,bundleID:mediaSource))
            controls.sizingOptions=[]
            controls.frame=CGRect(x:12,y:height-44-mediaHeight,width:width-24,height:mediaHeight-6)
            surface.addSubview(controls)
        }
        guard !windows.isEmpty else {rows=[];return popup}
        let scrollHeight=height-56-mediaHeight
        let scroll=NSScrollView(frame:NSRect(x:(width-layout.contentWidth)/2,y:12,width:layout.contentWidth,height:scrollHeight))
        scroll.drawsBackground=false;scroll.hasVerticalScroller=layout.contentHeight>scrollHeight;scroll.autohidesScrollers=true
        scroll.scrollerStyle = .overlay
        let document=FlippedDockView(frame:NSRect(x:0,y:0,width:layout.contentWidth,height:layout.contentHeight))
        let focus=app.flatMap{attribute(AXUIElementCreateApplication($0.processIdentifier),kAXFocusedWindowAttribute as String)}
        rows=windows.enumerated().map {index,entry in
            let active=focus.map{CFEqual($0,entry.element)} ?? (index==0 && !entry.minimized)
            let row=DockWindowRow(frame:layout.frame(index:index),entry:entry,fallbackIcon:icon,isFront:active,options:options,thumbnailHeight:layout.thumbnailHeight)
            document.addSubview(row)
            if let app {
                row.onSelect={[weak self] in self?.activate(entry,in:app)}
                row.onClose={[weak self] in self?.performWindowButton(entry,attribute:kAXCloseButtonAttribute as String)}
                row.onMinimize={[weak self] in self?.performWindowIntent(.toggleMinimize,entry:entry,app:app)}
                row.onZoom={[weak self] in self?.performWindowIntent(.toggleFullscreen,entry:entry,app:app)}
            }
            return row
        }
        scroll.documentView=document;surface.addSubview(scroll)
        return popup
    }

    private func performWindowButton(_ entry:DockWindowEntry,attribute name:String){
        guard let button=attribute(entry.element,name),CFGetTypeID(button)==AXUIElementGetTypeID() else{NSSound.beep();return}
        let result=AXUIElementPerformAction(button as! AXUIElement,kAXPressAction as CFString)
        if result != .success {NSSound.beep()} else {hide()}
    }

    // Read the current AX state on every action (not the cached card state).
    // Full-screen transitions are asynchronous: wait for the state change
    // before minimizing, with a bounded retry for the animation interval.
    private func performWindowIntent(_ intent:DockWindowIntent,entry:DockWindowEntry,app:NSRunningApplication){
        guard AXIsProcessTrusted(),windowActionTask==nil else{return}
        let element=entry.element
        let full=attribute(element,fullscreenAttribute) as? Bool ?? entry.fullscreen
        let minimized=attribute(element,kAXMinimizedAttribute as String) as? Bool ?? entry.minimized
        let plan=DockWindowActionPlan.steps(intent:intent,fullscreen:full,minimized:minimized)
        hide();pendingPID=nil;lastProbePointer=nil
        windowActionTask=Task { [weak self] in
            guard let self else{return}
            defer{self.windowActionTask=nil}
            var success=true
            for step in plan {
                guard !Task.isCancelled, !app.isTerminated else{return}
                switch step {
                case .setFullscreen(let value):
                    success=await self.setWindowState(element,attribute:self.fullscreenAttribute,value:value,buttonAttribute:kAXZoomButtonAttribute as String)
                    // Even when AXFullScreen already reports the requested
                    // value, the Space animation can still be in progress.
                    if success{try? await Task.sleep(nanoseconds:300_000_000)}
                case .setMinimized(let value):
                    success=await self.setWindowState(element,attribute:kAXMinimizedAttribute as String,value:value,buttonAttribute:value ? kAXMinimizeButtonAttribute as String:nil)
                case .pressZoom:
                    success=self.pressWindowButton(element,attribute:kAXZoomButtonAttribute as String)
                case .raise:
                    _=app.activate(options:[])
                    success=AXUIElementPerformAction(element,kAXRaiseAction as CFString) == .success
                }
                guard success else{break}
            }
            Diagnostics.log("DOCK_WINDOWS windowAction steps=\(plan.count) success=\(success)")
            if !success && !Task.isCancelled{NSSound.beep()}
        }
    }
    private func pressWindowButton(_ element:AXUIElement,attribute name:String)->Bool{
        guard let raw=attribute(element,name),CFGetTypeID(raw)==AXUIElementGetTypeID() else{return false}
        return AXUIElementPerformAction(raw as! AXUIElement,kAXPressAction as CFString) == .success
    }
    private func setWindowState(_ element:AXUIElement,attribute name:String,value:Bool,buttonAttribute:String?) async->Bool{
        // Retry only the idempotent attribute setter; a button action is a
        // toggle and must never be pressed twice for the same requested state.
        for attempt in 0..<3 {
            guard !Task.isCancelled else{return false}
            if (attribute(element,name) as? Bool)==value{return true}
            let result=AXUIElementSetAttributeValue(element,name as CFString,value ? kCFBooleanTrue:kCFBooleanFalse)
            if result == .success {
                for _ in 0..<18 {
                    if (attribute(element,name) as? Bool)==value{return true}
                    guard !Task.isCancelled else{return false}
                    try? await Task.sleep(nanoseconds:100_000_000)
                }
                // A successful set may be animating. Do not toggle a fallback
                // button if the state has already changed to an unknown value.
                return (attribute(element,name) as? Bool)==value
            }
            if attempt==2,let buttonAttribute,pressWindowButton(element,attribute:buttonAttribute){
                for _ in 0..<18 {
                    if (attribute(element,name) as? Bool)==value{return true}
                    guard !Task.isCancelled else{return false}
                    try? await Task.sleep(nanoseconds:100_000_000)
                }
                return (attribute(element,name) as? Bool)==value
            }
            if attempt<2{try? await Task.sleep(nanoseconds:250_000_000)}
        }
        return false
    }

    private func restOverPanel(point:NSPoint)->Bool {
        guard let panel,panel.isVisible,panel.frame.insetBy(dx:-3,dy:-3).contains(point),!previewMode else{
            if pointerRestingInPanel{
                pointerRestingInPanel=false
                captureRefreshWork?.cancel();captureRefreshWork=nil
            }
            return false
        }
        lastInside=Date()
        timer?.invalidate();timer=nil
        if !pointerRestingInPanel{
            pointerRestingInPanel=true
            refreshVisibleThumbnails()
            scheduleCaptureRefresh()
        }
        return true
    }
    private func scheduleCaptureRefresh(){
        guard pointerRestingInPanel,running,!previewMode,!entries.isEmpty,
              options.showThumbnails,options.liveRefresh,CGPreflightScreenCaptureAccess(),
              captureRefreshWork==nil else{return}
        let elapsed=Date().timeIntervalSince(lastCaptureAt)
        let delay=max(captureTask==nil ? 0.08:0.25,3.05-elapsed)
        let work=DispatchWorkItem{[weak self] in
            guard let self else{return}
            self.captureRefreshWork=nil
            guard self.pointerRestingInPanel,self.running,
                  let panel=self.panel,panel.isVisible,panel.frame.insetBy(dx:-3,dy:-3).contains(NSEvent.mouseLocation) else{return}
            self.refreshVisibleThumbnails()
            self.scheduleCaptureRefresh()
        }
        captureRefreshWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }

    private func refreshVisibleThumbnails(){
        guard !entries.isEmpty,options.showThumbnails,options.liveRefresh,captureTask==nil,Date().timeIntervalSince(lastCaptureAt)>3,
              let pid=currentPID,let app=NSRunningApplication(processIdentifier:pid),
              CGPreflightScreenCaptureAccess(),panel?.isVisible==true else{return}
        loadThumbnails(for:app,generation:generation)
    }

    private func demoEntries()->[DockWindowEntry] {
        let titles=["Project overview","Design workspace","Settings"]
        return titles.enumerated().map{index,title in
            let e=DockWindowEntry(element:AXUIElementCreateApplication(getpid()),title:title,frame:nil,minimized:index==2,fullscreen:index==1)
            if options.showThumbnails && index != 2 {
                let image=NSImage(size:NSSize(width:400,height:230));image.lockFocus()
                let colors=index==0 ? [NSColor(srgbRed:0.12,green:0.17,blue:0.26,alpha:1),NSColor(srgbRed:0.3,green:0.46,blue:0.60,alpha:1)] : [NSColor(srgbRed:0.25,green:0.20,blue:0.29,alpha:1),NSColor(srgbRed:0.60,green:0.44,blue:0.53,alpha:1)]
                NSGradient(colors:colors)?.draw(in:NSRect(x:0,y:0,width:400,height:230),angle:35)
                NSColor.white.withAlphaComponent(0.12).setFill();NSBezierPath(roundedRect:NSRect(x:16,y:15,width:78,height:200),xRadius:9,yRadius:9).fill()
                for i in 0..<4{NSColor.white.withAlphaComponent(0.13+CGFloat(i)*0.03).setFill();NSBezierPath(roundedRect:NSRect(x:110,y:177-CGFloat(i)*42,width:270,height:30),xRadius:6,yRadius:6).fill()}
                let style:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:15,weight:.semibold),.foregroundColor:NSColor.white]
                title.draw(at:NSPoint(x:113,y:185),withAttributes:style)
                image.unlockFocus();e.image=image
            }
            return e
        }.filter{options.showMinimized || !$0.minimized}
    }

    private func showDemo() {
        guard !pickerPaused else{return}
        hide()
        previewMode=true;previewUntil=Date().addingTimeInterval(8)
        let w=demoEntries();let icon=NSWorkspace.shared.icon(forFile:"/System/Library/CoreServices/Finder.app")
        let layout=DockPreviewLayout(count:w.count,width:900,height:600,options:options)
        let pane=makePanel(title:"Example app",icon:icon,windows:w,layout:layout,app:nil)
        panel=pane
        let area=(NSScreen.main?.visibleFrame ?? CGRect(x:0,y:0,width:1000,height:600))
        pane.setFrameOrigin(NSPoint(x:area.midX-pane.frame.width/2,y:area.midY-pane.frame.height/2));pane.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline:.now()+8){[weak self] in if self?.previewMode==true {self?.hide()}}
    }

    func exportVisualQA(to path:String) {
        let w=demoEntries(),icon=NSWorkspace.shared.icon(forFile:"/System/Library/CoreServices/Finder.app")
        let layout=DockPreviewLayout(count:w.count,width:900,height:600,options:options)
        let pane=makePanel(title:"Example app",icon:icon,windows:w,layout:layout,app:nil)
        guard let view=pane.contentView else{return}
        // Synthetic window cards only: do not read screen pixels for the preview.
        if let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds){
            view.cacheDisplay(in:view.bounds,to:bitmap)
            if let png=bitmap.representation(using:.png,properties:[:]){try? png.write(to:URL(fileURLWithPath:path))}
        }
    }

    private func position(_ panel: NSPanel, near pointer: NSPoint,anchor:CGRect?) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) else { return }
        let orientation=UserDefaults(suiteName:"com.apple.dock")?.string(forKey:"orientation") ?? "bottom"
        let frame=DockPreviewPlacement.frame(size:panel.frame.size,pointer:pointer,anchor:anchor,visible:screen.visibleFrame,orientation:orientation)
        panel.setFrameOrigin(frame.origin)
    }

    private func ownWindowFrames(pid:pid_t)->(Bool,[CGRect],[CGRect]) {
        let isOwnProcess = pid == ProcessInfo.processInfo.processIdentifier
        var internalFrames: [CGRect] = []
        var ordinaryFrames: [CGRect] = []
        // NSApp.windows is local, public AppKit state; no extra AX reads or
        // geometry probing for other applications. This is consulted only
        // when hovering Mend itself, not continuously while idle.
        if isOwnProcess, let primaryTop = NSScreen.screens.first?.frame.maxY {
            let desktopLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
            for local in NSApp.windows where local.isVisible || local.isMiniaturized {
                let marked = DockInternalDesktopWindowPolicy.isMarker(local.accessibilityIdentifier())
                let nativeDesktopPanel = local is NSPanel && local.isExcludedFromWindowsMenu &&
                    local.styleMask.contains(.nonactivatingPanel) && !local.styleMask.contains(.titled) &&
                    abs(local.level.rawValue - desktopLevel) <= 1
                let rect = CGRect(x: local.frame.minX, y: primaryTop-local.frame.maxY,
                                  width: local.frame.width, height: local.frame.height)
                if marked || nativeDesktopPanel { internalFrames.append(rect) }
                else { ordinaryFrames.append(rect) }
            }
        }
        return (isOwnProcess,internalFrames,ordinaryFrames)
    }
    nonisolated private func accessibleWindows(pid:pid_t,context:(Bool,[CGRect],[CGRect])) -> [DockWindowEntry] {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element,0.13)
        var values=attribute(element,kAXWindowsAttribute as String) as? [AXUIElement] ?? []
        // Some apps remove their full-screen window from AXWindows during a
        // Space change, but still expose it via AXFocusedWindow/AXMainWindow.
        for name in [kAXFocusedWindowAttribute as String,kAXMainWindowAttribute as String] {
            if let raw=attribute(element,name),CFGetTypeID(raw)==AXUIElementGetTypeID(){
                let window=raw as! AXUIElement
                var owner:pid_t=0
                if AXUIElementGetPid(window,&owner) == .success,owner==pid,
                   !values.contains(where:{CFEqual($0,window)}){values.append(window)}
            }
        }
        let (isOwnProcess,internalFrames,ordinaryFrames)=context
        let deadline=Date().addingTimeInterval(1.35)
        return values.prefix(60).compactMap { window in
            guard Date()<deadline else{return nil}
            guard (attribute(window, kAXRoleAttribute as String) as? String) == (kAXWindowRole as String) else { return nil }
            let title = (attribute(window, kAXTitleAttribute as String) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let frame = windowFrame(window)
            let identifier = isOwnProcess ? attribute(window, kAXIdentifierAttribute as String) as? String : nil
            guard !DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess: isOwnProcess, identifier: identifier,
                title: title, frame: frame, internalFrames: internalFrames, ordinaryFrames: ordinaryFrames) else { return nil }
            guard !title.isEmpty || (frame?.width ?? 0) > 120 else { return nil }
            guard (frame?.width ?? 200) > 100, (frame?.height ?? 100) > 60 else { return nil }
            let minimized = attribute(window, kAXMinimizedAttribute as String) as? Bool ?? false
            let fullscreen=attribute(window,"AXFullScreen") as? Bool
            return DockWindowEntry(element: window, title: title.isEmpty ? "Untitled window" : title,
                                   frame: frame, minimized: minimized, fullscreen:fullscreen)
        }
    }

    nonisolated private func windowFrame(_ window: AXUIElement) -> CGRect? {
        guard let rawPosition = attribute(window, kAXPositionAttribute as String),
              let rawSize = attribute(window, kAXSizeAttribute as String),
              CFGetTypeID(rawPosition) == AXValueGetTypeID(),
              CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
        let positionValue = rawPosition as! AXValue
        let sizeValue = rawSize as! AXValue
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue, .cgPoint, &point), AXValueGetValue(sizeValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    nonisolated private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementSetMessagingTimeout(element,0.12)
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func activate(_ entry: DockWindowEntry, in app: NSRunningApplication) {
        guard AXIsProcessTrusted(), !app.isTerminated else { return }
        // New explicit window choice supersedes old focus work. Never raise a
        // different window just because activation focused the application.
        windowActionTask?.cancel()
        hide(); pendingPID = nil; lastProbePointer = nil
        let element = entry.element, pid = app.processIdentifier
        windowActionTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.windowActionTask = nil } }
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return }
            AXUIElementSetMessagingTimeout(element, 0.12)
            if self.attribute(element, kAXMinimizedAttribute as String) as? Bool == true {
                guard await self.setWindowState(element, attribute: kAXMinimizedAttribute as String,
                    value: false, buttonAttribute: nil) else { return }
            }
            guard !Task.isCancelled, !app.isTerminated else { return }
            _ = app.activate(options: [])
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.12)
            var last: AXError = .cannotComplete
            for attempt in 0..<3 {
                guard !Task.isCancelled, !app.isTerminated, self.running, !self.pickerPaused else { return }
                if attempt > 0 {
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
                }
                // Main/focused are best-effort public AX attributes. Raise
                // last: activation and a focus change can otherwise reorder
                // a different window after a successful raise.
                _ = AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
                _ = AXUIElementSetAttributeValue(application, kAXFocusedWindowAttribute as CFString, element)
                last = AXUIElementPerformAction(element, kAXRaiseAction as CFString)
                if last == .success, let focused = self.attribute(application, kAXFocusedWindowAttribute as String),
                   CFEqual(focused, element) { break }
                if attempt < 2 { try? await Task.sleep(nanoseconds: 120_000_000) }
            }
            Diagnostics.log("DOCK_WINDOWS select targeted raise=\(last.rawValue)")
        }
    }

    private func loadThumbnails(for app: NSRunningApplication, generation: Int) {
        guard options.showThumbnails, captureTask==nil, panel?.isVisible==true else{return}
        lastCaptureAt=Date()
        captureTask=Task { [weak self] in
            guard let self else { return }
            defer {if self.generation==generation{self.captureTask=nil}}
            do {
                let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                let appWindows=available.windows.filter{$0.owningApplication?.processID==app.processIdentifier && $0.windowLayer==0}
                var used = Set<CGWindowID>()
                for (index, entry) in self.entries.enumerated() where index < 12 && !entry.minimized {
                    guard !Task.isCancelled, self.generation == generation, self.currentPID == app.processIdentifier else { return }
                    let candidates=appWindows.filter{!used.contains($0.windowID)}
                    guard let match = candidates.min(by: { self.matchScore($0, entry) < self.matchScore($1, entry) }),
                          self.matchScore(match, entry) < 500 else { continue }
                    used.insert(match.windowID)
                    let config = SCStreamConfiguration()
                    let width=max(144,Int(self.options.cardWidth*2))
                    let ratio=max(0.25,min(4,match.frame.width/max(1,match.frame.height)))
                    config.width = width
                    config.height = max(80,min(600,Int(CGFloat(width)/ratio)))
                    config.showsCursor = false
                    let filter = SCContentFilter(desktopIndependentWindow: match)
                    do {
                        let captured = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        guard !Task.isCancelled,self.generation == generation, self.rows.indices.contains(index) else { return }
                        let image = NSImage(cgImage: captured, size:NSSize(width:captured.width,height:captured.height))
                        entry.image = image
                        self.rows[index].setImage(image)
                    } catch {
                        Diagnostics.log("DOCK_WINDOWS thumbnail failed error=\(error)")
                    }
                }
            } catch {
                Diagnostics.log("DOCK_WINDOWS content unavailable error=\(error)")
            }
        }
    }

    private func matchScore(_ window: SCWindow, _ entry: DockWindowEntry) -> CGFloat {
        let titlePenalty: CGFloat = window.title == entry.title ? 0 : 350
        guard let frame = entry.frame else { return titlePenalty }
        return titlePenalty + abs(window.frame.minX - frame.minX) + abs(window.frame.minY - frame.minY)
            + abs(window.frame.width - frame.width) + abs(window.frame.height - frame.height)
    }

    private func hide() {
        previewMode=false;captureTask?.cancel();captureTask=nil
        pointerRestingInPanel=false;captureRefreshWork?.cancel();captureRefreshWork=nil
        if subscribedMedia{subscribedMedia=false;mediaStore?.deactivate(for:.dockPreview)}
        guard panel != nil || currentPID != nil || !entries.isEmpty else { return }
        if let retiring=panel {
            retiring.orderOut(nil)
            // AppKit/SwiftUI host is torn down even on repeated hover, instead
            // of keeping a hidden window graph and its thumbnail references.
            DispatchQueue.main.async{retiring.contentView=nil;retiring.close()}
        }
        panel = nil
        rows = []
        entries = []
        currentPID = nil
        generation += 1
    }
}
