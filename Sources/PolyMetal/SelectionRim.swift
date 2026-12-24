import Foundation
import Metal
import simd
import PolyCore
import PolyEvaluation

/// One clean line around everything selected, in place of all its edges. Only the stage uses it.
@MainActor
final class SelectionRim {
    let cache: GPUResourceCache
    private var maskPipeline: (any MTLRenderPipelineState)?
    private var linePipeline: (any MTLRenderPipelineState)?
    private var mask: (any MTLTexture)?
    private var unavailable = false

    init(cache: GPUResourceCache) { self.cache = cache }

    /// Objects that get a rim. The object being edited shows its own edges instead.
    static func outlined(_ packet: RenderPacket, editing: Bool) -> [RenderInstance] {
        packet.instances.filter { $0.viewportVisible && ($0.hasInvalidModifier || (($0.isSelected || $0.isActive) && !editing)) }
    }

    /// - Parameter width: In pixels.
    func encode(_ packet: RenderPacket, editing: Bool, commandBuffer: any MTLCommandBuffer, color: any MTLTexture, width: Float) {
        let instances = Self.outlined(packet, editing: editing)
        guard !instances.isEmpty, preparePipelines(), let maskPipeline, let linePipeline,
              let mask = maskTexture(width: color.width, height: color.height) else { return }

        let maskPass = MTLRenderPassDescriptor()
        maskPass.colorAttachments[0].texture = mask
        maskPass.colorAttachments[0].loadAction = .clear
        maskPass.colorAttachments[0].storeAction = .store
        maskPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let shapes = commandBuffer.makeRenderCommandEncoder(descriptor: maskPass) else { return }
        shapes.label = "MacPoly.SelectionRim.Mask"
        shapes.setRenderPipelineState(maskPipeline)
        shapes.setCullMode(.none)
        for instance in instances {
            guard let mesh = packet.meshes[instance.contentKey], let buffers = cache.meshBuffers(for: mesh),
                  let indices = buffers.indexBuffer else { continue }
            var place = packet.activeCamera.cameraRelativeViewProjMatrix * instance.cameraRelativeModelMatrix
            // Red marks a selected shape, green one whose modifier failed.
            var mark = SIMD4<Float>(instance.hasInvalidModifier ? 0 : 1, instance.hasInvalidModifier ? 1 : 0, 0, 0)
            shapes.setVertexBuffer(buffers.vertexBuffer, offset: 0, index: 0)
            shapes.setVertexBytes(&place, length: MemoryLayout<simd_float4x4>.stride, index: 1)
            shapes.setFragmentBytes(&mark, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            for part in buffers.submeshes where part.indexCount > 0 {
                shapes.drawIndexedPrimitives(type: .triangle, indexCount: part.indexCount, indexType: .uint32, indexBuffer: indices,
                                             indexBufferOffset: part.indexOffset * MemoryLayout<UInt32>.stride)
            }
        }
        shapes.endEncoding()

        let linePass = MTLRenderPassDescriptor()
        linePass.colorAttachments[0].texture = color
        linePass.colorAttachments[0].loadAction = .load
        linePass.colorAttachments[0].storeAction = .store
        guard let line = commandBuffer.makeRenderCommandEncoder(descriptor: linePass) else { return }
        line.label = "MacPoly.SelectionRim.Line"
        line.setRenderPipelineState(linePipeline)
        line.setFragmentTexture(mask, index: 0)
        var width = width
        line.setFragmentBytes(&width, length: MemoryLayout<Float>.stride, index: 0)
        line.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        line.endEncoding()
    }

    private func maskTexture(width: Int, height: Int) -> (any MTLTexture)? {
        if let mask, mask.width == width, mask.height == height { return mask }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        mask = cache.makeResidentTexture(descriptor)
        mask?.label = "MacPoly.SelectionRim"
        return mask
    }

    private func preparePipelines() -> Bool {
        if linePipeline != nil { return true }
        guard !unavailable else { return false }
        do {
            let library = try cache.device.makeLibrary(source: Self.source, options: nil)
            let shape = MTLRenderPipelineDescriptor()
            shape.label = "MacPoly.SelectionRim.Mask"
            shape.vertexFunction = library.makeFunction(name: "rimShapeVertex")
            shape.fragmentFunction = library.makeFunction(name: "rimShapeFragment")
            shape.colorAttachments[0].pixelFormat = .rg8Unorm
            maskPipeline = try cache.device.makeRenderPipelineState(descriptor: shape)
            let line = MTLRenderPipelineDescriptor()
            line.label = "MacPoly.SelectionRim.Line"
            line.vertexFunction = library.makeFunction(name: "rimLineVertex")
            line.fragmentFunction = library.makeFunction(name: "rimLineFragment")
            let target = line.colorAttachments[0]!
            target.pixelFormat = .bgra8Unorm
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.sourceAlphaBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            linePipeline = try cache.device.makeRenderPipelineState(descriptor: line)
            return true
        } catch {
            unavailable = true
            cache.recordFailure("The selection rim cannot be drawn: \(error.localizedDescription)")
            return false
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    // The first three numbers of a 72 byte display vertex are its position.
    vertex float4 rimShapeVertex(uint id [[vertex_id]], const device float *vertices [[buffer(0)]], constant float4x4 &place [[buffer(1)]]) {
        const device float *v = vertices + id * 18;
        return place * float4(v[0], v[1], v[2], 1);
    }
    fragment float2 rimShapeFragment(constant float4 &mark [[buffer(0)]]) { return mark.xy; }

    vertex float4 rimLineVertex(uint id [[vertex_id]]) {
        return float4(id == 1 ? 3.0 : -1.0, id == 2 ? 3.0 : -1.0, 0, 1);
    }

    // The nearest covered pixel within reach decides how strong the line is. It lies outside the shape, so the shape keeps its edge.
    fragment float4 rimLineFragment(float4 at [[position]], texture2d<float> mask [[texture(0)]], constant float &width [[buffer(0)]]) {
        int2 here = int2(at.xy), limit = int2(mask.get_width(), mask.get_height()) - 1;
        if (any(mask.read(uint2(here)).xy > 0.5)) return float4(0);
        int reach = int(ceil(width)) + 1;
        float2 cover = float2(0);
        for (int y = -reach; y <= reach; ++y) {
            for (int x = -reach; x <= reach; ++x) {
                float near = saturate(width + 0.5 - length(float2(x, y)));
                if (near <= 0) continue;
                cover = max(cover, mask.read(uint2(clamp(here + int2(x, y), int2(0), limit))).xy * near);
            }
        }
        float3 color = cover.y > cover.x ? float3(0.95, 0.22, 0.20) : float3(1.0, 0.66, 0.20);
        float alpha = max(cover.x, cover.y);
        return float4(color * alpha, alpha);
    }
    """
}
