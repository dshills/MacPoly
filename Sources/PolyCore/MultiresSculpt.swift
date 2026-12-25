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
        /// Written once the face set tools change the record, or a named part would lose its number. Before that a part goes by its place in the list.
        public var number: UInt32? = nil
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
        /// Set once a stroke folded faces of a level over themselves. Older versions cannot open that.
        public var folded: Bool?
        /// Older versions cannot keep set numbers.
        public var numbersFaceSets: Bool { levels.contains { $0.faceSets.contains { $0.number != nil } } }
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
        (visibleMesh === activeMesh ? 0 : visibleMesh.estimatedMemoryBytes) +
        (surface === activeMesh ? 0 : surface.estimatedMemoryBytes) +
        (visibleSurface === visibleMesh || visibleSurface === surface ? 0 : visibleSurface.estimatedMemoryBytes)
    }
    public let activeMesh: MeshHandle
    public let visibleMesh: MeshHandle
    /// The two meshes above for rendering, exporting and copying: faces that a stroke folded are split in two.
    public let surface: MeshHandle
    public let visibleSurface: MeshHandle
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
    /// Detail is stored on the faces of the shape below it, so those have to stay as they are.
    public static let keepsFaces = "This would change the faces that the sculpted detail is stored on. In Sculpt, choose Make a Detail Copy and edit the copy."
    private static func invalid(_ message: String) -> PolyCoreError {
        .invalidOperation("Multiresolution. " + message)
    }
    public init(cage: MeshHandle, levels: Int = 4) throws {
        guard (1...6).contains(levels) else { throw Self.invalid("Choose one to six subdivision levels.") }
        var record = Record(topology: Self.topology(cage), activeLevel: levels, levels: Array(repeating: Level(), count: levels), brushes: [:])
        if pg_mesh_has_face_sets(cage.rawRef) {
            var values = cage.faceSetValues, names: [UInt32: String] = [:]
            // A level has fewer numbers than a mesh.
            let used = Set(values.map { $0 & MeshHandle.faceSetBits }).subtracting([0]).sorted()
            if let last = used.last, last >> MeshHandle.faceSetShift > UInt32(Self.maximumFaceSets) {
                let place = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, UInt32($0 + 1) << MeshHandle.faceSetShift) })
                values = values.map { $0 & MeshHandle.hiddenBit | (place[$0 & MeshHandle.faceSetBits] ?? 0) }
            }
            for i in record.levels.indices {
                values = values.flatMap { [$0, $0, $0, $0] }
                record.levels[i].faceSets = try Self.faceSets(values, names: &names)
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
            throw PolyCoreError.invalidOperation(Self.keepsFaces)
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
                      region.number.map({ (1...UInt32(MeshHandle.maximumFaceSets)).contains($0) }) ?? true,
                      region.faces.allSatisfy({ Int($0) < faces && assigned.insert($0).inserted }) else {
                    throw Self.invalid("Invalid or overlapping face sets.")
                }
            }
        }
        cageHash = cage.contentHashHex
        var mesh = prefix?.activeMesh ?? cage, folded = mesh.hasFolds
        var rest = mesh
        for level in record.levels.prefix(record.activeLevel).dropFirst(prefix?.activeLevel ?? 0) {
            rest = try Self.subdivide(mesh)
            mesh = try Self.restore(level, to: rest)
            folded = folded || rest.hasFolds || mesh.hasFolds
        }
        self.record = Self.marking(record, folded: folded)
        activeRest = rest
        activeMesh = record.activeLevel == 0 ? mesh : try mesh.settingFaceSetValues(
            Self.values(record.levels[record.activeLevel - 1], Self.numbers(record.levels), faces: mesh.faceCount))
        let hidden = record.activeLevel == 0 ? [] : record.levels[record.activeLevel - 1].hidden
        visibleMesh = try Self.visible(activeMesh, hiding: hidden)
        (surface, visibleSurface) = try Self.split(activeMesh, visibleMesh)
    }

    private static func marking(_ record: Record, folded: Bool) -> Record {
        var record = record
        if folded { record.folded = true }
        return record
    }
    private static func split(_ active: MeshHandle, _ visible: MeshHandle) throws -> (MeshHandle, MeshHandle) {
        let surface = try active.splittingFolds()
        return (surface, visible === active ? surface : try visible.splittingFolds())
    }

    /// For display and picking only. Where parts touch in one point it has a point for each, so take positions from it
    /// and never point IDs. Hiding everything is refused, and the edit or file with it.
    fileprivate static func visible(_ mesh: MeshHandle, hiding hidden: [UInt32], after previous: MeshHandle? = nil) throws -> MeshHandle {
        guard hidden.count < mesh.faceCount else { throw invalid("Keep some faces visible.") }
        return hidden.isEmpty ? mesh : try mesh.hidingSculptedFaces(hidden, after: previous)
    }

    static func subdivide(_ mesh: MeshHandle) throws -> MeshHandle {
        try Task.checkCancellation()
        return try mesh.subdividingLevel()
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
            child.faceSets.append(.init(name: region.name, faces: faces, hidden: region.hidden, number: region.number))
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
        cageHash = original.cageHash
        activeRest = original.activeRest
        let level = record.levels[record.activeLevel - 1]
        activeMesh = try Self.restore(level, to: activeRest)
            .settingFaceSetValues(Self.values(level, Self.numbers(record.levels), faces: activeRest.faceCount))
        self.record = Self.marking(record, folded: activeMesh.hasFolds)
        visibleMesh = try Self.visible(activeMesh, hiding: level.hidden)
        (surface, visibleSurface) = try Self.split(activeMesh, visibleMesh)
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
        // Sets of the sculpt go before sets of the new cage. The two number them differently.
        let marked = record.levels.contains { !$0.faceSets.isEmpty }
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
            if marked { next.levels[i].faceSets = level.faceSets }
        }
        return try Self(cage: target, record: next)
    }

    public func settingFaceSet(_ name: String, indices: [UInt32], hidden: Bool, cage: MeshHandle) throws -> Self {
        guard activeLevel > 0 else { throw Self.invalid("Select a subdivision level for face sets.") }
        var next = record
        let part = indices.isEmpty ? [] : [FaceSet(name: name, faces: indices.sorted(), hidden: hidden)]
        // A part keeps its place in the list, because the place is its number until numbers are written down.
        if let place = next.levels[activeLevel - 1].faceSets.firstIndex(where: { $0.name == name }) {
            next.levels[activeLevel - 1].faceSets.replaceSubrange(place...place, with: part)
        } else { next.levels[activeLevel - 1].faceSets += part }
        // Write the numbers down once this would shift one. Before that older versions can still open the project.
        let before = Self.numbers(record.levels), after = Self.numbers(next.levels), added = nextFaceSet
        if record.numbersFaceSets || after.contains(where: { before[$0] ?? $1 != $1 }) {
            for level in next.levels.indices {
                for i in next.levels[level].faceSets.indices where next.levels[level].faceSets[i].name != Self.restName {
                    next.levels[level].faceSets[i].number = before[next.levels[level].faceSets[i].name] ?? added
                }
            }
        }
        return try Self(cage: cage, record: next)
    }

    /// The number of each set. A set is known by its name on every level. Older records have no
    /// numbers: a part takes its place in the list, or a free number where two levels disagree.
    private static func numbers(_ levels: [Level]) -> [String: UInt32] {
        var numbers: [String: UInt32] = [:], used = Set<UInt32>()
        for level in levels {
            for region in level.faceSets where region.name != restName && numbers[region.name] == nil {
                if let number = region.number, used.insert(number).inserted { numbers[region.name] = number }
            }
        }
        for level in levels {
            for (i, region) in level.faceSets.enumerated() where region.name != restName && numbers[region.name] == nil {
                let number = used.contains(UInt32(i + 1)) ? free(used) : UInt32(i + 1)
                used.insert(number)
                numbers[region.name] = number
            }
        }
        return numbers
    }
    private static func free(_ used: Set<UInt32>) -> UInt32 { (1...).first { !used.contains($0) }! }

    /// Names of the sets on all levels by number.
    public var faceSetNames: [UInt32: String] {
        Dictionary(uniqueKeysWithValues: Self.numbers(record.levels).map { ($1, $0) })
    }
    /// A number that no level uses. Above the limit when all are taken.
    public var nextFaceSet: UInt32 {
        let used = Set(Self.numbers(record.levels).values), next = (used.max() ?? 0) + 1
        return next <= Self.maximumFaceSets ? next : Self.free(used)
    }

    /// One value per face as the kernel stores it.
    private static func values(_ level: Level, _ numbers: [String: UInt32], faces: Int) -> [UInt32] {
        var values = [UInt32](repeating: 0, count: faces)
        for region in level.faceSets {
            let value = (numbers[region.name] ?? 0) << MeshHandle.faceSetShift | (region.hidden ? MeshHandle.hiddenBit : 0)
            for face in region.faces { values[Int(face)] = value }
        }
        return values
    }

    private static func faceSets(_ values: [UInt32], names: inout [UInt32: String]) throws -> [FaceSet] {
        var groups: [UInt32: (faces: [UInt32], shown: Bool)] = [:]
        for (face, value) in values.enumerated() where value != 0 {
            let set = (value & MeshHandle.faceSetBits) >> MeshHandle.faceSetShift, hidden = value & MeshHandle.hiddenBit != 0
            if set == 0 && !hidden { continue }
            groups[set, default: ([], false)].faces.append(UInt32(face))
            if !hidden { groups[set]!.shown = true }
        }
        guard groups.count <= maximumFaceSets else {
            throw invalid("This would make \(groups.count) face sets. A detail level holds \(maximumFaceSets).")
        }
        var taken = Set(names.values).union([restName])
        return groups.keys.sorted { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }.map { set in
            if set != 0, names[set] == nil {
                var n = Int(set)
                while !taken.insert("Set \(n)").inserted { n += 1 }
                names[set] = "Set \(n)"
            }
            return FaceSet(name: set == 0 ? restName : names[set]!, faces: groups[set]!.faces, hidden: !groups[set]!.shown, number: set == 0 ? nil : set)
        }
    }

    /// Whether each set shows, by number. One visible face shows the whole set.
    private static func visibility(_ values: [UInt32]) -> [Bool?] {
        var shown = [Bool?](repeating: nil, count: MeshHandle.maximumFaceSets + 1)
        for value in values {
            let set = Int((value & MeshHandle.faceSetBits) >> MeshHandle.faceSetShift)
            if value & MeshHandle.hiddenBit == 0 { shown[set] = true } else if shown[set] == nil { shown[set] = false }
        }
        return shown
    }
    private static func applying(_ shown: [Bool?], to values: [UInt32]) -> [UInt32] {
        values.map { value in
            let set = value & MeshHandle.faceSetBits
            guard set != 0, let show = shown[Int(set >> MeshHandle.faceSetShift)] else { return value }
            return show ? set : set | MeshHandle.hiddenBit
        }
    }

    public var faceSetValues: [UInt32] {
        current.map { Self.values($0, Self.numbers(record.levels), faces: activeMesh.faceCount) } ?? []
    }

    /// Replace the sets of the current level and carry the change to the other levels, so that switching keeps it.
    /// Actions on whole sets run on every level. Anything else changes only the faces that changed here: a finer face
    /// follows the one it is part of, and a coarser one takes the set that most of its four parts have.
    public func settingFaceSetValues(_ values: [UInt32], for action: FaceSetAction? = nil) throws -> Self {
        guard activeLevel > 0, values.count == activeMesh.faceCount else { throw Self.invalid("Select a subdivision level for face sets.") }
        let bits = MeshHandle.faceSetBits, hidden = MeshHandle.hiddenBit, active = activeLevel - 1
        let numbers = Self.numbers(record.levels), before = faceSetValues
        let shown = Self.visibility(values), after = Self.applying(shown, to: values)
        var next = record, names = faceSetNames
        next.levels[active].faceSets = try Self.faceSets(after, names: &names)

        let whole: ((UInt32) -> UInt32)?
        var divided = false, only: UInt32?
        switch action {
        case .hide(let set): let own = set << MeshHandle.faceSetShift; whole = { $0 & bits == own ? $0 | hidden : $0 }
        case .show(let set): let own = set << MeshHandle.faceSetShift; whole = { $0 & bits == own ? own : $0 }
        case .isolate(let set): let own = set << MeshHandle.faceSetShift; whole = { $0 & bits == own ? own : $0 | hidden }
        case .remove(let set): let own = set << MeshHandle.faceSetShift; whole = { $0 & bits == own ? 0 : $0 }
        case .showAll: whole = { $0 & bits }
        case .clear: whole = { _ in 0 }
        case .fromParts, .fromUVs, .fromMaterials, .fromSharpEdges: whole = nil; divided = true
        case .shrink(let set): whole = nil; only = set << MeshHandle.faceSetShift
        case .fromMask, .grow, nil: whole = nil
        }
        func store(_ values: [UInt32], at i: Int) throws -> [UInt32] {
            var values = whole == nil ? Self.applying(shown, to: values) : values
            values = Self.applying(Self.visibility(values), to: values)
            // A set that is alone in view can be too small for a coarser level.
            if values.allSatisfy({ $0 & hidden != 0 }) { values = values.map { $0 & bits } }
            next.levels[i].faceSets = try Self.faceSets(values, names: &names)
            return values
        }
        for i in next.levels.indices.dropFirst(activeLevel) {
            let shift = 2 * (i - active)
            var finer = Self.values(record.levels[i], numbers, faces: after.count << shift)
            if let whole { finer = finer.map(whole) } else {
                for face in finer.indices {
                    let value = after[face >> shift], own = finer[face]
                    guard divided || (value ^ before[face >> shift]) & bits != 0 && own & hidden == 0 && (only ?? own & bits) == own & bits else { continue }
                    finer[face] = value
                }
            }
            _ = try store(finer, at: i)
        }
        var old = before, new = after
        for i in next.levels.indices.prefix(active).reversed() {
            let own = Self.values(record.levels[i], numbers, faces: new.count / 4)
            var coarser = own
            if let whole { coarser = own.map(whole) } else {
                for face in coarser.indices {
                    let parts = (4 * face)..<(4 * face + 4)
                    guard divided || parts.contains(where: { (old[$0] ^ new[$0]) & bits != 0 }) else { continue }
                    coarser[face] = parts.map { new[$0] }.max { a, b in parts.count { new[$0] == a } < parts.count { new[$0] == b } }!
                }
            }
            (old, new) = (own, try store(coarser, at: i))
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
        activeMesh = try original.activeMesh.settingFaceSetValues(Self.values(level, Self.numbers(record.levels), faces: original.activeMesh.faceCount))
        visibleMesh = try Self.visible(activeMesh, hiding: level.hidden)
        (surface, visibleSurface) = try Self.split(activeMesh, visibleMesh)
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
    private var preview: MeshHandle?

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
        let shown = try MultiresSculpt.visible(mesh, hiding: source.current?.hidden ?? [], after: preview)
        preview = shown
        return shown
    }

    public func finish() throws -> MultiresSculpt { try finish(paintedFaceSets: false) }

    func finish(paintedFaceSets: Bool) throws -> MultiresSculpt {
        let mesh = try handle.finish().get().mesh
        guard paintedFaceSets else { return try source.reshaped(to: mesh, cage: cage) }
        return try source.settingFaceSetValues(mesh.faceSetValues)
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
                      data.modifiers.isEmpty else {
                    throw PolyCoreError.invalidOperation("Use a separate mesh copy before combining sculpt levels with a modifier or a procedural graph.")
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

extension MeshHandle {
    /// Whether this is a detail level, or a posed surface under Subdivide, with folded faces.
    public var hasFolds: Bool { pg_mesh_has_folds(rawRef) }
    /// The same surface with folded faces split in two, for everything that edits it or keeps it in the document.
    public var withoutFolds: MeshHandle { (try? splittingFolds()) ?? self }

    fileprivate func splittingFolds() throws -> MeshHandle {
        try hasFolds ? levelEdit("Cannot split the folded faces.") { pg_mesh_split_folds(rawRef, &$0, &$1) } : self
    }
    fileprivate func subdividingLevel() throws -> MeshHandle {
        try levelEdit("Subdivide modifier failed") { pg_multires_subdivide(rawRef, UInt64(MeshBudget.triangles), &$0, &$1) }
    }
    private func levelEdit(_ fallback: String, _ body: (inout PGMeshRef?, inout PGDiagnosticList) -> PGStatus) throws -> MeshHandle {
        var out: PGMeshRef?
        var diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = body(&out, &diagnostics)
        guard status == PG_OK, let out else { throw makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics), fallback: fallback) }
        return MeshHandle(takingOwnership: out)
    }
}
