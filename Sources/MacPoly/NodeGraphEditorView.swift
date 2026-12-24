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

    private var currentCycleError: NodeGraphCycleError? {
        if let attempted = attemptedCycleError {
            return attempted
        }
        switch editorState.nodeEditorMode {
        case .geometry:
            if let graph = activeGeometryGraph, case .failure(let err) = graph.topologicalOrder() {
                return err
            }
        case .shader: break
        }
        return nil
    }

    public var body: some View {
        Group {
            if editorState.nodeEditorMode == .shader { MaterialNodeEditor(editor: editorState) } else { geometryEditor }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.nodeEditor.root")
    }

    private var geometryEditor: some View {
        VStack(spacing: 0) {
            topActionBar
            Divider()

            if let cycleError = currentCycleError {
                cycleValidationBanner(cycleError)
                Divider()
            }

            ZStack(alignment: .bottomLeading) {
                if useNodeList {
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
        .onChange(of: editorState.snapshot.revision) { _, _ in
            // Undo and external edits can remove a pending source socket.
            pendingWire = nil
            refreshGeometryEvaluationTelemetry()
        }
    }

    // MARK: - Top Preset & Action Bar

    private var topActionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Mode Switcher: Geometry Nodes vs Shader Nodes
                NodeEditorModePicker(editor: editorState)

                Divider().frame(height: 16)

                Toggle("Node List", isOn: $useNodeList)
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .keyboardShortcut("l", modifiers: [.command, .option])
                    .accessibilityIdentifier("macpoly.nodeEditor.listToggle")
                    .help("Browse all nodes and their connections without panning")

                geometryModeToolbarItems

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
        case .shader: EmptyView()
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

            case .shader: EmptyView()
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

            case .shader: break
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

struct NodePositionControl: View {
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
