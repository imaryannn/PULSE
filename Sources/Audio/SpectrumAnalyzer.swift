import Accelerate
import Foundation

/// Streaming Hann-windowed FFT. Analysis and all scratch storage are confined to one serial queue.
final class SpectrumAnalyzer {
    let hop: Int
    let count: Int
    private let logSize: vDSP_Length
    private let setup: FFTSetup
    private let bins: [Range<Int>]
    private var samples: [Float]
    private var filled = 0
    private var window: [Float]
    private var tapered: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var power: [Float]
    private var lastLevels = [Float](repeating: 0, count: 6)
    private var smoothed = [Float](repeating: 0, count: 6)
    private var levels = [Float](repeating: 0, count: 6)
    private var reference: Float = 0.07
    private var smoothedEnergy: Float = 0
    private var fluxAverage: Float = 0.02
    private var fluxDeviation: Float = 0.015
    private var lowFluxAverage: Float = 0.025
    private var beat: Float = 0
    private var transient: Float = 0
    private var sinceBeat: Float = 1
    private let dt: Float

    init?(sampleRate: Double) {
        guard sampleRate.isFinite, (8_000...384_000).contains(sampleRate) else { return nil }
        // Keep comparable frequency resolution and latency across output sample rates.
        let exponent = max(10, min(14, Int(round(log2(sampleRate * 0.045)))))
        let size = 1 << exponent
        let fftLog = vDSP_Length(exponent)
        guard let fft = vDSP_create_fftsetup(fftLog, FFTRadix(kFFTRadix2)) else { return nil }
        count = size
        hop = max(1, min(size / 2, Int(sampleRate / 60)))
        dt = Float(Double(hop) / sampleRate)
        logSize = fftLog
        setup = fft
        let limits = [20.0, 65, 210, 520, 2_000, 6_000, 20_000].map {
            max(1, min(size / 2, Int(ceil($0 * Double(size) / sampleRate))))
        }
        bins = (0..<6).map { limits[$0]..<limits[$0 + 1] }
        samples = .init(repeating: 0, count: size)
        window = .init(repeating: 0, count: size)
        tapered = .init(repeating: 0, count: size)
        real = .init(repeating: 0, count: size / 2)
        imag = .init(repeating: 0, count: size / 2)
        power = .init(repeating: 0, count: size / 2)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_DENORM))
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    func consume(_ input: UnsafeBufferPointer<Float>, sensitivity: Float, publish: (AudioFrame) -> Void) {
        guard let start = input.baseAddress else { return }
        var offset = 0
        while offset < input.count {
            let amount = min(count - filled, input.count - offset)
            samples.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress!.advanced(by: filled).update(from: start.advanced(by: offset), count: amount)
            }
            filled += amount
            offset += amount
            guard filled == count else { continue }
            publish(analyze(sensitivity: sensitivity))
            let overlap = count - hop
            samples.withUnsafeMutableBytes { bytes in
                let base = bytes.baseAddress!
                memmove(base, base + hop * MemoryLayout<Float>.stride, overlap * MemoryLayout<Float>.stride)
            }
            filled = overlap
        }
    }

    private func analyze(sensitivity: Float) -> AudioFrame {
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(count))
        let audible = rms.isFinite && rms > 0.00022
        sinceBeat += dt
        beat *= expf(-dt / 0.14)
        transient *= expf(-dt / 0.075)
        if audible {
            // A soft gate precedes AGC so a quiet floor never expands into full-strength motion.
            let gate = min(1, (rms - 0.00022) / 0.0011)
            reference += (rms - reference) * (1 - expf(-dt / (rms > reference ? 0.45 : 3.2)))
            let gain = min(7, 0.23 / max(0.033, reference)) * sensitivity * gate
            spectrum()
            var totalFlux: Float = 0
            var lowFlux: Float = 0
            for i in 0..<6 {
                var bandPower: Float = 0
                let range = bins[i]
                if !range.isEmpty {
                    power.withUnsafeBufferPointer { buffer in
                        vDSP_sve(buffer.baseAddress! + range.lowerBound, 1, &bandPower, vDSP_Length(range.count))
                    }
                }
                // vDSP's packed real transform has a factor of two. The Hann window has mean-square 3/8.
                let magnitude = sqrtf(max(0, bandPower)) * (1.1547 / Float(count))
                let level = 1 - expf(-magnitude * gain * 4)
                let rise = max(0, level - lastLevels[i])
                totalFlux += rise
                if i < 2 { lowFlux += rise }
                levels[i] = level
                lastLevels[i] = level
            }
            let threshold = fluxAverage + max(0.035, 2.2 * fluxDeviation)
            if totalFlux > threshold {
                transient = max(transient, min(1, (totalFlux - threshold) * 2.5))
            }
            if sinceBeat > 0.18, lowFlux > lowFluxAverage * 2 + 0.035,
               totalFlux > threshold * 0.72 {
                beat = min(1, 0.2 + lowFlux * 2.8)
                sinceBeat = 0
            }
            let adaptation = 1 - expf(-dt / 0.6)
            fluxDeviation += (abs(totalFlux - fluxAverage) - fluxDeviation) * adaptation
            fluxAverage += (totalFlux - fluxAverage) * adaptation
            lowFluxAverage += (lowFlux - lowFluxAverage) * adaptation
            smoothEnergy(toward: 1 - expf(-rms * gain * 4))
        } else {
            for i in 0..<6 { levels[i] = 0; lastLevels[i] = 0 }
            fluxAverage *= 0.96
            lowFluxAverage *= 0.96
            fluxDeviation *= 0.96
            reference += (0.07 - reference) * 0.008
            smoothEnergy(toward: 0)
        }
        for i in 0..<6 {
            let coefficient = 1 - expf(-dt / (levels[i] > smoothed[i] ? 0.026 : 0.16))
            smoothed[i] += (levels[i] - smoothed[i]) * coefficient
        }
        if !audible && smoothedEnergy < 0.004 { return .silence }
        return AudioFrame(subBass: smoothed[0], bass: smoothed[1], lowMids: smoothed[2],
                          mids: smoothed[3], highMids: smoothed[4], treble: smoothed[5],
                          energy: smoothedEnergy, beat: beat, transient: transient, isSilent: false)
    }

    private func smoothEnergy(toward target: Float) {
        let time: Float = target > smoothedEnergy ? 0.020 : 0.14
        smoothedEnergy += (target - smoothedEnergy) * (1 - expf(-dt / time))
    }

    private func spectrum() {
        vDSP_vmul(samples, 1, window, 1, &tapered, 1, vDSP_Length(count))
        real.withUnsafeMutableBufferPointer { re in
            imag.withUnsafeMutableBufferPointer { im in
                var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                tapered.withUnsafeBytes { bytes in
                    vDSP_ctoz(bytes.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1,
                              vDSP_Length(count / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, logSize, FFTDirection(FFT_FORWARD))
                // Packed DC and Nyquist share element zero and lie outside the band ranges.
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(count / 2))
            }
        }
    }
}
