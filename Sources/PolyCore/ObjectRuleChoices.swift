import Foundation

/// What the inspector's Add menu and the command search offer, in the words that people read.
/// Projects, tools and scripts keep the stored names, such as Track To.
public enum ObjectRuleChoice: String, Sendable, CaseIterable, Identifiable {
    case aimAt, matchObject, matchPosition, matchRotation, matchScale, followMix, moveInStepWith, orbitAround, followCurve
    case carriedBy, keepDistance, stayOnSurface
    case limitPosition, limitRotation, limitScale

    public enum Group: String, Sendable, CaseIterable, Identifiable {
        case follow = "Follow", hold = "Hold", limit = "Limit"
        public var id: String { rawValue }
        public var choices: [ObjectRuleChoice] { ObjectRuleChoice.allCases.filter { $0.group == self } }
    }

    /// What it needs before it can start.
    public enum Target: Sendable { case nothing, object, objectOrBone, curve }

    public var id: String { rawValue }
    public var commandID: String { "rule.\(rawValue)" }
    public init?(commandID: String) {
        guard let match = Self.allCases.first(where: { $0.commandID == commandID }) else { return nil }
        self = match
    }

    public var group: Group {
        switch self {
        case .aimAt, .matchObject, .matchPosition, .matchRotation, .matchScale, .followMix, .moveInStepWith, .orbitAround, .followCurve: .follow
        case .carriedBy, .keepDistance, .stayOnSurface: .hold
        case .limitPosition, .limitRotation, .limitScale: .limit
        }
    }

    public var target: Target {
        switch self {
        case .limitPosition, .limitRotation, .limitScale: .nothing
        case .carriedBy, .stayOnSurface: .object
        case .followCurve: .curve
        default: .objectOrBone
        }
    }

    public var title: String {
        switch self {
        case .aimAt: "Aim At"
        case .matchObject: "Match Another Object"
        case .matchPosition: "Match Position"
        case .matchRotation: "Match Rotation"
        case .matchScale: "Match Scale"
        case .followMix: "Follow a Mix"
        case .moveInStepWith: "Move in Step With"
        case .orbitAround: "Orbit Around"
        case .followCurve: "Follow a Curve"
        case .carriedBy: "Carried By"
        case .keepDistance: "Keep a Distance"
        case .stayOnSurface: "Stay on a Surface"
        case .limitPosition: "Limit Position"
        case .limitRotation: "Limit Rotation"
        case .limitScale: "Limit Scale"
        }
    }

    public var help: String {
        switch self {
        case .aimAt: "Keep pointing at something, such as a lamp at a face."
        case .matchObject: "Take the place, turn and size of something else."
        case .matchPosition: "Be where something else is."
        case .matchRotation: "Turn the way something else turns."
        case .matchScale: "Grow and shrink with something else."
        case .followMix: "Follow several things together, such as a ball between two hands."
        case .moveInStepWith: "One movement drives another, such as a lid that opens a latch."
        case .orbitAround: "Circle around something."
        case .followCurve: "Travel along a curve."
        case .carriedBy: "Move with something else without being its part."
        case .keepDistance: "Stay as far away as a rod, a rope or a bumper would keep it."
        case .stayOnSurface: "Stand on the ground, also when it is uneven. A character's foot follows the height of the ground, but does not tilt with the slope."
        case .limitPosition: "Stay inside a box."
        case .limitRotation: "Turn only so far."
        case .limitScale: "Grow and shrink only so far."
        }
    }

    /// Other words that people search for, among them the names before.
    public var otherNames: String {
        switch self {
        case .aimAt: "Track To, look at, point at"
        case .matchObject: "Copy Transforms, constraint"
        case .matchPosition: "Copy Location, place"
        case .matchRotation: "Copy Rotation"
        case .matchScale: "Copy Scale"
        case .followMix: "Armature, average, between"
        case .moveInStepWith: "Transformation, driver, gear, hinge"
        case .orbitAround: "Orbit Around Target, circle"
        case .followCurve: "Follow Curve, Follow Path"
        case .carriedBy: "Child Of, parent"
        case .keepDistance: "Limit Distance, piston, rod, rope"
        case .stayOnSurface: "Shrinkwrap, Floor, ground, foot"
        case .limitPosition: "Limit Location, place, clamp"
        case .limitRotation: "turn, angle, clamp"
        case .limitScale: "size, clamp"
        }
    }

    public var symbol: String {
        switch self {
        case .aimAt: "scope"
        case .matchObject: "square.on.square"
        case .matchPosition: "mappin.and.ellipse"
        case .matchRotation: "arrow.triangle.2.circlepath"
        case .matchScale: "arrow.up.left.and.arrow.down.right"
        case .followMix: "circle.hexagongrid"
        case .moveInStepWith: "gearshape.2"
        case .orbitAround: "circle.dotted"
        case .followCurve: "scribble"
        case .carriedBy: "shippingbox"
        case .keepDistance: "ruler"
        case .stayOnSurface: "square.3.layers.3d.down.right"
        case .limitPosition: "cube.transparent"
        case .limitRotation: "angle"
        case .limitScale: "arrow.up.and.down.square"
        }
    }

    public init?(_ kind: ObjectConstraintKind) {
        switch kind {
        case .childOf: self = .carriedBy
        case .attachToBone, .followPath: return nil
        case .trackTo: self = .aimAt
        case .copyLocation: self = .matchPosition
        case .copyRotation: self = .matchRotation
        case .copyScale: self = .matchScale
        case .limitLocation: self = .limitPosition
        case .limitRotation: self = .limitRotation
        case .orbitAround: self = .orbitAround
        case .followCurve: self = .followCurve
        case .rule(let rule):
            switch rule {
            case .distance: self = .keepDistance
            case .surface: self = .stayOnSurface
            case .match: self = .matchObject
            case .limitScale: self = .limitScale
            case .mix: self = .followMix
            case .move: self = .moveInStepWith
            }
        }
    }
}

public extension ObjectConstraint {
    /// The name to show. One that nobody changed reads as in the Add menu, while the project keeps the stored one.
    var shownName: String {
        guard name == kind.displayName else { return name }
        if case .followPath = kind { return "Follow a Path" }
        return ObjectRuleChoice(kind)?.title ?? name
    }
}
