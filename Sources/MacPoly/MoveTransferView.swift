import AppKit
import PolyCore
import PolyEvaluation
import PolyExchange
import SwiftUI
import UniformTypeIdentifiers

/// Brings a move from one figure to another. Both play side by side while the bones are checked.
struct MoveTransferView: View {
    @State var model: MoveTransferModel
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    /// The bone of the target under the pointer. It lights up in both figures.
    @State private var pointed: JointID?
    /// The row that was clicked. It stays lit until it is clicked again.
    @State private var held: JointID?
    private var lit: JointID? { pointed ?? held }
    @State private var showsBones = false
    /// The moment of the video under the hand while its start or end is dragged.
    @State private var still: Double?

    init(model: MoveTransferModel, showsBones: Bool = false, lit: JointID? = nil, close: @escaping () -> Void) {
        _model = State(initialValue: model)
        _showsBones = State(initialValue: showsBones)
        _held = State(initialValue: lit)
        self.close = close
    }

    private var colors: StudioColors { model.editor.preferences.appearance.palette(scheme: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Bring a Move").font(.system(size: 17, weight: .semibold))
                StudioHint("Any move, on any figure. Standing feet stay where they stand, and the pace suits the new legs.")
            }
            HStack(spacing: 10) {
                card(sourceMenu, "move", HStack(spacing: 8) {
                    Button("Motion File…") { choose() }.accessibilityIdentifier("macpoly.transfer.file")
                    Button("Video…") { chooseVideo() }.accessibilityIdentifier("macpoly.transfer.video")
                }, hint: "Pick a move above, or drop a file or a video here.", isEmpty: model.source == nil, model.result?.source, model.result.flatMap { r in lit.flatMap { r.made.match.sources[$0] } }, colors.accent.opacity(0.65))
                Image(systemName: "arrow.right").font(.system(size: 17, weight: .semibold)).foregroundStyle(colors.accent).accessibilityHidden(true)
                card(targetMenu, "figure", Button("Add a Character") { model.addCharacter() }.accessibilityIdentifier("macpoly.transfer.addCharacter"), hint: "There is no figure in this project yet.", isEmpty: model.figures.isEmpty, model.result?.target, lit, colors.accent)
            }
            if model.source == .video || model.watching != nil { videoPart }
            bones
            options
            Divider()
            footer
        }
        .font(.system(size: 12))
        .padding(20)
        .frame(width: 660)
        .background(colors.sidebar)
        .tint(colors.accent)
        .environment(\.studioColors, colors)
        .onAppear { if model.result == nil, model.problem == nil { model.refresh() } }
        .onDisappear { model.stop() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: MoveTransferModel.canRead) else { return false }
            model.read(url)
            return true
        }
    }

    // MARK: The two figures

    private func card(_ menu: some View, _ kind: String, _ help: some View, hint: String, isEmpty: Bool, _ motion: SkeletonMotion?, _ bone: JointID?, _ color: Color) -> some View {
        VStack(spacing: 0) {
            menu.padding(.horizontal, 10).padding(.top, 9)
            ZStack {
                if kind == "move", let watching = model.watching {
                    if let preview = watching.preview { SeenPicture(preview: preview, seen: watching.body).padding(8) }
                } else if kind == "move", model.source == .video, let take = model.video {
                    PlayingVideo(take: take, part: model.trim, seconds: model.result?.target.seconds ?? model.trim.upperBound - model.trim.lowerBound, still: still, lit: bone.flatMap { id in motion.flatMap { BodyParts($0.skeleton).part(of: id) } }).padding(8)
                } else if let motion { MovingFigure(motion: motion, lit: bone, color: color, seconds: model.result?.target.seconds ?? motion.seconds, share: share(of: motion)) } else {
                    VStack(spacing: 11) {
                        Image(systemName: kind == "move" ? "figure.walk.motion" : "figure.stand").font(.system(size: 44, weight: .light)).foregroundStyle(.tertiary).accessibilityHidden(true)
                        if isEmpty {
                            Text(hint).foregroundStyle(.secondary)
                            help
                        }
                    }
                }
                if model.isBusy, model.watching == nil || kind == "figure" { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(10) }
            }
            .frame(maxWidth: .infinity).frame(height: 214)
        }
        .background(colors.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        // Without its own element, the card would give its name to every button and menu in it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.transfer.\(kind)")
    }

    /// The smaller figure is drawn smaller, but never too small to judge.
    private func share(of motion: SkeletonMotion) -> Double {
        guard let result = model.result else { return 1 }
        let source = MovingFigure.Limbs.height(result.source) * result.sourceSize, target = MovingFigure.Limbs.height(result.target) * result.made.size
        return max(0.55, (motion.skeleton.id == result.target.skeleton.id ? target : source) / max(source, target, 1e-9))
    }

    private var sourceMenu: some View {
        HStack(spacing: 6) {
            StudioCaption("Move")
            Menu {
                ForEach(model.moves, id: \.rig.id) { entry in
                    Section(entry.rig.name) {
                        ForEach(entry.clips) { clip in Button(clip.name) { model.source = .clip(entry.rig.id, clip.id) } }
                    }
                }
                if let file = model.file { Section(file.name) { ForEach(file.clips) { clip in Button(clip.name) { model.source = .file(clip.id) } } } }
                if let video = model.video { Section("Video") { Button(video.name) { model.source = .video } } }
                Divider()
                Button("Choose a Motion File…", systemImage: "folder") { choose() }
                Button("Copy from a Video…", systemImage: "video") { chooseVideo() }
            } label: { Text(model.watching?.name ?? (model.sourceName.isEmpty ? "Choose a move" : model.sourceName)).lineLimit(1) }
                .help("A move of another figure, motion capture from a file, or a person in a video").accessibilityLabel("Move").accessibilityIdentifier("macpoly.transfer.source")
        }
    }

    private var targetMenu: some View {
        HStack(spacing: 6) {
            StudioCaption("For")
            Menu {
                ForEach(model.figures) { rig in Button(model.editor.snapshot.figureName(of: rig)) { model.target = rig.id } }
            } label: { Text(model.targetRig.map { model.editor.snapshot.figureName(of: $0) } ?? "Choose a figure").lineLimit(1) }
                .disabled(model.figures.isEmpty).help(model.figures.isEmpty ? "Add a character or a human rig first" : "The figure that learns the move").accessibilityLabel("Figure").accessibilityIdentifier("macpoly.transfer.target")
        }
    }

    // MARK: The video

    private var videoPart: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let watching = model.watching {
                HStack(spacing: 10) {
                    ProgressView(value: watching.share).accessibilityLabel("Looking for the person in every picture")
                    Text("\(Int(watching.share * 100)) %").monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    Button("Stop") { model.stopWatching() }.controlSize(.small).help("Leave this video").accessibilityIdentifier("macpoly.transfer.stopVideo")
                }
                .frame(height: 42)
            } else if let take = model.video { TrimStrip(take: take, part: $model.trim, still: $still) }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TrialBadge()
                if model.watching == nil, let advice = model.video?.advice {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    Text(advice).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.transfer.advice")
                } else { StudioHint("One person, the whole body in view, and a camera that stands still. The video stays on this Mac.") }
            }
        }
    }

    // MARK: Bones

    @ViewBuilder private var bones: some View {
        if let match = model.match, let target = model.targetRig, let source = model.sourceRig {
            let missing = match.missing, count = target.joints.count { match.sources[$0.id] != nil }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: missing.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(missing.isEmpty ? Color.green : Color.orange).accessibilityHidden(true)
                    Text(missing.isEmpty ? "\(count) of \(target.joints.count) bones found their match" : "No match for \(missing.prefix(3).map { $0.title.lowercased() }.joined(separator: ", "))\(missing.count > 3 ? " and \(missing.count - 3) more" : "")")
                    Spacer()
                    if model.isCorrected { Button("Match Anew") { model.forgetCorrections() }.buttonStyle(.link).help("Forget your corrections").accessibilityIdentifier("macpoly.transfer.matchAnew") }
                    Button(showsBones ? "Hide Bones" : "Check Bones") { withAnimation(.snappy(duration: 0.2)) { showsBones.toggle() } }.controlSize(.small).accessibilityIdentifier("macpoly.transfer.bones")
                }
                if showsBones {
                    StudioHint("Each bone follows the one chosen next to it. Point at a row or click it to see both light up.")
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 3) {
                            ForEach(sorted(target, match)) { bone in row(bone, match, source) }
                        }
                        .padding(6)
                    }
                    .frame(height: 164)
                    .background(colors.field.opacity(0.6), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
    }

    /// The body from the hips up and out, then fingers and whatever else there is.
    private func sorted(_ rig: SkeletonResource, _ match: BoneMatch) -> [JointNode] {
        let order = Dictionary(uniqueKeysWithValues: BodyPart.allCases.enumerated().compactMap { index, part in match.targetParts[part].map { ($0, index) } })
        return rig.joints.enumerated().sorted { (order[$0.element.id] ?? 100, $0.offset) < (order[$1.element.id] ?? 100, $1.offset) }.map(\.element)
    }

    private func row(_ bone: JointNode, _ match: BoneMatch, _ source: SkeletonResource) -> some View {
        let isFree = match.sources[bone.id] == nil, isNeeded = match.targetParts.part(of: bone.id).map(match.missing.contains) ?? false
        return HStack(spacing: 6) {
            Text(bone.name).lineLimit(1).truncationMode(.middle).foregroundStyle(isFree ? .secondary : .primary).frame(maxWidth: .infinity, alignment: .leading)
            if isNeeded { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("This part of the body has no match") }
            Picker("Bone that drives \(bone.name)", selection: Binding(get: { match.sources[bone.id] }, set: { model.correct(bone.id, $0) })) {
                Text("Nothing").tag(nil as JointID?)
                Divider()
                ForEach(source.joints) { Text($0.name).tag(Optional($0.id)) }
            }
            .labelsHidden().controlSize(.small).frame(width: 150)
            .accessibilityIdentifier("macpoly.transfer.bone.\(bone.name)")
        }
        .padding(.leading, 6).padding(.vertical, 1)
        // Orange like the bones it lights up, so the eye finds them.
        .background(lit == bone.id ? Color.orange.opacity(0.24) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay { if lit == bone.id { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.orange, lineWidth: 1.5).allowsHitTesting(false) } }
        .contentShape(Rectangle())
        .onTapGesture { held = held == bone.id ? nil : bone.id }
        .accessibilityAction(named: "Show on the Figures") { held = held == bone.id ? nil : bone.id }
        .onHover { inside in if inside { pointed = bone.id } else if pointed == bone.id { pointed = nil } }
    }

    // MARK: Settings

    private var options: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
            GridRow {
                Text("Pace")
                Picker("Pace", selection: $model.settings.tempo) {
                    Text("Suits the Legs").tag(MotionTransferSettings.Tempo.natural)
                    Text("As Recorded").tag(MotionTransferSettings.Tempo.recorded)
                }
                .help("Short legs take quicker steps and long ones slower, or every moment keeps its time").accessibilityIdentifier("macpoly.transfer.tempo")
                Toggle("Plant the Feet", isOn: $model.settings.plantsFeet).help("A foot that stands stays at its spot").accessibilityIdentifier("macpoly.transfer.plant")
            }
            GridRow {
                Text("Path")
                Picker("Path", selection: $model.settings.travel) {
                    Text("As It Is").tag(MotionTransferSettings.Travel.keep)
                    Text("On the Spot").tag(MotionTransferSettings.Travel.onTheSpot)
                    Text("Over the Ground").tag(MotionTransferSettings.Travel.overGround)
                }
                .disabled(model.source == .video && model.settings.plantsFeet && model.settings.footLock != .automatic)
                .help("On the spot suits games that move the figure themselves").accessibilityIdentifier("macpoly.transfer.travel")
                Toggle("Face Forward", isOn: $model.settings.facesForward).help("The move begins the way the figure faces").accessibilityIdentifier("macpoly.transfer.forward")
            }
            if model.source == .video && model.settings.plantsFeet {
                GridRow {
                    Text("Foot lock")
                    Picker("Foot lock", selection: $model.settings.footLock) {
                        Text("Auto").tag(MotionTransferSettings.FootLock.automatic)
                        Text("Left").tag(MotionTransferSettings.FootLock.left)
                        Text("Right").tag(MotionTransferSettings.FootLock.right)
                        Text("Both").tag(MotionTransferSettings.FootLock.both)
                    }
                    .help("Lock a standing foot through the whole trim. Choose Auto for walking or jumping.")
                    .accessibilityIdentifier("macpoly.transfer.footLock")
                    Text(model.settings.footLock == .automatic ? "Follow steps" : "Entire trim")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .pickerStyle(.segmented).labelsHidden()
        .toggleStyle(LabeledCheckbox())
    }

    /// `labelsHidden` belongs to the pickers. These keep their words.
    private struct LabeledCheckbox: ToggleStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) {
                Toggle("", isOn: configuration.$isOn).toggleStyle(.checkbox).labelsHidden()
                configuration.label.onTapGesture { configuration.isOn.toggle() }
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Result

    private var footer: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let problem = model.problem {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(problem)
                        if let detail = model.detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                } else if model.watching != nil {
                    Text("Looking for the person in every picture…").foregroundStyle(.secondary)
                } else if model.isBusy {
                    // Never the words about the move before.
                    Text("Working the move out…").foregroundStyle(.secondary)
                } else if let result = model.result, model.isChecking, result.made.concerns.isEmpty {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                    Text("Looking at every frame… You can already bring the move.").foregroundStyle(.secondary)
                } else if let result = model.result {
                    let isGood = result.made.concerns.isEmpty
                    Image(systemName: isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(isGood ? Color.green : Color.orange).accessibilityHidden(true)
                    Text(summary(result)).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                } else { Text("Choose a move and a figure.").foregroundStyle(.secondary) }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 30, alignment: .topLeading)
            .padding(.bottom, 5)
            .accessibilityIdentifier("macpoly.transfer.result")
            HStack(spacing: 8) {
                Text("Name")
                TextField("Name of the new clip", text: Binding(get: { model.name }, set: { model.typedName = $0 })).textFieldStyle(.roundedBorder).frame(width: 210).accessibilityIdentifier("macpoly.transfer.name")
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Bring Move") { if model.bring() { close() } }.buttonStyle(.studioPrimary).keyboardShortcut(.defaultAction)
                    .disabled(model.refusal != nil).help(model.refusal ?? "Add the move as a new clip and play it").accessibilityIdentifier("macpoly.transfer.bring")
            }
        }
    }

    private func summary(_ result: MoveTransferModel.Result) -> String {
        let made = result.made, concerns = made.concerns
        // Without standing feet nothing was held, so there is less to promise.
        var words = !concerns.isEmpty ? Array(concerns.prefix(2)) : [made.clip.motion.plantsFeet ? "Looks good. Standing feet stay at their spot." : "The move is ready."]
        if made.speed > 0.05 { words.append(String(format: "Move the figure at %.2f m/s in your game.", made.speed)) }
        words += made.clip.motion.notes.prefix(1)
        if model.isChecking { words.append("Looking at every frame…") }
        return words.joined(separator: " ")
    }

    private func chooseVideo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = VideoFile.formats.compactMap { UTType(filenameExtension: $0) }
        panel.message = "Choose a video of one person, with the whole body in view and a camera that stands still."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.read(url)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MotionFile.formats.compactMap { UTType(filenameExtension: $0) }
        panel.message = "Choose a file with recorded motion, such as BVH or FBX."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.read(url)
    }
}

/// A figure of rounded limbs that plays its move over and over, seen from the front and a little from the side.
private struct MovingFigure: View {
    let motion: SkeletonMotion
    let lit: JointID?
    let color: Color
    /// Both figures take the same time, so they can be compared.
    let seconds: Double
    let share: Double
    @Environment(\.studioColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        let limbs = Limbs(motion)
        TimelineView(.animation(minimumInterval: 1 / 30, paused: isCalm)) { context in
            let time = seconds > 0 ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: seconds) / seconds : 0
            Canvas { canvas, size in draw(limbs, at: isCalm ? 0.25 : time, canvas, size) }
        }
        .accessibilityLabel("\(motion.name), playing")
        .accessibilityAddTraits(.isImage)
    }

    /// Bones of the body with their thickness.
    struct Limbs {
        /// In meters, as far as the source of the motion tells.
        static func height(_ motion: SkeletonMotion) -> Double {
            let heights = motion.skeleton.restWorldMatrices().values.map { $0.transformPoint(.zero).y }
            return ((heights.max() ?? 1) - (heights.min() ?? 0)) * motion.lifeScale
        }

        let pairs: [(from: Int, to: Int, width: Double, bone: JointID)], head: Int?, hips: Int, tall: Double, low: Double
        init(_ motion: SkeletonMotion) {
            let rig = motion.skeleton, parts = BodyParts(rig), index = Dictionary(rig.joints.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
            let first = motion.poses.first?.places ?? []
            func wide(_ part: BodyPart?) -> Double {
                switch part {
                case .hips, .spine, .chest: 0.105
                case .leftThigh, .rightThigh: 0.075
                case .leftShin, .rightShin, .leftUpperArm, .rightUpperArm, .neck: 0.055
                case .leftForearm, .rightForearm, .leftFoot, .rightFoot, .leftShoulder, .rightShoulder: 0.045
                default: 0.02
                }
            }
            pairs = rig.joints.enumerated().compactMap { i, joint in
                guard let id = joint.parentJointID, let p = index[id] else { return nil }
                return (p, i, wide(parts.part(of: id)), id)
            }
            head = parts[.head].flatMap { index[$0] }
            hips = parts[.hips].flatMap { index[$0] } ?? 0
            let worlds = rig.restWorldMatrices().values.map { $0.transformPoint(.zero) }
            tall = max((worlds.map(\.y).max() ?? 1) - (worlds.map(\.y).min() ?? 0), 1e-6)
            let feet = [BodyPart.leftToes, .rightToes, .leftFoot, .rightFoot].compactMap { parts[$0].flatMap { index[$0] } }
            low = motion.poses.map { pose in (feet.isEmpty ? Array(pose.places.indices) : feet).map { pose.places[$0].y }.min() ?? 0 }.min() ?? first.map(\.y).min() ?? 0
        }
    }

    private func draw(_ limbs: Limbs, at moment: Double, _ canvas: GraphicsContext, _ size: CGSize) {
        guard !motion.poses.isEmpty else { return }
        let places = motion.poses[min(Int(moment * Double(motion.poses.count)), motion.poses.count - 1)].places, scale = size.height * 0.68 * share / limbs.tall
        let ground = CGPoint(x: size.width / 2, y: size.height * 0.88), center = places[limbs.hips]
        let across = SIMD3(cos(0.62), 0, -sin(0.62)), away = SIMD3(sin(0.62), 0, cos(0.62))
        // The camera goes along with the hips. The height over the ground stays, so that a jump is seen.
        func point(_ p: SIMD3<Double>) -> CGPoint {
            let q = p - center, depth = q.x * away.x + q.z * away.z
            return CGPoint(x: ground.x + (q.x * across.x + q.z * across.z) * scale, y: ground.y - (p.y - limbs.low) * scale + depth * scale * 0.16)
        }
        func depth(_ p: SIMD3<Double>) -> Double { (p.x - center.x) * away.x + (p.z - center.z) * away.z }
        let shade = 0.32 - 0.14 * min(1, max(0, (center.y - limbs.low) / limbs.tall - 0.45) * 2), wide = limbs.tall * scale * 0.24
        canvas.fill(Path(ellipseIn: CGRect(x: ground.x - wide, y: ground.y - wide * 0.17, width: wide * 2, height: wide * 0.34)), with: .radialGradient(Gradient(colors: [.black.opacity(shade), .clear]), center: ground, startRadius: 0, endRadius: wide))
        for limb in limbs.pairs.sorted(by: { depth(places[$0.from]) + depth(places[$0.to]) < depth(places[$1.from]) + depth(places[$1.to]) }) {
            var path = Path()
            path.move(to: point(places[limb.from]))
            path.addLine(to: point(places[limb.to]))
            // Limbs that are farther away are paler.
            let near = min(1, max(0, 0.5 + (depth(places[limb.from]) + depth(places[limb.to])) / limbs.tall)), isLit = limb.bone == lit
            let style = StrokeStyle(lineWidth: max(2, limb.width * limbs.tall * scale), lineCap: .round)
            canvas.stroke(path, with: .color(colors.field), style: StrokeStyle(lineWidth: style.lineWidth + 2, lineCap: .round))
            canvas.stroke(path, with: .color(isLit ? .orange : color.opacity(0.55 + 0.45 * near)), style: style)
        }
        if let head = limbs.head {
            let radius = limbs.tall * scale * 0.085, up = head < places.count ? point(places[head]) : ground
            let neck = limbs.pairs.first { $0.to == head }.map { point(places[$0.from]) } ?? CGPoint(x: up.x, y: up.y + 1)
            let long = max(hypot(up.x - neck.x, up.y - neck.y), 0.001), middle = CGPoint(x: up.x + (up.x - neck.x) / long * radius * 0.7, y: up.y + (up.y - neck.y) / long * radius * 0.7)
            let ball = Path(ellipseIn: CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2))
            canvas.stroke(ball, with: .color(colors.field), lineWidth: 2)
            canvas.fill(ball, with: .color(colors.field))
            canvas.fill(ball, with: .color(motion.skeleton.joints[head].id == lit ? .orange : color))
        }
    }
}
