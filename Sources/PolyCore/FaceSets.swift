import Foundation
import PolyGeometry
import simd

/// A painted part of a sculpt, as a list shows it.
public struct FaceSetSummary: Sendable, Hashable, Identifiable {
    /// The number stored in the faces, from 1.
    public let id: UInt32
    public let name: String
    public let faceCount: Int
    public let hidden: Bool

    /// The color on the surface. The viewport shader uses the same formula.
    public var color: SIMD3<Double> { Self.color(of: id) }
    public static func color(of id: UInt32) -> SIMD3<Double> {
        let hue = (Double(id) * 0.61803398875).truncatingRemainder(dividingBy: 1) * 6
        func channel(_ offset: Double) -> Double {
            let k = (offset + hue).truncatingRemainder(dividingBy: 6)
            return 1 - 0.75 * max(0, min(1, min(k, 4 - k)))
        }
        return SIMD3(channel(5), channel(3), channel(1))
    }
}

public enum FaceSetAction: Sendable, Hashable {
    case fromMask, fromParts, fromUVs, fromMaterials
    /// Splits at marked sharp edges and wherever two faces bend by more degrees than this.
    case fromSharpEdges(angle: Double)
    case grow(UInt32), shrink(UInt32), hide(UInt32), show(UInt32), isolate(UInt32), remove(UInt32)
    case showAll, clear

    public var label: String {
        switch self {
        case .fromMask: "Face Set from Mask"
        case .fromParts: "Face Sets from Parts"
        case .fromUVs: "Face Sets from UV Cuts"
        case .fromMaterials: "Face Sets from Materials"
        case .fromSharpEdges: "Face Sets from Sharp Edges"
        case .grow: "Grow Face Set"
        case .shrink: "Shrink Face Set"
        case .hide: "Hide Face Set"
        case .show: "Show Face Set"
        case .isolate: "Isolate Face Set"
        case .remove: "Remove Face Set"
        case .showAll: "Show All"
        case .clear: "Clear Face Sets"
        }
    }
}

public enum SculptMaskEdit: String, CaseIterable, Sendable {
    case grow, shrink, blur, sharpen, cavities, edges

    var pg: PGMaskEdit {
        switch self {
        case .grow: PG_MASK_GROW
        case .shrink: PG_MASK_SHRINK
        case .blur: PG_MASK_BLUR
        case .sharpen: PG_MASK_SHARPEN
        case .cavities: PG_MASK_CAVITIES
        case .edges: PG_MASK_EDGES
        }
    }
    public var label: String {
        switch self {
        case .grow: "Grow Mask"
        case .shrink: "Shrink Mask"
        case .blur: "Blur Mask"
        case .sharpen: "Sharpen Mask"
        case .cavities: "Mask Cavities"
        case .edges: "Mask Edges"
        }
    }
}

/// An outline drawn on the screen over an object.
public struct ScreenOutline: Sendable, Equatable {
    public static let maximumPoints = 512
    /// Normalized device coordinates, -1 to 1 across the view.
    public var points: [SIMD2<Double>]
    /// Object space to clip space.
    public var toClip: simd_double4x4
    /// The viewer in object space: a point with w 1, or the direction toward the viewer with w 0.
    public var eye: SIMD4<Double>
    public var symmetryX: Bool

    public init(points: [SIMD2<Double>], toClip: simd_double4x4, eye: SIMD4<Double>, symmetryX: Bool = false) {
        self.points = Self.simplified(points)
        self.toClip = toClip
        self.eye = eye
        self.symmetryX = symmetryX
    }

    public static func box(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> [SIMD2<Double>] {
        let low = simd_min(a, b), high = simd_max(a, b)
        return [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
    }

    /// Drops points that lie on the line between their neighbours, then thins what is left to the limit.
    static func simplified(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        var points = points
        var tolerance = 0.0005
        while points.count > 64 || (points.count > 8 && tolerance == 0.0005) {
            var kept = [Bool](repeating: false, count: points.count)
            kept[0] = true
            kept[points.count - 1] = true
            var open = [(0, points.count - 1)]
            while let (a, b) = open.popLast() {
                guard b - a > 1 else { continue }
                let span = points[b] - points[a], length = simd_length(span)
                var far = tolerance, at = -1
                for i in (a + 1)..<b {
                    let d = points[i] - points[a]
                    let away = length > 1e-12 ? abs(span.x * d.y - span.y * d.x) / length : simd_length(d)
                    if away > far { far = away; at = i }
                }
                if at > 0 { kept[at] = true; open.append((a, at)); open.append((at, b)) }
            }
            points = zip(points, kept).filter(\.1).map(\.0)
            if points.count <= maximumPoints { break }
            tolerance *= 2
        }
        return points
    }

    func withRaw<T>(_ body: (PGScreenOutline) throws -> T) rethrows -> T {
        try points.flatMap { [$0.x, $0.y] }.withUnsafeBufferPointer { xy in
            var raw = PGScreenOutline()
            raw.toClip = toClip.pgMat4d
            raw.eye = (eye.x, eye.y, eye.z, eye.w)
            raw.xy = xy.baseAddress
            raw.count = points.count
            raw.symmetryX = symmetryX
            return try body(raw)
        }
    }
}

public extension MeshHandle {
    static let maximumFaceSets = 65535
    internal static let faceSetBits = UInt32(PG_FACE_SET_BITS.rawValue)
    internal static let hiddenBit = UInt32(PG_FACE_SCULPT_HIDDEN.rawValue)
    internal static let faceSetShift = UInt32(PG_FACE_SET_SHIFT.rawValue)

    var hasFaceSets: Bool { pg_mesh_has_face_sets(rawRef) }
    /// Set number and visibility of each face as the kernel stores them.
    var faceSetValues: [UInt32] { faces.map { $0.flags & (Self.faceSetBits | Self.hiddenBit) } }
    var nextFaceSet: UInt32 { (faces.reduce(0) { max($0, $1.flags & Self.faceSetBits) } >> Self.faceSetShift) + 1 }
    var hasHiddenFaces: Bool { faces.contains { $0.flags & Self.hiddenBit != 0 } }
    var hiddenFaceCount: Int { faces.count { $0.flags & Self.hiddenBit != 0 } }

    /// The part to look at while sculpting. Hidden faces stay in the mesh itself. `previous` is an earlier result of
    /// the same stroke and makes the next one cheap.
    func hidingSculptedFaces(_ more: [UInt32] = [], after previous: MeshHandle? = nil) throws -> MeshHandle {
        if more.isEmpty && !hasHiddenFaces { return self }
        return try sculptEdit("Keep some faces visible.") { out, _ in
            more.withUnsafeBufferPointer { pg_mesh_visible_part(rawRef, $0.baseAddress, $0.count, previous?.rawRef, &out) }
        }
    }

    func settingFaceSetValues(_ values: [UInt32]) throws -> MeshHandle {
        if values.count == faceCount, zip(faces, values).allSatisfy({ $0.flags & (Self.faceSetBits | Self.hiddenBit) == $1 }) { return self }
        return try sculptEdit("Cannot change the face sets") { out, _ in
            values.withUnsafeBufferPointer { pg_mesh_set_face_sets(rawRef, $0.baseAddress, $0.count, &out) }
        }
    }

    /// Every face takes the set of the nearest face of another surface.
    internal func takingFaceSets(from source: MeshHandle) throws -> MeshHandle {
        let index = try source.makeSurfaceIndex().get(), corners = corners, vertices = vertices
        let old = Dictionary(uniqueKeysWithValues: zip(source.faces.map(\.id), source.faceSetValues))
        return try settingFaceSetValues(faces.map { face in
            let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
            let sum = range.reduce(SIMD3<Double>.zero) {
                $0 + SIMD3(pgVec3d: vertices[Int(pg_mesh_vertex_index(rawRef, corners[$1].vertexID))].position)
            }
            return index.nearest(to: sum / Double(face.cornerCount)).flatMap { old[$0.faceID] } ?? 0
        })
    }

    internal func faceRegions(_ source: PGFaceSetSource, angle: Double = 0) throws -> (regions: [UInt32], count: Int) {
        var regions = [UInt32](repeating: 0, count: faceCount), count: UInt32 = 0
        let status = regions.withUnsafeMutableBufferPointer {
            pg_mesh_face_regions(rawRef, source, angle * .pi / 180, $0.baseAddress, $0.count, &count)
        }
        guard status == PG_OK else { throw makeGeometryError(status, diagnostics: [], fallback: "Cannot divide the surface") }
        return (regions, Int(count))
    }

    internal func resizingFaceSet(_ set: UInt32, grow: Bool, steps: Int = 1) throws -> MeshHandle {
        try sculptEdit("Cannot change the face set") { out, _ in pg_mesh_face_set_resize(rawRef, set, grow, UInt32(steps), &out) }
    }

    func editingMask(_ edit: SculptMaskEdit, steps: Int = 1) throws -> MeshHandle {
        guard (1...64).contains(steps) else { throw PolyCoreError.invalidOperation("Repeat a mask edit 1 to 64 times.") }
        return try sculptEdit("Cannot change the mask") { out, _ in pg_mesh_mask_edit(rawRef, edit.pg, UInt32(steps), &out) }
    }

    func masking(_ outline: ScreenOutline, frontOnly: Bool, erase: Bool) throws -> MeshHandle {
        guard outline.points.count >= 3 else { throw PolyCoreError.invalidOperation("Draw around a part of the sculpt.") }
        return try outline.withRaw { raw in
            try sculptEdit("Cannot mask this outline") { pg_mesh_mask_outline(rawRef, raw, frontOnly, erase, &$0, &$1) }
        }
    }

    /// The masked faces as a closed shell with its own identity.
    func extractingMask(thickness: Double, threshold: Double = 0.5) throws -> MeshHandle {
        var id = UUID().uuid
        return try withUnsafeBytes(of: &id) { bytes in
            try sculptEdit("Cannot extract the masked part") {
                pg_mesh_mask_extract(rawRef, threshold, thickness, bytes.bindMemory(to: UInt8.self).baseAddress, &$0, &$1)
            }
        }
    }

    func trimming(_ outline: ScreenOutline, fill: Bool) throws -> MeshHandle {
        try Task.checkCancellation()
        // The cut faces become a set of their own on a sculpt that uses sets.
        let set = hasFaceSets && nextFaceSet <= Self.maximumFaceSets ? nextFaceSet : 0
        // Work buffers are a fixed multiple of the source.
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: faceCount * 1024))
        defer { lease.release() }
        return try outline.withRaw { raw in
            try sculptEdit("Cannot trim this outline") { pg_mesh_trim_outline(rawRef, raw, fill, set, { !Task.isCancelled }, &$0, &$1) }
        }
    }

    private func sculptEdit(_ fallback: String, _ body: (inout PGMeshRef?, inout PGDiagnosticList) -> PGStatus) throws -> MeshHandle {
        var out: PGMeshRef?
        var diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = body(&out, &diagnostics)
        if status == PG_ERR_CANCELLED { throw CancellationError() }
        guard status == PG_OK, let out else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics), fallback: fallback)
        }
        return MeshHandle(takingOwnership: out)
    }
}

/// The surface that sculpting changes: a mesh, or the current detail level of one.
public struct SculptSurface: Sendable {
    public let meshID: MeshID
    public let base: MeshHandle
    public let sculpt: MultiresSculpt?

    public init(meshID: MeshID, base: MeshHandle, sculpt: MultiresSculpt?) {
        self.meshID = meshID
        self.base = base
        self.sculpt = sculpt
    }

    public var mesh: MeshHandle { sculpt?.activeMesh ?? base }
    public var limit: Int { sculpt == nil ? MeshHandle.maximumFaceSets : MultiresSculpt.maximumFaceSets }

    var values: [UInt32] { sculpt?.faceSetValues ?? base.faceSetValues }

    public var faceSets: [FaceSetSummary] {
        var counts: [UInt32: (all: Int, hidden: Int)] = [:]
        for value in values {
            let set = (value & MeshHandle.faceSetBits) >> MeshHandle.faceSetShift
            guard set > 0 else { continue }
            counts[set, default: (0, 0)].all += 1
            if value & MeshHandle.hiddenBit != 0 { counts[set]!.hidden += 1 }
        }
        let names = sculpt?.faceSetNames ?? [:]
        return counts.keys.sorted().map { set in
            FaceSetSummary(id: set, name: names[set] ?? "Set \(set)",
                                  faceCount: counts[set]!.all, hidden: counts[set]!.hidden == counts[set]!.all)
        }
    }
    public var hasHiddenFaces: Bool { sculpt.map { !($0.current?.hidden.isEmpty ?? true) } ?? base.hasHiddenFaces }

    /// Replace positions or masks. Never the topology of a level.
    public func replacing(_ mesh: MeshHandle, label: String) throws -> DocumentCommand {
        if let sculpt { return .setMultires(meshID: meshID, sculpt: try sculpt.reshaped(to: mesh, cage: base)) }
        return .replaceMesh(meshID: meshID, newMesh: mesh, label: label)
    }

    private func labeled(_ values: [UInt32], _ action: FaceSetAction) throws -> DocumentCommand {
        guard values != self.values else { throw PolyCoreError.invalidOperation("Nothing changed.") }
        guard values.contains(where: { $0 & MeshHandle.hiddenBit == 0 }) else { throw PolyCoreError.invalidOperation("Keep some faces visible.") }
        if let sculpt { return .setMultires(meshID: meshID, sculpt: try sculpt.settingFaceSetValues(values, for: action)) }
        return .replaceMesh(meshID: meshID, newMesh: try base.settingFaceSetValues(values), label: action.label)
    }

    public func editing(_ action: FaceSetAction) throws -> DocumentCommand {
        if let sculpt, sculpt.activeLevel == 0 { throw PolyCoreError.invalidOperation("Choose a detail level above the base first.") }
        var values = values
        let hidden = MeshHandle.hiddenBit, bits = MeshHandle.faceSetBits, shift = MeshHandle.faceSetShift
        func existing(_ set: UInt32) throws -> UInt32 {
            let own = set << shift
            guard set > 0, set <= limit, values.contains(where: { $0 & bits == own }) else {
                throw PolyCoreError.invalidOperation("This face set is not on the sculpt any more.")
            }
            return own
        }
        func divided(_ source: PGFaceSetSource, angle: Double = 0) throws {
            let found = try mesh.faceRegions(source, angle: angle)
            guard found.count <= limit else {
                throw PolyCoreError.invalidOperation("This would make \(found.count) face sets. The limit here is \(limit).")
            }
            for i in values.indices { values[i] = values[i] & hidden | found.regions[i] << shift }
        }
        switch action {
        case .fromMask:
            let next = sculpt?.nextFaceSet ?? base.nextFaceSet
            guard next <= limit else { throw PolyCoreError.invalidOperation("This sculpt already has \(limit) face sets. Remove some first.") }
            let mask = mesh.vertices.map(\.mask), corners = mesh.corners
            var any = false
            for (i, face) in mesh.faces.enumerated() where values[i] & hidden == 0 {
                let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
                let sum = range.reduce(Float(0)) { $0 + mask[Int(pg_mesh_vertex_index(mesh.rawRef, corners[$1].vertexID))] }
                if sum >= 0.5 * Float(face.cornerCount) { values[i] = next << shift; any = true }
            }
            guard any else { throw PolyCoreError.invalidOperation("Paint a mask first.") }
        case .fromParts: try divided(PG_FACE_SETS_FROM_PARTS)
        case .fromUVs: try divided(PG_FACE_SETS_FROM_UV)
        case .fromMaterials: try divided(PG_FACE_SETS_FROM_MATERIALS)
        case .fromSharpEdges(let angle):
            guard (1...180).contains(angle) else { throw PolyCoreError.invalidOperation("Choose an angle from 1 to 180 degrees.") }
            try divided(PG_FACE_SETS_FROM_SHARP, angle: angle)
        case .grow(let set), .shrink(let set):
            _ = try existing(set)
            if case .grow = action {} else {
                guard values.contains(where: { $0 & bits != set << shift }) else { throw PolyCoreError.invalidOperation("This face set has no border to move.") }
            }
            let marked = try mesh.settingFaceSetValues(values), grow = if case .grow = action { true } else { false }
            values = try marked.resizingFaceSet(set, grow: grow).faceSetValues
        case .hide(let set):
            let own = try existing(set)
            for i in values.indices where values[i] & bits == own { values[i] |= hidden }
        case .show(let set):
            let own = try existing(set)
            for i in values.indices where values[i] & bits == own { values[i] &= bits }
        case .isolate(let set):
            let own = try existing(set)
            for i in values.indices { values[i] = values[i] & bits | (values[i] & bits == own ? 0 : hidden) }
        case .remove(let set):
            let own = try existing(set)
            for i in values.indices where values[i] & bits == own { values[i] = 0 }
        case .showAll: for i in values.indices { values[i] &= bits }
        case .clear: for i in values.indices { values[i] = 0 }
        }
        return try labeled(values, action)
    }

    public func trimming(_ outline: ScreenOutline, fill: Bool) throws -> DocumentCommand {
        guard sculpt == nil else {
            throw PolyCoreError.invalidOperation("Detail levels keep their quads, so they cannot be trimmed. Make a Detail Copy and trim that.")
        }
        return .replaceMesh(meshID: meshID, newMesh: try base.trimming(outline, fill: fill), label: fill ? "Fill Outline" : "Trim Outline")
    }
}

public extension DocumentSnapshot {
    func sculptSurface(_ id: MeshID) throws -> SculptSurface {
        guard let mesh = meshes[id] else { throw PolyCoreError.invalidOperation("Select a mesh object first.") }
        return SculptSurface(meshID: id, base: mesh, sculpt: sculpts[id])
    }

    /// Weights and shape keys belong to single points. The points along a cut are new and would stay behind in a pose.
    func isBoundToPoints(_ id: MeshID) -> Bool {
        objects.values.contains { object in
            object.kind.meshData.map { $0.meshID == id && ($0.skinBinding != nil || !$0.shapeKeys.isEmpty) } ?? false
        }
    }
    static let boundTrimMessage = "This shape has skin weights or shape keys, and a cut would leave parts of it behind. Trim before rigging, or remove them on a copy first."

    /// Cuts the outline out of a sculpt, or fills it. `splitsFaces` turns faces with more than three corners into triangles first.
    func trimmingSculpt(_ id: MeshID, _ outline: ScreenOutline, fill: Bool, splitsFaces: Bool) throws -> DocumentCommand {
        guard !isBoundToPoints(id) else { throw PolyCoreError.invalidOperation(Self.boundTrimMessage) }
        var surface = try sculptSurface(id)
        if splitsFaces, surface.sculpt == nil, surface.base.faces.contains(where: { $0.cornerCount != 3 }) {
            surface = SculptSurface(meshID: id, base: try surface.base.commitTriangulate().get().mesh, sculpt: nil)
        }
        return try surface.trimming(outline, fill: fill)
    }

    /// A new object made of the masked part. The sculpt itself stays as it is.
    func extractMask(objectID: ObjectID, thickness: Double) throws -> (command: DocumentCommand, object: ObjectID, mesh: MeshHandle) {
        guard let object = objects[objectID], let data = object.kind.meshData else { throw PolyCoreError.invalidOperation("Select a mesh object first.") }
        let source = try sculptSurface(data.meshID)
        let part = try (source.sculpt?.surface ?? source.base).extractingMask(thickness: thickness)
        let names = Set(objects.values.map(\.name)), base = object.name + " Extract"
        var name = base, serial = 1
        while names.contains(name) { name = base + String(format: ".%03d", serial); serial += 1 }
        let copy = SceneObject(name: name, collectionID: object.collectionID, parentID: object.parentID, transform: object.transform,
                               kind: .mesh(MeshObjectData(meshID: part.meshID, materialSlots: data.materialSlots)))
        return (.batch(commands: [.addObject(object: copy, mesh: part, meshName: name)], label: "Extract Masked Part"), copy.id, part)
    }
}

public extension ScreenOutline {
    /// An outline given as points in space, for callers without a window. `towards` is the viewing direction without
    /// perspective. With `eye` the outline is seen from that point. Everything is in world space.
    init(around points: [SIMD3<Double>], towards direction: SIMD3<Double>? = nil, eye: SIMD3<Double>? = nil,
         world: simd_double4x4, symmetryX: Bool = false) throws {
        guard (3...Self.maximumPoints).contains(points.count), points.allSatisfy(\.isFinite), abs(world.determinant) > 1e-30 else {
            throw PolyCoreError.invalidOperation("Give 3 to \(Self.maximumPoints) points around the outline.")
        }
        let center = points.reduce(.zero, +) / Double(points.count)
        let toward = eye.map { center - $0 } ?? direction ?? .zero
        guard toward.isFinite, simd_length_squared(toward) > 1e-18 else {
            throw PolyCoreError.invalidOperation("Give either a viewing direction or the point to look from.")
        }
        let back = -simd_normalize(toward)
        let right = simd_normalize(simd_cross(abs(back.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(0, 0, -1), back)), up = simd_cross(back, right)
        let from = eye ?? center
        let view = simd_double4x4(rows: [SIMD4(right, -simd_dot(right, from)), SIMD4(up, -simd_dot(up, from)),
                                         SIMD4(back, -simd_dot(back, from)), SIMD4(0, 0, 0, 1)])
        var flat = try points.map { p -> SIMD2<Double> in
            let q = view * SIMD4(p, 1)
            guard eye == nil || q.z < -1e-9 else { throw PolyCoreError.invalidOperation("The outline goes behind the point to look from.") }
            return SIMD2(q.x, q.y) / (eye == nil ? 1 : -q.z)
        }
        let reach = flat.reduce(0) { max($0, abs($1.x), abs($1.y)) } * 1.1
        guard reach > 1e-12 else { throw PolyCoreError.invalidOperation("The outline is too small.") }
        flat = flat.map { $0 / reach }
        let projection = eye == nil
            ? simd_double4x4(diagonal: SIMD4(1 / reach, 1 / reach, -1 / reach, 1))
            : simd_double4x4(rows: [SIMD4(1 / reach, 0, 0, 0), SIMD4(0, 1 / reach, 0, 0), SIMD4(0, 0, 0, 1), SIMD4(0, 0, -1, 0)])
        self.init(points: flat, toClip: projection * view * world, eye: world.inverse * (eye.map { SIMD4($0, 1) } ?? SIMD4(back, 0)), symmetryX: symmetryX)
    }
}
