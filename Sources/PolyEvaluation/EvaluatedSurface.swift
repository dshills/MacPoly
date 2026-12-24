import Foundation
import PolyCore

public extension SceneEvaluator {
    /// The object's surface as rendered at full detail: modifiers, multires
    /// sculpting and shape keys applied, in local space at frame 0.
    /// Throws when a modifier cannot be evaluated.
    func evaluatedMesh(objectID: ObjectID, in snapshot: DocumentSnapshot) throws -> MeshHandle {
        guard let object = snapshot.objects[objectID], let data = object.kind.meshData,
              let base = snapshot.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Choose a mesh object.")
        }
        let plain = data.modifiers.allSatisfy { !$0.enabled } && data.shapeKeys.isEmpty && data.skinBinding == nil
            && data.geometryGraph == nil && snapshot.sculpts[data.meshID] == nil
        if plain { return base }
        // The authored surface, not where cloth lies in the active clip.
        var rest = snapshot
        rest.meshMotions = [:]
        rest.meshCaches = [:]
        let packet = evaluate(snapshot: rest, frame: 0, quality: .full)
        guard let instance = packet.instances.first(where: { $0.objectID == objectID }), !instance.hasInvalidModifier,
              let mesh = packet.meshes[instance.contentKey]?.meshHandle, mesh.faceCount > 0 else {
            throw PolyCoreError.invalidOperation("'\(object.name)' has a modifier that cannot be evaluated. Fix or disable it first.")
        }
        return mesh
    }
}
