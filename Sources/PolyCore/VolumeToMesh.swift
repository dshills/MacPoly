import Foundation
import PolyGeometry
import simd

/// Turns one moment of smoke or fire into a mesh.
public struct VolumeToMesh: Sendable, Hashable {
    public static let keepRange = 0.05...0.995, detailRange = 16...160, smoothingRange = 0...12

    /// The share of the smoke that ends up inside the mesh. More takes in thin wisps, less keeps only the thick middle.
    public var keep: Double
    /// Cells along the longest side of the box.
    public var detail: Int
    /// How often the smoke is softened first.
    public var smoothing: Int
    /// Hides the smoke, which would cover its mesh.
    public var hidesSource: Bool

    public init(keep: Double = 0.85, detail: Int = 80, smoothing: Int = 2, hidesSource: Bool = true) {
        self.keep = keep
        self.detail = detail
        self.smoothing = smoothing
        self.hidesSource = hidesSource
    }

    var problem: String? {
        guard Self.keepRange.contains(keep) else { return "Choose how much to keep, from 5% to 99.5%." }
        guard Self.detailRange.contains(detail) else { return "Choose a detail from \(Self.detailRange.lowerBound) to \(Self.detailRange.upperBound)." }
        guard Self.smoothingRange.contains(smoothing) else { return "Choose a smoothness from \(Self.smoothingRange.lowerBound) to \(Self.smoothingRange.upperBound)." }
        return nil
    }

    public struct Result: Sendable {
        /// One undo step that adds the mesh and selects it.
        public let command: DocumentCommand
        public let mesh: MeshHandle
        public let objectID: ObjectID
    }
}

extension VolumeBake {
    /// What fills each cell at a frame of the scene, at the rate of the bake. Flames count for fire, and density for smoke.
    func amounts(at frame: Double, flames: Bool) throws -> [Float] {
        func stored(_ frame: Int) throws -> [Float] {
            var cells = [UInt32](repeating: 0, count: cellCount)
            try cells.withUnsafeMutableBytes { try decode(frame: frame, into: $0) }
            return cells.map { cell in
                let cell = UInt32(littleEndian: cell)
                return flames ? Float(cell >> 24) / 255 : Float(Float16(bitPattern: UInt16(truncatingIfNeeded: cell)))
            }
        }
        let place = place(at: frame), first = try stored(place.first)
        guard place.blend > 0 else { return first }
        let second = try stored(place.second), t = Float(place.blend)
        return zip(first, second).map { $0 + ($1 - $0) * t }
    }

    /// The closed surface around smoke or fire in a box of this size, with the middle of the box at zero.
    public func surface(at frame: Double, size: SIMD3<Double>, kind: SceneVolume.Kind, _ settings: VolumeToMesh = .init()) throws -> MeshHandle {
        if let problem = settings.problem { throw PolyCoreError.invalidOperation(problem) }
        var values = try amounts(at: frame, flames: kind == .fire)
        // A fire that has burned out may still smoke.
        if kind == .fire, !values.contains(where: { $0 > 0 }) { values = try amounts(at: frame, flames: false) }
        guard values.contains(where: { $0 > 0 && $0.isFinite }) else {
            throw PolyCoreError.invalidOperation("There is no \(kind.rawValue) at this frame yet. Go to a frame that shows some.")
        }
        var out: PGMeshRef?, list = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&list) }
        let status = pg_volume_surface(values, dimensions.x, dimensions.y, dimensions.z, size.pgVec3d, settings.keep, UInt32(settings.detail),
                                       UInt32(settings.smoothing), &out, &list)
        guard status == PG_OK, let out else { throw makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "The \(kind.rawValue) could not become a mesh.") }
        return MeshHandle(takingOwnership: out).clone(withNewID: MeshID())
    }
}

extension DocumentSnapshot {
    /// Why this object cannot become a mesh, or nil when it can.
    public func refusesVolumeToMesh(_ id: ObjectID) -> String? {
        guard let object = objects[id], let volume = object.volume else { return "Select smoke or fire first. Click the outline of its box." }
        guard volume.needsBake else { return "Fog fills its whole box and has no shape of its own. Use smoke or fire." }
        guard volumeBakes[id] != nil else { return "Bake the \(volume.kind.rawValue) first. Then it has a shape to turn into a mesh." }
        return effectiveLocked(objectID: id) ? "This object is locked. Unlock it in the scene panel to change it." : nil
    }

    /// `frame` is the frame of the scene at the rate of the bake.
    public func volumeToMesh(_ id: ObjectID, at frame: Double, _ settings: VolumeToMesh = .init(), objectID: ObjectID = ObjectID(),
                             materialID: MaterialID = MaterialID()) throws -> VolumeToMesh.Result {
        if let reason = refusesVolumeToMesh(id) { throw PolyCoreError.invalidOperation(reason) }
        let source = objects[id]!, volume = source.volume!
        let mesh = try volumeBakes[id]!.surface(at: frame, size: volume.size, kind: volume.kind, settings)
        let title = source.name + " Mesh", names = Set(objects.values.map(\.name))
        let name = names.contains(title) ? (2...).lazy.map { "\(title) \($0)" }.first { !names.contains($0) }! : title
        let color = simd_clamp(volume.look.color, .zero, .one)
        let material = volume.kind == .fire
            ? MaterialResource(id: materialID, name: name, baseColorFactor: [1, 0.32, 0.05, 1], roughnessFactor: 0.7, emissiveFactor: [0.35, 0.06, 0.004])
            : MaterialResource(id: materialID, name: name, baseColorFactor: SIMD4(color, 1), roughnessFactor: 1)
        let object = SceneObject(id: objectID, name: name, collectionID: source.collectionID, parentID: source.parentID, transform: source.transform,
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [materialID])))
        var commands: [DocumentCommand] = [.createMaterial(material: material), .addObject(object: object, mesh: mesh, meshName: name)]
        if settings.hidesSource { commands += [.setVisibility(objectIDs: [id], viewportVisible: false), .setRenderIncluded(objectIDs: [id], renderVisible: false)] }
        commands.append(.selectObjects(ids: [objectID]))
        return .init(command: .batch(commands: commands, label: "\(volume.kind.title) to Mesh"), mesh: mesh, objectID: objectID)
    }
}
