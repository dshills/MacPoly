import XCTest
import simd
@testable import PolyCore

/// Clothes from a recipe fit every body, bend with it and leave out what they cover.
final class GarmentTests: XCTestCase {
    private func dressed(_ body: CharacterBody, _ pieces: [Garment]) throws -> (scene: DocumentSnapshot, id: ObjectID, made: [(kind: Garment.Kind, id: ObjectID, triangles: Int)]) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let bare = try DocumentReducer.apply(command: try empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, to: empty, selection: .init()).get().snapshot
        let start = Date(), dress = try bare.dressCommand(pieces, on: id)
        print("DRESS", String(format: "%.2f s", Date().timeIntervalSince(start)))
        return (try DocumentReducer.apply(command: dress.command, to: bare, selection: .init()).get().snapshot, id, dress.pieces)
    }

    func testEveryBodyGetsEveryPiece() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in CharacterBody.Build.allCases {
                let start = Date(), (scene, id, made) = try dressed(CharacterBody(build, detail: detail), Garment.Kind.allCases.map { Garment($0) })
                let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), hidden = data.vertexGroups.first?.weights.ids.count ?? 0
                print("FIT \(detail) \(build)", made.map { "\($0.kind) \($0.triangles)" }, "hidden \(hidden) of \(scene.meshes[data.meshID]!.vertexCount)", String(format: "%.2f s", Date().timeIntervalSince(start)))
                XCTAssertEqual(made.map(\.kind), Garment.Kind.allCases)
                for piece in made {
                    let cloth = try XCTUnwrap(scene.objects[piece.id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[cloth.meshID])
                    XCTAssertTrue(cloth.skinBinding!.weightReport(mesh: mesh, skeleton: scene.skeletons[cloth.skinBinding!.skeletonID]!).isValid)
                    XCTAssertEqual(scene.objects[piece.id]?.parentID, id)
                }
            }
        }
    }
}
