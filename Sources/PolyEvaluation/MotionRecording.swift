import Foundation
import PolyCore
import PolyGeometry
import simd

/// Records where bones, shape keys and solved physics put the points of a mesh, frame after frame. Modifiers are left out,
/// because they still run on top of a motion cache.
public struct MotionRecording: Sendable {
    /// The object with the mesh it is recorded from, in the order of the mesh's points.
    public let mesh: MeshHandle
    public let clip: AnimationClip
    public let frames: ClosedRange<Int>
    private let scene: DocumentSnapshot
    private let id: ObjectID

    /// Uses the active clip and its whole range when neither is given.
    public init(_ snapshot: DocumentSnapshot, objectID: ObjectID, clipID: ClipID? = nil, frames: ClosedRange<Int>? = nil) throws {
        guard let object = snapshot.objects[objectID], var data = object.kind.meshData, let mesh = snapshot.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Choose a mesh object to record.")
        }
        guard let clip = (clipID ?? snapshot.renderSettings.activeClipID).flatMap({ snapshot.clips[$0] }) else {
            throw PolyCoreError.invalidOperation("There is no animation to record. Animate ‘\(object.name)’ or its bones first.")
        }
        guard snapshot.sculpts[data.meshID] == nil else {
            throw PolyCoreError.invalidOperation("‘\(object.name)’ has sculpt levels, which hide its motion. Apply them first.")
        }
        let range = frames ?? clip.startFrame...max(clip.startFrame, clip.endFrame)
        guard range.count <= PhysicsWorld.maximumFrames else { throw PolyCoreError.invalidOperation("Record at most 10,000 frames at a time.") }
        data.modifiers = []
        data.geometryGraph = nil
        var scene = snapshot
        scene.objects[objectID]?.kind = .mesh(data)
        scene.grooms = [:]
        // Nothing else needs a surface, except to stand on it. Drivers and other constraints only ask for places.
        let standing = snapshot.standingShapes
        for (other, object) in snapshot.objects where other != objectID && !standing.contains(other) && object.kind.meshData != nil { scene.objects[other]?.kind = .empty }
        scene.meshMotions = scene.meshMotions.filter { $0.key == objectID }
        scene.meshCaches = scene.meshCaches.filter { $0.key == objectID }
        (self.mesh, self.clip, self.frames, self.scene, self.id) = (mesh, clip, range, scene, objectID)
    }

    /// Hands over the local points of every frame in turn.
    public func forEachFrame(_ body: (Int, [SIMD3<Double>]) throws -> Void) throws {
        let evaluator = SceneEvaluator()
        for frame in frames {
            try Task.checkCancellation()
            let packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame, quality: .full)
            guard let instance = packet.instances.first(where: { $0.objectID == id }), let shown = packet.meshes[instance.contentKey]?.meshHandle,
                  shown.vertexCount == mesh.vertexCount else {
                throw PolyCoreError.invalidOperation(packet.diagnostics.first { $0.severity == .error }?.message ?? "The object is hidden. Show it, then record again.")
            }
            try body(frame, withExtendedLifetime(shown) { shown.vertices.map { SIMD3(pgVec3d: $0.position) } })
        }
    }

    public func motion(progress: (Double) -> Void = { _ in }) throws -> MeshMotion {
        var recorder = try MeshMotion.Recorder(mesh: mesh, frameCount: frames.count, onDisk: true)
        try forEachFrame { frame, points in
            try recorder.append(points)
            progress(Double(frame - frames.lowerBound + 1) / Double(frames.count))
        }
        return try recorder.motion(fps: clip.preciseFPS, startFrame: frames.lowerBound)
    }
}
