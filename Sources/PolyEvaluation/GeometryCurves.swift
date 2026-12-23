import Foundation
import PolyCore
import simd

/// The curves flowing between nodes. Each keeps its exact source until a node
/// needs points, so an unedited circle is still a circle at Curve to Mesh.
struct GeometryCurveSet: Sendable {
    static let splineLimit = 4096
    static let pointLimit = 262_144
    var splines: [CurveSource]

    init(_ splines: [CurveSource]) throws {
        guard splines.count <= Self.splineLimit,
              splines.reduce(0, { $0 + $1.points.count }) <= Self.pointLimit else {
            throw PolyCoreError.geometryFailure(status: .limitExceeded,
                message: "Too many curves. Use at most \(Self.splineLimit) curves with \(Self.pointLimit) points in all.", diagnostics: [])
        }
        for spline in splines { try spline.validate() }
        self.splines = splines
    }

    static func line(from start: SIMD3<Double>, to end: SIMD3<Double>, radius: Double) throws -> Self {
        guard simd_distance(start, end) > 1e-6 else {
            throw PolyCoreError.invalidOperation("The start and end of a curve line are the same.")
        }
        return try Self([CurveSource(points: [CurvePoint(start), CurvePoint(end)], bevelRadius: radius)])
    }

    static func circle(radius: Double, thickness: Double, flat: Bool) throws -> Self {
        var source = CurveSource.circle(radius: radius)
        source.bevelRadius = thickness
        if flat { source = try source.transformed(by: simd_double4x4(simd_quatd(angle: -.pi / 2, axis: SIMD3(1, 0, 0))), keepingTurn: false) }
        return try Self([source])
    }

    func resampled(count: Int?, length: Double) throws -> Self {
        var total = 0
        return try Self(splines.map { spline in
            try Task.checkCancellation()
            let closed = spline.closed
            let measured = try count == nil ? spline.measuredLength() : 0
            let ideal = count.map(Double.init) ?? (measured / length).rounded() + (closed ? 0 : 1)
            let least = closed ? 3 : 2
            guard ideal <= 4096 else { throw PolyCoreError.invalidOperation("Use a longer spacing. One curve holds at most 4096 points.") }
            let n = max(least, Int(ideal))
            total += n
            guard total <= Self.pointLimit else {
                throw PolyCoreError.geometryFailure(status: .limitExceeded, message: "Too many curve points. Use fewer points.", diagnostics: [])
            }
            let steps = Double(closed ? n : n - 1)
            return try spline.polyline(at: (0..<n).map { min(1, Double($0) / steps) }, cyclic: closed)
        })
    }

    func trimmed(start: Double, end: Double, meters: Bool) throws -> Self {
        guard end > start else { throw PolyCoreError.invalidOperation("The end of a trimmed curve must come after its start.") }
        var kept: [CurveSource] = []
        for spline in splines {
            try Task.checkCancellation()
            let length = try meters ? spline.measuredLength() : 1
            let a = start / length, b = min(1, end / length)
            // A curve that ends before the start has nothing left to keep.
            guard b - a > 1e-9 else { continue }
            kept.append(try spline.trimmed(from: a, to: b))
        }
        guard !kept.isEmpty else { throw PolyCoreError.invalidOperation("Trimming leaves nothing of the curve. Move the start or the end.") }
        return try Self(kept)
    }

    /// One row per curve point, for fields. Parameter runs from 0 to 1 along each curve.
    struct Rows {
        var positions: [SIMD3<Double>] = []
        var ids: [UInt64] = []
        var tangents: [SIMD3<Double>] = []
        var parameters: [Double] = []
    }

    func rows(namespace: UInt64) throws -> Rows {
        var rows = Rows()
        for (i, spline) in splines.enumerated() {
            let parent = RenderPlacement.child(UInt64(i), of: namespace)
            let frames = try spline.frames(samplesPerSegment: 1)
            let length = frames.last!.distance
            for (j, point) in spline.points.enumerated() {
                rows.positions.append(point.position)
                rows.ids.append(RenderPlacement.child(UInt64(j), of: parent))
                rows.tangents.append(frames[j].tangent)
                rows.parameters.append(frames[j].distance / length)
            }
        }
        return rows
    }

    /// Fields read one value per point, so curved segments become points first.
    func settingRadius(_ radius: Double, fields: GeometryFieldProgram?, node: GeometryNode,
                       evaluate: (GeometryFieldProgram, Rows) throws -> GeometryFieldResult) throws -> Self {
        guard let fields else {
            return try Self(splines.map { spline in
                var result = spline
                result.bevelRadius = radius
                for i in result.points.indices { result.points[i].radius = 1 }
                result.taperStart = 1
                result.taperEnd = 1
                return result
            })
        }
        let flat = try Self(splines.map { try $0.flattened() })
        let rows = try flat.rows(namespace: RenderPlacement.namespace(node.id))
        let result = try evaluate(fields, rows)
        let chosen = result.selection, values = result.numbers("radius")
        var row = 0
        return try Self(flat.splines.map { spline in
            var copy = spline
            copy.bevelRadius = 1
            for i in copy.points.indices {
                defer { row += 1 }
                let value = chosen?[row] == false ? spline.bevelRadius * spline.points[i].radius : values?[row] ?? radius
                guard value.isFinite, value > 1e-9 else {
                    throw PolyCoreError.invalidOperation("The radius field on “\(node.name)” must stay above zero.")
                }
                copy.points[i].radius = value
            }
            return copy
        })
    }

    func points(count: Int?, length: Double, upright: Bool, namespace: UInt64, budget: inout Int) throws -> [EvaluatedPointInstance] {
        var result: [EvaluatedPointInstance] = []
        for (i, spline) in splines.enumerated() {
            let path = try CurvePath(spline)
            let parent = RenderPlacement.child(UInt64(i), of: namespace)
            let ideal = count.map(Double.init) ?? max(path.closed ? 1 : 0, (path.length / length).rounded()) + (path.closed ? 0 : 1)
            guard ideal <= Double(min(budget, GeometryInstanceSet.limit)) else {
                throw PolyCoreError.geometryFailure(status: .limitExceeded,
                    message: "Too many points on the curve. Use fewer points or a longer spacing.", diagnostics: [])
            }
            let n = max(1, Int(ideal))
            budget -= n
            let step = path.length / Double(path.closed ? n : max(1, n - 1))
            for j in 0..<n {
                if j & 4095 == 0 { try Task.checkCancellation() }
                let distance = Double(j) * step
                let frame = path.frame(at: distance)
                var point: EvaluatedPointInstance
                let turn: simd_quatd
                if upright {
                    // Local X runs along the curve on the ground. A vertical stretch keeps the frame's side direction.
                    var along = SIMD3(frame.tangent.x, 0, frame.tangent.z)
                    if simd_length(along) < 1e-6 { along = SIMD3(frame.normal.x, 0, frame.normal.z) }
                    let angle = atan2(-along.z, along.x)
                    turn = simd_quatd(angle: angle, axis: SIMD3(0, 1, 0))
                    point = .init(position: frame.position, normal: SIMD3(0, 1, 0), rotationY: angle, scale: 1)
                } else {
                    turn = simd_quatd(simd_double3x3(frame.tangent, frame.normal, frame.binormal))
                    point = .init(position: frame.position, normal: frame.normal, rotationY: 0, scale: 1)
                }
                point.curve = .init(turn: Quatd(x: turn.imag.x, y: turn.imag.y, z: turn.imag.z, w: turn.real),
                                    tangent: frame.tangent, parameter: min(1, distance / path.length))
                point.stableID = RenderPlacement.child(UInt64(j), of: parent)
                result.append(point)
            }
        }
        return result
    }

    struct Sweep {
        var sides = 12
        var capEnds = true
        var scaleProfile = false
        var smooth = true
        var materialSlot = 0
    }

    /// Profile X points right and Y points up when looking along the curve.
    func mesh(profile: Self?, options: Sweep, id: MeshID, maxTriangles: Int) throws -> MeshHandle {
        struct Section { let points: [SIMD3<Double>]; let u: [Float]; let closed: Bool; let round: Bool }
        let sections: [Section]
        if let profile {
            sections = try profile.splines.map { spline in
                var rings = try spline.frames()
                let length = rings.last!.distance
                let closed = spline.closed
                var u = rings.map { Float($0.distance / length) }
                if closed { rings.removeLast() }
                var points = rings.map { SIMD3($0.position.x, $0.position.y, -$0.position.z) }
                // Faces look outward whichever way the profile was drawn.
                if closed {
                    var area = 0.0
                    for (a, b) in zip(points, points.dropFirst() + points.prefix(1)) { area += a.x * b.y - b.x * a.y }
                    if area > 0 {
                        points = points.prefix(1) + points.dropFirst().reversed()
                        u = u.reversed().map { 1 - $0 }
                    }
                }
                return Section(points: points, u: u, closed: closed, round: false)
            }
        } else {
            let n = options.sides
            sections = [Section(points: (0..<n).map { i in
                let angle = 2 * Double.pi * Double(i) / Double(n)
                return SIMD3(sin(angle), cos(angle), 0)
            }, u: (0...n).map { Float($0) / Float(n) }, closed: true, round: true)]
        }
        var positions: [SIMD3<Double>] = [], counts: [UInt32] = [], indices: [UInt32] = [], uv: [SIMD2<Float>] = []
        var smooth: [Int] = []
        var triangles = 0
        for spline in splines {
            var rings = try spline.frames()
            let closed = spline.closed
            if closed { rings.removeLast() }
            let spans = closed ? rings.count : rings.count - 1
            for section in sections {
                try Task.checkCancellation()
                let n = section.points.count, columns = section.closed ? n : n - 1
                let caps = options.capEnds && !closed && section.closed
                let (body, overflow) = (spans * 2).multipliedReportingOverflow(by: columns)
                triangles += overflow ? maxTriangles : body + (caps ? 2 * (n - 2) : 0)
                guard triangles <= maxTriangles, positions.count + rings.count * n <= 8_000_000 else {
                    throw PolyCoreError.geometryFailure(status: .limitExceeded,
                        message: "The swept curve is too detailed. Resample the curve or use a simpler profile.", diagnostics: [])
                }
                let base = positions.count
                for ring in rings {
                    let scale = section.round || options.scaleProfile ? ring.radius : 1
                    for p in section.points {
                        positions.append(ring.position + (ring.binormal * p.x + ring.normal * p.y + ring.tangent * p.z) * scale)
                    }
                }
                func at(_ row: Int, _ column: Int) -> UInt32 { UInt32(base + row % rings.count * n + column % n) }
                for i in 0..<spans {
                    let v0 = Float(i) / Float(spans), v1 = Float(i + 1) / Float(spans)
                    for j in 0..<columns {
                        if options.smooth { smooth.append(counts.count) }
                        counts.append(4)
                        indices += [at(i, j), at(i, j + 1), at(i + 1, j + 1), at(i + 1, j)]
                        uv += [SIMD2(section.u[j], v0), SIMD2(section.u[j + 1], v0), SIMD2(section.u[j + 1], v1), SIMD2(section.u[j], v1)]
                    }
                }
                guard caps else { continue }
                var low = SIMD2<Double>(repeating: .infinity), high = -low
                for p in section.points { low = simd_min(low, SIMD2(p.x, p.y)); high = simd_max(high, SIMD2(p.x, p.y)) }
                let extent = max((high - low).max(), 1e-12)
                for row in [0, rings.count - 1] {
                    counts.append(UInt32(n))
                    for k in 0..<n {
                        let j = row == 0 ? n - 1 - k : k
                        indices.append(at(row, j))
                        uv.append(SIMD2<Float>((SIMD2(section.points[j].x, section.points[j].y) - low) / extent))
                    }
                }
            }
        }
        guard !counts.isEmpty else { return .empty(id: id) }
        return try GeometryNodeEvaluator.buildValidatedMesh(
            id: id, positions: positions, faceCornerCounts: counts, faceVertexIndices: indices, cornerUVs: uv,
            faceMaterialSlots: Array(repeating: UInt32(options.materialSlot), count: counts.count), smoothFaceIndices: smooth).get()
    }

    /// Follow chosen edges from every end and junction, then around the loops that are left.
    static func edges(of mesh: MeshHandle, selection: [Bool]?, radius: Double) throws -> Self {
        let edges = mesh.edges
        var links: [UInt64: [(edge: Int, vertex: UInt64)]] = [:]
        var order: [UInt64] = []
        for (i, edge) in edges.enumerated() where selection?[i] != false {
            for (a, b) in [(edge.v0, edge.v1), (edge.v1, edge.v0)] {
                if links[a] == nil { order.append(a) }
                links[a, default: []].append((i, b))
            }
        }
        guard !order.isEmpty else { throw PolyCoreError.invalidOperation("No edges are selected to turn into curves.") }
        var used = Set<Int>()
        var chains: [(ids: [UInt64], closed: Bool)] = []
        func walk(_ start: UInt64, _ first: (edge: Int, vertex: UInt64)) {
            var ids = [start], step = first
            used.insert(step.edge)
            while true {
                if step.vertex == start { chains.append((ids, ids.count > 2)); return }
                ids.append(step.vertex)
                guard let next = links[step.vertex], next.count == 2,
                      let onward = next.first(where: { !used.contains($0.edge) }) else { break }
                used.insert(onward.edge)
                step = onward
            }
            chains.append((ids, false))
        }
        for vertex in order where links[vertex]!.count != 2 {
            for link in links[vertex]! where !used.contains(link.edge) { walk(vertex, link) }
        }
        for vertex in order {
            for link in links[vertex]! where !used.contains(link.edge) { walk(vertex, link) }
        }
        guard chains.count <= splineLimit else {
            throw PolyCoreError.geometryFailure(status: .limitExceeded,
                message: "These edges make \(chains.count) curves. Select fewer edges, at most \(splineLimit) curves.", diagnostics: [])
        }
        func point(_ id: UInt64) throws -> CurvePoint {
            guard let i = mesh.index(ofVertex: id) else { throw PolyCoreError.invalidOperation("A selected edge has no point.") }
            return CurvePoint(SIMD3(pgVec3d: mesh.vertices[i].position))
        }
        var splines: [CurveSource] = []
        for chain in chains {
            let points = try chain.ids.map(point)
            if chain.closed, points.count <= 4096 {
                splines.append(CurveSource(points: points, cyclic: true, bevelRadius: radius))
                continue
            }
            // A longer chain becomes several curves that share their ends.
            let all = chain.closed ? points + [points[0]] : points
            var start = 0
            while start < all.count - 1 {
                let end = min(all.count - 1, start + 4095)
                splines.append(CurveSource(points: Array(all[start...end]), bevelRadius: radius))
                start = end
            }
        }
        return try Self(splines)
    }
}
