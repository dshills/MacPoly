import AppKit
import SwiftUI
import simd
import PolyCore
import PolyEvaluation

// MARK: - Socket Descriptor & Layout Metrics

private struct NodeSocketDescriptor: Hashable, Sendable {
    let name: String
    let type: NodeSocketType
}

private enum NodeCardMetrics {
    static let cardWidth: CGFloat = 224
    static let headerHeight: CGFloat = 28
    static let bodyTopPadding: CGFloat = 6
    static let socketRowHeight: CGFloat = 22
    static let socketDotSize: CGFloat = 10

    static func color(for type: NodeSocketType) -> Color {
        switch type {
        case .geometry: return Color(red: 0.16, green: 0.82, blue: 0.96)   // Cyan
        case .points:   return Color(red: 0.72, green: 0.44, blue: 0.98)   // Purple
        case .curve:    return Color(red: 0.98, green: 0.52, blue: 0.40)   // Coral
        case .color:    return Color(red: 0.98, green: 0.72, blue: 0.18)   // Amber
        case .float, .int: return Color(red: 0.20, green: 0.84, blue: 0.56) // Emerald
        case .vec3:     return Color(red: 0.46, green: 0.52, blue: 0.98)   // Indigo
        case .string:   return Color(red: 0.65, green: 0.68, blue: 0.74)
        }
    }

    static func socketLocalPoint(isOutput: Bool, rowIndex: Int) -> CGPoint {
        let x: CGFloat = isOutput ? cardWidth : 0
        let y: CGFloat = headerHeight + bodyTopPadding + (CGFloat(rowIndex) + 0.5) * socketRowHeight
        return CGPoint(x: x, y: y)
    }

    static func geometryInputs(for kind: GeometryNodeKind) -> [NodeSocketDescriptor] {
        switch kind {
        case .groupInput, .primitiveCube, .primitiveSphere, .primitiveCone, .primitiveCylinder, .primitiveGrid, .primitiveTorus, .curveSpline:
            return []
        case .groupOutput, .transform, .setPositionNoise, .distributePointsOnFaces, .subdivide, .setMaterial, .realizeInstances, .extrudeMesh, .mergeByDistance, .hairStrands:
            return [NodeSocketDescriptor(name: "Geometry", type: .geometry)]
        case .instanceOnPoints:
            return [
                NodeSocketDescriptor(name: "Points", type: .points),
                NodeSocketDescriptor(name: "Instance", type: .geometry)
            ]
        case .joinGeometry, .booleanOp:
            return [
                NodeSocketDescriptor(name: "GeometryA", type: .geometry),
                NodeSocketDescriptor(name: "GeometryB", type: .geometry)
            ]
        default: return ordered(kind.inputSockets)
        }
    }

    /// Main sockets first, then the ones that add to them.
    private static func ordered(_ sockets: [String: NodeSocketType]) -> [NodeSocketDescriptor] {
        let order = ["Geometry", "GeometryA", "GeometryB", "Curve", "Profile", "Points", "Selected", "Rest"]
        return sockets.map { NodeSocketDescriptor(name: $0.key, type: $0.value) }
            .sorted { (order.firstIndex(of: $0.name) ?? order.count, $0.name) < (order.firstIndex(of: $1.name) ?? order.count, $1.name) }
    }

    static func geometryOutputs(for kind: GeometryNodeKind) -> [NodeSocketDescriptor] {
        switch kind {
        case .groupOutput:
            return []
        case .distributePointsOnFaces:
            return [NodeSocketDescriptor(name: "Points", type: .points)]
        case .groupInput, .primitiveCube, .primitiveSphere, .primitiveCone, .primitiveCylinder,
             .primitiveGrid, .primitiveTorus, .curveSpline,
             .transform, .setPositionNoise, .extrudeMesh, .mergeByDistance, .hairStrands,
             .instanceOnPoints, .joinGeometry, .booleanOp,
             .subdivide, .setMaterial, .realizeInstances:
            return [NodeSocketDescriptor(name: "Geometry", type: .geometry)]
        default: return ordered(kind.outputSockets)
        }
    }

    static func geometryHeaderColor(for kind: GeometryNodeKind) -> Color {
        switch kind {
        case .groupInput, .groupOutput:
            return Color(red: 0.20, green: 0.42, blue: 0.56)
        case .primitiveCube, .primitiveSphere, .primitiveCone, .primitiveCylinder, .primitiveGrid, .primitiveTorus, .curveSpline:
            return Color(red: 0.16, green: 0.52, blue: 0.68)
        case .distributePointsOnFaces, .instanceOnPoints, .hairStrands:
            return Color(red: 0.48, green: 0.28, blue: 0.72)
        case .setPositionNoise, .transform, .subdivide, .joinGeometry, .booleanOp, .setMaterial, .realizeInstances, .extrudeMesh, .mergeByDistance:
            return Color(red: 0.14, green: 0.56, blue: 0.62)
        default:
            switch kind.category {
            case .curves: return Color(red: 0.70, green: 0.34, blue: 0.26)
            case .scene: return Color(red: 0.58, green: 0.44, blue: 0.14)
            case .points: return Color(red: 0.48, green: 0.28, blue: 0.72)
            case .select, .utility: return Color(red: 0.30, green: 0.40, blue: 0.66)
            default: return Color(red: 0.14, green: 0.56, blue: 0.62)
            }
        }
    }

    static func shaderInputs(for kind: ShaderNodeKind) -> [NodeSocketDescriptor] {
        switch kind {
        case .texCoord, .fresnel:
            return []
        case .noiseTexture, .voronoiTexture, .checkerTexture, .waveTexture:
            return [NodeSocketDescriptor(name: "Vector", type: .vec3)]
        case .colorRamp:
            return [NodeSocketDescriptor(name: "Fac", type: .float)]
        case .mixColor:
            return [
                NodeSocketDescriptor(name: "Fac", type: .float),
                NodeSocketDescriptor(name: "ColorA", type: .color),
                NodeSocketDescriptor(name: "ColorB", type: .color)
            ]
        case .math:
            return [
                NodeSocketDescriptor(name: "ValueA", type: .float),
                NodeSocketDescriptor(name: "ValueB", type: .float)
            ]
        case .principledOutput:
            return [
                NodeSocketDescriptor(name: "BaseColor", type: .color),
                NodeSocketDescriptor(name: "Metallic", type: .float),
                NodeSocketDescriptor(name: "Roughness", type: .float)
            ]
        }
    }

    static func shaderOutputs(for kind: ShaderNodeKind) -> [NodeSocketDescriptor] {
        switch kind {
        case .principledOutput:
            return []
        case .texCoord:
            return [
                NodeSocketDescriptor(name: "UV", type: .vec3),
                NodeSocketDescriptor(name: "Object", type: .vec3)
            ]
        case .noiseTexture, .waveTexture:
            return [
                NodeSocketDescriptor(name: "Fac", type: .float),
                NodeSocketDescriptor(name: "Color", type: .color)
            ]
        case .voronoiTexture:
            return [
                NodeSocketDescriptor(name: "Distance", type: .float),
                NodeSocketDescriptor(name: "Color", type: .color)
            ]
        case .checkerTexture:
            return [
                NodeSocketDescriptor(name: "Color", type: .color),
                NodeSocketDescriptor(name: "Fac", type: .float)
            ]
        case .colorRamp, .mixColor:
            return [NodeSocketDescriptor(name: "Color", type: .color)]
        case .math:
            return [NodeSocketDescriptor(name: "Value", type: .float)]
        case .fresnel:
            return [NodeSocketDescriptor(name: "Fac", type: .float)]
        }
    }

    static func shaderHeaderColor(for kind: ShaderNodeKind) -> Color {
        switch kind {
        case .texCoord:
            return Color(red: 0.30, green: 0.34, blue: 0.68)
        case .noiseTexture, .voronoiTexture, .checkerTexture, .waveTexture:
            return Color(red: 0.66, green: 0.42, blue: 0.14)
        case .colorRamp, .mixColor:
            return Color(red: 0.68, green: 0.50, blue: 0.16)
        case .math, .fresnel:
            return Color(red: 0.16, green: 0.54, blue: 0.40)
        case .principledOutput:
            return Color(red: 0.64, green: 0.22, blue: 0.34)
        }
    }
}

private struct PendingWireSource: Equatable {
    let nodeID: NodeID
    let nodeName: String
    let socketName: String
    let socketType: NodeSocketType
}

// MARK: - Interactive Procedural Geometry & Shader Node Graph Editor (V1.6)

@MainActor
public struct NodeGraphEditorView: View {
    @Bindable var editorState: DocumentEditorState

    @State private var useNodeList = false
    @State private var listedNode: NodeID?
    @FocusState private var listFocused: Bool

    // Canvas pan / zoom state
    @State private var panOffset: CGSize = CGSize(width: 24, height: 18)
    @State private var activePanDrag: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var magnificationBase: CGFloat? = nil

    // Live node dragging state
    @State private var draggedNodeID: NodeID? = nil
    @State private var draggedNodeScreenDelta: CGSize = .zero

    // Interactive socket wiring & transient cycle rejection feedback
    @State private var pendingWire: PendingWireSource? = nil
    @State private var attemptedCycleError: NodeGraphCycleError? = nil

    // Shader MSL inspection popover
    @State private var showingMSLPopover: Bool = false
    @State private var fieldEditorNode: GeometryNode?
    @State private var showingNodeMenu = false

    // Cached GeometryNodeEvaluator badge telemetry (refreshed only on revision/selection change, never during pan/zoom)
    @State private var livePlacementHashHex: String? = nil
    @State private var liveEvaluatedPointCount: Int = 0
    @State private var liveEvaluatedTriangleCount: Int? = nil

    private let minZoom: CGFloat = 0.5
    private let maxZoom: CGFloat = 1.6

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    private var totalPan: CGSize {
        CGSize(
            width: panOffset.width + activePanDrag.width,
            height: panOffset.height + activePanDrag.height
        )
    }

    private var activeMeshObject: SceneObject? {
        guard let obj = editorState.activeObject, obj.kind.meshData != nil else { return nil }
        return obj
    }

    private var activeGeometryGraph: GeometryNodeGraph? {
        activeMeshObject?.kind.meshData?.geometryGraph
    }

    private var activeMaterial: MaterialResource? {
        editorState.activeShaderMaterial
    }

    private var activeShaderGraph: ShaderNodeGraph? {
        activeMaterial?.shaderGraph
    }

    private var currentCycleError: NodeGraphCycleError? {
        if let attempted = attemptedCycleError {
            return attempted
        }
        switch editorState.nodeEditorMode {
        case .geometry:
            if let graph = activeGeometryGraph, case .failure(let err) = graph.topologicalOrder() {
                return err
            }
        case .shader:
            if let graph = activeShaderGraph, case .failure(let err) = graph.topologicalOrder() {
                return err
            }
        }
        return nil
    }

    public var body: some View {
        VStack(spacing: 0) {
            topActionBar
            Divider()

            if let cycleError = currentCycleError {
                cycleValidationBanner(cycleError)
                Divider()
            }

            ZStack(alignment: .bottomLeading) {
                if editorState.nodeEditorMode == .shader, let material = activeMaterial,
                   let program = material.shaderGraph?.program {
                    MaterialProgramEditor(editor: editorState, material: material, program: program)
                        .id(material.id)
                } else if useNodeList {
                    nodeList
                } else {
                    interactiveCanvasSurface
                }

                // Subtle bottom-left status / wiring hint pill
                if let wire = pendingWire {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(NodeCardMetrics.color(for: wire.socketType))
                            .frame(width: 8, height: 8)
                        Text("Connecting \(wire.nodeName).\(wire.socketName) — click an input socket or press Cancel")
                            .font(.caption2)
                        Button("Cancel") {
                            pendingWire = nil
                        }
                        .controlSize(.mini)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Cancel connection")
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.75))
                    .padding(10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .background(Color(red: 0.082, green: 0.092, blue: 0.112))
        .sheet(item: $fieldEditorNode) { node in
            if let graph = activeGeometryGraph, let object = activeMeshObject,
               let meshID = object.kind.meshData?.meshID, let mesh = editorState.snapshot.meshes[meshID] {
                FieldEditorView(editor: editorState, objectID: object.id, graph: graph, node: node, mesh: mesh)
            }
        }
        .onAppear {
            refreshGeometryEvaluationTelemetry()
        }
        .onChange(of: editorState.nodeEditorMode) { _, _ in
            pendingWire = nil
            attemptedCycleError = nil
            refreshGeometryEvaluationTelemetry()
        }
        .onChange(of: editorState.selection.activeObjectID) { _, _ in
            pendingWire = nil
            attemptedCycleError = nil
            refreshGeometryEvaluationTelemetry()
        }
        .onChange(of: pendingWire) { _, wire in
            if useNodeList && wire != nil { listFocused = true }
        }
        .onChange(of: activeMaterial?.id) { _, _ in
            pendingWire = nil
            attemptedCycleError = nil
        }
        .onChange(of: editorState.snapshot.revision) { _, _ in
            // Undo and external edits can remove a pending source socket.
            pendingWire = nil
            refreshGeometryEvaluationTelemetry()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.nodeEditor.root")
    }

    // MARK: - Top Preset & Action Bar

    private var topActionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Mode Switcher: Geometry Nodes vs Shader Nodes
                Picker("Node Graph Mode", selection: $editorState.nodeEditorMode) {
                    ForEach(NodeEditorMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 230)
                .controlSize(.small)
                .accessibilityIdentifier("macpoly.nodeEditor.modePicker")

                Divider().frame(height: 16)

                if editorState.nodeEditorMode == .geometry || activeShaderGraph?.program == nil {
                    Toggle("Node List", isOn: $useNodeList)
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .keyboardShortcut("l", modifiers: [.command, .option])
                        .accessibilityIdentifier("macpoly.nodeEditor.listToggle")
                        .help("Browse all nodes and their connections without panning")
                }

                if editorState.nodeEditorMode == .geometry {
                    geometryModeToolbarItems
                } else {
                    shaderModeToolbarItems
                }

                Divider().frame(height: 16)

                // Canvas Zoom & Reset Controls
                HStack(spacing: 4) {
                    Button {
                        zoom = max(minZoom, (zoom - 0.15).roundedToTwoDecimals)
                    } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .buttonStyle(.borderless)
                    .help("Zoom Out").accessibilityLabel("Zoom Out")

                    Text("\(Int((zoom * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36)

                    Button {
                        zoom = min(maxZoom, (zoom + 0.15).roundedToTwoDecimals)
                    } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .buttonStyle(.borderless)
                    .help("Zoom In").accessibilityLabel("Zoom In")

                    Button("Reset View") {
                        panOffset = CGSize(width: 24, height: 18)
                        activePanDrag = .zero
                        zoom = 1.0
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("macpoly.nodeEditor.resetView")

                    Button {
                        editorState.isNodeEditorOpen = false
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Close Node Graph Editor").accessibilityLabel("Close Node Graph Editor")
                    .accessibilityIdentifier("macpoly.nodeEditor.closeButton")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var geometryModeToolbarItems: some View {
        // Active Target Mesh Chip
        HStack(spacing: 4) {
            Image(systemName: "cube.transparent")
                .font(.caption)
                .foregroundStyle(.cyan)
            Text(activeMeshObject?.name ?? "No Mesh Selected")
                .font(.caption.weight(.semibold))
                .foregroundStyle(activeMeshObject == nil ? .secondary : .primary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.cyan.opacity(0.12), in: Capsule())

        // Geometry Presets
        Button("Noise Displace") {
            attemptedCycleError = nil
            editorState.applyGeometryNodePreset(.makeNoiseDisplacePreset())
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(activeMeshObject == nil)
        .accessibilityIdentifier("macpoly.nodeEditor.preset.noiseDisplace")

        Button("Scatter Instances") {
            attemptedCycleError = nil
            editorState.applyGeometryNodePreset(.makeScatterPreset())
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(activeMeshObject == nil)
        .accessibilityIdentifier("macpoly.nodeEditor.preset.scatterInstances")

        Button("Seeded Forest") {
            attemptedCycleError = nil
            editorState.applyGeometryNodePreset(.makeForestPreset())
            zoom = 0.58
        }
        .controlSize(.small)
        .disabled(activeMeshObject == nil)
        .accessibilityIdentifier("macpoly.nodeEditor.preset.forest")

        Menu("Starters") {
            ForEach(GeometryStarter.allCases) { starter in
                Button(starter.title) { editorState.applyGeometryStarter(starter); zoom = 0.58 }
                    .help(starter.summary)
            }
        }
        .controlSize(.small).fixedSize()
        .disabled(activeMeshObject == nil)
        .help(activeMeshObject == nil ? "Select an object with geometry first." : "Replace the graph with a ready one that uses curves or another object.")
        .accessibilityIdentifier("macpoly.nodeEditor.starters")

        Button("Add Node", systemImage: "plus") { showingNodeMenu = true }
            .controlSize(.small)
            .disabled(activeMeshObject == nil)
            .help(activeMeshObject == nil ? "Select an object with geometry first." : "Browse or search every node.")
            .popover(isPresented: $showingNodeMenu, arrowEdge: .bottom) {
                GeometryNodeMenu { kind in
                    showingNodeMenu = false
                    addGeometryNode(kind: kind)
                }
            }
            .accessibilityIdentifier("macpoly.nodeEditor.addGeometryNode")

        Button("Clear Graph") {
            attemptedCycleError = nil
            pendingWire = nil
            if let obj = activeMeshObject {
                editorState.setGeometryGraph(nil, for: obj.id)
            }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(activeGeometryGraph == nil)
        .accessibilityIdentifier("macpoly.nodeEditor.clearGeometryGraph")

        // Live Placement-Hash & Triangle-Count Badge
        if let obj = activeMeshObject {
            let stats = evaluatedGeometryBadgeStats(for: obj, graph: activeGeometryGraph)
            HStack(spacing: 6) {
                if liveEvaluatedPointCount > 0 {
                    Label("\(liveEvaluatedPointCount) pts", systemImage: "sparkles")
                    Text("·")
                        .foregroundStyle(.secondary)
                }
                Label("\(stats.triangles.formatted()) tris", systemImage: "triangle")
                Text("·")
                    .foregroundStyle(.secondary)
                Text("#\(stats.placementHash)")
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.cyan)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.cyan.opacity(0.14), in: Capsule())
            .overlay(Capsule().stroke(Color.cyan.opacity(0.35), lineWidth: 0.75))
            .help("Live evaluated triangle count and deterministic placement hash")
            .accessibilityIdentifier("macpoly.nodeEditor.geometryStatsBadge")
        }
    }

    @ViewBuilder
    private var shaderModeToolbarItems: some View {
        let allMaterials = Array(editorState.snapshot.materials.values).sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        // Material Selector Menu
        Menu {
            if allMaterials.isEmpty {
                Text("No Materials")
            } else {
                ForEach(allMaterials, id: \.id) { mat in
                    Button {
                        editorState.activeNodeShaderMaterialID = mat.id
                    } label: {
                        HStack {
                            Text(mat.name)
                            if mat.id == activeMaterial?.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text(activeMaterial?.name ?? "No Material")
                    .font(.caption.weight(.semibold))
            }
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .accessibilityIdentifier("macpoly.nodeEditor.materialPicker")

        Menu("Surface") {
            ForEach(MaterialPreset.allCases, id: \.self) { preset in
                Button(preset == .rayPortal ? "Ray Portal" : preset.rawValue.capitalized) {
                    guard var material = activeMaterial else { return }
                    material.shaderGraph = preset.graph()
                    material.alphaMode = preset.alphaMode
                    pendingWire = nil
                    attemptedCycleError = nil
                    _ = editorState.commit(.updateMaterial(material: material))
                }
            }
        }
        .disabled(activeMaterial == nil)
        .accessibilityIdentifier("macpoly.nodeEditor.surface")

        // Shader Presets
        Group {
            shaderPresetButton("Marble", key: "marble")
            shaderPresetButton("Voronoi", key: "voronoi")
            shaderPresetButton("Wood Grain", key: "wood")
            shaderPresetButton("Brushed Metal", key: "brushedmetal")
            shaderPresetButton("Checker", key: "checker")
        }

        // + Add Shader Node Menu
        Menu {
            Button("Tex Coord") { addShaderNode(kind: .texCoord) }
            Button("Noise Texture") { addShaderNode(kind: .noiseTexture) }
            Button("Voronoi Texture") { addShaderNode(kind: .voronoiTexture) }
            Button("Wave Texture") { addShaderNode(kind: .waveTexture) }
            Button("Checker Texture") { addShaderNode(kind: .checkerTexture) }
            Divider()
            Button("Color Ramp") { addShaderNode(kind: .colorRamp) }
            Button("Mix Color") { addShaderNode(kind: .mixColor) }
            Button("Math") { addShaderNode(kind: .math) }
            Button("Fresnel") { addShaderNode(kind: .fresnel) }
            Divider()
            Button("Principled BSDF") { addShaderNode(kind: .principledOutput) }
        } label: {
            Label("Add Node", systemImage: "plus")
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .disabled(activeMaterial == nil || activeShaderGraph?.program != nil)
        .accessibilityIdentifier("macpoly.nodeEditor.addShaderNode")

        Button("Clear") {
            attemptedCycleError = nil
            pendingWire = nil
            if let mat = activeMaterial {
                editorState.setShaderGraph(nil, for: mat.id)
            }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(activeShaderGraph == nil)

        // Bake & Apply to Material (1 undoable step)
        Button {
            editorState.bakeShaderGraphToActiveMaterial(resolution: 256)
        } label: {
            Label("Bake & Apply to Material", systemImage: "wand.and.stars")
        }
        .controlSize(.small)
        .buttonStyle(.studioPrimary)
        .disabled(activeShaderGraph == nil || currentCycleError != nil)
        .accessibilityIdentifier("macpoly.nodeEditor.bakeAndApplyButton")

        // View Compiled MSL Popover
        Button {
            showingMSLPopover.toggle()
        } label: {
            Label("View Compiled MSL", systemImage: "chevron.left.forwardslash.chevron.right")
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .disabled(activeShaderGraph == nil || activeShaderGraph?.program != nil)
        .accessibilityIdentifier("macpoly.nodeEditor.viewMSLButton")
        .popover(isPresented: $showingMSLPopover, arrowEdge: .top) {
            compiledMSLPopoverContent
        }
    }

    private func shaderPresetButton(_ title: String, key: String) -> some View {
        Button(title) {
            attemptedCycleError = nil
            editorState.applyShaderNodePreset(key, bakeToMaterial: true)
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .accessibilityIdentifier("macpoly.nodeEditor.shaderPreset.\(key)")
    }

    // MARK: - Live Cycle Validation Banner

    private func cycleValidationBanner(_ error: NodeGraphCycleError) -> some View {
        let portSummary = error.cyclePorts.isEmpty
            ? error.message
            : error.cyclePorts.joined(separator: "  ·  ")
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cycle Detected — Evaluation Blocked")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
                Text("Offending ports: \(portSummary)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
            Spacer()
            if attemptedCycleError != nil {
                Button("Dismiss") {
                    attemptedCycleError = nil
                }
                .controlSize(.mini)
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.18))
        .accessibilityIdentifier("macpoly.nodeEditor.cycleBanner")
    }

    // MARK: - Compiled MSL Popover

    private var compiledMSLPopoverContent: some View {
        let compilationResult: Result<String, PolyCoreError>? = activeShaderGraph.map {
            ShaderGraphCompiler.compileToMSL(graph: $0)
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Compiled Metal Shading Language (MSL)", systemImage: "cpu")
                    .font(.headline)
                Spacer()
                if case .success(let msl) = compilationResult {
                    Button("Copy MSL") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(msl, forType: .string)
                        editorState.statusBannerMessage = "Copied compiled MSL shader to clipboard."
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
            }

            Divider()

            switch compilationResult {
            case .success(let msl):
                let lineCount = msl.split(separator: "\n", omittingEmptySubsequences: false).count
                Text("\(activeShaderGraph?.name ?? "Shader Graph") · \(lineCount) lines")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                ScrollView([.vertical, .horizontal]) {
                    Text(msl)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color(red: 0.86, green: 0.92, blue: 0.98))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(Color(red: 0.08, green: 0.09, blue: 0.12), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3), lineWidth: 0.75))
                .frame(height: 320)

            case .failure(let err):
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text(err.localizedDescription)
                        .font(.callout)
                        .foregroundStyle(.red)
                }
                .padding(8)

            case .none:
                Text("No shader graph attached to the active material.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 560)
    }

    /// Both layouts render the same cards, sockets, parameters and undoable operations.
    @ViewBuilder private var nodeList: some View {
        switch editorState.nodeEditorMode {
        case .geometry:
            if let graph = activeGeometryGraph, let object = activeMeshObject {
                browse(graph.nodes.map { ($0.id, $0.name, $0.canvasPosition) }, links: graph.links) { id in
                    if let node = graph.nodes.first(where: { $0.id == id }) {
                        geometryNodeCard(node: node, graph: graph, objectID: object.id,
                                         isInCycle: currentCycleError?.cycleNodeIDs.contains(id) == true)
                    }
                } move: { id, position in
                    updateGeometryNode(nodeID: id, in: graph, objectID: object.id) { $0.canvasPosition = position }
                }
            } else { geometryEmptyStateOverlay }
        case .shader:
            if let graph = activeShaderGraph, let material = activeMaterial {
                browse(graph.nodes.map { ($0.id, $0.name, $0.canvasPosition) }, links: graph.links) { id in
                    if let node = graph.nodes.first(where: { $0.id == id }) {
                        shaderNodeCard(node: node, graph: graph, materialID: material.id,
                                       isInCycle: currentCycleError?.cycleNodeIDs.contains(id) == true)
                    }
                } move: { id, position in
                    updateShaderNode(nodeID: id, in: graph, materialID: material.id) { $0.canvasPosition = position }
                }
            } else { shaderEmptyStateOverlay }
        }
    }

    private func browse<Card: View>(_ rows: [(id: NodeID, name: String, point: SIMD2<Double>)],
                                    links: [NodeLink], @ViewBuilder card: (NodeID) -> Card,
                                    move: @escaping (NodeID, SIMD2<Double>) -> Void) -> some View {
        let current = rows.first { $0.id == listedNode } ?? rows.first
        func title(_ id: NodeID) -> String {
            guard let index = rows.firstIndex(where: { $0.id == id }) else { return "Missing node" }
            return "\(index + 1). \(rows[index].name)"
        }
        return HStack(spacing: 12) {
            List(rows, id: \.id, selection: Binding(get: { current?.id }, set: { listedNode = $0 })) { item in
                Text(title(item.id)).tag(item.id)
            }
            .frame(minWidth: 145, idealWidth: 200, maxWidth: 250)
            .focused($listFocused)
            .onAppear { listFocused = true }
            .accessibilityLabel("Graph nodes")
            .accessibilityIdentifier("macpoly.nodeEditor.list")
            if let current {
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 14) {
                        card(current.id)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(title(current.id)).font(.headline)
                            NodePositionControl(position: current.point, revision: editorState.snapshot.revision) {
                                move(current.id, $0)
                            }
                            Text("Connections").font(.headline)
                            let wires = links.filter { $0.fromNodeID == current.id || $0.toNodeID == current.id }
                            if wires.isEmpty { Text("No links") }
                            ForEach(wires) { link in
                                Text("\(title(link.fromNodeID)) · \(link.fromSocket) to \(title(link.toNodeID)) · \(link.toSocket)")
                            }
                            Text("Choose an output, then a node and input. Escape cancels a wire. A linked input disconnects when no wire is pending.")
                                .font(.callout)
                        }
                        .frame(width: 256, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    }.padding(12).padding(.bottom, pendingWire == nil ? 0 : 55)
                }
                .id(current.id)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Interactive Drafting Canvas (Dot-Grid + Bezier Noodles + Node Cards)

    private var interactiveCanvasSurface: some View {
        let cycleNodeSet = Set(currentCycleError?.cycleNodeIDs ?? [])

        return ZStack(alignment: .topLeading) {
            // 1. Dark Dot-Grid Drafting Background with Pan & Zoom Gestures
            Canvas { context, size in
                let minorStep = max(10.0, 24.0 * zoom)
                let majorEvery = 5

                let startCol = Int(floor(-totalPan.width / minorStep)) - 1
                let endCol = startCol + Int(ceil(size.width / minorStep)) + 3
                let startRow = Int(floor(-totalPan.height / minorStep)) - 1
                let endRow = startRow + Int(ceil(size.height / minorStep)) + 3

                for row in startRow...endRow {
                    let y = CGFloat(row) * minorStep + totalPan.height
                    guard y >= -4 && y <= size.height + 4 else { continue }
                    let isMajorRow = (row % majorEvery == 0)
                    for col in startCol...endCol {
                        let x = CGFloat(col) * minorStep + totalPan.width
                        guard x >= -4 && x <= size.width + 4 else { continue }
                        let isMajor = isMajorRow && (col % majorEvery == 0)
                        let radius: CGFloat = isMajor ? 1.6 : 1.0
                        let alpha: Double = isMajor ? 0.28 : 0.12
                        let dotRect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: dotRect), with: .color(Color.white.opacity(alpha)))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                pendingWire = nil
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        activePanDrag = value.translation
                    }
                    .onEnded { value in
                        panOffset.width += value.translation.width
                        panOffset.height += value.translation.height
                        activePanDrag = .zero
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { scale in
                        let base = magnificationBase ?? zoom
                        if magnificationBase == nil { magnificationBase = zoom }
                        zoom = min(maxZoom, max(minZoom, base * scale))
                    }
                    .onEnded { _ in
                        magnificationBase = nil
                    }
            )

            // 2. Smooth Cubic Bezier Connection Noodles
            bezierNoodlesCanvas(cycleNodeSet: cycleNodeSet)
                .allowsHitTesting(false)

            // 3. Draggable Node Cards or Clean Empty State
            switch editorState.nodeEditorMode {
            case .geometry:
                if let obj = activeMeshObject, let graph = activeGeometryGraph {
                    ForEach(graph.nodes) { node in
                        geometryNodeCard(
                            node: node,
                            graph: graph,
                            objectID: obj.id,
                            isInCycle: cycleNodeSet.contains(node.id)
                        )
                    }
                } else {
                    geometryEmptyStateOverlay
                }

            case .shader:
                if let mat = activeMaterial, let graph = activeShaderGraph {
                    ForEach(graph.nodes) { node in
                        shaderNodeCard(
                            node: node,
                            graph: graph,
                            materialID: mat.id,
                            isInCycle: cycleNodeSet.contains(node.id)
                        )
                    }
                } else {
                    shaderEmptyStateOverlay
                }
            }
        }
        .coordinateSpace(name: "nodeGraphCanvas")
    }

    // MARK: - Bezier Connection Noodles Layer

    private func bezierNoodlesCanvas(cycleNodeSet: Set<NodeID>) -> some View {
        Canvas { context, _ in
            switch editorState.nodeEditorMode {
            case .geometry:
                guard let graph = activeGeometryGraph else { return }
                let nodeMap = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
                for link in graph.links {
                    guard let fromNode = nodeMap[link.fromNodeID],
                          let toNode = nodeMap[link.toNodeID] else { continue }
                    let outputs = NodeCardMetrics.geometryOutputs(for: fromNode.kind)
                    let inputs = NodeCardMetrics.geometryInputs(for: toNode.kind)
                    let outIdx = outputs.firstIndex(where: { $0.name == link.fromSocket }) ?? 0
                    let inIdx = inputs.firstIndex(where: { $0.name == link.toSocket }) ?? 0
                    let socketType = outputs.indices.contains(outIdx) ? outputs[outIdx].type : .geometry

                    let fromPos = screenSocketPoint(
                        nodeID: fromNode.id,
                        canvasOrigin: fromNode.canvasPosition,
                        isOutput: true,
                        rowIndex: outIdx
                    )
                    let toPos = screenSocketPoint(
                        nodeID: toNode.id,
                        canvasOrigin: toNode.canvasPosition,
                        isOutput: false,
                        rowIndex: inIdx
                    )
                    let isCycleLink = cycleNodeSet.contains(link.fromNodeID) && cycleNodeSet.contains(link.toNodeID)
                    let strokeColor = isCycleLink ? Color.red : NodeCardMetrics.color(for: socketType)
                    drawCubicBezierNoodle(in: &context, from: fromPos, to: toPos, color: strokeColor)
                }

            case .shader:
                guard let graph = activeShaderGraph else { return }
                let nodeMap = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
                for link in graph.links {
                    guard let fromNode = nodeMap[link.fromNodeID],
                          let toNode = nodeMap[link.toNodeID] else { continue }
                    let outputs = NodeCardMetrics.shaderOutputs(for: fromNode.kind)
                    let inputs = NodeCardMetrics.shaderInputs(for: toNode.kind)
                    let outIdx = outputs.firstIndex(where: { $0.name == link.fromSocket }) ?? 0
                    let inIdx = inputs.firstIndex(where: { $0.name == link.toSocket }) ?? 0
                    let socketType = outputs.indices.contains(outIdx) ? outputs[outIdx].type : .float

                    let fromPos = screenSocketPoint(
                        nodeID: fromNode.id,
                        canvasOrigin: fromNode.canvasPosition,
                        isOutput: true,
                        rowIndex: outIdx
                    )
                    let toPos = screenSocketPoint(
                        nodeID: toNode.id,
                        canvasOrigin: toNode.canvasPosition,
                        isOutput: false,
                        rowIndex: inIdx
                    )
                    let isCycleLink = cycleNodeSet.contains(link.fromNodeID) && cycleNodeSet.contains(link.toNodeID)
                    let strokeColor = isCycleLink ? Color.red : NodeCardMetrics.color(for: socketType)
                    drawCubicBezierNoodle(in: &context, from: fromPos, to: toPos, color: strokeColor)
                }
            }
        }
    }

    private func screenSocketPoint(
        nodeID: NodeID,
        canvasOrigin: SIMD2<Double>,
        isOutput: Bool,
        rowIndex: Int
    ) -> CGPoint {
        let local = NodeCardMetrics.socketLocalPoint(isOutput: isOutput, rowIndex: rowIndex)
        let effectiveOrigin = effectiveCanvasOrigin(nodeID: nodeID, base: canvasOrigin)
        let canvasPt = CGPoint(
            x: CGFloat(effectiveOrigin.x) + local.x,
            y: CGFloat(effectiveOrigin.y) + local.y
        )
        return CGPoint(
            x: canvasPt.x * zoom + totalPan.width,
            y: canvasPt.y * zoom + totalPan.height
        )
    }

    private func effectiveCanvasOrigin(nodeID: NodeID, base: SIMD2<Double>) -> SIMD2<Double> {
        guard draggedNodeID == nodeID else { return base }
        return SIMD2<Double>(
            base.x + Double(draggedNodeScreenDelta.width / zoom),
            base.y + Double(draggedNodeScreenDelta.height / zoom)
        )
    }

    private func drawCubicBezierNoodle(
        in context: inout GraphicsContext,
        from start: CGPoint,
        to end: CGPoint,
        color: Color
    ) {
        let dx = max(44.0 * zoom, abs(end.x - start.x) * 0.45)
        let c1 = CGPoint(x: start.x + dx, y: start.y)
        let c2 = CGPoint(x: end.x - dx, y: end.y)

        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: c1, control2: c2)

        // Subtle outer glow
        context.stroke(
            path,
            with: .color(color.opacity(0.24)),
            style: StrokeStyle(lineWidth: max(4.5, 5.5 * zoom), lineCap: .round)
        )
        // Crisp inner noodle
        context.stroke(
            path,
            with: .color(color.opacity(0.95)),
            style: StrokeStyle(lineWidth: max(1.8, 2.4 * zoom), lineCap: .round)
        )
    }

    // MARK: - Geometry Node Card

    private func geometryNodeCard(
        node: GeometryNode,
        graph: GeometryNodeGraph,
        objectID: ObjectID,
        isInCycle: Bool
    ) -> some View {
        let inputs = NodeCardMetrics.geometryInputs(for: node.kind)
        let outputs = NodeCardMetrics.geometryOutputs(for: node.kind)
        let effectiveOrigin = effectiveCanvasOrigin(nodeID: node.id, base: node.canvasPosition)
        let screenX = CGFloat(effectiveOrigin.x) * zoom + totalPan.width
        let screenY = CGFloat(effectiveOrigin.y) * zoom + totalPan.height
        let headerColor = NodeCardMetrics.geometryHeaderColor(for: node.kind)
        let canDelete = node.kind != .groupInput && node.kind != .groupOutput

        return nodeCardShell(
            nodeID: node.id,
            title: node.muted ? "Muted · " + node.name : node.name,
            headerColor: node.muted ? .gray : headerColor,
            isInCycle: isInCycle,
            canDelete: canDelete,
            inputs: inputs,
            outputs: outputs,
            linkedInputSockets: Set(graph.links.filter { $0.toNodeID == node.id }.map(\.toSocket)),
            linkedOutputSockets: Set(graph.links.filter { $0.fromNodeID == node.id }.map(\.fromSocket)),
            onDelete: {
                deleteGeometryNode(nodeID: node.id, in: graph, objectID: objectID)
            },
            onTapOutput: { socket in
                pendingWire = PendingWireSource(
                    nodeID: node.id,
                    nodeName: node.name,
                    socketName: socket.name,
                    socketType: socket.type
                )
                attemptedCycleError = nil
            },
            onTapInput: { socket in
                if let source = pendingWire {
                    connectGeometryLink(
                        from: source,
                        toNodeID: node.id,
                        toSocket: socket.name,
                        in: graph,
                        objectID: objectID
                    )
                    pendingWire = nil
                } else {
                    disconnectGeometryInput(nodeID: node.id, socketName: socket.name, in: graph, objectID: objectID)
                }
            },
            onCommitDrag: { canvasDelta in
                updateGeometryNode(nodeID: node.id, in: graph, objectID: objectID) { n in
                    n.canvasPosition = SIMD2<Double>(
                        (n.canvasPosition.x + canvasDelta.x).rounded(),
                        (n.canvasPosition.y + canvasDelta.y).rounded()
                    )
                }
            },
            parametersBody: {
                // Settings shown on the object are read and changed there, so the card shows what is in use.
                geometryNodeParametersView(node: graph.applyingInputs().nodes.first { $0.id == node.id } ?? node, graph: graph, objectID: objectID)
                GeometryOfferMenu(node: node, graph: graph) { editorState.setGeometryGraph($0, for: objectID) }
                    fail: { editorState.reportTransientError($0) }
                if !node.kind.fieldOutputs.isEmpty {
                    Button {
                        fieldEditorNode = node
                    } label: {
                        Label("Fields & Spreadsheet", systemImage: "tablecells")
                    }
                    .controlSize(.small).environment(\.colorScheme, .dark)
                    .accessibilityIdentifier("macpoly.nodeEditor.openFields")
                }
                if node.kind.bypassSocket == "Geometry" && node.kind != .instanceOnPoints || node.kind.bypassSocket == "Curve" {
                    Toggle("Mute", isOn: Binding(
                        get: { node.muted },
                        set: { enabled in
                            var draft = graph
                            do {
                                try draft.editNode(node.id) { $0.muted = enabled }
                                editorState.setGeometryGraph(draft, for: objectID)
                            } catch { editorState.reportTransientError(error.localizedDescription) }
                        }
                    ))
                    .controlSize(.mini)
                    .foregroundStyle(.white)
                }
            }
        )
        .scaleEffect(useNodeList ? 1 : zoom, anchor: .topLeading)
        .offset(x: useNodeList ? 0 : screenX, y: useNodeList ? 0 : screenY)
    }

    @ViewBuilder
    private func geometryNodeParametersView(
        node: GeometryNode,
        graph: GeometryNodeGraph,
        objectID: ObjectID
    ) -> some View {
        switch node.kind {
        case .setPositionNoise:
            intParamRow(
                label: "Seed",
                value: node.parameters["seed"]?.intValue ?? 42,
                range: 0...9999
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "seed", value: .int(v), in: graph, objectID: objectID)
            }
            floatSliderRow(
                label: "Scale",
                value: node.parameters["scale"]?.floatValue ?? 1.5,
                range: 0.1...10.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "scale", value: .float(v), in: graph, objectID: objectID)
            }
            floatSliderRow(
                label: "Amplitude",
                value: node.parameters["amplitude"]?.floatValue ?? 0.25,
                range: 0.0...2.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "amplitude", value: .float(v), in: graph, objectID: objectID)
            }
            intParamRow(
                label: "Detail",
                value: node.parameters["detail"]?.intValue ?? 3,
                range: 1...6
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "detail", value: .int(v), in: graph, objectID: objectID)
            }

        case .distributePointsOnFaces:
            intParamRow(
                label: "Seed",
                value: node.parameters["seed"]?.intValue ?? 421,
                range: 0...9999
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "seed", value: .int(v), in: graph, objectID: objectID)
            }
            intSliderRow(
                label: node.parameters["distanceMin"] == nil ? "Count" : "Darts",
                value: node.parameters["count"]?.intValue ?? 24,
                range: 1...(graph.formatVersion == 2 ? 10000 : 256)
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "count", value: .int(v), in: graph, objectID: objectID)
            }

            Toggle("Poisson Disk", isOn: Binding(
                get: { node.parameters["distanceMin"] != nil },
                set: { enabled in
                    do {
                        var draft = graph
                        try draft.editNode(node.id) { $0.parameters["distanceMin"] = enabled ? .float(0.1) : nil }
                        editorState.setGeometryGraph(draft, for: objectID)
                    } catch { editorState.reportTransientError(error.localizedDescription) }
                }
            )).controlSize(.mini).foregroundStyle(.white)
                .help("Use seeded surface samples with a minimum separation. This upgrades legacy graphs to shared instances.")
            if let spacing = node.parameters["distanceMin"]?.floatValue {
                HStack {
                    Text("Distance Min").font(.caption).foregroundStyle(.white)
                    TextField("Distance Min", value: Binding(
                        get: { spacing }, set: { distance in
                            updateGeometryParam(nodeID: node.id, key: "distanceMin", value: .float(distance),
                                                in: graph, objectID: objectID)
                        }), format: .number.precision(.significantDigits(1...8)))
                        .controlSize(.small).accessibilityLabel("Minimum separation in local meters")
                    Text("m").font(.caption).foregroundStyle(.white)
                }.help("Minimum distance between accepted points in local space. Zero keeps every candidate.")
            }

        case .instanceOnPoints:
            intParamRow(
                label: "Seed",
                value: node.parameters["seed"]?.intValue ?? 438,
                range: 0...9999
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "seed", value: .int(v), in: graph, objectID: objectID)
            }
            floatSliderRow(
                label: "Min Scale",
                value: node.parameters["minScale"]?.floatValue ?? 0.15,
                range: 0.02...2.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "minScale", value: .float(v), in: graph, objectID: objectID)
            }
            floatSliderRow(
                label: "Max Scale",
                value: node.parameters["maxScale"]?.floatValue ?? 0.35,
                range: 0.02...2.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "maxScale", value: .float(v), in: graph, objectID: objectID)
            }
            Toggle("Align to Normal", isOn: Binding(
                get: { node.parameters["alignNormal"]?.boolValue ?? true },
                set: { v in
                    updateGeometryParam(nodeID: node.id, key: "alignNormal", value: .bool(v), in: graph, objectID: objectID)
                }
            ))
            .font(.system(size: 10))
            .foregroundStyle(.white.opacity(0.85))
            .controlSize(.mini)

        case .subdivide:
            intParamRow(
                label: "Levels",
                value: node.parameters["levels"]?.intValue ?? 1,
                range: 0...MeshBudget.subdivisionLevels
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "levels", value: .int(v), in: graph, objectID: objectID)
            }

        case .transform:
            let trans = node.parameters["translation"]?.vec3Value ?? .zero
            let scl = node.parameters["scale"]?.vec3Value ?? SIMD3<Double>(1, 1, 1)
            floatSliderRow(label: "Move Y", value: trans.y, range: -4.0...4.0, format: "%.2f") { v in
                updateGeometryParam(
                    nodeID: node.id,
                    key: "translation",
                    value: .vec3(SIMD3<Double>(trans.x, v, trans.z)),
                    in: graph,
                    objectID: objectID
                )
            }
            floatSliderRow(label: "Scale", value: scl.x, range: 0.1...4.0, format: "%.2f") { v in
                updateGeometryParam(
                    nodeID: node.id,
                    key: "scale",
                    value: .vec3(SIMD3<Double>(v, v, v)),
                    in: graph,
                    objectID: objectID
                )
            }

        case .primitiveCube:
            floatSliderRow(
                label: "Size",
                value: node.parameters["size"]?.floatValue ?? 1.0,
                range: 0.1...4.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "size", value: .float(v), in: graph, objectID: objectID)
            }

        case .primitiveSphere:
            floatSliderRow(
                label: "Radius",
                value: node.parameters["radius"]?.floatValue ?? 0.5,
                range: 0.1...4.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "radius", value: .float(v), in: graph, objectID: objectID)
            }
            intParamRow(
                label: "Segments",
                value: node.parameters["segments"]?.intValue ?? 16,
                range: 6...48
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "segments", value: .int(v), in: graph, objectID: objectID)
            }

        case .primitiveCone, .primitiveCylinder:
            floatSliderRow(
                label: "Radius",
                value: node.parameters["radius"]?.floatValue ?? 0.5,
                range: 0.05...3.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "radius", value: .float(v), in: graph, objectID: objectID)
            }
            floatSliderRow(
                label: "Height",
                value: node.parameters["height"]?.floatValue ?? 1.4,
                range: 0.1...5.0,
                format: "%.2f"
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "height", value: .float(v), in: graph, objectID: objectID)
            }
            intParamRow(
                label: "Segments",
                value: node.parameters["segments"]?.intValue ?? 10,
                range: 4...48
            ) { v in
                updateGeometryParam(nodeID: node.id, key: "segments", value: .int(v), in: graph, objectID: objectID)
            }

        case .booleanOp:
            let op = node.parameters["operation"]?.stringValue ?? "union"
            Picker("Op", selection: Binding(
                get: { op },
                set: { v in
                    updateGeometryParam(nodeID: node.id, key: "operation", value: .string(v), in: graph, objectID: objectID)
                }
            )) {
                Text("Union").tag("union")
                Text("Diff").tag("difference")
                Text("Intersect").tag("intersection")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.mini)

        case .primitiveGrid:
            floatSliderRow(label: "Width", value: node.parameters["width"]?.floatValue ?? 4.0, range: 0.2...16.0, format: "%.1f") { v in
                updateGeometryParam(nodeID: node.id, key: "width", value: .float(v), in: graph, objectID: objectID)
            }
            floatSliderRow(label: "Depth", value: node.parameters["depth"]?.floatValue ?? 4.0, range: 0.2...16.0, format: "%.1f") { v in
                updateGeometryParam(nodeID: node.id, key: "depth", value: .float(v), in: graph, objectID: objectID)
            }
            intParamRow(label: "Seg X", value: node.parameters["segX"]?.intValue ?? 8, range: 1...32) { v in
                updateGeometryParam(nodeID: node.id, key: "segX", value: .int(v), in: graph, objectID: objectID)
            }

        case .primitiveTorus:
            floatSliderRow(label: "Major R", value: node.parameters["majorRadius"]?.floatValue ?? 1.0, range: 0.1...5.0, format: "%.2f") { v in
                updateGeometryParam(nodeID: node.id, key: "majorRadius", value: .float(v), in: graph, objectID: objectID)
            }
            floatSliderRow(label: "Minor R", value: node.parameters["minorRadius"]?.floatValue ?? 0.25, range: 0.02...1.5, format: "%.2f") { v in
                updateGeometryParam(nodeID: node.id, key: "minorRadius", value: .float(v), in: graph, objectID: objectID)
            }

        case .curveSpline:
            floatSliderRow(label: "Radius", value: node.parameters["radius"]?.floatValue ?? 1.2, range: 0.2...4.0, format: "%.2f") { v in
                updateGeometryParam(nodeID: node.id, key: "radius", value: .float(v), in: graph, objectID: objectID)
            }
            floatSliderRow(label: "Turns", value: node.parameters["turns"]?.floatValue ?? 2.0, range: 0.5...5.0, format: "%.1f") { v in
                updateGeometryParam(nodeID: node.id, key: "turns", value: .float(v), in: graph, objectID: objectID)
            }
            floatSliderRow(label: "Height", value: node.parameters["height"]?.floatValue ?? 2.2, range: 0.2...8.0, format: "%.2f") { v in
                updateGeometryParam(nodeID: node.id, key: "height", value: .float(v), in: graph, objectID: objectID)
            }

        case .extrudeMesh:
            floatSliderRow(label: "Offset", value: node.parameters["distance"]?.floatValue ?? 0.2, range: -0.5...1.0, format: "%.2f") { v in
                updateGeometryParam(nodeID: node.id, key: "distance", value: .float(v), in: graph, objectID: objectID)
            }

        case .mergeByDistance:
            floatSliderRow(label: "Distance", value: node.parameters["distance"]?.floatValue ?? 0.01, range: 0.001...0.2, format: "%.3f") { v in
                updateGeometryParam(nodeID: node.id, key: "distance", value: .float(v), in: graph, objectID: objectID)
            }

        case .hairStrands:
            intParamRow(label: "Strands", value: node.parameters["count"]?.intValue ?? 160, range: 16...600) { v in
                updateGeometryParam(nodeID: node.id, key: "count", value: .int(v), in: graph, objectID: objectID)
            }
            floatSliderRow(label: "Length", value: node.parameters["length"]?.floatValue ?? 0.35, range: 0.05...1.5, format: "%.2f") { v in
                updateGeometryParam(nodeID: node.id, key: "length", value: .float(v), in: graph, objectID: objectID)
            }

        case .realizeInstances:
            Toggle("Realize All", isOn: Binding(get: { node.parameters["depth"] == nil }, set: { all in
                updateGeometryNode(nodeID: node.id, in: graph, objectID: objectID) {
                    $0.parameters["depth"] = all ? nil : .int(1)
                }
            })).controlSize(.mini).foregroundStyle(.white)
                .help("Realize all nesting levels in the selected placement range.")
            if let depth = node.parameters["depth"]?.intValue {
                intParamRow(label: "Depth", value: depth, range: 0...16384) { value in
                    updateGeometryParam(nodeID: node.id, key: "depth", value: .int(value), in: graph, objectID: objectID)
                }.help("Number of nesting levels to consume. Zero leaves the instances shared.")
            }
            intParamRow(label: "Start", value: node.parameters["start"]?.intValue ?? 0,
                        range: 0...GeometryInstanceSet.limit) { value in
                updateGeometryParam(nodeID: node.id, key: "start", value: .int(value), in: graph, objectID: objectID)
            }
            Toggle("All remaining placements", isOn: Binding(get: { node.parameters["count"] == nil }, set: { all in
                updateGeometryNode(nodeID: node.id, in: graph, objectID: objectID) {
                    $0.parameters["count"] = all ? nil : .int(1)
                }
            })).controlSize(.mini).foregroundStyle(.white)
            if let count = node.parameters["count"]?.intValue {
                intParamRow(label: "Count", value: count, range: 0...GeometryInstanceSet.limit) { value in
                    updateGeometryParam(nodeID: node.id, key: "count", value: .int(value), in: graph, objectID: objectID)
                }
            }

        case .groupInput, .groupOutput, .joinGeometry, .setMaterial:
            EmptyView()

        default:
            GeometryNodeSettings(node: node, host: objectID, editor: editorState) { key, value, moving in
                editorState.changeGeometryGraph(graph.setting(value, for: .init(node.id, key: key)), for: objectID, moving: moving)
            }
        }
    }

    // MARK: - Shader Node Card

    private func shaderNodeCard(
        node: ShaderNode,
        graph: ShaderNodeGraph,
        materialID: MaterialID,
        isInCycle: Bool
    ) -> some View {
        let inputs = NodeCardMetrics.shaderInputs(for: node.kind)
        let outputs = NodeCardMetrics.shaderOutputs(for: node.kind)
        let effectiveOrigin = effectiveCanvasOrigin(nodeID: node.id, base: node.canvasPosition)
        let screenX = CGFloat(effectiveOrigin.x) * zoom + totalPan.width
        let screenY = CGFloat(effectiveOrigin.y) * zoom + totalPan.height
        let headerColor = NodeCardMetrics.shaderHeaderColor(for: node.kind)
        let canDelete = node.kind != .principledOutput

        return nodeCardShell(
            nodeID: node.id,
            title: node.name,
            headerColor: headerColor,
            isInCycle: isInCycle,
            canDelete: canDelete,
            inputs: inputs,
            outputs: outputs,
            linkedInputSockets: Set(graph.links.filter { $0.toNodeID == node.id }.map(\.toSocket)),
            linkedOutputSockets: Set(graph.links.filter { $0.fromNodeID == node.id }.map(\.fromSocket)),
            onDelete: {
                deleteShaderNode(nodeID: node.id, in: graph, materialID: materialID)
            },
            onTapOutput: { socket in
                pendingWire = PendingWireSource(
                    nodeID: node.id,
                    nodeName: node.name,
                    socketName: socket.name,
                    socketType: socket.type
                )
                attemptedCycleError = nil
            },
            onTapInput: { socket in
                if let source = pendingWire {
                    connectShaderLink(
                        from: source,
                        toNodeID: node.id,
                        toSocket: socket.name,
                        in: graph,
                        materialID: materialID
                    )
                    pendingWire = nil
                } else {
                    disconnectShaderInput(nodeID: node.id, socketName: socket.name, in: graph, materialID: materialID)
                }
            },
            onCommitDrag: { canvasDelta in
                updateShaderNode(nodeID: node.id, in: graph, materialID: materialID) { n in
                    n.canvasPosition = SIMD2<Double>(
                        (n.canvasPosition.x + canvasDelta.x).rounded(),
                        (n.canvasPosition.y + canvasDelta.y).rounded()
                    )
                }
            },
            parametersBody: {
                shaderNodeParametersView(node: node, graph: graph, materialID: materialID)
            }
        )
        .scaleEffect(useNodeList ? 1 : zoom, anchor: .topLeading)
        .offset(x: useNodeList ? 0 : screenX, y: useNodeList ? 0 : screenY)
    }

    @ViewBuilder
    private func shaderNodeParametersView(
        node: ShaderNode,
        graph: ShaderNodeGraph,
        materialID: MaterialID
    ) -> some View {
        switch node.kind {
        case .noiseTexture:
            floatSliderRow(
                label: "Scale",
                value: node.parameters["scale"]?.floatValue ?? 8.0,
                range: 0.5...40.0,
                format: "%.1f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "scale", value: .float(v), in: graph, materialID: materialID)
            }
            intParamRow(
                label: "Detail",
                value: node.parameters["detail"]?.intValue ?? 4,
                range: 1...8
            ) { v in
                updateShaderParam(nodeID: node.id, key: "detail", value: .int(v), in: graph, materialID: materialID)
            }
            floatSliderRow(
                label: "Rough",
                value: node.parameters["roughness"]?.floatValue ?? 0.5,
                range: 0.0...1.0,
                format: "%.2f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "roughness", value: .float(v), in: graph, materialID: materialID)
            }

        case .voronoiTexture:
            floatSliderRow(
                label: "Scale",
                value: node.parameters["scale"]?.floatValue ?? 8.0,
                range: 0.5...40.0,
                format: "%.1f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "scale", value: .float(v), in: graph, materialID: materialID)
            }
            floatSliderRow(
                label: "Jitter",
                value: node.parameters["randomness"]?.floatValue ?? 1.0,
                range: 0.0...1.0,
                format: "%.2f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "randomness", value: .float(v), in: graph, materialID: materialID)
            }

        case .waveTexture:
            floatSliderRow(
                label: "Scale",
                value: node.parameters["scale"]?.floatValue ?? 6.0,
                range: 0.5...30.0,
                format: "%.1f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "scale", value: .float(v), in: graph, materialID: materialID)
            }
            floatSliderRow(
                label: "Distort",
                value: node.parameters["distortion"]?.floatValue ?? 4.0,
                range: 0.0...15.0,
                format: "%.1f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "distortion", value: .float(v), in: graph, materialID: materialID)
            }

        case .checkerTexture:
            floatSliderRow(
                label: "Scale",
                value: node.parameters["scale"]?.floatValue ?? 8.0,
                range: 1.0...32.0,
                format: "%.0f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "scale", value: .float(v), in: graph, materialID: materialID)
            }
            colorPairRow(
                colorA: node.parameters["colorA"]?.colorValue ?? SIMD4<Double>(0.15, 0.16, 0.18, 1.0),
                colorB: node.parameters["colorB"]?.colorValue ?? SIMD4<Double>(0.88, 0.89, 0.91, 1.0),
                onChangeA: { c in
                    updateShaderParam(nodeID: node.id, key: "colorA", value: .color(c), in: graph, materialID: materialID)
                },
                onChangeB: { c in
                    updateShaderParam(nodeID: node.id, key: "colorB", value: .color(c), in: graph, materialID: materialID)
                }
            )

        case .colorRamp:
            let cA = node.parameters["colorA"]?.colorValue ?? SIMD4<Double>(0.15, 0.18, 0.22, 1.0)
            let cB = node.parameters["colorB"]?.colorValue ?? SIMD4<Double>(0.92, 0.90, 0.88, 1.0)
            RoundedRectangle(cornerRadius: 4)
                .fill(
                    LinearGradient(
                        colors: [swiftUIColor(from: cA), swiftUIColor(from: cB)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 12)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.25), lineWidth: 0.75))
            colorPairRow(
                colorA: cA,
                colorB: cB,
                onChangeA: { c in
                    updateShaderParam(nodeID: node.id, key: "colorA", value: .color(c), in: graph, materialID: materialID)
                },
                onChangeB: { c in
                    updateShaderParam(nodeID: node.id, key: "colorB", value: .color(c), in: graph, materialID: materialID)
                }
            )

        case .mixColor:
            floatSliderRow(
                label: "Fac",
                value: node.parameters["fac"]?.floatValue ?? 0.5,
                range: 0.0...1.0,
                format: "%.2f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "fac", value: .float(v), in: graph, materialID: materialID)
            }
            colorPairRow(
                colorA: node.parameters["colorA"]?.colorValue ?? SIMD4<Double>(0.2, 0.2, 0.2, 1.0),
                colorB: node.parameters["colorB"]?.colorValue ?? SIMD4<Double>(0.9, 0.9, 0.9, 1.0),
                onChangeA: { c in
                    updateShaderParam(nodeID: node.id, key: "colorA", value: .color(c), in: graph, materialID: materialID)
                },
                onChangeB: { c in
                    updateShaderParam(nodeID: node.id, key: "colorB", value: .color(c), in: graph, materialID: materialID)
                }
            )

        case .math:
            let op = node.parameters["operation"]?.stringValue ?? "multiply"
            Picker("Math", selection: Binding(
                get: { op },
                set: { v in
                    updateShaderParam(nodeID: node.id, key: "operation", value: .string(v), in: graph, materialID: materialID)
                }
            )) {
                Text("Add").tag("add")
                Text("Mul").tag("multiply")
                Text("Pow").tag("power")
                Text("Sin").tag("sine")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.mini)

            floatSliderRow(
                label: "Value",
                value: node.parameters["value"]?.floatValue ?? 1.0,
                range: 0.0...4.0,
                format: "%.2f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "value", value: .float(v), in: graph, materialID: materialID)
            }

        case .fresnel:
            floatSliderRow(
                label: "IOR",
                value: node.parameters["ior"]?.floatValue ?? 1.45,
                range: 1.0...3.0,
                format: "%.2f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "ior", value: .float(v), in: graph, materialID: materialID)
            }

        case .principledOutput:
            floatSliderRow(
                label: "Metallic",
                value: node.parameters["metallic"]?.floatValue ?? 0.0,
                range: 0.0...1.0,
                format: "%.2f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "metallic", value: .float(v), in: graph, materialID: materialID)
            }
            floatSliderRow(
                label: "Roughness",
                value: node.parameters["roughness"]?.floatValue ?? 0.45,
                range: 0.0...1.0,
                format: "%.2f"
            ) { v in
                updateShaderParam(nodeID: node.id, key: "roughness", value: .float(v), in: graph, materialID: materialID)
            }

        case .texCoord:
            EmptyView()
        }
    }

    // MARK: - Shared Node Card Chrome

    private func nodeCardShell<ParametersContent: View>(
        nodeID: NodeID,
        title: String,
        headerColor: Color,
        isInCycle: Bool,
        canDelete: Bool,
        inputs: [NodeSocketDescriptor],
        outputs: [NodeSocketDescriptor],
        linkedInputSockets: Set<String>,
        linkedOutputSockets: Set<String>,
        onDelete: @escaping () -> Void,
        onTapOutput: @escaping (NodeSocketDescriptor) -> Void,
        onTapInput: @escaping (NodeSocketDescriptor) -> Void,
        onCommitDrag: @escaping (SIMD2<Double>) -> Void,
        @ViewBuilder parametersBody: () -> ParametersContent
    ) -> some View {
        let socketRows = max(inputs.count, outputs.count)
        let isDragging = (draggedNodeID == nodeID)

        return VStack(alignment: .leading, spacing: 0) {
            // Color-coded draggable header bar
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.65))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if canDelete {
                    Button(action: onDelete) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                    .help("Remove Node")
                    .accessibilityLabel("Remove node \(title)")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: NodeCardMetrics.headerHeight)
            .background(
                LinearGradient(
                    colors: [headerColor, headerColor.opacity(0.78)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("nodeGraphCanvas"))
                    .onChanged { value in
                        draggedNodeID = nodeID
                        draggedNodeScreenDelta = value.translation
                    }
                    .onEnded { value in
                        let canvasDelta = SIMD2<Double>(
                            Double(value.translation.width / zoom),
                            Double(value.translation.height / zoom)
                        )
                        draggedNodeID = nil
                        draggedNodeScreenDelta = .zero
                        onCommitDrag(canvasDelta)
                    }, including: useNodeList ? .subviews : .all
            )

            // Typed Input / Output Socket Rows (aligned with NodeCardMetrics!)
            if socketRows > 0 {
                VStack(spacing: 0) {
                    ForEach(0..<socketRows, id: \.self) { rowIdx in
                        HStack(spacing: 4) {
                            if rowIdx < inputs.count {
                                let sock = inputs[rowIdx]
                                let isLinked = linkedInputSockets.contains(sock.name)
                                let isTargetReady = (pendingWire != nil && pendingWire?.nodeID != nodeID)
                                Button {
                                    onTapInput(sock)
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(isLinked ? NodeCardMetrics.color(for: sock.type) : Color(red: 0.14, green: 0.15, blue: 0.19))
                                            .overlay(
                                                Circle().stroke(
                                                    isTargetReady ? Color.white : NodeCardMetrics.color(for: sock.type),
                                                    lineWidth: isTargetReady ? 2.0 : 1.5
                                                )
                                            )
                                            .frame(width: NodeCardMetrics.socketDotSize, height: NodeCardMetrics.socketDotSize)
                                            .offset(x: -(NodeCardMetrics.socketDotSize * 0.5))
                                        Text(sock.name)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(0.86))
                                            .lineLimit(1)
                                            .offset(x: -(NodeCardMetrics.socketDotSize * 0.4))
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(title), input \(sock.name), \(sock.type.rawValue)")
                                .accessibilityValue(isLinked ? "Connected" : "Unconnected")
                                .accessibilityHint(pendingWire != nil ? "Finish connection" : (isLinked ? "Disconnect" : "Select an output first"))
                                .help(pendingWire != nil ? "Click to connect wire to \(sock.name)" : (isLinked ? "Click to disconnect \(sock.name)" : sock.name))
                            }

                            Spacer(minLength: 4)

                            if rowIdx < outputs.count {
                                let sock = outputs[rowIdx]
                                let isLinked = linkedOutputSockets.contains(sock.name)
                                let isSourceActive = (pendingWire?.nodeID == nodeID && pendingWire?.socketName == sock.name)
                                Button {
                                    onTapOutput(sock)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(sock.name)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(0.86))
                                            .lineLimit(1)
                                            .offset(x: NodeCardMetrics.socketDotSize * 0.4)
                                        Circle()
                                            .fill(isLinked || isSourceActive ? NodeCardMetrics.color(for: sock.type) : Color(red: 0.14, green: 0.15, blue: 0.19))
                                            .overlay(
                                                Circle().stroke(
                                                    isSourceActive ? Color.white : NodeCardMetrics.color(for: sock.type),
                                                    lineWidth: isSourceActive ? 2.0 : 1.5
                                                )
                                            )
                                            .frame(width: NodeCardMetrics.socketDotSize, height: NodeCardMetrics.socketDotSize)
                                            .offset(x: NodeCardMetrics.socketDotSize * 0.5)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(title), output \(sock.name), \(sock.type.rawValue)")
                                .accessibilityValue(isSourceActive ? "Wiring" : (isLinked ? "Connected" : "Unconnected"))
                                .accessibilityHint("Start connection")
                                .help("Click to wire from \(sock.name)")
                            }
                        }
                        .frame(height: NodeCardMetrics.socketRowHeight)
                    }
                }
                .padding(.top, NodeCardMetrics.bodyTopPadding)
                .padding(.bottom, 6)
            }

            // Inline Parameter Controls
            VStack(alignment: .leading, spacing: 5) {
                parametersBody()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .frame(width: NodeCardMetrics.cardWidth, alignment: .topLeading)
        .background(Color(red: 0.135, green: 0.148, blue: 0.180).opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(
                    isInCycle ? Color.red : (isDragging ? Color.accentColor : Color.white.opacity(0.16)),
                    lineWidth: isInCycle || isDragging ? 1.8 : 0.9
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: isDragging ? 12 : 6, x: 0, y: 4)
    }

    // MARK: - Inline Node Parameter Controls

    private func floatSliderRow(
        label: String,
        value: Double,
        range: ClosedRange<Double>,
        format: String,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.74))
                .frame(width: 54, alignment: .leading)
                .lineLimit(1)
            Slider(
                value: Binding(
                    get: { min(max(value, range.lowerBound), range.upperBound) },
                    set: { onChange($0) }
                ),
                in: range
            )
            .controlSize(.mini)
            .accessibilityLabel(label)
            Text(String(format: format, value))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.88))
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func intSliderRow(
        label: String,
        value: Int,
        range: ClosedRange<Int>,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.74))
                .frame(width: 54, alignment: .leading)
                .lineLimit(1)
            Slider(
                value: Binding(
                    get: { Double(min(max(value, range.lowerBound), range.upperBound)) },
                    set: { onChange(Int($0.rounded())) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound),
                step: 1
            )
            .controlSize(.mini)
            .accessibilityLabel(label)
            Text("\(value)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.88))
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func intParamRow(
        label: String,
        value: Int,
        range: ClosedRange<Int>,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.74))
            Spacer()
            Text("\(value)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.9))
            Stepper(label, value: Binding(
                get: { min(max(value, range.lowerBound), range.upperBound) },
                set: { onChange($0) }
            ), in: range)
            .labelsHidden()
            .controlSize(.mini)
        }
    }

    private func colorPairRow(
        colorA: SIMD4<Double>,
        colorB: SIMD4<Double>,
        onChangeA: @escaping (SIMD4<Double>) -> Void,
        onChangeB: @escaping (SIMD4<Double>) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            ColorPicker("A", selection: Binding(
                get: { swiftUIColor(from: colorA) },
                set: { onChangeA(simdColor(from: $0)) }
            ), supportsOpacity: false)
            .font(.system(size: 10))
            .foregroundStyle(Color.white.opacity(0.78))

            Spacer()

            ColorPicker("B", selection: Binding(
                get: { swiftUIColor(from: colorB) },
                set: { onChangeB(simdColor(from: $0)) }
            ), supportsOpacity: false)
            .font(.system(size: 10))
            .foregroundStyle(Color.white.opacity(0.78))
        }
    }

    private func swiftUIColor(from v: SIMD4<Double>) -> Color {
        Color(.sRGB, red: min(1, max(0, v.x)), green: min(1, max(0, v.y)), blue: min(1, max(0, v.z)), opacity: 1.0)
    }

    private func simdColor(from color: Color) -> SIMD4<Double> {
        if let ns = NSColor(color).usingColorSpace(.sRGB) {
            return SIMD4<Double>(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent), 1.0)
        }
        return SIMD4<Double>(0.5, 0.5, 0.5, 1.0)
    }

    // MARK: - Empty States

    private var geometryEmptyStateOverlay: some View {
        VStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 28))
                .foregroundStyle(.cyan.opacity(0.85))
            if let obj = activeMeshObject {
                Text("No Geometry Node Graph on '\(obj.name)'")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Start from a procedural preset or add individual nodes from the toolbar.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
                HStack(spacing: 8) {
                    Button("Noise Displace Preset") {
                        editorState.applyGeometryNodePreset(.makeNoiseDisplacePreset())
                    }
                    .buttonStyle(.studioPrimary)
                    .controlSize(.small)

                    Button("Scatter Instances Preset") {
                        editorState.applyGeometryNodePreset(.makeScatterPreset())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                HStack(spacing: 8) {
                    ForEach(GeometryStarter.allCases) { starter in
                        Button(starter.title) { editorState.applyGeometryStarter(starter); zoom = 0.58 }
                            .buttonStyle(.bordered).controlSize(.small).help(starter.summary)
                    }
                }
            } else {
                Text("Select a Mesh Object")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Geometry Node graphs evaluate non-destructively on the selected mesh object.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
        .padding(18)
        .background(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shaderEmptyStateOverlay: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 28))
                .foregroundStyle(.orange.opacity(0.9))
            Text(activeMaterial.map { "No Shader Node Graph on '\($0.name)'" } ?? "No Material Selected")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Choose a procedural PBR preset to build the node graph and bake live textures.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.68))
            HStack(spacing: 6) {
                shaderPresetButton("Marble", key: "marble")
                shaderPresetButton("Voronoi", key: "voronoi")
                shaderPresetButton("Wood Grain", key: "wood")
                shaderPresetButton("Brushed Metal", key: "brushedmetal")
                shaderPresetButton("Checker", key: "checker")
            }
        }
        .padding(18)
        .background(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Graph Mutation Helpers (Transactional via DocumentEditorState)

    private func updateGeometryNode(
        nodeID: NodeID,
        in graph: GeometryNodeGraph,
        objectID: ObjectID,
        mutate: (inout GeometryNode) -> Void
    ) {
        var copy = graph
        guard let idx = copy.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        mutate(&copy.nodes[idx])
        attemptedCycleError = nil
        editorState.setGeometryGraph(copy, for: objectID)
    }

    private func updateGeometryParam(
        nodeID: NodeID,
        key: String,
        value: NodeValue,
        in graph: GeometryNodeGraph,
        objectID: ObjectID
    ) {
        attemptedCycleError = nil
        editorState.setGeometryGraph(graph.setting(value, for: .init(nodeID, key: key)), for: objectID)
    }

    private func deleteGeometryNode(nodeID: NodeID, in graph: GeometryNodeGraph, objectID: ObjectID) {
        var copy = graph
        copy.nodes.removeAll { $0.id == nodeID }
        copy.links.removeAll { $0.fromNodeID == nodeID || $0.toNodeID == nodeID }
        copy.pruneInputs()
        attemptedCycleError = nil
        if pendingWire?.nodeID == nodeID { pendingWire = nil }
        editorState.setGeometryGraph(copy, for: objectID)
    }

    private func connectGeometryLink(
        from source: PendingWireSource,
        toNodeID: NodeID,
        toSocket: String,
        in graph: GeometryNodeGraph,
        objectID: ObjectID
    ) {
        var candidate = graph
        candidate.links.removeAll { $0.toNodeID == toNodeID && $0.toSocket == toSocket }
        candidate.links.append(
            NodeLink(fromNodeID: source.nodeID, fromSocket: source.socketName, toNodeID: toNodeID, toSocket: toSocket)
        )
        if case .failure(let cycleErr) = candidate.topologicalOrder() {
            attemptedCycleError = cycleErr
            editorState.reportTransientError(cycleErr.message)
            return
        }
        attemptedCycleError = nil
        editorState.setGeometryGraph(candidate, for: objectID)
    }

    private func disconnectGeometryInput(
        nodeID: NodeID,
        socketName: String,
        in graph: GeometryNodeGraph,
        objectID: ObjectID
    ) {
        var copy = graph
        let before = copy.links.count
        copy.links.removeAll { $0.toNodeID == nodeID && $0.toSocket == socketName }
        guard copy.links.count != before else { return }
        attemptedCycleError = nil
        editorState.setGeometryGraph(copy, for: objectID)
    }

    private func addGeometryNode(kind: GeometryNodeKind) {
        guard let obj = activeMeshObject else { return }
        var graph = activeGeometryGraph ?? {
            let inID = NodeID()
            let outID = NodeID()
            return GeometryNodeGraph(
                name: "\(obj.name) Nodes",
                nodes: [
                    GeometryNode(id: inID, name: "Group Input", kind: .groupInput, canvasPosition: SIMD2<Double>(40, 120)),
                    GeometryNode(id: outID, name: "Group Output", kind: .groupOutput, canvasPosition: SIMD2<Double>(560, 120))
                ],
                links: [
                    NodeLink(fromNodeID: inID, fromSocket: "Geometry", toNodeID: outID, toSocket: "Geometry")
                ]
            )
        }()

        if kind == .realizeInstances {
            do {
                try graph.insertRealization()
                editorState.setGeometryGraph(graph, for: obj.id)
            } catch { editorState.reportTransientError(error.localizedDescription) }
            return
        }
        let newPos = nextPlacementPosition(existing: graph.nodes.map(\.canvasPosition))
        let newNode = makeDefaultGeometryNode(kind: kind, position: newPos)
        graph.nodes.append(newNode)
        if kind.needsSceneGraph { graph.formatVersion = 2 }

        // Convenience auto-splice for pass-through geometry modifiers into Group Output
        let isPassThrough = (kind == .transform || kind == .setPositionNoise || kind == .subdivide
            || kind.needsSceneGraph && kind.bypassSocket == "Geometry")
        if isPassThrough,
           let outNode = graph.nodes.first(where: { $0.kind == .groupOutput }),
           let linkIdx = graph.links.firstIndex(where: { $0.toNodeID == outNode.id && $0.toSocket == "Geometry" }) {
            let upstream = graph.links[linkIdx]
            graph.links.remove(at: linkIdx)
            graph.links.append(NodeLink(fromNodeID: upstream.fromNodeID, fromSocket: upstream.fromSocket, toNodeID: newNode.id, toSocket: "Geometry"))
            graph.links.append(NodeLink(fromNodeID: newNode.id, fromSocket: "Geometry", toNodeID: outNode.id, toSocket: "Geometry"))
        }

        attemptedCycleError = nil
        editorState.setGeometryGraph(graph, for: obj.id)
    }

    private func makeDefaultGeometryNode(kind: GeometryNodeKind, position: SIMD2<Double>) -> GeometryNode {
        switch kind {
        case .realizeInstances:
            return GeometryNode(name: "Realize Instances", kind: kind, canvasPosition: position)
        case .groupInput:
            return GeometryNode(name: "Group Input", kind: kind, canvasPosition: position)
        case .groupOutput:
            return GeometryNode(name: "Group Output", kind: kind, canvasPosition: position)
        case .primitiveCube:
            return GeometryNode(name: "Cube", kind: kind, canvasPosition: position, parameters: ["size": .float(1.0)])
        case .primitiveSphere:
            return GeometryNode(name: "Sphere", kind: kind, canvasPosition: position, parameters: ["radius": .float(0.5), "segments": .int(16)])
        case .primitiveCone:
            return GeometryNode(name: "Cone", kind: kind, canvasPosition: position, parameters: ["radius": .float(0.5), "height": .float(1.4), "segments": .int(12)])
        case .primitiveCylinder:
            return GeometryNode(name: "Cylinder", kind: kind, canvasPosition: position, parameters: ["radius": .float(0.4), "height": .float(1.4), "segments": .int(12)])
        case .transform:
            return GeometryNode(name: "Transform", kind: kind, canvasPosition: position, parameters: [
                "translation": .vec3(.zero),
                "rotationDegrees": .vec3(.zero),
                "scale": .vec3(SIMD3<Double>(1, 1, 1))
            ])
        case .setPositionNoise:
            return GeometryNode(name: "Noise Displace", kind: kind, canvasPosition: position, parameters: [
                "seed": .int(42),
                "scale": .float(1.5),
                "amplitude": .float(0.25),
                "detail": .int(3)
            ])
        case .distributePointsOnFaces:
            return GeometryNode(name: "Distribute Points", kind: kind, canvasPosition: position, parameters: [
                "seed": .int(421),
                "count": .int(24)
            ])
        case .instanceOnPoints:
            return GeometryNode(name: "Instance on Points", kind: kind, canvasPosition: position, parameters: [
                "seed": .int(438),
                "minScale": .float(0.15),
                "maxScale": .float(0.35),
                "alignNormal": .bool(true)
            ])
        case .joinGeometry:
            return GeometryNode(name: "Join Geometry", kind: kind, canvasPosition: position)
        case .booleanOp:
            return GeometryNode(name: "Boolean", kind: kind, canvasPosition: position, parameters: ["operation": .string("union")])
        case .subdivide:
            return GeometryNode(name: "Subdivide", kind: kind, canvasPosition: position, parameters: ["levels": .int(1)])
        case .setMaterial:
            return GeometryNode(name: "Set Material", kind: kind, canvasPosition: position)
        case .primitiveGrid:
            return GeometryNode(name: "Grid", kind: kind, canvasPosition: position, parameters: ["width": .float(4.0), "depth": .float(4.0), "segX": .int(8), "segZ": .int(8)])
        case .primitiveTorus:
            return GeometryNode(name: "Torus", kind: kind, canvasPosition: position, parameters: ["majorRadius": .float(1.0), "minorRadius": .float(0.25)])
        case .curveSpline:
            return GeometryNode(name: "3D Helix Spline", kind: kind, canvasPosition: position, parameters: ["radius": .float(1.2), "turns": .float(2.0), "height": .float(2.2), "bevelRadius": .float(0.08)])
        case .extrudeMesh:
            return GeometryNode(name: "Extrude Mesh", kind: kind, canvasPosition: position, parameters: ["distance": .float(0.2)])
        case .mergeByDistance:
            return GeometryNode(name: "Merge by Distance", kind: kind, canvasPosition: position, parameters: ["distance": .float(0.01)])
        case .hairStrands:
            return GeometryNode(name: "Hair / Fur Strands", kind: kind, canvasPosition: position, parameters: ["count": .int(160), "length": .float(0.35), "curl": .float(0.14)])
        default: return .fresh(kind, at: position)
        }
    }

    private func updateShaderNode(
        nodeID: NodeID,
        in graph: ShaderNodeGraph,
        materialID: MaterialID,
        mutate: (inout ShaderNode) -> Void
    ) {
        var copy = graph
        guard let idx = copy.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        mutate(&copy.nodes[idx])
        attemptedCycleError = nil
        editorState.setShaderGraph(copy, for: materialID)
    }

    private func updateShaderParam(
        nodeID: NodeID,
        key: String,
        value: NodeValue,
        in graph: ShaderNodeGraph,
        materialID: MaterialID
    ) {
        updateShaderNode(nodeID: nodeID, in: graph, materialID: materialID) { node in
            node.parameters[key] = value
        }
    }

    private func deleteShaderNode(nodeID: NodeID, in graph: ShaderNodeGraph, materialID: MaterialID) {
        var copy = graph
        copy.nodes.removeAll { $0.id == nodeID }
        copy.links.removeAll { $0.fromNodeID == nodeID || $0.toNodeID == nodeID }
        attemptedCycleError = nil
        if pendingWire?.nodeID == nodeID { pendingWire = nil }
        editorState.setShaderGraph(copy, for: materialID)
    }

    private func connectShaderLink(
        from source: PendingWireSource,
        toNodeID: NodeID,
        toSocket: String,
        in graph: ShaderNodeGraph,
        materialID: MaterialID
    ) {
        var candidate = graph
        candidate.links.removeAll { $0.toNodeID == toNodeID && $0.toSocket == toSocket }
        candidate.links.append(
            NodeLink(fromNodeID: source.nodeID, fromSocket: source.socketName, toNodeID: toNodeID, toSocket: toSocket)
        )
        if case .failure(let cycleErr) = candidate.topologicalOrder() {
            attemptedCycleError = cycleErr
            editorState.reportTransientError(cycleErr.message)
            return
        }
        attemptedCycleError = nil
        editorState.setShaderGraph(candidate, for: materialID)
    }

    private func disconnectShaderInput(
        nodeID: NodeID,
        socketName: String,
        in graph: ShaderNodeGraph,
        materialID: MaterialID
    ) {
        var copy = graph
        let before = copy.links.count
        copy.links.removeAll { $0.toNodeID == nodeID && $0.toSocket == socketName }
        guard copy.links.count != before else { return }
        attemptedCycleError = nil
        editorState.setShaderGraph(copy, for: materialID)
    }

    private func addShaderNode(kind: ShaderNodeKind) {
        guard let mat = activeMaterial else { return }
        var graph = activeShaderGraph ?? ShaderNodeGraph(
            name: "\(mat.name) Shader",
            nodes: [
                ShaderNode(name: "Principled BSDF", kind: .principledOutput, canvasPosition: SIMD2<Double>(560, 120), parameters: [
                    "metallic": .float(mat.metallicFactor),
                    "roughness": .float(mat.roughnessFactor)
                ])
            ],
            links: []
        )

        let newPos = nextPlacementPosition(existing: graph.nodes.map(\.canvasPosition))
        let newNode = makeDefaultShaderNode(kind: kind, position: newPos)
        graph.nodes.append(newNode)
        attemptedCycleError = nil
        editorState.setShaderGraph(graph, for: mat.id)
    }

    private func makeDefaultShaderNode(kind: ShaderNodeKind, position: SIMD2<Double>) -> ShaderNode {
        switch kind {
        case .texCoord:
            return ShaderNode(name: "Tex Coord", kind: kind, canvasPosition: position)
        case .noiseTexture:
            return ShaderNode(name: "Noise Texture", kind: kind, canvasPosition: position, parameters: ["scale": .float(8.0), "detail": .int(4), "roughness": .float(0.5)])
        case .voronoiTexture:
            return ShaderNode(name: "Voronoi", kind: kind, canvasPosition: position, parameters: ["scale": .float(8.0), "randomness": .float(1.0)])
        case .checkerTexture:
            return ShaderNode(name: "Checker", kind: kind, canvasPosition: position, parameters: [
                "scale": .float(8.0),
                "colorA": .color(SIMD4<Double>(0.15, 0.16, 0.18, 1.0)),
                "colorB": .color(SIMD4<Double>(0.88, 0.89, 0.91, 1.0))
            ])
        case .waveTexture:
            return ShaderNode(name: "Wave Texture", kind: kind, canvasPosition: position, parameters: ["scale": .float(6.0), "distortion": .float(4.0)])
        case .colorRamp:
            return ShaderNode(name: "Color Ramp", kind: kind, canvasPosition: position, parameters: [
                "colorA": .color(SIMD4<Double>(0.14, 0.22, 0.34, 1.0)),
                "colorB": .color(SIMD4<Double>(0.90, 0.88, 0.84, 1.0))
            ])
        case .mixColor:
            return ShaderNode(name: "Mix Color", kind: kind, canvasPosition: position, parameters: [
                "fac": .float(0.5),
                "colorA": .color(SIMD4<Double>(0.2, 0.2, 0.2, 1.0)),
                "colorB": .color(SIMD4<Double>(0.85, 0.85, 0.85, 1.0))
            ])
        case .math:
            return ShaderNode(name: "Math", kind: kind, canvasPosition: position, parameters: ["operation": .string("multiply"), "value": .float(1.0)])
        case .fresnel:
            return ShaderNode(name: "Fresnel", kind: kind, canvasPosition: position, parameters: ["ior": .float(1.45)])
        case .principledOutput:
            return ShaderNode(name: "Principled BSDF", kind: kind, canvasPosition: position, parameters: ["metallic": .float(0.0), "roughness": .float(0.45)])
        }
    }

    private func nextPlacementPosition(existing: [SIMD2<Double>]) -> SIMD2<Double> {
        guard !existing.isEmpty else { return SIMD2<Double>(260, 140) }
        let avgX = existing.reduce(0.0) { $0 + $1.x } / Double(existing.count)
        let maxY = existing.map(\.y).max() ?? 120.0
        return SIMD2<Double>(max(60.0, avgX.rounded()), min(420.0, (maxY + 110.0).rounded()))
    }

    // MARK: - Live Placement Hash & Triangle Count Badge

    private func refreshGeometryEvaluationTelemetry() {
        guard editorState.nodeEditorMode == .geometry,
              let obj = activeMeshObject,
              let mData = obj.kind.meshData,
              let graph = mData.geometryGraph,
              let baseMesh = editorState.snapshot.meshes[mData.meshID] else {
            livePlacementHashHex = nil
            liveEvaluatedPointCount = 0
            liveEvaluatedTriangleCount = nil
            return
        }

        // The scene has already worked these out, on its own thread and with everything the graph reads.
        if graph.usesSceneFeatures {
            livePlacementHashHex = String(GeometryNodeEvaluator.graphContentHash(graph).prefix(8)).uppercased()
            liveEvaluatedPointCount = editorState.currentPacket?.instanceBatches
                .filter { $0.prototype.objectID == obj.id }.reduce(0) { $0 + $1.placements.count } ?? 0
            liveEvaluatedTriangleCount = nil
            return
        }

        switch GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: baseMesh, frame: max(0, editorState.currentFrame)) {
        case .success(let result):
            let hex = result.placementHashHex.isEmpty
                ? GeometryNodeEvaluator.graphContentHash(graph)
                : result.placementHashHex
            livePlacementHashHex = String(hex.prefix(8)).uppercased()
            liveEvaluatedPointCount = result.distributedPoints.count
            liveEvaluatedTriangleCount = result.mesh.faces.reduce(0) { $0 + max(0, Int($1.cornerCount) - 2) }
        case .failure:
            livePlacementHashHex = String(GeometryNodeEvaluator.graphContentHash(graph).prefix(8)).uppercased()
            liveEvaluatedPointCount = 0
            liveEvaluatedTriangleCount = nil
        }
    }

    private func evaluatedGeometryBadgeStats(
        for obj: SceneObject,
        graph: GeometryNodeGraph?
    ) -> (triangles: Int, placementHash: String) {
        var triangles = liveEvaluatedTriangleCount ?? 0
        var meshHash = ""

        if let packet = editorState.currentPacket,
           let inst = packet.instances.first(where: { $0.objectID == obj.id }),
           let evalMesh = packet.meshes[inst.contentKey] {
            triangles = evalMesh.triangleCount
            for batch in packet.instanceBatches where batch.prototype.objectID == obj.id {
                triangles += (packet.meshes[batch.prototype.contentKey]?.triangleCount ?? 0) * batch.placements.count
            }
            meshHash = evalMesh.evaluatedMeshHash
        } else if triangles == 0,
                  let meshID = obj.kind.meshData?.meshID,
                  let baseMesh = editorState.snapshot.meshes[meshID] {
            triangles = baseMesh.faces.reduce(0) { $0 + max(0, Int($1.cornerCount) - 2) }
        }

        if let liveHash = livePlacementHashHex, graph != nil {
            return (triangles: triangles, placementHash: liveHash)
        }
        if let graph {
            let hash = String(GeometryNodeEvaluator.graphContentHash(graph).prefix(8)).uppercased()
            return (triangles: triangles, placementHash: hash)
        }
        let fallbackHash = meshHash.isEmpty ? "BASE0000" : String(meshHash.prefix(8)).uppercased()
        return (triangles: triangles, placementHash: fallbackHash)
    }
}

private extension CGFloat {
    var roundedToTwoDecimals: CGFloat {
        (self * 100).rounded() / 100
    }
}

private struct NodePositionControl: View {
    let position: SIMD2<Double>
    let revision: UInt64
    let move: (SIMD2<Double>) -> Void
    @State private var open = false
    @State private var originalRevision: UInt64 = 0
    @State private var x = ""
    @State private var y = ""
    @FocusState private var editingX: Bool

    private var point: SIMD2<Double>? {
        guard let px = Double(x), let py = Double(y), abs(px) <= 1e6, abs(py) <= 1e6 else { return nil }
        return [px, py]
    }

    var body: some View {
        Text("Canvas X \(position.x), Y \(position.y)")
        Button("Move Node…") {
            x = String(position.x)
            y = String(position.y)
            originalRevision = revision
            open = true
        }
        .accessibilityIdentifier("macpoly.nodeEditor.move")
        .sheet(isPresented: $open) {
            VStack(alignment: .leading) {
                Text("Canvas position").font(.headline)
                TextField("Canvas X", text: $x).focused($editingX)
                TextField("Canvas Y", text: $y)
                if originalRevision != revision {
                    Text("The graph changed. Cancel and try again.")
                } else if point == nil {
                    Text("Enter each coordinate from −1000000 to 1000000 using a decimal point.")
                }
                HStack {
                    Button("Cancel") { open = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Move") {
                        guard let point, revision == originalRevision else { return }
                        open = false
                        if point != position { move(point) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(point == nil || revision != originalRevision)
                }
            }.padding(20).frame(width: 310).onAppear { editingX = true }
        }
    }
}
