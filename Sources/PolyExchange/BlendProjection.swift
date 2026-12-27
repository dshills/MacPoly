import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Evaluated motion of selected owners at every frame of a clip, or the single
/// current pose when there is no clip.
struct BlendSamples {
    private let settledOwners: Set<BlendMotionOwner>
    var owners: Set<BlendMotionOwner>
    var frames = [Int]()
    var objects = [ObjectID:[Transform]]()
    var influences = [AnimatedPath:[Double]]()
    /// Local joint transforms in skeleton order, after constraints and IK.
    var rigs = [SkeletonID:[[Transform]]]()
    /// Weights in shape key order, after pose correctives.
    var shapes = [ObjectID:[[Double]]]()
    var powers = [ObjectID:[Double]]()
    var lenses = [ObjectID:[Double]]()

    static func frameRange(_ clip: AnimationClip?) throws -> ClosedRange<Int> {
        let start = clip?.startFrame ?? 0, stop = clip.map { $0.terminalKeyFrame ?? $0.endFrame } ?? 0
        try BlendLimits.check(start <= stop && stop-start < 100_000,"Shorten sampled clips to at most 100,000 frames.")
        return start...stop
    }

    /// Only compare at file precision when the authored factor goes straight
    /// to a float socket or viewport field. A shader graph can replace it.
    static func storesMaterialFloat(_ path: AnimatedPath, in source: DocumentSnapshot) -> Bool {
        if path.channel == .roughness { return true }
        guard let material = source.materials[MaterialID(rawValue:path.owner)], material.shaderGraph == nil else { return false }
        switch path.channel {
        case .baseRed, .baseGreen, .baseBlue, .metallic:
            return true
        case .opacity:
            // A change inside one float can still cross a mask cutoff.
            if case .mask = material.alphaMode { return false }
            return true
        case .emissionRed, .emissionGreen, .emissionBlue:
            // BlendNodeTree divides brighter colors by their peak and writes
            // the peak separately. Only unit-strength emission is direct.
            let peak = material.emissiveFactor.max()
            return Float(peak) > 0 && peak <= 1
        default:
            return false
        }
    }

    /// Equal endpoints can hide pulses and constant offsets. Check against
    /// the value the file will use without a curve at every whole frame.
    static func firstUnrepresentedFrame(_ clip: AnimationClip, paths: Set<AnimatedPath>,
                                        in source: DocumentSnapshot) throws -> Int? {
        guard !paths.isEmpty else { return nil }
        var defaults = [(path:AnimatedPath, authored:Double, floatFactor:Bool)]()
        for path in paths {
            // The compact camera has no depth-of-field fields. Lens conversion
            // already accounts for the authored sensor size, so the sensor
            // channels only need to match that size throughout the clip.
            if path.channel == .cameraFocusDistance || path.channel == .cameraFStop { return clip.startFrame }
            let authored = try path.defaultValue(in:source,custom:source.propertyAnimation?.custom ?? [])
            defaults.append((path,authored,storesMaterialFloat(path,in:source)))
        }
        for frame in try frameRange(clip) {
            try Task.checkCancellation()
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:source,clipID:clip.id,frame:frame)
            guard !result.hasErrors else {
                throw ExchangeError.unsupportedFeature(result.diagnostics.map(\.message).joined(separator:" "))
            }
            for (path,authored,floatFactor) in defaults {
                let value = result.pose.propertyValues[path] ?? authored
                switch path.channel {
                case .cameraShiftX, .cameraShiftY:
                    // Blender reads zero shift. In strip gaps the source falls
                    // back to the authored shift, which can be nonzero.
                    if value != 0 { return frame }
                case _ where floatFactor:
                    // Crossing one changes emission normalization even if the
                    // component still rounds to one. Reject adjacent floats too.
                    if value > 1 || Float(value) != Float(authored) { return frame }
                default:
                    if value != authored { return frame }
                }
            }
        }
        return nil
    }

    init(_ doc: DocumentSnapshot, clip: AnimationClip?, owners forced: Set<BlendMotionOwner>,
         stripOwners: Set<BlendMotionOwner> = []) throws {
        settledOwners = forced.subtracting(stripOwners)
        owners = forced.union(stripOwners)
        let curves = doc.rigCurves
        for frame in try Self.frameRange(clip) {
            try Task.checkCancellation()
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:doc,clipID:clip?.id,frame:frame)
            guard !result.hasErrors else {
                throw ExchangeError.unsupportedFeature(result.diagnostics.map(\.message).joined(separator:" "))
            }
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:doc,pose:result.pose)
            frames.append(frame)
            for owner in owners {
                switch owner {
                case .object(let id):
                    guard let object = doc.objects[id], let world = worlds[id] else { continue }
                    let parent = object.parentID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
                    // Only forced objects lose their constraints in the projection.
                    // Strip-driven controls keep theirs, so key the unconstrained local pose.
                    let bake = forced.contains(owner) && !object.constraints.isEmpty
                    let local = bake ? try Transform.reparent(worldMatrix:world,newParentWorld:parent)
                                     : result.pose.objectTransforms[id] ?? object.transform
                    objects[id,default:[]].append(local)
                    // A strip can key Child Of without moving the local transform.
                    // Keep the constraint and fill gaps with its authored influence.
                    if !bake {
                        for item in object.constraints where item.kind.influenceTakesKeys {
                            let path = AnimatedPath(id.rawValue,.constraintInfluence,element:item.id)
                            let value = result.pose.propertyValues[path] ?? item.influence
                            if value != item.influence || influences[path] != nil {
                                influences[path,default:Array(repeating:item.influence,count:frames.count-1)].append(value)
                            }
                        }
                    }
                case .rig(let id):
                    guard let rig = doc.skeletons[id] else { continue }
                    let solved = SkinningEvaluator.evaluateSkeleton(rig,pose:result.pose,objectWorldMatrices:worlds,curves:curves)
                    if let failure = solved.failure { throw ExchangeError.unsupportedFeature(failure.message) }
                    let matrices = solved.jointWorldMatrices
                    try rigs[id,default:[]].append(rig.joints.map { joint in
                        guard let world = matrices[joint.id] else { throw ExchangeError.invalidInput("Missing solved joint \(joint.name).") }
                        let parent = joint.parentJointID.flatMap { matrices[$0] } ?? matrix_identity_double4x4
                        return try Transform.decompose(matrix:parent.inverse*world)
                    })
                case .lamp(let id):
                    guard let value = result.pose.lightIntensities[id] else {
                        throw ExchangeError.invalidInput("Missing animated light intensity.")
                    }
                    powers[id,default:[]].append(value)
                case .lens(let id):
                    guard let value = result.pose.cameraFocalLengths[id] else {
                        throw ExchangeError.invalidInput("Missing animated perspective lens.")
                    }
                    lenses[id,default:[]].append(value)
                case .shapes(let id):
                    guard let mesh = doc.objects[id]?.kind.meshData else { continue }
                    let rig = mesh.skinBinding.flatMap { doc.skeletons[$0.skeletonID] }
                    let solved = rig.map { SkinningEvaluator.evaluateSkeleton($0,pose:result.pose,objectWorldMatrices:worlds,curves:curves) }
                    if let failure = solved?.failure { throw ExchangeError.unsupportedFeature(failure.message) }
                    shapes[id,default:[]].append(SkinningEvaluator.correctedWeights(
                        shapeKeys:mesh.shapeKeys,skeleton:rig,evaluated:solved,pose:result.pose)
                        .enumerated().map { mesh.shapeKeys[$0.offset].limited($0.element) })
                }
            }
        }
    }

    /// Set the first pose for baked motion. Strip owners share their authored
    /// defaults with other actions, so key even a constant offset from rest.
    func settle(_ doc: inout DocumentSnapshot) {
        for (id,values) in objects where settledOwners.contains(.object(id)) {
            if let first = values.first { doc.objects[id]?.transform = first }
        }
        for (id,poses) in rigs where settledOwners.contains(.rig(id)) {
            guard let first = poses.first, let joints = doc.skeletons[id]?.joints else { continue }
            for (joint,local) in zip(joints,first) { doc.skeletons[id]?.poseOverrides[joint.id] = local }
        }
        for (id,values) in powers where settledOwners.contains(.lamp(id)) {
            guard let first = values.first, var light = doc.objects[id]?.kind.lightData else { continue }
            light.intensity = first
            doc.objects[id]?.kind = .light(light)
        }
        for (id,values) in lenses where settledOwners.contains(.lens(id)) {
            guard let first = values.first, var camera = doc.objects[id]?.kind.cameraData else { continue }
            camera.projection = .perspective(focalLengthMM:first)
            doc.objects[id]?.kind = .camera(camera)
        }
        for (id,values) in shapes where settledOwners.contains(.shapes(id)) {
            guard let first = values.first, var object = doc.objects[id], var mesh = object.kind.meshData else { continue }
            for i in mesh.shapeKeys.indices { mesh.shapeKeys[i].weight = first[i] }
            object.kind = .mesh(mesh)
            doc.objects[id] = object
        }
    }
}

/// Rewrites a document into one that Blender can represent. MacPoly's types
/// stay authoritative: the source is never changed, whatever has an equivalent
/// passes through, and every other item is sampled or left out with a loss
/// that names it.
struct BlendProjection {
    struct BonePin { let joint: Int; let kind: BlendConstraint.Kind; let space: BlendConstraint.Space; let influence: Double; let target: ObjectID; let name: String }
    struct Reach { let constraint: IKConstraint; let joint: Int; let target: ObjectID; let pole: ObjectID?; let poleAngle: Double; let name: String }

    static let helperSuffix = " (target)"
    static let bendSuffix = " [MP bend]"
    static let bend = Quatd(axis:[0,0,1], angleRadians:0.01)

    private(set) var doc: DocumentSnapshot
    private(set) var losses = Set<String>()
    private(set) var armatures = [BlendArmature]()
    private(set) var pins = [SkeletonID:[BonePin]]()
    private(set) var reaches = [SkeletonID:[Reach]]()
    /// Armatures whose pose already contains constraint and IK results.
    private(set) var solved = Set<SkeletonID>()
    /// Empties that exist only to aim a bone. Import folds them back.
    private(set) var helpers = Set<ObjectID>()
    /// The active clip first.
    private(set) var motions = [BlendMotion]()

    private(set) var stack: BlendActionStack?
    private let editableMotion: Bool

    init(_ original: DocumentSnapshot, editableMotion: Bool = false) throws {
        self.editableMotion = editableMotion
        // A constraint without its target cannot be evaluated in either app.
        // Leave it out, so that the rest of the scene still evaluates.
        var source = original.deliveringShapeKeys()
        for object in original.objects.values where object.kind.meshData?.shapeKeys.contains(where: { $0.area != nil }) == true {
            losses.insert("Object \(object.name): shape keys that are limited to an area are written as they show. The areas stay in MacPoly.")
        }
        for (id,object) in original.objects {
            for item in object.constraints {
                // What follows bones, or several things, is there as long as one of them is.
                if item.targetBone != nil || item.kind.rule != nil, !item.awaitsTarget,
                   item.dependencies.isEmpty || item.dependencies.contains(where: { original.objects[$0] != nil }) { continue }
                let link = item.kind.targetObjectID
                let needed = switch item.kind {
                case .limitLocation, .limitRotation, .followPath: false
                case .orbitAround: link != nil
                default: true
                }
                guard needed, link.map({ original.objects[$0] == nil }) ?? true else { continue }
                source.objects[id]?.constraints.removeAll { $0.id == item.id }
                source.propertyAnimation?.curves.removeAll { $0.target.element == item.id }
                source.propertyAnimation?.drivers.removeAll { $0.target.element == item.id }
                losses.insert("Object \(object.name): \(item.kind.displayName) constraint \(item.name) has no target and is not saved.")
            }
        }
        doc = source
        var forced = [BlendMotionOwner:String]()
        try projectRigs(source,&forced)
        try projectMeshes(source,&forced)
        projectConstraints(source,&forced)
        let base = doc
        var clips = source.clips.values.sorted { $0.id < $1.id }
        let active = source.renderSettings.activeClipID ?? clips.first?.id
        if let i = clips.firstIndex(where: { $0.id == active }) { clips.swapAt(0,i) }
        let composition = clips.first.flatMap { editableMotion && $0.action?.layers.isEmpty == false ? $0 : nil }
        if composition != nil { clips[0].action = nil }
        // Strip-only motion belongs to the composition. Forcing these owners
        // globally would also replace the original keys of the source actions.
        let stripOwners = try clips.map { clip -> Set<BlendMotionOwner> in
            guard !editableMotion, let first = clips.first else { return [] }
            return try BlendMotion.stripOwners(clip,in:source,active:first,losses:&losses)
        }
        let lookup = Dictionary(uniqueKeysWithValues:armatures.map { ($0.skeleton.id,$0) })
        var origins = [BlendMotionOwner:String]()
        // Sampling one owner never changes another, so this settles in a few
        // rounds. Each round only adds owners.
        while true {
            let owners = Set(forced.keys)
            doc = base
            for case .object(let id) in owners { doc.objects[id]?.constraints = [] }
            motions = []
            if clips.isEmpty {
                if !owners.isEmpty { try BlendSamples(source,clip:nil,owners:owners).settle(&doc) }
                break
            }
            var missing = [BlendMotionOwner:String]()
            let samples = try zip(clips,stripOwners).map { clip,extra -> BlendSamples? in
                guard !owners.isEmpty || !extra.isEmpty else { return nil }
                return try BlendSamples(source,clip:clip,owners:owners,stripOwners:extra)
            }
            samples[0]?.settle(&doc)
            for (clip,sample) in zip(clips,samples) {
                let motion = try BlendMotion(doc,clip:clip,armatures:lookup,samples:sample)
                missing.merge(motion.needs) { a,_ in a }
                for owner in motion.needs.keys where origins[owner] == nil { origins[owner] = clip.name }
                motions.append(motion)
            }
            missing = missing.filter { forced[$0.key] == nil }
            if missing.isEmpty { break }
            forced.merge(missing) { a,_ in a }
        }
        try checkLiveIK(source,forced,origins)
        if let composition {
            try BlendLimits.check(forced.isEmpty, "Bake drivers and constrained motion before saving editable strips.")
            stack = try BlendActionStack(composition, motions:motions)
        }
        report(source,forced)
        reportDualQuaternions()
        for case .rig(let id) in forced.keys { solved.insert(id) }
        try aimBones(source)
    }

    // MARK: - Rigs

    private mutating func projectRigs(_ source: DocumentSnapshot, _ forced: inout [BlendMotionOwner:String]) throws {
        var names = Set(source.objects.values.map(\.name)), data = Set<String>()
        var refusals = [String]()
        for id in source.skeletons.keys.sorted() {
            guard let skeleton = source.skeletons[id] else { continue }
            let title = BlendAxes.unique(skeleton.name,&data,limit:255)
            let rig = try BlendArmature(skeleton,dataName:title,objectName:BlendAxes.unique(title,&names,limit:255))
            if title != skeleton.name { losses.insert("Armature \(skeleton.name) is named \(title).") }
            losses.formUnion(rig.losses)
            armatures.append(rig)
            if editableMotion && skeleton.ikConstraints.contains(where: { $0.weight > 0 }) {
                let causes = Self.liveIKBlockers(rig,source)
                if !causes.isEmpty { refusals.append(Self.liveIKRefusal(skeleton,source,causes)) }
            } else if skeleton.ikConstraints.contains(where: { $0.weight > 0 }) { forced[.rig(id)] = "inverse kinematics" }
            else if skeleton.carrier != nil { forced[.rig(id)] = "the object that carries it" }
            let relations = skeleton.relations
            if relations.contains(where: \.isActive) {
                forced[.rig(id)] = skeleton.ikConstraints.contains { $0.weight > 0 } ? "inverse kinematics and bone constraints" : "bone constraints"
            }
            for item in relations {
                let bone = skeleton.joints.first { $0.id == item.jointID }?.name ?? ""
                losses.insert("Armature \(skeleton.name): the \(item.kind.title) constraint \(item.name) on bone \(bone) is not saved."
                    + (item.isActive ? " Its result is part of the sampled motion." : ""))
            }
        }
        if !refusals.isEmpty { throw LiveIKError(refusals:refusals) }
    }

    // MARK: - Live IK

    /// Sampled export keeps the finished pose without changes to the rig, so
    /// nobody is asked to take constraints off a character.
    private struct LiveIKError: LocalizedError {
        let refusals: [String]
        var errorDescription: String? {
            refusals.joined(separator:" ")+" Choose Keep Poses to save the finished motion instead. The rig in MacPoly stays as it is."
        }
    }

    private static func liveIKRefusal(_ skeleton: SkeletonResource, _ source: DocumentSnapshot, _ causes: [String]) -> String {
        // Several meshes can share a rig. Then only the armature names them all.
        let skinned = source.objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == skeleton.id }
        let name = skeleton.carrier.flatMap { source.objects[$0.objectID]?.name } ?? (skinned.count == 1 ? skinned[0].name : skeleton.name)
        return "\(name) cannot be saved with live IK: \(causes.joined(separator:"; "))."
    }

    /// "A, B, C and 2 more", without repeats.
    private static func list(_ names: [String]) -> String {
        var seen = Set<String>()
        let all = names.filter { seen.insert($0).inserted }
        if all.count > 3 { return all.prefix(3).joined(separator:", ")+" and \(all.count-3) more" }
        return all.count < 2 ? all.joined() : all.dropLast().joined(separator:", ")+" and "+all[all.count-1]
    }

    /// What the rig itself has that live IK cannot carry over.
    private static func liveIKBlockers(_ rig: BlendArmature, _ source: DocumentSnapshot) -> [String] {
        let skeleton = rig.skeleton
        var causes = [String]()
        if let carrier = skeleton.carrier {
            causes.append("its bones are attached to "+(source.objects[carrier.objectID].map { "the object \($0.name)" } ?? "an object"))
        }
        if !rig.exact { causes.append("the rest pose of some bones has no exact match in Blender") }
        for goal in skeleton.ikConstraints where goal.weight > 0 {
            if !goal.objectIDs.allSatisfy({ source.objects[$0] != nil }) { causes.append("\(goal.name) refers to a missing goal or pole object") }
            if goal.weight != 1 { causes.append("\(goal.name) does not have full influence") }
            if goal.flatTurn != nil { causes.append("\(goal.name) also controls the foot tilt") }
            if goal.chainLength != 2 { causes.append("\(goal.name) does not use a two-bone chain") }
            else if let tip = rig.index(goal.endEffectorJointID), let parent = rig.bones[tip].parent,
                    rig.reachesJoint(tip), rig.reachesJoint(parent) {}
            else { causes.append("the bones of \(goal.name) do not line up end to end") }
        }
        let active = skeleton.relations.filter(\.isActive), bones = Set(active.map(\.jointID))
        if !active.isEmpty {
            let names = skeleton.joints.filter { bones.contains($0.id) }.map(\.name)
            causes.append("active bone constraints on \(list(names)) (\(list(active.map(\.name))))")
        }
        return causes
    }

    /// Motion that has to be sampled would already contain the solved pose.
    private func checkLiveIK(_ source: DocumentSnapshot, _ forced: [BlendMotionOwner:String], _ clips: [BlendMotionOwner:String]) throws {
        guard editableMotion else { return }
        let refusals: [String] = armatures.compactMap { rig in
            let skeleton = rig.skeleton, owner = BlendMotionOwner.rig(skeleton.id)
            guard let reason = forced[owner], skeleton.ikConstraints.contains(where: { $0.weight > 0 }) else { return nil }
            let driven = Set((source.propertyAnimation?.drivers ?? []).filter { BlendMotionOwner($0.target) == owner }.compactMap(\.target.element))
            let names = skeleton.joints.filter { driven.contains($0.id.rawValue) }.map(\.name)
            var causes = names.isEmpty ? [] : ["drivers on \(Self.list(names))"]
            if reason != "drivers" || names.isEmpty {
                var detail = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
                for kind in ["Unsupported feature: ","Invalid input: "] where detail.hasPrefix(kind) { detail.removeFirst(kind.count) }
                causes.append("its motion"+(clips[owner].map { " in the clip \($0)" } ?? "")+" has to be sampled (\(detail))")
            }
            return Self.liveIKRefusal(skeleton,source,causes)
        }
        if !refusals.isEmpty { throw LiveIKError(refusals:refusals) }
    }

    // MARK: - Meshes

    private mutating func projectMeshes(_ source: DocumentSnapshot, _ forced: inout [BlendMotionOwner:String]) throws {
        var claimed = Set<MeshID>(), users = [MeshID:Int]()
        for object in source.objects.values { if let id = object.kind.meshData?.meshID { users[id,default:0] += 1 } }
        var names = Set(source.meshNames.values)
        for id in source.objectOrder {
            guard var object = doc.objects[id], var data = object.kind.meshData, let mesh = source.meshes[data.meshID] else { continue }
            if let binding = data.skinBinding, source.skeletons[binding.skeletonID] == nil {
                losses.insert("Object \(object.name): skin weights refer to a missing armature and stay in MacPoly.")
                data.skinBinding = nil
            }
            var used: Set<String> = ["Basis"]
            for i in data.shapeKeys.indices {
                let old = data.shapeKeys[i].name
                data.shapeKeys[i].name = BlendAxes.unique(old,&used)
                if data.shapeKeys[i].name != old { losses.insert("Object \(object.name): shape key \(old) is named \(data.shapeKeys[i].name).") }
            }
            // Blender keeps vertex groups and shape keys on the mesh.
            if data.skinBinding != nil || !data.shapeKeys.isEmpty {
                if users[data.meshID,default:0] > 1 && !claimed.insert(data.meshID).inserted {
                    let copy = mesh.clone(withNewID:MeshID())
                    let title = BlendAxes.unique((source.meshNames[data.meshID] ?? object.name)+" "+object.name,&names,limit:255)
                    doc.meshes[copy.meshID] = copy
                    doc.meshNames[copy.meshID] = title
                    data.meshID = copy.meshID
                    losses.insert("Object \(object.name) gets its own mesh copy, because Blender stores weights and shape keys on the mesh.")
                }
                if !data.faceControls.isEmpty { forced[.shapes(id)] = "face sliders" }
                if data.blinking != nil {
                    // The samples come from the scene itself. This copy must not blink a second time.
                    data.blinking = nil
                    if !source.clips.isEmpty { forced[.shapes(id)] = "automatic blinking" }
                }
                if data.shapeKeys.contains(where: { $0.basis != nil }) {
                    losses.insert("Object \(object.name): shape keys that build on another key are written as their own differences.")
                }
                if let rig = data.skinBinding.flatMap({ source.skeletons[$0.skeletonID] }),
                   let drivers = rig.rigAuthoring?.correctives {
                    let keys = data.shapeKeys.filter { key in drivers.contains { $0.shapeKeyID == key.id } }
                    if !keys.isEmpty {
                        forced[.shapes(id)] = "pose correctives on \(keys.map(\.name).joined(separator:", "))"
                    }
                }
            }
            object.kind = .mesh(data)
            doc.objects[id] = object
        }
        // An undecorated object must not inherit another object's weights.
        for id in source.objectOrder {
            guard var object = doc.objects[id], var data = object.kind.meshData, claimed.contains(data.meshID),
                  data.skinBinding == nil, data.shapeKeys.isEmpty, let mesh = source.meshes[data.meshID] else { continue }
            let copy = mesh.clone(withNewID:MeshID())
            doc.meshes[copy.meshID] = copy
            doc.meshNames[copy.meshID] = BlendAxes.unique((source.meshNames[data.meshID] ?? object.name)+" "+object.name,&names,limit:255)
            data.meshID = copy.meshID
            object.kind = .mesh(data)
            doc.objects[id] = object
            losses.insert("Object \(object.name) gets its own mesh copy, because Blender stores weights and shape keys on the mesh.")
        }
    }

    // MARK: - Object constraints

    private mutating func projectConstraints(_ source: DocumentSnapshot, _ forced: inout [BlendMotionOwner:String]) {
        for id in source.objectOrder {
            guard var object = doc.objects[id], !object.constraints.isEmpty else { continue }
            var used = Set<String>(), kept = [ObjectConstraint]()
            for var item in object.constraints {
                let old = item.name
                let written = BlendConstraintRules.encode(item,optical:object.isOptical,
                    targetOptical:{ source.objects[$0]?.isOptical == true },address:{ source.objects[$0] == nil ? nil : 1 })
                if written == nil {
                    let animated = source.propertyAnimation.map { animation in
                        animation.curves.contains { $0.target.element == item.id } || animation.drivers.contains { $0.target.element == item.id }
                    } ?? false
                    if item.enabled && (item.influence > 0 || animated) {
                        forced[.object(id)] = "\(item.kind.displayName) constraint \(old)"
                    }
                    losses.insert("Object \(object.name): \(item.kind.displayName) constraint \(old) has no Blender equivalent with these settings.")
                    continue
                }
                item.name = BlendAxes.unique(old,&used)
                if item.name != old { losses.insert("Object \(object.name): constraint \(old) is named \(item.name).") }
                kept.append(item)
            }
            object.constraints = kept
            doc.objects[id] = object
        }
    }

    // MARK: - Bone targets

    /// Bone constraints and IK goals hold constant transforms. Blender needs
    /// an object to aim at, so each one gets an Empty.
    private mutating func aimBones(_ source: DocumentSnapshot) throws {
        var names = Set(source.objects.values.map(\.name)).union(armatures.map(\.objectName))
        func empty(_ title: String, _ matrix: simd_double4x4) throws -> ObjectID {
            // The matrix is in Blender axes. The document holds MacPoly axes,
            // and the writer converts it back.
            let world = BlendAxes.basis*matrix*BlendAxes.basis.inverse
            let label = BlendAxes.unique(title,&names,limit:240-Self.helperSuffix.utf8.count)+Self.helperSuffix
            let object = try SceneObject(name:label,collectionID:doc.rootCollectionID,
                                         transform:Transform.decompose(matrix:world),renderVisible:false,kind:.empty)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            helpers.insert(object.id)
            return object.id
        }
        let clip = motions.first?.clip
        let sample = AnimationEvaluator.evaluateWithDiagnostics(snapshot:source,clipID:clip?.id,frame:clip?.startFrame ?? 0)
        let worlds = (try? AnimationEvaluator.evaluatedWorldMatrices(snapshot:source,pose:sample.pose)) ?? [:]
        for rig in armatures {
            let id = rig.skeleton.id, label = "Armature \(rig.skeleton.name)"
            let baked = solved.contains(id)
            var used = Set<String>()
            for item in rig.skeleton.rigAuthoring?.constraints ?? [] {
                guard let i = rig.index(item.jointID) else { continue }
                let joint = rig.skeleton.joints[i], bone = rig.bones[i]
                let space: BlendConstraint.Space = item.space == .world ? .world : .local
                let matrix: simd_double4x4
                switch item.space {
                case .world: matrix = BlendAxes.basis.inverse*item.target.matrix*Transform(scale:SIMD3(repeating:1/bone.scale)).matrix
                case .parent: matrix = rig.channel(i,item.target).matrix
                case .local: matrix = try rig.channel(i,Transform.decompose(matrix:joint.restLocalTransform.matrix*item.target.matrix)).matrix
                }
                let kind: BlendConstraint.Kind = switch item.channel {
                case .transform: .copyTransforms
                case .location: .copyLocation
                case .rotation: .copyRotation
                case .scale: .copyScale
                }
                let title = bone.name+" "+item.channel.rawValue
                pins[id,default:[]].append(.init(joint:i,kind:kind,space:space,influence:item.influence,
                    target:try empty(title,matrix),name:BlendAxes.unique(title,&used)))
                if baked {
                    losses.insert("\(label): the \(item.channel.rawValue) constraint on bone \(bone.name) is saved switched off, because the sampled pose already contains it.")
                }
            }
            for item in rig.skeleton.ikConstraints {
                guard let i = rig.index(item.endEffectorJointID) else { continue }
                func spot(_ p: SIMD3<Double>) -> simd_double4x4 {
                    let q = BlendAxes.point(p)
                    return Transform(translation:[q[0],q[1],q[2]]).matrix
                }
                let target: ObjectID
                if let existing = item.targetObjectID, source.objects[existing] != nil { target = existing } else {
                    target = try empty(item.name+" goal",spot(item.targetWorldPosition))
                }
                let live = editableMotion && item.weight > 0
                let pole: ObjectID?
                if live, let linked = item.poleObjectID { pole = linked }
                else { pole = try item.polePosition(objects: worlds).map { try empty(item.name+" pole",spot($0)) } }
                let goal = item.targetObjectID.flatMap { worlds[$0]?.columns.3 }.map { SIMD3($0.x,$0.y,$0.z) } ?? item.targetWorldPosition
                let posed = SkinningEvaluator.evaluateSkeleton(rig.skeleton,pose:sample.pose,objectWorldMatrices:worlds,curves:source.rigCurves)
                let angle = item.polePosition(objects: worlds).map {
                    rig.poleAngle(tip:i,chain:item.chainLength,goal:goal,pole:$0,pose:posed.jointWorldMatrices)
                } ?? 0
                let name = BlendAxes.unique(item.name,&used,limit:live ? 63-Self.bendSuffix.utf8.count : 63)
                reaches[id,default:[]].append(.init(constraint:item,joint:i,target:target,pole:pole,poleAngle:angle,name:name))
                if live {
                    losses.insert("\(label): IK \(item.name) is live. Blender solves the chain again and may twist it differently.")
                    continue
                }
                let advice = rig.reachesJoint(i)
                    ? "To animate with it in Blender, switch it on and delete the sampled keys of its bones. Bones can then twist differently."
                    : "Keep it off: the bone before \(rig.bones[i].name) does not point at that joint, so Blender's solver would miss the goal."
                losses.insert("\(label): IK \(item.name) is saved switched off. Bones hold the solved pose. \(advice)")
                if item.flatTurn != nil {
                    losses.insert("\(label): \(rig.bones[i].name) tilts with the goal of \(item.name). Its keys hold the finished tilt, but in Blender it no longer follows the goal.")
                }
            }
        }
    }

    // MARK: - Report

    /// Blender's preserve-volume skinning also applies bone scale.
    private mutating func reportDualQuaternions() {
        for object in doc.objects.values {
            guard let skin = object.kind.meshData?.skinBinding, skin.useDualQuaternion,
                  let rig = armatures.first(where: { $0.skeleton.id == skin.skeletonID }) else { continue }
            let skeleton = doc.skeletons[skin.skeletonID] ?? rig.skeleton
            let posed = rig.bones.indices.contains { simd_distance(rig.channel($0,rig.rest($0,skeleton)).scale,SIMD3(repeating:1)) > 1e-5 }
            let keyed = motions.first?.channels[.rig(skin.skeletonID)]?.contains { $0.path.hasSuffix(".scale") } == true
            let pinned = rig.skeleton.rigAuthoring?.constraints.contains { [.scale,.transform].contains($0.channel) && $0.influence > 0 } == true
            let size = (try? Transform.decompose(matrix:doc.staticWorld(object.id)))?.scale ?? SIMD3(repeating:1)
            if size.max()-size.min() > 1e-5*size.max() {
                losses.insert("Object \(object.name): dual quaternion skinning on a non-uniformly scaled object deforms differently in Blender. Apply the scale first to match.")
            }
            if posed || keyed || pinned {
                losses.insert("Object \(object.name): dual quaternion skinning ignores bone scale in MacPoly but not in Blender. Deformation near scaled bones differs.")
            }
        }
    }

    private mutating func report(_ source: DocumentSnapshot, _ forced: [BlendMotionOwner:String]) {
        for (owner,reason) in forced {
            let title: String
            switch owner {
            case .object(let id): title = "Object \(source.objects[id]?.name ?? "")"
            case .rig(let id): title = "Armature \(source.skeletons[id]?.name ?? "")"
            case .lamp(let id): title = "Energy on \(source.objects[id]?.name ?? "")"
            case .lens(let id): title = "Lens on \(source.objects[id]?.name ?? "")"
            case .shapes(let id): title = "Shape keys on \(source.objects[id]?.name ?? "")"
            }
            let detail = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
            losses.insert(motions.isEmpty ? "\(title): the evaluated pose replaces \(detail)."
                                          : "\(title): motion is sampled at every frame (\(detail)).")
            if case .object(let id) = owner {
                for item in source.objects[id]?.constraints ?? [] where item.enabled {
                    losses.insert("Object \(source.objects[id]?.name ?? ""): constraint \(item.name) is part of the sampled motion and is not saved as a constraint.")
                }
            }
        }
        for motion in motions {
            losses.formUnion(motion.losses)
            let clip = motion.clip
            if clip.terminalKeyFrame != nil { losses.insert("Clip \(clip.name): the loop end frame stays in MacPoly.") }
            if let rate = clip.action?.frameRate, abs(rate.value-Double(clip.fps)) > 1e-9 {
                losses.insert("Clip \(clip.name) plays at \(clip.fps) fps in Blender, not \(rate.value) fps.")
            }
            if let action = clip.action {
                losses.insert("Clip \(clip.name): \(action.holdsOnlyMarkers ? "markers" : "action layers and markers") stay in MacPoly.")
                if !editableMotion && action.layers.contains(where: { !$0.strips.isEmpty }) {
                    let empty = motion.isEmpty ? " No action is written for this clip." : ""
                    losses.insert("Keep Poses samples \(clip.name) at whole frames. Motion between frames, including subframe keys, can be lost.\(empty)")
                }
            }
            if !source.cameraCuts(clipID: clip.id).isEmpty {
                losses.insert("Clip \(clip.name): camera changes at markers stay in MacPoly. Blender keeps one camera for the whole clip.")
            }
        }
        if source.propertyAnimation?.custom.isEmpty == false { losses.insert("Custom animation properties stay in MacPoly.") }
        if let first = motions.first?.clip {
            for motion in motions.dropFirst() where !motion.isEmpty && stack?.addresses[motion.clip.id] == nil {
                let rate = motion.clip.fps == first.fps ? "" : " It was authored at \(motion.clip.fps) fps, but the scene plays at \(first.fps) fps."
                losses.insert("Clip \(motion.clip.name) is saved as separate unassigned actions. MacPoly reads only the active clip \(first.name) back.\(rate)")
            }
        }
    }
}

extension BlendArmature {
    /// Blender's solver moves the tail of the parent bone to the goal. That is
    /// the joint itself only when the parent points at it.
    func reachesJoint(_ i: Int) -> Bool {
        guard let parent = bones[i].parent else { return false }
        let m = bones[parent].rest, head = bones[i].rest[3], length = bones[parent].length
        let tail = SIMD3(m[3].x,m[3].y,m[3].z)+length*SIMD3(m[1].x,m[1].y,m[1].z)
        return simd_distance(tail,SIMD3(head.x,head.y,head.z)) <= 1e-4*max(length,1e-6)
    }

    /// Blender measures the pole angle about the goal direction, from the X axis
    /// of the posed root bone. This angle keeps the bend of a solved pose.
    func poleAngle(tip: Int, chain: Int, goal: SIMD3<Double>, pole: SIMD3<Double>,
                   pose: [JointID:simd_double4x4]) -> Double {
        var root = tip
        for _ in 0..<chain { root = bones[root].parent ?? root }
        guard let m = pose[bones[root].id] else { return 0 }
        let head = SIMD3(m[3].x,m[3].y,m[3].z)
        let normal = simd_cross(goal-head,pole-head)
        guard simd_length(normal) > 1e-9 else { return 0 }
        let n = simd_normalize(normal), side = simd_cross(n,goal-head)
        let x = simd_normalize(SIMD3(m[0].x,m[0].y,m[0].z)), z = simd_normalize(SIMD3(m[2].x,m[2].y,m[2].z))
        let angle = atan2(-simd_dot(x,n),simd_dot(z,n))
        let flipped = simd_dot(x*cos(angle)+z*sin(angle),side) < 0
        return flipped ? angle-copysign(.pi,angle) : angle
    }
}
