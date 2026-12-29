import Foundation
import os
import PolyCore
import simd

/// Named values on the parts of one mesh. Each column follows the order of that mesh's own points, edges, faces or corners.
struct StoredMeshValues: Sendable {
    struct Layer: Sendable {
        let domain: GeometryFieldDomain
        let column: FieldColumn
    }

    let mesh: MeshHandle
    var layers: [String: Layer] = [:]

    static func count(_ domain: GeometryFieldDomain, _ mesh: MeshHandle) -> Int {
        switch domain {
        case .vertex: mesh.vertexCount
        case .edge: mesh.edgeCount
        case .face: mesh.faceCount
        case .corner: mesh.cornerCount
        case .point, .instance: 0
        }
    }
}

/// Named values on scattered points or on copies, found by stable ID.
struct StoredRowValues: Sendable {
    final class Rows: Sendable {
        let ids: [UInt64]
        private let made = OSAllocatedUnfairLock<[UInt64: Int]?>(initialState: nil)
        /// Made on first use. Results are shared between threads.
        var index: [UInt64: Int] {
            made.withLock { known in
                if let known { return known }
                let result = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                known = result
                return result
            }
        }
        init(_ ids: [UInt64]) { self.ids = ids }
    }
    struct Layer: Sendable {
        let rows: Rows
        let column: FieldColumn

        /// A joined attribute covers all copies, even the ones whose branch
        /// did not provide it. Share that membership across sparse columns.
        var joinedRows: Rows?

        /// On a color layer, these copies previously belonged to a numeric
        /// join. Its implicit zero widens to opaque black. Explicit values win.
        var opaqueZeroRows: Rows?

        func opaqueZeros(afterJoiningAs type: GeometryFieldType) -> Rows? {
            guard type == .color else { return nil }
            return column.type == .color ? opaqueZeroRows : joinedRows
        }

        func value(_ id: UInt64) -> NodeValue? {
            if let i = rows.index[id] { return column[i] }
            guard joinedRows?.index[id] != nil, let type = column.type else { return nil }
            if type == .color, opaqueZeroRows?.index[id] == nil { return .color(.zero) }
            return .nothing(type)
        }

        func column(for ids: [UInt64]) throws -> FieldColumn {
            if ids == rows.ids { return column }
            let type = column.type ?? .float
            return try .make(type, count: ids.count) { value(ids[$0]) ?? .nothing(type) }
        }
    }
    var layers: [String: Layer] = [:]
}

extension NodeValue {
    /// What a part has when nothing was stored on it.
    static func nothing(_ type: GeometryFieldType) -> NodeValue {
        switch type {
        case .float: .float(0)
        case .int: .int(0)
        case .bool: .bool(false)
        case .vec3: .vec3(.zero)
        case .color: .color(SIMD4(0, 0, 0, 1))
        }
    }
}

/// For each part of a new mesh, the old parts its values come from.
struct StoredValueOrigins {
    /// Up to three old rows with their shares. No rows means the part is new and holds nothing.
    var rows: [SIMD3<Int32>]
    var shares: [SIMD3<Float>]

    init(count: Int) {
        rows = Array(repeating: SIMD3(repeating: -1), count: count)
        shares = Array(repeating: .zero, count: count)
    }

    mutating func set(_ i: Int, _ source: Int) {
        rows[i] = SIMD3(Int32(source), -1, -1)
        shares[i] = SIMD3(1, 0, 0)
    }

    func gather(_ column: FieldColumn) throws -> FieldColumn {
        guard let type = column.type else { throw PolyCoreError.invalidOperation("A stored value has no type.") }
        if column.isUniform, rows.allSatisfy({ $0.x >= 0 }) { return column }
        return try .make(type, count: rows.count) { i in
            let row = rows[i], share = shares[i]
            guard row.x >= 0 else { return .nothing(type) }
            if row.y < 0 { return column[Int(row.x)] }
            // Numbers blend. Whole numbers and choices come from the nearest part.
            var sum = SIMD4<Double>.zero
            var best = 0
            for k in 0..<3 where row[k] >= 0 {
                if share[k] > share[best] { best = k }
                switch column[Int(row[k])] {
                case .float(let x): sum.x += x * Double(share[k])
                case .vec3(let x): sum += SIMD4(x, 0) * Double(share[k])
                case .color(let x): sum += x * Double(share[k])
                default: break
                }
            }
            switch type {
            case .float: return .float(sum.x)
            case .vec3: return .vec3(SIMD3(sum.x, sum.y, sum.z))
            case .color: return .color(sum)
            case .int, .bool: return column[Int(row[best])]
            }
        }
    }
}

/// Finds where the parts of a new mesh come from. A part that kept its ID kept its value. The others take the value
/// of the face they were pulled from, or of the nearest place on the old surface.
final class StoredValueTracer {
    enum Method {
        /// The tool keeps the ID of every part that is still the same part.
        case identity
        /// Like identity, and new sides belong to the faces that were pulled out.
        case extrude
        /// All IDs may be new, but the surface is where it was.
        case place
    }

    let sources: [MeshHandle]
    let target: MeshHandle
    let method: Method
    /// Made only when some part is really new.
    private var made: [MeshSurfaceIndex?]?
    private let faceRows: [[UInt64: Int]]
    private let vertexRows: [[UInt64: Int]]
    private lazy var edgeRows = sources.map { mesh in
        withExtendedLifetime(mesh) { Dictionary(uniqueKeysWithValues: mesh.edges.enumerated().map { ($1.id, $0) }) }
    }
    /// The face of every corner of the new mesh.
    private lazy var cornerFaces = withExtendedLifetime(target) {
        var faces = Array(repeating: 0, count: target.cornerCount)
        for (f, face) in target.faces.enumerated() {
            for c in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { faces[c] = f }
        }
        return faces
    }

    init(_ sources: [MeshHandle], to target: MeshHandle, method: Method) throws {
        self.sources = sources
        self.target = target
        self.method = method
        faceRows = sources.map { Dictionary(uniqueKeysWithValues: $0.faces.enumerated().map { ($1.id, $0) }) }
        vertexRows = sources.map { Dictionary(uniqueKeysWithValues: $0.vertices.enumerated().map { ($1.id, $0) }) }
    }

    private func offset(_ domain: GeometryFieldDomain, _ source: Int) -> Int {
        sources[..<source].reduce(0) { $0 + StoredMeshValues.count(domain, $1) }
    }

    private static func ids(_ domain: GeometryFieldDomain, _ mesh: MeshHandle) -> [UInt64] {
        withExtendedLifetime(mesh) {
            switch domain {
            case .vertex: mesh.vertices.map(\.id)
            case .edge: mesh.edges.map(\.id)
            case .face: mesh.faces.map(\.id)
            case .corner: mesh.corners.map(\.id)
            case .point, .instance: []
            }
        }
    }

    func origins(_ domain: GeometryFieldDomain) throws -> StoredValueOrigins {
        let ids = Self.ids(domain, target)
        var result = StoredValueOrigins(count: ids.count)
        if method != .place, let source = sources.first {
            let known = Dictionary(uniqueKeysWithValues: Self.ids(domain, source).enumerated().map { ($1, $0) })
            for (i, id) in ids.enumerated() { if let row = known[id] { result.set(i, row) } }
        }
        let missing = ids.indices.filter { result.rows[$0].x < 0 }
        guard !missing.isEmpty else { return result }
        if method == .identity, domain == .face { cutFaces(&result) }
        if method != .place, domain == .corner { try cutCorners(&result) }
        if method == .extrude {
            switch domain {
            case .face: pulledFaces(&result)
            case .vertex: pulledPoints(&result)
            default: break
            }
        }
        guard missing.contains(where: { result.rows[$0].x < 0 }) else { return result }
        let indices = try indices()
        for (n, i) in missing.enumerated() where result.rows[i].x < 0 {
            if n & 4095 == 0 { try Task.checkCancellation() }
            nearest(domain, i, indices, &result)
        }
        return result
    }

    private func indices() throws -> [MeshSurfaceIndex?] {
        if let made { return made }
        let result = try sources.map { $0.faceCount > 0 ? try $0.makeSurfaceIndex().get() : nil }
        made = result
        return result
    }

    /// A new side takes the value of the face that was pulled out, which is the neighbor with the most new points.
    private func pulledFaces(_ result: inout StoredValueOrigins) {
        withExtendedLifetime(target) {
            let corners = target.corners, old = vertexRows[0]
            var neighbors: [UInt64: [(face: Int, new: Int)]] = [:]
            for (f, face) in target.faces.enumerated() where result.rows[f].x >= 0 {
                let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
                let new = range.count { old[corners[$0].vertexID] == nil }
                guard new > 0 else { continue }
                for c in range { neighbors[corners[c].edgeID, default: []].append((f, new)) }
            }
            let known = result.rows
            for (f, face) in target.faces.enumerated() where known[f].x < 0 {
                let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
                let best = range.flatMap { neighbors[corners[$0].edgeID] ?? [] }.max { $0.new < $1.new }
                if let best { result.set(f, Int(known[best.face].x)) }
            }
        }
    }

    /// A new point takes the value of the old point it was pulled from.
    private func pulledPoints(_ result: inout StoredValueOrigins) {
        withExtendedLifetime(target) {
            let known = result.rows
            for edge in target.edges {
                guard let a = target.index(ofVertex: edge.v0), let b = target.index(ofVertex: edge.v1) else { continue }
                if known[a].x >= 0, known[b].x < 0 { result.set(b, Int(known[a].x)) }
                if known[b].x >= 0, known[a].x < 0 { result.set(a, Int(known[b].x)) }
            }
        }
    }

    private func position(_ mesh: MeshHandle, _ vertex: UInt64) -> SIMD3<Double> {
        mesh.index(ofVertex: vertex).map { SIMD3(pgVec3d: mesh.vertices[$0].position) } ?? .zero
    }

    private func center(_ mesh: MeshHandle, face: Int) -> SIMD3<Double> {
        let record = mesh.faces[face]
        let range = Int(record.cornerStart)..<Int(record.cornerStart) + Int(record.cornerCount)
        return range.reduce(.zero) { $0 + position(mesh, mesh.corners[$1].vertexID) } / Double(max(1, range.count))
    }

    private func nearest(_ domain: GeometryFieldDomain, _ i: Int, _ indices: [MeshSurfaceIndex?], _ result: inout StoredValueOrigins) {
        withExtendedLifetime(target) {
            let place: SIMD3<Double>
            switch domain {
            case .vertex: place = SIMD3(pgVec3d: target.vertices[i].position)
            case .edge:
                let edge = target.edges[i]
                place = (position(target, edge.v0) + position(target, edge.v1)) / 2
            case .face: place = center(target, face: i)
            case .corner:
                // Just inside its own face, so that a corner on a border does not read from the face beside it.
                place = simd_mix(position(target, target.corners[i].vertexID), center(target, face: cornerFaces[i]), SIMD3(repeating: 0.01))
            case .point, .instance: return
            }
            find(domain, at: place, i, indices, &result)
        }
    }

    /// The old parts nearest to each of some places, for points scattered on a surface.
    func origins(_ domain: GeometryFieldDomain, at places: [SIMD3<Double>]) throws -> StoredValueOrigins {
        var result = StoredValueOrigins(count: places.count)
        let indices = try indices()
        for (i, place) in places.enumerated() {
            if i & 4095 == 0 { try Task.checkCancellation() }
            find(domain, at: place, i, indices, &result)
        }
        return result
    }

    private func find(_ domain: GeometryFieldDomain, at place: SIMD3<Double>, _ i: Int, _ indices: [MeshSurfaceIndex?], _ result: inout StoredValueOrigins) {
        withExtendedLifetime(sources) {
            var found: (source: Int, hit: SurfaceHit)?
            for (s, index) in indices.enumerated() {
                if let hit = index?.nearest(to: place), hit.distance < found?.hit.distance ?? .infinity { found = (s, hit) }
            }
            guard let (s, hit) = found, let f = faceRows[s][hit.faceID] else { return }
            let mesh = sources[s], start = offset(domain, s), face = mesh.faces[f]
            let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
            switch domain {
            case .face: result.set(i, start + f)
            case .edge:
                func far(_ c: Int) -> Double {
                    let next = c + 1 == range.upperBound ? range.lowerBound : c + 1
                    return simd_distance_squared((position(mesh, mesh.corners[c].vertexID) + position(mesh, mesh.corners[next].vertexID)) / 2, place)
                }
                if let best = range.min(by: { far($0) < far($1) }), let row = edgeRows[s][mesh.corners[best].edgeID] { result.set(i, start + row) }
            case .vertex, .corner:
                var k = 0
                for n in 0..<3 {
                    guard let corner = range.first(where: { mesh.corners[$0].id == hit.cornerIDs[n] }),
                          let row = domain == .corner ? corner : vertexRows[s][mesh.corners[corner].vertexID] else { continue }
                    result.rows[i][k] = Int32(start + row)
                    result.shares[i][k] = Float(hit.barycentric[n])
                    k += 1
                }
            case .point, .instance: break
            }
        }
    }

    /// A face cut from an old one has only that face's points. This holds even after the points moved.
    private func cutFaces(_ result: inout StoredValueOrigins) {
        guard sources.count == 1 else { return }
        let source = sources[0]
        withExtendedLifetime((source, target)) {
            var around: [UInt64: Set<Int>] = [:]
            for (f, face) in source.faces.enumerated() {
                for c in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { around[source.corners[c].vertexID, default: []].insert(f) }
            }
            for (f, face) in target.faces.enumerated() where result.rows[f].x < 0 {
                var common: Set<Int>?
                for c in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) {
                    let here = around[target.corners[c].vertexID] ?? []
                    common = common?.intersection(here) ?? here
                }
                if let common, common.count == 1 { result.set(f, common.first!) }
            }
        }
    }

    /// A new corner of a known point reads the old corner of that point on the face it was cut from.
    private func cutCorners(_ result: inout StoredValueOrigins) throws {
        guard sources.count == 1 else { return }
        let source = sources[0], faces = try origins(.face)
        withExtendedLifetime((source, target)) {
            for i in result.rows.indices where result.rows[i].x < 0 {
                let f = Int(faces.rows[cornerFaces[i]].x)
                guard f >= 0 else { continue }
                let face = source.faces[f], vertex = target.corners[i].vertexID
                let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
                if let corner = range.first(where: { source.corners[$0].vertexID == vertex }) { result.set(i, corner) }
            }
        }
    }
}
