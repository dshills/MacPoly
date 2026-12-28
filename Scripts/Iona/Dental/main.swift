import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

// Local Iona study. Keep the face topology and source takes intact. The
// optional control receives the same jaw performance without the new meshes.
typealias V = SIMD3<Double>
typealias UV = SIMD2<Float>
let origin = V(0, 1.4792, 0)
func fail(_ s: String) -> PolyCoreError { .invalidOperation(s) }
func g(_ x: Double) -> Double { exp(-x * x) }
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}
func power(_ x: Double, _ p: Double) -> Double { copysign(pow(abs(x), p), x) }

// Dimensions in millimetres. Derive the crown scale, arch and variation
// from the fitted mouth instead of names, object UUIDs or per-file values.
struct Fit {
    let center: V, scale: Double, drop: Double, phase: Double
    let jaw: AnimatedPath
    init(_ id: ObjectID, _ body: MeshObjectData, _ mesh: MeshHandle) throws {
        guard let pad = body.faceControls.first(where: { $0.name == "Open Mouth" }),
            pad.links.count == 1, let link = pad.links.first, link.direction == .down,
            let key = body.shapeKeys.first(where: { $0.id == link.shapeKeyID && $0.name == "jawOpen" }),
            let delta = key.vertexDeltas[457], delta.y < -0.01
        else { throw fail("Missing Iona jaw.") }
        let vs = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        func fitted(_ i: UInt64) throws -> V {
            guard let v = vs[i] else { throw fail("Missing lip landmark.") }
            return (body.shapeKeys.reduce(v) { $0 + ($1.vertexDeltas[i] ?? .zero) * $1.weight } - origin) * 1000
        }
        let c = try (fitted(457) + fitted(463)) * 0.5
        let half = try fitted(448).x - c.x
        guard half > 18 && half < 31 else { throw fail("Unexpected mouth width.") }
        center = c
        scale = 0.52 + 0.48 * half / 25.6
        phase = half * 1.83 + c.z * 0.32 + c.y * 0.63
        drop = -delta.y * 1000
        jaw = AnimatedPath(id.rawValue, .faceControlY, element: pad.id)
    }
    func variation(_ i: Int) -> Double { sin(phase + Double(i) * 2.39996) }
    // Hinge about the posterior jaw, reducing travel near the root.
    func motion(_ p: V) -> V {
        let reach = min(1, max(0.18, (80 + p.z) / 80))
        return V(0, -drop * reach, 0.20 * p.y - 6.4 * reach)
    }
}

struct Surface {
    var points = [V](), uv = [UV](), indices = [UInt32](), slots = [UInt32]()
    mutating func add(_ point: V, _ tex: UV = UV(0.5, 0.5)) {
        points.append(point)
        uv.append(tex)
    }
    mutating func tri(_ a: Int, _ b: Int, _ c: Int, _ slot: Int, _ reverse: Bool) {
        indices.append(UInt32(a))
        indices.append(UInt32(reverse ? c : b))
        indices.append(UInt32(reverse ? b : c))
        slots.append(UInt32(slot))
    }
    // Each loop contributes a cross-section. Cap both ends without duplicated seams.
    mutating func loft(_ start: Int, _ n: Int, _ slot: Int, _ reverse: Bool) {
        let top = points.count - n
        for a in start..<top {
            let b = (a - start + 1) % n == 0 ? a + 1 - n : a + 1
            tri(a, a + n, b, slot, reverse)
            tri(b, a + n, b + n, slot, reverse)
        }
        for i in 1..<(n - 1) {
            tri(start, start + i, start + i + 1, slot, reverse)
            tri(top, top + i + 1, top + i, slot, reverse)
        }
    }
    func mesh(_ fit: Fit, id: MeshID = MeshID()) throws -> MeshHandle {
        let m = try MeshHandle.buildFromRaw(
            id: id, positions: points.map { origin + (fit.center + $0) / 1000 },
            faceCornerCounts: Array(repeating: 3, count: slots.count), faceVertexIndices: indices,
            cornerUVs: indices.map { uv[Int($0)] }, faceMaterialSlots: slots
        ).get().mesh
        guard m.vertexCount == points.count else { throw fail("Changed dental topology.") }
        return try m.setFaceAttributes(faceIDs: m.faces.map(\.id), smooth: true).get().mesh
    }
}

// Upper centrals have a flattish worn edge with rounder distal corners.
// Laterals are shorter and canines come to a soft cusp. The lingual face
// recedes toward the narrower neck. Keep a single continuous arch per row.
func teeth(_ fit: Fit, upper: Bool) -> Surface {
    var s = Surface()
    let widths = upper ? [8.35, 6.47, 7.06, 6.5, 6.0, 7.0] : [5.40, 5.95, 6.35, 6.65, 6.6, 7.5]
    let level = upper ? [-1.86, -0.93, -1.10, -0.40, -0.25, -0.1] : [-0.67, -0.79, -0.91, -1.28, -1.45, -1.69]
    let direction = upper ? 1.0 : -1.0
    let n = 36
    let profile: [(Double, Double, Double)] = [
        (0, 0.53, 0.18), (0.065, 0.73, 0.31), (0.24, 0.87, 0.52), (0.64, 0.964, 0.72), (1.32, 0.997, 0.88),
        (2.3, 1, 0.968), (3.5, 1, 1), (5.0, 0.974, 1.01), (6.8, 0.926, 0.972), (8.7, 0.848, 0.88),
        (10.6, 0.70, 0.72),
    ]
    for side in [-1.0, 1.0] {
        var offset = 0.0
        for (j, span) in widths.enumerated() {
            let first = s.points.count
            let code = j + (side > 0 ? 9 : 0) + (upper ? 0 : 20)
            let width = span * (1 + 0.023 * fit.variation(code))
            let thickness = (upper ? 1.89 : 1.52) + (j >= 2 ? 0.65 : 0)
            let skew = fit.variation(code + 13)
            let rotation = 0.073 * fit.variation(code + 2)
            let edge = level[j] + (j == 0 ? 0.11 : 0.23) * skew
            for (h, wide, deep) in profile {
                for k in 0..<n {
                    let a = 2 * Double.pi * Double(k) / Double(n)
                    let u = power(cos(a), j == 0 ? 0.47 : 0.55)
                    let v = power(sin(a), 0.58)
                    let t = offset + 0.5 * width * (1 + wide * u) + 0.13 * skew * h / 10
                    let curvature = upper ? 0.040 : 0.047
                    let bend = curvature * t
                    let shell = 1 / curvature
                    let z0 = (upper ? -6.6 : -10.48) - shell
                    let radius = thickness * (deep * v - 1) + rotation * u * span / 2
                    let bulge = 0.32 * g((h - 4.7) / 2.9) - 0.26 * ease(5, 10, h)
                    let r = shell + radius + bulge + 0.19 * fit.variation(code + 6)
                    let x = side * sin(bend) * r * fit.scale
                    let z = z0 + cos(bend) * r
                    let cusp = (j == 2 ? 0.93 : (j > 2 ? 0.66 : (j == 1 ? 0.52 : 0.25)))
                    let wear = 0.049 * sin(u * 8.5 + skew) * g(h / 0.6)
                    let curve = cusp * pow(abs(u), j == 2 ? 1.32 : 2.6) + 0.14 * u + wear
                    let y = edge + direction * (h * (upper ? 1 : 0.87) + curve) + 0.15 * skew * u
                    s.add(V(x, y, z), UV(Float(0.5 + u * 0.488), Float(h / 11)))
                }
            }
            s.loft(first, n, j + (side > 0 ? 6 : 0), side * direction < 0)
            offset += width
        }
    }
    // Scalloped gingival ridge just behind the cervical ends.
    let start = s.points.count
    let around = 20
    let radius = upper ? 25.0 : 1 / 0.047
    for i in 0...144 {
        let t = (Double(i) / 72 - 1) * 40.0
        let angle = t / radius
        let scallop = 0.5 * cos(2 * Double.pi * abs(t) / widths[0])
        for k in 0..<around {
            let a = 2 * Double.pi * Double(k) / Double(around)
            let y = direction * (8.7 + scallop + 4.6 * sin(a))
            let r = radius - 2.35 + 2.55 * cos(a)
            s.add(V(sin(angle) * r * fit.scale, y, cos(angle) * r - radius - (upper ? 6.6 : 10.48)))
        }
    }
    s.loft(start, around, 12, !upper)
    return s
}

// Broad dorsal surface with a median groove, narrowing at the tip.
// Cross sections run from the tip toward the throat along -Z.
func tongue(_ fit: Fit) -> Surface {
    var s = Surface()
    let n = 64
    for i in 0...44 {
        let f = Double(i) / 44
        let t = 0.001 + 0.998 * (0.5 - 0.5 * cos(f * Double.pi))
        let arc = sqrt(4 * t * (1 - t))
        let w = (15.0 + 2.5 * t) * pow(arc, 0.83) * fit.scale
        for j in 0..<n {
            let a = 2 * Double.pi * Double(j) / Double(n)
            let u = cos(a)
            let v = sin(a)
            let x = w * u
            let cleft = 0.61 * g(x / 1.32) * ease(0.04, 0.32, t) * ease(0.90, 0.45, t)
            let lobe = 0.28 * g((abs(x) - 4.6) / 3.3)
            let top = 0.32 * sin(t * 3.8) + lobe - cleft + 0.040 * sin(x * 4.8 + 0.5 * sin(t * 170)) * sin(t * 104)
            let y = -7.9 + arc * (3.38 * v + max(0, v) * top) - 0.72 * g((t - 0.82) / 0.22)
            s.add(V(x, y, -15.3 - 29 * t), UV(Float(x / 38 + 0.5), Float(t)))
        }
    }
    // A positive sweep around XY, with the loft moving toward -Z.
    s.loft(0, n, 0, false)
    return s
}

func enamelMap(_ scene: inout DocumentSnapshot) throws -> ImageID {
    let n = 256
    var bytes = [UInt8](repeating: 255, count: 4 * n * n)
    for j in 0..<n {
        let f = Double(j) / Double(n - 1)
        for i in 0..<n {
            let u = 2 * Double(i) / Double(n - 1) - 1
            let edge = g((f - 0.035) / 0.085)
            let neck = ease(0.2, 1, f)
            let flutes = sin(9.6 * u + 0.52 * sin(f * 4)) * 2.4 + sin(19 * u + 1.4) * 0.94
            let base = V(248, 245, 242) - V(22, 28, 42) * neck - V(24, 15, 7) * edge
            let stain = V(repeating: flutes - 9.5 * pow(abs(u), 3.2))
            for k in 0...2 { bytes[4 * (i + j * n) + k] = UInt8(clamping: Int((base[k] + stain[k]).rounded())) }
        }
    }
    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: n, height: n, isSRGB: true).get()
    let img = ImageResource(name: "Enamel • edge and neck", format: .png, width: n, height: n, encodedBytes: png)
    scene.images[img.id] = img
    return img.id
}

func animate(_ scene: inout DocumentSnapshot, _ fit: Fit) throws -> ClipID {
    guard let source = scene.clips.values.first(where: { $0.name == "Iona Smile" }),
        var a = scene.propertyAnimation,
        a.curves.contains(where: { $0.clipID == source.id && $0.target == fit.jaw })
    else { throw fail("Expected the smile pass.") }
    func copy(_ k: Keyframe) -> Keyframe {
        Keyframe(
            tick: k.tick, value: k.value, interpolation: k.interpolation, inTangent: k.inTangent,
            outTangent: k.outTangent)
    }
    let tracks = source.tracks.map {
        AnimationTrack(target: $0.target, keyframes: $0.keyframes.map(copy), extrapolation: $0.extrapolation)
    }
    let laugh = AnimationClip(
        name: "Iona Laugh", fps: source.fps, startFrame: source.startFrame, endFrame: source.endFrame,
        terminalKeyFrame: source.terminalKeyFrame, tracks: tracks)
    for c in a.curves where c.clipID == source.id {
        var keys = c.keys.map(copy)
        if c.target == fit.jaw {
            let beats: [(Int, Double)] = [
                (0, 0), (36, 0), (46, -0.025), (51, -0.09), (55, -0.22), (60, -0.46), (64, -0.57), (67, -0.56),
                (70, -0.49), (75, -0.24), (79, -0.16), (83, -0.20), (89, -0.07), (95, 0), (144, 0),
            ]
            keys = beats.map {
                Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: source.fps), value: .scalar($0.1))
            }
        }
        a.curves.append(
            PropertyCurve(clipID: laugh.id, target: c.target, keys: keys, extrapolation: c.extrapolation))
    }
    scene.clips[laugh.id] = laugh
    scene.propertyAnimation = a
    scene.renderSettings.activeClipID = laugh.id
    return laugh.id
}

func attach(
    _ scene: inout DocumentSnapshot, _ fit: Fit, _ source: MeshObjectData, _ clip: ClipID,
    _ kind: String, _ shape: Surface, _ map: ImageID, replacing: SceneObject? = nil
) throws {
    guard let old = source.skinBinding, let weight = old.vertexWeights[463] else {
        throw fail("Missing skull influence.")
    }
    let upper = kind == "Upper teeth"
    let soft = kind == "Tongue"
    let mesh = try shape.mesh(fit, id: replacing?.kind.meshData?.meshID ?? MeshID())
    let ids = mesh.vertices.map(\.id)
    var materials = [MaterialID?]()
    let prior = replacing?.kind.meshData?.materialSlots.first ?? nil
    for k in 0..<(soft ? 1 : 12) {
        let j = k % 6
        let label = ["Central", "Lateral", "Canine", "First premolar", "Second premolar", "Molar"][j]
        let mID = (k == 0 ? prior : nil) ?? MaterialID()
        let tooth = kind + " • " + label + (k < 6 ? ".R" : ".L")
        let shade = 1.0 + 0.038 * fit.variation(k + 5) - 0.045 * Double(min(4, j)) - (upper ? 0 : 0.10)
        let warmth = 0.017 * fit.variation(1) + (j == 2 ? 0.045 : 0)
        let enamel = SIMD4<Double>(0.79 * shade, (0.704 - warmth) * shade, (0.586 - 1.25 * warmth) * shade, 1)
        let texture = TextureBinding(
            imageID: map, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: mesh.activeUVLayerID)
        let m = MaterialResource(
            id: mID, name: soft ? "Tongue • rose" : tooth,
            baseColorFactor: soft ? [0.42, 0.098, 0.107, 1] : enamel, metallicFactor: 0,
            roughnessFactor: soft ? 0.46 : 0.32 + 0.03 * fit.variation(k),
            baseColorTexture: soft ? nil : texture, clearcoatFactor: soft ? 0.24 : 0.16,
            clearcoatRoughness: soft ? 0.29 : 0.22, ior: soft ? 1.36 : 1.59,
            subsurfaceFactor: soft ? 0.18 : 0.075, subsurfaceColor: soft ? [0.77, 0.23, 0.21] : [0.92, 0.78, 0.6])
        scene.materials[m.id] = m
        materials.append(m.id)
    }
    if !soft {
        let gum = MaterialResource(
            name: kind + " • gingiva", baseColorFactor: [0.345, 0.060, 0.056, 1], roughnessFactor: 0.42,
            clearcoatFactor: 0.13, subsurfaceFactor: 0.17)
        scene.materials[gum.id] = gum
        materials.append(gum.id)
    }
    let weights = Dictionary(uniqueKeysWithValues: ids.map { ($0, weight) })
    let binding = MeshSkinBinding(
        skeletonID: old.skeletonID, vertexWeights: weights, useDualQuaternion: old.useDualQuaternion)
    var body = MeshObjectData(meshID: mesh.meshID, materialSlots: materials, skinBinding: binding)
    var object = replacing ?? SceneObject(name: kind, collectionID: scene.rootCollectionID, kind: .mesh(body))
    func morph(_ name: String, _ delta: (V) -> V) -> ShapeKey {
        let entries = zip(ids, shape.points).map { ($0.0, delta($0.1) * 0.001) }
        return ShapeKey(name: name, vertexDeltas: Dictionary(uniqueKeysWithValues: entries))
    }
    if !upper {
        let follow = morph("Jaw follow") { p in fit.motion(p) * (soft ? 0.59 : 1) }
        body.shapeKeys.append(follow)
        let path = AnimatedPath(object.id.rawValue, .shapeWeight, element: follow.id.rawValue)
        scene.propertyAnimation!.drivers.append(
            PropertyDriver(target: path, expression: "clamp(-opening,0,1)", variables: ["opening": fit.jaw]))
        if soft {
            let lift = morph("Tongue lift") { p in V(0, 4.3, 0.95) * ease(-42, -18, p.z) * g(p.x / 15) }
            let advance = morph("Tongue forward") { p in V(0, 0.9, 4.0) * ease(-39, -16, p.z) }
            body.shapeKeys += [lift, advance]
            let beats: [(Int, Double)] = [
                (0, 0), (44, 0), (55, 0.12), (62, 0.50), (66, 0.58), (74, 0.19), (82, 0.36), (91, 0), (144, 0),
            ]
            let keys = beats.map {
                Keyframe(
                    tick: TimeClock.frameToTicks(frame: $0.0, fps: scene.clips[clip]!.fps), value: .scalar($0.1))
            }
            scene.propertyAnimation!.curves.append(
                PropertyCurve(
                    clipID: clip,
                    target: AnimatedPath(object.id.rawValue, .shapeWeight, element: lift.id.rawValue), keys: keys))
        }
    }
    object.kind = .mesh(body)
    scene.meshes[mesh.meshID] = mesh
    scene.objects[object.id] = object
    if replacing == nil {
        scene.objectOrder.append(object.id)
        scene.collections[scene.rootCollectionID]!.objectIDs.append(object.id)
    }
}

// Retain the old silhouette. Ease the hidden loops back from the contact
// line, keeping the central pocket behind the tongue as the jaw drops.
func recess(_ data: inout MeshObjectData, _ mesh: MeshHandle) throws {
    let cs = mesh.corners
    let vs = mesh.vertices
    guard let open = data.shapeKeys.first(where: { $0.name == "jawOpen" }) else { throw fail("Missing jaw key.") }
    var internalIDs = Set<UInt64>()
    var lipIDs = Set<UInt64>()
    var otherIDs = Set<UInt64>()
    for f in mesh.faces {
        for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
            let v = cs[j].vertexID
            if f.materialSlot == 11 {
                internalIDs.insert(v)
            } else if f.materialSlot == 6 {
                lipIDs.insert(v)
            } else {
                otherIDs.insert(v)
            }
        }
    }
    var offsets = [UInt64: V]()
    for v in vs where (internalIDs.contains(v.id) || lipIDs.contains(v.id)) && !otherIDs.contains(v.id) {
        let p = (V(pgVec3d: v.position) - origin) * 1000
        let a = abs(p.x - 0.36)
        let depth = 93.0 - 0.016 * a * a - p.z
        let t = ease(0, 8, depth) * ease(25, 12, a)
        if t <= 0 { continue }
        let down = min(1, max(0, -(open.vertexDeltas[v.id]?.y ?? 0) * 1000 / 16))
        let h = (1 - 2 * down) * t * 13
        let back = ease(10, 14.3, depth) * ease(24, 10, a)
        let z = -3 * t - 35 * back
        offsets[v.id] = V((p.x - 0.36) * back * 0.7, h, z) / 1000
    }
    guard !offsets.isEmpty else { throw fail("No interior lip loops.") }
    data.shapeKeys.append(ShapeKey(name: "Oral cavity", weight: 1, vertexDeltas: offsets))
}

func run() throws {
    let args = CommandLine.arguments
    guard args.count >= 3, args.dropFirst(3).allSatisfy({ ["--save", "--pair", "--probe"].contains($0) }),
        !args.contains("--pair") || args.contains("--save")
    else {
        throw fail("Use dentalpass source.macpoly output/after/person [--probe] [--save [--pair]]")
    }
    let root = URL(fileURLWithPath: args[2])
    let before = root.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("before").appendingPathComponent(root.lastPathComponent)
    if args.contains("--pair") && root.deletingLastPathComponent().lastPathComponent != "after" {
        throw fail("Use output/after/person for paired studies.")
    }
    if args.contains("--save") {
        for dir in (args.contains("--pair") ? [root, before] : [root]) {
            let project = dir.appendingPathComponent(dir.lastPathComponent + ".macpoly")
            if FileManager.default.fileExists(atPath: project.path) {
                throw fail("Choose a fresh destination. An existing project was found at " + project.path)
            }
        }
    }
    let source = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
    guard var actor = source.objects.values.first(where: { $0.name == "Iona" }), var data = actor.kind.meshData,
        let mesh = source.meshes[data.meshID], mesh.vertexCount == 59808,
        let arch = source.objects.values.first(where: { $0.name == "Upper teeth" }),
        arch.kind.meshData?.materialSlots.count == 1,
        !source.objects.values.contains(where: { $0.name == "Lower teeth" || $0.name == "Tongue" })
    else { throw fail("Expected an original Iona Smile study.") }
    let fit = try Fit(actor.id, data, mesh)
    var control = source
    let clip = try animate(&control, fit)
    var scene = control
    try recess(&data, mesh)
    actor.kind = .mesh(data)
    scene.objects[actor.id] = actor
    let map = try enamelMap(&scene)
    try attach(&scene, fit, data, clip, "Upper teeth", teeth(fit, upper: true), map, replacing: arch)
    try attach(&scene, fit, data, clip, "Lower teeth", teeth(fit, upper: false), map)
    try attach(&scene, fit, data, clip, "Tongue", tongue(fit), map)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    print("Fitted", fit)
    for item in scene.objects.values where ["Upper teeth", "Lower teeth", "Tongue"].contains(item.name) {
        let m = scene.meshes[item.kind.meshData!.meshID]!
        print(item.name, m.vertexCount, m.faceCount, "inside out", m.insideOutParts.count)
        if !m.insideOutParts.isEmpty { throw fail("Check \(item.name) winding.") }
    }
    fflush(stdout)
    if args.contains("--probe") {
        guard let gpu = MTLCreateSystemDefaultDevice(),
            let camera = scene.objects.values.first(where: { $0.name == "04   Eyes" }),
            let smile = source.clips.values.first(where: { $0.name == "Iona Smile" })
        else { throw fail("Probe needs Metal and the smile camera and clip.") }
        let evaluator = SceneEvaluator()
        let tracer = try MetalPathTracer(device: gpu)
        for f in [65, 70, 48] {
            var d = scene
            if f == 70 { d.renderSettings.activeClipID = smile.id }
            d.renderSettings.activeCameraID = camera.id
            let packet = evaluator.evaluate(snapshot: d, frame: f, quality: .full, aspectRatio: 1)
            print("diagnostics", packet.diagnostics.map(\.code))
            fflush(stdout)
            precondition(!packet.hasBlockingErrors)
            let film = try tracer.renderFrame(
                packet: packet, width: 816, height: 816,
                settings: .init(samplesPerPixel: 20, maxBounces: 3, enableDenoiser: true))
            try film.pngData.write(to: root.appendingPathComponent("probe-\(f).png"))
            print("Frame", f)
            fflush(stdout)
        }
    }
    if args.contains("--save") {
        func save(_ s: DocumentSnapshot, _ folder: URL) throws {
            let u = folder.appendingPathComponent(folder.lastPathComponent + ".macpoly")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = try PackageWriter().write(snapshot: s, to: u)
            let saved = try PackageReader().read(at: u).snapshot
            guard saved.semanticHash() == s.semanticHash(), saved.clips == s.clips,
                saved.propertyAnimation == s.propertyAnimation,
                source.clips.allSatisfy({ saved.clips[$0.key] == $0.value })
            else { throw fail("Mismatch after reopen.") }
            print("PASS reopened", u.path)
            fflush(stdout)
        }
        try save(scene, root)
        if args.contains("--pair") { try save(control, before) }
    }
}
do { try run() } catch {
    FileHandle.standardError.write(Data("dentalpass: \(error)\n".utf8))
    exit(EXIT_FAILURE)
}
