import simd
import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage

/// Independent native measurements from the reopened project, before GLB export.
@main enum CharacterChallenge {
    struct Point: Codable {
        let rest, posed: SIMD3<Double>
    }
    struct Sample: Codable {
        let frame: Int
        let skin: [String: [Point]]
        let heads: [String: SIMD3<Double>]
    }
    struct Motion: Codable {
        let name: String
        let fps: Int
        let samples: [Sample]
    }
    struct Evidence: Codable {
        let motions: [Motion]
        let skins: [String]
        let materials: [String: SIMD4<Double>]
        let losses: String
        let seconds: [String: Double]
    }

    static func main() throws {
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--return" {
            try verifyReturn(URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
            return
        }
        guard CommandLine.arguments.count == 2 else { throw Failure.invalid }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let recipe = root.appendingPathComponent("Mira.mpcharacter")
        let url = root.appendingPathComponent("Mira.macpoly")
        let start = ProcessInfo.processInfo.systemUptime
        var figure = StudioCharacter(.mira)
        figure.height = 1.79
        figure.outfit = .pleated
        figure.motion = .wave
        figure.teeth = true
        figure.jaw = 0.35
        try figure.encoded().write(to: recipe, options: .withoutOverwriting)
        let saved = try StudioCharacter.read(Data(contentsOf: recipe))
        guard saved == figure else { throw Failure.invalid }
        let graph = try saved.make()
        let built = ProcessInfo.processInfo.systemUptime
        _ = try PackageWriter().write(snapshot: graph.scene, to: url)
        let scene = try PackageReader().read(at: url).snapshot
        guard scene.semanticHash() == graph.scene.semanticHash(),
              scene.skeletons.count == 1, let rig = scene.skeletons.values.first,
              scene.clips.count == 2 else { throw Failure.invalid }
        let reopened = ProcessInfo.processInfo.systemUptime
        var motions = [Motion]()
        for clip in scene.clips.values.sorted(by: { $0.name < $1.name }) {
            let end: Int = clip.terminalKeyFrame ?? clip.endFrame
            let samples = try (clip.startFrame...end).map { (f: Int) throws -> Sample in
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: f))
                guard !result.hasErrors else { throw Failure.invalid }
                let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: result.pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: result.pose, objectWorldMatrices: world, curves: scene.rigCurves)
                var heads = [String: SIMD3<Double>]()
                for joint in rig.joints {
                    guard let m = solved.jointWorldMatrices[joint.id], heads[joint.name] == nil else { throw Failure.invalid }
                    let t = m.columns.3
                    heads[joint.name] = [t.x, t.y, t.z]
                }
                // Track by bind point because the receiver can split seams.
                var skin = [String: [Point]]()
                if f == 0 || f == clip.endFrame / 4 || f == clip.endFrame / 2 {
                    for object in scene.objects.values where object.id != graph.bodyID {
                        guard let data = object.kind.meshData, let binding = data.skinBinding,
                              let mesh = scene.meshes[data.meshID], let transform = world[object.id] else { continue }
                        let deformed = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: transform,
                            shapeKeys: data.shapeKeys, skinBinding: binding, evaluatedSkeleton: solved,
                            pose: result.pose, skeleton: rig)
                        let rest = mesh.vertices, posed = deformed.vertices
                        guard rest.count == posed.count, rest.count >= 64 else { throw Failure.invalid }
                        skin[object.name] = (0..<64).map { i in
                            let index = i * rest.count / 64
                            let a = rest[index].position, b = posed[index].position
                            let c = transform * SIMD4<Double>(b.x, b.y, b.z, 1)
                            return Point(rest: [a.x, a.y, a.z], posed: [c.x, c.y, c.z])
                        }
                    }
                }
                return Sample(frame: f, skin: skin, heads: heads)
            }
            motions.append(Motion(name: clip.name, fps: clip.fps, samples: samples))
        }
        let skins = scene.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.map(\.name).sorted()
        var materials = [String: SIMD4<Double>]()
        for item in scene.materials.values {
            guard materials[item.name] == nil else { throw Failure.invalid }
            materials[item.name] = item.baseColorFactor
        }
        let evaluated = ProcessInfo.processInfo.systemUptime
        let delivered = try StudioDelivery.export(scene, bodyID: graph.bodyID)
        try delivered.data.write(to: root.appendingPathComponent("Mira.glb"), options: .withoutOverwriting)
        let evidence = Evidence(motions: motions, skins: skins, materials: materials, losses: delivered.report,
            seconds: ["author": built - start, "saveReopen": reopened - built, "evaluate": evaluated - reopened,
                      "exportAndNativeAudit": ProcessInfo.processInfo.systemUptime - evaluated])
        try JSONEncoder().encode(evidence).write(to: root.appendingPathComponent("native.json"), options: .withoutOverwriting)
    }
    enum Failure: Error { case invalid }
}
