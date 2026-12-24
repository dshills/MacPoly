import AppKit
import PolyCore
import PolyMCP

extension ActiveAppMCPDocumentHost: VolumeBakeHost {
    public var volumeBakes: any VolumeBakeRunner {
        VolumeAgentBakes { id in
            let front = NSApp.orderedWindows.lazy.compactMap { $0.windowController?.document as? MacPolyDocument }
            let all = NSDocumentController.shared.documents.lazy.compactMap { $0 as? MacPolyDocument }
            let editor = (front.first { $0.editorState.committedSnapshot.documentID == id } ?? all.first { $0.editorState.committedSnapshot.documentID == id })?.editorState
            return editor.map { ($0.volumes, $0) }
        }
    }
}
