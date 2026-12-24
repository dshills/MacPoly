import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyExchange

final class BlinkingExchangeTests: XCTestCase {
    private func apply(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func hero(_ moves: [HumanMove]) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        return (try apply(try empty.characterCommand(.init(), name: "Hero", objectID: id, moves: .init(moves: moves)).command, empty), id)
    }

    private func lids(_ scene: DocumentSnapshot, _ id: ObjectID, _ clip: AnimationClip, _ frame: Int) throws -> [Double] {
        let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, frame: frame)
        XCTAssertFalse(result.hasErrors)
        return try XCTUnwrap(scene.objects[id]?.kind.meshData).blinkKeys.map { result.pose.shapeKeyWeights[$0] ?? 0 }
    }

    func testTheSameTimeShowsTheSameEyesInAnyOrder() throws {
        let (scene, id) = try hero([.idle]), clip = try XCTUnwrap(scene.clips.values.first), frames = Array(clip.startFrame...clip.endFrame)
        let forward = try frames.map { try lids(scene, id, clip, $0) }
        XCTAssertEqual(try frames.reversed().map { try lids(scene, id, clip, $0) }.reversed(), forward)
        XCTAssertEqual(forward.first, [0, 0])
        XCTAssertTrue(forward.contains([1, 1]), "both eyes close")
        XCTAssertTrue(forward.allSatisfy { $0[0] == $0[1] }, "both eyes move together")

        // The Blink slider still counts, and the lids never go past closed.
        let blink = try XCTUnwrap(scene.objects[id]?.kind.meshData?.faceControls.first { $0.name == "Blink" })
        let half = try apply(try scene.movingFaceControl(blink.id, of: id, to: [0, 0.5]), scene), lidded = try frames.map { try lids(half, id, clip, $0)[0] }
        XCTAssertEqual(lidded.first ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(lidded.max() ?? 0, 1, accuracy: 1e-9)
    }

    func testFilesHoldTheBlinksAndCanLeaveThemOut() throws {
        let (scene, id) = try hero([.idle, .run])
        for format in [ExchangeFormat.glb, .fbx] {
            for blinks in [true, false] {
                let source = blinks ? scene : scene.withoutBlinking(), chosen = SelectionState(selectedObjectIDs: [id])
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(format.rawValue)")
                defer { try? FileManager.default.removeItem(at: file) }
                let report = ExchangeRegistry.preflight(format, snapshot: source, selection: chosen)
                XCTAssertEqual(report.errors.map(\.message), [], "\(format)")
                try ExchangeRegistry.write(format, snapshot: source, to: file, selection: chosen, approved: report.requiredLossCodes, overwrite: true)
                let read = try ExchangeRegistry.read(format, from: file).snapshot
                let object = try XCTUnwrap(read.objects.values.first { $0.kind.meshData?.shapeKeys.isEmpty == false })
                for move in ["Idle", "Run"] {
                    let clip = try XCTUnwrap(read.clips.values.first { $0.name.contains(move) }, "\(format) \(move)")
                    let closed = try (clip.startFrame...clip.endFrame).map { try lids(read, object.id, clip, $0) }
                    XCTAssertEqual(closed.flatMap { $0 }.max() ?? 0, blinks && move == "Idle" ? 1 : 0, accuracy: 1e-3, "\(format) \(move) \(blinks)")
                    for end in [closed.first, closed.last] { XCTAssertEqual(end?.max() ?? 1, 0, accuracy: 0.02, "\(format) \(move)") }
                }
            }
        }
    }

    /// A prop from a scene with a hero in it needs no samples and asks for nothing.
    func testOtherObjectsAreExportedAsBefore() throws {
        var (scene, _) = try hero([.idle])
        let mesh = MeshHandle.cube(size: [1, 1, 1]), box = SceneObject(name: "Box", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        scene = try apply(.addObject(object: box, mesh: mesh, meshName: "Box"), scene)
        func losses(_ scene: DocumentSnapshot) -> [String] {
            ExchangeRegistry.preflight(.glb, snapshot: scene, selection: SelectionState(selectedObjectIDs: [box.id])).losses.map(\.message)
        }
        XCTAssertEqual(losses(scene), losses(scene.withoutBlinking()))
    }
}
