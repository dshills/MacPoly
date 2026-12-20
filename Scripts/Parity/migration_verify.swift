import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

/// Verify the actual native package after semantic reopen. Report each scene's
/// linked controller, live viewport subdivision, action times and node output.
@main enum MigrationVerify {
    struct Measurement: Codable {
        let scenes: [String]
        let linkedJoints: Int
        let materialGroup: String
        let signal: Double
        let action: String
        let samples: [Double]
        let vertices: Int
        let cageVertices: Int
        let activeScene: String
    }

    static func main() throws {
        let path = URL(fileURLWithPath:CommandLine.arguments[1])
        let doc = try PackageReader().read(at:path).snapshot
        guard let layout = doc.sceneLayout, let active = layout.activeScene,
              let mat = doc.materials.values.first,
              let group = mat.shaderGraph?.program?.groups.first,let clip = doc.clips.values.first,
              let cage = doc.meshes.values.first,
              let instance = doc.objects.values.first(where: { $0.name == "Controller" }),
              let data = instance.kind.meshData, data.meshID == cage.meshID,
              data.modifiers.count == 1,doc.propertyAnimation?.curves.count == 1,
              layout.scenes.allSatisfy({ $0.placements[instance.collectionID] != nil }) else {
            throw PolyCoreError.invalidOperation("Lost editable controls or shared memberships.")
        }
        let color = try MaterialIR.compile(material:mat).evaluate(uv:.zero)
        let evaluator = SceneEvaluator()
        var samples = [Double](), vertices = 0
        for frame in [1,4,6,8,11] {
            let packet = evaluator.evaluate(snapshot:doc,clipID:clip.id,frame:frame,quality:.viewport)
            guard !packet.hasBlockingErrors, let rendered = packet.instances.first(where: { $0.objectID == instance.id }),
                  let mesh = packet.meshes[rendered.contentKey] else {
                throw PolyCoreError.invalidOperation("Native migration failed to evaluate.")
            }
            vertices = mesh.meshHandle.vertexCount
            samples.append(rendered.worldMatrix.columns.3.x)
        }
        let report = Measurement(scenes:layout.scenes.map(\.name).sorted(),
            linkedJoints:doc.skeletons.values.reduce(0) { $0 + $1.joints.count },materialGroup:group.name,
            signal:color.roughness,action:clip.name,samples:samples,vertices:vertices,cageVertices:cage.vertexCount,
            activeScene:active.name)
        print(String(decoding:try JSONEncoder().encode(report),as:UTF8.self))
    }
}
