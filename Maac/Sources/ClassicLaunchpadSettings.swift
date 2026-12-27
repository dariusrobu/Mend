import AppKit
import Carbon
import CoreGraphics
import UniformTypeIdentifiers
import SwiftUI

struct LaunchpadApp: Identifiable {
    let id: String
    let url: URL
    let name: String
    @MainActor var icon: NSImage { MendApplicationIndex.shared.visibleIcon(forPath:url.path) }
}

/// Shared app metadata/icon index. A bounded cache and directory change sources
/// replace repeated application enumeration on every launcher/settings opening.
@MainActor
final class MendApplicationIndex {
    static let shared = MendApplicationIndex()
    private let worker = DispatchQueue(label: "mend.application.index", qos: .utility)
    private var owners = Set<String>()
    private var watchers: [String: DispatchSourceFileSystemObject] = [:]
    private var cached: ([LaunchpadApp], [String])?
    private var icons: [String: NSImage] = [:]
    private var iconOrder: [String] = []
    private var iconRequests:[String:[(NSImage?)->Void]]=[:]
    private var iconGeneration=0
    private var invalidationNotice:DispatchWorkItem?
    private var invalidationEpoch=0
    private var pending: [(([LaunchpadApp], [String]) -> Void)] = []
    private var scanning = false
    private var invalidated = false

    func start(owner: String) {
        let hadOwners = !owners.isEmpty
        owners.insert(owner)
        if !hadOwners { cached = nil }
    }
    func stop(owner: String) {
        guard owners.remove(owner) != nil,owners.isEmpty else{return}
        watchers.values.forEach { $0.cancel() }; watchers.removeAll()
        invalidationEpoch &+= 1;invalidationNotice?.cancel();invalidationNotice=nil
        cached = nil; invalidated = false
        // Explicit settings requests already in progress may still finish for
        // their caller. Do not retain scan data or install watchers once no
        // owners remain; importantly, never reconcile a fake empty app list.
        clearIcons()
    }
    func icon(forPath path: String, completion: @escaping (NSImage?) -> Void) {
        if let icon = icons[path] { completion(icon); return }
        // Coalesce all outstanding async requests for the same application.
        // Cancellation resolves each callback, rather than leaving consumers
        // permanently marked in-flight.
        if iconRequests[path] != nil{iconRequests[path]?.append(completion);return}
        iconRequests[path]=[completion]
        let current = iconGeneration
        worker.async { [weak self] in
            let icon = autoreleasepool{Self.rasterIcon(NSWorkspace.shared.icon(forFile:path))}
            DispatchQueue.main.async {
                guard let self, self.iconGeneration == current else { return }
                let callbacks=self.iconRequests.removeValue(forKey:path) ?? []
                let resolved=self.icons[path] ?? icon
                if self.icons[path] == nil{self.cacheIcon(resolved, path:path)}
                for callback in callbacks{callback(resolved)}
            }
        }
    }
    private func clearIcons(){
        iconGeneration &+= 1
        icons.removeAll(keepingCapacity:true);iconOrder.removeAll(keepingCapacity:true)
        let outstanding=iconRequests.values.flatMap{$0};iconRequests.removeAll()
        for callback in outstanding {callback(nil)}
    }
    /// Called only by visible tiles; AppKit icon lookup is cached across views.
    func visibleIcon(forPath path:String)->NSImage {
        if let icon=icons[path] { return icon }
        let icon=autoreleasepool{Self.rasterIcon(NSWorkspace.shared.icon(forFile:path))}
        cacheIcon(icon,path:path);return icon
    }
    /// Keep a single bounded 144px representation instead of retaining the
    /// multi-resolution icon resources provided by Launch Services.
    nonisolated private static func rasterIcon(_ source:NSImage)->NSImage {
        let extent=144
        guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:extent,pixelsHigh:extent,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let context=NSGraphicsContext(bitmapImageRep:rep) else{return source}
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=context
        context.imageInterpolation = .high
        let box=CGRect(x:0,y:0,width:extent,height:extent)
        context.cgContext.clear(box)
        let size=source.size
        let ratio=min(box.width/max(1,size.width),box.height/max(1,size.height))
        let draw=CGRect(x:(box.width-size.width*ratio)/2,y:(box.height-size.height*ratio)/2,
                        width:size.width*ratio,height:size.height*ratio)
        source.draw(in:draw,from:.zero,operation:.sourceOver,fraction:1)
        NSGraphicsContext.restoreGraphicsState()
        let result=NSImage(size:CGSize(width:72,height:72))
        rep.size=result.size
        result.addRepresentation(rep)
        return result
    }
    private func cacheIcon(_ icon: NSImage, path: String) {
        iconOrder.removeAll{$0==path}
        iconOrder.append(path)
        while iconOrder.count>72 { icons.removeValue(forKey:iconOrder.removeFirst()) }
        icons[path] = icon
    }
    func requestApps(_ callback: @escaping ([LaunchpadApp], [String]) -> Void) {
        if let cached, !invalidated, !owners.isEmpty { callback(cached.0, cached.1); return }
        pending.append(callback)
        guard !scanning else { return }
        scanning = true; invalidated = false
        worker.async { [weak self] in
            let manager = FileManager.default
            let home = manager.homeDirectoryForCurrentUser
            let roots = [URL(fileURLWithPath: "/Applications", isDirectory: true), home.appendingPathComponent("Applications", isDirectory: true), URL(fileURLWithPath: "/System/Applications", isDirectory: true)]
            let utilityRoot = URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true)
            var seen = Set<String>()
            var watchPaths = Set(roots.map(\.path) + [utilityRoot.path])

            let runningBundle = Bundle.main
            if let id = runningBundle.bundleIdentifier { seen.insert("app:" + id) }
            func read(_ root: URL) -> [LaunchpadApp] {
                let top = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
                let directories = top.filter { $0.pathExtension.isEmpty && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && !(root.path == "/System/Applications" && $0.lastPathComponent == "Utilities") }
                watchPaths.formUnion(directories.map(\.path))
                let urls = top + directories.flatMap { (try? manager.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] }
                return urls.filter { $0.pathExtension.lowercased() == "app" }.compactMap { url in
                    let bundle = Bundle(url: url)
                    let id = bundle?.bundleIdentifier.map { "app:" + $0 } ?? "path:" + url.resolvingSymlinksInPath().path
                    guard seen.insert(id).inserted else { return nil }
                    let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? url.deletingPathExtension().lastPathComponent
                    return LaunchpadApp(id: id, url: url, name: name)
                }
            }
            var apps = roots.flatMap(read)
            let runningURL = runningBundle.bundleURL
            if runningURL.pathExtension.lowercased() == "app", let id = runningBundle.bundleIdentifier {
                let name = (runningBundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? (runningBundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? runningURL.deletingPathExtension().lastPathComponent
                apps.append(LaunchpadApp(id: "app:" + id, url: runningURL, name: name))
            }
            let utilities = read(utilityRoot).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            apps += utilities
            apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let discovered = apps, ids = utilities.map(\.id), directories = watchPaths
            DispatchQueue.main.async {
                guard let self else{return}
                self.scanning = false
                if !self.owners.isEmpty { self.cached=(discovered,ids);self.watch(directories) } else {self.cached=nil}
                let callbacks = self.pending; self.pending = []
                for callback in callbacks { callback(discovered, ids) }
            }
        }
    }
    private func watch(_ paths: Set<String>) {
        for path in Array(watchers.keys) where !paths.contains(path) { watchers.removeValue(forKey: path)?.cancel() }
        for path in paths where watchers[path] == nil {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke], queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.invalidated = true
                // A package install/rename can emit a burst of vnode events.
                // Coalesce the notification and raster invalidation across that
                // burst while retaining the existing index's refresh semantics.
                self.invalidationNotice?.cancel();self.invalidationEpoch &+= 1
                let epoch=self.invalidationEpoch
                let work=DispatchWorkItem{[weak self] in
                    guard let self,self.invalidationEpoch == epoch else{return}
                    self.invalidationNotice=nil;self.clearIcons()
                    if !self.owners.isEmpty{NotificationCenter.default.post(name:Notification.Name("mend.application.index.invalidated"),object:nil)}
                }
                self.invalidationNotice=work
                DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:work)
                if self.watchers[path]?.data.contains(.delete) == true || self.watchers[path]?.data.contains(.rename) == true || self.watchers[path]?.data.contains(.revoke) == true {
                    self.watchers.removeValue(forKey: path)?.cancel()
                }
            }
            source.setCancelHandler { close(fd) }
            watchers[path] = source
            source.resume()
        }
    }
}

@MainActor
final class LaunchpadStore: ObservableObject {
    private static let optionsKey = "ClassicLaunchpad.Options.v1"
    private static let libraryKey = "ClassicLaunchpad.Library.v1"
    private let defaults: UserDefaults
    var onOptionsChange: (() -> Void)?
    @Published var shortcutStatus = ""
    @Published private(set) var apps: [LaunchpadApp] = []
    @Published var options: LaunchpadOptions {
        didSet {
            guard oldValue != options else { return }
            save(options, key: Self.optionsKey)
            onOptionsChange?()
        }
    }
    @Published var library: LaunchpadLibrary {
        didSet { if oldValue != library { save(library, key: Self.libraryKey) } }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        options = defaults.data(forKey: Self.optionsKey).flatMap { try? JSONDecoder().decode(LaunchpadOptions.self, from: $0) } ?? LaunchpadOptions()
        library = defaults.data(forKey: Self.libraryKey).flatMap { try? JSONDecoder().decode(LaunchpadLibrary.self, from: $0) } ?? LaunchpadLibrary()
    }
    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
    func updateApps(_ discovered: [LaunchpadApp], utilities: [String]) {
        apps = discovered
        library.reconcile(appIDs: discovered.map(\.id), utilityIDs: utilities)
    }
    func chooseWallpaper() {
        let dialog = NSOpenPanel()
        dialog.title = "Choose Launchpad wallpaper"
        dialog.allowedContentTypes = [.image]
        dialog.canChooseFiles = true
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        MendNativePicker.present(dialog) { [weak self] response in
            guard let self, response == .OK, let url = dialog.url else { return }
            var updated = self.options
            updated.customWallpaperPath = url.path
            updated.background = .custom
            self.options = updated
        }
    }

    /// Carbon uses virtual ANSI key codes (physical keys), not typed characters.
    static let shortcutKeys: [(String, UInt32)] = [
        ("A", UInt32(kVK_ANSI_A)), ("B", UInt32(kVK_ANSI_B)), ("C", UInt32(kVK_ANSI_C)), ("D", UInt32(kVK_ANSI_D)),
        ("E", UInt32(kVK_ANSI_E)), ("F", UInt32(kVK_ANSI_F)), ("G", UInt32(kVK_ANSI_G)), ("H", UInt32(kVK_ANSI_H)),
        ("I", UInt32(kVK_ANSI_I)), ("J", UInt32(kVK_ANSI_J)), ("K", UInt32(kVK_ANSI_K)), ("L", UInt32(kVK_ANSI_L)),
        ("M", UInt32(kVK_ANSI_M)), ("N", UInt32(kVK_ANSI_N)), ("O", UInt32(kVK_ANSI_O)), ("P", UInt32(kVK_ANSI_P)),
        ("Q", UInt32(kVK_ANSI_Q)), ("R", UInt32(kVK_ANSI_R)), ("S", UInt32(kVK_ANSI_S)), ("T", UInt32(kVK_ANSI_T)),
        ("U", UInt32(kVK_ANSI_U)), ("V", UInt32(kVK_ANSI_V)), ("W", UInt32(kVK_ANSI_W)), ("X", UInt32(kVK_ANSI_X)),
        ("Y", UInt32(kVK_ANSI_Y)), ("Z", UInt32(kVK_ANSI_Z)), ("Space", UInt32(kVK_Space))
    ]
}

// Everything below is a non-launching settings preview. The actual Launchpad
// still owns folder creation, reordering and opening applications.
struct ClassicLaunchpadSettingsView: View {
    @ObservedObject var store: LaunchpadStore
    let preview: () -> Void
    @State private var section: SettingsSection = .layout
    @State private var selectedDisplay: UInt32?
    @State private var appSearch = ""
    @State private var selectedApp: String?
    @State private var previewPage = 0

    private enum SettingsSection: String, CaseIterable, Identifiable {
        case layout = "Layout", apps = "Apps", access = "Open"
        var id: Self { self }
    }

    private struct GridItemPreview: Identifiable {
        let id: String
        let name: String
        let app: LaunchpadApp?
        let folderApps: [LaunchpadApp]
    }

    private func screenID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private var display: NSScreen? {
        NSScreen.screens.first { screenID($0) == selectedDisplay } ?? NSScreen.main ?? NSScreen.screens.first
    }
    private var filteredApps: [LaunchpadApp] {
        let term = appSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.apps.filter { term.isEmpty || $0.name.localizedStandardContains(term) }
    }
    private var rootItems: [GridItemPreview] {
        let hidden = Set(store.library.hidden)
        let apps = Dictionary(uniqueKeysWithValues: store.apps.filter { !hidden.contains($0.id) }.map { ($0.id, $0) })
        let folders = Dictionary(uniqueKeysWithValues: store.library.folders.map { ($0.id, $0) })
        let items: [GridItemPreview] = store.library.order.compactMap { id in
            if let app = apps[id] {
                return GridItemPreview(id: id, name: app.name, app: app, folderApps: [])
            }
            if let folder = folders[id] {
                return GridItemPreview(id: id, name: folder.name, app: nil, folderApps: folder.apps.compactMap { apps[$0] })
            }
            return nil
        }
        switch store.options.sorting {
        case .manual: return items
        case .ascending: return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .descending: return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { geo in
                let inspectorWidth = min(342, max(278, geo.size.width * 0.37))
                HStack(spacing: 0) {
                    previewPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    inspector
                        .frame(width: inspectorWidth)
                }
            }
            Divider()
            HStack {
                Label("Changes saved automatically", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Preview reflects the selected display").foregroundStyle(.secondary)
            }.font(.caption).padding(.horizontal, 22).padding(.vertical, 11)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 700, minHeight: 470)
        .onAppear { selectCurrentDisplayIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            selectCurrentDisplayIfNeeded()
        }
        .onChange(of: selectedDisplay) { _, _ in previewPage = 0 }
        .onChange(of: store.options) { _, _ in previewPage = 0 }
        .onChange(of: store.library) { _, _ in previewPage = 0 }
    }

    private func selectCurrentDisplayIfNeeded() {
        if let selectedDisplay, NSScreen.screens.contains(where: { screenID($0) == selectedDisplay }) { return }
        selectedDisplay = (NSScreen.main ?? NSScreen.screens.first).flatMap(screenID)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.grid.3x3.fill")
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text("Classic Launchpad").font(.title2.bold())
                Text("A familiar place for every app.").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button(action: preview) { Label("Open Launchpad", systemImage: "play.circle") }
                .buttonStyle(.bordered)
            Button {
                section = .access
            } label: {
                Image(systemName: "gearshape").font(.system(size: 15))
            }.buttonStyle(.bordered).help("Keyboard shortcut and hot corner")
        }.padding(.horizontal, 22).padding(.vertical, 17)
    }

    private var previewPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Display", systemImage: "display").font(.headline)
                Spacer()
                Picker("Display", selection: $selectedDisplay) {
                    ForEach(NSScreen.screens, id: \.self) { screen in
                        Text(screen.localizedName).tag(screenID(screen))
                    }
                    if NSScreen.screens.isEmpty { Text("Default").tag(UInt32?.none) }
                }.labelsHidden().frame(maxWidth: 220)
                .accessibilityLabel("Display preview")
            }
            gridPreview
                .padding(14)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))

        }.padding(20)
    }

    private var gridPreview: some View {
        let screen = display
        let desktop = screen?.frame.size ?? CGSize(width: 1440, height: 900)
        let visible = screen?.visibleFrame.size ?? desktop
        let compact = store.options.mode == .compact
        let size = compact ? CGSize(width: min(visible.width * 0.88, 1250), height: min(visible.height * 0.83, 850)) : desktop
        let builtIn = (screen.flatMap(screenID).map { CGDisplayIsBuiltin($0) != 0 } ?? false) && !compact
        let layout = ClassicLaunchpadLayout(size: size, builtIn: builtIn, options: store.options)
        let items = rootItems
        let pageCount = max(1, (items.count + layout.itemsPerPage - 1) / layout.itemsPerPage)
        let safePage = min(max(0, previewPage), pageCount - 1)
        let pageItems = Array(items.dropFirst(safePage * layout.itemsPerPage).prefix(layout.itemsPerPage))
        return VStack(spacing: 9) {
            HStack {
                Text("LIVE LAYOUT").font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(.secondary)
                Spacer()
                Text("\(layout.columns) × \(layout.rows) · \(Int(layout.iconSize)) pt icons").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                let factor = max(0.01, min((geo.size.width - 6) / max(1, desktop.width), (geo.size.height - 6) / max(1, desktop.height)))
                ZStack {
                    RoundedRectangle(cornerRadius: 11)
                        .fill(LinearGradient(colors: [Color(red: 0.19, green: 0.35, blue: 0.50), Color(red: 0.11, green: 0.16, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    launchpadSurface(layout: layout, items: pageItems, factor: factor, size: size, pageCount: pageCount, page: safePage)
                        .frame(width: max(1, size.width * factor), height: max(1, size.height * factor))
                        .clipShape(RoundedRectangle(cornerRadius: compact ? 9 : 11))
                        .overlay(RoundedRectangle(cornerRadius: compact ? 9 : 11).strokeBorder(.white.opacity(compact ? 0.35 : 0), lineWidth: 1))
                }
                .frame(width: max(1, desktop.width * factor), height: max(1, desktop.height * factor))
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.black.opacity(0.22), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Button { previewPage = max(0, safePage - 1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless).disabled(safePage == 0).help("Previous preview page")
                Spacer()
                Text("Page \(safePage + 1) of \(pageCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button { previewPage = min(pageCount - 1, safePage + 1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless).disabled(safePage == pageCount - 1).help("Next preview page")
            }
        }
    }

    private func launchpadSurface(layout: ClassicLaunchpadLayout, items: [GridItemPreview], factor: CGFloat,
                                  size: CGSize, pageCount: Int, page: Int) -> some View {
        let font = max(5, layout.fontSize * factor)
        let icon = max(3, layout.iconSize * factor)
        let rowSpacing = max(1, layout.rowSpacing * factor)
        return ZStack {
            previewBackground
            VStack(spacing: 0) {
                HStack {
                    Text("Launchpad").font(.system(size: max(6, 24 * layout.scale * factor), weight: .semibold))
                    Spacer()
                    Image(systemName: "gearshape").font(.system(size: font + 1))
                }
                .padding(.horizontal, 38 * layout.scale * factor)
                .padding(.top, 29 * layout.scale * factor)
                HStack(spacing: 3) {
                    Image(systemName: "magnifyingglass")
                    Text("Search")
                }.font(.system(size: font)).foregroundStyle(.white.opacity(0.85))
                .frame(width: min(size.width * factor * 0.32, 262 * layout.scale * factor),
                       height: max(10, 34 * layout.scale * factor))
                .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 5))
                .padding(.top, max(2, 14 * layout.scale * factor))
                if store.options.showFavorites || store.options.showRecents || store.options.showNew == true {
                    HStack(spacing: max(4, 12 * layout.scale * factor)) {
                        Text("All apps").fontWeight(.semibold)
                        if store.options.showFavorites { Text("Favorites") }
                        if store.options.showRecents { Text("Recents") }
                        if store.options.showNew == true { Text("New") }
                    }.font(.system(size: font)).padding(.top, 7 * layout.scale * factor)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(max(1, layout.gridCellWidth * factor)), spacing: layout.columnSpacing * factor), count: layout.columns),
                          alignment: .leading, spacing: rowSpacing) {
                    ForEach(items) { item in
                        Button {
                            if item.app != nil {
                                selectedApp = item.id
                                section = .apps
                                appSearch = item.name
                            }
                        } label: {
                            VStack(spacing: max(1, 5 * layout.scale * factor)) {
                                if let app = item.app {
                                    Image(nsImage: app.icon).resizable().scaledToFit().frame(width: icon, height: icon)
                                } else {
                                    folderIcon(item.folderApps, size: icon)
                                }
                                Text(item.name).font(.system(size: font)).lineLimit(1)
                            }.frame(maxWidth: .infinity)
                                .frame(height: max(2, layout.tileHeight * factor))
                                .background(selectedApp == item.id ? .white.opacity(0.21) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        }.buttonStyle(.plain)
                         .disabled(item.app == nil)
                         .help(item.name)
                    }
                }
                .frame(width: max(1, layout.gridWidth * factor))
                .frame(maxHeight: .infinity, alignment: layout.usesLegacyLayout ? .top : .center)
                .padding(.top, max(2, 12 * layout.scale * factor))
                HStack(spacing: 4) {
                    ForEach(0..<min(pageCount, 9), id: \.self) { i in
                        Circle().fill(.white.opacity(i == min(page, 8) ? 0.9 : 0.34)).frame(width: 4, height: 4)
                    }
                }.padding(.bottom, max(4, 24 * layout.scale * factor))
            }.foregroundStyle(.white)
        }.clipped()
    }

    private func folderIcon(_ apps: [LaunchpadApp], size: CGFloat) -> some View {
        let cell = max(1, size * 0.21)
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 1), count: 3), spacing: 1) {
            ForEach(apps.prefix(9)) { app in
                Image(nsImage: app.icon).resizable().scaledToFit().frame(width: cell, height: cell)
            }
        }.frame(width: size, height: size)
         .background(.white.opacity(0.23), in: RoundedRectangle(cornerRadius: max(2, size * 0.2)))
    }

    @ViewBuilder private var previewBackground: some View {
        switch store.options.background {
        case .dark: Color(red: 0.12, green: 0.13, blue: 0.15)
        case .material:
            // A neutral preview, not a screen capture of private windows.
            LinearGradient(colors: [Color(red: 0.45, green: 0.52, blue: 0.58), Color(red: 0.2, green: 0.25, blue: 0.32)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .wallpaper, .custom:
            ZStack {
                LinearGradient(colors: [Color(red: 0.17, green: 0.31, blue: 0.47), Color(red: 0.35, green: 0.42, blue: 0.51), Color(red: 0.22, green: 0.25, blue: 0.37)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if store.options.background == .custom {
                    Image(systemName: "photo").font(.system(size: 60)).foregroundStyle(.white.opacity(0.055))
                }
            }
        }
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Configuration", selection: $section) {
                ForEach(SettingsSection.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch section {
                    case .layout: layoutInspector
                    case .apps: appsInspector
                    case .access: accessInspector
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 4)
            }
        }.padding(18)
    }

    private var layoutInspector: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Display mode").font(.headline)
                HStack(spacing: 8) {
                    ForEach(LaunchpadMode.allCases) { mode in
                        selectTile(title: mode.rawValue, selected: store.options.mode == mode) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.45)).frame(width: 64, height: 38)
                                RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.22))
                                    .frame(width: mode == .fullscreen ? 59 : 43, height: mode == .fullscreen ? 34 : 24)
                                Image(systemName: "square.grid.3x3").font(.system(size: 13))
                            }
                        } action: { store.options.mode = mode }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Grid").font(.headline)
                Picker("Grid layout", selection: $store.options.automaticGrid) {
                    Text("Automatic").tag(true)
                    Text("Custom").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
                if !store.options.automaticGrid {
                    Stepper(value: $store.options.columns, in: 2...10) {
                        HStack { Text("Columns"); Spacer(); Text("\(store.options.columns)").monospacedDigit().foregroundStyle(.secondary) }
                    }
                    Stepper(value: $store.options.rows, in: 2...7) {
                        HStack { Text("Rows"); Spacer(); Text("\(store.options.rows)").monospacedDigit().foregroundStyle(.secondary) }
                    }
                }
                HStack {
                    Text("Icon size")
                    Spacer()
                    Text("\(Int(store.options.iconPercent))%").monospacedDigit().foregroundStyle(.secondary)
                }.font(.subheadline)
                Slider(value: $store.options.iconPercent, in: 65...135, step: 5).accessibilityLabel("Icon size")
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Background").font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(LaunchpadBackground.allCases) { style in
                        selectTile(title: backgroundTitle(style), selected: store.options.background == style) {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(backgroundSwatch(style))
                                .frame(height: 27).overlay(Image(systemName: backgroundGlyph(style)).foregroundStyle(.white))
                        } action: { store.options.background = style }
                    }
                }
                if store.options.background == .custom {
                    Text(store.options.customWallpaperPath.isEmpty ? "No image selected" : URL(fileURLWithPath: store.options.customWallpaperPath).lastPathComponent)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Button("Choose image…") { store.chooseWallpaper() }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Background colors are illustrative; the real Launchpad uses your chosen wallpaper or blur.").font(.caption2).foregroundStyle(.secondary)
            }
            Button("Reset appearance") {
                let initial = LaunchpadOptions()
                var options = store.options
                options.mode = initial.mode
                options.background = initial.background
                options.automaticGrid = initial.automaticGrid
                options.columns = initial.columns
                options.rows = initial.rows
                options.iconPercent = initial.iconPercent
                store.options = options
            }.buttonStyle(.borderless).foregroundStyle(.secondary)
        }
    }

    private func backgroundTitle(_ style: LaunchpadBackground) -> String {
        switch style {
        case .wallpaper: return "Wallpaper"
        case .material: return "macOS blur"
        case .dark: return "Dark"
        case .custom: return "Custom image"
        }
    }
    private func backgroundGlyph(_ style: LaunchpadBackground) -> String {
        switch style {
        case .wallpaper: return "mountain.2"
        case .material: return "circle.lefthalf.filled"
        case .dark: return "moon"
        case .custom: return "photo"
        }
    }
    private func backgroundSwatch(_ style: LaunchpadBackground) -> LinearGradient {
        let colors: [Color]
        switch style {
        case .wallpaper: colors = [.blue.opacity(0.68), .indigo.opacity(0.76)]
        case .material: colors = [.gray.opacity(0.55), .gray]
        case .dark: colors = [.black.opacity(0.84), .black]
        case .custom: colors = [.teal.opacity(0.60), .indigo.opacity(0.62)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    private func selectTile<Content: View>(title: String, selected: Bool, @ViewBuilder content: () -> Content, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                content()
                Text(title).font(.caption).foregroundStyle(.primary).lineLimit(1)
            }.frame(maxWidth: .infinity)
             .padding(8)
             .background(selected ? Color.accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
             .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.18), lineWidth: selected ? 1.5 : 1))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var appsInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("App library").font(.headline)
            Text("Organize and hide apps without uninstalling them.").font(.caption).foregroundStyle(.secondary)
            Picker("Sort", selection: $store.options.sorting) {
                ForEach(LaunchpadSort.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Favorites tab", isOn: $store.options.showFavorites)
            Toggle("Recents tab", isOn: $store.options.showRecents)
            Toggle("New apps tab", isOn: Binding(get: { store.options.showNew ?? false }, set: { store.options.showNew = $0 }))
            Divider()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find an app", text: $appSearch).textFieldStyle(.plain)
                if !appSearch.isEmpty {
                    Button { appSearch = ""; selectedApp = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Clear search")
                }
            }.padding(8).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
              .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary))
            if filteredApps.isEmpty {
                Text("No matching apps").font(.caption).foregroundStyle(.secondary).padding(.vertical, 10)
            }
            LazyVStack(spacing: 4) {
                ForEach(filteredApps) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: app.icon).resizable().scaledToFit().frame(width: 25, height: 25)
                        Text(app.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Toggle("Show \(app.name)", isOn: Binding(get: { !store.library.hidden.contains(app.id) },
                            set: { store.library.hide(app.id, hidden: !$0) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }.padding(7)
                     .background(selectedApp == app.id ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                }
            }
        }
    }

    private var accessInspector: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Open Launchpad").font(.headline)
            Toggle("Keyboard shortcut", isOn: $store.options.keyboardEnabled)
            HStack {
                Picker("Modifiers", selection: $store.options.shortcutModifiers) {
                    ForEach(LaunchpadModifiers.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
                Picker("Key", selection: $store.options.shortcutKey) {
                    ForEach(LaunchpadStore.shortcutKeys, id: \.0) { Text($0.0).tag($0.0) }
                }.labelsHidden().frame(maxWidth: 105)
            }.disabled(!store.options.keyboardEnabled)
            if !store.shortcutStatus.isEmpty {
                Text(store.shortcutStatus).font(.caption)
                    .foregroundStyle(store.shortcutStatus.hasPrefix("Conflict:") || store.shortcutStatus.hasPrefix("Unavailable:") ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Restore ⌘⇧L") {
                var options = store.options
                options.keyboardEnabled = true
                options.shortcutModifiers = .commandShift
                options.shortcutKey = "L"
                store.options = options
            }.buttonStyle(.borderless)
            Divider()
            Text("Hot corner").font(.headline)
            hotCornerPreview
            Button("Off") { store.options.corner = .off }.buttonStyle(.bordered)
                .tint(store.options.corner == .off ? .accentColor : nil)
            Text("Pause in a corner to open Launchpad on that display. Choose another corner if macOS already uses it.")
                .font(.caption).foregroundStyle(.secondary)

        }
    }

    private var hotCornerPreview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color.secondary.opacity(0.09))
            RoundedRectangle(cornerRadius: 9).strokeBorder(.secondary.opacity(0.25))
            Image(systemName: "display").font(.system(size: 35)).foregroundStyle(.secondary.opacity(0.65))
            VStack {
                HStack {
                    cornerButton(.topLeft)
                    Spacer()
                    cornerButton(.topRight)
                }
                Spacer()
                HStack {
                    cornerButton(.bottomLeft)
                    Spacer()
                    cornerButton(.bottomRight)
                }
            }.padding(7)
        }.frame(height: 120)
    }
    private func cornerButton(_ corner: LaunchpadCorner) -> some View {
        Button { store.options.corner = corner } label: {
            Circle().fill(store.options.corner == corner ? Color.accentColor : Color.secondary.opacity(0.25))
                .frame(width: 15, height: 15).padding(5)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
         .help(corner.rawValue)
         .accessibilityLabel(corner.rawValue)
         .accessibilityAddTraits(store.options.corner == corner ? .isSelected : [])
    }
}
