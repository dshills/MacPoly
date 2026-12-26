import Observation
import PolyCore
import PolyEvaluation
import SwiftUI

/// Draws the surfaces beside the interface and shows them in the canvas as they come, until the artist keeps them or not.
@MainActor
@Observable
final class RealisticSession {
    /// Set while there is more to come.
    private(set) var progress: Double?
    /// What is on show and waits for a decision.
    private(set) var shown: RealisticTouch.Result?
    private(set) var without = Set<RealisticTouch.Part>()
    @ObservationIgnored private var wholeScene = false
    @ObservationIgnored private var ids = [ObjectID]()
    @ObservationIgnored private var corrections = [String: RealMaterial.ID]()
    /// Worn edges of the scene on show. It goes when the decision is made.
    @ObservationIgnored private var memory = RealisticTouch.Memory()
    @ObservationIgnored private var job: Task<RealisticTouch.Result, any Error>?
    @ObservationIgnored private var serial = 0
    /// Stage and worn objects of the latest result on show.
    @ObservationIgnored private var newest: (Int, Int)?
    /// The state of the document that the next result may go onto.
    @ObservationIgnored private var token: HistoryRequest?

    /// A sketch is there to look at. Its pictures are too small to keep.
    var mayKeep: Bool { shown.map { $0.stage > .sketch } ?? false }

    /// Ends the drawing. What is finished stays on show, except a sketch.
    func stop(in editor: DocumentEditorState) {
        endJob()
        if shown != nil, !mayKeep { finish(keeping: false, in: editor) }
    }

    private func endJob() {
        serial += 1
        job?.cancel()
        job = nil
        progress = nil
    }

    func start(_ ids: [ObjectID], wholeScene: Bool, in editor: DocumentEditorState) {
        guard editor.personMayEdit() else { return }
        guard !editor.hasActivePreview, editor.activePaintStroke == nil else {
            editor.reportTransientError("Apply or cancel the active preview first.")
            return
        }
        self.wholeScene = wholeScene
        (self.ids, corrections, without, memory, shown) = (ids, [:], [], .init(), nil)
        draw(in: editor)
    }

    /// Shows the scene again with another surface for one material.
    func correct(_ change: RealisticTouch.Change, to surface: RealMaterial.ID, in editor: DocumentEditorState) {
        guard shown != nil, editor.history.hasActivePreview, surface != change.surface else { return }
        corrections[change.key] = surface
        draw(in: editor)
    }

    /// Shows the scene again with or without one part. One part always stays, since without any there is nothing to show.
    func set(_ part: RealisticTouch.Part, on: Bool, in editor: DocumentEditorState) {
        guard let shown, editor.history.hasActivePreview, on == without.contains(part), on || shown.offered.subtracting(without) != [part] else { return }
        if on { without.remove(part) } else { without.insert(part) }
        draw(in: editor)
    }

    /// What was on show stays there until the first new result replaces it.
    private func draw(in editor: DocumentEditorState) {
        endJob()
        let serial = serial, ids = ids, corrections = corrections, without = without, memory = memory
        // The preview changes only what is on show. Every result starts from the document below it.
        let snapshot = editor.history.currentSnapshot, camera = editor.editorCamera
        let viewer = RealisticTouch.Viewer(eye: camera.eyePosition, target: camera.target)
        token = editor.history.request
        progress = 0
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                guard let self, self.serial == serial, self.progress != nil else { return }
                self.progress = max(self.progress ?? 0, value)
            }
        }
        newest = nil
        let show: @Sendable (RealisticTouch.Result) -> Void = { [weak self, weak editor] result in
            Task { @MainActor in
                // Results may arrive in another order than they were made. Nothing older goes over a newer one.
                guard let self, let editor, self.serial == serial, self.job != nil else { return }
                let place = (result.stage.rawValue, result.wornObjects)
                if let newest = self.newest, newest >= place { return }
                self.newest = place
                self.present(result, in: editor)
            }
        }
        let sceneLook = wholeScene
        let job = Task.detached(priority: .userInitiated) {
            try RealisticTouch.make(objects: ids, in: snapshot, corrections: corrections, without: without, sceneLook: sceneLook, memory: memory, viewer: viewer, progress: report, show: show)
        }
        self.job = job
        Task { [weak self, weak editor] in
            let result = await job.result
            guard let self, let editor, self.serial == serial else { return }
            self.job = nil
            self.progress = nil
            do {
                self.present(try result.get(), in: editor)
            } catch is CancellationError {
            } catch {
                editor.reportTransientError(error.localizedDescription)
                if !self.mayKeep { self.finish(keeping: false, in: editor) }
            }
        }
    }

    private func present(_ made: RealisticTouch.Result, in editor: DocumentEditorState) {
        guard let token, editor.history.accepts(token), editor.activePaintStroke == nil, shown != nil || !editor.hasActivePreview else {
            endJob()
            // Only a preview of ours may go.
            if shown != nil, editor.history.hasActivePreview { editor.cancelVolumePreview() }
            shown = nil
            editor.reportTransientError("The document changed meanwhile. Nothing was applied. Try again.")
            return
        }
        guard let command = made.command else {
            finish(keeping: false, in: editor)
            editor.statusBannerMessage = "Everything here already has a surface of its own."
            return
        }
        guard editor.history.hasActivePreview || editor.beginVolumePreview(label: RealisticTouch.label) else { return endJob() }
        if let problem = editor.updateVolumePreview(command) {
            endJob()
            shown = nil
            editor.cancelVolumePreview()
            editor.reportTransientError(problem)
            return
        }
        self.token = editor.history.request
        let isFirst = shown == nil
        shown = made
        if isFirst, editor.shadingMode == .solid || editor.shadingMode == .wireframe || (wholeScene && editor.shadingMode == .materialPreview) {
            editor.shadingMode = wholeScene ? .sceneLit : .materialPreview
            editor.reevaluateScene()
        }
    }

    /// Keeping takes what is on show, also while more is still coming.
    func finish(keeping: Bool, in editor: DocumentEditorState) {
        guard !keeping || mayKeep else { return }
        endJob()
        memory = .init()
        guard let made = shown else { return }
        shown = nil
        // Escape or another tool may have ended the preview already.
        guard editor.history.hasActivePreview else { return }
        guard keeping else { return editor.cancelVolumePreview() }
        if editor.commitVolumePreview() {
            editor.statusBannerMessage = wholeScene ? "Applied the realistic scene look." : made.changes.count == 1 ? "One material is more realistic." : "\(made.changes.count) materials are more realistic."
        }
    }

    func previewEnded() {
        guard shown != nil else { return }
        endJob()
        shown = nil
        memory = .init()
    }
}

/// One click for grain, relief, uneven shine and worn edges on everything that is still plain.
struct RealisticSection: View {
    let editor: DocumentEditorState

    private var session: RealisticSession { editor.realistic }
    private var selected: [ObjectID] { editor.selection.selectedObjectIDs.filter { editor.snapshot.objects[$0]?.kind.meshData != nil } }
    private var everything: [ObjectID] { editor.snapshot.objectOrder.filter { editor.snapshot.objects[$0]?.kind.meshData != nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let progress = session.progress {
                HStack(spacing: 8) {
                    ProgressView(value: progress).controlSize(.small)
                    Button("Stop") { session.stop(in: editor) }
                        .help(session.mayKeep ? "Leaves out the worn edges that are not done yet." : "Leaves everything as it was.")
                        .accessibilityIdentifier("macpoly.materials.realistic.stop")
                }
                StudioHint(session.mayKeep ? "Adding worn edges, largest things first…" : session.shown == nil ? "Drawing the surfaces…" : "This is a sketch. Fine detail is on its way…")
            }
            if let shown = session.shown {
                Text("What It Added").font(.system(size: 11.5, weight: .semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 4) {
                    ForEach(RealisticTouch.Part.allCases.filter(shown.offered.contains), id: \.self) { part in
                        Toggle(part.name, isOn: Binding(get: { !session.without.contains(part) }, set: { session.set(part, on: $0, in: editor) }))
                            .toggleStyle(.checkbox).controlSize(.small).font(.system(size: 11.5)).lineLimit(1)
                            .disabled(shown.offered.subtracting(session.without) == [part])
                            .help(part.explanation)
                            .accessibilityIdentifier("macpoly.materials.realistic.part.\(part.rawValue)")
                    }
                }
                ScrollView {
                    // Guesses first, because those are the ones to look at.
                    LazyVStack(spacing: 4) {
                        ForEach(shown.changes.filter { !$0.isNamed } + shown.changes.filter(\.isNamed), id: \.key) { change in row(change) }
                    }
                }
                .frame(maxHeight: min(CGFloat(shown.changes.count) * 26, 200))
                if shown.changes.contains(where: { !$0.isNamed }) { StudioHint("A question mark is a guess. Click it to pick something else.") }
                ForEach(shown.notes, id: \.self) { StudioHint($0) }
                HStack {
                    Button("Cancel") { session.finish(keeping: false, in: editor) }.accessibilityIdentifier("macpoly.materials.realistic.cancel")
                    Button("Keep") { session.finish(keeping: true, in: editor) }.buttonStyle(.borderedProminent)
                        .disabled(!session.mayKeep)
                        .accessibilityIdentifier("macpoly.materials.realistic.keep")
                }
            } else if session.progress == nil {
                Button { session.start(selected.isEmpty ? everything : selected, wholeScene: selected.isEmpty, in: editor) } label: {
                    Label(selected.isEmpty ? "Make the Scene Realistic" : "Make the Selection Realistic", systemImage: "sparkles").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .disabled(everything.isEmpty)
                .help("Preview surface detail and soft edges. With nothing selected, also preview soft shadows, reflections, sunlit haze, glow and cinematic highlights.")
                .accessibilityIdentifier("macpoly.materials.realistic.button")
                if !selected.isEmpty {
                    Button("Make the Scene Realistic") { session.start(everything, wholeScene: true, in: editor) }
                        .help("Include the entire scene, lighting, reflections and render settings.")
                        .accessibilityIdentifier("macpoly.materials.realistic.scene")
                }
            }
        }
        .onChange(of: editor.history.hasActivePreview) { _, active in if !active { session.previewEnded() } }
    }

    private func row(_ change: RealisticTouch.Change) -> some View {
        HStack {
            Text(change.name).lineLimit(1)
            Spacer()
            Menu {
                ForEach(RealisticTouch.choices, id: \.surface) { choice in
                    Button(choice.name) { session.correct(change, to: choice.surface, in: editor) }
                }
            } label: { Text(change.isNamed ? change.surfaceName : "\(change.surfaceName)?").lineLimit(1) }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("Surface of \(change.name)")
            .accessibilityValue(change.surfaceName)
        }
        .font(.system(size: 11.5))
    }
}
