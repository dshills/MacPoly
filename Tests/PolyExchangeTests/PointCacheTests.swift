import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd
import XCTest
@testable import PolyExchange

/// Motion written to a file and played back on the mesh.
final class PointCacheTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PointCache-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func points(_ doc: DocumentSnapshot, _ id: ObjectID, tick: Int64, clip: ClipID? = nil) throws -> [SIMD3<Double>] {
        let packet = SceneEvaluator(mode: .differential).evaluate(snapshot: doc, clipID: clip ?? doc.renderSettings.activeClipID, tick: tick, quality: .full)
        XCTAssertEqual(packet.diagnostics.filter { $0.severity == .error }.map(\.message), [])
        XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
        let mesh = try XCTUnwrap(packet.meshes[XCTUnwrap(packet.instances.first { $0.objectID == id }).contentKey]).meshHandle
        return withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
    }

    /// The skinned character of the USD fixture.
    private func character() throws -> (doc: DocumentSnapshot, id: ObjectID, clip: AnimationClip) {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Parity/usd/motion.usda")
        let doc = try USDImporter.importUSD(data: Data(contentsOf: file)).snapshot
        let skin = try XCTUnwrap(doc.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.max { doc.meshes[$0.kind.meshData!.meshID]!.vertexCount < doc.meshes[$1.kind.meshData!.meshID]!.vertexCount })
        return (doc, skin.id, try XCTUnwrap(doc.clips.values.first))
    }

    func testCharacterPlaysTheSameFromBothKindsOfFile() throws {
        let (doc, id, clip) = try character(), recording = try MotionRecording(doc, objectID: id)
        let frames = [0, 7, 24, 48]
        let wanted = try frames.map { try points(doc, id, tick: clip.tick(atFrame: $0)) }
        XCTAssertGreaterThan(FBXFixture.distance(wanted[0], wanted[2]), 0.01, "The character has to move.")
        for (name, zUp) in [("Walk.pc2", false), ("Walk.mdd", false), ("Up.pc2", true), ("Up.mdd", true)] {
            let url = folder.appendingPathComponent(name)
            try PointCacheFile.write(recording, to: url, zUp: zUp)
            let head = try PointCacheFile.header(of: url, fps: clip.preciseFPS)
            XCTAssertEqual([head.points, head.frames], [recording.mesh.vertexCount, 49], name)
            XCTAssertEqual(head.fps, 24, accuracy: 1e-9, name)
            let loaded = try PointCacheFile.load(url, onto: recording.mesh, named: "Skin", fps: clip.preciseFPS)
            XCTAssertEqual(loaded.axes, zUp ? .zUp : .yUp, name)
            XCTAssertEqual(loaded.warnings, [])
            // The bones are still there, and must not move the points a second time.
            let played = try run(doc, .setMeshCaches([id: loaded.cache]))
            for (frame, expected) in zip(frames, wanted) {
                XCTAssertLessThan(FBXFixture.distance(try points(played, id, tick: clip.tick(atFrame: frame)), expected), 3e-5, "\(name) at \(frame)")
            }
            var paused = loaded.cache
            paused.isPlaying = false
            XCTAssertLessThan(FBXFixture.distance(try points(run(played, .setMeshCaches([id: paused])), id, tick: clip.tick(atFrame: 24)), wanted[2]), 1e-9)
        }
        // Only the finished files are left behind.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["Up.mdd", "Up.pc2", "Walk.mdd", "Walk.pc2"])
    }

    func testTimingSettings() throws {
        let mesh = MeshHandle.cube(), rest = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) } }
        let motion = try MeshMotion(mesh: mesh, fps: 10, startFrame: 0, frames: (0...10).map { frame in rest.map { $0 + [Double(frame), 0, 0] } })
        func place(_ cache: MeshCache, _ seconds: Double) -> Double { motion.positions(at: cache.place(at: seconds))[0].x - rest[0].x }
        let plain = MeshCache(motion: motion, name: "")
        for (time, x) in [(-1.0, 0.0), (0, 0), (0.25, 2.5), (1, 10), (5, 10)] { XCTAssertEqual(place(plain, time), x, accuracy: 1e-3) }
        let late = MeshCache(motion: motion, name: "", delay: 2, speed: 0.5)
        for (time, x) in [(1.0, 0.0), (2, 0), (3, 5), (4, 10), (9, 10)] { XCTAssertEqual(place(late, time), x, accuracy: 1e-3) }
        XCTAssertEqual(late.span, 2...4)
        let loop = MeshCache(motion: motion, name: "", repeats: true)
        for (time, x) in [(-0.25, 7.5), (0, 0), (0.5, 5), (1.5, 5), (7.25, 2.5)] { XCTAssertEqual(place(loop, time), x, accuracy: 1e-3) }
    }

    func testChangedMeshAndWrongFilesAreExplained() throws {
        let (doc, id, _) = try character(), recording = try MotionRecording(doc, objectID: id, frames: 0...3)
        let url = folder.appendingPathComponent("Walk.pc2")
        try PointCacheFile.write(recording, to: url)
        let cube = MeshHandle.cube()
        XCTAssertThrowsError(try PointCacheFile.load(url, onto: cube, named: "Box", fps: 24)) {
            XCTAssertTrue($0.localizedDescription.contains("‘Box’ has 8"), $0.localizedDescription)
        }
        let whole = try Data(contentsOf: url)
        var longer = whole, unknown = whole
        longer.append(0)
        unknown[0] = 0
        for (data, part) in [(whole.dropLast(5), "ends early"), (longer, "longer than"), (unknown, "header"), (Data(), "header")] {
            try Data(data).write(to: url)
            XCTAssertThrowsError(try PointCacheFile.load(url, onto: recording.mesh, named: "Skin", fps: 24)) { XCTAssertTrue($0.localizedDescription.contains(part), $0.localizedDescription) }
        }
        let motion = try recording.motion()
        XCTAssertThrowsError(try run(doc, .addObject(object: SceneObject(name: "Box", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID))), mesh: cube)).setting(motion))
        // A mesh that changes later keeps its cache and says why it does not play.
        var played = try run(doc, .setMeshCaches([id: MeshCache(motion: motion, name: "Walk.pc2")]))
        played.meshes[played.objects[id]!.kind.meshData!.meshID] = MeshHandle.cube(id: played.objects[id]!.kind.meshData!.meshID)
        XCTAssertTrue(SceneEvaluator().evaluate(snapshot: played, clipID: nil, frame: 0).diagnostics.contains { $0.code == "MOTION_CACHE_MISMATCH" })
    }

    func testCachesFollowTheirObjects() throws {
        let (doc, id, _) = try character(), motion = try MotionRecording(doc, objectID: id, frames: 0...3).motion()
        let played = try run(doc, .setMeshCaches([id: MeshCache(motion: motion, name: "Walk")]))
        XCTAssertNotEqual(played.semanticHash(), doc.semanticHash())
        XCTAssertEqual(try run(played, .duplicateObjects(objectIDs: [id], linked: false, offset: .zero)).meshCaches.count, 2)
        XCTAssertEqual(try run(played, .deleteObjects(objectIDs: [id], keepChildren: false)).meshCaches.count, 0)
        XCTAssertEqual(try run(played, .setMeshCaches([id: nil])).semanticHash(), doc.semanticHash())
    }

    func testLongMotionStaysOnDisk() throws {
        let mesh = MeshHandle.plane(width: 1, depth: 1, segX: 199, segZ: 199), rest = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) } }
        var disk = try MeshMotion.Recorder(mesh: mesh, frameCount: 90, onDisk: true), memory = try MeshMotion.Recorder(mesh: mesh, frameCount: 90)
        for frame in 0..<90 {
            let moved = rest.map { $0 + [0, sin(Double(frame) / 9 + $0.x), 0] }
            try disk.append(moved)
            try memory.append(moved)
        }
        let a = try disk.motion(fps: 24, startFrame: 0), b = try memory.motion(fps: 24, startFrame: 0)
        XCTAssertEqual(a.digest, b.digest)
        XCTAssertEqual(a.samples.count, 90 * 40_000 * 6)
        XCTAssertEqual(a.positions(at: 88.5), b.positions(at: 88.5))
        // Nothing is left under a name that somebody would have to clean up.
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).contains { $0.hasPrefix("MacPoly-") && $0.hasSuffix(".samples") })
    }
}

private extension DocumentSnapshot {
    func setting(_ motion: MeshMotion) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .setMeshCaches([objectOrder.last!: MeshCache(motion: motion, name: "x")]), to: self, selection: SelectionState()).get().snapshot
    }
}
