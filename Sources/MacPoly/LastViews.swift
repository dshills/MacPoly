import Foundation
import PolyCore

/// Where each project was last looked at from, so that coming back feels like never having left.
/// Kept with the app's preferences and never in a project. Used once a look is chosen.
@MainActor
enum LastViews {
    private struct Entry: Codable { var project: UUID; var camera: PersistedEditorCamera; var onStage: Bool? }
    private static let key = "macpoly.viewport.lastViews"
    private static let limit = 60
    private static var defaults: UserDefaults { UserPreferences.shared.defaults }

    private static var entries: [Entry] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// A project that was never saved cannot be reopened, so it is not remembered.
    static func remember(_ document: MacPolyDocument) {
        guard BeautifulView.shared.look != nil, document.fileURL != nil else { return }
        let project = document.editorState.snapshot.documentID.rawValue
        let latest = Entry(project: project, camera: document.editorState.editorCamera.persisted, onStage: document.editorState.showsStage)
        let kept = [latest] + entries.filter { $0.project != project }.prefix(limit - 1)
        if let data = try? JSONEncoder().encode(kept) { defaults.set(data, forKey: key) }
    }

    /// False for projects last seen before this was remembered.
    static func wasOnStage(_ project: DocumentID) -> Bool { entries.first { $0.project == project.rawValue }?.onStage ?? false }

    static func camera(of project: DocumentID) -> EditorCameraState? {
        guard BeautifulView.shared.look != nil else { return nil }
        return entries.first { $0.project == project.rawValue }.map { EditorCameraState(persisted: $0.camera) }
    }
}
