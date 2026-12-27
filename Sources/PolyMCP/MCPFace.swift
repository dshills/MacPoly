import Foundation
import PolyCore

extension MCPToolRegistry {
    static let faceSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        var fields: [String: JSONValue] = [
            "character": S.string("Name or UUID of a character with an anime face, or of its armature. Make one with character_add and faceStyle anime."),
            "preset": S.string("A face to start from. classic: calm. fighter: bold lids, strong brows, confident. gentle: open, soft eyes. resolute: focused gaze and defined lips. defiant: narrow eyes, low brows and wide red lips. atelier: defined cheeks, a shaded nose and low angled brows. The settings below change it further.", enumValues: FaceShape.Preset.allCases.map(\.rawValue)),
            "look": S.string("An expression, set with the face sliders. calm puts every slider back to its middle.", enumValues: FaceLook.allCases.map(\.rawValue)),
            "amount": S.number("How strong the look is, 0 to 1. Default 1."),
            "reset": S.boolean("True starts from the plain style before the settings below are used. Default false: what is not named stays.")
        ]
        for setting in FaceShape.Setting.allCases { fields[setting.rawValue] = S.number("-1 to 1, 0 is the plain style. \(setting.help).") }
        return [MCPToolSchema(
            name: "character_face",
            description: "Pass only character to read its face settings, matching preset, look and amount without editing. Shape an anime face, jaw, eyes, lashes, brows, nose and mouth or give it a look. Changes made by hand stay. One undo step per edit.",
            inputSchema: S.object(properties: fields, required: ["character"]))]
    }()

    func handleFace(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        // Some agents send null for everything they leave out.
        let args = args.filter { !$0.value.isNull }
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SETTING", message: message + " Nothing was changed.") }
        if let schema = Self.faceSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let scene = await host.readSnapshot(), name = try requireString("character", in: args), id: ObjectID
        if let rig = scene.skeletons.values.first(where: { $0.id.uuidString.lowercased() == name.lowercased() || $0.name.lowercased() == name.lowercased() }), let wearer = scene.wearer(following: rig.id) { id = wearer } else {
            id = try resolveObject(name, in: scene).id
        }
        do {
            let done: DocumentSnapshot
            if args.count == 1 {
                guard scene.objects[id]?.figure != nil else { throw refused("Choose a character to inspect its face.") }
                done = scene
            } else {
                let commands = try Self.faceEdits(args, on: id, in: scene)
                done = try await applyRigging(.batch(commands: commands, label: "Shape Face"), from: scene, label: "Shape Face")
            }
            var reply = Self.faceState(on: id, in: done)
            reply["character"] = .string(done.objects[id]?.name ?? "")
            reply["characterID"] = .string(id.uuidString)
            reply["next"] = .string("Look at the face with render_frame. Turn the eyes, close them or open the mouth with face_slider_edit.")
            return .json(.object(reply))
        } catch let error as MCPToolError { throw error } catch { throw MCPToolError(code: "FACE_REFUSED", message: error.localizedDescription + " Nothing was changed.") }
    }

    static func faceState(on id: ObjectID, in scene: DocumentSnapshot) -> [String: JSONValue] {
        let face = scene.objects[id]?.figure?.face
        let match = FaceShape.Preset.allCases.first { $0.face == face }
        let expression = scene.faceExpression(of: id)
        return [
            "style": face.map { .string($0.style.rawValue) } ?? .null,
            "supportedSettings": .array((face?.supportedSettings ?? []).map { .string($0.rawValue) }),
            "preset": match.map { .string($0.rawValue) } ?? .null,
            "look": expression.map { .string($0.look.rawValue) } ?? .null,
            "amount": expression.map { .double($0.amount) } ?? .null,
            "settings": .object(Dictionary(uniqueKeysWithValues: face.map { face in FaceShape.Setting.allCases.map { ($0.rawValue, JSONValue.double(face[$0])) } } ?? []))
        ]
    }

    /// Shared with Character Studio's review. Only the caller can commit these commands.
    static func faceEdits(_ args: [String: JSONValue], on id: ObjectID, in scene: DocumentSnapshot) throws -> [DocumentCommand] {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SETTING", message: message + " Nothing was changed.") }
        let settings = FaceShape.Setting.allCases.compactMap { setting in args[setting.rawValue]?.doubleValue.map { (setting, $0) } }, resets = args["reset"]?.boolValue ?? false
        var preset: FaceShape.Preset?
        if let word = args["preset"]?.stringValue {
            guard let found = FaceShape.Preset(rawValue: word.lowercased()) else { throw refused("There is no preset '\(word)'. Use \(FaceShape.Preset.allCases.map(\.rawValue).joined(separator: ", ")).") }
            preset = found
        }
        guard args["amount"] == nil || args["look"] != nil else { throw refused("Choose a look before setting its amount.") }
        guard !settings.isEmpty || resets || preset != nil || args["look"] != nil else { throw refused("Give at least one setting, such as eyeTilt, or a look.") }
        var commands = [DocumentCommand]()
        if !settings.isEmpty || resets || preset != nil {
            guard let figure = scene.objects[id]?.figure else { throw refused("‘\(scene.objects[id]?.name ?? id.uuidString)’ has no face that can be shaped. Add a character with character_add and faceStyle anime.") }
            var face = preset?.face ?? (resets ? FaceShape(figure.face.style) : figure.face)
            for (setting, value) in settings {
                guard figure.face.supportedSettings.contains(setting) else {
                    throw refused("\(setting.rawValue) is unavailable for a \(figure.face.style.rawValue) face.")
                }
                guard (-1...1).contains(value) else { throw refused("\(setting.rawValue) goes from -1 to 1.") }
                face[setting] = value
            }
            commands.append(try scene.faceCommand(face, on: id))
        }
        // Shaping edits the base mesh and morph deltas. The look edits the existing slider values independently.
        if let word = args["look"]?.stringValue {
            guard let look = FaceLook(rawValue: word.lowercased()) else { throw refused("There is no look '\(word)'. Use \(FaceLook.allCases.map(\.rawValue).joined(separator: ", ")).") }
            commands.append(try scene.faceLookCommand(look, amount: args["amount"]?.doubleValue ?? 1, on: id))
        }
        return commands
    }
}
