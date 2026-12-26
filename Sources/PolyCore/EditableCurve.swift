import Foundation
import simd

/// Position and Bézier handles are absolute local coordinates. Radius is a
/// multiplier on bevelRadius, tilt is a rotation around the tangent in radians.
public struct CurvePoint: Codable, Sendable, Hashable {
    public var position: SIMD3<Double>
    public var incoming: SIMD3<Double>?
    public var outgoing: SIMD3<Double>?
    public var weight: Double
    public var radius: Double
    public var tilt: Double
    /// How each handle behaves while the curve is edited. Nil on curves made before handle types: the handle stays where it is.
    /// Positions are always stored, so nothing that reads a curve needs these.
    public var incomingKind: CurveHandle?
    public var outgoingKind: CurveHandle?

    public init(_ position: SIMD3<Double>, incoming: SIMD3<Double>? = nil, outgoing: SIMD3<Double>? = nil,
                weight: Double = 1, radius: Double = 1, tilt: Double = 0,
                incomingKind: CurveHandle? = nil, outgoingKind: CurveHandle? = nil) {
        self.position = position
        self.incoming = incoming
        self.outgoing = outgoing
        self.weight = weight
        self.radius = radius
        self.tilt = tilt
        self.incomingKind = incomingKind
        self.outgoingKind = outgoingKind
    }
}

public enum CurveHandle: String, Codable, Sendable, CaseIterable { case free, aligned, smooth, straight }

public struct CurveSource: Codable, Sendable, Hashable {
    public enum Basis: String, Codable, Sendable, CaseIterable { case poly, bezier, nurbs }
    public enum Knots: String, Codable, Sendable, CaseIterable { case clamped, uniform }

    public var points: [CurvePoint]
    public var basis: Basis
    public var cyclic: Bool
    public var degree: Int
    public var knots: Knots
    public var resolution: Int
    public var bevelRadius: Double
    public var profileSides: Int
    public var taperStart: Double
    public var taperEnd: Double
    public var trimStart: Double
    public var trimEnd: Double
    public var capEnds: Bool
    public var fill: Bool
    /// The shape swept along the curve. Nil is a round tube with `profileSides` sides.
    public var profile: CurveProfile?

    public init(points: [CurvePoint], basis: Basis = .poly, cyclic: Bool = false, degree: Int = 3,
                knots: Knots = .clamped, resolution: Int = 12, bevelRadius: Double = 0.08,
                profileSides: Int = 12, taperStart: Double = 1, taperEnd: Double = 1,
                trimStart: Double = 0, trimEnd: Double = 1, capEnds: Bool = true, fill: Bool = false, profile: CurveProfile? = nil) {
        self.points = points
        self.basis = basis
        self.cyclic = cyclic
        self.degree = degree
        self.knots = knots
        self.resolution = resolution
        self.bevelRadius = bevelRadius
        self.profileSides = profileSides
        self.taperStart = taperStart
        self.taperEnd = taperEnd
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.capEnds = capEnds
        self.fill = fill
        self.profile = profile
    }

    /// Clockwise XY loop, so the local baseline normal of a label points out.
    public static func circle(radius: Double = 2) -> Self {
        let r = radius
        let handle = r * (4.0 / 3.0) * tan(Double.pi / 8)
        let points = [SIMD3<Double>(r, 0, 0), SIMD3(0, -r, 0), SIMD3(-r, 0, 0), SIMD3(0, r, 0)]
        return Self(points: points.map { position in
            let delta = SIMD3(position.y, -position.x, 0) * (handle / r)
            return CurvePoint(position, incoming: position - delta, outgoing: position + delta)
        }, basis: .bezier, cyclic: true, resolution: 24)
    }

    public func validate() throws {
        guard ((cyclic ? 3 : 2)...4096).contains(points.count),
              !fill || closed, (1...8).contains(degree), basis != .nurbs || points.count > degree,
              (1...128).contains(resolution), (3...128).contains(profileSides),
              (0...1).contains(trimStart), (0...1).contains(trimEnd), trimStart < trimEnd,
              [bevelRadius, taperStart, taperEnd].allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw PolyCoreError.invalidOperation("Check curve points, degree, resolution, bevel and trim range.")
        }
        if closed, taperStart != taperEnd {
            throw PolyCoreError.invalidOperation("Cyclic curves need equal taper values at their seam. Use point radii to vary thickness.")
        }
        let rings = segmentCount * (basis == .poly ? 1 : resolution) + 2
        guard !fill || rings - 2 <= 4096 else {
            throw PolyCoreError.invalidOperation("Reduce curve resolution to keep a single filled face at or below 4096 sides.")
        }
        try profile?.validate()
        guard rings * (profile?.sideCount ?? profileSides) <= 1_000_000 else {
            throw PolyCoreError.invalidOperation("Reduce resolution or profile sides to keep the sweep below one million vertices.")
        }
        for p in points {
            let values = [p.position, p.incoming, p.outgoing].compactMap { $0 }
            guard values.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }),
                  p.radius.isFinite, p.radius > 0, p.tilt.isFinite, p.weight.isFinite, p.weight > 0 else {
                throw PolyCoreError.invalidOperation("Curve coordinates and tilt must be finite. Weights and radii must be positive.")
            }
        }
    }

    var segmentCount: Int {
        if cyclic { return points.count }
        return points.count - (basis == .nurbs ? degree : 1)
    }

    private struct Value {
        let position: SIMD3<Double>
        let radius: Double
        let tilt: Double
    }

    /// Evaluate the rational spline in homogeneous coordinates with the same
    /// weights applied to radius and tilt. Cyclic curves have periodic knots.
    private func nurbs(at t: Double) -> Value {
        let spanCount = segmentCount
        let u = Double(degree) + t * Double(spanCount)
        let span = min(degree + spanCount - 1, Int(u))
        func knot(_ i: Int) -> Double {
            if cyclic || knots == .uniform { return Double(i) }
            return Double(min(max(i, degree), degree + spanCount))
        }
        var xyz: [SIMD4<Double>] = []
        var attributes: [SIMD2<Double>] = []
        for i in 0...degree {
            let p = points[(span - degree + i) % points.count]
            xyz.append(SIMD4(p.position * p.weight, p.weight))
            attributes.append(SIMD2(p.radius, p.tilt) * p.weight)
        }
        for r in 1...degree {
            for j in stride(from: degree, through: r, by: -1) {
                let i = span - degree + j
                let a = (u - knot(i)) / (knot(i + degree - r + 1) - knot(i))
                xyz[j] = xyz[j - 1] * (1 - a) + xyz[j] * a
                attributes[j] = attributes[j - 1] * (1 - a) + attributes[j] * a
            }
        }
        let q = xyz[degree]
        return Value(position: SIMD3(q.x, q.y, q.z) / q.w,
                     radius: attributes[degree].x / q.w, tilt: attributes[degree].y / q.w)
    }

    private func value(at t: Double) -> Value {
        if basis == .nurbs { return nurbs(at: t) }
        let u = t * Double(segmentCount)
        let i = min(segmentCount - 1, Int(u))
        let f = u - Double(i)
        let a = points[i], b = points[(i + 1) % points.count]
        func mix(_ p: SIMD3<Double>, _ q: SIMD3<Double>) -> SIMD3<Double> { p * (1 - f) + q * f }
        let position: SIMD3<Double>
        if basis == .bezier {
            let delta = (b.position - a.position) / 3
            let c = a.outgoing ?? (a.position + delta)
            let d = b.incoming ?? (b.position - delta)
            let middle = mix(c, d)
            position = mix(mix(mix(a.position, c), middle), mix(middle, mix(d, b.position)))
        } else {
            position = mix(a.position, b.position)
        }
        return Value(position: position, radius: a.radius * (1 - f) + b.radius * f,
                     tilt: a.tilt * (1 - f) + b.tilt * f)
    }

    /// The path at a curve parameter from 0 to 1, whatever the trim range.
    func location(at t: Double) -> SIMD3<Double> { value(at: t).position }

    /// Follow the native parameterization, independent of tessellation density.
    public func pointAndTangent(at time: Double) throws -> (point: SIMD3<Double>, tangent: SIMD3<Double>) {
        try validate()
        guard time.isFinite else { throw PolyCoreError.invalidOperation("Non-finite curve time.") }
        let fraction = closed ? time - floor(time) : min(1, max(0, time))
        let t = trimStart + (trimEnd - trimStart) * fraction
        let point = value(at: t).position
        let tangent = self.tangent(at: t)
        guard point.isFinite && tangent.isFinite else {
            throw PolyCoreError.invalidOperation("The path has a zero tangent or a non-finite point.")
        }
        return (point, tangent)
    }

    private func tangent(at t: Double) -> SIMD3<Double> {
        let step = 1e-6 / Double(segmentCount)
        let lo = t < step && cyclic ? 1 + t - step : max(0, t - step)
        let hi = t + step > 1 && cyclic ? t + step - 1 : min(1, t + step)
        return simd_normalize(value(at: hi).position - value(at: lo).position)
    }

    /// The middle direction of a corner. `tangent` leans to the longer side, and at a sharp corner beside
    /// a much longer side it can point backwards. Nil where the path turns straight back.
    private func cornerTangent(at t: Double) -> SIMD3<Double>? {
        let step = 1e-6 / Double(segmentCount), here = value(at: t).position
        let lo = t < step && cyclic ? 1 + t - step : max(0, t - step)
        let hi = t + step > 1 && cyclic ? t + step - 1 : min(1, t + step)
        let sides = [here - value(at: lo).position, value(at: hi).position - here].filter { simd_length_squared($0) > 0 }.map { simd_normalize($0) }
        let sum = sides.reduce(.zero, +)
        return simd_length(sum) > 1e-3 ? simd_normalize(sum) : nil
    }

    public struct Frame: Sendable {
        public let position: SIMD3<Double>
        public let tangent: SIMD3<Double>
        public let normal: SIMD3<Double>
        public let radius: Double
        public let distance: Double
        public var binormal: SIMD3<Double> { simd_cross(tangent, normal) }
    }

    /// A closed frame list repeats its first position at the end. Arc distance
    /// includes the closing segment and measures local-space meters. The sweep
    /// uses the display resolution. `samplesPerSegment` asks for another one.
    public func frames(samplesPerSegment: Int? = nil) throws -> [Frame] {
        try validate()
        // Curves that always worked keep their exact frames. Only the others get the corner tangents.
        if let frames = try frames(samplesPerSegment, evenCorners: false) ?? frames(samplesPerSegment, evenCorners: true) { return frames }
        throw PolyCoreError.invalidOperation("A curve segment collapsed or reversed. Check handles and resolution.")
    }

    private func displayParameters(_ samplesPerSegment: Int?) -> [Double] {
        let intervals = segmentCount * max(1, samplesPerSegment ?? (basis == .poly ? 1 : resolution))
        var parameters = [trimStart]
        for i in 1..<intervals {
            let t = Double(i) / Double(intervals)
            if t > trimStart && t < trimEnd { parameters.append(t) }
        }
        parameters.append(trimEnd)
        return parameters
    }

    /// Vertices at display resolution with taper baked into their absolute radii.
    /// Like frames(), this list includes the closing point of a cyclic spline.
    public func evaluatedVertices() throws -> [CurvePoint] {
        try validate()
        return displayParameters(nil).map { t in
            let sample = value(at: t)
            let radius = bevelRadius * sample.radius * (taperStart * (1 - t) + taperEnd * t)
            return CurvePoint(sample.position, radius: radius, tilt: sample.tilt)
        }
    }

    /// Nil when two neighbouring samples coincide or point in opposite directions.
    private func frames(_ samplesPerSegment: Int?, evenCorners: Bool) throws -> [Frame]? {
        let parameters = displayParameters(samplesPerSegment)
        var raw: [Frame] = []
        var twists: [Double] = []
        for t in parameters {
            let value = value(at: t)
            guard let tangent = evenCorners ? cornerTangent(at: t) : tangent(at: t) else { return nil }
            let normal: SIMD3<Double>
            var distance = 0.0
            if let prior = raw.last {
                let ds = simd_distance(prior.position, value.position)
                guard ds.isFinite, ds > 1e-9, simd_dot(prior.tangent, tangent) > -0.999999 else { return nil }
                distance = prior.distance + ds
                normal = simd_quatd(from: prior.tangent, to: tangent).act(prior.normal)
            } else {
                normal = Self.startNormal(tangent)
            }
            let radius = bevelRadius * value.radius * (taperStart * (1 - t) + taperEnd * t)
            guard radius.isFinite, radius > 1e-9, simd_length_squared(tangent).isFinite,
                  simd_length_squared(normal).isFinite, value.tilt.isFinite else {
                throw PolyCoreError.invalidOperation("Curve has a zero tangent, degenerate radius or non-finite frame.")
            }
            raw.append(Frame(position: value.position, tangent: tangent, normal: normal, radius: radius, distance: distance))
            twists.append(value.tilt)
        }
        var roll = 0.0
        if closed {
            let a = raw[0], b = raw[raw.count - 1]
            roll = atan2(simd_dot(a.tangent, simd_cross(b.normal, a.normal)), simd_dot(a.normal, b.normal)) / b.distance
        }
        return raw.enumerated().map { i, frame in
            let rotation = simd_quatd(angle: twists[i] + roll * frame.distance, axis: frame.tangent)
            return Frame(position: frame.position, tangent: frame.tangent, normal: rotation.act(frame.normal),
                         radius: frame.radius, distance: frame.distance)
        }
    }

    /// Where the curve is at even or chosen places along its length. The table
    /// holds curve parameters, so every sample lies on the exact curve.
    private func arcTable() throws -> [(t: Double, distance: Double)] {
        try validate()
        let density = basis == .poly ? 1 : max(resolution, min(64, 65_536 / max(1, segmentCount)))
        let intervals = segmentCount * density
        var times = [trimStart]
        for i in 1..<max(2, intervals) {
            let t = Double(i) / Double(intervals)
            if t > trimStart && t < trimEnd { times.append(t) }
        }
        times.append(trimEnd)
        var table: [(t: Double, distance: Double)] = []
        table.reserveCapacity(times.count)
        var prior = SIMD3<Double>.zero, distance = 0.0
        for t in times {
            let position = value(at: t).position
            if !table.isEmpty { distance += simd_distance(prior, position) }
            prior = position
            table.append((t, distance))
        }
        guard distance.isFinite, distance > 1e-9 else {
            throw PolyCoreError.invalidOperation("The curve is too short to follow. Move its points apart.")
        }
        return table
    }

    public func measuredLength() throws -> Double { try arcTable().last!.distance }

    /// A copy made of straight sides through points on this curve. Thickness is
    /// stored in meters on the points. `places` are parts of the length, 0...1.
    public func polyline(at places: [Double], cyclic: Bool = false) throws -> CurveSource {
        let table = try arcTable()
        let length = table.last!.distance
        var row = 1, last = -1.0
        let points = try places.map { place -> CurvePoint in
            guard place.isFinite, (0...1).contains(place), place > last else {
                throw PolyCoreError.invalidOperation("Curve places must increase from 0 through 1.")
            }
            last = place
            let distance = place * length
            while row < table.count - 1, table[row].distance < distance { row += 1 }
            let a = table[row - 1], b = table[row], span = b.distance - a.distance
            let t = a.t + (b.t - a.t) * (span > 0 ? min(1, max(0, (distance - a.distance) / span)) : 0)
            let value = value(at: t)
            return CurvePoint(value.position, radius: bevelRadius * value.radius * (taperStart * (1 - t) + taperEnd * t), tilt: value.tilt)
        }
        let result = CurveSource(points: points, cyclic: cyclic, bevelRadius: 1, profileSides: profileSides, capEnds: capEnds)
        try result.validate()
        return result
    }

    /// The part between two places along the length, with this curve's own detail.
    public func trimmed(from start: Double, to end: Double) throws -> CurveSource {
        guard start.isFinite, end.isFinite, start >= 0, end <= 1, end - start > 1e-9 else {
            throw PolyCoreError.invalidOperation("The end of a trimmed curve must come after its start.")
        }
        if start == 0, end == 1 { return self }
        let table = try arcTable()
        let length = table.last!.distance
        let stride = basis == .poly ? 1 : max(1, table.count / max(1, segmentCount * resolution), (table.count + 4000) / 4000)
        var places = [start]
        for i in Swift.stride(from: 0, to: table.count, by: stride) {
            let place = table[i].distance / length
            if place > places.last! + 1e-7, place < end - 1e-7 { places.append(place) }
        }
        places.append(end)
        return try polyline(at: places)
    }

    /// The same curve with straight sides at its display resolution.
    public func flattened() throws -> CurveSource {
        if basis == .poly, trimStart == 0, trimEnd == 1, taperStart == 1, taperEnd == 1 { return self }
        let rings = try frames()
        let length = rings.last!.distance
        guard rings.count <= 4097 else { throw PolyCoreError.invalidOperation("Resample this curve to at most 4096 points first.") }
        return try polyline(at: (closed ? rings.dropLast() : rings[...]).map { min(1, $0.distance / length) }, cyclic: closed)
    }

    /// The curve as its own tube looks after `matrix`. Thickness follows the scale, or its geometric mean
    /// when the axes differ, because a round sweep cannot be stretched to one side. Without `keepingTurn`
    /// the profile starts from the default direction of the new curve.
    public func transformed(by matrix: simd_double4x4, keepingTurn: Bool = true) throws -> CurveSource {
        let linear = matrix.upperLeft3x3, determinant = simd_determinant(linear)
        guard matrix.isFinite, determinant.isFinite, abs(determinant) > 1e-18 else {
            throw PolyCoreError.invalidOperation("The curve or this object has a zero or invalid scale.")
        }
        var result = self
        for i in points.indices {
            result.points[i].position = matrix.transformPoint(points[i].position)
            result.points[i].incoming = points[i].incoming.map(matrix.transformPoint)
            result.points[i].outgoing = points[i].outgoing.map(matrix.transformPoint)
            if determinant < 0 { result.points[i].tilt = -points[i].tilt }
        }
        let scale = cbrt(abs(determinant))
        if abs(scale - 1) > 1e-12 { result.bevelRadius *= scale }
        guard keepingTurn, (try? validate()) != nil else { return result }
        // Frames start from a fixed direction, which does not turn with the curve. Tilt makes up the difference.
        let tangent = result.tangent(at: trimStart), start = Self.startNormal(tangent)
        let carried = linear * Self.startNormal(self.tangent(at: trimStart))
        let turn = atan2(simd_dot(tangent, simd_cross(start, carried)), simd_dot(start, carried))
        if turn.isFinite, abs(turn) > 1e-7 {
            for i in result.points.indices { result.points[i].tilt += turn }
        }
        return result
    }

    private static func startNormal(_ tangent: SIMD3<Double>) -> SIMD3<Double> {
        let up = abs(tangent.y) < 0.99 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
        return simd_normalize(up - tangent * simd_dot(up, tangent))
    }

    public var closed: Bool { cyclic && trimStart == 0 && trimEnd == 1 }

    public func generateMesh(id: MeshID = MeshID()) throws -> MeshHandle {
        if fill {
            var rings = try frames()
            rings.removeLast()
            return try filledFace(id: id, points: rings.map(\.position))
        }
        return try CurveSweep.mesh(self, id: id)
    }

    private func filledFace(id: MeshID, points: [SIMD3<Double>]) throws -> MeshHandle {
        let origin = points[0]
        let u = simd_normalize(points[1] - origin)
        var area = SIMD3<Double>.zero
        for i in 1..<(points.count - 1) {
            area += simd_cross(points[i] - origin, points[i + 1] - origin)
        }
        let normal = simd_normalize(area)
        let v = simd_cross(normal, u)
        var coordinates: [SIMD2<Double>] = []
        var low = SIMD2<Double>.zero, high = low
        for p in points {
            let delta = p - origin
            guard abs(simd_dot(normal, delta)) < 1e-7 else {
                throw PolyCoreError.invalidOperation("Fill requires a closed, planar curve with nonzero area.")
            }
            let uv = SIMD2(simd_dot(u, delta), simd_dot(v, delta))
            low = simd_min(low, uv)
            high = simd_max(high, uv)
            coordinates.append(uv)
        }
        let scale = (high - low).max()
        return try MeshHandle.buildFromRaw(id: id, positions: points, faceCornerCounts: [UInt32(points.count)],
            faceVertexIndices: points.indices.map(UInt32.init),
            cornerUVs: coordinates.map { SIMD2<Float>(($0 - low) / scale) }).get().mesh
    }
}
