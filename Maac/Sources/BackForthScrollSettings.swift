import AppKit
import SwiftUI

struct BackForthScrollSettingsView: View {
    @State private var preferences = BackForthScrollPreferences.load()

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Scroll wheel").font(.title2.weight(.semibold))
                    Text("For conventional mouse wheels only.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Customize wheel", isOn: $preferences.enabled).toggleStyle(.switch).labelsHidden()
                    .accessibilityLabel("Customize mouse wheel")
            }
            Group {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("Scroll behavior", selection: $preferences.mode) {
                        ForEach(BackForthScrollMode.allCases) { mode in Text(mode.title).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden()
                    Text(preferences.mode.explanation).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Speed").font(.headline)
                    Spacer()
                    Text(String(format: "%.2f×", preferences.normalizedSpeed)).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $preferences.speed, in: BackForthScrollPreferences.speedRange, step: 0.25)
                    .accessibilityLabel("Mouse wheel speed")
                HStack { Text("Slow"); Spacer(); Text("Fast") }.font(.caption).foregroundStyle(.secondary)
                Toggle("Reverse mouse wheel direction", isOn: $preferences.reverseMouse)
                Text("Modify only discrete wheel events. Trackpad gestures, momentum scrolling and keyboard-modified scrolling stay native. Some high-resolution mice also send continuous events.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.disabled(!preferences.enabled)
            WheelPreview(preferences:preferences).frame(height:116).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
            Text("Scroll over the preview to compare speed and easing. No global input is modified here.").font(.caption).foregroundStyle(.secondary)
            Divider()
            Button("Restore wheel defaults") { preferences = BackForthScrollPreferences() }
                .buttonStyle(.link)
        }
        .onChange(of: preferences) { _, value in value.save() }
        .onReceive(NotificationCenter.default.publisher(for: BackForthScrollPreferences.changed)) { _ in
            let updated = BackForthScrollPreferences.load()
            if updated != preferences { preferences = updated }
        }
    }


}

/// Local visual test uses the same wheel math as the runtime without changing
/// the interception permission or injecting global wheel events.
private struct WheelPreview:NSViewRepresentable {
    let preferences:BackForthScrollPreferences
    func makeNSView(context:Context)->WheelTestScroll {
        let v=WheelTestScroll()
        v.hasVerticalScroller=true;v.drawsBackground=false;v.borderType = .noBorder
        let doc=WheelTestDocument(frame:NSRect(x:0,y:0,width:300,height:840))
        v.documentView=doc
        return v
    }
    func updateNSView(_ view:WheelTestScroll,context:Context){view.prefs=preferences}
}
private final class WheelTestDocument:NSView {
    override var isFlipped:Bool{true}
    override func draw(_ dirtyRect:NSRect){
        for i in 0..<24{
            let rect=NSRect(x:8,y:CGFloat(i)*35,width:bounds.width-16,height:33)
            (i.isMultiple(of:2) ? NSColor.controlBackgroundColor:NSColor.windowBackgroundColor).setFill();rect.fill()
            ("Scroll preview   •   Line \(i+1)" as NSString).draw(at:CGPoint(x:18,y:rect.minY+8),withAttributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:NSColor.secondaryLabelColor])
        }
    }
}
private final class WheelTestScroll:NSScrollView {
    var prefs=BackForthScrollPreferences()
    override func scrollWheel(with event:NSEvent) {
        guard prefs.hasEffect,!event.hasPreciseScrollingDeltas,event.momentumPhase.isEmpty,event.phase.isEmpty,
              event.modifierFlags.intersection([.command,.option,.control,.shift]).isEmpty else{super.scrollWheel(with:event);return}
        let raw=event.scrollingDeltaY
        guard raw != 0 else{return}
        let delta=BackForthWheelDelta(lines:Int64(raw.rounded()),points:0,fixed:raw)
        let amount:Double
        if prefs.mode == .smooth {amount=Double(BackForthScrollMath.pixels(delta,factor:prefs.factor))}
        else {let v=BackForthScrollMath.scaled(delta,factor:prefs.factor,linear:prefs.mode == .linear);amount=v.points != 0 ? Double(v.points):Double(v.lines)*BackForthScrollMath.pixelStep}
        let clip=contentView
        let current=clip.bounds.origin.y
        let maxY=max(0,(documentView?.bounds.height ?? 0)-clip.bounds.height)
        let target=CGPoint(x:0,y:min(maxY,max(0,current-CGFloat(amount))))
        if prefs.mode == .smooth && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup{c in c.duration=0.1;c.allowsImplicitAnimation=true;clip.animator().setBoundsOrigin(target)}
        }else{clip.scroll(to:target)}
        reflectScrolledClipView(clip)
    }
}
