import PolyCore

extension MCPToolRegistry {
    static let realSizeSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "material_real_size", description: "Say how large a material's pictures are in the real world, so that wood grain, bricks or weave keep their true size on every object. set starts from the present values and changes only what you pass. remove lets the pictures follow the UV map again. inspect reports the values. The materials that come with MacPoly already have their real size. Works for opaque materials with ordinary pictures.",
                inputSchema: S.object(properties: [
                    "material": S.string("Material name or UUID."),
                    "action": S.string("Operation", enumValues: ["set", "remove", "inspect"]),
                    "meters": S.number("Width in meters that one picture covers, 0.0001 to 1000. 1 when a material gets its first real size."),
                    "spread": S.string("How repeats are hidden. repeat lines pictures up, for weaves and grids. scatter blends patches from random places, for stone, soil and rust. boards lays count boards side by side. rows lays rows of bricks.", enumValues: RealSize.Spread.allCases.map(\.rawValue)),
                    "count": S.integer("Boards across the picture for boards, or rows up the picture for rows, 1 to 4000. Rows need an even number."),
                    "along": S.integer("Bricks in one row of the picture, for rows, 1 to 4000."),
                    "followsLength": S.boolean("Run the pattern along the longer side of the object, for wood."),
                    "turn": S.number("Turn of the pattern in degrees, clockwise, -360 to 360."),
                    "movesWithShape": S.boolean("Lay the pictures by the UV map at their real size, for characters and other shapes that bend."),
                    "uvMeters": S.number("Width in meters that the whole UV map covers, 0.0001 to 1000. Turns movesWithShape on.")
                ], required: ["material", "action"]))
        ]
    }()

    func handleRealSize(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var material = try resolveMaterial(requireString("material", in: args), in: snapshot)
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_REAL_SIZE", message: message) }
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue else { throw invalid("Provide a number for \(key).") }
            return value
        }
        func whole(_ key: String) throws -> Int? {
            guard let value = try number(key) else { return nil }
            guard let exact = Int(exactly: value) else { throw invalid("Provide a whole number for \(key).") }
            return exact
        }
        func flag(_ key: String) throws -> Bool? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.boolValue else { throw invalid("Provide true or false for \(key).") }
            return value
        }
        let label: String
        switch try requireString("action", in: args) {
        case "inspect": return Self.realSizeReport(material)
        case "remove":
            guard let size = material.realSize else { throw invalid("‘\(material.name)’ has no real size to remove.") }
            guard !size.covered else { throw invalid("Wear lies over ‘\(material.name)’. Remove the wear with object_wear first.") }
            material.realSize = nil
            label = "Remove Real Size"
        case "set":
            let pictures = [material.baseColorTexture, material.metallicRoughnessTexture, material.normalTexture].compactMap { $0 }
            guard !pictures.isEmpty, pictures.allSatisfy({ $0.udimTiles == nil }), material.alphaMode == .opaque else {
                throw invalid("Real size needs an opaque material with ordinary pictures.")
            }
            var size = material.realSize ?? RealSize(meters: 1)
            size.meters = try number("meters") ?? size.meters
            if let raw = args["spread"] {
                guard let spread = raw.stringValue.flatMap(RealSize.Spread.init) else {
                    throw invalid("Spreads are \(RealSize.Spread.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                size.spread = spread
            }
            size.count = try whole("count") ?? size.count
            size.along = try whole("along") ?? size.along
            size.followsLength = try flag("followsLength") ?? size.followsLength
            size.turn = try number("turn") ?? size.turn
            let width = try number("uvMeters")
            if let moves = try flag("movesWithShape") {
                guard moves || width == nil else { throw invalid("uvMeters needs movesWithShape.") }
                size.unwrapped = moves ? size.unwrapped ?? 1 : nil
            }
            size.unwrapped = width ?? size.unwrapped
            try size.validate()
            material.realSize = size
            label = "Set Real Size"
        default: throw MCPToolError(code: "INVALID_ACTION", message: "Use set, remove or inspect.")
        }
        _ = try await host.applyCommand(.batch(commands: [
            .requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), .updateMaterial(material: material)
        ], label: label), label: label)
        return Self.realSizeReport(material)
    }

    private static func realSizeReport(_ material: MaterialResource) -> MCPToolCallResult {
        var result: [String: JSONValue] = ["material": .string(material.id.uuidString), "hasRealSize": .bool(material.realSize != nil)]
        if let size = material.realSize {
            result["meters"] = .double(size.meters)
            result["spread"] = .string(size.spread.rawValue)
            result["count"] = .int(Int64(size.count))
            result["along"] = .int(Int64(size.along))
            result["followsLength"] = .bool(size.followsLength)
            result["turn"] = .double(size.turn)
            result["movesWithShape"] = .bool(size.unwrapped != nil)
            if let width = size.unwrapped { result["uvMeters"] = .double(width) }
            result["worn"] = .bool(size.covered)
        }
        return .json(.object(result))
    }
}
