import Foundation
import simd

/// Sweeps outlines along curve frames. Curve objects and the Curve to Mesh node both use it.
public enum CurveSweep {
    public struct Section: Sendable {
        /// X runs along the curve's binormal, Y along its normal, Z along the path.
        public let points: [SIMD3<Double>]
        /// One value per point, and one more for the seam of a closed outline.
        public let u: [Float]
        public let closed: Bool
        public let round: Bool

        /// A circle that starts at the top and turns to the right.
        public static func circle(sides n: Int) -> Section {
            Section(points: (0..<n).map { i in
                let angle = 2 * Double.pi * Double(i) / Double(n)
                return SIMD3(sin(angle), cos(angle), 0)
            }, u: (0...n).map { Float($0) / Float(n) }, closed: true, round: true)
        }

        /// The path of a curve as an outline. Faces look outward whichever way it was drawn.
        public init(path: CurveSource) throws {
            var rings = try path.frames()
            let length = rings.last!.distance
            closed = path.closed
            var u = rings.map { Float($0.distance / length) }
            if closed { rings.removeLast() }
            var points = rings.map { SIMD3($0.position.x, $0.position.y, -$0.position.z) }
            if closed {
                var area = 0.0
                for (a, b) in zip(points, points.dropFirst() + points.prefix(1)) { area += a.x * b.y - b.x * a.y }
                if area > 0 {
                    points = points.prefix(1) + points.dropFirst().reversed()
                    u = u.reversed().map { 1 - $0 }
                }
            }
            self.points = points
            self.u = u
            round = false
        }

        private init(points: [SIMD3<Double>], u: [Float], closed: Bool, round: Bool) {
            self.points = points
            self.u = u
            self.closed = closed
            self.round = round
        }

        func scaled(by scale: Double) -> Section {
            Section(points: points.map { $0 * scale }, u: u, closed: closed, round: round)
        }
    }

    public struct Options: Sendable {
        public var capEnds = true
        /// Whether point radius, taper and thickness also scale outlines that are not round.
        public var scaleSections = true
        public var maxFaceTriangles = Int.max
        /// Caps of round tubes keep a round UV disc instead of filling the square.
        public var discCaps = false
        /// Outlines may lean along the path.
        public var usesDepth = true
        /// Document commands always finish. Evaluation stops when its task does.
        public var stopsWhenCancelled = true
        public init() {}
    }

    /// Faces before they become a mesh. `body` lists the faces that are not caps.
    public struct Surface: Sendable {
        public var positions: [SIMD3<Double>] = []
        public var counts: [UInt32] = []
        public var indices: [UInt32] = []
        public var uv: [SIMD2<Float>] = []
        public var body: [Range<Int>] = []
    }

    public static func surface(along curves: [CurveSource], sections: [Section], options: Options) throws -> Surface {
        var out = Surface()
        var triangles = 0
        for curve in curves {
            var rings = try curve.frames()
            let closed = curve.closed
            if closed { rings.removeLast() }
            let spans = closed ? rings.count : rings.count - 1
            for section in sections {
                if options.stopsWhenCancelled { try Task.checkCancellation() }
                let n = section.points.count, columns = section.closed ? n : n - 1
                let caps = options.capEnds && !closed && section.closed
                let (body, overflow) = (spans * 2).multipliedReportingOverflow(by: columns)
                triangles += overflow ? options.maxFaceTriangles : body + (caps ? 2 * (n - 2) : 0)
                guard triangles <= options.maxFaceTriangles, out.positions.count + rings.count * n <= 8_000_000 else {
                    throw PolyCoreError.geometryFailure(status: .limitExceeded,
                        message: "The swept curve is too detailed. Resample the curve or use a simpler profile.", diagnostics: [])
                }
                let base = out.positions.count, faces = spans * columns
                out.positions.reserveCapacity(base + rings.count * n)
                out.counts.reserveCapacity(out.counts.count + faces + 2)
                out.indices.reserveCapacity(out.indices.count + faces * 4 + 2 * n)
                out.uv.reserveCapacity(out.uv.count + faces * 4 + 2 * n)
                for ring in rings {
                    let scale = section.round || options.scaleSections ? ring.radius : 1
                    let binormal = ring.binormal
                    if options.usesDepth {
                        for p in section.points { out.positions.append(ring.position + (binormal * p.x + ring.normal * p.y + ring.tangent * p.z) * scale) }
                    } else {
                        for p in section.points { out.positions.append(ring.position + (binormal * p.x + ring.normal * p.y) * scale) }
                    }
                }
                out.body.append(out.counts.count..<out.counts.count + faces)
                for i in 0..<spans {
                    let v0 = Float(i) / Float(spans), v1 = Float(i + 1) / Float(spans)
                    let row = base + i * n, next = base + (i + 1) % rings.count * n
                    for j in 0..<columns {
                        let k = j + 1 == n ? 0 : j + 1
                        out.counts.append(4)
                        out.indices.append(UInt32(row + j)); out.indices.append(UInt32(row + k))
                        out.indices.append(UInt32(next + k)); out.indices.append(UInt32(next + j))
                        out.uv.append(SIMD2(section.u[j], v0)); out.uv.append(SIMD2(section.u[j + 1], v0))
                        out.uv.append(SIMD2(section.u[j + 1], v1)); out.uv.append(SIMD2(section.u[j], v1))
                    }
                }
                guard caps else { continue }
                var low = SIMD2<Double>(repeating: .infinity), high = -low
                for p in section.points { low = simd_min(low, SIMD2(p.x, p.y)); high = simd_max(high, SIMD2(p.x, p.y)) }
                let extent = max((high - low).max(), 1e-12)
                for row in [0, rings.count - 1] {
                    out.counts.append(UInt32(n))
                    for k in 0..<n {
                        let j = row == 0 ? n - 1 - k : k
                        out.indices.append(UInt32(base + row * n + j))
                        if options.discCaps {
                            let angle = 2 * Float.pi * Float(j) / Float(n)
                            out.uv.append(SIMD2(0.5 + 0.5 * cos(angle), 0.5 + 0.5 * sin(angle)))
                        } else {
                            out.uv.append(SIMD2<Float>((SIMD2(section.points[j].x, section.points[j].y) - low) / extent))
                        }
                    }
                }
            }
        }
        return out
    }

    /// The tube of a curve object, round or with its own profile.
    public static func mesh(_ curve: CurveSource, id: MeshID) throws -> MeshHandle {
        var options = Options()
        options.capEnds = curve.capEnds
        options.usesDepth = false
        options.stopsWhenCancelled = false
        options.discCaps = curve.profile == nil
        let section = try curve.profile.map { try Section(path: $0.flat).scaled(by: $0.scale) } ?? .circle(sides: curve.profileSides)
        let made = try surface(along: [curve], sections: [section], options: options)
        return try MeshHandle.buildFromRaw(id: id, positions: made.positions, faceCornerCounts: made.counts,
                                            faceVertexIndices: made.indices, cornerUVs: made.uv).get().mesh
    }
}
