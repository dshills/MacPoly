import Foundation
import PolyCore
import simd

/// A polygon mesh as exchange files store it: shared control points, and values that belong
/// to face corners.
struct FBXGeometry {
    struct Shape {
        var name: String
        var weight: Double
        /// Channel whose strength the file animates.
        var channel: Int64
        /// Strength at which the shape is fully on.
        var full: Double
        var points: [Int]
        var deltas: [SIMD3<Double>]
    }

    struct Cluster {
        var model: Int64
        var points: [Int]
        var weights: [Double]
        /// Mesh to joint when the skin was bound.
        var toJoint: simd_double4x4?
        /// Joint to world when the skin was bound.
        var joint: simd_double4x4?
    }

    let name: String
    var points = [SIMD3<Double>]()
    var counts = [UInt32]()
    /// Control point of every kept corner.
    var corners = [UInt32]()
    var normals: [SIMD3<Double>]?
    var maps = [(name: String, values: [SIMD2<Float>])]()
    var colors = [(name: String, values: [SIMD4<Float>])]()
    var slots: [Int]?
    var shapes = [Shape]()
    var clusters = [Cluster]()
    var dualQuaternion = false
    /// Plain-language facts about what this mesh lost.
    var notes = [String]()

    init(name: String) { self.name = name }

    init(_ object: FBXDocument.Object, in file: FBXDocument, deformers: Bool) throws {
        name = object.name
        let node = object.node
        let label = object.name.isEmpty ? "A mesh" : "‘\(object.name)’"
        func fail(_ detail: String) -> ExchangeError { .invalidInput("\(label) \(detail)") }

        let coordinates = node["Vertices"]?.properties.first?.doubles ?? []
        let indices = node["PolygonVertexIndex"]?.properties.first?.longs ?? []
        guard coordinates.count % 3 == 0, coordinates.count / 3 <= 2 * ProfileMesh.limit * 2, indices.count <= ExchangeLimits.maxMeshTriangles * 3 else {
            throw fail("is damaged or too large.")
        }
        points = stride(from: 0, to: coordinates.count, by: 3).map { SIMD3(coordinates[$0], coordinates[$0 + 1], coordinates[$0 + 2]) }
        guard points.allSatisfy({ $0.isFinite && simd_reduce_max(abs($0)) < 1e12 }) else { throw fail("has invalid vertex positions.") }

        // Values are looked up by the corner's place in the file, so remember it for kept corners.
        var source = [Int](), polygon = [Int](), start = 0, number = 0, dropped = 0
        source.reserveCapacity(indices.count)
        corners.reserveCapacity(indices.count)
        for (corner, index) in indices.enumerated() {
            if corner % 65_536 == 0 { try Task.checkCancellation() }
            // A complemented index closes its polygon.
            let point = index < 0 ? ~index : index
            guard point < Int64(points.count) else { throw fail("refers to a missing vertex.") }
            corners.append(UInt32(point))
            source.append(corner)
            guard index < 0 else { continue }
            let count = corners.count - start
            guard count <= 4096 else { throw fail("has a face with more than 4,096 corners.") }
            if count < 3 {
                corners.removeLast(count)
                source.removeLast(count)
                dropped += 1
            } else {
                counts.append(UInt32(count))
                polygon.append(number)
                start = corners.count
            }
            number += 1
        }
        guard corners.count == start else { throw fail("ends in the middle of a face.") }
        if dropped > 0 { notes.append("\(label) has \(dropped) loose edges or points stored as faces. They were left out.") }

        var owner = [Int]()
        owner.reserveCapacity(corners.count)
        for (face, count) in counts.enumerated() { for _ in 0..<count { owner.append(face) } }
        let cornerPoints = corners

        /// Resolves one layer into a value index per kept corner, or per kept face. Minus one means no value.
        func resolve(_ layer: FBXNode, _ indexName: String, count: Int, faces: Bool = false) throws -> [Int]? {
            let mapping = layer["MappingInformationType"]?.properties.first?.string ?? ""
            let reference = layer["ReferenceInformationType"]?.properties.first?.string ?? "Direct"
            let table = reference == "Direct" ? nil : layer[indexName]?.properties.first?.longs
            guard reference == "Direct" || (reference == "IndexToDirect" || reference == "Index") else { return nil }
            // Some writers name an index table and then leave it out.
            func value(_ element: Int) throws -> Int {
                var result = element
                if let table {
                    guard element < table.count else { throw fail("has a \(layer.name) layer that is too short.") }
                    if table[element] < 0 { return -1 }
                    result = Int(clamping: table[element])
                }
                guard result < count else { throw fail("has a \(layer.name) layer that is too short.") }
                return result
            }
            switch mapping {
            case "ByPolygonVertex" where !faces: return try source.map(value)
            case "ByVertice", "ByVertex": return faces ? nil : try cornerPoints.map { try value(Int($0)) }
            case "ByPolygon": return faces ? try polygon.map(value) : try owner.map { try value(polygon[$0]) }
            case "AllSame": return Array(repeating: count > 0 ? try value(0) : -1, count: faces ? polygon.count : source.count)
            default: return nil
            }
        }

        func layers(_ name: String) -> [FBXNode] {
            node.children.filter { $0.name == name }.enumerated().sorted {
                ($0.element.properties.first?.integer ?? 0, $0.offset) < ($1.element.properties.first?.integer ?? 0, $1.offset)
            }.map(\.element)
        }
        func unreadable(_ what: String) { notes.append("\(label) stores its \(what) in a way MacPoly cannot read. They were left out.") }

        let normalLayers = layers("LayerElementNormal")
        if let layer = normalLayers.first {
            let raw = layer["Normals"]?.properties.first?.doubles ?? []
            if let index = try resolve(layer, "NormalsIndex", count: raw.count / 3) {
                normals = index.map { i in
                    guard i >= 0 else { return .zero }
                    let n = SIMD3(raw[i * 3], raw[i * 3 + 1], raw[i * 3 + 2])
                    return n.isFinite ? n : .zero
                }
            } else { unreadable("normals") }
        }
        if normalLayers.count > 1 { notes.append("\(label) has several sets of normals. The first one was used.") }

        guard layers("LayerElementUV").count <= 32, layers("LayerElementColor").count <= 32 else { throw fail("has more than 32 UV or color layers.") }
        for (number, layer) in layers("LayerElementUV").enumerated() {
            let raw = layer["UV"]?.properties.first?.doubles ?? []
            guard let index = try resolve(layer, "UVIndex", count: raw.count / 2) else { unreadable("UV map"); continue }
            let title = layer["Name"]?.properties.first?.string ?? ""
            // FBX measures V from the bottom of the image.
            maps.append((title.isEmpty ? (number == 0 ? "UVMap" : "UVMap \(number + 1)") : title, index.map { i in
                guard i >= 0 else { return .zero }
                let uv = SIMD2(Float(raw[i * 2]), Float(1 - raw[i * 2 + 1]))
                return uv.x.isFinite && uv.y.isFinite ? uv : .zero
            }))
        }
        for (number, layer) in layers("LayerElementColor").enumerated() {
            let raw = layer["Colors"]?.properties.first?.doubles ?? []
            guard let index = try resolve(layer, "ColorIndex", count: raw.count / 4) else { unreadable("vertex colors"); continue }
            let title = layer["Name"]?.properties.first?.string ?? ""
            colors.append((title.isEmpty ? (number == 0 ? "Color" : "Color \(number + 1)") : title, index.map { i in
                guard i >= 0 else { return .one }
                let c = SIMD4(Float(raw[i * 4]), Float(raw[i * 4 + 1]), Float(raw[i * 4 + 2]), Float(raw[i * 4 + 3]))
                return c.x.isFinite && c.y.isFinite && c.z.isFinite && c.w.isFinite ? c : .one
            }))
        }
        if let layer = layers("LayerElementMaterial").first {
            // The table holds slot numbers themselves, whatever the reference mode says.
            let raw = layer["Materials"]?.properties.first?.longs ?? []
            var direct = layer
            direct.children.removeAll { $0.name == "ReferenceInformationType" }
            if let index = try resolve(direct, "", count: raw.count, faces: true) {
                slots = index.map { $0 < 0 ? 0 : Int(clamping: raw[$0]) }
            } else { unreadable("material assignment") }
        }
        let extra = Set(node.children.map(\.name)).intersection(["LayerElementEdgeCrease", "LayerElementVertexCrease", "LayerElementHole", "LayerElementVisibility",
                                                                 "LayerElementUserData", "LayerElementPolygonGroup"])
        if !extra.isEmpty {
            notes.append("\(label): \(extra.map { String($0.dropFirst("LayerElement".count)) }.sorted().joined(separator: ", ")) data was left out.")
        }
        if deformers { try readDeformers(object.id, file, label: label) }
    }

    private static func matrix(_ node: FBXNode?) -> simd_double4x4? {
        guard let v = node?.properties.first?.doubles, v.count == 16, v.allSatisfy(\.isFinite) else { return nil }
        return simd_double4x4((0..<4).map { SIMD4(v[$0 * 4], v[$0 * 4 + 1], v[$0 * 4 + 2], v[$0 * 4 + 3]) })
    }

    private mutating func readDeformers(_ id: Int64, _ file: FBXDocument, label: String) throws {
        func fail(_ detail: String) -> ExchangeError { .invalidInput("\(label) \(detail)") }
        func indices(_ node: FBXNode) throws -> [Int] {
            let raw = node["Indexes"]?.properties.first?.longs ?? []
            guard raw.allSatisfy({ (0..<Int64(points.count)).contains($0) }) else { throw fail("has a deformer that refers to a missing vertex.") }
            return raw.map(Int.init)
        }
        for skin in file.linked(to: id, kind: "Deformer", type: "Skin") {
            let style = skin.node["SkinningType"]?.properties.first?.string ?? "Linear"
            if style == "DualQuaternion" { dualQuaternion = true }
            if style == "Blend" { notes.append("\(label) blends two kinds of skinning. It now uses ordinary linear skinning.") }
            for cluster in file.linked(to: skin.id, kind: "Deformer", type: "Cluster") {
                try Task.checkCancellation()
                guard let joint = file.linked(to: cluster.id, kind: "Model").first else { continue }
                let index = try indices(cluster.node), weights = cluster.node["Weights"]?.properties.first?.doubles ?? []
                guard index.count == weights.count, weights.allSatisfy(\.isFinite) else { throw fail("has damaged skin weights.") }
                if cluster.node["Mode"]?.properties.first?.string == "Additive" {
                    notes.append("\(label) uses additive skin weights. They were read as ordinary weights.")
                }
                clusters.append(.init(model: joint.id, points: index, weights: weights, toJoint: Self.matrix(cluster.node["Transform"]),
                                      joint: Self.matrix(cluster.node["TransformLink"])))
            }
        }
        for blend in file.linked(to: id, kind: "Deformer", type: "BlendShape") {
            for channel in file.linked(to: blend.id, kind: "Deformer", type: "BlendShapeChannel") {
                try Task.checkCancellation()
                let targets = file.linked(to: channel.id, kind: "Geometry", type: "Shape")
                let title = channel.name.isEmpty ? targets.first?.name ?? "" : channel.name
                // One strength per target. Blender stores vertex weights here instead, which do not count.
                let listed = channel.node["FullWeights"]?.properties.first?.doubles ?? []
                let full = listed.count == targets.count ? listed : targets.map { _ in 100 }
                guard let last = targets.indices.max(by: { full[$0] < full[$1] }) else { continue }
                if targets.count > 1 { notes.append("Shape key ‘\(title)’ on \(label) has in-between shapes. Only its final shape was read.") }
                let index = try indices(targets[last].node), raw = targets[last].node["Vertices"]?.properties.first?.doubles ?? []
                guard raw.count == index.count * 3, raw.allSatisfy({ $0.isFinite && abs($0) < 1e12 }) else { throw fail("has a damaged shape key.") }
                let strength = full[last] > 0 && full[last].isFinite ? full[last] : 100
                let percent = channel.number("DeformPercent") ?? channel.node["DeformPercent"]?.properties.first?.number ?? 0
                shapes.append(.init(name: title, weight: percent.isFinite ? percent / strength : 0, channel: channel.id, full: strength, points: index,
                                    deltas: index.indices.map { SIMD3(raw[$0 * 3], raw[$0 * 3 + 1], raw[$0 * 3 + 2]) }))
            }
        }
        let others = file.linked(to: id, kind: "Deformer").filter { !["Skin", "BlendShape"].contains($0.type) }
        if !others.isEmpty { notes.append("\(label): \(Set(others.map(\.type)).sorted().joined(separator: ", ")) deformers were left out.") }
    }
}

// MARK: - Editable meshes

extension FBXGeometry {
    struct Built {
        var mesh: MeshHandle
        /// Control point behind each vertex of the mesh.
        var points: [Int]
        var notes: [String]
    }

    /// Builds an editable mesh after moving every point through `matrix`. Where faces meet in
    /// a way the kernel cannot edit, vertices are doubled so that every face still arrives.
    func mesh(matrix: simd_double4x4, slotCount: Int) throws -> Built? {
        guard !counts.isEmpty else { return nil }
        let linear = matrix.upperLeft3x3, determinant = linear.determinant
        guard determinant.isFinite, abs(determinant) > 1e-30 else { throw ExchangeError.invalidInput("‘\(name)’ is scaled to nothing.") }
        let mirrored = determinant < 0, normalMatrix = linear.inverse.transpose
        let placed = points.map { matrix.transformPoint($0) }
        var remarks = notes

        // Corner order, with each face reversed if the mesh is mirrored.
        var faces = [[Int]](), start = 0
        faces.reserveCapacity(counts.count)
        for count in counts {
            let face = Array(start..<(start + Int(count)))
            faces.append(mirrored ? face.reversed() : face)
            start += Int(count)
        }
        var owners = Array(counts.indices)
        var pointOf = corners.map(Int.init), sources = Array(points.indices)

        let limit = max(1, slotCount)
        var strays = 0
        let slotOf: [UInt32] = (slots ?? []).map {
            if $0 < 0 || $0 >= limit { strays += 1; return 0 }
            return UInt32($0)
        }
        if strays > 0, slotCount > 0 { remarks.append("‘\(name)’ has \(strays) faces with a missing material. They use the first one.") }

        func build() -> Result<(mesh: MeshHandle, status: MeshStatus, diagnostics: [DiagnosticItem]), PolyCoreError> {
            let order = faces.flatMap { $0 }
            return MeshHandle.buildFromRaw(
                positions: sources.map { placed[$0] }, faceCornerCounts: faces.map { UInt32($0.count) },
                faceVertexIndices: order.map { UInt32(pointOf[$0]) }, cornerUVs: maps.first.map { map in order.map { map.values[$0] } },
                cornerNormals: normals.map { values in
                    order.map { SIMD3<Float>((normalMatrix * values[$0]).normalized() ?? .zero) }
                },
                faceMaterialSlots: slotOf.isEmpty ? nil : owners.map { slotOf[$0] })
        }
        var result = build()
        if case .failure = result {
            try Task.checkCancellation()
            let removed = repairFaces(&faces, &owners, placed: placed)
            if removed > 0 { remarks.append("‘\(name)’ has \(removed) faces without any area. They were left out.") }
            guard !faces.isEmpty else { return nil }
            let doubled = separate(faces, &pointOf, &sources)
            if doubled > 0 {
                remarks.append("Some faces of ‘\(name)’ touch in a way that cannot be edited, so \(doubled) vertices were doubled. It looks the same.")
            }
            result = build()
        }
        guard case .success(let built) = result else {
            if case .failure(let error) = result { throw ExchangeError.invalidInput("‘\(name)’ cannot be opened. \(error.localizedDescription)") }
            return nil
        }
        var mesh = built.mesh
        let order = faces.flatMap { $0 }
        if let first = maps.first, let base = mesh.uvLayers.first, base.name != first.name { mesh = try mesh.renamingLayer(base.id, name: first.name) }
        for map in maps.dropFirst() { mesh = try mesh.addingUVLayer(name: map.name, coordinates: order.map { map.values[$0] }) }
        for color in colors { mesh = try mesh.addingColorLayer(name: color.name, colors: order.map { color.values[$0] }) }
        return Built(mesh: mesh, points: sources, notes: remarks)
    }

    /// Removes faces without area and turns faces that cross themselves into triangles.
    private func repairFaces(_ faces: inout [[Int]], _ owners: inout [Int], placed: [SIMD3<Double>]) -> Int {
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for p in placed { low = simd_min(low, p); high = simd_max(high, p) }
        let tolerance = max(1e-9, simd_distance(low, high) * 1e-10), smallest = tolerance * tolerance
        var kept = [[Int]](), keptOwners = [Int](), removed = 0
        func normal(_ face: [Int]) -> SIMD3<Double> {
            let origin = placed[Int(corners[face[0]])]
            return (1..<(face.count - 1)).reduce(.zero) { $0 + simd_cross(placed[Int(corners[face[$1]])] - origin, placed[Int(corners[face[$1 + 1]])] - origin) / 2 }
        }
        for (face, owner) in zip(faces, owners) {
            // A vertex used twice in a row, or twice at all, has no place in a simple outline.
            var outline = [Int](), seen = Set<UInt32>()
            for corner in face where seen.insert(corners[corner]).inserted { outline.append(corner) }
            guard outline.count >= 3 else { removed += 1; continue }
            let total = normal(outline)
            if outline.count == 3 || outline.count == face.count && Self.simple(outline.map { placed[Int(corners[$0])] }, normal: total, smallest: smallest) {
                if simd_length(total) > smallest { kept.append(outline); keptOwners.append(owner) } else { removed += 1 }
                continue
            }
            // Try every corner as the fan's centre and keep the one with the best worst triangle.
            var best = [[Int]](), score = -Double.infinity
            for centre in outline.indices.prefix(64) {
                let turned = Array(outline[centre...] + outline[..<centre])
                let fan = (1..<(turned.count - 1)).map { [turned[0], turned[$0], turned[$0 + 1]] }
                let worst = fan.map { simd_dot(normal($0), total) }.min() ?? 0
                if worst > score { (best, score) = (fan, worst) }
            }
            let solid = best.filter { simd_length(normal($0)) > smallest }
            if solid.isEmpty { removed += 1 }
            kept += solid
            keptOwners += solid.map { _ in owner }
        }
        faces = kept
        owners = keptOwners
        return removed
    }

    /// Whether an outline can stay one face: no edges cross and no corner is flat enough to leave an empty triangle.
    private static func simple(_ p: [SIMD3<Double>], normal: SIMD3<Double>, smallest: Double) -> Bool {
        guard let n = normal.normalized(), p.count <= 64 else { return false }
        func side(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Double { simd_dot(simd_cross(b - a, c - a), n) }
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            if abs(side(a, b, p[(i + 2) % p.count])) <= smallest * 2 { return false }
            for j in p.indices where j > i + 1 && (j + 1) % p.count != i {
                let c = p[j], d = p[(j + 1) % p.count]
                if side(a, b, c) * side(a, b, d) <= 0, side(c, d, a) * side(c, d, b) <= 0 { return false }
            }
        }
        return true
    }

    /// Gives every fan of connected faces its own vertices. Returns how many were added.
    private func separate(_ faces: [[Int]], _ pointOf: inout [Int], _ sources: inout [Int]) -> Int {
        struct Edge: Hashable { let a: UInt32, b: UInt32 }
        var alone = Set<Int>(), seen = Set<[UInt32]>()
        // Two faces on the same vertices, such as a leaf with a separate back.
        for (index, face) in faces.enumerated() where !seen.insert(face.map { corners[$0] }.sorted()).inserted { alone.insert(index) }
        for attempt in 0..<8 {
            if attempt == 7 { alone = Set(faces.indices) }
            var uses = [Edge: [(face: Int, from: Int, to: Int)]]()
            for (index, face) in faces.enumerated() where !alone.contains(index) {
                for k in face.indices {
                    let from = face[k], to = face[(k + 1) % face.count], a = corners[from], b = corners[to]
                    uses[Edge(a: min(a, b), b: max(a, b)), default: []].append((index, from, to))
                }
            }
            var link = Array(corners.indices)
            func root(_ i: Int) -> Int {
                var i = i
                while link[i] != i { link[i] = link[link[i]]; i = link[i] }
                return i
            }
            for pair in uses.values where pair.count == 2 && corners[pair[0].from] == corners[pair[1].to] {
                link[root(pair[0].from)] = root(pair[1].to)
                link[root(pair[0].to)] = root(pair[1].from)
            }
            // Faces that still share an edge badly after joining their fans have to stand alone.
            var after = [SIMD2<Int>: Int](), bad = Set<Int>()
            for (index, face) in faces.enumerated() where !alone.contains(index) {
                var used = Set<Int>()
                for k in face.indices {
                    let from = root(face[k]), to = root(face[(k + 1) % face.count])
                    if !used.insert(from).inserted || after.updateValue(index, forKey: [from, to]) != nil { bad.insert(index) }
                }
            }
            if !bad.isEmpty, attempt < 7 { alone.formUnion(bad); continue }

            var vertex = [Int: Int](), first = Set<Int>(), added = 0
            pointOf = corners.map(Int.init)
            sources = Array(points.indices)
            for corner in faces.flatMap({ $0 }) {
                let r = root(corner), point = Int(corners[corner])
                if let known = vertex[r] { pointOf[corner] = known; continue }
                if first.insert(point).inserted { vertex[r] = point } else {
                    vertex[r] = sources.count
                    sources.append(point)
                    added += 1
                }
                pointOf[corner] = vertex[r]!
            }
            return added
        }
        return 0
    }
}
