import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal
import Metal
import simd

typealias V = SIMD3<Double>

// Portrait Studio frames a head object and two eye targets. Studio performers
// instead have one skinned body. Measure an evaluated head in a temporary
// scene, then apply exactly the same lights and lens to both full characters.
func stage(_ scene: DocumentSnapshot, frame: Int, view: PortraitView,
           source: StudioCharacter.Preview.FrameSource, draft: StudioCharacter) throws -> (PortraitStagePlan, [SceneObject]) {
    let rig = scene.skeletons[source.skeletonID]!
    let head = try HumanBones(rig).head
    let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: source.clipID, frame: frame)
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
    let shift = solved.jointWorldMatrices[head]! * rig.restWorldMatrices()[head]!.inverse
    let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame, quality: .full)
    func instance(_ id: ObjectID) throws -> (MeshHandle, RenderInstance) {
        guard let item = packet.instances.first(where: { $0.objectID == id }),
              let mesh = packet.meshes[item.contentKey]?.meshHandle else {
            throw PolyCoreError.invalidOperation("Missing evaluated portrait surface.")
        }
        return (mesh, item)
    }
    let (mesh, body) = try instance(source.bodyID)
    defer { withExtendedLifetime(mesh) {} }
    let unit = draft.height * draft.head
    let center = V(0, draft.height - unit * 0.5, 0)
    let local = shift.inverse * body.worldMatrix
    let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, local.transformPoint(V(pgVec3d: $0.position))) })
    let eyes = body.materialSlots.firstIndex { id in
        id.flatMap { scene.materials[$0]?.name } == body.name + " Eyes"
    }
    var faces = [UInt64](), iris = Set<UInt64>()
    for face in mesh.faces {
        let start = Int(face.cornerStart)
        let ids = mesh.corners[start..<(start + Int(face.cornerCount))].map(\.vertexID)
        if Int(face.materialSlot) == eyes { iris.formUnion(ids) }
        if ids.allSatisfy({ simd_distance(points[$0]!, center) < 0.65 * unit }) {
            faces.append(face.id)
        }
    }
    // The crop is already posed. Return it to head space before parenting,
    // otherwise the change of pose would be applied twice during framing.
    let crop = try mesh.separateFaces(faceIDs: faces).get().separated.applyTransform(local).get().mesh
    let targets = try [true, false].map { left -> SceneObject in
        let samples = iris.sorted().compactMap { points[$0] }.filter { ($0.x > 0) == left }
        guard !samples.isEmpty else { throw PolyCoreError.invalidOperation("Missing Studio iris.") }
        let aim = shift.transformPoint(samples.reduce(.zero, +) / Double(samples.count))
        return SceneObject(name: left ? "Left iris" : "Right iris", collectionID: scene.rootCollectionID,
                           transform: .init(translation: aim), kind: .empty)
    }
    var support = scene
    let subject = SceneObject(name: "Posed head", collectionID: scene.rootCollectionID,
                              transform: try Transform.decompose(matrix: shift), kind: .mesh(.init(meshID: crop.meshID)))
    support.meshes[crop.meshID] = crop
    var items = targets + [subject]
    for id in scene.hair(on: source.bodyID) {
        let (hair, node) = try instance(id)
        let relative = try Transform.decompose(matrix: shift.inverse * node.worldMatrix)
        support.meshes[hair.meshID] = hair
        items.append(SceneObject(id: id, name: node.name, collectionID: scene.rootCollectionID, parentID: subject.id,
                                 transform: relative, kind: .mesh(.init(meshID: hair.meshID))))
    }
    support.objects = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    support.objectOrder = items.map(\.id)
    support.collections[scene.rootCollectionID]?.objectIDs = support.objectOrder
    let plan = try StudioStageBuilder.portrait(for: support, subject: subject.id, leftEye: targets[0].id,
        rightEye: targets[1].id, view: view, rimLit: true, muteOtherLights: false) { base, _ in base }
    return (plan, targets)
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let draft = try StudioCharacter.read(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
var preview = StudioCharacter.Preview()
var plain = draft
plain.portraitMaterials = nil
let source = try preview.prepare(plain, animated: true)
let enhanced = try source.portraitScene()
let checkOnly = CommandLine.arguments.contains("--stage-check")
let tracer: MetalPathTracer?
if checkOnly {
    tracer = nil
} else {
    guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
        throw PolyCoreError.invalidOperation("Metal ray tracing required.")
    }
    tracer = try MetalPathTracer(device: device)
}
let clip = source.scene.clips[source.clipID!]!
let settings: [(Int, PortraitView)] = draft.motion == .jump ? [(8, .front), (21, .threeQuarter)] :
    [(16, .front), (38, .threeQuarter)]
for (f, view) in settings where f <= clip.endFrame {
    let (plan, targets) = try stage(enhanced, frame: f, view: view, source: source, draft: draft)
    var matched: EvaluatedCamera?
    for (name, original) in [("original", source.scene), ("portrait", enhanced)] {
        var scene = original
        for target in targets {
            scene.objects[target.id] = target
            scene.objectOrder.append(target.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(target.id)
        }
        scene = try DocumentReducer.apply(command: plan.command, to: scene, selection: .init()).get().snapshot
        scene.realisticSurfaces = true
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: f, quality: .full, aspectRatio: 0.8)
        let camera = packet.activeCamera
        guard !packet.hasBlockingErrors, SurfacePreflight.sceneWarnings(packet.diagnostics).isEmpty,
              camera.objectID == plan.camera.id, camera.focalLengthMM == 85,
              let focus = camera.optics.focus, focus.fStop == 5.6,
              abs(focus.distance - plan.distance) < 1e-6, matched == nil || camera == matched else {
            throw PolyCoreError.invalidOperation("Check framing, focus and diagnostics: \(packet.diagnostics.map(\.code))")
        }
        matched = camera
        let distances = targets.map { simd_dot($0.transform.translation - camera.position, camera.forward) }
        precondition(abs(distances.min()! - focus.distance) < 1e-6)
        print(name, f, view.rawValue, scene.objects[plan.focusTarget]!.name, focus.distance, packet.diagnostics.map(\.code))
        fflush(nil)
        if let tracer {
            let shot = try tracer.renderFrame(packet: packet, width: 384, height: 480,
                settings: .init(samplesPerPixel: 32, maxBounces: 4, enableDenoiser: true))
            try shot.pngData.write(to: dir.appending(path: "\(name)-\(f).png"))
        }
    }
}
