import XCTest
@testable import PolyCore
@testable import PolyStorage

final class CharacterCopyTests: XCTestCase {
    /// Scripts and imports save a checked copy, which is refused when it reads back differently.
    func testCharactersOfEveryDetailAreSavedAsACheckedCopy() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
            var scene = empty
            scene = try DocumentReducer.apply(command: scene.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, to: scene, selection: .init()).get().snapshot
            scene = try DocumentReducer.apply(command: scene.hairCommand(HairStyle(.long, finish: detail == .lowPoly ? .locks : .cards), on: hero).command, to: scene, selection: .init()).get().snapshot
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("copy-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            XCTAssertNoThrow(try PackageWriter().publishImport(scene, to: folder.appendingPathComponent("Hero.macpoly")), "\(detail)")
        }
    }
}
