import PolyCore
import XCTest
import simd
@testable import PolyEvaluation

/// Hanging arms keep clear of what hangs on a belt.
final class StrapArmTests: XCTestCase {
    func testZZWhereABagIsFree() throws {
        for (name, body) in [("anime", CharacterBody(.hero, detail: .medium, face: FaceShape(.anime))), ("realistic", CharacterBody(.realistic)), ("tall", CharacterBody(.tall)), ("small", CharacterBody(.small)), ("stocky", CharacterBody(.stocky))] {
            for skirt in [false, true] {
                let id = ObjectID()
                var scene = DocumentSnapshot.makeEmpty()
                func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
                try run(scene.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.idle, .walk, .run])).command)
                if skirt { try run(scene.ruffleCommand(Ruffle(.waist), on: id).command) }
                let bare = scene
                for place in [0.60, 0.66, 0.70, 0.74, 0.78, 0.80, 0.82, 0.84, 0.86, 0.88] {
                    scene = bare
                    var belt = StrapSet.belt.pieces[0].strap.scaled(by: body.height / 1.75)
                    belt.fittings = belt.fittings.map { var f = $0; if f.kind == .pouch { f.place = place }; return f }
                    if place != 0.78 { belt.fittings.removeAll { [.vial, .key, .watch].contains($0.kind) } }
                    try run(scene.strapCommand(belt, on: id, name: "Belt").command)
                    let found = try StrapArmCheck.findings(for: id, every: 3, in: scene)
                    print("ARM \(name) skirt \(skirt) at \(place): " + found.map { "\($0.clip) \($0.piece.replacingOccurrences(of: "Hook Belt ", with: "")) \(Int($0.depth * 1000)) mm f\($0.frame)" }.joined(separator: ", "))
                }
            }
        }
    }
}
