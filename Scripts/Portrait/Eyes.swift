import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

typealias V = SIMD3<Double>
typealias UV = SIMD2<Float>
let mm = 0.001
guard CommandLine.arguments.count == 3 else {
    throw PolyCoreError.invalidOperation("Expected Skin.macpoly and an empty output directory.")
}
let here = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = URL(fileURLWithPath: CommandLine.arguments[2])
var doc = try PackageReader().read(at: here).snapshot
// Mesh hashes include the per-import UUID. Normalize a private clone so
// a fresh intake of the same pinned archive matches across machines.
let referenceID = MeshID(UUID(uuidString: "00000000-0000-0000-0000-000000000000")!)
guard !doc.isReadOnly, doc.meshes.count == 1, let head = doc.meshes.values.first,
    doc.materials.count == 1, doc.materials.values.first?.skinProfile != nil,
    head.clone(withNewID: referenceID).contentHashHex
        == "f1934aef819c4c00dff6e24ad502da5e22eb0bf77d5efb480eea39e3a219dc5a"
else {
    FileHandle.standardError.write(Data("Expected the unmodified 4096 scan mesh and M2 skin profile.\n".utf8))
    exit(1)
}
doc.renderSettings.realistic = doc.renderSettings.pathTracing(samples: 128, bounces: 8, denoise: true)
@discardableResult
@MainActor func add(_ name: String, _ kind: ObjectKind, _ t: Transform, parent: ObjectID? = nil) -> ObjectID {
    var o = SceneObject(
        name: name, collectionID: doc.rootCollectionID, childOrder: doc.objectOrder.count, transform: t, kind: kind)
    o.parentID = parent
    doc.objects[o.id] = o
    doc.objectOrder.append(o.id)
    doc.collections[doc.rootCollectionID]?.objectIDs.append(o.id)
    return o.id
}
@MainActor func camera(_ name: String, _ center: V, _ angle: Double, _ lens: Double) {
    let a = angle * .pi / 180
    let t = CameraMath.cameraWorldTransform(eye: center + V(sin(a), 0, cos(a)) * 0.6, target: center)
    add(name, .camera(.init(projection: .perspective(focalLengthMM: lens), nearClip: 0.01, farClip: 2)), t)
}
camera("Eyes", [0, -0.006, 0.016], 0, 214)
camera("Detail", [-0.031, -0.006, 0.016], 0, 480)
camera("Grazing", [-0.031, -0.006, 0.016], -68, 450)
@MainActor func save(_ name: String) throws {
    let url = dest.appending(path: name + ".macpoly")
    guard !FileManager.default.fileExists(atPath: url.path) else {
        throw PolyCoreError.invalidOperation("Choose a new output folder.")
    }
    _ = try PackageWriter().write(snapshot: doc, to: url)
    let back = try PackageReader().read(at: url).snapshot
    precondition(!back.isReadOnly && doc.objects == back.objects && doc.materials == back.materials)
    precondition(doc.images.mapValues(\.encodedBytes) == back.images.mapValues(\.encodedBytes))
    precondition(doc.meshes.mapValues(\.contentHashHex) == back.meshes.mapValues(\.contentHashHex))
    print("Reopened", name)
}

// Dimensions in this file are millimeters until a mesh or transform is written.
struct Surface {
    var p = [V]()
    var f = [[Int]]()
    var tex = [[UV]]()
    mutating func append(_ ids: [Int], _ uv: [UV]? = nil) {
        f.append(ids)
        tex.append(uv ?? Array(repeating: .zero, count: ids.count))
    }

    func build(id: MeshID = MeshID()) throws -> MeshHandle {
        // Compact away vertices from the original inner socket.
        let used = Set(f.joined()).sorted()
        let remap = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, UInt32($0)) })
        let built = try MeshHandle.buildFromRaw(
            id: id, positions: used.map { p[$0] * mm },
            faceCornerCounts: f.map { UInt32($0.count) },
            faceVertexIndices: f.flatMap { $0.map { remap[$0]! } }, cornerUVs: tex.flatMap { $0 }
        ).get().mesh
        guard !built.isReadOnlyPreview else { throw PolyCoreError.invalidOperation("Invalid optical surface") }
        return try built.setFaceAttributes(faceIDs: built.faces.map(\.id), smooth: true).get().mesh
    }

    // From the front pole around the outside towards the back. The first
    // edge may be left open for the iris recess. Planar UVs center the iris.
    static func lathe(_ profile: [(Double, Double)], uvRadius: Double = 6, count: Int = 80) -> Surface {
        var s = Surface()
        var last = [Int]()
        let tau = Double.pi * 2
        for (r, z) in profile {
            var ring = [Int]()
            for i in 0..<count {
                let a = Double(i) * tau / Double(count)
                if i == 0 || r > 0 { s.p.append(V(r * cos(a), r * sin(a), z)) }
                ring.append(s.p.count - 1)
            }
            if !last.isEmpty {
                for i in 0..<count {
                    let j = (i + 1) % count
                    var ids = [last[i], ring[i]]
                    if ring[i] != ring[j] { ids.append(ring[j]) }
                    if last[i] != last[j] { ids.append(last[j]) }
                    let uv = ids.map { k in
                        UV(Float(0.5 + s.p[k].x / (2 * uvRadius)), Float(0.5 + s.p[k].y / (2 * uvRadius)))
                    }
                    s.append(ids, uv)
                }
            }
            last = ring
        }
        return s
    }
}

struct Fit {
    let side: Double
    var label: String { side < 0 ? "Right" : "Left" }
    var center: V { V(side * 31.45, side < 0 ? -6.95 : -6.5, side < 0 ? 2.0 : 2.65) }
    let radius = 14.4
    var limbus: Double { sqrt(radius * radius - 36) }

    // Distribute columns to follow the scan's uneven canthus topology.
    func edge(_ n: Int) -> V {
        let u = [
            0.02, 0.32, 0.55, 0.73, 0.84, 0.91, 0.955, 0.98, 0.995, 1.0, 0.989, 0.966, 0.94, 0.90, 0.85, 0.77, 0.66,
            0.50, 0.29, 0.03, -0.21, -0.43, -0.60, -0.74, -0.85, -0.92, -0.976, -1.0, -0.989, -0.955, -0.86, -0.70,
            -0.51, -0.29,
        ][n]
        let upper = n <= 9 || n >= 27
        let bell = pow(max(0, 1 - u * u), 0.74)
        let x = 13.05 * u
        let y = -0.82 + 0.47 * u + (upper ? (side < 0 ? 4.7 : 4.95) - 1.2 * u : -3.65 - 0.9 * u) * bell
        let z = sqrt(max(0, radius * radius - x * x - y * y)) + 0.20 + max(0, 1 - hypot(x, y) / 6) * 1.4
        return center + V(side * x, y, z)
    }
}

func opened(_ mesh: MeshHandle, _ eyes: [Fit]) throws -> Surface {
    let verts = mesh.vertices
    let pos = verts.map { V($0.position.x, $0.position.y, $0.position.z) / mm }
    let id = Dictionary(uniqueKeysWithValues: verts.enumerated().map { ($1.id, $0) })
    var patches = [[Int]]()
    var coords = [[UV]]()
    var adjacent = Array(repeating: Set<Int>(), count: pos.count)
    var incident = Array(repeating: [Int](), count: pos.count)
    var uv = [Int: UV]()
    for face in mesh.faces {
        let start = Int(face.cornerStart)
        let cs = mesh.corners[start..<(start + Int(face.cornerCount))]
        let ids = cs.map { id[$0.vertexID]! }
        let uvs = cs.map { UV($0.uv.x, $0.uv.y) }
        for i in ids.indices {
            let a = ids[i]
            let b = ids[(i + 1) % ids.count]
            adjacent[a].insert(b)
            adjacent[b].insert(a)
            incident[a].append(patches.count)
            uv[a] = uvs[i]
        }
        patches.append(ids)
        coords.append(uvs)
    }
    var out = Surface(p: pos)
    var omitted = Set<Int>()
    for eye in eyes {
        let sign = eye.side
        func nearest(_ target: V) -> Int {
            pos.indices.min { simd_distance_squared(pos[$0], target) < simd_distance_squared(pos[$1], target) }!
        }
        // Two landmarks identify the ring and its temporal direction. No scan data is embedded.
        let anchors =
            sign > 0
            ? [V(32.26, -6.94, 19.47), V(36.05, -7.23, 18.56)] : [V(-32.55, -8.24, 18.70), V(-37.66, -8.72, 17.66)]
        var ring = anchors.map(nearest)
        while ring.count <= 34 {
            let a = ring[ring.count - 2]
            let b = ring.last!
            let next = adjacent[b].filter { c in
                c != a && !incident[b].contains { patches[$0].contains(a) && patches[$0].contains(c) }
            }
            guard next.count == 1, let c = next.first else {
                throw PolyCoreError.invalidOperation("Missing lid loop")
            }
            if c == ring[0] { break }
            ring.append(c)
        }
        guard ring.count == 34 else { throw PolyCoreError.invalidOperation("Unexpected socket topology") }
        let fence = Set(ring)
        let seed = nearest(sign > 0 ? V(32.1, -8.88, 19.22) : V(-31.77, -9.53, 17.49))
        var inner: Set<Int> = [seed]
        var todo = [seed]
        while let a = todo.popLast() {
            for b in adjacent[a] where !fence.contains(b) && inner.insert(b).inserted { todo.append(b) }
        }
        guard inner.count == 647 else { throw PolyCoreError.invalidOperation("Unexpected socket extent") }
        omitted.formUnion(inner)
        let edge = ring.indices.map(eye.edge)
        let rim = edge.enumerated().map { i, q -> V in
            let upper = i <= 9 || i >= 27
            let offset = q - eye.center
            let u = offset.x * sign / 13.05
            let bow = sqrt(max(0, 1 - u * u))
            return q + V(sign * u * 1.25, (upper ? 1.45 : -1.20) * bow, 1.25 + max(0, -u) * 3.9 - max(0, u) * 0.55)
        }
        // Carry lid motion into successive exterior loops. Stop before the brow.
        var offsets = [Int: V]()
        for (i, k) in ring.enumerated() { offsets[k] = rim[i] - pos[k] }
        var front = ring
        for gain in [0.74, 0.50, 0.24, 0.08] {
            let candidates = Set(front.flatMap { adjacent[$0] }).filter {
                !inner.contains($0) && offsets[$0] == nil
            }
            var added = [Int: V]()
            for k in candidates.sorted() {
                let ix = ring.indices.sorted {
                    simd_distance_squared(pos[ring[$0]], pos[k]) < simd_distance_squared(pos[ring[$1]], pos[k])
                }
                let close = ix.prefix(2)
                let avg = close.reduce(V.zero) { $0 + (rim[$1] - pos[ring[$1]]) } * 0.5
                added[k] = avg * gain
            }
            offsets.merge(added) { a, _ in a }
            front = added.keys.sorted()
        }
        for (k, delta) in offsets { out.p[k] += delta }
        var prev = ring
        var prevUV = ring.map { uv[$0]! }
        let innerUV = ring.map { a in adjacent[a].filter(inner.contains).sorted().first.flatMap { uv[$0] } ?? uv[a]!
        }
        for step in 0..<4 {
            var strip = [Int]()
            var nextUV = [UV]()
            for i in ring.indices {
                var p = edge[i]
                switch step {
                case 0: p += (rim[i] - p) * 0.42 + V(0, 0, 0.45)
                case 1: p.z += 0.54
                case 2: p.z -= 0.35
                default: p.z -= 2.4
                }
                strip.append(out.p.count)
                out.p.append(p)
                let alpha: Float = [0.45, 0.82, 0.96, 1.0][step]
                nextUV.append(uv[ring[i]]! * (1 - alpha) + innerUV[i] * alpha)
            }
            for i in ring.indices {
                let j = (i + 1) % ring.count
                var ids = [prev[i], strip[i], strip[j], prev[j]]
                var tex = [prevUV[i], nextUV[i], nextUV[j], prevUV[j]]
                if sign < 0 {
                    ids.reverse()
                    tex.reverse()
                }
                for corners in [[0, 1, 2], [0, 2, 3]] {
                    out.append(corners.map { ids[$0] }, corners.map { tex[$0] })
                }
            }
            prev = strip
            prevUV = nextUV
        }
    }
    for (i, face) in patches.enumerated() where omitted.isDisjoint(with: face) {
        let points = face.map { out.p[$0] }
        if face.count == 4 && !face.allSatisfy({ out.p[$0] == pos[$0] }) {
            let n = simd_cross(points[2] - points[0], points[3] - points[1])
            let axis = (0..<3).max { abs(n[$0]) < abs(n[$1]) }!
            let flipped = (0..<4).contains { j in
                let a = points[j]
                let b = points[(j + 1) % 4]
                let c = points[(j + 2) % 4]
                return simd_cross(b - a, c - b)[axis] * n[axis] <= 0
            }
            if flipped {
                let d = simd_distance(points[0], points[2]) < simd_distance(points[1], points[3]) ? 0 : 1
                for tri in [[0, 1, 2], [0, 2, 3]] {
                    out.append(tri.map { face[($0 + d) % 4] }, tri.map { coords[i][($0 + d) % 4] })
                }
                continue
            }
        }
        out.append(face, coords[i])
    }
    return out
}

@MainActor func material(_ name: String, _ rgb: V, _ rough: Double, transmission: Double = 0, ior: Double = 1.5)
    -> MaterialResource
{
    let m = MaterialResource(
        name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: 0, roughnessFactor: rough,
        transmissionFactor: transmission, ior: ior)
    doc.materials[m.id] = m
    return m
}
@MainActor @discardableResult
func part(_ name: String, _ surface: Surface, _ m: MaterialResource, parent: ObjectID?, t: Transform = .identity)
    throws -> ObjectID
{
    let mesh = try surface.build()
    doc.meshes[mesh.meshID] = mesh
    doc.meshNames[mesh.meshID] = name
    return add(name, .mesh(.init(meshID: mesh.meshID, materialSlots: [m.id])), t, parent: parent)
}

try save("Closed")
let pair = [Fit(side: -1), Fit(side: 1)]
let skin = try opened(head, pair).build(id: head.meshID)
doc.meshes[head.meshID] = skin
let sclera = material("Sclera", [0.57, 0.48, 0.43], 0.35)
let color = material("Iris", [0.085, 0.155, 0.16], 0.51)
let dark = material("Pupil", [0.002, 0.001, 0.001], 0.9)
var pivots = [ObjectID]()
for eye in pair {
    let pivot = add(eye.label + " gaze", .empty, Transform(translation: eye.center * mm))
    pivots.append(pivot)
    let a = asin(6 / eye.radius)
    var arc = [(6.0, eye.limbus - 1.4), (6.0, eye.limbus - 0.16)]
    for i in 0..<48 {
        let t = a + (.pi - a) * Double(i) / 48
        arc.append((eye.radius * sin(t), eye.radius * cos(t)))
    }
    arc.append((0, -eye.radius))
    try part(eye.label + " sclera", .lathe(arc, uvRadius: eye.radius), sclera, parent: pivot)
    try part(
        eye.label + " iris", .lathe([(0, 0), (3, 0.08), (5.65, 0.16), (6.04, 0.19)]), color,
        parent: pivot, t: Transform(translation: [0, 0, (eye.limbus - 0.44) * mm]))
    try part(
        eye.label + " pupil", .lathe([(0, 0), (2.18, 0)]), dark,
        parent: pivot, t: Transform(translation: [0, 0, (eye.limbus - 0.31) * mm]))
}
try save("Base")

func irisMap(_ n: Int) throws -> ImageResource {
    // Periodic polar fibers with a scalloped collarette and a dark limbal band.
    var bytes = [UInt8]()
    func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }
    func encode(_ x: Double) -> UInt8 { UInt8(255 * pow(max(0, min(1, x)), 1 / 2.2)) }
    for y in 0..<n {
        for x in 0..<n {
            let u = (Double(x) + 0.5) * 2 / Double(n) - 1
            let v = (Double(y) + 0.5) * 2 / Double(n) - 1
            let r = hypot(u, v)
            let a = atan2(v, u)
            let collar = 0.55 + 0.04 * sin(11 * a) + 0.025 * sin(31 * a) + 0.013 * cos(51 * a)
            let t = a + 0.017 * sin(21 * a + 7 * r) + 0.025 * cos(10 * a - 5 * r)
            let spokes =
                0.16 * cos(47 * t + sin(22 * a)) + 0.125 * sin(104 * t + 9 * r) + 0.075 * sin(176 * t - 10 * r)
            let fold = 0.08 * sin(119 * r + 2 * cos(18 * a)) * smooth(0.67, 0.87, r)
            let ring = 1 - 0.86 * smooth(0.81 + 0.02 * sin(43 * t), 0.975, r)
            let value = max(0.06, 0.49 + spokes + fold + 0.09 * cos(16 * a) - 0.12 * cos(32 * (r - collar))) * ring
            let warm = 1 - smooth(collar - 0.07, collar + 0.05, r)
            bytes += [
                encode(value * (0.78 + 0.9 * warm)), encode(value * (1 - 0.25 * warm)),
                encode(value * (1 - 0.61 * warm)), 255,
            ]
        }
    }
    let data = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: n, height: n, isSRGB: true).get()
    return ImageResource(name: "Iris fibers", format: .png, width: n, height: n, encodedBytes: data)
}

extension Fit {
    func cap() -> Surface {
        let curve = 8.5
        var profile = [(Double, Double)]()
        for j in 0...32 {
            let r = 6 * Double(j) / 32
            let z = limbus + sqrt(curve * curve - r * r) - sqrt(curve * curve - 36)
            profile.append((r, z))
        }
        // Aqueous and cornea share a medium. The opaque iris terminates
        // the ray before it can reflect off a fictitious air gap.
        profile += [(6.08, limbus - 0.09), (6.09, limbus - 0.68), (6, limbus - 0.82), (0, limbus - 0.82)]
        return .lathe(profile)
    }

    // Same cubic subdivision limit as the supporting lid loop. Keep the
    // tear strip attached to the face while the eyeball moves underneath.
    func moisture() -> Surface {
        var s = Surface()
        let count = 8
        for i in 0...68 {
            let u = 9 + 18 * Double(i) / 68
            let k = Int(floor(u))
            let t = u - Double(k)
            let b0 = pow(1 - t, 3) / 6
            let b3 = pow(t, 3) / 6
            let b1 = (4 - 6 * t * t + 3 * t * t * t) / 6
            let b2 = 1 - b0 - b1 - b3
            let center = edge(k - 1) * b0 + edge(k) * b1 + edge(k + 1) * b2 + edge(k + 2) * b3
            let tangent = simd_normalize(edge(k + 1) - edge(k - 1))
            let up = simd_normalize(simd_cross(tangent, V(0, 0, side)))
            let forward = simd_cross(up, tangent) * side
            let thickness = 0.14 + 0.22 * exp(-pow((u - 25.6) / 1.3, 2))
            for j in 0..<count {
                let a = 2 * Double.pi * Double(j) / Double(count)
                s.p.append(center + up * (0.055 + thickness * cos(a)) + forward * (0.46 + thickness * sin(a)))
                if i > 0 {
                    let x = i * count + j
                    let y = i * count + (j + 1) % count
                    var ids = [x - count, x, y, y - count]
                    if side < 0 { ids.reverse() }
                    s.append(ids)
                }
            }
        }
        return s
    }
}
func scleraMap(_ n: Int) throws -> ImageResource {
    var bytes = [UInt8]()
    for y in 0..<n {
        for x in 0..<n {
            let u = (Double(x) + 0.5) * 2 / Double(n) - 1
            let v = (Double(y) + 0.5) * 2 / Double(n) - 1
            let r = hypot(u, v)
            let a = atan2(v, u)
            let flushed = max(0, min(1, (r - 0.53) * 2.5))
            let veins = sin(15 * a + 0.65 * sin(38 * r + 5 * a) + 0.3 * cos(70 * r - 7 * a))
            let tint = flushed * (0.47 + 0.18 * pow(max(0, veins), 16))
            bytes += [UInt8(255 - 36 * tint), UInt8(255 - 149 * tint), UInt8(255 - 139 * tint), 255]
        }
    }
    let data = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: n, height: n, isSRGB: true).get()
    return ImageResource(name: "Scleral tint", format: .png, width: n, height: n, encodedBytes: data)
}
let white = try scleraMap(512)
doc.images[white.id] = white
doc.materials[sclera.id]?.baseColorTexture = .init(imageID: white.id)
let texture = try irisMap(512)
doc.images[texture.id] = texture
doc.materials[color.id]?.baseColorFactor = [0.20, 0.32, 0.34, 1]
doc.materials[color.id]?.baseColorTexture = .init(imageID: texture.id)
doc.materials[sclera.id]?.roughnessFactor = 0.24
let clear = material("Cornea", .one, 0.045, transmission: 1, ior: 1.376)
let tear = material("Tear line", [0.41, 0.16, 0.12], 0.13, ior: 1.42)
for (eye, pivot) in zip(pair, pivots) {
    try part(eye.label + " cornea", eye.cap(), clear, parent: pivot)
    try part(eye.label + " wet margin", eye.moisture(), tear, parent: nil)
}
try save("Optical")

let fitted = doc
let target = V(0.002, -0.030, -0.061)
guard let key = doc.objects.values.first(where: { $0.name == "Key" }) else {
    throw PolyCoreError.invalidOperation("Expected study softbox.")
}
doc.objects[key.id]?.transform = CameraMath.cameraWorldTransform(eye: target + V(0.47, 0.4, 0.55), target: target)
try save("Softbox")
doc = fitted
for (eye, pivot) in zip(pair, pivots) {
    let direction = simd_normalize(V(325, -6, 1200) - eye.center)
    let degrees = V(-asin(direction.y), atan2(direction.x, direction.z), 0) * (180 / Double.pi)
    doc.objects[pivot]?.transform.rotation = .fromEulerXYZDegrees(degrees)
}
try save("Look")
