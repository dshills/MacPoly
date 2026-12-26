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

    func testLongitudinalLacesStartAtTheSamePointsAsFullRings() throws {
        let (scene, id) = try figure(.realistic, wearing: [Garment(.boots, boot: .heeled)])
        let surface = try scene.strapSurface(of: id)
        for part in [Strap.Part.leftShin, .rightShin] {
            var route = Strap.Route(up: part, from: -0.14, span: 0.79)
            route.turn = part == .leftShin ? 12 : -12
            func first(_ height: Double) throws -> V {
                var ring = route
                (ring.span, ring.sweep, ring.height) = (0, 360, min(1, height))
                return try surface.around(ring, part: part, width: 0, count: 12)[0].place
            }
            let leg = surface.body.legs[part == .leftShin ? 0 : 1]
            let length = simd_distance(leg[1], leg[2])
            let expected = try (0...12).compactMap { i -> V? in
                let height = route.height + route.span * Double(i) / 12
                if height >= 0 { return try first(height) }
                let p = try first(0) + surface.body.forward * -height * length
                let above = p + surface.body.up * length * 0.3
                let hits = surface.layers.compactMap {
                    $0.index.raycast(origin: above, direction: -surface.body.up, maxDistance: length * 0.8)
                }
                return hits.min { $0.distance < $1.distance }?.point
            }
            XCTAssertEqual(try surface.up(route, part: part), expected)
        }
    }

    func testBootLacesAndBucklesLightFromTheOutsideAndKeepTheirBindings() throws {
        let (base, id) = try figure(.realistic, wearing: [Garment(.boots, boot: .heeled)])
        for set in [StrapSet.corset, .boots, .belt] {
            let added = try base.strapSetCommand(set, on: id)
            let scene = try apply(added.command, base)
            for piece in added.objects {
                let cloth = try mesh(piece, scene)
                let object = try XCTUnwrap(scene.objects[piece])
                XCTAssertTrue(cloth.insideOutParts.isEmpty, object.name)
                let binding = try XCTUnwrap(object.kind.meshData?.skinBinding)
                XCTAssertEqual(Set(cloth.vertices.map(\.id)), Set(binding.vertexWeights.keys))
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

    /// A tube that hangs on a bone and does not move when it is hung there.
    private func hang(_ name: String, on bone: String, at middle: V, radius: Double, tall: Double, _ scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let count = 24, points = [-tall / 2, tall / 2].flatMap { y in (0..<count).map { i -> V in
            let a = Double(i) / Double(count) * 2 * .pi
            return middle + V(cos(a) * radius, y, -sin(a) * radius)
        } }
        let faces = (0..<count).flatMap { i -> [UInt32] in [i, (i + 1) % count, (i + 1) % count + count, i + count].map(UInt32.init) }
        let tube = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: count), faceVertexIndices: faces).get().mesh
        let rig = try XCTUnwrap(scene.skeletons.values.first), joint = try XCTUnwrap(rig.joints.first { $0.name == bone }, rig.joints.map(\.name).joined(separator: " ")), id = ObjectID()
        let held = BoneAttachment(bone: .init(skeletonID: rig.id, jointID: joint.id, characterID: scene.character(of: rig.id)), offset: try .init(affine: joint.inverseBindMatrix))
        let object = SceneObject(id: id, name: name, collectionID: scene.objects.values.first!.collectionID, kind: .mesh(.init(meshID: tube.meshID, materialSlots: [])), constraints: [.init(name: "Bone", kind: .attachToBone(held))])
        return (try apply(.addObject(object: object, mesh: tube, meshName: name), scene), id)
    }

    func testACorsetLiesOverABlouseThatHangsOnABone() throws {
        let (bare, id) = try figure(), body = try bare.strapSurface(of: id).body, chest = body.neck - body.up * body.trunk * 0.4
        let plain = try bare.strapSurface(of: id), radius = 0.24 * plain.meter
        let (scene, _) = try hang("Blouse", on: "Chest", at: V(0, chest.y, chest.z), radius: radius, tall: body.trunk * 0.9, bare)
        XCTAssertEqual(try scene.strapSurface(of: id).layers.count, plain.layers.count + 1)
        for height in [0.5, 0.6, 0.8] {
            let corset = try StrapMesh(Strap.usual(.corset, .init(around: .waist, height: height)), on: scene.strapSurface(of: id))
            let least = corset.points.map { simd_length(SIMD2($0.x, $0.z - chest.z)) }.min() ?? 0
            XCTAssertGreaterThan(least, radius * 0.97, "at \(height)")
        }
        // What a hand holds and what hangs beside the body is no clothing.
        for (bone, at) in [("Hand.L", body.arms[0][2]), ("Chest", chest + body.across * body.height * 0.4)] {
            XCTAssertEqual(try hang("Thing", on: bone, at: at, radius: 0.05, tall: 0.4, bare).scene.strapSurface(of: id).layers.count, plain.layers.count, bone)
        }
    }

    func testLeatherIgnoresLooseCloth() throws {
        let (plain, id) = try figure(wearing: [Garment(.shirt), Garment(.boots)])
        var dressed = plain
        for place in Ruffle.Place.allCases { dressed = try apply(dressed.ruffleCommand(Ruffle(place), on: id).command, dressed) }
        for set in StrapSet.allCases where set != .belt {
            let made = try [plain, dressed].map { scene -> [[V]] in
                let gear = try scene.strapSetCommand(set, on: id), after = try apply(gear.command, scene)
                return try gear.objects.map { try mesh($0, after).vertices.map { SIMD3(pgVec3d: $0.position) } }
            }
            for (a, b) in zip(made[0], made[1]) {
                XCTAssertEqual(a.count, b.count, "\(set)")
                XCTAssertLessThan(zip(a, b).map { simd_distance($0, $1) }.max() ?? 0, 1e-6, "\(set)")
            }
        }
    }

    func testMaterialsHaveNamesOfTheirOwnAndStay() throws {
        var (scene, id) = try figure(wearing: [Garment(.shirt)])
        for set in StrapSet.allCases { scene = try apply(scene.strapSetCommand(set, on: id).command, scene) }
        let names = scene.materials.values.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "\(names.sorted())")
        // The brown of all straps is one material, so that it can be changed at once.
        let straps = scene.straps(on: id).filter { scene.objects[$0]?.strap?.form == .strap }
        let brown = Set(straps.compactMap { scene.objects[$0]?.kind.meshData?.materialSlots.first ?? nil })
        XCTAssertEqual(brown.count, 1)
        let leather = try XCTUnwrap(brown.first), one = try XCTUnwrap(straps.first)
        scene.materials[leather]?.baseColorFactor = [0.2, 0.1, 0.05, 1]
        var wider = try XCTUnwrap(scene.objects[one]?.strap)
        wider.width *= 1.2
        let after = try apply(scene.strapCommand(wider, on: id, replacing: one).command, scene)
        XCTAssertEqual(after.objects[one]?.kind.meshData?.materialSlots.first, leather)
        XCTAssertEqual(after.materials.count, scene.materials.count)
    }

    func testShortBootsKeepBucklesAndEyeletsOnTheLeather() throws {
        for shape in Garment.BootShape.allCases {
            let tall = StrapSet.boots.pieces(over: [Garment(.boots, boot: shape)]).map(\.strap)
            for length in [0.3, 0.56, 0.8] {
                let boot = Garment(.boots, length: length, boot: shape)
                let fitted = StrapSet.boots.pieces(over: [boot]).map(\.strap)
                XCTAssertEqual(fitted.count, tall.count)
                XCTAssertEqual(fitted.filter { $0.form == .sole }.count, boot.isHeeled ? 0 : 2)
                for (strap, original) in zip(fitted, tall) {
                    XCTAssertNil(strap.problem)
                    if strap.form == .sole { XCTAssertEqual(strap, original); continue }
                    XCTAssertLessThan(strap.route.height + strap.route.span, boot.bootHeight)
                    if strap.form == .lacing {
                        XCTAssertEqual(strap.route.height, original.route.height)
                        XCTAssertLessThan(strap.eyelets, original.eyelets)
                    }
                }
            }
        }
    }

    func testTightBootsTakeTheirGear() throws {
        for build in CharacterBody.Build.allCases {
            let (bare, id) = try figure(build)
            for length in [0.6, 1, 1.2] { for looseness in [0, 0.05, 0.2] {
                XCTAssertNoThrow(try {
                    let scene = try apply(bare.dressCommand([Garment(.boots, looseness: looseness, length: length)], on: id).command, bare)
                    _ = try scene.strapSetCommand(.boots, on: id)
                }(), "\(build) looseness \(looseness) length \(length)")
            } }
        }
    }

    func testLegGearFollowsItsOwnLeg() throws {
        for build in CharacterBody.Build.allCases { for detail in CharacterBody.Detail.allCases.prefix(build == .hero ? 2 : 1) { for clothes in [[], [Garment(.trousers), Garment(.boots)]] {
            let start = DocumentSnapshot.makeEmpty(name: "Gear"), id = ObjectID()
            var scene = try apply(start.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [])).command, start)
            if !clothes.isEmpty { scene = try apply(scene.dressCommand(clothes, on: id).command, scene) }
            let surface = try scene.strapSurface(of: id)
            for set in [StrapSet.thigh, .boots] { for (name, strap) in set.pieces {
                let side = try XCTUnwrap(strap.route.part.flatMap { surface.legSide($0) }), other = surface.body.legSides[1 - side]
                let made = try StrapMesh(strap, on: surface)
                let wrong = made.pulls.filter { pull in (0..<4).contains { pull.weights[$0] > 0 && other.contains(Int(pull.jointIndices[$0])) } }
                XCTAssertTrue(wrong.isEmpty, "\(build) \(detail) \(name): \(wrong.count) of \(made.pulls.count)")
                XCTAssertTrue(made.pulls.allSatisfy { abs($0.weights.sum() - 1) < 1e-4 }, "\(name)")
            } }
        } } }
    }

    func testStrapsAreLaidAgainWhenTheClothesChange() throws {
        let (bare, id) = try figure()
        var strapped = bare
        for set in [StrapSet.corset, .belt] { strapped = try apply(strapped.strapSetCommand(set, on: id).command, strapped) }
        let dress = try strapped.dressCommand([Garment(.shirt), Garment(.jacket, looseness: 0.8)], on: id).command, dressed = try apply(dress, strapped)
        XCTAssertEqual(dressed.straps(on: id), strapped.straps(on: id))
        // The same as putting the gear on after the clothes.
        var other = try apply(bare.dressCommand([Garment(.shirt), Garment(.jacket, looseness: 0.8)], on: id).command, bare)
        for set in [StrapSet.corset, .belt] { other = try apply(other.strapSetCommand(set, on: id).command, other) }
        for (a, b) in zip(dressed.straps(on: id), other.straps(on: id)) {
            let one = try mesh(a, dressed).vertices, two = try mesh(b, other).vertices, old = try mesh(a, strapped).vertices
            XCTAssertEqual(one.count, two.count)
            XCTAssertLessThan(zip(one, two).map { simd_distance(SIMD3(pgVec3d: $0.position), SIMD3(pgVec3d: $1.position)) }.max() ?? 0, 1e-6)
            XCTAssertGreaterThan(zip(one, old).map { simd_distance(SIMD3(pgVec3d: $0.position), SIMD3(pgVec3d: $1.position)) }.max() ?? 0, 0.005)
        }
        // Undressing brings them back to the skin.
        let again = try apply(dressed.dressCommand([], on: id).command, dressed)
        XCTAssertEqual(again.straps(on: id).count, strapped.straps(on: id).count)
    }

    func testABeltLiesOnASkirtInAnyOrder() throws {
        let (bare, id) = try figure()
        var beltFirst = try apply(bare.strapSetCommand(.belt, on: id).command, bare), skirtFirst = try apply(bare.ruffleCommand(Ruffle(.waist), on: id).command, bare)
        // Copies of the places, because the points go away with their mesh.
        func places(_ strap: ObjectID?, _ scene: DocumentSnapshot) throws -> [V] {
            let made = try mesh(XCTUnwrap(strap), scene)
            return withExtendedLifetime(made) { made.vertices.map { SIMD3(pgVec3d: $0.position) } }
        }
        let plain = try places(beltFirst.straps(on: id).first, beltFirst)
        beltFirst = try apply(beltFirst.ruffleCommand(Ruffle(.waist), on: id).command, beltFirst)
        skirtFirst = try apply(skirtFirst.strapSetCommand(.belt, on: id).command, skirtFirst)
        let belt = try XCTUnwrap(beltFirst.straps(on: id).first)
        let one = try places(belt, beltFirst), two = try places(skirtFirst.straps(on: id).first, skirtFirst)
        XCTAssertEqual(one.count, two.count)
        XCTAssertLessThan(zip(one, two).map { simd_distance($0, $1) }.max() ?? 0, 1e-6)
        XCTAssertGreaterThan(zip(one, plain).map { simd_distance($0, $1) }.max() ?? 0, 0.002)
        // What hangs on it turns with a leg, as the skirt behind it does, and stays stiff: all its points follow the same bones by the same shares.
        let skin = try XCTUnwrap(beltFirst.objects[belt]?.kind.meshData?.skinBinding), rig = try XCTUnwrap(beltFirst.skeletons[skin.skeletonID])
        let hooks = Set(rig.joints.indices.filter { rig.joints[$0].name.hasPrefix("Hook ") }), legs = try beltFirst.strapSurface(of: id).body.legSides.reduce(Set<Int>()) { $0.union($1) }
        XCTAssertGreaterThan(hooks.count, 3)
        XCTAssertEqual(rig.relations.count, hooks.count * 2, "laying a belt again leaves no old ones behind")
        for hook in hooks {
            let own = skin.vertexWeights.values.filter { pull in (0..<4).contains { pull.weights[$0] > 0 && Int(pull.jointIndices[$0]) == hook } }
            XCTAssertFalse(own.isEmpty, rig.joints[hook].name)
            XCTAssertEqual(Set(own).count, 1, rig.joints[hook].name)
            let turns = rig.relations.filter { $0.jointID == rig.joints[hook].id }
            XCTAssertEqual(turns.map(\.name), ["Lie on the Cloth", "Hang Down"], rig.joints[hook].name)
            let leg = try XCTUnwrap(rig.joints.indices.first { rig.joints[$0].id == turns.first?.kind.sourceJoint }), rest = rig.restWorldMatrices()
            XCTAssertTrue(legs.contains(leg))
            for axis in [V(1, 0, 0), V(0, 1, 0)] {
                XCTAssertEqual(simd_distance(try XCTUnwrap(rest[rig.joints[hook].id]).transformDirection(axis), try XCTUnwrap(rest[rig.joints[leg].id]).transformDirection(axis)), 0, accuracy: 1e-6)
            }
        }
    }

    /// The leather of a strap that hangs from a belt lies on the cloth along its whole length, and not only its rivets.
    func testAHangingStrapBendsWithTheSkirt() throws {
        for flare in [nil, 0.9] as [Double?] {
            let (bare, id) = try figure(), scene = try apply(bare.ruffleCommand(Ruffle(.waist, flare: flare), on: id).command, bare)
            let surface = try scene.strapSurface(of: id, overSkirt: true), route = Strap.Route(around: .hips, height: 0.92, tilt: 12, turn: 63), height = surface.body.height
            let plain = try StrapMesh(Strap(route: route, width: 0.05, fittings: []), on: surface), made = try StrapMesh(Strap(route: route, width: 0.05, fittings: [.init(.tail, at: 0.06, size: 0.68)]), on: surface)
            let first = plain.points.count, tail = made.faces.indices.filter { made.faces[$0].allSatisfy { $0 >= first } }, up = surface.body.up
            XCTAssertGreaterThan(tail.count, 100)
            let middle = made.points[first...].reduce(V.zero, +) / Double(made.points.count - first), away = middle - up * simd_dot(middle, up), out = simd_normalize(away)
            var deepest = 0.0, volume = 0.0
            var leather = 0.0, metal = 0.0
            for index in tail {
                let corners = made.faces[index].map { made.points[$0] }, center = corners.reduce(.zero, +) / Double(corners.count)
                for p in corners + [center] { if let cloth = surface.outward(from: p, along: out, within: height * 0.2, arms: false) { deepest = max(deepest, cloth) } }
                for k in 1..<(corners.count - 1) {
                    let signed = simd_dot(corners[0] - middle, simd_cross(corners[k] - middle, corners[k + 1] - middle))
                    volume += signed
                    if made.stuffs[index] == .leather { leather += signed }
                    if made.stuffs[index] == .metal { metal += signed }
                }
            }
            XCTAssertLessThan(deepest, height * 0.003, "cloth over the strap, flare \(flare ?? -1)")
            XCTAssertGreaterThan(volume, 0, "its faces look outward")
            XCTAssertGreaterThan(leather, 0, "leather strips face outward before mesh repair")
            XCTAssertGreaterThan(metal, 0, "metal rings face outward before mesh repair")
        }
    }

    func testABentFaceIsSplitWhereTheMeshCheckWouldRefuseIt() throws {
        // A corset over this shirt without trousers once had a face that looked crossed along a main axis.
        let start = DocumentSnapshot.makeEmpty(name: "Gear"), id = ObjectID()
        var scene = try apply(start.characterCommand(CharacterBody(.realistic, detail: .medium), name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [])).command, start)
        scene = try apply(scene.dressCommand([Garment(.shirt), Garment(.boots, looseness: 0.2, length: 1.1)], on: id).command, scene)
        for set in StrapSet.allCases where set != .cuffs { scene = try apply(scene.strapSetCommand(set, on: id).command, scene) }
        for detail in [0.5, 2] {
            var corset = Strap.usual(.corset, .init(around: .waist, height: 0.85))
            corset.detail = detail
            for height in stride(from: 0.4, through: 1, by: 0.15) {
                corset.route.height = height
                XCTAssertNoThrow(try scene.strapCommand(corset, on: id), "height \(height), detail \(detail)")
            }
        }
    }

    func testEverySetFitsAnimeFiguresOfManySizes() throws {
        for (n, build) in CharacterBody.Build.allCases.enumerated() {
            for (k, share) in [0.62, 0.8, 0.97, 1.13, 1.31].enumerated() {
                var body = CharacterBody(build, detail: .medium, face: FaceShape(.anime))
                body.height *= share
                body.width = min(1.8, max(0.6, body.width * [1, 0.85, 1.1, 0.92, 1.04][(n + k) % 5]))
                let start = DocumentSnapshot.makeEmpty(name: "Gear"), id = ObjectID()
                let scene = try apply(start.characterCommand(body, name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [])).command, start)
                // Each set by itself on the plain figure, and all of them one after the other.
                var full = scene
                for set in StrapSet.allCases {
                    XCTAssertNoThrow(try scene.strapSetCommand(set, on: id), "\(set) on \(build), \(body.height) m tall, \(body.width) wide")
                    XCTAssertNoThrow(full = try apply(full.strapSetCommand(set, on: id).command, full), "\(set) with the others on \(build), \(body.height) m tall, \(body.width) wide")
                }
            }
        }
    }

    func testClothThatFliesDoesNotCarryABeltAway() throws {
        for build in [CharacterBody.Build.hero, .realistic] {
            var (scene, id) = try figure(build)
            scene = try apply(scene.ruffleCommand(Ruffle(.waist), on: id).command, scene)
            var flying = Ruffle(.waist, layers: 1)
            (flying.lift, flying.swirl) = (0.9, 0.6)
            scene = try apply(scene.ruffleCommand(flying, on: id).command, scene)
            let legs = try scene.strapSurface(of: id).body.legSides.reduce(Set<Int>()) { $0.union($1) }, tall = try scene.strapSurface(of: id).body.height
            for height in [0.6, 0.78, 0.92] {
                let route = Strap.Route(around: .hips, height: height, tilt: 13)
                let over = try scene.strapSurface(of: id, overSkirt: true).around(route, part: .hips, width: 0.05, count: 24), under = try scene.strapSurface(of: id)
                for spot in over {
                    let away = under.layers.compactMap { $0.index.nearest(to: spot.place).map { simd_distance($0.point, spot.place) } }.min() ?? 0
                    XCTAssertLessThan(away, tall * 0.045, "\(build) at \(height)")
                    let share = (0..<4).reduce(0.0) { legs.contains(Int(spot.pull.jointIndices[$1])) ? $0 + Double(spot.pull.weights[$1]) : $0 }
                    if height > 0.9 { XCTAssertLessThan(share, 0.5, "\(build) at \(height)") }
                }
            }
        }
    }

    func testStrapsCountTheirHeightAlongTheCorset() throws {
        let (bare, id) = try figure()
        func level(_ height: Double, corset at: Double) throws -> Double {
            let scene = try apply(bare.strapCommand(Strap.usual(.corset, .init(around: .waist, height: at)), on: id).command, bare)
            let spots = try scene.strapSurface(of: id, over: [.corset]).around(.init(around: .corset, height: height), part: .corset, width: 0.02, count: 24)
            return spots.map(\.place.y).reduce(0, +) / Double(spots.count)
        }
        XCTAssertEqual(try level(1, corset: 0.6) - level(0, corset: 0.6), 0.185, accuracy: 0.03)
        XCTAssertGreaterThan(try level(0.5, corset: 1), try level(0.5, corset: 0.5))
        XCTAssertThrowsError(try bare.strapCommand(Strap(route: .init(around: .corset)), on: id)) { XCTAssertTrue($0.localizedDescription.contains("corset")) }
    }

    func testShoulderStrapsIgnoreTheHead() throws {
        for build in CharacterBody.Build.allCases {
            let (bare, id) = try figure(build, wearing: [Garment(.shirt)]), body = try bare.strapSurface(of: id).body
            func straps(_ scene: DocumentSnapshot) throws -> [[V]] {
                let gear = try scene.strapSetCommand(.shoulders, on: id), after = try apply(gear.command, scene)
                return try gear.objects.map { try mesh($0, after).vertices.map { SIMD3(pgVec3d: $0.position) } }
            }
            let plain = try straps(bare)
            XCTAssertLessThan(plain.joined().map { simd_dot($0 - body.neck, body.up) }.max() ?? 1, body.height * 0.04, "\(build) stays below the head")
            var scene = try apply(bare.dressCommand([Garment(.shirt), Garment(.hat)], on: id).command, bare)
            scene = try apply(scene.hairCommand(HairStyle(.long), on: id).command, scene)
            // A wide bow that hangs on the head and reaches down to the shoulders.
            scene = try hang("Bow", on: "Head", at: body.neck + body.up * body.height * 0.05, radius: body.height * 0.12, tall: body.height * 0.14, scene).scene
            for (a, b) in zip(plain, try straps(scene)) {
                XCTAssertEqual(a.count, b.count, "\(build)")
                XCTAssertLessThan(zip(a, b).map { simd_distance($0, $1) }.max() ?? 0, body.height * 0.002, "\(build)")
            }
        }
    }

    func testTheEndsOfShoulderStrapsLieOnTheCorset() throws {
        for build in CharacterBody.Build.allCases {
            let (bare, id) = try figure(build, wearing: [Garment(.shirt)]), scene = try apply(bare.strapSetCommand(.corset, on: id).command, bare)
            let surface = try scene.strapSurface(of: id, over: [.corset]), tall = surface.body.height
            for piece in StrapSet.shoulders.pieces {
                let route = piece.strap.route, spots = try surface.overShoulder(route, part: XCTUnwrap(route.part), width: piece.strap.width * surface.meter, count: 40)
                for end in [spots[0], spots[spots.count - 1]] {
                    for p in [end.low, end.place, end.high] {
                        let away = surface.layers.compactMap { $0.index.nearest(to: p).map { simd_distance($0.point, p) } }.min() ?? 1
                        XCTAssertLessThan(away, tall * 0.004, "\(build) \(piece.name)")
                    }
                }
            }
        }
    }

    func testBracerStrapsLieOverTheBracer() throws {
        let (bare, id) = try figure(wearing: [Garment(.shirt)]), gear = try bare.strapSetCommand(.bracers, on: id), scene = try apply(gear.command, bare)
        let body = try scene.strapSurface(of: id).body, wrist = body.arms[0][2], way = simd_normalize(body.arms[0][1] - wrist)
        func reach(_ name: String) throws -> Double {
            let strap = try XCTUnwrap(gear.objects.first { scene.objects[$0]?.name.hasSuffix(name) == true })
            return try mesh(strap, scene).vertices.map { v -> Double in let p = SIMD3(pgVec3d: v.position) - wrist; return simd_length(p - way * simd_dot(p, way)) }.max() ?? 0
        }
        XCTAssertGreaterThan(try reach("Left Lower Bracer Strap"), try reach("Left Bracer") * 0.9)
        let strap = try XCTUnwrap(gear.objects.first { scene.objects[$0]?.name.hasSuffix("Left Upper Bracer Strap") == true }.flatMap { scene.objects[$0]?.strap })
        XCTAssertEqual(try scene.strapSurface(of: id, beneath: strap).layers.count, try scene.strapSurface(of: id).layers.count + 1)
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
