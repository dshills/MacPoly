// Second mouth pass on the saved Iona portrait. Keep the original objects,
// stable vertex IDs, pose, clothing, six cameras and animation tracks.
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

private struct Mouth {
    let reference: Plate
    let unit: Double
    let origin: V

    // Landmark coordinates measured in the 1024 x 1280 front view. Interpolate
    // with continuous slopes through the Cupid's bow, tubercle and corners.
    func curve(_ a: [Double], _ x: Double) -> Double {
        let t = clamp(x) * Double(a.count - 1)
        let i = min(Int(t), a.count - 2)
        let f = t - Double(i)
        let p = a[i]
        let q = a[i + 1]
        let m = 0.5 * (q - a[max(i - 1, 0)])
        let n = 0.5 * (a[min(a.count - 1, i + 2)] - p)
        return p + (q - p) * f * f * (3 - 2 * f) + f * (1 - f) * (m * (1 - f) - n * f)
    }
    func seam(_ x: Double) -> Double {
        let t = abs(x) / 92
        let base = curve([682, 681.2, 679.0, 678.3, 680.1, 681.1, 681.4, 679.8, 682.6], t)
        return base - 3.2 * max(-1, min(1, x / 92))
    }
    func volume(_ x: Double, _ y: Double) -> V {
        let t = abs(x) / 102
        let start = curve([671.6, 672.7, 673.3, 673.1, 672.4, 670.5, 667.7, 663.4, 660.3], t)
        let oldTop = curve([641, 641, 640.6, 640.9, 641.7, 642.7, 644, 647, 660], t)
        let oldBottom = curve([704, 704, 704, 704, 701, 698, 692, 682, 660.7], t)
        let toX = x * 0.90 + 1.5
        let mid = seam(toX)
        let top = curve([655.0, 651.5, 649.0, 651, 655.0, 661.0, 669, 675.5, 682], t) - 1.5 * toX / 92
        let base = curve([729, 729.0, 728.8, 726.4, 722.5, 715, 708.5, 698, 683], t) - 3.1 * toX / 92
        let h = y - start
        let v = h / max(7, h < 0 ? start - oldTop : oldBottom - start)
        let envelope = ease(154, 105, abs(x)) * ease(601, 637, y) * ease(812, 699, y)
        let fromCenter = mid - start
        let toEdge = h < 0 ? top - oldTop : base - oldBottom
        let lift = fromCenter + (toEdge - fromCenter) * min(abs(v), 1) * ease(1.03, 0.94, t)
        // A folded upper lip and softer, fuller lower pad. Seat the corners
        // in the cheek and carry the lower roll under the vermilion.
        let edge = ease(1, 0.45, t)
        let bow = bell((t - 0.26) / 0.185)
        var forward = (3.3 + 2.8 * bow) * bell((v + 0.58) / 0.47)
        forward += 5.5 * bell(t / 0.45) * bell((v + 0.16) / 0.305)
        forward += (4.5 + 3.6 * bell((t - 0.52) / 0.25)) * bell((v - 0.55) / 0.46)
        forward -= 1.1 * bell((v - 1.17) / 0.27)
        forward *= edge
        forward -= 3.2 * bell((t - 0.92) / 0.144) * bell(h / 9.0)
        // Soften the transition from the lower lip to the chin.
        forward += (13 + 15 * bell((t - 0.84) / 0.32)) * bell((y - 738) / 25.0)
        return V(toX - x, -lift + 0.115 * forward, forward) * envelope
    }
    // Register the reference in the rest mesh's UVs once. The existing skin
    // binding and smile keys move that pigment with the lips, including in profile.
    func fit(_ scene: inout DocumentSnapshot, bodyID: ObjectID, front: ObjectID) throws {
        guard let body = scene.objects[bodyID]?.kind.meshData,
            let mesh = scene.meshes[body.meshID], body.materialSlots.count > 6,
            let skin = body.materialSlots[0], let lip = body.materialSlots[6],
            let texture = scene.materials[skin]?.baseColorTexture,
            scene.materials[lip]?.baseColorTexture?.imageID == texture.imageID,
            let old = scene.images[texture.imageID],
            let layer = texture.uvLayerID, var uv = mesh.uvCoordinates(layerID: layer)
        else { throw PolyCoreError.invalidOperation("Expected Iona’s Pearl mesh and shared complexion map.") }
        var d = scene
        d.renderSettings.activeCameraID = front
        let packet = SceneEvaluator().evaluate(snapshot: d, frame: 0, quality: .full, aspectRatio: 0.8)
        guard let instance = packet.instances.first(where: { $0.objectID == bodyID }),
            let posed = packet.meshes[instance.contentKey]
        else { throw PolyCoreError.invalidOperation("Missing posed face") }
        let view = packet.activeCamera.cameraRelativeViewMatrix * instance.cameraRelativeModelMatrix
        let evaluated = Dictionary(
            uniqueKeysWithValues: posed.meshHandle.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        func project(_ p: V) -> SIMD2<Double> {
            let q = view * SIMD4<Float>(SIMD3<Float>(p), 1)
            return [512 - Double(q.x / q.z) * 1024 * 85 / 36, 640 + Double(q.y / q.z) * 1024 * 85 / 36]
        }
        var atlas = [UInt64: (SIMD2<Float>, Float)]()
        let vertices = mesh.vertices
        let points = vertices.map { record -> V in
            let p = V(pgVec3d: record.position)
            let q = (p - origin) / unit
            guard abs(q.x) < 0.17, q.z > 0.24, q.y > 0.1, q.y < 0.324, let w = evaluated[record.id] else {
                return p
            }
            let pixel = project(w)
            var delta = volume(pixel.x - 512, pixel.y)
            // Part the two contact loops at the central tubercle, fading
            // inside the mouth and towards the corners.
            let s = q * 1000
            let separation = bell((s.x + 0.4) / 30) * bell((s.y - 225.6) / 10) * ease(337, 360, s.z)
            delta.y += separation * (s.y > 225.57 ? 2.42 : -2.05)
            let offset = delta * (unit / 1000)
            let mapped = project(w + offset)
            let weight = ease(154, 112, abs(pixel.x - 512)) * ease(603, 632, pixel.y) * ease(771, 716, pixel.y)
            if weight > 0 {
                let xy = SIMD2<Float>(Float(0.5 + (mapped.x - 512) / 800), Float(1 - (896 - mapped.y) / 800))
                atlas[record.id] = (xy, Float(weight))
            }
            return p + offset
        }
        guard let result = mesh.deformed(to: points) else { throw PolyCoreError.invalidOperation("Mouth fold") }
        precondition(result.vertices.map(\.id) == vertices.map(\.id))
        precondition(result.corners.map(\.vertexID) == mesh.corners.map(\.vertexID))
        let corners = mesh.corners
        for f in mesh.faces where f.materialSlot == 0 || f.materialSlot == 6 {
            for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                let id = corners[j].vertexID
                if let (xy, fade) = atlas[id] {
                    uv[j] += (xy - uv[j]) * fade
                }
            }
        }
        scene.meshes[body.meshID] = try result.replacingUVLayer(layer, coordinates: uv)
        guard let map = ColorService.decodeRGBA8(data: old.encodedBytes, isSRGB: true), map.width == map.height
        else { throw PolyCoreError.invalidOperation("Unreadable complexion atlas.") }
        let n = map.width
        var bytes = map.bytes
        for j in 0..<n {
            let y = 896 - 800 * (1 - (Double(j) + 0.5) / Double(n))
            guard y > 612, y < 758 else { continue }
            for i in 0..<n {
                let x = ((Double(i) + 0.5) / Double(n) - 0.5) * 800
                guard abs(x) < 138 else { continue }
                let k = (j * n + i) * 4
                let old = V(Double(bytes[k]), Double(bytes[k + 1]), Double(bytes[k + 2])) / 255
                let tex = complexion(x, y, old)
                for ch in 0..<3 { bytes[k + ch] = UInt8(clamp(tex[ch]) * 255 + 0.5) }
            }
        }
        let encoded = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: n, height: n, isSRGB: true).get()
        let color = ImageResource(
            name: "Pearl • complexion and rose", format: .png, width: n, height: n, encodedBytes: encoded)
        scene.images[color.id] = color
        for slot in [skin, lip] { scene.materials[slot]!.baseColorTexture?.imageID = color.id }
        scene.materials[lip]!.normalScale = 0.23
        scene.materials[lip]!.roughnessFactor = 0.35
        let profile = scene.materials[skin]!.skinProfile
        scene.materials[lip]!.skinProfile = profile
        scene.materials[lip]!.subsurfaceColor = [0.87, 0.255, 0.175]
        scene.materials[lip]!.subsurfaceFactor = 0.145
        scene.materials[lip]!.clearcoatFactor = 0.085
        print(
            "Revised", zip(vertices, points).filter { V(pgVec3d: $0.0.position) != $0.1 }.count, "of",
            vertices.count, "vertices")
    }

    func complexion(_ x: Double, _ y: Double, _ current: V) -> V {
        let w = ease(134, 100, abs(x)) * ease(616, 641, y) * ease(755, 730, y)
        guard w > 0 else { return current }
        let a = abs(x) / 92
        let center = seam(x)
        let h = y - center
        let top = curve([657, 653, 651, 653, 658, 663, 669, 675, 680], a) - x * 0.017
        let low = curve([729, 728, 726, 722, 717, 711, 703, 694, 680], a) - x * 0.034
        let lip = ease(top - 4, top + 4, y) * ease(low + 5, low - 4, y) * ease(97, 88, abs(x))
        let rim = bell(h / 4.5) * ease(100, 87, abs(x))
        let ref = reference.sample(512 + x, y)
        let flat = V(0.963, 0.808, 0.72)
        var paint = mix(flat, ref, 0.27 + 0.73 * lip + 0.24 * rim)
        let detail =
            ref
            - (reference.sample(510 + x, y) + reference.sample(514 + x, y) + reference.sample(512 + x, y - 2)
                + reference.sample(512 + x, y + 2)) * 0.25
        let lower = ease(0, 7, h) * lip
        let light = bell((h - 14) / 18)
        paint = mix(paint, V(0.902, 0.538, 0.508), lip * 0.24)
        paint = mix(paint, V(0.88, 0.54, 0.53), rim * 0.73)
        paint *= 1 + 0.10 * lip * ease(0, -8, h)
        paint *= 1 - lower * (-0.012 + 0.125 * light)
        let bow = bell((y - top + 0.75) / 3.4) * bell(x / 34.0)
        paint += V(0.05, 0.092, 0.085) * bow
        let philtrum = bell((abs(x) - 12.5) / 4) * bell((y - 644) / 12)
        paint += V(0.036, 0.049, 0.038) * philtrum
        // Compress bright pigment on the ridges. Leave the strongest
        // reflection to the light and clearcoat as the camera moves.
        let sheen = ease(0.73, 0.95, lum(ref)) * lower
        paint = mix(paint, V(0.986, 0.712, 0.684), sheen * 0.31)
        paint += detail * (0.30 + 0.11 * lower)
        let fold = bell((y - low - 8) / 6) * bell(x / 52)
        paint *= 1 - 0.077 * fold
        return mix(current, paint / V(0.990, 0.814, 0.727), w)
    }
}

@main struct LipStudy {
    static func main() throws {
        guard CommandLine.arguments.count == 4 else {
            throw PolyCoreError.invalidOperation("Usage: mouth <study folder> <output folder> <portrait.png>")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        let env = ProcessInfo.processInfo.environment
        let draft = try StudioCharacter.read(Data(contentsOf: root.appendingPathComponent("Iona.mpcharacter")))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var scene = try PackageReader().read(at: root.appendingPathComponent("Pearl/Iona.macpoly")).snapshot
        let baseline = scene
        guard let body = scene.objects.values.first(where: { $0.figure != nil })?.id else {
            throw PolyCoreError.invalidOperation("No figure in the portrait.")
        }
        func camera(_ tag: String) -> ObjectID {
            scene.objects.values.first { $0.name.hasPrefix(tag) && $0.kind.meshData == nil }!.id
        }
        let front = camera("01 ")
        let turn = camera("02 ")
        let hero = camera("06 ")
        let detail = camera("04 ")
        let arc = camera("05 ")
        let unit = draft.height * draft.head
        let ref = try Plate(URL(fileURLWithPath: CommandLine.arguments[3]))
        try Mouth(reference: ref, unit: unit, origin: [0, draft.height - unit, 0]).fit(
            &scene, bodyID: body, front: front)
        if env["SAVE"] != nil {
            let url = dir.appendingPathComponent("Iona.macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: url)
            let restored = try PackageReader().read(at: url).snapshot
            precondition(restored.semanticHash() == scene.semanticHash())
            precondition(
                restored.clips == baseline.clips && restored.skeletons == baseline.skeletons
                    && restored.objects == baseline.objects)
            scene = restored
            print("Reopened with unchanged objects, rig, shapes and clip")
        }
        let evaluator = SceneEvaluator()
        let tracer = try MetalPathTracer(device: MTLCreateSystemDefaultDevice()!)
        let width = Int(env["WIDTH"] ?? "896")!
        let n = Int(env["SAMPLES"] ?? "28")!
        func take(_ id: ObjectID, _ frame: Int, _ name: String) throws {
            var snap = scene
            snap.renderSettings.activeCameraID = id
            let p = evaluator.evaluate(snapshot: snap, frame: frame, quality: .full, aspectRatio: 0.8)
            precondition(!p.hasBlockingErrors && p.activeCamera.objectID == id)
            let f = try tracer.renderFrame(
                packet: p, width: width, height: width * 5 / 4,
                settings: .init(samplesPerPixel: n, maxBounces: 3, enableDenoiser: true))
            try f.pngData.write(to: dir.appendingPathComponent(name + ".png"))
            print(name, p.diagnostics.map(\.code))
            fflush(stdout)
        }
        try take(front, 0, "Front")
        try take(detail, 0, "Detail")
        try take(arc, 78, "Smile")
        if env["SAVE"] != nil {
            try take(hero, 0, "Portrait")
            try take(turn, 0, "Turn")
        }
    }
}
