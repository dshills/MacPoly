import Foundation
import simd

/// Weights that follow the shape of a mesh, with a plain account of what could not be solved.
public struct ShapeWeights: Sendable {
    public let binding: MeshSkinBinding
    /// Separate parts that no bone can see from inside, such as a button on a coat.
    /// They move with the nearest solved surface, or with the nearest bone.
    public let hiddenParts: Int
    /// Vertices without a surface around them, or in a part whose solve did not settle.
    /// They got weights by distance and deserve a look.
    public let unsolvedVertexIDs: [UInt64]
}

/// Bones warm the skin they can see from inside the mesh, and the heat spreads
/// along the surface. One leg cannot warm the other through the air between.
///
/// For each bone this solves `(L + M·H) w = M·H·p` over the surface: `L` is the
/// cotangent Laplacian, `M` the area around each vertex and `H` falls with the
/// squared distance to the nearest visible bone. The matrix is the same for all
/// bones, so its preconditioner is built once.
public enum HeatWeights {
    static let maximumIterations = 1500
    /// The largest error of a weight.
    static let tolerance = 1e-3

    public static func solve(mesh: MeshHandle, meshWorldMatrix: simd_double4x4, skeleton: SkeletonResource,
                             useDualQuaternion: Bool = false, work: WeightWork? = nil,
                             progress: (@Sendable (Double) -> Void)? = nil) throws -> ShapeWeights {
        try skeleton.validateRig()
        guard !skeleton.joints.isEmpty else { throw PolyCoreError.invalidOperation("Add bones to the armature first.") }
        guard skeleton.joints.count <= 4096 else {
            throw PolyCoreError.invalidOperation("Shape-aware weights work with up to 4,096 bones. Use weights by distance for this armature.")
        }
        guard mesh.vertexCount > 0 else { throw PolyCoreError.invalidOperation("The mesh has no vertices.") }
        func check() throws { if work?.isCancelled == true || Task.isCancelled { throw CancellationError() } }

        let graph = try WeightGraph(mesh: mesh, world: meshWorldMatrix)
        try check()
        let bones = segments(of: skeleton)
        let index = mesh.faceCount > 0
            ? try mesh.makeSurfaceIndex(targetToSource: meshWorldMatrix).get() : nil
        let sight = try nearestVisibleBones(graph, bones: bones, index: index, work: work)
        try check()
        progress?(0.15)

        // A part without any visible bone has no heat source. Leave it for later.
        let (part, partCount) = graph.parts()
        var touched = [Bool](repeating: false, count: graph.nodeCount)
        for t in graph.triangles { for k in 0..<3 { touched[Int(t[k])] = true } }
        var warm = [Bool](repeating: false, count: partCount)
        for i in 0..<graph.nodeCount where touched[i] && sight.bone[i] >= 0 { warm[Int(part[i])] = true }

        let system = HeatSystem(graph, distance: sight.distance, bone: sight.bone)
        try check()
        let active = Set(sight.bone.indices.lazy.filter { touched[$0] }.map { sight.bone[$0] }).filter { $0 >= 0 }.sorted()
        var best = TopWeights(count: graph.nodeCount)
        var unsettled = Set<Int32>()
        let failures = try system.solve(active, tolerance: tolerance, iterations: maximumIterations, into: &best, work: work) {
            progress?(0.15 + 0.8 * $0)
        }
        for bone in failures {
            for i in 0..<graph.nodeCount where sight.bone[i] == bone { unsettled.insert(part[i]) }
        }
        try check()

        var solved = [Bool](repeating: false, count: graph.nodeCount)
        var hidden = Set<Int32>()
        for i in 0..<graph.nodeCount {
            guard touched[i] else { continue }
            if !warm[Int(part[i])] { hidden.insert(part[i]) }
            else if !unsettled.contains(part[i]), best.total(i) > 1e-6 { solved[i] = true }
        }
        var influences = [VertexSkinInfluence?](repeating: nil, count: graph.nodeCount)
        for i in 0..<graph.nodeCount where solved[i] { influences[i] = best.influence(i) }

        // Buttons, eyes and loose clothing follow the skin they lie on when it is closer than a bone.
        if !hidden.isEmpty {
            let sources = (0..<Int32(graph.nodeCount)).filter { solved[Int($0)] }
            let grid = PointGrid(graph.positions, indices: sources, cell: graph.size / 64)
            for i in 0..<graph.nodeCount where touched[i] && hidden.contains(part[i]) {
                if i & 1023 == 0 { try check() }
                let near = closest(graph.positions[i], bones)
                if !sources.isEmpty, let source = grid.nearest(to: graph.positions[i], limit: near.distance) {
                    influences[i] = influences[source]
                }
                if influences[i] == nil {
                    influences[i] = VertexSkinInfluence(jointIndices: [UInt16(near.bone), 0, 0, 0], weights: [1, 0, 0, 0])
                }
            }
        }

        var weights = [UInt64: VertexSkinInfluence](minimumCapacity: graph.ids.count), unsolved = [UInt64]()
        var byDistance: MeshSkinBinding?
        for (i, id) in graph.ids.enumerated() {
            let node = Int(graph.nodeOfVertex[i])
            if let influence = influences[node] { weights[id] = influence; continue }
            unsolved.append(id)
            if byDistance == nil {
                byDistance = .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: meshWorldMatrix, skeleton: skeleton)
            }
            weights[id] = byDistance?.vertexWeights[id]
        }
        try check()
        progress?(1)
        return ShapeWeights(binding: MeshSkinBinding(skeletonID: skeleton.id, vertexWeights: weights, useDualQuaternion: useDualQuaternion),
                            hiddenParts: hidden.count, unsolvedVertexIDs: unsolved)
    }

    struct Bone { let index: Int; let head: SIMD3<Double>; let tail: SIMD3<Double> }

    /// Bones as lines at rest. A bone that ends in a fork ends in the middle of it, so that
    /// hips do not lean to the leg that happens to be listed first.
    static func segments(of skeleton: SkeletonResource) -> [Bone] {
        let worlds = skeleton.restWorldMatrices(), connected = Set(skeleton.rigAuthoring?.connectedJoints ?? [])
        let children = Dictionary(grouping: skeleton.joints.filter { $0.parentJointID != nil }) { $0.parentJointID! }
        return skeleton.joints.enumerated().map { i, joint in
            let world = worlds[joint.id] ?? matrix_identity_double4x4
            let head = world.transformPoint(.zero)
            let along = SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z).normalized() ?? [0, 1, 0]
            let own = head + along * joint.boneLength, below = children[joint.id] ?? []
            if let child = below.first(where: { connected.contains($0.id) }) ?? (below.count == 1 ? below[0] : nil), let end = worlds[child.id] {
                return Bone(index: i, head: head, tail: end.transformPoint(.zero))
            }
            guard !below.isEmpty else { return Bone(index: i, head: head, tail: own) }
            let ends = below.compactMap { worlds[$0.id]?.transformPoint(.zero) }
            if let end = ends.first(where: { simd_distance($0, own) < joint.boneLength * 0.01 }) { return Bone(index: i, head: head, tail: end) }
            let middle = ends.reduce(.zero, +) / Double(ends.count)
            // Two hips joints beside the head of the pelvis say nothing about where it ends.
            return Bone(index: i, head: head, tail: simd_distance(middle, head) > joint.boneLength * 0.25 ? middle : own)
        }
    }

    static func nearestPoint(_ p: SIMD3<Double>, on bone: Bone) -> SIMD3<Double> {
        let axis = bone.tail - bone.head, square = simd_length_squared(axis)
        return bone.head + axis * (square > 1e-18 ? max(0, min(1, simd_dot(p - bone.head, axis) / square)) : 0)
    }

    static func closest(_ p: SIMD3<Double>, _ bones: [Bone]) -> (bone: Int, distance: Double) {
        var best = (bone: 0, distance: Double.infinity)
        for bone in bones {
            let d = simd_distance(p, nearestPoint(p, on: bone))
            if d < best.distance { best = (bone.index, d) }
        }
        return best
    }

    /// The closest bone each node sees without looking through the surface, or -1.
    private static func nearestVisibleBones(_ graph: WeightGraph, bones: [Bone], index: MeshSurfaceIndex?,
                                            work: WeightWork?) throws -> (bone: [Int32], distance: [Double]) {
        let count = graph.nodeCount
        var bone = [Int32](repeating: -1, count: count), distance = [Double](repeating: 0, count: count)
        guard let index else { return (bone, distance) }
        let skin = graph.size * 1e-5, block = 1024
        let stop = work ?? WeightWork()
        bone.withUnsafeMutableBufferPointer { boneOut in
            distance.withUnsafeMutableBufferPointer { distanceOut in
                let out = Shared((boneOut, distanceOut))
                DispatchQueue.concurrentPerform(iterations: (count + block - 1) / block) { chunk in
                    if stop.isCancelled { return }
                    var order = [(d: Double, bone: Int, spot: SIMD3<Double>)]()
                    for i in chunk * block..<min(count, (chunk + 1) * block) {
                        let p = graph.positions[i]
                        order.removeAll(keepingCapacity: true)
                        for bone in bones {
                            let spot = nearestPoint(p, on: bone)
                            order.append((simd_distance(p, spot), bone.index, spot))
                        }
                        // Look at a few near bones only. One that is far beyond the nearest is no fair source.
                        let reach = (order.min { $0.d < $1.d }?.d ?? 0) * 3 + skin
                        for _ in 0..<min(8, order.count) {
                            guard let k = order.indices.min(by: { (order[$0].d, order[$0].bone) < (order[$1].d, order[$1].bone) }),
                                  order[k].d <= reach else { break }
                            let candidate = order[k]
                            order[k].d = .infinity
                            let gap = candidate.d - 2 * skin
                            var clear = gap <= skin
                            if !clear {
                                let way = (candidate.spot - p) / candidate.d
                                clear = index.raycast(origin: p + way * skin, direction: way, maxDistance: gap) == nil
                            }
                            if clear {
                                out.value.0[i] = Int32(candidate.bone)
                                out.value.1[i] = max(candidate.d, skin)
                                break
                            }
                        }
                    }
                }
            }
        }
        if stop.isCancelled { throw CancellationError() }
        return (bone, distance)
    }
}

/// Hands memory to parallel work in which every worker writes to its own places.
struct Shared<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// The four largest weights of every node, the same whatever order they arrive in.
struct TopWeights {
    private var bones: [SIMD4<Int32>]
    private var values: [SIMD4<Float>]

    init(count: Int) {
        bones = .init(repeating: .init(repeating: -1), count: count)
        values = .init(repeating: .zero, count: count)
    }

    mutating func add(_ bone: Int32, _ value: Float, at i: Int) {
        var slot = -1
        for k in 0..<4 {
            let isBetter = bones[i][k] < 0 || value > values[i][k] || (value == values[i][k] && bone < bones[i][k])
            if isBetter, slot < 0 || isWorse(i, k, than: slot) { slot = k }
        }
        guard slot >= 0 else { return }
        bones[i][slot] = bone
        values[i][slot] = value
    }

    private func isWorse(_ i: Int, _ a: Int, than b: Int) -> Bool {
        if bones[i][b] < 0 { return false }
        if bones[i][a] < 0 { return true }
        return values[i][a] < values[i][b] || (values[i][a] == values[i][b] && bones[i][a] > bones[i][b])
    }

    func total(_ i: Int) -> Float { values[i].sum() }

    func influence(_ i: Int) -> VertexSkinInfluence {
        let order = (0..<4).filter { bones[i][$0] >= 0 && values[i][$0] > 0 }
            .sorted { values[i][$0] != values[i][$1] ? values[i][$0] > values[i][$1] : bones[i][$0] < bones[i][$1] }
        var joints = SIMD4<UInt16>.zero, weights = SIMD4<Float>.zero
        for (k, source) in order.enumerated() {
            joints[k] = UInt16(bones[i][source])
            weights[k] = values[i][source]
        }
        return VertexSkinInfluence(jointIndices: joints, weights: weights)
    }
}

/// A sparse symmetric system with an incomplete Cholesky preconditioner.
private final class HeatSystem: @unchecked Sendable {
    private let count: Int
    private let source: [Double]
    private let bone: [Int32]
    /// One over the residual that means an error of one, by node.
    private let allowance: [Double]
    private var starts: [Int32], columns: [Int32], values: [Double], diagonal: [Double]
    /// The strictly lower part of the factor by rows, and its inverted diagonal.
    private var lowerStarts: [Int32] = [], lowerColumns: [Int32] = [], lower: [Double] = [], inverted: [Double] = []

    init(_ graph: WeightGraph, distance: [Double], bone: [Int32]) {
        count = graph.nodeCount
        self.bone = bone
        var links = [(key: UInt64, weight: Double)](), area = [Double](repeating: 0, count: count)
        links.reserveCapacity(graph.triangles.count * 6)
        let floor = graph.size * graph.size * 1e-14
        for t in graph.triangles {
            let p = (graph.positions[Int(t.x)], graph.positions[Int(t.y)], graph.positions[Int(t.z)])
            let twice = max(simd_length(simd_cross(p.1 - p.0, p.2 - p.0)), floor)
            for k in 0..<3 { area[Int(t[k])] += twice / 6 }
            func link(_ a: Int32, _ b: Int32, _ opposite: SIMD3<Double>, _ x: SIMD3<Double>, _ y: SIMD3<Double>) {
                // Clamping keeps every weight between zero and one, even across slivers.
                let w = min(100, max(1e-3, simd_dot(x - opposite, y - opposite) / twice / 2))
                links.append((UInt64(a) << 32 | UInt64(b), w))
                links.append((UInt64(b) << 32 | UInt64(a), w))
            }
            link(t.x, t.y, p.2, p.0, p.1)
            link(t.y, t.z, p.0, p.1, p.2)
            link(t.z, t.x, p.1, p.2, p.0)
        }
        links.sort { $0.key < $1.key }
        var s = [Int32](repeating: 0, count: count + 1), c = [Int32](), v = [Double](), d = [Double](repeating: 0, count: count)
        var prior: UInt64?
        for link in links {
            d[Int(link.key >> 32)] += link.weight
            if link.key == prior { v[v.count - 1] -= link.weight; continue }
            prior = link.key
            s[Int(link.key >> 32) + 1] += 1
            c.append(Int32(link.key & 0xffff_ffff))
            v.append(-link.weight)
        }
        for i in 1..<s.count { s[i] += s[i - 1] }
        var heat = [Double](repeating: 0, count: count)
        for i in 0..<count {
            if bone[i] >= 0, distance[i] > 0 { heat[i] = area[i] / (distance[i] * distance[i]) }
            // A part without a source stays regular and simply solves to zero.
            d[i] += heat[i] + 1e-12 * max(d[i], 1)
        }
        starts = s; columns = c; values = v; diagonal = d; source = heat
        // The matrix turns ones into `heat`. By the maximum principle, a residual below a share of the
        // heat everywhere means weights within that share. A plain norm would only look at vertices on a bone.
        let warm = heat.filter { $0 > 0 }.sorted()
        let typical = warm.isEmpty ? 1 : warm[warm.count / 2]
        allowance = heat.map { 1 / ($0 > 0 ? $0 : typical) }
        factor()
    }

    private func factor() {
        lowerStarts = [0]
        inverted = .init(repeating: 0, count: count)
        for i in 0..<count {
            for k in Int(starts[i])..<Int(starts[i + 1]) where columns[k] < i {
                lowerColumns.append(columns[k])
                lower.append(values[k])
            }
            lowerStarts.append(Int32(lower.count))
        }
        for i in 0..<count {
            let row = Int(lowerStarts[i])..<Int(lowerStarts[i + 1])
            var d = diagonal[i]
            for k in row {
                let j = Int(lowerColumns[k])
                var sum = lower[k], a = row.lowerBound, b = Int(lowerStarts[j])
                let end = Int(lowerStarts[j + 1])
                while a < k, b < end {
                    if lowerColumns[a] == lowerColumns[b] { sum -= lower[a] * lower[b]; a += 1; b += 1 }
                    else if lowerColumns[a] < lowerColumns[b] { a += 1 } else { b += 1 }
                }
                lower[k] = sum * inverted[j]
                d -= lower[k] * lower[k]
            }
            inverted[i] = 1 / (d > diagonal[i] * 1e-6 ? d : diagonal[i]).squareRoot()
        }
    }

    /// Returns the bones whose solve did not reach a usable residual.
    func solve(_ bones: [Int32], tolerance: Double, iterations: Int, into result: inout TopWeights,
               work: WeightWork?, progress: @Sendable (Double) -> Void) throws -> [Int32] {
        let stop = work ?? WeightWork(), lock = NSLock()
        var done = 0, failed = [Int32]()
        withoutActuallyEscaping(progress) { progress in
            withUnsafeMutablePointer(to: &result) { best in
                withUnsafeMutablePointer(to: &done) { done in
                    withUnsafeMutablePointer(to: &failed) { failed in
                        let shared = Shared((best, done, failed))
                        DispatchQueue.concurrentPerform(iterations: bones.count) { k in
                            if stop.isCancelled { return }
                            let (x, settled) = self.conjugateGradient(bones[k], tolerance: tolerance, iterations: iterations, stop: stop)
                            lock.lock()
                            defer { lock.unlock() }
                            if stop.isCancelled { return }
                            if settled {
                                for i in x.indices where x[i] > 1e-4 { shared.value.0.pointee.add(bones[k], Float(min(1, x[i])), at: i) }
                            } else { shared.value.2.pointee.append(bones[k]) }
                            shared.value.1.pointee += 1
                            progress(Double(shared.value.1.pointee) / Double(bones.count))
                        }
                    }
                }
            }
        }
        if stop.isCancelled { throw CancellationError() }
        return failed.sorted()
    }

    private func conjugateGradient(_ target: Int32, tolerance: Double, iterations: Int, stop: WeightWork) -> ([Double], Bool) {
        var x = [Double](repeating: 0, count: count), r = x, z = x, p = x, q = x
        for i in 0..<count where bone[i] == target { r[i] = source[i] }
        var error = Double.infinity, rho = 0.0
        for step in 0..<iterations {
            if step & 15 == 0, stop.isCancelled { return (x, false) }
            precondition(r, &z)
            var next = 0.0
            for i in 0..<count { next += r[i] * z[i] }
            let beta = step == 0 ? 0 : next / rho
            rho = next
            for i in 0..<count { p[i] = z[i] + beta * p[i] }
            multiply(p, &q)
            var curvature = 0.0
            for i in 0..<count { curvature += p[i] * q[i] }
            guard curvature > 0, curvature.isFinite else { break }
            let alpha = rho / curvature
            error = 0
            for i in 0..<count {
                x[i] += alpha * p[i]
                r[i] -= alpha * q[i]
                error = max(error, abs(r[i]) * allowance[i])
            }
            if error <= tolerance { return (x, true) }
        }
        // A hundredth is still a good start for painting.
        return (x, error.isFinite && error <= tolerance * 10)
    }

    private func multiply(_ x: [Double], _ y: inout [Double]) {
        x.withUnsafeBufferPointer { x in values.withUnsafeBufferPointer { v in columns.withUnsafeBufferPointer { c in
            for i in 0..<count {
                var sum = diagonal[i] * x[i]
                for k in Int(starts[i])..<Int(starts[i + 1]) { sum += v[k] * x[Int(c[k])] }
                y[i] = sum
            }
        } } }
    }

    private func precondition(_ r: [Double], _ z: inout [Double]) {
        z.withUnsafeMutableBufferPointer { z in lower.withUnsafeBufferPointer { l in lowerColumns.withUnsafeBufferPointer { c in
            for i in 0..<count {
                var sum = r[i]
                for k in Int(lowerStarts[i])..<Int(lowerStarts[i + 1]) { sum -= l[k] * z[Int(c[k])] }
                z[i] = sum * inverted[i]
            }
            for i in stride(from: count - 1, through: 0, by: -1) {
                let value = z[i] * inverted[i]
                z[i] = value
                for k in Int(lowerStarts[i])..<Int(lowerStarts[i + 1]) { z[Int(c[k])] -= l[k] * value }
            }
        } } }
    }
}
