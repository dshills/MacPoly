import Foundation
import PolyGeometry
import simd

extension PartWords {
    /// What the words measure on a mesh. Everything is in the mesh's own axes, where up is Y and front is Z.
    final class Shape {
        /// Faces within this of a direction look that way.
        private static let facingLimit = cos(35.0 * .pi / 180)
        /// Edges that turn by more than this are corners.
        private static let cornerLimit = cos(30.0 * .pi / 180)

        private let mesh: MeshHandle
        private let low: SIMD3<Double>, size: SIMD3<Double>

        init(_ mesh: MeshHandle) {
            self.mesh = mesh
            let box = mesh.bounds
            low = box.min
            size = box.max - box.min
        }

        private lazy var places: [UInt64: SIMD3<Double>] = Dictionary(uniqueKeysWithValues: mesh.vertices.lazy.map { ($0.id, SIMD3(pgVec3d: $0.position)) })
        private lazy var ends: [UInt64: (UInt64, UInt64)] = Dictionary(uniqueKeysWithValues: mesh.edges.lazy.map { ($0.id, ($0.v0, $0.v1)) })
        private lazy var normals: [UInt64: SIMD3<Double>] = Dictionary(uniqueKeysWithValues: mesh.faces.lazy.map { ($0.id, self.mesh.faceNormal(faceID: $0.id)) })
        private lazy var around: (points: [UInt64: [UInt64]], edges: [UInt64: [UInt64]], sides: [UInt64: [UInt64]]) = {
            var points = [UInt64: [UInt64]](), edges = [UInt64: [UInt64]](), sides = [UInt64: [UInt64]]()
            let corners = mesh.corners
            for face in mesh.faces {
                let own = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)]
                points[face.id] = own.map(\.vertexID)
                edges[face.id] = own.map(\.edgeID)
                for corner in own { sides[corner.edgeID, default: []].append(face.id) }
            }
            return (points, edges, sides)
        }()

        // MARK: Places

        func everything(_ domain: ComponentDomain) -> Set<UInt64> {
            switch domain {
            case .vertex: return Set(mesh.vertices.lazy.map(\.id))
            case .edge: return Set(mesh.edges.lazy.map(\.id))
            case .face: return Set(mesh.faces.lazy.map(\.id))
            }
        }

        func middle(_ id: UInt64, _ domain: ComponentDomain) -> SIMD3<Double> {
            switch domain {
            case .vertex: return places[id] ?? .zero
            case .edge: return ends[id].map { ((places[$0.0] ?? .zero) + (places[$0.1] ?? .zero)) / 2 } ?? .zero
            case .face: return mesh.faceCenter(faceID: id)
            }
        }

        /// Where the middle of something lies between the ends of the mesh, from 0 to 1 on each axis.
        func fraction(_ id: UInt64, _ domain: ComponentDomain) -> SIMD3<Double> {
            let p = middle(id, domain) - low
            return SIMD3(size.x > 0 ? p.x / size.x : 0.5, size.y > 0 ? p.y / size.y : 0.5, size.z > 0 ? p.z / size.z : 0.5)
        }

        /// What belongs to a part: the corners and edges of its faces, and faces or edges that lie in it with every corner.
        func touching(_ ids: Set<UInt64>, from: ComponentDomain, to: ComponentDomain) -> Set<UInt64> {
            switch (from, to) {
            case (.face, .edge): return ids.reduce(into: []) { $0.formUnion(around.edges[$1] ?? []) }
            case (.face, .vertex): return ids.reduce(into: []) { $0.formUnion(around.points[$1] ?? []) }
            case (.edge, .vertex): return ids.reduce(into: []) { if let (a, b) = ends[$1] { $0.insert(a); $0.insert(b) } }
            case (.edge, .face): return ids.reduce(into: []) { $0.formUnion(around.sides[$1] ?? []) }
            case (.vertex, .edge): return Set(ends.lazy.filter { ids.contains($0.value.0) && ids.contains($0.value.1) }.map(\.key))
            case (.vertex, .face): return Set(around.points.lazy.filter { $0.value.contains(where: ids.contains) }.map(\.key))
            default: return ids
            }
        }

        // MARK: Faces

        func facing(_ way: SIMD3<Double>) -> Set<UInt64> { Set(normals.lazy.filter { simd_dot($0.value, way) >= Self.facingLimit }.map(\.key)) }

        lazy var sides: Set<UInt64> = Set(normals.lazy.filter { abs($0.value.y) < Self.facingLimit }.map(\.key))

        private var known: [SIMD3<Double>: Set<UInt64>] = [:]

        /// Faces that look one way and reach the end of the mesh there. The floor inside a cup looks up, and its top is the rim.
        func outermost(_ way: SIMD3<Double>) -> Set<UInt64> {
            if let found = known[way] { return found }
            func height(_ face: UInt64) -> Double { (around.points[face] ?? []).lazy.compactMap { self.places[$0] }.map { simd_dot($0, way) }.max() ?? -.infinity }
            let end = places.values.lazy.map { simd_dot($0, way) }.max() ?? 0, near = max(simd_length(size) * 0.01, 1e-9)
            let found = pieces(facing(way)).filter { $0.contains { height($0) >= end - near } }.reduce(into: Set<UInt64>()) { $0.formUnion($1) }
            known[way] = found
            return found
        }

        /// Faces whose corners carry more than half of the weight. The sides of a box do not belong to a group of its upper corners.
        func faces(where weight: (UInt64) -> Double) -> Set<UInt64> {
            Set(around.points.compactMap { face, points in !points.isEmpty && points.reduce(0) { $0 + weight($1) } > 0.5 * Double(points.count) + 1e-6 ? face : nil })
        }

        /// Faces that hang together over their edges.
        private func pieces(_ faces: Set<UInt64>) -> [Set<UInt64>] {
            var left = faces, found = [Set<UInt64>]()
            while let start = left.first {
                left.remove(start)
                var piece: Set<UInt64> = [start], open = [start]
                while let face = open.popLast() {
                    for edge in around.edges[face] ?? [] { for next in around.sides[edge] ?? [] where left.remove(next) != nil { piece.insert(next); open.append(next) } }
                }
                found.append(piece)
            }
            return found
        }

        // MARK: Edges

        lazy var openEdges: Set<UInt64> = Set(mesh.edges.lazy.map(\.id).filter { (self.around.sides[$0]?.count ?? 0) == 1 })

        lazy var sharpEdges: Set<UInt64> = Set(mesh.edges.lazy.filter { edge in
            guard let sides = self.around.sides[edge.id], sides.count == 2 else { return true }
            guard edge.flags & PG_EDGE_SHARP.rawValue == 0 else { return true }
            return simd_dot(self.normals[sides[0]] ?? .zero, self.normals[sides[1]] ?? .zero) < Self.cornerLimit
        }.map(\.id))

        func marked(_ flag: UInt32) -> Set<UInt64> { Set(mesh.edges.lazy.filter { $0.flags & flag != 0 }.map(\.id)) }

        /// Within 10 degrees of upright, or of level.
        func edges(vertical: Bool) -> Set<UInt64> {
            Set(ends.lazy.filter { _, ends in
                guard let a = self.places[ends.0], let b = self.places[ends.1], simd_distance(a, b) > 0 else { return false }
                let rise = abs(b.y - a.y) / simd_distance(a, b)
                return vertical ? rise >= cos(10.0 * .pi / 180) : rise <= sin(10.0 * .pi / 180)
            }.map(\.key))
        }

        func edges(between a: Set<UInt64>, and b: Set<UInt64>) -> Set<UInt64> {
            Set(around.sides.lazy.filter { $0.value.contains(where: a.contains) && $0.value.contains(where: { b.contains($0) && !a.contains($0) }) }.map(\.key))
        }

        /// The edges around each piece. Inner loops go around its holes.
        func outline(of faces: Set<UInt64>, loops: String?) -> Set<UInt64> {
            var result = Set<UInt64>()
            for piece in pieces(faces) {
                let edges = touching(piece, from: .face, to: .edge).filter { edge in (around.sides[edge] ?? []).filter(piece.contains).count == 1 }
                guard let loops else { result.formUnion(edges); continue }
                let all = self.loops(edges)
                guard let outer = all.indices.max(by: { span(all[$0]) < span(all[$1]) }) else { continue }
                for index in all.indices where (index == outer) == (loops == "outer") { result.formUnion(all[index]) }
            }
            return result
        }

        private func span(_ edges: Set<UInt64>) -> Double {
            let box = BoundingBox3d(points: touching(edges, from: .edge, to: .vertex).compactMap { places[$0] })
            return box.isValid ? simd_length(box.max - box.min) : 0
        }

        private func loops(_ edges: Set<UInt64>) -> [Set<UInt64>] {
            var at = [UInt64: [UInt64]]()
            for edge in edges { if let (a, b) = ends[edge] { at[a, default: []].append(edge); at[b, default: []].append(edge) } }
            var left = edges, found = [Set<UInt64>]()
            while let start = left.first {
                left.remove(start)
                var loop: Set<UInt64> = [start], open = [start]
                while let edge = open.popLast(), let (a, b) = ends[edge] {
                    for next in (at[a] ?? []) + (at[b] ?? []) where left.remove(next) != nil { loop.insert(next); open.append(next) }
                }
                found.append(loop)
            }
            return found
        }
    }
}
