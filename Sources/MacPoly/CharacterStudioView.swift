import SwiftUI
import simd
import PolyCore
import PolyEvaluation

struct CharacterStudioView: View {
    @Bindable var session: CharacterStudioSession
    @State private var dragStart: Int?
    @State private var group = "Face"
    @State private var layerName = "Fringe"
    @State private var guide = 0
    @State private var handPage = "Gesture"
    @State private var jointPage = "Arms"
    @State private var digit = HandModel.Finger.index
    private var left: Bool { session.leftHand }
    private let accent = Color(red: 0.37, green: 0.91, blue: 0.79)
    private let panel = Color(red: 0.098, green: 0.116, blue: 0.148)
    private var draft: StudioCharacter { session.recipe }
    private typealias Section = CharacterStudioSession.Section

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                rail.frame(width: 172)
                Divider()
                stage
                Divider()
                inspector.frame(width: 326)
            }
            Divider()
            status
        }
        .frame(minWidth: 940, minHeight: 630)
        .background(panel)
        .preferredColorScheme(.dark)
        .tint(accent)
        .disabled(session.busy)
        .onAppear { if session.image == nil { session.refresh() } }
        .onChange(of: draft.face.style) { group = "Face" }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image(systemName: "person.crop.square.stack").foregroundStyle(accent).font(.title2)
            Text("Character Studio").font(.system(size: 16, weight: .semibold))
            Divider().frame(height: 22)
            Button("Open", systemImage: "folder") { session.open() }
                .accessibilityIdentifier("studio.open")
            Button("Save", systemImage: "square.and.arrow.down") { session.save() }
                .accessibilityIdentifier("studio.save")
            Spacer()
            Button("Undo", systemImage: "arrow.uturn.backward") { session.undo() }
                .disabled(!session.canUndo).labelStyle(.iconOnly).help("Undo Studio edit")
                .accessibilityIdentifier("studio.undo")
            Button("Redo", systemImage: "arrow.uturn.forward") { session.redo() }
                .disabled(!session.canRedo).labelStyle(.iconOnly).help("Redo Studio edit")
                .accessibilityIdentifier("studio.redo")
            Divider().frame(height: 22)
            Button("Export GLB…", systemImage: "shippingbox") { session.exportGLB() }
                .accessibilityIdentifier("studio.export")
            Button { session.insert() } label: {
                Label("Add to Scene", systemImage: "plus").fontWeight(.semibold)
                    .foregroundStyle(Color.black.opacity(0.86)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(accent, in: RoundedRectangle(cornerRadius: 8))
            }.accessibilityIdentifier("studio.insert")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).frame(height: 58)
    }

    private func heading(_ title: String) -> some View {
        Text(title.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1.35)
            .foregroundStyle(.secondary)
    }

    private var rail: some View {
        VStack(alignment: .leading, spacing: 5) {
            heading("Character").padding(.bottom, 4)
            TextField("Name", text: session.field(\.name))
                .textFieldStyle(.plain).font(.title2.weight(.medium)).accessibilityLabel("Character name")
            Menu {
                ForEach(StudioCharacter.Preset.allCases) { preset in
                    Button("\(preset.rawValue) · \(StudioCharacter(preset).face.style == .natural ? "Natural" : "Stylized")") {
                        session.edit(StudioCharacter(preset))
                        group = "Face"
                    }
                }
            } label: { Label("Presets", systemImage: "square.grid.2x2") }
            .padding(.bottom, 8)
            Divider()
            heading("Edit").padding(.vertical, 6)
            ForEach(Section.allCases) { item in
                let chosen = item == session.section
                Button {
                    session.select(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).frame(width: 19)
                        Text(item.rawValue)
                        Spacer()
                    }
                    .font(.system(size: 13, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? accent : .white.opacity(0.77))
                    .padding(.horizontal, 9).frame(height: 32)
                    .background(chosen ? accent.opacity(0.115) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("studio.\(item.rawValue)")
            }
            Spacer(minLength: 6)
            Divider()
            heading("Rig").padding(.vertical, 5)
            stat("Joints", "\(session.joints)")
            stat("Morphs", "\(session.keys)")
            stat("Vertices", session.vertices.formatted())
        }.padding(15)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }.font(.system(size: 12))
    }

    private var stage: some View {
        GeometryReader { g in
            let size = session.portrait ? min(g.size.width * 1.36, g.size.height + 16) : min(g.size.width * 1.22, g.size.height - 38)
            ZStack {
                RadialGradient(colors: [Color(red: 0.32, green: 0.40, blue: 0.47), Color(red: 0.115, green: 0.146, blue: 0.19)],
                               center: .init(x: 0.46, y: 0.35), startRadius: 10, endRadius: g.size.height * 0.83)
                if let image = session.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                        .frame(width: size, height: size).offset(y: 8)
                        .shadow(color: .black.opacity(0.2), radius: 20, y: 12)
                        .accessibilityLabel("Character preview")
                } else if session.error.isEmpty {
                    ProgressView("Building \(draft.name)…")
                }
                VStack {
                    HStack {
                        Picker("Framing", selection: $session.portrait) {
                            Text("Full body").tag(false)
                            Text(session.section == .hands ? "Hand" : "Portrait").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 158)
                            .onChange(of: session.portrait) { session.refresh() }
                        Spacer()
                        Menu("View") {
                            ForEach([0, 45, 90, 180, -90, -45], id: \.self) { value in
                                Button("\(value)°") { session.angle = value; session.refresh() }
                            }
                        }.fixedSize()
                    }
                    Spacer()
                    HStack(spacing: 12) {
                        Button { turn(-15) } label: { Image(systemName: "rotate.left") }.help("Rotate left")
                        Text("\(session.angle)°").monospacedDigit().frame(width: 44)
                        Button { turn(15) } label: { Image(systemName: "rotate.right") }.help("Rotate right")
                        Divider().frame(height: 16)
                        Button { magnify(-0.1) } label: { Image(systemName: "minus.magnifyingglass") }.help("Zoom out")
                        Button { session.angle = 0; session.zoom = 1; session.refresh() } label: {
                            Image(systemName: "viewfinder")
                        }.help("Front view")
                        Button { magnify(0.1) } label: { Image(systemName: "plus.magnifyingglass") }.help("Zoom in")
                    }
                    .buttonStyle(.plain).padding(.vertical, 10).padding(.horizontal, 17)
                    .background(.black.opacity(0.46), in: Capsule())
                }.padding(18)
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6).onChanged { drag in
                if dragStart == nil { dragStart = session.angle }
                session.angle = ((dragStart ?? 0) + Int(drag.translation.width / 2)) % 360
                session.refresh()
            }.onEnded { _ in dragStart = nil })
        }
    }

    private func magnify(_ delta: Double) {
        session.zoom = max(0.65, min(2.5, session.zoom + delta))
        session.refresh()
    }

    private func turn(_ delta: Int) {
        session.angle = (session.angle + delta) % 360
        session.refresh()
    }

    private var status: some View {
        HStack(spacing: 10) {
            if session.busy || session.updating { ProgressView().controlSize(.small) }
            else { Circle().fill(session.error.isEmpty ? accent : .orange).frame(width: 7, height: 7) }
            if !session.error.isEmpty { Text(session.error).foregroundStyle(.orange).textSelection(.enabled) }
            else if !session.notice.isEmpty { Text(session.notice) }
            else if session.updating { Text("Updating preview…") }
            else { Text("Drag to orbit") }
            Spacer()
            Text(draft.face.style == .natural ? "Natural" : "Stylized")
            Divider().frame(height: 14)
            Text("\(Int((draft.height * 100).rounded())) cm").monospacedDigit()
            Divider().frame(height: 14)
            Text(draft.detail.title + " detail")
        }.font(.system(size: 12)).foregroundStyle(.secondary)
            .padding(.horizontal, 17).padding(.vertical, 10).frame(minHeight: 36)
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(session.section.rawValue).font(.system(size: 19, weight: .semibold))
                Spacer()
                if session.section == .face {
                    Menu("Face preset") {
                        Button("Natural") { session.field(\.face).wrappedValue = FaceShape(); group = "Face" }
                        Divider()
                        ForEach(FaceShape.Preset.allCases) { preset in
                            Button(preset.title) { session.field(\.face).wrappedValue = preset.face }
                        }
                    }.fixedSize()
                }
            }.padding(17)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: session.section == .hands || session.section == .body ? 12 : 15) {
                    switch session.section {
                    case .body: proportions
                    case .hands: hands
                    case .face: facial
                    case .expression: expression
                    case .surface: surfaces
                    case .hair: grooming
                    case .outfit: outfit
                    case .pose:
                        poseMode
                        if session.animated { motion } else { posture }
                    }
                }.padding(17)
            }.id(session.section)
        }
    }

    private func slider(_ title: String, _ path: WritableKeyPath<StudioCharacter, Double>,
                        _ range: ClosedRange<Double> = 0...1) -> some View {
        row(title, session.field(path), range)
    }

    private func row(_ title: String, _ binding: Binding<Double>, _ range: ClosedRange<Double>, degrees: Bool = false) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: degrees ? "%.1f°" : "%.2f", binding.wrappedValue))
                    .monospacedDigit().foregroundStyle(accent)
            }
            Slider(value: binding, in: range, onEditingChanged: session.editing)
                .controlSize(.small).accessibilityLabel(title).accessibilityIdentifier("studio.control.\(title)")
        }
    }

    private func tabs(_ titles: [String], _ selected: Binding<String>, _ id: String) -> some View {
        HStack(spacing: 4) {
            ForEach(titles, id: \.self) { title in
                Button { selected.wrappedValue = title } label: {
                    let chosen = selected.wrappedValue == title
                    Text(title).font(.system(size: 12, weight: chosen ? .semibold : .regular))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(chosen ? Color.black : Color.white)
                        .background(chosen ? accent : .white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).accessibilityIdentifier("studio.\(id).\(title)")
            }
        }
    }

    @ViewBuilder private var proportions: some View {
        Picker("Detail", selection: session.field(\.detail)) {
            Text("Medium").tag(CharacterBody.Detail.medium)
            Text("High").tag(CharacterBody.Detail.high)
        }.pickerStyle(.segmented)
        heading("Proportions")
        HStack(spacing: 16) {
            slider("Height (m)", \.height, StudioCharacter.heights)
            slider("Build", \.width, StudioCharacter.widths)
        }
        HStack(spacing: 16) {
            slider("Head share", \.head, draft.headRange)
            slider("Leg share", \.legs, draft.legRange)
        }
        Divider()
        heading("Limb proportions")
        slider("Upper arm length", \.controls.upperArm, 0.8...1.2)
        slider("Forearm length", \.controls.forearm, 0.8...1.2)
        slider("Knee height", \.controls.knee, 0.42...0.58)
            .help("Fraction of the distance from ankle to hip. The feet stay planted.")
        HStack {
            stat("Arm", String(format: "%.1f cm", session.arm * 100))
            Divider()
            stat("Leg", String(format: "%.1f cm", session.leg * 100))
        }
        Button("Reset limbs") {
            var copy = draft
            copy.controls.upperArm = 1; copy.controls.forearm = 1; copy.controls.knee = 0.5
            session.edit(copy)
        }.accessibilityIdentifier("studio.resetLimbs")
        Divider()
        heading("Torso")
        HStack(spacing: 16) {
            slider("Shoulders", \.fittings.shoulders, -1...1)
            slider("Chest", \.fittings.chest, -1...1)
        }
        HStack(spacing: 16) {
            slider("Waist", \.fittings.waist, -1...1)
            slider("Hips", \.fittings.hips, -1...1)
        }
        slider("Muscle definition", \.tone)
    }

    @ViewBuilder private var hands: some View {
        HStack {
            ForEach([true, false], id: \.self) { side in
                Button {
                    session.leftHand = side
                    session.refresh()
                } label: {
                    Text(side ? "Left hand" : "Right hand").frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(left == side ? accent.opacity(0.18) : .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(left == side ? accent : .white)
                }.buttonStyle(.plain).accessibilityIdentifier(side ? "studio.left" : "studio.right")
            }
        }
        let pose: WritableKeyPath<StudioCharacter, HandPose.Ready?> = left ? \.fittings.leftHand : \.fittings.rightHand
        let fingers: WritableKeyPath<StudioCharacter, StudioCharacter.Fingers> = left ? \.controls.left : \.controls.right
        poseMode
        tabs(["Gesture", "Fingers", "Shape"], $handPage, "handPage")
        if handPage == "Shape" {
            handShape
        } else {
            handControls(pose, fingers)
        }
    }

    @ViewBuilder private func handControls(_ pose: WritableKeyPath<StudioCharacter, HandPose.Ready?>,
                                           _ fingers: WritableKeyPath<StudioCharacter, StudioCharacter.Fingers>) -> some View {
        handPose("Gesture", pose)
        if handPage == "Gesture" || draft[keyPath: pose] == nil {
            HStack {
                ForEach([HandPose.Ready.relaxed, .fist, .point, .open], id: \.self) { choice in
                    Button(choice.title) { session.field(pose).wrappedValue = choice }
                        .accessibilityIdentifier("studio.gesture.\(choice.rawValue)")
                }
            }
        }
        if handPage == "Fingers", let choice = draft[keyPath: pose] {
            fingerControls(session.field(fingers), choice)
        } else {
            Group {
                slider("Finger curl", fingers.appending(path: \.curl), -1...1)
                slider("Spread", fingers.appending(path: \.spread), -1...1)
                slider("Thumb", fingers.appending(path: \.thumb), -1...1)
            }.disabled(draft[keyPath: pose] == nil)
            let edited = HandModel.Finger.allCases.filter { draft[keyPath: fingers].customized($0) }
            if !edited.isEmpty {
                Text("Edited fingers · " + edited.map(\.bone).joined(separator: ", ")).font(.callout).foregroundStyle(accent)
            }
        }
        HStack {
            Button(left ? "Copy to right" : "Copy to left") {
                var copy = draft
                if left {
                    copy.fittings.rightHand = copy.fittings.leftHand
                    copy.controls.right = copy.controls.left
                } else {
                    copy.fittings.leftHand = copy.fittings.rightHand
                    copy.controls.left = copy.controls.right
                }
                session.edit(copy)
            }.disabled(draft[keyPath: pose] == nil)
            Button("Reset hand") {
                var copy = draft
                copy[keyPath: pose] = nil
                copy[keyPath: fingers] = .init()
                session.edit(copy)
            }.accessibilityIdentifier("studio.resetHand")
        }
        Text(handPage == "Fingers" && draft[keyPath: pose] != nil
             ? "Edited angles stay fixed when the gesture changes. Reset the finger to follow the gesture again."
             : "Choose a gesture to adjust the fingers. From clip follows the motion on this side.")
            .font(.callout).foregroundStyle(.secondary)
    }

    @ViewBuilder private func fingerControls(_ settings: Binding<StudioCharacter.Fingers>, _ choice: HandPose.Ready) -> some View {
        let selected = digit
        HStack(spacing: 2) {
            ForEach(HandModel.Finger.allCases, id: \.self) { finger in
                Button { digit = finger } label: {
                    VStack(spacing: 4) {
                        Text(finger.bone).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        Capsule().fill(settings.wrappedValue.customized(finger) ? accent : .white.opacity(0.12)).frame(height: 2)
                    }.frame(maxWidth: .infinity).padding(.top, 7)
                        .background(selected == finger ? accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(selected == finger ? accent : .white)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.digit.\(finger.bone)")
            }
        }
        HStack {
            heading((left ? "Left " : "Right ") + selected.bone)
            Spacer()
            Button("Reset finger") { settings.wrappedValue.reset(selected) }
                .disabled(!settings.wrappedValue.customized(selected)).accessibilityIdentifier("studio.resetDigit")
        }
        let labels = selected == .thumb ? ["Opposition", "Across palm", "Middle bend", "Tip bend"]
                                        : ["Knuckle bend", "Middle bend", "Tip bend", "Side angle"]
        ForEach(0..<4, id: \.self) { i in
            let base = settings.wrappedValue.defaults(selected, pose: choice)[i]
            let binding = Binding<Double>(get: { settings.wrappedValue[selected, axis: i] ?? base }, set: { angle in
                settings.wrappedValue[selected, axis: i] = abs(angle - base) < 0.00001 ? nil : angle
            })
            row(labels[i], binding, StudioCharacter.Fingers.limits(selected, axis: i), degrees: true)
        }
    }

    @ViewBuilder private var handShape: some View {
        heading("Shape · both hands")
        slider("Hand size", \.hand.size, 0.6...1.6)
        slider("Finger length", \.hand.fingerLength, 0.7...1.4)
        slider("Finger width", \.hand.fingerThickness, 0.7...1.4)
        slider("Knuckles", \.hand.knuckles, 0...2)
        slider("Nail length", \.hand.nails, 0...3)
    }

    private var poseMode: some View {
        HStack(spacing: 5) {
            ForEach([false, true], id: \.self) { playingClip in
                Button {
                    session.showClip(playingClip)
                } label: {
                    let selected = playingClip == session.animated
                    Text(playingClip ? "Clip · \(draft.motion.title)" : "Standing pose")
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(selected ? accent.opacity(0.16) : .white.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(selected ? accent : .white)
                }.buttonStyle(.plain).accessibilityIdentifier(playingClip ? "studio.clip" : "studio.standing")
            }
        }
    }

    @ViewBuilder private var posture: some View {
        tabs(["Arms", "Spine", "Legs"], $jointPage, "joints")
        if jointPage == "Arms" {
            heading("Left arm")
            angle("Left arm lift", \.stance.leftArm, 0...140)
            angle("Left forearm angle", \.stance.leftForearm, -75...175)
            angle("Left wrist bend", \.stance.joints.left.wristBend, -55...55)
            angle("Left wrist roll", \.stance.joints.left.wristRoll, -85...85)
            heading("Right arm")
            angle("Right arm lift", \.stance.rightArm, 0...140)
            angle("Right forearm angle", \.stance.rightForearm, -75...175)
            angle("Right wrist bend", \.stance.joints.right.wristBend, -55...55)
            angle("Right wrist roll", \.stance.joints.right.wristRoll, -85...85)
            Button("Mirror left arm") {
                var copy = draft
                copy.stance.rightArm = copy.stance.leftArm
                copy.stance.rightForearm = copy.stance.leftForearm
                copy.stance.joints.right.wristBend = copy.stance.joints.left.wristBend
                copy.stance.joints.right.wristRoll = copy.stance.joints.left.wristRoll
                session.edit(copy)
            }
        } else if jointPage == "Spine" {
            heading("Head")
            angle("Head turn", \.stance.joints.headTurn, -65...65)
            angle("Head nod", \.stance.joints.headNod, -30...35)
            angle("Head tilt", \.stance.tilt, -18...18)
            heading("Torso")
            angle("Chest turn", \.stance.joints.chestTurn, -38...38)
            angle("Forward lean", \.stance.joints.lean, -18...28)
        } else {
            slider("Foot spacing", \.stance.stance, 0.10...0.36)
            heading("Left leg")
            legControls("Left", \.stance.joints.left)
            heading("Right leg")
            legControls("Right", \.stance.joints.right)
            Text("Step and lift use leg lengths. Raising a foot bends that knee.").font(.callout).foregroundStyle(.secondary)
        }
        Button("Reset pose") { session.field(\.posture).wrappedValue = nil }
            .disabled(draft.posture == nil).accessibilityIdentifier("studio.resetPose")
        Text("A custom pose adds a separate Picture Pose clip to the scene and GLB.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func angle(_ label: String, _ path: WritableKeyPath<StudioCharacter, Double>, _ range: ClosedRange<Double>) -> some View {
        row(label, session.field(path), range, degrees: true)
    }

    @ViewBuilder private func legControls(_ side: String, _ path: WritableKeyPath<StudioCharacter, PicturePose.Articulation.Side>) -> some View {
        HStack(spacing: 16) {
            slider("\(side) step", path.appending(path: \.step), -0.35...0.45)
            slider("\(side) lift", path.appending(path: \.lift), 0...0.4)
        }
        angle("\(side) ankle pitch", path.appending(path: \.pitch), -22...38)
        angle("\(side) foot turn", path.appending(path: \.toeOut), -20...35)
    }

    private func setting(_ key: FaceShape.Setting) -> Binding<Double> {
        Binding(get: { draft.face[key] }, set: { value in
            var face = draft.face
            face[key] = value
            session.field(\.face).wrappedValue = face
        })
    }

    @ViewBuilder private var facial: some View {
        StudioFaceMap(face: session.field(\.face), editing: session.editing)
        let groups = FaceShape.groups.filter { draft.face.style == .anime || $0.title != "Brows" }
        Picker("Features", selection: $group) {
            ForEach(groups, id: \.title) { item in Text(item.title).tag(item.title) }
        }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
        let settings = groups.first(where: { $0.title == group })?.settings ?? groups[0].settings
        ForEach(settings.filter { draft.face.supportedSettings.contains($0) }) { key in
            row(key.title, setting(key), -1...1).help(key.help)
        }
    }

    @ViewBuilder private var expression: some View {
        heading("Mouth")
        pair("Smile", .smile)
        slider("Open jaw", \.jaw)
        heading("Eyes")
        pair("Blink", .eyelid)
        slider("Brows", \.brows, -1...1)
        if draft.face.style == .anime {
            pair("Squint", .squint)
            slider("Gaze left / right", \.gaze, -1...1)
            slider("Gaze down / up", \.fittings.lookUp, -1...1)
        }
        Toggle("Fitted teeth", isOn: session.field(\.teeth))
        Toggle("Blink during motion", isOn: session.field(\.autoBlink))
        Button("Neutral expression") {
            var copy = draft
            copy.smile = 0; copy.brows = 0; copy.blink = 0; copy.jaw = 0; copy.gaze = 0
            copy.fittings.asymmetricSmile = 0; copy.fittings.wink = 0; copy.fittings.lookUp = 0
            copy.fittings.squint = 0; copy.controls.squintSide = 0
            session.edit(copy)
        }
    }

    private func pair(_ title: String, _ pair: StudioCharacter.Pair) -> some View {
        HStack(spacing: 13) {
            slider("\(title) L", \.[pair, left: true])
            slider("\(title) R", \.[pair, left: false])
        }
    }

    private func tint(_ title: String, _ path: WritableKeyPath<StudioCharacter, SIMD3<Double>>) -> some View {
        ColorPicker(title, selection: Binding(get: {
            let c = draft[keyPath: path]
            return Color(.sRGBLinear, red: c.x, green: c.y, blue: c.z)
        }, set: { color in
            let c = color.resolve(in: EnvironmentValues())
            let rgb = SIMD3(Double(c.linearRed), Double(c.linearGreen), Double(c.linearBlue))
            session.field(path).wrappedValue = simd_clamp(rgb, .zero, .one)
        }), supportsOpacity: false)
    }

    @ViewBuilder private var surfaces: some View {
        heading("Complexion")
        tint("Skin", \.skin)
        slider("Roughness", \.roughness)
        slider("Subsurface scattering", \.scatter)
        Divider()
        heading("Eyes")
        tint("Iris color", \.eyes)
        if draft.face.style == .anime {
            row("Iris size", setting(.iris), -1...1)
            row("Catchlights", setting(.highlight), -1...1)
        }
    }

    @ViewBuilder private var grooming: some View {
        Toggle("Fitted hair", isOn: session.field(\.wearsHair))
        tint("Hair color", \.hair)
        if draft.wearsHair {
            Picker("Style", selection: session.field(\.layers)) {
                Text("Sculpted").tag(LayeredCut?.none)
                ForEach(LayeredCut.allCases) { cut in Text(cut.title).tag(Optional(cut)) }
            }
            if draft.layers != nil {
                slider("Fringe over eyes", \.fringe)
                slider("Highlight position", \.fittings.tones.shineHeight)
                slider("Shine", \.fittings.tones.shineStrength)
                slider("Root shade", \.fittings.tones.darkness)
                slider("Swing", \.swing)
                slider("Stiffness", \.stiffness)
                if let layer = session.hairLayers.first(where: { $0.name == layerName }) ?? session.hairLayers.first {
                    groom(layer)
                }
            } else {
                Picker("Cut", selection: session.field(\.cut)) {
                    ForEach(HairStyle.Cut.allCases) { cut in Text(cut.title).tag(cut) }
                }
                slider("Length", \.length, 0.3...3)
                slider("Volume", \.volume, 0.3...2.5)
                slider("Part", \.part, -1...1)
                slider("Curl", \.curl)
            }
        }
    }

    @ViewBuilder private func groom(_ layer: HairLayer) -> some View {
        let index = max(0, min(guide, layer.guides.count - 1))
        let original = draft.layers?.validationLayers.first { $0.name == layer.name } ?? layer
        let adjustment = session.field(\.[groom: layer.name])
        let tip = session.field(\.[groom: layer.name][tip: index])
        Divider()
        heading("Groom by layer")
        Picker("Layer", selection: Binding(get: { layer.name }, set: { layerName = $0; guide = 0 })) {
            ForEach(session.hairLayers, id: \.name) { item in Text(item.name).tag(item.name) }
        }
        if !layer.guides.isEmpty {
            Stepper("Guide \(index + 1) of \(layer.guides.count)",
                    value: Binding(get: { index }, set: { guide = $0 }), in: 0...(layer.guides.count - 1))
                .disabled(layer.guides.count == 1)
            StudioTipPad(tip: tip, editing: session.editing)
                .id("\(layer.name)-\(index)")
            row("Tip depth", tip.z, -0.5...0.5)
            HStack {
                Button("Reset guide") { tip.wrappedValue = .zero }.disabled(tip.wrappedValue == .zero)
                Button("Reset layer") { adjustment.wrappedValue = .init() }.disabled(adjustment.wrappedValue == .init())
            }
        }
        ForEach(HairLayerSetting.all.filter { $0.kinds.contains(layer.kind) }) { setting in
            let value = Binding<Double>(get: {
                adjustment.wrappedValue.numbers[setting.key] ?? setting.get(original)
            }, set: { newValue in
                var copy = draft
                let number = setting.isWhole ? newValue.rounded() : newValue
                copy[groom: layer.name].numbers[setting.key] = number == setting.get(original) ? nil : number
                do {
                    try copy.validate()
                    adjustment.wrappedValue = copy[groom: layer.name]
                } catch { session.notice = error.localizedDescription }
            })
            row(setting.title, value, setting.range).help(setting.words)
        }
    }

    @ViewBuilder private var clearance: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                heading("Motion fit")
                Spacer()
                Text(draft.motion.title).foregroundStyle(accent)
            }
            if session.checkingFit {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking clearance…")
                    Spacer()
                    Button("Cancel") { session.clearFit() }
                }
            } else if let review = session.fitReview {
                let fit = review.current
                let option = review.proposal
                Text("\(fit.frames) poses · \(fit.samples) fabric samples").font(.callout).foregroundStyle(.secondary)
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 7) {
                    GridRow {
                        Text("Ease").gridColumnAlignment(.leading)
                        Text(String(format: "%.2f", fit.ease))
                        if let option { Text(String(format: "%.2f", option.ease)).foregroundStyle(accent) }
                    }.fontWeight(.semibold)
                    GridRow {
                        Text("Under 5 mm")
                        Text("\(fit.tight)")
                        if let option { Text("\(option.tight)").foregroundStyle(accent) }
                    }
                    GridRow {
                        Text("Inside body")
                        Text("\(fit.inside)")
                        if let option { Text("\(option.inside)").foregroundStyle(accent) }
                    }
                    GridRow {
                        Text("Min. gap")
                        Text(String(format: "%.1f mm", fit.minimum))
                        if let option { Text(String(format: "%.1f mm", option.minimum)).foregroundStyle(accent) }
                    }
                    GridRow {
                        Text("Trim inside")
                        Text("\(fit.trimInside)")
                        if let option { Text("\(option.trimInside)").foregroundStyle(accent) }
                    }
                }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                let whereWorst = fit.worstIsPose ? "standing pose" : "frame \(fit.worstFrame)"
                Button("Inspect lowest gap · " + whereWorst) { session.inspectFit() }
                    .accessibilityIdentifier("studio.inspectFit")
                if let option {
                    Button("Apply ease " + String(format: "%.2f", option.ease)) { session.applyFit() }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("studio.applyFit")
                } else {
                    Text(fit.tight == 0 ? "All sampled fabric cleared 5 mm." : "No better fit in \(review.trials) settings.")
                }
                Text("Negative gaps flag possible clipping against the full body, including covered areas.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Compare sleeve and torso clearance across the clip and any standing pose.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Check clearance", systemImage: "ruler") { session.measureFit() }
                    .accessibilityIdentifier("studio.measureFit")
            }
        }.padding(12).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var outfit: some View {
        heading("Fitted layers")
        HStack(spacing: 4) {
            ForEach(StudioCharacter.Fittings.Outerwear.allCases, id: \.self) { layer in
                Button {
                    session.field(\.fittings.outerwear).wrappedValue = layer
                } label: {
                    Text(layer.rawValue.capitalized).frame(maxWidth: .infinity).padding(.vertical, 7)
                        .background(draft.fittings.outerwear == layer ? accent.opacity(0.18) : .white.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(draft.fittings.outerwear == layer ? accent : .white)
                }.buttonStyle(.plain).accessibilityIdentifier("studio.outerwear.\(layer.rawValue)")
            }
        }
        if draft.fittings.outerwear != .none {
            slider("Ease", \.fittings.ease)
            slider("Sleeves", \.fittings.sleeves)
            clearance
        }
        Toggle("Boots", isOn: session.field(\.fittings.boots))
        Toggle("Gloves", isOn: session.field(\.fittings.gloves))
        if draft.fittings.outerwear != .none || draft.fittings.boots || draft.fittings.gloves { tint("Trim", \.fittings.trim) }
        Divider()
        heading("Base clothing")
        Picker("Style", selection: session.field(\.outfit)) {
            ForEach(StudioCharacter.Outfit.allCases, id: \.self) { style in
                Text(style.rawValue.capitalized).tag(style)
            }
        }
        tint("Top", \.top)
        tint("Bottom", \.bottom)
        tint("Footwear", \.shoes)
        if draft.outfit == .pleated {
            heading("Pleated skirt")
            slider("Length", \.hem)
            slider("Flare", \.flare)
            slider("Drape", \.drape)
            Text("The fabric settles during fitting and follows the leg bones in motion.")
                .font(.callout).foregroundStyle(.secondary)
        } else if draft.outfit == .layered {
            heading("Layered skirt")
            Stepper("Tiers   \(draft.skirt.count)", value: session.field(\.skirt.count), in: 1...8)
            Picker("Edge", selection: session.field(\.skirt.edge)) {
                ForEach(Ruffle.Edge.allCases) { edge in Text(edge.title).tag(edge) }
            }
            tint("Edging", \.skirt.trim)
            slider("Length", \.skirt.length, 0.3...2)
            slider("Fullness", \.skirt.fullness, 1.1...4)
            slider("Flare", \.skirt.flare)
            slider("Gathers", \.skirt.gathers)
            slider("Swing", \.skirt.swing)
            if draft.skirt.swing > 0 { slider("Stiffness", \.skirt.stiffness) }
        }
    }

    @ViewBuilder private var motion: some View {
        Picker("Clip", selection: session.field(\.motion)) {
            ForEach(StudioCharacter.motions) { move in Text(move.title).tag(move) }
        }
        HStack {
            ForEach([HumanMove.idle, .wave, .point, .walk]) { move in
                Button(move.title) { session.field(\.motion).wrappedValue = move }
                    .accessibilityIdentifier("studio.motion.\(move.rawValue)")
            }
        }
        Picker("Style", selection: session.field(\.controls.style)) {
            ForEach(HumanMove.Style.allCases) { style in Text(style.title).tag(style) }
        }.pickerStyle(.segmented)
        slider("Speed", \.speed, 0.5...1.5)
        HStack {
            Button(session.playing ? "Pause" : "Play", systemImage: session.playing ? "pause.fill" : "play.fill") {
                session.playing.toggle()
                session.refresh()
            }.accessibilityIdentifier("studio.playback")
            Slider(value: Binding(get: { Double(session.step) }, set: {
                session.playing = false; session.step = Int($0); session.refresh()
            }), in: 0...24, step: 1).accessibilityLabel("Sample pose").accessibilityIdentifier("studio.scrub")
        }
        stat("Frame", "\(session.step * session.frameCount / 24) / \(session.frameCount)")
        Divider()
        heading("Hand poses")
        handPose("Left", \.fittings.leftHand)
        handPose("Right", \.fittings.rightHand)
        Divider()
        heading("Rest measurements")
        stat("Shoulder to wrist", String(format: "%.1f cm", session.arm * 100))
        stat("Hip to ankle", String(format: "%.1f cm", session.leg * 100))
        Text("The selected motion and idle are included in the scene and GLB. Preview uses 24 intervals per clip.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private func handPose(_ side: String, _ key: WritableKeyPath<StudioCharacter, HandPose.Ready?>) -> some View {
        Picker(side, selection: session.field(key)) {
            Text("From clip").tag(HandPose.Ready?.none)
            ForEach(HandPose.Ready.allCases.filter { $0 != .hip }, id: \.self) { pose in
                Text(pose.title).tag(Optional(pose))
            }
        }
    }
}

private struct StudioTipPad: View {
    @Binding var tip: SIMD3<Double>
    let editing: (Bool) -> Void
    @GestureState private var dragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Drag to position the tip").foregroundStyle(.secondary)
            GeometryReader { box in
                let w = box.size.width, h = box.size.height
                let x = 9 + CGFloat(tip.x + 0.5) * (w - 18)
                let y = 9 + CGFloat(0.5 - tip.y) * (h - 18)
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.23))
                    Path { path in
                        path.move(to: CGPoint(x: w / 2, y: 0))
                        path.addLine(to: CGPoint(x: w / 2, y: h))
                        path.move(to: CGPoint(x: 0, y: h / 2))
                        path.addLine(to: CGPoint(x: w, y: h / 2))
                    }.stroke(.white.opacity(0.20), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    Circle().fill(.tint).frame(width: 13, height: 13).position(x: x, y: y)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).updating($dragging) { _, active, _ in active = true }.onChanged { drag in
                    guard w > 18, h > 18 else { return }
                    editing(true)
                    let dx = Double((drag.location.x - 9) / (w - 18)) - 0.5
                    let dy = 0.5 - Double((drag.location.y - 9) / (h - 18))
                    tip = [min(0.5, max(-0.5, dx)), min(0.5, max(-0.5, dy)), tip.z]
                }.onEnded { _ in editing(false) })
                .onChange(of: dragging) { if !dragging { editing(false) } }
            }.frame(height: 116)
            .accessibilityLabel("Guide tip offset")
            .accessibilityRepresentation {
                Slider(value: $tip.x, in: -0.5...0.5) { Text("Tip sideways") }
                Slider(value: $tip.y, in: -0.5...0.5) { Text("Tip height") }
            }
        }.font(.callout)
    }
}
