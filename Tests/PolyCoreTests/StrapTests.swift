import simd
import XCTest
@testable import PolyCore

final class StrapTests: XCTestCase {
    private typealias V = SIMD3<Double>

    private func apply(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func figure(_ build: CharacterBody.Build = .hero, wearing: [Garment] = []) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let start = DocumentSnapshot.makeEmpty(name: "Gear"), id = ObjectID()
        var scene = try apply(start.characterCommand(CharacterBody(build), name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [])).command, start)
        if !wearing.isEmpty { scene = try apply(scene.dressCommand(wearing, on: id).command, scene) }
        return (scene, id)
    }

    private func mesh(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> MeshHandle {
        try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
    }

    func testEverySetFitsEveryBuild() throws {
        for build in CharacterBody.Build.allCases {
            let (bare, id) = try figure(build)
            for set in StrapSet.allCases {
                let made = try { do { return try bare.strapSetCommand(set, on: id) } catch { XCTFail("\(build) \(set)"); throw error } }(), scene = try apply(made.command, bare)
                XCTAssertEqual(scene.straps(on: id).count, set.pieces.count, "\(build) \(set)")
                XCTAssertLessThan(made.triangles, 12_000, "\(build) \(set)")
                for strap in made.objects {
                    XCTAssertEqual(scene.objects[strap]?.parentID, id)
                    XCTAssertEqual(scene.wearer(ofStrap: strap), id)
                    XCTAssertTrue(try mesh(strap, scene).vertices.allSatisfy { SIMD3(pgVec3d: $0.position).isFinite })
                }
            }
        }
    }

    func testAStrapLiesOnTheBodyAndOverClothes() throws {
        for clothes in [[], [Garment(.shirt)]] {
            let (scene, id) = try figure(wearing: clothes), surface = try scene.strapSurface(of: id)
            let spots = try surface.around(.init(around: .waist), part: .waist, width: 0.04, count: 28)
            for spot in spots {
                // Pulled tight: it may bridge a hollow, but never sinks in.
                let deepest = surface.layers.compactMap { layer -> Double? in
                    layer.index.nearest(to: spot.place).map { simd_dot(spot.place - $0.point, $0.normal) }
                }.min() ?? 0
                XCTAssertGreaterThan(deepest, -0.004)
                XCTAssertGreaterThan(simd_dot(spot.out, spot.place - V(0, spot.place.y, 0)), 0, "looks outward")
            }
        }
    }

    func testGearMovesWithTheClothesAndTheFeet() throws {
        let (scene, id) = try figure(.realistic, wearing: [Garment(.shirt), Garment(.boots)]), surface = try scene.strapSurface(of: id)
        for spot in try surface.around(.init(around: .chest), part: .chest, width: 0.04, count: 28) { XCTAssertNotNil(surface.layerPull(near: spot.place)) }
        for part in [Strap.Part.leftFoot, .rightFoot] {
            let sole = try StrapMesh(Strap.usual(.sole, .init(around: part)), on: surface)
            XCTAssertTrue(sole.pulls.allSatisfy { surface.body.shares($0).leg > 0.99 }, "a sole follows its foot")
        }
        let corset = try StrapMesh(Strap.usual(.corset, .init(around: .waist, height: 0.6)), on: surface)
        // Nothing of the shirt may show through: from the leather outward the way is free, but for the sleeves.
        let middle = corset.points.reduce(.zero, +) / Double(corset.points.count), up = surface.body.up
        var covered = [String]()
        for p in corset.points {
            let away = p - middle, out = simd_normalize(away - up * simd_dot(away, up))
            for layer in surface.layers {
                guard let hit = layer.index.raycast(origin: p, direction: out, maxDistance: 0.05), hit.distance > 0.004, let pull = surface.layerPull(near: hit.point), surface.body.shares(pull).arm < 0.1 else { continue }
                covered.append("\(p) by \(hit.distance)")
            }
        }
        XCTAssertTrue(covered.isEmpty, "\(covered.count) of \(corset.points.count): \(covered.prefix(6))")
    }

    func testClothesPushAStrapOutward() throws {
        func girth(_ clothes: [Garment]) throws -> Double {
            let (scene, id) = try figure(wearing: clothes), spots = try scene.strapSurface(of: id).around(.init(around: .waist), part: .waist, width: 0.04, count: 40)
            return spots.indices.reduce(0) { $0 + simd_distance(spots[$1].place, spots[($1 + 1) % spots.count].place) }
        }
        XCTAssertGreaterThan(try girth([Garment(.jacket)]), try girth([]))
    }

    func testHangingPiecesTurnAroundABoneAtTheirHook() throws {
        let (bare, id) = try figure()
        let strap = Strap(route: .init(around: .hips, height: 0.9), fittings: [.init(.buckle), .init(.vial, at: 0.3), .init(.key, at: 0.6)])
        let first = try bare.strapCommand(strap, on: id), scene = try apply(first.command, bare)
        let old = try XCTUnwrap(bare.skeletons.values.first), rig = try XCTUnwrap(scene.skeletons[old.id])
        XCTAssertEqual(rig.joints.prefix(old.joints.count).map(\.id), old.joints.map(\.id), "bones keep their order")
        let hooks = rig.joints.filter { $0.name.hasPrefix("Hook ") }
        XCTAssertEqual(hooks.count, 2)
        // Moving the vial keeps its bone, and adds none.
        var changed = strap
        changed.fittings[1].place = 0.35
        let after = try apply(scene.strapCommand(changed, on: id, replacing: first.objectID).command, scene), now = try XCTUnwrap(after.skeletons[old.id])
        XCTAssertEqual(now.joints.map(\.id), rig.joints.map(\.id))
        XCTAssertNotEqual(now.joints.last(where: { $0.name.contains("Vial") })?.restLocalTransform, hooks.first(where: { $0.name.contains("Vial") })?.restLocalTransform)
    }

    func testFittingsFollowAChangeOfTheStrap() throws {
        let (bare, id) = try figure(), strap = Strap(route: .init(around: .waist, height: 0.2))
        let first = try bare.strapCommand(strap, on: id), scene = try apply(first.command, bare)
        var higher = strap
        higher.route.height = 0.9
        let after = try apply(scene.strapCommand(higher, on: id, replacing: first.objectID).command, scene)
        XCTAssertEqual(after.objects.count, scene.objects.count)
        XCTAssertEqual(after.objects[first.objectID]?.strap, higher)
        let a = try mesh(first.objectID, scene).vertices, b = try mesh(first.objectID, after).vertices
        XCTAssertGreaterThan(b.map(\.position.y).min()!, a.map(\.position.y).min()!)
    }

    func testLowDetailIsLighter() throws {
        let (scene, id) = try figure()
        var strap = StrapSet.belt.pieces[0].strap
        let usual = try scene.strapCommand(strap, on: id).triangles
        strap.detail = 0.5
        XCTAssertLessThan(try scene.strapCommand(strap, on: id).triangles, usual * 6 / 10)
    }

    func testProblemsAreSaidInWords() throws {
        let (scene, id) = try figure()
        for (strap, word) in [(Strap(route: .init(around: .waist), width: 0), "width"), (Strap(route: .init(along: [])), "points"), (Strap(.lacing, route: .init(around: .leftShin)), "span")] {
            XCTAssertThrowsError(try scene.strapCommand(strap, on: id)) { XCTAssertTrue($0.localizedDescription.contains(word), $0.localizedDescription) }
        }
    }

    func testARecipeSurvivesStorage() throws {
        for set in StrapSet.allCases { for (_, strap) in set.pieces {
            XCTAssertNil(strap.problem)
            XCTAssertEqual(try JSONDecoder().decode(Strap.self, from: JSONEncoder().encode(strap)), strap)
        } }
    }
}
