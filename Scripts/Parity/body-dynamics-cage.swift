// Research only. Every sample starts with already skinned, world-space positions in metres.
import Foundation
import simd

struct VolumeCage {
    typealias Point = SIMD3<Double>
    typealias Face = SIMD3<Int>
    enum Failure: Error { case invalidPatch, mismatchedPose }
    struct Patch {
        let points: [Int]
        let faces: [Face]
    }
    let patches: [Patch]
    let influence: [Double]
    let mobile: [Int]
    let triangles: [Face]

    init(influence: [Double], triangles: [Face]) throws {
        guard influence.allSatisfy({ (0...1).contains($0) }) else { throw Failure.invalidPatch }
        self.influence = influence
        let active = influence.indices.filter { influence[$0] > 0 }
        guard !active.isEmpty else { throw Failure.invalidPatch }
        mobile = active
        var parent = Array(influence.indices)
        func root(_ i: Int) -> Int {
            var x = i
            while parent[x] != x { x = parent[x] }
            return x
        }
        var used = [Face]()
        var edges = [SIMD2<Int>: Int]()
        for f in triangles {
            guard min(f.x, f.y, f.z) >= 0, max(f.x, f.y, f.z) < influence.count,
                  f.x != f.y, f.y != f.z, f.z != f.x else { throw Failure.invalidPatch }
            guard let seed = [f.x, f.y, f.z].first(where: { influence[$0] > 0 }) else { continue }
            used.append(f)
            for (a,b) in [(f.x,f.y), (f.y,f.z), (f.z,f.x)] where influence[a] > 0 || influence[b] > 0 {
                edges[[a,b], default: 0] += 1
                if influence[a] > 0 { parent[root(a)] = root(seed) }
            }
        }
        // Any open edge must lie entirely on the fixed rim. This makes the
        // signed integral difference independent of the choice of cap.
        guard edges.allSatisfy({ e,n in n == 1 && edges[[e.y,e.x]] == 1 }) else { throw Failure.invalidPatch }
        let groups = Dictionary(grouping: active, by: root)
        let faceGroups = Dictionary(grouping: used) { f in root(influence[f.x] > 0 ? f.x : influence[f.y] > 0 ? f.y : f.z) }
        guard faceGroups.count == groups.count else { throw Failure.invalidPatch }
        patches = groups.keys.sorted().map { Patch(points: groups[$0]!, faces: faceGroups[$0]!) }
        self.triangles = used
    }

    static func normal(_ p: [Point], _ f: Face) -> Point {
        simd_cross(p[f.y] - p[f.x], p[f.z] - p[f.x])
    }

    static func volume(_ p: [Point], _ faces: [Face], origin: Point) -> Double {
        faces.reduce(0.0) { $0 + simd_dot(p[$1.x] - origin, normal(p, $1)) } / 6
    }

    struct Result {
        let positions: [Point]
        let normals: [Point]
        let fallback: Bool
    }

    func solve(reference: [Point], bones: [Point], seat: Double? = nil,
               check: () throws -> Void = { try Task.checkCancellation() }) throws -> Result {
        try check()
        guard reference.count == influence.count, bones.count == influence.count,
              seat?.isFinite != false else { throw Failure.mismatchedPose }
        var normals = [Point](repeating: .zero, count: bones.count)
        func fallback() -> Result { Result(positions: bones, normals: normals, fallback: true) }
        for f in triangles {
            let n = Self.normal(bones, f)
            guard simd_dot(n, Self.normal(reference, f)) > 0 else { return fallback() }
            for i in [f.x, f.y, f.z] {
                if influence[i] == 0 && bones[i] != reference[i] { return fallback() }
                normals[i] += n
            }
        }
        for i in mobile {
            guard simd_length_squared(normals[i]) > 1e-24 else { return fallback() }
            normals[i] = simd_normalize(normals[i])
        }
        var output = bones
        for patch in patches {
            try check()
            let origin = reference[patch.points[0]]
            let target = Self.volume(reference, patch.faces, origin: origin)
            let initial = Self.volume(bones, patch.faces, origin: origin) - target
            if abs(initial) < 1e-13 { continue }
            // One normal pressure coordinate per connected patch. Keep a
            // fraction of the original travel, including at a seat release.
            let sign = initial > 0 ? -1.0 : 1.0
            let handles = patch.points.map { i -> Point in
                let travel = simd_distance(reference[i], bones[i])
                let limit = min(0.003, 0.006 * influence[i], 0.70 * travel)
                var d = normals[i] * (sign * limit)
                if let seat, d.y < 0 {
                    let clearance = max(0, bones[i].y - seat)
                    if -d.y > clearance { d *= clearance / -d.y }
                }
                return d
            }
            func apply(_ fraction: Double) {
                for (k,i) in patch.points.enumerated() { output[i] = bones[i] + handles[k] * fraction }
            }
            var low = 0.0, high = 1.0, best = 0.0, residual = abs(initial)
            for step in 0..<12 {
                try check()
                let fraction = step == 0 ? high : (low + high) / 2
                apply(fraction)
                let valid = patch.faces.allSatisfy { f in
                    let n = Self.normal(output, f)
                    let before = Self.normal(bones, f)
                    return simd_dot(n, before) > 0.25 * simd_length_squared(before)
                        && simd_dot(n, Self.normal(reference, f)) > 0
                }
                if !valid { high = fraction; continue }
                let error = Self.volume(output, patch.faces, origin: origin) - target
                if abs(error) < residual { residual = abs(error); best = fraction }
                if error * initial > 0 {
                    low = fraction
                    if step == 0 { break }
                } else { high = fraction }
            }
            apply(best)
        }
        try check()
        return Result(positions: output, normals: normals, fallback: false)
    }
}
