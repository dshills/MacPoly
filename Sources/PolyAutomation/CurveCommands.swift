import Foundation
import PolyCore

/// What the curve commands need to know to say whether they can run.
public struct CurveSituation: Sendable, Hashable {
    /// Points of the active curve object. Zero when it is something else.
    public var pointCount = 0
    /// Points chosen on the canvas, themselves or through a handle.
    public var chosen: Set<Int> = []
    /// Points whose own mark is chosen, not only a handle.
    public var chosenPoints = 0
    public var isClosed = false
    public var basis = CurveSource.Basis.bezier
    /// The canvas shows points and handles of the active curve.
    public var isEditing = false
    public var isDrawing = false
    /// Curve and text objects in the selection, the active one included.
    public var selectedCurves = 0
    public var selectedTexts = 0

    public init() {}

    public var isCurve: Bool { pointCount > 0 }
    /// Only ends of an open curve are chosen.
    public var choseOnlyEnds: Bool { !isClosed && !chosen.isEmpty && chosen.allSatisfy { $0 == 0 || $0 == pointCount - 1 } }
}

public enum CurveCommand: String, CaseIterable, Sendable {
    case draw = "curve.draw"
    case drawPiece = "curve.drawPiece"
    case extend = "curve.extrude"
    case insert = "curve.insert"
    case delete = "curve.delete"
    case split = "curve.split"
    case join = "curve.join"
    case close = "curve.toggleClosed"
    case reverse = "curve.reverse"
    case radius = "curve.radius"
    case tilt = "curve.tilt"
    case smooth = "curve.handles.smooth"
    case aligned = "curve.handles.aligned"
    case free = "curve.handles.free"
    case straight = "curve.handles.straight"
    case useAsProfile = "curve.useAsProfile"
    case textOnCurve = "curve.textOnCurve"

    public var title: String {
        switch self {
        case .draw: "Draw Curve"
        case .drawPiece: "Draw Things"
        case .extend: "Extend Curve"
        case .insert: "Insert Curve Point"
        case .delete: "Delete Curve Points"
        case .split: "Split Curve"
        case .join: "Join Curves"
        case .close: "Close or Open Curve"
        case .reverse: "Reverse Curve"
        case .radius: "Change Point Thickness"
        case .tilt: "Tilt Curve Points"
        case .smooth: "Smooth Handles"
        case .aligned: "Aligned Handles"
        case .free: "Free Handles"
        case .straight: "Straight Handles"
        case .useAsProfile: "Use Curve as Profile"
        case .textOnCurve: "Put Text on Curve"
        }
    }

    public var tooltip: String {
        switch self {
        case .drawPiece: "Drag across a model, and a rope, a vine or a fence grows on it."
        case .draw: "Draw a new curve in the canvas, point by point or freehand."
        case .extend: "Pull a new point out of the chosen end."
        case .insert: "Add a point after the chosen one, or between two neighbours, without changing the shape."
        case .delete: "Remove the chosen points and close the gap."
        case .split: "Cut the curve in two at the chosen point. A closed curve opens there."
        case .join: "Connect the nearest ends of two curves, or both ends of one curve."
        case .close: "Connect the last point to the first, or take that connection away."
        case .reverse: "Run the same path the other way."
        case .radius: "Make the curve thicker or thinner at the chosen points."
        case .tilt: "Turn the profile around the path at the chosen points."
        case .smooth: "Handles find a smooth direction by themselves and follow when points move."
        case .aligned: "Both handles stay in one line, each with its own length."
        case .free: "Each handle moves alone, for sharp bends."
        case .straight: "Handles point at the neighbours, for straight sides and corners."
        case .useAsProfile: "Give the active curve the shape of the other selected curve. It follows when that curve changes."
        case .textOnCurve: "Run the selected text along the selected curve. It follows when the curve changes."
        }
    }

    /// The canvas handles these keys. Letters that mesh commands share, such as E, are not listed twice.
    var shortcut: KeyShortcut? {
        switch self {
        case .radius: KeyShortcut(key: "s", modifiers: [.option])
        case .tilt: KeyShortcut(key: "t", modifiers: [.control])
        default: nil
        }
    }

    public var handle: CurveHandle? {
        switch self {
        case .smooth: .smooth
        case .aligned: .aligned
        case .free: .free
        case .straight: .straight
        default: nil
        }
    }

    /// Why the command cannot run now, with what to do about it. Nil when it can.
    public func obstacle(_ now: CurveSituation) -> String? {
        if now.isDrawing { return [.draw, .drawPiece].contains(self) ? nil : "Finish the drawing first." }
        switch self {
        case .draw, .drawPiece: return nil
        case .useAsProfile:
            return now.isCurve && now.selectedCurves == 2 ? nil
                : "Select two curves: first the one with the shape, then the one that gets it."
        case .textOnCurve:
            return now.selectedCurves == 1 && now.selectedTexts == 1 ? nil : "Select one text and one curve."
        case .join:
            if now.isCurve, now.isClosed { return "This curve is closed and has no ends to join." }
            guard now.isEditing else { return now.isCurve && now.selectedCurves == 2 ? nil : "Select two curves to join." }
            guard now.chosen == [0, now.pointCount - 1] else { return "Choose both ends of this curve. To join two curves, leave Edit mode and select both." }
            return now.pointCount < 3 ? "A closed curve needs three points." : nil
        case .close:
            guard now.isCurve else { return "Select a curve first." }
            return !now.isClosed && now.pointCount < 3 ? "A closed curve needs three points." : nil
        case .reverse: return now.isCurve ? nil : "Select a curve first."
        default: break
        }
        guard now.isCurve else { return "Select a curve and edit its points first." }
        guard !now.chosen.isEmpty else { return now.isEditing ? "Click a point of the curve first." : "Edit the points of the curve and click one first." }
        switch self {
        case .extend:
            if now.isClosed { return "A closed curve has no end to extend. Open it first, or insert a point." }
            return now.choseOnlyEnds ? nil : "Choose only the first or last point to extend."
        case .delete:
            if now.chosenPoints == 0 { return "Choose the point itself. A handle cannot be deleted alone." }
            let least = now.isClosed ? 3 : 2
            return now.pointCount - now.chosenPoints < least ? "A curve needs \(least == 3 ? "three points while it is closed" : "two points"). Delete the whole object instead." : nil
        case .split:
            guard now.chosen.count == 1 else { return "Choose one point to split at." }
            return now.choseOnlyEnds ? "Choose a point between the two ends." : nil
        case .smooth, .aligned, .free, .straight:
            return now.basis == .bezier ? nil : "Only Bézier curves have handles. Change the curve type first."
        default: return nil
        }
    }
}

extension CommandRegistry {
    func registerCurveCommands(requireEditable: @escaping AvailabilityEvaluator) {
        for command in CurveCommand.allCases {
            register(CommandDescriptor(id: command.rawValue, title: command.title, category: "Curve", tooltip: command.tooltip,
                                       scope: .viewport, defaultShortcut: command.shortcut, menuPath: "Curve > \(command.title)")) { ctx in
                if case .disabled(let reason) = requireEditable(ctx) { return .disabled(reason: reason) }
                return command.obstacle(ctx.curve).map { .disabled(reason: $0) } ?? .enabled
            }
        }
    }

    /// Mesh commands would act on the tube around a curve, which is made again with every change.
    static func curveObstacle(_ command: CommandDescriptor, _ context: CommandContext) -> String? {
        guard context.curve.isEditing, command.id != "model.extrude",
              command.category == "Modeling" || command.id.hasPrefix("edit.domain.") else { return nil }
        return command.id.hasPrefix("edit.domain.") ? "A curve has points only. Click them in the canvas."
            : "\(command.title) works on meshes. Convert a copy of the curve to a mesh first."
    }
}
