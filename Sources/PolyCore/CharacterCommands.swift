import Foundation
import simd

/// Which ready moves to make, and how.
public struct HumanMoveSettings: Sendable, Equatable {
    public var moves: [HumanMove]
    public var style: HumanMove.Style
    /// 1 is the natural pace of the legs at hand.
    public var speed: Double
    public var fps: Int
    /// A clip with the same name is made anew. Otherwise it stops the work.
    public var replaces: Bool

    public init(moves: [HumanMove] = HumanMove.basic, style: HumanMove.Style = .natural, speed: Double = 1, fps: Int = 30, replaces: Bool = false) {
        self.moves = moves
        self.style = style
        self.speed = speed
        self.fps = fps
        self.replaces = replaces
    }
}

/// A clip that a ready move wrote.
public struct MadeMove: Sendable {
    public let clipID: ClipID
    public let name: String
    public let motion: HumanMotion
}

public extension DocumentSnapshot {
    /// Adds a figure with bones, weights, colors and ready moves in one undo step. It stands on the floor at `place` and faces +Z, turned by `turn` degrees.
    func characterCommand(_ body: CharacterBody, name: String, objectID: ObjectID = ObjectID(), skeletonID: SkeletonID = SkeletonID(), at place: SIMD3<Double> = .zero, turn: Double = 0,
                          expressions: Bool = true, blinks: Bool = true, moves: HumanMoveSettings = .init()) throws -> (command: DocumentCommand, skeletonID: SkeletonID, moves: [MadeMove]) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw PolyCoreError.invalidOperation("Give the character a name.") }
        guard !objects.values.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
            throw PolyCoreError.invalidOperation("An object is already named “\(name)”. Choose another name.")
        }
        guard objects[objectID] == nil, skeletons[skeletonID] == nil else { throw PolyCoreError.invalidOperation("This ID is already in use.") }
        guard place.isFinite, turn.isFinite else { throw PolyCoreError.invalidOperation("Give finite numbers for the place and the turn.") }
        let spot = Transform(translation: place, rotation: Quatd(axis: [0, 1, 0], angleDegrees: turn))
        let made = try body.make(name: "\(name) Rig")
        // The figure takes its bones along wherever it goes from here.
        var rig = made.skeleton.placed(by: spot).copy(id: skeletonID)
        // Again, now that fingers and thumbs are there.
        rig.rigAuthoring?.collections = []
        try rig.addReadyGroups()
        // Arms straight out are for the bones. People see somebody who stands at ease.
        if body.face.style == .anime { rig = rig.applying(try HumanBones(rig).stance()) }
        rig.carrier = RigCarrier(objectID: objectID, inverse: try ChildOfInverse(targetWorld: spot.matrix))

        var commands: [DocumentCommand] = [], slots: [MaterialID?] = [], ownColors = Set<MaterialID>()
        for part in made.slots {
            let color = body.colors[part] ?? .one
            var material = MaterialResource(name: "\(name) \(part.title)", baseColorFactor: [color.x, color.y, color.z, 1], metallicFactor: 0, roughnessFactor: part.roughness)
            if part == .brows, body.browsFollowHair, let hair = made.slots.firstIndex(of: .hair), slots.indices.contains(hair), let source = slots[hair] { material.colorLink = ColorLink(source, shade: body.face.style == .anime ? CharacterBody.drawnBrows : ColorLink.brows) }
            if body.face.style == .anime { material.anime = AnimeFigure.newLook(of: part) }
            commands.append(.createMaterial(material: material))
            slots.append(material.id)
            if color != CharacterBody.ordinaryColor(part, body.detail), material.colorLink == nil { ownColors.insert(material.id) }
        }
        let face = expressions ? body.face(made) : ([], [])
        var data = MeshObjectData(meshID: made.mesh.meshID, materialSlots: slots, shapeKeys: face.0, faceControls: face.1)
        if blinks, expressions { data.blinking = Blinking(keys: data.blinkKeys) }
        if body.muscleTone > 0 {
            data.shapeKeys += body.bendCorrections(for: made, rig: &rig)
        }
        var object = SceneObject(id: objectID, name: name, collectionID: rootCollectionID, transform: spot, kind: .mesh(data))
        if body.face != FaceShape(), body.detail != .lowPoly { object.figure = FigureShape(body) }
        commands += [.addObject(object: object, mesh: made.mesh, meshName: name), .createSkeleton(skeleton: rig), .bindMeshToSkeleton(objectID: objectID, binding: MeshSkinBinding(skeletonID: skeletonID, vertexWeights: made.binding.vertexWeights))]
        var clips = [MadeMove]()
        if !moves.moves.isEmpty {
            let scene = try DocumentReducer.apply(command: .batch(commands: commands, label: ""), to: self, selection: .init()).get().snapshot
            let more = try scene.humanMovesCommand(moves, skeletonID: rig.id, name: name)
            commands.append(more.command)
            clips = more.moves
        }
        if var shared = palette {
            // The figure takes the skin, hair and clothes of the palette, unless it was given colors of its own.
            var scene = try DocumentReducer.apply(command: .batch(commands: commands, label: ""), to: self, selection: .init()).get().snapshot
            scene.revision = revision
            // Brows go with the hair, unless the palette has a color named Brows.
            for case let id? in slots { if let material = scene.materials[id], material.colorLink == nil || shared.swatch(named: "Brows") != nil { shared.join(material, owner: name, adopts: !ownColors.contains(id)) } }
            // One change from here to the finished figure. Binding gives new IDs each time, so these steps cannot run twice.
            let done = try scene.applying(shared)
            return (.batch(commands: [.applyLibrary(LibraryTransition(before: self, after: done, label: "Add \(name)")), .selectObjects(ids: [objectID])], label: "Add \(name)"), rig.id, clips)
        }
        return (.batch(commands: commands, label: "Add \(name)"), rig.id, clips)
    }

    /// Gives an armature of a person ready moves, one clip for each, in one undo step. Clips are named after `name`, such as "Hero Walk".
    /// The pieces of a gun move along in the clips that use it. Without `gun`, that is the one the character holds.
    func humanMovesCommand(_ settings: HumanMoveSettings, skeletonID: SkeletonID, name: String? = nil, gun: GunObjects? = nil) throws -> (command: DocumentCommand, moves: [MadeMove]) {
        guard let rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        guard !settings.moves.isEmpty else { throw PolyCoreError.invalidOperation("Name at least one move: \(HumanMove.allCases.map(\.rawValue).joined(separator: ", ")).") }
        guard Set(settings.moves).count == settings.moves.count else { throw PolyCoreError.invalidOperation("Name each move once.") }
        let body = try HumanBones(rig), size = BodyMeasure(body, in: self), owner = name ?? moveOwner(of: rig)
        let guns = gun.map { [$0] } ?? heldGuns(skeletonID: skeletonID).map(\.pieces)
        let motions = try settings.moves.map { try body.motion($0, style: settings.style, speed: settings.speed, size: size, fps: settings.fps) }
        let made = try moveClips(motions.map { ("\(owner) \($0.move.title)", PoseKeys(poses: $0.poses, isSmooth: true, loopFrame: $0.move.loops ? $0.frames : nil)) }, of: rig, fps: settings.fps, replaces: settings.replaces, owner: owner) { index in
            let motion = motions[index]
            guard let gun = guns.first(where: { $0.gun == motion.move.gun }) else { return nil }
            return (gun, motion, size)
        }
        return (made.command, zip(motions, made.clips).map { MadeMove(clipID: $1.id, name: $1.name, motion: $0) })
    }

    /// One clip for each move, in one undo step.
    internal func moveClips(_ moves: [(title: String, keys: PoseKeys)], of rig: SkeletonResource, fps: Int, replaces: Bool, owner: String, equipment: (Int) -> (GunObjects, HumanMotion, BodyMeasure)? = { _ in nil }) throws -> (command: DocumentCommand, clips: [(id: ClipID, name: String)]) {
        var scene = self, commands = [DocumentCommand](), made = [(id: ClipID, name: String)]()
        func add(_ command: DocumentCommand) throws {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            commands.append(command)
        }
        for (index, (title, keys)) in moves.enumerated() {
            let gear = equipment(index)
            let old = clips.values.filter { $0.name.lowercased() == title.lowercased() }
            var id = ClipID()
            if let first = old.first {
                guard replaces else { throw PolyCoreError.invalidOperation("The project already has a clip named “\(first.name)”. Ask to replace it, or rename it.") }
                guard old.count == 1, onlyMoves(rig, gear?.0, in: first) else {
                    throw PolyCoreError.invalidOperation("“\(first.name)” also moves other things, so it was not replaced. Rename it first.")
                }
                id = first.id
                try add(.deleteClip(clipID: id))
            }
            let clip = AnimationClip(id: id, name: title, fps: fps, startFrame: 0, endFrame: 0)
            try add(try scene.poseKeysCommand(keys, skeletonID: rig.id, clip: clip, label: title))
            if let (gun, motion, size) = gear {
                let places = Dictionary(uniqueKeysWithValues: [gun.bolt, gun.magazine].compactMap { $0 }.compactMap { id in scene.objects[id].map { (id, $0.transform) } })
                let keys = gun.keys(motion, clip: clip, size: size, places: places)
                if !keys.isEmpty { try add(.batch(commands: keys, label: title)) }
            }
            made.append((id, title))
        }
        // Replacing the clip that is showing keeps it showing.
        if let active = renderSettings.activeClipID, scene.renderSettings.activeClipID != active, scene.clips[active] != nil {
            var render = scene.renderSettings
            render.activeClipID = active
            try add(.updateRenderSettings(render))
        }
        return (.batch(commands: commands, label: made.count == 1 ? "Add \(made[0].name)" : "Add Moves to \(owner)"), made)
    }

    /// Where the handle of a weapon goes at rest, and which way its blade points, in world space. A bow goes in the left hand, with its upper
    /// limb along `direction` and its arrow along `fingers`. Everything else goes in the right hand.
    func weaponGrip(skeletonID: SkeletonID, isBow: Bool = false) throws -> (bone: String, position: SIMD3<Double>, direction: SIMD3<Double>, palm: SIMD3<Double>, fingers: SIMD3<Double>)? {
        guard let rig = skeletons[skeletonID] else { return nil }
        let body = try HumanBones(rig), hold = try body.handle(BodyMeasure(body, in: self), isLeft: isBow)
        guard let bone = rig.joints.first(where: { $0.id == body.side(isLeft: isBow).hand }) else { return nil }
        guard let place = rigPlace(of: rig) else { return (bone.name, hold.place, hold.blade, hold.palm, hold.fingers) }
        func way(_ v: SIMD3<Double>) -> SIMD3<Double> { place.transformDirection(v).normalized() ?? v }
        return (bone.name, place.transformPoint(hold.place), way(hold.blade), way(hold.palm), way(hold.fingers))
    }

    /// How a gun lies in the right hand at rest, in world space, and how large it has to be for these arms. Lengths are in meters.
    func gunGrip(_ gun: HumanGun, skeletonID: SkeletonID) throws -> (bone: String, position: SIMD3<Double>, barrel: SIMD3<Double>, up: SIMD3<Double>, measure: HumanGun.Measure)? {
        guard let rig = skeletons[skeletonID], let hold = try weaponGrip(skeletonID: skeletonID) else { return nil }
        return (hold.bone, hold.position, hold.fingers, hold.direction, gun.measure(BodyMeasure(try HumanBones(rig), in: self)))
    }

    /// The figure that follows this armature, or the armature's own name without "Rig".
    internal func moveOwner(of rig: SkeletonResource) -> String {
        let followers = objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == rig.id }
        if followers.count == 1 { return followers[0].name }
        for ending in [" Rig", " Armature", " Skeleton"] where rig.name.hasSuffix(ending) && rig.name.count > ending.count { return String(rig.name.dropLast(ending.count)) }
        return rig.name
    }

    /// Cues for picking up and letting go are curves in the clip as well.
    internal func onlyMoves(_ rig: SkeletonResource, _ gun: GunObjects? = nil, in clip: AnimationClip) -> Bool {
        guard propertyAnimation?.curves.contains(where: { $0.clipID == clip.id }) != true else { return false }
        let goals = Set(rig.ikConstraints.flatMap(\.objectIDs))
        return clip.action?.layers.isEmpty ?? true && clip.tracks.allSatisfy { track in
            switch track.target {
            case .jointRotation(let id, _), .jointTranslation(let id, _), .jointScale(let id, _): id == rig.id
            case .objectTranslation(let id): goals.contains(id) || id == gun?.bolt || id == gun?.magazine
            case .objectRotation(let id): id == gun?.magazine
            default: false
            }
        }
    }
}

public extension CharacterBody.Part {
    var title: String { self == .eyeWhites ? "Eye Whites" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    internal var roughness: Double {
        switch self {
        case .eyes: 0.35
        case .eyeWhites, .pupils: 0.2
        case .nails: 0.35
        case .lips: 0.6
        default: 0.85
        }
    }
}

extension SkeletonResource {
    func copy(id: SkeletonID) -> SkeletonResource {
        SkeletonResource(id: id, name: name, joints: joints, poseOverrides: poseOverrides, ikConstraints: ikConstraints, rigAuthoring: rigAuthoring, carrier: carrier, animal: animal)
    }

    /// The same armature standing somewhere else.
    func placed(by spot: Transform) -> SkeletonResource {
        var result = self
        for i in result.joints.indices where result.joints[i].parentJointID == nil {
            var rest = result.joints[i].restLocalTransform
            rest.translation = spot.matrix.transformPoint(rest.translation)
            rest.rotation = (spot.rotation * rest.rotation).normalized() ?? rest.rotation
            result.joints[i].restLocalTransform = rest
        }
        for i in result.ikConstraints.indices {
            result.ikConstraints[i].targetWorldPosition = spot.matrix.transformPoint(result.ikConstraints[i].targetWorldPosition)
            result.ikConstraints[i].poleTargetPosition = result.ikConstraints[i].poleTargetPosition.map(spot.matrix.transformPoint)
            result.ikConstraints[i].flatTurn = result.ikConstraints[i].flatTurn.map { (spot.rotation * $0).normalized() ?? $0 }
        }
        result.recomputeInverseBindMatrices()
        return result
    }
}
