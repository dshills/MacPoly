@testable import PolyCore
import simd
import XCTest

final class LineWeightPaintTests: XCTestCase {
    func testLineWeightsNeverMixWithColors() throws {
        let cube = MeshHandle.cube(size: [2, 2, 2]), count = cube.cornerCount, half = Array(repeating: Float(0.5), count: count)
        let light = try cube.settingLineWeights(half)
        XCTAssertEqual(light.lineWeights, half)
        XCTAssertTrue(light.colorLayers.isEmpty)
        XCTAssertNil(light.activeColorLayerID)
        XCTAssertNil(light.renderColorLayerID)

        let both = try light.fillingColor([0.8, 0.1, 0.1])
        XCTAssertEqual(both.lineWeights, half, "Color leaves line weights alone")
        XCTAssertEqual(both.colorLayers.count, 1)
        XCTAssertNotNil(both.renderColorLayerID, "The first color shows although line weights were there before")
        XCTAssertEqual(both.cornerColors()?.first?.x ?? 0, 0.8, accuracy: 0.001)

        let colored = try cube.fillingColor([0.1, 0.8, 0.1]), later = try colored.settingLineWeights(half)
        XCTAssertEqual(later.activeColorLayerID, colored.activeColorLayerID)
        XCTAssertEqual(later.renderColorLayerID, colored.renderColorLayerID)
        XCTAssertEqual(later.cornerColors(), colored.cornerColors())
        XCTAssertNil(try later.settingLineWeights(nil).lineWeights)
        XCTAssertNil(try later.settingLineWeights(Array(repeating: 1, count: count)).lineWeights, "Even lines need no layer")
        XCTAssertThrowsError(try cube.settingLineWeights([0.5]))
        XCTAssertThrowsError(try cube.settingLineWeights(Array(repeating: 2, count: count)))
    }

    func testAStrokeAndAFillKeepTheMaterial() throws {
        var scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }), meshID = try XCTUnwrap(object.kind.meshData?.meshID)
        func apply(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let materials = scene.materials, corner = try XCTUnwrap(scene.meshes[meshID]?.vertices.first?.position)
        let world = scene.worldMatrix(objectID: object.id) * SIMD4(corner.x, corner.y, corner.z, 1)
        let brush = ColorBrush(radius: 0.2, hardness: 1, color: .zero)
        try apply(ColorPainting.stroke([object.id], through: [SIMD3(world.x, world.y, world.z)], brush: brush, lineWeight: true, in: scene).command)
        let weights = try XCTUnwrap(scene.meshes[meshID]?.lineWeights)
        XCTAssertTrue(weights.contains(0) && weights.contains(1))
        XCTAssertEqual(scene.materials, materials)
        try apply(ColorPainting.fillLineWeight([object.id], weight: 0.25, in: scene))
        XCTAssertEqual(Set(scene.meshes[meshID]?.lineWeights ?? []), [0.25])
        XCTAssertEqual(scene.materials, materials)
        XCTAssertThrowsError(try ColorPainting.fillLineWeight([object.id], weight: 2, in: scene))
    }
}
