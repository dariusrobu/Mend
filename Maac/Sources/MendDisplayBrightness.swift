import AppKit
import SwiftUI
import CoreGraphics
import IOKit
import IOKit.graphics
import IOKit.i2c
import Darwin

// Native display probing and the standard VESA DDC/CI luminance feature (0x10).
// Public IOGraphics/IOI2C calls only. No private IOAVService APIs, no external daemon,
// no arbitrary VCP, input-source, power, or reset commands.
enum MendBrightnessMode: Equatable {
    case native, ddc(maximum: UInt16, bus: IOOptionBits), software, unavailable
    var description: String {
        switch self {
        case .native: return "Hardware brightness"
        case .ddc: return "DDC/CI hardware brightness"
        case .software: return "Software dimming (not backlight)"
        case .unavailable: return "No compatible hardware control"
        }
    }
    var hardware: Bool {
        switch self { case .native, .ddc: return true; default: return false }
    }
}
struct MendBrightnessDisplay: Identifiable, Equatable {
    let id: CGDirectDisplayID
    let stableID: String
    let name: String
    var mode: MendBrightnessMode
    var level: Double
    var error: String?
}
private enum MendBrightnessHardware {
    static func stableID(_ id: CGDirectDisplayID) -> String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
            return "\(CGDisplayVendorNumber(id)):\(CGDisplayModelNumber(id)):\(CGDisplaySerialNumber(id)):\(id)"
        }
        return CFUUIDCreateString(kCFAllocatorDefault, uuid) as String
    }
    static func online(_ display: MendBrightnessDisplay) -> Bool {
        CGDisplayIsOnline(display.id) != 0 && stableID(display.id) == display.stableID
    }
    // CGDisplayIOServicePort is unavailable in modern Swift SDKs. Enumerate public
    // IOKit display services and require an unambiguous exact EDID identity match.
    // Two identical serial-less monitors are deliberately not eligible for hardware writes.
    private static func matchingService(_ display: MendBrightnessDisplay, className: String) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }
        let vendor = CGDisplayVendorNumber(display.id), product = CGDisplayModelNumber(display.id), serial = CGDisplaySerialNumber(display.id)
        guard vendor != 0, product != 0 else { return nil }
        var matches: [io_service_t] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            let info = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayMatchingInfo))?.takeRetainedValue() as? [String: Any]
            let same = (info?["DisplayVendorID"] as? NSNumber)?.uint32Value == vendor &&
                (info?["DisplayProductID"] as? NSNumber)?.uint32Value == product &&
                (serial == 0 || (info?["DisplaySerialNumber"] as? NSNumber)?.uint32Value == serial)
            if same { matches.append(service) } else { IOObjectRelease(service) }
        }
        guard matches.count == 1 else { matches.forEach { IOObjectRelease($0) }; return nil }
        return matches[0]
    }
    static func probe(_ display: MendBrightnessDisplay) -> MendBrightnessDisplay {
        var result = display
        result.mode = .unavailable
        result.level = 1
        guard online(display) else { return result }
        let parameter = "brightness" as CFString
        for serviceClass in ["IODisplayConnect", "IOFramebuffer"] {
            guard let service = matchingService(display, className: serviceClass) else { continue }
            defer { IOObjectRelease(service) }
            var native: Float = 0
            if IODisplayGetFloatParameter(service, 0, parameter, &native) == kIOReturnSuccess, native.isFinite, (0...1).contains(native) {
                result.mode = .native; result.level = Double(native); return result
            }
        }
        // Only a successful, checksum-validated DDC read is considered hardware-compatible.
        // On unsupported Apple Silicon/DisplayLink ports IOFramebuffer may not exist.
        if let framebuffer = matchingService(display, className: "IOFramebuffer") {
            defer { IOObjectRelease(framebuffer) }
            if let values = readDDC(framebuffer) {
                result.mode = .ddc(maximum: values.maximum, bus: values.bus)
                result.level = Double(values.current) / Double(values.maximum)
            }
        }
        return result
    }
    static func set(_ display: MendBrightnessDisplay, level: Double) -> Bool {
        guard online(display), display.mode.hardware else { return false }
        let value = MendBrightnessPolicy.normalized(level, software: false)
        switch display.mode {
        case .native:
            for serviceClass in ["IODisplayConnect", "IOFramebuffer"] {
                guard let service = matchingService(display, className: serviceClass) else { continue }
                defer { IOObjectRelease(service) }
                var existing: Float = 0
                guard IODisplayGetFloatParameter(service, 0, "brightness" as CFString, &existing) == kIOReturnSuccess else { continue }
                return IODisplaySetFloatParameter(service, 0, "brightness" as CFString, Float(value)) == kIOReturnSuccess
            }
            return false
        case .ddc(let maximum, let bus):
            guard let framebuffer = matchingService(display, className: "IOFramebuffer") else { return false }
            defer { IOObjectRelease(framebuffer) }
            let target = UInt16((value * Double(maximum)).rounded())
            return transfer(framebuffer, bytes: MendDDCBrightnessPacket.set(target), expectReply: false, onlyBus: bus) != nil
        default: return false
        }
    }
    private static func readDDC(_ service: io_service_t) -> (maximum: UInt16, current: UInt16, bus: IOOptionBits)? {
        guard let raw = transfer(service, bytes: MendDDCBrightnessPacket.get(), expectReply: true),
              let parsed = MendDDCBrightnessPacket.parse(raw.bytes) else { return nil }
        return (parsed.maximum, parsed.current, raw.bus)
    }
    private static func transfer(_ framebuffer: io_service_t, bytes: [UInt8], expectReply: Bool,
                                 onlyBus: IOOptionBits? = nil) -> (bytes: [UInt8], bus: IOOptionBits)? {
        var count: IOItemCount = 0
        guard IOFBGetI2CInterfaceCount(framebuffer, &count) == kIOReturnSuccess, count > 0, count <= 16 else { return nil }
        // Only one attempt per bus; unsupported or flaky displays fall back rather than retry indefinitely.
        for bus in 0..<count {
            if let onlyBus, IOOptionBits(bus) != onlyBus { continue }
            var service: io_service_t = 0
            guard IOFBCopyI2CInterfaceForBus(framebuffer, IOOptionBits(bus), &service) == kIOReturnSuccess else { continue }
            var connection: IOI2CConnectRef?
            let opened = IOI2CInterfaceOpen(service, 0, &connection)
            IOObjectRelease(service)
            guard opened == kIOReturnSuccess, let connection else { continue }
            defer { IOI2CInterfaceClose(connection, 0) }
            var response = Array(repeating: UInt8(0), count: 11)
            var replyCount: UInt32 = 0
            let status = bytes.withUnsafeBytes { send -> IOReturn in
                response.withUnsafeMutableBytes { receive -> IOReturn in
                    var request = IOI2CRequest()
                    request.sendAddress = 0x6e
                    request.sendTransactionType = IOOptionBits(kIOI2CSimpleTransactionType)
                    request.sendBuffer = vm_address_t(UInt(bitPattern: send.baseAddress!))
                    request.sendBytes = UInt32(send.count)
                    if expectReply {
                        request.replyAddress = 0x6f
                        request.replyTransactionType = IOOptionBits(kIOI2CDDCciReplyTransactionType)
                        request.replyBuffer = vm_address_t(UInt(bitPattern: receive.baseAddress!))
                        request.replyBytes = UInt32(receive.count)
                        var time = mach_timebase_info_data_t()
                        mach_timebase_info(&time)
                        if time.numer > 0 { request.minReplyDelay = UInt64(50_000_000) * UInt64(time.denom) / UInt64(time.numer) }
                    } else { request.replyTransactionType = IOOptionBits(kIOI2CNoTransactionType) }
                    let operation = IOI2CSendRequest(connection, 0, &request)
                    replyCount = request.replyBytes
                    return operation == kIOReturnSuccess ? request.result : operation
                }
            }
            if status == kIOReturnSuccess {
                if !expectReply { return ([], IOOptionBits(bus)) }
                let candidate = Array(response.prefix(Int(replyCount)))
                if MendDDCBrightnessPacket.parse(candidate) != nil { return (candidate, IOOptionBits(bus)) }
            }
        }
        return nil
    }
}

private final class MendBrightnessHardwareHistory: @unchecked Sendable {
    // All calls are made on the owning controller's serial hardware queue.
    private var originals: [String: MendBrightnessDisplay] = [:]
    private var applied: [String: Double] = [:]
    func apply(_ display: MendBrightnessDisplay, level: Double) -> (success: Bool, previous: Double) {
        let key = display.stableID
        let previous = applied[key] ?? display.level
        if originals[key] == nil {
            let fresh = MendBrightnessHardware.probe(display)
            guard fresh.mode.hardware else { return (false, previous) }
            originals[key] = fresh
        }
        let success = MendBrightnessHardware.set(display, level: level)
        if success { applied[key] = level }
        return (success, previous)
    }
    func reset(restore: Bool) {
        if restore {
            for (id, previous) in originals {
                guard let last = applied[id], MendBrightnessHardware.online(previous) else { continue }
                let now = MendBrightnessHardware.probe(previous)
                if now.mode.hardware, MendBrightnessPolicy.shouldRestore(actual: now.level, lastApplied: last) {
                    _ = MendBrightnessHardware.set(now, level: previous.level)
                }
            }
        }
        originals.removeAll(); applied.removeAll()
    }
}

@MainActor
final class MendDisplayBrightness: ObservableObject {
    static let shared = MendDisplayBrightness()
    private static let enabledKey = "mend.displayBrightness.enabled"
    private static let fallbackKey = "mend.displayBrightness.softwareFallback"
    private static let linkedKey = "mend.displayBrightness.linked"
    private static let restoreKey = "mend.displayBrightness.restoreSaved"
    private static let levelsKey = "mend.displayBrightness.levels.v1"
    private static let shortcutKey = "mend.displayBrightness.shortcutEnabled"
    @Published private(set) var enabled = false
    @Published private(set) var displays: [MendBrightnessDisplay] = []
    @Published private(set) var fallback = false
    @Published private(set) var linked = false
    @Published private(set) var restoreSaved = false
    @Published private(set) var probing = false
    @Published private(set) var shortcutEnabled = false
    @Published private(set) var shortcutStatus = "Off"
    private var shortcut: MendBrightnessShortcut?
    private var levels: [String: Double] = [:]
    private var pendingSave: DispatchWorkItem?
    private var overlays: [String: NSPanel] = [:]
    private var screenObserver: NSObjectProtocol?
    private var sleepObservers: [NSObjectProtocol] = []
    private var screensSleeping = false
    private var lifecycle = 0
    private var scheduledProbe: DispatchWorkItem?
    private var probeRequestSequence = 0
    private var probeInFlight = false
    private var pendingProbe = false
    private var pendingForce = false
    private var pendingAnnounce = false
    private var pendingWrites: [String: DispatchWorkItem] = [:]
    private var writeRevisions: [String: UInt64] = [:]
    private var nextWriteRevision: UInt64 = 0
    // Hardware history is worker-only. It records a completed write even if the UI
    // has already been disabled or a screen notification invalidated its generation.
    private let hardwareHistory = MendBrightnessHardwareHistory()
    private let worker = DispatchQueue(label: "com.robu.Mend.display-brightness", qos: .userInitiated)
    private init() {}
    func restoreEnabled() { if UserDefaults.standard.bool(forKey: Self.enabledKey) { setEnabled(true) } }
    func setEnabled(_ next: Bool) {
        guard enabled != next else { return }
        enabled = next
        UserDefaults.standard.set(next, forKey: Self.enabledKey)
        if next {
            fallback = UserDefaults.standard.bool(forKey: Self.fallbackKey)
            linked = UserDefaults.standard.bool(forKey: Self.linkedKey)
            restoreSaved = UserDefaults.standard.bool(forKey: Self.restoreKey)
            shortcutEnabled = UserDefaults.standard.bool(forKey: Self.shortcutKey)
            updateShortcut()
            if let data = UserDefaults.standard.data(forKey: Self.levelsKey),
               let values = try? JSONDecoder().decode([String: Double].self, from: data) { levels = values }
            screensSleeping = false
            screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh(announceHardwareChange: true) }
            }
            let workspace = NSWorkspace.shared.notificationCenter
            sleepObservers = [
                workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.screenSleep() }
                },
                workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.screenWake() }
                }
            ]
            refresh()
        } else {
            deactivate(restoreHardware: true)
        }
    }
    private func deactivate(restoreHardware: Bool) {
        lifecycle += 1
        probing = false
        scheduledProbe?.cancel(); scheduledProbe = nil
        pendingProbe = false; pendingForce = false; pendingAnnounce = false
        shortcut?.stop(); shortcut = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        sleepObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        sleepObservers.removeAll(); screensSleeping = false
        for work in pendingWrites.values { work.cancel() }
        pendingWrites.removeAll(); writeRevisions.removeAll()
        if pendingSave != nil { flushLevels() }
        clearOverlays()
        // Restore only brightness we actually changed, and only if it still equals our
        // last applied setting. Do not overwrite any manual hardware adjustment.
        let history = hardwareHistory
        worker.async { history.reset(restore: restoreHardware) }
        displays = []; levels = [:]
    }
    func shutdown() {
        // Software overlays never survive quit. Hardware is a user-selected native setting;
        // retain it on quit (explicit module disable restores where possible).
        deactivate(restoreHardware: false)
    }
    func setFallback(_ next: Bool) {
        guard enabled, next != fallback else { return }
        fallback = next
        UserDefaults.standard.set(next, forKey: Self.fallbackKey)
        if !next { clearOverlays() }
        // An explicit choice immediately exposes real software sliders. Do not
        // run another hardware probe solely because the fallback policy changed.
        displays = displays.map { old in
            var display = old
            if !display.mode.hardware {
                display.mode = next ? .software : .unavailable
                display.level = 1; display.error = nil
            }
            return display
        }
    }
    func setLinked(_ next: Bool) {
        linked = next
        UserDefaults.standard.set(next, forKey: Self.linkedKey)
    }
    func setShortcutEnabled(_ next: Bool) {
        shortcutEnabled = next
        UserDefaults.standard.set(next, forKey: Self.shortcutKey)
        updateShortcut()
    }
    private func updateShortcut() {
        guard enabled, shortcutEnabled else { shortcut?.stop(); shortcut = nil; shortcutStatus = "Off"; return }
        let registration = shortcut ?? MendBrightnessShortcut()
        registration.onStep = { [weak self] in self?.step($0) }
        registration.onStatus = { [weak self] in self?.shortcutStatus = $0 }
        shortcut = registration
        registration.start()
    }
    func setRestoreSaved(_ next: Bool) {
        restoreSaved = next
        UserDefaults.standard.set(next, forKey: Self.restoreKey)
    }
    func refresh(announceHardwareChange: Bool = false) {
        requestProbe(force: !announceHardwareChange, announce: announceHardwareChange)
    }
    private func connectedDisplays() -> [MendBrightnessDisplay] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = CGDirectDisplayID(number.uint32Value)
            return MendBrightnessDisplay(id: id, stableID: MendBrightnessHardware.stableID(id), name: screen.localizedName, mode: .unavailable, level: 1)
        }
    }
    private func screenSleep() {
        guard enabled, !screensSleeping else { return }
        screensSleeping = true
        scheduledProbe?.cancel(); scheduledProbe = nil
        // Discard compositor surfaces while displays sleep. Keep the chosen
        // software levels in the model and restore only those on wake.
        clearOverlays()
    }
    private func screenWake() {
        guard enabled else { return }
        screensSleeping = false
        synchronizeConnectedScreens(connectedDisplays())
        for display in displays where display.mode == .software && display.level < 0.999 {
            showDimmer(display, level: display.level)
        }
        requestProbe(force: false, announce: false)
    }
    private func synchronizeConnectedScreens(_ candidates: [MendBrightnessDisplay]) {
        let alive = Set(candidates.map { "\($0.id):\($0.stableID)" })
        let removed = displays.filter { !alive.contains("\($0.id):\($0.stableID)") }
        for display in removed {
            closeOverlay(display.stableID)
            pendingWrites.removeValue(forKey: display.stableID)?.cancel()
            writeRevisions.removeValue(forKey: display.stableID)
        }
        if !removed.isEmpty { displays.removeAll { !alive.contains("\($0.id):\($0.stableID)") } }
        if !screensSleeping {
            for display in displays {
                if let panel = overlays[display.stableID], let screen = screen(for: display.id), panel.frame != screen.frame {
                    panel.setFrame(screen.frame, display: false)
                }
            }
        }
    }
    private func requestProbe(force: Bool, announce: Bool) {
        guard enabled else { return }
        // Handle disconnected surfaces immediately; do not wait for DDC probes.
        synchronizeConnectedScreens(connectedDisplays())
        pendingProbe = true; pendingForce = pendingForce || force; pendingAnnounce = pendingAnnounce || announce
        guard !screensSleeping, !probeInFlight else { return }
        scheduledProbe?.cancel()
        probeRequestSequence += 1
        let sequence = probeRequestSequence
        let work = DispatchWorkItem { @MainActor [weak self] in
            guard let self, self.probeRequestSequence == sequence else { return }
            self.scheduledProbe = nil
            self.beginProbe()
        }
        scheduledProbe = work
        // A burst of configuration notifications yields one read; explicit
        // "Check hardware" is still immediate and exhaustive.
        DispatchQueue.main.asyncAfter(deadline: .now() + (pendingForce ? .milliseconds(0) : .milliseconds(220)), execute: work)
    }
    private func beginProbe() {
        guard enabled, !screensSleeping, !probeInFlight, pendingProbe else { return }
        let force = pendingForce, announce = pendingAnnounce
        pendingProbe = false; pendingForce = false; pendingAnnounce = false
        let connected = connectedDisplays()
        synchronizeConnectedScreens(connected)
        let old = Dictionary(displays.map { ($0.stableID,$0) }, uniquingKeysWith: { first,_ in first })
        let toProbe = connected.filter { candidate in
            let prior = old[candidate.stableID]
            return MendBrightnessPolicy.shouldProbe(force: force, sameConnectedDisplay: prior?.id == candidate.id,
                                                     knownHardware: prior?.mode.hardware ?? false)
        }
        if toProbe.isEmpty {
            // Known software/unavailable displays on the same connection need
            // no hardware I/O for a Space/resolution-only screen event.
            return
        }
        probeInFlight = true
        probing = true
        let cycle = lifecycle, revisions = writeRevisions
        worker.async { [weak self] in
            let results = toProbe.map(MendBrightnessHardware.probe)
            Task { @MainActor in
                guard let self else { return }
                self.probeInFlight = false
                self.probing = false
                if self.enabled, !self.screensSleeping, self.lifecycle == cycle {
                    let current = self.connectedDisplays()
                    self.synchronizeConnectedScreens(current)
                    let previous = Dictionary(self.displays.map { ($0.stableID,$0) }, uniquingKeysWith: { first,_ in first })
                    let checked = Dictionary(results.map { ($0.stableID,$0) }, uniquingKeysWith: { first,_ in first })
                    let next: [MendBrightnessDisplay] = current.compactMap { candidate in
                        let prior = previous[candidate.stableID]
                        guard var display = checked[candidate.stableID], display.id == candidate.id else {
                            return prior?.id == candidate.id ? prior : nil
                        }
                        // A read probe cannot roll back an in-flight or newer slider
                        // write, and a topology event cannot invalidate write HUDs.
                        if let prior, prior.id == display.id,
                           self.pendingWrites[display.stableID] != nil ||
                           revisions[display.stableID] != self.writeRevisions[display.stableID] {
                            return prior
                        }
                        if !display.mode.hardware && self.fallback {
                            display.mode = .software
                            display.level = prior?.mode == .software ? prior?.level ?? 1 : 1
                        }
                        return display
                    }
                    if next != self.displays { self.displays = next }
                    if announce, let changed = next.first(where: { display in
                        guard display.mode.hardware, let prior = previous[display.stableID], prior.mode.hardware,
                              self.pendingWrites[display.stableID] == nil,
                              revisions[display.stableID] == self.writeRevisions[display.stableID] else { return false }
                        return abs(prior.level - display.level) > 0.02
                    }) { HairlineHUD.show(kind: .brightness, level: changed.level) }
                    for display in next {
                        if display.mode.hardware { self.closeOverlay(display.stableID) }
                        else if display.mode == .software, display.level < 0.999 {
                            self.showDimmer(display, level: display.level)
                        }
                        if self.restoreSaved, previous[display.stableID] == nil,
                           let saved = self.levels[display.stableID], abs(saved-display.level) > 0.01 {
                            self.setSingle(display.id, level: saved, showHUD: false)
                        }
                    }
                }
                // During a slow probe, only the newest queued screen request
                // remains. Never queue a chain of obsolete hardware read jobs.
                if self.enabled, self.pendingProbe, !self.screensSleeping {
                    self.requestProbe(force: self.pendingForce, announce: self.pendingAnnounce)
                }
            }
        }
    }
    private func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
    }
    private func closeOverlay(_ key: String) {
        guard let panel = overlays.removeValue(forKey: key) else { return }
        panel.orderOut(nil)
        panel.close()
    }
    private func clearOverlays() {
        for key in Array(overlays.keys) { closeOverlay(key) }
    }
    private func showDimmer(_ display: MendBrightnessDisplay, level: Double) {
        if level >= 0.999 {
            closeOverlay(display.stableID)
            return
        }
        guard fallback, !screensSleeping, let screen = screen(for: display.id) else { return }
        let panel: NSPanel
        if let existing = overlays[display.stableID] { panel = existing }
        else {
            let window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.backgroundColor = .black
            window.isOpaque = false
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.isExcludedFromWindowsMenu = true
            // Keep the menu/HUD legible while the display itself is shaded.
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) - 1)
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.animationBehavior = .none
            panel = window
            overlays[display.stableID] = panel
        }
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        let alpha = CGFloat(1 - MendBrightnessPolicy.normalized(level, software: true))
        if abs(panel.alphaValue - alpha) > 0.002 { panel.alphaValue = alpha }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    private func setSingle(_ id: CGDirectDisplayID, level: Double, showHUD: Bool) {
        guard enabled, let index = displays.firstIndex(where: { $0.id == id }) else { return }
        let original = displays[index]
        let value: Double
        switch original.mode {
        case .unavailable: return
        case .software: value = MendBrightnessPolicy.normalized(level, software: true)
        default: value = MendBrightnessPolicy.normalized(level, software: false)
        }
        guard abs(original.level - value) > 0.001 || original.error != nil else { return }
        nextWriteRevision &+= 1
        let revision = nextWriteRevision
        writeRevisions[original.stableID] = revision
        displays[index].level = value; displays[index].error = nil
        if original.mode == .software {
            showDimmer(original, level: value); remember(original.stableID, level: value)
            if showHUD { HairlineHUD.show(kind: .brightness, level: value) }
            return
        }
        pendingWrites[original.stableID]?.cancel()
        let cycle = lifecycle
        let history = hardwareHistory
        let work = DispatchWorkItem { [weak self] in
            let result = history.apply(original, level: value)
            Task { @MainActor in
                guard let self, self.enabled, cycle == self.lifecycle,
                      self.writeRevisions[original.stableID] == revision,
                      let idx = self.displays.firstIndex(where: { $0.stableID == original.stableID && $0.id == original.id }) else { return }
                self.pendingWrites[original.stableID] = nil
                if result.success {
                    self.remember(original.stableID, level: value)
                    if showHUD { HairlineHUD.show(kind: .brightness, level: value) }
                } else {
                    self.displays[idx].level = result.previous
                    self.displays[idx].error = "Hardware command failed. No software dimming was applied automatically."
                }
            }
        }
        pendingWrites[original.stableID] = work
        // Debounced per monitor. Slow display control calls never block UI or input taps.
        worker.asyncAfter(deadline: .now() + .milliseconds(130), execute: work)
    }
    private func remember(_ id: String, level: Double) {
        levels[id] = level
        pendingSave?.cancel()
        let work = DispatchWorkItem { @MainActor [weak self] in self?.flushLevels() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300), execute: work)
    }
    private func flushLevels() {
        pendingSave?.cancel(); pendingSave = nil
        UserDefaults.standard.set(try? JSONEncoder().encode(levels), forKey: Self.levelsKey)
    }
    func setLevel(_ id: CGDirectDisplayID, level: Double) {
        guard enabled else { return }
        if linked {
            for display in displays { setSingle(display.id, level: level, showHUD: display.id == id) }
        } else { setSingle(id, level: level, showHUD: true) }
    }
    func step(_ delta: Double) {
        guard enabled, let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main,
              let id = (targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
              let display = displays.first(where: { $0.id == id }) else { return }
        setLevel(id, level: display.level + delta)
    }
}

private struct MendBrightnessControlRow: View {
    @ObservedObject var model: MendDisplayBrightness
    let display: MendBrightnessDisplay
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "display").font(compact ? .caption : .body).foregroundStyle(.secondary)
                Text(display.name).fontWeight(.medium).lineLimit(1)
                Spacer()
                if display.mode != .unavailable {
                    Text("\(Int((display.level * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if display.mode != .unavailable {
                HStack(spacing: 8) {
                    Image(systemName: "sun.min").font(.caption).foregroundStyle(.secondary)
                    Slider(value: Binding(get: {
                        model.displays.first(where: { $0.id == display.id })?.level ?? display.level
                    }, set: { model.setLevel(display.id, level: $0) }),
                    in: (display.mode == .software ? 0.15 : 0.05)...1)
                    .controlSize(.small).accessibilityLabel("\(display.name) brightness")
                    Image(systemName: "sun.max").font(.caption).foregroundStyle(.secondary)
                }
                if display.mode == .software {
                    Text("Software dimming · backlight unchanged").font(.caption2).foregroundStyle(.secondary)
                } else if !compact { Text(display.mode.description).font(.caption2).foregroundStyle(.secondary) }
            } else {
                Text("Hardware control unavailable").font(.caption).foregroundStyle(.secondary)
            }
            if let error = display.error { Text(error).font(.caption).foregroundStyle(.orange) }
        }
    }
}

struct MendDisplayBrightnessSettings: View {
    @ObservedObject private var model = MendDisplayBrightness.shared
    let showEnableToggle: Bool
    init(showEnableToggle: Bool = false) { self.showEnableToggle = showEnableToggle }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showEnableToggle {
                Toggle("Enable display brightness", isOn: Binding(get: { model.enabled }, set: model.setEnabled)).font(.headline)
            }
            if model.enabled {
                HStack {
                    Text("Connected displays").font(.headline)
                    Spacer()
                    Button("Check hardware") { model.refresh() }.disabled(model.probing).controlSize(.small)
                }
                if model.probing && model.displays.isEmpty { ProgressView("Checking connected displays…").controlSize(.small) }
                if !model.fallback && model.displays.contains(where: { $0.mode == .unavailable }) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Brightness not exposed by the display connection", systemImage: "display.trianglebadge.exclamationmark")
                            .fontWeight(.medium)
                        Text("DisplayLink and some Apple Silicon connections do not expose DDC/CI to macOS apps. Enable software brightness to get independent sliders immediately. This dims the image, not the physical backlight.")
                            .font(.caption).foregroundStyle(.secondary)
                        Button("Enable software brightness sliders") { model.setFallback(true) }
                            .buttonStyle(.borderedProminent).controlSize(.small)
                    }.padding(12).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                }
                ForEach(model.displays) { display in
                    MendBrightnessControlRow(model: model, display: display)
                        .padding(12).background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
                }
                Toggle("Link display brightness", isOn: Binding(get: { model.linked }, set: model.setLinked))
                Toggle("Restore saved levels on connect", isOn: Binding(get: { model.restoreSaved }, set: model.setRestoreSaved))
                Toggle("Allow software brightness (unsupported displays)", isOn: Binding(get: { model.fallback }, set: model.setFallback))
                Text("Software sliders are noninteractive overlays, removed when turned off. Use the monitor's own controls for hardware brightness if DDC is unavailable.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Active monitor shortcuts (⌃⌥↑ / ⌃⌥↓)", isOn: Binding(get: { model.shortcutEnabled }, set: model.setShortcutEnabled))
                if model.shortcutEnabled { Text(model.shortcutStatus).font(.caption).foregroundStyle(.secondary) }
            } else { Text("No display watchers, probes or dimmers run when disabled.").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct MendDisplayBrightnessQuickView: View {
    @ObservedObject private var model = MendDisplayBrightness.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if model.enabled {
                HStack {
                    Text("Displays").font(.subheadline.weight(.semibold))
                    Spacer()
                    if model.probing { ProgressView().controlSize(.small) }
                }
                if !model.displays.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 11) {
                            ForEach(model.displays) { display in
                                MendBrightnessControlRow(model: model, display: display, compact: true)
                            }
                        }
                    }.frame(height: min(154, CGFloat(model.displays.count) * (model.fallback ? 69 : 54)))
                } else if !model.probing {
                    Text("No connected displays").font(.caption).foregroundStyle(.secondary)
                }
                if !model.fallback && model.displays.contains(where: { $0.mode == .unavailable }) {
                    Divider()
                    Text("Hardware brightness unavailable").font(.caption).foregroundStyle(.secondary)
                    Button("Enable software sliders") { model.setFallback(true) }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                }
            } else { Text("Display Brightness is disabled").font(.caption).foregroundStyle(.secondary) }
        }.padding(13).frame(width: 310)
    }
}
