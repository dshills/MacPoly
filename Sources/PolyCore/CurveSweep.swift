import Foundation
import os
import simd

/// Sweeps outlines along curve frames. Curve objects and the Curve to Mesh node both use it.
public enum CurveSweep {
    public struct Section: Sendable, Equatable {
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
        /// Leaves out faces and UVs, for a mesh that already has them.
        var onlyPositions = false
        public init() {}
    }

    /// Faces before they become a mesh. `body` lists the faces that are not caps.
    public struct Surface: Sendable {
        public var positions: [SIMD3<Double>] = []
        public var counts: [UInt32] = []
        public var indices: [UInt32] = []
        public var uv: [SIMD2<Float>] = []
        public var body: [Range<Int>] = []

        /// A tube wider than a bend folds its faces there, and a folded outline is no face.
        /// Two triangles always are. Caps are flat and stay. The result has no `body`.
        func splittingFoldedFaces() -> Surface {
            var out = self, start = 0
            out.counts = []; out.indices = []; out.uv = []; out.body = []
            for (face, count) in counts.map(Int.init).enumerated() {
                let p = (0..<count).map { positions[Int(indices[start + $0])] }
                var corners = Array(0..<count)
                if count == 4, body.contains(where: { $0.contains(face) }) {
                    let normal = simd_cross(p[2] - p[0], p[3] - p[1])
                    // The kernel looks along the main axis of the normal, and also refuses corners that are almost flat.
                    let size = simd_abs(normal), limit = 0.5 * size.max()
                    let folded = !(limit > 0) || (0..<4).contains { i in
                        let turn = simd_cross(p[(i + 1) % 4] - p[i], p[(i + 2) % 4] - p[(i + 1) % 4])
                        return (0..<3).contains { size[$0] >= limit && turn[$0] * normal[$0] <= 1e-3 * size[$0] * size[$0] }
                    }
                    if folded { corners = simd_distance(p[0], p[2]) <= simd_distance(p[1], p[3]) ? [0, 1, 2, 0, 2, 3] : [0, 1, 3, 1, 2, 3] }
                }
                if corners.count > count { out.counts += [3, 3] } else { out.counts.append(UInt32(count)) }
                for corner in corners { out.indices.append(indices[start + corner]); out.uv.append(uv[start + corner]) }
                start += count
            }
            return out
        }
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
                if !options.onlyPositions {
                    out.counts.reserveCapacity(out.counts.count + faces + 2)
                    out.indices.reserveCapacity(out.indices.count + faces * 4 + 2 * n)
                    out.uv.reserveCapacity(out.uv.count + faces * 4 + 2 * n)
                }
                for ring in rings {
                    let scale = section.round || options.scaleSections ? ring.radius : 1
                    let binormal = ring.binormal
                    if options.usesDepth {
                        for p in section.points { out.positions.append(ring.position + (binormal * p.x + ring.normal * p.y + ring.tangent * p.z) * scale) }
                    } else {
                        for p in section.points { out.positions.append(ring.position + (binormal * p.x + ring.normal * p.y) * scale) }
                    }
                }
                if options.onlyPositions { continue }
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
        // Faces, IDs and UVs of a tube depend only on its layout. While a point is dragged only positions change.
        options.onlyPositions = true
        let positions = try surface(along: [curve], sections: [section], options: options).positions
        let layout = Layout(id: id, vertices: positions.count, closed: curve.closed, caps: curve.capEnds, section: section)
        let last = recent.withLock { $0.first { $0.layout == layout && $0.mesh != nil }?.mesh }
        if let moved = last?.deformed(to: positions) {
            remember(moved, layout)
            return moved
        }
        options.onlyPositions = false
        let made = try surface(along: [curve], sections: [section], options: options)
        func build(_ made: Surface) -> Result<MeshHandle, PolyCoreError> {
            MeshHandle.buildFromRaw(id: id, positions: made.positions, faceCornerCounts: made.counts,
                                    faceVertexIndices: made.indices, cornerUVs: made.uv).map(\.mesh)
        }
        // The kernel refused these positions already when there was a mesh to move.
        if last == nil, let mesh = try? build(made).get() {
            remember(mesh, layout)
            return mesh
        }
        do { return try build(made.splittingFoldedFaces()).get() } catch PolyCoreError.geometryFailure(let status, _, let diagnostics) where status == .degenerateGeometry {
            // Only an end cap can still cross itself, or the tube collapses.
            options.capEnds = false
            let capsFail = curve.capEnds && !curve.closed
                && (try? build(surface(along: [curve], sections: [section], options: options).splittingFoldedFaces()).get()) != nil
            throw PolyCoreError.geometryFailure(status: status, message: capsFail
                ? "The profile crosses itself, so the ends of the tube cannot be closed. Correct the profile or turn off end caps."
                : "The tube collapses at a tight bend. Use a smaller radius there or a wider bend.", diagnostics: diagnostics)
        }
    }

    private struct Layout: Equatable {
        let id: MeshID, vertices: Int, closed: Bool, caps: Bool, section: Section
    }

    private struct Recent {
        let layout: Layout
        // The document owns its meshes. This keeps none of them alive.
        weak var mesh: MeshHandle?
    }

    private static let recent = OSAllocatedUnfairLock(initialState: [Recent]())

    private static func remember(_ mesh: MeshHandle, _ layout: Layout) {
        recent.withLock {
            // The mesh from before a drag stays listed. It still helps when a later step folds.
            $0.removeAll { $0.mesh == nil }
            $0.insert(Recent(layout: layout, mesh: mesh), at: 0)
            if $0.count > 16 { $0.removeLast() }
        }
    }
}
