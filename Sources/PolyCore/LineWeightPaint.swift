import Foundation
import simd

/// How heavy ink lines are at each point of a mesh, for materials with an anime look. 1 leaves the lines alone, 0 takes them away.
/// The numbers live in a layer of their own that goes along with the shape. It never shows as a color.
public extension MeshHandle {
    internal static let lineWeightLayer = PaintGround.prefix + "line weight"

    internal var lineWeightLayerID: UInt32? { allColorLayers.first { $0.name == Self.lineWeightLayer }?.id }

    /// One number for each corner, or nil when nothing was painted.
    var lineWeights: [Float]? { lineWeightLayerID.flatMap { cornerColors(layerID: $0) }?.map { min(max($0.x, 0), 1) } }

    /// Nil goes back to even lines.
    func settingLineWeights(_ weights: [Float]?) throws -> MeshHandle {
        if let weights, weights.count != cornerCount || !weights.allSatisfy({ (0...1).contains($0) }) {
            throw PolyCoreError.invalidOperation("Line weights need a number from 0 to 1 for each corner.")
        }
        guard let weights, weights.contains(where: { $0 < 1 }) else {
            return try lineWeightLayerID.map { try removingRawColorLayer($0) } ?? self
        }
        let values = weights.map { SIMD4($0, $0, $0, 1) }
        if let id = lineWeightLayerID { return try replacingLayerColors(id, colors: values) }
        guard canAddColorLayer else { throw PolyCoreError.invalidOperation("This shape has no room for line weights. Delete a color layer first.") }
        let edited = activeColorLayerID, made = try addingRawColorLayer(name: Self.lineWeightLayer, colors: values)
        return try edited.map { try made.activatingColorLayer($0) } ?? made
    }
}

public extension ColorPainting {
    /// One line weight for whole meshes, or for some faces of one mesh.
    static func fillLineWeight(_ ids: [ObjectID], weight: Double, faces: Set<UInt64>? = nil, in scene: DocumentSnapshot) throws -> DocumentCommand {
        guard (0...1).contains(weight) else { throw PolyCoreError.invalidOperation("A line weight is a number from 0 to 1.") }
        let list = try targets(ids, in: scene)
        guard faces == nil || list.count == 1 else { throw PolyCoreError.invalidOperation("Faces can only be named for one mesh at a time.") }
        return .batch(commands: try list.map { target in
            let mesh = target.mesh
            var weights = mesh.lineWeights ?? Array(repeating: 1, count: mesh.cornerCount), found = 0
            for face in mesh.faces where faces?.contains(face.id) ?? true {
                found += 1
                for i in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { weights[i] = Float(weight) }
            }
            guard found == faces?.count ?? found else { throw PolyCoreError.invalidOperation("Some of these faces are not on the mesh. Read its faces again.") }
            return .replaceMesh(meshID: mesh.meshID, newMesh: try mesh.settingLineWeights(weights), label: "Fill Line Weight")
        }, label: "Fill Line Weight")
    }
}
