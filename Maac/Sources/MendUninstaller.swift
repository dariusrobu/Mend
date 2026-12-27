import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class MendUninstallerModel: ObservableObject {
    @Published private(set) var plan: MendUninstallPlan?
    @Published var selected = Set<String>()
    @Published private(set) var busy = false
    @Published private(set) var executing = false
    @Published private(set) var message = ""
    @Published private(set) var lastResult: MendUninstallResult?
    @Published var confirmation = false
    private var scanWorker: Task<MendUninstallPlan, Error>?
    private var generation = UUID()
    private let scanner = MendUninstallScanner()

    var selectedRows: [MendUninstallCandidate] { plan?.candidates.filter { selected.contains($0.id) } ?? [] }
    var selectedBytes: Int64 { selectedRows.reduce(0) { min(Int64.max - $1.estimatedBytes, $0) + $1.estimatedBytes } }
    var selectionComplete: Bool { selectedRows.allSatisfy(\.sizeComplete) }
    var canTrash: Bool {
        guard let plan else { return false }
        return !busy && !executing && plan.blockedReason == nil && selected.contains(plan.app.path)
    }
    private func sharedBundle(_ url: URL) -> Bool {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return false }
        let current = url.standardizedFileURL.resolvingSymlinksInPath()
        return NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).contains {
            $0.standardizedFileURL.resolvingSymlinksInPath().path != current.path &&
                FileManager.default.fileExists(atPath: $0.path)
        }
    }

    func choose() {
        guard !executing else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose an application to uninstall"
        panel.prompt = "Review"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.resolvesAliases = false
        MendNativePicker.present(panel) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.review(url)
        }
    }
    func review(_ url: URL) {
        guard !executing else { return }
        cancelScan()
        plan = nil; lastResult = nil; selected.removeAll(); confirmation = false
        message = ""; busy = true
        let stamp = generation
        let duplicate = sharedBundle(url)
        let scanner = scanner
        let worker = Task.detached(priority: .utility) { try scanner.scan(url, sharedBundleID: duplicate) }
        scanWorker = worker
        Task { [weak self] in
            do {
                let report = try await worker.value
                guard let self, self.generation == stamp else { return }
                self.plan = report
                self.selected = report.defaultSelection
                self.busy = false; self.scanWorker = nil
            } catch {
                guard let self, self.generation == stamp else { return }
                self.busy = false; self.scanWorker = nil
                self.message = error.localizedDescription
            }
        }
    }
    func toggle(_ row: MendUninstallCandidate, included: Bool) {
        guard row.category != .application, !executing, let plan else { return }
        selected = plan.selecting(row.id, included: included, from: selected)
    }
    func cancelScan() {
        generation = UUID()
        scanWorker?.cancel(); scanWorker = nil
        busy = false; confirmation = false
    }
    func confirmTrash() {
        guard canTrash, let report = plan else { return }
        // Never stop an app or helper on the user's behalf. Ask them to quit it.
        guard NSRunningApplication.runningApplications(withBundleIdentifier: report.bundleID).isEmpty,
              !NSWorkspace.shared.runningApplications.contains(where: {
                  ($0.bundleURL?.path.hasPrefix(report.app.path + "/") ?? false)
              }) else {
            message = "Quit the selected app and its helpers, then review and try again."
            return
        }
        let paths = selected
        let duplicate = sharedBundle(report.app)
        let scanner = scanner
        message = ""; executing = true
        Task { [self] in
            do {
                let result = try await Task.detached(priority: .utility) {
                    try scanner.execute(report, selected: paths, sharedBundleID: duplicate, verifyOriginalGone: true) { url in
                        var destination: NSURL?
                        try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
                    }
                }.value
                lastResult = result
                message = ""
                plan = nil; selected.removeAll()
            } catch {
                message = error.localizedDescription
            }
            executing = false
        }
    }
}

/// No runtime work until the user actually opens the Uninstaller. The module
/// can be disabled independently; closing cancels scans and discards results.
@MainActor
final class MendUninstallerController: NSObject, NSWindowDelegate {
    static let preferenceKey = "mend.uninstaller.enabled"
    static let shared = MendUninstallerController()
    private var window: NSWindow?
    private var model: MendUninstallerModel?

    func open(appURL: URL? = nil) {
        guard UserDefaults.standard.bool(forKey: Self.preferenceKey) else {
            let alert = NSAlert()
            alert.messageText = "Uninstaller is off"
            alert.informativeText = "Enable Uninstaller in Mend settings before reviewing applications."
            alert.runModal()
            return
        }
        if window == nil {
            let model = MendUninstallerModel()
            let size = NSSize(width: 720, height: 560)
            let panel = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                 backing: .buffered, defer: false)
            panel.title = "Uninstaller — Mend"
            panel.minSize = NSSize(width: 500, height: 420)
            panel.contentView = NSHostingView(rootView: MendUninstallerReview(model: model))
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.center()
            window = panel
            self.model = model
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        if let appURL { model?.review(appURL) }
    }
    func disable() {
        model?.cancelScan()
        window?.close()
        window = nil; model = nil
    }
    func windowDidMiniaturize(_ notification: Notification) {
        // A review is an explicitly opened UI task. Do not keep walking the
        // filesystem after its window is minimized; confirmed Trash is never
        // interrupted midway by this UI lifecycle callback.
        if model?.busy == true { model?.cancelScan() }
    }
    func windowWillClose(_ notification: Notification) {
        model?.cancelScan()
        if let closing = notification.object as? NSWindow {
            closing.contentView = nil
            closing.delegate = nil
        }
        window = nil; model = nil
    }
}

private struct MendUninstallerReview: View {
    @ObservedObject var model: MendUninstallerModel
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "trash").font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Uninstaller").font(.title2.weight(.semibold))
                    Text("Review the app and its related files before moving them to Trash.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Choose app…") { model.choose() }.buttonStyle(.borderedProminent).disabled(model.executing)
            }.padding(20)
            Divider()
            if model.busy {
                Spacer()
                HStack { Spacer(); ProgressView().controlSize(.small); Text("Reviewing the selected application…"); Spacer() }
                Button("Cancel scan") { model.cancelScan() }.frame(maxWidth: .infinity).padding(.top, 12)
                Spacer()
            } else if let plan = model.plan {
                VStack(alignment: .leading, spacing: 9) {
                    Text(plan.appName).font(.headline)
                    Text(plan.bundleID).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if let blocked = plan.blockedReason { Label(blocked, systemImage: "exclamationmark.shield").font(.callout).foregroundStyle(.orange) }
                    let cacheCount = plan.candidates.filter { $0.category == .cache }.count
                    Label("\(cacheCount) cache locations found", systemImage: "internaldrive")
                        .font(.callout.weight(.medium))
                    Text("App data and preferences are unchecked by default. Selecting an entire data folder includes its nested caches. Shared containers, personal folders and system jobs are kept.").font(.caption).foregroundStyle(.secondary)
                    if !plan.warnings.isEmpty {
                        DisclosureGroup("Items kept or warnings (\(plan.warnings.count))") {
                            ForEach(plan.warnings, id: \.self) { Text($0).font(.caption).textSelection(.enabled) }
                        }.font(.caption)
                    }
                }.padding(16)
                List(plan.candidates) { row in
                    HStack(alignment: .top, spacing: 12) {
                        Toggle(isOn: Binding(get: { model.selected.contains(row.id) },
                                             set: { model.toggle(row, included: $0) })) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.category.rawValue).font(.callout.weight(.medium))
                                Text(row.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                Text(row.evidence).font(.caption2).foregroundStyle(.secondary)
                                if row.category.mayContainUserData { Text("May contain app-specific personal data").font(.caption2).foregroundStyle(.orange) }
                            }
                        }.toggleStyle(.checkbox).disabled(row.category == .application || plan.blockedReason != nil || model.executing)
                        Spacer()
                        Text((row.sizeComplete ? "" : "≥ ") + ByteCountFormatter.string(fromByteCount: row.estimatedBytes, countStyle: .file))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([row.url]) } label: { Image(systemName: "folder") }
                            .buttonStyle(.borderless).help("Show in Finder")
                    }.padding(.vertical, 4)
                }
            } else if let result = model.lastResult {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Trash review complete").font(.title3.weight(.semibold))
                    Text("\(result.moved.count) items were handed to Trash. \(result.moved.count - result.remainingAfterMove.count) original paths verified absent.").font(.callout)
                    Text("The files remain recoverable in Trash, so disk space is not necessarily freed until Trash is emptied. An app or helper may recreate caches after removal.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(16)
                List {
                    Section("Original paths") {
                        ForEach(result.moved, id: \.path) { url in
                            VStack(alignment: .leading, spacing: 4) {
                                Label(result.remainingAfterMove.contains(url) ? "Original path still present or unverified" : "Verified absent", systemImage: result.remainingAfterMove.contains(url) ? "exclamationmark.triangle" : "checkmark.circle.fill")
                                    .foregroundStyle(result.remainingAfterMove.contains(url) ? Color.orange : Color.green)
                                Text(url.path).font(.caption).textSelection(.enabled)
                            }.padding(.vertical, 4)
                        }
                    }
                    if !result.failures.isEmpty {
                        Section("Not moved") {
                            ForEach(result.failures, id: \.self) { failure in Text(failure).font(.caption).textSelection(.enabled).foregroundStyle(.orange) }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Select an app", systemImage: "app.dashed", description: Text("No background scanning. Mend checks only the application you choose."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !model.message.isEmpty {
                Text(model.message).font(.callout).textSelection(.enabled).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(model.selectedRows.count) selected · " + (model.selectionComplete ? "" : "≥ ") + ByteCountFormatter.string(fromByteCount: model.selectedBytes, countStyle: .file)).font(.headline)
                    Text("Estimated logical size, not guaranteed reclaimed disk space.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.executing { ProgressView().controlSize(.small) }
                Button("Move selected to Trash…", role: .destructive) { model.confirmation = true }
                    .buttonStyle(.bordered).disabled(!model.canTrash)
            }.padding(18)
        }
        .frame(minWidth: 500, minHeight: 420)
        .alert("Move reviewed items to Trash?", isPresented: $model.confirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) { model.confirmTrash() }
        } message: {
            Text("Move only the \(model.selectedRows.count) checked items to Trash. Quit the selected app first. Mend will not permanently delete files or empty Trash.")
        }
    }
}

