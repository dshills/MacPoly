import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

// An isolated hair pass on the saved eye study. Make no new Studio figure.
@main struct GossamerPortrait {
    // In thousandths of Iona's head height, before skinning and animation.
    // Exclude vertices shared with eyes, lips or other non-skin surfaces.
    static func contours(_ scene: inout DocumentSnapshot) throws {
        guard var actor = scene.objects.values.first(where: { $0.figure != nil }),
            var body = actor.kind.meshData, let mesh = scene.meshes[body.meshID]
        else { throw PolyCoreError.invalidOperation("Missing Iona head.") }
        var skin = Set<UInt64>()
        var locked = Set<UInt64>()
        let corners = mesh.corners
        for face in mesh.faces {
            for j in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                let id = corners[j].vertexID
                if face.materialSlot == 0 { skin.insert(id) } else { locked.insert(id) }
            }
        }
        skin.subtract(locked)
        let unit = 0.2408 / 1000
        var jaw = [UInt64: V]()
        var nose = [UInt64: V]()
        for v in mesh.vertices where skin.contains(v.id) {
            let p = (V(pgVec3d: v.position) - V(0, 1.4792, 0)) / unit
            let x = abs(p.x), y = p.y, z = p.z
            let pad = ease(169, 99, y) * ease(4, 63, y) * ease(182, 307, z) * ease(167, 56, x)
            let line = ease(33, 183, x) * ease(282, 218, x) * ease(-68, 89, z)
                * ease(352, 213, z) * ease(58, 144, y) * ease(288, 151, y)
            if pad + line > 0 {
                let throat = ease(77, 22, y) * ease(18, 45, y) * ease(182, 205, z) * ease(276, 217, z) * ease(130, 70, x)
                let dz = pad * (18 + 1.2 * bell((y - 121) / 29)) - 13 * throat
                jaw[v.id] = V(p.x * 0.008 * line, -2 * pad - 13 * line, dz) * unit
            }
            let bridge = ease(281, 303, y) * ease(485, 436, y) * ease(75, 46, x) * ease(360, 393, z)
            if bridge > 0 {
                let tip = bell((y - 341) / 49) * bell(x / 33)
                let wing = bell((x - 42) / 15) * bell((y - 323) / 29)
                let dz = 14 * tip + 5 * bell((y - 385) / 45) * bell(x / 29) - 5 * wing
                let dy = 6 * tip + 5 * bell((y - 315) / 17) * bell((x - 28) / 14)
                nose[v.id] = V(p.x * 0.04 * tip, dy, dz) * (unit * bridge)
            }
        }
        precondition(!jaw.isEmpty && !nose.isEmpty && Set(jaw.keys).isDisjoint(with: nose.keys))
        body.shapeKeys.append(ShapeKey(name: "Jaw contour", weight: 1, vertexDeltas: jaw))
        body.shapeKeys.append(ShapeKey(name: "Nose projection", weight: 1, vertexDeltas: nose))
        actor.kind = .mesh(body)
        scene.objects[actor.id] = actor
        print("Profile vertices", jaw.count, nose.count)
    }

    // The front plate contains the edge of the hair and the background
    // beside the jaw. Fade that strip to the surrounding skin pigment.
    static func jawSurface(_ scene: inout DocumentSnapshot, _ body: MeshObjectData) throws {
        guard let slot = body.materialSlots[0], let map = scene.materials[slot]?.baseColorTexture,
            let source = scene.images[map.imageID], source.name == "Pearl • lids",
            let image = ColorService.decodeRGBA8(data: source.encodedBytes, isSRGB: true)
        else { throw PolyCoreError.invalidOperation("Missing Iona complexion.") }
        let n = image.width, m = image.height
        var b = image.bytes
        for j in 0..<m {
            let v = 800 * (1 - (Double(j) + 0.5) / Double(m))
            guard v < 345 else { continue }
            for i in 0..<n {
                let x = ((Double(i) + 0.5) / Double(n) - 0.5) * 800
                let border = 101 + max(v - 110, 0) * 0.67
                let w = ease(border, border + 48, abs(x)) * ease(345, 243, v)
                guard w > 0 else { continue }
                let a = 4 * (j * n + i)
                let pigment = V(Double(b[a]), Double(b[a + 1]), Double(b[a + 2])) / 255
                let grain = sin(2.9 * x + v * 2.1) * cos(2.11 * v - 3.77 * x) + sin(3.59 * v + cos(2.71 * x))
                let c = mix(pigment, V(0.99, 0.963, 0.952) + V(repeating: 0.018 * grain), w)
                for ch in 0...2 { b[a + ch] = UInt8(clamp(c[ch]) * 255 + 0.5) }
            }
        }
        let data = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(b), width: n, height: m, isSRGB: true).get()
        let result = ImageResource(name: "Pearl • clean jaw", format: .png, width: n, height: m, encodedBytes: data)
        scene.images[result.id] = result
        scene.materials[slot]!.baseColorTexture?.imageID = result.id
    }

    // Move the vermilion and its supporting loops together along head Z.
    // A continuous falloff across the mouth seam keeps the existing smile.
    static func lipProjection(_ scene: inout DocumentSnapshot) throws {
        guard var actor = scene.objects.values.first(where: { $0.figure != nil }),
            var body = actor.kind.meshData, let mesh = scene.meshes[body.meshID],
            body.shapeKeys.suffix(2).map(\.name) == ["Jaw contour", "Nose projection"]
        else { throw PolyCoreError.invalidOperation("Expected the Cascade profile study.") }
        var surface = Set<UInt64>()
        let corners = mesh.corners
        for face in mesh.faces where [0, 6, 11].contains(face.materialSlot) {
            for j in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                surface.insert(corners[j].vertexID)
            }
        }
        let unit = 0.2408 / 1000
        var offsets = [UInt64: V]()
        for v in mesh.vertices where surface.contains(v.id) {
            let p = (V(pgVec3d: v.position) - V(0, 1.4792, 0)) / unit
            let width = ease(102, 25, abs(p.x))
            let roll = ease(142, 186, p.y) * ease(286, 240, p.y)
            let depth = ease(319, 374, p.z)
            let weight = width * roll * depth
            guard weight > 0 else { continue }
            let travel = 1.95 + 0.55 * ease(194, 235, p.y)
            offsets[v.id] = V(0, 0, 0.001 * travel * weight)
        }
        precondition(!offsets.isEmpty)
        body.shapeKeys.append(ShapeKey(name: "Lip projection", weight: 0.8, vertexDeltas: offsets))
        actor.kind = .mesh(body)
        scene.objects[actor.id] = actor
        print("Lip projection", offsets.count, "vertices")
    }

    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw PolyCoreError.invalidOperation("Usage: gossamerpass <source folder> <output folder>")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        let env = ProcessInfo.processInfo.environment
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lips = env["LIPS"] == "1"
        let before = try PackageReader().read(at: root.appendingPathComponent("Iona.macpoly")).snapshot
        guard let old = before.objects.values.first(where: { $0.name.hasSuffix("• Flax") }),
            let hair = old.kind.meshData, hair.skinBinding?.vertexWeights.count == (lips ? 791996 : 603104),
            let face = before.objects.values.first(where: { $0.figure != nil }),
            let body = face.kind.meshData, before.meshes[body.meshID]?.vertexCount == 39170,
            body.shapeKeys.contains(where: { $0.name == "Lid clearance" })
        else { throw PolyCoreError.invalidOperation("Expected the fitted Iona eye study.") }
        var scene = before
        if lips {
            try lipProjection(&scene)
        } else if env["BASE"] == nil {
            var hairBuilder = Flax(unit: 0.2408, origin: V(0, 1.4792, 0), swept: true, fine: true,
                asymmetrical: env["CASCADE"] == "1")
            try hairBuilder.style(&scene)
        }
        if !lips && env["CONTOUR"] == "1" {
            try contours(&scene)
            try jawSurface(&scene, body)
        }
        guard let slot = body.materialSlots.first ?? nil, let expectedSkin = scene.materials[slot],
            let originalSkin = before.materials[slot], let originalImage = originalSkin.baseColorTexture?.imageID
        else { throw PolyCoreError.invalidOperation("Missing Iona skin binding.") }
        let expectedFace = scene.objects[face.id]
        if env["SAVE"] != nil {
            let package = dir.appendingPathComponent("Iona.macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: package)
            let reopened = try PackageReader().read(at: package).snapshot
            precondition(reopened.semanticHash() == scene.semanticHash())
            scene = reopened
        }
        precondition(before.clips == scene.clips && before.skeletons == scene.skeletons)
        precondition(before.renderSettings == scene.renderSettings && before.environment == scene.environment)
        precondition(before.objectOrder == scene.objectOrder && before.meshes.keys == scene.meshes.keys)
        for (id, obj) in before.objects where id != old.id {
            precondition(scene.objects[id] == (id == face.id ? expectedFace : obj))
        }
        var restored = scene.objects[face.id]!
        var figure = restored.kind.meshData!
        if !lips && env["CONTOUR"] == "1" { figure.shapeKeys.removeLast(2) }
        if lips {
            figure.shapeKeys.removeLast()
            precondition(scene.objects[old.id] == old && scene.materials == before.materials)
            precondition(scene.meshes[hair.meshID]?.contentHashHex == before.meshes[hair.meshID]?.contentHashHex)
        }
        restored.kind = .mesh(figure)
        precondition(restored == face)
        for (id, mesh) in before.meshes where id != hair.meshID {
            precondition(mesh.contentHashHex == scene.meshes[id]?.contentHashHex)
        }
        for (id, mat) in before.materials where !hair.materialSlots.contains(id) {
            precondition(scene.materials[id] == (id == slot ? expectedSkin : mat))
        }
        var restoredSkin = expectedSkin
        restoredSkin.baseColorTexture?.imageID = originalImage
        precondition(restoredSkin == originalSkin)
        print("Verified original face, non-hair meshes and materials, rig and animation")
        fflush(stdout)
        if env["SAVE_ONLY"] != nil { return }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw PolyCoreError.invalidOperation("Metal required.")
        }
        let tracer = try MetalPathTracer(device: device)
        let evaluator = SceneEvaluator()
        let width = Int(env["WIDTH"] ?? "640")!
        let samples = Int(env["SAMPLES"] ?? "32")!
        let shots = env["SHOTS"]?.split(separator: ",")
        func take(_ tag: String, _ frame: Int, _ name: String) throws {
            if let shots, !shots.contains(Substring(name)) { return }
            guard let camera = scene.objects.values.first(where: {
                $0.name.hasPrefix(tag) && $0.kind.meshData == nil
            }) else { throw PolyCoreError.invalidOperation("Missing portrait camera " + tag) }
            var snap = scene
            snap.renderSettings.activeCameraID = camera.id
            let p = evaluator.evaluate(snapshot: snap, frame: frame, quality: .full, aspectRatio: 0.8)
            precondition(!p.hasBlockingErrors && p.activeCamera.objectID == camera.id)
            let film = try tracer.renderFrame(
                packet: p, width: width, height: width * 5 / 4,
                settings: .init(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: true))
            try film.pngData.write(to: dir.appendingPathComponent(name + ".png"))
            print(name, p.diagnostics.map(\.code))
            fflush(stdout)
        }
        if lips || env["CASCADE"] == "1" { try take("07 ", 0, "Side") }
        try take("01 ", 0, "Front")
        try take("02 ", 0, "Turn")
        if !lips && env["CASCADE"] != "1" { try take("07 ", 0, "Side") }
        try take("06 ", 0, "Portrait")
        try take("04 ", 0, "Detail")
        try take("05 ", 36, "Blink")
        try take("05 ", 78, "Smile")
        try take("07 ", 78, "SideSmile")
    }
}
