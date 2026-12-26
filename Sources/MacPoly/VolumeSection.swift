import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// Smoke, fire or fog of the selected object: what it is, its bake, where it comes from and how it looks.
struct VolumeSection: View {
    let editor: DocumentEditorState
    let id: ObjectID
    let volume: SceneVolume
    var showsMore = false

    private var isLocked: Bool { editor.snapshot.effectiveLocked(objectID: id) }

    var body: some View {
        StudioSection(volume.kind.title, systemImage: volume.kind.symbol, open: true, identifier: "macpoly.inspector.volume") {
            if isLocked { StudioHint("This object is locked. Unlock it in the scene panel to change it.") }
            HStack(spacing: 6) {
                ForEach(SceneVolume.Kind.allCases, id: \.self) { kind in
                    VolumeKindButton(kind: kind, isChosen: kind == volume.kind) {
                        editor.editVolume(id) { $0 = $0.changed(to: kind) }
                    }
                }
            }
            .disabled(isLocked)
            if volume.needsBake {
                VolumeBakeCard(editor: editor, id: id, volume: volume)
                Group {
                    VolumeSourceControls(editor: editor, id: id, volume: volume, list: .emitters)
                    VolumeSourceControls(editor: editor, id: id, volume: volume, list: .obstacles)
                }
                .disabled(isLocked)
            }
            Group {
                Divider()
                look
                if let fog = volume.fog { FogControls(fog: fog, unit: editor.snapshot.displayUnit) { change in editor.editVolume(id) { change(&$0.fog!) } } }
                lights
                Divider()
                box
                if let settings = volume.simulation {
                    Divider()
                    GasControls(editor: editor, volume: volume, settings: settings, showsMore: showsMore) { change in
                        editor.editVolume(id) { change(&$0.simulation!) }
                    }
                }
            }
            .disabled(isLocked)
        }
        // Another object starts with fresh fields, so half-typed text never lands on the wrong one.
        .id(id)
    }

    // MARK: - Look

    @ViewBuilder private var look: some View {
        VStack(alignment: .leading, spacing: 3) {
            StudioCaption("Look")
            if volume.needsBake { StudioHint("Changes show at once and need no new bake.") }
        }
        row(.init(name: "Density", range: 0...1_000), \.look.density, "density", slider: 0...(volume.fog?.isShaped == true ? 60 : volume.kind == .fog ? 1 : 20))
            .help(volume.kind == .fog ? "How quickly things disappear in the fog. 0.1 hides what is about 30 metres away." : "How thick it looks. More hides what is behind it.")
        PhysicsLabeled(title: "Color") {
            ColorPicker("Color", selection: Binding(get: { Color(linear: volume.look.color) }, set: { color in
                let rgb = color.linearRGB
                editor.editVolume(id) { $0.look.color = simd_clamp(rgb, .zero, .one) }
            }), supportsOpacity: false)
            .labelsHidden()
            .accessibilityIdentifier("macpoly.volume.color")
        }
        .help("The color it has in white light. Dark colors make sooty smoke.")
        if volume.kind == .fire {
            row(.init(name: "Glow", range: 0...10_000), \.look.glow, "glow", slider: 0...60).help("How bright the flames are. 0 is dark.")
            row(.init(name: "Flame heat", unit: "K", range: 500...20_000), \.look.temperature, "temperature", title: "Flame Color", slider: 1_000...6_000)
                .help("The heat that gives the flames their color. 1,500 K is a red ember, 1,900 K a candle and 6,000 K nearly white.")
            row(.init(name: "Flame detail", range: 0...1), \.look.flameDetail, "flameDetail", title: "Flame Detail", slider: 0...1)
                .help("Fine tongues of flame, added when the fire is drawn. They are not part of the simulation. At 0 you see only the simulation.")
            PhysicsToggle(title: "Lights Its Surroundings", value: volume.look.firelight > 0,
                          help: "The flames light the ground and the objects around them, and flicker with the fire. This light casts no shadows in the quick views. Realistic rendering always follows the light of the flames, with shadows.",
                          identifier: "macpoly.volume.lightsSurroundings") { on in
                editor.editVolume(id) { $0.look.firelight = on ? 1 : 0 }
            }
            if volume.look.firelight > 0 {
                row(.init(name: "Firelight", range: 0...3), \.look.firelight, "firelight")
                    .help("How strongly the flames light what is around them. At 1 it is as bright as the flames look. Glow changes it, too.")
            }
            StudioHint("Added when drawing, not part of the simulation. 0 shows only the simulation.")
        }
        row(.init(name: "Light direction", range: -0.95...0.95), \.look.anisotropy, "anisotropy", title: "Light Through", slider: -0.95...0.95)
            .help("Above 0 it shines when the light is behind it. Below 0 it shines when the light is behind you.")
    }

    /// Which lights draw shafts in the quick views.
    @ViewBuilder private var lights: some View {
        let kinds = editor.snapshot.objects.values.compactMap(\.kind.lightData).filter { $0.intensity > 0 }
        let hasSun = kinds.contains { if case .directional = $0.kind { $0.castsShadows } else { false } }
        // Other fires count as lights, too. This one lights its surroundings, but not its own smoke.
        let hasFire = editor.snapshot.objects.contains { $0.key != id && $0.value.volume.map { $0.kind == .fire && $0.look.glow > 0 && $0.look.firelight > 0 } == true }
        if !kinds.isEmpty || hasFire {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "light.beacon.max").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 18)
                StudioHint(hasSun ? "The sun draws light shafts. Other lights brighten the \(name) without shafts. Realistic rendering draws shafts for every light."
                           : "These lights brighten the \(name) without shafts. For light shafts, add a Sun that casts shadows, or use Realistic rendering.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("macpoly.volume.lights")
        }
    }

    private var name: String { volume.kind.title.lowercased() }

    // MARK: - Box

    @ViewBuilder private var box: some View {
        let unit = editor.snapshot.displayUnit
        PhysicsVectorRow(title: "Box Size", quantity: .length("Box size", in: unit, range: SceneVolume.sizeRange),
                         values: (0..<3).map { volume.size[$0] }, identifier: "macpoly.volume.size") { axis, value in
            editor.setVolumeSize(id, axis: axis, to: value)
        }
        StudioHint("Or drag the dots on the sides of the box.")
    }

    private func row(_ quantity: PhysicsQuantity, _ path: WritableKeyPath<SceneVolume, Double>, _ name: String,
                     title: String? = nil, slider: ClosedRange<Double>? = nil) -> PhysicsRow {
        PhysicsRow(quantity: quantity, value: volume[keyPath: path], title: title, slider: slider, identifier: "macpoly.volume.\(name)") { value in
            editor.editVolume(id) { $0[keyPath: path] = value }
        }
    }
}

private struct VolumeKindButton: View {
    @Environment(\.studioColors) private var colors
    let kind: SceneVolume.Kind
    let isChosen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: kind.symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(kind.title).font(.system(size: 11, weight: isChosen ? .semibold : .medium))
            }
            .foregroundStyle(isChosen ? colors.onAccent : Color.primary.opacity(0.85))
            .frame(maxWidth: .infinity).frame(height: 48)
            .background(isChosen ? colors.accent : Color.primary.opacity(hovering ? 0.11 : 0.055), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(kind.line)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("macpoly.volume.kind.\(kind.rawValue)")
    }
}

// MARK: - Bake

extension VolumeBakeState {
    func tint(_ colors: StudioColors) -> Color {
        switch self {
        case .neverBaked, .running: colors.accent
        case .current: .green
        case .outOfDate: .orange
        case .failed: .red
        }
    }
}

/// How the bake is doing, what it will take, and what to do about it.
struct VolumeBakeCard: View {
    let editor: DocumentEditorState
    let id: ObjectID
    let volume: SceneVolume
    @Environment(\.studioColors) private var colors

    var body: some View {
        let state = editor.volumes.state(of: id, in: editor.snapshot) ?? .neverBaked
        // Its own bake comes first. The bake of another volume only makes the person wait.
        let offer = editor.volumes.running == id ? nil : editor.volumes.offer(of: id, in: editor.snapshot)
        let notes = editor.volumes.notes(of: id)
        VStack(alignment: .leading, spacing: 8) {
            if let offer {
                self.offer(offer, state)
            } else {
                heading(state.symbol, state.tint(colors), state.title, state.detail(volume.kind)).accessibilityIdentifier("macpoly.volume.status")
                HStack(spacing: 8) { buttons(state) }
            }
            if case .running = state, let name = editor.volumes.starter.agentName {
                StudioHint(editor.volumes.isHeld ? "Finished. \(name) keeps it when you let it go on." : "Started by \(name)")
                    .accessibilityIdentifier("macpoly.volume.starter")
            }
            if let offer {
                StudioHint("\(offer.bake.cellText). Takes \(VolumeRun.Estimate.bytes(offer.bake.byteCount)) when you keep it.")
                    .accessibilityIdentifier("macpoly.volume.offer.size")
            } else {
                size(state)
                if editor.volumes.needsLargerBox(id, in: editor.snapshot) { largerBox }
                if editor.snapshot.volumeBakes[id] != nil {
                    Button { editor.beginVolumeMesh(id) } label: { Label("Make a Mesh…", systemImage: "cube.transparent").frame(maxWidth: .infinity) }
                        .disabled(editor.snapshot.isReadOnly || editor.snapshot.effectiveLocked(objectID: id) || editor.hasActivePreview || editor.volumes.isRunning)
                        .help("Turns the \(volume.kind.title.lowercased()) you see at this frame into a shape to model, print or export.")
                        .accessibilityIdentifier("macpoly.volume.mesh")
                }
            }
            ForEach(Array(notes.prefix(3).enumerated()), id: \.offset) { _, note in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: note.isWarning ? "exclamationmark.triangle" : "exclamationmark.circle.fill")
                        .font(.system(size: 11)).foregroundStyle(note.isWarning ? .orange : .red).frame(width: 18)
                    StudioHint(note.message)
                }
            }
            if notes.count > 3 { StudioHint("And \(notes.count - 3) more.") }
        }
        .controlSize(.small)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(state.isAlert && offer == nil ? state.tint(colors).opacity(0.13) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .task(id: editor.snapshot.revision) { editor.volumes.refresh(from: editor) }
    }

    private func heading(_ symbol: String, _ tint: Color, _ title: String, _ line: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                StudioHint(line)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The gas reaches the sides of its box and fades out there.
    @ViewBuilder private var largerBox: some View {
        let isLocked = editor.snapshot.isReadOnly || editor.snapshot.effectiveLocked(objectID: id)
        Divider()
        heading("arrow.up.left.and.arrow.down.right", .secondary, "Want more room for the \(volume.kind.title.lowercased())?",
                "It fades out at the sides of its box. A larger one needs a new bake.")
            .accessibilityIdentifier("macpoly.volume.edge")
        Button("Make Box Larger") { editor.volumes.makeBoxLarger(id, in: editor) }
            .disabled(isLocked || editor.volumes.isRunning)
            .help("Gives it a quarter more room where it can leave the box. Then press Update to bake it again.")
            .accessibilityIdentifier("macpoly.volume.edge.larger")
    }

    @ViewBuilder private func offer(_ offer: VolumeController.Offer, _ state: VolumeBakeState) -> some View {
        let text = VolumeOfferText(offer, of: id, in: editor.snapshot)
        heading("checkmark.circle.fill", offer.isOutOfDate ? .orange : .green, text.title, text.line)
            .accessibilityIdentifier("macpoly.volume.offer")
        // Why it could not be kept just now.
        if case .failed(let failure) = state {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11)).foregroundStyle(.red).frame(width: 18)
                StudioHint(failure.message)
            }
        }
        HStack(spacing: 8) {
            Button("Use It") { editor.volumes.useOffer(of: id, in: editor) }
                .buttonStyle(.studioPrimary)
                .disabled(editor.volumes.isRunning || editor.snapshot.isReadOnly || editor.snapshot.effectiveLocked(objectID: id))
                .help("Keeps the baked frames. One Undo takes them out again.")
                .accessibilityIdentifier("macpoly.volume.offer.use")
            Button("Discard") { editor.volumes.discardOffer(of: id) }
                .help("Throws the baked frames away and changes nothing")
                .accessibilityIdentifier("macpoly.volume.offer.discard")
        }
    }

    @ViewBuilder private func buttons(_ state: VolumeBakeState) -> some View {
        let isReadOnly = editor.snapshot.isReadOnly, isLocked = isReadOnly || editor.snapshot.effectiveLocked(objectID: id)
        if case .running(let progress) = state {
            ProgressView(value: progress).frame(minWidth: 80).accessibilityLabel("Baking \(volume.kind.title.lowercased())")
                .accessibilityIdentifier("macpoly.volume.progress")
            Text("\(Int((progress * 100).rounded()))%").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
            Button("Cancel") { editor.volumes.cancel() }
                .help("Stops and changes nothing")
                .accessibilityIdentifier("macpoly.volume.cancel")
        } else {
            let other = editor.volumes.running.flatMap { editor.snapshot.objects[$0]?.name }
            if let title = state.bakeTitle {
                Button { editor.volumes.bake(id, in: editor) } label: { Label(title, systemImage: title == "Bake" ? "play.fill" : "arrow.clockwise") }
                    .buttonStyle(.studioPrimary)
                    .disabled(isLocked || editor.volumes.isRunning)
                    .help(isReadOnly ? "This project is read-only. Save an editable copy first." : other.map { "Wait until ‘\($0)’ is baked, or cancel it" } ?? "Works out every frame and plays it. One Undo takes it out again.")
                    .accessibilityIdentifier("macpoly.volume.bake")
            } else {
                Button { editor.snapshot.volumeBakes[id].map { editor.playVolume(from: $0.startFrame) } } label: { Label("Play", systemImage: "play.fill") }
                    .buttonStyle(.studioPrimary)
                    .help("Plays from the first baked frame")
                    .accessibilityIdentifier("macpoly.volume.play")
            }
            if editor.snapshot.volumeBakes[id] != nil {
                Button("Clear Bake") { editor.clearVolumeBake(id) }
                    .disabled(isLocked)
                    .help("Takes the baked frames out of the project. The settings stay.")
                    .accessibilityIdentifier("macpoly.volume.clear")
            }
            if let other { StudioHint("Baking ‘\(other)’…") }
        }
    }

    /// What is stored now, or what a bake would take.
    @ViewBuilder private func size(_ state: VolumeBakeState) -> some View {
        if state == .current, let bake = editor.snapshot.volumeBakes[id] {
            StudioHint("\(bake.cellText). Takes \(VolumeRun.Estimate.bytes(bake.byteCount)) in the project.")
                .accessibilityIdentifier("macpoly.volume.stored")
        } else if let estimate = VolumeRun.estimate(of: id, in: editor.snapshot) {
            VStack(alignment: .leading, spacing: 2) {
                Text(estimate.cellText).font(.system(size: 11.5).monospacedDigit())
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !estimate.surelyFits { Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.orange) }
                    StudioHint(estimate.sizeText)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("macpoly.volume.estimate")
        }
    }
}

// MARK: - Emitters and obstacles

private struct VolumeSourceControls: View {
    let editor: DocumentEditorState
    let id: ObjectID
    let volume: SceneVolume
    let list: VolumeSourceList
    @State private var opened: ObjectID?

    private var isEmitters: Bool { list == .emitters }
    private var key: String { isEmitters ? "emitters" : "obstacles" }
    private var isPicking: Bool { editor.volumeCanvas.picking.map { $0.volume == id && $0.list == list } ?? false }

    var body: some View {
        let ids = list.ids(in: volume)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                StudioCaption(isEmitters ? "Rises From" : "Flows Around")
                Spacer(minLength: 4)
                Button {
                    if isPicking { editor.volumeCanvas.stopPicking() } else { editor.volumeCanvas.startPicking(list, for: id) }
                    editor.onRequestViewportRedraw?()
                } label: { Label(isPicking ? "Stop" : "Pick", systemImage: "cursorarrow.rays") }
                    .help(isPicking ? "Stops picking" : "Then click a shape in the 3D view")
                    .accessibilityIdentifier("macpoly.volume.\(key).pick")
                Menu {
                    let choices = list.choices(for: volume, in: editor.snapshot)
                    if choices.isEmpty { Text("No other shapes in the scene") }
                    ForEach(choices) { object in
                        Button(object.name) { editor.editVolume(id) { $0 = list.adding(object.id, to: $0) } }
                    }
                } label: { Label("Add", systemImage: "plus") }
                    .fixedSize()
                    .disabled(ids.count >= SceneVolume.maximumSources)
                    .help(ids.count >= SceneVolume.maximumSources ? "A volume takes at most \(SceneVolume.maximumSources)" : "Choose a shape from a list")
                    .accessibilityIdentifier("macpoly.volume.\(key).add")
            }
            .controlSize(.small)
            if ids.isEmpty {
                StudioHint(isEmitters ? "Nothing yet. Pick the shape that gives off \(volume.kind.title.lowercased())." : "Nothing yet. Pick shapes that stand in the way, such as a wall.")
            }
            ForEach(ids, id: \.self) { source in
                VStack(alignment: .leading, spacing: 8) {
                    row(source)
                    if isEmitters, opened == source, let index = volume.simulation?.emitters.firstIndex(where: { $0.objectID == source }) { emitter(index) }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }

    private func change(_ edit: @escaping (inout GasSettings) -> Void) { editor.editVolume(id) { edit(&$0.simulation!) } }

    private func isOn(_ source: ObjectID) -> Bool {
        isEmitters ? volume.simulation?.emitters.first { $0.objectID == source }?.isEnabled ?? false
            : volume.simulation?.obstacles.first { $0.objectID == source }?.isEnabled ?? false
    }

    @ViewBuilder private func row(_ source: ObjectID) -> some View {
        let object = editor.snapshot.objects[source]
        let kept = isEmitters ? volume.simulation?.emitters.first { $0.objectID == source }?.name : volume.simulation?.obstacles.first { $0.objectID == source }?.name
        let name = object?.name ?? kept ?? "An object"
        HStack(spacing: 6) {
            Image(systemName: object == nil ? "questionmark.square.dashed" : isEmitters ? volume.kind.symbol : "shield.fill")
                .font(.system(size: 11)).foregroundStyle(object == nil ? .red : .secondary).frame(width: 16)
            if object != nil {
                Button { editor.selectForPhysics(source) } label: { Text(name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle) }
                    .buttonStyle(.plain).help("Selects ‘\(name)’")
            } else {
                Text("‘\(name)’ is missing").font(.system(size: 12, weight: .medium)).foregroundStyle(.red).lineLimit(1).truncationMode(.middle)
                    .help("It was deleted. Remove it from the list, or pick another shape.")
            }
            Spacer(minLength: 4)
            if isEmitters, object != nil {
                Button("Settings of \(name)", systemImage: "slider.horizontal.3") { opened = opened == source ? nil : source }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(opened == source ? .primary : .secondary)
                    .help("How much it gives off, and when")
                    .accessibilityIdentifier("macpoly.volume.emitter.settings")
            }
            if object != nil {
                Toggle("Use \(name)", isOn: Binding(get: { isOn(source) }, set: { on in
                    change { settings in
                        if isEmitters { for i in settings.emitters.indices where settings.emitters[i].objectID == source { settings.emitters[i].isEnabled = on } }
                        else { for i in settings.obstacles.indices where settings.obstacles[i].objectID == source { settings.obstacles[i].isEnabled = on } }
                    }
                }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            Button("Remove \(name)", systemImage: "minus.circle") { editor.editVolume(id) { $0 = list.removing(source, from: $0) } }
                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Takes it out of the list. The object stays in the scene.")
                .accessibilityIdentifier("macpoly.volume.\(key).remove")
        }
        .frame(minHeight: 20)
    }

    @ViewBuilder private func emitter(_ index: Int) -> some View {
        amount("Smoke", index, \.smoke, 0...1_000, slider: 0...3, "How much smoke it gives off every second")
        amount("Heat", index, \.heat, 0...1_000, slider: 0...3, "Hot gas rises. More heat rises faster.")
        if volume.kind == .fire { amount("Fuel", index, \.fuel, 0...1_000, slider: 0...20, "What burns. More fuel makes taller flames.") }
        amount("Push", index, \.speed, -100...100, unit: "m/s", "Blows away from the surface. Below 0 it sucks in.")
        PhysicsRow(quantity: .percent("Follows motion"), value: value(index)?.inheritsMotion, title: "Follows Motion", slider: 0...1,
                   identifier: "macpoly.volume.emitter.motion") { new in
            change { if $0.emitters.indices.contains(index) { $0.emitters[index].inheritsMotion = new } }
        }
            .help("How much of the shape's own movement the smoke takes along")
        frame("Starts at Frame", index, \.startFrame, volume.simulation?.startFrame ?? 0)
        frame("Stops at Frame", index, \.endFrame, volume.simulation?.endFrame ?? 0)
    }

    /// The list may be shorter by the time a field lets go of its text.
    private func value(_ index: Int) -> GasEmitter? { volume.simulation.flatMap { $0.emitters.indices.contains(index) ? $0.emitters[index] : nil } }

    private func amount(_ title: String, _ index: Int, _ path: WritableKeyPath<GasEmitter, Double>, _ range: ClosedRange<Double>, unit: String = "",
                        slider: ClosedRange<Double>? = nil, _ help: String) -> some View {
        PhysicsRow(quantity: .init(name: title, unit: unit, range: range), value: value(index)?[keyPath: path], slider: slider,
                   identifier: "macpoly.volume.emitter.\(title.lowercased())") { new in
            change { if $0.emitters.indices.contains(index) { $0.emitters[index][keyPath: path] = new } }
        }
        .help(help)
    }

    /// Off, the emitter runs from the first frame or to the last.
    @ViewBuilder private func frame(_ title: String, _ index: Int, _ path: WritableKeyPath<GasEmitter, Int?>, _ start: Int) -> some View {
        let current = value(index)?[keyPath: path]
        HStack(spacing: 8) {
            Toggle(title, isOn: Binding(get: { current != nil }, set: { on in
                change { if $0.emitters.indices.contains(index) { $0.emitters[index][keyPath: path] = on ? start : nil } }
            }))
            .toggleStyle(.checkbox).font(.system(size: 12))
            Spacer(minLength: 4)
            if let current {
                VolumeFrameField(title: title, value: current) { new in
                    change { if $0.emitters.indices.contains(index) { $0.emitters[index][keyPath: path] = new } }
                }
            }
        }
    }
}

private struct VolumeFrameField: View {
    let title: String
    let value: Int
    let set: @MainActor (Int) -> Void
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            PhysicsInput(quantity: .init(name: title, range: -1e6...1e6, isWhole: true), value: Double(value),
                         identifier: "macpoly.volume.\(title.lowercased().replacingOccurrences(of: " ", with: "."))", problem: $problem) { set(Int($0)) }
                .frame(width: PhysicsMetrics.fieldBesideSlider)
            if let problem { PhysicsProblemText(text: problem) }
        }
    }
}

// MARK: - Motion

/// How smoke and fire move. Any change here needs a new bake.
private struct GasControls: View {
    let editor: DocumentEditorState
    let volume: SceneVolume
    let settings: GasSettings
    let showsMore: Bool
    let change: (@escaping (inout GasSettings) -> Void) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            StudioCaption("Motion")
            StudioHint("Changes here need a new bake.")
        }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                ForEach(VolumeDetail.allCases, id: \.self) { detail in
                    PhysicsChip(title: detail.title, isChosen: volume.detail == detail) { change { $0.cells = detail.cells(for: volume.size) } }
                        .help(detail.line)
                        .accessibilityIdentifier("macpoly.volume.detail.\(detail.title.lowercased())")
                }
            }
            StudioHint(volume.detail?.line ?? "\(settings.cells) cells along the longest side.")
        }
        row("Rise", \.buoyancy, -1_000...1_000, unit: "m/s²", slider: 0...20, "How fast hot gas speeds up on its way up")
        row("Swirl", \.swirl, 0...10, slider: 0...2, "Keeps small whirls alive. 0 is smooth.")
        row("Turbulence", \.turbulence, 0...1_000, slider: 0...5, "Random pushes that break up straight columns")
        row("Fade", \.fade, 0...100, slider: 0...2, "How soon it disappears. 0 stays forever.")
        frames
        PhysicsMore(identifier: "macpoly.volume.more", isOpen: showsMore) {
            row("Cooling", \.cooling, 0...100, slider: 0...5, "How soon it loses its heat and stops rising")
            row("Weight", \.weight, -1_000...1_000, unit: "m/s²", "How strongly thick smoke sinks")
            if volume.kind == .fire { row("Burn", \.burn, 0...100, slider: 0...3, "How fast fuel burns. Slow burning makes taller flames.") }
            PhysicsRow(quantity: .init(name: "Cells", range: 8...Double(VolumeDetail.largestCells(for: volume.size)), isWhole: true),
                       value: Double(settings.cells), title: "Cells", identifier: "macpoly.volume.cells") { new in change { $0.cells = Int(new) } }
                .help("Cells along the longest side of the box")
            sides
            PhysicsRow(quantity: .init(name: "Variation", range: 0...Double(UInt32.max), isWhole: true), value: Double(settings.seed), title: "Variation",
                       identifier: "macpoly.volume.seed") { new in change { $0.seed = UInt32(new) } }
                .help("Another number gives other whirls")
        }
    }

    @ViewBuilder private var frames: some View {
        PhysicsRow(quantity: .init(name: "First frame", range: -1e6...Double(settings.endFrame), isWhole: true), value: Double(settings.startFrame),
                   title: "First Frame", identifier: "macpoly.volume.startFrame") { new in
            change { $0.startFrame = Int(new) }
        }
        PhysicsRow(quantity: .init(name: "Last frame", range: Double(settings.startFrame)...Double(settings.startFrame + SceneVolume.maximumFrames - 1), isWhole: true),
                   value: Double(settings.endFrame), title: "Last Frame", identifier: "macpoly.volume.endFrame") { new in
            change { $0.endFrame = Int(new) }
        }
    }

    private var sides: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Open Sides").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach([GasSettings.Side.left, .right, .top, .back, .front, .bottom], id: \.self) { side in
                    let isOpen = settings.openSides.contains(side)
                    PhysicsChip(title: side.title, isChosen: isOpen) { change { if isOpen { $0.openSides.remove(side) } else { $0.openSides.insert(side) } } }
                        .help(isOpen ? "It leaves through this side. Click to close it." : "It stops at this side. Click to open it.")
                }
            }
        }
    }

    private func row(_ title: String, _ path: WritableKeyPath<GasSettings, Double>, _ range: ClosedRange<Double>, unit: String = "",
                     slider: ClosedRange<Double>? = nil, _ help: String) -> some View {
        PhysicsRow(quantity: .init(name: title, unit: unit, range: range), value: settings[keyPath: path], slider: slider,
                   identifier: "macpoly.volume.\(title.lowercased())") { new in change { $0[keyPath: path] = new } }
            .help(help)
    }
}

private struct FogControls: View {
    let fog: FogShape
    let unit: LengthUnit
    let change: (@escaping (inout FogShape) -> Void) -> Void

    var body: some View {
        HStack(spacing: 4) {
            PhysicsChip(title: "Even", isChosen: fog.falloff == .uniform) { change { $0.falloff = .uniform } }
                .help("The same everywhere in the box").accessibilityIdentifier("macpoly.volume.fog.uniform")
            PhysicsChip(title: "Lies Low", isChosen: fog.falloff == .height) { change { $0.falloff = .height } }
                .help("Thick at the bottom and thinner higher up").accessibilityIdentifier("macpoly.volume.fog.height")
        }
        if fog.falloff == .height {
            PhysicsRow(quantity: .length("Fog height", in: unit, range: 0.001...1_000), value: fog.height, title: "Thins Out Over",
                       identifier: "macpoly.volume.fog.height.value") { new in change { $0.height = new } }
                .help("How far above the bottom of the box it has thinned to about a third")
        }
        if fog.isShaped {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                StudioHint("This fog has the shape of a mesh.")
                Spacer(minLength: 4)
                Button("Fill the Box") { change { $0.isShaped = false; $0.edge = 0.2 } }.controlSize(.small)
                    .help("Lets go of the shape, so the fog fills its whole box again.").accessibilityIdentifier("macpoly.volume.fog.unshape")
            }
        } else {
            percent("Soft Edges", fog.edge, "edge", "How far it fades in from the sides of the box") { $0.edge = $1 }
        }
        percent("Patches", fog.noise, "noise", "0% is even. More tears it into drifting patches.") { $0.noise = $1 }
        if fog.noise > 0 {
            PhysicsRow(quantity: .length("Patch size", in: unit, range: 0.01...1_000), value: fog.noiseSize, title: "Patch Size",
                       identifier: "macpoly.volume.fog.noiseSize") { new in change { $0.noiseSize = new } }
            PhysicsVectorRow(title: "Drift", quantity: .init(name: "Drift", unit: "m/s", range: -500...500), values: (0..<3).map { fog.drift[$0] },
                             identifier: "macpoly.volume.fog.drift") { axis, new in change { $0.drift[axis] = new } }
            PhysicsRow(quantity: .init(name: "Variation", range: 0...Double(UInt32.max), isWhole: true), value: Double(fog.seed), title: "Variation",
                       identifier: "macpoly.volume.fog.seed") { new in change { $0.seed = UInt32(new) } }
        }
    }

    private func percent(_ title: String, _ value: Double, _ name: String, _ help: String, _ set: @escaping (inout FogShape, Double) -> Void) -> some View {
        PhysicsRow(quantity: .percent(title), value: value, slider: 0...1, identifier: "macpoly.volume.fog.\(name)") { new in change { set(&$0, new) } }
            .help(help)
    }
}

// MARK: - On the canvas

/// Shows the length while a side is dragged, and what to click while a shape is picked.
struct VolumeHUD: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        let canvas = editor.volumeCanvas
        if let side = canvas.draggedSide, let length = canvas.length {
            let unit = editor.snapshot.displayUnit
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(colors.accent).font(.caption.weight(.bold))
                Text("\(["Width", "Height", "Depth"][side.axis]) \((length / unit.metersPerUnit).formatted(.number.precision(.fractionLength(2)))) \(unit.symbol)")
                    .font(.caption.monospacedDigit().weight(.semibold))
                Text(canvas.problem ?? "Hold Control for steps. Esc cancels").font(.caption2).foregroundStyle(canvas.problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .studioGlassPanel(cornerRadius: 9)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("macpoly.viewport.volumeHUD")
        } else if editor.isPickingVolumeSource, let picking = canvas.picking, let object = editor.snapshot.objects[picking.volume] {
            HStack(spacing: 10) {
                Image(systemName: "cursorarrow.rays").foregroundStyle(colors.accent)
                Text(picking.list == .emitters ? "Click the shape that ‘\(object.name)’ rises from" : "Click a shape for ‘\(object.name)’ to flow around")
                    .font(.caption.weight(.semibold))
                Button("Cancel") { canvas.stopPicking(); editor.onRequestViewportRedraw?() }
                    .controlSize(.small)
                    .help("Stop picking (Escape)")
                    .accessibilityIdentifier("macpoly.volume.pick.cancel")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .studioGlassPanel(cornerRadius: 9)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("macpoly.viewport.volumePickHUD")
        }
    }
}
