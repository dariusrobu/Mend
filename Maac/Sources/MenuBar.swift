import AppKit

private struct AppChoice {
    let bundleID: String
    let name: String
}

@MainActor
final class MenuBarController: NSObject {
    var onStateChange: (() -> Void)?
    private var manageWindow: NSWindow?
    private var manageStack: NSStackView?
    private var displayedChoices: [AppChoice] = []
    private var hiddenBundles = Set(UserDefaults.standard.stringArray(forKey: "hiddenBundles") ?? [])
    private var knownNames = UserDefaults.standard.dictionary(forKey: "knownAppNames") as? [String: String] ?? [:]
    // Always start with the original icons visible. A stale selection must never
    // hide the recovery control as soon as Menuu launches.
    private var isRevealed = true
    private let restriction = VisibilityRestriction()
    private let bundleID = Bundle.main.bundleIdentifier ?? "com.menuu.app"

    func start() {
        Diagnostics.log("MENUBAR start selected=\(hiddenBundles.sorted()) installedInApplications=\(VisibilityRestriction.isInstalledInApplications) apiAvailable=\(VisibilityRestriction.isAvailable)")
        refreshApps()
    }

    var isHidden: Bool { !isRevealed }
    var canToggle: Bool { !hiddenBundles.isEmpty && VisibilityRestriction.canHide }
    private func updateStatusItem() { onStateChange?() }

    private var choices: [AppChoice] {
        var names: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, id != bundleID, !id.hasPrefix("com.apple.") else { continue }
            names[id] = app.localizedName ?? knownNames[id] ?? id
        }
        for id in hiddenBundles where names[id] == nil {
            names[id] = knownNames[id] ?? id
        }
        return names.map { AppChoice(bundleID: $0.key, name: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func refreshApps() {
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, id != bundleID, !id.hasPrefix("com.apple."),
                  let name = app.localizedName else { continue }
            knownNames[id] = name
        }
        UserDefaults.standard.set(knownNames, forKey: "knownAppNames")
        Diagnostics.log("MENUBAR refresh runningAppCount=\(NSWorkspace.shared.runningApplications.count) selected=\(hiddenBundles.sorted()) revealed=\(isRevealed)")
        restriction.hide(isRevealed ? [] : hiddenBundles)
        if manageWindow?.isVisible == true { renderManager() }
    }

    @objc func toggleReveal() {
        Diagnostics.log("MENUBAR toggle clicked selected=\(hiddenBundles.sorted()) revealed=\(isRevealed) canHide=\(VisibilityRestriction.canHide)")
        guard !hiddenBundles.isEmpty, VisibilityRestriction.canHide else {
            Diagnostics.log("MENUBAR toggle ignored reason=\(hiddenBundles.isEmpty ? "no selection" : "API unavailable or app outside Applications")")
            return
        }
        isRevealed.toggle()
        Diagnostics.log("MENUBAR requested state=\(isRevealed ? "revealed" : "hidden")")
        restriction.hide(isRevealed ? [] : hiddenBundles)
        updateStatusItem()
        if manageWindow?.isVisible == true { renderManager() }
    }

    @objc func showManager() {
        Diagnostics.log("MENUBAR manager opened; revealing icons for selection")
        isRevealed = true
        restriction.hide([])
        updateStatusItem()
        refreshApps()
        if manageWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 480),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            // This window is reused when Menuu is opened again. Without this,
            // AppKit releases it on close while manageWindow still points to it.
            window.isReleasedWhenClosed = false
            window.title = "Mend — Choose menu bar apps to hide"
            window.center()
            let scroll = NSScrollView(frame: window.contentView!.bounds)
            scroll.autoresizingMask = [.width, .height]
            scroll.hasVerticalScroller = true
            let stack = NSStackView()
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.spacing = 12
            stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
            scroll.documentView = stack
            window.contentView = scroll
            manageStack = stack
            manageWindow = window
        }
        renderManager()
        manageWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func renderManager() {
        guard let stack = manageStack else { return }
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let help = NSTextField(wrappingLabelWithString: "Choose apps here, then use the Mend menu to hide or reveal their original menu bar items. The list includes running apps that may have no menu bar icon.")
        help.preferredMaxLayoutWidth = 370
        stack.addArrangedSubview(help)
        if !VisibilityRestriction.isInstalledInApplications {
            let location = Bundle.main.bundleURL.path
            stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "Mend is running from: \(location). You can choose apps now. To hide them, quit Mend, drag Mend.app (not the DMG file) into /Applications, and open that copy. macOS can hide Mend's own icon when it runs from another folder."))
        } else if !VisibilityRestriction.isAvailable {
            stack.addArrangedSubview(NSTextField(wrappingLabelWithString: "Hiding is unavailable on this macOS version. All icons remain visible."))
        }
        displayedChoices = choices
        for (index, app) in displayedChoices.enumerated() {
            let box = NSButton(checkboxWithTitle: app.name, target: self, action: #selector(toggleApp(_:)))
            box.tag = index
            box.state = hiddenBundles.contains(app.bundleID) ? .on : .off
            stack.addArrangedSubview(box)
        }
        if displayedChoices.isEmpty {
            stack.addArrangedSubview(NSTextField(labelWithString: "No running apps found. Open an app, then refresh."))
        }
        stack.addArrangedSubview(NSButton(title: "Refresh apps", target: self, action: #selector(refreshAppsAction)))
        stack.frame.size = NSSize(width: 400, height: max(440, CGFloat(displayedChoices.count) * 32 + 240))
    }

    @objc private func toggleApp(_ sender: NSButton) {
        guard displayedChoices.indices.contains(sender.tag) else { return }
        let id = displayedChoices[sender.tag].bundleID
        if sender.state == .on { hiddenBundles.insert(id) } else { hiddenBundles.remove(id) }
        Diagnostics.log("MENUBAR selection id=\(id) selected=\(sender.state == .on) all=\(hiddenBundles.sorted())")
        UserDefaults.standard.set(Array(hiddenBundles), forKey: "hiddenBundles")
        if hiddenBundles.isEmpty { isRevealed = true }
        restriction.hide(isRevealed ? [] : hiddenBundles)
        updateStatusItem()
        renderManager()
    }

    @objc private func refreshAppsAction() { refreshApps() }
    func stop() {
        restriction.hide([])
    }
}
