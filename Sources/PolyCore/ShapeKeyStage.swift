import Foundation
import PolyGeometry
import simd

/// Lets the ordinary point and sculpt tools work on one shape key.
///
/// While a key is edited, its object shows a stand-in mesh: the base with the key fully on. The stand-in has an
/// identity of its own that never reaches the document, so no tool can change the base shape by accident. What a
/// tool does to the stand-in is turned into offsets of the key before it is committed.
public final class ShapeKeyStage {
    public let objectID: ObjectID
    public let keyID: ShapeKeyID
    public let meshID = MeshID()
    /// Brushes work on triangles only. A mesh with larger faces is cut for the brush and stays as it is in the document.
    public var usesTriangles = false
    private var shown: (base: MeshHandle, chain: [ShapeKey], isCut: Bool, mesh: MeshHandle)?

    public init(objectID: ObjectID, keyID: ShapeKeyID) {
        self.objectID = objectID
        self.keyID = keyID
    }

    /// The scene as the tools see it. Nil once the key or its object is gone.
    public func staging(_ scene: DocumentSnapshot) -> DocumentSnapshot? {
        guard var object = scene.objects[objectID], var data = object.kind.meshData, let base = scene.meshes[data.meshID],
              scene.sculpts[data.meshID] == nil, scene.geometrySources[data.meshID] == nil,
              data.shapeKeys.key(keyID) != nil, let mesh = mesh(base, data.shapeKeys) else { return nil }
        var result = scene
        result.meshes[meshID] = mesh
        result.meshNames[meshID] = scene.meshNames[data.meshID]
        data.meshID = meshID
        object.kind = .mesh(data)
        result.objects[objectID] = object
        return result
    }

    /// The staged scene for the canvas: the key alone, at rest, so that every point is where the tools take hold of it.
    public func picturing(_ staged: DocumentSnapshot) -> DocumentSnapshot {
        guard var object = staged.objects[objectID], var data = object.kind.meshData, data.meshID == meshID else { return staged }
        var result = staged
        data.shapeKeys = []
        data.faceControls = []
        data.skinBinding = nil
        object.kind = .mesh(data)
        result.objects[objectID] = object
        // Recorded or solved points would stand in for the shape being edited.
        result.meshCaches[objectID] = nil
        result.meshMotions[objectID] = nil
        // Motion of the hidden keys has nothing left to move.
        if var animation = result.propertyAnimation {
            func hidden(_ path: AnimatedPath) -> Bool { path.owner == objectID.rawValue && (path.channel == .shapeWeight || path.channel.isFaceControl) }
            animation.curves.removeAll { hidden($0.target) }
            animation.drivers.removeAll { hidden($0.target) || $0.variables.values.contains(where: hidden) }
            result.propertyAnimation = animation.isEmpty ? nil : animation
        }
        return result
    }

    private func mesh(_ base: MeshHandle, _ keys: [ShapeKey]) -> MeshHandle? {
        let chain = keys.chain(keyID)
        if let shown, shown.base === base, shown.isCut == usesTriangles, shown.chain.count == chain.count,
           zip(shown.chain, chain).allSatisfy({ $0.id == $1.id && $0.vertexDeltas == $1.vertexDeltas }) { return shown.mesh }
        let full = keys.fullShape(keyID)
        let positions = base.vertices.map { SIMD3<Double>(pgVec3d: $0.position) + (full[$0.id] ?? .zero) }
        let isCut = usesTriangles && base.faces.contains { $0.cornerCount > 3 }
        guard let built = (isCut ? base.splitForBending() : base)?.bent(to: positions) else { return nil }
        let mesh = built.clone(withNewID: meshID)
        shown = (base, chain, usesTriangles, mesh)
        return mesh
    }

    /// Redirects edits of the stand-in to the key. `scene` is the document without the stand-in.
    /// Moved points go to the key alone. An edit that moves nothing, such as a mask or a seam, belongs to the base mesh.
    /// `isMove` says that the tool can only move points, so an edit without a difference is a drag back to the start.
    public func redirecting(_ command: DocumentCommand, in scene: DocumentSnapshot, isMove: Bool = false) throws -> DocumentCommand {
        switch command {
        case .batch(let commands, let label):
            return .batch(commands: try commands.map { try redirecting($0, in: scene, isMove: isMove) }, label: label)
        case .replaceMesh(let id, let edited, let label, let selection) where id == meshID:
            guard let data = scene.objects[objectID]?.kind.meshData, let base = scene.meshes[data.meshID],
                  let old = mesh(base, data.shapeKeys), var key = data.shapeKeys.key(keyID) else {
                throw PolyCoreError.invalidOperation("This shape key no longer exists.")
            }
            let points = old.vertices, moved = edited.vertices
            // Moving a corner can bend a flat face, and the tools then cut it into triangles. The key keeps only the points.
            guard points.count == moved.count,
                  zip(points, moved).allSatisfy({ $0.id == $1.id }) else { throw Self.pointsOnly }
            var didMove = false
            for (a, b) in zip(points, moved) {
                let step = SIMD3<Double>(pgVec3d: b.position) - SIMD3<Double>(pgVec3d: a.position)
                guard step != .zero else { continue }
                didMove = true
                let next = (key.vertexDeltas[a.id] ?? .zero) + step
                key.vertexDeltas[a.id] = simd_length_squared(next) > 1e-24 ? next : nil
            }
            guard didMove || isMove else {
                guard old.edgeCount == edited.edgeCount, old.faceCount == edited.faceCount else { throw Self.pointsOnly }
                guard edited.faceCount == base.faceCount else {
                    throw PolyCoreError.invalidOperation("Choose Done first, then paint masks and face sets on the base shape.")
                }
                let rest = base.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
                let marked = try edited.rebuildingWithPositions(rest).get().clone(withNewID: data.meshID)
                return .replaceMesh(meshID: data.meshID, newMesh: marked, label: label, newSelection: selection)
            }
            var keys = data.shapeKeys
            keys[keys.firstIndex { $0.id == keyID }!] = key
            return .setShapeKeys(objectID: objectID, keys: keys, label: label, newSelection: selection)
        case .setMultires(let id, _) where id == meshID:
            throw PolyCoreError.invalidOperation("Sculpt levels and shape keys cannot be on the same mesh yet. Sculpt first, choose Make a Detail Copy, then add the shapes to the copy.")
        case .addObject(let object, _, _) where object.kind.meshData?.meshID == meshID: throw Self.pointsOnly
        case .addGeometry(let object, _) where object.kind.meshData?.meshID == meshID: throw Self.pointsOnly
        default:
            return command
        }
    }

    public static let pointsOnly = PolyCoreError.invalidOperation(
        "A shape key can only move points. Choose Done, then change the points on the base shape.")
}
