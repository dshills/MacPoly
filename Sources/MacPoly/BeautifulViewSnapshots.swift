#if DEBUG
import AppKit
import PolyCore
import PolyMetal
import PolyStorage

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
        func picture(_ moment: String, scene: @escaping @MainActor () throws -> DocumentSnapshot,
                     _ prepare: @escaping @MainActor (DocumentEditorState) -> Void) -> InterfacePicture {
            var picture = InterfacePicture("beauty-\(look.rawValue)-\(moment)-\(appearance.rawValue)", appearance: appearance, settle: 1500) { controller in
                BeautifulView.shared.look = look
                BeautifulView.shared.plainCanvas = moment.hasSuffix("-old") ? 1 : 0.42
                let state = controller.macPolyDocument.editorState
                state.startBeautiful()
                prepare(state)
                func canvases(_ view: NSView) -> [ViewportMTKView] {
                    ((view as? ViewportMTKView).map { [$0] } ?? []) + view.subviews.flatMap(canvases)
                }
                InterfaceSnapshots.isReady = { [weak controller] in
                    let shown = controller?.window?.contentView.map(canvases) ?? []
                    return !shown.isEmpty && shown.allSatisfy { canvas in
                        canvas.renderer.isSettled || canvas.renderer.currentPacket.map { !canvas.renderer.showsStage(for: $0) } == true
                    }
                }
            }
            picture.scene = scene
            return picture
        }
        return [
            picture("start", scene: { try StarterScene.make(look: look) }) { $0.frameNewScene(margin: 0.12) },
            picture("open", scene: { try openedModel() }) { $0.frameNewScene(margin: 0.06) },
            picture("new", scene: { newObject() }) { state in
                state.frameNewScene()
                guard let torus = state.snapshot.objects.values.first(where: { $0.name == "Torus" }) else { return }
                state.setSelectionDirectly(SelectionState(selectedObjectIDs: [torus.id], activeObjectID: torus.id))
            },
            picture("edit", scene: { try StarterScene.make(look: look) }) { state in
                state.frameNewScene(margin: 0.12)
                guard let block = state.snapshot.objects.values.first(where: { $0.name == "Block" }) else { return }
                state.setSelectionDirectly(SelectionState(selectedObjectIDs: [block.id], activeObjectID: block.id))
                state.setInteractionMode(.edit)
                state.setComponentDomain(.face)
            },
            // The hardest colors for an orange selection.
            picture("edges", scene: { try StarterScene.make(look: look) }) { state in
                select(state, "Ring", .edge) { mesh in Set(mesh.edges.enumerated().filter { $0.offset % 9 == 0 }.map(\.element.id)) }
            },
            picture("faces", scene: { try StarterScene.make(look: look) }) { state in
                select(state, "Plinth", .face) { mesh in Set(mesh.faces.filter { $0.cornerCount > 4 }.map(\.id)).union(mesh.faces.prefix(6).map(\.id)) }
            },
            picture("below", scene: { try StarterScene.make(look: look) }) { state in
                state.frameNewScene(margin: 0.12)
                state.editorCamera.pitch = -0.30
                state.reevaluateScene()
            },
            picture("added", scene: { try StarterScene.make(look: look) }) { state in
                _ = state.commit(.addPrimitive(kind: state.fitting(.cube()), materialID: nil))
                state.setSelectionDirectly(SelectionState())
                state.frameNewScene(margin: 0.12)
            },
            picture("lit", scene: { try example("Windmill") }) { $0.frameNewScene(margin: 0.06) },
        ] + ["", "-old"].flatMap { canvas in
            [("plain", "Windmill"), ("plainrobot", "ArticulatedRobot")].map { moment, name in
                picture(moment + canvas, scene: { try example(name) }) { state in
                    state.frameNewScene(margin: 0.06)
                    state.toggleBeautifulView()
                    guard let first = state.snapshot.objectOrder.first(where: { state.snapshot.objects[$0]?.kind.meshData != nil }) else { return }
                    state.setSelectionDirectly(SelectionState(selectedObjectIDs: [first], activeObjectID: first))
                }
            }
        }
    }

    private static func select(_ state: DocumentEditorState, _ name: String, _ domain: ComponentDomain, _ parts: (MeshHandle) -> Set<UInt64>) {
        state.frameNewScene(margin: 0.12)
        guard let object = state.snapshot.objects.values.first(where: { $0.name == name }),
              let id = object.kind.meshData?.meshID, let mesh = state.snapshot.meshes[id] else { return }
        state.setSelectionDirectly(SelectionState(selectedObjectIDs: [object.id], activeObjectID: object.id))
        state.setInteractionMode(.edit)
        state.setComponentDomain(domain)
        var selection = state.selection
        if domain == .edge { selection.selectedEdgeIDs = parts(mesh) } else { selection.selectedFaceIDs = parts(mesh) }
        state.setSelectionDirectly(selection)
    }

    private static func example(_ name: String) throws -> DocumentSnapshot {
        let root = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_EXAMPLES"] ?? "Examples"
        return try PackageReader().read(at: URL(fileURLWithPath: root).appendingPathComponent("\(name).macpoly"), recoveryAvailable: false).snapshot
    }

    /// The robot example on its own, without its laboratory and lights, like a model someone else made.
    private static func openedModel() throws -> DocumentSnapshot {
        var scene = try example("ArticulatedRobot")
        let extra = Set(scene.objects.values.filter { !$0.name.hasPrefix("MacPolyBot") }.map(\.id))
        for id in extra { scene.objects[id] = nil }
        scene.objectOrder.removeAll { extra.contains($0) }
        for id in Array(scene.collections.keys) { scene.collections[id]?.objectIDs.removeAll { extra.contains($0) } }
        scene.environment = EnvironmentSettings()
        scene.renderSettings.activeCameraID = nil
        scene.name = "Robot"
        return scene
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
