import CoreGraphics
import Foundation
import PolyGeometry
import simd

/// The active UV map of one mesh, seen as points and pieces. A point is every face corner that shares a mesh vertex, a piece and
/// a place, so moving a point never tears the piece. Immutable, so it can be read from any thread.
public final class UVLayout: @unchecked Sendable {
    public let mesh: MeshHandle
    let ref: PGUVLayoutRef
    public let points: [SIMD2<Float>]
    /// The point of each face corner, in corner order.
    public let cornerPoints: [UInt32]
    /// The piece of each face, in face order.
    public let facePieces: [UInt32]
    public let pieceCount: Int
    let flags: [UInt8]
    let twins: [UInt32]
    let joined: [UInt8]
    let next: [UInt32]
    /// First corner of each face, and one past the last.
    public let faceStarts: [Int]
    let cornerFaces: [UInt32]
    /// One entry per line on the canvas: the two points, and whether it lies on the outline of a piece.
    public let lines: [(a: UInt32, b: UInt32, border: Bool)]
    /// The face corner that each line starts at.
    let lineCorners: [UInt32]

    public init(_ mesh: MeshHandle) throws {
        var made: PGUVLayoutRef?
        var list = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&list) }
        let status = pg_uv_layout_create(mesh.rawRef, &made, &list)
        guard status == PG_OK, let made else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "The UV map could not be read")
        }
        self.mesh = mesh
        ref = made
        let points = pg_uv_layout_point_count(made), corners = mesh.cornerCount
        func copy<T>(_ pointer: UnsafePointer<T>?, _ count: Int) -> [T] { Array(UnsafeBufferPointer(start: pointer, count: pointer == nil ? 0 : count)) }
        if let rawPts = pg_uv_layout_points(made), points > 0 {
            self.points = [SIMD2<Float>](unsafeUninitializedCapacity: points) { buf, initialized in
                precondition(MemoryLayout<SIMD2<Float>>.stride == MemoryLayout<PGVec2f>.stride)
                memcpy(buf.baseAddress!, rawPts, points * MemoryLayout<PGVec2f>.stride)
                initialized = points
            }
        } else {
            self.points = []
        }
        flags = copy(pg_uv_layout_point_flags(made), points)
        let cornerPoints = copy(pg_uv_layout_corner_points(made), corners)
        self.cornerPoints = cornerPoints
        facePieces = copy(pg_uv_layout_face_pieces(made), mesh.faceCount)
        pieceCount = pg_uv_layout_piece_count(made)
        let twins = copy(pg_uv_layout_corner_twins(made), corners), joined = copy(pg_uv_layout_corner_joined(made), corners)
        self.twins = twins
        self.joined = joined
        var next = [UInt32](repeating: 0, count: corners), starts = [Int](), owner = [UInt32](repeating: 0, count: corners)
        starts.reserveCapacity(mesh.faceCount + 1)
        var lines = [(a: UInt32, b: UInt32, border: Bool)]()
        lines.reserveCapacity(corners)
        var lineCorners = [UInt32]()
        lineCorners.reserveCapacity(corners)
        for (index, face) in mesh.faces.enumerated() {
            let start = Int(face.cornerStart), count = Int(face.cornerCount)
            starts.append(start)
            for k in 0..<count {
                let c = start + k, n = start + (k + 1) % count
                next[c] = UInt32(n)
                owner[c] = UInt32(index)
                if joined[c] == 0 || twins[c] > UInt32(c) {
                    lines.append((cornerPoints[c], cornerPoints[n], joined[c] == 0))
                    lineCorners.append(UInt32(c))
                }
            }
        }
        starts.append(corners)
        self.next = next
        faceStarts = starts
        cornerFaces = owner
        self.lines = lines
        self.lineCorners = lineCorners
    }

    deinit { pg_uv_layout_free(ref) }

    public func isPinned(_ point: Int) -> Bool { flags[point] & UInt8(PG_UV_POINT_PINNED.rawValue) != 0 }
    public func isBorder(_ point: Int) -> Bool { flags[point] & UInt8(PG_UV_POINT_BORDER.rawValue) != 0 }
    public var hasPins: Bool { flags.contains { $0 & UInt8(PG_UV_POINT_PINNED.rawValue) != 0 } }

    func corners(of face: Int) -> Range<Int> {
        let start = faceStarts[face]
        return start..<(start + Int(mesh.faces[face].cornerCount))
    }

    /// Coordinates for every corner. Corners of points that did not move keep their exact value.
    func coordinates(_ moved: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let records = mesh.corners
        return records.indices.map { c in
            let p = Int(cornerPoints[c])
            return moved[p] == points[p] ? SIMD2(records[c].uv.x, records[c].uv.y) : moved[p]
        }
    }

    public func mesh(withPoints moved: [SIMD2<Float>]) throws -> MeshHandle {
        guard moved.count == points.count else { throw PolyCoreError.invalidOperation("The UV map changed. Try again.") }
        return moved == points ? mesh : try mesh.replacingActiveUVs(coordinates(moved))
    }

    // MARK: - Selection

    /// One flag per point.
    public func marks(_ cornerIDs: Set<UInt64>) -> [Bool] {
        var result = [Bool](repeating: false, count: points.count)
        guard !cornerIDs.isEmpty else { return result }
        for (c, record) in mesh.corners.enumerated() where cornerIDs.contains(record.id) { result[Int(cornerPoints[c])] = true }
        return result
    }

    public func cornerIDs(_ marks: [Bool]) -> Set<UInt64> {
        var ids = Set<UInt64>()
        for (c, record) in mesh.corners.enumerated() where marks[Int(cornerPoints[c])] { ids.insert(record.id) }
        return ids
    }

    public static func count(_ marks: [Bool]) -> Int {
        var n = 0
        for mark in marks where mark { n += 1 }
        return n
    }

    /// Middle of the box around the marked points.
    public static func center(of points: [SIMD2<Float>], marks: [Bool]) -> SIMD2<Float>? {
        bounds(of: points, marks: marks).map { ($0.min + $0.max) * 0.5 }
    }

    public static func bounds(of points: [SIMD2<Float>], marks: [Bool]) -> (min: SIMD2<Float>, max: SIMD2<Float>)? {
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        for i in points.indices where marks[i] { lo = simd_min(lo, points[i]); hi = simd_max(hi, points[i]) }
        return lo.x <= hi.x ? (lo, hi) : nil
    }

    /// The line nearest to a place, by index.
    public func line(near place: SIMD2<Float>, radius: Float) -> Int? {
        var best = radius * radius, found: Int?
        for (index, line) in lines.enumerated() {
            let a = points[Int(line.a)], b = points[Int(line.b)]
            if min(a.x, b.x) - radius > place.x || max(a.x, b.x) + radius < place.x ||
                min(a.y, b.y) - radius > place.y || max(a.y, b.y) + radius < place.y { continue }
            let d = b - a, size = simd_length_squared(d)
            let t = size > 0 ? min(1, max(0, simd_dot(place - a, d) / size)) : 0
            let distance = simd_distance_squared(a + d * t, place)
            if distance < best { best = distance; found = index }
        }
        return found
    }

    /// Everything inside a box or a lasso, in UV space. Points count when inside, edges when both ends are,
    /// faces when their middle is, and pieces as soon as one of their points is.
    public func selection(inside outline: [SIMD2<Float>], mode: UVPickMode) -> MeshComponentSelection {
        var result = MeshComponentSelection()
        guard outline.count >= 3 else { return result }
        let path = CGMutablePath()
        path.addLines(between: outline.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
        path.closeSubpath()
        let box = path.boundingBox
        func holds(_ p: SIMD2<Float>) -> Bool {
            let q = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
            return q.x >= box.minX && q.x <= box.maxX && q.y >= box.minY && q.y <= box.maxY && path.contains(q)
        }
        var marks = [Bool](repeating: false, count: points.count)
        switch mode {
        case .point:
            for i in points.indices { marks[i] = holds(points[i]) }
            result.corners = cornerIDs(marks)
        case .edge:
            let inside = points.map(holds)
            let records = mesh.corners
            for (index, line) in lines.enumerated() where inside[Int(line.a)] && inside[Int(line.b)] {
                marks[Int(line.a)] = true
                marks[Int(line.b)] = true
                result.edges.insert(records[Int(lineCorners[index])].edgeID)
            }
            result.corners = cornerIDs(marks)
        case .face, .island:
            let records = mesh.corners
            var chosen = [Bool](repeating: false, count: facePieces.count), pieces = [Bool](repeating: false, count: pieceCount)
            for f in chosen.indices {
                let range = corners(of: f)
                guard !range.isEmpty else { continue }
                if mode == .face {
                    var middle = SIMD2<Float>.zero
                    for c in range { middle += points[Int(cornerPoints[c])] }
                    chosen[f] = holds(middle / Float(range.count))
                } else if !pieces[Int(facePieces[f])] {
                    pieces[Int(facePieces[f])] = range.contains { holds(points[Int(cornerPoints[$0])]) }
                }
            }
            for (f, face) in mesh.faces.enumerated() where chosen[f] || (mode == .island && pieces[Int(facePieces[f])]) {
                result.faces.insert(face.id)
                for c in corners(of: f) { result.corners.insert(records[c].id) }
            }
            result.active = result.faces.min()
        }
        return result
    }

    /// The given mesh edges and the corners at their ends, on every side where both ends are marked.
    /// Sides of `dropped` edges with both ends in `droppedMarks` are left out.
    func sides(ofEdges edges: Set<UInt64>, within marks: [Bool], without dropped: Set<UInt64> = [], droppedMarks: [Bool] = []) -> (edges: Set<UInt64>, corners: Set<UInt64>) {
        let records = mesh.corners
        var ends = [Bool](repeating: false, count: points.count), kept = Set<UInt64>()
        for (index, line) in lines.enumerated() where marks[Int(line.a)] && marks[Int(line.b)] {
            let edge = records[Int(lineCorners[index])].edgeID
            guard edges.contains(edge), !(dropped.contains(edge) && droppedMarks[Int(line.a)] && droppedMarks[Int(line.b)]) else { continue }
            kept.insert(edge)
            ends[Int(line.a)] = true
            ends[Int(line.b)] = true
        }
        return (kept, cornerIDs(ends))
    }

    /// By line, whether it is one of the given mesh edges.
    public func lineMarks(_ edges: Set<UInt64>) -> [Bool] {
        let records = mesh.corners
        return lineCorners.map { edges.contains(records[Int($0)].edgeID) }
    }

    /// The other side of each selected outline edge, so that an artist sees what a stitch brings together.
    /// With `edges`, only those count, and a side that is selected too is still named. Without, it is left out, because
    /// points and faces often take in both sides and everything would be a partner.
    public func matchingLines(_ marks: [Bool], edges: Set<UInt64>? = nil) -> [(a: UInt32, b: UInt32)] {
        let records = mesh.corners
        var result = [(a: UInt32, b: UInt32)]()
        for c in cornerPoints.indices where joined[c] == 0 && twins[c] != .max && marks[Int(cornerPoints[c])] && marks[Int(cornerPoints[Int(next[c])])] {
            if let edges, !edges.contains(records[c].edgeID) { continue }
            let t = Int(twins[c]), a = cornerPoints[t], b = cornerPoints[Int(next[t])]
            if edges == nil, marks[Int(a)], marks[Int(b)] { continue }
            result.append((a, b))
        }
        return result
    }

    // MARK: - Stretch

    /// Per face. Area is log2 of the image detail against the average, angle runs from 0, kept, to 1, collapsed.
    public func stretch(_ kind: UVStretch, points moved: [SIMD2<Float>]? = nil) -> [Float] {
        let input = moved ?? points
        var values = [Float](repeating: 0, count: facePieces.count)
        guard input.count == points.count, !input.isEmpty else { return values }
        input.withUnsafeBufferPointer { buf in
            buf.withMemoryRebound(to: PGVec2f.self) { rebound in
                _ = pg_uv_layout_stretch(ref, rebound.baseAddress, kind == .angle, &values)
            }
        }
        return values
    }

    /// Eases the points under a round brush. `kept` points stay.
    public func relaxing(_ source: [SIMD2<Float>], at center: SIMD2<Float>, radius: Float, strength: Float, kept: [Bool]) -> [SIMD2<Float>] {
        guard source.count == points.count, kept.count == points.count else { return source }
        var result = source
        let ok = result.withUnsafeMutableBufferPointer { buf in
            buf.withMemoryRebound(to: PGVec2f.self) { rebound in
                kept.withUnsafeBufferPointer { keptBuf in
                    keptBuf.withMemoryRebound(to: UInt8.self) { fixed in
                        pg_uv_layout_relax_brush(ref, rebound.baseAddress, fixed.baseAddress, PGVec2f(x: center.x, y: center.y), radius, strength) == PG_OK
                    }
                }
            }
        }
        return ok ? result : source
    }
}

public enum UVStretch: String, CaseIterable, Sendable { case area, angle }

/// Flattens the free points towards their true shape while anchors stay. Use one solver from one thread at a time.
public final class UVSolver: @unchecked Sendable {
    public let layout: UVLayout
    private let ref: PGUVSolverRef
    /// Says which collapsed pieces were left alone, if any.
    public let note: String?

    /// `scales` lets a part grow or shrink to follow two or more anchors. Otherwise every part keeps its size.
    public init(_ layout: UVLayout, points: [SIMD2<Float>]? = nil, movable: [Bool], scales: Bool = false) throws {
        guard movable.count == layout.points.count, (points?.count ?? movable.count) == movable.count else {
            throw PolyCoreError.invalidOperation("The UV map changed. Try again.")
        }
        var made: PGUVSolverRef?
        var list = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&list) }
        let input = points ?? layout.points
        let status = input.withUnsafeBufferPointer { buf in
            buf.withMemoryRebound(to: PGVec2f.self) { rebound in
                movable.withUnsafeBufferPointer { movBuf in
                    movBuf.withMemoryRebound(to: UInt8.self) { movPtr in
                        pg_uv_solver_create(layout.ref, rebound.baseAddress, movPtr.baseAddress, scales, &made, &list)
                    }
                }
            }
        }
        guard status == PG_OK, let made else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "The UV points could not be relaxed")
        }
        self.layout = layout
        ref = made
        note = extractDiagnostics(list).first?.message
    }

    deinit { pg_uv_solver_free(ref) }

    /// Moves anchors.
    public func move(_ anchors: [UInt32], to places: [SIMD2<Float>]) throws {
        guard anchors.count == places.count else { throw PolyCoreError.invalidOperation("Give one place for each pin.") }
        let status = places.withUnsafeBufferPointer { buf in
            buf.withMemoryRebound(to: PGVec2f.self) { rebound in
                pg_uv_solver_move(ref, anchors, rebound.baseAddress, anchors.count)
            }
        }
        guard status == PG_OK else { throw makeGeometryError(status, diagnostics: [], fallback: "The pins could not be moved") }
    }

    /// Returns how far the last round still moved, in UV units.
    @discardableResult
    public func step(rounds: Int, inner: Int = 24, keepGoing: UVContinue? = nil) throws -> Double {
        var moved = 0.0
        let status = withContinue(keepGoing) { pg_uv_solver_step(ref, UInt32(clamping: rounds), UInt32(clamping: inner), $0, $1, &moved) }
        if status == PG_ERR_CANCELLED { throw CancellationError() }
        guard status == PG_OK else { throw makeGeometryError(status, diagnostics: [], fallback: "The UV points could not be relaxed") }
        return moved
    }

    /// With `guarded`, no face that faced the right way at the start comes out folded.
    public func points(guarded: Bool) -> [SIMD2<Float>] {
        let count = layout.points.count
        return [SIMD2<Float>](unsafeUninitializedCapacity: count) { buf, initialized in
            buf.withMemoryRebound(to: PGVec2f.self) { rebound in
                pg_uv_solver_read(ref, guarded, rebound.baseAddress)
            }
            initialized = count
        }
    }
}

/// Return false to stop long work.
public typealias UVContinue = @Sendable () -> Bool

func withContinue<T>(_ keepGoing: UVContinue?, _ body: (PGUVContinue?, UnsafeMutableRawPointer?) -> T) -> T {
    guard let keepGoing else { return body(nil, nil) }
    return withUnsafePointer(to: keepGoing) { pointer in
        body({ context in context!.assumingMemoryBound(to: UVContinue.self).pointee() }, UnsafeMutableRawPointer(mutating: pointer))
    }
}

public extension MeshHandle {
    /// Replaces the edit map only. Unlike a layer edit this works on a mesh with one plain map and leaves it plain.
    func replacingActiveUVs(_ coordinates: [SIMD2<Float>]) throws -> MeshHandle {
        var result: PGMeshRef?
        var list = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&list) }
        let status = coordinates.withUnsafeBufferPointer { buf in
            buf.withMemoryRebound(to: PGVec2f.self) { rebound in
                pg_uv_set_coordinates(rawRef, rebound.baseAddress, coordinates.count, &result, &list)
            }
        }
        guard status == PG_OK, let result else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(list), fallback: "The UV map could not be changed")
        }
        return MeshHandle(takingOwnership: result)
    }
}
