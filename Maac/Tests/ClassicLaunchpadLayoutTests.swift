import Foundation

@main
struct ClassicLaunchpadLayoutTests {
    static func main() {
        let builtIn = ClassicLaunchpadLayout(size: CGSize(width: 1440, height: 900), builtIn: true)
        precondition(builtIn.scale == 1 && builtIn.columns == 6 && builtIn.rows == 4 && builtIn.gridWidth == 1080 && builtIn.iconSize == 96, "MacBook geometry remains unchanged")
        let xiaomi = ClassicLaunchpadLayout(size: CGSize(width: 2560, height: 1440), builtIn: false)
        precondition(xiaomi.gridWidth > 2000 && xiaomi.columns > builtIn.columns && xiaomi.iconSize > 144, "Xiaomi QHD uses more screen area")
        let dell = ClassicLaunchpadLayout(size: CGSize(width: 1920, height: 1080), builtIn: false)
        precondition(dell.gridWidth > 1400 && dell.iconSize > 96, "Dell FHD adapts independently")
        let scaledQHD = ClassicLaunchpadLayout(size: CGSize(width: 1920, height: 1080), builtIn: false)
        precondition(scaledQHD.gridWidth == dell.gridWidth, "effective logical size determines layout, not physical pixels")
        let clamshell = ClassicLaunchpadLayout(size: CGSize(width: 2560, height: 1440), builtIn: false)
        precondition(clamshell.gridWidth == xiaomi.gridWidth && clamshell.itemsPerPage == xiaomi.itemsPerPage, "external display layout independent of built-in availability")
        for size in [CGSize(width: 800, height: 600), CGSize(width: 1200, height: 800), CGSize(width: 1920, height: 1080), CGSize(width: 2560, height: 1440), CGSize(width: 1440, height: 2560), CGSize(width: 3440, height: 1440)] {
            for folderOpen in [false, true] {
                let m = ClassicLaunchpadLayout(size: size, builtIn: false, folderOpen: folderOpen)
                precondition(m.itemsPerPage > 0 && m.gridWidth <= size.width)
                if !m.usesLegacyLayout {
                    let rowHeight = CGFloat(m.rows) * m.tileHeight + CGFloat(m.rows - 1) * m.rowSpacing
                    precondition(rowHeight <= max(m.tileHeight, size.height - (240 + (folderOpen ? 48 : 0)) * m.scale) + 0.01, "vertical content fits")
                    let columnWidth = CGFloat(m.columns) * m.tileWidth + CGFloat(m.columns - 1) * m.columnSpacing
                    precondition(columnWidth <= m.gridWidth + 0.01, "horizontal content fits")
                }
            }
        }
        for cols in 2...10 {
            for rows in 2...7 {
                var options = LaunchpadOptions(); options.automaticGrid = false; options.columns = cols; options.rows = rows; options.iconPercent = 135
                let m = ClassicLaunchpadLayout(size: CGSize(width: 1280, height: 800), builtIn: false, options: options)
                precondition(m.columns == cols && m.rows == rows)
                precondition(CGFloat(cols)*m.tileWidth + CGFloat(cols-1)*m.columnSpacing <= m.gridWidth + 0.02, "manual columns fit")
                precondition(CGFloat(rows)*m.tileHeight + CGFloat(rows-1)*m.rowSpacing <= 800-240*m.scale+0.02, "manual rows fit")
            }
        }
        var library = LaunchpadLibrary()
        library.reconcile(appIDs: ["app:a", "app:b", "app:u"], utilityIDs: ["app:u"])
        precondition(library.order == ["app:a", "app:b", "folder:utilities"])
        library.moveAfter("app:a", target: "app:b", inFolder: nil)
        precondition(library.order == ["app:b", "app:a", "folder:utilities"])
        let folder = library.createFolder("Work")!
        library.move(folder, before: "app:b", inFolder: nil)
        library.moveIntoFolder("app:a", folderID: folder)
        library.moveIntoFolder("app:b", folderID: folder)
        library.move("app:b", before: "app:a", inFolder: folder)
        precondition(library.folders.first(where: {$0.id == folder})?.apps == ["app:b", "app:a"])
        library.reconcile(appIDs: ["app:a", "app:u", "app:new"], utilityIDs: ["app:u"])
        precondition(library.order.last == "app:new")
        precondition(library.folders.first(where: {$0.id == folder})?.apps == ["app:b", "app:a"], "temporarily missing app keeps placement")
        library.hide("app:a", hidden: true); library.toggleFavorite("app:b"); library.recordLaunch("app:b"); library.recordLaunch("app:new"); library.recordLaunch("app:b")
        precondition(library.hidden == ["app:a"] && library.favorites == ["app:b"] && library.recents == ["app:b", "app:new"])
        let reloaded = try! JSONDecoder().decode(LaunchpadLibrary.self, from: JSONEncoder().encode(library))
        precondition(library == reloaded, "persistent organization round-trips")
        library.removeFolder(folder)
        precondition(library.order.prefix(2).elementsEqual(["app:b", "app:a"]), "remove folder preserves apps at former position")
        library.hide("app:a", hidden: false); precondition(library.hidden.isEmpty)
        // A sparse search must retain the first column of the unfiltered grid.
        for layout in [builtIn, xiaomi, dell, scaledQHD] {
            precondition(layout.gridCellWidth > 0)
            precondition(abs(layout.columnCenter(0) - layout.gridCellWidth / 2) < 0.01)
            precondition(abs(layout.columnCenter(layout.columns - 1) + layout.gridCellWidth / 2 - layout.gridWidth) < 0.01)
            precondition(layout.columnCenter(0) < layout.gridWidth / 2)
        }
        for width in [110.0, 154.0, 246.4] {
            precondition(LaunchpadDropZone.resolve(x: width * 0.5, width: width, canGroup: true) == .center)
            precondition(LaunchpadDropZone.resolve(x: width * 0.10, width: width, canGroup: true) == .before)
            precondition(LaunchpadDropZone.resolve(x: width * 0.90, width: width, canGroup: true) == .after)
            precondition(LaunchpadDropZone.resolve(x: width * 0.49, width: width, canGroup: false) == .before)
            precondition(LaunchpadDropZone.resolve(x: width * 0.51, width: width, canGroup: false) == .after)
        }
        var grouping = LaunchpadLibrary()
        grouping.reconcile(appIDs: ["app:a", "app:b", "app:c", "app:d"], utilityIDs: [])
        let newFolder = grouping.group("app:b", onto: "app:d")!
        precondition(grouping.order == ["app:a", "app:c", newFolder], "center drop creates a folder at target position")
        precondition(grouping.folders.first?.apps == ["app:d", "app:b"], "both apps are grouped atomically")
        precondition(grouping.group("app:c", onto: "app:c") == nil)
        precondition(grouping.group("app:missing", onto: "app:c") == nil)
        precondition(grouping.group(newFolder, onto: "app:c") == nil)
        grouping.moveIntoFolder("app:a", folderID: newFolder)
        precondition(grouping.folders.first?.apps == ["app:d", "app:b", "app:a"])
        grouping.moveToRoot("app:b")
        precondition(grouping.order.last == "app:b")
        precondition(grouping.folders.first?.apps == ["app:d", "app:a"])
        // Folders float over the parent and leave a generous drop area.
        for (root, size) in [(builtIn, CGSize(width: 1440, height: 900)), (xiaomi, CGSize(width: 2560, height: 1440)), (dell, CGSize(width: 1920, height: 1080))] {
            for count in [1, 2, 5, 24] {
                let m = ClassicLaunchpadLayout(folderWithin: root, size: size, itemCount: count)
                precondition(m.columns <= 5 && m.rows <= 3 && m.itemsPerPage > 0)
                precondition(m.folderCardWidth < size.width * 0.82, "visible parent grid outside folder")
                precondition(m.folderGridHeight + 142 * m.scale <= size.height * 0.78, "centered folder leaves a vertical drop area")
                precondition(m.iconSize == root.iconSize, "folder retains chosen icon size")
            }
        }
        var removal = LaunchpadLibrary()
        removal.reconcile(appIDs: ["app:a", "app:b", "app:c", "app:d"], utilityIDs: [])
        let folderID = removal.group("app:b", onto: "app:c")!
        removal.renameFolder(folderID, name: "  Study Tools  ")
        precondition(removal.folders.first?.name == "Study Tools")
        removal.renameFolder(folderID, name: "   ")
        precondition(removal.folders.first?.name == "Study Tools", "blank name leaves prior title intact")
        removal.moveToRoot("app:b")
        precondition(removal.folders.first?.apps == ["app:c"], "one-app folder remains")
        precondition(removal.order == ["app:a", folderID, "app:b", "app:d"], "moved app sits next to folder")
        removal.moveToRoot("app:c")
        precondition(removal.folders.isEmpty && removal.order == ["app:a", "app:c", "app:b", "app:d"], "last app replaces folder without loss")
        let persisted = try! JSONDecoder().decode(LaunchpadLibrary.self, from: JSONEncoder().encode(removal))
        precondition(removal == persisted && !persisted.order.contains(folderID), "empty folder deletion persists")
        let first = removal.group("app:b", onto: "app:c")!
        let second = removal.group("app:a", onto: "app:d")!
        removal.moveIntoFolder("app:b", folderID: second)
        removal.moveIntoFolder("app:c", folderID: second)
        precondition(!removal.folders.contains(where: {$0.id == first}) && !removal.order.contains(first), "moving last app to another folder prunes source")
        precondition(removal.folders.first(where: {$0.id == second})?.apps.count == 4)
        for id in ["app:a", "app:b", "app:c"] { removal.moveToRoot(id) }
        // Dropping the final app onto its own former folder's old slot is safe.
        removal.move("app:d", before: second, inFolder: nil)
        precondition(removal.folders.isEmpty && Set(removal.order) == Set(["app:a", "app:b", "app:c", "app:d"]), "no lost/duplicated IDs")
        var sortCase = LaunchpadLibrary()
        sortCase.reconcile(appIDs: ["app:z", "app:missing", "app:a"], utilityIDs: [])
        sortCase.adoptVisibleOrder(["app:a", "app:z"], inFolder: nil)
        precondition(sortCase.order == ["app:a", "app:missing", "app:z"], "starting a drag in sorted mode keeps hidden and unavailable IDs")
        var fresh=LaunchpadLibrary()
        fresh.reconcile(appIDs:["first"],utilityIDs:[])
        precondition(fresh.newlyDiscovered?.isEmpty == true)
        fresh.reconcile(appIDs:["first","second"],utilityIDs:[])
        precondition(fresh.newlyDiscovered == ["second"])
        fresh.recordLaunch("second")
        precondition(fresh.newlyDiscovered?.isEmpty == true)
        print("Classic Launchpad geometry tests passed (internal, Xiaomi QHD, Dell, clamshell, scaled, portrait, ultrawide)")
    }
}
