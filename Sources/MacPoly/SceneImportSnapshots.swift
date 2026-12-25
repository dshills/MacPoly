#if DEBUG
import AppKit
import PolyCore
import PolyExchange
import SwiftUI

/// Pictures of the import window when a changed file comes back: a plain change, and one that needs an answer.
@MainActor
extension InterfacePicture {
    private static var replacedDocuments: [MacPolyDocument] = []

    private static func crate(_ kinds: [(String, PrimitiveKind, SIMD3<Double>)], to file: URL) throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Crate")
        for (name, kind, place) in kinds {
            scene = try DocumentReducer.apply(command: .addPrimitive(name: name, kind: kind, transform: Transform(translation: place)), to: scene, selection: SelectionState()).get().snapshot
        }
        try GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: scene).requiredLossCodes)).data.write(to: file)
    }

    private static func returning(_ name: String, light: Bool, edited: Bool) -> InterfacePicture {
        InterfacePicture(name, size: NSSize(width: 1000, height: 720), appearance: light ? .light : .dark, settle: 4000) { controller in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("Market Stall.glb")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try crate([("Counter", .cube(), .zero), ("Barrel", .cylinder(), [2, 0, 0])], to: file)
            let start = try SceneImportPlan.add([SceneImportSettings().read(file)], to: .makeEmpty(name: "Village")).snapshot
            let document = MacPolyDocument(imported: start), state = document.editorState
            replacedDocuments.append(document)
            if edited, let mesh = state.snapshot.objects.values.first(where: { $0.name == "Counter" })?.kind.meshData.flatMap({ state.snapshot.meshes[$0.meshID] }) {
                let taller = try mesh.rebuildingWithPositions(mesh.vertices.map { SIMD3($0.position.x, $0.position.y * 1.5, $0.position.z) }).get().clone(withNewID: mesh.meshID)
                _ = state.commit(.replaceMesh(meshID: mesh.meshID, newMesh: taller, label: "Taller"))
            }
            try crate([("Counter", .uvSphere(), .zero), ("Barrel", .cylinder(), [3, 0, 0]), ("Lantern", .cone(), [0, 2, 0])], to: file)
            let palette = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: SceneImportView(editor: state, family: .any, files: [file], dismiss: {})
                .padding(20).frame(width: 760).background(palette.window).environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.isReleasedWhenClosed = false
            controller.window?.beginSheet(window) { _ in }
        }
    }

    static var returningFiles: [InterfacePicture] {
        [returning("import-again", light: false, edited: false), returning("import-again-light", light: true, edited: false),
         returning("import-again-edited", light: false, edited: true), returning("import-again-edited-light", light: true, edited: true)]
    }
}
#endif
