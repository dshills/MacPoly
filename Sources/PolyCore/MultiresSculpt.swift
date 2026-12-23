import Foundation
import CryptoKit
import PolyGeometry
import simd

/// Immutable, editable quad hierarchy. Only the sparse records are saved and
/// retained by stroke undo. The current evaluated mesh is a derived cache.
public struct MultiresSculpt: Sendable, Equatable {
    public struct Patch: Codable, Sendable, Equatable {
        public let vertex: UInt32
        public let delta: SIMD3<Double>
        public let maskDelta: Double
    }
    public struct FaceSet: Codable, Sendable, Equatable {
        public let name: String
        public var faces: [UInt32]
        public var hidden: Bool
    }
    public struct Level: Codable, Sendable, Equatable {
        public var patches: [Patch] = []
        public var faceSets: [FaceSet] = []
        var hidden: [UInt32] { faceSets.filter(\.hidden).flatMap(\.faces) }
    }
    public struct Record: Codable, Sendable, Equatable {
        public let topology: String
        public var activeLevel: Int
        public var levels: [Level]
        public var brushes: [String: MultiresBrush]
        public var memoryBytes: Int {
            levels.reduce(512 + 256 * brushes.count) { sum, level in
                sum + level.patches.count * MemoryLayout<Patch>.stride +
                    level.faceSets.reduce(0) { $0 + 256 + 4 * $1.faces.count }
            }
        }
    }

    public static let maximumFaceSets = 256
    /// Hidden faces that belong to no set still need a place in the record.
    static let restName = "Without a set"

    public let record: Record
    public let cageHash: String
    // Retain only the active level's immutable subdivision result. Each subsequent
    // dab sequence captures against this surface without rebuilding the pyramid.
    private let activeRest: MeshHandle
    public var retainedMeshBytes: Int {
        activeMesh.estimatedMemoryBytes +
        (activeMesh === activeRest ? 0 : activeRest.estimatedMemoryBytes) +
        (visibleMesh === activeMesh ? 0 : visibleMesh.estimatedMemoryBytes)
    }
    public let activeMesh: MeshHandle
    public let visibleMesh: MeshHandle
    public var activeLevel: Int { record.activeLevel }
    public var levels: Int { record.levels.count }
    public var current: Level? { activeLevel == 0 ? nil : record.levels[activeLevel - 1] }
    public static func == (a: Self, b: Self) -> Bool { a.cageHash == b.cageHash && a.record == b.record }

    private static func topology(_ mesh: MeshHandle) -> String {
        var hash = SHA256()
        let vertices = mesh.vertices.map(\.id)
        let corners = mesh.corners.map(\.vertexID)
        vertices.withUnsafeBytes { hash.update(bufferPointer: $0) }
        corners.withUnsafeBytes { hash.update(bufferPointer: $0) }
        return Data(hash.finalize()).base64EncodedString()
    }
    private static func invalid(_ message: String) -> PolyCoreError {
        .invalidOperation("Multiresolution. " + message)
    }
    public init(cage: MeshHandle, levels: Int = 4) throws {
        guard (1...6).contains(levels) else { throw Self.invalid("Choose one to six subdivision levels.") }
        var record = Record(topology: Self.topology(cage), activeLevel: levels, levels: Array(repeating: Level(), count: levels), brushes: [:])
        if pg_mesh_has_face_sets(cage.rawRef) {
            var values = cage.faceSetValues
            for i in record.levels.indices {
                values = values.flatMap { [$0, $0, $0, $0] }
                record.levels[i].faceSets = try Self.faceSets(values, keeping: Level())
            }
        }
        try self.init(cage: cage, record: record)
    }

    public init(cage: MeshHandle, record: Record) throws {
        try self.init(cage: cage, record: record, extending: nil)
    }

    // A validated prefix can be reused only when appending to the same cage.
    private init(cage: MeshHandle, record: Record, extending prefix: Self?) throws {
        guard !cage.isReadOnlyPreview, cage.faceCount > 0, cage.faces.allSatisfy({ $0.cornerCount == 4 }),
              Self.topology(cage) == record.topology else {
            throw Self.invalid("Quad connectivity changed. Duplicate the sculpt or reproject onto a replacement cage.")
        }
        let count = record.levels.count
        guard (1...6).contains(count), (0...count).contains(record.activeLevel),
              record.memoryBytes <= 32 * 1024 * 1024, record.brushes.count <= 64 else {
            throw Self.invalid("Invalid levels or excessive sculpt data.")
        }
        for (name, brush) in record.brushes {
            guard !name.isEmpty, name.utf8.count <= 128 else { throw Self.invalid("Name the brush.") }
            try brush.validate()
        }
        let budget = cage.preflightSubdivide(levels: UInt32(count))
        guard budget.isAcceptable, budget.estimatedVertices <= 2_000_000,
              budget.estimatedBytes <= 1_073_741_824 else {
            throw Self.invalid("Requested levels exceed the subdivision budget. Reduce the level count.")
        }
        var faces = cage.faceCount, vertices = cage.vertexCount, edges = cage.edgeCount
        for level in record.levels {
            vertices += edges + faces
            edges = 2 * edges + 4 * faces
            faces *= 4
            var previous: UInt32?
            for patch in level.patches {
                guard Int(patch.vertex) < vertices, patch.delta.isFinite, abs(patch.maskDelta) <= 1,
                      previous.map({ $0 < patch.vertex }) ?? true else { throw Self.invalid("Invalid sparse vertex patch.") }
                previous = patch.vertex
            }
            guard level.faceSets.count <= 256, Set(level.faceSets.map(\.name)).count == level.faceSets.count else {
                throw Self.invalid("Choose distinct face set names.")
            }
            var assigned = Set<UInt32>()
            for region in level.faceSets {
                guard !region.name.isEmpty, region.name.utf8.count <= 128,
                      region.faces.allSatisfy({ Int($0) < faces && assigned.insert($0).inserted }) else {
                    throw Self.invalid("Invalid or overlapping face sets.")
                }
            }
        }
        self.record = record
        cageHash = cage.contentHashHex
        var mesh = prefix?.activeMesh ?? cage
        var rest = mesh
        for level in record.levels.prefix(record.activeLevel).dropFirst(prefix?.activeLevel ?? 0) {
            rest = try Self.subdivide(mesh)
            mesh = try Self.restore(level, to: rest)
        }
        activeRest = rest
        activeMesh = record.activeLevel == 0 ? mesh : try mesh.settingFaceSetValues(Self.shown(record.levels[record.activeLevel - 1], faces: mesh.faceCount))
        let hidden = record.activeLevel == 0 ? [] : record.levels[record.activeLevel - 1].hidden
        visibleMesh = try Self.visible(mesh, hiding: hidden)
    }

    fileprivate static func visible(_ mesh: MeshHandle, hiding hidden: [UInt32]) throws -> MeshHandle {
        if hidden.isEmpty { return mesh }
        guard hidden.count < mesh.faceCount else { throw invalid("Keep some faces visible.") }
        let ids = hidden.map { mesh.faces[Int($0)].id }
        return try mesh.deleteElements(domain: .face, elementIDs: ids).get().mesh
    }

    private static func subdivide(_ mesh: MeshHandle) throws -> MeshHandle {
        try Task.checkCancellation()
        return try mesh.applySubdivide(levels: 1, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh
    }

    private static func restore(_ level: Level, to rest: MeshHandle) throws -> MeshHandle {
        if level.patches.isEmpty { return rest }
        let edits = level.patches.map { PGMultiresPatch(vertex: $0.vertex, delta: $0.delta.pgVec3d, maskDelta: $0.maskDelta) }
        var result: PGMeshRef?
        var diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = edits.withUnsafeBufferPointer {
            pg_multires_restore(rest.rawRef, $0.baseAddress, $0.count, &result, &diagnostics)
        }
        guard status == PG_OK, let result else { throw invalid("Stored displacements would invalidate this surface.") }
        return MeshHandle(takingOwnership: result)
    }

    private static func capture(rest: MeshHandle, deformed: MeshHandle) throws -> [Patch] {
        var n = 0
        guard pg_multires_capture(rest.rawRef, deformed.rawRef, nil, 0, &n) == PG_OK, n <= 400_000 else {
            throw invalid("Reshape needs matching quad topology and at most 400,000 changed points per level.")
        }
        if n == 0 { return [] }
        var values = Array(repeating: PGMultiresPatch(), count: n)
        let status = values.withUnsafeMutableBufferPointer {
            pg_multires_capture(rest.rawRef, deformed.rawRef, $0.baseAddress, $0.count, &n)
        }
        guard status == PG_OK else { throw invalid("Cannot form a local frame on this surface.") }
        return values.map { Patch(vertex: $0.vertex, delta: SIMD3(pgVec3d: $0.delta), maskDelta: $0.maskDelta) }
    }

    /// Extend the detailed surface, even when the artist is viewing a coarser
    /// level. Subdivision emits one child per corner of the full quad mesh.
    /// Never use the visibility-filtered mesh as the input stencil.
    public func subdivided(cage: MeshHandle) throws -> Self {
        guard levels < 6 else { throw Self.invalid("This sculpt already has six levels.") }
        guard cageHash == cage.contentHashHex else { throw Self.invalid("The cage changed. Refresh the sculpt first.") }
        try Task.checkCancellation()
        var next = record
        var child = Level()
        for region in record.levels[levels - 1].faceSets {
            var faces = [UInt32]()
            faces.reserveCapacity(region.faces.count * 4)
            for index in region.faces {
                let first = index * 4
                faces.append(contentsOf: first..<(first + 4))
            }
            child.faceSets.append(.init(name: region.name, faces: faces, hidden: region.hidden))
        }
        next.levels.append(child)
        next.activeLevel = next.levels.count
        return try Self(cage: cage, record: next, extending: self)
    }

    public func switching(to level: Int, cage: MeshHandle) throws -> Self {
        var next = record
        next.activeLevel = level
        return try Self(cage: cage, record: next)
    }

    public func reshaped(to mesh: MeshHandle, cage: MeshHandle) throws -> Self {
        guard activeLevel > 0, cageHash == cage.contentHashHex else { throw Self.invalid("Choose an active detail level.") }
        var next = record
        next.levels[activeLevel - 1].patches = try Self.capture(rest: activeRest, deformed: mesh)
        return try Self(reshaping: self, record: next)
    }

    // The private caller only replaces the current patch array. The cage,
    // lower-level edits, face sets and brushes remain validated and unchanged.
    private init(reshaping original: Self, record: Record) throws {
        guard record.memoryBytes <= 32 * 1024 * 1024 else { throw Self.invalid("Excessive sculpt data.") }
        self.record = record
        cageHash = original.cageHash
        activeRest = original.activeRest
        let level = record.levels[record.activeLevel - 1]
        activeMesh = try Self.restore(level, to: activeRest)
            .settingFaceSetValues(Self.shown(level, faces: activeRest.faceCount))
        visibleMesh = try Self.visible(activeMesh, hiding: level.hidden)
    }

    /// Sample the displacement field rather than the displaced silhouette.
    /// A missing match on any level aborts the entire operation.
    public func reprojected(from source: MeshHandle, to target: MeshHandle, tolerance: Double) throws -> Self {
        guard source.contentHashHex == cageHash, tolerance.isFinite, tolerance > 0 else {
            throw Self.invalid("Choose the original cage and a positive projection distance.")
        }
        var next = try Self(cage: target, levels: levels).record
        next.activeLevel = activeLevel
        next.brushes = record.brushes
        var old = source, new = target
        for i in record.levels.indices {
            let level = record.levels[i]
            guard level.faceSets.isEmpty || next.topology == record.topology else {
                throw Self.invalid("A different cage cannot retain face set membership. Keep the original sculpt.")
            }
            let rest = try Self.subdivide(old)
            old = try Self.restore(level, to: rest)
            let targetRest = try Self.subdivide(new)
            var result: PGMeshRef?
            var diagnostics = PGDiagnosticList()
            defer { pg_diagnostic_list_free(&diagnostics) }
            guard pg_multires_reproject(rest.rawRef, old.rawRef, targetRest.rawRef, tolerance, &result, &diagnostics) == PG_OK,
                  let result else {
                throw Self.invalid("Incomplete projection at level \(i + 1). Adjust the cage or search radius. The original is unchanged.")
            }
            new = MeshHandle(takingOwnership: result)
            next.levels[i].patches = try Self.capture(rest: targetRest, deformed: new)
            if !level.faceSets.isEmpty { next.levels[i].faceSets = level.faceSets }
        }
        return try Self(cage: target, record: next)
    }

    public func settingFaceSet(_ name: String, indices: [UInt32], hidden: Bool, cage: MeshHandle) throws -> Self {
        guard activeLevel > 0 else { throw Self.invalid("Select a subdivision level for face sets.") }
        var next = record
        next.levels[activeLevel - 1].faceSets.removeAll { $0.name == name }
        if !indices.isEmpty {
            next.levels[activeLevel - 1].faceSets.append(FaceSet(name: name, faces: indices.sorted(), hidden: hidden))
        }
        return try Self(cage: cage, record: next)
    }

    /// One value per face as the kernel stores it. Set numbers follow the order of the list.
    static func values(_ level: Level, faces: Int) -> [UInt32] {
        var values = [UInt32](repeating: 0, count: faces)
        for (i, region) in level.faceSets.enumerated() {
            let set = region.name == restName ? 0 : UInt32(i + 1) << UInt32(PG_FACE_SET_SHIFT.rawValue)
            let value = set | (region.hidden ? UInt32(PG_FACE_SCULPT_HIDDEN.rawValue) : 0)
            for face in region.faces { values[Int(face)] = value }
        }
        return values
    }
    // Hidden parts of a level are listed in the record and locked by the session, not marked in the mesh.
    private static func shown(_ level: Level, faces: Int) -> [UInt32] {
        values(level, faces: faces).map { $0 & UInt32(PG_FACE_SET_BITS.rawValue) }
    }

    private static func faceSets(_ values: [UInt32], keeping old: Level) throws -> [FaceSet] {
        var groups: [UInt32: (faces: [UInt32], shown: Bool)] = [:]
        for (face, value) in values.enumerated() where value != 0 {
            let set = (value & UInt32(PG_FACE_SET_BITS.rawValue)) >> UInt32(PG_FACE_SET_SHIFT.rawValue)
            let hidden = value & UInt32(PG_FACE_SCULPT_HIDDEN.rawValue) != 0
            if set == 0 && !hidden { continue }
            groups[set, default: ([], false)].faces.append(UInt32(face))
            if !hidden { groups[set]!.shown = true }
        }
        guard groups.count <= maximumFaceSets else {
            throw invalid("This would make \(groups.count) face sets. A detail level holds \(maximumFaceSets).")
        }
        var names = Set(old.faceSets.map(\.name)).union([restName])
        // The rest goes last, so that hiding does not renumber the sets.
        return groups.keys.sorted { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }.map { set in
            let name: String
            if set == 0 { name = restName }
            else if Int(set) <= old.faceSets.count, old.faceSets[Int(set) - 1].name != restName { name = old.faceSets[Int(set) - 1].name }
            else {
                var n = Int(set)
                while names.contains("Set \(n)") { n += 1 }
                name = "Set \(n)"
                names.insert(name)
            }
            return FaceSet(name: name, faces: groups[set]!.faces, hidden: !groups[set]!.shown)
        }
    }

    public var faceSetValues: [UInt32] { current.map { Self.values($0, faces: activeMesh.faceCount) } ?? [] }

    /// Replace the sets of the current level and carry them to every other level, so that switching keeps them.
    /// A coarser face takes the set that most of its four parts have.
    public func settingFaceSetValues(_ values: [UInt32]) throws -> Self {
        guard activeLevel > 0, values.count == activeMesh.faceCount else { throw Self.invalid("Select a subdivision level for face sets.") }
        var next = record, finer = values, coarser = values
        let active = activeLevel - 1
        next.levels[active].faceSets = try Self.faceSets(values, keeping: record.levels[active])
        for i in next.levels.indices.dropFirst(activeLevel) {
            finer = finer.flatMap { [$0, $0, $0, $0] }
            next.levels[i].faceSets = try Self.faceSets(finer, keeping: record.levels[active])
        }
        for i in next.levels.indices.prefix(active).reversed() {
            coarser = stride(from: 0, to: coarser.count, by: 4).map { first in
                let parts = coarser[first..<(first + 4)]
                return parts.max { a, b in parts.count { $0 == a } < parts.count { $0 == b } }!
            }
            next.levels[i].faceSets = try Self.faceSets(coarser, keeping: record.levels[active])
        }
        guard next.memoryBytes <= 32 * 1024 * 1024 else { throw Self.invalid("Excessive sculpt data.") }
        return try Self(relabeling: self, record: next)
    }

    // The points are the same. Only the set of each face changed.
    private init(relabeling original: Self, record: Record) throws {
        self.record = record
        cageHash = original.cageHash
        activeRest = original.activeRest
        let level = record.levels[record.activeLevel - 1]
        activeMesh = try original.activeMesh.settingFaceSetValues(Self.shown(level, faces: original.activeMesh.faceCount))
        visibleMesh = try Self.visible(activeMesh, hiding: level.hidden)
    }

    public func savingBrush(_ brush: MultiresBrush, name: String, cage: MeshHandle) throws -> Self {
        var next = record
        next.brushes[name] = brush
        return try Self(cage: cage, record: next)
    }

    public func applying(_ brush: MultiresBrush, samples: [SculptSample], cage: MeshHandle) throws -> Self {
        guard !samples.isEmpty && samples.count <= 65536 else { throw Self.invalid("Invalid stroke length.") }
        let session = try MultiresSession(sculpt: self, cage: cage)
        for sample in samples { try session.dab(brush: brush, sample: sample) }
        return try session.finish()
    }
}

public final class MultiresSession {
    private let source: MultiresSculpt
    private let cage: MeshHandle
    private let handle: SculptSessionHandle
    private var radial = false

    public init(sculpt: MultiresSculpt, cage: MeshHandle) throws {
        guard let level = sculpt.current, sculpt.cageHash == cage.contentHashHex else {
            throw PolyCoreError.invalidOperation("Select a detail level before sculpting.")
        }
        self.source = sculpt
        self.cage = cage
        var diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        var session: PGSculptSessionRef?
        let status = level.hidden.withUnsafeBufferPointer {
            pg_multires_session_begin(sculpt.activeMesh.rawRef, $0.baseAddress, $0.count, &session, &diagnostics)
        }
        guard status == PG_OK, let session else { throw PolyCoreError.invalidOperation("Cannot start a quad sculpt stroke.") }
        handle = SculptSessionHandle(takingOwnership: session)
    }

    func set(_ options: SculptStrokeOptions?, up: SIMD3<Double>? = nil) throws { try options?.apply(to: handle, up: up) }
    func reset() throws { try handle.reset() }

    public func dab(brush: MultiresBrush, sample: SculptSample) throws { try dab(brush: brush, sample: sample, pass: 0) }

    func dab(brush: MultiresBrush, sample: SculptSample, pass: Int) throws {
        if pass > 0 || radial { radial = true; try handle.select(pass: pass) }
        try brush.validate()
        try sample.validate()
        try Task.checkCancellation()
        let n = simd_normalize(sample.normal)
        let tangent = simd_normalize(simd_cross(abs(n.y) < 0.9 ? SIMD3(0,1,0) : SIMD3(1,0,0), n))
        let tilt = tangent * sample.tilt.x + simd_cross(n, tangent) * sample.tilt.y
        let normal = simd_normalize(n + tilt * 0.5)
        _ = try handle.dab(brush: brush.kind, worldPos: sample.position, prevWorldPos: sample.position - sample.delta,
            surfaceNormal: normal, radius: brush.radius, strength: brush.strength, pressure: sample.pressure,
            symmetryX: brush.symmetryX, frontFaceOnly: brush.frontFaceOnly, viewDirection: -n, invert: brush.invert).get()
    }

    public func snapshot() throws -> MeshHandle {
        guard let mesh = handle.snapshot() else { throw PolyCoreError.invalidOperation("Sculpt stroke ended.") }
        return try MultiresSculpt.visible(mesh, hiding: source.current?.hidden ?? [])
    }

    public func finish() throws -> MultiresSculpt { try finish(paintedFaceSets: false) }

    func finish(paintedFaceSets: Bool) throws -> MultiresSculpt {
        let mesh = try handle.finish().get().mesh
        guard paintedFaceSets else { return try source.reshaped(to: mesh, cage: cage) }
        // Hidden faces are locked and keep the value they had.
        return try source.settingFaceSetValues(zip(mesh.faceSetValues, source.faceSetValues).map { painted, before in
            before & UInt32(PG_FACE_SCULPT_HIDDEN.rawValue) != 0 ? before : painted
        })
    }
    public func cancel() { handle.cancel() }
}

public extension DocumentSnapshot {
    func subdivideSculpt(meshID: MeshID) throws -> DocumentCommand {
        guard let cage = meshes[meshID], let sculpt = sculpts[meshID] else {
            throw PolyCoreError.invalidOperation("Build multiresolution on this mesh first.")
        }
        for owner in objectsUsingMesh(meshID) {
            guard !effectiveLocked(objectID: owner) else { throw PolyCoreError.objectLocked(owner) }
            guard grooms[owner]?.guides.isEmpty != false else {
                throw PolyCoreError.invalidOperation("A groom is bound to this surface. Subdivide a copy without guides.")
            }
        }
        let result = try sculpt.subdivided(cage: cage)
        return .setMultires(meshID: meshID, sculpt: result)
    }

    func validateSculpts() throws {
        for (id, sculpt) in sculpts {
            guard let mesh = meshes[id], mesh.contentHashHex == sculpt.cageHash, geometrySources[id] == nil else {
                throw PolyCoreError.invalidOperation("A multiresolution record needs its matching editable quad cage.")
            }
            for owner in objectsUsingMesh(id) {
                guard let data = objects[owner]?.kind.meshData, data.geometryGraph == nil,
                      data.skinBinding == nil, data.shapeKeys.isEmpty, data.modifiers.isEmpty else {
                    throw PolyCoreError.invalidOperation("Use a separate mesh copy before combining sculpt levels with a modifier, rig or procedural graph.")
                }
            }
        }
    }

    /// Prepare all dependent levels before changing either the cage or its detail.
    func reprojectSculpt(meshID: MeshID, onto mesh: MeshHandle, tolerance: Double) throws -> DocumentCommand {
        guard let source = meshes[meshID], let sculpt = sculpts[meshID] else {
            throw PolyCoreError.invalidOperation("Select a sculpt to reproject.")
        }
        let target = mesh.clone(withNewID: meshID)
        let replacement = try sculpt.reprojected(from: source, to: target, tolerance: tolerance)
        return .batch(commands: [.setMultires(meshID: meshID, sculpt: nil),
                                 .replaceMesh(meshID: meshID, newMesh: target, label: "Replace quad cage"),
                                 .setMultires(meshID: meshID, sculpt: replacement)], label: "Reproject sculpt")
    }
}
