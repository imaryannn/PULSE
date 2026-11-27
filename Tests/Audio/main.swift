// Run Tests/Audio/run.sh. The executable processes samples in memory, independent of macOS capture permission.
import AudioToolbox
import Foundation

func verify(_ condition: @autoclosure () -> Bool, _ explanation: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("FAIL: \(explanation)\n".utf8))
        exit(1)
    }
}

func bands(_ frame: AudioFrame) -> [Float] {
    [frame.subBass, frame.bass, frame.lowMids, frame.mids, frame.highMids, frame.treble]
}

func feed(_ analyzer: SpectrumAnalyzer, _ samples: [Float], gain: Float = 1) -> [AudioFrame] {
    var output = [AudioFrame]()
    samples.withUnsafeBufferPointer { buffer in
        var at = 0
        let packetSizes = [31, 480, 512, 1333, 256]
        var packet = 0
        while at < buffer.count {
            let n = min(packetSizes[packet % packetSizes.count], buffer.count - at)
            analyzer.consume(.init(rebasing: buffer[at..<at+n]), sensitivity: gain) { output.append($0) }
            at += n
            packet += 1
        }
    }
    return output
}

func tone(_ frequency: Double, rate: Double, amplitude: Double = 0.10, length: Double = 0.5) -> [Float] {
    (0..<Int(rate * length)).map { Float(amplitude * sin(Double($0) * 2 * .pi * frequency / rate)) }
}

let centers = [40.0, 117, 353, 996, 4083, 9414]
for sampleRate in [44_100.0, 48_000, 96_000, 192_000] {
    for (index, frequency) in centers.enumerated() {
        let analyzer = SpectrumAnalyzer(sampleRate: sampleRate)!
        let frames = feed(analyzer, tone(frequency, rate: sampleRate))
        let frame = frames.last!
        let values = bands(frame)
        let competitor = values.enumerated().filter { $0.offset != index }.map(\.element).max()!
        verify(values[index] > competitor * 1.3, "tone \(frequency) Hz at \(sampleRate) Hz entered the wrong band: \(values)")
        verify(!frame.isSilent && frame.energy > 0.01, "tone has no displayed energy")
        verify(frames.dropFirst(8).allSatisfy { $0.beat < 0.6 }, "steady tone repeatedly triggers beats")
        verify(values.allSatisfy { (0...1).contains($0) }, "frequency band outside unit range")
        let tail = feed(analyzer, Array(repeating: 0, count: Int(sampleRate * 1.4)))
        verify(tail.last == .silence, "audio did not settle to silence")
    }
}

let rate = 48_000.0
let kick = (0..<Int(rate * 3)).map { sample -> Float in
    let phase = Double(sample % 24_000) / rate
    return Float(0.6 * exp(-phase * 20) * sin(2 * .pi * 79 * phase))
}
let drumFrames = feed(SpectrumAnalyzer(sampleRate: rate)!, kick)
var onsets = 0
var previous: Float = 0
for frame in drumFrames {
    if frame.beat > 0.20 && previous <= 0.20 { onsets += 1 }
    previous = frame.beat
}
verify((5...6).contains(onsets), "expected five or six separated kick onsets, got \(onsets)")
verify(drumFrames.contains { $0.transient > 0.1 }, "percussive material has no transients")

let quiet = tone(960, rate: rate, amplitude: 0.015)
let low = feed(SpectrumAnalyzer(sampleRate: rate)!, quiet, gain: 0.4).last!
let high = feed(SpectrumAnalyzer(sampleRate: rate)!, quiet, gain: 1.8).last!
verify(high.mids > low.mids * 1.5, "sensitivity has no measurable effect")
let floor = feed(SpectrumAnalyzer(sampleRate: rate)!, tone(500, rate: rate, amplitude: 0.00001))
verify(floor.allSatisfy(\.isSilent), "the gain control amplified the noise floor")
verify(SpectrumAnalyzer(sampleRate: 0) == nil, "invalid tap format accepted")

let store = AudioFrameStore()
let worker = AudioWorker(rate: rate, store: store)!
var increment = tone(120, rate: rate, length: 0.15)
increment.withUnsafeMutableBufferPointer { pcm in
    for offset in stride(from: 0, to: pcm.count, by: 240) {
        let frames = min(pcm.count - offset, 240)
        var input = AudioBufferList(mNumberBuffers: 1,
                                    mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4),
                                                          mData: UnsafeMutableRawPointer(pcm.baseAddress! + offset)))
        worker.receive(&input)
        Thread.sleep(forTimeInterval: 0.001)
    }
}
Thread.sleep(forTimeInterval: 0.02)
let latest = store.read()
verify(!latest.isSilent && latest.bass > latest.treble, "asynchronous capture handoff lost the tone")
worker.finish()
Thread.sleep(forTimeInterval: 0.65)
verify(store.read().isSilent, "stale callback data remained active")
print("PASS • 24 band/rate combinations, irregular packet sizes, silence, gain, six kick onsets, transients and callback handoff.")
