import Observation
import PolyCore
import SwiftUI

/// What the Strips tab has selected, and the drag that is running. Every change goes through `StripEdit`.
@MainActor @Observable
final class StripTool {
    private(set) var selection = Set<UUID>()
    /// What the running drag does, in words.
    private(set) var readout: String?
    @ObservationIgnored private var drag: (clip: ClipID, scene: DocumentSnapshot, last: StripEdit?)?

    var isDragging: Bool { drag != nil }

    func select(_ ids: Set<UUID>) { if selection != ids { selection = ids } }

    /// The selected strips that are still in the clip.
    func strips(in clip: AnimationClip) -> [ActionStrip] {
        (clip.action?.layers ?? []).flatMap(\.strips).filter { selection.contains($0.id) }
    }

    @discardableResult
    func perform(_ edit: StripEdit, editor: DocumentEditorState) -> Bool {
        guard drag == nil, let clip = editor.activeClip else { return false }
        do {
            let next = try editor.snapshot.command(for: edit, clipID: clip.id)
            guard editor.commit(next.command) else { return false }
            switch edit {
            case .muteLayer, .soloLayer, .renameLayer: break
            default: select(next.selection)
            }
            return true
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    /// Opens the keys of a strip and moves the playhead to a time where it plays.
    func editKeys(of strip: ActionStrip, editor: DocumentEditorState) {
        guard let clip = editor.activeClip, perform(.editKeys(strip.id), editor: editor) else { return }
        let first = clip.nearestFrame(atTick: strip.start), last = max(first, clip.nearestFrame(atTick: strip.end) - 1)
        editor.currentFrame = min(max(editor.currentFrame, first), last)
        editor.timeline.tab = .keys
    }

    // MARK: - Drags. Every step starts from the strips as they were, so nothing adds up.

    func begin(_ label: String, editor: DocumentEditorState) -> Bool {
        guard drag == nil, !editor.hasActivePreview, let clip = editor.activeClip else { return false }
        if let refusal = editor.snapshot.keyEditRefusal(clipID: clip.id) { editor.reportTransientError(refusal); return false }
        guard editor.personMayEdit() else { return false }
        editor.stopPlayback()
        guard case .success = editor.history.beginPreview(label: label) else { return false }
        drag = (clip.id, editor.committedSnapshot, nil)
        return true
    }

    /// `text` describes the clip after the edit, which may stop short of the pointer.
    func update(_ edit: StripEdit, readout text: (AnimationClip) -> String, editor: DocumentEditorState) {
        guard let start = drag else { return }
        do {
            let next = try start.scene.command(for: edit, clipID: start.clip)
            guard case .success = editor.history.updatePreview(command: next.command) else { return }
            drag?.last = edit
            select(next.selection)
            editor.reevaluateScene()
            readout = editor.activeClip.map(text)
        } catch { readout = error.localizedDescription }
    }

    func finish(editor: DocumentEditorState) {
        guard let start = drag else { return }
        // Layers that a drag emptied stay until it ends, so that rows do not jump under the pointer.
        if case .move(let ids, let ticks, let layers, true)? = start.last { update(.move(ids, ticks: ticks, layers: layers), readout: { _ in "" }, editor: editor) }
        guard let last = drag?.last, (try? start.scene.applying(last, clipID: start.clip))?.settings != start.scene.clips[start.clip]?.action else {
            return cancel(editor: editor)
        }
        drag = nil
        readout = nil
        let result = editor.history.commitPreview(policy: .warn)
        if !editor.handleHistoryCommitResult(result, retryCommand: nil) {
            editor.history.cancelPreview()
            editor.reevaluateScene()
        }
    }

    func cancel(editor: DocumentEditorState) {
        guard drag != nil else { return }
        drag = nil
        readout = nil
        editor.history.cancelPreview()
        editor.reevaluateScene()
    }
}
