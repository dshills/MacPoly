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

    public init(_ position: SIMD3<Double>, incoming: SIMD3<Double>? = nil, outgoing: SIMD3<Double>? = nil,
                weight: Double = 1, radius: Double = 1, tilt: Double = 0) {
        self.position = position
        self.incoming = incoming
        self.outgoing = outgoing
        self.weight = weight
        self.radius = radius
        self.tilt = tilt
    }
}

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

    public init(points: [CurvePoint], basis: Basis = .poly, cyclic: Bool = false, degree: Int = 3,
                knots: Knots = .clamped, resolution: Int = 12, bevelRadius: Double = 0.08,
                profileSides: Int = 12, taperStart: Double = 1, taperEnd: Double = 1,
                trimStart: Double = 0, trimEnd: Double = 1, capEnds: Bool = true, fill: Bool = false) {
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
        guard rings * profileSides <= 1_000_000 else {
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
        let intervals = segmentCount * max(1, samplesPerSegment ?? (basis == .poly ? 1 : resolution))
        var parameters = [trimStart]
        for i in 1..<intervals {
            let t = Double(i) / Double(intervals)
            if t > trimStart && t < trimEnd { parameters.append(t) }
        }
        parameters.append(trimEnd)
        var raw: [Frame] = []
        var twists: [Double] = []
        for t in parameters {
            let value = value(at: t)
            let tangent = self.tangent(at: t)
            let normal: SIMD3<Double>
            var distance = 0.0
            if let prior = raw.last {
                let ds = simd_distance(prior.position, value.position)
                guard ds.isFinite, ds > 1e-9, simd_dot(prior.tangent, tangent) > -0.999999 else {
                    throw PolyCoreError.invalidOperation("A curve segment collapsed or reversed. Check handles and resolution.")
                }
                distance = prior.distance + ds
                normal = simd_quatd(from: prior.tangent, to: tangent).act(prior.normal)
            } else {
                let up = abs(tangent.y) < 0.99 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
                normal = simd_normalize(up - tangent * simd_dot(up, tangent))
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

    public var closed: Bool { cyclic && trimStart == 0 && trimEnd == 1 }

    public func generateMesh(id: MeshID = MeshID()) throws -> MeshHandle {
        var rings = try frames()
        if closed { rings.removeLast() }
        if fill { return try filledFace(id: id, points: rings.map(\.position)) }
        var vertices: [SIMD3<Double>] = []
        var counts: [UInt32] = []
        var indices: [UInt32] = []
        var uv: [SIMD2<Float>] = []
        let n = profileSides
        func point(_ row: Int, _ col: Int) -> UInt32 {
            UInt32((row % rings.count) * n + col % n)
        }
        let segments = closed ? rings.count : rings.count - 1
        for (i, frame) in rings.enumerated() {
            for j in 0..<n {
                let angle = 2 * Double.pi * Double(j) / Double(n)
                let offset = frame.normal * cos(angle) + frame.binormal * sin(angle)
                vertices.append(frame.position + frame.radius * offset)
                if i == segments { continue }
                let a = Float(j) / Float(n), b = Float(j + 1) / Float(n)
                let c = Float(i) / Float(segments), d = Float(i + 1) / Float(segments)
                counts.append(4)
                indices += [point(i,j), point(i,j+1), point(i+1,j+1), point(i+1,j)]
                uv += [SIMD2(a,c), SIMD2(b,c), SIMD2(b,d), SIMD2(a,d)]
            }
        }
        if capEnds && !closed {
            for row in [0, rings.count - 1] {
                counts.append(UInt32(n))
                for k in 0..<n {
                    let j = row == 0 ? n - 1 - k : k
                    indices.append(point(row, j))
                    let angle = 2 * Float.pi * Float(j) / Float(n)
                    uv.append(SIMD2(0.5 + 0.5 * cos(angle), 0.5 + 0.5 * sin(angle)))
                }
            }
        }
        return try MeshHandle.buildFromRaw(id: id, positions: vertices, faceCornerCounts: counts,
                                            faceVertexIndices: indices, cornerUVs: uv).get().mesh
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
