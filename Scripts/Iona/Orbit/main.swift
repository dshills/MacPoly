import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

typealias V = SIMD3<Double>
let origin = V(0, 1.72 - 0.14 * 1.72, 0)
let names = ["Lid contour", "Orbital fold", "Iris scale", "Lash curl"]

func ease(_ lo: Double, _ hi: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - lo) / (hi - lo)))
    return t * t * (3 - 2 * t)
}
func bell(_ x: Double) -> Double { exp(-x * x) }

// Vision's two front-view eye outlines use the same pixel coordinates.
// Pool the eyes to avoid introducing a gaze difference from a slight head roll.
struct Outlines: Decodable {
    struct Face: Decodable { let le, re: [[Double]] }
    let faces: [Face]
    func ratio() throws -> Double {
        let bad = PolyCoreError.invalidOperation("Expected one frontal face with two open eye outlines.")
        guard faces.count == 1 else { throw bad }
        var sum = 0.0
        for points in [faces[0].le, faces[0].re] {
            guard points.count >= 5, points.allSatisfy({ $0.count == 2 }) else { throw bad }
            let x = points.map { $0[0] }, y = points.map { $0[1] }
            let w = x.max()! - x.min()!, h = y.max()! - y.min()!
            guard w > 0, (0.12...0.55).contains(h / w) else { throw bad }
            sum += h / w
        }
        return sum / 2
    }
}

// The canthal mound uses the existing mobile skin, including the return
// inside the rim. Keep the local tint on the skin UVs, away from the iris.
func rimTint(_ scene: inout DocumentSnapshot, _ body: MeshObjectData) throws {
    guard let material = body.materialSlots[0],
          let key = scene.materials[material]?.baseColorTexture?.imageID,
          let old = scene.images[key], let map = ColorService.decodeRGBA8(data: old.encodedBytes, isSRGB: true)
    else { throw PolyCoreError.invalidOperation("Missing master skin atlas") }
    let w = map.width, h = map.height
    var bytes = map.bytes
    for j in 0..<h {
        let y = 192.64 * (1 - (Double(j) + 0.5) / Double(h))
        guard (110...126).contains(y) else { continue }
        for i in 0..<w {
            let x = abs(192.64 * ((Double(i) + 0.5) / Double(w) - 0.5))
            guard (10...27).contains(x) else { continue }
            let mound = bell((x - 18.6) / 2.45) * bell((y - 118.1) / 1.65)
            let line = bell((x - 19.4) / 3.6) * bell((y - 116.65 + 0.26 * (x - 18)) / 0.68)
            let wet = mound + line * 0.6
            let index = (j * w + i) * 4
            let shift = V(26, -22, -16) * wet + V(repeating: 20 * line)
            for c in 0..<3 {
                bytes[index + c] = UInt8(clamping: Int((Double(bytes[index + c]) + shift[c]).rounded()))
            }
        }
    }
    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: w, height: h, isSRGB: true).get()
    let atlas = ImageResource(name: "Iona • lid margin", format: .png, width: w, height: h, encodedBytes: png)
    scene.images[atlas.id] = atlas
    for i in [0, 6] {
        if let m = body.materialSlots[i], scene.materials[m]?.baseColorTexture?.imageID == key {
            scene.materials[m]!.baseColorTexture?.imageID = atlas.id
        }
    }
}

// Work in the common rest cage, in millimeters. The individual photo fit,
// expressions, depth and gaze remain independent additive channels.
func rebuild(_ scene: inout DocumentSnapshot, _ id: ObjectID, aperture: Double?) throws {
    var actor = scene.objects[id]!
    var body = actor.kind.meshData!
    let mesh = scene.meshes[body.meshID]!
    let vertices = mesh.vertices, corners = mesh.corners
    var regions = [UInt32: Set<UInt64>]()
    for face in mesh.faces where [0, 5, 8, 9, 13].contains(face.materialSlot) {
        for i in face.cornerStart..<(face.cornerStart + face.cornerCount) {
            regions[face.materialSlot, default: []].insert(corners[Int(i)].vertexID)
        }
    }
    guard let skin = regions[0], let lashes = regions[13], let iris = regions[5],
          let pupil = regions[9], let sclera = regions[8],
          iris.intersection(sclera).count == 48, iris.intersection(pupil).count == 48,
          lashes.count == 2016, vertices.count == 39170,
          !body.shapeKeys.contains(where: { names.contains($0.name) })
    else { throw PolyCoreError.invalidOperation("Expected the original Iona cage and eye slots.") }

    var lid = [UInt64: V](), fold = lid, lens = lid, curl = lid
    let points = vertices.map { (V(pgVec3d: $0.position) - origin) * 1000 }
    for (index, vertex) in vertices.enumerated() {
        let k = vertex.id, p = points[index], sign = p.x < 0 ? -1.0 : 1.0
        let x = abs(p.x), y = p.y
        if iris.contains(k) || pupil.contains(k) {
            // Keep the cap continuous at the two shared rings. Bring the rim
            // forward as it contracts along the curvature of the globe.
            let inner = pupil.contains(k)
            let scale = inner ? 0.76 : 0.907
            let center = V(sign * 31.71, 121.13, 90.33)
            let z = iris.contains(k) ? (inner ? 0.12 : 0.28) : 0
            lens[k] = V((p.x - center.x) * (scale - 1), (y - center.y) * (scale - 1) + 0.18, z) / 1000
            continue
        }
        guard skin.contains(k) || lashes.contains(k) else { continue }
        let mask = ease(59, 79, p.z) * ease(8, 19, x) * ease(59, 46, x)
            * ease(103, 113, y) * ease(142, 129, y)
        guard mask > 0 else { continue }
        let t = (x - 32) / 15
        let top = ease(118 + 1.5 * t, 124 + 1.5 * t, y)
        let inner = bell((x - 20.8) / 5.7), outer = bell((x - 44.3) / 5)
        let high = -0.97 - 0.57 * inner - 0.47 * outer + 0.32 * t
        let low = 0.01 + 1.0 * inner + 0.82 * outer + 0.26 * t
        let up = low + (high - low) * top
        let across = -0.65 * inner + 0.58 * outer
        lid[k] = V(sign * across, up, top * (0.77 + 0.88 * outer + 0.45 * inner) + 0.2 * inner) * mask / 1000
        // Ease the sharp nasal V into a shallow lacrimal bay. The
        // lower edge rolls into a raised return before meeting the nose.
        let tip = bell((x - 18.1) / 2.8)
        let turn = bell((y - 118.35) / 2.55)
        let rollIn = bell((y - 117.45) / 1.30)
        let relief = 0.97 * rollIn + 0.40 * turn - 0.18 * bell((y - 121) / 1.6)
        let fan = 0.76 * tanh((y - 118.35) / 1.5) - 0.28
        lid[k]! += V(sign * 0.68 * turn, fan * bell((y - 118.5) / 4), relief) * (mask * tip / 1000)
        let arch = 130.3 + 1.55 * t - 5.2 * t * t
        let crease = bell((y - arch) / 1.35)
        let roll = bell((y - arch + 2.55) / 1.48)
        let hood = bell((y - arch - 3.1) / 2.65)
        let under = y - (113.8 + 1.3 * t + 2.1 * t * t)
        let depth = -0.25 * crease + 0.62 * roll + 1.29 * hood
            + 0.25 * bell(under / 1.45) - 0.35 * bell((under + 2.1) / 1.7)
        fold[k] = V(0, -0.34 * hood, depth) * (mask * bell(t * t)) / 1000
    }

    // Anchor the fringe to the same margin rather than moving the tips
    // according to their distance from the eye. Each strand has six rings.
    let fringe = vertices.indices.filter { lashes.contains(vertices[$0].id) }
    for start in stride(from: 0, to: fringe.count, by: 18) {
        let root = fringe[start], r = points[root], side = r.x > 0 ? 1.0 : -1.0
        let sweep = ease(19, 45, abs(r.x))
        let variation = 0.83 + 0.23 * sin(Double(start / 18 % 56) * 3.75)
        for j in 0..<18 {
            let k = vertices[fringe[start + j]].id
            let u = Double(j / 3) / 5
            lid[k] = lid[vertices[root].id]
            fold[k] = fold[vertices[root].id]
            if u > 0 {
                let dy = (1.15 + 0.87 * sweep) * u * u - 0.6 * u
                curl[k] = V(side * (1.9 * sweep - 0.25) * u, dy, 0.78 * sin(u * 2.6)) * variation / 1000
            }
        }
    }
    // Measure AFTER stacking Photo eyes and Lid contour. An aperture
    // reduction justified in the master can otherwise be counted twice.
    if let index = body.shapeKeys.firstIndex(where: { $0.name == "Photo eyes" }) {
        let photo = body.shapeKeys[index]
        guard photo.weight == 1, !photo.isMuted else {
            throw PolyCoreError.invalidOperation("Fit with Photo eyes active at full weight.")
        }
        var offsets = photo.vertexDeltas
        for sign in [-1.0, 1.0] {
            func margin(_ x: Double, _ y: Double, _ z: Double) -> V {
                let target = V(sign * x, y, z)
                var best = Double.infinity, result = V.zero
                for (j, v) in vertices.enumerated() where skin.contains(v.id) {
                    let d = simd_distance_squared(points[j], target)
                    if d < best {
                        best = d
                        let delta = (photo.vertexDeltas[v.id] ?? .zero) + (lid[v.id] ?? .zero)
                        result = points[j] + delta * 1000
                    }
                }
                return result
            }
            let width = abs(margin(46.4, 121.7, 83.5).x - margin(16.9, 118.2, 87).x)
            let gap = margin(31.2, 125.92, 88.45).y - margin(32.5, 115.69, 89.23).y
            let ratio = aperture ?? 0.27
            let gain = min(2.8, max(0, width * ratio - gap))
            print("Eye", sign, "reference ratio", ratio, "width", width, "gap", gap, "relief", gain)
            guard gain > 0 else { continue }
            func lift(_ p: V) -> Double {
                let x = sign * p.x
                let span = ease(15.5, 28, x) * ease(49, 37, x)
                let orbit = ease(67, 80, p.z) * ease(104, 114, p.y) * ease(140, 128, p.y)
                let y = max(-0.34, min(0.66, (p.y - 119.1) / 10.23))
                return gain * span * orbit * y / 1000
            }
            for (j, v) in vertices.enumerated() where skin.contains(v.id) {
                let dy = lift(points[j])
                if dy != 0 { offsets[v.id, default: .zero].y += dy }
            }
            for start in stride(from: 0, to: fringe.count, by: 18) {
                let dy = lift(points[fringe[start]])
                if dy != 0 {
                    for j in 0..<18 { offsets[vertices[fringe[start + j]].id, default: .zero].y += dy }
                }
            }
        }
        body.shapeKeys[index].vertexDeltas = offsets
    }
    // A contracted photo aperture otherwise sends the lash line far past
    // the lower rim. Estimate vertical strain from each eye's two margins
    // independently. Keep the authored key IDs, timing and gaze tracks.
    let fit = body.shapeKeys.first { $0.name == "Photo eyes" }
    for i in body.shapeKeys.indices where ["eyeBlinkLeft", "eyeBlinkRight"].contains(body.shapeKeys[i].name) {
        var deltas = body.shapeKeys[i].vertexDeltas
        var lower = V.zero, upper = V.zero
        for (j, vertex) in vertices.enumerated() {
            let p = points[j]
            guard let d = deltas[vertex.id], skin.contains(vertex.id), abs(abs(p.x) - 32) < 5,
                  p.z > 86 else { continue }
            let dy = (fit?.vertexDeltas[vertex.id]?.y ?? 0) * (fit?.weight ?? 0) * 1000
            if d.y < -0.008 && abs(p.y - 126) < 1 { upper += V(p.y, dy, 1) }
            if d.y > 0.001 && abs(p.y - 115.5) < 1 { lower += V(p.y, dy, 1) }
        }
        guard lower.z > 0, upper.z > 0 else { throw PolyCoreError.invalidOperation("Missing lid margins") }
        lower /= lower.z
        upper /= upper.z
        let strain = max(0, min(0.44, (lower.y - upper.y) / (upper.x - lower.x)))
        print(body.shapeKeys[i].name, "compression", strain)
        guard strain > 0 else { continue }
        for (k, d) in deltas {
            var move = d
            move.y *= 1 - 0.88 * strain
            move.z += strain * (0.0034 * ease(0, 0.006, -d.y) - 0.0013 * ease(0, 0.0017, d.y))
            deltas[k] = move
        }
        body.shapeKeys[i].vertexDeltas = deltas
    }
    for (name, shifts) in zip(names, [lid, fold, lens, curl]) {
        body.shapeKeys.append(ShapeKey(name: name, weight: 1, vertexDeltas: shifts))
        print(name, shifts.count)
    }
    try rimTint(&scene, body)
    actor.kind = .mesh(body)
    scene.objects[id] = actor
}

func eyeCamera(_ scene: inout DocumentSnapshot, _ id: ObjectID) throws -> ObjectID {
    let body = scene.objects[id]!.kind.meshData!
    let rig = scene.skeletons[body.skinBinding!.skeletonID]!
    let skull = try HumanBones(rig).head
    let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID!, frame: 0)
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
    let axis = solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
    let target = axis.transformPoint(origin + V(0, 0.122, 0.086))
    let transform = CameraMath.cameraWorldTransform(
        eye: target + axis.transformDirection([0, 0, 0.275]), target: target, up: axis.transformDirection([0, 1, 0]))
    let camera = SceneObject(name: "08   Orbit", collectionID: scene.rootCollectionID, transform: transform,
        kind: scene.objects.values.first { $0.name.hasPrefix("01 ") && $0.kind.cameraData != nil }!.kind)
    scene.objects[camera.id] = camera
    scene.objectOrder.append(camera.id)
    scene.collections[scene.rootCollectionID]!.objectIDs.append(camera.id)
    return camera.id
}

let args = CommandLine.arguments
guard args.count >= 4 else { fatalError("orbitpass SOURCE.macpoly FOLDER NAME [--proof]") }
let dir = URL(fileURLWithPath: args[2], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let proof = args.contains("--proof")
let url = dir.appendingPathComponent(args[3] + ".macpoly")
let original = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
guard let id = original.objects.values.first(where: { $0.name == "Iona" })?.id else {
    throw PolyCoreError.invalidOperation("Missing Iona")
}
var before = original
let close = try eyeCamera(&before, id)
var after = before
let aperture = try ProcessInfo.processInfo.environment["ORBIT_LANDMARKS"].map { path in
    try JSONDecoder().decode(Outlines.self, from: Data(contentsOf: URL(fileURLWithPath: path))).ratio()
}
try rebuild(&after, id, aperture: aperture)
fflush(stdout)
if !proof {
    _ = try PackageWriter().write(snapshot: after, to: url)
    let saved = try PackageReader().read(at: url).snapshot
    precondition(saved.semanticHash() == after.semanticHash() && saved.clips == original.clips)
    let previous = original.objects[id]!.kind.meshData!
    let current = saved.objects[id]!.kind.meshData!
    precondition(current.skinBinding == previous.skinBinding && current.shapeKeys.count == previous.shapeKeys.count + 4)
    for (a, b) in zip(previous.shapeKeys, current.shapeKeys) {
        var expected = a
        if ["eyeBlinkLeft", "eyeBlinkRight", "Photo eyes"].contains(a.name) { expected.vertexDeltas = b.vertexDeltas }
        precondition(expected == b)
    }
    after = saved
    print("Reopened", url.path)
}
if let baseline = ProcessInfo.processInfo.environment["ORBIT_BASELINE"] {
    _ = try PackageWriter().write(snapshot: before, to: URL(fileURLWithPath: baseline))
}
if args.contains("--save-only") { exit(0) }
let tracer = try MetalPathTracer(device: MTLCreateSystemDefaultDevice()!)
func shoot(_ scene: DocumentSnapshot, _ camera: ObjectID, _ name: String, _ frame: Int, _ width: Int, _ height: Int) throws {
    try autoreleasepool {
        var shot = scene
        shot.renderSettings.activeCameraID = camera
        let packet = SceneEvaluator().evaluate(snapshot: shot, clipID: shot.shownClip?.id, frame: frame,
            quality: .full, cameraObjectID: camera, aspectRatio: Double(width) / Double(height))
        precondition(!packet.hasBlockingErrors)
        let film = try tracer.renderFrame(packet: packet, width: width, height: height,
            settings: .init(samplesPerPixel: proof ? 24 : 64, maxBounces: 3, enableDenoiser: true))
        try film.pngData.write(to: dir.appendingPathComponent(name + ".png"))
        print(name); fflush(stdout)
    }
}
for (s, prefix) in [(before, "Before-"), (after, "")] {
    try shoot(s, close, prefix + "Eyes", 0, proof ? 880 : 1200, proof ? 352 : 480)
}
try shoot(after, close, "Blink", 36, 840, 336)
if !proof {
    for (tag, label) in [("01 ", "Front"), ("02 ", "Turn")] {
        let camera = before.objects.values.first { $0.name.hasPrefix(tag) && $0.kind.cameraData != nil }!.id
        for (s, prefix) in [(before, "Before-"), (after, "")] {
            try shoot(s, camera, prefix + label, 0, 896, 1120)
        }
    }
}
