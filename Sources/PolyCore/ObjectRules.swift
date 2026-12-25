import Foundation
import simd

/// Keeps an object as far from another one as a rod, a rope or a bumper would.
public struct DistanceRule: Sendable, Hashable, Codable {
    public enum Way: String, Sendable, CaseIterable, Codable {
        /// Exactly this far, like a rod.
        case rod
        /// Never farther, like a rope.
        case rope
        /// Never closer, like a bumper.
        case bumper
    }
    public var way: Way
    public var length: Double
    /// The object only slides along this axis of its parent, as a piston does in its cylinder. Nil lets it move freely.
    public var slide: Axis3D?

    public init(way: Way = .rod, length: Double, slide: Axis3D? = nil) {
        self.way = way
        self.length = length
        self.slide = slide
    }
}

/// Keeps an object on the ground, or on a level floor.
public struct SurfaceRule: Sendable, Hashable, Codable {
    public enum Way: String, Sendable, CaseIterable, Codable {
        case rest
        /// Free above it, and never below.
        case neverThrough
        /// Keeps its own ups and downs, so that a walking foot still lifts.
        case ride
    }
    public var way: Way
    /// The space between the underside of the object and the surface. 0 touches. Things without a shape are measured from their pivot,
    /// and what leans at a right angle to the slope.
    public var gap: Double
    /// The height of the floor when no object is chosen. For `ride`, also the height that the own ups and downs are counted from.
    public var level: Double
    /// Turns the object's up to the slope.
    public var leans: Bool
    /// How wide it stands. The slope is taken over this width, so that it turns gently from one face to the next.
    public var width: Double
    /// Surfaces higher than this above the object are passed by, such as the roof over someone in a house. Nil takes the highest one.
    public var headroom: Double?

    public init(way: Way = .rest, gap: Double = 0, level: Double = 0, leans: Bool = false, width: Double = 0.1, headroom: Double? = nil) {
        self.way = way
        self.gap = gap
        self.level = level
        self.leans = leans
        self.width = width
        self.headroom = headroom
    }
}

/// One movement drives another: from `source.start` to `source.end`, the object goes from `result.start` to `result.end`.
public struct LinkedMovement: Sendable, Hashable, Codable {
    /// A movement along an axis of the parent in meters, around an own axis in degrees, or a size. Bones count from their rest.
    public struct Channel: Sendable, Hashable, Codable {
        public enum Kind: String, Sendable, CaseIterable, Codable { case move, turn, size }
        public var kind: Kind
        public var axis: Axis3D
        public var start: Double
        public var end: Double

        public init(_ kind: Kind, _ axis: Axis3D, from start: Double, to end: Double) {
            self.kind = kind
            self.axis = axis
            self.start = start
            self.end = end
        }
    }
    public var source: Channel
    public var result: Channel
    /// Goes on in the same proportion before the start and after the end.
    public var goesOn: Bool

    public init(source: Channel, result: Channel, goesOn: Bool = false) {
        self.source = source
        self.result = result
        self.goesOn = goesOn
    }

    /// Until the start and the end differ, it moves nothing.
    public var isSet: Bool { abs(source.end - source.start) > 1e-9 }

    /// A place tells a turn only within one full circle, so a longer way cannot be followed.
    public var passesFullCircle: Bool { source.kind == .turn && abs(source.end - source.start) >= 360 }
}

/// One of several things that an object follows together.
public struct MixMember: Sendable, Hashable, Codable {
    /// Either an object or a bone.
    public var objectID: ObjectID?
    public var bone: BoneLink?
    /// Shares count in proportion to each other.
    public var share: Double
    /// Cancels the place of the thing at the moment it was chosen, so that nothing jumps.
    public var offset: ChildOfInverse

    public init(_ objectID: ObjectID, share: Double = 1, offset: ChildOfInverse = .identity) {
        (self.objectID, bone, self.share, self.offset) = (objectID, nil, share, offset)
    }

    public init(_ bone: BoneLink, share: Double = 1, offset: ChildOfInverse = .identity) {
        (objectID, self.bone, self.share, self.offset) = (nil, bone, share, offset)
    }

    /// The object that has to be placed first. A bone also needs its skeleton.
    public var dependency: ObjectID? { objectID ?? bone?.characterID }
}

/// Rules between objects. A rule that follows a bone keeps it in `ObjectConstraint.targetBone`, and its object is nil.
public enum ObjectRule: Sendable, Hashable, Codable {
    public static let mostMembers = 8

    case distance(DistanceRule, to: ObjectID?)
    case surface(SurfaceRule, on: ObjectID?)
    /// Place, turn and size together.
    case match(ObjectID?)
    case limitScale(smallest: SIMD3<Double>?, largest: SIMD3<Double>?)
    case mix([MixMember])
    case move(LinkedMovement, with: ObjectID?)

    /// The object it follows. A mix has several.
    public var target: ObjectID? {
        switch self {
        case .distance(_, let id), .surface(_, let id), .match(let id), .move(_, let id): id
        case .limitScale, .mix: nil
        }
    }

    public var members: [MixMember] {
        if case .mix(let members) = self { return members }
        return []
    }

    /// Whether a bone can take the place of the object.
    var canTargetBone: Bool {
        switch self {
        case .distance, .match, .move: true
        case .surface, .limitScale, .mix: false
        }
    }

    /// It can do nothing until someone chooses what it follows. A surface without an object is a level floor.
    public var waits: Bool {
        switch self {
        case .distance, .match, .move: target == nil
        case .mix(let members): members.isEmpty
        case .surface, .limitScale: false
        }
    }

    public func targeting(_ id: ObjectID?) -> ObjectRule {
        switch self {
        case .distance(let rule, _): .distance(rule, to: id)
        case .surface(let rule, _): .surface(rule, on: id)
        case .match: .match(id)
        case .move(let rule, _): .move(rule, with: id)
        case .limitScale, .mix: self
        }
    }

    public var displayName: String {
        switch self {
        case .distance: "Keep a Distance"
        case .surface: "Stay on a Surface"
        case .match: "Match Another Object"
        case .limitScale: "Limit Scale"
        case .mix: "Follow a Mix"
        case .move: "Move in Step With"
        }
    }

    public var schemaName: String {
        switch self {
        case .distance: "keepDistance"
        case .surface: "stayOnSurface"
        case .match: "matchObject"
        case .limitScale: "limitScale"
        case .mix: "followMix"
        case .move: "moveInStepWith"
        }
    }

    /// Refuses numbers that no scene can use.
    public func validate() throws {
        func check(_ isGood: Bool, _ message: String) throws { if !isGood { throw PolyCoreError.invalidOperation(message) } }
        func fits(_ values: Double...) -> Bool { values.allSatisfy { $0.isFinite && abs($0) <= 1e6 } }
        switch self {
        case .distance(let rule, _): try check(fits(rule.length) && rule.length >= 0, "Give a distance from 0 to 1,000,000 m.")
        case .surface(let rule, _):
            try check(fits(rule.gap, rule.level, rule.width, rule.headroom ?? 0) && rule.width >= 0 && (rule.headroom ?? 0) >= 0,
                      "Heights and widths have to be ordinary numbers, and a width or headroom cannot be negative.")
        case .match: break
        case .limitScale(let smallest, let largest):
            for size in [smallest, largest].compactMap({ $0 }) {
                try check(fits(size.x, size.y, size.z) && size.min() > 0, "Sizes have to be greater than 0.")
            }
            if let smallest, let largest {
                try check((0..<3).allSatisfy { smallest[$0] <= largest[$0] }, "The smallest size is above the largest one.")
            }
        case .mix(let members):
            try check(members.count <= Self.mostMembers, "A mix follows up to \(Self.mostMembers) things.")
            try check(members.allSatisfy { fits($0.share) && $0.share >= 0 && ($0.objectID == nil) != ($0.bone == nil) && $0.offset.values.allSatisfy(\.isFinite) },
                      "Each part of a mix is one object or one bone, with a share of 0 or more.")
        case .move(let rule, _):
            for channel in [rule.source, rule.result] {
                try check(fits(channel.start, channel.end), "The start and the end have to be ordinary numbers.")
            }
        }
    }
}

public extension ObjectConstraintKind {
    var rule: ObjectRule? {
        if case .rule(let rule) = self { return rule }
        return nil
    }

    /// Constraints whose influence can have keys, so that they take hold and let go on cue.
    var influenceTakesKeys: Bool { carriesObject || rule != nil }
}

public extension ObjectConstraint {
    /// Every bone it follows: the one that holds it, its target, or several in a mix.
    var links: [BoneLink] { bone.map { [$0] } ?? kind.rule?.members.compactMap(\.bone) ?? [] }

    /// Every object that has to be placed first.
    var dependencies: [ObjectID] { dependency.map { [$0] } ?? kind.rule?.members.compactMap(\.dependency) ?? [] }

    /// The same constraint with other bones, or nil when none is left that it could follow. Nil takes a bone out.
    func mappingBones(_ map: (BoneLink) -> BoneLink?) -> ObjectConstraint? {
        var result = self
        if var attachment = kind.attachment {
            guard let link = map(attachment.bone) else { return nil }
            attachment.bone = link
            result.kind = .attachToBone(attachment)
        } else if let targetBone {
            guard let link = map(targetBone) else { return nil }
            result.targetBone = link
        } else if case .rule(.mix(let members)) = kind {
            let left = members.compactMap { member -> MixMember? in
                guard let bone = member.bone else { return member }
                var next = member
                next.bone = map(bone)
                return next.bone == nil ? nil : next
            }
            guard !left.isEmpty || members.isEmpty else { return nil }
            result.kind = .rule(.mix(left))
        }
        return result
    }

    /// The same for the things a mix follows. Nil when none is left.
    func keepingMembers(_ stays: (MixMember) -> Bool) -> ObjectConstraint? {
        guard case .rule(.mix(let members)) = kind else { return self }
        let left = members.filter(stays)
        guard !left.isEmpty || members.isEmpty else { return nil }
        var result = self
        result.kind = .rule(.mix(left))
        return result
    }
}

extension ObjectConstraintKind {
    /// A rule between copies follows the copy. Bones are linked by `linkAttachments`.
    func ruleRemapped(_ map: [ObjectID: ObjectID]) -> ObjectConstraintKind {
        guard case .rule(let rule) = self else { return self }
        guard case .mix(var members) = rule else { return .rule(rule.targeting(rule.target.map { map[$0] ?? $0 })) }
        for i in members.indices { members[i].objectID = members[i].objectID.map { map[$0] ?? $0 } }
        return .rule(.mix(members))
    }
}

public extension DocumentSnapshot {
    /// Whether anything here is unknown to versions before the rules between objects. Circling a bone came with them.
    var usesObjectRules: Bool {
        objects.values.contains { object in
            object.constraints.contains { constraint in
                if case .orbitAround = constraint.kind { return constraint.targetBone != nil }
                return constraint.kind.rule != nil
            }
        }
    }
}

public extension SceneObject {
    var hasRules: Bool { constraints.contains { $0.kind.rule != nil } }
}
