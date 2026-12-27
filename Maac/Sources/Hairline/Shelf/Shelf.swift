import AppKit
import QuickLookUI
import SwiftUI

struct ShelfItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let exists: Bool
}

@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()
    @Published private(set) var items: [ShelfItem] = []
    @Published var selectedIDs = Set<UUID>()
    @Published private(set) var actionIssue: String?
    private let defaults: UserDefaults
    private var manifest: ShelfManifest
    private var visibleDemand = ShelfVisibilityDemand()
    private var existenceTask: Task<Void, Never>?
    private var existenceGeneration = 0
    private let preview = ShelfPreviewController()
    private let share = ShelfAirDropController()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        manifest = ShelfManifest.load(from: defaults)
        // Persisted paths are not checked until Shelf is displayed explicitly.
        items = manifest.references.map { ShelfItem(id: $0.id, url: $0.url, exists: false) }
        share.onResult = { [weak self] issue in self?.actionIssue = issue }
    }

    func setVisible(_ value: Bool, consumer: String) {
        switch visibleDemand.setVisible(value, consumer: consumer) {
        case .unchanged: break
        case .firstVisible: refreshExistenceAsync()
        case .lastHidden: cancelExistenceRefresh()
        }
    }

    /// Called only when a surface becomes visible. Bookmarks can touch
    /// sleeping disks, so resolve outside the AppKit event loop. Cancel the
    /// actual worker (not just the publication task) when the last surface closes.
    func refreshExistenceAsync() {
        guard existenceTask == nil, visibleDemand.isVisible else { return }
        existenceGeneration += 1
        let token = existenceGeneration
        let original = manifest
        let worker = Task.detached(priority: .utility) { () -> (ShelfManifest, [ShelfItem])? in
            var resolved = original
            var items: [ShelfItem] = []
            items.reserveCapacity(original.references.count)
            for original in original.references {
                guard !Task.isCancelled else { return nil }
                var reference = original; let exists = reference.resolve()
                resolved.update(reference)
                items.append(ShelfItem(id: reference.id, url: reference.url, exists: exists))
            }
            return Task.isCancelled ? nil : (resolved, items)
        }
        existenceTask = Task { [weak self] in
            let result = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            guard let self, self.existenceGeneration == token else { return }
            defer { self.existenceTask = nil }
            guard !Task.isCancelled, self.visibleDemand.isVisible, self.manifest == original, let result else { return }
            if self.manifest != result.0 { self.manifest = result.0; self.manifest.save(to: self.defaults) }
            if self.items != result.1 { self.items = result.1 }
        }
    }

    private func cancelExistenceRefresh() {
        existenceGeneration += 1
        existenceTask?.cancel(); existenceTask = nil
    }

    func add(_ urls: [URL]) {
        let before = manifest
        for url in urls where url.isFileURL {
            let original = url.standardizedFileURL
            guard !manifest.references.contains(where: { $0.url == original }) else { continue }
            _ = manifest.append(ShelfReference.original(original))
        }
        if manifest != before { manifest.save(to: defaults) }
        refreshExistence()
        HairlineLog.record("shelf.add requested=\(urls.count) total=\(items.count)")
    }

    func remove(_ ids: Set<UUID>) {
        let wasResolving = existenceTask != nil
        cancelExistenceRefresh()
        let before = manifest
        manifest.remove(ids)
        if manifest != before {
            manifest.save(to: defaults)
            items = items.filter { !ids.contains($0.id) }
        }
        selectedIDs.subtract(ids)
        if wasResolving && visibleDemand.isVisible { refreshExistenceAsync() }
        HairlineLog.record("shelf.remove references=\(ids.count)")
    }

    func refreshExistence() {
        cancelExistenceRefresh()
        let before = manifest
        let originals = manifest.references
        let refreshed = originals.map { original -> ShelfItem in
            var reference = original
            let exists = reference.resolve()
            manifest.update(reference)
            return ShelfItem(id: reference.id, url: reference.url, exists: exists)
        }
        if manifest != before { manifest.save(to: defaults) }
        if refreshed != items { items = refreshed }
    }

    var selectedAvailableCount: Int { items.filter { selectedIDs.contains($0.id) && $0.exists }.count }
    func previewSelected() {
        refreshExistence()
        let chosen = items.filter { selectedIDs.contains($0.id) }
        guard chosen.count == 1, let item = chosen.first, item.exists else {
            actionIssue = "Select one available file to preview."
            return
        }
        actionIssue = preview.show(item.url) ? nil : "Quick Look could not preview this file."
    }
    func airDropSelected() {
        refreshExistence()
        let chosen = items.filter { selectedIDs.contains($0.id) }
        guard !chosen.isEmpty, chosen.allSatisfy(\.exists) else {
            actionIssue = "Select available files to share."
            return
        }
        // Opens the macOS picker; only the person chooses a recipient and sends.
        actionIssue = share.show(chosen.map(\.url)) ? nil : "AirDrop is unavailable. Try again when AirDrop is enabled."
    }
    func dismissIssue() { actionIssue = nil }
}

@MainActor
private final class ShelfPreviewController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    func show(_ url: URL) -> Bool {
        window?.close()
        let frame = NSRect(x: 0, y: 0, width: 680, height: 510)
        guard let view = QLPreviewView(frame: frame, style: .normal) else { return false }
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Shelf Preview — Mend"
        window.isReleasedWhenClosed = false
        window.delegate = self
        view.shouldCloseWithWindow = true
        view.autostarts = false
        view.previewItem = url as NSURL
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        self.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }
    func windowWillClose(_ notification: Notification) {
        if let closing = notification.object as? NSWindow, closing === window { window = nil }
    }
}

@MainActor
private final class ShelfAirDropController: NSObject, NSSharingServiceDelegate {
    private var service: NSSharingService?
    var onResult: ((String?) -> Void)?
    func show(_ urls: [URL]) -> Bool {
        guard service == nil else { return false }
        guard let airDrop = NSSharingService(named: .sendViaAirDrop) else { return false }
        let files = urls.map { $0 as NSURL }
        guard airDrop.canPerform(withItems: files) else { return false }
        service = airDrop
        airDrop.delegate = self
        NSApp.activate(ignoringOtherApps: true)
        airDrop.perform(withItems: files)
        return true
    }
    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        service = nil
        onResult?(nil)
        HairlineLog.record("shelf.airdrop completed count=\(items.count)")
        // Retain original references after sharing; no original is removed.
    }
    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        service = nil
        onResult?("AirDrop did not finish. Your files remain in Shelf.")
        HairlineLog.record("shelf.airdrop not_completed count=\(items.count)")
    }
}

struct ShelfView: View {
    @ObservedObject var store: ShelfStore
    let dragStarted: () -> Void
    let dragEnded: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "tray").foregroundStyle(HairlineStyle.accent)
                Text("SHELF").font(.system(size: 11, weight: .semibold)).tracking(1.7)
                Spacer()
                Text("\(store.items.count) files")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(HairlineStyle.card, in: Capsule())
            }
            if store.items.isEmpty {
                ContentUnavailableView("Drop files here", systemImage: "tray.and.arrow.down",
                                         description: Text("Original files stay where they are."))
            } else {
                ShelfTable(items: store.items, selectedIDs: store.selectedIDs,
                           selectionChanged: { store.selectedIDs = $0 },
                           dragStarted: dragStarted, dragEnded: dragEnded,
                           accepted: { store.remove($0) })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(5)
                    .background(HairlineStyle.card, in: RoundedRectangle(cornerRadius: 16))
                Text("Drag copies, or Command-click to select more. Original files stay in place.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Preview") { store.previewSelected() }
                        .disabled(store.selectedIDs.count != 1 || store.selectedAvailableCount != 1)
                    Button("AirDrop") { store.airDropSelected() }
                        .disabled(store.selectedIDs.isEmpty || store.selectedAvailableCount != store.selectedIDs.count)
                    Spacer(minLength: 4)
                    Button("Remove") { store.remove(store.selectedIDs) }
                        .disabled(store.selectedIDs.isEmpty)
                }.buttonStyle(.bordered).controlSize(.small)
                if let issue = store.actionIssue {
                    HStack {
                        Text(issue).font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button { store.dismissIssue() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
    }
}

struct ShelfTable: NSViewRepresentable {
    let items: [ShelfItem]
    let selectedIDs: Set<UUID>
    let selectionChanged: (Set<UUID>) -> Void
    let dragStarted: () -> Void
    let dragEnded: () -> Void
    let accepted: (Set<UUID>) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = ShelfNativeTableView()
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = 34
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.verticalMotionCanBeginDrag = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.setDraggingSourceOperationMask([.copy], forLocal: false)
        table.setDraggingSourceOperationMask([.copy], forLocal: true)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("file"))
        column.width = 390
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.delegate = context.coordinator
        table.dataSource = context.coordinator

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        let coordinator = context.coordinator
        coordinator.selectionChanged = selectionChanged
        coordinator.dragStarted = dragStarted
        coordinator.dragEnded = dragEnded
        coordinator.accepted = accepted
        let snapshot = items.map { ItemSnapshot(id: $0.id, url: $0.url, exists: $0.exists) }
        if snapshot != coordinator.snapshot {
            coordinator.items = items
            coordinator.snapshot = snapshot
            coordinator.restoringSelection = true
            table.reloadData()
            let rows = IndexSet(items.indices.filter { selectedIDs.contains(items[$0].id) })
            table.selectRowIndexes(rows, byExtendingSelection: false)
            coordinator.restoringSelection = false
        }
    }

    struct ItemSnapshot: Equatable {
        let id: UUID
        let url: URL
        let exists: Bool
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var items: [ShelfItem] = []
        var snapshot: [ItemSnapshot] = []
        var selectionChanged: ((Set<UUID>) -> Void)?
        var dragStarted: (() -> Void)?
        var dragEnded: (() -> Void)?
        var accepted: ((Set<UUID>) -> Void)?
        var restoringSelection = false
        private var draggedIDs = Set<UUID>()

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let identifier = NSUserInterfaceItemIdentifier("shelf-file-cell")
            let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView)
                ?? makeCell(identifier: identifier)
            let item = items[row]
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: item.url.path)
            cell.textField?.stringValue = item.exists ? item.url.lastPathComponent : "\(item.url.lastPathComponent) — File missing"
            cell.textField?.textColor = item.exists ? .labelColor : .secondaryLabelColor
            cell.toolTip = item.url.path
            return cell
        }

        private func makeCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: 390, height: 34))
            cell.identifier = identifier
            let icon = NSImageView(frame: NSRect(x: 8, y: 6, width: 22, height: 22))
            icon.imageScaling = .scaleProportionallyDown
            let name = NSTextField(labelWithString: "")
            name.frame = NSRect(x: 38, y: 6, width: 344, height: 22)
            name.autoresizingMask = [.width]
            name.lineBreakMode = .byTruncatingMiddle
            cell.addSubview(icon)
            cell.addSubview(name)
            cell.imageView = icon
            cell.textField = name
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !restoringSelection, let table = notification.object as? NSTableView else { return }
            let ids = Set(table.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil })
            HairlineLog.record("shelf.selection selected=\(ids.count)")
            selectionChanged?(ids)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard items.indices.contains(row) else { return nil }
            let item = items[row]
            guard item.exists else {
                HairlineLog.record("shelf.drag.blocked row=\(row) reason=file_missing")
                return nil
            }
            HairlineLog.record("shelf.drag.writer row=\(row)")
            return item.url as NSURL
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                       willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            draggedIDs = Set(rowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil })
            HairlineLog.record("shelf.drag.sessionStarted count=\(rowIndexes.count)")
            dragStarted?()
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                       endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            let delivered = operation.contains(.copy)
            HairlineLog.record("shelf.drag.ended operation=\(operation.rawValue) count=\(draggedIDs.count) result=\(delivered ? "delivered" : "kept_in_shelf")")
            if delivered { accepted?(draggedIDs) }
            draggedIDs.removeAll()
            dragEnded?()
        }
    }
}

final class ShelfNativeTableView: NSTableView {
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }
}
