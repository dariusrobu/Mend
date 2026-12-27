import Foundation

/// All dimensions are logical points; the chosen display, not its raw backing
/// pixels or the main display, drives pagination and tile size.
struct ClassicLaunchpadLayout {
    let scale: CGFloat
    let columns: Int
    let rows: Int
    let gridWidth: CGFloat
    let usesLegacyLayout: Bool
    let iconScale: CGFloat

    var tileWidth: CGFloat { 154 * scale * iconScale }
    var tileHeight: CGFloat { (102 * iconScale + 26) * scale }
    var iconSize: CGFloat { 96 * scale * iconScale }
    var columnSpacing: CGFloat { 12 * scale }
    var rowSpacing: CGFloat { 24 * scale }
    var fontSize: CGFloat { 13 * scale }
    var itemsPerPage: Int { columns * rows }
    // Fixed equal-width columns keep filtered results in exactly the same slots
    // as unfiltered ones, even when only one result remains.
    var gridCellWidth: CGFloat { max(1, (gridWidth - CGFloat(max(0, columns - 1)) * columnSpacing) / CGFloat(columns)) }
    func columnCenter(_ index: Int) -> CGFloat { gridCellWidth / 2 + CGFloat(index) * (gridCellWidth + columnSpacing) }

    /// A separate classic-style folder card rather than a replacement fullscreen
    /// grid. Its dimensions leave a generous, visible parent drop area on every
    /// display; tile sizes retain the user's chosen display/size settings.
    init(folderWithin parent: ClassicLaunchpadLayout, size: CGSize, itemCount: Int) {
        scale = parent.scale
        iconScale = parent.iconScale
        usesLegacyLayout = false
        let cell = parent.tileWidth + 18 * scale
        let availableWidth = max(cell, size.width * 0.68 - 64 * scale)
        columns = max(1, min(5, max(3, itemCount), parent.columns, Int((availableWidth + 12 * scale) / (cell + 12 * scale))))
        gridWidth = CGFloat(columns) * cell + CGFloat(max(0, columns - 1)) * 12 * scale
        let availableHeight = max(parent.tileHeight, size.height * 0.70 - 142 * scale)
        rows = max(1, min(3, parent.rows, Int((availableHeight + 24 * scale) / (parent.tileHeight + 24 * scale))))
    }
    var folderGridHeight: CGFloat { CGFloat(rows) * tileHeight + CGFloat(max(0, rows - 1)) * rowSpacing }
    var folderCardWidth: CGFloat { gridWidth + 64 * scale }

    init(size: CGSize, builtIn: Bool, folderOpen: Bool = false,
         options: LaunchpadOptions = LaunchpadOptions()) {
        let width = max(1, size.width)
        let height = max(1, size.height)
        let defaultGrid = options.automaticGrid && options.iconPercent == 100 && options.mode == .fullscreen
        usesLegacyLayout = defaultGrid && (builtIn || (width <= 1440 && height >= 650 && width >= 1100 && height <= 900))
        if usesLegacyLayout {
            scale = 1
            iconScale = 1
            columns = max(3, min(6, Int(width / 180)))
            rows = max(2, min(4, Int((height - 190) / 150)))
            gridWidth = max(1, min(width - 160, CGFloat(columns) * 180))
        } else {
            scale = max(0.35, min(width / 1440, height / 900, 1.65))
            let availableWidth = max(1, min(width * 0.86, width - 160 * scale))
            let verticalBudget = max(1, height - (240 + (folderOpen ? 48 : 0)) * scale)
            let desiredIcon = max(0.65, min(1.35, options.iconPercent / 100))
            if options.automaticGrid {
                iconScale = desiredIcon
                columns = max(1, min(10, Int((availableWidth + 12 * scale) / ((154 * desiredIcon + 26) * scale))))
                rows = max(1, min(6, Int((verticalBudget + 24 * scale) / ((102 * desiredIcon + 50) * scale))))
                gridWidth = min(availableWidth, CGFloat(columns) * (154 * desiredIcon + 26) * scale)
            } else {
                columns = max(2, min(10, options.columns))
                rows = max(2, min(7, options.rows))
                let maxByWidth = ((availableWidth / scale - CGFloat(columns - 1) * 12) / CGFloat(columns)) / 154
                let maxByHeight = ((verticalBudget / scale - CGFloat(rows - 1) * 24) / CGFloat(rows) - 26) / 102
                iconScale = max(0.2, min(desiredIcon, maxByWidth, maxByHeight))
                gridWidth = availableWidth
            }
        }
    }
}
