import AppKit
@main struct DockVisualHost {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        let controller=DockWindowsController()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.3){
            controller.exportVisualQA(to:"/tmp/Mend-Dock-R1-preview.png");app.terminate(nil)
        }
        app.run()
    }
}
