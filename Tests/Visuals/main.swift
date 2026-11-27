import Foundation
import Metal

// Run from the project root with swift Tests/Visuals/main.swift.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
    fail("A Metal-capable macOS session is required for shader verification.")
}
let source = try String(contentsOfFile: "Sources/Visuals/PulseEffects.metal", encoding: .utf8)
let library = try device.makeLibrary(source: source, options: nil)
let dimension = 192

func pipeline(_ name: String) throws -> MTLRenderPipelineState {
    let descriptor = MTLRenderPipelineDescriptor()
    descriptor.vertexFunction = library.makeFunction(name: name + "Vertex")
    descriptor.fragmentFunction = library.makeFunction(name: name + "Fragment")
    descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
    return try device.makeRenderPipelineState(descriptor: descriptor)
}

func pixels(pipeline: MTLRenderPipelineState, motion: Int, active: Bool, phase: Float = 1.28) -> [UInt8] {
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
        width: dimension, height: dimension, mipmapped: false)
    descriptor.storageMode = .shared
    descriptor.usage = .renderTarget
    guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer() else {
        fail("Could not allocate the verification target.")
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0)
    let s: Float = active ? 0.75 : 0
    let size = Float(dimension)
    let uniforms: [SIMD4<Float>] = [
        SIMD4(size, size, phase, 1), SIMD4(repeating: s), SIMD4(repeating: s),
        SIMD4(s,0.85,0.85,0.75), SIMD4(24,0,Float(motion),1), SIMD4(0.67,0.51,0.95,1), SIMD4(0.48,0.84,0.92,1)
    ]
    guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { fail("Could not start the render pass.") }
    encoder.setRenderPipelineState(pipeline)
    uniforms.withUnsafeBytes {
        encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 0)
        encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 0)
    }
    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 24)
    encoder.endEncoding()
    buffer.commit()
    buffer.waitUntilCompleted()
    if let error = buffer.error { fail(error.localizedDescription) }
    var pixels = [UInt8](repeating: 0, count: dimension * dimension * 4)
    pixels.withUnsafeMutableBytes {
        texture.getBytes($0.baseAddress!, bytesPerRow: 4 * dimension,
                         from: MTLRegionMake2D(0,0,dimension,dimension), mipmapLevel: 0)
    }
    return pixels
}

let edge = try pipeline("edge")
let off = pixels(pipeline: edge, motion: 0, active: false)
let on = pixels(pipeline: edge, motion: 0, active: true)
guard off.allSatisfy({ $0 == 0 }), on.max()! > 16,
    on[(dimension * dimension/2 + dimension/2)*4+3] == 0 else { fail("Edge isolation or silence behavior failed.") }
print("Metal checks passed on \(device.name): reactive edges, clear screen center and silent glow.")

let orbit = pixels(pipeline: edge, motion: 1, active: true)
let ripple = pixels(pipeline: edge, motion: 2, active: true)
let later = pixels(pipeline: edge, motion: 0, active: true, phase: 3.7)
guard Set([Data(on), Data(orbit), Data(ripple)]).count == 3, later != on else {
    fail("The edge motion patterns must be distinct and respond to phase.")
}
print("Edge motion checks passed for Aurora, Orbit and Ripple.")
