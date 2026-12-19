import AppKit
import SwiftUI
import UniformTypeIdentifiers
import simd
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

// MARK: - 2D Interactive UV Canvas (SURF-01)

public struct UVCanvasView: View {
    @Bindable var editorState: DocumentEditorState

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            // UV Toolbar
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button("Mark Seam") { editorState.markSelectedEdgesSeam(true) }
                        .controlSize(.small)
                    Button("Clear Seam") { editorState.markSelectedEdgesSeam(false) }
                        .controlSize(.small)
                    Divider().frame(height: 16)
                    Menu("Project") {
                        Button("Box Projection") { editorState.projectUVBox() }
                        Button("Planar X") { editorState.projectUVPlanar(axis: .x) }
                        Button("Planar Y") { editorState.projectUVPlanar(axis: .y) }
                        Button("Planar Z") { editorState.projectUVPlanar(axis: .z) }
                        Button("Cylindrical Y") { editorState.projectUVCylindrical(axis: .y) }
                    }
                    .controlSize(.small)
                    Button("Unwrap (LSCM)") { editorState.unwrapUVLSCM() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("macpoly.uv.unwrapButton")
                    Button("Pin") { editorState.setUVPins(pinned: true) }
                        .controlSize(.small)
                    Button("Unpin") { editorState.setUVPins(pinned: false) }
                        .controlSize(.small)
                    Button("Pack 2048² (4px)") { editorState.packUVIslands() }
                        .controlSize(.small)
                        .accessibilityIdentifier("macpoly.uv.packButton")
                    Button("Equalize Density") { editorState.equalizeUVTexelDensity() }
                        .controlSize(.small)
                    Button("Analyze") { editorState.refreshUVAnalysis() }
                        .controlSize(.small)
                    Divider().frame(height: 16)
                    Toggle("Checker", isOn: $editorState.uvOptions.showCheckerboard)
                        .controlSize(.small)
                    Toggle("Overlaps", isOn: $editorState.uvOptions.showOverlaps)
                        .controlSize(.small)
                    Toggle("Flipped", isOn: $editorState.uvOptions.showFlipped)
                        .controlSize(.small)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // 2D UV Canvas with labeled U/V axes and (0,0) at top-left (SURF-01)
            GeometryReader { geo in
                let pad: CGFloat = 28
                let side = max(60, min(geo.size.width - pad * 2, geo.size.height - pad * 2))
                let origin = CGPoint(x: (geo.size.width - side) * 0.5, y: (geo.size.height - side) * 0.5)

                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        let tileRect = CGRect(x: origin.x, y: origin.y, width: side, height: side)

                        // Background
                        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: .underPageBackgroundColor)))

                        // 4-color checkerboard inside unit [0, 1]^2 tile (SURF-01)
                        if editorState.uvOptions.showCheckerboard {
                            let cells = 8
                            let cellW = side / CGFloat(cells)
                            let palette: [Color] = [
                                Color(red: 0.24, green: 0.27, blue: 0.34),
                                Color(red: 0.32, green: 0.36, blue: 0.44),
                                Color(red: 0.28, green: 0.32, blue: 0.29),
                                Color(red: 0.36, green: 0.33, blue: 0.28)
                            ]
                            for row in 0..<cells {
                                for col in 0..<cells {
                                    let colorIdx = ((row % 2) * 2) + (col % 2)
                                    let r = CGRect(
                                        x: tileRect.minX + CGFloat(col) * cellW,
                                        y: tileRect.minY + CGFloat(row) * cellW,
                                        width: cellW,
                                        height: cellW
                                    )
                                    context.fill(Path(r), with: .color(palette[colorIdx]))
                                }
                            }
                        } else {
                            context.fill(Path(tileRect), with: .color(Color(nsColor: .windowBackgroundColor)))
                        }

                        // Unit tile border
                        context.stroke(Path(tileRect), with: .color(.secondary), lineWidth: 1.2)

                        // Draw UV polygons from active mesh
                        if let mesh = editorState.activeMeshHandle {
                            let corners = mesh.corners
                            let overlapSet = Set(editorState.uvAnalysis?.overlappingFaces ?? [])
                            let flippedSet = Set(editorState.uvAnalysis?.flippedFaces ?? [])
                            let selectedFaces = editorState.selection.selectedFaceIDs

                            for face in mesh.faces {
                                let start = Int(face.cornerStart)
                                let count = Int(face.cornerCount)
                                guard count >= 3, start + count <= corners.count else { continue }

                                var path = Path()
                                for i in 0..<count {
                                    let uv = corners[start + i].uv
                                    let pt = CGPoint(
                                        x: tileRect.minX + CGFloat(uv.x) * side,
                                        y: tileRect.minY + CGFloat(uv.y) * side
                                    )
                                    if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                                }
                                path.closeSubpath()

                                let isSelected = selectedFaces.contains(face.id)
                                let isOverlap = editorState.uvOptions.showOverlaps && overlapSet.contains(face.id)
                                let isFlipped = editorState.uvOptions.showFlipped && flippedSet.contains(face.id)

                                let fillColor: Color
                                if isFlipped {
                                    fillColor = Color.red.opacity(0.45)
                                } else if isOverlap {
                                    fillColor = Color.orange.opacity(0.40)
                                } else if isSelected {
                                    fillColor = Color.accentColor.opacity(0.38)
                                } else {
                                    fillColor = Color.cyan.opacity(0.18)
                                }
                                context.fill(path, with: .color(fillColor))

                                let strokeColor: Color = isSelected ? .yellow : (isFlipped ? .red : .white.opacity(0.85))
                                let strokeWidth: CGFloat = isSelected ? 2.0 : 1.0
                                context.stroke(path, with: .color(strokeColor), lineWidth: strokeWidth)
                            }
                        }

                        // Axis lines: U (horizontal red arrow) & V (vertical downward green arrow, top-left origin!)
                        var uAxis = Path()
                        uAxis.move(to: CGPoint(x: tileRect.minX, y: tileRect.minY))
                        uAxis.addLine(to: CGPoint(x: tileRect.maxX + 12, y: tileRect.minY))
                        context.stroke(uAxis, with: .color(.red), lineWidth: 2.0)

                        var vAxis = Path()
                        vAxis.move(to: CGPoint(x: tileRect.minX, y: tileRect.minY))
                        vAxis.addLine(to: CGPoint(x: tileRect.minX, y: tileRect.maxY + 12))
                        context.stroke(vAxis, with: .color(.green), lineWidth: 2.0)
                    }
                    .gesture(
                        SpatialTapGesture().onEnded { value in
                            selectUVFace(at: value.location, tileOrigin: origin, tileSide: side)
                        }
                    )

                    // Axis Labels (SURF-01: explicit (0,0) top-left, U→1, V↓1)
                    Text("(0,0)")
                        .font(.caption2.monospacedDigit())
                        .position(x: origin.x - 10, y: origin.y - 12)
                    Text("U → 1")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                        .position(x: origin.x + side * 0.5, y: origin.y - 12)
                    Text("V ↓ 1")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.green)
                        .position(x: origin.x - 16, y: origin.y + side * 0.5)
                }
            }

            if let report = editorState.uvAnalysis {
                HStack(spacing: 12) {
                    Text("Islands: \(report.islandCount)")
                    Text(String(format: "Coverage: %.1f%%", report.coverage * 100))
                    if !report.overlappingFaces.isEmpty {
                        Label("Overlaps: \(report.overlappingFaces.count)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if !report.flippedFaces.isEmpty {
                        Label("Flipped: \(report.flippedFaces.count)", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                    Spacer()
                }
                .font(.caption2.monospacedDigit())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
        .onAppear { editorState.refreshUVAnalysis() }
        .onChange(of: editorState.snapshot.revision) { _, _ in editorState.refreshUVAnalysis() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("2D UV Editor Canvas")
        .accessibilityIdentifier("macpoly.uv.canvas")
    }

    private func selectUVFace(at location: CGPoint, tileOrigin: CGPoint, tileSide: CGFloat) {
        guard let mesh = editorState.activeMeshHandle, tileSide > 1 else { return }
        let u = Float((location.x - tileOrigin.x) / tileSide)
        let v = Float((location.y - tileOrigin.y) / tileSide)
        let corners = mesh.corners
        for face in mesh.faces {
            let start = Int(face.cornerStart)
            let count = Int(face.cornerCount)
            guard count >= 3, start + count <= corners.count else { continue }
            var minU: Float = .infinity, maxU: Float = -.infinity
            var minV: Float = .infinity, maxV: Float = -.infinity
            var faceCornerIDs: [UInt64] = []
            for i in 0..<count {
                let c = corners[start + i]
                minU = min(minU, c.uv.x); maxU = max(maxU, c.uv.x)
                minV = min(minV, c.uv.y); maxV = max(maxV, c.uv.y)
                faceCornerIDs.append(c.id)
            }
            if u >= minU && u <= maxU && v >= minV && v <= maxV {
                let additive = NSEvent.modifierFlags.contains(.shift)
                editorState.updateSelection { sel in
                    sel.domain = .face
                    if additive {
                        if sel.selectedFaceIDs.contains(face.id) {
                            sel.selectedFaceIDs.remove(face.id)
                        } else {
                            sel.selectedFaceIDs.insert(face.id)
                        }
                    } else {
                        sel.selectedFaceIDs = [face.id]
                        sel.selectedCornerIDs = Set(faceCornerIDs)
                    }
                    sel.activeElementID = face.id
                }
                return
            }
        }
    }
}

// MARK: - Material Library, Preview Sphere & Image Well (SURF-02 / DOC-02 Repair)

public struct MaterialEditorPanelView: View {
    @Bindable var editorState: DocumentEditorState
    @State private var selectedMaterialID: MaterialID?

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        let materials = Array(editorState.snapshot.materials.values).sorted { $0.name < $1.name }
        let activeMat = selectedMaterialID.flatMap { editorState.snapshot.materials[$0] } ?? materials.first

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Materials")
                        .font(.headline)
                    Spacer()
                    Button("+ New") {
                        let mat = MaterialResource(name: "Material \(materials.count + 1)")
                        if editorState.commit(.createMaterial(material: mat)) {
                            selectedMaterialID = mat.id
                        }
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.materials.createButton")

                    Button("Clean Unused") {
                        _ = editorState.commit(.removeUnusedResources)
                    }
                    .controlSize(.small)
                }

                // Material list
                VStack(spacing: 3) {
                    ForEach(materials, id: \.id) { mat in
                        let isSel = (activeMat?.id == mat.id)
                        HStack {
                            Circle()
                                .fill(Color(red: mat.baseColorFactor.x, green: mat.baseColorFactor.y, blue: mat.baseColorFactor.z))
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(.secondary, lineWidth: 0.5))
                            Text(mat.name)
                                .font(.caption.weight(isSel ? .semibold : .regular))
                            Spacer()
                            Text("\(editorState.snapshot.objectsUsingMaterial(mat.id).count) users")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(isSel ? Color.accentColor.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                        .onTapGesture { selectedMaterialID = mat.id }
                    }
                }

                if let mat = activeMat {
                    Divider()
                    materialPreviewSphere(mat)
                    materialPropertiesEditor(mat)
                }

                Divider()
                imageWellSection
            }
            .padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .onAppear {
            if selectedMaterialID == nil {
                selectedMaterialID = editorState.snapshot.materials.keys.sorted().first
            }
        }
        .accessibilityIdentifier("macpoly.materials.panel")
    }

    private func materialPreviewSphere(_ mat: MaterialResource) -> some View {
        let base = Color(
            red: min(1, max(0, pow(mat.baseColorFactor.x, 1.0 / 2.2))),
            green: min(1, max(0, pow(mat.baseColorFactor.y, 1.0 / 2.2))),
            blue: min(1, max(0, pow(mat.baseColorFactor.z, 1.0 / 2.2)))
        )
        let highlightOpacity = max(0.15, (1.0 - mat.roughnessFactor) * (0.45 + 0.55 * mat.metallicFactor))

        return HStack {
            Spacer()
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(highlightOpacity),
                                base,
                                base.opacity(0.35)
                            ],
                            center: UnitPoint(x: 0.34, y: 0.30),
                            startRadius: 4,
                            endRadius: 42
                        )
                    )
                    .frame(width: 78, height: 78)
                    .overlay(Circle().stroke(.secondary.opacity(0.4), lineWidth: 1))
                    .shadow(radius: 4)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .accessibilityLabel("Material Preview Sphere for \(mat.name)")
    }

    private func materialPropertiesEditor(_ mat: MaterialResource) -> some View {
        let images = Array(editorState.snapshot.images.values).sorted { $0.name < $1.name }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(mat.name).font(.subheadline.weight(.semibold))
                Spacer()
                Button("Duplicate") {
                    let newID = MaterialID()
                    if editorState.commit(.duplicateMaterial(materialID: mat.id, newID: newID)) {
                        selectedMaterialID = newID
                    }
                }
                .controlSize(.mini)

                Button("Select Users") {
                    let users = editorState.snapshot.objectsUsingMaterial(mat.id)
                    editorState.updateSelection { sel in
                        sel.mode = .object
                        sel.selectedObjectIDs = users
                        sel.activeObjectID = users.last
                    }
                }
                .controlSize(.mini)

                if let activeObj = editorState.activeObject, activeObj.kind.meshData != nil {
                    Button("Assign") {
                        _ = editorState.commit(.assignMaterial(objectID: activeObj.id, slotIndex: 0, materialID: mat.id))
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                }
            }

            // Base color sliders (linear RGB)
            colorChannelSlider("Base R", value: mat.baseColorFactor.x) { v in
                var copy = mat; copy.baseColorFactor.x = v
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            colorChannelSlider("Base G", value: mat.baseColorFactor.y) { v in
                var copy = mat; copy.baseColorFactor.y = v
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            colorChannelSlider("Base B", value: mat.baseColorFactor.z) { v in
                var copy = mat; copy.baseColorFactor.z = v
                _ = editorState.commit(.updateMaterial(material: copy))
            }

            colorChannelSlider("Metallic", value: mat.metallicFactor) { v in
                var copy = mat; copy.metallicFactor = v
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            colorChannelSlider("Roughness", value: mat.roughnessFactor) { v in
                var copy = mat; copy.roughnessFactor = v
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            colorChannelSlider("Normal Str", value: mat.normalScale, range: 0...2) { v in
                var copy = mat; copy.normalScale = v
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            colorChannelSlider("Occlusion", value: mat.occlusionStrength) { v in
                var copy = mat; copy.occlusionStrength = v
                _ = editorState.commit(.updateMaterial(material: copy))
            }

            Toggle("Double-Sided", isOn: Binding(
                get: { mat.doubleSided },
                set: { v in var copy = mat; copy.doubleSided = v; _ = editorState.commit(.updateMaterial(material: copy)) }
            ))
            .font(.caption)

            // Alpha Mode (Opaque / Mask + Cutoff)
            let isMask = !mat.alphaMode.isOpaque
            Toggle("Alpha Mask Coverage", isOn: Binding(
                get: { isMask },
                set: { m in
                    var copy = mat
                    copy.alphaMode = m ? .mask(cutoff: 0.5) : .opaque
                    _ = editorState.commit(.updateMaterial(material: copy))
                }
            ))
            .font(.caption)

            if case .mask(let cutoff) = mat.alphaMode {
                colorChannelSlider("Alpha Cutoff", value: cutoff) { v in
                    var copy = mat; copy.alphaMode = .mask(cutoff: v)
                    _ = editorState.commit(.updateMaterial(material: copy))
                }
            }

            // Texture map slot pickers (SURF-02)
            textureSlotPicker("Base Color Map (sRGB)", binding: mat.baseColorTexture, images: images) { newBinding in
                var copy = mat; copy.baseColorTexture = newBinding
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            textureSlotPicker("ORM Map (R:Occ G:Rough B:Metal)", binding: mat.metallicRoughnessTexture, images: images) { newBinding in
                var copy = mat; copy.metallicRoughnessTexture = newBinding
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            textureSlotPicker("Normal Map (Linear)", binding: mat.normalTexture, images: images) { newBinding in
                var copy = mat; copy.normalTexture = newBinding
                _ = editorState.commit(.updateMaterial(material: copy))
            }
            textureSlotPicker("Emissive Map (sRGB)", binding: mat.emissiveTexture, images: images) { newBinding in
                var copy = mat; copy.emissiveTexture = newBinding
                _ = editorState.commit(.updateMaterial(material: copy))
            }
        }
    }

    private func colorChannelSlider(
        _ title: String,
        value: Double,
        range: ClosedRange<Double> = 0...1,
        onChange: @escaping @MainActor (Double) -> Void
    ) -> some View {
        HStack {
            Text(title).font(.caption).frame(width: 72, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { newVal in MainActor.assumeIsolated { onChange(newVal) } }), in: range)
            Text(String(format: "%.2f", value)).font(.caption2.monospacedDigit()).frame(width: 34, alignment: .trailing)
        }
    }

    private func textureSlotPicker(
        _ title: String,
        binding: TextureBinding?,
        images: [PolyCore.ImageResource],
        onChange: @escaping @MainActor (TextureBinding?) -> Void
    ) -> some View {
        HStack {
            Text(title).font(.caption2).lineLimit(1)
            Spacer()
            Picker("", selection: Binding<ImageID?>(
                get: { binding?.imageID },
                set: { id in
                    MainActor.assumeIsolated {
                        if let id {
                            onChange(TextureBinding(imageID: id))
                        } else {
                            onChange(nil)
                        }
                    }
                }
            )) {
                Text("None").tag(ImageID?.none)
                ForEach(images, id: \.id) { img in
                    Text(img.isMissingOrCorrupt ? "⚠ \(img.name) (Repair)" : img.name)
                        .tag(ImageID?.some(img.id))
                }
            }
            .labelsHidden()
            .controlSize(.mini)
            .frame(maxWidth: 130)
        }
    }

    // MARK: - Embedded Image Well & Repair Controls (SURF-02 / DOC-02)

    private var imageWellSection: some View {
        let images = Array(editorState.snapshot.images.values).sorted { $0.name < $1.name }
        return GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Embedded Images (\(images.count))")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Import PNG/JPEG…") {
                        importNewImage()
                    }
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.images.importButton")
                }

                if images.isEmpty {
                    Text("No embedded images yet. Import PNG or JPEG maps to assign them to materials.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(images, id: \.id) { img in
                        HStack {
                            if img.isMissingOrCorrupt {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                            } else {
                                Image(systemName: "photo")
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(img.name).font(.caption.weight(.medium))
                                Text(img.isMissingOrCorrupt ? "Missing / Corrupt — Repair Required" : "\(img.width)×\(img.height) \(img.format.rawValue.uppercased())")
                                    .font(.caption2)
                                    .foregroundStyle(img.isMissingOrCorrupt ? .red : .secondary)
                            }
                            Spacer()
                            Button(img.isMissingOrCorrupt ? "Relink / Replace…" : "Replace…") {
                                relinkImage(existingID: img.id)
                            }
                            .controlSize(.mini)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("macpoly.images.relink.\(img.name)")
                        }
                    }
                }
            }
        }
    }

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
