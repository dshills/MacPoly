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

    func testOthersComeWithoutDrawnHair() throws {
        let bare = try add(CharacterBody(detail: .medium, face: FaceShape(.anime)), hair: nil)
        XCTAssertNil(bare.made.hairID)
        XCTAssertFalse(bare.scene.objects.values.contains { $0.hair != nil })
        let simple = try add(CharacterBody())
        XCTAssertNil(simple.made.hairID)
        XCTAssertFalse(simple.scene.objects.values.contains { $0.hair != nil })
    }
}
