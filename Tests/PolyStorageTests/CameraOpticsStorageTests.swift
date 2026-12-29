import PolyCore
@testable import PolyStorage
import XCTest

final class CameraOpticsStorageTests: XCTestCase {
    private func write(_ scene: DocumentSnapshot) throws -> (manifest: PackageManifest, scene: DocumentSnapshot, files: [String: Data]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        let files = try ["scene.json", "render.json"].reduce(into: [String: Data]()) {
            $0[$1] = try Data(contentsOf: url.appendingPathComponent($1))
        }
        return (manifest, try PackageReader().read(at: url).snapshot, files)
    }

    private func camera(_ name: String, _ optics: CameraOptics, in scene: inout DocumentSnapshot) -> ObjectID {
        let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .camera(CameraData(optics: optics)))
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    func testTwoCamerasKeepTheirOwnFocusAfterReopening() throws {
        var scene = DocumentSnapshot.makeDefault()
        let target = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let near = CameraOptics(sensorWidthMM: 23.5, sensorHeightMM: 15.6, fit: .automatic, shiftX: 0.2, shiftY: -0.1, squeeze: 1.33,
                                focus: CameraFocus(distance: 1.25, localPoint: SIMD3(0.1, -2, 3.5), fStop: 1.4, blades: 6, bladeRotationDegrees: 15))
        let far = CameraOptics(focus: CameraFocus(isEnabled: false, distance: 40, objectID: target, fStop: 11))
        let a = camera("Near", near, in: &scene), b = camera("Far", far, in: &scene)
        let (manifest, reopened, _) = try write(scene)
        XCTAssertEqual(reopened.objects[a]?.kind.cameraData?.optics, near)
        XCTAssertEqual(reopened.objects[b]?.kind.cameraData?.optics, far)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(manifest.requiredFeatures.contains("camera-optics.v1"))
    }

    func testGuidesAndBackgroundsAreSavedAndKeepTheirPictures() throws {
        var scene = DocumentSnapshot.makeDefault()
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="))
        let image = ImageResource(name: "Plate", format: .png, width: 1, height: 1, encodedBytes: png)
        scene.images[image.id] = image
        let id = camera("Shot", .standard, in: &scene)
        let view = CameraViewfinder(guides: [.thirds, .titleSafe], surround: 0.8, backdrops: [
            CameraBackdrop(name: "Plate", source: .picture(image.id), opacity: 0.4, isInFront: true, fit: .fit),
            CameraBackdrop(name: "Take 3", source: .movie(path: "/Movies/Take 3.mov"), isVisible: false, startFrame: 12)])
        var data = CameraData()
        data.viewfinder = view
        scene.objects[id]?.kind = .camera(data)
        let (manifest, reopened, _) = try write(scene)
        XCTAssertEqual(reopened.objects[id]?.kind.cameraData?.viewfinder, view)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let cleaned = try DocumentReducer.apply(command: .removeUnusedResources, to: reopened, selection: SelectionState()).get()
        XCTAssertNotNil(cleaned.snapshot.images[image.id])
    }

    func testRealisticSettingsAreSavedWithTheProject() throws {
        var scene = DocumentSnapshot.makeDefault()
        let settings = PathTracerSettings(samplesPerPixel: 96, maxBounces: 9, enableDenoiser: false, apertureFStop: 4,
                                          focusDistance: 2.5, enableAOVExport: true, motionBlurShutter: 0.5)
        scene.renderSettings.realistic = settings
        let (manifest, reopened, _) = try write(scene)
        XCTAssertEqual(reopened.renderSettings.realistic, settings)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(manifest.requiredFeatures.contains("camera-optics.v1"))
    }

    func testDisabledSceneGlowSurvivesSaveAndImportPublication() throws {
        var scene = DocumentSnapshot.makeDefault()
        var settings = PathTracerSettings(apertureFStop: 4, focusDistance: 2.5, bounceLimit: 1.25)
        scene.renderSettings.realistic = settings
        let original = scene.semanticHash()
        settings.sceneGlow = false
        scene.renderSettings.realistic = settings
        XCTAssertNotEqual(scene.semanticHash(), original)

        let (_, saved, files) = try write(scene)
        let render = String(decoding: try XCTUnwrap(files["render.json"]), as: UTF8.self)
        XCTAssertTrue(render.contains("\"sceneGlow\":false"))
        XCTAssertEqual(saved.renderSettings.realistic, settings)
        XCTAssertEqual(saved.semanticHash(), scene.semanticHash())
        XCTAssertFalse(saved.renderSettings.pathTracing().sceneGlow)
        let override = saved.renderSettings.pathTracing(fStop: 8, focusDistance: 3, glow: true)
        XCTAssertTrue(override.sceneGlow && override.overridesCameraFStop && override.overridesCameraFocusDistance)
        XCTAssertEqual(saved.renderSettings.realistic, settings)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        try PackageWriter().publishImport(scene, to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let imported = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(imported.renderSettings.realistic, settings)
        XCTAssertEqual(imported.semanticHash(), scene.semanticHash())
    }

    func testLegacyRealisticSettingsDefaultToGlowAndRejectInvalidFlags() throws {
        var legacy: [String: CanonicalJSONValue] = [
            "samples": .int64(32), "bounces": .int64(6), "denoise": .bool(true),
            "fStop": .double(0), "focusDistance": .double(6), "passes": .bool(false), "shutter": .double(0)
        ]
        XCTAssertEqual(PackageCodec.encodeRealistic(PathTracerSettings()), .object(legacy))
        XCTAssertEqual(try PackageCodec.decodeRealistic(.object(legacy), member: "render.json"), PathTracerSettings())
        legacy["sceneGlow"] = .bool(true)
        XCTAssertEqual(try PackageCodec.decodeRealistic(.object(legacy), member: "render.json"), PathTracerSettings())
        for invalid in [CanonicalJSONValue.null, .int64(0), .double(1), .string("false"), .array([]), .object([:])] {
            legacy["sceneGlow"] = invalid
            XCTAssertThrowsError(try PackageCodec.decodeRealistic(.object(legacy), member: "render.json")) { error in
                guard case StorageError.schemaValidationFailed(let member, _) = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
                XCTAssertEqual(member, "render.json")
            }
        }
    }

    func testProjectsWithoutLensesAreWrittenAsBefore() throws {
        let (manifest, reopened, files) = try write(.makeDefault())
        XCTAssertFalse(manifest.requiredFeatures.contains { $0.hasPrefix("camera-optics") || $0.hasPrefix("realistic") })
        XCTAssertNotEqual(manifest.minimumReaderVersion, "1.17.0")
        let scene = String(decoding: try XCTUnwrap(files["scene.json"]), as: UTF8.self)
        XCTAssertFalse(scene.contains("\"optics\""))
        XCTAssertFalse(String(decoding: try XCTUnwrap(files["render.json"]), as: UTF8.self).contains("realistic"))
        XCTAssertNil(reopened.renderSettings.realistic)
        for object in reopened.objects.values { XCTAssertEqual(object.kind.cameraData?.optics ?? .standard, .standard) }
    }

    func testDamagedLensesAreRefused() throws {
        let good = PackageCodec.encodeOptics(CameraOptics(focus: CameraFocus()))
        func decode(_ change: (inout [String: CanonicalJSONValue]) -> Void) throws -> CameraOptics {
            var value = try XCTUnwrap(good.objectValue)
            change(&value)
            return try PackageCodec.decodeOptics(["sensorWidthMM": .double(36), "optics": .object(value)], member: "scene.json")
        }
        XCTAssertEqual(try decode { _ in }, CameraOptics(focus: CameraFocus()))
        XCTAssertThrowsError(try decode { $0["fit"] = .string("round") })
        XCTAssertThrowsError(try decode { $0["shiftX"] = .double(99) })
        XCTAssertThrowsError(try decode { $0["squeeze"] = .double(0) })
        XCTAssertThrowsError(try decode { $0["squeeze"] = .string("wide") })
        XCTAssertThrowsError(try decode { $0["sensorHeightMM"] = .double(0) })
        XCTAssertThrowsError(try decode { $0["focus"] = .object(["enabled": .bool(true)]) })
        // A sensor width without a lens record was never used by older versions.
        XCTAssertEqual(try PackageCodec.decodeOptics(["sensorWidthMM": .double(20)], member: "scene.json"), .standard)
    }
}
