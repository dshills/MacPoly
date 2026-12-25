import Foundation
import PolyCore
import simd

/// Applies the rules between objects to one object. Everything it follows has its place already.
struct ObjectRuleEvaluation {
    let object: SceneObject
    let snapshot: DocumentSnapshot
    let worlds: [ObjectID: simd_double4x4]
    let signs: [ObjectID: SIMD3<Double>]
    let bones: BoneFrame.Roles
    /// The place that the object's own movement counts from: its parent, or its scene.
    let parent: simd_double4x4
    let grounds: [ObjectID: GroundSurface]
    /// Nil for things without a shape, which stand on their pivot.
    let underside: Underside?
    /// The whole matrix before the rules, when they only move the object. Its turn, size and shear then stay as they are.
    var unturned: simd_double4x4?
    private(set) var notes = [DiagnosticItem]()

    init(_ object: SceneObject, snapshot: DocumentSnapshot, worlds: [ObjectID: simd_double4x4], signs: [ObjectID: SIMD3<Double>],
         bones: BoneFrame.Roles, parent: simd_double4x4, grounds: [ObjectID: GroundSurface], underside: Underside? = nil) {
        self.underside = underside
        (self.object, self.snapshot, self.worlds, self.signs, self.bones, self.parent, self.grounds) = (object, snapshot, worlds, signs, bones, parent, grounds)
    }

    static let conflictCode = "EVAL_RULES_DISAGREE", groundCode = "EVAL_NO_GROUND", circleCode = "EVAL_FULL_CIRCLE"

    /// Whether the rule needs more than the position. Without that, shear from parents stays as it is.
    static func turns(_ rule: ObjectRule) -> Bool {
        switch rule {
        case .distance: false
        case .surface(let rule, _): rule.leans
        case .match, .limitScale, .mix, .move: true
        }
    }

    static func ground(of constraint: ObjectConstraint) -> ObjectID? {
        guard constraint.enabled, constraint.influence > 0, case .rule(.surface(_, let id)) = constraint.kind else { return nil }
        return id
    }

    static func stands(_ object: SceneObject) -> Bool {
        object.constraints.contains { if $0.enabled, $0.influence > 0, case .rule(.surface) = $0.kind { true } else { false } }
    }

    /// Neighboring rules about distance are met together, so their order makes no difference.
    static func run(_ constraints: ArraySlice<ObjectConstraint>, from start: Int) -> ArraySlice<ObjectConstraint> {
        func isDistance(_ i: Int) -> Bool { if case .rule(.distance) = constraints[i].kind { true } else { false } }
        guard isDistance(start) else { return constraints[start...start] }
        var end = start
        while end + 1 < constraints.endIndex, isDistance(end + 1) { end += 1 }
        return constraints[start...end]
    }

    private func world(_ constraint: ObjectConstraint, _ id: ObjectID?) throws -> simd_double4x4 {
        if constraint.targetBone != nil {
            guard let bone = bones.targets[constraint.id] else { throw PolyCoreError.invalidOperation("Unresolved bone.") }
            return bone
        }
        guard let id, let world = worlds[id] else { throw PolyCoreError.invalidOperation("Unresolved rule target.") }
        return world
    }

    mutating func apply(_ run: ArraySlice<ObjectConstraint>, to now: Transform) throws -> Transform {
        guard let constraint = run.first, case .rule(let rule) = constraint.kind else { return now }
        var wanted = now
        switch rule {
        case .distance:
            let pulls = try run.compactMap { constraint -> ObjectRuleSolver.Pull? in
                guard case .rule(.distance(let rule, let id)) = constraint.kind else { return nil }
                let slide = rule.slide.map { parent.transformDirection($0.unitVector) }
                return .init(target: try world(constraint, id).transformPoint(.zero), rule: rule, slide: slide, influence: constraint.influence)
            }
            let made = ObjectRuleSolver.place(now.translation, pulls)
            wanted.translation = made.place
            // Influence is part of the solution already.
            if made.miss > 0.001 { note(run.map(\.shownName), miss: made.miss) }
            return wanted
        case .surface(let rule, let id): wanted = stand(now, rule, id, constraint)
        case .match(let id):
            let target = try world(constraint, id)
            wanted = try Self.parts(target, signs: constraint.targetBone == nil ? id.flatMap { signs[$0] } : nil)
        case .limitScale(let smallest, let largest): wanted.scale = ObjectRuleSolver.limit(now.scale, smallest, largest)
        case .mix(let members):
            // Each thing would carry the object on its own, in place of the parent. The mean of those places is where it goes.
            let own = parent.inverse * now.matrix, held = bones.mixes[constraint.id] ?? []
            var next = 0
            let places = try members.map { member -> (place: Transform, share: Double) in
                var carrier: simd_double4x4?
                if member.bone != nil {
                    if next < held.count { carrier = held[next] }
                    next += 1
                } else { carrier = member.objectID.flatMap { worlds[$0] } }
                guard let carrier else { throw PolyCoreError.invalidOperation("Unresolved part of a mix.") }
                return (try Self.parts(carrier * member.offset.matrix * own, signs: ObjectRuleEvaluation.signs(of: now.scale)), member.share)
            }
            wanted = ObjectRuleSolver.mix(places) ?? now
        case .move(let rule, let id):
            guard rule.isSet else { return now }
            let source: Transform
            if constraint.targetBone != nil { source = try Self.parts(try world(constraint, nil), signs: nil) } else {
                let mine = try world(constraint, id), from = id.flatMap { snapshot.objects[$0] }
                let base = from?.parentID.flatMap { worlds[$0] } ?? from.flatMap { snapshot.placementTransform(for: $0.collectionID)?.matrix } ?? matrix_identity_double4x4
                source = try Self.parts(base.inverse * mine, signs: from.map { Self.signs(of: $0.transform.scale) })
            }
            let reading = ObjectRuleSolver.read(rule.source, of: source), value = ObjectRuleSolver.value(reading, rule)
            if let warning = ObjectRuleSetup.warning(rule, now: reading) {
                notes.append(DiagnosticItem(code: Self.circleCode, severity: .warning, message: "‘\(constraint.shownName)’ on ‘\(object.name)’: \(warning)", targetEntity: object.id.uuidString))
            }
            let flip = Self.signs(of: now.scale)
            let local = try Self.parts(parent.inverse * now.matrix, signs: flip)
            wanted = try Self.parts(parent * ObjectRuleSolver.write(value, rule.result, to: local).matrix, signs: flip)
        }
        let w = constraint.influence
        return Transform(translation: now.translation + (wanted.translation - now.translation) * w, rotation: Quatd.slerp(now.rotation, wanted.rotation, t: w),
                         scale: now.scale + (wanted.scale - now.scale) * w)
    }

    private mutating func stand(_ now: Transform, _ rule: SurfaceRule, _ id: ObjectID?, _ constraint: ObjectConstraint) -> Transform {
        var result = now
        let shape = unturned ?? now.matrix, low = underside?.depth(shape) ?? 0
        guard let id else {
            var floor = rule
            floor.level = 0
            // On a level floor, riding only adds the gap to the own height.
            result.translation = ObjectRuleSolver.place(now.translation, on: rule.way == .ride ? 0 : rule.level, floor, pivot: low, low: low)
            return result
        }
        guard let ground = grounds[id], let world = worlds[id] else {
            notes.append(DiagnosticItem(code: Self.groundCode, severity: .warning, message: "‘\(constraint.shownName)’ on ‘\(object.name)’ has no effect, because ‘\(snapshot.objects[id]?.name ?? "the object")’ has no surface.",
                                        targetEntity: object.id.uuidString, suggestedAction: "Choose an object with faces, or a level floor."))
            return now
        }
        func look(_ x: Double, _ z: Double) -> GroundSurface.Hit? { ground.height(at: now.translation + SIMD3(x, 0, z), world: world, headroom: rule.headroom) }
        guard let here = look(0, 0) else {
            notes.append(DiagnosticItem(code: Self.groundCode, severity: .info, message: "‘\(object.name)’ is beside ‘\(snapshot.objects[id]?.name ?? "the ground")’ here, so it keeps its own height.",
                                        targetEntity: object.id.uuidString))
            return now
        }
        guard rule.leans || underside != nil else {
            result.translation = ObjectRuleSolver.place(now.translation, on: here.height, rule)
            return result
        }
        var normal = here.normal
        let half = rule.width / 2
        if half > 0, let east = look(half, 0), let west = look(-half, 0), let south = look(0, half), let north = look(0, -half) {
            normal = simd_cross(SIMD3(0, south.height - north.height, 2 * half), SIMD3(2 * half, east.height - west.height, 0))
        }
        normal = simd_normalize(normal.y < 0 ? -normal : normal)
        // The slope touches the underside. What leans turns its underside along, and what does not lean touches with an edge or a corner.
        // Along a wall there is no such height, so a steep slope counts as one of 80 degrees at most.
        let steepness = 1 / max(normal.y, 0.17)
        var pivot = underside.map { (rule.leans ? low : $0.depth(shape, up: normal)) * steepness } ?? 0
        // The gap of what leans is measured at a right angle to the slope, so that the sole below an ankle neither sinks in nor lifts off.
        if rule.leans { pivot += rule.gap * (steepness - 1) }
        result.translation = ObjectRuleSolver.place(now.translation, on: here.height, rule, pivot: pivot, low: low)
        // What is in the air above the ground does not lean to it.
        guard rule.leans, rule.way != .neverThrough || now.translation.y <= here.height + rule.gap + pivot else { return result }
        result.rotation = (ObjectRuleSolver.lean(to: normal) * now.rotation).normalized() ?? now.rotation
        return result
    }

    private mutating func note(_ names: [String], miss: Double) {
        let far = miss < 1 ? "\(Int((miss * 100).rounded(.up))) cm" : String(format: "%.1f m", miss)
        let quoted = names.map { "‘\($0)’" }
        let message = names.count == 1 ? "\(quoted[0]) on ‘\(object.name)’ is \(far) off here, because it cannot reach."
            : "\(quoted.dropLast().joined(separator: ", ")) and \(quoted.last!) on ‘\(object.name)’ cannot all be right here, so it stands in the middle, up to \(far) off."
        notes.append(DiagnosticItem(code: Self.conflictCode, severity: .warning, message: message, targetEntity: object.id.uuidString,
                                    suggestedAction: "Change a distance, turn one into a rope, or let the object move freely."))
    }

    static func signs(of scale: SIMD3<Double>) -> SIMD3<Double> { SIMD3(scale.x < 0 ? -1 : 1, scale.y < 0 ? -1 : 1, scale.z < 0 ? -1 : 1) }

    static func parts(_ matrix: simd_double4x4, signs: SIMD3<Double>?) throws -> Transform {
        try ConstraintEvaluator.decompose(matrix, signs: signs ?? (matrix.determinant < 0 ? SIMD3(-1, 1, 1) : .one))
    }

    /// How a bone moved from its rest, seen from the bone above it and around its own axes.
    static func motion(of link: BoneLink, in rig: SkeletonResource, _ solved: EvaluatedSkeleton) throws -> simd_double4x4 {
        guard let joint = rig.joints.first(where: { $0.id == link.jointID }), let now = solved.jointWorldMatrices[joint.id], let bind = solved.jointInverseBindMatrices[joint.id] else {
            throw PolyCoreError.invalidOperation("The bone is missing. Choose another one.")
        }
        guard let above = joint.parentJointID, let base = solved.jointWorldMatrices[above], let rest = solved.jointInverseBindMatrices[above] else {
            return bind * (solved.place?.inverse ?? matrix_identity_double4x4) * now
        }
        return (rest * bind.inverse).inverse * base.inverse * now
    }
}
