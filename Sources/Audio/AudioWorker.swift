import AudioToolbox
import Foundation

/// The HAL callback copies PCM into bounded storage. It never waits for the analyser or the UI.
final class AudioWorker {
    private let queue = DispatchQueue(label: "app.pulse.spectrum", qos: .userInitiated)
    private let signal: DispatchSourceUserDataAdd
    private let lock = NSLock()
    private let ring: UnsafeMutablePointer<Float>
    private let capacity: Int
    private var readIndex = 0
    private var writeIndex = 0
    private var available = 0
    private let analyzer: SpectrumAnalyzer
    private let store: AudioFrameStore
    private let scratch: UnsafeMutablePointer<Float>
    private let batch: Int

    init?(rate: Double, store: AudioFrameStore) {
        guard let analyzer = SpectrumAnalyzer(sampleRate: rate) else { return nil }
        self.analyzer = analyzer
        self.store = store
        self.capacity = analyzer.hop * 8
        self.batch = analyzer.hop * 2
        self.ring = .allocate(capacity: capacity)
        self.scratch = .allocate(capacity: batch)
        self.signal = DispatchSource.makeUserDataAddSource(queue: queue)
        signal.setEventHandler { [weak self] in self?.drain() }
        signal.resume()
    }

    deinit {
        signal.cancel()
        ring.deallocate()
        scratch.deallocate()
    }

    /// The private aggregate has a single mono tap and no physical input streams.
    func receive(_ data: UnsafePointer<AudioBufferList>) {
        let buffer = data.pointee.mBuffers
        guard data.pointee.mNumberBuffers > 0, let address = buffer.mData,
              buffer.mNumberChannels == 1 else { return }
        let total = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
        guard total > 0, lock.try() else { return }
        let frames = min(total, capacity)
        let source = address.assumingMemoryBound(to: Float.self) + (total - frames)
        // Keep latency bounded when macOS suspends our worker for several callbacks.
        let dropped = max(0, available + frames - capacity)
        if dropped > 0 {
            readIndex = (readIndex + dropped) % capacity
            available -= dropped
        }
        let first = min(frames, capacity - writeIndex)
        (ring + writeIndex).update(from: source, count: first)
        if first < frames { ring.update(from: source + first, count: frames - first) }
        writeIndex = (writeIndex + frames) % capacity
        available += frames
        let ready = available >= analyzer.hop
        lock.unlock()
        if ready { signal.add(data: 1) }
    }

    /// Called after stopping and removing the HAL callback.
    func finish() {
        signal.cancel()
        queue.sync {}
    }

    private func drain() {
        while true {
            let copied = lock.withLock { () -> Int in
                let n = min(available, batch)
                guard n > 0 else { return 0 }
                let first = min(n, capacity - readIndex)
                scratch.update(from: ring + readIndex, count: first)
                if n > first { (scratch + first).update(from: ring, count: n - first) }
                readIndex = (readIndex + n) % capacity
                available -= n
                return n
            }
            guard copied > 0 else { return }
            analyzer.consume(.init(start: scratch, count: copied), sensitivity: store.sensitivity, publish: store.publish)
        }
    }
}
