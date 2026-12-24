import CoreGraphics
import Foundation
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
import simd

/// One reference picture as the interactive viewport shows it.
public struct ReferenceOverlay: Sendable, Equatable {
    public var picture: ReferencePicture
    public var image: ImageResource
    public var isSelected: Bool
    /// Covers the model, so that an artist can mark points anywhere on the picture.
    public var isOnTop = false
    /// The image changes from frame to frame.
    public var isMovie = false

    public init(picture: ReferencePicture, image: ImageResource, isSelected: Bool = false) {
        self.picture = picture
        self.image = image
        self.isSelected = isSelected
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.picture == rhs.picture && lhs.isSelected == rhs.isSelected && lhs.isOnTop == rhs.isOnTop && lhs.image.sha256 == rhs.image.sha256
    }
}

/// Draws reference pictures over a finished viewport frame. Offscreen renders have no path to this pass.
@MainActor
final class ReferencePictureRenderer {
    let cache: GPUResourceCache
    var onReady: (() -> Void)?

    private enum Entry {
        case loading(Task<Void, Never>)
        case ready(any MTLTexture)
        case failed
    }
    private struct Key: Hashable {
        let sha256: String
        let axis: Int
    }
    private var textures: [Key: Entry] = [:]
    /// What each picture showed last, so that a movie does not flash while its next frame loads.
    private var lastShown: [UUID: any MTLTexture] = [:]
    private var pipeline: (any MTLRenderPipelineState)?
    private var depthState: (any MTLDepthStencilState)?
    private var unavailable = false

    init(cache: GPUResourceCache) {
        self.cache = cache
    }

    private struct Uniforms {
        var viewProjection: simd_float4x4
        var corners: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
        /// rgb = outline color, w = 1 when the picture stays behind.
        var outline: SIMD4<Float>
        /// x = opacity, y = 1 when mirrored left to right, z = 1 when mirrored top to bottom, w = 1 when selected.
        var options: SIMD4<Float>
    }

    /// Keeps the total within about 360 MB however many pictures a scene has.
    static func textureAxis(count: Int) -> Int {
        count <= 4 ? 4096 : count <= 16 ? 2048 : 1024
    }

    /// `waits` decodes in place, for tests that read a single frame.
    func encode(_ references: [ReferenceOverlay], camera: EvaluatedCamera, commandBuffer: any MTLCommandBuffer,
                color: any MTLTexture, depth: any MTLTexture, xRay: Bool, waits: Bool = false) {
        let axis = Self.textureAxis(count: Set(references.map(\.image.sha256)).count)
        let wanted = Set(references.map { Key(sha256: $0.image.sha256, axis: axis) })
        for (key, entry) in textures where !wanted.contains(key) {
            if case .loading(let task) = entry { task.cancel() }
            textures[key] = nil
        }
        let shown = references.filter { $0.picture.isShown(forward: camera.forward) }.sorted { a, b in
            if a.isOnTop != b.isOnTop { return b.isOnTop }
            if a.picture.depth != b.picture.depth { return a.picture.depth == .behind }
            return simd_dot(a.picture.position - camera.position, camera.forward) > simd_dot(b.picture.position - camera.position, camera.forward)
        }
        guard !shown.isEmpty, preparePipeline(), let pipeline, let depthState else { return }
        lastShown = lastShown.filter { entry in shown.contains { $0.picture.id == entry.key } }
        let ready = shown.map { item -> (ReferenceOverlay, (any MTLTexture)?) in
            let texture = texture(for: item.image, axis: axis, commandBuffer: commandBuffer, waits: waits)
            if let texture { lastShown[item.picture.id] = texture }
            return (item, texture ?? (item.isMovie ? lastShown[item.picture.id] : nil))
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "MacPoly.ReferencePictures"
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setCullMode(.none)
        for (item, texture) in ready {
            let picture = item.picture, behind = picture.depth == .behind && !item.isOnTop
            // The far end of the depth range, so any surface covers a picture that stays behind.
            encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(color.width), height: Double(color.height),
                                            znear: behind ? 1 : 0, zfar: item.isOnTop ? 0 : 1))
            func corner(_ x: Double, _ y: Double) -> SIMD4<Float> {
                SIMD4(SIMD3<Float>(picture.worldPoint(SIMD2(x, y)) - camera.position), 1)
            }
            // X-ray surfaces leave no depth to hide behind, so let them show through.
            let opacity = picture.opacity * (xRay && behind ? 0.6 : 1)
            var uniforms = Uniforms(
                viewProjection: camera.cameraRelativeViewProjMatrix,
                corners: (corner(0, 0), corner(1, 0), corner(0, 1), corner(1, 1)),
                outline: SIMD4(1, 0.62, 0.1, behind ? 1 : 0),
                options: SIMD4(Float(opacity), picture.flipHorizontal ? 1 : 0, picture.flipVertical ? 1 : 0, item.isSelected ? 1 : 0))
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
    }

    // MARK: - Textures

    private struct Pixels: Sendable {
        let width: Int, height: Int, bytes: Data
    }

    /// Nil while a picture loads or when it cannot be read. The shader then draws a plain gray card.
    private func texture(for image: ImageResource, axis: Int, commandBuffer: any MTLCommandBuffer, waits: Bool) -> (any MTLTexture)? {
        let key = Key(sha256: image.sha256, axis: axis)
        switch textures[key] {
        case .ready(let texture): return texture
        case .failed: return nil
        case .loading where !waits: return nil
        case .loading(let task): task.cancel()
        case nil: break
        }
        guard !image.isMissingOrCorrupt else {
            textures[key] = .failed
            return nil
        }
        if waits {
            let texture = Self.load(image.encodedBytes, axis: axis, cache: cache).texture
            textures[key] = texture.map { .ready($0) } ?? .failed
            return texture
        }
        let data = image.encodedBytes
        textures[key] = .loading(Task { [weak self] in
            guard let cache = self?.cache else { return }
            let loaded = await Task.detached(priority: .userInitiated) { Self.load(data, axis: axis, cache: cache) }.value
            guard !Task.isCancelled, let self else { return }
            self.textures[key] = loaded.texture.map { .ready($0) } ?? .failed
            self.onReady?()
        })
        return nil
    }

    /// A finished texture that no one writes to again.
    private struct Loaded: @unchecked Sendable {
        let texture: (any MTLTexture)?
    }

    private nonisolated static func load(_ data: Data, axis: Int, cache: GPUResourceCache) -> Loaded {
        Loaded(texture: decode(data, axis: axis).flatMap { upload($0, cache: cache) })
    }

    private nonisolated static func decode(_ data: Data, axis: Int) -> Pixels? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: axis,
                kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width, height = image.height
        guard width > 0, height > 0, max(width, height) <= axis else { return nil }
        var bytes = Data(count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Pixels(width: width, height: height, bytes: bytes) : nil
    }

    private nonisolated static func upload(_ pixels: Pixels, cache: GPUResourceCache) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: pixels.width,
                                                                  height: pixels.height, mipmapped: true)
        descriptor.usage = .shaderRead
        descriptor.storageMode = cache.device.hasUnifiedMemory ? .shared : .managed
        guard let texture = cache.makeResidentTexture(descriptor) else { return nil }
        texture.label = "MacPoly.ReferencePicture"
        pixels.bytes.withUnsafeBytes { buffer in
            texture.replace(region: MTLRegionMake2D(0, 0, pixels.width, pixels.height), mipmapLevel: 0,
                            withBytes: buffer.baseAddress!, bytesPerRow: pixels.width * 4)
        }
        if texture.mipmapLevelCount > 1 {
            // Smaller levels come from their own command, finished before any frame that samples them starts.
            guard let command = cache.device.makeCommandQueue()?.makeCommandBuffer(),
                  let blit = command.makeBlitCommandEncoder() else { return nil }
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else { return nil }
        }
        return texture
    }

    // MARK: - Pipeline

    private func preparePipeline() -> Bool {
        if pipeline != nil, depthState != nil { return true }
        guard !unavailable else { return false }
        do {
            let library = try cache.device.makeLibrary(source: Self.source, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.ReferencePictures"
            descriptor.vertexFunction = library.makeFunction(name: "referenceVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "referenceFragment")
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.sourceAlphaBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            descriptor.depthAttachmentPixelFormat = .depth32Float
            pipeline = try cache.device.makeRenderPipelineState(descriptor: descriptor)
            let state = MTLDepthStencilDescriptor()
            state.depthCompareFunction = .lessEqual
            state.isDepthWriteEnabled = false
            depthState = cache.device.makeDepthStencilState(descriptor: state)
            return depthState != nil
        } catch {
            unavailable = true
            cache.recordFailure("Reference pictures cannot be drawn: \(error.localizedDescription)")
            return false
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4x4 viewProjection;
        float4 corners[4];
        float4 outline;
        float4 options;
    };
    struct Varying {
        float4 position [[position]];
        float2 uv;
    };

    vertex Varying referenceVertex(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        Varying out;
        out.position = u.viewProjection * u.corners[id];
        // Never beyond the far plane, however large the picture is.
        if (u.outline.w > 0) out.position.z = out.position.w * 0.5;
        out.uv = float2(id & 1, id >> 1);
        return out;
    }

    fragment float4 referenceFragment(Varying in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                                      texture2d<float> picture [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
        float2 edge = min(in.uv, 1 - in.uv) / max(fwidth(in.uv), 1e-6);
        if (u.options.w > 0 && min(edge.x, edge.y) < 2.5) return float4(u.outline.rgb, 1);
        float2 uv = float2(u.options.y > 0 ? 1 - in.uv.x : in.uv.x, u.options.z > 0 ? 1 - in.uv.y : in.uv.y);
        // Already sRGB and premultiplied, like the finished frame below it.
        float4 color = is_null_texture(picture) ? float4(0.2, 0.2, 0.2, 0.4) : picture.sample(smooth, uv);
        return color * u.options.x;
    }
    """
}
