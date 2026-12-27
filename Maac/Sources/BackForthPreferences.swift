import Foundation

struct BackForthPreferences: Codable, Equatable {
    static let key = "mend.backforth.preferences.v1"
    static let distanceRange = 30.0...120.0
    var horizontalScroll = true
    var spaceGestures = true
    var distance = 60.0
    // Optional fields preserve the v1 JSON without resetting previous settings.
    var customEnabled:Bool?=nil
    var m4:BackForthMapping?=nil
    var m5:BackForthMapping?=nil
    var holdSeconds:Double?=nil
    var doubleSeconds:Double?=nil
    var exclusions:[BackForthExclusion]?=nil
    var modifiedScroll:BackForthModifiedScroll?=nil
    var customizing:Bool{customEnabled ?? false}
    var holdDelay:Double{min(1.0,max(0.15,holdSeconds ?? 0.40))}
    var doubleDelay:Double{min(0.6,max(0.15,doubleSeconds ?? 0.25))}
    var excludedApps:[BackForthExclusion]{exclusions ?? []}
    func mapping(_ button:BackForthButton,reversed:Bool)->BackForthMapping {
        if let m=button == .m4 ? m4:m5{return m}
        return legacyMapping(button,reversed:reversed)
    }
    func effectiveMapping(_ button:BackForthButton,reversed:Bool)->BackForthMapping {customizing ? mapping(button,reversed:reversed):legacyMapping(button,reversed:reversed)}
    func legacyMapping(_ button:BackForthButton,reversed:Bool)->BackForthMapping {
        var m=BackForthMapping()
        let scroll=(button == .m4) != reversed
        m.click=BackForthBinding(action:scroll ? .back:.forward)
        if scroll && horizontalScroll{m.scrollUp=BackForthBinding(action:.horizontalScroll);m.scrollDown=m.scrollUp}
        else if !scroll && spaceGestures{m.moveLeft=BackForthBinding(action:.spaceLeft);m.moveRight=BackForthBinding(action:.spaceRight);m.moveUp=BackForthBinding(action:.missionControl)}
        return m
    }
    mutating func setMapping(_ mapping:BackForthMapping,for button:BackForthButton){if button == .m4{m4=mapping}else{m5=mapping}}
    var gestureDistance: Double { min(Self.distanceRange.upperBound, max(Self.distanceRange.lowerBound, distance)) }

    /// Timing-only slider changes can coalesce persistence while runtime
    /// configuration updates synchronously. Actions/exclusions save immediately.
    func differsOnlyInTiming(from previous:Self)->Bool {
        var old=previous
        old.distance=distance;old.holdSeconds=holdSeconds;old.doubleSeconds=doubleSeconds
        return old == self && previous != self
    }
    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let prefs = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return prefs
    }
    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

// A physical button is intentionally independent of its assigned behavior.
enum BackForthButton:Int,Codable,CaseIterable,Identifiable {case m4=3,m5=4;var id:Int{rawValue};var label:String{self == .m4 ? "M4":"M5"}}
enum BackForthAction:String,Codable,CaseIterable,Identifiable {
    case native,none,back,forward,missionControl,spaceLeft,spaceRight,zoomIn,zoomOut,volumeUp,volumeDown,mute,playPause,nextTrack,previousTrack,screenshot,keyboardShortcut,radiaal,hairline,launchpad,horizontalScroll
    var id:String{rawValue}
    var label:String {switch self {
    case .native:return "Native button";case .none:return "No action";case .back:return "Back";case .forward:return "Forward";case .missionControl:return "Mission Control";case .spaceLeft:return "Previous desktop";case .spaceRight:return "Next desktop";case .zoomIn:return "Zoom in";case .zoomOut:return "Zoom out";case .volumeUp:return "Volume up";case .volumeDown:return "Volume down";case .mute:return "Mute";case .playPause:return "Play / pause";case .nextTrack:return "Next track";case .previousTrack:return "Previous track";case .screenshot:return "Screenshot";case .keyboardShortcut:return "Keyboard shortcut";case .radiaal:return "Radiaal";case .hairline:return "Hairline";case .launchpad:return "Launchpad";case .horizontalScroll:return "Horizontal scroll"
    }}
    var symbol:String {switch self {
    case .back:return "arrow.left";case .forward:return "arrow.right";case .missionControl:return "rectangle.3.group";case .spaceLeft:return "rectangle.lefthalf.inset.filled.arrow.left";case .spaceRight:return "rectangle.righthalf.inset.filled.arrow.right";case .zoomIn:return "plus.magnifyingglass";case .zoomOut:return "minus.magnifyingglass";case .volumeUp:return "speaker.wave.3";case .volumeDown:return "speaker.wave.1";case .mute:return "speaker.slash";case .playPause:return "playpause";case .nextTrack:return "forward.end";case .previousTrack:return "backward.end";case .screenshot:return "camera.viewfinder";case .keyboardShortcut:return "command";case .radiaal:return "circle.hexagongrid";case .hairline:return "menubar.rectangle";case .launchpad:return "square.grid.3x3";case .horizontalScroll:return "arrow.left.and.right";case .native:return "computermouse";case .none:return "minus.circle"
    }}
}
struct BackForthShortcut:Codable,Equatable {var keyCode:UInt16;var flags:UInt64;var label:String}
struct BackForthBinding:Codable,Equatable {
    var action:BackForthAction = .none
    var shortcut:BackForthShortcut?=nil
    var executable:Bool{action != .none && (action != .keyboardShortcut || shortcut != nil)}
    static let none=Self()
    static let native=Self(action:.native)
}
enum BackForthGesture:String,Codable,CaseIterable,Identifiable {
    case click,doubleClick,hold,moveLeft,moveRight,moveUp,moveDown,scrollUp,scrollDown
    var id:String{rawValue}
    var label:String {switch self {case .click:return "Click";case .doubleClick:return "Double-click";case .hold:return "Hold";case .moveLeft:return "← Move left";case .moveRight:return "Move right →";case .moveUp:return "↑ Move up";case .moveDown:return "↓ Move down";case .scrollUp:return "Scroll up";case .scrollDown:return "Scroll down"}}
    var choices:[BackForthAction] {BackForthAction.allCases.filter{a in (a != .native || self == .click) && (a != .horizontalScroll || self == .scrollUp || self == .scrollDown)}}
}
struct BackForthMapping:Codable,Equatable {
    var click:BackForthBinding = .native
    var doubleClick:BackForthBinding = .none
    var hold:BackForthBinding = .none
    var moveLeft:BackForthBinding = .none
    var moveRight:BackForthBinding = .none
    var moveUp:BackForthBinding = .none
    var moveDown:BackForthBinding = .none
    var scrollUp:BackForthBinding = .none
    var scrollDown:BackForthBinding = .none
    subscript(_ gesture:BackForthGesture)->BackForthBinding {
        get{switch gesture{case .click:return click;case .doubleClick:return doubleClick;case .hold:return hold;case .moveLeft:return moveLeft;case .moveRight:return moveRight;case .moveUp:return moveUp;case .moveDown:return moveDown;case .scrollUp:return scrollUp;case .scrollDown:return scrollDown}}
        set{switch gesture{case .click:click=newValue;case .doubleClick:doubleClick=newValue;case .hold:hold=newValue;case .moveLeft:moveLeft=newValue;case .moveRight:moveRight=newValue;case .moveUp:moveUp=newValue;case .moveDown:moveDown=newValue;case .scrollUp:scrollUp=newValue;case .scrollDown:scrollDown=newValue}}
    }
    var needsInterception:Bool{click.action != .native || BackForthGesture.allCases.dropFirst().contains{self[$0].executable}}
    var hasMotion:Bool{[moveLeft,moveRight,moveUp,moveDown].contains{$0.executable}}
    var hasScroll:Bool{scrollUp.executable || scrollDown.executable}
}
struct BackForthExclusion:Codable,Equatable,Identifiable {var bundleID:String;var name:String;var id:String{bundleID}}
enum BackForthScrollModifier:String,Codable,CaseIterable,Identifiable {case option,control,shift,command
    var id:String{rawValue}
    var label:String {switch self{case .option:return "Option";case .control:return "Control";case .shift:return "Shift";case .command:return "Command"}}
    var flag:UInt64{switch self{case .option:return 1<<19;case .control:return 1<<18;case .shift:return 1<<17;case .command:return 1<<20}}
}
struct BackForthModifiedScroll:Codable,Equatable {
    var enabled=false
    var modifier:BackForthScrollModifier = .option
    var up:BackForthBinding = .none
    var down:BackForthBinding = .none
    // Exact modifier matching excludes multi-key Radiaal/other global chords.
    func binding(flags:UInt64,upwards:Bool)->BackForthBinding?{
        guard enabled,flags & UInt64(0x001E0000) == modifier.flag else{return nil}
        let b=upwards ? up:down
        return b.executable && ![.native,.horizontalScroll].contains(b.action) ? b:nil
    }
}
enum BackForthMotionDirection:String,CaseIterable,Equatable{
    case left,right,up,down
    var gesture:BackForthGesture{switch self{case .left:return .moveLeft;case .right:return .moveRight;case .up:return .moveUp;case .down:return .moveDown}}
    static func detect(dx:Double,dy:Double,distance:Double)->Self?{
        if abs(dx)>=distance && abs(dx)>abs(dy)*1.20{return dx<0 ? .left:.right}
        if abs(dy)>=distance && abs(dy)>abs(dx)*1.20{return dy<0 ? .up:.down}
        return nil
    }
}
enum BackForthActionPhase:Equatable {case trigger,pressed,released,cancelled}
enum BackForthEffect:Equatable {case action(BackForthBinding,BackForthActionPhase),nativeClick(BackForthButton),horizontalScroll}
/// Non-blocking, deterministic gesture state. Timers are one-shot and only exist while
/// a hold or second click is pending. Runtime owns event delivery and native replay.
struct BackForthGestureEngine {
    private struct Press {var mapping:BackForthMapping;var since:Double;var second:Bool;var origin:CGPoint?;var dx=0.0;var dy=0.0;var consumed=false;var scrollGesture=false;var held:BackForthBinding?=nil;var lastScroll = -Double.infinity}
    private struct Pending {var binding:BackForthBinding;var deadline:Double}
    private var presses:[BackForthButton:Press]=[:]
    private var pending:[BackForthButton:Pending]=[:]
    var holdDelay=0.40, doubleDelay=0.25, distance=60.0
    var nextDeadline:Double? {
        var result:Double?
        for p in pending.values {result=min(result ?? p.deadline,p.deadline)}
        for p in presses.values where p.mapping.hold.executable && !p.consumed {
            let deadline=p.since+holdDelay;result=min(result ?? deadline,deadline)
        }
        return result
    }
    func isPressed(_ button:BackForthButton)->Bool{presses[button] != nil}
    var hasPressed:Bool{!presses.isEmpty}
    private func fire(_ binding:BackForthBinding,_ button:BackForthButton)->[BackForthEffect]{guard binding.executable else{return[]};return binding.action == .native ? [.nativeClick(button)]:[.action(binding,.trigger)]}
    mutating func advance(_ now:Double)->[BackForthEffect]{
        var effects:[BackForthEffect]=[]
        for b in BackForthButton.allCases {
            if let p=pending[b],now>=p.deadline {pending[b]=nil;effects+=fire(p.binding,b)}
            if var p=presses[b],!p.consumed,p.mapping.hold.executable,now>=p.since+holdDelay {
                p.consumed=true
                if p.mapping.hold.action == .radiaal && presses.values.contains(where:{$0.held?.action == .radiaal}) {presses[b]=p;continue}
                p.held=p.mapping.hold;presses[b]=p
                effects.append(.action(p.mapping.hold,p.mapping.hold.action == .radiaal ? .pressed:.trigger))
            }
        };return effects
    }
    mutating func down(_ button:BackForthButton,at now:Double,mapping:BackForthMapping,location:CGPoint?=nil)->[BackForthEffect]{
        let effects=advance(now);guard !isPressed(button) else{return effects}
        let second=pending.removeValue(forKey:button) != nil
        presses[button]=Press(mapping:mapping,since:now,second:second,origin:location);return effects
    }
    mutating func up(_ button:BackForthButton,at now:Double)->[BackForthEffect]{
        var effects=advance(now)
        guard let p=presses.removeValue(forKey:button) else{return effects}
        if p.consumed {if p.held?.action == .radiaal,let held=p.held {effects.append(.action(held,.released))};return effects}
        if p.second && p.mapping.doubleClick.executable {effects+=fire(p.mapping.doubleClick,button)}
        else if p.mapping.doubleClick.executable {pending[button]=Pending(binding:p.mapping.click,deadline:now+doubleDelay)}
        else {effects+=fire(p.mapping.click,button)}
        return effects
    }
    mutating func move(dx:Double,dy:Double,at now:Double,location:CGPoint?=nil)->[BackForthEffect]{
        var effects=advance(now)
        for b in BackForthButton.allCases {
            guard var p=presses[b],!p.consumed,p.mapping.hasMotion else{continue}
            p.dx+=dx;p.dy+=dy
            // Some mice report zero/coalesced relative deltas; compare absolute
            // displacement from the press as well. Never add the two measures.
            let absoluteX = location.flatMap { point in p.origin.map { Double(point.x - $0.x) } } ?? 0
            let absoluteY = location.flatMap { point in p.origin.map { Double(point.y - $0.y) } } ?? 0
            let x = abs(p.dx) >= abs(absoluteX) ? p.dx : absoluteX
            let y = abs(p.dy) >= abs(absoluteY) ? p.dy : absoluteY
            let binding=BackForthMotionDirection.detect(dx:x,dy:y,distance:distance).map{p.mapping[$0.gesture]} ?? .none
            if binding.executable{p.consumed=true;effects+=fire(binding,b)}
            presses[b]=p
        };return effects
    }
    mutating func scroll(up:Bool,at now:Double)->(consume:Bool,effects:[BackForthEffect]){
        var effects=advance(now)
        for b in BackForthButton.allCases {
            guard var p=presses[b],(!p.consumed || p.scrollGesture),p.mapping.hasScroll else{continue}
            let binding=up ? p.mapping.scrollUp:p.mapping.scrollDown
            guard binding.executable else{continue}
            p.consumed=true;p.scrollGesture=true
            if binding.action == .horizontalScroll{effects.append(.horizontalScroll)}
            else if now-p.lastScroll>=0.075 {p.lastScroll=now;effects+=fire(binding,b)}
            presses[b]=p;return (true,effects)
        };return(false,effects)
    }
    mutating func cancel()->[BackForthEffect]{
        let effects=presses.values.compactMap{p->BackForthEffect? in guard let b=p.held,b.action == .radiaal else{return nil};return .action(b,.cancelled)}
        presses.removeAll();pending.removeAll();return effects
    }
}
