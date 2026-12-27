import Foundation
@_spi(Automation) import PolyCore
import simd

public struct AutomationPlan: Sendable {
    public let documentID: DocumentID
    public let revision: UInt64
    public let command: DocumentCommand?
    public let selection: SelectionState
    public let reply: Data
}

public struct AutomationError: LocalizedError, Sendable {
    /// Stable names for programs. The message is for people and can change.
    public enum Code: String, Sendable {
        case invalid = "invalid_command", unknown = "unknown_command", limit = "limit_exceeded"
    }
    public let message: String
    public let code: Code
    public init(_ message: String) { self.init(message, code: .invalid) }
    public init(_ message: String, code: Code) {
        self.message = message
        self.code = code
    }
    public var errorDescription: String? { message }
}

/// What a caller needs to carry from one request to the next, or to report a
/// refusal. A script session keeps one for its whole run.
struct AutomationProgress {
    /// Lets `"target": "result"` name components of an earlier request.
    var authored = AutomationAuthoring.Results()
    /// Reducer commands of the latest request, in order.
    var edits = [DocumentCommand]()
    var editBytes = 0
    /// The command being checked, and so the one refused when a request throws.
    var index: Int?
}

/// A bounded document-only vocabulary. No operation reads an ambient resource,
/// resolves paths or evaluates source code. Preparation never mutates the host.
public enum AutomationRegistry {
    public static let version = 1
    public static let maxBytes = 24 << 20
    public static let maxCommands = 512
    public static let maxVertices = 500_000
    public static let operations = fields.keys.sorted()

    private static let fields = documentFields.merging(AutomationAuthoring.fields) { first, _ in first }
        .merging(AutomationTextures.fields) { first, _ in first }
        .merging(AutomationOrganizing.fields) { first, _ in first }
        .merging(AutomationRigging.fields) { first, _ in first }
        .merging(AutomationColors.fields) { first, _ in first }
        .merging(AutomationPalette.fields) { first, _ in first }
        .merging(AutomationVolumes.fields) { first, _ in first }
        .merging(AutomationEffects.fields) { first, _ in first }
        .merging(AutomationSharing.fields) { first, _ in first }
        .merging(AutomationStage.fields) { first, _ in first }
        .merging(AutomationAnimation.fields) { first, _ in first }
        .merging(AutomationCompositing.fields) { first, _ in first }
    private static let documentFields: [String:Set<String>] = [
        "capabilities": [], "objects.list": ["offset","count"], "object.get": ["id"], "selection.get": [], "selection.set": ["ids"],
        "object.add": ["id","meshID","primitive","name","size"], "object.rename": ["id","name"],
        "object.transform": ["id","translation","rotation","degrees","scale"], "object.remove": ["ids"],
        "object.parent": ["id","parentID","preserveWorld"], "object.visibility": ["ids","visible"],
        "property.get": ["id","property"], "property.set": ["id","property","value"],
        "mesh.read": ["id","include"],
        "mesh.add": ["id","meshID","name","positions","counts","indices","uvs","colors","materials"],
        "mesh.positions": ["id","positions"], "graph.get": ["id"], "graph.mute": ["id","nodeID","muted"],
        "graph.clear": ["id"]
    ]

    static func fieldNames(_ operation: String) -> Set<String> { fields[operation] ?? [] }

    private struct Request: Decodable {
        let version: Int
        let label: String?
        let documentID: DocumentID?
        let revision: UInt64?
        let commands: [Action]
    }

    struct Action: Decodable {
        let op: String
        let id, parentID: ObjectID?
        let meshID: MeshID?
        let nodeID: NodeID?
        let ids: [ObjectID]?
        let property, name, primitive, gun: String?
        let value: Double?
        let translation, rotation, scale, size: [Double]?
        let visible, renderVisible, locked, preserveWorld, muted: Bool?
        let offset, count: Int?
        let positions, counts, indices: Data?
        // Mesh, material and modifier authoring
        let uvs, colors, materials: Data?
        let include: [String]?
        let materialID, newMaterialID: MaterialID?
        let collectionID, parentCollectionID: CollectionID?
        let modifierID: ModifierID?
        // Armatures and mesh layers
        let skeletonID: SkeletonID?
        let boneID, parentBoneID: JointID?
        let poseID, ikID, groupID: UUID?
        let groupColor: String?
        let shapeKeyID: ShapeKeyID?
        let falloffDegrees: Double?
        let joints, weights, moreJoints, moreWeights: Data?
        // Characters
        let build, style: String?
        let height, head, legs, width, turnDegrees, speed: Double?
        let skin, hair, top, bottom, shoes, eyes, lips, belt, eyeWhites, pupils, brows, mouth: [Double]?
        let expressions: Bool?
        // Animals
        let animal: String?
        let neck, neckAngle, headAngle, snout, ears, tail, tailWidth, tailAngle, cannon: Double?
        let hooves, mane, antlers: Bool?
        let coat, belly, feet, nose, earFur, horn: [Double]?
        let blinks: Bool?
        let detail: String?
        let faceStyle, preset: String?
        let reset: Bool?
        let hands, pose, toward: String?
        let wrist: Bool?
        let handSize, fingerLength, fingerThickness, knuckles, nailLength, amount, spread, thumb: Double?
        let nails: [Double]?
        let gripID: ObjectID?
        let grasp: String?
        let moves: [String]?
        let finish: String?
        let length, volume, parting, curl, mess, density: Double?
        let layers: [HairLayerEdit]?
        let picture: HairTrace?
        let swing, stiffness, overEyes, shineHeight, shineStrength, darkness: Double?
        let ribbonColor: [Double]?
        let seed: Int?
        let outfit, bootShape, shirtShape: String?
        let strapSet: String?
        let strap: StrapEdit?
        let pieces, takeOff: [String]?
        let looseness, sleeves: Double?
        let trim: [Double]?
        let fps: Int?
        let replace: Bool?
        let clipID: ClipID?
        let sourceSkeletonID: SkeletonID?
        let tempo, travel: String?
        let facesForward, plantFeet, loops: Bool?
        let bones, sourceBones, stillBones: [JointID]?
        let layer: String?
        let layerID: Int?
        let active, render: Bool?
        // Colors on points
        let radius, strength, hardness: Double?
        let color: [Double]?
        let mode: String?
        let wholeFaces, mirror: Bool?
        let paletteColor: String?
        // The palette of the project
        let swatches: [PaletteEdit.Color]?
        let looks: [PaletteEdit.Look]?
        /// Also the ready look of the compositing.
        let look: String?
        let links: [PaletteEdit.Link]?
        let fills: [PaletteEdit.Fill]?
        let collect, remove: Bool?
        // Lights and cameras
        let lookAt, degrees: [Double]?
        // Many objects at once
        let part, place: String?
        let collectionIDs: [CollectionID]?
        let toCollectionID: CollectionID?
        // Smoke, fire and fog
        let sourceID: ObjectID?
        let keep: [String]?
        // Particles and forces
        let starter: String?
        let nearID: ObjectID?
        // Keys, curves, markers and clips
        let ownerID, elementID, markerID: UUID?
        let cameraID, toObjectID: ObjectID?
        let toClipID: ClipID?
        let curves, keys: [String]?
        let fromFrame, toFrame, frames, frame, toTimeFrame, pivotFrame, factor, slope, weight: Double?
        let startFrame, endFrame, axis: Int?
        let axes: [Int]?
        let vector: [Double]?
        let side, interpolation, ease, direction, extrapolation, key: String?
        let aligned, clearCamera: Bool?
        // Compositing
        let afterID, fromID, newNodeID: NodeID?
        let objectIDs: [ObjectID]?
        let materialIDs: [MaterialID]?
        let sceneID: SceneID?
        let viewLayerID: ViewLayerID?
        let input: String?
        let distance, x, y: Double?
        let imageID: ImageID?
        let operation, target, channel, kind: String?
        let vertices, edges, faces: [Int]?
        let pairs: [AutomationTextures.Pair]?
        let maps: [String]?
        let slot, index: Int?
        // Triangle budget
        let triangles: Int?
        let protect: [String]?
        let protection: Double?
        let symmetric: Bool?
        let enabled: Bool?
        let settings: [String:AutomationValue]?
    }

    private static func bound(_ data: Data) throws {
        guard !data.isEmpty, data.count <= maxBytes else { throw AutomationError("Expected at most 24 MiB of JSON.", code: .limit) }
        var quoted = false, escaped = false, depth = 0, separators = 0
        for byte in data {
            if escaped { escaped = false; continue }
            if quoted, byte == 92 { escaped = true; continue }
            if byte == 34 { quoted.toggle(); continue }
            guard !quoted else { continue }
            if byte == 91 || byte == 123 { depth += 1 }
            if byte == 93 || byte == 125 { depth -= 1 }
            if byte == 44 { separators += 1 }
            guard (0...8).contains(depth), separators < 100_000 else { throw AutomationError("Command complexity limit exceeded.", code: .limit) }
        }
    }

    private static func decode(_ data: Data) throws -> Request {
        try bound(data)
        let request: Request
        do { request = try JSONDecoder().decode(Request.self, from: data) } catch let error as DecodingError { throw wrongType(error, in: data) }
        guard request.version == version else { throw AutomationError("Expected automation version 1. Query capabilities for supported operations.") }
        guard (1...maxCommands).contains(request.commands.count),
              let root = try JSONSerialization.jsonObject(with: data) as? [String:Any],
              Set(root.keys).isSubset(of: ["version","label","documentID","revision","commands"]),
              let commands = root["commands"] as? [[String:Any]], commands.count == request.commands.count else {
            throw AutomationError("Expected 1...512 commands and known request fields.")
        }
        for (index, cmd) in commands.enumerated() {
            let action = request.commands[index]
            guard let allowed = fields[action.op] else {
                throw AutomationError("Unsupported operation '\(action.op.prefix(96))'. Query capabilities for available operations.", code: .unknown)
            }
            if let extra = Set(cmd.keys).subtracting(["op"]).subtracting(allowed).min() {
                throw AutomationError("\(action.op) (command \(index)): unknown field '\(extra.prefix(64))'. "
                    + (allowed.isEmpty ? "It has no fields." : "Fields: \(allowed.sorted().joined(separator: ", "))."))
            }
            if let empty = cmd.filter({ $0.value is NSNull }).keys.min() {
                throw AutomationError("\(action.op) (command \(index)): '\(empty)' is null. Leave out what you don't need.")
            }
        }
        return request
    }

    /// Says which field of which command could not be read, and what belongs there.
    private static func wrongType(_ error: DecodingError, in data: Data) -> AutomationError {
        let context: DecodingError.Context
        switch error {
        case .typeMismatch(_, let found), .valueNotFound(_, let found), .dataCorrupted(let found): context = found
        case .keyNotFound(let key, let found): context = .init(codingPath: found.codingPath + [key], debugDescription: "")
        @unknown default: return AutomationError(error.localizedDescription)
        }
        let path = context.codingPath
        guard path.count >= 3, path[0].stringValue == "commands", let index = path[1].intValue,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let commands = root["commands"] as? [[String: Any]], commands.indices.contains(index) else {
            return AutomationError(path.isEmpty ? "The request is not valid JSON." : "The request's '\(path.map(\.stringValue).joined(separator: "."))' is missing or has the wrong type.")
        }
        let op = commands[index]["op"] as? String ?? "?", field = path[2].stringValue
        let type = ScriptingAPI.commands.first { $0.name == op }?.fields.first { $0.name == field }?.type
        return AutomationError("\(op.prefix(96)) (command \(index)): '\(field.prefix(64))' has the wrong type. "
            + (type.flatMap { ScriptingAPI.types[$0] }.map { "Expected: \($0)" } ?? "See the command's description."))
    }

    static func name(_ value: String?) throws -> String {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.utf8.count <= 256, !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw AutomationError("Supply a nonempty name of at most 256 UTF-8 bytes without control characters.")
        }
        return value
    }

    static func positions(_ bytes: Data?, cancelled: () -> Bool) throws -> [SIMD3<Double>] {
        guard let bytes, bytes.count > 0, bytes.count <= maxVertices * 24, bytes.count % 24 == 0 else {
            throw AutomationError("Positions require 1...500000 little-endian float64 triples.")
        }
        return try bytes.withUnsafeBytes { raw in
            var out = [SIMD3<Double>]()
            out.reserveCapacity(bytes.count / 24)
            for i in stride(from: 0, to: bytes.count, by: 24) {
                if i % 98304 == 0, cancelled() { throw CancellationError() }
                func read(_ offset: Int) -> Double {
                    Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: i+offset, as: UInt64.self)))
                }
                let p = SIMD3(read(0),read(8),read(16))
                guard p.isFinite, simd_length_squared(p) < 1e20 else { throw AutomationError("Invalid or unbounded position.") }
                out.append(p)
            }
            return out
        }
    }

    static func integers(_ bytes: Data?, maximum: Int) throws -> [UInt32] {
        guard let bytes, !bytes.isEmpty, bytes.count % 4 == 0, bytes.count <= maximum * 4 else {
            throw AutomationError("Invalid little-endian UInt32 geometry array.")
        }
        return bytes.withUnsafeBytes { raw in
            stride(from: 0, to: bytes.count, by: 4).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self)) }
        }
    }

    static func encode(_ mesh: MeshHandle, include: [String] = []) throws -> [String:Any] {
        let extra = include.reduce(0) { total, name in
            switch name {
            case "uvs": total + mesh.cornerCount * 8
            case "colors": total + mesh.cornerCount * 16
            case "materials": total + mesh.faceCount * 4
            default: total + mesh.edgeCount * 8
            }
        }
        guard mesh.vertices.count <= maxVertices, mesh.corners.count <= 2_000_000,
              mesh.vertices.count * 24 + mesh.corners.count * 4 + mesh.faces.count * 4 + extra <= 16 << 20 else {
            throw AutomationError("Mesh exceeds the v1 bulk read budget.", code: .limit)
        }
        var positions = Data(), counts = Data(), indices = Data()
        var map = [UInt64:UInt32]()
        for (i, vertex) in mesh.vertices.enumerated() {
            map[vertex.id] = UInt32(i)
            for d in [vertex.position.x, vertex.position.y, vertex.position.z] {
                withUnsafeBytes(of: d.bitPattern.littleEndian) { positions.append(contentsOf: $0) }
            }
        }
        for face in mesh.faces {
            withUnsafeBytes(of: face.cornerCount.littleEndian) { counts.append(contentsOf: $0) }
            for i in Int(face.cornerStart)..<(Int(face.cornerStart)+Int(face.cornerCount)) {
                guard let index = map[mesh.corners[i].vertexID] else { throw AutomationError("Mesh has a missing vertex.") }
                withUnsafeBytes(of: index.littleEndian) { indices.append(contentsOf: $0) }
            }
        }
        let base: [String:Any] = ["positions":positions.base64EncodedString(), "counts":counts.base64EncodedString(),
                                  "indices":indices.base64EncodedString(), "meshID":mesh.meshID.uuidString]
        guard !include.isEmpty else { return base }
        return base.merging(try AutomationAuthoring.attributes(mesh, include: include, vertexIndex: map)) { first, _ in first }
    }

    public static func prepare(_ data: Data, snapshot: DocumentSnapshot, selection: SelectionState = .init(),
                               services: AutomationServices = .init(),
                               cancelled: () -> Bool = { false }) throws -> AutomationPlan {
        try preview(data, snapshot: snapshot, selection: selection, services: services, cancelled: cancelled).plan
    }

    // A console statement can read an earlier edit before committing the
    // complete request. Only an isolated snapshot is exposed to that reader.
    static func preview(_ data: Data, snapshot: DocumentSnapshot, selection: SelectionState,
                        services: AutomationServices = .init(),
                        cancelled: () -> Bool) throws -> (plan: AutomationPlan, scene: DocumentSnapshot) {
        var progress = AutomationProgress()
        return try preview(data, snapshot: snapshot, selection: selection, services: services,
                           progress: &progress, cancelled: cancelled)
    }

    static func preview(_ data: Data, snapshot: DocumentSnapshot, selection: SelectionState,
                        services: AutomationServices, progress: inout AutomationProgress,
                        cancelled: () -> Bool) throws -> (plan: AutomationPlan, scene: DocumentSnapshot) {
        progress.edits = []
        progress.index = nil
        if cancelled() { throw CancellationError() }
        let request = try decode(data)
        if let id = request.documentID, id != snapshot.documentID { throw AutomationError("Document has changed.") }
        if let rev = request.revision, rev != snapshot.revision { throw AutomationError("Document revision has changed.") }
        let label = try name(request.label ?? "Automation")
        var scene = snapshot, current = selection, edits = [DocumentCommand]()
        var replies = [[String:Any]](), events = [[String:Any]](), remaining = maxBytes
        var verticesRemaining = maxVertices
        progress.authored.topologyChanged = false
        for (index, a) in request.commands.enumerated() {
            if cancelled() { throw CancellationError() }
            progress.index = index
            func wrong(_ reason: String) -> AutomationError {
                AutomationError(request.commands.count > 1 ? "\(a.op) (command \(index)): \(reason)" : "\(a.op): \(reason)")
            }
            var output: [String:Any] = ["op":a.op]
            var command: DocumentCommand?
            func object() throws -> SceneObject {
                guard let id = a.id else { throw wrong("'id' is required.") }
                guard let obj = scene.objects[id] else { throw wrong("there is no object with the ID \(id.uuidString.lowercased()).") }
                return obj
            }
            func mesh() throws -> MeshHandle {
                let owner = try object()
                guard let id = owner.kind.meshData?.meshID, let m = scene.meshes[id] else { throw wrong("‘\(owner.name)’ is not a mesh object.") }
                return m
            }
            func selectionIDs() throws -> [ObjectID] {
                guard let ids = a.ids, ids.count <= 65536, Set(ids).count == ids.count else { throw wrong("'ids' must be a list of up to 65536 different IDs.") }
                if let missing = ids.first(where: { scene.objects[$0] == nil }) { throw wrong("there is no object with the ID \(missing.uuidString.lowercased()).") }
                return ids
            }
            func vector(_ values: [Double], _ field: String) throws -> SIMD3<Double> {
                guard values.count == 3, values.allSatisfy(\.isFinite) else { throw wrong("'\(field)' must be 3 numbers: x, y, z.") }
                return SIMD3(values[0], values[1], values[2])
            }
            switch a.op {
            case "capabilities":
                output["operations"] = operations
                output["properties"] = ["translation.x","translation.y","translation.z","scale.x","scale.y","scale.z"]
                output["limits"] = ["commands":maxCommands, "requestBytes":maxBytes, "vertices":maxVertices]
                output["events"] = ["object","mesh","graph","selection","property"]
                output["geometry"] = ["positions":"float64x3-le","counts":"uint32-le","indices":"uint32-le",
                                      "uvs":"float32x2-le","colors":"float32x4-le","materials":"uint32-le",
                                      "edges":"uint32x2-le","edgeFlags":"uint32-le"]
                output["meshOperations"] = AutomationAuthoring.meshOperations
                output["modifiers"] = AutomationModifiers.kinds
            case "objects.list":
                let offset = a.offset ?? 0, count = a.count ?? 256
                guard (0...scene.objectOrder.count).contains(offset), (1...4096).contains(count) else {
                    throw wrong("'offset' must be 0 to \(scene.objectOrder.count) and 'count' 1 to 4096.")
                }
                output["total"] = scene.objectOrder.count
                output["objects"] = scene.objectOrder.dropFirst(offset).prefix(count).compactMap { id -> [String:Any]? in
                    guard let obj = scene.objects[id] else { return nil }
                    var item: [String:Any] = ["id":id.uuidString,"name":obj.name]
                    if let mesh = obj.kind.meshData { item["meshID"] = mesh.meshID.uuidString }
                    if let parent = obj.parentID { item["parentID"] = parent.uuidString }
                    return item
                }
            case "object.get":
                let obj = try object(), t = obj.transform
                output["id"] = obj.id.uuidString
                output["name"] = obj.name
                output["translation"] = [t.translation.x, t.translation.y, t.translation.z]
                output["rotation"] = [t.rotation.x, t.rotation.y, t.rotation.z, t.rotation.w]
                let degrees = t.rotation.toEulerXYZDegrees()
                output["degrees"] = [degrees.x, degrees.y, degrees.z]
                output["scale"] = [t.scale.x, t.scale.y, t.scale.z]
                output["visible"] = scene.effectiveViewportVisible(objectID: obj.id)
                if let mesh = obj.kind.meshData { output["meshID"] = mesh.meshID.uuidString }
                if let parent = obj.parentID { output["parentID"] = parent.uuidString }
            case "selection.get":
                output["ids"] = current.selectedObjectIDs.map(\.uuidString)
            case "selection.set":
                let ids = try selectionIDs()
                current = SelectionState(selectedObjectIDs: ids, activeObjectID: ids.last)
                output["count"] = ids.count
                events.append(["kind":"selection","index":index])
            case "object.add", "mesh.add":
                guard let id = a.id, let mid = a.meshID, scene.objects[id] == nil, scene.meshes[mid] == nil else { throw wrong("'id' and 'meshID' must be new UUIDs.") }
                let title = freeName(try name(a.name), among: scene.objects.values.lazy.map(\.name))
                if a.op == "object.add" {
                    guard let shape = a.primitive, PrimitiveKind.scriptNames.contains(shape) else {
                        throw wrong("'primitive' must be cube, plane, sphere, cylinder, cone, torus, circle or geoSphere.")
                    }
                    let kind: PrimitiveKind
                    do { kind = try PrimitiveKind(shape, size: a.size.map { try vector($0, "size") }) } catch let error as PolyCoreError { throw wrong(error.localizedDescription) }
                    command = .addPrimitive(name: title, kind: kind, objectID: id, meshID: mid)
                } else {
                    let built = try AutomationAuthoring.buildMesh(a, id: mid, cancelled: cancelled)
                    let slots = 1 + Int(built.faces.map(\.materialSlot).max() ?? 0)
                    let obj = SceneObject(id: id, name: title, collectionID: scene.rootCollectionID,
                                          kind: .mesh(.init(meshID: mid, materialSlots: Array(repeating: nil, count: slots))))
                    command = .addObject(object: obj, mesh: built, meshName: title)
                }
                output["id"] = id.uuidString
                output["meshID"] = mid.uuidString
                output["name"] = title
            case "object.rename": command = .renameObject(objectID: try object().id, newName: try name(a.name))
            case "object.remove":
                let ids = try selectionIDs()
                let removal = FigureRemoval(of: ids, in: scene).command(deleting: ids, keepChildren: true, in: scene)
                command = services.settle?(removal, scene) ?? removal
            case "object.visibility":
                guard let visible = a.visible else { throw wrong("'visible' must be true or false.") }
                command = .setVisibility(objectIDs: try selectionIDs(), viewportVisible: visible)
            case "object.parent":
                command = .reparentObject(objectID: try object().id, newParentID: a.parentID, preserveWorld: a.preserveWorld ?? true)
            case "object.transform":
                let obj = try object()
                var transform = obj.transform
                guard a.translation != nil || a.scale != nil || a.rotation != nil || a.degrees != nil else { throw wrong("give 'translation', 'rotation', 'degrees' or 'scale'.") }
                guard a.rotation == nil || a.degrees == nil else { throw wrong("give 'rotation' or 'degrees', not both.") }
                if let v = a.translation { transform.translation = try vector(v, "translation") }
                if let v = a.scale { transform.scale = try vector(v, "scale") }
                if let v = a.degrees { transform.rotation = .fromEulerXYZDegrees(try vector(v, "degrees")) }
                if let q = a.rotation {
                    // Three numbers are the degrees that the inspector shows.
                    let turn = q.count == 3 && q.allSatisfy(\.isFinite) ? Quatd.fromEulerXYZDegrees(SIMD3(q[0], q[1], q[2]))
                        : q.count == 4 ? Quatd(x: q[0], y: q[1], z: q[2], w: q[3]) : nil
                    guard let rotation = turn?.normalized() else {
                        throw wrong("'rotation' must be 3 numbers, the degrees around x, y and z, or a quaternion of 4 numbers: x, y, z, w.")
                    }
                    transform.rotation = rotation
                }
                command = .setTransform(objectID: obj.id, transform: try transform.normalized())
            case "property.get","property.set":
                let obj = try object()
                var t = obj.transform
                let known = wrong("'property' must be translation or scale with .x, .y or .z.")
                guard let token = a.property else { throw known }
                let parts = token.components(separatedBy: ".")
                guard parts.count == 2, let axis = ["x","y","z"].firstIndex(of: parts[1]),
                      ["translation","scale"].contains(parts[0]) else { throw known }
                let scale = parts[0] == "scale"
                if a.op == "property.set" {
                    guard let value = a.value else { throw wrong("'value' is required.") }
                    if scale { t.scale[axis] = value } else { t.translation[axis] = value }
                    command = .setTransform(objectID: obj.id, transform: try t.normalized())
                }
                output["value"] = scale ? t.scale[axis] : t.translation[axis]
            case "mesh.read":
                let value = try mesh()
                verticesRemaining -= value.vertexCount
                guard verticesRemaining >= 0 else { throw wrong("one request reads at most \(maxVertices) points. Read fewer meshes at a time.") }
                output.merge(try encode(value, include: a.include ?? [])) { _,new in new }
            case "mesh.positions":
                let value = try mesh()
                let points = try positions(a.positions, cancelled: cancelled)
                guard points.count == value.vertexCount else { throw wrong("the mesh has \(value.vertexCount) points, and 'positions' has \(points.count).") }
                let rebuilt = try value.rebuildingWithPositions(points).get()
                command = .replaceMesh(meshID: value.meshID, newMesh: rebuilt, label: label)
            case "graph.get", "graph.mute", "graph.clear":
                let obj = try object()
                guard var graph = obj.kind.meshData?.geometryGraph else { throw wrong("‘\(obj.name)’ has no geometry nodes.") }
                if a.op == "graph.get" {
                    output["nodes"] = graph.nodes.map { ["id":$0.id.uuidString,"name":$0.name,"muted":$0.muted] as [String:Any] }
                } else if a.op == "graph.clear" { command = .setGeometryGraph(objectID: obj.id, graph: nil) }
                else {
                    guard let n = graph.nodes.firstIndex(where: { $0.id == a.nodeID }), let value = a.muted else {
                        throw wrong("'nodeID' must be a node of this object, and 'muted' true or false.")
                    }
                    graph.nodes[n].muted = value
                    command = .setGeometryGraph(objectID: obj.id, graph: graph)
                }
            default:
                let outcome = try AutomationOrganizing.perform(a, scene: scene)
                    ?? AutomationColors.perform(a, scene: scene, cancelled: cancelled)
                    ?? AutomationPalette.perform(a, scene: scene)
                    ?? AutomationVolumes.perform(a, scene: scene)
                    ?? AutomationEffects.perform(a, scene: scene, services: services, cancelled: cancelled)
                    ?? AutomationSharing.perform(a, scene: scene)
                    ?? AutomationStage.perform(a, scene: scene)
                    ?? AutomationAnimation.perform(a, scene: scene)
                    ?? AutomationCompositing.perform(a, scene: scene)
                    ?? AutomationTextures.perform(a, scene: scene, services: services)
                    ?? AutomationRigging.perform(a, scene: scene, services: services) ?? AutomationAuthoring.perform(a, scene: scene, label: label, results: &progress.authored,
                                                              services: services, cancelled: cancelled)
                output.merge(outcome.output) { _,new in new }
                command = outcome.command
            }
            if let command {
                let outcome = try DocumentReducer.apply(command: command, to: scene, selection: current, nextRevision: scene.revision).get()
                progress.editBytes += max(outcome.estimatedDeltaBytes, 0)
                guard progress.editBytes <= TransactionHistory.defaultBudgetBytes else {
                    throw AutomationError("Edits exceed the v1 undo memory budget. Split the operation into smaller groups.", code: .limit)
                }
                scene = outcome.snapshot
                current = outcome.selection
                edits.append(command)
                events.append(["kind":String(a.op.prefix { $0 != "." }),"index":index,
                               "objects":outcome.inversePatch.affectedObjectIDs.map(\.uuidString)])
            }
            remaining -= try JSONSerialization.data(withJSONObject: output).count
            guard remaining >= 0 else { throw AutomationError("Reply exceeds the maximum size. Use a smaller page.", code: .limit) }
            replies.append(output)
        }
        progress.index = nil
        if cancelled() { throw CancellationError() }
        if !edits.isEmpty, request.commands.contains(where: { $0.op == "selection.set" }) {
            edits.append(.selectObjects(ids: current.selectedObjectIDs))
        } else if progress.authored.topologyChanged, current.mode != .object {
            // Component IDs held by an open edit session may no longer exist.
            current = SelectionState(selectedObjectIDs: current.selectedObjectIDs, activeObjectID: current.selectedObjectIDs.last)
            edits.append(.selectObjects(ids: current.selectedObjectIDs))
        }
        let result: [String:Any] = ["version":version,"label":label,"documentID":snapshot.documentID.uuidString,
            "revision":snapshot.revision,"results":replies,"events":events,"undoSteps":edits.isEmpty ? 0 : 1,
            "selection":current.selectedObjectIDs.map(\.uuidString)]
        let reply = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys,.withoutEscapingSlashes])
        guard reply.count <= maxBytes else { throw AutomationError("Reply exceeds 24 MiB.", code: .limit) }
        // Once for all commands together: hair and skirts lie as the last pose wants it.
        if let settled = services.settlePoses?(.batch(commands: edits, label: label), snapshot) {
            let chosen = edits.filter { if case .selectObjects = $0 { true } else { false } }.suffix(1)
            edits = [settled] + chosen
            scene = try DocumentReducer.apply(command: settled, to: snapshot, selection: selection, nextRevision: snapshot.revision).get().snapshot
        }
        progress.edits = edits
        if !edits.isEmpty {
            edits.insert(.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), at: 0)
        }
        let plan = AutomationPlan(documentID: snapshot.documentID, revision: snapshot.revision,
            command: edits.isEmpty ? nil : .batch(commands: edits, label: label), selection: current, reply: reply)
        return (plan, scene)
    }
}
