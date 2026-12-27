// A rest-mesh pass on the same Iona portrait after the mouth study.
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

private struct Chin {
    let unit: Double
    let origin: V

    // Iona's centreline in thousandths of head height. Follow the skin quads
    // laterally to keep the groove, chin pad, return and throat distinct.
    let profile: [(id: UInt64, y: Double, z: Double)] = [
        (20803, 148, 356.7), (5222, 144.5, 354.0), (20799, 140.6, 352.8),
        (267, 136.3, 352.8), (19523, 131.5, 353.0), (4897, 125.4, 353.7),
        (19517, 117.6, 355.7), (235, 98.5, 354.0), (19395, 81, 345.8),
        (4865, 67.8, 330.6), (19389, 59, 312.5), (251, 56.6, 288),
        (19267, 57, 241), (4833, 33, 208), (19261, 5, 202),
    ]
    func surface(_ scene: inout DocumentSnapshot, _ body: MeshObjectData) throws {
        guard let skin = body.materialSlots[0], let texture = scene.materials[skin]?.baseColorTexture,
            let original = scene.images[texture.imageID],
            let image = ColorService.decodeRGBA8(data: original.encodedBytes, isSRGB: true)
        else {
            throw PolyCoreError.invalidOperation("Missing portrait complexion.")
        }
        var bytes = image.bytes
        let n = image.width
        for j in 0..<image.height {
            let h = (Double(image.height - j) - 0.5) * 800 / Double(image.height)
            guard h > 2 && h < 158 else { continue }
            for i in 0..<n {
                let x = 800 * ((Double(i) + 0.5) / Double(n) - 0.5)
                let a = abs(x)
                let mask = ease(2, 14, h) * ease(158, 132, h) * ease(174, 85, a)
                guard mask > 0 else { continue }
                let pos = 4 * (j * n + i)
                let old = V(Double(bytes[pos]), Double(bytes[pos + 1]), Double(bytes[pos + 2])) / 255
                let y = h - (0.0017 * x * x) * ease(141, 68, h)
                let tip = bell((h - 90) / 58) * bell(x / 86)
                let shade = 0.195 * ease(52, 26, y) * ease(0, 28, h)
                let grain =
                    (sin(x * 2.88 + h * 1.26) * cos(y * 2.78 - x * 1.31) + sin(x * 1.4 + y * 2.0)
                        * sin(x * 3.87 - h * 2.77)) * 0.041
                let color = V(1, 0.957, 0.948) + V(0.021, 0.052, 0.082) * tip
                let pigment = mix(old, color + V(repeating: grain), 0.84) * (1 - shade)
                let c = mix(old, pigment, mask)
                for ch in 0..<3 { bytes[pos + ch] = UInt8(255 * clamp(c[ch]) + 0.5) }
            }
        }
        let data = try MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data(bytes), width: n, height: image.height, isSRGB: true
        ).get()
        let painted = ImageResource(
            name: "Pearl • jaw", format: .png, width: n, height: image.height, encodedBytes: data)
        scene.images[painted.id] = painted
        scene.materials[skin]!.baseColorTexture?.imageID = painted.id
        // Let the softbox read on the ridge as the camera passes.
        guard let binding = scene.materials[skin]?.metallicRoughnessTexture,
            let source = scene.images[binding.imageID],
            let gloss = ColorService.decodeRGBA8(data: source.encodedBytes, isSRGB: false)
        else {
            throw PolyCoreError.invalidOperation("Missing skin finish.")
        }
        var roughness = gloss.bytes
        for j in 0..<gloss.height {
            let h = (Double(gloss.height - j) - 0.5) * 800 / Double(gloss.height)
            guard h > 42 && h < 148 else { continue }
            for i in 0..<gloss.width {
                let x = 800 * ((Double(i) + 0.5) / Double(gloss.width) - 0.5)
                let w = bell((x + 1.3) / 49) * bell((h - 109) / 30) * ease(148, 132, h) * ease(42, 72, h)
                let pos = 4 * (j * gloss.width + i) + 1
                roughness[pos] = UInt8(Double(roughness[pos]) * (1 - 0.20 * w) + 0.5)
            }
        }
        let packed = try MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data(roughness), width: gloss.width, height: gloss.height, isSRGB: false
        ).get()
        let finish = ImageResource(
            name: "Pearl • chin finish", format: .png, width: gloss.width, height: gloss.height,
            encodedBytes: packed)
        scene.images[finish.id] = finish
        scene.materials[skin]!.metallicRoughnessTexture?.imageID = finish.id
    }
    func sculpt(_ scene: inout DocumentSnapshot, actor: SceneObject) throws {
        guard let body = actor.kind.meshData, body.materialSlots.count > 6, let mesh = scene.meshes[body.meshID],
            let skin = body.materialSlots[0], let lip = body.materialSlots[6],
            let texture = scene.materials[skin]?.baseColorTexture,
            let layer = texture.uvLayerID, var uv = mesh.uvCoordinates(layerID: layer),
            scene.materials[lip]?.baseColorTexture?.imageID == texture.imageID,
            scene.images[texture.imageID]?.name == "Pearl • complexion and rose"
        else {
            throw PolyCoreError.invalidOperation("Expected a fresh copy of the Iona lip study.")
        }
        let vertices = mesh.vertices
        let corners = mesh.corners
        let ix = Dictionary(uniqueKeysWithValues: vertices.indices.map { (vertices[$0].id, $0) })
        let old = vertices.map { V(pgVec3d: $0.position) }
        let rest = old.map { ($0 - origin) * (1000 / unit) }
        var edited = old
        var neighbors = [Int: Set<Int>]()
        var around = [Int: Set<Int>]()
        var locked = Set<Int>()
        for f in mesh.faces {
            let n = Int(f.cornerCount)
            let c = Int(f.cornerStart)
            if f.materialSlot != 0 {
                for j in c..<(c + n) { locked.insert(ix[corners[j].vertexID]!) }
                continue
            }
            for j in 0..<n {
                let i = ix[corners[c + j].vertexID]!
                let p = ix[corners[c + (j + n - 1) % n].vertexID]!
                let q = ix[corners[c + (j + 1) % n].vertexID]!
                neighbors[i, default: []].formUnion([p, q])
                around[p, default: []].insert(q)
                around[q, default: []].insert(p)
            }
        }
        guard vertices.count == 39170 else { throw PolyCoreError.invalidOperation("Unexpected Iona topology.") }
        var moved = Set<Int>()
        var locations = [Int: Double]()
        // Unroll the lower mandible and neck into the bottom of the complexion map.
        // Previously several successive rows sampled the same edge texels.
        let height: [Double] = [152, 150, 148, 145, 140, 133, 120, 101, 82, 64, 48, 39, 30, 23, 19, 16, 12, 8, 4]
        let centers = profile.map { $0.id } + [219, 19139, 4801, 19133]
        for (k, id) in centers.enumerated() {
            guard let center = ix[id], abs(rest[center].x) < 2, let adjacent = neighbors[center],
                adjacent.count == 4
            else {
                throw PolyCoreError.invalidOperation("Expected the high-detail Iona lip study.")
            }
            func adjust(_ i: Int) {
                guard !locked.contains(i) else { return }
                let p = rest[i]
                let x = abs(p.x)
                let w = ease(176, 50, x)
                guard w > 0 else { return }
                locations[i] = height[k]
                guard k < profile.count else { return }
                let row = profile[k]
                let t = ease(0, 6, Double(k))
                let underside = ease(8, 11, Double(k))
                let y = row.y + (0.00057 + 0.0023 * underside) * x * x
                let curvature = 0.00225 + 0.00245 * ease(2, 7, Double(k)) - 0.0025 * underside
                let z = row.z - curvature * x * x
                let dx = p.x * 0.026 * t * ease(14, 11, Double(k))
                let dz = row.z - rest[center].z
                let lift = row.y - rest[center].y
                let dy =
                    lift + (y - p.y - lift) * t * 0.51 - 1.2 * bell((x - 58) / 26) * underside - 1.7 * bell(x / 28)
                    * underside
                let depth =
                    dz + (z - p.z - dz) * ease(1, 4, Double(k)) * 0.84 + 7 * bell((x - 79) / 30)
                    * bell((p.y - 138) / 20)
                let shift = V(dx, dy, depth) * w
                precondition(moved.insert(i).inserted)
                edited[i] = old[i] + shift * (unit / 1000)
            }
            adjust(center)
            for sign in [-1.0, 1.0] {
                var prior = center
                var i = adjacent.max { sign * rest[$0].x < sign * rest[$1].x }!
                for _ in 0..<14 {
                    if sign * rest[i].x > 176 { break }
                    adjust(i)
                    guard let hops = neighbors[i], hops.count == 4 else { break }
                    // Continue across the opposite edge. The two
                    // lateral neighbors share a quad diagonal with prior.
                    let next = hops.filter { $0 != prior && !(around[prior]?.contains($0) ?? false) }
                    guard next.count == 1, let j = next.first else { break }
                    prior = i
                    i = j
                }
            }
        }
        // Fair the junction of the chin and cheek without pulling the
        // closely spaced loops at the lower lip into the wider ones.
        for _ in 0..<10 {
            let prior = edited
            for i in moved {
                let p = rest[i]
                let w = ease(15, 80, abs(p.x)) * ease(178, 116, abs(p.x)) * ease(184, 139, p.y) * ease(25, 89, p.y)
                guard w > 0, let ring = neighbors[i] else { continue }
                var total = 0.0
                var sum = V.zero
                for j in ring.sorted() {
                    let r = 1.0 / max(0.00001, simd_distance(prior[j], prior[i]))
                    sum += r * (prior[j] - prior[i])
                    total += r
                }
                edited[i] += sum * (w * 0.51 / total)
            }
        }
        guard let result = mesh.deformed(to: edited) else {
            throw PolyCoreError.invalidOperation("Invalid chin contour.")
        }
        precondition(
            result.vertices.map(\.id) == vertices.map(\.id)
                && result.corners.map(\.vertexID) == corners.map(\.vertexID))
        guard moved.count == 359 && moved.isDisjoint(with: locked) else {
            throw PolyCoreError.invalidOperation("Incomplete jaw rings or contact with a protected surface.")
        }
        for f in mesh.faces where f.materialSlot == 0 {
            for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                let index = ix[corners[j].vertexID]!
                if let h = locations[index], h < 132 {
                    let x = Double(uv[j].x - 0.5) * 800
                    let blend = ease(176, 107, abs(x)) * ease(132, 89, h)
                    let target = 1 - (h + 0.0017 * x * x * ease(141, 68, h) * ease(15, 32, h)) / 800
                    uv[j].y += Float(blend) * (Float(target) - uv[j].y)
                }
            }
        }
        scene.meshes[body.meshID] = try result.replacingUVLayer(layer, coordinates: uv)
        try surface(&scene, body)
        print("Jaw sculpt", moved.count, "vertices, no lip edits")
    }
}

@main struct ChinStudy {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw PolyCoreError.invalidOperation("Usage: chinpass <study folder> <output folder>")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        let env = ProcessInfo.processInfo.environment
        let draft = try StudioCharacter.read(Data(contentsOf: root.appendingPathComponent("Iona.mpcharacter")))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var scene = try PackageReader().read(at: root.appendingPathComponent("Lips/Iona.macpoly")).snapshot
        let baseline = scene
        guard let body = scene.objects.values.first(where: { $0.figure != nil })?.id else {
            throw PolyCoreError.invalidOperation("No figure in the portrait.")
        }
        func camera(_ tag: String) throws -> ObjectID {
            guard
                let shot = scene.objects.values.first(where: { $0.name.hasPrefix(tag) && $0.kind.meshData == nil })
            else {
                throw PolyCoreError.invalidOperation("Missing Iona camera " + tag)
            }
            return shot.id
        }
        let side = try camera("03 ")
        let front = try camera("01 ")
        let turn = try camera("02 ")
        let hero = try camera("06 ")
        let detail = try camera("04 ")
        let arc = try camera("05 ")
        let unit = draft.height * draft.head
        let origin = V(0, draft.height - unit, 0)
        if env["BASE"] == nil { try Chin(unit: unit, origin: origin).sculpt(&scene, actor: scene.objects[body]!) }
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
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw PolyCoreError.invalidOperation("Metal required.")
        }
        let tracer = try MetalPathTracer(device: device)
        let width = Int(env["WIDTH"] ?? "896")!
        let n = Int(env["SAMPLES"] ?? "28")!
        func take(_ id: ObjectID, _ frame: Int, _ name: String) throws {
            var snap = scene
            snap.renderSettings.activeCameraID = id
            if id == side {
                // Hair would occlude the jaw in the profile diagnostic.
                if let hair = snap.objects.values.first(where: { $0.name.hasSuffix("• Flax") })?.id {
                    snap.objects[hair]!.renderVisible = false
                    snap.objects[hair]!.viewportVisible = false
                }
                let rig = snap.skeletons[snap.objects[body]!.kind.meshData!.skinBinding!.skeletonID]!
                let skull = try HumanBones(rig).head
                let pose = AnimationEvaluator.evaluate(
                    snapshot: snap, clipID: snap.renderSettings.activeClipID!, frame: frame)
                let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snap, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
                let axis = solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
                let center = axis.transformPoint(origin + V(0, 0.185, 0.296) * unit)
                snap.objects[id]!.transform = CameraMath.cameraWorldTransform(
                    eye: center + axis.transformDirection([0.376, 0.004, 0.016]), target: center,
                    up: axis.transformDirection([0, 1, 0]))
            }
            let p = evaluator.evaluate(snapshot: snap, frame: frame, quality: .full, aspectRatio: 0.8)
            precondition(!p.hasBlockingErrors && p.activeCamera.objectID == id)
            let f = try tracer.renderFrame(
                packet: p, width: width, height: width * 5 / 4,
                settings: .init(samplesPerPixel: n, maxBounces: 3, enableDenoiser: true))
            try f.pngData.write(to: dir.appendingPathComponent(name + ".png"))
            print(name, p.diagnostics.map(\.code))
            fflush(stdout)
        }
        if env["BASE"] == nil {
            try take(front, 0, "Front")
            try take(turn, 0, "Turn")
        }
        try take(side, 0, "Profile")
        if env["SAVE"] != nil {
            try take(hero, 0, "Portrait")
            try take(detail, 0, "Detail")
            try take(arc, 78, "Smile")
        }
    }
}
