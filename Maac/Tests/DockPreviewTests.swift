import Foundation
import CoreGraphics
@main struct DockPreviewTests {
    static func main(){
        for n in [1,2,4,8,12] {
            for w in [390.0,800,1440,2560] {
                let l=DockPreviewLayout(count:n,width:w,height:700,options:DockPreviewOptions())
                precondition(l.panelWidth <= w-24)
                precondition(l.panelHeight <= 676)
                for i in 0..<n {
                    let f=l.frame(index:i)
                    precondition(f.maxX<=l.contentWidth+0.001 && f.maxY<=l.contentHeight+0.001)
                }
            }
        }
        var config=DockPreviewOptions();config.cardWidth=999;config.hoverDelay=0;config.dismissDelay=99;config.exclusions="Safari, com.apple.finder"
        config.showMediaControls=false
        config.normalize();precondition(config.cardWidth==300 && config.hoverDelay==0.1 && config.dismissDelay==1.5)
        precondition(config.isExcluded(name:"SAFARI",bundleID:nil));precondition(config.isExcluded(name:nil,bundleID:"com.apple.finder"));precondition(!config.isExcluded(name:"Safari Technology Preview",bundleID:nil))
        let data=try! JSONEncoder().encode(config);precondition(try! JSONDecoder().decode(DockPreviewOptions.self,from:data)==config)
        for accessibility in [false,true] { for capture in [false,true] {
            let status=DockPreviewAccessStatus(accessibility:accessibility,screenRecording:capture)
            precondition(status.canShowWindows==accessibility)
            precondition(status.canShowThumbnails==(accessibility && capture))
        }}
        // The global conversion must use the primary screen's top, including
        // for external displays above, below, or to the left of the primary.
        let primaryTop:CGFloat=900
        for screen in [CGRect(x:0,y:0,width:1440,height:900),CGRect(x:-1280,y:200,width:1280,height:800),CGRect(x:1440,y:-250,width:1920,height:1080)] {
            let icon=CGRect(x:screen.midX-32,y:screen.minY+5,width:64,height:64)
            let quartzRect=CGRect(x:icon.minX,y:primaryTop-icon.maxY,width:icon.width,height:icon.height)
            precondition(DockPreviewPlacement.appKitRect(quartzRect,primaryTop:primaryTop)==icon)
            precondition(DockPreviewPlacement.quartzPoint(CGPoint(x:icon.midX,y:icon.midY),primaryTop:primaryTop)==CGPoint(x:quartzRect.midX,y:quartzRect.midY))
            let layout=DockPreviewLayout(count:2,width:screen.width,height:screen.height,options:DockPreviewOptions())
            precondition(layout.columns==2)
            let frame=DockPreviewPlacement.frame(size:CGSize(width:layout.panelWidth,height:layout.panelHeight),pointer:CGPoint(x:icon.midX,y:icon.midY),anchor:icon,visible:screen,orientation:"bottom")
            precondition(screen.contains(frame) && frame.minY>=icon.maxY+8)
            for orientation in ["left","right"] {
                let icon=CGRect(x:orientation=="left" ? screen.minX+5:screen.maxX-69,y:screen.midY-32,width:64,height:64)
                let frame=DockPreviewPlacement.frame(size:CGSize(width:layout.panelWidth,height:layout.panelHeight),pointer:CGPoint(x:icon.midX,y:icon.midY),anchor:icon,visible:screen,orientation:orientation)
                precondition(screen.contains(frame) && !icon.intersects(frame))
            }
        }
        precondition(DockWindowActionPlan.steps(intent:.toggleMinimize,fullscreen:true,minimized:false)==[.setFullscreen(false),.setMinimized(true)])
        precondition(DockWindowActionPlan.steps(intent:.toggleMinimize,fullscreen:false,minimized:true)==[.setMinimized(false),.raise])
        precondition(DockWindowActionPlan.steps(intent:.toggleMinimize,fullscreen:false,minimized:false)==[.setMinimized(true)])
        precondition(DockWindowActionPlan.steps(intent:.toggleFullscreen,fullscreen:true,minimized:false)==[.setFullscreen(false)])
        precondition(DockWindowActionPlan.steps(intent:.toggleFullscreen,fullscreen:false,minimized:true)==[.setMinimized(false),.raise,.setFullscreen(true)])
        precondition(DockWindowActionPlan.steps(intent:.toggleFullscreen,fullscreen:nil,minimized:false)==[.pressZoom])
        // A marker belongs to Mend only; ordinary windows, including
        // untitled windows or windows with matching geometry in another
        // application, are never removed by the desktop-widget policy.
        let widget = CGRect(x:-800,y:34,width:230,height:110)
        let settings = CGRect(x:100,y:140,width:920,height:620)
        let marker = DockInternalDesktopWindowPolicy.widgetIdentifier(UUID())
        precondition(DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:marker,title:"",frame:nil,internalFrames:[],ordinaryFrames:[]))
        precondition(DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:DockInternalDesktopWindowPolicy.lateralIdentifier,title:"",frame:nil,internalFrames:[],ordinaryFrames:[]))
        precondition(!DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:false,identifier:marker,title:"",frame:widget,internalFrames:[widget],ordinaryFrames:[]))
        precondition(!DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:"mend.settings",title:"Desktop Settings — Mend",frame:settings,internalFrames:[widget],ordinaryFrames:[settings]))
        precondition(!DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:nil,title:"Settings",frame:widget,internalFrames:[widget],ordinaryFrames:[]))
        precondition(DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:nil,title:"",frame:widget.offsetBy(dx:0.5,dy:0.5),internalFrames:[widget],ordinaryFrames:[]))
        precondition(!DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:nil,title:"",frame:widget,internalFrames:[widget],ordinaryFrames:[widget]))
        precondition(!DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:nil,title:"",frame:widget.offsetBy(dx:3,dy:0),internalFrames:[widget],ordinaryFrames:[]))
        precondition(!DockInternalDesktopWindowPolicy.shouldExclude(isOwnProcess:true,identifier:nil,title:"",frame:nil,internalFrames:[widget],ordinaryFrames:[]))
        let display = CGRect(x: 0, y: 0, width: 1200, height: 800)
        precondition(DockWindowFilter.include(frame:CGRect(x:100,y:100,width:200,height:200),minimized:true,onScreen:false,display:display,currentSpaceOnly:false))
        precondition(!DockWindowFilter.include(frame:CGRect(x:1300,y:100,width:200,height:200),minimized:false,onScreen:true,display:display,currentSpaceOnly:false))
        precondition(!DockWindowFilter.include(frame:CGRect(x:100,y:100,width:200,height:200),minimized:true,onScreen:false,display:nil,currentSpaceOnly:true))
        precondition(!DockWindowFilter.shouldShow(count:1,multipleOnly:true))
        precondition(DockWindowFilter.shouldShow(count:2,multipleOnly:true))
        print("Dock layout, multi-display placement, window action transitions, exclusions, permission gates, settings persistence and Desktop internal-window filtering passed")
    }
}
