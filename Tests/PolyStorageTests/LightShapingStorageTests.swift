@testable import PolyCore
@testable import PolyStorage
import XCTest

final class LightShapingStorageTests: XCTestCase {
    func testLightsSurviveASaveAndPlainOnesNeedNoNewReader() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Lights-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func save(_ shaping: LightShaping, _ name: String) throws -> (PackageManifest, DocumentSnapshot, DocumentSnapshot) {
            var doc = DocumentSnapshot.makeEmpty()
            doc = try DocumentReducer.apply(command: .addObject(object: SceneObject(name: "Lamp", collectionID: doc.rootCollectionID,
                kind: .light(LightData(kind: .area(width: 1, height: 2), shaping: shaping)))), to: doc, selection: SelectionState()).get().snapshot
            let url = root.appendingPathComponent(name + ".macpoly")
            let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
            return (manifest, doc, try PackageReader().read(at: url).snapshot)
        }
        let plain = try save(.standard, "Plain")
        XCTAssertEqual(plain.0.requiredFeatures, [])
        XCTAssertNotEqual(plain.0.minimumReaderVersion, "1.17.0")
        XCTAssertEqual(plain.1.semanticHash(), plain.2.semanticHash())

        for (index, reach) in [LightReach.everything, .only([]), .only([ObjectID()]), .except([ObjectID()])].enumerated() {
            let shaped = try save(LightShaping(sourceRadius: 0.1, sunAngleDegrees: 1.0 / 3, outline: .ellipse, temperatureKelvin: 2700,
                                               exposureStops: -1.5, reach: reach, group: "Window"), "Shaped\(index)")
            XCTAssertEqual(shaped.0.requiredFeatures, ["light-shaping.v1"])
            XCTAssertEqual(shaped.0.minimumReaderVersion, "1.17.0")
            XCTAssertEqual(shaped.1.objects, shaped.2.objects)
            XCTAssertEqual(shaped.1.semanticHash(), shaped.2.semanticHash())
        }
    }

    func testDamagedSettingsAreRefused() throws {
        guard case .object(let good) = PackageCodec.encodeLightShaping(LightShaping(sourceRadius: 1)) else { return XCTFail() }
        for (key, value) in [("sourceRadius", .double(-1)), ("outline", .string("star")), ("reach", .string("some")),
                             ("temperatureKelvin", .double(5)), ("reachObjectIDs", .array([.string("x")])),
                             ("group", .double(1))] as [(String, CanonicalJSONValue)] {
            var bad = good
            bad[key] = value
            XCTAssertThrowsError(try PackageCodec.decodeLightShaping(.object(bad), member: "scene.json"), key)
        }
    }
}
