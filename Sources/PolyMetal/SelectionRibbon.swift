import simd

/// Selected edges on the stage. The graphics chip draws a line one pixel wide on every screen, and an orange hairline
/// vanishes on tan or rust. A ribbon has a width in points and a dark border, so it stands out from any material.
struct SelectionRibbon {
    struct Edge: Equatable {
        var from: SIMD3<Float>
        var to: SIMD3<Float>
        var color: SIMD4<Float>
    }

    /// Camera-relative position to clip space.
    var viewProjection: simd_float4x4
    /// Size of a point in clip space at depth 1.
    var pointSize: Float
    /// Straight ahead when the view has no perspective.
    var forward: SIMD3<Float>?

    static let width: Float = 2.5, border: Float = 1.25, soft: Float = 0.75
    /// In points. Other lines, such as the axes, are thinner.
    var width = Self.width, border = Self.border
    /// How far a ribbon comes toward the eye, as a share of its distance.
    var lift: Float = 0.004
    static let borderColor = SIMD4<Float>(0.05, 0.05, 0.07, 0.80)
    /// Larger selections lose the border and the soft sides, and huge ones stay hairlines, so that editing stays quick.
    static let borderLimit = 3_000, limit = 30_000

    init(viewProjection: simd_float4x4, verticalScale: Float, heightInPoints: Float, forward: SIMD3<Float>? = nil) {
        self.viewProjection = viewProjection
        self.forward = forward
        pointSize = 2 / max(abs(verticalScale) * heightInPoints, 1e-6)
    }

    /// Triangles for all edges. Borders come first, so that no border covers a neighbor's color.
    func triangles(_ edges: [Edge]) -> [OverlayVertex] {
        guard edges.count <= Self.limit else { return [] }
        let shapes = edges.compactMap(shape)
        var result: [OverlayVertex] = []
        guard edges.count <= Self.borderLimit else {
            result.reserveCapacity(shapes.count * 6)
            for shape in shapes { band(shape, from: -width / 2, to: width / 2, shape.color, shape.color, into: &result) }
            return result
        }
        result.reserveCapacity(shapes.count * 36)
        for shape in shapes { strip(shape, half: width / 2 + border, color: Self.borderColor, into: &result) }
        for shape in shapes { strip(shape, half: width / 2, color: shape.color, into: &result) }
        return result
    }

    private struct Shape {
        var a: SIMD3<Float>, b: SIMD3<Float>
        /// One point sideways at each end.
        var sideA: SIMD3<Float>, sideB: SIMD3<Float>
        var color: SIMD4<Float>
    }

    private func depth(_ point: SIMD3<Float>) -> Float { (viewProjection * SIMD4(point, 1)).w }

    private func shape(_ edge: Edge) -> Shape? {
        var (a, b) = (edge.from, edge.to), (near, far) = (depth(edge.from), depth(edge.to))
        // The part behind the eye has no width on the screen.
        let least = max(near, far) * 1e-3
        guard least > 0 else { return nil }
        if near < least { a = simd_mix(b, a, SIMD3(repeating: (far - least) / (far - near))); near = least }
        if far < least { b = simd_mix(a, b, SIMD3(repeating: (near - least) / (near - far))); far = least }
        let across = forward.map { simd_cross(b - a, $0) } ?? simd_cross(a, b)
        let length = simd_length(across)
        guard length > 1e-12, length.isFinite else { return nil }
        let side = across / length
        // A ribbon faces the eye. Lift it, or half of it would sink into a slanted surface.
        if let forward { a -= forward * lift * simd_length(a); b -= forward * lift * simd_length(b) } else { a *= 1 - lift; b *= 1 - lift }
        return Shape(a: a, b: b, sideA: side * near * pointSize, sideB: side * far * pointSize, color: edge.color)
    }

    private func strip(_ shape: Shape, half: Float, color: SIMD4<Float>, into result: inout [OverlayVertex]) {
        var clear = color
        clear.w = 0
        band(shape, from: -half - Self.soft, to: -half, clear, color, into: &result)
        band(shape, from: -half, to: half, color, color, into: &result)
        band(shape, from: half, to: half + Self.soft, color, clear, into: &result)
    }

    private func band(_ shape: Shape, from: Float, to: Float, _ first: SIMD4<Float>, _ second: SIMD4<Float>, into result: inout [OverlayVertex]) {
        let a0 = OverlayVertex(position: shape.a + shape.sideA * from, color: first), a1 = OverlayVertex(position: shape.a + shape.sideA * to, color: second)
        let b0 = OverlayVertex(position: shape.b + shape.sideB * from, color: first), b1 = OverlayVertex(position: shape.b + shape.sideB * to, color: second)
        result += [a0, a1, b0, b0, a1, b1]
    }

    /// The border around neighboring faces: sides that only one of them has. Every face is a ring of corner numbers.
    static func outline(of faces: [[UInt64]]) -> [SIMD2<UInt64>] {
        var seen: [SIMD2<UInt64>: Int] = [:], order: [SIMD2<UInt64>] = []
        for ring in faces where ring.count >= 3 {
            for index in ring.indices {
                let a = ring[index], b = ring[(index + 1) % ring.count], side = SIMD2(min(a, b), max(a, b))
                if seen[side] == nil { order.append(side) }
                seen[side, default: 0] += 1
            }
        }
        return order.filter { seen[$0] == 1 }
    }
}
