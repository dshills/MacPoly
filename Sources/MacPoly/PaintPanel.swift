import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI
import simd

/// Everything about painting: what is in the way, the tool, the brush, what it puts down, and the layers.
struct PaintPanel: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    @Bindable var paint: PaintTool
    @State private var renaming: UUID?
    @State private var newName = ""
    @FocusState private var nameFocused: Bool

    private var object: SceneObject? { editor.activeObject.flatMap { $0.kind.meshData == nil ? nil : $0 } }
    private var isLocked: Bool { object.map { editor.snapshot.effectiveLocked(objectID: $0.id) } ?? false }
    private var isBusy: Bool { paint.isWorking }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if paint.isOn, object != nil { notices }
            toolSection
            if paint.tool.isStroke { brushSection }
            if paint.tool != .erase || !paint.paintsMask { channelSection }
            layerSection
            pictureSection
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paint on the Object").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            StudioHint(object == nil ? "Select a shape first." : isLocked ? "‘\(object?.name ?? "")’ is locked. Unlock it in the scene panel first."
                : "Drag on the shape to paint. Hold Option and drag to look around.")
            HStack {
                Toggle("Brush is on", isOn: Binding(get: { paint.isOn }, set: { editor.setTexturePaintMode($0) }))
                    .toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("macpoly.materials.paintOn3DMeshToggle")
                Spacer()
                if isBusy {
                    ProgressView().controlSize(.small).accessibilityLabel("Working on the paint")
                    Button("Stop") { paint.cancelWork() }.controlSize(.small)
                        .help("Stops and changes nothing")
                        .accessibilityIdentifier("macpoly.paint.stop")
                } else if paint.isPreparing {
                    ProgressView().controlSize(.small).accessibilityLabel("Preparing the surface")
                    StudioHint("Getting ready")
                }
            }
        }
        .padding(.horizontal, 2).padding(.vertical, 4)
    }

    // MARK: Notices

    @ViewBuilder
    private var notices: some View {
        if let problem = paint.problem ?? paint.inspection?.obstacle {
            card("Cannot paint here", "exclamationmark.triangle.fill", problem, warns: true) {}
        } else if let look = paint.inspection {
            if !look.sharing.isEmpty {
                let count = look.sharing.count
                card("Shared material", "link", (count == 1 ? "1 other object shows this material, so paint appears there too." : "\(count) other objects show this material, so paint appears on them too.")
                     + (isHeldBySharing ? " Make a copy for this object first." : "")) {
                    Button("Make Its Own") { paint.makeOwnMaterial() }
                        .help("Gives this object a copy of the material")
                        .accessibilityIdentifier("macpoly.paint.makeOwn")
                }
            }
            switch look.layout {
            case .needsUnwrap(let reason):
                card("Unwrap needed", "square.grid.3x3.square", "\(reason) Paint is stored in images, so each part needs its own place.") { unwrapButton(prominent: true) }
            case .blocked(let reason):
                card("Cannot paint here", "exclamationmark.triangle.fill", reason, warns: true) {}
            case .shared(let reason):
                card(look.tiles.count > 1 ? "Several UV squares" : "Shared places", "square.on.square", reason) {
                    if paint.stack == nil {
                        if look.tiles.count > 1 {
                            Button("Use Separate Images") { paint.setUp(unwrap: false, separateTiles: true) }
                                .disabled(setupIsShared)
                                .help(setupIsShared ? "Choose Make Its Own first. Other objects show this material." : "Gives each UV square an image of its own (UDIM)")
                                .accessibilityIdentifier("macpoly.paint.separateTiles")
                        } else { unwrapButton(prominent: false) }
                    }
                }
            case .good: EmptyView()
            }
            if let reason = look.needsImages, case .needsUnwrap = look.layout {} else if let reason = look.needsImages {
                card("Made with nodes or several UV maps", "point.3.connected.trianglepath.dotted", "\(reason) Removing all layers brings it back exactly.") {
                    Button("Turn into Images") { paint.setUp(unwrap: false) }
                        .buttonStyle(.studioPrimary).controlSize(.small)
                        .disabled(setupIsShared)
                        .help(setupIsShared ? "Choose Make Its Own first. Other objects show this material." : "Bakes the look of the material at \(paint.newSize) pixels, then adds a paint layer")
                        .accessibilityIdentifier("macpoly.paint.bake")
                }
            }
            if object?.surfaceWear?.isShown == true {
                card("Wear and dirt", "circle.hexagongrid", "Paint goes below the wear, so the wear is hidden while the brush is on. Update the wear under Materials when you finish.") {}
            }
        }
    }

    /// Setup that changes images or the UV map would not fit the other objects.
    private var isHeldBySharing: Bool {
        guard let look = paint.inspection, !look.sharing.isEmpty, paint.stack == nil else { return false }
        if case .needsUnwrap = look.layout { return true }
        return look.needsImages != nil
    }
    private var setupIsShared: Bool { paint.inspection?.sharing.isEmpty == false }

    private func unwrapButton(prominent: Bool) -> some View {
        Group {
            if prominent { Button("Unwrap") { paint.setUp(unwrap: true) }.buttonStyle(.studioPrimary) } else { Button("Unwrap") { paint.setUp(unwrap: true) } }
        }
        .controlSize(.small)
        .disabled(setupIsShared)
        .help(setupIsShared ? "Choose Make Its Own first. Other objects show this material." : "Gives every face its own place. Images already on the object stay where they are.")
        .accessibilityIdentifier("macpoly.paint.unwrap")
    }

    private func card(_ title: String, _ symbol: String, _ text: String, warns: Bool = false, @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.system(size: 12, weight: .semibold))
            StudioHint(text)
            action().disabled(isLocked || isBusy)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(warns ? Color.orange.opacity(0.14) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: Tools

    private static let tools: [(tool: PaintTool.Tool, title: String, symbol: String, help: String)] = [
        (.brush, "Brush", "paintbrush.pointed", "Puts down color and finish"),
        (.erase, "Erase", "eraser", "Takes paint off this layer"),
        (.smear, "Smear", "hand.draw", "Drags the paint of this layer along"),
        (.blur, "Blur", "drop", "Softens the paint of this layer"),
        (.clone, "Clone", "square.on.square", "Copies another place. Option-click picks it."),
        (.fill, "Fill", "drop.fill", "Click to fill a whole part"),
        (.gradient, "Gradient", "square.bottomhalf.filled", "Drag from the start to the end")
    ]

    private var toolSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(Self.tools, id: \.tool) { item in
                    let chosen = paint.tool == item.tool
                    Button { paint.tool = item.tool } label: {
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
                    .accessibilityIdentifier("macpoly.paint.tool.\(item.tool.rawValue)")
                }
            }
            switch paint.tool {
            case .clone: StudioHint(paint.cloneMark == nil ? "Option-click the place to copy from, then paint." : "Copies from the marked place. Option-click to pick another.")
            case .smear, .blur: StudioHint("Works on the paint of the chosen layer.")
            case .fill, .gradient: fillOptions
            default: EmptyView()
            }
        }
    }

    @ViewBuilder
    private var fillOptions: some View {
        Picker("Where", selection: $paint.reach) {
            Text("Whole object").tag(PaintTool.Reach.object)
            Text("Selected faces").tag(PaintTool.Reach.faces)
            Text("One UV piece").tag(PaintTool.Reach.island)
            Text("Similar color").tag(PaintTool.Reach.similar)
        }
        .accessibilityIdentifier("macpoly.paint.reach")
        if paint.reach == .faces {
            let count = paint.selectedFaces.count
            StudioHint(count == 0 ? PaintTool.noFaces : count == 1 ? "Fills the face you selected in Edit mode." : "Fills the \(count) faces you selected in Edit mode.")
        }
        if paint.reach == .similar {
            percent("Tolerance", paint.tolerance, "tolerance") { paint.tolerance = $0 }.help("How different a neighbor may look and still be filled")
        }
        percent("Strength", paint.brush.strength, "strength") { paint.brush.strength = $0 }
        if paint.tool == .gradient {
            Picker("Shape", selection: $paint.gradientIsRadial) {
                Text("Straight").tag(false)
                Text("Round").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("macpoly.paint.gradientShape")
            Toggle("Fade out at the end", isOn: $paint.gradientFades).accessibilityIdentifier("macpoly.paint.gradientFades")
            if !paint.gradientFades, !paint.paintsMask {
                colorPicker("End color", $paint.gradientColor).accessibilityIdentifier("macpoly.paint.gradientColor")
            }
            StudioHint("Drag on the object from the start of the gradient to its end.")
        } else { StudioHint("Click the object to fill.") }
    }

    // MARK: Brush

    private var brushSection: some View {
        StudioSection("Brush", systemImage: "paintbrush.pointed", open: true, identifier: "macpoly.materials.texturePaint") {
            sizeControls
            percent("Strength", paint.brush.strength, "strength") { paint.brush.strength = $0 }
            if paint.tip == .builtIn(.round) { percent("Hard edge", paint.brush.hardness, "hardness") { paint.brush.hardness = $0 } }
            StudioCaption("Tip")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(PaintTip.allCases) { tip in
                    tipTile(tip.displayName, PaintImages.tip(tip), chosen: paint.tip == .builtIn(tip)) {
                        paint.tip = .builtIn(tip)
                        paint.brush.followsStroke = tip.followsStroke
                        paint.brush.hardness = tip.hardness
                    }
                    .accessibilityIdentifier("macpoly.paint.tip.\(tip.rawValue)")
                }
                tipTile("Picture", isPicture ? tipPicture : nil, chosen: isPicture) {
                    if let (picture, _) = PaintTool.loadPicture(for: editor) { paint.tip = .picture(picture) }
                }
                .help("Use a PNG or JPEG as the tip. Bright places paint, dark places do not.")
                .accessibilityIdentifier("macpoly.paint.tip.picture")
            }
            Toggle("Mirror left and right", isOn: $paint.brush.mirrors)
                .help("Paints the other side of the object too, across its own X axis")
                .accessibilityIdentifier("macpoly.paint.mirror")
            DisclosureGroup("More Brush Options") {
                VStack(alignment: .leading, spacing: 8) {
                    percent("Spacing", paint.brush.spacing, "spacing", range: 0.02...2) { paint.brush.spacing = $0 }.help("Distance between dabs, compared to the brush width")
                    percent("Scatter", paint.brush.scatter, "scatter", range: 0...2) { paint.brush.scatter = $0 }.help("How far dabs stray from the line")
                    StudioSlider(title: "Turn", value: paint.brush.angle, range: -180...180, format: { "\(Int($0.rounded()))°" }) { paint.brush.angle = $0 }
                        .accessibilityIdentifier("macpoly.paint.angle")
                    Toggle("Turn along the stroke", isOn: $paint.brush.followsStroke).accessibilityIdentifier("macpoly.paint.follow")
                    Toggle("Turn at random", isOn: $paint.brush.randomAngle).accessibilityIdentifier("macpoly.paint.randomAngle")
                    Toggle("Build up while passing again", isOn: $paint.brush.buildsUp).accessibilityIdentifier("macpoly.paint.buildUp")
                    Toggle("Pen pressure changes size", isOn: $paint.brush.pressureSizes).accessibilityIdentifier("macpoly.paint.pressureSize")
                    Toggle("Pen pressure changes strength", isOn: $paint.brush.pressureStrengthens).accessibilityIdentifier("macpoly.paint.pressureStrength")
                }
                .padding(.top, 6)
            }
            .accessibilityIdentifier("macpoly.paint.moreBrush")
        }
    }

    private var isPicture: Bool { if case .picture = paint.tip { true } else { false } }
    private var tipPicture: NSImage? { if case .picture(let p) = paint.tip { PaintImages.mask(p) } else { nil } }

    @ViewBuilder
    private var sizeControls: some View {
        let onScreen = paint.brush.sizing == .screen
        // Equal ratios give small sizes the most precision.
        let low = onScreen ? 1.0 : 0.001, high = onScreen ? 400.0 : 10.0
        StudioSlider(title: "Size", value: log(min(high, max(low, paint.brush.radius)) / low) / log(high / low), range: 0...1,
                     format: { _ in onScreen ? "\(Int((paint.brush.radius * 2).rounded())) pt" : WearSection.length(paint.brush.radius * 2) }) {
            paint.brush.radius = low * pow(high / low, $0)
        }
        .accessibilityIdentifier("macpoly.paint.size")
        Picker("Measured", selection: Binding(get: { paint.brush.sizing }, set: { sizing in
            guard sizing != paint.brush.sizing else { return }
            // A sensible start in the other unit.
            paint.brush.radius = sizing == .screen ? 40 : max(0.005, (editor.activeMeshHandle?.bounds).map { simd_reduce_max($0.max - $0.min) * 0.05 } ?? 0.1)
            paint.brush.sizing = sizing
        })) {
            Text("On Screen").tag(PaintBrush.Sizing.screen)
            Text("On the Object").tag(PaintBrush.Sizing.scene)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Brush size is measured")
        .help("On Screen paints finer when you zoom in. On the Object keeps one real width.")
        .accessibilityIdentifier("macpoly.paint.sizing")
    }

    private func tipTile(_ name: String, _ image: NSImage?, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Group {
                    if let image { Image(nsImage: image).resizable().interpolation(.medium).renderingMode(.template).foregroundStyle(.primary) }
                    else { Image(systemName: "photo.badge.plus").font(.system(size: 14)) }
                }
                .frame(width: 30, height: 30)
                .padding(5)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(chosen ? colors.accent : Color.primary.opacity(0.07), lineWidth: chosen ? 2.5 : 1) }
                Text(name).font(.system(size: 10, weight: chosen ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("\(name) tip")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    // MARK: Channels

    private var channelSection: some View {
        StudioSection("What It Paints", systemImage: "circle.lefthalf.filled", open: true, identifier: "macpoly.paint.channels") {
            if paint.paintsMask {
                percent("Show layer", paint.maskValue, "mask") { paint.maskValue = $0 }
                StudioHint("Painting on the mask. 0 hides the layer there, 100 shows it.")
            } else {
                if paint.tool == .brush || paint.tool.isStroke == false {
                    channel("Color", "color", $paint.usesColor) {
                        colorPicker("", $paint.color).labelsHidden().accessibilityLabel("Paint color").accessibilityIdentifier("macpoly.paint.color")
                    }
                    if paint.usesColor, paint.tool == .brush {
                        HStack {
                            Button(paint.texture == nil ? "Paint with a Picture…" : "Change Picture…") { if let (picture, _) = PaintTool.loadPicture(for: editor) { paint.texture = picture } }
                                .help("Each dab shows the picture in place of the color")
                                .accessibilityIdentifier("macpoly.paint.texture")
                            if let texture = paint.texture {
                                Text(texture.name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                                Button { paint.texture = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                                    .help("Paint with the color again").accessibilityLabel("Remove the picture")
                            }
                        }
                        .controlSize(.small)
                    }
                    valueChannel("Roughness", "roughness", $paint.usesRoughness, $paint.roughness, help: "0 is a mirror. 100 is chalk.")
                    valueChannel("Metal", "metal", $paint.usesMetalness, $paint.metalness, help: "0 is plastic, wood or stone. 100 is bare metal.")
                    valueChannel("Height", "height", $paint.usesHeight, $paint.height, help: "50 is level, above rises, below sinks. Shows as bumps.")
                        .disabled(paint.stack?.heightProblem != nil)
                } else {
                    StudioHint("The tool changes the channels that are on.")
                    Toggle("Color", isOn: $paint.usesColor)
                    Toggle("Roughness", isOn: $paint.usesRoughness)
                    Toggle("Metal", isOn: $paint.usesMetalness)
                    Toggle("Height", isOn: $paint.usesHeight).disabled(paint.stack?.heightProblem != nil)
                }
                if let reason = paint.stack?.heightProblem { StudioHint(reason) }
                if paint.values.isEmpty { StudioHint("Turn on at least one channel to paint.") }
                if paint.usesHeight, let bump = paint.stack?.bump {
                    StudioSlider(title: "Bump height", value: (paint.draftBump ?? bump) / PaintStack.bumps.upperBound, range: 0...1,
                                 format: { "\(Int(($0 * 100).rounded()))%" }) { paint.setBump($0 * PaintStack.bumps.upperBound) }
                        .help("How strongly height shows, for all layers of this material")
                        .accessibilityIdentifier("macpoly.paint.bump")
                }
            }
        }
    }

    private func channel(_ title: String, _ name: String, _ on: Binding<Bool>, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Toggle(title, isOn: on).accessibilityIdentifier("macpoly.paint.uses.\(name)")
            Spacer()
            if on.wrappedValue { control() }
        }
    }

    private func valueChannel(_ title: String, _ name: String, _ on: Binding<Bool>, _ value: Binding<Double>, help: String) -> some View {
        HStack(spacing: 8) {
            Toggle(title, isOn: on).frame(width: 92, alignment: .leading).accessibilityIdentifier("macpoly.paint.uses.\(name)")
            Slider(value: value, in: 0...1).controlSize(.small).disabled(!on.wrappedValue)
                .accessibilityLabel("\(title) value").accessibilityIdentifier("macpoly.paint.\(name)")
            Text("\(Int((value.wrappedValue * 100).rounded()))").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
        }
        .help(help)
    }

    private func colorPicker(_ title: String, _ value: Binding<SIMD3<Double>>) -> some View {
        ColorPicker(title, selection: Binding(get: { Color(.sRGB, red: value.wrappedValue.x, green: value.wrappedValue.y, blue: value.wrappedValue.z) }, set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            value.wrappedValue = simd_clamp(SIMD3(c.redComponent, c.greenComponent, c.blueComponent), .zero, .one)
        }), supportsOpacity: false)
    }

    private func percent(_ title: String, _ value: Double, _ name: String, range: ClosedRange<Double> = 0...1, change: @escaping @MainActor (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: range, format: { "\(Int(($0 * 100).rounded()))%" }, change: change)
            .accessibilityIdentifier("macpoly.paint.\(name)")
    }

    // MARK: Layers

    private var canEditLayers: Bool {
        guard object != nil, !isLocked, !isBusy, paint.isOn, let look = paint.inspection, look.obstacle == nil, look.needsImages == nil else { return false }
        switch look.layout { case .good, .shared: return true; default: return false }
    }

    private var layerSection: some View {
        let stack = paint.stack, chosen = paint.layer
        return StudioSection("Layers", systemImage: "square.3.layers.3d", count: stack?.layers.count, open: true, identifier: "macpoly.paint.layers") {
            Button { paint.edit(.add(PaintLayer(name: nextName(stack)), above: chosen?.id)) } label: { Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .buttonStyle(.plain).disabled(!canEditLayers)
                .help("Add a layer").accessibilityLabel("Add a layer").accessibilityIdentifier("macpoly.paint.layer.add")
        } content: {
            if let stack, !stack.layers.isEmpty {
                VStack(spacing: 3) { ForEach(stack.layers.reversed()) { row($0, in: stack, chosen: $0.id == chosen?.id) } }
                if let chosen { settings(chosen) }
                Divider()
                HStack {
                    Button("Flatten") { paint.removeAll(keepingMaps: true) }
                        .help("Keeps the look as ordinary images and lets the layers go. Undo brings them back.")
                        .accessibilityIdentifier("macpoly.paint.flatten")
                    Button("Remove All") { paint.removeAll(keepingMaps: false) }
                        .help("Puts the original material back exactly as it was")
                        .accessibilityIdentifier("macpoly.paint.removeAll")
                    Spacer()
                    Text("\(stack.width) × \(stack.height)\(stack.isTiled ? ", \(stack.tiles.count) squares" : "")").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .controlSize(.small)
                .disabled(isLocked || isBusy)
            } else {
                StudioHint("Your first stroke makes a layer. The original material stays below and can come back at any time.")
                Picker("Image size", selection: Binding(get: { paint.newSize }, set: { paint.newSize = $0; paint.sizeChanged() })) {
                    ForEach(PaintStack.sizes, id: \.self) { Text("\(String($0)) px").tag($0) }
                }
                .help("Size of new images. A material that has images keeps their size.")
                .accessibilityIdentifier("macpoly.paint.newSize")
            }
        }
    }

    private func nextName(_ stack: PaintStack?) -> String {
        let taken = Set(stack?.layers.map(\.name) ?? [])
        return (1...).lazy.map { "Layer \($0)" }.first { !taken.contains($0) } ?? "Layer"
    }

    private func row(_ layer: PaintLayer, in stack: PaintStack, chosen: Bool) -> some View {
        let index = stack.index(of: layer.id) ?? 0
        return HStack(spacing: 6) {
            Button { paint.edit(.change(layer.id, isVisible: !layer.isVisible)) } label: {
                Image(systemName: layer.isVisible ? "eye" : "eye.slash").font(.system(size: 11.5)).foregroundStyle(layer.isVisible ? .primary : .tertiary)
                    .frame(width: 22, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(layer.isVisible ? "Hide this layer" : "Show this layer")
            .accessibilityLabel(layer.isVisible ? "Hide \(layer.name)" : "Show \(layer.name)")
            if renaming == layer.id {
                TextField("Layer name", text: $newName).textFieldStyle(.roundedBorder).controlSize(.small).focused($nameFocused)
                    .onSubmit { rename(layer) }
                    .onChange(of: nameFocused) { _, now in if !now { rename(layer) } }
            } else {
                Button { paint.activeLayerID = layer.id } label: {
                    HStack(spacing: 5) {
                        Text(layer.name).fontWeight(chosen ? .semibold : .regular).lineLimit(1)
                        if layer.hasMask { Image(systemName: "theatermasks").font(.system(size: 10)).help("Has a mask").accessibilityLabel("has a mask") }
                        Spacer(minLength: 4)
                        if layer.blend != .normal || layer.opacity < 1 {
                            Text([layer.blend == .normal ? nil : layer.blend.displayName, layer.opacity < 1 ? "\(Int((layer.opacity * 100).rounded()))%" : nil].compactMap { $0 }.joined(separator: ", "))
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("macpoly.paint.layer.\(layer.name)")
            }
            Menu {
                Button("Rename") { newName = layer.name; renaming = layer.id; nameFocused = true }
                Button("Duplicate") { paint.edit(.duplicate(layer.id)) }
                Button("Move Up") { paint.edit(.move(layer.id, to: index + 1)) }.disabled(index == stack.layers.count - 1)
                Button("Move Down") { paint.edit(.move(layer.id, to: index - 1)) }.disabled(index == 0)
                Button("Merge Down") { paint.edit(.mergeDown(layer.id)) }.disabled(index == 0)
                Divider()
                if layer.hasMask {
                    Button("Show Everything") { paint.edit(.mask(layer.id, .reveal)) }
                    Button("Hide Everything") { paint.edit(.mask(layer.id, .hide)) }
                    Button("Swap Shown and Hidden") { paint.edit(.mask(layer.id, .invert)) }
                    Button("Remove Mask") { paint.paintsMask = false; paint.edit(.mask(layer.id, .remove)) }
                } else { Button("Add Mask") { paint.edit(.mask(layer.id, .reveal)) } }
                Divider()
                Button("Clear Paint") { paint.edit(.clear(layer.id)) }.disabled(layer.isEmpty)
                Button("Delete", role: .destructive) { paint.edit(.remove(layer.id)) }
            } label: { Image(systemName: "ellipsis").accessibilityLabel("More for \(layer.name)").frame(width: 22, height: 22) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More for this layer")
        }
        .padding(.horizontal, 6)
        .background(chosen ? colors.accent.opacity(0.18) : Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .disabled(isLocked || isBusy)
    }

    private func rename(_ layer: PaintLayer) {
        guard renaming == layer.id else { return }
        renaming = nil
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != layer.name { paint.edit(.change(layer.id, name: name)) }
    }

    @ViewBuilder
    private func settings(_ layer: PaintLayer) -> some View {
        percent("Opacity", paint.draftOpacity ?? layer.opacity, "opacity") { paint.setOpacity($0) }
        Picker("Blending", selection: Binding(get: { layer.blend }, set: { paint.edit(.change(layer.id, blend: $0)) })) {
            ForEach(PaintBlend.allCases, id: \.self) { Text($0.displayName).tag($0) }
        }
        .help("How this layer mixes with the ones below")
        .accessibilityIdentifier("macpoly.paint.blend")
        if layer.hasMask {
            Picker("Paint on", selection: $paint.paintsMask) {
                Text("Layer").tag(false)
                Text("Mask").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("macpoly.paint.onMask")
        }
    }

    // MARK: Picture over the canvas

    private var pictureSection: some View {
        StudioSection("Paint Through a Picture", systemImage: "photo.on.rectangle.angled", identifier: "macpoly.paint.stencil") {
            if let overlay = paint.overlay {
                HStack {
                    Text(overlay.picture.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Take Away") { paint.overlay = nil }.controlSize(.small).accessibilityIdentifier("macpoly.paint.stencil.remove")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Dragging")
                    Picker("Dragging", selection: Binding(get: { overlay.isAdjusting }, set: { paint.overlay?.isAdjusting = $0 })) {
                        Text("Moves Picture").tag(true)
                        Text("Paints").tag(false)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .accessibilityIdentifier("macpoly.paint.stencil.mode")
                }
                percent("Picture size", overlay.width, "stencil.size", range: 0.05...2) { paint.overlay?.width = $0 }
                StudioSlider(title: "Turn", value: overlay.angle, range: -180...180, format: { "\(Int($0.rounded()))°" }) { paint.overlay?.angle = $0 }
                    .accessibilityIdentifier("macpoly.paint.stencil.angle")
                percent("See-through", 1 - overlay.opacity, "stencil.opacity", range: 0...0.95) { paint.overlay?.opacity = 1 - $0 }
                    .help("Only changes how the picture looks over the canvas")
            } else {
                StudioHint("Place a picture over the canvas, line it up with the object, then brush it onto the surface.")
                Button("Choose Picture…") { if let (picture, image) = PaintTool.loadPicture(for: editor) { paint.placeOverlay(picture, image) } }
                    .disabled(!paint.isOn)
                    .help(paint.isOn ? "Choose a PNG or JPEG file" : "Turn the brush on first")
                    .accessibilityIdentifier("macpoly.paint.stencil.choose")
            }
        }
    }
}

/// Brush tips as small template images.
@MainActor
enum PaintImages {
    private static var made: [PaintTip: NSImage] = [:]

    static func tip(_ tip: PaintTip) -> NSImage? {
        if let known = made[tip] { return known }
        let image: NSImage?
        if let picture = tip.picture { image = mask(picture) } else {
            image = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
                NSGradient(colors: [.black, .black, .clear])?.draw(in: NSBezierPath(ovalIn: rect), relativeCenterPosition: .zero)
                return true
            }
        }
        made[tip] = image
        return image
    }

    /// Bright places become solid.
    static func mask(_ picture: PaintPicture) -> NSImage? {
        var bytes = picture.rgba
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let light = (Int(bytes[i]) * 54 + Int(bytes[i + 1]) * 183 + Int(bytes[i + 2]) * 19) >> 8
            (bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]) = (0, 0, 0, UInt8(light * Int(bytes[i + 3]) / 255))
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: picture.width, height: picture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: picture.width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 64, height: 64))
    }
}

/// Brush ring, clone mark, gradient line and the picture that is painted through.
struct PaintCanvasOverlay: View {
    @Environment(\.studioColors) private var colors
    let paint: PaintTool
    let editor: DocumentEditorState
    @State private var start: PaintTool.Overlay?

    var body: some View {
        GeometryReader { geo in
            let canvas = SIMD2(Double(geo.size.width), Double(geo.size.height))
            ZStack {
                if let overlay = paint.overlay { picture(overlay, canvas) }
                Canvas { context, _ in
                    if let (place, radius) = paint.pointer {
                        let ring = Path(ellipseIn: CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2))
                        context.stroke(ring, with: .color(.black.opacity(0.55)), lineWidth: 2.5)
                        context.stroke(ring, with: .color(.white), lineWidth: 1.2)
                    }
                    if paint.tool == .clone, let mark = paint.cloneMark, let camera = editor.currentPacket?.activeCamera,
                       let place = PaintView(viewProjection: camera.viewProjMatrix, size: canvas)?.project(mark) {
                        var cross = Path()
                        cross.move(to: CGPoint(x: place.x - 9, y: place.y)); cross.addLine(to: CGPoint(x: place.x + 9, y: place.y))
                        cross.move(to: CGPoint(x: place.x, y: place.y - 9)); cross.addLine(to: CGPoint(x: place.x, y: place.y + 9))
                        context.stroke(cross, with: .color(.black.opacity(0.6)), lineWidth: 4)
                        context.stroke(cross, with: .color(.white), lineWidth: 1.8)
                    }
                    if let line = paint.gradientLine {
                        var path = Path()
                        path.move(to: CGPoint(x: line.start.x, y: line.start.y)); path.addLine(to: CGPoint(x: line.end.x, y: line.end.y))
                        context.stroke(path, with: .color(.black.opacity(0.6)), lineWidth: 4)
                        context.stroke(path, with: .color(.white), lineWidth: 2)
                        for p in [line.start, line.end] {
                            let dot = Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
                            context.fill(dot, with: .color(.white))
                            context.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 1.5)
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .clipped()
        .accessibilityIdentifier("macpoly.paint.canvas")
    }

    @ViewBuilder
    private func picture(_ overlay: PaintTool.Overlay, _ canvas: SIMD2<Double>) -> some View {
        let size = overlay.size(in: canvas), center = overlay.center * canvas
        ZStack {
            Image(nsImage: overlay.image).resizable().opacity(overlay.opacity)
            if overlay.isAdjusting {
                Rectangle().strokeBorder(colors.accent, lineWidth: 1.5)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace: .named("paint")).onChanged { value in
                        let from = start ?? overlay
                        start = from
                        paint.overlay?.center = from.center + SIMD2(value.translation.width, value.translation.height) / canvas
                    }.onEnded { _ in start = nil })
                    .accessibilityLabel("Picture over the canvas. Drag to move it.")
                handle("Drag to resize", "arrow.up.left.and.arrow.down.right").position(x: size.x, y: size.y)
                    .gesture(DragGesture(coordinateSpace: .named("paint")).onChanged { value in
                        let from = start ?? overlay
                        start = from
                        let middle = from.center * canvas, a = SIMD2(value.startLocation.x, value.startLocation.y) - middle, b = SIMD2(value.location.x, value.location.y) - middle
                        paint.overlay?.width = min(2, max(0.05, from.width * simd_length(b) / max(1, simd_length(a))))
                    }.onEnded { _ in start = nil })
                handle("Drag to turn", "arrow.triangle.2.circlepath").position(x: size.x / 2, y: -22)
                    .gesture(DragGesture(coordinateSpace: .named("paint")).onChanged { value in
                        let from = start ?? overlay
                        start = from
                        let middle = from.center * canvas, a = SIMD2(value.startLocation.x, value.startLocation.y) - middle, b = SIMD2(value.location.x, value.location.y) - middle
                        var angle = from.angle + (atan2(b.y, b.x) - atan2(a.y, a.x)) * 180 / .pi
                        if angle > 180 { angle -= 360 } else if angle < -180 { angle += 360 }
                        paint.overlay?.angle = angle
                    }.onEnded { _ in start = nil })
            }
        }
        .frame(width: size.x, height: size.y)
        .rotationEffect(.degrees(overlay.angle))
        .position(x: center.x, y: center.y)
        .coordinateSpace(name: "paint")
        .allowsHitTesting(overlay.isAdjusting)
    }

    private func handle(_ help: String, _ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(colors.onAccent)
            .frame(width: 22, height: 22).background(colors.accent, in: Circle())
            .contentShape(Circle())
            .help(help).accessibilityLabel(help)
    }
}
