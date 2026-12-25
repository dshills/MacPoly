import Foundation
import PolyCore
import PolyGeometry
import simd

/// What somebody looks at from a place: how far away it is, so that the view can turn and zoom around it.
/// A painted sky, a ground or the walls of a room may be part of the scene, but they are not what the view turns around.
public struct ViewSubject: Sendable, Equatable {
    /// Meters along the line of sight.
    public let depth: Double
    /// Nothing but sky, ground or walls is in the middle of the picture.
    public let isBackdrop: Bool

    /// Where the view stands. `back` points from the subject to the eye and has the length 1.
    public struct Place: Sendable {
        let eye, forward, right, up: SIMD3<Double>
        /// Half of the picture's width, seen from one meter away.
        let half: Double

        public init?(eye: SIMD3<Double>, back: SIMD3<Double>, focalLengthMM: Double) {
            let side = simd_cross(abs(back.y) > 0.999 ? SIMD3(0, 0, -1) : SIMD3(0, 1, 0), back)
            guard simd_length(side) > 1e-9, simd_length(side).isFinite, eye.x.isFinite, eye.y.isFinite, eye.z.isFinite else { return nil }
            self.eye = eye
            forward = -back
            right = simd_normalize(side)
            up = simd_cross(back, right)
            half = tan(CameraMath.horizontalFOVRadians(focalLengthMM: focalLengthMM) * 0.5)
        }

        /// How far to the side, how far up and how deep.
        func local(_ p: SIMD3<Double>) -> SIMD3<Double> {
            let d = p - eye
            return SIMD3(simd_dot(d, right), simd_dot(d, up), simd_dot(d, forward))
        }

        /// The part of the picture's half width between the middle and the nearest point of a box. More than 1 is outside.
        func offset(of box: BoundingBox3d) -> Double {
            let middle = local(box.center), reach = box.diagonal * 0.5
            guard middle.z > 0 else { return .infinity }
            return max(0, simd_length(SIMD2(middle.x, middle.y)) - reach) / (middle.z * half)
        }
    }

    private struct Thing { let box: BoundingBox3d; let isBackdrop: Bool }

    private static func isBackdrop(_ box: BoundingBox3d, from eye: SIMD3<Double>, in scene: BoundingBox3d) -> Bool {
        box.contains(eye) || box.diagonal > scene.diagonal * 0.5
    }

    private static func things(in packet: RenderPacket, from eye: SIMD3<Double>) -> [Thing] {
        packet.instances.filter { $0.viewportVisible && $0.worldBounds.isValid && !isSeeThrough($0, packet) }
            .map { Thing(box: $0.worldBounds, isBackdrop: isBackdrop($0.worldBounds, from: eye, in: packet.sceneBounds)) }
    }

    /// Dust, fog cards and window panes let the view through. A bottle or a crystal is something to look at.
    private static func isSeeThrough(_ material: MaterialResource?, _ box: BoundingBox3d) -> Bool {
        guard let material else { return false }
        if material.alphaMode == .blend { return true }
        guard material.transmissionFactor > 0.3 else { return false }
        let size = box.max - box.min
        return size.min() < size.max() * 0.05
    }

    private static func isSeeThrough(_ instance: RenderInstance, _ packet: RenderPacket) -> Bool {
        !instance.materialSlots.isEmpty && instance.materialSlots.allSatisfy { isSeeThrough($0.flatMap { packet.materials[$0] }, instance.worldBounds) }
    }

    /// Looks through the middle of the picture with nine lines of sight, so that a gap between two things does not lead to the sky.
    /// More of them cross the rest of the picture. When a good part of it stands much closer than the middle, that is the
    /// subject, such as two fighters with the moon between them.
    public static func find(from place: Place, in packet: RenderPacket) -> ViewSubject? {
        func way(_ x: Double, _ y: Double) -> SIMD3<Double> { place.forward + (place.right * x + place.up * y) * place.half }
        let steps = [0.0, -0.12, 0.12], heart = steps.count * steps.count
        let rays = steps.flatMap { y in steps.map { way($0, y) } }
            + [-0.36, -0.18, 0.0, 0.18, 0.36].flatMap { y in [-0.7, -0.45, -0.22, 0.0, 0.22, 0.45, 0.7].map { way($0, y) } }
        var nearest = [(depth: Double, isBackdrop: Bool)](repeating: (.infinity, false), count: rays.count)

        func look(_ instance: RenderInstance, _ world: simd_double4x4, _ box: BoundingBox3d, isBackdrop: Bool) {
            // What a nearer thing hides needs no closer look.
            let crossed = rays.indices.filter { i in box.entry(of: rays[i], from: place.eye).map { $0 < nearest[i].depth } ?? false }
            guard !crossed.isEmpty, let mesh = packet.meshes[instance.contentKey] else { return }
            let inverse = world.inverse
            guard inverse.isFinite else { return }
            let eye = SIMD3<Float>(inverse.transformPoint(place.eye)), ways = crossed.map { SIMD3<Float>(inverse.transformDirection(rays[$0])) }
            let vertices = mesh.displayMesh.vertices, indices = mesh.displayMesh.indices
            for part in mesh.displayMesh.submeshes {
                let slot = Int(part.materialSlot), id = instance.materialSlots.indices.contains(slot) ? instance.materialSlots[slot] : nil
                if isSeeThrough(id.flatMap { packet.materials[$0] }, box) { continue }
                var i = Int(part.indexOffset)
                let end = min(i + Int(part.indexCount), indices.count)
                while i + 2 < end {
                    let p = vertices[Int(indices[i])].position, q = vertices[Int(indices[i + 1])].position, r = vertices[Int(indices[i + 2])].position
                    i += 3
                    let a = SIMD3<Float>(p.x, p.y, p.z), ab = SIMD3<Float>(q.x, q.y, q.z) - a, ac = SIMD3<Float>(r.x, r.y, r.z) - a
                    let s = eye - a, n = simd_cross(ab, ac), height = simd_dot(s, n)
                    for (k, way) in ways.enumerated() {
                        // Lines of sight are one meter deep, so this is the depth in meters, whatever the size of the object.
                        let fall = -simd_dot(way, n), depth = Double(height / fall)
                        guard depth > 1e-4, depth < nearest[crossed[k]].depth else { continue }
                        let e = simd_cross(way, s), u = -simd_dot(ac, e) / fall, v = simd_dot(ab, e) / fall
                        guard u >= 0, v >= 0, u + v <= 1 else { continue }
                        nearest[crossed[k]] = (depth, isBackdrop)
                    }
                }
            }
        }

        for instance in packet.instances where instance.viewportVisible && instance.worldBounds.isValid {
            look(instance, instance.worldMatrix, instance.worldBounds,
                 isBackdrop: isBackdrop(instance.worldBounds, from: place.eye, in: packet.sceneBounds))
        }
        for batch in packet.instanceBatches where batch.prototype.viewportVisible && !batch.isParticles {
            guard let local = packet.meshes[batch.prototype.contentKey]?.localBounds, local.isValid else { continue }
            for placement in batch.placements {
                let world = batch.prototype.worldMatrix * placement.localMatrix.placementMatrix
                look(batch.prototype, world, local.transformed(by: world), isBackdrop: false)
            }
        }

        func middle(_ depths: [Double]) -> Double? { depths.isEmpty ? nil : depths.sorted()[(depths.count - 1) / 2] }
        let hits = nearest.prefix(heart).filter { $0.depth.isFinite }
        let around = nearest.dropFirst(heart).filter { $0.depth.isFinite && !$0.isBackdrop }.map(\.depth).sorted()
        // Two or three blades of grass in front are not enough.
        let close = around.count > 6 ? middle(around.filter { $0 <= around[around.count / 4] * 3 }) : nil
        if let depth = middle(hits.filter { !$0.isBackdrop }.map(\.depth)) {
            return ViewSubject(depth: close.flatMap { depth > $0 * 3 ? $0 : nil } ?? depth, isBackdrop: false)
        }
        // Nothing stands right in the middle, so what stands closest to it counts.
        let near = things(in: packet, from: place.eye).filter { !$0.isBackdrop }.map { (place.offset(of: $0.box), place.local($0.box.center).z) }
        if let best = near.filter({ $0.0 < 0.4 }).min(by: { $0 < $1 }) { return ViewSubject(depth: best.1, isBackdrop: false) }
        return middle(hits.map(\.depth)).map { ViewSubject(depth: $0, isBackdrop: true) }
    }

    /// The view flew past everything: nothing but a backdrop is in the picture, and most things lie behind the eye.
    public static func isLost(at place: Place, in packet: RenderPacket) -> Bool {
        let things = things(in: packet, from: place.eye).filter { !$0.isBackdrop }
        guard !things.isEmpty, things.allSatisfy({ place.offset(of: $0.box) > 1 }) else { return false }
        return things.filter { place.local($0.box.center).z <= 0 }.count * 2 > things.count
    }
}

private extension BoundingBox3d {
    func contains(_ p: SIMD3<Double>) -> Bool { all(p .>= min) && all(p .<= max) }

    /// How deep a line of sight enters the box. Nil when it misses.
    func entry(of way: SIMD3<Double>, from eye: SIMD3<Double>) -> Double? {
        var near = 0.0, far = Double.infinity
        for i in 0..<3 {
            let low = min[i] - 1e-7 - eye[i], high = max[i] + 1e-7 - eye[i]
            if way[i] == 0 { if low > 0 || high < 0 { return nil } else { continue } }
            near = Swift.max(near, Swift.min(low / way[i], high / way[i]))
            far = Swift.min(far, Swift.max(low / way[i], high / way[i]))
        }
        return near <= far ? near : nil
    }
}
