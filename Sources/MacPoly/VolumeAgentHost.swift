import AppKit
import PolyCore
import PolyMCP

extension LiveAgent: VolumeBakeHost, VolumeBakeAgent {
    nonisolated var volumeBakes: any VolumeBakeRunner {
        VolumeAgentBakes(agent: self) { [weak self] id in
            guard let project = self?.document, project.editorState.committedSnapshot.documentID == id,
                  NSDocumentController.shared.documents.contains(project) else { return nil }
            return (project.editorState.volumes, project.editorState)
        }
    }

    var bakeName: String { session.name }

    /// What an agent left behind while it was paused is not kept, because nobody can let it go on.
    var bakeTurn: VolumeBakeTurn { session.control.agentMayBuild ? .now : isConnected ? .later : .never }

    func storeBake(_ command: DocumentCommand, in host: some VolumeHost) -> Bool {
        guard let editor = host as? DocumentEditorState else { return false }
        let before = editor.committedSnapshot
        guard let after = try? editor.executeCommand(command, label: "\(session.name): \(command.undoLabel)", author: session.name).snapshot else { return false }
        didFinishBake(from: before, to: after, in: editor)
        return true
    }
}
