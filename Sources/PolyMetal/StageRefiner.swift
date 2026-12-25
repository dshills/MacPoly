import Foundation
import Metal
import PolyCore
import QuartzCore
import simd

/// Averages slightly shifted frames while the view stands still. Edges become smooth and soft shadows lose their
/// grain, at no cost while anything moves. A finished picture is kept, so that redrawing it needs no scene pass.
@MainActor
final class StageRefiner {
    /// Everything that changes the picture below the overlays.
    struct Key: Equatable {
        var packet: UUID
        /// None in the scene's own light.
        var stage: ViewStage?
        var generation: UInt64
        var width: Int
        var height: Int
    }

    static let frames = 32
    let cache: GPUResourceCache
    private(set) var count = 0
    private var key: Key?
    private(set) var sum: (any MTLTexture)?
    let average = AverageGuard()
    private var pipeline: (any MTLRenderPipelineState)?
    private var unavailable = false

    init(cache: GPUResourceCache) { self.cache = cache }

    var isFinished: Bool { count >= Self.frames }
    /// The settled picture, or nil while there is still something to add.
    var finished: (any MTLTexture)? { isFinished ? sum : nil }
    /// Turns the pattern of every soft effect a little further each frame.
    var turn: Float { Float(count) * 0.618034 - floor(Float(count) * 0.618034) }

    /// Starts over when the picture has changed. Call once before a frame.
    func begin(_ key: Key) {
        guard self.key != key else { return }
        reset()
        self.key = key
        average.pictureChanged(at: CACurrentMediaTime())
    }

    func reset() {
        key = nil
        count = 0
        average.startOver()
    }

    /// Where in its pixel this frame looks. The last one looks at the middle, because overlays are tested against its depth.
    static func shift(_ index: Int) -> SIMD2<Float> {
        guard index > 0, index < frames - 1 else { return .zero }
        func halton(_ base: Int) -> Float {
            var (index, part, value) = (index, Float(1), Float(0))
            while index > 0 { part /= Float(base); value += part * Float(index % base); index /= base }
            return value - 0.5
        }
        return SIMD2(halton(2), halton(3))
    }

    /// Adds one frame and returns the average so far, or the frame itself when averaging is not possible.
    func add(_ frame: any MTLTexture, commandBuffer: any MTLCommandBuffer, exposureStops: Double = 0) -> any MTLTexture {
        guard let pipeline = preparePipeline(), let sum = target(like: frame) else { count = Self.frames; key = nil; return frame }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = sum
        // Blending reads the old picture even at a weight of zero, and leftover memory may hold "not a number", which
        // survives that. So the first frame starts from a cleared picture.
        pass.colorAttachments[0].loadAction = count == 0 ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { reset(); return frame }
        encoder.label = "MacPoly.StageRefiner"
        encoder.setRenderPipelineState(pipeline)
        encoder.setBlendColor(red: 0, green: 0, blue: 0, alpha: 1 / Float(count + 1))
        encoder.setFragmentTexture(frame, index: 0)
        var brightest = Float(min(12 * exp2(-exposureStops), 60_000))
        encoder.setFragmentBytes(&brightest, length: MemoryLayout<Float>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        count += 1
        return sum
    }

    private func target(like frame: any MTLTexture) -> (any MTLTexture)? {
        if let sum, sum.width == frame.width, sum.height == frame.height { return sum }
        count = 0
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: frame.width, height: frame.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        sum = cache.makeResidentTexture(descriptor)
        sum?.label = "MacPoly.StageRefiner"
        return sum
    }

    private func preparePipeline() -> (any MTLRenderPipelineState)? {
        if let pipeline { return pipeline }
        guard !unavailable else { return nil }
        do {
            let library = try cache.device.makeLibrary(source: Self.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.StageRefiner"
            descriptor.vertexFunction = library.makeFunction(name: "refine_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "refine_fragment")
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = .rgba16Float
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .blendAlpha
            target.sourceAlphaBlendFactor = .blendAlpha
            target.destinationRGBBlendFactor = .oneMinusBlendAlpha
            target.destinationAlphaBlendFactor = .oneMinusBlendAlpha
            pipeline = try cache.device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            unavailable = true
            cache.recordFailure("The view cannot be refined: \(error.localizedDescription)")
        }
        return pipeline
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    vertex float4 refine_vertex(uint id [[vertex_id]]) { return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0, 1); }
    // A single very bright pixel would keep an edge jagged however many frames are averaged. The limit is white in any exposure.
    fragment float4 refine_fragment(float4 at [[position]], texture2d<float> frame [[texture(0)]], constant float& brightest [[buffer(0)]]) {
        return clamp(frame.read(uint2(at.xy)), 0.0, brightest);
    }
    """
}
