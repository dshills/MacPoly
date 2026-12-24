import XCTest
import simd
import PolyCore
@testable import PolyExchange

/// Files of a new hero keep its expressions, by the names that engines look for.
final class FaceExpressionExchangeTests: XCTestCase {
    private func hero(_ detail: CharacterBody.Detail, expressions: Bool = true) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let made = try empty.characterCommand(.init(detail: detail), name: "Hero", objectID: id, expressions: expressions, moves: .init(moves: [.walk]))
        return (try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot, id)
    }

    private func write(_ format: ExchangeFormat, _ made: (scene: DocumentSnapshot, id: ObjectID)) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(format.rawValue)"), chosen = SelectionState(selectedObjectIDs: [made.id])
        let report = ExchangeRegistry.preflight(format, snapshot: made.scene, selection: chosen)
        XCTAssertEqual(report.errors.map(\.message), [], "\(format)")
        try ExchangeRegistry.write(format, snapshot: made.scene, to: file, selection: chosen, approved: report.requiredLossCodes, overwrite: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    /// How far each shape moves its points at most, and on which side.
    private func moves(_ scene: DocumentSnapshot) throws -> [String: (far: Double, side: Double)] {
        let data = try XCTUnwrap(scene.objects.values.compactMap(\.kind.meshData).first { !$0.shapeKeys.isEmpty }), mesh = try XCTUnwrap(scene.meshes[data.meshID])
        let at = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.x) })
        return Dictionary(uniqueKeysWithValues: data.shapeKeys.map { key in
            let steps = key.vertexDeltas.mapValues { simd_length($0) }
            return (key.name, (steps.values.max() ?? 0, steps.reduce(0) { $0 + at[$1.key]! * $1.value }))
        })
    }

    func testGLBAndFBXKeepNamesAndMovement() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let made = try hero(detail), before = try moves(made.scene)
            XCTAssertEqual(Set(before.keys), Set(FaceExpression.allCases.map(\.rawValue)))
            for format in [ExchangeFormat.glb, .fbx] {
                let after = try moves(try ExchangeRegistry.read(format, from: try write(format, made)).snapshot)
                XCTAssertEqual(Set(after.keys), Set(before.keys), "\(format)")
                for (name, move) in before {
                    let found = try XCTUnwrap(after[name], "\(format) \(name)")
                    XCTAssertEqual(found.far, move.far, accuracy: 1e-4, "\(format) \(name)")
                    if name.hasSuffix("Left") || name.hasSuffix("Right") { XCTAssertGreaterThan(found.side * move.side, 0, "\(format) \(name)") }
                }
            }
        }
    }

    func testExpressionsAddLittleToAFile() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let with = try Data(contentsOf: write(.glb, hero(detail))).count, without = try Data(contentsOf: write(.glb, hero(detail, expressions: false))).count
            print("GLB \(detail): \(without) bytes, \(with) with expressions")
            XCTAssertLessThan(Double(with), Double(without) * 1.25, "\(detail)")
        }
    }
}
