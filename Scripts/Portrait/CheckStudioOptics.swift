import Foundation
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyMetal
import PolyStorage
import simd

typealias V = SIMD3<Double>
let arguments = CommandLine.arguments
guard arguments.count >= 4,
    ["check", "edit", "export", "coverage", "stills", "motion", "metal"].contains(arguments[3])
else { throw PolyCoreError.invalidOperation("Expected output directory, recipe, action and optional frames") }
let dir = URL(fileURLWithPath: arguments[1])
let fixture = URL(fileURLWithPath: arguments[2])
let action = arguments[3]
var recipe = try StudioCharacter.read(Data(contentsOf: fixture))
if arguments.contains("--idle") { recipe.motion = .idle }
var preview = StudioCharacter.Preview()
let source = try preview.prepare(recipe, animated: true)
// Older snapshots did not store portrait materials in the recipe.
let prior = try arguments.contains("--legacy") ? source.portraitScene() : source.scene
let body = source.bodyID
if let data = prior.objects[body]?.kind.meshData,
    data.materialSlots.contains(where: { $0.flatMap { prior.materials[$0]?.name.hasSuffix(" Lid lashes") } == true }
    )
{
    throw PolyCoreError.invalidOperation(
        "The product already supplies lashes. Use the pre-integration libraries for this A/B study.")
}
let after =
    try arguments.contains("--legacy")
    ? StudioOptics.apply(to: prior, bodyID: body) : StudioOptics.applyLashes(to: prior, bodyID: body)
guard let rig = prior.skeletons[source.skeletonID], let active = source.clipID, let clip = prior.clips[active],
    let blink = prior.objects[body]?.kind.meshData?.shapeKeys.first(where: { $0.name == "eyeBlinkLeft" })
else { throw PolyCoreError.invalidOperation("Expected a moving natural Studio character") }
let head = try HumanBones(rig).head
let frames = clip.startFrame...clip.endFrame
let weights = frames.map {
    AnimationEvaluator.evaluate(snapshot: prior, clipID: clip.id, frame: $0).shapeKeyWeights[blink.id] ?? 0
}
let peak = clip.startFrame + weights.firstIndex(of: weights.max()!)!
let scenes = [("before", prior), ("after", after)]
let unit = recipe.head * recipe.height
let data0 = prior.objects[body]!.kind.meshData!
let data1 = after.objects[body]!.kind.meshData!
let original = prior.meshes[data0.meshID]!
let joined = after.meshes[data1.meshID]!
let added = joined.vertices.dropFirst(original.vertexCount).map(\.id)
print("delta", added.count, joined.faceCount - original.faceCount, "layers", joined.uvLayers)
fflush(nil)
guard !added.isEmpty else { throw PolyCoreError.invalidOperation("No fitted lashes") }
print(recipe.name, clip.name, frames, clip.fps, "blink", peak, weights.max()!, "lashes", added.count / 18)
fflush(nil)
@MainActor func eyeCenter(_ frame: Int) throws -> V {
    let pose = AnimationEvaluator.evaluate(snapshot: prior, clipID: clip.id, frame: frame)
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: prior, pose: pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
    let shift = solved.jointWorldMatrices[head]! * rig.restWorldMatrices()[head]!.inverse
    let mark = FaceLandmarks.project(recipe.face, height: 1).rightEye
    return shift.transformPoint([0, recipe.height - mark.y * unit, 0.30 * unit])
}

func capture(_ image: CGImage, _ url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        throw PolyCoreError.invalidOperation("Cannot create output")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw PolyCoreError.invalidOperation("Cannot save PNG") }
}
let requested = arguments.dropFirst(4).filter { !["--legacy", "--idle"].contains($0) }
let ticks = requested.compactMap { Double($0) }
let samples = requested.compactMap { Int($0) }
guard requested.count == ticks.count,
    ticks.allSatisfy({
        $0 >= Double(frames.lowerBound) && $0 <= Double(frames.upperBound) && ($0 * 2).rounded() == ($0 * 2)
    }), action == "check" || samples.count == ticks.count,
    !samples.isEmpty || ["coverage", "motion", "check", "export"].contains(action)
else { throw PolyCoreError.invalidOperation("Use clip frames. Only check accepts half frames.") }

if action == "stills" || action == "motion" {
    let movie = action == "motion"
    let schedule = movie ? Array(frames) : samples
    for f in schedule {
        let center = try eyeCenter(f)
        let radius = movie ? V(0.315, 0.245, 0.30) * unit : V(0.265, 0.122, 0.20) * unit
        for (tag, scene) in scenes {
            let shot = try StudioSoftwarePreview.draw(
                scene, frame: f, azimuth: 0, region: BoundingBox3d(min: center - radius, max: center + radius),
                width: movie ? 448 : 820, height: movie ? 402 : 378)
            try capture(shot, dir.appending(path: tag + String(format: "-%03d.png", f - clip.startFrame)))
        }
    }
    try String(clip.fps).write(to: dir.appending(path: "fps"), atomically: true, encoding: .utf8)
}
let newIDs = Set(added)
if action == "check" {
    guard prior.objectOrder == after.objectOrder, prior.clips == after.clips, prior.skeletons == after.skeletons,
        prior.grooms == after.grooms, prior.grooms[body] == nil, prior.propertyAnimation == after.propertyAnimation
    else { throw PolyCoreError.invalidOperation("Changed rig") }
    var restored = after.objects
    var data = data1
    data.materialSlots.removeLast()
    for id in added { data.skinBinding?.vertexWeights[id] = nil }
    for k in data.shapeKeys.indices {
        data.shapeKeys[k].vertexDeltas = data.shapeKeys[k].vertexDeltas.filter { !newIDs.contains($0.key) }
    }
    restored[body]?.kind = .mesh(data)
    guard restored == prior.objects, original.uvLayers == joined.uvLayers,
        original.colorLayers == joined.colorLayers,
        original.vertices.elementsEqual(
            joined.vertices.prefix(original.vertexCount),
            by: { $0.id == $1.id && V(pgVec3d: $0.position) == V(pgVec3d: $1.position) }),
        original.edges.elementsEqual(
            joined.edges.prefix(original.edgeCount), by: { $0.id == $1.id && $0.v0 == $1.v0 && $0.v1 == $1.v1 }),
        original.faces.elementsEqual(
            joined.faces.prefix(original.faceCount),
            by: {
                $0.id == $1.id && $0.cornerStart == $1.cornerStart && $0.cornerCount == $1.cornerCount
                    && $0.materialSlot == $1.materialSlot
            }),
        original.corners.elementsEqual(
            joined.corners.prefix(original.cornerCount),
            by: {
                $0.id == $1.id && $0.vertexID == $1.vertexID && $0.edgeID == $1.edgeID && $0.flags == $1.flags
                    && $0.splitNormal.x == $1.splitNormal.x && $0.splitNormal.y == $1.splitNormal.y
                    && $0.splitNormal.z == $1.splitNormal.z
            })
    else { throw PolyCoreError.invalidOperation("Original body changed") }
    for layer in original.colorLayers {
        guard let a = original.cornerColors(layerID: layer.id), let b = joined.cornerColors(layerID: layer.id),
            b.starts(with: a)
        else { throw PolyCoreError.invalidOperation("Changed face paint") }
    }
    for layer in original.uvLayers {
        guard joined.uvCoordinates(layerID: layer.id)!.starts(with: original.uvCoordinates(layerID: layer.id)!)
        else { throw PolyCoreError.invalidOperation("Changed authored UVs") }
    }
    func slot(_ part: CharacterBody.Part) -> UInt32 {
        UInt32(
            data.materialSlots.firstIndex { id in
                id.flatMap { prior.materials[$0]?.name } == prior.objects[body]!.name + " " + part.title
            }!)
    }
    let groom = try StudioOptics.lashGroom(
        mesh: original, figure: prior.objects[body]!.figure!, skin: slot(.skin),
        eyeSlots: [slot(.eyes), slot(.eyeWhites), slot(.pupils)], slot: UInt32(data.materialSlots.count))!
    guard added.count == groom.guides.count * 18 else { throw PolyCoreError.invalidOperation("Incomplete lashes") }
    let repeated = try StudioOptics.applyLashes(to: after, bodyID: body)
    guard repeated.objects == after.objects, repeated.meshes[data.meshID] === joined else {
        throw PolyCoreError.invalidOperation("Duplicated eye geometry")
    }
    let file = dir.appending(path: "Optical.macpoly")
    _ = try PackageWriter().write(snapshot: after, to: file)
    let back = try PackageReader().read(at: file).snapshot
    guard !back.isReadOnly, back.objects == after.objects, back.grooms == after.grooms, back.clips == after.clips
    else { throw PolyCoreError.invalidOperation("Reopen mismatch") }

    let aEval = SceneEvaluator()
    let bEval = SceneEvaluator()
    for sample in (ticks.contains(Double(peak)) ? ticks : ticks + [Double(peak)]) {
        let f = Int(sample)
        let tick =
            clip.tick(atFrame: f)
            + (sample > Double(f) ? (clip.tick(atFrame: f + 1) - clip.tick(atFrame: f)) / 2 : 0)
        let a = aEval.evaluate(snapshot: prior, clipID: clip.id, tick: tick, quality: .full)
        let b = bEval.evaluate(snapshot: back, clipID: clip.id, tick: tick, quality: .full)
        for packet in [a, b] {
            guard !packet.hasBlockingErrors,
                packet.diagnostics.allSatisfy({
                    $0.severity != .warning
                        || $0.code == SurfacePreflight.limitCode
                            && $0.message.contains("lights hair along the strands")
                })
            else { throw PolyCoreError.invalidOperation(packet.diagnostics.map(\.message).joined(separator: ", ")) }
        }
        func mesh(_ packet: RenderPacket, _ id: ObjectID) -> MeshHandle {
            packet.meshes[packet.instances.first { $0.objectID == id }!.contentKey]!.meshHandle
        }
        let skin = mesh(b, body)
        let points = Dictionary(uniqueKeysWithValues: skin.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        let lashFaces = skin.faces.filter { $0.materialSlot == UInt32(data.materialSlots.count) }.count
        guard lashFaces == groom.guides.count * 30, added.allSatisfy({ points[$0]?.isFinite == true }) else {
            throw PolyCoreError.invalidOperation("Missing lash triangles")
        }
        var error = 0.0
        for (i, guide) in groom.guides.enumerated() {
            let v = guide.root.vertexIDs
            let w = guide.root.barycentric
            let anchor = points[v.x]! * w.x + points[v.y]! * w.y + points[v.z]! * w.z
            let base = i * 18
            let center = (points[added[base]]! + points[added[base + 1]]! + points[added[base + 2]]!) / 3
            error = max(error, simd_distance(anchor, center))
        }
        var count = 0
        for id in [body] + prior.objects.values.filter({ $0.garment != nil }).map(\.id) + prior.hair(on: body) {
            let x = mesh(a, id)
            let y = mesh(b, id)
            defer { withExtendedLifetime((x, y)) {} }
            let old = Dictionary(uniqueKeysWithValues: x.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
            let kept = y.vertices.filter { id != body || !newIDs.contains($0.id) }
            guard old.count == kept.count, kept.allSatisfy({ old[$0.id] == V(pgVec3d: $0.position) }) else {
                throw PolyCoreError.invalidOperation("Vertex or visibility changed on " + prior.objects[id]!.name)
            }
            guard x.faceCount + (id == body ? lashFaces : 0) == y.faceCount else {
                throw PolyCoreError.invalidOperation("Original face count changed")
            }
            count += old.count
        }
        print(
            "Exact vertices", sample, count, "lash faces", lashFaces, "anchor error", error, "vertex 20 visible",
            points[20] != nil)
        fflush(nil)
        guard error < 1e-9 else { throw PolyCoreError.invalidOperation("Detached lash") }
    }
}
if action == "coverage" {
    var control = after
    control.objects[body] = prior.objects[body]
    control.meshes[data0.meshID] = original
    let low = weights.indices.filter { weights[$0] > 0.001 }.map { $0 + clip.startFrame }
    let schedule = samples.isEmpty ? frames.filter { f in low.contains(where: { abs(f - $0) <= 1 }) } : samples
    guard !schedule.isEmpty else {
        throw PolyCoreError.invalidOperation("Specify a frame when no blink is present")
    }
    for f in schedule {
        let center = try eyeCenter(f)
        let radius = V(0.265, 0.122, 0.20) * unit
        var images = [Data]()
        for (tag, scene) in [("without-lashes", control), ("with-lashes", after)] {
            let shot = try StudioSoftwarePreview.draw(
                scene, frame: f, azimuth: 0, region: BoundingBox3d(min: center - radius, max: center + radius),
                width: 820, height: 378)
            guard shot.bitsPerPixel == 32, shot.bytesPerRow == 3280, let bytes = shot.dataProvider?.data else {
                throw PolyCoreError.invalidOperation("Missing preview")
            }
            images.append(bytes as Data)
            try capture(shot, dir.appending(path: tag + "-\(f).png"))
        }
        var changed = [0, 0]
        for k in 0..<(820 * 378) {
            if (0..<3).contains(where: { abs(Int(images[0][4 * k + $0]) - Int(images[1][4 * k + $0])) >= 8 }) {
                changed[(k % 820) / 410] += 1
            }
        }
        print("Lash coverage", f, weights[f - clip.startFrame], changed)
        fflush(nil)
        guard changed.min()! > 10 else {
            throw PolyCoreError.invalidOperation("No visible lashes on one or both sides")
        }
    }
}
if action == "edit" || action == "export" {
    guard !arguments.contains("--legacy") else {
        throw PolyCoreError.invalidOperation("Use an editable portrait recipe for insertion")
    }
    let base = DocumentSnapshot.makeEmpty()
    let made = try recipe.make(in: base)
    let inserted = try DocumentReducer.apply(command: made.command, to: base, selection: .init()).get().snapshot
    let id = made.bodyID
    let fitted = try StudioOptics.applyLashes(to: inserted, bodyID: id)
    let data = fitted.objects[id]!.kind.meshData!
    let mesh = fitted.meshes[data.meshID]!
    let count = inserted.meshes[data.meshID]!.vertexCount
    guard mesh.vertexCount == count + added.count else {
        throw PolyCoreError.invalidOperation("Missing inserted lashes")
    }
    if action == "export" {
        let export = try StudioDelivery.export(fitted, bodyID: id)
        print(export.report)
        try export.data.write(to: dir.appending(path: "Lashes.glb"))
    } else {
        let figure = fitted.objects[id]!.figure!
        var face = figure.face
        face[.eyeSpacing] = face[.eyeSpacing] > 0 ? -0.42 : 0.42
        face[.eyeHeight] = face[.eyeHeight] > 0 ? -0.16 : 0.16
        let changed = try DocumentReducer.apply(
            command: fitted.faceCommand(face, on: id), to: fitted, selection: .init()
        ).get().snapshot
        let moved = changed.meshes[data.meshID]!
        let old = try figure.body.make(name: "Figure")
        let originalPoints = Dictionary(
            uniqueKeysWithValues: mesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        var moves = Dictionary(
            uniqueKeysWithValues: moved.vertices.map { ($0.id, V(pgVec3d: $0.position) - originalPoints[$0.id]!) })
        let before = data.shapeKeys
        var edited = changed.objects[id]!.kind.meshData!.shapeKeys
        var was = Dictionary(uniqueKeysWithValues: before.map { ($0.name, $0.vertexDeltas) })
        var will = Dictionary(uniqueKeysWithValues: edited.map { ($0.name, $0.vertexDeltas) })
        try StudioLashRefit.refit(
            mesh, slot: UInt32(data.materialSlots.count - 1), before: old.mesh, moves: &moves, was: &was,
            will: &will)
        let ids = mesh.vertices.dropFirst(count).map(\.id)
        for k in edited.indices {
            let name = edited[k].name
            for vertex in ids {
                let d = (will[name]![vertex] ?? .zero) - (was[name]![vertex] ?? .zero)
                if d != .zero { edited[k].vertexDeltas[vertex, default: .zero] += d }
            }
        }
        // The host integrates the hook before rebuilding. Here the public
        // command already moved the base and updated its face paint.
        let lashIDs = Set(ids)
        let places = moved.vertices.map { v in
            V(pgVec3d: v.position) + (lashIDs.contains(v.id) ? (moves[v.id] ?? .zero) : .zero)
        }
        let fixed = try moved.rebuildingWithPositions(places).get()
        let cmd = DocumentCommand.batch(
            commands: [
                .replaceMesh(meshID: data.meshID, newMesh: fixed, label: "Refit"),
                .setShapeKeys(objectID: id, keys: edited, label: "Refit"),
            ], label: "Refit")
        let final = try DocumentReducer.apply(command: cmd, to: changed, selection: .init()).get().snapshot
        let file = dir.appending(path: "Edited.macpoly")
        _ = try PackageWriter().write(snapshot: final, to: file)
        let reopened = try PackageReader().read(at: file).snapshot
        guard reopened.objects == final.objects else {
            throw PolyCoreError.invalidOperation("Edited reopen failed")
        }
        let rest = Dictionary(uniqueKeysWithValues: old.mesh.corners.map { ($0.id, $0.vertexID) })
        let index = try old.mesh.makeSurfaceIndex().get()
        for f in samples {
            let packet = SceneEvaluator().evaluate(snapshot: reopened, frame: f, quality: .full)
            guard !packet.hasBlockingErrors else { throw PolyCoreError.invalidOperation("Edited preview failed") }
            let model = packet.meshes[packet.instances.first { $0.objectID == id }!.contentKey]!.meshHandle
            let pos = Dictionary(uniqueKeysWithValues: model.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
            var error = 0.0
            for i in stride(from: 0, to: ids.count, by: 18) {
                let root = ids[i..<(i + 3)]
                let p = root.reduce(V.zero) { $0 + originalPoints[$1]! } / 3
                let hit = index.nearest(to: p, maxDistance: 0.0001)!
                var anchor = V.zero
                for j in 0..<3 { anchor += pos[rest[hit.cornerIDs[j]]!]! * hit.barycentric[j] }
                let center = root.reduce(V.zero) { $0 + pos[$1]! } / 3
                error = max(error, simd_distance(center, anchor))
            }
            print(
                "Edited", f, "maximum gap", error, "root shift",
                ids.compactMap { moves[$0].map { simd_length($0) } }.max()!)
            fflush(nil)
            guard error < 1e-8 else { throw PolyCoreError.invalidOperation("Edited lash gap") }
        }
    }
}

if action == "metal" {
    guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
        throw PolyCoreError.invalidOperation("Hardware ray tracing required")
    }
    let tracer = try MetalPathTracer(device: device)
    for frame in samples {
        let center = try eyeCenter(frame)
        let size = unit / 0.23
        let camera = SceneObject(
            name: "Optical review", collectionID: prior.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: center + V(0, 0, 0.58 * size), target: center),
            kind: .camera(.init(projection: .perspective(focalLengthMM: 154), nearClip: 0.01, farClip: 4)))
        func softbox(_ label: String, _ location: V, _ width: Double, _ height: Double, _ power: Double)
            -> SceneObject
        {
            SceneObject(
                name: label, collectionID: prior.rootCollectionID,
                transform: CameraMath.cameraWorldTransform(eye: center + location * size, target: center),
                kind: .light(
                    LightData(
                        kind: .area(width: width * size, height: height * size), color: .one, intensity: power,
                        castsShadows: true)))
        }
        let stage = [
            camera, softbox("Key", [-0.38, 0.20, 0.57], 0.47, 0.38, 7),
            softbox("Fill", [0.48, 0.095, 0.56], 0.55, 0.62, 2.5),
        ]
        var matched: EvaluatedCamera?
        for (tag, base) in scenes {
            var scene = base
            for item in stage {
                scene.objects[item.id] = item
                scene.objectOrder.append(item.id)
                scene.collections[scene.rootCollectionID]?.objectIDs.append(item.id)
            }
            scene.renderSettings.activeCameraID = camera.id
            scene.environment = EnvironmentSettings(
                backgroundColor: [0.045, 0.052, 0.063], exposureStops: -0.6, ambientIntensity: 0.10)
            scene.calibratedLighting = true
            scene.realisticSurfaces = true
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame, quality: .full, aspectRatio: 2)
            let issues = packet.diagnostics.filter { $0.severity == .warning }
            for note in issues { print(note.code, note.message) }
            guard !packet.hasBlockingErrors,
                issues.allSatisfy({
                    $0.code == SurfacePreflight.limitCode && $0.message.contains("lights hair along the strands")
                }),
                packet.activeCamera.objectID == camera.id, matched == nil || matched == packet.activeCamera
            else {
                throw PolyCoreError.invalidOperation(
                    "Review camera or diagnostics: " + packet.diagnostics.map(\.message).joined(separator: ", "))
            }
            matched = packet.activeCamera
            let output = try tracer.renderFrame(
                packet: packet, width: 576, height: 288,
                settings: .init(samplesPerPixel: 32, maxBounces: 4, enableDenoiser: true))
            guard output.usedHardwareRayTracing, output.samplesRendered == 32, output.width == 576,
                output.height == 288
            else {
                throw PolyCoreError.invalidOperation("Incomplete render")
            }
            print("Metal", tag, frame, output.renderTimeMilliseconds)
            fflush(nil)
            try output.pngData.write(to: dir.appending(path: tag + "-\(frame).png"))
        }
    }
}
