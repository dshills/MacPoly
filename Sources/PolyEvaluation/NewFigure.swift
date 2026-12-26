import Foundation
import PolyCore
import simd

/// Adds a figure that looks good at once: a drawn one comes with hair that swings in its moves.
public enum NewFigure {
    /// The hair of a new drawn figure, unless somebody chooses another.
    public static let usualHair = LayeredCut.layered

    public enum Skirt: String, Sendable, CaseIterable {
        case layeredSkirt, cardSkirt, storybook

        func fitted(to body: CharacterBody) -> Ruffle {
            var cloth = (self == .layeredSkirt ? RuffleStyle.layeredSkirt : .cardSkirt).ruffle
            if self == .storybook {
                cloth.fullness = 2.5
                cloth.flare = 0.24
                cloth.lift = 0.12
                cloth.length = 0.94
            }
            cloth.swing = 0.55
            if let color = body.colors[.bottom] { cloth.color = color }
            return cloth
        }
    }

    /// The picture sheet and the inserted blouse must tint all three
    /// materials the same way when the dress swatch changes.
    public static func storybookBlouse(dressColor: SIMD3<Double>) -> Garment {
        let ivory = simd_min(dressColor * 1.12 + 0.08, SIMD3(repeating: 1))
        return Garment(.shirt, looseness: 0.18, sleeves: 0.12, color: ivory, trim: dressColor * 0.78, shirt: .blouse)
    }

    /// The same editable garments, folds and fittings as the individual
    /// clothing tools. Fit them before solving the stance and walking keys.
    private static func storybook(_ body: CharacterBody, accent: SIMD3<Double>, on id: ObjectID,
                                  in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var dressed = scene
        func apply(_ command: DocumentCommand) throws {
            try Task.checkCancellation()
            dressed = try DocumentReducer.apply(command: command, to: dressed, selection: .init(), nextRevision: scene.revision).get().snapshot
        }
        let trim = SIMD3(0.36, 0.18, 0.07), leather = body.colors[.shoes] ?? [0.09, 0.027, 0.02]
        let fabric = Skirt.storybook.fitted(to: body)
        let pieces = [storybookBlouse(dressColor: fabric.color),
                      Garment(.boots, looseness: 0.14, color: leather, trim: trim, boot: .heeled),
                      Garment(.gloves, looseness: 0.14, sleeves: 0.24, color: leather, trim: trim)]
        try apply(dressed.dressCommand(pieces, on: id).command)
        var collar = RuffleStyle.collar.ruffle, sleeves = RuffleStyle.sleeves.ruffle
        collar.color = fabric.color
        collar.start = -0.26
        collar.length = 0.68
        collar.flare = 0.32
        sleeves.color = fabric.color
        sleeves.length = 0.95
        sleeves.flare = 0.35
        var train = RuffleStyle.overskirt.ruffle
        train.color = accent
        train.trim = trim
        train.length = 1.42
        train.opening = 0.32
        train.fullness = 2.1
        train.depth = 0.55
        train.flare = 0.06
        train.facing = 5
        train.lift = 0.10
        train.rise = 0.64
        train.border = 0.07
        for piece in [collar, sleeves, fabric, train] {
            try apply(dressed.ruffleCommand(piece, on: id).command)
        }
        for set in [StrapSet.corset, .boots, .belt] {
            try apply(dressed.strapSetCommand(set, on: id).command)
        }
        return dressed
    }

    /// Try the center and then alternate sides of the row. Keep the rest pose
    /// clear of the starter cube and leave floors available for standing on.
    public static func freePlace(height: Double, long: Double? = nil, turn: Double = 0,
                                 among taken: [BoundingBox3d], in scene: DocumentSnapshot) -> SIMD3<Double> {
        let obstacles = taken.filter { $0.isValid && $0.max.y > 0.05 && $0.min.y < height }
        guard !obstacles.isEmpty else { return .zero }
        let halfWidth = height * (long == nil ? 0.54 : 0.35), halfDepth = (long ?? height * 0.5) / 2
        let angle = turn * .pi / 180, c = abs(cos(angle)), s = abs(sin(angle))
        let x = c * halfWidth + s * halfDepth, z = s * halfWidth + c * halfDepth
        let room = BoundingBox3d(min: [-x, 0, -z], max: [x, height, z])
        guard obstacles.contains(where: { -x < $0.max.x && x > $0.min.x && -z < $0.max.z && z > $0.min.z }) else { return .zero }

        // Separate silhouettes along the horizontal camera axis. A row along
        // world X alone can put a small animal completely behind the cube.
        var right = SIMD3<Double>(1, 0, 0)
        if let camera = scene.renderSettings.activeCameraID {
            let axis = scene.worldMatrix(objectID: camera).columns.0
            let horizontal = SIMD3(axis.x, 0, axis.z)
            if simd_length_squared(horizontal) > 1e-8 { right = simd_normalize(horizontal) }
        }
        let half = simd_dot(room.extents, simd_abs(right)) / 2
        let spans = obstacles.map { box -> ClosedRange<Double> in
            let mid = simd_dot(box.center, right)
            let radius = simd_dot(box.extents, simd_abs(right)) / 2 + half
            return (mid - radius)...(mid + radius)
        }
        for step in 1...30 {
            for side in [1.0, -1] {
                let offset = Double(step) * side * height * 0.2
                if !spans.contains(where: { $0.contains(offset) }) { return offset * right }
            }
        }
        return RestingPlace.offset(for: room, among: obstacles)
    }

    /// Choices for the picture key only. An omitted side keeps its soft
    /// fingers. The hip pose places the palm against the fitted waist.
    public struct PictureHands: Sendable, Equatable {
        public var left, right: HandPose.Ready?

        public init(left: HandPose.Ready? = nil, right: HandPose.Ready? = nil) {
            self.left = left
            self.right = right
        }

        /// Reuse exactly the same hand solver for the disposable preview
        /// and the committed pose. Never change the rest pose or a move.
        public func addingPose(_ pose: PicturePose, to scene: DocumentSnapshot, skeletonID: SkeletonID,
                               height: Double, name: String) throws -> (snapshot: DocumentSnapshot, clipID: ClipID) {
            var result = scene
            func apply(_ command: DocumentCommand) throws {
                result = try DocumentReducer.apply(command: command, to: result, selection: .init(), nextRevision: scene.revision).get().snapshot
            }
            let matched = try scene.picturePoseCommand(pose, skeletonID: skeletonID, height: height, name: name)
            try apply(matched.command)
            for (side, choice) in [(HandRequest.Side.right, right), (.left, left)] {
                guard let choice else { continue }
                try Task.checkCancellation()
                let request = HandRequest(skeletonID: skeletonID, side: side, pose: choice, clipID: matched.clipID)
                try apply(HandPosing.command(for: request, in: result).command)
            }
            return (result, matched.clipID)
        }
    }

    public struct Made: Sendable {
        public let command: DocumentCommand
        public let skeletonID: SkeletonID
        public let moves: [MadeMove]
        public let pictureClipID: ClipID?
        public let hairID: ObjectID?
    }

    /// One undo step. Without `hair`, or with a natural face, the figure has its painted hair only.
    public static func add(_ body: CharacterBody, name: String, objectID: ObjectID = ObjectID(), at place: SIMD3<Double> = .zero, turn: Double = 0, expressions: Bool = true, blinks: Bool = true,
                           moves: HumanMoveSettings = .init(), hair: LayeredCut? = usualHair, skirt: Skirt? = nil, picturePose: PicturePose? = nil,
                           pictureHands: PictureHands = .init(), to scene: DocumentSnapshot) throws -> Made {
        if pictureHands != .init() {
            guard picturePose != nil else { throw PolyCoreError.invalidOperation("Choose Picture Pose to set the hands.") }
            guard body.hasFullHands else { throw PolyCoreError.invalidOperation("Picture hand poses need medium or higher detail and individual fingers.") }
        }
        var body = body
        let accent = body.colors[.top] ?? [0.15, 0.008, 0.022]
        if skirt == .storybook {
            guard body.hasFullHands else { throw PolyCoreError.invalidOperation("The storybook gloves need medium detail or higher and individual fingers.") }
            body.colors[.top] = Skirt.storybook.fitted(to: body).color
        }
        let made = try scene.characterCommand(body, name: name, objectID: objectID, at: place, turn: turn, expressions: expressions, blinks: blinks, moves: skirt == nil ? moves : .init(moves: []))
        let drawn = body.face.style == .anime ? hair : nil
        guard drawn != nil || skirt != nil || picturePose != nil else { return Made(command: made.command, skeletonID: made.skeletonID, moves: made.moves, pictureClipID: nil, hairID: nil) }
        func next(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            var next = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            next.revision = scene.revision
            return next
        }
        var dressed = try next(made.command, scene)
        if skirt == .storybook {
            dressed = try storybook(body, accent: accent, on: objectID, in: dressed)
        }
        var hairID: ObjectID?
        if let drawn {
            let locks = try dressed.drawnHairCommand(drawn, on: objectID)
            hairID = locks.objectID
            dressed = try next(locks.command, dressed)
        }
        var clips = made.moves
        if let skirt {
            if skirt != .storybook {
                let gathered = try dressed.ruffleCommand(skirt.fitted(to: body), on: objectID)
                dressed = try next(gathered.command, dressed)
            }
            // Measure the dressed figure before solving the hands in the
            // resting pose and in the clips that start from it.
            if let rig = dressed.skeletons[made.skeletonID] {
                let bones = try HumanBones(rig)
                let stance = try bones.stance(size: BodyMeasure(bones, in: dressed))
                dressed.skeletons[rig.id] = rig.applying(stance)
            }
            if !moves.moves.isEmpty {
                let animated = try dressed.humanMovesCommand(moves, skeletonID: made.skeletonID, name: name)
                dressed = try next(animated.command, dressed)
                clips = animated.moves
            }
        }
        var done = try HairMotion.onNewFigure(made.skeletonID, in: dressed)
        var pictureClipID: ClipID?
        if let picturePose {
            (done, pictureClipID) = try pictureHands.addingPose(picturePose, to: done, skeletonID: made.skeletonID, height: body.height, name: name)
        }
        return Made(command: scene.change(to: done, label: "Add \(name)"), skeletonID: made.skeletonID, moves: clips, pictureClipID: pictureClipID, hairID: hairID)
    }
}

/// A prop belongs only to the requested carry clips. It stays at its
/// original location in every other clip and in the rest pose.
public enum CarryMotion {
    public static func accepts(_ object: SceneObject) -> Bool {
        guard let mesh = object.kind.meshData else { return false }
        return mesh.skinBinding == nil && !object.isAttachedToBone
    }

    public static func adding(_ object: ObjectID, to command: DocumentCommand, moves: [MadeMove],
                              of id: SkeletonID, in scene: DocumentSnapshot) throws -> (command: DocumentCommand, contacts: [String: Int]) {
        let carrying = moves.filter { $0.motion.move.isCarry }
        guard !carrying.isEmpty else { throw PolyCoreError.invalidOperation("Choose Shoulder Carry or Carry Walk for a prop.") }
        guard let item = scene.objects[object], accepts(item),
              scene.objectSubtrees(rootedAt: [object]).allSatisfy({ scene.objects[$0]?.kind.meshData?.skinBinding == nil }),
              let rig = scene.skeletons[id] else {
            throw PolyCoreError.invalidOperation("Choose a loose mesh with a handle, without a skin or a bone attachment.")
        }
        let right = try HumanBones(rig).right
        let link = try BoneAttachmentMotion.link(id, right.hand, in: scene)
        var result = scene, contacts = [String: Int]()
        func apply(_ change: DocumentCommand) throws {
            result = try DocumentReducer.apply(command: change, to: result, selection: .init(), nextRevision: scene.revision).get().snapshot
        }
        try apply(command)
        for move in carrying {
            try Task.checkCancellation()
            let pick = try BoneAttachmentMotion.pickUp([object], with: link, place: .hand, in: result,
                                                       at: .init(clipID: move.clipID, frame: 0))
            try apply(.changeAttachments(pick))
            // The hand is already oriented by the motion. Leave its
            // wrist keys alone and fit only the individual finger joints.
            if right.fullHand != nil {
                let request = HandRequest(skeletonID: id, side: .right, gripID: object, movesWrist: false, clipID: move.clipID)
                let grip = try HandPosing.command(for: request, in: result)
                let count = grip.touching[.right] ?? 0
                guard count > 0 else { throw PolyCoreError.invalidOperation("No fingers reached the handle. Move the origin to the grip or choose a thinner handle.") }
                try apply(grip.command)
                contacts[move.name] = count
            }
        }
        return (scene.change(to: result, label: "Carry \(item.name)"), contacts)
    }
}
