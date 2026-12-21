// Q11 artist regression. Use the same document commands and previews as Edit mode.
import Foundation
import PolyCore
import PolyStorage
import simd

private struct CaseFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

@MainActor
private struct Badge {
    let object = ObjectID()
    let meshID = MeshID()
    let name = "Two-tone badge"

    private func mesh(in scene: DocumentSnapshot) throws -> MeshHandle {
        guard let mesh = scene.meshes[meshID] else { throw CaseFailure("Badge mesh missing") }
        return mesh
    }

    func install(on player: inout Player) throws {
        let history = TransactionHistory(initialSnapshot: player.scene)
        guard let brass = player.scene.materials.values.first(where: { $0.name == "Brushed brass" }),
              let orange = player.scene.materials.values.first(where: { $0.name == "Vermilion" }) else {
            throw CaseFailure("Missing body finishes")
        }
        func commit(_ command: DocumentCommand) throws {
            let outcome = history.commit(command: command)
            guard outcome.isCommitted else { throw CaseFailure("Badge command failed: \(outcome)") }
        }
        func select(_ domain: ComponentDomain, _ ids: [UInt64]) {
            var state = SelectionState(mode: .edit, domain: domain, selectedObjectIDs: [object], activeObjectID: object)
            switch domain {
            case .vertex: state.selectedVertexIDs = Set(ids)
            case .edge: state.selectedEdgeIDs = Set(ids)
            case .face: state.selectedFaceIDs = Set(ids)
            }
            state.activeElementID = ids.last
            history.updateSelection(state)
        }
        func edit(_ label: String, _ op: MeshEditOperation) throws {
            let before = history.committedSnapshot
            let selection = history.currentSelection
            try history.beginPreview(label: label).get()
            try op.preview(in: history)
            let expected = try mesh(in: history.effectiveSnapshot).contentHashHex
            history.cancelPreview()
            guard history.currentSelection == selection, history.committedSnapshot == before else {
                throw CaseFailure("Cancel changed \(label)")
            }
            try history.beginPreview(label: label).get()
            try op.preview(in: history)
            guard history.commitPreview().isCommitted else { throw CaseFailure("Could not confirm \(label)") }
            let selected = history.currentSelection
            _ = try history.undo().get()
            guard history.currentSelection == selection, history.committedSnapshot == before else {
                throw CaseFailure("Undo failed for \(label)")
            }
            _ = try history.redo().get()
            guard history.currentSelection == selected, try mesh(in: history.committedSnapshot).contentHashHex == expected else {
                throw CaseFailure("Redo drifted for \(label)")
            }
        }

        // Cut away the top of the blank and extend its four exposed edges into a taller band.
        try commit(.addPrimitive(name: name, kind: .cube(size: [0.72, 0.066, 0.024]),
                                 transform: Transform(translation: [0, 0.836, 1.611]),
                                 materialID: brass.id, objectID: object, meshID: meshID))
        let blank = try mesh(in: history.committedSnapshot)
        let top = blank.faces.filter { blank.faceNormal(faceID: $0.id).y > 0.99 }
        guard top.count == 1 else { throw CaseFailure("Missing top of blank") }
        select(.face, top.map(\.id))
        try edit("Open blank", .delete)
        let rim = try mesh(in: history.committedSnapshot).inspect().get().boundaryEdges
        guard rim.count == 4 else { throw CaseFailure("Expected four open edges") }
        select(.edge, rim)
        try edit("Extend rim", .extrudeEdges(worldDelta: [0, 0.066, 0]))
        guard history.currentSelection.selectedEdgeIDs.count == 4 else { throw CaseFailure("Extrusion lost rim selection") }
        try edit("Cap rim", .fill)

        // Slice across both front quads, then slide the new crossing along its horizontal rail.
        let closed = try mesh(in: history.committedSnapshot)
        let cut = closed.edges.filter { edge in
            guard let a = closed.findVertex(id: edge.v0), let b = closed.findVertex(id: edge.v1) else { return false }
            return a.position.z > 0 && b.position.z > 0 && abs(a.position.x - b.position.x) > 0.71
                && abs(a.position.y - 0.033) > 0.01
        }
        guard cut.count == 2 else { throw CaseFailure("Did not isolate front span") }
        select(.edge, cut.map(\.id))
        try edit("Cut both rows", .knife(firstFraction: 0.5, secondFraction: 0.5))
        let split = try mesh(in: history.committedSnapshot)
        guard split.faceCount == closed.faceCount + 2, history.currentSelection.selectedEdgeIDs.count == 2,
              let center = split.vertices.first(where: {
                  $0.position.z > 0 && abs($0.position.x) < 1e-6 && abs($0.position.y - 0.033) < 1e-6
              }),
              let rail = split.slideNeighbors(vertexID: center.id).firstIndex(where: {
                  (split.findVertex(id: $0)?.position.x ?? 0) > 0.35
              }) else { throw CaseFailure("Knife did not cut both front rows") }
        select(.vertex, [center.id])
        try edit("Shape chevron", .vertexSlide(factor: 0.25, neighborIndex: rail))
        let shaped = try mesh(in: history.committedSnapshot)
        guard let tip = shaped.findVertex(id: center.id), abs(tip.position.x - 0.09) < 1e-6 else {
            throw CaseFailure("Slide missed the 90 mm target")
        }
        let inset = shaped.faces.filter { shaped.faceNormal(faceID: $0.id).z > 0.99 && shaped.faceCenter(faceID: $0.id).x > 0 }
        guard inset.count == 2 else { throw CaseFailure("Could not identify enamel faces") }
        try commit(.assignMaterial(objectID: object, slotIndex: 1, materialID: orange.id))
        let colored = try shaped.setFaceAttributes(faceIDs: inset.map(\.id), materialSlot: 1).get().mesh
        let mapped = try colored.uvSmartUnwrap().get().mesh
        try commit(.replaceMesh(meshID: meshID, newMesh: mapped, label: "Finish and unwrap badge"))
        player.scene = history.committedSnapshot
    }

    func verify(original: DocumentSnapshot, restored: DocumentSnapshot) throws {
        let badge = try mesh(in: restored)
        let originalBadge = try mesh(in: original)
        let slots = restored.objects[object]?.kind.meshData?.materialSlots ?? []
        guard slots.count == 2, slots == original.objects[object]?.kind.meshData?.materialSlots,
              slots.compactMap({ $0.flatMap { restored.materials[$0]?.name } }) == ["Brushed brass", "Vermilion"],
              badge.faces.filter({ $0.materialSlot == 1 }).count == 2,
              badge.contentHashHex == originalBadge.contentHashHex, badge.uvCoordinates() == originalBadge.uvCoordinates()
        else { throw CaseFailure("Badge geometry, UVs or finishes changed when reopening") }
        let check = try badge.inspect().get()
        guard check.isValid, check.isWatertight, check.nonManifoldEdges.isEmpty, check.intersectingFaces.isEmpty,
              check.degenerateFaces.isEmpty, check.unmappedCorners.isEmpty, check.signedVolume > 0,
              let start = badge.faces.first,
              try badge.selectConnected(domain: .face, ids: [start.id]).get().count == badge.faceCount else {
            throw CaseFailure("Invalid badge surface: \(check)")
        }
        let uv = try badge.uvAnalyze().get()
        guard uv.islandCount >= 6, uv.coverage > 0, uv.collapsedFaces.isEmpty, uv.overlappingFaces.isEmpty,
              uv.flippedFaces.isEmpty else { throw CaseFailure("Invalid badge UVs: \(uv)") }
        print("PASS \(name) · \(badge.faceCount) faces · \(uv.islandCount) UV islands · two finishes")
    }
}

@main enum ArtistCase {
    @MainActor static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("Artist case failed: \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor static func run() throws {
        guard CommandLine.arguments.count == 2 else { throw CaseFailure("Usage: artist-case output.macpoly") }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CaseFailure("Choose a new destination") }
        var player = Player()
        try player.author()
        let badge = Badge()
        try badge.install(on: &player)
        try player.revise(url)
        try badge.verify(original: player.scene, restored: PackageReader().read(at: url).snapshot)
    }
}
