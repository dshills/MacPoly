import XCTest
import simd
@_spi(Automation) @testable import PolyCore
import PolyAutomation

final class HairStyleTests: XCTestCase {
    private func dressed(_ style: HairStyle, build: CharacterBody.Build = .hero, turn: Double = 0) throws -> (scene: DocumentSnapshot, hero: ObjectID, hair: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        var scene = try run(empty.characterCommand(CharacterBody(build), name: "Hero", objectID: hero, at: [1, 0, 2], turn: turn, moves: .init(moves: [.idle])).command, empty)
        let made = try scene.hairCommand(style, on: hero)
        scene = try run(made.command, scene)
        return (scene, hero, made.objectID)
    }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func mesh(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> MeshHandle { try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }) }

    func testEveryStyleFitsEveryBodyAndStaysInItsBudget() throws {
        for build in CharacterBody.Build.allCases {
            for cut in HairStyle.Cut.allCases {
                let (scene, hero, hair) = try dressed(HairStyle(cut), build: build), locks = try mesh(hair, scene), body = try mesh(hero, scene).bounds
                XCTAssertTrue(locks.validate().isValid, "\(cut) on \(build)")
                XCTAssertLessThan(locks.cornerCount - 2 * locks.faceCount, 2_700, "\(cut) on \(build)")
                XCTAssertGreaterThan(locks.bounds.max.y, body.max.y, "covers the crown: \(cut) on \(build)")
                XCTAssertGreaterThan(locks.bounds.min.y, 0.2, "stays off the floor: \(cut) on \(build)")
            }
        }
    }

    func testFaceStaysFree() throws {
        for cut in HairStyle.Cut.allCases {
            for build in [CharacterBody.Build.hero, .realistic] {
                let (scene, hero, hair) = try dressed(HairStyle(cut), build: build), head = try scene.hairHead(of: hero), back = head.place.inverse, index = try mesh(hair, scene).makeSurfaceIndex().get()
                // Straight at both eyes.
                for x in [-0.16, 0.16] {
                    let eye = head.place.transformPoint([x, -0.14, 3]), way = simd_normalize(head.place.transformDirection([0, 0, -1]))
                    let hit = index.raycast(origin: eye, direction: way)
                    XCTAssertFalse(hit.map { back.transformPoint($0.point).z > 0.1 } ?? false, "\(cut) covers an eye of \(build)")
                }
            }
        }
    }

    func testCardsLeaveHardlyAnyPaintedScalpBare() throws {
        for (build, detail, most) in [(CharacterBody.Build.hero, CharacterBody.Detail.lowPoly, 0.03), (.realistic, .medium, 0.015)] {
            let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
            let scene = try run(empty.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, empty), head = try scene.hairHead(of: hero)
            let data = try XCTUnwrap(scene.objects[hero]?.kind.meshData), body = try mesh(hero, scene), skin = try body.makeSurfaceIndex().get()
            let slot = try XCTUnwrap(data.materialSlots.firstIndex { $0.flatMap { scene.materials[$0]?.name } == "Hero Hair" }), painted = Set(body.faces.filter { $0.materialSlot == UInt32(slot) }.map(\.id))
            // Looks at the painted scalp from all around.
            let looks = (0..<48).flatMap { i in (0..<28).map { j in HairHead.way(Double(i) / 48 * 2 * .pi, (Double(j) * 5 - 60) * .pi / 180) } }.compactMap { way -> (from: SIMD3<Double>, to: SIMD3<Double>, far: Double)? in
                let from = head.place.transformPoint(way * 3), to = -simd_normalize(head.place.transformDirection(way))
                guard let hit = skin.raycast(origin: from, direction: to), painted.contains(hit.faceID) else { return nil }
                return (from, to, simd_distance(from, hit.point))
            }
            XCTAssertGreaterThan(looks.count, 500)
            for cut in HairStyle.Cut.allCases {
                let hair = try HairStyle(cut, finish: .cards).make(on: head).mesh.makeSurfaceIndex().get()
                let bare = looks.count { look in hair.raycast(origin: look.from, direction: look.to).map { simd_distance(look.from, $0.point) > look.far } ?? true }
                // Before the shell under the cards followed the head, this was 3 to 10 percent on the simple head, and up to 5 on the detailed one.
                XCTAssertLessThanOrEqual(Double(bare) / Double(looks.count), most, "\(cut) on \(build)")
            }
        }
    }

    func testRaisedBrowsStayFreeUnderAFringe() throws {
        for (build, detail) in [(CharacterBody.Build.hero, CharacterBody.Detail.lowPoly), (.realistic, .medium)] {
            let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
            let scene = try run(empty.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, empty), head = try scene.hairHead(of: hero), back = head.place.inverse
            let data = try XCTUnwrap(scene.objects[hero]?.kind.meshData), body = try mesh(hero, scene), corners = body.corners
            let slot = try XCTUnwrap(data.materialSlots.firstIndex { $0.flatMap { scene.materials[$0]?.name } == "Hero Brows" })
            let ids = Set(body.faces.filter { $0.materialSlot == UInt32(slot) }.flatMap { corners[Int($0.cornerStart)..<Int($0.cornerStart + $0.cornerCount)].map(\.vertexID) })
            let raising = data.shapeKeys.filter { ["browInnerUp", "browOuterUpLeft", "browOuterUpRight"].contains($0.name) }
            XCTAssertEqual(raising.count, 3)
            // The outer ends may lie under hair at the temples.
            let brows = body.vertices.filter { ids.contains($0.id) }.map { vertex in
                back.transformPoint(SIMD3<Double>(pgVec3d: vertex.position) + raising.reduce(.zero) { $0 + ($1.vertexDeltas[vertex.id] ?? .zero) })
            }.filter { abs($0.x) < 0.2 }
            XCTAssertGreaterThan(brows.count, 7)
            for cut in [HairStyle.Cut.short, .swept, .curly, .bob, .long] {
                for finish in [HairStyle.Finish.locks, .cards] {
                    for seed in 1...3 as ClosedRange<UInt64> {
                        let hair = try HairStyle(cut, finish: finish, seed: seed).make(on: head).mesh.makeSurfaceIndex().get(), way = simd_normalize(head.place.transformDirection([0, 0, -1]))
                        let covered = brows.count { brow in hair.raycast(origin: head.place.transformPoint([brow.x, brow.y, 3]), direction: way).map { back.transformPoint($0.point).z > brow.z } ?? false }
                        // Before fringes knew about brows this was 60 to 100 percent for most cuts. The edges of cards are see-through, which a ray does not notice.
                        XCTAssertLessThanOrEqual(Double(covered) / Double(brows.count), finish == .cards ? 0.5 : 0.15, "\(cut) as \(finish) on \(build)")
                    }
                }
            }
        }
    }

    func testHairAroundTheEarsLiesCloseWhenTheTopStandsUp() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
            let scene = try run(empty.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, empty), head = try scene.hairHead(of: hero)
            for cut in [HairStyle.Cut.swept, .spiky] {
                for finish in HairStyle.Finish.allCases {
                    for seed in 1...4 as ClosedRange<UInt64> {
                        var growth = HairGrowth(HairStyle(cut, finish: finish, seed: seed), on: head)
                        let points = growth.locks().flatMap(\.points), off = points.filter { $0.y < 0 }.map { simd_length(SIMD2($0.x, $0.z)) - head.radius(HairHead.way(atan2($0.x, $0.z), 0)) }
                        // Whiskers measured 0.17 to 0.37 on the low-poly head. Hair that falls past the ears from above reaches 0.12.
                        XCTAssertLessThan(try XCTUnwrap(off.max()), 0.14, "\(cut) as \(finish) on \(detail) sticks out like whiskers")
                        XCTAssertGreaterThan(try XCTUnwrap(points.map { simd_length($0) - head.radius(simd_normalize($0)) }.max()), 0.12, "\(cut) as \(finish) on \(detail) still stands up on top")
                    }
                }
            }
        }
    }

    func testFollowsTheHeadAndLongHairFollowsTheChest() throws {
        let (scene, hero, hair) = try dressed(HairStyle(.long), turn: 90), data = try XCTUnwrap(scene.objects[hair]?.kind.meshData), binding = try XCTUnwrap(data.skinBinding)
        XCTAssertEqual(binding.skeletonID, scene.objects[hero]?.kind.meshData?.skinBinding?.skeletonID)
        XCTAssertEqual(scene.objects[hair]?.parentID, hero)
        XCTAssertEqual(scene.worldMatrix(objectID: hair), scene.worldMatrix(objectID: hero))
        let rig = try XCTUnwrap(scene.skeletons[binding.skeletonID]), bones = try HumanBones(rig)
        let head = rig.joints.firstIndex { $0.id == bones.head }, chest = rig.joints.firstIndex { $0.id == bones.chest }
        for vertex in try mesh(hair, scene).vertices {
            let pull = try XCTUnwrap(binding.vertexWeights[vertex.id])
            XCTAssertEqual(pull.weights.sum(), 1, accuracy: 1e-5)
            XCTAssertTrue((0..<4).allSatisfy { pull.weights[$0] == 0 || [head, chest].contains(Int(pull.jointIndices[$0])) })
            if vertex.position.y > 1.3 { XCTAssertEqual(Int(pull.jointIndices.x), head); XCTAssertEqual(pull.weights.x, 1) }
        }
        XCTAssertTrue(binding.vertexWeights.values.contains { $0.weights.y > 0.5 })
        XCTAssertEqual(scene.wearer(ofHair: hair), hero)
        XCTAssertEqual(scene.hair(on: hero), [hair])
    }

    func testGoesAlongWhenTheFigureIsMovedCopiedAndDeleted() throws {
        var (scene, hero, hair) = try dressed(HairStyle(.bob))
        scene = try run(.setTransform(objectID: hero, transform: Transform(translation: [4, 1, -3], scale: SIMD3(repeating: 1.5))), scene)
        XCTAssertEqual(scene.worldMatrix(objectID: hair), scene.worldMatrix(objectID: hero))
        // The same hair again on the moved figure has the same shape.
        let again = try run(scene.hairCommand(HairStyle(.bob), on: hero, replacing: hair).command, scene)
        for (a, b) in zip(try mesh(hair, scene).vertices, try mesh(hair, again).vertices) { XCTAssertLessThan(simd_distance(SIMD3<Double>(pgVec3d: a.position), SIMD3<Double>(pgVec3d: b.position)), 1e-6) }

        let two = try run(.duplicateObjects(objectIDs: [hero], linked: false, offset: [2, 0, 0]), scene)
        let twin = try XCTUnwrap(two.objects.values.first { $0.id != hero && $0.hair == nil && two.hair(on: $0.id).count == 1 }), copy = try XCTUnwrap(two.hair(on: twin.id).first)
        XCTAssertNotEqual(copy, hair)
        XCTAssertEqual(two.objects[copy]?.parentID, twin.id)
        XCTAssertEqual(two.hair(on: hero), [hair])
        XCTAssertEqual(two.worldMatrix(objectID: copy), two.worldMatrix(objectID: twin.id))
        let gone = try run(.deleteObjects(objectIDs: [twin.id], keepChildren: false), two)
        XCTAssertNil(gone.objects[copy])
        XCTAssertNotNil(gone.objects[hair])
    }

    func testFitsDetailedBodies() throws {
        for detail in [CharacterBody.Detail.medium, .high] {
            var body = CharacterBody(.realistic)
            body.detail = detail
            let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
            let scene = try run(empty.characterCommand(body, name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, empty), top = try mesh(hero, scene).bounds.max.y
            let head = try scene.hairHead(of: hero), back = head.place.inverse
            for cut in [HairStyle.Cut.short, .bob, .long, .bun] {
                let made = try scene.hairCommand(HairStyle(cut), on: hero), next = try run(made.command, scene), locks = try mesh(made.objectID, next)
                XCTAssertTrue(locks.validate().isValid, "\(cut) on \(detail)")
                XCTAssertLessThan(made.triangles, 2_700, "\(cut) on \(detail)")
                XCTAssertGreaterThan(locks.bounds.max.y, top, "covers the crown: \(cut) on \(detail)")
                let lowest = locks.vertices.map { back.transformPoint(SIMD3<Double>(pgVec3d: $0.position)) }.filter { abs($0.x) < 0.2 && $0.z > 0.3 && $0.y > -0.5 }.map(\.y).min() ?? 1
                // Long hair may lie on the chest, below the face.
                XCTAssertGreaterThan(lowest, head.brow - 0.05, "keeps the eyes free: \(cut) on \(detail)")
            }
        }
    }

    func testChangesInPlaceAndTheColorReachesTheScalp() throws {
        let (scene, hero, hair) = try dressed(HairStyle(.short)), meshID = scene.objects[hair]?.kind.meshData?.meshID
        XCTAssertEqual(scene.objects[hair]?.name, "Hero Hair")
        let count = scene.materials.count
        var style = HairStyle.changing(scene.objects[hair]?.hair, to: .ponytail)
        style.color = [0.5, 0.2, 0.1]
        let next = try run(scene.hairCommand(style, on: hero, replacing: hair).command, scene)
        XCTAssertEqual(next.objects.count, scene.objects.count)
        XCTAssertEqual(next.objects[hair]?.kind.meshData?.meshID, meshID)
        XCTAssertEqual(next.objects[hair]?.hair, style)
        XCTAssertEqual(next.materials.count, count + 1, "only the tie is new")
        XCTAssertEqual(next.materials.values.first { $0.name == "Hero Hair" }?.baseColorFactor, [0.5, 0.2, 0.1, 1])
        XCTAssertEqual(next.hairColor(of: hero), [0.5, 0.2, 0.1])
        // Same settings, same hair.
        XCTAssertEqual(try mesh(hair, next).contentHashHex, try mesh(hair, try run(next.hairCommand(style, on: hero, replacing: hair).command, next)).contentHashHex)
    }

    func testCardsHaveOnePictureAndCutouts() throws {
        var (scene, hero, hair) = try dressed(HairStyle(.bob, finish: .cards))
        let slot = try XCTUnwrap(scene.objects[hair]?.kind.meshData?.materialSlots.first ?? nil), material = try XCTUnwrap(scene.materials[slot])
        guard case .mask = material.alphaMode else { return XCTFail("cards need cutouts") }
        XCTAssertTrue(material.doubleSided)
        XCTAssertNotNil(material.baseColorTexture.flatMap { scene.images[$0.imageID] })
        XCTAssertLessThan(try mesh(hair, scene).cornerCount - 2 * mesh(hair, scene).faceCount, 6_000)
        let second = ObjectID()
        scene = try run(scene.characterCommand(CharacterBody(.tall), name: "Friend", objectID: second, at: [3, 0, 0], moves: .init(moves: [])).command, scene)
        scene = try run(scene.hairCommand(HairStyle(.long, finish: .cards), on: second).command, scene)
        XCTAssertEqual(scene.images.count, 1, "both share the picture")
        // Back to solid locks takes the painted material again.
        var style = try XCTUnwrap(scene.objects[hair]?.hair)
        style.finish = .locks
        scene = try run(scene.hairCommand(style, on: hero, replacing: hair).command, scene)
        XCTAssertNil(scene.objects[hair]?.kind.meshData?.materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0] }?.baseColorTexture)
    }

    func testStrandsGrowOnTheScalpAndGoAwayWithTheFinish() throws {
        let (scene, hero, hair) = try dressed(HairStyle(.swept, finish: .strands)), groom = try XCTUnwrap(scene.grooms[hair])
        XCTAssertGreaterThan(groom.guides.count, 200)
        let strands = try groom.deformed(on: mesh(hair, scene)), top = try mesh(hero, scene).bounds.max.y
        XCTAssertTrue(strands.allSatisfy { $0.points.allSatisfy { $0.y < top + 0.25 && $0.y > 0.8 } })
        var style = try XCTUnwrap(scene.objects[hair]?.hair)
        style.finish = .locks
        XCTAssertNil(try run(scene.hairCommand(style, on: hero, replacing: hair).command, scene).grooms[hair])
    }

    func testTheWorstSettingsStillMakeAMesh() throws {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let scene = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [])).command, empty), head = try scene.hairHead(of: hero)
        for cut in HairStyle.Cut.allCases {
            for finish in HairStyle.Finish.allCases {
                for (length, volume, curl, mess, density) in [(0.3, 0.3, 0.0, 0.0, 0.3), (3, 2.5, 1, 1, 4), (3, 0.3, 1, 0, 1), (0.3, 2.5, 0, 1, 1)] {
                    for seed in [1, 2, 3] as [UInt64] {
                        let style = HairStyle(cut, finish: finish, length: length, volume: volume, part: -1, curl: curl, mess: mess, density: density, seed: seed)
                        XCTAssertNoThrow(try style.make(on: head), "\(style)")
                    }
                }
            }
        }
        XCTAssertThrowsError(try HairStyle(.short, length: 9).make(on: head))
        XCTAssertThrowsError(try scene.hairCommand(HairStyle(), on: ObjectID()))
    }

    func testCopiesKeepTheirSettings() throws {
        let (scene, _, hair) = try dressed(HairStyle(.bun)), copied = try run(.duplicateObjects(objectIDs: [hair], linked: false), scene)
        XCTAssertEqual(copied.objects.values.filter { $0.hair?.cut == .bun }.count, 2)
        XCTAssertNotEqual(scene.semanticHash(), try run(.setHairStyle(objectID: hair, nil), scene).semanticHash())
        XCTAssertThrowsError(try run(.setHairStyle(objectID: hair, HairStyle(.bun, volume: 40)), scene))
    }

    /// Weights can end so that two parts of a head meet in one point only. It is a head all the same.
    func testAHeadWhosePartsTouchInOnePointIsMeasured() throws {
        let ball = MeshHandle.uvSphere(radius: 0.1, segments: 16, rings: 10), all = ball.corners
        let faces = ball.faces.map { f in all[Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount)].map(\.vertexID) }
        // Around one point, two faces across from each other go, by the corner that only they have there.
        let place = Dictionary(uniqueKeysWithValues: ball.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        let point = try XCTUnwrap(place.filter { abs($0.value.y) < 0.05 }.max { ($0.value.x, $0.key) < ($1.value.x, $1.key) }?.key), around = faces.filter { $0.contains(point) }
        XCTAssertEqual(around.map(\.count), [4, 4, 4, 4])
        let first = around[0], across = try XCTUnwrap(around.first { Set($0).intersection(first) == [point] })
        let gone = Set([first, across].map { $0[($0.firstIndex(of: point)! + 2) % 4] })
        // Without the other pieces of the head, the point alone holds the two halves together.
        let kept = faces.filter { gone.isDisjoint(with: $0) }, order = Array(place.keys).sorted()
        let used = Set(kept.joined()), own = order.filter(used.contains), into = Dictionary(uniqueKeysWithValues: own.enumerated().map { ($1, UInt32($0)) })
        if case .success = MeshHandle.buildFromRaw(positions: own.map { place[$0]! }, faceCornerCounts: kept.map { UInt32($0.count) }, faceVertexIndices: kept.joined().map { into[$0]! }) { XCTFail("This shape no longer touches in one point.") }
        let whole = try HairHead(ball, isHead: { _ in true }, side: [1, 0, 0], up: [0, 1, 0], forward: [0, 0, 1])
        let pinched = try HairHead(ball, isHead: { !gone.contains($0) }, side: [1, 0, 0], up: [0, 1, 0], forward: [0, 0, 1])
        XCTAssertEqual(simd_length(pinched.place.columns.1), simd_length(whole.place.columns.1), accuracy: 1e-9)
        XCTAssertNoThrow(try HairStyle().make(on: pinched, meshID: MeshID()))
    }
}
