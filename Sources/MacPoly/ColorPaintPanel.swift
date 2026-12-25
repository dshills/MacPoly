import PolyCore
import SwiftUI
import simd

/// Chooses what the Paint page works on: images over the shape, or colors that the shape carries itself.
struct PaintKindPicker: View {
    let editor: DocumentEditorState

    var body: some View {
        Picker("Paint", selection: Binding(get: { editor.colorPaint.isChosen }, set: { editor.colorPaint.choose($0, in: editor) })) {
            Text("On Images").tag(false)
            Text("On Points and Faces").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden()
        .help("Images hold fine detail and need an unwrapped shape. Points and faces need neither, which suits low-poly game models.")
        .accessibilityLabel("What to paint on")
        .accessibilityIdentifier("macpoly.paint.kind")
    }
}

/// Painting the colors of points and faces: the tool, the brush, the color and the layers.
struct ColorPaintPanel: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    @Bindable var paint: ColorPaintTool
    @State private var renaming: UInt32?
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    /// Colors that go well together on small models. sRGB.
    static let ready: [(name: String, color: SIMD3<Double>)] = [
        ("Coral", [0.93, 0.42, 0.34]), ("Amber", [0.96, 0.69, 0.26]), ("Sand", [0.90, 0.80, 0.62]), ("Moss", [0.45, 0.60, 0.32]),
        ("Pine", [0.16, 0.38, 0.33]), ("Lagoon", [0.20, 0.62, 0.68]), ("Dusk", [0.24, 0.34, 0.58]), ("Plum", [0.50, 0.29, 0.50]),
        ("Bark", [0.42, 0.28, 0.20]), ("Clay", [0.70, 0.47, 0.35]), ("Slate", [0.36, 0.41, 0.47]), ("Snow", [0.94, 0.95, 0.96])
    ]

    private var mesh: MeshHandle? { editor.activeMeshHandle }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if hasLines { targetPicker }
            tools
            brushSection
            if paint.paintsLines {
                if paint.mode == .paint { lineSection }
            } else if paint.mode == .paint {
                colorSection
                PaletteSection(editor: editor, place: .paint)
            }
            if !paint.paintsLines { layerSection }
        }
        .onAppear { paint.followPalette(editor) }
        .onChange(of: hasLines, initial: true) { _, has in if !has { paint.paintsLines = false } }
        .onChange(of: editor.snapshot.palettes) { paint.followPalette(editor) }
    }

    // MARK: Line weight

    /// Ink lines come from materials with the anime look.
    private var hasLines: Bool {
        let scene = editor.snapshot
        return paint.objects(editor).contains { id in
            scene.objects[id]?.kind.meshData?.materialSlots.contains { $0.flatMap { scene.materials[$0]?.anime?.line ?? 0 } ?? 0 > 0 } == true
        }
    }

    private var targetPicker: some View {
        Picker("Paint", selection: $paint.paintsLines) {
            Text("Color").tag(false)
            Text("Line Weight").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden()
        .help("Line Weight sets how heavy the ink lines are at each place. The color stays as it is.")
        .accessibilityLabel("Paint color or line weight")
        .accessibilityIdentifier("macpoly.colors.target")
    }

    private var lineSection: some View {
        StudioSection("Line Weight", systemImage: "scribble.variable", open: true, identifier: "macpoly.colors.lines") {
            percent("Weight", paint.lineWeight, "lineWeight") { paint.lineWeight = $0 }
            StudioHint("0% takes the lines away. 100% leaves them as the material draws them.")
            HStack {
                Button("Fill All") { paint.fill(editor: editor) }
                    .accessibilityIdentifier("macpoly.colors.lines.fill")
                Button("Fill Selected Faces") { paint.fill(faces: paint.selectedFaces(editor), editor: editor) }
                    .disabled(paint.selectedFaces(editor).isEmpty)
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Color the Shape Itself").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            if let problem = paint.problem { StudioHint(problem) }
            else {
                let count = paint.objects(editor).count
                StudioHint(count > 1 ? "Drag over the \(count) selected shapes to paint them together. No images or unwrapping needed."
                    : "Drag on the shape to paint. No images or unwrapping needed. Option-click takes a color from the shape.")
                if let note = paint.note { StudioHint(note) }
            }
            HStack {
                Toggle("Brush is on", isOn: Binding(get: { paint.isOn }, set: { editor.setTexturePaintMode($0) }))
                    .toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("macpoly.colors.on")
                Spacer()
                if paint.isPreparing {
                    ProgressView().controlSize(.small).accessibilityLabel("Preparing the shape")
                    StudioHint("Getting ready")
                }
            }
        }
        .padding(.horizontal, 2).padding(.vertical, 4)
    }

    // MARK: Tools

    private static let modes: [(mode: ColorBrush.Mode, title: String, symbol: String, help: String)] = [
        (.paint, "Paint", "paintbrush.pointed", "Puts down color"),
        (.erase, "Erase", "eraser", "Brings back the color from before you painted"),
        (.smooth, "Smooth", "drop", "Blends neighboring colors")
    ]

    private var tools: some View {
        HStack(spacing: 4) {
            ForEach(Self.modes, id: \.mode) { item in
                let chosen = paint.mode == item.mode
                Button { paint.mode = item.mode } label: {
                    VStack(spacing: 3) {
                        Image(systemName: item.symbol).font(.system(size: 14, weight: .medium)).frame(height: 18)
                        Text(item.title).font(.system(size: 11, weight: chosen ? .semibold : .medium)).lineLimit(1)
                    }
                    .foregroundStyle(chosen ? colors.onAccent : Color.primary.opacity(0.85))
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(chosen ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(0.05)), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.help)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("macpoly.colors.tool.\(item.mode.rawValue)")
            }
        }
    }

    // MARK: Brush

    private var brushSection: some View {
        StudioSection("Brush", systemImage: "paintbrush.pointed", open: true, identifier: "macpoly.colors.brush") {
            if paint.mode != .smooth {
                Picker("Covers", selection: $paint.wholeFaces) {
                    Text("Whole Faces").tag(true)
                    Text("Points, Softly").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden()
                .help("Whole Faces keeps each face one flat color. Points, Softly lets colors run into each other.")
                .accessibilityLabel("What the brush covers")
                .accessibilityIdentifier("macpoly.colors.covers")
            }
            // Equal ratios give small sizes the most precision.
            let low = paint.reach / 1000, ratio = log(1000.0)
            StudioSlider(title: "Size", value: log(max(low, min(paint.reach, paint.radius)) / low) / ratio, range: 0...1,
                         format: { _ in WearSection.length(paint.radius * 2) }) { paint.radius = low * exp($0 * ratio) }
                .help("The bracket keys change it too")
                .accessibilityIdentifier("macpoly.colors.size")
            percent("Strength", paint.strength, "strength") { paint.strength = $0 }
            if !paint.wholeFaces || paint.mode == .smooth { percent("Soft edge", paint.softness, "softness") { paint.softness = $0 } }
            Toggle("Mirror left and right", isOn: $paint.isMirrored)
                .help("Paints the other side of the shape too, across its own X axis")
                .accessibilityIdentifier("macpoly.colors.mirror")
            Toggle("Only selected faces", isOn: $paint.onlySelectedFaces)
                .help("Paint stays on the faces you selected in Edit mode")
                .accessibilityIdentifier("macpoly.colors.onlySelected")
            if paint.onlySelectedFaces {
                let count = paint.selectedFaces(editor).count
                StudioHint(count == 0 ? "No faces are selected. Select some in Edit mode first." : count == 1 ? "Paint stays on 1 face." : "Paint stays on \(count.formatted()) faces.")
            }
        }
    }

    private func percent(_ title: String, _ value: Double, _ name: String, change: @escaping @MainActor (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }, change: change)
            .accessibilityIdentifier("macpoly.colors.\(name)")
    }

    // MARK: Color

    private var colorSection: some View {
        StudioSection("Color", systemImage: "circle.lefthalf.filled", open: true, identifier: "macpoly.colors.color") {
            ColorPicker("Paint with", selection: Binding(get: { Color(.sRGB, red: paint.color.x, green: paint.color.y, blue: paint.color.z) }, set: { color in
                guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                paint.color = simd_clamp(SIMD3(c.redComponent, c.greenComponent, c.blueComponent), .zero, .one)
            }), supportsOpacity: false)
            .accessibilityIdentifier("macpoly.colors.color.picker")
            if editor.snapshot.palette == nil { swatches(Self.ready.map { ($0.name, $0.color) }, "ready") }
            if !paint.used.isEmpty, !paint.objects(editor).isEmpty {
                StudioCaption("On This Shape")
                swatches(paint.used.enumerated().map { ("Color \($0.offset + 1)", $0.element) }, "used")
            }
            HStack {
                Button("Fill All") { paint.fill(editor: editor) }
                    .help("Gives the selected shapes this color")
                    .accessibilityIdentifier("macpoly.colors.fill")
                Button("Fill Selected Faces") { paint.fill(faces: paint.selectedFaces(editor), editor: editor) }
                    .disabled(paint.selectedFaces(editor).isEmpty)
                    .help("Gives the faces you selected in Edit mode this color")
                    .accessibilityIdentifier("macpoly.colors.fillFaces")
            }
            .controlSize(.small)
            .disabled(paint.objects(editor).isEmpty || paint.problem != nil)
        }
    }

    private func swatches(_ list: [(String, SIMD3<Double>)], _ group: String) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 5) {
            ForEach(Array(list.enumerated()), id: \.offset) { index, item in
                let chosen = simd_distance(paint.color, item.1) < 0.01
                Button { paint.color = item.1 } label: {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(.sRGB, red: item.1.x, green: item.1.y, blue: item.1.z)).frame(height: 24)
                        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(chosen ? colors.accent : Color.primary.opacity(0.15), lineWidth: chosen ? 2.5 : 1) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.0).accessibilityLabel(item.0).accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("macpoly.colors.\(group).\(index)")
            }
        }
    }

    // MARK: Layers

    private var layerSection: some View {
        let layers = mesh?.colorLayers ?? []
        return StudioSection("Color Layers", systemImage: "square.3.layers.3d", count: layers.isEmpty ? nil : layers.count, open: true, identifier: "macpoly.colors.layers") {
            Button {
                paint.edit("Add Color Layer", editor: editor) { mesh in
                    let taken = Set(layers.map(\.name))
                    let name = layers.isEmpty ? ColorStroke.layerName : (2...).lazy.map { "Color \($0)" }.first { !taken.contains($0) }!
                    let next = try mesh.addingColorLayer(name: name), id = next.colorLayers.last!.id
                    return try next.activatingColorLayer(id).settingRenderColorLayer(id)
                }
            } label: { Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(mesh?.canAddColorLayer != true || paint.problem != nil)
                .help(mesh?.canAddColorLayer == false ? "This shape has no room for more color layers" : "Add an empty layer").accessibilityLabel("Add a color layer")
                .accessibilityIdentifier("macpoly.colors.layer.add")
        } content: {
            if layers.isEmpty { StudioHint("Your first stroke makes a layer. Colors are saved with the shape and exported to GLB and FBX.") }
            else {
                VStack(spacing: 3) { ForEach(layers) { row($0) } }
                if layers.count > 1 { StudioHint("The chosen layer is the one you paint on. It also comes first in exports.") }
            }
        }
    }

    private func row(_ layer: MeshLayerInfo) -> some View {
        HStack(spacing: 6) {
            if renaming == layer.id {
                TextField("Layer name", text: $newName).textFieldStyle(.roundedBorder).controlSize(.small).focused($nameFocused)
                    .onSubmit { rename(layer) }
                    .onChange(of: nameFocused) { _, now in if !now { rename(layer) } }
            } else {
                Button {
                    if !layer.active || !layer.render {
                        paint.edit("Choose Color Layer", editor: editor) { try $0.activatingColorLayer(layer.id).settingRenderColorLayer(layer.id) }
                    }
                } label: {
                    HStack { Text(layer.name).fontWeight(layer.active ? .semibold : .regular).lineLimit(1); Spacer(minLength: 4) }
                        .frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(layer.active ? .isSelected : [])
                .accessibilityIdentifier("macpoly.colors.layer.\(layer.name)")
            }
            Menu {
                Button("Rename") { newName = layer.name; renaming = layer.id; nameFocused = true }
                Button("Delete", role: .destructive) { paint.removeLayer(layer.id, editor: editor) }
            } label: { Image(systemName: "ellipsis").frame(width: 22, height: 22) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More for this layer").accessibilityLabel("More for \(layer.name)")
        }
        .padding(.horizontal, 6)
        .background(layer.active ? colors.accent.opacity(0.18) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .disabled(paint.problem != nil)
    }

    private func rename(_ layer: MeshLayerInfo) {
        guard renaming == layer.id else { return }
        renaming = nil
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != layer.name { paint.edit("Rename Color Layer", editor: editor) { try $0.renamingLayer(layer.id, color: true, name: name) } }
    }
}
