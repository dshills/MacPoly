import XCTest
import PolyCore
import PolyEvaluation

final class NewFigureTests: XCTestCase {
    private func add(_ body: CharacterBody, hair: LayeredCut? = NewFigure.usualHair) throws -> (scene: DocumentSnapshot, made: NewFigure.Made, id: ObjectID, start: DocumentSnapshot) {
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID(), made = try NewFigure.add(body, name: "Mia", objectID: id, moves: .init(moves: [.idle, .walk]), hair: hair, to: start)
        return (try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot, made, id, start)
    }

    func testANewAnimeFigureHasHairThatFollowsItsMoves() throws {
        let (scene, made, id, _) = try add(CharacterBody(detail: .medium, face: FaceShape(.anime)))
        let hair = try XCTUnwrap(made.hairID.flatMap { scene.objects[$0] })
        XCTAssertEqual(hair.hair?.drawn, NewFigure.usualHair)
        XCTAssertEqual(hair.parentID, id)
        XCTAssertEqual(hair.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        XCTAssertEqual(made.moves.count, 2)
        XCTAssertTrue(made.moves.allSatisfy { scene.clips[$0.clipID] != nil })
        XCTAssertEqual(made.command.undoLabel, "Add Mia")
    }

    func testSkirtAndBraidsShareTheRigAndAnimateTogether() throws {
        let start = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let fabric = SIMD3(0.69, 0.46, 0.34)
        var body = CharacterBody(.realistic, head: 0.139, legs: 0.557, width: 0.818,
                                 detail: .medium, face: .init(.anime), colors: [.bottom: fabric])
        body.bareLegs = true
        let made = try NewFigure.add(body, name: "Mia", objectID: id, expressions: false, blinks: false,
                                     moves: .init(moves: [.walk]), hair: .twinBraids, skirt: .cardSkirt, to: start)
        let scene = try DocumentReducer.apply(command: made.command, to: start, selection: .init()).get().snapshot
        XCTAssertEqual(scene.ruffles(on: id).count, 1)
        let cloth = try XCTUnwrap(scene.ruffles(on: id).first.flatMap { scene.objects[$0] })
        XCTAssertEqual(cloth.ruffle?.color, fabric)
        XCTAssertEqual(cloth.ruffle?.print, .cardSuits)
        XCTAssertEqual(cloth.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        let hair = try XCTUnwrap(made.hairID.flatMap { scene.objects[$0] })
        XCTAssertEqual(hair.hair?.drawn, .twinBraids)
        XCTAssertEqual(hair.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        let walk = try XCTUnwrap(made.moves.first.flatMap { scene.clips[$0.clipID] })
        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        let human = try HumanBones(rig)
        var withoutSkirt = scene
        withoutSkirt.objects[cloth.id] = nil
        let usual = BodyMeasure(human, in: withoutSkirt), dressed = BodyMeasure(human, in: scene)
        XCTAssertGreaterThan(dressed.clearance, usual.clearance)
        XCTAssertLessThanOrEqual(dressed.clearance, 0.55 * dressed.arm)
        XCTAssertEqual(usual.floor, dressed.floor)
        let bones = rig.joints.filter { $0.name.hasPrefix("Cloth ") }
        XCTAssertFalse(bones.isEmpty)
        for bone in bones {
            let track = try XCTUnwrap(walk.tracks.first { $0.target == .jointRotation(rig.id, bone.id) })
            XCTAssertGreaterThan(track.keyframes.count, 1)
        }
        let chains = try scene.hangingParts(on: rig.id).flatMap(\.chains)
        let expected = chains.flatMap { $0.bones.map { TrackTarget.jointRotation(rig.id, $0.id) } }
        XCTAssertEqual(walk.tracks.filter(\.isSwing).map(\.target), expected, "Parallel solves must publish in rig order")
        XCTAssertNil(try HairMotion.command(for: rig.id, in: scene), "Re-solving both hair and cloth preserves every key")
        XCTAssertEqual(made.command.undoLabel, "Add Mia")
    }

    func testOthersComeWithoutDrawnHair() throws {
        let bare = try add(CharacterBody(detail: .medium, face: FaceShape(.anime)), hair: nil)
        XCTAssertNil(bare.made.hairID)
        XCTAssertFalse(bare.scene.objects.values.contains { $0.hair != nil })
        let simple = try add(CharacterBody())
        XCTAssertNil(simple.made.hairID)
        XCTAssertFalse(simple.scene.objects.values.contains { $0.hair != nil })
    }
}
