// Material and lighting study for the five saved strand portraits. No mesh writes.
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

let target = V(0, 1.576, 0.044)
let stillSettings = PathTracerSettings(samplesPerPixel: 28, maxBounces: 3, enableDenoiser: true)
let filmSettings = PathTracerSettings(samplesPerPixel: 12, maxBounces: 2, enableDenoiser: true)
let looks = ["Studio", "Sun", "Side", "Sweep"]
let cameraName = "10   Skin study"
func lighting(_ scene: inout DocumentSnapshot) throws -> [ClipID] {
    guard let id = scene.renderSettings.activeClipID, let source = scene.clips[id],
        var curves = scene.propertyAnimation,
        !scene.objects.values.contains(where: { $0.name == cameraName })
    else { throw error("Expected a strand study input with a performance.") }
    scene.environment.backgroundColor = V(0.025, 0.031, 0.044)
    scene.environment.ambientIntensity = 0.115
    let original = scene.objects.values.filter { $0.kind.lightData != nil }.sorted { $0.name < $1.name }
    let group = scene.rootCollectionID
    func add(_ name: String, _ offset: V, _ kind: ObjectKind) -> ObjectID {
        let t = CameraMath.cameraWorldTransform(eye: target + offset, target: target)
        let o = SceneObject(name: name, collectionID: group, transform: t, kind: kind)
        scene.objects[o.id] = o
        scene.objectOrder.append(o.id)
        scene.collections[group]!.objectIDs.append(o.id)
        return o.id
    }
    let camera = add(
        cameraName, [-0.076, 0.048, 0.613],
        .camera(.init(projection: .perspective(focalLengthMM: 90), nearClip: 0.01, farClip: 100)))
    var sources = [(ObjectID, [Double])]()
    for obj in original {
        sources.append((obj.id, obj.name == "Catch" ? [0.28, 0.17, 0.115, 0.21] : [0, 0, 0, 0]))
    }
    func lamp(_ name: String, _ p: V, _ rgb: V, _ w: Double, _ h: Double, _ gains: [Double]) -> ObjectID {
        var light = LightData(kind: w == 0 ? .directional : .area(width: w, height: h), color: rgb, intensity: 0)
        if w == 0 { light.shaping.sunAngleDegrees = 0.54 }
        let id = add(name, p, .light(light))
        sources.append((id, gains))
        return id
    }
    _ = lamp("Silk • window", [-0.48, 0.37, 0.55], [1, 0.927, 0.855], 0.62, 0.75, [5.7, 0, 0, 0])
    _ = lamp("Silk • return", [0.46, -0.02, 0.48], [0.78, 0.885, 1], 0.55, 0.75, [1.06, 0, 0.095, 0.36])
    _ = lamp("Day • sun", [0.66, 0.52, 0.72], [1, 0.839, 0.648], 0, 0, [0, 3.1, 0, 0])
    _ = lamp("Day • sky", [-0.36, 0.33, 0.57], [0.612, 0.787, 1], 1.05, 0.95, [0, 1.65, 0, 0.42])
    _ = lamp("Rake • strip", [-0.61, 0.21, 0.275], [1, 0.845, 0.735], 0.28, 0.72, [0, 0, 12.4, 0])
    _ = lamp("Edge • silver", [0.32, 0.3, -0.42], [0.63, 0.82, 1], 0.27, 0.65, [4.0, 0.65, 6.7, 3.1])
    _ = lamp("Edge • honey", [-0.31, 0.36, -0.31], [1, 0.75, 0.52], 0.32, 0.42, [0.8, 2.7, 0, 0.8])
    let mover = lamp(
        "Pass • travelling silk", [-0.55, 0.21, 0.42], [1, 0.916, 0.826], 0.405, 0.71, [0, 0, 0, 6.45])
    func copy(_ k: Keyframe) -> Keyframe {
        Keyframe(
            tick: k.tick, value: k.value, interpolation: k.interpolation, inTangent: k.inTangent,
            outTangent: k.outTangent)
    }
    var ids = [ClipID]()
    let originals = curves.curves.filter { $0.clipID == source.id }
    for (i, name) in looks.enumerated() {
        var tracks = source.tracks.map {
            AnimationTrack(target: $0.target, keyframes: $0.keyframes.map(copy), extrapolation: $0.extrapolation)
        }
        func tick(_ f: Int) -> Int64 { TimeClock.frameToTicks(frame: f, fps: source.fps) }
        for (oid, gains) in sources {
            tracks.append(
                AnimationTrack(
                    target: .lightIntensity(oid),
                    keyframes: [Keyframe(tick: tick(source.startFrame), value: .scalar(gains[i]))]))
        }
        if name == "Sweep" {
            var move = [Keyframe]()
            var turn = [Keyframe]()
            for f in 24...68 {
                let a = -1.16 * cos(Double(f - 24) / 44.0 * Double.pi)
                let p = target + V(sin(a) * 0.69, 0.205 + cos(a) * 0.09, cos(a) * 0.69)
                let t = CameraMath.cameraWorldTransform(eye: p, target: target)
                move.append(.init(tick: tick(f), value: .vec3(t.translation)))
                turn.append(.init(tick: tick(f), value: .quat(t.rotation)))
            }
            tracks.append(AnimationTrack(target: .objectTranslation(mover), keyframes: move))
            tracks.append(AnimationTrack(target: .objectRotation(mover), keyframes: turn))
        }
        let clip = AnimationClip(
            name: "Light • " + name, fps: source.fps, startFrame: source.startFrame, endFrame: source.endFrame,
            terminalKeyFrame: source.terminalKeyFrame, tracks: tracks)
        for c in originals {
            curves.curves.append(
                PropertyCurve(
                    clipID: clip.id, target: c.target, keys: c.keys.map(copy), extrapolation: c.extrapolation))
        }
        scene.clips[clip.id] = clip
        ids.append(clip.id)
    }
    scene.propertyAnimation = curves
    scene.renderSettings.activeClipID = ids[0]
    scene.renderSettings.activeCameraID = camera
    scene.renderSettings.width = 768
    scene.renderSettings.height = 960
    scene.renderSettings.realistic = stillSettings
    return ids
}

// Diffuse pigment and surface relief are separate. Distances on the neutral
// portrait atlas are millimetres. Do not bake a light direction into these maps.
func pigmentIslands(_ f: Field, _ maturity: Double) -> [Float] {
    var m = [Float](repeating: 0, count: size * size)
    for k in 0..<2900 {
        let x = 139 * (f.value(k, 1, 62) - 0.5)
        let y = 15 + 165 * f.value(k, 2, 63)
        let a = abs(x)
        let band = g((y - 99 + 0.004 * a * a) / 15) * g((a - 27) / 31)
        let apron = 0.18 * g((y - 149) / 23) + 0.09
        let blotch = unit(0.6 + f.noise(x / 11, y / 8, 73))
        let strength = (band + apron) * (0.2 + 0.8 * blotch) * (0.3 + f.value(k, 3, 64)) * (0.8 + 0.55 * maturity)
        let u = (x + 96.32) / step - 0.5
        let v = (192.64 - y) / step - 0.5
        let r = (0.15 + 0.57 * pow(f.value(k, 4, 65), 2.3)) / step
        let t = r * (0.57 + 0.65 * f.value(k, 5, 66))
        let range = Int(2.7 * max(r, t)) + 1
        for j in (Int(v) - range)...(Int(v) + range) {
            for i in (Int(u) - range)...(Int(u) + range) {
                let dx = (Double(i) - u) / r
                let dy = (Double(j) - v) / t
                let falloff = exp(-1.1 * (dx * dx + dy * dy))
                m[j * size + i] += Float(strength * falloff)
            }
        }
    }
    return m
}

func treat(_ doc: inout DocumentSnapshot) throws {
    guard let person = doc.objects.values.first(where: { $0.name == "Iona" }),
        let body = person.kind.meshData, body.materialSlots.count > 6,
        let sid = body.materialSlots[0], var skin = doc.materials[sid],
        let lipID = body.materialSlots[6], var lips = doc.materials[lipID],
        let base = skin.baseColorTexture, let normal = skin.normalTexture, let mr = skin.metallicRoughnessTexture,
        let image = doc.images[base.imageID], !image.name.hasPrefix("Daylight"),
        doc.objectsUsingMaterial(sid) == [person.id]
    else { throw error("Expected a fitted Iona complexion.") }
    let albedo = try Raster(doc, base.imageID, true, allowFullSize: true)
    let detail = try Raster(doc, normal.imageID, false, allowFullSize: true)
    let packed = try Raster(doc, mr.imageID, false, allowFullSize: true)
    let grain = Field(seed: UInt64(image.sha256.prefix(16), radix: 16) ?? 17)
    let pores = follicles(grain)
    let age = unit(
        doc.propertyAnimation?.custom.first(where: { $0.path.key == "Studio.CreaseDetail" })?.value ?? 0.18)
    let marks = pigmentIslands(grain, age)
    let fair = ease(0.39, 0.90, skin.baseColorFactor.x)
    let strength = skin.normalScale
    var color = [UInt8](repeating: 255, count: 4 * size * size)
    var rough = color
    var bump = color
    var h = [Double](repeating: 0, count: size * size)
    for j in 0..<size {
        let y = 192.64 - (Double(j) + 0.5) * step
        for i in 0..<size {
            let idx = j * size + i
            let k = idx * 4
            let x = (Double(i) + 0.5) * step - 96.32
            let a = abs(x)
            let old = albedo.up(i, j)
            let mr0 = packed.up(i, j)
            let socket = hypot((a - 32) / 19, (y - 120) / 10)
            let mouth = hypot(a / 26.8, (y - 53.4) / 10.8)
            let protect = ease(0.71, 1.34, mouth) * ease(0.67, 1.41, socket)
            let skinZone = ease(81, 62, a) * ease(3, 19, y) * ease(187, 168, y) * protect
            let dark = ease(98, 200, old.x)
            let mask = skinZone * dark
            let nose = g(a / 10.5) * g((y - 99) / 24)
            let tip = g(a / 10) * g((y - 85) / 8)
            let wings = g((a - 13) / 6) * g((y - 81) / 8)
            let apples = g((a - 36) / 19) * g((y - 91) / 15)
            let cheek = g((a - 42) / 14) * g((y - 101 - 0.22 * (a - 38)) / 7.5)
            let hollow = g((a - 32) / 16) * g((y - 106) / 6.6)
            let brow = g(a / 34) * g((y - 153) / 19)
            let chin = g(a / 19) * g((y - 27) / 12)
            let lipZone = g(a / 30) * g((y - 53) / 19)
            let stubble = g((a - 33) / 24) * g((y - 39) / 25)
            let p = Double(pores[idx])
            let freckle = min(1.25, Double(marks[idx]))
            let fiber = grain.noise(x * 4.6, y * 4.8, 26)
            let fleck = grain.noise(x * 1.61, y * 1.84, 28)
            let patch = grain.noise(x * 0.51 + 0.21 * fleck, y * 0.59, 31)
            let mottled = grain.noise(x * 0.163 + 0.15 * patch, y * 0.175, 30)
            let circulation = grain.noise(x * 0.064, y * 0.082, 32)
            let blood =
                0.64 * apples + 0.51 * wings + 0.57 * tip + 0.20 * chin + 0.36 * hollow + 0.15 * brow
                + 0.34 * circulation + 0.31 * mottled + 0.19 * patch
            // Preserve the original lip boundary, eyelashes, folds and moles.
            // Reduce the pre-painted lighting at the sides of the nose and chin.
            let blendMask = unit(0.115 + 0.29 * hollow + 0.17 * lipZone + 0.19 * stubble + 0.14 * wings)
            let level = V(244, 235, 229)
            var pigment = mix(old, level, blendMask * mask)
            let melanin = V(27, 44, 53) * freckle
            let redness = V(6.1, -12.0, -9.0) * blood
            let warm = V(1.9, 0.4, -4.0) * (0.24 + 0.6 * patch + 0.7 * mottled + 0.8 * brow)
            let texture = fiber * 5.2 + fleck * 7.5 + patch * 6.4 + mottled * 2.2
            let poresTint = V(23, 26, 27) * p
            let cool = V(-4, -5, 1) * (hollow + 0.39 * stubble)
            let varied = V(repeating: texture - 2.5) + redness + warm + cool - melanin - poresTint
            pigment += mask * varied
            let exposure = 1.0 - 0.056 * fair
            let tone = V(exposure, exposure - 0.009, exposure - 0.013)
            pigment *= mix(V(repeating: 1), tone, mask)
            // Carry color and roughness continuously through the skin immediately
            // around the lips, while leaving the vermilion itself untouched.
            let upper = g(x / 18) * g((y - 65.5) / 7.9)
            let lower = g(x / 19) * g((y - 41.5) / 7.6)
            let edge = unit((upper + lower) * ease(0.64, 0.97, mouth)) * dark
            pigment += edge * (V(-14, -26, -23) + V(repeating: texture * 0.4))
            color[k] = byte(pigment.x)
            color[k + 1] = byte(pigment.y)
            color[k + 2] = byte(pigment.z)
            let poreDepth = 0.043 + 0.016 * apples + 0.013 * nose + 0.007 * age
            h[idx] = mask * (fiber * 0.007 + fleck * 0.008 + patch * 0.006 - poreDepth * p)
            let oil = unit(0.81 * nose + 0.35 * tip + 0.48 * cheek + 0.38 * brow + 0.18 * chin)
            let oilBreakup = 0.044 * fiber + 0.052 * fleck + 0.051 * patch + 0.025 * mottled
            let zone = 0.514 - 0.192 * oil + oilBreakup + 0.081 * p + 0.042 * lipZone + 0.012 * age
            let prior = mr0.y * skin.roughnessFactor / 255
            let local = unit(mask * 0.72 + 0.17 * protect + 0.84 * edge)
            let shine = prior + (zone - prior) * local
            let scatter = unit(
                0.73 + 0.16 * apples + 0.19 * wings + 0.12 * tip - 0.22 * nose - 0.24 * lipZone - 0.24 * hollow
                    + 0.05 * circulation)
            rough[k] = byte(scatter * 255)
            rough[k + 1] = byte(min(0.775, max(0.29, shine)) * 255 / 0.78)
            rough[k + 2] = byte(mr0.z)
        }
    }
    for j in 0..<size {
        let y0 = max(0, j - 1)
        let y1 = min(size - 1, j + 1)
        for i in 0..<size {
            let idx = j * size + i
            let k = 4 * idx
            let old = detail.up(i, j) / 127.5 - V(repeating: 1)
            let dx = h[j * size + min(size - 1, i + 1)] - h[j * size + max(0, i - 1)]
            let dy = h[y1 * size + i] - h[y0 * size + i]
            let slope = V(-dx, dy, 0) / (2 * step)
            let n = simd_normalize(V(old.x, old.y, 0) * strength * 0.78 + V(0, 0, max(0.3, old.z)) + slope)
            bump[k] = byte(127.5 * (1 + n.x))
            bump[k + 1] = byte(127.5 * (1 + n.y))
            bump[k + 2] = byte(127.5 * (1 + n.z))
        }
    }
    func store(_ name: String, _ bytes: [UInt8], _ srgb: Bool) throws -> ImageID {
        let raw = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: size, height: size, isSRGB: srgb)
            .get()
        let image = ImageResource(
            name: "Daylight • " + name, format: .png, width: size, height: size, encodedBytes: raw)
        doc.images[image.id] = image
        print(name, image.sha256)
        return image.id
    }
    let tone = try store("Melanin and circulation", color, true)
    skin.baseColorTexture?.imageID = tone
    if lips.baseColorTexture?.imageID == base.imageID {
        lips.baseColorTexture?.imageID = tone
        doc.materials[lipID] = lips
    }
    skin.normalTexture?.imageID = try store("Follicles and grain", bump, false)
    skin.metallicRoughnessTexture?.imageID = try store("Scattering and oil", rough, false)
    skin.roughnessFactor = 0.78
    skin.normalScale = 1.0
    skin.subsurfaceFactor = 0.38 + 0.065 * fair
    try skin.setSkin(radiusMM: V(2.82, 1.22, 0.62), mask: true, detail: 1.08)
    doc.materials[sid] = skin
    print("Atlases", albedo.n, "to", size, "maturity", age, "sss", skin.subsurfaceFactor)
    fflush(stdout)
}
func shoot(_ scene: DocumentSnapshot, _ ids: [ClipID], _ dir: URL, _ pass: String, _ animated: Bool)
    throws
{
    guard let device = MTLCreateSystemDefaultDevice() else {
        throw error("Metal is required for portrait renders")
    }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let trace = try MetalPathTracer(device: device)
    let eval = SceneEvaluator()
    let w = animated ? 320 : 768
    let tasks = animated ? stride(from: 24, through: 68, by: 2).map { (3, $0) } : [(0, 24), (1, 24), (2, 24)]
    for (i, f) in tasks {
        try autoreleasepool {
            let file = dir.appendingPathComponent(
                animated ? String(format: "Frame-%04d.png", f) : pass + looks[i] + ".png")
            guard !FileManager.default.fileExists(atPath: file.path) else {
                throw error("Render already exists at \(file.path)")
            }
            let t = Date()
            let p = eval.evaluate(
                snapshot: scene, clipID: ids[i], frame: f, quality: .full,
                cameraObjectID: scene.renderSettings.activeCameraID, aspectRatio: 0.8)
            print(
                "pose", f, looks[i], p.activeCamera.name, p.stats.visibleTriangleCount,
                Set(p.diagnostics.map(\.code)), Date().timeIntervalSince(t))
            if animated {
                guard let key = p.lights.first(where: { $0.name.hasPrefix("Pass •") }), key.intensity > 0,
                    let face = scene.objects.values.first(where: { $0.name == "Iona" })?.kind.meshData,
                    let sid = face.materialSlots[0], let mid = scene.materials[sid]?.baseColorTexture?.imageID,
                    let atlas = p.images[mid]
                else { throw error("Missing animated light or skin") }
                print("sweep", f, key.worldPosition.x, atlas.sha256.prefix(16))
            }
            if !animated { print(p.lights.filter { $0.intensity > 0 }.map { ($0.name, $0.intensity) }) }
            fflush(stdout)
            guard !p.hasBlockingErrors, p.activeCamera.name == cameraName else {
                throw error("Scene evaluation failed")
            }
            let img = try trace.renderFrame(
                packet: p, width: w, height: w * 5 / 4,
                settings: animated ? filmSettings : stillSettings)
            try img.pngData.write(to: file, options: .atomic)
            print("rendered", file.lastPathComponent, Date().timeIntervalSince(t))
            fflush(stdout)
        }
    }
}
func verify(_ scene: DocumentSnapshot, _ source: DocumentSnapshot, _ ids: [ClipID]) throws {
    guard let take = source.renderSettings.activeClipID, scene.skeletons == source.skeletons,
        scene.grooms == source.grooms, source.objects.allSatisfy({ scene.objects[$0.key] == $0.value }),
        source.clips.allSatisfy({ scene.clips[$0.key] == $0.value }),
        let actor = scene.objects.values.first(where: { $0.name == "Iona" }),
        StudioCranialDepth(in: scene, person: actor.id) != nil
    else { throw error("Source controls changed") }
    let evaluator = AnimationEvaluator()
    for f in [0, 24, 36, 44, 53, 65, 68] {
        let a = evaluator.evaluate(snapshot: source, clipID: take, frame: f)
        for id in ids {
            let b = evaluator.evaluate(snapshot: scene, clipID: id, frame: f)
            guard a.jointTranslations == b.jointTranslations, a.jointRotations == b.jointRotations,
                a.jointScales == b.jointScales, a.shapeKeyWeights == b.shapeKeyWeights,
                a.objectTransforms.allSatisfy({ b.objectTransforms[$0.key] == $0.value }),
                a.propertyValues.allSatisfy({ b.propertyValues[$0.key] == $0.value })
            else { throw error("Performance mismatch at frame \(f)") }
        }
    }
    print("PASS original objects, rigs, grooms, clips and 28 pose comparisons")
}
func main() throws {
    let args = CommandLine.arguments
    guard args.count == 4 else {
        throw error("Use daylightpass source.macpoly fresh-folder build|control|after|film")
    }
    let url = URL(fileURLWithPath: args[1])
    let folder = URL(fileURLWithPath: args[2])
    let mode = args[3]
    let source = try PackageReader().read(at: url).snapshot
    guard !source.isReadOnly else { throw error("Unsupported portrait project.") }
    if mode == "build" || mode == "control" {
        var lit = source
        let ids = try lighting(&lit)
        if mode == "control" {
            try shoot(lit, ids, folder, "Before-", false)
            return
        }
        let dest = folder.appendingPathComponent(url.lastPathComponent)
        guard !FileManager.default.fileExists(atPath: dest.path) else { throw error("Choose a fresh destination") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try treat(&lit)
        try verify(lit, source, ids)
        _ = try PackageWriter().write(snapshot: lit, to: dest)
        let saved = try PackageReader().read(at: dest).snapshot
        guard saved.semanticHash() == lit.semanticHash(), saved.images.count == lit.images.count else {
            throw error("Package mismatch")
        }
        try verify(saved, source, ids)
        print("PASS saved", url.lastPathComponent, saved.semanticHash())
        fflush(stdout)
    } else {
        guard mode == "after" || mode == "film" else { throw error("Unknown pass") }
        let ids = try looks.map { name -> ClipID in
            guard let id = source.clips.values.first(where: { $0.name == "Light • " + name })?.id else {
                throw error("Missing light take")
            }
            return id
        }
        try shoot(source, ids, folder, "", mode == "film")
    }
}
do { try main() } catch {
    print("FAIL", error)
    exit(1)
}
