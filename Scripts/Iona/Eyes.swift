import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

// Local rest-space adjustment for the high detail Iona portrait.
// Distances in the mask are thousandths of Iona's head height.
struct EyeStudy {
    let origin: V
    let unit: Double

    func sculpt(_ scene: inout DocumentSnapshot, _ body: MeshObjectData) throws {
        guard let mesh = scene.meshes[body.meshID], mesh.vertexCount == 39170,
            body.materialSlots.count == 14,
            let sk = body.materialSlots[0], let iris = body.materialSlots[5],
            let whites = body.materialSlots[8], let lashes = body.materialSlots[13]
        else { throw PolyCoreError.invalidOperation("Expected Iona's Silk portrait.") }
        var optical = Set<UInt64>()
        var lash = Set<UInt64>()
        var skin = Set<UInt64>()
        let corners = mesh.corners
        let vertices = mesh.vertices
        for face in mesh.faces {
            for j in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) {
                let id = corners[j].vertexID
                switch face.materialSlot {
                case 0, 10: skin.insert(id)
                case 5, 8, 9: optical.insert(id)
                case 13: lash.insert(id)
                default: break
                }
            }
        }
        var points = vertices.map { V(pgVec3d: $0.position) }
        var moved = 0
        for i in vertices.indices {
            let id = vertices[i].id
            let q = (points[i] - origin) * (1000 / unit)
            let x = abs(q.x)
            let y = q.y
            var offset = 0.0
            if optical.contains(id) {
                // Move the cornea and iris forward as a unit. Roll off at
                // the temporal side so the globe stays inside the outer canthus.
                offset = 16.8 - 9.2 * ease(168, 212, x)
            } else if lash.contains(id) || skin.contains(id) {
                guard x > 36, x < 281, y > 400, y < 608, q.z > 195 else { continue }
                let core =
                    ease(36, 101, x) * ease(281, 199, x) * ease(400, 471, y) * ease(608, 530, y)
                    * ease(195, 282, q.z)
                let socket = 1 - 0.40 * ease(336, 362, q.z) * ease(109, 61, x)
                // Stay off the bridge and wings from the preceding nose pass.
                offset = 15.9 * core * socket * ease(54, 73, x) * ease(418, 443, y)
                if lash.contains(id) {
                    offset = 15.9 * ease(36, 101, x) * ease(281, 199, x) * socket
                }
            }
            if offset != 0 {
                points[i].z += unit * offset * 0.001
                moved += 1
            }
        }
        // Keep lash roots in the lid. Narrow the tips a little and let
        // neighboring hairs group together instead of spacing them evenly.
        let fringe = vertices.indices.filter { lash.contains(vertices[$0].id) }
        precondition(fringe.count == 2016)
        for base in stride(from: 0, to: fringe.count, by: 18) {
            let root = points[fringe[base]]
            let side = root.x < 0 ? -1.0 : 1.0
            let x = abs(root.x) / unit
            let near = ease(0.162, 0.078, x)
            let seed = Double(base / 18)
            let turn = 0.007 * sin(seed * 1.28) + 0.003 * cos(seed * 7.13)
            for r in 1...5 {
                let f = Double(r) / 5
                let ids = fringe[(base + r * 3)..<(base + r * 3 + 3)]
                let c = ids.reduce(V.zero) { $0 + points[$1] } / 3
                let flare = 0.007 * ease(0.091, 0.179, x)
                let v = V(side * (turn + flare), -0.006 * near + 0.004 * sin(seed * 1.42), -0.004 * near)
                for j in ids {
                    points[j] += (c - points[j]) * (0.27 * f) + v * (unit * f * f)
                }
            }
        }
        guard let shaped = mesh.deformed(to: points),
            shaped.vertices.map(\.id) == vertices.map(\.id),
            shaped.corners.map(\.vertexID) == corners.map(\.vertexID)
        else { throw PolyCoreError.invalidOperation("Unexpected eye topology change.") }
        scene.meshes[body.meshID] = shaped
        print("Eyes", optical.count, "lashes", lash.count, "affected", moved)
        scene.materials[whites]!.baseColorFactor = SIMD4(0.495, 0.485, 0.472, 1)
        scene.materials[iris]!.baseColorFactor = SIMD4(0.191, 0.266, 0.312, 1)
        scene.materials[lashes]!.baseColorFactor = SIMD4(0.027, 0.014, 0.011, 1)
        try soften(&scene, sk)
    }
    // Linear morphs pull the upper lid through the cornea during partial closure.
    // Support the crease on its way over the dome without changing the globe,
    // the lash margin at rest, or the original keyed expressions.
    func fitBlink(_ scene: inout DocumentSnapshot, on id: ObjectID) throws {
        guard var actor = scene.objects[id], var body = actor.kind.meshData,
            let mesh = scene.meshes[body.meshID], let cid = scene.renderSettings.activeClipID,
            var clip = scene.clips[cid], clip.name == "Iona Idle"
        else { throw PolyCoreError.invalidOperation("Missing Iona Idle.") }
        let lids = body.shapeKeys.filter { ["eyeBlinkLeft", "eyeBlinkRight"].contains($0.name) }
        guard lids.count == 2 else { throw PolyCoreError.invalidOperation("Expected two lid shapes.") }
        var support = [UInt64: V]()
        for v in mesh.vertices {
            let q = (V(pgVec3d: v.position) - origin) * (1000 / unit)
            let x = abs(q.x)
            guard x > 66, x < 205, q.y > 495, q.y < 594, q.z > 290 else { continue }
            let descent = lids.map { -($0.vertexDeltas[v.id]?.y ?? 0) * 1000 / unit }.max()!
            guard descent > 0 else { continue }
            let span = ease(66, 112, x) * ease(205, 155, x)
            let mask = span * ease(290, 333, q.z) * ease(495, 518, q.y) * ease(594, 552, q.y)
            let rise = 6 + 7 * ease(524, 535, q.y)
            support[v.id] = V(0, 0, unit * 0.001 * rise * mask)
        }
        guard !support.isEmpty else { throw PolyCoreError.invalidOperation("Missing lid motion.") }
        let arc = ShapeKey(name: "Lid clearance", vertexDeltas: support)
        body.shapeKeys.append(arc)
        actor.kind = .mesh(body)
        scene.objects[id] = actor
        // This specific take closes over frames 32–36 and reopens over 37–42.
        let keys = (32...42).map { frame -> Keyframe in
            let t = frame <= 36 ? Double(frame - 32) / 4 : Double(42 - frame) / 5
            return Keyframe(tick: TimeClock.frameToTicks(frame: frame, fps: clip.fps),
                value: .scalar(4 * t * (1 - t)))
        }
        clip.tracks.append(AnimationTrack(target: .shapeKeyWeight(id, arc.id), keyframes: keys))
        scene.clips[cid] = clip
        print("Lid clearance", support.count)
    }
    private func soften(_ scene: inout DocumentSnapshot, _ sk: MaterialID) throws {
        guard let tex = scene.materials[sk]?.baseColorTexture, let source = scene.images[tex.imageID],
            let image = ColorService.decodeRGBA8(data: source.encodedBytes, isSRGB: true)
        else { throw PolyCoreError.invalidOperation("Missing complexion.") }
        var bytes = image.bytes
        let w = image.width
        let h = image.height
        for j in 0..<h {
            let y = 800 * (1 - (Double(j) + 0.5) / Double(h))
            if y < 421 || y > 571 { continue }
            for i in 0..<w {
                let x = abs(800 * ((Double(i) + 0.5) / Double(w) - 0.5))
                guard x > 35, x < 251 else { continue }
                let e = (x - 132) / 62
                let top = 501 + 8 * e + 23 * sqrt(max(0, 1 - e * e))
                let inner = bell((x - 76) / 23) * bell((y - 499) / 29)
                let upper = bell((x - 143) / 77) * bell((y - 524) / 32)
                let lower = bell((x - 128) / 76) * bell((y - 469) / 25)
                let fall = ease(421, 458, y) * ease(571, 543, y) * ease(54, 72, x) * ease(251, 214, x)
                let liner = bell((y - top) / 3.2) * ease(76, 100, x) * ease(206, 180, x)
                let lift = (0.405 * inner + 0.13 * upper + 0.08 * lower) * fall * (1 - 0.52 * liner)
                if lift < 0.00001 { continue }
                let a = (j * w + i) * 4
                let old = V(Double(bytes[a]), Double(bytes[a + 1]), Double(bytes[a + 2])) / 255
                let c = mix(old, V(0.988, 0.952, 0.937), lift)
                for k in 0...2 { bytes[a + k] = UInt8(clamp(c[k]) * 255 + 0.5) }
            }
        }
        let data = try MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data(bytes), width: w, height: h, isSRGB: true
        ).get()
        let img = ImageResource(
            name: "Pearl • lids", format: .png, width: w, height: h, encodedBytes: data)
        scene.images[img.id] = img
        scene.materials[sk]!.baseColorTexture?.imageID = img.id
    }
}

@main struct EyePortrait {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw PolyCoreError.invalidOperation("Usage: eyepass <study folder> <output folder>")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let dir = URL(fileURLWithPath: CommandLine.arguments[2])
        let env = ProcessInfo.processInfo.environment
        let draft = try StudioCharacter.read(
            Data(contentsOf: root.appendingPathComponent("Iona.mpcharacter")))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var scene = try PackageReader().read(at: root.appendingPathComponent("Silk/Iona.macpoly"))
            .snapshot
        let baseline = scene
        guard let body = scene.objects.values.first(where: { $0.figure != nil })?.id else {
            throw PolyCoreError.invalidOperation("No figure in the portrait.")
        }
        func camera(_ tag: String) throws -> ObjectID {
            guard
                let shot = scene.objects.values.first(where: {
                    $0.name.hasPrefix(tag) && $0.kind.meshData == nil
                })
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
        if env["BASE"] == nil {
            let study = EyeStudy(origin: origin, unit: unit)
            try study.sculpt(&scene, scene.objects[body]!.kind.meshData!)
            try study.fitBlink(&scene, on: body)
        }
        // Use identical hair and cameras for the before and after views.
        var flax = Flax(unit: unit, origin: origin, swept: true)
        try flax.style(&scene)
        let rig = scene.skeletons[scene.objects[body]!.kind.meshData!.skinBinding!.skeletonID]!
        let skull = try HumanBones(rig).head
        let pose = AnimationEvaluator.evaluate(
            snapshot: scene, clipID: scene.renderSettings.activeClipID!, frame: 0)
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
        let axis = solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
        let target = axis.transformPoint(origin + V(0, 0.22, -0.049) * unit)
        let angle = 71.5 * Double.pi / 180
        let cameraTransform = CameraMath.cameraWorldTransform(
            eye: target + axis.transformDirection([0.747 * sin(angle), 0.021, 0.747 * cos(angle)]),
            target: target, up: axis.transformDirection([0, 1, 0]))
        let profile = SceneObject(
            name: "07   Silhouette", collectionID: scene.rootCollectionID, transform: cameraTransform,
            kind: scene.objects[side]!.kind)
        scene.objects[profile.id] = profile
        scene.objectOrder.append(profile.id)
        scene.collections[scene.rootCollectionID]!.objectIDs.append(profile.id)
        if env["SAVE"] != nil {
            let url = dir.appendingPathComponent("Iona.macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: url)
            let restored = try PackageReader().read(at: url).snapshot
            precondition(restored.semanticHash() == scene.semanticHash())
            precondition(
                restored.clips == scene.clips && restored.skeletons == baseline.skeletons
                    && restored.objects == scene.objects)
            scene = restored
            print("Reopened with verified figure, rig, shapes and clip")
        }
        if env["SAVE_ONLY"] != nil { return }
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
                // Hair would occlude the cheek in the profile diagnostic.
                if let hair = snap.objects.values.first(where: { $0.name.hasSuffix("• Flax") })?.id {
                    snap.objects[hair]!.renderVisible = false
                    snap.objects[hair]!.viewportVisible = false
                }
                let center = axis.transformPoint(origin + V(0, 0.50, 0.331) * unit)
                snap.objects[id]!.transform = CameraMath.cameraWorldTransform(
                    eye: center + axis.transformDirection([0.416, 0.000, 0.061]), target: center,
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
        try take(profile.id, 0, "Side")
        try take(front, 0, "Front")
        try take(turn, 0, "Turn")
        try take(detail, 0, "Detail")
        try take(hero, 0, "Portrait")
        try take(side, 0, "Profile")
        try take(arc, 36, "Blink")
        try take(arc, 78, "Smile")
    }
}
