import Foundation
import CoreGraphics

enum ExtendedDockPosition: String, Codable, CaseIterable, Identifiable {
    case besideLeft, besideRight, leftEdge, rightEdge
    var id: String { rawValue }
    var label: String { switch self {case .besideLeft:return "Left of Apple Dock";case .besideRight:return "Right of Apple Dock";case .leftEdge:return "Left screen edge";case .rightEdge:return "Right screen edge"} }
    var vertical:Bool {self == .leftEdge || self == .rightEdge}
}
enum ExtendedDockFitMode:String,Codable,CaseIterable,Identifiable{
    case adaptive,scroll,overflow
    var id:String{rawValue}
    var label:String{switch self{case .adaptive:return "Adaptive";case .scroll:return "Scroll";case .overflow:return "Overflow"}}
    var detail:String{switch self{
    case .adaptive:return "Reduce icon size to fit. If space is very limited, extra apps go into More Apps."
    case .scroll:return "Keep icons full-sized and scroll horizontally (or vertically on the side)."
    case .overflow:return "Keep icons full-sized and put extra apps into the More Apps menu."
    }}
}
struct ExtendedDockOptions: Codable, Equatable {
    var enabled = false
    var position = ExtendedDockPosition.besideLeft
    var autoHide = false
    var iconSize:Double = 48
    var spacing:Double = 5
    var cornerRadius:Double = 18
    var opacity:Double = 0.94
    var indicators = true
    // Optional keys allow older saved settings to decode without losing pins.
    var magnificationEnabled:Bool? = true
    var magnificationScale:Double? = 1.6
    var fitMode:ExtendedDockFitMode? = .adaptive
    var matchNativeSize = true
    var matchNativeBehavior: Bool? = false
    var selectedDisplay:UInt32 = 0
    var paths:[String] = []
    static let key="extendedDock.options.v1"
    mutating func normalize(){iconSize=min(72,max(26,iconSize));spacing=min(16,max(0,spacing));cornerRadius=min(30,max(4,cornerRadius));opacity=min(1,max(0.35,opacity));magnificationScale=min(2,max(1.1,magnificationScale ?? 1.6));fitMode=fitMode ?? .adaptive;var seen=Set<String>();paths=paths.filter{ $0.hasPrefix("/") && seen.insert($0).inserted }.prefix(15).map{$0}}
    static func eligiblePaths(_ paths:[String],nativePaths:Set<String>,nativeIDs:Set<String>,bundleID:(String)->String?)->[String]{
        let nativeStandard=Set(nativePaths.map{URL(fileURLWithPath:$0).standardizedFileURL.resolvingSymlinksInPath().path})
        return paths.filter{p in
            let u=URL(fileURLWithPath:p);let normalized=u.standardizedFileURL.resolvingSymlinksInPath().path
            if nativeStandard.contains(normalized) || u.lastPathComponent.caseInsensitiveCompare("Finder.app") == .orderedSame {return false}
            if let id=bundleID(p),id=="com.apple.finder" || nativeIDs.contains(id){return false};return true
        }
    }
    static func load(defaults:UserDefaults = .standard)->Self{guard let d=defaults.data(forKey:key),var v=try? JSONDecoder().decode(Self.self,from:d) else{return Self()};v.normalize();return v}
    func save(defaults:UserDefaults = .standard){var v=self;v.normalize();if let d=try? JSONEncoder().encode(v){defaults.set(d,forKey:Self.key)}}
}
enum NativeDockGeometry {
    // AXList retains its real horizontal extent during auto-hide; project the
    // perpendicular coordinate onto the display edge instead of guessing width.
    static func anchored(_ rect:CGRect, screen:CGRect, orientation:String) -> CGRect? {
        guard rect.width>5,rect.height>5 else{return nil}
        let side=orientation == "left" || orientation == "right"
        if side {
            guard rect.height>rect.width,rect.midY>=screen.minY,rect.midY<=screen.maxY,
                  (orientation == "left" ? abs(rect.minX-screen.minX):abs(rect.maxX-screen.maxX)) <= rect.width+20 else{return nil}
            let x=orientation == "left" ? max(screen.minX,rect.minX):min(screen.maxX-rect.width,rect.minX)
            return CGRect(x:x,y:rect.minY-5,width:rect.width,height:rect.height+10).intersection(screen)
        }
        guard rect.width>rect.height,rect.midX>=screen.minX,rect.midX<=screen.maxX,
              abs(rect.minY-screen.minY)<=rect.height+20 else{return nil}
        return CGRect(x:rect.minX-5,y:max(screen.minY,rect.minY),width:rect.width+10,height:rect.height).intersection(screen)
    }
}
// Use actual native Dock geometry when possible. A focused window or cursor
// moving to another monitor is not evidence that the Dock moved.
struct NativeDockDisplay: Equatable {
    let id:UInt32
    let frame:CGRect
    let visible:CGRect
    func reservedEdge(orientation:String)->CGFloat {
        switch orientation {
        case "left": return visible.minX-frame.minX
        case "right": return frame.maxX-visible.maxX
        default: return visible.minY-frame.minY
        }
    }
}
enum NativeDockDisplaySelection {
    static func resolve(displays:[NativeDockDisplay],requested:UInt32,previous:UInt32?,primary:UInt32,
                        nativeFrames:[CGRect],orientation:String)->UInt32? {
        guard !displays.isEmpty else {return nil}
        if requested != 0,displays.contains(where:{$0.id==requested}) {return requested}
        let actual=displays.filter { display in
            nativeFrames.contains { NativeDockGeometry.anchored($0,screen:display.frame,orientation:orientation) != nil }
        }
        let reserved=displays.filter { $0.reservedEdge(orientation:orientation)>20 }
        if actual.count==1 {return actual[0].id}
        if actual.count>1 {
            if let previous,actual.contains(where:{$0.id==previous}) {return previous}
            if let unique=actual.first(where:{d in reserved.count==1 && reserved[0].id==d.id}) {return unique.id}
        }
        // Without reliable AX evidence, preserve the last monitor; visible
        // area can transiently change when a different Space receives focus.
        if let previous,displays.contains(where:{$0.id==previous}) {return previous}
        if reserved.count==1 {return reserved[0].id}
        return displays.first(where:{$0.id==primary})?.id ?? displays[0].id
    }
}
struct ExtendedDockLayout {
    let frame:CGRect
    let tile:CGFloat
    let spacing:CGFloat
    let vertical:Bool
    let position:ExtendedDockPosition
    let screen:CGRect
    let count:Int
    let trailingScale:CGFloat
    static let gap:CGFloat=8
    static let inset:CGFloat=7
    init(screen:CGRect, visible:CGRect, native:CGRect?, position:ExtendedDockPosition,count:Int,iconSize:CGFloat,spacing:CGFloat,compactTrailing:Bool=false){
        self.screen=screen;self.position=position;self.count=max(1,count);vertical=position.vertical
        trailingScale = compactTrailing && count>1 ? 0.42:1
        let g=Self.gap,pad=Self.inset
        let bottomNative = native.flatMap { $0.width >= $0.height ? $0 : nil }
        let sideMinY = max(visible.minY, bottomNative.map { $0.maxY + g } ?? visible.minY)
        let sideHeight = max(1,visible.maxY-sideMinY)
        let axis=position.vertical ? sideHeight : screen.width
        let usable=max(1,axis-2*g-2*pad)
        let weightedCount=CGFloat(max(1,count)-1)+trailingScale
        self.spacing=min(spacing,max(0,(usable-weightedCount*18)/CGFloat(max(1,count-1))))
        tile=min(iconSize,max(1,(usable-self.spacing*CGFloat(max(0,count-1)))/weightedCount))
        let thick=tile+2*pad+6
        let length=weightedCount*tile+CGFloat(max(0,count-1))*self.spacing+2*pad
        let lowX=screen.minX+g,highX=screen.maxX-g
        let bottom=screen.minY+g
        if position.vertical {
            let left=position == .leftEdge
            var x=left ? lowX : highX-thick
            var y=sideMinY+sideHeight/2-length/2
            if let native,native.width<native.height, native.intersects(CGRect(x:x,y:y,width:thick,height:length)) {x=left ? native.maxX+g : native.minX-g-thick}
            x=max(lowX,min(x,highX-thick));y=max(sideMinY+g,min(y,visible.maxY-g-length))
            frame=CGRect(x:x,y:y,width:thick,height:length)
        }else{
            let bottomDock=native.flatMap{ $0.width >= $0.height ? $0:nil }
            var x=screen.midX-length/2,y=bottom
            if let dock=bottomDock {
                y=max(bottom,dock.minY)
                x=position == .besideLeft ? dock.minX-g-length : dock.maxX+g
                if x<lowX || x+length>highX {
                    // Try the opposite side if the preferred side is full;
                    // only move above if neither side can fit safely.
                    let opposite=position == .besideLeft ? dock.maxX+g:dock.minX-g-length
                    if opposite>=lowX && opposite+length<=highX { x=opposite }
                    else { y=max(bottom,dock.maxY+g);x=position == .besideLeft ? dock.minX:dock.maxX-length }
                }
            }
            // Avoid screen overflow and never cover the native Dock.
            x=max(lowX,min(x,highX-length));y=max(bottom,min(y,visible.maxY-g-thick))
            frame=CGRect(x:x,y:y,width:length,height:thick)
        }
    }
    func tileFrame(_ index:Int)->CGRect{let pad=Self.inset;let step=tile+spacing;let length=index==count-1 ? tile*trailingScale:tile;return vertical ? CGRect(x:pad+3,y:frame.height-pad-length-CGFloat(index)*step,width:tile,height:length):CGRect(x:pad+CGFloat(index)*step,y:pad+6,width:length,height:tile)}

    // Scale nearby tiles smoothly without covering the real Dock or leaving the display.
    // Positions are always derived from the resting layout, not the last hover frame.
    func magnified(pointer:CGPoint?,maximum:CGFloat,native:CGRect?) -> ExtendedDockMagnification {
        let base=(0..<count).map{tileFrame($0)}
        let rest=ExtendedDockMagnification(frame:frame,tiles:base,glass:CGRect(origin:.zero,size:frame.size))
        guard let pointer,maximum>1,!base.isEmpty else{return rest}
        let axis=vertical ? pointer.y-frame.minY:pointer.x-frame.minX
        let radius=max(tile*1.7,tile+spacing)
        let weights=base.map { rect -> CGFloat in
            let distance=abs(axis-(vertical ? rect.midY:rect.midX))
            let t=max(0,1-distance/radius)
            return t*t*(3-2*t)
        }
        let pad=Self.inset,gap=Self.gap
        var low=vertical ? screen.minY+gap:screen.minX+gap
        var high=vertical ? screen.maxY-gap:screen.maxX-gap
        if let n=native {
            if vertical {
                if frame.minY>=n.maxY {low=max(low,n.maxY+gap)}
                else if frame.maxY<=n.minY {high=min(high,n.minY-gap)}
            }else if frame.minY<n.maxY && frame.maxY>n.minY {
                if frame.maxX<=n.minX {high=min(high,n.minX-gap)}
                else if frame.minX>=n.maxX {low=max(low,n.maxX+gap)}
            }
        }
        let extra=weights.reduce(0,+)*tile*(maximum-1)
        let oldLength=vertical ? frame.height:frame.width
        let available=max(0,high-low-oldLength)
        // A narrow gap should still support magnification. When the row
        // can't expand sideways, gently compress the distant icons while
        // enlarging the hovered icon. Never shrink below a readable size.
        let reducible=max(0,tile-max(20,tile*0.68))
        let reductions=weights.map{reducible*(1-$0)}
        let totalReduction=reductions.reduce(0,+)
        let fraction=extra>0 ? min(1,(available+totalReduction)/extra):0
        let actualReduction=max(0,extra*fraction-available)
        let sizes=zip(weights,reductions).map{weight,reduction in
            tile*(1+weight*(maximum-1)*fraction) - (totalReduction>0 ? reduction/totalReduction*actualReduction:0)
        }
        let length=sizes.reduce(0,+)+CGFloat(max(0,count-1))*spacing+2*pad
        let largest=sizes.max() ?? tile
        let thick=largest+2*pad+6
        var proposed=frame
        if vertical {
            proposed.size=CGSize(width:thick,height:length)
            proposed.origin.y=max(low,min(frame.midY-length/2,high-length))
            proposed.origin.x=position == .rightEdge ? frame.maxX-thick:frame.minX
            proposed.origin.x=max(screen.minX+gap,min(proposed.minX,screen.maxX-gap-thick))
        } else {
            proposed.size=CGSize(width:length,height:thick)
            var origin=frame.midX-length/2
            if let n=native,frame.minY<n.maxY && frame.maxY>n.minY {
                if frame.maxX<=n.minX {origin=frame.maxX-length}
                else if frame.minX>=n.maxX {origin=frame.minX}
            }
            proposed.origin.x=max(low,min(origin,high-length))
        }
        guard screen.contains(proposed),native.map({!proposed.intersects($0)}) ?? true else{return rest}
        var offset=pad
        let tiles=sizes.map{size -> CGRect in
            defer{offset+=size+spacing}
            if vertical {return CGRect(x:pad+3+(largest-size)/2,y:length-offset-size,width:size,height:size)}
            return CGRect(x:offset,y:pad+6+(largest-size)/2,width:size,height:size)
        }
        return ExtendedDockMagnification(frame:proposed,tiles:tiles,glass:CGRect(origin:.zero,size:proposed.size))
    }
    func revealZone()->CGRect{switch position{case .besideLeft,.besideRight:return CGRect(x:frame.minX-5,y:screen.minY,width:frame.width+10,height:12);case .leftEdge:return CGRect(x:screen.minX,y:frame.minY-5,width:12,height:frame.height+10);case .rightEdge:return CGRect(x:screen.maxX-12,y:frame.minY-5,width:12,height:frame.height+10)}}
    func activationZone()->CGRect{switch position{case .besideLeft,.besideRight:return CGRect(x:frame.minX-5,y:screen.minY,width:frame.width+10,height:max(12,frame.maxY-screen.minY));case .leftEdge:return CGRect(x:screen.minX,y:frame.minY-5,width:max(12,frame.maxX-screen.minX),height:frame.height+10);case .rightEdge:return CGRect(x:frame.minX,y:frame.minY-5,width:max(12,screen.maxX-frame.minX),height:frame.height+10)}}
}


// Fit the extension in the space beside Apple's Dock. Shrink tiles only as
// needed, then reserve one tile for overflow rather than jumping above it.
struct ExtendedDockFit {
    let layout:ExtendedDockLayout
    let visibleCount:Int
    let hasOverflow:Bool
    static func make(screen:CGRect,visible:CGRect,native:CGRect?,position:ExtendedDockPosition,count:Int,iconSize:CGFloat,spacing:CGFloat,mode:ExtendedDockFitMode = .adaptive)->Self{
        let gap=ExtendedDockLayout.gap,pad=ExtendedDockLayout.inset
        let minIcon=min(iconSize,CGFloat(28))
        let count=max(1,count)
        let bottom=native.flatMap{$0.width >= $0.height ? $0:nil}
        func available(_ placement:ExtendedDockPosition)->CGFloat{
            if placement.vertical {
                let bottomY=max(visible.minY,bottom.map{$0.maxY+gap} ?? visible.minY)
                return max(0,visible.maxY-bottomY-2*gap)
            }
            guard let bottom else{return max(0,screen.width-2*gap)}
            if placement == .besideLeft{return max(0,bottom.minX-screen.minX-2*gap)}
            return max(0,screen.maxX-bottom.maxX-2*gap)
        }
        func capacity(_ placement:ExtendedDockPosition,at size:CGFloat)->Int{
            max(0,Int(floor((available(placement)-2*pad+spacing)/(size+spacing))))
        }
        let preferredSize=mode == .adaptive ? minIcon:iconSize
        var placement=position
        if let _=bottom,!position.vertical {
            let other:ExtendedDockPosition=position == .besideLeft ? .besideRight:.besideLeft
            let needed=min(count,2)
            if capacity(placement,at:preferredSize)<needed && capacity(other,at:preferredSize)>capacity(placement,at:preferredSize){placement=other}
            if capacity(placement,at:minIcon)==0 {
                // Both horizontal gaps are unusable. Dock to the chosen
                // screen edge instead of stacking a floating row over Trash.
                placement=position == .besideLeft ? .leftEdge:.rightEdge
            }
        }
        let slots=min(count,max(1,capacity(placement,at:preferredSize)))
        let overflow=mode != .scroll && slots<count
        let fittedSize=min(iconSize,max(1,(available(placement)-2*pad-CGFloat(slots-1)*spacing-0.01)/CGFloat(slots)))
        let layout=ExtendedDockLayout(screen:screen,visible:visible,native:native,position:placement,count:slots,iconSize:fittedSize,spacing:spacing)
        return Self(layout:layout,visibleCount:overflow ? slots-1:slots,hasOverflow:overflow)
    }
}

// Wheel/trackpad pagination keeps all pins accessible without increasing
// the panel width. Only the visible slice changes, not the native Dock anchor.
struct ExtendedDockScrollState{
    private(set) var offset=0
    private var residual:CGFloat=0
    mutating func reset(){offset=0;residual=0}
    mutating func reconcile(total:Int,visible:Int){
        offset=min(max(0,offset),max(0,total-visible))
        if total<=visible{residual=0}
    }
    mutating func resetGesture(){residual=0}
    mutating func advance(delta:CGFloat,precise:Bool,total:Int,visible:Int)->Bool{
        reconcile(total:total,visible:visible)
        guard delta.isFinite,delta != 0,visible>0,total>visible else{return false}
        let before=offset
        let steps:Int
        if precise{
            if residual*delta<0{residual=0}
            residual+=delta
            let threshold:CGFloat=22
            steps=Int(max(-CGFloat(total),min(CGFloat(total),residual/threshold)))
            residual-=CGFloat(steps)*threshold
        }else{
            steps=delta>0 ? 1:-1;residual=0
        }
        offset=max(0,min(total-visible,offset+steps))
        if (offset==0 && delta<0) || (offset==total-visible && delta>0){residual=0}
        return before != offset
    }
    func range(total:Int,visible:Int)->Range<Int>{
        let start=min(max(0,offset),max(0,total-visible))
        return start..<min(total,start+max(0,visible))
    }
}
struct ExtendedDockMagnification:Equatable {
    let frame:CGRect
    let tiles:[CGRect]
    let glass:CGRect
}

// A desktop Dock may be sticky, but fullscreen always uses an edge-triggered
// reveal. The state survives panel rebuilds without flashing on Space changes.
struct ExtendedDockVisibility {
    private(set) var visible = false
    private var automatic = false
    private var edgeEntered: TimeInterval?
    private var lastInside: TimeInterval?
    mutating func reset() { self = Self() }
    mutating func update(autoHide: Bool, fullscreen: Bool, transitioning: Bool,
                         atEdge: Bool, inside: Bool, now: TimeInterval) -> Bool {
        let nextAutomatic = autoHide || fullscreen || transitioning
        if transitioning {
            visible = false; automatic = true; edgeEntered = nil; lastInside = nil
            return false
        }
        if nextAutomatic != automatic {
            automatic = nextAutomatic; visible = !automatic; edgeEntered = nil; lastInside = nil
        }
        if !automatic { visible = true; return true }
        if visible {
            if inside { lastInside = now }
            else if now - (lastInside ?? now) >= 0.65 {
                visible = false; edgeEntered = nil; lastInside = nil
            }
        } else if atEdge {
            if edgeEntered == nil { edgeEntered = now }
            if now - (edgeEntered ?? now) >= 0.18 {
                visible = true; lastInside = now
            }
        } else { edgeEntered = nil }
        return visible
    }
    static func coversDisplay(window: CGRect, display: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(window.minX-display.minX) <= tolerance && abs(window.minY-display.minY) <= tolerance &&
        abs(window.width-display.width) <= tolerance && abs(window.height-display.height) <= tolerance
    }
}

// A tiny read-through cache. A hover, scroll, or repeated geometry update
// shouldn't fetch the same file's icon or bundle metadata again.
struct ExtendedDockPathCache<Value> {
    private var values:[String:Value]=[:]
    let capacity:Int
    init(capacity:Int=128){self.capacity=max(1,capacity)}
    mutating func value(for path:String,load:()->Value)->Value{
        if let value=values[path]{return value}
        if values.count>=capacity{values.removeAll(keepingCapacity:true)}
        let value=load();values[path]=value;return value
    }
}
struct ExtendedDockPinEdit {
    static func replace(_ target:String,with proposed:String,in current:[String],eligible:([String])->[String])->[String]{
        guard let i=current.firstIndex(of:target),target != proposed,!current.contains(proposed),eligible([proposed]).contains(proposed) else{return current}
        var result=current;result[i]=proposed;return result
    }
    static func move(_ source:String,before target:String,in current:[String])->[String] {
        guard source != target,current.contains(source),current.contains(target) else{return current}
        var paths=current.filter{$0 != source};guard let targetIndex=paths.firstIndex(of:target) else{return current}
        paths.insert(source,at:targetIndex);return paths
    }
    static func append(_ proposed:[String],to current:[String],eligible:([String])->[String])->[String] {
        var seen=Set(current);let new=eligible(proposed).filter{$0.hasPrefix("/") && seen.insert($0).inserted}
        return Array((current+new).prefix(15))
    }
}
