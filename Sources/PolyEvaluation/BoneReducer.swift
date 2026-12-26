import Foundation
import PolyCore
import PolyGeometry
import simd

/// An armature with fewer bones, ready to apply, and what that does to the look of the figure.
public struct ReducedBones: Sendable {
    public struct Gone: Sendable {
        public let bone: JointID, name: String
        /// The bones that took over what it pulled on, the strongest first. Empty for a bone that pulled on nothing.
        public let heirs: [(bone: JointID, name: String, share: Double)]
    }

    /// How far the surface is from where it was, over every frame of every clip.
    public struct Shift: Sendable {
        /// The farthest that any point gets, and what 95 of 100 changed points stay below, in meters.
        public let most: Double, usual: Double
        public let clip: String, frame: Int, object: String
        public let clips: Int, frames: Int
    }

    public let command: DocumentCommand
    public let skeletonID: SkeletonID
    public let before: Int, after: Int
    public let gone: [Gone]
    /// Points whose weights changed.
    public let points: Int
    /// Nil when no clip moves this armature, so that there was nothing to compare.
    public let shift: Shift?
    public let notes: [String]

    /// One sentence for a person.
    public var summary: String {
        let bones = "\(gone.count) \(gone.count == 1 ? "bone" : "bones") fewer: \(before) become \(after)."
        guard let shift else { return bones + " No clip moves this figure yet, so MacPoly could not compare the look in motion." }
        if points == 0 || shift.most < 5e-6 { return bones + " The surface stays where it was in \(shift.clips == 1 ? "the clip" : "all \(shift.clips) clips")." }
        return bones + " The surface moves by \(Self.millimeters(shift.most)) at most, in “\(shift.clip)” at frame \(shift.frame). 95 of 100 changed points stay below \(Self.millimeters(shift.usual))."
    }

    public static func millimeters(_ meters: Double) -> String {
        let mm = meters * 1000
        return String(format: mm < 0.1 ? "%.2f mm" : mm < 10 ? "%.1f mm" : "%.0f mm", mm)
    }
}

/// Takes bones away from a figure for a game. What they pulled on goes to the bones around them that move most alike in the
/// clips of the figure, point by point. The bones that stay move exactly as before.
public struct BoneReducer {
    typealias V = SIMD3<Double>
    typealias M = simd_double4x4

    /// One mesh on the armature.
    struct Skin {
        let object: ObjectID, name: String
        let binding: MeshSkinBinding
        /// To the space of the armature.
        let world: M
        let ids: [UInt64], points: [V]
        /// Bones that pull on any of its points.
        let bones: Set<Int>
    }

    struct Moment { let clip: ClipID?, name: String, frame: Int, bones: [M] }

    let scene: DocumentSnapshot, rig: SkeletonResource
    let index: [JointID: Int], parents: [Int?]
    let rest: [V]
    let skins: [Skin], moments: [Moment], isCompared: Bool
    let clipCount: Int
    /// Moments that differ most, for choosing weights.
    let fitting: [[M]]
    let height: Double, cancelled: @Sendable () -> Bool
    private let memory = Memory()

    static let mostMoments = 6000, mostFitting = 48

    public init(_ skeletonID: SkeletonID, in scene: DocumentSnapshot, cancelled: @escaping @Sendable () -> Bool = { Task.isCancelled }) throws {
        guard let rig = scene.skeletons[skeletonID], !rig.joints.isEmpty else { throw PolyCoreError.invalidOperation("Choose an armature with bones.") }
        try rig.validateRig()
        self.scene = scene
        self.rig = rig
        self.cancelled = cancelled
        let index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.id, $0) }), worlds = rig.restWorldMatrices()
        self.index = index
        parents = rig.joints.map { $0.parentJointID.flatMap { index[$0] } }
        rest = rig.joints.map { worlds[$0.id]?.transformPoint(.zero) ?? .zero }

        var skins = [Skin]()
        for object in scene.objects.values.sorted(by: { $0.id < $1.id }) {
            guard let data = object.kind.meshData, let binding = data.skinBinding, binding.skeletonID == rig.id, let mesh = scene.meshes[data.meshID] else { continue }
            let world = scene.matrix(of: object.id, asSeenBy: rig)
            var bones = Set<Int>(), ids = [UInt64](), points = [V]()
            ids.reserveCapacity(mesh.vertexCount)
            points.reserveCapacity(mesh.vertexCount)
            for vertex in mesh.vertices {
                ids.append(vertex.id)
                points.append(world.transformPoint(V(pgVec3d: vertex.position)))
                if let one = binding.vertexWeights[vertex.id] { for pull in one.shares where Int(pull.bone) < rig.joints.count { bones.insert(Int(pull.bone)) } }
            }
            skins.append(Skin(object: object.id, name: object.name, binding: binding, world: world, ids: ids, points: points, bones: bones))
        }
        self.skins = skins
        var low = rest[0], high = rest[0]
        for p in rest { low = simd_min(low, p); high = simd_max(high, p) }
        height = max((high - low).max(), 1e-4)

        let clips = MotionCheck.clips(of: rig, in: scene)
        clipCount = clips.count
        var moments = try Self.moments(of: rig, clips: clips, in: scene, cancelled: cancelled)
        isCompared = !moments.isEmpty
        if moments.isEmpty { moments = Self.bends(of: rig) }
        self.moments = moments
        fitting = Self.varied(moments, rest: rest)
    }

    // MARK: - Moments

    private static func moments(of rig: SkeletonResource, clips: [AnimationClip], in scene: DocumentSnapshot, cancelled: () -> Bool) throws -> [Moment] {
        let ranges = clips.map { $0.startFrame...max($0.endFrame, $0.terminalKeyFrame ?? $0.endFrame) }
        // Very long clips are read at every second frame, or fewer.
        let step = max(1, (ranges.reduce(0) { $0 + $1.count } + mostMoments - 1) / mostMoments), curves = scene.rigCurves
        var result = [Moment]()
        for (clip, range) in zip(clips, ranges) {
            for frame in stride(from: range.lowerBound, through: range.upperBound, by: step) {
                if cancelled() { throw CancellationError() }
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: objects, curves: curves, inOwnSpace: true)
                if let failure = solved.failure { throw PolyCoreError.invalidOperation(failure.message) }
                result.append(Moment(clip: clip.id, name: clip.name, frame: frame, bones: rig.joints.map { (solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4) * $0.inverseBindMatrix }))
            }
        }
        return result
    }

    /// Without a clip: every bone bent a little against the one above it, so that chains curl to all sides.
    private static func bends(of rig: SkeletonResource) -> [Moment] {
        let ways: [(V, Double)] = [([1, 0, 0], 12), ([1, 0, 0], -12), ([0, 0, 1], 12), ([0, 0, 1], -12), ([0, 1, 0], 12)]
        return ways.enumerated().map { n, way in
            var pose = EvaluatedPose()
            for joint in rig.joints { pose.jointRotations[joint.id] = joint.restLocalTransform.rotation * Quatd(axis: way.0, angleRadians: way.1 * .pi / 180) }
            let worlds = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true).jointWorldMatrices
            return Moment(clip: nil, name: "", frame: n, bones: rig.joints.map { (worlds[$0.id] ?? matrix_identity_double4x4) * $0.inverseBindMatrix })
        }
    }

    /// The moments that lie farthest apart.
    private static func varied(_ all: [Moment], rest: [V]) -> [[M]] {
        guard all.count > mostFitting else { return all.map(\.bones) }
        let stands = all.map { moment in zip(moment.bones, rest).map { $0.transformPoint($1) } }
        var chosen = [0], far = [Double](repeating: .infinity, count: all.count)
        while chosen.count < mostFitting {
            let last = stands[chosen[chosen.count - 1]]
            var best = (0.0, 0)
            for i in stands.indices {
                var sum = 0.0
                for (a, b) in zip(stands[i], last) { sum += simd_distance_squared(a, b) }
                far[i] = min(far[i], sum)
                if far[i] > best.0 { best = (far[i], i) }
            }
            guard best.0 > 0 else { break }
            chosen.append(best.1)
        }
        return chosen.sorted().map { all[$0].bones }
    }

    // MARK: - Fitting

    /// The bones that stand in for one that goes, with what each of them takes.
    typealias Heirs = [(bone: Int, share: Double)]

    /// Shares that add up to `total` and bring the point closest to where it was, but not far from `wish` for a small gain.
    /// `ways` holds, for each bone and moment, how far that bone alone would put the point from its place. `fixed` is there already.
    static func shares(_ ways: [[V]], wish: [Double], total: Double, fixed: [V]?, ease: Double) -> [Double] {
        let n = ways.count
        guard n > 1 else { return [total] }
        let count = Double(max(1, ways[0].count))
        var g = [Double](repeating: 0, count: n * n), h = [Double](repeating: 0, count: n)
        for i in 0..<n {
            for j in i..<n {
                var sum = 0.0
                for f in ways[i].indices { sum += simd_dot(ways[i][f], ways[j][f]) }
                g[i * n + j] = sum / count
                g[j * n + i] = sum / count
            }
            if let fixed { for f in fixed.indices { h[i] += simd_dot(ways[i][f], fixed[f]) / count } }
        }
        for i in 0..<n { g[i * n + i] += ease }
        let pull = (0..<n).map { ease * wish[$0] - h[$0] }
        var active = Array(0..<n), best = wish
        for _ in 0..<(2 * n) {
            // The smallest error with a given sum, for the bones that take part.
            let m = active.count + 1
            var a = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: m)
            for (r, i) in active.enumerated() {
                for (c, j) in active.enumerated() { a[r][c] = g[i * n + j] }
                a[r][m - 1] = 1
                a[m - 1][r] = 1
                a[r][m] = pull[i]
            }
            a[m - 1][m] = total
            guard let x = solve(&a) else { break }
            if let worst = active.indices.min(by: { x[$0] < x[$1] }), x[worst] < 0 {
                active.remove(at: worst)
                if active.count == 1 { best = (0..<n).map { $0 == active[0] ? total : 0 }; break }
                continue
            }
            best = [Double](repeating: 0, count: n)
            for (r, i) in active.enumerated() { best[i] = x[r] }
            // A bone that was left out too early comes back when it would help.
            let gain = (0..<n).filter { !active.contains($0) }.map { i in (i, pull[i] - x[m - 1] - (0..<n).reduce(0) { $0 + g[i * n + $1] * best[$1] }) }.max { $0.1 < $1.1 }
            guard let gain, gain.1 > ease * 1e-6 else { break }
            active.append(gain.0)
        }
        return best
    }

    private static func solve(_ a: inout [[Double]]) -> [Double]? {
        let n = a.count
        for c in 0..<n {
            guard let p = (c..<n).max(by: { abs(a[$0][c]) < abs(a[$1][c]) }), abs(a[p][c]) > 1e-300 else { return nil }
            a.swapAt(c, p)
            for r in (c + 1)..<n where a[r][c] != 0 {
                let f = a[r][c] / a[c][c]
                for k in c...n { a[r][k] -= f * a[c][k] }
            }
        }
        var x = [Double](repeating: 0, count: n)
        for r in stride(from: n - 1, through: 0, by: -1) {
            var sum = a[r][n]
            for k in (r + 1)..<max(n, r + 1) { sum -= a[r][k] * x[k] }
            x[r] = sum / a[r][r]
        }
        return x.allSatisfy(\.isFinite) ? x : nil
    }

    /// Half a millimeter on a grown person: below that, calm weights are worth more than an exact fit.
    private var ease: Double { let small = height * 3e-4; return small * small }

    /// Up to four points for each bone, spread over what it pulls on.
    private struct Sample { let skin: Int, point: Int }

    private func influences(_ skin: Skin, _ point: Int) -> [(bone: Int, weight: Double)] {
        guard let one = skin.binding.vertexWeights[skin.ids[point]] else { return [] }
        var result = [(bone: Int, weight: Double)]()
        for k in one.slots where one.share(k) > 0 {
            let bone = Int(one.joint(k))
            guard bone < rig.joints.count else { continue }
            if let i = result.firstIndex(where: { $0.bone == bone }) { result[i].weight += Double(one.share(k)) } else { result.append((bone, Double(one.share(k)))) }
        }
        let sum = result.reduce(0) { $0 + $1.weight }
        return sum > 0 ? result.map { ($0.bone, $0.weight / sum) } : []
    }

    /// A point that follows more than four bones may go on doing so.
    private func limit(_ skin: Skin, _ point: Int) -> Int { skin.binding.vertexWeights[skin.ids[point]]?.usesMore == true ? VertexSkinInfluence.most : 4 }

    /// New weights for one point, and how far they leave it from its place in the moments that were chosen.
    private func refit(_ skin: Skin, _ point: Int, heirs: [Int: Heirs], locked: Set<Int>) -> (shares: Heirs, error: Double)? {
        let old = influences(skin, point), p = skin.points[point]
        guard old.contains(where: { heirs[$0.bone] != nil }) else { return nil }
        var wish = [Int: Double](), kept = 0.0
        let held = old.filter { locked.contains($0.bone) }, most = limit(skin, point)
        for (bone, weight) in old where !locked.contains(bone) {
            kept += weight
            if let next = heirs[bone] { for heir in next { wish[heir.bone, default: 0] += weight * heir.share } } else { wish[bone, default: 0] += weight }
        }
        var bones = wish.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(most * 2).map(\.key)
        let places = fitting.map { m in old.reduce(V.zero) { $0 + m[$1.bone].transformPoint(p) * $1.weight } }
        func way(_ bone: Int) -> [V] { fitting.indices.map { fitting[$0][bone].transformPoint(p) - places[$0] } }
        let fixed: [V]? = held.isEmpty ? nil : { let ways = held.map { way($0.bone) }; return fitting.indices.map { f in zip(held, ways).reduce(V.zero) { $0 + $1.1[f] * $1.0.weight } } }()
        var ways = bones.map(way), result = [Double]()
        for round in 0..<2 {
            let sum = bones.reduce(0) { $0 + (wish[$1] ?? 0) }
            result = Self.shares(ways, wish: bones.map { (wish[$0] ?? 0) * kept / max(sum, 1e-12) }, total: kept, fixed: fixed, ease: ease)
            let room = most - held.count, order = bones.indices.sorted { (result[$0], bones[$1]) > (result[$1], bones[$0]) }.filter { result[$0] > 1e-3 }
            guard round == 0, order.count > room || order.count < bones.count, let first = order.first else { break }
            let stay = room > 0 ? Array(order.prefix(room)) : [first]
            bones = stay.map { bones[$0] }
            ways = stay.map { ways[$0] }
        }
        var error = 0.0
        for f in fitting.indices {
            var off = fixed?[f] ?? .zero
            for i in bones.indices { off += ways[i][f] * result[i] }
            error = max(error, simd_length(off))
        }
        return (zip(bones, result).map { ($0, $1) } + held.map { ($0.bone, $0.weight) }, error)
    }

    /// Who takes over from a bone: the ones above and below it, and those that share a mesh with it, as far as they move alike.
    private func heirs(of bone: Int, gone: Set<Int>, samples: [Sample], locked: Set<Int>) -> Heirs {
        var near = Set<Int>(), cursor = parents[bone]
        while let one = cursor, gone.contains(one) { cursor = parents[one] }
        if let cursor { near.insert(cursor) }
        var below = [bone]
        while let one = below.popLast() { for (i, parent) in parents.enumerated() where parent == one { if gone.contains(i) { below.append(i) } else { near.insert(i) } } }
        let above = near
        for skin in Set(samples.map(\.skin)) { near.formUnion(skins[skin].bones) }
        near = near.filter { !gone.contains($0) && !locked.contains($0) && $0 != bone }
        if near.isEmpty { near = Set(rig.joints.indices.filter { !gone.contains($0) && !locked.contains($0) && $0 != bone }) }
        guard !near.isEmpty else { return [] }
        let points = samples.isEmpty ? [rest[bone]] : samples.map { skins[$0.skin].points[$0.point] }
        let middle = points.reduce(V.zero, +) / Double(points.count)
        // Moving alike counts most. Among bones that all do, the closer one is the better guess for moves that come later.
        let ranked = near.map { other -> (bone: Int, score: Double) in
            let pair = bone * parents.count + other
            var score = 0.0
            if let known = memory.unlike[pair] { score = known } else {
                for m in fitting { for p in points { score += simd_distance_squared(m[other].transformPoint(p), m[bone].transformPoint(p)) } }
                let far = simd_distance(segment(other, to: middle), middle) * 0.04
                score = score / Double(fitting.count * points.count) + far * far
                memory.unlike[pair] = score
            }
            return (other, score + ease * (above.contains(other) ? 0.5 : 1))
        }.sorted { ($0.score, $0.bone) < ($1.score, $1.bone) }
        let best = Array(ranked.prefix(5)), total = best.reduce(0) { $0 + 1 / ($1.score * $1.score) }
        let wish = best.map { 1 / ($0.score * $0.score) / total }
        let ways = best.map { heir in fitting.flatMap { m in points.map { m[heir.bone].transformPoint($0) - m[bone].transformPoint($0) } } }
        let shares = Self.shares(ways, wish: wish, total: 1, fixed: nil, ease: ease)
        // All of them stay candidates for single points. The shares only say where these start from.
        return zip(best, shares).map { ($0.bone, max($1, 1e-6)) }.sorted { $0.share > $1.share }
    }

    /// The place on a bone that is closest to a point, at rest.
    private func segment(_ bone: Int, to p: V) -> V {
        let a = rest[bone], b = parents.indices.filter { parents[$0] == bone }.map { rest[$0] }.min { simd_distance($0, p) < simd_distance($1, p) } ?? a, way = b - a
        let long = simd_length_squared(way)
        return long > 1e-18 ? a + way * max(0, min(1, simd_dot(p - a, way) / long)) : a
    }

    // MARK: - Choosing

    /// How differently two bones move does not depend on which others are gone, so it is worked out once.
    private final class Memory { var unlike = [Int: Double]() }

    private struct State {
        var gone = Set<Int>(), heirs = [Int: Heirs]()
    }

    private func samples(most: Int) -> [Int: [Sample]] {
        var found = [Int: [(sample: Sample, weight: Double)]]()
        for (s, skin) in skins.enumerated() {
            for i in skin.ids.indices { for (bone, weight) in influences(skin, i) where weight > 0.05 { found[bone, default: []].append((Sample(skin: s, point: i), weight)) } }
        }
        return found.mapValues { all in
            guard all.count > most else { return all.map(\.sample) }
            // The points that depend on the bone most, and some of all the others.
            let strong = all.indices.sorted { (all[$0].weight, $1) > (all[$1].weight, $0) }.prefix(most / 2)
            let rest = stride(from: 0, to: all.count, by: max(1, all.count / (most - most / 2)))
            return Set(strong).union(rest).sorted().map { all[$0].sample }
        }
    }

    private func removing(_ bones: Set<Int>, from state: State, samples: [Int: [Sample]], locked: Set<Int>) throws -> State {
        var next = state
        next.gone.formUnion(bones)
        // Whoever counted on these needs somebody else now.
        for bone in next.gone.sorted() where bones.contains(bone) || state.heirs[bone]?.contains(where: { bones.contains($0.bone) }) == true {
            next.heirs[bone] = heirs(of: bone, gone: next.gone, samples: samples[bone] ?? [], locked: locked)
            if next.heirs[bone]?.isEmpty == true, samples[bone] != nil { throw PolyCoreError.invalidOperation("No bone is left that could take over from “\(rig.joints[bone].name)”.") }
        }
        return next
    }

    /// How far off the surface gets at the worst point. It stops at `enough`: from there on the bone is too dear anyway, and what it found is the least that it costs.
    private func cost(of bone: Int, in state: State, samples: [Int: [Sample]], locked: Set<Int>, enough: Double = .infinity) throws -> Double {
        let next = try removing([bone], from: state, samples: samples, locked: locked)
        var touched = samples[bone] ?? []
        for (other, heirs) in state.heirs where heirs.contains(where: { $0.bone == bone && $0.share > 0.01 }) { touched += samples[other] ?? [] }
        var worst = 0.0
        for sample in touched {
            if let one = refit(skins[sample.skin], sample.point, heirs: next.heirs, locked: locked) { worst = max(worst, one.error) }
            if worst > enough { break }
        }
        return worst
    }

    /// An early choice can look poor once its neighbors are gone too. The bone that is missed most comes back as long as another one can go for less.
    private func improve(_ state: inout State, pool: Set<Int>, prices: inout [Int: Double], open: (Int, Set<Int>) -> Bool, samples: [Int: [Sample]], locked: Set<Int>) throws {
        func missed(_ state: State) -> [(bone: Int, error: Double)] {
            state.gone.map { bone in (bone, (samples[bone] ?? []).reduce(0) { max($0, refit(skins[$1.skin], $1.point, heirs: state.heirs, locked: locked)?.error ?? 0) }) }.sorted { ($0.error, $1.bone) > ($1.error, $0.bone) }
        }
        var here = state, errors = missed(state), best = errors.first?.error ?? 0, seen: Set = [state.gone], still = 0
        // The way to a better choice often leads over one that is no better, so it goes on for a few steps and keeps the best.
        while still < 6, let worst = errors.first?.error, best > height * 1e-5 {
            var next: (state: State, price: Double)?
            for (bone, error) in errors.filter({ pool.contains($0.bone) }).prefix(3) where error > worst * 0.9 {
                if cancelled() { throw CancellationError() }
                let back = try removing(here.gone.subtracting([bone]), from: State(), samples: samples, locked: locked)
                for other in pool.subtracting(back.gone).subtracting([bone]).sorted(by: { (prices[$0] ?? 0, $0) < (prices[$1] ?? 0, $1) }) where open(other, back.gone) && !seen.contains(back.gone.union([other])) {
                    guard (prices[other] ?? 0) * 0.5 < next?.price ?? .infinity else { break }
                    let price = try cost(of: other, in: back, samples: samples, locked: locked, enough: next?.price ?? .infinity)
                    if price < next?.price ?? .infinity { next = (try removing([other], from: back, samples: samples, locked: locked), price) }
                }
            }
            guard let next else { return }
            here = next.state
            seen.insert(here.gone)
            errors = missed(here)
            let now = errors.first?.error ?? 0
            if now < best * 0.99 { (state, best, still) = (here, now, 0) } else { still += 1 }
        }
    }

    /// The bones that go: those that were named, and for each limit the ones that show the least.
    private func choose(_ request: BoneReduction, notes: inout [String]) throws -> (state: State, samples: [Int: [Sample]], locked: Set<Int>) {
        let used = scene.bonesInUse(by: rig), all = Set(rig.joints.map(\.id))
        guard request.remove.isSubset(of: all), request.limits.allSatisfy({ $0.bones.isSubset(of: all) }) else { throw PolyCoreError.invalidOperation("Choose bones of “\(rig.name)”.") }
        guard !request.remove.isEmpty || !request.limits.isEmpty else { throw PolyCoreError.invalidOperation("Choose bones to remove, or say how many may stay.") }
        let refused = rig.joints.filter { request.remove.contains($0.id) }.compactMap { used[$0.id] }
        if let first = refused.first { throw PolyCoreError.invalidOperation(first + (refused.count > 1 ? " \(refused.count - 1) more of these bones are needed too." : "")) }
        guard request.remove.count < rig.joints.count else { throw PolyCoreError.invalidOperation("At least one bone has to stay.") }
        let locked = Set((rig.rigAuthoring?.lockedJoints ?? []).compactMap { index[$0] }), samples = samples(most: 48)
        var state = try removing(Set(request.remove.compactMap { index[$0] }), from: State(), samples: samples, locked: locked)

        let body = rig.bodyBones
        var limits = [(bones: Set<Int>, most: Int)](), spared = [String]()
        for limit in request.limits {
            guard limit.atMost >= 0, !limit.bones.isEmpty else { throw PolyCoreError.invalidOperation("Name bones, and how many of them may stay.") }
            let bones = Set(limit.bones.compactMap { index[$0] }), fixed = limit.bones.filter { (used[$0] != nil || body.contains($0)) && !request.remove.contains($0) }
            if fixed.count > limit.atMost {
                let why = rig.joints.first { fixed.contains($0.id) && used[$0.id] != nil }.flatMap { used[$0.id] } ?? "They belong to the body."
                throw PolyCoreError.invalidOperation("At most \(limit.atMost) cannot be reached: \(fixed.count) of these \(limit.bones.count) bones are needed. \(why)")
            }
            spared += rig.joints.filter { fixed.contains($0.id) }.map(\.name)
            limits.append((bones, limit.atMost))
        }
        let pool = limits.reduce(into: Set<Int>()) { $0.formUnion($1.bones) }.filter { !state.gone.contains($0) && used[rig.joints[$0].id] == nil && !body.contains(rig.joints[$0].id) }
        func open(_ bone: Int, _ gone: Set<Int>) -> Bool { limits.contains { $0.bones.contains(bone) && $0.bones.subtracting(gone).count > $0.most } }
        // Taking one away can only make the next one dearer, so an old price is good enough until the bone is the cheapest.
        var prices = [(bone: Int, price: Double, round: Int)](), round = 0
        for bone in pool.sorted() where open(bone, state.gone) {
            if cancelled() { throw CancellationError() }
            prices.append((bone, try cost(of: bone, in: state, samples: samples, locked: locked), 0))
        }
        var last = Dictionary(uniqueKeysWithValues: prices.map { ($0.bone, $0.price) })
        while true {
            if cancelled() { throw CancellationError() }
            prices.removeAll { !open($0.bone, state.gone) }
            guard let i = prices.indices.min(by: { (prices[$0].price, prices[$1].bone) < (prices[$1].price, prices[$0].bone) }) else { break }
            if prices[i].round == round {
                state = try removing([prices[i].bone], from: state, samples: samples, locked: locked)
                last[prices[i].bone] = prices[i].price
                prices.remove(at: i)
                round += 1
            } else {
                let rival = prices.indices.lazy.filter { $0 != i }.map { prices[$0].price }.min() ?? .infinity
                let price = try cost(of: prices[i].bone, in: state, samples: samples, locked: locked, enough: rival)
                prices[i].price = max(prices[i].price, price)
                // A price that was cut short is a lower bound and gets another look when its turn comes.
                if price <= rival { prices[i].round = round }
                last[prices[i].bone] = prices[i].price
            }
        }
        try improve(&state, pool: pool, prices: &last, open: open, samples: samples, locked: locked)
        if !spared.isEmpty { notes.append("\(spared.count == 1 ? "“\(spared[0])” stays" : "\(spared.count) of the bones stay, such as “\(spared[0])”"), because something needs \(spared.count == 1 ? "it" : "them").") }
        guard !state.gone.isEmpty else { throw PolyCoreError.invalidOperation("There are no more bones than that already.") }
        return (state, samples, locked)
    }

    // MARK: - Doing it

    public func reduce(_ request: BoneReduction) throws -> ReducedBones {
        var notes = [String]()
        let (state, samples, locked) = try choose(request, notes: &notes)
        let gone = Set(state.gone.map { rig.joints[$0].id }), after = try rig.removingBones(gone)
        let number = Dictionary(uniqueKeysWithValues: after.joints.enumerated().map { ($1.id, $0) })
        let renumbered = rig.joints.map { number[$0.id] }

        var bindings = [ObjectID: MeshSkinBinding](), changed = [ObjectID: [Int]](), points = 0
        for skin in skins {
            if cancelled() { throw CancellationError() }
            let count = skin.ids.count
            var made = [VertexSkinInfluence?](repeating: nil, count: count), touched = [Bool](repeating: false, count: count)
            let slices = count < 512 ? 1 : 32
            made.withUnsafeMutableBufferPointer { made in
                touched.withUnsafeMutableBufferPointer { touched in
                    nonisolated(unsafe) let made = made, touched = touched, work = self
                    DispatchQueue.concurrentPerform(iterations: slices) { slice in
                        for i in (count * slice / slices)..<(count * (slice + 1) / slices) {
                            if i % 256 == 0, work.cancelled() { return }
                            guard let old = skin.binding.vertexWeights[skin.ids[i]] else { continue }
                            if let fit = work.refit(skin, i, heirs: state.heirs, locked: locked) {
                                made[i] = Self.packed(fit.shares, renumbered, limit: old.usesMore ? VertexSkinInfluence.most : 4)
                                touched[i] = true
                            } else { made[i] = Self.packed(old, renumbered) }
                        }
                    }
                }
            }
            if cancelled() { throw CancellationError() }
            var binding = skin.binding
            // Weights of points that the mesh no longer has go the same way as the others, so that no number points nowhere.
            binding.vertexWeights = binding.vertexWeights.mapValues { Self.packed($0, renumbered) }
            for (i, id) in skin.ids.enumerated() { if let one = made[i] { binding.vertexWeights[id] = one } }
            bindings[skin.object] = binding
            changed[skin.object] = touched.indices.filter { touched[$0] }
            points += changed[skin.object]?.count ?? 0
        }

        let writer = BoneKeyWriter(before: rig, after: after, gone: gone, height: height)
        let clips = try scene.clips.values.sorted { $0.id < $1.id }.compactMap { clip -> AnimationClip? in
            if cancelled() { throw CancellationError() }
            return try writer.rewritten(clip)
        }
        let command = DocumentCommand.removeBones(BoneRemoval(before: rig, after: after, bindings: bindings, clips: clips, in: scene))
        let result = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot

        let heirs = state.gone.sorted().map { bone in
            ReducedBones.Gone(bone: rig.joints[bone].id, name: rig.joints[bone].name, heirs: samples[bone] == nil ? [] : (state.heirs[bone] ?? []).filter { $0.share > 0.02 }.map { (rig.joints[$0.bone].id, rig.joints[$0.bone].name, $0.share) })
        }
        let shift = isCompared ? try compare(result, after: after, bindings: bindings, changed: changed) : nil
        return ReducedBones(command: command, skeletonID: rig.id, before: rig.joints.count, after: after.joints.count, gone: heirs, points: points, shift: shift, notes: notes)
    }

    private static func packed(_ shares: Heirs, _ renumbered: [Int?], limit: Int) -> VertexSkinInfluence {
        let known = shares.filter { $0.share > 1e-4 && renumbered[$0.bone] != nil }
        if limit > 4, known.count > 4, let more = VertexSkinInfluence(shares: known.map { (bone: UInt16(renumbered[$0.bone]!), share: Float($0.share)) }, limit: limit) { return more }
        var indices = SIMD4<UInt16>.zero, weights = SIMD4<Float>.zero, slot = 0
        for one in shares.sorted(by: { ($0.share, $1.bone) > ($1.share, $0.bone) }) where slot < 4 && one.share > 1e-4 {
            guard let number = renumbered[one.bone] else { continue }
            indices[slot] = UInt16(number)
            weights[slot] = Float(one.share)
            slot += 1
        }
        return VertexSkinInfluence(jointIndices: indices, weights: weights)
    }

    /// The same weights under new numbers, to the last bit.
    private static func packed(_ old: VertexSkinInfluence, _ renumbered: [Int?]) -> VertexSkinInfluence {
        if old.usesMore {
            func number(_ bone: UInt16) -> UInt16? { renumbered.indices.contains(Int(bone)) ? renumbered[Int(bone)].map { UInt16($0) } : nil }
            let left = old.shares.compactMap { one in number(one.bone).map { (bone: $0, share: one.share) } }
            if left.count == old.shares.count { return old.renumbered { number($0) ?? 0 } }
            return VertexSkinInfluence(shares: left, limit: VertexSkinInfluence.most) ?? VertexSkinInfluence()
        }
        var one = old
        for k in 0..<4 {
            let bone = Int(old.jointIndices[k]), number = renumbered.indices.contains(bone) ? renumbered[bone] : nil
            one.jointIndices[k] = UInt16(number ?? 0)
            if number == nil { one.weights[k] = 0 }
        }
        if one.weights.sum() <= 0 { one.weights = [1, 0, 0, 0] }
        return one
    }

    // MARK: - Measuring

    /// Plays every clip again with the new bones, keys and weights, and looks where the surface went.
    private func compare(_ result: DocumentSnapshot, after: SkeletonResource, bindings: [ObjectID: MeshSkinBinding], changed: [ObjectID: [Int]]) throws -> ReducedBones.Shift {
        let now = try Self.moments(of: after, clips: MotionCheck.clips(of: rig, in: scene).compactMap { result.clips[$0.id] }, in: result, cancelled: cancelled)
        guard now.count == moments.count else { throw PolyCoreError.invalidOperation("The clips could not be compared.") }
        // Bones that stay should not move at all. If one does, everything it pulls on is looked at too.
        let old = after.joints.map { index[$0.id] ?? 0 }
        var drift = 0.0
        for (a, b) in zip(moments, now) { for i in old.indices { drift = max(drift, simd_distance(a.bones[old[i]].transformPoint(rest[old[i]]), b.bones[i].transformPoint(rest[old[i]]))) } }
        let everything = drift > height * 1e-5
        let size = scene.rigPlace(of: rig).map { cbrt(abs($0.determinant)) } ?? 1
        var most = (far: 0.0, moment: 0, object: skins.first?.name ?? ""), single = [Double]()
        for skin in skins {
            guard let binding = bindings[skin.object] else { continue }
            let list = everything ? Array(skin.ids.indices) : changed[skin.object] ?? []
            guard !list.isEmpty else { continue }
            let back = skin.world.inverse, usesDual = binding.useDualQuaternion
            let local = list.map { back.transformPoint(skin.points[$0]) }, before = list.map { skin.binding.vertexWeights[skin.ids[$0]] ?? .init() }, later = list.map { binding.vertexWeights[skin.ids[$0]] ?? .init() }
            var far = [Double](repeating: 0, count: list.count), when = [Int](repeating: 0, count: list.count)
            let slices = 32
            far.withUnsafeMutableBufferPointer { far in
                when.withUnsafeMutableBufferPointer { when in
                    nonisolated(unsafe) let far = far, when = when
                    let count = list.count, moments = moments, world = skin.world, cancelled = cancelled
                    let pairs = zip(moments, now).map { a, b in (SkinningEvaluator.BoneMotion(a.bones.map { back * $0 * world }, dual: usesDual), SkinningEvaluator.BoneMotion(b.bones.map { back * $0 * world }, dual: usesDual)) }
                    DispatchQueue.concurrentPerform(iterations: slices) { slice in
                        for (m, pair) in pairs.enumerated() {
                            if cancelled() { return }
                            for i in (count * slice / slices)..<(count * (slice + 1) / slices) {
                                let gap = pair.0.move(local[i], before[i]) - pair.1.move(local[i], later[i]), distance = simd_length(world.transformDirection(gap))
                                if distance > far[i] { far[i] = distance; when[i] = m }
                            }
                        }
                    }
                }
            }
            if cancelled() { throw CancellationError() }
            for i in far.indices where far[i] > most.far { most = (far[i], when[i], skin.name) }
            single += far
        }
        single.sort()
        let moment = moments[most.moment]
        return .init(most: most.far * size, usual: (single.isEmpty ? 0 : single[min(single.count - 1, Int(Double(single.count) * 0.95))]) * size, clip: moment.name, frame: moment.frame, object: most.object,
                     clips: clipCount, frames: moments.count)
    }
}
