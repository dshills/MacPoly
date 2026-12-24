import PolyCore
import PolyEvaluation
import simd
import XCTest

final class MeshToFogTests: XCTestCase {
    private func scene(_ meshes: [(MeshHandle, SIMD3<Double>)]) -> (DocumentSnapshot, [ObjectID]) {
        var scene = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for (index, (mesh, place)) in meshes.enumerated() {
            let object = SceneObject(name: "Shape \(index)", collectionID: scene.rootCollectionID, transform: Transform(translation: place), kind: .mesh(.init(meshID: mesh.meshID)))
            scene = try! DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: scene, selection: .init()).get().snapshot
            ids.append(object.id)
        }
        return (scene, ids)
    }

    private func fog(_ scene: DocumentSnapshot, _ ids: [ObjectID], _ settings: MeshToFog = .init()) throws -> MeshToFog.Result {
        try scene.meshToFog(ids, in: SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full), settings)
    }

    /// The density at a place of the world, for a box around `center`.
    private func density(_ made: MeshToFog.Result, _ p: SIMD3<Double>, center: SIMD3<Double> = .zero) throws -> Double {
        let d = made.bake.dimensions, q = (p - center) / made.volume.size + 0.5
        guard simd_reduce_min(q) >= 0, simd_reduce_max(q) < 1 else { return 0 }
        var cells = [UInt32](repeating: 0, count: Int(d.x) * Int(d.y) * Int(d.z))
        try cells.withUnsafeMutableBytes { try made.bake.decode(frame: 0, into: $0) }
        let at = SIMD3(Int(q.x * Double(d.x)), Int(q.y * Double(d.y)), Int(q.z * Double(d.z)))
        return Double(Float16(bitPattern: UInt16(truncatingIfNeeded: UInt32(littleEndian: cells[at.x + Int(d.x) * (at.y + Int(d.y) * at.z)]))))
    }

    func testARingKeepsItsHole() throws {
        let (scene, ids) = scene([(MeshHandle.torus(majorRadius: 1, minorRadius: 0.3), .zero)])
        let made = try fog(scene, ids, .init(softness: 0))
        XCTAssertEqual(try density(made, [1, 0, 0]), 1, accuracy: 1e-3)
        XCTAssertEqual(try density(made, [0, 0, -1]), 1, accuracy: 1e-3)
        XCTAssertEqual(try density(made, .zero), 0)
        XCTAssertGreaterThan(made.volume.look.density, 1)
    }

    func testSoftnessBlursTheOutline() throws {
        let (scene, ids) = scene([(MeshHandle.cube(size: [1, 1, 1]), .zero)])
        let crisp = try fog(scene, ids, .init(softness: 0)), soft = try fog(scene, ids, .init(softness: 0.8))
        XCTAssertEqual(try density(crisp, [0.54, 0, 0]), 0)
        XCTAssertGreaterThan(try density(soft, [0.54, 0, 0]), 0.05)
        XCTAssertGreaterThan(soft.volume.size.x, crisp.volume.size.x, "with room for the soft edge")
    }

    /// Overlapping parts are one shape, and an open sheet shows as well.
    func testPartsThatOverlapAndOpenSheets() throws {
        let (two, ids) = scene([(MeshHandle.cube(size: [1, 1, 1]), .zero), (MeshHandle.cube(size: [1, 1, 1]), [0.5, 0, 0])])
        let made = try fog(two, ids, .init(softness: 0)), center = SIMD3(0.25, 0, 0)
        for x in [-0.3, 0.25, 0.8] { XCTAssertEqual(try density(made, [x, 0, 0], center: center), 1, accuracy: 1e-3) }
        let (sheet, one) = scene([(MeshHandle.plane(width: 2, depth: 2), .zero)])
        XCTAssertGreaterThan(try density(fog(sheet, one, .init(softness: 0)), [0.3, 0.0001, 0.3]), 0.15, "a layer one cell thick, softened")
    }

    func testItJoinsTheSceneAndCanFillTheBoxAgain() throws {
        let (scene, ids) = scene([(MeshHandle.uvSphere(radius: 0.5), [3, 1, 0])])
        let made = try fog(scene, ids)
        func run(_ command: DocumentCommand, _ on: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: on, selection: .init()).get().snapshot }
        let after = try run(made.command, scene), object = try XCTUnwrap(after.objects[made.objectID])
        XCTAssertEqual(object.name, "Shape 0 Fog")
        XCTAssertEqual(simd_distance(object.transform.translation, [3, 1, 0]), 0, accuracy: 1e-6)
        XCTAssertEqual(after.objects[ids[0]]?.viewportVisible, false)
        XCTAssertEqual(SceneEvaluator().evaluate(snapshot: after, clipID: nil, tick: 0, quality: .full).volumes.first?.bake, made.bake)

        var plain = try XCTUnwrap(object.volume)
        plain.fog?.isShaped = false
        XCTAssertNil(try run(.setVolume(objectID: made.objectID, plain), after).volumeBakes[made.objectID])
        let smoke = try run(.setVolume(objectID: made.objectID, plain.changed(to: .smoke)), after)
        XCTAssertNil(smoke.volumeBakes[made.objectID], "a shape is no baked smoke")
    }

    func testRefusals() throws {
        let (scene, ids) = scene([(MeshHandle.cube(size: [1, 1, 1]), .zero), (MeshHandle.cube(size: [0.01, 0.01, 0.01]), .zero)])
        XCTAssertNotNil(scene.refusesMeshToFog([]))
        XCTAssertThrowsError(try fog(scene, [ids[1]])) { XCTAssertTrue($0.localizedDescription.contains("too small"), $0.localizedDescription) }
        XCTAssertThrowsError(try fog(scene, ids, .init(detail: 2)))
    }

    func testPlainFogIsWrittenAsBefore() throws {
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(FogShape()), as: UTF8.self).contains("isShaped"))
        let shaped = FogShape(isShaped: true)
        XCTAssertEqual(try JSONDecoder().decode(FogShape.self, from: JSONEncoder().encode(shaped)), shaped)
    }
}
