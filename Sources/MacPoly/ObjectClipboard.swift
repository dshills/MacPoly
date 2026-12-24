import AppKit
import PolyCore
import PolyEvaluation
import simd

/// Copied objects, shared by all open projects. Copying anything else, here or in another app, replaces them.
@MainActor
enum ObjectClipboard {
    private static let kind = NSPasteboard.PasteboardType("com.macpoly.objects")
    /// Test runs have a clipboard of their own, so that they never replace what the user copied.
    private static let board = UserPreferences.shared.isIsolated ? NSPasteboard(name: .init("com.macpoly.isolated")) : NSPasteboard.general
    private static var held: (clip: ObjectClip, change: Int)?
    private static var pastes: [DocumentID: Int] = [:]

    static func put(_ clip: ObjectClip) {
        board.clearContents()
        // Other apps get the names, and the marker shows whose copy this is.
        board.setString(clip.names.joined(separator: "\n"), forType: .string)
        board.setString("objects", forType: kind)
        held = (clip, board.changeCount)
        pastes = [:]
    }

    static var clip: ObjectClip? {
        guard let held, held.change == board.changeCount else { return nil }
        return held.clip
    }

    /// Every further copy in the same project steps aside, so that it does not hide inside the one before.
    static func offset(in document: DocumentSnapshot) -> SIMD3<Double> {
        guard let clip else { return .zero }
        return SIMD3(0.5 * Double(pastes[document.documentID, default: 0] + (clip.overlapsOriginals(in: document) ? 1 : 0)), 0, 0)
    }

    static func pasted(in document: DocumentID) { pastes[document, default: 0] += 1 }
}

extension DocumentEditorState {
    /// Nil when objects can be copied now, or what to do first.
    var copyObstacle: String? {
        if selection.mode != .object { return "Go back to Object mode to copy whole objects." }
        return selection.selectedObjectIDs.isEmpty ? "Select objects to copy first." : nil
    }

    var pasteObstacle: String? {
        if snapshot.isReadOnly { return "This project is read-only." }
        if hasActivePreview { return "Apply or cancel the active preview first." }
        return ObjectClipboard.clip == nil ? "Copy objects first, in this project or another open one." : nil
    }

    @discardableResult
    func copySelectedObjects() -> Bool {
        if let copyObstacle { reportTransientError(copyObstacle); return false }
        do {
            // A running preview is not part of the document yet.
            let clip = try BoneAttachmentMotion.copy(selection.selectedObjectIDs, in: committedSnapshot, at: attachmentMoment)
            ObjectClipboard.put(clip)
            statusBannerMessage = "Copied \(Self.counted(clip.names)). Paste here or in another open project."
            return true
        } catch { reportTransientError(error.localizedDescription); return false }
    }

    func cutSelectedObjects() {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        let ids = selection.selectedObjectIDs, names = ids.compactMap { snapshot.objects[$0]?.name }
        guard copySelectedObjects() else { return }
        do {
            if commit(try snapshot.cutObjects(ids)) { statusBannerMessage = "Cut \(Self.counted(names)). Paste here or in another open project." }
        } catch { reportTransientError(error.localizedDescription) }
    }

    func pasteObjects(inPlace: Bool = false) {
        if let pasteObstacle { reportTransientError(pasteObstacle); return }
        guard let clip = ObjectClipboard.clip else { return }
        do {
            if selection.mode != .object { setInteractionMode(.object) }
            let near = selection.activeObjectID.flatMap { snapshot.objects[$0]?.collectionID }
            let paste = try snapshot.paste(clip, into: near, offset: inPlace ? .zero : ObjectClipboard.offset(in: snapshot))
            let before = Set(snapshot.objects.keys)
            guard commit(paste.command) else { return }
            bringIntoView(snapshot.objectOrder.filter { !before.contains($0) })
            ObjectClipboard.pasted(in: snapshot.documentID)
            statusBannerMessage = (["Pasted \(Self.counted(clip.names))."] + paste.notes).joined(separator: " ")
        } catch { reportTransientError(error.localizedDescription) }
    }

    private static func counted(_ names: [String]) -> String { names.count == 1 ? names[0] : "\(names.count) objects" }
}

/// The Edit menu sends these down the responder chain. A text field answers first, and the project window when none is in use.
extension StudioWindowController {
    @objc func copy(_ sender: Any?) { state.copySelectedObjects() }
    @objc func cut(_ sender: Any?) { state.cutSelectedObjects() }
    @objc func paste(_ sender: Any?) { state.pasteObjects() }
    @objc func pasteInPlaceAction(_ sender: Any?) { state.pasteObjects(inPlace: true) }

    /// Nil for menu items that are not about the clipboard.
    func validateClipboardItem(_ item: NSMenuItem) -> Bool? {
        let open = window?.attachedSheet == nil
        switch item.action {
        case #selector(copy(_:)): return open && state.copyObstacle == nil
        case #selector(cut(_:)): return open && state.copyObstacle == nil && !state.hasActivePreview && !state.snapshot.isReadOnly
        case #selector(paste(_:)), #selector(pasteInPlaceAction(_:)): return open && state.pasteObstacle == nil
        default: return nil
        }
    }
}
