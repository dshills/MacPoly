import Foundation
import PolyCore
import PolyEvaluation

/// The hands of a character for agents.
extension MCPToolRegistry {
    static let handSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let poses = HandPose.Ready.allCases.map(\.rawValue)
        return [MCPToolSchema(
            name: "character_hands",
            description: "Pose the fingers of a character, or close its hands around an object until every finger touches it. Needs a bone for every finger joint: characters from character_add with detail medium or more, and most imported ones. "
                + "With grip the palm goes to the object first, so attaching the object to one hand and gripping it with side both is enough for a hold with two hands. One undo step.",
            inputSchema: S.object(properties: [
                "character": S.string("Name or UUID of the character or its armature."),
                "side": S.string("Which hand. Default both. With grip, a hand that is not near the object only takes the pose.", enumValues: HandRequest.Side.allCases.map(\.rawValue)),
                "pose": S.string("The pose to begin with. hip lays the palm on the side of the waist, on the body or the clothes there, with the elbow out and the fingers forward, hold a hand around a handle, pinch the tips of thumb and index finger together, rest the flat hand as built. Default relaxed, or hold with grip.", enumValues: poses),
                "toward": S.string("A second pose to blend with.", enumValues: poses), "amount": S.number("How far to go toward it, 0 to 1. Default 0.5."),
                "curl": S.number("On top of the pose: -1 opens the fingers, 1 closes them to a fist. Default 0."),
                "spread": S.number("-1 presses the fingers together, 1 fans them out. Default 0."),
                "thumb": S.number("-1 moves the thumb out to the side, 1 in over the palm. Default 0."),
                "grip": S.string("Name or UUID of the object to close around, such as a hammer. In a clip each finger stays on it while it moves."),
                "grasp": S.string("With grip: how to hold it. pinch takes it between the tips of thumb and index finger, for cards, letters, flowers, needles, keys or a cup by its handle. between takes it between index and middle finger. around closes the whole hand. "
                    + "The free fingers stay loose, and curl and spread move only them. Default auto: pinch for what is thinner than about a centimeter, otherwise around.", enumValues: HandGrasp.allCases.map(\.rawValue)),
                "wrist": S.boolean("With grip: bring palm and object together first. What the hand carries settles into its palm and keeps its direction: the hand turns to it. To anything else within reach the hand moves and turns with its arm, such as the second hand on a hammer. With pose hip: move the arm so that the hand rests there, in the clip, or in the still pose without one. Default true. false moves only the fingers."),
                "clip": S.string("Animation name or UUID. Without it the pose holds everywhere: in the still pose and in every clip that moves these fingers."),
                "frame": S.integer("With clip: set a key only at this frame, to open or close the hand over time. Without it the pose holds for the whole clip.")
            ], required: ["character"]))]
    }()

    func handleHands(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SETTING", message: message + " Nothing was changed.") }
        let known = Self.handSchemas[0].inputSchema
        if let problem = Self.mistyped(.object(args), known, "arguments") { throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.") }
        let names = known.objectValue?["properties"]?.objectValue ?? [:]
        if let stray = args.keys.sorted().first(where: { names[$0] == nil }) { throw refused("character_hands has no setting '\(stray)'. Use \(names.keys.sorted().joined(separator: ", ")).") }
        let scene = await host.readSnapshot(), name = try requireString("character", in: args), rig: SkeletonID
        if let found = scene.skeletons.values.first(where: { $0.id.uuidString.lowercased() == name.lowercased() || $0.name.lowercased() == name.lowercased() }) { rig = found.id } else {
            let object = try resolveObject(name, in: scene)
            guard let own = object.kind.meshData?.skinBinding?.skeletonID else { throw refused("‘\(object.name)’ follows no armature.") }
            rig = own
        }
        func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ key: String) throws -> T? where T.RawValue == String {
            guard let text = args[key]?.stringValue else { return nil }
            guard let value = T(rawValue: text) else { throw refused("'\(text)' is no \(key). Use \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return value
        }
        let grip = try args["grip"]?.stringValue.map { try resolveObject($0, in: scene).id }
        let request = HandRequest(skeletonID: rig, side: try choice(HandRequest.Side.self, "side") ?? .both, pose: try choice(HandPose.Ready.self, "pose") ?? (grip == nil ? .relaxed : .hold),
                                  toward: try choice(HandPose.Ready.self, "toward"), amount: args["amount"]?.doubleValue ?? 0.5,
                                  curl: args["curl"]?.doubleValue ?? 0, spread: args["spread"]?.doubleValue ?? 0, thumb: args["thumb"]?.doubleValue ?? 0,
                                  gripID: grip, movesWrist: args["wrist"]?.boolValue ?? true, clipID: try args["clip"]?.stringValue.map { try resolveClip($0, in: scene).id }, frame: args["frame"]?.intValue.map { Int($0) },
                                  grasp: try choice(HandGrasp.self, "grasp") ?? .auto)
        do {
            let made = try HandPosing.command(for: request, in: scene), done = try await applyRigging(made.command, from: scene, label: made.command.undoLabel)
            return .json(.object([
                "character": .string(done.skeletons[rig]?.name ?? ""), "clips": .array(made.clips.map { .string($0) }), "notes": .array(made.notes.map { .string($0) }),
                "fingersTouching": .object(Dictionary(uniqueKeysWithValues: made.touching.map { ($0.key.rawValue, .int(Int64($0.value))) }))
            ]))
        } catch let error as PolyCoreError { throw MCPToolError(code: "HANDS_REFUSED", message: error.localizedDescription + " Nothing was changed.") }
    }
}
