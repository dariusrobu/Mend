import AppKit
import ApplicationServices
import SwiftUI

/// A snapshot's frames are relative to the usable area of a particular display.
/// Coordinates use the AX convention (origin at the upper left).
struct WindowSnapWorkspaceDisplay: Equatable {
    let id: String
    let visible: CGRect
}

struct WindowSnapWorkspaceFrame: Codable, Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    init?(_ rect: CGRect, relativeTo visible: CGRect) {
        guard rect.width > 0, rect.height > 0, visible.width > 0, visible.height > 0,
              [rect.minX, rect.minY, rect.width, rect.height, visible.minX, visible.minY,
               visible.width, visible.height].allSatisfy({ $0.isFinite }) else { return nil }
        let w = min(1, Double(rect.width / visible.width))
        let h = min(1, Double(rect.height / visible.height))
        x = max(0, min(1 - w, Double((rect.minX - visible.minX) / visible.width)))
        y = max(0, min(1 - h, Double((rect.minY - visible.minY) / visible.height)))
        width = w
        height = h
    }

    var valid: Bool {
        [x, y, width, height].allSatisfy { $0.isFinite } &&
            x >= 0 && y >= 0 && width > 0 && height > 0 &&
            x + width <= 1.00001 && y + height <= 1.00001
    }

    func resolve(in visible: CGRect) -> CGRect? {
        guard valid, visible.width > 0, visible.height > 0 else { return nil }
        let w = min(visible.width, max(40, CGFloat(width) * visible.width))
        let h = min(visible.height, max(40, CGFloat(height) * visible.height))
        return CGRect(x: min(visible.maxX - w, visible.minX + CGFloat(x) * visible.width),
                      y: min(visible.maxY - h, visible.minY + CGFloat(y) * visible.height),
                      width: w, height: h)
    }
}

struct WindowSnapWorkspaceWindow: Codable, Equatable {
    let bundleID: String
    let appName: String
    let title: String
    let occurrence: Int
    let displayID: String
    let frame: WindowSnapWorkspaceFrame
    var document: String? = nil
    var windowIdentifier: String? = nil
}

struct WindowSnapSavedWorkspace: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let savedAt: Date
    let windows: [WindowSnapWorkspaceWindow]
    let connectedDisplayIDs: [String]?
    var topologyKey: String { WindowSnapWorkspacePolicy.topologyKey(connectedDisplayIDs ?? Array(Set(windows.map(\.displayID)))) }

    init(id: UUID = UUID(), name: String, savedAt: Date = Date(), windows: [WindowSnapWorkspaceWindow], connectedDisplayIDs: [String]? = nil) {
        self.id = id
        self.name = name
        self.savedAt = savedAt
        self.windows = windows
        self.connectedDisplayIDs = connectedDisplayIDs
    }
}

enum WindowSnapWorkspacePolicy {
    static func topologyKey(_ ids: [String]) -> String { Array(Set(ids)).sorted().joined(separator: "|") }
    static func matchIdentity(document: String?, identifier: String?, candidates: [(document: String?, identifier: String?)], used: Set<Int>) -> Int? {
        for (target, key) in [(document, 0), (identifier, 1)] {
            guard let target, !target.isEmpty else { continue }
            let matches = candidates.indices.filter { (key == 0 ? candidates[$0].document : candidates[$0].identifier) == target }
            if matches.count == 1, !used.contains(matches[0]) { return matches[0] }
        }
        return nil
    }
    static func bestDisplay(for rect: CGRect, in displays: [WindowSnapWorkspaceDisplay]) -> WindowSnapWorkspaceDisplay? {
        displays.map { display -> (WindowSnapWorkspaceDisplay, CGFloat) in
            let overlap = display.visible.intersection(rect)
            return (display, overlap.isNull ? 0 : overlap.width * overlap.height)
        }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
    }

    static func destination(for window: WindowSnapWorkspaceWindow,
                            in displays: [WindowSnapWorkspaceDisplay]) -> CGRect? {
        // Never silently move a workspace's windows to another monitor.
        guard let display = displays.first(where: { $0.id == window.displayID }) else { return nil }
        return window.frame.resolve(in: display.visible)
    }

    static func match(title: String, occurrence: Int, expectedCount: Int,
                      candidates: [String], used: Set<Int>) -> Int? {
        if title.isEmpty {
            // Untitled windows have no persistent identity. Only move one if it is unambiguous.
            return candidates.count == 1 && expectedCount == 1 && !used.contains(0) ? 0 : nil
        }
        let exact = candidates.indices.filter { candidates[$0] == title }
        if exact.count == 1, occurrence == 0, !used.contains(exact[0]) { return exact[0] }
        // Duplicate window titles may change order after an application restarts.
        // Don't guess between indistinguishable windows.
        if exact.isEmpty, candidates.count == 1 && expectedCount == 1 && !used.contains(0) { return 0 }
        return nil
    }

    static func close(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 6) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance &&
            abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}

enum WindowSnapWorkspacePersistence {
    static let key = "mend.windowSnap.workspaces.v1"
    static let limit = 20

    static func load(defaults: UserDefaults = .standard) -> [WindowSnapSavedWorkspace] {
        guard let data = defaults.data(forKey: key),
              let all = try? JSONDecoder().decode([WindowSnapSavedWorkspace].self, from: data) else { return [] }
        return Array(all.filter { workspace in
            !workspace.name.isEmpty && !workspace.windows.isEmpty &&
                workspace.windows.count <= 60 &&
                workspace.windows.allSatisfy { $0.frame.valid && !$0.bundleID.isEmpty && !$0.displayID.isEmpty }
        }.prefix(limit))
    }

    static func save(_ workspaces: [WindowSnapSavedWorkspace], defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(Array(workspaces.prefix(limit))) {
            defaults.set(data, forKey: key)
        }
    }
}

private struct WorkspaceApplication {
    let pid: pid_t
    let bundleID: String
    let name: String
}

private struct WorkspaceAXWindow {
    let element: AXUIElement
    let title: String
    let frame: CGRect
    let document: String?
    let windowIdentifier: String?
}

private struct WorkspaceUndoWindow {
    let element: AXUIElement
    let from: CGRect
    let placed: CGRect
    let originalDisplayID: String
}

private struct WorkspaceRestoreResult {
    var moved = 0
    var unchanged = 0
    var skipped = 0
    var constrained = 0
    var undo: [WorkspaceUndoWindow] = []

    var message: String {
        var parts = ["\(moved) moved", "\(unchanged) already in place", "\(skipped) skipped"]
        if constrained > 0 { parts.append("\(constrained) constrained by app") }
        return parts.joined(separator: " · ")
    }
}

/// AX calls run only in the worker queue, never in the mouse event tap or SwiftUI main thread.
private final class WorkspaceRestoreGate: @unchecked Sendable {
    private let lock = NSLock()
    private var allowed = true
    func cancel(){lock.lock();allowed=false;lock.unlock()}
    func canContinue()->Bool{lock.lock();defer{lock.unlock()};return allowed}
}
private enum WorkspaceAX {
    static let timeout: Float = 0.16
    static let operationSeconds: TimeInterval = 10
    static let windowLimit = 60

    static func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }
    static func frame(_ window: AXUIElement) -> CGRect? {
        guard let rawPosition = attr(window, kAXPositionAttribute),
              CFGetTypeID(rawPosition) == AXValueGetTypeID(),
              let rawSize = attr(window, kAXSizeAttribute),
              CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition as! AXValue, .cgPoint, &point),
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }
    static func eligible(_ element: AXUIElement) -> Bool {
        guard (attr(element, kAXRoleAttribute) as? String) == kAXWindowRole,
              (attr(element, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole,
              (attr(element, kAXMinimizedAttribute) as? Bool) != true,
              (attr(element, "AXFullScreen") as? Bool) != true else { return false }
        var position = DarwinBoolean(false), size = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, kAXPositionAttribute as CFString, &position) == .success &&
            AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &size) == .success &&
            position.boolValue && size.boolValue
    }
    static func windows(for app: WorkspaceApplication, deadline: Date) -> [WorkspaceAXWindow] {
        guard Date() < deadline else { return [] }
        let root = AXUIElementCreateApplication(app.pid)
        AXUIElementSetMessagingTimeout(root, timeout)
        guard let raw = attr(root, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        var result: [WorkspaceAXWindow] = []
        for element in raw.prefix(24) {
            guard Date() < deadline else { break }
            AXUIElementSetMessagingTimeout(element, timeout)
            guard eligible(element), let rect = frame(element) else { continue }
            let title = String(((attr(element, kAXTitleAttribute) as? String) ?? "").prefix(512))
            let document = (attr(element, kAXDocumentAttribute) as? String).map { String($0.prefix(1024)) }
            let identifier = (attr(element, kAXIdentifierAttribute) as? String).map { String($0.prefix(256)) }
            result.append(.init(element: element, title: title, frame: rect, document: document, windowIdentifier: identifier))
        }
        return result
    }
    static func setFrame(_ window: AXUIElement, _ rect: CGRect) {
        AXUIElementSetMessagingTimeout(window, timeout)
        var point = rect.origin
        var size = rect.size
        guard let posValue = AXValueCreate(.cgPoint, &point),
              let sizeValue = AXValueCreate(.cgSize, &size) else { return }
        // Match native snap's order for applications that constrain a resize to the current monitor.
        _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
    }

    static func capture(apps: [WorkspaceApplication], displays: [WindowSnapWorkspaceDisplay])
        -> (windows: [WindowSnapWorkspaceWindow], partial: Bool) {
        let deadline = Date().addingTimeInterval(operationSeconds)
        var saved: [WindowSnapWorkspaceWindow] = []
        var partial = false
        for app in apps.prefix(32) {
            guard Date() < deadline, saved.count < windowLimit else { partial = true; break }
            var occurrences: [String: Int] = [:]
            for window in windows(for: app, deadline: deadline) {
                guard Date() < deadline, saved.count < windowLimit else { partial = true; break }
                let occurrence = occurrences[window.title, default: 0]
                occurrences[window.title] = occurrence + 1
                guard let display = WindowSnapWorkspacePolicy.bestDisplay(for: window.frame, in: displays),
                      let normalized = WindowSnapWorkspaceFrame(window.frame, relativeTo: display.visible) else { continue }
                saved.append(.init(bundleID: app.bundleID, appName: app.name, title: window.title,
                                   occurrence: occurrence, displayID: display.id, frame: normalized, document: window.document, windowIdentifier: window.windowIdentifier))
            }
        }
        return (saved, partial || apps.count > 32 || Date() >= deadline)
    }

    static func restore(_ workspace: WindowSnapSavedWorkspace, apps: [WorkspaceApplication],
                        displays: [WindowSnapWorkspaceDisplay], gate: WorkspaceRestoreGate?) -> WorkspaceRestoreResult {
        let deadline = Date().addingTimeInterval(operationSeconds)
        var report = WorkspaceRestoreResult()
        let groups = Dictionary(grouping: workspace.windows, by: \.bundleID)
        for (bundleID, entries) in groups {
            guard gate?.canContinue() != false, Date() < deadline, let app = apps.first(where: { $0.bundleID == bundleID }) else {
                report.skipped += entries.count; continue
            }
            let available = windows(for: app, deadline: deadline)
            let titles = available.map(\.title)
            var used = Set<Int>()
            for entry in entries {
                guard gate?.canContinue() != false, Date() < deadline,
                      let target = WindowSnapWorkspacePolicy.destination(for: entry, in: displays),
                      let index = WindowSnapWorkspacePolicy.matchIdentity(document: entry.document, identifier: entry.windowIdentifier, candidates: available.map { ($0.document, $0.windowIdentifier) }, used: used) ?? WindowSnapWorkspacePolicy.match(title: entry.title, occurrence: entry.occurrence,
                                                                    expectedCount: entries.count,
                                                                    candidates: titles, used: used) else {
                    report.skipped += 1; continue
                }
                used.insert(index)
                let window = available[index]
                // Window may have become fullscreen/minimized while we were scanning.
                guard eligible(window.element), let before = frame(window.element),
                      let originalDisplay = WindowSnapWorkspacePolicy.bestDisplay(for: before, in: displays) else {
                    report.skipped += 1; continue
                }
                if WindowSnapWorkspacePolicy.close(before, target) { report.unchanged += 1; continue }
                guard gate?.canContinue() != false else { report.skipped += 1; continue }
                setFrame(window.element, target)
                guard let after = frame(window.element), !WindowSnapWorkspacePolicy.close(before, after) else {
                    report.skipped += 1; continue
                }
                report.moved += 1
                if !WindowSnapWorkspacePolicy.close(after, target) { report.constrained += 1 }
                report.undo.append(.init(element: window.element, from: before, placed: after,
                                         originalDisplayID: originalDisplay.id))
            }
        }
        return report
    }

    static func undo(_ entries: [WorkspaceUndoWindow], displays: [WindowSnapWorkspaceDisplay])
        -> (restored: Int, skipped: Int) {
        let deadline = Date().addingTimeInterval(operationSeconds)
        var restored = 0, skipped = 0
        for entry in entries.reversed() {
            guard Date() < deadline,
                  displays.contains(where: { $0.id == entry.originalDisplayID && $0.visible.intersects(entry.from) }),
                  eligible(entry.element), let current = frame(entry.element),
                  WindowSnapWorkspacePolicy.close(current, entry.placed) else { skipped += 1; continue }
            setFrame(entry.element, entry.from)
            if let after = frame(entry.element), WindowSnapWorkspacePolicy.close(after, entry.from) {
                restored += 1
            } else { skipped += 1 }
        }
        return (restored, skipped)
    }
}

@MainActor
final class WindowSnapWorkspaceStore: ObservableObject {
    @Published private(set) var workspaces: [WindowSnapSavedWorkspace]
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var canUndo = false
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published var draftName = ""
    @Published var openMissing = false
    @Published var pendingRemoval: WindowSnapSavedWorkspace?
    @Published private(set) var automaticWorkspaceIDs: [String: String] = [:]
    @Published private(set) var topology = ""
    private var displayObserver: NSObjectProtocol?
    private var reconnectWork: DispatchWorkItem?
    private var restoreGate: WorkspaceRestoreGate?
    private var automaticKey = "mend.windowSnap.autoRestore.v1"
    private let defaults: UserDefaults
    private let worker = DispatchQueue(label: "mend.workspace.ax", qos: .userInitiated)
    private var undoEntries: [WorkspaceUndoWindow] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.workspaces = WindowSnapWorkspacePersistence.load(defaults: defaults)
        self.automaticWorkspaceIDs = defaults.dictionary(forKey: automaticKey) as? [String:String] ?? [:]
    }

    func startDisplayObservation() {
        guard displayObserver == nil else { return }
        topology = WindowSnapWorkspacePolicy.topologyKey(displays().map(\.id))
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.displayChanged() }
        }
    }
    func stopDisplayObservation() {
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver); self.displayObserver=nil }
        reconnectWork?.cancel(); reconnectWork=nil; restoreGate?.cancel()
    }
    func autoRestores(_ workspace: WindowSnapSavedWorkspace) -> Bool { automaticWorkspaceIDs[workspace.topologyKey] == workspace.id.uuidString }
    func setAutoRestore(_ enabled:Bool,workspace:WindowSnapSavedWorkspace) {
        if enabled { automaticWorkspaceIDs[workspace.topologyKey]=workspace.id.uuidString }
        else if autoRestores(workspace) { automaticWorkspaceIDs.removeValue(forKey:workspace.topologyKey) }
        defaults.set(automaticWorkspaceIDs,forKey:automaticKey)
    }
    private func displayChanged() {
        guard displayObserver != nil else { return }
        let now=WindowSnapWorkspacePolicy.topologyKey(displays().map(\.id))
        guard now != topology,!now.isEmpty else{return}
        topology=now
        reconnectWork?.cancel(); reconnectWork=nil; restoreGate?.cancel()
        guard let id=automaticWorkspaceIDs[now],let workspace=workspaces.first(where:{$0.id.uuidString==id && $0.topologyKey==now}) else{return}
        let work=DispatchWorkItem { [weak self] in
            guard let self,self.displayObserver != nil,!self.busy,self.topology==now else{return}
            self.restore(workspace,launchMissing:false)
        }
        reconnectWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+1.25,execute:work)
    }

    private func persist() { WindowSnapWorkspacePersistence.save(workspaces, defaults: defaults) }

    func refreshPermission() { trusted = AXIsProcessTrusted() }
    func prepareNewCapture() {
        guard !busy else { return }
        draftName = ""
        status = ""
        refreshPermission()
    }

    private func begin() -> Bool {
        guard !busy else { return false }
        refreshPermission()
        guard trusted else { status = "Enable Accessibility for the running copy of Mend first."; return false }
        busy = true
        status = "Working…"
        return true
    }

    private func displays() -> [WindowSnapWorkspaceDisplay] {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
            let visible = screen.visibleFrame
            return .init(id: uuid ?? "display-\(id)",
                         visible: CGRect(x: visible.minX, y: primaryTop - visible.maxY,
                                         width: visible.width, height: visible.height))
        }
    }

    private func applications() -> [WorkspaceApplication] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let id = app.bundleIdentifier else { return nil }
            return .init(pid: app.processIdentifier, bundleID: id, name: app.localizedName ?? id)
        }.sorted { $0.bundleID < $1.bundleID }
    }

    func capture(name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !name.isEmpty else { status = "Enter a workspace name."; return }
        let captureTopology = WindowSnapWorkspacePolicy.topologyKey(displays().map(\.id))
        guard !workspaces.contains(where: { $0.topologyKey == captureTopology && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            status = "A workspace with that name already exists."; return
        }
        guard workspaces.count < WindowSnapWorkspacePersistence.limit else {
            status = "Remove a saved workspace before adding another."; return
        }
        guard begin() else { return }
        let apps = applications()
        let connected = displays()
        worker.async { [weak self] in
            let result = WorkspaceAX.capture(apps: apps, displays: connected)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard !result.windows.isEmpty else {
                    self.status = "No eligible, visible standard windows found."; return
                }
                self.workspaces.insert(.init(name: name, windows: result.windows, connectedDisplayIDs: connected.map(\.id)), at: 0)
                self.persist()
                self.status = "Saved \(result.windows.count) windows." + (result.partial ? " Time or window limit reached." : "")
            }
        }
    }

    func remove(_ workspace: WindowSnapSavedWorkspace) {
        guard !busy else { return }
        setAutoRestore(false,workspace:workspace)
        workspaces.removeAll { $0.id == workspace.id }
        persist()
    }

    func restore(_ workspace: WindowSnapSavedWorkspace, launchMissing: Bool) {
        guard begin() else { return }
        restoreGate?.cancel(); let gate=WorkspaceRestoreGate();restoreGate=gate
        // Launching applications is strictly opt-in for this explicit restore.
        var launched = false
        if launchMissing {
            let present = Set(applications().map(\.bundleID))
            let connectedIDs = Set(displays().map(\.id))
            let missing = Set(workspace.windows.filter { connectedIDs.contains($0.displayID) }.map(\.bundleID))
                .subtracting(present)
            for bundleID in missing.sorted().prefix(8) {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                config.addsToRecentItems = false
                NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
                launched = true
            }
        }
        if launched {
            status = "Opening missing applications…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.performRestore(workspace,gate:gate) }
        } else {
            performRestore(workspace,gate:gate)
        }
    }

    private func performRestore(_ workspace: WindowSnapSavedWorkspace,gate:WorkspaceRestoreGate) {
        guard gate.canContinue() else { busy=false;return }
        let apps = applications()
        let connected = displays()
        let skippedDisplays = Set(workspace.windows.map(\.displayID)).subtracting(connected.map(\.id)).count
        worker.async { [weak self] in
            let report = WorkspaceAX.restore(workspace, apps: apps, displays: connected, gate:gate)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                self.undoEntries = report.undo
                self.canUndo = !report.undo.isEmpty
                self.status = report.message + (skippedDisplays > 0 ? " · \(skippedDisplays) disconnected display(s)" : "")
            }
        }
    }

    func undo() {
        guard canUndo, begin() else { return }
        let entries = undoEntries
        let connected = displays()
        // Consume once; never close applications or undo subsequent user movements.
        undoEntries = []
        canUndo = false
        worker.async { [weak self] in
            let result = WorkspaceAX.undo(entries, displays: connected)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                self.status = "Undo: \(result.restored) restored · \(result.skipped) left unchanged"
            }
        }
    }
}

@MainActor
struct WindowSnapWorkspacesView: View {
    @ObservedObject var store: WindowSnapWorkspaceStore
    var shortcutLabel: String? = nil
    var configureShortcut: (() -> Void)? = nil
    @State private var advanced = false
    @State private var naming = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your saved setups").font(.system(size: 24, weight: .semibold, design: .rounded))
                        Text("Save the positions of your open windows and restore them whenever you need.").font(.subheadline)
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if store.busy { ProgressView().controlSize(.small) }
                    Button { store.prepareNewCapture(); naming = true } label: { Label("Save current setup", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).disabled(store.busy || !store.trusted)
                }
                if let configureShortcut {
                    HStack {
                        Label("Save setup shortcut", systemImage: "keyboard").font(.subheadline)
                        Spacer()
                        Button(shortcutLabel ?? "Set shortcut", action: configureShortcut).buttonStyle(.bordered)
                    }.padding(10).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                }
                if !store.trusted {
                    HStack {
                        Label("Allow Accessibility to save and restore setups.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Check again", action: store.refreshPermission)
                    }.padding(12).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                }
                if store.workspaces.isEmpty {
                    VStack(spacing: 17) {
                        HStack(spacing: 12) {
                            exampleScreen(left: "safari", right: "doc.text")
                            Image(systemName: "arrow.right").font(.title2).foregroundStyle(.secondary)
                            exampleScreen(left: "safari", right: "doc.text")
                                .overlay(alignment: .bottomTrailing) { Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(Color.accentColor).background(.background, in: Circle()).offset(x: 4, y: 4) }
                        }.padding(.bottom, 4)
                        Text("Keep your favorite arrangement").font(.title3.weight(.semibold))
                        Text("1. Arrange your apps on screen.  2. Save the setup.  3. Restore it later with one click.")
                            .foregroundStyle(.secondary).font(.subheadline).multilineTextAlignment(.center)
                    }.padding(30).frame(maxWidth: .infinity, minHeight: 230)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.primary.opacity(0.08)))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
                        ForEach(store.workspaces) { workspace in workspaceCard(workspace) }
                    }
                }
                HStack {
                    Label("Restore only on request, or opt in per display setup.", systemImage: "hand.raised").foregroundStyle(.secondary)
                    Spacer()
                    if store.canUndo { Button("Undo restore", systemImage: "arrow.uturn.backward", action: store.undo).disabled(store.busy || !store.trusted) }
                }.font(.caption)
                if !store.status.isEmpty {
                    Label(store.status, systemImage: store.busy ? "hourglass" : "info.circle").font(.subheadline).foregroundStyle(.secondary)
                }
                DisclosureGroup("More options", isExpanded: $advanced) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Open missing apps when restoring", isOn: $store.openMissing)
                            .toggleStyle(.switch).disabled(store.busy)
                        Text("Closed documents and browser tabs cannot be recreated. Fullscreen and minimized windows are skipped.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.top, 10)
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear(perform: store.refreshPermission)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.refreshPermission() }
        .sheet(isPresented: $naming) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Name this setup").font(.title2.bold())
                Text("For example, Study, Coding or Editing.").foregroundStyle(.secondary)
                TextField("Setup name", text: $store.draftName).textFieldStyle(.roundedBorder)
                    .onSubmit { saveNamedSetup() }
                HStack {
                    Spacer()
                    Button("Cancel") { naming = false }.keyboardShortcut(.cancelAction)
                    Button("Save", action: saveNamedSetup)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                        .disabled(store.draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(24).frame(width: 350)
        }
        .confirmationDialog("Remove saved setup?", isPresented: Binding(get: { store.pendingRemoval != nil },
            set: { if !$0 { store.pendingRemoval = nil } }), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let workspace = store.pendingRemoval { store.remove(workspace) }
                    store.pendingRemoval = nil
                }
                Button("Cancel", role: .cancel) { store.pendingRemoval = nil }
            } message: { Text("This removes only the saved arrangement, never its apps or windows.") }
    }

    private func saveNamedSetup() {
        guard !store.draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.capture(name: store.draftName)
        naming = false
    }

    private func exampleScreen(left: String, right: String) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                ForEach([left, right], id: \.self) { icon in
                    RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor.opacity(0.4)))
                        .overlay { Image(systemName: icon).foregroundStyle(Color.accentColor) }
                }
            }.padding(7).frame(width: 116, height: 74).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.15)))
            RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.35)).frame(width: 33, height: 4)
        }
    }

    private func workspaceCard(_ workspace: WindowSnapSavedWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let displays = Dictionary(grouping: workspace.windows, by: \.displayID)
            HStack(spacing: 7) {
                ForEach(Array(displays.keys.sorted().prefix(4)), id: \.self) { id in
                    GeometryReader { geo in
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.055))
                            ForEach(Array((displays[id] ?? []).enumerated()), id: \.offset) { _, window in
                                let f = window.frame
                                RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.16))
                                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor.opacity(0.55)))
                                    .overlay { if f.width > 0.30 && f.height > 0.22 { Text(window.appName).font(.system(size: 9)).lineLimit(1).padding(2) } }
                                    .frame(width: max(1, geo.size.width * f.width - 2), height: max(1, geo.size.height * f.height - 2))
                                    .position(x: geo.size.width * (f.x + f.width / 2), y: geo.size.height * (f.y + f.height / 2))
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 6))
                    }.frame(height: 88)
                }
            }
            Text(workspace.name).font(.headline).lineLimit(1)
            Text("\(workspace.windows.count) windows · \(workspace.connectedDisplayIDs?.count ?? displays.count) displays").font(.caption).foregroundStyle(.secondary)
            Toggle("Restore on display reconnect",isOn:Binding(get:{store.autoRestores(workspace)},set:{store.setAutoRestore($0,workspace:workspace)}))
                .font(.caption).help("When this exact set of displays reconnects, restore existing windows only. No apps are launched automatically.").disabled(store.busy)
            HStack {
                Button("Restore", systemImage: "arrow.clockwise") { store.restore(workspace, launchMissing: store.openMissing) }
                    .buttonStyle(.borderedProminent).disabled(store.busy || !store.trusted)
                Spacer()
                Button { store.pendingRemoval = workspace } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    .disabled(store.busy).help("Remove saved setup")
            }
        }.padding(13).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.09)))
    }
}

/// Invoked by an explicitly assigned global shortcut; never saves on opening.
@MainActor
struct WindowSnapQuickSaveView: View {
    @ObservedObject var store: WindowSnapWorkspaceStore
    let close: () -> Void
    @FocusState private var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "macwindow.on.rectangle").font(.title2).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Save current setup").font(.title2.bold())
                    Text("Give your window arrangement a name.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            TextField("e.g. Coding", text: $store.draftName).textFieldStyle(.roundedBorder)
                .focused($focused).onSubmit(performSave).disabled(store.busy)
            if !store.status.isEmpty { Text(store.status).foregroundStyle(.secondary).font(.caption) }
            HStack {
                if store.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(store.busy)
                Button("Save", action: performSave).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(store.busy || store.draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 350)
        .onAppear { focused = true }
        .onChange(of: store.busy) { _, busy in
            if !busy && store.status.hasPrefix("Saved ") { close() }
        }
    }
    private func performSave() {
        guard !store.draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.capture(name: store.draftName)
    }
}
