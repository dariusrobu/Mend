import Foundation
import CoreGraphics

enum RadialKind: String, Codable, CaseIterable, Identifiable {
    case empty, app, file, folder, website, shortcut, system, windowSnap, submenu
    var id: String { rawValue }
    var label: String {
        switch self {
        case .empty: return "Empty"
        case .app: return "Application"
        case .file: return "File"
        case .folder: return "Folder"
        case .website: return "Website"
        case .shortcut: return "Apple Shortcut"
        case .system: return "System action"
        case .windowSnap: return "Window Snapping"
        case .submenu: return "Second layer"
        }
    }
    var symbol: String {
        switch self {
        case .empty: return "plus"
        case .app: return "app.fill"
        case .file: return "doc"
        case .folder: return "folder"
        case .website: return "globe"
        case .shortcut: return "square.stack"
        case .system: return "gearshape"
        case .windowSnap: return "rectangle.split.2x1"
        case .submenu: return "circle.grid.2x2"
        }
    }
}
enum RadialSystemAction: String, Codable, CaseIterable, Identifiable {
    case settings = "System Settings", activity = "Activity Monitor", finder = "Finder", missionControl = "Mission Control"
    case volumeUp = "Volume up", volumeDown = "Volume down", mute = "Mute"
    case brightnessUp = "Brightness up", brightnessDown = "Brightness down"
    case playPause = "Play / pause", nextTrack = "Next track", previousTrack = "Previous track"
    case timer = "Timer", awake = "Awake", hairline = "Hairline"
    var id: String { rawValue }
    var bundleID: String? {
        switch self {
        case .settings: return "com.apple.systempreferences"
        case .activity: return "com.apple.ActivityMonitor"
        case .finder: return "com.apple.finder"
        case .missionControl: return "com.apple.exposelauncher"
        default:return nil
        }
    }
    var symbol:String {
        switch self {
        case .settings:return "gearshape"
        case .activity:return "waveform.path.ecg"
        case .finder:return "folder"
        case .missionControl:return "rectangle.3.group"
        case .volumeUp:return "speaker.wave.3"
        case .volumeDown:return "speaker.wave.1"
        case .mute:return "speaker.slash"
        case .brightnessUp:return "sun.max"
        case .brightnessDown:return "sun.min"
        case .playPause:return "playpause"
        case .nextTrack:return "forward.end"
        case .previousTrack:return "backward.end"
        case .timer:return "timer"
        case .awake:return "cup.and.saucer"
        case .hairline:return "menubar.rectangle"
        }
    }
    var slot:RadialSlot {RadialSlot(title:rawValue,kind:.system,symbol:symbol,target:rawValue)}
}
/// Stable, data-only identifiers passed to Mend's WindowSnapController.
/// No scripts or arbitrary commands are accepted by the Radiaal action path.
struct RadialWindowAction:Identifiable,Equatable {
    let id:String
    let title:String
    let symbol:String
    static let standard:[Self]=[
        .init(id:"leftHalf",title:"Left half",symbol:"rectangle.lefthalf.inset.filled"),
        .init(id:"rightHalf",title:"Right half",symbol:"rectangle.righthalf.inset.filled"),
        .init(id:"topHalf",title:"Top half",symbol:"rectangle.tophalf.inset.filled"),
        .init(id:"bottomHalf",title:"Bottom half",symbol:"rectangle.bottomhalf.inset.filled"),
        .init(id:"topLeft",title:"Top left",symbol:"rectangle.inset.topleft.filled"),
        .init(id:"topRight",title:"Top right",symbol:"rectangle.inset.topright.filled"),
        .init(id:"bottomLeft",title:"Bottom left",symbol:"rectangle.inset.bottomleft.filled"),
        .init(id:"bottomRight",title:"Bottom right",symbol:"rectangle.inset.bottomright.filled"),
        .init(id:"maximize",title:"Maximize window",symbol:"arrow.up.left.and.arrow.down.right"),
        .init(id:"undo",title:"Undo snap",symbol:"arrow.uturn.backward"),
        .init(id:"leftThird",title:"Left third",symbol:"rectangle.split.3x1"),
        .init(id:"centerThird",title:"Center third",symbol:"rectangle.split.3x1"),
        .init(id:"rightThird",title:"Right third",symbol:"rectangle.split.3x1"),
        .init(id:"leftTwoThirds",title:"Left two thirds",symbol:"rectangle.split.2x1"),
        .init(id:"rightTwoThirds",title:"Right two thirds",symbol:"rectangle.split.2x1")
    ]
    static func isConfiguredTarget(_ value:String)->Bool {
        guard value.hasPrefix("zone:") else{return false}
        let id=String(value.dropFirst(5))
        if UUID(uuidString:id) != nil{return true}
        // Preset zone IDs are stable slugs, never file paths or shell syntax.
        guard id.hasPrefix("preset-"),id.count<=80 else{return false}
        return id.utf8.allSatisfy{($0>=48 && $0<=57) || ($0>=97 && $0<=122) || $0==45}
    }
    static func isValidTarget(_ value:String)->Bool {standard.contains{$0.id==value} || isConfiguredTarget(value)}
    static func catalog(_ configured:[Self])->[Self]{
        var seen=Set(standard.map(\.id));return standard+configured.filter{isConfiguredTarget($0.id) && seen.insert($0.id).inserted}
    }
    var slot:RadialSlot{RadialSlot(title:title,kind:.windowSnap,symbol:symbol,target:id)}
}
struct RadialSlot: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String = ""
    var kind: RadialKind = .empty
    var symbol: String = "plus"
    var target: String = ""
    var bundleID: String? = nil
    var children: [RadialSlot] = []
    var displayTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.label : title }
    /// Search only cached slot metadata. No file reads, icon loads, or app
    /// discovery are triggered by typing. Match multiple words in any order.
    func matchesLibrarySearch(_ input:String)->Bool {
        let terms=input.split(whereSeparator:{ $0.isWhitespace })
        guard !terms.isEmpty else{return true}
        let searchable=[displayTitle,kind == .windowSnap ? "Window Snapping":"",bundleID ?? "",
                        kind == .app ? URL(fileURLWithPath:target).deletingPathExtension().lastPathComponent:target].joined(separator:" ")
        return terms.allSatisfy{searchable.range(of:String($0),options:[.caseInsensitive,.diacriticInsensitive]) != nil}
    }

    var webURL: URL? {
        guard let u = URL(string: target.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host?.isEmpty == false else { return nil }
        return u
    }
    var canRun: Bool {
        switch kind {
        case .empty, .submenu: return false
        case .app: return !target.isEmpty || bundleID != nil
        case .file, .folder, .shortcut: return !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .website: return webURL != nil
        case .system: return RadialSystemAction(rawValue: target) != nil
        case .windowSnap: return RadialWindowAction.isValidTarget(target)
        }
    }
    mutating func setKind(_ value: RadialKind) {
        guard value != kind else { return }
        kind = value; title = ""; target = ""; bundleID = nil; symbol = value.symbol
        children = value == .submenu ? (0..<4).map { _ in RadialSlot() } : []
        if value == .system { target = RadialSystemAction.settings.rawValue }
        if value == .windowSnap {let action=RadialWindowAction.standard[0];title=action.title;target=action.id;symbol=action.symbol}
    }
    mutating func normalize(allowSubmenu: Bool) {
        if kind == .submenu && !allowSubmenu { setKind(.empty) }
        if kind == .submenu {
            children = Array(children.prefix(4))
            while children.count < 4 { children.append(RadialSlot()) }
            for i in children.indices { children[i].normalize(allowSubmenu: false) }
        } else { children = [] }
    }
}
struct LegacyRadialSlot: Codable {
    let title: String
    let symbol: String
    let bundleID: String?
    let appPath: String?
    let folderPath: String?
    var upgraded: RadialSlot {
        RadialSlot(title: title, kind: folderPath == nil ? .app : .folder, symbol: symbol,
                   target: folderPath ?? appPath ?? "", bundleID: bundleID)
    }
}
struct RadialProfile: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String = "Default"
    var slotCount = 6
    var slots: [RadialSlot] = []
    var outerSlots: [RadialSlot]? = nil
    var secondRing: [RadialSlot] { outerSlots ?? [] }
    var visibleSlots: [RadialSlot] { Array(slots.prefix(slotCount)) }
    mutating func normalize() {
        if ![4,6,8].contains(slotCount) { slotCount = 6 }
        slots = Array(slots.prefix(8))
        while slots.count < 8 { slots.append(RadialSlot()) }
        for i in slots.indices { slots[i].normalize(allowSubmenu: true) }
        var outer = Array((outerSlots ?? []).prefix(4))
        while outer.count < 4 { outer.append(RadialSlot()) }
        for i in outer.indices { outer[i].normalize(allowSubmenu: false) }
        outerSlots = outer
    }
    // A concrete address is used by both the file picker and visual editor.
    // Outer slots are independent from submenu slots on the same root index.
    mutating func updateSlot(_ index:Int,child:Int?=nil,_ body:(inout RadialSlot)->Void) {
        if index == -1,let child,outerSlots?.indices.contains(child) == true {body(&outerSlots![child]);return}
        guard slots.indices.contains(index) else{return}
        if let child {guard slots[index].children.indices.contains(child) else{return};body(&slots[index].children[child])}
        else {body(&slots[index])}
    }
    mutating func moveSlot(from: Int, to: Int) {
        guard (0..<slotCount).contains(from), (0..<slotCount).contains(to), from != to else { return }
        slots.swapAt(from, to)
    }
}
enum RadialTrigger: String, CaseIterable, Codable, Identifiable {
    case commandShift, optionCommand, controlOption, middleMouse, sideBack, sideForward
    var id: String { rawValue }
    var label: String {
        switch self {
        case .commandShift: return "⌘ + Shift"
        case .optionCommand: return "⌥ + ⌘"
        case .controlOption: return "⌃ + ⌥"
        case .middleMouse: return "Middle mouse"
        case .sideBack: return "Mouse button 4"
        case .sideForward: return "Mouse button 5"
        }
    }
    var mouseButton: Int? {
        switch self { case .middleMouse: return 2; case .sideBack: return 3; case .sideForward: return 4; default: return nil }
    }
    var modifierChord:MendShortcutChord? {
        switch self {
        case .commandShift:return MendShortcutChord(modifierOnly:[.maskCommand,.maskShift])
        case .optionCommand:return MendShortcutChord(modifierOnly:[.maskAlternate,.maskCommand])
        case .controlOption:return MendShortcutChord(modifierOnly:[.maskControl,.maskAlternate])
        default:return nil
        }
    }
}
enum RadialSelectionMode: String, Codable, CaseIterable, Identifiable {
    case release, click
    var id: String { rawValue }
    var label: String { self == .release ? "Release shortcut" : "Click to choose" }
}
struct RadialConfiguration: Codable, Equatable {
    var profiles: [RadialProfile]
    var activeProfileID: UUID
    var trigger: RadialTrigger = .commandShift
    var selectionMode: RadialSelectionMode = .release
    var delay: Double = 0.28
    var submenuDelay: Double = 0.40
    var opacity: Double = 0.38
    // Optional for compatibility with the first persisted configuration.
    var secondLayerEnabled: Bool? = nil
    var allowsSecondLayer: Bool { secondLayerEnabled ?? true }
    var showLabels: Bool = false
    var enabled: Bool = true
    var activeIndex: Int { profiles.firstIndex { $0.id == activeProfileID } ?? 0 }
    var active: RadialProfile { profiles[activeIndex] }
    static func defaults(legacy: [LegacyRadialSlot]? = nil) -> RadialConfiguration {
        func app(_ title: String, _ id: String, _ symbol: String) -> RadialSlot {
            RadialSlot(title: title, kind: .app, symbol: symbol, bundleID: id)
        }
        let base = legacy?.map(\.upgraded) ?? [
            app("Finder","com.apple.finder","folder"), app("Safari","com.apple.Safari","safari"),
            app("Notes","com.apple.Notes","note.text"), app("Terminal","com.apple.Terminal","terminal"),
            RadialSlot(title: "Downloads", kind: .folder, symbol: "arrow.down.circle", target: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path),
            app("Settings","com.apple.systempreferences","gearshape")
        ]
        var profile = RadialProfile(slots: base); profile.normalize()
        return RadialConfiguration(profiles: [profile], activeProfileID: profile.id)
    }
    /// Structural changes and enable/shortcut changes are persisted at once.
    /// Only continuous slider fields coalesce disk serialization.
    func differsOnlyInSliders(from previous:Self)->Bool{
        var old=previous
        old.delay=delay;old.submenuDelay=submenuDelay;old.opacity=opacity
        return old == self && previous != self
    }
    mutating func normalize() {
        if profiles.isEmpty { self = Self.defaults(); return }
        for i in profiles.indices { profiles[i].normalize() }
        if !profiles.contains(where: { $0.id == activeProfileID }) { activeProfileID = profiles[0].id }
        delay = min(max(delay, 0.12), 1.0); submenuDelay = min(max(submenuDelay, 0.2), 1.2)
        opacity = min(max(opacity, 0.15), 0.9)
    }
}
enum RadialGeometry {
    static let span = 360.0 * Double.pi / 180
    static func angle(index: Int, count: Int) -> Double {
        -span/2 + (Double(index)+0.5) * span / Double(max(1,count))
    }
    static func selection(dx: Double, dy: Double, count: Int, deadZone: Double = 76) -> Int? {
        guard count > 0, hypot(dx, dy) >= deadZone else { return nil }
        let a = atan2(dx,dy)
        let step = span/Double(count)
        guard abs(a)<span/2 else{return nil}
        let i = Int(floor((a + span/2)/step))
        guard (0..<count).contains(i), abs(a-angle(index:i,count:count)) < step/2-0.026 else {return nil}
        return i
    }
    // A marking-menu gesture follows direction, not the painted wedge. No dead separators
    // or maximum radius: a quick flick may overshoot the wheel and still be valid.
    static func directionSelection(dx: Double, dy: Double, count: Int, deadZone: Double = 26) -> Int? {
        guard count > 0, hypot(dx, dy) >= deadZone else { return nil }
        let step = span / Double(count)
        let value = Int(floor((atan2(dx, dy) + span/2) / step))
        return (value % count + count) % count
    }
    static func point(index: Int, count: Int, radius: Double) -> (x: Double,y: Double) {
        let a=angle(index:index,count:count)
        return (sin(a)*radius, -cos(a)*radius)
    }
}

// A full root ring, plus a short optional arc on one side.
enum RadialFanGeometry {
    static let span = 116.0 * Double.pi / 180
    static let rootRadius = 160.0
    static let peekRadius = 184.0
    static let fullRadius = 218.0
    static func centerAngle(parent: Int?, count: Int) -> Double {
        parent.map{RadialGeometry.angle(index:$0,count:count)} ?? 0
    }
    static func angle(parent: Int?, count: Int, child: Int) -> Double {
        centerAngle(parent:parent,count:count)-span/2+(Double(child)+0.5)*span/4
    }
    static func outerRadius(progress:Double)->Double { peekRadius+(fullRadius-peekRadius)*min(1,max(0,progress)) }
    static func orbitRadius(progress: Double) -> Double { (rootRadius+outerRadius(progress:progress))/2 }
    static func relativeAngle(dx:Double,dy:Double,parent:Int?,count:Int)->Double {
        let a=atan2(dx,dy)-centerAngle(parent:parent,count:count)
        return atan2(sin(a),cos(a))
    }
    static func hover(dx:Double,dy:Double,progress:Double,parent:Int?=nil,count:Int=6)->Bool {
        let r=hypot(dx,dy)
        return abs(relativeAngle(dx:dx,dy:dy,parent:parent,count:count))<span/2 && r >= rootRadius && r <= outerRadius(progress:progress)+8
    }
    static func child(dx:Double,dy:Double,progress:Double,parent:Int?=nil,count:Int=6)->Int? {
        guard hover(dx:dx,dy:dy,progress:progress,parent:parent,count:count) else{return nil}
        let a=relativeAngle(dx:dx,dy:dy,parent:parent,count:count)
        let step=span/4
        let i=Int(floor((a+span/2)/step))
        guard (0..<4).contains(i),abs(a-(-span/2+(Double(i)+0.5)*step))<step/2-0.034 else{return nil}
        return i
    }
    static func child(dx:Double,dy:Double,parent:Int,count:Int,expanded:Bool)->Int? {
        self.child(dx:dx,dy:dy,progress:expanded ? 1:0,parent:parent,count:count)
    }
}

// Separate gesture selection from the visual geometry. A short hold can only choose
// the main ring; the optional fan unlocks after the configured longer hold.
enum RadialGestureGeometry {
    enum Choice: Equatable { case root(Int), outer(Int) }
    static let minimumTravel = 26.0
    static let outerTravel = 145.0
    static func outerUnlocked(elapsed: Double, delay: Double, enabled: Bool) -> Bool {
        enabled && elapsed >= max(0.20, delay)
    }
    static func choice(dx: Double, dy: Double, count: Int, outerUnlocked: Bool, parent: Int? = nil) -> Choice? {
        let radius = hypot(dx,dy)
        if outerUnlocked && radius >= outerTravel {
            let a = RadialFanGeometry.relativeAngle(dx: dx, dy: dy, parent: parent, count: count)
            if abs(a) <= RadialFanGeometry.span/2 {
                let index = min(3,max(0,Int(floor((a+RadialFanGeometry.span/2)/(RadialFanGeometry.span/4)))))
                return .outer(index)
            }
        }
        return RadialGeometry.directionSelection(dx:dx,dy:dy,count:count,deadZone:minimumTravel).map { .root($0) }
    }
}

/// Stable visual editor addresses. A selected outer sector is never encoded as
/// a root index (or as an incidental preview selection).
enum RadialEditorAddress: Codable, Hashable {
    case root(Int), outer(Int), submenu(Int,Int)
    var label:String {switch self {case .root(let i):return "Slot \(i+1)";case .outer(let i):return "Outer \(i+1)";case .submenu(let p,let i):return "Slot \(p+1) · Action \(i+1)"}}
    var mayContainSubmenu:Bool {if case .root=self{return true};return false}
}
extension RadialProfile {
    func editorSlot(_ address:RadialEditorAddress)->RadialSlot? {
        switch address {
        case .root(let i):return visibleSlots.indices.contains(i) ? slots[i]:nil
        case .outer(let i):return secondRing.indices.contains(i) ? secondRing[i]:nil
        case .submenu(let p,let i):return visibleSlots.indices.contains(p) && slots[p].children.indices.contains(i) ? slots[p].children[i]:nil
        }
    }
    mutating func edit(_ address:RadialEditorAddress,_ body:(inout RadialSlot)->Void){
        guard editorSlot(address) != nil else{return}
        switch address {case .root(let i):updateSlot(i,body);case .outer(let i):updateSlot(-1,child:i,body);case .submenu(let p,let i):updateSlot(p,child:i,body)}
    }
    mutating func put(_ item:RadialSlot,at address:RadialEditorAddress)->Bool {
        guard editorSlot(address) != nil,address.mayContainSubmenu || item.kind != .submenu else{return false}
        edit(address){let id=$0.id;$0=item;$0.id=id};return true
    }
    /// The first target is explicit, subsequent items fill only empty slots in the
    /// same ring. Existing assignments are never silently overwritten by a batch.
    @discardableResult
    mutating func putBatch(_ items:[RadialSlot],startingAt address:RadialEditorAddress)->Int {
        guard editorSlot(address) != nil,!items.isEmpty else{return 0}
        let addresses:[RadialEditorAddress]
        switch address {
        case .root(let start): addresses=(0..<slotCount).map{.root((start+$0)%slotCount)}
        case .outer(let start):addresses=(0..<4).map{.outer((start+$0)%4)}
        case .submenu(let p,let start):addresses=(0..<4).map{.submenu(p,(start+$0)%4)}
        }
        let targets=addresses.enumerated().compactMap{index,a in
            index==0 || editorSlot(a)?.kind == .empty ? a:nil
        }
        var assigned=0
        for (item,target) in zip(items,targets) {
            guard put(item,at:target) else{break}
            assigned+=1
        }
        return assigned
    }
    mutating func swapEditorSlots(_ from:RadialEditorAddress,_ to:RadialEditorAddress)->Bool {
        guard from != to,let a=editorSlot(from),let b=editorSlot(to),
              to.mayContainSubmenu || a.kind != .submenu,from.mayContainSubmenu || b.kind != .submenu else{return false}
        edit(from){$0=b};edit(to){$0=a};return true
    }
}
/// One non-overlapping hit map for clicks and drops on the preview.
enum RadialEditorGeometry {
    static let rootOuter=0.365, rootInner=0.175, outerStart=0.376, outerEnd=0.48
    static func address(dx:Double,dy:Double,diameter:Double,count:Int,outerEnabled:Bool,parent:Int?)->RadialEditorAddress? {
        guard diameter>0 else{return nil}
        let r=hypot(dx,dy)/diameter
        if outerEnabled && r>=outerStart && r<=outerEnd+0.015 {
            let a=RadialFanGeometry.relativeAngle(dx:dx,dy:dy,parent:parent,count:count)
            if abs(a)<=RadialFanGeometry.span/2 {
                let i=min(3,max(0,Int(floor((a+RadialFanGeometry.span/2)/(RadialFanGeometry.span/4)))))
                return parent.map{.submenu($0,i)} ?? .outer(i)
            }
        }
        if r>=rootInner && r<=rootOuter+0.009 {return RadialGeometry.directionSelection(dx:dx,dy:dy,count:count,deadZone:0).map{.root($0)}}
        return nil
    }
}
struct RadialEditorDrag:Codable {
    var profileID:UUID?=nil
    var address:RadialEditorAddress?=nil
    var item:RadialSlot?=nil
    var items:[RadialSlot]?=nil
    static let prefix="MendRadiaalEditorV3:"
    var text:String {Self.prefix+((try? JSONEncoder().encode(self))?.base64EncodedString() ?? "")}
    static func parse(_ text:String)->Self? {
        guard text.hasPrefix(prefix),let data=Data(base64Encoded:String(text.dropFirst(prefix.count))),data.count<65536,
              let value=try? JSONDecoder().decode(Self.self,from:data) else{return nil}
        if let items=value.items {return !items.isEmpty && items.count<=8 && value.item == nil && value.address == nil && value.profileID == nil ? value:nil}
        if value.item != nil {return value.address == nil && value.profileID == nil ? value:nil}
        return value.address != nil && value.profileID != nil ? value:nil
    }
}
