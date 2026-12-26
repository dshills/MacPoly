import Foundation
import simd
import PolyCore
import PolyStorage
import PolyEvaluation

// Read the studio Carry.macpoly produced by Scripts/ReferenceFigure/atelier.py.
// This is the native side of the Blender comparison in PARITY_RIGGING.md.
struct Sample: Encodable {
    let frame: Int
    var heads = [String: SIMD3<Double>]()
    var points = [String: [SIMD3<Double>]]()
}
enum SampleFailure: Error { case usage, wrongFixture, missingGeometry(Int) }
guard CommandLine.arguments.count == 3 else { throw SampleFailure.usage }
let snapshot = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
guard snapshot.skeletons.count == 1, let rig = snapshot.skeletons.values.first,
      let clip = snapshot.clips.values.first(where: { $0.name == "Alice Carry Walk" }),
      clip.startFrame == 0, clip.endFrame == 27, clip.fps == 30, rig.joints.count == 158
else { throw SampleFailure.wrongFixture }
let evaluator = SceneEvaluator()
var samples = [Sample]()
for frame in clip.startFrame...clip.endFrame {
    let packet = evaluator.evaluate(snapshot: snapshot, clipID: clip.id, frame: frame, quality: .full)
    guard !packet.hasBlockingErrors, let posed = packet.skeletons.first(where: { $0.id == rig.id })
    else { throw SampleFailure.missingGeometry(frame) }
    var sample = Sample(frame: frame)
    for bone in rig.joints {
        guard let matrix = posed.jointWorldMatrices[bone.id] else { throw SampleFailure.missingGeometry(frame) }
        sample.heads[bone.name] = matrix.transformPoint(.zero)
    }
    if [0, 7, 14, 21, 27].contains(frame) {
        for item in packet.instances {
            guard let name = snapshot.objects[item.objectID]?.name, name.hasPrefix("Alice") else { continue }
            guard let mesh = packet.meshes[item.contentKey]?.meshHandle, sample.points[name] == nil
            else { throw SampleFailure.missingGeometry(frame) }
            // glTF writes only points used by faces. Clothing hides some of the underlying skin.
            let used = Set(mesh.corners.map(\.vertexID))
            let vertices = mesh.vertices.filter { used.contains($0.id) }
            let step = name == "Alice" ? 1 : max(1, vertices.count / 160)
            sample.points[name] = stride(from: 0, to: vertices.count, by: step).map { index in
                item.worldMatrix.transformPoint(SIMD3(pgVec3d: vertices[index].position))
            }
            withExtendedLifetime(mesh) {}
        }
        guard sample.points.count == 21 else { throw SampleFailure.missingGeometry(frame) }
    }
    samples.append(sample)
}
try JSONEncoder().encode(samples).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
print("Sampled", samples.count, "frames and", rig.joints.count, "joints")
