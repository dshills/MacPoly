import Foundation
import simd
import PolyCore
import PolyEvaluation

/// Both writers retain the ancestors of exported nodes. Samples are in that
/// hierarchy's local space, at absolute document ticks (including the loop key).
public enum ConstrainedMotion {
    public typealias Sample = (tick: Int64, transform: Transform)

    // A zero authored influence can be keyed or driven above zero.
    private static func needsSampling(_ constraint: ObjectConstraint, in snapshot: DocumentSnapshot) -> Bool {
        guard constraint.enabled else { return false }
        if constraint.influence > 0 { return true }
        guard case .childOf = constraint.kind, let animation = snapshot.propertyAnimation else { return false }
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
                case .childOf: channels = "translation, rotation and scale"
                case .copyLocation, .limitLocation, .orbitAround: channels = "translation"
                case .trackTo, .copyRotation, .limitRotation: channels = "rotation"
                case .copyScale: channels = "scale"
                case .followCurve(_, _, _, let align), .followPath(_, _, _, _, let align):
                    channels = align ? "translation and rotation" : "translation"
                }
                let operation = frame.map { "freezes \(channels) at frame \($0)" } ?? "bakes \(channels) into local transforms"
                notes.append("Export \(operation) for ‘\(object.name)’. The editable \(constraint.kind.displayName) constraint stays in the native project.")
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
                if let target = constraint.kind.dependency { pending.append(target) }
            }
        }
        return nil
    }

    static func unsupportedMotion(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>) -> [DiagnosticItem] {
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
        let changed = Set(snapshot.clips.values.flatMap { $0.actionTargets(in: snapshot).map(\.objectID) })
        /// A graph sees its own movement too, because sources are placed relative to it.
        func readsChange(_ host: ObjectID, _ graph: GeometryNodeGraph) -> Bool {
            var pending = [host], seen = Set<ObjectID>()
            while let id = pending.popLast() {
                guard seen.insert(id).inserted else { continue }
                if canMove(id) || id != host && changed.contains(id) { return true }
                if let own = id == host ? graph : snapshot.objects[id]?.kind.meshData?.geometryGraph {
                    pending += snapshot.geometryDependencies(of: own)
                }
            }
            return false
        }
        return ids.sorted().compactMap { id in
            guard let obj = snapshot.objects[id], case .mesh(let mesh) = obj.kind else { return nil }
            let reason: String
            if let binding = mesh.skinBinding,
               snapshot.skeletons[binding.skeletonID]?.ikConstraints.contains(where: { $0.weight > 0 }) == true {
                reason = "IK deformation"
            } else if let binding = mesh.skinBinding,
                      snapshot.skeletons[binding.skeletonID]?.relations.contains(where: \.isActive) == true {
                reason = "bones that follow other objects or bones"
            } else if mesh.modifiers.contains(where: {
                if case .particleEmitter = $0.kind { return $0.enabled }
                return false
            }) {
                reason = "time-dependent particles"
            } else if mesh.modifiers.contains(where: {
                guard $0.enabled, let target = $0.kind.targetObjectID else { return false }
                return canMove(id) || canMove(target)
            }) {
                reason = "changing target-dependent geometry"
            } else if let graph = mesh.geometryGraph, graph.readsScene, readsChange(id, graph) {
                reason = "geometry nodes that follow a moving object"
            } else { return nil }
            return DiagnosticItem(code: "EXCHANGE_UNBAKED_MOTION", severity: .error,
                message: "Cannot export \(reason) on '\(obj.name)' as animated TRS.",
                targetEntity: id.uuidString, suggestedAction: "Export a single evaluated pose.")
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
        for track in clip.tracks where track.target.isTransformChannel {
            try markKeys(track.keyframes)
        }
        for curve in snapshot.propertyAnimation?.curves ?? []
            where curve.clipID == clip.id && curve.target.channel == .constraintInfluence {
            try markKeys(curve.keys)
        }
        // Keep adjacent strip starts, fades, repeated seams and source events
        // distinct. The nearest tick and both neighbours bracket any jump.
        var frequency = 0.0
        if let action = clip.action {
            try snapshot.validateActions()
            var remaining = capacity * 4
            func mark(_ t: Int64) throws {
                remaining -= 1
                guard remaining >= 0 else { throw exhausted }
                for delta: Int64 in [-1, 0, 1] {
                    let time = t + delta
                    guard time >= clip.startTick, time <= (clip.terminalKeyTick ?? clip.endTick) else { continue }
                    ticks.insert(time)
                    guard ticks.count <= capacity else { throw exhausted }
                }
            }
            func waves(_ source: AnimationClip, multiplier: Double) {
                for channel in source.action?.channels ?? [] {
                    for modifier in channel.modifiers {
                        if case .wave(_, let hertz) = modifier {
                            frequency = max(frequency, abs(hertz) * multiplier)
                        }
                    }
                }
            }
            if action.layers.isEmpty { waves(clip, multiplier: 1) }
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
                        for track in source.tracks where track.target.isTransformChannel {
                            for key in track.keyframes {
                                guard key.tick >= strip.sourceStart, key.tick <= strip.sourceEnd else { continue }
                                let part = strip.reversed ? strip.sourceEnd - key.tick : key.tick - strip.sourceStart
                                let phase = Int128(duration) * Int128(part) / Int128(length)
                                let mapped = (Int128(cycle) * Int128(duration) + phase) / Int128(strip.repeats)
                                try mark(strip.start + Int64(mapped))
                            }
                        }
                    }
                }
            }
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
