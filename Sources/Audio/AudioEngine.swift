import Combine
import CoreAudio
import Foundation

enum AudioCaptureStatus: Equatable {
    case stopped
    case starting
    case listening
    case failed(String)
}

private func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                               mElement: kAudioObjectPropertyElementMain)
}

private struct CaptureError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
    var permissionDenied = false
}

private func checked(_ status: OSStatus, _ operation: String) throws {
    guard status != noErr else { return }
    if status == kAudioDevicePermissionsError || status == kAudio_FilePermissionError {
        throw CaptureError(message: "Allow PULSE in System Settings → Privacy & Security → Screen & System Audio Recording, then retry.", permissionDenied: true)
    }
    let bytes = withUnsafeBytes(of: status.bigEndian) { Array($0) }
    let code = bytes.allSatisfy { (32..<127).contains($0) } ? String(decoding: bytes, as: UTF8.self) : String(status)
    throw CaptureError(message: "\(operation) failed (\(code)). Check the audio output and system audio recording access, then retry.")
}

/// The tap, aggregate, and I/O procedure have a single owner. Shutdown also handles partial initialization.
private final class SystemAudioTap {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var worker: AudioWorker?
    private var running = false
    var tapID: AudioObjectID { tap }

    func begin(store: AudioFrameStore) throws {
        // An empty exclusion list captures every playback process. PULSE itself has no audio output.
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "PULSE System Audio"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.uuid = UUID()
        try checked(AudioHardwareCreateProcessTap(description, &tap), "Creating the system audio tap")
        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout.size(ofValue: format))
        var formatAddress = property(kAudioTapPropertyFormat)
        try checked(AudioObjectGetPropertyData(tap, &formatAddress, 0, nil, &formatSize, &format), "Reading the audio format")
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame == 1,
              format.mBytesPerFrame == 4,
              let worker = AudioWorker(rate: format.mSampleRate, store: store) else {
            throw CaptureError(message: "The output returned an unsupported tap format. Choose another audio output, then retry.")
        }
        self.worker = worker
        var actualUID: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout.size(ofValue: actualUID))
        var uidAddress = property(kAudioTapPropertyUID)
        try checked(AudioObjectGetPropertyData(tap, &uidAddress, 0, nil, &uidSize, &actualUID), "Identifying the audio tap")
        guard let tapUID = actualUID?.takeRetainedValue() else {
            throw CaptureError(message: "The audio service returned an unidentified tap. Retry to reconnect.")
        }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "PULSE Analysis",
            kAudioAggregateDeviceUIDKey: "app.pulse.capture." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true]]
        ]
        try checked(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate), "Preparing the private audio device")
        try waitForDevice()
        let result = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, input, _, _, _ in
            worker.receive(input)
        }
        try checked(result, "Connecting the audio stream")
        guard let proc else { throw CaptureError(message: "The audio service returned an empty stream. Retry to reconnect.") }
        try checked(AudioDeviceStart(aggregate, proc), "Starting system audio capture")
        running = true
    }

    private func waitForDevice() throws {
        // HAL can return a newly created aggregate before its input stream is ready.
        var address = property(kAudioDevicePropertyDeviceIsAlive)
        for _ in 0..<40 {
            var alive: UInt32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: alive))
            if AudioObjectGetPropertyData(aggregate, &address, 0, nil, &size, &alive) == noErr && alive != 0 { return }
            Thread.sleep(forTimeInterval: 0.04)
        }
        throw CaptureError(message: "The audio output is still connecting. Retry after the device becomes available.")
    }

    func close() {
        if let proc {
            if running { AudioDeviceStop(aggregate, proc) }
            AudioDeviceDestroyIOProcID(aggregate, proc)
            self.proc = nil
        }
        running = false
        worker?.finish()
        worker = nil
        if aggregate != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregate)
            aggregate = AudioObjectID(kAudioObjectUnknown)
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
            tap = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit { close() }
}

private final class AudioPropertyObserver {
    let object: AudioObjectID
    var address: AudioObjectPropertyAddress
    let queue: DispatchQueue
    let listener: AudioObjectPropertyListenerBlock

    init?(object: AudioObjectID, selector: AudioObjectPropertySelector, queue: DispatchQueue,
          changed: @escaping () -> Void) {
        self.object = object
        self.address = property(selector)
        self.queue = queue
        self.listener = { _, _ in changed() }
        guard AudioObjectAddPropertyListenerBlock(object, &address, queue, listener) == noErr else { return nil }
    }

    deinit { AudioObjectRemovePropertyListenerBlock(object, &address, queue, listener) }
}

final class AudioEngine: ObservableObject {
    @Published private(set) var status = AudioCaptureStatus.stopped

    private let store = AudioFrameStore()
    private let control = DispatchQueue(label: "app.pulse.audio.lifecycle", qos: .userInitiated)
    // The lifecycle fields below are confined to the control queue.
    private var session: SystemAudioTap?
    private var deviceObservers = [AudioPropertyObserver]()
    private var tapObserver: AudioPropertyObserver?
    private var routeChange: DispatchWorkItem?
    private var wantsCapture = false
    private var permissionDenied = false
    private var routeGeneration: UInt = 0

    var sensitivity: Float {
        get { store.sensitivity }
        set { store.sensitivity = newValue }
    }


    func snapshot() -> AudioFrame { store.read() }

    func start() {
        control.async {
            guard !self.wantsCapture else { return }
            self.wantsCapture = true
            self.observeHardware()
            self.connect()
        }
    }

    func retry() {
        control.async {
            self.wantsCapture = true
            self.observeHardware()
            self.connect()
        }
    }

    func stop() { control.async { self.disconnect() } }

    /// Called at process termination to complete HAL teardown before exiting.
    func shutdown() { control.sync { disconnect() } }

    private func setStatus(_ state: AudioCaptureStatus) {
        DispatchQueue.main.async { [weak self] in
            if self?.status != state { self?.status = state }
        }
    }

    private func observeHardware() {
        guard deviceObservers.isEmpty else { return }
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyServiceRestarted] {
            if let observer = AudioPropertyObserver(object: system, selector: selector, queue: control, changed: { [weak self] in
                guard let self, wantsCapture else { return }
                if selector == kAudioHardwarePropertyServiceRestarted {
                    // A HAL reset invalidates all listener registrations as well as audio object IDs.
                    deviceObservers.removeAll()
                    observeHardware()
                }
                scheduleReconnect()
            }) {
                deviceObservers.append(observer)
            }
        }
    }

    private func scheduleReconnect() {
        guard wantsCapture, !permissionDenied else { return }
        cancelRouteChange()
        let generation = routeGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, wantsCapture, routeGeneration == generation else { return }
            connect()
        }
        routeChange = work
        // Bluetooth and external interfaces often publish multiple route changes while settling.
        control.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func cancelRouteChange() {
        routeGeneration &+= 1
        routeChange?.cancel()
        routeChange = nil
    }

    private func connect() {
        cancelRouteChange()
        tapObserver = nil
        session?.close()
        session = nil
        store.publish(.silence)
        permissionDenied = false
        setStatus(.starting)
        let next = SystemAudioTap()
        do {
            try next.begin(store: store)
            session = next
            tapObserver = AudioPropertyObserver(object: next.tapID, selector: kAudioTapPropertyFormat, queue: control) { [weak self, weak next] in
                guard let self, let next, session === next else { return }
                scheduleReconnect()
            }
            setStatus(.listening)
        } catch {
            next.close()
            permissionDenied = (error as? CaptureError)?.permissionDenied == true
            setStatus(.failed(error.localizedDescription))
        }
    }

    private func disconnect() {
        wantsCapture = false
        permissionDenied = false
        cancelRouteChange()
        deviceObservers.removeAll()
        tapObserver = nil
        session?.close()
        session = nil
        store.publish(.silence)
        setStatus(.stopped)
    }
}
