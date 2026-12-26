import SwiftUI
import PolyCore

/// The settings of the selected reference picture.
struct ReferenceInspector: View {
    @Bindable var editor: DocumentEditorState
    let picture: ReferencePicture
    @Environment(\.studioColors) private var colors
    @State private var distance = ""

    private var tool: ReferenceTool { editor.references }
    private var unit: LengthUnit { editor.snapshot.displayUnit }
    private var isShown: Bool {
        editor.currentPacket.map { picture.isShown(forward: $0.activeCamera.forward) } ?? true
    }

    private func set(_ change: @escaping (inout ReferencePicture) throws -> Void) {
        tool.edit(picture.id, in: editor, change)
    }
    private func toggle(_ path: WritableKeyPath<ReferencePicture, Bool>) -> Binding<Bool> {
        Binding(get: { picture[keyPath: path] }, set: { value in set { $0[keyPath: path] = value } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let image = editor.snapshot.images[picture.imageID], !image.isMissingOrCorrupt {
                Button("Make Character…", systemImage: "figure.walk") {
                    editor.figureReference = FigureReferenceSession(source: .reference(picture, image))
                }
                .help("Use the proportions and colors of a standing person in this picture")
                .accessibilityIdentifier("macpoly.reference.makeCharacter")
            }
            placeSection
            sizeSection.disabled(picture.isLocked)
            lookSection.disabled(picture.isLocked)
            HStack {
                Button("Duplicate", systemImage: "plus.square.on.square") { _ = tool.duplicateSelected(in: editor) }
                    .help("Add a copy that uses the same picture file")
                    .accessibilityIdentifier("macpoly.reference.duplicate")
                Button("Delete", systemImage: "trash", role: .destructive) { tool.remove(picture.id, in: editor) }
                    .disabled(picture.isLocked)
                    .help(picture.isLocked ? "Unlock the picture to delete it" : "Take the picture out of the scene")
                    .accessibilityIdentifier("macpoly.reference.delete")
            }
            .controlSize(.small).padding(.horizontal, 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.reference.inspector")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "photo").foregroundStyle(colors.accent)
                ReferenceField(title: "Picture name", value: picture.name, isName: true, identifier: "macpoly.reference.name") { text in
                    set { $0.name = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                Spacer(minLength: 0)
                ReferenceFlags(editor: editor, picture: picture)
            }
            if picture.isLocked {
                StudioHint("This picture is locked. Unlock it to change it or to click it in the 3D view.")
            } else if editor.snapshot.images[picture.imageID]?.isMissingOrCorrupt == true {
                StudioHint("The picture file is missing or damaged. Delete this picture and add the file again.")
            } else if picture.isVisible, !isShown {
                StudioHint("Hidden now, because the view is at an angle to it.")
            } else {
                StudioHint("Only you see this picture, while you work. It never appears in renders or exported files.")
            }
        }
        .padding(.horizontal, 4)
    }

    private var placeSection: some View {
        StudioSection("Position", systemImage: "move.3d", open: true, identifier: "macpoly.section.reference.place") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Faces", selection: Binding(get: { picture.facing }, set: { side in
                    if let side { set { $0.rotation = side.rotation } }
                })) {
                    ForEach(ReferencePicture.Facing.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
                    if picture.facing == nil { Text("Another direction").tag(ReferencePicture.Facing?.none) }
                }
                .disabled(picture.isLocked)
                .help("The side of the model the picture is for")
                .accessibilityIdentifier("macpoly.reference.facing")
                HStack {
                    Button("Use This View") { tool.matchView(picture.id, in: editor) }
                        .disabled(picture.isLocked)
                        .help("Turn the picture to face you and move it to the middle of the view")
                        .accessibilityIdentifier("macpoly.reference.matchView")
                    lookButton
                }
                .controlSize(.small)
                Group {
                    vector("Position (\(unit.symbol))", picture.position, "position", format: length, parse: meters) { value in
                        set { $0.position = value }
                    }
                    vector("Rotation (°)", picture.rotation.toEulerXYZDegrees(), "rotation", format: angle, parse: number) { value in
                        set { $0.rotation = .fromEulerXYZDegrees(value) }
                    }
                }
                .disabled(picture.isLocked)
            }
        }
    }

    private var lookButton: some View {
        Button("Look Straight At It") { tool.lookStraightAt(picture, in: editor) }
            .help("Move the view so that the picture fills it")
            .accessibilityIdentifier("macpoly.reference.look")
    }

    private var sizeSection: some View {
        StudioSection("Real Size", systemImage: "ruler", open: true, identifier: "macpoly.section.reference.size") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    lengthField("Width", picture.size.x, "width") { value in set { $0.resize(by: value / $0.size.x) } }
                    lengthField("Height", picture.size.y, "height") { value in set { $0.resize(by: value / $0.size.y) } }
                }
                StudioHint("Width and height change together, so the picture keeps its shape.")
                if let points = tool.points {
                    marking(points)
                } else {
                    Button("Set Size from Two Points…", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                        distance = ""
                        tool.startMarking(in: editor)
                    }
                    .controlSize(.small)
                    .help("Mark two points and type the real distance between them")
                    .accessibilityIdentifier("macpoly.reference.mark")
                }
            }
        }
    }

    @ViewBuilder private func marking(_ points: [SIMD2<Double>]) -> some View {
        if let now = tool.markedDistance(in: picture) {
            HStack(spacing: 6) {
                TextField("Real distance", text: $distance, prompt: Text(length(now)))
                    .textFieldStyle(.roundedBorder).onSubmit(setDistance)
                    .accessibilityLabel("Real distance between the points")
                    .accessibilityIdentifier("macpoly.reference.distance")
                Text(unit.symbol).foregroundStyle(.secondary)
                Button("Set Size", action: setDistance).buttonStyle(.studioPrimary)
                    .disabled(meters(distance) ?? 0 <= 0)
                    .help("Resize the picture so that the points are this far apart")
                    .accessibilityIdentifier("macpoly.reference.setSize")
            }
            StudioHint("Now \(length(now)) \(unit.symbol) apart. Type the real distance, or click again to mark new points.")
            if tool.canMatchHead(in: editor) {
                Button("Match the Head", systemImage: "face.dashed") { tool.matchHead(in: editor) }
                    .controlSize(.small)
                    .help("Lay the picture over the head in the view. Mark the place between the brows and the chin first")
                    .accessibilityIdentifier("macpoly.reference.matchHead")
            }
        } else {
            StudioHint(points.isEmpty ? "Click the first point on the picture." : "Click the second point.")
            if tool.canMatchHead(in: editor) { StudioHint("To trace a painted head, click between its brows and on its chin. Match the Head then lays it over your character.") }
        }
        Button("Stop Marking") { tool.stopMarking(in: editor) }
            .controlSize(.small).accessibilityIdentifier("macpoly.reference.stopMarking")
    }

    private func setDistance() {
        guard let value = meters(distance), value > 0 else {
            editor.reportTransientError("Type a distance greater than zero.")
            return
        }
        tool.setDistance(value, in: editor)
    }

    private var lookSection: some View {
        StudioSection("Look", systemImage: "circle.lefthalf.filled", open: true, identifier: "macpoly.section.reference.look") {
            VStack(alignment: .leading, spacing: 8) {
                ReferenceOpacity(editor: editor, picture: picture)
                HStack(spacing: 14) {
                    Toggle("Flip sideways", isOn: toggle(\.flipHorizontal))
                        .help("Mirror the picture left to right").accessibilityIdentifier("macpoly.reference.flipHorizontal")
                    Toggle("Flip upside down", isOn: toggle(\.flipVertical))
                        .help("Mirror the picture top to bottom").accessibilityIdentifier("macpoly.reference.flipVertical")
                }
                StudioSegments(items: [
                    .init(value: .behind, title: "Behind the Model", systemImage: nil, help: "The model always covers the picture",
                          identifier: "macpoly.reference.depth.behind"),
                    .init(value: .inScene, title: "In the Scene", systemImage: nil, help: "The picture stands at its position and can cover the model",
                          identifier: "macpoly.reference.depth.inScene")
                ] as [StudioSegments<ReferencePicture.Depth>.Item], selection: picture.depth, fill: true) { depth in set { $0.depth = depth } }
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Toggle("Show only when looking straight at it", isOn: toggle(\.onlyStraightOn))
                    .help("Hides the picture while the view is at an angle")
                    .accessibilityIdentifier("macpoly.reference.straightOn")
            }
            .font(.system(size: 12))
        }
    }

    // MARK: - Number fields

    private func length(_ value: Double) -> String { unit.format(value, maxFractionDigits: 4, includeUnit: false) }
    private func angle(_ value: Double) -> String { String(format: "%.2f", value == 0 || abs(value) < 0.005 ? 0 : value) }
    private func meters(_ text: String) -> Double? { LengthUnit.parse(text, defaultUnit: unit) }
    private func number(_ text: String) -> Double? { Double(text.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil } }

    private func lengthField(_ title: String, _ value: Double, _ id: String, set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title) (\(unit.symbol))").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            ReferenceField(title: title, value: length(value), identifier: "macpoly.reference.\(id)") { text in
                if let value = meters(text), value > 0 { set(value) } else { editor.reportTransientError("Type a \(title.lowercased()) greater than zero.") }
            }
        }
    }

    private func vector(_ title: String, _ value: SIMD3<Double>, _ id: String, format: @escaping (Double) -> String,
                        parse: @escaping (String) -> Double?, set: @escaping (SIMD3<Double>) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { axis in
                    let name = ["X", "Y", "Z"][axis]
                    ReferenceField(title: "\(title) \(name)", value: format(value[axis]), axis: axis,
                                   identifier: "macpoly.reference.\(id).\(name.lowercased())") { text in
                        guard let number = parse(text) else {
                            editor.reportTransientError("“\(text)” is not a number.")
                            return
                        }
                        var next = value
                        next[axis] = number
                        set(next)
                    }
                }
            }
        }
    }
}

/// A text field that applies on Return or when the artist leaves it, and shows the stored value again if that was refused.
private struct ReferenceField: View {
    let title: String
    let value: String
    var axis: Int?
    var isName = false
    let identifier: String
    let apply: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            if let axis {
                StudioAxisTag(["X", "Y", "Z"][axis], color: [AppleStudioPalette.axisX, AppleStudioPalette.axisY, AppleStudioPalette.axisZ][axis])
            }
            TextField(title, text: $text)
                .textFieldStyle(.plain)
                .font(isName ? .system(size: 14, weight: .semibold) : .system(size: 11, design: .monospaced))
                .focused($focused)
                .onAppear { text = value }
                .onChange(of: value) { text = value }
                .onSubmit(submit)
                .onChange(of: focused) { if !focused { submit() } }
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, isName ? 0 : 5).padding(.vertical, 3.5)
        .background(Color.primary.opacity(isName ? 0 : 0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay { if !isName { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6) } }
        .help(isName ? "Click to rename" : title)
    }

    private func submit() {
        guard text != value else { return }
        apply(text)
        text = value
    }
}

private struct ReferenceOpacity: View {
    let editor: DocumentEditorState
    let picture: ReferencePicture
    @State private var moving = false

    var body: some View {
        HStack(spacing: 8) {
            Text("Opacity").frame(width: 60, alignment: .leading)
            Slider(value: Binding(get: { picture.opacity }, set: { value in
                editor.references.preview(picture.id, in: editor) { $0.opacity = value }
                if !moving { editor.references.applyPreview(in: editor) }
            }), in: 0...1) { editing in
                moving = editing
                if !editing { editor.references.applyPreview(in: editor) }
            }
            .controlSize(.small).accessibilityLabel("Opacity").accessibilityIdentifier("macpoly.reference.opacity")
            Text(picture.opacity.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
        }
        .help("How strongly the picture shows")
    }
}

/// Show and lock buttons, the same in the scene list and the inspector.
struct ReferenceFlags: View {
    let editor: DocumentEditorState
    let picture: ReferencePicture

    var body: some View {
        HStack(spacing: 6) {
            flag(\.isVisible, picture.isVisible ? "eye" : "eye.slash", help: picture.isVisible ? "Hide the picture" : "Show the picture",
                 label: "\(picture.name) visibility", value: picture.isVisible ? "Visible" : "Hidden", id: "visible")
            flag(\.isLocked, picture.isLocked ? "lock.fill" : "lock.open",
                 help: picture.isLocked ? "Unlock the picture" : "Lock it, so that clicks go past it", label: "\(picture.name) lock",
                 value: picture.isLocked ? "Locked" : "Unlocked", id: "locked")
        }
    }

    private func flag(_ path: WritableKeyPath<ReferencePicture, Bool>, _ symbol: String, help: String, label: String, value: String,
                      id: String) -> some View {
        Button {
            editor.references.edit(picture.id, in: editor) { $0[keyPath: path].toggle() }
        } label: {
            Image(systemName: symbol).font(.caption).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
        .accessibilityLabel(label).accessibilityValue(value)
        .accessibilityIdentifier("macpoly.reference.\(id).\(picture.name)")
    }
}

/// The pictures at the foot of the scene panel. A locked one can still be chosen here.
struct ReferenceList: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        let pictures = editor.snapshot.referencePictures
        if !pictures.isEmpty {
            let selected = editor.references.selected(in: editor)?.id
            VStack(alignment: .leading, spacing: 4) {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
                HStack {
                    StudioCaption("Reference Pictures")
                    Spacer()
                    Button("Add Reference Pictures", systemImage: "plus") { editor.references.chooseFiles(in: editor) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
                        .help("Add more pictures to model from").accessibilityIdentifier("macpoly.reference.add")
                }
                .padding(.horizontal, 10).padding(.top, 6)
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(pictures) { picture in row(picture, isSelected: picture.id == selected) }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 6)
                }
                .frame(height: min(CGFloat(pictures.count) * 27 + 6, 142))
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("macpoly.reference.list")
        }
    }

    private func row(_ picture: ReferencePicture, isSelected: Bool) -> some View {
        HStack(spacing: 6) {
            Button { editor.references.select(picture.id, in: editor) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "photo").font(.caption).foregroundStyle(isSelected ? colors.accent : Color.secondary)
                    Text(picture.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(picture.isVisible ? .primary : .secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(picture.name)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("macpoly.reference.row.\(picture.name)")
            ReferenceFlags(editor: editor, picture: picture)
        }
        .frame(height: 26).padding(.horizontal, 6)
        .background(isSelected ? colors.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contextMenu {
            Button("Look Straight At It") { editor.references.lookStraightAt(picture, in: editor) }
            Button("Delete", role: .destructive) { editor.references.remove(picture.id, in: editor) }.disabled(picture.isLocked)
        }
    }
}
