#if DEBUG
import AppKit
import PolyCore
import PolyMetal

/// The same moments in every look, so that they can be compared.
extension InterfacePicture {
    static var beautiful: [InterfacePicture] {
        var pictures: [InterfacePicture] = []
        for look in StageLook.allCases {
            for appearance in [StudioAppearance.dark, .light] { pictures += moments(look, appearance) }
        }
        return pictures
    }

    private static func moments(_ look: StageLook, _ appearance: StudioAppearance) -> [InterfacePicture] {
        func picture(_ moment: String, example: String? = nil, scene: (@MainActor () throws -> DocumentSnapshot)?,
                     _ prepare: @escaping @MainActor (DocumentEditorState) -> Void) -> InterfacePicture {
            var picture = InterfacePicture("beauty-\(look.rawValue)-\(moment)-\(appearance.rawValue)", example: example,
                                           appearance: appearance, settle: 1500) { controller in
                BeautifulView.shared.look = look
                let state = controller.macPolyDocument.editorState
                state.shadingMode = .materialPreview
                prepare(state)
            }
            picture.scene = scene
            return picture
        }
        return [
            picture("start", scene: { try StarterScene.make(look: look) }) { $0.frameNewScene() },
            picture("open", example: "StarterProp", scene: nil) { $0.frameVisibleScene() },
            picture("new", scene: { newObject() }) { $0.frameNewScene() },
            picture("edit", scene: { try StarterScene.make(look: look) }) { state in
                state.frameNewScene()
                guard let block = state.snapshot.objects.values.first(where: { $0.name == "Block" }) else { return }
                state.setSelectionDirectly(SelectionState(selectedObjectIDs: [block.id], activeObjectID: block.id))
                state.setInteractionMode(.edit)
                state.setComponentDomain(.face)
            }
        ]
    }

    /// One shape without a material, as the Add panel makes it, selected.
    private static func newObject() -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let mesh = MeshID()
        for object in scene.objects.values where object.kind.meshData != nil {
            scene.objects[object.id]?.kind = .mesh(MeshObjectData(meshID: mesh, materialSlots: [nil]))
            scene.objects[object.id]?.transform.translation.y = 0.19
            scene.objects[object.id]?.name = "Torus"
        }
        scene.meshes = [mesh: .torus(id: mesh, majorRadius: 0.62, minorRadius: 0.19, majorSegments: 96, minorSegments: 32)]
        scene.meshNames = [mesh: "Torus"]
        return scene
    }
}
#endif
