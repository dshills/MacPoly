import Foundation
import Metal
import os
import simd

/// The colored skin while weights are painted. The shape is uploaded once per
/// stroke target, and a dab writes only the colors it changed, so a dense mesh
/// stays as quick as a small one. Only the interactive viewport draws it.
public final class WeightSurfaceOverlay: @unchecked Sendable {
    private struct Resident {
        var vertices: [OverlayVertex]
        var buffer: (any MTLBuffer)?
        var indexBuffer: (any MTLBuffer)?
    }

    private let indices: [UInt32]
    private let origin: SIMD3<Double>
    /// The share of the distance to the eye by which the colors come forward.
    private let lift: Float
    /// The object is mirrored in the world, so its faces turn the other way.
    let isMirrored: Bool
    private let state: OSAllocatedUnfairLock<Resident>

    /// `positions` are world places. `color` gives the first color of each.
    public init(positions: [SIMD3<Double>], triangles: [SIMD3<Int32>], lift: Float = 0.002, isMirrored: Bool = false, color: (Int) -> SIMD4<Float>) {
        self.lift = lift
        self.isMirrored = isMirrored
        origin = positions.first ?? .zero
        let origin = origin
        indices = triangles.flatMap { [UInt32($0.x), UInt32($0.y), UInt32($0.z)] }
        let vertices = positions.enumerated().map { i, p in OverlayVertex(position: SIMD3<Float>(p - origin), color: color(i), pointSize: 1) }
        state = .init(uncheckedState: Resident(vertices: vertices))
    }

    /// Changes a few colors in place. A frame that is still being drawn may show them early, which nobody can see.
    public func recolor(_ nodes: some Sequence<Int>, color: (Int) -> SIMD4<Float>) {
        state.withLockUnchecked { value in
            let live = value.buffer?.contents().bindMemory(to: OverlayVertex.self, capacity: value.vertices.count)
            for i in nodes where value.vertices.indices.contains(i) {
                value.vertices[i].color = color(i)
                live?[i].color = value.vertices[i].color
            }
        }
    }

    public func color(at node: Int) -> SIMD4<Float> { state.withLockUnchecked { $0.vertices[node].color } }

    /// Blue is no weight, red is full weight, as in the dotted view of weights.
    public static func color(weight: Float) -> SIMD4<Float> {
        let stops: [SIMD3<Float>] = [[0.05, 0.10, 0.62], [0.05, 0.62, 0.86], [0.10, 0.74, 0.22], [0.96, 0.82, 0.10], [0.90, 0.10, 0.06]]
        let place = min(max(weight.isFinite ? weight : 0, 0), 1) * 4, low = min(3, Int(place))
        return SIMD4(simd_mix(stops[low], stops[low + 1], SIMD3(repeating: place - Float(low))), 0.82)
    }

    func draw(_ encoder: any MTLRenderCommandEncoder, frame: FrameUniforms, camera: SIMD3<Double>) {
        guard !indices.isEmpty else { return }
        let buffers = state.withLockUnchecked { value -> (any MTLBuffer, any MTLBuffer)? in
            if value.buffer == nil {
                value.buffer = value.vertices.withUnsafeBytes { encoder.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
                value.indexBuffer = indices.withUnsafeBytes { encoder.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }
                value.buffer?.label = "MacPoly.Weights"
            }
            guard let vertices = value.buffer, let indexBuffer = value.indexBuffer else { return nil }
            return (vertices, indexBuffer)
        }
        guard let buffers else { return }
        var frame = frame
        // Pull every point a little toward the eye along its own ray. The picture stays the same,
        // but the colors win against the surface they lie on.
        let near = 1 - lift
        var place = matrix_identity_float4x4
        place.columns.0.x = near; place.columns.1.y = near; place.columns.2.z = near
        place.columns.3 = SIMD4(SIMD3<Float>(origin - camera) * near, 1)
        frame.viewProjMatrix = frame.viewProjMatrix * place
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
        encoder.setVertexBuffer(buffers.0, offset: 0, index: ShaderBufferIndex.vertices)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: indices.count, indexType: .uint32, indexBuffer: buffers.1, indexBufferOffset: 0)
    }
}
