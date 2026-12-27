import AppKit
import SwiftUI
import CoreGraphics

struct MendDesktopDisplayInfo: Identifiable {
    let id: String
    let name: String
    let visible: CGRect

    static func id(for screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if number != 0, let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
           let text = CFUUIDCreateString(nil, uuid) {
            return text as String
        }
        return "display-\(number)-\(screen.localizedName)"
    }
    static func connected() -> [Self] {
        NSScreen.screens.map { Self(id: id(for: $0), name: $0.localizedName, visible: $0.visibleFrame) }
    }
}

/// A live window observes precisely its own visible widget. A note or layout
/// edit no longer invalidates all other desktop hosting views.
@MainActor
final class MendDesktopWidgetPresentation: ObservableObject {
    @Published private(set) var widget: MendDesktopWidget?
    init(widget: MendDesktopWidget?) { self.widget = widget }
    func update(_ next: MendDesktopWidget?) {
        guard widget != next else { return }
        widget = next
    }
}
private final class MendDesktopWeakPresentation {
    weak var value: MendDesktopWidgetPresentation?
    init(_ value: MendDesktopWidgetPresentation) { self.value = value }
}

@MainActor
final class MendDesktopSceneStore: ObservableObject {
    static let key = "mend.desktop.scenes.v1"
    @Published private(set) var document: MendDesktopSceneDocument
    @Published private(set) var recoveryRequired = false
    var onLayoutChange: (() -> Void)?
    private let defaults: UserDefaults
    private var pendingSave: DispatchWorkItem?
    private var needsSave = false
    private var presentations: [MendDesktopPanelKey: MendDesktopWeakPresentation] = [:]
    private(set) var hasSavedDocument: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key) {
            if let decoded = try? JSONDecoder().decode(MendDesktopSceneDocument.self, from: data), decoded.version == 1 {
                var value = decoded
                value.normalize(); document = value
                hasSavedDocument = true
            } else {
                // Keep the original data intact rather than overwrite a corrupt or future schema.
                document = MendDesktopSceneDocument(); hasSavedDocument = false; recoveryRequired = true
            }
        } else { document = MendDesktopSceneDocument(); hasSavedDocument = false }
    }

    func connect(_ displays: [MendDesktopDisplayInfo], legacy: [MendDesktopWidget] = []) {
        guard !displays.isEmpty else { return }
        var next = document
        let first = next.displays.isEmpty && !hasSavedDocument
        for (index, display) in displays.enumerated() {
            next.connect(id: display.id, name: display.name, size: display.visible.size,
                         legacy: index == 0 && first ? legacy : [])
        }
        commit(next, layout: false)
    }
    func scene(for display: String) -> MendDesktopDisplayScene? { document.scene(for: display) }
    func widget(_ id: UUID, in display: String) -> MendDesktopWidget? {
        scene(for: display)?.widgets.first(where: { $0.id == id })
    }
    func presentation(for key: MendDesktopPanelKey) -> MendDesktopWidgetPresentation {
        if let existing = presentations[key]?.value { return existing }
        let visible = scene(for: key.displayID)?.visibleWidgets.first(where: { $0.id == key.widgetID })
        let value = MendDesktopWidgetPresentation(widget: visible)
        presentations[key] = MendDesktopWeakPresentation(value)
        return value
    }
    func retirePresentation(for key: MendDesktopPanelKey) { presentations.removeValue(forKey: key) }
    var presentationCount: Int { presentations.values.lazy.filter { $0.value != nil }.count }

    private func publishVisibleWidgets(_ next: MendDesktopSceneDocument) {
        guard !presentations.isEmpty else { return }
        var byDisplay: [String: [UUID: MendDesktopWidget]] = [:]
        for (key, reference) in presentations {
            guard let projection = reference.value else { continue }
            if byDisplay[key.displayID] == nil {
                let visible = next.scene(for: key.displayID)?.visibleWidgets ?? []
                byDisplay[key.displayID] = Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
            projection.update(byDisplay[key.displayID]?[key.widgetID])
        }
        presentations = presentations.filter { $0.value.value != nil }
    }
    func setMirrorsWidgets(_ enabled: Bool, sourceID: String) {
        guard !recoveryRequired else { return }
        var next = document
        next.setMirrorsWidgets(enabled, sourceID: sourceID)
        commit(next, layout: true)
    }
    func reseedSharedLayout(from display: String) {
        guard !recoveryRequired else { return }
        var next = document
        next.reseedSharedLayout(from: display)
        commit(next, layout: true)
    }
    func mutate(_ display: String, layout: Bool = true, debounce: Bool = false,
                _ action: (inout MendDesktopDisplayScene) -> Void) {
        guard !recoveryRequired, var scene = scene(for: display) else { return }
        action(&scene); scene.normalize()
        var next = document; next.updateScene(scene, for: display)
        commit(next, layout: layout, debounce: debounce)
    }
    func updateWidget(_ id: UUID, in display: String, layout: Bool = false, debounce: Bool = false,
                      _ action: (inout MendDesktopWidget) -> Void) {
        mutate(display, layout: layout, debounce: debounce) { scene in
            guard let i = scene.widgets.firstIndex(where: { $0.id == id }) else { return }
            action(&scene.widgets[i])
        }
    }
    func add(_ kind: MendDesktopWidgetKind, to display: String, center: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> UUID? {
        guard let scene = scene(for: display), scene.widgets.count < 80 else { return nil }
        var id: UUID?
        mutate(display) { id = $0.add(kind, at: center) }
        return id
    }
    private func commit(_ next: MendDesktopSceneDocument, layout: Bool, debounce: Bool = false) {
        guard next != document else { return }
        document = next
        publishVisibleWidgets(next)
        if !recoveryRequired {
            needsSave = true
            pendingSave?.cancel()
            if debounce {
                let job = DispatchWorkItem { [weak self] in self?.flush() }
                pendingSave = job
                DispatchQueue.main.asyncAfter(deadline: .now()+0.35, execute: job)
            } else { flush() }
        }
        if layout { onLayoutChange?() }
    }
    func flush() {
        pendingSave?.cancel(); pendingSave = nil
        guard needsSave, !recoveryRequired, let data = try? JSONEncoder().encode(document), !document.displays.isEmpty else { return }
        defaults.set(data, forKey: Self.key); hasSavedDocument = true; needsSave = false
    }
}
