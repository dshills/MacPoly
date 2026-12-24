import PolyCore
import XCTest
import simd
@testable import PolyEvaluation

/// Clothes stay outside the body in every ready move.
final class OutfitMotionTests: XCTestCase {
    private func check(_ build: CharacterBody.Build, _ detail: CharacterBody.Detail, moves: [HumanMove], every: Int, share: Double? = nil, pieces: [Garment] = Garment.Kind.allCases.map { Garment($0) }) throws {
        let id = ObjectID(), start = Date()
        var scene = DocumentSnapshot.makeEmpty()
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(scene.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, moves: .init(moves: moves)).command)
        let full = try scene.dressCommand(pieces, on: id)
        try run(full.command)
        if let share { try run(scene.dressCommand(pieces, on: id, triangles: Int(Double(full.pieces.reduce(0) { $0 + $1.triangles }) * share)).command) }
        let found = try OutfitCheck.findings(for: id, every: every, in: scene)
        for f in found { print("POKE \(detail) \(build)", f.clip, f.under, "through", f.piece, f.bone, "frame \(f.frame)", String(format: "%.1f mm", f.depth * 1000), "\(f.count) of \(f.places)") }
        print("POKES \(share ?? 1) \(detail) \(build) \(found.count) of \(moves.count) clips", String(format: "%.1f s", Date().timeIntervalSince(start)))
        // Fewer triangles may let an inner collar peek out a little, but never skin.
        let real = share == nil ? found : found.filter { $0.under == "Hero" || $0.depth > 0.005 }
        XCTAssertEqual(real.map { "\($0.clip) \($0.under) \($0.bone)" }, [], "\(build) \(detail)")
    }

    func testLowPolyClothesCoverEveryMove() throws { for build in CharacterBody.Build.allCases { try check(build, .lowPoly, moves: HumanMove.allCases, every: 3) } }
    func testDetailedClothesCoverEveryMove() throws { try check(.hero, .medium, moves: HumanMove.allCases, every: 12) }
    func testDetailedClothesCoverOtherBuilds() throws {
        for build in [CharacterBody.Build.tall, .small, .stocky, .realistic] { try check(build, .medium, moves: [.run, .jump, .attack, .backFlip, .bowShot, .rifleReload, .swordSlash], every: 9) }
    }
    func testFewerTrianglesStillCover() throws {
        let hard: [HumanMove] = [.run, .jump, .attack, .backFlip, .bowShot, .swordSlash]
        for share in [0.7, 0.5] {
            try check(.hero, .lowPoly, moves: hard, every: 4, share: share)
            try check(.hero, .medium, moves: hard, every: 12, share: share)
        }
    }
    func testReadyOutfitsCoverTheHardestMoves() throws {
        for outfit in Outfit.allCases where outfit != .explorer {
            try check(.hero, .lowPoly, moves: HumanMove.allCases, every: 4, pieces: outfit.pieces)
            try check(.stocky, .medium, moves: [.run, .jump, .attack, .backFlip, .bowShot, .rifleReload, .swordSlash], every: 12, pieces: outfit.pieces)
        }
    }
    /// The finest bodies take long, so they get a few moves and frames.
    func testTheFinestBodiesAreCoveredToo() throws {
        try check(.hero, .high, moves: [.run, .attack, .bowShot], every: 20)
        try check(.hero, .highest, moves: [.run], every: 20)
    }
}
