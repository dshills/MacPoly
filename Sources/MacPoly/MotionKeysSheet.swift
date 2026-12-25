import PolyCore
import PolyEvaluation
import SwiftUI

/// What the sheet was opened for. A later edit makes it out of date.
struct MotionKeysRequest: Identifiable {
    let id = UUID()
    let stamp: HistoryRequest
    let scene: DocumentSnapshot
    let objects: [ObjectID]
    let clipID: ClipID?
}

extension DocumentEditorState {
    /// `objects` nil takes the selection.
    func beginMotionKeys(_ objects: [ObjectID]? = nil) {
        guard personMayEdit() else { return }
        let ids = objects ?? selection.selectedObjectIDs
        guard !snapshot.isReadOnly, !hasActivePreview, !ids.isEmpty else {
            reportTransientError("Finish the current edit and select an object.")
            return
        }
        guard !MotionKeys.sources(of: ids, in: snapshot).isEmpty else {
            reportTransientError("Only their own keys move these objects. Select one with a constraint, a bone attachment, a driver or physics.")
            return
        }
        if isPlaying { togglePlayback() }
        motionKeys = MotionKeysRequest(stamp: history.request, scene: snapshot, objects: ids, clipID: activeClip?.id)
    }
}

/// Works out the keys in the background whenever a choice changes. Only the button commits, and it commits exactly what was checked.
@MainActor @Observable
final class MotionKeysModel {
    enum State {
        case nothingChosen
        case working(Double)
        case ready(MotionKeys.Result)
        case refused(MotionKeys.Refusal)
    }

    let request: MotionKeysRequest
    private(set) var objects: [ObjectID]
    private(set) var items = [MotionKeys.Item]()
    private(set) var state = State.nothingChosen
    var chosen = Set<MotionKeys.Source>() { didSet { if chosen != oldValue { restart() } } }
    var part = false { didSet { if part != oldValue { restart() } } }
    var first: Int { didSet { if first != oldValue, part { restart() } } }
    var last: Int { didSet { if last != oldValue, part { restart() } } }
    var everyFrame = false { didSet { if everyFrame != oldValue { restart() } } }
    var millimetres = 1.0 { didSet { if millimetres != oldValue, !everyFrame { restart() } } }
    var afterwards = MotionKeys.Afterwards.switchOff { didSet { if afterwards != oldValue { restart() } } }
    var otherClips = true { didSet { if otherClips != oldValue { restart() } } }
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var round = 0

    init(_ request: MotionKeysRequest) {
        self.request = request
        objects = request.objects
        let clip = request.clipID.flatMap { request.scene.clips[$0] }
        (first, last) = (clip?.startFrame ?? 0, clip?.endFrame ?? 47)
        items = MotionKeys.sources(of: objects, in: request.scene)
        chosen = Set(items.filter(\.isChosenAtFirst).map(\.source))
        restart()
    }

    var clipName: String { request.clipID.flatMap { request.scene.clips[$0]?.name } ?? "Motion" }
    var hasOtherClips: Bool { request.scene.clips.count > 1 }
    var result: MotionKeys.Result? { if case .ready(let result) = state { result } else { nil } }
    var hasDrivers: Bool { chosen.contains { if case .driver = $0 { true } else { false } } }

    /// What becomes of the things that move the objects now, in the words of the choice.
    var fate: String? {
        guard !chosen.isEmpty else { return nil }
        var parts = [String]()
        if chosen.contains(where: { if case .driver = $0 { false } else { true } }) {
            parts.append(afterwards == .switchOff ? "What moves the objects now is switched off and stays in the project." : "What moves the objects now is removed.")
        }
        if hasDrivers { parts.append(parts.isEmpty ? "Drivers are always removed." : "Drivers are always removed, whatever you choose.") }
        return (parts + ["One Undo brings everything back."]).joined(separator: " ")
    }

    /// Brings along what would otherwise change.
    func include(_ id: ObjectID) {
        guard !objects.contains(id) else { return }
        let known = Set(items.map(\.source))
        objects.append(id)
        items = MotionKeys.sources(of: objects, in: request.scene)
        chosen.formUnion(items.filter { $0.isChosenAtFirst && !known.contains($0.source) }.map(\.source))
    }

    func stop() { job?.cancel(); job = nil }

    private func restart() {
        stop()
        round += 1
        guard !chosen.isEmpty else { state = .nothingChosen; return }
        guard !part || first <= last else { state = .refused(.init("The first frame comes after the last.")); return }
        guard everyFrame || millimetres >= 0.01 else { state = .refused(.init("Choose at least 0.01 mm, or a key on every frame.")); return }
        state = .working(0)
        let round = round, chosen = chosen, scene = request.scene
        let options = MotionKeys.Options(clipID: request.clipID, frames: part ? first...last : nil, tolerance: everyFrame ? nil : millimetres / 1000,
                                         afterwards: afterwards, otherClips: otherClips)
        job = Task { [weak self] in
            // Typing a number should not start the work for each digit.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let (steps, report) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
            let watch = Task { [weak self] in
                for await step in steps where self?.round == round { if case .working = self?.state { self?.state = .working(step) } }
            }
            let end: State?
            do { end = .ready(try await MotionKeys.work(chosen, in: scene, options: options) { report.yield($0) }) }
            catch is CancellationError { end = nil }
            catch let refusal as MotionKeys.Refusal { end = .refused(refusal) }
            catch { end = .refused(.init(error.localizedDescription)) }
            report.finish()
            watch.cancel()
            guard let self, self.round == round, !Task.isCancelled, let end else { return }
            self.state = end
        }
    }
}

struct MotionKeysSheet: View {
    @Bindable var editor: DocumentEditorState
    let request: MotionKeysRequest
    @State private var model: MotionKeysModel
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(editor: DocumentEditorState, request: MotionKeysRequest) {
        self.editor = editor
        self.request = request
        _model = State(initialValue: MotionKeysModel(request))
    }

    private var isCurrent: Bool { request.stamp == editor.history.request && !editor.hasActivePreview }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Turn Motion into Keys").font(.title2.weight(.semibold))
                Text("Afterwards everything moves by keys alone and looks the same.").foregroundStyle(.secondary)
            }
            Form {
                Section("What") {
                    ForEach(model.items) { item in
                        Toggle(item.title, isOn: Binding(get: { model.chosen.contains(item.source) },
                                                         set: { if $0 { model.chosen.insert(item.source) } else { model.chosen.remove(item.source) } }))
                            .toggleStyle(.checkbox)
                    }
                }
                Section("Frames") {
                    Picker("Range", selection: $model.part) {
                        Text("All of ‘\(model.clipName)’").tag(false)
                        Text("From – to").tag(true)
                    }.accessibilityIdentifier("macpoly.motionKeys.range")
                    if model.part {
                        LabeledContent("Frames") {
                            TextField("First frame", value: $model.first, format: .number).labelsHidden().frame(width: 64)
                            Text("to")
                            TextField("Last frame", value: $model.last, format: .number).labelsHidden().frame(width: 64)
                        }
                    }
                    if model.hasOtherClips {
                        Toggle("Other animations too", isOn: $model.otherClips)
                            .help("Without what moves them now, the objects would move differently in the other animations")
                    }
                }
                Section("Keys") {
                    Picker("Set keys", selection: $model.everyFrame) {
                        Text("As few as possible").tag(false)
                        Text("On every frame").tag(true)
                    }.accessibilityIdentifier("macpoly.motionKeys.density")
                    if !model.everyFrame {
                        LabeledContent("At most") {
                            TextField("Millimetres", value: $model.millimetres, format: .number).labelsHidden().frame(width: 64)
                            Text("mm off")
                        }
                    }
                }
                Section("Afterwards") {
                    Picker("Constraints and goals", selection: $model.afterwards) {
                        Text("Switch off").tag(MotionKeys.Afterwards.switchOff)
                        Text("Remove").tag(MotionKeys.Afterwards.remove)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: 380)
            outcome.frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            // Beside the button and not in the form, where it could be scrolled out of sight.
            if let fate = model.fate {
                Label(fate, systemImage: model.hasDrivers || model.afterwards == .remove ? "exclamationmark.triangle" : "info.circle")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macpoly.motionKeys.fate")
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Turn into Keys", action: apply).keyboardShortcut(.defaultAction)
                    .disabled(model.result == nil || !isCurrent)
                    .accessibilityIdentifier("macpoly.motionKeys.apply")
            }
        }
        .padding(20).frame(width: 480)
        .onDisappear { model.stop() }
    }

    /// The live line: what the button would do.
    @ViewBuilder private var outcome: some View {
        VStack(alignment: .leading, spacing: 4) {
            if failed || !isCurrent {
                Text("The project changed meanwhile. Cancel and open this again.").foregroundStyle(.red)
            } else {
                switch model.state {
                case .nothingChosen: Text("Choose at least one line under What.").foregroundStyle(.secondary)
                case .working(let progress):
                    ProgressView(value: progress) { Text("Working out the keys and comparing every frame…").foregroundStyle(.secondary) }
                        .accessibilityIdentifier("macpoly.motionKeys.progress")
                case .refused(let refusal):
                    Text(refusal.message).foregroundStyle(.red)
                    if let id = refusal.alsoNeeds, !model.objects.contains(id), let name = request.scene.objects[id]?.name {
                        Button("Include ‘\(name)’") { model.include(id) }.accessibilityIdentifier("macpoly.motionKeys.include")
                    }
                case .ready(let result):
                    Text(Self.summary(result)).font(.body.weight(.medium)).monospacedDigit().accessibilityIdentifier("macpoly.motionKeys.summary")
                    let others = result.clips.filter { $0.clipID != request.clipID }.map { "‘\($0.name)’" }
                    if !others.isEmpty { Text("Also gets keys: \(others.formatted(.list(type: .and))).").foregroundStyle(.secondary) }
                    ForEach(result.notes, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
            }
        }
    }

    static func summary(_ result: MotionKeys.Result) -> String {
        guard let worst = result.worst else { return "No keys needed" }
        let count = "\(result.sampled.formatted()) → \(result.keys.formatted()) keys"
        guard worst.error >= 1e-5 else { return "\(count), nothing moves" }
        let off = (worst.error * 1000).formatted(.number.precision(.fractionLength(0...2)))
        return "\(count), at most \(off) mm off, at frame \(worst.frame)"
    }

    private func apply() {
        guard let result = model.result, isCurrent, editor.motionKeys?.id == request.id else { failed = true; return }
        guard editor.commit(result.command) else { failed = true; return }
        editor.statusBannerMessage = "\(Self.summary(result)). \(result.notes.joined(separator: " "))"
        dismiss()
    }
}
