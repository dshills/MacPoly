@testable import PolyCore
import simd
import XCTest

final class PointLightTests: XCTestCase {
    private let mark = PointLightMark(samples: 64, bounces: 3, lamps: "1f", shape: "8-6-24-abc", place: "9d")

    func testLightLiesBesidePaintAndStaysOutOfSight() throws {
        let cube = MeshHandle.cube(), light = (0..<cube.cornerCount).map { SIMD3<Float>(Float($0) / 10, 0.5, 2) }
        XCTAssertFalse(cube.hasPointLight)
        XCTAssertNil(cube.pointLight)
        let lit = try cube.settingPointLight(light, mark: mark)
        XCTAssertEqual(lit.pointLight, light)
        XCTAssertEqual(lit.pointLightMarks, [mark])
        XCTAssertEqual(lit.pointLightMarks.first?.settings, LightBakeSettings(samples: 64, bounces: 3))
        XCTAssertTrue(lit.colorLayers.isEmpty)
        XCTAssertNil(lit.cornerColors(), "Ordinary views do not see it.")

        // A layer that is painted afterwards shows at once, and light never takes its place.
        let red = [SIMD4<Float>](repeating: [1, 0, 0, 1], count: cube.cornerCount)
        let painted = try lit.addingColorLayer(name: "Paint", colors: red)
        XCTAssertEqual(painted.cornerColors(), red)
        XCTAssertNotNil(painted.activeColorLayerID)
        XCTAssertEqual(painted.pointLight, light)
        let two = try painted.addingColorLayer(name: "More"), first = try XCTUnwrap(two.renderColorLayerID)
        let one = try two.removingLayer(first, color: true)
        XCTAssertEqual(one.colorLayers.map(\.name), ["More"])
        XCTAssertEqual(one.renderColorLayerID, one.colorLayers.first?.id)
        XCTAssertEqual(one.activeColorLayerID, one.colorLayers.first?.id)
        XCTAssertEqual(try one.removingLayer(XCTUnwrap(one.renderColorLayerID), color: true).pointLight, light)

        let kept = try painted.settingPointLight(light)
        XCTAssertTrue(kept.hasPointLight)
        XCTAssertTrue(kept.pointLightMarks.isEmpty)
        let plain = try kept.settingPointLight(nil)
        XCTAssertFalse(plain.hasPointLight)
        XCTAssertEqual(plain.cornerColors(), red)
    }

    func testFilesGetPaintTimesLight() throws {
        let cube = MeshHandle.cube(), count = cube.cornerCount
        let light = [SIMD3<Float>](repeating: [0.5, 1, 2], count: count)
        let lit = try cube.settingPointLight(light, mark: mark)
        XCTAssertEqual(lit.deliveredColors(lightScale: 0.5)?.map(\.name), ["Light"])
        XCTAssertEqual(lit.deliveredColors(lightScale: 0.5)?.first?.values.first, [0.25, 0.5, 1, 1])
        let painted = try lit.addingColorLayer(name: "Paint", colors: [SIMD4<Float>](repeating: [0.5, 0.5, 0.5, 0.25], count: count)).addingColorLayer(name: "More")
        let colors = try XCTUnwrap(painted.deliveredColors(lightScale: 1))
        XCTAssertEqual(colors.map(\.name), ["Paint", "More"])
        XCTAssertEqual(colors[0].values.first, [0.25, 0.5, 1, 0.25])
        XCTAssertEqual(colors[1].values.first, .one, "Only the layer that shows is lit.")
        XCTAssertEqual(cube.deliveredColors(lightScale: 1)?.count, 0)
    }

    /// The name of the layer is all there is, so it has to hold the largest values.
    func testTheLongestMarkFits() throws {
        let long = PointLightMark(samples: 4096, bounces: 16, lamps: String(UInt64.max, radix: 16),
                                  shape: "4294967295-4294967295-4294967295-" + String(UInt64.max, radix: 16), place: String(UInt64.max, radix: 16))
        let cube = MeshHandle.cube()
        XCTAssertEqual(try cube.settingPointLight([SIMD3<Float>](repeating: .one, count: cube.cornerCount), mark: long).pointLightMarks, [long])
        XCTAssertNil(PointLightMark(layerName: "~light:kept"))
        XCTAssertNil(PointLightMark(layerName: "~light:0:3:a:b:c"))
    }
}
