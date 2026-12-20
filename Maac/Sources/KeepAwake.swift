import AppKit
import IOKit.pwr_mgt

@MainActor
final class KeepAwakeController: NSObject {
    var onChange: (() -> Void)?

    private var assertion: IOPMAssertionID = 0
    private var deadline: Date?
    private var timer: Timer?
    private(set) var errorMessage: String?

    var isActive: Bool { assertion != 0 }

    var status: String {
        guard isActive else { return errorMessage ?? "Off" }
        guard let deadline else { return "On until stopped" }
        let remaining = max(0, Int(ceil(deadline.timeIntervalSinceNow / 60)))
        return "On · \(remaining) min remaining"
    }

    func start(minutes: Int?) {
        stop()
        var newAssertion: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Mend Keep Awake session" as CFString,
            &newAssertion
        )
        guard result == kIOReturnSuccess, newAssertion != 0 else {
            errorMessage = "Could not keep Mac awake"
            onChange?()
            return
        }
        assertion = newAssertion
        deadline = minutes.map { Date().addingTimeInterval(TimeInterval($0) * 60) }
        errorMessage = nil
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        onChange?()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
        deadline = nil
        errorMessage = nil
        onChange?()
    }

    private func tick() {
        if let deadline, Date() >= deadline { stop() }
        else { onChange?() }
    }
}
