import PolyCore
@testable import PolyStorage
import XCTest

final class ProjectPaletteStorageTests: XCTestCase {
    func testAPaletteIsSavedAndOlderVersionsRefuseIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("palette-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Palette.macpoly")
        var scene = DocumentSnapshot.makeEmpty()
        let plain = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertFalse(plain.manifest.requiredFeatures.contains("project-palette.v1"))
        XCTAssertNil(try PackageCodec.encodeScene(from: scene).range(of: Data("palettes".utf8)))

        let material = MaterialResource(name: "Leaf"), mesh = MeshID()
        scene.materials[material.id] = material
        scene.meshes[mesh] = .plane(id: mesh, width: 1, depth: 1, segX: 2, segZ: 2)
        let object = SceneObject(name: "Ground", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [material.id])))
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        var palette = ProjectPalette(lookName: "Summer")
        let grass = try palette.add("Grass", .init(color: [0.1, 0.5, 0.05], roughness: 0.6, metallic: 0.2)), winter = try palette.addLook("Winter")
        palette.set(slot: grass, .init(color: [0.8, 0.9, 1]), look: winter)
        palette.link(material.id, to: grass)
        try run(scene.paletteCommand(palette, label: ""))
        let house = try scene.addingBuilding()
        try run(house.command)
        try run(scene.followingPaletteColor(grass, input: "wallColor", of: house.id))
        XCTAssertNotNil(try PackageCodec.encodeScene(from: scene).range(of: Data("inputColors".utf8)))
        try run(ColorPainting.fill([object.id], color: [0.1, 0.5, 0.05], faces: nil, paletteSlot: grass, in: scene))

        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(saved.manifest.requiredFeatures.contains("project-palette.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.palettes, scene.palettes)
        XCTAssertEqual(read.semanticHash(), scene.semanticHash())
        XCTAssertEqual(read.meshes[mesh]?.followsPalette, true)
        XCTAssertEqual(read.objects[house.id]?.kind.meshData?.geometryGraph?.inputColors, ["wallColor": grass])

        // The look can still be changed in the opened project.
        palette.choose(look: winter)
        let snow = try DocumentReducer.apply(command: read.paletteCommand(palette, label: ""), to: read, selection: .init()).get().snapshot
        XCTAssertEqual(Set(snow.meshes[mesh]?.cornerColors() ?? []), [[0.8, 0.9, 1, 1]])
        XCTAssertEqual(snow.objects[house.id]?.kind.meshData?.geometryGraph?.inputValues["wallColor"], .color([0.8, 0.9, 1, 1]))
        XCTAssertEqual(snow.materials[material.id]?.baseColorFactor, [0.8, 0.9, 1, 1])

        var tampered = saved.manifest
        tampered.requiredFeatures.removeAll { $0 == "project-palette.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: tampered, snapshot: scene, limits: .default))
    }
}
