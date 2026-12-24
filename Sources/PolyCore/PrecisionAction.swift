import Foundation

/// Commands for snapping, for the directions and turning point of Move, Rotate and Scale, and for the anchor.
public enum PrecisionAction: String, CaseIterable, Sendable {
    case toggleSnapping = "snap.toggle"
    case directionsWorld = "directions.world"
    case directionsObject = "directions.local"
    case directionsParent = "directions.parent"
    case directionsSurface = "directions.normal"
    case directionsView = "directions.view"
    case directionsAnchor = "directions.cursor"
    case directionsKept = "directions.custom"
    case keepDirections = "directions.keep"
    case turnMiddle = "turn.median"
    case turnBox = "turn.bounds"
    case turnEach = "turn.individualOrigins"
    case turnLast = "turn.activeElement"
    case turnAnchor = "turn.cursor3D"
    case placeAnchor = "anchor.place"
    case anchorToSelection = "anchor.toSelection"
    case anchorToCenter = "anchor.toCenter"
    case selectionToAnchor = "anchor.moveSelection"

    public var title: String {
        switch self {
        case .toggleSnapping: "Snapping"
        case .directionsWorld: "Follow the World"
        case .directionsObject: "Follow the Object"
        case .directionsParent: "Follow the Parent"
        case .directionsSurface: "Follow the Selected Surface"
        case .directionsView: "Follow the View"
        case .directionsAnchor: "Follow the Anchor"
        case .directionsKept: "Follow the Kept Directions"
        case .keepDirections: "Keep the Selection’s Directions"
        case .turnMiddle: "Turn Around the Middle"
        case .turnBox: "Turn Around the Middle of Its Box"
        case .turnEach: "Turn Each Around Its Own Center"
        case .turnLast: "Turn Around the Last Selected"
        case .turnAnchor: "Turn Around the Anchor"
        case .placeAnchor: "Place Anchor…"
        case .anchorToSelection: "Anchor to Selection"
        case .anchorToCenter: "Anchor to World Center"
        case .selectionToAnchor: "Move Selection to Anchor"
        }
    }

    public var tooltip: String {
        switch self {
        case .toggleSnapping: "Make things jump into place as you move, turn or resize them."
        case .directionsWorld, .directionsObject, .directionsParent, .directionsSurface, .directionsView, .directionsAnchor, .directionsKept:
            "Choose the directions of Move, Rotate and Scale."
        case .keepDirections: "Remember the directions of the selection, and use them for Move, Rotate and Scale."
        case .turnMiddle, .turnBox, .turnEach, .turnLast, .turnAnchor: "Choose the point that Rotate and Scale work around."
        case .placeAnchor: "Click a point or a surface to put the anchor there."
        case .anchorToSelection: "Put the anchor in the middle of the selection, with its directions."
        case .anchorToCenter: "Put the anchor back at the center of the world."
        case .selectionToAnchor: "Move the selection so that its turning point lands on the anchor."
        }
    }

    public var space: TransformSpace? {
        rawValue.hasPrefix("directions.") ? TransformSpace(rawValue: String(rawValue.dropFirst(11))) : nil
    }

    public var pivot: PivotMode? {
        rawValue.hasPrefix("turn.") ? PivotMode(rawValue: String(rawValue.dropFirst(5))) : nil
    }
}
