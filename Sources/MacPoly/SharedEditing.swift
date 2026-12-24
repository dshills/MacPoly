import PolyCore
import PolyEvaluation
import SwiftUI

/// Makes a change in the inspector to everything that is selected. Only the inspector uses it: tools on the canvas and agents say themselves what they change.
@MainActor @Observable
final class SharedEditing {
    /// The selection for which only the active object should change.
    private var alone: Set<ObjectID>?
    /// A slider is being dragged. Each step shows at once, and the whole drag is one undo step.
    @ObservationIgnored private var isDragging = false
    /// Comparing many objects takes a moment, and the inspector asks again whenever it is drawn.
    @ObservationIgnored private var known: (scene: DocumentID, revision: UInt64, ids: [ObjectID], mixed: [SharedPart: MixedFields])?

    /// The objects that a change reaches, the active one first. Just that one when nothing else is selected.
    func objects(in editor: DocumentEditorState) -> [ObjectID] {
        guard let active = editor.activeObject?.id else { return [] }
        let selected = editor.selection.selectedObjectIDs
        guard selected.count > 1, selected.contains(active), editor.selection.mode == .object, alone != Set(selected) else { return [active] }
        return [active] + selected.filter { $0 != active }
    }

    func isAlone(in editor: DocumentEditorState) -> Bool { alone != nil && alone == Set(editor.selection.selectedObjectIDs) }
    func setAlone(_ value: Bool, in editor: DocumentEditorState) { alone = value ? Set(editor.selection.selectedObjectIDs) : nil }

    /// `setup` comes first in the same undo step, such as storing the picture that the change uses.
    @discardableResult
    func change(_ command: DocumentCommand, after setup: [DocumentCommand] = [], in editor: DocumentEditorState) -> Bool {
        do {
            // Worked out from the stored scene, so that the steps of a drag do not add up.
            let shared = try editor.history.committedSnapshot.sharing(command, with: objects(in: editor))
            return run(setup.isEmpty ? shared.command : .batch(commands: setup + [shared.command], label: shared.command.undoLabel), in: editor)
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    /// Carries out a command, as one undo step for a whole drag.
    func run(_ command: DocumentCommand, in editor: DocumentEditorState) -> Bool {
        guard isDragging else { return editor.commit(command) }
        if !editor.history.hasActivePreview {
            guard !editor.hasActivePreview, editor.personMayEdit(), case .success = editor.history.beginPreview(label: command.undoLabel) else { return false }
        }
        let result = editor.history.updatePreview(command: command)
        if case .failure(let error) = result { editor.reportTransientError(error.localizedDescription) }
        editor.reevaluateScene()
        if case .success = result { return true } else { return false }
    }

    func drag(_ moving: Bool, in editor: DocumentEditorState) {
        // Another tool's unfinished change is not this drag's to keep.
        if moving { isDragging = !editor.hasActivePreview; return }
        guard isDragging else { return }
        isDragging = false
        guard editor.history.hasActivePreview else { return }
        if !editor.handleHistoryCommitResult(editor.history.commitPreview(policy: .warn), retryCommand: nil) {
            editor.history.cancelPreview()
            editor.reevaluateScene()
        }
    }

    /// Gives the others the value that the active object has.
    func match(_ path: String, of part: SharedPart, in editor: DocumentEditorState) {
        do {
            guard let shared = try editor.snapshot.matching(path, of: part, with: objects(in: editor)) else { return }
            _ = editor.commit(shared.command)
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// A whole look replaces the look that each object has, also where the active one has it already.
    func apply(_ preset: StudioMaterialPreset, slot: Int, in editor: DocumentEditorState) {
        let scene = editor.snapshot
        var seen = Set<MaterialID>(), edits: [DocumentCommand] = []
        for id in objects(in: editor) where !scene.effectiveLocked(objectID: id) {
            guard let slots = scene.objects[id]?.kind.meshData?.materialSlots, slots.indices.contains(slot), let own = slots[slot],
                  let material = scene.materials[own], seen.insert(own).inserted else { continue }
            edits.append(.updateMaterial(material: preset.apply(to: material)))
        }
        guard let first = edits.first else { return }
        _ = editor.commit(edits.count == 1 ? first : .batch(commands: edits, label: "Apply \(preset.rawValue)"))
    }

    /// During a drag the marks stay as they were.
    private func mixed(_ part: SharedPart, in editor: DocumentEditorState) -> MixedFields {
        let ids = objects(in: editor), scene = editor.history.committedSnapshot
        guard ids.count > 1 else { return MixedFields() }
        if known?.scene != scene.documentID || known?.revision != scene.revision || known?.ids != ids { known = (scene.documentID, scene.revision, ids, [:]) }
        if let mixed = known?.mixed[part] { return mixed }
        let mixed = scene.mixed(part, in: ids)
        known?.mixed[part] = mixed
        return mixed
    }

    func context(_ part: SharedPart, in editor: DocumentEditorState) -> SharedContext {
        return SharedContext(mixed: mixed(part, in: editor),
                             match: { [weak self] in self?.match($0, of: part, in: editor) },
                             drag: { [weak self] in self?.drag($0, in: editor) })
    }
}

/// What the controls of one group know about the other selected objects.
struct SharedContext {
    var mixed = MixedFields()
    var match: @MainActor (String) -> Void = { _ in }
    var drag: @MainActor (Bool) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var shared = SharedContext()
    @Entry var isOnlyActive = false
}

extension View {
    /// Says so when the value differs between the selected objects. `path` is the stored field, such as `kind.spot.outerConeDegrees`.
    /// With `type`, only another type counts, not another number inside the same one.
    func shared(_ path: String, type: Bool = false) -> some View { modifier(SharedValue(path: path, type: type)) }

    /// For settings that stay with the active object, although others are selected.
    @MainActor func onlyActive(in editor: DocumentEditorState) -> some View { environment(\.isOnlyActive, editor.sharing.objects(in: editor).count > 1) }
}

private struct SharedValue: ViewModifier {
    let path: String
    let type: Bool
    @Environment(\.shared) private var shared

    func body(content: Content) -> some View {
        HStack(spacing: 6) {
            content
            if type ? shared.mixed.differsInType(path) : shared.mixed.contains(path) { MixedChip(path: path) }
        }
    }
}

/// The number beside it belongs to the active object, and others have another one.
struct MixedChip: View {
    let path: String
    @Environment(\.shared) private var shared
    @Environment(\.studioColors) private var colors

    var body: some View {
        Button { shared.match(path) } label: {
            Text("Mixed")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(colors.accent)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(colors.accent.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("The selected objects have different values here. You see the one of the active object. Click to give it to all of them.")
        .accessibilityLabel("Mixed values")
        .accessibilityHint("Gives all selected objects the value of the active one")
        .accessibilityIdentifier("macpoly.inspector.mixed.\(path)")
    }
}

/// A slider whose whole drag is one undo step.
struct SharedSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    @Environment(\.shared) private var shared

    init(value: Binding<Double>, in range: ClosedRange<Double>) {
        _value = value
        self.range = range
    }

    var body: some View { Slider(value: $value, in: range, onEditingChanged: { shared.drag($0) }) }
}

/// Under the name of the active object: how far a change reaches.
struct SharedEditingRow: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        let count = editor.selection.selectedObjectIDs.count
        if count > 1, editor.selection.mode == .object {
            let alone = editor.sharing.isAlone(in: editor)
            HStack(spacing: 8) {
                Image(systemName: alone ? "square" : "square.on.square").font(.system(size: 12, weight: .medium)).foregroundStyle(colors.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(alone ? "Changing Only This One" : "Changing \(count) Objects").font(.system(size: 12, weight: .medium))
                    Text(alone ? "\(count - 1) more selected" : note(count)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Toggle("Change all selected objects", isOn: Binding(get: { !alone }, set: { editor.sharing.setAlone(!$0, in: editor) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    .help(alone ? "Change all selected objects together" : "Change only the active object")
                    .accessibilityIdentifier("macpoly.inspector.shareEdits")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(colors.accent.opacity(alone ? 0.05 : 0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityElement(children: .contain)
        }
    }

    private func note(_ count: Int) -> String {
        let scene = editor.snapshot, ids = editor.sharing.objects(in: editor)
        guard let active = ids.first, let object = scene.objects[active] else { return "" }
        let alike = scene.alike(active, in: ids).count
        let name: (one: String, many: String)
        switch object.kind {
        case .mesh: name = ("Mesh", "meshes")
        case .light: name = ("Light", "lights")
        case .camera: name = ("Camera", "cameras")
        case .empty: name = ("Empty", "empties")
        }
        if alike == count { return "All \(count) are \(name.many)" }
        return alike == 1 ? "\(name.one) settings change this one" : "\(name.one) settings change \(alike) of them"
    }
}

/// In the title of a section that changes one object while several are selected.
struct OnlyActiveNote: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text("Only this one")
            Text("This one")
            Color.clear.frame(width: 1, height: 1)
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.secondary)
        .help("These settings change only the active object")
        .accessibilityLabel("Changes only the active object")
    }
}

/// Position, rotation and scale of everything selected. A cell that differs is empty and says so.
struct SharedTransformRows: View {
    let editor: DocumentEditorState
    let world: Bool
    @State private var cells: SharedTransformFields?
    @State private var issue: String?

    /// What the cells depend on.
    private struct Source: Equatable {
        let objects: [ObjectID], world: Bool, places: [Transform], unit: LengthUnit, frame: Int?, preview: Bool, revision: UInt64
    }

    private var source: Source {
        let ids = editor.sharing.objects(in: editor)
        return Source(objects: ids, world: world, places: ids.compactMap { editor.snapshot.objects[$0]?.transform }, unit: editor.snapshot.displayUnit,
                      frame: editor.isPlaying ? nil : editor.currentFrame, preview: editor.hasActivePreview, revision: editor.snapshot.revision)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let cells {
                row("Position (\(editor.snapshot.displayUnit.symbol))", .position, cells)
                row("Rotation (°)", .rotation, cells)
                row("Scale", .scale, cells)
            } else if let issue { StudioHint(issue) }
        }
        .onChange(of: source, initial: true) { read() }
    }

    private func row(_ title: String, _ part: SharedTransformFields.Part, _ shown: SharedTransformFields) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { axis in
                    let name = ["X", "Y", "Z"][axis], mixed = shown.isMixed(part, axis)
                    HStack(spacing: 4) {
                        StudioAxisTag(name, color: [AppleStudioPalette.axisX, AppleStudioPalette.axisY, AppleStudioPalette.axisZ][axis])
                        TextField(name, text: Binding(get: { cells?[part, axis] ?? "" }, set: { cells?[part, axis] = $0 }), prompt: mixed ? Text("Mixed") : nil)
                            .accessibilityLabel("\(title) \(name)")
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .onSubmit(commit)
                            .help(mixed ? "The selected objects differ here. Type a value to give it to all of them." : "")
                            .accessibilityIdentifier("macpoly.inspector.shared.\(part).\(name)")
                    }
                    .padding(.horizontal, 5).padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
                }
            }
        }
    }

    private func read() {
        do {
            let ids = editor.sharing.objects(in: editor)
            // Keyed objects show where the playhead puts them, because an edit continues from there.
            cells = try SharedTransformFields(scene: editor.hasActivePreview ? editor.snapshot : editor.sceneToMove, objects: ids, world: world,
                                              frames: editor.boneAttach.frames(of: ids, editor))
            issue = nil
        } catch TransformError.unrepresentableShear {
            (cells, issue) = (nil, "One of these objects is slanted in the world. Switch to Local to change them together.")
        } catch { (cells, issue) = (nil, error.localizedDescription) }
    }

    private func commit() {
        defer { read() }
        guard let cells, !editor.hasActivePreview else { return }
        do {
            let scene = editor.sceneToMove, places = try cells.transforms(in: scene, bones: {
                    BoneAttachmentMotion.frames(of: $1, in: $0, movedFrom: editor.committedSnapshot, at: editor.attachmentMoment)
                }).filter { !scene.effectiveLocked(objectID: $0.key) }
            guard !places.isEmpty, editor.commit(try editor.moveCommand(places, label: "Transform \(places.count) Objects")) else { return }
            editor.noteMove(of: Array(places.keys))
        } catch TransformError.unrepresentableShear {
            editor.reportTransientError("This would slant one of the objects. Switch to Local to change them together.")
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}
