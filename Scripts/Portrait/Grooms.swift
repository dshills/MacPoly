// Author groom resources in millimetres, converting at the document boundary.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

typealias V = SIMD3<Double>
let mm = 0.001
func unit(_ x: Double) -> Double { min(1, max(0, x)) }
func ramp(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = unit((x - a) / (b - a))
    return t * t * (3 - 2 * t)
}
func bell(_ t: Double) -> Double { exp(-t * t) }
struct Noise {
    var state: UInt64
    mutating func value() -> Double {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return Double((z ^ (z >> 31)) >> 11) / 9_007_199_254_740_992
    }
    mutating func signed() -> Double { 2 * value() - 1 }
}

struct Patch {
    var p = [V]()
    var triangles = [UInt32]()
    mutating func grid(_ cols: Int, _ rows: Int, reverse: Bool = false, point: (Double, Double) throws -> V)
        rethrows
    {
        let base = p.count
        for j in 0...rows {
            for i in 0...cols {
                p.append(try point(Double(i) / Double(cols), Double(j) / Double(rows)))
                if i == 0 || j == 0 { continue }
                let q = UInt32(base + j * (cols + 1) + i)
                let a = q - UInt32(cols + 1)
                triangles += reverse ? [a - 1, q, a, a - 1, q - 1, q] : [a - 1, a, q, a - 1, q, q - 1]
            }
        }
    }
    func mesh() throws -> MeshHandle {
        let raw = try MeshHandle.buildFromRaw(
            positions: p.map { $0 * mm }, faceCornerCounts: Array(repeating: 3, count: triangles.count / 3),
            faceVertexIndices: triangles
        ).get().mesh
        return try raw.setFaceAttributes(faceIDs: raw.faces.map(\.id), smooth: true).get().mesh
    }
}

// Draw a triangle proportional to its physical area then reject by the
// continuous density mask. Use a uniform square-root map within each face.
struct Painter {
    struct Triangle {
        let a, b, c: V
        let area: Double
    }
    var triangles = [Triangle]()
    var total = 0.0
    let index: MeshSurfaceIndex
    init(_ mesh: MeshHandle) throws {
        index = try mesh.makeSurfaceIndex().get()
        let v = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        let corners = mesh.corners
        for f in mesh.faces {
            let start = Int(f.cornerStart)
            let pts = corners[start..<(start + Int(f.cornerCount))].map { v[$0.vertexID]! }
            for j in 2..<pts.count {
                let a = pts[0]
                let b = pts[j - 1]
                let c = pts[j]
                total += simd_length(simd_cross(b - a, c - a)) * 0.5
                triangles.append(Triangle(a: a, b: b, c: c, area: total))
            }
        }
    }
    func sample(_ count: Int, _ rng: inout Noise, mask: (V) -> Double) throws -> [SurfaceHit] {
        var hits = [SurfaceHit]()
        for _ in 0..<(count * 300) {
            let a = rng.value() * total
            var i = 0
            var j = triangles.count
            while i < j {
                let m = (i + j) / 2
                if triangles[m].area > a { j = m } else { i = m + 1 }
            }
            let t = triangles[i]
            let u = sqrt(rng.value())
            let v = rng.value()
            let p = t.a * (1 - u) + t.b * (u * (1 - v)) + t.c * (u * v)
            let accept = rng.value()
            guard accept < mask(p / mm), let h = index.nearest(to: p), accept < mask(h.point / mm) else { continue }
            hits.append(h)
            if hits.count == count { return hits }
        }
        throw PolyCoreError.invalidOperation("Too few valid follicles in density mask")
    }
}

// Optional brush stamps are sampled in head-local millimetres. The last
// dab wins at its center. The anatomical mask always takes precedence.
struct Dab: Decodable {
    let center: V
    let radius: Double
    let opacity: Double
    func paint(_ p: V, _ old: Double) -> Double {
        old + (opacity - old) * ramp(radius, 0.3 * radius, simd_distance(center, p))
    }
}
struct Style: Decodable {
    var density: Double?
    var radius: Double?
    var length: Double?
    var tilt: Double?
    var tone: Double?
    var paint: [Dab]?
    func validate() throws {
        guard (0.01...2).contains(density ?? 1), (0.1...3).contains(radius ?? 1), (0.5...1.5).contains(length ?? 1),
            (-25...25).contains(tilt ?? 0), (0.1...3).contains(tone ?? 1),
            (paint ?? []).allSatisfy({ $0.radius > 0 && (0...1).contains($0.opacity) })
        else {
            throw PolyCoreError.invalidOperation("Invalid grooming settings")
        }
    }
}
struct Options: Decodable {
    var seed: UInt64?
    var layers: [String: Style]?
    var fiber: Bool?
}
struct Study {
    let options: Options
    var doc: DocumentSnapshot
    let head: ObjectID
    let skin: MeshHandle
    let index: MeshSurfaceIndex
    let mira: Bool
    let seed: UInt64
    init(_ input: URL, mira: Bool, seed: UInt64, options: Options) throws {
        self.options = options
        let source = try PackageReader().read(at: input).snapshot
        guard !source.isReadOnly,
            let o = source.objects.values.first(where: { obj in
                guard case .mesh(let data) = obj.kind, let first = data.materialSlots.first ?? nil else {
                    return false
                }
                return source.materials[first]?.skinProfile != nil
            }), case .mesh(let data) = o.kind, let mesh = source.meshes[data.meshID], mesh.vertexCount == 7822,
            o.transform == .identity, o.parentID == nil
        else { throw PolyCoreError.invalidOperation("Expected the optical portrait") }
        doc = source
        doc.documentID = DocumentID()
        head = o.id
        self.mira = mira
        self.seed = options.seed ?? seed
        let stack = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: data.modifiers)
        guard stack.isValid else { throw PolyCoreError.invalidOperation("Invalid head modifier stack") }
        // Subdivision keeps folded faces in occluded scan seams. Remove
        // only those invalid faces from the transient ray-query copy.
        var query = stack.mesh
        if case .failure(.geometryFailure(_, _, let items)) = query.makeSurfaceIndex() {
            let omit = items.compactMap { $0.targetEntity.flatMap(UInt64.init) }
            guard !omit.isEmpty, omit.count < 16 else {
                throw PolyCoreError.invalidOperation("Unexpected scan folds")
            }
            query = try query.deleteElements(domain: .face, elementIDs: omit).get().mesh
        }
        skin = query
        index = try query.makeSurfaceIndex().get()
        // Include the stationary wet margins and gaze pivots in head turns.
        for id in doc.objectOrder where id != head && doc.objects[id]?.parentID == nil {
            if let obj = doc.objects[id], obj.name.hasSuffix(" gaze") || obj.name.hasSuffix(" wet margin") {
                doc.objects[id]?.parentID = head
            }
        }
    }

    func point(_ x: Double, _ y: Double) throws -> V {
        guard let hit = index.raycast(origin: [x * mm, y * mm, 0.14], direction: [0, 0, -1]) else {
            throw PolyCoreError.invalidOperation("Missing facial surface")
        }
        return hit.point / mm
    }
    mutating func material(_ name: String, _ rgb: V, _ rough: Double) -> MaterialID {
        if let old = doc.materials.values.first(where: { $0.name == name }) { return old.id }
        let m = MaterialResource(
            name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: 0, roughnessFactor: rough)
        doc.materials[m.id] = m
        return m.id
    }
    mutating func host(_ name: String, _ mesh: MeshHandle, base: MaterialID, hair: MaterialID) -> ObjectID {
        if let old = doc.objects.values.first(where: {
            $0.parentID == head && $0.name == name && doc.grooms[$0.id] != nil
        }) {
            return old.id
        }
        let obj = SceneObject(
            name: name, collectionID: doc.rootCollectionID, parentID: head, childOrder: doc.objectOrder.count,
            transform: .identity, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [base, hair])))
        doc.objects[obj.id] = obj
        doc.objectOrder.append(obj.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = name
        return obj.id
    }
    mutating func grow(
        _ id: ObjectID, _ mesh: MeshHandle, count: Int, segments: Int, radius: Double, children: Int = 0,
        slot: UInt32 = 1, mask: (V) -> Double = { _ in 1 }, curve: (V, V, V, Double) -> V
    ) throws {
        if doc.grooms[id] != nil { return }
        let key = id == head ? "Fuzz" : doc.objects[id]!.name
        let style = options.layers?[key] ?? Style()
        try style.validate()
        // Independent streams keep edits on one layer from shifting the others.
        var rng = Noise(state: key.utf8.reduce(seed) { ($0 &* 31) &+ UInt64($1) })
        let samples = max(1, Int(Double(count) * (style.density ?? 1)))
        let hits = try Painter(mesh).sample(samples, &rng) { p in
            mask(p) * (style.paint ?? []).reduce(1.0) { $1.paint(p, $0) }
        }
        if let mid = doc.objects[id]?.kind.meshData?.materialSlots[Int(slot)], var hair = doc.materials[mid] {
            if let tone = style.tone {
                for k in 0..<3 { hair.baseColorFactor[k] = unit(hair.baseColorFactor[k] * tone) }
            }
            if options.fiber == true { hair.hairRoughness = key == "Fuzz" ? 0.63 : 0.34 }
            doc.materials[mid] = hair
        }
        let planted = try GroomResource.empty(on: mesh, children: children, clump: 0.18, materialSlot: slot)
            .planting(
                on: mesh, hits: hits, length: 0.01, radius: radius * mm * (style.radius ?? 1), segments: segments)
        var solved = [V]()
        for hit in hits {
            let p = hit.point / mm
            let noise = V(rng.signed(), rng.signed(), rng.signed())
            solved.append(hit.point)
            for k in 1...segments {
                let q = curve(p, hit.normal, noise, Double(k) / Double(segments))
                var d = q - p
                if let angle = style.tilt {
                    d = simd_quatd(angle: angle * Double.pi / 180, axis: hit.normal).act(d)
                }
                solved.append((p + d * (style.length ?? 1)) * mm)
            }
        }
        let groom = try planted.applyingSolvedGuides(solved, on: mesh)
        doc.grooms[id] = groom
        print(key, samples, groom.segmentCount)
    }
    func save(_ url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw PolyCoreError.invalidOperation("Choose a fresh destination")
        }
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let back = try PackageReader().read(at: url).snapshot
        precondition(
            !back.isReadOnly && back.objects == doc.objects && back.materials == doc.materials
                && back.grooms == doc.grooms)
        precondition(back.meshes.mapValues(\.contentHashHex) == doc.meshes.mapValues(\.contentHashHex))
        print("Reopened", url.lastPathComponent)
    }
}

extension Study {
    mutating func facial() throws {
        let female = mira
        let brown = material("Brows", female ? [0.047, 0.017, 0.011] : [0.033, 0.013, 0.008], 0.56)
        var brows = Patch()
        for sign in [-1.0, 1.0] {
            try brows.grid(48, 5, reverse: sign < 0) { u, v in
                let x = 12 + 43 * u
                let arch =
                    (female ? 12.4 : 9.4) + (female ? 4.6 : 3.4) * bell((u - 0.55) / 0.32) - (female ? 1.9 : 4.6)
                    * pow(u, 3)
                let width = (female ? 4.0 : 5.7) * (1 - 0.72 * pow(u, 2))
                return try point(sign * x, arch + (v - 0.5) * width) - V(0, 0, 0.26)
            }
        }
        let arch = try brows.mesh()
        let browID = host("Brow guides", arch, base: brown, hair: brown)
        try grow(
            browID, arch, count: female ? 420 : 570, segments: 4, radius: female ? 0.058 : 0.065,
            mask: { p in
                ramp(12, 20, abs(p.x)) * ramp(56, 51, abs(p.x))
            }
        ) { p, n, r, t in
            let s = p.x < 0 ? -1.0 : 1.0
            let u = (abs(p.x) - 12) / 43
            let length = (female ? 4.6 : 5.5) * (1 + r.x * 0.31)
            let rise = 1.6 * bell(u / 0.23) + 0.36 - 0.85 * u + 0.29 * r.y
            let dx = s * length / sqrt(1 + rise * rise)
            let dz = -(dx * n.x + dx * rise * n.y) / max(0.28, n.z)
            return p + V(dx, dx * rise + 1.4 * (1 - t), dz) * t + V(0, 0, 1.18 + 0.3 * r.z) * sin(2.5 * t)
        }

        // Read the actual lid support rings of this fitted scan. Ring 1
        // runs along the front of the wet edge. Interpolate the same closed
        // curve as the subdivided lid before binding the lash roots.
        let verts = doc.meshes[doc.objects[head]!.kind.meshData!.meshID]!.vertices
        for upper in [true, false] {
            let dark = material(upper ? "Upper lash fibers" : "Lower lash fibers", [0.014, 0.007, 0.005], 0.43)
            var patch = Patch()
            for (side, sign) in [-1.0, 1.0].enumerated() {
                let first = verts.count - 272 + side * 136 + 34
                func v(_ i: Int) -> V { V(pgVec3d: verts[first + (i + 34) % 34].position) / mm }
                patch.grid(60, 2, reverse: (sign < 0) != upper) { u, w in
                    let a = upper ? -5.25 + 13.38 * u : 24 - 14 * u
                    let k = Int(floor(a))
                    let t = a - Double(k)
                    let p = v(k - 1) * pow(1 - t, 3) / 6 + v(k) * ((4 - 6 * t * t + 3 * t * t * t) / 6)
                    let q = v(k + 1) * ((1 + 3 * t + 3 * t * t - 3 * t * t * t) / 6) + v(k + 2) * (t * t * t / 6)
                    return p + q + V(0, (upper ? 1.0 : -1.0) * (0.14 + 0.32 * w), 0.13 + 0.24 * w)
                }
            }
            let mesh = try patch.mesh()
            let id = host(upper ? "Upper lashes" : "Lower lashes", mesh, base: dark, hair: dark)
            try grow(id, mesh, count: upper ? 218 : 112, segments: 5, radius: upper ? 0.066 : 0.041) { p, n, r, t in
                let s = p.x < 0 ? -1.0 : 1.0
                let u = (abs(p.x) - 31.45) / 13
                let length =
                    (upper ? (female ? 7.6 : 6.0) : 3.65) * (0.90 + 0.20 * r.x) * ramp(-1, -0.25, u)
                    * (1 - 0.27 * u * u) + 0.48
                let up = upper ? (female ? 0.68 : 0.46) * t - 0.05 : -0.78
                return p + V(s * (0.50 * u + 0.20 + 0.12 * r.y), up + 0.12 * r.z, 0.92 - 0.32 * t - 0.16 * abs(u))
                    * length * t
            }
        }
    }
}

extension Study {
    // Exclude the entire eye box, lips and nose wings with generous margins.
    static func coverage(_ p: V) -> Double {
        let x = abs(p.x)
        let y = p.y
        let cheek = ramp(26, 36, x) * ramp(80, 64, x) * ramp(-121, -81, y) * ramp(-16, -27, y)
        let brow = ramp(24, 33, y) * ramp(59, 46, y) * ramp(66, 46, x)
        let jaw = ramp(-139, -110, y) * ramp(-90, -98, y) * ramp(65, 56, x)
        let side = ramp(46, 57, x) * ramp(84, 68, x) * ramp(-105, -68, y) * ramp(26, 12, y)
        let lip = ramp(31, 36, x) + ramp(23, 30, abs(y + 70))
        return min(1, lip) * max(cheek, side, brow * 0.4, jaw) * ramp(-60, -20, p.z)
    }
    mutating func fuzz() throws {
        if doc.grooms[head] != nil { return }
        guard case .mesh(var data) = doc.objects[head]!.kind else { return }
        let slot = UInt32(data.materialSlots.count)
        let female = mira
        data.materialSlots.append(
            material("Peach fuzz", female ? [0.32, 0.16, 0.09] : [0.11, 0.052, 0.028], 0.64))
        doc.objects[head]?.kind = .mesh(data)
        try grow(
            head, skin, count: 3600, segments: 2, radius: female ? 0.021 : 0.026, slot: slot, mask: Self.coverage
        ) { p, n, r, t in
            let length = (female ? 1.02 : 1.32) * (0.96 + 0.38 * r.x)
            let slope = V(0.28 * r.y, -0.85 - 0.2 * t, 0.2 * r.z)
            return p + simd_normalize(n * (0.76 - 0.25 * t) + slope - n * simd_dot(n, slope)) * length * t
        }
    }
}
struct Scalp {
    let mira: Bool
    let center = V(0, 17, -76)
    let index: MeshSurfaceIndex
    func edge(_ a: Double) -> Double {
        let u = abs(a)
        // Forehead, recession, temple, sideburn, arch above the ear and nape.
        let knots: [(Double, Double)] = [
            (0, mira ? 0.439 : 0.50), (0.30, 0.49), (0.62, mira ? 0.396 : 0.565), (0.84, mira ? 0.31 : 0.37),
            (1.02, 0.24), (1.16, -0.32), (1.31, -0.086), (1.52, 0.13), (1.84, 0.09), (2.08, -0.53), (2.45, -0.68),
            (3.15, -0.74),
        ]
        for i in 1..<knots.count where u <= knots[i].0 {
            let (a0, b0) = knots[i - 1]
            let (a1, b1) = knots[i]
            return b0 + (b1 - b0) * ramp(a0, a1, u) + 0.012 * cos(19 * a) + 0.009 * sin(31 * a)
        }
        return -0.74
    }
    func cap() throws -> MeshHandle {
        var patch = Patch()
        try patch.grid(132, 31) { u, v in
            let a = (u * 2 - 1) * Double.pi
            let bottom = edge(a)
            let b = bottom + (1.566 - bottom) * v
            let d = V(sin(a) * cos(b), sin(b), cos(a) * cos(b))
            guard let hit = index.raycast(origin: center * mm, direction: d) else {
                throw PolyCoreError.invalidOperation("Missing scalp at \(a) \(b)")
            }
            let p = hit.point / mm
            let thick = (mira ? 8.5 : 5.0) + 4 * d.y + 1.0 * cos(12 * a + 3 * b)
            return p + d * (-0.15 + thick * ramp(0, 0.23, v))
        }
        return try patch.mesh()
    }
    func sweep(_ p: V, _ noise: V, _ t: Double) -> V {
        let start = p - center
        let r = simd_length(start)
        let n = start / r
        let crown = ramp(0.13, 0.89, n.y)
        let front = ramp(-0.4, 0.77, n.z)
        let part = n.x + (mira ? 0.26 : 0.5) + 0.027 * noise.z
        let s = part < 0 ? -1.0 : 1.0
        let phase = 0.085 * p.z + 0.052 * p.y + 0.031 * p.x + noise.x * 0.20
        let wave = sin(phase + t * 5.1)
        let fly = pow(max(0, noise.x), 18)
        if !mira {
            let length = (0.24 + crown * 0.28 + front * crown * 0.33) * (1 + 0.23 * noise.y)
            let side = s * (0.09 + 0.65 * crown) + 0.13 * wave + 0.16 * noise.z
            let rise = front * 1.4 * ramp(0.22, 0.56, n.y) - 0.93 * (1 - crown)
            let flow = V(side, rise, -0.87 + 0.15 * noise.x)
            let after = simd_normalize(n + flow * length * t)
            let lift =
                (3.6 + 6.2 * crown + 3.1 * front * crown + noise.y * 2.5 + wave * 1.5 + fly * 6.5) * sin(2.65 * t)
            return center + after * (r + lift) + V(0, 0, -5 * t * t * crown)
        }
        // Travel from the part over the skull, then continue downward past
        // the ear. Group neighbouring locks by depth, with loose outer tips.
        let theta = atan2(s * n.x, n.y)
        let over = max(0.0, 1.54 - theta)
        let depth = start.z
        let end = 155 + 14 * sin(phase) + 14 * noise.y
        let distance = t * (over * 91 + max(25, end + min(0, start.y)))
        let angle = theta + min(over, distance / 91)
        let drop = max(0, distance - over * 91)
        let envelope = ramp(0, 0.21, t)
        let bend = sin(phase + distance * 0.042) + 0.48 * cos(distance * 0.071 + phase * 0.6)
        let offset = (6.0 + noise.z * 6 + 6 * bend + fly * 12) * envelope
        let width = hypot(start.x, start.y)
        let push = (front * (32 + 34 * crown) + 8 * noise.x) * ramp(0, 0.62, t)
        let reach = width + (max(width, 89) - width) * front * ramp(0, 1.4, angle - theta)
        let x =
            s * (sin(angle) * (reach + offset - 7 * ramp(70, 160, drop)) + envelope * (3.5 * bend - 5 * pow(t, 5)))
        let y = cos(angle) * (width + offset) - drop
        let z = depth - push + envelope * (5 * bend - 5 * t)
        return center + V(x, y, z)
    }
}
extension Study {
    mutating func hair() throws {
        let scalp = Scalp(mira: mira, index: index)
        let mesh = try scalp.cap()
        let base = material("Undercoat", mira ? [0.044, 0.014, 0.007] : [0.024, 0.012, 0.007], 0.67)
        let color = material("Crown", mira ? [0.115, 0.038, 0.017] : [0.053, 0.025, 0.012], 0.585)
        let id = host("Scalp", mesh, base: base, hair: color)
        try grow(
            id, mesh, count: mira ? 2470 : 2850, segments: mira ? 16 : 7, radius: mira ? 0.202 : 0.172, children: 2
        ) { p, n, r, t in
            scalp.sweep(p, r, t)
        }
    }
}
extension Study {
    mutating func hairline() throws {
        let scalp = Scalp(mira: mira, index: index)
        let female = mira
        var patch = Patch()
        try patch.grid(128, 6) { u, v in
            let a = (2 * u - 1) * 1.13
            let b = scalp.edge(a) - 0.071 + 0.13 * v
            let dir = V(sin(a) * cos(b), sin(b), cos(a) * cos(b))
            guard let hit = index.raycast(origin: scalp.center * mm, direction: dir) else {
                throw PolyCoreError.invalidOperation("Missing hairline")
            }
            return hit.point / mm - dir * 0.32
        }
        let mesh = try patch.mesh()
        let fine = material("Temple strands", female ? [0.083, 0.025, 0.011] : [0.042, 0.018, 0.008], 0.54)
        let id = host("Hairline", mesh, base: fine, hair: fine)
        try grow(
            id, mesh, count: female ? 1560 : 1780, segments: 8, radius: female ? 0.121 : 0.104, children: 1,
            mask: { p in
                let d = simd_normalize(p - scalp.center)
                let a = atan2(d.x, d.z)
                let v = asin(d.y) - scalp.edge(a)
                return 0.018 + 0.982 * ramp(-0.067, 0.028, v)
            }
        ) { p, n, noise, t in
            let d = simd_normalize(p - scalp.center)
            let a = atan2(d.x, d.z)
            let v = asin(d.y) - scalp.edge(a)
            let length = (0.62 + 0.24 * noise.x + 0.2 * ramp(-0.04, 0.035, v))
            let w = sin(0.12 * p.x + t * 3.2 + 0.3 * noise.z)
            let side = abs(a)
            let fly = pow(max(0, noise.y), 9)
            let r = simd_length(p - scalp.center)
            if female {
                let s = a < -0.27 + noise.z * 0.013 ? -1.0 : 1.0
                let angle = atan2(s * d.x, d.y)
                let theta = angle + length * (1.15 + 0.23 * noise.y) * t
                let lift = (14 + noise.z * 4 + 3 * w + 4 * fly) * sin(2.6 * t)
                let x = s * (hypot(p.x, p.y - 17) + lift + 25 * t * t) * sin(theta)
                let y = 17 + (hypot(p.x, p.y - 17) + lift) * cos(theta) + (10 + noise.y * 4) * sin(t * 2.5)
                let z = p.z + (6 + 3 * w) * sin(t * 2.9) - 31 * t * t
                return V(x, y, z)
            }
            let sign = a < -0.51 + noise.z * 0.05 ? -1.0 : 1.0
            let up = 1.1 - 1.7 * ramp(0.65, 1.12, side)
            let flow = V(
                sign * (0.48 + 0.30 * t + 0.14 * w + 0.12 * noise.z), up + 0.29 * noise.z, -0.49 - 0.54 * t)
            let lift = (9 + 3 * noise.y + 2 * w + 3 * fly) * sin(2.45 * t)
            return scalp.center + simd_normalize(d + flow * length * t) * (r + lift)
        }
    }
}
extension Study {
    mutating func parting() throws {
        let female = mira
        let scalp = Scalp(mira: mira, index: index)
        let cap = try scalp.cap().makeSurfaceIndex().get()
        let middle = female ? -0.22 : -0.43
        var strip = Patch()
        try strip.grid(10, 66, reverse: true) { u, v in
            let angle = (female ? 0.949 : 0.82) - v * 1.36
            let x = middle + (u - 0.5) * 0.24 + 0.05 * v
            let a = sqrt(1 - x * x)
            let dir = V(x, a * cos(angle), a * sin(angle))
            guard let h = cap.raycast(origin: scalp.center * mm, direction: dir) else {
                throw PolyCoreError.invalidOperation("Missing part surface")
            }
            return h.point / mm - dir * 0.45
        }
        let mesh = try strip.mesh()
        let strand = material("Part highlights", female ? [0.14, 0.047, 0.021] : [0.065, 0.030, 0.014], 0.5)
        let id = host("Part", mesh, base: strand, hair: strand)
        try grow(id, mesh, count: 1000, segments: 10, radius: 0.14, children: 1) { p, n, r, t in
            let start = p - scalp.center
            let d = simd_normalize(start)
            let s = d.x < middle + 0.024 + 0.015 * r.z ? -1.0 : 1.0
            let width = hypot(start.x, start.y)
            let w = sin(0.085 * p.z + t * 5.1)
            let lift = (6.8 + 2.6 * r.y + 1.65 * w) * sin(t * 2.86)
            let span = female ? 0.94 : (s < 0 ? 0.34 : 0.72)
            let theta = atan2(start.x, start.y) + s * t * (span + r.x * 0.16)
            let z = start.z - (female ? 23 : 29) * t * t + 5.5 * sin(t * 3.4) + r.z * t * 6
            return scalp.center + V((width + lift + 5 * t) * sin(theta), (width + lift) * cos(theta) + 6 * t, z)
        }
    }
}
extension Study {
    mutating func temples() throws {
        guard !mira else { return }
        var patch = Patch()
        for s in [-1.0, 1.0] {
            try patch.grid(26, 20, reverse: s > 0) { u, v in
                let z = -43 - u * 42
                let y = 4 + 14 * u + v * (34 - 12 * u)
                guard let hit = index.raycast(origin: [0, y * mm, z * mm], direction: [s, 0, 0]) else {
                    throw PolyCoreError.invalidOperation("Missing temple")
                }
                return hit.point / mm - V(0.27 * s, 0, 0)
            }
        }
        // Follow the back of the ear and feather the clipped edge at the nape.
        let scalp = Scalp(mira: false, index: index)
        for s in [-1.0, 1.0] {
            try patch.grid(56, 10, reverse: s < 0) { u, v in
                let a = s * (1.84 + u * (Double.pi - 1.84))
                let b = scalp.edge(a) - 0.045 + 0.175 * v
                let d = V(sin(a) * cos(b), sin(b), cos(a) * cos(b))
                guard let hit = index.raycast(origin: scalp.center * mm, direction: d) else {
                    throw PolyCoreError.invalidOperation("Missing nape")
                }
                return hit.point / mm - d * 0.35
            }
        }
        let side = material("Sideburns", [0.042, 0.022, 0.016], 0.54)
        let mesh = try patch.mesh()
        let id = host("Temples", mesh, base: side, hair: side)
        try grow(id, mesh, count: 3200, segments: 4, radius: 0.108, children: 2) { p, n, r, t in
            let s = p.x < 0 ? -1.0 : 1.0
            if p.z < -89 {
                let normal = simd_normalize(p - scalp.center)
                let flow = V(s * r.x * 0.19, -1, -0.3 + 0.24 * r.z)
                let slide = simd_normalize(flow - normal * simd_dot(normal, flow))
                return p + (slide + normal * (0.49 - 0.36 * t)) * (9 + 4 * r.y) * t
            }
            let u = ramp(5, 28, p.y)
            let length = 8 + 12 * u + 3 * r.x
            return p + V(s * (0.42 - 0.18 * t + 0.08 * r.z), -0.94 + 0.52 * u, -0.31 - 0.52 * u + 0.13 * r.y) * t
                * length
        }
    }
}
guard (4...5).contains(CommandLine.arguments.count) else {
    throw PolyCoreError.invalidOperation("Expected Optical.macpoly Mira.macpoly output-directory")
}
let options =
    try CommandLine.arguments.count == 5
    ? JSONDecoder().decode(Options.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[4])))
    : Options()
let output = URL(fileURLWithPath: CommandLine.arguments[3])
for (i, name) in ["Lee", "Mira"].enumerated() {
    var study = try Study(
        URL(fileURLWithPath: CommandLine.arguments[i + 1]), mira: i == 1, seed: UInt64(215 + i), options: options)
    try study.facial()
    try study.fuzz()
    try study.hair()
    try study.hairline()
    try study.parting()
    try study.temples()
    try study.save(output.appending(path: name + ".macpoly"))
}
