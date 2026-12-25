import Foundation
import simd

/// Particles that look right from the first click. The app and the MCP tools offer the same ones.
public enum ParticleStarter: String, CaseIterable, Sendable {
    case sparks, droplets, snow, bubbles, embers, burst

    /// Everything but the frames, for an emitter of this size.
    /// - Parameter scale: Metres from the middle of the emitter to its far side. Speed follows its square root, as falling does.
    private func look(scale: Double) -> ParticleEmitter {
        func color(_ position: Double, _ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> ParticleEmitter.ColorStop {
            .init(position: position, color: [r, g, b, a])
        }
        let pace = scale.squareRoot(), degree = Double.pi / 180
        var p = ParticleEmitter()
        switch self {
        case .sparks:
            p.rate = 180
            p.speed = .init(3.4 * pace, variation: 0.45)
            p.life = .init(1.1, variation: 0.4)
            p.size = .init(0.045 * scale, variation: 0.5)
            (p.spread, p.gravity, p.drag, p.bounce, p.friction) = (35 * degree, 1, 0.4, 0.35, 0.3)
            p.sizeOverLife = [[0, 1], [1, 0.25]]
            p.colorOverLife = [color(0, 1, 0.9, 0.55), color(0.35, 1, 0.45, 0.06), color(0.8, 0.7, 0.07, 0.01), color(1, 0.25, 0.01, 0, 0)]
        case .droplets:
            p.rate = 240
            p.speed = .init(4.2 * pace, variation: 0.12)
            p.life = .init(1.8, variation: 0.15)
            p.size = .init(0.06 * scale, variation: 0.35)
            (p.spread, p.gravity, p.drag, p.bounce, p.friction) = (12 * degree, 1, 0.1, 0.15, 0.2)
            p.colorOverLife = [color(0, 0.35, 0.68, 1, 0.9), color(0.85, 0.5, 0.8, 1, 0.8), color(1, 0.7, 0.9, 1, 0)]
        case .snow:
            p.rate = 90
            p.speed = .init(0.25 * pace, variation: 0.5)
            p.life = .init(7, variation: 0.15)
            p.size = .init(0.035 * scale, variation: 0.45)
            (p.spread, p.gravity, p.drag, p.bounce, p.friction) = (.pi / 2, 0.12, 1.3, 0, 1)
            p.colorOverLife = [color(0, 0.92, 0.96, 1), color(0.9, 0.92, 0.96, 1), color(1, 0.92, 0.96, 1, 0)]
            p.hit = .stick
        case .bubbles:
            p.rate = 28
            p.speed = .init(0.45 * pace, variation: 0.4)
            p.life = .init(4, variation: 0.3)
            p.size = .init(0.12 * scale, variation: 0.6)
            (p.spread, p.gravity, p.drag) = (50 * degree, -0.07, 0.9)
            p.sizeOverLife = [[0, 0], [0.15, 1], [1, 1.15]]
            p.colorOverLife = [color(0, 0.6, 0.88, 1, 0.45), color(0.96, 0.75, 0.93, 1, 0.4), color(1, 1, 1, 1, 0)]
            p.hit = .ignore
        case .embers:
            p.rate = 45
            p.speed = .init(0.5 * pace, variation: 0.6)
            p.life = .init(3, variation: 0.4)
            p.size = .init(0.035 * scale, variation: 0.6)
            (p.spread, p.gravity, p.drag) = (45 * degree, -0.09, 0.9)
            p.sizeOverLife = [[0, 0.4], [0.15, 1], [1, 0.2]]
            p.colorOverLife = [color(0, 1, 0.7, 0.2), color(0.5, 1, 0.25, 0.03), color(1, 0.35, 0.02, 0, 0)]
            p.hit = .ignore
        case .burst:
            p.rate = 0
            p.burst = 600
            p.speed = .init(5.5 * pace, variation: 0.5)
            p.life = .init(1.6, variation: 0.4)
            p.size = .init(0.06 * scale, variation: 0.6)
            (p.spread, p.gravity, p.drag, p.bounce, p.friction) = (30 * degree, 1, 1.1, 0.35, 0.4)
            p.sizeOverLife = [[0, 1], [0.6, 0.8], [1, 0]]
            p.colorOverLife = [color(0, 1, 0.8, 0.35), color(0.4, 1, 0.3, 0.08), color(1, 0.3, 0.06, 0.03, 0.4)]
        }
        (p.speed.value, p.size.value) = (Self.round(p.speed.value), Self.round(p.size.value))
        return p
    }

    /// Two digits, so that the fields show plain numbers.
    private static func round(_ value: Double) -> Double {
        let step = pow(10, floor(log10(value)) - 1)
        return step >= 1 ? (value / step).rounded() * step : (value / step).rounded() / (1 / step).rounded()
    }

    /// Born one after another rather than all at once.
    public var flows: Bool { self != .burst }

    /// Settings for an emitter. What flows starts one life early, so that the first frame shows it already.
    /// What the artist chose about the emitter itself stays: where particles are born, what they are and their seed.
    public func settings(scale: Double, frames: ClosedRange<Int>, fps: Double, keeping old: ParticleEmitter? = nil) -> ParticleEmitter {
        var next = look(scale: min(max(scale.isFinite ? scale : 1, 0.01), 100))
        let life = next.life.value * (1 + next.life.variation), rate = fps.isFinite ? min(max(fps, 1), 240) : 24
        next.startFrame = frames.lowerBound - (flows ? Int((life * rate).rounded(.up)) : 0)
        next.endFrame = min(frames.upperBound, next.startFrame + ParticleEmitter.maximumFrames - 1)
        guard let old else { return next }
        (next.isEnabled, next.showsEmitter, next.origin, next.look) = (old.isEnabled, old.showsEmitter, old.origin, old.look)
        (next.seed, next.substeps) = (old.seed, old.substeps)
        return next
    }

    /// The starter that these settings still follow, whatever the size of the emitter was. Nil once one of them changed.
    public static func matching(_ settings: ParticleEmitter) -> ParticleStarter? {
        allCases.first { starter in
            let unit = starter.look(scale: 1), scale = settings.size.value / unit.size.value
            var wanted = starter.look(scale: scale), given = settings
            // Both were rounded to two digits.
            guard abs(given.speed.value - wanted.speed.value) <= 0.08 * wanted.speed.value else { return false }
            (wanted.speed.value, wanted.size.value) = (given.speed.value, given.size.value)
            (given.isEnabled, given.showsEmitter, given.origin, given.look) = (wanted.isEnabled, wanted.showsEmitter, wanted.origin, wanted.look)
            (given.seed, given.substeps, given.startFrame, given.endFrame) = (wanted.seed, wanted.substeps, wanted.startFrame, wanted.endFrame)
            return given == wanted
        }
    }
}

extension ParticleEmitter {
    /// About how many are alive at the busiest moment.
    public func expectedAlive(fps: Double) -> Double {
        let seconds = Double(endFrame - startFrame + 1) / max(fps, 1)
        return Double(burst) + rate * min(life.value, seconds)
    }
}

extension ForceField {
    /// A first version of this kind that can be seen to work at the size of a room.
    public static func starting(as kind: Kind) -> ForceField {
        switch kind {
        case .wind: ForceField(kind: .wind, strength: 5)
        case .vortex: ForceField(kind: .vortex, strength: 5, radius: 4)
        case .attraction: ForceField(kind: .attraction, strength: 12, radius: 5)
        case .turbulence: ForceField(kind: .turbulence, strength: 3, scale: 1.5)
        }
    }

    /// The same field as another kind. Strengths of another unit start over, and so does a reach that the new kind should not be without.
    public func changing(to kind: Kind) -> ForceField {
        guard kind != self.kind else { return self }
        var next = Self.starting(as: kind)
        (next.affects, next.seed, next.falloff) = (affects, seed, falloff)
        if let radius { next.radius = radius }
        return next
    }
}

extension DocumentSnapshot {
    /// The authored mesh of an object in the world, before modifiers and whatever the playhead shows.
    public func authoredBounds(of id: ObjectID) -> BoundingBox3d? {
        guard let mesh = objects[id]?.kind.meshData?.meshID, let box = meshes[mesh]?.bounds, box.isValid else { return nil }
        let world = worldMatrix(objectID: id)
        return BoundingBox3d(points: (0..<8).map { corner in
            world.transformPoint([corner & 1 == 0 ? box.min.x : box.max.x, corner & 2 == 0 ? box.min.y : box.max.y, corner & 4 == 0 ? box.min.z : box.max.z])
        })
    }

    /// The size that `ParticleStarter` asks for.
    public func emitterScale(of id: ObjectID) -> Double {
        guard let size = authoredBounds(of: id)?.extents, size.isFinite, size.max() > 0 else { return 1 }
        return size.max() / 2
    }
}
