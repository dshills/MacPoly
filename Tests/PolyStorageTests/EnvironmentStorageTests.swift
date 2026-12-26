import PolyCore
@testable import PolyStorage
import XCTest

/// Light, sky, haze and look of a project come back as they were saved.
final class EnvironmentStorageTests: XCTestCase {
    private func write(_ scene: DocumentSnapshot) throws -> (manifest: PackageManifest, scene: DocumentSnapshot, json: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        let json = try String(contentsOf: url.appendingPathComponent("scene.json"), encoding: .utf8)
        return (manifest, try PackageReader().read(at: url).snapshot, json)
    }

    private let mist = AtmosphereSettings(fogDensity: 0.07, fogColor: SIMD3(0.9, 0.4, 0.2), fogHeightFalloff: 0.6,
                                          fogBaseHeight: -1.5, fogStartDistance: 3, fogMaxOpacity: 0.5)

    func testHazeIsThereAfterReopening() throws {
        for haze in [mist, .goldenMist, .blueHourHaze, .alpineFog] {
            var scene = DocumentSnapshot.makeDefault()
            scene.environment.atmosphere = haze
            let (manifest, reopened, _) = try write(scene)
            XCTAssertEqual(reopened.environment.atmosphere, haze)
            XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
            XCTAssertFalse(reopened.isReadOnly)
            XCTAssertTrue(manifest.requiredFeatures.contains("haze.v1"))
            XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        }
    }

    /// Haze turned down to nothing keeps its color for later. It is not seen, so earlier versions may still open the project.
    func testHazeThatIsTurnedOffKeepsItsSettings() throws {
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.atmosphere = mist
        scene.environment.atmosphere.fogDensity = 0
        let (manifest, reopened, _) = try write(scene)
        XCTAssertEqual(reopened.environment.atmosphere, scene.environment.atmosphere)
        XCTAssertFalse(manifest.requiredFeatures.contains("haze.v1"))
    }

    func testProjectsWithoutHazeAreWrittenAsBefore() throws {
        let scene = DocumentSnapshot.makeDefault()
        let (manifest, reopened, json) = try write(scene)
        XCTAssertFalse(json.contains("atmosphere"))
        XCTAssertFalse(manifest.requiredFeatures.contains("haze.v1"))
        XCTAssertEqual(reopened.environment, scene.environment)
    }

    /// Older versions would lose the weather without a word, so they may not open such a project.
    func testWeatherIsThereAfterReopening() throws {
        for weather in [WeatherSettings(kind: .rain), WeatherSettings(kind: .snow, amount: 1, windSpeed: 40, windDirection: 360, wetness: 0.5, scale: 0.01)] {
            var scene = DocumentSnapshot.makeDefault()
            scene.environment.weather = weather
            let (manifest, reopened, _) = try write(scene)
            XCTAssertEqual(reopened.environment.weather, weather)
            XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
            XCTAssertTrue(manifest.requiredFeatures.contains("weather.v1"))
        }
        let (manifest, reopened, json) = try write(DocumentSnapshot.makeDefault())
        XCTAssertFalse(json.contains("weather"))
        XCTAssertFalse(manifest.requiredFeatures.contains("weather.v1"))
        XCTAssertNil(reopened.environment.weather)
    }

    /// Calculated night skies from before the stars stay dark, and earlier versions may still open them.
    func testOnlyNewNightsHaveStars() throws {
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.sunSky = SunSky(placement: .angles(elevation: -30, azimuth: 80), starryNight: false)
        let old = try write(scene)
        XCTAssertFalse(old.json.contains("starryNight"))
        XCTAssertFalse(old.manifest.requiredFeatures.contains("starry-night.v1"))
        XCTAssertEqual(old.scene.environment.sunSky?.starryNight, false)
        scene.environment.sunSky = SunSky(placement: .angles(elevation: -30, azimuth: 80))
        let new = try write(scene)
        XCTAssertTrue(new.manifest.requiredFeatures.contains("starry-night.v1"))
        XCTAssertEqual(new.scene.environment, scene.environment)
        XCTAssertNotEqual(new.scene.semanticHash(), old.scene.semanticHash())
    }

    /// Light under water is new. Projects from before must neither gain it nor ask for a newer MacPoly.
    func testOnlyNewScenesHaveLightUnderWater() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let old = try write(scene)
        XCTAssertFalse(old.json.contains("waterLight"))
        XCTAssertFalse(old.manifest.requiredFeatures.contains("water-light.v1"))
        XCTAssertEqual(old.scene.environment.waterLight, 0)
        scene = scene.asNewScene()
        XCTAssertEqual(scene.environment.waterLight, 1)
        scene.environment.waterLight = 0.5
        let new = try write(scene)
        XCTAssertTrue(new.manifest.requiredFeatures.contains("water-light.v1"))
        XCTAssertEqual(new.scene.environment, scene.environment)
        XCTAssertNotEqual(new.scene.semanticHash(), old.scene.semanticHash())
    }

    func testOnlyNewScenesHaveSunbeams() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let old = try write(scene)
        XCTAssertFalse(old.json.contains("sunShafts"))
        XCTAssertFalse(old.manifest.requiredFeatures.contains("sun-shafts.v1"))
        XCTAssertEqual(old.scene.environment.sunShafts, 0)
        XCTAssertEqual(scene.asNewScene().environment.sunShafts, 1)
        scene.environment.sunShafts = 0.5
        let new = try write(scene)
        XCTAssertTrue(new.manifest.requiredFeatures.contains("sun-shafts.v1"))
        XCTAssertEqual(new.scene.environment, scene.environment)
        XCTAssertNotEqual(new.scene.semanticHash(), old.scene.semanticHash())
    }

    /// Northern lights chosen before the gentle ones existed keep their brightness, and earlier versions may still open them.
    func testOnlyNewlyChosenNorthernLightsAreGentle() throws {
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.preset = .auroraNight
        scene.environment.hdriVisibleInBackground = true
        let (old, reopened, json) = try write(scene)
        XCTAssertFalse(json.contains("softAurora"))
        XCTAssertFalse(old.requiredFeatures.contains("soft-aurora.v1"))
        XCTAssertFalse(reopened.environment.softAurora)

        scene.environment.choose(.auroraNight)
        XCTAssertFalse(scene.environment.softAurora, "choosing the same sky again changed it")
        scene.environment.choose(.sunset)
        XCTAssertFalse(scene.environment.softAurora)
        scene.environment.choose(.auroraNight)
        XCTAssertTrue(scene.environment.softAurora)
        let new = try write(scene)
        XCTAssertTrue(new.manifest.requiredFeatures.contains("soft-aurora.v1"))
        XCTAssertTrue(new.scene.environment.softAurora)
        XCTAssertNotEqual(new.scene.semanticHash(), reopened.semanticHash())
    }

    /// Projects from before the repair keep their look, and earlier versions may still open them. New ones get all the light.
    func testOnlyNewProjectsGetAllTheSunlightOfTheSky() throws {
        let (old, reopened, json) = try write(DocumentSnapshot.makeDefault())
        XCTAssertFalse(json.contains("fullSkyLight"))
        XCTAssertFalse(old.requiredFeatures.contains("full-sky-light.v1"))
        XCTAssertFalse(reopened.environment.fullSkyLight)
        let new = try write(DocumentSnapshot.makeDefault().asNewScene())
        XCTAssertTrue(new.manifest.requiredFeatures.contains("full-sky-light.v1"))
        XCTAssertTrue(new.scene.environment.fullSkyLight)
        XCTAssertNotEqual(new.scene.semanticHash(), reopened.semanticHash())
    }

    /// A writer checks its copy by this hash, so haze that gets lost must show in it.
    func testHazeIsPartOfTheHash() {
        let clear = DocumentSnapshot.makeDefault()
        var hazy = clear
        hazy.environment.atmosphere = mist
        XCTAssertNotEqual(clear.semanticHash(), hazy.semanticHash())
    }

    func testDamagedHazeIsRefused() throws {
        for damage in [["fogDensity": CanonicalJSONValue.string("thick")], ["fogDensity": .double(-1)], ["fogMaxOpacity": .double(2)], ["fogColor": .array([.double(1)])]] {
            var haze = try XCTUnwrap(PackageCodec.encodeHaze(mist).objectValue)
            haze.merge(damage) { $1 }
            XCTAssertThrowsError(try PackageCodec.decodeHaze(.object(haze), member: "scene.json"))
        }
        XCTAssertEqual(try PackageCodec.decodeHaze(PackageCodec.encodeHaze(mist), member: "scene.json"), mist)
    }

    /// Every setting is changed by itself. A new one fails here until it is listed, and then until it is stored.
    func testEverySettingOfTheEnvironmentIsStored() throws {
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="))
        let sky = ImageResource(name: "Sky", format: .png, width: 1, height: 1, encodedBytes: png)
        let environment: [String: (inout EnvironmentSettings) -> Void] = [
            "preset": { $0.preset = .daylight }, "backgroundColor": { $0.backgroundColor = SIMD3(0.3, 0.2, 0.1) },
            "exposureStops": { $0.exposureStops = 1.5 }, "ambientIntensity": { $0.ambientIntensity = 0.8 },
            "studioPreviewOverride": { $0.studioPreviewOverride = true }, "hdriImageID": { $0.hdriImageID = sky.id },
            "hdriRotationDegrees": { $0.hdriRotationDegrees = 40 }, "hdriBackgroundBlur": { $0.hdriBackgroundBlur = 0.6 },
            "hdriVisibleInBackground": { $0.hdriVisibleInBackground = true }, "postProcess": { $0.postProcess.fxaaEnabled = true },
            "atmosphere": { $0.atmosphere = .alpineFog }, "waterLight": { $0.waterLight = 0.5 }, "sunShafts": { $0.sunShafts = 0.5 }, "softAurora": { $0.softAurora = true }, "fullSkyLight": { $0.fullSkyLight = true },
            "weather": { $0.weather = WeatherSettings(kind: .snow, amount: 0.3, windSpeed: 5, windDirection: 200, scale: 0.5) },
            "sunSky": { $0.sunSky = SunSky(placement: .angles(elevation: 12, azimuth: 250), northDegrees: 30, haze: 0.6) }
        ]
        let look: [String: (inout EnvironmentSettings) -> Void] = [
            "ssaoEnabled": { $0.postProcess.ssaoEnabled = true }, "ssaoIntensity": { $0.postProcess.ssaoIntensity = 1.2 },
            "ssaoRadius": { $0.postProcess.ssaoRadius = 1.1 }, "ssaoSurroundingsOnly": { $0.postProcess.ssaoSurroundingsOnly = false }, "bloomSpread": { $0.postProcess.bloomSpread = 0.1 }, "bloomEnabled": { $0.postProcess.bloomEnabled = true },
            "bloomThreshold": { $0.postProcess.bloomThreshold = 2 }, "bloomIntensity": { $0.postProcess.bloomIntensity = 0.9 },
            "fxaaEnabled": { $0.postProcess.fxaaEnabled = true }, "vignetteIntensity": { $0.postProcess.vignetteIntensity = 0.3 },
            "toneMapper": { $0.postProcess.toneMapper = ToneMapperMode.allCases.first { $0 != .aces }! },
            "anamorphicGlare": { $0.postProcess.anamorphicGlare = 0.4 }, "chromaticAberration": { $0.postProcess.chromaticAberration = 0.2 },
            "colorLook": { $0.postProcess.colorLook = .goldenHour }, "filmGrain": { $0.postProcess.filmGrain = 0.25 }
        ]
        let haze: [String: (inout EnvironmentSettings) -> Void] = [
            "fogDensity": { $0.atmosphere.fogDensity = 0.2 }, "fogColor": { $0.atmosphere.fogColor = SIMD3(1, 0, 0.5) },
            "fogHeightFalloff": { $0.atmosphere.fogHeightFalloff = 1 }, "fogBaseHeight": { $0.atmosphere.fogBaseHeight = -4 },
            "fogStartDistance": { $0.atmosphere.fogStartDistance = 7 }, "fogMaxOpacity": { $0.atmosphere.fogMaxOpacity = 0.3 }
        ]
        for (value, changes) in [(EnvironmentSettings() as Any, environment), (PostProcessSettings(), look), (AtmosphereSettings(), haze)] {
            XCTAssertEqual(Set(Mirror(reflecting: value).children.compactMap(\.label)), Set(changes.keys))
            for (name, change) in changes.sorted(by: { $0.key < $1.key }) {
                var scene = DocumentSnapshot.makeDefault()
                scene.images[sky.id] = sky
                change(&scene.environment)
                XCTAssertNotEqual(scene.environment, DocumentSnapshot.makeDefault().environment, name)
                XCTAssertEqual(try write(scene).scene.environment, scene.environment, "\(name) is lost on saving")
            }
        }
    }

    /// Projects saved with the effect on, before it could leave sun and lamps alone, keep their look. All others get the new way.
    func testDarkenedCornersKeepTheWayTheyWereSaved() throws {
        for (on, new) in [(true, true), (true, false), (false, true), (false, false)] {
            var scene = DocumentSnapshot.makeDefault()
            scene.environment.postProcess = PostProcessSettings(ssaoEnabled: on, ssaoSurroundingsOnly: new, fxaaEnabled: true)
            XCTAssertEqual(try write(scene).scene.environment.postProcess, scene.environment.postProcess)
        }
        func read(_ json: String) throws -> PostProcessSettings { try JSONDecoder().decode(PostProcessSettings.self, from: Data(json.utf8)) }
        XCTAssertFalse(try read(#"{"ssaoEnabled": true}"#).ssaoSurroundingsOnly)
        XCTAssertTrue(try read(#"{"bloomEnabled": true}"#).ssaoSurroundingsOnly)
        var old = DocumentSnapshot.makeDefault(), new = old
        old.environment.postProcess = PostProcessSettings(ssaoEnabled: true, ssaoSurroundingsOnly: false)
        new.environment.postProcess = PostProcessSettings(ssaoEnabled: true)
        XCTAssertNotEqual(old.semanticHash(), new.semanticHash())
    }
}
