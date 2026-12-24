import Foundation
import simd

/// Lets the weight brush, the gradient and the weight tools work on one vertex group. The group takes the place of a
/// bone, and everything outside it the place of a second one, so both kinds of weights share one set of tools.
public struct AreaPaint: Sendable {
    public static let joint = 0
    static let skeletonID = SkeletonID()
    /// The same every time, because a gradient names its bone before the tool looks at the group again.
    private static let bones = [JointID(), JointID()]
    public let binding: MeshSkinBinding
    public let skeleton: SkeletonResource
    public var bone: JointID { skeleton.joints[Self.joint].id }

    /// `world` places the mesh. Mirroring works about the middle of the object, from left to right in the world.
    public init(_ weights: VertexWeights, on mesh: MeshHandle, world: simd_double4x4) {
        let center = world.transformPoint(.zero).x
        let place = Transform(translation: [center, 0, 0])
        let joints = [JointNode(id: Self.bones[0], name: "Area", restLocalTransform: place), JointNode(id: Self.bones[1], name: "Rest", restLocalTransform: place)]
        skeleton = SkeletonResource(id: Self.skeletonID, name: "Area", joints: joints)
        let field = weights.dense(on: mesh)
        binding = MeshSkinBinding(skeletonID: skeleton.id, vertexWeights: Dictionary(uniqueKeysWithValues: zip(mesh.vertices, field).map { vertex, weight in
            (vertex.id, VertexSkinInfluence(jointIndices: [0, 1, 0, 0], weights: [weight, 1 - weight, 0, 0]))
        }))
    }

    /// The group that painted weights stand for.
    public static func weights(from painted: MeshSkinBinding) -> VertexWeights {
        VertexWeights(painted.vertexWeights.mapValues { value in
            var total: Float = 0
            for k in 0..<4 where value.jointIndices[k] == 0 { total += value.weights[k] }
            return total < 1e-4 ? 0 : total
        })
    }
}

extension SkeletonResource {
    /// What takes the weight that a painted area gives up. A bone that owns a vertex alone keeps it instead.
    var weightRest: UInt16? { id == AreaPaint.skeletonID ? 1 : nil }
}
