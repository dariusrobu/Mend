import AppKit
import SwiftUI

@MainActor
final class HairlineClockStore: ObservableObject {
    @Published private(set) var now = Date()
    private var active = false
    private var wake: Timer?
    func setActive(_ value: Bool) {
        guard active != value else { return }
        active = value
        wake?.invalidate(); wake = nil
        if active { refresh() }
    }
    private func refresh() {
        guard active else { return }
        now = Date()
        let next = Calendar.current.dateInterval(of: .minute, for: now)?.end ?? now.addingTimeInterval(60)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }
    deinit { wake?.invalidate() }
}

@MainActor
final class HairlineTimerStore: ObservableObject {
    static let shared = HairlineTimerStore(defaults: .standard)
    static let defaultsKey = "mend.timer.shared.v1"
    @Published private(set) var state = HairlineTimerState()
    @Published private(set) var remaining = 25 * 60
    @Published private(set) var compactDisplay = ""
    private let defaults: UserDefaults?
    private var hairlinePresentation: HairlineTimerPresentation = .hidden
    private var desktopVisible = false
    private var presentation: HairlineTimerPresentation { desktopVisible ? .expanded : hairlinePresentation }
    private var wake: Timer?
    var soundEnabled = false

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.defaultsKey), let saved = try? JSONDecoder().decode(HairlineTimerState.self, from: data) {
            state = saved
        } else if let data = defaults?.data(forKey: "mend.desktop.scenes.v1"), let legacy = try? JSONDecoder().decode(MendDesktopSceneDocument.self, from: data) {
            let timers = legacy.displays.keys.sorted().flatMap { legacy.displays[$0]?.widgets ?? [] }.filter { $0.kind == .timer }.map(\.timer)
            let now = Date()
            if let t = timers.first(where: { $0.isRunning(at: now) }) ?? timers.first {
                state = .migrated(minutes: t.minutes, remaining: t.remainingSeconds, deadline: t.deadline, now: now)
            }
        }
        persistState()
        updateAndSchedule()
    }
    func setPresentation(_ value: HairlineTimerPresentation) {
        guard hairlinePresentation != value else { return }
        hairlinePresentation = value
        updateAndSchedule()
    }
    func setDesktopVisible(_ value: Bool) {
        guard desktopVisible != value else { return }
        desktopVisible = value
        updateAndSchedule()
    }
    private func persistState() {
        guard let defaults, let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
    func setMinutes(_ minutes: Int) { mutate { $0.setMinutes(minutes) } }
    func start() { mutate { $0.start(at: Date()) } }
    func pause() { mutate { $0.pause(at: Date()) } }
    func reset() { mutate { $0.reset() } }
    private func mutate(_ operation: (inout HairlineTimerState) -> Void) {
        var next = state
        operation(&next)
        if next != state { state = next; persistState() }
        updateAndSchedule()
    }
    private func updateAndSchedule() {
        wake?.invalidate(); wake = nil
        let now = Date()
        var next = state
        let finished = next.reconcile(at: now)
        if next != state { state = next; persistState() }
        if finished && soundEnabled { NSSound.beep() }
        let seconds = state.remaining(at: now)
        if remaining != seconds { remaining = seconds }
        let label = state.compactLabel(at: now)
        if compactDisplay != label { compactDisplay = label }
        guard let deadline = state.nextWake(at: now, presentation: presentation) else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.updateAndSchedule() }
        }
        timer.tolerance = presentation == .expanded ? 0.02 : 0.2
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }
    var display: String { String(format: "%02d:%02d", remaining / 60, remaining % 60) }
    deinit { wake?.invalidate() }
}

