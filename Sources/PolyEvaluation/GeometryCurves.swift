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

    // The display polyline includes the closing vertex. Emit that vertex once.
    // Blender counts whole intervals plus one even on closed splines. Match its
    // single-precision chord sums near integer spacing thresholds.
    private static func samples(_ vertexCount: Int, position: (Int) -> SIMD3<Double>, cyclic: Bool,
                                spacing: Double?, limit: Int, emit: (Int, Int, Int, Double, Double) -> Void) throws -> Int {
        guard vertexCount >= 2 else { throw PolyCoreError.invalidOperation("A curve needs two points.") }
        var distances: [Float] = [0]
        distances.reserveCapacity(vertexCount)
        for i in 1..<vertexCount {
            if i & 4095 == 0 { try Task.checkCancellation() }
            let span = simd_distance(SIMD3<Float>(position(i)), SIMD3<Float>(position(i - 1)))
            let next = distances[i - 1] + span
            guard next.isFinite, next > distances[i - 1] else {
                throw PolyCoreError.invalidOperation("Two curve samples coincide at this precision. Separate the points or reduce resolution.")
            }
            distances.append(next)
        }
        let total = distances.last!
        let count = spacing.map { (total / Float($0)).rounded(.down) + 1 } ?? Float(vertexCount - (cyclic ? 1 : 0))
        guard count >= 1, count <= Float(limit) else {
            throw PolyCoreError.geometryFailure(status: .limitExceeded,
                message: "Too many curve samples. Lower resolution or increase Length.", diagnostics: [])
        }
        let n = Int(count)
        let step = total / Float(cyclic ? n : max(1, n - 1))
        var high = 1
        for j in 0..<n {
            if j & 4095 == 0 { try Task.checkCancellation() }
            if spacing == nil {
                emit(j, j, j, 0, Double(distances[j] / total))
            } else {
                let distance = !cyclic && j > 0 && j == n - 1 ? total : min(total, Float(j) * step)
                while high < distances.count - 1 && distances[high] < distance { high += 1 }
                let t = (distance - distances[high - 1]) / (distances[high] - distances[high - 1])
                emit(j, high - 1, high, Double(t), Double(distance / total))
            }
        }
        return n
    }

    func resampled(count: Int?, length: Double, mode: String = "count") throws -> Self {
        var total = 0
        return try Self(splines.map { spline in
            try Task.checkCancellation()
            let closed = spline.closed
            if mode == "evaluated" || mode == "blenderLength" {
                var points = [CurvePoint]()
                let vertices = try spline.evaluatedVertices()
                total += try Self.samples(vertices.count, position: { vertices[$0].position }, cyclic: closed,
                                          spacing: mode == "evaluated" ? nil : length,
                                          limit: min(4096, Self.pointLimit - total)) { _, lo, hi, t, _ in
                    let a = vertices[lo], b = vertices[hi]
                    points.append(CurvePoint(a.position + (b.position - a.position) * t,
                                             radius: a.radius + (b.radius - a.radius) * t,
                                             tilt: a.tilt + (b.tilt - a.tilt) * t))
                }
                guard points.count >= (closed ? 3 : 2) else {
                    throw PolyCoreError.invalidOperation("Use a shorter Length. A polyline needs two points, or three for a loop.")
                }
                return CurveSource(points: points, cyclic: closed, bevelRadius: 1,
                                   profileSides: spline.profileSides, capEnds: spline.capEnds)
            }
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
        let kept = try pieces(start: start, end: end, meters: meters).map { try splines[$0.curve].trimmed(from: $0.start, to: $0.end) }
        guard !kept.isEmpty else { throw PolyCoreError.invalidOperation("Trimming leaves nothing of the curve. Move the start or the end.") }
        return try Self(kept)
    }

    /// One row per curve point, for fields. Parameter runs from 0 to 1 along each curve.
    struct Rows {
        var positions: [SIMD3<Double>] = []
        var ids: [UInt64] = []
        var tangents: [SIMD3<Double>] = []
        var parameters: [Double] = []
        var spots: [CurveSpot] = []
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
                rows.spots.append(.init(curve: i, parameter: frames[j].distance / length))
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

    // Poly splines bisect the directions at a corner, independent of edge length.
    // A closed frame list repeats the first vertex at the end.
    private static func polyTangent(_ frames: [CurveSource.Frame], _ i: Int, closed: Bool) -> SIMD3<Double> {
        let last = frames.count - 1
        let here = frames[i].position
        if !closed && i == 0 { return simd_normalize(frames[1].position - here) }
        if !closed && i == last { return simd_normalize(here - frames[last - 1].position) }
        let before = i == 0 ? last - 1 : i - 1
        let after = i == last ? 1 : i + 1
        let sum = simd_normalize(here - frames[before].position) + simd_normalize(frames[after].position - here)
        return simd_length_squared(sum) > 1e-18 ? simd_normalize(sum) : frames[i].tangent
    }

    func points(count: Int?, length: Double, mode: String = "count", upright: Bool, namespace: UInt64, budget: inout Int) throws -> [EvaluatedPointInstance] {
        var result: [EvaluatedPointInstance] = []
        for (i, spline) in splines.enumerated() {
            let parent = RenderPlacement.child(UInt64(i), of: namespace)
            func append(_ j: Int, _ position: SIMD3<Double>, _ tangent: SIMD3<Double>, _ normal: SIMD3<Double>, _ parameter: Double) {
                var point: EvaluatedPointInstance
                let turn: simd_quatd
                if upright {
                    // Local X runs along the curve on the ground. A vertical stretch keeps the frame's side direction.
                    var along = SIMD3(tangent.x, 0, tangent.z)
                    if simd_length(along) < 1e-6 { along = SIMD3(normal.x, 0, normal.z) }
                    let angle = atan2(-along.z, along.x)
                    turn = simd_quatd(angle: angle, axis: SIMD3(0, 1, 0))
                    point = .init(position: position, normal: SIMD3(0, 1, 0), rotationY: angle, scale: 1)
                } else {
                    turn = simd_quatd(simd_double3x3(tangent, normal, simd_cross(tangent, normal)))
                    point = .init(position: position, normal: normal, rotationY: 0, scale: 1)
                }
                point.curve = .init(turn: Quatd(x: turn.imag.x, y: turn.imag.y, z: turn.imag.z, w: turn.real),
                                    tangent: tangent, parameter: parameter)
                point.stableID = RenderPlacement.child(UInt64(j), of: parent)
                result.append(point)
            }
            if mode == "evaluated" || mode == "blenderLength" {
                let frames = try spline.frames()
                let closed = spline.closed
                let n = try Self.samples(frames.count, position: { frames[$0].position }, cyclic: closed,
                                         spacing: mode == "evaluated" ? nil : length,
                                         limit: min(budget, GeometryInstanceSet.limit)) { j, lo, hi, t, fraction in
                    let a = frames[lo], b = frames[hi]
                    // Adjust the endpoint frames before interpolation. On a hairpin
                    // the original interpolated tangent can be opposite the blended
                    // bisectors, leaving the rotation axis (and roll) undefined.
                    func axes(_ index: Int) -> (tangent: SIMD3<Double>, normal: SIMD3<Double>) {
                        let frame = frames[index]
                        guard spline.basis == .poly else { return (frame.tangent, frame.normal) }
                        let along = Self.polyTangent(frames, index, closed: closed)
                        return (along, simd_quatd(from: frame.tangent, to: along).act(frame.normal))
                    }
                    let left = axes(lo)
                    var tangent = left.tangent, normal = left.normal
                    if t != 0 {
                        let right = axes(hi)
                        let start = simd_double3x3(left.tangent, left.normal, simd_cross(left.tangent, left.normal))
                        let end = simd_double3x3(right.tangent, right.normal, simd_cross(right.tangent, right.normal))
                        let turn = simd_slerp(simd_quatd(start), simd_quatd(end), t)
                        tangent = turn.act([1, 0, 0])
                        normal = turn.act([0, 1, 0])
                        if spline.basis == .poly {
                            // Blender blends tangents linearly before normalization.
                            let direction = left.tangent + (right.tangent - left.tangent) * t
                            if simd_length_squared(direction) > 1e-18 {
                                let forward = simd_normalize(direction)
                                normal = simd_quatd(from: tangent, to: forward).act(normal)
                                tangent = forward
                            }
                        }
                    }
                    append(j, a.position + (b.position - a.position) * t, tangent, normal, fraction)
                }
                budget -= n
                continue
            }
            let path = try CurvePath(spline)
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
                append(j, frame.position, frame.tangent, frame.normal, min(1, distance / path.length))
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
        let sections = try profile.map { try $0.splines.map(CurveSweep.Section.init(path:)) } ?? [.circle(sides: options.sides)]
        var sweep = CurveSweep.Options()
        sweep.capEnds = options.capEnds
        sweep.scaleSections = options.scaleProfile
        sweep.maxFaceTriangles = maxTriangles
        let made = try CurveSweep.surface(along: splines, sections: sections, options: sweep)
        guard !made.counts.isEmpty else { return .empty(id: id) }
        return try GeometryNodeEvaluator.buildValidatedMesh(
            id: id, positions: made.positions, faceCornerCounts: made.counts, faceVertexIndices: made.indices, cornerUVs: made.uv,
            faceMaterialSlots: Array(repeating: UInt32(options.materialSlot), count: made.counts.count),
            smoothFaceIndices: options.smooth ? made.body.flatMap { Array($0) } : []).get()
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
