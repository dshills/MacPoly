import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

extension MCPToolRegistry {
    static let referencePictureSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "scene_reference_picture",
            description: "List, add, change, scale, duplicate or remove pictures to model against. They show only in the editor viewport and never in renders, exports, print checks or scene bounds. Lengths are in meters. A picture faces local +Z.",
            inputSchema: S.object(properties: [
                "action": S.string("Operation", enumValues: ["list", "add", "update", "calibrate", "duplicate", "remove"]),
                "picture": S.string("Name or UUID. Required for update, calibrate, duplicate and remove."),
                "path": S.string("PNG, JPEG, HEIC or TIFF file on disk. Required for add."),
                "name": S.string("New name."),
                "facing": S.string("Side of the model the picture faces.", enumValues: ReferencePicture.Facing.allCases.map(\.rawValue)),
                "position": S.vec3("World position of the center."),
                "rotationEuler": S.vec3("XYZ rotation in degrees. Use this or facing."),
                "width": S.number("Width. The height follows unless it is given too."),
                "height": S.number("Height. The width follows unless it is given too."),
                "opacity": S.number("0 to 1."),
                "flipHorizontal": S.boolean("Mirror left to right."),
                "flipVertical": S.boolean("Mirror top to bottom."),
                "visible": S.boolean("Show it in the editor."),
                "locked": S.boolean("Keep it from being picked or changed."),
                "depth": S.string("Stay behind the model or stand in the scene.", enumValues: ReferencePicture.Depth.allCases.map(\.rawValue)),
                "onlyStraightOn": S.boolean("Show it only when the view looks straight at it."),
                "from": S.array(items: S.number("0 to 1"), description: "Calibrate: first point as [x, y] from the top left of the picture. It stays in place."),
                "to": S.array(items: S.number("0 to 1"), description: "Calibrate: second point."),
                "distance": S.number("Calibrate: real distance between the two points.")
            ], required: ["action"]))]
    }()

    func handleReferencePicture(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let action = try requireString("action", in: args)
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "REFERENCE_PICTURE", message: message) }
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, value.isFinite else { throw fail("Give '\(key)' as a number.") }
            return value
        }
        func flag(_ key: String) throws -> Bool? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.boolValue else { throw fail("Give '\(key)' as true or false.") }
            return value
        }
        func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
            guard let raw = args[key] else { return nil }
            guard let value = raw.stringValue.flatMap(T.init(rawValue:)) else {
                throw fail("Use one of \(T.allCases.map(\.rawValue).joined(separator: ", ")) for '\(key)'.")
            }
            return value
        }
        func point(_ key: String) throws -> SIMD2<Double> {
            guard let list = args[key]?.arrayValue, list.count == 2, let x = list[0].doubleValue, let y = list[1].doubleValue else {
                throw fail("Give '\(key)' as [x, y] between 0 and 1.")
            }
            return SIMD2(x, y)
        }
        func vector(_ key: String) throws -> SIMD3<Double>? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.vec3Value, value.isFinite else { throw fail("Give '\(key)' as [x, y, z].") }
            return value
        }
        func apply(_ picture: inout ReferencePicture) throws {
            if let name = args["name"]?.stringValue { picture.name = name }
            let facing = try choice("facing", ReferencePicture.Facing.self), euler = try vector("rotationEuler")
            guard facing == nil || euler == nil else { throw fail("Use facing or rotationEuler, not both.") }
            if let facing { picture.rotation = facing.rotation }
            if let euler { picture.rotation = .fromEulerXYZDegrees(euler) }
            if let position = try vector("position") { picture.position = position }
            let width = try number("width"), height = try number("height")
            guard (width ?? 1) > 0, (height ?? 1) > 0 else { throw fail("Use a width and height above zero.") }
            switch (width, height) {
            case (let w?, let h?): picture.size = SIMD2(w, h)
            case (let w?, nil): picture.size *= w / picture.size.x
            case (nil, let h?): picture.size *= h / picture.size.y
            case (nil, nil): break
            }
            if let value = try number("opacity") { picture.opacity = value }
            if let value = try flag("flipHorizontal") { picture.flipHorizontal = value }
            if let value = try flag("flipVertical") { picture.flipVertical = value }
            if let value = try flag("visible") { picture.isVisible = value }
            if let value = try flag("locked") { picture.isLocked = value }
            if let value = try choice("depth", ReferencePicture.Depth.self) { picture.depth = value }
            if let value = try flag("onlyStraightOn") { picture.onlyStraightOn = value }
        }
        func target() throws -> ReferencePicture {
            let key = try requireString("picture", in: args)
            let matches = snapshot.referencePictures.filter { $0.name == key || $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame }
            guard let match = matches.first else { throw fail("No reference picture is called '\(key)'.") }
            guard matches.count == 1 else { throw fail("More than one reference picture is called '\(key)'. Use its ID.") }
            return match
        }

        let command: DocumentCommand, label: String
        var focus: UUID?
        switch action {
        case "list":
            return .json(Self.referenceList(snapshot, focus: nil))
        case "add":
            let url = resolvePathURL(try requireString("path", in: args))
            let image = try await Task.detached { try ReferenceImageFile.load(from: url) }.value
            let bounds = renderEngine.evaluator.evaluate(snapshot: snapshot, frame: 0).sceneBounds
            var picture = ReferencePicture.placed(name: url.deletingPathExtension().lastPathComponent, image: image,
                                                  facing: try choice("facing", ReferencePicture.Facing.self) ?? .front, around: bounds)
            try apply(&picture)
            command = try ReferencePicture.add([(picture, image)], in: snapshot)
            label = "Add Reference Picture"
            focus = picture.id
        case "update":
            let id = try target().id
            command = try ReferencePicture.edit(id, in: snapshot, apply)
            label = "Edit Reference Picture"
            focus = id
        case "calibrate":
            let id = try target().id, from = try point("from"), to = try point("to")
            guard let distance = try number("distance") else { throw fail("Give the real distance in meters.") }
            command = try ReferencePicture.edit(id, in: snapshot) { $0 = try $0.calibrated(from: from, to: to, distance: distance) }
            label = "Scale Reference Picture"
            focus = id
        case "duplicate":
            let id = UUID()
            command = try ReferencePicture.duplicate(try target().id, newID: id, in: snapshot)
            label = "Duplicate Reference Picture"
            focus = id
        case "remove":
            command = try ReferencePicture.remove(try target().id, in: snapshot)
            label = "Delete Reference Picture"
        default: throw MCPToolError(code: "INVALID_ACTION", message: "Unknown reference picture action.")
        }
        let updated = try await host.applyCommand(command, label: label).snapshot
        return .json(Self.referenceList(updated, focus: focus))
    }

    private static func referenceList(_ snapshot: DocumentSnapshot, focus: UUID?) -> JSONValue {
        var result: [String: JSONValue] = ["revision": .int(Int64(snapshot.revision))]
        if let focus { result["pictureID"] = .string(focus.uuidString) }
        result["pictures"] = .array(snapshot.referencePictures.map { picture in
            var entry: [String: JSONValue] = [
                "id": .string(picture.id.uuidString), "name": .string(picture.name), "position": .from(picture.position),
                "rotationEuler": .from(picture.rotation.toEulerXYZDegrees()),
                "width": .double(picture.size.x), "height": .double(picture.size.y), "opacity": .double(picture.opacity),
                "flipHorizontal": .bool(picture.flipHorizontal), "flipVertical": .bool(picture.flipVertical),
                "visible": .bool(picture.isVisible), "locked": .bool(picture.isLocked),
                "depth": .string(picture.depth.rawValue), "onlyStraightOn": .bool(picture.onlyStraightOn)]
            if let facing = picture.facing { entry["facing"] = .string(facing.rawValue) }
            if let image = snapshot.images[picture.imageID] {
                entry["image"] = .object(["file": .string(image.name), "pixels": .array([.int(Int64(image.width)), .int(Int64(image.height))]),
                                          "missing": .bool(image.isMissingOrCorrupt)])
            }
            return .object(entry)
        })
        return .object(result)
    }
}
