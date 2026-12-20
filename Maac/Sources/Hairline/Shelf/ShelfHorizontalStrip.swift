import AppKit
import SwiftUI

/// Home-only horizontal presentation. The detailed Shelf keeps its existing table.
struct ShelfHorizontalStrip: NSViewRepresentable {
    let items: [ShelfItem]
    let dragStarted: () -> Void
    let dragEnded: () -> Void
    let accepted: (Set<UUID>) -> Void

    final class Coordinator {
        var snapshot: [String] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .allowed
        scroll.documentView = NSView()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let document = scroll.documentView else { return }
        let snapshot = items.map { "\($0.id.uuidString):\($0.exists)" }
        guard context.coordinator.snapshot != snapshot else { return }
        context.coordinator.snapshot = snapshot
        document.subviews.forEach { $0.removeFromSuperview() }
        let chipWidth: CGFloat = 202
        let gap: CGFloat = 10
        document.frame = NSRect(x: 0, y: 0,
                                width: max(scroll.contentSize.width, CGFloat(items.count) * (chipWidth + gap)),
                                height: 48)
        for (index, item) in items.enumerated() {
            let chip = ShelfChipView(item: item, frame: NSRect(x: CGFloat(index) * (chipWidth + gap),
                                                              y: 3, width: chipWidth, height: 42))
            chip.dragStarted = dragStarted
            chip.dragEnded = dragEnded
            chip.accepted = { accepted([item.id]) }
            chip.removed = { accepted([item.id]) }
            document.addSubview(chip)
        }
    }
}

final class ShelfChipView: NSView, NSDraggingSource {
    let item: ShelfItem
    var dragStarted: (() -> Void)?
    var dragEnded: (() -> Void)?
    var accepted: (() -> Void)?
    var removed: (() -> Void)?
    private var dragInProgress = false

    init(item: ShelfItem, frame: NSRect) {
        self.item = item
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        layer?.cornerRadius = 11
        layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
        layer?.borderWidth = 0.5

        let icon = NSImageView(frame: NSRect(x: 12, y: 10, width: 22, height: 22))
        icon.image = NSWorkspace.shared.icon(forFile: item.url.path)
        icon.imageScaling = .scaleProportionallyDown
        addSubview(icon)
        let label = NSTextField(labelWithString: item.exists ? item.url.lastPathComponent : "File missing")
        label.frame = NSRect(x: 42, y: 11, width: 128, height: 20)
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = item.exists ? .labelColor : .secondaryLabelColor
        addSubview(label)
        let remove = NSButton(frame: NSRect(x: 176, y: 8, width: 20, height: 26))
        remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Remove from Shelf")
        remove.imageScaling = .scaleProportionallyDown
        remove.isBordered = false
        remove.contentTintColor = .secondaryLabelColor
        remove.target = self
        remove.action = #selector(removeClicked)
        remove.toolTip = "Remove from Shelf"
        addSubview(remove)
        toolTip = item.url.path
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func removeClicked() { removed?() }

    override func mouseDragged(with event: NSEvent) {
        guard !dragInProgress, item.exists else { return }
        dragInProgress = true
        guard let representation = bitmapImageRepForCachingDisplay(in: bounds) else {
            dragInProgress = false
            return
        }
        cacheDisplay(in: bounds, to: representation)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(representation)
        let draggingItem = NSDraggingItem(pasteboardWriter: item.url as NSURL)
        draggingItem.setDraggingFrame(bounds, contents: image)
        dragStarted?()
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .link]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation.contains(.copy) || operation.contains(.move) || operation.contains(.link) { accepted?() }
        dragInProgress = false
        dragEnded?()
    }
}
