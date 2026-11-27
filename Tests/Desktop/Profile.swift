import AppKit
import CryptoKit
import Darwin

@main @MainActor
struct DesktopProfile {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let screen = NSScreen.screens.first else { throw CocoaError(.featureUnsupported) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let id = "profile-fixture"
        let hash = SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
        let lines = (0..<25).map { String(format:"[00:%02d]",$0) + ($0 % 2 == 0 ? "Playback test" : "Audio response") }.joined(separator:"\n")
        try lines.write(to:folder.appendingPathComponent(hash+".lrc"),atomically:true,encoding:.utf8)
        let lyrics = LyricsController(library:folder), music = MusicController()
        let notch = NotchController(music:music), visuals = VisualEffectsController()
        let sampleRate = 48000.0
        let analyzer = SpectrumAnalyzer(sampleRate:sampleRate)!
        let fixture = (0..<48000).map { i -> Float in
            let t = Double(i)/sampleRate
            return Float((0.13+0.1*cos(2 * .pi*t*2)) * sin(2 * .pi*92*t) + 0.04*sin(2 * .pi*860*t))
        }
        let config = VisualConfiguration()
        visuals.configure(config,screens:[screen]); notch.configure(screens:[screen],enabled:true)
        guard visuals.renderingError == nil else { throw CocoaError(.featureUnsupported) }
        let prefs = Preferences()
        let start = ProcessInfo.processInfo.systemUptime
        let track = PlayingTrack(source:.spotify,id:id,title:"Playback test",artist:"PULSE",duration:30,position:0,isPlaying:true,sampledAt:start)
        var frame = AudioFrame.silence, cursor = 0, lastLyric = 0.0
        var finished = false
        var energyStart: UInt64?
        var cpuStart: clock_t?, wallStart = 0.0, ticks = 0
        let timer = Timer(timeInterval:1.0/30,repeats:true) { _ in
            MainActor.assumeIsolated {
                guard !finished else { return }
                fixture.withUnsafeBufferPointer { samples in
                    analyzer.consume(.init(rebasing:samples[cursor..<cursor+1600]),sensitivity:1) { frame = $0 }
                }
                cursor = (cursor+1600)%48000
                visuals.receive(frame)
                notch.updateAudio(bands:[frame.subBass,frame.bass,frame.lowMids,frame.mids,frame.highMids,frame.treble],energy:frame.energy)
                let now = ProcessInfo.processInfo.systemUptime
                if now-lastLyric > 0.075 {
                    lyrics.tick(prefs, track: track, screens: [screen]); lastLyric = now
                }
                if cpuStart == nil && now-start > 2 { cpuStart = clock(); energyStart = processEnergy(); wallStart = now }
                if let cpuStart {
                    ticks += 1
                    if now-wallStart >= 12 {
                        var usage = rusage(); getrusage(RUSAGE_SELF,&usage)
                        let cpu = Double(clock()-cpuStart)/Double(CLOCKS_PER_SEC)/(now-wallStart)*100
                        print(String(format:"Desktop overlays + FFT / %.0fx%.0f pt / %d updates / %.1f s / %.2f%% process CPU / %.1f MiB peak RSS",screen.frame.width,screen.frame.height,ticks,now-wallStart,cpu,Double(usage.ru_maxrss)/1048576))
                        if let initial = energyStart, let final = processEnergy(), final > initial {
                            let joules = Double(final - initial) / 1_000_000_000
                            print(String(format: "Process-attributed energy: %.4f J / %.4f W average", joules, joules / (now - wallStart)))
                        } else {
                            print("Process-attributed energy unavailable")
                        }
                        finished = true
                        app.stop(nil)
                        app.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                                         timestamp: 0, windowNumber: 0, context: nil, subtype: 0,
                                                         data1: 0, data2: 0)!, atStart: false)
                    }
                }
            }
        }
        RunLoop.main.add(timer,forMode:.common)
        app.run()
        timer.invalidate(); visuals.stop(); notch.stop(); lyrics.stop()
    }

    private static func processEnergy() -> UInt64? {
        var usage = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
            }
        }
        return status == 0 ? usage.ri_energy_nj : nil
    }
}
