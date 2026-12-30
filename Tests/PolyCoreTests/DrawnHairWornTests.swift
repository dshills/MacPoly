import XCTest
import simd
@testable import PolyCore
import PolyAutomation

/// Drawn hair with a hat and clothes.
final class DrawnHairWornTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func figure(_ cut: LayeredCut, _ detail: CharacterBody.Detail = .medium) throws -> (scene: DocumentSnapshot, hero: ObjectID, hair: ObjectID) {
        let hero = ObjectID()
        var scene = DocumentSnapshot.makeEmpty()
        scene = try run(scene.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, scene)
        let made = try scene.drawnHairCommand(cut, on: hero)
        return (try run(made.command, scene), hero, made.objectID)
    }

    private func mesh(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> MeshHandle { try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }) }

    private func hidden(_ id: ObjectID, _ scene: DocumentSnapshot) -> Set<UInt64> { scene.objects[id]?.kind.meshData?.coveredPoints ?? [] }

    /// The least distance from the cloth to the middle of a braid below the chin, in heights of the head. Below zero it runs inside.
    private func gap(_ line: [SIMD3<Double>], over head: HairHead) -> Double {
        let curve = HairCurve(line), size = simd_length(head.place.transformDirection([0, 1, 0]))
        return (0...60).map { curve.at(Double($0) / 60) }.filter { $0.y < -0.5 }.flatMap { p in
            let at = head.place.transformPoint(p)
            // Where a piece has ended, its hem far away does not count.
            return head.clothes.compactMap { cloth in cloth.nearest(to: at).flatMap { simd_distance(at, $0.point) < 0.3 * size ? simd_dot(at - $0.point, simd_normalize($0.normal)) / size : nil } }
        }.min() ?? .infinity
    }

    func testBraidsLieOnTheJacketAndTheirBonesGoAlong() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (bare, hero, hair) = try figure(.twinBraids, detail), rig = try XCTUnwrap(bare.objects[hero]?.kind.meshData?.skinBinding?.skeletonID)
            let dressed = try run(bare.dressCommand([Garment(.shirt), Garment(.jacket)], on: hero).command, bare)
            let head = try dressed.dressedHead(of: hero), braid = try XCTUnwrap(dressed.objects[hair]?.hair?.layers?.first { $0.kind == .braid })
            XCTAssertEqual(head.clothes.count, 2)
            let before = gap(braid.laid[0], over: head), after = gap(head.laying(braid.laid[0], braid), over: head)
            print("braid over cloth \(detail): \(before) before, \(after) after")
            XCTAssertLessThan(before, 0.02, "without this there is nothing to test")
            XCTAssertGreaterThan(after, braid.thickness * 0.7)
            XCTAssertNotEqual(try mesh(hair, dressed).contentHashHex, try mesh(hair, bare).contentHashHex)
            XCTAssertTrue(try mesh(hair, dressed).validate().isValid)
            let old = try XCTUnwrap(bare.hangingHair(on: rig)), new = try XCTUnwrap(dressed.hangingHair(on: rig))
            XCTAssertEqual(old.chains.map { $0.bones.map(\.id) }, new.chains.map { $0.bones.map(\.id) }, "the same bones")
            XCTAssertNotEqual(old.chains.map(\.points), new.chains.map(\.points), "which lie on the jacket now")
            let off = try run(dressed.dressCommand([], on: hero).command, dressed)
            XCTAssertEqual(try mesh(hair, off).contentHashHex, try mesh(hair, bare).contentHashHex, "without the jacket all is as before")
        }
    }

    /// The preview mesh used for a fit has no owner in the document. Its vertex
    /// storage must survive until the points for the entire hat have been read.
    func testPuttingAHatBackOnDrawnHairRepeatsTheFit() throws {
        let (bare, hero, hair) = try figure(.twinBraids, .lowPoly)
        let original = try mesh(hair, bare).contentHashHex
        let first = try run(bare.dressCommand([Garment(.hat)], on: hero).command, bare)
        let firstHat = try mesh(XCTUnwrap(first.garments(on: hero).first), first)
        let uncovered = try run(first.dressCommand([], on: hero).command, first)
        XCTAssertEqual(try mesh(hair, uncovered).contentHashHex, original)
        XCTAssertTrue(hidden(hair, uncovered).isEmpty)

        let again = try run(uncovered.dressCommand([Garment(.hat)], on: hero).command, uncovered)
        let secondHat = try mesh(XCTUnwrap(again.garments(on: hero).first), again)
        XCTAssertTrue(secondHat.validate().isValid)
        // Removing a garment retires its mesh ID. The full hash includes that ID,
        // so compare both fits with the same ID while retaining all mesh data.
        XCTAssertNotEqual(secondHat.meshID, firstHat.meshID)
        XCTAssertEqual(secondHat.clone(withNewID: firstHat.meshID).contentHashHex, firstHat.contentHashHex)
        XCTAssertFalse(hidden(hair, first).isEmpty)
        XCTAssertEqual(hidden(hair, again), hidden(hair, first))
        XCTAssertEqual(try mesh(hair, again).contentHashHex, try mesh(hair, first).contentHashHex)
    }

    func testNoDrawnHairComesThroughAHat() throws {
        for cut in LayeredCut.allCases {
            let (bare, hero, hair) = try figure(cut), dressed = try run(bare.dressCommand([Garment(.hat)], on: hero).command, bare)
            let head = try dressed.hairHead(of: hero), line = HatLine(head), back = head.place.inverse
            let hat = try mesh(XCTUnwrap(dressed.garments(on: hero).first), dressed).makeSurfaceIndex().get(), locks = try mesh(hair, dressed), gone = hidden(hair, dressed)
            XCTAssertFalse(gone.isEmpty, "\(cut)")
            var above = 0, outside = 0
            for vertex in locks.vertices where !gone.contains(vertex.id) {
                let p = SIMD3<Double>(pgVec3d: vertex.position), own = back.transformPoint(p)
                guard line.rise(own) > 0.03 else { continue }
                above += 1
                // From inside the crown, every way out meets the hat.
                let flat = simd_normalize(SIMD3(own.x, 0, own.z)), out = simd_normalize(head.place.transformDirection(simd_normalize(flat - line.up * simd_dot(flat, line.up))))
                if hat.raycast(origin: p, direction: out) == nil { outside += 1 }
            }
            print("hat over \(cut): \(gone.count) of \(locks.vertices.count) hidden, \(outside) of \(above) outside")
            XCTAssertLessThanOrEqual(Double(outside), Double(above) * 0.002, "\(cut)")
            XCTAssertTrue(locks.validate().isValid)

            // The same comes out when the hair is changed under the hat, and all of it is back without one.
            let again = try run(dressed.hairCommand(XCTUnwrap(dressed.objects[hair]?.hair), on: hero, replacing: hair).command, dressed)
            XCTAssertEqual(try mesh(hair, again).contentHashHex, locks.contentHashHex, "\(cut)")
            XCTAssertEqual(hidden(hair, again), gone, "\(cut)")
            let off = try run(dressed.dressCommand([], on: hero).command, dressed)
            XCTAssertEqual(try mesh(hair, off).contentHashHex, try mesh(hair, bare).contentHashHex, "\(cut)")
            XCTAssertTrue(hidden(hair, off).isEmpty, "\(cut)")
        }
    }

    func testDrawnHairShapedByHandStaysUnderClothes() throws {
        var (scene, hero, hair) = try figure(.twinBraids, .lowPoly)
        let old = try mesh(hair, scene), corners = old.corners, numbers = Dictionary(uniqueKeysWithValues: old.vertices.enumerated().map { ($1.id, UInt32($0)) })
        var points = old.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        points[points.count - 1].y += 0.01
        let shaped = try MeshHandle.buildFromRaw(id: old.meshID, positions: points, faceCornerCounts: old.faces.map(\.cornerCount), faceVertexIndices: corners.map { numbers[$0.vertexID]! }).get().mesh
        scene = try run(.replaceMesh(meshID: old.meshID, newMesh: shaped, label: "Shape"), scene)
        let next = try run(scene.dressCommand([Garment(.jacket)], on: hero).command, scene)
        XCTAssertEqual(try mesh(hair, next).contentHashHex, shaped.contentHashHex)
    }
}
