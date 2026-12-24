import PolyCore
@testable import PolyStorage
import XCTest

final class HairStorageTests: XCTestCase {
    func testAHairstyleSurvivesSavingAndDeclaresItsFeature() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let plain = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty)
        XCTAssertFalse(try PackageFeature.requirements(for: plain, limits: .default).features.contains("hair-styles.v1"))
        let made = try plain.hairCommand(HairStyle(.braid, finish: .cards, length: 1.4, curl: 0.3), on: hero), scene = try run(made.command, plain)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("hair-styles.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.objects[made.objectID]?.hair, scene.objects[made.objectID]?.hair)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        // It is still adjustable.
        XCTAssertNoThrow(try run(reopened.hairCommand(HairStyle(.short), on: hero, replacing: made.objectID).command, reopened))
    }
}
