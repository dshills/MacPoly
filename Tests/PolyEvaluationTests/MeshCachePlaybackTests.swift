import PolyCore
import PolyGeometry
@testable import PolyEvaluation
import XCTest
import simd

final class MeshCachePlaybackTests: XCTestCase {
    private func points(_ mesh: MeshHandle) -> [SIMD3<Double>] {
        withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
    }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func shown(_ doc: DocumentSnapshot, _ id: ObjectID, _ clip: ClipID, _ frame: Int, _ evaluator: SceneEvaluator = .init()) throws -> [SIMD3<Double>] {
        let packet = evaluator.evaluate(snapshot: doc, clipID: clip, frame: frame)
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        return points(try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle))
    }

    private func assertClose(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>], line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        XCTAssertLessThan(zip(a, b).map { simd_distance($0, $1) }.max() ?? 1, 1e-4, line: line)
    }

    /// A sheet that physics lifts by one metre in four frames.
    private func solved() throws -> (doc: DocumentSnapshot, id: ObjectID, clip: AnimationClip, frames: [[SIMD3<Double>]]) {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        doc = try run(doc, .addObject(object: SceneObject(name: "Sheet", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        let id = doc.objectOrder.last!, frames = (0...4).map { step in points(mesh).map { $0 + [0, Double(step) / 4, 0] } }
        let clip = AnimationClip(name: "Physics", fps: 24, startFrame: 0, endFrame: 4)
        doc = try run(doc, .setPhysicsResult(PhysicsBake(clip: clip, inputs: "x", motions: [id: MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: frames)])))
        return (doc, id, clip, frames)
    }

    func testRecordedMotionPlaysWithoutWhatItCameFrom() throws {
        let (doc, id, clip, frames) = try solved()
        let motion = try MotionRecording(doc, objectID: id, clipID: clip.id).motion()
        XCTAssertEqual(motion.frameCount, 5)
        var still = doc
        still.physics = nil
        still.meshMotions = [:]
        still.clips[clip.id] = clip
        assertClose(try shown(still, id, clip.id, 4), frames[0])
        let playing = try run(still, .setMeshCaches([id: MeshCache(motion: motion, name: "Sheet")])), evaluator = SceneEvaluator()
        for frame in [0, 1, 3, 4, 2] { assertClose(try shown(playing, id, clip.id, frame, evaluator), frames[frame]) }
        assertClose(try shown(playing, id, clip.id, 9, evaluator), frames[4])
    }

    func testSpeedStartRepeatAndSwitch() throws {
        let (doc, id, clip, frames) = try solved()
        var still = doc
        still.physics = nil
        still.meshMotions = [:]
        still.clips[clip.id] = clip
        let motion = try MotionRecording(doc, objectID: id, clipID: clip.id).motion()
        func at(_ frame: Int, _ edit: (inout MeshCache) -> Void) throws -> [SIMD3<Double>] {
            var cache = MeshCache(motion: motion, name: "Sheet")
            edit(&cache)
            return try shown(run(still, .setMeshCaches([id: cache])), id, clip.id, frame)
        }
        assertClose(try at(2) { $0.speed = 2 }, frames[4])
        assertClose(try at(3) { $0.delay = 1.0 / 24 }, frames[2])
        assertClose(try at(5) { $0.repeats = true }, frames[1])
        assertClose(try at(4) { $0.isPlaying = false }, frames[0])
    }

    func testAChangedMeshSaysWhyItStandsStill() throws {
        let (doc, id, clip, _) = try solved()
        var changed = try run(doc, .setMeshCaches([id: MeshCache(motion: MotionRecording(doc, objectID: id, clipID: clip.id).motion(), name: "Sheet")]))
        changed.physics = nil
        changed.meshMotions = [:]
        changed.clips[clip.id] = clip
        let other = MeshHandle.plane(width: 2, depth: 2, segX: 3, segZ: 3), meshID = try XCTUnwrap(changed.objects[id]?.kind.meshData?.meshID)
        changed.meshes[meshID] = other
        let packet = SceneEvaluator().evaluate(snapshot: changed, clipID: clip.id, frame: 4)
        XCTAssertTrue(packet.diagnostics.contains { $0.code == "MOTION_CACHE_MISMATCH" })
        assertClose(try shown(changed, id, clip.id, 4), points(other))
    }
}
