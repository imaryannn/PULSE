import Darwin
import Foundation

let analyzer = SpectrumAnalyzer(sampleRate:48000)!
let duration = 180
let waveform = (0..<48000).map { i in Float(0.1*sin(Double(i)*0.016) + 0.02*sin(Double(i)*0.59)) }
let start = clock()
var frames = 0
for _ in 0..<duration {
    waveform.withUnsafeBufferPointer { samples in
        analyzer.consume(samples,sensitivity:1) { frame in if !frame.isSilent { frames += 1 } }
    }
}
let cpu = Double(clock()-start)/Double(CLOCKS_PER_SEC)
print(String(format:"%d analyzed frames, %d s of PCM, %.4f CPU seconds, %.3f%% of one core at playback rate (FFT only)",frames,duration,cpu,cpu/Double(duration)*100))
