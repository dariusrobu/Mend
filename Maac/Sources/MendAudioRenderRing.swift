import Foundation
import AudioToolbox
import os.lock

/// Bounded stereo PCM bridge for the tap-only input and the playback engine.
/// Two callbacks may overlap. Try-lock rather than block either real-time thread;
/// on contention or underrun, the precleared output remains silent. No allocations occur in callbacks.
final class MendAudioRenderRing: @unchecked Sendable {
    private struct State {
        var read = 0
        var write = 0
        var count = 0
        var gain: Float
        var ready = false
        var writes: UInt64 = 0
        var reads: UInt64 = 0
    }
    private let capacity: Int
    private let prefill: Int
    private let samples: UnsafeMutablePointer<Float>
    private let lock: OSAllocatedUnfairLock<State>
    init(capacity: Int, prefill: Int, gain: Float) {
        self.capacity = max(64, capacity)
        self.prefill = min(max(1, prefill), max(64, capacity) / 2)
        samples = .allocate(capacity: self.capacity * 2)
        samples.initialize(repeating: 0, count: self.capacity * 2)
        lock = OSAllocatedUnfairLock(initialState: State(gain: gain))
    }
    deinit { samples.deinitialize(count: capacity * 2); samples.deallocate() }
    func update(_ gain: Float) { lock.withLock { $0.gain = gain } }

    func write(_ source: UnsafePointer<AudioBufferList>) {
        let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: source))
        guard input.count == 1 || input.count == 2, let first = input[0].mData else { return }
        let interleaved = input.count == 1
        guard input[0].mNumberChannels == (interleaved ? 2 : 1) else { return }
        let a = first.assumingMemoryBound(to: Float.self)
        let b: UnsafeMutablePointer<Float>
        let frames: Int
        if interleaved {
            b = a
            frames = Int(input[0].mDataByteSize) / 8
        } else {
            guard input[1].mNumberChannels == 1, let right = input[1].mData else { return }
            b = right.assumingMemoryBound(to: Float.self)
            frames = min(Int(input[0].mDataByteSize), Int(input[1].mDataByteSize)) / 4
        }
        let bounded = min(frames, capacity)
        guard bounded > 0 else { return }
        let aAddress = UInt(bitPattern: a), bAddress = UInt(bitPattern: b)
        _ = lock.withLockIfAvailable { state in
            let a = UnsafePointer<Float>(bitPattern: aAddress)!
            let b = UnsafePointer<Float>(bitPattern: bAddress)!
            let overflow = max(0, state.count + bounded - capacity)
            if overflow > 0 {
                state.read = (state.read + overflow) % capacity
                state.count -= overflow
            }
            let start = frames - bounded
            for index in start..<frames {
                let target = state.write * 2
                samples[target] = a[index * (interleaved ? 2 : 1)]
                samples[target + 1] = interleaved ? b[index * 2 + 1] : b[index]
                state.write = (state.write + 1) % capacity
            }
            state.count += bounded
            state.writes &+= 1
        }
    }

    /// Called only from the non-realtime control watchdog.
    func activity() -> (writes: UInt64, reads: UInt64) { lock.withLock { ($0.writes,$0.reads) } }

    /// Returns true if any nonzero sample was supplied. Always zeroes untouched frames.
    func render(_ destination: UnsafeMutablePointer<AudioBufferList>, frameCount: Int) -> Bool {
        let output = UnsafeMutableAudioBufferListPointer(destination)
        for buffer in output {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard output.count == 1 || output.count == 2, frameCount > 0, let first = output[0].mData else { return false }
        let interleaved = output.count == 1
        guard output[0].mNumberChannels == (interleaved ? 2 : 1) else { return false }
        let left = first.assumingMemoryBound(to: Float.self)
        let right: UnsafeMutablePointer<Float>
        let frames: Int
        if interleaved {
            right = left; frames = min(frameCount, Int(output[0].mDataByteSize) / 8)
        } else {
            guard let next = output[1].mData, output[1].mNumberChannels == 1 else { return false }
            right = next.assumingMemoryBound(to: Float.self)
            frames = min(frameCount, min(Int(output[0].mDataByteSize), Int(output[1].mDataByteSize)) / 4)
        }
        let leftAddress = UInt(bitPattern: left), rightAddress = UInt(bitPattern: right)
        return lock.withLockIfAvailable { state -> Bool in
            let left = UnsafeMutablePointer<Float>(bitPattern: leftAddress)!
            let right = UnsafeMutablePointer<Float>(bitPattern: rightAddress)!
            state.reads &+= 1
            // Start (or recover) with a small buffer. Clock drift is bounded by the fixed capacity.
            if !state.ready {
                guard state.count >= min(capacity, max(prefill, frames)) else { return false }
                state.ready = true
            }
            let readable = min(frames, state.count)
            var nonzero = false
            // If independent clocks gradually drift, remove a single frame when the queue
            // grows past double target rather than accumulate unbounded latency.
            if state.count > max(prefill * 2, frames * 2), state.count > readable {
                state.read = (state.read + 1) % capacity
                state.count -= 1
            }
            for index in 0..<readable {
                let offset = state.read * 2
                let l = samples[offset] * state.gain, r = samples[offset + 1] * state.gain
                left[index * (interleaved ? 2 : 1)] = l
                right[index * (interleaved ? 2 : 1) + (interleaved ? 1 : 0)] = r
                nonzero = nonzero || l != 0 || r != 0
                state.read = (state.read + 1) % capacity
            }
            state.count -= readable
            if readable < frames { state.ready = false }
            return nonzero
        } ?? false
    }
}
