import CoreGraphics
import Foundation
import simd

/// Finds points, handles and segments of one curve under the pointer. Positions are view points from the top left.
public struct CurvePicker: Sendable {
    public let radius: Double
    private let source: CurveSource
    private let matrix: simd_double4x4
    private let viewport: SIMD2<Double>
    private let marks: [(item: CurveSelection.Item, place: SIMD2<Double>, depth: Double)]

    /// `handles` limits which points show handles. Nil shows them all.
    public init(source: CurveSource, world: simd_double4x4, viewProjection: simd_double4x4, viewport: SIMD2<Double>,
                handles: Set<Int>? = nil, radius: Double = 9) {
        self.source = source
        self.viewport = viewport
        self.radius = radius
        let matrix = viewProjection * world
        self.matrix = matrix
        marks = source.points.indices.flatMap { i -> [(item: CurveSelection.Item, place: SIMD2<Double>, depth: Double)] in
            let parts: [CurveSelection.Part] = handles?.contains(i) != false ? [.point, .incoming, .outgoing] : [.point]
            return parts.compactMap { part in
                let item = CurveSelection.Item(i, part)
                guard let place = source.position(of: item),
                      let seen = CameraMath.project(worldPoint: place, viewProjection: matrix, viewportSize: viewport) else { return nil }
                return (item, SIMD2(seen.x, seen.y), seen.z)
            }
        }
    }

    /// The nearest point or handle within reach. A point wins over its handles in the same place.
    public func item(at place: SIMD2<Double>) -> CurveSelection.Item? {
        var best: (item: CurveSelection.Item, score: Double)?
        for mark in marks {
            let distance = simd_distance(mark.place, place)
            guard distance <= radius else { continue }
            let score = distance + (mark.item.part == .point ? 0 : 1.5)
            if best.map({ score < $0.score }) ?? true { best = (mark.item, score) }
        }
        return best?.item
    }

    public func items(in box: CGRect) -> CurveSelection {
        items { box.contains(CGPoint(x: $0.x, y: $0.y)) }
    }

    /// Every point and handle whose place on screen is wanted.
    public func items(where isWanted: (SIMD2<Double>) -> Bool) -> CurveSelection {
        CurveSelection(items: Set(marks.filter { isWanted($0.place) }.map(\.item)))
    }

    /// The segment under the pointer and the place along it, for inserting a point.
    /// On NURBS curves these are the lines between control points.
    public func segment(at place: SIMD2<Double>) -> (Int, Double)? {
        guard source.points.count > 1 else { return nil }
        let n = source.points.count, segments = source.cyclic ? n : n - 1
        let steps = source.basis == .bezier ? max(8, min(32, source.resolution)) : 1
        func spot(_ i: Int, _ f: Double) -> SIMD2<Double>? {
            let p = source.basis == .bezier ? source.location(at: (Double(i) + f) / Double(segments))
                : source.points[i].position * (1 - f) + source.points[(i + 1) % n].position * f
            return CameraMath.project(worldPoint: p, viewProjection: matrix, viewportSize: viewport).map { SIMD2($0.x, $0.y) }
        }
        var best: (Int, Double)?, nearest = radius
        for i in 0..<segments {
            var prior = spot(i, 0)
            for k in 1...steps {
                let here = spot(i, Double(k) / Double(steps))
                defer { prior = here }
                guard let a = prior, let b = here else { continue }
                let side = b - a, length = simd_length_squared(side)
                let f = length > 0 ? min(1, max(0, simd_dot(place - a, side) / length)) : 0
                let distance = simd_distance(place, a + side * f)
                if distance <= nearest { nearest = distance; best = (i, (Double(k - 1) + f) / Double(steps)) }
            }
        }
        return best
    }
}
