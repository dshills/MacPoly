import Foundation
import PolyCore
import simd

/// Four-legged animals that move well, in one call: a body with bones, and moves worked out for its own legs.
extension MCPToolRegistry {
    static let animalSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let moves = S.array(items: S.string("A move.", enumValues: AnimalMove.allCases.map(\.rawValue)), description: "One clip for each. Default all of them. idle, walk, trot and run loop. run is a gallop. turnLeft and turnRight are a quarter turn on the spot.")
        let speed = S.number("Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs."), fps = S.integer("Frames per second of the clips. Default 30.")
        let colors = AnimalBody.Part.allCases.map { ($0.rawValue, S.string("Color of the \($0 == .hair ? "mane and the tail of a horse" : $0.title.lowercased()), such as #c98a5e.")) }
        func share(_ what: String) -> JSONValue { S.number(what + " As a share of the shoulder height. Default from the animal.") }
        func degrees(_ what: String) -> JSONValue { S.number(what + " In degrees. Default from the animal.") }
        let shape: [String: JSONValue] = [
                "animal": S.string("The animal to begin with. Default dog.", enumValues: AnimalBody.Kind.allCases.map(\.rawValue)),
                "height": S.number("Meters from the floor to the top of the shoulders, 0.12 to 20. Default 0.6 for a dog, 1.6 for a horse and 1.05 for a deer."),
                "length": share("Hip joint to shoulder joint, 0.5 to 1.4."), "legs": share("Floor to elbow, 0.32 to 0.68."),
                "neck": share("Length of the neck, 0.12 to 0.9."), "neckAngle": degrees("How steeply the neck stands, 0 to 80."),
                "head": share("Length of the head, 0.18 to 0.6."), "headAngle": degrees("How far the nose points down, -20 to 75."),
                "snout": S.number("The part of the head in front of the eyes, 0.25 to 0.7. Default from the animal."),
                "ears": share("Length of the ears, 0.03 to 0.45."), "tail": share("Length of the tail, 0.05 to 1."),
                "tailWidth": S.number("0.3 is thin, 1 ordinary, 3 very bushy. Default from the animal."), "tailAngle": degrees("How far the tail points down, -80 to 85."),
                "width": S.number("0.6 is thin, 1 ordinary, 1.8 very broad. Default from the animal."),
                "cannon": S.number("How high the wrists and heels are, as a share of the leg, 0.3 to 0.65. Higher looks more like a runner. Default from the animal."),
                "hooves": S.boolean("Hooves in place of paws. It also changes how the animal walks and gallops."), "mane": S.boolean("A mane and a long tail of hair."), "antlers": S.boolean("Antlers on the head."),
                "colors": S.object(properties: Dictionary(uniqueKeysWithValues: colors))
        ]
        return [
            MCPToolSchema(
                name: "animal_add",
                description: "Add a four-legged game animal that is ready to move: a low-poly body of about 860 triangles with bones, weights, colors and clips for standing, walking, trotting, galloping and turning, in one undo step. "
                    + "Dog, horse and deer are the same body with other numbers. Start from the closest one and set a few more to get a fox, a wolf, a cow, a donkey or a pig. "
                    + "Feet stay where they step. The reply gives the speed in meters per second at which the game has to move the animal in each clip. It faces +Z and stands on the floor.",
                inputSchema: S.object(properties: shape.merging([
                    "name": S.string("Name of the animal. The armature is called '<name> Rig' and the clips '<name> Walk' and so on."),
                    "translation": S.vec3("Where it stands, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin."), "turnDegrees": S.number("Turn to the left, seen from above. Default 0, facing +Z."),
                    "moves": moves, "speed": speed, "fps": fps
                ]) { $1 }, required: ["name"])),
            MCPToolSchema(
                name: "animal_shape",
                description: "Change the shape, size or colors of an animal from animal_add in one undo step. What you leave out stays as it is. Naming an animal starts again from its usual numbers. "
                    + "The animal keeps its place, bones, materials and clips, and its moves are made again for the new legs, so read the new speeds in the reply. Edits by hand on its mesh are lost.",
                inputSchema: S.object(properties: shape.merging(["skeleton": S.string("Name or UUID of the animal or its armature."), "animal": S.string("Start again from the usual shape, size and colors of this animal.", enumValues: AnimalBody.Kind.allCases.map(\.rawValue))]) { $1 }, required: ["skeleton"])),
            MCPToolSchema(
                name: "animal_moves",
                description: "Make the moves of an animal from animal_add again, at another pace or frame rate, or add ones it does not have yet, in one undo step. Check any clip with motion_check. For people, use character_moves.",
                inputSchema: S.object(properties: [
                    "skeleton": S.string("Name or UUID of the animal or its armature."), "moves": moves, "speed": speed, "fps": fps,
                    "name": S.string("First word of the clip names. Default the name of the animal."),
                    "replace": S.boolean("Make clips anew that already have these names. Default false.")
                ], required: ["skeleton"]))
        ]
    }()

    func handleAnimal(_ tool: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if let schema = Self.animalSchemas.first(where: { $0.name == tool })?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let snapshot = await host.readSnapshot()
        do {
            switch tool {
            case "animal_shape":
                return try await animalShape(args, snapshot)
            case "animal_add":
                let settings = try animalMoveSettings(args)
                return try await animalAdd(args, settings, snapshot)
            case "animal_moves":
                var settings = try animalMoveSettings(args)
                settings.replaces = args["replace"]?.boolValue ?? false
                return try await animalMoves(args, settings, snapshot)
            default: throw MCPToolError(code: "UNKNOWN_TOOL", message: "Unknown animal tool.")
            }
        } catch let error as PolyCoreError {
            throw MCPToolError(code: "ANIMAL_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        }
    }

    private func animalMoveSettings(_ args: [String: JSONValue]) throws -> AnimalMoveSettings {
        var settings = AnimalMoveSettings(replaces: false)
        if let list = args["moves"]?.arrayValue { settings.moves = try list.compactMap { try Self.pick(AnimalMove.self, $0, "moves") } }
        if let speed = args["speed"]?.doubleValue { settings.speed = speed }
        if let fps = args["fps"]?.intValue { settings.fps = Int(clamping: fps) }
        return settings
    }

    private static func pick<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ value: JSONValue?, _ setting: String) throws -> T? where T.RawValue == String {
        guard let text = value?.stringValue else { return nil }
        guard let found = T(rawValue: text) else { throw MCPToolError(code: "INVALID_SETTING", message: "'\(setting)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")). Nothing was changed.") }
        return found
    }

    private static func describe(_ made: MadeAnimalMove) -> JSONValue {
        func short(_ value: Double) -> JSONValue { .double((value * 1000).rounded() / 1000) }
        let motion = made.motion
        var item: [String: JSONValue] = ["move": .string(motion.move.rawValue), "clip": .string(made.name), "clipID": .string(made.clipID.uuidString), "frames": .int(Int64(motion.frames)),
                                         "seconds": short(Double(motion.frames) / Double(motion.fps)), "loops": .bool(motion.move.loops), "metersPerSecond": short(motion.speed)]
        if motion.turn != 0 { item["turnDegrees"] = short(motion.turn) }
        return .object(item)
    }

    /// Everything that is not named stays as it was, or as the chosen animal has it.
    private static func body(_ args: [String: JSONValue], from old: AnimalBody?) throws -> AnimalBody {
        var body = try pick(AnimalBody.Kind.self, args["animal"], "animal").map { AnimalBody($0) } ?? old ?? AnimalBody()
        if let height = args["height"]?.doubleValue { body.height = height }
        for (key, value) in args["colors"]?.objectValue ?? [:] {
            guard let part = AnimalBody.Part(rawValue: key) else { throw MCPToolError(code: "INVALID_SETTING", message: "There is no color for '\(key)'. Use \(AnimalBody.Part.allCases.map(\.rawValue).joined(separator: ", ")). Nothing was changed.") }
            if let text = value.stringValue { body.colors[part] = try color(text, key) }
        }
        let numbers: [(String, WritableKeyPath<AnimalBody.Shape, Double>)] = [("length", \.length), ("legs", \.legs), ("neck", \.neck), ("neckAngle", \.neckAngle), ("head", \.head), ("headAngle", \.headAngle), ("snout", \.snout), ("ears", \.ears),
                                                                             ("tail", \.tail), ("tailWidth", \.tailWidth), ("tailAngle", \.tailAngle), ("width", \.width), ("cannon", \.cannon)]
        for (key, path) in numbers { if let value = args[key]?.doubleValue { body.shape[keyPath: path] = value } }
        let switches: [(String, WritableKeyPath<AnimalBody.Shape, Bool>)] = [("hooves", \.hooves), ("mane", \.mane), ("antlers", \.antlers)]
        for (key, path) in switches { if let value = args[key]?.boolValue { body.shape[keyPath: path] = value } }
        return body
    }

    private func animalShape(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let rig = try armature(try requireString("skeleton", in: args), in: snapshot)
        guard let id = rig.carrier?.objectID, let animal = snapshot.animal(id) else {
            throw MCPToolError(code: "ANIMAL_REFUSED", message: "“\(rig.name)” is not an animal from animal_add, so it has no settings to change. Nothing was changed.")
        }
        let body = try Self.body(args, from: animal.record.body), done = try await applyRigging(try snapshot.animalShapeCommand(body, objectID: id), from: snapshot, label: "Shape Animal")
        let checked = try AnimalBones(done.skeletons[rig.id] ?? rig), mesh = done.objects[id]?.kind.meshData.flatMap { done.meshes[$0.meshID] }
        // The game has to move it at another speed now.
        let speeds = try AnimalMove.allCases.compactMap { move -> (String, JSONValue)? in
            guard let pace = done.skeletons[rig.id]?.animal?.paces[move] else { return nil }
            return (move.rawValue, .double((try checked.motion(move, speed: pace, fps: 30).speed * 1000).rounded() / 1000))
        }
        return .json(.object(["object": .string(done.objects[id]?.name ?? ""), "skeleton": .string(rig.name), "height": .double(body.height), "triangles": .int(Int64(mesh.map { $0.cornerCount - 2 * $0.faceCount } ?? 0)),
                              "metersPerSecond": .object(Dictionary(uniqueKeysWithValues: speeds)), "next": .string("Look at it with render_frame.")]))
    }

    private func animalAdd(_ args: [String: JSONValue], _ moves: AnimalMoveSettings, _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let name = makeUniqueName(base: try requireString("name", in: args), in: snapshot), body = try Self.body(args, from: nil), objectID = ObjectID(), skeletonID = SkeletonID()
        let turn = args["turnDegrees"]?.doubleValue ?? 0
        let place = args["translation"]?.vec3Value ?? Self.figurePlace(in: snapshot, height: body.height, long: body.height * (body.shape.length + body.shape.head + 0.7), turn: turn)
        let made = try snapshot.animalCommand(body, name: name, objectID: objectID, skeletonID: skeletonID, at: place, turn: turn, moves: moves)
        let done = try await applyRigging(made.command, from: snapshot, label: "Add \(name)")
        let mesh = done.objects[objectID]?.kind.meshData.flatMap { done.meshes[$0.meshID] }, rig = done.skeletons[skeletonID]
        return .json(.object([
            "object": .string(done.objects[objectID]?.name ?? name), "objectID": .string(objectID.uuidString), "skeleton": .string(rig?.name ?? ""), "skeletonID": .string(skeletonID.uuidString),
            "translation": .from(place), "height": .double(body.height), "triangles": .int(Int64(mesh.map { $0.cornerCount - 2 * $0.faceCount } ?? 0)), "bones": .array((rig?.joints ?? []).map { .string($0.name) }), "clips": .array(made.moves.map(Self.describe)),
            "next": .string("Look at it with render_frame. Change the pace with animal_moves and replace, and write the file for your engine with game_asset_export.")
        ]))
    }

    private func animalMoves(_ args: [String: JSONValue], _ moves: AnimalMoveSettings, _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let rig = try armature(try requireString("skeleton", in: args), in: snapshot)
        let made = try snapshot.animalMovesCommand(moves, skeletonID: rig.id, name: args["name"]?.stringValue)
        _ = try await applyRigging(made.command, from: snapshot, label: made.moves.count == 1 ? "Add \(made.moves[0].name)" : "Add Moves")
        return .json(.object(["skeleton": .string(rig.name), "clips": .array(made.moves.map(Self.describe)), "next": .string("Look at a few frames with render_frame, or check the motion with motion_check.")]))
    }
}
