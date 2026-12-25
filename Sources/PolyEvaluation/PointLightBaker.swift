import Foundation
import PolyCore
import simd

public extension LightBaker {
    /// Shapes with more triangles than this keep their light better in an image.
    static let pointTriangleLimit = 200_000

    /// Every object that cannot hold light in its points, and why, all at once.
    static func pointMisfits(_ ids: [ObjectID], in snapshot: DocumentSnapshot) -> [TextureSetMisfit] {
        ids.compactMap { id in
            guard let object = snapshot.objects[id] else { return nil }
            guard let data = object.kind.meshData else { return TextureSetMisfit(id: id, name: object.name, reason: "not a mesh") }
            let inImage = data.materialSlots.contains { $0.flatMap { snapshot.materials[$0]?.bakedLight } != nil }
            let reason = TextureSetMaker.obstacle(object, data, faces: (snapshot.meshes[data.meshID]?.faceCount ?? 0) > 0, moves: true, in: snapshot)
                ?? (inImage ? "has its light in an image, remove that first" : nil)
                ?? data.modifiers.first { $0.enabled && makesPoints($0.kind) }.map { "apply ‘\($0.name)’ first" }
            return reason.map { TextureSetMisfit(id: id, name: object.name, reason: $0) }
        }
    }

    /// Light needs the points that a game will have. Modifiers that only move points are fine, and the bake checks those that may do either.
    private static func makesPoints(_ kind: ModifierKind) -> Bool {
        switch kind {
        case .simpleDeform, .displace, .smooth, .surface: false
        default: true
        }
    }

    /// Traces light all over the faces and gives every point of the mesh the value with which the shades between the points come closest to it.
    /// Reading the light only where the points are would be simpler, but points often touch the ground or another part and are dark there.
    static func bakePoints(_ ids: [ObjectID], settings: LightBakeSettings, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(),
                           progress: @escaping (Double) -> Void = { _ in }, trace: Trace) throws -> PointLightResult {
        try settings.validate()
        var seen = Set<ObjectID>()
        let ids = ids.filter { seen.insert($0).inserted }
        guard !ids.isEmpty, ids.count <= TextureSetSettings.maximumObjects else {
            throw PolyCoreError.invalidOperation("Choose 1 to \(TextureSetSettings.maximumObjects) mesh objects.")
        }
        for id in ids where snapshot.objects[id] == nil { throw PolyCoreError.objectNotFound(id) }
        let misfits = pointMisfits(ids, in: snapshot)
        guard misfits.isEmpty else {
            let names = misfits.prefix(12).map { "‘\($0.name)’ (\($0.reason))" }.joined(separator: ", "), more = misfits.count > 12 ? " and \(misfits.count - 12) more" : ""
            throw PolyCoreError.invalidOperation("\(names)\(more) cannot hold light in points. Leave \(misfits.count == 1 ? "it" : "them") out, or change \(misfits.count == 1 ? "it" : "them") first.")
        }

        var fields = [PointField](), points = [LightBakePoint]()
        for id in ids {
            try Task.checkCancellation()
            guard let object = snapshot.objects[id], let data = object.kind.meshData, let base = snapshot.meshes[data.meshID] else { throw PolyCoreError.objectNotFound(id) }
            let mesh = try SurfaceWearBaker.surface(of: id, in: snapshot, evaluator: evaluator)
            guard mesh.cornerCount == base.cornerCount, mesh.faceCount == base.faceCount, mesh.vertexCount == base.vertexCount else {
                throw PolyCoreError.invalidOperation("The modifiers or sculpt levels of ‘\(object.name)’ make points of their own. Apply them first.")
            }
            let field = try PointField(SurfaceShape(mesh), world: snapshot.worldMatrix(objectID: id), object: id, name: object.name, first: points.count)
            points += field.samples
            fields.append(field)
        }
        progress(0.05)
        let light = try trace(points) { progress(0.05 + 0.85 * $0) }
        guard light.count == points.count else { throw PolyCoreError.invalidOperation("The light could not be traced.") }

        let lamps = snapshot.lampMark
        var marks = BakeMarks(snapshot, evaluator: evaluator), taken = Set<MeshID>(), commands = [DocumentCommand](), copied = false, count = 0, coarse = [String]()
        for field in fields {
            try Task.checkCancellation()
            guard let data = snapshot.objects[field.object]?.kind.meshData, let base = snapshot.meshes[data.meshID], let shape = marks.shape(field.object) else { continue }
            let fit = field.fit(light)
            count += field.groupCount
            if fit.miss > 0.35 { coarse.append(field.name) }
            let mark = PointLightMark(samples: settings.samples, bounces: settings.bounces, lamps: lamps, shape: shape,
                                      place: BakeRecord.placeMark(snapshot.worldMatrix(objectID: field.object)))
            // Light differs from place to place, so nobody else can use this mesh.
            let copy = !taken.insert(data.meshID).inserted || snapshot.objectsUsingMesh(data.meshID).contains { !seen.contains($0) }
            let mesh = copy ? base.clone(withNewID: MeshID()) : base
            if copy {
                commands.append(.makeMeshUnique(objectID: field.object, newMeshID: mesh.meshID))
                copied = true
            }
            commands.append(.replaceMesh(meshID: mesh.meshID, newMesh: try mesh.settingPointLight(fit.corners, mark: mark), label: "Bake Light"))
        }
        var notes = [String]()
        if !coarse.isEmpty {
            let names = coarse.prefix(3).map { "‘\($0)’" }.joined(separator: ", ") + (coarse.count > 3 ? " and \(coarse.count - 3) more" : "")
            notes.append("\(names): the light changes more than the points can show. Add points where shadows end, or bake into an image.")
        }
        if copied { notes.append("Objects with the same mesh got meshes of their own, because the light differs from place to place.") }
        if light.allSatisfy({ $0.x + $0.y + $0.z <= 0 }) { notes.append("No light reaches these objects. Add a lamp, or raise the light of the sky.") }
        progress(1)
        return PointLightResult(command: .batch(commands: commands, label: "Bake Light"), objectIDs: ids, points: count, notes: notes)
    }
}

/// Samples all over one shape, and the points that shall show them.
private struct PointField {
    let object: ObjectID
    let name: String
    /// Where its samples begin in the list of all.
    let first: Int
    private(set) var samples = [LightBakePoint]()
    private(set) var groupCount = 0
    /// The group of every corner. Corners at one point with nearly the same normal share their light.
    private var groups: [Int32]
    /// The point of the mesh that each group lies on.
    private var vertices = [UInt64]()
    private var triangles = [SIMD3<Int32>]()
    private var owners = [Int32]()
    private var weights = [SIMD3<Double>]()
    /// Square meters that a sample stands for.
    private var areas = [Double]()

    init(_ shape: SurfaceShape, world: simd_double4x4, object: ObjectID, name: String, first: Int) throws {
        (self.object, self.name, self.first) = (object, name, first)
        let m = simd_double3x3(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z), SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                               SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
        guard abs(simd_determinant(m)) > 1e-18 else { throw PolyCoreError.invalidOperation("‘\(name)’ is scaled to nothing.") }
        let turn = m.inverse.transpose, corners = shape.triangleCorners, total = corners.count / 3
        guard total <= LightBaker.pointTriangleLimit else {
            throw PolyCoreError.invalidOperation("‘\(name)’ has \(total) triangles, too many for light in points. Bake it into an image.")
        }
        let places = shape.positions.map { p -> SIMD3<Double> in
            let q = world * SIMD4(SIMD3<Double>(p), 1)
            return SIMD3(q.x, q.y, q.z)
        }
        let normals = shape.normals.map { surfaceUnit(turn * SIMD3<Double>($0), or: SIMD3(0, 1, 0)) }

        groups = [Int32](repeating: 0, count: places.count)
        var known = [UInt64: [(normal: SIMD3<Double>, group: Int32)]]()
        withExtendedLifetime(shape.mesh) {
            for (i, corner) in shape.mesh.corners.enumerated() {
                if let same = known[corner.vertexID]?.first(where: { simd_dot($0.normal, normals[i]) > 0.97 }) { groups[i] = same.group; continue }
                groups[i] = Int32(groupCount)
                known[corner.vertexID, default: []].append((normals[i], Int32(groupCount)))
                vertices.append(corner.vertexID)
                groupCount += 1
            }
        }

        var sizes = [Double]()
        for t in 0..<total {
            let a = places[Int(corners[t * 3])], b = places[Int(corners[t * 3 + 1])], c = places[Int(corners[t * 3 + 2])]
            sizes.append(simd_length(simd_cross(b - a, c - a)) / 2)
        }
        let whole = sizes.reduce(0, +)
        guard whole > 0, whole.isFinite else { throw PolyCoreError.invalidOperation("‘\(name)’ has no surface to light.") }
        let wanted = Double(max(2000, total * 4))
        for t in 0..<total where sizes[t] > whole * 1e-12 {
            let i = SIMD3(Int(corners[t * 3]), Int(corners[t * 3 + 1]), Int(corners[t * 3 + 2]))
            let a = places[i.x], b = places[i.y], c = places[i.z], normal = normals[i.x] + normals[i.y] + normals[i.z]
            var face = surfaceUnit(simd_cross(b - a, c - a), or: normals[i.x])
            if simd_dot(face, normal) < 0 { face = -face }
            let number = min(256, max(3, Int((sizes[t] / whole * wanted).rounded(.up)))), spacing = Float((sizes[t] / Double(number)).squareRoot())
            for k in 0..<number {
                // Spreads evenly for any count, and differently on each triangle.
                var u = (Double(k + 1) * 0.7548776662466927 + Double(t) * 0.6180339887498949).truncatingRemainder(dividingBy: 1)
                var v = (Double(k + 1) * 0.5698402909980532 + Double(t) * 0.4142135623730950).truncatingRemainder(dividingBy: 1)
                if u + v > 1 { (u, v) = (1 - u, 1 - v) }
                let share = SIMD3(1 - u - v, u, v), way = normals[i.x] * share.x + normals[i.y] * share.y + normals[i.z] * share.z
                samples.append(LightBakePoint(position: SIMD3<Float>(a * share.x + b * share.y + c * share.z), normal: SIMD3<Float>(surfaceUnit(way, or: face)),
                                              face: SIMD3<Float>(face), spacing: spacing, object: object))
                owners.append(Int32(triangles.count))
                weights.append(share)
                areas.append(sizes[t] / Double(number))
            }
            triangles.append(SIMD3(groups[i.x], groups[i.y], groups[i.z]))
        }
    }

    /// Light for every corner, and how far the shades between the points are from the traced light, where 1 is as much as the light itself.
    func fit(_ light: [SIMD4<Float>]) -> (corners: [SIMD3<Float>], miss: Double) {
        // Least squares over the surface. A light pull toward the plain average holds points that few samples see.
        let pull = 0.02
        var matrix = [simd_double3x3](repeating: simd_double3x3(0), count: triangles.count)
        var right = [SIMD3<Double>](repeating: .zero, count: groupCount), mass = [Double](repeating: 0, count: groupCount), diagonal = mass
        var low = [SIMD3<Double>](repeating: SIMD3(repeating: .infinity), count: groupCount), high = [SIMD3<Double>](repeating: .zero, count: groupCount)
        for i in samples.indices {
            let value = light[first + i]
            guard value.w > 0 else { continue }
            let c = SIMD3(Double(value.x), Double(value.y), Double(value.z)), t = Int(owners[i]), b = weights[i], area = areas[i]
            for k in 0..<3 {
                let g = Int(triangles[t][k])
                matrix[t][k] += b * (b[k] * area)
                right[g] += c * (b[k] * area)
                mass[g] += b[k] * area
                (low[g], high[g]) = (simd_min(low[g], c), simd_max(high[g], c))
            }
        }
        for (t, corners) in triangles.enumerated() { for k in 0..<3 { diagonal[Int(corners[k])] += matrix[t][k][k] } }
        // The average itself is a good start.
        var x = right.indices.map { mass[$0] > 0 ? right[$0] / mass[$0] : .zero }
        for g in right.indices {
            right[g] += x[g] * (pull * mass[g])
            diagonal[g] += pull * mass[g]
        }
        func apply(_ v: [SIMD3<Double>]) -> [SIMD3<Double>] {
            var out = v.indices.map { v[$0] * (pull * mass[$0]) }
            for (t, corners) in triangles.enumerated() {
                let m = matrix[t], a = v[Int(corners.x)], b = v[Int(corners.y)], c = v[Int(corners.z)]
                for k in 0..<3 { out[Int(corners[k])] += a * m[0][k] + b * m[1][k] + c * m[2][k] }
            }
            return out
        }
        // Conjugate gradients, for red, green and blue at once.
        func dot(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>]) -> SIMD3<Double> { zip(a, b).reduce(.zero) { $0 + $1.0 * $1.1 } }
        func over(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(b.x > 0 ? a.x / b.x : 0, b.y > 0 ? a.y / b.y : 0, b.z > 0 ? a.z / b.z : 0) }
        func eased(_ r: [SIMD3<Double>]) -> [SIMD3<Double>] { r.indices.map { diagonal[$0] > 0 ? r[$0] / diagonal[$0] : .zero } }
        var rest = zip(right, apply(x)).map { $0 - $1 }, way = eased(rest), size = dot(rest, way)
        let goal = size * 1e-10
        for _ in 0..<80 where size.x > goal.x || size.y > goal.y || size.z > goal.z {
            let moved = apply(way), step = over(size, dot(way, moved))
            for g in x.indices { x[g] += way[g] * step; rest[g] -= moved[g] * step }
            let next = eased(rest), now = dot(rest, next), turn = over(now, size)
            way = zip(next, way).map { $0 + $1 * turn }
            size = now
        }
        // No point gets brighter or darker than the light around it.
        for g in x.indices where mass[g] > 0 { x[g] = simd_clamp(x[g], low[g], high[g]) }

        // Points that lie entirely inside other objects take the light of their neighbors.
        var filled = mass.map { $0 > 0 }
        for _ in 0..<16 where filled.contains(false) {
            var sum = [Int: (SIMD3<Double>, Double)]()
            for corners in triangles { for k in 0..<3 where !filled[Int(corners[k])] { for j in 0..<3 where filled[Int(corners[j])] {
                let old = sum[Int(corners[k])] ?? (.zero, 0)
                sum[Int(corners[k])] = (old.0 + x[Int(corners[j])], old.1 + 1)
            } } }
            guard !sum.isEmpty else { break }
            for (g, value) in sum { x[g] = value.0 / value.1; filled[g] = true }
        }
        // A whole side inside another object has no such neighbors. It takes the light across its hard edges.
        if filled.contains(false) {
            var beside = [UInt64: (SIMD3<Double>, Double)]()
            for g in x.indices where filled[g] {
                let old = beside[vertices[g]] ?? (.zero, 0)
                beside[vertices[g]] = (old.0 + x[g], old.1 + 1)
            }
            for g in x.indices where !filled[g] { if let value = beside[vertices[g]] { x[g] = value.0 / value.1 } }
        }

        var off = 0.0, bright = 0.0, area = 0.0
        for i in samples.indices where light[first + i].w > 0 {
            let value = light[first + i], corners = triangles[Int(owners[i])], b = weights[i]
            let shown = x[Int(corners.x)] * b.x + x[Int(corners.y)] * b.y + x[Int(corners.z)] * b.z
            let level = Double(value.x + value.y + value.z) / 3, apart = (shown.x + shown.y + shown.z) / 3 - level
            off += apart * apart * areas[i]
            bright += level * areas[i]
            area += areas[i]
        }
        let miss = bright > 0 ? (off * area).squareRoot() / bright : 0
        return (groups.map { SIMD3<Float>(x[Int($0)]) }, miss)
    }
}
