import PolyCore
import PolyEvaluation
import SwiftUI

/// What the panel shows while the canvas shows smoke as a mesh, or a mesh as fog.
public struct VolumeMeshSession: Sendable, Equatable {
    public let objectIDs: [ObjectID]
    /// Smoke or fire that becomes a mesh, or fog that a mesh becomes.
    public let kind: SceneVolume.Kind
    /// The moment that becomes a mesh, counted in frames of the bake.
    public let frame: Double
    public var settings = VolumeToMesh()
    public var fog = MeshToFog()
    var makesFog: Bool { kind == .fog }
    var title: String { makesFog ? "Mesh to Fog" : "\(kind.title) to Mesh" }
    /// Triangles of the mesh in the canvas, or nil until the first one is there.
    public var triangles: Int?
    /// Every preview stands for the same new object and material.
    let newObject = ObjectID(), newMaterial = MaterialID()
    var turn = 0
    var isWorking = true
    var appliesWhenReady = false
    var showsTriangles = false

    var summary: String {
        if makesFog { return isWorking ? "Working…" : "Softness \(Self.percent(fog.softness))" }
        return triangles.map { "Keeps \(Self.percent(settings.keep)) · \($0.formatted(.number)) triangles" } ?? (isWorking ? "Working…" : "No mesh yet")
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
        modalSession = .volumeMesh(VolumeMeshSession(objectIDs: [id], kind: volume.kind, frame: frame))
        runVolumeMesh()
    }

    /// Shows the selected meshes as fog of the same shape, to adjust and apply.
    func beginMeshFog() {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        if selection.mode != .object { setInteractionMode(.object) }
        let ids = selection.selectedObjectIDs.filter { snapshot.objects[$0]?.kind.meshData != nil }
        if let reason = snapshot.refusesMeshToFog(ids) { reportTransientError(reason); return }
        guard personMayEdit(), currentPacket != nil else { return }
        stopPlayback()
        guard case .success = history.beginPreview(label: "Mesh to Fog") else { return }
        showInspector = true
        fogSource = currentPacket
        modalSession = .volumeMesh(VolumeMeshSession(objectIDs: ids, kind: .fog, frame: 0))
        runVolumeMesh()
    }

    func changeMeshFog(_ change: (inout MeshToFog) -> Void) {
        guard case .volumeMesh(var session) = modalSession else { return }
        let old = session.fog
        change(&session.fog)
        session.fog.softness = min(max(session.fog.softness, 0), 1)
        guard session.fog != old else { return }
        modalSession = .volumeMesh(session)
        runVolumeMesh()
    }

    /// Dragging in the canvas changes what matters most.
    func dragVolumeMesh(from start: VolumeMeshSession, by share: Double) {
        if start.makesFog { changeMeshFog { $0.softness = start.fog.softness + share } } else { changeVolumeMesh { $0.keep = start.settings.keep + share } }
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
        let scene = history.committedSnapshot, token = history.request, asked = session, packet = fogSource
        previewJob?.cancel()
        previewJob = Task { @MainActor [weak self] in
            // A drag sends many values. Only the one it rests on for a moment is worth the work.
            try? await Task.sleep(for: .milliseconds(asked.turn == 1 ? 0 : 25))
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws -> (command: DocumentCommand, triangles: Int?) in
                    if asked.makesFog, let packet { return (try scene.meshToFog(asked.objectIDs, in: packet, asked.fog, objectID: asked.newObject).command, nil) }
                    let made = try scene.volumeToMesh(asked.objectIDs[0], at: asked.frame, asked.settings, objectID: asked.newObject, materialID: asked.newMaterial)
                    return (made.command, made.mesh.triangleCount)
                }
            }.value
            guard !Task.isCancelled, let self, case .volumeMesh(var now) = self.modalSession, now.turn == asked.turn else { return }
            now.isWorking = false
            do {
                let made = try result.get()
                _ = try self.history.updatePreview(command: made.command, for: token).get()
                now.triangles = made.triangles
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
            if session.makesFog { fog } else { mesh }
            if let problem = editor.editPreviewError {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.caption)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.volumeMesh.problem")
            }
        }
    }

    @ViewBuilder private var fog: some View {
        StudioSlider(title: "Softness", value: session.fog.softness, range: MeshToFog.softnessRange, format: VolumeMeshSession.percent) { new in
            editor.changeMeshFog { $0.softness = new }
        }
        .help("At 0 the outline stays crisp. Higher values melt it into a cloud.")
        .accessibilityIdentifier("macpoly.meshFog.softness")
        StudioSlider(title: "Detail", value: Double(session.fog.detail), range: Self.range(MeshToFog.detailRange), format: { "\(Int($0.rounded()))" }) { new in
            editor.changeMeshFog { $0.detail = Int(new.rounded()) }
        }
        .help("How fine the shape is along its longest side. More shows smaller parts, such as fingers.")
        .accessibilityIdentifier("macpoly.meshFog.detail")
        Toggle(session.objectIDs.count == 1 ? "Hide the mesh afterwards" : "Hide the meshes afterwards",
               isOn: Binding(get: { session.fog.hidesSource }, set: { on in editor.changeMeshFog { $0.hidesSource = on } }))
            .accessibilityIdentifier("macpoly.meshFog.hides")
        StudioHint("Color, thickness and drifting patches are below, once you apply it.")
    }

    @ViewBuilder private var mesh: some View {
        Group {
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
        }
    }

    private static func range(_ whole: ClosedRange<Int>) -> ClosedRange<Double> { Double(whole.lowerBound)...Double(whole.upperBound) }
}
