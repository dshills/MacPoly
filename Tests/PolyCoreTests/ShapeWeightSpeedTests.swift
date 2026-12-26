import XCTest
import simd
@testable import PolyCore

final class ShapeWeightSpeedTests: XCTestCase {
    /// A detailed figure with small loose parts sewn on, such as buttons and a bow.
    static func figure(faces wanted: Int, buttons: Int) throws -> (mesh: MeshHandle, rig: SkeletonResource, body: Int, spots: [(point: Int, first: Int, count: Int)]) {
        let hero = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        let scene = try DocumentReducer.apply(command: empty.characterCommand(CharacterBody(.hero, detail: .high), name: "Hero", objectID: hero, moves: .init(moves: [])).command, to: empty, selection: .init()).get().snapshot
        let data = try XCTUnwrap(scene.objects[hero]?.kind.meshData), rig = try XCTUnwrap(data.skinBinding.flatMap { scene.skeletons[$0.skeletonID] })
        var mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }, counts = [UInt32](), corners = [UInt32]()
        func split() {
            // Every face into quads around its middle.
            var edges = [SIMD2<UInt32>: UInt32](), nextCounts = [UInt32](), next = [UInt32](), at = 0
            func middle(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let key = SIMD2(min(a, b), max(a, b))
                if let known = edges[key] { return known }
                points.append((points[Int(a)] + points[Int(b)]) / 2)
                edges[key] = UInt32(points.count - 1)
                return UInt32(points.count - 1)
            }
            for count in counts {
                let ring = Array(corners[at..<at + Int(count)])
                at += Int(count)
                points.append(ring.reduce(.zero) { $0 + points[Int($1)] } / Double(count))
                let center = UInt32(points.count - 1)
                for k in ring.indices {
                    nextCounts.append(4)
                    next += [ring[k], middle(ring[k], ring[(k + 1) % ring.count]), center, middle(ring[(k + ring.count - 1) % ring.count], ring[k])]
                }
            }
            (counts, corners) = (nextCounts, next)
        }
        let numbers = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, UInt32($0)) }), all = mesh.corners
        for face in mesh.faces {
            counts.append(face.cornerCount)
            corners += all[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map { numbers[$0.vertexID]! }
        }
        while counts.count * 2 < wanted { split() }
        let body = points.count, index = try mesh.makeSurfaceIndex().get()
        var spots = [(point: Int, first: Int, count: Int)]()
        for b in 0..<buttons {
            // An open sheet a little above the skin.
            let on = b * (body / max(buttons, 1)), p = points[on]
            guard let hit = index.nearest(to: p) else { continue }
            let out = simd_normalize(hit.normal), side = simd_normalize(simd_cross(abs(out.y) < 0.9 ? [0, 1, 0] : [1, 0, 0], out)), up = simd_cross(out, side), first = UInt32(points.count)
            for j in 0..<4 { for i in 0..<4 { points.append(p + out * 0.006 + side * (Double(i) - 1.5) * 0.004 + up * (Double(j) - 1.5) * 0.004) } }
            for j in 0..<3 as Range<UInt32> { for i in 0..<3 as Range<UInt32> { let a = first + j * 4 + i; counts.append(4); corners += [a, a + 1, a + 5, a + 4] } }
            spots.append((on, Int(first), 16))
        }
        mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: counts, faceVertexIndices: corners).get().mesh
        return (mesh, rig, body, spots)
    }

    func testALargeMeshOfManyPartsTakesSeconds() throws {
        let (mesh, rig, _, spots) = try Self.figure(faces: 60_000, buttons: 60), start = Date()
        let result = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig), seconds = Date().timeIntervalSince(start)
        print("HEAT \(mesh.faceCount) faces, \(mesh.vertexCount) points, \(rig.joints.count) bones: \(String(format: "%.1f", seconds)) s, hidden \(result.hiddenParts), unsolved \(result.unsolvedVertexIDs.count)")
        XCTAssertEqual(result.unsolvedVertexIDs, [])
        // It took two minutes before the equations were factored. Even a busy computer needs only a few seconds now.
        XCTAssertLessThan(seconds, 45)
        // Every loose part goes where the skin below it goes, all of it alike.
        let vertices = Array(mesh.vertices), weights = result.binding.vertexWeights
        func shares(_ i: Int) throws -> [UInt16: Float] {
            let one = try XCTUnwrap(weights[vertices[i].id])
            return (0..<4).reduce(into: [:]) { if one.weights[$1] > 0 { $0[one.jointIndices[$1], default: 0] += one.weights[$1] } }
        }
        var worst: Float = 0, checked = 0
        for spot in spots {
            let skin = try shares(spot.point), part = try shares(spot.first)
            for i in 1..<spot.count { XCTAssertEqual(try shares(spot.first + i), part) }
            // Between two fingers or between the thighs, the skin on the other side can be closer.
            let at = vertices[spot.point].position
            if abs(at.x) < 0.01 || skin.keys.contains(where: { rig.joints[Int($0)].name.contains("Finger") || rig.joints[Int($0)].name.contains("Thumb") }) { continue }
            checked += 1
            worst = max(worst, Set(skin.keys).union(part.keys).reduce(0) { $0 + abs((skin[$1] ?? 0) - (part[$1] ?? 0)) } / 2)
        }
        XCTAssertGreaterThan(checked, 30)
        print("HEAT largest difference between a loose part and the skin below it: \(worst)")
        XCTAssertLessThan(worst, 0.15)
    }

    private func block(_ low: SIMD3<Double>, _ high: SIMD3<Double>, _ base: UInt32) -> (points: [SIMD3<Double>], faces: [UInt32]) {
        let points = (0..<8).map { k in SIMD3(k & 1 == 0 ? low.x : high.x, k & 2 == 0 ? low.y : high.y, k & 4 == 0 ? low.z : high.z) }
        return (points, [0, 2, 3, 1, 4, 5, 7, 6, 0, 1, 5, 4, 2, 6, 7, 3, 0, 4, 6, 2, 1, 3, 7, 5].map { $0 + base })
    }

    func testPatchFollowsTheSurfaceBehindItEvenInsideANeighbor() throws {
        // The sheet faces up from the lower block. Its front is 5 mm inside the upper block.
        let lower = block([-0.15, 0, -0.15], [0.15, 0.98, 0.15], 0), upper = block([-0.15, 1.02, -0.15], [0.15, 2, 0.15], 8)
        let patch: [SIMD3<Double>] = [[0.05, 1.025, -0.03], [0.05, 1.025, 0.03], [0.11, 1.025, 0.03], [0.11, 1.025, -0.03]]
        let mesh = try MeshHandle.buildFromRaw(positions: lower.points + upper.points + patch,
                                                faceCornerCounts: .init(repeating: 4, count: 13),
                                                faceVertexIndices: lower.faces + upper.faces + [16, 17, 18, 19]).get().mesh
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.joints.removeLast()
        for sign in [1.0, -1.0] {
            let matrix = Transform(scale: [sign, 1, 1]).matrix
            let result = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: matrix, skeleton: rig)
            XCTAssertEqual(result.hiddenParts, 1)
            for vertex in mesh.vertices.suffix(4) {
                XCTAssertGreaterThan(result.binding.weight(forVertexID: vertex.id, jointIndex: 0), 0.9)
            }
        }
    }

    func testAPartWithItsOwnBoneKeepsIt() throws {
        // Two separate blocks, one above the other, with a bone in each. The small one follows its own bone, not the large one below.
        let large = block([-0.3, 0, -0.3], [0.3, 0.98, 0.3], 0), small = block([-0.1, 1.02, -0.1], [0.1, 1.3, 0.1], 8)
        let mesh = try MeshHandle.buildFromRaw(positions: large.points + small.points, faceCornerCounts: .init(repeating: 4, count: 12), faceVertexIndices: large.faces + small.faces).get().mesh
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.joints.removeLast()
        let result = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        for vertex in mesh.vertices { XCTAssertGreaterThan(result.binding.weight(forVertexID: vertex.id, jointIndex: vertex.position.y > 1 ? 1 : 0), 0.9) }
    }
}
