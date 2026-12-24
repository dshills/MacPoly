import Foundation
import PolyGeometry
import simd

/// Bends a mesh along a curve object. The mesh's lowest point on `axis` goes to
/// the start of the curve. Its other two axes keep their distance from the
/// object's own origin line, which lies on the curve.
public struct CurveDeformSettings: Sendable, Hashable, Codable {
    public var target: ObjectID?
    public var axis: Axis3D
    /// Meters along the curve before the mesh starts.
    public var offset: Double
    public var rollDegrees: Double
    /// Scale the mesh along its axis to cover the whole curve.
    public var stretch: Bool

    public init(target: ObjectID?, axis: Axis3D = .x, offset: Double = 0, rollDegrees: Double = 0, stretch: Bool = false) {
        self.target = target
        self.axis = axis
        self.offset = offset
        self.rollDegrees = rollDegrees
        self.stretch = stretch
    }

    func validate() throws {
        guard offset.isFinite, abs(offset) <= 1e6, rollDegrees.isFinite, abs(rollDegrees) <= 36_000 else {
            throw PolyCoreError.invalidOperation("Curve needs a finite offset and a roll within 36000 degrees.")
        }
    }
}

/// The Array modifier's curve mode. A straight array keeps its own stored form.
public struct CurveArraySettings: Sendable, Hashable, Codable {
    public enum Spacing: String, CaseIterable, Codable, Hashable, Sendable {
        /// `count` copies spread evenly, with one on each end of an open curve.
        case count
        /// Copies `distance` meters apart, as many as the curve has room for.
        case distance
        /// Copies end to end, `gap` meters apart, adjusted to end exactly at the end.
        case fit
    }

    public static let maxCopies = 100_000

    public var target: ObjectID?
    public var axis: Axis3D
    public var spacing: Spacing
    public var count: Int
    public var distance: Double
    /// Negative values make fitted copies overlap, as chain links do.
    public var gap: Double
    /// Meters along the curve before the first copy.
    public var offset: Double
    public var rollDegrees: Double

    public init(target: ObjectID?, axis: Axis3D = .x, spacing: Spacing = .count, count: Int = 8, distance: Double = 1,
                gap: Double = 0, offset: Double = 0, rollDegrees: Double = 0) {
        self.target = target
        self.axis = axis
        self.spacing = spacing
        self.count = count
        self.distance = distance
        self.gap = gap
        self.offset = offset
        self.rollDegrees = rollDegrees
    }

    func validate() throws {
        guard (1...Self.maxCopies).contains(count) else {
            throw PolyCoreError.invalidOperation("An array along a curve makes between 1 and \(Self.maxCopies) copies.")
        }
        guard distance.isFinite, distance > 0, distance <= 1e6, gap.isFinite, abs(gap) <= 1e6 else {
            throw PolyCoreError.invalidOperation("Set a positive distance between copies and a finite gap.")
        }
        guard offset.isFinite, abs(offset) <= 1e6, rollDegrees.isFinite, abs(rollDegrees) <= 36_000 else {
            throw PolyCoreError.invalidOperation("Array along a curve needs a finite offset and a roll within 36000 degrees.")
        }
    }

    /// Where the copies go. `reference` is the point on the object's axis that
    /// lands on the curve: its origin, or its middle when copies are fitted.
    public struct Layout: Sendable, Equatable {
        public let count: Int
        public let first: Double
        public let pitch: Double
        public let reference: Double
    }

    /// `extent` is the object's range along `axis`.
    public func layout(length: Double, closed: Bool, extent: ClosedRange<Double>) throws -> Layout {
        try validate()
        func number(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...4)).grouping(.never)) }
        guard closed || (offset >= 0 && offset < length) else {
            throw PolyCoreError.invalidOperation("The offset of \(number(offset)) m is outside the curve, which is \(number(length)) m long.")
        }
        let room = closed ? length : length - offset
        func copies(_ value: Double) throws -> Int {
            guard value <= Double(Self.maxCopies) else {
                throw PolyCoreError.invalidOperation("The curve has room for more than \(Self.maxCopies) copies. Space them further apart.")
            }
            return max(1, Int(value))
        }
        // Rounding must not drop a copy that lands exactly on the end, or double the first one on a loop.
        let slack = 1e-9
        switch spacing {
        case .count:
            return Layout(count: count, first: offset, pitch: closed ? room / Double(count) : room / Double(max(1, count - 1)), reference: 0)
        case .distance:
            let n = try copies((room / distance + slack).rounded(.down) + (closed ? 0 : 1))
            return Layout(count: n, first: offset, pitch: distance, reference: 0)
        case .fit:
            let size = extent.upperBound - extent.lowerBound
            guard size > 1e-6 else {
                throw PolyCoreError.invalidOperation("The object is flat along \(axis.rawValue.uppercased()), so copies cannot be fitted. Choose another axis or space by distance.")
            }
            guard size <= room * (1 + slack) else {
                throw PolyCoreError.invalidOperation("One copy is \(number(size)) m long and the curve has \(number(room)) m. Make the object smaller or the curve longer.")
            }
            let step = size + gap
            guard step > 1e-6 else {
                throw PolyCoreError.invalidOperation("The gap of \(number(gap)) m puts copies of a \(number(size)) m object on top of each other. Raise it above \(number(-size)) m.")
            }
            let middle = (extent.lowerBound + extent.upperBound) / 2
            // The nearest number of steps. Unless an overlap was asked for, squeezing must not cause one.
            func steps(_ span: Double) -> Double {
                let nearest = (span / step).rounded()
                return gap < 0 ? nearest : min(nearest, (span / size + slack).rounded(.down))
            }
            if closed {
                let n = try copies(steps(room))
                return Layout(count: n, first: offset + size / 2, pitch: room / Double(n), reference: middle)
            }
            // Two copies are the fewest that reach both ends. Where two would overlap, center one.
            let spare = max(0, room - size)
            var n = 1
            if gap < 0 ? spare > room * slack : spare >= size * (1 - slack) { n = max(2, try copies(steps(spare) + 1)) }
            guard n > 1 else { return Layout(count: 1, first: offset + room / 2, pitch: 0, reference: middle) }
            return Layout(count: n, first: offset + size / 2, pitch: spare / Double(n - 1), reference: middle)
        }
    }
}

public extension ModifierKind {
    var isCurveModifier: Bool {
        switch self {
        case .surface(.curve), .surface(.curveArray): return true
        default: return false
        }
    }

    /// Copies made together follow their own copy of the curve.
    func retargetingCurve(_ copies: [ObjectID: ObjectID]) -> ModifierKind {
        switch self {
        case .surface(.curve(var s)):
            s.target = s.target.map { copies[$0] ?? $0 }
            return .surface(.curve(s))
        case .surface(.curveArray(var s)):
            s.target = s.target.map { copies[$0] ?? $0 }
            return .surface(.curveArray(s))
        case .surface(.shape(let s)): return .shape(s.retargeting(copies))
        default: return self
        }
    }
}

public extension MeshHandle {
    /// Wrap the mesh onto the path. Faces with more than three corners become
    /// triangles, because a bent polygon is no longer flat. Vertex order and
    /// IDs, sculpt masks, UV and color layers, materials, smoothing, creases,
    /// seams and sharp marks carry over. Authored normals turn with the surface.
    func bending(along path: CurvePath, settings: CurveDeformSettings) throws -> MeshHandle {
        try settings.validate()
        let basis = settings.axis.curveBasis
        let box = bounds
        guard vertexCount > 0, box.isValid else { throw PolyCoreError.invalidOperation("The mesh has no points to bend.") }
        let low = simd_dot(box.min, basis.columns.0), size = simd_dot(box.max, basis.columns.0) - low
        guard !settings.stretch || size > 1e-6 else {
            throw PolyCoreError.invalidOperation("The mesh is flat along \(settings.axis.rawValue.uppercased()), so it cannot stretch along the curve. Choose another axis.")
        }
        let scale = settings.stretch ? path.length / size : 1
        let roll = settings.rollDegrees * .pi / 180
        let c = cos(roll), s = sin(roll)

        func section(_ frame: CurvePath.Frame) -> (SIMD3<Double>, SIMD3<Double>) {
            (frame.normal * c + frame.binormal * s, frame.binormal * c - frame.normal * s)
        }
        func distance(_ local: SIMD3<Double>) -> Double { (local.x - low) * scale + settings.offset }
        func place(_ local: SIMD3<Double>, at distance: Double) -> SIMD3<Double> {
            let frame = path.frame(at: distance)
            let (u, w) = section(frame)
            return frame.position + u * local.y + w * local.z
        }

        let source: MeshHandle
        if faces.contains(where: { $0.cornerCount != 3 }) {
            source = try commitTriangulate().get().mesh
            guard source.vertices.elementsEqual(vertices, by: { $0.id == $1.id }) else {
                throw PolyCoreError.invalidOperation("The mesh could not be split into triangles.")
            }
        } else {
            source = self
        }
        let locals = source.vertices.map { basis.transpose * SIMD3<Double>(pgVec3d: $0.position) }
        let positions = locals.map { place($0, at: distance($0)) }

        var normals: [SIMD3<Float>]?
        let authored = UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue)
        if source.corners.contains(where: { $0.flags & authored != 0 }) {
            var indices: [UInt64: Int] = [:]
            for (i, vertex) in source.vertices.enumerated() { indices[vertex.id] = i }
            let step = max(path.length, 1e-3) * 1e-6
            normals = source.corners.map { corner in
                guard corner.flags & authored != 0, let index = indices[corner.vertexID] else { return .zero }
                let local = locals[index]
                let n = basis.transpose * SIMD3<Double>(Double(corner.splitNormal.x), Double(corner.splitNormal.y), Double(corner.splitNormal.z))
                let at = distance(local)
                let frame = path.frame(at: at)
                let (u, w) = section(frame)
                // The surface is longer outside a bend than inside. Turning a normal by the inverse
                // transpose of that stretch keeps it square to the surface.
                // Past the ends an open curve runs straight, so measure on this side of them.
                let onCurve = !path.closed && (0...path.length).contains(at)
                let from = onCurve ? max(0, at - step) : at - step, to = onCurve ? min(path.length, at + step) : at + step
                let along = (place(local, at: to) - place(local, at: from)) * (scale / (to - from))
                let volume = simd_dot(along, frame.tangent)
                var turned = frame.tangent * n.x + u * n.y + w * n.z
                if volume > 1e-6 {
                    turned = frame.tangent * n.x + simd_cross(w, along) * n.y + simd_cross(along, u) * n.z
                }
                return SIMD3<Float>(simd_normalize(turned))
            }
        }
        return try source.replacing(positions: positions, cornerNormals: normals).get()
    }

    /// The same mesh with new vertex positions and, where a corner has an authored normal, new normals.
    internal func replacing(positions: [SIMD3<Double>], cornerNormals: [SIMD3<Float>]?) -> Result<MeshHandle, PolyCoreError> {
        guard let cornerNormals else { return rebuildingWithPositions(positions) }
        var output: PGMeshRef?
        var list = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&list) }
        let points = positions.map(\.pgVec3d), normals = cornerNormals.map { PGVec3f(x: $0.x, y: $0.y, z: $0.z) }
        let status = pg_mesh_replace_positions_and_normals(rawRef, points, points.count, normals, normals.count, &output, &list)
        guard status == PG_OK, let mesh = output else {
            return .failure(makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "Invalid vertex positions"))
        }
        return .success(MeshHandle(takingOwnership: mesh))
    }

    func curveArrayLayout(on path: CurvePath, settings: CurveArraySettings) throws -> CurveArraySettings.Layout {
        let box = bounds
        guard vertexCount > 0, box.isValid else { throw PolyCoreError.invalidOperation("The mesh has no points to repeat.") }
        let axis = settings.axis.unitVector
        return try settings.layout(length: path.length, closed: path.closed,
                                   extent: simd_dot(box.min, axis)...simd_dot(box.max, axis))
    }

    /// Repeat the mesh along the path. Copies are rigid, turned to follow it.
    /// They keep every attribute that a straight array keeps.
    func repeating(along path: CurvePath, settings: CurveArraySettings, layout: CurveArraySettings.Layout,
                   maxTriangles: UInt64) throws -> MeshHandle {
        let basis = settings.axis.curveBasis
        let roll = settings.rollDegrees * .pi / 180
        let c = cos(roll), s = sin(roll)
        func placement(_ copy: Int) -> simd_double4x4 {
            let frame = path.frame(at: layout.first + layout.pitch * Double(copy))
            let u = frame.normal * c + frame.binormal * s, w = frame.binormal * c - frame.normal * s
            let turn = simd_double3x3(frame.tangent, u, w) * basis.transpose
            let origin = frame.position - frame.tangent * layout.reference
            return simd_double4x4(SIMD4(turn.columns.0, 0), SIMD4(turn.columns.1, 0), SIMD4(turn.columns.2, 0), SIMD4(origin, 1))
        }
        // Copy 0 keeps the source records, so move the source first and place the others from there.
        let base = placement(0)
        let first = try applyTransform(base).get().mesh
        let undo = base.inverse
        var matrices = [matrix_identity_double4x4.pgMat4d]
        matrices.reserveCapacity(layout.count)
        for copy in 1..<max(1, layout.count) where layout.count > 1 { matrices.append((placement(copy) * undo).pgMat4d) }
        var output: PGMeshRef?
        var list = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&list) }
        let status = withExtendedLifetime(first) {
            pg_modifier_array_placements(first.rawRef, matrices, UInt32(matrices.count), maxTriangles, &output, &list)
        }
        guard status == PG_OK, let mesh = output else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "Array along a curve failed")
        }
        return MeshHandle(takingOwnership: mesh)
    }
}
