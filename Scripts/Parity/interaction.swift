import AppKit
import MacPoly
import PolyCore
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
