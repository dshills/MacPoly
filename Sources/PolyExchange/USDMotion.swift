import Foundation
import PolyCore
import simd

/// Values that change over time, read when they are needed.
final class USDSamples {
    typealias Property = USDPrim.Property

    private let layer: USDReader
    private var lists = [Int: [(time: Double, value: Range<Int>)]]()
    private var changes = [Int: Bool]()
    /// The last values that were parsed. Neighbouring frames ask for the same ones.
    private var parsed = [Int: [Double]](), held = 0

    init(_ layer: USDReader) { self.layer = layer }

    /// Samples in order of time.
    func list(_ property: Property) -> [(time: Double, value: Range<Int>)] {
        guard let range = property.samples else { return [] }
        if let known = lists[range.lowerBound] { return known }
        let result = layer.samples(range).sorted { $0.time < $1.time }
        lists[range.lowerBound] = result
        return result
    }

    /// Whether the value is ever different.
    func varies(_ property: Property) -> Bool {
        guard let range = property.samples else { return false }
        if let known = changes[range.lowerBound] { return known }
        let all = list(property), result = all.dropFirst().contains { !layer.same($0.value, all[0].value) }
        changes[range.lowerBound] = result
        return result
    }

    /// A constant sample can override the untimed pose at every numeric time.
    /// Compare numbers when the default and sample have different spellings.
    func needsTransformSampling(_ property: Property) -> Bool {
        guard property.samples != nil else { return false }
        if varies(property) { return true }
        guard let value = property.value, let first = list(property).first else { return false }
        return !layer.same(value, first.value) && numbers(value) != numbers(first.value)
    }

    /// A sampled scalar contributes times if it changes or overrides its default.
    /// Compare values so that e.g. 5 and 5.0 do not extend another track's range.
    func scalarMotion(_ property: Property) -> (times: [(time: Double, value: Range<Int>)], varying: Bool)? {
        let times = list(property)
        guard let first = times.first else { return nil }
        func scalar(_ range: Range<Int>) -> Double? { layer.numbers(range, limit: 1).first }
        let value = scalar(first.value)
        if times.dropFirst().contains(where: { !layer.same(first.value, $0.value) && scalar($0.value) != value }) {
            return (times, true)
        }
        guard let rest = property.value, scalar(rest) != value else { return nil }
        return (times, false)
    }

    /// Meshes can share one animation and use different subsets of its weight array.
    /// Compare each sampled array once, including a held override of the untimed pose.
    func changedWeights(_ property: Property, mapped: Set<Int>) -> Set<Int> {
        let times = list(property)
        guard !times.isEmpty, let last = mapped.max(), let rest = numbers(property, at: nil) else { return [] }
        let indices = mapped.sorted()
        var changed = Set<Int>(), shortest = rest.count
        for sample in times {
            let values = layer.numbers(sample.value, limit: last + 1)
            shortest = min(shortest, values.count)
            for index in indices {
                guard index < values.count else { break }
                if weight(values, index) != weight(rest, index) { changed.insert(index) }
            }
            if changed.count == mapped.count { break }
        }
        // A missing entry has weight zero. Check a short tail once, even for many sparse samples.
        for index in indices where index >= shortest && weight(rest, index) != 0 { changed.insert(index) }
        return changed
    }

    private func weight(_ values: [Double], _ index: Int) -> Double {
        values.indices.contains(index) && values[index].isFinite ? values[index] : 0
    }

    /// Interpolate only the requested weight. Like numbers(_:at:), hold arrays of unequal length.
    func weight(_ property: Property, index: Int, at time: Double) -> Double {
        guard let (low, high, share) = around(property, time) else { return 0 }
        let a = numbers(low)
        guard share > 0, low != high, case let b = numbers(high), a.count == b.count,
              a.indices.contains(index) else { return weight(a, index) }
        let value = a[index] + (b[index] - a[index]) * share
        return value.isFinite ? value : 0
    }

    private func numbers(_ range: Range<Int>) -> [Double] {
        if let known = parsed[range.lowerBound] { return known }
        let result = layer.numbers(range, limit: .max)
        if held + result.count > 8_000_000 || parsed.count > 20_000 { parsed = [:]; held = 0 }
        parsed[range.lowerBound] = result
        held += result.count
        return result
    }

    /// The samples around a time, and how far between them it is.
    func around(_ property: Property, _ time: Double) -> (low: Range<Int>, high: Range<Int>, share: Double)? {
        let all = list(property)
        guard let first = all.first, let last = all.last else { return nil }
        if time <= first.time { return (first.value, first.value, 0) }
        if time >= last.time { return (last.value, last.value, 0) }
        var low = 0, high = all.count - 1
        while high - low > 1 { let mid = (low + high) / 2; if all[mid].time <= time { low = mid } else { high = mid } }
        return (all[low].value, all[high].value, (time - all[low].time) / (all[high].time - all[low].time))
    }

    /// All numbers of a value. Between samples they blend evenly, and quaternions (real part first) turn evenly.
    /// Without a time this is the value that stands still, or else the first sample.
    func numbers(_ property: Property, at time: Double?, turns: Bool = false) -> [Double]? {
        guard let time, let (low, high, share) = around(property, time) else {
            return (property.value ?? property.samples.flatMap(layer.firstSample)).map(numbers)
        }
        let a = numbers(low)
        guard share > 0, low != high, case let b = numbers(high), a.count == b.count else { return a }
        guard turns, a.count % 4 == 0 else { return zip(a, b).map { $0 + ($1 - $0) * share } }
        var result = [Double]()
        result.reserveCapacity(a.count)
        for i in stride(from: 0, to: a.count, by: 4) {
            let from = Quatd(x: a[i + 1], y: a[i + 2], z: a[i + 3], w: a[i]), to = Quatd(x: b[i + 1], y: b[i + 2], z: b[i + 3], w: b[i])
            let turn = Quatd.slerp(from, to, t: share)
            result += [turn.w, turn.x, turn.y, turn.z]
        }
        return result
    }
}

/// Moving objects, skeletons and shape keys.
extension USDSceneBuilder {
    /// One prim of the scene, so that its place can be found at any time.
    struct Place {
        let node: Node
        let parent: Int?
        var object: ObjectID?
        var moves = false
    }

    /// Which skeleton a mesh follows, and which motion a skeleton plays. Prims pass both on to what is inside them.
    struct SkinSource {
        var skeleton: String?
        var animation: String?

        func below(_ node: Node, _ layer: USDReader) -> SkinSource {
            func path(_ key: String) -> String? { node.property(key)?.value.flatMap { layer.enclosed($0, "<", ">") } }
            return SkinSource(skeleton: path("skel:skeleton") ?? skeleton, animation: path("skel:animationSource") ?? animation)
        }
    }

    /// A mesh that waits for its skeleton.
    struct Skinned {
        let place: Int
        let content: Node
        let title: String
        let binding: String?
        let source: SkinSource
    }

    /// A camera or light whose settings may change.
    struct Setting {
        let object: ObjectID
        let content: Node
    }

    /// A mesh or curve whose points move on their own.
    struct Mover {
        let object: ObjectID
        let mesh: MeshID
        let content: Node
        /// The point of the file behind each vertex.
        let points: [Int]?
        let strand: CurveSet.Strand?
    }

    struct ShapeWeight {
        let object: ObjectID
        let key: ShapeKeyID
        let property: USDPrim.Property
        let index: Int
    }

    struct Rig {
        let place: Int
        let source: SkinSource
        let id = SkeletonID()
        var joints = [JointID]()
        /// The file's names, parents first.
        var paths = [String]()
        var parents = [Int?]()
        var rest = [simd_double4x4]()
        var bind = [simd_double4x4]()
        var animation: Node?
        var animationJointCount = 0
        /// Place in the animation of each joint.
        var channels = [Int?]()
        var motionProperties = [USDPrim.Property]()
        var moves: Bool { !motionProperties.isEmpty }
        /// Programs without rigs write a skeleton of one still joint just to carry shape keys.
        var isStandIn = false
        /// The world matrix of the skeleton when it stands still.
        var space = matrix_identity_double4x4
        var restJoints = [simd_double4x4]()

        func title(_ joint: Int) -> String { paths[joint].split(separator: "/").last.map(String.init) ?? "" }

        init(place: Int, source: SkinSource) {
            self.place = place
            self.source = source
        }
    }

    // MARK: - Places

    /// World matrix of a prim in the document.
    func world(_ index: Int, at time: Double?, worlds: inout [Int: simd_double4x4]) -> simd_double4x4 {
        if let known = worlds[index] { return known }
        let own = placement(places[index].node, at: time), parent = places[index].parent
        let result = (own.resets ? up : parent.map { world($0, at: time, worlds: &worlds) } ?? up) * own.matrix
        worlds[index] = result
        return result
    }

    /// The transform of a prim's object below its parent.
    func local(_ index: Int, at time: Double?, worlds: inout [Int: simd_double4x4]) -> (transform: Transform, sheared: Bool, moves: Bool) {
        let own = placement(places[index].node, at: time)
        if let parent = places[index].parent {
            if let exact = own.exact { return (exact, false, own.moves) }
            let whole = own.resets ? world(parent, at: time, worlds: &worlds).inverse * up * own.matrix : own.matrix
            if let exact = own.withAuthoredScale(whole) { return (exact, false, own.moves) }
            let parts = FBXImporter.parts(whole)
            return (parts.transform, parts.sheared && Self.slant(whole) > 1e-3, own.moves)
        }
        if up == matrix_identity_double4x4, let exact = own.exact { return (exact, false, own.moves) }
        let whole = up * own.matrix
        if let exact = own.withAuthoredScale(whole) { return (exact, false, own.moves) }
        let parts = FBXImporter.parts(whole)
        return (parts.transform, parts.sheared && Self.slant(own.matrix) > 1e-3, own.moves)
    }

    /// How far the axes are from right angles. Blending two matrices slants them a little, which nobody can see.
    static func slant(_ matrix: simd_double4x4) -> Double {
        let m = matrix.upperLeft3x3, axes = [m.columns.0, m.columns.1, m.columns.2].map { simd_length($0) > 1e-12 ? simd_normalize($0) : .zero }
        return max(abs(simd_dot(axes[0], axes[1])), abs(simd_dot(axes[1], axes[2])), abs(simd_dot(axes[0], axes[2])))
    }

    /// Whether anything above a prim, or the prim itself, moves.
    private func carrier(_ index: Int) -> Int? {
        var current: Int? = index
        while let place = current {
            // A skeleton has no object, so nobody asked it yet.
            let own = placement(places[place].node)
            if own.moves { return place }
            if own.resets { return nil }
            current = places[place].parent
        }
        return nil
    }

    private func isAbove(_ above: Int, _ index: Int) -> Bool {
        var current: Int? = index
        while let place = current { if place == above { return true }; current = places[place].parent }
        return false
    }

    /// Names what changes over time and has no counterpart here.
    mutating func reportChanges(_ node: Node, title: String) {
        let read: Set = ["points", "normals", "extent", "velocities", "accelerations", "focalLength", "horizontalAperture", "verticalAperture", "horizontalApertureOffset", "verticalApertureOffset", "focusDistance", "fStop", "inputs:intensity", "intensity", "inputs:exposure", "exposure"]
        for prim in node.prims { for (key, property) in prim.properties where !key.hasPrefix("xformOp") && !read.contains(key) && samples.varies(property) {
            omit(key == "visibility" ? "Objects do not appear or disappear over time here, so this was left out" : "Changes of ‘\(key)’ over time were left out", title)
        } }
    }

    // MARK: - Skeletons

    private func matrices(_ node: Node, _ key: String) -> [simd_double4x4] {
        guard let n = node.property(key).flatMap({ samples.numbers($0, at: nil) }), n.count % 16 == 0, n.allSatisfy(\.isFinite) else { return [] }
        return stride(from: 0, to: n.count, by: 16).map { i in
            simd_double4x4(columns: ([n[i], n[i + 1], n[i + 2], n[i + 3]], [n[i + 4], n[i + 5], n[i + 6], n[i + 7]], [n[i + 8], n[i + 9], n[i + 10], n[i + 11]],
                                     [n[i + 12] * unit, n[i + 13] * unit, n[i + 14] * unit, n[i + 15]]))
        }
    }

    /// Only joints in this skeleton can activate a sampled array. A constant sample
    /// can replace an explicit default even when there is just one time code.
    private func jointMotion(_ rig: Rig) -> [USDPrim.Property] {
        let mapped = rig.channels.compactMap { $0 }
        guard !mapped.isEmpty, let motion = rig.animation else { return [] }
        let inputs = [("translations", 3), ("rotations", 4), ("scales", 3)]
        // A component missing at every time leaves the skeleton at rest.
        // Morph weights are independent of the joint arrays.
        guard inputs.allSatisfy({ key, _ in motion.property(key).flatMap(current) != nil }) else { return [] }
        let sampleOnly = inputs.compactMap { key, _ in motion.property(key) }.filter { $0.value == nil }

        // With incomplete defaults, compare sampled components to the mapped
        // skeleton rest pose. An unrelated held array must not extend the clip.
        var restByChannel = [Int: Transform]()
        if !sampleOnly.isEmpty {
            for (joint, channel) in rig.channels.enumerated() {
                if let channel { restByChannel[channel] = try? Transform.decompose(matrix: rig.rest[joint]) }
            }
        }
        let active: [USDPrim.Property] = inputs.compactMap { key, width in
            guard let property = motion.property(key), property.samples != nil,
                  let reference = current(property), let rest = samples.numbers(property, at: nil) else { return nil }
            guard rest.count == rig.animationJointCount * width else { return samples.varies(property) ? property : nil }
            for sample in samples.list(property) {
                if sampleOnly.isEmpty && layer.same(sample.value, reference) { continue }
                let values = layer.numbers(sample.value, limit: rest.count + 1)
                guard values.count == rest.count else { return samples.varies(property) ? property : nil }
                for index in mapped {
                    let i = index * width
                    let local = restByChannel[index]
                    if width == 4 {
                        // Both signs describe the same turn.
                        func turn(_ a: [Double]) -> SIMD4<Double> {
                            (Quatd(x: a[i + 1], y: a[i + 2], z: a[i + 3], w: a[i]).normalized() ?? .identity).xyzw
                        }
                        let a = local?.rotation.xyzw ?? turn(rest), b = turn(values)
                        if a != b && a != -b { return property }
                    } else {
                        let value = SIMD3(values[i], values[i + 1], values[i + 2])
                        if let local {
                            let differs = key == "translations" ? value * unit != local.translation : value != local.scale
                            if differs { return property }
                        } else if value != SIMD3(rest[i], rest[i + 1], rest[i + 2]) { return property }
                    }
                }
            }
            return nil
        }

        // Even an unchanged sample-only component can complete the numeric
        // pose and expose a different constant in one of the other components.
        guard !sampleOnly.isEmpty, !active.contains(where: samples.varies) else { return active }
        let held = jointWorlds(rig, at: 0, space: rig.space)
        guard held.indices.contains(where: { held[$0].distance(to: rig.restJoints[$0]) > 1e-9 }) else { return [] }
        return active.isEmpty ? sampleOnly : active
    }

    mutating func addRigs() throws {
        var names = UniqueNameAllocator(), kept = [Rig]()
        for var rig in rigs {
            try Task.checkCancellation()
            let node = places[rig.place].node, paths = words(node, "joints"), name = node.prim.name
            guard !paths.isEmpty else { continue }
            var rest = matrices(node, "restTransforms"), bind = matrices(node, "bindTransforms")
            guard paths.count <= ScenePhysics.maximumJoints, Set(paths).count == paths.count, bind.count == paths.count || rest.count == paths.count else {
                warn("The skeleton ‘\(name)’ is damaged: its joints do not match its bind pose. It was left out.")
                continue
            }
            // Parents come first here, whatever the file does.
            let order = paths.indices.sorted { (paths[$0].split(separator: "/").count, $0) < (paths[$1].split(separator: "/").count, $1) }
            rig.paths = order.map { paths[$0] }
            let slots = Dictionary(uniqueKeysWithValues: rig.paths.enumerated().map { ($1, $0) })
            rig.parents = rig.paths.map { path in
                var above = Substring(path)
                while let slash = above.lastIndex(of: "/") {
                    above = above[..<slash]
                    if let parent = slots[String(above)] { return parent }
                }
                return nil
            }
            rest = rest.count == paths.count ? order.map { rest[$0] } : []
            bind = bind.count == paths.count ? order.map { bind[$0] } : []
            if rest.isEmpty { rest = rig.parents.enumerated().map { joint, parent in (parent.map { bind[$0].inverse } ?? matrix_identity_double4x4) * bind[joint] } }
            if bind.isEmpty { for (joint, parent) in rig.parents.enumerated() { bind.append((parent.map { bind[$0] } ?? matrix_identity_double4x4) * rest[joint]) } }
            (rig.rest, rig.bind) = (rest, bind)
            rig.joints = rest.map { _ in JointID() }
            rig.channels = rest.map { _ in nil }
            if let motion = rig.source.animation.flatMap(locate), motion.type == "SkelAnimation" {
                rig.animation = motion
                let paths = words(motion, "joints")
                for (channel, path) in paths.enumerated() { if let joint = slots[path] { rig.channels[joint] = channel } }
                rig.animationJointCount = paths.count
            }
            rig.space = world(rig.place, at: nil, worlds: &restWorlds)
            rig.restJoints = jointWorlds(rig, at: nil, space: rig.space)
            rig.motionProperties = jointMotion(rig)
            rig.isStandIn = rig.joints.count == 1 && !rig.moves
            guard !rig.isStandIn else { kept.append(rig); continue }

            let rigid = rig.restJoints.map(\.rigid)
            var joints = [JointNode](), titles = UniqueNameAllocator(), lengths = [Double]()
            for (joint, path) in rig.paths.enumerated() {
                let parent = rig.parents[joint]
                let reach = rig.parents.indices.filter { rig.parents[$0] == joint }.map { simd_distance(rigid[$0].columns.3, rigid[joint].columns.3) }.max() ?? 0
                lengths.append(reach > 1e-6 ? reach : (parent.map { lengths[$0] } ?? 0.2) / 2)
                // The bone's constant scale has no place in a rigid joint, so it moves into the bind matrix.
                let inverse = rigid[joint].inverse * rig.restJoints[joint] * rig.bind[joint].inverse * rig.space.inverse
                joints.append(JointNode(id: rig.joints[joint], name: titles.allocate(path.split(separator: "/").last.map(String.init) ?? path, fallback: "Joint"),
                                        parentJointID: parent.map { rig.joints[$0] }, restLocalTransform: FBXImporter.parts((parent.map { rigid[$0].inverse } ?? matrix_identity_double4x4) * rigid[joint]).transform,
                                        inverseBindMatrix: inverse, boneLength: lengths[joint]))
            }
            // The group around a skeleton usually has the better name.
            let title = ["Skel", "Skeleton", "skeleton"].contains(name) ? places[rig.place].parent.map { places[$0].node.prim.name } ?? name : name
            let made = SkeletonResource(id: rig.id, name: names.allocate(title, fallback: "Skeleton"), joints: joints)
            guard joints.allSatisfy({ $0.inverseBindMatrix.isFinite }), (try? made.validateRig()) != nil else {
                warn("The skeleton ‘\(name)’ is damaged: its bind pose cannot be used. It was left out.")
                continue
            }
            snapshot.skeletons[made.id] = made
            kept.append(rig)
        }
        rigs = kept
    }

    /// World matrices of the joints, with any scale they have.
    private func jointWorlds(_ rig: Rig, at time: Double?, space: simd_double4x4) -> [simd_double4x4] {
        var moves = [Double](), turns = [Double](), sizes = [Double]()
        if let motion = rig.animation {
            func read(_ key: String, turns: Bool = false) -> [Double] {
                // UsdSkel requires all three defaults for an untimed pose.
                guard let property = motion.property(key), time != nil || property.value != nil else { return [] }
                return samples.numbers(property, at: time, turns: turns) ?? []
            }
            (moves, turns, sizes) = (read("translations"), read("rotations", turns: true), read("scales"))
        }
        // The format wants all three or none.
        let count = rig.animationJointCount
        let valid = count > 0 && moves.count == count * 3 && turns.count == count * 4 && sizes.count == count * 3
        var result = [simd_double4x4]()
        for (joint, parent) in rig.parents.enumerated() {
            var local = rig.rest[joint]
            if valid, let i = rig.channels[joint], i < count {
                let turn = Quatd(x: turns[i * 4 + 1], y: turns[i * 4 + 2], z: turns[i * 4 + 3], w: turns[i * 4]).normalized() ?? .identity
                let animated = Transform(translation: SIMD3(moves[i * 3], moves[i * 3 + 1], moves[i * 3 + 2]) * unit, rotation: turn,
                                         scale: FBXImporter.usable([sizes[i * 3], sizes[i * 3 + 1], sizes[i * 3 + 2]])).matrix
                if animated.isFinite { local = animated }
            }
            result.append((parent.map { result[$0] } ?? space) * local)
        }
        return result
    }

    /// The skeleton a mesh names. Copies of a character each have their own, so the nearest one counts.
    private func rig(for item: Skinned) -> Int? {
        guard let target = item.source.skeleton.flatMap(locate) else { return nil }
        let fits = rigs.indices.filter { places[rigs[$0].place].node.prim === target.prim }
        guard fits.count > 1 else { return fits.first }
        var above: Int? = item.place
        while let place = above {
            if let near = fits.first(where: { isAbove(place, rigs[$0].place) }) { return near }
            above = places[place].parent
        }
        return fits.first
    }

    /// Builds a mesh that follows a skeleton or has shape keys.
    mutating func finish(_ item: Skinned) throws {
        try Task.checkCancellation()
        guard let id = places[item.place].object, var object = snapshot.objects[id] else { return }
        guard let found = rig(for: item) else {
            omit("The skeleton is missing, so the mesh stands still", item.title)
            if let data = try mesh(item.content, title: item.title, binding: item.binding) { object.kind = .mesh(data) }
            snapshot.objects[id] = object
            return
        }
        let rig = rigs[found], node = item.content
        let hasWeights = node.property("primvars:skel:jointIndices") != nil
        var place = object.transform
        let isCarried = carrier(item.place) != nil
        if isCarried, !rig.isStandIn, hasWeights {
            // The skeleton alone places a skinned mesh, so it must not also follow a moving parent.
            let parent = object.parentID
            place = FBXImporter.parts(world(item.place, at: nil, worlds: &restWorlds)).transform
            if snapshot.objects.values.contains(where: { $0.parentID == id }) {
                object = SceneObject(name: "\(item.title)_Mesh", collectionID: object.collectionID, childOrder: snapshot.objectOrder.count, transform: place,
                                     viewportVisible: object.viewportVisible, renderVisible: object.renderVisible, kind: .empty)
                // The mesh keeps the prim's identity. Only the transform for
                // its children is synthetic, even if motion is later stripped.
                if let name = authoredNames[id] {
                    authoredNames[object.id] = name
                    authoredNames[id] = name + ".holder"
                    splitMeshes[id] = object.id
                }
                snapshot.objectOrder.append(object.id)
                snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(object.id)
            } else {
                object.parentID = nil
                object.transform = place
                places[item.place].object = nil
            }
            if let parent { authoredParents[object.id] = parent }
        }
        snapshot.objects[object.id] = object

        var matrix = matrix_identity_double4x4
        if hasWeights {
            // Skinning works on points in the pose of the bind matrices.
            let geometry = matrices(node, "primvars:skel:geomBindTransform").first ?? matrix_identity_double4x4
            matrix = snapshot.worldMatrix(objectID: object.id).inverse * (rig.isStandIn ? rig.restJoints[0] * rig.bind[0].inverse : rig.space) * geometry
            if !matrix.isFinite || abs(matrix.upperLeft3x3.determinant) < 1e-30 {
                warn("‘\(item.title)’ has a bind matrix that cannot be used, so it does not follow its skeleton.")
                matrix = matrix_identity_double4x4
            }
            if matrix.distance(to: matrix_identity_double4x4) < 1e-6 { matrix = matrix_identity_double4x4 }
        }
        var points = [Int]()
        guard var data = try mesh(node, title: item.title, binding: item.binding, matrix: matrix, points: &points), let handle = snapshot.meshes[data.meshID] else { return }
        let vertices = handle.vertices.map(\.id)
        // A group and its only mesh may share one scene object. Diagnose the prim that authored the weights.
        if hasWeights, !rig.isStandIn { data.skinBinding = binding(node, rig, points, vertices, title: authoredName(node)) }
        try addShapes(node, rig, points, vertices, linear: matrix.upperLeft3x3, object: object.id, title: item.title, to: &data)
        snapshot.objects[object.id]?.kind = .mesh(data)
    }

    private mutating func binding(_ node: Node, _ rig: Rig, _ points: [Int], _ vertices: [UInt64], title: String) -> MeshSkinBinding? {
        guard let indices = node.property("primvars:skel:jointIndices"), let list = current(indices).map({ layer.integers($0) }),
              let weights = node.property("primvars:skel:jointWeights").flatMap({ samples.numbers($0, at: nil) }), list.count == weights.count, !list.isEmpty else {
            warn("‘\(title)’ has skin weights that do not match its points, so it does not follow its skeleton.")
            return nil
        }
        let count = (points.max() ?? 0) + 1, size = max(1, indices.metadata["elementSize"].flatMap { layer.integers($0).first } ?? 1)
        let isConstant = indices.metadata["interpolation"].flatMap { layer.enclosed($0, "\"", "\"") } == "constant" || list.count == size && count > 1
        guard isConstant ? list.count == size : list.count >= count * size else {
            warn("‘\(title)’ has skin weights that do not match its points, so it does not follow its skeleton.")
            return nil
        }
        // A mesh may list the joints it uses in an order of its own.
        let slots = Dictionary(uniqueKeysWithValues: rig.paths.enumerated().map { ($1, $0) })
        var order = words(node, "skel:joints")
        if order.isEmpty { order = words(places[rig.place].node, "joints") }
        let joints = order.map { slots[$0] }
        var known = [Int: VertexSkinInfluence](), result = [UInt64: VertexSkinInfluence](), loose = Set<Int>(), trimmed = Set<Int>()
        result.reserveCapacity(vertices.count)
        for (vertex, point) in points.enumerated() {
            let source = isConstant ? 0 : point
            if let influence = known[source] { result[vertices[vertex]] = influence; continue }
            var all = [(joint: Int, weight: Double)]()
            for k in source * size..<(source + 1) * size where weights[k] > 0 && weights[k].isFinite && joints.indices.contains(list[k]) {
                guard let joint = joints[list[k]] else { continue }
                if let same = all.firstIndex(where: { $0.joint == joint }) { all[same].weight += weights[k] } else { all.append((joint, weights[k])) }
            }
            all.sort { ($1.weight, $0.joint) < ($0.weight, $1.joint) }
            let total = all.reduce(0) { $0 + $1.weight }, strongest = all.prefix(4), sum = strongest.reduce(0) { $0 + $1.weight }
            if total - all.prefix(VertexSkinInfluence.most).reduce(0, { $0 + $1.weight }) > total * 0.001 { trimmed.insert(source) }
            // Traces behind the fourth bone do not make a point one that follows more.
            if total - sum > total * 0.001, let more = VertexSkinInfluence(shares: all.map { (bone: UInt16($0.joint), share: Float($0.weight / total)) }, limit: VertexSkinInfluence.most) {
                known[source] = more
                result[vertices[vertex]] = more
                continue
            }
            var joint = SIMD4<UInt16>.zero, weight = SIMD4<Float>(1, 0, 0, 0)
            if sum > 1e-9 {
                weight = .zero
                for (k, entry) in strongest.enumerated() { (joint[k], weight[k]) = (UInt16(entry.joint), Float(entry.weight / sum)) }
            } else { loose.insert(source) }
            let influence = VertexSkinInfluence(jointIndices: joint, weights: weight)
            known[source] = influence
            result[vertices[vertex]] = influence
        }
        if !loose.isEmpty { warn("\(loose.count) points of ‘\(title)’ had no bone. They now follow the first bone.") }
        if !trimmed.isEmpty { warn("\(trimmed.count) points of ‘\(title)’ followed more than eight bones. The eight strongest were kept.") }
        return MeshSkinBinding(skeletonID: rig.id, vertexWeights: result, useDualQuaternion: word(node, "primvars:skel:skinningMethod") == "dualQuaternion")
    }

    private mutating func addShapes(_ node: Node, _ rig: Rig, _ points: [Int], _ vertices: [UInt64], linear: simd_double3x3, object: ObjectID, title: String, to data: inout MeshObjectData) throws {
        let tokens = words(node, "skel:blendShapes"), targets = node.property("skel:blendShapeTargets")?.value.map { layer.all($0, "<", ">") } ?? []
        guard !tokens.isEmpty else { return }
        guard tokens.count == targets.count else { return warn("‘\(title)’ has shape keys that do not match their names. They were left out.") }
        var copies = [Int: [UInt64]](), names = UniqueNameAllocator()
        for (vertex, point) in points.enumerated() { copies[point, default: []].append(vertices[vertex]) }
        let channels = rig.animation.map { words($0, "blendShapes") } ?? []
        let property = rig.animation?.property("blendShapeWeights")
        let weights = property.flatMap { samples.numbers($0, at: nil) } ?? []
        for (token, target) in zip(tokens, targets) {
            try Task.checkCancellation()
            guard let shape = locate(target), let range = shape.property("offsets").flatMap(current) else { omit("Shape keys without any points were left out", title); continue }
            let offsets = layer.triples(range), indices = shape.property("pointIndices").flatMap(current).map { layer.integers($0) } ?? []
            guard indices.isEmpty || indices.count == offsets.count else { omit("Shape keys that do not match the mesh were left out", title); continue }
            var deltas = [UInt64: SIMD3<Double>]()
            for (k, offset) in offsets.enumerated() where offset != .zero && offset.isFinite {
                for vertex in copies[indices.isEmpty ? k : indices[k]] ?? [] { deltas[vertex, default: .zero] += linear * (offset * unit) }
            }
            if shape.prims.contains(where: { $0.properties.keys.contains { $0.hasPrefix("inbetweens:") } }) { omit("Shapes between two shape keys were left out", title) }
            let index = channels.firstIndex(of: token), weight = index.flatMap { weights.indices.contains($0) ? weights[$0] : nil } ?? 0
            let key = ShapeKey(name: names.allocate(token, fallback: "Shape"), weight: min(1, max(0, weight.isFinite ? weight : 0)), vertexDeltas: deltas)
            data.shapeKeys.append(key)
            if let index, let property, property.samples != nil {
                shapeWeights.append(ShapeWeight(object: object, key: key.id, property: property, index: index))
            }
        }
    }

    // MARK: - Clip

    private func activeShapeWeights(into keys: inout Set<Double>) -> [ShapeWeight] {
        let groups = Dictionary(grouping: shapeWeights.indices) { shapeWeights[$0].property.samples }
        var active = Set<Int>()
        for group in groups.values {
            guard let first = group.first else { continue }
            let property = shapeWeights[first].property
            let changed = samples.changedWeights(property, mapped: Set(group.map { shapeWeights[$0].index }))
            guard !changed.isEmpty else { continue }
            keys.formUnion(samples.list(property).lazy.map(\.time))
            for i in group where changed.contains(shapeWeights[i].index) { active.insert(i) }
        }
        return shapeWeights.indices.compactMap { active.contains($0) ? shapeWeights[$0] : nil }
    }

    /// USD combines all motion into one timeline. Only a shared label on
    /// contributing joint or blend-shape animations can name it unambiguously.
    private func animationName(_ weights: [ShapeWeight]) -> String {
        let activeShapes = Set(weights.compactMap { $0.property.samples })
        var seen = Set<Range<Int>>()
        var name: String?
        for rig in rigs {
            guard let animation = rig.animation else { continue }
            let shapes = animation.property("blendShapeWeights")?.samples
            guard rig.moves || shapes.map(activeShapes.contains) == true else { continue }
            guard let range = animation.metadata("displayName") else { return "Animation" }
            guard seen.insert(range).inserted else { continue }
            guard let label = layer.quotedString(range),
                  !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Animation" }
            if let name, !name.utf8.elementsEqual(label.utf8) { return "Animation" }
            name = label
        }
        return name ?? "Animation"
    }

    mutating func addMotion() throws {
        let objects = places.indices.filter { places[$0].object != nil && (places[$0].moves || placement(places[$0].node).resets && places[$0].parent.flatMap(carrier) != nil) }
        let moving = rigs.filter { !$0.isStandIn && ($0.moves || carrier($0.place) != nil) }
        var keys = Set<Double>()
        let lenses = settings.filter { item in
            guard let kind = snapshot.objects[item.object]?.kind else { return false }
            return collectSettingTimes(item.content, for: kind, into: &keys)
        }
        let weights = activeShapeWeights(into: &keys)
        guard !objects.isEmpty || !moving.isEmpty || !lenses.isEmpty || !weights.isEmpty || !movers.isEmpty else { return }

        func collect(_ node: Node, _ wanted: (String) -> Bool) {
            for prim in node.prims { for (key, property) in prim.properties where wanted(key) && samples.varies(property) { keys.formUnion(samples.list(property).map(\.time)) } }
        }
        for place in places {
            var collected = Set<String>()
            for entry in transformOrder(place.node).entries {
                guard let op = transformOp(entry, on: place.node), op.property.samples != nil,
                      collected.insert(op.key).inserted, samples.needsTransformSampling(op.property) else { continue }
                keys.formUnion(samples.list(op.property).lazy.map(\.time))
            }
        }
        for rig in moving {
            for property in rig.motionProperties { keys.formUnion(samples.list(property).lazy.map(\.time)) }
        }
        for item in movers { collect(item.content) { $0 == "points" } }
        guard let first = keys.min(), let last = keys.max() else { return }

        func setting(_ key: String) -> Double? { layer.root.metadata[key].flatMap { layer.numbers($0, limit: 1).first }.flatMap { $0.isFinite ? $0 : nil } }
        let perSecond = setting("timeCodesPerSecond").flatMap { $0 > 0 ? $0 : nil } ?? 24
        var rate = setting("framesPerSecond") ?? perSecond
        if !(1...Double(TimeClock.maxFPS)).contains(rate) { rate = (1...Double(TimeClock.maxFPS)).contains(perSecond) ? perSecond : 24 }
        var (start, stop) = (setting("startTimeCode") ?? first, setting("endTimeCode") ?? last)
        if stop <= start { (start, stop) = (first, last) }
        var made: MotionClip
        do { made = try MotionClip(name: animationName(weights), rate: MotionClip.rate(rate), start: start, stop: stop, perSecond: perSecond, keys: keys) } catch let error as ExchangeError {
            return warn(error.localizedDescription + " Objects are where they start.")
        }
        guard made.samples.count * (objects.count + moving.reduce(0) { $0 + $1.joints.count } + lenses.count + weights.count) <= MotionClip.maximumSamples else {
            return warn("The file has too much motion to open, so objects are where they start.")
        }

        var transforms = [Int: [Transform]](), poses = moving.map { [[Transform]](repeating: [], count: $0.joints.count) }, slanted = Set<String>(), stretched = Set<String>()
        for sample in made.samples {
            try Task.checkCancellation()
            var worlds = [Int: simd_double4x4]()
            for index in objects {
                let value = local(index, at: sample.time, worlds: &worlds)
                guard (try? value.transform.validate()) != nil else { throw ExchangeError.invalidInput("‘\(places[index].node.prim.name)’ has an invalid animated transform.") }
                if value.sheared { slanted.insert(places[index].node.prim.name) }
                transforms[index, default: []].append(value.transform)
            }
            for (number, rig) in moving.enumerated() {
                let full = jointWorlds(rig, at: sample.time, space: world(rig.place, at: sample.time, worlds: &worlds)), rigid = full.map(\.rigid)
                var sized = [simd_double4x4]()
                for (joint, parent) in rig.parents.enumerated() {
                    guard full[joint].isFinite else { throw ExchangeError.invalidInput("‘\(rig.paths[joint])’ has an invalid animated transform.") }
                    let size = rigid[joint].inverse * full[joint], held = rig.restJoints[joint].rigid.inverse * rig.restJoints[joint]
                    var bone = rigid[joint]
                    if size.distance(to: held) > 1e-3 {
                        // Its size at rest is in the bind matrix, so only the change stays.
                        let changed = full[joint] * held.inverse
                        if changed.isFinite, changed.inverse.isFinite { bone = changed } else { stretched.insert(rig.title(joint)) }
                    }
                    sized.append(bone)
                    let own = FBXImporter.parts((parent.map { sized[$0].inverse } ?? matrix_identity_double4x4) * bone)
                    if own.sheared { slanted.insert(rig.title(joint)) }
                    poses[number][joint].append(own.transform)
                }
            }
        }
        for index in objects { if let id = places[index].object, let rest = snapshot.objects[id]?.transform { made.transforms(id, transforms[index]!, rest: rest) } }
        for (number, rig) in moving.enumerated() {
            let rest = Dictionary((snapshot.skeletons[rig.id]?.joints ?? []).map { ($0.id, $0.restLocalTransform) }, uniquingKeysWith: { a, _ in a })
            for (joint, id) in rig.joints.enumerated() {
                let values = poses[number][joint], still = rest[id] ?? .identity
                made.joint(rig.id, id, values, rest: still)
                if !made.size(rig.id, id, values.map(\.scale), rest: still.scale) { stretched.insert(rig.title(joint)) }
            }
        }
        for item in lenses {
            switch snapshot.objects[item.object]?.kind {
            case .camera(let camera)?:
                made.lens(item.object, .cameraShiftX, made.samples.map { shift(item.content, "horizontal", of: camera, at: $0.time) }, of: camera.optics)
                made.lens(item.object, .cameraShiftY, made.samples.map { shift(item.content, "vertical", of: camera, at: $0.time) }, of: camera.optics)
                if let focus = camera.optics.focus {
                    made.lens(item.object, .cameraFocusDistance, made.samples.map { focusDistance(item.content, at: $0.time) ?? focus.distance }, of: camera.optics)
                    made.lens(item.object, .cameraFStop, made.samples.map { number(item.content, "fStop", at: $0.time) ?? focus.fStop }, of: camera.optics)
                }
                guard case .perspective(let rest) = camera.projection else { continue }
                made.numbers(.cameraFocalLength(item.object), made.samples.map { focalLength(item.content, at: $0.time) }, rest: rest, scale: rest)
            case .light(let light)?: made.numbers(.lightIntensity(item.object), made.samples.map { intensity(item.content, at: $0.time) }, rest: light.intensity, scale: light.intensity)
            default: continue
            }
        }
        var outside = false
        for item in weights {
            let values = made.samples.map { samples.weight(item.property, index: item.index, at: $0.time) }
            outside = outside || values.contains { !ShapeKey.limits.contains($0) }
            let rest = snapshot.objects[item.object]?.kind.meshData?.shapeKeys.first { $0.id == item.key }?.weight ?? 0
            made.numbers(.shapeKeyWeight(item.object, item.key), values.map(ShapeKey.arriving), rest: rest)
        }
        if outside { warn("Shape keys work from -1000 to 1000 percent. Values beyond that were limited.") }
        if !stretched.isEmpty { warn("The changing size of \(FBXImporter.list(stretched)) was left out, because it turns the bone inside out.") }
        if !slanted.isEmpty { warn("Slanted scale cannot be kept while \(FBXImporter.list(slanted)) moves.") }
        for item in movers {
            guard let mesh = snapshot.meshes[item.mesh], let object = snapshot.objects[item.object], let property = item.content.property("points") else { continue }
            let list = samples.list(property), layer = layer, unit = unit
            do {
                snapshot.meshCaches[item.object] = try PointMotionReader.cache(mesh, name: snapshot.name, behind: item.points, seconds: list.map { $0.time / perSecond }) { index in
                    let points = layer.triples(list[index].value).map { $0 * unit }
                    return try item.strand.map { try CurveSet.surface($0, points) } ?? points
                }
            } catch { warn(try PointMotionReader.explain(error, object.name)) }
        }
        // A clip without keys still gives moving points their place on the timeline.
        guard !made.isEmpty || !snapshot.meshCaches.isEmpty else { return }
        made.add(to: &snapshot)
        snapshot.widenShapeKeysToMotion()
    }
}
