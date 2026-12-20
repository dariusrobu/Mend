import AppKit

// Uses MenuBarClientCore's assessment mode allow list. The API is private and
// checked at runtime so an unsupported macOS version never covers or moves icons.
@MainActor
final class VisibilityRestriction {
    private var active: NSObject?
    private var pending: NSObject?
    private var concealed = Set<String>()
    private var observation: NSKeyValueObservation?

    // On macOS 27, MenuBarAgent may ignore allow-list entries for apps outside
    // /Applications. Applying the restriction there can hide Menuu's own icon.
    static var isInstalledInApplications: Bool {
        Bundle.main.bundleURL.standardizedFileURL.path.hasPrefix("/Applications/")
    }

    static var canHide: Bool { isAvailable && isInstalledInApplications }

    private static let availability: (available: Bool, reason: String) = {
        guard dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore", RTLD_NOW) != nil else {
            return (false, "MenuBarClientCore could not be loaded")
        }
        guard let assertion = NSClassFromString("MBAssessmentModeAssertion") else {
            return (false, "MBAssessmentModeAssertion class missing")
        }
        guard let configuration = NSClassFromString("MBAssessmentModeConfiguration") else {
            return (false, "MBAssessmentModeConfiguration class missing")
        }
        guard assertion.instancesRespond(to: NSSelectorFromString("activateWithConfiguration:completionHandler:")),
              assertion.instancesRespond(to: NSSelectorFromString("invalidate")),
              configuration.instancesRespond(to: NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:")) else {
            return (false, "assessment mode method missing")
        }
        return (true, "available")
    }()
    static var isAvailable: Bool { availability.available }
    static var availabilityReason: String { availability.reason }

    init() {
        observation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.apply() }
        }
    }

    func hide(_ bundles: Set<String>) {
        let next = bundles.subtracting([Bundle.main.bundleIdentifier ?? "com.menuu.app"])
        guard next != concealed else {
            Diagnostics.log("MENUBAR restriction unchanged requested=\(next.sorted()) active=\(active != nil) pending=\(pending != nil)")
            return
        }
        concealed = next
        apply()
    }

    private func apply() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let matched = concealed.intersection(running)
        Diagnostics.log("MENUBAR apply requested=\(concealed.sorted()) matchedRunning=\(matched.sorted()) installed=\(Self.isInstalledInApplications) api=\(Self.availabilityReason) active=\(active != nil)")
        guard Self.canHide, !matched.isEmpty else {
            let reason = !Self.isInstalledInApplications ? "running outside /Applications" : (!Self.isAvailable ? Self.availabilityReason : (concealed.isEmpty ? "revealed" : "selected bundle IDs not running"))
            Diagnostics.log("MENUBAR no restriction applied reason=\(reason)")
            invalidate(&active)
            invalidate(&pending)
            return
        }
        let allowed = Array(running.subtracting(concealed).union([Bundle.main.bundleIdentifier ?? "com.menuu.app"]))
        // All nine Apple controls must be explicitly permitted by assessment mode.
        let systemItems = (0...8).map { NSNumber(value: $0) }
        guard let cls = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type,
              let allocated = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let config = allocated.perform(NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:"), with: systemItems, with: allowed)?.takeRetainedValue(),
              let assertionClass = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type else {
            Diagnostics.log("MENUBAR ERROR could not create assessment configuration or assertion class")
            return
        }
        let next = assertionClass.init()
        invalidate(&pending)
        pending = next
        let token = ObjectIdentifier(next)
        Diagnostics.log("MENUBAR activating restriction allowed=\(allowed.sorted()) excluded=\(matched.sorted())")
        unsafeBitCast(next, to: MenuuRestrictionAssertion.self).activateWithConfiguration(config) { [weak self] error in
            let failure = error.map { String(describing: $0) }
            Task { @MainActor in self?.activated(token, failure: failure) }
        }
    }

    private func activated(_ token: ObjectIdentifier, failure: String?) {
        guard let next = pending, ObjectIdentifier(next) == token else {
            Diagnostics.log("MENUBAR activation callback ignored because request was superseded")
            return
        }
        pending = nil
        if let failure {
            Diagnostics.log("MENUBAR ERROR assessment activation failed: \(failure)")
            unsafeBitCast(next, to: MenuuRestrictionAssertion.self).invalidate()
            return
        }
        invalidate(&active)
        active = next
        Diagnostics.log("MENUBAR assessment activation succeeded; macOS did not report visibility of individual icons")
    }

    private func invalidate(_ slot: inout NSObject?) {
        if let object = slot { unsafeBitCast(object, to: MenuuRestrictionAssertion.self).invalidate() }
        slot = nil
    }
}

@objc private protocol MenuuRestrictionAssertion {
    func activateWithConfiguration(_ configuration: AnyObject, completionHandler: @escaping @Sendable (NSError?) -> Void)
    func invalidate()
}
