#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// Interface pictures of collision that keeps an arch open: the outlines on the canvas, and the Game Asset section.
@MainActor
extension InterfacePicture {
    private static func change(_ state: DocumentEditorState, _ command: DocumentCommand) throws {
        guard state.commit(command) else { throw CheckFailure(description: "Could not set up the picture: \(state.statusBannerMessage ?? "")") }
    }

    private static func gate(_ state: DocumentEditorState) throws -> ObjectID {
        var stone = MaterialResource(name: "Sandstone", baseColorFactor: [0.62, 0.5, 0.36, 1])
        stone.roughnessFactor = 0.9
        stone.metallicFactor = 0
        let mesh = try PrecisionStructuralGenerators.archway()
        let object = SceneObject(name: "Ruined Gate", collectionID: state.snapshot.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stone.id])))
        try change(state, .batch(commands: [
            .deleteObjects(objectIDs: state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }, keepChildren: false),
            .createMaterial(material: stone), .addObject(object: object, mesh: mesh)
        ], label: "Set Up Picture"))
        let made = try GameAssetRealization.hollowCollision(of: object.id, in: state.snapshot)
        try change(state, .batch(commands: [.setGameAsset(objectID: object.id, spec: GameAssetSpec(collisions: made.shapes, hullsFittedTo: made.mesh)), .selectObjects(ids: [object.id])], label: "Set Up Picture"))
        StudioSectionStore.defaults.set(true, forKey: "macpoly.section.open.macpoly.inspector.gameAsset")
        return object.id
    }

    private static func canvas(_ name: String, _ appearance: StudioAppearance = .dark) -> InterfacePicture {
        InterfacePicture("collision-\(name)", size: NSSize(width: 1728, height: 1080), appearance: appearance, settle: 2500) { controller in
            _ = try gate(controller.macPolyDocument.editorState)
        }
    }

    private static func panel(_ name: String, light: Bool = false) -> InterfacePicture {
        InterfacePicture("collision-panel-\(name)", size: NSSize(width: 1024, height: 700), appearance: light ? .light : .dark, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState, id = try gate(state)
            guard let object = state.snapshot.objects[id] else { return }
            let palette = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: ScrollView { GameAssetSection(editor: state, object: object).padding(10) }
                .frame(width: 280, height: 460).background(palette.sidebar).environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 280, height: 460), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    static let collisions: [InterfacePicture] = [canvas("canvas"), canvas("canvas-light", .light), panel("dark"), panel("light", light: true)]
}
#endif
