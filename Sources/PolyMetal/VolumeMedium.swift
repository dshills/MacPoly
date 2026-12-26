import Foundation
import PolyCore
import PolyEvaluation
import simd

/// One volume as every renderer sees it. The layout matches `SmokeVolume` in `VolumeShaderSource`.
struct VolumeMedium {
    /// Takes a position to the box, where each side runs from 0 to 1.
    var toBox: simd_float4x4
    /// rgb: share of the removed light that scatters on. w: light removed per metre at density 1.
    var color: SIMD4<Float>
    /// rgb: light given off per metre by the hottest flames. w: where light scatters to, from -1 to 1.
    var hot: SIMD4<Float>
    /// rgb: how steeply that light fades in cooler flames. w: blend between the two stored frames.
    var cool: SIMD4<Float>
    /// xyz: how much detail there is along each side, which decides the steps. w: 1 for fog, 2 for fog in the shape of a mesh.
    var cells: SIMD4<Float>
    /// In fog, x: heights of falloff in the box, 0 for uniform. y: soft edge. z: noise. In a bake, xyz: how wide gas thins out in front of open sides, w: how uneven.
    var fog: SIMD4<Float>
    /// xyz: patches of noise along each side, in fog or for the tongues in flames. w: how much cooler it is between tongues.
    var noiseScale: SIMD4<Float>
    /// xyz: how far the noise has moved. w: the light of other flames that a flame takes away per metre.
    var noiseShift: SIMD4<Float>
    /// x: lights that reach it, one bit each. y: seed of the noise. w: open sides of a bake, one bit
    /// each for left, right, bottom, top, back and front.
    var mask: SIMD4<UInt32>
    /// rgb: light that the hottest flames throw on what is around them, per metre. w: 0 when that is the light they are drawn with.
    var around: SIMD4<Float>
    /// xyz: where a small flame begins in the box. w: how wide it is there to each side, in tongues. 0 for everything else.
    var foot: SIMD4<Float>

    static let empty = VolumeMedium(toBox: matrix_identity_float4x4, color: .zero, hot: .zero, cool: .zero, cells: .one, fog: .zero,
                                    noiseScale: .zero, noiseShift: .zero, mask: .zero, around: .zero, foot: .zero)
}

/// The volumes of one picture. The layout matches `SmokeSet` in `VolumeShaderSource`.
struct VolumeSet {
    /// x: count. y: most steps along a view or bounce ray in one volume. z: the same for a shadow ray.
    var info: SIMD4<UInt32>
    var volumes: (VolumeMedium, VolumeMedium, VolumeMedium, VolumeMedium, VolumeMedium, VolumeMedium, VolumeMedium, VolumeMedium)

    /// `smooth` hides the cells of a bake for about twice the work. A picture that has to keep up with a moving view does without.
    init(_ list: [VolumeMedium], steps: Int, shadowSteps: Int, smooth: Bool) {
        info = [UInt32(list.count), UInt32(steps), UInt32(shadowSteps), smooth ? 1 : 0]
        func at(_ index: Int) -> VolumeMedium { index < list.count ? list[index] : .empty }
        volumes = (at(0), at(1), at(2), at(3), at(4), at(5), at(6), at(7))
    }
}

extension EvaluatedVolume {
    /// The volumes that one picture shows, at most eight, in outliner order. Smoke that was never baked shows nothing.
    static func drawn(in packet: RenderPacket, forRender: Bool) -> [(volume: EvaluatedVolume, medium: VolumeMedium)] {
        drawn(in: packet, forRender: forRender, origin: packet.cameraPositionWorld)
    }

    /// `origin` is the world position that the renderer calls zero.
    static func drawn(in packet: RenderPacket, forRender: Bool, origin: SIMD3<Double>) -> [(volume: EvaluatedVolume, medium: VolumeMedium)] {
        guard !packet.volumes.isEmpty else { return [] }
        return Array(packet.volumes.lazy.filter { forRender ? $0.renderVisible : $0.viewportVisible }
            .compactMap { volume in volume.medium(origin: origin).map { (volume, $0) } }.prefix(SceneVolume.maximumVisible))
    }

    func medium(origin: SIMD3<Double>) -> VolumeMedium? {
        let look = volume.look, size = volume.size
        guard volume.holdsCells ? bake != nil : true, look.density > 0 || (look.glow > 0 && bake != nil) else { return nil }
        var box = matrix_identity_double4x4
        box.columns = (SIMD4(size.x, 0, 0, 0), SIMD4(0, size.y, 0, 0), SIMD4(0, 0, size.z, 0), SIMD4(-size / 2, 1))
        var shift = matrix_identity_double4x4
        shift.columns.3 = SIMD4(origin, 1)
        let inverse = (world * box).inverse * shift
        guard inverse.isFinite else { return nil }
        let c = inverse.columns
        var medium = VolumeMedium.empty
        medium.toBox = simd_float4x4(columns: (SIMD4<Float>(c.0), SIMD4<Float>(c.1), SIMD4<Float>(c.2), SIMD4<Float>(c.3)))
        // Values can overflow on their way to 32 bits, for a box squeezed to nothing.
        guard (0..<4).allSatisfy({ medium.toBox[$0].x.isFinite && medium.toBox[$0].y.isFinite && medium.toBox[$0].z.isFinite }) else { return nil }
        medium.color = SIMD4(SIMD3<Float>(look.color), Float(look.density))
        medium.hot.w = Float(look.anisotropy)
        medium.mask = [.max, 0, 0, 0]
        if let fog = volume.fog {
            medium.cells = [1, 1, 1, 1]
            if fog.falloff == .height {
                medium.fog.x = Float(size.y / fog.height)
                medium.cells.y = Float(max(1, min(64, (size.y / fog.height * 8).rounded(.up))))
            }
            if fog.edge > 0 {
                medium.fog.y = Float(fog.edge)
                let detail = Float(max(12, min(64, 12 / fog.edge)))
                medium.cells = SIMD4(simd_max(medium.cells.xyz, SIMD3(repeating: detail)), 1)
            }
            if fog.noise > 0 {
                medium.fog.z = Float(fog.noise)
                let scale = size / fog.noiseSize
                medium.noiseScale = SIMD4(SIMD3<Float>(scale), 0)
                // The noise repeats after 1,024 patches, so a long drift keeps its precision.
                let moved = fog.drift * seconds / fog.noiseSize
                medium.noiseShift = SIMD4(SIMD3<Float>(-(moved - (moved / 1024).rounded(.down) * 1024)), 0)
                medium.cells = SIMD4(simd_max(medium.cells.xyz, SIMD3<Float>(simd_min(scale * 4, SIMD3(repeating: 256)))), 1)
            }
            medium.mask.y = fog.seed
            if fog.isShaped, let bake {
                medium.cells = SIMD4(simd_max(medium.cells.xyz, SIMD3<Float>(Float(bake.dimensions.x), Float(bake.dimensions.y), Float(bake.dimensions.z))), 2)
            }
        } else if let bake {
            medium.cells = SIMD4(Float(bake.dimensions.x), Float(bake.dimensions.y), Float(bake.dimensions.z), 0)
            medium.cool.w = Float(bake.place(at: frame).blend)
            // A fifth of the box or six cells, whichever is wider, but never more than a quarter. It begins up to a tenth further in.
            medium.fog = SIMD4(simd_min(SIMD3(repeating: 0.25), simd_max(SIMD3(repeating: 0.2), 6 / medium.cells.xyz)), 0.1)
            let open = volume.simulation?.openSides ?? []
            for (bit, side) in [GasSettings.Side.left, .right, .bottom, .top, .back, .front].enumerated() where open.contains(side) { medium.mask.w |= 1 << UInt32(bit) }
            if look.glow > 0 {
                let glow = Float(look.glow)
                medium.hot = SIMD4(Self.fireColor(kelvin: look.temperature) * glow, medium.hot.w)
                if volume.lightsSurroundings { medium.around = SIMD4(medium.hot.xyz * Float(look.firelight * FireLight.strength), 1) }
                medium.cool = SIMD4(Self.fireFade(kelvin: look.temperature), medium.cool.w)
                // Tongues belong to the box: a 44th of it wide, and nearly seven times as tall. They rise as fast as hot gas in a flame
                // of this height, but never so fast that they jump from frame to frame. Before and after the bake they stand still.
                let wide = size.max() / 44, scale = size / SIMD3(wide, wide * 6.6, wide)
                let last = Double(bake.startFrame + bake.frameCount - 1), held = min(max(frame, Double(bake.startFrame)), last)
                let moved = abs(frame) > 1e-9 ? seconds * held / frame * min(1.2, 0.4 * (9.81 / size.y).squareRoot()) * scale.y : 0
                medium.noiseScale = SIMD4(SIMD3<Float>(scale), Float(look.flameDetail))
                if look.flameDetail > 0 { medium.cells = SIMD4(simd_max(medium.cells.xyz, SIMD3<Float>(scale * 2)), 0) }
                if look.flameDetail > 0 { medium.foot = VolumeFoot.of(bake).packed(tongues: SIMD2(Float(scale.x), Float(scale.z))) }
                medium.noiseShift = SIMD4(0, moved.isFinite ? -Float(moved - (moved / 1024).rounded(.down) * 1024) : 0, 0, 10)
            }
        }
        return medium
    }

    /// Linear sRGB color of a body this hot, with a brightness of 1.
    static func fireColor(kelvin: Double) -> SIMD3<Float> {
        let light = fireLight(kelvin: kelvin)
        return light.brightness > 0 ? SIMD3<Float>(light.color / light.brightness) : .zero
    }

    /// How steeply each color fades: at `kelvin / t` of the temperature, light is down by exp(-fade * (t - 1)).
    static func fireFade(kelvin: Double) -> SIMD3<Float> {
        let hot = fireLight(kelvin: kelvin).color, half = fireLight(kelvin: kelvin / 2).color
        var fade = SIMD3<Float>.zero
        for i in 0..<3 where hot[i] > 0 { fade[i] = Float(half[i] > 0 ? min(200, max(0, log(hot[i] / half[i]))) : 200) }
        return fade
    }

    private static func fireLight(kelvin: Double) -> (color: SIMD3<Double>, brightness: Double) {
        func bell(_ x: Double, _ middle: Double, _ below: Double, _ above: Double) -> Double {
            let t = (x - middle) / (x < middle ? below : above)
            return exp(-0.5 * t * t)
        }
        // Planck's law over visible light, with the fits of the CIE 1931 observer by Wyman and others.
        var xyz = SIMD3<Double>.zero
        for nanometres in stride(from: 380.0, through: 780.0, by: 10) {
            let power = pow(nanometres / 560, -5) / (exp(min(700, 1.4388e7 / (nanometres * kelvin))) - 1)
            xyz += power * SIMD3(1.056 * bell(nanometres, 599.8, 37.9, 31) + 0.362 * bell(nanometres, 442, 16, 26.7) - 0.065 * bell(nanometres, 501.1, 20.4, 26.2),
                                 0.821 * bell(nanometres, 568.8, 46.9, 40.5) + 0.286 * bell(nanometres, 530.9, 16.3, 31.1),
                                 1.217 * bell(nanometres, 437, 11.8, 36) + 0.681 * bell(nanometres, 459, 26, 13.8))
        }
        let rgb = SIMD3(3.2406 * xyz.x - 1.5372 * xyz.y - 0.4986 * xyz.z, -0.9689 * xyz.x + 1.8758 * xyz.y + 0.0415 * xyz.z,
                        0.0557 * xyz.x - 0.2040 * xyz.y + 1.0570 * xyz.z)
        return (simd_max(rgb, .zero), xyz.y)
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}
