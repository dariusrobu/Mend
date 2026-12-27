import Foundation
import CoreGraphics
@main struct ExtendedDockTests{
    static func main(){
        let screen=CGRect(x:0,y:0,width:1440,height:900),visible=CGRect(x:0,y:90,width:1440,height:780),native=CGRect(x:450,y:7,width:540,height:75)
        for p in ExtendedDockPosition.allCases{
            let l=ExtendedDockLayout(screen:screen,visible:visible,native:native,position:p,count:5,iconSize:48,spacing:5)
            precondition(screen.contains(l.frame));precondition(!l.frame.intersects(native));precondition(l.revealZone().intersects(screen));for i in 0..<5{precondition(CGRect(origin:.zero,size:l.frame.size).contains(l.tileFrame(i)))}
            if p == .besideLeft {precondition(l.frame.maxX<native.minX)}
            if p == .besideRight {precondition(l.frame.minX>native.maxX)}
        }
        for w in [390.0,720,1280,2560] {let s=CGRect(x:-100,y:100,width:w,height:700),v=s.insetBy(dx:0,dy:35),n=CGRect(x:s.minX+5,y:s.minY+5,width:w-10,height:70);for p in ExtendedDockPosition.allCases{let l=ExtendedDockLayout(screen:s,visible:v,native:n,position:p,count:16,iconSize:72,spacing:16);precondition(s.contains(l.frame));precondition(!l.frame.intersects(n));for i in 0..<16{precondition(CGRect(origin:.zero,size:l.frame.size).insetBy(dx:-0.001,dy:-0.001).contains(l.tileFrame(i)))}}}
        var o=ExtendedDockOptions();o.paths=["/Applications/Test.app","/Applications/Test.app","bad","/tmp/folder"];o.iconSize=100;o.opacity=0;o.normalize();precondition(o.paths.count==2 && o.iconSize==72 && o.opacity==0.35);let d=try! JSONEncoder().encode(o);precondition(try! JSONDecoder().decode(ExtendedDockOptions.self,from:d)==o)
        let allowed=ExtendedDockOptions.eligiblePaths(["/Applications/Safari.app","/System/Library/CoreServices/Finder.app","/Applications/Test.app","/tmp/folder"],nativePaths:["/Applications/Safari.app"],nativeIDs:["com.example.test"],bundleID:{$0.hasSuffix("Test.app") ? "com.example.test":nil});precondition(allowed==["/tmp/folder"]);
        // Focusing a different monitor must not move Extended Dock.
        let leftDisplay=NativeDockDisplay(id:1,frame:screen,visible:CGRect(x:0,y:82,width:1440,height:794))
        let rightFrame=CGRect(x:1440,y:0,width:1920,height:1080)
        let rightDisplay=NativeDockDisplay(id:2,frame:rightFrame,visible:CGRect(x:1440,y:0,width:1920,height:1056))
        let displays=[leftDisplay,rightDisplay]
        func display(_ frames:[CGRect],_ previous:UInt32?=nil,_ requested:UInt32=0,_ primary:UInt32=1)->UInt32?{
            NativeDockDisplaySelection.resolve(displays:displays,requested:requested,previous:previous,primary:primary,nativeFrames:frames,orientation:"bottom")
        }
        precondition(display([native])==1)
        precondition(display([native],1,0,2)==1)
        precondition(display([],1,0,2)==1)
        precondition(display([],nil,0,2)==1)
        precondition(display([],2,0,1)==2)
        let actualRight=CGRect(x:2000,y:5,width:900,height:70)
        precondition(display([actualRight],1)==2)
        precondition(display([actualRight],2,1)==1)
        let bothHidden=[NativeDockDisplay(id:1,frame:screen,visible:screen),NativeDockDisplay(id:2,frame:rightFrame,visible:rightFrame)]
        precondition(NativeDockDisplaySelection.resolve(displays:bothHidden,requested:0,previous:2,primary:1,nativeFrames:[],orientation:"bottom")==2)
        precondition(NativeDockDisplaySelection.resolve(displays:[rightDisplay],requested:1,previous:1,primary:1,nativeFrames:[],orientation:"bottom")==2)
        let actualScreen=CGRect(x:0,y:0,width:1376,height:1032)
        let hiddenDock=CGRect(x:207,y:-84,width:962,height:84)
        let anchored=NativeDockGeometry.anchored(hiddenDock,screen:actualScreen,orientation:"bottom")!
        precondition(anchored.minX==202 && anchored.maxX==1174 && anchored.minY==0 && anchored.height==84)
        let compact=ExtendedDockLayout(screen:actualScreen,visible:actualScreen,native:anchored,position:.besideRight,count:2,iconSize:64,spacing:5,compactTrailing:true)
        precondition(!compact.frame.intersects(anchored) && compact.frame.minX>=anchored.maxX+8)
        precondition(compact.tileFrame(1).width<compact.tileFrame(0).width && compact.frame.width<140)
        let moved=NativeDockGeometry.anchored(CGRect(x:130,y:5,width:1000,height:84),screen:actualScreen,orientation:"bottom")!
        let shifted=ExtendedDockLayout(screen:actualScreen,visible:actualScreen,native:moved,position:.besideRight,count:2,iconSize:64,spacing:5,compactTrailing:true)
        precondition(shifted.frame.minX != compact.frame.minX && !shifted.frame.intersects(moved))
        let side=NativeDockGeometry.anchored(CGRect(x:-84,y:200,width:84,height:600),screen:actualScreen,orientation:"left")!
        precondition(side.minX==0 && side.width==84)
        // Old settings must retain existing pins, even without the new keys.
        var old=try! JSONSerialization.jsonObject(with:d) as! [String:Any]
        old.removeValue(forKey:"magnificationEnabled");old.removeValue(forKey:"magnificationScale");old.removeValue(forKey:"fitMode")
        let migrated=try! JSONDecoder().decode(ExtendedDockOptions.self,from:JSONSerialization.data(withJSONObject:old))
        precondition(migrated.paths==o.paths && (migrated.magnificationEnabled ?? true) && (migrated.fitMode ?? .adaptive) == .adaptive)
        for p in ExtendedDockPosition.allCases {
            let l=ExtendedDockLayout(screen:screen,visible:visible,native:native,position:p,count:4,iconSize:48,spacing:5)
            let first=l.tileFrame(0)
            let cursor=CGPoint(x:l.frame.minX+first.midX,y:l.frame.minY+first.midY)
            let hover=l.magnified(pointer:cursor,maximum:1.6,native:native)
            precondition(screen.contains(hover.frame) && !hover.frame.intersects(native))
            precondition(hover.tiles.count==4 && hover.tiles[0].width>hover.tiles[3].width)
            precondition(hover.tiles[0].width>l.tile)
            precondition(hover.glass==CGRect(origin:.zero,size:hover.frame.size))
            precondition((p.vertical ? hover.glass.width : hover.glass.height) > (p.vertical ? l.frame.width : l.frame.height))
            for box in hover.tiles {precondition(hover.glass.contains(box))}
            for i in hover.tiles.indices {
                precondition(CGRect(origin:.zero,size:hover.frame.size).insetBy(dx:-0.001,dy:-0.001).contains(hover.tiles[i]))
                for j in hover.tiles.indices where j != i {precondition(!hover.tiles[i].intersects(hover.tiles[j]))}
            }
            precondition(l.magnified(pointer:nil,maximum:1.6,native:native).frame==l.frame)
        }
        let tight=ExtendedDockLayout(screen:actualScreen,visible:actualScreen,native:anchored,position:.besideRight,count:2,iconSize:64,spacing:5)
        let h=tight.magnified(pointer:CGPoint(x:tight.frame.minX+39,y:tight.frame.minY+35),maximum:2,native:anchored)
        precondition(actualScreen.contains(h.frame) && !h.frame.intersects(anchored))
        let solo=ExtendedDockLayout(screen:actualScreen,visible:actualScreen,native:anchored,position:.besideRight,count:1,iconSize:64,spacing:5)
        precondition(solo.frame.width==64+2*ExtendedDockLayout.inset)
        precondition(solo.magnified(pointer:CGPoint(x:solo.frame.midX,y:solo.frame.midY),maximum:1.6,native:anchored).tiles.count==1)
        // The real narrow gap beside Trash can fit three resized apps
        // or a compact row with overflow. No horizontal fallback above Dock.
        let three=ExtendedDockFit.make(screen:actualScreen,visible:actualScreen,native:anchored,position:.besideRight,count:3,iconSize:64,spacing:5)
        precondition(three.visibleCount==3 && !three.hasOverflow && three.layout.tile<64)
        precondition(three.layout.frame.minX>=anchored.maxX+8 && three.layout.frame.minY<anchored.maxY)
        let threeTile=three.layout.tileFrame(0)
        let crampedHover=three.layout.magnified(pointer:CGPoint(x:three.layout.frame.minX+threeTile.midX,y:three.layout.frame.minY+threeTile.midY),maximum:1.6,native:anchored)
        precondition(crampedHover.tiles[0].width>three.layout.tile+1 && crampedHover.glass.height>three.layout.frame.height)
        precondition(!crampedHover.frame.intersects(anchored) && actualScreen.contains(crampedHover.frame))

        let many=ExtendedDockFit.make(screen:actualScreen,visible:actualScreen,native:anchored,position:.besideRight,count:15,iconSize:64,spacing:5)
        precondition(many.hasOverflow && many.visibleCount+1==many.layout.count && many.visibleCount<15)
        precondition(many.layout.frame.minX>=anchored.maxX+8 && many.layout.frame.minY<anchored.maxY)
        precondition(actualScreen.contains(many.layout.frame) && !many.layout.frame.intersects(anchored))
        let wide=CGRect(x:5,y:0,width:1366,height:84)
        let crowded=ExtendedDockFit.make(screen:actualScreen,visible:actualScreen,native:wide,position:.besideRight,count:15,iconSize:64,spacing:5)
        precondition(crowded.layout.vertical && !crowded.layout.frame.intersects(wide))
        for w in [390.0,720,1280,2560] {
            let s=CGRect(x:-100,y:100,width:w,height:700),v=s.insetBy(dx:0,dy:35)
            let n=CGRect(x:s.minX+w*0.15,y:s.minY+5,width:w*0.7,height:70)
            for position in ExtendedDockPosition.allCases {
                for count in [1,3,8,15] {
                    let fit=ExtendedDockFit.make(screen:s,visible:v,native:n,position:position,count:count,iconSize:72,spacing:16)
                    precondition(s.contains(fit.layout.frame) && !fit.layout.frame.intersects(n))
                    if !fit.layout.vertical {precondition(fit.layout.frame.minY<n.maxY)}
                    precondition(fit.visibleCount+(fit.hasOverflow ? 1:0)==fit.layout.count)
                }
            }
        }
        let scrollFit=ExtendedDockFit.make(screen:actualScreen,visible:actualScreen,native:anchored,position:.besideRight,count:15,iconSize:64,spacing:5,mode:.scroll)
        let overflowFit=ExtendedDockFit.make(screen:actualScreen,visible:actualScreen,native:anchored,position:.besideRight,count:15,iconSize:64,spacing:5,mode:.overflow)
        precondition(scrollFit.layout.tile==64 && scrollFit.visibleCount==scrollFit.layout.count && !scrollFit.hasOverflow)
        precondition(overflowFit.layout.tile==64 && overflowFit.visibleCount+1==overflowFit.layout.count && overflowFit.hasOverflow)
        precondition(many.visibleCount>overflowFit.visibleCount)
        for fit in [scrollFit,overflowFit]{precondition(actualScreen.contains(fit.layout.frame) && !fit.layout.frame.intersects(anchored))}
        var scroll=ExtendedDockScrollState()
        precondition(scroll.range(total:15,visible:2)==0..<2)
        precondition(!scroll.advance(delta:10,precise:true,total:15,visible:2))
        precondition(scroll.advance(delta:13,precise:true,total:15,visible:2) && scroll.offset==1)
        precondition(scroll.advance(delta:1,precise:false,total:15,visible:2) && scroll.range(total:15,visible:2)==2..<4)
        for _ in 0..<20{_ = scroll.advance(delta:1,precise:false,total:15,visible:2)}
        precondition(scroll.range(total:15,visible:2)==13..<15)
        precondition(scroll.advance(delta:-1,precise:false,total:15,visible:2) && scroll.offset==12)
        scroll.reconcile(total:5,visible:2);precondition(scroll.offset==3)
        scroll.reset();precondition(scroll.offset==0)
        var v=ExtendedDockVisibility()
        func isVisible(_ auto:Bool=false,_ full:Bool=false,_ transition:Bool=false,_ edge:Bool=false,_ inside:Bool=false,_ t:Double)->Bool {
            v.update(autoHide:auto,fullscreen:full,transitioning:transition,atEdge:edge,inside:inside,now:t)
        }
        precondition(isVisible(false,false,false,false,false,0))
        precondition(!isVisible(false,true,false,false,false,1)) // fullscreen even if auto-hide disabled
        precondition(!isVisible(false,true,false,true,true,2))
        precondition(isVisible(false,true,false,true,true,2.2))
        precondition(isVisible(false,true,false,false,true,3))
        precondition(!isVisible(false,true,false,false,false,3.8))
        precondition(isVisible(false,false,false,false,false,4)) // desktop restores sticky Dock
        precondition(!isVisible(false,false,true,true,true,5)) // Space transition never flashes
        precondition(!isVisible(false,true,false,true,true,5.4))
        precondition(isVisible(false,true,false,true,true,5.7))
        precondition(!isVisible(false,true,true,true,true,6))
        precondition(!isVisible(true,false,false,false,false,7)) // desktop auto-hide remains independent
        precondition(ExtendedDockVisibility.coversDisplay(window:screen,display:screen))
        precondition(!ExtendedDockVisibility.coversDisplay(window:visible,display:screen))
        precondition(!ExtendedDockVisibility.coversDisplay(window:screen,display:CGRect(x:1440,y:0,width:1440,height:900)))
        var cache=ExtendedDockPathCache<String>(capacity:3);var loads=0
        for _ in 0..<100{precondition(cache.value(for:"/App.app"){loads+=1;return "icon"}=="icon")}
        precondition(loads==1)
        let edited=ExtendedDockPinEdit.append(["/A.app","/A.app","/B.app","/Native.app"],to:["/A.app"],eligible:{$0.filter{$0 != "/Native.app"}})
        precondition(edited==["/A.app","/B.app"])
        precondition(ExtendedDockPinEdit.replace("/A.app",with:"/C.app",in:edited,eligible:{$0})==["/C.app","/B.app"])
        precondition(ExtendedDockPinEdit.replace("/A.app",with:"/B.app",in:edited,eligible:{$0})==edited)
        precondition(ExtendedDockPinEdit.replace("/A.app",with:"/Native.app",in:edited,eligible:{_ in []})==edited)
        precondition(ExtendedDockPinEdit.move("/B.app",before:"/A.app",in:edited)==["/B.app","/A.app"])
        precondition(ExtendedDockPinEdit.move("/Missing.app",before:"/A.app",in:edited)==edited)
        precondition(ExtendedDockPinEdit.append((0..<20).map{"/\($0).app"},to:[],eligible:{$0}).count==15)
        print("Extended Dock positioning, bounds, activation zones, settings, pin changes, cached metadata and fullscreen visibility passed")
    }
}
