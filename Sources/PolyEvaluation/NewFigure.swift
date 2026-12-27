import Foundation
import PolyCore
import PolyAutomation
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
                cloth.layers = 3
                cloth.fullness = 2.35
                cloth.stiffness = 0.33
                cloth.flare = 0.22
                cloth.lift = 0.10
                // A skirt measured from the floor grows with longer legs.
                // Raise its front as the hips move up, keeping the back drape.
                let long = min(1, max(0, (body.legs - 0.55) / 0.05))
                cloth.length = 0.76 - 0.075 * long
                cloth.rise += 0.15 * long
                cloth.top = 0.67
                cloth.symbolSize = 1.1
            }
            cloth.swing = self == .storybook ? 0.60 : 0.55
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
    private static func storybook(_ body: CharacterBody, accent: SIMD3<Double>, wardrobe: Wardrobe?, on id: ObjectID,
                                  in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        var dressed = scene
        func apply(_ command: DocumentCommand) throws {
            try Task.checkCancellation()
            dressed = try DocumentReducer.apply(command: command, to: dressed, selection: .init(), nextRevision: scene.revision).get().snapshot
        }
        let trim = SIMD3(0.36, 0.18, 0.07), leather = body.colors[.shoes] ?? [0.09, 0.027, 0.02]
        var fabric = Skirt.storybook.fitted(to: body)
        if let wardrobe { fabric = wardrobe.fitting(fabric, to: body) }
        let pieces = [storybookBlouse(dressColor: fabric.color),
                      Garment(.boots, looseness: 0.14, length: 0.56, color: leather, trim: trim, boot: .heeled),
                      Garment(.gloves, looseness: 0.14, length: 1.15, sleeves: 1, color: leather, trim: trim)]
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
        train.length = wardrobe?.skirt == nil ? 1.42 : min(1.60, fabric.length * 1.30)
        train.opening = 0.32
        train.fullness = 2.1
        train.depth = 0.55
        train.waves = 0.19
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
        public let malletID: ObjectID?
    }

    /// One undo step. Without `hair`, or with a natural face and no measured hair, the figure has its painted hair only.
    public static func add(_ body: CharacterBody, name: String, objectID: ObjectID = ObjectID(), at place: SIMD3<Double> = .zero, turn: Double = 0, expressions: Bool = true, blinks: Bool = true,
                           moves: HumanMoveSettings = .init(), hair: LayeredCut? = usualHair, skirt: Skirt? = nil, wardrobe: Wardrobe? = nil, picturePose: PicturePose? = nil,
                           pictureHands: PictureHands = .init(), mallet: Bool = false, expression: FaceLook = .calm,
                           intensity: Double = 1, to scene: DocumentSnapshot) throws -> Made {
        guard (0...1).contains(intensity) else { throw PolyCoreError.invalidOperation("Expression strength must be between 0 and 1.") }
        if expression != .calm, !expressions || body.face.style != .anime {
            throw PolyCoreError.invalidOperation("Choose an anime face with expressions to use Smirk or Fierce.")
        }
        var moves = moves
        if mallet {
            guard body.hasFullHands else { throw PolyCoreError.invalidOperation("The mallet needs individual fingers.") }
            for move in [HumanMove.shoulderCarry, .carryWalk] where !moves.moves.contains(move) { moves.moves.append(move) }
        }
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
        let drawn = (body.face.style == .anime || wardrobe?.locks != nil) ? hair : nil
        guard drawn != nil || skirt != nil || picturePose != nil || mallet || expression != .calm else { return Made(command: made.command, skeletonID: made.skeletonID, moves: made.moves, pictureClipID: nil, hairID: nil, malletID: nil) }
        func next(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            var next = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            next.revision = scene.revision
            return next
        }
        var dressed = try next(made.command, scene)
        if skirt == .storybook {
            dressed = try storybook(body, accent: accent, wardrobe: wardrobe, on: objectID, in: dressed)
        }
        var hairID: ObjectID?
        if let drawn {
            var style = try dressed.drawnStyle(drawn, on: objectID)
            if drawn == .ribbonBraids, skirt == .storybook {
                // Keep the highlights on individual plaits below the brightness
                // of the cream blouse, including in the live fitting preview.
                style.swing = HairSwing(swing: 0.78, stiffness: 0.30)
                style.tones = HairTones(shineHeight: 0.32, shineStrength: 0.18, darkness: 0.55)
            }
            if let wardrobe { style = wardrobe.fitting(style) }
            let locks = try dressed.hairCommand(style, on: objectID)
            hairID = locks.objectID
            dressed = try next(locks.command, dressed)
        }
        var clips = made.moves
        if let skirt {
            if skirt != .storybook {
                let fabric = skirt.fitted(to: body)
                let gathered = try dressed.ruffleCommand(wardrobe?.fitting(fabric, to: body) ?? fabric, on: objectID)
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
        let malletID = mallet ? ObjectID() : nil
        if let malletID {
            done = try CarryMotion.withMallet(for: made.skeletonID, moves: clips, name: name, height: body.height, at: place, objectID: malletID, in: done)
        }
        if expression != .calm, intensity > 0 {
            done = try next(done.faceLookCommand(expression, amount: intensity, on: objectID), done)
        }
        return Made(command: scene.change(to: done, label: "Add \(name)"), skeletonID: made.skeletonID, moves: clips, pictureClipID: pictureClipID, hairID: hairID, malletID: malletID)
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
        let fit = try fitted(object, after: command, moves: moves, of: id, in: scene)
        return (scene.change(to: fit.scene, label: "Carry \(fit.name)"), fit.contacts)
    }

    private static func fitted(_ object: ObjectID, after command: DocumentCommand? = nil, carriedMesh: MeshHandle? = nil, moves: [MadeMove],
                               of id: SkeletonID, in scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, name: String, contacts: [String: Int]) {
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
        if let command { try apply(command) }
        for move in carrying {
            try Task.checkCancellation()
            let pick = try BoneAttachmentMotion.pickUp([object], with: link, place: .hand, in: result,
                                                       at: .init(clipID: move.clipID, frame: 0))
            try apply(.changeAttachments(pick))
            // The hand is already oriented by the motion. Leave its
            // wrist keys alone and fit only the individual finger joints.
            if right.fullHand != nil {
                let request = HandRequest(skeletonID: id, side: .right, gripID: object, movesWrist: false, clipID: move.clipID)
                let grip = try HandPosing.command(for: request, in: result, carriedMesh: carriedMesh)
                let count = grip.touching[.right] ?? 0
                guard count > 0 else { throw PolyCoreError.invalidOperation("No fingers reached the handle. Move the origin to the grip or choose a thinner handle.") }
                try apply(grip.command)
                contacts[move.name] = count
            }
        }
        return (result, item.name, contacts)
    }
}

public extension CarryMotion {
    /// The origin stays inside the grip. Everything is a regular editable
    /// mesh and each finish has its own material slot.
    static func withMallet(for id: SkeletonID, moves: [MadeMove], name: String, height: Double,
                           at place: SIMD3<Double> = .zero, objectID prop: ObjectID = ObjectID(), in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        guard let rig = scene.skeletons[id], let carrier = scene.character(of: id), let figure = scene.objects[carrier],
              height.isFinite, height > 0 else { throw PolyCoreError.invalidOperation("Choose a fitted character for the mallet.") }
        let bones = try HumanBones(rig)
        guard bones.right.fullHand != nil else { throw PolyCoreError.invalidOperation("Use full hands for the mallet.") }
        let scale = height / 1.72
        let mesh = try StorybookMallet.make(scale: scale)
        let title = "\(name) Mallet"
        let finishes: [(String, SIMD3<Double>, AnimeLook.Preset)] = [
            ("Walnut", [0.105, 0.032, 0.014], .wood), ("Cord", [0.055, 0.008, 0.012], .leather),
            ("Brass", [0.70, 0.33, 0.055], .metal), ("Maple", [0.88, 0.64, 0.34], .wood),
            ("Hearts", [0.36, 0.003, 0.015], .leather)]
        let materials = finishes.map { part, color, look in
            var material = MaterialResource(name: "\(title) \(part)", baseColorFactor: SIMD4(color, 1),
                                            metallicFactor: look == .metal ? 0.76 : 0, roughnessFactor: look == .metal ? 0.27 : 0.56)
            if figure.figure?.face.style == .anime { material.anime = AnimeLook(look) }
            return material
        }
        let object = SceneObject(id: prop, name: title, collectionID: figure.collectionID,
                                 transform: Transform(translation: place + SIMD3(1.3, 0.26, 0) * scale),
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: materials.map { $0.id })))
        var commands = materials.map { DocumentCommand.createMaterial(material: $0) }
        commands.append(.addObject(object: object, mesh: mesh, meshName: title))
        let made = try DocumentReducer.apply(command: .batch(commands: commands, label: "Make Mallet"),
                                             to: scene, selection: .init(), nextRevision: scene.revision).get().snapshot
        return try fitted(prop, carriedMesh: mesh, moves: moves, of: id, in: made).scene
    }
}

private enum StorybookMallet {
    typealias V = SIMD3<Double>

    static func make(scale: Double) throws -> MeshHandle {
        var vertices = [V](), indices = [UInt32](), counts = [UInt32](), slots = [UInt32]()
        // Turn a profile about the handle or the barrel. Closed ends let
        // the contact solver distinguish the inside from the outside.
        func lathe(rows: Int, steps: Int, slot: UInt32, barrel: Bool, paint: (Int, Int) -> UInt32,
                   profile: (Int, Int) -> (Double, Double)) {
            let axis: V = barrel ? [1, 0, 0] : [0, 1, 0]
            let u: V = barrel ? [0, 1, 0] : [0, 0, 1]
            let v = simd_cross(axis, u)
            let center: V = barrel ? [0, 0.947, 0] : .zero
            var last = [UInt32]()
            for i in 0..<rows {
                var ring = [UInt32]()
                for j in 0..<steps {
                    let angle = 2 * Double.pi * Double(j) / Double(steps)
                    ring.append(UInt32(vertices.count))
                    let radial = u * cos(angle) + v * sin(angle)
                    let point = profile(i, j)
                    vertices.append((center + axis * point.0 + radial * point.1) * scale)
                }
                if i == 0 {
                    indices += ring.reversed()
                    counts.append(UInt32(steps))
                    slots.append(slot)
                } else {
                    for j in 0..<steps {
                        let next = (j + 1) % steps
                        indices += [last[j], last[next], ring[next], ring[j]]
                        counts.append(4)
                        slots.append(paint(i, j))
                    }
                }
                last = ring
            }
            indices += last
            counts.append(UInt32(steps))
            slots.append(slot)
        }
        func turn(_ profile: [(Double, Double)], _ slot: UInt32, barrel: Bool = false, steps: Int = 24) {
            lathe(rows: profile.count, steps: steps, slot: slot, barrel: barrel,
                  paint: { _, _ in slot }, profile: { i, _ in profile[i] })
        }
        turn([(-0.205, 0.0125), (0.87, 0.0125)], 0)
        turn([(-0.26, 0.007), (-0.254, 0.015), (-0.236, 0.020), (-0.21, 0.020), (-0.198, 0.013)], 2)
        for (start, n) in [(-0.13, 13), (0.56, 7)] {
            let end = start + Double(n) * 0.02
            var winding = [(Double, Double)]()
            for i in 0..<n {
                let y = start + 0.02 * Double(i)
                winding += [(y, 0.016), (y + 0.005, 0.019), (y + 0.015, 0.019)]
            }
            winding.append((end, 0.016))
            turn(winding, 1)
            for y in [start - 0.007, end + 0.007] {
                turn([(y - 0.006, 0.015), (y, 0.021), (y + 0.006, 0.015)], 2)
            }
        }
        turn([(0.79, 0.013), (0.81, 0.019), (0.84, 0.024), (0.86, 0.036)], 2)
        lathe(rows: 33, steps: 128, slot: 3, barrel: true, paint: { i, j in
            (13...20).contains(i) && (6..<26).contains(j % 32) ? 4 : 3
        }) { i, j in
            // Follow the two lobes and the point with the barrel's
            // own edge loops. The paint stays flush when edited.
            let x = min(1, Double(abs(j % 32 - 16)) / 10)
            let lobe = 2 * x - 1
            let lower = -0.053 + 0.067 * x
            let upper = 0.018 + 0.037 * sqrt(max(0, 1 - lobe * lobe))
            let y: Double
            if i < 12 {
                y = -0.182 + (lower + 0.182) * Double(i) / 12
            } else if i <= 20 {
                y = lower + (upper - lower) * Double(i - 12) / 8
            } else {
                y = upper + (0.182 - upper) * Double(i - 20) / 12
            }
            let z = y / 0.182
            return (y, 0.106 - 0.013 * z * z)
        }
        for side in [-1.0, 1.0] {
            let edge = [(0.149, 0.097), (0.152, 0.101), (0.176, 0.098), (0.184, 0.093), (0.187, 0.084)]
            turn(edge.map { ($0.0 * side, $0.1) }.sorted { $0.0 < $1.0 }, 2, barrel: true, steps: 48)
            turn([(side * 0.188 - 0.003, 0.078), (side * 0.188 + 0.003, 0.078)], 0, barrel: true, steps: 48)
        }
        return try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: counts, faceVertexIndices: indices,
                                           cornerUVs: nil, faceMaterialSlots: slots).get().mesh
    }
}
