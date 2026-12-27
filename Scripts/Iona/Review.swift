// Local lighting, editor-to-final, and source-to-project comparisons for Iona.
import Foundation
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

@main struct Review {
    typealias V = SIMD3<Double>
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        func file(_ name: String) -> URL { root.appendingPathComponent(name) }
        let recipe = try StudioCharacter.read(Data(contentsOf: file("Iona.mpcharacter")))
        let fresh = try recipe.make()
        let scene = try PackageReader().read(at: file("Iona.macpoly")).snapshot
        let body = scene.objects.values.first { $0.figure != nil }!.kind.meshData!
        let data = fresh.scene.objects[fresh.bodyID]!.kind.meshData!
        let a = scene.meshes[body.meshID]!.vertices
        let b = fresh.scene.meshes[data.meshID]!.vertices
        precondition(a.count == b.count && a.map(\.id) == b.map(\.id))
        precondition(zip(a, b).allSatisfy { V(pgVec3d: $0.0.position) == V(pgVec3d: $0.1.position) })
        let cid = scene.renderSettings.activeClipID!
        let rig = scene.skeletons[body.skinBinding!.skeletonID]!
        let skull = try HumanBones(rig).head
        let u = recipe.height * recipe.head
        let origin = V(0, recipe.height - u, 0)
        let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: cid, frame: 0)
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
        let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
        let zero = solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
        let center = zero.transformPoint(origin + V(0, 0.462, 0.078) * u)
        let half = V(0.117, 0.14625, 0.124)
        let region = BoundingBox3d(min: center - half, max: center + half)
        let eval = SceneEvaluator()
        for f in [0, 36, 37, 78, 119] {
            let p = eval.evaluate(snapshot: scene, frame: f, quality: .full, aspectRatio: 0.8)
            let q = eval.evaluate(snapshot: fresh.scene, frame: f, quality: .full, aspectRatio: 0.8)
            precondition(!p.hasBlockingErrors && !q.hasBlockingErrors)
            let id = scene.objects.values.first { $0.figure != nil }!.id
            let left = p.meshes[p.instances.first(where: { $0.objectID == id })!.contentKey]!.meshHandle.vertices
            let right = q.meshes[q.instances.first(where: { $0.objectID == fresh.bodyID })!.contentKey]!.meshHandle
                .vertices
            precondition(!left.isEmpty && left.count == right.count && left.map(\.id) == right.map(\.id))
            let error = zip(left, right).map {
                simd_distance(V(pgVec3d: $0.0.position), V(pgVec3d: $0.1.position))
            }.max()!
            print("Rebuilt recipe versus reopened package", left.count, f, error)
            fflush(stdout)
            precondition(error < 0.000001)
        }
        if ProcessInfo.processInfo.environment["CHECK_ONLY"] != nil { return }
        let aspect = 0.8
        let distance =
            max(region.extents.y, region.extents.x / aspect) / 2 * 1.12
            / tan(CameraMath.verticalFOVRadians(focalLengthMM: 60, aspectRatio: aspect) / 2) + half.z
        let eye = center + simd_normalize(V(0, 0.08, 1)) * distance
        let preview = CameraOverride.lookAt(
            eye: eye, target: center, projection: .perspective(focalLengthMM: 60),
            near: max(distance * 0.01, 0.01), far: distance * 4 + 100, aspectRatio: aspect)
        let tracer = try MetalPathTracer(device: MTLCreateSystemDefaultDevice()!)
        func take(_ d: DocumentSnapshot, _ name: String, _ cam: CameraOverride? = nil) throws {
            let packet = eval.evaluate(
                snapshot: d, frame: 0, quality: .full, cameraOverride: cam, aspectRatio: aspect)
            precondition(!packet.hasBlockingErrors)
            let render = try tracer.renderFrame(
                packet: packet, width: 768, height: 960,
                settings: .init(samplesPerPixel: 56, maxBounces: 3, enableDenoiser: true))
            try render.pngData.write(to: file(name + ".png"))
            print(name, packet.diagnostics.map(\.code))
            fflush(stdout)
        }
        try take(scene, "ViewportFinal", preview)
        var contrast = scene
        for (id, var obj) in scene.objects {
            if case .light(var lamp) = obj.kind {
                if obj.name == "Window" {
                    lamp.kind = .area(width: 0.15, height: 0.25)
                    obj.transform = CameraMath.cameraWorldTransform(
                        eye: center + zero.transformDirection([0.70, 0.22, 0.15]), target: center)
                    lamp.intensity = 4.3
                } else {
                    lamp.intensity *= 0.11
                }
                obj.kind = .light(lamp)
                contrast.objects[id] = obj
            }
        }
        contrast.renderSettings.activeCameraID = scene.objects.values.first { $0.name.hasPrefix("01 ") }!.id
        try take(contrast, "Hard")
        var rim = scene
        for (id, var obj) in scene.objects {
            if case .light(var lamp) = obj.kind {
                lamp.intensity *= obj.name == "Edge" ? 1.8 : 0.27
                if obj.name == "Edge" { lamp.color = [0.51, 0.75, 1.0] }
                obj.kind = .light(lamp)
                rim.objects[id] = obj
            }
        }
        rim.renderSettings.activeCameraID = scene.objects.values.first { $0.name.hasPrefix("02 ") }!.id
        try take(rim, "Rim")
    }
}
