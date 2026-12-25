import simd
import XCTest
@testable import PolyCore

/// Cloth gathered on a character fits every body, keeps to its limit and stays adjustable.
final class RuffleTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
    private func figure(_ body: CharacterBody, _ clothes: [Garment] = []) throws -> (DocumentSnapshot, ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        return (clothes.isEmpty ? bare : try run(bare.dressCommand(clothes, on: id).command, bare), id)
    }
    private func mesh(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> MeshHandle { try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }) }

    func testEveryBodyGetsASkirtACollarAndCuffs() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in CharacterBody.Build.allCases {
                var (scene, id) = try figure(CharacterBody(build, detail: detail), Outfit.everyday.pieces)
                for place in Ruffle.Place.allCases {
                    let start = Date(), made = try scene.ruffleCommand(Ruffle(place), on: id)
                    print("RUFFLE \(detail) \(build) \(place) \(made.triangles)", String(format: "%.2f s", Date().timeIntervalSince(start)))
                    scene = try run(made.command, scene)
                    let cloth = try XCTUnwrap(scene.objects[made.id]?.kind.meshData), shape = try mesh(made.id, scene)
                    XCTAssertTrue(cloth.skinBinding!.weightReport(mesh: shape, skeleton: scene.skeletons[cloth.skinBinding!.skeletonID]!).isValid)
                    XCTAssertEqual(shape.triangleCount, made.triangles)
                    XCTAssertEqual(scene.objects[made.id]?.parentID, id)
                }
                XCTAssertEqual(scene.ruffles(on: id).count, 3)
            }
        }
    }

    func testTheFarEndsOfEverySettingCanBeMade() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (scene, id) = try figure(CharacterBody(detail == .medium ? .hero : .small, detail: detail))
            for place in Ruffle.Place.allCases {
                for setting in Ruffle.numbers {
                    for value in [setting.range.lowerBound, setting.range.upperBound] {
                        var ruffle = Ruffle(place)
                        ruffle[keyPath: setting.path] = value
                        XCTAssertNoThrow(try run(scene.ruffleCommand(ruffle, on: id).command, scene), "\(detail) \(place) \(setting.key) \(value)")
                    }
                }
                for edge in Ruffle.Edge.allCases { for layers in [1, 8] { XCTAssertNoThrow(try run(scene.ruffleCommand(Ruffle(place, layers: layers, edge: edge), on: id).command, scene), "\(detail) \(place) \(edge) \(layers)") } }
            }
        }
    }

    func testALimitIsKeptOrRefusedWithTheSmallestThatWorks() throws {
        let (scene, id) = try figure(CharacterBody(.hero, detail: .medium)), whole = try scene.ruffleCommand(Ruffle(.waist), on: id).triangles
        for limit in [whole / 2, whole / 4] { XCTAssertLessThanOrEqual(try scene.ruffleCommand(Ruffle(.waist, triangles: limit), on: id).triangles, limit) }
        XCTAssertThrowsError(try scene.ruffleCommand(Ruffle(.waist, triangles: 20), on: id)) { error in
            let least = error.localizedDescription.split { !$0.isNumber }.compactMap { Int($0) }.first ?? 0
            XCTAssertGreaterThan(least, 20)
            XCTAssertEqual(try? scene.ruffleCommand(Ruffle(.waist, triangles: least), on: id).triangles, least)
        }
    }

    func testAChangeKeepsTheObjectItsMaterialsAndAPrint() throws {
        var (scene, id) = try figure(CharacterBody(.hero))
        let bare = scene, first = try scene.ruffleCommand(Ruffle(.waist), on: id)
        scene = try run(first.command, scene)
        XCTAssertNotEqual(scene.semanticHash(), bare.semanticHash())
        let slots = try XCTUnwrap(scene.objects[first.id]?.kind.meshData?.materialSlots), material = try XCTUnwrap(slots[0].flatMap { scene.materials[$0] })
        XCTAssertEqual(try mesh(first.id, run(bare.ruffleCommand(Ruffle(.waist), on: id, id: first.id).command, bare)).vertices.map(\.position), try mesh(first.id, scene).vertices.map(\.position), "the same settings give the same cloth")
        var printed = material
        printed.baseColorTexture = TextureBinding(imageID: try XCTUnwrap(scene.images.keys.first))
        scene = try run(.updateMaterial(material: printed), scene)
        var ruffle = try XCTUnwrap(scene.objects[first.id]?.ruffle)
        ruffle.layers = 2
        ruffle.color = [0.3, 0, 0]
        scene = try run(scene.ruffleCommand(ruffle, on: id, replacing: first.id).command, scene)
        XCTAssertEqual(scene.ruffles(on: id), [first.id])
        XCTAssertEqual(scene.objects[first.id]?.ruffle, ruffle)
        XCTAssertEqual(scene.objects[first.id]?.kind.meshData?.materialSlots, slots)
        XCTAssertEqual(scene.materials[material.id]?.baseColorTexture, printed.baseColorTexture)
    }

    /// A picture runs around in whole pieces and down each layer once, so that a print fits together at the seam.
    func testAPrintRunsEvenlyAcrossTheCloth() throws {
        let (scene, id) = try figure(CharacterBody(.hero)), made = try scene.ruffleCommand(Ruffle(.waist, layers: 1, isStitched: false), on: id), after = try run(made.command, scene)
        let shape = try mesh(made.id, after), corners = shape.corners, uv = try XCTUnwrap(shape.uvCoordinates()), places = Dictionary(uniqueKeysWithValues: shape.vertices.map { ($0.id, SIMD3<Float>(SIMD3(pgVec3d: $0.position))) })
        var across = Float(0), sizes = [Float]()
        for face in shape.faces where face.materialSlot == 0 {
            let own = (0..<Int(face.cornerCount)).map { Int(face.cornerStart) + $0 }
            for k in own.indices {
                let a = own[k], b = own[(k + 1) % own.count], step = simd_abs(uv[b] - uv[a])
                XCTAssertLessThan(step.x, 0.5, "no face runs back over the whole picture")
                if step.y < 1e-6, min(uv[a].y, uv[b].y) > 0.999 { sizes.append(simd_distance(places[corners[a].vertexID]!, places[corners[b].vertexID]!) / max(step.x, 1e-6)) }
                across = max(across, uv[a].x)
            }
        }
        XCTAssertEqual(across, across.rounded(), accuracy: 1e-4)
        XCTAssertGreaterThan(sizes.count, 20)
        XCTAssertLessThan(try XCTUnwrap(sizes.max()) / XCTUnwrap(sizes.min()), 1.02, "one size all along the hem")
    }
}
