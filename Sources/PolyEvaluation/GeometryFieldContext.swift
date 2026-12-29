import Foundation
import PolyCore
import simd

/// One evaluation's lazy topology views. Mesh transfers use incidence, not
/// geometric proximity. Unconnected points and instances never infer topology.
final class GeometryFieldContext {
    typealias Domain = GeometryFieldDomain
    let mesh: MeshHandle?
    let positions: [SIMD3<Double>]
    let pointIDs: [UInt64]
    /// One tangent and one parameter per point, when the points lie on a curve.
    var tangents: [SIMD3<Double>]?
    var parameters: [Double]?
    /// Set when the rows are points of curves.
    var curveSpots: [CurveSpot]?
    var lookups: GeometrySurfaceLookups?
    private var idsByDomain: [Domain: [UInt64]] = [:]
    /// A wire has endpoints but no incident faces. A loose vertex has neither.
    /// Cache the IDs with no contributors independently for each incidence relation.
    private var unsupported: [Domain: [Domain: Set<UInt64>]] = [:]
    private var remaining = 128_000_000
    private var allocated = 0
    private lazy var vertices = Dictionary(uniqueKeysWithValues: (mesh?.vertices ?? UnsafeBufferPointer(start: nil, count: 0)).enumerated().map { ($1.id, $0) })
    private lazy var edges = Dictionary(uniqueKeysWithValues: (mesh?.edges ?? UnsafeBufferPointer(start: nil, count: 0)).enumerated().map { ($1.id, $0) })

    init(mesh: MeshHandle? = nil, positions: [SIMD3<Double>] = [], ids: [UInt64] = []) {
        self.mesh = mesh
        self.positions = positions
        pointIDs = ids
    }

    func reserve(_ count: Int, stride: Int = 8) throws {
        try Task.checkCancellation()
        guard count >= 0, count <= remaining, allocated <= 536_870_912 - count * stride else {
            throw PolyCoreError.invalidOperation("Field evaluation exceeds the work or memory budget. Reduce geometry or iterations.")
        }
        remaining -= count
        allocated += count * stride
    }

    func ids(_ domain: Domain) throws -> [UInt64] {
        if let existing = idsByDomain[domain] { return existing }
        let result: [UInt64]
        if let mesh {
            switch domain {
            case .vertex: try reserve(mesh.vertexCount); result = mesh.vertices.map(\.id)
            case .edge: try reserve(mesh.edgeCount); result = mesh.edges.map(\.id)
            case .face: try reserve(mesh.faceCount); result = mesh.faces.map(\.id)
            case .corner: try reserve(mesh.corners.count); result = mesh.corners.map(\.id)
            case .point, .instance: throw PolyCoreError.invalidOperation("A mesh does not provide \(domain.rawValue) IDs.")
            }
        } else {
            guard domain == .point || domain == .instance else {
                throw PolyCoreError.invalidOperation("No mesh adjacency for \(domain.rawValue) on scattered points.")
            }
            result = pointIDs
        }
        idsByDomain[domain] = result
        return result
    }

    func source(_ op: GeometryFieldOperation, domain: Domain) throws -> FieldColumn {
        guard let mesh else {
            if op == .position { return .vectors(positions) }
            if op == .curveTangent, let tangents { return .vectors(tangents) }
            if op == .curveParameter, let parameters { return .floats(parameters) }
            if op == .curveTangent || op == .curveParameter {
                throw PolyCoreError.invalidOperation("\(op.title) needs points on a curve. Use it after Curve to Points or in Set Curve Radius.")
            }
            throw PolyCoreError.invalidOperation("Missing \(op.rawValue) on scattered points.")
        }
        func position(_ i: Int) -> SIMD3<Double> {
            let p = mesh.vertices[i].position
            return SIMD3(p.x, p.y, p.z)
        }
        let base: Domain
        let column: FieldColumn
        switch op {
        case .position:
            base = .vertex
            try reserve(mesh.vertexCount, stride: 32)
            column = .vectors(mesh.vertices.indices.map(position))
        case .mask:
            base = .vertex
            try reserve(mesh.vertexCount)
            column = .floats(mesh.vertices.map { Double($0.mask) })
        case .uv:
            base = .corner
            try reserve(mesh.corners.count, stride: 32)
            column = .vectors(mesh.corners.map { SIMD3(Double($0.uv.x), Double($0.uv.y), 0) })
        case .materialIndex:
            base = .face
            try reserve(mesh.faceCount)
            column = .ints(mesh.faces.map { Int($0.materialSlot) })
        case .edgeLength:
            base = .edge
            try reserve(mesh.edgeCount)
            column = .floats(mesh.edges.map { simd_distance(position(vertices[$0.v0]!), position(vertices[$0.v1]!)) })
        case .normal, .faceArea:
            base = .face
            try reserve(mesh.faceCount, stride: 32)
            column = try .make(op == .normal ? .vec3 : .float, count: mesh.faceCount) { i in
                let face = mesh.faces[i]
                let begin = Int(face.cornerStart), end = begin + Int(face.cornerCount)
                var area = SIMD3<Double>.zero
                func corner(_ i: Int) -> SIMD3<Double> { position(self.vertices[mesh.corners[i].vertexID]!) }
                let start = corner(begin)
                for j in (begin + 1)..<(end - 1) {
                    area += simd_cross(corner(j) - start, corner(j + 1) - start)
                }
                if op == .faceArea { return .float(simd_length(area) * 0.5) }
                return .vec3(simd_length_squared(area) > 0 ? simd_normalize(area) : .zero)
            }
        case .curveTangent, .curveParameter:
            throw PolyCoreError.invalidOperation("\(op.title) needs points on a curve. Use it after Curve to Points or in Set Curve Radius.")
        default: throw PolyCoreError.invalidOperation("Unsupported field source.")
        }
        let result = try adapt(column, from: base, to: domain)
        if op == .normal, domain != .face, case .vectors(let values) = result {
            return .vectors(values.map { simd_length_squared($0) > 0 ? simd_normalize($0) : .zero })
        }
        return result
    }

    private func adaptUniform(_ value: NodeValue, from: Domain, to: Domain, mesh: MeshHandle,
                              targets: [UInt64]) throws -> FieldColumn {
        let original = FieldColumn.uniform(value)
        guard let type = value.fieldType, !targets.isEmpty else { return original }
        // Match the dense incidence sum with no contributors, including alpha.
        let zero: NodeValue = type == .color ? .color(.zero) : .nothing(type)
        guard value != zero else { return original }
        let source: Domain
        switch (from, to) {
        case (.edge, .vertex): source = .edge
        case (.face, .vertex), (.corner, .vertex), (.face, .edge), (.corner, .edge): source = .face
        default: return original // Every target necessarily has a contributor.
        }
        guard (source == .edge ? mesh.edgeCount : mesh.cornerCount) > 0 else { return .uniform(zero) }
        let missing: Set<UInt64>
        if let cached = unsupported[source]?[to] {
            missing = cached
        } else {
            try reserve(targets.count, stride: 32)
            var ids = Set(targets)
            if source == .edge {
                for (i, edge) in mesh.edges.enumerated() {
                    if i & 16383 == 0 { try Task.checkCancellation() }
                    ids.remove(edge.v0)
                    ids.remove(edge.v1)
                    if ids.isEmpty { break }
                }
            } else {
                for (i, corner) in mesh.corners.enumerated() {
                    if i & 16383 == 0 { try Task.checkCancellation() }
                    ids.remove(to == .vertex ? corner.vertexID : corner.edgeID)
                    if ids.isEmpty { break }
                }
            }
            missing = ids.isEmpty ? [] : ids
            unsupported[source, default: [:]][to] = missing
        }
        guard !missing.isEmpty else { return original }
        try reserve(targets.count, stride: type == .vec3 || type == .color ? 32 : 8)
        return try .make(type, count: targets.count) { i in
            missing.contains(targets[i]) ? zero : value
        }
    }

    /// Numeric transfers use the arithmetic mean of incident source elements,
    /// integers round to nearest with ties away from zero. Boolean selection requires all endpoints for
    /// an edge or face, and any incident source when projecting downwards.
    func adapt(_ values: FieldColumn, from: Domain, to: Domain) throws -> FieldColumn {
        if from == to { return values }
        let targets = try ids(to)
        guard let mesh else { return values }
        if case .uniform(let value) = values {
            return try adaptUniform(value, from: from, to: to, mesh: mesh, targets: targets)
        }
        let n = targets.count
        guard let type = values.type else { throw PolyCoreError.invalidOperation("Missing field type.") }
        // An Int-sized number of Int values fits in Int128, even at either limit.
        // Allocate just one kind of accumulator for this transfer.
        try reserve(n, stride: type == .int ? 32 : 72)
        var integerSums = Array(repeating: Int128.zero, count: type == .int ? n : 0)
        var sums = Array(repeating: SIMD4<Double>.zero, count: type == .int ? 0 : n)
        var counts = Array(repeating: 0, count: n)
        func add(_ i: Int, _ j: Int) {
            counts[j] += 1
            switch values[i] {
            case .float(let x): sums[j].x += x
            case .int(let x): integerSums[j] += Int128(x)
            case .bool(let x): sums[j].x += x ? 1 : 0
            case .vec3(let x): sums[j] += SIMD4(x, 0)
            case .color(let x): sums[j] += x
            case .string: break
            }
        }
        if (from == .edge && to == .vertex) || (from == .vertex && to == .edge) {
            for (i, edge) in mesh.edges.enumerated() {
                for vertex in [edge.v0, edge.v1] {
                    let j = vertices[vertex]!
                    if from == .edge { add(i, j) } else { add(j, i) }
                }
            }
        } else {
            for (f, face) in mesh.faces.enumerated() {
                let begin = Int(face.cornerStart), end = begin + Int(face.cornerCount)
                for i in begin..<end {
                    let corner = mesh.corners[i]
                    func index(_ domain: Domain) -> Int {
                        switch domain {
                        case .vertex: vertices[corner.vertexID]!
                        case .edge: edges[corner.edgeID]!
                        case .face: f
                        default: i
                        }
                    }
                    add(index(from), index(to))
                    if from == .edge && to == .corner || from == .corner && to == .edge {
                        let previous = edges[mesh.corners[i == begin ? end - 1 : i - 1].edgeID]!
                        if from == .edge { add(previous, i) } else { add(i, previous) }
                    }
                }
            }
        }
        return try .make(type, count: n) { i in
            let count = max(1, counts[i])
            func mean() -> SIMD4<Double> { sums[i] / Double(count) }
            switch type {
            case .float: return .float(mean().x)
            case .int:
                let sum = integerSums[i]
                if count == 1 { return .int(Int(sum)) }
                let divisor = Int128(count)
                let (whole, remainder) = sum.quotientAndRemainder(dividingBy: divisor)
                let adjust = abs(remainder) * 2 >= divisor ? sum.signum() : 0
                return .int(Int(whole + adjust))
            case .bool:
                let all = to == .face || to == .edge && from != .face || from == .corner
                return .bool(all ? mean().x == 1 : mean().x > 0)
            case .vec3:
                let v = mean()
                return .vec3(SIMD3(v.x, v.y, v.z))
            case .color: return .color(mean())
            }
        }
    }
}
