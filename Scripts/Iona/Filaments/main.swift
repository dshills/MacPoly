import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

// Offline upgrade for the calibrated Iona portraits. Input rails, simulated
// flow and radii use millimetres relative to the chin. Meshes and guides use metres.
typealias V = SIMD3<Double>
let vertexBudget = 791_996
let o = V(0, 1.4792, 0)
let up = V(0, 1, 0)
let right = V(1, 0, 0)
let front = V(0, 0, 1)
func stop(_ message: String) -> PolyCoreError { .invalidOperation(message) }
func smooth(_ a: Double, _ b: Double, _ v: Double) -> Double {
    let t = max(0, min(1, (v - a) / (b - a)))
    return t * t * (3 - 2 * t)
}
func unit(_ p: V) -> V { simd_length_squared(p) > 1e-14 ? simd_normalize(p) : up }
func blend(_ a: V, _ b: V, _ k: Double) -> V { a + (b - a) * k }
struct Dice {
    var state: UInt64 = 1_024_432
    mutating func draw() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 32) / 4_294_967_296
    }
    mutating func noise() -> Double { draw() * 2 - 1 }
}

struct Pattern {
    var coil = 0.0, wave = 0.0, tied = 0.0, salt = 0.0
    let long: Bool
    init(long: Bool, folder: URL?) throws {
        self.long = long
        if long { return }
        guard let folder else { throw stop("The cropped style needs the two reference images.") }
        func pixels(_ name: String) throws -> [Double] {
            let file = folder.appendingPathComponent("Input-" + name + ".png")
            guard let img = ColorService.decodeRGBA8(data: try Data(contentsOf: file), isSRGB: true),
                img.width == 768, img.height == 1024
            else { throw stop("Expected registered 768 by 1024 portrait pair.") }
            return (0..<(768 * 1024)).map { j in
                let k = 4 * j
                let r = Double(img.bytes[k])
                let g = Double(img.bytes[k + 1])
                let b = Double(img.bytes[k + 2])
                return 0.299 * r + 0.587 * g + 0.114 * b
            }
        }
        let f = try pixels("Front")
        let s = try pixels("Side")
        // Sample the interior of the crown. Eigenvalue contrast separates
        // an aligned sweep from short, randomly oriented spirals.
        var contrast = 0.0
        var direction = 0.0
        var samples = 0.0
        for x in stride(from: 262, to: 506, by: 12) {
            guard let top = (8..<420).first(where: { f[768 * $0 + x] < 110 }) else { continue }
            for y in stride(from: top + 12, to: top + 75, by: 12) {
                var a = 0.0
                var b = 0.0
                var c = 0.0
                for j in y..<y + 12 {
                    for i in x..<x + 12 {
                        let k = 768 * j + i
                        let dx = f[k + 2] - f[k - 2]
                        let dy = f[k + 1536] - f[k - 1536]
                        a += dx * dx
                        b += dy * dy
                        c += dx * dy
                    }
                }
                contrast += sqrt((a + b) / 144)
                direction += hypot(a - b, 2 * c) / (a + b + 1)
                samples += 1
            }
        }
        guard samples > 60 else { throw stop("Too few crown samples.") }
        contrast /= samples
        direction /= samples
        func back(_ y: Int) -> Double { Double((300..<768).last(where: { s[y * 768 + $0] < 94 }) ?? 300) }
        let bump = (back(460) + back(500) - back(260) - back(300)) / 2
        tied = smooth(18, 60, bump)
        coil = smooth(0.318, 0.17, direction) * (1 - tied)
        wave = smooth(0.338, 0.49, direction) * smooth(53, 24, contrast) * (1 - tied)
        salt = smooth(25, 65, contrast)
        print("Signal", direction, contrast, bump, "flow", coil, wave, tied, salt)
    }
}

struct Lock {
    var line: [V]
    var shade: Int
    var span: Double
}
func combs(_ mesh: MeshHandle) throws -> [Lock] {
    let vertices = mesh.vertices
    let corners = mesh.corners
    var locks = [Lock]()
    var tail = 0
    var maxSpan = 0.0
    var shade = 0
    var line = [V]()
    func end() {
        if line.count > 1 { locks.append(Lock(line: line, shade: shade, span: maxSpan)) }
        line = []
        maxSpan = 0
    }
    func add(_ i: Int) {
        let p = V(pgVec3d: vertices[i].position)
        let q = V(pgVec3d: vertices[i + 1].position)
        line.append(((p + q) * 0.5 - o) * 1000)
        maxSpan = max(maxSpan, simd_distance(p, q) * 1000)
    }
    // Read the two rails as guide samples. No triangles are carried forward.
    var next = 0
    for (j, f) in mesh.faces.enumerated() where j % 2 == 0 {
        let a = Int(f.cornerStart)
        guard f.cornerCount == 3 else { throw stop("Expected a paired hair strip") }
        if line.isEmpty || !((0..<3).contains { corners[a + $0].vertexID == vertices[tail].id }) {
            end()
            guard next + 3 < vertices.count else { throw stop("Unordered hair rails") }
            add(next)
            next += 2
        }
        tail = next
        guard next + 1 < vertices.count else { throw stop("Missing strand end") }
        add(next)
        next += 2
        shade = Int(f.materialSlot)
    }
    end()
    guard next == vertices.count, locks.count > 1 else { throw stop("Unaccounted guide points") }
    return locks
}

// Interpolate along the original part and section lines, in millimetres.
// The old strips describe flow only. Each new fibre has a radial profile.
func along(_ a: [V], _ t: Double) -> V {
    let s = Double(a.count - 1) * max(0, min(t, 1))
    let i = min(a.count - 2, Int(s))
    let u = s - Double(i)
    let b = a[i]
    let c = a[i + 1]
    let m = (c - a[max(0, i - 1)]) * 0.5
    let n = (a[min(a.count - 1, i + 2)] - b) * 0.5
    return blend(b, c, u * u * (3 - 2 * u)) + m * (u * (1 - u) * (1 - u)) - n * (u * u * (1 - u))
}
let skull = V(0, 143, -7)
let radii = V(80, 95, 89)
func outward(_ p: V) -> V { unit((p - skull) / radii / radii) }
func transverse(_ p: V) -> V { unit(simd_cross(p, abs(p.y) > 0.87 ? front : up)) }
struct Follicle {
    let lock: Lock, style: Pattern, n: V, side: Double
    let flow: Double, random: V, phase: Double, wisp: Double, tuft: Double, rim: Double
    let extra: Bool
    init(_ l: Lock, _ style: Pattern, _ extra: Bool, _ rng: inout Dice) {
        self.style = style
        lock = l
        self.extra = extra
        let p = l.line[0]
        n = outward(p)
        side = p.x < 0 ? -1 : 1
        random = V(rng.noise(), rng.noise(), rng.noise())
        phase = 6.28 * rng.draw()
        let elevation = smooth(126, 193, p.y)
        flow = elevation * (0.45 + 0.55 * smooth(-15, 67, p.z))
        tuft = sin(p.x * 0.22 + p.z * 0.089 + 0.6 * sin(p.y * 0.31)) + 0.5 * sin(p.y * 0.395 - p.x * 0.26)
        wisp = pow(rng.draw(), extra ? 7 : 38)
        rim = smooth(75, 38, abs(p.x)) * smooth(50, 79, p.z) * smooth(196, 173, p.y)
    }
    func point(_ t: Double) -> V {
        let root = lock.line[0]
        let a = random.x
        let b = random.y
        let c = random.z
        let away = smooth(0, 0.22, t)
        if style.long {
            let span = simd_length(lock.line.last! - root)
            let length = smooth(48, 200, span)
            let t1 = t * (1 - 0.04 * (1 + c) - 0.07 * wisp)
            let p = along(lock.line, t1)
            let wave = sin(0.041 * p.y + 0.033 * p.z + side * 1.3)
            let softness = 0.25 + 0.75 * length
            let scatter = (extra ? 2.2 : 0.49) + t * 1.4
            let lift = (1.24 * tuft + (extra ? 3.75 : 0.55) + 3.4 * wisp + 1.6 * b) * sin(t * 3.5)
            let normal = unit(blend(n, unit(V(side * 0.84, 0.06, 0.52)), smooth(0, 0.41, t) * length))
            let loose = sin(phase + t * 10.5) + 0.55 * cos(phase * 1.7 + t * 18)
            let offset = V(a * scatter + side * (2.3 * wave + 0.32 * loose), b * 1.6, c * scatter + 0.44 * loose)
            let fuzz = V(cos(phase + 24 * t), 0.14 * sin(t * 15), sin(phase + t * 16)) * (0.18 + 0.36 * wisp)
            let shake = (offset + fuzz) * away + normal * (lift + loose * 1.3 * wisp)
            return p + shake * softness - n * (0.49 * (1 - smooth(0, 0.08, t)))
        }
        let h = style.coil
        let curl = style.wave
        let bound = style.tied
        let f = flow
        let crown = smooth(110, 196, root.y)
        let wiggle = sin(phase + t * 5.7)
        let texture = 0.19 * sin(phase + 11 * t) + a * 0.84 + 0.5 * wiggle
        let travel = (1 + 0.27 * b) * (0.98 + 0.28 * f + 0.21 * curl) * (1 - 0.43 * wisp)
        let arc = along(lock.line, min(t * travel, 1))
        let flowAxis = V(
            0.34 + 0.34 * tanh((root.x + 10) / 21) * crown, -0.82 + crown * (1.05 + 0.78 * f), -0.78 - 0.39 * f)
        let tangent = unit(flowAxis - n * simd_dot(flowAxis, n))
        let across = unit(simd_cross(n, tangent))
        let len = (14 + 29 * crown + 22 * f) * travel
        let sweep = sin(t * 3.3 + tuft * 0.72) - sin(tuft * 0.72)
        let swerve = 1.6 * texture + 0.64 * tuft + 3.2 * sweep * f
        let local = root + tangent * (t * len) + across * (away * swerve)
        let radius = simd_length((root - skull) / radii)
        func project(_ p: V) -> V { skull + (p - skull) * (radius / simd_length((p - skull) / radii)) }
        let base = project(local)
        let arcRise = (2.8 + 8 * f + 3 * crown + 1.65 * tuft + 1.4 * c) * (1 + 0.16 * b)
        let crest = arcRise * sin(2.62 * t) + (1.75 + 4.5 * wisp + 0.6 * wiggle) * away
        var p = blend(arc, base + outward(base) * crest, 0.78)
        if curl > 0 {
            let loop = tuft * 1.65 + 0.105 * root.y + a * 0.20
            let sw = loop + t * 6.75
            let turn = 7.8 * (sin(sw) - sin(loop)) + 0.68 * cos(13 * t + phase)
            let q = project(root + tangent * (len * t * 0.62) + across * (away * turn))
            let height =
                (4.7 + 6.1 * crown + 7 * f + 4.9 * cos(sw) + 3.4 * tuft + 1.1 * b) * sin(2.35 * t) + away
                * (1.8 + 2 * wisp)
            p = blend(p, q + outward(q) * height, curl)
        }
        if h > 0 {
            let turn = t * (7.8 + 2.2 * c) + phase
            let spiral =
                (tangent * (cos(turn) - cos(phase)) + across * (sin(turn) - sin(phase))) * (2.21 + 0.41 * a)
            let q = root + spiral + tangent * (t * (11.0 + 10.0 * crown))
            let lift = (7.0 + 7.1 * crown + 1.65 * tuft + 1.8 * b + wisp * 2) * sin(1.80 * t)
            p = blend(p, q + n * lift, h * (0.82 + 0.18 * b))
        }
        if bound > 0 {
            let theta = atan2(root.x, root.z + 7)
            let back = V(0, -0.28, -1)
            let axis = unit(back - n * simd_dot(n, back) + V(0.19 * tanh(root.x / 14) + 0.075 * a, 0.28 * f, 0))
            let q = project(root + axis * (len * t * 1.29) + across * (away * texture * 2.45))
            let shell =
                q + outward(q)
                * ((4.6 + 1.5 * tuft + 1.3 * c + 3.9 * f) * sin(2.28 * t) + away * (0.65 + 3 * wisp))
            let wrap = smooth(1.9, 2.55, abs(theta)) * smooth(181, 111, root.y)
            let angle = theta * 3.2 + phase * 0.1
            let k = angle + 5.2 * t
            let bun = V(32 * sin(k), 104 + 32 * cos(k), -117 - 13 * sin(t * 3.14)) + random * 4.0
            p = blend(p, blend(shell, bun, wrap * smooth(0, 0.51, t)), bound)
        }
        let lift = (extra ? 1.7 + 3.1 * wisp : 0.32 * wisp) * (1 - 0.56 * h)
        let edge = n * (lift * sin(t * 2.16) - 0.57 * (1 - away))
        let frizz = across * (away * (0.14 * sin(phase + 13 * t) + wisp * 1.4 * wiggle))
        let ear = smooth(50, 69, abs(root.x)) * smooth(176, 144, root.y) * smooth(48, 9, abs(root.z))
        let comb = V(-side * 3, 8, -3) * ear * away
        return p + edge + frizz + comb
    }
}

// One calibrated mesh carries both the dense underlayer and the mobile
// follicles. Tilt the tangent frames rather than translating a hair root.
struct Fibres {
    var xyz = [V](), normals = [SIMD3<Float>](), uv = [SIMD2<Float>]()
    var indices = [UInt32](), slots = [UInt32]()
    var anchors = [V](), guidePoints = [V](), lean = [V](), spring = [V]()
    mutating func tri(_ a: Int, _ b: Int, _ c: Int, _ slot: Int) {
        indices.append(UInt32(a))
        indices.append(UInt32(b))
        indices.append(UInt32(c))
        slots.append(UInt32(slot))
    }
    mutating func point(_ p: V, _ n: V, _ u: Double, _ v: Double) {
        xyz.append(o + p * 0.001)
        normals.append(SIMD3<Float>(n))
        uv.append(SIMD2(Float(u), Float(v)))
    }
    mutating func plant(_ f: Follicle, _ segments: Int) {
        let p = f.point(0)
        let n = f.n
        let i = xyz.count
        let side = transverse(n)
        let across = simd_cross(n, side)
        let length = simd_distance(f.point(1), p)
        let amp = (0.038 + 0.034 * f.wisp + 0.012 * f.random.y) * min(1, 95 / max(1, length))
        let q = simd_quatd(angle: amp, axis: unit(simd_cross(unit(f.point(1) - p), right)))
        let r = simd_quatd(angle: -amp * 0.7, axis: unit(simd_cross(unit(f.point(1) - p), V(1, 0.23, 0.15))))
        for j in 0..<3 {
            let a = 2 * Double.pi * Double(j) / 3
            let arm = (side * cos(a) + across * sin(a)) * 0.31
            point(p + arm, n, cos(a) * 0.35 + 0.5, sin(a) * 0.35 + 0.5)
            lean.append((q.act(arm) - arm) * 0.001)
            spring.append((r.act(arm) - arm) * 0.001)
        }
        tri(i, i + 1, i + 2, 0)
        anchors.append(o + p * 0.001)
        for j in 0...segments { guidePoints.append(o + f.point(Double(j) / Double(segments)) * 0.001) }
    }
    mutating func grow(_ f: Follicle, _ rings: Int, _ sides: Int) {
        var path = [V]()
        for i in 0..<rings { path.append(f.point(Double(i) / Double(rings - 1))) }
        var side = transverse(unit(path[1] - path[0]))
        let span = f.lock.span
        let base =
            f.style.long ? min(0.191, 0.039 + 0.407 * span) : (0.113 + 0.096 * span) * (1 + 0.25 * f.style.coil)
        let radius = base * (1 + 0.18 * f.random.x) * (1 - 0.52 * f.wisp) * (1 - 0.3 * f.rim)
        var dye = f.lock.shade
        if !f.style.long && dye >= 7 && f.random.z > f.style.salt * 1.32 - 0.90 { dye = 3 }
        for k in path.indices {
            let t = Double(k) / Double(rings - 1)
            let along = unit(path[min(rings - 1, k + 1)] - path[max(0, k - 1)])
            let transversePart = side - along * simd_dot(along, side)
            side = simd_length_squared(transversePart) > 1e-8 ? unit(transversePart) : transverse(along)
            let axis = simd_cross(along, side)
            let root = 0.39 + 0.61 * smooth(0, 0.13, t)
            let taper = 1 - 0.84 * smooth(0.67, 1, t)
            let start = xyz.count
            for j in 0..<sides {
                let a = 2 * Double.pi * Double(j) / Double(sides)
                let norm = side * cos(a) + axis * sin(a)
                point(path[k] + norm * (radius * root * taper), norm, Double(j) / Double(sides), t)
            }
            if k > 0 {
                let slot = t < (f.style.long ? 0.24 : 0.16) && dye < 7 ? max(0, dye - (f.style.long ? 3 : 1)) : dye
                for j in 0..<sides {
                    let l = start + j
                    let r = start + (j + 1) % sides
                    tri(l - sides, r - sides, r, slot)
                    tri(l - sides, r, l, slot)
                }
            }
        }
    }
    mutating func populate(_ locks: [Lock], _ style: Pattern, _ count: Int, _ segments: Int) throws {
        var rng = Dice()
        for i in 0..<count {
            let pick = Int((Double(i) + rng.draw()) * Double(locks.count) / Double(count))
            plant(Follicle(locks[pick], style, true, &rng), segments)
        }
        // Match Studio's existing vertex budget. One four-sided, fourteen-ring
        // fibre uses the residue. Assign the rest by original spline complexity.
        grow(Follicle(locks[0], style, false, &rng), 14, 4)
        let budget = (vertexBudget - xyz.count) / 3
        let others = locks.dropFirst()
        let total = others.reduce(0) { $0 + $1.line.count }
        var used = 0
        var weight = 0
        for lock in others {
            weight += lock.line.count
            let end = weight * budget / total
            guard end - used >= 2 else { throw stop("Guide too short for radial reconstruction.") }
            grow(Follicle(lock, style, false, &rng), end - used, 3)
            used = end
        }
        guard xyz.count == vertexBudget else { throw stop("Hair topology budget.") }
    }
    func mesh(_ id: MeshID) throws -> MeshHandle {
        let raw = try MeshHandle.buildFromRaw(
            id: id, positions: xyz, faceCornerCounts: Array(repeating: 3, count: slots.count),
            faceVertexIndices: indices, cornerUVs: indices.map { uv[Int($0)] },
            cornerNormals: indices.map { normals[Int($0)] }, faceMaterialSlots: slots
        ).get()
        print("Built", raw.mesh.vertexCount, raw.mesh.faceCount, raw.status, raw.diagnostics.prefix(1))
        guard raw.mesh.vertexCount == xyz.count, raw.mesh.faceCount == slots.count else {
            throw stop("Unexpected strand cleanup.")
        }
        return raw.mesh
    }
    func top(_ mesh: MeshHandle, _ slot: UInt32, _ style: Pattern, _ segments: Int) throws -> GroomResource {
        let index = try mesh.makeSurfaceIndex().get()
        let hits = try anchors.map { p -> SurfaceHit in
            guard let h = index.nearest(to: p), simd_distance(h.point, p) < 1e-7 else {
                throw stop("Unbound root.")
            }
            return h
        }
        let roots = try GroomResource.empty(on: mesh, children: 1, clump: 0.38, materialSlot: slot)
            .planting(
                on: mesh, hits: hits, length: 0.02, radius: style.long ? 0.000052 : 0.000062, segments: segments)
        return try roots.applyingSolvedGuides(guidePoints, on: mesh)
    }
}

func rebuild(_ scene: inout DocumentSnapshot, photos: URL?) throws {
    guard
        var obj = scene.objects.values.first(where: {
            $0.kind.meshData?.skinBinding?.vertexWeights.count == vertexBudget
        }),
        var hair = obj.kind.meshData, var bind = hair.skinBinding, let mesh = scene.meshes[hair.meshID],
        let rig = scene.skeletons[bind.skeletonID], scene.grooms[obj.id] == nil,
        hair.shapeKeys.isEmpty, hair.materialSlots.count >= 4,
        let actor = scene.objects.values.first(where: { $0.name == "Iona" }),
        StudioCranialDepth(in: scene, person: actor.id) != nil
    else { throw stop("Expected calibrated Iona hair.") }
    let long = mesh.vertices.contains { $0.position.y < 1.40 }
    let style = try Pattern(long: long, folder: photos)
    let locks = try combs(mesh)
    guard locks.allSatisfy({ hair.materialSlots.indices.contains($0.shade) }) else {
        throw stop("Unrecognized hair palette.")
    }
    // The fine layer stays editable with the ordinary native Groom tools.
    let segments = long ? 30 : 12
    let count = long ? 1420 : 2080
    let fibreSlot = UInt32(hair.materialSlots.count)
    guard let mid = hair.materialSlots[3], let colour = scene.materials[mid] else { throw stop("Missing pigment") }
    for (i, slot) in hair.materialSlots.enumerated() {
        guard let id = slot, var m = scene.materials[id] else { throw stop("Missing tone.") }
        let light = (long ? 0.96 : 1.46 - 0.65 * style.wave) * (i >= 7 ? 1.05 : 1)
        let tint = long ? V(1, 1.02, 1.04) : V(1, 0.96 + 0.14 * style.wave, 0.94 + 0.30 * style.wave)
        m.baseColorFactor = SIMD4(
            simd_min(
                V(m.baseColorFactor.x, m.baseColorFactor.y, m.baseColorFactor.z) * tint * light, V(repeating: 0.98)
            ), 1)
        m.baseColorTexture = nil
        m.metallicFactor = 0
        m.doubleSided = true
        m.roughnessFactor = long ? 0.44 : 0.525
        m.anisotropy = 0.32
        m.hairRoughness = long ? 0.25 : 0.315 + 0.18 * style.coil
        scene.materials[id] = m
    }
    let v = colour.baseColorFactor
    let tip = simd_min(
        V(v.x, v.y, v.z) * (long ? 0.82 : 1.5 - 0.58 * style.wave + style.salt * 1.45), V(repeating: 0.98))
    var mat = MaterialResource(
        name: "Air • fine strands", baseColorFactor: SIMD4(tip, 1), roughnessFactor: 0.54, doubleSided: true)
    mat.hairRoughness = 0.37
    scene.materials[mat.id] = mat
    hair.materialSlots.append(mat.id)
    var batch = Fibres()
    try batch.populate(locks, style, count, segments)
    print("Strands", locks.count, "undercoat", count, "guides", segments, "segments")
    fflush(stdout)
    let next = try batch.mesh(hair.meshID)
    let layer = try batch.top(next, fibreSlot, style, segments)
    scene.grooms[obj.id] = layer
    let bones = try HumanBones(rig)
    guard let h = rig.joints.firstIndex(where: { $0.id == bones.head }),
        let ch = rig.joints.firstIndex(where: { $0.id == bones.chest })
    else { throw stop("Missing hair attachment") }
    let rigid = VertexSkinInfluence(jointIndices: [UInt16(h), 0, 0, 0])
    let ids = next.vertices.map(\.id)
    bind.vertexWeights = Dictionary(
        uniqueKeysWithValues: ids.enumerated().map { i, id in
            let p = (batch.xyz[i] - o) * 1000
            let mix = Float(smooth(62, -125, p.y) * (0.674 + 0.085 * sin(p.z / 30)))
            if mix == 0 { return (id, rigid) }
            return (
                id,
                VertexSkinInfluence(jointIndices: [UInt16(h), UInt16(ch), 0, 0], weights: [1 - mix, mix, 0, 0])
            )
        })
    hair.skinBinding = bind
    guard let clip = scene.renderSettings.activeClipID, let take = scene.clips[clip],
        var animation = scene.propertyAnimation
    else { throw stop("Missing active clip.") }
    func animate(_ name: String, _ delta: [V], _ beats: [(Int, Double)]) {
        let key = ShapeKey(name: name, vertexDeltas: Dictionary(uniqueKeysWithValues: zip(ids, delta)))
        hair.shapeKeys.append(key)
        let keys = beats.map {
            Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: take.fps), value: .scalar($0.1))
        }
        let target = AnimatedPath(obj.id.rawValue, .shapeWeight, element: key.id.rawValue)
        animation.curves.append(PropertyCurve(clipID: clip, target: target, keys: keys))
    }
    animate(
        "Breeze", batch.lean,
        [
            (0, 0), (31, 0.11), (44, 0.86), (51, 0.93), (68, 0), (77, 0.06), (89, 0.68), (104, 0), (120, 0.26),
            (139, 0),
        ])
    animate(
        "Settle", batch.spring,
        [(0, 0), (25, 0.42), (39, 0), (55, 0), (67, 0.89), (79, 0.29), (88, 0), (111, 0.31), (132, 0)])
    scene.propertyAnimation = animation
    scene.meshes[next.meshID] = next
    obj.kind = .mesh(hair)
    obj.name = "01   Strand hair"
    scene.objects[obj.id] = obj
    guard StudioCranialDepth(in: scene, person: actor.id) != nil else { throw stop("Portrait controls lost.") }
    print("Layer", layer.segmentCount, "pieces", layer.guides.count * (1 + layer.children), "moving strands")
    fflush(stdout)
}

func run() throws {
    let args = CommandLine.arguments
    guard (3...4).contains(args.count) else { throw stop("filamentpass source.macpoly output.macpoly [reference-directory]") }
    let output = URL(fileURLWithPath: args[2])
    guard !FileManager.default.fileExists(atPath: output.path) else { throw stop("Choose an unused output path.") }
    let source = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
    var scene = source
    try rebuild(&scene, photos: args.count > 3 ? URL(fileURLWithPath: args[3]) : nil)
    guard let actor = scene.objects.values.first(where: { $0.name == "Iona" }),
        scene.objects[actor.id] == source.objects[actor.id], source.clips == scene.clips else {
        throw stop("Changed face or performance.")
    }
    try FileManager.default.createDirectory(
        at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    _ = try PackageWriter().write(snapshot: scene, to: output)
    let d = try PackageReader().read(at: output).snapshot
    guard d.semanticHash() == scene.semanticHash(), d.grooms == scene.grooms, d.clips == source.clips,
        StudioCranialDepth(in: d, person: actor.id) != nil
    else { throw stop("Reopen failed") }
    print("PASS saved and reopened", output.lastPathComponent, d.semanticHash())
}
do { try run() } catch {
    print("FAIL", error)
    exit(1)
}
