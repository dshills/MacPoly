import Foundation
import PolyCore
import PolyGeometry
import simd

/// Work the document model cannot do alone. The caller supplies it. A request
/// can name neither a service nor a file.
public struct AutomationServices: Sendable {
    /// Bakes an object's stack through one modifier, up to a triangle budget.
    public typealias ModifierBake = @Sendable (ObjectID, ModifierID, DocumentSnapshot, _ maxTriangles: Int) throws -> MeshHandle
    public var bakeModifiers: ModifierBake?
    public typealias TextureCombine = @Sendable ([ObjectID], TextureSetSettings, DocumentSnapshot) throws -> TextureSetResult
    public typealias TextureBake = @Sendable ([DetailPair], DetailBakeSettings, DocumentSnapshot) throws -> TextureSetResult
    /// Draws the textures of several objects into one shared set.
    public var combineTextures: TextureCombine?
    /// Draws detailed models into the textures of their low-poly copies.
    public var bakeTextures: TextureBake?
    public typealias LightBake = @Sendable ([ObjectID], LightBakeSettings, DocumentSnapshot) throws -> LightBakeResult
    public typealias LightRemoval = @Sendable ([ObjectID], DocumentSnapshot) throws -> DocumentCommand
    /// Draws the light that falls on objects into one image with a UV map of its own.
    public var bakeLight: LightBake?
    public var removeLight: LightRemoval?
    public typealias PointLightBake = @Sendable ([ObjectID], LightBakeSettings, DocumentSnapshot) throws -> PointLightResult
    /// Keeps the light that falls on objects in the points of their meshes.
    public var bakePointLight: PointLightBake?
    /// Sets how much an IK chain counts and keeps the bones where they are.
    public typealias IKMatch = @Sendable (SkeletonResource, _ ikID: UUID, _ weight: Double, DocumentSnapshot) throws -> SkeletonResource
    public var matchIK: IKMatch?
    /// Images the user supplied for this request. They join the document only
    /// when a command binds one to a material.
    public var images: [ImageID: ImageResource]
    /// Moments from the clips that move a mesh, so that it can be made simpler and still bend well.
    /// Adds the swing of a figure's hair to a change of its hair or clips.
    /// The same edits with hair and skirts settled in the poses and keys that they changed, or nil when there is nothing to settle.
    public var settlePoses: (@Sendable (DocumentCommand, DocumentSnapshot) -> DocumentCommand?)?
    public var swingHair: (@Sendable (DocumentCommand, SkeletonID, DocumentSnapshot) throws -> DocumentCommand)?
    public var budgetPoses: (@Sendable (ObjectID, DocumentSnapshot) -> [Double])?

    /// Takes bones away for a game and keeps the look of every clip.
    public typealias FewerBones = @Sendable (SkeletonID, BoneReduction, DocumentSnapshot) throws -> (command: DocumentCommand, output: [String: Any])
    public var reduceBones: FewerBones?

    /// Puts objects on bones and takes them off. The notes say what a person should know.
    public typealias Attachments = @Sendable (BoneAttachmentRequest, DocumentSnapshot) throws -> (command: DocumentCommand, notes: [String])
    public var attachments: Attachments?
    /// Poses fingers, and closes hands around objects.
    public var poseHands: (@Sendable (HandRequest, DocumentSnapshot) throws -> HandResult)?

    /// Adds what else has to happen in the same step, such as letting go of what a deleted bone held.
    public var settle: (@Sendable (DocumentCommand, DocumentSnapshot) -> DocumentCommand)?

    /// Looks at the clips of an armature the way a player would.
    public typealias MotionReport = @Sendable (SkeletonID, _ clip: ClipID?, _ speed: Double?, DocumentSnapshot) throws -> [[String: Any]]
    public var checkMotion: MotionReport?

    /// Breaks a mesh object into pieces.
    public typealias Shattering = @Sendable (ObjectID, ShatterSettings, DocumentSnapshot) throws -> ShatterResult
    public var shatter: Shattering?
    /// What shattered pieces need to carry themselves.
    public var footing: (@Sendable (ShatterGroup, DocumentSnapshot) throws -> ShatterFooting?)?

    /// Brings a clip of one armature to another.
    public typealias MoveTransfer = @Sendable (_ clip: ClipID, _ source: SkeletonID, _ target: SkeletonID, MoveTransferOptions, DocumentSnapshot) throws -> (command: DocumentCommand, output: [String: Any])
    public var transferMotion: MoveTransfer?

    public init(bakeModifiers: ModifierBake? = nil, combineTextures: TextureCombine? = nil, bakeTextures: TextureBake? = nil,
                matchIK: IKMatch? = nil, checkMotion: MotionReport? = nil, transferMotion: MoveTransfer? = nil, shatter: Shattering? = nil,
                images: [ImageID: ImageResource] = [:],
                settle: (@Sendable (DocumentCommand, DocumentSnapshot) -> DocumentCommand)? = nil,
                attachments: Attachments? = nil) {
        self.settle = settle
        self.attachments = attachments
        self.bakeModifiers = bakeModifiers
        self.combineTextures = combineTextures
        self.bakeTextures = bakeTextures
        self.matchIK = matchIK
        self.checkMotion = checkMotion
        self.transferMotion = transferMotion
        self.shatter = shatter
        self.images = images
    }
}

/// Mesh, material and modifier commands of `AutomationRegistry`. Each one plans
/// existing document commands against an isolated scene and changes nothing.
enum AutomationAuthoring {
    typealias Action = AutomationRegistry.Action

    static let maxCorners = 2_000_000
    static let maxFaceSlots = 64

    static let fields: [String: Set<String>] = [
        "mesh.replace": ["id", "positions", "counts", "indices", "uvs", "colors", "materials"],
        "mesh.edit": ["id", "operation", "part", "vertices", "edges", "faces", "target", "settings"],
        "mesh.reduce": ["id", "triangles", "protect", "protection", "symmetric"],
        "materials.list": ["offset", "count"], "images.list": ["offset", "count"],
        "material.slots": ["id"],
        "material.add": ["materialID", "name", "settings"], "material.set": ["materialID", "name", "settings"],
        "material.assign": ["id", "slot", "materialID"], "material.unassign": ["id", "slot"],
        "material.texture": ["materialID", "channel", "imageID", "settings"],
        "material.clearTexture": ["materialID", "channel"],
        "modifiers.list": ["id"],
        "modifier.add": ["id", "modifierID", "kind", "name", "enabled", "index", "settings"],
        "modifier.set": ["id", "modifierID", "name", "enabled", "settings"],
        "modifier.move": ["id", "modifierID", "index"], "modifier.remove": ["id", "modifierID"],
        "modifier.apply": ["id", "modifierID"]
    ]

    static let meshAttributes = ["uvs", "colors", "materials", "edges", "edgeFlags"]

    /// Components produced by the latest mesh.edit of each object, for "result".
    struct Results {
        struct Components { let domain: ComponentDomain; let ids: [UInt64] }
        var latest: [ObjectID: Components] = [:]
        var topologyChanged = false
    }

    struct Outcome {
        var output: [String: Any] = [:]
        var command: DocumentCommand?
    }

    static func perform(_ a: Action, scene: DocumentSnapshot, label: String, results: inout Results,
                        services: AutomationServices, cancelled: () -> Bool) throws -> Outcome {
        func object() throws -> (SceneObject, MeshObjectData, MeshHandle) {
            guard let id = a.id, let object = scene.objects[id], let data = object.kind.meshData,
                  let mesh = scene.meshes[data.meshID] else {
                throw AutomationError("\(a.op): 'id' must name an existing mesh object.")
            }
            return (object, data, mesh)
        }
        func material() throws -> MaterialResource {
            guard let id = a.materialID, let material = scene.materials[id] else {
                throw AutomationError("\(a.op): 'materialID' must name an existing material. materials.list shows them.")
            }
            return material
        }
        func modifier(_ data: MeshObjectData) throws -> ModifierSpec {
            guard let id = a.modifierID, let spec = data.modifiers.first(where: { $0.id == id }) else {
                throw AutomationError("\(a.op): 'modifierID' must name a modifier on this object.")
            }
            return spec
        }
        func channel() throws -> TextureMapSlot {
            guard let slot = a.channel.flatMap(TextureMapSlot.init(rawValue:)) else {
                throw AutomationError("\(a.op): 'channel' must be one of \(TextureMapSlot.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            return slot
        }
        func slot() throws -> Int {
            let slot = a.slot ?? 0
            guard (0..<MeshObjectData.maxMaterialSlots).contains(slot) else {
                throw AutomationError("\(a.op): 'slot' must be from 0 to \(MeshObjectData.maxMaterialSlots - 1).")
            }
            return slot
        }
        func page<T>(_ items: [T]) throws -> ArraySlice<T> {
            let offset = a.offset ?? 0, count = a.count ?? 256
            guard (0...items.count).contains(offset), (1...4096).contains(count) else {
                throw AutomationError("\(a.op): use an offset within the list and a count from 1 to 4096.")
            }
            return items.dropFirst(offset).prefix(count)
        }

        var result = Outcome()
        switch a.op {
        case "mesh.replace":
            let (_, data, _) = try object()
            guard scene.geometrySources[data.meshID] == nil, scene.sculpts[data.meshID] == nil else {
                throw AutomationError("mesh.replace: convert a copy of this curve, text or sculpt to a mesh first.")
            }
            // Every linked object needs the slots its new faces name.
            var slots = max(1, data.materialSlots.count)
            for user in scene.objectsUsingMesh(data.meshID) {
                guard let bound = scene.objects[user]?.kind.meshData, bound.skinBinding == nil, bound.shapeKeys.isEmpty else {
                    throw AutomationError("mesh.replace: new topology would invalidate skin weights or shape keys.")
                }
                slots = min(slots, max(1, bound.materialSlots.count))
            }
            let built = try buildMesh(a, id: data.meshID, slotLimit: slots, cancelled: cancelled)
            for user in scene.objectsUsingMesh(data.meshID) { results.latest[user] = nil }
            results.topologyChanged = true
            result.command = .replaceMesh(meshID: data.meshID, newMesh: built, label: label)
            result.output = counts(built)

        case "mesh.edit":
            let (object, data, mesh) = try object()
            let (edited, components) = try editMesh(a, object: object, mesh: mesh, scene: scene, label: label,
                                                    previous: results.latest[object.id])
            try requireBounded(edited, a.op)
            // Linked objects share this cage, so their earlier results are stale too.
            for user in scene.objectsUsingMesh(data.meshID) { results.latest[user] = nil }
            results.latest[object.id] = components
            results.topologyChanged = true
            result.command = .replaceMesh(meshID: data.meshID, newMesh: edited, label: label)
            result.output = counts(edited)
            result.output["resultCount"] = components?.ids.count ?? 0

        case "mesh.reduce":
            let (object, data, _) = try object()
            guard let triangles = a.triangles else { throw AutomationError("\(a.op): 'triangles' is missing.") }
            do {
                let budget = TriangleBudget(triangles: triangles, protected: try scene.budgetParts(named: a.protect ?? [], on: object.id),
                                            protection: a.protection ?? 0.8, symmetric: a.symmetric ?? true)
                let made = try scene.triangleBudget(budget, for: object.id, poses: services.budgetPoses?(object.id, scene) ?? [])
                for user in scene.objectsUsingMesh(data.meshID) { results.latest[user] = nil }
                results.topologyChanged = true
                result.command = made.command
                result.output = counts(made.mesh)
                result.output["triangles"] = made.after
                result.output["before"] = made.before
                result.output["notes"] = made.notes
            } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)")
            } catch let error as TriangleBudget.Refusal { throw AutomationError("\(a.op): \(error.message)") }

        case "materials.list":
            let all = scene.materials.values.sorted { $0.id < $1.id }
            result.output = ["total": all.count, "materials": try page(all).map(describe)]

        case "images.list":
            let all = scene.images.values.sorted { $0.id < $1.id }
            result.output = ["total": all.count, "images": try page(all).map(describe)]

        case "material.slots":
            result.output["slots"] = try object().1.materialSlots.map { $0?.uuidString as Any? ?? NSNull() }

        case "material.add":
            guard let id = a.materialID, scene.materials[id] == nil else {
                throw AutomationError("material.add: 'materialID' must be a new UUID.")
            }
            var material = MaterialResource(id: id, name: freeName(try AutomationRegistry.name(a.name), among: scene.materials.values.lazy.map(\.name)))
            try configure(&material, settings: a.settings, context: a.op)
            result.command = .createMaterial(material: material)
            result.output = ["materialID": id.uuidString, "name": material.name]

        case "material.set":
            var material = try material()
            guard a.name != nil || a.settings?.isEmpty == false else {
                throw AutomationError("material.set: supply 'name' or 'settings'.")
            }
            if a.name != nil { material.name = try AutomationRegistry.name(a.name) }
            try configure(&material, settings: a.settings, context: a.op)
            result.command = .updateMaterial(material: material)

        case "material.assign":
            result.command = .assignMaterial(objectID: try object().0.id, slotIndex: try slot(), materialID: try material().id)

        case "material.unassign":
            let (object, data, _) = try object()
            let slot = try slot()
            guard data.materialSlots.indices.contains(slot) else {
                throw AutomationError("material.unassign: this object has no slot \(slot).")
            }
            result.command = .assignMaterial(objectID: object.id, slotIndex: slot, materialID: nil)

        case "material.texture":
            var material = try material()
            guard let id = a.imageID, let image = scene.images[id] ?? services.images[id], !image.isMissingOrCorrupt else {
                throw AutomationError("material.texture: 'imageID' must name an intact image in this document or one supplied for this run.")
            }
            var settings = AutomationSettings(a.settings, context: a.op)
            let wrap: SamplerWrap = try settings.choice("wrap", .repeat)
            let filter: SamplerFilter = try settings.choice("filter", .linear)
            try settings.finish()
            bind(.init(imageID: id, wrapS: wrap, wrapT: wrap, minFilter: filter, magFilter: filter),
                 to: try channel(), of: &material)
            let update = DocumentCommand.updateMaterial(material: material)
            result.command = scene.images[id] == nil ? .batch(commands: [.addImage(image: image), update], label: label) : update

        case "material.clearTexture":
            var material = try material()
            bind(nil, to: try channel(), of: &material)
            result.command = .updateMaterial(material: material)

        case "modifiers.list":
            result.output["modifiers"] = try object().1.modifiers.map(describe)

        case "modifier.add":
            let (object, data, _) = try object()
            guard let id = a.modifierID, !data.modifiers.contains(where: { $0.id == id }) else {
                throw AutomationError("modifier.add: 'modifierID' must be a new UUID.")
            }
            guard let name = a.kind else { throw AutomationError("modifier.add: 'kind' is required.") }
            if let index = a.index, !(0...data.modifiers.count).contains(index) {
                throw AutomationError("modifier.add: 'index' must be from 0 to \(data.modifiers.count).")
            }
            let kind = try AutomationModifiers.make(name, settings: a.settings ?? [:], context: a.op,
                                                    target: { try target($0, host: object, scene: scene, op: a.op, kind: name) }).fittingFollow(host: object.id, in: scene)
            let spec = ModifierSpec(id: id, name: try a.name.map { try AutomationRegistry.name($0) },
                                    enabled: a.enabled ?? true, kind: kind)
            result.command = .addModifier(objectID: object.id, modifier: spec, index: a.index)
            result.output = ["modifierID": id.uuidString]

        case "modifier.set":
            let (object, data, _) = try object()
            var spec = try modifier(data)
            guard a.name != nil || a.enabled != nil || a.settings?.isEmpty == false else {
                throw AutomationError("modifier.set: supply 'name', 'enabled' or 'settings'.")
            }
            if a.name != nil { spec.name = try AutomationRegistry.name(a.name) }
            spec = try changed(spec, enabled: a.enabled, settings: a.settings, host: object, scene: scene, op: a.op)
            result.command = .updateModifier(objectID: object.id, modifier: spec)

        case "modifier.move":
            let (object, data, _) = try object()
            let spec = try modifier(data)
            guard let index = a.index, data.modifiers.indices.contains(index) else {
                throw AutomationError("modifier.move: 'index' must be from 0 to \(data.modifiers.count - 1).")
            }
            result.command = .reorderModifier(objectID: object.id, modifierID: spec.id, toIndex: index)

        case "modifier.remove":
            let (object, data, _) = try object()
            result.command = .removeModifier(objectID: object.id, modifierID: try modifier(data).id)

        case "modifier.apply":
            let (object, data, _) = try object()
            let spec = try modifier(data)
            guard let bake = services.bakeModifiers else {
                throw AutomationError("modifier.apply: this client cannot evaluate modifiers.")
            }
            let baked = try bake(object.id, spec.id, scene, maxCorners / 3)
            try requireBounded(baked, a.op)
            results.latest[object.id] = nil
            results.topologyChanged = true
            result.command = .applyModifiersThrough(objectID: object.id, modifierID: spec.id, evaluatedMesh: baked)
            result.output = counts(baked)

        default:
            throw AutomationError("Unsupported operation '\(a.op.prefix(96))'.", code: .unknown)
        }
        return result
    }

    /// A modifier with new settings. Those that are not named stay as they are.
    static func changed(_ modifier: ModifierSpec, enabled: Bool?, settings: [String: AutomationValue]?, host: SceneObject,
                        scene: DocumentSnapshot, op: String) throws -> ModifierSpec {
        var spec = modifier
        if let enabled { spec.enabled = enabled }
        if let settings, !settings.isEmpty {
            let current = AutomationModifiers.describe(spec.kind)
            guard let base = current.settings else {
                throw AutomationError("\(op): the settings of a \(current.kind) modifier are not available to commands.")
            }
            var merged = base.merging(settings) { $1 }
            // Following something else starts from where both stand now.
            if let followed = settings["targetObject"], followed != base["targetObject"], settings["fit"] == nil { merged["fit"] = nil }
            spec.kind = try AutomationModifiers.make(current.kind, settings: merged, context: op,
                                                     target: { try target($0, host: host, scene: scene, op: op, kind: current.kind) }).fittingFollow(host: host.id, in: scene)
        }
        return spec
    }

    private static func target(_ text: String, host: SceneObject, scene: DocumentSnapshot, op: String, kind: String = "") throws -> ObjectID {
        if AutomationShaping.kinds.contains(kind) {
            // Cameras and empty objects steer these as well.
            guard let id = ObjectID(uuidString: text), id != host.id, scene.objects[id] != nil else {
                throw AutomationError("\(op): \(kind) must name another object of this project.")
            }
            return id
        }
        guard let id = ObjectID(uuidString: text), id != host.id, scene.objects[id]?.kind.meshData != nil else {
            throw AutomationError("\(op): 'targetObject' must name another mesh object.")
        }
        return id
    }

    static func requireBounded(_ mesh: MeshHandle, _ op: String) throws {
        guard mesh.vertexCount <= AutomationRegistry.maxVertices, mesh.cornerCount <= maxCorners else {
            throw AutomationError("\(op): the result exceeds \(AutomationRegistry.maxVertices) vertices or \(maxCorners) corners.", code: .limit)
        }
    }

    private static func counts(_ mesh: MeshHandle) -> [String: Any] {
        ["vertexCount": mesh.vertexCount, "edgeCount": mesh.edgeCount, "faceCount": mesh.faceCount]
    }
}

// MARK: - Mesh buffers

extension AutomationAuthoring {
    /// Shared by mesh.add and mesh.replace.
    static func buildMesh(_ a: Action, id: MeshID, slotLimit: Int = maxFaceSlots, cancelled: () -> Bool) throws -> MeshHandle {
        let points = try AutomationRegistry.positions(a.positions, cancelled: cancelled)
        let counts = try AutomationRegistry.integers(a.counts, maximum: AutomationRegistry.maxVertices)
        let indices = try AutomationRegistry.integers(a.indices, maximum: maxCorners)
        guard counts.allSatisfy({ (3...4096).contains($0) }),
              counts.reduce(0, { $0 + Int($1) }) == indices.count else {
            throw AutomationError("\(a.op): each face needs 3 to 4096 corners, and 'counts' must add up to the number of indices.")
        }
        guard indices.allSatisfy({ $0 < points.count }) else {
            throw AutomationError("\(a.op): a face index is outside the \(points.count) supplied positions.")
        }
        let uvs = try a.uvs.map { try floats($0, count: indices.count * 2, "\(a.op): 'uvs' needs two finite float32 values per corner.") }
        let colors = try a.colors.map { try floats($0, count: indices.count * 4, "\(a.op): 'colors' needs four finite float32 values per corner.") }
        let slots = try a.materials.map { try AutomationRegistry.integers($0, maximum: AutomationRegistry.maxVertices) }
        if let slots {
            guard slots.count == counts.count, slots.allSatisfy({ $0 < slotLimit }) else {
                throw AutomationError("\(a.op): 'materials' needs one slot below \(slotLimit) per face.")
            }
        }
        if cancelled() { throw CancellationError() }
        let mesh: MeshHandle
        do {
            mesh = try MeshHandle.buildFromRaw(id: id, positions: points, faceCornerCounts: counts, faceVertexIndices: indices,
                cornerUVs: uvs.map { v in stride(from: 0, to: v.count, by: 2).map { SIMD2(v[$0], v[$0 + 1]) } },
                faceMaterialSlots: slots).get().mesh
        } catch let error as PolyCoreError {
            guard case .geometryFailure(_, _, let diagnostics) = error,
                  let words = RawMeshProblems.explain(diagnostics, positions: points, counts: counts, indices: indices) else { throw error }
            throw AutomationError("\(a.op): \(words)")
        }
        guard let colors else { return mesh }
        return try mesh.addingColorLayer(name: "Color", colors: stride(from: 0, to: colors.count, by: 4).map {
            SIMD4(colors[$0], colors[$0 + 1], colors[$0 + 2], colors[$0 + 3])
        })
    }

    private static func floats(_ bytes: Data, count: Int, _ message: String) throws -> [Float] {
        guard bytes.count == count * 4 else { throw AutomationError(message) }
        let values = bytes.withUnsafeBytes { raw in
            (0..<count).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
        }
        guard values.allSatisfy({ $0.isFinite && abs($0) <= 1e9 }) else { throw AutomationError(message) }
        return values
    }

    /// Optional companions of the positions, counts and indices in mesh.read.
    static func attributes(_ mesh: MeshHandle, include: [String], vertexIndex: [UInt64: UInt32]) throws -> [String: Any] {
        guard Set(include).count == include.count, Set(include).isSubset(of: meshAttributes) else {
            throw AutomationError("mesh.read: 'include' accepts each of \(meshAttributes.joined(separator: ", ")) once.")
        }
        var output: [String: Any] = [:]
        func words(_ values: some Sequence<UInt32>) -> String {
            var data = Data()
            for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
            return data.base64EncodedString()
        }
        for name in include {
            switch name {
            case "uvs": output[name] = words(mesh.corners.lazy.flatMap { [$0.uv.x.bitPattern, $0.uv.y.bitPattern] })
            case "colors":
                // Omitted when the mesh has no color layer.
                guard let colors = mesh.cornerColors() else { continue }
                output[name] = words(colors.lazy.flatMap { [$0.x.bitPattern, $0.y.bitPattern, $0.z.bitPattern, $0.w.bitPattern] })
            case "materials": output[name] = words(mesh.faces.lazy.map(\.materialSlot))
            case "edges":
                output[name] = words(try mesh.edges.flatMap { edge -> [UInt32] in
                    guard let a = vertexIndex[edge.v0], let b = vertexIndex[edge.v1] else { throw AutomationError("Mesh has a missing vertex.") }
                    return [a, b]
                })
            default: output[name] = words(mesh.edges.lazy.map(\.flags))
            }
        }
        return output
    }
}

// MARK: - Mesh editing

extension AutomationAuthoring {
    private enum Domain { case only(ComponentDomain), any }

    static let meshOperations = ["bevel", "bridge", "clearSeam", "clearSharp", "cut", "delete", "dissolve", "dissolveVertices", "extrude", "fill",
        "flipNormals", "gridFill", "inset", "loopCut", "markSeam", "markSharp", "merge", "poke", "recalculateNormals", "rotate", "scale",
        "shadeFlat", "shadeSmooth", "shrinkFatten", "smooth", "sphere", "spin", "split", "subdivide", "translate", "triangulate",
        "uvProject", "uvUnwrap", "weld"] + MeshTool.allCases.map(\.rawValue)

    private static func editMesh(_ a: Action, object: SceneObject, mesh: MeshHandle, scene: DocumentSnapshot, label: String,
                                 previous: Results.Components?) throws -> (MeshHandle, Results.Components?) {
        guard let name = a.operation else { throw AutomationError("mesh.edit: 'operation' is required.") }
        let context = "mesh.edit \(name.prefix(32))"
        var s = AutomationSettings(a.settings, context: context)
        let seam = UInt32(PG_EDGE_SEAM.rawValue)
        var domain = Domain.only(.face)
        var growth = 1
        var operation: MeshEditOperation?

        switch name {
        case "extrude":
            operation = .extrude(distance: try s.number("distance", in: -1e6...1e6), individual: try s.flag("individual", false))
            growth = 5
        case "inset":
            operation = .inset(thickness: try s.number("thickness", in: 0...1e6), depth: try s.number("depth", 0, in: -1e6...1e6), individual: try s.flag("individual", false))
            growth = 5
        case "poke":
            operation = .poke(offset: try s.number("offset", 0, in: -1e6...1e6))
            growth = 3
        case "subdivide":
            let cuts = try s.integer("cuts", 1, in: 1...4)
            operation = .subdivide(cuts: cuts)
            growth = (cuts + 1) * (cuts + 1)
        case "spin":
            let steps = try s.integer("steps", 8, in: 2...64)
            operation = .spin(axis: try s.choice("axis", .y), degrees: try s.number("degrees", 360, in: -720...720), steps: steps)
            growth = steps
        case "flipNormals": operation = .flipNormals
        case "shadeSmooth": operation = .shading(.shadeSmooth)
        case "shadeFlat": operation = .shading(.shadeFlat)
        case "bevel":
            domain = .only(.edge)
            let segments = try s.integer("segments", 1, in: 1...32)
            operation = .bevel(width: try s.number("width", in: 1e-9...1e6), segments: UInt32(segments),
                               profile: try s.number("profile", 0.5, in: 0...1), corner: try s.choice("corner", .smooth))
            growth = 4 * segments
        case "loopCut":
            domain = .only(.edge)
            let count = try s.integer("count", 1, in: 1...32)
            operation = .loopCut(count: UInt32(count), slide: try s.number("slide", 0, in: -1...1))
            growth = count + 1
        case "cut":
            domain = .any
            let places = try s.points("points", count: 2...KnifeSession.maximumPoints)
            let closed = try s.flag("closed", false), through = try s.flag("through", false)
            let sight = try s.vector3("direction", .zero)
            do {
                let points = try places.enumerated().map { i, place -> KnifePoint in
                    guard let point = try mesh.knifePoint(near: place) else {
                        throw PolyCoreError.invalidOperation("Cut point \(i + 1) is not on this mesh.")
                    }
                    return point
                }
                let path = try mesh.knifePath(points, closed: closed, eye: sight == .zero ? nil : .direction(sight), through: through)
                operation = .cutPath(object.id, path)
            } catch { throw AutomationError("\(context): \(error.localizedDescription)") }
        case "fill": domain = .only(.edge); operation = .fill
        case "gridFill":
            domain = .only(.edge)
            let span = try s.integer("span", 0, in: 0...4095)
            let offset = try s.integer("offset", 0, in: Int(Int32.min)...Int(Int32.max))
            operation = .gridFill(span: UInt32(span), offset: Int32(offset), simple: try s.flag("simple", true))
        case "bridge":
            domain = .only(.edge)
            let cuts = try s.integer("cuts", 0, in: 0...32)
            operation = .bridge(twist: Int32(try s.integer("twist", 0, in: -100_000...100_000)), cuts: UInt32(cuts))
            growth = cuts + 2
        case "split": domain = .only(.edge); operation = .split
        case "dissolve": domain = .only(.edge); operation = .dissolve
        case "markSharp": domain = .only(.edge); operation = .shading(.markSharp)
        case "clearSharp": domain = .only(.edge); operation = .shading(.clearSharp)
        case "markSeam": domain = .only(.edge); operation = .edgeFlags(set: seam, clear: 0)
        case "clearSeam": domain = .only(.edge); operation = .edgeFlags(set: 0, clear: seam)
        case "merge": domain = .only(.vertex); operation = .merge(toActive: false)
        case "weld":
            domain = .only(.vertex)
            operation = .weld(distance: try s.number("distance", 0.0001, in: 1e-9...1e6))
        case "dissolveVertices": domain = .only(.vertex); operation = .dissolveVertices
        case "delete": domain = .any; operation = .delete
        case "smooth":
            domain = .any
            operation = .smooth(factor: try s.number("factor", 0.5, in: 0...1), iterations: try s.integer("iterations", 3, in: 1...50))
        case "sphere": domain = .any; operation = .sphere(factor: try s.number("factor", 1, in: 0...1))
        case "shrinkFatten": domain = .any; operation = .shrinkFatten(distance: try s.number("distance", in: -1e6...1e6))
        case "translate", "rotate", "scale":
            domain = .any
            let motion: MeshEditTransform.Motion
            switch name {
            case "translate": motion = .move(try s.vector3("offset", in: -1e6...1e6))
            case "rotate": motion = .rotate(degrees: try s.number("degrees", in: -36000...36000), axis: try s.vector3("axis", SIMD3(0, 1, 0)))
            default: motion = .scale(try s.vector3("factors", in: -1e6...1e6))
            }
            let origin = scene.worldMatrix(objectID: object.id).transformPoint(.zero)
            operation = .transform(.init(motion, pivot: try s.vector3("pivot", origin)))
        case "triangulate": domain = .any; operation = .triangulate; growth = 3
        case "recalculateNormals": domain = .any; operation = .recalculateNormals
        case "uvProject", "uvUnwrap": break
        case let name where MeshTool(rawValue: name) != nil:
            guard let tool = MeshTool(rawValue: name) else { break }
            domain = tool.domains.count == 1 ? .only(tool.domains[0]) : .any
            var values = MeshToolValues()
            for parameter in tool.parameters {
                switch parameter.kind {
                case .length(let range), .degrees(let range): values[parameter] = try s.number(parameter.id, parameter.initial, in: range)
                case .fraction: values[parameter] = try s.number(parameter.id, parameter.initial, in: 0...1)
                case .count(let range): values[parameter] = Double(try s.integer(parameter.id, Int(parameter.initial), in: range))
                case .flag: values[parameter] = try s.flag(parameter.id, parameter.initial != 0) ? 1 : 0
                case .choice(let names):
                    guard let text = try s.optionalText(parameter.id) else { continue }
                    guard let index = names.firstIndex(where: { $0.lowercased() == text.lowercased() }) else {
                        throw AutomationError("\(context): '\(parameter.id)' must be one of \(names.map { $0.lowercased() }.joined(separator: ", ")).")
                    }
                    values[parameter] = Double(index)
                }
            }
            operation = .tool(tool, values)
            growth = tool == .bevelVertices ? 4 * Int(values[tool.parameters[1]]) : 5
        default:
            throw AutomationError("mesh.edit: unknown operation '\(name.prefix(64))'. Supported: \(meshOperations.joined(separator: ", ")).")
        }

        guard mesh.cornerCount * growth <= maxCorners else {
            throw AutomationError("\(context): the result could exceed \(maxCorners) corners. Edit a smaller mesh or use fewer steps.", code: .limit)
        }
        let components = try resolveComponents(a, domain: domain, object: object, mesh: mesh, scene: scene, previous: previous, context: context)
        guard let operation else {
            let edited = try editUVs(name, mesh: mesh, faces: components.ids, settings: &s, context: context)
            try requireEditable(object, mesh: mesh, scene: scene, context: context)
            return (edited, nil)
        }
        try s.finish()

        // Grid growth is quadratic in the selected perimeter. For automatic
        // span a balanced patch bounds every possible fitted rectangle.
        // Odd perimeters cannot form a grid. Let the shared validator report
        // the selection error before estimating growth for valid dimensions.
        if case .gridFill(let span, _, _) = operation, (4...8192).contains(components.ids.count),
           components.ids.count.isMultiple(of: 2) {
            let half = components.ids.count / 2
            let columns = span == 0 ? half / 2 : Int(span)
            let rows = half - columns
            if rows > 0 && (mesh.cornerCount + 4 * rows * columns > maxCorners ||
                            mesh.vertexCount + (rows - 1) * (columns - 1) > AutomationRegistry.maxVertices) {
                throw AutomationError("\(context): the patch could exceed the mesh budget. Choose a smaller span.", code: .limit)
            }
        }
        return try perform(operation, on: components, of: mesh, object: object, scene: scene, label: label, context: context)
    }

    private static func perform(_ operation: MeshEditOperation, on components: Results.Components, of mesh: MeshHandle, object: SceneObject,
                                scene: DocumentSnapshot, label: String, context: String) throws -> (MeshHandle, Results.Components?) {
        var selection = SelectionState(mode: .edit, domain: components.domain, selectedObjectIDs: [object.id], activeObjectID: object.id)
        var chosen = MeshComponentSelection()
        chosen[components.domain] = Set(components.ids)
        chosen.active = components.ids.first
        selection.setComponents(chosen, for: object.id)
        let output: MeshEditOperation.Output
        do { output = try operation.prepare(label: label, snapshot: scene, selection: selection) }
        catch { throw AutomationError("\(context): \(error.localizedDescription)") }
        // The registry keeps the user's object selection, so only the mesh is used.
        if case .batch(let commands, _) = output.command, commands.count > 1 {
            throw AutomationError("\(context): this mesh has skin weights or shape keys. Edit it in the app or with the MCP tools, which update them too.")
        }
        guard case .batch(let commands, _) = output.command, commands.count == 1,
              case .replaceMesh(_, let edited, _, _) = commands[0] else {
            throw AutomationError("\(context): the operation did not produce one mesh.")
        }
        let next = output.selection.domain
        let ids = output.remaps[object.id] == nil ? components.ids : output.selection.components(for: object.id)[next].sorted()
        let survivors = ids.filter { edited.containsComponent($0, in: next) }
        return (edited, survivors.isEmpty ? nil : .init(domain: next, ids: survivors))
    }

    private static func requireEditable(_ object: SceneObject, mesh: MeshHandle, scene: DocumentSnapshot, context: String) throws {
        guard !scene.effectiveLocked(objectID: object.id), scene.effectiveViewportVisible(objectID: object.id),
              scene.geometrySources[mesh.meshID] == nil else {
            throw AutomationError("\(context): the mesh is hidden, locked or generated from an editable source.")
        }
    }

    private static func editUVs(_ name: String, mesh: MeshHandle, faces: [UInt64], settings s: inout AutomationSettings,
                                context: String) throws -> MeshHandle {
        if name == "uvUnwrap" {
            let angle = try s.number("angleDegrees", 45, in: 5...175)
            let size = try s.integer("textureSize", 2048, in: 64...8192)
            let padding = try s.integer("paddingPixels", 4, in: 0...64)
            try s.finish()
            guard faces.count == mesh.faceCount else { throw AutomationError("\(context): this operation needs target \"all\".") }
            return try mesh.uvSmartUnwrap(angleThresholdDegrees: angle, textureSize: UInt32(size), paddingPixels: UInt32(padding)).get().mesh
        }
        let method = try s.optionalText("method") ?? "box"
        let scale = try s.number("scale", 1, in: 1e-6...1e6)
        let axis: Axis3D = try s.choice("axis", .y)
        try s.finish()
        switch method {
        case "planar": return try mesh.uvProjectPlanar(faceIDs: faces, axis: axis, scale: scale).get().mesh
        case "box": return try mesh.uvProjectBox(faceIDs: faces, scale: scale).get().mesh
        case "cylindrical": return try mesh.uvProjectCylindrical(faceIDs: faces, axis: axis, scale: scale).get().mesh
        default: throw AutomationError("\(context): 'method' must be one of planar, box, cylindrical.")
        }
    }

    /// Requests address components by zero-based index in mesh.read order.
    private static func resolveComponents(_ a: Action, domain: Domain, object: SceneObject, mesh: MeshHandle, scene: DocumentSnapshot, previous: Results.Components?,
                                          context: String) throws -> Results.Components {
        var lists = [(domain: ComponentDomain, indices: [Int])]()
        if let vertices = a.vertices { lists.append((.vertex, vertices)) }
        if let edges = a.edges { lists.append((.edge, edges)) }
        if let faces = a.faces { lists.append((.face, faces)) }
        guard lists.count + (a.target == nil ? 0 : 1) + (a.part == nil ? 0 : 1) == 1 else {
            throw AutomationError("\(context): supply exactly one of 'part', 'vertices', 'edges', 'faces' or 'target'.")
        }
        func ids(_ kind: ComponentDomain) -> [UInt64] {
            switch kind {
            case .vertex: mesh.vertices.map(\.id)
            case .edge: mesh.edges.map(\.id)
            case .face: mesh.faces.map(\.id)
            }
        }
        let chosen: Results.Components
        if let words = a.part {
            var wanted: ComponentDomain?
            if case .only(let required) = domain { wanted = required }
            do {
                let part = try PartWords(object, mesh: mesh, in: scene, earlier: previous.map { .init(domain: $0.domain, ids: $0.ids) }).find(words, as: wanted)
                chosen = .init(domain: part.domain, ids: part.ids)
            } catch { throw AutomationError("\(context): \(error.localizedDescription)") }
        } else if let (kind, indices) = lists.first {
            let all = ids(kind)
            guard !indices.isEmpty, Set(indices).count == indices.count, indices.allSatisfy(all.indices.contains) else {
                throw AutomationError("\(context): \(kind.rawValue) indices must be unique and from 0 to \(all.count - 1).")
            }
            chosen = .init(domain: kind, ids: indices.map { all[$0] })
        } else if a.target == "all" {
            var kind = ComponentDomain.face
            if case .only(let required) = domain { kind = required }
            chosen = .init(domain: kind, ids: ids(kind))
        } else if a.target == "result" {
            guard let previous else { throw AutomationError("\(context): no earlier mesh.edit of this object left a result to target.") }
            chosen = previous
        } else {
            throw AutomationError("\(context): 'target' must be \"all\" or \"result\".")
        }
        if case .only(let kind) = domain, kind != chosen.domain {
            throw AutomationError("\(context): this operation needs \(kind.rawValue) components, not \(chosen.domain.rawValue) components.")
        }
        guard !chosen.ids.isEmpty else { throw AutomationError("\(context): the mesh has no \(chosen.domain.rawValue) components.") }
        return chosen
    }
}

// MARK: - Materials and descriptions

extension AutomationAuthoring {
    static func configure(_ m: inout MaterialResource, settings: [String: AutomationValue]?, context: String) throws {
        var s = AutomationSettings(settings, context: context)
        let unit = 0.0...1.0
        m.baseColorFactor = try s.color("baseColor", m.baseColorFactor)
        m.metallicFactor = try s.number("metallic", m.metallicFactor, in: unit)
        m.roughnessFactor = try s.number("roughness", m.roughnessFactor, in: unit)
        m.normalScale = try s.number("normalScale", m.normalScale, in: 0...100)
        m.occlusionStrength = try s.number("occlusionStrength", m.occlusionStrength, in: unit)
        m.emissiveFactor = try s.vector3("emissive", m.emissiveFactor, in: 0...1e6)
        m.doubleSided = try s.flag("doubleSided", m.doubleSided)
        m.clearcoatFactor = try s.number("clearcoat", m.clearcoatFactor, in: unit)
        m.clearcoatRoughness = try s.number("clearcoatRoughness", m.clearcoatRoughness, in: unit)
        m.sheenColor = try s.vector3("sheenColor", m.sheenColor, in: unit)
        m.sheenRoughness = try s.number("sheenRoughness", m.sheenRoughness, in: unit)
        m.transmissionFactor = try s.number("transmission", m.transmissionFactor, in: unit)
        m.ior = try s.number("ior", m.ior, in: 1...5)
        m.tintDepth = try s.number("tintDepth", m.tintDepth, in: 0...1e6)
        m.softEdges = try s.number("softEdges", m.softEdges, in: 0...1e6)
        m.dispersion = try s.number("dispersion", m.dispersion, in: unit)
        m.iridescenceFactor = try s.number("iridescence", m.iridescenceFactor, in: unit)
        m.iridescenceThicknessNM = try s.number("iridescenceThicknessNM", m.iridescenceThicknessNM, in: 100...1200)
        m.surfacePattern = try s.choice("surfacePattern", m.surfacePattern)
        m.patternScale = try s.number("patternScale", m.patternScale, in: 0.05...100)
        m.subsurfaceFactor = try s.number("subsurface", m.subsurfaceFactor, in: unit)
        m.subsurfaceColor = try s.vector3("subsurfaceColor", m.subsurfaceColor, in: unit)
        // Read every supported key for diagnostics, but do not create a
        // profile on materials that have no profile edits.
        let radius = try s.optionalVector3("skinRadiusMM", in: 0...10)
        let mask = try s.optionalFlag("skinMask")
        let detail = try s.optionalNumber("skinDetail", in: 0...2)
        if radius != nil || mask != nil || detail != nil {
            try m.setSkin(radiusMM: radius, mask: mask, detail: detail)
        }
        let cutoff = try s.optionalNumber("alphaCutoff", in: unit)
        let mode = try s.optionalText("alphaMode")
        switch mode ?? alphaName(m.alphaMode) {
        case "opaque": m.alphaMode = .opaque
        case "blend": m.alphaMode = .blend
        case "mask": m.alphaMode = .mask(cutoff: cutoff ?? m.alphaMode.alphaCutoff)
        default: throw AutomationError("\(context): 'alphaMode' must be one of opaque, mask, blend.")
        }
        if cutoff != nil, alphaName(m.alphaMode) != "mask" {
            throw AutomationError("\(context): 'alphaCutoff' applies only to alphaMode mask.")
        }
        try s.finish()
    }

    private static func alphaName(_ mode: AlphaMode) -> String {
        switch mode { case .opaque: "opaque"; case .mask: "mask"; case .blend: "blend" }
    }

    private static func bind(_ binding: TextureBinding?, to channel: TextureMapSlot, of material: inout MaterialResource) {
        switch channel {
        case .baseColor: material.baseColorTexture = binding
        case .normal: material.normalTexture = binding
        case .occlusion: material.occlusionTexture = binding
        case .metallicRoughness: material.metallicRoughnessTexture = binding
        case .emissive: material.emissiveTexture = binding
        }
    }

    static func describe(_ m: MaterialResource) -> [String: Any] {
        var settings: [String: AutomationValue] = [
            "baseColor": .vector(m.baseColorFactor), "metallic": .number(m.metallicFactor), "roughness": .number(m.roughnessFactor),
            "normalScale": .number(m.normalScale), "occlusionStrength": .number(m.occlusionStrength), "emissive": .vector(m.emissiveFactor),
            "doubleSided": .flag(m.doubleSided), "clearcoat": .number(m.clearcoatFactor), "clearcoatRoughness": .number(m.clearcoatRoughness),
            "sheenColor": .vector(m.sheenColor), "sheenRoughness": .number(m.sheenRoughness), "transmission": .number(m.transmissionFactor),
            "ior": .number(m.ior), "tintDepth": .number(m.tintDepth), "softEdges": .number(m.softEdges), "dispersion": .number(m.dispersion), "iridescence": .number(m.iridescenceFactor),
            "iridescenceThicknessNM": .number(m.iridescenceThicknessNM), "surfacePattern": .text(m.surfacePattern.rawValue),
            "patternScale": .number(m.patternScale), "subsurface": .number(m.subsurfaceFactor), "subsurfaceColor": .vector(m.subsurfaceColor),
            "alphaMode": .text(alphaName(m.alphaMode))
        ]
        if let p = m.skinProfile {
            settings["skinRadiusMM"] = .vector(p.radiusMM)
            settings["skinDetail"] = .number(p.detail)
            settings["skinMask"] = .flag(p.mask)
        }
        if case .mask(let cutoff) = m.alphaMode { settings["alphaCutoff"] = .number(cutoff) }
        let maps: [(TextureMapSlot, TextureBinding?)] = [(.baseColor, m.baseColorTexture), (.normal, m.normalTexture),
            (.occlusion, m.occlusionTexture), (.metallicRoughness, m.metallicRoughnessTexture), (.emissive, m.emissiveTexture)]
        let textures = maps.reduce(into: [String: String]()) { $0[$1.0.rawValue] = $1.1?.imageID.uuidString }
        return ["id": m.id.uuidString, "name": m.name, "settings": settings.mapValues(\.json), "textures": textures]
    }

    /// Encoded bytes and source paths are never part of a reply.
    static func describe(_ image: ImageResource) -> [String: Any] {
        ["id": image.id.uuidString, "name": image.name, "format": image.format.rawValue,
         "width": image.width, "height": image.height, "missing": image.isMissingOrCorrupt]
    }

    static func describe(_ spec: ModifierSpec) -> [String: Any] {
        let (kind, settings) = AutomationModifiers.describe(spec.kind)
        var item: [String: Any] = ["id": spec.id.uuidString, "name": spec.name, "enabled": spec.enabled, "kind": kind]
        if let settings { item["settings"] = settings.mapValues(\.json) }
        return item
    }
}
