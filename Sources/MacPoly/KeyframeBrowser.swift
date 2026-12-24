import SwiftUI
import PolyCore

/// A window-scoped, non-spatial alternative to the diamonds and curve handles.
struct KeyframeBrowser: View {
    let editor: DocumentEditorState
    @State private var clip: AnimationClip
    @State private var trackID: TrackID?
    @State private var ids: Set<KeyID>
    @State private var editing = false
    @State private var draft: KeyframeAdjustment?
    @State private var offset = "0"
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Target?
    private enum Target { case keys, offset }

    init(editor: DocumentEditorState, clip: AnimationClip) {
        self.editor = editor
        _clip = State(initialValue: clip)
        let track = clip.tracks.first { $0.id == editor.selectedTrackID } ?? clip.tracks.first
        _trackID = State(initialValue: track?.id)
        let selected = editor.selectedKeyIDs.intersection(track?.keyframes.map(\.id) ?? [])
        _ids = State(initialValue: selected.isEmpty ? Set((track?.keyframes ?? []).prefix(1).map(\.id)) : selected)
    }

    private var track: AnimationTrack? { clip.tracks.first { $0.id == trackID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Exact Values · \(clip.name)").font(.title2.bold())
            if let track {
                if editing {
                    Text(name(track.target)).font(.headline)
                    HStack {
                        Text("Offset in frames")
                        TextField("Frame offset", text: $offset).frame(width: 100)
                            .focused($focus, equals: .offset)
                            .accessibilityIdentifier("macpoly.keys.offset")
                        Text("\(ids.count) selected").foregroundStyle(.secondary)
                    }
                    if let edit = Binding($draft) { fields(edit) }
                    Text("Enter decimal points for fractions. Moving onto an unselected key is blocked.")
                        .font(.callout)
                } else {
                    Picker("Track", selection: $trackID) {
                        ForEach(clip.tracks) { item in
                            Text(name(item.target)).tag(Optional(item.id))
                        }
                    }
                    .accessibilityIdentifier("macpoly.keys.track")
                    .onChange(of: trackID) { _, _ in
                        ids = Set((self.track?.keyframes ?? []).prefix(1).map(\.id))
                        error = nil
                        focus = .keys
                    }
                    keyList(track)
                    Text("Use the arrow keys to browse. Hold Shift to extend the selection. Edit one key to change values or slopes.")
                        .font(.callout)
                }
            }
            if let error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
                    .accessibilityIdentifier("macpoly.keys.error")
            }
            HStack {
                Button(editing ? "Discard Edit" : "Cancel") {
                    if editing {
                        editing = false
                        error = nil
                        focus = .keys
                    } else { dismiss() }
                }.keyboardShortcut(.cancelAction)
                Spacer()
                if editing {
                    Button("Apply") { finish(apply: true) }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Edit Selected…") {
                        offset = "0"
                        draft = ids.count == 1 ? track?.keyframes.first(where: { ids.contains($0.id) }).map(KeyframeAdjustment.init) : nil
                        editing = true
                        focus = .offset
                    }
                    .disabled(ids.isEmpty)
                    .keyboardShortcut("e", modifiers: [.command, .option])
                    .accessibilityIdentifier("macpoly.keys.edit")
                    Button("Select and Go") { finish(apply: false) }
                        .keyboardShortcut(.defaultAction).disabled(ids.isEmpty)
                }
            }
        }
        .padding(20).frame(width: 680).textFieldStyle(.roundedBorder)
        .onAppear { focus = .keys }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.keys.browser")
    }

    private func keyList(_ track: AnimationTrack) -> some View {
        ScrollViewReader { reader in
            List(track.keyframes, selection: $ids) { key in
                let frame = clip.frame(atTick: key.tick).formatted(.number.precision(.fractionLength(0...6)))
                HStack {
                    Text("Frame \(frame)").frame(width: 150, alignment: .leading)
                    Text(summary(key)).lineLimit(1)
                    Spacer()
                    Text(mode(key.interpolation))
                }
                .monospacedDigit()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Frame \(frame), tick \(key.tick), \(summary(key)), \(mode(key.interpolation))")
                .tag(key.id)
            }
            .focused($focus, equals: .keys)
            .frame(height: 230)
            .accessibilityLabel("Keyframes for \(name(track.target))")
            .accessibilityIdentifier("macpoly.keys.list")
            .onAppear {
                if let key = track.keyframes.first(where: { ids.contains($0.id) }) { reader.scrollTo(key.id) }
            }
        }
    }

    private func name(_ target: TrackTarget) -> String {
        let object = editor.snapshot.objects[target.objectID]
        let prefix = (object?.name ?? "Missing object") + " · "
        switch target {
        case .objectTranslation: return prefix + "Position"
        case .objectRotation: return prefix + "Rotation"
        case .objectScale: return prefix + "Scale"
        case .cameraFocalLength: return prefix + "Focal length"
        case .lightIntensity: return prefix + "Light intensity"
        case .shapeKeyWeight(_, let id):
            return prefix + (object?.kind.meshData?.shapeKeys.first { $0.id == id }?.name ?? "Shape key")
        case .jointRotation(let rig, let joint), .jointTranslation(let rig, let joint), .jointScale(let rig, let joint):
            let skeleton = editor.snapshot.skeletons[rig]
            let bone = skeleton?.joints.first { $0.id == joint }?.name ?? "Joint"
            let channel: String
            if case .jointScale = target { channel = "Scale" } else { channel = target.expectedComponentCount == 4 ? "Rotation" : "Position" }
            return "\(skeleton?.name ?? "Rig") · \(bone) · \(channel)"
        }
    }

    private func summary(_ key: Keyframe) -> String {
        switch key.value {
        case .scalar(let v): return String(v)
        case .vec3(let v): return "X \(v.x), Y \(v.y), Z \(v.z)"
        case .quat(let q): return "Quaternion X \(q.x), Y \(q.y), Z \(q.z), W \(q.w)"
        }
    }

    private func mode(_ value: InterpolationMode) -> String {
        value == .cubicHermite ? "Cubic Hermite" : value.rawValue.capitalized
    }

    @ViewBuilder private func fields(_ edit: Binding<KeyframeAdjustment>) -> some View {
        let count = edit.wrappedValue.components.count
        Picker("Interpolation", selection: edit.interpolation) {
            ForEach(InterpolationMode.allCases.filter { count != 4 || $0 != .cubicHermite }, id: \.self) {
                Text(mode($0)).tag($0)
            }
        }
        Grid(alignment: .leading) {
            GridRow {
                Text("Component")
                Text("Value")
                if edit.wrappedValue.interpolation == .cubicHermite {
                    Text("Slope in")
                    Text("Slope out")
                }
            }
            ForEach(0..<count, id: \.self) { i in
                let axis = count == 1 ? "Scalar" : ["X", "Y", "Z", "W"][i]
                GridRow {
                    Text(axis)
                    TextField("\(axis) value", text: edit.components[i])
                    if edit.wrappedValue.interpolation == .cubicHermite {
                        TextField("\(axis) slope in", text: edit.incoming[i])
                        TextField("\(axis) slope out", text: edit.outgoing[i])
                    }
                }
            }
        }
        if edit.wrappedValue.interpolation == .cubicHermite {
            Text("For zero slopes leave the entire column blank.").font(.callout)
        }
    }

    private func finish(apply: Bool) {
        guard let track, let shown = TimelineSource.keys(editor), shown.clip == clip else {
            error = "The animation changed. Cancel and open Exact Values again."
            return
        }
        do {
            if apply {
                guard let delta = Int(offset.trimmingCharacters(in: .whitespaces)) else {
                    throw PolyCoreError.invalidAnimationParameter("Enter a whole number of frames.")
                }
                if let command = try KeyframeAdjustment.command(clip: clip, trackID: track.id,
                                                                ids: ids, offsetFrames: delta, edit: draft) {
                    _ = try editor.executeCommand(command)
                }
            }
            editor.selectedKeyIDs = ids
            editor.selectedTrackID = track.id
            if let now = TimelineSource.keys(editor), let channel = now.clip.tracks.first(where: { $0.id == track.id }),
               let key = channel.keyframes.first(where: { ids.contains($0.id) }) {
                now.seek(now.clip.nearestFrame(atTick: key.tick))
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
