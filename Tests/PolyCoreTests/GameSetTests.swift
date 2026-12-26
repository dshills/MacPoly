import XCTest
import simd
@testable import PolyCore

/// Matching sets of game assets: the pieces, the sentence, a set in a project, another look and the check.
final class GameSetTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }
    private func set(_ text: String, _ look: GameSetLook = .storybook, in scene: DocumentSnapshot = .makeEmpty()) throws -> (scene: DocumentSnapshot, made: MadeGameSet) {
        let brief = GameSetBrief(text), made = try scene.gameSetCommand(brief, style: GameSetStyle(look, in: brief.theme))
        return (try run(made.command, scene), made)
    }

    func testEveryPieceIsClosedAndWithinItsBudgetInEveryLook() throws {
        for look in GameSetLook.allCases { for piece in GameSetPiece.allCases { for snow in [false, true] {
            let form = piece.form(look.shape, seed: 3, snow: snow), mesh = try form.mesh(), name = "\(look.title) \(piece.title)\(snow ? " in snow" : "")"
            var sides = [UInt64: Int]()
            for corner in mesh.corners { sides[corner.edgeID, default: 0] += 1 }
            XCTAssertTrue(sides.values.allSatisfy { $0 == 2 }, "\(name) has open edges")
            XCTAssertGreaterThan(mesh.signedVolume, 0, name)
            XCTAssertEqual(mesh.bounds.min.y, 0, accuracy: 0.03, "\(name) does not stand on the ground")
            XCTAssertLessThanOrEqual(form.triangles, GameSetStyle(look, in: .forest).triangles(size: form.size.max()), name)
        } } }
    }

    func testExtremeSeedsGiveRepeatablePieces() throws {
        let brief = GameSetBrief("forest"), style = GameSetStyle(.storybook, in: brief.theme)
        for seed in [Int.max, Int.min] {
            let scene = DocumentSnapshot.makeEmpty()
            let made = try scene.gameSetCommand(brief, style: style, seed: seed)
            let done = try run(made.command, scene)
            for (offset, id) in made.objectIDs.enumerated() {
                let member = try XCTUnwrap(done.objects[id]?.gameSet)
                XCTAssertEqual(member.seed, seed &+ offset)
                let expected = member.piece.form(style.shape, seed: seed &+ offset)
                XCTAssertEqual(member.form().points, expected.points)
            }
        }
    }

    func testTheSentenceDecides() {
        XCTAssertEqual(GameSetBrief("A cozy pirate island").theme, .pirate)
        XCTAssertEqual(GameSetBrief("a lonely Space Station").theme, .space)
        XCTAssertEqual(GameSetBrief("an underwater city").theme, .sea)
        XCTAssertEqual(GameSetBrief("snowy mountains").theme, .snow)
        let named = GameSetBrief("a haunted forest with barrels and a treasure chest")
        XCTAssertTrue(named.pieces.contains(.barrel) && named.pieces.contains(.chest), "\(named.pieces)")
        XCTAssertGreaterThanOrEqual(named.pieces.count, 5)
        XCTAssertEqual(GameSetBrief("qwertz").words, [])
        XCTAssertEqual(GameSetBrief("qwertz").pieces.count, 5)
        XCTAssertEqual(GameSetBrief("a farm", theme: .desert, pieces: [.rock]).pieces, [.rock])
        XCTAssertEqual(GameSetBrief("a farm", theme: .desert).theme, .desert)
    }

    func testASetSharesItsColorsAndIsReadyForAGame() throws {
        let start = DocumentSnapshot.makeEmpty(), (scene, made) = try set("a cozy pirate island", in: start)
        XCTAssertEqual(scene.gameSetPieces, made.objectIDs)
        XCTAssertEqual(made.objectIDs.count, 5)
        let homes = Set(made.objectIDs.compactMap { scene.objects[$0]?.collectionID })
        XCTAssertEqual(homes.count, 1)
        XCTAssertNotEqual(homes.first, scene.rootCollectionID)
        XCTAssertEqual(scene.palette?.looks.map(\.name).sorted(), GameSetLook.allCases.map(\.title).sorted())
        for id in made.objectIDs {
            let object = try XCTUnwrap(scene.objects[id])
            XCTAssertEqual(object.gameAsset?.collisions.count, 1)
            for material in object.kind.meshData?.materialSlots ?? [] { XCTAssertNotNil(scene.palette?.slot(of: try XCTUnwrap(material)), object.name) }
        }
        XCTAssertLessThanOrEqual(scene.materials.count, GameSetPart.allCases.count)
        for fit in try scene.gameSetFit() { XCTAssertEqual(fit.problems, [], fit.name) }
        // Nothing overlaps on the ground.
        let boxes = made.objectIDs.map { id in (scene.objects[id]!.transform.translation, scene.meshes[scene.objects[id]!.kind.meshData!.meshID]!.bounds) }
        for i in boxes.indices { for j in boxes.indices where j > i {
            let a = boxes[i], b = boxes[j], apart = simd_abs(a.0 - b.0), room = ((a.1.max - a.1.min) + (b.1.max - b.1.min)) / 2
            XCTAssertTrue(apart.x > room.x * 0.8 || apart.z > room.z * 0.8, "pieces \(i) and \(j) stand in each other")
        } }
    }

    func testAnotherLookChangesEverythingButWorkDoneByHand() throws {
        var (scene, made) = try set("a forest")
        let first = made.objectIDs[0], second = made.objectIDs[1]
        // One piece is moved, another gets a different shape.
        var place = scene.objects[first]!.transform
        place.translation.x += 7
        scene = try run(.setTransform(objectID: first, transform: place), scene)
        let old = scene.meshes[scene.objects[second]!.kind.meshData!.meshID]!
        let pushed = try GameSetForm.pushed(old)
        scene.meshes[pushed.meshID] = pushed
        guard case .mesh(var data) = scene.objects[second]!.kind else { return XCTFail() }
        data.meshID = pushed.meshID
        scene.objects[second]!.kind = .mesh(data)

        let styled = try scene.gameSetLookCommand(GameSetStyle(.tale, in: .forest)), next = try run(styled.command, scene)
        XCTAssertEqual(next.objects[first]?.transform.translation, place.translation)
        XCTAssertNotEqual(next.objects[first]?.kind.meshData?.meshID, scene.objects[first]?.kind.meshData?.meshID)
        XCTAssertEqual(next.objects[second]?.kind.meshData?.meshID, pushed.meshID)
        XCTAssertTrue(styled.notes.contains { $0.contains(scene.objects[second]!.name) }, "\(styled.notes)")
        XCTAssertEqual(next.gameSetStyle?.name, "Old Tale")
        XCTAssertEqual(next.materials.count, scene.materials.count)
        let leaves = try XCTUnwrap(next.gameSetMaterials[.leaves])
        XCTAssertNotEqual(next.materials[leaves]?.baseColorFactor, scene.materials[leaves]?.baseColorFactor)
        XCTAssertNotNil(next.objects[made.objectIDs[2]]?.gameAsset)
        // And back again.
        let back = try run(try next.gameSetLookCommand(GameSetStyle(.storybook, in: .forest)).command, next)
        XCTAssertEqual(back.materials[leaves]?.baseColorFactor, scene.materials[leaves]?.baseColorFactor)
    }

    func testAnIslandWithSeaAndSky() throws {
        for look in GameSetLook.allCases {
            let brief = GameSetBrief("a cozy pirate island with barrels"), empty = DocumentSnapshot.makeEmpty()
            let made = try empty.gameSetCommand(brief, style: GameSetStyle(look, in: brief.theme), onIsland: true), scene = try run(made.command, empty)
            let island = scene.collections.values.first { $0.name == "Game Set Island" }
            XCTAssertEqual(Set(island?.objectIDs.compactMap { scene.objects[$0]?.name } ?? []), ["Ground", "Sea", "Foam", "Set Camera"])
            XCTAssertNotNil(scene.environment.sunSky)
            XCTAssertNotNil(scene.renderSettings.activeCameraID)
            // Only the pieces belong to the set, and the check looks at nothing else.
            XCTAssertEqual(scene.gameSetPieces.count, brief.pieces.count)
            let fit = try scene.gameSetFit()
            XCTAssertEqual(fit.count, brief.pieces.count)
            XCTAssertTrue(fit.allSatisfy { $0.problems.isEmpty }, "\(look): \(fit.flatMap(\.problems))")

            // Every piece is whole in a picture of 16 to 9.
            let camera = try XCTUnwrap(scene.renderSettings.activeCameraID.flatMap { scene.objects[$0] }).transform.matrix.inverse
            for id in scene.gameSetPieces {
                guard let object = scene.objects[id], let form = object.gameSet?.form() else { continue }
                for point in form.points {
                    let at = object.transform.translation + point, seen = camera * SIMD4(at.x, at.y, at.z, 1)
                    XCTAssertLessThan(abs(seen.x / seen.z), 0.36, "\(look): \(object.name) is cut off at the side")
                    XCTAssertLessThan(abs(seen.y / seen.z), 0.2025, "\(look): \(object.name) is cut off above or below")
                }
            }

            // Neither the barrel nor the signpost stands in front of the palm's trunk, as the camera sees it.
            let palm = try XCTUnwrap(scene.gameSetPieces.compactMap { scene.objects[$0] }.first { $0.gameSet?.piece == .palm })
            func span(_ object: SceneObject, below height: Double) throws -> ClosedRange<Double> {
                let form = try XCTUnwrap(object.gameSet?.form()), at = object.transform.translation
                let x = form.points.filter { $0.y < height }.map { at.x + $0.x - 0.42 * at.z }
                return try XCTUnwrap(x.min())...XCTUnwrap(x.max())
            }
            let trunk = try span(palm, below: 0.9), wide = trunk.upperBound - trunk.lowerBound
            for id in scene.gameSetPieces {
                guard let object = scene.objects[id], object.transform.translation.z > 0, let form = object.gameSet?.form(), form.size.y > 0.6 else { continue }
                let other = try span(object, below: 9), hidden = min(trunk.upperBound, other.upperBound) - max(trunk.lowerBound, other.lowerBound)
                XCTAssertLessThan(hidden, wide * 0.25, "\(look): \(object.name) hides the palm")
                for next in scene.gameSetPieces where next != id {
                    guard let neighbor = scene.objects[next], neighbor.transform.translation.z > 0 else { continue }
                    let there = try span(neighbor, below: 9)
                    XCTAssertLessThan(min(there.upperBound, other.upperBound) - max(there.lowerBound, other.lowerBound), 0.12, "\(look): \(object.name) covers \(neighbor.name)")
                }
            }
        }
        // A forest has ground and a camera, and keeps the light it had.
        let brief = GameSetBrief("a forest"), empty = DocumentSnapshot.makeEmpty()
        let scene = try run(empty.gameSetCommand(brief, style: GameSetStyle(.clean, in: .forest), onIsland: true).command, empty)
        XCTAssertNil(scene.environment.sunSky)
        XCTAssertFalse(scene.objects.values.contains { $0.name == "Sea" })
    }

    func testMorePiecesJoinTheSet() throws {
        let (scene, made) = try set("a castle")
        let more = try scene.gameSetCommand(GameSetBrief("", theme: .castle, pieces: [.crate, .barrel]), style: try XCTUnwrap(scene.gameSetStyle), seed: 9)
        let next = try run(more.command, scene)
        XCTAssertEqual(next.gameSetPieces, made.objectIDs + more.objectIDs)
        XCTAssertEqual(Set(next.gameSetPieces.compactMap { next.objects[$0]?.collectionID }).count, 1)
        XCTAssertEqual(next.collections.count, scene.collections.count)
        for id in made.objectIDs { XCTAssertEqual(next.objects[id]?.kind.meshData?.meshID == nil, false) }
        for fit in try next.gameSetFit() { XCTAssertEqual(fit.problems, [], fit.name) }
    }

    func testTheCheckNamesWhatDoesNotFit() throws {
        var (scene, _) = try set("a forest")
        let home = try XCTUnwrap(scene.objects[scene.gameSetPieces[0]]?.collectionID)
        let paint = MaterialResource(name: "Hot Pink"), ball = MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32), box = MeshHandle.cube(size: [1, 1, 1])
        scene.materials[paint.id] = paint
        var ids = [ObjectID]()
        for (name, mesh) in [("Ball", ball), ("Box", box)] {
            scene.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: name, collectionID: home, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [paint.id])))
            scene.objects[object.id] = object; scene.objectOrder.append(object.id); scene.collections[home]?.objectIDs.append(object.id)
            ids.append(object.id)
        }
        let fits = try scene.gameSetFit(), ballFit = try XCTUnwrap(fits.first { $0.objectID == ids[0] }), boxFit = try XCTUnwrap(fits.first { $0.objectID == ids[1] })
        XCTAssertTrue(ballFit.problems.contains { $0.contains("Hot Pink") })
        XCTAssertTrue(ballFit.problems.contains { $0.contains("triangles") })
        XCTAssertTrue(ballFit.problems.contains { $0.contains("pivot") })
        XCTAssertTrue(boxFit.problems.contains { $0.contains("Bevel") }, "\(boxFit.problems)")
        XCTAssertEqual(fits.filter { !$0.problems.isEmpty }.count, 2)
    }

    func testAStyleOfItsOwnAndWrongOnes() throws {
        var style = GameSetStyle(.clean, in: .space)
        style.name = "Neon Noir"
        style.paints[.accent] = .init(color: [0.9, 0.05, 0.6])
        let start = DocumentSnapshot.makeEmpty(), scene = try run(start.gameSetCommand(GameSetBrief("a space station"), style: style).command, start)
        XCTAssertEqual(scene.gameSetStyle?.name, "Neon Noir")
        XCTAssertEqual(scene.palette?.looks.count, 4)
        XCTAssertEqual(scene.palette?.activeLook.name, "Neon Noir")
        if let accent = scene.gameSetMaterials[.accent] { XCTAssertEqual(scene.materials[accent]?.baseColorFactor.x ?? 0, 0.9, accuracy: 1e-6) } else { XCTFail("no accent") }
        style.shape.chunk = 9
        XCTAssertThrowsError(try DocumentSnapshot.makeEmpty().gameSetCommand(GameSetBrief("space"), style: style))
        XCTAssertThrowsError(try DocumentSnapshot.makeEmpty().gameSetFit())
        XCTAssertThrowsError(try DocumentSnapshot.makeEmpty().gameSetLookCommand(GameSetStyle(.tale, in: .sea)))
    }
}

private extension GameSetForm {
    /// The same mesh with one point moved, as if by hand.
    static func pushed(_ mesh: MeshHandle) throws -> MeshHandle {
        var points = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        let order = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, UInt32($0)) }), corners = mesh.corners
        points[0].y += 0.1
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: mesh.faces.map(\.cornerCount), faceVertexIndices: corners.map { order[$0.vertexID]! },
                                           faceMaterialSlots: mesh.faces.map(\.materialSlot)).get().mesh
    }
}
