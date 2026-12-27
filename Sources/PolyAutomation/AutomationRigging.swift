import Foundation
@_spi(Automation) import PolyCore
import simd

/// Commands of `AutomationRegistry` for armatures, cloth, and the UV maps and color layers of a mesh.
enum AutomationRigging {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    static let fields: [String: Set<String>] = [
        "rigs.list": [], "rig.get": ["skeletonID"], "rig.remove": ["skeletonID"],
        "rig.lockBone": ["skeletonID", "boneID", "locked"], "rig.parentBone": ["skeletonID", "boneID", "parentBoneID"],
        "rig.getWeights": ["id"], "rig.setWeights": ["id", "skeletonID", "bones", "joints", "weights", "moreJoints", "moreWeights", "indices"],
        "rig.mirrorBone": ["skeletonID", "boneID"], "rig.removePose": ["skeletonID", "poseID"],
        "rig.group": ["skeletonID", "operation", "groupID", "name", "bones", "groupColor", "visible"],
        "rig.reduceBones": ["skeletonID", "bones", "count"], "rig.matchIK": ["skeletonID", "ikID", "value"], "rig.removeIK": ["skeletonID", "ikID"],
        "rig.driveShape": ["skeletonID", "boneID", "id", "shapeKeyID", "rotation", "falloffDegrees", "value", "enabled"],
        "character.add": ["id", "skeletonID", "name", "build", "height", "head", "legs", "width", "detail", "faceStyle", "skin", "hair", "top", "bottom", "shoes", "eyes", "lips", "belt", "eyeWhites", "pupils", "brows", "mouth", "expressions", "blinks",
                          "translation", "turnDegrees", "moves", "style", "speed", "fps",
                          "hands", "handSize", "fingerLength", "fingerThickness", "knuckles", "nailLength", "nails"],
        "character.hands": ["skeletonID", "side", "pose", "toward", "amount", "curl", "spread", "thumb", "gripID", "grasp", "wrist", "clipID", "frame"],
        "character.hair": ["id", "skeletonID", "style", "finish", "length", "volume", "parting", "curl", "mess", "density", "seed", "color", "layers", "picture", "swing", "stiffness", "overEyes", "shineHeight", "shineStrength", "darkness", "ribbonColor"],
        "character.blink": ["id", "enabled"], "character.face": ["id", "preset", "settings", "look", "amount", "reset"],
        "character.ruffle": ["id", "skeletonID", "place", "settings"],
        "character.dress": ["skeletonID", "outfit", "pieces", "takeOff", "looseness", "length", "sleeves", "bootShape", "shirtShape", "color", "trim", "triangles", "replace"],
        "character.strap": ["skeletonID", "id", "strapSet", "strap", "remove"],
        "character.moves": ["skeletonID", "name", "moves", "style", "speed", "fps", "replace"], "character.gun": ["skeletonID", "ids", "gun", "moves", "style", "speed", "fps", "replace"],
        "animal.add": AutomationAnimals.addFields, "animal.shape": AutomationAnimals.shapeFields, "animal.moves": ["skeletonID", "name", "moves", "speed", "fps", "replace"],
        "motion.check": ["skeletonID", "clipID", "speed"],
        "object.attachToBone": ["ids", "skeletonID", "boneID", "place", "clipID", "frame"], "object.pickUp": ["ids", "skeletonID", "boneID", "place", "clipID", "frame"],
        "object.letGo": ["ids", "clipID", "frame"], "object.detachFromBone": ["ids", "clipID", "frame"],
        "motion.transfer": ["skeletonID", "sourceSkeletonID", "clipID", "name", "tempo", "travel", "facesForward", "plantFeet", "loops", "startFrame", "endFrame", "fps", "bones", "sourceBones", "stillBones", "replace"],
        "mesh.layers": ["id"], "mesh.addLayer": ["id", "layer", "name"], "mesh.setLayer": ["id", "layer", "layerID", "name", "index", "active", "render"],
        "mesh.removeLayer": ["id", "layer", "layerID"], "physics.refine": ["id"]
    ]

    private static func groupRecords(_ rig: SkeletonResource) -> [[String: Any]] {
        (rig.rigAuthoring?.collections ?? []).map {
            ["id": $0.id.uuidString, "name": $0.name, "bones": $0.joints.map(\.uuidString), "color": $0.color?.rawValue ?? "none", "visible": !$0.isHidden]
        }
    }

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot, services: AutomationServices) throws -> Outcome? {
        guard fields[a.op] != nil else { return nil }
        if a.op == "rigs.list" {
            return Outcome(output: ["rigs": scene.skeletons.values.sorted { $0.id < $1.id }.map {
                ["id": $0.id.uuidString, "name": $0.name, "bones": $0.joints.count] as [String: Any]
            }])
        }
        if a.op == "physics.refine" {
            guard let object = a.id.flatMap({ scene.objects[$0] }), object.physics?.isDeformable == true,
                  let id = object.kind.meshData?.meshID, let mesh = scene.meshes[id] else {
                throw AutomationError("\(a.op): 'id' must name a mesh that is set up as cloth or as a soft body.")
            }
            guard scene.geometrySources[id] == nil, scene.sculpts[id] == nil else { throw AutomationError("\(a.op): this shape has editable settings or sculpting detail. Use a plain mesh.") }
            guard mesh.faceCount < MeshHandle.fewFacesToFold else { return Outcome(output: ["faces": mesh.faceCount]) }
            let fine = try mesh.refinedToFold()
            var outcome = Outcome(command: .replaceMesh(meshID: id, newMesh: fine, label: "Make It Finer"))
            outcome.output = ["faces": fine.faceCount]
            return outcome
        }
        if let action = BoneAttachmentRequest.Action(rawValue: a.op) {
            guard let attachments = services.attachments else { throw AutomationError("\(a.op) is not available here.") }
            guard let ids = a.ids, !ids.isEmpty, ids.allSatisfy({ scene.objects[$0] != nil }) else { throw AutomationError("\(a.op): 'ids' must name existing objects.") }
            guard a.place == nil || ["keep", "bone", "hand"].contains(a.place) else { throw AutomationError("\(a.op): 'place' must be keep, bone or hand.") }
            guard a.clipID.map({ scene.clips[$0] != nil }) ?? true else { throw AutomationError("\(a.op): 'clipID' must name an animation.") }
            guard let frame = Int(exactly: a.frame ?? 0) else { throw AutomationError("\(a.op): 'frame' must be a whole number.") }
            if action == .attach || action == .pickUp {
                guard let rig = a.skeletonID.flatMap({ scene.skeletons[$0] }), rig.joints.contains(where: { $0.id == a.boneID }) else {
                    throw AutomationError("\(a.op): 'skeletonID' and 'boneID' must name a bone. rigs.list and rig.get list them.")
                }
            }
            let result = try attachments(.init(action: action, objectIDs: ids, skeletonID: a.skeletonID, jointID: a.boneID, movesOntoBone: a.place == "bone", movesIntoHand: a.place == "hand",
                                               clipID: a.clipID, frame: frame), scene)
            var outcome = Outcome(command: result.command)
            outcome.output = ["notes": result.notes]
            return outcome
        }
        if a.op.hasPrefix("mesh.") { return try layers(a, scene: scene) }
        if a.op.hasPrefix("animal.") { return try AutomationAnimals.perform(a, scene: scene) }
        if a.op == "character.blink" {
            guard let id = a.id, scene.objects[id]?.kind.meshData != nil else { throw AutomationError("\(a.op): 'id' must name a mesh with a face.") }
            let on = a.enabled ?? true
            var outcome = Outcome(command: try scene.blinkingCommand(on, for: id))
            outcome.output = ["id": id.uuidString, "enabled": on]
            return outcome
        }
        if a.op == "rig.reduceBones" {
            guard let reduce = services.reduceBones else { throw AutomationError("\(a.op) is not available here.") }
            guard let id = a.skeletonID, let rig = scene.skeletons[id] else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
            guard let bones = a.bones.map(Set.init), !bones.isEmpty, bones.isSubset(of: Set(rig.joints.map(\.id))) else { throw AutomationError("\(a.op): 'bones' must name bones of this armature. rig.get lists them.") }
            guard a.count ?? 0 >= 0 else { throw AutomationError("\(a.op): 'count' says how many of the bones may stay, from 0.") }
            do {
                let made = try reduce(id, a.count.map { BoneReduction(limits: [.init(bones, atMost: $0)]) } ?? BoneReduction(remove: bones), scene)
                return Outcome(output: made.output, command: made.command)
            } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
        }
        if a.op == "character.face" { return try AutomationFace.perform(a, scene: scene) }
        if a.op.hasSuffix("Weights") { return try AutomationWeights.perform(a, scene: scene) }
        if a.op == "character.ruffle" { return try AutomationRuffle.perform(a, scene: scene, services: services) }
        if a.op == "character.hands" { return try AutomationHands.perform(a, scene: scene, services: services) }
        if a.op == "character.dress" { return try AutomationOutfit.perform(a, scene: scene, services: services) }
        if a.op == "character.strap" { return try AutomationStrap.perform(a, scene: scene) }
        if a.op == "character.hair" { return try AutomationHair.perform(a, scene: scene, services: services) }
        if ["character.add", "character.moves", "character.gun", "motion.check", "motion.transfer"].contains(a.op) { return try AutomationCharacters.perform(a, scene: scene, services: services) }

        guard let id = a.skeletonID, var rig = scene.skeletons[id] else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        func bone(_ id: JointID?, _ field: String = "boneID") throws -> JointNode {
            guard let bone = rig.joints.first(where: { $0.id == id }) else { throw AutomationError("\(a.op): '\(field)' must name a bone of this armature.") }
            return bone
        }
        func ik() throws -> IKConstraint {
            guard let found = rig.ikConstraints.first(where: { $0.id == a.ikID }) else { throw AutomationError("\(a.op): 'ikID' must name an IK chain of this armature.") }
            return found
        }
        func changed(_ label: String) -> Outcome { Outcome(command: .batch(commands: [.updateSkeleton(skeleton: rig)], label: label)) }
        var settings = rig.rigAuthoring ?? RigAuthoring()

        switch a.op {
        case "rig.get":
            let locked = Set(settings.lockedJoints)
            return Outcome(output: [
                "name": rig.name,
                "bones": rig.joints.map { bone in
                    var item: [String: Any] = ["id": bone.id.uuidString, "name": bone.name, "length": bone.boneLength, "locked": locked.contains(bone.id)]
                    item["parentBoneID"] = bone.parentJointID?.uuidString
                    return item
                },
                "poses": settings.poses.map { ["id": $0.id.uuidString, "name": $0.name] },
                "groups": groupRecords(rig),
                "ik": rig.ikConstraints.map { ["id": $0.id.uuidString, "name": $0.name, "boneID": $0.endEffectorJointID.uuidString, "weight": $0.weight] as [String: Any] },
                "shapes": settings.correctives.map { ["shapeKeyID": $0.shapeKeyID.uuidString, "boneID": $0.jointID.uuidString] }
            ])

        case "rig.remove":
            return Outcome(command: .deleteSkeleton(skeletonID: id))

        case "rig.lockBone":
            let bone = try bone(a.boneID)
            guard let locked = a.locked else { throw AutomationError("\(a.op): 'locked' must be true or false.") }
            settings.lockedJoints.removeAll { $0 == bone.id }
            if locked { settings.lockedJoints.append(bone.id) }
            rig.rigAuthoring = settings
            return changed(locked ? "Lock Bone Weights" : "Unlock Bone Weights")

        case "rig.parentBone":
            // Without a parent the bone becomes a root. It stays where it is either way.
            try rig.reparentBone(try bone(a.boneID).id, to: try a.parentBoneID.map { try bone($0, "parentBoneID").id })
            return changed("Change Bone Parent")

        case "rig.mirrorBone":
            let made = try rig.mirrorBranch(try bone(a.boneID).id)
            var outcome = changed("Mirror Bones")
            outcome.output = ["bones": made.map { ["boneID": $0.key.uuidString, "newBoneID": $0.value.uuidString] }.sorted { $0["boneID"]! < $1["boneID"]! }]
            return outcome

        case "rig.group":
            func group() throws -> UUID {
                guard let found = settings.collections.first(where: { $0.id == a.groupID }) else { throw AutomationError("\(a.op): 'groupID' must name a bone group of this armature. rig.get lists them.") }
                return found.id
            }
            /// Only what is given changes. A color of none takes the color away.
            func edit(_ id: UUID) throws {
                let color = try a.groupColor.flatMap { name -> BoneGroupColor? in
                    guard name == "none" || BoneGroupColor(rawValue: name) != nil else {
                        throw AutomationError("\(a.op): 'groupColor' must be \(BoneGroupColor.allCases.map(\.rawValue).joined(separator: ", ")) or none.")
                    }
                    return BoneGroupColor(rawValue: name)
                }
                let joints = try a.bones.map { ids in
                    for id in ids { _ = try bone(id, "bones") }
                    return rig.joints.map(\.id).filter(ids.contains)
                }
                try rig.editBoneGroup(id) { group in
                    if let name = a.name { group.name = name }
                    if a.groupColor != nil { group.color = color }
                    if let visible = a.visible { group.isHidden = !visible }
                    if let joints { group.joints = joints }
                }
            }
            let label: String
            switch a.operation ?? "update" {
            case "add":
                guard let bones = a.bones, !bones.isEmpty else { throw AutomationError("\(a.op): 'bones' must name the bones of the new group.") }
                for id in bones { _ = try bone(id, "bones") }
                try edit(try rig.addBoneGroup(name: a.name, joints: Set(bones)))
                label = "New Bone Group"
            case "update": try edit(try group()); label = "Change Bone Group"
            case "remove": try rig.removeBoneGroup(try group()); label = "Delete Bone Group"
            case "ready": try rig.addReadyGroups(); label = "Make Bone Groups"
            case "colors": try rig.addGroupColors(); label = "Color Bone Groups"
            case "showAll": rig.showAllBones(); label = "Show All Bones"
            default: throw AutomationError("\(a.op): 'operation' must be add, update, remove, ready, colors or showAll.")
            }
            var outcome = changed(label)
            outcome.output = ["groups": groupRecords(rig)]
            return outcome

        case "rig.removePose":
            guard settings.poses.contains(where: { $0.id == a.poseID }) else { throw AutomationError("\(a.op): 'poseID' must name a saved pose.") }
            settings.poses.removeAll { $0.id == a.poseID }
            rig.rigAuthoring = settings
            return changed("Delete Pose")

        case "rig.matchIK":
            let ik = try ik(), weight = a.value ?? 1
            guard (0...1).contains(weight) else { throw AutomationError("\(a.op): 'value' must be 0 to 1. 0 keeps the pose on its bones and 1 on its IK goal.") }
            guard let match = services.matchIK else { throw AutomationError("\(a.op) is not available here.") }
            rig = try match(rig, ik.id, weight, scene)
            return changed(weight == 0 ? "Match Bones to IK" : "Match IK to Bones")

        case "rig.removeIK":
            return Outcome(command: .removeIKConstraint(skeletonID: id, constraintID: try ik().id))

        case "rig.driveShape":
            guard let data = a.id.flatMap({ scene.objects[$0]?.kind.meshData }), data.skinBinding?.skeletonID == id else {
                throw AutomationError("\(a.op): 'id' must name a mesh that is bound to this armature.")
            }
            guard let shape = data.shapeKeys.first(where: { $0.id == a.shapeKeyID }) else { throw AutomationError("\(a.op): 'shapeKeyID' must name a shape of this mesh.") }
            settings.correctives.removeAll { $0.shapeKeyID == shape.id }
            if a.enabled ?? true {
                let bone = try bone(a.boneID)
                var turn = (rig.poseOverrides[bone.id] ?? bone.restLocalTransform).rotation
                if let v = a.rotation {
                    guard v.count == 4, let unit = Quatd(x: v[0], y: v[1], z: v[2], w: v[3]).normalized() else {
                        throw AutomationError("\(a.op): 'rotation' must be four numbers that are not all zero.")
                    }
                    turn = unit
                }
                let falloff = a.falloffDegrees ?? 45, strength = a.value ?? 1
                guard falloff.isFinite, falloff > 0, falloff <= 180, strength.isFinite else {
                    throw AutomationError("\(a.op): 'falloffDegrees' must be above 0 and at most 180, and 'value' a number.")
                }
                settings.correctives.append(.init(shapeKeyID: shape.id, jointID: bone.id, rotation: turn, falloffDegrees: falloff, amplitude: strength))
            }
            rig.rigAuthoring = settings
            return changed(a.enabled ?? true ? "Drive Shape from Bone" : "Stop Driving Shape")

        default: return nil
        }
    }

    // MARK: UV maps and color layers

    private static func layers(_ a: Action, scene: DocumentSnapshot) throws -> Outcome {
        guard let data = a.id.flatMap({ scene.objects[$0]?.kind.meshData }), let mesh = scene.meshes[data.meshID] else {
            throw AutomationError("\(a.op): 'id' must name an existing mesh object.")
        }
        func report(_ list: [MeshLayerInfo]) -> [[String: Any]] {
            list.map { ["layerID": Int($0.id), "name": $0.name, "active": $0.active, "render": $0.render] }
        }
        if a.op == "mesh.layers" { return Outcome(output: ["uv": report(mesh.uvLayers), "color": report(mesh.colorLayers)]) }

        guard let kind = a.layer, ["uv", "color"].contains(kind) else { throw AutomationError("\(a.op): 'layer' must be uv or color.") }
        guard scene.geometrySources[data.meshID] == nil else { throw AutomationError("\(a.op): convert a copy of this curve or text to a mesh first.") }
        let color = kind == "color", list = color ? mesh.colorLayers : mesh.uvLayers
        func layer() throws -> MeshLayerInfo {
            guard let layer = list.first(where: { Int($0.id) == a.layerID }) else { throw AutomationError("\(a.op): 'layerID' must name a layer from mesh.layers.") }
            return layer
        }
        func replaced(_ mesh: MeshHandle, _ label: String) -> Outcome {
            Outcome(command: .replaceMesh(meshID: data.meshID, newMesh: mesh, label: label))
        }

        switch a.op {
        case "mesh.addLayer":
            guard list.count < 8 else { throw AutomationError("\(a.op): a mesh can have 8 of these layers.") }
            let name = try AutomationRegistry.name(a.name), added: MeshHandle, id: UInt32
            if color {
                let next = try mesh.addingColorLayer(name: name)
                id = next.colorLayers.last!.id
                added = try next.activatingColorLayer(id)
            } else {
                let next = try mesh.addingUVLayer(name: name)
                id = next.uvLayers.last!.id
                added = try next.activatingUVLayer(id)
            }
            var outcome = replaced(added, "Add Layer")
            outcome.output = ["layerID": Int(id)]
            return outcome

        case "mesh.setLayer":
            let id = try layer().id
            guard a.name != nil || a.index != nil || a.active != nil || a.render != nil else { throw AutomationError("\(a.op): name at least one thing to change.") }
            guard a.active != false, a.render != false else { throw AutomationError("\(a.op): choose another layer instead of switching this one off.") }
            var next = mesh
            if a.name != nil { next = try next.renamingLayer(id, color: color, name: try AutomationRegistry.name(a.name)) }
            if let index = a.index {
                guard list.indices.contains(index) else { throw AutomationError("\(a.op): 'index' must be 0 to \(list.count - 1).") }
                next = try next.movingLayer(id, color: color, to: index)
            }
            if a.active == true { next = try color ? next.activatingColorLayer(id) : next.activatingUVLayer(id) }
            if a.render == true { next = try color ? next.settingRenderColorLayer(id) : next.settingRenderUVLayer(id) }
            return replaced(next, "Change Layer")

        default:
            let id = try layer().id
            guard color || list.count > 1 else { throw AutomationError("\(a.op): a mesh keeps at least one UV map.") }
            if color, let object = a.id {
                do { return Outcome(command: try ColorPainting.removeLayer(id, of: object, in: scene)) }
                catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
            }
            return replaced(try mesh.removingLayer(id, color: color), "Remove Layer")
        }
    }
}
