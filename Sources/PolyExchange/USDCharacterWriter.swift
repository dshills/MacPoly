import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Characters in USD: skeletons with their motion, meshes with skin weights, and shape keys with moving weights.
///
/// Everything is written in meters with Y up, like the rest of the file. The group around a skeleton has no transform,
/// so bones stand in the world and no program can apply a size or a turn twice.
struct USDCharacters {
    /// A mesh in the shape that the bones and shape keys start from.
    struct Figure {
        let object: ObjectID
        let rig: SkeletonID
        let points: [SIMD3<Double>]
        /// The point of the mesh behind each of `points`.
        let sources: [UInt64]
        /// Corners of each face. All have three, unless the program that opens the file smooths the mesh.
        let sizes: [Int]
        /// The corners of all faces, as places in `points`.
        let corners: [Int]
        /// One per corner, or none for a mesh that is smoothed later.
        let normals: [SIMD3<Float>]
        let maps: [SIMD2<Float>]
        /// First face, number of faces and the material of each part.
        let parts: [(first: Int, count: Int, material: MaterialID?)]
        /// `influences` per point.
        let joints: [Int]
        let weights: [Float]
        let influences: Int
        let bind: simd_double4x4
        let isDual: Bool
        let isDoubleSided: Bool
        let smoothing: USDSmoothing?
        /// Pairs of `points`.
        let creases: [Int]
        var shapes: [Shape]
    }

    struct Shape {
        let key: ShapeKeyID
        /// The name in the motion of the skeleton, which all of its meshes share.
        let token: String
        let points: [Int]
        let offsets: [SIMD3<Double>]
        /// One for each frame.
        var values = [Double]()
    }

    struct Rig {
        let id: SkeletonID
        let name: String
        /// Parents first, as paths such as Hips/Spine.
        let paths: [String]
        let joints: [JointNode]
        let bind: [simd_double4x4]
        /// One still joint that only carries the shape keys of a mesh without an armature. USD moves shape keys no other way.
        /// It stands inside its object, whose own motion stays as it is.
        var isStandIn = false
        /// USD default time is the solved pose without a clip, even for a one-frame clip.
        var untimed: [Transform]?
        /// For each frame, one per joint.
        var poses = [[Transform]]()

        func transforms(_ solved: EvaluatedPose) -> [Transform] {
            joints.map { joint in
                let rest = joint.restLocalTransform
                return Transform(translation: solved.jointTranslations[joint.id] ?? rest.translation, rotation: solved.jointRotations[joint.id] ?? rest.rotation,
                                 scale: solved.jointScales[joint.id] ?? rest.scale)
            }
        }
    }

    /// What keeps a mesh from following a skeleton in the file, and what the person can do about it.
    struct Obstacle: Error {
        /// Reads on after “because”.
        let cause: String
        /// Reads on after “To keep the skeleton,”.
        let remedy: String
    }

    /// Objects at the top of the scene that belong into one group, because they share a skeleton.
    struct Group {
        let name: String
        let members: [ObjectID]
        let rigs: [SkeletonID]
    }

    private(set) var figures = [ObjectID: Figure]()
    private(set) var rigs = [SkeletonID: Rig]()
    private(set) var frames = [Int]()
    private var clipName: String?
    private(set) var losses = [ExchangeLossItem]()
    private(set) var notes = [String]()
    private(set) var errors = [DiagnosticItem]()
    /// Meshes that a skeleton cannot carry, with the reason.
    private(set) var refused = [ObjectID: Obstacle]()

    static let maximumSamples = 16_000_000, maximumFrames = 100_000
    private static var tooLong: ExchangeError { .invalidInput("The motion of the characters is too long to write. Shorten the clip or export fewer characters.") }

    /// Meshes with an armature. Everything else in a scene is written as it always was.
    static func members(of scene: DocumentSnapshot, in ids: Set<ObjectID>) -> Set<ObjectID> {
        ids.filter { id in
            guard let binding = scene.objects[id]?.kind.meshData?.skinBinding, let rig = scene.skeletons[binding.skeletonID] else { return false }
            return !rig.joints.isEmpty && !binding.vertexWeights.isEmpty
        }
    }

    /// Meshes with shape keys and without an armature.
    static func faces(of scene: DocumentSnapshot, in ids: Set<ObjectID>) -> Set<ObjectID> {
        let bound = members(of: scene, in: ids)
        return ids.filter { id in
            guard !bound.contains(id), let data = scene.objects[id]?.kind.meshData else { return false }
            return data.shapeKeys.contains { !$0.vertexDeltas.isEmpty }
        }
    }

    init() {}

    /// `faces` move by shape keys alone. Those whose keys stand still in the clip are not taken in, so they are written as before.
    init(_ source: DocumentSnapshot, ids figureIDs: Set<ObjectID>, faces: Set<ObjectID> = [], clip: AnimationClip?, evaluator: SceneEvaluator) throws {
        guard !figureIDs.isEmpty || !faces.isEmpty else { return }
        let faces = faces.subtracting(figureIDs), ids = figureIDs.union(faces)
        let scene = source.deliveringShapeKeys().bakingRiggedSculpts()
        // Subdivision comes after the bones here and in USD, so the file can hold the coarse mesh with its bones.
        var smoothings = [ObjectID: USDSmoothing](), coarse = scene
        for id in ids {
            guard let data = scene.objects[id]?.kind.meshData, let taken = USDSmoothing.taken(from: data) else { continue }
            smoothings[id] = taken.smoothing
            coarse.objects[id]?.kind = .mesh(taken.coarse)
        }
        // The undeformed meshes. Modifiers work on them, as in glTF.
        var still = coarse
        still.renderSettings.activeClipID = nil
        still.propertyAnimation = nil
        for id in ids {
            guard var data = still.objects[id]?.kind.meshData else { continue }
            data.skinBinding = nil
            data.shapeKeys = []
            still.objects[id]?.kind = .mesh(data)
        }
        let packet = evaluator.evaluate(snapshot: still, clipID: nil, frame: 0, quality: .full)
        errors += packet.diagnostics.filter { $0.severity == .error }
        guard errors.isEmpty else { return }

        // Without a clip there is one pose, the one that the app shows. It becomes the start of the skeleton, without any motion.
        let live = clip.flatMap { scene.clips[$0.id] }
        frames = [0]
        if let live {
            clipName = live.name
            let end = max(live.startFrame, live.endFrame, live.terminalKeyFrame ?? live.endFrame), (span, overflow) = end.subtractingReportingOverflow(live.startFrame)
            guard !overflow, span < Self.maximumFrames else { throw Self.tooLong }
            frames = Array(live.startFrame...end)
        }
        func pose(_ frame: Int, clip: AnimationClip?) throws -> (pose: EvaluatedPose, worlds: [ObjectID: simd_double4x4]) {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip?.id, tick: clip?.tick(atFrame: frame) ?? 0)
            guard !result.hasErrors else { throw ExchangeError.invalidInput(result.diagnostics.map(\.message).joined(separator: " ")) }
            return (result.pose, try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: result.pose))
        }
        let start = try pose(frames[0], clip: live)
        try addRigs(scene, ids: figureIDs, worlds: start.worlds)
        let instances = Dictionary(packet.instances.map { ($0.objectID, $0) }, uniquingKeysWith: { a, _ in a })
        var tokens = [SkeletonID: Set<String>](), reworked = [String]()
        for id in scene.objectOrder where ids.contains(id) && refused[id] == nil {
            try Task.checkCancellation()
            guard let object = coarse.objects[id], let data = object.kind.meshData else { continue }
            let isFace = faces.contains(id), rigID = isFace ? SkeletonID(rawValue: id.rawValue) : data.skinBinding?.skeletonID
            if isFace, let rigID { rigs[rigID] = Rig(id: rigID, name: object.name, paths: ["Root"], joints: [], bind: [matrix_identity_double4x4], isStandIn: true) }
            guard let rig = rigID.flatMap({ rigs[$0] }) else { continue }
            guard let instance = instances[id], let mesh = packet.meshes[instance.contentKey], mesh.displayMesh.indexCount > 0 else {
                refused[id] = .init(cause: "it has no triangles of its own", remedy: "apply its nodes and modifiers")
                continue
            }
            guard let world = start.worlds[id], world.isFinite, abs(world.upperLeft3x3.determinant) > 1e-18 else {
                refused[id] = .init(cause: "its size is zero at the start", remedy: "give it a size")
                continue
            }
            do {
                figures[id] = try figure(object, data, rig: rig, mesh: mesh, instance: instance, base: scene.meshes[data.meshID], world: world, smoothing: smoothings[id], scene: scene, tokens: &tokens[rig.id, default: []])
                if data.modifiers.contains(where: \.enabled) { reworked.append(object.name) }
            } catch let error as Obstacle { refused[id] = error }
        }
        rigs = rigs.filter { rig in figures.values.contains { $0.rig == rig.key } }
        if live != nil, rigs.values.contains(where: { !$0.isStandIn }) {
            // Solve in world space just as for numeric times, including armature placement, IK and pose overrides.
            let rest = try pose(0, clip: nil)
            let solved = try SkinningEvaluator.bakingRig(snapshot: scene, pose: rest.pose, objectWorldMatrices: rest.worlds, inWorld: true)
            for id in rigs.keys { rigs[id]!.untimed = rigs[id]!.transforms(solved) }
        }
        let stuck = refused.keys.filter(faces.contains), moving = try sample(scene, faces: Set(stuck), start: start.worlds) { try pose($0, clip: live) }
        // Only what moves needs another way. A face at rest is written as before.
        for id in stuck where !moving.contains(id) { refused[id] = nil }
        for id in faces where figures[id]?.shapes.allSatisfy({ shape in shape.values.allSatisfy { $0 == shape.values.first } }) == true { figures[id] = nil }
        rigs = rigs.filter { rig in figures.values.contains { $0.rig == rig.key } }
        if live == nil { try keepOnlyExact(coarse, worlds: start.worlds, evaluator: evaluator) }
        reworked.removeAll { name in !figures.keys.contains { scene.objects[$0]?.name == name } }
        if live != nil, !reworked.isEmpty {
            losses.append(.init(code: .animation, message: "Modifiers on characters are worked out on the undeformed mesh, as in glTF, and then follow the bones. Bends may differ a little.",
                                affectedEntities: reworked.sorted()))
        }
        let smoothed = figures.values.filter { $0.smoothing != nil }.compactMap { scene.objects[$0.object]?.name }.sorted()
        if !smoothed.isEmpty {
            losses.append(.init(code: .animation, message: "These are written as coarse meshes that keep their bones and shape keys. The program that opens the file smooths them, by the same rules as MacPoly (Catmull-Clark). Some programs show only the coarse mesh. If yours does, apply the Subdivide modifier before you bind the mesh.",
                                affectedEntities: smoothed))
        }
        let crowded = figures.values.compactMap { figure in scene.objects[figure.object].flatMap { ($0.kind.meshData?.skinBinding?.usesMoreBones ?? false) ? $0.name : nil } }.sorted()
        if !crowded.isEmpty {
            losses.append(.init(code: .animation, message: "Some points follow more than four bones. The USD file keeps the four strongest of each.", affectedEntities: crowded))
        }
        let talking = faces.filter { figures[$0] != nil }
        if !talking.isEmpty { notes.append("Moving shape keys are written for \(talking.compactMap { scene.objects[$0]?.name }.sorted().joined(separator: ", ")).") }
        if figures.count > talking.count {
            notes.append(live == nil ? "Characters are written with their skeleton, skin weights and shape keys, in the pose that the app shows."
                : "Characters are written with their skeleton, skin weights, motion and shape keys, once per frame. Feet that are held in place arrive as motion of the bones.")
        }
    }

    // MARK: - Reading the scene

    private mutating func addRigs(_ scene: DocumentSnapshot, ids: Set<ObjectID>, worlds: [ObjectID: simd_double4x4]) throws {
        let wanted = Dictionary(grouping: ids.sorted(), by: { scene.objects[$0]?.kind.meshData?.skinBinding?.skeletonID })
        for (id, wearers) in wanted.sorted(by: { ($0.key?.uuidString ?? "") < ($1.key?.uuidString ?? "") }) {
            guard let id, let skeleton = scene.skeletons[id] else { continue }
            do {
                try skeleton.validateRig()
                var done = [JointID: String](), used = [JointID?: Set<String>](), ordered = [JointNode](), waiting = skeleton.joints
                while !waiting.isEmpty {
                    let ready = waiting.filter { joint in joint.parentJointID.map { done[$0] != nil } ?? true }
                    guard !ready.isEmpty else { throw ExchangeError.invalidInput("A bone has a missing or circular parent.") }
                    for joint in ready {
                        try joint.restLocalTransform.validate()
                        let name = USDExporter.uniqueUSDIdentifier(joint.name, used: &used[joint.parentJointID, default: []], fallback: "Joint")
                        done[joint.id] = joint.parentJointID.flatMap { done[$0] }.map { $0 + "/" + name } ?? name
                        ordered.append(joint)
                    }
                    waiting.removeAll { done[$0.id] != nil }
                }
                // Where an armature stands when the file starts is part of its bind pose.
                let place = skeleton.place(in: worlds) ?? matrix_identity_double4x4, bind = ordered.map { place * $0.inverseBindMatrix.inverse }
                guard bind.allSatisfy(\.isFinite) else { throw ExchangeError.invalidInput("A bone has a bind matrix that cannot be used.") }
                rigs[id] = Rig(id: id, name: skeleton.name, paths: ordered.compactMap { done[$0.id] }, joints: ordered, bind: bind)
            } catch {
                for wearer in wearers {
                    refused[wearer] = .init(cause: "its armature ‘\(skeleton.name)’ cannot be used (\(error.localizedDescription.trimmingCharacters(in: .punctuationCharacters)))", remedy: "repair the armature")
                }
            }
        }
    }

    private func figure(_ object: SceneObject, _ whole: MeshObjectData, rig: Rig, mesh: EvaluatedRenderMesh, instance: RenderInstance, base: MeshHandle?, world: simd_double4x4, smoothing: USDSmoothing?,
                        scene: DocumentSnapshot, tokens: inout Set<String>) throws -> Figure {
        // Nothing is lost when the shape is written frame by frame, so nothing needs to be worked out on the undeformed mesh.
        if rig.isStandIn, whole.geometryGraph != nil || whole.modifiers.contains(where: \.enabled) {
            throw Obstacle(cause: "modifiers or nodes work on its finished shape", remedy: "apply them")
        }
        if smoothing != nil, let obstacle = USDSmoothing.obstacle(mesh.meshHandle) { throw obstacle }
        let handle = mesh.meshHandle, display = mesh.displayMesh, data = whole.leavingOutHiddenPoints(of: base, shown: handle)
        var skin: (binding: MeshSkinBinding, skeleton: SkeletonResource)?
        if !rig.isStandIn {
            guard let binding = data.skinBinding, let skeleton = scene.skeletons[binding.skeletonID] else { throw Obstacle(cause: "its armature is missing", remedy: "choose one") }
            guard binding.weightReport(mesh: handle, skeleton: skeleton).isValid else {
                throw data.modifiers.contains(where: \.enabled) || data.geometryGraph != nil
                    ? Obstacle(cause: "a modifier or its nodes make points that follow no bone", remedy: "apply them before you bind the mesh")
                    : Obstacle(cause: "its skin weights are damaged", remedy: "normalize them")
            }
            skin = (binding, skeleton)
        }
        var place = [UInt64: Int](), points = [SIMD3<Double>](), ids = [UInt64]()
        var sizes = [Int](), corners = [Int](), normals = [SIMD3<Float>](), maps = [SIMD2<Float>](), parts = [(first: Int, count: Int, material: MaterialID?)](), creases = [Int]()
        func material(_ slot: Int) -> MaterialID? { instance.materialSlots.indices.contains(slot) ? instance.materialSlots[slot] : nil }
        if smoothing != nil {
            // Smoothing needs the faces as they are. Triangles would give another surface.
            withExtendedLifetime(handle) {
                let own = Dictionary(uniqueKeysWithValues: handle.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) }), loops = handle.corners
                for (slot, faces) in Dictionary(grouping: handle.faces, by: \.materialSlot).sorted(by: { $0.key < $1.key }) {
                    parts.append((sizes.count, faces.count, material(Int(slot))))
                    for face in faces {
                        sizes.append(Int(face.cornerCount))
                        for corner in loops[Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)] {
                            if place[corner.vertexID] == nil {
                                place[corner.vertexID] = points.count
                                ids.append(corner.vertexID)
                                points.append(own[corner.vertexID] ?? SIMD3(repeating: .nan))
                            }
                            corners.append(place[corner.vertexID] ?? 0)
                            maps.append(SIMD2(corner.uv.x, 1 - corner.uv.y))
                        }
                    }
                }
            }
            creases = USDSmoothing.creases(handle, place: place)
        } else {
            let vertices = display.vertices, indices = display.indices
            for vertex in vertices where place[vertex.vertexID] == nil {
                place[vertex.vertexID] = points.count
                ids.append(vertex.vertexID)
                points.append(SIMD3(Double(vertex.position.x), Double(vertex.position.y), Double(vertex.position.z)))
            }
            var ranges = display.submeshes.filter { $0.indexCount > 0 }.map { (slot: Int($0.materialSlot), start: Int($0.indexOffset), count: Int($0.indexCount)) }
            if ranges.isEmpty { ranges = [(0, 0, display.indexCount)] }
            corners.reserveCapacity(display.indexCount)
            for range in ranges {
                parts.append((corners.count / 3, range.count / 3, material(range.slot)))
                for i in range.start..<range.start + range.count {
                    let corner = vertices[Int(indices[i])]
                    corners.append(place[corner.vertexID] ?? 0)
                    normals.append(SIMD3(corner.normal.x, corner.normal.y, corner.normal.z))
                    maps.append(SIMD2(corner.uv.x, 1 - corner.uv.y))
                }
            }
            sizes = .init(repeating: 3, count: corners.count / 3)
        }
        guard points.allSatisfy(\.isFinite) else { throw Obstacle(cause: "it has points without a place", remedy: "repair the mesh") }

        let slots = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.id, $0) })
        var joints = [Int](), weights = [Float]()
        joints.reserveCapacity(points.count * 4)
        weights.reserveCapacity(points.count * 4)
        if let skin { for id in ids {
            guard let influence = skin.binding.vertexWeights[id]?.four else { throw Obstacle(cause: "some of its points follow no bone", remedy: "paint weights for them") }
            for k in 0..<4 {
                let weight = influence.weights[k], joint = Int(influence.jointIndices[k])
                joints.append(weight > 0 && skin.skeleton.joints.indices.contains(joint) ? slots[skin.skeleton.joints[joint].id] ?? 0 : 0)
                weights.append(max(0, weight))
            }
        } } else {
            joints = .init(repeating: 0, count: points.count)
            weights = .init(repeating: 1, count: points.count)
        }

        var shapes = [Shape]()
        for key in data.shapeKeys where !key.vertexDeltas.isEmpty {
            let moved = key.vertexDeltas.compactMap { id, delta in place[id].map { ($0, delta) } }.sorted { $0.0 < $1.0 }
            guard moved.count == key.vertexDeltas.count, moved.allSatisfy({ $0.1.isFinite }) else {
                throw Obstacle(cause: "the shape key ‘\(key.name)’ does not fit the mesh any more", remedy: "repair or remove the key")
            }
            // The parts of a mesh with several materials have names of this kind.
            let name = key.name.hasPrefix("Subset_") ? "Shape_" + key.name : key.name
            shapes.append(Shape(key: key.id, token: USDExporter.uniqueUSDIdentifier(name, used: &tokens, fallback: "Shape"), points: moved.map(\.0), offsets: moved.map(\.1)))
        }
        return Figure(object: object.id, rig: rig.id, points: points, sources: ids, sizes: sizes, corners: corners, normals: normals, maps: maps, parts: parts, joints: joints, weights: weights,
                      influences: skin == nil ? 1 : 4, bind: rig.isStandIn ? matrix_identity_double4x4 : world, isDual: skin?.binding.useDualQuaternion ?? false,
                      isDoubleSided: instance.materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0]?.doubleSided } ?? false, smoothing: smoothing, creases: creases, shapes: shapes)
    }

    /// Solves every frame the way FBX and glTF do, so that goals, held feet, followed bones and carried armatures become plain motion of the bones.
    /// Returns those of `faces` whose shape keys move.
    private mutating func sample(_ scene: DocumentSnapshot, faces: Set<ObjectID>, start: [ObjectID: simd_double4x4],
                                 pose: (Int) throws -> (pose: EvaluatedPose, worlds: [ObjectID: simd_double4x4])) throws -> Set<ObjectID> {
        guard !figures.isEmpty || !faces.isEmpty else { return [] }
        let numbers = Int128(frames.count) * Int128(rigs.values.reduce(0) { $0 + $1.joints.count } * 3 + figures.values.reduce(0) { $0 + $1.shapes.count })
        guard numbers <= Int128(Self.maximumSamples) else { throw Self.tooLong }
        let order = figures.keys.sorted(), before = Dictionary(uniqueKeysWithValues: order.map { ($0, offset(of: $0, scene, start)) })
        var drifting = Set<ObjectID>(), weights = [ObjectID: [[Double]]]()
        for id in order { weights[id] = figures[id]!.shapes.map { _ in [] } }
        let limits = Dictionary(scene.objects.values.flatMap { $0.kind.meshData?.shapeKeys ?? [] }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let watched = faces.flatMap { id in (scene.objects[id]?.kind.meshData?.shapeKeys ?? []).filter { !$0.vertexDeltas.isEmpty }.map { (id, $0) } }
        var first = [ShapeKeyID: Double](), moving = Set<ObjectID>()
        for frame in frames {
            try Task.checkCancellation()
            let now = try pose(frame), solved = try SkinningEvaluator.bakingRig(snapshot: scene, pose: now.pose, objectWorldMatrices: now.worlds, inWorld: true)
            for id in rigs.keys {
                rigs[id]!.poses.append(rigs[id]!.transforms(solved))
            }
            for (id, key) in watched {
                let weight = solved.shapeKeyWeights[key.id] ?? key.weight
                if let old = first[key.id] { if old != weight { moving.insert(id) } } else { first[key.id] = weight }
            }
            for id in order {
                for (k, shape) in figures[id]!.shapes.enumerated() {
                    let still = limits[shape.key]?.weight ?? 0, weight = solved.shapeKeyWeights[shape.key] ?? still
                    weights[id]![k].append(weight.isFinite ? weight : 0)
                }
                if let old = before[id] ?? nil, let new = offset(of: id, scene, now.worlds), old.distance(to: new) > 1e-5 { drifting.insert(id) }
            }
        }
        for id in order {
            for k in figures[id]!.shapes.indices { figures[id]!.shapes[k].values = weights[id]![k] }
        }
        if !drifting.isEmpty {
            losses.append(.init(code: .animation, message: "The mesh object moves in addition to its skeleton. Other programs follow only the bones.",
                                affectedEntities: drifting.compactMap { scene.objects[$0]?.name }.sorted()))
        }
        return moving
    }

    /// A single pose has to look exactly as the app shows it. Modifiers that work on the bent shape can change it in a way that no skeleton gives, and then plain geometry is better.
    private mutating func keepOnlyExact(_ scene: DocumentSnapshot, worlds: [ObjectID: simd_double4x4], evaluator: SceneEvaluator) throws {
        let changed = figures.keys.filter { id in
            guard let data = scene.objects[id]?.kind.meshData else { return true }
            return data.geometryGraph != nil || data.modifiers.contains(where: \.enabled)
        }
        guard !changed.isEmpty else { return }
        let packet = evaluator.evaluate(snapshot: scene, clipID: nil, frame: 0, quality: .full)
        let instances = Dictionary(packet.instances.map { ($0.objectID, $0) }, uniquingKeysWith: { a, _ in a })
        for id in changed.sorted() {
            try Task.checkCancellation()
            guard let figure = figures[id], let rig = rigs[figure.rig], let pose = rig.poses.first, let instance = instances[id], let world = worlds[id],
                  let mesh = packet.meshes[instance.contentKey], figure.influences == 4, !figure.isDual else {
                figures[id] = nil
                continue
            }
            var bones = [simd_double4x4](), slots = [JointID: Int]()
            for (i, joint) in rig.joints.enumerated() {
                slots[joint.id] = i
                bones.append((joint.parentJointID.flatMap { slots[$0] }.map { bones[$0] } ?? matrix_identity_double4x4) * pose[i].matrix)
            }
            let moves = zip(bones, rig.bind).map { $0 * $1.inverse * figure.bind }
            var points = figure.points
            for shape in figure.shapes { for (point, offset) in zip(shape.points, shape.offsets) { points[point] += offset * (shape.values.first ?? 0) } }
            let shown = withExtendedLifetime(mesh) {
                Dictionary(mesh.displayMesh.vertices.map { ($0.vertexID, SIMD3(Double($0.position.x), Double($0.position.y), Double($0.position.z))) }, uniquingKeysWith: { a, _ in a })
            }
            let isExact = shown.count == points.count && points.indices.allSatisfy { i in
                guard let wanted = shown[figure.sources[i]] else { return false }
                let made = (0..<4).reduce(SIMD3<Double>.zero) { $0 + Double(figure.weights[4 * i + $1]) * moves[figure.joints[4 * i + $1]].transformPoint(points[i]) }
                return simd_distance(made, world.transformPoint(wanted)) < 1e-4
            }
            if !isExact { figures[id] = nil }
        }
        rigs = rigs.filter { rig in figures.values.contains { $0.rig == rig.key } }
    }

    /// Where a mesh stands as seen from the armature that carries it.
    private func offset(of id: ObjectID, _ scene: DocumentSnapshot, _ worlds: [ObjectID: simd_double4x4]) -> simd_double4x4? {
        guard let world = worlds[id], let rig = figures[id].flatMap({ scene.skeletons[$0.rig] }) else { return nil }
        return (rig.place(in: worlds)?.inverse ?? matrix_identity_double4x4) * world
    }

    // MARK: - Groups

    /// Which objects at the top of the scene go into a group. `parent` leads up inside the file.
    func groups(top: [ObjectID], parent: (ObjectID) -> ObjectID?) -> [Group] {
        var users = [ObjectID: Set<SkeletonID>]()
        for (id, figure) in figures where rigs[figure.rig]?.isStandIn == false {
            var root = id, seen: Set = [id]
            while let next = parent(root), seen.insert(next).inserted { root = next }
            users[root, default: []].insert(figure.rig)
        }
        var result = [Group](), waiting = top.filter { users[$0] != nil }
        while let first = waiting.first {
            var shared = users[first]!, members: Set = [first], grows = true
            while grows {
                grows = false
                for id in waiting where !members.contains(id) && !users[id]!.isDisjoint(with: shared) {
                    members.insert(id)
                    shared.formUnion(users[id]!)
                    grows = true
                }
            }
            let ordered = shared.sorted { (rigs[$0]?.name ?? "", $0.uuidString) < (rigs[$1]?.name ?? "", $1.uuidString) }
            result.append(Group(name: ordered.first.flatMap { rigs[$0]?.name } ?? "Armature", members: waiting.filter(members.contains), rigs: ordered))
            waiting.removeAll(where: members.contains)
        }
        return result
    }

    // MARK: - Writing

    private static func number(_ value: Double) -> String {
        guard value.isFinite, abs(value) >= 1e-12 else { return "0" }
        var text = USDText()
        // Enough digits for every bit of a single precision number.
        text.general(value, precision: 9)
        return text.string
    }

    private static func triple(_ v: SIMD3<Double>) -> String { "(\(number(v.x)), \(number(v.y)), \(number(v.z)))" }

    /// USD multiplies row vectors, so each column here is a row there.
    private static func matrix(_ m: simd_double4x4) -> String {
        "( " + (0..<4).map { row in "(" + (0..<4).map { USDExporter.fmt(m[row][$0]) }.joined(separator: ", ") + ")" }.joined(separator: ", ") + " )"
    }

    private static func tokens(_ names: [String]) -> String { "[" + names.map { "\"\($0)\"" }.joined(separator: ", ") + "]" }

    // A display name is a USDA string, not an identifier or part of a path.
    private static func quotedName(_ name: String) -> String {
        var result = "\""
        for scalar in name.unicodeScalars {
            switch scalar {
            case "\"", "\\": result += "\\" + String(scalar)
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 32 || scalar.value == 127 { result += String(format: "\\x%02x", scalar.value) }
                else { result.unicodeScalars.append(scalar) }
            }
        }
        return result + "\""
    }

    /// The skeleton and its motion.
    func write(_ id: SkeletonID, prim: String, path: String, indent: String, into lines: inout [String]) {
        guard let rig = rigs[id] else { return }
        let inner = indent + "    ", deep = inner + "    ", names = Self.tokens(rig.paths)
        lines.append("\(indent)def Skeleton \"\(prim)\" (")
        lines.append("\(inner)prepend apiSchemas = [\"SkelBindingAPI\"]")
        lines.append("\(indent))")
        lines.append("\(indent){")
        lines.append("\(inner)uniform token[] joints = \(names)")
        lines.append("\(inner)uniform matrix4d[] bindTransforms = [\(rig.bind.map(Self.matrix).joined(separator: ", "))]")
        lines.append("\(inner)uniform matrix4d[] restTransforms = [\((rig.isStandIn ? rig.bind : rig.joints.map(\.restLocalTransform.matrix)).map(Self.matrix).joined(separator: ", "))]")
        lines.append("\(inner)rel skel:animationSource = <\(path)/Animation>")
        // The binding and prim path stay stable when the action is renamed.
        if let clipName, !clipName.isEmpty {
            lines.append("\(inner)def SkelAnimation \"Animation\" (")
            lines.append("\(deep)displayName = \(Self.quotedName(clipName))")
            lines.append("\(inner))")
        } else {
            lines.append("\(inner)def SkelAnimation \"Animation\"")
        }
        lines.append("\(inner){")
        if !rig.isStandIn { writeMotion(of: rig, names: names, indent: deep, into: &lines) }
        let shapes = figures.values.filter { $0.rig == id }.flatMap(\.shapes).sorted { $0.token < $1.token }
        if !shapes.isEmpty {
            lines.append("\(deep)uniform token[] blendShapes = \(Self.tokens(shapes.map(\.token)))")
            attribute("float[] blendShapeWeights", frames.indices.map { frame in "[" + shapes.map { Self.number($0.values[frame]) }.joined(separator: ", ") + "]" }, indent: deep, into: &lines)
        }
        lines.append("\(inner)}")
        lines.append("\(indent)}")
    }

    private func writeMotion(of rig: Rig, names: String, indent deep: String, into lines: inout [String]) {
        lines.append("\(deep)uniform token[] joints = \(names)")
        // The three belong together: without one of them, no joint moves.
        var turns = [[Quatd]]()
        for pose in rig.poses {
            turns.append(pose.enumerated().map { joint, transform in
                let turn = transform.rotation.normalized() ?? .identity
                // The short way from one frame to the next.
                return turns.last.map { turn.ensuredSignContinuity(relativeTo: $0[joint]) } ?? turn
            })
        }
        func vectors(_ pose: [Transform], _ component: KeyPath<Transform, SIMD3<Double>>) -> String {
            "[" + pose.map { Self.triple($0[keyPath: component]) }.joined(separator: ", ") + "]"
        }
        func rotations(_ pose: [Quatd]) -> String {
            "[" + pose.map { "(\(Self.number($0.w)), \(Self.number($0.x)), \(Self.number($0.y)), \(Self.number($0.z)))" }.joined(separator: ", ") + "]"
        }
        attribute("float3[] translations", rig.poses.map { vectors($0, \.translation) }, untimed: rig.untimed.map { vectors($0, \.translation) }, indent: deep, into: &lines)
        attribute("quatf[] rotations", turns.map(rotations), untimed: rig.untimed.map { rotations($0.map { $0.rotation.normalized() ?? .identity }) }, indent: deep, into: &lines)
        attribute("half3[] scales", rig.poses.map { vectors($0, \.scale) }, untimed: rig.untimed.map { vectors($0, \.scale) }, indent: deep, into: &lines)
    }

    /// A constant playback value still needs samples when it overrides the default.
    private func attribute(_ name: String, _ values: [String], untimed: String? = nil, indent: String, into lines: inout [String]) {
        guard let value = untimed ?? values.first else { return }
        lines.append("\(indent)\(name) = \(value)")
        guard values.contains(where: { $0 != value }) else { return }
        lines.append("\(indent)\(name).timeSamples = { \(zip(frames, values).map { "\($0): \($1)" }.joined(separator: ", ")) }")
    }

    /// A mesh that follows the skeleton at `skeleton`. `path` is its own place in the file.
    func write(_ id: ObjectID, path: String, skeleton: String, materials: [MaterialID: String], indent: String, into lines: inout [String]) {
        guard let figure = figures[id] else { return }
        let inner = indent + "    "
        lines.append("\(indent)def Mesh \"Mesh\" (")
        lines.append("\(inner)prepend apiSchemas = [\"MaterialBindingAPI\", \"SkelBindingAPI\"]")
        lines.append("\(indent))")
        lines.append("\(indent){")
        if let smoothing = figure.smoothing { smoothing.write(creases: figure.creases, indent: inner, into: &lines) } else {
            lines.append("\(inner)uniform token subdivisionScheme = \"none\"")
        }
        lines.append("\(inner)uniform bool doubleSided = \(figure.isDoubleSided ? "1" : "0")")
        lines.append("\(inner)int[] faceVertexCounts = [\(USDText.list(count: figure.sizes.count) { i, text in text.integer(figure.sizes[i]) })]")
        lines.append("\(inner)int[] faceVertexIndices = [\(USDText.list(count: figure.corners.count) { i, text in text.integer(figure.corners[i]) })]")
        lines.append("\(inner)point3f[] points = [\(figure.points.map(Self.triple).joined(separator: ", "))]")
        // A mesh that is smoothed later must not have normals, or its shading stays coarse.
        if figure.smoothing == nil {
            lines.append("\(inner)normal3f[] normals = [\(USDText.list(count: figure.normals.count) { i, text in let n = figure.normals[i]; text.tuple(n.x, n.y, n.z) })] (")
            lines.append("\(inner)    interpolation = \"faceVarying\"")
            lines.append("\(inner))")
        }
        lines.append("\(inner)texCoord2f[] primvars:st = [\(USDText.list(count: figure.maps.count) { i, text in text.tuple(figure.maps[i].x, figure.maps[i].y) })] (")
        lines.append("\(inner)    interpolation = \"faceVarying\"")
        lines.append("\(inner))")
        lines.append("\(inner)matrix4d primvars:skel:geomBindTransform = \(Self.matrix(figure.bind))")
        lines.append("\(inner)int[] primvars:skel:jointIndices = [\(USDText.list(count: figure.joints.count) { i, text in text.integer(figure.joints[i]) })] (")
        lines.append("\(inner)    elementSize = \(figure.influences)")
        lines.append("\(inner)    interpolation = \"vertex\"")
        lines.append("\(inner))")
        lines.append("\(inner)float[] primvars:skel:jointWeights = [\(figure.weights.map { Self.number(Double($0)) }.joined(separator: ", "))] (")
        lines.append("\(inner)    elementSize = \(figure.influences)")
        lines.append("\(inner)    interpolation = \"vertex\"")
        lines.append("\(inner))")
        if figure.isDual { lines.append("\(inner)uniform token primvars:skel:skinningMethod = \"dualQuaternion\"") }
        lines.append("\(inner)rel skel:skeleton = <\(skeleton)>")
        if !figure.shapes.isEmpty {
            lines.append("\(inner)uniform token[] skel:blendShapes = \(Self.tokens(figure.shapes.map(\.token)))")
            lines.append("\(inner)rel skel:blendShapeTargets = [\(figure.shapes.map { "<\(path)/\($0.token)>" }.joined(separator: ", "))]")
        }
        func bind(_ material: MaterialID?, _ indent: String) {
            if let prim = material.flatMap({ materials[$0] }) { lines.append("\(indent)rel material:binding = </Scene/Materials/\(prim)>") }
        }
        if figure.parts.count == 1 { bind(figure.parts[0].material, inner) } else {
            lines.append("\(inner)uniform token subsetFamily:materialBind:familyType = \"nonOverlapping\"")
            for (i, part) in figure.parts.enumerated() {
                lines.append("\(inner)def GeomSubset \"Subset_\(i)\" (")
                lines.append("\(inner)    prepend apiSchemas = [\"MaterialBindingAPI\"]")
                lines.append("\(inner))")
                lines.append("\(inner){")
                lines.append("\(inner)    uniform token elementType = \"face\"")
                lines.append("\(inner)    uniform token familyName = \"materialBind\"")
                lines.append("\(inner)    int[] indices = [\(USDText.list(count: part.count) { k, text in text.integer(part.first + k) })]")
                bind(part.material, inner + "    ")
                lines.append("\(inner)}")
            }
        }
        for shape in figure.shapes {
            lines.append("\(inner)def BlendShape \"\(shape.token)\"")
            lines.append("\(inner){")
            lines.append("\(inner)    uniform vector3f[] offsets = [\(shape.offsets.map(Self.triple).joined(separator: ", "))]")
            lines.append("\(inner)    uniform int[] pointIndices = [\(shape.points.map(String.init).joined(separator: ", "))]")
            lines.append("\(inner)}")
        }
        lines.append("\(indent)}")
    }
}
