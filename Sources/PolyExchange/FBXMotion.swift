import Foundation
import PolyCore
import simd

/// Turns animation stacks into clips. FBX animates Euler angles and pivots; documents
/// animate quaternions, so every frame is sampled and redundant keys are removed.
extension FBXImporter {
    /// One animated value with everything the layers of a take add to it.
    struct Channel {
        enum Kind { case rotation(order: Int), scale, plain }

        struct Layer {
            /// Curves for X, Y and Z, and the value each axis has without one.
            var curves: [FBXCurve?] = [nil, nil, nil]
            var fixed: SIMD3<Double>
            var blend = Blend()

            func value(at time: Int64) -> SIMD3<Double> {
                SIMD3((0..<3).map { curves[$0]?.value(at: time, rest: fixed[$0]) ?? fixed[$0] })
            }
        }

        let kind: Kind
        /// The value without animation.
        let rest: SIMD3<Double>
        /// Lowest first.
        var layers = [Layer]()

        func value(at time: Int64) -> SIMD3<Double> {
            layers.reduce(rest) { $1.blend.mix($0, $1.value(at: time), kind, at: time) }
        }

        func holds(at time: Int64) -> Bool {
            layers.allSatisfy { $0.curves.allSatisfy { $0?.holds(at: time) ?? true } && ($0.blend.weight.curve?.holds(at: time) ?? true) }
        }

        /// Whether the value ever leaves its rest. Curves are stored in single precision, so a still value can look slightly off.
        var moves: Bool {
            guard layers.count == 1, layers[0].blend.mode == .replace else { return !layers.isEmpty }
            return (0..<3).contains { axis in
                let slack = 1e-6 * max(1, abs(rest[axis]))
                return layers[0].curves[axis]?.varies(from: rest[axis], tolerance: slack) ?? (abs(layers[0].fixed[axis] - rest[axis]) > slack)
            }
        }
    }

    /// How a layer joins the layers below it.
    struct Blend {
        enum Mode { case replace, add, mix }

        var mode = Mode.replace
        /// Turn by rotations and multiply scales, instead of adding the plain numbers.
        var composesRotation = true
        var composesScale = true
        var weight: (value: Double, curve: FBXCurve?) = (1, nil)

        init() {}

        init(_ layer: FBXDocument.Object, weight curve: FBXCurve?) {
            switch Int(layer.number("BlendMode") ?? 0) {
            case 0: mode = .add
            case 2: mode = .mix
            default: mode = .replace
            }
            composesRotation = (layer.number("RotationAccumulationMode") ?? 0) == 0
            composesScale = (layer.number("ScaleAccumulationMode") ?? 0) == 0
            weight = ((layer.number("Weight") ?? 100) / 100, curve)
        }

        /// What an axis without a value adds.
        func neutral(_ kind: Channel.Kind, below rest: SIMD3<Double>) -> SIMD3<Double> {
            guard mode == .add else { return rest }
            if case .scale = kind, composesScale { return .one }
            return .zero
        }

        func mix(_ below: SIMD3<Double>, _ value: SIMD3<Double>, _ kind: Channel.Kind, at time: Int64) -> SIMD3<Double> {
            guard mode != .replace else { return value }
            let w = max(0, min(1, weight.curve.map { $0.value(at: time, rest: weight.value * 100) / 100 } ?? weight.value))
            switch kind {
            case .rotation(let order) where composesRotation:
                let a = simd_quatd(FBXTransform.matrix(below, order: order)), b = simd_quatd(FBXTransform.matrix(value, order: order))
                let turn = mode == .add ? a * simd_slerp(simd_quatd(ix: 0, iy: 0, iz: 0, r: 1), b, w) : simd_slerp(a, b, w)
                return FBXTransform.degrees(simd_double3x3(turn), order: order)
            case .scale where composesScale:
                func power(_ v: SIMD3<Double>, _ w: Double) -> SIMD3<Double> { SIMD3((0..<3).map { copysign(pow(abs(v[$0]), w), w == 0 ? 1 : v[$0]) }) }
                return mode == .add ? below * power(value, w) : power(below, 1 - w) * power(value, w)
            default:
                return mode == .add ? below + value * w : below * (1 - w) + value * w
            }
        }
    }

    struct Channels {
        var translation: Channel?
        var rotation: Channel?
        var scale: Channel?

        /// Without the values that never change. Nil when nothing is left.
        var moving: Channels? {
            let result = Channels(translation: translation.flatMap { $0.moves ? $0 : nil }, rotation: rotation.flatMap { $0.moves ? $0 : nil },
                                  scale: scale.flatMap { $0.moves ? $0 : nil })
            return result.translation == nil && result.rotation == nil && result.scale == nil ? nil : result
        }

        func apply(to rest: FBXTransform, at time: Int64) -> FBXTransform {
            var result = rest
            if let translation { result.translation = translation.value(at: time) }
            if let rotation { result.rotation = rotation.value(at: time) }
            if let scale { result.scale = scale.value(at: time) }
            return result
        }

        func holds(at time: Int64) -> Bool {
            (translation?.holds(at: time) ?? true) && (rotation?.holds(at: time) ?? true) && (scale?.holds(at: time) ?? true)
        }
    }

    struct Motion {
        var name: String
        var start: Int64
        var stop: Int64
        /// By node.
        var channels = [Int: Channels]()
        /// Strengths by blend shape channel, in percent.
        var shapes = [Int64: Channel]()
        /// Camera and light settings by attribute.
        var settings = [Int64: [String: Channel]]()
        /// Every key inside the clip.
        var times = Set<Int64>()
    }

    // MARK: - Reading

    mutating func readMotions() throws -> [Motion] {
        let shapeNames = Set(file.all("Deformer").filter { $0.type == "BlendShapeChannel" }.map(\.name))
        var total = 0
        var result = [Motion](), curves = [Int64: FBXCurve](), ignored = Set<String>(), approximate = false
        func read(_ id: Int64) throws -> FBXCurve? {
            if let known = curves[id] { return known }
            guard let object = file.objects[id], object.kind == "AnimationCurve" else { return nil }
            let curve = try FBXCurve(object, ticksPerSecond: file.ticksPerSecond)
            total += curve.keys.count
            guard total <= 2 * FBXCurve.maximumKeys else { throw ExchangeError.invalidInput("The FBX file has too many animation keys.") }
            curves[id] = curve
            return curve
        }
        for stack in file.all("AnimationStack") {
            try Task.checkCancellation()
            var motion = Motion(name: stack.name, start: 0, stop: 0)
            for (level, layer) in file.linked(to: stack.id, kind: "AnimationLayer").enumerated() {
                if layer.number("Mute") == 1 { continue }
                if layer.number("Solo") == 1 { note("‘\(stack.name)’ has a solo layer. All of its layers that are not muted were combined.") }
                let groups = file.linked(to: layer.id, kind: "AnimationCurveNode")
                // A layer can fade in and out.
                var fade: FBXCurve?
                for group in groups where (file.parents[group.id] ?? []).contains(where: { $0.id == layer.id && $0.property == "Weight" }) {
                    for link in file.children[group.id] ?? [] where fade == nil { fade = try read(link.id).flatMap { $0.keys.isEmpty ? nil : $0 } }
                }
                if let fade { motion.times.formUnion(fade.keys.map(\.time)) }
                // The lowest layer has nothing to blend with.
                let blend = level == 0 ? Blend() : Blend(layer, weight: fade)
                for group in groups {
                    var parts = [String: FBXCurve]()
                    for link in file.children[group.id] ?? [] {
                        guard let property = link.property, let curve = try read(link.id), !curve.keys.isEmpty else { continue }
                        approximate = approximate || curve.approximate
                        parts[property] = curve
                    }
                    guard !parts.isEmpty else { continue }
                    func channel(_ known: Channel?, _ kind: Channel.Kind, _ rest: SIMD3<Double>, _ names: [String]) -> Channel {
                        var channel = known ?? Channel(kind: kind, rest: rest), part = Channel.Layer(fixed: blend.neutral(kind, below: rest), blend: blend)
                        for (axis, name) in names.enumerated() {
                            part.curves[axis] = parts[name]
                            if part.curves[axis] == nil, let value = group.number(name) { part.fixed[axis] = value }
                        }
                        channel.layers.append(part)
                        return channel
                    }
                    let axes = ["d|X", "d|Y", "d|Z"]
                    for link in file.parents[group.id] ?? [] {
                        guard let property = link.property, let target = file.objects[link.id], target.id != layer.id else { continue }
                        let known: Bool
                        if let node = nodeIndex[target.id], ["Lcl Translation", "Lcl Rotation", "Lcl Scaling"].contains(property) {
                            known = true
                            let rest = nodes[node].rest
                            var channels = motion.channels[node] ?? .init()
                            switch property {
                            case "Lcl Translation": channels.translation = channel(channels.translation, .plain, rest.translation, axes)
                            case "Lcl Rotation": channels.rotation = channel(channels.rotation, .rotation(order: rest.order), rest.rotation, axes)
                            default: channels.scale = channel(channels.scale, .scale, rest.scale, axes)
                            }
                            motion.channels[node] = channels
                        } else if target.type == "BlendShapeChannel", property == "DeformPercent" {
                            known = true
                            let rest = SIMD3(target.number("DeformPercent") ?? 0, 0, 0)
                            motion.shapes[target.id] = channel(motion.shapes[target.id], .plain, rest, [parts["d|DeformPercent"] == nil ? parts.keys.min()! : "d|DeformPercent"])
                        } else if target.kind == "NodeAttribute", Self.animatedSettings.contains(property) {
                            known = true
                            let rest = SIMD3(target.number(property) ?? 0, 0, 0)
                            motion.settings[target.id, default: [:]][property] = channel(motion.settings[target.id]?[property], .plain, rest, [parts["d|" + property] == nil ? parts.keys.min()! : "d|" + property])
                        } else {
                            // Blender repeats each shape key as a property of the mesh.
                            known = target.kind == "Geometry" && shapeNames.contains(property)
                        }
                        if !known, parts.values.contains(where: { $0.varies(from: $0.keys[0].value, tolerance: 1e-9) }) { ignored.insert(property) }
                    }
                    for curve in parts.values { motion.times.formUnion(curve.keys.map(\.time)) }
                }
            }
            for (node, channels) in motion.channels { motion.channels[node] = channels.moving }
            func time(_ key: String) -> Int64? { stack.property(key)?.first?.integer }
            let span = file.takes[stack.name]
            motion.start = time("LocalStart") ?? span?.lowerBound ?? 0
            motion.stop = time("LocalStop") ?? span?.upperBound ?? 0
            if motion.stop <= motion.start, let first = motion.times.min(), let last = motion.times.max() { (motion.start, motion.stop) = (first, last) }
            motion.times = motion.times.filter { $0 >= motion.start && $0 <= motion.stop }
            result.append(motion)
        }
        if !ignored.isEmpty { note("Animation of \(ignored.sorted().joined(separator: ", ")) was left out.") }
        if approximate { note("Some curves use automatic tangents. Their shape between keys may differ slightly from the original program.") }
        return result
    }

    // MARK: - Clips

    mutating func addClip(_ motion: Motion) throws {
        if let requested = file.frameRate, requested > Double(TimeClock.maxFPS) || requested < 1 { note("The file runs at \(requested) frames per second. Its clips now use 30, at the same speed.") }
        var made = try MotionClip(name: motion.name, rate: MotionClip.rate(file.frameRate), start: Double(motion.start), stop: Double(motion.stop),
                                  perSecond: file.ticksPerSecond, keys: Set(motion.times.map(Double.init)))
        let samples = made.samples.map { Int64($0.time.rounded()) }

        // What needs a track, and which file nodes that depends on.
        var above = Set<Int>()
        for index in nodes.indices where motion.channels[index] != nil || nodes[index].parent.map(above.contains) == true { above.insert(index) }
        let objects = nodes.indices.filter { i in
            guard objectIDs[i] != nil, follows(i) else { return false }
            return motion.channels[i] != nil || nodes[i].rest.inheritance != 1 && above.contains(i)
        }
        let joints = nodes.indices.filter { armatureOf[$0] != nil && above.contains($0) }
        let shapes = motion.shapes.filter { shapeTargets[$0.key] != nil }.sorted { $0.key < $1.key }
        guard samples.count * (objects.count + joints.count + shapes.count + motion.settings.count) <= MotionClip.maximumSamples else {
            throw ExchangeError.invalidInput("‘\(motion.name)’ has too much animation to open. Import the file without animation, or export a shorter part.")
        }
        var needed = Set<Int>()
        for start in joints + objects.filter({ nodes[$0].rest.inheritance != 1 }) {
            var current: Int? = start
            while let index = current, needed.insert(index).inserted { current = nodes[index].parent }
        }
        let chain = needed.sorted()
        var objectSamples = [Int: [Transform]](), jointSamples = [Int: [Transform]](), objectHolds = [Int: [Bool]](), jointHolds = [Int: [Bool]]()
        var lost = Set<Int>(), slanted = Set<Int>()
        var restScale = [Int: simd_double3x3](), unstretch = [Int: simd_double4x4]()
        for joint in joints {
            let world = placed(nodes[joint].world)
            restScale[joint] = world.rigid.upperLeft3x3.transpose * world.upperLeft3x3
            let back = simd_double4x4(restScale[joint]!).inverse
            if back.isFinite { unstretch[joint] = back }
        }
        for time in samples {
            try Task.checkCancellation()
            var pose = [Int: FBXTransform](), worlds = [Int: simd_double4x4]()
            for (index, channels) in motion.channels {
                var value = channels.apply(to: nodes[index].rest, at: time)
                // A bone cannot shrink to nothing, only almost.
                if channels.scale != nil, armatureOf[index] != nil { value.scale = Self.usable(value.scale) }
                pose[index] = value
            }
            for index in chain {
                let node = nodes[index], transform = pose[index] ?? node.rest
                guard above.contains(index) else { worlds[index] = node.world; continue }
                worlds[index] = transform.world(parent: node.parent.flatMap { worlds[$0] }, parentScale: node.parent.map { (pose[$0] ?? nodes[$0].rest).scale } ?? .one)
            }
            for index in objects {
                let value = objectTransform(index, pose[index] ?? nodes[index].rest) { worlds[$0] ?? nodes[$0].world }
                if value.sheared { slanted.insert(index) }
                objectSamples[index, default: []].append(aimed(index, value.transform))
                objectHolds[index, default: []].append(motion.channels[index]?.holds(at: time) ?? false)
            }
            var rigid = [Int: simd_double4x4]()
            for index in joints {
                let world = placed(worlds[index]!)
                guard world.isFinite else { throw ExchangeError.invalidInput("‘\(nodes[index].model.name)’ has an invalid animated transform.") }
                let still = world.rigid
                var held = still
                let scale = still.upperLeft3x3.transpose * world.upperLeft3x3 - restScale[index]!
                if max(simd_reduce_max(abs(scale.columns.0)), simd_reduce_max(abs(scale.columns.1)), simd_reduce_max(abs(scale.columns.2))) > 1e-3 {
                    // Its size at rest is in the bind matrix, so only the change stays.
                    if let back = unstretch[index] { held = world * back } else { lost.insert(index) }
                }
                rigid[index] = held
                let parent = jointParent(index).map { rigid[$0] ?? placed(nodes[$0].world).rigid }
                let own = Self.parts((parent?.inverse ?? matrix_identity_double4x4) * held)
                if own.sheared { slanted.insert(index) }
                jointSamples[index, default: []].append(own.transform)
                var holds = motion.channels[index]?.holds(at: time) ?? true, current = nodes[index].parent
                while holds, let ancestor = current {
                    holds = motion.channels[ancestor]?.holds(at: time) ?? true
                    current = nodes[ancestor].parent
                }
                jointHolds[index, default: []].append(holds)
            }
        }

        for index in objects {
            guard let id = objectIDs[index], let rest = snapshot.objects[id]?.transform, let values = objectSamples[index], let holds = objectHolds[index] else { continue }
            made.transforms(id, values, holds, rest: rest)
        }
        let rests = Dictionary(snapshot.skeletons.values.flatMap(\.joints).map { ($0.id, $0.restLocalTransform) }, uniquingKeysWith: { a, _ in a })
        for index in joints {
            guard let values = jointSamples[index], let holds = jointHolds[index], let armature = armatureOf[index] else { continue }
            for rig in armatures[armature].rigs {
                guard let id = rig.joints[index], let rest = rests[id] else { continue }
                made.joint(rig.id, id, values, holds, rest: rest)
                if !made.size(rig.id, id, values.map(\.scale), holds, rest: rest.scale) { lost.insert(index) }
            }
        }
        var outside = false
        for (channel, curve) in shapes {
            let holds = samples.map(curve.holds)
            for target in shapeTargets[channel] ?? [] {
                let values = samples.map { curve.value(at: $0).x / target.full }
                outside = outside || values.contains { !ShapeKey.limits.contains($0) }
                let rest = snapshot.objects[target.object]?.kind.meshData?.shapeKeys.first { $0.id == target.key }?.weight ?? 0
                made.numbers(.shapeKeyWeight(target.object, target.key), values.map(ShapeKey.arriving), holds, rest: rest)
            }
        }
        addSettings(motion, at: samples, to: &made)
        made.closeLoop()
        var clip = made.clip
        if outside { note("Shape keys work from -1000 to 1000 percent. Values beyond that in ‘\(motion.name)’ were limited.") }
        if !lost.isEmpty { note("The changing size of \(Self.list(lost.map { nodes[$0].model.name })) in ‘\(motion.name)’ was left out, because it turns the bone inside out.") }
        if !slanted.isEmpty { note("Slanted scale cannot be kept on \(Self.list(slanted.map { nodes[$0].model.name })) in ‘\(motion.name)’.") }
        guard !clip.tracks.isEmpty else {
            note("The clip ‘\(motion.name)’ moves nothing that was imported, so it was left out.")
            return
        }
        clip.name = clipNames.allocate(clip.name, fallback: "Animation")
        snapshot.clips[clip.id] = clip
        snapshot.widenShapeKeysToMotion()
        if snapshot.renderSettings.activeClipID == nil { snapshot.renderSettings.activeClipID = clip.id }
    }
}
