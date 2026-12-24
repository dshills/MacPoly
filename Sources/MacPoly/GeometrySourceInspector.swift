import PolyCore
import SwiftUI

/// Only authored resources offer source editing. The inspector below continues
/// to expose ordinary transforms, material assignments and live modifiers.
struct GeometrySourceInspector: View {
    @Bindable var editorState: DocumentEditorState
    @State private var editing = false

    @ViewBuilder var body: some View {
        if let object = editorState.activeObject, let id = object.kind.meshData?.meshID,
           let source = editorState.snapshot.geometrySources[id], editorState.curves.active(editorState) == nil {
            // Curve objects have their own sections in the inspector below.
            VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { editing = true } label: {
                    switch source {
                    case .curve: EmptyView()
                    case .splats: Label("Gaussian Splats", systemImage: "circle.hexagongrid.fill")
                    case .volume: Label("Edit Volume", systemImage: "cube")
                    case .metaballs: Label("Edit Metaballs", systemImage: "circle.hexagongrid")
                    case .loft: Label("Edit Loft", systemImage: "square.stack.3d.up")
                    case .text: Label("Edit Text", systemImage: "textformat")
                    case .surface: Label("Edit Surface", systemImage: "skew")
                    }
                }
                .accessibilityIdentifier("geometry.editSource")
                Spacer()
                Menu("Convert") {
                    Button("Convert Copy to Mesh") {
                        editorState.commit(.convertGeometry(objectID: object.id))
                    }
                    Button("Convert in Place") {
                        editorState.commit(.convertGeometry(objectID: object.id, duplicate: false))
                    }
                }
                .fixedSize()
            }
            if case .text(let text) = source {
                HStack {
                    Text("Path").font(.system(size: 12, weight: .medium))
                    Spacer()
                    TextCurveMenu(editor: editorState, objectID: object.id, text: text)
                }
            }
            }
            .disabled(editorState.hasActivePreview || editorState.snapshot.isReadOnly)
            .padding(10)
            .sheet(isPresented: $editing) {
                if case .splats(let splats) = source {
                    SplatStudioView(source: splats)
                } else {
                    GeometrySourceEditor(editor: editorState, objectID: object.id, source: source)
                }
            }
            Divider()
        }
    }
}

/// Which curve a text runs along.
private struct TextCurveMenu: View {
    let editor: DocumentEditorState
    let objectID: ObjectID
    let text: TextSource

    var body: some View {
        let curves = editor.curves.sources(for: objectID, editor)
        let title = text.baselineLink.map { "On \(editor.curves.name(of: $0, editor))" } ?? (text.baseline == nil ? "Straight" : "On Its Own Curve")
        Menu {
            Toggle("Straight", isOn: Binding(get: { text.baseline == nil }, set: { _ in editor.curves.unlinkText(objectID, keepsShape: false, editor) }))
            Section("Follow a Curve") {
                if curves.isEmpty { Text("Add a curve first") }
                ForEach(curves) { curve in
                    Toggle(curve.name, isOn: Binding(get: { curve.kind.meshData?.meshID == text.baselineLink }, set: { on in
                        if on { editor.curves.put(text: objectID, on: curve.id, editor) }
                    }))
                }
            }
            if text.baselineLink != nil {
                Divider()
                Button("Stop Following, Keep the Shape") { editor.curves.unlinkText(objectID, keepsShape: true, editor) }
            }
        } label: { Label(title, systemImage: "point.topleft.down.to.point.bottomright.curvepath").lineLimit(1) }
        .frame(maxWidth: 190).fixedSize(horizontal: true, vertical: false)
        .help("Run the text along a curve. It follows when the curve changes")
        .accessibilityLabel("Text Path: \(title)")
        .accessibilityIdentifier("geometry.textCurve")
    }
}

struct GeometrySourceEditor: View {
    @Bindable var editor: DocumentEditorState
    let objectID: ObjectID
    @Environment(\.dismiss) private var dismiss
    @State private var curve = CurveSource.circle()
    @State private var text = TextSource(text: "")
    @State private var useBaseline = false
    @State private var loft: LoftSource?
    @State private var volume: VolumeSource?
    @State private var metaballs: MetaballSource?
    @State private var surface: SurfaceSource?
    @State private var message: String?
    let title: String
    let isText: Bool

    init(editor: DocumentEditorState, objectID: ObjectID, source: GeometrySource) {
        self.editor = editor
        self.objectID = objectID
        if case .text = source { isText = true } else { isText = false }
        switch source {
        case .splats: title = "Gaussian Splats"
        case .volume(let input):
            title = "Edit Volume"
            _volume = State(initialValue: input)
        case .metaballs(let input):
            title = "Edit Metaballs"
            _metaballs = State(initialValue: input)
        case .surface(let input):
            title = "Edit Surface"
            _surface = State(initialValue: input)
        case .loft(let input):
            title = "Edit Loft"
            _loft = State(initialValue: input)
        case .curve(let input):
            title = "Edit Curve"
            _curve = State(initialValue: input)
        case .text(let input):
            title = "Edit Text"
            _text = State(initialValue: input)
            _curve = State(initialValue: input.baseline ?? .circle())
            _useBaseline = State(initialValue: input.baseline != nil)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.bold())
            if let mesh = editor.snapshot.objects[objectID]?.kind.meshData?.meshID {
                let count = editor.snapshot.meshInstanceCount(meshID: mesh)
                if count > 1 {
                    Text("Changes apply to all \(count) linked objects. Use Make Unique to edit only this object.")
                        .foregroundStyle(.secondary)
                }
            }
            Form {
                if isText { textControls }
                if let value = Binding($volume) {
                    VolumeControls(volume: value)
                } else if let value = Binding($surface) {
                    SurfaceControls(surface: value, unit: editor.snapshot.displayUnit)
                } else if let value = Binding($metaballs) {
                    MetaballControls(field: value)
                } else if let value = Binding($loft) {
                    LoftControls(loft: value, snapshot: editor.snapshot)
                } else if !isText || (useBaseline && text.baselineLink == nil) {
                    CurveControls(curve: $curve, showBevel: !isText)
                }
            }
            .formStyle(.grouped)
            if let message {
                Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { apply() }.keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("geometry.applySource")
            }
        }
        .frame(width: 520, height: 560)
        .padding(20)
    }

    @ViewBuilder private var textControls: some View {
        Section("Typography") {
            TextField("Text", text: $text.text, axis: .vertical).lineLimit(1...5)
            TextField("Font name", text: $text.fontName)
            if let warning = text.fontDiagnostic {
                Text(warning.message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            TextField("Height (m)", value: $text.heightMeters, format: .number)
            TextField("Depth (m)", value: $text.depth, format: .number)
            TextField("Bevel (m)", value: $text.bevelSize, format: .number)
        }
        Section("Baseline") {
            Toggle("Place along a curve", isOn: $useBaseline)
            if useBaseline {
                if let link = text.baselineLink {
                    LabeledContent("Follows \(editor.curves.name(of: link, editor))") {
                        Button("Unlink") { text.baselineLink = nil }.help("Keep this shape and edit it here").accessibilityIdentifier("geometry.unlinkBaseline")
                    }
                } else { Menu("Copy curve shape") {
                    Button("Circular baseline") { curve = .circle() }
                    ForEach(editor.snapshot.geometrySources.keys.sorted(), id: \.self) { id in
                        if case .curve(let path) = editor.snapshot.geometrySources[id] {
                            Button(editor.snapshot.meshNames[id] ?? id.uuidString) { curve = path }
                        }
                    }
                } }
                Picker("Align", selection: $text.alignment) {
                    ForEach(TextSource.Alignment.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                TextField("Offset (m)", value: $text.offsetMeters, format: .number)
            }
        }
    }

    private func apply() {
        text.baseline = useBaseline ? curve : nil
        if !useBaseline { text.baselineLink = nil }
        let value: GeometrySource
        if let volume { value = .volume(volume) }
        else if let metaballs { value = .metaballs(metaballs) }
        else if let surface { value = .surface(surface) }
        else if let loft { value = .loft(loft) }
        else { value = isText ? .text(text) : .curve(curve) }
        do {
            try value.validate()
            _ = try editor.executeCommand(.reviseGeometry(objectID: objectID, source: value))
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct CurveControls: View {
    @Binding var curve: CurveSource
    let showBevel: Bool
    @State private var pointIndex = 0

    var body: some View {
        Section("Path") {
            Picker("Interpolation", selection: $curve.basis) {
                Text("Polyline").tag(CurveSource.Basis.poly)
                Text("Bézier").tag(CurveSource.Basis.bezier)
                Text("NURBS").tag(CurveSource.Basis.nurbs)
            }
            Toggle("Cyclic", isOn: $curve.cyclic)
            if curve.basis != .poly {
                Stepper("Samples per span   \(curve.resolution)", value: $curve.resolution, in: 1...128)
            }
            if curve.basis == .nurbs {
                Stepper("Degree   \(curve.degree)", value: $curve.degree, in: 1...min(8, curve.points.count - 1))
                if !curve.cyclic {
                    Picker("Knots", selection: $curve.knots) {
                        Text("Clamped").tag(CurveSource.Knots.clamped)
                        Text("Uniform").tag(CurveSource.Knots.uniform)
                    }
                }
            }
            TextField("Trim start (0–1)", value: $curve.trimStart, format: .number)
            TextField("Trim end (0–1)", value: $curve.trimEnd, format: .number)
        }
        if showBevel && (curve.closed || curve.fill) {
            Toggle("Fill planar outline", isOn: $curve.fill)
        }
        if showBevel && !curve.fill {
            Section("Sweep") {
                TextField("Bevel radius (m)", value: $curve.bevelRadius, format: .number)
                Stepper("Profile sides   \(curve.profileSides)", value: $curve.profileSides, in: 3...128)
                TextField("Start taper", value: $curve.taperStart, format: .number)
                TextField("End taper", value: $curve.taperEnd, format: .number)
                if !curve.closed { Toggle("Cap ends", isOn: $curve.capEnds) }
            }
        }
        Section("Control points") {
            Stepper("Point \(pointIndex + 1) of \(curve.points.count)",
                    value: $pointIndex, in: 0...(curve.points.count - 1))
            if curve.points.indices.contains(pointIndex) {
                pointFields($curve.points[pointIndex])
            }
            HStack {
                Button("Insert after") { insertPoint() }.disabled(curve.points.count >= 4096)
                Button("Remove") {
                    let remove = pointIndex
                    pointIndex = max(0, remove - 1)
                    curve.points.remove(at: remove)
                    curve.degree = min(curve.degree, curve.points.count - 1)
                }
                .disabled(curve.points.count <= (curve.cyclic ? 3 : 2))
            }
        }
        .onChange(of: curve.points.count) { _, count in pointIndex = min(pointIndex, count - 1) }
        .onChange(of: curve.basis) { _, basis in
            if basis == .nurbs { curve.degree = min(curve.degree, curve.points.count - 1) }
        }
    }

    @ViewBuilder private func pointFields(_ point: Binding<CurvePoint>) -> some View {
        vector("Position", point.position)
        if curve.basis == .bezier {
            handle("Incoming", point.incoming, at: point.wrappedValue.position, sign: -1)
            handle("Outgoing", point.outgoing, at: point.wrappedValue.position, sign: 1)
        }
        if curve.basis == .nurbs { TextField("Weight", value: point.weight, format: .number) }
        if showBevel && !curve.fill { TextField("Radius factor", value: point.radius, format: .number) }
        TextField("Tilt (radians)", value: point.tilt, format: .number)
    }

    @ViewBuilder private func handle(_ label: String, _ value: Binding<SIMD3<Double>?>, at p: SIMD3<Double>, sign: Double) -> some View {
        Toggle("\(label) handle", isOn: Binding(get: { value.wrappedValue != nil }, set: {
            value.wrappedValue = $0 ? p + SIMD3(sign * 0.1, 0, 0) : nil
        }))
        if let unwrapped = Binding(value) { vector(label, unwrapped) }
    }

    private func insertPoint() {
        let i = pointIndex
        let a = curve.points[i].position
        let b = i + 1 < curve.points.count || curve.cyclic
            ? curve.points[(i + 1) % curve.points.count].position
            : a + (a - curve.points[i - 1].position)
        curve.points.insert(CurvePoint((a + b) / 2), at: i + 1)
        pointIndex += 1
    }
}

private struct LoftControls: View {
    @Binding var loft: LoftSource
    let snapshot: DocumentSnapshot
    @State private var index = 0
    @State private var delta = SIMD3<Double>(0, 0, 1)

    var body: some View {
        Section("Loft") {
            Stepper("Intervals   \(loft.intervals)", value: $loft.intervals, in: 3...2048)
            Toggle("Cap ends", isOn: $loft.capEnds)
            Stepper("Section \(index + 1) of \(loft.sections.count)", value: $index, in: 0...(loft.sections.count - 1))
            Menu("Replace with curve shape") {
                Button("Circle") { loft.sections[index] = .circle() }
                ForEach(snapshot.geometrySources.keys.sorted(), id: \.self) { id in
                    if case .curve(let path) = snapshot.geometrySources[id] {
                        Button(snapshot.meshNames[id] ?? id.uuidString) { loft.sections[index] = path }
                    }
                }
            }
            LabeledContent("Offset (m)") {
                HStack {
                    TextField("X", value: $delta.x, format: .number)
                    TextField("Y", value: $delta.y, format: .number)
                    TextField("Z", value: $delta.z, format: .number)
                }
                .labelsHidden()
            }
            HStack {
                Button("Move") { loft.sections[index] = loft.sections[index].translated(by: delta) }
                Button("Insert Copy") {
                    let copy = loft.sections[index].translated(by: delta)
                    loft.sections.insert(copy, at: index + 1)
                    index += 1
                }.disabled(loft.sections.count >= 128)
                Button("Remove") {
                    let old = index
                    index = max(0, index - 1)
                    loft.sections.remove(at: old)
                }.disabled(loft.sections.count <= 2)
            }
        }
        if loft.sections.indices.contains(index) {
            CurveControls(curve: $loft.sections[index], showBevel: false).id(index)
        }
    }
}

@MainActor
private func vector(_ label: String, _ value: Binding<SIMD3<Double>>) -> some View {
    LabeledContent(label) {
        HStack {
            TextField("X", value: value.x, format: .number)
            TextField("Y", value: value.y, format: .number)
            TextField("Z", value: value.z, format: .number)
        }
        .labelsHidden()
    }
}

private struct VolumeControls: View {
    @Binding var volume: VolumeSource
    @State private var cell = SIMD3<Int>.zero

    private var sample: Binding<Int> {
        let shape = volume.dimensions
        let i = volume.density.startIndex + cell.x + shape.x * (cell.y + shape.y * cell.z)
        return Binding(get: { Int(volume.density[i]) }, set: { volume.density[i] = UInt8(clamping: $0) })
    }

    var body: some View {
        Section("Density isosurface") {
            TextField("Threshold (0–1)", value: $volume.threshold, format: .number)
            vector("Origin (m)", $volume.origin)
            vector("Spacing (m)", $volume.spacing)
        }
        Section("Sample") {
            Stepper("X   \(cell.x)", value: $cell.x, in: 0...(volume.dimensions.x - 1))
            Stepper("Y   \(cell.y)", value: $cell.y, in: 0...(volume.dimensions.y - 1))
            Stepper("Z   \(cell.z)", value: $cell.z, in: 0...(volume.dimensions.z - 1))
            TextField("Density (0–255)", value: sample, format: .number)
        }
    }
}

private struct MetaballControls: View {
    @Binding var field: MetaballSource
    @State private var index = 0

    var body: some View {
        Section("Metaballs") {
            TextField("Threshold", value: $field.threshold, format: .number)
            Stepper("Resolution   \(field.resolution)", value: $field.resolution, in: 8...96)
        }
        Section("Element") {
            Stepper("Element \(index + 1) of \(field.elements.count)", value: $index, in: 0...(field.elements.count - 1))
            if field.elements.indices.contains(index) {
                vector("Center (m)", $field.elements[index].center)
                TextField("Radius (m)", value: $field.elements[index].radius, format: .number)
                TextField("Strength", value: $field.elements[index].strength, format: .number)
            }
            Text("Negative strength removes density from other elements.").foregroundStyle(.secondary)
            HStack {
                Button("Duplicate") {
                    var element = field.elements[index]
                    element.center.x += element.radius
                    field.elements.append(element)
                    index = field.elements.count - 1
                }.disabled(field.elements.count >= 64)
                Button("Remove") {
                    let old = index
                    index = max(0, index - 1)
                    field.elements.remove(at: old)
                }.disabled(field.elements.count <= 1)
            }
        }
    }
}

struct FollowCurveControls: View {
    let name: String
    let speed: Double
    let phase: Double
    let align: Bool
    let update: (Double, Double, Bool) -> Void

    var body: some View {
        Text(name).font(.caption)
        TextField("Cycles/s", value: Binding(get: { speed }, set: { update($0, phase, align) }), format: .number)
        TextField("Offset", value: Binding(get: { phase }, set: { update(speed, $0, align) }), format: .number)
        Toggle("Align to tangent", isOn: Binding(get: { align }, set: { update(speed, phase, $0) }))
    }
}
