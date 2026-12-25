import CoreGraphics
import Foundation
import PolyCore
import PolyEvaluation
import simd

/// What lies under a point of a rendered picture.
public struct CompositeSpot: Sendable {
    public let object: ObjectID
    public let material: MaterialID?
    /// Meters in front of the camera.
    public let distance: Double

    /// The item that a mask takes from this spot.
    public func target(for effect: CompositeEffect) throws -> UUID {
        guard effect.kind == .materialMask else { return object.rawValue }
        guard let material else { throw CompositeError("That object has no material yet. Give it one first.") }
        return material.rawValue
    }
}

extension FrameFilmRequest {
    /// The object and material under a point of the picture, from 0 to 1 across and down.
    public func spot(at point: SIMD2<Double>, evaluator: SceneEvaluator = .init()) -> CompositeSpot? {
        guard (0...1).contains(point.x), (0...1).contains(point.y), width > 0, height > 0 else { return nil }
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: clip, tick: tick, quality: .full, cameraObjectID: camera, aspectRatio: Double(width) / Double(height))
        let size = SIMD2(Double(width), Double(height))
        let view = ViewportMetrics(boundsWidth: size.x, boundsHeight: size.y, drawableWidth: width, drawableHeight: height)
        guard case .hit(let hit) = PickService.pickObject(at: point * size, viewport: view, packet: packet, includeLocked: true) else { return nil }
        let depth = simd_dot(hit.worldPoint - packet.cameraPositionWorld, packet.activeCamera.forward)
        return CompositeSpot(object: hit.objectID, material: Self.material(of: hit, in: snapshot, packet: packet), distance: max(0.001, depth))
    }

    /// How far the nearest of these objects is, or whatever lies in the middle of the picture. Looks focus there.
    public func subjectDistance(_ objects: [ObjectID], evaluator: SceneEvaluator = .init()) -> Double? {
        if !objects.isEmpty {
            let packet = evaluator.evaluate(snapshot: snapshot, clipID: clip, tick: tick, quality: .viewport, cameraObjectID: camera, aspectRatio: Double(width) / Double(max(1, height)))
            let depths = packet.instances.filter { objects.contains($0.objectID) }.compactMap { item -> Double? in
                guard let bounds = packet.meshes[item.contentKey]?.localBounds else { return nil }
                let depth = simd_dot(item.worldMatrix.transformPoint(bounds.center) - packet.cameraPositionWorld, packet.activeCamera.forward)
                return depth > 0.001 ? depth : nil
            }
            if let nearest = depths.min() { return min(100_000, nearest) }
        }
        return spot(at: [0.5, 0.5], evaluator: evaluator).map { min(100_000, $0.distance) }
    }

    private static func material(of hit: ObjectPickHit, in scene: DocumentSnapshot, packet: RenderPacket) -> MaterialID? {
        // Particles and scattered copies may look like another object, and wear its materials.
        if let copy = packet.batch(forPickID: hit.pickID)?.prototype, let mesh = packet.meshes[copy.contentKey]?.meshHandle {
            return slot(of: hit, mesh: mesh, slots: copy.materialSlots).flatMap { packet.projectMaterial(of: $0, in: scene) }
        }
        guard let data = scene.objects[hit.objectID]?.kind.meshData, let mesh = scene.meshes[data.meshID] else { return nil }
        return slot(of: hit, mesh: mesh, slots: data.materialSlots)
    }

    private static func slot(of hit: ObjectPickHit, mesh: MeshHandle, slots: [MaterialID?]) -> MaterialID? {
        let slot = hit.faceID.flatMap { id in mesh.faces.first { $0.id == id } }.map { Int($0.materialSlot) } ?? 0
        return slots.indices.contains(slot) ? slots[slot] : slots.first ?? nil
    }
}

extension FilmRegion {
    /// A part of a picture, given from 0 to 1, in whole pixels. Nil when it is all of it.
    public init?(part: CGRect?, width: Int, height: Int) {
        guard let part, [part.minX, part.minY, part.maxX, part.maxY].allSatisfy({ (x: CGFloat) -> Bool in x.magnitude <= 1000 }), width > 0, height > 0 else { return nil }
        let left = min(width - 1, max(0, Int((part.minX * CGFloat(width)).rounded()))), top = min(height - 1, max(0, Int((part.minY * CGFloat(height)).rounded())))
        let right = min(width, max(left + 1, Int((part.maxX * CGFloat(width)).rounded()))), bottom = min(height, max(top + 1, Int((part.maxY * CGFloat(height)).rounded())))
        guard right - left < width || bottom - top < height else { return nil }
        self.init(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// The same for values that somebody typed: left, top, width and height from 0 to 1.
    public static func part(typed values: [Double], width: Int, height: Int) throws -> FilmRegion? {
        guard values.count == 4, values.allSatisfy(\.isFinite), values[0] >= 0, values[1] >= 0, values[2] > 0, values[3] > 0,
              values[0] + values[2] <= 1.000001, values[1] + values[3] <= 1.000001 else {
            throw CompositeError("A region is left, top, width and height, each from 0 to 1, and stays inside the picture.")
        }
        return FilmRegion(part: CGRect(x: values[0], y: values[1], width: values[2], height: values[3]), width: width, height: height)
    }
}
