import AppKit
@main struct RadialVisualHost {
    static func main() {
        let app=NSApplication.shared; app.setActivationPolicy(.regular)
        let count = CommandLine.arguments.contains("--eight") ? 8 : (CommandLine.arguments.contains("--four") ? 4 : 6)
        if CommandLine.arguments.contains("--fan") || CommandLine.arguments.contains("--fan-full") {
            var c=RadialConfiguration.defaults()
            let p=c.activeIndex
            let sample=[RadialSlot(title:"Calendar",kind:.app,symbol:"calendar",bundleID:"com.apple.iCal"),
                        RadialSlot(title:"Music",kind:.app,symbol:"music.note",bundleID:"com.apple.Music"),
                        RadialSlot(title:"Activity Monitor",kind:.app,symbol:"waveform.path.ecg",bundleID:"com.apple.ActivityMonitor"),
                        RadialSlot(title:"Calculator",kind:.app,symbol:"calculator",bundleID:"com.apple.calculator")]
            c.profiles[p].outerSlots=sample
            c.profiles[p].slotCount=count
            if count == 8 {
                c.profiles[p].slots[6]=RadialSlot(title:"Messages",kind:.app,symbol:"message",bundleID:"com.apple.MobileSMS")
                c.profiles[p].slots[7]=RadialSlot(title:"Photos",kind:.app,symbol:"photo",bundleID:"com.apple.Photos")
            }
            c.normalize()
            UserDefaults.standard.set(try! JSONEncoder().encode(c),forKey:RadialStore.key)
        }
        let controller=LauncherController()
        controller.start()
        controller.openSettings()
        if CommandLine.arguments.contains("--fan") || CommandLine.arguments.contains("--fan-full") {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5){let expanded=CommandLine.arguments.contains("--fan-full");controller.showPreview(freezeExpanded:expanded);controller.exportVisualQA(to:"/tmp/Mend-Radiaal-R9-360-\(count)-\(expanded ? "full":"peek").png");app.terminate(nil)}
        } else if CommandLine.arguments.contains("--preview") {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5){controller.showPreview()}
        }
        app.run()
        controller.stop()
    }
}
