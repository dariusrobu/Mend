import AppKit
import Carbon
import CoreGraphics
import SwiftUI

private let launchpadDragSpace = "Mend.ClassicLaunchpad.Drag"

private enum LaunchpadDragTarget: Hashable {
    case tile(String), rootTile(String), folderBounds, root, page(Int)
}
private struct LaunchpadDragFrames: PreferenceKey {
    static var defaultValue: [LaunchpadDragTarget: CGRect] = [:]
    static func reduce(value: inout [LaunchpadDragTarget: CGRect], nextValue: () -> [LaunchpadDragTarget: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}
private extension View {
    func launchpadTarget(_ target: LaunchpadDragTarget) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: LaunchpadDragFrames.self, value: [target: proxy.frame(in: .named(launchpadDragSpace))])
            }.allowsHitTesting(false)
        }
    }
}

private enum LaunchpadItem: Identifiable {
    case app(LaunchpadApp)
    case folder(LaunchpadFolder, [LaunchpadApp])

    var id: String {
        switch self {
        case .app(let app): return app.id
        case .folder(let folder, _): return folder.id
        }
    }
    var name: String {
        switch self {
        case .app(let app): return app.name
        case .folder(let folder, _): return folder.name
        }
    }
    var isFolder: Bool { if case .folder = self { return true }; return false }
}

private final class LaunchpadPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class ClassicLaunchpadController: NSObject, NSWindowDelegate {
    private var panel: LaunchpadPanel?
    private var keyMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?
    private var outsideClickMonitor: Any?
    private var displayObserver: NSObjectProtocol?
    private var movePage: ((Int) -> Void)?
    private var handleEscape: (() -> Bool)?
    private let shortcutBinding = MendSingleCarbonShortcut(owner: .launchpad, signature: 0x4D4C5044)
    private var settingsWindow: NSWindow?
    private var cornerMonitor: Any?
    private var cornerScreenObserver:NSObjectProtocol?
    private var cornerFrames:[CGRect]=[]
    private var cornerLocalMonitor: Any?
    private var cornerWork: DispatchWorkItem?
    private var cornerActive = false
    private var lastCorner: LaunchpadCorner?
    private let store = LaunchpadStore()
    var onboardingOptions: LaunchpadOptions { store.options }
    func updateOnboardingOptions(_ edit: (inout LaunchpadOptions) -> Void) {
        var next = store.options; edit(&next); store.options = next
    }
    private var appIndexObserver: NSObjectProtocol?
    private var appRefreshWork: DispatchWorkItem?
    private var active = false

    func start() {
        guard !active else { return }; active=true
        MendApplicationIndex.shared.start(owner: "launchgrid")
        if appIndexObserver == nil {
            appIndexObserver = NotificationCenter.default.addObserver(forName: Notification.Name("mend.application.index.invalidated"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.panel?.isVisible == true || self.settingsWindow?.isVisible == true else { return }
                    self.appRefreshWork?.cancel()
                    let work=DispatchWorkItem{[weak self] in
                        guard let self,self.active,self.panel?.isVisible==true || self.settingsWindow?.isVisible==true else{return}
                        self.appRefreshWork=nil;self.refreshApps()
                    }
                    self.appRefreshWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
                }
            }
        }
        store.onOptionsChange = { [weak self] in self?.updateTriggers() }
        shortcutBinding.onActivate = { [weak self] in
            Diagnostics.log("LAUNCHPAD hotkey pressed")
            self?.toggle()
        }
        shortcutBinding.onStatus = { [weak self] value in self?.store.shortcutStatus = value }
        shortcutBinding.start()
        updateTriggers()
    }

    private func updateTriggers() {
        guard active else { return }
        let options = store.options
        let flags: CGEventFlags
        switch options.shortcutModifiers {
        case .commandShift: flags = [.maskCommand, .maskShift]
        case .controlOption: flags = [.maskControl, .maskAlternate]
        case .commandOption: flags = [.maskCommand, .maskAlternate]
        case .commandControl: flags = [.maskCommand, .maskControl]
        }
        let chord = LaunchpadStore.shortcutKeys.first(where: { $0.0 == options.shortcutKey })
            .map { MendShortcutChord(keyCode: UInt16($0.1), flags: flags) }
        shortcutBinding.apply(enabled: options.keyboardEnabled, chord: chord,
                              label: options.shortcutModifiers.rawValue + options.shortcutKey)
        guard lastCorner != options.corner else { return }
        lastCorner = options.corner
        stopCorner()
        guard options.corner != .off else { return }
        cornerFrames=NSScreen.screens.map(\.frame)
        cornerScreenObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main){[weak self] _ in
            Task{@MainActor in self?.cornerFrames=NSScreen.screens.map(\.frame)}
        }
        // Observe mouse moves only when this optional trigger is enabled. No polling.
        cornerMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            self?.checkCorner()
        }
        cornerLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.checkCorner()
            return event
        }
    }

    private func pointerIsInCorner() -> Bool {
        let pointer = NSEvent.mouseLocation
        let corner = store.options.corner
        return cornerFrames.contains { frame in
            guard frame.contains(pointer) else { return false }
            let left = pointer.x - frame.minX < 4, right = frame.maxX - pointer.x <= 4
            let lower = pointer.y - frame.minY < 4, upper = frame.maxY - pointer.y <= 4
            switch corner {
            case .off: return false
            case .topLeft: return left && upper
            case .topRight: return right && upper
            case .bottomLeft: return left && lower
            case .bottomRight: return right && lower
            }
        }
    }
    private func checkCorner() {
        guard pointerIsInCorner() else {
            cornerWork?.cancel(); cornerWork = nil; cornerActive = false
            return
        }
        guard !cornerActive && cornerWork == nil && panel?.isVisible != true else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.cornerWork?.isCancelled == false else { return }
            self.cornerWork = nil
            guard self.pointerIsInCorner() else { return }
            self.cornerActive = true
            self.open()
        }
        cornerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
    private func stopCorner() {
        if let cornerMonitor { NSEvent.removeMonitor(cornerMonitor) }
        if let cornerLocalMonitor { NSEvent.removeMonitor(cornerLocalMonitor) }
        cornerMonitor = nil; cornerLocalMonitor = nil
        if let cornerScreenObserver{NotificationCenter.default.removeObserver(cornerScreenObserver);self.cornerScreenObserver=nil}
        cornerFrames=[]
        cornerWork?.cancel(); cornerWork = nil; cornerActive = false
    }

    func stop() {
        active=false
        if let appIndexObserver { NotificationCenter.default.removeObserver(appIndexObserver); self.appIndexObserver = nil }
        appRefreshWork?.cancel(); appRefreshWork = nil
        MendApplicationIndex.shared.stop(owner: "launchgrid")
        close(); stopCorner()
        shortcutBinding.stop()
        lastCorner = nil
        store.onOptionsChange = nil
    }

    @objc func toggle() {
        if panel?.isVisible == true { close() } else { open() }
    }
    @objc func openSettings() {
        close(); refreshApps()
        if settingsWindow == nil {
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            let available = screen?.visibleFrame.size ?? CGSize(width: 940, height: 690)
            let width = min(940, max(320, available.width - 40))
            let height = min(690, max(320, available.height - 70))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "LaunchGrid — Mend"
            window.delegate=self
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: ClassicLaunchpadSettingsView(store: store) { [weak self] in
                self?.settingsWindow?.close()
                self?.open()
            })
            host.sizingOptions = []
            window.contentView = host
            window.contentMinSize = NSSize(width: min(width, 720), height: min(height, 510))
            window.setContentSize(NSSize(width: width, height: height))
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification:Notification) {
        guard let window=notification.object as? NSWindow,settingsWindow===window else{return}
        settingsWindow=nil
        if panel?.isVisible != true{appRefreshWork?.cancel();appRefreshWork=nil}
        // Release the SwiftUI view graph after the close callback returns.
        DispatchQueue.main.async{window.contentView=nil;window.delegate=nil}
    }

    @objc func open() {
        guard active else { return }
        if let panel, panel.isVisible {
            panel.orderFrontRegardless()
            panel.makeKey()
            return
        }
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        refreshApps()
        let options = store.options
        let wallpaper: NSImage?
        switch options.background {
        case .wallpaper:
            wallpaper = NSWorkspace.shared.desktopImageURL(for: screen).flatMap(NSImage.init(contentsOf:))
        case .custom:
            wallpaper = NSImage(contentsOfFile: options.customWallpaperPath)
        default: wallpaper = nil
        }
        let frame: CGRect
        if options.mode == .compact {
            let visible = screen.visibleFrame
            let width = min(visible.width * 0.88, 1250), height = min(visible.height * 0.83, 850)
            frame = CGRect(x: visible.midX-width/2, y: visible.midY-height/2, width: width, height: height)
        } else { frame = screen.frame }
        let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let builtIn = (screenNumber.map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false) && options.mode == .fullscreen
        close()
        // An ordinary activating panel can switch to Mend’s Desktop Space and
        // hide behind a native fullscreen window. A nonactivating panel joins
        // Spaces as a fullscreen auxiliary window without changing the owner’s
        // global presentation options or making the fullscreen app resign.
        let initialPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let panel = LaunchpadPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = options.mode == .compact
        let hostingView = NSHostingView(rootView: ClassicLaunchpadView(
            store: store, wallpaper: wallpaper, builtIn: builtIn, close: { [weak self] in self?.close() },
            settings: { [weak self] in self?.openSettings() }, registerPageMove: { [weak self] callback in self?.movePage = callback },
            registerEscape: { [weak self] callback in self?.handleEscape = callback }
        ))
        hostingView.sizingOptions = []
        // Real source wallpaper is rendered opaquely in SwiftUI. When the OS cannot
        // expose a wallpaper (dynamic/video desktop), use actual AppKit backdrop
        // blur plus dark scrim rather than a transparent artificial gradient.
        let rect = CGRect(origin: .zero, size: frame.size)
        let effect = NSVisualEffectView(frame: rect)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.autoresizingMask = [.width, .height]
        if options.mode == .compact { effect.wantsLayer = true; effect.layer?.cornerRadius = 20; effect.layer?.masksToBounds = true }
        hostingView.frame = rect
        hostingView.autoresizingMask = [.width, .height]
        effect.addSubview(hostingView)
        panel.contentView = effect
        panel.setFrame(frame, display: false)
        self.panel = panel
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            switch event.keyCode {
            case 53:
                if self.handleEscape?() != true { self.close() }
                return nil
            case 123, 124:
                if let editor = self.panel?.firstResponder as? NSTextView, !editor.string.isEmpty { return event }
                self.movePage?(event.keyCode == 123 ? -1 : 1); return nil
            default: return event
            }
        }
        // Do not observe NSApp.didResignActive: nonactivating panels and native
        // dragging can legitimately leave Mend inactive. That observer closed
        // the launcher during drag sessions and raced fullscreen presentation.
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self, weak panel] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != initialPID,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor in
                guard let self, let panel, self.panel === panel, panel.attachedSheet == nil, NSApp.modalWindow == nil else { return }
                self.close()
            }
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak panel] _ in
            Task { @MainActor in
                guard let self, let panel, self.panel === panel, panel.attachedSheet == nil, NSApp.modalWindow == nil,
                      !panel.frame.contains(NSEvent.mouseLocation) else { return }
                self.close()
            }
        }
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        Diagnostics.log("LAUNCHPAD opened apps=\(store.apps.count) screen=\(screen.localizedName) wallpaper=\(wallpaper != nil) visible=\(panel.isVisible) key=\(panel.isKeyWindow)")
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver); self.workspaceObserver = nil }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor); self.outsideClickMonitor = nil }
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver); self.displayObserver = nil }
        if let retiring=panel {
            retiring.close()
            DispatchQueue.main.async{retiring.contentView=nil}
        }
        panel=nil;movePage=nil;handleEscape=nil
        if settingsWindow?.isVisible != true{appRefreshWork?.cancel();appRefreshWork=nil}
    }

    private func refreshApps() {
        MendApplicationIndex.shared.requestApps { [weak self] apps, utilities in
            self?.store.updateApps(apps, utilities: utilities)
        }
    }
}

private enum LaunchpadTab: String, CaseIterable { case all = "All apps", favorites = "Favorites", recents = "Recents", newlyAdded = "New" }

private struct ClassicLaunchpadView: View {
    @ObservedObject var store: LaunchpadStore
    let wallpaper: NSImage?
    let builtIn: Bool
    let close: () -> Void
    let settings: () -> Void
    let registerPageMove: (@escaping (Int) -> Void) -> Void
    let registerEscape: (@escaping () -> Bool) -> Void

    @State private var search = ""
    @State private var page = 0
    @State private var parentPage = 0
    @State private var folderID: String?
    @State private var tab = LaunchpadTab.all
    @State private var inlineRenameID: String?
    @State private var inlineName = ""
    @State private var draggedItem: LaunchpadItem?
    @State private var dragLocation: CGPoint?
    @State private var targetFrames: [LaunchpadDragTarget: CGRect] = [:]
    @State private var suppressClickUntil = Date.distantPast
    @State private var selectedApps = Set<String>()
    @FocusState private var searchFocused: Bool
    @FocusState private var titleFocused: Bool

    private var visibleApps: [String: LaunchpadApp] {
        let hidden = Set(store.library.hidden)
        return Dictionary(uniqueKeysWithValues: store.apps.filter { !hidden.contains($0.id) }.map { ($0.id, $0) })
    }
    private var folder: LaunchpadFolder? { store.library.folders.first { $0.id == folderID } }
    private var tabs: [LaunchpadTab] { [.all] + (store.options.showFavorites ? [.favorites] : []) + (store.options.showRecents ? [.recents] : []) + (store.options.showNew == true ? [.newlyAdded] : []) }
    private func sorted(_ items: [LaunchpadItem]) -> [LaunchpadItem] {
        switch store.options.sorting {
        case .manual: return items
        case .ascending: return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .descending: return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        }
    }
    private var rootItems: [LaunchpadItem] {
        let apps = visibleApps
        return sorted(store.library.order.compactMap { id in
            if let app = apps[id] { return .app(app) }
            if let folder = store.library.folders.first(where: { $0.id == id }) { return .folder(folder, folder.apps.compactMap { apps[$0] }) }
            return nil
        })
    }
    private var shown: [LaunchpadItem] {
        let apps = visibleApps
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty { return store.apps.filter { apps[$0.id] != nil && $0.name.localizedStandardContains(term) }.map(LaunchpadItem.app) }
        if let folder { return sorted(folder.apps.compactMap { apps[$0].map(LaunchpadItem.app) }) }
        if tab == .favorites { return sorted(store.library.favorites.compactMap { apps[$0].map(LaunchpadItem.app) }) }
        if tab == .recents { return store.library.recents.compactMap { apps[$0].map(LaunchpadItem.app) } }
        if tab == .newlyAdded { return (store.library.newlyDiscovered ?? []).compactMap { apps[$0].map(LaunchpadItem.app) } }
        return rootItems
    }
    private var isSearching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canDrag: Bool { !isSearching && tab == .all }
    private var folderOnScreen: LaunchpadFolder? { isSearching ? nil : folder }
    private var draggingOutsideFolder: Bool {
        guard folderOnScreen != nil, let draggedItem, !draggedItem.isFolder, let point = dragLocation,
              let bounds = targetFrames[.folderBounds] else { return false }
        return !bounds.contains(point)
    }

    var body: some View {
        GeometryReader { geometry in
            let rootLayout = ClassicLaunchpadLayout(size: geometry.size, builtIn: builtIn, options: store.options)
            let all = shown
            let layout = folderOnScreen != nil ? ClassicLaunchpadLayout(folderWithin: rootLayout, size: geometry.size, itemCount: all.count) : rootLayout
            let pageCount = max(1, (all.count + layout.itemsPerPage - 1) / layout.itemsPerPage)
            let safePage = min(page, pageCount - 1)
            let visible = Array(all.dropFirst(safePage * layout.itemsPerPage).prefix(layout.itemsPerPage))
            ZStack {
                background(size: geometry.size)
                if let folder = folderOnScreen {
                    parentBackdrop(layout: rootLayout)
                    Color.black.opacity(draggingOutsideFolder ? 0.04 : 0.25)
                        .contentShape(Rectangle())
                        .onTapGesture { if draggedItem == nil && Date() >= suppressClickUntil { leaveFolder() } }
                    VStack(spacing: 0) {
                        header(layout: rootLayout)
                        searchBar(layout: rootLayout, first: nil)
                        Spacer()
                    }.padding(.top, 42 * rootLayout.scale)
                    folderCard(folder, visible: visible, all: all, count: pageCount, safe: safePage,
                               layout: layout, rootCapacity: rootLayout.itemsPerPage)
                    if draggingOutsideFolder {
                        Label("Release to move to All Apps", systemImage: "arrow.up.left.square")
                            .font(.system(size: 14 * rootLayout.scale, weight: .semibold))
                            .foregroundStyle(.white).padding(10 * rootLayout.scale)
                            .background(.black.opacity(0.82), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 28 * rootLayout.scale)
                            .allowsHitTesting(false)
                    }
                } else {
                    VStack(spacing: 0) {
                        header(layout: layout)
                        searchBar(layout: layout, first: visible.first)
                        if !isSearching && tabs.count > 1 { tabBar(layout: layout) }
                        if isSearching { Color.clear.frame(height: 18 * layout.scale) }
                        else if layout.usesLegacyLayout && tabs.count <= 1 { Spacer(minLength: 12 * layout.scale) }
                        else { Color.clear.frame(height: 16 * layout.scale) }
                        if all.isEmpty {
                            Text(isSearching ? "No apps found" : "No apps yet")
                                .font(.system(size: 16 * layout.scale)).foregroundStyle(.white.opacity(0.82))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isSearching ? .top : .center)
                        } else {
                            grid(visible: visible, layout: layout, rootCapacity: rootLayout.itemsPerPage)
                                .frame(maxHeight: .infinity, alignment: isSearching || layout.usesLegacyLayout ? .top : .center)
                        }
                        pageDots(all: all, count: pageCount, safe: safePage, layout: layout)
                    }.padding(.top, 42 * layout.scale)
                    if pageCount > 1 {
                        HStack {
                            pageArrow("chevron.left", scale: layout.scale, disabled: safePage == 0) { page = max(0, safePage - 1) }
                            Spacer()
                            pageArrow("chevron.right", scale: layout.scale, disabled: safePage >= pageCount - 1) { page = min(pageCount - 1, safePage + 1) }
                        }.padding(.horizontal, 28 * layout.scale)
                    }
                }
                if let draggedItem, let dragLocation {
                    tile(draggedItem, layout: layout)
                        .scaleEffect(0.78).opacity(0.94)
                        .shadow(color: .black.opacity(0.55), radius: 12, y: 7)
                        .position(dragLocation).allowsHitTesting(false).zIndex(100)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .coordinateSpace(name: launchpadDragSpace)
            .onPreferenceChange(LaunchpadDragFrames.self) { targetFrames = $0 }
            .onAppear {
                DispatchQueue.main.async { searchFocused = true }
                registerPageMove { delta in page = min(max(0, page + delta), pageCount - 1) }
                registerEscape { escape() }
            }
            .onChange(of: pageCount) { _, count in
                page = min(page, count - 1)
                registerPageMove { delta in page = min(max(0, page + delta), count - 1) }
            }
            .onChange(of: store.options.sorting) { _, _ in if draggedItem == nil { page = 0 } }
            .onChange(of: store.library.folders) { _, folders in
                if let id = folderID, !folders.contains(where: { $0.id == id }) { leaveFolder() }
            }
        }
    }

    private func parentBackdrop(layout: ClassicLaunchpadLayout) -> some View {
        let items = rootItems
        let current = min(parentPage, max(0, (items.count - 1) / layout.itemsPerPage))
        let visible = Array(items.dropFirst(current * layout.itemsPerPage).prefix(layout.itemsPerPage))
        return VStack(spacing: 0) {
            Color.clear.frame(height: 136 * layout.scale)
            if layout.usesLegacyLayout { Spacer(minLength: 12 * layout.scale) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.gridCellWidth), spacing: layout.columnSpacing), count: layout.columns), spacing: layout.rowSpacing) {
                ForEach(visible) { item in
                    tile(item, layout: layout).launchpadTarget(.rootTile(item.id))
                        .overlay {
                            if draggingOutsideFolder, hoveredTarget == .rootTile(item.id) {
                                RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.95), lineWidth: 3)
                            }
                        }
                }
            }.frame(width: layout.gridWidth, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: layout.usesLegacyLayout ? .top : .center)
            Color.clear.frame(height: 72 * layout.scale)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(draggingOutsideFolder ? 0.88 : 0.42)
            .allowsHitTesting(false)
    }

    private func folderCard(_ folder: LaunchpadFolder, visible: [LaunchpadItem], all: [LaunchpadItem], count: Int, safe: Int,
                            layout: ClassicLaunchpadLayout, rootCapacity: Int) -> some View {
        let activeRows = max(1, min(layout.rows, (visible.count + layout.columns - 1) / layout.columns))
        let gridHeight = CGFloat(activeRows) * layout.tileHeight + CGFloat(activeRows - 1) * layout.rowSpacing
        return VStack(spacing: 14 * layout.scale) {
            folderTitle(folder, layout: layout)
            if visible.isEmpty {
                Text("Empty folder").font(.system(size: 15 * layout.scale)).foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, minHeight: gridHeight)
            } else {
                grid(visible: visible, layout: layout, rootCapacity: rootCapacity).frame(height: gridHeight, alignment: .top)
            }
            if count > 1 {
                HStack {
                    pageArrow("chevron.left", scale: layout.scale * 0.66, disabled: safe == 0) { page = max(0, safe - 1) }
                    pageDots(all: all, count: count, safe: safe, layout: layout, insideFolder: true)
                    pageArrow("chevron.right", scale: layout.scale * 0.66, disabled: safe >= count - 1) { page = min(count - 1, safe + 1) }
                }
            }
            Label("Drag an app outside the folder to move it back", systemImage: "arrow.up.left.square")
                .font(.system(size: 11 * layout.scale)).foregroundStyle(.white.opacity(0.65))
        }.padding(24 * layout.scale).frame(width: layout.folderCardWidth)
            .background {
                RoundedRectangle(cornerRadius: 22 * layout.scale)
                    .fill(.black.opacity(0.80))
                    .onTapGesture { }
            }
            .overlay { RoundedRectangle(cornerRadius: 22 * layout.scale).strokeBorder(.white.opacity(draggingOutsideFolder ? 0.65 : 0.20), lineWidth: draggingOutsideFolder ? 2 : 1).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.45), radius: 28, y: 12)
            .launchpadTarget(.folderBounds)
    }

    @ViewBuilder private func folderTitle(_ folder: LaunchpadFolder, layout: ClassicLaunchpadLayout) -> some View {
        if inlineRenameID == folder.id {
            HStack(spacing: 10 * layout.scale) {
                TextField("Folder name", text: $inlineName).textFieldStyle(.plain)
                    .multilineTextAlignment(.center).font(.system(size: 23 * layout.scale, weight: .medium))
                    .foregroundStyle(.white).focused($titleFocused).onSubmit { commitRename() }
                    .padding(6 * layout.scale).background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: 340 * layout.scale).accessibilityLabel("Folder name")
                Button { commitRename() } label: { Image(systemName: "checkmark.circle.fill") }.help("Save name")
                Button { cancelRename() } label: { Image(systemName: "xmark.circle") }.help("Cancel rename")
            }.buttonStyle(.plain).foregroundStyle(.white).font(.system(size: 20 * layout.scale))
        } else {
            Button { startRename(folder) } label: {
                HStack(spacing: 8 * layout.scale) {
                    Text(folder.name).font(.system(size: 23 * layout.scale, weight: .medium)).lineLimit(1)
                    Image(systemName: "pencil").font(.system(size: 13 * layout.scale)).foregroundStyle(.white.opacity(0.55))
                }.foregroundStyle(.white)
            }.buttonStyle(.plain).help("Click to rename this folder").accessibilityLabel("Rename folder \(folder.name)")
        }
    }

    @ViewBuilder private func background(size: CGSize) -> some View {
        if let wallpaper {
            ZStack {
                Color.black
                // Overscan by the blur radius, then clip after rendering. This avoids
                // transparent blur fringes showing other windows at the screen edges.
                Image(nsImage: wallpaper).resizable().scaledToFill()
                    .frame(width: size.width + 140, height: size.height + 140)
                    .clipped().blur(radius: 42)
                    .frame(width: size.width, height: size.height).clipped()
                Color.black.opacity(0.27)
            }.frame(width: size.width, height: size.height).clipped()
        } else if store.options.background == .dark {
            Color(red: 0.10, green: 0.11, blue: 0.13)
        } else {
            // AppKit behind-window blur is supplied by the containing NSVisualEffectView.
            // A strong dark scrim prevents legible content from showing through.
            Color.black.opacity(0.72)
        }
    }
    private func header(layout: ClassicLaunchpadLayout) -> some View {
        HStack(spacing: 15 * layout.scale) {
            if folder != nil {
                Button { leaveFolder() } label: { Label("All apps", systemImage: "chevron.left") }
                    .buttonStyle(.plain)
                    .launchpadTarget(.root)
                    .overlay { if hoveredTarget == .root { RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2).allowsHitTesting(false) } }
            }
            if !selectedApps.isEmpty {
                Menu("Organize \(selectedApps.count) apps") {
                    ForEach(store.library.folders) { folder in Button("Move to \(folder.name)") { moveSelection(into: folder.id) } }
                    Button("Create folder") { if let id = store.library.createFolder("New Folder") { moveSelection(into: id); openFolder(id); if let new = folder { startRename(new) } } }
                    Button("Move to All apps") { for id in selectedApps { store.library.moveToRoot(id) }; selectedApps.removeAll() }
                    Button("Hide selected") { for id in selectedApps { store.library.hide(id, hidden: true) }; selectedApps.removeAll() }
                    Divider()
                    Button("Clear selection") { selectedApps.removeAll() }
                }.menuStyle(.borderlessButton).fixedSize()
            } else if canDrag && folderOnScreen == nil {
                Text("Drag an app onto another to make a folder; ⌘-click to select multiple.").font(.caption).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
            }
            Spacer()
            Button(action: settings) { Image(systemName: "gearshape") }.buttonStyle(.plain).help("Launchpad settings").accessibilityLabel("Launchpad settings")
            Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.plain).help("Close Launchpad").accessibilityLabel("Close Launchpad")
        }.font(.system(size: layout.fontSize, weight: .medium)).foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 34 * layout.scale).padding(.top, 20 * layout.scale)
    }
    private func searchBar(layout: ClassicLaunchpadLayout, first: LaunchpadItem?) -> some View {
        HStack(spacing: 5 * layout.scale) {
            Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.7))
            TextField("Search apps", text: $search).textFieldStyle(.plain).foregroundStyle(.white)
                .focused($searchFocused).onSubmit { if let first, isSearching { activate(first) } }
            if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).accessibilityLabel("Clear search") }
        }.font(.system(size: 15 * layout.scale)).padding(.horizontal, 10 * layout.scale)
            .frame(width: 260 * layout.scale, height: 30 * layout.scale)
            .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.23)))
            .padding(.top, 8 * layout.scale).onChange(of: search) { _, term in page = 0; if !term.isEmpty { cancelRename() } }
    }
    private func tabBar(layout: ClassicLaunchpadLayout) -> some View {
        HStack(spacing: 8 * layout.scale) {
            ForEach(tabs, id: \.self) { item in
                Button(item.rawValue) { tab = item; page = 0 }
                    .buttonStyle(.plain).padding(.horizontal, 10 * layout.scale).padding(.vertical, 4 * layout.scale)
                    .background(.white.opacity(tab == item ? 0.2 : 0), in: Capsule())
            }
        }.font(.system(size: 12 * layout.scale, weight: .medium)).foregroundStyle(.white).padding(.top, 7 * layout.scale)
    }
    private func grid(visible: [LaunchpadItem], layout: ClassicLaunchpadLayout, rootCapacity: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.gridCellWidth), spacing: layout.columnSpacing), count: layout.columns), spacing: layout.rowSpacing) {
            ForEach(visible) { item in tileButton(item, layout: layout, rootCapacity: rootCapacity) }
        }.frame(width: layout.gridWidth, alignment: .leading)
    }
    @ViewBuilder private func tileButton(_ item: LaunchpadItem, layout: ClassicLaunchpadLayout, rootCapacity: Int) -> some View {
        let button = Button { activate(item) } label: { tile(item, layout: layout) }.buttonStyle(.plain)
            .overlay(alignment: .topTrailing) { if selectedApps.contains(item.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).background(.white, in: Circle()).padding(3).allowsHitTesting(false) } }
            .accessibilityLabel(item.isFolder ? "\(item.name), folder" : item.name)
            .contextMenu { itemMenu(item) }
        if canDrag {
            // A local gesture is intentionally independent of the OS drag session:
            // it works inside a nonactivating fullscreen auxiliary panel, doesn't
            // require private/registered UTI types, and never starts another app.
            button.frame(width: layout.tileWidth, height: layout.tileHeight)
                .contentShape(Rectangle())
                .launchpadTarget(.tile(item.id))
                .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(launchpadDragSpace))
                    .onChanged { value in
                        if draggedItem == nil {
                            draggedItem = item; searchFocused = false; cancelRename(); prepareManualOrder()
                        }
                        dragLocation = value.location
                    }
                    .onEnded { value in finishDrag(item, location: value.location, layout: layout, rootCapacity: rootCapacity) })
                .opacity(draggedItem?.id == item.id ? 0.35 : 1)
                .overlay { dropIndicator(item, layout: layout).allowsHitTesting(false) }
        } else { button }
    }
    private func tile(_ item: LaunchpadItem, layout: ClassicLaunchpadLayout) -> some View {
        VStack(spacing: 7 * layout.scale) {
            Group {
                switch item {
                case .app(let app): Image(nsImage: app.icon).resizable().interpolation(.high).frame(width: layout.iconSize, height: layout.iconSize)
                case .folder(_, let apps):
                    let mini = layout.iconSize * (28.0 / 96.0)
                    ZStack {
                        RoundedRectangle(cornerRadius: layout.iconSize * 0.21).fill(.white.opacity(0.25))
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(mini), spacing: 2 * layout.scale), count: 3), spacing: 2 * layout.scale) {
                            ForEach(apps.prefix(9)) { app in Image(nsImage: app.icon).resizable().frame(width: mini, height: mini) }
                        }
                    }.frame(width: layout.iconSize, height: layout.iconSize)
                }
            }.shadow(color: .black.opacity(0.3), radius: 5, y: 3)
            Text(item.name).font(.system(size: layout.fontSize)).foregroundStyle(.white).lineLimit(1).shadow(color: .black.opacity(0.7), radius: 3)
        }.frame(width: layout.tileWidth, height: layout.tileHeight)
            .contentShape(Rectangle())
    }
    @ViewBuilder private func itemMenu(_ item: LaunchpadItem) -> some View {
        switch item {
        case .app(let app):
            Button(store.library.favorites.contains(app.id) ? "Remove from Favorites" : "Add to Favorites") {
                if !store.library.favorites.contains(app.id) { store.options.showFavorites = true }
                store.library.toggleFavorite(app.id)
            }
            Menu("Move to folder") {
                ForEach(store.library.folders) { folder in Button(folder.name) { store.library.moveIntoFolder(app.id, folderID: folder.id) } }
                Button("New folder…") { createFolder(with: app.id) }
            }
            if !store.library.order.contains(app.id) { Button("Move to All apps") { store.library.moveToRoot(app.id); if folderID != nil { leaveFolder() } } }
            Divider()
            Button(selectedApps.contains(app.id) ? "Deselect" : "Select for organization") { toggleSelection(app.id) }
            Button("Hide from LaunchGrid") { store.library.hide(app.id, hidden: true); selectedApps.remove(app.id) }
            Divider()
            Button("Show in Finder") { close(); NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
            Button("App Info") { close(); showInfo(app) }
            Button("Uninstall…") { close(); NotificationCenter.default.post(name: Notification.Name("mend.uninstaller.reviewApplication"), object: app.url) }
        case .folder(let folder, _):
            Button("Rename folder…") { openFolder(folder.id); startRename(folder) }
            Button("Remove folder (keep apps)") { store.library.removeFolder(folder.id); if folderID == folder.id { leaveFolder() } }
        }
    }
    private func pageDots(all: [LaunchpadItem], count: Int, safe: Int, layout: ClassicLaunchpadLayout, insideFolder: Bool = false) -> some View {
        HStack(spacing: 9 * layout.scale) {
            ForEach(0..<count, id: \.self) { index in
                Button { page = index } label: { Circle().fill(.white.opacity(index == safe ? 1 : 0.4)).frame(width: 9 * layout.scale, height: 9 * layout.scale) }
                    .buttonStyle(.plain).accessibilityLabel("Page \(index+1) of \(count)")
                    .launchpadTarget(.page(index))
                    .overlay { if hoveredTarget == .page(index) { Circle().strokeBorder(.white, lineWidth: 2).frame(width: 19 * layout.scale, height: 19 * layout.scale).allowsHitTesting(false) } }
            }
        }.padding(.horizontal, 16 * layout.scale).frame(height: 28 * layout.scale)
            .background(.black.opacity(0.3), in: Capsule()).frame(height: 32 * layout.scale)
            .padding(.bottom, insideFolder ? 0 : 40 * layout.scale)
    }
    private func pageArrow(_ symbol: String, scale: CGFloat, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 21 * scale, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 46 * scale, height: 66 * scale).background(.black.opacity(0.34), in: Capsule()).overlay(Capsule().stroke(.white.opacity(0.28)))
        }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.28 : 1).accessibilityLabel(symbol == "chevron.left" ? "Previous page" : "Next page")
    }
    private var hoveredTarget: LaunchpadDragTarget? {
        guard let point = dragLocation, let source = draggedItem?.id else { return nil }
        return target(at: point, excluding: source)
    }
    private func target(at point: CGPoint, excluding source: String) -> LaunchpadDragTarget? {
        // Precise tile hit boxes are taken from the rendered view, not assumed
        // grid dimensions. Tiny page dots get a modest 10-point drop margin;
        // nearest center wins if those margins overlap.
        let outside = folderOnScreen != nil && (targetFrames[.folderBounds].map { !$0.contains(point) } ?? false)
        let candidates = targetFrames.filter { key, frame in
            if key == .tile(source) { return false }
            switch key {
            case .folderBounds: return false
            case .rootTile: return outside && frame.contains(point)
            case .root: return outside && frame.contains(point)
            case .tile: return !outside && frame.contains(point)
            case .page: return !outside && frame.insetBy(dx: -10, dy: -10).contains(point)
            }
        }
        return candidates.min { a, b in
            let da = pow(a.value.midX - point.x, 2) + pow(a.value.midY - point.y, 2)
            let db = pow(b.value.midX - point.x, 2) + pow(b.value.midY - point.y, 2)
            return da < db
        }?.key
    }
    private func zoneFor(source: LaunchpadItem, target: LaunchpadItem, point: CGPoint, frame: CGRect) -> LaunchpadDropZone {
        LaunchpadDropZone.resolve(x: point.x - frame.minX, width: frame.width,
                                  canGroup: !source.isFolder && folderID == nil)
    }
    @ViewBuilder private func dropIndicator(_ item: LaunchpadItem, layout: ClassicLaunchpadLayout) -> some View {
        if let source = draggedItem, let point = dragLocation,
           hoveredTarget == .tile(item.id), let frame = targetFrames[.tile(item.id)] {
            switch zoneFor(source: source, target: item, point: point, frame: frame) {
            case .center:
                RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.9), lineWidth: 3)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(alignment: .top) {
                        Label(item.isFolder ? "Move into folder" : "Create folder", systemImage: "folder.badge.plus")
                            .font(.system(size: 11 * layout.scale, weight: .semibold)).foregroundStyle(.white)
                            .padding(6).background(.black.opacity(0.82), in: Capsule())
                    }
            case .before, .after:
                HStack {
                    if point.x > frame.midX { Spacer() }
                    Capsule().fill(.white).frame(width: 4, height: layout.tileHeight * 0.75)
                    if point.x <= frame.midX { Spacer() }
                }
            }
        }
    }
    private func prepareManualOrder() {
        guard store.options.sorting != .manual else { return }
        let rootOrder = rootItems.map(\.id)
        let folderOrder = folderOnScreen == nil ? [] : shown.map(\.id)
        store.library.adoptVisibleOrder(rootOrder, inFolder: nil)
        if let folderID { store.library.adoptVisibleOrder(folderOrder, inFolder: folderID) }
        store.options.sorting = .manual
    }
    private func finishDrag(_ source: LaunchpadItem, location: CGPoint, layout: ClassicLaunchpadLayout, rootCapacity: Int) {
        defer { draggedItem = nil; dragLocation = nil; suppressClickUntil = Date().addingTimeInterval(0.15) }
        guard canDrag, draggedItem?.id == source.id else { return }
        // Crossing the real visible folder card boundary is sufficient; there
        // is no narrow drop button/menu requirement. If the underlying grid
        // tile is hit, place there; otherwise put the app beside its folder.
        if let folderID, !source.isFolder, let bounds = targetFrames[.folderBounds], !bounds.contains(location) {
            if case .rootTile(let targetID)? = target(at: location, excluding: source.id), targetID != folderID,
               let frame = targetFrames[.rootTile(targetID)] {
                if location.x > frame.midX { store.library.moveAfter(source.id, target: targetID, inFolder: nil) }
                else { store.library.move(source.id, before: targetID, inFolder: nil) }
            } else { store.library.moveToRoot(source.id) }
            leaveFolder(showApp: source.id, rootCapacity: rootCapacity)
            return
        }
        guard let destination = target(at: location, excluding: source.id) else { return }
        switch destination {
        case .root, .rootTile, .folderBounds: return
        case .page(let index):
            let items = shown
            let start = index * layout.itemsPerPage
            guard items.indices.contains(start), items[start].id != source.id else { return }
            store.library.move(source.id, before: items[start].id, inFolder: folderID); page = index
        case .tile(let targetID):
            guard let target = shown.first(where: { $0.id == targetID }), let frame = targetFrames[destination] else { return }
            switch zoneFor(source: source, target: target, point: location, frame: frame) {
            case .center:
                if !source.isFolder && target.isFolder { store.library.moveIntoFolder(source.id, folderID: target.id) }
                else if folderID == nil, let new = store.library.group(source.id, onto: target.id) { openFolder(new) }
            case .after: store.library.moveAfter(source.id, target: target.id, inFolder: folderID)
            case .before: store.library.move(source.id, before: target.id, inFolder: folderID)
            }
        }
    }
    private func openFolder(_ id: String) {
        if folderID == nil { parentPage = page }
        cancelRename(); folderID = id; page = 0; tab = .all; search = ""; searchFocused = false
    }
    private func leaveFolder(showApp id: String? = nil, rootCapacity: Int? = nil) {
        cancelRename(); folderID = nil; search = ""; tab = .all
        if let id, let rootCapacity, let i = rootItems.firstIndex(where: { $0.id == id }) {
            page = i / max(1, rootCapacity)
        } else { page = parentPage }
    }
    private func startRename(_ folder: LaunchpadFolder) {
        inlineRenameID = folder.id; inlineName = folder.name; searchFocused = false
        DispatchQueue.main.async { titleFocused = true }
    }
    private func cancelRename() { inlineRenameID = nil; inlineName = ""; titleFocused = false }
    private func commitRename() {
        if let id = inlineRenameID { store.library.renameFolder(id, name: inlineName) }
        cancelRename()
    }
    private func createFolder(with appID: String) {
        guard let id = store.library.createFolder("New Folder") else { return }
        if store.library.order.contains(appID) { store.library.move(id, before: appID, inFolder: nil) }
        store.library.moveIntoFolder(appID, folderID: id)
        openFolder(id)
        if let new = folder { startRename(new) }
    }
    private func escape() -> Bool {
        if inlineRenameID != nil { cancelRename(); return true }
        if draggedItem != nil { draggedItem = nil; dragLocation = nil; suppressClickUntil = Date().addingTimeInterval(0.15); return true }
        if !selectedApps.isEmpty { selectedApps.removeAll(); return true }
        if !search.isEmpty { search = ""; return true }
        if folderID != nil { leaveFolder(); return true }
        return false
    }
    private func toggleSelection(_ id: String) {
        if !selectedApps.insert(id).inserted { selectedApps.remove(id) }
    }
    private func moveSelection(into folderID: String) {
        for app in store.apps where selectedApps.contains(app.id) { store.library.moveIntoFolder(app.id, folderID: folderID) }
        selectedApps.removeAll()
    }
    private func showInfo(_ app: LaunchpadApp) {
        let bundle = Bundle(url: app.url)
        let alert = NSAlert()
        alert.messageText = app.name
        alert.icon = app.icon
        let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Unknown"
        alert.informativeText = "Version: \(version)\n\(bundle?.bundleIdentifier ?? "No bundle identifier")\n\(app.url.path)"
        alert.addButton(withTitle: "Done")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
    private func activate(_ item: LaunchpadItem) {
        guard draggedItem == nil, Date() >= suppressClickUntil else { return }
        switch item {
        case .folder(let folder, _): openFolder(folder.id)
        case .app(let app):
            if NSEvent.modifierFlags.contains(.command) || !selectedApps.isEmpty { toggleSelection(app.id); return }
            NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { _, error in
                Task { @MainActor in if error == nil { store.library.recordLaunch(app.id) } else { Diagnostics.log("LAUNCHPAD app launch failed") } }
            }
            close()
        }
    }
}

