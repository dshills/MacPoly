import AppKit
import PolyCore
import SwiftUI

/// Remembers the visible part of the meshes being edited, so that a still scene does not cut it again.
@MainActor
final class VisiblePartCache {
    private var shown: [MeshID: (source: MeshHandle, result: MeshHandle?)] = [:]

    /// Hidden faces leave the view, never the document.
    func hideParts(in scene: inout DocumentSnapshot, selection: SelectionState) {
        guard selection.mode == .edit else { shown = [:]; return }
        var next: [MeshID: (source: MeshHandle, result: MeshHandle?)] = [:]
        for object in selection.selectedObjectIDs {
            guard let id = scene.objects[object]?.kind.meshData?.meshID, scene.sculpts[id] == nil, let mesh = scene.meshes[id] else { continue }
            let known = shown[id]
            let part = known?.source === mesh ? known?.result : (mesh.hasHiddenFaces ? try? mesh.hidingSculptedFaces() : nil)
            next[id] = (mesh, part)
            if let part { scene.meshes[id] = part }
        }
        shown = next
    }
}

extension DocumentEditorState {
    func changeVisibility(_ action: VisibilityAction) {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        if curve.refusesMeshTools(self) { return }
        let isolated = snapshot.isolatedObjectIDs != nil
        do {
            guard commit(try snapshot.visibilityCommand(action, selection: selection)) else { return }
            if action == .isolate, !isolated { frameSelection() }
        } catch { reportTransientError(error.localizedDescription) }
    }

    /// A click or a box works on the visible part, where a point can have a copy. The document knows the real one.
    func realComponents(_ ids: Set<UInt64>, of object: ObjectID) -> Set<UInt64> {
        guard let id = snapshot.objects[object]?.kind.meshData?.meshID, let mesh = snapshot.meshes[id] else { return ids }
        return mesh.originalComponents(ids, in: selection.domain)
    }

    /// What Reveal Hidden would bring back, for the note on the canvas. Nil when nothing is hidden.
    var hiddenCountText: String? {
        switch selection.mode {
        case .object:
            let count = snapshot.objects.values.count { !$0.viewportVisible }
            return count == 0 ? nil : count == 1 ? "1 object hidden" : "\(count) objects hidden"
        case .edit:
            let ids = Set(selection.selectedObjectIDs.compactMap { snapshot.objects[$0]?.kind.meshData?.meshID })
            let count = ids.reduce(0) { sum, id in
                guard let mesh = snapshot.meshes[id], mesh.hasHiddenFaces else { return sum }
                return sum + mesh.hiddenFaceCount
            }
            return count == 0 ? nil : count == 1 ? "1 face hidden" : "\(count) faces hidden"
        default: return nil
        }
    }
}

extension StudioWindowController {
    @objc func changeVisibilityAction(_ sender: NSMenuItem) {
        (sender.representedObject as? String).flatMap(VisibilityAction.init).map(state.changeVisibility)
    }

    func validateVisibilityItem(_ item: NSMenuItem) -> Bool {
        guard let id = item.representedObject as? String, let action = VisibilityAction(rawValue: id) else { return false }
        if action == .isolate { item.state = state.snapshot.isolatedObjectIDs == nil ? .off : .on }
        return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
    }
}

extension MainMenuBuilder {
    static func addVisibilityItems(to menu: NSMenu) {
        let hints: [VisibilityAction: String] = [.hide: "H", .hideOthers: "⇧H", .reveal: "⌥H", .isolate: "/"]
        for action in VisibilityAction.allCases {
            let item = menu.addItem(withTitle: "\(action.title) (\(hints[action]!))", action: #selector(StudioWindowController.changeVisibilityAction(_:)), keyEquivalent: "")
            item.representedObject = action.rawValue
        }
    }
}
