import XCTest
import simd
@testable import PolyCore
import PolyAutomation

/// Clothes from a recipe fit every body, bend with it and leave out what they cover.
final class GarmentTests: XCTestCase {
    private func dressed(_ body: CharacterBody, _ pieces: [Garment]) throws -> (scene: DocumentSnapshot, id: ObjectID, made: [(kind: Garment.Kind, id: ObjectID, triangles: Int)]) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let bare = try DocumentReducer.apply(command: try empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, to: empty, selection: .init()).get().snapshot
        let start = Date(), dress = try bare.dressCommand(pieces, on: id)
        print("DRESS", String(format: "%.2f s", Date().timeIntervalSince(start)))
        return (try DocumentReducer.apply(command: dress.command, to: bare, selection: .init()).get().snapshot, id, dress.pieces)
    }

    func testGloveCoverageOnlyChangesTheRequestedPieces() throws {
        let shirt = Garment(.shirt), boots = Garment(.boots)
        var request = OutfitRequest()
        request.pieces = [.gloves, .boots]
        request.sleeves = 1
        let dressed = try request.wardrobe(from: [shirt, boots])
        XCTAssertEqual(dressed.first { $0.kind == .gloves }?.sleeves, 1)
        XCTAssertEqual(dressed.first { $0.kind == .boots }?.sleeves, boots.sleeves)
        XCTAssertEqual(dressed.first { $0.kind == .shirt }?.sleeves, shirt.sleeves)
        request.sleeves = nil
        request.length = 0.4
        XCTAssertEqual(try request.wardrobe(from: dressed).first { $0.kind == .gloves }?.sleeves, 1)
    }

    func testClippedSkinPatchesShareEdgesButNotIsolatedCorners() throws {
        let pull = VertexSkinInfluence(jointIndices: [1, 2, 0, 0], weights: [0.75, 0.25, 0, 0])
        let points: [SIMD3<Double>] = [[0,0,0], [1,0,0], [1,1,0], [0,1,0], [-1,0,0], [-1,-1,0], [0,-1,0]]
        let faces = [[0,1,2], [0,4,5], [0,2,3], [0,5,6]]
        let slots: [UInt32] = [2, 2, 3, 2]
        var fit = FittedGarment(points: points, pulls: Array(repeating: pull, count: points.count), faces: faces, slots: slots)
        fit.tidy(1)
        fit.separateSkinFans(firstSlot: 2)
        XCTAssertEqual(fit.faces, [[0,1,2], [7,4,5], [0,2,3], [7,5,6]])
        XCTAssertEqual(fit.points, points + [points[0]])
        XCTAssertEqual(fit.pulls, Array(repeating: pull, count: 8))
        XCTAssertEqual(fit.slots, slots)
        XCTAssertNoThrow(try fit.mesh(id: MeshID(), smooth: true))
    }

    func testClothContactFollowsTheHitOnTheSecondTriangle() throws {
        let ring = [0, 1, 2, 3]
        let posed: [SIMD3<Double>] = [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]]
        let rest: [SIMD3<Double>] = [[0, 0, 0], [1, 0, 0], [2, 1, 0], [0, 3, 0]]
        let cloth = ClothSearch([(posed, [ring])], cell: 0.5)
        var location: SIMD3<Double>?
        let depth = cloth.nearest(from: [0.25, 0.75, 1], along: [0, 0, -1], within: 2) { hit in
            location = hit.position(on: ring, in: rest)
            return true
        }
        XCTAssertEqual(depth, 1)
        XCTAssertEqual(location, [0.5, 1.75, 0])
    }

    func testAlternatingTrimCoversEachPointOnlyOnce() throws {
        let pull = VertexSkinInfluence(jointIndices: [0, 0, 0, 0], weights: [1, 0, 0, 0])
        for values in [[-1.0, 1, -1, 1], [1, -2, 1, -2], [-1, 2, -1, 2]] {
            var cloth = FittedGarment(points: [[0,0,0], [1,0,0], [1,1,0], [0,1,0]],
                                      pulls: Array(repeating: pull, count: 4), faces: [[0,1,2,3]], slots: [0])
            cloth.paint(values)
            cloth.tidy(1)
            cloth.splitBentFaces()
            XCTAssertEqual(Set(cloth.slots), [0, 1])
            var area = 0.0
            for face in cloth.faces {
                for i in 1..<(face.count - 1) {
                    let a = cloth.points[face[i]] - cloth.points[face[0]]
                    let b = cloth.points[face[i+1]] - cloth.points[face[0]]
                    let triangle = simd_cross(a, b).z * 0.5
                    XCTAssertGreaterThan(triangle, 0)
                    area += triangle
                }
            }
            XCTAssertEqual(area, 1, accuracy: 1e-10)
            XCTAssertNoThrow(try cloth.mesh(id: MeshID(), smooth: true))
        }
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

    /// Hair inside a hat comes back with the hat gone, while the clothes stay as they are.
    func testHairComesBackWhenAHatIsDeleted() throws {
        let (plain, id, _) = try dressed(CharacterBody(.hero, detail: .medium), [])
        var scene = try run(plain.hairCommand(HairStyle(HairStyle.Cut.allCases[0], finish: .locks), on: id).command, plain)
        let dress = try scene.dressCommand([Garment(.shirt), Garment(.hat)], on: id)
        scene = try run(dress.command, scene)
        let locks = scene.hair(on: id), hat = dress.pieces.first { $0.kind == .hat }!.id
        XCTAssertTrue(locks.contains { scene.objects[$0]!.kind.meshData!.coveredBy != nil })
        let less = try run(.deleteObjects(objectIDs: [hat], keepChildren: true), scene)
        XCTAssertFalse(locks.contains { less.objects[$0]!.kind.meshData!.coveredBy != nil })
        // The hat had the top of the head to itself, and the shirt keeps what it covers.
        let covered = less.objects[id]!.kind.meshData!.coveredPoints, shirt = try run(plain.dressCommand([Garment(.shirt)], on: id).command, plain).objects[id]!.kind.meshData!.coveredPoints
        XCTAssertFalse(shirt.isEmpty)
        XCTAssertEqual(covered, shirt)
    }

    /// Whoever deletes a piece, by key, menu, script or agent, gets the skin and hair below it back in the same step, but not what other pieces still cover.
    func testSkinComesBackWhenAPieceIsDeleted() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (scene, id, made) = try dressed(CharacterBody(.hero, detail: detail), [Garment(.trousers), Garment(.shirt), Garment(.boots)])
            func piece(_ kind: Garment.Kind) -> ObjectID { made.first { $0.kind == kind }!.id }
            let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), rig = try XCTUnwrap(scene.skeletons.values.first), body = try FittingBody(mesh, binding: data.skinBinding!, rig: rig, world: scene.matrix(of: id, asSeenBy: rig))
            func hidden(_ scene: DocumentSnapshot) -> Set<UInt64> { scene.objects[id]!.kind.meshData!.coveredPoints }
            /// The points in the middle of the thighs, and of the chest.
            let thighs = Set(body.points.indices.filter { i in body.leg[i] > 0.9 && (0.35...0.6).contains(body.legs.map { FittingBody.along($0, body.points[i]) }.min()!) }.map { body.ids[$0] })
            let chest = Set(body.points.indices.filter { i in body.arm[i] < 0.1 && body.leg[i] < 0.1 && (0.3...0.8).contains((simd_dot(body.points[i], body.up) - body.crotch) / body.trunk) }.map { body.ids[$0] })
            XCTAssertFalse(chest.isEmpty)
            XCTAssertTrue(chest.isSubset(of: hidden(scene)))
            let less = try run(.deleteObjects(objectIDs: [piece(.trousers)], keepChildren: true), scene)
            print("SKIN \(detail): \(hidden(scene).count) hidden, \(hidden(less).count) without trousers, thighs \(thighs.count) of which \(thighs.intersection(hidden(less)).count) stay hidden")
            XCTAssertTrue(thighs.isDisjoint(with: hidden(less)), "\(detail): the legs come back")
            XCTAssertTrue(chest.isSubset(of: hidden(less)), "\(detail): what the shirt covers stays hidden")
            // No large face goes missing at an edge that is new: what the shirt covers only in part was whole skin before, and is again.
            if detail == .lowPoly {
                let shirt = CoveredBody(body, slots: mesh.faces.map(\.materialSlot), pieces: [Garment(.shirt), Garment(.boots)]).points, gone = hidden(less), old = hidden(scene)
                for face in body.faces { let ids = face.map { body.ids[$0] }; if ids.allSatisfy(old.contains), !ids.allSatisfy(shirt.contains) { XCTAssertLessThan(2 * ids.count(where: gone.contains), ids.count, "a hole at an edge") } }
            }
            let bare = try run(.deleteObjects(objectIDs: [piece(.shirt), piece(.boots)], keepChildren: true), less)
            XCTAssertNil(bare.objects[id]?.kind.meshData?.coveredBy, "\(detail): nothing is left out any more")
            XCTAssertEqual(bare.objects[id]?.kind.meshData?.vertexGroups.contains { $0.name == MeshObjectData.coveredTitle }, false)
            // Several commands in one step end the same way.
            let once = try run(.batch(commands: made.map { .deleteObjects(objectIDs: [$0.id], keepChildren: true) }, label: "Delete"), scene)
            XCTAssertEqual(once.objects[id], bare.objects[id])
        }
    }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    /// Single pieces, wide and close, short and long, on a standing figure.
    func testEverySettingKeepsTheSkinIn() throws {
        var outfits = Outfit.allCases.map { ("\($0)", $0.pieces) }
        for kind in Garment.Kind.allCases {
            outfits.append(("only \(kind)", [Garment(kind)]))
            outfits.append(("close short \(kind)", [Garment(kind, looseness: 0, length: 0.3, sleeves: 0)]))
            outfits.append(("wide long \(kind)", [Garment(kind, looseness: 1, length: 1.2, sleeves: 1)]))
        }
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for (name, pieces) in outfits {
                let (scene, id, _) = try dressed(CharacterBody(.hero, detail: detail), pieces)
                let probe = try XCTUnwrap(OutfitProbe(id, in: scene)), count = try XCTUnwrap(scene.skeletons.values.first).joints.count
                let holes = probe.holes([simd_double4x4](repeating: matrix_identity_double4x4, count: count))
                XCTAssertEqual(holes.count, 0, "\(detail) \(name) \((holes.map(\.depth).max() ?? 0) * 1000) mm")
            }
        }
    }

    /// A deeper bend than any ready move has, as recorded moves can have it. Cloth folds there, and nothing breaks or shows through.
    func testClothesHoldInADeepBend() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (scene, id, _) = try dressed(CharacterBody(.hero, detail: detail), Outfit.explorer.pieces)
            let rig = try XCTUnwrap(scene.skeletons.values.first), body = try HumanBones(rig), rest = rig.restWorldMatrices(), probe = try XCTUnwrap(OutfitProbe(id, in: scene))
            func bent(_ turns: [JointID: Double]) -> [simd_double4x4] {
                rig.joints.map { joint in
                    var at: JointID? = joint.id, all = matrix_identity_double4x4
                    while let id = at, let bone = rig.joints.first(where: { $0.id == id }) {
                        if let turn = turns[id], let m = rest[id] {
                            let p = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z), r = simd_double3x3(simd_quatd(angle: turn, axis: simd_normalize(body.side)))
                            var move = matrix_identity_double4x4
                            for k in 0..<3 { move[k] = SIMD4(r[k], 0) }
                            move[3] = SIMD4(p - r * p, 1)
                            all = move * all
                        }
                        at = bone.parentJointID
                    }
                    return all
                }
            }
            // The way that brings the knees forward is the one that knees bend.
            func forward(_ angle: Double) -> Double { let m = bent([body.left.thigh: angle])[rig.joints.firstIndex { $0.id == body.left.shin }!] * rest[body.left.shin]!; return simd_dot(SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z), body.forward) }
            for angle in [forward(-1) > forward(1) ? 2.1 : -2.1] {
                let holes = probe.holes(bent([body.left.thigh: -angle * 0.8, body.right.thigh: -angle * 0.8, body.left.shin: angle, body.right.shin: angle]))
                print("BEND \(detail) \(angle)", holes.count, "of", probe.count, String(format: "%.1f mm", (holes.map(\.depth).max() ?? 0) * 1000))
                XCTAssertEqual(holes.count, 0, "\(detail)")
            }
        }
    }

    func testNewClothesFollowTheProjectPalette() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), green = SIMD3(0.05, 0.3, 0.08)
        var palette = ProjectPalette()
        let slot = try palette.add("Jacket", .init(color: green))
        var scene = try run(empty.paletteCommand(palette, label: "Make Palette"), empty)
        scene = try run(scene.characterCommand(.init(), name: "Hero", objectID: id, moves: .init(moves: [])).command, scene)
        scene = try run(scene.dressCommand(Outfit.rider.pieces, on: id).command, scene)
        func jacket(_ scene: DocumentSnapshot) throws -> SIMD3<Double> { try XCTUnwrap(scene.wardrobe(on: id).first { $0.kind == .jacket }).color }
        XCTAssertEqual(try jacket(scene), green)
        XCTAssertNotNil(scene.palette?.swatch(named: "Boots"), "a new kind of cloth joins the palette")
        // Changing the palette changes the jacket.
        var changed = try XCTUnwrap(scene.palette)
        changed.set(slot: slot, .init(color: [0.4, 0.1, 0.1]))
        scene = try run(scene.paletteCommand(changed, label: "Color"), scene)
        XCTAssertEqual(try jacket(scene), [0.4, 0.1, 0.1])
        // A color of its own is kept, also when the clothes are fitted again.
        var pieces = scene.wardrobe(on: id)
        pieces[pieces.firstIndex { $0.kind == .jacket }!].color = [0.1, 0.1, 0.4]
        scene = try run(scene.dressCommand(pieces, on: id).command, scene)
        XCTAssertEqual(try jacket(scene), [0.1, 0.1, 0.4])
        scene = try run(scene.dressCommand(scene.wardrobe(on: id), on: id).command, scene)
        XCTAssertEqual(try jacket(scene), [0.1, 0.1, 0.4])
        XCTAssertNoThrow(try scene.palette?.validate())
    }

    func testTheTriangleLimitHoldsAndNamesTheLeast() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (scene, id, made) = try dressed(CharacterBody(.hero, detail: detail), Outfit.explorer.pieces), full = made.reduce(0) { $0 + $1.triangles }
            let half = try scene.dressCommand(Outfit.explorer.pieces, on: id, triangles: full / 2)
            XCTAssertLessThanOrEqual(half.pieces.reduce(0) { $0 + $1.triangles }, full / 2)
            XCTAssertGreaterThan(half.pieces.reduce(0) { $0 + $1.triangles }, full / 3)
            let after = try run(half.command, scene)
            for piece in half.pieces {
                let cloth = try XCTUnwrap(after.objects[piece.id]?.kind.meshData), mesh = try XCTUnwrap(after.meshes[cloth.meshID])
                XCTAssertTrue(cloth.skinBinding!.weightReport(mesh: mesh, skeleton: after.skeletons[cloth.skinBinding!.skeletonID]!).isValid)
            }
            // Fitting again keeps the limit.
            XCTAssertLessThanOrEqual(try after.dressCommand(after.wardrobe(on: id), on: id).pieces.reduce(0) { $0 + $1.triangles }, full / 2)
            var least = 0
            XCTAssertThrowsError(try scene.dressCommand(Outfit.explorer.pieces, on: id, triangles: 10)) { least = ($0 as? TriangleBudget.Refusal)?.smallest ?? 0 }
            for (small, big) in zip(half.pieces, made) { XCTAssertGreaterThan(small.triangles, big.triangles / 3, "\(small.kind) gives its share and no more") }
            print("LIMIT \(detail) full \(full) half \(half.pieces.map(\.triangles)) least \(least)")
            XCTAssertGreaterThan(least, 10)
            XCTAssertNoThrow(try scene.dressCommand(Outfit.explorer.pieces, on: id, triangles: least), "the number it names works")
        }
    }

    /// A hat goes on every hairstyle, and the hair comes back when it is taken off.
    func testAHatGoesOnEveryHairstyle() throws {
        let empty = DocumentSnapshot.makeEmpty()
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let id = ObjectID(), bare = try run(empty.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
            for cut in HairStyle.Cut.allCases {
                for finish in [HairStyle.Finish.locks, .cards] {
                    print("HAT", detail, cut, finish)
                    let made = try bare.hairCommand(HairStyle(cut, finish: finish), on: id), scene = try run(made.command, bare)
                    let worn = try run(scene.dressCommand([Garment(.hat)], on: id).command, scene)
                    XCTAssertEqual(worn.garments(on: id).count, 1)
                    let off = try run(worn.dressCommand([], on: id).command, worn)
                    XCTAssertEqual(off.objects[made.objectID]?.kind.meshData?.modifiers.count, 0, "\(cut)")
                }
            }
        }
    }

    /// A finger that bends takes its glove along. When the glove stays behind instead, the finger comes through, and the check says so.
    func testAFingerThatLeavesItsGloveIsFound() throws {
        for side in ["L", "R"] {
            var (scene, id, made) = try dressed(CharacterBody(.hero, detail: .medium), [Garment(.gloves)])
            let rig = try XCTUnwrap(scene.skeletons.values.first), rest = rig.restWorldMatrices(), names = rig.joints.map(\.name)
            let first = try XCTUnwrap(rig.joints.first { $0.name == "Index 1.\(side)" }), hand = try XCTUnwrap(names.firstIndex(of: "Hand.\(side)"))
            let m = try XCTUnwrap(rest[first.id]), p = SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            let chain = Set((1...3).compactMap { names.firstIndex(of: "Index \($0).\(side)") })
            func bent(_ degrees: Double) -> [simd_double4x4] {
                let r = simd_double3x3(simd_quatd(angle: degrees * .pi / 180, axis: simd_normalize(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z))))
                let move = simd_double4x4(columns: (SIMD4(r[0], 0), SIMD4(r[1], 0), SIMD4(r[2], 0), SIMD4(p - r * p, 1)))
                return rig.joints.indices.map { chain.contains($0) ? move : matrix_identity_double4x4 }
            }
            let whole = try XCTUnwrap(OutfitProbe(id, in: scene))
            for degrees in [-20.0, 20, 40, -40] { XCTAssertEqual(whole.holes(bent(degrees)).count, 0, "\(side) \(degrees)") }

            // The same glove, but its index finger is stiff.
            let glove = try XCTUnwrap(made.first).id
            var object = try XCTUnwrap(scene.objects[glove]), data = try XCTUnwrap(object.kind.meshData), skin = try XCTUnwrap(data.skinBinding)
            for (vertex, pull) in skin.vertexWeights where (0..<4).contains(where: { pull.weights[$0] > 0 && chain.contains(Int(pull.jointIndices[$0])) }) {
                skin.vertexWeights[vertex] = VertexSkinInfluence(jointIndices: [UInt16(hand), 0, 0, 0], weights: [1, 0, 0, 0])
            }
            data.skinBinding = skin
            object.kind = .mesh(data)
            scene.objects[glove] = object
            let stiff = try XCTUnwrap(OutfitProbe(id, in: scene))
            XCTAssertEqual(stiff.holes(bent(0)).count, 0)
            for degrees in [20.0, 40, -20, -40] { XCTAssertGreaterThan(stiff.holes(bent(degrees)).count, 0, "\(side) \(degrees)") }
        }
    }

    /// Small, large, close and wide: a glove can always be made, and nothing comes through it at rest.
    func testGlovesFitEveryHandSize() throws {
        for size in [0.6, 0.8, 0.95, 1.08, 1.3, 1.6] {
            for looseness in [0.0, 0.5, 0.75, 1] {
                var look = HandModel.Look.ordinary
                look.size = size
                let (scene, id, made) = try dressed(CharacterBody(.realistic, detail: .medium, hand: look), [Garment(.gloves, looseness: looseness, length: 1.2, sleeves: 0)])
                XCTAssertEqual(made.count, 1, "\(size) \(looseness)")
                let count = try XCTUnwrap(scene.skeletons.values.first).joints.count
                XCTAssertEqual(try XCTUnwrap(OutfitProbe(id, in: scene)).holes([simd_double4x4](repeating: matrix_identity_double4x4, count: count)).count, 0, "\(size) \(looseness)")
            }
        }
    }

    /// Chance folds happen at odd values between two that work, and at other ones on every body. So this goes in fine steps.
    func testGlovesCanBeMadeAtEveryLooseness() throws {
        let slim = HandModel.Look(size: 0.95, fingerLength: 0.94, fingerThickness: 1.04, knuckles: 1, nails: 0.6)
        for (body, steps) in [(CharacterBody(.hero, detail: .medium), 0...100), (CharacterBody(.hero, width: 0.65, detail: .medium, hand: slim), 0...100), (CharacterBody(.hero, width: 0.8, detail: .high), 50...55)] {
            let empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), bare = try run(try empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
            for step in steps { XCTAssertNoThrow(try bare.dressCommand([Garment(.gloves, looseness: Double(step) / 100, length: 1.2)], on: id), "\(body.width) \(body.detail) looseness \(step)") }
        }
    }

    private func fitting(_ scene: DocumentSnapshot, _ id: ObjectID) throws -> FittingBody {
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), binding = try XCTUnwrap(data.skinBinding), rig = try XCTUnwrap(scene.skeletons[binding.skeletonID])
        return try FittingBody(mesh, binding: binding, rig: rig, world: scene.matrix(of: id, asSeenBy: rig), slots: mesh.faces.map(\.materialSlot))
    }

    /// Whoever looks at a dressed figure sees its mouth and its chin.
    func testNoCollarCoversMouthOrChin() throws {
        let anime = FaceShape.Preset.fighter.face
        for build in CharacterBody.Build.allCases {
            for (detail, face) in [(CharacterBody.Detail.lowPoly, FaceShape()), (.medium, FaceShape()), (.medium, anime)] {
                for looseness in [0.35, 1] {
                    let id = ObjectID(), empty = DocumentSnapshot.makeEmpty(), what = "\(build) \(detail) \(face.style) \(looseness)"
                    var scene = try DocumentReducer.apply(command: empty.characterCommand(CharacterBody(build, detail: detail, face: face), name: "Mia", objectID: id, moves: .init(moves: [])).command, to: empty, selection: .init()).get().snapshot
                    scene = try DocumentReducer.apply(command: scene.dressCommand([Garment(.shirt, looseness: looseness), Garment(.jacket, looseness: looseness)], on: id).command, to: scene, selection: .init()).get().snapshot
                    let body = try fitting(scene, id), u = body.height
                    let worn = try scene.garments(on: id).map { garment -> (points: [SIMD3<Double>], faces: [[Int]]) in
                        let mesh = try XCTUnwrap(scene.objects[garment]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), corners = mesh.corners
                        let at = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
                        return (mesh.vertices.map { SIMD3(pgVec3d: $0.position) }, mesh.faces.map { f in (0..<Int(f.cornerCount)).map { at[corners[Int(f.cornerStart) + $0].vertexID]! } })
                    }
                    let cloth = ClothSearch(worn, cell: u * 0.03), front = body.points.indices.filter { i in
                        let off = body.points[i] - body.neck, high = simd_dot(body.points[i], body.up) - body.chin
                        return body.head[i] > 0.9 && simd_dot(body.normals[i], body.forward) > 0.35 && simd_dot(off, body.forward) > body.chinAhead * 0.75 && (0...(u * 0.10)).contains(high) && abs(simd_dot(off, body.across)) < u * 0.03
                    }
                    XCTAssertFalse(front.isEmpty, what)
                    // Seen from a little below, where a collar hides the most.
                    let way = simd_normalize(body.forward - body.up * 0.1)
                    XCTAssertEqual(front.filter { cloth.reach(from: body.points[$0] + body.forward * (u * 0.001), along: way, within: u * 0.3) > 0 }.count, 0, what)
                }
            }
        }
    }

    func testAShortSleeveCoversTheFiguresOwn() throws {
        let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        let scene = try DocumentReducer.apply(command: empty.characterCommand(CharacterBody(detail: .medium, face: FaceShape(.anime)), name: "Mia", objectID: id, moves: .init(moves: [])).command, to: empty, selection: .init()).get().snapshot
        let body = try fitting(scene, id), own = try XCTUnwrap(body.ownSleeve), slot = try XCTUnwrap(scene.objects[id]?.kind.meshData?.materialSlots.firstIndex { $0.flatMap { scene.materials[$0] }?.name == "Mia Top" })
        XCTAssertTrue((0.5...0.9).contains(own), "\(own)")
        let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), shirt = try XCTUnwrap(Outfit.everyday.pieces.first { $0.kind == .shirt }).cut(body)
        for (face, info) in zip(body.skin, mesh.faces) where Int(info.materialSlot) == slot && face.allSatisfy({ body.arm[$0] > 0.5 }) {
            for i in face { XCTAssertLessThan(shirt(body.points[i], body.arm[i], body.leg[i]), 0) }
        }
        // A top without sleeves may show them.
        XCTAssertTrue(body.points.indices.contains { body.arm[$0] > 0.5 && Garment(.shirt, sleeves: 0).cut(body)(body.points[$0], body.arm[$0], body.leg[$0]) > 0 })
    }

    func testANewAnimeFigureStandsAtEaseAndKeepsItsRestPose() throws {
        for (face, isDrawn) in [(FaceShape(.anime), true), (FaceShape(), false)] {
            let empty = DocumentSnapshot.makeEmpty()
            let made = try empty.characterCommand(CharacterBody(detail: .medium, face: face), name: "Mia", at: [2, 0, 1], turn: 30, moves: .init(moves: []))
            let rig = try XCTUnwrap(DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot.skeletons[made.skeletonID]), bones = try HumanBones(rig)
            XCTAssertEqual(rig.poseOverrides.isEmpty, !isDrawn)
            var now = rig
            now.joints = rig.joints.map { var joint = $0; if let pose = rig.poseOverrides[joint.id] { joint.restLocalTransform = pose }; return joint }
            func drop(_ rig: SkeletonResource) -> Double {
                let at = rig.restWorldMatrices()
                return [bones.left, bones.right].map { simd_dot(at[$0.upperArm]!.transformPoint(.zero) - at[$0.hand]!.transformPoint(.zero), bones.up) }.min()!
            }
            XCTAssertLessThan(abs(drop(rig)), 0.1, "The bones rest with arms straight out.")
            if isDrawn {
                XCTAssertGreaterThan(drop(now), 0.3)
                for side in [bones.left, bones.right] {
                    let hand = try XCTUnwrap(side.fullHand)
                    XCTAssertEqual(hand.digits.map(\.count), [3, 3, 3, 3, 3])
                    XCTAssertTrue(hand.digits.joined().allSatisfy { rig.poseOverrides[$0] != nil }, "Each of the 15 finger joints bends.")
                    XCTAssertTrue(hand.shared.allSatisfy { rig.poseOverrides[$0] == nil }, "Shared controls stay at rest to avoid a second bend.")
                }
                XCTAssertTrue(rig.atRest().poseOverrides.isEmpty)
            }
        }
    }
}
