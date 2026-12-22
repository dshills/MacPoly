import Foundation
import PolyCore
import XCTest
import simd
@testable import PolyExchange

final class PunctualLightTests: XCTestCase {
    private func scene(_ lights: [(String, Transform, LightData)], parent: SceneObject? = nil) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Lights")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        if let parent {
            doc.objects[parent.id] = parent
            doc.objectOrder.append(parent.id)
        }
        for (name, transform, light) in lights {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent?.id,
                                     transform: transform, kind: .light(light))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        return doc
    }

    private func json(_ data: Data) throws -> [String: Any] {
        let length = data.subdata(in: 12..<16).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data.subdata(in: 20..<(20 + length))) as? [String: Any])
    }

    private func rows(_ root: [String: Any]) throws -> [[String: Any]] {
        let all = try XCTUnwrap(root["extensions"] as? [String: Any])
        return try XCTUnwrap((all["KHR_lights_punctual"] as? [String: Any])?["lights"] as? [[String: Any]])
    }

    func testExportsEachPunctualKindOnItsNode() throws {
        let turned = Quatd(axis: [0, 1, 0], angleRadians: .pi / 2)
        let doc = scene([
            ("Sun", Transform(translation: [0, 5, 0], rotation: turned), LightData(kind: .directional, color: [1, 0.5, 0.25], intensity: 3, range: 9)),
            ("Bulb", Transform(translation: [1, 2, 3]), LightData(kind: .point, color: [4, 2, 0], intensity: 10, range: 12)),
            ("Lamp", .identity, LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 45), intensity: 7, castsShadows: false))
        ])
        let (data, report) = try GLBExporter.exportGLB(snapshot: doc)
        XCTAssertTrue(report.losses.isEmpty)
        XCTAssertTrue(report.informationalNotes.contains { $0.contains("shadow") && $0.contains("Lamp") })
        let root = try json(data)
        XCTAssertEqual(root["extensionsUsed"] as? [String], ["KHR_lights_punctual"])
        XCTAssertNil(root["extensionsRequired"])
        let lights = try rows(root), nodes = try XCTUnwrap(root["nodes"] as? [[String: Any]])
        func light(_ name: String) throws -> [String: Any] {
            let node = try XCTUnwrap(nodes.first { $0["name"] as? String == name })
            let ext = try XCTUnwrap((node["extensions"] as? [String: Any])?["KHR_lights_punctual"] as? [String: Int])
            return lights[try XCTUnwrap(ext["light"])]
        }
        let sun = try light("Sun"), bulb = try light("Bulb"), lamp = try light("Lamp")
        XCTAssertEqual(sun["type"] as? String, "directional")
        XCTAssertEqual(sun["intensity"] as? Double, 3)
        XCTAssertNil(sun["range"], "Range is not defined for directional lights.")
        XCTAssertEqual(bulb["color"] as? [Double], [1, 0.5, 0])
        XCTAssertEqual(bulb["intensity"] as? Double, 40)
        XCTAssertEqual(bulb["range"] as? Double, 12)
        let cone = try XCTUnwrap(lamp["spot"] as? [String: Double])
        XCTAssertEqual(try XCTUnwrap(cone["innerConeAngle"]), 20 * .pi / 180, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(cone["outerConeAngle"]), .pi / 4, accuracy: 1e-12)
        let bulbNode = try XCTUnwrap(nodes.first { $0["name"] as? String == "Bulb" })
        XCTAssertEqual(bulbNode["translation"] as? [Double], [1, 2, 3])
    }

    func testCalibratedPowerBecomesPhotometric() throws {
        let sun = try XCTUnwrap(PunctualLight(.init(kind: .directional), intensity: 2, calibrated: true))
        XCTAssertEqual(sun.intensity, 1366, accuracy: 1e-9)
        // 100 W uniformly over the full sphere.
        let bulb = try XCTUnwrap(PunctualLight(.init(kind: .point), intensity: 100, calibrated: true))
        XCTAssertEqual(bulb.intensity, 5435.14, accuracy: 0.01)
        // 100 W into a hemisphere-wide hard cone has twice the point's intensity.
        let spot = try XCTUnwrap(PunctualLight(.init(kind: .spot(innerConeDegrees: 90, outerConeDegrees: 90)),
                                               intensity: 100, calibrated: true))
        XCTAssertEqual(spot.intensity, bulb.intensity * 2, accuracy: 0.01)
        guard case .spot(let inner, let outer) = spot.shape else { return XCTFail("Missing cone") }
        XCTAssertLessThan(inner, outer)
        XCTAssertLessThanOrEqual(outer, .pi / 2)
    }

    func testAreaLightIsAReportedLossByName() throws {
        let doc = scene([("Softbox", .identity, LightData(kind: .area(width: 1, height: 2))),
                         ("Bulb", .identity, LightData(kind: .point))])
        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertEqual(report.requiredLossCodes, [.lighting])
        XCTAssertEqual(report.losses.first?.affectedEntities, ["Softbox"])
        XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: doc))
        let (data, _) = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: [.lighting]))
        XCTAssertEqual(try rows(json(data)).count, 1)
    }

    func testRoundTripKeepsTransformKindAndUnits() throws {
        let holder = SceneObject(name: "Pole", collectionID: CollectionID(), transform: Transform(translation: [0, 3, 0]), kind: .empty)
        var doc = scene([("Lamp", Transform(translation: [0.5, 0, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)),
                          LightData(kind: .spot(innerConeDegrees: 15, outerConeDegrees: 30), color: [1, 0.8, 0.6], intensity: 250, range: 8))],
                        parent: holder)
        doc.objects[holder.id]?.collectionID = doc.rootCollectionID
        let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc).data, name: "Back")
        XCTAssertTrue(back.report.warnings.isEmpty)
        let lamp = try XCTUnwrap(back.snapshot.objects.values.first { $0.name == "Lamp" })
        guard case .light(let light) = lamp.kind, case .spot(let inner, let outer) = light.kind else { return XCTFail("Not a spot") }
        XCTAssertEqual(inner, 15, accuracy: 1e-9)
        XCTAssertEqual(outer, 30, accuracy: 1e-9)
        XCTAssertEqual(light.intensity, 250)
        XCTAssertEqual(light.range, 8)
        let world = back.snapshot.worldMatrix(objectID: lamp.id)
        XCTAssertLessThan(simd_distance(world.columns.3, [0.5, 3, 0, 1]), 1e-6)
        // Local -Z points straight down after the turn.
        XCTAssertLessThan(simd_distance(-world.columns.2, [0, -1, 0, 0]), 1e-6)
    }

    func testRejectsMalformedLights() {
        func parse(_ light: [String: Any]) throws -> [LightData] {
            try PunctualLight.parse(root: ["extensions": ["KHR_lights_punctual": ["lights": [light]]]])
        }
        XCTAssertThrowsError(try parse(["type": "tube"]))
        XCTAssertThrowsError(try parse(["type": "point", "range": 0]))
        XCTAssertThrowsError(try parse(["type": "point", "intensity": -1]))
        XCTAssertThrowsError(try parse(["type": "spot", "spot": ["innerConeAngle": 1.0, "outerConeAngle": 0.5]]))
        XCTAssertEqual(try parse(["type": "spot"]).first?.kind, .spot(innerConeDegrees: 0, outerConeDegrees: 45))
        XCTAssertThrowsError(try PunctualLight.index(node: ["extensions": ["KHR_lights_punctual": ["light": 2]]], name: "N", count: 1))
        XCTAssertThrowsError(try PunctualLight.index(node: ["extensions": ["KHR_lights_punctual": ["light": 0.9]]], name: "N", count: 1))
    }

    /// Set MACPOLY_ASSET_DIR to keep the files for Scripts/Parity/game_assets_blender.py.
    func testWritesIndependentReaderFixture() throws {
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_ASSET_DIR"] else {
            throw XCTSkip("Only needed for the Blender check.")
        }
        var doc = scene([
            ("Sun", Transform(translation: [0, 5, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)), LightData(kind: .directional, intensity: 1366)),
            ("Bulb", Transform(translation: [1, 2, 3]), LightData(kind: .point, color: [1, 0.5, 0.25], intensity: 100)),
            ("Lamp", Transform(translation: [-2, 1, 0]), LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 45), intensity: 50))
        ])
        let folder = URL(fileURLWithPath: path)
        try GLBExporter.exportGLB(snapshot: doc).data.write(to: folder.appendingPathComponent("lights.glb"))
        for id in doc.objects.keys {
            guard case .light(var light) = doc.objects[id]?.kind else { continue }
            light.intensity = 100
            doc.objects[id]?.kind = .light(light)
        }
        doc.calibratedLighting = true
        try GLBExporter.exportGLB(snapshot: doc).data.write(to: folder.appendingPathComponent("lights_calibrated.glb"))
    }
}
