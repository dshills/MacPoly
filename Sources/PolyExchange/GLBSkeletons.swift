import Foundation
import PolyCore
import simd

/// Turns the bones of a glTF file into skeletons.
///
/// glTF has no skeletons of its own. A skin lists nodes, and everything above those nodes moves them too.
/// MacPoly keeps a skeleton in world space, so what stands above the first bone has to go into it.
struct GLBSkeletons {
    struct Node {
        var name: String
        var transform: Transform
        var children: [Int]
        /// Whether some animation takes the node away from its rest.
        var moves: Bool
    }

    struct Skin {
        var name: String
        var joints: [Int]
        var binds: [simd_double4x4]
    }

    /// Takes a bone's file values into its skeleton.
    struct Space {
        /// What stands above the first bone and never moves.
        var turn = Quatd.identity
        var offset = SIMD3<Double>.zero
        /// The size of everything above the bone.
        var size = 1.0
        /// What is left of the bone's own scale.
        var ratio = 1.0

        func place(_ v: SIMD3<Double>) -> SIMD3<Double> { offset + direction(v) }
        func direction(_ v: SIMD3<Double>) -> SIMD3<Double> { turn == .identity ? v * size : turn.rotate(v * size) }
        func rotation(_ q: Quatd) -> Quatd { turn == .identity ? q : (turn * q).normalized() ?? q }
        func scale(_ v: SIMD3<Double>) -> SIMD3<Double> { v * ratio }
        func callAsFunction(_ t: Transform) -> Transform { Transform(translation: place(t.translation), rotation: rotation(t.rotation), scale: scale(t.scale)) }
    }

    struct Bone {
        let skeleton: SkeletonID
        let joint: JointID
        let name: String
        /// Its own scale at rest.
        let size: SIMD3<Double>
        let space: Space
    }

    struct Use {
        let skeleton: SkeletonID
        /// Position in the skeleton for every joint of the skin.
        let places: [UInt16]
        /// Where the mesh stands on its own. Nil when it can stay below its node.
        let place: Transform?
        /// Whether it left its node because the node moves.
        let moved: Bool
    }

    private struct Rig {
        var ids: [Int: JointID]
        var binds = [Int: simd_double4x4]()
        let id = SkeletonID()
    }

    private struct Group {
        var name: String
        var joints: [Int]
        var rigs = [Rig]()
    }

    private(set) var skeletons = [SkeletonResource]()
    private(set) var bones = [Int: [Bone]]()
    /// By mesh node.
    private(set) var uses = [Int: Use]()
    /// Everything that a skeleton holds, or that only held one.
    private(set) var taken = Set<Int>()
    private(set) var notes = [String]()

    private let nodes: [Node]
    private var parents = [Int: Int]()
    private var worlds: [simd_double4x4]
    private var spaces = [Int: Space]()
    /// The size that every bone passes on to the bones below it.
    private var carried = [Int: Double]()

    /// `meshes` are the nodes with a skinned mesh. A file with only motion has no skins, so its moving nodes are the bones.
    init(nodes: [Node], skins: [Skin], meshes: [(node: Int, skin: Int)], onlyMotion: Bool) throws {
        self.nodes = nodes
        for (i, node) in nodes.enumerated() { for child in node.children { parents[child] = i } }
        worlds = nodes.map(\.transform.matrix)
        for i in nodes.indices {
            var above = parents[i]
            while let next = above { worlds[i] = nodes[next].transform.matrix * worlds[i]; above = parents[next] }
        }

        var joints = Set(skins.flatMap(\.joints))
        if joints.isEmpty, onlyMotion { joints = movingBones() }
        guard !joints.isEmpty else { return }
        // A plain node between two bones is a bone too.
        for joint in joints {
            var path = [Int](), above = parents[joint]
            while let next = above {
                if joints.contains(next) { joints.formUnion(path); break }
                path.append(next)
                above = parents[next]
            }
        }
        // So is a holder that moves, or that stretches what it holds. Any other holder goes into the first bone.
        var holders = Set<Int>()
        for joint in joints where parents[joint].map(joints.contains) != true {
            var path = [Int](), last = 0, above = parents[joint]
            while let next = above {
                path.append(next)
                if nodes[next].moves || Self.size(nodes[next].transform.scale) == nil { last = path.count }
                above = parents[next]
            }
            holders.formUnion(path.prefix(last))
        }
        let bones = joints
        joints.formUnion(holders)

        var group = [Int: Int]()
        func root(_ i: Int) -> Int {
            var i = i
            while let next = group[i], next != i { i = next }
            return i
        }
        func join(_ a: Int, _ b: Int) {
            let a = root(a), b = root(b)
            if a != b { group[max(a, b)] = min(a, b) }
        }
        for joint in joints { group[joint] = joint }
        for joint in joints { if let above = parents[joint], joints.contains(above) { join(above, joint) } }
        for skin in skins { for joint in skin.joints.dropFirst() { join(skin.joints[0], joint) } }
        if skins.isEmpty {
            // Without skins, bones side by side below one node are the best sign of one skeleton.
            var first = [Int: Int]()
            for joint in joints.sorted() where parents[joint].map(joints.contains) != true {
                let above = parents[joint] ?? -1
                if let sibling = first[above] { join(sibling, joint) } else { first[above] = joint }
            }
        }

        // The order of the first skin stays, because other programs may count on it.
        var groups = [Group](), groupOf = [Int: Int]()
        func add(_ joint: Int, _ name: String) {
            let top = root(joint)
            if let known = groupOf[top] { if !groups[known].joints.contains(joint) { groups[known].joints.append(joint) }; return }
            groupOf[top] = groups.count
            groups.append(Group(name: name, joints: [joint]))
        }
        var listed = Set<Int>()
        for skin in skins { for joint in skin.joints where listed.insert(joint).inserted { add(joint, skin.name) } }
        for joint in joints.sorted() where listed.insert(joint).inserted { add(joint, "") }

        for index in groups.indices {
            let members = Set(groups[index].joints)
            guard members.count <= Int(UInt16.max) else { throw ExchangeError.invalidInput("A skeleton has more than 65,535 joints.") }
            for joint in ordered(members) { spaces[joint] = space(of: joint, isHolder: !bones.contains(joint)) }
            if groups[index].name.isEmpty {
                let top = groups[index].joints.first { parents[$0].map(members.contains) != true } ?? groups[index].joints[0]
                groups[index].name = parents[top].map { nodes[$0].name }.flatMap { $0.isEmpty ? nil : $0 } ?? nodes[top].name
            }
        }
        for mesh in meshes {
            guard let top = skins[mesh.skin].joints.first.map(root), let index = groupOf[top] else { continue }
            uses[mesh.node] = try bind(mesh.node, skins[mesh.skin], to: &groups[index])
        }
        var names = UniqueNameAllocator()
        for group in groups { try build(group, names: &names) }

        taken = joints
        for joint in joints {
            var above = parents[joint]
            while let next = above, taken.insert(next).inserted { above = parents[next] }
        }
    }

    // MARK: - Bones

    /// One size for all three axes, if the scale has one.
    private static func size(_ scale: SIMD3<Double>) -> Double? {
        let size = (scale.x + scale.y + scale.z) / 3
        return size > 0 && simd_reduce_max(abs(scale - SIMD3(repeating: size))) <= 1e-5 * size ? size : nil
    }

    /// Everything below a still top node, if at least two moving nodes hang together.
    private func movingBones() -> Set<Int> {
        let chained = nodes.indices.contains { i in
            guard nodes[i].moves else { return false }
            var above = parents[i]
            while let next = above { if nodes[next].moves { return true }; above = parents[next] }
            return false
        }
        guard chained else { return [] }
        var result = Set<Int>()
        func collect(_ i: Int) -> Bool {
            var found = nodes[i].moves
            for child in nodes[i].children where collect(child) { found = true }
            return found
        }
        func add(_ i: Int) { result.insert(i); nodes[i].children.forEach(add) }
        for i in nodes.indices where parents[i] == nil && collect(i) {
            if nodes[i].moves { add(i) } else { nodes[i].children.filter(collect).forEach(add) }
        }
        return result
    }

    /// Parents before children.
    private func ordered(_ members: Set<Int>) -> [Int] {
        var result = [Int](), open = members.filter { parents[$0].map(members.contains) != true }.sorted(by: >)
        while let next = open.popLast() {
            result.append(next)
            open += nodes[next].children.filter(members.contains).reversed()
        }
        return result
    }

    /// A bone keeps its own scale. A holder passes its size on, so that bones stand in metres.
    private mutating func space(of joint: Int, isHolder: Bool) -> Space {
        var result = Space()
        if let above = parents[joint].flatMap({ carried[$0] }) { result.size = above } else {
            var next = parents[joint]
            while let i = next {
                let t = nodes[i].transform, size = Self.size(t.scale) ?? 1
                result.offset = t.translation + t.rotation.rotate(result.offset * size)
                result.turn = (t.rotation * result.turn).normalized() ?? result.turn
                result.size *= size
                next = parents[i]
            }
        }
        if isHolder, let size = Self.size(nodes[joint].transform.scale) { result.ratio = 1 / size }
        carried[joint] = result.size / result.ratio
        return result
    }

    // MARK: - Skins

    /// Two places are the same if they differ by no more than single precision explains.
    private static func matches(_ a: simd_double4x4, _ b: simd_double4x4) -> Bool {
        func size(_ m: simd_double4x4) -> Double { max(simd_reduce_max(abs(m.columns.0)), simd_reduce_max(abs(m.columns.1)), simd_reduce_max(abs(m.columns.2)), simd_reduce_max(abs(m.columns.3))) }
        return a.distance(to: b) <= 1e-4 * max(size(a), size(b), 1e-3)
    }

    private func moves(_ node: Int) -> Bool {
        var next: Int? = node
        while let i = next { if nodes[i].moves { return true }; next = parents[i] }
        return false
    }

    /// A skinned mesh stands where its bones say, wherever its node is. Here the object has a place too,
    /// so this finds one that suits the bind matrices, or makes another copy of the skeleton.
    private mutating func bind(_ node: Int, _ skin: Skin, to group: inout Group) throws -> Use {
        let own = worlds[node], count = skin.joints.count
        let targets = (0..<count).map { i in
            let size = carried[skin.joints[i]] ?? 1
            return size == 1 ? skin.binds[i] : simd_double4x4(diagonal: [size, size, size, 1]) * skin.binds[i]
        }
        func usable(_ m: simd_double4x4) -> Bool { m.isFinite && m.inverse.isFinite && abs(m.determinant) > 1e-30 && (try? Transform.decompose(matrix: m)) != nil }

        var chosen: (rig: Int, space: simd_double4x4)?
        for (number, rig) in group.rigs.enumerated() {
            let shared = (0..<count).filter { rig.binds[skin.joints[$0]] != nil }
            var space = own
            if let first = shared.first, !shared.allSatisfy({ Self.matches(rig.binds[skin.joints[$0]]! * own, targets[$0]) }) { space = rig.binds[skin.joints[first]]!.inverse * targets[first] }
            guard usable(space), shared.allSatisfy({ Self.matches(rig.binds[skin.joints[$0]]! * space, targets[$0]) }) else { continue }
            chosen = (number, space)
            break
        }
        if chosen == nil {
            // The bones at rest usually hold the mesh in one place. That place looks right without any motion.
            let rests = (0..<count).map { rest(skin.joints[$0]) * targets[$0] }
            let common = rests.first.flatMap { first in rests.allSatisfy { Self.matches($0, first) } && usable(first) ? first : nil }
            guard let space = common.map({ Self.matches($0, own) ? own : $0 }) ?? (usable(own) ? own : nil) else {
                throw ExchangeError.invalidInput("‘\(nodes[node].name)’ has an unusable bind matrix.")
            }
            group.rigs.append(Rig(ids: Dictionary(uniqueKeysWithValues: group.joints.map { ($0, JointID()) })))
            chosen = (group.rigs.count - 1, space)
        }
        let (number, space) = chosen!, back = space.inverse
        for i in 0..<count where group.rigs[number].binds[skin.joints[i]] == nil {
            let value = targets[i] * back
            guard value.isFinite else { throw ExchangeError.invalidInput("‘\(nodes[node].name)’ has an unusable bind matrix for ‘\(nodes[skin.joints[i]].name)’.") }
            group.rigs[number].binds[skin.joints[i]] = value
        }
        let places = Dictionary(uniqueKeysWithValues: group.joints.enumerated().map { ($1, UInt16($0)) }), moved = moves(node)
        return Use(skeleton: group.rigs[number].id, places: skin.joints.map { places[$0]! },
                   place: moved || space != own ? try Transform.decompose(matrix: space) : nil, moved: moved)
    }

    /// Where a bone stands at rest, without the size of its holders.
    private func rest(_ joint: Int) -> simd_double4x4 {
        var result = spaces[joint]!(nodes[joint].transform).matrix, above = parents[joint]
        while let next = above, let space = spaces[next] {
            result = space(nodes[next].transform).matrix * result
            above = parents[next]
        }
        return result
    }

    // MARK: - Result

    private mutating func build(_ group: Group, names: inout UniqueNameAllocator) throws {
        let rigs = group.rigs.isEmpty ? [Rig(ids: Dictionary(uniqueKeysWithValues: group.joints.map { ($0, JointID()) }))] : group.rigs
        let rests = Dictionary(uniqueKeysWithValues: group.joints.map { ($0, rest($0)) }), members = Set(group.joints)
        var lengths = [Int: Double]()
        for joint in ordered(members) {
            let head = rests[joint]!.columns.3
            let reach = nodes[joint].children.first(where: members.contains).map { simd_distance(rests[$0]!.columns.3, head) } ?? 0
            lengths[joint] = reach.isFinite && reach > 1e-4 ? reach : parents[joint].flatMap { lengths[$0] }.map { $0 / 2 } ?? 0.5
        }
        let title = names.allocate(group.name, fallback: "Skeleton")
        for (copy, rig) in rigs.enumerated() {
            var titles = UniqueNameAllocator()
            let joints = group.joints.map { joint in
                JointNode(id: rig.ids[joint]!, name: titles.allocate(nodes[joint].name, fallback: "Joint"), parentJointID: parents[joint].flatMap { rig.ids[$0] },
                          restLocalTransform: spaces[joint]!(nodes[joint].transform), inverseBindMatrix: rig.binds[joint] ?? rests[joint]!.inverse, boneLength: lengths[joint]!)
            }
            let skeleton = SkeletonResource(id: rig.id, name: copy == 0 ? title : names.allocate("\(title) \(copy + 1)", fallback: "Skeleton"), joints: joints)
            try skeleton.validateRig()
            skeletons.append(skeleton)
            for joint in group.joints { bones[joint, default: []].append(Bone(skeleton: rig.id, joint: rig.ids[joint]!, name: nodes[joint].name, size: spaces[joint]!(nodes[joint].transform).scale, space: spaces[joint]!)) }
        }
        if rigs.count > 1 {
            notes.append("Meshes on ‘\(title)’ were bound in different poses, so the skeleton was copied \(rigs.count - 1) times. The copies move together.")
        }
    }
}

/// Curved turns. glTF curves the four numbers of a rotation one by one.
enum GLBCubicTurns {
    /// The keys, and every frame between two of them.
    static func sampled(_ times: [Double], _ values: [SIMD4<Double>], fps: Int, clip: String) throws -> [(Double, SIMD4<Double>)] {
        guard (times.last ?? 0) * Double(fps) <= Double(MotionClip.maximumFrames) else {
            throw ExchangeError.invalidInput("‘\(clip)’ is longer than 100,000 frames. Shorten it, or import the file without animation.")
        }
        var result = [(Double, SIMD4<Double>)]()
        for k in times.indices {
            result.append((times[k], values[k * 3 + 1]))
            guard k + 1 < times.count, times[k + 1] > times[k] else { continue }
            let a = values[k * 3 + 1], out = values[k * 3 + 2], into = values[k * 3 + 3], b = values[k * 3 + 4], span = times[k + 1] - times[k]
            var frame = (times[k] * Double(fps) + 1e-3).rounded(.down) + 1
            while frame / Double(fps) < times[k + 1] - 1e-3 / Double(fps) {
                let u = (frame / Double(fps) - times[k]) / span, u2 = u * u, u3 = u2 * u
                var value = a * (2 * u3 - 3 * u2 + 1)
                value += out * (span * (u3 - 2 * u2 + u))
                value += b * (3 * u2 - 2 * u3)
                value += into * (span * (u3 - u2))
                result.append((frame / Double(fps), value))
                frame += 1
            }
        }
        return result
    }
}
