import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI

/// The canvas where a material is built from connected cards. Every change shows on the object by itself.
struct MaterialNodeEditor: View {
    static let space = "materialNodeCanvas"
    static let zooms: ClosedRange<CGFloat> = 0.15...1.6

    private struct Wire {
        var source: MaterialSocketID
        var type: NodeSocketType
        var name: String
        /// The loose end while it is dragged, or the pointer after a click.
        var end: CGPoint?
        /// A wire that was pulled off this input.
        var taken: NodeLink?
        var isDragged = false
    }

    private struct DropPoint: Identifiable {
        let id = UUID()
        let point: CGPoint
        let source: MaterialSocketID
        let type: NodeSocketType
    }

    @Environment(\.studioColors) private var colors
    @Bindable var editor: DocumentEditorState
    @AppStorage("macpoly.nodes.pictures", store: StudioSectionStore.defaults) private var pictures = true
    @State private var isList = false
    @State private var pan = CGSize(width: 24, height: 18)
    @State private var panDrag = CGSize.zero
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat?
    @State private var canvas = CGSize.zero
    @State private var chosen: NodeID?
    @State private var dragged: (id: NodeID, by: CGSize)?
    @State private var wire: Wire?
    @State private var drop: DropPoint?
    @State private var loop: NodeGraphCycleError?
    @State private var showsMenu = false
    @State private var showsReady = false
    @State private var showsCode = false
    /// The cards are brought into view when another set of them appears.
    @State private var fitted: NodeGraphID?
    @State private var deleteTarget = MaterialDeleteTarget()

    init(editor: DocumentEditorState, isList: Bool = false) {
        self.editor = editor
        _isList = State(initialValue: isList)
    }

    private var session: MaterialNodeSession { editor.materialNodes }
    private var material: MaterialResource? { editor.activeShaderMaterial }
    private var graph: ShaderNodeGraph? { material.flatMap { session.graph(for: $0.id) } }
    private var offset: CGSize { CGSize(width: pan.width + panDrag.width, height: pan.height + panDrag.height) }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                bar
                ScrollView(.horizontal, showsIndicators: false) { bar }
            }
            .background(colors.window)
            Divider()
            if let loop {
                loopNotice(loop)
                Divider()
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                .environment(\.materialDeleteTarget, deleteTarget)
                .background(MaterialDeleteKey(target: deleteTarget) { removeChosen() })
        }
        .background(colors.window)
        .onChange(of: material?.id) { (wire, loop, drop, chosen) = (nil, nil, nil, nil) }
        .onChange(of: graph) { _, new in
            // Undo and other tools can take away the node that a wire starts from.
            if let wire, new?.node(wire.source.node) == nil { self.wire = nil }
            if loop != nil { loop = nil }
        }
        .onDisappear { session.finishMoving() }
    }

    @ViewBuilder private var content: some View {
        if let material, let program = material.shaderGraph?.program, session.drafts[material.id] == nil {
            MaterialProgramEditor(editor: editor, material: material, program: program).id(material.id)
        } else if let material, let graph {
            Group {
                if isList { list(graph, material) } else { board(graph, material) }
            }
            .task(id: PictureKey(id: material.id, recipe: pictures ? graph.recipe : nil)) { if pictures { session.drawPictures(of: graph, for: material.id) } }
            .task(id: SurfaceKey(id: material.id, revision: editor.snapshot.revision)) { await session.checkSurface(of: material.id) }
        } else {
            MaterialNodesEmptyState(material: material) { use($0) } begin: {
                if let material { session.begin(on: material) } else {
                    session.put(.beginning(with: MaterialResource(name: "Material")), on: nil, name: "Material", label: "Add Material")
                }
            }
        }
    }

    private struct PictureKey: Hashable { let id: MaterialID, recipe: ShaderNodeGraph? }
    private struct SurfaceKey: Hashable { let id: MaterialID, revision: UInt64 }

    private func use(_ starter: MaterialNodeStarter) {
        showsReady = false
        fitted = nil
        session.use(starter, on: material?.id)
    }

    // MARK: - Bar

    private var bar: some View {
        let hasNodes = graph != nil && graph?.program == nil
        return HStack(spacing: 8) {
            NodeEditorModePicker(editor: editor)
            StudioHairlineDivider()
            materialMenu
            Button("Add Node", systemImage: "plus") { showsMenu = true }
                .buttonStyle(.studioPrimary)
                .disabled(!hasNodes)
                .help(hasNodes ? "Browse or search every node" : "Pick a ready material or a blank surface first")
                .popover(isPresented: $showsMenu, arrowEdge: .bottom) { MaterialNodeMenu { add($0) } }
                .accessibilityIdentifier("macpoly.nodeEditor.addShaderNode")
            Button("Ready Materials", systemImage: "square.grid.2x2") { showsReady = true }
                .help("Finished materials made of nodes that you can change")
                .popover(isPresented: $showsReady, arrowEdge: .bottom) { MaterialStarterMenu { use($0) } }
                .accessibilityIdentifier("macpoly.nodeEditor.ready")
            if graph?.program != nil {
                Button("Make Images", systemImage: "wand.and.stars") { editor.bakeShaderGraphToActiveMaterial(resolution: 256) }
                    .help("Turns this surface into images that other apps can read")
                    .accessibilityIdentifier("macpoly.nodeEditor.bakeAndApplyButton")
            }
            Spacer(minLength: 12)
            Toggle("Pictures", systemImage: "photo", isOn: $pictures).toggleStyle(.button).foregroundStyle(pictures && hasNodes ? colors.accent : .primary).disabled(!hasNodes)
                .help("Show on every card what it makes").accessibilityIdentifier("macpoly.nodeEditor.pictures")
            Toggle("List", systemImage: "list.bullet", isOn: $isList).toggleStyle(.button).foregroundStyle(isList && hasNodes ? colors.accent : .primary).disabled(!hasNodes)
                .keyboardShortcut("l", modifiers: [.command, .option])
                .help("Browse all nodes and their connections from the keyboard")
                .accessibilityLabel("Node List").accessibilityIdentifier("macpoly.nodeEditor.listToggle")
            moreMenu(hasNodes)
            Button("Close Node Editor", systemImage: "xmark") { editor.isNodeEditorOpen = false }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Close Node Editor")
                .accessibilityIdentifier("macpoly.nodeEditor.closeButton")
        }
        .controlSize(.small).font(.system(size: 12))
        .padding(.horizontal, 12).frame(height: 40)
    }

    private var materialMenu: some View {
        let all = editor.snapshot.materials.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Menu {
            if all.isEmpty { Text("No Materials") }
            ForEach(all) { item in
                Toggle(item.name, isOn: Binding(get: { item.id == material?.id }, set: { _ in
                    session.finishMoving()
                    editor.activeNodeShaderMaterialID = item.id
                }))
            }
        } label: { Label(material?.name ?? "No Material", systemImage: "circle.lefthalf.filled") }
            .fixedSize().help("The material that these nodes make")
            .accessibilityLabel("Material").accessibilityValue(material?.name ?? "None")
            .accessibilityIdentifier("macpoly.nodeEditor.materialPicker")
    }

    private func moreMenu(_ hasNodes: Bool) -> some View {
        Menu {
            Button("Tidy Up", systemImage: "rectangle.3.group") {
                guard let material else { return }
                session.edit(material.id) { $0.tidy(pictures: pictures) }
                fitted = nil
            }
            .disabled(!hasNodes || isList)
            Button("View Metal Code…", systemImage: "chevron.left.forwardslash.chevron.right") { showsCode = true }
                .disabled(!hasNodes).accessibilityIdentifier("macpoly.nodeEditor.viewMSLButton")
            Menu("Glass, Skin and Other Physical Surfaces") {
                ForEach(MaterialPreset.allCases, id: \.self) { preset in
                    Button(preset == .rayPortal ? "Ray Portal" : preset.rawValue.capitalized) {
                        guard var material else { return }
                        session.discard(material.id)
                        material.shaderGraph = preset.graph()
                        material.alphaMode = preset.alphaMode
                        _ = editor.commit(.updateMaterial(material: material))
                    }
                }
            }
            .disabled(material == nil).accessibilityIdentifier("macpoly.nodeEditor.surface")
            Divider()
            Button("Remove Nodes, Keep the Look", systemImage: "trash") { if let material { session.removeNodes(from: material.id) } }
                .disabled(graph == nil).accessibilityIdentifier("macpoly.nodeEditor.removeNodes")
        } label: { Label("More", systemImage: "ellipsis.circle") }
            .fixedSize().help("Tidy up, Metal code and removing the nodes")
            .accessibilityIdentifier("macpoly.nodeEditor.more")
            .popover(isPresented: $showsCode, arrowEdge: .bottom) { MaterialNodeCode(graph: graph, editor: editor) }
    }

    private func loopNotice(_ loop: NodeGraphCycleError) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 1) {
                Text("That connection would go in a circle").font(.system(size: 12, weight: .semibold))
                Text(loop.message).font(.system(size: 11.5)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Button("OK") { self.loop = nil }.controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 7).background(Color.red.opacity(0.14))
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.nodeEditor.cycleBanner")
    }

    // MARK: - Canvas

    private func board(_ graph: ShaderNodeGraph, _ material: MaterialResource) -> some View {
        let cards = graph.nodes.map { Card(node: $0, graph: graph, pictures: pictures) }
        let seen = CGRect(origin: .zero, size: canvas).insetBy(dx: -260, dy: -260)
        // An overlay, because cards taller than the canvas would otherwise push it out of its place.
        return Color.clear.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                grid
                    .contentShape(Rectangle())
                    .onTapGesture { deleteTarget.takeKeyboard(); (wire, chosen) = (nil, nil) }
                    .gesture(DragGesture(minimumDistance: 2).onChanged { panDrag = $0.translation }.onEnded {
                        pan.width += $0.translation.width
                        pan.height += $0.translation.height
                        panDrag = .zero
                    })
                wires(graph, cards)
                ForEach(cards, id: \.node.id) { card in
                    let origin = place(card)
                    if canvas == .zero || dragged?.id == card.node.id || seen.intersects(CGRect(origin: origin, size: CGSize(width: card.layout.size.width * zoom, height: card.layout.size.height * zoom))) {
                        view(card, graph, material, listed: false)
                            .scaleEffect(zoom, anchor: .topLeading)
                            .offset(x: origin.x, y: origin.y)
                            .zIndex(card.node.id == dragged?.id ? 2 : card.node.id == chosen ? 1 : 0)
                    }
                }
                // Always there, because a popover opens from a view that is already on screen.
                Color.clear.frame(width: 1, height: 1)
                    .popover(item: Binding(get: { drop }, set: { drop = $0; if $0 == nil { wire = nil } }), arrowEdge: .trailing) { target in
                        MaterialNodeMenu(accepts: { target.source.output ? !$0.inputs.isEmpty : !$0.outputs.isEmpty }) { add($0, at: target) }
                    }
                    .offset(x: drop?.point.x ?? 0, y: drop?.point.y ?? 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(name: Self.space)
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                if pinch == nil { pinch = zoom }
                setZoom((pinch ?? 1) * value.magnification, around: value.startLocation)
            }
            .onEnded { _ in pinch = nil })
        .background(MaterialCanvasScroll { delta in
            pan.width += delta.width
            pan.height += delta.height
        } zoom: { factor, point in setZoom(zoom * factor, around: point) })
        .onContinuousHover(coordinateSpace: .named(Self.space)) { phase in
            if case .active(let point) = phase, wire?.isDragged == false, drop == nil { wire?.end = point }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            canvas = size
            fitOnce(graph)
        }
        .onChange(of: graph.id) { fitOnce(graph) }
        .onChange(of: fitted) { fitOnce(graph) }
        .overlay(alignment: .topLeading) { MaterialNodeNotices(editor: editor, id: material.id).frame(maxWidth: 380).fixedSize(horizontal: false, vertical: true).background(noticeBacking(material.id)).padding(12) }
        .overlay(alignment: .bottomLeading) { if wire != nil, drop == nil { wireHint.padding(12) } else {
            MaterialSurfaceControls(editor: editor, id: material.id, graph: graph)
                .padding(.horizontal, 12).frame(height: 34).studioGlassCapsule().padding(12)
        } }
        .overlay(alignment: .bottomTrailing) { zoomControls(graph).padding(12) }
    }

    @ViewBuilder private func noticeBacking(_ id: MaterialID) -> some View {
        if session.drafts[id]?.problem != nil || session.surfaces[id].map({ $0 != .flat && $0 != .current }) == true {
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(colors.sidebar).shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        }
    }

    private struct Card {
        let node: ShaderNode
        let layout: MaterialNodeLayout
        let inputs: Set<String>
        let outputs: Set<String>

        init(node: ShaderNode, graph: ShaderNodeGraph, pictures: Bool) {
            self.node = node
            inputs = graph.linkedInputs(of: node.id)
            outputs = graph.linkedOutputs(of: node.id)
            layout = MaterialNodeLayout(node, linked: inputs, picture: pictures)
        }
    }

    /// The top left of a card on screen.
    private func place(_ card: Card) -> CGPoint {
        let moved = dragged?.id == card.node.id ? dragged?.by ?? .zero : .zero
        return CGPoint(x: card.node.canvasPosition.x * zoom + offset.width + moved.width, y: card.node.canvasPosition.y * zoom + offset.height + moved.height)
    }

    private func onScreen(_ card: Card, _ socket: String, output: Bool) -> CGPoint {
        let origin = place(card), point = card.layout.point(of: socket, output: output)
        return CGPoint(x: origin.x + point.x * zoom, y: origin.y + point.y * zoom)
    }

    private var grid: some View {
        let light = colors.isLight
        return ZStack {
            colors.field
            Canvas { context, size in
                var step = 24 * zoom
                while step < 15 { step *= 2 }
                var dots = Path()
                var y = offset.height.truncatingRemainder(dividingBy: step)
                while y < size.height {
                    var x = offset.width.truncatingRemainder(dividingBy: step)
                    while x < size.width {
                        dots.addEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
                        x += step
                    }
                    y += step
                }
                context.fill(dots, with: .color(.primary.opacity(light ? 0.16 : 0.13)))
            }
        }
        .accessibilityHidden(true)
    }

    private func wires(_ graph: ShaderNodeGraph, _ cards: [Card]) -> some View {
        let known = Dictionary(cards.map { ($0.node.id, $0) }) { a, _ in a }, inLoop = Set(loop?.cycleNodeIDs ?? [])
        return Canvas { context, _ in
            for link in graph.links where link.id != wire?.taken?.id {
                guard let a = known[link.fromNodeID], let b = known[link.toNodeID] else { continue }
                let from = a.layout.outputs.first { $0.name == link.fromSocket }?.type ?? .float
                let to = b.node.kind.inputs.first { $0.name == link.toSocket }?.type ?? from
                let isLoop = inLoop.contains(link.fromNodeID) && inLoop.contains(link.toNodeID)
                draw(&context, from: onScreen(a, link.fromSocket, output: true), to: onScreen(b, link.toSocket, output: false),
                     colors: isLoop ? [.red, .red] : [from.wire, to.wire], strong: chosen == link.fromNodeID || chosen == link.toNodeID)
            }
            if let wire, let end = wire.end, let card = known[wire.source.node] {
                let start = onScreen(card, wire.source.socket, output: wire.source.output)
                draw(&context, from: wire.source.output ? start : end, to: wire.source.output ? end : start, colors: [wire.type.wire, wire.type.wire], strong: true)
                context.fill(Path(ellipseIn: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)), with: .color(wire.type.wire))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, from a: CGPoint, to b: CGPoint, colors: [Color], strong: Bool) {
        let reach = max(36 * zoom, min(160 * zoom, abs(b.x - a.x) * 0.5))
        let path = Path { path in
            path.move(to: a)
            path.addCurve(to: b, control1: CGPoint(x: a.x + reach, y: a.y), control2: CGPoint(x: b.x - reach, y: b.y))
        }
        context.stroke(path, with: .color(self.colors.field.opacity(0.9)), style: StrokeStyle(lineWidth: max(4, 6 * zoom), lineCap: .round))
        context.stroke(path, with: .linearGradient(Gradient(colors: colors), startPoint: a, endPoint: b),
                       style: StrokeStyle(lineWidth: max(1.6, (strong ? 3.2 : 2.3) * zoom), lineCap: .round))
    }

    private var wireHint: some View {
        HStack(spacing: 8) {
            Circle().fill(wire?.type.wire ?? .gray).frame(width: 9, height: 9)
            Text("Connecting \(wire?.name ?? "")").fontWeight(.semibold)
            Text(wire?.isDragged == true ? "Drop it on a card, or on empty space to add a node" : "Click where it should go")
                .foregroundStyle(.secondary)
            Button("Cancel") { wire = nil }.controlSize(.small).keyboardShortcut(.cancelAction).accessibilityLabel("Cancel connection")
        }
        .font(.system(size: 11.5)).padding(.horizontal, 12).frame(height: 34).studioGlassCapsule()
    }

    private func zoomControls(_ graph: ShaderNodeGraph) -> some View {
        HStack(spacing: 2) {
            StudioDockIconButton(systemImage: "minus", label: "Zoom Out", size: 24) { setZoom(zoom / 1.2, around: middle) }
            Text("\(Int((zoom * 100).rounded()))%").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 38)
            StudioDockIconButton(systemImage: "plus", label: "Zoom In", size: 24) { setZoom(zoom * 1.2, around: middle) }
            StudioDockIconButton(systemImage: "arrow.up.left.and.down.right.magnifyingglass", label: "Show All Nodes", size: 24) { fit(graph) }
                .accessibilityIdentifier("macpoly.nodeEditor.resetView")
        }
        .padding(.horizontal, 6).frame(height: 34).studioGlassCapsule()
    }

    private var middle: CGPoint { CGPoint(x: canvas.width / 2, y: canvas.height / 2) }

    private func setZoom(_ value: CGFloat, around point: CGPoint) {
        let next = min(Self.zooms.upperBound, max(Self.zooms.lowerBound, value))
        pan.width = point.x - (point.x - pan.width) * next / zoom
        pan.height = point.y - (point.y - pan.height) * next / zoom
        zoom = next
    }

    private func fitOnce(_ graph: ShaderNodeGraph) {
        guard fitted != graph.id, canvas.width > 0 else { return }
        fitted = graph.id
        fit(graph, smallest: 0.6)
    }

    /// Shows every card, clear of the controls along the bottom. Cards stay readable when the editor opens by itself,
    /// even if some of a large graph is then out of sight.
    private func fit(_ graph: ShaderNodeGraph, smallest: CGFloat = zooms.lowerBound) {
        guard let all = graph.nodes.map({ graph.frame(of: $0, pictures: pictures) }).reduce(nil, { (sum: CGRect?, next) in sum?.union(next) ?? next }) else { return }
        let room = CGSize(width: max(80, canvas.width - 56), height: max(80, canvas.height - 82))
        zoom = min(1, max(smallest, min(room.width / all.width, room.height / all.height)))
        // Too many cards to show at once: keep the surface in sight, on the right.
        let left = all.width * zoom > room.width ? canvas.width - 28 - all.maxX * zoom : (canvas.width - all.width * zoom) / 2 - all.minX * zoom
        let surface = graph.nodes.first { $0.kind == .principledOutput }.map { graph.frame(of: $0, pictures: pictures) } ?? all
        let centered = 16 + room.height / 2 - surface.midY * zoom
        let top = all.height * zoom > room.height ? min(16 - all.minY * zoom, max(16 + room.height - all.maxY * zoom, centered)) : 16 + (room.height - all.height * zoom) / 2 - all.minY * zoom
        (pan, panDrag) = (CGSize(width: left, height: top), .zero)
    }

    // MARK: - Cards

    private func view(_ card: Card, _ graph: ShaderNodeGraph, _ material: MaterialResource, listed: Bool) -> some View {
        let id = material.id, node = card.node
        let image = node.texture.flatMap { session.images(for: id)[$0.imageID] }
        return MaterialNodeCard(
            node: node, layout: card.layout, linkedInputs: card.inputs, linkedOutputs: card.outputs, picture: session.pictures[id]?[node.id], isDrawingPicture: session.isDrawing(id),
            showsPicture: pictures, image: image,
            projectImages: node.kind == .imageTexture ? pickable(graph) : [],
            isChosen: chosen == node.id && !listed, isInLoop: loop?.cycleNodeIDs.contains(node.id) == true, source: wire?.source, isListed: listed,
            actions: .init(
                set: { key, value, phase in session.edit(id, label: "Change \(node.name)", phase: phase) { graph in change(&graph, node.id) { $0.store(value, for: key) } } },
                change: { label, phase, body in session.edit(id, label: label, phase: phase) { change(&$0, node.id, body) } },
                press: { press($0) }, pull: { pull($0, $1, ended: $2) },
                move: { drag, ended in move(node, drag, ended: ended, on: id) },
                choose: { deleteTarget.takeKeyboard(); chosen = node.id },
                openImage: { session.openImage(for: node.id, of: id) },
                useImage: { image in session.edit(id, label: "Choose Image") { change(&$0, node.id) { $0.texture = TextureBinding(imageID: image) } } },
                duplicate: {
                    let spot = graph.freeSpot(near: CGPoint(x: node.canvasPosition.x + 30, y: node.canvasPosition.y + card.layout.size.height + 24), for: card.layout.size, pictures: pictures)
                    session.edit(id, label: "Duplicate Node") { chosen = $0.duplicate(node.id, at: spot) }
                },
                disconnect: { session.edit(id, label: "Disconnect Node") { $0.links.removeAll { $0.fromNodeID == node.id || $0.toNodeID == node.id } } },
                remove: { remove(node, from: id) }))
    }

    private func remove(_ node: ShaderNode, from id: MaterialID) {
        if wire?.source.node == node.id { wire = nil }
        if chosen == node.id { chosen = nil }
        session.edit(id, label: "Remove \(node.name)") { $0.remove(node.id) }
    }

    private func removeChosen() -> Bool {
        guard let material, let graph, graph.program == nil, let chosen, let node = graph.node(chosen) else { return false }
        if node.kind == .principledOutput {
            editor.statusBannerMessage = "The Surface node stays, because it is the material. Remove Nodes is in the More menu."
        } else { remove(node, from: material.id) }
        return true
    }

    /// Images that were made by nodes are results, not something to start from.
    private func pickable(_ graph: ShaderNodeGraph) -> [PolyCore.ImageResource] {
        let made = Set(editor.snapshot.materials.values.flatMap { $0.shaderGraph?.maps?.images ?? [] })
        return editor.snapshot.images.values.filter { !made.contains($0.id) && !$0.isMissingOrCorrupt }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func change(_ graph: inout ShaderNodeGraph, _ id: NodeID, _ body: (inout ShaderNode) -> Void) {
        if let i = graph.nodes.firstIndex(where: { $0.id == id }) { body(&graph.nodes[i]) }
    }

    private func move(_ node: ShaderNode, _ drag: DragGesture.Value, ended: Bool, on id: MaterialID) {
        if dragged == nil { deleteTarget.takeKeyboard() }
        chosen = node.id
        guard ended else { return dragged = (node.id, drag.translation) }
        let by = SIMD2(Double(drag.translation.width / zoom), Double(drag.translation.height / zoom))
        // The stored position first, so the card does not jump back for a moment.
        session.edit(id, label: "Move Node") { change(&$0, node.id) { $0.canvasPosition = ($0.canvasPosition + by).rounded(.toNearestOrAwayFromZero) } }
        dragged = nil
    }

    // MARK: - Wires

    private func start(_ id: MaterialSocketID) -> Wire? {
        guard let node = graph?.node(id.node), let socket = (id.output ? node.kind.outputs : node.kind.inputs).first(where: { $0.name == id.socket }) else { return nil }
        return Wire(source: id, type: socket.type, name: "\(node.name) · \(socket.label)")
    }

    private func press(_ id: MaterialSocketID) {
        loop = nil
        guard let material else { return }
        if let wire {
            self.wire = nil
            if wire.source.output != id.output, wire.source.node != id.node { return connect(wire.source, id) }
            if wire.source == id { return }
        }
        if !id.output, graph?.linkedInputs(of: id.node).contains(id.socket) == true {
            session.edit(material.id, label: "Disconnect") { $0.disconnect(id) }
        } else { wire = start(id) }
    }

    private func pull(_ id: MaterialSocketID, _ drag: DragGesture.Value, ended: Bool) {
        guard let graph, let material else { return }
        if wire?.isDragged != true {
            loop = nil
            // A connected input gives its wire back.
            let taken = id.output ? nil : graph.links.first { $0.toNodeID == id.node && $0.toSocket == id.socket }
            wire = start(taken.map { .init(node: $0.fromNodeID, socket: $0.fromSocket, output: true) } ?? id)
            wire?.taken = taken
            wire?.isDragged = true
        }
        wire?.end = drag.location
        guard ended, let wire else { return }
        if let target = target(at: drag.location, for: wire, in: graph) {
            self.wire = nil
            if let taken = wire.taken {
                guard target != MaterialSocketID(node: taken.toNodeID, socket: taken.toSocket, output: false) else { return }
                var next = graph
                next.links.removeAll { $0.id == taken.id }
                attempt(next, wire.source, target, on: material.id)
            } else { connect(wire.source, target) }
        } else if let taken = wire.taken {
            self.wire = nil
            session.edit(material.id, label: "Disconnect") { $0.links.removeAll { $0.id == taken.id } }
        } else {
            self.wire?.isDragged = false
            drop = DropPoint(point: drag.location, source: wire.source, type: wire.type)
        }
    }

    /// The socket under the pointer, or the most useful one of the card under it.
    private func target(at point: CGPoint, for wire: Wire, in graph: ShaderNodeGraph) -> MaterialSocketID? {
        let cards = graph.nodes.filter { $0.id != wire.source.node }.map { Card(node: $0, graph: graph, pictures: pictures) }
        var best: (id: MaterialSocketID, distance: CGFloat)?
        for card in cards {
            for socket in wire.source.output ? card.layout.inputs : card.layout.outputs {
                let spot = onScreen(card, socket.name, output: !wire.source.output), distance = hypot(spot.x - point.x, spot.y - point.y)
                if distance < max(12, 14 * zoom), distance < best?.distance ?? .infinity {
                    best = (.init(node: card.node.id, socket: socket.name, output: !wire.source.output), distance)
                }
            }
        }
        if let best { return best.id }
        guard let card = cards.last(where: { CGRect(origin: place($0), size: CGSize(width: $0.layout.size.width * zoom, height: $0.layout.size.height * zoom)).contains(point) }),
              let kind = graph.node(wire.source.node)?.kind else { return nil }
        if wire.source.output {
            // Dropped on a row means that row.
            let y = (point.y - place(card).y) / zoom
            for row in card.layout.rows where y >= row.y && y < row.y + row.height {
                if case .input(let socket, _) = row.content { return .init(node: card.node.id, socket: socket.name, output: false) }
            }
        }
        let socket = wire.source.output ? card.node.kind.mainInput(for: wire.type, from: kind) : card.node.kind.mainOutput(for: wire.type)
        return socket.map { .init(node: card.node.id, socket: $0.name, output: !wire.source.output) }
    }

    private func connect(_ a: MaterialSocketID, _ b: MaterialSocketID) {
        guard let graph, let material else { return }
        attempt(graph, a, b, on: material.id)
    }

    private func attempt(_ graph: ShaderNodeGraph, _ a: MaterialSocketID, _ b: MaterialSocketID, on id: MaterialID) {
        var next = graph
        do {
            try next.connect(a.output ? a : b, to: a.output ? b : a)
            session.apply(next, to: id, label: "Connect Nodes")
        } catch let error as NodeGraphCycleError { loop = error } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func add(_ kind: ShaderNodeKind, at target: DropPoint? = nil) {
        showsMenu = false
        drop = nil
        wire = nil
        guard let material, let graph else { return }
        if kind == .principledOutput, let surface = graph.nodes.first(where: { $0.kind == .principledOutput }) {
            chosen = surface.id
            editor.statusBannerMessage = "A material has one Surface node. It is chosen now."
            return
        }
        var node = kind.fresh()
        let size = MaterialNodeLayout(node, linked: [], picture: pictures).size
        func canvasPoint(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - offset.width) / zoom, y: (point.y - offset.height) / zoom) }
        let wish: CGPoint
        if let target {
            let point = canvasPoint(target.point)
            wish = CGPoint(x: target.source.output ? point.x : point.x - size.width, y: point.y - 40)
        } else {
            let center = canvasPoint(middle)
            wish = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        }
        node.canvasPosition = graph.freeSpot(near: wish, for: size, pictures: pictures)
        var next = graph
        next.nodes.append(node)
        if let target, let from = graph.node(target.source.node)?.kind {
            let socket = target.source.output ? kind.mainInput(for: target.type, from: from) : kind.mainOutput(for: target.type)
            if let socket {
                let end = MaterialSocketID(node: node.id, socket: socket.name, output: !target.source.output)
                do { try next.connect(target.source.output ? target.source : end, to: target.source.output ? end : target.source) }
                catch let error as NodeGraphCycleError { loop = error } catch {}
            }
        } else { next.connectObviously(node.id) }
        chosen = node.id
        session.apply(next, to: material.id, label: "Add \(kind.title)")
        reveal(CGRect(x: node.canvasPosition.x, y: node.canvasPosition.y, width: size.width, height: size.height))
    }

    /// Slides the canvas just far enough to show a card.
    private func reveal(_ card: CGRect) {
        guard canvas.width > 0 else { return }
        let box = CGRect(x: card.minX * zoom + offset.width, y: card.minY * zoom + offset.height, width: card.width * zoom, height: card.height * zoom)
        if box.maxX > canvas.width - 16 { pan.width -= box.maxX - canvas.width + 16 }
        if box.minX + min(0, pan.width - offset.width) < 16 { pan.width += 16 - box.minX }
        if box.maxY > canvas.height - 56 { pan.height -= min(box.maxY - canvas.height + 56, max(0, box.minY - 16)) }
        if box.minY < 16 { pan.height += 16 - box.minY }
    }

    // MARK: - List

    /// The same cards one at a time, for the keyboard and VoiceOver.
    private func list(_ graph: ShaderNodeGraph, _ material: MaterialResource) -> some View {
        let nodes = graph.nodes
        func title(_ id: NodeID) -> String { nodes.firstIndex { $0.id == id }.map { "\($0 + 1). \(nodes[$0].name)" } ?? "Missing node" }
        func label(_ node: NodeID, _ socket: String, output: Bool) -> String {
            let kind = graph.node(node)?.kind
            return (output ? kind?.outputs : kind?.inputs)?.first { $0.name == socket }?.label ?? socket
        }
        let current = nodes.first { $0.id == chosen } ?? nodes.first
        return HStack(spacing: 0) {
            List(nodes, id: \.id, selection: Binding(get: { current?.id }, set: { chosen = $0 })) { node in
                Label(title(node.id), systemImage: node.kind.symbol).tag(node.id)
            }
            .scrollContentBackground(.hidden)
            .frame(width: 210).accessibilityLabel("Graph nodes").accessibilityIdentifier("macpoly.nodeEditor.list")
            Divider()
            if let current {
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 24) {
                        view(Card(node: current, graph: graph, pictures: pictures), graph, material, listed: true)
                        VStack(alignment: .leading, spacing: 8) {
                            MaterialSurfaceControls(editor: editor, id: material.id, graph: graph)
                            MaterialNodeNotices(editor: editor, id: material.id)
                            StudioCaption("Connections").padding(.top, 4)
                            let links = graph.links.filter { $0.fromNodeID == current.id || $0.toNodeID == current.id }
                            if links.isEmpty { StudioHint("Nothing is connected yet.") }
                            ForEach(links) { link in
                                Text("\(title(link.fromNodeID)), \(label(link.fromNodeID, link.fromSocket, output: true)) to \(title(link.toNodeID)), \(label(link.toNodeID, link.toSocket, output: false))")
                            }
                            StudioHint("Press an output, choose another node in the list, then press the input it should go to. Pressing a connected input takes its wire away.")
                            NodePositionControl(position: current.canvasPosition, revision: editor.snapshot.revision) { point in
                                session.edit(material.id, label: "Move Node") { change(&$0, current.id) { $0.canvasPosition = point } }
                            }
                            if wire != nil { wireHint }
                        }
                        .font(.system(size: 12)).frame(width: 520, alignment: .leading)
                    }
                    .padding(20)
                }
                .id(current.id)
            }
        }
        .background(colors.field)
    }
}

extension ShaderNode {
    /// Stores a setting and forgets older names of it, which would otherwise speak up again.
    mutating func store(_ value: NodeValue, for key: String) {
        parameters[key] = value
        for old in kind.settings.first(where: { $0.key == key })?.olderKeys ?? [] { parameters[old] = nil }
    }
}

struct NodeEditorModePicker: View {
    @Bindable var editor: DocumentEditorState
    var body: some View {
        Picker("Node Graph Mode", selection: $editor.nodeEditorMode) {
            ForEach(NodeEditorMode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden().frame(width: 230).controlSize(.small)
        .accessibilityIdentifier("macpoly.nodeEditor.modePicker")
    }
}

/// The nodes as readable Metal source, for people who write shaders.
private struct MaterialNodeCode: View {
    let graph: ShaderNodeGraph?
    let editor: DocumentEditorState

    var body: some View {
        let result = graph.map { ShaderGraphCompiler.compileToMSL(graph: $0) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Metal Code").font(.system(size: 14, weight: .semibold))
                Spacer()
                if case .success(let code)? = result {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                        editor.statusBannerMessage = "Copied the Metal code."
                    }.controlSize(.small)
                }
            }
            switch result {
            case .success(let code)?:
                ScrollView([.vertical, .horizontal]) {
                    Text(code).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous)).frame(height: 320)
            case .failure(let error)?: StudioHint(error.localizedDescription)
            case nil: StudioHint("This material has no nodes.")
            }
        }
        .padding(14).frame(width: 560)
    }
}

/// Two fingers move the canvas; with Command they zoom. SwiftUI has no scroll event for a plain view.
private struct MaterialCanvasScroll: NSViewRepresentable {
    let scroll: @MainActor (CGSize) -> Void
    let zoom: @MainActor (CGFloat, CGPoint) -> Void

    final class Catcher: NSView {
        var scroll: (@MainActor (CGSize) -> Void)?
        var zoom: (@MainActor (CGFloat, CGPoint) -> Void)?
        private var monitor: Any?
        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }

        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil else { return false }
            let point = convert(event.locationInWindow, from: nil)
            guard visibleRect.contains(point) else { return false }
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            if event.modifierFlags.contains(.command) { zoom?(exp(event.scrollingDeltaY * step * 0.006), point) } else {
                scroll?(CGSize(width: event.scrollingDeltaX * step, height: event.scrollingDeltaY * step))
            }
            return true
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { (view.scroll, view.zoom) = (scroll, zoom) }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }
}
