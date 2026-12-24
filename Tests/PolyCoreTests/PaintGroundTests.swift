@testable import PolyCore
import XCTest
import simd

/// A picked color is the color that people get, also on a shape that already has one.
final class PaintGroundTests: XCTestCase {
    private let red = SIMD4<Double>(0.5, 0.05, 0.03, 1), sand = SIMD3<Double>(0.79, 0.6, 0.34)
    private let redCorner = SIMD4<Float>(0.5, 0.05, 0.03, 1), sandCorner = SIMD4<Float>(0.79, 0.6, 0.34, 1)

    private func scene(_ material: MaterialResource, objects names: [String] = ["Roof"], shared: Bool = false) -> (scene: DocumentSnapshot, ids: [ObjectID]) {
        var scene = DocumentSnapshot.makeEmpty(), ids = [ObjectID](), mesh = MeshID()
        scene.materials[material.id] = material
        for name in names {
            if !shared || ids.isEmpty { mesh = MeshID(); scene.meshes[mesh] = .cube(size: [2, 2, 2]) }
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [material.id])))
            scene.objects[object.id] = object
            ids.append(object.id)
        }
        scene.objectOrder = ids
        return (scene, ids)
    }
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }
    private func material(_ id: ObjectID, _ scene: DocumentSnapshot) -> MaterialResource? {
        scene.objects[id]?.kind.meshData?.materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0] }
    }
    /// What a renderer shows: the color of the material times the color of the corner.
    private func shown(_ id: ObjectID, _ scene: DocumentSnapshot) -> [SIMD4<Float>] {
        guard let data = scene.objects[id]?.kind.meshData, let mesh = scene.meshes[data.meshID], let base = material(id, scene)?.baseColorFactor else { return [] }
        return (mesh.cornerColors() ?? Array(repeating: .one, count: mesh.cornerCount)).map { $0 * SIMD4<Float>(base) }
    }
    private let top = ColorBrush(radius: 0.1, color: SIMD3(0.79, 0.6, 0.34), wholeFaces: true)

    func testAStrokeOnARedRoofGivesThePickedColorAndErasingBringsRedBack() throws {
        let (start, ids) = scene(MaterialResource(name: "Red", baseColorFactor: red)), id = ids[0]
        let painted = try run(ColorPainting.stroke(ids, through: [[0, 1, 0]], brush: top, in: start).command, start)
        XCTAssertEqual(Set(shown(id, painted)), [redCorner, sandCorner])
        XCTAssertEqual(shown(id, painted).filter { $0 == sandCorner }.count, 4)
        XCTAssertEqual(material(id, painted)?.id, material(id, start)?.id, "nobody else uses the material, so it needs no copy")
        let mesh = try XCTUnwrap(painted.objects[id]?.kind.meshData.flatMap { painted.meshes[$0.meshID] })
        XCTAssertEqual(mesh.colorLayers.map(\.name), ["Color"], "the color under the paint is no layer that people see")
        var eraser = top
        eraser.mode = .erase
        let erased = try run(ColorPainting.stroke(ids, through: [[0, 1, 0]], brush: eraser, in: painted).command, painted)
        XCTAssertEqual(Set(shown(id, erased)), [redCorner])
        // A new layer starts from the same color, and without layers the material has it again.
        let second = try mesh.addingColorLayer(name: "Second")
        XCTAssertEqual(Set(second.cornerColors(layerID: second.colorLayers.last?.id) ?? []), [redCorner])
        let bare = try run(ColorPainting.removeLayer(XCTUnwrap(mesh.colorLayers.first?.id), of: id, in: painted), painted)
        XCTAssertEqual(material(id, bare)?.baseColorFactor, red)
        XCTAssertEqual(Set(shown(id, bare)), [redCorner])
        XCTAssertTrue(bare.objects[id]?.kind.meshData.flatMap { bare.meshes[$0.meshID] }?.allColorLayers.isEmpty == true)
    }

    func testAMaterialThatOthersUseStaysAsItIs() throws {
        let (start, ids) = scene(MaterialResource(name: "Red", baseColorFactor: red), objects: ["Roof", "Door", "Gate"])
        let painted = try run(ColorPainting.fill([ids[0], ids[1]], color: sand, in: start), start)
        XCTAssertEqual(Set(shown(ids[0], painted) + shown(ids[1], painted)), [sandCorner])
        XCTAssertEqual(Set(shown(ids[2], painted)), [redCorner])
        XCTAssertEqual(material(ids[0], painted)?.name, "Red Painted")
        XCTAssertEqual(material(ids[0], painted)?.id, material(ids[1], painted)?.id, "shapes that are painted together share one copy")
        XCTAssertEqual(painted.materials.count, 2)
    }

    func testShapesPaintedOneAfterTheOtherShareACopyAndGetTheirMaterialBack() throws {
        let (start, ids) = scene(MaterialResource(name: "Red", baseColorFactor: red), objects: ["Roof", "Door", "Gate"])
        var now = start
        for id in ids.prefix(2) { now = try run(ColorPainting.fill([id], color: sand, in: now), now) }
        XCTAssertEqual(now.materials.count, 2, "\(now.materials.values.map(\.name))")
        XCTAssertEqual(material(ids[0], now)?.id, material(ids[1], now)?.id)
        // Without its paint a shape has the very material it had, and the other one keeps its paint.
        let layer = try XCTUnwrap(now.objects[ids[0]]?.kind.meshData.flatMap { now.meshes[$0.meshID] }?.colorLayers.first?.id)
        let bare = try run(ColorPainting.removeLayer(layer, of: ids[0], in: now), now)
        XCTAssertEqual(material(ids[0], bare)?.id, material(ids[0], start)?.id)
        XCTAssertEqual(Set(shown(ids[1], bare)), [sandCorner])
        XCTAssertEqual(bare.materials.count, 2)
        // A copy that someone changed is no longer the same material.
        var glossy = try XCTUnwrap(material(ids[1], now))
        glossy.roughnessFactor = 0.05
        let changed = try run(.updateMaterial(material: glossy), now)
        let third = try run(ColorPainting.fill([ids[2]], color: sand, in: changed), changed)
        XCTAssertNotEqual(material(ids[2], third)?.id, glossy.id)
    }

    func testLinkedCopiesKeepOneLook() throws {
        let (start, ids) = scene(MaterialResource(name: "Red", baseColorFactor: red), objects: ["Blade", "Blade 2"], shared: true)
        let painted = try run(ColorPainting.stroke([ids[0]], through: [[0, 1, 0]], brush: top, in: start).command, start)
        XCTAssertEqual(shown(ids[0], painted), shown(ids[1], painted))
        XCTAssertEqual(Set(shown(ids[1], painted)), [redCorner, sandCorner])
        XCTAssertEqual(painted.materials.count, 1)
    }

    func testAPatternGoesOnTintingAndSaysSo() throws {
        var bricks = MaterialResource(name: "Bricks", baseColorFactor: red)
        bricks.surfacePattern = try XCTUnwrap(ProceduralSurfacePattern.allCases.first { $0 != .none })
        let (start, ids) = scene(bricks)
        let painted = try run(ColorPainting.fill(ids, color: sand, in: start), start)
        XCTAssertEqual(material(ids[0], painted), bricks)
        XCTAssertTrue(try XCTUnwrap(ColorPainting.note(ids, in: start)).contains("a pattern"))
        XCTAssertNil(ColorPainting.note(scene(MaterialResource(name: "Red", baseColorFactor: red)).ids, in: start))
    }

    func testASmallSoftBrushFindsTheNearestPoint() throws {
        var brush = ColorBrush(radius: 0.05, color: sand)
        let stroke = try ColorStroke(mesh: .cube(size: [2, 2, 2]), world: matrix_identity_double4x4)
        XCTAssertTrue(stroke.move(to: [0.6, 1, 0.7], normal: [0, 1, 0], brush: brush).isEmpty)
        brush.findsPoints = true
        stroke.begin()
        let changed = stroke.move(to: [0.6, 1, 0.7], normal: [0, 1, 0], brush: brush)
        XCTAssertFalse(changed.isEmpty)
        XCTAssertEqual(Set(changed.map { stroke.cornerPositions[$0] }), [[1, 1, 1]])
    }

    func testARoundedSurfaceBelongsToTheShapeBelowIt() throws {
        let stroke = try ColorStroke(mesh: .cube(size: [2, 2, 2]), world: matrix_identity_double4x4)
        let place = try XCTUnwrap(stroke.place(near: [0.1, 0.8, 0.2], reach: 0.5))
        XCTAssertLessThan(simd_distance(place, [0.1, 1, 0.2]), 1e-9)
        XCTAssertNil(stroke.place(near: [5, 0, 0], reach: 0.5))
    }
}
