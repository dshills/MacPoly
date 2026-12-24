import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// A character with a triangle budget still looks and moves like itself.
final class TriangleBudgetMotionTests: XCTestCase {
    /// The ready character with four triangles for each of its own, so there is something to take away.
    private func hero() throws -> (scene: DocumentSnapshot, id: ObjectID, rig: SkeletonID) {
        let empty = DocumentSnapshot.makeEmpty(), made = try empty.characterCommand(CharacterBody(), name: "Hero", at: .zero, turn: 0, moves: .init())
        let scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData?.skinBinding != nil }), data = try XCTUnwrap(object.kind.meshData), old = try XCTUnwrap(scene.meshes[data.meshID])
        let fine = try old.subdivideFaces(faceIDs: nil, cuts: 1).get()
        let commands = scene.carryingVertexData(data.meshID, from: old, to: fine, sources: midpoints(old, fine))
        let after = try DocumentReducer.apply(command: .batch(commands: [.replaceMesh(meshID: data.meshID, newMesh: fine, label: "Finer")] + commands, label: "Finer"), to: scene, selection: .init()).get().snapshot
        return (after, object.id, made.skeletonID)
    }

    /// New points take their bones from the corners of the face below them.
    private func midpoints(_ old: MeshHandle, _ fine: MeshHandle) -> [MeshVertexSource] {
        let known = Set(old.vertices.map(\.id)), corners = Array(old.corners), index = try? old.makeSurfaceIndex(targetToSource: matrix_identity_double4x4).get()
        let owner = Dictionary(uniqueKeysWithValues: corners.map { ($0.id, $0.vertexID) })
        return fine.vertices.filter { !known.contains($0.id) }.flatMap { v -> [MeshVertexSource] in
            guard let hit = index?.nearest(to: SIMD3(pgVec3d: v.position), maxDistance: 0) else { return [] }
            return (0..<3).compactMap { k in owner[hit.cornerIDs[k]].map { MeshVertexSource(vertexID: v.id, sourceID: $0, weight: max(0, hit.barycentric[k])) } }
        }
    }

    private func mesh(_ scene: DocumentSnapshot, _ id: ObjectID) throws -> MeshHandle { try XCTUnwrap(scene.meshes[XCTUnwrap(scene.objects[id]?.kind.meshData).meshID]) }

    /// Triangles that face against the way their bones turn them, over every frame of every clip.
    private func insideOut(_ scene: DocumentSnapshot, _ id: ObjectID, _ rigID: SkeletonID) throws -> (worst: Double, place: String) {
        let object = try XCTUnwrap(scene.objects[id]), data = try XCTUnwrap(object.kind.meshData), rig = try XCTUnwrap(scene.skeletons[rigID])
        let rest = try mesh(scene, id), binding = try XCTUnwrap(data.skinBinding), world = scene.worldMatrix(objectID: id)
        let corners = Array(rest.corners), number = Dictionary(uniqueKeysWithValues: rest.vertices.enumerated().map { ($1.id, $0) })
        var triangles = [[Int]]()
        for face in rest.faces { let ring = (0..<Int(face.cornerCount)).map { number[corners[Int(face.cornerStart) + $0].vertexID]! }
            for k in 1..<ring.count - 1 { triangles.append([ring[0], ring[k], ring[k + 1]]) } }
        let points = rest.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }, influences = rest.vertices.map { binding.vertexWeights[$0.id] }
        let areas = triangles.map { simd_length(simd_cross(points[$0[1]] - points[$0[0]], points[$0[2]] - points[$0[0]])) }, all = areas.reduce(0, +)
        var worst = 0.0, place = ""
        for clip in scene.clips.values {
            for frame in stride(from: 0, through: 40, by: 2) {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose), curves: scene.rigCurves)
                let skin = rig.joints.map { world.inverse * (solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4) * $0.inverseBindMatrix * world }
                func moved(_ i: Int, _ v: SIMD4<Double>) -> SIMD3<Double> {
                    var sum = SIMD4<Double>.zero
                    if let w = influences[i] { for k in 0..<4 { sum += skin[Int(w.jointIndices[k])] * v * Double(w.weights[k]) } }
                    return SIMD3(sum.x, sum.y, sum.z)
                }
                var wrong = 0.0, bones = Set<String>()
                for (t, area) in zip(triangles, areas) {
                    let n = simd_cross(points[t[1]] - points[t[0]], points[t[2]] - points[t[0]])
                    let want = t.reduce(SIMD3<Double>.zero) { $0 + moved($1, SIMD4(n, 0)) }, p = t.map { moved($0, SIMD4(points[$0], 1)) }
                    if simd_dot(simd_cross(p[1] - p[0], p[2] - p[0]), want) < 0 {
                        wrong += area / all
                        bones.formUnion(t.compactMap { influences[$0].map { rig.joints[Int($0.jointIndices[0])].name } })
                    }
                }
                if wrong > worst { worst = wrong; place = "\(clip.name) at frame \(frame): \(bones.sorted().joined(separator: ", "))" }
            }
        }
        return (worst, place)
    }

    func testACharacterKeepsItsBonesAndBendsCleanly() throws {
        let (scene, id, rig) = try hero(), before = try mesh(scene, id)
        XCTAssertGreaterThan(before.triangleCount, 2_800)
        let already = try insideOut(scene, id, rig), poses = scene.budgetPoses(for: id)
        XCTAssertEqual(poses.count, 8 * 16 * scene.skeletons[rig]!.joints.count)
        for wanted in [1_500, 800, 300] {
            let made = try scene.triangleBudget(.init(triangles: wanted), for: id, poses: poses)
            XCTAssertLessThanOrEqual(made.after, wanted)
            XCTAssertGreaterThan(made.after, wanted - 3)
            XCTAssertEqual(made.mirroredAcross, .x)
            let after = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot, low = try mesh(after, id)
            XCTAssertEqual(low.triangleCount, made.after)
            let binding = try XCTUnwrap(after.objects[id]?.kind.meshData?.skinBinding)
            XCTAssertEqual(binding.vertexWeights.count, low.vertexCount)
            for vertex in low.vertices { XCTAssertEqual(try XCTUnwrap(binding.vertexWeights[vertex.id]).weights.sum(), 1, accuracy: 1e-4) }
            let found = try insideOut(after, id, rig)
            XCTAssertLessThanOrEqual(found.worst, already.worst + 0.003, "\(wanted) triangles turn inside out in \(found.place)")
            // The outline: the body is as tall and as wide as it was.
            func size(_ m: MeshHandle) -> SIMD3<Double> { let p = m.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }; return p.reduce(p[0], simd_max) - p.reduce(p[0], simd_min) }
            let was = size(before), now = size(low)
            for k in 0..<3 { XCTAssertEqual(now[k] / was[k], 1, accuracy: wanted < 500 ? 0.06 : 0.03, "\(wanted) along \(k)") }
            // Left and right stay alike.
            let points = low.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            for p in points { XCTAssertLessThan(points.map { simd_distance($0, [-p.x, p.y, p.z]) }.min()!, 1e-3 * was.y) }
        }
    }
}
