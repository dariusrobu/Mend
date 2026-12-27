import Foundation
import CoreGraphics

@main struct MendLateralPanelTests {
    @MainActor static func main() {
        let suite="MendLateralPanelTest-\(UUID().uuidString)"
        let prefs=UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let prefix="mend.desktop.lateralPanel."
        prefs.set(true,forKey:prefix+"enabled")
        prefs.set("left",forKey:prefix+"side")
        prefs.set("bottom",forKey:prefix+"vertical")
        prefs.set("large",forKey:prefix+"size")
        prefs.set(["/Applications/Safari.app","/Applications/Missing Reference.app","/Applications/Safari.app"],forKey:prefix+"quickApps")
        prefs.set(true,forKey:prefix+"quickActive")
        prefs.set(false,forKey:prefix+"glanceActive")
        prefs.set(["gpu","storage","gpu","invalid"],forKey:prefix+"metrics")
        prefs.set(["glance","quick"],forKey:prefix+"order")
        var config=MendLateralPanelOptions.migrated(defaults:prefs)
        precondition(config.enabled && config.side == .left && config.alignment == .bottom && config.width == 88)
        precondition(config.visibility == .permanent && !config.overlaysApps)
        precondition(config.sections.first?.kind == .glance && !config.section(.glance).enabled)
        precondition(config.section(.apps).items.count == 2 && config.section(.apps).items[1].value == "/Applications/Missing Reference.app")
        precondition(config.metrics == [.gpu,.storage])
        precondition(prefs.object(forKey:MendLateralPanelOptions.key)==nil)
        let file=MendLateralItem.make(section:.files,value:"/tmp/Original Document.pdf")!
        let folder=MendLateralItem.make(section:.folders,value:"/tmp/folder")!
        let link=MendLateralItem.make(section:.links,value:"https://example.com/path",name:"Reference")!
        precondition(MendLateralItem.make(section:.files,value:"relative") == nil)
        precondition(MendLateralItem.make(section:.links,value:"file:///etc/passwd") == nil)
        precondition(MendLateralItem.make(section:.links,value:"javascript:alert(1)") == nil)
        precondition(MendLateralItem.make(section:.links,value:"https://user:password@example.com") == nil)
        precondition(link.target?.host == "example.com" && file.target?.isFileURL==true)
        config.addItem(file);config.addItem(folder);config.addItem(link);config.addItem(file)
        precondition(config.section(.files).enabled && config.section(.files).items.count==1)
        precondition(config.section(.folders).items.count==1 && config.section(.links).items[0].name=="Reference")
        config.updateSection(.glance){$0.enabled=true}
        precondition(config.wantsStorage)
        config.updateSection(.glance){$0.collapsed=true}
        precondition(!config.wantsStorage)
        config.moveSection(.glance,by:1)
        precondition(config.sections[1].kind == .glance)
        let extraFile=MendLateralItem.make(section:.files,value:"/tmp/another.pdf")!
        config.addItem(extraFile);config.moveItem(extraFile.id,in:.files,by:-1)
        precondition(config.section(.files).items[0].id==extraFile.id)
        config.width=999;config.revealDelay = -.infinity;config.hideDelay=88;config.opacity=0
        config.normalize()
        precondition(config.width==MendLateralPanelOptions.widthRange.upperBound && config.revealDelay==0.12)
        precondition(config.hideDelay==2 && config.opacity==0.12)
        let data=try! JSONEncoder().encode(config)
        precondition(try! JSONDecoder().decode(MendLateralPanelOptions.self,from:data)==config)

        // The configured UUID does not change while a display is offline.
        let desired="monitor-b"
        precondition(MendLateralDisplaySelection.resolve(requested:desired,connected:["monitor-a"],primary:"monitor-a")=="monitor-a")
        precondition(MendLateralDisplaySelection.resolve(requested:desired,connected:["monitor-a",desired],primary:"monitor-a")==desired)
        precondition(MendLateralDisplaySelection.resolve(requested:nil,connected:["monitor-a",desired],primary:desired)==desired)
        precondition(MendLateralDisplaySelection.resolve(requested:desired,connected:[],primary:nil)==nil)
        let visible=CGRect(x:-2000,y:100,width:1900,height:960)
        config.width=100
        for side in MendLateralSide.allCases {
            for alignment in MendLateralAlignment.allCases {
                config.side=side;config.alignment=alignment
                let frame=MendLateralPanelGeometry.frame(visible:visible,config:config)
                precondition(visible.contains(frame) && frame.width==100)
                precondition(side == .left ? frame.minX==visible.minX : frame.maxX==visible.maxX)
                precondition(alignment == .top ? frame.maxY==visible.maxY : alignment == .bottom ? frame.minY==visible.minY : frame.midY==visible.midY)
                let hotspot=MendLateralPanelGeometry.hotspot(frame:frame,side:side)
                let edgePoint=CGPoint(x:hotspot.midX,y:hotspot.midY)
                let panelPoint=CGPoint(x:frame.midX,y:frame.midY)
                let outside=CGPoint(x:visible.midX,y:visible.midY)
                config.visibility = .hover;config.hideFullscreen=true
                precondition(MendLateralHoverPolicy.intent(config:config,fullscreen:false,visible:false,point:edgePoint,frame:frame) == .reveal)
                precondition(MendLateralHoverPolicy.intent(config:config,fullscreen:false,visible:false,point:outside,frame:frame) == .idle)
                precondition(MendLateralHoverPolicy.intent(config:config,fullscreen:false,visible:true,point:panelPoint,frame:frame) == .keep)
                precondition(MendLateralHoverPolicy.intent(config:config,fullscreen:false,visible:true,point:outside,frame:frame) == .hide)
                precondition(MendLateralHoverPolicy.intent(config:config,fullscreen:true,visible:false,point:edgePoint,frame:frame) == .idle)
                config.hideFullscreen=false
                precondition(MendLateralHoverPolicy.intent(config:config,fullscreen:true,visible:false,point:edgePoint,frame:frame) == .reveal)
            }
        }
        let full=CGRect(x:-2000,y:-100,width:2000,height:1100)
        precondition(MendLateralPanelGeometry.coversDisplay(window:full,display:full))
        precondition(!MendLateralPanelGeometry.coversDisplay(window:full.insetBy(dx:0,dy:24),display:full))
        precondition(!MendLateralPanelGeometry.coversDisplay(window:full.offsetBy(dx:2000,dy:0),display:full))

        let store=MendLateralPanelStore(defaults:prefs)
        precondition(store.options.section(.apps).items.count==2)
        store.update{$0.displayID=desired;$0.displayName="Offline display";$0.addItem(link)}
        let reloaded=MendLateralPanelStore(defaults:prefs)
        precondition(reloaded.options.displayID==desired && reloaded.options.section(.links).items.first?.target==link.target)
        precondition(prefs.stringArray(forKey:prefix+"quickApps")?.count==3)
        let corrupt=Data("not-json".utf8)
        prefs.set(corrupt,forKey:MendLateralPanelOptions.key)
        let recovery=MendLateralPanelStore(defaults:prefs)
        precondition(recovery.recoveryRequired && !recovery.options.enabled)
        recovery.update{$0.enabled=true}
        precondition(prefs.data(forKey:MendLateralPanelOptions.key)==corrupt)
        // Old documents gain optional new sections without destroying references.
        precondition(reloaded.options.sections.contains { $0.kind == .shelf })
        precondition(reloaded.options.sections.contains { $0.kind == .controls })
        precondition(!reloaded.options.section(.shelf).enabled)
        var explicit = reloaded.options
        explicit.visibility = .click
        precondition(explicit.overlaysApps)
        explicit.visibility = .shortcut
        precondition(explicit.overlaysApps && explicit.resolvedShortcutKey == .e)
        explicit.shortcutModifiers = .commandControl; explicit.shortcutKey = .f10
        let restored = try! JSONDecoder().decode(MendLateralPanelOptions.self, from: JSONEncoder().encode(explicit))
        precondition(restored.resolvedShortcutKey == .f10 && restored.resolvedShortcutModifiers == .commandControl)
        precondition(MendLateralItem.make(section:.shelf,value:"/tmp/file") == nil)
        precondition(MendLateralVisibility.hover.instruction(side:.left).contains("left edge"))
        precondition(MendLateralVisibility.click.title == "Click edge tab")
        precondition(MendLateralVisibility.shortcut.title == "Keyboard shortcut")
        precondition(MendLateralSectionKind.allCases.allSatisfy { !$0.explanation.isEmpty })
        var scan = config
        scan.enabled = true; scan.hideFullscreen = true
        scan.visibility = .shortcut
        precondition(!MendEdgeFullscreenPolicy.needsBackgroundCheck(config:scan,shown:false,manuallyHidden:false))
        precondition(MendEdgeFullscreenPolicy.needsBackgroundCheck(config:scan,shown:true,manuallyHidden:false))
        scan.visibility = .hover
        precondition(MendEdgeFullscreenPolicy.needsBackgroundCheck(config:scan,shown:false,manuallyHidden:false))
        scan.visibility = .click
        precondition(MendEdgeFullscreenPolicy.needsBackgroundCheck(config:scan,shown:false,manuallyHidden:false))
        scan.visibility = .permanent
        precondition(MendEdgeFullscreenPolicy.needsBackgroundCheck(config:scan,shown:false,manuallyHidden:false))
        precondition(!MendEdgeFullscreenPolicy.needsBackgroundCheck(config:scan,shown:false,manuallyHidden:true))
        scan.hideFullscreen = false
        precondition(!MendEdgeFullscreenPolicy.needsBackgroundCheck(config:scan,shown:true,manuallyHidden:false))
        precondition(MendEdgeFullscreenPolicy.spaceDelay > MendEdgeFullscreenPolicy.activationDelay)
        print("Lateral panel tests passed: legacy migration, references, safe links, section/item order and collapse, display fallback/reconnect, safe-edge geometry, hover/fullscreen gates, bounds and persistence recovery")
    }
}
