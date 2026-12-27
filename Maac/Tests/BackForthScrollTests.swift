import AppKit
import ApplicationServices

@main struct BackForthScrollTests {
    static func main() {
        let defaults = BackForthScrollPreferences()
        precondition(!defaults.enabled && !defaults.hasEffect && defaults.factor == 1)

        var options = defaults
        options.enabled = true
        precondition(!options.hasEffect)
        options.speed = 2
        precondition(options.hasEffect && options.factor == 2)
        options.reverseMouse = true
        precondition(options.factor == -2)
        options.speed = .infinity
        precondition(options.factor == -1)
        options.speed = 99999
        precondition(options.factor == -3)
        options.speed = 0
        precondition(options.factor == -0.5)

        precondition(BackForthScrollMath.isDiscrete(continuous: false, phase: 0, momentum: 0, modified: false))
        precondition(!BackForthScrollMath.isDiscrete(continuous: true, phase: 0, momentum: 0, modified: false))
        precondition(!BackForthScrollMath.isDiscrete(continuous: false, phase: 1, momentum: 0, modified: false))
        precondition(!BackForthScrollMath.isDiscrete(continuous: false, phase: 0, momentum: 2, modified: false))
        precondition(!BackForthScrollMath.isDiscrete(continuous: false, phase: 0, momentum: 0, modified: true))

        let delta = BackForthWheelDelta(lines: 4, points: 40, fixed: 4.25)
        let scaled = BackForthScrollMath.scaled(delta, factor: -2, linear: false)
        precondition(scaled == BackForthWheelDelta(lines: -8, points: -80, fixed: -8.5))
        let linear = BackForthScrollMath.scaled(delta, factor: -2, linear: true)
        precondition(linear == BackForthWheelDelta(lines: -2, points: -24, fixed: -2))
        precondition(BackForthScrollMath.scaled(.zero, factor: -3, linear: true) == .zero)
        precondition(BackForthScrollMath.pixels(delta, factor: -1.5) == -60)
        precondition(BackForthScrollMath.pixels(.init(lines: -4, points: 0, fixed: 0), factor: 1) == -48)

        var buffer = BackForthSmoothBuffer()
        buffer.enqueue(vertical: 130, horizontal: -47)
        var v = 0, h = 0, frames = 0
        while !buffer.isEmpty {
            let frame = buffer.next()
            precondition(frame.vertical >= 0 && frame.horizontal <= 0)
            v += frame.vertical; h += frame.horizontal; frames += 1
        }
        precondition(v == 130 && h == -47 && frames <= BackForthSmoothBuffer.frames)
        buffer.enqueue(vertical: 99999, horizontal: -99999)
        precondition(buffer.vertical == BackForthSmoothBuffer.cap && buffer.horizontal == -BackForthSmoothBuffer.cap)
        buffer.cancel()
        precondition(buffer.isEmpty && buffer.remainingFrames == 0)
        buffer.enqueue(vertical: 60, horizontal: -20)
        buffer.enqueue(vertical: -60, horizontal: 20)
        precondition(buffer.isEmpty)

        // Exercise the real event handler using only synthetic objects, never post.
        func lineEvent() -> CGEvent {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                wheel1: 4, wheel2: -2, wheel3: 0)!
            event.location = CGPoint(x: 314, y: 159)
            return event
        }
        let offEngine = BackForthScrollEngine(preferences: defaults, observeChanges: false)
        let input = lineEvent()
        let original = input.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        precondition(offEngine.handle(input)?.takeUnretainedValue() === input)
        precondition(input.getIntegerValueField(.scrollWheelEventDeltaAxis1) == original)

        options.speed = 2
        options.mode = .system
        let engine = BackForthScrollEngine(preferences: options, observeChanges: false)
        let realWheel = lineEvent()
        let location = realWheel.location
        let originalLine = realWheel.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        precondition(engine.handle(realWheel)?.takeUnretainedValue() === realWheel)
        precondition(realWheel.location == location)
        precondition(realWheel.getIntegerValueField(.scrollWheelEventDeltaAxis1) == originalLine * -2)

        let gesture = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                              wheel1: 42, wheel2: 0, wheel3: 0)!
        let pointsBefore = gesture.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        precondition(engine.handle(gesture)?.takeUnretainedValue() === gesture)
        precondition(gesture.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == pointsBefore)
        let local = lineEvent()
        local.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(ProcessInfo.processInfo.processIdentifier))
        let localLines = local.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        precondition(engine.handle(local)?.takeUnretainedValue() === local)
        precondition(local.getIntegerValueField(.scrollWheelEventDeltaAxis1) == localLines)
        let modified = lineEvent()
        modified.flags = .maskControl
        let modifiedLine = modified.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        precondition(engine.handle(modified)?.takeUnretainedValue() === modified)
        precondition(modified.getIntegerValueField(.scrollWheelEventDeltaAxis1) == modifiedLine)

        options.mode = .smooth
        let smooth = BackForthScrollEngine(preferences: options, observeChanges: false)
        let wheel = lineEvent()
        let smoothOutput = smooth.handle(wheel)!.takeRetainedValue()
        // Immediately cancel delayed work: no event posting or real input.
        smooth.cancel()
        precondition(BackForthScrollEngine.isSynthetic(smoothOutput))
        precondition(smoothOutput.location == wheel.location)
        precondition(smoothOutput.getIntegerValueField(.scrollWheelEventIsContinuous) != 0)
        precondition(smoothOutput.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) < 0)

        print("BackForth scroll tests passed: opt-in, discrete-only, direction, linear speed, bounded smoothing and native event transforms.")
    }
}
