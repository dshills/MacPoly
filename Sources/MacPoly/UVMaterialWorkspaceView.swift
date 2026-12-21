import AppKit
import SwiftUI
import UniformTypeIdentifiers
import simd
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import PolyGeometry

// MARK: - 2D Interactive UV Canvas (SURF-01)

public struct UVCanvasView: View {
    @State private var tile = 1001
    private var tileU: Int { (tile - 1001) % 10 }
    private var tileV: Int { (tile - 1001) / 10 }

    @Bindable var editorState: DocumentEditorState

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    MeshLayerControls(editor: editorState, tile: $tile)
                    Divider().frame(height: 16)
                    Picker("Texture", selection: $editorState.uvOptions.packTextureSize) {
                        ForEach([256, 512, 1024, 2048, 4096, 8192], id: \.self) { n in
                            Text("\(String(n))²").tag(UInt32(n))
                        }
                    }.frame(width: 120)
                    Stepper("Margin \(editorState.uvOptions.packPaddingPixels) px",
                            value: $editorState.uvOptions.packPaddingPixels, in: 0...64)
                }.controlSize(.small).padding(.horizontal, 8).padding(.vertical, 5)
            }
            Divider()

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
                    Button("Pack Islands") { editorState.packUVIslands() }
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
                    Divider().frame(height: 16)
                    Toggle(isOn: Binding(
                        get: { editorState.isTexturePaintModeEnabled },
                        set: { editorState.setTexturePaintMode($0) }
                    )) {
                        Label("Paint on 3D Mesh", systemImage: "paintbrush.fill")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.uv.texturePaintToggle")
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
                                        x: tileRect.minX + CGFloat(uv.x - Float(tileU)) * side,
                                        y: tileRect.minY + CGFloat(uv.y - Float(tileV)) * side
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
                                for i in start..<(start+count) where corners[i].flags & PG_CORNER_UV_PINNED.rawValue != 0 {
                                    let uv = corners[i].uv
                                    let x = tileRect.minX + CGFloat(uv.x - Float(tileU)) * side
                                    let y = tileRect.minY + CGFloat(uv.y - Float(tileV)) * side
                                    let pin = Path(ellipseIn: CGRect(x: x-3, y: y-3, width: 6, height: 6))
                                    context.fill(pin, with: .color(.pink))
                                    context.stroke(pin, with: .color(.white), lineWidth: 1)
                                }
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
                    Text("(\(tileU),\(tileV))")
                        .font(.caption2.monospacedDigit())
                        .position(x: origin.x - 10, y: origin.y - 12)
                    Text("U → \(tileU+1)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                        .position(x: origin.x + side * 0.5, y: origin.y - 12)
                    Text("V ↓ \(tileV+1)")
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
        let u = Float((location.x - tileOrigin.x) / tileSide) + Float(tileU)
        let v = Float((location.y - tileOrigin.y) / tileSide) + Float(tileV)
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
                var path = Path()
                for i in 0..<count {
                    let uv = corners[start+i].uv
                    let point = CGPoint(x: CGFloat(uv.x), y: CGFloat(uv.y))
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
                guard path.contains(CGPoint(x: CGFloat(u), y: CGFloat(v))) else { continue }
                let additive = NSEvent.modifierFlags.contains(.shift)
                editorState.updateSelection { sel in
                    sel.domain = .face
                    if additive {
                        if sel.selectedFaceIDs.contains(face.id) {
                            sel.selectedFaceIDs.remove(face.id)
                            sel.selectedCornerIDs.subtract(faceCornerIDs)
                        } else {
                            sel.selectedFaceIDs.insert(face.id)
                            sel.selectedCornerIDs.formUnion(faceCornerIDs)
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
    @Environment(\.studioColors) private var colors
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
                texturePaintSection
                Divider()
                imageWellSection
            }
            .padding(10)
        }
        .groupBoxStyle(AppleStudioGroupBoxStyle())
        .background(colors.sidebar)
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
        let coatOpacity = mat.clearcoatFactor * (1.0 - mat.clearcoatRoughness * 0.65) * 0.75
        let sheenColor = Color(
            red: min(1, max(0, pow(mat.sheenColor.x, 1.0 / 2.2))),
            green: min(1, max(0, pow(mat.sheenColor.y, 1.0 / 2.2))),
            blue: min(1, max(0, pow(mat.sheenColor.z, 1.0 / 2.2)))
        )
        let hasSheen = (mat.sheenColor.x + mat.sheenColor.y + mat.sheenColor.z) > 0.01

        return HStack {
            Spacer()
            ZStack {
                if mat.transmissionFactor > 0.05 {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color.secondary.opacity(0.22), Color.primary.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 78, height: 78)
                }

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color.white.opacity(highlightOpacity),
                                base.opacity(max(0.22, 1.0 - mat.transmissionFactor * 0.72)),
                                base.opacity(max(0.15, 0.35 * (1.0 - mat.transmissionFactor * 0.5)))
                            ],
                            center: UnitPoint(x: 0.34, y: 0.30),
                            startRadius: 4,
                            endRadius: 42
                        )
                    )
                    .frame(width: 78, height: 78)

                if coatOpacity > 0.05 {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white.opacity(coatOpacity), Color.clear],
                                center: UnitPoint(x: 0.28, y: 0.24),
                                startRadius: 1,
                                endRadius: 22
                            )
                        )
                        .frame(width: 78, height: 78)
                }

                if hasSheen {
                    Circle()
                        .strokeBorder(sheenColor.opacity(0.75 * (1.0 - mat.sheenRoughness * 0.4)), lineWidth: 2.5)
                        .blur(radius: 1.0)
                        .frame(width: 76, height: 76)
                }

                Circle()
                    .stroke(.secondary.opacity(0.4), lineWidth: 1)
                    .frame(width: 78, height: 78)
            }
            .shadow(radius: 4)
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

            // 1-Click PBR Material Presets (V1.1)
            MaterialPresetsGridView(material: mat) { updated in
                _ = editorState.commit(.updateMaterial(material: updated))
            }

            // V1.6 Procedural Shader Node Graph Section
            shaderNodeGraphSection(mat)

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

            // Collapsible Extended PBR 2.0 (Clearcoat, Transmission/Glass, IOR, Sheen)
            AdvancedPBRMaterialSectionView(material: mat) { updated in
                _ = editorState.commit(.updateMaterial(material: updated))
            }

            Toggle("Double-Sided", isOn: Binding(
                get: { mat.doubleSided },
                set: { v in var copy = mat; copy.doubleSided = v; _ = editorState.commit(.updateMaterial(material: copy)) }
            ))
            .font(.caption)

            Picker("Alpha", selection: Binding(
                get: { mat.alphaMode.isOpaque ? 0 : (mat.alphaMode == .blend ? 2 : 1) },
                set: { mode in
                    var copy = mat
                    copy.alphaMode = mode == 0 ? .opaque : (mode == 2 ? .blend : .mask(cutoff: 0.5))
                    _ = editorState.commit(.updateMaterial(material: copy))
                }
            )) {
                Text("Opaque").tag(0)
                Text("Cutout").tag(1)
                Text("Blend").tag(2)
            }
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
            textureSlotPicker("Occlusion Map (Linear)", binding: mat.occlusionTexture, images: images) { newBinding in
                var copy = mat; copy.occlusionTexture = newBinding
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

    // MARK: - V1.6 Procedural Shader Node Graph Section

    private func shaderNodeGraphSection(_ mat: MaterialResource) -> some View {
        let presets: [(title: String, key: String)] = [
            ("Marble", "marble"),
            ("Voronoi", "voronoi"),
            ("Wood", "wood"),
            ("Brushed Metal", "brushedmetal"),
            ("Checker", "checker")
        ]
        let columns = [GridItem(.adaptive(minimum: 74), spacing: 5)]

        return GroupBox {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Label("Shader Node Graph", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("Open Node Editor") {
                        editorState.openNodeEditor(mode: .shader, materialID: mat.id)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("macpoly.materials.shaderNodes.openEditor")
                }

                if let graph = mat.shaderGraph {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Text("\(graph.name) · \(graph.nodes.count) nodes")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button("Bake") {
                            editorState.activeNodeShaderMaterialID = mat.id
                            editorState.bakeShaderGraphToActiveMaterial(resolution: 256)
                        }
                        .controlSize(.mini)
                        .buttonStyle(.bordered)
                        .help("Bake procedural shader graph maps onto '\(mat.name)'")

                        Button {
                            editorState.setShaderGraph(nil, for: mat.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                        .help("Clear Shader Node Graph")
                    }
                } else {
                    Text("Pick a procedural preset or open the Node Editor to author custom PBR graphs.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, alignment: .leading, spacing: 5) {
                    ForEach(presets, id: \.key) { preset in
                        Button {
                            editorState.activeNodeShaderMaterialID = mat.id
                            editorState.applyShaderNodePreset(preset.key, bakeToMaterial: true)
                        } label: {
                            Text(preset.title)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 3)
                                .padding(.horizontal, 6)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                                .overlay(Capsule().stroke(Color.orange.opacity(0.35), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("macpoly.materials.shaderNodes.preset.\(preset.key)")
                    }
                }
            }
        }
        .accessibilityIdentifier("macpoly.materials.shaderNodes")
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

    @ViewBuilder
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
                    Text(img.isMissingOrCorrupt ? "⚠ \(img.name) (Repair)" : img.name)
                        .tag(ImageID?.some(img.id))
                }
            }
            .labelsHidden()
            .controlSize(.mini)
            .frame(maxWidth: 130)
        }
        if let binding, let mesh = editorState.activeMeshHandle {
            Picker("Coordinates", selection: Binding<UInt32?>(
                get: { binding.uvLayerID },
                set: { id in
                    var changed = binding
                    changed.uvLayerID = id
                    onChange(changed)
                }
            )) {
                Text("Render Map").tag(UInt32?.none)
                ForEach(mesh.uvLayers) { layer in Text(layer.name).tag(Optional(layer.id)) }
            }.controlSize(.mini)
        }
    }

    // MARK: - V1.3 3D Texture Paint Controls

    private var texturePaintSection: some View {
        let brushColorBinding = Binding<Color>(
            get: {
                let c = editorState.paintBrushSettings.color
                return Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z), opacity: Double(c.w))
            },
            set: { newColor in
                if let nsColor = NSColor(newColor).usingColorSpace(.sRGB) {
                    editorState.paintBrushSettings.color = SIMD4<Float>(
                        Float(nsColor.redComponent),
                        Float(nsColor.greenComponent),
                        Float(nsColor.blueComponent),
                        Float(nsColor.alphaComponent)
                    )
                }
            }
        )

        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("3D Texture Paint", systemImage: "paintbrush.pointed.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Toggle("Paint on 3D Mesh", isOn: Binding(
                        get: { editorState.isTexturePaintModeEnabled },
                        set: { editorState.setTexturePaintMode($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.materials.paintOn3DMeshToggle")
                }

                TilePaintControls(editor: editorState)
                if editorState.isTexturePaintModeEnabled {
                    Text("Drag directly on the active 3D mesh in the viewport to paint onto its Base Color texture. Option-drag to orbit.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    ColorPicker("Brush Color", selection: brushColorBinding, supportsOpacity: true)
                        .font(.caption)
                    Spacer()
                    Toggle("Eraser", isOn: $editorState.paintBrushSettings.erase)
                        .controlSize(.small)
                        .font(.caption)
                }

                HStack {
                    Text("Radius")
                        .font(.caption)
                        .frame(width: 58, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { Double(editorState.paintBrushSettings.radiusPixels) },
                            set: { editorState.paintBrushSettings.radiusPixels = Float($0) }
                        ),
                        in: 2.0...128.0
                    )
                    Text("\(Int(editorState.paintBrushSettings.radiusPixels.rounded())) px")
                        .font(.caption2.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }

                HStack {
                    Text("Strength")
                        .font(.caption)
                        .frame(width: 58, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { Double(editorState.paintBrushSettings.strength) },
                            set: { editorState.paintBrushSettings.strength = Float($0) }
                        ),
                        in: 0.05...1.0
                    )
                    Text(String(format: "%.0f%%", editorState.paintBrushSettings.strength * 100.0))
                        .font(.caption2.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }

                HStack {
                    Text("Hardness")
                        .font(.caption)
                        .frame(width: 58, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { Double(editorState.paintBrushSettings.hardness) },
                            set: { editorState.paintBrushSettings.hardness = Float($0) }
                        ),
                        in: 0.0...0.98
                    )
                    Text(String(format: "%.0f%%", editorState.paintBrushSettings.hardness * 100.0))
                        .font(.caption2.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }
            }
        }
        .accessibilityIdentifier("macpoly.materials.texturePaint")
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

// MARK: - Extended PBR 2.0 Material Presets & Collapsible Controls (V1.1)

public enum StudioMaterialPreset: String, CaseIterable, Identifiable, Sendable {
    case brushedAluminum = "Brushed Aluminum"
    case clearcoatRed = "Clearcoat Red"
    case frostedGlass = "Frosted Glass"
    case matteCeramic = "Matte Ceramic"
    case warmOak = "Warm Oak"
    case darkStone = "Dark Stone"
    case diamondFire = "Diamond Fire"
    case roseGold = "18k Rose Gold"
    case anodizedTitanium = "Anodized Titanium"
    case iridescentPearl = "Iridescent Pearl"
    case carraraMarble = "Carrara Marble"
    case venetianTerrazzo = "Venetian Terrazzo"
    case imperialJade = "Imperial Jade"
    case warmBeeswax = "Warm Beeswax"
    case ashlarMasonry = "Ashlar Stone"
    case twillCarbon = "Twill Carbon"
    case oceanRipples = "Ocean Ripples"
    case hammeredCopper = "Hammered Copper"
    case hexMosaicTile = "Hex Mosaic"
    case cathedralStainedGlass = "Stained Glass"
    case forgedDamascusSteel = "Damascus Steel"
    case cyberCircuitPCB = "Cyber Circuit"
    case scallopedSlateScales = "Dragon Scales"
    case oakHerringboneParquet = "Oak Herringbone"
    case baroqueGoldFiligree = "Gold Filigree"
    case fracturedGlacialIce = "Glacial Ice"
    case cashmereKnittedFabric = "Cashmere Knit"
    case europeanCobblestone = "Old Cobblestone"
    case moroccanZelligeTile = "Moroccan Zellige"
    case volcanicMagmaBasalt = "Volcanic Magma"
    case aztecTempleCarving = "Aztec Stone Relief"
    case cyberNeonMatrix = "Cyber Neon Matrix"
    case gatsbyArtDecoFan = "Gatsby Art-Deco"
    case holographicPrismFoil = "Holographic Foil"
    case martianCrackedRegolith = "Martian Regolith"
    case wovenNaturalRattan = "Woven Rattan"
    case velvetEmeraldMoss = "Emerald Moss"
    case celticInterlaceKnot = "Celtic Knotwork"
    case lustrousMotherOfPearl = "Mother of Pearl"
    case kintsugiGoldPorcelain = "Kintsugi Gold"
    case glowingArcaneRunes = "Arcane Runes"
    case mediterraneanBarrelTile = "Terracotta Tile"
    case bioluminescentReefCoral = "Bio-Coral Glow"
    case venetianMarmorino = "Venetian Plaster"
    case australianFireOpal = "Black Fire Opal"
    case chesterfieldQuilted = "Quilted Leather"
    case alpineStainedPlanks = "Alpine Oak Planks"
    case imperialCloisonne = "Ming Cloisonné"
    case celestialLapisVault = "Lapis Starfield"
    case verdigrisPatinaCopper = "Verdigris Copper"
    case edoSeigaihaBrocade = "Edo Seigaiha Wave"
    case petraCarvedSandstone = "Petra Sandstone"
    case lagoonCausticWater = "Lagoon Caustics"
    case neonRainGlass = "Neon Rain Glass"
    case aerospaceTitaniumHex = "Titanium Hex Armor"
    case venetianMuranoSwirl = "Murano Swirl Glass"
    case italianRenaissanceFresco = "Renaissance Fresco"
    case muchaGildedNouveau = "Gilded Art-Nouveau"
    case quantumAuroraPlasma = "Quantum Aurora Core"
    case incaPolygonalAshlar = "Inca Granite Ashlar"
    case andeanAlpacaTapestry = "Andean Tapestry"
    case karnakHieroglyphs = "Karnak Hieroglyphs"
    case saharaSandRipples = "Sahara Sand Ripples"
    case kyotoSakuraBlossoms = "Kyoto Sakura Petals"
    case backlitShojiLattice = "Backlit Shoji Screen"
    case alpineFrostedSnow = "Alpine Frosted Snow"
    case bavarianTudorTimber = "Bavarian Tudor Timber"
    case royalDamaskSilk = "Royal Damask Silk"
    case galaxyNebulaCrystal = "Galaxy Nebula Crystal"
    case giantsCausewayBasalt = "Causeway Hex Basalt"
    case florentineGoldLeaf = "Florentine 24k Gold Leaf"
    case bioluminescentMycelium = "Bioluminescent Mycelium"
    case persianSilkCarpet = "Persian Silk Carpet"
    case glacierBlueIce = "Himalayan Glacier Blue Ice"
    case tibetanMandalaGold = "Tibetan Mandala Gold"
    case bioluminescentJellyfish = "Bioluminescent Moon Jelly"
    case wroughtIronScrollwork = "Victorian Wrought Iron"

    public var id: String { rawValue }

    public var swatchColor: Color {
        switch self {
        case .brushedAluminum: return Color(red: 0.85, green: 0.87, blue: 0.90)
        case .clearcoatRed: return Color(red: 0.82, green: 0.14, blue: 0.14)
        case .frostedGlass: return Color(red: 0.78, green: 0.90, blue: 0.98)
        case .matteCeramic: return Color(red: 0.91, green: 0.89, blue: 0.86)
        case .warmOak: return Color(red: 0.64, green: 0.44, blue: 0.26)
        case .darkStone: return Color(red: 0.28, green: 0.30, blue: 0.32)
        case .diamondFire: return Color(red: 0.90, green: 0.96, blue: 1.00)
        case .roseGold: return Color(red: 0.95, green: 0.70, blue: 0.56)
        case .anodizedTitanium: return Color(red: 0.44, green: 0.64, blue: 0.94)
        case .iridescentPearl: return Color(red: 0.94, green: 0.86, blue: 0.96)
        case .carraraMarble: return Color(red: 0.92, green: 0.91, blue: 0.89)
        case .venetianTerrazzo: return Color(red: 0.78, green: 0.68, blue: 0.58)
        case .imperialJade: return Color(red: 0.14, green: 0.64, blue: 0.38)
        case .warmBeeswax: return Color(red: 0.96, green: 0.76, blue: 0.38)
        case .ashlarMasonry: return Color(red: 0.56, green: 0.52, blue: 0.46)
        case .twillCarbon: return Color(red: 0.16, green: 0.18, blue: 0.20)
        case .oceanRipples: return Color(red: 0.08, green: 0.36, blue: 0.56)
        case .hammeredCopper: return Color(red: 0.84, green: 0.46, blue: 0.26)
        case .hexMosaicTile: return Color(red: 0.14, green: 0.58, blue: 0.64)
        case .cathedralStainedGlass: return Color(red: 0.72, green: 0.18, blue: 0.58)
        case .forgedDamascusSteel: return Color(red: 0.64, green: 0.68, blue: 0.74)
        case .cyberCircuitPCB: return Color(red: 0.05, green: 0.24, blue: 0.36)
        case .scallopedSlateScales: return Color(red: 0.14, green: 0.34, blue: 0.28)
        case .oakHerringboneParquet: return Color(red: 0.56, green: 0.36, blue: 0.18)
        case .baroqueGoldFiligree: return Color(red: 0.88, green: 0.68, blue: 0.24)
        case .fracturedGlacialIce: return Color(red: 0.56, green: 0.86, blue: 0.98)
        case .cashmereKnittedFabric: return Color(red: 0.68, green: 0.16, blue: 0.22)
        case .europeanCobblestone: return Color(red: 0.44, green: 0.42, blue: 0.40)
        case .moroccanZelligeTile: return Color(red: 0.08, green: 0.56, blue: 0.64)
        case .volcanicMagmaBasalt: return Color(red: 0.96, green: 0.32, blue: 0.06)
        case .aztecTempleCarving: return Color(red: 0.56, green: 0.48, blue: 0.36)
        case .cyberNeonMatrix: return Color(red: 0.08, green: 0.88, blue: 0.98)
        case .gatsbyArtDecoFan: return Color(red: 0.08, green: 0.42, blue: 0.32)
        case .holographicPrismFoil: return Color(red: 0.72, green: 0.56, blue: 0.98)
        case .martianCrackedRegolith: return Color(red: 0.68, green: 0.28, blue: 0.14)
        case .wovenNaturalRattan: return Color(red: 0.72, green: 0.54, blue: 0.30)
        case .velvetEmeraldMoss: return Color(red: 0.16, green: 0.44, blue: 0.14)
        case .celticInterlaceKnot: return Color(red: 0.78, green: 0.60, blue: 0.24)
        case .lustrousMotherOfPearl: return Color(red: 0.88, green: 0.92, blue: 0.94)
        case .kintsugiGoldPorcelain: return Color(red: 0.14, green: 0.26, blue: 0.44)
        case .glowingArcaneRunes: return Color(red: 0.24, green: 0.68, blue: 0.96)
        case .mediterraneanBarrelTile: return Color(red: 0.76, green: 0.34, blue: 0.18)
        case .bioluminescentReefCoral: return Color(red: 0.12, green: 0.88, blue: 0.74)
        case .venetianMarmorino: return Color(red: 0.86, green: 0.82, blue: 0.76)
        case .australianFireOpal: return Color(red: 0.16, green: 0.24, blue: 0.56)
        case .chesterfieldQuilted: return Color(red: 0.42, green: 0.18, blue: 0.08)
        case .alpineStainedPlanks: return Color(red: 0.46, green: 0.28, blue: 0.14)
        case .imperialCloisonne: return Color(red: 0.08, green: 0.56, blue: 0.62)
        case .celestialLapisVault: return Color(red: 0.10, green: 0.18, blue: 0.56)
        case .verdigrisPatinaCopper: return Color(red: 0.24, green: 0.64, blue: 0.56)
        case .edoSeigaihaBrocade: return Color(red: 0.12, green: 0.22, blue: 0.48)
        case .petraCarvedSandstone: return Color(red: 0.80, green: 0.50, blue: 0.36)
        case .lagoonCausticWater: return Color(red: 0.16, green: 0.82, blue: 0.84)
        case .neonRainGlass: return Color(red: 0.12, green: 0.64, blue: 0.92)
        case .aerospaceTitaniumHex: return Color(red: 0.56, green: 0.62, blue: 0.70)
        case .venetianMuranoSwirl: return Color(red: 0.18, green: 0.48, blue: 0.86)
        case .italianRenaissanceFresco: return Color(red: 0.84, green: 0.58, blue: 0.36)
        case .muchaGildedNouveau: return Color(red: 0.88, green: 0.72, blue: 0.24)
        case .quantumAuroraPlasma: return Color(red: 0.14, green: 0.92, blue: 0.76)
        case .incaPolygonalAshlar: return Color(red: 0.56, green: 0.54, blue: 0.48)
        case .andeanAlpacaTapestry: return Color(red: 0.84, green: 0.16, blue: 0.22)
        case .karnakHieroglyphs: return Color(red: 0.84, green: 0.72, blue: 0.50)
        case .saharaSandRipples: return Color(red: 0.88, green: 0.62, blue: 0.34)
        case .kyotoSakuraBlossoms: return Color(red: 0.98, green: 0.72, blue: 0.82)
        case .backlitShojiLattice: return Color(red: 0.98, green: 0.80, blue: 0.44)
        case .alpineFrostedSnow: return Color(red: 0.90, green: 0.95, blue: 1.0)
        case .bavarianTudorTimber: return Color(red: 0.42, green: 0.30, blue: 0.20)
        case .royalDamaskSilk: return Color(red: 0.56, green: 0.14, blue: 0.22)
        case .galaxyNebulaCrystal: return Color(red: 0.48, green: 0.24, blue: 0.94)
        case .giantsCausewayBasalt: return Color(red: 0.28, green: 0.30, blue: 0.32)
        case .florentineGoldLeaf: return Color(red: 0.98, green: 0.78, blue: 0.24)
        case .bioluminescentMycelium: return Color(red: 0.08, green: 0.92, blue: 0.86)
        case .persianSilkCarpet: return Color(red: 0.60, green: 0.10, blue: 0.14)
        case .glacierBlueIce: return Color(red: 0.24, green: 0.72, blue: 0.95)
        case .tibetanMandalaGold: return Color(red: 0.92, green: 0.72, blue: 0.22)
        case .bioluminescentJellyfish: return Color(red: 0.92, green: 0.24, blue: 0.86)
        case .wroughtIronScrollwork: return Color(red: 0.16, green: 0.18, blue: 0.20)
        }
    }

    public func apply(to material: MaterialResource) -> MaterialResource {
        var copy = material
        switch self {
        case .brushedAluminum:
            copy.baseColorFactor = SIMD4<Double>(0.84, 0.86, 0.89, 1.0)
            copy.metallicFactor = 0.95
            copy.roughnessFactor = 0.28
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.1
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .clearcoatRed:
            copy.baseColorFactor = SIMD4<Double>(0.68, 0.04, 0.04, 1.0)
            copy.metallicFactor = 0.15
            copy.roughnessFactor = 0.32
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .frostedGlass:
            copy.baseColorFactor = SIMD4<Double>(0.92, 0.96, 1.0, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.22
            copy.clearcoatFactor = 0.25
            copy.clearcoatRoughness = 0.08
            copy.transmissionFactor = 0.92
            copy.ior = 1.52
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = true
        case .matteCeramic:
            copy.baseColorFactor = SIMD4<Double>(0.86, 0.84, 0.80, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.65
            copy.clearcoatFactor = 0.20
            copy.clearcoatRoughness = 0.18
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.sheenColor = SIMD3<Double>(0.15, 0.14, 0.13)
            copy.sheenRoughness = 0.6
            copy.doubleSided = false
        case .warmOak:
            copy.baseColorFactor = SIMD4<Double>(0.42, 0.24, 0.11, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.52
            copy.clearcoatFactor = 0.30
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.sheenColor = SIMD3<Double>(0.18, 0.12, 0.06)
            copy.sheenRoughness = 0.7
            copy.doubleSided = false
        case .darkStone:
            copy.baseColorFactor = SIMD4<Double>(0.14, 0.15, 0.16, 1.0)
            copy.metallicFactor = 0.05
            copy.roughnessFactor = 0.78
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.2
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.sheenColor = SIMD3<Double>(0.08, 0.09, 0.10)
            copy.sheenRoughness = 0.85
            copy.doubleSided = false
        case .diamondFire:
            copy.baseColorFactor = SIMD4<Double>(0.98, 0.99, 1.0, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.015
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.01
            copy.transmissionFactor = 0.96
            copy.ior = 2.417
            copy.dispersion = 0.88
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .roseGold:
            copy.baseColorFactor = SIMD4<Double>(0.95, 0.68, 0.52, 1.0)
            copy.metallicFactor = 0.98
            copy.roughnessFactor = 0.15
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.1
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .anodizedTitanium:
            copy.baseColorFactor = SIMD4<Double>(0.76, 0.80, 0.86, 1.0)
            copy.metallicFactor = 0.96
            copy.roughnessFactor = 0.16
            copy.clearcoatFactor = 0.35
            copy.clearcoatRoughness = 0.08
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.95
            copy.iridescenceThicknessNM = 390.0
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .iridescentPearl:
            copy.baseColorFactor = SIMD4<Double>(0.92, 0.90, 0.94, 1.0)
            copy.metallicFactor = 0.15
            copy.roughnessFactor = 0.12
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.04
            copy.transmissionFactor = 0.0
            copy.ior = 1.55
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.90
            copy.iridescenceThicknessNM = 540.0
            copy.sheenColor = SIMD3<Double>(0.95, 0.88, 1.0)
            copy.sheenRoughness = 0.25
            copy.surfacePattern = .none
            copy.doubleSided = false
        case .carraraMarble:
            copy.baseColorFactor = SIMD4<Double>(0.90, 0.89, 0.86, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.14
            copy.clearcoatFactor = 0.55
            copy.clearcoatRoughness = 0.08
            copy.transmissionFactor = 0.0
            copy.ior = 1.52
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.surfacePattern = .marble
            copy.patternScale = 2.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .venetianTerrazzo:
            copy.baseColorFactor = SIMD4<Double>(0.84, 0.80, 0.74, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.24
            copy.clearcoatFactor = 0.40
            copy.clearcoatRoughness = 0.12
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.surfacePattern = .terrazzo
            copy.patternScale = 2.6
            copy.subsurfaceFactor = 0.0
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .imperialJade:
            copy.baseColorFactor = SIMD4<Double>(0.08, 0.44, 0.24, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.12
            copy.clearcoatFactor = 0.85
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.0
            copy.ior = 1.66
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.surfacePattern = .marble
            copy.patternScale = 2.8
            copy.subsurfaceFactor = 0.78
            copy.subsurfaceColor = SIMD3<Double>(0.18, 0.92, 0.46)
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .warmBeeswax:
            copy.baseColorFactor = SIMD4<Double>(0.90, 0.74, 0.44, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.34
            copy.clearcoatFactor = 0.28
            copy.clearcoatRoughness = 0.18
            copy.transmissionFactor = 0.0
            copy.ior = 1.44
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.surfacePattern = .none
            copy.subsurfaceFactor = 0.88
            copy.subsurfaceColor = SIMD3<Double>(1.0, 0.50, 0.14)
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .ashlarMasonry:
            copy.baseColorFactor = SIMD4<Double>(0.52, 0.48, 0.43, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.76
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.2
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .brick
            copy.patternScale = 1.25
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .twillCarbon:
            copy.baseColorFactor = SIMD4<Double>(0.055, 0.06, 0.068, 1.0)
            copy.metallicFactor = 0.22
            copy.roughnessFactor = 0.24
            copy.clearcoatFactor = 0.85
            copy.clearcoatRoughness = 0.05
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .carbonWeave
            copy.patternScale = 4.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .oceanRipples:
            copy.baseColorFactor = SIMD4<Double>(0.018, 0.055, 0.095, 1.0)
            copy.metallicFactor = 0.08
            copy.roughnessFactor = 0.025
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.015
            copy.transmissionFactor = 0.0
            copy.ior = 1.333
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .waterRipples
            copy.patternScale = 1.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .hammeredCopper:
            copy.baseColorFactor = SIMD4<Double>(0.88, 0.48, 0.24, 1.0)
            copy.metallicFactor = 0.98
            copy.roughnessFactor = 0.18
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.1
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.12
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .hammeredMetal
            copy.patternScale = 3.6
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .hexMosaicTile:
            copy.baseColorFactor = SIMD4<Double>(0.12, 0.48, 0.54, 1.0)
            copy.metallicFactor = 0.18
            copy.roughnessFactor = 0.16
            copy.clearcoatFactor = 0.90
            copy.clearcoatRoughness = 0.05
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.28
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .hexMosaic
            copy.patternScale = 2.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .cathedralStainedGlass:
            copy.baseColorFactor = SIMD4<Double>(0.85, 0.55, 0.78, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.06
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.86
            copy.ior = 1.52
            copy.dispersion = 0.25
            copy.iridescenceFactor = 0.18
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .stainedGlass
            copy.patternScale = 1.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .forgedDamascusSteel:
            copy.baseColorFactor = SIMD4<Double>(0.76, 0.79, 0.84, 1.0)
            copy.metallicFactor = 0.98
            copy.roughnessFactor = 0.14
            copy.clearcoatFactor = 0.30
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.10
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .damascusSteel
            copy.patternScale = 2.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .cyberCircuitPCB:
            copy.baseColorFactor = SIMD4<Double>(0.04, 0.16, 0.28, 1.0)
            copy.metallicFactor = 0.55
            copy.roughnessFactor = 0.22
            copy.clearcoatFactor = 0.85
            copy.clearcoatRoughness = 0.05
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.22
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .circuitTrace
            copy.patternScale = 2.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .scallopedSlateScales:
            copy.baseColorFactor = SIMD4<Double>(0.10, 0.34, 0.28, 1.0)
            copy.metallicFactor = 0.35
            copy.roughnessFactor = 0.22
            copy.clearcoatFactor = 0.70
            copy.clearcoatRoughness = 0.08
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.45
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .scales
            copy.patternScale = 2.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .oakHerringboneParquet:
            copy.baseColorFactor = SIMD4<Double>(0.48, 0.29, 0.14, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.24
            copy.clearcoatFactor = 0.65
            copy.clearcoatRoughness = 0.10
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .herringbone
            copy.patternScale = 1.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .baroqueGoldFiligree:
            copy.baseColorFactor = SIMD4<Double>(0.24, 0.05, 0.08, 1.0)
            copy.metallicFactor = 0.62
            copy.roughnessFactor = 0.28
            copy.clearcoatFactor = 0.85
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .goldFiligree
            copy.patternScale = 1.6
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .fracturedGlacialIce:
            copy.baseColorFactor = SIMD4<Double>(0.48, 0.82, 0.96, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.14
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.04
            copy.transmissionFactor = 0.0
            copy.ior = 1.31
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.22
            copy.subsurfaceFactor = 0.42
            copy.subsurfaceColor = SIMD3<Double>(0.20, 0.72, 0.98)
            copy.surfacePattern = .crackedIce
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .cashmereKnittedFabric:
            copy.baseColorFactor = SIMD4<Double>(0.58, 0.10, 0.14, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.82
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.2
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .knittedFabric
            copy.patternScale = 2.4
            copy.sheenColor = SIMD3<Double>(0.95, 0.58, 0.62)
            copy.sheenRoughness = 0.65
            copy.doubleSided = false
        case .europeanCobblestone:
            copy.baseColorFactor = SIMD4<Double>(0.42, 0.40, 0.38, 1.0)
            copy.metallicFactor = 0.04
            copy.roughnessFactor = 0.48
            copy.clearcoatFactor = 0.30
            copy.clearcoatRoughness = 0.18
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .cobblestone
            copy.patternScale = 1.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .moroccanZelligeTile:
            copy.baseColorFactor = SIMD4<Double>(0.10, 0.54, 0.62, 1.0)
            copy.metallicFactor = 0.06
            copy.roughnessFactor = 0.12
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.04
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.22
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .moroccanZellige
            copy.patternScale = 1.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .volcanicMagmaBasalt:
            copy.baseColorFactor = SIMD4<Double>(0.24, 0.22, 0.22, 1.0)
            copy.metallicFactor = 0.08
            copy.roughnessFactor = 0.72
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.1
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .obsidianLava
            copy.patternScale = 0.95
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .aztecTempleCarving:
            copy.baseColorFactor = SIMD4<Double>(0.54, 0.48, 0.38, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.74
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.2
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .aztecCarving
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .cyberNeonMatrix:
            copy.baseColorFactor = SIMD4<Double>(0.10, 0.12, 0.18, 1.0)
            copy.metallicFactor = 0.65
            copy.roughnessFactor = 0.24
            copy.clearcoatFactor = 0.80
            copy.clearcoatRoughness = 0.05
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.25
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .bioluminescentCircuit
            copy.patternScale = 1.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .gatsbyArtDecoFan:
            copy.baseColorFactor = SIMD4<Double>(0.04, 0.30, 0.24, 1.0)
            copy.metallicFactor = 0.48
            copy.roughnessFactor = 0.16
            copy.clearcoatFactor = 0.95
            copy.clearcoatRoughness = 0.04
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .artDecoChevron
            copy.patternScale = 1.6
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .holographicPrismFoil:
            copy.baseColorFactor = SIMD4<Double>(0.86, 0.88, 0.96, 1.0)
            copy.metallicFactor = 0.94
            copy.roughnessFactor = 0.08
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.85
            copy.iridescenceThicknessNM = 540.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .holographicPrism
            copy.patternScale = 2.0
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .martianCrackedRegolith:
            copy.baseColorFactor = SIMD4<Double>(0.58, 0.20, 0.09, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.88
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.1
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .crackedEarth
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .wovenNaturalRattan:
            copy.baseColorFactor = SIMD4<Double>(0.68, 0.48, 0.24, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.56
            copy.clearcoatFactor = 0.15
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .wovenRattan
            copy.patternScale = 2.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .velvetEmeraldMoss:
            copy.baseColorFactor = SIMD4<Double>(0.24, 0.38, 0.18, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.92
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.2
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .emeraldMoss
            copy.patternScale = 1.2
            copy.sheenColor = SIMD3<Double>(0.42, 0.78, 0.22)
            copy.sheenRoughness = 0.72
            copy.doubleSided = false
        case .celticInterlaceKnot:
            copy.baseColorFactor = SIMD4<Double>(0.38, 0.22, 0.10, 1.0)
            copy.metallicFactor = 0.55
            copy.roughnessFactor = 0.26
            copy.clearcoatFactor = 0.75
            copy.clearcoatRoughness = 0.08
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .celticKnot
            copy.patternScale = 1.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .lustrousMotherOfPearl:
            copy.baseColorFactor = SIMD4<Double>(0.92, 0.90, 0.96, 1.0)
            copy.metallicFactor = 0.18
            copy.roughnessFactor = 0.10
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.03
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.88
            copy.iridescenceThicknessNM = 480.0
            copy.subsurfaceFactor = 0.18
            copy.subsurfaceColor = SIMD3<Double>(0.96, 0.86, 0.98)
            copy.surfacePattern = .motherOfPearl
            copy.patternScale = 1.6
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .kintsugiGoldPorcelain:
            copy.baseColorFactor = SIMD4<Double>(0.08, 0.18, 0.34, 1.0)
            copy.metallicFactor = 0.24
            copy.roughnessFactor = 0.10
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.0
            copy.ior = 1.52
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .porcelainKintsugi
            copy.patternScale = 1.5
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .glowingArcaneRunes:
            copy.baseColorFactor = SIMD4<Double>(0.12, 0.13, 0.18, 1.0)
            copy.metallicFactor = 0.25
            copy.roughnessFactor = 0.65
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.2
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .bioluminescentRunes
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .mediterraneanBarrelTile:
            copy.baseColorFactor = SIMD4<Double>(0.72, 0.28, 0.14, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.68
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.2
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .terracottaRoofTile
            copy.patternScale = 1.6
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .bioluminescentReefCoral:
            copy.baseColorFactor = SIMD4<Double>(0.18, 0.26, 0.34, 1.0)
            copy.metallicFactor = 0.05
            copy.roughnessFactor = 0.62
            copy.clearcoatFactor = 0.35
            copy.clearcoatRoughness = 0.12
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.20
            copy.subsurfaceColor = SIMD3<Double>(0.10, 0.92, 0.76)
            copy.surfacePattern = .bioluminescentCoral
            copy.patternScale = 1.6
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .venetianMarmorino:
            copy.baseColorFactor = SIMD4<Double>(0.86, 0.82, 0.76, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.34
            copy.clearcoatFactor = 0.45
            copy.clearcoatRoughness = 0.16
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .venetianPlaster
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .australianFireOpal:
            copy.baseColorFactor = SIMD4<Double>(0.10, 0.14, 0.26, 1.0)
            copy.metallicFactor = 0.32
            copy.roughnessFactor = 0.06
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.0
            copy.ior = 1.45
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.90
            copy.iridescenceThicknessNM = 520.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .starryOpal
            copy.patternScale = 2.0
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .chesterfieldQuilted:
            copy.baseColorFactor = SIMD4<Double>(0.36, 0.14, 0.06, 1.0)
            copy.metallicFactor = 0.05
            copy.roughnessFactor = 0.36
            copy.clearcoatFactor = 0.35
            copy.clearcoatRoughness = 0.24
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .quiltedLeather
            copy.patternScale = 2.2
            copy.sheenColor = SIMD3<Double>(0.68, 0.34, 0.16)
            copy.sheenRoughness = 0.58
            copy.doubleSided = false
        case .alpineStainedPlanks:
            copy.baseColorFactor = SIMD4<Double>(0.44, 0.24, 0.11, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.48
            copy.clearcoatFactor = 0.20
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .stainedOakPlanks
            copy.patternScale = 1.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .imperialCloisonne:
            copy.baseColorFactor = SIMD4<Double>(0.06, 0.46, 0.56, 1.0)
            copy.metallicFactor = 0.36
            copy.roughnessFactor = 0.10
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .cloisonneEnamel
            copy.patternScale = 1.6
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .celestialLapisVault:
            copy.baseColorFactor = SIMD4<Double>(0.05, 0.10, 0.34, 1.0)
            copy.metallicFactor = 0.24
            copy.roughnessFactor = 0.08
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .celestialStarfield
            copy.patternScale = 1.5
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .verdigrisPatinaCopper:
            copy.baseColorFactor = SIMD4<Double>(0.76, 0.42, 0.22, 1.0)
            copy.metallicFactor = 0.72
            copy.roughnessFactor = 0.38
            copy.clearcoatFactor = 0.15
            copy.clearcoatRoughness = 0.22
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .patinaCopper
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .edoSeigaihaBrocade:
            copy.baseColorFactor = SIMD4<Double>(0.06, 0.14, 0.36, 1.0)
            copy.metallicFactor = 0.38
            copy.roughnessFactor = 0.26
            copy.clearcoatFactor = 0.35
            copy.clearcoatRoughness = 0.14
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .japaneseSeigaiha
            copy.patternScale = 1.8
            copy.sheenColor = SIMD3<Double>(0.92, 0.78, 0.38)
            copy.sheenRoughness = 0.35
            copy.doubleSided = false
        case .petraCarvedSandstone:
            copy.baseColorFactor = SIMD4<Double>(0.82, 0.52, 0.36, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.78
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .sandstoneCarving
            copy.patternScale = 0.85
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .lagoonCausticWater:
            copy.baseColorFactor = SIMD4<Double>(0.04, 0.46, 0.56, 1.0)
            copy.metallicFactor = 0.08
            copy.roughnessFactor = 0.06
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.0
            copy.ior = 1.333
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .crystalWaterCaustics
            copy.patternScale = 0.65
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .neonRainGlass:
            copy.baseColorFactor = SIMD4<Double>(0.04, 0.08, 0.16, 1.0)
            copy.metallicFactor = 0.32
            copy.roughnessFactor = 0.08
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.02
            copy.transmissionFactor = 0.0
            copy.ior = 1.52
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .neonRainStreaks
            copy.patternScale = 0.8
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .aerospaceTitaniumHex:
            copy.baseColorFactor = SIMD4<Double>(0.64, 0.68, 0.74, 1.0)
            copy.metallicFactor = 0.94
            copy.roughnessFactor = 0.22
            copy.clearcoatFactor = 0.20
            copy.clearcoatRoughness = 0.10
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .brushedTitaniumHex
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .venetianMuranoSwirl:
            copy.baseColorFactor = SIMD4<Double>(0.10, 0.42, 0.84, 1.0)
            copy.metallicFactor = 0.22
            copy.roughnessFactor = 0.04
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.015
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.35
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .muranoSwirlGlass
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .italianRenaissanceFresco:
            copy.baseColorFactor = SIMD4<Double>(0.84, 0.56, 0.36, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.78
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .renaissanceFresco
            copy.patternScale = 0.85
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .muchaGildedNouveau:
            copy.baseColorFactor = SIMD4<Double>(0.08, 0.32, 0.34, 1.0)
            copy.metallicFactor = 0.74
            copy.roughnessFactor = 0.20
            copy.clearcoatFactor = 0.80
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.0
            copy.ior = 1.54
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .gildedArtNouveau
            copy.patternScale = 1.4
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .quantumAuroraPlasma:
            copy.baseColorFactor = SIMD4<Double>(0.10, 0.88, 0.74, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.04
            copy.clearcoatFactor = 1.0
            copy.clearcoatRoughness = 0.01
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.45
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .auroraPlasmaCore
            copy.patternScale = 0.9
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = true
        case .incaPolygonalAshlar:
            copy.baseColorFactor = SIMD4<Double>(0.62, 0.59, 0.53, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.78
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .incaPolygonalStone
            copy.patternScale = 0.95
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .andeanAlpacaTapestry:
            copy.baseColorFactor = SIMD4<Double>(0.82, 0.14, 0.20, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.84
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.30
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .wovenAndeanTextile
            copy.patternScale = 1.6
            copy.sheenColor = SIMD3<Double>(0.96, 0.78, 0.28)
            copy.sheenRoughness = 0.65
            copy.doubleSided = false
        case .karnakHieroglyphs:
            copy.baseColorFactor = SIMD4<Double>(0.86, 0.74, 0.52, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.78
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .egyptianHieroglyphs
            copy.patternScale = 1.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .saharaSandRipples:
            copy.baseColorFactor = SIMD4<Double>(0.88, 0.62, 0.34, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.76
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .desertSandRipples
            copy.patternScale = 0.65
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .kyotoSakuraBlossoms:
            copy.baseColorFactor = SIMD4<Double>(0.98, 0.70, 0.82, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.56
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .cherryBlossomPetals
            copy.patternScale = 1.6
            copy.sheenColor = SIMD3<Double>(1.0, 0.88, 0.92)
            copy.sheenRoughness = 0.45
            copy.doubleSided = false
        case .backlitShojiLattice:
            copy.baseColorFactor = SIMD4<Double>(1.0, 0.86, 0.58, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.48
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .shojiPaperLattice
            copy.patternScale = 1.2
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .alpineFrostedSnow:
            copy.baseColorFactor = SIMD4<Double>(0.95, 0.97, 1.0, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.42
            copy.clearcoatFactor = 0.22
            copy.clearcoatRoughness = 0.14
            copy.transmissionFactor = 0.0
            copy.ior = 1.31
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .frostedSnowSparkle
            copy.patternScale = 1.6
            copy.sheenColor = SIMD3<Double>(0.85, 0.92, 1.0)
            copy.sheenRoughness = 0.35
            copy.doubleSided = false
        case .bavarianTudorTimber:
            copy.baseColorFactor = SIMD4<Double>(0.91, 0.86, 0.76, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.80
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.3
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .stainedTudorTimber
            copy.patternScale = 1.15
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .royalDamaskSilk:
            copy.baseColorFactor = SIMD4<Double>(0.54, 0.09, 0.16, 1.0)
            copy.metallicFactor = 0.12
            copy.roughnessFactor = 0.56
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .damaskRoyalSilk
            copy.patternScale = 1.4
            copy.sheenColor = SIMD3<Double>(0.95, 0.78, 0.42)
            copy.sheenRoughness = 0.35
            copy.doubleSided = false
        case .galaxyNebulaCrystal:
            copy.baseColorFactor = SIMD4<Double>(0.24, 0.52, 0.96, 1.0)
            copy.metallicFactor = 0.08
            copy.roughnessFactor = 0.12
            copy.clearcoatFactor = 0.85
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.0
            copy.ior = 1.65
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.45
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .galaxyNebulaCrystal
            copy.patternScale = 1.25
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .giantsCausewayBasalt:
            copy.baseColorFactor = SIMD4<Double>(0.28, 0.30, 0.33, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.76
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.3
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .basaltHexColumns
            copy.patternScale = 1.15
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .florentineGoldLeaf:
            copy.baseColorFactor = SIMD4<Double>(1.0, 0.82, 0.30, 1.0)
            copy.metallicFactor = 0.96
            copy.roughnessFactor = 0.18
            copy.clearcoatFactor = 0.15
            copy.clearcoatRoughness = 0.12
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .solarGoldLeaf
            copy.patternScale = 1.5
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        case .bioluminescentMycelium:
            copy.baseColorFactor = SIMD4<Double>(0.06, 0.14, 0.18, 1.0)
            copy.metallicFactor = 0.05
            copy.roughnessFactor = 0.42
            copy.clearcoatFactor = 0.25
            copy.clearcoatRoughness = 0.16
            copy.transmissionFactor = 0.0
            copy.ior = 1.48
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.35
            copy.subsurfaceFactor = 0.25
            copy.surfacePattern = .bioluminescentMycelium
            copy.patternScale = 1.35
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.4
            copy.doubleSided = false
        case .persianSilkCarpet:
            copy.baseColorFactor = SIMD4<Double>(0.58, 0.08, 0.12, 1.0)
            copy.metallicFactor = 0.04
            copy.roughnessFactor = 0.78
            copy.clearcoatFactor = 0.0
            copy.clearcoatRoughness = 0.3
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .persianCarpetWeave
            copy.patternScale = 1.25
            copy.sheenColor = SIMD3<Double>(0.92, 0.72, 0.34)
            copy.sheenRoughness = 0.45
            copy.doubleSided = false
        case .glacierBlueIce:
            copy.baseColorFactor = SIMD4<Double>(0.24, 0.72, 0.96, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.14
            copy.clearcoatFactor = 0.85
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.45
            copy.ior = 1.31
            copy.dispersion = 0.02
            copy.iridescenceFactor = 0.15
            copy.subsurfaceFactor = 0.65
            copy.surfacePattern = .glacierBlueIce
            copy.patternScale = 0.85
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.3
            copy.doubleSided = false
        case .tibetanMandalaGold:
            copy.baseColorFactor = SIMD4<Double>(0.92, 0.72, 0.22, 1.0)
            copy.metallicFactor = 0.92
            copy.roughnessFactor = 0.24
            copy.clearcoatFactor = 0.20
            copy.clearcoatRoughness = 0.14
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .tibetanMandalaGold
            copy.patternScale = 1.45
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.4
            copy.doubleSided = false
        case .bioluminescentJellyfish:
            copy.baseColorFactor = SIMD4<Double>(0.10, 0.78, 0.96, 1.0)
            copy.metallicFactor = 0.0
            copy.roughnessFactor = 0.14
            copy.clearcoatFactor = 0.85
            copy.clearcoatRoughness = 0.06
            copy.transmissionFactor = 0.35
            copy.ior = 1.38
            copy.dispersion = 0.02
            copy.iridescenceFactor = 0.55
            copy.subsurfaceFactor = 0.45
            copy.surfacePattern = .bioluminescentJellyfish
            copy.patternScale = 1.15
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.3
            copy.doubleSided = true
        case .wroughtIronScrollwork:
            copy.baseColorFactor = SIMD4<Double>(0.12, 0.13, 0.15, 1.0)
            copy.metallicFactor = 0.86
            copy.roughnessFactor = 0.44
            copy.clearcoatFactor = 0.10
            copy.clearcoatRoughness = 0.25
            copy.transmissionFactor = 0.0
            copy.ior = 1.5
            copy.dispersion = 0.0
            copy.iridescenceFactor = 0.0
            copy.subsurfaceFactor = 0.0
            copy.surfacePattern = .wroughtIronScrollwork
            copy.patternScale = 1.85
            copy.sheenColor = .zero
            copy.sheenRoughness = 0.5
            copy.doubleSided = false
        }
        return copy
    }
}

public struct MaterialPresetsGridView: View {
    public let material: MaterialResource
    public let onApply: @MainActor (MaterialResource) -> Void

    public init(material: MaterialResource, onApply: @escaping @MainActor (MaterialResource) -> Void) {
        self.material = material
        self.onApply = onApply
    }

    private let columns = [
        GridItem(.flexible(), spacing: 5),
        GridItem(.flexible(), spacing: 5)
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Material Presets")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(StudioMaterialPreset.allCases) { preset in
                    Button {
                        onApply(preset.apply(to: material))
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(preset.swatchColor)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                            Text(preset.rawValue)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .textBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Apply \(preset.rawValue) PBR preset")
                    .accessibilityLabel("Apply \(preset.rawValue) material preset")
                    .accessibilityIdentifier("macpoly.material.preset.\(preset.rawValue.lowercased().replacingOccurrences(of: " ", with: "_"))")
                }
            }
        }
    }
}

public struct AdvancedPBRMaterialSectionView: View {
    public let material: MaterialResource
    public let onUpdate: @MainActor (MaterialResource) -> Void

    @State private var isExpanded: Bool = false

    public init(material: MaterialResource, onUpdate: @escaping @MainActor (MaterialResource) -> Void) {
        self.material = material
        self.onUpdate = onUpdate
    }

    public var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 6) {
                pbrSlider("Clearcoat", value: material.clearcoatFactor, range: 0...1, id: "clearcoat") { v in
                    var copy = material; copy.clearcoatFactor = v; onUpdate(copy)
                }
                pbrSlider("Coat Rough", value: material.clearcoatRoughness, range: 0...1, id: "clearcoatRoughness") { v in
                    var copy = material; copy.clearcoatRoughness = v; onUpdate(copy)
                }

                Divider().padding(.vertical, 1)

                pbrSlider("Glass Trans", value: material.transmissionFactor, range: 0...1, id: "transmission") { v in
                    var copy = material; copy.transmissionFactor = v; onUpdate(copy)
                }
                pbrSlider("IOR", value: material.ior, range: 1.0...2.5, id: "ior") { v in
                    var copy = material; copy.ior = v; onUpdate(copy)
                }
                pbrSlider("Dispersion", value: material.dispersion, range: 0.0...1.0, id: "dispersion") { v in
                    var copy = material; copy.dispersion = v; onUpdate(copy)
                }
                pbrSlider("Iridescence", value: material.iridescenceFactor, range: 0.0...1.0, id: "iridescence") { v in
                    var copy = material; copy.iridescenceFactor = v; onUpdate(copy)
                }
                if material.iridescenceFactor > 1e-3 {
                    pbrSlider("Film (nm)", value: material.iridescenceThicknessNM, range: 100.0...1200.0, id: "iridescenceNM") { v in
                        var copy = material; copy.iridescenceThicknessNM = v; onUpdate(copy)
                    }
                }

                Divider().padding(.vertical, 1)

                pbrSlider("Subsurface", value: material.subsurfaceFactor, range: 0.0...1.0, id: "subsurface") { v in
                    var copy = material; copy.subsurfaceFactor = v; onUpdate(copy)
                }
                if material.subsurfaceFactor > 1e-3 {
                    HStack {
                        Text("SSS Tint")
                            .font(.caption)
                            .frame(width: 72, alignment: .leading)
                        ColorPicker(
                            "",
                            selection: Binding(
                                get: { Self.linearToColor(material.subsurfaceColor) },
                                set: { newColor in
                                    MainActor.assumeIsolated {
                                        var copy = material
                                        copy.subsurfaceColor = Self.colorToLinear(newColor)
                                        onUpdate(copy)
                                    }
                                }
                            ),
                            supportsOpacity: false
                        )
                        .labelsHidden()
                        Spacer()
                    }
                }

                Divider().padding(.vertical, 1)

                HStack {
                    Text("3D Pattern")
                        .font(.caption)
                        .frame(width: 72, alignment: .leading)
                    Picker(
                        "",
                        selection: Binding(
                            get: { material.surfacePattern },
                            set: { newPat in
                                MainActor.assumeIsolated {
                                    var copy = material
                                    copy.surfacePattern = newPat
                                    onUpdate(copy)
                                }
                            }
                        )
                    ) {
                        Text("None").tag(ProceduralSurfacePattern.none)
                        Text("Marble").tag(ProceduralSurfacePattern.marble)
                        Text("Wood Grain").tag(ProceduralSurfacePattern.woodGrain)
                        Text("Checker Tile").tag(ProceduralSurfacePattern.checker)
                        Text("Brushed Metal").tag(ProceduralSurfacePattern.brushedMetal)
                        Text("Terrazzo").tag(ProceduralSurfacePattern.terrazzo)
                        Text("Stone / Brick").tag(ProceduralSurfacePattern.brick)
                        Text("Twill Carbon").tag(ProceduralSurfacePattern.carbonWeave)
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.material.surfacePattern")
                }
                if material.surfacePattern != .none {
                    pbrSlider("Pattern Scale", value: material.patternScale, range: 0.2...20.0, id: "patternScale") { v in
                        var copy = material; copy.patternScale = v; onUpdate(copy)
                    }
                }

                Divider().padding(.vertical, 1)

                HStack {
                    Text("Sheen Color")
                        .font(.caption)
                        .frame(width: 72, alignment: .leading)
                    ColorPicker(
                        "",
                        selection: Binding(
                            get: { Self.linearToColor(material.sheenColor) },
                            set: { newColor in
                                MainActor.assumeIsolated {
                                    var copy = material
                                    copy.sheenColor = Self.colorToLinear(newColor)
                                    onUpdate(copy)
                                }
                            }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    .accessibilityLabel("Sheen Color")
                    .accessibilityIdentifier("macpoly.material.advanced.sheenColor")
                    Spacer()
                    if material.sheenColor != .zero {
                        Button("Reset") {
                            var copy = material
                            copy.sheenColor = .zero
                            onUpdate(copy)
                        }
                        .controlSize(.mini)
                    }
                }

                pbrSlider("Sheen Rough", value: material.sheenRoughness, range: 0...1, id: "sheenRoughness") { v in
                    var copy = material; copy.sheenRoughness = v; onUpdate(copy)
                }
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 5) {
                Text("Advanced PBR (Coat / Glass / Sheen)")
                    .font(.caption.weight(.semibold))
                if material.usesExtendedPBR {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                }
            }
        }
        .accessibilityIdentifier("macpoly.material.advancedPBR")
    }

    private func pbrSlider(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        id: String,
        onChange: @escaping @MainActor (Double) -> Void
    ) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .frame(width: 72, alignment: .leading)
            Slider(
                value: Binding(
                    get: { value },
                    set: { newVal in MainActor.assumeIsolated { onChange(newVal) } }
                ),
                in: range
            )
            .accessibilityLabel(title)
            .accessibilityIdentifier("macpoly.material.advanced.\(id)")
            Text(String(format: "%.2f", value))
                .font(.caption2.monospacedDigit())
                .frame(width: 34, alignment: .trailing)
        }
    }

    nonisolated private static func linearToColor(_ rgb: SIMD3<Double>) -> Color {
        Color(
            red: min(1.0, max(0.0, pow(max(0.0, rgb.x), 1.0 / 2.2))),
            green: min(1.0, max(0.0, pow(max(0.0, rgb.y), 1.0 / 2.2))),
            blue: min(1.0, max(0.0, pow(max(0.0, rgb.z), 1.0 / 2.2)))
        )
    }

    private static func colorToLinear(_ color: Color) -> SIMD3<Double> {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        return SIMD3<Double>(
            pow(Double(max(0.0, ns.redComponent)), 2.2),
            pow(Double(max(0.0, ns.greenComponent)), 2.2),
            pow(Double(max(0.0, ns.blueComponent)), 2.2)
        )
    }
}

private struct TilePaintControls: View {
    @Bindable var editor: DocumentEditorState

    private func channel(_ title: String, _ flag: PaintChannels) -> some View {
        Toggle(title, isOn: Binding(get: { editor.paintChannels.contains(flag) }, set: { enabled in
            if enabled { editor.paintChannels.insert(flag) }
            else { editor.paintChannels.remove(flag) }
        }))
        .toggleStyle(.button)
        .controlSize(.small)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("New 2 × 2 UDIM") { editor.makePaintTiles() }
                .help("Assign four blank 2048² tiles to the active edit UV layer in slot 1. Undo restores the previous texture.")
            HStack {
                channel("R", .red)
                channel("G", .green)
                channel("B", .blue)
                channel("A", .alpha)
                Toggle("Clone", isOn: $editor.usePaintClone)
            }
            if editor.usePaintClone {
                HStack {
                    TextField("ΔU", value: $editor.paintCloneOffset.x, format: .number)
                    TextField("ΔV", value: $editor.paintCloneOffset.y, format: .number)
                }.textFieldStyle(.roundedBorder)
            }
        }
        .controlSize(.small)
        .font(.caption)
    }
}
