import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import XCTest

final class StudioCharacterTests: XCTestCase {
    func testGroomingFollowsTheFittedHeadAndIsScopedToItsCut() throws {
        var draft = StudioCharacter()
        let shift = SIMD3(0.045, -0.04, 0.07)
        draft[groom: "Fringe"][tip: 1] = shift
        draft[groom: "Fringe"].numbers["taper"] = 0.65
        draft.layers = .flowing
        XCTAssertEqual(draft[groom: "Fringe"], StudioCharacter.Groom())
        draft.layers = .layered
        XCTAssertEqual(draft[groom: "Fringe"][tip: 1], shift)
        draft.face[.faceWidth] = 0.55
        draft.head = 0.165
        let read = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(draft, read)
        func fringe(_ character: StudioCharacter) throws -> HairLayer {
            let result = try character.make(animated: false)
            let hair = try XCTUnwrap(result.scene.objects.values.compactMap(\.hair).first)
            return try XCTUnwrap(hair.layers?.first { $0.name == "Fringe" })
        }
        let styled = try fringe(read)
        draft[groom: "Fringe"] = .init()
        let plain = try fringe(draft)
        XCTAssertEqual(styled.taper, 0.65)
        XCTAssertEqual(plain.guides[1].first, styled.guides[1].first)
        XCTAssertEqual(try XCTUnwrap(plain.guides[1].last) + shift, styled.guides[1].last)
        XCTAssertEqual(plain.guides[0], styled.guides[0])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: draft.encoded()) as? [String: Any])
        XCTAssertNil(json["grooming"])
        XCTAssertNil(json["tiers"])
        draft[groom: "Fringe"][tip: 1] = [0, 0.51, 0]
        XCTAssertThrowsError(try draft.encoded())
        draft[groom: "Fringe"][tip: 1] = .zero
        draft[groom: "Fringe"].numbers["locks"] = 2.5
        XCTAssertThrowsError(try draft.encoded())
    }

    func testEditedSkirtAndPonytailKeepTheirOwnSettingsAndRig() throws {
        var draft = StudioCharacter(.aya)
        draft.skirt.count = 3
        draft.skirt.length = 0.87
        draft.skirt.flare = 0.19
        draft.skirt.swing = 0.64
        draft.skirt.stiffness = 0.47
        draft.skirt.edge = .folded
        draft[groom: "Tail"][tip: 0] = [0.08, 0.03, -0.08]
        draft[groom: "Tail"].numbers["length"] = 1.08
        draft.swing = 0.5
        draft.motion = .dance
        let read = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(read, draft)
        let made = try read.make()
        let skirt = try XCTUnwrap(made.scene.objects.values.first { $0.ruffle != nil })
        let hair = try XCTUnwrap(made.scene.objects.values.first { $0.hair != nil })
        XCTAssertEqual(skirt.ruffle?.layers, 3)
        XCTAssertEqual(skirt.ruffle?.swing, 0.64)
        XCTAssertEqual(skirt.ruffle?.edge, .folded)
        XCTAssertEqual(skirt.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        XCTAssertEqual(hair.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        XCTAssertEqual(hair.hair?.layers?.first { $0.name == "Tail" }?.length, 1.08)
        let delivery = try StudioDelivery.export(made.scene, bodyID: made.bodyID)
        XCTAssertTrue(delivery.report.contains("2 clips"))
        draft.skirt.count = 0
        XCTAssertThrowsError(try draft.validate())
    }

    func testTailoringChangesOnlyTheTrunkAndPreservesBinding() throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        let original = try draft.make(animated: false)
        draft.fittings.waist = 0.9
        let changed = try draft.make(animated: false)
        func points(_ result: StudioCharacter.Result) throws -> [SIMD3<Double>] {
            let data = try XCTUnwrap(result.scene.objects[result.bodyID]?.kind.meshData)
            let mesh = try XCTUnwrap(result.scene.meshes[data.meshID])
            XCTAssertEqual(data.skinBinding?.skeletonID, result.skeletonID)
            return mesh.vertices.map { SIMD3(pgVec3d: $0.position) }
        }
        let a = try points(original), b = try points(changed)
        XCTAssertEqual(a.count, b.count)
        let moved = zip(a, b).filter { $0 != $1 }
        XCTAssertGreaterThan(moved.count, 50)
        for (old, new) in moved {
            XCTAssertEqual(old.y, new.y)
            XCTAssertGreaterThan(old.y, draft.height * draft.legs)
            XCTAssertLessThan(old.y, draft.height * 0.8)
            XCTAssertGreaterThanOrEqual(abs(new.x), abs(old.x))
        }
        draft.fittings.waist = 1.01
        XCTAssertThrowsError(try draft.encoded())
    }

    func testFittedClothesAndPosedGlovesSurviveDelivery() throws {
        var draft = StudioCharacter(.theo)
        draft.wearsHair = false
        draft.fittings.shoulders = 0.3
        draft.fittings.chest = 0.45
        draft.fittings.hips = -0.35
        draft.fittings.outerwear = .jacket
        draft.fittings.gloves = true
        draft.fittings.boots = true
        draft.fittings.wink = -0.5
        draft.fittings.leftHand = .fist
        draft.fittings.rightHand = .point
        draft.motion = .wave
        let read = try StudioCharacter.read(draft.encoded())
        XCTAssertEqual(read, draft)
        let result = try read.make()
        let layers = result.scene.garments(on: result.bodyID)
        XCTAssertEqual(layers.count, 3)
        for id in layers {
            XCTAssertEqual(result.scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID, result.skeletonID)
        }
        let controls = try XCTUnwrap(result.scene.objects[result.bodyID]?.kind.meshData?.faceControls)
        XCTAssertEqual(controls.first { $0.name == "Blink" }?.value.x, -0.5)
        let output = try StudioDelivery.export(result.scene, bodyID: result.bodyID)
        let roundTrip = try GLBImporter.importGLB(data: output.data).snapshot
        XCTAssertEqual(roundTrip.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.count, 4)
        XCTAssertEqual(roundTrip.clips.count, 2)
        print(output.report)
    }

    func testHandPoseCanBeClearedWithoutChangingTheCachedRig() throws {
        var draft = StudioCharacter(.kai)
        var preview = StudioCharacter.Preview()
        let initial = try preview.prepare(draft, animated: true)
        draft.fittings.leftHand = .fist
        let fist = try preview.prepare(draft, animated: true)
        XCTAssertEqual(initial.skeletonID, fist.skeletonID)
        let rigID = initial.skeletonID
        XCTAssertNotEqual(initial.scene.skeletons[rigID]?.poseOverrides, fist.scene.skeletons[rigID]?.poseOverrides)
        draft.fittings.leftHand = nil
        let restored = try preview.prepare(draft, animated: true)
        XCTAssertEqual(initial.scene.skeletons[rigID], restored.scene.skeletons[rigID])
        XCTAssertEqual(initial.scene.clips, restored.scene.clips)
    }

    func testPreviewReusesOnlyCompatibleGeometry() throws {
        var draft = StudioCharacter()
        var cache = StudioCharacter.Preview()
        let start = try cache.prepare(draft, animated: false)
        draft.smile = 0.78
        draft.skin = [0.35, 0.2, 0.11]
        draft.roughness = 0.42
        draft.motion = .wave
        let clip = try cache.prepare(draft, animated: true)
        XCTAssertEqual(clip.bodyID, start.bodyID)
        XCTAssertEqual(clip.scene.clips.count, 1)
        XCTAssertNotNil(clip.clipID)
        XCTAssertTrue(clip.scene.materials.values.contains { $0.baseColorFactor == SIMD4(draft.skin, 1) && $0.roughnessFactor == 0.42 })
        let still = try cache.prepare(draft, animated: false)
        XCTAssertEqual(still.bodyID, start.bodyID)
        XCTAssertTrue(still.scene.clips.isEmpty)
        XCTAssertEqual(still.scene.objects[still.bodyID]?.kind.meshData?.faceControls.first { $0.name == "Smile" }?.value.y, 0.78)
        draft.face[.noseSize] = -0.8
        let changed = try cache.prepare(draft, animated: false)
        XCTAssertNotEqual(changed.bodyID, still.bodyID)
        XCTAssertEqual(changed.scene.objects[changed.bodyID]?.figure?.face, draft.face)
    }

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
