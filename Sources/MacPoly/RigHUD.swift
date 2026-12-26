import SwiftUI
import PolyCore
import PolyEvaluation

/// The controls for work on a character, at the top of the canvas.
struct RigHUD: View {
    @Bindable var editor: DocumentEditorState
    /// The width the canvas has left. A narrow canvas gets more and shorter rows.
    let room: CGFloat
    @Environment(\.studioColors) private var colors
    @State private var panel: Panel?
    enum Panel: Identifiable { case library, between, shape, constraints, trails, groups, tools, moves; var id: Self { self } }

    private var tool: RigTool { editor.rig }
    /// The name of the space that `barFrame` is measured in.
    static let canvas = "macpoly.canvas"

    var body: some View {
        ViewThatFits(in: .horizontal) {
            content(narrow: false)
            if tool.stage == .pose, hiddenGroups > 0 { content(narrow: false, short: true) }
            if tool.stage == .pose { content(narrow: false, split: true) }
            content(narrow: true)
            if tool.stage == .pose {
                if hiddenGroups > 0 { content(narrow: true, short: true) }
                content(narrow: true, short: true, split: true, dense: true)
                content(narrow: true, short: true, split: true)
            }
        }
        .keepsFaceSlidersClear("rig", editor)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.canvas)) } action: { tool.barFrame = $0; tool.makeRoomForHead(editor) }
        .onDisappear { tool.barFrame = .zero }
        .frame(width: max(room, 1), alignment: .topLeading)
        .overlayPreferenceValue(GroupsButtonPlace.self) { place in
            // Hiding a group changes the button, and with it the arrangement that fits. A list on the button itself would close.
            GeometryReader { geo in
                if let place, tool.stage == .pose {
                    let button = geo[place]
                    Color.clear.frame(width: button.width, height: button.height).allowsHitTesting(false)
                        // To the side, so that the figure stays in view while its bones come and go.
                        .popover(isPresented: Binding(get: { panel == .groups }, set: { if !$0, panel == .groups { panel = nil } }), arrowEdge: .trailing) {
                            RigPanel(kind: .groups, editor: editor).lineLimit(nil)
                        }
                        .position(x: button.midX, y: button.midY)
                }
            }
        }
        // Also after undo, or when an agent hides a group.
        .onChange(of: tool.rig(editor)?.hiddenBones ?? []) { if tool.stage == .pose { tool.letGoOfHiddenBones(editor: editor) } }
    }

    private var hiddenGroups: Int { tool.rig(editor)?.hiddenGroupCount ?? 0 }

    /// `short` says with a symbol and a number how many groups are hidden, `split` gives the last buttons, or the switches of the wide bar, their own row,
    /// `dense` puts the switches beside the title.
    private func content(narrow: Bool, short: Bool = false, split: Bool = false, dense: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let job = tool.job { running(job) }
            if tool.owns(editor) {
                switch tool.stage {
                case .pose: pose(narrow, short, split, dense)
                case .weights: weights(narrow)
                case .area: area(narrow)
                case .human: human(narrow)
                case nil: EmptyView()
                }
            }
        }
        .controlSize(.small)
        .font(.caption)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rig")
        .accessibilityIdentifier("macpoly.viewport.rigHUD")
    }

    private func running(_ job: RigTool.Job) -> some View {
        HStack(spacing: 8) {
            ProgressView(value: min(1, max(0, job.share))).frame(width: 110)
            Text(job.title)
            Button("Cancel") { tool.cancelJob() }.accessibilityIdentifier("macpoly.rig.cancelJob")
        }
    }

    private func title(_ name: String, _ detail: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(colors.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.caption.weight(.bold))
                Text(detail.count > 34 ? String(detail.prefix(33)) + "…" : detail).font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("macpoly.rig.summary")
            }
            .frame(minWidth: 96, alignment: .leading).fixedSize()
        }
    }

    private var done: some View {
        Button("Done") { tool.stop(editor: editor) }.buttonStyle(.studioPrimary)
            .help("Go back to working with objects (Escape)").accessibilityIdentifier("macpoly.rig.done")
    }

    private func opens(_ name: String, _ value: Panel, _ help: String, id: String) -> some View {
        Button(name) { panel = panel == value ? nil : value }
            .help(help)
            .accessibilityIdentifier("macpoly.rig.\(id)")
            .popover(isPresented: Binding(get: { panel == value }, set: { if !$0, panel == value { panel = nil } }), arrowEdge: .bottom) {
                RigPanel(kind: value, editor: editor).lineLimit(nil) // The bar itself has one line per row.
            }
    }

    // MARK: Pose

    private func pose(_ narrow: Bool, _ short: Bool, _ split: Bool, _ dense: Bool) -> some View {
        let rig = tool.rig(editor), chosen = tool.bones.count
        let name = rig?.joints.first { $0.id == tool.activeBone }?.name
        let heading = title("Pose", chosen == 0 ? "Click a bone" : chosen == 1 ? name ?? "1 bone" : "\(chosen) bones", "figure.arms.open")
        return Group {
            if narrow {
                HStack(spacing: 8) { heading; if dense { switches } else { done } }
                HStack(spacing: 8) { clipboard(chosen); if dense { done } }
                if !dense { HStack(spacing: 8) { switches } }
                HStack(spacing: 8) { panels; if !split { morePanels(short) } }
                if split { HStack(spacing: 8) { morePanels(short) } }
            } else {
                HStack(spacing: 8) { heading; clipboard(chosen); done }
                if split {
                    HStack(spacing: 8) { switches }
                    HStack(spacing: 8) { panels; morePanels(short) }
                } else { HStack(spacing: 8) { switches; panels; morePanels(short) } }
            }
        }
    }

    @ViewBuilder private func clipboard(_ chosen: Int) -> some View {
        Button("Copy") { tool.copyPose(editor: editor) }
            .help("Copy the pose of the selected bones, or of all bones").accessibilityLabel("Copy Pose").accessibilityIdentifier("macpoly.rig.copy")
        Button("Paste") { tool.pastePose(mirrored: false, editor: editor) }.disabled(!tool.canPaste)
            .help(tool.canPaste ? "Paste the copied pose" : "Copy a pose first").accessibilityLabel("Paste Pose").accessibilityIdentifier("macpoly.rig.paste")
        Button("Paste Mirrored") { tool.pastePose(mirrored: true, editor: editor) }.disabled(!tool.canPaste)
            .help(tool.canPaste ? "Paste the pose with left and right swapped" : "Copy a pose first").accessibilityIdentifier("macpoly.rig.pasteMirrored")
        Button(chosen == 0 ? "Reset All" : "Reset") { tool.resetPose(editor: editor) }
            .help(chosen == 0 ? "Put every bone back to rest" : "Put the selected bones back to rest").accessibilityIdentifier("macpoly.rig.reset")
    }

    @ViewBuilder private var switches: some View {
        Toggle("Follow Chain", isOn: Binding(get: { tool.chain > 0 }, set: { tool.chain = $0 ? 2 : 0; editor.onRequestViewportRedraw?() }))
            .toggleStyle(.switch).controlSize(.mini).fixedSize()
            .help("With Move, the bones above follow the one you drag").accessibilityIdentifier("macpoly.rig.followChain")
        if tool.chain > 0 {
            Stepper("\(tool.chain) \(tool.chain == 1 ? "bone" : "bones")", value: Binding(get: { tool.chain }, set: { tool.chain = $0 }), in: PoseDrag.chainRange)
                .monospacedDigit().fixedSize().accessibilityIdentifier("macpoly.rig.chainLength")
        }
        Toggle("Auto Key", isOn: $editor.autoKeyEnabled).toggleStyle(.switch).controlSize(.mini).fixedSize()
            .help("Store every pose as keys at the playhead. The same as Record in the timeline").accessibilityIdentifier("macpoly.rig.autoKey")
    }

    @ViewBuilder private var panels: some View {
        opens("Poses", .library, "Saved poses, and blending toward them", id: "library")
        opens("In-Between", .between, "Set a pose between the keys on both sides", id: "inBetween")
        opens("Relax or Push", .shape, "Settle the pose, make it stronger, or carry it forward to later keys", id: "shape")
        opens("Constraints", .constraints, "Rules that move a bone by themselves", id: "constraints")
    }

    @ViewBuilder private func morePanels(_ short: Bool) -> some View {
        opens("Trails", .trails, "Show the path of the selection and nearby poses", id: "trails")
        let hidden = hiddenGroups
        Button { panel = panel == .groups ? nil : .groups } label: {
            if hidden == 0 { Text("Groups") } else { Label(short ? "\(hidden)" : "Groups, \(hidden) hidden", systemImage: "eye.slash.fill").labelStyle(.titleAndIcon) }
        }
        .help(hidden == 0 ? "Color, hide and select bones by group" : "Bone groups, \(hidden) hidden")
        .accessibilityLabel(hidden == 0 ? "Bone groups" : "Bone groups, \(hidden) hidden").accessibilityIdentifier("macpoly.rig.groups")
        .anchorPreference(key: GroupsButtonPlace.self, value: .bounds) { $0 }
    }

    // MARK: Weights

    private func weights(_ narrow: Bool) -> some View {
        @Bindable var painter = editor.rig.weights
        let rig = tool.rig(editor), locked = painter.isLocked(editor)
        let heading = title("Paint Weights", locked ? "This bone is locked" : "Red is full, blue is none", "paintbrush.pointed")
        let target = Group {
            Picker("Bone", selection: Binding(get: { painter.joint }, set: { if let id = $0 { tool.choose(id, toggle: false, editor: editor) } })) {
                ForEach(rig?.joints ?? []) { Text($0.name).tag(Optional($0.id)) }
            }
            .frame(width: 150).help("The bone whose weights you paint. You can also hold Command and click a bone")
            .accessibilityIdentifier("macpoly.rig.weights.bone")
            Toggle("Lock", isOn: Binding(get: { locked }, set: { painter.setLocked($0, editor: editor) }))
                .toggleStyle(.switch).controlSize(.mini).fixedSize().help("Keep the weights of this bone as they are")
                .accessibilityIdentifier("macpoly.rig.weights.lock")
            Toggle("Mirror", isOn: $painter.isMirrored).toggleStyle(.switch).controlSize(.mini).fixedSize()
                .help("Paint the bone on the other side at the same time").accessibilityIdentifier("macpoly.rig.weights.mirror")
        }
        let tools = opens("Weight Tools", .tools, "Smooth, mirror, limit or clean all weights", id: "weightTools")
        return Group {
            if narrow {
                HStack(spacing: 8) { heading; tools; done }
                HStack(spacing: 8) { target }
                brushes()
                HStack(spacing: 8) { brushSettings }
            } else {
                HStack(spacing: 8) { heading; target; tools; done }
                HStack(spacing: 8) { brushes(); brushSettings }
            }
        }
    }

    /// A vertex group, painted with the same brushes as a bone.
    private func area(_ narrow: Bool) -> some View {
        @Bindable var painter = editor.rig.weights
        let groups = painter.objectID.flatMap { editor.snapshot.objects[$0]?.kind.meshData?.vertexGroups } ?? []
        let heading = title("Paint Group", "Red is inside, blue is outside", "paintbrush.pointed")
        let target = Group {
            Picker("Group", selection: Binding(get: { painter.group }, set: { if let id = $0 { tool.startArea(id, editor: editor) } })) {
                ForEach(groups) { Text($0.name).tag(Optional($0.id)) }
            }
            .frame(width: 150).help("The group that you paint").accessibilityIdentifier("macpoly.area.group")
            Toggle("Mirror", isOn: $painter.isMirrored).toggleStyle(.switch).controlSize(.mini).fixedSize()
                .help("Paint both sides of the object at the same time").accessibilityIdentifier("macpoly.area.mirror")
        }
        return Group {
            if narrow {
                HStack(spacing: 8) { heading; done }
                HStack(spacing: 8) { target }
                brushes(area: true)
                HStack(spacing: 8) { brushSettings }
            } else {
                HStack(spacing: 8) { heading; target; done }
                HStack(spacing: 8) { brushes(area: true); brushSettings }
            }
        }
    }

    private func brushes(area: Bool = false) -> some View {
        let painter = editor.rig.weights
        return StudioSegments(items: WeightPainter.Brush.allCases.map {
            .init(value: $0, title: $0.rawValue, systemImage: nil, help: Self.help($0, area: area), identifier: "macpoly.rig.weights.brush.\($0.rawValue.lowercased())")
        }, selection: painter.brush, height: 20) { painter.brush = $0 }
    }

    @ViewBuilder private var brushSettings: some View {
        @Bindable var painter = editor.rig.weights
        Group {
            if painter.brush == .gradient {
                Toggle("Round", isOn: $painter.isRadial).toggleStyle(.switch).controlSize(.mini).fixedSize()
                    .help("Fade in every direction from where the drag starts").accessibilityIdentifier("macpoly.rig.weights.radial")
            } else {
                StudioSlider(title: "Size", value: min(painter.radius, painter.reach), range: painter.reach * 0.005...painter.reach, labelWidth: 26,
                             format: { String(format: $0 < 0.1 ? "%.3f m" : "%.2f m", $0) }) { painter.radius = $0 }
                    .frame(width: 170).help("Brush size. [ and ] change it too")
                StudioSlider(title: "Strength", value: painter.strength, range: 0.01...1, labelWidth: 50,
                             format: { "\(Int(($0 * 100).rounded()))%" }) { painter.strength = $0 }.frame(width: 180)
            }
        }
    }

    private static func help(_ brush: WeightPainter.Brush, area: Bool = false) -> String {
        switch brush {
        case .add where area: "Take more of the mesh into the area"
        case .subtract where area: "Take less of the mesh into the area"
        case .smooth where area: "Soften the edge of the area"
        case .add: "Follow this bone more"
        case .subtract: "Follow this bone less"
        case .set: "Paint exactly the weight set by Strength"
        case .smooth: "Even out the weights of this bone"
        case .gradient: "Drag from full weight to no weight"
        }
    }

    // MARK: Human rig

    private func human(_ narrow: Bool) -> some View {
        let problem = tool.human.problem
        let heading = title("Human Rig", tool.human.hovered?.title ?? "Drag the dots into the joints", "figure.stand")
        let state = Text(problem ?? "Both sides move together").foregroundStyle(problem == nil ? Color.secondary : Color.orange)
            .lineLimit(narrow ? 2 : 1).frame(maxWidth: narrow ? 340 : 420, alignment: .leading).accessibilityIdentifier("macpoly.rig.human.problem")
        let actions = Group {
            Button("Add Rig") { tool.human.apply(editor: editor) }.buttonStyle(.studioPrimary)
                .disabled(problem != nil || tool.job != nil)
                .help(problem ?? "Create bones, IK and weights in one step").accessibilityIdentifier("macpoly.rig.human.apply")
            Button("Cancel") { tool.stop(editor: editor) }.help("Leave without adding a rig (Escape)").accessibilityIdentifier("macpoly.rig.human.cancel")
        }
        return Group {
            if narrow {
                HStack(spacing: 10) { heading; actions }
                state
            } else { HStack(spacing: 10) { heading; state; actions } }
        }
    }
}

private struct GroupsButtonPlace: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// What the buttons of the HUD open.
struct RigPanel: View {
    let kind: RigHUD.Panel
    @Bindable var editor: DocumentEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch kind {
            case .library: PoseLibraryPanel(editor: editor)
            case .between: InBetweenPanel(editor: editor)
            case .shape: PoseShapingPanel(editor: editor)
            case .constraints: BoneConstraintPanel(editor: editor)
            case .trails: TrailPanel(editor: editor)
            case .groups: BoneGroupPanel(editor: editor)
            case .tools: WeightToolPanel(editor: editor)
            case .moves:
                let id = editor.rig.likelySkeleton(editor)
                if let rig = id.flatMap({ editor.snapshot.skeletons[$0] }), (try? AnimalBones(rig)) != nil { AnimalMovesPanel(editor: editor, rig: rig) }
                else { CharacterMovesPanel(editor: editor, skeletonID: id) }
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .padding(14)
        // Names of groups are short, and the canvas behind them is what counts.
        .frame(width: kind == .groups ? 230 : 320, alignment: .leading)
    }
}

/// Shows its effect while it is held and keeps it when let go.
private struct LiveSlider: View {
    @Bindable var editor: DocumentEditorState
    let title: String
    let rest: Double
    let identifier: String
    let change: (Double) -> Void
    @State private var held = false

    var body: some View {
        HStack {
            Text(title).frame(width: 60, alignment: .leading)
            Slider(value: Binding(get: { editor.rig.live ?? rest }, set: { value in
                change(value)
                // Arrow keys and VoiceOver change the value without holding the slider.
                if !held { editor.rig.endLive(editor: editor) }
            }), in: 0...1) { now in
                held = now
                if !now { editor.rig.endLive(editor: editor) }
            }
            .accessibilityLabel(title).accessibilityIdentifier(identifier)
            Text("\(Int(((editor.rig.live ?? rest) * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
        }
    }
}

private struct PoseLibraryPanel: View {
    @Bindable var editor: DocumentEditorState
    @State private var chosen: UUID?
    @State private var name = ""

    var body: some View {
        let poses = editor.rig.rig(editor)?.rigAuthoring?.poses ?? []
        let pose = poses.first { $0.id == chosen } ?? poses.first
        StudioCaption("Saved Poses")
        if let pose {
            Picker("Pose", selection: Binding(get: { pose.id }, set: { chosen = $0 })) { ForEach(poses) { Text($0.name).tag($0.id) } }
                .accessibilityLabel("Saved Pose").accessibilityIdentifier("macpoly.rig.library.pose")
            LiveSlider(editor: editor, title: "Blend", rest: 0, identifier: "macpoly.rig.library.blend") { editor.rig.blend($0, toward: pose.id, editor: editor) }
            StudioHint("Drag part of the way toward this pose. Selected bones only, or all when none is selected.")
        } else { StudioHint("Save a pose to come back to it, or to blend toward it.") }
        HStack {
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).accessibilityLabel("Name of the New Pose").accessibilityIdentifier("macpoly.rig.library.name")
            Button("Save Pose") { editor.rig.savePose(name.isEmpty ? "Pose \(poses.count + 1)" : name, editor: editor); name = "" }
                .accessibilityIdentifier("macpoly.rig.library.save")
        }
        if let pose {
            Button(editor.snapshot.asset(.pose(pose.id)) == nil ? "Add “\(pose.name)” to Library…" : "Edit “\(pose.name)” in Library…") { editor.editAsset(.pose(pose.id)) }
                .lineLimit(1).help("Use this pose on characters in all your projects")
                .accessibilityIdentifier("macpoly.rig.library.asset")
        }
    }
}

private struct InBetweenPanel: View {
    @Bindable var editor: DocumentEditorState
    var body: some View {
        StudioCaption("In-Between")
        LiveSlider(editor: editor, title: "Position", rest: 0.5, identifier: "macpoly.rig.inBetween.amount") { editor.rig.inBetween($0, editor: editor) }
        StudioHint("Put the playhead between two keys. Left stays close to the key before, right to the key after.")
    }
}

private struct TrailPanel: View {
    @Bindable var editor: DocumentEditorState
    var body: some View {
        @Bindable var trails = editor.rig.trails
        let redraw: @MainActor () -> Void = { editor.onRequestViewportRedraw?() }
        Toggle("Show Trails", isOn: Binding(get: { trails.isOn }, set: { trails.isOn = $0; redraw() })).toggleStyle(.switch)
            .accessibilityIdentifier("macpoly.trails.show")
        Picker("Frames", selection: Binding(get: { trails.framesAround }, set: { trails.framesAround = $0; redraw() })) {
            Text("Whole Clip").tag(0)
            ForEach([12, 24, 48, 120], id: \.self) { Text("\($0) on Each Side").tag($0) }
        }
        .disabled(!trails.isOn).accessibilityIdentifier("macpoly.trails.range")
        Stepper("Ghosts on Each Side: \(trails.ghostsPerSide)", value: Binding(get: { trails.ghostsPerSide }, set: { trails.ghostsPerSide = $0; redraw() }), in: 0...10)
            .disabled(!trails.isOn).accessibilityIdentifier("macpoly.trails.ghosts")
        Stepper("Frames Between Ghosts: \(trails.ghostStep)", value: Binding(get: { trails.ghostStep }, set: { trails.ghostStep = $0; redraw() }), in: 1...60)
            .disabled(!trails.isOn || trails.ghostsPerSide == 0).accessibilityIdentifier("macpoly.trails.step")
        StudioHint(trails.isOn ? trails.note ?? "Yellow dots are keys. Red is before the playhead, green after it."
            : "Turn trails on to see the path of the selection. Renders and exports never show them.")
    }
}

private struct UnsolvedButton: View {
    let missing: RigTool.Unsolved
    let editor: DocumentEditorState
    var body: some View {
        Button("Select \(missing.vertices.count.formatted()) \(missing.bound ? "Unsolved" : "Skipped") \(missing.vertices.count == 1 ? "Point" : "Points")") { editor.rig.selectUnsolved(editor: editor) }
            .help(missing.bound ? "These points follow the nearest bone, because the shape gave no answer" : "The last weight tool left these points as they were")
    }
}

private struct WeightToolPanel: View {
    @Bindable var editor: DocumentEditorState
    @State private var strength = 0.5
    @State private var limit = 4
    @State private var threshold = 0.01

    var body: some View {
        let painter = editor.rig.weights, busy = editor.rig.job != nil
        Group {
            StudioCaption("Whole Mesh")
            StudioSlider(title: "Strength", value: strength, range: 0.05...1, format: { "\(Int(($0 * 100).rounded()))%" }) { strength = $0 }
            HStack {
                Button("Smooth") { painter.apply(.smooth(strength: strength, repeats: 3), editor: editor) }.accessibilityIdentifier("macpoly.rig.weights.smooth")
                Button("Sharpen") { painter.apply(.sharpen(strength: strength, repeats: 1), editor: editor) }.accessibilityIdentifier("macpoly.rig.weights.sharpen")
            }
            Divider()
            HStack {
                Button("Mirror Left to Right") { painter.apply(.mirror(.positiveToNegative), editor: editor) }.accessibilityIdentifier("macpoly.rig.weights.mirrorLeft")
                Button("Right to Left") { painter.apply(.mirror(.negativeToPositive), editor: editor) }.accessibilityIdentifier("macpoly.rig.weights.mirrorRight")
            }
            StudioHint("Left is the +X side. Bones are matched by name and place.")
            Divider()
            HStack {
                Stepper("At Most \(limit) \(limit == 1 ? "Bone" : "Bones") per Point", value: $limit, in: 1...4)
                Spacer()
                Button("Limit") { painter.apply(.limit(bones: limit), editor: editor) }.accessibilityIdentifier("macpoly.rig.weights.limit")
            }
            HStack {
                StudioSlider(title: "Remove Below", value: threshold, range: 0.001...0.2, format: { String(format: "%.1f%%", $0 * 100) }) { threshold = $0 }
                Button("Clean") { painter.apply(.clean(below: threshold), editor: editor) }.accessibilityIdentifier("macpoly.rig.weights.clean")
            }
            if let missing = editor.rig.unsolved {
                UnsolvedButton(missing: missing, editor: editor).accessibilityIdentifier("macpoly.rig.weights.unsolved")
            }
            StudioHint("Locked bones keep their weights.")
        }
        .disabled(busy)
    }
}

/// Bone constraints of the active bone.
struct BoneConstraintPanel: View {
    @Bindable var editor: DocumentEditorState

    private var rig: SkeletonResource? { editor.rig.rig(editor) }
    private var bone: JointNode? { rig?.joints.first { $0.id == editor.rig.activeBone } }
    private var curves: [SceneObject] { editor.snapshot.curveObjects }

    private func store(_ label: String, _ edit: (inout SkeletonResource) throws -> Void) {
        guard var rig else { return }
        do {
            try edit(&rig)
            _ = editor.commit(.batch(commands: [.updateSkeleton(skeleton: rig)], label: label))
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func add(_ kind: BoneRelation.Kind) {
        guard let bone else { return }
        store("Add Bone Constraint") { try $0.setRelation(BoneRelation(jointID: bone.id, kind: kind)) }
    }

    var body: some View {
        if let rig, let bone {
            let tip = editor.currentPacket?.skeletons.first { $0.id == rig.id }?.bones.first { $0.jointID == bone.id }?.tailWorld ?? .zero
            HStack {
                StudioCaption(bone.name)
                Spacer()
                Menu("Add") {
                    Button("Aim At") { add(.dampedTrack(target: .point(tip + [0, 0, 1]), axis: .posY)) }
                    Button("Limit Rotation") { add(.limitRotation(minDegrees: [-45, -45, -45], maxDegrees: [45, 45, 45])) }
                    Button("Match Rotation") {
                        if let source = rig.joints.first(where: { $0.id != bone.id }) { add(.copyRotation(source: source.id, fromRest: true)) }
                    }.disabled(rig.joints.count < 2)
                    Button("Stretch To") { add(.stretchTo(target: .point(tip), keepVolume: true)) }
                    Button(curves.isEmpty ? "Follow a Curve (Add a Curve First)" : "Follow a Curve") {
                        if let curve = curves.first {
                            let length = min(rig.chain(endingAt: bone.id, length: BoneRelation.maximumChain).count, BoneRelation.maximumChain)
                            add(.splineIK(curve: curve.id, chainLength: length, stretch: false, twistDegrees: 0))
                        }
                    }.disabled(curves.isEmpty)
                }
                .fixedSize().accessibilityLabel("Add Bone Constraint").accessibilityIdentifier("macpoly.rig.constraints.add")
            }
            let items = rig.relations.filter { $0.jointID == bone.id }
            if items.isEmpty { StudioHint("A constraint moves this bone by itself, for example to look at a target or to follow a curve.") }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items) { item in
                        BoneConstraintRow(item: item, rig: rig, objects: editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }, curves: curves) { next in
                            store("Change Bone Constraint") { try $0.setRelation(next) }
                        } remove: { store("Remove Bone Constraint") { try $0.removeRelation(item.id) } }
                    }
                }
            }
            .frame(height: items.isEmpty ? 0 : min(320, CGFloat(items.count) * 170))
        } else { StudioHint("Click a bone to see and add its constraints.") }
    }
}

private struct BoneConstraintRow: View {
    let item: BoneRelation
    let rig: SkeletonResource
    let objects: [SceneObject]
    let curves: [SceneObject]
    let save: (BoneRelation) -> Void
    let remove: () -> Void
    @State private var influence: Double?
    @State private var held = false

    private func keep() {
        guard let value = influence else { return }
        influence = nil
        guard value != item.influence else { return }
        var next = item
        next.influence = value
        save(next)
    }

    private func set(_ kind: BoneRelation.Kind) { var next = item; next.kind = kind; save(next) }

    private func number(_ title: String, _ value: Double, _ change: @escaping (Double) -> Void) -> some View {
        TextField(title, value: Binding(get: { value }, set: { if $0 != value { change($0) } }), format: .number.precision(.fractionLength(0...2)))
            .textFieldStyle(.roundedBorder).frame(width: 58).accessibilityLabel(title)
    }

    private func target(_ value: BoneTarget, _ change: @escaping (BoneTarget) -> Void) -> some View {
        Picker("Target", selection: Binding(get: { value }, set: { change($0) })) {
            if case .point = value { Text("A Fixed Point").tag(value) }
            Section("Objects") { ForEach(objects) { Text($0.name).tag(BoneTarget.object($0.id)) } }
            Section("Bones") { ForEach(rig.joints.filter { $0.id != item.jointID }) { Text($0.name).tag(BoneTarget.joint($0.id)) } }
        }
        .accessibilityIdentifier("macpoly.rig.constraints.target")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(item.shownName, isOn: Binding(get: { item.enabled }, set: { var next = item; next.enabled = $0; save(next) }))
                    .font(.system(size: 12, weight: .semibold)).help("Turn this constraint on or off")
                Spacer()
                Button(role: .destructive, action: remove) { Image(systemName: "trash") }.buttonStyle(.borderless)
                    .help("Remove this constraint").accessibilityLabel("Remove \(item.shownName)")
            }
            switch item.kind {
            case .dampedTrack(let to, let axis):
                target(to) { set(.dampedTrack(target: $0, axis: axis)) }
                Picker("Points With", selection: Binding(get: { axis }, set: { set(.dampedTrack(target: to, axis: $0)) })) {
                    ForEach(TrackAimAxis.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            case .limitRotation(let low, let high):
                ForEach(0..<3, id: \.self) { i in
                    let axis = ["X", "Y", "Z"][i]
                    HStack {
                        Text("\(axis) from")
                        number("\(axis) minimum", low[i]) { var next = low; next[i] = $0; set(.limitRotation(minDegrees: next, maxDegrees: high)) }
                        Text("to")
                        number("\(axis) maximum", high[i]) { var next = high; next[i] = $0; set(.limitRotation(minDegrees: low, maxDegrees: next)) }
                        Text("degrees")
                    }
                }
            case .copyRotation(let source, let fromRest):
                Picker("From Bone", selection: Binding(get: { source }, set: { set(.copyRotation(source: $0, fromRest: fromRest)) })) {
                    ForEach(rig.joints.filter { $0.id != item.jointID }) { Text($0.name).tag($0.id) }
                }
                Toggle("Only What Changed From Rest", isOn: Binding(get: { fromRest }, set: { set(.copyRotation(source: source, fromRest: $0)) }))
            case .stretchTo(let to, let keepVolume):
                target(to) { set(.stretchTo(target: $0, keepVolume: keepVolume)) }
                Toggle("Keep Volume", isOn: Binding(get: { keepVolume }, set: { set(.stretchTo(target: to, keepVolume: $0)) }))
            case .splineIK(let curve, let length, let stretch, let twist):
                Picker("Curve", selection: Binding(get: { curve }, set: { set(.splineIK(curve: $0, chainLength: length, stretch: stretch, twistDegrees: twist)) })) {
                    ForEach(curves) { Text($0.name).tag($0.id) }
                }
                Stepper("Bones: \(length)", value: Binding(get: { length }, set: { set(.splineIK(curve: curve, chainLength: $0, stretch: stretch, twistDegrees: twist)) }),
                        in: 1...max(1, rig.chain(endingAt: item.jointID, length: BoneRelation.maximumChain).count))
                HStack {
                    Toggle("Stretch", isOn: Binding(get: { stretch }, set: { set(.splineIK(curve: curve, chainLength: length, stretch: $0, twistDegrees: twist)) }))
                    Text("Twist")
                    number("Twist in degrees", twist) { set(.splineIK(curve: curve, chainLength: length, stretch: stretch, twistDegrees: $0)) }
                }
            }
            HStack {
                Text("Influence")
                Slider(value: Binding(get: { influence ?? item.influence }, set: { influence = $0; if !held { keep() } }), in: 0...1) { now in
                    held = now
                    if !now { keep() }
                }.accessibilityLabel("Influence of \(item.shownName)")
                Text("\(Int(((influence ?? item.influence) * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }
}

/// Trails for objects and bones, in the timeline.
struct TrailButton: View {
    @Bindable var editor: DocumentEditorState
    @State private var isOpen = false
    var body: some View {
        Button { isOpen.toggle() } label: { Label("Trails", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            .fixedSize()
            .help("Show the path of the selection and nearby poses")
            .accessibilityIdentifier("macpoly.timeline.trails")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { RigPanel(kind: .trails, editor: editor).escapeCloses($isOpen) }
    }
}

/// The way in from the inspector.
struct RigToolsCard: View {
    @Bindable var editor: DocumentEditorState
    let skeletonID: SkeletonID?
    let dualQuaternion: Bool
    @State private var showsMoves = false

    var body: some View {
        let object = editor.activeObject, data = object?.kind.meshData, bound = data?.skinBinding != nil, busy = editor.rig.job != nil
        VStack(alignment: .leading, spacing: 6) {
            StudioCaption("On the Canvas")
            HStack(spacing: 6) {
                Button("Pose Bones", systemImage: "figure.arms.open") { editor.rig.startPosing(skeletonID, editor: editor) }
                    .disabled(skeletonID == nil).help(skeletonID == nil ? "Add a skeleton first" : "Click and turn bones in the canvas")
                    .accessibilityIdentifier("macpoly.inspector.rigging.pose")
                Button("Paint Weights", systemImage: "paintbrush.pointed") { editor.rig.startWeights(editor: editor) }
                    .disabled(!bound).help(bound ? "Paint how strongly the mesh follows each bone" : "Bind the mesh to a skeleton first")
                    .accessibilityIdentifier("macpoly.inspector.rigging.paint")
            }
            // In a row of its own: cut off to “Move…” it reads like the tool that moves objects.
            Button("Walks and Other Moves…", systemImage: "figure.walk") { showsMoves.toggle() }
                .disabled(skeletonID == nil).help(skeletonID == nil ? "Add a skeleton first" : "Give this character ready moves, bring one from elsewhere, or check its motion")
                .accessibilityIdentifier("macpoly.inspector.rigging.moves")
                .popover(isPresented: $showsMoves, arrowEdge: .leading) { RigPanel(kind: .moves, editor: editor) }
            Button("Fewer Bones for a Game…", systemImage: "gamecontroller") { NSApp.sendAction(#selector(StudioWindowController.fewerBonesAction(_:)), to: nil, from: nil) }
                .disabled(skeletonID == nil).help(skeletonID == nil ? "Add a skeleton first" : "Take away bones that nobody will miss, and see how far the surface moves")
                .accessibilityIdentifier("macpoly.inspector.rigging.fewerBones")
            if let object, data != nil {
                HStack(spacing: 6) {
                    Button("Bind by Shape") {
                        if let skeletonID { editor.rig.bindByShape(object.id, to: skeletonID, dualQuaternion: dualQuaternion, editor: editor) }
                    }
                    .disabled(skeletonID == nil || busy)
                    .help(skeletonID == nil ? "Add a skeleton first" : busy ? "Another calculation is running" : "Weights that follow the shape, so one leg does not pull the other")
                    .accessibilityIdentifier("macpoly.inspector.rigging.bindByShape")
                    Button("Add Human Rig…") { editor.rig.startHuman(editor: editor) }
                        .disabled(bound || busy).help(bound ? "Unbind this mesh first" : "Place a ready skeleton inside a standing body")
                        .accessibilityIdentifier("macpoly.inspector.rigging.human")
                }
            }
            if let missing = editor.rig.unsolved {
                UnsolvedButton(missing: missing, editor: editor).accessibilityIdentifier("macpoly.inspector.rigging.unsolved")
            }
        }
        .controlSize(.small)
    }
}
