import Metal
import PolyCore
import PolyEvaluation
import simd

/// Same layout as `CloseShadow` in the shaders.
struct CloseShadowUniforms {
    var place = SIMD4<Float>.zero
    var fit = SIMD4<Float>.zero
}

/// A second shadow map around the drawn figure in the middle of the view. The large map covers the whole scene, where one
/// pixel can be wider than a thumb, too coarse for lace, straps and locks of hair.
public struct CloseShadow {
    let texture: any MTLTexture
    let area: Area

    /// The part of the large map that the close one covers.
    struct Area: Equatable {
        /// Middle and half size, from -1 to 1 across the large map.
        let center: SIMD2<Float>
        let half: Float

        /// Brings a place in the large map to the close one.
        var crop: simd_float4x4 {
            simd_float4x4(rows: [SIMD4(1 / half, 0, 0, -center.x / half), SIMD4(0, 1 / half, 0, -center.y / half),
                                 SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)])
        }

        func uniforms(light: simd_float4x4) -> CloseShadowUniforms {
            func row(_ k: Int) -> Float { simd_length(SIMD3(light.columns.0[k], light.columns.1[k], light.columns.2[k])) }
            let texel = 2 * half / max(row(0), 1e-12) / Float(ShaderConstants.shadowMapSize)
            return CloseShadowUniforms(place: SIMD4(1 / half, 1 / half, -center.x / half, -center.y / half),
                                       fit: SIMD4(texel * row(2), texel * 1.5, 1 / Float(ShaderConstants.shadowMapSize), 1))
        }
    }

    /// Nil when nothing drawn is in view, or when the large map is about as fine.
    static func area(packet: RenderPacket, maps: SurfaceMaps, light: simd_float4x4, forRender: Bool) -> Area? {
        guard maps.hasInk, packet.sceneBounds.isValid else { return nil }
        let eye = packet.cameraPositionWorld, whole = packet.sceneBounds.diagonal
        let view = packet.activeCamera.viewProjMatrix, zoom = packet.activeCamera.projMatrix.columns.1.y
        var found: [(bounds: BoundingBox3d, weight: Double)] = []
        for instance in packet.instances where forRender ? instance.renderVisible : instance.viewportVisible {
            let bounds = instance.worldBounds
            guard bounds.isValid, bounds.diagonal < 0.4 * whole, instance.materialSlots.contains(where: { id in
                id.flatMap { maps.materials[$0]?.anime }.map { $0.tones > 1 && $0.receivedShadow > 0 } ?? false
            }) else { continue }
            let c = bounds.center, clip = view * SIMD4(c.x, c.y, c.z, 1)
            guard clip.w > 1e-6 else { continue }
            let at = SIMD2(clip.x, clip.y) / clip.w, size = abs(zoom) * bounds.diagonal / 2 / clip.w
            guard max(abs(at.x), abs(at.y)) < 1 + size else { continue }
            found.append((bounds, pow(min(size, 1), 2) / (1 + 2 * simd_length_squared(at))))
        }
        guard let first = found.max(by: { $0.weight < $1.weight })?.bounds else { return nil }
        // A figure is made of many parts. Take in what is near the largest one while the whole stays compact.
        var all = first
        let most = 2.2 * first.diagonal
        for part in found.map(\.bounds).sorted(by: { simd_distance($0.center, first.center) < simd_distance($1.center, first.center) }) {
            let both = BoundingBox3d(min: simd_min(all.min, part.min), max: simd_max(all.max, part.max))
            if both.diagonal <= most { all = both }
        }
        var low = SIMD2<Float>(repeating: .infinity), high = -low
        for k in 0..<8 {
            let corner = SIMD3(k & 1 == 0 ? all.min.x : all.max.x, k & 2 == 0 ? all.min.y : all.max.y, k & 4 == 0 ? all.min.z : all.max.z) - eye
            let p = light * SIMD4(SIMD3<Float>(corner), 1)
            (low, high) = (simd_min(low, SIMD2(p.x, p.y)), simd_max(high, SIMD2(p.x, p.y)))
        }
        // Fixed steps of size and place keep the edges of shadows still while a figure moves.
        let needed = max(high.x - low.x, high.y - low.y) / 2 * 1.06
        guard needed > 0, needed.isFinite else { return nil }
        let half = pow(2, (log2(needed) * 4).rounded(.up) / 4)
        guard half < 0.6 else { return nil }
        let step = 2 * half / Float(ShaderConstants.shadowMapSize)
        return Area(center: ((low + high) / 2 / step).rounded(.toNearestOrAwayFromZero) * step, half: half)
    }
}
