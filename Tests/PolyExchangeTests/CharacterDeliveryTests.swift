import XCTest
import PolyCore
import PolyEvaluation
import PolyExchange

final class CharacterDeliveryTests: XCTestCase {
    func testSelectingHairExportsTheWornRigOnly() throws {
        let base = DocumentSnapshot.makeEmpty()
        let body = ObjectID()
        let character = try NewFigure.add(CharacterBody(.realistic,detail:.medium,face:.init(.anime)),
            name:"Rowan",objectID:body,moves:.init(moves:[]),hair:.layered,skirt:.layeredSkirt,to:base)
        let first = try DocumentReducer.apply(command:character.command,to:base,selection:.init()).get().snapshot
        let other = ObjectID()
        let guest = try NewFigure.add(CharacterBody(),name:"Other",objectID:other,moves:.init(moves:[]),to:first)
        let scene = try DocumentReducer.apply(command:guest.command,to:first,selection:.init()).get().snapshot
        let hair = try XCTUnwrap(character.hairID)
        let chosen = try scene.characterGLBSelection(hair)
        XCTAssertTrue(chosen.contains(body))
        XCTAssertTrue(chosen.contains(hair))
        XCTAssertTrue(chosen.contains(try XCTUnwrap(scene.ruffles(on:body).first)))
        XCTAssertFalse(chosen.contains(other))
        XCTAssertThrowsError(try scene.characterGLBSelection(ObjectID()))
    }
}
