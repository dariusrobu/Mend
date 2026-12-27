import Foundation
import CoreGraphics

struct DockPreviewOptions: Codable, Equatable {
    var cardWidth: Double = 200
    var showTitles = true
    var showThumbnails = true
    var liveRefresh = true
    var showMinimized = true
    var hoverDelay: Double = 0.28
    var dismissDelay: Double = 0.40
    var exclusions = ""
    var showActions = true
    // Media actions are independent from window controls; old settings stay compatible.
    var showMediaControls: Bool? = true
    var currentDisplayOnly: Bool? = false
    var currentSpaceOnly: Bool? = false
    var multipleWindowsOnly: Bool? = false
    var clickActiveToMinimize: Bool? = false
    static let key = "dock.preview.options.v1"

    mutating func normalize() {
        cardWidth = min(300,max(136,cardWidth))
        hoverDelay = min(1.5,max(0.1,hoverDelay))
        dismissDelay = min(1.5,max(0.2,dismissDelay))
    }
    func isExcluded(name:String?,bundleID:String?) -> Bool {
        let terms=exclusions.split(whereSeparator:{$0 == "," || $0 == "\n"}).map{$0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()}.filter{!$0.isEmpty}
        return terms.contains(name?.lowercased() ?? "") || terms.contains(bundleID?.lowercased() ?? "")
    }
    static func load(defaults:UserDefaults = .standard)->Self {
        guard let data=defaults.data(forKey:key), var options=try? JSONDecoder().decode(Self.self,from:data) else{return Self()}
        options.normalize();return options
    }
    func save(defaults:UserDefaults = .standard) {
        var normalized=self;normalized.normalize()
        if let data=try? JSONEncoder().encode(normalized){defaults.set(data,forKey:Self.key)}
    }
}

enum DockWindowFilter {
    static func include(frame: CGRect?, minimized: Bool, onScreen: Bool,
                        display: CGRect?, currentSpaceOnly: Bool) -> Bool {
        if currentSpaceOnly && (minimized || !onScreen) { return false }
        if let display {
            guard let frame else { return false }
            let overlap = frame.intersection(display)
            guard !overlap.isNull, overlap.width * overlap.height > 0 else { return false }
        }
        return true
    }
    static func shouldShow(count: Int, multipleOnly: Bool) -> Bool { count >= (multipleOnly ? 2 : 1) }
}

/// Native desktop surfaces must not become application window cards.
/// Identifiers are public AX metadata, scoped to Mend's process only.
enum DockInternalDesktopWindowPolicy {
    static let identifierPrefix = "mend.desktop.internal."
    static let lateralIdentifier = identifierPrefix + "lateral"

    static func widgetIdentifier(_ id: UUID) -> String {
        identifierPrefix + "widget." + id.uuidString
    }
    static func isMarker(_ identifier: String?) -> Bool {
        guard let identifier else { return false }
        return identifier.hasPrefix(identifierPrefix) && identifier.count > identifierPrefix.count
    }

    /// The geometry fallback handles AppKit builds that omit AXIdentifier
    /// on a panel. Only exact, untitled matches of known internal panels are
    /// excluded, and an ambiguous normal-window match is always retained.
    static func shouldExclude(isOwnProcess: Bool, identifier: String?, title: String, frame: CGRect?,
                              internalFrames: [CGRect], ordinaryFrames: [CGRect]) -> Bool {
        guard isOwnProcess else { return false }
        if isMarker(identifier) { return true }
        guard title.isEmpty, let frame,
              internalFrames.contains(where: { sameFrame($0,frame) }) else { return false }
        return !ordinaryFrames.contains(where: { sameFrame($0,frame) })
    }

    private static func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX-b.minX) <= 1 && abs(a.minY-b.minY) <= 1 &&
        abs(a.width-b.width) <= 1 && abs(a.height-b.height) <= 1
    }
}

/// Accessibility is needed for Dock target and window titles; screen
/// recording is optional and only enables real thumbnails.
struct DockPreviewAccessStatus:Equatable {
    let accessibility:Bool
    let screenRecording:Bool
    var canShowWindows:Bool { accessibility }
    var canShowThumbnails:Bool { accessibility && screenRecording }
}

struct DockPreviewLayout {
    let count:Int
    let columns:Int
    let rows:Int
    let cardWidth:CGFloat
    let cardHeight:CGFloat
    let thumbnailHeight:CGFloat
    let contentWidth:CGFloat
    let contentHeight:CGFloat
    let panelWidth:CGFloat
    let panelHeight:CGFloat
    static let padding:CGFloat=12
    static let gap:CGFloat=8
    static let header:CGFloat=44
    init(count:Int,width:CGFloat,height:CGFloat,options:DockPreviewOptions){
        self.count=max(1,count)
        let availableWidth=max(100,width-24)
        cardWidth=max(72,min(CGFloat(options.cardWidth),availableWidth-2*Self.padding))
        thumbnailHeight=max(48,cardWidth*0.57)
        cardHeight=thumbnailHeight+(options.showTitles ? 32:8)+(options.showActions ? 25:0)
        columns=max(1,min(min(4,max(1,count)),Int((availableWidth-2*Self.padding+Self.gap)/(cardWidth+Self.gap))))
        rows=(max(1,count)+columns-1)/columns
        contentWidth=CGFloat(columns)*cardWidth+CGFloat(columns-1)*Self.gap
        contentHeight=CGFloat(rows)*cardHeight+CGFloat(rows-1)*Self.gap
        panelWidth=contentWidth+2*Self.padding
        let maxHeight=max(120,height-24)
        panelHeight=min(contentHeight+Self.header+Self.padding, min(maxHeight,2*cardHeight+Self.gap+Self.header+Self.padding))
    }
    func frame(index:Int)->CGRect {
        let x: CGFloat = CGFloat(index % columns) * (cardWidth + Self.gap)
        let y: CGFloat = CGFloat(index / columns) * (cardHeight + Self.gap)
        return CGRect(x: x, y: y, width: cardWidth, height: cardHeight)
    }
}

/// AX and CGEvent use global top-left coordinates; AppKit uses bottom-left.
/// The primary screen's top (not the hovered screen's top) is the common origin.
struct DockPreviewPlacement {
    static func quartzPoint(_ point:CGPoint,primaryTop:CGFloat)->CGPoint {
        CGPoint(x:point.x,y:primaryTop-point.y)
    }
    static func appKitRect(_ rect:CGRect,primaryTop:CGFloat)->CGRect {
        CGRect(x:rect.minX,y:primaryTop-rect.maxY,width:rect.width,height:rect.height)
    }
    static func frame(size:CGSize,pointer:CGPoint,anchor:CGRect?,visible:CGRect,orientation:String)->CGRect {
        let gap:CGFloat=8
        let actual=anchor.flatMap { $0.width>0 && $0.height>0 && $0.insetBy(dx:-10,dy:-10).contains(pointer) ? $0:nil }
        var x=(actual?.midX ?? pointer.x)-size.width/2
        var y=max(pointer.y+32,(actual?.maxY ?? pointer.y)+gap)
        if orientation=="left" {
            x=max(pointer.x+32,(actual?.maxX ?? pointer.x)+gap)
            y=(actual?.midY ?? pointer.y)-size.height/2
        } else if orientation=="right" {
            x=min(pointer.x-32,(actual?.minX ?? pointer.x)-gap)-size.width
            y=(actual?.midY ?? pointer.y)-size.height/2
        }
        x=max(visible.minX+6,min(x,visible.maxX-size.width-6))
        y=max(visible.minY+6,min(y,visible.maxY-size.height-6))
        return CGRect(x:x,y:y,width:size.width,height:size.height)
    }
}

// Always exit full screen before minimizing. Never rely on the green/zoom
// button being exposed by Accessibility while a window is in a full-screen Space.
enum DockWindowIntent {case toggleMinimize,toggleFullscreen}
enum DockWindowStep:Equatable {case setFullscreen(Bool),setMinimized(Bool),pressZoom,raise}
enum DockWindowActionPlan {
    static func steps(intent:DockWindowIntent,fullscreen:Bool?,minimized:Bool)->[DockWindowStep] {
        switch intent {
        case .toggleMinimize:
            if minimized {return [.setMinimized(false),.raise]}
            return (fullscreen == true ? [.setFullscreen(false)]:[]) + [.setMinimized(true)]
        case .toggleFullscreen:
            if fullscreen == true {return [.setFullscreen(false)]}
            let restore:[DockWindowStep]=minimized ? [.setMinimized(false),.raise]:[]
            return restore + (fullscreen == nil ? [.pressZoom]:[.setFullscreen(true)])
        }
    }
}
