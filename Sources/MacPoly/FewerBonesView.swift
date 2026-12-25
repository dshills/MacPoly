import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// Takes bones away for a game. The figure on the left shows which ones go, and the words below say how much of that anybody will see.
struct FewerBonesView: View {
    @State var model: FewerBonesModel
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var pointed: JointID?

    init(model: FewerBonesModel, close: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.close = close
    }

    private var colors: StudioColors { model.editor.preferences.appearance.palette(scheme: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Fewer Bones for a Game").font(.system(size: 17, weight: .semibold))
                StudioHint("Bones that nobody will miss go, and the ones that move most alike take over. Every clip keeps its look.")
            }
            if let rig = model.rig {
                HStack(alignment: .top, spacing: 16) {
                    figure(rig)
                    VStack(alignment: .leading, spacing: 12) {
                        if model.figures.count > 1 { chooser }
                        whole(rig)
                        Divider()
                        list
                    }
                }
            } else {
                StudioHint("There is no figure in this project yet. Add a character or a human rig first.").padding(.vertical, 30)
            }
            Divider()
            footer
        }
        .font(.system(size: 12))
        .padding(20)
        .frame(width: 640)
        .background(colors.sidebar)
        .tint(colors.accent)
        .environment(\.studioColors, colors)
        .onDisappear { model.stop() }
    }

    // MARK: The figure

    private func figure(_ rig: SkeletonResource) -> some View {
        VStack(spacing: 0) {
            BoneFigure(rig: rig, gone: model.gone, pointed: $pointed) { model.mark($0) }
                .frame(width: 262, height: 330)
            HStack(spacing: 5) {
                if let bone = pointed.flatMap({ id in rig.joints.first { $0.id == id } }) {
                    Text(model.reasons[bone.id] ?? (model.marked.contains(bone.id) ? "Click to keep “\(bone.name)”" : "Click to remove “\(bone.name)”"))
                } else {
                    Circle().fill(Color.orange).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(model.gone.isEmpty ? "Click a bone to remove it" : "\(model.gone.count) \(model.gone.count == 1 ? "bone goes" : "bones go")")
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).frame(height: 34).padding(.horizontal, 8)
        }
        .background(colors.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private var chooser: some View {
        Picker("Figure", selection: $model.target) { ForEach(model.figures) { Text(model.editor.snapshot.figureName(of: $0)).tag(Optional($0.id)) } }
            .accessibilityIdentifier("macpoly.fewerBones.figure")
    }

    // MARK: How many

    private func whole(_ rig: SkeletonResource) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(rig.joints.count - model.gone.count)").font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                Text("of \(rig.joints.count) bones").foregroundStyle(.secondary)
                Spacer()
                if model.request != nil { Button("Start Over") { model.startOver() }.buttonStyle(.link).help("Keep every bone again").accessibilityIdentifier("macpoly.fewerBones.startOver") }
            }
            HStack(spacing: 8) {
                Text("At most")
                Slider(value: Binding(get: { Double(model.total) }, set: { model.total = Int($0.rounded()) }), in: Double(min(model.fewest, rig.joints.count - 1))...Double(rig.joints.count))
                    .disabled(model.fewest >= rig.joints.count)
                    .accessibilityLabel("Most bones for the whole figure").accessibilityIdentifier("macpoly.fewerBones.total")
                TextField("", value: Binding(get: { model.total }, set: { model.total = max(model.fewest, min(rig.joints.count, $0)) }), format: .number)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 52).accessibilityLabel("Most bones for the whole figure")
            }
            .controlSize(.small)
        }
    }

    private var list: some View {
        // Groups where something can go, the largest first. The rest is the body.
        let open = model.groups.filter { $0.needed < $0.family.bones.count }.sorted { ($0.family.bones.count, $1.id) > ($1.family.bones.count, $0.id) }, held = model.fixed.count
        return VStack(alignment: .leading, spacing: 6) {
            StudioCaption("Or by Part")
            ScrollView {
                VStack(spacing: 2) { ForEach(open) { row($0) } }.padding(6)
            }
            .frame(height: 184)
            .background(colors.field.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            if held > 0 { StudioHint("\(held) bones of the body and of what it holds always stay.") }
        }
    }

    private func row(_ group: FewerBonesModel.Group) -> some View {
        let count = group.family.bones.count, left = count - group.family.bones.count(where: model.gone.contains)
        return HStack(spacing: 8) {
            Text(group.family.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Text(left < count ? "\(left) of \(count)" : "\(count)").monospacedDigit().foregroundStyle(left < count ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
            Stepper("Most bones of \(group.family.name)", value: Binding(get: { min(group.keep, left) }, set: { model.keep($0, of: group.id) }), in: group.needed...count).labelsHidden()
                .accessibilityValue("\(left) of \(count)").accessibilityIdentifier("macpoly.fewerBones.group.\(group.family.name)")
        }
        .controlSize(.small).padding(.horizontal, 4).padding(.vertical, 1)
    }

    // MARK: Result

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let problem = model.problem {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(problem).textSelection(.enabled)
                } else if model.isBusy {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                    Text("Looking at every frame of every clip…").foregroundStyle(.secondary)
                } else if let result = model.result {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                    Text(([result.summary] + result.notes).joined(separator: " ")).foregroundStyle(.secondary)
                } else { Text("Say how many bones may stay, or click bones that should go.").foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .accessibilityIdentifier("macpoly.fewerBones.result")
            Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            Button("Use Fewer Bones") { if model.apply() { close() } }.buttonStyle(.studioPrimary).keyboardShortcut(.defaultAction)
                .disabled(model.refusal != nil).help(model.refusal ?? "Change the figure in one step. Undo brings every bone back").accessibilityIdentifier("macpoly.fewerBones.apply")
        }
    }
}

/// The bones at rest, seen from the front and a little from the side. Those that go are orange.
private struct BoneFigure: View {
    let rig: SkeletonResource
    let gone: Set<JointID>
    @Binding var pointed: JointID?
    let click: (JointID) -> Void
    @Environment(\.studioColors) private var colors

    private struct Line { let bone: JointID, from: CGPoint, to: CGPoint, depth: Double }

    private func lines(in size: CGSize) -> [Line] {
        let world = rig.restWorldMatrices(), turn = 0.45, c = cos(turn), s = sin(turn)
        func flat(_ p: SIMD3<Double>) -> SIMD3<Double> { [p.x * c - p.z * s, p.y, p.x * s + p.z * c] }
        let raw = rig.joints.compactMap { joint -> (JointID, SIMD3<Double>, SIMD3<Double>)? in
            guard let place = world[joint.id] else { return nil }
            return (joint.id, flat(place.transformPoint(.zero)), flat(place.transformPoint([0, joint.boneLength, 0])))
        }
        guard let first = raw.first else { return [] }
        var low = first.1, high = first.1
        for (_, a, b) in raw { low = simd_min(low, simd_min(a, b)); high = simd_max(high, simd_max(a, b)) }
        let span = simd_max(high - low, SIMD3(repeating: 1e-6)), scale = min((size.width - 28) / span.x, (size.height - 28) / span.y), middle = (low + high) / 2
        func point(_ p: SIMD3<Double>) -> CGPoint { CGPoint(x: size.width / 2 + (p.x - middle.x) * scale, y: size.height / 2 - (p.y - middle.y) * scale) }
        return raw.map { Line(bone: $0.0, from: point($0.1), to: point($0.2), depth: ($0.1.z + $0.2.z) / 2) }.sorted { $0.depth < $1.depth }
    }

    private func nearest(_ p: CGPoint, _ lines: [Line]) -> JointID? {
        let near = lines.map { line -> (JointID, Double) in
            let way = SIMD2(line.to.x - line.from.x, line.to.y - line.from.y), at = SIMD2(p.x - line.from.x, p.y - line.from.y), long = simd_length_squared(way)
            return (line.bone, simd_distance(at, way * (long > 1e-9 ? max(0.15, min(0.85, simd_dot(at, way) / long)) : 0)))
        }.min { $0.1 < $1.1 }
        return near.flatMap { $0.1 < 9 ? $0.0 : nil }
    }

    var body: some View {
        GeometryReader { space in
            let lines = lines(in: space.size)
            Canvas { context, _ in
                for line in lines {
                    let goes = gone.contains(line.bone), lit = line.bone == pointed, color = goes ? Color.orange : colors.accent
                    var path = Path()
                    path.move(to: line.from)
                    path.addLine(to: line.to)
                    context.stroke(path, with: .color(color.opacity(goes || lit ? 0.95 : 0.6)), style: StrokeStyle(lineWidth: lit ? 5 : goes ? 2 : 3, lineCap: .round, dash: goes && !lit ? [3, 4] : []))
                    let r = lit ? 3.6 : 2.3
                    context.fill(Path(ellipseIn: CGRect(x: line.from.x - r, y: line.from.y - r, width: 2 * r, height: 2 * r)), with: .color(goes ? .orange : .primary.opacity(0.75)))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in if case .active(let p) = phase { pointed = nearest(p, lines) } else { pointed = nil } }
            .onTapGesture { p in if let bone = nearest(p, lines) { click(bone) } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bones of the figure")
        .accessibilityValue(gone.isEmpty ? "All stay" : "\(gone.count) go")
        .accessibilityIdentifier("macpoly.fewerBones.canvas")
    }
}
