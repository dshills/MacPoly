@testable import PolyCore
import simd
import XCTest

final class LightShapingTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func light(_ doc: DocumentSnapshot, _ id: ObjectID) throws -> LightData {
        guard case .light(let light) = try XCTUnwrap(doc.objects[id]).kind else { throw CocoaError(.coderInvalidValue) }
        return light
    }

    private func scene() throws -> (doc: DocumentSnapshot, lamp: ObjectID, ball: ObjectID, box: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for name in ["Ball", "Box"] {
            let mesh = MeshHandle.cube()
            doc = try run(doc, .addObject(object: SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
            ids.append(doc.objectOrder.last!)
        }
        doc = try run(doc, .addObject(object: SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, kind: .light(LightData(kind: .point)))))
        return (doc, doc.objectOrder.last!, ids[0], ids[1])
    }

    func testDaylightIsNeutralAndWarmthKeepsBrightness() {
        XCTAssertEqual(LightShaping.tint(kelvin: 6500), [1, 1, 1])
        for kelvin in stride(from: 1700.0, through: 20_000, by: 100) {
            let tint = LightShaping.tint(kelvin: kelvin)
            XCTAssertEqual(simd_dot(tint, [0.2126, 0.7152, 0.0722]), 1, accuracy: 1e-9)
            XCTAssertGreaterThanOrEqual(tint.min(), 0)
            if kelvin < 6500 { XCTAssertGreaterThan(tint.x, tint.z) }
            if kelvin > 6500 { XCTAssertGreaterThan(tint.z, tint.x) }
        }
        // No visible step where the fits meet.
        for seam in [2222.0, 4000, 6500] {
            XCTAssertLessThan(simd_distance(LightShaping.tint(kelvin: seam - 1), LightShaping.tint(kelvin: seam + 1)), 0.01)
        }
    }

    func testStandardLightsKeepTheirHashAndEncoding() throws {
        let plain = LightData(kind: .point, intensity: 3)
        let text = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(text.contains("shaping"))
        XCTAssertEqual(try JSONDecoder().decode(LightData.self, from: Data(text.utf8)), plain)
        XCTAssertEqual(plain.effectiveColor, plain.color)
        XCTAssertEqual(plain.effectiveIntensity, 3)

        let (doc, lamp, _, _) = try scene()
        var seen: Set<String> = [doc.semanticHash()]
        let changes: [(inout LightShaping) -> Void] = [
            { $0.sourceRadius = 0.1 }, { $0.sunAngleDegrees = 0.1 }, { $0.outline = .ellipse }, { $0.temperatureKelvin = 6500 },
            { $0.exposureStops = 1 }, { $0.reach = .only([]) }, { $0.reach = .only([lamp]) }, { $0.reach = .except([lamp]) }, { $0.group = "Window" }]
        for change in changes {
            var next = try light(doc, lamp)
            change(&next.shaping)
            XCTAssertTrue(seen.insert(try run(doc, .updateLight(objectID: lamp, light: next)).semanticHash()).inserted)
            XCTAssertEqual(try JSONDecoder().decode(LightData.self, from: JSONEncoder().encode(next)), next)
        }
    }

    func testReachFollowsDeletingAndDuplicating() throws {
        var (doc, lamp, ball, box) = try scene()
        var data = try light(doc, lamp)
        data.shaping.reach = .only([ball, box].sorted())
        doc = try run(doc, .updateLight(objectID: lamp, light: data))

        let copied = try run(doc, .duplicateObjects(objectIDs: [ball], linked: true))
        XCTAssertEqual(Set(try light(copied, lamp).shaping.reach.objects), Set([ball, box, copied.objectOrder.last!]))

        let both = try run(doc, .duplicateObjects(objectIDs: [ball, lamp], linked: true))
        let new = Set(both.objects.keys).subtracting(doc.objects.keys)
        let newLamp = try XCTUnwrap(new.first { both.objects[$0]?.kind.lightData != nil }), newBall = try XCTUnwrap(new.first { $0 != newLamp })
        XCTAssertEqual(Set(try light(both, newLamp).shaping.reach.objects), Set([newBall, box]))

        // A light with a list never turns into a light for everything because its objects are gone.
        let fewer = try run(doc, .deleteObjects(objectIDs: [ball, box], keepChildren: false))
        XCTAssertEqual(try light(fewer, lamp).shaping.reach, .only([]))
        data.shaping.reach = .except([ball])
        doc = try run(doc, .updateLight(objectID: lamp, light: data))
        XCTAssertEqual(try light(try run(doc, .deleteObjects(objectIDs: [ball], keepChildren: false)), lamp).shaping.reach, .everything)
    }

    func testWrongSettingsAreRefused() throws {
        let (doc, lamp, _, _) = try scene()
        let wrong: [(inout LightShaping) -> Void] = [
            { $0.sourceRadius = -1 }, { $0.sourceRadius = .nan }, { $0.sunAngleDegrees = 91 }, { $0.temperatureKelvin = 100 },
            { $0.exposureStops = .infinity }, { $0.reach = .only([ObjectID()]) }, { $0.group = "" }, { $0.group = " Window" }]
        for change in wrong {
            var data = try light(doc, lamp)
            change(&data.shaping)
            XCTAssertThrowsError(try run(doc, .updateLight(objectID: lamp, light: data)))
        }
    }
}
