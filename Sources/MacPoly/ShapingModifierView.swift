import PolyCore
import SwiftUI

/// Settings of the newer modifiers. The number that matters most comes first and the rest is under More.
struct ShapingModifierView: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let modifier: ModifierSpec
    let operation: ShapingModifier
    @State private var showsMore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            choices
            let numbers = operation.numbers
            ForEach(numbers.prefix(first), id: \.key) { ModifierNumberField(editor: editor, object: object.id, modifier: modifier, number: $0) }
            if numbers.count > first || hasMoreChoices {
                DisclosureGroup(isExpanded: $showsMore) {
                    VStack(alignment: .leading, spacing: 6) {
                        moreChoices
                        ForEach(numbers.dropFirst(first), id: \.key) { ModifierNumberField(editor: editor, object: object.id, modifier: modifier, number: $0) }
                    }
                    .padding(.top, 4)
                } label: {
                    // On the word alone: an identifier on the group would replace those of the controls inside.
                    Button("More") { showsMore.toggle() }.buttonStyle(.plain).accessibilityIdentifier("macpoly.modifier.shaping.more")
                }
            }
            if editor.isCoarse(for: modifier, on: object.id) {
                StudioHint("This object has few points, so little of the shape shows.")
                Button("Add Detail") { editor.addDetail(before: modifier, on: object.id) }
                    .controlSize(.small).help("Put Subdivide before this modifier").accessibilityIdentifier("macpoly.modifier.shaping.addDetail")
            }
            if let problem = editor.modifierProblem(modifier.id, on: object.id) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.modifier.shaping.problem")
            }
        }
        .font(.caption)
    }

    /// How many numbers show before More.
    private var first: Int {
        switch operation {
        case .waves: 3
        case .relief, .follow, .body: 1
        case .span: 2
        case .build(let s): s.seconds > 0 ? 0 : 1
        case .project(let s): s.source.flatMap { editor.snapshot.objects[$0] }.map { if case .camera = $0.kind { true } else { false } } == true ? 0 : 2
        case .hide, .triangulate: 0
        }
    }

    private var hasMoreChoices: Bool {
        switch operation {
        case .relief, .waves, .span, .build, .follow, .body: true
        case .project, .hide, .triangulate: false
        }
    }

    private func set(_ next: ShapingModifier) { editor.changeModifier(modifier, on: object.id) { $0.kind = .shape(next) } }

    private func bind<S, V>(_ settings: S, _ path: WritableKeyPath<S, V>, _ wrap: @escaping (S) -> ShapingModifier) -> Binding<V> {
        Binding(get: { settings[keyPath: path] }, set: { value in
            var copy = settings
            copy[keyPath: path] = value
            set(wrap(copy))
        })
    }

    @ViewBuilder private var choices: some View {
        switch operation {
        case .relief(let s):
            PictureRow(editor: editor, title: "Picture", image: s.image) { id, setup in
                var copy = s
                copy.image = id
                var next = modifier
                next.kind = .shape(.relief(copy))
                editor.sharing.change(.updateModifier(objectID: object.id, modifier: next), after: setup, in: editor)
            }
        case .waves(let s):
            Picker("Shape", selection: bind(s, \.shape) { .waves($0) }) {
                Text("Rows").tag(WaveSettings.Shape.rows)
                Text("Rings").tag(WaveSettings.Shape.rings)
            }
            .pickerStyle(.segmented).accessibilityIdentifier("macpoly.modifier.waves.shape")
        case .span(let s):
            ObjectRow(editor: editor, title: "From", host: object.id, selection: bind(s, \.from) { .span($0) })
            ObjectRow(editor: editor, title: "To", host: object.id, selection: bind(s, \.to) { .span($0) })
            if s.from == nil || s.to == nil {
                StudioHint("Choose the two objects to connect. Empty objects from the Add panel make good handles.")
            }
        case .build(let s):
            Picker("Order", selection: bind(s, \.order) { .build($0) }) {
                Text("From One Side").tag(BuildSettings.Order.rise)
                Text("Scattered").tag(BuildSettings.Order.scatter)
                Text("As Modeled").tag(BuildSettings.Order.asMade)
            }
            .accessibilityIdentifier("macpoly.modifier.build.order")
            Toggle("Play with the timeline", isOn: Binding(get: { s.seconds > 0 }, set: { play in
                var copy = s
                copy.seconds = play ? 2 : 0
                set(.build(copy))
            }))
            .help("Off lets you set or key how much is built").accessibilityIdentifier("macpoly.modifier.build.plays")
            if s.seconds > 0 {
                ForEach(operation.numbers.filter { $0.key == "seconds" || $0.key == "start" }, id: \.key) {
                    ModifierNumberField(editor: editor, object: object.id, modifier: modifier, number: $0)
                }
            }
            if modifier.enabled { NothingBuiltYet(editor: editor, settings: s) }
        case .follow(let s):
            ObjectRow(editor: editor, title: "Object", host: object.id, selection: Binding(get: { s.target }, set: { target in
                set(.follow(target.map { .fitted(to: $0, host: object.id, in: editor.snapshot) } ?? .init(target: nil)))
            }))
            if s.target != nil {
                Picker("Follow", selection: Binding(get: { s.manner }, set: { manner in
                    var copy = s
                    copy.manner = manner
                    set(.follow(copy))
                })) {
                    Text("Its Surface").tag(FollowSettings.Manner.surface)
                    Text("As a Cage").tag(FollowSettings.Manner.cage)
                    Text("Whole Object").tag(FollowSettings.Manner.object)
                }
                .help("Clothing follows the surface. A simple closed mesh around this object works as a cage.")
                .accessibilityIdentifier("macpoly.modifier.follow.manner")
                Button("Fit Again") {
                    guard let target = s.target else { return }
                    var copy = s
                    copy.fit = FollowSettings.fitted(to: target, host: object.id, in: editor.snapshot).fit
                    set(.follow(copy))
                }
                .controlSize(.small).help("Take the places where both objects stand now as the start")
                .accessibilityIdentifier("macpoly.modifier.follow.fit")
            }
        case .project(let s):
            ObjectRow(editor: editor, title: "From", host: object.id, selection: bind(s, \.source) { .project($0) })
            StudioHint(s.source == nil ? "Choose a camera, or an empty object that points at the surface."
                       : "The picture in this object's material falls on it from there. Move that object to place it.")
        case .hide where modifier.reach == nil: StudioHint("Choose under Where what to leave out.")
        case .body: StudioHint("Paint a group and choose it under Where to make parts thinner.")
        case .hide, .triangulate: EmptyView()
        }
    }

    @ViewBuilder private var moreChoices: some View {
        switch operation {
        case .relief(let s):
            Picker("Push", selection: bind(s, \.direction) { .relief($0) }) {
                Text("Outward").tag(PictureReliefSettings.Direction.outward)
                Text("Along X").tag(PictureReliefSettings.Direction.x)
                Text("Along Y").tag(PictureReliefSettings.Direction.y)
                Text("Along Z").tag(PictureReliefSettings.Direction.z)
            }
            UVMapRow(editor: editor, object: object, selection: bind(s, \.uvLayer) { .relief($0) })
        case .waves(let s):
            axis("Up", bind(s, \.up) { .waves($0) })
            ObjectRow(editor: editor, title: "Start at", host: object.id, none: "This Object", selection: bind(s, \.center) { .waves($0) })
        case .span(let s):
            axis("Along", bind(s, \.axis) { .span($0) })
            way("Leaves From", bind(s, \.leaving) { .span($0) })
            way("Arrives At", bind(s, \.arriving) { .span($0) })
            Toggle("Stretch to fit", isOn: bind(s, \.stretch) { .span($0) })
        case .build(let s):
            if s.order == .rise { axis("Along", bind(s, \.axis) { .build($0) }) }
            Toggle("Reverse", isOn: bind(s, \.reversed) { .build($0) })
            Toggle("Keep parts whole", isOn: bind(s, \.wholeParts) { .build($0) }).help("Bring in connected parts, such as bricks, one after another")
        case .follow(let s):
            Stepper("Soften creases: \(s.smoothing)", value: bind(s, \.smoothing) { .follow($0) }, in: 0...100)
        case .body(let s):
            Stepper("Detail: \(s.detail)", value: bind(s, \.detail) { .body($0) }, in: 4...48)
            Stepper("Blend limbs: \(s.smoothing)", value: bind(s, \.smoothing) { .body($0) }, in: 0...100)
        case .project, .hide, .triangulate: EmptyView()
        }
    }

    private func axis(_ title: String, _ value: Binding<Axis3D>) -> some View {
        Picker(title, selection: value) { ForEach(Axis3D.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) } }.pickerStyle(.segmented)
    }

    private func way(_ title: String, _ value: Binding<TrackAimAxis>) -> some View {
        Picker(title, selection: value) { ForEach(TrackAimAxis.allCases, id: \.self) { Text($0.displayName).tag($0) } }
    }
}

/// One number of a modifier, typed in the unit that the project shows.
struct ModifierNumberField: View {
    let editor: DocumentEditorState
    let object: ObjectID
    let modifier: ModifierSpec
    let number: ModifierNumber

    var body: some View {
        let unit = editor.snapshot.displayUnit
        TypedValueField(title: number.label, suffix: suffix(unit), value: modifier[number: number.key].map { shown($0, unit) },
                        identifier: "macpoly.modifier.number.\(number.key)", help: number.label) { typed in
            let value = stored(typed, unit)
            editor.changeModifier(modifier, on: object) { $0[number: number.key] = min(number.range.upperBound, max(number.range.lowerBound, value)) }
        }
    }

    private func suffix(_ unit: LengthUnit) -> String {
        switch number.unit { case .meters: number.key == "speed" ? unit.symbol + "/s" : unit.symbol; case .degrees: "°"; case .seconds: "s"; case .share: "%"; case .plain: "" }
    }
    private func shown(_ value: Double, _ unit: LengthUnit) -> Double {
        switch number.unit { case .meters: unit.fromMeters(value); case .share: value * 100; default: value }
    }
    private func stored(_ value: Double, _ unit: LengthUnit) -> Double {
        switch number.unit { case .meters: unit.toMeters(value); case .share: value / 100; default: value }
    }
}

/// Picks another object of the scene.
struct ObjectRow: View {
    let editor: DocumentEditorState
    let title: String
    let host: ObjectID
    var none = "None"
    @Binding var selection: ObjectID?

    var body: some View {
        let others = editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { $0.id != host }
        Picker(title, selection: $selection) {
            Text(none).tag(ObjectID?.none)
            if let selection, !others.contains(where: { $0.id == selection }) { Text("Missing Object").tag(Optional(selection)) }
            ForEach(others) { Text($0.name).tag(Optional($0.id)) }
        }
        .accessibilityIdentifier("macpoly.modifier.object.\(title)")
    }
}

/// Picks a picture of the project, or a new one from a file.
struct PictureRow: View {
    let editor: DocumentEditorState
    let title: String
    let image: ImageID?
    let use: @MainActor (ImageID, [DocumentCommand]) -> Void

    var body: some View {
        let pictures = editor.snapshot.images.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        HStack {
            Text(title)
            Spacer(minLength: 8)
            Menu(image.map { editor.snapshot.images[$0]?.name ?? "Missing Picture" } ?? "Choose…") {
                Button("Open a File…") { editor.choosePicture(use) }
                if !pictures.isEmpty { Divider() }
                ForEach(pictures) { picture in Button(picture.name) { use(picture.id, []) } }
            }
            .fixedSize()
            .accessibilityIdentifier("macpoly.modifier.picture")
        }
    }
}

/// Picks one of the UV maps of the mesh.
struct UVMapRow: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @Binding var selection: UInt32?

    var body: some View {
        let layers = object.kind.meshData.flatMap { editor.snapshot.meshes[$0.meshID] }?.uvLayers ?? []
        if layers.count > 1 || selection != nil {
            Picker("UV Map", selection: $selection) {
                Text("Main").tag(UInt32?.none)
                ForEach(layers, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
        }
    }
}

/// Says why the object is gone from the view at the start of Build Up.
private struct NothingBuiltYet: View {
    let editor: DocumentEditorState
    let settings: BuildSettings

    var body: some View {
        let fps = editor.activeClip?.fps ?? 24
        if !editor.isPlaying, settings.share(at: Double(editor.currentFrame) / Double(max(fps, 1))) <= 0 {
            HStack(alignment: .firstTextBaseline) {
                StudioHint(settings.seconds > 0 ? "Nothing is built at this frame yet." : "Nothing is built yet. Raise Built to see it.")
                Spacer(minLength: 8)
                if settings.seconds > 0 {
                    Button("Play", systemImage: "play.fill") { editor.startPlayback() }.controlSize(.small)
                }
            }
            .accessibilityIdentifier("macpoly.modifier.build.nothingYet")
        }
    }
}
