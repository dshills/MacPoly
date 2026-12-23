import SwiftUI
import PolyCore
import PolyEvaluation

/// What belongs to a whole animation: its exact frame rate, motion paths in numbers, and baking the mix.
/// The Keys, Curves and Strips tabs edit everything else.
struct ActionEditor: View {
    @Bindable var editor: DocumentEditorState
    let clip: AnimationClip
    @Environment(\.dismiss) private var dismiss
    @State private var settings: ActionSettings
    @State private var path: [(frame: Int, position: SIMD3<Double>)] = []
    @State private var sampleIndex = 0
    @State private var error: String?
    @State private var rateN: Int
    @State private var rateD: Int

    init(editor: DocumentEditorState, clip: AnimationClip) {
        self.editor = editor
        self.clip = clip
        let draft = clip.action ?? ActionSettings()
        _settings = State(initialValue: draft)
        _rateN = State(initialValue: draft.frameRate?.numerator ?? clip.fps)
        _rateD = State(initialValue: draft.frameRate?.denominator ?? 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(clip.name).font(.title2.bold())
            section("Frame rate", "Whole numbers, or a fraction such as 24000 / 1001 for 23.976.") {
                HStack {
                    TextField("Numerator", value: $rateN, format: .number.grouping(.never)).frame(width: 76)
                    Text("/")
                    TextField("Denominator", value: $rateD, format: .number.grouping(.never)).frame(width: 66)
                    Text("frames a second").foregroundStyle(.secondary)
                }
            }
            if let track = clip.tracks.first(where: { $0.id == editor.selectedTrackID }) { group(track) }
            section("Motion path in numbers", "Lists where the selected object is on every frame. Trails in the timeline draws the same path in the scene.") {
                Button("Measure Path") { previewPath() }.disabled(editor.selection.activeObjectID == nil)
                if path.indices.contains(sampleIndex) {
                    pathChart
                    let sample = path[sampleIndex]
                    HStack {
                        Stepper("Sample \(sampleIndex + 1) of \(path.count)", value: $sampleIndex, in: 0...(path.count - 1))
                        Text("Frame \(sample.frame) · X \(number(sample.position.x)) · Y \(number(sample.position.y)) · Z \(number(sample.position.z))")
                            .monospacedDigit().textSelection(.enabled)
                    }
                }
            }
            section("Bake", "Makes a new animation with a key on every frame, from all strips together. This one stays as it is.") {
                Button("Bake to New Animation") { apply(bake: true) }
                    .help("Samples transforms, optics, joints and shapes. Source constraints and drivers stay editable.")
            }
            if let error { Text(error).foregroundStyle(.red).lineLimit(3) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { apply(bake: false) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .textFieldStyle(.roundedBorder)
    }

    private func section(_ title: String, _ hint: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
            StudioHint(hint)
        }
    }

    private func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...4)).grouping(.never)) }

    private func group(_ track: AnimationTrack) -> some View {
        section("Channel group", "A name that keeps the selected channel together with others.") {
            TextField("Channel group", text: Binding(get: { settings.channels.first { $0.trackID == track.id }?.group ?? "" }, set: { name in
                if let index = settings.channels.firstIndex(where: { $0.trackID == track.id }) { settings.channels[index].group = name }
                else if !name.isEmpty {
                    settings.channels.append(.init(trackID: track.id))
                    settings.channels[settings.channels.count - 1].group = name
                }
            })).frame(width: 220)
        }
    }

    private var pathChart: some View {
        Canvas { context, size in
            for (axis, color) in [Color.red, Color.green, Color.blue].enumerated() {
                let values = path.map { $0.position[axis] }
                guard let lo = values.min(), let hi = values.max() else { continue }
                var graph = Path()
                for (index, value) in values.enumerated() {
                    let point = CGPoint(x: CGFloat(index) / CGFloat(max(1, values.count - 1)) * size.width,
                                        y: size.height * (1 - CGFloat((value - lo) / max(1e-12, hi - lo))))
                    if index == 0 { graph.move(to: point) } else { graph.addLine(to: point) }
                }
                context.stroke(graph, with: .color(color), lineWidth: 1.5)
            }
        }.frame(height: 80).accessibilityLabel("World position by frame, X red, Y green, Z blue")
    }

    private func prepared() throws -> DocumentSnapshot {
        var snapshot = editor.snapshot
        var draft = settings
        draft.frameRate = rateN == clip.fps && rateD == 1 ? nil : try RationalRate(rateN, rateD)
        // Empty settings mean the same as none, but would make other file formats sample the clip.
        snapshot.clips[clip.id]?.action = clip.action == nil && draft == ActionSettings() ? nil : draft
        try snapshot.validateActions()
        return snapshot
    }

    private func previewPath() {
        guard let id = editor.selection.activeObjectID else { return }
        do {
            let snapshot = try prepared()
            path = try AnimationEvaluator.motionPath(snapshot: snapshot, clipID: clip.id, objectID: id,
                                                    strideFrames: max(1, clip.frameCount / 512))
            sampleIndex = 0
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func apply(bake: Bool) {
        do {
            let snapshot = try prepared()
            let edit = DocumentCommand.setAction(clipID: clip.id, settings: snapshot.clips[clip.id]?.action)
            var command = edit
            if bake {
                let copy = try AnimationEvaluator.bakedAction(snapshot: snapshot, clipID: clip.id)
                command = .batch(commands: [edit, .createClip(clip: copy)], label: "Bake Action Copy")
            }
            if editor.commit(command) { dismiss() }
        } catch { self.error = error.localizedDescription }
    }
}
