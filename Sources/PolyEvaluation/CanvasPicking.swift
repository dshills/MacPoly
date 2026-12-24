import Foundation
import PolyCore
import simd

/// Finds bones under the pointer. A bone is a line on screen, so a click near it is enough at every zoom.
public struct BonePicker: Sendable {
    public let bones: [EvaluatedBoneSegment]
    public let viewProjection: simd_double4x4
    public let viewport: SIMD2<Double>
    /// How far from the line a click may land, in points.
    public static let reach = 11.0

    public init(bones: [EvaluatedBoneSegment], viewProjection: simd_double4x4, viewport: SIMD2<Double>) {
        self.bones = bones
        self.viewProjection = viewProjection
        self.viewport = viewport
    }

    private func screen(_ p: SIMD3<Double>) -> SIMD3<Double>? {
        CameraMath.project(worldPoint: p, viewProjection: viewProjection, viewportSize: viewport)
    }

    /// The closest bone. Where bones meet, the one whose middle is nearer wins, and then the one in front.
    public func bone(at point: SIMD2<Double>) -> JointID? {
        var best: (id: JointID, distance: Double, depth: Double)?
        for bone in bones {
            guard let a = screen(bone.headWorld), let b = screen(bone.tailWorld) else { continue }
            let from = SIMD2(a.x, a.y), along = SIMD2(b.x, b.y) - from, length = simd_length_squared(along)
            let share = length > 1e-9 ? min(1, max(0, simd_dot(point - from, along) / length)) : 0
            guard simd_distance(point, from + along * share) <= Self.reach else { continue }
            let inner = min(0.88, max(0.12, share))
            let distance = simd_distance(point, from + along * inner), depth = a.z + (b.z - a.z) * share
            if let old = best {
                if distance > old.distance + 1.5 { continue }
                if distance > old.distance - 1.5, depth >= old.depth { continue }
            }
            best = (bone.jointID, distance, depth)
        }
        return best?.id
    }

    /// Bones whose middle lies in a rectangle.
    public func bones(from low: SIMD2<Double>, to high: SIMD2<Double>) -> Set<JointID> {
        Set(bones.filter { bone in
            guard let p = screen((bone.headWorld + bone.tailWorld) / 2) else { return false }
            return p.x >= low.x && p.x <= high.x && p.y >= low.y && p.y <= high.y
        }.map(\.jointID))
    }
}

/// Finds the middle of a body under the pointer, so that a marker lands inside an arm and not on its skin.
public struct BodyProbe: Sendable {
    private let index: MeshSurfaceIndex
    private let size: Double

    public init(mesh: MeshHandle, world: simd_double4x4) throws {
        guard mesh.faceCount > 0 else { throw PolyCoreError.invalidOperation("The mesh has no faces.") }
        index = try mesh.makeSurfaceIndex(targetToSource: world).get()
        let box = BoundingBox3d(points: mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) })
        size = max(simd_length(box.extents), 1e-9)
    }

    /// Halfway between where the ray enters and leaves the first part it meets. Nil beside the body.
    public func middle(origin: SIMD3<Double>, direction: SIMD3<Double>) -> SIMD3<Double>? {
        guard let way = direction.normalized(), let entry = index.raycast(origin: origin, direction: way) else { return nil }
        // An open mesh may have no far side. The place on the skin is then the best answer.
        guard let exit = index.raycast(origin: entry.point + way * size * 1e-5, direction: way) else { return entry.point }
        return (entry.point + exit.point) / 2
    }
}
