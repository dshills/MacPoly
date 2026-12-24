import Foundation
import PolyCore
import simd

extension DocumentSnapshot {
    /// A few moments from the clips of the armature that moves this mesh, chosen to lie as far apart as possible: for each pose one matrix per joint,
    /// by columns, from the mesh at rest to the pose. Empty when nothing moves it.
    public func budgetPoses(for id: ObjectID, most: Int = 8) -> [Double] {
        guard let binding = objects[id]?.kind.meshData?.skinBinding, let rig = skeletons[binding.skeletonID], !rig.joints.isEmpty else { return [] }
        let mesh = worldMatrix(objectID: id), back = mesh.inverse
        guard back.isFinite else { return [] }
        var found = [[simd_double4x4]]()
        for clip in clips.values.sorted(by: { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }).prefix(24) {
            for part in 0..<6 {
                let tick = clip.startTick + Int64(Double(clip.endTick - clip.startTick) * Double(part) / 6)
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: self, clipID: clip.id, tick: tick).pose
                guard let worlds = try? AnimationEvaluator.evaluatedWorldMatrices(snapshot: self, pose: pose) else { continue }
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: rigCurves)
                let skin = rig.joints.map { back * (solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4) * $0.inverseBindMatrix * mesh }
                if skin.allSatisfy(\.isFinite) { found.append(skin) }
            }
        }
        // How far two poses turn the same joints apart.
        func apart(_ a: [simd_double4x4], _ b: [simd_double4x4]) -> Double {
            zip(a, b).reduce(0) { sum, pair in sum + (0..<3).reduce(0) { $0 + simd_distance_squared(pair.0[$1], pair.1[$1]) } }
        }
        let rest = rig.joints.map { _ in matrix_identity_double4x4 }
        var distance = found.map { apart($0, rest) }, chosen = [[simd_double4x4]]()
        while chosen.count < most, let next = distance.indices.max(by: { distance[$0] < distance[$1] }), distance[next] > 1e-3 {
            chosen.append(found[next])
            for i in found.indices { distance[i] = min(distance[i], apart(found[i], found[next])) }
        }
        return chosen.flatMap { $0.flatMap { m in (0..<4).flatMap { c in (0..<4).map { m[c][$0] } } } }
    }
}
