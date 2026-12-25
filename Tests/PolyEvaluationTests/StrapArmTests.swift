import PolyCore
import XCTest
import simd
@testable import PolyEvaluation

/// Hanging arms keep clear of what hangs on a belt.
final class StrapArmTests: XCTestCase {
    private func figure(_ body: CharacterBody, moves: [HumanMove], skirt: Bool, change: (inout Strap) -> Void = { _ in }) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let id = ObjectID()
        var scene = DocumentSnapshot.makeEmpty()
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(scene.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: moves)).command)
        if skirt { try run(scene.ruffleCommand(Ruffle(.waist), on: id).command) }
        try run(scene.strapSetCommand(.bracers, on: id).command)
        let made = try scene.strapSetCommand(.belt, on: id)
        try run(made.command)
        var belt = try XCTUnwrap(scene.objects[made.objects[0]]?.strap)
        let usual = belt
        change(&belt)
        if belt != usual { try run(scene.strapEditCommand(belt, of: made.objects[0])) }
        return (scene, id)
    }

    /// How far an arm may touch, in meters. Less than leather gives.
    private let touch = 0.003

    func testArmsKeepClearOfTheBeltOnEveryBuild() throws {
        for build in CharacterBody.Build.allCases {
            for skirt in [false, true] {
                let (scene, id) = try figure(CharacterBody(build, detail: .medium), moves: [.idle, .walk, .run], skirt: skirt)
                XCTAssertEqual(try StrapArmCheck.findings(for: id, in: scene).filter { $0.depth > touch }.map { "\($0.clip) \($0.piece) \($0.arm) \(Int($0.depth * 1000)) mm" }, [], "\(build), skirt \(skirt)")
            }
        }
    }

    func testArmsKeepClearOfTheBeltOnAnimeFiguresOfManySizes() throws {
        for (n, build) in CharacterBody.Build.allCases.enumerated() {
            for (k, share) in [0.62, 0.8, 0.97, 1.13, 1.31].enumerated() {
                var body = CharacterBody(build, detail: .medium, face: FaceShape(.anime))
                body.height *= share
                body.width = min(1.8, max(0.6, body.width * [1, 0.85, 1.1, 0.92, 1.04][(n + k) % 5]))
                let (scene, id) = try figure(body, moves: [.idle, .walk, .run], skirt: k % 2 == 0), found = try StrapArmCheck.findings(for: id, every: 2, in: scene)
                XCTAssertEqual(found.filter { $0.depth > touch * body.height / 1.5 }.map { "\($0.clip) \($0.piece) \($0.arm) \(Int($0.depth * 1000)) mm" }, [], "\(build), \(body.height) m, \(body.width) wide")
            }
        }
    }

    /// The check has to see an arm that goes through a bag, or the tests above mean nothing.
    func testTheCheckFindsABagAtTheSide() throws {
        let (scene, id) = try figure(CharacterBody(.realistic, detail: .medium), moves: [.idle], skirt: false) { belt in
            belt.route.turn = 20
            belt.fittings = belt.fittings.map { var f = $0; if f.kind == .pouch { f.place = 0.74 }; return f }
        }
        let found = try StrapArmCheck.findings(for: id, in: scene)
        XCTAssertGreaterThan(found.filter { $0.piece.contains("Pouch") }.map(\.depth).max() ?? 0, 0.01)
    }
}
