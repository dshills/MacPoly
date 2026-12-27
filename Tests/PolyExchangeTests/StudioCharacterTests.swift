import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import XCTest

final class StudioCharacterTests: XCTestCase {
    func testRecipeIsStableAndRejectsUnsupportedInput() throws {
        for preset in StudioCharacter.Preset.allCases {
            let draft = StudioCharacter(preset)
            let data = try draft.encoded()
            XCTAssertEqual(try StudioCharacter.read(data), draft)
            XCTAssertEqual(try StudioCharacter.read(data).encoded(), data)
            var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            fields["version"] = 9
            XCTAssertThrowsError(try StudioCharacter.read(JSONSerialization.data(withJSONObject: fields)))
        }
        var value = StudioCharacter()
        value.head = 0.26; value.legs = 0.56
        XCTAssertThrowsError(try value.encoded())
        value = StudioCharacter()
        value.eyes.x = .infinity
        XCTAssertThrowsError(try value.encoded())
        XCTAssertThrowsError(try StudioCharacter.read(Data(repeating: 0, count: 262145)))
    }

    func testEditableFaceAndInsertionAreOneCheckedStep() throws {
        let base = DocumentSnapshot.makeDefault()
        var draft = StudioCharacter(.theo)
        draft.face = .init()
        draft.wearsHair = false
        let made = try draft.make(in: base, at: [2, 0, 0], animated: false)
        let history = TransactionHistory(initialSnapshot: base)
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        let scene = history.committedSnapshot
        XCTAssertEqual(scene.objects.count, base.objects.count + 1)
        XCTAssertEqual(scene.objects[made.bodyID]?.figure?.face, draft.face)
        XCTAssertFalse(history.commit(command: made.command).isCommitted)
        let command = try scene.faceCommand(FaceShape(.natural, [.jaw: 0.6]), on: made.bodyID)
        let edited = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        let mesh = try XCTUnwrap(scene.objects[made.bodyID]?.kind.meshData?.meshID)
        XCTAssertNotEqual(edited.meshes[mesh], scene.meshes[mesh])
        XCTAssertEqual(history.undoCount, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), base.semanticHash())
    }

    func testSaveReopenAndDeliverEditedCharacter() throws {
        var draft = StudioCharacter()
        draft.height = 1.79
        draft.face[.jaw] = -0.15
        draft.face[.eyeSpacing] = 0.12
        draft.outfit = .pleated
        draft.jaw = 0.35
        draft.teeth = true
        draft.motion = .wave
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let recipe = folder.appendingPathComponent("Mira.mpcharacter")
        try draft.encoded().write(to: recipe, options: .atomic)
        let reopened = try StudioCharacter.read(Data(contentsOf: recipe))
        XCTAssertEqual(draft, reopened)
        let graph = try reopened.make()
        let url = folder.appendingPathComponent("Mira.macpoly")
        _ = try PackageWriter().write(snapshot: graph.scene, to: url)
        let loaded = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(loaded.semanticHash(), graph.scene.semanticHash())
        XCTAssertEqual(loaded.clips.count, 2)
        let body = try XCTUnwrap(loaded.objects[graph.bodyID])
        XCTAssertEqual(body.figure?.height, draft.height)
        XCTAssertEqual(body.figure?.face, draft.face)
        XCTAssertEqual(body.kind.meshData?.faceControls.first { $0.name == "Open Mouth" }?.value.y, -draft.jaw)
        let delivery = try StudioDelivery.export(loaded, bodyID: graph.bodyID)
        print(delivery.report)
        let imported = try GLBImporter.importGLB(data: delivery.data).snapshot
        XCTAssertEqual(imported.clips.count, 2)
        XCTAssertEqual(imported.skeletons.count, 1)
        XCTAssertTrue(imported.materials.values.contains { $0.name.contains("Enamel") })
        XCTAssertEqual(imported.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.count, 3)
        if let output = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_EVIDENCE"] {
            let root = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.copyItem(at: url, to: root.appendingPathComponent("Mira.macpoly"))
            try draft.encoded().write(to: root.appendingPathComponent("Mira.mpcharacter"), options: .atomic)
            try delivery.data.write(to: root.appendingPathComponent("Mira.glb"), options: .atomic)
        }
    }
}
