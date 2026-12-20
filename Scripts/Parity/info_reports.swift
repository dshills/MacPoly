import AppKit
import Foundation
import PolyCore

@main
struct InfoReportsProbe {
    @MainActor
    static func main() throws {
        guard UserPreferences.shared.isIsolated else { throw ProbeFailure("Use --isolated-defaults") }
        var snapshot = DocumentSnapshot.makeEmpty()
        let a = SceneObject(name:"PRIVATE_NAME",collectionID:snapshot.rootCollectionID,kind:.empty)
        let b = SceneObject(name:"Other",collectionID:snapshot.rootCollectionID,kind:.empty)
        for object in [a,b] {
            snapshot.objects[object.id] = object
            snapshot.objectOrder.append(object.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(object.id)
        }
        let editor = DocumentEditorState(initialSnapshot:snapshot)
        let second = DocumentEditorState(initialSnapshot:snapshot)
        let manager = UndoManager()
        manager.groupsByEvent = false
        editor.undoManager = manager
        func check(_ pass: Bool, _ message: String) throws {
            if !pass { throw ProbeFailure(message) }
        }
        let move = DocumentCommand.transformObjects(transforms:[a.id:Transform(translation:[2,0,0])],label:"PRIVATE_LABEL")
        _ = try editor.executeCommand(move)
        guard let row = editor.sessionReports.entries.last(where:{ $0.supportsReplay }) else {
            throw ProbeFailure("Missing replayable operator")
        }
        let before = try editor.history.reviewReplay(row.id)
        editor.updateSelection { $0.selectSingleObject(b.id) }
        try check((try? editor.history.commandForReplay(before)) == nil,"Expected stale selection refusal")
        let approval = try editor.history.reviewReplay(row.id)
        try check((try? second.history.commandForReplay(approval)) == nil,"Expected cross-session refusal")
        _ = try editor.executeCommand(editor.history.commandForReplay(approval))
        try check(manager.canUndo && manager.undoActionName == "Replay Transform Objects","Missing named undo step")
        try check(editor.history.undoCount == 2,"Expected exactly two undo steps")
        try check(editor.snapshot.objects[a.id]?.transform.translation.x == 4,"Wrong repeated move")
        try check(editor.snapshot.objects[b.id]?.transform.translation.x == 0,"Moved current selection")
        manager.undo()
        try check(manager.canRedo && editor.snapshot.objects[a.id]?.transform.translation.x == 2,"Undo failed")
        manager.redo()
        try check(editor.snapshot.objects[a.id]?.transform.translation.x == 4,"Redo failed")
        try check(editor.selection.activeObjectID == b.id,"Selection changed")
        try check(editor.sessionReports.search("PRIVATE").isEmpty,"Operator log leaked private data")
        try check(second.sessionReports.search("",filter:.operations).isEmpty,"Reports crossed editors")
        let kinds = editor.sessionReports.search("",filter:.operations).map(\.kind)
        try check(kinds == [.operation,.operation,.undo,.redo],"Operation sequence mismatch")
        let hash = editor.snapshot.semanticHash()
        editor.sessionReports.clear()
        try check(editor.snapshot.semanticHash() == hash && manager.canUndo,"Clear changed document state")
        manager.undo()
        try check(editor.snapshot.objects[a.id]?.transform.translation.x == 2,"Clear changed undo state")
        print("PASS · two document sessions, stale review refusal, stable target, NSUndoManager undo/redo, redaction, clear")
    }

    struct ProbeFailure: Error {
        let detail: String
        init(_ detail: String) { self.detail = detail }
    }
}

// No windows are created in this command-line host. UserPreferences needs
// this type only to filter open windows when a tabbing setting changes.
final class StudioWindowController: NSWindowController {}
