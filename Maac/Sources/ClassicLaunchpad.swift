import AppKit
import Carbon
import SwiftUI

private struct LaunchpadApp: Identifiable {
    let url: URL
    let name: String
    let icon: NSImage
    var id: String { url.path }
}

private enum LaunchpadItem: Identifiable {
    case app(LaunchpadApp)
    case folder(String, [LaunchpadApp])

    var id: String {
        switch self {
        case .app(let app): return app.id
        case .folder(let name, _): return "folder:\(name)"
        }
    }
    var name: String {
        switch self {
        case .app(let app): return app.name
        case .folder(let name, _): return name
        }
    }
}

private final class LaunchpadPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class ClassicLaunchpadController: NSObject {
    private var panel: LaunchpadPanel?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var movePage: ((Int) -> Void)?
    private var hotKey: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var previousPresentationOptions: NSApplication.PresentationOptions?

    func start() {
        let hotKeyID = EventHotKeyID(signature: 0x4D616163, id: 1) // Maac
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(cmdKey | shiftKey), hotKeyID,
                                         GetApplicationEventTarget(), 0, &hotKey)
        guard status == noErr else {
            Diagnostics.log("LAUNCHPAD hotkey registration failed status=\(status)")
            return
        }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let handler: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let controller = Unmanaged<ClassicLaunchpadController>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in controller.toggle() }
            return noErr
        }
        let handlerStatus = InstallEventHandler(GetApplicationEventTarget(), handler, 1, &eventType,
                                                Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandler)
        Diagnostics.log("LAUNCHPAD shortcut Command-Shift-L registered=\(handlerStatus == noErr)")
    }

    func stop() {
        close()
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler); self.hotKeyHandler = nil }
    }

    @objc func toggle() {
        if panel?.isVisible == true { close() } else { open() }
    }

    @objc func open() {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else { return }
        let apps = Self.findApps()
        let wallpaper = NSWorkspace.shared.desktopImageURL(for: screen).flatMap(NSImage.init(contentsOf:))
        let frame = screen.frame
        close()
        let previousOptions = NSApp.presentationOptions
        previousPresentationOptions = previousOptions
        var launchpadOptions = previousOptions
        launchpadOptions.remove(.autoHideDock)
        launchpadOptions.insert(.hideDock)
        NSApp.presentationOptions = launchpadOptions
        let panel = LaunchpadPanel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: ClassicLaunchpadView(
            items: apps, wallpaper: wallpaper, close: { [weak self] in self?.close() },
            registerPageMove: { [weak self] callback in self?.movePage = callback }
        ))
        self.panel = panel
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel?.isKeyWindow == true else { return event }
            switch event.keyCode {
            case 53: self.close(); return nil // Escape
            case 123: self.movePage?(-1); return nil // Left
            case 124: self.movePage?(1); return nil // Right
            default: return event
            }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Diagnostics.log("LAUNCHPAD opened apps=\(apps.count) screen=\(screen.localizedName)")
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver); self.resignObserver = nil }
        panel?.orderOut(nil)
        panel = nil
        movePage = nil
        if let previousPresentationOptions {
            NSApp.presentationOptions = previousPresentationOptions
            self.previousPresentationOptions = nil
        }
    }

    private static func findApps() -> [LaunchpadItem] {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        let roots = [URL(fileURLWithPath: "/Applications", isDirectory: true),
                     home.appendingPathComponent("Applications", isDirectory: true),
                     URL(fileURLWithPath: "/System/Applications", isDirectory: true)]
        let utilityRoot = URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true)
        var seen = Set<String>()
        let runningBundle = Bundle.main
        if let runningID = runningBundle.bundleIdentifier { seen.insert(runningID) }
        func read(_ root: URL) -> [LaunchpadApp] {
            let topLevel = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                             options: [.skipsHiddenFiles])) ?? []
            let urls = topLevel + topLevel.filter {
                $0.pathExtension.isEmpty && !(root.path == "/System/Applications" && $0.lastPathComponent == "Utilities")
            }.flatMap {
                (try? manager.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles])) ?? []
            }
            return urls.filter { $0.pathExtension.lowercased() == "app" }.compactMap { url in
                let bundle = Bundle(url: url)
                let id = bundle?.bundleIdentifier ?? url.resolvingSymlinksInPath().path
                guard seen.insert(id).inserted else { return nil }
                let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                return LaunchpadApp(url: url, name: name, icon: NSWorkspace.shared.icon(forFile: url.path))
            }
        }
        var items = roots.flatMap(read).map(LaunchpadItem.app)
        let runningURL = runningBundle.bundleURL
        if runningURL.pathExtension.lowercased() == "app", runningBundle.bundleIdentifier != nil {
            let name = (runningBundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (runningBundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? runningURL.deletingPathExtension().lastPathComponent
            items.append(.app(LaunchpadApp(url: runningURL, name: name,
                                           icon: NSWorkspace.shared.icon(forFile: runningURL.path))))
        }
        let utilities = read(utilityRoot).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if !utilities.isEmpty { items.append(.folder("Utilities", utilities)) }
        return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

private struct ClassicLaunchpadView: View {
    let items: [LaunchpadItem]
    let wallpaper: NSImage?
    let close: () -> Void
    let registerPageMove: (@escaping (Int) -> Void) -> Void

    @State private var search = ""
    @State private var page = 0
    @State private var folder: (String, [LaunchpadApp])?
    @FocusState private var searchFocused: Bool

    private var shown: [LaunchpadItem] {
        let source = folder.map { $0.1.map(LaunchpadItem.app) } ?? items
        guard !search.isEmpty else { return source }
        // Search all installed apps, including those inside Utilities.
        let all = items.flatMap { item -> [LaunchpadItem] in
            if case .folder(_, let apps) = item { return apps.map(LaunchpadItem.app) }
            return [item]
        }
        return all.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        GeometryReader { geometry in
            let columns = max(3, min(6, Int(geometry.size.width / 180)))
            let rows = max(2, min(4, Int((geometry.size.height - 190) / 150)))
            let perPage = columns * rows
            let pageCount = max(1, Int(ceil(Double(shown.count) / Double(perPage))))
            let safePage = min(page, pageCount - 1)
            let visible = Array(shown.dropFirst(safePage * perPage).prefix(perPage))

            ZStack {
                if let wallpaper {
                    Image(nsImage: wallpaper)
                        .resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped().blur(radius: 42)
                        .overlay(Color.black.opacity(0.24))
                } else {
                    LinearGradient(colors: [.cyan.opacity(0.75), .indigo, .orange.opacity(0.7)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .blur(radius: 30)
                }

                VStack(spacing: 0) {
                    HStack {
                        if folder != nil {
                            Button { folder = nil; page = 0 } label: {
                                Label("All apps", systemImage: "chevron.left")
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Button(action: close) { Image(systemName: "xmark") }
                            .buttonStyle(.plain)
                            .help("Close Launchpad")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 34).padding(.top, 20)

                    TextField("Search", text: $search)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .focused($searchFocused)
                        .frame(width: 220, height: 28)
                            .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(.white.opacity(0.2)))
                        .padding(.top, 8)
                        .onChange(of: search) { _, _ in page = 0 }

                    if let folder { Text(folder.0).font(.system(size: 23, weight: .medium)).foregroundStyle(.white).padding(.top, 18) }
                    Spacer(minLength: 12)
                    if shown.isEmpty {
                        Text("No apps found").font(.system(size: 16)).foregroundStyle(.white.opacity(0.8))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 24) {
                            ForEach(visible) { item in
                                Button { activate(item) } label: { tile(item) }
                                    .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: min(geometry.size.width - 160, CGFloat(columns) * 180))
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                    HStack(spacing: 9) {
                        ForEach(0..<pageCount, id: \.self) { index in
                            Button { page = index } label: {
                                Circle().fill(.white.opacity(index == safePage ? 1 : 0.4))
                                    .frame(width: 9, height: 9)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 28)
                    .background(Color(nsColor: .windowBackgroundColor).opacity(0.86), in: Capsule())
                    .frame(height: 32)
                    .padding(.bottom, 48)
                }
                .padding(.top, 42)

                HStack {
                    pageArrow("chevron.left", disabled: safePage == 0) {
                        page = max(0, safePage - 1)
                    }
                    Spacer()
                    pageArrow("chevron.right", disabled: safePage >= pageCount - 1) {
                        page = min(pageCount - 1, safePage + 1)
                    }
                }
                .padding(.horizontal, 28)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onAppear {
                DispatchQueue.main.async { searchFocused = true }
                registerPageMove { delta in
                    page = min(max(0, page + delta), pageCount - 1)
                }
            }
            .onChange(of: pageCount) { _, newCount in
                page = min(page, newCount - 1)
                registerPageMove { delta in
                    page = min(max(0, page + delta), newCount - 1)
                }
            }
        }
    }

    private func pageArrow(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 66)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.72), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.28)))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.28 : 1)
        .accessibilityLabel(symbol == "chevron.left" ? "Previous page" : "Next page")
    }

    private func tile(_ item: LaunchpadItem) -> some View {
        VStack(spacing: 7) {
            Group {
                switch item {
                case .app(let app):
                    Image(nsImage: app.icon).resizable().interpolation(.high).frame(width: 96, height: 96)
                case .folder(_, let apps):
                    ZStack {
                        RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.35))
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 2), count: 3), spacing: 2) {
                            ForEach(apps.prefix(9)) { app in
                                Image(nsImage: app.icon).resizable().frame(width: 28, height: 28)
                            }
                        }
                    }.frame(width: 96, height: 96)
                }
            }
            .shadow(color: .black.opacity(0.3), radius: 5, y: 3)
            Text(item.name)
                .font(.system(size: 13))
                .foregroundStyle(.white)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.7), radius: 3)
        }
        .frame(width: 154, height: 128)
        .contentShape(Rectangle())
    }

    private func activate(_ item: LaunchpadItem) {
        switch item {
        case .folder(let name, let apps): folder = (name, apps); page = 0
        case .app(let app):
            NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { _, error in
                if let error { Diagnostics.log("LAUNCHPAD launch failed app=\(app.name) error=\(error)") }
            }
            close()
        }
    }
}
