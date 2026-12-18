import AppKit
import MetalKit

enum GlowPreset: String, CaseIterable, Identifiable {
    case ambient, energetic, minimal
    var id: Self { self }
    fileprivate var shaderIndex: Float { Float(Self.allCases.firstIndex(of: self) ?? 0) }
}

enum GlowMotion: Int, CaseIterable, Identifiable {
    case aurora, orbit, ripple
    var id: Self { self }
    var label: String { String(describing: self).capitalized }
}

struct VisualConfiguration: Equatable {
    var glowEnabled = true
    var preset = GlowPreset.ambient
    var primaryColor = NSColor(srgbRed: 0.60, green: 0.48, blue: 0.97, alpha: 1)
    var secondaryColor = NSColor(srgbRed: 0.42, green: 0.85, blue: 0.92, alpha: 1)
    var thickness = 44.0
    var brightness = 0.76
    var softness = 0.75
    var intensity = 0.75
    var animatedGradient = true
    var glowMotion = GlowMotion.aurora
    var glowSpeed = 1.0
    var batterySaver = false
}

private struct EffectUniforms {
    var geometry = SIMD4<Float>.zero
    var rhythm = SIMD4<Float>.zero
    var detail = SIMD4<Float>.zero
    var light = SIMD4<Float>.zero
    var paint = SIMD4<Float>.zero
    var primary = SIMD4<Float>.zero
    var secondary = SIMD4<Float>.zero
}

private extension NSColor {
    var shaderColor: SIMD4<Float> {
        let c = usingColorSpace(.sRGB) ?? .white
        return SIMD4(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent), 1)
    }
}

@MainActor
private final class EffectResources {
    static let shared: Result<EffectResources, Error> = Result { try EffectResources() }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let glowPipeline: MTLRenderPipelineState

    private init() throws {
        func failure(_ text: String) -> NSError {
            NSError(domain: "PULSE.Metal", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
        }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw failure("Metal is unavailable on this display session.")
        }
        self.device = device
        self.queue = queue
        queue.label = "PULSE ambient rendering"
        guard let url = Bundle.main.url(forResource: "PulseEffects", withExtension: "metal") else {
            throw failure("PULSE could not find its shader resource. Reinstall the app bundle.")
        }
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        func pipeline(_ name: String) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "PULSE " + name
            descriptor.vertexFunction = library.makeFunction(name: name + "Vertex")
            descriptor.fragmentFunction = library.makeFunction(name: name + "Fragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        glowPipeline = try pipeline("edge")
    }
}

@MainActor
final class EffectMetalView: MTKView, MTKViewDelegate {
    static var renderingError: String? {
        if case let .failure(error) = EffectResources.shared { return error.localizedDescription }
        return nil
    }

    private let resources: EffectResources
    private var configuration: VisualConfiguration
    private var target = AudioFrame.silence
    private var uniforms = EffectUniforms()
    private var phase: Float = 1.28
    private var desiredPrimary = SIMD4<Float>.zero
    private var desiredSecondary = SIMD4<Float>.zero
    private var motionRate: Float = 0
    private var lastDraw: TimeInterval = 0
    private var needsFrame = true
    private var fastUntil: TimeInterval = 0
    private let renderSlot = DispatchSemaphore(value: 1)
    private var occlusionObserver: NSObjectProtocol?
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var accessibilityObserver: NSObjectProtocol?
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    init?(configuration: VisualConfiguration) {
        guard case let .success(resources) = EffectResources.shared else { return nil }
        self.resources = resources
        self.configuration = configuration
        super.init(frame: .zero, device: resources.device)
        self.delegate = self
        framebufferOnly = true
        autoResizeDrawable = false
        enableSetNeedsDisplay = false
        isPaused = true
        clearColor = MTLClearColorMake(0, 0, 0, 0)
        colorPixelFormat = .bgra8Unorm
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer?.isOpaque = false
        (layer as? CAMetalLayer)?.allowsNextDrawableTimeout = true
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self?.redraw()
            }
        }
        update(configuration, force: true)
    }
    required init(coder: NSCoder) { fatalError("EffectMetalView uses a programmatic layout.") }

    deinit {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
    }

    func update(_ value: VisualConfiguration, force: Bool = false) {
        guard force || configuration != value else { return }
        configuration = value
        desiredPrimary = value.primaryColor.shaderColor
        desiredSecondary = value.secondaryColor.shaderColor
        if force || target.isSilent || reduceMotion {
            uniforms.primary = desiredPrimary
            uniforms.secondary = desiredSecondary
        }
        uniforms.light.y = Float(min(1,max(0,value.brightness)))
        uniforms.light.z = Float(min(1,max(0,value.intensity)))
        uniforms.light.w = Float(min(1,max(0,value.softness)))
        uniforms.paint = SIMD4(Float(min(100,max(4,value.thickness))),value.preset.shaderIndex,
                               Float(value.glowMotion.rawValue),value.animatedGradient ? 1 : 0)
        preferredFramesPerSecond = value.batterySaver ? 24 : 30
        fastUntil = 0
        updateResolution()
        redraw()
    }

    func receive(_ frame: AudioFrame) {
        guard frame != target else { return }
        target = frame
        let now = CACurrentMediaTime()
        if frame.energy > 0.32 || frame.beat > 0.3 { fastUntil = now + 0.8 }
        // Briefly hold the higher cadence instead of switching on each beat.
        let fps = configuration.batterySaver ? 24 : (now < fastUntil ? 60 : 30)
        if fps != preferredFramesPerSecond { preferredFramesPerSecond = fps }
        updateActivity()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.redraw()
                }
            }
        }
        updateResolution()
        redraw()
    }

    override func layout() {
        super.layout()
        updateResolution()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateResolution()
    }

    private func updateResolution() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        // Edge lighting is low-frequency and can render below native resolution.
        let scale: CGFloat = configuration.batterySaver ? 0.38 : 0.7
        let resolution = CGSize(width: max(1,round(bounds.width * scale)), height: max(1,round(bounds.height * scale)))
        guard drawableSize != resolution else { return }
        drawableSize = resolution
        redraw()
    }

    private var onscreen: Bool {
        guard let window else { return false }
        return window.isVisible && window.occlusionState.contains(.visible) && !isHiddenOrHasHiddenAncestor
    }

    private func updateActivity() {
        // A short final decay lets a stopped source settle before suspending the display link.
        isPaused = !onscreen || (target.isSilent && uniforms.light.x < 0.001 && !needsFrame)
    }

    func redraw() {
        needsFrame = true
        updateActivity()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        redraw()
    }

    func draw(in view: MTKView) {
        guard onscreen else { isPaused = true; return }
        // A busy GPU should drop an overlay frame, not stall app interactions.
        let slot = renderSlot
        guard slot.wait(timeout: .now()) == .success else { return }
        var submitted = false
        defer { if !submitted { slot.signal() } }
        let now = CACurrentMediaTime()
        let dt = Float(max(0.001,min(0.075,now-lastDraw)))
        lastDraw = now
        if !target.isSilent && !reduceMotion {
            let drive = 0.31 + 0.48*target.energy + 0.62*target.mids
            motionRate += (drive - motionRate) * (1 - exp(-3 * dt))
            phase += dt * motionRate * Float(configuration.glowSpeed)
        }
        let colourBlend: Float = target.isSilent || reduceMotion ? 1 : 1 - exp(-3.3 * dt)
        uniforms.primary += (desiredPrimary - uniforms.primary) * colourBlend
        uniforms.secondary += (desiredSecondary - uniforms.secondary) * colourBlend
        let rhythm = SIMD4(target.subBass,target.bass,target.lowMids,target.mids)
        let detail = SIMD4(target.highMids,target.treble,target.beat,target.transient)
        let k = 1 - exp(-24 * dt)
        uniforms.rhythm += (rhythm - uniforms.rhythm) * k
        uniforms.detail += (detail - uniforms.detail) * k
        uniforms.light.x += (target.energy - uniforms.light.x) * k
        if target.isSilent && uniforms.light.x < 0.001 {
            uniforms.rhythm = .zero
            uniforms.detail = .zero
            uniforms.light.x = 0
        }
        uniforms.geometry = SIMD4(Float(bounds.width), Float(bounds.height), phase, Float(drawableSize.width / max(1,bounds.width)))
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable,
              let buffer = resources.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else {
            return
        }
        encoder.setRenderPipelineState(resources.glowPipeline)
        encoder.setVertexBytes(&uniforms,length: MemoryLayout<EffectUniforms>.stride,index: 0)
        encoder.setFragmentBytes(&uniforms,length: MemoryLayout<EffectUniforms>.stride,index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 24)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.addCompletedHandler { _ in slot.signal() }
        submitted = true
        buffer.commit()
        needsFrame = false
        updateActivity()
    }
}
