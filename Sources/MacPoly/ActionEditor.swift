import SwiftUI
import PolyCore
import PolyEvaluation

/// The sheet owns a provisional edit. Apply it as one undoable command.
struct ActionEditor: View {
    @Bindable var editor: DocumentEditorState
    let clip: AnimationClip
    @Environment(\.dismiss) private var dismiss
    @State private var settings: ActionSettings
    @State private var selected: UUID?
    @State private var marker = ""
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
        _selected = State(initialValue: draft.layers.first?.strips.first?.id)
        _rateN = State(initialValue: draft.frameRate?.numerator ?? clip.fps)
        _rateD = State(initialValue: draft.frameRate?.denominator ?? 1)
    }

    private var clips: [AnimationClip] { editor.snapshot.clips.values.sorted { $0.name < $1.name } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(clip.name).font(.title2.bold())
                Spacer()
                Text("Rate")
                TextField("Numerator", value: $rateN, format: .number.grouping(.never)).frame(width: 72)
                Text("/")
                TextField("Denominator", value: $rateD, format: .number.grouping(.never)).frame(width: 66)
                Text("fps")
            }
            Divider()
            HStack {
                Text("Action tracks").font(.headline)
                Spacer()
                if settings.layers.isEmpty {
                    Button("Use original keys") { add(clip) }
                }
                Menu("Add layer") {
                    ForEach(clips) { source in Button(source.name) { add(source) } }
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if settings.layers.isEmpty {
                        Text("This clip plays its own keys. Add a layer to mix source actions.").foregroundStyle(.secondary)
                    }
                    ForEach($settings.layers) { $layer in
                        HStack {
                            TextField("Layer", text: $layer.name).frame(width: 130)
                            Toggle("Mute", isOn: $layer.muted)
                            Toggle("Solo", isOn: $layer.solo)
                            ForEach(layer.strips) { strip in
                                Button(editor.snapshot.clips[strip.clipID]?.name ?? "Missing") { selected = strip.id }
                                    .buttonStyle(.borderedProminent)
                                    .tint(selected == strip.id ? Color.accentColor : Color.gray)
                                    .accessibilityLabel("\(layer.name), \(editor.snapshot.clips[strip.clipID]?.name ?? "Missing"), starts at frame \(clip.nearestFrame(atTick: strip.start))")
                                    .accessibilityAddTraits(selected == strip.id ? .isSelected : [])
                            }
                            Spacer()
                            Menu("Add strip") {
                                ForEach(clips) { source in
                                    Button(source.name) {
                                        let next = ActionStrip(clip: source, start: layer.strips.last?.end)
                                        layer.strips.append(next)
                                        selected = next.id
                                    }
                                }
                            }
                        }
                        ForEach($layer.strips) { $strip in
                            if strip.id == selected {
                                ActionStripControls(strip: $strip, clip: clip, source: editor.snapshot.clips[strip.clipID],
                                                    objects: editor.snapshot.objects, tweak: $settings.tweakStripID) {
                                    if settings.tweakStripID == strip.id { settings.tweakStripID = nil }
                                    layer.strips.removeAll { $0.id == strip.id }
                                    settings.layers.removeAll { $0.strips.isEmpty }
                                    selected = nil
                                }
                            }
                        }
                    }
                    Divider()
                    if let track = clip.tracks.first(where: { $0.id == editor.selectedTrackID }) ?? clip.tracks.first {
                        curve(track)
                    }
                    HStack {
                        TextField("Marker at frame \(editor.currentFrame)", text: $marker).frame(width: 190)
                        Button("Add marker") {
                            settings.markers.append(ActionMarker(name: marker, tick: clip.tick(atFrame: editor.currentFrame)))
                            marker = ""
                        }.disabled(marker.isEmpty)
                        Menu("Markers (\(settings.markers.count))") {
                            ForEach(settings.markers) { mark in
                                Button("\(mark.name) · \(clip.nearestFrame(atTick: mark.tick))") {
                                    editor.currentFrame = clip.nearestFrame(atTick: mark.tick)
                                }
                            }
                        }
                        Button("Clear markers") { settings.markers.removeAll() }.disabled(settings.markers.isEmpty)
                    }
                    if path.indices.contains(sampleIndex) {
                        pathChart
                        let sample = path[sampleIndex]
                        HStack {
                            Stepper("Path sample \(sampleIndex + 1) of \(path.count)", value: $sampleIndex, in: 0...(path.count - 1))
                            Text("Frame \(sample.frame) · X \(sample.position.x) · Y \(sample.position.y) · Z \(sample.position.z)")
                                .monospacedDigit().textSelection(.enabled)
                        }
                    }
                }.padding(6)
            }
            .scrollIndicators(.automatic)
            if let error { Text(error).foregroundStyle(.red).lineLimit(3) }
            Divider()
            HStack {
                Button("Motion path") { previewPath() }.disabled(editor.selection.activeObjectID == nil)
                Button("Bake motion copy") { apply(bake: true) }
                    .help("Samples transforms, optics, joints and shapes. Source constraints and drivers stay editable.")
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { apply(bake: false) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 810, height: 560)
        .controlSize(.small)
        .textFieldStyle(.roundedBorder)
    }

    private func add(_ source: AnimationClip) {
        if settings.layers.isEmpty, source.id != clip.id { settings.layers = clip.layered().layers }
        let strip = ActionStrip(clip: source)
        settings.layers.append(ActionLayer(name: source.name, strips: [strip]))
        selected = strip.id
    }

    @ViewBuilder private func curve(_ track: AnimationTrack) -> some View {
        let current = track.keyframes.first { editor.selectedKeyIDs.contains($0.id) } ?? track.keyframes.first
        if let index = settings.channels.firstIndex(where: { $0.trackID == track.id }) {
            HStack {
                Text("Group")
                TextField("Channel group", text: $settings.channels[index].group).frame(width: 120)
                if track.target.expectedComponentCount != 4, let key = current {
                    if let h = settings.channels[index].handles.firstIndex(where: { $0.keyID == key.id }) {
                        Text("Cubic in / out")
                        TextField("In", value: $settings.channels[index].handles[h].incoming, format: .number).frame(width: 52)
                        TextField("Out", value: $settings.channels[index].handles[h].outgoing, format: .number).frame(width: 52)
                    } else {
                        Button("Weight selected key") { settings.channels[index].handles.append(.init(keyID: key.id)) }
                    }
                    Menu("Modifiers (\(settings.channels[index].modifiers.count))") {
                        Button("Double") { settings.channels[index].modifiers.append(.affine(scale: 2, offset: 0)) }
                        Button("Wave · 1 Hz") { settings.channels[index].modifiers.append(.wave(amplitude: 0.1, hertz: 1)) }
                        Button("Limit 0…1") { settings.channels[index].modifiers.append(.limit(minimum: 0, maximum: 1)) }
                        Button("Clear") { settings.channels[index].modifiers.removeAll() }
                    }
                }
                Button("Reset channel") { settings.channels.remove(at: index) }
            }
        } else {
            Button("Edit selected channel") { settings.channels.append(.init(trackID: track.id)) }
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
        snapshot.clips[clip.id]?.action = draft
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

private struct ActionStripControls: View {
    @Binding var strip: ActionStrip
    let clip: AnimationClip
    let source: AnimationClip?
    let objects: [ObjectID: SceneObject]
    @Binding var tweak: UUID?
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Mix", selection: $strip.mix) {
                    ForEach(ActionMix.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.frame(width: 155)
                Text("Influence")
                Slider(value: $strip.influence, in: 0...1).frame(width: 90).accessibilityLabel("Strip influence")
                Stepper("Repeat ×\(strip.repeats)", value: $strip.repeats, in: 1...4096)
                Toggle("Reverse", isOn: $strip.reversed)
                Toggle("Mute", isOn: $strip.muted)
                Button(tweak == strip.id ? "Finish tweak" : "Tweak") { tweak = tweak == strip.id ? nil : strip.id }
                Button("Remove", action: remove)
            }
            HStack {
                frame("Start", $strip.start, clip)
                frame("End", $strip.end, clip)
                frame("In", $strip.blendIn, clip)
                frame("Out", $strip.blendOut, clip)
                if let source {
                    frame("Source start", $strip.sourceStart, source)
                    frame("Source end", $strip.sourceEnd, source)
                }
            }
            HStack {
                Button(strip.influenceKeys.isEmpty ? "Add fade curve" : "Clear fade curve") {
                    strip.influenceKeys = strip.influenceKeys.isEmpty ?
                        [.init(offset: 0, value: 0), .init(offset: strip.end - strip.start, value: 1)] : []
                }
                if let source {
                    Menu("Slot") {
                        Button("All original channels") { strip.slot = nil }
                        ForEach(source.tracks.map(\.target.objectID).filter { objects[$0] != nil }.uniquedForAction(), id: \.self) { id in
                            Menu(objects[id]?.name ?? "Source") {
                                ForEach(objects.keys.sorted(), id: \.self) { target in
                                    Button(objects[target]?.name ?? "Object") { strip.slot = .init(source: id, target: target) }
                                }
                            }
                        }
                    }
                }
                if let slot = strip.slot { Text("\(objects[slot.source]?.name ?? "Source") → \(objects[slot.target]?.name ?? "Target")") }
            }
        }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func frame(_ label: String, _ ticks: Binding<Int64>, _ timing: AnimationClip) -> some View {
        HStack(spacing: 3) {
            Text(label)
            TextField(label, value: Binding(get: { timing.nearestFrame(atTick: ticks.wrappedValue) },
                set: { ticks.wrappedValue = timing.tick(atFrame: max(-1_000_000_000, min(1_000_000_000, $0))) }),
                format: .number.grouping(.never)).frame(width: 58)
        }
    }
}

private extension Array where Element == ObjectID {
    func uniquedForAction() -> [ObjectID] { Array(Set(self)).sorted() }
}
