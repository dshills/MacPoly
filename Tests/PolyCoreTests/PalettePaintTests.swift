import XCTest
import simd
@testable import PolyCore

/// Painting on shapes whose material follows the palette.
final class PalettePaintTests: XCTestCase {
    private struct Scene { var snapshot: DocumentSnapshot; let ids: [ObjectID]; let mesh: MeshID; let material: MaterialID; let winter: UUID; let summer: UUID }
    private let grass = SIMD3<Double>(0.1, 0.5, 0.05), snow = SIMD3<Double>(0.8, 0.85, 0.9), clay = SIMD3<Double>(0.5, 0.2, 0.1)

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    /// Two cubes with one material that follows ‘Ground’: grass in summer, snow in winter. ‘Clay’ is the same in both.
    private func scene(summer: SIMD3<Double>? = nil) throws -> Scene {
        var scene = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        let first = summer ?? grass, material = MaterialResource(name: "Ground", baseColorFactor: SIMD4(first, 1), roughnessFactor: 0.8)
        scene.materials[material.id] = material
        var meshes = [MeshID]()
        for name in ["Hill", "Path"] {
            let mesh = MeshID()
            scene.meshes[mesh] = .cube(id: mesh, size: [2, 2, 2])
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [material.id])))
            scene.objects[object.id] = object
            ids.append(object.id)
            meshes.append(mesh)
        }
        scene.objectOrder = ids
        var palette = ProjectPalette(lookName: "Summer")
        let ground = try palette.add("Ground", .init(color: first)), summerID = palette.activeLookID
        try palette.add("Clay", .init(color: clay))
        palette.link(material.id, to: ground)
        let winter = try palette.addLook("Winter")
        palette.set(slot: ground, .init(color: snow), look: winter)
        return Scene(snapshot: try run(scene.paletteCommand(palette, label: "Make Palette"), scene), ids: ids, mesh: meshes[0], material: material.id, winter: winter, summer: summerID)
    }

    private func choosing(_ look: UUID, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var palette = try XCTUnwrap(scene.palette)
        palette.choose(look: look)
        return try run(scene.paletteCommand(palette, label: "Look"), scene)
    }

    /// What a corner shows: its color times the color of its material.
    private func shown(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> [SIMD3<Double>] {
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID])
        let base = try XCTUnwrap(data.materialSlots[0].flatMap { scene.materials[$0] }).baseColorFactor
        let colors = mesh.cornerColors() ?? Array(repeating: .one, count: mesh.cornerCount)
        return colors.map { SIMD3(Double($0.x) * base.x, Double($0.y) * base.y, Double($0.z) * base.z) }
    }

    private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_abs(a - b).max() < 1e-6 }

    private func paintedFace(_ s: Scene, _ scene: DocumentSnapshot, slot: Int? = 1) throws -> DocumentSnapshot {
        let face = try XCTUnwrap(scene.meshes[s.mesh]?.faces.first)
        return try run(ColorPainting.fill([s.ids[0]], color: clay, faces: [UInt64(face.id)], paletteSlot: slot, in: scene), scene)
    }

    func testPaintOverAPaletteColorFollowsEveryLookExactly() throws {
        let s = try scene(), painted = try paintedFace(s, s.snapshot)
        let before = try shown(s.ids[0], painted)
        XCTAssertEqual(before.filter { close($0, clay) }.count, 4)
        XCTAssertEqual(before.filter { close($0, grass) }.count, 20)
        XCTAssertEqual(painted.objects[s.ids[1]]?.kind.meshData?.materialSlots, [s.material], "the other shape keeps the material that follows the palette")
        XCTAssertEqual(painted.palette?.slot(of: s.material), 0)

        let winter = try choosing(s.winter, painted), cold = try shown(s.ids[0], winter)
        XCTAssertEqual(cold.filter { close($0, clay) }.count, 4, "the paint is not tinted by the look")
        XCTAssertEqual(cold.filter { close($0, snow) }.count, 20, "bare parts follow the palette")
        XCTAssertTrue(try shown(s.ids[1], winter).allSatisfy { close($0, snow) })

        let back = try choosing(s.summer, winter)
        XCTAssertEqual(back.meshes[s.mesh]?.cornerColors(), painted.meshes[s.mesh]?.cornerColors(), "going back gives exactly the same colors")
        XCTAssertEqual(back.materials, painted.materials)
    }

    func testPaintFromOutsideThePaletteStays() throws {
        let s = try scene(), winter = try choosing(s.winter, paintedFace(s, s.snapshot, slot: nil)), cold = try shown(s.ids[0], winter)
        XCTAssertEqual(cold.filter { close($0, clay) }.count, 4)
        XCTAssertEqual(cold.filter { close($0, snow) }.count, 20)
    }

    func testErasingInAnotherLookBringsTheColorOfThatLook() throws {
        let s = try scene(), winter = try choosing(s.winter, paintedFace(s, s.snapshot)), mesh = try XCTUnwrap(winter.meshes[s.mesh])
        XCTAssertTrue(try XCTUnwrap(mesh.groundColors).allSatisfy { close(SIMD3(Double($0.x), Double($0.y), Double($0.z)), snow) })
        var stroke = try ColorStroke(mesh: mesh, world: matrix_identity_double4x4)
        for x in [-1.0, 1.0] { for y in [-1.0, 1.0] { for z in [-1.0, 1.0] {
            stroke.begin()
            _ = stroke.move(to: [x, y, z], brush: ColorBrush(radius: 1.5, hardness: 1, color: .zero, mode: .erase))
        } } }
        let erased = try stroke.finished()
        XCTAssertTrue(try XCTUnwrap(erased.cornerColors()).allSatisfy { close(SIMD3(Double($0.x), Double($0.y), Double($0.z)), snow) })
        XCTAssertTrue(try XCTUnwrap(erased.activeColorLayerID.flatMap { erased.paletteKeys(layerID: $0) }).allSatisfy { $0 == PaletteKeys.key(slot: 0) }, "erased parts follow the palette again")
    }

    func testDeletingThePaintBringsBackTheMaterialThatFollows() throws {
        let s = try scene(), winter = try choosing(s.winter, paintedFace(s, s.snapshot))
        let layer = try XCTUnwrap(winter.meshes[s.mesh]?.colorLayers.first?.id)
        let plain = try run(ColorPainting.removeLayer(layer, of: s.ids[0], in: winter), winter)
        XCTAssertEqual(plain.objects[s.ids[0]]?.kind.meshData?.materialSlots, [s.material])
        XCTAssertEqual(plain.meshes[s.mesh]?.allColorLayers.count, 0, "no hidden layer stays behind")
        XCTAssertTrue(try shown(s.ids[0], choosing(s.summer, plain)).allSatisfy { close($0, grass) })
    }

    func testAWhitePaletteColorDoesNotTintThePaintLater() throws {
        let s = try scene(summer: .one), cold = try shown(s.ids[0], choosing(s.winter, paintedFace(s, s.snapshot)))
        XCTAssertEqual(cold.filter { close($0, clay) }.count, 4)
        XCTAssertEqual(cold.filter { close($0, snow) }.count, 20)
    }

    func testCollectingLeavesTheWhiteUnderPaintAlone() throws {
        let s = try scene()
        var bare = s.snapshot
        bare = try run(bare.paletteCommand(nil, label: "Remove"), bare)
        bare = try paintedFace(s, bare, slot: nil)
        let made = try run(bare.collectingPalette().command, bare), palette = try XCTUnwrap(made.palette)
        XCTAssertFalse(palette.colors.contains { palette.paint(slot: $0.slot)?.color == .one })
        XCTAssertEqual(made.meshes[s.mesh]?.cornerColors(), bare.meshes[s.mesh]?.cornerColors(), "collecting changes no color")
        XCTAssertNotNil(made.meshes[s.mesh]?.groundLayerID.flatMap { made.meshes[s.mesh]?.paletteKeys(layerID: $0) })
    }

    func testGivingAPaintedShapeAPaletteColorFillsIt() throws {
        let s = try scene(), painted = try paintedFace(s, s.snapshot)
        let whole = try run(painted.assigningPaletteColor(1, to: s.ids), painted)
        for id in s.ids { XCTAssertTrue(try shown(id, whole).allSatisfy { close($0, clay) }) }
    }
}
