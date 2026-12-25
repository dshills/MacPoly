import PolyCore
import PolyEvaluation
import SwiftUI

extension DocumentEditorState {
    static let keyCommands: [String: KeyChoice] = ["animate.key.position": .position, "animate.key.rotation": .rotation, "animate.key.scale": .scale,
                                                   "animate.key.wholePose": .wholePose, "animate.key.face": .face, "animate.key.onlyKeyed": .onlyKeyed]

    /// The set that Insert Keyframe uses. An own set that is gone falls back to the usual one, which the timeline then shows.
    var keyChoice: KeyChoice {
        get {
            if case .own(let id) = pickedKeyChoice, !snapshot.keySets.contains(where: { $0.id == id }) { return .standard }
            return pickedKeyChoice
        }
        set { pickedKeyChoice = newValue }
    }

    var keySelection: KeySelection {
        if rig.isPosing(self), let id = rig.skeletonID { return KeySelection(rig: id, bones: rig.bones) }
        return KeySelection(objects: selection.selectedObjectIDs.sorted())
    }

    /// The strip in hand gets the keys, if there is one.
    private func keyPlace(in clip: AnimationClip) throws -> (clipID: ClipID, tick: Int64, slot: ActionSlot?) {
        let tick = clip.tick(atFrame: currentFrame)
        guard clip.action?.tweakStripID != nil else { return (clip.id, tick, nil) }
        guard let strip = clip.actionSamples(at: tick).first else { throw PolyCoreError.invalidOperation("Move the playhead inside the strip before editing its source.") }
        return (strip.clipID, strip.tick, strip.slot)
    }

    /// A move while recording, with keys for the picked set.
    func recordedMove(_ transforms: [ObjectID: Transform], label: String) throws -> DocumentCommand {
        let scene = history.committedSnapshot, clip = scene.playingClip ?? firstClip, choice = keyChoice
        let (clipID, tick, slot) = try keyPlace(in: clip), moved = KeySelection(objects: transforms.keys.sorted())
        guard let only = scene.recordedKeys(for: choice, selection: moved, clipID: clipID, slot: slot) else {
            return try scene.recordedMove(transforms, label: label, frame: currentFrame, newClip: clip)
        }
        let move = try scene.recordedMove(transforms, from: sceneToMove, label: label, frame: currentFrame, only: only, newClip: clip)
        return scene.completing(move, for: choice, selection: moved, clipID: clipID, tick: tick, pose: currentPacket?.evaluatedPose ?? EvaluatedPose(), slot: slot)
    }

    /// Record is on, but the picked set holds nothing of what moved. The move is stored, and a person should know that it has no key.
    func noteMoveOutsideKeySet(_ ids: [ObjectID]) {
        let scene = committedSnapshot, choice = keyChoice, clip = scene.playingClip ?? firstClip
        guard let (clipID, _, slot) = try? keyPlace(in: clip),
              let only = scene.recordedKeys(for: choice, selection: KeySelection(objects: ids), clipID: clipID, slot: slot) else { return }
        let left = ids.filter { id in !only.targets.contains { $0.isTransformChannel && $0.objectID == id } }
        guard let first = left.first else { return }
        let name = left.count == 1 ? scene.objects[first]?.name ?? "This object" : "\(left.count) objects"
        statusBannerMessage = "\(name) moved without a key, because the set ‘\(only.name)’ does not hold \(left.count == 1 ? "it" : "them")."
    }

    /// Keys a set at the playhead. The strip in hand gets the keys, if there is one.
    func insertKeys(_ choice: KeyChoice) {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        let scene = snapshot
        do {
            let clip = scene.playingClip ?? firstClip, commands: [DocumentCommand] = scene.playingClip == nil ? [.createClip(clip: clip)] : []
            let (clipID, tick, slot) = try keyPlace(in: clip)
            var pose = currentPacket?.evaluatedPose ?? EvaluatedPose()
            // A move that has no keys yet is what the artist wants to keep, not the pose that the old keys give.
            let moved = scene.objects.values.filter { isUnkeyedMove($0.id) }
            for object in moved { pose.objectTransforms[object.id] = object.transform }
            let keyed = try scene.keyCommand(for: choice, selection: keySelection, clipID: clipID, tick: tick, pose: pose, slot: slot)
            guard commit(.batch(commands: commands + [keyed.command], label: keyed.command.undoLabel)) else { return }
            let count = keyed.count
            statusBannerMessage = "\(scene.name(of: choice)): added \(count.formatted()) \(count == 1 ? "key" : "keys") at frame \(currentFrame)."
            // The question about a move goes only when all of the move is in the keys.
            let written = Set(keyed.targets)
            if moved.allSatisfy({ written.isSuperset(of: [.objectTranslation($0.id), .objectRotation($0.id), .objectScale($0.id)]) }) { pendingTemporaryPoseWarning = nil }
        } catch { reportTransientError(error.localizedDescription) }
    }
}

/// Shows what Add Key records, and picks another set.
struct KeyChoiceMenu: View {
    @Bindable var editor: DocumentEditorState
    @State private var naming = false

    var body: some View {
        let sets = editor.snapshot.keySets, picked = editor.keyChoice
        Menu {
            Picker("Add Key Records", selection: Binding(get: { editor.keyChoice }, set: { editor.keyChoice = $0 })) {
                ForEach(KeyChoice.readyMade, id: \.self) { Text($0.title ?? "").tag($0) }
                if !sets.isEmpty {
                    Divider()
                    ForEach(sets) { Text($0.name).tag(KeyChoice.own($0.id)) }
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("New Set…") { naming = true }
            if !sets.isEmpty {
                Menu("Remove Set") {
                    ForEach(sets) { set in Button(set.name) { editor.removeKeySet(set.id) } }
                }
            }
        } label: { Text(editor.snapshot.name(of: picked)).lineLimit(1).truncationMode(.tail) }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: 130).fixedSize()
            // Anything but the usual set stands out, so that nobody wonders where a key went.
            .foregroundStyle(picked == .standard ? Color.secondary : Color.accentColor)
            .help("What Add Key records. \(picked.explanation)")
            .accessibilityLabel("Add Key Records").accessibilityValue(editor.snapshot.name(of: picked)).accessibilityIdentifier("macpoly.timeline.keySet")
            .popover(isPresented: $naming, arrowEdge: .top) { NewKeySetPanel(editor: editor) { naming = false } }
    }
}

extension DocumentEditorState {
    func removeKeySet(_ id: UUID) {
        do { _ = commit(try committedSnapshot.keySetCommand(removing: id)) } catch { reportTransientError(error.localizedDescription) }
    }
}

struct NewKeySetPanel: View {
    @Bindable var editor: DocumentEditorState
    let close: () -> Void
    @State private var name = ""
    @State private var source = KeyChoice.standard

    private var plan: Result<KeySet, Error> {
        Result { try editor.snapshot.keySet(named: name.trimmingCharacters(in: .whitespacesAndNewlines), from: source, selection: editor.keySelection, clipID: editor.snapshot.playingClip?.id) }
    }

    var body: some View {
        let plan = plan
        VStack(alignment: .leading, spacing: 10) {
            StudioCaption("New Key Set")
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
                .accessibilityLabel("Name of the Key Set").accessibilityIdentifier("macpoly.keySet.name")
            Picker("Holds", selection: $source) { ForEach(KeyChoice.readyMade, id: \.self) { Text($0.title ?? "").tag($0) } }
                .accessibilityIdentifier("macpoly.keySet.source")
            switch plan {
            case .success(let set): StudioHint("Remembers \(set.targets.count.formatted()) \(set.targets.count == 1 ? "value" : "values") of what is selected now, and keys the same ones every time.")
            case .failure(let error): StudioHint(error.localizedDescription)
            }
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.studioPrimary)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (try? plan.get()) == nil)
                    .accessibilityIdentifier("macpoly.keySet.save")
            }
        }
        .controlSize(.small).padding(14).frame(width: 300)
    }

    private func save() {
        do {
            let set = try plan.get()
            guard editor.commit(try editor.committedSnapshot.keySetCommand(saving: set)) else { return }
            editor.keyChoice = .own(set.id)
            close()
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}
