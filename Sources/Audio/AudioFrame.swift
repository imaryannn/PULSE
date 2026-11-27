import Foundation

/// Unit-scale features from the same analysis window. Beat and transient are decaying onset envelopes.
struct AudioFrame: Equatable {
    var subBass: Float = 0
    var bass: Float = 0
    var lowMids: Float = 0
    var mids: Float = 0
    var highMids: Float = 0
    var treble: Float = 0
    var energy: Float = 0
    var beat: Float = 0
    var transient: Float = 0
    var isSilent = true

    static let silence = AudioFrame()

    func attenuated(by scale: Float) -> AudioFrame {
        guard scale > 0.004 else { return .silence }
        var frame = self
        frame.subBass *= scale
        frame.bass *= scale
        frame.lowMids *= scale
        frame.mids *= scale
        frame.highMids *= scale
        frame.treble *= scale
        frame.energy *= scale
        frame.beat *= scale
        frame.transient *= scale
        frame.isSilent = isSilent || frame.energy < 0.004
        return frame
    }
}

/// The audio worker writes snapshots. Display links read them without scheduling work on the main thread.
final class AudioFrameStore {
    private let lock = NSLock()
    private var frame = AudioFrame.silence
    private var updatedAt: UInt64 = 0
    private var gain: Float = 1

    var sensitivity: Float {
        get { lock.withLock { gain } }
        set { lock.withLock { gain = newValue.isFinite ? min(3, max(0.25, newValue)) : 1 } }
    }

    func publish(_ next: AudioFrame) {
        lock.withLock {
            frame = next
            updatedAt = DispatchTime.now().uptimeNanoseconds
        }
    }

    func read() -> AudioFrame {
        let (latest, stamp) = lock.withLock { (frame, updatedAt) }
        guard !latest.isSilent else { return .silence }
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = Float(now - stamp) / 1_000_000_000
        // Some output devices stop delivering callbacks entirely between tracks.
        guard elapsed > 0.08 else { return latest }
        return latest.attenuated(by: expf(-12 * (elapsed - 0.08)))
    }
}
