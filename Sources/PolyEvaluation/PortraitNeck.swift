import Foundation
import PolyCore
import simd

/// Joins an editable Head II study to a new natural Studio carrier in its rest pose.
/// The study's object space remains in metres around its own origin. Only the bottom
/// of its bust is tailored. Every facial delta, corner, UV and persistent ID survives.
enum PortraitNeck {
    private typealias Point = SIMD3<Double>

    // Persistent IDs of the fitted head's continuous skin, from crown to bust.
    // Eyes, ears, lips, etc. are separate islands outside this range.
    private static let columns = 344
    private static let lastRow = 436
    private static let contact = 432
    private static let throat = 386
    private static let cover = "Portrait neckline"

    private static func ease(_ from: Int, _ to: Int, _ row: Int) -> Double {
        let x = max(0, min(1, Double(row - from) / Double(to - from)))
        return x * x * (3 - 2 * x)
    }

    /// A restrained starting cut from the width of the fitted throat.
    /// Photographs of a head do not determine stature, sex or build.
    /// Take a complete cross section so translations cannot change the fit.
    static func frame(in scene: DocumentSnapshot, head: ObjectID) throws -> StudioCharacter {
        guard let data = scene.objects[head]?.kind.meshData, let mesh = scene.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Choose a fitted portrait before adding a body.")
        }
        let vertices = mesh.vertices
        let row = throat - 4
        var left = Double.infinity, right = -Double.infinity
        let active = data.shapeKeys.filter { $0.weight != 0 }
        for i in (row * columns)..<((row + 1) * columns) {
            guard vertices.indices.contains(i), vertices[i].id == UInt64(i + 1) else {
                throw PolyCoreError.invalidOperation("The portrait's throat has changed.")
            }
            let vertex = vertices[i]
            var x = vertex.position.x
            for key in active {
                x += key.weight * (key.vertexDeltas[vertex.id]?.x ?? 0)
            }
            left = min(left, x)
            right = max(right, x)
        }
        return frame(width: right - left)
    }

    static func frame(width: Double) -> StudioCharacter {
        // Head II is in metres. Limit the effect of unusually wide or
        // narrow sculpts and leave the body sliders centred for the artist.
        let share = max(-1, min(1, (width - 0.110) / 0.010))
        var actor = StudioCharacter.portraitBody
        actor.width = 0.758 + 0.094 * share
        actor.head = 0.150
        actor.fittings.shoulders = -0.42 + 0.32 * share
        actor.fittings.chest = -0.28 + 0.26 * share
        actor.fittings.waist = 0.20 + 0.20 * share
        actor.fittings.hips = 0.02 - 0.19 * share
        actor.fittings.ease = 0.04
        return actor
    }

    /// A first cut for the new portrait shirt only. Fit Again can still
    /// replace this cut. Work from the seam, never from garment vertex IDs.
    /// The finish strip has four bands (step, rim, turn, underside). Leave
    /// the underside, cuffs, hem, bindings and the original shirt seam fixed.
    static func crewNeck(in scene: inout DocumentSnapshot, body: ObjectID, height: Double) throws {
        guard let shirt = scene.garments(on: body).first(where: { scene.objects[$0]?.garment?.kind == .shirt }),
              let id = scene.objects[shirt]?.kind.meshData?.meshID, let mesh = scene.meshes[id] else { return }
        let vertices = mesh.vertices, corners = mesh.corners
        let positions = Dictionary(uniqueKeysWithValues: vertices.map { ($0.id, Point(pgVec3d: $0.position)) })
        var cloth = Set<UInt64>(), trim = [UInt64: Set<UInt64>]()
        for face in mesh.faces where face.materialSlot <= 1 {
            let start = Int(face.cornerStart), n = Int(face.cornerCount)
            for k in 0..<n {
                let a = corners[start + k].vertexID
                if face.materialSlot == 0 { cloth.insert(a); continue }
                let b = corners[start + (k + 1) % n].vertexID
                trim[a, default: []].insert(b)
                trim[b, default: []].insert(a)
            }
        }
        let seam = cloth.intersection(trim.keys).filter {
            guard let p = positions[$0] else { return false }
            return p.y > height * 0.77 && abs(p.x) < height * 0.08
        }
        // A future cut with a different band layout keeps its stock collar.
        guard !seam.isEmpty else { return }
        var rows = [seam], visited = seam
        for _ in 0..<4 {
            let next = Set(rows.last!.flatMap { trim[$0] ?? [] }).subtracting(visited)
            guard next.count == seam.count else { return }
            rows.append(next)
            visited.formUnion(next)
        }
        var moves = [UInt64: Point]()
        for root in seam {
            var chain = [root]
            for ring in rows.dropFirst().prefix(3) {
                let last = chain.last!
                // Splitting a bent quad can add diagonal edges across the strip.
                let candidates = ring.intersection(trim[last] ?? []).sorted()
                guard let next = candidates.min(by: {
                    simd_distance_squared(positions[$0]!, positions[last]!) <
                    simd_distance_squared(positions[$1]!, positions[last]!)
                }) else { return }
                chain.append(next)
            }
            let base = positions[root]!, step = positions[chain[1]]!, rim = positions[chain[2]]!
            let axis = Point(0, base.y, 0)
            // The back of the neck stays close to vertical while the front
            // of the shirt slopes down over the chest. Give the nape room
            // without lifting the front rim away from the throat.
            let radial = base - axis
            guard simd_length(radial) > 1e-6 else { return }
            let direction = simd_normalize(radial)
            let back = max(0, -direction.z)
            let nape = direction * (height * back * (0.002 + 0.009 * back))
            let rise = (rim - step) * 0.415
            moves[chain[1]] = base + (step - base) * 0.55
            moves[chain[2]] = axis + radial * 0.905 + rise + nape * 0.74
            moves[chain[3]] = axis + radial * 0.809 + rise * 0.86 + nape
        }
        guard moves.count == 3 * seam.count else { return }
        let points = vertices.map { moves[$0.id] ?? Point(pgVec3d: $0.position) }
        scene.meshes[id] = try mesh.rebuildingWithPositions(points).get()
    }

    /// The returned transform is local to the carrier. It also places the separate
    /// hair hosts, whose root surfaces are in the same coordinates as the study.
    static func fit(in scene: inout DocumentSnapshot, body: ObjectID, head: ObjectID, rig: SkeletonID,
                    crew: Bool = false) throws -> Transform {
        guard let figure = scene.objects[body], let form = figure.figure,
              form.face.style == .natural, form.detail != .lowPoly,
              var carrier = figure.kind.meshData, let base = scene.meshes[carrier.meshID],
              let skin = carrier.skinBinding, skin.skeletonID == rig,
              let bones = scene.skeletons[rig]?.joints,
              let skull = bones.firstIndex(where: { $0.name == "Head" }),
              let neck = bones.firstIndex(where: { $0.name == "Neck" }),
              let chest = bones.firstIndex(where: { $0.name == "Chest" }),
              var object = scene.objects[head], var study = object.kind.meshData, study.skinBinding == nil,
              let mesh = scene.meshes[study.meshID], mesh.vertexCount >= columns * (lastRow + 1),
              scene.meshInstanceCount(meshID: study.meshID) == 1,
              !carrier.vertexGroups.contains(where: { $0.name == cover }) else {
            throw PolyCoreError.invalidOperation("Choose a fitted portrait and a fresh, detailed natural body.")
        }

        try verifyNeck(on: mesh)
        // The 16-sided cage doubles its column count at each subdivision. Its
        // skin/top boundary is a closed polygon, independent of the fitted clothes.
        let height = form.height
        let chin = height * (1 - form.head)
        var top = Set<UInt64>(), bare = Set<UInt64>()
        let corners = base.corners
        for face in base.faces where face.materialSlot == 0 || face.materialSlot == 2 {
            for index in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                let id = corners[index].vertexID
                if face.materialSlot == 2 { top.insert(id) } else { bare.insert(id) }
            }
        }
        var rim = [Point](), hidden = [UInt64: Float]()
        var throatWeight: Float?
        for v in base.vertices {
            let p = Point(v.position.x, v.position.y, v.position.z)
            guard p.y > chin - height * 0.06, abs(p.x) < height * 0.12 else { continue }
            if top.contains(v.id) {
                if bare.contains(v.id) {
                    // All-top faces stay below the Hide Part threshold. Adjacent
                    // neck faces cross it even on a triangle with two rim points.
                    hidden[v.id] = 0.4
                    rim.append(p)
                    throatWeight = skin.weight(forVertexID: v.id, jointIndex: neck)
                }
            } else {
                hidden[v.id] = 1
            }
        }
        guard let mix = throatWeight, (0...1).contains(mix), [32,64,128].contains(rim.count) else {
            throw PolyCoreError.invalidOperation("The natural body's neckline has changed.")
        }
        let group = VertexGroup(name: cover, weights: VertexWeights(hidden))
        carrier.vertexGroups.append(group)
        carrier.modifiers.insert(.init(name: cover, kind: .shape(.hide), reach: .init(.group(group.id))), at: 0)

        // Chin to crown on the unposed study is about 226 mm. Allow room for
        // the throat above the raised shoulder line rather than sinking the jaw.
        let scale = height * form.head / 0.233
        let placement = Transform(translation: [0, height - (crew ? 0.112 : 0.121) * scale, 0.017 * scale],
                                  scale: Point(repeating: scale))
        let localRim = rim.map { ($0 - placement.translation) / scale }
        let joins = try collar(localRim, mesh)
        let floor = localRim.map(\.y).min()! - 0.009

        let rigid = VertexSkinInfluence(jointIndices: [UInt16(skull), 0, 0, 0])
        let influences = (0...lastRow).map { row -> VertexSkinInfluence in
            // Under the jaw, the back of the skull gives way to the neck.
            let headShare = Float(1 - ease(370, 411, row))
            let chestShare = (1 - mix) * Float(ease(396, 428, row))
            return VertexSkinInfluence(shares: [(UInt16(skull), headShare), (UInt16(chest), chestShare),
                (UInt16(neck), 1 - headShare - chestShare)], limit: 3) ?? rigid
        }
        var positions = [Point](), weights = [UInt64: VertexSkinInfluence]()
        positions.reserveCapacity(mesh.vertexCount)
        weights.reserveCapacity(mesh.vertexCount)
        let vertices = mesh.vertices
        for v in vertices {
            var p = Point(v.position.x, v.position.y, v.position.z)
            if v.id > 0 && v.id <= UInt64(columns * (lastRow + 1)) {
                let index = Int(v.id) - 1, row = index / columns
                weights[v.id] = influences[row]
                if row > throat {
                    let column = index % columns
                    if crew && row < contact {
                        let start = vertices[throat * columns + column]
                        guard start.id == UInt64(throat * columns + column + 1) else {
                            throw PolyCoreError.invalidOperation("The portrait's throat has changed.")
                        }
                        p = sweep(Point(pgVec3d: start.position), row: row, rim: joins[column])
                    } else {
                        p = tailor(p, row: row, rim: joins[column], floor: floor)
                    }
                }
            } else { weights[v.id] = rigid }
            positions.append(p)
        }
        let fitted = try mesh.rebuildingWithPositions(positions).get()
        study.skinBinding = .init(skeletonID: rig, vertexWeights: weights, useDualQuaternion: skin.useDualQuaternion)
        object.kind = .mesh(study)
        object.parentID = body
        object.childOrder = (scene.objects.values.filter { $0.parentID == body }.map(\.childOrder).max() ?? -1) + 1
        object.transform = placement
        scene.meshes[study.meshID] = fitted
        scene.objects[body]?.kind = .mesh(carrier)
        scene.objects[head] = object
        return placement
    }

    // Never treat an arbitrary large sculpt as the same bust. Only the band
    // being fitted needs this exact grid. The face may have additional islands.
    private static func verifyNeck(on mesh: MeshHandle) throws {
        let corners = mesh.corners, low = UInt64(throat * columns + 1), high = UInt64(lastRow * columns)
        let step = UInt64(columns)
        var count = 0
        for face in mesh.faces {
            let j = Int(face.cornerStart), start = corners[j].vertexID
            guard start >= low, start <= high else { continue }
            let next = start.isMultiple(of: step) ? start - step + 1 : start + 1
            guard face.cornerCount == 4, corners[j + 1].vertexID == start + step,
                  corners[j + 2].vertexID == next + step, corners[j + 3].vertexID == next else {
                throw PolyCoreError.invalidOperation("The portrait's neck topology has changed.")
            }
            count += 1
        }
        guard count == columns * (lastRow - throat) else {
            throw PolyCoreError.invalidOperation("The portrait is missing part of its neck.")
        }
    }

    /// Spread the study's unevenly spaced columns around the real collar. The
    /// back of the head has fewer columns than the face. Interpolate the adjacent
    /// edge rather than snapping several skin columns onto one garment vertex.
    private static func collar(_ rim: [Point], _ mesh: MeshHandle) throws -> [Point] {
        let center = rim.reduce(Point.zero, +) / Double(rim.count)
        let sorted = rim.map { (angle: atan2($0.x - center.x, $0.z - center.z), p: $0) }.sorted { $0.angle < $1.angle }
        let loop = sorted + [(angle: sorted[0].angle + 2 * .pi, p: sorted[0].p)]
        return try (0..<columns).map { column in
            let id = UInt64(contact * columns + column + 1)
            let i = Int(id) - 1
            guard mesh.vertices[i].id == id else {
                throw PolyCoreError.invalidOperation("Missing a point on the portrait's neck.")
            }
            let p = mesh.vertices[i].position
            var a = atan2(p.x, p.z + 0.036)
            if a < sorted[0].angle { a += 2 * .pi }
            // +π and −π are the same seam. Addition can also round the
            // wrapped angle exactly onto the duplicate final sample.
            if a == loop.last!.angle { return sorted[0].p }
            guard let end = loop.firstIndex(where: { $0.angle > a }), end > 0 else {
                throw PolyCoreError.invalidOperation("The collar does not surround the neck.")
            }
            let lo = loop[end - 1], hi = loop[end]
            let t = (a - lo.angle) / (hi.angle - lo.angle)
            return lo.p + t * (hi.p - lo.p)
        }
    }

    private static func tailor(_ p: Point, row: Int, rim: Point, floor: Double) -> Point {
        if row >= contact {
            // The last four rings turn under the neckline. The bust's closing
            // polygon remains planar. A small overlap covers submillimetre
            // residuals from the editable neck-width and photo-fit shapes.
            let t = Double(row - contact) / Double(lastRow - contact)
            let s = 1.012 + 0.014 * t
            return [rim.x * s, rim.y + 0.0007 + t * (floor - rim.y - 0.0007), (rim.z + 0.017) * s - 0.017]
        }
        let t = Double(row - throat) / Double(contact - throat)
        let curve = t * t * t
        let blend = ease(throat, contact, row)
        let x = rim.x * (0.415 + 0.597 * curve)
        let z = (rim.z + 0.017) * (0.61 + 0.402 * curve) - 0.017
        let y = rim.y + 0.0007 + (1 - t) * (-0.111 - rim.y)
        return p + blend * (Point(x, y, z) - p)
    }

    private static func sweep(_ p: Point, row: Int, rim: Point) -> Point {
        // Follow each meridian down from the jaw, then flare out along
        // the shoulder before the overlap. Keep height monotonic even
        // across short columns at the nape.
        let t = Double(row - throat) / Double(contact - throat)
        let end = Point(1.012 * rim.x, rim.y + 0.0007, (rim.z + 0.017) * 1.012 - 0.017)
        let dy = end.y - p.y
        let front = min(1, max(0, (p.z + 0.078) / 0.118))
        let a = Point(p.x * 1.015, p.y + dy * 0.33, p.z - 0.010)
        let b = Point(p.x * 0.93 + (end.x - p.x) * 0.03, p.y + dy * 0.91,
                      p.z + (end.z - p.z) * 0.18 - 0.008 - 0.006 * front)
        let u = 1 - t
        return (p * (u * u) + a * (3 * t * u)) * u + (b * (3 * t * u) + end * (t * t)) * t
    }
}
