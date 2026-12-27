import AppKit
import ApplicationServices
import UniformTypeIdentifiers
import SwiftUI
import Combine

private struct RadialAction {
    let title: String
    let symbol: String
    let appIcon: NSImage?
    let submenu: Bool
    let enabled: Bool
    let run: () -> Void
}

private final class RadialView: NSView {
    var actions: [RadialAction] = [] {
        didSet {
            highlightLevels = Array(repeating: 0, count: actions.count)
            needsDisplay = true
        }
    }
    var selection: Int? { didSet { if oldValue != selection { needsDisplay = true } } }
    var showLabels = true { didSet { if oldValue != showLabels {needsDisplay=true} } }
    var layerTitle: String? { didSet { if oldValue != layerTitle {needsDisplay=true} } }
    var fanParent: Int? { didSet { if oldValue != fanParent {needsDisplay=true} } }
    var fanActions: [RadialAction] = [] { didSet { needsDisplay = true } }
    var fanSelection: Int? { didSet { if oldValue != fanSelection {needsDisplay=true} } }
    var fanProgress: CGFloat = 0 { didSet { if oldValue != fanProgress {needsDisplay=true} } }
    var fanExpanded = false
    var pivot: CGPoint { CGPoint(x:bounds.midX,y:bounds.midY) }
    var rootRect: CGRect { CGRect(x:pivot.x-165,y:bounds.height-pivot.y-165,width:330,height:330) }
    func orbitCenter(_ i:Int)->NSPoint {
        let r=RadialFanGeometry.orbitRadius(progress:fanProgress)
        let a=RadialFanGeometry.angle(parent:fanParent,count:actions.count,child:i)
        return NSPoint(x:pivot.x+r*sin(a),y:pivot.y+r*cos(a))
    }
    func fanPath(_ i:Int, emphasis:CGFloat=0)->CGPath? {
        guard fanActions.indices.contains(i) else{return nil}
        let center=pivot
        let angle=RadialFanGeometry.angle(parent:fanParent,count:actions.count,child:i)
        let step=CGFloat(RadialFanGeometry.span)/4
        let lo=CGFloat.pi/2-angle-step/2+0.030,hi=CGFloat.pi/2-angle+step/2-0.030
        let inner:CGFloat=160
        let outer=CGFloat(RadialFanGeometry.outerRadius(progress:fanProgress))+emphasis*7
        let corner:CGFloat=5
        func p(_ r:CGFloat,_ t:CGFloat)->CGPoint{CGPoint(x:center.x+r*cos(t),y:center.y+r*sin(t))}
        let path=CGMutablePath()
        path.move(to:p(inner+corner,lo));path.addLine(to:p(outer-corner,lo))
        path.addQuadCurve(to:p(outer,lo+corner/outer),control:p(outer,lo))
        path.addArc(center:center,radius:outer,startAngle:lo+corner/outer,endAngle:hi-corner/outer,clockwise:false)
        path.addQuadCurve(to:p(outer-corner,hi),control:p(outer,hi))
        path.addLine(to:p(inner+corner,hi));path.addQuadCurve(to:p(inner,hi-corner/inner),control:p(inner,hi))
        path.addArc(center:center,radius:inner,startAngle:hi-corner/inner,endAngle:lo+corner/inner,clockwise:true)
        path.addQuadCurve(to:p(inner+corner,lo),control:p(inner,lo));path.closeSubpath()
        return path
    }
    var onClick: ((NSPoint) -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?(convert(event.locationInWindow, from: nil)) }
    private var highlightLevels: [CGFloat] = []

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func advanceHighlight(reduceMotion: Bool) {
        guard highlightLevels.count == actions.count else { return }
        var changed = false
        for index in actions.indices {
            let target: CGFloat = selection == index ? 1 : 0
            let difference = target - highlightLevels[index]
            guard abs(difference) > 0.01 else {
                highlightLevels[index] = target
                continue
            }
            highlightLevels[index] += difference * (reduceMotion ? 1 : 0.30)
            changed = true
        }
        if changed { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !actions.isEmpty else { return }
        let center = pivot
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let dark = effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        var transform = CGAffineTransform(translationX:0,y:bounds.height).scaledBy(x:1,y:-1)
        if !fanActions.isEmpty {
            for i in fanActions.indices {
                let active=fanSelection == i
                guard let cg=fanPath(i,emphasis:active ? 1:0) else{continue}
                let path=NSBezierPath(cgPath:cg)
                let strength:CGFloat = 0.06+0.08*fanProgress+(active ? 0.14:0)
                let base=reduceTransparency ? NSColor.windowBackgroundColor : NSColor.white.withAlphaComponent(strength)
                base.setFill();path.fill()
                if !reduceTransparency {
                    NSGradient(starting:NSColor.white.withAlphaComponent(active ? 0.23:0.10),ending:NSColor.white.withAlphaComponent(0.01))?.draw(in:path,angle:270)
                }
                NSColor.white.withAlphaComponent(active ? 0.60 : (increaseContrast ? 0.55:0.17)).setStroke()
                path.lineWidth=active ? 1.2:0.65;path.stroke()
                let point=orbitCenter(i)
                let action=fanActions[i]
                let icon=action.appIcon ?? NSImage(systemSymbolName:action.symbol,accessibilityDescription:action.title)?.withSymbolConfiguration(.init(paletteColors:[.labelColor]))
                let w:CGFloat=(action.appIcon == nil ? 13:15)+18*fanProgress+(active ? 2:0)
                icon?.draw(in:NSRect(x:point.x-w/2,y:point.y-w/2,width:w,height:w),from:.zero,operation:.sourceOver,fraction:action.enabled ? 0.80+0.20*fanProgress:0.4)
            }
        }
        for index in actions.indices {
            let highlight = highlightLevels.indices.contains(index) ? highlightLevels[index] : 0
            let shape = RadialSegmentShape(index:index,count:actions.count,emphasis:highlight)
            guard let cg = shape.path(in:rootRect).cgPath.copy(using:&transform) else { continue }
            let path = NSBezierPath(cgPath:cg)
            let base = reduceTransparency ? NSColor.windowBackgroundColor : NSColor.white.withAlphaComponent(dark ? 0.10 : 0.14)
            base.setFill();path.fill()
            if !reduceTransparency {
                NSGradient(starting:NSColor.white.withAlphaComponent(0.19),ending:NSColor.white.withAlphaComponent(0.015))?.draw(in:path,angle:270)
            }
            NSColor.white.withAlphaComponent(increaseContrast ? 0.68 : 0.23).setStroke();path.lineWidth=0.7;path.stroke()
            if highlight > 0.01 {
                NSColor.white.withAlphaComponent(0.20*highlight).setFill();path.fill()
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow();shadow.shadowColor=NSColor.black.withAlphaComponent(0.22*highlight);shadow.shadowBlurRadius=8;shadow.set()
                NSColor.white.withAlphaComponent(0.80*highlight).setStroke();path.lineWidth=1.6;path.stroke()
                NSGraphicsContext.restoreGraphicsState()
            }
            let pos = RadialGeometry.point(index:index,count:actions.count,radius:118+Double(highlight)*4)
            let point = NSPoint(x:center.x+pos.x,y:center.y-pos.y)
            let iconSize:CGFloat = (actions.count == 8 ? 39 : 46) + 3*highlight
            let icon = actions[index].appIcon ?? NSImage(systemSymbolName:actions[index].symbol,accessibilityDescription:actions[index].title)?.withSymbolConfiguration(.init(paletteColors:[.labelColor]))
            let w = actions[index].appIcon == nil ? iconSize-11:iconSize
            icon?.draw(in:NSRect(x:point.x-w/2,y:point.y-w/2+(showLabels ? 7:0),width:w,height:w),from:.zero,operation:.sourceOver,fraction:actions[index].enabled ? 1:0.38)
            if actions[index].submenu {
                let p = RadialGeometry.point(index:index,count:actions.count,radius:87)
                let dot=NSBezierPath(ovalIn:NSRect(x:center.x+p.x-3,y:center.y-p.y-3,width:6,height:6));NSColor.controlAccentColor.setFill();dot.fill()
            }
            if showLabels {
                let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center;paragraph.lineBreakMode = .byTruncatingTail
                let label=NSAttributedString(string:actions[index].title,attributes:[.font:NSFont.systemFont(ofSize:10,weight:.medium),.foregroundColor:NSColor.labelColor,.paragraphStyle:paragraph])
                label.draw(in:NSRect(x:point.x-43,y:point.y-29,width:86,height:14))
            }
        }
        // The hole is truly transparent. Only a short label is drawn on selection or inside a second layer.
        let title = fanSelection.flatMap{fanActions.indices.contains($0) ? fanActions[$0].title:nil} ?? selection.flatMap { actions.indices.contains($0) ? actions[$0].title : nil } ?? (layerTitle == nil ? "" : "‹ Back")
        guard !title.isEmpty else { return }
        let paragraph=NSMutableParagraphStyle();paragraph.alignment = .center;paragraph.lineBreakMode = .byTruncatingTail
        let label=NSAttributedString(string:title,attributes:[.font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:NSColor.labelColor,.paragraphStyle:paragraph])
        let width=min(128,max(46,label.size().width+18))
        let pill=NSRect(x:center.x-width/2,y:center.y-11,width:width,height:22)
        NSColor.windowBackgroundColor.withAlphaComponent(reduceTransparency ? 1:0.40).setFill()
        NSBezierPath(roundedRect:pill,xRadius:11,yRadius:11).fill()
        label.draw(in:pill.insetBy(dx:6,dy:3))
    }
}

final class RadialStore: ObservableObject {
    static let key = "radiaal.configuration.v2"
    private let defaults:UserDefaults
    private var sliderSave:DispatchWorkItem?
    private var saveGeneration=0
    @Published var configuration: RadialConfiguration {
        didSet {
            if oldValue != configuration {
                if configuration.differsOnlyInSliders(from:oldValue){scheduleSliderSave()}
                else{saveNow()}
                onChange?()
            }
        }
    }
    var onChange: (() -> Void)?
    init(defaults:UserDefaults = .standard) {
        self.defaults=defaults
        var config: RadialConfiguration
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(RadialConfiguration.self, from: data) { config = saved }
        else {
            let legacy = defaults.data(forKey: "radiaal.slots.v1").flatMap { try? JSONDecoder().decode([LegacyRadialSlot].self, from: $0) }
            config = .defaults(legacy: legacy)
        }
        config.normalize(); configuration = config
    }
    private func scheduleSliderSave(){
        sliderSave?.cancel();saveGeneration &+= 1
        let generation=saveGeneration
        let work=DispatchWorkItem{[weak self] in
            guard let self,self.saveGeneration == generation else{return}
            self.saveNow()
        }
        sliderSave=work;DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:work)
    }
    private func saveNow(){
        saveGeneration &+= 1;sliderSave?.cancel();sliderSave=nil
        if let data=try? JSONEncoder().encode(configuration){defaults.set(data,forKey:Self.key)}
    }
    func flushPendingSave(){if sliderSave != nil{saveNow()}}
    deinit{flushPendingSave()}
    func update(_ body: (inout RadialConfiguration) -> Void) {
        var config = configuration; body(&config); config.normalize()
        guard config != configuration else { return }
        configuration = config
    }
    func updateSlot(_ index: Int, child: Int? = nil, _ body: (inout RadialSlot) -> Void) {
        update { config in config.profiles[config.activeIndex].updateSlot(index,child:child,body) }
    }
}
// App icons are loaded once, off the UI thread, and published back to the editor.
// A slot's ID or display name is not part of the key, so swapping or renaming does not reload it.
enum RadialSharedLibrary {
    static var applicationProvider: ((@escaping ([RadialSlot])->Void)->Void)?
    static var iconProvider: ((String,@escaping(NSImage?)->Void)->Void)?
}
final class RadialIconCache: ObservableObject {
    static let shared = RadialIconCache()
    private var images: [String:NSImage] = [:]
    private var finished: Set<String> = []
    private var recent:[String]=[]
    private var publicationPending=false
    private var requestEpoch=0
    private var requestTokens:[String:Int]=[:]
    private let capacity=72
    private var inFlight: Set<String> = []
    private let queue = DispatchQueue(label:"mend.radiaal.icons",qos:.userInitiated)
    @Published private(set) var version = 0
    private func key(_ slot:RadialSlot)->String? {
        guard [.app,.file,.folder].contains(slot.kind), !slot.target.isEmpty || slot.bundleID != nil else { return nil }
        return "\(slot.kind.rawValue)|\(slot.target)|\(slot.bundleID ?? "")"
    }
    func icon(_ slot:RadialSlot)->NSImage? {
        guard let key=key(slot) else{return nil}
        if let image=images[key] {return image}
        guard !finished.contains(key),inFlight.insert(key).inserted else{return nil}
        requestEpoch &+= 1;let token=requestEpoch;requestTokens[key]=token
        queue.async { [weak self] in
            let path:String?
            if slot.kind == .app {path=RadialRuntime.appURL(slot)?.path}
            else {path=FileManager.default.fileExists(atPath:slot.target) ? slot.target:nil}
            guard let path else { DispatchQueue.main.async{self?.complete(key,nil,token:token)}; return }
            DispatchQueue.main.async {
                guard let self,self.requestTokens[key] == token else{return}
                if slot.kind == .app,let provider=RadialSharedLibrary.iconProvider {
                    provider(path){[weak self] image in DispatchQueue.main.async{self?.complete(key,image,token:token,cacheMissing:false)}}
                } else {
                    self.queue.async { [weak self] in
                        let image=autoreleasepool{Self.rasterIcon(NSWorkspace.shared.icon(forFile:path))}
                        DispatchQueue.main.async{[weak self] in self?.complete(key,image,token:token)}
                    }
                }
            }
        }
        return nil
    }
    private func complete(_ key:String,_ image:NSImage?,token:Int,cacheMissing:Bool=true){
        guard requestTokens[key] == token else{return}
        requestTokens.removeValue(forKey:key);inFlight.remove(key)
        // A nil provider result can be a canceled shared-index generation.
        // Leave it retryable rather than permanently marking the path missing.
        if image == nil && !cacheMissing{publishIconChange();return}
        // FIFO eviction is bounded, unlike clearing the entire cache each time
        // a long settings session has passed the cap.
        if finished.insert(key).inserted {recent.append(key)}
        if let image {images[key]=image}
        while recent.count>capacity{let old=recent.removeFirst();finished.remove(old);images[old]=nil}
        publishIconChange()
    }
    private func publishIconChange(){
        guard !publicationPending else{return}
        publicationPending=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.06){[weak self] in
            guard let self else{return};self.publicationPending=false;self.version &+= 1
        }
    }
    /// Keep only the menu's active profile after its settings window closes,
    /// discarding offscreen catalog images and any stale in-flight completion.
    func trim(keeping profile:RadialProfile?){
        let slots=profile.map{$0.visibleSlots+$0.secondRing+$0.visibleSlots.flatMap(\.children)} ?? []
        let keep=Set(slots.compactMap(key))
        for key in Array(recent) where !keep.contains(key){finished.remove(key);images[key]=nil}
        recent.removeAll{!keep.contains($0)}
        for key in Array(inFlight) where !keep.contains(key){inFlight.remove(key);requestTokens.removeValue(forKey:key)}
    }
    private static func rasterIcon(_ source:NSImage)->NSImage{
        // Actual Radiaal icon diameter is <= 46pt; 144px keeps retina quality
        // without retaining large multi-resolution file/folder representations.
        let extent=144
        guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:extent,pixelsHigh:extent,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context=NSGraphicsContext(bitmapImageRep:rep)else{return source}
        NSGraphicsContext.saveGraphicsState();defer{NSGraphicsContext.restoreGraphicsState()}
        NSGraphicsContext.current=context;context.imageInterpolation = .high
        let box=CGRect(x:0,y:0,width:extent,height:extent);context.cgContext.clear(box)
        let size=source.size,ratio=min(box.width/max(1,source.size.width),box.height/max(1,source.size.height))
        let draw=CGRect(x:(box.width-size.width*ratio)/2,y:(box.height-size.height*ratio)/2,width:size.width*ratio,height:size.height*ratio)
        source.draw(in:draw,from:.zero,operation:.sourceOver,fraction:1)
        let result=NSImage(size:CGSize(width:72,height:72));rep.size=result.size;result.addRepresentation(rep);return result
    }
    func prewarm(_ profile:RadialProfile) {
        for slot in profile.visibleSlots + profile.secondRing { _=icon(slot); for child in slot.children {_=icon(child)} }
    }
}
enum RadialRuntime {
    static func appURL(_ slot: RadialSlot) -> URL? {
        if !slot.target.isEmpty, FileManager.default.fileExists(atPath: slot.target),
           slot.target.lowercased().hasSuffix(".app") { return URL(fileURLWithPath: slot.target) }
        return slot.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }
    static func icon(_ slot: RadialSlot) -> NSImage? { RadialIconCache.shared.icon(slot) }
    static func perform(_ slot: RadialSlot,windowActions:[RadialWindowAction]=RadialWindowAction.standard,onWindowSnapAction:((String)->Void)?=nil,onSystemAction:((RadialSystemAction)->Void)?=nil) {
        guard slot.canRun else { return }
        switch slot.kind {
        case .app:
            guard let url = appURL(slot) else { NSSound.beep(); return }
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
                if error != nil { DispatchQueue.main.async { NSSound.beep() } }
            }
        case .file, .folder:
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: slot.target, isDirectory: &isDirectory),
                  (slot.kind == .folder) == isDirectory.boolValue else { NSSound.beep(); return }
            if !NSWorkspace.shared.open(URL(fileURLWithPath: slot.target, isDirectory: isDirectory.boolValue)) { NSSound.beep() }
        case .website:
            if let url = slot.webURL { NSWorkspace.shared.open(url) }
        case .shortcut:
            // No shell interpolation: the configured Shortcut name is one argument.
            let task = Process(); task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            task.arguments = ["run", slot.target]; task.standardOutput = FileHandle.nullDevice; task.standardError = FileHandle.nullDevice
            do { try task.run() } catch { NSSound.beep() }
        case .system:
            guard let action=RadialSystemAction(rawValue:slot.target) else{return}
            if let id=action.bundleID,let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id){
                NSWorkspace.shared.openApplication(at:url,configuration:.init()){_,_ in}
            } else if action.bundleID == nil {onSystemAction?(action)}
        case .windowSnap:
            guard windowActions.contains(where:{$0.id==slot.target}) else{return}
            onWindowSnapAction?(slot.target)
        case .empty, .submenu: break
        }
    }
}
final class LauncherController: NSObject, NSWindowDelegate {
    var onSystemAction:((RadialSystemAction)->Void)?
    var onEnabledChange:((Bool)->Void)?
    private var lastEnabled=true
    private var lastReservedTrigger:RadialTrigger?
    private(set) var started=false
    var isEnabled:Bool{config.enabled}
    var onboardingSecondLayer: Bool { config.allowsSecondLayer }
    var onboardingLabels: Bool { config.showLabels }
    func setOnboardingSecondLayer(_ value: Bool) { store.update { $0.secondLayerEnabled = value } }
    func setOnboardingLabels(_ value: Bool) { store.update { $0.showLabels = value } }
    func setEnabled(_ enabled:Bool){store.update{$0.enabled=enabled};if enabled{start()}else{stop()}}
    var onWindowSnapAction:((String)->Void)?
    var onWindowSnapCatalog:(()->[RadialWindowAction])?
    private var windowActions:[RadialWindowAction]{RadialWindowAction.catalog(onWindowSnapCatalog?() ?? [])}
    private let size: CGFloat = 510
    private let height: CGFloat = 510
    private let view = RadialView(frame: NSRect(x: 0, y: 0, width: 510, height: 510))
    private let backdropMask=CAShapeLayer()
    private struct MaskState:Equatable {
        var bounds:CGRect
        var count:Int
        var fanCount:Int
        var fanParent:Int?
        var fanProgress:CGFloat
        var fanSelection:Int?
    }
    private var lastMaskState:MaskState?
    private let backdrop = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 510, height: 510))
    private var panel: NSPanel!
    private var monitors: [Any] = []
    private var registryObservers:[NSObjectProtocol]=[]
    private var keyboardWasAvailable=false
    private var timer: Timer?
    private var timerInterval: TimeInterval?
    private var pendingSince: Date?
    private var pendingPointer = NSPoint.zero
    private var gestureStartedAt: Date?
    private var iconObserver: AnyCancellable?
    private var blockedUntilRelease = false
    private var isOpen = false
    private var mouseHeld = false
    private var pickerPaused = false
    private var externalGesture = false
    private var keyboardMenu = false
    private var latched = false
    private var preview = false
    private var activationPointer = NSPoint.zero
    private var layerIndex: Int?
    private var fanSlots: [RadialSlot] = []
    private var previewFreeze = false
    private var selectionSince: Date?
    private var lastSelection: Int?
    private var moved = false
    private struct SelectionSample:Equatable{
        var pointer:NSPoint
        var unlocked:Bool
        var fanProgress:CGFloat
        var layer:Int?
        var latched:Bool
    }
    private var lastSelectionSample:SelectionSample?
    private let store = RadialStore()
    private var settingsWindow: NSWindow?
    private var currentSlots: [RadialSlot] = []
    private var config: RadialConfiguration { store.configuration }

    override init(){
        super.init()
        lastEnabled=config.enabled
        store.onChange={[weak self] in self?.configurationChanged()}
    }
    private func configurationChanged(){
        let changed=lastEnabled != config.enabled;lastEnabled=config.enabled
        defer{if changed{onEnabledChange?(config.enabled)}}
        if !config.enabled{stop();return}
        if !started{start();return}
        finishMenu();pendingSince=nil;blockedUntilRelease=held();mouseHeld=false
        if lastReservedTrigger != config.trigger{reconcileShortcutReservation()}
        backdrop.alphaValue=config.opacity;view.showLabels=config.showLabels
        installMonitorsIfNeeded();adjustTimer()
    }
    func start() {
        guard config.enabled,!started else{return};started=true
        reconcileShortcutReservation()
        blockedUntilRelease=held()
        let notifications=NotificationCenter.default
        registryObservers.append(notifications.addObserver(forName:MendShortcutRegistry.didChange,object:nil,queue:.main){[weak self] _ in self?.registryChanged()})
        registryObservers.append(notifications.addObserver(forName:MendShortcutRegistry.keyedDidActivate,object:nil,queue:.main){[weak self] _ in self?.cancelKeyboardGesture()})
        iconObserver=RadialIconCache.shared.$version.dropFirst().receive(on:DispatchQueue.main).sink { [weak self] _ in
            guard let self,self.isOpen else{return}
            self.view.actions=self.currentSlots.map(self.makeAction)
            self.view.fanActions=self.fanSlots.map(self.makeAction)
        }
        installMonitorsIfNeeded();updateGesture();adjustTimer()
    }
    private func installMonitorsIfNeeded(){
        guard started,config.enabled else{monitors.forEach{NSEvent.removeMonitor($0)};monitors=[];return}
        guard monitors.isEmpty else{return}
        let mask: NSEvent.EventTypeMask = [.flagsChanged,.keyDown,.otherMouseDown,.otherMouseUp,.leftMouseDown,.rightMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e, local: false) }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.handle(e, local: true); return e
        }) { monitors.append(monitor) }
    }
    func stop() {
        store.flushPendingSave()
        guard started else{return};started=false
        monitors.forEach { NSEvent.removeMonitor($0) }; monitors = []
        registryObservers.forEach{NotificationCenter.default.removeObserver($0)};registryObservers=[]
        MendShortcutRegistry.shared.clear(owner:.radiaal);keyboardWasAvailable=false;lastReservedTrigger=nil
        finishMenu(); iconObserver=nil
        pendingSince=nil;timer?.invalidate();timer=nil;timerInterval=nil
        panel?.close();panel=nil;currentSlots=[];view.actions=[];view.fanActions=[];lastMaskState=nil;backdrop.layer?.mask=nil;backdropMask.path=nil
        if settingsWindow?.isVisible != true{RadialIconCache.shared.trim(keeping:nil)}
    }
    private func configurePanel() {
        panel = NSPanel(contentRect: NSRect(x:0,y:0,width:size,height:height), styleMask:[.borderless,.nonactivatingPanel], backing:.buffered,defer:false)
        let container = NSView(frame:NSRect(x:0,y:0,width:size,height:height))
        backdrop.material = .popover; backdrop.blendingMode = .behindWindow; backdrop.state = .active
        backdrop.wantsLayer = true; backdrop.layer?.masksToBounds = true
        lastMaskState=nil
        backdrop.alphaValue = config.opacity
        container.addSubview(backdrop); container.addSubview(view)
        view.showLabels = config.showLabels
        view.onClick = { [weak self] pt in guard let self else{return};self.chooseAt(dx:pt.x-self.view.pivot.x,dy:pt.y-self.view.pivot.y) }
        panel.isReleasedWhenClosed=false
        panel.contentView = container; panel.backgroundColor = .clear; panel.isOpaque = false
        panel.hasShadow = true; panel.ignoresMouseEvents = true; panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient]
    }
    @objc func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    @objc func openSettings() {
        if settingsWindow == nil {
            let area=(NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:980,height:740))
            let contentSize=NSSize(width:min(940,area.width-28),height:min(700,area.height-52))
            let window = NSWindow(contentRect: NSRect(origin:.zero,size:contentSize), styleMask:[.titled,.closable,.miniaturizable,.resizable], backing:.buffered,defer:false)
            window.title = "Radiaal"; window.contentMinSize = NSSize(width:min(760,contentSize.width),height:min(540,contentSize.height));window.isReleasedWhenClosed = false
            window.delegate=self
            let host=NSHostingView(rootView:RadialSettingsView(store:store,onPreview:{[weak self] parent in self?.showPreview(parent:parent)},windowActionCatalog:{[weak self] in self?.onWindowSnapCatalog?() ?? []}))
            host.sizingOptions=[];window.contentView=host;window.setContentSize(contentSize);window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func windowWillClose(_ notification:Notification){
        guard let window=notification.object as? NSWindow,window === settingsWindow else{return}
        // Release the AttributeGraph/hosting tree after AppKit completes close.
        // Persisted RadialStore lives independently of the settings window.
        DispatchQueue.main.async{[weak self,window] in
            guard let self,self.settingsWindow === window,!window.isVisible else{return}
            self.store.flushPendingSave()
            window.contentView=nil
            window.delegate=nil
            RadialIconCache.shared.trim(keeping:self.config.enabled ? self.config.active:nil)
            self.settingsWindow=nil
        }
    }
    var configuredMouseTrigger:Int?{config.enabled ? config.trigger.mouseButton:nil}
    @objc func openRadial() { showMenu(at: NSEvent.mouseLocation, preview: false, latch: true) }
    func pressBackForthGesture() {
        guard config.enabled,!pickerPaused else{return}
        finishMenu();externalGesture=true;showMenu(at:NSEvent.mouseLocation,preview:false,latch:false,startedAt:Date())
    }
    func releaseBackForthGesture() {guard externalGesture,isOpen else{return};refreshSelection();executeSelection()}
    func cancelBackForthGesture() {guard externalGesture else{return};finishMenu()}

    func showPreview(parent:Int? = nil, freezeExpanded:Bool? = nil) {
        let c = settingsWindow.map { NSPoint(x:$0.frame.midX,y:$0.frame.midY) } ?? NSEvent.mouseLocation
        showMenu(at: c, preview: true, latch: true)
        if let parent {enterLayer(parent)}
        if let expanded=freezeExpanded {previewFreeze=true;view.fanExpanded=expanded;view.fanProgress=expanded ? 1:0;view.fanSelection=expanded ? 1:nil;updateBackdropMask()}
    }
    func exportVisualQA(to path:String) {
        guard previewFreeze else{return}
        let image=NSImage(size:view.bounds.size)
        image.lockFocus()
        NSGraphicsContext.saveGraphicsState()
        let colors=[NSColor(srgbRed:0.13,green:0.21,blue:0.34,alpha:1),
                    NSColor(srgbRed:0.26,green:0.44,blue:0.58,alpha:1),
                    NSColor(srgbRed:0.66,green:0.65,blue:0.58,alpha:1)]
        NSGradient(colors:colors)?.draw(in:view.bounds,angle:35)
        // Neutral tint approximates the visual-effect backing in this offscreen preview.
        NSColor.white.withAlphaComponent(0.08).setFill()
        var t=CGAffineTransform(translationX:0,y:height).scaledBy(x:1,y:-1)
        for i in currentSlots.indices {
            if let p=RadialSegmentShape(index:i,count:currentSlots.count).path(in:view.rootRect).cgPath.copy(using:&t){NSBezierPath(cgPath:p).fill()}
        }
        for i in fanSlots.indices {if let p=view.fanPath(i,emphasis:view.fanSelection == i ? 1:0){NSBezierPath(cgPath:p).fill()}}
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        image.unlockFocus()
        if let data=image.tiffRepresentation,let rep=NSBitmapImageRep(data:data),let png=rep.representation(using:.png,properties:[:]) {
            try? png.write(to:URL(fileURLWithPath:path))
        }
    }
    private var keyboardTriggerPermitted:Bool {
        guard let chord=config.trigger.modifierChord else{return true}
        return config.enabled && MendShortcutRegistry.shared.canActivate(owner:.radiaal,chord:chord)
    }
    private func reconcileShortcutReservation(){
        lastReservedTrigger=config.trigger
        let chord=config.enabled ? config.trigger.modifierChord:nil
        MendShortcutRegistry.shared.replace(owner:.radiaal,chords:chord.map{[$0]} ?? [])
        keyboardWasAvailable=keyboardTriggerPermitted
    }
    private func registryChanged(){
        guard config.trigger.modifierChord != nil else{return}
        let available=keyboardTriggerPermitted
        guard available != keyboardWasAvailable else{return}
        keyboardWasAvailable=available
        // Neither newly claimed nor newly blocked modifiers may execute a gesture
        // that began under a different owner. Wait for physical release first.
        cancelKeyboardGesture();blockedUntilRelease=held();adjustTimer()
    }
    private func cancelKeyboardGesture(){
        guard config.trigger.modifierChord != nil,!externalGesture,(!latched || keyboardMenu) else{return}
        finishMenu();pendingSince=nil;blockedUntilRelease=true;adjustTimer()
    }
    private func adjustTimer() {
        // NSEvent delivers modifier changes. Do not query keyboard state four
        // times per second while the menu and gesture are idle.
        let interval: TimeInterval? = pickerPaused || !config.enabled ? nil : (isOpen || pendingSince != nil ? 1.0/60.0 : nil)
        guard timerInterval != interval else { return }
        timer?.invalidate(); timer = nil; timerInterval = interval
        if let interval {
            let next = Timer(timeInterval:interval,repeats:true) { [weak self] _ in self?.tick() }
            next.tolerance = 0.002
            RunLoop.main.add(next,forMode:.common); timer = next
        }
    }
    private func held() -> Bool {
        let f = CGEventSource.flagsState(.combinedSessionState)
        switch config.trigger {
        case .commandShift: return f.contains(.maskCommand) && f.contains(.maskShift) && !f.contains(.maskAlternate) && !f.contains(.maskControl)
        case .optionCommand: return f.contains(.maskAlternate) && f.contains(.maskCommand) && !f.contains(.maskShift) && !f.contains(.maskControl)
        case .controlOption: return f.contains(.maskControl) && f.contains(.maskAlternate) && !f.contains(.maskCommand) && !f.contains(.maskShift)
        default: return mouseHeld
        }
    }
    func setPickerPaused(_ paused:Bool) {
        pickerPaused=paused
        if paused {finishMenu();pendingSince=nil;mouseHeld=false;blockedUntilRelease=true;adjustTimer()}
        else {pendingSince=nil;mouseHeld=false;blockedUntilRelease=held();adjustTimer()}
    }
    private func handle(_ event: NSEvent, local: Bool) {
        guard !pickerPaused,config.enabled else{return}
        if externalGesture {if event.type == .keyDown && event.keyCode == 53 {cancelBackForthGesture()};return}
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 || !latched { finishMenu(); pendingSince = nil; blockedUntilRelease = true; adjustTimer() }
        case .flagsChanged: updateGesture()
        case .otherMouseDown, .otherMouseUp:
            if event.buttonNumber == config.trigger.mouseButton {
                mouseHeld = event.type == .otherMouseDown; updateGesture()
            }
        case .leftMouseDown,.rightMouseDown:
            if isOpen && latched && (!local || event.window !== panel) { finishMenu() }
        default: break
        }
    }
    private func updateGesture() {
        guard config.enabled, !latched, !externalGesture else { return }
        if config.trigger.modifierChord != nil && !keyboardTriggerPermitted {cancelKeyboardGesture();return}
        if held() {
            if !blockedUntilRelease && pendingSince == nil && !isOpen { pendingSince = Date(); pendingPointer=NSEvent.mouseLocation }
        } else {
            // The release event can arrive before the first timer tick of a fast flick.
            if !isOpen,let since=pendingSince,config.selectionMode == .release {
                let p=NSEvent.mouseLocation
                if hypot(p.x-pendingPointer.x,p.y-pendingPointer.y)>=RadialGestureGeometry.minimumTravel {
                    showMenu(at:pendingPointer,preview:false,latch:false,startedAt:since)
                }
            }
            if isOpen {
                refreshSelection()
                if config.selectionMode == .click {
                    latched = true; panel.ignoresMouseEvents = false
                } else { executeSelection() }
            }
            pendingSince = nil; blockedUntilRelease = false
        }
        adjustTimer()
    }
    private func showMenu(at pointer: NSPoint, preview: Bool, latch: Bool, startedAt:Date? = nil) {
        guard (started && config.enabled) || preview else { return }
        if panel == nil{configurePanel()}
        self.preview = preview; latched = latch; isOpen = true; keyboardMenu = !latch && !externalGesture && config.trigger.modifierChord != nil; pendingSince = nil; gestureStartedAt=startedAt ?? Date(); clearFan();previewFreeze=false
        configureLayer(config.active.visibleSlots, title: nil, at: pointer)
        restoreOuterRing()
        panel.ignoresMouseEvents = !latch && (config.selectionMode == .release || externalGesture)
        panel.alphaValue = preview || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
        panel.orderFrontRegardless()
        if !preview && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in ctx.duration = 0.14; panel.animator().alphaValue = 1 }
        }
        adjustTimer()
    }
    private func configureLayer(_ slots: [RadialSlot], title: String?, at pointer: NSPoint) {
        currentSlots = slots; view.layerTitle = title
        view.actions = slots.map { makeAction($0) }
        updateBackdropMask()
        activationPointer = pointer; moved = false;lastSelectionSample=nil
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x:pointer.x-size/2,y:pointer.y-view.pivot.y,width:size,height:height)
        let x = min(max(pointer.x-size/2,area.minX),max(area.minX,area.maxX-size))
        let y = min(max(pointer.y-view.pivot.y,area.minY),max(area.minY,area.maxY-height))
        panel.setFrameOrigin(NSPoint(x:x,y:y)); view.selection = nil; lastSelection = nil; selectionSince = nil
    }
    private func makeAction(_ slot:RadialSlot)->RadialAction {
        RadialAction(title:slot.displayTitle,symbol:slot.symbol,appIcon:RadialRuntime.icon(slot),
            submenu:slot.kind == .submenu && config.allowsSecondLayer,
            enabled:(slot.kind == .windowSnap ? (onWindowSnapAction != nil && windowActions.contains{$0.id==slot.target}) : (slot.kind == .system && RadialSystemAction(rawValue:slot.target)?.bundleID == nil ? onSystemAction != nil && slot.canRun : slot.canRun)) || (slot.kind == .submenu && config.allowsSecondLayer),
            run:{[weak self] in
                guard let self else{return}
                RadialRuntime.perform(slot,windowActions:self.windowActions,onWindowSnapAction:self.onWindowSnapAction,onSystemAction:self.onSystemAction)
            })
    }
    private func updateBackdropMask() {
        let state=MaskState(bounds:backdrop.bounds,count:currentSlots.count,fanCount:fanSlots.count,fanParent:view.fanParent,fanProgress:view.fanProgress,fanSelection:view.fanSelection)
        guard state != lastMaskState || backdrop.layer?.mask == nil else{return}
        lastMaskState=state
        let maskPath=CGMutablePath()
        var t=CGAffineTransform(translationX:0,y:height).scaledBy(x:1,y:-1)
        for i in currentSlots.indices {
            if let p=RadialSegmentShape(index:i,count:currentSlots.count).path(in:view.rootRect).cgPath.copy(using:&t){maskPath.addPath(p)}
        }
        for i in fanSlots.indices {if let p=view.fanPath(i,emphasis:view.fanSelection == i ? 1:0){maskPath.addPath(p)}}
        CATransaction.begin();CATransaction.setDisableActions(true)
        backdropMask.frame=backdrop.bounds;backdropMask.path=maskPath;backdropMask.fillColor=NSColor.white.cgColor
        if backdrop.layer?.mask !== backdropMask{backdrop.layer?.mask=backdropMask}
        CATransaction.commit()
    }
    private func clearFan() {
        lastSelectionSample=nil
        layerIndex=nil;fanSlots=[];view.fanParent=nil;view.fanActions=[];view.fanSelection=nil;view.fanProgress=0;view.fanExpanded=false;view.layerTitle=nil
    }
    private func restoreOuterRing() {
        clearFan()
        if config.allowsSecondLayer {
            fanSlots=config.active.secondRing
            view.fanActions=fanSlots.map(makeAction)
        }
        updateBackdropMask()
    }
    private var fanUnlocked:Bool {
        RadialGestureGeometry.outerUnlocked(elapsed:gestureStartedAt.map{Date().timeIntervalSince($0)} ?? 0,
            delay:config.submenuDelay,enabled:config.allowsSecondLayer && !fanSlots.isEmpty)
    }
    private func refreshSelection(skipUnchangedTick:Bool=false) {
        guard !previewFreeze else{return}
        let pointer=NSEvent.mouseLocation
        let sample=SelectionSample(pointer:pointer,unlocked:fanUnlocked,fanProgress:view.fanProgress,layer:layerIndex,latched:latched)
        if skipUnchangedTick,sample == lastSelectionSample{return}
        lastSelectionSample=sample
        if !moved && hypot(pointer.x-activationPointer.x,pointer.y-activationPointer.y)>=16 {moved=true}
        // Expand only after a longer hold, not merely when crossing a tiny outer panel.
        view.fanExpanded=fanUnlocked
        guard moved else{return}
        let center = latched || (config.selectionMode == .click && !externalGesture)
            ? NSPoint(x:panel.frame.minX+view.pivot.x,y:panel.frame.minY+view.pivot.y) : activationPointer
        let dx=pointer.x-center.x,dy=pointer.y-center.y
        let radius=hypot(dx,dy)
        let direction = RadialGestureGeometry.choice(dx:dx,dy:dy,count:currentSlots.count,outerUnlocked:fanUnlocked,parent:layerIndex)
        let selection:Int?
        let fanSelection:Int?
        if latched || (config.selectionMode == .click && !externalGesture) {
            fanSelection = fanUnlocked ? RadialFanGeometry.child(dx:dx,dy:dy,progress:view.fanProgress,parent:layerIndex,count:currentSlots.count):nil
            selection = fanSelection == nil && radius<=164 ? RadialGeometry.selection(dx:dx,dy:dy,count:currentSlots.count):nil
        } else {
            switch direction {
            case let .root(i): selection=i;fanSelection=nil
            case let .outer(i): selection=nil;fanSelection=i
            case nil:selection=nil;fanSelection=nil
            }
        }
        if let parent=layerIndex, let selection, selection != parent {restoreOuterRing();view.fanExpanded=fanUnlocked}
        if view.fanSelection != fanSelection {view.fanSelection=fanSelection;updateBackdropMask()}
        if selection != lastSelection {lastSelection=selection;selectionSince=selection == nil ? nil:Date()}
        view.selection=selection
    }
    private func tick() {
        guard !pickerPaused else{return}
        updateGesture()
        if !isOpen,let since=pendingSince {
            let pointer=NSEvent.mouseLocation
            let flick=config.selectionMode == .release && hypot(pointer.x-pendingPointer.x,pointer.y-pendingPointer.y)>=RadialGestureGeometry.minimumTravel
            if flick || Date().timeIntervalSince(since)>=config.delay {showMenu(at:pendingPointer,preview:false,latch:false,startedAt:since)}
        }
        guard isOpen else{return}
        refreshSelection(skipUnchangedTick:true)
        let reduce=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        view.advanceHighlight(reduceMotion:reduce)
        if fanUnlocked && layerIndex == nil,let i=view.selection,currentSlots.indices.contains(i),currentSlots[i].kind == .submenu,
           let since=selectionSince,Date().timeIntervalSince(since)>=config.submenuDelay {
            enterLayer(i);view.fanExpanded=true
        }
        let target:CGFloat=view.fanExpanded ? 1:0
        if abs(target-view.fanProgress)>0.01 {view.fanProgress += (target-view.fanProgress)*(reduce ? 1:0.32);updateBackdropMask()}
        else if view.fanProgress != target {view.fanProgress=target;updateBackdropMask()}
    }
    private func enterLayer(_ index:Int) {
        guard config.allowsSecondLayer,currentSlots.indices.contains(index),currentSlots[index].kind == .submenu,layerIndex != index else{return}
        clearFan()
        let slot=currentSlots[index];layerIndex=index;fanSlots=slot.children
        view.fanParent=index;view.fanActions=fanSlots.map(makeAction);view.layerTitle=slot.displayTitle;view.selection=index
        updateBackdropMask()
    }
    private func chooseAt(dx:CGFloat,dy:CGFloat) {
        guard isOpen else{return}
        previewFreeze=false
        let radius=hypot(dx,dy)
        if fanUnlocked,let child=RadialFanGeometry.child(dx:dx,dy:dy,progress:view.fanProgress,parent:layerIndex,count:currentSlots.count) {
            view.fanSelection=child;executeSelection();return
        }
        if fanUnlocked && RadialFanGeometry.hover(dx:dx,dy:dy,progress:view.fanProgress,parent:layerIndex,count:currentSlots.count) {return}
        if radius<78 && layerIndex != nil {restoreOuterRing();view.selection=nil;lastSelection=nil;selectionSince=nil;updateBackdropMask();return}
        view.fanSelection=nil
        view.selection = radius<=164 ? RadialGeometry.selection(dx:dx,dy:dy,count:currentSlots.count):nil
        if let i=view.selection,currentSlots.indices.contains(i),currentSlots[i].kind == .submenu,fanUnlocked {enterLayer(i)}
        else {executeSelection()}
    }
    private func executeSelection() {
        if keyboardMenu && !keyboardTriggerPermitted {cancelKeyboardGesture();return}
        let action=view.fanSelection.flatMap{view.fanActions.indices.contains($0) ? view.fanActions[$0]:nil} ?? view.selection.flatMap{view.actions.indices.contains($0) ? view.actions[$0]:nil}
        let shouldRun = !preview
        finishMenu()
        if shouldRun,let action,action.enabled,!action.submenu {action.run()}
    }
    private func finishMenu() {
        guard isOpen else { return }
        panel.orderOut(nil); panel.alphaValue = 1; panel.ignoresMouseEvents = true
        isOpen = false; latched = false; preview = false; previewFreeze=false;externalGesture=false;keyboardMenu=false;gestureStartedAt=nil;clearFan();view.selection = nil
        pendingSince = nil; blockedUntilRelease = held(); adjustTimer()
    }
}
