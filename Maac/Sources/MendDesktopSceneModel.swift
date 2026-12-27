import Foundation
import CoreGraphics

enum MendDesktopWidgetKind: String, Codable, CaseIterable, Identifiable {
    case clock, calendar, nextEvent, nowPlaying, batteries, weather
    case reminders, note, timer, pomodoro, countdown, quickLaunch, pinnedItems, storage, compass, systemGlance, photoFrame, life
    static var availableKinds: [Self] { allCases.filter { $0 != .pinnedItems } }

    var id: String { rawValue }
    var title: String {
        switch self {
        case .clock: "Clock"
        case .calendar: "Calendar"
        case .nextEvent: "Next Event"
        case .nowPlaying: "Now Playing"
        case .batteries: "Batteries"
        case .weather: "Weather"
        case .reminders: "Reminders"
        case .note: "Quick Note"
        case .timer: "Timer"
        case .pomodoro: "Pomodoro"
        case .countdown: "Countdown"
        case .quickLaunch: "Quick Launch"
        case .pinnedItems: "Pinned Items"
        case .storage: "Storage"
        case .compass: "Compass"
        case .systemGlance: "System Glance"
        case .photoFrame: "Photo Frame"
        case .life: "Life"
        }
    }
    var symbol: String {
        switch self {
        case .clock: "clock"
        case .calendar: "calendar"
        case .nextEvent: "calendar.badge.clock"
        case .nowPlaying: "music.note"
        case .batteries: "battery.75percent"
        case .weather: "cloud.sun"
        case .reminders: "checklist"
        case .note: "note.text"
        case .timer: "timer"
        case .pomodoro: "hourglass"
        case .countdown: "calendar.badge.clock"
        case .quickLaunch: "app.dashed"
        case .pinnedItems: "pin"
        case .storage: "internaldrive"
        case .compass: "safari"
        case .systemGlance: "gauge.with.dots.needle.67percent"
        case .photoFrame: "photo"
        case .life: "square.grid.3x3.fill"
        }
    }
    var preferredSize: CGSize {
        switch self {
        case .clock: CGSize(width: 450, height: 145)
        case .calendar: CGSize(width: 290, height: 270)
        case .nextEvent: CGSize(width: 290, height: 112)
        case .nowPlaying: CGSize(width: 420, height: 154)
        case .batteries: CGSize(width: 280, height: 130)
        case .weather: CGSize(width: 280, height: 145)
        case .reminders, .note: CGSize(width: 320, height: 245)
        case .timer, .pomodoro, .countdown: CGSize(width: 275, height: 155)
        case .quickLaunch, .pinnedItems: CGSize(width: 320, height: 195)
        case .storage, .systemGlance: CGSize(width: 295, height: 145)
        case .compass: CGSize(width: 190, height: 190)
        case .photoFrame: CGSize(width: 320, height: 225)
        case .life: CGSize(width: 370, height: 225)
        }
    }
    var interactive: Bool {
        switch self {
        case .reminders, .note, .timer, .pomodoro, .nowPlaying, .quickLaunch, .pinnedItems, .weather, .nextEvent, .calendar: true
        default: false
        }
    }
}

enum MendDesktopSurface: String, Codable, CaseIterable, Identifiable {
    case glass, transparent, solid, cardless
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
enum MendDesktopFont: String, Codable, CaseIterable, Identifiable {
    case system, rounded, serif, monospaced
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
struct MendDesktopRGBA: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    static let white = Self(red: 1, green: 1, blue: 1)
    static let ink = Self(red: 0.09, green: 0.11, blue: 0.16)
    static let blue = Self(red: 0.20, green: 0.46, blue: 0.95)
    mutating func normalize() {
        func component(_ x: Double) -> Double { x.isFinite ? min(1, max(0, x)) : 0 }
        red = component(red); green = component(green); blue = component(blue)
    }
}
struct MendDesktopAppearance: Codable, Equatable {
    var surface: MendDesktopSurface = .glass
    var font: MendDesktopFont = .system
    var text = MendDesktopRGBA.white
    var background = MendDesktopRGBA.ink
    var opacity = 0.78
    static let legacy = Self(surface: .cardless, opacity: 1)
    mutating func normalize() {
        text.normalize(); background.normalize()
        opacity = opacity.isFinite ? min(1, max(0.08, opacity)) : 0.78
    }
}

/// Normalized, top-left rectangle in the display's usable area. Size and
/// placement survive monitor reordering, resolution changes and reconnect.
struct MendDesktopRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    static let minimum = 0.07

    static func from(frame: CGRect, visible: CGRect) -> Self {
        guard visible.width > 0, visible.height > 0 else { return Self(x: 0.1, y: 0.1, width: 0.25, height: 0.2) }
        return Self(x: (frame.minX - visible.minX) / visible.width,
                    y: (visible.maxY - frame.maxY) / visible.height,
                    width: frame.width / visible.width,
                    height: frame.height / visible.height).normalized()
    }
    func frame(in visible: CGRect) -> CGRect {
        let n = normalized()
        return CGRect(x: visible.minX + n.x * visible.width,
                      y: visible.maxY - (n.y + n.height) * visible.height,
                      width: n.width * visible.width, height: n.height * visible.height)
    }
    func normalized(snap: Bool = false) -> Self {
        func finite(_ x: Double, _ fallback: Double) -> Double { x.isFinite ? x : fallback }
        func grid(_ value: Double) -> Double { snap ? (value / 0.025).rounded() * 0.025 : value }
        let w = min(1, max(Self.minimum, grid(finite(width, 0.25))))
        let h = min(1, max(Self.minimum, grid(finite(height, 0.2))))
        return Self(x: min(1-w, max(0, grid(finite(x, 0.1)))),
                    y: min(1-h, max(0, grid(finite(y, 0.1)))), width: w, height: h)
    }
    static func proposed(kind: MendDesktopWidgetKind, displaySize: CGSize, center: CGPoint) -> Self {
        let w = min(0.75, max(minimum, kind.preferredSize.width / max(1, displaySize.width)))
        let h = min(0.75, max(minimum, kind.preferredSize.height / max(1, displaySize.height)))
        return Self(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h).normalized()
    }
}

struct MendDesktopReference: Codable, Identifiable, Equatable {
    var path: String
    var id: String { path }
    var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
}

/// Deadline arithmetic, no polling or persistence writes just to measure time.
struct MendDesktopTimerState: Codable, Equatable {
    var minutes = 25
    var remainingSeconds: Double = 25 * 60
    var deadline: Date?
    var breakPhase = false
    var running: Bool { deadline != nil }
    func remaining(at now: Date) -> Int {
        let seconds = deadline.map { $0.timeIntervalSince(now) } ?? remainingSeconds
        return seconds.isFinite ? Int(max(0, min(180 * 60, ceil(seconds)))) : 0
    }
    func isRunning(at now: Date) -> Bool { running && remaining(at: now) > 0 }
    mutating func setMinutes(_ amount: Int) {
        minutes = min(180, max(1, amount)); remainingSeconds = Double(minutes * 60); deadline = nil
    }
    mutating func adjustMinutes(by delta: Int, at now: Date) {
        guard !isRunning(at: now) else { return }
        setMinutes(minutes + min(180, max(-180, delta)))
    }
    mutating func start(at now: Date) {
        let seconds = remaining(at: now)
        deadline = now.addingTimeInterval(Double(seconds > 0 ? seconds : minutes * 60))
    }
    mutating func pause(at now: Date) {
        remainingSeconds = Double(remaining(at: now)); deadline = nil
    }
    mutating func reset() { deadline = nil; remainingSeconds = Double(minutes * 60) }
    mutating func setBreak(_ value: Bool) { breakPhase = value; setMinutes(value ? 5 : 25) }
    mutating func normalize() {
        minutes = min(180, max(1, minutes))
        remainingSeconds = remainingSeconds.isFinite ? min(180 * 60, max(0, remainingSeconds)) : Double(minutes * 60)
    }
}

enum MendDesktopLifeMode: String, Codable, CaseIterable, Identifiable {
    case grid, countdown
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}
enum MendDesktopLifeUnit: String, Codable, CaseIterable, Identifiable {
    case years, months, weeks, days
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// A civil Gregorian birthday, not an absolute-time instant. The selected
/// date remains the same if the Mac subsequently changes its time zone.
struct MendDesktopLifeDate: Codable, Equatable {
    var year: Int
    var month: Int
    var day: Int
    static func calendar(timeZone: TimeZone = .autoupdatingCurrent) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
    init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }
    init(_ date: Date, calendar: Calendar = Self.calendar()) {
        let c = calendar.dateComponents([.year,.month,.day], from: date)
        year = c.year ?? 0; month = c.month ?? 0; day = c.day ?? 0
    }
    func date(in calendar: Calendar) -> Date? {
        guard (1800...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let dayStart = calendar.startOfDay(for: date)
        guard Self(dayStart, calendar: calendar) == self else { return nil }
        return dayStart
    }
}

struct MendDesktopLifeOptions: Codable, Equatable {
    static let targetRange = 1...130
    var birthday: MendDesktopLifeDate?
    var targetYears = 80
    var mode: MendDesktopLifeMode = .grid
    var unit: MendDesktopLifeUnit = .weeks
    mutating func normalize() {
        targetYears = min(Self.targetRange.upperBound, max(Self.targetRange.lowerBound, targetYears))
    }
}

/// Pure calendar accounting. The target is a user-selected scenario, not
/// a predicted lifespan or a medically derived date. Whole-day counts are
/// DST-safe and leap days are included. Grid cells are deliberately bounded.
struct MendDesktopLifeProgress: Equatable {
    static let maximumCells = 420
    let unit: MendDesktopLifeUnit
    let totalDays: Int
    let elapsedDays: Int
    let totalUnits: Int
    let remainingUnits: Int
    let elapsedBucketProgress: Double
    let unitsPerCell: Int
    let cellCount: Int
    var remainingDays: Int { totalDays - elapsedDays }
    var percentElapsed: Double { totalDays > 0 ? 100 * Double(elapsedDays) / Double(totalDays) : 0 }
    var targetReached: Bool { remainingDays == 0 }

    /// The last aggregated cell can represent fewer units than the others.
    func fillFraction(at cell: Int) -> Double {
        guard cell >= 0, cell < cellCount else { return 0 }
        let start = cell * unitsPerCell
        let capacity = min(unitsPerCell, totalUnits - start)
        guard capacity > 0 else { return 0 }
        return min(1, max(0, (elapsedBucketProgress - Double(start)) / Double(capacity)))
    }

    static func nextDay(after date: Date, calendar: Calendar = MendDesktopLifeDate.calendar()) -> Date {
        calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date.addingTimeInterval(86_400)
    }

    static func calculate(_ options: MendDesktopLifeOptions, now: Date = Date(),
                          calendar: Calendar = MendDesktopLifeDate.calendar()) -> Self? {
        var options = options; options.normalize()
        let today = calendar.startOfDay(for: now)
        guard let start = options.birthday?.date(in: calendar), start <= today,
              let target = calendar.date(byAdding: .year, value: options.targetYears, to: start) else { return nil }
        let end = calendar.startOfDay(for: target)
        let current = min(end, today)
        let days = calendar.dateComponents([.day], from: start, to: end).day ?? 0
        guard days > 0 else { return nil }
        let elapsed = min(days, max(0, calendar.dateComponents([.day], from: start, to: current).day ?? 0))
        let remainingDays = days - elapsed
        // Count anchored year/month buckets by birthday anniversaries. The
        // small adjustment also handles Feb-29 in non-leap target years.
        func anchoredProgress(_ component: Calendar.Component, total: Int) -> Double {
            if current >= end { return Double(total) }
            var completed = min(total-1, max(0, calendar.dateComponents([component], from: start, to: current).value(for: component) ?? 0))
            func boundary(_ count: Int) -> Date { calendar.date(byAdding: component, value: count, to: start) ?? start }
            while completed > 0 && boundary(completed) > current { completed -= 1 }
            while completed < total-1 && boundary(completed+1) <= current { completed += 1 }
            let left = boundary(completed), right = min(end, boundary(completed+1))
            let span = max(1, calendar.dateComponents([.day], from: left, to: right).day ?? 1)
            let partial = max(0, calendar.dateComponents([.day], from: left, to: current).day ?? 0)
            return min(Double(total), Double(completed) + min(1, Double(partial)/Double(span)))
        }

        let total: Int, filled: Double
        switch options.unit {
        case .years:
            total = options.targetYears
            filled = anchoredProgress(.year, total: total)
        case .months:
            total = options.targetYears*12
            filled = anchoredProgress(.month, total: total)
        case .weeks:
            total = (days+6)/7
            if elapsed >= days { filled = Double(total) }
            else {
                let whole = elapsed/7
                let partialLength = min(7,days-whole*7)
                filled = Double(whole) + Double(elapsed%7)/Double(max(1,partialLength))
            }
        case .days:
            total = days; filled = Double(elapsed)
        }
        // Remaining periods include any current partial period and a
        // partial final week. This keeps grid and countdown consistent:
        // completed period buckets + remaining buckets == total buckets.
        let remaining = remainingDays == 0 ? 0 : total - Int(floor(filled + 1e-8))
        let perCell = max(1,(total + maximumCells-1)/maximumCells)
        let count = (total+perCell-1)/perCell
        return Self(unit: options.unit, totalDays: days, elapsedDays: elapsed,
                    totalUnits: total, remainingUnits: min(total,max(0,remaining)), elapsedBucketProgress: filled,
                    unitsPerCell: perCell, cellCount: count)
    }
}

enum MendDesktopClockStyle: String, Codable, CaseIterable, Identifiable {
    case digital, analog
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct MendDesktopWidget: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: MendDesktopWidgetKind
    var rect: MendDesktopRect
    var appearance = MendDesktopAppearance()
    var label = ""
    var note = ""
    var timer = MendDesktopTimerState()
    var countdown = Date().addingTimeInterval(24 * 3600)
    var references: [MendDesktopReference] = []
    var compassAngle = 0
    var stackID: UUID?
    // Optional for automatic decodeIfPresent compatibility with every older
    // Desktop scene. Only a Life widget stores this local configuration.
    var life: MendDesktopLifeOptions?
    var clockStyle: MendDesktopClockStyle?
    var positionLocked: Bool?
    var isPositionLocked: Bool { positionLocked ?? false }
    var effectiveClockStyle: MendDesktopClockStyle { clockStyle ?? .digital }
    mutating func normalize() {
        // Preserve the saved UUID, layout, appearance and references from older builds.
        if kind == .pinnedItems { kind = .quickLaunch }
        rect = rect.normalized(); appearance.normalize(); timer.normalize(); life?.normalize()
        label = String(label.prefix(120)); note = String(note.prefix(20_000))
        compassAngle = min(359, max(0, compassAngle))
        var paths = Set<String>()
        references = Array(references.filter { $0.path.hasPrefix("/") && paths.insert($0.path).inserted }.prefix(32))
    }
}

struct MendDesktopDisplayScene: Codable, Equatable {
    var name: String
    var width: Double
    var height: Double
    var widgets: [MendDesktopWidget] = []
    var grid = false
    var snap = false
    var activeStackWidgets: [UUID: UUID] = [:]
    /// New widgets use a display default only after explicit user selection.
    var defaultAppearance: MendDesktopAppearance?
    var size: CGSize { CGSize(width: width > 1 ? width : 1440, height: height > 1 ? height : 900) }
    var visibleWidgets: [MendDesktopWidget] {
        // Resolve fallback stack members once, not once per widget.
        var active = activeStackWidgets
        for widget in widgets {
            if let stack = widget.stackID, active[stack] == nil { active[stack] = widget.id }
        }
        return widgets.filter { widget in
            guard let stack = widget.stackID else { return true }
            return widget.id == active[stack]
        }
    }
    func stackMembers(of widget: MendDesktopWidget) -> [MendDesktopWidget] {
        guard let stack = widget.stackID else { return [widget] }
        return widgets.filter { $0.stackID == stack }
    }
    mutating func normalize() {
        defaultAppearance?.normalize()
        var ids = Set<UUID>()
        widgets = Array(widgets.filter { ids.insert($0.id).inserted }.prefix(80))
        for index in widgets.indices { widgets[index].normalize() }
        var groups: [UUID: [Int]] = [:]
        for index in widgets.indices {
            if let stack = widgets[index].stackID { groups[stack, default: []].append(index) }
        }
        activeStackWidgets = activeStackWidgets.filter { groups[$0.key] != nil }
        for (stack, members) in groups {
            if members.count < 2 {
                widgets[members[0]].stackID = nil
                activeStackWidgets.removeValue(forKey: stack)
            } else {
                let active = members.first(where: { widgets[$0].id == activeStackWidgets[stack] }) ?? members[0]
                activeStackWidgets[stack] = widgets[active].id
                let rect = widgets[active].rect
                for index in members { widgets[index].rect = rect }
            }
        }
    }
    mutating func add(_ kind: MendDesktopWidgetKind, at center: CGPoint) -> UUID {
        let proposed = MendDesktopRect.proposed(kind: kind, displaySize: size, center: center).normalized(snap: snap)
        var widget = MendDesktopWidget(kind: kind, rect: proposed)
        if let defaultAppearance { widget.appearance = defaultAppearance }
        if kind == .timer { widget.timer.setMinutes(5) }
        if kind == .note { widget.label = "Note" }
        if kind == .countdown { widget.label = "Countdown" }
        if kind == .life { widget.life = MendDesktopLifeOptions() }
        guard widgets.count < 80 else { return widget.id }
        widgets.append(widget)
        return widget.id
    }
    func canMove(_ widget: MendDesktopWidget) -> Bool {
        !stackMembers(of: widget).contains(where: \.isPositionLocked)
    }
    mutating func useAppearance(_ appearance: MendDesktopAppearance, applyToExisting: Bool) {
        defaultAppearance = appearance
        if applyToExisting {
            for index in widgets.indices { widgets[index].appearance = appearance }
        }
        normalize()
    }
    func adjustedRect(_ id: UUID, _ rect: MendDesktopRect) -> MendDesktopRect {
        guard let widget = widgets.first(where: { $0.id == id }) else { return rect.normalized(snap: snap) }
        guard canMove(widget) else { return widget.rect }
        let members = stackMembers(of: widget)
        let minimumWidth = members.map { $0.kind.preferredSize.width * 0.58 / max(1,size.width) }.max() ?? 0
        let minimumHeight = members.map { $0.kind.preferredSize.height * 0.58 / max(1,size.height) }.max() ?? 0
        var next = rect
        next.width = max(next.width, minimumWidth)
        next.height = max(next.height, minimumHeight)
        return next.normalized(snap: snap)
    }
    func freeCenter(for kind: MendDesktopWidgetKind) -> CGPoint {
        let visible = visibleWidgets
        for y in [0.20,0.50,0.80] {
            for x in [0.20,0.50,0.80] {
                let center = CGPoint(x:x,y:y)
                let candidate = MendDesktopRect.proposed(kind:kind,displaySize:size,center:center)
                let overlaps = visible.contains { item in
                    let r = item.rect
                    return candidate.x < r.x+r.width && candidate.x+candidate.width > r.x &&
                        candidate.y < r.y+r.height && candidate.y+candidate.height > r.y
                }
                if !overlaps { return center }
            }
        }
        let offset = Double(widgets.count % 5) * 0.03
        return CGPoint(x:0.5+offset,y:0.5+offset)
    }
    mutating func setRect(_ id: UUID, _ rect: MendDesktopRect) {
        guard let index = widgets.firstIndex(where: { $0.id == id }), canMove(widgets[index]) else { return }
        let normalized = adjustedRect(id, rect)
        let stackID = widgets[index].stackID
        widgets[index].rect = normalized
        if let stackID { for i in widgets.indices where widgets[i].stackID == stackID { widgets[i].rect = normalized } }
    }
    mutating func remove(_ id: UUID) { widgets.removeAll { $0.id == id }; normalize() }
    mutating func stack(_ id: UUID, with target: UUID) {
        guard id != target, let index = widgets.firstIndex(where: { $0.id == id }),
              let targetIndex = widgets.firstIndex(where: { $0.id == target }),
              canMove(widgets[index]), canMove(widgets[targetIndex]) else { return }
        let group = widgets[targetIndex].stackID ?? UUID()
        let rect = widgets[targetIndex].rect
        widgets[index].stackID = group; widgets[index].rect = rect
        widgets[targetIndex].stackID = group
        activeStackWidgets[group] = id
        normalize()
    }
    mutating func unstack(_ id: UUID) {
        guard let index = widgets.firstIndex(where: { $0.id == id }), canMove(widgets[index]) else { return }
        widgets[index].stackID = nil
        var rect = widgets[index].rect
        rect.x += 0.035; rect.y += 0.035
        widgets[index].rect = rect.normalized(snap: snap); normalize()
    }
    mutating func selectStack(_ id: UUID, direction: Int = 1) {
        guard let widget = widgets.first(where: { $0.id == id }), let stack = widget.stackID else { return }
        let members = stackMembers(of: widget)
        guard let index = members.firstIndex(where: { $0.id == id }), members.count > 1 else { return }
        activeStackWidgets[stack] = members[(index + max(0, members.count + direction)) % members.count].id
    }
}

/// A separate synchronized template preserves every independent monitor
/// layout, including disconnected displays, when mirroring is toggled off.
struct MendDesktopWidgetDemand: Equatable {
    var kinds: Set<MendDesktopWidgetKind> = []
    var lateralStorage = false
    var storage: Bool { kinds.contains(.storage) || lateralStorage }
    var calendar: Bool { kinds.contains(.calendar) }
    var nextEvent: Bool { kinds.contains(.nextEvent) }
    var agenda: Bool { calendar || nextEvent }
    var reminders: Bool { kinds.contains(.reminders) }
    var weather: Bool { kinds.contains(.weather) }
    var needsActivationObserver: Bool { agenda || reminders || weather }
    func contains(_ kind: MendDesktopWidgetKind) -> Bool { kinds.contains(kind) }
    func changed(_ kind: MendDesktopWidgetKind, from old: Self) -> Bool {
        contains(kind) != old.contains(kind)
    }
}

enum MendDesktopRefreshSchedule {
    static func nextAgendaDelay(now: Date, lastRefresh: Date, nextEnd: Date?,
                                fallback: TimeInterval = 300) -> TimeInterval {
        let safeFallback = max(1, fallback)
        let age = now.timeIntervalSince(lastRefresh)
        let fallbackDelay = age < 0 || age >= safeFallback ? 1 : safeFallback - age
        let eventDelay = nextEnd.map { max(1, $0.timeIntervalSince(now)) } ?? fallbackDelay
        return max(1, min(fallbackDelay, eventDelay))
    }
}
/// Rendered percentages are deliberately normalized before a desktop glance
/// observer sees them; sub-percent sensor noise and unrelated metrics do not
/// invalidate a widget hosting view.
struct MendDesktopGlanceReading: Equatable {
    let cpu: Int?
    let ram: Int?
    let gpu: Int?
    init(cpu: Double?, ram: Double?, gpu: Double?) {
        func rounded(_ value: Double?) -> Int? {
            guard let value, value.isFinite else { return nil }
            return Int(min(100, max(0, value)).rounded())
        }
        self.cpu = rounded(cpu); self.ram = rounded(ram); self.gpu = rounded(gpu)
    }
}

struct MendDesktopSharedScene: Codable, Equatable {
    var enabled: Bool
    var template: MendDesktopDisplayScene
}
/// The mirrored widget's model UUID is deliberately shared; its actual window
/// must have a distinct key on every display.
struct MendDesktopPanelKey: Hashable {
    let displayID: String
    let widgetID: UUID
}

struct MendDesktopSceneDocument: Codable, Equatable {
    var version = 1
    var displays: [String: MendDesktopDisplayScene] = [:]
    var sharedLayout: MendDesktopSharedScene?
    var mirrorsWidgets: Bool { sharedLayout?.enabled == true }

    func scene(for id: String) -> MendDesktopDisplayScene? {
        guard let local = displays[id] else { return nil }
        guard let sharedLayout, sharedLayout.enabled else { return local }
        var projected = sharedLayout.template
        projected.name = local.name
        projected.width = local.width
        projected.height = local.height
        return projected
    }
    mutating func setMirrorsWidgets(_ enabled: Bool, sourceID: String) {
        if enabled {
            if sharedLayout != nil { sharedLayout?.enabled = true }
            else if let source = displays[sourceID] { sharedLayout = MendDesktopSharedScene(enabled: true, template: source) }
        } else { sharedLayout?.enabled = false }
    }
    /// Explicit copy only; the user can choose another monitor as the seed to
    /// replace an old shared template without changing that monitor's layout.
    mutating func reseedSharedLayout(from id: String) {
        guard let local = displays[id] else { return }
        sharedLayout = MendDesktopSharedScene(enabled: true, template: local)
    }
    mutating func updateScene(_ scene: MendDesktopDisplayScene, for id: String) {
        guard displays[id] != nil else { return }
        if mirrorsWidgets, var shared = sharedLayout {
            var template = scene
            template.name = shared.template.name
            template.width = shared.template.width
            template.height = shared.template.height
            shared.template = template
            sharedLayout = shared
        } else {
            displays[id] = scene
        }
    }
    mutating func normalize() {
        for key in Array(displays.keys) { displays[key]?.normalize() }
        sharedLayout?.template.normalize()
    }
    mutating func connect(id: String, name: String, size: CGSize, legacy: [MendDesktopWidget] = []) {
        if var scene = displays[id] {
            scene.name = name; scene.width = size.width; scene.height = size.height
            displays[id] = scene
        } else {
            displays[id] = MendDesktopDisplayScene(name: name, width: size.width, height: size.height, widgets: legacy)
        }
    }
}
