import Foundation

/// What the inspector's Add menu and the command search offer, in the words that people read.
/// Projects, tools and scripts keep the stored names, such as Track To.
public enum ObjectRuleChoice: String, Sendable, CaseIterable, Identifiable {
    case aimAt, matchObject, matchPlace, matchTurn, matchSize, followMix, moveAlongWith, orbitAround, followCurve
    case carriedBy, keepDistance, stayOnSurface
    case limitPlace, limitTurn, limitSize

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
        case .aimAt, .matchObject, .matchPlace, .matchTurn, .matchSize, .followMix, .moveAlongWith, .orbitAround, .followCurve: .follow
        case .carriedBy, .keepDistance, .stayOnSurface: .hold
        case .limitPlace, .limitTurn, .limitSize: .limit
        }
    }

    public var target: Target {
        switch self {
        case .limitPlace, .limitTurn, .limitSize: .nothing
        case .carriedBy, .stayOnSurface: .object
        case .followCurve: .curve
        default: .objectOrBone
        }
    }

    public var title: String {
        switch self {
        case .aimAt: "Aim At"
        case .matchObject: "Match Another Object"
        case .matchPlace: "Match Place"
        case .matchTurn: "Match Turn"
        case .matchSize: "Match Size"
        case .followMix: "Follow a Mix"
        case .moveAlongWith: "Move Along With"
        case .orbitAround: "Orbit Around"
        case .followCurve: "Follow Curve"
        case .carriedBy: "Carried By"
        case .keepDistance: "Keep a Distance"
        case .stayOnSurface: "Stay on a Surface"
        case .limitPlace: "Limit Place"
        case .limitTurn: "Limit Turn"
        case .limitSize: "Limit Size"
        }
    }

    public var help: String {
        switch self {
        case .aimAt: "Keep pointing at something, such as a lamp at a face."
        case .matchObject: "Take the place, turn and size of something else."
        case .matchPlace: "Be where something else is."
        case .matchTurn: "Turn the way something else turns."
        case .matchSize: "Grow and shrink with something else."
        case .followMix: "Follow several things together, such as a ball between two hands."
        case .moveAlongWith: "One movement drives another, such as a lid that opens a latch."
        case .orbitAround: "Circle around something."
        case .followCurve: "Travel along a curve."
        case .carriedBy: "Move with something else without being its part."
        case .keepDistance: "Stay as far away as a rod, a rope or a bumper would keep it."
        case .stayOnSurface: "Stand on the ground, also when it is uneven."
        case .limitPlace: "Stay inside a box."
        case .limitTurn: "Turn only so far."
        case .limitSize: "Grow and shrink only so far."
        }
    }

    /// Other words that people search for, among them the names before.
    public var otherNames: String {
        switch self {
        case .aimAt: "Track To, look at, point at"
        case .matchObject: "Copy Transforms, constraint"
        case .matchPlace: "Copy Location, position"
        case .matchTurn: "Copy Rotation"
        case .matchSize: "Copy Scale"
        case .followMix: "Armature, average, between"
        case .moveAlongWith: "Transformation, driver, gear, hinge"
        case .orbitAround: "Orbit Around Target, circle"
        case .followCurve: "Follow Path"
        case .carriedBy: "Child Of, parent"
        case .keepDistance: "Limit Distance, piston, rod, rope"
        case .stayOnSurface: "Shrinkwrap, Floor, ground, foot"
        case .limitPlace: "Limit Location, clamp"
        case .limitTurn: "Limit Rotation, clamp"
        case .limitSize: "Limit Scale, clamp"
        }
    }

    public var symbol: String {
        switch self {
        case .aimAt: "scope"
        case .matchObject: "square.on.square"
        case .matchPlace: "mappin.and.ellipse"
        case .matchTurn: "arrow.triangle.2.circlepath"
        case .matchSize: "arrow.up.left.and.arrow.down.right"
        case .followMix: "circle.hexagongrid"
        case .moveAlongWith: "gearshape.2"
        case .orbitAround: "circle.dotted"
        case .followCurve: "scribble"
        case .carriedBy: "shippingbox"
        case .keepDistance: "ruler"
        case .stayOnSurface: "square.3.layers.3d.down.right"
        case .limitPlace: "cube.transparent"
        case .limitTurn: "angle"
        case .limitSize: "arrow.up.and.down.square"
        }
    }

    public init?(_ kind: ObjectConstraintKind) {
        switch kind {
        case .childOf: self = .carriedBy
        case .attachToBone, .followPath: return nil
        case .trackTo: self = .aimAt
        case .copyLocation: self = .matchPlace
        case .copyRotation: self = .matchTurn
        case .copyScale: self = .matchSize
        case .limitLocation: self = .limitPlace
        case .limitRotation: self = .limitTurn
        case .orbitAround: self = .orbitAround
        case .followCurve: self = .followCurve
        case .rule(let rule):
            switch rule {
            case .distance: self = .keepDistance
            case .surface: self = .stayOnSurface
            case .match: self = .matchObject
            case .limitSize: self = .limitSize
            case .mix: self = .followMix
            case .move: self = .moveAlongWith
            }
        }
    }
}

public extension ObjectConstraint {
    /// The name to show. One that nobody changed reads as in the Add menu, while the project keeps the stored one.
    var shownName: String { name == kind.displayName ? ObjectRuleChoice(kind)?.title ?? name : name }
}
