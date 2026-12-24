import PolyCore
import PolyEvaluation
import SwiftUI

/// What the Make a Mesh panel shows while the canvas shows the mesh in place of the smoke.
public struct VolumeMeshSession: Sendable, Equatable {
    public let objectID: ObjectID
    public let kind: SceneVolume.Kind
    /// The moment that becomes a mesh, counted in frames of the bake.
    public let frame: Double
    public var settings = VolumeToMesh()
    /// Triangles of the mesh in the canvas, or nil until the first one is there.
    public var triangles: Int?
    /// Every preview stands for the same new object and material.
    let newObject = ObjectID(), newMaterial = MaterialID()
    var turn = 0
    var isWorking = true
    var appliesWhenReady = false
    var showsTriangles = false

    var summary: String {
        triangles.map { "Keeps \(Self.percent(settings.keep)) · \($0.formatted(.number)) triangles" } ?? (isWorking ? "Working…" : "No mesh yet")
    }
    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }
}

extension DocumentEditorState {
    /// Shows the smoke or fire on screen as a mesh, to adjust and apply.
    func beginVolumeMesh(_ id: ObjectID) {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        if let reason = snapshot.refusesVolumeToMesh(id) { reportTransientError(reason); return }
        guard personMayEdit(), let volume = snapshot.objects[id]?.volume else { return }
        stopPlayback()
        let frame = currentPacket?.volumes.first { $0.objectID == id }?.frame ?? Double(currentFrame)
        guard case .success = history.beginPreview(label: "\(volume.kind.title) to Mesh") else { return }
        showInspector = true
        modalSession = .volumeMesh(VolumeMeshSession(objectID: id, kind: volume.kind, frame: frame))
        runVolumeMesh()
    }

    func changeVolumeMesh(_ change: (inout VolumeToMesh) -> Void) {
        guard case .volumeMesh(var session) = modalSession else { return }
        let old = session.settings
        change(&session.settings)
        session.settings.keep = min(max(session.settings.keep, VolumeToMesh.keepRange.lowerBound), VolumeToMesh.keepRange.upperBound)
        guard session.settings != old else { return }
        modalSession = .volumeMesh(session)
        runVolumeMesh()
    }

    func showVolumeMeshTriangles(_ on: Bool) {
        guard case .volumeMesh(var session) = modalSession else { return }
        session.showsTriangles = on
        modalSession = .volumeMesh(session)
    }

    /// Works beside the canvas, so that the sliders stay smooth.
    private func runVolumeMesh() {
        guard case .volumeMesh(var session) = modalSession else { return }
        session.turn += 1
        session.isWorking = true
        modalSession = .volumeMesh(session)
        editPreviewError = nil
        let scene = history.committedSnapshot, token = history.request, asked = session
        previewJob?.cancel()
        previewJob = Task { @MainActor [weak self] in
            // A drag sends many values. Only the one it rests on for a moment is worth the work.
            try? await Task.sleep(for: .milliseconds(asked.turn == 1 ? 0 : 25))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try scene.volumeToMesh(asked.objectID, at: asked.frame, asked.settings, objectID: asked.newObject, materialID: asked.newMaterial) }
            }.value
            guard !Task.isCancelled, let self, case .volumeMesh(var now) = self.modalSession, now.turn == asked.turn else { return }
            now.isWorking = false
            do {
                let made = try result.get()
                _ = try self.history.updatePreview(command: made.command, for: token).get()
                now.triangles = made.mesh.triangleCount
                self.editPreviewError = nil
                self.statusBannerMessage = nil
            } catch {
                now.triangles = nil
                self.editPreviewError = error.localizedDescription
                self.history.invalidatePreviewResult(for: self.history.request)
            }
            let applies = now.appliesWhenReady && self.editPreviewError == nil
            now.appliesWhenReady = false
            self.modalSession = .volumeMesh(now)
            self.reevaluateScene()
            if applies { _ = self.commitModalSession() }
        }
    }

    /// True when Apply has to wait for the mesh that is still being made.
    func holdsVolumeMesh() -> Bool {
        guard case .volumeMesh(var session) = modalSession, session.isWorking else { return false }
        session.appliesWhenReady = true
        modalSession = .volumeMesh(session)
        return true
    }
}

struct VolumeMeshControls: View {
    let editor: DocumentEditorState
    let session: VolumeMeshSession

    private var settings: VolumeToMesh { session.settings }
    private var name: String { session.kind.rawValue }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(session.triangles.map { $0.formatted(.number) } ?? "–").font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .opacity(session.isWorking ? 0.45 : 1)
                    .accessibilityIdentifier("macpoly.volumeMesh.count")
                Text("triangles").foregroundStyle(.secondary)
            }
            StudioSlider(title: "Keep", value: settings.keep, range: VolumeToMesh.keepRange, format: VolumeMeshSession.percent) { new in
                editor.changeVolumeMesh { $0.keep = new }
            }
            .help("More takes in the thin wisps. Less keeps only the thick middle.")
            .accessibilityIdentifier("macpoly.volumeMesh.keep")
            StudioSlider(title: "Detail", value: Double(settings.detail), range: Self.range(VolumeToMesh.detailRange), format: { "\(Int($0.rounded()))" }) { new in
                editor.changeVolumeMesh { $0.detail = Int(new.rounded()) }
            }
            .help("How fine the mesh is along the longest side of the box.")
            .accessibilityIdentifier("macpoly.volumeMesh.detail")
            StudioSlider(title: "Smoothness", value: Double(settings.smoothing), range: Self.range(VolumeToMesh.smoothingRange), format: { "\(Int($0.rounded()))" }) { new in
                editor.changeVolumeMesh { $0.smoothing = Int(new.rounded()) }
            }
            .help("Softens small bumps. At 0 every swirl stays.")
            .accessibilityIdentifier("macpoly.volumeMesh.smoothing")
            Toggle("Hide the \(name) afterwards", isOn: Binding(get: { settings.hidesSource }, set: { on in editor.changeVolumeMesh { $0.hidesSource = on } }))
                .help("The \(name) stays in the scene list, so you can show it again or make a mesh of another moment.")
                .accessibilityIdentifier("macpoly.volumeMesh.hides")
            Toggle("Show triangles", isOn: Binding(get: { session.showsTriangles }, set: { editor.showVolumeMeshTriangles($0) }))
                .accessibilityIdentifier("macpoly.volumeMesh.showTriangles")
            if let problem = editor.editPreviewError {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.volumeMesh.problem")
            }
        }
    }

    private static func range(_ whole: ClosedRange<Int>) -> ClosedRange<Double> { Double(whole.lowerBound)...Double(whole.upperBound) }
}
