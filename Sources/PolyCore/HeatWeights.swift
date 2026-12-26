import Accelerate
import Foundation
import simd

/// Weights that follow the shape of a mesh, with a plain account of what could not be solved.
public struct ShapeWeights: Sendable {
    public let binding: MeshSkinBinding
    /// Separate parts without a bone of their own, such as a button or a bow on a coat.
    /// They move with the surface they sit on, or with the nearest bone.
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
/// bones, so it is factored once, and each bone then takes a few milliseconds.
public enum HeatWeights {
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
        var sight = try nearestVisibleBones(graph, bones: bones, index: index, work: work)
        try check()
        progress?(0.15)

        // A part without any visible bone has no heat source. Leave it for later.
        let (part, partCount) = graph.parts()
        var touched = [Bool](repeating: false, count: graph.nodeCount)
        for t in graph.triangles { for k in 0..<3 { touched[Int(t[k])] = true } }
        var warm = [Bool](repeating: false, count: partCount)
        for i in 0..<graph.nodeCount where touched[i] && sight.bone[i] >= 0 { warm[Int(part[i])] = true }

        // A small part that no bone runs through follows what it sits on. A bone that it happens to see may be far away.
        let ground = try PartGround(graph, part: part, count: partCount, touched: touched, warm: warm, bones: bones)
        for i in ground.follows.indices where ground.follows[i] { warm[i] = false }
        for i in 0..<graph.nodeCount where ground.follows[Int(part[i])] { sight.bone[i] = -1 }
        try check()
        progress?(0.25)

        let system = HeatSystem(graph, distance: sight.distance, bone: sight.bone, isWarm: part.map { warm[Int($0)] })
        try check()
        progress?(0.5)
        let active = Set(sight.bone.indices.lazy.filter { touched[$0] }.map { sight.bone[$0] }).filter { $0 >= 0 }.sorted()
        var best = TopWeights(count: graph.nodeCount)
        var unsettled = Set<Int32>()
        let failures = try system.solve(active, tolerance: tolerance, into: &best, work: work) {
            progress?(0.5 + 0.45 * $0)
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

        // Buttons, bows, eyes and loose clothing follow the skin they lie on when it is closer than a bone.
        if !hidden.isEmpty {
            // Prefer the back of a flat patch. For a button without a clear back, use its closest point.
            let anchors = patchAnchors(graph, part: part, hidden: hidden, ground: ground,
                                       mirrored: simd_determinant(meshWorldMatrix) < 0, influences: influences)
            var stiff = [Int32: (gap: Double, influence: VertexSkinInfluence)]()
            for i in 0..<graph.nodeCount where touched[i] && hidden.contains(part[i]) {
                if i & 1023 == 0 { try check() }
                if let anchor = anchors[part[i]] { influences[i] = anchor; continue }
                let near = closest(graph.positions[i], bones), hit = ground.surface(near: graph.positions[i])
                var follow = VertexSkinInfluence(jointIndices: [UInt16(near.bone), 0, 0, 0], weights: [1, 0, 0, 0]), gap = near.distance
                if let hit, hit.gap < near.distance, let mixed = Self.mixed(hit.nodes.map { influences[Int($0)] }, hit.shares) { (follow, gap) = (mixed, hit.gap) }
                influences[i] = follow
                if ground.extent[Int(part[i])] < graph.size * 0.05, gap < stiff[part[i]]?.gap ?? .infinity { stiff[part[i]] = (gap, follow) }
            }
            if !stiff.isEmpty { for i in 0..<graph.nodeCount where touched[i] { if let one = stiff[part[i]] { influences[i] = one.influence } } }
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

    /// A small sheet sewn onto one finger can have a corner closer to the next finger.
    /// Project from its area centroid along the back of the sheet, independent of tessellation.
    private static func patchAnchors(_ graph: WeightGraph, part: [Int32], hidden: Set<Int32>, ground: PartGround,
                                     mirrored: Bool, influences: [VertexSkinInfluence?]) -> [Int32: VertexSkinInfluence] {
        struct Patch {
            var center = SIMD3<Double>.zero, normal = SIMD3<Double>.zero
            var area = 0.0
        }
        var patches = [Int32: Patch]()
        for t in graph.triangles {
            let key = part[Int(t.x)]
            guard ground.extent[Int(key)] < graph.size * 0.05, hidden.contains(key) else { continue }
            let a = graph.positions[Int(t.x)], b = graph.positions[Int(t.y)], c = graph.positions[Int(t.z)]
            let n = simd_cross(b - a, c - a), area = simd_length(n)
            var patch = patches[key] ?? Patch()
            patch.center += (a + b + c) * (area / 3)
            patch.normal += n
            patch.area += area
            patches[key] = patch
        }
        var anchors = [Int32: VertexSkinInfluence]()
        for (key, patch) in patches {
            // Normals cancel on closed parts and disagree on folded sheets.
            guard patch.area > 0, simd_length(patch.normal) >= 0.95 * patch.area else { continue }
            let normal = simd_normalize(patch.normal)
            if let hit = ground.behind(patch.center / patch.area, normal: normal, mirrored: mirrored,
                                       reach: ground.extent[Int(key)], epsilon: graph.size * 1e-7) {
                anchors[key] = mixed(hit.nodes.map { influences[Int($0)] }, hit.shares)
            }
        }
        return anchors
    }

    /// The weights between the corners of a triangle.
    private static func mixed(_ corners: [VertexSkinInfluence?], _ shares: SIMD3<Double>) -> VertexSkinInfluence? {
        var sum = [(bone: UInt16, weight: Float)]()
        for (k, corner) in corners.enumerated() {
            guard let corner else { continue }
            for j in 0..<4 where corner.weights[j] > 0 {
                let weight = corner.weights[j] * Float(shares[k])
                if let known = sum.firstIndex(where: { $0.bone == corner.jointIndices[j] }) { sum[known].weight += weight } else { sum.append((corner.jointIndices[j], weight)) }
            }
        }
        let top = sum.filter { $0.weight > 1e-4 }.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.bone < $1.bone }.prefix(4), total = top.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        var joints = SIMD4<UInt16>.zero, weights = SIMD4<Float>.zero
        for (k, one) in top.enumerated() { joints[k] = one.bone; weights[k] = one.weight / total }
        return VertexSkinInfluence(jointIndices: joints, weights: weights)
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

/// The surfaces that loose parts of a mesh can follow.
private struct PartGround {
    /// Which parts follow another one, although they see a bone.
    private(set) var follows: [Bool]
    /// The length of the box around each part.
    private(set) var extent: [Double]
    private var index: MeshSurfaceIndex?
    private var triangles = [SIMD3<Int32>](), numbers = [UInt64: Int](), positions: [SIMD3<Double>]

    init(_ graph: WeightGraph, part: [Int32], count: Int, touched: [Bool], warm: [Bool], bones: [HeatWeights.Bone]) throws {
        typealias V = SIMD3<Double>
        positions = graph.positions
        follows = .init(repeating: false, count: count)
        var low = [V](repeating: V(repeating: .infinity), count: count), high = [V](repeating: V(repeating: -.infinity), count: count)
        for i in 0..<graph.nodeCount where touched[i] {
            let p = Int(part[i])
            low[p] = simd_min(low[p], graph.positions[i])
            high[p] = simd_max(high[p], graph.positions[i])
        }
        extent = (0..<count).map { low[$0].x.isFinite ? simd_distance(low[$0], high[$0]) : 0 }
        guard count > 1 else { return }
        /// Whether a bone runs through the box around a part.
        func holds(_ p: Int) -> Bool {
            bones.contains { bone in
                let way = bone.tail - bone.head
                var from = 0.0, to = 1.0
                for k in 0..<3 {
                    if abs(way[k]) < 1e-12 {
                        if bone.head[k] < low[p][k] || bone.head[k] > high[p][k] { return false }
                        continue
                    }
                    let a = (low[p][k] - bone.head[k]) / way[k], b = (high[p][k] - bone.head[k]) / way[k]
                    from = max(from, min(a, b))
                    to = min(to, max(a, b))
                }
                return from <= to
            }
        }
        let own = (0..<count).map { warm[$0] && holds($0) }
        // Where no part has a bone of its own, the ones that see a bone carry the others.
        let carries = own.contains(true) ? own : warm
        guard carries.contains(true) else { return }
        triangles = graph.triangles.filter { carries[Int(part[Int($0.x)])] }
        guard !triangles.isEmpty else { return }
        let mesh = try MeshHandle.buildFromRaw(positions: triangles.flatMap { t in (0..<3).map { graph.positions[Int(t[$0])] } },
                                               faceCornerCounts: .init(repeating: 3, count: triangles.count), faceVertexIndices: (0..<UInt32(triangles.count * 3)).map { $0 }).get().mesh
        index = try mesh.makeSurfaceIndex().get()
        numbers = Dictionary(uniqueKeysWithValues: mesh.faces.enumerated().map { ($1.id, $0) })
        // A part that is closer to a bone than to any surface keeps its own heat.
        var gap = [Double](repeating: .infinity, count: count), reach = gap
        for i in 0..<graph.nodeCount where touched[i] && warm[Int(part[i])] && !carries[Int(part[i])] {
            let p = Int(part[i])
            if let hit = index?.nearest(to: graph.positions[i]) { gap[p] = min(gap[p], simd_distance(hit.point, graph.positions[i])) }
            reach[p] = min(reach[p], HeatWeights.closest(graph.positions[i], bones).distance)
        }
        for p in 0..<count where gap[p] < reach[p] { follows[p] = true }
    }

    typealias Sample = (gap: Double, nodes: [Int32], shares: SIMD3<Double>)

    /// The closest place on a part that others can follow: three nodes and the share of each.
    func surface(near p: SIMD3<Double>) -> Sample? {
        guard let hit = index?.nearest(to: p) else { return nil }
        return sample(hit, from: p)
    }

    /// A patch can start inside a neighboring limb. Ignore its exit face and
    /// look for skin facing the same way as the patch, at most one patch width away.
    func behind(_ p: SIMD3<Double>, normal: SIMD3<Double>, mirrored: Bool, reach: Double, epsilon: Double) -> Sample? {
        let direction = mirrored ? normal : -normal
        var offset = 0.0
        for _ in 0..<4 {
            guard offset < reach,
                  let hit = index?.raycast(origin: p + direction * offset, direction: direction, maxDistance: reach - offset) else { break }
            if simd_dot(normal, hit.normal) > 0 { return sample(hit, from: p) }
            offset += hit.distance + epsilon
        }
        return nil
    }

    private func sample(_ hit: SurfaceHit, from p: SIMD3<Double>) -> Sample? {
        guard let number = numbers[hit.faceID] else { return nil }
        let t = triangles[number], a = positions[Int(t.x)], b = positions[Int(t.y)], c = positions[Int(t.z)]
        let all = simd_length(simd_cross(b - a, c - a))
        var shares = SIMD3(simd_length(simd_cross(b - hit.point, c - hit.point)), simd_length(simd_cross(c - hit.point, a - hit.point)), simd_length(simd_cross(a - hit.point, b - hit.point)))
        shares = all > 1e-18 && shares.sum() > 0 ? shares / shares.sum() : [1, 0, 0]
        return (simd_distance(hit.point, p), [t.x, t.y, t.z], shares)
    }
}

/// A sparse symmetric system that is factored once and then solved for every bone.
private final class HeatSystem: @unchecked Sendable {
    private let count: Int
    private let source: [Double]
    private let bone: [Int32]
    /// One over the residual that means an error of one, by node.
    private let allowance: [Double]
    private var starts: [Int32], columns: [Int32], values: [Double], diagonal: [Double]
    private var factored: SparseOpaqueFactorization_Double?

    deinit { if let factored { SparseCleanup(factored) } }

    init(_ graph: WeightGraph, distance: [Double], bone: [Int32], isWarm: [Bool]) {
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
            d[i] += heat[i] + (isWarm[i] ? 1e-12 : 1) * max(d[i], 1)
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
        // The lower half by columns, which is the upper half by rows.
        var first = [Int](), rows = [Int32](), entries = [Double]()
        first.reserveCapacity(count + 1)
        rows.reserveCapacity(count + values.count / 2)
        entries.reserveCapacity(count + values.count / 2)
        for i in 0..<count {
            first.append(rows.count)
            rows.append(Int32(i))
            entries.append(diagonal[i])
            for k in Int(starts[i])..<Int(starts[i + 1]) where columns[k] > i {
                rows.append(columns[k])
                entries.append(values[k])
            }
        }
        first.append(rows.count)
        var kind = SparseAttributes_t()
        kind.kind = SparseSymmetric
        kind.triangle = SparseLowerTriangle
        // Trouble is reported by the status instead of ending the app.
        let options = SparseSymbolicFactorOptions(control: SparseDefaultControl, orderMethod: SparseOrderDefault, order: nil, ignoreRowsAndColumns: nil,
                                                  malloc: { malloc($0) }, free: { free($0) }, reportError: { _ in })
        let numeric = SparseNumericFactorOptions(control: SparseDefaultControl, scalingMethod: SparseScalingDefault, scaling: nil, pivotTolerance: 0.01, zeroTolerance: 0)
        let made = first.withUnsafeMutableBufferPointer { first in rows.withUnsafeMutableBufferPointer { rows in entries.withUnsafeMutableBufferPointer { entries in
            SparseFactor(SparseFactorizationCholesky, SparseMatrix_Double(structure: SparseMatrixStructure(rowCount: Int32(count), columnCount: Int32(count), columnStarts: first.baseAddress!, rowIndices: rows.baseAddress!, attributes: kind, blockSize: 1),
                                                                          data: entries.baseAddress!), options, numeric)
        } } }
        if made.status == SparseStatusOK { factored = made } else { SparseCleanup(made) }
    }

    /// Returns the bones whose solve did not reach a usable residual.
    func solve(_ bones: [Int32], tolerance: Double, into result: inout TopWeights,
               work: WeightWork?, progress: @Sendable (Double) -> Void) throws -> [Int32] {
        guard let factored else { return bones }
        let stop = work ?? WeightWork(), lock = NSLock(), factor = Shared(factored)
        var done = 0, failed = [Int32]()
        withoutActuallyEscaping(progress) { progress in
            withUnsafeMutablePointer(to: &result) { best in
                withUnsafeMutablePointer(to: &done) { done in
                    withUnsafeMutablePointer(to: &failed) { failed in
                        let shared = Shared((best, done, failed))
                        DispatchQueue.concurrentPerform(iterations: bones.count) { k in
                            if stop.isCancelled { return }
                            var x = [Double](repeating: 0, count: self.count)
                            for i in 0..<self.count where self.bone[i] == bones[k] { x[i] = self.source[i] }
                            x.withUnsafeMutableBufferPointer { SparseSolve(factor.value, DenseVector_Double(count: Int32(self.count), data: $0.baseAddress!)) }
                            if stop.isCancelled { return }
                            // A hundredth is still a good start for painting.
                            let settled = self.error(of: x, for: bones[k]) <= tolerance * 10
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

    /// The largest error that these weights can have.
    private func error(of x: [Double], for target: Int32) -> Double {
        var worst = 0.0
        x.withUnsafeBufferPointer { x in values.withUnsafeBufferPointer { v in columns.withUnsafeBufferPointer { c in
            for i in 0..<count {
                var sum = diagonal[i] * x[i]
                for k in Int(starts[i])..<Int(starts[i + 1]) { sum += v[k] * x[Int(c[k])] }
                let off = abs((bone[i] == target ? source[i] : 0) - sum) * allowance[i]
                // A number that is not finite must not pass.
                worst = off.isFinite ? max(worst, off) : .infinity
            }
        } } }
        return worst
    }
}
