import Foundation
import PolyCore
import simd

public struct FBXImportOptions: Sendable, Equatable {
    /// Leaves out skeletons, skins, shape keys and clips.
    public var staticOnly: Bool

    public init(staticOnly: Bool = false) { self.staticOnly = staticOnly }
}

/// Builds a document from a binary FBX file. Nothing outside the file is read unless
/// the caller approves a folder.
public struct FBXImporter {
    struct Node {
        let model: FBXDocument.Object
        let parent: Int?
        var children = [Int]()
        let rest: FBXTransform
        /// World matrix in file space.
        var world: simd_double4x4
        var geometry: Int64?
    }

    /// One copy of a skeleton. Meshes bound in different poses need their own copy.
    struct Rig {
        var id = SkeletonID()
        var joints: [Int: JointID]
        /// Inverse binds that a skin has fixed so far.
        var binds = [Int: simd_double4x4]()
    }

    struct Armature {
        var name: String
        /// Nodes, parents first.
        var joints: [Int]
        var rigs: [Rig]
    }

    let file: FBXDocument
    let options: FBXImportOptions
    private let source: (root: ExchangeRoot, url: URL)?
    /// File space to world, for points that sit below no node.
    let toWorld: simd_double4x4
    /// File space to a mesh's own coordinates.
    let toLocal: simd_double4x4
    private let axes: simd_double3x3
    /// Scale that moves from the root objects into the geometry.
    private let rootScale: Double

    var nodes = [Node]()
    /// Node of each model in the file.
    let nodeIndex: [Int64: Int]
    var snapshot: DocumentSnapshot
    var notes = [String]()
    private var noted = Set<String>()
    var armatures = [Armature]()
    var armatureOf = [Int: Int]()
    /// Nodes that move in any clip, or whose parents do.
    var moving = Set<Int>()
    var objectIDs = [Int: ObjectID]()
    /// Skinned meshes that left the hierarchy because their skeleton alone moves them.
    private var floating = Set<Int>()
    /// Shape keys that each channel drives.
    var shapeTargets = [Int64: [(object: ObjectID, key: ShapeKeyID, full: Double)]]()
    /// Cameras and lights by node.
    var aims = [Int: Aim]()
    var opticsLosses = [String: [String]]()
    /// Cameras with depth of field, but without an f-stop.
    var unmeasured = [String]()
    private var geometries = [Int64: FBXGeometry]()
    private var meshes = [MeshKey: FBXGeometry.Built]()
    private var materials = [MaterialKey: MaterialID]()
    private var images = [Int64: ImageID?]()
    private var imageHashes = [String: ImageID]()
    /// Pictures in an engine's order that a picture in ours replaced.
    private var unpacked = Set<ImageID>()
    private var relief = ReliefTurner()
    private var imageBytes: UInt64 = 0
    private var names = UniqueNameAllocator()
    // Model numbers are local to one FBX file. Keep the authored name and
    // parent on the scene object when display allocation or skinning changes them.
    private var authoredNames = [ObjectID: String]()
    private var authoredParents = [ObjectID: ObjectID]()
    var clipNames = UniqueNameAllocator()
    private var materialNames = UniqueNameAllocator()
    /// Values built so far. Small files can place one large mesh many times over.
    private var work = 0
    private var isOwn: Bool { file.creator == "MacPoly" }

    private struct MeshKey: Hashable { let geometry: Int64, matrix: [Double], slots: Int }
    private struct MaterialKey: Hashable { let material: Int64, maps: [UInt32?] }

    public static func importFBX(data: Data, name: String, options: FBXImportOptions = .init(),
                                 source: URL? = nil, authorizedRoot: URL? = nil) throws -> ExchangeImportResult {
        var importer = try Self(FBXDocument(data), name: name, options: options, source: source, authorizedRoot: authorizedRoot)
        return try importer.run()
    }

    init(_ file: FBXDocument, name: String, options: FBXImportOptions, source: URL?, authorizedRoot: URL?) throws {
        self.file = file
        self.options = options
        self.source = try authorizedRoot.flatMap { root in try source.map { (try ExchangeRoot(root), $0) } }
        snapshot = .makeEmpty(name: name)
        toWorld = try file.conversion()
        let unit = simd_length(toWorld.columns.0)
        axes = simd_double3x3(columns: (toWorld.upperLeft3x3.columns.0 / unit, toWorld.upperLeft3x3.columns.1 / unit, toWorld.upperLeft3x3.columns.2 / unit))
        nodes = try Self.hierarchy(file)
        nodeIndex = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.model.id, $0) })
        guard !nodes.isEmpty else { throw ExchangeError.invalidInput("The FBX file contains no objects.") }
        // Blender stores metres and scales every root by a hundred. Undo that instead of
        // showing the user scales of a hundred.
        let roots = nodes.filter { $0.parent == nil }.map { abs($0.world.upperLeft3x3.determinant) }.filter { $0 > 0 }
        let typical = roots.isEmpty ? 1 : exp(roots.reduce(0) { $0 + log($1) } / Double(roots.count) / 3)
        let local = file.creator != "MacPoly" && typical > 30 && abs(log(typical * unit)) < abs(log(typical)) ? 1 : unit
        rootScale = unit / local
        toLocal = simd_double4x4(axes) * simd_double4x4(diagonal: [local, local, local, 1])
    }

    mutating func note(_ text: String) { if noted.insert(text).inserted { notes.append(text) } }

    private mutating func spend(_ amount: Int) throws {
        work += amount
        guard work <= 100_000_000 else { throw ExchangeError.invalidInput("The FBX file needs too much memory to open.") }
        try Task.checkCancellation()
    }

    /// "A", "B" and 3 more.
    static func list(_ names: some Collection<String>) -> String {
        let shown = names.sorted().prefix(5).map { "‘\($0)’" }.joined(separator: ", ")
        return names.count > 5 ? "\(shown) and \(names.count - 5) more" : shown
    }

    // MARK: - Hierarchy

    private static func hierarchy(_ file: FBXDocument) throws -> [Node] {
        let models = file.all("Model")
        guard models.count <= ExchangeLimits.maxObjectCount else { throw ExchangeError.invalidInput("The FBX file has more than 100,000 objects.") }
        let roots = models.filter { file.parent(of: $0.id, kind: "Model") == nil }
        var nodes = [Node](), seen = Set<Int64>()
        // Parents first, with siblings in the order the file links them.
        let listed = (file.children[0] ?? []).map(\.id), rank = Dictionary(listed.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var pending = roots.enumerated().sorted { (rank[$0.element.id] ?? .max, $0.offset) < (rank[$1.element.id] ?? .max, $1.offset) }
            .reversed().map { (model: $0.element, parent: Int?.none, depth: 0) }
        while let (model, parent, depth) = pending.popLast() {
            guard seen.insert(model.id).inserted else { continue }
            guard depth < ExchangeLimits.maxHierarchyDepth else { throw ExchangeError.invalidInput("The FBX hierarchy is more than \(ExchangeLimits.maxHierarchyDepth) levels deep.") }
            let rest = FBXTransform(model), index = nodes.count
            let world = rest.world(parent: parent.map { nodes[$0].world }, parentScale: parent.map { nodes[$0].rest.scale } ?? .one)
            guard world.isFinite else { throw ExchangeError.invalidInput("‘\(model.name)’ has an invalid transform.") }
            nodes.append(Node(model: model, parent: parent, rest: rest, world: world,
                              geometry: file.linked(to: model.id, kind: "Geometry", type: "Mesh").first?.id))
            if let parent { nodes[parent].children.append(index) }
            pending += file.linked(to: model.id, kind: "Model").reversed().map { ($0, index, depth + 1) }
        }
        guard seen.count == models.count else { throw ExchangeError.invalidInput("The FBX hierarchy contains a loop.") }
        return nodes
    }

    private mutating func run() throws -> ExchangeImportResult {
        let skipped = findStandIns()
        let motions = options.staticOnly ? [] : try readMotions()
        for index in nodes.indices where motions.contains(where: { $0.channels[index] != nil }) || nodes[index].parent.map(moving.contains) == true {
            moving.insert(index)
        }
        if !options.staticOnly { try findArmatures(skipped) }
        try addObjects(skipped)
        for armature in armatures { try addSkeletons(armature) }
        for motion in motions { try addClip(motion) }
        relief.finish(snapshot.materials.values, in: &snapshot.images)
        for name in relief.unreadable { note(ReliefTurner.unreadable(name)) }
        for id in unpacked where !snapshot.materials.values.contains(where: { $0.allTextureBindings.contains { $0.imageID == id } }) { snapshot.images[id] = nil }
        reportOmissions()
        guard !snapshot.objects.isEmpty || !snapshot.skeletons.isEmpty else { throw ExchangeError.unsupportedFeature("The FBX file contains nothing MacPoly can open.") }

        snapshot.collections[snapshot.rootCollectionID]?.objectIDs = snapshot.objectOrder
        var bounds = BoundingBox3d.empty
        for id in snapshot.objectOrder {
            guard let mesh = snapshot.objects[id]?.kind.meshData.flatMap({ snapshot.meshes[$0.meshID] }), mesh.bounds.isValid else { continue }
            bounds = bounds.union(mesh.bounds.transformed(by: snapshot.worldMatrix(objectID: id)))
        }
        let shown = notes.prefix(200) + (notes.count > 200 ? ["\(notes.count - 200) more notes are not shown."] : [])
        var result = ExchangeImportResult(snapshot: snapshot, bounds: bounds, report: .init(
            informationalNotes: [options.staticOnly ? "Static import. Skeletons, shape keys and clips were not read." :
                "\(snapshot.objects.count) objects, \(snapshot.skeletons.count) skeletons and \(snapshot.clips.count) clips from FBX \(Double(file.version) / 1000)."],
            warnings: shown.map { .init(code: "exchange.fbx.import", severity: .warning, message: $0) }))
        result.authoredNames = authoredNames
        result.authoredParents = authoredParents
        return result
    }

    /// Lower detail levels and collision meshes, with everything below them.
    private mutating func findStandIns() -> Set<Int> {
        let all = Set(nodes.map(\.model.name))
        var skipped = Set<Int>(), listed = [String]()
        for (index, node) in nodes.enumerated() {
            if node.parent.map(skipped.contains) == true { skipped.insert(index) } else if node.geometry != nil, GameAssetNaming.standsIn(node.model.name, among: all) {
                skipped.insert(index)
                listed.append(node.model.name)
            }
        }
        if !listed.isEmpty { note("Lower detail levels and collision meshes were left out: \(Self.list(listed)).") }
        return skipped
    }

    // MARK: - Transforms

    /// Turns a node's file transform into the document's axes and units.
    func local(_ transform: FBXTransform, root: Bool) -> Transform {
        let t = transform.matrix.columns.3
        let linear = (root ? toWorld : toLocal).upperLeft3x3
        let permuted = simd_double3x3(columns: (abs(axes.columns.0), abs(axes.columns.1), abs(axes.columns.2)))
        return Transform(translation: linear * SIMD3(t.x, t.y, t.z), rotation: Quatd.fromRotationMatrix(axes * transform.localRotation * axes.transpose),
                         scale: Self.usable(permuted * transform.scale * (root ? rootScale : 1)))
    }

    /// Objects cannot be scaled to nothing, so keep them just visible to the maths.
    static func usable(_ scale: SIMD3<Double>) -> SIMD3<Double> {
        var result = scale
        for i in 0..<3 where abs(result[i]) < 1e-5 { result[i] = result[i] < 0 ? -1e-5 : 1e-5 }
        return result
    }

    /// World matrix of a node's document counterpart.
    func placed(_ world: simd_double4x4) -> simd_double4x4 { toWorld * world * toLocal.inverse }

    /// Nil shear means that the parts reproduce the matrix.
    static func parts(_ m: simd_double4x4) -> (transform: Transform, sheared: Bool) {
        if let exact = try? Transform.decompose(matrix: m, shearTolerance: 1e-6) { return (exact, false) }
        let linear = m.upperLeft3x3, rigid = m.rigid.upperLeft3x3
        let size = SIMD3(simd_length(linear.columns.0), simd_length(linear.columns.1), simd_length(linear.columns.2))
        let mirrored = linear.determinant < 0
        return (Transform(translation: [m.columns.3.x, m.columns.3.y, m.columns.3.z], rotation: Quatd.fromRotationMatrix(rigid),
                          scale: usable([size.x, size.y, mirrored ? -size.z : size.z])), size.min() > 1e-6)
    }

    /// The transform of an object below its parent. Scale inheritance other than the ordinary
    /// kind has to go through world matrices.
    func objectTransform(_ index: Int, _ transform: FBXTransform, worlds: (Int) -> simd_double4x4) -> (transform: Transform, sheared: Bool) {
        guard let parent = nodes[index].parent, transform.inheritance != 1 else { return (local(transform, root: nodes[index].parent == nil), false) }
        let above = placed(worlds(parent)).inverse
        return above.isFinite ? Self.parts(above * placed(worlds(index))) : (local(transform, root: false), true)
    }

    // MARK: - Skeletons

    private func isJoint(_ node: Node) -> Bool { ["LimbNode", "Limb", "Root"].contains(node.model.type) }

    private mutating func findArmatures(_ skipped: Set<Int>) throws {
        var joints = Set(nodes.indices.filter { isJoint(nodes[$0]) && !skipped.contains($0) }), skins = [[Int]]()
        for (i, node) in nodes.enumerated() where !skipped.contains(i) {
            guard let id = node.geometry else { continue }
            let bones = try geometry(id).clusters.compactMap { nodeIndex[$0.model] }
            joints.formUnion(bones)
            if !bones.isEmpty { skins.append(bones) }
        }
        guard !joints.isEmpty else { return }
        // A plain node between two bones is a bone too.
        for joint in joints {
            var path = [Int](), current = nodes[joint].parent
            while let node = current {
                if joints.contains(node) { joints.formUnion(path); break }
                path.append(node)
                current = nodes[node].parent
            }
        }
        var group = [Int: Int]()
        func root(_ i: Int) -> Int {
            var i = i
            while let next = group[i], next != i { i = next }
            return i
        }
        for joint in joints.sorted() { group[joint] = nodes[joint].parent.flatMap { joints.contains($0) ? root($0) : nil } ?? joint }
        func join(_ a: Int, _ b: Int) { group[max(root(a), root(b))] = min(root(a), root(b)) }
        for bones in skins { for bone in bones.dropFirst() { join(bones[0], bone) } }
        // Bones side by side below one plain node are one armature.
        var first = [Int: Int]()
        for joint in joints.sorted() {
            guard let parent = nodes[joint].parent, !joints.contains(parent), nodes[parent].geometry == nil else { continue }
            if let sibling = first[parent] { join(sibling, joint) } else { first[parent] = joint }
        }
        var titles = UniqueNameAllocator()
        for (top, members) in Dictionary(grouping: joints, by: root).sorted(by: { $0.key < $1.key }) {
            let ordered = members.sorted()
            guard ordered.count <= Int(UInt16.max) else { throw ExchangeError.invalidInput("A skeleton has more than 65,535 joints.") }
            let holder = nodes[top].parent.map { nodes[$0] }
            // MacPoly keeps the skeleton's own name on the first bone.
            let own = isOwn ? file.linked(to: nodes[top].model.id, kind: "NodeAttribute").first?.name ?? "" : ""
            let title = !own.isEmpty ? own : holder.flatMap { $0.geometry == nil ? $0.model.name : nil } ?? nodes[top].model.name
            for joint in ordered { armatureOf[joint] = armatures.count }
            armatures.append(.init(name: titles.allocate(title, fallback: "Armature"), joints: ordered,
                                   rigs: [Rig(joints: Dictionary(uniqueKeysWithValues: ordered.map { ($0, JointID()) }))]))
        }
    }

    /// The nearest bone above, if the bone has one.
    func jointParent(_ joint: Int) -> Int? { nodes[joint].parent.flatMap { armatureOf[$0] != nil ? $0 : nil } }

    private mutating func addSkeletons(_ armature: Armature) throws {
        let unit = simd_length(toWorld.columns.0)
        for (copy, rig) in armature.rigs.enumerated() {
            var joints = [JointNode](), names = UniqueNameAllocator(), lengths = [Int: Double]()
            for joint in armature.joints {
                let world = placed(nodes[joint].world).rigid, parent = jointParent(joint)
                let local = (parent.map { placed(nodes[$0].world).rigid.inverse } ?? matrix_identity_double4x4) * world
                let reach = nodes[joint].children.filter { armatureOf[$0] != nil }.map { simd_distance(placed(nodes[$0].world).columns.3, world.columns.3) }.max() ?? 0
                let stored = isOwn ? (file.linked(to: nodes[joint].model.id, kind: "NodeAttribute").first?.number("Size") ?? 0) * unit : 0
                let length = stored > 0 ? stored : reach > 1e-6 ? reach : (parent.flatMap { lengths[$0] } ?? 0.2) / 2
                lengths[joint] = length
                joints.append(JointNode(id: rig.joints[joint]!, name: names.allocate(nodes[joint].model.name, fallback: "Joint"),
                                        parentJointID: parent.flatMap { rig.joints[$0] }, restLocalTransform: Self.parts(local).transform,
                                        inverseBindMatrix: rig.binds[joint] ?? world.inverse, boneLength: length))
            }
            let skeleton = SkeletonResource(id: rig.id, name: copy == 0 ? armature.name : "\(armature.name) \(copy + 1)", joints: joints)
            try skeleton.validateRig()
            snapshot.skeletons[skeleton.id] = skeleton
        }
        if armature.rigs.count > 1 {
            note("Meshes on ‘\(armature.name)’ were bound in different poses, so the skeleton was copied \(armature.rigs.count - 1) times. The copies move together.")
        }
    }

    /// Finds or makes a rig whose bind matrices suit this mesh. Returns the matrix that
    /// takes mesh coordinates into the object's own space.
    private mutating func bind(_ geometry: FBXGeometry, node: Int, object: simd_double4x4) throws -> (armature: Int, rig: Int, matrix: simd_double4x4)? {
        struct Bone { let joint: Int, target: simd_double4x4, bind: simd_double4x4, weight: Double }
        let toMesh = toLocal.inverse
        var bones = [Bone]()
        for cluster in geometry.clusters {
            guard let joint = nodeIndex[cluster.model], armatureOf[joint] != nil else { continue }
            let link = cluster.joint ?? nodes[joint].world, held = placed(nodes[joint].world)
            let offset = cluster.toJoint ?? link.inverse * nodes[node].world
            // The bone's constant scale has no place in a rigid joint, so it moves into the bind matrix.
            let target = held.rigid.inverse * held * (toLocal * offset * toMesh)
            guard target.isFinite, abs(target.determinant) > 1e-30 else {
                throw ExchangeError.invalidInput("‘\(geometry.name)’ has an unusable bind matrix for ‘\(nodes[joint].model.name)’.")
            }
            bones.append(.init(joint: joint, target: target, bind: placed(link) * toLocal * offset * toMesh, weight: cluster.weights.reduce(0, +)))
        }
        guard let strongest = bones.max(by: { $0.weight < $1.weight }), let armature = armatureOf[strongest.joint] else { return nil }
        func binds(_ space: simd_double4x4) -> [Int: simd_double4x4]? {
            let inverse = space.inverse
            guard inverse.isFinite else { return nil }
            return Dictionary(bones.map { ($0.joint, $0.target * inverse) }, uniquingKeysWith: { a, _ in a })
        }
        func finish(_ rig: Int, _ space: simd_double4x4, _ values: [Int: simd_double4x4]) throws -> (Int, Int, simd_double4x4) {
            armatures[armature].rigs[rig].binds.merge(values) { old, _ in old }
            var matrix = object.inverse * space
            guard matrix.isFinite else { throw ExchangeError.invalidInput("‘\(geometry.name)’ is scaled to nothing.") }
            if matrix.distance(to: matrix_identity_double4x4) < 1e-9 { matrix = matrix_identity_double4x4 }
            return (armature, rig, matrix)
        }
        for (number, rig) in armatures[armature].rigs.enumerated() {
            let shared = bones.first { rig.binds[$0.joint] != nil }
            let space = shared.map { rig.binds[$0.joint]!.inverse * $0.target } ?? strongest.bind
            guard let values = binds(space), values.allSatisfy({ joint, value in rig.binds[joint].map { $0.distance(to: value) < 1e-5 } ?? true }) else { continue }
            return try finish(number, space, values)
        }
        guard let values = binds(strongest.bind) else { throw ExchangeError.invalidInput("‘\(geometry.name)’ has an unusable bind matrix.") }
        armatures[armature].rigs.append(Rig(joints: Dictionary(uniqueKeysWithValues: armatures[armature].joints.map { ($0, JointID()) })))
        return try finish(armatures[armature].rigs.count - 1, strongest.bind, values)
    }

    // MARK: - Objects

    private mutating func geometry(_ id: Int64) throws -> FBXGeometry {
        if let known = geometries[id] { return known }
        let result = try FBXGeometry(file.objects[id]!, in: file, deformers: !options.staticOnly)
        geometries[id] = result
        for text in result.notes { note(text) }
        return result
    }

    private mutating func addObjects(_ skipped: Set<Int>) throws {
        // Bones become joints. They also become objects where something else hangs from them.
        var wanted = Set<Int>()
        func isBone(_ index: Int) -> Bool { armatureOf[index] != nil || options.staticOnly && isJoint(nodes[index]) }
        for index in nodes.indices.reversed() where !skipped.contains(index) {
            let below = nodes[index].children.contains(where: wanted.contains)
            if isBone(index) {
                if below || nodes[index].geometry != nil { wanted.insert(index) }
            } else if below || nodes[index].geometry != nil || !nodes[index].children.contains(where: isBone) {
                wanted.insert(index)
            }
        }
        // A detail group with one level left is that level.
        var payload = [Int: Int](), folded = Set<Int>()
        for index in nodes.indices where wanted.contains(index) && nodes[index].geometry == nil && armatureOf[index] == nil {
            let level = nodes[index].children.first { nodes[$0].model.name == nodes[index].model.name + "_LOD0" && nodes[$0].geometry != nil }
            guard let level, nodes[level].children.isEmpty, !(moving.contains(level) && !moving.contains(index)),
                  nodes[level].rest.matrix.distance(to: matrix_identity_double4x4) < 1e-9 else { continue }
            payload[index] = level
            folded.insert(level)
        }
        var worlds = [Int: simd_double4x4](), order = [Int?: Int](), sheared = [String](), detached = [String]()
        for index in nodes.indices where wanted.contains(index) && !folded.contains(index) {
            try Task.checkCancellation()
            let node = nodes[index], carrier = payload[index] ?? index
            let parent = node.parent.flatMap { objectIDs[$0] == nil ? nil : $0 }
            var place = objectTransform(index, node.rest, worlds: { nodes[$0].world })
            if parent == nil, node.parent != nil { place = Self.parts(placed(node.world)) }
            try place.transform.validate()
            if place.sheared { sheared.append(node.model.name) }
            let id = ObjectID()
            var object = SceneObject(id: id, name: "", collectionID: snapshot.rootCollectionID, parentID: parent.flatMap { objectIDs[$0] },
                                     childOrder: order[parent, default: 0], transform: place.transform, kind: .empty)
            worlds[index] = (parent.flatMap { worlds[$0] } ?? matrix_identity_double4x4) * place.transform.matrix
            var mesh = object
            var authoredTitle = node.model.name
            var title = names.allocate(authoredTitle, fallback: "Object")
            if let shape = nodes[carrier].geometry {
                let geometry = try geometry(shape)
                // The skeleton alone places a skinned mesh, so it must not also follow a moving parent.
                if !geometry.clusters.isEmpty, moving.contains(index) {
                    floating.insert(index)
                    detached.append(node.model.name)
                    let still = Self.parts(worlds[index]!)
                    mesh.transform = still.transform
                    mesh.parentID = nil
                    if node.children.contains(where: { wanted.contains($0) && !folded.contains($0) }) {
                        mesh = SceneObject(name: title, collectionID: mesh.collectionID, childOrder: order[nil, default: 0], transform: still.transform, kind: .empty)
                        authoredNames[mesh.id] = authoredTitle
                        authoredTitle += "_Parent"
                        title = names.allocate("\(title)_Parent", fallback: "Parent")
                        order[nil, default: 0] += 1
                    } else { mesh.name = title }
                    if let parentID = object.parentID { authoredParents[mesh.id] = parentID }
                    try fill(&mesh, geometry, node: carrier, world: mesh.transform.matrix)
                    if mesh.id == id { object = mesh } else { insert(mesh, node) }
                } else {
                    try fill(&object, geometry, node: carrier, world: worlds[index]!)
                }
            } else if let patch = file.linked(to: node.model.id, kind: "Geometry", type: "NurbsSurface").first {
                try fill(&object, patch, node: index)
            }
            var lamp: SceneObject?
            if let attribute = optics(node) {
                let turn = turn(for: attribute), size = place.transform.scale
                let kind: ObjectKind = attribute.type == "Camera" ? .camera(camera(attribute, name: node.model.name)) : .light(light(attribute, scale: size, name: node.model.name))
                // Whatever hangs from the node must not turn with the lens.
                if node.children.contains(where: { wanted.contains($0) && !folded.contains($0) }) {
                    let place = Transform(translation: .zero, rotation: turn, scale: .one / Self.usable(abs(turn.inverse.rotate(size))))
                    let child = SceneObject(name: names.allocate("\(title)_\(attribute.type)", fallback: attribute.type), collectionID: snapshot.rootCollectionID, parentID: id,
                                            childOrder: order[index, default: 0], transform: place, kind: kind)
                    order[index, default: 0] += 1
                    aims[index] = Aim(object: child.id, turn: turn, direct: false, attribute: attribute.id)
                    authoredNames[child.id] = "\(authoredTitle)_\(attribute.type)"
                    lamp = child
                } else {
                    object.kind = kind
                    object.transform = Self.aimed(object.transform, turn)
                    aims[index] = Aim(object: id, turn: turn, direct: true, attribute: attribute.id)
                }
            }
            if !title.utf8.elementsEqual(authoredTitle.utf8) { authoredNames[id] = authoredTitle }
            object.name = title
            objectIDs[index] = id
            order[parent, default: 0] += 1
            insert(object, node)
            if let lamp { insert(lamp, node) }
            if case .camera = (lamp ?? object).kind, snapshot.renderSettings.activeCameraID == nil { snapshot.renderSettings.activeCameraID = (lamp ?? object).id }
        }
        if !sheared.isEmpty { note("Slanted scale cannot be kept on \(Self.list(sheared)). The nearest straight scale was used.") }
        if !detached.isEmpty { note("\(Self.list(detached)) now stands on its own in the scene, because its skeleton already carries the movement.") }
    }

    private mutating func insert(_ object: SceneObject, _ node: Node) {
        var object = object
        if node.model.number("Visibility") == 0 || node.model.number("Show") == 0 {
            object.viewportVisible = false
            object.renderVisible = false
        }
        snapshot.objects[object.id] = object
        snapshot.objectOrder.append(object.id)
    }

    /// Whether a floating mesh gave its place in the hierarchy to an animated empty.
    func follows(_ index: Int) -> Bool {
        guard let id = objectIDs[index] else { return false }
        return !floating.contains(index) || snapshot.objects[id]?.kind.meshData == nil
    }

    private mutating func fill(_ object: inout SceneObject, _ geometry: FBXGeometry, node: Int, world: simd_double4x4) throws {
        let model = nodes[node].model
        let skin = geometry.clusters.isEmpty ? nil : try bind(geometry, node: node, object: world)
        let matrix = (skin?.matrix ?? matrix_identity_double4x4) * toLocal * nodes[node].rest.geometric
        let sources = file.linked(to: model.id, kind: "Material")
        guard sources.count <= MeshObjectData.maxMaterialSlots else { throw ExchangeError.invalidInput("‘\(model.name)’ has too many materials.") }
        let key = MeshKey(geometry: nodes[node].geometry!, matrix: (0..<4).flatMap { c in (0..<4).map { matrix[c][$0] } }, slots: sources.count)
        let built: FBXGeometry.Built
        if let known = meshes[key] { built = known } else {
            try spend(geometry.corners.count)
            guard let new = try geometry.mesh(matrix: matrix, slotCount: sources.count) else {
                note("‘\(model.name)’ has no faces and became an empty object.")
                return
            }
            built = new
            meshes[key] = built
            for text in built.notes { note(text) }
            snapshot.meshes[built.mesh.meshID] = built.mesh
            snapshot.meshNames[built.mesh.meshID] = geometry.name.isEmpty ? model.name : geometry.name
        }
        var data = MeshObjectData(meshID: built.mesh.meshID)
        if !sources.isEmpty { data.materialSlots = try sources.map { try material($0, mesh: built.mesh) } }
        try spend(geometry.shapes.reduce(0) { $0 + $1.points.count } + geometry.clusters.reduce(0) { $0 + $1.points.count })
        let vertices = built.mesh.vertices.map(\.id)

        if !geometry.shapes.isEmpty {
            let linear = matrix.upperLeft3x3
            var copies = [Int: [Int]]()
            for (vertex, point) in built.points.enumerated() { copies[point, default: []].append(vertex) }
            var keys = UniqueNameAllocator(), outside = [String]()
            for shape in geometry.shapes {
                var deltas = [UInt64: SIMD3<Double>]()
                for (point, delta) in zip(shape.points, shape.deltas) where delta != .zero {
                    for vertex in copies[point] ?? [] { deltas[vertices[vertex], default: .zero] += linear * delta }
                }
                var value = ShapeKey(name: keys.allocate(shape.name, fallback: "Shape"), vertexDeltas: deltas)
                if abs(shape.weight) > 1e-6, abs(shape.weight - 1) > 1e-6 { value.widen(toInclude: shape.weight) }
                value.weight = value.limited(shape.weight)
                if !ShapeKey.limits.contains(shape.weight) { outside.append(shape.name) }
                data.shapeKeys.append(value)
                shapeTargets[shape.channel, default: []].append((object.id, value.id, shape.full))
            }
            if !outside.isEmpty { note("Shape keys work from -1000 to 1000 percent. \(Self.list(outside)) on ‘\(model.name)’ went further and was limited.") }
        }

        if let skin {
            let slot = Dictionary(uniqueKeysWithValues: armatures[skin.armature].joints.enumerated().map { ($1, UInt16($0)) })
            var influences = [[(joint: UInt16, weight: Double)]](repeating: [], count: geometry.points.count)
            for cluster in geometry.clusters {
                guard let joint = nodeIndex[cluster.model].flatMap({ slot[$0] }) else { continue }
                for (point, weight) in zip(cluster.points, cluster.weights) where weight > 0 {
                    if let known = influences[point].firstIndex(where: { $0.joint == joint }) { influences[point][known].weight += weight } else {
                        influences[point].append((joint, weight))
                    }
                }
            }
            var weights = [UInt64: VertexSkinInfluence](), loose = 0, trimmed = 0
            weights.reserveCapacity(vertices.count)
            for (vertex, point) in built.points.enumerated() {
                let all = influences[point].sorted { ($1.weight, $0.joint) < ($0.weight, $1.joint) }, total = all.reduce(0) { $0 + $1.weight }
                if total <= 1e-6 { loose += 1 }
                let counts = { (kept: Int) in all.dropFirst(kept).contains { $0.weight > total * 0.001 } }
                if counts(VertexSkinInfluence.most) { trimmed += 1 }
                // Traces behind the fourth bone do not make a point one that follows more.
                if counts(4), let more = VertexSkinInfluence(shares: all.map { (bone: $0.joint, share: Float($0.weight / total)) }, limit: VertexSkinInfluence.most) {
                    weights[vertices[vertex]] = more
                    continue
                }
                var joints = SIMD4<UInt16>.zero, values = SIMD4<Float>(1, 0, 0, 0)
                if total > 1e-6 {
                    values = .zero
                    for (k, entry) in all.prefix(4).enumerated() { (joints[k], values[k]) = (entry.joint, Float(entry.weight / total)) }
                }
                weights[vertices[vertex]] = VertexSkinInfluence(jointIndices: joints, weights: values)
            }
            if loose > 0 { note("\(loose) vertices of ‘\(model.name)’ had no bone. They now follow the first bone.") }
            if trimmed > 0 { note("\(trimmed) vertices of ‘\(model.name)’ followed more than eight bones. The eight strongest were kept.") }
            data.skinBinding = MeshSkinBinding(skeletonID: armatures[skin.armature].rigs[skin.rig].id, vertexWeights: weights, useDualQuaternion: geometry.dualQuaternion)
        }
        object.kind = .mesh(data)
    }

    // MARK: - Materials

    private enum Slot: Int, CaseIterable { case color, normal, emission, surface, smoothSurface, occlusion }

    /// Matches the property names that common tools use for the three maps MacPoly reads.
    private static func slot(_ property: String) -> Slot? {
        switch property {
        case SurfacePacking.occlusionRoughnessMetal.property: return .surface
        case SurfacePacking.metalOcclusionSmoothness.property: return .smoothSurface
        case SurfacePacking.occlusionProperty: return .occlusion
        default: break
        }
        switch property.components(separatedBy: "|").last?.lowercased() ?? "" {
        case "diffusecolor", "tex_color_map", "base_color_map", "basecolor", "basecolor_map": return .color
        case "normalmap", "tex_normal_map", "norm_map", "normalcamera": return .normal
        case "emissivecolor", "tex_emissive_map", "emit_color_map", "emissioncolor": return .emission
        default: return nil
        }
    }

    mutating func material(_ source: FBXDocument.Object, mesh: MeshHandle) throws -> MaterialID {
        var textures = [Slot: FBXDocument.Object](), ignored = Set<String>()
        for link in file.children[source.id] ?? [] {
            guard let property = link.property, var texture = file.objects[link.id], ["Texture", "LayeredTexture"].contains(texture.kind) else { continue }
            guard let slot = Self.slot(property), textures[slot] == nil else { ignored.insert(property); continue }
            if texture.kind == "LayeredTexture" {
                guard let first = file.linked(to: texture.id, kind: "Texture").first else { continue }
                note("‘\(source.name)’ layers several textures. Only the first one was read.")
                texture = first
            }
            textures[slot] = texture
        }
        let maps = Slot.allCases.map { slot -> UInt32? in
            guard let set = textures[slot]?.text("UVSet"), let layer = mesh.uvLayers.first(where: { $0.name == set }), layer.id != mesh.uvLayers.first?.id else { return nil }
            return layer.id
        }
        let key = MaterialKey(material: source.id, maps: maps)
        if let known = materials[key] { return known }
        if !ignored.isEmpty { note("‘\(source.name)’ has textures for \(ignored.sorted().joined(separator: ", ")). They were left out.") }

        func unit(_ value: Double) -> Double { max(0, min(1, value)) }
        var color = (source.vector("DiffuseColor") ?? source.vector("Diffuse") ?? [0.8, 0.8, 0.8]) * (source.number("DiffuseFactor") ?? 1)
        color = simd_clamp(color, .zero, .one)
        let clear = source.vector("TransparentColor") ?? .one, factor = source.number("TransparencyFactor") ?? 0
        let opacity = unit(source.values["Opacity"] != nil ? source.number("Opacity") ?? 1 : 1 - factor * (clear.x + clear.y + clear.z) / 3)
        let glow = simd_max(.zero, (source.vector("EmissiveColor") ?? source.vector("Emissive") ?? .zero) * (source.number("EmissiveFactor") ?? 1))
        // Phong has no roughness or metalness. Blender and MacPoly share one way to store them.
        let shine = max(0, source.number("Shininess") ?? source.number("ShininessExponent") ?? 25)
        let paired = isOwn || file.creator.contains("Blender")
        var result = MaterialResource(name: materialNames.allocate(source.name, fallback: "Material"), baseColorFactor: SIMD4(color, opacity),
                                      metallicFactor: paired ? unit(source.number("ReflectionFactor") ?? 0) : 0,
                                      roughnessFactor: unit(1 - sqrt(shine) / 10), emissiveFactor: glow, alphaMode: opacity < 0.9999 ? .blend : .opaque)
        for (slot, texture) in textures.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            guard let image = try image(texture, material: source.name) else { continue }
            func wrap(_ key: String) -> SamplerWrap { texture.number(key) == 1 ? .clampToEdge : .repeat }
            let binding = TextureBinding(imageID: image, wrapS: wrap("WrapModeU"), wrapT: wrap("WrapModeV"), uvLayerID: maps[slot.rawValue])
            if simd_distance(texture.vector("Scaling") ?? .one, .one) > 1e-6 || simd_length(texture.vector("Translation") ?? .zero) > 1e-6
                || simd_length(texture.vector("Rotation") ?? .zero) > 1e-6 {
                note("A texture of ‘\(source.name)’ is moved, turned or scaled. It now fills the UV map as it is.")
            }
            switch slot {
            case .color:
                result.baseColorTexture = binding
                // FBX replaces the color with the texture. MacPoly multiplies them.
                if !paired { result.baseColorFactor = SIMD4(1, 1, 1, opacity) }
            case .normal: result.normalTexture = pointsUp(source, picture: image) ? relief.turned(binding, in: &snapshot.images) : binding
            case .emission:
                result.emissiveTexture = binding
                if result.emissiveFactor == .zero { result.emissiveFactor = .one }
            case .surface, .smoothSurface:
                guard let source = snapshot.images[image], let found = try Self.surfacePicture(source, slot == .surface ? .occlusionRoughnessMetal : .metalOcclusionSmoothness) else { continue }
                var id = found.image.id
                if id != image {
                    // The engine's order gives way to ours, once for all materials that share the picture.
                    if let known = imageHashes[found.image.sha256] { id = known } else { snapshot.images[id] = found.image; imageHashes[found.image.sha256] = id }
                    unpacked.insert(image)
                }
                result.metallicRoughnessTexture = TextureBinding(imageID: id, wrapS: binding.wrapS, wrapT: binding.wrapT, uvLayerID: binding.uvLayerID)
                if found.hasOcclusion { result.occlusionTexture = result.metallicRoughnessTexture }
                (result.metallicFactor, result.roughnessFactor) = (1, 1)
            case .occlusion: result.occlusionTexture = binding
            }
        }
        materials[key] = result.id
        snapshot.materials[result.id] = result
        return result.id
    }

    /// FBX has no rule for the green of a relief picture. Our own files say it, and the picture itself often shows it.
    private func pointsUp(_ material: FBXDocument.Object, picture: ImageID) -> Bool {
        if isOwn { return material.text(FBXScene.reliefNote) == "up" }
        return snapshot.images[picture].flatMap(ReliefDirection.shown) != .down
    }

    private mutating func image(_ texture: FBXDocument.Object, material: String) throws -> ImageID? {
        let video = file.linked(to: texture.id, kind: "Video").first
        let id = video?.id ?? texture.id
        if let known = images[id] { return known }
        func paths(_ object: FBXDocument.Object?) -> [String] {
            ["RelativeFilename", "FileName", "Filename"].compactMap { object?.node[$0]?.properties.first?.string }.filter { !$0.isEmpty }
        }
        let references = paths(video) + paths(texture)
        let title = references.first.map { $0.replacingOccurrences(of: "\\", with: "/") }.map { ($0 as NSString).lastPathComponent } ?? texture.name
        var bytes: Data?
        if case .raw(let content)? = video?.node["Content"]?.properties.first, !content.isEmpty { bytes = content }
        if bytes == nil, let source {
            // Try the written relative path, then a file of that name beside the FBX file.
            var tried = Set<String>()
            for reference in references.map({ $0.replacingOccurrences(of: "\\", with: "/") }).flatMap({ [$0, ($0 as NSString).lastPathComponent] }) where tried.insert(reference).inserted {
                guard let escaped = reference.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { continue }
                if let found = try? source.root.read(escaped, relativeTo: source.url, maximumBytes: 256 << 20) { bytes = found; break }
            }
        }
        guard let bytes else {
            note(source == nil ? "The image ‘\(title)’ is a separate file. Choose its folder to include it." : "The image ‘\(title)’ was not found in the chosen folder.")
            images[id] = .some(nil)
            return nil
        }
        guard let header = try? ExchangeImageValidator.validateImageHeader(data: bytes) else {
            note("The image ‘\(title)’ on ‘\(material)’ is not a PNG or JPEG file up to 8,192 pixels wide. It was left out.")
            images[id] = .some(nil)
            return nil
        }
        let hash = ImageResource.computeSHA256Hex(bytes)
        if let known = imageHashes[hash] { images[id] = known; return known }
        imageBytes += header.decodedRGBABytes
        guard imageBytes <= ExchangeLimits.maxDecodedTextureBytes else { throw ExchangeError.invalidInput("The textures need more than 1 GB of memory.") }
        let stem = (title as NSString).deletingPathExtension
        let resource = ImageResource(name: stem.isEmpty ? "Texture" : stem, sha256: hash, format: header.format, width: header.width, height: header.height, encodedBytes: bytes)
        snapshot.images[resource.id] = resource
        images[id] = resource.id
        imageHashes[hash] = resource.id
        return resource.id
    }

    // MARK: - Report

    private mutating func reportOmissions() {
        reportOptics()
        var empties = [String](), shapes = [String]()
        for (index, node) in nodes.enumerated() {
            let attributes = file.linked(to: node.model.id, kind: "NodeAttribute").map(\.type)
            if aims[index] == nil, attributes.contains(where: { $0 == "Camera" || $0 == "Light" }) || ["Camera", "Light"].contains(node.model.type) { empties.append(node.model.name) }
            // The first patch of an object without a mesh came in. fill() names the ones it could not read.
            var patches = node.geometry == nil ? 1 : 0
            let other = file.linked(to: node.model.id, kind: "Geometry").filter { shape in
                if shape.type == "NurbsSurface", patches > 0 { patches -= 1; return false }
                return shape.type != "Mesh" && shape.type != "Shape"
            }
            if !other.isEmpty { shapes.append(node.model.name) }
        }
        if !empties.isEmpty { note("Cameras and lights without settings came in as empty objects: \(Self.list(empties)).") }
        if !shapes.isEmpty { note("Curves, trimmed surfaces and extra surfaces were left out: \(Self.list(shapes)).") }
        if options.staticOnly {
            if file.objects.values.contains(where: { $0.kind == "Deformer" || $0.kind == "AnimationStack" }) {
                note("Skeletons, shape keys and clips were left out because this is a static import.")
            }
        }
        let known: Set = ["Model", "NodeAttribute", "Geometry", "Material", "Texture", "LayeredTexture", "Video", "Deformer", "Pose", "AnimationStack", "AnimationLayer",
                          "AnimationCurveNode", "AnimationCurve", "CollectionExclusive", "DisplayLayer", "SceneInfo", "Document"]
        let others = Set(file.objects.values.map(\.kind)).subtracting(known)
        if !others.isEmpty { note("Other data was left out: \(others.sorted().joined(separator: ", ")).") }
    }
}
