import Foundation
import PolyCore

extension MCPToolRegistry {
    static let lightSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func optional(_ type: String, _ text: String) -> JSONValue {
            .object(["type": .array([.string(type), .string("null")]), "description": .string(text)])
        }
        return [
            MCPToolSchema(name: "light_edit",
                description: "Shape one light, or inspect it: soft or hard shadows, warm or cool color, brightness, and which objects it falls on. Only what you pass changes.",
                inputSchema: S.object(properties: [
                    "action": S.string("set changes the light. inspect only reports it.", enumValues: ["set", "inspect"]),
                    "light": S.string("Light name or UUID."),
                    "size": S.number("Diameter of a point or spot light in meters. Larger gives softer shadows. A bulb is 0.06, a paper lantern 0.4. 0 is hard."),
                    "sunAngle": S.number("Width of a sun in the sky in degrees, 0 to 90. The real sun is 0.53. Haze is about 5. 0 is hard."),
                    "width": S.number("Width of an area light in meters."),
                    "height": S.number("Height of an area light in meters."),
                    "outline": S.string("Outline of an area light.", enumValues: LightOutline.allCases.map(\.rawValue)),
                    "innerCone": S.number("Half angle in degrees where a spot light starts to fade."),
                    "outerCone": S.number("Half angle in degrees where a spot light ends, up to 90."),
                    "color": S.vec3("Linear RGB color. The temperature multiplies it."),
                    "temperature": optional("number", "Color temperature, 1700 to 20000 K. Candle 1900, bulb 2700, daylight 6500, shade 8000. null uses the color alone."),
                    "intensity": S.number("Strength before exposure. 0 or more."),
                    "exposure": S.number("Stops, -20 to 20. Each step up doubles the light."),
                    "castsShadows": S.boolean("Whether objects block this light."),
                    "onlyObjects": S.array(items: S.string("Object name or UUID"), description: "The light falls on these objects only. An empty list means none."),
                    "exceptObjects": S.array(items: S.string("Object name or UUID"), description: "The light falls on everything but these. An empty list means everything."),
                    "group": optional("string", "Name shared by lights that are mixed together after rendering. null leaves the group.")
                ], required: ["action", "light"]))
        ]
    }()

    func handleLightEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_LIGHT", message: message) }
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, value.isFinite else { throw fail("Give '\(key)' as a number.") }
            return value
        }
        let snapshot = await host.readSnapshot()
        let object = try resolveObject(try requireString("light", in: args), in: snapshot)
        guard case .light(var light) = object.kind else { throw fail("“\(object.name)” is not a light. Choose a light from the scene.") }
        switch try requireString("action", in: args) {
        case "inspect": return .json(Self.lightReport(object, light, in: snapshot))
        case "set": break
        default: throw fail("Choose set or inspect as the action.")
        }
        guard args.count > 2 else { throw fail("Pass at least one setting to change, such as size or temperature.") }

        if let value = try number("size") {
            switch light.kind {
            case .point, .spot: light.shaping.sourceRadius = value / 2
            case .area: throw fail("Set the size of an area light with width and height.")
            case .directional: throw fail("Set the size of a sun with sunAngle.")
            }
        }
        if let value = try number("sunAngle") {
            guard case .directional = light.kind else { throw fail("Only a sun has a sunAngle. Use size for point and spot lights.") }
            light.shaping.sunAngleDegrees = value
        }
        let width = try number("width"), height = try number("height")
        if width != nil || height != nil || args["outline"] != nil {
            guard case .area(let oldWidth, let oldHeight) = light.kind else { throw fail("Only an area light has a width, height and outline.") }
            light.kind = .area(width: width ?? oldWidth, height: height ?? oldHeight)
            if let raw = args["outline"] {
                guard let outline = raw.stringValue.flatMap(LightOutline.init(rawValue:)) else { throw fail("Choose rectangle or ellipse as the outline.") }
                light.shaping.outline = outline
            }
        }
        let inner = try number("innerCone"), outer = try number("outerCone")
        if inner != nil || outer != nil {
            guard case .spot(let oldInner, let oldOuter) = light.kind else { throw fail("Only a spot light has cones.") }
            let end = outer ?? oldOuter
            light.kind = .spot(innerConeDegrees: inner ?? min(oldInner, end), outerConeDegrees: end)
        }
        if let raw = args["color"] {
            guard let color = raw.vec3Value, color.isFinite, color.min() >= 0 else { throw fail("Give 'color' as [red, green, blue], each 0 or more.") }
            light.color = color
        }
        if args["temperature"] == .null { light.shaping.temperatureKelvin = nil } else if let value = try number("temperature") { light.shaping.temperatureKelvin = value }
        if let value = try number("intensity") { light.intensity = value }
        if let value = try number("exposure") { light.shaping.exposureStops = value }
        if let raw = args["castsShadows"] {
            guard let value = raw.boolValue else { throw fail("Give 'castsShadows' as true or false.") }
            light.castsShadows = value
        }
        func objects(_ key: String) throws -> [ObjectID]? {
            guard let raw = args[key] else { return nil }
            guard let list = raw.arrayValue else { throw fail("Give '\(key)' as a list of object names.") }
            return try list.map { item in
                guard let name = item.stringValue else { throw fail("Give '\(key)' as a list of object names.") }
                return try resolveObject(name, in: snapshot).id
            }
        }
        let only = try objects("onlyObjects"), except = try objects("exceptObjects")
        guard only == nil || except == nil else { throw fail("Use onlyObjects or exceptObjects, not both.") }
        if let only { light.shaping.reach = LightReach.only(only).mapping { $0 } }
        if let except { light.shaping.reach = LightReach.except(except).mapping { $0 } }
        if args["group"] == .null { light.shaping.group = nil } else if let raw = args["group"] {
            guard let name = raw.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) else { throw fail("Give 'group' as a name.") }
            light.shaping.group = name
        }
        _ = try await host.applyCommand(.updateLight(objectID: object.id, light: light), label: "Edit Light")
        return .json(Self.lightReport(object, light, in: snapshot))
    }

    private static func lightReport(_ object: SceneObject, _ light: LightData, in snapshot: DocumentSnapshot) -> JSONValue {
        let shaping = light.shaping
        func names(_ ids: [ObjectID]) -> JSONValue { .array(ids.map { .string(snapshot.objects[$0]?.name ?? $0.uuidString) }) }
        var value: [String: JSONValue] = [
            "light": .string(object.name), "id": .string(object.id.uuidString), "color": .from(light.color),
            "temperature": shaping.temperatureKelvin.map { .double($0) } ?? .null, "intensity": .double(light.intensity),
            "exposure": .double(shaping.exposureStops), "castsShadows": .bool(light.castsShadows),
            "group": shaping.group.map { .string($0) } ?? .null
        ]
        switch light.kind {
        case .directional:
            value["kind"] = .string("directional"); value["sunAngle"] = .double(shaping.sunAngleDegrees)
        case .point:
            value["kind"] = .string("point"); value["size"] = .double(shaping.sourceRadius * 2)
        case .spot(let inner, let outer):
            value["kind"] = .string("spot"); value["size"] = .double(shaping.sourceRadius * 2)
            value["innerCone"] = .double(inner); value["outerCone"] = .double(outer)
        case .area(let width, let height):
            value["kind"] = .string("area"); value["width"] = .double(width); value["height"] = .double(height)
            value["outline"] = .string(shaping.outline.rawValue)
        }
        switch shaping.reach {
        case .everything: value["fallsOn"] = .string("everything")
        case .only(let ids): value["onlyObjects"] = names(ids)
        case .except(let ids): value["exceptObjects"] = names(ids)
        }
        return .object(value)
    }
}
