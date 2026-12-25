import PolyCore
import XCTest
@testable import PolyMetal

final class ViewLightTests: XCTestCase {
    func testLightsASceneWithoutLightsOfItsOwn() throws {
        let scene = DocumentSnapshot.makeDefault()
        XCTAssertTrue(ViewLight.suits(scene))
        for name in ViewLight.names {
            let lit = try XCTUnwrap(ViewLight.lit(scene, named: name))
            let lamps = lit.objects.values.filter { $0.renderVisible && $0.kind.lightData != nil }
            XCTAssertEqual(lamps.count, 1, name)
            let image = try XCTUnwrap(lit.environment.hdriImageID.flatMap { lit.images[$0] })
            let decoded = try HDRILoader.decodeRadianceHDR(data: image.encodedBytes)
            XCTAssertEqual(decoded.width, 512)
            XCTAssertTrue(lit.environment.hdriVisibleInBackground)
            // A stopped render goes on only if the scene is the same again.
            XCTAssertEqual(lit.objects.keys.sorted { $0.uuidString < $1.uuidString }, ViewLight.lit(scene, named: name)?.objects.keys.sorted { $0.uuidString < $1.uuidString })
        }
        XCTAssertNil(ViewLight.lit(scene, named: "disco"))
    }

    func testLeavesTheArtistsLightAlone() {
        var sky = DocumentSnapshot.makeDefault()
        sky.environment.hdriVisibleInBackground = true
        var fog = DocumentSnapshot.makeDefault()
        fog.environment.atmosphere.fogDensity = 0.1
        var lamp = DocumentSnapshot.makeDefault()
        let light = SceneObject(name: "Lamp", collectionID: lamp.rootCollectionID, kind: .light(LightData(kind: .point, intensity: 40)))
        lamp.objects[light.id] = light
        lamp.objectOrder.append(light.id)
        lamp.collections[lamp.rootCollectionID]?.objectIDs.append(light.id)
        for scene in [sky, fog, lamp] {
            XCTAssertFalse(ViewLight.suits(scene))
            XCTAssertEqual(ViewLight.lit(scene, named: "goldenHour")?.objects.count, scene.objects.count)
        }
    }
}
