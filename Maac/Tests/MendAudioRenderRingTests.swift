import Foundation
import AudioToolbox

@main
struct MendAudioRenderRingTests {
    static func push(_ ring: MendAudioRenderRing, _ samples: [Float]) {
        var mutable = samples
        mutable.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2,
                mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress!))
            withUnsafePointer(to: &list) { ring.write($0) }
        }
    }
    static func read(_ ring: MendAudioRenderRing, frames: Int) -> ([Float], Bool) {
        var mutable = [Float](repeating: 999, count: frames * 2)
        let audible = mutable.withUnsafeMutableBytes { bytes -> Bool in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2,
                mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress!))
            return withUnsafeMutablePointer(to: &list) { ring.render($0, frameCount: frames) }
        }
        return (mutable, audible)
    }
    static func main() {
        let ring = MendAudioRenderRing(capacity: 64, prefill: 2, gain: 0.25)
        let empty = read(ring, frames: 2)
        assert(empty.0 == [0,0,0,0] && !empty.1)
        push(ring, [1,-1,0.5,-0.5])
        let quarter = read(ring, frames: 2)
        assert(quarter.0 == [0.25,-0.25,0.125,-0.125] && quarter.1)
        ring.update(0)
        push(ring, [1,1,-1,-1])
        let mute = read(ring, frames: 2)
        assert(mute.0 == [0,0,0,0] && !mute.1)
        ring.update(0.5)
        push(ring, [1,2,-1,-2])
        let half = read(ring, frames: 2)
        assert(half.0 == [0.5,1,-0.5,-1] && half.1)
        assert(ring.activity().writes == 3 && ring.activity().reads == 4)
        push(ring, [Float](repeating: 0.5, count: 1000))
        let bounded = read(ring, frames: 128)
        assert(bounded.0.count == 256 && bounded.0.suffix(128).allSatisfy{$0 == 0})
        print("Stereo ring gain, mute, no-input clearing, bounded overflow and callback activity passed")
    }
}
