import PolyCore
import PolyExchange
import XCTest

final class LightUSDTests: XCTestCase {
    private func scene(_ lights: [(String, LightData)]) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        for (name, light) in lights {
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .light(light))
            scene = try DocumentReducer.apply(command: .addObject(object: object, mesh: nil), to: scene, selection: SelectionState()).get().snapshot
        }
        return scene
    }

    func testRoundAreaLightsBecomeDisks() throws {
        let area = LightKind.area(width: 2, height: 1)
        let text = try USDExporter.exportUSDA(snapshot: scene([("Round", .init(kind: .area(width: 3, height: 3), shaping: .init(outline: .ellipse)))]), options: .init()).0
        XCTAssertTrue(text.contains("def DiskLight") && text.contains("inputs:radius = 1.5"))
        XCTAssertFalse(text.contains("def RectLight") || text.contains("inputs:width"))
        let oval = try USDExporter.exportUSDA(snapshot: scene([("Oval", .init(kind: area, shaping: .init(outline: .ellipse)))]), options: .init()).0
        XCTAssertTrue(oval.contains("inputs:radius = 1\n") && oval.contains("double3 xformOp:scale = (1, 0.5, 1)"), oval)
        let plain = try USDExporter.exportUSDA(snapshot: scene([("Panel", .init(kind: area))]), options: .init()).0
        XCTAssertTrue(plain.contains("def RectLight") && plain.contains("inputs:width = 2") && !plain.contains("DiskLight"))
    }

    func testNamesTheLightSettingsThatAreLeftOut() throws {
        let start = DocumentSnapshot.makeDefault(), profile = LightProfile.builtIn[0]
        let scene = try scene([
            ("Reach", .init(kind: .point, shaping: .init(reach: .except([try XCTUnwrap(start.objectOrder.first)])))),
            ("Pattern", .init(kind: .point, shaping: .init(pattern: .profile(profile)))),
            ("Group", .init(kind: .point, shaping: .init(group: "Window"))),
            ("Soft", .init(kind: .point, shaping: .init(sourceRadius: 0.2, temperatureKelvin: 2700, exposureStops: 1)))])
        let losses = USDExporter.preflightUSDExport(snapshot: scene, options: .init()).losses.filter { $0.code == .lighting }
        XCTAssertEqual(losses.map(\.affectedEntities), [["Reach"], ["Pattern"], ["Group"]])
        XCTAssertThrowsError(try USDExporter.exportUSDA(snapshot: scene, options: .init()), "a loss has to be accepted first")
        XCTAssertNoThrow(try USDExporter.exportUSDA(snapshot: scene, options: .init(approvedLosses: [.lighting])))
        XCTAssertFalse(USDExporter.preflightUSDExport(snapshot: start, options: .init()).losses.contains { $0.code == .lighting })
    }
}
