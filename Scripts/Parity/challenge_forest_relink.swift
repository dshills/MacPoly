// Fixture-only relinking of imported static trees. Never write into the source package.
import Foundation
import simd
import PolyCore
import PolyStorage

private enum Failure: Error {
    case inventory, differentMesh, sharing, edit, rollback, missedCorruption, save
}

private func relink(_ source: DocumentSnapshot, trees: [ObjectID], target: MeshID) throws -> DocumentSnapshot {
    let treeSet = Set(trees)
    let variants = Set(trees.compactMap { source.objects[$0]?.kind.meshData?.meshID })
    guard treeSet.count == 731, variants.count == 633, variants.contains(target),
          let prototype = source.meshes[target], !source.isReadOnly, source.clips.isEmpty else {
        throw Failure.inventory
    }
    for obj in source.objects.values where !treeSet.contains(obj.id) {
        if let id = obj.kind.meshData?.meshID, variants.contains(id) { throw Failure.sharing }
    }
    // Compare full mesh contents after changing only the per-resource identifier on a clone.
    let expected = prototype.contentHashData
    for id in variants {
        guard source.sculpts[id] == nil, source.geometrySources[id] == nil,
              let mesh = source.meshes[id], mesh.clone(withNewID: target).contentHashData == expected else {
            throw Failure.differentMesh
        }
    }
    var scene = source
    scene.documentID = DocumentID()
    for id in trees {
        guard let mesh = scene.objects[id]?.kind.meshData, mesh.materialSlots.count == 2,
              mesh == MeshObjectData(meshID: mesh.meshID, materialSlots: mesh.materialSlots) else {
            throw Failure.inventory
        }
        scene.objects[id]?.kind = .mesh(.init(meshID: target, materialSlots: mesh.materialSlots))
    }
    for id in variants where id != target {
        scene.meshes.removeValue(forKey: id)
        scene.meshNames.removeValue(forKey: id)
    }
    return scene
}

private func raiseTip(_ mesh: MeshHandle) throws -> MeshHandle {
    // Seven split vertices meet at the upper crown tip.
    let tip = mesh.vertices.filter { abs($0.position.y - 2.6) < 1e-5 }.map(\.id)
    guard tip.count == 7 else { throw Failure.edit }
    let move = Transform(translation: [0, 0.125, 0]).matrix
    return try mesh.transformVertices(vertexIDs: tip, transform: move, pivot: .zero).get().mesh
}

@main private enum ForestRelink {
    static func main() throws {
        let source = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
        let out = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let trees = source.objects.values.filter { $0.name.hasPrefix("Placement_") }
            .sorted { $0.name < $1.name }.map(\.id)
        guard let first = trees.first, let target = source.objects[first]?.kind.meshData?.meshID,
              let other = trees.compactMap({ source.objects[$0]?.kind.meshData?.meshID }).first(where: { $0 != target }),
              let mesh = source.meshes[other] else { throw Failure.inventory }
        // Reject a visually similar mesh with a deliberate modeling difference before merging anything.
        var bad = source
        bad.meshes[other] = try raiseTip(mesh)
        do {
            _ = try relink(bad, trees: trees, target: target)
            throw Failure.missedCorruption
        } catch Failure.differentMesh {}

        func roundTrip(_ scene: DocumentSnapshot, _ stage: String) throws -> DocumentSnapshot {
            let package = out.appendingPathComponent("Autumn-\(stage).macpoly")
            try PackageWriter().publishImport(scene, to: package)
            let saved = try PackageReader().read(at: package).snapshot
            guard saved.semanticHash() == scene.semanticHash(), !saved.isReadOnly,
                  Set(saved.objectsUsingMesh(target)) == Set(trees) else { throw Failure.save }
            try measureForest(saved, to: out.appendingPathComponent("\(stage).json"))
            return saved
        }

        let linked = try roundTrip(relink(source, trees: trees, target: target), "linked")
        guard let shared = linked.meshes[target] else { throw Failure.sharing }
        let raised = try raiseTip(shared)
        let history = TransactionHistory(initialSnapshot: linked)
        let result = history.commit(command: .replaceMesh(meshID: target, newMesh: raised, label: "Raise tree tips"))
        guard result.isCommitted else { throw Failure.edit }
        _ = try history.undo().get()
        guard history.committedSnapshot.semanticHash() == linked.semanticHash() else { throw Failure.rollback }
        _ = try history.redo().get()
        var edited = history.committedSnapshot
        guard edited.meshes[target] == raised else { throw Failure.rollback }
        edited.documentID = DocumentID()
        _ = try roundTrip(edited, "raised")
    }
}
