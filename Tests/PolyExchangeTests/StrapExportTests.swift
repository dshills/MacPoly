import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

final class StrapExportTests: XCTestCase {
    /// What hangs on a belt turns with the legs through a relation between bones. A game gets that as ordinary motion.
    func testABeltOverASkirtMovesTheSameAfterExport() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let made = try empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [.run])), bare = try run(made.command, empty)
        var scene = try run(bare.ruffleCommand(Ruffle(.waist), on: hero).command, bare)
        scene = try run(scene.strapSetCommand(.belt, on: hero).command, scene)
        scene = try run(scene.strapSetCommand(.corset, on: hero).command, scene)
        XCTAssertFalse(try XCTUnwrap(scene.skeletons.values.first).relations.isEmpty)
        scene.renderSettings.activeClipID = made.moves[0].clipID
        let clip = try XCTUnwrap(scene.clips[made.moves[0].clipID]), ids = Array(scene.objects.values.filter { $0.id == hero || $0.parentID == hero }.map(\.id)), chosen = SelectionState(selectedObjectIDs: ids)
        func shown(_ scene: DocumentSnapshot, _ clip: AnimationClip, _ tick: Int64) throws -> [String: (faces: Int, box: [SIMD3<Double>])] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip.id, tick: tick, quality: .full)
            var all = [String: (faces: Int, box: [SIMD3<Double>])]()
            for instance in packet.instances where instance.name.hasPrefix("Hero") {
                guard let mesh = packet.meshes[instance.contentKey]?.displayMesh else { continue }
                let points = withExtendedLifetime(mesh) { mesh.vertices.map { instance.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)]) } }
                guard let first = points.first else { continue }
                all[instance.name] = (mesh.indices.count / 3, [points.reduce(first) { simd_min($0, $1) }, points.reduce(first) { simd_max($0, $1) }])
            }
            return all
        }
        for format in [ExchangeFormat.glb, .fbx] {
            let file = folder.appendingPathComponent("Hero.\(format.rawValue)"), report = ExchangeRegistry.preflight(format, snapshot: scene, selection: chosen)
            XCTAssertEqual(report.errors.map(\.message), [], "\(format)")
            try ExchangeRegistry.write(format, snapshot: scene, to: file, selection: chosen, approved: report.requiredLossCodes, overwrite: true)
            let copy = try ExchangeRegistry.read(format, from: file).snapshot, other = try XCTUnwrap(copy.clips.values.first)
            XCTAssertEqual(copy.skeletons.count, 1, "\(format)")
            XCTAssertEqual(copy.clips.count, 1, "\(format)")
            XCTAssertEqual(copy.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.count, scene.objects.values.filter { ids.contains($0.id) && $0.kind.meshData?.skinBinding != nil }.count, "\(format)")
            for frame in [0, 7, 15] {
                let tick = clip.tick(atFrame: frame), a = try shown(scene, clip, tick), b = try shown(copy, other, tick)
                XCTAssertEqual(Set(a.keys), Set(b.keys), "\(format)")
                for (name, here) in a {
                    let there = try XCTUnwrap(b[name], name)
                    XCTAssertEqual(here.faces, there.faces, "\(format) \(name)")
                    for k in 0...1 { XCTAssertLessThan(simd_distance(here.box[k], there.box[k]), 2e-3, "\(format) \(name) frame \(frame)") }
                }
            }
        }
    }
}
