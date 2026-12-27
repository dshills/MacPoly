import Foundation
import PolyCore

/// Commands of `AutomationRegistry` for keys, curves, markers and clips. They share the reading of their settings with the animation tools.
enum AutomationAnimation {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    private static let choice: Set<String> = ["clipID", "ownerID", "curves", "keys", "fromFrame", "toFrame"]
    static let fields: [String: Set<String>] = [
        "key.move": choice.union(["frames", "value", "axes"]),
        "key.scale": choice.union(["pivotFrame", "factor"]),
        "key.handle": choice.union(["side", "axis", "slope", "weight", "aligned"]),
        "key.remove": choice,
        "curve.edit": choice.union(["operation", "interpolation", "ease", "direction", "extrapolation", "kind", "settings", "frame", "value", "vector",
                                    "channel", "boneID", "elementID", "key", "frames", "toTimeFrame", "toClipID", "toObjectID"]),
        "marker.edit": ["clipID", "operation", "markerID", "name", "frame", "cameraID", "clearCamera"],
        "clip.set": ["clipID", "name", "startFrame", "endFrame"]
    ]
    static let curveOperations = ["insert", "interpolation", "ease", "copy", "cut", "duplicate", "extrapolation", "addModifier", "clearModifiers"]

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot) throws -> Outcome? {
        guard fields[a.op] != nil else { return nil }
        guard let clipID = a.clipID ?? scene.renderSettings.activeClipID, scene.clips[clipID] != nil else {
            throw AutomationError(a.clipID == nil ? "\(a.op): the project has no active clip. Give 'clipID'." : "\(a.op): 'clipID' must name an existing clip.")
        }
        do {
            switch a.op {
            case "clip.set":
                guard let command = try scene.clipCommand(clipID: clipID, name: try a.name.map { try AutomationRegistry.name($0) }, startFrame: a.startFrame, endFrame: a.endFrame) else {
                    throw AnimationRefusal("give 'name', 'startFrame' or 'endFrame'.")
                }
                return Outcome(command: command)

            case "marker.edit":
                guard let id = a.markerID else { throw AnimationRefusal("'markerID' is missing.") }
                var request = MarkerRequest(operation: a.operation ?? "")
                request.marker = id.uuidString
                request.newID = id
                request.name = try a.name.map { try AutomationRegistry.name($0) }
                request.frame = a.frame
                request.camera = a.cameraID
                request.removesCamera = a.clearCamera ?? false
                return Outcome(command: try scene.prepare(request, clipID: clipID))

            default:
                let edit = try scene.prepare(try request(a), clipID: clipID)
                return Outcome(output: a.op == "curve.edit" ? ["skipped": edit.skipped] : [:], command: edit.command)
            }
        } catch let refusal as AnimationRefusal { throw AutomationError("\(a.op): \(refusal.message)") }
    }

    private static func request(_ a: Action) throws -> CurveRequest {
        var request = CurveRequest(operation: ["key.move": "move", "key.scale": "scaleTime", "key.handle": "handle", "key.remove": "delete"][a.op] ?? a.operation ?? "")
        request.owner = a.ownerID
        request.curves = a.curves
        request.keys = a.keys
        request.fromFrame = a.fromFrame
        request.toFrame = a.toFrame
        request.frames = a.frames
        request.value = a.value
        request.axes = a.axes
        request.pivotFrame = a.pivotFrame
        request.factor = a.factor
        request.side = a.side
        request.axis = a.axis
        request.slope = a.slope
        request.weight = a.weight
        request.aligned = a.aligned
        guard a.op == "curve.edit" else { return request }

        guard curveOperations.contains(request.operation) else { throw AnimationRefusal("use \(curveOperations.joined(separator: ", ")) for 'operation'.") }
        request.interpolation = a.interpolation
        request.ease = a.ease
        request.direction = a.direction
        request.extrapolation = a.extrapolation
        request.frame = a.frame
        guard a.value == nil || a.vector == nil else { throw AnimationRefusal("give 'value' or 'vector', not both.") }
        request.newValue = a.vector ?? a.value.map { [$0] }
        request.channel = a.channel
        request.bone = a.boneID?.uuidString
        request.element = a.elementID
        request.key = a.key
        request.toTimeFrame = a.toTimeFrame
        request.toClip = a.toClipID
        request.toObject = a.toObjectID
        if request.operation == "clearModifiers" {
            request.operation = "modifiers"
            request.modifiers = []
        } else if request.operation == "addModifier" {
            request.operation = "modifiers"
            request.keepsModifiers = true
            request.modifiers = [.init(kind: a.kind ?? "", settings: try (a.settings ?? [:]).reduce(into: [:]) { result, item in
                guard case .number(let number) = item.value else { throw AnimationRefusal("the setting '\(item.key.prefix(64))' must be a number.") }
                result[item.key] = number
            })]
        }
        return request
    }
}
