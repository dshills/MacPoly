import XCTest
import simd
@testable import PolyCore
import PolyAutomation

final class HairOnClothesTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func figure(_ detail: CharacterBody.Detail, _ style: HairStyle) throws -> (scene: DocumentSnapshot, hero: ObjectID, hair: ObjectID) {
        let hero = ObjectID()
        var scene = DocumentSnapshot.makeEmpty()
        scene = try run(scene.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, scene)
        let made = try scene.hairCommand(style, on: hero)
        return (try run(made.command, scene), hero, made.objectID)
    }

    private func mesh(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> MeshHandle { try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }) }

    /// Of the hair below the chin, how much lies inside the clothes, measured on the faces. The head is 1 tall.
    private func sunk(_ hair: ObjectID, on hero: ObjectID, _ scene: DocumentSnapshot, clothes: [ObjectID]) throws -> Double {
        let head = try scene.hairHead(of: hero), back = head.place.inverse, size = simd_length(head.place.transformDirection([0, 1, 0]))
        let cloths = try clothes.map { try mesh($0, scene).makeSurfaceIndex().get() }, locks = try mesh(hair, scene), corners = locks.corners
        let places = Dictionary(uniqueKeysWithValues: locks.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
        var all = 0, inside = 0
        for face in locks.faces {
            let p = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map { places[$0.vertexID]! }, middle = p.reduce(.zero, +) / Double(p.count)
            for at in p.map({ ($0 + middle) / 2 }) + [middle] where back.transformPoint(at).y < -0.4 {
                all += 1
                if cloths.contains(where: { cloth in cloth.nearest(to: at).map { simd_dot(at - $0.point, simd_normalize($0.normal)) < -0.012 * size && simd_distance(at, $0.point) < 0.3 * size } ?? false }) { inside += 1 }
            }
        }
        return all == 0 ? 0 : Double(inside) / Double(all)
    }

    /// How sharply locks bend below the chin, in degrees: the average and the sharpest twentieth.
    private func bends(_ style: HairStyle, _ head: HairHead) -> (middle: Double, sharp: Double) {
        var growth = HairGrowth(style, on: head), angles = [Double]()
        for lock in growth.locks() where lock.part != .band && lock.points.count > 3 {
            for i in 1..<(lock.points.count - 1) where lock.points[i].y < -0.4 {
                let a = simd_normalize(lock.points[i] - lock.points[i - 1]), b = simd_normalize(lock.points[i + 1] - lock.points[i])
                angles.append(acos(max(-1, min(1, simd_dot(a, b)))) * 180 / .pi)
            }
        }
        angles.sort()
        return angles.isEmpty ? (0, 0) : (angles.reduce(0, +) / Double(angles.count), angles[angles.count * 19 / 20])
    }

    func testBootsDoNotRaiseTheHairlineOrShortenTheBob() throws {
        let (bare, hero, _) = try figure(.lowPoly, HairStyle(.bob))
        let scene = try run(bare.dressCommand([Garment(.boots)], on: hero).command, bare)
        let head = try bare.hairHead(of: hero), dressed = try scene.dressedHead(of: hero)
        XCTAssertFalse(dressed.clothes.isEmpty)
        for cut in [HairStyle.Cut.long, .bob, .ponytail] {
            var before = HairGrowth(HairStyle(cut), on: head)
            var after = HairGrowth(HairStyle(cut), on: dressed)
            XCTAssertEqual(before.locks().map(\.points), after.locks().map(\.points), cut.rawValue)
        }
    }

    func testLongHairFallsSoftlyOverTheShoulders() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for cut in [HairStyle.Cut.long, .bob] {
                let (bare, hero, _) = try figure(detail, HairStyle(cut)), scene = try run(bare.dressCommand([Garment(.shirt), Garment(.jacket)], on: hero).command, bare)
                let was = bends(HairStyle(cut), try bare.hairHead(of: hero)), now = bends(HairStyle(cut), try scene.dressedHead(of: hero))
                print("BEND \(detail) \(cut) \(String(format: "%.0f / %.0f to %.0f / %.0f", was.middle, was.sharp, now.middle, now.sharp))")
                XCTAssertLessThan(now.sharp, 60, "\(cut) on \(detail)")
            }
        }
    }

    /// The roots beside a detailed face once grew at the corner of the eye.
    func testLooseHairDoesNotGrowBesideTheEyes() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (scene, hero, _) = try figure(detail, HairStyle(.bob)), head = try scene.hairHead(of: hero)
            for cut in [HairStyle.Cut.long, .bob] {
                for finish in [HairStyle.Finish.locks, .cards, .strands] {
                    var growth = HairGrowth(HairStyle(cut, finish: finish), on: head)
                    let low = growth.locks().filter { lock in lock.part == .head && abs(atan2(lock.points[0].x, lock.points[0].z)) < 60 * .pi / 180 && lock.points[0].y < head.brow }
                    XCTAssertTrue(low.isEmpty, "\(low.count) locks of \(cut) as \(finish) on \(detail) grow below the brows")
                }
            }
        }
    }

    func testLongHairLiesOnTheClothes() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for cut in [HairStyle.Cut.long, .bob, .ponytail, .braid] {
                for finish in [HairStyle.Finish.locks, .cards] {
                    let (bare, hero, hair) = try figure(detail, HairStyle(cut, finish: finish))
                    let scene = try run(bare.dressCommand([Garment(.shirt), Garment(.jacket)], on: hero).command, bare), clothes = scene.garments(on: hero)
                    let was = try sunk(hair, on: hero, { var s = scene; s.meshes[try mesh(hair, bare).meshID] = try mesh(hair, bare); return s }(), clothes: clothes), now = try sunk(hair, on: hero, scene, clothes: clothes)
                    print("SUNK \(detail) \(cut) \(finish) \(String(format: "%.3f to %.3f", was, now))")
                    XCTAssertLessThan(now, 0.05, "\(cut) as \(finish) on \(detail)")
                }
            }
        }
    }

    func testHairGoesBackWhenTheClothesComeOffAndTheOrderMakesNoDifference() throws {
        let (bare, hero, hair) = try figure(.lowPoly, HairStyle(.long)), pieces = [Garment(.shirt), Garment(.jacket)]
        let dressed = try run(bare.dressCommand(pieces, on: hero).command, bare)
        XCTAssertNotEqual(try mesh(hair, dressed).contentHashHex, try mesh(hair, bare).contentHashHex)
        let again = try run(dressed.hairCommand(XCTUnwrap(dressed.objects[hair]?.hair), on: hero, replacing: hair).command, dressed)
        XCTAssertEqual(try mesh(hair, again).contentHashHex, try mesh(hair, dressed).contentHashHex, "hair after clothes is the same as clothes after hair")
        let off = try run(dressed.dressCommand([], on: hero).command, dressed)
        XCTAssertEqual(try mesh(hair, off).contentHashHex, try mesh(hair, bare).contentHashHex)
    }

    func testHairShapedByHandStays() throws {
        var (scene, hero, hair) = try figure(.lowPoly, HairStyle(.long))
        let old = try mesh(hair, scene), corners = old.corners
        var points = old.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        points[points.count - 1].y += 0.01
        let numbers = Dictionary(uniqueKeysWithValues: old.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let shaped = try MeshHandle.buildFromRaw(id: old.meshID, positions: points, faceCornerCounts: old.faces.map(\.cornerCount), faceVertexIndices: corners.map { numbers[$0.vertexID]! }).get().mesh
        scene = try run(.replaceMesh(meshID: old.meshID, newMesh: shaped, label: "Shape"), scene)
        let next = try run(scene.dressCommand([Garment(.jacket)], on: hero).command, scene)
        XCTAssertEqual(try mesh(hair, next).contentHashHex, shaped.contentHashHex)
    }

    /// Braids with bones of their own go on following them after a change of clothes.
    func testSwingingBraidsKeepTheirBonesWhenClothesChange() throws {
        let hero = ObjectID()
        var bare = DocumentSnapshot.makeEmpty()
        bare = try run(bare.characterCommand(CharacterBody(.hero, detail: .medium), name: "Hero", objectID: hero, moves: .init(moves: [.idle])).command, bare)
        let made = try bare.drawnHairCommand(.twinBraids, on: hero), hair = made.objectID
        bare = try run(made.command, bare)
        func bones(_ scene: DocumentSnapshot) throws -> Set<Int> {
            let binding = try XCTUnwrap(scene.objects[hair]?.kind.meshData?.skinBinding)
            return binding.vertexWeights.values.reduce(into: []) { all, pull in for k in 0..<4 where pull.weights[k] > 0 { all.insert(Int(pull.jointIndices[k])) } }
        }
        let before = try bones(bare), dressed = try run(bare.dressCommand(Outfit.winter.pieces, on: hero).command, bare)
        XCTAssertGreaterThan(before.count, 3)
        XCTAssertEqual(try bones(dressed), before)
    }
}
