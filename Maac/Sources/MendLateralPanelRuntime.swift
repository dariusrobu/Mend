import AppKit
import CoreGraphics
import SwiftUI

@MainActor
private final class MendLateralPresentation: ObservableObject {
    @Published var shown = false
}

private final class MendLateralEdgeTriggerView: NSView {
    var entered: (() -> Void)?
    var exited: (() -> Void)?
    var clicked: (() -> Void)?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
        super.updateTrackingAreas()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { entered?() }
    override func mouseExited(with event: NSEvent) { exited?() }
    override func mouseDown(with event: NSEvent) { clicked?() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.07).setFill(); NSBezierPath(rect: dirtyRect).fill()
        NSColor.white.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: CGRect(x: bounds.midX-1, y: bounds.midY-12, width: 2, height: 24), xRadius: 1, yRadius: 1).fill()
    }
}

private final class MendLateralNativePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// One optional panel. No recurring pointer or window-list timer. Visibility
/// follows real mouse events and one-shot reveal/hide jobs.
@MainActor
final class MendLateralPanelController {
    private let store: MendLateralPanelStore
    private let monitor: SystemMonitor
    private let presentation = MendLateralPresentation()
    private var panel: MendLateralNativePanel?
    private var edgeTrigger: MendLateralNativePanel?
    private var shortcut: MendSingleCarbonShortcut?
    private let shelf = ShelfStore.shared
    private var ownsAppIcons = false
    private var selectedScreen: NSScreen?
    private var selectedID: String?
    private var targetFrame = CGRect.zero
    private var fullscreen = false
    private var draggingShelf = false
    private var manualHidden = false
    private var checkedFullscreenAt = Date.distantPast
    private var fullscreenDirty = true
    private var pendingSpaceTransition = false
    private var panelReleaseJob: DispatchWorkItem?
    private var previous: MendLateralPanelOptions?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pendingReveal: DispatchWorkItem?
    private var pendingHide: DispatchWorkItem?
    private var pendingFullscreen: DispatchWorkItem?

    init(store: MendLateralPanelStore, monitor: SystemMonitor) {
        self.store = store; self.monitor = monitor
    }

    func sync(screens: [NSScreen]) {
        let options = store.options
        guard options.shouldPresent, !screens.isEmpty else { stop(); return }
        let candidates = screens.map { MendDesktopDisplayInfo.id(for:$0) }
        let resolved = MendLateralDisplaySelection.resolve(requested:options.displayID,connected:candidates,primary:candidates.first)
        guard let resolved, let screen = screens.first(where:{ MendDesktopDisplayInfo.id(for:$0) == resolved }) else { stop(); return }
        let displayChanged = selectedID != resolved
        let behaviorChanged = previous?.visibility != options.visibility || previous?.aboveApps != options.aboveApps ||
            previous?.hideFullscreen != options.hideFullscreen
        let nextFrame = MendLateralPanelGeometry.frame(visible:screen.visibleFrame,config:options)
        selectedScreen = screen; selectedID = resolved; targetFrame = nextFrame
        let old = previous; previous = options

        if displayChanged || behaviorChanged { cancelPointerJobs() }
        if old?.revealDelay != options.revealDelay || old?.hideDelay != options.hideDelay { cancelPointerJobs() }
        if displayChanged || behaviorChanged { manualHidden = false }
        if options.hideFullscreen {
            syncFullscreenObservation()
            if displayChanged || behaviorChanged || old == nil {
                fullscreenDirty = true
                if MendEdgeFullscreenPolicy.needsBackgroundCheck(config: options, shown: presentation.shown, manuallyHidden: manualHidden) {
                    refreshFullscreen()
                }
            }
        } else {
            removeWorkspaceObservers(); fullscreen = false; fullscreenDirty = false
        }
        applyPanelConfiguration()

        if options.visibility == .shortcut {
            if shortcut == nil {
                let binding = MendSingleCarbonShortcut(owner: .edge, signature: 0x45444745)
                binding.onActivate = { [weak self] in self?.toggleExplicitly() }
                binding.onStatus = { [weak self] status in self?.store.shortcutStatus = status }
                shortcut = binding; binding.start()
            }
            let key = options.resolvedShortcutKey, mods = options.resolvedShortcutModifiers
            shortcut?.apply(enabled: true, chord: MendShortcutChord(keyCode: key.keyCode, flags: mods.flags), label: mods.rawValue + key.rawValue)
        } else { shortcut?.stop(); shortcut = nil; store.shortcutStatus = "Off" }
        if displayChanged || behaviorChanged { setShown(false) }
        if options.visibility != .hover { cancelPointerJobs() }
        reconcileVisibility()
    }

    private func makePanel(frame: CGRect) {
        let window = MendLateralNativePanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isOpaque = false; window.backgroundColor = .clear
        window.hasShadow = true
        window.ignoresMouseEvents = false
        window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.setAccessibilityIdentifier(DockInternalDesktopWindowPolicy.lateralIdentifier)
        let host = NSHostingView(rootView:MendLateralPanelHost(store:store,presentation:presentation,monitor:monitor,shelf:shelf,
            onHover: { [weak self] inside in self?.panelHover(inside) },
            shelfDrag: { [weak self] dragging in
                guard let self else { return }
                self.draggingShelf = dragging
                if dragging { self.cancelPointerJobs() }
                else { self.pointerMoved(); self.schedulePanelRelease() }
            },
            close: { [weak self] in self?.setShown(false) }))
        host.sizingOptions = []
        window.contentView = host
        panel = window
        applyPanelConfiguration()
    }

    private func applyPanelConfiguration() {
        guard let panel else { return }
        let options = store.options
        let expectedLevel: NSWindow.Level = options.overlaysApps ? .floating : NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow))+1)
        if panel.level != expectedLevel { panel.level = expectedLevel }
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle]
        if !options.hideFullscreen && options.overlaysApps { behavior.insert(.fullScreenAuxiliary) }
        if panel.collectionBehavior != behavior { panel.collectionBehavior = behavior }
        if panel.frame != targetFrame && !targetFrame.isEmpty { panel.setFrame(targetFrame,display:false) }
    }

    private func releasePanel() {
        panelReleaseJob?.cancel(); panelReleaseJob = nil
        guard let old = panel else { return }
        panel = nil
        old.orderOut(nil); old.contentView = nil; old.close()
    }

    private func schedulePanelRelease() {
        guard panel != nil, panelReleaseJob == nil, !presentation.shown, !draggingShelf else { return }
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.panelReleaseJob = nil
            if !self.presentation.shown && !self.draggingShelf { self.releasePanel() }
        }
        panelReleaseJob = job
        DispatchQueue.main.asyncAfter(deadline: .now()+15, execute: job)
    }

    func stop() {
        cancelPointerJobs(); removeWorkspaceObservers()
        shortcut?.stop(); shortcut = nil; store.shortcutStatus = "Off"
        edgeTrigger?.close(); edgeTrigger = nil
        targetFrame = .zero
        setShown(false)
        releasePanel()
        edgeTrigger?.close(); edgeTrigger = nil
        targetFrame = .zero; selectedID = nil; selectedScreen = nil
        manualHidden = false; draggingShelf = false; fullscreen = false; fullscreenDirty = true; pendingSpaceTransition = false; checkedFullscreenAt = .distantPast; previous = nil
    }

    private func setShown(_ value: Bool) {
        if value {
            guard !targetFrame.isEmpty else { return }
            panelReleaseJob?.cancel(); panelReleaseJob = nil
            if panel == nil { makePanel(frame: targetFrame) }
        }
        if presentation.shown != value { presentation.shown = value }
        if value {
            if let panel, !panel.isVisible { panel.orderFrontRegardless() }
        } else {
            if let panel, panel.isVisible { panel.orderOut(nil) }
            schedulePanelRelease()
        }
        syncMetricDemand()
        syncShelfDemand()
        syncIconDemand()
        syncFullscreenObservation()
        syncEdgeTrigger()
    }

    private func syncShelfDemand() {
        let visible = presentation.shown && store.options.visibleSections.contains { $0.kind == .shelf && !$0.collapsed }
        shelf.setVisible(visible, consumer: "edge")
    }

    private func syncIconDemand() {
        let needed = presentation.shown && store.options.visibleSections.contains {
            $0.kind == .apps && !$0.collapsed && !$0.items.isEmpty
        }
        guard needed != ownsAppIcons else { return }
        ownsAppIcons = needed
        if needed { MendApplicationIndex.shared.start(owner: "edge") }
        else { MendApplicationIndex.shared.stop(owner: "edge") }
    }

    private func syncMetricDemand() {
        let opts = store.options
        let visible = presentation.shown && opts.visibleSections.contains { $0.kind == .glance && !$0.collapsed }
        let metrics = Set(opts.metrics.compactMap { metric -> MonitorMetric? in
            switch metric {
            case .cpu: .cpu
            case .ram, .swap: .ram
            case .gpu: .gpu
            case .storage: .storage
            case .power, .thermal: .power
            case .battery: .battery
            case .download, .upload: .network
            }
        })
        monitor.setMetricsVisible(visible && !metrics.isEmpty, consumer: "edge", metrics: metrics)
    }

    /// The small edge tab is the only hidden-state tracking surface. No
    /// process-wide mouse monitor, even while the panel is visible.
    private func syncEdgeTrigger() {
        let opts = store.options
        guard opts.shouldPresent, !presentation.shown, !targetFrame.isEmpty,
              (opts.visibility == .hover || opts.visibility == .click),
              !(opts.hideFullscreen && fullscreen) else {
            edgeTrigger?.orderOut(nil); return
        }
        let frame = MendLateralPanelGeometry.hotspot(frame: targetFrame, side: opts.side)
        let tab: MendLateralNativePanel
        if let edgeTrigger { tab = edgeTrigger }
        else {
            tab = MendLateralNativePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            tab.backgroundColor = .clear; tab.isOpaque = false; tab.hasShadow = false
            tab.hidesOnDeactivate = false; tab.isReleasedWhenClosed = false; tab.isExcludedFromWindowsMenu = true
            tab.level = .floating
            tab.setAccessibilityIdentifier(DockInternalDesktopWindowPolicy.lateralIdentifier)
            let view = MendLateralEdgeTriggerView(frame: CGRect(origin: .zero, size: frame.size))
            view.entered = { [weak self] in self?.pointerMoved() }
            view.exited = { [weak self] in self?.cancelPointerJobs() }
            view.clicked = { [weak self] in
                guard let self, self.store.options.visibility == .click else { return }
                self.toggleExplicitly()
            }
            tab.contentView = view; edgeTrigger = tab
        }
        tab.collectionBehavior = opts.hideFullscreen ? [.canJoinAllSpaces, .stationary, .ignoresCycle] : [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        if tab.frame != frame { tab.setFrame(frame, display: false) }
        if !tab.isVisible { tab.orderFrontRegardless() }
    }

    func toggleFromMenu() {
        guard !targetFrame.isEmpty else { return }
        if store.options.visibility == .permanent { manualHidden = presentation.shown }
        toggleExplicitly()
    }

    private func toggleExplicitly() {
        let opts = store.options
        guard opts.shouldPresent, !targetFrame.isEmpty else { return }
        if !presentation.shown && opts.hideFullscreen {
            verifyCurrentFullscreen()
            if fullscreen { reconcileVisibility(); return }
        }
        cancelPointerJobs()
        setShown(!presentation.shown)
    }

    private func panelHover(_ inside: Bool) {
        guard !draggingShelf, store.options.visibility == .hover else { return }
        if inside { pendingHide?.cancel(); pendingHide = nil }
        else if presentation.shown { pointerMoved() }
    }

    private func cancelPointerJobs() {
        pendingReveal?.cancel(); pendingReveal = nil
        pendingHide?.cancel(); pendingHide = nil
    }

    private func pointerMoved() {
        let opts = store.options
        guard !draggingShelf, opts.visibility == .hover, opts.shouldPresent else { return }
        // Drag gestures at an edge do not accidentally reveal an overlay.
        if NSEvent.pressedMouseButtons != 0 && !presentation.shown {
            pendingReveal?.cancel(); pendingReveal=nil; return
        }
        let intent = MendLateralHoverPolicy.intent(config:opts,fullscreen:fullscreen,visible:presentation.shown,
                                                  point:NSEvent.mouseLocation,frame:targetFrame)
        switch intent {
        case .reveal:
            pendingHide?.cancel(); pendingHide=nil
            guard pendingReveal == nil else { return }
            let job = DispatchWorkItem { [weak self] in self?.finishReveal() }
            pendingReveal=job
            DispatchQueue.main.asyncAfter(deadline:.now()+opts.revealDelay,execute:job)
        case .hide:
            pendingReveal?.cancel(); pendingReveal=nil
            guard pendingHide == nil else { return }
            let job = DispatchWorkItem { [weak self] in self?.finishHide() }
            pendingHide=job
            DispatchQueue.main.asyncAfter(deadline:.now()+opts.hideDelay,execute:job)
        case .keep, .idle:
            cancelPointerJobs()
        }
    }
    private func finishReveal() {
        pendingReveal = nil
        let opts = store.options
        if opts.hideFullscreen {
            verifyCurrentFullscreen()
            if fullscreen { reconcileVisibility(); return }
        }
        guard NSEvent.pressedMouseButtons == 0,
              MendLateralHoverPolicy.intent(config:opts,fullscreen:fullscreen,visible:presentation.shown,
                                           point:NSEvent.mouseLocation,frame:targetFrame) == .reveal else { return }
        setShown(true)
    }
    private func finishHide() {
        pendingHide = nil
        let opts=store.options
        if !draggingShelf && MendLateralHoverPolicy.intent(config:opts,fullscreen:fullscreen,visible:presentation.shown,
                                        point:NSEvent.mouseLocation,frame:targetFrame) == .hide { setShown(false) }
    }

    private func syncFullscreenObservation() {
        let options = store.options
        guard !targetFrame.isEmpty, MendEdgeFullscreenPolicy.needsBackgroundCheck(
            config: options, shown: presentation.shown, manuallyHidden: manualHidden
        ) else {
            removeWorkspaceObservers()
            if options.hideFullscreen { fullscreenDirty = true }
            return
        }
        installWorkspaceObservers()
    }

    private func installWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scheduleFullscreenCheck(spaceChanged: name == NSWorkspace.activeSpaceDidChangeNotification) }
            })
        }
    }
    private func removeWorkspaceObservers() {
        for token in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        workspaceObservers.removeAll()
        pendingFullscreen?.cancel(); pendingFullscreen = nil
        pendingSpaceTransition = false
    }
    private func scheduleFullscreenCheck(spaceChanged: Bool) {
        fullscreenDirty = true
        pendingFullscreen?.cancel(); pendingFullscreen = nil
        pendingSpaceTransition = pendingSpaceTransition || spaceChanged
        guard MendEdgeFullscreenPolicy.needsBackgroundCheck(config: store.options, shown: presentation.shown, manuallyHidden: manualHidden) else {
            pendingSpaceTransition = false
            return
        }
        // Coalesce both activation and Space notifications. One settled
        // geometry snapshot replaces the previous pair of scans. Explicit
        // hover/click/shortcut revalidates immediately before revealing.
        let delay = pendingSpaceTransition ? MendEdgeFullscreenPolicy.spaceDelay : MendEdgeFullscreenPolicy.activationDelay
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingFullscreen = nil; self.pendingSpaceTransition = false
            guard MendEdgeFullscreenPolicy.needsBackgroundCheck(config:self.store.options,shown:self.presentation.shown,manuallyHidden:self.manualHidden) else { return }
            self.refreshFullscreen(); self.reconcileVisibility()
        }
        pendingFullscreen = job
        DispatchQueue.main.asyncAfter(deadline: .now()+delay, execute: job)
    }
    private func verifyCurrentFullscreen() {
        if fullscreenDirty || Date().timeIntervalSince(checkedFullscreenAt) > 1 { refreshFullscreen() }
    }
    private func refreshFullscreen() {
        guard store.options.hideFullscreen,let screen=selectedScreen,
              let number=(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            fullscreen=false;return
        }
        checkedFullscreenAt=Date(); fullscreenDirty = false
        let display=CGDisplayBounds(CGDirectDisplayID(number))
        guard !display.isEmpty,let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else {
            // Keep the last known state; the native collection behavior does
            // not request fullscreen auxiliary presentation in this mode.
            fullscreenDirty = true
            return
        }
        let own=ProcessInfo.processInfo.processIdentifier
        fullscreen=windows.contains { item in
            guard let pid=(item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,pid != own,
                  (item[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds=item[kCGWindowBounds as String] as? [String:Any],
                  let rect=CGRect(dictionaryRepresentation:bounds as CFDictionary) else { return false }
            return MendLateralPanelGeometry.coversDisplay(window:rect,display:display)
        }
    }
    private func reconcileVisibility() {
        let opts=store.options
        if !opts.shouldPresent || (opts.hideFullscreen && fullscreen) {
            cancelPointerJobs();setShown(false);return
        }
        if opts.visibility == .permanent { setShown(!manualHidden) }
        else {
            syncMetricDemand()
            syncShelfDemand()
            syncIconDemand()
            syncFullscreenObservation()
            syncEdgeTrigger()
            if opts.visibility == .hover { pointerMoved() }
        }
    }
}

private struct MendLateralPanelHost: View {
    @ObservedObject var store: MendLateralPanelStore
    @ObservedObject var presentation: MendLateralPresentation
    let monitor: SystemMonitor
    let shelf: ShelfStore
    let onHover: (Bool) -> Void
    let shelfDrag: (Bool) -> Void
    let close: () -> Void
    var body: some View {
        // Remove the metric views from the tree while hidden; their Combine
        // subscriptions then stop. Storage also uses the shared snapshot.
        if presentation.shown {
            MendLateralPanelContent(store:store,monitor:monitor,shelf:shelf,shelfDrag:shelfDrag,close:close).onHover(perform: onHover)
        } else { Color.clear }
    }
}

struct MendLateralPanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view=NSVisualEffectView()
        view.material = .hudWindow; view.blendingMode = .behindWindow; view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct MendLateralSurfaceView: View {
    let options: MendLateralPanelOptions
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius:options.side == .left ? 0 : 17,
            bottomLeadingRadius:options.side == .left ? 0 : 17,bottomTrailingRadius:options.side == .right ? 0 : 17,
            topTrailingRadius:options.side == .right ? 0 : 17)
    }
    var body: some View {
        Group {
            if reduceTransparency { shape.fill(Color(nsColor:.windowBackgroundColor)) }
            else {
                switch options.surface {
                case .glass: MendLateralPanelMaterial().opacity(options.opacity).clipShape(shape)
                case .transparent: shape.fill(Color(nsColor:.windowBackgroundColor).opacity(options.opacity*0.25))
                case .solid: shape.fill(Color(nsColor:.windowBackgroundColor).opacity(options.opacity))
                }
            }
        }.overlay(shape.strokeBorder(.white.opacity(0.23),lineWidth:0.7)).allowsHitTesting(false)
    }
}

private struct MendLateralItemIcon: View {
    let item:MendLateralItem
    let size:CGFloat
    @State private var image:NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage:image).resizable().scaledToFit() }
            else { Image(systemName:item.section.symbol).font(.system(size:size*0.75,weight:.medium)) }
        }.frame(width:size,height:size)
            .task(id:item.value) {
                image=nil
                guard item.section == .apps else { return }
                let loaded: NSImage? = await withCheckedContinuation { continuation in
                    MendApplicationIndex.shared.icon(forPath: item.value) { continuation.resume(returning: $0) }
                }
                guard !Task.isCancelled else { return }
                image=loaded
            }
    }
}

private struct MendLateralPanelContent: View {
    @ObservedObject var store:MendLateralPanelStore
    let monitor:SystemMonitor
    let shelf:ShelfStore
    let shelfDrag: (Bool) -> Void
    let close: () -> Void
    @State private var error:String?
    var body: some View {
        let options=store.options
        ScrollView(.vertical) {
            LazyVStack(spacing:5) {
                if options.visibility != .permanent && options.visibility != .hover {
                    Button(action:close) { Label("Close", systemImage: "xmark").font(.caption2) }
                        .buttonStyle(.plain)
                }
                ForEach(options.visibleSections) { section in
                    VStack(spacing:3) {
                        Button {
                            store.update { config in config.updateSection(section.kind) { $0.collapsed.toggle() } }
                        } label: {
                            HStack(spacing:3) {
                                Image(systemName:section.kind.symbol).font(.system(size:10,weight:.semibold))
                                if options.width>=122 { Text(section.kind.title).font(.system(size:10,weight:.semibold)).lineLimit(1) }
                                Spacer(minLength:0)
                                Image(systemName:section.collapsed ? "chevron.down" : "chevron.up").font(.system(size:8,weight:.semibold))
                            }.frame(height:22).padding(.horizontal,4).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel((section.collapsed ? "Expand " : "Collapse ")+section.kind.title)
                        if !section.collapsed {
                            if section.kind == .glance {
                                MendLateralGlanceView(monitor:monitor,metrics:options.metrics,wide:options.width>=122)
                            } else if section.kind == .shelf {
                                MendEdgeShelfContent(shelf:shelf,shelfDrag:shelfDrag)
                            } else if section.kind == .controls {
                                MendEdgeQuickControls()
                            } else if section.items.isEmpty {
                                Image(systemName:"plus").font(.caption).foregroundStyle(.secondary).frame(height:32)
                                    .help("Add items in Lateral Panel Settings")
                            } else {
                                ForEach(section.items) { item in itemButton(item,options:options) }
                            }
                        }
                    }
                    .padding(3)
                    .background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:8))
                }
                if let error { Text(error).font(.system(size:9)).foregroundStyle(.red).lineLimit(3) }
            }.padding(7)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(Color(nsColor:.labelColor))
        .background(MendLateralSurfaceView(options:options))
    }

    private func itemButton(_ item:MendLateralItem,options:MendLateralPanelOptions) -> some View {
        Button {
            guard let url=item.target else { error="Invalid reference";return }
            error=NSWorkspace.shared.open(url) ? nil : "Could not open "+item.name
        } label: {
            Group {
                if options.width>=122 && options.showLabels {
                    HStack(spacing:6) {
                        MendLateralItemIcon(item:item,size:28)
                        Text(item.name).font(.system(size:11,weight:.medium)).lineLimit(1)
                        Spacer(minLength:0)
                    }.padding(.horizontal,3)
                } else {
                    VStack(spacing:2) {
                        MendLateralItemIcon(item:item,size:28)
                        if options.showLabels { Text(item.name).font(.system(size:9)).lineLimit(1).minimumScaleFactor(0.65) }
                    }.frame(maxWidth:.infinity)
                }
            }
            .frame(height:options.width<122 && options.showLabels ? 54 : 40)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(item.name)
            .accessibilityLabel("Open "+item.name)
    }
}

private struct MendLateralGlanceView: View {
    @ObservedObject var monitor:SystemMonitor
    let metrics:[MendLateralMetric]
    let wide:Bool
    var body: some View {
        if metrics.isEmpty { Text("No metrics").font(.caption2).foregroundStyle(.secondary).frame(height:36) }
        ForEach(metrics) { metric in
            Group {
                if wide {
                    HStack(spacing:5) {
                        Image(systemName:metric.symbol).frame(width:17)
                        Text(metric.title).font(.system(size:10)).lineLimit(1)
                        Spacer(minLength:2)
                        Text(value(metric)).font(.system(size:11,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    }.padding(.horizontal,3)
                } else {
                    VStack(spacing:2) {
                        Image(systemName:metric.symbol).font(.system(size:15))
                        Text(value(metric)).font(.system(size:10,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    }.frame(maxWidth:.infinity)
                }
            }.frame(height:36)
                .help(metric.title+" · "+value(metric))
                .accessibilityLabel(metric.title+" "+value(metric))
        }
    }
    private func value(_ metric:MendLateralMetric) -> String {
        switch metric {
        case .cpu: percent(monitor.snapshot.cpu)
        case .ram: percent(monitor.snapshot.memory)
        case .gpu: percent(monitor.snapshot.gpu)
        case .storage: monitor.snapshot.storageFree.map { ByteCountFormatter.string(fromByteCount:Int64(clamping:$0),countStyle:.decimal) } ?? "—"
        case .power: monitor.snapshot.powerWatts.map { String(format:"%.1f W",$0) } ?? "—"
        case .download: monitor.preferences.rateUnit.format(monitor.snapshot.download)
        case .upload: monitor.preferences.rateUnit.format(monitor.snapshot.upload)
        case .battery: percent(monitor.snapshot.battery)
        case .swap: monitor.snapshot.swapUsed.map { ByteCountFormatter.string(fromByteCount:Int64(clamping:$0),countStyle:.decimal) } ?? "—"
        case .thermal: monitor.snapshot.thermal
        }
    }
    private func percent(_ value:Double?) -> String { value.map { String(format:"%.0f%%",$0) } ?? "—" }
}

private struct MendEdgeShelfDropZone: NSViewRepresentable {
    let shelf: ShelfStore
    func makeNSView(context: Context) -> FileDropView {
        let view = FileDropView(frame: .zero)
        view.diagnosticName = "edge-shelf"
        view.dropped = { [weak shelf] files in shelf?.add(files) }
        return view
    }
    func updateNSView(_ view: FileDropView, context: Context) {}
}

private final class MendEdgeShelfItemView: NSView, NSDraggingSource, ShelfInternalDragSource {
    var item: ShelfItem
    var open: (() -> Void)?
    var remove: (() -> Void)?
    var dragChanged: ((Bool) -> Void)?
    private var dragging = false

    init(item: ShelfItem) { self.item = item; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("Unavailable") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let title = (item.exists ? "▧ " : "⚠ ") + item.url.lastPathComponent
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingMiddle
        title.draw(in: bounds.insetBy(dx: 4, dy: 3), withAttributes: [
            .font: NSFont.systemFont(ofSize: 10), .paragraphStyle: paragraph,
            .foregroundColor: item.exists ? NSColor.labelColor : NSColor.secondaryLabelColor
        ])
    }
    override func mouseUp(with event: NSEvent) { if !dragging && item.exists { open?() } }
    override func mouseDragged(with event: NSEvent) {
        guard !dragging, item.exists else { return }
        dragging = true
        let draggingItem = NSDraggingItem(pasteboardWriter: item.url as NSURL)
        let icon = NSImage(systemSymbolName: "doc.fill", accessibilityDescription: nil) ?? NSImage(size: .init(width: 24, height: 24))
        draggingItem.setDraggingFrame(NSRect(x: 0, y: 0, width: 28, height: 28), contents: icon)
        dragChanged?(true)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy] }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false; dragChanged?(false)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(revealFile), keyEquivalent: "")
        reveal.target = self; menu.addItem(reveal)
        let remove = NSMenuItem(title: "Remove reference", action: #selector(removeFile), keyEquivalent: "")
        remove.target = self; menu.addItem(remove)
        return menu
    }
    @objc private func revealFile() { if item.exists { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } }
    @objc private func removeFile() { remove?() }
}

private struct MendEdgeShelfItemRow: NSViewRepresentable {
    let item: ShelfItem
    let shelf: ShelfStore
    let shelfDrag: (Bool) -> Void
    func makeNSView(context: Context) -> MendEdgeShelfItemView {
        MendEdgeShelfItemView(item: item)
    }
    func updateNSView(_ view: MendEdgeShelfItemView, context: Context) {
        if view.item != item { view.item = item; view.needsDisplay = true }
        view.toolTip = item.url.lastPathComponent
        view.open = { [weak shelf] in
            shelf?.selectedIDs = [item.id]; shelf?.previewSelected()
        }
        view.remove = { [weak shelf] in shelf?.remove([item.id]) }
        view.dragChanged = shelfDrag
    }
}

private struct MendEdgeShelfContent: View {
    @ObservedObject var shelf: ShelfStore
    let shelfDrag: (Bool) -> Void
    var body: some View {
        LazyVStack(spacing: 4) {
            ZStack {
                MendEdgeShelfDropZone(shelf: shelf)
                Label("Drop files", systemImage: "tray.and.arrow.down")
                    .font(.caption2).foregroundStyle(.secondary).allowsHitTesting(false)
            }.frame(height: 32)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
            ForEach(shelf.items) { item in
                MendEdgeShelfItemRow(item: item, shelf: shelf, shelfDrag: shelfDrag).frame(height: 22)
            }
        }
    }
}

private struct MendEdgeQuickControls: View {
    private let audio = MendAudioMixer.shared
    private let brightness = MendDisplayBrightness.shared
    @State private var audioEnabled = false
    @State private var brightnessEnabled = false
    @ObservedObject private var timer = HairlineTimerStore.shared
    var body: some View {
        VStack(spacing: 4) {
            if audioEnabled {
                HStack(spacing: 8) {
                    Button { audio.step(-0.0625) } label: { Image(systemName: "speaker.minus") }.help("Volume down")
                    Button { audio.toggleMasterMute() } label: { Image(systemName: "speaker.slash") }.help("Toggle mute")
                    Button { audio.step(0.0625) } label: { Image(systemName: "speaker.plus") }.help("Volume up")
                }
            }
            if brightnessEnabled {
                HStack(spacing: 14) {
                    Button { brightness.step(-0.0625) } label: { Image(systemName: "sun.min") }.help("Brightness down")
                    Button { brightness.step(0.0625) } label: { Image(systemName: "sun.max") }.help("Brightness up")
                }
            }
            Button { if timer.state.running { timer.pause() } else { timer.start() } } label: {
                Label(timer.state.running ? "Pause timer" : "Start timer", systemImage: "timer")
                    .font(.caption2)
            }
        }.buttonStyle(.borderless)
            .onReceive(audio.$enabled.removeDuplicates()) { audioEnabled = $0 }
            .onReceive(brightness.$enabled.removeDuplicates()) { brightnessEnabled = $0 }
    }
}
