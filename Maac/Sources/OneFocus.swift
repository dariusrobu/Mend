import AppKit
import Foundation
import Combine

enum OneFocusStyle: String, CaseIterable, Identifiable {
    case compact, standard, emphasis
    var id: String { rawValue }
    var title: String {
        switch self { case .compact: "Compact"; case .standard: "Standard"; case .emphasis: "Emphasis" }
    }
    var limit: Int { self == .compact ? 18 : 36 }
    var pointSize: CGFloat { self == .compact ? 11 : 13 }
    var emphasized: Bool { self == .emphasis }
}

enum OneFocusTint: String, CaseIterable, Identifiable {
    case system, accent
    var id: String { rawValue }
    var title: String { self == .system ? "System" : "Accent" }
}

/// Quantized opaque sRGB keeps color preference portable and prevents
/// redundant writes during the system color picker's drag events.
struct OneFocusAccent: Equatable {
    let rgb: UInt32
    init?(hex: String) {
        let clean = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard clean.count == 6, let value = UInt32(clean, radix:16), value <= 0xFFFFFF else { return nil }
        rgb = value
    }
    init?(color: NSColor) {
        guard let converted = color.usingColorSpace(.sRGB) else { return nil }
        let components = [converted.redComponent, converted.greenComponent, converted.blueComponent]
        guard components.allSatisfy(\.isFinite) else { return nil }
        let values = components.map { UInt32((min(1, max(0, $0)) * 255).rounded()) }
        rgb = (values[0] << 16) | (values[1] << 8) | values[2]
    }
    var hex: String { String(format:"#%06X",rgb) }
    var nativeColor: NSColor {
        .init(srgbRed:CGFloat((rgb >> 16) & 255)/255, green:CGFloat((rgb >> 8) & 255)/255, blue:CGFloat(rgb & 255)/255, alpha:1)
    }
}

@MainActor
final class OneThingFeature: NSObject, ObservableObject, NSWindowDelegate {
    static let preferenceKey = "oneThing.text"
    static let visibilityKey = "oneThing.visible"
    static let styleKey = "oneThing.style"
    static let tintKey = "oneThing.tint"
    static let accentKey = "oneThing.customAccentHex"
    private let defaults: UserDefaults
    @Published private(set) var text: String
    @Published private(set) var visible: Bool
    @Published private(set) var style: OneFocusStyle
    @Published private(set) var tint: OneFocusTint
    @Published private(set) var customAccent: OneFocusAccent?
    @Published private(set) var enabled = true
    var onChange: (() -> Void)?
    private var quickPanel: NSPanel?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        text = Self.normalize(defaults.string(forKey: Self.preferenceKey) ?? "")
        visible = defaults.object(forKey: Self.visibilityKey) == nil ? true : defaults.bool(forKey: Self.visibilityKey)
        style = OneFocusStyle(rawValue: defaults.string(forKey: Self.styleKey) ?? "") ?? .standard
        tint = OneFocusTint(rawValue: defaults.string(forKey: Self.tintKey) ?? "") ?? .system
        customAccent = defaults.string(forKey: Self.accentKey).flatMap(OneFocusAccent.init(hex:))
        super.init()
    }

    static func normalize(_ value: String) -> String {
        String(value.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
    }

    static func displayText(_ text: String, style: OneFocusStyle, visible: Bool) -> String {
        guard visible, !text.isEmpty else { return "" }
        let short = String(text.prefix(style.limit))
        return text.count > style.limit ? short + "…" : short
    }

    var menuBarTitle: String { Self.displayText(text, style: style, visible: enabled && visible) }
    var menuBarTooltip: String { !enabled || !visible || text.isEmpty ? "Mend" : "Mend — \(text)" }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }; enabled = value
        if !enabled { closeQuickEditor() }
        onChange?()
    }

    func makeQuickMenuEditor() -> NSView { OneFocusQuickMenuEditor(controller: self) }

    // Native menus don't forward keyboard input to custom views. A compact,
    // keyboard-capable panel anchored near the menu bar is the reliable editor,
    // independent of the full settings window.
    @objc func showQuickEditor() {
        guard enabled else { return }
        if let quickPanel, quickPanel.isVisible { quickPanel.makeKeyAndOrderFront(nil); return }
        closeQuickEditor()
        let editor = OneFocusQuickEditorView(controller: self)
        let size = editor.frame.size
        let pointer = NSEvent.mouseLocation
        let display = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        guard let frame = display?.visibleFrame else { return }
        let x = min(max(pointer.x - size.width / 2, frame.minX + 8), max(frame.minX, frame.maxX - size.width - 8))
        let panel = NSPanel(contentRect: NSRect(x:x, y:max(frame.minY, frame.maxY - size.height - 44), width:size.width, height:size.height),
            styleMask:[.titled,.closable,.utilityWindow], backing:.buffered, defer:false)
        panel.title = "OneFocus"; panel.level = .floating; panel.delegate = self
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false; panel.contentView = editor
        panel.hidesOnDeactivate = true
        quickPanel = panel
        NSApp.activate(ignoringOtherApps: true); panel.makeKeyAndOrderFront(nil)
        editor.focus()
    }
    fileprivate func closeQuickEditor() {
        guard let panel = quickPanel else { return }
        quickPanel = nil
        panel.close()
        // AppKit still owns the current button/field action until this turn
        // ends. Drop the native editor after the close transition.
        DispatchQueue.main.async { panel.contentView = nil }
    }
    func windowWillClose(_ notification:Notification) {
        guard let panel = notification.object as? NSPanel, panel === quickPanel else { return }
        DispatchQueue.main.async { [weak self,weak panel] in
            guard let self, let panel, panel === self.quickPanel, !panel.isVisible else { return }
            self.quickPanel = nil; panel.contentView = nil
        }
    }
    func windowDidResignKey(_ notification:Notification) {
        guard let panel = notification.object as? NSPanel, panel === quickPanel else { return }
        DispatchQueue.main.async { [weak self,weak panel] in
            guard let self, let panel, panel === self.quickPanel, !panel.isVisible else { return }
            // Existing hidesOnDeactivate behavior discards an unsaved draft
            // when reopened; release the hidden editor instead of retaining it.
            self.closeQuickEditor()
        }
    }

    func setPriority(_ value: String) {
        let next = Self.normalize(value)
        // Persist an explicit empty value so a legacy standalone priority cannot
        // be imported again by Mend's migration after the user clears it.
        if defaults.object(forKey:Self.preferenceKey) as? String != next { defaults.set(next,forKey:Self.preferenceKey) }
        guard text != next else { return }
        text = next
        onChange?()
    }

    @objc func clear() { setPriority("") }

    func setVisible(_ value: Bool) {
        guard visible != value else { return }
        defaults.set(value, forKey: Self.visibilityKey); visible = value; onChange?()
    }

    func setStyle(_ value: OneFocusStyle) {
        guard style != value else { return }
        defaults.set(value.rawValue, forKey: Self.styleKey); style = value; onChange?()
    }

    var accentColor: NSColor { customAccent?.nativeColor ?? NSColor.controlAccentColor }
    func setCustomAccent(_ value: NSColor?) {
        let next: OneFocusAccent?
        if let value {
            guard let converted = OneFocusAccent(color:value) else { return }
            next = converted
        } else { next = nil }
        guard next != customAccent else { return }
        if let next { defaults.set(next.hex, forKey: Self.accentKey) }
        else { defaults.removeObject(forKey: Self.accentKey) }
        customAccent = next; onChange?()
    }

    func setTint(_ value: OneFocusTint) {
        guard tint != value else { return }
        defaults.set(value.rawValue, forKey: Self.tintKey); tint = value; onChange?()
    }
}

/// Native menu summary: one edit action, no keyboard input inside NSMenu.
@MainActor
private final class OneFocusQuickMenuEditor: NSView {
    private weak var controller: OneThingFeature?
    private let title = NSTextField(labelWithString: "")
    private var subscriptions = Set<AnyCancellable>()
    init(controller: OneThingFeature) {
        self.controller = controller
        super.init(frame:NSRect(x:0,y:0,width:288,height:58))
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        let button = NSButton(title:"Edit priority…", target:self, action:#selector(edit))
        let stack = NSStackView(views:[title,button]); stack.orientation = .vertical
        stack.alignment = .leading; stack.spacing = 4; stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),
            stack.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),
            stack.topAnchor.constraint(equalTo:topAnchor,constant:4),
            title.widthAnchor.constraint(equalTo:stack.widthAnchor)
        ])
        controller.$text.sink { [weak self] value in
            self?.title.stringValue = value.isEmpty ? "No priority set" : value
        }.store(in:&subscriptions)
        controller.$enabled.sink { value in button.isEnabled = value }.store(in:&subscriptions)
    }
    required init?(coder:NSCoder) { nil }
    @objc private func edit() {
        // Defer until tracking exits; no new window inside the menu's event loop.
        NSApp.mainMenu?.cancelTracking()
        DispatchQueue.main.async { [weak self] in self?.controller?.showQuickEditor() }
    }
}

@MainActor
private final class OneFocusQuickEditorView: NSView {
    private weak var controller: OneThingFeature?
    private let field = NSTextField(string:"")
    init(controller: OneThingFeature) {
        self.controller = controller
        super.init(frame:NSRect(x:0,y:0,width:320,height:100))
        let title = NSTextField(labelWithString:"Today's priority")
        title.font = .systemFont(ofSize:12,weight:.semibold)
        field.placeholderString = "One thing…"; field.stringValue = controller.text
        field.target = self; field.action = #selector(save); field.font = .systemFont(ofSize:13)
        let clearButton = NSButton(title:"Clear",target:self,action:#selector(clear))
        let cancelButton = NSButton(title:"Cancel",target:self,action:#selector(cancel))
        let saveButton = NSButton(title:"Save",target:self,action:#selector(save))
        saveButton.keyEquivalent = "\r"; cancelButton.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views:[NSView(),clearButton,cancelButton,saveButton])
        buttons.orientation = .horizontal; buttons.alignment = .centerY; buttons.spacing = 5
        let stack = NSStackView(views:[title,field,buttons])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false; addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:leadingAnchor, constant:12),
            stack.trailingAnchor.constraint(equalTo:trailingAnchor, constant:-12),
            stack.topAnchor.constraint(equalTo:topAnchor, constant:10),
            field.widthAnchor.constraint(equalTo:stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo:stack.widthAnchor)
        ])
    }
    required init?(coder:NSCoder) { nil }
    func focus() { window?.makeFirstResponder(field); field.selectText(nil) }
    @objc private func save() {
        guard let controller, controller.enabled else { return }
        controller.setPriority(field.stringValue); controller.closeQuickEditor()
    }
    @objc private func clear() {
        guard let controller, controller.enabled else { return }
        controller.clear(); controller.closeQuickEditor()
    }
    @objc private func cancel() { controller?.closeQuickEditor() }
}
