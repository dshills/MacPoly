import PolyCore
import XCTest

final class NewSceneTests: XCTestCase {
    func testANewProjectStartsWithSoftShadowsAndAGentleGlow() {
        let old = DocumentSnapshot.makeDefault(), new = old.asNewScene()
        XCTAssertEqual(old.environment.postProcess, PostProcessSettings(), "Plain scenes stay as they were.")
        XCTAssertEqual(new.environment.postProcess, .newScene)
        XCTAssertTrue(new.environment.postProcess.bloomEnabled)
        XCTAssertFalse(new.environment.postProcess.ssaoEnabled, "Too slow in the scene's own light so far")
        XCTAssertEqual(new.environment.postProcess.toneMapper, .aces)
        XCTAssertEqual(new.objects.values.compactMap { $0.kind.lightData?.shaping.sunAngleDegrees }, [LightShaping.newSunAngle])
        XCTAssertEqual(new.asNewScene().semanticHash(), new.semanticHash())

        // Someone's own effects and the lights of an imported scene stay.
        var chosen = old
        chosen.environment.postProcess = .studioCinema
        XCTAssertEqual(chosen.asNewScene().environment.postProcess, .studioCinema)
        XCTAssertEqual(old.asNewScene(imported: true).objects.values.compactMap(\.kind.lightData?.shaping), [.standard])
    }

    func testNewLampsHaveASizeOnlyInNewProjectsAndOnlyWithoutOneOfTheirOwn() {
        let old = DocumentSnapshot.makeEmpty(), new = old.asNewScene()
        let point = LightData(kind: .point), spot = LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 35)), area = LightData(kind: .area(width: 1, height: 1))
        XCTAssertEqual(old.asNewLight(point), point)
        XCTAssertEqual(new.asNewLight(point).shaping.sourceRadius, LightShaping.newLampRadius)
        XCTAssertEqual(new.asNewLight(spot).shaping.sourceRadius, LightShaping.newLampRadius)
        XCTAssertEqual(new.asNewLight(area), area)
        let own = LightData(kind: .directional, shaping: .init(sunAngleDegrees: 6))
        XCTAssertEqual(new.asNewLight(own), own)
    }

    func testChoosingAFilmLookKeepsTheTunedCanvas() {
        var effects = PostProcessSettings.newScene
        effects.toneMapper = .agx
        effects.colorLook = .kodak2383
        XCTAssertTrue(effects.hasNewSceneLight)
        effects.bloomIntensity = 0.5
        XCTAssertFalse(effects.hasNewSceneLight)
        XCTAssertFalse(PostProcessSettings().hasNewSceneLight)
    }
}
