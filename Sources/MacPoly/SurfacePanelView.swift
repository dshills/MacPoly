import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyStorage

/// What the artist is doing to the surface. Each task shows only the tools it needs.
enum SurfaceTask: String, CaseIterable {
    case materials, paint, unwrap

    var title: String { switch self { case .materials: "Materials"; case .paint: "Paint"; case .unwrap: "Unwrap" } }
    var symbol: String { switch self { case .materials: "circle.lefthalf.filled"; case .paint: "paintbrush.pointed"; case .unwrap: "square.grid.3x3.square" } }
    var purpose: String {
        switch self {
        case .materials: "Choose what the object is made of"
        case .paint: "Paint color straight onto the object"
        case .unwrap: "Lay the surface out flat so that images fit it"
        }
    }
}

/// The right-hand panel of the UV & Materials stage.
struct SurfacePanelView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState
    @Bindable var chrome: StudioChrome
    @State private var selectedMaterialID: MaterialID?

    private var materials: [MaterialResource] { editorState.snapshot.materials.values.sorted { $0.name < $1.name } }

    /// The material on the active object, which is what the artist expects to change.
    private var objectMaterialID: MaterialID? {
        editorState.activeMeshObjectData?.materialSlots.compactMap { $0 }.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                StudioSegments(items: SurfaceTask.allCases.map {
                    .init(value: $0, title: $0.title, systemImage: $0.symbol, help: $0.purpose, identifier: "macpoly.surface.\($0.rawValue)")
                }, selection: chrome.surfaceTask, fill: true) { choose($0) }
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                brokenImages
                switch chrome.surfaceTask {
                case .materials: materialTask
                case .paint: paintTask
                case .unwrap: unwrapTask
                }
            }
            .font(.system(size: 12))
            .padding(10)
        }
        .background(colors.sidebar)
        .onAppear {
            selectedMaterialID = objectMaterialID ?? materials.first?.id
            if chrome.surfaceTask == .paint { editorState.setTexturePaintMode(true) }
        }
        .onChange(of: objectMaterialID) { _, id in if let id { selectedMaterialID = id } }
        // Other commands can start painting too, and the panel should show the brush when they do.
        .onChange(of: editorState.isTexturePaintModeEnabled) { _, on in if on { chrome.surfaceTask = .paint } }
        .accessibilityIdentifier("macpoly.materials.panel")
    }

    private func choose(_ task: SurfaceTask) {
        chrome.surfaceTask = task
        if (task == .paint) != editorState.isTexturePaintModeEnabled { editorState.setTexturePaintMode(task == .paint) }
    }

    private func update(_ mat: MaterialResource, _ change: (inout MaterialResource) -> Void) {
        var copy = mat
        change(&copy)
        _ = editorState.commit(.updateMaterial(material: copy))
    }

    // MARK: - Materials

    @ViewBuilder
    private var materialTask: some View {
        let mat = selectedMaterialID.flatMap { editorState.snapshot.materials[$0] } ?? materials.first
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("In This Scene").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("New", systemImage: "plus") {
                    let new = MaterialResource(name: "Material \(materials.count + 1)")
                    if editorState.commit(.createMaterial(material: new)) { selectedMaterialID = new.id }
                }
                .help("Make a new plain material")
                .accessibilityIdentifier("macpoly.materials.createButton")
                Menu {
                    if let mat {
                        Button("Duplicate \(mat.name)") {
                            let id = MaterialID()
                            if editorState.commit(.duplicateMaterial(materialID: mat.id, newID: id)) { selectedMaterialID = id }
                        }
                        Button("Select Objects That Use \(mat.name)") {
                            let users = editorState.snapshot.objectsUsingMaterial(mat.id)
                            editorState.updateSelection { sel in
                                sel.mode = .object
                                sel.selectedObjectIDs = users
                                sel.activeObjectID = users.last
                            }
                        }
                        Divider()
                    }
                    Button("Delete Unused Materials and Images") { _ = editorState.commit(.removeUnusedResources) }
                } label: { Image(systemName: "ellipsis").accessibilityLabel("Material Actions") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            RealisticSection(editor: editorState)
            if materials.isEmpty {
                StudioHint("There are no materials yet. Choose New to make one.")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(materials) { item in
                    StudioTile(title: item.name, key: pictureKey(item), group: "scene.\(item.id)", symbol: "circle.fill", height: 62,
                               chosen: item.id == mat?.id, lines: 2) { picture(item) } action: { selectedMaterialID = item.id }
                }
            }
        }
        .padding(.horizontal, 2).padding(.vertical, 4)
        PaletteSection(editor: editorState, place: .materials)
        // It works on many materials at once, so it follows the list of them and not the one being edited.
        TextureSetSection(editor: editorState) { selectedMaterialID = $0 }
        LightBakeSection(editor: editorState)
        if let mat { editor(for: mat) } else { shapeSections }
    }

    /// What follows the selected shapes rather than one material.
    @ViewBuilder
    private var shapeSections: some View {
        WearSection(editor: editorState) { selectedMaterialID = $0 }
    }

    private func picture(_ mat: MaterialResource) -> StudioThumbnails.Subject {
        let used = mat.referencedImageIDs
        return .material(mat, images: editorState.snapshot.images.filter { used.contains($0.key) })
    }

    private func pictureKey(_ mat: MaterialResource) -> String {
        var hasher = Hasher()
        hasher.combine(mat)
        for id in mat.referencedImageIDs.sorted() { hasher.combine(editorState.snapshot.images[id]?.sha256) }
        return "scene.\(mat.id).\(hasher.finalize())"
    }

    @ViewBuilder
    private func editor(for mat: MaterialResource) -> some View {
        let users = editorState.snapshot.objectsUsingMaterial(mat.id).count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                StudioThumbnail(key: pictureKey(mat), group: "scene.\(mat.id)", symbol: "circle.fill") { picture(mat) }
                    .frame(width: 92, height: 92)
                VStack(alignment: .leading, spacing: 5) {
                    MaterialNameField(name: mat.name) { name in update(mat) { $0.name = name } }.id(mat.id)
                    StudioHint(users == 0 ? "Not used yet" : users == 1 ? "Used by 1 object" : "Used by \(users) objects. A change shows on all of them.")
                    if let object = editorState.activeObject, object.kind.meshData != nil, objectMaterialID != mat.id {
                        Button("Put on \(object.name)") {
                            _ = editorState.commit(.assignMaterial(objectID: object.id, slotIndex: 0, materialID: mat.id))
                        }
                        .buttonStyle(.studioPrimary)
                        .accessibilityIdentifier("macpoly.materials.assign")
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        let followed = editorState.snapshot.palette.flatMap { palette in palette.slot(of: mat.id).flatMap { slot in palette.colors.first { $0.slot == slot }?.name } }
        StudioSection("Color and Finish", systemImage: "paintpalette", open: true) {
            if let followed {
                HStack {
                    StudioHint("Follows ‘\(followed)’ in the palette.")
                    Spacer()
                    Button("Let Go") { PaletteActions.edit(editorState, "Let Go of Palette") { $0.link(mat.id, to: nil) } }
                        .controlSize(.small).help("Keeps the color, but no longer changes with the palette")
                        .accessibilityIdentifier("macpoly.materials.letGo")
                }
            }
            if let source = mat.colorLink.flatMap({ editorState.snapshot.materials[$0.material] }) { StudioHint("Follows the color of ‘\(source.name)’ until you choose another one.") }
            Group {
                ColorPicker("Color", selection: Binding(
                    get: { Color(linear: SIMD3(mat.baseColorFactor.x, mat.baseColorFactor.y, mat.baseColorFactor.z)) },
                    set: { color in
                        let rgb = color.linearRGB
                        update(mat) { $0.baseColorFactor = SIMD4(rgb.x, rgb.y, rgb.z, mat.baseColorFactor.w) }
                    }), supportsOpacity: false)
                    .accessibilityIdentifier("macpoly.materials.color")
                slider("Metal", mat.metallicFactor) { value in update(mat) { $0.metallicFactor = value } }
                    .help("0 is plastic, wood or stone. 100 is bare metal.")
                slider("Roughness", mat.roughnessFactor) { value in update(mat) { $0.roughnessFactor = value } }
                    .help("0 is a mirror. 100 is chalk.")
            }
            .disabled(followed != nil)
            if let image = mat.metallicRoughnessTexture.flatMap({ editorState.snapshot.images[$0.imageID] }) {
                StudioHint("An image sets both. 100% shows it as drawn.")
                    .help("‘\(image.name)’ holds metal and roughness for every point. The sliders scale it.")
                    .accessibilityIdentifier("macpoly.materials.surfaceImageNote")
            }
            Picker("See-through", selection: Binding(
                get: { mat.alphaMode.isOpaque ? 0 : (mat.alphaMode == .blend ? 2 : 1) },
                set: { mode in update(mat) { $0.alphaMode = mode == 0 ? .opaque : (mode == 2 ? .blend : .mask(cutoff: 0.5)) } }
            )) {
                Text("Solid").tag(0)
                Text("Cut Holes").tag(1)
                Text("Fade").tag(2)
            }
            .help("Uses the transparent parts of the color image")
            if case .mask(let cutoff) = mat.alphaMode {
                slider("Hole size", cutoff) { value in update(mat) { $0.alphaMode = .mask(cutoff: value) } }
            }
            if mat.alphaMode == .blend {
                slider("Opacity", mat.baseColorFactor.w) { value in update(mat) { $0.baseColorFactor.w = value } }
            }
            Toggle("Show both sides", isOn: Binding(get: { mat.doubleSided }, set: { on in update(mat) { $0.doubleSided = on } }))
                .help("For games: engines hide the backs of thin shapes such as leaves and cloth unless this is on. MacPoly always shows them.")
        }

        StudioSection("Ready-Made Looks", systemImage: "square.grid.2x2", open: true) {
            MaterialPresetsGridView(material: mat) { _ = editorState.commit(.updateMaterial(material: $0)) }
        }

        AnimeLookSection(material: mat, drawFigure: editorState.selection.selectedObjectIDs.isEmpty ? nil : editorState.drawChosenFigure) { _ = editorState.commit(.updateMaterial(material: $0)) }

        RealSizeSection(material: mat) { _ = editorState.commit(.updateMaterial(material: $0)) }

        CopyVarietySection(material: mat) { _ = editorState.commit(.updateMaterial(material: $0)) }

        shapeSections

        StudioSection("Images", systemImage: "photo.on.rectangle", count: mat.referencedImageIDs.count, keepsTitle: true) {
            // The words come before the empty room beside the title.
            ReliefSign(material: mat, editor: editorState).layoutPriority(1)
        } content: {
            imageControls(mat)
        }

        StudioSection("Coat, Glass and Pattern", systemImage: "sparkles") {
            AdvancedPBRMaterialSectionView(material: mat) { _ = editorState.commit(.updateMaterial(material: $0)) }
        }

        shaderNodeGraphSection(mat)
    }

    private func slider(_ title: String, _ value: Double, range: ClosedRange<Double> = 0...1,
                        change: @escaping @MainActor (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: range, format: { "\(Int(($0 * 100).rounded()))%" }, change: change)
    }

    // MARK: - Images

    @ViewBuilder
    private var brokenImages: some View {
        let broken = editorState.snapshot.images.values.filter(\.isMissingOrCorrupt).sorted { $0.name < $1.name }
        if !broken.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(broken.count == 1 ? "1 image is missing or damaged" : "\(broken.count) images are missing or damaged",
                      systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5, weight: .semibold))
                ForEach(broken) { imageRow($0) }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private func imageControls(_ mat: MaterialResource) -> some View {
        let images = editorState.snapshot.images.values.sorted { $0.name < $1.name }
        let paint = editorState.snapshot.paintStacks[mat.id]
        if paint != nil { StudioHint("Paint layers make the color, bump, metal and roughness images. Flatten or remove the layers under Paint to choose others.") }
        textureSlotPicker("Color", binding: mat.baseColorTexture, images: images) { new in update(mat) { $0.baseColorTexture = new } }
            .disabled(paint != nil)
        textureSlotPicker("Bumps", binding: mat.normalTexture, images: images) { new in update(mat) { $0.normalTexture = new } }
            .help("A normal map")
            .disabled(paint != nil)
        ReliefHint(material: mat, editor: editorState)
        if mat.normalTexture != nil {
            slider("Bump strength", mat.normalScale, range: 0...2) { value in update(mat) { $0.normalScale = value } }
        }
        textureSlotPicker("Metal and roughness", binding: mat.metallicRoughnessTexture, images: images) { new in
            update(mat) { $0.metallicRoughnessTexture = new }
        }
        .help("One image: green is roughness and blue is metal")
        .disabled(paint != nil)
        if mat.realSize?.covered == true {
            StudioHint("Wear uses the places for soft shadows and glow on this material.")
        } else {
            shadowAndGlow(mat, images)
        }
        Divider()
        imageList(images)
    }

    @ViewBuilder
    private func shadowAndGlow(_ mat: MaterialResource, _ images: [PolyCore.ImageResource]) -> some View {
        textureSlotPicker("Soft shadows", binding: mat.occlusionTexture, images: images) { new in update(mat) { $0.occlusionTexture = new } }
            .help("An ambient occlusion map, read from the red channel")
        if mat.occlusionTexture != nil {
            slider("Shadow strength", mat.occlusionStrength) { value in update(mat) { $0.occlusionStrength = value } }
        }
        textureSlotPicker("Glow", binding: mat.emissiveTexture, images: images) { new in update(mat) { $0.emissiveTexture = new } }
    }

    @ViewBuilder
    private func imageList(_ images: [PolyCore.ImageResource]) -> some View {
        HStack {
            StudioCaption(images.isEmpty ? "No images in this project" : "Images in This Project")
            Spacer()
            Button("Add Image…") { importNewImage() }
                .help("Add a PNG or JPEG file")
                .accessibilityIdentifier("macpoly.images.importButton")
        }
        ForEach(images.filter { !$0.isMissingOrCorrupt }) { imageRow($0) }
    }

    private func imageRow(_ image: PolyCore.ImageResource) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(image.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(image.isMissingOrCorrupt ? "Choose the file again to repair it" : "\(image.width) × \(image.height) \(image.format.rawValue.uppercased())")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button(image.isMissingOrCorrupt ? "Find File…" : "Replace…") { relinkImage(existingID: image.id) }
                .controlSize(.small)
                .accessibilityIdentifier("macpoly.images.relink.\(image.name)")
        }
    }

    @ViewBuilder
    private func textureSlotPicker(
        _ title: String,
        binding: TextureBinding?,
        images: [PolyCore.ImageResource],
        onChange: @escaping @MainActor (TextureBinding?) -> Void
    ) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer()
            Picker("", selection: Binding<ImageID?>(
                get: { binding?.imageID },
                set: { id in
                    MainActor.assumeIsolated {
                        if let id {
                            var replacement = binding ?? TextureBinding(imageID: id)
                            replacement.imageID = id
                            if replacement.udimTiles?[1001] != nil { replacement.udimTiles?[1001] = id }
                            onChange(replacement)
                        } else {
                            onChange(nil)
                        }
                    }
                }
            )) {
                Text("None").tag(ImageID?.none)
                ForEach(images, id: \.id) { img in
                    Text(img.isMissingOrCorrupt ? "⚠ \(img.name) (needs repair)" : img.name)
                        .tag(ImageID?.some(img.id))
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(maxWidth: 140)
        }
        if let binding, let mesh = editorState.activeMeshHandle {
            Picker("Placed with", selection: Binding<UInt32?>(
                get: { binding.uvLayerID },
                set: { id in
                    var changed = binding
                    changed.uvLayerID = id
                    onChange(changed)
                }
            )) {
                Text("Default Map").tag(UInt32?.none)
                ForEach(mesh.uvLayers) { layer in Text(layer.name).tag(Optional(layer.id)) }
            }.controlSize(.small)
        }
    }

    private func shaderNodeGraphSection(_ mat: MaterialResource) -> some View {
        let session = editorState.materialNodes, graph = session.graph(for: mat.id)
        return StudioSection("Material Nodes", systemImage: "point.3.connected.trianglepath.dotted", count: graph?.nodes.count) {
            if let graph {
                HStack(spacing: 8) {
                    Text(graph.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    if graph.program == nil { MaterialNodeStatus(session: session, id: mat.id) }
                }
            } else {
                StudioHint("Build a surface from connected cards, such as noise, bricks and color ramps. Start from a ready material, or open the editor.")
            }
            HStack(spacing: 8) {
                Button("Edit Nodes") { editorState.openNodeEditor(mode: .shader, materialID: mat.id) }
                    .buttonStyle(.studioPrimary)
                    .accessibilityIdentifier("macpoly.materials.shaderNodes.openEditor")
                if graph != nil {
                    Button("Remove Nodes") { session.removeNodes(from: mat.id) }
                        .help("Keeps the look as ordinary images")
                        .accessibilityIdentifier("macpoly.materials.shaderNodes.remove")
                }
            }
            if let graph, graph.program == nil {
                MaterialNodeNotices(editor: editorState, id: mat.id)
                MaterialSurfaceControls(editor: editorState, id: mat.id, graph: graph, stacked: true)
            } else if graph?.program != nil {
                Button("Make Images") {
                    editorState.activeNodeShaderMaterialID = mat.id
                    editorState.bakeShaderGraphToActiveMaterial(resolution: 256)
                }
                .help("Turns this surface into images that other apps can read")
            }
            StudioCaption("Ready Materials").padding(.top, 4)
            MaterialStarterGrid(minimum: 82, height: 62) { session.use($0, on: mat.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.materials.shaderNodes")
        .task(id: SurfaceCheck(id: mat.id, revision: editorState.snapshot.revision)) { await session.checkSurface(of: mat.id) }
    }

    private struct SurfaceCheck: Hashable { let id: MaterialID, revision: UInt64 }

    // MARK: - Paint

    @ViewBuilder
    private var paintTask: some View {
        PaintKindPicker(editor: editorState)
        if editorState.colorPaint.isChosen { ColorPaintPanel(editor: editorState, paint: editorState.colorPaint) }
        else { PaintPanel(editor: editorState, paint: editorState.paint) }
    }

    // MARK: - Unwrap

    @ViewBuilder
    private var unwrapTask: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Lay the Surface Flat").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
            StudioHint("Images are flat, so a shape has to be cut open and unfolded before an image fits it.")
        }
        .padding(.horizontal, 2).padding(.vertical, 4)
        Group {
            step(1, "Choose where to cut", "In Edit mode, select edges that are out of sight, then mark them.") {
                Button("Mark Cut") { editorState.markSelectedEdgesSeam(true) }.disabled(editorState.selection.selectedEdgeIDs.isEmpty)
                Button("Remove Cut") { editorState.markSelectedEdgesSeam(false) }.disabled(editorState.selection.selectedEdgeIDs.isEmpty)
            }
            step(2, "Unfold", "Opens the shape along the cuts. Boxes and cylinders have a quick way.") {
                Button("Unfold") { editorState.unwrapUVLSCM() }
                    .buttonStyle(.studioPrimary)
                    .accessibilityIdentifier("macpoly.uv.unwrapButton")
                Menu("Quick Ways") {
                    Button("As a Box") { editorState.projectUVBox() }
                    Button("As a Cylinder") { editorState.projectUVCylindrical(axis: .y) }
                    Divider()
                    Button("Flat, from the Side (X)") { editorState.projectUVPlanar(axis: .x) }
                    Button("Flat, from Above (Y)") { editorState.projectUVPlanar(axis: .y) }
                    Button("Flat, from the Front (Z)") { editorState.projectUVPlanar(axis: .z) }
                }
                .fixedSize()
            }
            step(3, "Arrange the pieces", "Fits every piece inside the square without overlaps.") {
                Button("Pack Pieces") { editorState.uv.packPieces(editorState) }
                    .uvCommand(.pack(editorState.uv.pack), help: "Turns and scales the pieces to use as much of the image as possible", editor: editorState)
                    .accessibilityIdentifier("macpoly.uv.packButton")
                Button("Match Sizes") { editorState.equalizeUVTexelDensity() }
                    .help("Gives every piece the same amount of image detail")
            }
        }
        .disabled(editorState.activeMeshHandle == nil)
        UVPiecePanel(editor: editorState)
        StudioSection("Show", systemImage: "eye", open: true) {
            UVStretchPicker(tool: editorState.uv)
            Toggle("Matching edges", isOn: Bindable(editorState.uv).showsMatching)
                .help("Marks the partner of each selected outline edge, on the other piece")
            Toggle("Checked background", isOn: $editorState.uvOptions.showCheckerboard)
            Toggle("Pieces that overlap", isOn: $editorState.uvOptions.showOverlaps)
            Toggle("Pieces that are mirrored", isOn: $editorState.uvOptions.showFlipped)
        }
        StudioSection("More Unwrap Options", systemImage: "slider.horizontal.3") {
            Picker("Image size", selection: $editorState.uvOptions.packTextureSize) {
                ForEach([256, 512, 1024, 2048, 4096, 8192], id: \.self) { n in Text("\(String(n)) px").tag(UInt32(n)) }
            }
            Stepper("Gap between pieces: \(editorState.uvOptions.packPaddingPixels) px",
                    value: $editorState.uvOptions.packPaddingPixels, in: 0...64)
            HStack {
                Button("Pin") { editorState.setUVPins(pinned: true) }.help("Keeps the selected points in place when you unfold again")
                Button("Unpin") { editorState.setUVPins(pinned: false) }
                Button("Check Again") { editorState.refreshUVAnalysis() }.help("Looks for overlaps and mirrored pieces")
            }
        }
    }

    private func step<Actions: View>(_ number: Int, _ title: String, _ detail: String,
                                     @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.system(size: 11.5, weight: .bold)).foregroundStyle(colors.accent)
                .frame(width: 22, height: 22).background(colors.accent.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                StudioHint(detail)
                HStack(spacing: 6) { actions() }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Image files

    private func importNewImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadImageResource(from: url) { resource in
            _ = editorState.commit(.addImage(image: resource))
        }
    }

    private func relinkImage(existingID: ImageID) {
        let panel = NSOpenPanel()
        panel.title = "Relink or Replace Image"
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadImageResource(from: url, forcedID: existingID) { resource in
            _ = editorState.commit(.relinkImage(imageID: existingID, newImage: resource))
        }
    }

    private func loadImageResource(from url: URL, forcedID: ImageID? = nil, onLoaded: (PolyCore.ImageResource) -> Void) {
        do {
            let data = try Data(contentsOf: url)
            let header = try ImageHeaderInspector.inspect(data: data, memberName: url.lastPathComponent)
            let resource = PolyCore.ImageResource(
                id: forcedID ?? ImageID(),
                name: url.lastPathComponent,
                format: header.format,
                width: header.width,
                height: header.height,
                encodedBytes: data,
                isMissingOrCorrupt: false
            )
            onLoaded(resource)
        } catch {
            editorState.reportTransientError("Failed to load image '\(url.lastPathComponent)': \(error.localizedDescription)")
        }
    }
}

/// The name of a material, changed in place.
private struct MaterialNameField: View {
    let name: String
    let rename: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Material name", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 14, weight: .semibold))
            .focused($focused)
            .onAppear { text = name }
            .onChange(of: name) { _, new in if !focused { text = new } }
            .onChange(of: focused) { _, now in if !now { save() } }
            .onSubmit { save(); focused = false }
            .accessibilityIdentifier("macpoly.materials.name")
    }

    private func save() {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if new.isEmpty { text = name } else if new != name { rename(new) }
    }
}

extension Color {
    /// A color from the linear values that materials store.
    init(linear rgb: SIMD3<Double>) {
        func encode(_ value: Double) -> Double { min(1, pow(max(0, value), 1 / 2.2)) }
        self.init(red: encode(rgb.x), green: encode(rgb.y), blue: encode(rgb.z))
    }

    var linearRGB: SIMD3<Double> {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .black
        func decode(_ value: CGFloat) -> Double { pow(max(0, Double(value)), 2.2) }
        return SIMD3(decode(color.redComponent), decode(color.greenComponent), decode(color.blueComponent))
    }
}
