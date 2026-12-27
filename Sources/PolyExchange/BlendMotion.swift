import simd
import Foundation
import PolyCore

struct BlendCurve {
    struct Key {
        let frame: Double
        let value: Double
        var mode: InterpolationMode
        var left: SIMD2<Double>
        var right: SIMD2<Double>

        init(_ frame: Double, _ value: Double, _ mode: InterpolationMode) {
            self.frame = frame
            self.value = value
            self.mode = mode
            left = [frame-1,value]
            right = [frame+1,value]
        }
    }

    func checkPower(factor:Double) throws {
        for (index,key) in keys.enumerated() {
            try BlendLimits.check((0...1e12).contains(key.value * factor), "Use nonnegative light power up to 10¹².")
            if index > 0 && keys[index-1].mode == .cubicHermite {
                try BlendLimits.check((0...1e12).contains(keys[index-1].right.y * factor) &&
                                      (0...1e12).contains(key.left.y * factor), "Keep light power handles in range.")
            }
        }
    }

    func checkLens(factor:Double) throws {
        func valid(_ value:Double) -> Bool { (0.1...1e7).contains(value * factor) && value * factor > 0.1 }
        for (index,key) in keys.enumerated() {
            try BlendLimits.check(valid(key.value),"Invalid focal length.")
            if index > 0 && keys[index-1].mode == .cubicHermite {
                try BlendLimits.check(valid(keys[index-1].right.y) && valid(key.left.y),
                                      "Keep lens handles above the minimum focal length.")
            }
        }
    }

    let path: String
    let axis: Int
    var keys: [Key]
    /// Original quaternion component replaced by a fractional NLA cutoff.
    var clippedEndpoint: Double?
    private var isScale: Bool { path == "scale" || path.hasSuffix(".scale") }

    init(path: String, axis: Int, keys: [Key] = []) {
        self.path = path
        self.axis = axis
        self.keys = keys
    }

    func validate() throws {
        try BlendLimits.check((1...100_000).contains(keys.count),"Invalid Blender key count.")
        for (i,key) in keys.enumerated() {
            try BlendLimits.check(abs(key.frame) <= 1_048_574 && abs(key.value) <= 1e7 &&
                abs(key.left).max() <= 1e7 && abs(key.right).max() <= 1e7,"Invalid or extreme Blender key.")
            if isScale {
                try BlendLimits.check(key.value > 1e-5,"Use positive animated scale.")
            }
            guard i > 0 else { continue }
            let prev = keys[i-1]
            let distance = Float(key.frame) - Float(prev.frame)
            let error = max(abs(Double(Float(key.frame))-key.frame),abs(Double(Float(prev.frame))-prev.frame))
            try BlendLimits.check(distance >= 0.001 && error <= Double(distance)*0.0001,
                "Key times collide or lose precision in Blender. Increase key spacing or move the clip closer to zero.")
            if prev.mode == .cubicHermite {
                try BlendLimits.check(Float(prev.frame) < Float(prev.right.x) && prev.right.x <= key.frame &&
                                      key.left.x >= prev.frame && Float(key.left.x) < Float(key.frame),
                    "Use Bézier handles within the adjacent key interval.")
                if isScale {
                    try BlendLimits.check(min(key.left.y,prev.right.y) > 1e-5,"Use positive animated scale handles.")
                }
            }
        }
    }
}

/// The datablock that carries an animation. Shape weights live on the mesh's
/// Key block and joint motion lives on the armature object.
enum BlendMotionOwner: Hashable {
    case object(ObjectID), rig(SkeletonID), shapes(ObjectID), lens(ObjectID), lamp(ObjectID)

    init(_ target: TrackTarget) {
        switch target {
        case .objectTranslation(let id), .objectRotation(let id), .objectScale(let id): self = .object(id)
        case .jointTranslation(let id,_), .jointRotation(let id,_), .jointScale(let id,_): self = .rig(id)
        case .shapeKeyWeight(let id,_): self = .shapes(id)
        case .cameraFocalLength(let id): self = .lens(id)
        case .lightIntensity(let id): self = .lamp(id)
        }
    }

    init?(_ path: AnimatedPath) {
        switch path.channel {
        case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ, .constraintInfluence:
            self = .object(ObjectID(rawValue:path.owner))
        case .jointX, .jointY, .jointZ, .jointAngle: self = .rig(SkeletonID(rawValue:path.owner))
        case .shapeWeight: self = .shapes(ObjectID(rawValue:path.owner))
        case .lightIntensity: self = .lamp(ObjectID(rawValue:path.owner))
        case .cameraFocalLength: self = .lens(ObjectID(rawValue:path.owner))
        default: return nil
        }
    }
}

/// F-curves for one clip. Editable keys transfer where Blender interpolates
/// the same way. Owners in `needs` have to be sampled from the evaluator.
struct BlendMotion {
    static let keyLimit = 1_000_000, curveLimit = 16_384

    private(set) var clip: AnimationClip
    private(set) var channels = [BlendMotionOwner:[BlendCurve]]()
    private(set) var needs = [BlendMotionOwner:String]()
    private(set) var losses = Set<String>()
    private var doc: DocumentSnapshot
    private var armatures: [SkeletonID:BlendArmature]
    private var total = 0
    private var curves = 0
    var isEmpty: Bool { total == 0 }

    var notes: [String] {
        ["\(channels.count) editable actions, \(curves) F-curves and \(total) keys. " +
         "Frames \(clip.startFrame)–\(clip.endFrame) at \(clip.fps) fps. Linear quaternion arcs split at two degrees."]
    }

    private static func stripOwner(_ path: AnimatedPath) -> BlendMotionOwner? {
        // Face sliders are baked into the mesh's shape weights.
        if path.channel == .faceControlX || path.channel == .faceControlY {
            return .shapes(ObjectID(rawValue:path.owner))
        }
        return BlendMotionOwner(path)
    }

    // Scalar driver inputs can also read a component of an ordinary track.
    private static func inputTrack(_ path: AnimatedPath) -> TrackTarget? {
        let id = ObjectID(rawValue:path.owner)
        switch path.channel {
        case .locationX, .locationY, .locationZ: return .objectTranslation(id)
        case .scaleX, .scaleY, .scaleZ: return .objectScale(id)
        case .lightIntensity: return .lightIntensity(id)
        case .cameraFocalLength: return .cameraFocalLength(id)
        case .shapeWeight: return path.element.map { .shapeKeyWeight(id,ShapeKeyID(rawValue:$0)) }
        case .jointX, .jointY, .jointZ, .jointAngle:
            guard let element = path.element else { return nil }
            let rig = SkeletonID(rawValue:path.owner), joint = JointID(rawValue:element)
            return path.channel == .jointAngle ? .jointRotation(rig,joint) : .jointTranslation(rig,joint)
        default: return nil
        }
    }

    // Preflight collects the reason. BlendSave.write adds the error category.
    private struct StripRefusal: LocalizedError {
        let errorDescription: String?
    }

    /// Tracks in referenced actions can move owners with no channels on the
    /// composition itself. Resolve slots before deciding which owners to sample.
    static func stripOwners(_ clip: AnimationClip, in doc: DocumentSnapshot, active: AnimationClip,
                            losses: inout Set<String>) throws -> Set<BlendMotionOwner> {
        guard let layers = clip.action?.layers, !layers.isEmpty else { return [] }
        // actionTargets includes muted controls and omits scalar curves.
        // Visit each source and slot once, when it actually contributes.
        struct Source: Hashable { let clip: ClipID; let slot: ActionSlot? }
        var pending = Set(layers.lazy.flatMap(\.strips).map { Source(clip:$0.clipID,slot:$0.slot) })
        guard !pending.isEmpty else { return [] }
        let direct = try BlendMotion(doc,clip:clip)
        let curves = Dictionary(grouping:doc.propertyAnimation?.curves ?? [],by:\.clipID)
        var tracks = Set<TrackTarget>(), properties = Set<AnimatedPath>()
        for frame in try BlendSamples.frameRange(clip) {
            if pending.isEmpty { break }
            try Task.checkCancellation()
            for sample in clip.actionSamples(at:clip.tick(atFrame:frame)) {
                guard pending.remove(Source(clip:sample.clipID,slot:sample.slot)) != nil else { continue }
                for track in doc.clips[sample.clipID]?.tracks ?? [] where !track.keyframes.isEmpty {
                    if let slot = sample.slot {
                        if let target = slot.remap(track.target) { tracks.insert(target) }
                    } else { tracks.insert(track.target) }
                }
                // Scalar curves live outside the clip. Match PropertyDriverEvaluator's slot filtering.
                for curve in curves[sample.clipID] ?? [] {
                    var path = curve.target
                    if let slot = sample.slot {
                        guard path.channel.isObjectProperty, path.owner == slot.source.rawValue else { continue }
                        path = AnimatedPath(slot.target.rawValue,path.channel,element:path.element,key:path.key)
                    }
                    properties.insert(path)
                }
            }
        }
        var bakedInputs = Set<AnimatedPath>(), unsupported = Set<AnimatedPath>()
        var check = Set<AnimatedPath>()
        if let animation = doc.propertyAnimation, !animation.drivers.isEmpty {
            let steps = try animation.plan(in:doc)
            // Follow the contributing channels in evaluation order. One input
            // may drive several scene properties, each of which must survive.
            var affected = properties
            for step in steps {
                let readsStrip = step.driver.variables.values.contains {
                    affected.contains($0) || inputTrack($0).map(tracks.contains) == true
                }
                let output = step.driver.target
                if readsStrip { affected.insert(output) }
                guard output.channel != .custom, stripOwner(output) == nil else { continue }
                if readsStrip { unsupported.insert(output) }
                // Drivers are shared by all actions and still run with muted
                // inputs. Check their active result even for a constant offset.
                if readsStrip || active.id == clip.id { check.insert(output) }
            }
            // Work back from sampled outputs to find custom controls whose
            // effect is baked, even through intermediate drivers.
            for step in steps.reversed() {
                let output = step.driver.target
                if stripOwner(output) != nil || bakedInputs.contains(output) {
                    bakedInputs.formUnion(step.driver.variables.values)
                }
            }
        }
        var owners = Set(tracks.map(BlendMotionOwner.init))
        for path in properties {
            if let owner = stripOwner(path) {
                owners.insert(owner)
            } else if path.channel == .custom {
                let detail = bakedInputs.contains(path) ? " Its supported driver results are sampled." : ""
                losses.insert("Clip \(clip.name): custom control \(doc.curveName(.property(path))) stays in MacPoly.\(detail)")
            } else {
                unsupported.insert(path)
            }
        }
        func label(_ path: AnimatedPath) -> String {
            "\(doc.curveName(.property(path))) (\(path.channel.rawValue))"
        }
        if active.id == clip.id { check.formUnion(unsupported) }
        if let frame = try BlendSamples.firstUnrepresentedFrame(active,paths:check,in:doc) {
            let channels = check.map(label).sorted().joined(separator:", ")
            throw StripRefusal(errorDescription:
                "Keep Poses cannot save \(channels) from layered clip \(clip.name). " +
                "Active clip \(active.name) differs from the stored values at frame \(frame).")
        }
        for path in unsupported {
            let detail = switch (active.id == clip.id,path.channel) {
            case (false,_): ""
            case (true,.cameraSensorWidth), (true,.cameraSensorHeight):
                " Blender adjusts the focal length for a 36 mm wide sensor. The original sensor dimensions stay in MacPoly."
            case (true,.cameraShiftX), (true,.cameraShiftY):
                " The file uses zero shift for every action."
            case (true,_) where BlendSamples.storesMaterialFloat(path,in:doc):
                " Every whole frame matches the stored 32-bit value."
            default:
                " The stored value matches every whole frame."
            }
            losses.insert("Clip \(clip.name): Keep Poses omits the animation of \(label(path)).\(detail)")
        }
        // Direct tracks, properties and drivers use the ordinary projection
        // rules, including baking animated constraint influences.
        owners.subtract(direct.needs.keys)
        return owners
    }

    init(_ doc: DocumentSnapshot, clip c: AnimationClip, armatures: [SkeletonID:BlendArmature] = [:],
         samples: BlendSamples? = nil) throws {
        guard (0...1_048_574).contains(c.startFrame), (c.startFrame...1_048_574).contains(c.endFrame),
              (1...120).contains(c.fps), c.tracks.count <= 65_536 else {
            throw ExchangeError.unsupportedFeature("Use integer rates of 1–120 fps and frames 0–1048574 in clip \(c.name).")
        }
        clip = c
        self.doc = doc
        self.armatures = armatures
        var tracks = [BlendMotionOwner:[AnimationTrack]](), properties = [BlendMotionOwner:[PropertyCurve]]()
        var order = [BlendMotionOwner]()
        var known = Set<BlendMotionOwner>()
        func note(_ owner: BlendMotionOwner) { if known.insert(owner).inserted { order.append(owner) } }
        for track in c.tracks {
            let owner = BlendMotionOwner(track.target)
            tracks[owner,default:[]].append(track)
            note(owner)
        }
        let animation = doc.propertyAnimation
        for curve in animation?.curves ?? [] where curve.clipID == c.id {
            guard let owner = BlendMotionOwner(curve.target) else {
                losses.insert("Clip \(c.name): animated \(curve.target.channel.rawValue) values for \(doc.curveName(.property(curve.target))) stay in MacPoly.")
                continue
            }
            properties[owner,default:[]].append(curve)
            note(owner)
        }
        var driven = Set<BlendMotionOwner>()
        for driver in animation?.drivers ?? [] {
            if let owner = BlendMotionOwner(driver.target) { driven.insert(owner); note(owner) } else {
                losses.insert("Drivers on \(doc.curveName(.property(driver.target))) (\(driver.target.channel.rawValue)) stay in MacPoly.")
            }
        }
        // A constraint or solver can move owners that have no keys.
        for owner in samples?.owners ?? [] { note(owner) }
        for owner in order {
            if let samples, samples.owners.contains(owner) {
                try sampled(owner,samples)
                continue
            }
            if let action = c.action, !action.holdsOnlyMarkers { needs[owner] = "layered actions"; continue }
            if driven.contains(owner) { needs[owner] = "drivers"; continue }
            var trial = self
            do {
                try trial.editable(owner,tracks[owner] ?? [],properties[owner] ?? [])
                self = trial
            } catch { needs[owner] = error.localizedDescription }
        }
    }

    // MARK: - Editable keys

    private mutating func editable(_ owner: BlendMotionOwner, _ tracks: [AnimationTrack], _ properties: [PropertyCurve]) throws {
        for track in tracks {
            guard track.extrapolation == .constant, (1...100_000).contains(track.keyframes.count) else {
                throw ExchangeError.unsupportedFeature("cycled or empty tracks")
            }
            try add(owner,track)
        }
        for curve in properties {
            guard curve.extrapolation == .constant, curve.channel?.modifiers.isEmpty != false else {
                throw ExchangeError.unsupportedFeature("curve modifiers or cycles")
            }
            let handles = curve.channel?.handles ?? []
            switch (owner,curve.target.channel) {
            case (.object(let id),.constraintInfluence):
                guard let item = doc.objects[id]?.constraints.first(where: { $0.id == curve.target.element }) else {
                    losses.insert("Clip \(clip.name): an influence curve on \(doc.objects[id]?.name ?? "a missing object") has no constraint and is not saved.")
                    continue
                }
                try scalar(curve.keys,owner:owner,path:"constraints[\(BlendAxes.quoted(item.name))].influence",axis:0,handles:handles)
            case (.object(let id),let channel):
                guard let object = doc.objects[id] else { throw ExchangeError.invalidInput("a missing object") }
                let scale = [AnimatedChannel.scaleX,.scaleY,.scaleZ].contains(channel)
                try spatial(curve.keys,object,scale:scale,component:channel.component,vector:false,handles:handles)
            case (.lamp(let id),_):
                try power(curve.keys,id,handles)
            case (.lens(let id),_):
                try lens(curve.keys,id,handles)
            case (.shapes(let id),_):
                try shape(curve.keys,id,ShapeKeyID(rawValue:curve.target.element ?? id.rawValue),handles)
            case (.rig,_): throw ExchangeError.unsupportedFeature("joint property curves")
            }
        }
        if case .object(let id) = owner {
            try BlendLimits.check((doc.objects[id]?.transform.scale.min() ?? 0) > 1e-5,"zero or negative scale")
        }
    }

    private mutating func add(_ owner: BlendMotionOwner, _ track: AnimationTrack, split: Bool = true) throws {
        switch track.target {
        case .objectRotation(let id), .objectScale(let id), .objectTranslation(let id):
            guard let object = doc.objects[id] else { throw ExchangeError.invalidInput("a missing object") }
            if track.target == .objectRotation(id) {
                let optical = object.isOptical
                try rotations(track.keyframes,owner:owner,path:"rotation_quaternion",split:split) {
                    optical ? Quatd(axis:[1,0,0],angleRadians:.pi/2)*$0 : Quatd(x:$0.x,y:-$0.z,z:$0.y,w:$0.w)
                }
                return
            }
            for i in 0..<3 {
                try spatial(track.keyframes,object,scale:track.target == .objectScale(id),component:i,vector:true)
            }
        case .jointTranslation(let id,let joint), .jointRotation(let id,let joint), .jointScale(let id,let joint):
            guard let rig = armatures[id], let i = rig.index(joint) else { throw ExchangeError.invalidInput("a missing joint") }
            let prefix = "pose.bones[\(BlendAxes.quoted(rig.bones[i].name))]."
            if case .jointRotation = track.target {
                try rotations(track.keyframes,owner:owner,path:prefix+"rotation_quaternion") { rig.rotation(i,$0) }
                return
            }
            if case .jointScale = track.target {
                let size = rig.channel(i,.init(scale:SIMD3(repeating:1))).scale
                func scaled(_ v: [Double]?) -> [Double]? { v.map { zip($0,[size.x,size.y,size.z]).map(*) } }
                let keys = try track.keyframes.map { key -> Keyframe in
                    guard case .vec3(let v) = key.value else { throw ExchangeError.invalidInput("Incorrect joint key type.") }
                    return .init(tick:key.tick,value:.vec3(v*size),interpolation:key.interpolation,
                                 inTangent:scaled(key.inTangent),outTangent:scaled(key.outTangent))
                }
                for axis in 0..<3 { try scalar(keys,owner:owner,path:prefix+"scale",axis:axis,component:axis) }
                return
            }
            // A connected head ignores translation in both applications.
            if rig.skeleton.rigAuthoring?.connectedJoints?.contains(joint) == true, !rig.skeleton.headsMovedByRelations.contains(joint) { return }
            let local = rig.rest(i,rig.skeleton)
            let keys = try track.keyframes.map { key -> Keyframe in
                guard case .vec3(let p) = key.value else { throw ExchangeError.invalidInput("Incorrect joint key type.") }
                func slope(_ v: [Double]?) throws -> [Double]? {
                    guard let v else { return nil }
                    try BlendLimits.check(v.count == 3,"Invalid tangent size.")
                    let t = rig.tangent(i,[v[0],v[1],v[2]])
                    return [t.x,t.y,t.z]
                }
                let value = rig.channel(i,.init(translation:p,rotation:local.rotation,scale:local.scale)).translation
                return try .init(tick:key.tick,value:.vec3(value),interpolation:key.interpolation,
                                 inTangent:slope(key.inTangent),outTangent:slope(key.outTangent))
            }
            for axis in 0..<3 { try scalar(keys,owner:owner,path:prefix+"location",axis:axis,component:axis) }
        case .shapeKeyWeight(let id,let key): try shape(track.keyframes,id,key,[])
        case .cameraFocalLength(let id): try lens(track.keyframes,id,[])
        case .lightIntensity(let id): try power(track.keyframes,id,[])
        }
    }

    private mutating func power(_ keys:[Keyframe], _ id:ObjectID, _ handles:[ActionHandle]) throws {
        guard let lamp = doc.objects[id]?.kind.lightData else { throw ExchangeError.invalidInput("Missing light.") }
        // Match the static writer's fixed exposure and HDR color normalization.
        let factor = lamp.shaping.gain * max(1, lamp.effectiveColor.max())
        try scalar(keys,owner:.lamp(id),path:"energy",axis:0,sign:factor,handles:handles)
    }

    private mutating func lens(_ keys:[Keyframe], _ id:ObjectID, _ handles:[ActionHandle]) throws {
        guard let camera = doc.objects[id]?.kind.cameraData, case .perspective = camera.projection else {
            throw ExchangeError.unsupportedFeature("Lens keys require a perspective camera.")
        }
        let factor = camera.optics.fullFrameFocalLengthMM(1,aspectRatio:doc.renderSettings.aspectRatio)
        try scalar(keys,owner:.lens(id),path:"lens",axis:0,sign:factor,handles:handles)
    }

    private mutating func shape(_ keys: [Keyframe], _ id: ObjectID, _ key: ShapeKeyID, _ handles: [ActionHandle]) throws {
        guard let name = doc.objects[id]?.kind.meshData?.shapeKeys.first(where: { $0.id == key })?.name else {
            throw ExchangeError.invalidInput("a missing shape key")
        }
        try scalar(keys,owner:.shapes(id),path:"key_blocks[\(BlendAxes.quoted(name))].value",axis:0,handles:handles)
    }

    // MARK: - Sampled keys

    /// Sample every frame. Channels that never leave their static value stay
    /// unkeyed, so sampled armatures remain readable.
    private mutating func sampled(_ owner: BlendMotionOwner, _ samples: BlendSamples) throws {
        func keys(_ values: [KeyframeValue]) -> [Keyframe] {
            zip(samples.frames,values).map { .init(tick:TimeClock.frameToTicks(frame:$0,fps:clip.fps),value:$1) }
        }
        // On linear light and lens ramps a float key at every frame rounds
        // values that interpolation between the endpoints can recover exactly.
        func opticalKeys(_ values: [Double]) -> [Keyframe] {
            guard clip.action?.layers.isEmpty == false else { return keys(values.map { .scalar($0) }) }
            var anchor = 0
            return values.indices.compactMap { i in
                if i > anchor, i+1 < values.count {
                    // Samples are consecutive. Allow only the rounding from
                    // evaluating the same straight line in double precision.
                    let next = values[i+1]
                    let interpolated = next + (values[anchor]-next)/Double(i+1-anchor)
                    if abs(values[i]-interpolated) <= 2*values[i].ulp { return nil }
                }
                anchor = i
                return Keyframe(tick:TimeClock.frameToTicks(frame:samples.frames[i],fps:clip.fps),
                                value:.scalar(values[i]),interpolation:.linear)
            }
        }
        func moves(_ values: [Transform], _ rest: Transform) -> (t: Bool, r: Bool, s: Bool) {
            (values.contains { simd_distance($0.translation,rest.translation) > 1e-9 },
             values.contains { $0.rotation.angularDistanceRadians(to:rest.rotation) > 1e-7 },
             values.contains { simd_distance($0.scale,rest.scale) > 1e-9 })
        }
        switch owner {
        case .object(let id):
            guard let object = doc.objects[id], let values = samples.objects[id] else { return }
            let active = moves(values,object.transform)
            // Blender's action reader rule, as for editable keys.
            try BlendLimits.check(!(active.t || active.r || active.s) || object.transform.scale.min() > 1e-5,
                                  "Object \(object.name) has zero or negative scale. Apply it before saving its motion.")
            if active.t { try add(owner,.init(target:.objectTranslation(id),keyframes:keys(values.map { .vec3($0.translation) }))) }
            if active.r { try add(owner,.init(target:.objectRotation(id),keyframes:keys(values.map { .quat($0.rotation) })),split:false) }
            if active.s { try add(owner,.init(target:.objectScale(id),keyframes:keys(values.map { .vec3($0.scale) }))) }
            for item in object.constraints {
                let path = AnimatedPath(id.rawValue,.constraintInfluence,element:item.id)
                guard let weights = samples.influences[path] else { continue }
                try scalar(keys(weights.map { .scalar($0) }),owner:owner,
                           path:"constraints[\(BlendAxes.quoted(item.name))].influence",axis:0)
            }
        case .rig(let id):
            guard let rig = armatures[id], let skeleton = doc.skeletons[id], let poses = samples.rigs[id] else { return }
            for i in rig.bones.indices {
                let values = poses.map { rig.channel(i,$0[i]) }
                let active = moves(values,rig.channel(i,rig.rest(i,skeleton)))
                let prefix = "pose.bones[\(BlendAxes.quoted(rig.bones[i].name))]."
                if active.t && !rig.bones[i].connected {
                    let lane = keys(values.map { .vec3($0.translation) })
                    for axis in 0..<3 { try scalar(lane,owner:owner,path:prefix+"location",axis:axis,component:axis) }
                }
                if active.r { try rotations(keys(values.map { .quat($0.rotation) }),owner:owner,path:prefix+"rotation_quaternion",split:false) { $0 } }
                if active.s {
                    let lane = keys(values.map { .vec3($0.scale) })
                    for axis in 0..<3 { try scalar(lane,owner:owner,path:prefix+"scale",axis:axis,component:axis) }
                }
            }
        case .lamp(let id):
            guard let values = samples.powers[id] else { throw ExchangeError.invalidInput("Missing sampled power.") }
            try power(opticalKeys(values),id,[])
        case .lens(let id):
            guard let values = samples.lenses[id] else { throw ExchangeError.invalidInput("Missing sampled lens.") }
            try lens(opticalKeys(values),id,[])
        case .shapes(let id):
            guard let shapes = doc.objects[id]?.kind.meshData?.shapeKeys, let weights = samples.shapes[id] else { return }
            for (i,key) in shapes.enumerated() where weights.contains(where: { abs($0[i]-key.weight) > 1e-9 }) {
                try shape(keys(weights.map { .scalar($0[i]) }),id,key.id,[])
            }
        }
    }

    // MARK: - Curves

    private mutating func append(_ curve: BlendCurve, _ owner: BlendMotionOwner) throws {
        total += curve.keys.count
        curves += 1
        try BlendLimits.check(total <= Self.keyLimit && curves <= Self.curveLimit &&
            channels[owner]?.contains(where:{ $0.path == curve.path && $0.axis == curve.axis }) != true,
            "Keep distinct animation channels within 16,384 curves and one million exported keys.")
        try curve.validate()
        if case .lamp = owner { try curve.checkPower(factor:1) }
        if case .lens = owner { try curve.checkLens(factor:1) }
        channels[owner,default:[]].append(curve)
    }

    private func frame(_ key: Keyframe) -> Double {
        TimeClock.ticksToFrame(key.tick,fps:clip.fps)
    }

    /// Object location and scale swap Y and Z. Cameras and lamps keep scale axes.
    private mutating func spatial(_ keys: [Keyframe], _ object: SceneObject, scale: Bool, component: Int,
                                  vector: Bool, handles: [ActionHandle] = []) throws {
        let axis = scale && object.isOptical ? component : [0,2,1][component]
        try scalar(keys,owner:.object(object.id),path:scale ? "scale" : "location",axis:axis,
                   component:vector ? component : nil,sign:!scale && axis == 1 ? -1 : 1,handles:handles)
    }

    private mutating func scalar(_ keys: [Keyframe], owner: BlendMotionOwner, path: String, axis: Int,
                                 component: Int? = nil, sign: Double = 1, handles: [ActionHandle] = []) throws {
        var curve = BlendCurve(path:path,axis:axis)
        var weights = [KeyID:ActionHandle]()
        for h in handles { weights[h.keyID] = h }
        for (i,k) in keys.enumerated() {
            let v: Double
            switch (k.value,component) {
            case (.scalar(let s),nil): v = s
            case (.vec3(let p),let c?): v = p[c]
            default: throw ExchangeError.invalidInput("Incorrect transform key type.")
            }
            func slope(_ a:[Double]?) throws -> Double {
                guard let a else { return 0 }
                try BlendLimits.check(a.count == (component == nil ? 1 : 3),"Invalid tangent size.")
                return sign*a[component ?? 0]/Double(clip.fps)
            }
            var key = BlendCurve.Key(frame(k),v*sign,k.interpolation)
            let incoming = i == 0 ? 1 : (key.frame-frame(keys[i-1]))*(weights[k.id]?.incoming ?? 1/3)
            let outgoing = i+1 == keys.count ? 1 : (frame(keys[i+1])-key.frame)*(weights[k.id]?.outgoing ?? 1/3)
            key.left = try [key.frame-incoming,key.value-slope(k.inTangent)*incoming]
            key.right = try [key.frame+outgoing,key.value+slope(k.outTangent)*outgoing]
            curve.keys.append(key)
        }
        try append(curve,owner)
    }

    private mutating func rotations(_ keys: [Keyframe], owner: BlendMotionOwner, path: String,
                                    split: Bool = true, convert: (Quatd) -> Quatd) throws {
        var lanes = (0..<4).map { BlendCurve(path:path,axis:$0) }
        var previous: Quatd?
        for (i,key) in keys.enumerated() {
            guard case .quat(let raw) = key.value, var q = raw.normalized(), key.interpolation != .cubicHermite else {
                throw ExchangeError.unsupportedFeature("eased quaternion keys")
            }
            if let previous { q = q.ensuredSignContinuity(relativeTo:previous) }
            let end = frame(key), start = i == 0 ? end : frame(keys[i-1])
            let a = previous ?? q
            // Frame samples are already dense and stay on whole frames.
            // Blender normalizes component interpolation. Bound deviation
            // from SLERP by subdividing each shortest arc, never step jumps.
            let linear = split && i > 0 && keys[i-1].interpolation == .linear
            let count = linear ? max(1,Int(ceil(a.angularDistanceDegrees(to:q)/2))) : 1
            try BlendLimits.check(total+4*(lanes[0].keys.count+count) <= Self.keyLimit,"Too many Blender quaternion keys.")
            for j in 1...count {
                let u = Double(j)/Double(count)
                let r = convert(j == count ? q : Quatd.slerp(a,q,t:u))
                let values = [r.w,r.x,r.y,r.z]
                for k in 0..<4 {
                    lanes[k].keys.append(.init(start+(end-start)*u,values[k],j == count ? key.interpolation : .linear))
                }
            }
            previous = q
        }
        for lane in lanes { try append(lane,owner) }
    }
}

extension SceneObject {
    var isOptical: Bool { kind.cameraData != nil || kind.lightData != nil }
}
