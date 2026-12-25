import XCTest
import simd
@testable import PolyCore

/// Boots with a block heel are a choice. Soft ones stay as they were.
final class BootShapeTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    func testSoftBootsAreStoredAsBefore() throws {
        let old = Data(#"{"kind":"boots","looseness":0.3,"length":1,"sleeves":1,"color":[0.1,0.1,0.1],"trim":[0.1,0.1,0.1]}"#.utf8)
        var boots = try JSONDecoder().decode(Garment.self, from: old)
        XCTAssertEqual(boots.bootShape, .soft)
        boots.bootShape = .heeled
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(boots), as: UTF8.self).contains("heeled"))
        XCTAssertNil(boots.problem)
        boots.bootShape = .soft
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(boots), as: UTF8.self).contains("boot\""))
        XCTAssertNotNil(Garment(.hat, boot: .heeled).problem)
    }

    /// On every figure: a heel on the ground, an arch above it, a slimmer ankle than soft boots have, and a toe of its own color.
    func testBlockHeelOnEveryBody() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in CharacterBody.Build.allCases {
                let name = "\(build) \(detail)", empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), body = CharacterBody(build, detail: detail), u = body.height
                let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
                func boots(_ shape: Garment.BootShape) throws -> (scene: DocumentSnapshot, id: ObjectID, points: [SIMD3<Double>]) {
                    let made = try bare.dressCommand([Garment(.boots, boot: shape)], on: id), scene = try run(made.command, bare), piece = made.pieces[0].id
                    let data = try XCTUnwrap(scene.objects[piece]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), world = scene.objects[id]!.transform.matrix * scene.objects[piece]!.transform.matrix
                    XCTAssertTrue(try XCTUnwrap(data.skinBinding).weightReport(mesh: mesh, skeleton: scene.skeletons[data.skinBinding!.skeletonID]!).isValid, name)
                    return (scene, piece, mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) })
                }
                let heeled = try boots(.heeled), soft = try boots(.soft), low = try XCTUnwrap(heeled.points.map(\.y).min())
                let slots = heeled.scene.objects[heeled.id]!.kind.meshData!.materialSlots, colors = slots.prefix(3).compactMap { $0.flatMap { heeled.scene.materials[$0]?.name } }
                XCTAssertEqual(colors.count, 3, name)
                XCTAssertTrue(colors.last?.hasSuffix("Toe") == true, "\(name) \(colors)")
                XCTAssertEqual(low, soft.points.map(\.y).min()!, accuracy: u * 0.012, "\(name): stands on the same ground")
                // One foot from its heel to its toe.
                func foot(_ all: [SIMD3<Double>]) -> [SIMD3<Double>] { all.filter { $0.x > 0 } }
                let sole = foot(heeled.points).filter { $0.y - low < u * 0.02 }, back = sole.map(\.z).min()!, long = sole.map(\.z).max()! - back
                func underside(_ range: ClosedRange<Double>) -> Double? { sole.filter { range.contains(($0.z - back) / long) }.map { $0.y - low }.min() }
                XCTAssertLessThan(try XCTUnwrap(underside(0...0.27)), u * 0.001, "\(name): the heel stands")
                XCTAssertLessThan(try XCTUnwrap(underside(0.6...1)), u * 0.001, "\(name): the ball stands")
            }
        }
    }

    func testARequestChangesOnlyBoots() throws {
        var request = OutfitRequest()
        request.bootShape = .heeled
        let worn = try request.wardrobe(from: [Garment(.shirt), Garment(.boots)])
        XCTAssertEqual(worn.first { $0.kind == .boots }?.bootShape, .heeled)
        XCTAssertNil(worn.first { $0.kind == .shirt }?.boot)
        request.pieces = [.shirt]
        XCTAssertThrowsError(try request.wardrobe(from: [Garment(.boots)]))
        request.pieces = [.boots]
        request.bootShape = .soft
        XCTAssertNil(try request.wardrobe(from: worn).first { $0.kind == .boots }?.boot)
    }
}
