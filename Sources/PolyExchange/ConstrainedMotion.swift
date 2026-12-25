import Foundation
import simd
import PolyCore
import PolyEvaluation

/// Both writers retain the ancestors of exported nodes. Samples are in that
/// hierarchy's local space, at absolute document ticks (including the loop key).
public enum ConstrainedMotion {
    public typealias Sample = (tick: Int64, transform: Transform)

    // A zero authored influence can be keyed or driven above zero.
    fileprivate static func needsSampling(_ constraint: ObjectConstraint, in snapshot: DocumentSnapshot) -> Bool {
        guard constraint.enabled else { return false }
        if constraint.influence > 0 { return true }
        return keysInfluence(constraint, in: snapshot)
    }

    fileprivate static func keysInfluence(_ constraint: ObjectConstraint, in snapshot: DocumentSnapshot) -> Bool {
        guard constraint.kind.influenceTakesKeys, let animation = snapshot.propertyAnimation else { return false }
        func matches(_ path: AnimatedPath) -> Bool {
            path.channel == .constraintInfluence && path.element == constraint.id
        }
        return animation.curves.contains { matches($0.target) } || animation.drivers.contains { matches($0.target) }
    }

    /// A scene placement is inherited exactly once at the object hierarchy root.
    /// The file formats have no separate node for this transform.
    static func requiresEvaluatedLocal(_ id: ObjectID, in snapshot: DocumentSnapshot) -> Bool {
        guard let object = snapshot.objects[id] else { return false }
        if object.constraints.contains(where: { needsSampling($0, in: snapshot) }) { return true }
        return object.parentID == nil && (snapshot.placementTransform(for: object.collectionID) ?? .identity) != .identity
    }

    /// Target-driven constraints can move with an animated parent even without a speed parameter.
    /// Record the channels that lose editable relationships independently of the sampling heuristic.
    static func constraintNotes(snapshot: DocumentSnapshot, ids: Set<ObjectID>, frame: Int?) -> [String] {
        var notes = [String]()
        for id in snapshot.objectOrder where ids.contains(id) {
            guard let object = snapshot.objects[id] else { continue }
            for constraint in object.constraints where needsSampling(constraint, in: snapshot) {
                let channels: String
                switch constraint.kind {
                case .childOf, .attachToBone: channels = "translation, rotation and scale"
                case .copyLocation, .limitLocation, .orbitAround: channels = "translation"
                case .trackTo, .copyRotation, .limitRotation: channels = "rotation"
                case .copyScale: channels = "scale"
                case .followCurve(_, _, _, let align), .followPath(_, _, _, _, let align):
                    channels = align ? "translation and rotation" : "translation"
                case .rule(let rule):
                    channels = switch rule {
                    case .distance: "translation"
                    case .surface(let surface, _): surface.leans ? "translation and rotation" : "translation"
                    case .match, .mix: "translation, rotation and scale"
                    case .limitScale: "scale"
                    case .move(let link, _): link.result.kind == .move ? "translation" : link.result.kind == .turn ? "rotation" : "scale"
                    }
                }
                let operation = frame.map { "freezes \(channels) at frame \($0)" } ?? "bakes \(channels) into local transforms"
                notes.append("Export \(operation) for ‘\(object.name)’. The editable \(constraint.shownName) constraint stays in the native project.")
            }
        }
        return notes
    }

    static func timeDriven(_ object: SceneObject) -> Bool {
        object.constraints.contains { constraint in
            guard constraint.enabled, constraint.influence > 0 else { return false }
            switch constraint.kind {
            case .orbitAround(_, _, let speed, _, _), .followCurve(_, let speed, _, _), .followPath(_, _, let speed, _, _): return speed != 0
            default: return false
            }
        }
    }

    /// Hidden targets and parents can drive an exported object. A moving object
    /// in an unrelated scene should not force an animation range on this one.
    private static func movingDependency(of ids: [ObjectID], in snapshot: DocumentSnapshot) -> SceneObject? {
        var pending = ids
        var visited = Set<ObjectID>()
        while let id = pending.popLast() {
            guard visited.insert(id).inserted, let object = snapshot.objects[id] else { continue }
            if timeDriven(object) { return object }
            if let parent = object.parentID { pending.append(parent) }
            for constraint in object.constraints where needsSampling(constraint, in: snapshot) {
                pending += constraint.dependencies
            }
        }
        return nil
    }

    /// `sampledJoints` says that the file's action holds solved joints, so IK on an exported skin is kept.
    /// `basePose` says that the file's shapes are made without skins and shape keys. Neither helps geometry
    /// that a graph copied from another object, or nodes that work on the posed shape of their own object.
    static func unsupportedMotion(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>, sampledJoints: Bool = false,
                                  basePose: Bool = false) -> [DiagnosticItem] {
        obstacles(snapshot, ids: ids, sampledJoints: sampledJoints, basePose: basePose).map { id, reason in
            DiagnosticItem(code: "EXCHANGE_UNBAKED_MOTION", severity: .error,
                message: "Cannot export \(reason) on '\(snapshot.objects[id]?.name ?? "")' as animated TRS.",
                targetEntity: id.uuidString, suggestedAction: "Export a single evaluated pose.")
        }
    }

    /// The objects whose motion a file cannot hold, each with what stands in the way.
    static func obstacles(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>, sampledJoints: Bool = false,
                          basePose: Bool = false) -> [(id: ObjectID, reason: String)] {
        let animated = Set(snapshot.clips.values.flatMap { clip in
            clip.actionTargets(in: snapshot).filter(\.isTransformChannel).map(\.objectID)
        })
        func canMove(_ id: ObjectID) -> Bool {
            var candidate: ObjectID? = id
            var visited = Set<ObjectID>()
            while let current = candidate, visited.insert(current).inserted, let obj = snapshot.objects[current] {
                if animated.contains(current) || obj.constraints.contains(where: { needsSampling($0, in: snapshot) }) { return true }
                candidate = obj.parentID
            }
            return false
        }
        let sources = GraphSourceChanges(snapshot)
        return ids.sorted().compactMap { id in
            guard let obj = snapshot.objects[id], case .mesh(let mesh) = obj.kind else { return nil }
            let reason: String
            if !sampledJoints, let binding = mesh.skinBinding,
               snapshot.skeletons[binding.skeletonID]?.ikConstraints.contains(where: { $0.weight > 0 }) == true {
                reason = "IK deformation"
            } else if !sampledJoints, let binding = mesh.skinBinding,
                      snapshot.skeletons[binding.skeletonID]?.relations.contains(where: \.isActive) == true {
                reason = "bones that follow other objects or bones"
            } else if mesh.modifiers.contains(where: {
                if case .particleEmitter = $0.kind { return $0.enabled }
                return false
            }) {
                reason = "time-dependent particles"
            } else if let timed = mesh.modifiers.first(where: { $0.enabled && $0.kind.shaping?.isTimed == true }) {
                reason = "\(timed.name), which changes the shape as time runs,"
            } else if mesh.modifiers.contains(where: { modifier in
                // A deleted target has no effect, so it cannot change the shape either.
                modifier.enabled && modifier.targetObjectIDs.contains { $0 != id && snapshot.objects[$0] != nil && (canMove(id) || canMove($0)) }
            }) || sources.followsBending(mesh) {
                reason = "changing target-dependent geometry"
            } else if let graph = mesh.geometryGraph, graph.readsScene,
                      let change = sources.change(host: id, graph: graph) ?? (basePose ? sources.lostPose(host: id, graph: graph) : nil) {
                reason = change
            } else if basePose, sources.nodesMissPose(id, mesh) {
                reason = "geometry nodes that change the posed shape"
            } else { return nil }
            return (id, reason)
        }
    }

    public static func sample(
        snapshot: DocumentSnapshot, clip: AnimationClip?, objectIDs: Set<ObjectID>, frame: Int? = nil
    ) throws -> [ObjectID: [Sample]] {
        let ids = objectIDs.sorted()
        let fps = clip?.fps ?? 24
        guard (TimeClock.minFPS...TimeClock.maxFPS).contains(fps),
              [frame, clip?.startFrame, clip?.endFrame, clip?.terminalKeyFrame].compactMap({ $0 })
                .allSatisfy({ $0.magnitude <= UInt(Int64.max / TimeClock.ticksPerSecond) }) else {
            throw ExchangeError.invalidInput("Frame or rate outside supported motion range.")
        }
        guard !objectIDs.isEmpty else { return [:] }
        typealias Locals = [ObjectID: Transform]
        func evaluate(_ tick: Int64) throws -> (locals: Locals, worlds: [ObjectID: simd_double4x4]) {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: clip?.id, tick: tick)
            if result.hasErrors {
                throw ExchangeError.invalidInput(result.diagnostics.map(\.message).joined(separator: " "))
            }
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: result.pose)
            var locals: Locals = [:]
            for id in ids {
                guard let obj = snapshot.objects[id], let world = worlds[id] else {
                    throw ExchangeError.invalidInput("Missing motion target \(id.uuidString).")
                }
                let parent = obj.parentID.flatMap { worlds[$0] } ?? matrix_identity_double4x4
                do {
                    // Retain authored signed-scale axes for unconstrained animation.
                    let tr: Transform
                    if !requiresEvaluatedLocal(id, in: snapshot),
                       let authored = result.pose.objectTransforms[id] {
                        tr = authored
                    } else {
                        tr = try Transform.reparent(worldMatrix: world, newParentWorld: parent)
                    }
                    try tr.validate()
                    locals[id] = tr
                } catch {
                    throw ExchangeError.invalidInput("Cannot represent '\(obj.name)' at tick \(tick): \(error.localizedDescription)")
                }
            }
            return (locals, worlds)
        }

        guard let clip, frame == nil else {
            if frame == nil, let obj = movingDependency(of: ids, in: snapshot) {
                throw ExchangeError.invalidInput("Add a clip for '\(obj.name)' or choose a single pose.")
            }
            let tick = clip?.tick(atFrame: frame ?? 0) ?? TimeClock.frameToTicks(frame: frame ?? 0, fps: fps)
            return try evaluate(tick).locals.mapValues { [(tick, $0)] }
        }

        // The keys of bones that carry objects count as well.
        let carrying = Set(snapshot.objects.values.flatMap { $0.constraints.compactMap(\.bone?.skeletonID) })
        func places(_ target: TrackTarget) -> Bool {
            if target.isTransformChannel { return true }
            switch target {
            case .jointTranslation(let rig, _), .jointRotation(let rig, _), .jointScale(let rig, _): return carrying.contains(rig)
            default: return false
            }
        }
        // Limit both memory and recursion in the presence of pathological input.
        let capacity = min(100_000, 1_000_000 / ids.count)
        let exhausted = ExchangeError.invalidInput("Motion sampling limit exceeded in '\(clip.name)'. Shorten the clip or export a single pose.")
        let last = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)
        guard Double(last) - Double(clip.startFrame) < Double(capacity), last >= clip.startFrame else { throw exhausted }
        var ticks = Set((clip.startFrame...last).map { clip.tick(atFrame: $0) })
        var holds = Set<Int64>()
        func markKeys(_ source: [Keyframe]) throws {
            let keys = source.sorted { $0.tick < $1.tick }
            for (index, key) in keys.enumerated() {
                guard key.tick >= clip.startTick, key.tick <= (clip.terminalKeyTick ?? clip.endTick) else { continue }
                guard ticks.count <= capacity, abs(Double(key.tick)) < 1e16 else { throw exhausted }
                ticks.insert(key.tick)
                if key.tick > clip.startTick && index > 0 && keys[index-1].interpolation == .step {
                    ticks.insert(key.tick - 1)
                    holds.insert(key.tick)
                }
            }
        }
        for track in clip.tracks where places(track.target) {
            try markKeys(track.keyframes)
        }
        for curve in snapshot.propertyAnimation?.curves ?? []
            where curve.clipID == clip.id && curve.target.channel == .constraintInfluence {
            try markKeys(curve.keys)
        }
        /// The moments when Stepped Time lets a curve move on.
        func steps(_ lengths: Set<Int64>, from first: Int64, to last: Int64) throws -> [Int64] {
            var times = [Int64]()
            for length in lengths where length > 1 {
                guard (last - first) / length <= capacity - times.count else { throw exhausted }
                let next = ActionModifier.stepped(ticks: length).inputTick(first)
                times += stride(from: next, through: last, by: Int64.Stride(length)).filter { $0 > first }
            }
            return times
        }
        // Keep adjacent strip starts, fades, repeated seams and source events
        // distinct. The nearest tick and both neighbours bracket any jump.
        var frequency = 0.0
        var remaining = capacity * 4
        func mark(_ t: Int64) throws {
            remaining -= 1
            guard remaining >= 0 else { throw exhausted }
            for delta: Int64 in [-1, 0, 1] {
                let (time, overflow) = t.addingReportingOverflow(delta)
                guard !overflow, time >= clip.startTick, time <= (clip.terminalKeyTick ?? clip.endTick) else { continue }
                ticks.insert(time)
                guard ticks.count <= capacity else { throw exhausted }
            }
        }
        /// The moments outside the keys when a repeating curve jumps: where a run starts over at another value, and at each step.
        func jumps(_ source: [Keyframe], _ mode: TrackExtrapolation, from first: Int64, to last: Int64) throws -> [Int64] {
            let keys = source.sorted { $0.tick < $1.tick }
            guard [.cycle, .pingPong, .cycleOffset].contains(mode), keys.count > 1, first <= last else { return [] }
            let start = keys[0].tick, end = keys[keys.count - 1].tick
            let (period, overflow) = end.subtractingReportingOverflow(start)
            guard period > 0, !overflow, start.magnitude < 1 << 60 else { return [] }
            var offsets = keys.indices.dropFirst().filter { keys[$0 - 1].interpolation == .step }.map { keys[$0].tick - start }
            if mode == .cycle, keys[0].value != keys[keys.count - 1].value { offsets.append(0) }
            guard !offsets.isEmpty else { return [] }
            let runs = (Int128(first) - Int128(start)) / Int128(period) - 1...(Int128(last) - Int128(start)) / Int128(period) + 1
            guard Int128(runs.count) * Int128(offsets.count) <= Int128(capacity) * 4 else { throw exhausted }
            return runs.flatMap { run in
                offsets.map { offset in
                    let part = mode == .pingPong && run % 2 != 0 ? period - offset : offset
                    return Int64(clamping: Int128(start) + run * Int128(period) + Int128(part))
                }
            }.filter { ($0 <= start || $0 >= end) && $0 >= first && $0 <= last }
        }
        let final = clip.terminalKeyTick ?? clip.endTick
        for track in clip.tracks where places(track.target) {
            for time in try jumps(track.keyframes, track.extrapolation, from: clip.startTick, to: final) { try mark(time) }
        }
        if let action = clip.action {
            try snapshot.validateActions()
            func waves(_ source: AnimationClip, multiplier: Double) {
                for channel in source.action?.channels ?? [] {
                    for modifier in channel.modifiers {
                        switch modifier {
                        case .wave(_, let hertz), .noise(_, let hertz, _): frequency = max(frequency, abs(hertz) * multiplier)
                        default: break
                        }
                    }
                }
            }
            if action.layers.isEmpty {
                waves(clip, multiplier: 1)
                for time in try steps(clip.steppedTimes, from: clip.startTick, to: final) { try mark(time) }
            }
            for layer in action.layers {
                for strip in layer.strips {
                    guard let source = snapshot.clips[strip.clipID] else { throw exhausted }
                    let duration = strip.end - strip.start
                    let length = strip.sourceEnd - strip.sourceStart
                    try mark(strip.start + strip.blendIn)
                    try mark(strip.end - strip.blendOut)
                    for key in strip.influenceKeys { try mark(strip.start + key.offset) }
                    waves(source, multiplier: Double(length) * Double(strip.repeats) / Double(duration))
                    for cycle in 0...strip.repeats {
                        let offset = Int128(duration) * Int128(cycle) / Int128(strip.repeats)
                        try mark(strip.start + Int64(offset))
                        if cycle == strip.repeats || length == 0 { continue }
                        func markSource(_ tick: Int64) throws {
                            guard tick >= strip.sourceStart, tick <= strip.sourceEnd else { return }
                            let part = strip.reversed ? strip.sourceEnd - tick : tick - strip.sourceStart
                            let phase = Int128(duration) * Int128(part) / Int128(length)
                            let mapped = (Int128(cycle) * Int128(duration) + phase) / Int128(strip.repeats)
                            try mark(strip.start + Int64(mapped))
                        }
                        for track in source.tracks where places(track.target) {
                            for key in track.keyframes { try markSource(key.tick) }
                            for time in try jumps(track.keyframes, track.extrapolation, from: strip.sourceStart, to: strip.sourceEnd) { try markSource(time) }
                        }
                        for time in try steps(source.steppedTimes, from: strip.sourceStart, to: strip.sourceEnd) { try markSource(time) }
                    }
                }
            }
        }
        for curve in snapshot.propertyAnimation?.curves ?? [] where curve.clipID == clip.id {
            var lengths = Set<Int64>()
            for modifier in curve.channel?.modifiers ?? [] {
                switch modifier {
                case .noise(_, let hertz, _): frequency = max(frequency, abs(hertz))
                case .stepped(let length): lengths.insert(length)
                default: break
                }
            }
            for time in try steps(lengths, from: clip.startTick, to: final) + jumps(curve.keys, curve.extrapolation, from: clip.startTick, to: final) { try mark(time) }
        }
        // Avoid whole-turn aliasing even if the endpoints and all probe samples coincide.
        for obj in snapshot.objects.values {
            for c in obj.constraints where c.enabled && c.influence > 0 {
                switch c.kind {
                case .orbitAround(_, _, let speed, _, _): frequency = max(frequency, abs(speed) / 360)
                case .followCurve(let id, let speed, _, _):
                    frequency = max(frequency, abs(speed) * Double(snapshot.curveSource(for: id)?.points.count ?? 1))
                case .followPath(let points, _, let speed, _, _): frequency = max(frequency, abs(speed) * Double(points.count))
                default: break
                }
            }
        }
        // Compare in world space as well. A small local deviation under a scaled
        // parent or at the end of a long arm can exceed the marker budget.
        var children: [ObjectID: [ObjectID]] = [:]
        var hierarchy: [ObjectID] = []
        for obj in snapshot.objects.values {
            if let parent = obj.parentID { children[parent, default: []].append(obj.id) }
            else { hierarchy.append(obj.id) }
        }
        var cursor = 0
        while cursor < hierarchy.count {
            hierarchy.append(contentsOf: children[hierarchy[cursor]] ?? [])
            cursor += 1
        }
        func worldDrift(_ predicted: Locals, _ exact: [ObjectID: simd_double4x4]) -> Bool {
            var rebuilt: [ObjectID: simd_double4x4] = [:]
            for id in hierarchy {
                guard let obj = snapshot.objects[id], let target = exact[id] else { return true }
                let parent = obj.parentID.flatMap { rebuilt[$0] }
                let estimate: simd_double4x4
                if let tr = predicted[id] {
                    let basis = parent ?? obj.parentID.flatMap { exact[$0] } ?? matrix_identity_double4x4
                    estimate = basis * tr.matrix
                } else if let parent, let pid = obj.parentID, let original = exact[pid] {
                    estimate = parent * (original.inverse * target)
                } else { continue }
                rebuilt[id] = estimate
                let delta = simd_distance(estimate.columns.3, target.columns.3)
                if !delta.isFinite || delta > 0.00004 { return true }
                if case .mesh(let mesh) = obj.kind, let box = snapshot.meshes[mesh.meshID]?.bounds, box.isValid {
                    // Triangle inequality bounds the error anywhere inside the local box.
                    let extent = simd_max(simd_abs(box.min), simd_abs(box.max))
                    var error = delta
                    for axis in 0..<3 {
                        error += extent[axis] * simd_distance(estimate[axis], target[axis])
                    }
                    if !error.isFinite || error > 0.00006 { return true }
                }
            }
            return false
        }
        var output: [ObjectID: [Sample]] = [:]
        var count = 0
        func append(_ t: Int64, _ values: Locals) throws {
            count += 1
            guard count <= capacity else { throw exhausted }
            for id in ids {
                var tr = values[id]!
                if let previous = output[id]?.last?.transform.rotation {
                    tr.rotation = tr.rotation.ensuredSignContinuity(relativeTo: previous)
                }
                output[id, default: []].append((t, tr))
            }
        }
        func refine(_ a: Int64, _ left: Locals, _ b: Int64, _ right: Locals, _ depth: Int) throws {
            let span = b - a
            if span == 1 && holds.contains(b) { return try append(b, right) }
            var split = TimeClock.ticksToSeconds(span) * frequency > 0.125
            for numerator in [2, 1, 3] where !split {
                let t = a + span * Int64(numerator) / 4
                if t == a || t == b { continue }
                let (exact, worlds) = try evaluate(t)
                var predicted: Locals = [:]
                let u = Double(t - a) / Double(span)
                for id in ids {
                    let x = left[id]!, y = right[id]!, real = exact[id]!
                    let pos = x.translation + (y.translation - x.translation) * u
                    let scale = x.scale + (y.scale - x.scale) * u
                    let q = Quatd.slerp(x.rotation, y.rotation, t: u)
                    predicted[id] = Transform(translation: pos, rotation: q, scale: scale)
                    if simd_distance(pos, real.translation) > 0.00003 ||
                        simd_distance(scale, real.scale) > 0.000005 ||
                        q.angularDistanceRadians(to: real.rotation) > 0.00001 ||
                        x.rotation.angularDistanceDegrees(to: y.rotation) > 5 {
                        split = true
                        break
                    }
                }
                if !split { split = worldDrift(predicted, worlds) }
            }
            guard split else { return try append(b, right) }
            guard depth < 12, span > 1 else { throw exhausted }
            let mid = a + span / 2
            let values = try evaluate(mid).locals
            try refine(a, left, mid, values, depth + 1)
            try refine(mid, values, b, right, depth + 1)
        }
        let sorted = ticks.sorted()
        var t = sorted[0]
        var previous = try evaluate(t).locals
        try append(t, previous)
        for end in sorted.dropFirst() {
            let values = try evaluate(end).locals
            try refine(t, previous, end, values, 0)
            t = end
            previous = values
        }
        return output
    }
}

/// Finds what makes the geometry that a graph reads from other objects change over time.
private struct GraphSourceChanges {
    let snapshot: DocumentSnapshot
    private var moved = Set<ObjectID>()
    private var shaped = Set<ObjectID>()
    private var bent = Set<SkeletonID>()
    private var morphed = Set<ObjectID>()

    init(_ snapshot: DocumentSnapshot) {
        self.snapshot = snapshot
        // Solved cloth and soft bodies change shape without any track.
        shaped.formUnion(MeshMotionExport.moving(snapshot, clipID: snapshot.physics?.result?.clipID))
        for target in snapshot.clips.values.flatMap({ $0.actionTargets(in: snapshot) }) {
            switch target {
            case .objectTranslation(let id), .objectRotation(let id), .objectScale(let id): moved.insert(id)
            case .shapeKeyWeight(let id, _): shaped.insert(id); morphed.insert(id)
            case .jointTranslation(let id, _), .jointRotation(let id, _), .jointScale(let id, _): bent.insert(id)
            case .lightIntensity, .cameraFocalLength: break
            }
        }
        guard let animation = snapshot.propertyAnimation else { return }
        for path in animation.curves.map(\.target) + animation.drivers.map(\.target) {
            let object = ObjectID(rawValue: path.owner)
            switch path.channel {
            case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ: moved.insert(object)
            case .jointX, .jointY, .jointZ, .jointAngle: bent.insert(SkeletonID(rawValue: path.owner))
            case .shapeWeight, .faceControlX, .faceControlY: shaped.insert(object); morphed.insert(object)
            case .geometryInput: shaped.insert(object)
            case .bevelWidth, .thickness, .deformFactor, .modifierNumber:
                let modifiers = snapshot.objects[object]?.kind.meshData?.modifiers ?? []
                if modifiers.contains(where: { $0.enabled && $0.id.rawValue == path.element }) { shaped.insert(object) }
            // Influence is checked with its constraint. The rest does not reach geometry.
            case .constraintInfluence, .lightIntensity, .lightRed, .lightGreen, .lightBlue, .cameraFocalLength,
                 .cameraSensorWidth, .cameraSensorHeight, .cameraShiftX, .cameraShiftY, .cameraFocusDistance, .cameraFStop,
                 .baseRed, .baseGreen, .baseBlue, .opacity, .roughness, .metallic, .emissionRed, .emissionGreen, .emissionBlue,
                 .shaderInput, .custom: break
            }
        }
    }

    /// Follows parents and constraint targets. A constraint to something still is still.
    private func moves(_ id: ObjectID) -> Bool {
        var pending = [id], seen = Set<ObjectID>()
        while let current = pending.popLast() {
            guard seen.insert(current).inserted, let object = snapshot.objects[current] else { continue }
            if moved.contains(current) || ConstrainedMotion.timeDriven(object) { return true }
            if let parent = object.parentID { pending.append(parent) }
            for constraint in object.constraints where ConstrainedMotion.needsSampling(constraint, in: snapshot) {
                if ConstrainedMotion.keysInfluence(constraint, in: snapshot) { return true }
                pending += constraint.dependencies
            }
        }
        return false
    }

    /// Whether one object moves as seen from the other. Parents they share carry both along, unless a
    /// constraint ties one of them to the scene.
    private func moves(_ a: ObjectID, against b: ObjectID) -> Bool {
        func chain(_ id: ObjectID) -> [ObjectID] {
            var result = [ObjectID](), next: ObjectID? = id
            while let current = next, !result.contains(current) {
                result.append(current)
                next = snapshot.objects[current]?.parentID
            }
            return result
        }
        let first = chain(a), second = chain(b), shared = first.first(where: second.contains)
        let carried = shared.map(moves) ?? false
        for id in first.prefix(while: { $0 != shared }) + second.prefix(while: { $0 != shared }) {
            guard let object = snapshot.objects[id] else { continue }
            if moved.contains(id) || ConstrainedMotion.timeDriven(object) { return true }
            for constraint in object.constraints where ConstrainedMotion.needsSampling(constraint, in: snapshot) {
                if carried || ConstrainedMotion.keysInfluence(constraint, in: snapshot) || constraint.dependencies.contains(where: moves) { return true }
            }
        }
        return false
    }

    /// Whether the skin of an object changes its shape over time.
    private func bends(_ id: ObjectID, _ mesh: MeshObjectData) -> Bool {
        guard let binding = mesh.skinBinding else { return false }
        // Joints are solved in the scene, so a skinned object that moves away from them bends as well.
        if bent.contains(binding.skeletonID) || moves(id) { return true }
        guard let skeleton = snapshot.skeletons[binding.skeletonID] else { return false }
        return skeleton.carrier.map { moves($0.objectID) } == true
            || skeleton.ikConstraints.contains { $0.weight > 0 && $0.objectIDs.contains(where: moves) }
            || skeleton.relations.contains { $0.isActive && $0.kind.objectID.map(moves) == true }
    }

    /// The scene runs nodes on the posed shape. A file with a skin or shape keys poses the result of the nodes
    /// instead, which is the same only when they leave every point in place.
    func nodesMissPose(_ id: ObjectID, _ mesh: MeshObjectData) -> Bool {
        guard let graph = mesh.geometryGraph, mesh.skinBinding != nil || !mesh.shapeKeys.isEmpty,
              !graph.unfolded().keepsPosedPoints else { return false }
        return bends(id, mesh) || !mesh.shapeKeys.isEmpty && morphed.contains(id) || holdsPose(id)
    }

    /// Whether the finished mesh changes, apart from what its own graph reads.
    private func changesShape(_ id: ObjectID, _ mesh: MeshObjectData) -> Bool {
        if shaped.contains(id) { return true }
        if bends(id, mesh) || followsBending(mesh) { return true }
        // Other modifiers read the base mesh of their target, so only its place matters.
        return mesh.modifiers.contains { modifier in
            guard modifier.enabled else { return false }
            if case .particleEmitter = modifier.kind { return true }
            if modifier.kind.shaping?.isTimed == true { return true }
            return modifier.targetObjectIDs.contains { $0 != id && moves(id, against: $0) }
        } || mesh.geometryGraph?.unfolded().allNodes.contains { !$0.muted && $0.fields?.usesSimulation == true } == true
    }

    /// Whether something here follows a surface that bones, shape keys or a simulation change.
    func followsBending(_ mesh: MeshObjectData) -> Bool {
        mesh.modifiers.contains { modifier in
            guard modifier.enabled, case .follow(let follow)? = modifier.kind.shaping, let target = follow.target,
                  let body = snapshot.objects[target]?.kind.meshData else { return false }
            return bends(target, body) || morphed.contains(target) || snapshot.meshMotions[target] != nil
        }
    }

    private func name(_ id: ObjectID) -> String { snapshot.objects[id]?.name ?? id.uuidString }

    /// Why the result of `graph` changes, or nil when everything it reads is still. Keys on the graph's
    /// own inputs are not included. Those are reported with every other keyed property.
    func change(host: ObjectID, graph: GeometryNodeGraph) -> String? {
        var pending = [(id: host, graph: graph)], seen: Set<ObjectID> = [host]
        while let reader = pending.popLast() {
            for reference in reader.graph.references {
                let targets: [ObjectID], geometry: Bool
                var placed = false
                switch reference.source {
                case .geometry(let id), .curve(let id):
                    // A deleted source has no effect.
                    guard snapshot.objects[id] != nil else { continue }
                    (targets, geometry) = ([id], reference.source == .geometry(id))
                // Members keep their places in the scene when they are not relative to the reader.
                case .collection(let id): (targets, geometry, placed) = (snapshot.geometryMembers(of: id), true, true)
                }
                if targets.contains(where: { reference.relative ? moves($0, against: reader.id) : placed && moves($0) }) {
                    return "geometry nodes that follow a moving object"
                }
                guard geometry else { continue }
                for id in targets where seen.insert(id).inserted {
                    guard let mesh = snapshot.objects[id]?.kind.meshData else { continue }
                    if changesShape(id, mesh) { return "geometry nodes that read the changing object '\(name(id))'" }
                    if let own = mesh.geometryGraph { pending.append((id, own)) }
                }
            }
        }
        return nil
    }

    /// Names a still source whose skin or shape keys hold a pose that a file made of base shapes would drop.
    func lostPose(host: ObjectID, graph: GeometryNodeGraph) -> String? {
        var sources = [ObjectID](), seen: Set<ObjectID> = [host], pending = Array(snapshot.geometryDependencies(of: graph))
        while let id = pending.popLast() {
            guard seen.insert(id).inserted else { continue }
            sources.append(id)
            if let own = snapshot.objects[id]?.kind.meshData?.geometryGraph { pending += snapshot.geometryDependencies(of: own) }
        }
        return sources.sorted().first(where: holdsPose).map { "geometry nodes that read the posed object '\(name($0))'" }
    }

    /// Whether a skin or shape keys move the points of a still object away from its base shape.
    private func holdsPose(_ id: ObjectID) -> Bool {
        guard let object = snapshot.objects[id], var mesh = object.kind.meshData,
              mesh.skinBinding != nil || !mesh.shapeKeys.isEmpty,
              let base = snapshot.sculpts[mesh.meshID]?.activeMesh ?? snapshot.meshes[mesh.meshID] else { return false }
        var posed = snapshot
        posed.renderSettings.activeClipID = nil
        posed.propertyAnimation = nil
        // Only the deformed base matters here, so leave out everything that comes after it.
        mesh.modifiers = []
        mesh.geometryGraph = nil
        posed.objects[id]?.kind = .mesh(mesh)
        // An object cannot read itself, so a stand-in does.
        let reader = SceneObject(name: "Pose", collectionID: snapshot.rootCollectionID, kind: .empty)
        posed.objects[reader.id] = reader
        posed.objectOrder.append(reader.id)
        let probe = GeometryNodeGraph(nodes: [GeometryNode(name: "Pose", kind: .objectInfo, parameters: ["object": .string(id.uuidString)])], links: [])
        guard let shown = try? SceneEvaluator().geometryScene(for: reader.id, graph: probe, snapshot: posed, quality: .full)?.objects[id]?.mesh else { return false }
        let limit = 1e-5 * max(1e-3, simd_length(base.bounds.extents))
        return shown.vertexCount != base.vertexCount || zip(shown.vertices, base.vertices).contains {
            simd_distance(SIMD3(pgVec3d: $0.position), SIMD3(pgVec3d: $1.position)) > limit
        }
    }
}

private extension GeometryNodeGraph {
    /// True when the output holds points of the object's own mesh, unmoved, and which ones it holds does not
    /// depend on where they are. Anything unknown counts as a change.
    var keepsPosedPoints: Bool {
        let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Without an output the last node wins, so all of them have to keep the points.
        guard let output = nodes.last(where: { $0.kind == .groupOutput }) else { return nodes.allSatisfy { $0.keptPort != nil } }
        guard nodes.filter({ $0.kind == .groupOutput }).count == 1 else { return false }
        var node = output
        for _ in nodes {
            if node.kind == .groupInput { return true }
            guard let port = node.keptPort else { return false }
            let incoming = links.filter { $0.toNodeID == node.id }
            // A free port reads the object's own mesh. A free side of a switch is empty.
            guard let link = node.kind == .joinGeometry ? incoming.first : incoming.first(where: { $0.toSocket == port })
                    ?? incoming.first(where: { $0.toSocket.lowercased() == port.lowercased() }) else { return true }
            guard node.kind != .joinGeometry || incoming.count == 1, let next = byID[link.fromNodeID] else { return false }
            node = next
        }
        return false
    }
}

private extension GeometryNode {
    /// The port whose points come out in the same place, or nil when this node moves, makes or picks points by shape.
    var keptPort: String? {
        if muted, let port = kind.bypassSocket { return port }
        switch kind {
        case .groupInput, .groupOutput, .setMaterial, .triangulate, .realizeInstances, .translateInstances, .rotateInstances, .scaleInstances,
             .joinGeometry: return "Geometry"
        case .flipFaces, .shadeSmooth, .deleteGeometry, .separateGeometry, .storeValue: return fields?.readsShape == true ? nil : "Geometry"
        case .switchGeometry: return setting("switch").boolValue == true ? "GeometryB" : "GeometryA"
        case .setPosition:
            let moves = fields.map { $0.outputs["position"] != nil || $0.outputs["offset"] != nil } ?? false
            return !moves && setting("offset").vec3Value == .zero ? "Geometry" : nil
        case .transform:
            let turn = (parameters["rotationDegrees"] ?? parameters["rotation"])?.vec3Value ?? .zero
            let scale = parameters["scale"]?.vec3Value ?? parameters["scale"]?.floatValue.map(SIMD3.init(repeating:)) ?? .one
            return (parameters["translation"]?.vec3Value ?? .zero) == .zero && turn == .zero && scale == .one ? "Geometry" : nil
        case .subdivide: return (parameters["levels"]?.intValue ?? 1) == 0 ? "Geometry" : nil
        default: return nil
        }
    }
}

private extension GeometryFieldProgram {
    /// Whether any output uses the place, direction or size of the mesh elements.
    var readsShape: Bool {
        let bodies = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var visited = Set<String>()
        func reads(_ start: [String], in nodes: [GeometryFieldNode]) -> Bool {
            let byID = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var pending = start, seen = Set<String>()
            while let id = pending.popLast() {
                guard seen.insert(id).inserted else { continue }
                guard let node = byID[id] else { return true }
                if node.muted, let source = node.inputs["a"] ?? node.inputs["value"] ?? node.inputs["initial"] {
                    pending.append(source)
                    continue
                }
                switch node.op {
                case .position, .normal, .edgeLength, .faceArea, .curveParameter, .curveTangent: return true
                case .attribute: pending += nodes.filter { $0.op == .capture && $0.key == node.key }.map(\.id)
                case .group, .repeatZone, .simulationZone:
                    guard let body = node.key.flatMap({ bodies[$0] }) else { return true }
                    if visited.insert(body.id).inserted, reads([body.output], in: body.nodes) { return true }
                default: break
                }
                pending += node.inputs.values
            }
            return false
        }
        return reads(Array(outputs.values), in: nodes)
    }
}
