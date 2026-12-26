import Foundation
import simd

/// Which moves an animal gets, and how.
public struct AnimalMoveSettings: Sendable, Equatable {
    public var moves: [AnimalMove]
    /// 1 is the natural pace of the legs at hand.
    public var speed: Double
    public var fps: Int
    /// A clip with the same name is made anew. Otherwise it stops the work.
    public var replaces: Bool

    public init(moves: [AnimalMove] = AnimalMove.allCases, speed: Double = 1, fps: Int = 30, replaces: Bool = false) {
        self.moves = moves
        self.speed = speed
        self.fps = fps
        self.replaces = replaces
    }
}

/// What an armature remembers of the animal it belongs to.
public struct AnimalRecord: Sendable, Hashable, Codable {
    public var body: AnimalBody
    /// How fast each move was made last. 1 is the natural pace.
    public var paces: [AnimalMove: Double]

    public init(_ body: AnimalBody, paces: [AnimalMove: Double] = [:]) {
        self.body = body
        self.paces = paces
    }
}

/// A clip that a move of an animal wrote.
public struct MadeAnimalMove: Sendable {
    public let clipID: ClipID
    public let name: String
    public let motion: AnimalMotion
}

public extension DocumentSnapshot {
    /// Adds an animal with bones, weights, colors and moves in one undo step. It stands on the floor at `place` and faces +Z, turned by `turn` degrees.
    func animalCommand(_ body: AnimalBody, name: String, objectID: ObjectID = ObjectID(), skeletonID: SkeletonID = SkeletonID(), at place: SIMD3<Double> = .zero, turn: Double = 0,
                       moves: AnimalMoveSettings = .init()) throws -> (command: DocumentCommand, moves: [MadeAnimalMove]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw PolyCoreError.invalidOperation("Give the animal a name.") }
        guard !objects.values.contains(where: { $0.name.lowercased() == name.lowercased() }) else { throw PolyCoreError.invalidOperation("An object is already named “\(name)”. Choose another name.") }
        guard objects[objectID] == nil, skeletons[skeletonID] == nil else { throw PolyCoreError.invalidOperation("This ID is already in use.") }
        guard place.isFinite, turn.isFinite else { throw PolyCoreError.invalidOperation("Give finite numbers for the place and the turn.") }
        let spot = Transform(translation: place, rotation: Quatd(axis: [0, 1, 0], angleDegrees: turn)), made = try body.make(name: "\(name) Rig")
        // The animal takes its bones along wherever it goes from here.
        var rig = made.skeleton.placed(by: spot).copy(id: skeletonID)
        rig.carrier = RigCarrier(objectID: objectID, inverse: try ChildOfInverse(targetWorld: spot.matrix))
        rig.animal = AnimalRecord(body)
        let materials = made.slots.map { body.material($0, of: name) }
        let object = SceneObject(id: objectID, name: name, collectionID: rootCollectionID, transform: spot, kind: .mesh(.init(meshID: made.mesh.meshID, materialSlots: materials.map(\.id))))
        var commands: [DocumentCommand] = materials.map { .createMaterial(material: $0) }
        commands += [.addObject(object: object, mesh: made.mesh, meshName: name), .createSkeleton(skeleton: rig),
                     .bindMeshToSkeleton(objectID: objectID, binding: MeshSkinBinding(skeletonID: skeletonID, vertexWeights: made.binding.vertexWeights))]
        var clips = [MadeAnimalMove]()
        if !moves.moves.isEmpty {
            let scene = try DocumentReducer.apply(command: .batch(commands: commands, label: ""), to: self, selection: .init()).get().snapshot
            let more = try scene.animalMovesCommand(moves, skeletonID: skeletonID, name: name)
            commands.append(more.command)
            clips = more.moves
        }
        return (.batch(commands: commands, label: "Add \(name)"), clips)
    }

    /// Gives an animal its moves, one clip for each, in one undo step. Clips are named after `name`, such as "Rex Walk".
    func animalMovesCommand(_ settings: AnimalMoveSettings, skeletonID: SkeletonID, name: String? = nil) throws -> (command: DocumentCommand, moves: [MadeAnimalMove]) {
        guard let rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        guard !settings.moves.isEmpty else { throw PolyCoreError.invalidOperation("Name at least one move: \(AnimalMove.allCases.map(\.rawValue).joined(separator: ", ")).") }
        guard Set(settings.moves).count == settings.moves.count else { throw PolyCoreError.invalidOperation("Name each move once.") }
        let bones = try AnimalBones(rig), owner = name ?? moveOwner(of: rig)
        let motions = try settings.moves.map { try bones.motion($0, speed: settings.speed, fps: settings.fps) }
        var made = try moveClips(motions.map { ("\(owner) \($0.move.title)", PoseKeys(poses: $0.poses, isSmooth: true, loopFrame: $0.move.loops ? $0.frames : nil)) }, of: rig, fps: settings.fps, replaces: settings.replaces, owner: owner)
        if rig.animal != nil {
            // The next change of shape makes the moves again at the pace they have now.
            let after = try DocumentReducer.apply(command: made.command, to: self, selection: .init()).get().snapshot
            if var own = after.skeletons[skeletonID] {
                for move in settings.moves { own.animal?.paces[move] = settings.speed }
                made.command = .batch(commands: [made.command, .updateSkeleton(skeleton: own)], label: made.command.undoLabel)
            }
        }
        return (made.command, zip(motions, made.clips).map { MadeAnimalMove(clipID: $1.id, name: $1.name, motion: $0) })
    }

    /// The object and the armature of an animal with settings, found by either of the two.
    func animal(_ id: ObjectID) -> (object: ObjectID, skeleton: SkeletonID, record: AnimalRecord)? {
        guard let rigID = objects[id]?.kind.meshData?.skinBinding?.skeletonID, let rig = skeletons[rigID], let record = rig.animal, rig.carrier?.objectID == id else { return nil }
        return (id, rigID, record)
    }

    /// Gives an animal another shape, size or colors in one undo step. It keeps its place, bones, materials and clips, and each of its moves is worked out again for the new legs.
    /// Without `moves` the clips stay as they are, which is enough while a slider is being dragged.
    func animalShapeCommand(_ body: AnimalBody, objectID: ObjectID, moves: Bool = true) throws -> DocumentCommand {
        guard let object = objects[objectID], let data = object.kind.meshData, let (_, skeletonID, record) = animal(objectID), let rig = skeletons[skeletonID], let carrier = rig.carrier else {
            throw PolyCoreError.invalidOperation("Choose an animal that still has its settings.")
        }
        let old = record.body, label = "Shape \(object.name)"
        var scene = self, commands = [DocumentCommand]()
        func add(_ command: DocumentCommand) throws {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            commands.append(command)
        }
        // A copy that shares its mesh gets one of its own first.
        var meshID = data.meshID
        if objectsUsingMesh(meshID).count > 1 {
            meshID = MeshID()
            try add(.makeMeshUnique(objectID: objectID, newMeshID: meshID))
        }
        let made = try body.make(name: rig.name, meshID: meshID)
        let spot = try Transform.decompose(matrix: carrier.inverse.matrix.inverse), fresh = made.skeleton.placed(by: spot)

        // The same bones with other lengths, so that every clip still finds them.
        let known = Dictionary(rig.joints.map { ($0.name, $0.id) }) { first, _ in first }
        guard rig.joints.count == fresh.joints.count, fresh.joints.allSatisfy({ known[$0.name] != nil }) else {
            throw PolyCoreError.invalidOperation("“\(object.name)” has bones of its own now, so its shape cannot be made again.")
        }
        guard zip(rig.joints, fresh.joints).allSatisfy({ $0.name == $1.name }) else { throw PolyCoreError.invalidOperation("The bones of “\(object.name)” stand in another order now, so its shape cannot be made again.") }
        let ids = Dictionary(uniqueKeysWithValues: zip(fresh.joints, rig.joints).map { ($0.id, $1.id) })
        var next = rig
        next.joints = fresh.joints.map { JointNode(id: ids[$0.id]!, name: $0.name, parentJointID: $0.parentJointID.flatMap { ids[$0] }, restLocalTransform: $0.restLocalTransform, inverseBindMatrix: $0.inverseBindMatrix, boneLength: $0.boneLength) }
        next.poseOverrides = [:]
        next.animal?.body = body
        var places = [ObjectID: Transform]()
        for goal in fresh.ikConstraints {
            guard let i = next.ikConstraints.firstIndex(where: { $0.name == goal.name }) else { continue }
            next.ikConstraints[i].targetWorldPosition = goal.targetWorldPosition
            next.ikConstraints[i].poleTargetPosition = goal.poleTargetPosition
            // Goals that clips move stand where the feet rest while no clip plays.
            for (id, point) in [(next.ikConstraints[i].targetObjectID, goal.targetWorldPosition), (next.ikConstraints[i].poleObjectID, goal.poleTargetPosition ?? .zero)] {
                guard let id, var place = objects[id]?.transform, objects[id]?.parentID == objectID else { continue }
                place.translation = carrier.inverse.matrix.transformPoint(point)
                places[id] = place
            }
        }
        try add(.updateSkeleton(skeleton: next))
        try add(.replaceMesh(meshID: meshID, newMesh: made.mesh, label: label))
        try add(.bindMeshToSkeleton(objectID: objectID, binding: MeshSkinBinding(skeletonID: skeletonID, vertexWeights: made.binding.vertexWeights, useDualQuaternion: data.skinBinding?.useDualQuaternion ?? false)))
        if !places.isEmpty { try add(.transformObjects(transforms: places, label: label)) }

        // A color that somebody changed on the material stays until its setting changes.
        let before = try old.make(name: rig.name).slots
        var slots = [MaterialID?]()
        for part in made.slots {
            let wanted = body.material(part, of: object.name), slot = before.firstIndex(of: part)
            var own = slot.flatMap { data.materialSlots.indices.contains($0) ? data.materialSlots[$0] : nil }.flatMap { scene.materials[$0] }
            func isShared(_ id: MaterialID) -> Bool { scene.objects.values.contains { $0.id != objectID && $0.referencedMaterialIDs.contains(id) } }
            // Antlers that come back get the material they had.
            own = own ?? scene.materials.values.filter { material in material.name == wanted.name && !isShared(material.id) }.min { $0.id.uuidString < $1.id.uuidString }
            if var own {
                if body.colors[part] != old.colors[part] || slot == nil {
                    // A copy keeps its own look.
                    if isShared(own.id) {
                        try add(.createMaterial(material: wanted))
                        slots.append(wanted.id)
                        continue
                    }
                    own.baseColorFactor = wanted.baseColorFactor
                    try add(.updateMaterial(material: own))
                }
                slots.append(own.id)
            } else {
                try add(.createMaterial(material: wanted))
                slots.append(wanted.id)
            }
        }
        for (i, slot) in slots.enumerated() where !data.materialSlots.indices.contains(i) || data.materialSlots[i] != slot { try add(.assignMaterial(objectID: objectID, slotIndex: i, materialID: slot)) }

        if moves, body.shape != old.shape || body.height != old.height {
            let was = try AnimalBones(rig)
            for clip in clips.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) where onlyMoves(rig, in: clip) {
                guard let move = AnimalMove.allCases.first(where: { clip.name.hasSuffix(" " + $0.title) }) else { continue }
                let length = clip.endFrame - clip.startFrame
                func fits(_ pace: Double) throws -> Bool { try was.motion(move, speed: pace, fps: clip.fps).lastFrame == length }
                var pace = record.paces[move] ?? 1
                if try !fits(pace) {
                    // Made at another pace than the last one. Its length tells which.
                    pace = Double(try was.motion(move, speed: 1, fps: clip.fps).lastFrame + 1) / Double(length + 1)
                    // A clip that somebody cut or stretched is their own.
                    guard (0.25...3).contains(pace), try fits(pace) else { continue }
                }
                let motion = try AnimalBones(scene.skeletons[skeletonID] ?? next).motion(move, speed: pace, fps: clip.fps)
                try add(scene.moveClips([(clip.name, PoseKeys(poses: motion.poses, isSmooth: true, loopFrame: move.loops ? motion.frames : nil))], of: scene.skeletons[skeletonID] ?? next, fps: clip.fps, replaces: true, owner: object.name).command)
            }
        }
        return .batch(commands: commands, label: label)
    }
}

extension AnimalBody {
    func material(_ part: Part, of name: String) -> MaterialResource {
        let color = colors[part] ?? .one
        return MaterialResource(name: "\(name) \(part.title)", baseColorFactor: [color.x, color.y, color.z, 1], metallicFactor: 0, roughnessFactor: part.roughness)
    }
}
