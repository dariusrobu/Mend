import Foundation

enum HairlineModule: String, CaseIterable, Codable, Hashable, Identifiable {
    case clock, agenda, media, timer, systemGlance, shelf, weather, focus
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clock: "Time & Date"
        case .agenda: "Agenda"
        case .media: "Now Playing"
        case .timer: "Timer"
        case .systemGlance: "System Glance"
        case .shelf: "Shelf"
        case .weather: "Weather"
        case .focus: "OneFocus"
        }
    }
    var icon: String {
        switch self {
        case .clock: "clock"
        case .agenda: "calendar"
        case .media: "play.circle"
        case .timer: "timer"
        case .systemGlance: "gauge.with.dots.needle.67percent"
        case .shelf: "tray"
        case .weather: "cloud.sun"
        case .focus: "scope"
        }
    }
    // The old focus case remains decodable; normalize to the unified timer.
    static var available: [Self] { allCases.filter { $0 != .focus } }
    var isHeaderOrFooter: Bool { self == .clock || self == .weather || self == .systemGlance || self == .timer }
    var wide: Bool { true }
    var height: Double {
        switch self {
        case .clock: 42
        case .agenda: 240
        case .media: 110
        case .timer, .focus: 76
        case .systemGlance: 74
        case .shelf: 61
        case .weather: 42
        }
    }
}

enum HairlineCompactItem: String, Codable, Hashable, CaseIterable, Identifiable {
    case timer, media, event
    var id: String { rawValue }
    var title: String {
        switch self { case .timer: "Timer"; case .media: "Now Playing"; case .event: "Next event" }
    }
}

enum HairlineHUDKind: String, Equatable, Codable {
    case volume, brightness
    var icon: String { self == .volume ? "speaker.wave.2.fill" : "sun.max.fill" }
    var label: String { self == .volume ? "Volume" : "Brightness" }
}

struct HairlineHUDCue: Equatable {
    let kind: HairlineHUDKind
    let level: Double
    init?(kind: HairlineHUDKind, level: Double) {
        guard level.isFinite else { return nil }
        self.kind = kind
        self.level = min(1, max(0, level))
    }
    var percent: Int { Int((level * 100).rounded()) }
    var accessibilityTitle: String { kind.label + " " + String(percent) + " percent" }
}

/// One-shot priority and expiry. A stale expiry from a previous volume tap
/// cannot erase a newer brightness tap or suppress the underlying timer.
struct HairlineIndicatorHUDState: Equatable {
    private(set) var cue: HairlineHUDCue?
    private(set) var revision: UInt64 = 0
    @discardableResult
    mutating func present(_ value: HairlineHUDCue) -> UInt64 {
        revision &+= 1; cue = value; return revision
    }
    @discardableResult
    mutating func expire(revision expected: UInt64) -> Bool {
        guard expected == revision, cue != nil else { return false }
        cue = nil; return true
    }
    mutating func clear() { revision &+= 1; cue = nil }
}

struct HairlineLayoutPreferences: Codable, Equatable {
    static let key = "hairline.layout.v1"
    enum Surface: String, Codable, CaseIterable { case glass = "Glass", solid = "Solid" }
    enum Density: String, Codable, CaseIterable { case comfortable = "Comfortable", compact = "Compact" }
    var order: [HairlineModule] = HairlineModule.available
    var enabled: Set<HairlineModule> = [.clock, .agenda, .media]
    var surface: Surface = .glass
    static let defaultGlassTint: Double = 0.04
    var glassTintStrength: Double = Self.defaultGlassTint
    static let glassTintRange: ClosedRange<Double> = 0...0.45
    var clampedGlassTint: Double { min(Self.glassTintRange.upperBound, max(Self.glassTintRange.lowerBound, glassTintStrength)) }
    static let defaultGlassOpacity: Double = 0.90
    static let glassOpacityRange: ClosedRange<Double> = 0.65...1.0
    var glassOpacity: Double = Self.defaultGlassOpacity
    var clampedGlassOpacity: Double { min(Self.glassOpacityRange.upperBound, max(Self.glassOpacityRange.lowerBound, glassOpacity)) }
    var density: Density = .comfortable
    var indicatorTime = false
    var indicatorDate = false
    var indicatorTimer = false
    /// Preserve any previously saved decision. For new settings, turning on
    /// Timer defaults to an indicator until the user explicitly opts out.
    var indicatorTimerCustomized = false
    var timerSound = false
    var hideInactiveMedia = true
    var indicatorMedia = false
    var indicatorEvent = false
    var compactPriority: [HairlineCompactItem] = [.timer, .media, .event]
    /// Empty selects the system's current Now Playing application.
    var preferredMediaSource = ""
    var volumeHUD = false
    var brightnessHUD = false
    func allowsHUD(_ kind: HairlineHUDKind) -> Bool { kind == .volume ? volumeHUD : brightnessHUD }

    var hasMediaIndicator: Bool { indicatorMedia && enabled.contains(.media) }
    var hasEventIndicator: Bool { indicatorEvent && enabled.contains(.agenda) }
    func compactContent(timer: String, media: String, event: String) -> String? {
        for item in compactPriority {
            let value: String
            switch item {
            case .timer: value = hasTimerIndicator ? timer : ""
            case .media: value = hasMediaIndicator ? media : ""
            case .event: value = hasEventIndicator ? event : ""
            }
            if !value.isEmpty { return value }
        }
        return nil
    }
    /// A time-sensitive running/paused/just-finished timer must not vanish
    /// when a higher-priority song or event is available. The selected
    /// priority still chooses the primary smart content; pin an optional timer
    /// ahead of variable-length labels so truncation cannot hide its count.
    func retractedItems(timer: String, media: String, event: String, clock: [String]) -> [String] {
        let pinned = hasTimerIndicator && !timer.isEmpty ? timer : nil
        var fragments: [String] = pinned.map { [$0] } ?? []
        fragments += clock
        if let primary = compactContent(timer: timer, media: media, event: event), primary != pinned {
            fragments.append(primary)
        }
        return fragments
    }
    mutating func moveCompactItem(_ item: HairlineCompactItem, by delta: Int) {
        guard let index = compactPriority.firstIndex(of: item), compactPriority.indices.contains(index + delta) else { return }
        compactPriority.swapAt(index, index + delta)
    }


    init() {}
    enum CodingKeys: String, CodingKey {
        case order, enabled, surface, density, indicatorTime, indicatorDate, indicatorTimer, indicatorTimerCustomized, timerSound, hideInactiveMedia, glassTintStrength, glassOpacity, indicatorMedia, indicatorEvent, compactPriority, preferredMediaSource, volumeHUD, brightnessHUD
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        order = try c.decodeIfPresent([HairlineModule].self, forKey: .order) ?? HairlineModule.allCases
        enabled = try c.decodeIfPresent(Set<HairlineModule>.self, forKey: .enabled) ?? [.clock, .agenda, .media]
        surface = try c.decodeIfPresent(Surface.self, forKey: .surface) ?? .glass
        let storedTint = try c.decodeIfPresent(Double.self, forKey: .glassTintStrength)
        // R6 used a heavy charcoal tint. Migrate its old default to clear glass.
        glassTintStrength = storedTint == 0.72 ? Self.defaultGlassTint : (storedTint ?? Self.defaultGlassTint)
        glassTintStrength = clampedGlassTint
        glassOpacity = try c.decodeIfPresent(Double.self, forKey: .glassOpacity) ?? Self.defaultGlassOpacity
        glassOpacity = clampedGlassOpacity
        density = try c.decodeIfPresent(Density.self, forKey: .density) ?? .comfortable
        indicatorTime = try c.decodeIfPresent(Bool.self, forKey: .indicatorTime) ?? false
        indicatorDate = try c.decodeIfPresent(Bool.self, forKey: .indicatorDate) ?? false
        let storedTimer = try c.decodeIfPresent(Bool.self, forKey: .indicatorTimer)
        indicatorTimer = storedTimer ?? false
        let storedCompactChoice = try c.decodeIfPresent(Bool.self, forKey: .indicatorTimerCustomized)
        indicatorTimerCustomized = storedCompactChoice ?? (storedTimer != nil)
        timerSound = try c.decodeIfPresent(Bool.self, forKey: .timerSound) ?? false
        hideInactiveMedia = try c.decodeIfPresent(Bool.self, forKey: .hideInactiveMedia) ?? true
        indicatorMedia = try c.decodeIfPresent(Bool.self, forKey: .indicatorMedia) ?? false
        indicatorEvent = try c.decodeIfPresent(Bool.self, forKey: .indicatorEvent) ?? false
        compactPriority = try c.decodeIfPresent([HairlineCompactItem].self, forKey: .compactPriority) ?? HairlineCompactItem.allCases
        preferredMediaSource = try c.decodeIfPresent(String.self, forKey: .preferredMediaSource) ?? ""
        volumeHUD = try c.decodeIfPresent(Bool.self, forKey: .volumeHUD) ?? false
        brightnessHUD = try c.decodeIfPresent(Bool.self, forKey: .brightnessHUD) ?? false
        normalize()
        // A missing value is a fresh default; any stored false is honored.
        if storedTimer == nil && enabled.contains(.timer) { indicatorTimer = true }
    }
    mutating func normalize() {
        var prioritySeen = Set<HairlineCompactItem>()
        compactPriority = (compactPriority + HairlineCompactItem.allCases).filter { prioritySeen.insert($0).inserted }
        preferredMediaSource = String(preferredMediaSource.prefix(256))
        var seen = Set<HairlineModule>()
        // Legacy R2/R4 focus maps to Timer only. OneFocus is no longer a
        // Hairline module; its standalone Mend feature remains unchanged.
        if enabled.contains(.focus) { enabled.insert(.timer); enabled.remove(.focus) }
        order = (order.map { $0 == .focus ? .timer : $0 } + HairlineModule.available)
            .filter { $0 != .focus && seen.insert($0).inserted }
    }
    var visibleModules: [HairlineModule] { order.filter { enabled.contains($0) } }
    mutating func move(_ module: HairlineModule, by offset: Int) {
        guard !module.isHeaderOrFooter, let source = order.firstIndex(of: module) else { return }
        let content = order.indices.filter { !order[$0].isHeaderOrFooter }
        guard let position = content.firstIndex(of: source), content.indices.contains(position + offset) else { return }
        order.swapAt(source, content[position + offset])
    }
    /// Reorder the body while preserving all header placements and enablement.
    mutating func move(_ module: HairlineModule, to target: HairlineModule) {
        guard !module.isHeaderOrFooter, !target.isHeaderOrFooter,
              module != .focus, target != .focus, module != target else { return }
        let bodyIndices = order.indices.filter { !order[$0].isHeaderOrFooter }
        var body = bodyIndices.map { order[$0] }
        guard let source = body.firstIndex(of: module), let destination = body.firstIndex(of: target) else { return }
        body.remove(at: source)
        body.insert(module, at: destination)
        for (index, item) in zip(bodyIndices, body) { order[index] = item }
    }
    mutating func set(_ module: HairlineModule, enabled value: Bool) {
        let module = module == .focus ? HairlineModule.timer : module
        if value {
            let wasEnabled = enabled.contains(module)
            enabled.insert(module)
            if module == .timer && !wasEnabled && !indicatorTimerCustomized { indicatorTimer = true }
        } else { enabled.remove(module) }
    }
    // Contiguous rows in the inspector, not the fixed header positions.
    func bodyModuleDestination(_ module: HairlineModule, movement: Double, rowStride: Double = 43) -> HairlineModule? {
        let body = order.filter { !$0.isHeaderOrFooter }
        guard let index = body.firstIndex(of: module), rowStride > 0, movement.isFinite else { return nil }
        let steps = Int(max(-Double(body.count), min(Double(body.count), (movement / rowStride).rounded())))
        return body[max(0, min(body.count - 1, index + steps))]
    }
    mutating func setIndicator(_ module: HairlineModule, time: Bool? = nil, date: Bool? = nil, timer: Bool? = nil) {
        if module == .clock {
            if let time { indicatorTime = time }
            if let date { indicatorDate = date }
            if time == true || date == true { enabled.insert(.clock) }
        } else if module == .timer, let timer {
            indicatorTimer = timer
            indicatorTimerCustomized = true
            if timer { enabled.insert(.timer) }
        }
    }
    mutating func restoreGlassAppearance() {
        surface = .glass
        glassTintStrength = Self.defaultGlassTint
        glassOpacity = Self.defaultGlassOpacity
    }
    var hasClockIndicator: Bool { enabled.contains(.clock) && (indicatorTime || indicatorDate) }
    var hasTimerIndicator: Bool { indicatorTimer && enabled.contains(.timer) }
    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key), let prefs = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return prefs
    }
    func save(to defaults: UserDefaults) {
        var copy = self
        copy.normalize()
        if let data = try? JSONEncoder().encode(copy) { defaults.set(data, forKey: Self.key) }
    }
}

struct HairlineContentState: Equatable {
    var calendarCount = 0
    var reminderCount = 0
    var reminderGroupHeaders = 0
    var permissionRows = 0
    var completionError = false
    var mediaReady = false
    var mediaHasProgress = false
    var mediaHasError = false
    var shelfCount = 0
    var timerExpanded = false
    var glanceExpanded = false

    var agendaHeight: Double {
        // Both calendar and reminder sections remain visible even on busy days.
        // Long lists have independent inner scroll regions. No record contents
        // are used to size a panel, only visible counts/permission state.
        let calendarRows = min(3, max(1, calendarCount))
        let reminderRows = min(4, max(1, reminderCount))
        let natural = 154 + 31 * (calendarRows + reminderRows) + 18 * min(2, reminderGroupHeaders)
            + 22 * min(2, permissionRows) + (completionError ? 24 : 0)
        return Double(min(350, max(216, natural)))
    }
}

struct HairlineLayoutPlan: Equatable {
    struct Row: Identifiable, Equatable {
        let modules: [HairlineModule]
        let height: Double
        var id: HairlineModule { modules[0] }
        var isPaired: Bool { modules.count == 2 }
    }
    let width: Double
    let height: Double
    let rows: [Row]
    let spacing: Double
    let padding: Double
    let headerHeight: Double
    let footerHeight: Double
    let wrapsHeader: Bool
    let mediaColumnWidth: Double

    init(preferences: HairlineLayoutPreferences, displayWidth: Double, displayHeight: Double,
         content: HairlineContentState = HairlineContentState()) {
        let modules = preferences.visibleModules
        let compact = preferences.density == .compact
        spacing = compact ? 7 : 10
        padding = compact ? 12 : 17
        let availableWidth = max(120, displayWidth - 24)
        width = min(availableWidth, compact ? 540 : 640)
        mediaColumnWidth = min(184, max(152, (width - 2 * padding) * 0.30))
        let estimatedHeaderWidth: Double = 100 + (modules.contains(.clock) ? 162 : 0)
            + (modules.contains(.weather) ? 86 : 0) + (modules.contains(.timer) ? 88 : 0)
            + (modules.contains(.systemGlance) ? 155 : 0) + (modules.contains(.shelf) ? 31 : 0)
        wrapsHeader = estimatedHeaderWidth + padding * 2 > width && (modules.contains(.timer) || modules.contains(.systemGlance) || modules.contains(.weather))
        headerHeight = wrapsHeader ? 72 : 42
        footerHeight = 0
        var builtRows: [Row] = []
        if modules.contains(.timer) && content.timerExpanded { builtRows.append(Row(modules: [.timer], height: HairlineModule.timer.height)) }
        if modules.contains(.systemGlance) && content.glanceExpanded { builtRows.append(Row(modules: [.systemGlance], height: HairlineModule.systemGlance.height)) }
        let contentRows: [Row] = modules.compactMap { module in
            guard !module.isHeaderOrFooter, module != .focus else { return nil }
            if module == .media && preferences.hideInactiveMedia && !content.mediaReady { return nil }
            if module == .shelf && content.shelfCount == 0 { return nil }
            let height: Double
            if module == .agenda { height = content.agendaHeight }
            else if module == .media {
                height = content.mediaReady ? 104 + (content.mediaHasProgress ? 10 : 0) + (content.mediaHasError ? 13 : 0) : 72
            } else { height = module.height }
            return Row(modules: [module], height: height)
        }
        // Pair adjacent visible Agenda and Now Playing modules at a useful width.
        // Narrow displays or user-separated modules retain their full rows.
        var index = 0
        while index < contentRows.count {
            let first = contentRows[index]
            if width >= 520, index + 1 < contentRows.count {
                let next = contentRows[index + 1]
                if Set(first.modules + next.modules) == Set([.agenda, .media]) {
                    let miniHeight: Double = content.mediaReady
                        ? 218 + (content.mediaHasProgress ? 10 : 0) + (content.mediaHasError ? 15 : 0)
                        : 120
                    builtRows.append(Row(modules: first.modules + next.modules,
                                         height: max(content.agendaHeight, miniHeight)))
                    index += 2
                    continue
                }
            }
            builtRows.append(first)
            index += 1
        }
        rows = builtRows
        let emptyHeight: Double = modules.isEmpty ? 52 : 0
        let body = rows.reduce(0) { $0 + $1.height } + Double(max(0, rows.count - 1)) * spacing
        let natural = headerHeight + footerHeight + body + (rows.isEmpty ? 0 : spacing) + padding + emptyHeight
        let cap = max(100, displayHeight - 36)
        height = min(cap, max(64, natural), max(180, displayHeight * 0.84))
    }
}

enum HairlineTimerPresentation: Int, Equatable { case hidden, compact, expanded }

struct HairlineModuleActivity: Equatable {
    let calendar: Bool
    let reminders: Bool
    let media: Bool
    let weather: Bool
    let glance: Bool
    let shelf: Bool
    let clock: Bool
    let timer: HairlineTimerPresentation
    init(preferences: HairlineLayoutPreferences, open: Bool, tab: HairlineTab) {
        let home = open && tab == .home
        let modules = preferences.enabled
        calendar = (open && modules.contains(.agenda) && (tab == .home || tab == .calendar)) || (!open && preferences.hasEventIndicator)
        reminders = home && modules.contains(.agenda)
        media = (open && modules.contains(.media) && (tab == .home || tab == .media)) || (!open && preferences.hasMediaIndicator)
        weather = home && modules.contains(.weather)
        glance = home && modules.contains(.systemGlance)
        // Explicit shelf drop/detail remains available even if its Home card is off.
        shelf = open && (tab == .shelf || (home && modules.contains(.shelf)))
        clock = (home && modules.contains(.clock)) || preferences.hasClockIndicator || (!open && preferences.hasEventIndicator)
        timer = home && modules.contains(.timer) ? .expanded :
            (preferences.hasTimerIndicator ? .compact : .hidden)
    }
}

struct HairlineTimerState: Equatable, Codable {
    private(set) var duration: Int = 25 * 60
    private(set) var pausedRemaining: TimeInterval = 25 * 60
    private(set) var deadline: Date?
    private(set) var finished = false
    private(set) var finishedAt: Date?
    var running: Bool { deadline != nil }
    static func migrated(minutes: Int, remaining: Double, deadline: Date?, now: Date) -> Self {
        var result = Self()
        result.setMinutes(minutes)
        if remaining.isFinite { result.pausedRemaining = min(Double(result.duration), max(0, remaining)) }
        if let deadline { result.deadline = deadline; _ = result.reconcile(at: now) }
        return result
    }
    func remaining(at now: Date) -> Int { max(0, Int(ceil(deadline.map { $0.timeIntervalSince(now) } ?? pausedRemaining))) }
    static func parseMinutes(_ input: String) -> Int? {
        let cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(cleaned), (1...180).contains(value) else { return nil }
        return value
    }
    mutating func setMinutes(_ minutes: Int) {
        guard !running else { return }
        duration = min(max(minutes, 1), 180) * 60
        pausedRemaining = Double(duration)
        finished = false
        finishedAt = nil
    }
    mutating func start(at now: Date) {
        guard !running else { return }
        if finished || pausedRemaining <= 0 { pausedRemaining = Double(duration); finished = false; finishedAt = nil }
        deadline = now.addingTimeInterval(pausedRemaining)
    }
    mutating func pause(at now: Date) {
        guard let deadline else { return }
        if reconcile(at: now) { return }
        pausedRemaining = max(0, deadline.timeIntervalSince(now))
        self.deadline = nil
    }
    mutating func reset() { deadline = nil; pausedRemaining = Double(duration); finished = false; finishedAt = nil }
    @discardableResult
    mutating func reconcile(at now: Date) -> Bool {
        guard let deadline, now >= deadline else { return false }
        self.deadline = nil
        pausedRemaining = 0
        finished = true
        finishedAt = deadline
        return true
    }
    func compactLabel(at now: Date) -> String {
        if let finishedAt, finished {
            return now < finishedAt.addingTimeInterval(30) ? "Done" : ""
        }
        if running {
            let seconds = remaining(at: now)
            if seconds < 60 { return "\(max(1, seconds))s" }
            return "\(max(1, (seconds + 59) / 60))m"
        }
        return remaining(at: now) < duration ? "Paused" : ""
    }
    func nextWake(at now: Date, presentation: HairlineTimerPresentation) -> Date? {
        guard let deadline else {
            if presentation != .hidden, let finishedAt, now < finishedAt.addingTimeInterval(30) {
                return finishedAt.addingTimeInterval(30)
            }
            return nil
        }
        if deadline <= now || presentation == .hidden { return max(now, deadline) }
        let remaining = deadline.timeIntervalSince(now)
        let quantum: TimeInterval = presentation == .expanded || remaining <= 60 ? 1 : 60
        let remainder = remaining.truncatingRemainder(dividingBy: quantum)
        let interval = remainder > 0.01 ? remainder : quantum
        return min(deadline, now.addingTimeInterval(max(0.01, interval)))
    }
}
