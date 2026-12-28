import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

typealias V = SIMD3<Double>
let origin = V(0, 1.4792, 0)
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = min(1, max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}
func g(_ t: Double) -> Double { exp(-t * t) }
func fail(_ message: String) -> PolyCoreError { .invalidOperation(message) }

// A separate performance. Both render branches share exactly these curves.
func take(_ scene: inout DocumentSnapshot, _ id: ObjectID) throws {
    guard let clip = scene.clips.values.first(where: { $0.name == "Iona Idle" }),
        let face = scene.objects[id]?.kind.meshData, var props = scene.propertyAnimation
    else { throw fail("Expected the fitted Iona performance.") }
    func fresh(_ k: Keyframe) -> Keyframe {
        Keyframe(
            tick: k.tick, value: k.value, interpolation: k.interpolation, inTangent: k.inTangent,
            outTangent: k.outTangent)
    }
    let tracks = clip.tracks.map {
        AnimationTrack(target: $0.target, keyframes: $0.keyframes.map(fresh), extrapolation: $0.extrapolation)
    }
    let smile = AnimationClip(
        name: "Iona Smile", fps: clip.fps, startFrame: clip.startFrame, endFrame: clip.endFrame,
        terminalKeyFrame: clip.terminalKeyFrame, tracks: tracks)
    let names = Dictionary(uniqueKeysWithValues: face.faceControls.map { ($0.name, $0.id) })
    guard let squint = names["Squint"], let lips = names["Smile"], let jaw = names["Open Mouth"]
    else { throw fail("Missing expression controls.") }
    for c in props.curves
    where c.clipID == clip.id && c.target.element.map({ ![squint, lips, jaw].contains($0) }) ?? true {
        props.curves.append(
            PropertyCurve(
                clipID: smile.id, target: c.target, keys: c.keys.map(fresh), extrapolation: c.extrapolation))
    }
    func curve(_ control: UUID, _ axis: AnimatedChannel, _ knots: [(Int, Double)]) {
        let keys = knots.map { f, v in
            Keyframe(
                tick: TimeClock.frameToTicks(frame: f, fps: clip.fps), value: .scalar(v), interpolation: .linear)
        }
        let path = AnimatedPath(id.rawValue, axis, element: control)
        props.curves.append(PropertyCurve(clipID: smile.id, target: path, keys: keys))
    }
    curve(
        lips, .faceControlY,
        [
            (0, 0), (23, 0), (30, 0.025), (37, 0.13), (44, 0.36), (49, 0.43), (53, 0.46), (58, 0.58), (64, 0.83),
            (69, 0.91), (74, 0.90), (78, 0.86), (86, 0.59), (91, 0.41), (99, 0.18), (108, 0.085), (128, 0),
            (144, 0),
        ])
    curve(
        lips, .faceControlX,
        [(0, 0), (28, 0), (39, 0.068), (52, 0.035), (62, -0.012), (72, 0.033), (88, 0.064), (110, 0), (144, 0)])
    // Open Mouth is a downward drag on the native pad. Preserve the first
    // closed smile before parting the lips and settling the jaw back first.
    guard let jawPad = face.faceControls.first(where: { $0.id == jaw }),
        jawPad.links.count == 1, let link = jawPad.links.first, link.direction.isVertical,
        face.shapeKeys.first(where: { $0.id == link.shapeKeyID })?.name == "jawOpen"
    else { throw fail("Unknown jaw control.") }
    let opening: [(Int, Double)] = [
        (0, 0), (50, 0), (56, 0.013), (65, 0.071), (71, 0.095), (76, 0.079), (83, 0.035), (92, 0), (144, 0),
    ]
    curve(jaw, .faceControlY, opening.map { ($0.0, link.direction == .down && $0.1 > 0 ? -$0.1 : $0.1) })
    curve(
        squint, .faceControlY,
        [
            (0, 0), (42, 0), (51, 0.061), (56, 0.065), (68, 0.142), (75, 0.155), (86, 0.108), (102, 0.02),
            (114, 0), (144, 0),
        ])
    scene.clips[smile.id] = smile
    scene.propertyAnimation = props
    scene.renderSettings.activeClipID = smile.id
    scene.renderSettings.activeCameraID = scene.objects.values.first { $0.name == "01   Face" }?.id
}

// A curved upper arcade, anchored to the same skull as the upper vermilion.
// The cutting edges sit behind the existing inner lip loops. Measurements in mm.
func enamel(_ scene: inout DocumentSnapshot, _ data: MeshObjectData, _ center: V, _ width: Double) throws {
    guard let skin = data.skinBinding, let head = skin.vertexWeights[463] else {
        throw fail("Missing lip attachment")
    }
    var points = [V]()
    var indices = [UInt32]()
    let spans = [8.45, 6.56, 6.7, 6.2]
    let n = 24
    func rounded(_ t: Double) -> Double { copysign(pow(abs(t), 0.55), t) }
    for side in [-1.0, 1.0] {
        var offset = 0.0
        for (j, span) in spans.enumerated() {
            let start = UInt32(points.count)
            let rings: [(Double, Double)] = [
                (0, 0.72), (0.18, 0.85), (0.67, 0.965), (1.8, 0.998), (4.3, 1), (7.8, 0.95), (10.4, 0.73),
            ]
            for (h, scale) in rings {
                for k in 0..<n {
                    let a = 2 * Double.pi * Double(k) / Double(n)
                    let u = rounded(cos(a))
                    let v = rounded(sin(a))
                    let s = offset + span * 0.5 + (span * 0.5 + 0.008) * scale * u
                    let x = side * s * width
                    let z = -7.6 - 0.024 * s * s + 2.23 * (scale * v - 1) + 0.45 * g((h - 4.0) / 3.6)
                    let y =
                        -1.38 + [0, 0.58, 0.32, 0.72][j] + 0.10 * side + h + 0.35 * u * u + 0.12 * u + 0.08 * side
                        * u
                    points.append(origin + (center + V(x, y, z)) * 0.001)
                }
            }
            func tri(_ a: Int, _ b: Int, _ c: Int) {
                indices.append(contentsOf: (side > 0 ? [a, b, c] : [a, c, b]).map { start + UInt32($0) })
            }
            for r in 1..<rings.count {
                for i in 0..<n {
                    let a = (r - 1) * n + i
                    let b = (r - 1) * n + (i + 1) % n
                    tri(a, a + n, b)
                    tri(b, a + n, b + n)
                }
            }
            let top = (rings.count - 1) * n
            for k in 1..<(n - 1) {
                tri(0, k, k + 1)
                tri(top, top + k + 1, top + k)
            }
            offset += span
        }
    }
    let mesh = try MeshHandle.buildFromRaw(
        positions: points, faceCornerCounts: Array(repeating: 3, count: indices.count / 3),
        faceVertexIndices: indices, faceMaterialSlots: Array(repeating: 0, count: indices.count / 3)
    ).get().mesh
    let mat = MaterialResource(
        name: "Enamel • pearl", baseColorFactor: [0.775, 0.693, 0.583, 1], metallicFactor: 0, roughnessFactor: 0.32
    )
    scene.materials[mat.id] = mat
    let weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, head) })
    let binding = MeshSkinBinding(
        skeletonID: skin.skeletonID, vertexWeights: weights, useDualQuaternion: skin.useDualQuaternion)
    let arch = MeshObjectData(meshID: mesh.meshID, materialSlots: [mat.id], skinBinding: binding)
    let o = SceneObject(name: "Upper teeth", collectionID: scene.rootCollectionID, kind: .mesh(arch))
    scene.meshes[mesh.meshID] = mesh
    scene.objects[o.id] = o
    scene.objectOrder.append(o.id)
    scene.collections[scene.rootCollectionID]!.objectIDs.append(o.id)
}

func sculpt(_ scene: inout DocumentSnapshot, _ id: ObjectID) throws {
    guard var actor = scene.objects[id], var data = actor.kind.meshData,
        let mesh = scene.meshes[data.meshID], mesh.vertexCount == 59808,
        let jaw = data.shapeKeys.first(where: { $0.name == "jawOpen" }),
        let lip = data.materialSlots[6], var mat = scene.materials[lip]
    else { throw fail("Expected the fitted eye and lip topology.") }
    let vs = mesh.vertices
    let rest = Dictionary(uniqueKeysWithValues: vs.map { ($0.id, (V(pgVec3d: $0.position) - origin) * 1000) })
    func fitted(_ i: UInt64) -> V {
        data.shapeKeys.reduce(rest[i]!) { $0 + ($1.vertexDeltas[i] ?? .zero) * ($1.weight * 1000) }
    }
    guard [448, 457, 463].allSatisfy({ rest[$0] != nil }),
        !data.shapeKeys.contains(where: { $0.name == "Lip roll" })
    else { throw fail("Expected an unmodified mouth.") }
    let center = (fitted(457) + fitted(463)) / 2
    let width = abs(fitted(448).x - center.x) / 25.6
    print("Upper arch", center, width)
    try enamel(&scene, data, center, width)
    var restDetail = [UInt64: V]()
    for i in data.shapeKeys.indices where data.shapeKeys[i].name.hasPrefix("mouthSmile") {
        var k = data.shapeKeys[i]
        let side = k.name.hasSuffix("Left") ? 1.0 : -1.0
        for v in vs {
            let p = rest[v.id]!
            let a = abs(p.x - 0.36)
            let h = p.y - 52
            if a > 70 || p.z < 48 || p.y < 15 || p.y > 110 { continue }
            let face = ease(48, 76, p.z)
            let half = ease(-11, 11, side * (p.x - 0.36))
            let old = (k.vertexDeltas[v.id] ?? .zero) * 1000
            let upper = ease(-13, -3, (jaw.vertexDeltas[v.id]?.y ?? 0) * 1000)
            let edge = ease(24, 6, abs(h))
            let corner = g((a - 25) / 9) * g(h / 10)
            let mid = ease(25, 8, a) * edge
            let stretch = ease(0, 20, a) * ease(40, 25, a) * edge
            let sign = p.x > 0.36 ? 1.0 : -1.0
            // Raise the central upper lip, shorten the lower lip roll and
            // pull the corners back toward the cheek, around the dental arch.
            let cupid = g((a - 6) / 5)
            let rise = (upper * (2.63 + 0.32 * cupid + 0.36 * g(a / 4)) - (1 - upper) * 0.67) * mid
            let sweep = V(
                sign * (0.86 * stretch + 0.47 * corner), rise + 1.4 * corner + 0.65 * stretch * ease(10, 18, a),
                -0.78 * mid - 1.1 * stretch - 0.75 * corner)
            // Displace the cheek pad superiorly and outwards. Keep the
            // nasolabial crease continuous with the moving commissure.
            let pad = g((a - 36) / 16) * g((h - 21) / 17)
            let crease = g((a - 27 + 0.37 * h) / 3.3) * g((h - 10) / 13)
            let tuck = g((a - 30) / 4.6) * g((h - 0.5) / 5.2)
            let cheek = V(
                side * (0.64 * pad + 0.27 * crease), 1.81 * pad + 0.2 * crease,
                1.74 * pad - 0.32 * crease - 0.58 * tuck)
            let extra = (sweep + cheek) * half * face * ease(110, 96, p.y) * ease(15, 31, p.y)
            // Spread compression up toward the canine fossa instead of
            // pushing a shelf of skin against the nostril.
            let transition = g((a - 22) / 12) * g((h - 11) / 6)
            let delta = old + extra + V(0, -0.80, -0.17) * transition * face * half
            if simd_length(delta) > 0.002 { k.vertexDeltas[v.id] = delta / 1000 }
            if side > 0 {
                let bow = g((a - 5.45) / 3.9)
                let roll = g((h - 3.0) / 2.8) * (0.30 + 0.49 * bow) + 0.57 * g((h + 5.6) / 3.6)
                let seam = g(h / 1.65)
                let detail =
                    V(0, (0.25 * bow - 0.14) * g((h - 5) / 3.3), roll - 0.36 * seam) * ease(26, 11, a)
                    * ease(82, 92, p.z)
                if simd_length(detail) > 0.003 { restDetail[v.id] = detail / 1000 }
            }
        }
        data.shapeKeys[i] = k
    }
    data.shapeKeys.append(ShapeKey(name: "Lip roll", weight: 1, vertexDeltas: restDetail))
    try finish(&scene, &mat)
    mat.normalScale = 0.86
    mat.roughnessFactor = 0.41
    mat.clearcoatFactor = 0.095
    mat.clearcoatRoughness = 0.34
    scene.materials[lip] = mat
    actor.kind = .mesh(data)
    scene.objects[id] = actor
}

let args = CommandLine.arguments
guard args.count >= 3 else { throw fail("Usage: smilestudy source.macpoly output [--save] [--probe] [--before]") }
let source = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
let dir = URL(fileURLWithPath: args[2])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let body = source.objects.values.first { $0.name == "Iona" }!.id
var scene = source
try take(&scene, body)
if args.contains("--pair") {
    let controls = dir.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("control")
        .appendingPathComponent(dir.lastPathComponent)
    try FileManager.default.createDirectory(at: controls, withIntermediateDirectories: true)
    let u = controls.appendingPathComponent(controls.lastPathComponent + ".macpoly")
    _ = try PackageWriter().write(snapshot: scene, to: u)
    let control = try PackageReader().read(at: u).snapshot
    precondition(control.semanticHash() == scene.semanticHash() && control.clips == scene.clips)
    print("PASS matching control", u.path)
}
if !args.contains("--before") { try sculpt(&scene, body) }
if args.contains("--probe") {
    let evaluator = SceneEvaluator()
    let tracer = try MetalPathTracer(device: MTLCreateSystemDefaultDevice()!)
    for frame in [70, 49, 21] {
        var d = scene
        d.renderSettings.activeCameraID = d.objects.values.first { $0.name == "04   Eyes" }!.id
        let packet = evaluator.evaluate(snapshot: d, frame: frame, quality: .full, aspectRatio: 1)
        precondition(!packet.hasBlockingErrors)
        let film = try tracer.renderFrame(
            packet: packet, width: 720, height: 720,
            settings: .init(samplesPerPixel: 24, maxBounces: 4, enableDenoiser: true))
        try film.pngData.write(to: dir.appendingPathComponent("probe-\(frame).png"))
        print("Probe", frame, packet.diagnostics.map(\.code))
        fflush(stdout)
    }
}
if args.contains("--save") {
    let url = dir.appendingPathComponent(dir.lastPathComponent + ".macpoly")
    _ = try PackageWriter().write(snapshot: scene, to: url)
    let saved = try PackageReader().read(at: url).snapshot
    precondition(saved.semanticHash() == scene.semanticHash() && saved.clips == scene.clips)
    for obj in source.objects.values {
        precondition(saved.objects[obj.id]?.kind.meshData?.skinBinding == obj.kind.meshData?.skinBinding)
    }
    precondition(
        saved.clips[source.renderSettings.activeClipID!] == source.clips[source.renderSettings.activeClipID!])
    print("PASS reopened", url.path)
}

// Work in the shared Iona mouth atlas. Remove high-contrast baked glints
// on the lower lip and let a curved micro-normal field catch the moving light.
func finish(_ scene: inout DocumentSnapshot, _ mat: inout MaterialResource) throws {
    guard let key = mat.baseColorTexture?.imageID, let img = scene.images[key],
        let raw = ColorService.decodeRGBA8(data: img.encodedBytes, isSRGB: true), raw.width == 2048,
        raw.height == 2048
    else { throw fail("Expected the Iona complexion map.") }
    let n = raw.width
    var color = raw.bytes
    var relief = [UInt8](repeating: 255, count: n * n * 4)
    for k in stride(from: 0, to: relief.count, by: 4) {
        relief[k] = 128
        relief[k + 1] = 128
    }
    for j in 1360..<1690 {
        let y = (Double(j) + 0.5) * 800 / Double(n) + 96
        for i in 753..<1295 {
            let x = (Double(i) + 0.5) * 800 / Double(n) - 400
            let a = abs(x) / 92
            let h = y - 681 + x * 0.024 + 1.9 * g((a - 0.42) / 0.23)
            let bottom = 47 * (1 - pow(min(1, a), 2.5))
            let top = -27 - 5 * g((a - 0.24) / 0.17) + 29 * a * a
            let mask = ease(1.04, 0.84, a) * ease(top - 4, top + 6, h) * ease(bottom + 4, bottom - 6, h)
            if mask <= 0 { continue }
            let k = (j * n + i) * 4
            let lower = ease(0, 7, h)
            let q =
                x * (1 + 0.0048 * h) + 0.66 * sin(0.165 * h + x * 0.32) + 0.48 * sin(x * 0.43) + 0.31
                * cos(x * 1.15)
            let furrow =
                sin(1.48 * q + 0.55 * sin(q * 0.81)) + 0.47 * sin(3.6 * q + h * 0.065) + 0.16
                * sin(6.4 * q + h * 0.3)
            let contrast = mask * (0.56 + 0.44 * sin(h * 0.23 + 0.92 * x))
            let slope = 0.082 * contrast * furrow
            let normal = simd_normalize(V(slope, 0.13 * slope + 0.022 * sin(1.74 * h + q), 1))
            for c in 0..<3 {
                relief[k + c] = UInt8(clamping: Int((127.5 + 127.5 * normal[c]).rounded()))
                let mean = (-16...16).reduce(0) { $0 + Int(raw.bytes[k + c + 4 * $1]) }
                let v = Double(raw.bytes[k + c])
                let avg = Double(mean) / 33
                let toned = v + (avg - v) * mask * (0.47 + 0.37 * lower)
                let pigment = V(1.005, 0.953, 0.966)[c] + 0.035 * g((h + 13) / 11)
                color[k + c] = UInt8(
                    clamping: Int((toned * (1 + mask * (pigment - 1)) + contrast * 2.4 * sin(q * 1.48)).rounded()))
            }
        }
    }
    func png(_ bytes: [UInt8], _ srgb: Bool) throws -> Data {
        try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: n, height: n, isSRGB: srgb).get()
    }
    scene.images[key] = ImageResource(
        id: key, name: img.name, format: .png, width: n, height: n, encodedBytes: try png(color, true))
    let map = ImageResource(
        name: "Vermilion • lip grooves", format: .png, width: n, height: n, encodedBytes: try png(relief, false))
    scene.images[map.id] = map
    mat.normalTexture?.imageID = map.id
}
