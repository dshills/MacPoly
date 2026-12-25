import PolyCore
import PolyEvaluation
import simd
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

    /// The wider sun of a new project is not the artist's choice. Its finished pictures stay in the light of the window.
    func testANewProjectKeepsTheLightOfTheView() throws {
        let scene = DocumentSnapshot.makeDefault().asNewScene()
        XCTAssertTrue(ViewLight.suits(scene))
        let lit = try XCTUnwrap(ViewLight.lit(scene, named: "goldenHour"))
        XCTAssertEqual(lit.objects.values.filter(\.renderVisible).compactMap { $0.kind.lightData?.shaping.sunAngleDegrees }, [LightShaping.newSunAngle])
        var shaped = scene
        for (id, object) in shaped.objects {
            guard var light = object.kind.lightData else { continue }
            light.shaping.sunAngleDegrees = 6
            shaped.objects[id]?.kind = .light(light)
        }
        XCTAssertFalse(ViewLight.suits(shaped))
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

    /// A calculated sky and the sun that follows it come into the pictures untouched, whether the sky can be seen or only lights the scene.
    func testTheCalculatedSunAndSkyComeAlong() throws {
        let sky = SunSky(placement: .angles(elevation: 12, azimuth: 250), haze: 0.6)
        for isVisible in [true, false] {
            let start = DocumentSnapshot.makeDefault()
            var scene = try DocumentReducer.apply(command: start.commandToUse(sky), to: start, selection: SelectionState()).get().snapshot
            scene.environment.hdriVisibleInBackground = isVisible
            scene.renderSettings.viewLight = true
            let sun = try XCTUnwrap(scene.environment.sunSky?.sunLightID)
            XCTAssertFalse(ViewLight.suits(scene))
            for name in ViewLight.names {
                let shown = try XCTUnwrap(ViewLight.lit(scene, named: name))
                XCTAssertEqual(shown, scene, name)
                let packet = SceneEvaluator().evaluate(snapshot: shown, aspectRatio: 1)
                XCTAssertEqual(packet.environment.sunSky, scene.environment.sunSky)
                let light = try XCTUnwrap(packet.lights.first { $0.objectID == sun })
                XCTAssertLessThan(simd_distance(light.worldDirection, -sky.directionToSun), 1e-9, "The sun shines from where it stands in the sky")
                XCTAssertGreaterThan(light.linearColor.x, light.linearColor.z, "A low sun is warm")
            }
        }
    }

    func testAKeyLightWithSettingsOfItsOwnStays() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.lightData != nil }?.id)
        guard var light = scene.objects[id]?.kind.lightData else { return XCTFail("No light") }
        light.shaping.temperatureKelvin = 3200
        scene.objects[id]?.kind = .light(light)
        XCTAssertFalse(ViewLight.suits(scene))
        XCTAssertEqual(ViewLight.lit(scene, named: "goldenHour"), scene)
    }
}
