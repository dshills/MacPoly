import Foundation
import simd

/// Says what is wrong with a mesh that came in as lists, with the places in those lists. Numbers count from 0, as the lists do.
public enum RawMeshProblems {
    /// Up to `limit` problems, or nil if none can be named. `diagnostics` are those of the failed `MeshHandle.buildFromRaw`.
    public static func explain(_ diagnostics: [DiagnosticItem], positions: [SIMD3<Double>], counts: [UInt32], indices: [UInt32], limit: Int = 5) -> String? {
        var faces = [[Int]](), next = 0
        for count in counts {
            guard next + Int(count) <= indices.count else { return nil }
            faces.append(indices[next..<next + Int(count)].map(Int.init))
            next += Int(count)
        }
        var found = [String]()

        // What the lists show by themselves.
        var sides = [SIMD2<Int>: [(face: Int, forward: Bool)]](), order = [SIMD2<Int>](), sets = [[Int]: Int]()
        for (f, face) in faces.enumerated() {
            if let twice = face.first(where: { p in face.lazy.filter { $0 == p }.count > 1 }) {
                found.append("Face \(f) uses point \(twice) more than once. List every point of a face once.")
                continue
            }
            if let other = sets.updateValue(f, forKey: face.sorted()) { found.append("Faces \(other) and \(f) use the same points. Remove one of them.") }
            for i in face.indices {
                let a = face[i], b = face[(i + 1) % face.count], key = SIMD2(min(a, b), max(a, b))
                if sides[key] == nil { order.append(key) }
                sides[key, default: []].append((f, a < b))
            }
        }
        for side in order {
            let uses = sides[side]!, points = "points \(side.x) and \(side.y)"
            if positions.indices.contains(side.y), positions[side.x] == positions[side.y] {
                found.append("Points \(side.x) and \(side.y) are in the same place, and an edge joins them. Use one point for both.")
            }
            if uses.count > 2 {
                found.append("\(list("Face", uses.map(\.face))) share the edge between \(points). Only two faces can share an edge, so remove the others or give them points of their own.")
            } else if uses.count == 2, uses[0].forward == uses[1].forward {
                found.append("Faces \(uses[0].face) and \(uses[1].face) share the edge between \(points) but face opposite ways. Reverse the order of the points in the one that faces inward.")
            }
        }

        // What needs the check of the shape. Points have the first element numbers, faces the ones after them.
        for item in diagnostics {
            guard let element = item.targetEntity.flatMap(Int.init), element > 0 else { continue }
            let point = element - 1, f = element - 1 - positions.count
            if positions.indices.contains(point) {
                guard item.message.contains("touch at a single vertex") else { continue }
                let groups = fans(around: point, faces: faces)
                guard groups.count > 1 else { continue }
                let named = groups.prefix(3).map { list("face", $0) }.joined(separator: " and ")
                found.append("At point \(point), \(named)\(groups.count > 3 ? " and more" : "") touch without sharing an edge. Give each group its own copy of the point.")
            } else if faces.indices.contains(f) {
                // The two halves of a crossed outline can cancel out, which looks like no area.
                let flat = item.message.contains("no area") || item.message.contains("almost without area")
                if item.message.contains("crosses itself") || (flat && spreads(faces[f].map { positions[$0] })) {
                    found.append("The outline of face \(f) crosses itself. List its points in order around the face, or split it into triangles.")
                } else if flat {
                    found.append("Face \(f) has no area, because its points lie on one line or in one place. Move them apart or remove the face.")
                } else if item.message.contains("lie on one line") {
                    found.append("Three neighboring points of face \(f) lie on one line, so part of it has no area. Move or remove the middle one.")
                }
            }
        }
        guard !found.isEmpty else { return nil }
        let more = found.count - limit
        return found.prefix(limit).joined(separator: " ") + (more > 0 ? " There \(more == 1 ? "is 1 more problem" : "are \(more) more problems") like these." : "")
            + " Points and faces count from 0."
    }

    /// Whether the points lie clearly apart in more than one direction.
    private static func spreads(_ points: [SIMD3<Double>]) -> Bool {
        guard let first = points.first, let far = points.max(by: { simd_distance($0, first) < simd_distance($1, first) }) else { return false }
        let along = far - first, size = simd_length(along)
        return size > 0 && points.contains { simd_length(simd_cross($0 - first, along)) > 1e-4 * size * size }
    }

    /// The faces at a point, in groups that hang together through edges at that point.
    private static func fans(around point: Int, faces: [[Int]]) -> [[Int]] {
        var groups = [(faces: [Int], ends: Set<Int>)]()
        for (f, face) in faces.enumerated() {
            guard let i = face.firstIndex(of: point) else { continue }
            var made = (faces: [f], ends: Set([face[(i + 1) % face.count], face[(i + face.count - 1) % face.count]]))
            groups.removeAll { group in
                guard !group.ends.isDisjoint(with: made.ends) else { return false }
                made.faces += group.faces
                made.ends.formUnion(group.ends)
                return true
            }
            groups.append(made)
        }
        return groups.map { $0.faces.sorted() }.sorted { $0[0] < $1[0] }
    }

    /// "Face 3", "Faces 3 and 8", "Faces 1, 2, 5 and 2 more".
    private static func list(_ noun: String, _ numbers: [Int]) -> String {
        guard numbers.count > 1 else { return "\(noun) \(numbers.first ?? 0)" }
        let shown = numbers.prefix(numbers.count > 5 ? 4 : 5).map(String.init), rest = numbers.count - shown.count
        return "\(noun)s " + (rest > 0 ? shown.joined(separator: ", ") + " and \(rest) more" : shown.dropLast().joined(separator: ", ") + " and " + shown.last!)
    }
}
