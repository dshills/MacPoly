import Foundation
import simd

/// The shape swept along a curve. X points right and Y points up when looking along the curve; Z is ignored.
/// One unit is the radius of the round tube it replaces, so thickness, taper and point radius work as before.
public struct CurveProfile: Codable, Sendable, Hashable {
    public static let sideLimit = 512

    public var points: [CurvePoint]
    public var basis: CurveSource.Basis
    public var cyclic: Bool
    public var resolution: Int
    public var scale: Double
    /// The curve this shape is a copy of. The copy follows it after every command.
    public var link: MeshID?

    public init(points: [CurvePoint], basis: CurveSource.Basis = .poly, cyclic: Bool = true, resolution: Int = 12,
                scale: Double = 1, link: MeshID? = nil) {
        self.points = points
        self.basis = basis
        self.cyclic = cyclic
        self.resolution = resolution
        self.scale = scale
        self.link = link
    }

    var path: CurveSource {
        CurveSource(points: points, basis: basis, cyclic: cyclic, degree: min(3, max(1, points.count - 1)),
                    resolution: resolution, bevelRadius: 1, profileSides: 3)
    }

    /// Points around the flattened shape.
    public var sideCount: Int {
        let spans = path.segmentCount * (basis == .poly ? 1 : resolution)
        return cyclic ? spans : spans + 1
    }

    public func validate() throws {
        guard (2...Self.sideLimit).contains(points.count), (1...128).contains(resolution), sideCount <= Self.sideLimit else {
            throw PolyCoreError.invalidOperation("A profile holds 2 to \(Self.sideLimit) points once its curves are divided. Use fewer points or a lower profile resolution.")
        }
        guard scale.isFinite, scale > 1e-9, scale < 1e9 else {
            throw PolyCoreError.invalidOperation("The profile scale must be above zero.")
        }
        try path.validate()
    }

    /// The outline as points in the profile plane, without the scale.
    public func outline() throws -> [SIMD2<Double>] {
        try validate()
        var rings = try flat.frames()
        if cyclic { rings.removeLast() }
        return rings.map { SIMD2($0.position.x, $0.position.y) }
    }

    /// Only X and Y count, whatever a file says.
    var flat: CurveSource {
        var result = path
        func level(_ p: SIMD3<Double>) -> SIMD3<Double> { SIMD3(p.x, p.y, 0) }
        for i in result.points.indices {
            result.points[i].position = level(points[i].position)
            result.points[i].incoming = points[i].incoming.map(level)
            result.points[i].outgoing = points[i].outgoing.map(level)
        }
        return result
    }
}

public extension CurveProfile {
    enum Shape: String, CaseIterable, Sendable {
        case square, rounded, triangle, hexagon, halfRound, ribbon, channel, beam, star

        public var title: String {
            switch self {
            case .square: "Square"
            case .rounded: "Rounded Square"
            case .triangle: "Triangle"
            case .hexagon: "Hexagon"
            case .halfRound: "Half Round"
            case .ribbon: "Flat Ribbon"
            case .channel: "Channel"
            case .beam: "I-Beam"
            case .star: "Star"
            }
        }
    }

    /// A ready-made shape that fits in the circle or square around the tube.
    init(_ shape: Shape) {
        func corners(_ values: [(Double, Double)]) -> [CurvePoint] { values.map { CurvePoint(SIMD3($0.0, $0.1, 0)) } }
        func ring(_ count: Int, turn: Double = 0, radius: (Int) -> Double = { _ in 1 }) -> [CurvePoint] {
            corners((0..<count).map { i in
                let angle = turn + 2 * Double.pi * Double(i) / Double(count)
                return (sin(angle) * radius(i), cos(angle) * radius(i))
            })
        }
        /// Circle arcs as Bézier points, joined by straight sides.
        func arc(_ center: SIMD2<Double>, _ radius: Double, from start: Double, to end: Double, steps: Int) -> [CurvePoint] {
            let step = (end - start) / Double(steps), reach = radius * 4 / 3 * tan(step / 4)
            return (0...steps).map { i in
                let angle = start + step * Double(i), out = SIMD3(cos(angle), sin(angle), 0), along = SIMD3(-sin(angle), cos(angle), 0)
                let position = SIMD3(center.x, center.y, 0) + out * radius
                return CurvePoint(position, incoming: i == 0 ? nil : position - along * reach, outgoing: i == steps ? nil : position + along * reach)
            }
        }
        switch shape {
        case .square: self.init(points: corners([(-1, -1), (1, -1), (1, 1), (-1, 1)]))
        case .rounded:
            let r = 0.3, c = 1 - r
            let quarter = Double.pi / 2
            self.init(points: arc([c, c], r, from: 0, to: quarter, steps: 1) + arc([-c, c], r, from: quarter, to: 2 * quarter, steps: 1)
                + arc([-c, -c], r, from: 2 * quarter, to: 3 * quarter, steps: 1) + arc([c, -c], r, from: 3 * quarter, to: 4 * quarter, steps: 1),
                basis: .bezier, resolution: 4)
        case .triangle: self.init(points: ring(3))
        case .hexagon: self.init(points: ring(6))
        case .halfRound: self.init(points: arc([0, 0], 1, from: 0, to: .pi, steps: 2), basis: .bezier, resolution: 8)
        case .ribbon: self.init(points: corners([(-1, 0), (1, 0)]), cyclic: false)
        case .channel: self.init(points: corners([(-1, -1), (1, -1), (1, 1), (0.7, 1), (0.7, -0.7), (-0.7, -0.7), (-0.7, 1), (-1, 1)]))
        case .beam:
            self.init(points: corners([(-1, -1), (1, -1), (1, -0.7), (0.15, -0.7), (0.15, 0.7), (1, 0.7),
                                       (1, 1), (-1, 1), (-1, 0.7), (-0.15, 0.7), (-0.15, -0.7), (-1, -0.7)]))
        case .star: self.init(points: ring(10) { $0 % 2 == 0 ? 1 : 0.5 })
        }
    }

    /// Copy the path of another curve, never its own profile, so that links cannot loop.
    /// The curve is seen from the side it mostly faces: a curve drawn on the ground works as well as an upright one.
    /// `tubeRadius` is the thickness of the curve that will use it, and keeps the shape at its real size.
    init(copying curve: CurveSource, link: MeshID? = nil, tubeRadius: Double) throws {
        guard tubeRadius.isFinite, tubeRadius > 0 else { throw PolyCoreError.invalidOperation("The curve thickness must be above zero.") }
        self = try Self(copying: curve, link: link, scale: 1 / tubeRadius)
    }

    init(copying curve: CurveSource, link: MeshID? = nil, scale: Double) throws {
        let rings = try curve.frames()
        var area = SIMD3<Double>.zero
        for (a, b) in zip(rings, rings.dropFirst()) { area += simd_cross(a.position - rings[0].position, b.position - rings[0].position) }
        var low = rings[0].position, high = low
        for ring in rings { low = simd_min(low, ring.position); high = simd_max(high, ring.position) }
        let size = high - low
        var facing = simd_abs(area)
        // A straight or balanced line encloses nothing. Its two longest directions decide.
        if facing.max() < 1e-9 * max(simd_length_squared(size), 1e-12) { facing = size.max() - size }
        let axis = facing.z >= facing.y * 0.999 && facing.z >= facing.x * 0.999 ? 2 : facing.y >= facing.x * 0.999 ? 1 : 0
        func seen(_ p: SIMD3<Double>) -> SIMD3<Double> {
            switch axis {
            case 2: SIMD3(p.x, p.y, 0)
            case 1: SIMD3(p.x, -p.z, 0)
            default: SIMD3(-p.z, p.y, 0)
            }
        }
        // Only the path is copied. Settings that a profile cannot hold become points.
        let plainNURBS = curve.basis != .nurbs || (curve.degree == min(3, curve.points.count - 1) && curve.knots == .clamped)
        let exact = plainNURBS && curve.trimStart == 0 && curve.trimEnd == 1
        var source = curve
        if !exact {
            let steps = min(rings.count - 1, Self.sideLimit - 1), closed = curve.closed
            source = try curve.polyline(at: (0..<(closed ? steps : steps + 1)).map { min(1, Double($0) / Double(steps)) }, cyclic: closed)
        }
        self.init(points: source.points.map {
            CurvePoint(seen($0.position), incoming: $0.incoming.map(seen), outgoing: $0.outgoing.map(seen), weight: $0.weight)
        }, basis: source.basis, cyclic: source.cyclic, resolution: source.basis == .poly ? 1 : source.resolution, scale: scale, link: link)
        // A finely divided curve still fits when it is divided less.
        while sideCount > Self.sideLimit, resolution > 1 { resolution -= 1 }
        if simd_length(size) > 0, simd_length(SIMD2(axis == 0 ? size.z : size.x, axis == 1 ? size.z : size.y)) < 1e-9 {
            throw PolyCoreError.invalidOperation("The profile curve has no width when seen along the path. Draw it flat.")
        }
        _ = try outline()
    }
}
