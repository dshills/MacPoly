import Foundation
import PolyCore
import simd

/// A place on one of several curves. The parameter runs from 0 to 1 by length.
struct CurveSpot: Sendable, Hashable {
    var curve: Int
    var parameter: Double
}

/// Named values along curves. They belong to places instead of points, so new points on the same curve read them too.
struct StoredCurveValues: Sendable {
    struct Layer: Sendable {
        /// The rows of each curve, in the order of their parameters.
        let rows: [Range<Int>]
        let parameters: [Double]
        let closed: [Bool]
        let column: FieldColumn

        /// Numbers, vectors and colors blend between two points. Whole numbers and choices take the nearer one.
        func column(at spots: [CurveSpot]) throws -> FieldColumn {
            if column.isUniform { return column }
            let type = column.type ?? .float
            return try .make(type, count: spots.count) { i in
                let spot = spots[i]
                guard rows.indices.contains(spot.curve), !rows[spot.curve].isEmpty else { return .nothing(type) }
                let range = rows[spot.curve]
                var low = range.lowerBound, high = range.upperBound
                while low < high {
                    let middle = (low + high) / 2
                    if parameters[middle] <= spot.parameter { low = middle + 1 } else { high = middle }
                }
                let before = max(range.lowerBound, low - 1)
                var after = low, end = low < range.upperBound ? parameters[low] : 1
                if low == range.upperBound {
                    guard closed[spot.curve] else { return column[before] }
                    (after, end) = (range.lowerBound, 1)
                }
                let step = end - parameters[before]
                let share = step > 1e-12 ? min(1, max(0, (spot.parameter - parameters[before]) / step)) : 0
                switch (column[before], column[after]) {
                case (.float(let a), .float(let b)): return .float(a + (b - a) * share)
                case (.vec3(let a), .vec3(let b)): return .vec3(simd_mix(a, b, SIMD3(repeating: share)))
                case (.color(let a), .color(let b)): return .color(simd_mix(a, b, SIMD4(repeating: share)))
                case (let a, let b): return share < 0.5 ? a : b
                }
            }
        }
    }

    var layers: [String: Layer] = [:]

    /// The values on the pieces that are left after trimming, each from 0 to 1 again.
    func trimmed(_ pieces: [GeometryCurveSet.Piece]) throws -> Self {
        Self(layers: try layers.mapValues { layer in
            if layer.column.isUniform { return layer }
            var rows: [Range<Int>] = [], parameters: [Double] = [], spots: [CurveSpot] = []
            for piece in pieces {
                let start = spots.count
                let inside = layer.rows.indices.contains(piece.curve) ? layer.rows[piece.curve].map { layer.parameters[$0] }.filter { $0 > piece.start && $0 < piece.end } : []
                for place in [piece.start] + inside + [piece.end] {
                    spots.append(.init(curve: piece.curve, parameter: place))
                    parameters.append((place - piece.start) / (piece.end - piece.start))
                }
                rows.append(start..<spots.count)
            }
            return Layer(rows: rows, parameters: parameters, closed: Array(repeating: false, count: rows.count), column: try layer.column(at: spots))
        })
    }
}

extension GeometryCurveSet {
    struct Piece {
        var curve: Int
        var start: Double
        var end: Double
    }

    /// The part of each curve that trimming keeps. A curve that ends before the start has nothing left to keep.
    func pieces(start: Double, end: Double, meters: Bool) throws -> [Piece] {
        try splines.enumerated().compactMap { i, spline in
            try Task.checkCancellation()
            let length = try meters ? spline.measuredLength() : 1
            let a = start / length, b = min(1, end / length)
            return b - a > 1e-9 ? Piece(curve: i, start: a, end: b) : nil
        }
    }

    /// Where every point of the tube made by `mesh(profile:options:)` sits along the curves, in the order of its points.
    func sweepSpots(profile: Self?, sides: Int) throws -> [CurveSpot] {
        let counts = try profile.map { try $0.splines.map { try CurveSweep.Section(path: $0).points.count } } ?? [CurveSweep.Section.circle(sides: sides).points.count]
        var result: [CurveSpot] = []
        for (i, spline) in splines.enumerated() {
            try Task.checkCancellation()
            var rings = try spline.frames()
            let length = max(rings.last?.distance ?? 1, 1e-12)
            if spline.closed { rings.removeLast() }
            for count in counts {
                for ring in rings { result += repeatElement(CurveSpot(curve: i, parameter: ring.distance / length), count: count) }
            }
        }
        return result
    }
}

extension Array where Element == EvaluatedPointInstance {
    /// Every curve starts its points at 0.
    var curveSpots: [CurveSpot] {
        var curve = -1
        return map { point in
            let place = point.curve?.parameter ?? 0
            if place == 0 { curve += 1 }
            return CurveSpot(curve: Swift.max(0, curve), parameter: place)
        }
    }
}

extension StoredValueFlow {
    private func title(_ node: GeometryNode) -> String { node.setting("name").stringValue ?? "" }

    private func checkLimit(_ node: GeometryNode, _ held: Held) throws {
        guard held.names.contains(title(node)) || held.names.count < GeometryStoredValue.limit else {
            throw PolyCoreError.invalidOperation("“\(node.name)” is one stored value too many. Use at most \(GeometryStoredValue.limit) names.")
        }
    }

    /// A value on each scattered point. Copies that are placed on the points take it over.
    func store(_ node: GeometryNode, points: [EvaluatedPointInstance], fields: GeometrySceneNodes) throws {
        var held = try input(of: node)
        try checkLimit(node, held)
        let ids = points.map(\.stableID), result = try node.fields.map { try fields.fields($0, points: points) }
        let old = try held.rows.layers[title(node)]?.column(for: ids)
        held.rows.layers[title(node)] = .init(rows: .init(ids), column: try Self.value(of: node, result, ids.count, old: old))
        record(held, for: node.id)
    }

    /// A value on each point of a curve. Curved stretches are read at their display resolution. The curve itself stays as it is.
    func store(_ node: GeometryNode, curve: GeometryCurveSet, fields: GeometrySceneNodes) throws {
        var held = try input(of: node)
        try checkLimit(node, held)
        let flat = try GeometryCurveSet(curve.splines.map { try $0.flattened() })
        let rows = try flat.rows(namespace: RenderPlacement.namespace(node.id))
        let result = try node.fields.map { try fields.fields($0, rows: rows) }
        let old = try held.curve.layers[title(node)]?.column(at: rows.spots)
        var ranges: [Range<Int>] = [], start = 0
        for spline in flat.splines {
            ranges.append(start..<start + spline.points.count)
            start += spline.points.count
        }
        held.curve.layers[title(node)] = .init(rows: ranges, parameters: rows.parameters, closed: flat.splines.map(\.closed),
                                               column: try Self.value(of: node, result, rows.ids.count, old: old))
        record(held, for: node.id)
    }

    /// The new value of each part. Parts outside the selection keep what they had.
    static func value(of node: GeometryNode, _ result: GeometryFieldResult?, _ count: Int, old: FieldColumn?) throws -> FieldColumn {
        let new = result?.columns["value"] ?? .uniform(node.setting("value"))
        guard let chosen = result?.selection, !chosen.allSatisfy({ $0 }), let type = new.type else { return new }
        return try .make(type, count: count) { chosen[$0] ? new[$0] : old?[$0].converted(to: type) ?? .nothing(type) }
    }

    /// Values of mesh points go to the curves made from its edges.
    func edgeCurves(_ values: StoredMeshValues, _ curve: GeometryCurveSet) throws -> StoredCurveValues {
        let mesh = values.mesh, context = GeometryFieldContext(mesh: mesh)
        let places = withExtendedLifetime(mesh) { Dictionary(mesh.vertices.enumerated().map { (SIMD3<Double>(pgVec3d: $1.position), $0) }, uniquingKeysWith: { a, _ in a }) }
        let rows = try curve.rows(namespace: 0), from = rows.positions.map { places[$0] }
        var ranges: [Range<Int>] = [], start = 0
        for spline in curve.splines {
            ranges.append(start..<start + spline.points.count)
            start += spline.points.count
        }
        return StoredCurveValues(layers: try values.layers.mapValues { layer in
            let column = try context.adapt(layer.column, from: layer.domain, to: .vertex), type = column.type ?? .float
            return .init(rows: ranges, parameters: rows.parameters, closed: curve.splines.map(\.closed),
                         column: try .make(type, count: from.count) { i in from[i].map { column[$0] } ?? .nothing(type) })
        })
    }
}
