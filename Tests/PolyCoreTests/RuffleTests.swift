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
                XCTAssertEqual(scene.ruffles(on: id).count, Ruffle.Place.allCases.count)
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
        func points(_ shape: MeshHandle) -> [SIMD3<Double>] { shape.vertices.map { SIMD3(pgVec3d: $0.position) } }
        XCTAssertEqual(points(try mesh(first.id, run(bare.ruffleCommand(Ruffle(.waist), on: id, id: first.id).command, bare))), points(try mesh(first.id, scene)), "the same settings give the same cloth")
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

    /// Skin that a skirt covers at rest stays covered when the legs go wide: straight out from the side of each thigh there is always cloth.
    func testASkirtStaysOutsideSpreadLegs() throws {
        // The plain skirt, and one that flares and flies as much as it can.
        for ruffle in [Ruffle(.waist), Ruffle(.waist, layers: 5, flare: 1, opening: 0.12, top: 0.46, lift: 1, swirl: 0.5), Ruffle(.waist, layers: 5, flare: 0.5, rise: 0.3, opening: 0.12, lift: 0.5)] { try checkSpreadLegs(ruffle) }
    }

    private func checkSpreadLegs(_ ruffle: Ruffle) throws {
        let (scene, id) = try figure(CharacterBody(.hero)), made = try scene.ruffleCommand(ruffle, on: id), after = try run(made.command, scene)
        let rig = try XCTUnwrap(after.skeletons.values.first), body = try HumanBones(rig), rest = rig.restWorldMatrices()
        func moved(_ angle: Double) -> [simd_double4x4] {
            rig.joints.map { joint in
                var at: JointID? = joint.id
                while let here = at {
                    if let side = [(body.left.thigh, 1.0), (body.right.thigh, -1.0)].first(where: { $0.0 == here })?.1 {
                        let p = rest[here]!.transformPoint(.zero), turn = simd_quatd(angle: angle * side, axis: simd_normalize(body.forward)), out = simd_normalize(body.side)
                        let isOut = simd_dot(turn.act([0, -1, 0]), out) * simd_dot(rest[body.left.thigh]!.transformPoint(.zero) - rest[body.right.thigh]!.transformPoint(.zero), out) * side > 0
                        let r = isOut ? turn : turn.inverse
                        var m = simd_double4x4(r)
                        m[3] = SIMD4(p - r.act(p), 1)
                        return m
                    }
                    at = rig.joints.first { $0.id == here }?.parentJointID
                }
                return matrix_identity_double4x4
            }
        }
        func posed(_ object: ObjectID, _ skin: [simd_double4x4]) throws -> (points: [UInt64: SIMD3<Double>], mesh: MeshHandle) {
            let shape = try mesh(object, after), pulls = try XCTUnwrap(after.objects[object]?.kind.meshData?.skinBinding).vertexWeights, world = after.matrix(of: object, asSeenBy: rig)
            return (Dictionary(uniqueKeysWithValues: shape.vertices.map { v in
                let p = world.transformPoint(SIMD3(pgVec3d: v.position)), pull = pulls[v.id]!
                return (v.id, (0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(pull.jointIndices[$1])].transformPoint(p) * Double(pull.weights[$1]) })
            }), shape)
        }
        for angle in [0.0, 0.4, 0.8] {
            let skin = moved(angle), cloth = try posed(made.id, skin), corners = cloth.mesh.corners
            let triangles = cloth.mesh.faces.flatMap { f -> [[SIMD3<Double>]] in
                let p = (0..<Int(f.cornerCount)).map { cloth.points[corners[Int(f.cornerStart) + $0].vertexID]! }
                return (1..<(p.count - 1)).map { [p[0], p[$0], p[$0 + 1]] }
            }
            for (leg, other) in [(body.left, body.right), (body.right, body.left)] {
                let hip = rest[leg.thigh]!.transformPoint(.zero), knee = rest[leg.shin]!.transformPoint(.zero), out = simd_normalize(hip - rest[other.thigh]!.transformPoint(.zero)), bone = skin[rig.joints.firstIndex { $0.id == leg.thigh }!]
                for t in [0.15, 0.3, 0.45, 0.6] {
                    // From inside the thigh outward, square to the leg.
                    let start = bone.transformPoint(hip + (knee - hip) * t), way = simd_normalize(bone.transformDirection(out)), radius = 0.06
                    func hits(_ way: SIMD3<Double>) -> Bool { triangles.contains { q in
                        let e1 = q[1] - q[0], e2 = q[2] - q[0], h = simd_cross(way, e2), a = simd_dot(e1, h)
                        guard abs(a) > 1e-12 else { return false }
                        let s = start - q[0], u = simd_dot(s, h) / a, c = simd_cross(s, e1), v = simd_dot(way, c) / a, far = simd_dot(e2, c) / a
                        return u >= 0 && v >= 0 && u + v <= 1 && far > radius
                    } }
                    XCTAssertTrue(hits(way), "lift \(ruffle.lift), angle \(angle), \(t) down the thigh, to the side")
                    // Hips and upper thighs are out of sight from the front and from behind, less far down where the skirt is cut shorter.
                    if t < (ruffle.rise > 0 ? 0.2 : 0.4) { for face in [1.0, -1] { XCTAssertTrue(hits(simd_normalize(body.forward) * face), "lift \(ruffle.lift), angle \(angle), \(t) down the thigh, \(face)") } }
                }
            }
        }
    }
}
