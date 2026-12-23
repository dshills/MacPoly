import Foundation
import PolyCore
import simd

/// One volume of a scene at one moment, ready to draw.
public struct EvaluatedVolume: Sendable, Equatable {
    public let objectID: ObjectID
    /// Takes the box, which runs from -size/2 to size/2, to the world.
    public let world: simd_double4x4
    public let volume: SceneVolume
    /// Nil for fog, and for smoke or fire that has never been baked.
    public let bake: VolumeBake?
    /// The scene frame at the rate of the bake. `VolumeBake.place(at:)` turns it into two stored frames and a blend.
    public let frame: Double
    /// Scene time in seconds, which moves the noise of fog.
    public let seconds: Double
    public let viewportVisible: Bool
    public let renderVisible: Bool

    public init(objectID: ObjectID, world: simd_double4x4, volume: SceneVolume, bake: VolumeBake? = nil, frame: Double = 0, seconds: Double = 0,
                viewportVisible: Bool = true, renderVisible: Bool = true) {
        self.objectID = objectID
        self.world = world
        self.volume = volume
        self.bake = bake
        self.frame = frame
        self.seconds = seconds
        self.viewportVisible = viewportVisible
        self.renderVisible = renderVisible
    }

    /// The corners of the box in the world.
    public var corners: [SIMD3<Double>] {
        (0..<8).map { index in
            let half = volume.size / 2
            let p = world * SIMD4(index & 1 == 0 ? -half.x : half.x, index & 2 == 0 ? -half.y : half.y, index & 4 == 0 ? -half.z : half.z, 1)
            return SIMD3(p.x, p.y, p.z)
        }
    }

    public var worldBounds: BoundingBox3d { corners.reduce(.empty) { $0.union(BoundingBox3d(min: $1, max: $1)) } }

    static func all(in snapshot: DocumentSnapshot, worlds: [ObjectID: simd_double4x4], clipID: ClipID?, tick: Int64) -> [EvaluatedVolume] {
        guard snapshot.objects.values.contains(where: { $0.volume != nil }) else { return [] }
        let rate = clipID.flatMap { snapshot.clips[$0]?.preciseFPS } ?? 24
        return snapshot.objectOrder.compactMap { id in
            guard let volume = snapshot.objects[id]?.volume, let world = worlds[id], snapshot.belongsToSelectedScene(id) else { return nil }
            let viewport = snapshot.effectiveViewportVisible(objectID: id), render = snapshot.effectiveRenderVisible(objectID: id)
            guard viewport || render else { return nil }
            let bake = snapshot.volumeBakes[id]
            return EvaluatedVolume(objectID: id, world: world, volume: volume, bake: bake, frame: frame(of: tick, fps: bake?.fps ?? rate),
                                   seconds: TimeClock.ticksToSeconds(tick), viewportVisible: viewport, renderVisible: render)
        }
    }

    /// Fractional rates round to whole ticks. A whole frame must still show exactly that frame.
    static func frame(of tick: Int64, fps: Double) -> Double {
        let frame = Double(tick) * fps / Double(TimeClock.ticksPerSecond), whole = frame.rounded()
        return abs(frame - whole) <= fps / Double(TimeClock.ticksPerSecond) + abs(frame) * 1e-12 ? whole : frame
    }
}
