import PolyCore
@testable import PolyStorage
import XCTest

final class GameSetStorageTests: XCTestCase {
    func testASetSurvivesSavingAndDeclaresItsFeature() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), brief = GameSetBrief("a snowy village")
        XCTAssertFalse(try PackageFeature.requirements(for: empty, limits: .default).features.contains("game-sets.v1"))
        var custom = GameSetStyle(.storybook, in: brief.theme)
        custom.glow = 6.75
        let scene = try run(empty.gameSetCommand(brief, style: custom).command, empty)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("game-sets.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.gameSetStyle?.glow, 6.75)
        XCTAssertEqual(reopened.objectOrder.map { reopened.objects[$0]?.gameSet }, scene.objectOrder.map { scene.objects[$0]?.gameSet })
        // It still takes another look, and no piece counts as changed by hand.
        let other = try reopened.gameSetLookCommand(GameSetStyle(.tale, in: brief.theme))
        XCTAssertEqual(other.notes, [])
        let changed = try run(other.command, reopened)
        XCTAssertEqual(changed.gameSetStyle?.name, "Old Tale")

        // What is saved after a change is the change, and nothing of the set comes back once a piece has left it.
        func again(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            _ = try PackageWriter().write(snapshot: scene, to: url)
            return try PackageReader().read(at: url).snapshot
        }
        let second = try again(changed)
        XCTAssertEqual(second.semanticHash(), changed.semanticHash())
        XCTAssertEqual(second.gameSetStyle?.name, "Old Tale")
        var plain = second
        for id in second.gameSetPieces { plain.objects[id]?.gameSet = nil }
        let third = try again(plain)
        XCTAssertTrue(third.gameSetPieces.isEmpty)
        XCTAssertEqual(third.semanticHash(), plain.semanticHash())
        XCTAssertTrue(third.unknownOptionalJSON.isEmpty)
    }

    func testAnIslandSurvivesSaving() throws {
        let empty = DocumentSnapshot.makeEmpty(), brief = GameSetBrief("a pirate island")
        let made = try empty.gameSetCommand(brief, style: GameSetStyle(.clean, in: brief.theme), onIsland: true)
        let scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertNotNil(reopened.environment.sunSky)
    }
}
