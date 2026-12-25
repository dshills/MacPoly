import Foundation
import PolyCore
import simd

/// Starts and fits rules from what is there: the present distance, the present place, the first and the last position of a movement.
/// The app and the agents' tool use the same.
public enum ObjectRuleSetup {
    public typealias Moment = BoneAttachmentMotion.Moment

    /// What a rule can follow.
    public enum Leader: Sendable, Hashable {
        case object(ObjectID)
        case bone(BoneLink)

        public init?(_ constraint: ObjectConstraint) {
            if let bone = constraint.targetBone { self = .bone(bone) } else if let id = constraint.kind.dependency { self = .object(id) } else { return nil }
        }
    }

    /// The scene at a moment, optionally without one rule.
    private static func shown(_ scene: DocumentSnapshot, _ moment: Moment, without rule: UUID? = nil, on owner: ObjectID) throws -> BoneAttachmentMotion.Shown {
        var stage = scene
        if let rule { stage.objects[owner]?.constraints.removeAll { $0.id == rule } }
        return try .init(stage, moment)
    }

    private static func world(_ leader: Leader, _ shown: BoneAttachmentMotion.Shown) throws -> simd_double4x4 {
        switch leader {
        case .object(let id): return try shown.world(id)
        case .bone(let link): return try BoneFrame.matrix(link, skeletons: [link.skeletonID: shown.skeleton(link.skeletonID)], objects: shown.plan.matrices)
        }
    }

    /// How far apart they are now, without the rule that will keep them so.
    public static func distance(_ owner: ObjectID, _ leader: Leader, without rule: UUID? = nil, in scene: DocumentSnapshot, at moment: Moment) throws -> Double {
        let now = try shown(scene, moment, without: rule, on: owner)
        return try simd_distance(now.world(owner).transformPoint(.zero), world(leader, now).transformPoint(.zero))
    }

    /// Where a movement stands now.
    public static func reading(_ kind: LinkedMovement.Channel.Kind, _ axis: Axis3D, of leader: Leader, in scene: DocumentSnapshot, at moment: Moment) throws -> Double {
        let channel = LinkedMovement.Channel(kind, axis, from: 0, to: 0)
        switch leader {
        case .bone(let link):
            guard let rig = scene.skeletons[link.skeletonID] else { throw PolyCoreError.invalidOperation("The bone is missing. Choose another one.") }
            let now = try BoneAttachmentMotion.Shown(scene, moment)
            return ObjectRuleSolver.read(channel, of: try ObjectRuleEvaluation.parts(ObjectRuleEvaluation.motion(of: link, in: rig, now.skeleton(link.skeletonID)), signs: nil))
        case .object(let id):
            guard let object = scene.objects[id] else { throw PolyCoreError.objectNotFound(id) }
            let now = try BoneAttachmentMotion.Shown(scene, moment)
            return ObjectRuleSolver.read(channel, of: try ObjectRuleEvaluation.parts(now.base(of: object).inverse * now.world(id), signs: ObjectRuleEvaluation.signs(of: object.transform.scale)))
        }
    }

    /// A new rule that fits what is shown now, so that nothing jumps where the rule allows it.
    public static func make(_ choice: ObjectRuleChoice, for owner: ObjectID, following leader: Leader?, in scene: DocumentSnapshot, at moment: Moment) throws -> ObjectConstraint {
        guard let object = scene.objects[owner] else { throw PolyCoreError.objectNotFound(owner) }
        func chosen() throws -> Leader {
            guard let leader else { throw PolyCoreError.invalidOperation("Choose what “\(object.name)” should follow.") }
            if case .object(owner) = leader { throw PolyCoreError.invalidOperation("“\(object.name)” cannot follow itself. Choose something else.") }
            return leader
        }
        func thing(_ words: String) throws -> ObjectID {
            guard case .object(let id) = try chosen() else { throw PolyCoreError.invalidOperation(words) }
            return id
        }
        let kind: ObjectConstraintKind
        switch choice {
        case .aimAt: kind = .trackTo(targetObjectID: nil, trackAxis: .negZ, upAxis: .y)
        case .matchPosition: kind = .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero)
        case .matchRotation: kind = .copyRotation(targetObjectID: nil, useX: true, useY: true, useZ: true)
        case .matchScale: kind = .copyScale(targetObjectID: nil, useX: true, useY: true, useZ: true)
        case .matchObject: kind = .rule(.match(nil))
        case .orbitAround: kind = .orbitAround(targetObjectID: nil, radius: 3, speedDegreesPerSecond: 45, axis: .y, phaseDegrees: 0)
        case .followCurve:
            let id = try thing("Choose a curve to travel along.")
            guard scene.curveSource(for: id) != nil else { throw PolyCoreError.invalidOperation("Choose a curve to travel along.") }
            return ObjectConstraint(kind: .followCurve(targetObjectID: id, speed: 0.25, phase: 0, alignToTangent: true))
        case .carriedBy:
            let id = try thing("To be carried by a bone, use Attach to Bone.")
            return ObjectConstraint(kind: .childOf(targetObjectID: id, inverse: try ChildOfMotion.inverse(snapshot: scene, target: id, clipID: moment.clipID, frame: moment.frame)))
        case .followMix: return ObjectConstraint(kind: .rule(.mix([try member(chosen(), of: owner, in: scene, at: moment)])))
        case .moveInStepWith:
            // Both start where they are. The last position is set later, and until then nothing moves.
            let source = LinkedMovement.Channel(.turn, .x, from: 0, to: 0), result = LinkedMovement.Channel(.move, .x, from: 0, to: 0)
            return try starting(ObjectConstraint(kind: .rule(.move(.init(source: source, result: result), with: nil))).following(chosen()), of: owner, in: scene, at: moment)
        case .keepDistance: kind = .rule(.distance(.init(length: try distance(owner, chosen(), in: scene, at: moment)), to: nil))
        case .stayOnSurface:
            var rule = SurfaceRule()
            let world = try BoneAttachmentMotion.Shown(scene, moment).world(owner)
            // It touches the ground at once, wherever its pivot is, and stands as wide as it is.
            if let mesh = object.kind.meshData.flatMap({ scene.meshes[$0.meshID] }), mesh.vertexCount > 0 {
                let low = mesh.bounds.min, high = mesh.bounds.max
                let corners = (0..<8).map { world.transformPoint(SIMD3($0 & 1 == 0 ? low.x : high.x, $0 & 2 == 0 ? low.y : high.y, $0 & 4 == 0 ? low.z : high.z)) }
                let across = (0..<3).map { axis in (corners.map { $0[axis] }.max() ?? 0) - (corners.map { $0[axis] }.min() ?? 0) }
                rule.width = max(0.01, min(across[0], across[2]))
            }
            guard let leader else { return ObjectConstraint(kind: .rule(.surface(rule, on: nil))) }
            guard case .object(let id) = leader, id != owner else { throw PolyCoreError.invalidOperation("Choose an object to stand on.") }
            return ObjectConstraint(kind: .rule(.surface(rule, on: id)))
        case .limitPosition: return ObjectConstraint(kind: .limitLocation(min: SIMD3(-10, 0, -10), max: SIMD3(10, 10, 10)))
        case .limitRotation: return ObjectConstraint(kind: .limitRotation(minDegrees: SIMD3(-90, -180, -90), maxDegrees: SIMD3(90, 180, 90)))
        case .limitScale:
            let size = simd_max(simd_abs(object.transform.scale), SIMD3(repeating: 1e-3))
            return ObjectConstraint(kind: .rule(.limitScale(smallest: size * 0.5, largest: size * 2)))
        }
        return try ObjectConstraint(kind: kind).following(chosen())
    }

    /// Begins a linked movement anew from where both are now. It moves nothing until the end is set.
    public static func starting(_ constraint: ObjectConstraint, of owner: ObjectID, in scene: DocumentSnapshot, at moment: Moment) throws -> ObjectConstraint {
        let first = try marking(false, constraint, of: owner, in: scene, at: moment)
        guard case .rule(.move(var rule, let target)) = first.kind else { return first }
        rule.source.end = rule.source.start
        rule.result.end = rule.result.start
        var result = first
        result.kind = .rule(.move(rule, with: target))
        return result
    }

    /// Another thing for a mix, fitted so that the object stays where it is shown now.
    public static func member(_ leader: Leader, share: Double = 1, of owner: ObjectID, rule: UUID? = nil, in scene: DocumentSnapshot, at moment: Moment) throws -> MixMember {
        guard let object = scene.objects[owner] else { throw PolyCoreError.objectNotFound(owner) }
        let now = try BoneAttachmentMotion.Shown(scene, moment), free = try shown(scene, moment, without: rule, on: owner)
        let own = try free.base(of: object).inverse * free.world(owner)
        let offset = try ChildOfInverse(affine: world(leader, now).inverse * now.world(owner) * own.inverse)
        switch leader {
        case .object(let id): return MixMember(id, share: share, offset: offset)
        case .bone(let link): return MixMember(link, share: share, offset: offset)
        }
    }

    /// Takes the present positions of both as the start or the end of a linked movement.
    public static func marking(_ end: Bool, _ constraint: ObjectConstraint, of owner: ObjectID, in scene: DocumentSnapshot, at moment: Moment) throws -> ObjectConstraint {
        guard case .rule(.move(var rule, let target)) = constraint.kind, let leader = Leader(constraint) else { throw PolyCoreError.invalidOperation("Choose what it moves along with first.") }
        let source = try reading(rule.source.kind, rule.source.axis, of: leader, in: scene, at: moment)
        // Its own position counts without the rule, or it would only repeat what the rule says.
        var stage = scene
        stage.objects[owner]?.constraints.removeAll { $0.id == constraint.id }
        let own = try reading(rule.result.kind, rule.result.axis, of: .object(owner), in: stage, at: moment)
        if end { (rule.source.end, rule.result.end) = (source, own) } else { (rule.source.start, rule.result.start) = (source, own) }
        var result = constraint
        result.kind = .rule(.move(rule, with: target))
        return result
    }

    /// Where a rule puts its object, and what stands in its way.
    public static func outcome(of id: ObjectID, in scene: DocumentSnapshot, at moment: Moment) throws -> (place: simd_double4x4, notes: [String]) {
        let now = try BoneAttachmentMotion.Shown(scene, moment)
        return try (now.world(id), (now.plan.ruleNotes[id] ?? []).map(\.message))
    }

    /// What the evaluation says about the rules of an object at the shown moment.
    public static func remarks(on owner: ObjectID, in diagnostics: [DiagnosticItem]) -> [String] {
        let codes = [ObjectRuleEvaluation.conflictCode, ObjectRuleEvaluation.groundCode, ObjectRuleEvaluation.circleCode]
        return diagnostics.filter { codes.contains($0.code) && $0.targetEntity == owner.uuidString }.map(\.message)
    }

    /// Where the ground is below an object that stands on it, and which way it faces. Nil beside the ground.
    public static func ground(_ rule: SurfaceRule, on id: ObjectID?, below place: SIMD3<Double>, in scene: DocumentSnapshot, world: simd_double4x4?, seconds: Double) -> (place: SIMD3<Double>, up: SIMD3<Double>)? {
        guard let id else { return (SIMD3(place.x, rule.level, place.z), SIMD3(0, 1, 0)) }
        guard let world, let hit = GroundSurface.of(id, in: scene, world: world, seconds: seconds)?.height(at: place, world: world, headroom: rule.headroom) else { return nil }
        return (SIMD3(place.x, hit.height, place.z), hit.normal.y < 0 ? -hit.normal : hit.normal)
    }

    /// Whether the ground is taken without the bones, nodes and modifiers that shape it on screen.
    public static func usesPlainShape(of ground: ObjectID, in scene: DocumentSnapshot) -> Bool {
        guard let data = scene.objects[ground]?.kind.meshData else { return false }
        return GroundSurface.isPlain(data) && (data.skinBinding != nil || data.geometryGraph != nil || data.modifiers.contains(where: \.enabled))
    }

    /// What someone should know about a linked movement before it surprises them.
    public static func warning(_ rule: LinkedMovement, now reading: Double? = nil) -> String? {
        if rule.passesFullCircle {
            return "A turn can only be read within one full circle, so this would jump on the way. Choose a start and an end that are less than 360° apart."
        }
        if !rule.isSet { return "Start and end are the same, so nothing would move yet. Put both in their last position, then choose Set End." }
        guard rule.source.kind == .turn, let reading else { return nil }
        let middle = (rule.source.start + rule.source.end) / 2, off = abs((reading - middle).remainder(dividingBy: 360))
        return off > 170 ? "This is close to the opposite side of the circle, where the movement starts over and the object jumps." : nil
    }
}

public extension ObjectConstraint {
    func following(_ leader: ObjectRuleSetup.Leader) -> ObjectConstraint {
        switch leader {
        case .object(let id): following(id)
        case .bone(let link): following(link)
        }
    }
}
