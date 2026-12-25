import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange

/// What a character holds is part of its file, in every format, and a file without the character says what to do.
final class HeldExportTests: XCTestCase {
    private func stage(pickedUpAt frame: Int? = nil) throws -> (scene: DocumentSnapshot, hero: ObjectID, sword: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID(), rig = SkeletonID()
        let made = try empty.characterCommand(CharacterBody(), name: "Mira", objectID: hero, skeletonID: rig, moves: .init(moves: [.walk, .swordSlash]))
        var scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        scene.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let blade = MeshHandle.cube(size: [0.05, 0.9, 0.02])
        let sword = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: [2, 1, 0]), kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
        scene.meshes[blade.meshID] = blade
        scene.objects[sword.id] = sword
        scene.objectOrder.append(sword.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(sword.id)
        let clip = try XCTUnwrap(scene.clips.values.first { $0.name == "Mira Sword Slash" }).id
        scene.renderSettings.activeClipID = clip
        let hand = try BoneAttachmentMotion.link(rig, HumanBones(try XCTUnwrap(scene.skeletons[rig])).right.hand, in: scene)
        let change = try frame.map { try BoneAttachmentMotion.pickUp([sword.id], with: hand, place: .hand, in: scene, at: .init(clipID: clip, frame: $0)) }
            ?? BoneAttachmentMotion.attach([sword.id], to: hand, place: .hand, in: scene, at: .init(clipID: clip, frame: 0))
        scene = try DocumentReducer.apply(command: .changeAttachments(change), to: scene, selection: .init()).get().snapshot
        return (scene, hero, sword.id)
    }

    func testACharacterTakesItsSwordAlongAndSaysSo() throws {
        let (scene, hero, sword) = try stage(), only = SelectionState(selectedObjectIDs: [hero])
        XCTAssertEqual(scene.exportScope([hero]), Set([hero, sword] + scene.descendantObjectIDs(of: hero)))
        XCTAssertEqual(scene.exportScope([hero], expands: false), [hero])
        // USD writes no moving skin, so it gets a single pose.
        for (format, frame) in [(ExchangeFormat.glb, nil), (.fbx, nil), (.obj, nil), (.usdz, 5)] as [(ExchangeFormat, Int?)] {
            let report = ExchangeRegistry.preflight(format, snapshot: scene, selection: only, frame: frame)
            XCTAssertEqual(report.errors.map(\.message), [], "\(format)")
            XCTAssertTrue(report.informationalNotes.contains { $0.hasPrefix("“Sword” comes along") }, "\(format): \(report.informationalNotes)")
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("held-\(UUID().uuidString).glb")
        defer { try? FileManager.default.removeItem(at: file) }
        try ExchangeRegistry.write(.glb, snapshot: scene, to: file, selection: only, approved: Set(ExchangeLossCode.allCases))
        let back = try ExchangeRegistry.read(.glb, from: file).snapshot
        XCTAssertTrue(back.objects.values.contains { $0.name == "Sword" }, "\(back.objects.values.map(\.name))")
        // Without expanding, the note names the step.
        let bare = ExchangeRegistry.preflight(.glb, snapshot: scene, selection: only, expandObjectSelection: false)
        XCTAssertTrue(bare.informationalNotes.contains { $0.contains("Select it as well") }, "\(bare.informationalNotes)")
        // A hidden sword stays out, without a word.
        var hidden = scene
        hidden.objects[sword]?.renderVisible = false
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: hidden, selection: only).informationalNotes.contains { $0.contains("along") })
    }

    func testASwordAloneNamesTheStepThatWorks() throws {
        let (scene, hero, sword) = try stage(), alone = SelectionState(selectedObjectIDs: [sword])
        let report = ExchangeRegistry.preflight(.glb, snapshot: scene, selection: alone)
        for error in report.errors { XCTAssertTrue(error.message.contains("Export “Mira”, and what it holds comes along"), error.message) }
        XCTAssertFalse(report.errors.contains { $0.message.contains("Shorten") })
        // The steps that it names do work.
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: scene, selection: .init(selectedObjectIDs: [hero])).isBlocked)
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: scene, selection: alone, frame: 0).isBlocked)
        let prop = scene.asProp(sword)
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: prop, selection: alone).isBlocked)
        XCTAssertTrue(simd_almost_equal_elements(prop.worldMatrix(objectID: sword), matrix_identity_double4x4, 1e-12))
        XCTAssertEqual(scene.holderName(of: sword), "Mira")
        XCTAssertNil(prop.holderName(of: sword))
    }

    func testASwordPickedUpInTheMiddleOfAMoveComesAlongToo() throws {
        let (scene, hero, _) = try stage(pickedUpAt: 8), report = ExchangeRegistry.preflight(.glb, snapshot: scene, selection: .init(selectedObjectIDs: [hero]))
        XCTAssertEqual(report.errors.map(\.message), [])
    }
}
