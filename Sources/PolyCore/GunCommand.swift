import Foundation
import simd

/// A gun that a character gets in its hand, with the moves for it.
public struct GunRequest: Sendable {
    public var gun: HumanGun
    public var skeletonID: SkeletonID
    /// The gun, its bolt or slide, and its magazine.
    public var ids: [ObjectID]
    /// Only moves of this gun. Clips with the same names are made anew when `settings.replaces` is set.
    public var settings: HumanMoveSettings

    public init(_ gun: HumanGun, skeletonID: SkeletonID, ids: [ObjectID] = [ObjectID(), ObjectID(), ObjectID()], settings: HumanMoveSettings? = nil) {
        self.gun = gun
        self.skeletonID = skeletonID
        self.ids = ids
        self.settings = settings ?? HumanMoveSettings(moves: gun.moves)
    }
}

/// What a character holds now, and the clips that were written for it.
public struct MadeGun: Sendable {
    public let command: DocumentCommand
    public let gunID: ObjectID
    public let pieces: GunObjects
    /// False when the character had this gun already.
    public let isNew: Bool
    /// Guns of another kind in the same hand, which are hidden now.
    public let hidden: [ObjectID]
    public let moves: [MadeMove]
}

public extension HumanGun {
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var moves: [HumanMove] { HumanMove.allCases.filter { $0.gun == self } }
}

public extension DocumentSnapshot {
    /// The guns that a character's right hand holds. A gun is known by its pieces, so it may have any name itself.
    func heldGuns(skeletonID: SkeletonID) -> [(id: ObjectID, pieces: GunObjects)] {
        guard let rig = skeletons[skeletonID], let hand = try? HumanBones(rig).right.hand else { return [] }
        return objectOrder.compactMap { id in
            guard objects[id]?.constraints.contains(where: { $0.kind.attachment?.bone.skeletonID == skeletonID && $0.kind.attachment?.bone.jointID == hand }) == true else { return nil }
            let below = objectOrder.filter { objects[$0]?.parentID == id }
            func piece(_ piece: HumanGun.Piece, _ gun: HumanGun) -> ObjectID? {
                below.first { NumberedPiece.isNamed(objects[$0]?.name ?? "", piece.title(gun)) }
            }
            for gun in HumanGun.allCases {
                if let bolt = piece(.bolt, gun), let magazine = piece(.magazine, gun) { return (id, GunObjects(gun, bolt: bolt, magazine: magazine)) }
            }
            return nil
        }
    }

    /// Makes a gun that fits this character, puts it in the right hand and writes its moves, in one undo step. A gun of the same
    /// kind that is there already is used again. `attach` ties the gun to the hand.
    func gunCommand(_ request: GunRequest, attach: @Sendable (BoneAttachmentRequest, DocumentSnapshot) throws -> (command: DocumentCommand, notes: [String])) throws -> MadeGun {
        let gun = request.gun
        guard let rig = skeletons[request.skeletonID], let grip = try gunGrip(gun, skeletonID: rig.id) else { throw PolyCoreError.invalidOperation("Choose a character with a right hand.") }
        guard request.settings.moves.allSatisfy({ $0.gun == gun }) else {
            throw PolyCoreError.invalidOperation("Use only moves for a \(gun.rawValue): \(gun.moves.map(\.rawValue).joined(separator: ", ")).")
        }
        guard request.ids.count == 3, Set(request.ids).count == 3 else { throw PolyCoreError.invalidOperation("A gun needs three IDs: for itself, its \(HumanGun.Piece.bolt.title(gun).lowercased()) and its magazine.") }
        let body = try HumanBones(rig), size = BodyMeasure(body, in: self), figure = objectOrder.first { objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig.id }
        let owner = figure.flatMap { objects[$0]?.name } ?? rig.name
        var scene = self, commands = [DocumentCommand]()
        func add(_ command: DocumentCommand) throws {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            commands.append(command)
        }

        let held = heldGuns(skeletonID: rig.id), old = held.first { $0.pieces.gun == gun }
        let gunID = old?.id ?? request.ids[0], pieces = old?.pieces ?? GunObjects(gun, bolt: request.ids[1], magazine: request.ids[2])
        if old == nil {
            guard request.ids.allSatisfy({ objects[$0] == nil }) else { throw PolyCoreError.invalidOperation("This ID is already in use.") }
            // It is as large as the character, which may have been scaled.
            let scale = rigPlace(of: rig).map { simd_length($0.transformDirection([0, 1, 0])) } ?? 1
            let turn = Quatd.fromRotationMatrix(simd_double3x3(columns: (simd_cross(grip.up, grip.barrel), grip.up, grip.barrel)))
            let world = Transform(translation: grip.position, rotation: turn, scale: SIMD3(repeating: scale)).matrix
            let home = figure.flatMap { objects[$0]?.collectionID } ?? rootCollectionID
            var names = Set(objects.values.map { $0.name.lowercased() })
            func unused(_ name: String) -> String {
                let free = names.contains(name.lowercased()) ? (1...).lazy.map { String(format: "%@.%03d", name, $0) }.first { !names.contains($0.lowercased()) } ?? name : name
                names.insert(free.lowercased())
                return free
            }
            let looks: [(HumanGun.Piece, SIMD3<Double>, Double, Double)] = [(.body, [0.030, 0.033, 0.038], 0.35, 0.48), (.bolt, [0.23, 0.24, 0.26], 0.9, 0.32), (.magazine, [0.055, 0.057, 0.062], 0.6, 0.42)]
            for ((piece, color, metal, roughness), id) in zip(looks, request.ids) {
                let name = unused(piece == .body ? "\(owner) \(gun.title)" : "\(owner) \(gun.title) \(piece.title(gun))")
                let material = MaterialResource(name: name, baseColorFactor: [color.x, color.y, color.z, 1], metallicFactor: metal, roughnessFactor: roughness)
                let mesh = try gun.model(piece, size)
                let place = piece == .body ? try Transform.reparent(worldMatrix: world, newParentWorld: placementTransform(for: home)?.matrix ?? matrix_identity_double4x4)
                    : Transform(translation: gun.home(piece, size))
                try add(.createMaterial(material: material))
                try add(.addObject(object: SceneObject(id: id, name: name, collectionID: home, parentID: piece == .body ? nil : gunID, transform: place,
                                                       kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh, meshName: name))
            }
            // The gun lies in the hand at rest, so it is tied there, whatever pose or move the character shows now.
            var still = scene
            still.clips = [:]
            still.renderSettings.activeClipID = nil
            still.propertyAnimation = nil
            still.skeletons[rig.id]?.poseOverrides = [:]
            for i in rig.ikConstraints.indices { still.skeletons[rig.id]?.ikConstraints[i].weight = 0 }
            try add(attach(.init(action: .attach, objectIDs: [gunID], skeletonID: rig.id, jointID: body.right.hand, movesOntoBone: false, clipID: nil, frame: 0), still).command)
        }

        // One hand shows one gun.
        let others = held.filter { $0.pieces.gun != gun && scene.objects[$0.id]?.viewportVisible == true }.map(\.id)
        func show(_ ids: [ObjectID], _ isShown: Bool) throws {
            let whole = scene.objectOrder.filter(scene.objectSubtrees(rootedAt: Set(ids)).contains)
            guard !whole.isEmpty else { return }
            try add(.setVisibility(objectIDs: whole, viewportVisible: isShown))
            try add(.setRenderIncluded(objectIDs: whole, renderVisible: isShown))
        }
        try show(others, false)
        if old != nil, scene.objects[gunID]?.viewportVisible == false { try show([gunID], true) }

        var made = [MadeMove]()
        if !request.settings.moves.isEmpty {
            let moves = try scene.humanMovesCommand(request.settings, skeletonID: rig.id)
            try add(moves.command)
            made = moves.moves
        }
        return MadeGun(command: .batch(commands: commands, label: old == nil ? "Give \(owner) a \(gun.title)" : "Add Moves to \(owner)"),
                       gunID: gunID, pieces: pieces, isNew: old == nil, hidden: others, moves: made)
    }
}

private enum NumberedPiece {
    /// "Hero Rifle Bolt" and its copy "Hero Rifle Bolt.001" are both a bolt.
    static func isNamed(_ name: String, _ piece: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        let stem = parts.count > 1 && !parts.last!.isEmpty && parts.last!.allSatisfy(\.isNumber) ? parts.dropLast().joined(separator: ".") : name
        return stem == piece || stem.hasSuffix(" " + piece)
    }
}
