import AppKit
import SwiftUI

struct ShelfItem: Identifiable {
    let id = UUID()
    let url: URL
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
}

@MainActor
final class ShelfStore: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    @Published var selectedIDs = Set<UUID>()

    func add(_ urls: [URL]) {
        HairlineLog.record("shelf.add requested=\(urls.count) names=\(urls.map(\.lastPathComponent))")
        for url in urls where url.isFileURL {
            let original = url.standardizedFileURL
            guard !items.contains(where: { $0.url == original }) else {
                HairlineLog.record("shelf.add skipped_duplicate=\(original.path)")
                continue
            }
            items.append(ShelfItem(url: original))
        }
        HairlineLog.record("shelf.add finished total=\(items.count)")
    }

    func remove(_ ids: Set<UUID>) {
        HairlineLog.record("shelf.remove count=\(ids.count) names=\(items.filter { ids.contains($0.id) }.map { $0.url.lastPathComponent })")
        items.removeAll { ids.contains($0.id) }
        selectedIDs.subtract(ids)
    }

    func refreshExistence() { objectWillChange.send() }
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
                HStack {
                    Text("Drag a file, or Command-click to select more.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Remove") { store.remove(store.selectedIDs) }
                        .disabled(store.selectedIDs.isEmpty)
                        .buttonStyle(.bordered)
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
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: true)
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
        let snapshot = items.map { ItemSnapshot(id: $0.id, exists: $0.exists) }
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
            HairlineLog.record("shelf.selection selected=\(ids.count) names=\(items.filter { ids.contains($0.id) }.map { $0.url.lastPathComponent })")
            selectionChanged?(ids)
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard items.indices.contains(row) else { return nil }
            let item = items[row]
            guard item.exists else {
                HairlineLog.record("shelf.drag.blocked row=\(row) reason=file_missing path=\(item.url.path)")
                return nil
            }
            HairlineLog.record("shelf.drag.writer row=\(row) path=\(item.url.path)")
            return item.url as NSURL
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                       willBeginAt screenPoint: NSPoint, forRowIndexes rowIndexes: IndexSet) {
            draggedIDs = Set(rowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil })
            HairlineLog.record("shelf.drag.sessionStarted rows=\(Array(rowIndexes)) names=\(items.filter { draggedIDs.contains($0.id) }.map { $0.url.lastPathComponent }) screenPoint=\(screenPoint)")
            dragStarted?()
        }

        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession,
                       endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            let delivered = operation.contains(.copy) || operation.contains(.move) || operation.contains(.link)
            HairlineLog.record("shelf.drag.ended operation=\(operation.rawValue) count=\(draggedIDs.count) result=\(delivered ? "delivered" : "kept_in_shelf") screenPoint=\(screenPoint)")
            if delivered { accepted?(draggedIDs) }
            draggedIDs.removeAll()
            dragEnded?()
        }
    }
}

final class ShelfNativeTableView: NSTableView {
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        HairlineLog.record("shelf.row.mouseDown row=\(row(at: point)) modifiers=\(event.modifierFlags.rawValue)")
        super.mouseDown(with: event)
    }
}
