import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage

extension CharacterChallenge {
    struct SkinReport: Codable, Equatable {
        let vertices, matchedSamples: Int
        let maxWeightError, maxExportResidual: Double
    }

    // Reordered skeletons and seam splits are permitted. Compare influences by joint
    // name at corresponding bind points instead of relying on vertex order.
    static func compareSkins(_ source: DocumentSnapshot, _ scene: DocumentSnapshot,
                             _ originalRig: SkeletonResource, _ rig: SkeletonResource) throws -> [String: SkinReport] {
        let skinned = scene.objects.values.filter { $0.kind.meshData?.skinBinding != nil }
        guard skinned.count == 3 else { throw Failure.invalid }
        var reports = [String: SkinReport]()
        let indices = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.name, UInt16($0)) })
        let order = try originalRig.joints.map { joint in
            guard let i = indices[joint.name] else { throw Failure.invalid }
            return i
        }
        for object in skinned {
            guard let data = object.kind.meshData, let binding = data.skinBinding, binding.skeletonID == rig.id,
                  let mesh = scene.meshes[data.meshID] else { throw Failure.invalid }
            let name = scene.meshNames[data.meshID] ?? object.name
            guard let before = source.objects.values.first(where: { $0.name == name })?.kind.meshData,
                  let skin = before.skinBinding, let rest = source.meshes[before.meshID] else { throw Failure.invalid }
            let vertices = mesh.vertices
            guard vertices.count >= 64, rest.vertices.count >= 64 else { throw Failure.invalid }
            for vertex in vertices {
                guard let weights = binding.vertexWeights[vertex.id],
                      abs(weights.weights.sum() + weights.moreWeights.sum() - 1) < 1e-5 else { throw Failure.invalid }
            }
            var worst = 0.0, residual = 0.0
            for i in 0..<64 {
                let v = rest.vertices[i * rest.vertices.count / 64]
                guard let expected = skin.vertexWeights[v.id] else { throw Failure.invalid }
                let point = SIMD3(v.position.x, v.position.y, v.position.z)
                // Blender 5.3 drops shares <= 0.0001 in primitive_extract.py.
                // Report the actual drift separately from agreement with that rule.
                let retained = expected.shares.filter { $0.share > 0.0001 }
                guard let exported = VertexSkinInfluence(shares: retained, limit: 4) else { throw Failure.invalid }
                var closest = Double.infinity, raw = Double.infinity
                for other in vertices {
                    let p = other.position
                    if simd_distance_squared(point, SIMD3(p.x, p.y, p.z)) > 1e-10 { continue }
                    guard let actual = binding.vertexWeights[other.id] else { throw Failure.invalid }
                    var delta = 0.0, drift = 0.0
                    for j in order.indices {
                        let weight = actual.total(of: order[j])
                        drift = max(drift, Double(abs(expected.total(of: UInt16(j)) - weight)))
                        delta = max(delta, Double(abs(exported.total(of: UInt16(j)) - weight)))
                    }
                    if delta < closest { closest = delta; raw = drift }
                }
                guard closest.isFinite else { throw Failure.invalid }
                worst = max(worst, raw)
                residual = max(residual, closest)
            }
            reports[name] = SkinReport(vertices: vertices.count, matchedSamples: 64, maxWeightError: worst, maxExportResidual: residual)
        }
        return reports
    }

    struct ReturnReport: Codable {
        let clips: [String: Int]
        let editedHeads, unchangedHeads: Int
        let maxEditedMM, maxUnchangedMM, turnDisplacementMM: Double
        let skins: [String: SkinReport]
        let warnings: [String]
    }

    static func verifyReturn(_ root: URL) throws {
        let control = try measure(root, name: "Control")
        let edited = try measure(root, name: "Edited")
        guard control.maxEditedMM > 1, control.turnDisplacementMM <= 0.1,
              edited.maxEditedMM <= 0.1, edited.turnDisplacementMM > 1,
              control.skins == edited.skins else { throw Failure.invalid }
        print("Returned wrist error (mm)", edited.maxEditedMM, "unedited control", control.maxEditedMM)
    }

    static func measure(_ root: URL, name: String) throws -> ReturnReport {
        let original = try JSONDecoder().decode(Evidence.self, from: Data(contentsOf: root.appendingPathComponent("native.json")))
        let imported = try GLBImporter.importGLB(from: root.appendingPathComponent(name + ".glb"))
        let scene: DocumentSnapshot
        if name == "Edited" {
            let package = root.appendingPathComponent("Edited.macpoly")
            _ = try PackageWriter().write(snapshot: imported.snapshot, to: package)
            scene = try PackageReader().read(at: package).snapshot
            guard scene.semanticHash() == imported.snapshot.semanticHash() else { throw Failure.invalid }
        } else {
            scene = imported.snapshot
        }
        guard !imported.isPartialPreview, imported.report.errors.isEmpty,
              scene.skeletons.count == 1, let rig = scene.skeletons.values.first, rig.joints.count == 57,
              scene.clips.count == original.motions.count else { throw Failure.invalid }
        let source = try PackageReader().read(at: root.appendingPathComponent("Mira.macpoly")).snapshot
        guard let sourceRig = source.skeletons.values.first else { throw Failure.invalid }
        func hierarchy(_ rig: SkeletonResource) -> [String: String] {
            let names = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.name) })
            return Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.name, $0.parentJointID.flatMap { names[$0] } ?? "") })
        }
        let tree = hierarchy(sourceRig)
        guard tree == hierarchy(rig) else { throw Failure.invalid }
        var fingers = Set<String>()
        for name in tree.keys {
            var p = tree[name]
            while let joint = p {
                if joint == "Hand.R" { fingers.insert(name); break }
                p = tree[joint]
            }
        }
        guard fingers.count == 17 else { throw Failure.invalid }
        var edited = 0, unchanged = 0
        var editedMax = 0.0, unchangedMax = 0.0, turnDisplacement = 0.0
        var clips = [String: Int]()
        for motion in original.motions {
            guard let clip = scene.clips.values.first(where: { $0.name == motion.name }),
                  clip.fps == motion.fps, clip.startFrame == 0, clip.terminalKeyFrame == motion.samples.count - 1,
                  clip.endFrame == motion.samples.count - 2 else { throw Failure.invalid }
            clips[clip.name] = motion.samples.count
            for sample in motion.samples {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: sample.frame))
                guard !pose.hasErrors, let pivot = sample.heads["Hand.R"] else { throw Failure.invalid }
                let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose.pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose.pose, objectWorldMatrices: world, curves: scene.rigCurves)
                let degrees = clip.name == "Mira Wave" ? max(0, 20 - abs(sample.frame - 40) * 4) : 0
                let turn = simd_quatd(angle: Double(degrees) * .pi / 180, axis: [0, 1, 0])
                for joint in rig.joints {
                    guard let matrix = solved.jointWorldMatrices[joint.id], let before = sample.heads[joint.name] else { throw Failure.invalid }
                    let t = matrix.columns.3
                    let actual = SIMD3(t.x, t.y, t.z)
                    let moving = degrees > 0 && fingers.contains(joint.name)
                    let expected = moving ? pivot + turn.act(before - pivot) : before
                    let error = simd_distance(expected, actual) * 1000
                    guard error.isFinite else { throw Failure.invalid }
                    if moving {
                        edited += 1
                        editedMax = max(editedMax, error)
                        turnDisplacement = max(turnDisplacement, simd_distance(before, actual) * 1000)
                    } else {
                        unchanged += 1
                        unchangedMax = max(unchangedMax, error)
                    }
                }
            }
        }
        let skins = try compareSkins(source, scene, sourceRig, rig)
        let report = ReturnReport(clips: clips, editedHeads: edited, unchangedHeads: unchanged,
                                  maxEditedMM: editedMax, maxUnchangedMM: unchangedMax, turnDisplacementMM: turnDisplacement,
                                  skins: skins, warnings: imported.report.warnings.map(\.message))
        try JSONEncoder().encode(report).write(to: root.appendingPathComponent(name + ".json"), options: .withoutOverwriting)
        guard skins.keys.sorted() == original.skins, skins.values.allSatisfy({ $0.maxExportResidual < 1e-5 }),
              edited == 153, unchanged == 8625, unchangedMax <= 0.1 else { throw Failure.invalid }
        return report
    }
}
