import Foundation
import PolyCore
import PolyStorage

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
                    "group": optional("string", "Name shared by lights that are mixed together after rendering. null leaves the group."),
                    "profile": optional("string", "How a real lamp spreads its light: " + LightProfile.builtIn.map(\.name).joined(separator: ", ") + ". For point, spot and area lights. null shines evenly again."),
                    "profilePath": S.string("Path to an .ies file from a lamp maker, instead of profile."),
                    "picturePath": S.string("Path to a PNG, JPEG, HEIC or TIFF file. A spot light projects it and an area light glows with it.")
                ], required: ["action", "light"])),
            MCPToolSchema(name: "sky_edit",
                description: "Light the scene with a real sun and clear sky, set by angle or by place, date and time. Use it for sunsets, noon or a real location. The sun light and the sky move together.",
                inputSchema: S.object(properties: [
                    "action": S.string("set uses this sky. remove goes back to the preset sky. inspect only reports it.", enumValues: ["set", "remove", "inspect"]),
                    "elevation": S.number("Sun height in degrees above the horizon, -90 to 90. Golden hour is about 5, dusk -4. Use with or without azimuth."),
                    "azimuth": S.number("Direction of the sun in degrees clockwise from north. 90 is east, 270 is west."),
                    "latitude": S.number("Place in degrees, positive to the north. Use with longitude, utcOffset, date and time."),
                    "longitude": S.number("Place in degrees, positive to the east."),
                    "utcOffset": S.number("Hours that clocks there are ahead of UTC, with daylight saving time."),
                    "date": S.string("Date there, as YYYY-MM-DD."),
                    "time": S.string("Time on clocks there, as HH:MM from 00:00 to 23:59."),
                    "north": S.number("Turns north clockwise from -Z, in degrees. East is +X at 0."),
                    "haze": S.number("0 is mountain air, 1 a milky summer day. The default is 0.25."),
                    "stars": S.boolean("Stars, a full moon across from the sun, and blue moonlight at night. Comes on by itself when the sun goes from day to below -4 degrees."),
                    "sunLight": optional("string", "Sun light that follows the sky. Without it, one is chosen or added the first time. null lets the light go.")
                ], required: ["action"]))
        ]
    }()

    func handleSkyEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SKY", message: message) }
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, value.isFinite else { throw fail("Give '\(key)' as a number.") }
            return value
        }
        let snapshot = await host.readSnapshot()
        switch try requireString("action", in: args) {
        case "inspect": return .json(Self.skyReport(snapshot))
        case "remove":
            guard snapshot.environment.sunSky != nil else { throw fail("The scene has no calculated sky to remove.") }
            var next = snapshot.environment
            next.sunSky = nil
            _ = try await host.applyCommand(.updateEnvironment(next), label: "Remove Sun and Sky")
            return .json(Self.skyReport(await host.readSnapshot()))
        case "set": break
        default: throw fail("Choose set, remove or inspect as the action.")
        }
        var sky = snapshot.environment.sunSky ?? SunSky()
        let byAngle = ["elevation", "azimuth"].contains { args[$0] != nil }
        let momentKeys = ["latitude", "longitude", "utcOffset", "date", "time"], byMoment = momentKeys.contains { args[$0] != nil }
        guard !byAngle || !byMoment else { throw fail("Set the sun by elevation and azimuth, or by place, date and time, not both.") }
        if byAngle {
            let now = sky.sunAngles
            sky.move(to: .angles(elevation: try number("elevation") ?? now.elevation, azimuth: try number("azimuth") ?? now.azimuth))
        }
        if byMoment {
            var moment: SunMoment
            if case .moment(let old) = sky.placement { moment = old } else {
                let missing = momentKeys.filter { args[$0] == nil }
                guard missing.isEmpty else { throw fail("Also pass \(missing.joined(separator: ", ")) to place the sun by time.") }
                moment = SunMoment(latitude: 0, longitude: 0, utcOffsetHours: 0, year: 2026, month: 1, day: 1, hour: 12)
            }
            if let value = try number("latitude") { moment.latitude = value }
            if let value = try number("longitude") { moment.longitude = value }
            if let value = try number("utcOffset") { moment.utcOffsetHours = value }
            if let raw = args["date"] {
                let parts = raw.stringValue?.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) } ?? []
                guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2] else { throw fail("Give 'date' as YYYY-MM-DD.") }
                (moment.year, moment.month, moment.day) = (year, month, day)
            }
            if let raw = args["time"] {
                let parts = raw.stringValue?.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) } ?? []
                guard parts.count == 2, let hour = parts[0], let minute = parts[1], (0..<24).contains(hour), (0..<60).contains(minute) else {
                    throw fail("Give 'time' as HH:MM, such as 18:45.")
                }
                moment.hour = Double(hour) + Double(minute) / 60
            }
            sky.move(to: .moment(moment))
        }
        if let value = try number("north") { sky.northDegrees = value }
        if let value = try number("haze") { sky.haze = value }
        if let raw = args["stars"] {
            guard let on = raw.boolValue else { throw fail("Give 'stars' as true or false.") }
            guard !on || sky.isNight else { throw fail("Stars need a night. Put the sun below -4 degrees.") }
            sky.starryNight = on
        }
        if args["sunLight"] == .null { sky.sunLightID = nil } else if let raw = args["sunLight"] {
            guard let name = raw.stringValue else { throw fail("Give 'sunLight' as the name of a sun light.") }
            sky.sunLightID = try resolveObject(name, in: snapshot).id
        }
        try sky.validate()
        _ = try await host.applyCommand(snapshot.commandToUse(sky), label: "Set Sun and Sky")
        return .json(Self.skyReport(await host.readSnapshot()))
    }

    private static func skyReport(_ snapshot: DocumentSnapshot) -> JSONValue {
        guard let sky = snapshot.environment.sunSky else {
            return .object(["sky": .string("preset"), "preset": .string(snapshot.environment.preset.rawValue)])
        }
        let sun = sky.sunAngles
        var value: [String: JSONValue] = [
            "sky": .string("sun and sky"), "elevation": .double(sun.elevation), "azimuth": .double(sun.azimuth), "north": .double(sky.northDegrees),
            "haze": .double(sky.haze), "sunIsUp": .bool(sun.elevation > -0.8), "stars": .bool(sky.starryNight), "directionToSun": .from(sky.directionToSun),
            "sunLight": sky.sunLightID.flatMap { snapshot.objects[$0]?.name }.map { .string($0) } ?? .null
        ]
        if sky.starryNight { value["directionToMoon"] = .from(sky.directionToMoon) }
        if case .moment(let m) = sky.placement {
            let minutes = Int((m.hour * 60).rounded(.down))
            value["latitude"] = .double(m.latitude); value["longitude"] = .double(m.longitude); value["utcOffset"] = .double(m.utcOffsetHours)
            value["date"] = .string(String(format: "%04d-%02d-%02d", m.year, m.month, m.day))
            value["time"] = .string(String(format: "%02d:%02d", minutes / 60, minutes % 60))
        }
        return .object(value)
    }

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
        guard ["profile", "profilePath", "picturePath"].filter({ args[$0] != nil }).count < 2 else { throw fail("Use one of profile, profilePath and picturePath.") }
        var added: ImageResource?
        if args["profile"] == .null { light.shaping.pattern = nil } else if let raw = args["profile"] ?? args["profilePath"] {
            if case .directional = light.kind { throw fail("A sun has no profile. Use a point, spot or area light.") }
            guard let name = raw.stringValue, !name.isEmpty else { throw fail("Give a profile name, or 'profilePath' as an .ies file.") }
            if args["profile"] != nil {
                guard let known = LightProfile.builtIn.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                    throw fail("No light profile is called '\(name)'. Use a name from the list, or profilePath for an .ies file.")
                }
                light.shaping.pattern = .profile(known)
            } else {
                let url = resolvePathURL(name)
                guard url.pathExtension.lowercased() == "ies" else { throw fail("Give 'profilePath' as an .ies file.") }
                light.shaping.pattern = .profile(try await Task.detached { try LightProfile(contentsOf: url) }.value)
            }
        }
        if let raw = args["picturePath"] {
            switch light.kind { case .spot, .area: break; default: throw fail("Only spot and area lights can shine with a picture.") }
            guard let path = raw.stringValue, !path.isEmpty else { throw fail("Give 'picturePath' as an image file.") }
            let url = resolvePathURL(path), image = try await Task.detached { try ReferenceImageFile.load(from: url) }.value
            // The same file is kept once.
            let known = snapshot.images.values.first { $0.sha256 == image.sha256 && !$0.isMissingOrCorrupt }
            if known == nil { added = image }
            light.shaping.pattern = .picture((known ?? image).id)
        }
        let update = DocumentCommand.updateLight(objectID: object.id, light: light)
        let command = added.map { DocumentCommand.batch(commands: [.addImage(image: $0), update], label: "Edit Light") } ?? update
        let updated = try await host.applyCommand(command, label: "Edit Light").snapshot
        return .json(Self.lightReport(object, light, in: updated))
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
        switch shaping.pattern {
        case nil: break
        case .profile(let profile): value["profile"] = .string(profile.name)
        case .picture(let id): value["picture"] = .string(snapshot.images[id]?.name ?? id.uuidString)
        }
        switch shaping.reach {
        case .everything: value["fallsOn"] = .string("everything")
        case .only(let ids): value["onlyObjects"] = names(ids)
        case .except(let ids): value["exceptObjects"] = names(ids)
        }
        return .object(value)
    }
}
