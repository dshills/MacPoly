import Foundation
import PolyCore
import simd

/// The force fields of a scene at one moment. Build it again for each step, from places sampled at that step.
struct ForceSampler: Sendable {
    private struct Field {
        var kind: ForceField.Kind
        var targets: UInt8
        var strength: Double
        var radius: Double
        var falloff: Double
        var position: SIMD3<Double>
        /// Wind: where it blows. Vortex: what it turns about.
        var axis: SIMD3<Double>
        var frequency: Double
        var seed: UInt64
    }

    private let fields: [Field]

    /// Objects with a force in the open scene, ordered by ID so that the outliner's order cannot change a result.
    static func sources(in snapshot: DocumentSnapshot) -> [ObjectID] {
        snapshot.objects.values.filter { object in
            guard let force = object.forceField else { return false }
            return force.strength != 0 && !force.affects.isEmpty && snapshot.belongsToSelectedScene(object.id)
        }.map(\.id).sorted()
    }

    /// Fields without a valid place in `worlds` are left out.
    init(_ snapshot: DocumentSnapshot, worlds: [ObjectID: simd_double4x4]) {
        fields = Self.sources(in: snapshot).compactMap { id in
            guard let force = snapshot.objects[id]?.forceField, let world = worlds[id], world.isFinite else { return nil }
            let along = force.kind == .wind ? -world.columns.2 : world.columns.1
            let axis = SIMD3(along.x, along.y, along.z), length = simd_length(axis)
            let needsAxis = force.kind == .wind || force.kind == .vortex
            guard !needsAxis || length > 1e-12 else { return nil }
            return Field(kind: force.kind, targets: force.affects.reduce(0) { $0 | Self.bit($1) }, strength: force.strength,
                         radius: force.radius ?? .infinity, falloff: force.falloff,
                         position: SIMD3(world.columns.3.x, world.columns.3.y, world.columns.3.z), axis: needsAxis ? axis / length : .zero,
                         frequency: 1 / force.scale, seed: force.seed)
        }
    }

    private static func bit(_ target: ForceField.Target) -> UInt8 {
        switch target {
        case .particles: 1
        case .rigid: 2
        case .cloth: 4
        case .soft: 8
        }
    }

    func affects(_ target: ForceField.Target) -> Bool { fields.contains { $0.targets & Self.bit(target) != 0 } }

    /// `air` is how fast the air moves at a point, in metres per second. Drag carries things along with it.
    /// `push` is an acceleration that acts whatever the drag is. The scene's own wind is not included.
    func at(_ p: SIMD3<Double>, time: Double, for target: ForceField.Target) -> (air: SIMD3<Double>, push: SIMD3<Double>) {
        var air = SIMD3<Double>.zero, push = SIMD3<Double>.zero
        let bit = Self.bit(target)
        for field in fields where field.targets & bit != 0 {
            let away = p - field.position, distance = simd_length(away)
            guard distance < field.radius else { continue }
            var strength = field.strength
            if field.radius.isFinite, field.falloff > 0 {
                let left = 1 - distance / field.radius
                strength *= field.falloff == 1 ? left : pow(left, field.falloff)
            }
            switch field.kind {
            case .wind: air += field.axis * strength
            case .vortex:
                let turn = simd_cross(field.axis, away), size = simd_length(turn)
                if size > 1e-9 { air += turn / size * strength }
            case .attraction:
                if distance > 1e-9 { push -= away / distance * strength }
            case .turbulence: air += ForceNoise.swirl(p * field.frequency, time: time, seed: field.seed) * strength
            }
        }
        return (air, push)
    }
}

/// Smooth noise that is the same on every run.
enum ForceNoise {
    /// A flow without sources or sinks. Its speed is about 1 on average, and it changes over a second or so.
    static func swirl(_ p: SIMD3<Double>, time: Double, seed: UInt64) -> SIMD3<Double> {
        let drift = SIMD3(0.31, 0.47, 0.23) * time
        // The cross product of two gradients has no divergence.
        return simd_cross(slope(p + drift, seed: seed), slope(p - drift + 19.19, seed: seed ^ 0x9e37_79b9_7f4a_7c15)) * 1.6
    }

    private static func hash(_ x: Int64, _ y: Int64, _ z: Int64, _ seed: UInt64) -> UInt64 {
        var h = seed &+ UInt64(bitPattern: x) &* 0x9e37_79b9_7f4a_7c15
        h ^= UInt64(bitPattern: y) &* 0xc2b2_ae3d_27d4_eb4f
        h = (h ^ (h >> 29)) &* 0xbf58_476d_1ce4_e5b9
        h ^= UInt64(bitPattern: z) &* 0x1656_67b1_9e37_79f9
        h = (h ^ (h >> 32)) &* 0x94d0_49bb_1331_11eb
        return h ^ (h >> 31)
    }

    /// The gradient of a value noise with a smooth second derivative.
    private static func slope(_ p: SIMD3<Double>, seed: UInt64) -> SIMD3<Double> {
        // Far away there is no detail left to resolve.
        guard simd_reduce_max(simd_abs(p)) < 1e12 else { return .zero }
        let cell = floor(p), f = p - cell
        let x = Int64(cell.x), y = Int64(cell.y), z = Int64(cell.z)
        let u = f * f * f * (f * (f * 6 - 15) + 10), d = f * f * (f * (f - 2) + 1) * 30
        func value(_ i: Int64, _ j: Int64, _ k: Int64) -> Double { Double(hash(x &+ i, y &+ j, z &+ k, seed) >> 11) * 0x1p-52 - 1 }
        let a = value(0, 0, 0), b = value(1, 0, 0), c = value(0, 1, 0), e = value(1, 1, 0)
        let g = value(0, 0, 1), h = value(1, 0, 1), i = value(0, 1, 1), j = value(1, 1, 1)
        func mix(_ s: Double, _ t: Double, _ w: Double) -> Double { s + (t - s) * w }
        let dx = mix(mix(b - a, e - c, u.y), mix(h - g, j - i, u.y), u.z)
        let dy = mix(mix(c - a, e - b, u.x), mix(i - g, j - h, u.x), u.z)
        let dz = mix(mix(g - a, h - b, u.x), mix(i - c, j - e, u.x), u.y)
        return SIMD3(dx, dy, dz) * d
    }
}
