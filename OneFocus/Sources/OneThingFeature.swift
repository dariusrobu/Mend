import AppKit

@MainActor
final class OneThingFeature: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    static let preferenceKey = "oneThing.text"
    private let defaults: UserDefaults
    private var editor: NSWindow?
    private var input: NSTextField?
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
    }

    var text: String { defaults.string(forKey: Self.preferenceKey) ?? "" }

    var menuBarTitle: String {
        guard !text.isEmpty else { return "◎" }
        let short = String(text.prefix(36))
        return text.count > 36 ? short + "…" : short
    }

    var menuBarTooltip: String { text.isEmpty ? "Set your one thing" : text }

    @objc func edit() {
        if editor == nil { makeEditor() }
        input?.stringValue = text
        editor?.center()
        editor?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        editor?.makeFirstResponder(input)
    }

    @objc func clear() {
        defaults.removeObject(forKey: Self.preferenceKey)
        input?.stringValue = ""
        onChange?()
    }

    private func makeEditor() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 150),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "One Thing"
        window.isReleasedWhenClosed = false
        window.delegate = self

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 430, height: 150))
        let label = NSTextField(labelWithString: "What is the one thing to keep in sight?")
        label.frame = NSRect(x: 20, y: 108, width: 390, height: 20)
        content.addSubview(label)

        let field = NSTextField(frame: NSRect(x: 20, y: 65, width: 390, height: 28))
        field.placeholderString = "Your current priority"
        field.delegate = self
        field.maximumNumberOfLines = 1
        content.addSubview(field)

        let clearButton = NSButton(title: "Clear", target: self, action: #selector(clearAndClose))
        clearButton.frame = NSRect(x: 20, y: 18, width: 75, height: 30)
        content.addSubview(clearButton)

        let saveButton = NSButton(title: "Save", target: self, action: #selector(saveAndClose))
        saveButton.keyEquivalent = "\r"
        saveButton.frame = NSRect(x: 327, y: 18, width: 83, height: 30)
        content.addSubview(saveButton)
        window.defaultButtonCell = saveButton.cell as? NSButtonCell
        window.contentView = content
        input = field
        editor = window
    }

    @objc private func saveAndClose() {
        let value = String((input?.stringValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(160))
        if value.isEmpty {
            defaults.removeObject(forKey: Self.preferenceKey)
        } else {
            defaults.set(value, forKey: Self.preferenceKey)
        }
        onChange?()
        editor?.close()
    }

    @objc private func clearAndClose() {
        clear()
        editor?.close()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let movement = notification.userInfo?["NSTextMovement"] as? Int,
              movement == NSReturnTextMovement else { return }
        saveAndClose()
    }
}
