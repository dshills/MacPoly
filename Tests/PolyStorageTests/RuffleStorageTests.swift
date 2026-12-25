import PolyCore
@testable import PolyStorage
import XCTest

final class RuffleStorageTests: XCTestCase {
    func testARuffleSurvivesSavingAndDeclaresItsFeature() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.tall), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        XCTAssertFalse(try PackageFeature.requirements(for: bare, limits: .default).features.contains("ruffles.v1"))
        let ruffle = Ruffle(.waist, layers: 3, rise: 0.3, opening: 0.2, points: 0.5, edge: .folded, seed: 7, triangles: 3_000), made = try bare.ruffleCommand(ruffle, on: hero), scene = try run(made.command, bare)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("ruffles.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.objects[made.id]?.ruffle, ruffle)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        // A project from before a setting existed opens, and its cloth stays as it was.
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ruffle)) as? [String: Any])
        for key in ["gathers", "waves", "slit"] { XCTAssertNotNil(old.removeValue(forKey: key)) }
        let opened = try JSONDecoder().decode(Ruffle.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual([opened.gathers, opened.waves, opened.slit], [0, 0, 0.45])
        XCTAssertEqual(opened.rise, ruffle.rise)
        XCTAssertNoThrow(try run(reopened.ruffleCommand(Ruffle(.waist), on: hero, replacing: made.id).command, reopened))
    }
}
