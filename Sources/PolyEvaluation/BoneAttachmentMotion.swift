import Foundation
import PolyCore
import simd

/// Attaching, detaching, picking up and letting go. The app, MCP tools and scripts all call these, and commit the command they get.
public enum BoneAttachmentMotion {
    /// When something happens: a frame of an animation, or the still pose without one.
    public struct Moment: Sendable, Hashable {
        public var clipID: ClipID?
        public var frame: Int

        public init(clipID: ClipID?, frame: Int) {
            self.clipID = clipID
            self.frame = frame
        }

        /// The moment to use where nobody looks at a frame: tools, scripts and the command line.
        public static func first(of scene: DocumentSnapshot) -> Moment { .init(clipID: scene.renderSettings.activeClipID ?? scene.clips.keys.min(), frame: 0) }
    }

    public enum Place: String, Sendable, CaseIterable {
        /// The object stays where it is.
        case keep
        /// Its origin goes to the bone's head and its Y axis points along the bone.
        case bone
        /// Its handle goes into the closed hand, with the blade the way every weapon move holds it.
        case hand
    }

    /// The bone with the character it belongs to filled in.
    public static func link(_ skeletonID: SkeletonID, _ jointID: JointID, in scene: DocumentSnapshot) throws -> BoneLink {
        let link = BoneLink(skeletonID: skeletonID, jointID: jointID, characterID: scene.character(of: skeletonID))
        guard scene.bone(link) != nil else { throw PolyCoreError.invalidOperation("Choose a bone that exists.") }
        return link
    }

    // MARK: - The scene at one moment

    struct Shown {
        let scene: DocumentSnapshot
        let pose: EvaluatedPose
        let plan: TransformPlan

        init(_ scene: DocumentSnapshot, clipID: ClipID?, tick: Int64) throws {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clipID, tick: tick)
            guard !result.hasErrors else {
                throw PolyCoreError.invalidAnimationParameter(result.diagnostics.filter { $0.severity == .error }.map(\.message).joined(separator: " "))
            }
            self.scene = scene
            pose = result.pose
            do { plan = try ConstraintEvaluator.resolve(snapshot: scene, pose: pose, previous: nil) } catch let error as WorldEvaluationError {
                throw PolyCoreError.invalidOperation(error.diagnostic.message)
            }
        }

        init(_ scene: DocumentSnapshot, _ moment: Moment) throws {
            try self.init(scene, clipID: moment.clipID, tick: BoneAttachmentMotion.tick(moment, in: scene))
        }

        func world(_ id: ObjectID) throws -> simd_double4x4 {
            guard let world = plan.matrices[id] else { throw PolyCoreError.objectNotFound(id) }
            return world
        }

        /// What the object's own transform is relative to.
        func base(of object: SceneObject) throws -> simd_double4x4 {
            if let parent = object.parentID, scene.objects[parent] != nil { return try world(parent) }
            return scene.placementTransform(for: object.collectionID)?.matrix ?? matrix_identity_double4x4
        }

        func skeleton(_ id: SkeletonID) throws -> EvaluatedSkeleton {
            if let solved = plan.skeletons[id] { return solved }
            guard let skeleton = scene.skeletons[id] else { throw PolyCoreError.invalidOperation("The skeleton is missing.") }
            do { return try SkinningEvaluator.checkedSkeleton(skeleton, pose: pose, objectWorldMatrices: plan.matrices, curves: scene.rigCurves) } catch {
                throw PolyCoreError.invalidOperation(error.diagnostic.message)
            }
        }

        func bone(_ link: BoneLink) throws -> simd_double4x4 {
            try BoneFrame.matrix(link, skeletons: [link.skeletonID: skeleton(link.skeletonID)], objects: plan.matrices)
        }
    }

    static func tick(_ moment: Moment, in scene: DocumentSnapshot) throws -> Int64 {
        guard moment.frame.magnitude <= UInt(Int64.max / TimeClock.ticksPerSecond) else {
            throw PolyCoreError.invalidAnimationParameter("The frame is outside the supported range.")
        }
        guard let id = moment.clipID else { return TimeClock.frameToTicks(frame: moment.frame, fps: 24) }
        guard let clip = scene.clips[id] else { throw PolyCoreError.clipNotFound(id) }
        return clip.tick(atFrame: moment.frame)
    }

    // MARK: - Matrices

    /// The transform for a matrix. A slanted one has none, so the closest is given and `exact` is false.
    static func transform(_ m: simd_double4x4) throws -> (value: Transform, exact: Bool) {
        if let exact = try? Transform.decompose(matrix: m, shearTolerance: 1e-9) { return (exact, true) }
        let (turn, stretch) = try ChildOfMotion.polar(m)
        let q = turn.vector
        let closest = Transform(translation: SIMD3(m[3].x, m[3].y, m[3].z), rotation: Quatd(x: q.x, y: q.y, z: q.z, w: q.w).normalized() ?? .identity,
                                scale: SIMD3(stretch[0].x, stretch[1].y, stretch[2].z))
        do { try closest.validate() } catch let error as TransformError { throw PolyCoreError.invalidTransform(error) }
        return (closest, false)
    }

    /// The largest distance any corner of the object's box moves between two places.
    static func jump(_ id: ObjectID, from a: simd_double4x4, to b: simd_double4x4, in scene: DocumentSnapshot) -> Double {
        var box = BoundingBox3d(min: SIMD3(repeating: -0.5), max: SIMD3(repeating: 0.5))
        if let mesh = scene.objects[id]?.kind.meshData.flatMap({ scene.meshes[$0.meshID] }), mesh.bounds.isValid { box = mesh.bounds }
        var largest = 0.0
        for corner in 0..<8 {
            let point = SIMD3(corner & 1 == 0 ? box.min.x : box.max.x, corner & 2 == 0 ? box.min.y : box.max.y, corner & 4 == 0 ? box.min.z : box.max.z)
            largest = max(largest, simd_distance(a.transformPoint(point), b.transformPoint(point)))
        }
        return largest
    }

    private static func tolerance(_ world: simd_double4x4) -> Double { 1e-6 * max(1, simd_length(world.transformPoint(.zero))) }

    /// Where the object goes, and what a person should know about it.
    static func goal(_ place: Place, _ link: BoneLink, _ shown: Shown, _ id: ObjectID, _ world: simd_double4x4, _ notes: inout [String]) throws -> simd_double4x4 {
        switch place {
        case .keep: return world
        case .bone: return try placeOnBone(link, shown, size: world)
        case .hand:
            let found = try placeInHand(link, shown, id, size: world)
            if let note = found.note { notes.append(note) }
            return found.goal
        }
    }

    /// Origin on the head, Y along the bone, in the size the object has now.
    static func placeOnBone(_ link: BoneLink, _ shown: Shown, size world: simd_double4x4) throws -> simd_double4x4 {
        let frame = try shown.bone(link), rig = try shown.skeleton(link.skeletonID)
        guard let joint = rig.jointWorldMatrices[link.jointID], let segment = rig.bones.first(where: { $0.jointID == link.jointID }) else {
            throw PolyCoreError.invalidOperation("Choose a bone that exists.")
        }
        let head = frame.transformPoint(.zero), tail = frame.transformPoint(joint.inverse.transformPoint(segment.tailWorld))
        let up = (tail - head).normalized() ?? frame.transformDirection(SIMD3(0, 1, 0)).normalized() ?? SIMD3(0, 1, 0)
        let sides = [SIMD3<Double>(1, 0, 0), SIMD3(0, 0, 1)].map { side -> SIMD3<Double> in
            let direction = frame.transformDirection(side)
            return direction - up * simd_dot(direction, up)
        }
        guard let right = sides.max(by: { simd_length($0) < simd_length($1) })?.normalized() else { throw PolyCoreError.invalidOperation("The bone has no direction here.") }
        let isMirrored = simd_determinant(world.upperLeft3x3) < 0, front = simd_cross(right, up)
        let size = (0..<3).map { simd_length(SIMD3(world[$0].x, world[$0].y, world[$0].z)) }
        return simd_double4x4(columns: (SIMD4(right * (isMirrored ? -size[0] : size[0]), 0), SIMD4(up * size[1], 0), SIMD4(front * size[2], 0), SIMD4(head, 1)))
    }

    /// What the own transforms of held objects are relative to at this moment. Handles that move an object on a bone need it
    /// in place of the parent. An object that is only partly held, or that something else moves too, has no such frame.
    public static func frames(of ids: [ObjectID], in scene: DocumentSnapshot, at moment: Moment) -> [ObjectID: simd_double4x4] {
        let held = ids.compactMap { scene.objects[$0] }.filter(\.isAttachedToBone)
        guard !held.isEmpty, let shown = try? Shown(scene, moment) else { return [:] }
        var result = [ObjectID: simd_double4x4]()
        for object in held {
            let active = object.constraints.filter { $0.enabled && influence(of: $0, on: object.id, shown.pose) > 0 }
            guard active.count == 1, let attachment = active[0].kind.attachment, influence(of: active[0], on: object.id, shown.pose) == 1,
                  let bone = try? shown.bone(attachment.bone) else { continue }
            result[object.id] = bone * attachment.offset.matrix
        }
        return result
    }

    /// The same in a scene where objects were moved by hand. Their keys would put them back, so those are left out.
    public static func frames(of ids: [ObjectID], in scene: DocumentSnapshot, movedFrom old: DocumentSnapshot, at moment: Moment) -> [ObjectID: simd_double4x4] {
        let moved = Set(scene.objects.values.filter { $0.transform != old.objects[$0.id]?.transform }.map(\.id))
        guard !moved.isEmpty else { return frames(of: ids, in: scene, at: moment) }
        var stage = scene
        for (id, clip) in scene.clips where clip.tracks.contains(where: { $0.target.isTransformChannel && moved.contains($0.target.objectID) }) {
            stage.clips[id]?.tracks.removeAll { $0.target.isTransformChannel && moved.contains($0.target.objectID) }
        }
        return frames(of: ids, in: stage, at: moment)
    }

    // MARK: - Attach

    /// Attaches objects to a bone. An object that another bone holds changes over.
    public static func attach(_ ids: [ObjectID], to link: BoneLink, place: Place = .keep, in scene: DocumentSnapshot, at moment: Moment) throws -> BoneAttachmentChange {
        guard scene.bone(link) != nil else { throw PolyCoreError.invalidOperation("Choose a bone that exists.") }
        let ids = try topmost(ids, in: scene).filter { $0 != link.characterID }
        guard !ids.isEmpty else { throw PolyCoreError.invalidOperation("Choose the object to attach, not the character itself.") }
        let shown = try Shown(scene, moment), frame = try shown.bone(link)

        // First without any bone, then with the new one on top of what that shows.
        var change = BoneAttachmentChange(label: "Attach to Bone", placements: ids.compactMap { scene.objects[$0].map(BoneAttachmentChange.Placement.init) }, in: scene)
        var goals = [ObjectID: simd_double4x4]()
        for index in change.placements.indices {
            let id = change.placements[index].objectID
            guard let object = scene.objects[id] else { continue }
            let world = try shown.world(id), goal = try self.goal(place, link, shown, id, world, &change.notes)
            goals[id] = goal
            change.placements[index].constraints.removeAll { $0.kind.attachment != nil }
            // An object that never moves by itself also stands at its new place without the bone. Rounding must not touch one that stays.
            if object.isAttachedToBone || place != .keep, !hasOwnMotion(id, in: scene), !change.placements[index].constraints.contains(where: \.enabled),
               let own = try? transform(shown.base(of: object).inverse * goal), own.exact { change.placements[index].transform = own.value }
        }
        change.keepOnlyKnownInfluence()
        let bare = try Shown(applying(change, to: scene), moment)
        for index in change.placements.indices {
            let id = change.placements[index].objectID
            guard let object = scene.objects[id], let goal = goals[id] else { continue }
            let constraint = try hold(link, frame: frame, goal: goal, own: bare.world(id), base: bare.base(of: object), influence: 1, in: scene)
            change.placements[index].constraints.append(constraint)
        }
        try check(change, in: scene, at: moment, goals: goals)
        return change
    }

    /// The attachment that shows `goal` for an object that would stand at `own` without it.
    static func hold(_ link: BoneLink, frame: simd_double4x4, goal: simd_double4x4, own: simd_double4x4, base: simd_double4x4,
                     influence: Double, in scene: DocumentSnapshot) throws -> ObjectConstraint {
        let correction = goal == own ? matrix_identity_double4x4 : goal * own.inverse
        let offset = try ChildOfInverse(affine: frame.inverse * correction * base)
        return ObjectConstraint(name: scene.boneName(link), influence: influence, kind: .attachToBone(.init(bone: link, offset: offset)))
    }

    // MARK: - Detach

    /// Takes objects off their bones and leaves them where they are shown. Their own keys move along, so they keep their motion from there.
    public static func detach(_ ids: [ObjectID], only constraints: Set<UUID>? = nil, in scene: DocumentSnapshot, at moment: Moment) throws -> BoneAttachmentChange {
        func leaves(_ constraint: ObjectConstraint) -> Bool { constraint.kind.attachment != nil && constraints?.contains(constraint.id) != false }
        var seen = Set<ObjectID>()
        let held = ids.filter { seen.insert($0).inserted && scene.objects[$0]?.constraints.contains(where: leaves) == true }
        guard !held.isEmpty else { throw PolyCoreError.invalidOperation("Nothing here is attached to a bone.") }
        let shown = try Shown(scene, moment)
        var change = BoneAttachmentChange(label: "Detach from Bone", placements: held.compactMap { scene.objects[$0].map(BoneAttachmentChange.Placement.init) }, in: scene)
        for index in change.placements.indices { change.placements[index].constraints.removeAll(where: leaves) }
        change.keepOnlyKnownInfluence()
        let bare = try Shown(applying(change, to: scene), moment)
        for index in change.placements.indices {
            let id = change.placements[index].objectID
            guard let object = scene.objects[id] else { continue }
            let now = try shown.base(of: object).inverse * shown.world(id), own = try bare.base(of: object).inverse * bare.world(id)
            guard jump(id, from: now, to: own, in: scene) > 0 else { continue }
            let correction = now * own.inverse
            let still = change.placements[index].constraints.contains { $0.enabled }
            if !hasOwnMotion(id, in: scene) {
                let placed = try transform(still ? correction * object.transform.matrix : now)
                change.placements[index].transform = placed.value
                if !placed.exact { change.notes.append("“\(object.name)” was slanted by its character. An object of its own cannot be, so its shape changed a little.") }
            } else if let (turn, size) = similarity(correction) {
                let offset = SIMD3(correction[3].x, correction[3].y, correction[3].z)
                func point(_ p: SIMD3<Double>) -> SIMD3<Double> { turn.rotate(p) * size + offset }
                change.placements[index].transform = Transform(translation: point(object.transform.translation),
                    rotation: (turn * object.transform.rotation).normalized() ?? object.transform.rotation, scale: object.transform.scale * size)
                for clip in scene.clips.values where scene.keyEditRefusal(clipID: clip.id) == nil {
                    let own = clip.tracks.filter { $0.target.isTransformChannel && $0.target.objectID == id }
                    if !own.isEmpty { change.tracks[clip.id, default: []] += own.map { moved($0, point: point, turn: turn, size: size) } }
                }
            }
        }
        // Whatever else places the object now has the last word. That is said, not refused: letting go must always work.
        let after = try Shown(applying(change, to: scene), moment)
        for id in held where jump(id, from: try shown.world(id), to: try after.world(id), in: scene) > tolerance(try shown.world(id)) * 100 {
            guard !change.notes.contains(where: { $0.hasPrefix("“\(scene.objects[id]?.name ?? "")” was slanted") }) else { continue }
            change.notes.append("The keys or constraints of “\(scene.objects[id]?.name ?? "the object")” place it now, so it moved.")
        }
        return change
    }

    /// A track whose object stands on a moved and turned ground.
    private static func moved(_ track: AnimationTrack, point: (SIMD3<Double>) -> SIMD3<Double>, turn: Quatd, size: Double) -> AnimationTrack {
        func slope(_ values: [Double]?) -> [Double]? {
            guard let values, values.count == 3 else { return values }
            if case .objectScale = track.target { return values.map { $0 * size } }
            let turned = turn.rotate(SIMD3(values[0], values[1], values[2])) * size
            return [turned.x, turned.y, turned.z]
        }
        var result = track
        for i in result.keyframes.indices {
            switch (track.target, result.keyframes[i].value) {
            case (.objectTranslation, .vec3(let value)): result.keyframes[i].value = .vec3(point(value))
            case (.objectScale, .vec3(let value)): result.keyframes[i].value = .vec3(value * size)
            case (.objectRotation, .quat(let value)): result.keyframes[i].value = .quat((turn * value).normalized() ?? value)
            default: break
            }
            result.keyframes[i].inTangent = slope(result.keyframes[i].inTangent)
            result.keyframes[i].outTangent = slope(result.keyframes[i].outTangent)
        }
        return result
    }

    /// The turn and even size of a matrix that keeps all angles, or nil.
    private static func similarity(_ m: simd_double4x4) -> (turn: Quatd, size: Double)? {
        guard let t = try? Transform.decompose(matrix: m, shearTolerance: 1e-7), t.scale.x > 0,
              simd_reduce_max(t.scale) - simd_reduce_min(t.scale) < 1e-7 * simd_reduce_max(t.scale) else { return nil }
        return (t.rotation, (t.scale.x + t.scale.y + t.scale.z) / 3)
    }

    // MARK: - Deleting what holds an object

    /// A command that deletes a bone, a skeleton or a character first detaches what hangs on it, in the same step.
    /// Every other command comes back as it was.
    public static func releasing(_ command: DocumentCommand, in scene: DocumentSnapshot, at moment: Moment) -> DocumentCommand {
        var gone = (objects: Set<ObjectID>(), rigs: Set<SkeletonID>(), joints: Set<JointID>()), pending = [command]
        while let next = pending.popLast() {
            switch next {
            case .batch(let commands, _): pending += commands
            case .deleteObjects(let ids, let keepChildren):
                gone.objects.formUnion(keepChildren ? Set(ids) : scene.objectSubtrees(rootedAt: Set(ids)))
            case .deleteSkeleton(let id): gone.rigs.insert(id)
            case .updateSkeleton(let rig):
                if let old = scene.skeletons[rig.id] { gone.joints.formUnion(Set(old.joints.map(\.id)).subtracting(rig.joints.map(\.id))) }
            default: break
            }
        }
        guard !gone.objects.isEmpty || !gone.rigs.isEmpty || !gone.joints.isEmpty else { return command }
        var held = [ObjectID](), constraints = Set<UUID>(), watching = [ObjectID: Set<UUID>]()
        for id in scene.objectOrder where !gone.objects.contains(id) {
            for constraint in scene.objects[id]?.constraints ?? [] {
                guard constraint.bone != nil || constraint.links.isEmpty else {
                    // The deletion itself takes out the parts of a mix whose character goes.
                    if constraint.links.contains(where: { (gone.rigs.contains($0.skeletonID) || gone.joints.contains($0.jointID)) && $0.characterID.map(gone.objects.contains) != true }) {
                        watching[id, default: []].insert(constraint.id)
                    }
                    continue
                }
                guard let link = constraint.bone, gone.rigs.contains(link.skeletonID) || gone.joints.contains(link.jointID)
                        || link.characterID.map(gone.objects.contains) == true else { continue }
                // The deletion itself takes this rule off and names the object.
                if constraint.targetBone != nil, link.characterID.map(gone.objects.contains) == true { continue }
                guard constraint.targetBone == nil else { watching[id, default: []].insert(constraint.id); continue }
                constraints.insert(constraint.id)
                if held.last != id { held.append(id) }
            }
        }
        // The reducer refuses the deletion with its own reason when nothing can be detached.
        guard !held.isEmpty || !watching.isEmpty,
              var change = held.isEmpty ? BoneAttachmentChange(label: command.undoLabel, placements: [], in: scene)
                : try? detach(held, only: constraints, in: scene, at: moment) else { return command }
        // What a character lets go of loses its other rules about that character as well, so that it is named only once.
        for index in change.placements.indices {
            let holders = Set((scene.objects[change.placements[index].objectID]?.constraints ?? []).filter { constraints.contains($0.id) }.compactMap(\.dependency)).intersection(gone.objects)
            change.placements[index].constraints.removeAll { $0.kind.goesWithItsObject && $0.dependency.map(holders.contains) == true }
        }
        // What only looked at a bone, or copied it, loses that rule.
        let others = watching.keys.sorted().filter { id in !change.placements.contains { $0.objectID == id } }
        let added = BoneAttachmentChange(label: "", placements: others.compactMap { scene.objects[$0].map(BoneAttachmentChange.Placement.init) }, in: scene)
        change.placements += added.placements
        change.influence += added.influence
        for index in change.placements.indices {
            guard let lost = watching[change.placements[index].objectID] else { continue }
            change.placements[index].constraints = change.placements[index].constraints.compactMap { constraint in
                guard lost.contains(constraint.id) else { return constraint }
                return constraint.mappingBones { gone.rigs.contains($0.skeletonID) || gone.joints.contains($0.jointID) ? nil : $0 }
            }
        }
        if !watching.isEmpty { change.notes.append("\(watching.count == 1 ? "One object" : "\(watching.count) objects") followed a bone that is gone, and no longer does.") }
        if held.isEmpty { return .batch(commands: [.changeAttachments(change), command], label: command.undoLabel) }
        let names = held.prefix(3).map { "“\(scene.objects[$0]?.name ?? "Object")”" } + (held.count > 3 ? ["\(held.count - 3) more"] : [])
        change.notes.insert("\(names.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) let go and \(held.count == 1 ? "stays where it is" : "stay where they are").", at: 0)
        return .batch(commands: [.changeAttachments(change), command], label: command.undoLabel)
    }

    // MARK: - Copy

    /// Copies objects, also to other projects. What is attached to a character that is not copied has nothing to hold it there,
    /// so the copy also knows how it stands free, in the place where it is now.
    public static func copy(_ ids: [ObjectID], in scene: DocumentSnapshot, at moment: Moment) throws -> ObjectClip {
        let ids = scene.withCompanions(ids), (lost, characters) = scene.leftBehind(by: ids)
        guard !characters.isEmpty else { return try scene.copyObjects(ids) }
        var stage = scene
        stage.isReadOnly = false
        for id in scene.objectSubtrees(rootedAt: Set(characters)) { stage.objects[id]?.locked = false }
        for (id, rules) in lost {
            stage.objects[id]?.locked = false
            for index in stage.objects[id]?.constraints.indices ?? 0..<0 {
                // A bone that is known without its character goes with it all the same.
                guard let rule = stage.objects[id]?.constraints[index], rules.contains(rule.id) else { continue }
                guard let old = rule.bone else {
                    stage.objects[id]?.constraints[index] = rule.mappingBones { BoneLink(skeletonID: $0.skeletonID, jointID: $0.jointID, characterID: $0.characterID ?? scene.skeletons[$0.skeletonID]?.carrier?.objectID) } ?? rule
                    continue
                }
                guard old.characterID == nil else { continue }
                let bone = BoneLink(skeletonID: old.skeletonID, jointID: old.jointID, characterID: scene.skeletons[old.skeletonID]?.carrier?.objectID)
                if var attachment = rule.kind.attachment {
                    attachment.bone = bone
                    stage.objects[id]?.constraints[index].kind = .attachToBone(attachment)
                } else { stage.objects[id]?.constraints[index].targetBone = bone }
            }
        }
        for id in stage.collections.keys { stage.collections[id]?.locked = false }
        let shown = try Shown(scene, moment)
        // What is copied from below a character stands on its own. A held object is placed by the hand, whoever its parent is.
        let copied = scene.objectSubtrees(rootedAt: Set(ids)), leaving = scene.objectSubtrees(rootedAt: Set(characters))
        for id in copied.intersection(leaving) where scene.objects[id]?.parentID.map(copied.contains) != true {
            stage.objects[id]?.parentID = nil
            guard scene.objects[id]?.isAttachedToBone != true, scene.objects[id]?.parentID != nil else { continue }
            stage.objects[id]?.transform = try transform(shown.world(id)).value
        }
        // Whoever reads a setting of the character is no reason to refuse a copy.
        stage.propertyAnimation?.drivers.removeAll { $0.variables.values.contains { leaving.subtracting(copied).contains(ObjectID(rawValue: $0.owner)) } }
        let release = releasing(.deleteObjects(objectIDs: characters, keepChildren: false), in: stage, at: moment)
        var free = try DocumentReducer.apply(command: release, to: stage, selection: SelectionState()).get().snapshot
        var places = [ObjectID: simd_double4x4]()
        func depth(_ id: ObjectID) -> Int { copied.filter { free.objects[$0] != nil && free.isAncestor($0, of: id) }.count }
        for (id, rules) in lost.sorted(by: { (depth($0.key), $0.key) < (depth($1.key), $1.key) }) {
            guard let object = free.objects[id], !object.constraints.contains(where: \.enabled) else { continue }
            // Keys for picking up and letting go say where the hand was, which means nothing without it.
            let cued = scene.propertyAnimation?.curves.contains { $0.target.channel == .constraintInfluence && $0.target.element.map(rules.contains) == true } == true
            guard cued || !hasOwnMotion(id, in: scene) else { continue }
            // The parent may move too, so the object stands beside it as both are seen at this moment.
            let place = try shown.world(id), parent = try object.parentID.map { try shown.world($0) } ?? matrix_identity_double4x4
            free.objects[id]?.transform = try transform(parent.inverse * place).value
            places[id] = place
            for (key, clip) in free.clips {
                let gone = Set(clip.tracks.filter { $0.target.isTransformChannel && $0.target.objectID == id }.map(\.id))
                guard !gone.isEmpty else { continue }
                free.clips[key]?.tracks.removeAll { gone.contains($0.id) }
                free.clips[key]?.action?.channels.removeAll { gone.contains($0.trackID) }
            }
        }
        return try scene.copyObjects(ids, free: free, places: places)
    }

    // MARK: - Helpers

    /// Objects that ride on another one of the list go with it.
    static func topmost(_ ids: [ObjectID], in scene: DocumentSnapshot) throws -> [ObjectID] {
        for id in ids where scene.objects[id] == nil { throw PolyCoreError.objectNotFound(id) }
        var seen = Set<ObjectID>()
        return ids.filter { id in seen.insert(id).inserted && !ids.contains { $0 != id && scene.isAncestor($0, of: id) } }
    }

    /// Keys, property curves or drivers move the object itself.
    static func hasOwnMotion(_ id: ObjectID, in scene: DocumentSnapshot) -> Bool {
        if scene.hasTransformAnimationTracks(for: id) { return true }
        guard let animation = scene.propertyAnimation else { return false }
        func moves(_ path: AnimatedPath) -> Bool {
            guard path.owner == id.rawValue else { return false }
            switch path.channel {
            case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ: return true
            default: return false
            }
        }
        return animation.curves.contains { moves($0.target) } || animation.drivers.contains { moves($0.target) }
    }

    static func applying(_ change: BoneAttachmentChange, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .changeAttachments(change), to: scene, selection: SelectionState(), nextRevision: scene.revision).get().snapshot
    }

    /// Plays the change before anybody sees it. A circle is refused with its names, and so is a jump.
    static func check(_ change: BoneAttachmentChange, in scene: DocumentSnapshot, at moment: Moment, goals: [ObjectID: simd_double4x4]) throws {
        let after = try Shown(applying(change, to: scene), moment)
        for (id, goal) in goals {
            let distance = jump(id, from: goal, to: try after.world(id), in: scene)
            guard distance <= tolerance(goal) else {
                throw PolyCoreError.invalidOperation("“\(scene.objects[id]?.name ?? "The object")” would jump by \(distance.formatted(.number.precision(.significantDigits(2)))) m, because other keys or strips also place it at this frame. Change those first.")
            }
        }
    }
}

extension BoneAttachmentChange {
    /// Influence keys go with their attachment.
    mutating func keepOnlyKnownInfluence() {
        let known = Set(placements.flatMap { $0.constraints.map(\.id) })
        influence.removeAll { !($0.target.element.map(known.contains) ?? false) }
    }
}

public extension LastAction {
    /// The command that makes this change to `scene`. What a hand holds moves the way it is seen at this moment.
    func command(in scene: DocumentSnapshot, selection: SelectionState, at moment: BoneAttachmentMotion.Moment) throws -> DocumentCommand {
        try command(in: scene, selection: selection, frames: BoneAttachmentMotion.frames(of: movedObjects, in: scene, at: moment))
    }
}
