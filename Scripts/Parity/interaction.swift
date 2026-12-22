import AppKit
import MacPoly
import PolyCore
import PolyExchange
import PolyStorage

// This probe uses only its own document and views. It does not exercise
// system focus routing, another process, assistive technology or physical input.
@main @MainActor
struct InteractionProbe {
    static func viewport(_ root: NSView) -> ViewportMTKView? {
        if let view = root as? ViewportMTKView { return view }
        for child in root.subviews {
            if let view = viewport(child) { return view }
        }
        return nil
    }

    static func main() async throws {
        guard let dir = ProcessInfo.processInfo.environment["MACPOLY_RECOVERY_DIR"],
              !dir.isEmpty, !FileManager.default.fileExists(atPath: dir),
              ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1" else { exit(2) }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let doc = MacPolyDocument()
        let controller = StudioWindowController(document: doc)
        doc.addWindowController(controller)
        let window = controller.window!
        let root = window.contentView!
        window.setContentSize(NSSize(width: 1024, height: 700))
        window.alphaValue = 0
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        root.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        guard let view = viewport(root), window.makeFirstResponder(view) else { exit(3) }
        let state = doc.editorState
        let original = state.committedSnapshot
        let source = Data("v 0 0 0\nv 1 0 0\nv 0 1 0\no A\nf 1 2 3\no B\nf 3 2 1".utf8)
        let imported = try await Task.detached { try importOBJ(data: source, name: "Pair") }.value
        let separate = MacPolyDocument(imported: imported.snapshot)
        var partial = imported.snapshot
        partial.isReadOnly = true
        let preview = MacPolyDocument(imported: partial)
        guard separate.fileURL == nil, separate.isDocumentEdited, !preview.isDocumentEdited,
              preview.editorState.committedSnapshot.isReadOnly,
              separate.editorState.committedSnapshot.objects.count == 2,
              doc.editorState.committedSnapshot.semanticHash() == original.semanticHash() else { exit(8) }
        let command = try await Task.detached { try imported.appendCommand(to: original) }.value
        guard state.commit(command), state.history.undoCount == 1,
              state.committedSnapshot.objects.count == original.objects.count + 2 else { exit(9) }
        state.performUndo()
        guard state.committedSnapshot.semanticHash() == original.semanticHash() else { exit(10) }
        print("Verified separate imports, read-only preview and one-step scene undo.")
        let events: [(String, UInt16, String)] = [("\t",48,"Edit"), ("1",18,"vert"), ("2",19,"edge"),
                                               ("3",20,"face"), ("\t",48,"object")]
        for (key, code, word) in events {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
            view.keyDown(with: event)
            try await Task.sleep(for: .milliseconds(100))
            root.layoutSubtreeIfNeeded()
            guard view.accessibilityIdentifier() == "macpoly.viewport",
                  view.accessibilityLabel() == "3D Viewport",
                  let value = view.accessibilityValue() as? String,
                  state.selectionSummaryText.contains(word),
                  value.hasPrefix(state.selectionSummaryText + ",") else { exit(4) }
            print("Viewport accessibility value", value)
            if key == "3" {
                guard let face = state.activeMeshHandle?.faces.first?.id else { exit(11) }
                state.updateSelection { $0.selectedFaceIDs = [face] }
                for (command, count) in [("select.boundary", 4), ("select.smallerRegion", 1),
                                         ("select.boundary", 4), ("select.largerRegion", 5)] {
                    state.executeCommand(id: command)
                    for _ in 0..<100 where state.selection.totalComponentCount != count {
                        try await Task.sleep(for: .milliseconds(10))
                    }
                    guard state.selection.totalComponentCount == count,
                          state.history.undoCount == 0 else { exit(12) }
                }
                print("Verified boundary and region selection through editor commands.")
                guard let mesh = state.activeMeshHandle else { exit(13) }
                let island = try mesh.linkedUVSelection(faceIDs: [face])
                state.updateSelection { $0.selectUV(island, on: mesh, additive: false) }
                guard state.selection.selectedCornerIDs == island.corners, state.history.undoCount == 0 else { exit(14) }
                let flipped = try mesh.transformingUVSelection(.flipU, cornerIDs: island.corners)
                guard flipped.contentHashHex != mesh.contentHashHex,
                      state.commit(.replaceMesh(meshID: mesh.meshID, newMesh: flipped, label: "Flip U")),
                      state.history.undoCount == 1 else { exit(15) }
                state.performUndo()
                guard state.activeMeshHandle?.contentHashHex == mesh.contentHashHex else { exit(16) }
                print("Verified UV island selection, flip and one-step undo.")
            }
        }
        guard let id = state.selection.activeObjectID,
              state.committedSnapshot.semanticHash() == original.semanticHash(),
              state.commit(.renameObject(objectID: id, newName: "Recovery probe")) else { exit(5) }
        doc.triggerImmediateRecoveryCheckpointIfDirty()
        let manager = AppRecoveryCoordinator.shared.manager
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(100))
            let items = try await manager.discoverRecoverableDocuments()
            guard let item = items.first(where: { $0.documentID == original.documentID }) else { continue }
            let copy = try await manager.openRecoveredCopy(from: item).snapshot
            guard copy.documentID != original.documentID, copy.objects[id]?.name == "Recovery probe",
                  state.committedSnapshot.documentID == original.documentID, doc.fileURL == nil else { exit(6) }
            print("Verified a distinct unsaved recovery copy with the edited object.")
            return
        }
        exit(7)
    }
}
