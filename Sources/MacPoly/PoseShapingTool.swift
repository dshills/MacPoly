import PolyCore
import PolyEvaluation
import SwiftUI

/// Relax, Push and Carry Forward for the bones being posed.
extension RigTool {
    static let shapeLabel = "Relax or Push Pose"
    static let shapingCommands: Set<String> = ["rig.relaxPose", "rig.pushPose", "rig.carryForward"]

    func runShaping(_ command: String, editor: DocumentEditorState) {
        guard isPosing(editor) else { editor.reportTransientError("Start posing an armature first."); return }
        switch command {
        case "rig.relaxPose": shape(-0.25, editor: editor); endLive(editor: editor)
        case "rig.pushPose": shape(0.25, editor: editor); endLive(editor: editor)
        default: carryForward(.nextKey, editor: editor)
        }
    }

    /// Where the keys of the bones are, without making an animation.
    private func shapingPlace(_ editor: DocumentEditorState) throws -> PoseKeyTarget {
        guard editor.activeClip != nil, let place = try keyPlace(editor, always: true) else { throw PolyCoreError.invalidOperation("These bones have no keys yet. Key a pose first.") }
        return place.target
    }

    /// Why the slider has nothing to do here, or nil.
    func shapingRefusal(_ editor: DocumentEditorState) -> String? {
        guard let rig = rig(editor) else { return "Start posing an armature first." }
        do {
            let place = try shapingPlace(editor)
            return editor.committedSnapshot.keyEditRefusal(clipID: place.clipID)
                ?? editor.committedSnapshot.poseShapingRefusal(clipID: place.clipID, tick: place.tick, targets: keyedTargets(rig))
        } catch { return error.localizedDescription }
    }

    /// From relaxed at minus one, through the pose as it is, to exaggerated at one. Live until `endLive`.
    func shape(_ amount: Double, editor: DocumentEditorState) {
        guard isPosing(editor), let rig = rig(editor) else { return }
        // The pose at the start of the drag counts, not the one that the last step of the slider made.
        if live == nil { shapeStart = editor.committedSnapshot.keyValues(of: keyedTargets(rig), in: evaluated(editor)) }
        slide(amount, label: Self.shapeLabel, editor: editor) { _ in
            guard amount != 0 else { backToStart(Self.shapeLabel, editor); return }
            let place = try shapingPlace(editor)
            let command = try editor.committedSnapshot.poseShapingCommand(clipID: place.clipID, tick: place.tick, targets: keyedTargets(rig), amount: amount, current: shapeStart)
            if case .failure(let error) = editor.history.updatePreview(command: command) { throw error }
        }
    }

    func carry(_ reach: DocumentSnapshot.PoseReach, editor: DocumentEditorState) throws -> DocumentSnapshot.PoseCarry {
        guard let rig = rig(editor) else { throw PolyCoreError.invalidOperation("Start posing an armature first.") }
        let place = try shapingPlace(editor), scene = editor.committedSnapshot, targets = keyedTargets(rig)
        return try scene.poseCarry(clipID: place.clipID, tick: place.tick, targets: targets, reach: reach, current: scene.keyValues(of: targets, in: evaluated(editor)))
    }

    func carryForward(_ reach: DocumentSnapshot.PoseReach, editor: DocumentEditorState) {
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        do {
            let carry = try carry(reach, editor: editor)
            if editor.commit(carry.command) { editor.statusBannerMessage = "Carried the pose forward. \(carry.summary(done: true))" }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

extension DocumentSnapshot.PoseCarry {
    func summary(done: Bool) -> String {
        "\(done ? "Changed" : "Changes") \(keys.formatted()) \(keys == 1 ? "key" : "keys") in \(poses.formatted()) later \(poses == 1 ? "pose" : "poses")."
    }
}

/// One slider from relaxed to exaggerated, and carrying the pose forward.
struct PoseShapingPanel: View {
    enum Reach: Hashable { case nextKey, allLater, frame }
    @Bindable var editor: DocumentEditorState
    @State private var held = false
    @State private var reach = Reach.nextKey
    @State private var lastFrame = 0

    private var amount: Double { editor.rig.liveLabel == RigTool.shapeLabel ? editor.rig.live ?? 0 : 0 }

    private var wanted: DocumentSnapshot.PoseReach {
        switch reach {
        case .nextKey: .nextKey
        case .allLater: .allLater
        case .frame: .through(tick: tick(of: lastFrame))
        }
    }

    /// The frame counts from the playhead, so that it is right inside a strip as well.
    private func tick(of frame: Int) -> Int64 {
        guard let clip = editor.activeClip else { return 0 }
        guard clip.action?.tweakStripID != nil else { return clip.tick(atFrame: frame) }
        return clip.actionSamples(at: clip.tick(atFrame: frame)).first?.tick ?? clip.tick(atFrame: frame)
    }

    var body: some View {
        let reason = editor.rig.live == nil ? editor.rig.shapingRefusal(editor) : nil
        StudioCaption("Relax or Push")
        VStack(spacing: 3) {
            Slider(value: Binding(get: { amount }, set: { value in
                // The middle is easy to find again.
                editor.rig.shape(abs(value) < 0.03 ? 0 : value, editor: editor)
                if !held { editor.rig.endLive(editor: editor) }
            }), in: -1...1) { now in
                held = now
                if !now { editor.rig.endLive(editor: editor) }
            }
            .accessibilityLabel("Relax or Push").accessibilityValue(words).accessibilityIdentifier("macpoly.rig.shape.amount")
            HStack {
                Text("Relaxed")
                Spacer()
                Text(words).monospacedDigit().foregroundStyle(amount == 0 ? .secondary : .primary)
                Spacer()
                Text("Exaggerated")
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .disabled(reason != nil)
        StudioHint(reason ?? "Left settles the pose toward the keys around it. Right makes it stronger. The middle leaves it as it is.")
        Divider()
        StudioCaption("Carry Forward")
        Picker("To", selection: $reach) {
            Text("The Next Key").tag(Reach.nextKey)
            Text("All Later Keys").tag(Reach.allLater)
            Text("Keys up to a Frame").tag(Reach.frame)
        }
        .accessibilityIdentifier("macpoly.rig.carry.reach")
        .onChange(of: reach) { if lastFrame <= editor.currentFrame { lastFrame = editor.activeClip?.endFrame ?? editor.currentFrame } }
        if reach == .frame {
            HStack {
                Text("Last Frame")
                TextField("Last Frame", value: $lastFrame, format: .number.grouping(.never)).labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 70)
                    .accessibilityLabel("Last Frame").accessibilityIdentifier("macpoly.rig.carry.frame")
            }
        }
        // While the slider moves, the count would run along for nothing.
        let plan = editor.rig.live == nil ? Result { try editor.rig.carry(wanted, editor: editor) } : nil
        switch plan {
        case .success(let carry): StudioHint(carry.summary(done: false) + " Each keeps its place in time.")
        case .failure(let error): StudioHint(error.localizedDescription)
        case nil: StudioHint("Gives later keys the pose of this frame.")
        }
        Button("Carry Forward") { editor.rig.carryForward(wanted, editor: editor) }
            .disabled((try? plan?.get()) == nil)
            .help("Later keys of the selected bones, or of all bones, take on the pose of this frame")
            .accessibilityIdentifier("macpoly.rig.carry.apply")
    }

    private var words: String {
        let share = Int((abs(amount) * 100).rounded())
        return share == 0 ? "As it is" : amount < 0 ? "\(share)% relaxed" : "\(share)% stronger"
    }
}
