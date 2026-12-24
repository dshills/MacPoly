#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation

/// A character while its triangle budget is chosen.
extension InterfacePicture {
    static let budgets: [InterfacePicture] = {
        let small = NSSize(width: 1024, height: 700), full = NSSize(width: 1728, height: 1080)
        return [(small, StudioAppearance.dark), (small, .light), (full, .dark), (full, .light)].flatMap { size, look -> [InterfacePicture] in
            let end = (size == small ? "-small" : "") + (look == .light ? "-light" : "")
            return [
                InterfacePicture("budget-800" + end, size: size, appearance: look, settle: 2500) { try await budget($0) { $0.triangles = 800 } },
                InterfacePicture("budget-protected" + end, size: size, appearance: look, settle: 2500) { controller in
                    let choices = controller.macPolyDocument.editorState
                    try await budget(controller) { settings in
                        settings.triangles = 800
                        guard case .budget(let session) = choices.modalSession else { return }
                        for choice in choices.committedSnapshot.budgetChoices(for: session.objectID) where choice.title.contains("Head") || choice.title.contains("Hand") { settings.protected.formUnion(choice.parts) }
                    }
                },
                InterfacePicture("budget-refused" + end, size: size, appearance: look, settle: 2500) { controller in
                    let choices = controller.macPolyDocument.editorState
                    try await budget(controller) { settings in
                        settings.triangles = 300
                        settings.protection = 1
                        guard case .budget(let session) = choices.modalSession else { return }
                        for choice in choices.committedSnapshot.budgetChoices(for: session.objectID) where choice.title.contains("Head") { settings.protected.formUnion(choice.parts) }
                    }
                }
            ]
        }
    }()

    private static func budget(_ controller: StudioWindowController, _ change: @escaping (inout TriangleBudget) -> Void) async throws {
        let state = controller.macPolyDocument.editorState
        let made = try state.snapshot.characterCommand(CharacterBody(), name: "Hero", at: .zero, turn: 0, moves: .init())
        let others = state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id)
        guard state.commit(.batch(commands: [.deleteObjects(objectIDs: others, keepChildren: false), made.command], label: "Set Up Picture")),
              let hero = state.snapshot.objects.values.first(where: { $0.kind.meshData?.skinBinding != nil }), let data = hero.kind.meshData, let mesh = state.snapshot.meshes[data.meshID] else { throw CocoaError(.featureUnsupported) }
        let fine = try mesh.subdivideFaces(faceIDs: nil, cuts: 1).get()
        guard state.commit(.batch(commands: [.replaceMesh(meshID: data.meshID, newMesh: fine, label: "Set Up Picture")] + state.snapshot.carryingVertexData(data.meshID, from: mesh, to: fine, sources: []), label: "Set Up Picture")) else { throw CocoaError(.featureUnsupported) }
        state.updateSelection { $0.selectedObjectIDs = [hero.id]; $0.activeObjectID = hero.id }
        state.frameSelection()
        state.beginTriangleBudget()
        state.changeTriangleBudget(change)
    }
}
#endif
