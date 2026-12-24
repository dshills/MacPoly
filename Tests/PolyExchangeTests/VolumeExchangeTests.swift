import PolyCore
@testable import PolyExchange
import XCTest

final class VolumeExchangeTests: XCTestCase {
    private func scene() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        let pot = ObjectID(), plume = ObjectID(), mesh = MeshHandle.cube()
        var smoke = SceneVolume(kind: .smoke)
        smoke.simulation?.emitters = [GasEmitter(objectID: pot)]
        for command in [
            DocumentCommand.addObject(object: SceneObject(id: pot, name: "Pot", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh),
            .addObject(object: SceneObject(id: plume, name: "Plume", collectionID: doc.rootCollectionID, kind: .empty, volume: smoke)),
            .addObject(object: SceneObject(name: "Mist", collectionID: doc.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .fog))),
            .setVolumeBake(objectID: plume, try .synthetic(dimensions: [8, 8, 8]) { _, _ in (1, 0, 0) })
        ] {
            doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        }
        return doc
    }

    func testEveryFormatNamesTheVolumesItLeavesBehind() throws {
        let doc = try scene()
        for format in ExchangeFormat.allCases {
            let report = ExchangeRegistry.preflight(format, snapshot: doc)
            // One of these cannot be written, and the other takes only density objects.
            if format == .spz || format == .vdb { XCTAssertTrue(report.isBlocked); continue }
            XCTAssertFalse(report.isBlocked, "\(format)")
            let named = report.losses.flatMap { $0.affectedEntities + [$0.message] }.joined(separator: "\n")
            XCTAssertTrue(named.contains("Smoke, fire and fog, with their baked frames (Plume, Mist)"), "\(format): \(named)")
        }
        XCTAssertTrue(BlendSave.preflight(snapshot: doc).losses.contains("Smoke, fire and fog, with their baked frames (Plume, Mist) stay in MacPoly."))
    }

    func testAnExportWithoutTheVolumesStillWorks() throws {
        let doc = try scene(), folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Scene.fbx")
        XCTAssertThrowsError(try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: []), "The loss needs a yes.")
        try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: ExchangeRegistry.preflight(.fbx, snapshot: doc).requiredLossCodes)
        XCTAssertTrue(try FBXImporter.importFBX(data: Data(contentsOf: url), name: "Back").snapshot.objects.values.contains { $0.name == "Pot" })
    }

    func testScenesWithoutVolumesAreNotTold() {
        let plain = DocumentSnapshot.makeEmpty()
        XCTAssertFalse(BlendSave.preflight(snapshot: plain).losses.contains { $0.contains("fog") })
        XCTAssertFalse(ExchangeRegistry.authoringResources(plain).contains { $0.contains("fog") })
    }
}
