import PolyCore
import PolyGeometry
import simd
import XCTest
@testable import PolyEvaluation

/// Honey from the library has its tile's color on a drop and on a boulder.
final class ColorDepthFitTests: XCTestCase {
    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func add(_ name: String, _ mesh: MeshHandle, _ transform: Transform = .identity, modifiers: [ModifierSpec] = [], to scene: inout DocumentSnapshot) throws -> ObjectID {
        var data = MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])
        data.modifiers = modifiers
        let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: transform, kind: .mesh(data))
        scene = try applied(.addObject(object: object, mesh: mesh), to: scene)
        return object.id
    }

    /// A library with one kind of honey that gets its color after 5 cm.
    private func library() -> (scene: DocumentSnapshot, honey: MaterialID) {
        var scene = DocumentSnapshot.makeEmpty(name: "Sweets"), honey = MaterialResource(name: "Honey", baseColorFactor: [0.86, 0.4, 0.03, 1])
        (honey.transmissionFactor, honey.tintDepth) = (0.92, 0.05)
        scene.materials[honey.id] = honey
        return (scene, honey.id)
    }

    /// Drops the honey as the app and the tools do. Returns the material the object has now.
    private func drop(_ shop: (scene: DocumentSnapshot, honey: MaterialID), on id: ObjectID, _ method: AssetMethod, _ scene: inout DocumentSnapshot) throws -> (material: MaterialResource, notes: [String]) {
        let depth = ColorDepthFit.depth(of: id, slot: 0, in: scene)
        let made = try AssetImport(.material(shop.honey), from: shop.scene, path: "Sweets.macpoly", method: method, into: scene, slot: .init(objectID: id, index: 0, depth: depth))
        scene = try applied(made.command, to: scene)
        let used = try XCTUnwrap(scene.objects[id]?.kind.meshData?.materialSlots[0])
        XCTAssertEqual(used, made.materialID)
        return (try XCTUnwrap(scene.materials[used]), made.notes)
    }

    private func ball(_ radius: Double) -> MeshHandle { .uvSphere(radius: radius, segments: 48, rings: 24) }

    func testDepthFollowsTheShape() throws {
        var scene = DocumentSnapshot.makeEmpty()
        func depth(_ id: ObjectID) -> Double? { ColorDepthFit.depth(of: id, slot: 0, in: scene) }
        for radius in [0.004, 0.05, 1, 40] {
            let id = try add("Ball", ball(radius), to: &scene)
            XCTAssertEqual(try XCTUnwrap(depth(id)), 2 * radius, accuracy: 0.03 * radius, "A ball is as deep as it is wide")
        }
        let scaled = try add("Scaled", ball(1), Transform(translation: [3, 0, 0], scale: [0.1, 0.1, 0.1]), to: &scene)
        XCTAssertEqual(try XCTUnwrap(depth(scaled)), 0.2, accuracy: 0.003)
        let thread = try add("Thread", .cylinder(radius: 0.01, height: 3, segments: 32), to: &scene)
        XCTAssertEqual(try XCTUnwrap(depth(thread)), 0.03, accuracy: 0.001, "The length of a thread does not count")
        let sheet = try add("Sheet", .plane(), to: &scene)
        XCTAssertNil(depth(sheet))
        XCTAssertNil(ColorDepthFit.depth(of: thread, slot: 1, in: scene), "No faces have this slot")
        XCTAssertNil(ColorDepthFit.depth(volume: .nan, area: 1))
    }

    func testEveryDropLooksLikeItsTile() throws {
        let shop = library()
        for method in [AssetMethod.reuse, .append] {
            var scene = DocumentSnapshot.makeEmpty()
            let large = try add("Large", ball(1), to: &scene), twin = try add("Twin", ball(1.05), to: &scene), small = try add("Small", ball(0.02), to: &scene)
            let first = try drop(shop, on: large, method, &scene), before = scene
            XCTAssertEqual(first.material.tintDepth, 2, accuracy: 0.03)
            XCTAssertEqual(first.notes, [])
            let second = try drop(shop, on: twin, method, &scene)
            if method == .reuse { XCTAssertEqual(second.material.id, first.material.id, "Nearly the same size shares one material") }
            let third = try drop(shop, on: small, method, &scene)
            XCTAssertEqual(third.material.tintDepth, 0.04, accuracy: 0.001)
            XCTAssertEqual(third.notes, [])
            XCTAssertEqual(scene.materials[first.material.id], first.material, "The first ball keeps its look")
            if method == .reuse {
                XCTAssertEqual(scene.materials.count, before.materials.count + 1)
                let another = try add("Another Small", ball(0.021), to: &scene)
                XCTAssertEqual(try drop(shop, on: another, .reuse, &scene).material.id, third.material.id)
            }
        }
    }

    func testOneUndoStepTakesItBack() throws {
        let shop = library()
        var scene = DocumentSnapshot.makeEmpty()
        let id = try add("Ball", ball(1), to: &scene), history = TransactionHistory(initialSnapshot: scene)
        let made = try AssetImport(.material(shop.honey), from: shop.scene, path: "", method: .reuse, into: scene,
                                   slot: .init(objectID: id, index: 0, depth: ColorDepthFit.depth(of: id, slot: 0, in: scene)))
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    func testAnUpdateOfTheLibraryKeepsTheFit() throws {
        var shop = library(), scene = DocumentSnapshot.makeEmpty()
        let large = try add("Large", ball(1), to: &scene), small = try add("Small", ball(0.02), to: &scene)
        let honey = try drop(shop, on: large, .link, &scene).material
        XCTAssertEqual(honey.tintDepth, 2, accuracy: 0.03)
        shop.scene.generation += 1
        shop.scene.materials[shop.honey]?.roughnessFactor = 0.11
        let link = try XCTUnwrap(scene.libraryLinks.first)
        let update = try LibraryService.prepare(.resync(link.id), source: shop.scene, path: "Sweets.macpoly", destination: scene)
        XCTAssertTrue(update.conflicts.isEmpty)
        scene = try applied(update.command(), to: scene)
        XCTAssertEqual(scene.materials[honey.id]?.roughnessFactor, 0.11)
        XCTAssertEqual(scene.materials[honey.id]?.tintDepth, honey.tintDepth)
        // A link has one material for all, so the second object says that it shares it.
        let second = try drop(shop, on: small, .link, &scene)
        XCTAssertEqual(second.material.id, honey.id)
        XCTAssertEqual(second.material.tintDepth, honey.tintDepth)
        XCTAssertEqual(second.notes.count, 1)
    }

    func testOtherMaterialsAndFlatShapesStayAsTheyAre() throws {
        var shop = library(), scene = DocumentSnapshot.makeEmpty()
        let sheet = try add("Sheet", .plane(), to: &scene), large = try add("Large", ball(1), to: &scene)
        XCTAssertEqual(try drop(shop, on: sheet, .append, &scene).material.tintDepth, 0.05)
        shop.scene.materials[shop.honey]?.tintDepth = 0
        XCTAssertEqual(try drop(shop, on: large, .append, &scene).material.tintDepth, 0)
    }
}
