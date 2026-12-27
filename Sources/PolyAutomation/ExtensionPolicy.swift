import CoreGraphics
import Foundation
import PolyCore
import ImageIO

/// A refusal with host-written detail for the person at the app. The extension
/// never receives it, and the activity history records only the failure code.
struct ExtensionRejection: Error {
    let failure: ExtensionFailure
    let detail: String

    /// Names and settings from an extension can reach these messages.
    var safeDetail: String {
        String(String.UnicodeScalarView(detail.unicodeScalars.prefix(400).filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        }))
    }
}

/// One file an extension asks the host to write. It carries no directory. The
/// user picks a new folder and approves conversion losses before anything is written.
public struct ExtensionExport: Sendable, Equatable {
    public static let formats = ["glb", "gltf", "fbx", "obj", "usda", "usdz"]
    public static let limit = 16
    public let stem: String
    public let format: String
    /// Nil exports every render-enabled object of the scene.
    public let objects: [ObjectID]?
    public let frame: Int?
    public let sidecars: Bool
    public var filename: String { stem + "." + format }
}

/// Writes reviewed exports. `publish` must be the only step that makes files
/// visible, and `withdraw` must undo it.
public protocol ExtensionPublication: Sendable {
    func publish() throws
    func withdraw()
}

/// What one run may refer to. Everything else is refused as undisclosed.
struct ExtensionOffer {
    let fresh: [String]
    var objects = Set<UUID>()
    var materials = Set<UUID>()
    var modifiers = Set<UUID>()
    var images = Set<UUID>()
}

struct ExtensionProposal {
    let operations: [String]
    let changes: [String]
    /// Nil when the extension only asked for exports or selected nothing to edit.
    let request: Data?
    let exports: [ExtensionExport]
}

enum ExtensionPolicy {
    static let export = "document.export"

    private struct Rule {
        enum Reference { case object, material, modifier, image, mesh }
        let permission: ExtensionPermission
        var fresh: [(String, Reference)] = []
        var known: [(String, Reference)] = []
        var level = 2
    }

    private static let target = ("targetObject", Rule.Reference.object)
    private static let rules: [String: Rule] = [
        "object.add": .init(permission: .edit, fresh: [("id", .object), ("meshID", .mesh)], level: 1),
        "object.transform": .init(permission: .edit, known: [("id", .object)], level: 1),
        "object.rename": .init(permission: .edit, known: [("id", .object)], level: 1),
        "selection.set": .init(permission: .edit, known: [("ids", .object)], level: 1),
        "mesh.add": .init(permission: .meshEdit, fresh: [("id", .object), ("meshID", .mesh)]),
        "mesh.replace": .init(permission: .meshEdit, known: [("id", .object)]),
        "mesh.edit": .init(permission: .meshEdit, known: [("id", .object)]),
        "material.add": .init(permission: .materialEdit, fresh: [("materialID", .material)]),
        "material.set": .init(permission: .materialEdit, known: [("materialID", .material)]),
        "material.assign": .init(permission: .materialEdit, known: [("id", .object), ("materialID", .material)]),
        "material.unassign": .init(permission: .materialEdit, known: [("id", .object)]),
        "material.texture": .init(permission: .materialEdit, known: [("materialID", .material), ("imageID", .image)]),
        "material.clearTexture": .init(permission: .materialEdit, known: [("materialID", .material)]),
        "modifier.add": .init(permission: .modifierEdit, fresh: [("modifierID", .modifier)], known: [("id", .object)]),
        "modifier.set": .init(permission: .modifierEdit, known: [("id", .object), ("modifierID", .modifier)]),
        "modifier.move": .init(permission: .modifierEdit, known: [("id", .object), ("modifierID", .modifier)]),
        "modifier.remove": .init(permission: .modifierEdit, known: [("id", .object), ("modifierID", .modifier)]),
        "modifier.apply": .init(permission: .modifierEdit, known: [("id", .object), ("modifierID", .modifier)]),
        export: .init(permission: .export)
    ]

    static func operations(for manifest: ExtensionManifest) -> [String] {
        rules.filter { name, rule in
            rule.level <= manifest.version && manifest.permissions.contains(rule.permission) &&
                (name == export || AutomationRegistry.operations.contains(name))
        }.keys.sorted()
    }

    /// Checks a reply against the grant before any part of it is interpreted.
    static func review(_ reply: Data, manifest: ExtensionManifest, offer: ExtensionOffer) throws -> ExtensionProposal {
        // The parser accepts -1e999 as infinity, which the writer below cannot represent.
        guard let root = try? JSONSerialization.jsonObject(with: reply) as? [String: Any], JSONSerialization.isValidJSONObject(root),
              let commands = root["commands"] as? [[String: Any]], (1...AutomationRegistry.maxCommands).contains(commands.count) else {
            throw ExtensionRejection(failure: .invalidReply, detail: "Return an object with 1 to 512 commands and finite numbers.")
        }
        // API 1 leaves other envelope fields to the registry, as it always has.
        guard root["version"] as? Int == manifest.version,
              manifest.version == 1 || Set(root.keys).isSubset(of: ["version", "label", "commands"]) else {
            throw ExtensionRejection(failure: .invalidReply, detail: "Return 'version', 'label' and 'commands', with version \(manifest.version).")
        }
        let allowed = Set(operations(for: manifest))
        var known = offer
        var fresh = Set(offer.fresh.compactMap(UUID.init(uuidString:)))
        var edits = [[String: Any]](), exports = [ExtensionExport](), names = [String]()

        for (index, command) in commands.enumerated() {
            guard let op = command["op"] as? String, allowed.contains(op), let rule = rules[op] else {
                let name = (command["op"] as? String ?? "").prefix(64)
                let missing = rules[String(name)].flatMap { $0.level <= manifest.version ? $0.permission.rawValue : nil }
                throw ExtensionRejection(failure: .unsupported, detail: missing.map { "Command \(index): '\(name)' needs the \($0) permission." } ??
                    "Command \(index): '\(name)' is not an operation of API \(manifest.version).")
            }
            func denied(_ key: String) -> ExtensionRejection {
                .init(failure: .denied, detail: "Command \(index), \(op): '\(key)' was not disclosed to this extension or is already used.")
            }
            func contains(_ id: UUID, _ kind: Rule.Reference) -> Bool {
                switch kind {
                case .object: known.objects.contains(id)
                case .material: known.materials.contains(id)
                case .modifier: known.modifiers.contains(id)
                case .image: known.images.contains(id)
                case .mesh: false
                }
            }
            for (key, kind) in rule.known {
                let values = key == "ids" ? command[key] as? [String] : (command[key] as? String).map { [$0] }
                guard let values, values.allSatisfy({ UUID(uuidString: $0).map { contains($0, kind) } == true }) else { throw denied(key) }
            }
            for (key, kind) in rule.fresh {
                guard let id = (command[key] as? String).flatMap(UUID.init(uuidString:)), fresh.remove(id) != nil else { throw denied(key) }
                switch kind {
                case .object: known.objects.insert(id)
                case .material: known.materials.insert(id)
                case .modifier: known.modifiers.insert(id)
                case .image: known.images.insert(id)
                case .mesh: break
                }
            }
            // Boolean, shrinkwrap and transfer name a second object in their settings.
            if let value = (command["settings"] as? [String: Any])?[target.0] {
                guard let id = (value as? String).flatMap(UUID.init(uuidString:)), contains(id, target.1) else { throw denied(target.0) }
            }
            names.append(op)
            if op == export {
                exports.append(try self.export(command, index: index, earlier: exports, contains: { contains($0, .object) }))
            } else {
                edits.append(command)
            }
        }
        // Canonicalize the exact allowlisted representation. A second decoder
        // must never reinterpret duplicate keys differently from the policy.
        var envelope = root
        envelope["version"] = manifest.version == 1 ? root["version"] : AutomationRegistry.version
        envelope["label"] = "Extension · " + manifest.title
        envelope["commands"] = edits
        return .init(operations: names, changes: try commands.map(summary),
                     request: edits.isEmpty ? nil : try JSONSerialization.data(withJSONObject: envelope, options: .sortedKeys),
                     exports: exports)
    }

    private static func export(_ command: [String: Any], index: Int, earlier: [ExtensionExport],
                               contains: (UUID) -> Bool) throws -> ExtensionExport {
        func invalid(_ detail: String) -> ExtensionRejection {
            .init(failure: .invalidReply, detail: "Command \(index), \(export): \(detail)")
        }
        struct Fields: Decodable {
            let stem, format: String
            let ids: [ObjectID]?
            let frame: Int?
            let sidecars: Bool?
        }
        guard Set(command.keys).isSubset(of: ["op", "stem", "format", "ids", "frame", "sidecars"]),
              !command.values.contains(where: { $0 is NSNull }),
              let data = try? JSONSerialization.data(withJSONObject: command),
              let fields = try? JSONDecoder().decode(Fields.self, from: data) else {
            throw invalid("supply 'stem' and 'format', and optionally 'ids', 'frame' and 'sidecars'.")
        }
        guard (1...96).contains(fields.stem.utf8.count), fields.stem.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { throw invalid("'stem' is a file name of 1 to 96 letters A-Z, digits, hyphens and underscores, without a path or extension.") }
        guard ExtensionExport.formats.contains(fields.format) else {
            throw invalid("'format' must be one of \(ExtensionExport.formats.joined(separator: ", ")).")
        }
        guard fields.sidecars == nil || fields.format == "obj" else { throw invalid("'sidecars' applies only to obj.") }
        guard fields.frame.map({ (-10_000_000...10_000_000).contains($0) }) ?? true else { throw invalid("'frame' is out of range.") }
        if let ids = fields.ids {
            guard !ids.isEmpty, Set(ids).count == ids.count else { throw invalid("'ids' must hold unique object IDs.") }
            guard ids.allSatisfy({ contains($0.rawValue) }) else {
                throw ExtensionRejection(failure: .denied, detail: "Command \(index), \(export): 'ids' names an undisclosed object.")
            }
        }
        let value = ExtensionExport(stem: fields.stem, format: fields.format, objects: fields.ids, frame: fields.frame,
                                    sidecars: fields.sidecars ?? false)
        guard earlier.count < ExtensionExport.limit,
              !earlier.contains(where: { $0.filename.lowercased() == value.filename.lowercased() }) else {
            throw invalid("use up to \(ExtensionExport.limit) exports with different file names.")
        }
        return value
    }

    /// Bulk buffers and long index lists are summarized for review.
    private static func summary(_ command: [String: Any]) throws -> String {
        let short = command.mapValues { value -> Any in
            if let text = value as? String, text.utf8.count > 1024 { return "<\(text.utf8.count) bytes>" }
            if let list = value as? [Any], list.count > 256 { return "<\(list.count) values>" }
            return value
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: short, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }
}

/// Input for API 2. Each section is present only with its permission.
enum ExtensionDisclosure {
    static let maxVertices = 50_000
    static let maxCorners = 200_000
    static let maxResources = 4096

    static func input(_ manifest: ExtensionManifest, snapshot: DocumentSnapshot, selection: SelectionState,
                      controls: [String: Double], file: String?, images: [ImageResource]) throws -> (json: String, offer: ExtensionOffer) {
        func tooMuch(_ detail: String) -> ExtensionRejection { .init(failure: .invalid, detail: detail) }
        let grants = Set(manifest.permissions)
        var offer = ExtensionOffer(fresh: (0..<256).map { _ in UUID().uuidString.lowercased() })
        var input: [String: Any] = ["version": manifest.version, "operations": ExtensionPolicy.operations(for: manifest),
                                    "controls": controls, "ids": offer.fresh]
        input["file"] = file
        if grants.contains(.read) {
            guard snapshot.objectOrder.count <= 8192 else { throw tooMuch("This document has more than 8192 objects.") }
            let selected = Set(selection.selectedObjectIDs)
            var meshes = [String: Any](), vertices = 0, corners = 0
            input["objects"] = try snapshot.objectOrder.map { id -> [String: Any] in
                guard let object = snapshot.objects[id], object.name.utf8.count <= 1024 else { throw tooMuch("An object name is too long to share.") }
                let t = object.transform, q = t.rotation
                offer.objects.insert(id.rawValue)
                var item: [String: Any] = ["id": id.uuidString, "name": object.name, "selected": selected.contains(id),
                    "translation": [t.translation.x, t.translation.y, t.translation.z],
                    "rotation": [q.x, q.y, q.z, q.w], "scale": [t.scale.x, t.scale.y, t.scale.z],
                    "mesh": object.kind.meshData != nil]
                guard let data = object.kind.meshData else { return item }
                if grants.contains(.materialRead) { item["materials"] = data.materialSlots.map { $0?.uuidString as Any? ?? NSNull() } }
                if grants.contains(.modifierRead) {
                    item["modifiers"] = data.modifiers.map(AutomationAuthoring.describe)
                    offer.modifiers.formUnion(data.modifiers.map(\.id.rawValue))
                }
                if grants.contains(.meshRead), selected.contains(id), let mesh = snapshot.meshes[data.meshID] {
                    vertices += mesh.vertexCount
                    corners += mesh.cornerCount
                    guard vertices <= maxVertices, corners <= maxCorners else {
                        throw tooMuch("Select fewer or simpler meshes. An extension can read \(maxVertices) vertices and \(maxCorners) corners per run.")
                    }
                    meshes[id.uuidString] = try AutomationRegistry.encode(mesh, include: AutomationAuthoring.meshAttributes)
                }
                return item
            }
            if grants.contains(.meshRead) { input["meshes"] = meshes }
        }
        var shared = images
        if grants.contains(.materialRead) {
            guard snapshot.materials.count <= maxResources, snapshot.images.count <= maxResources else {
                throw tooMuch("This document has more than \(maxResources) materials or images.")
            }
            input["materials"] = snapshot.materials.values.sorted { $0.id < $1.id }.map(AutomationAuthoring.describe)
            offer.materials = Set(snapshot.materials.keys.map(\.rawValue))
            shared += snapshot.images.values.sorted { $0.id < $1.id }
        }
        if grants.contains(.materialRead) || grants.contains(.image) {
            let supplied = Set(images.map(\.id))
            input["images"] = shared.map { AutomationAuthoring.describe($0).merging(["supplied": supplied.contains($0.id)]) { $1 } }
            offer.images = Set(shared.map(\.id.rawValue))
        }
        guard JSONSerialization.isValidJSONObject(input) else { throw ExtensionFailure.invalid }
        let data = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])
        return (String(decoding: data, as: UTF8.self), offer)
    }
}

/// Reads the images a person chose for one run. The script sees their names and
/// sizes. The bytes go straight from the host into the document.
public enum ExtensionImages {
    static let limit = 8
    static let maxBytes = 16 << 20
    static let maxSide = 8192

    public static func read(_ urls: [URL]) throws -> [ImageResource] {
        guard urls.count <= limit else { throw ExtensionFailure.image }
        return try urls.map { url in
            let bytes: Data
            do { bytes = try ExtensionIO.read(url, limit: maxBytes) } catch { throw ExtensionFailure.image }
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let type = CGImageSourceGetType(source) as String?,
                  let format = ["public.png": ImageFormat.png, "public.jpeg": .jpeg][type],
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
                  (1...maxSide).contains(width), (1...maxSide).contains(height) else { throw ExtensionFailure.image }
            let name = String(url.lastPathComponent.unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
            }.map(Character.init).prefix(96))
            return ImageResource(name: name, format: format, width: width, height: height, encodedBytes: bytes)
        }
    }
}
