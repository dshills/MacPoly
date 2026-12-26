import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI
import PolyStorage
import UniformTypeIdentifiers

/// The canvas where a material is built from connected cards. Every change shows on the object by itself.
struct MaterialNodeEditor: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editor: DocumentEditorState
    @AppStorage("macpoly.nodes.pictures", store: StudioSectionStore.defaults) private var pictures = true
    @State private var targetingImage = false
    @State private var isList = false
    @State private var loop: NodeGraphCycleError?
    @State private var showsMenu = false
    @State private var showsReady = false
    @State private var showsCode = false
    @State private var board = NodeBoardState()
    @State private var deleteTarget = MaterialDeleteTarget()

    init(editor: DocumentEditorState, isList: Bool = false) {
        self.editor = editor
        _isList = State(initialValue: isList)
    }

    private var session: MaterialNodeSession { editor.materialNodes }
    private var material: MaterialResource? { editor.activeShaderMaterial }
    private var graph: ShaderNodeGraph? { material.flatMap { session.graph(for: $0.id) } }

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
                .overlay {
                    if targetingImage {
                        Label("Use Image for Base Color", systemImage: "photo.badge.plus")
                            .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)
                    }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard urls.count == 1, let url = urls.first, url.isFileURL,
                          let type = UTType(filenameExtension: url.pathExtension),
                          ReferenceImageFile.types.contains(where: { type.conforms(to: $0) }),
                          graph?.program == nil else { return false }
                    dropColor(url)
                    return true
                } isTargeted: { targetingImage = $0 && graph?.program == nil }
                .environment(\.materialDeleteTarget, deleteTarget)
                .background(MaterialDeleteKey(target: deleteTarget) { removeChosen() })
        }
        .background(colors.window)
        .onChange(of: material?.id) { board.forget(); loop = nil }
        .onChange(of: graph) { _, new in
            // Undo and other tools can take away the node that a wire starts from.
            if let wire = board.wire, new?.node(wire.source.node) == nil { board.wire = nil }
            if loop != nil { loop = nil }
        }
        .onDisappear { session.finishMoving() }
    }

    @ViewBuilder private var content: some View {
        if let material, let program = material.shaderGraph?.program, session.drafts[material.id] == nil {
            MaterialProgramEditor(editor: editor, material: material, program: program).id(material.id)
        } else if let material, let graph {
            Group {
                if isList { list(graph, material) } else { canvas(graph, material) }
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

    private func dropColor(_ url: URL) {
        let target = material?.id, original = graph, selection = editor.selection.activeObjectID
        Task {
            do {
                let image = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    return try ReferenceImageFile.load(from: url)
                }.value
                guard target == material?.id, selection == editor.selection.activeObjectID,
                      graph == original, editor.isNodeEditorOpen else { return }
                let all = target.map { session.images(for: $0) } ?? editor.snapshot.images
                let baked = Set(editor.snapshot.materials.values.flatMap { $0.shaderGraph?.maps?.images ?? [] })
                let known = all.values.first { $0.sha256 == image.sha256 && !$0.isMissingOrCorrupt && !baked.contains($0.id) }
                let base = material ?? MaterialResource(name: image.name)
                var next = original ?? ShaderNodeGraph.beginning(with: base, images: all)
                try next.addColorImage(known?.id ?? image.id)
                board.fitted = nil
                session.put(next, on: target, name: image.name, label: "Drop Color Image",
                            notes: original == nil ? ShaderNodeGraph.leftOut(of: base, images: all) : [],
                            adding: known == nil ? [.addImage(image: image)] : [])
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }

    private struct PictureKey: Hashable { let id: MaterialID, recipe: ShaderNodeGraph? }
    private struct SurfaceKey: Hashable { let id: MaterialID, revision: UInt64 }

    private func use(_ starter: MaterialNodeStarter) {
        showsReady = false
        board.fitted = nil
        session.use(starter, on: material?.id)
    }

    // MARK: - Bar

    private func addFinish(_ finish: ShaderNodeGraph.EdgeFinish) {
        guard let material else { return }
        session.edit(material.id, label: "Add Edge Tint") { $0.addEdgeFinish(finish) }
        board.fitted = nil
    }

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
            if hasNodes {
                Menu {
                    Button("Pearl") { addFinish(.init(tint: [0.8, 0.91, 1, 1])) }
                    Button("Amber") { addFinish(.init(tint: [1, 0.44, 0.085, 1], ior: 1.62)) }
                    Button("Peacock") { addFinish(.init(tint: [0.04, 0.78, 0.66, 1], ior: 1.8)) }
                    let sources = editor.snapshot.materials.values.filter { $0.shaderGraph?.edgeFinish != nil }
                    if !sources.isEmpty {
                        Section("Reuse from Material") {
                            ForEach(sources.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { item in
                                Button(item.name) {
                                    if let finish = item.shaderGraph?.edgeFinish { addFinish(finish) }
                                }
                            }
                        }
                    }
                } label: { Label("Edge Tint", systemImage: "circle.righthalf.filled") }
                .disabled(graph?.edgeFinish != nil)
                .help("Add an editable Fresnel and color mix. Orbit the model to see the edge change.")
                .accessibilityIdentifier("macpoly.nodeEditor.edgeFinish")
            }
            if hasNodes, let material {
                colorGroupMenu(material)
            }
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

    private func colorGroupMenu(_ material: MaterialResource) -> some View {
        let group = graph?.colorGroup
        let others = editor.snapshot.materials.values.filter {
            $0.id != material.id && $0.shaderGraph?.maps != nil
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let peers = others.filter { group != nil && $0.shaderGraph?.colorGroup == group }
        let sources = others.filter { item in !peers.contains(where: { $0.id == item.id }) }
        return Menu {
            if group != nil {
                Section("Shared Colors") {
                    ForEach(peers) { peer in
                        Button(peer.name) { editor.activeNodeShaderMaterialID = peer.id }
                    }
                    Button("Make Color Local") { session.unlinkColor(material.id) }
                }
            }
            Section("Link Color from") {
                if sources.isEmpty { Text("Add another live material first") }
                ForEach(sources) { source in
                    Button(source.name) {
                        session.linkColor(from: source.id, to: material.id)
                        board.fitted = nil
                    }
                }
            }
        } label: {
            Label(group == nil ? "Link Color" : "Linked · \(peers.count + 1)", systemImage: "link")
        }
        .disabled(session.hasUnfinished)
        .help("Share Color nodes across materials. Each surface keeps its own finish.")
        .accessibilityIdentifier("macpoly.nodeEditor.linkColor")
    }

    private func moreMenu(_ hasNodes: Bool) -> some View {
        Menu {
            Menu("Reuse Color Nodes") {
                ForEach(editor.snapshot.materials.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { source in
                    if source.id != material?.id, let group = source.shaderGraph, group.program == nil,
                       group.links.contains(where: { $0.toSocket == "BaseColor" }) {
                        Button(source.name) {
                            guard var target = graph, let material else { return }
                            do {
                                try target.reuseColorNodes(from: group)
                                target.tidy(pictures: pictures)
                                session.apply(target, to: material.id, label: "Reuse Color Nodes")
                                board.fitted = nil
                            } catch { editor.reportTransientError(error.localizedDescription) }
                        }
                    }
                }
            }
            .disabled(!hasNodes)
            Button("Tidy Up", systemImage: "rectangle.3.group") {
                guard let material else { return }
                session.edit(material.id) { $0.tidy(pictures: pictures) }
                board.fitted = nil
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

    private func canvas(_ graph: ShaderNodeGraph, _ material: MaterialResource) -> some View {
        let cards = graph.nodes.map { Card(node: $0, graph: graph, pictures: pictures) }
        let known = Dictionary(cards.map { ($0.node.id, $0) }) { a, _ in a }
        return NodeBoard(board: board, name: "macpoly.nodeEditor", graph: graph.id, cards: cards.map(\.onBoard), wires: wires(graph),
                         anchor: graph.nodes.first { $0.kind == .principledOutput }?.id, loop: Set(loop?.cycleNodeIDs ?? []),
                         takeKeyboard: { deleteTarget.takeKeyboard() }) { item in
            if let card = known[item.id] { view(card, graph, material, listed: false) }
        } menu: { drop in
            MaterialNodeMenu(accepts: { drop.source.output ? !$0.inputs.isEmpty : !$0.outputs.isEmpty }) { add($0, at: drop) }
        } notices: {
            MaterialNodeNotices(editor: editor, id: material.id).frame(maxWidth: 380).fixedSize(horizontal: false, vertical: true).background(noticeBacking(material.id))
        } status: {
            MaterialSurfaceControls(editor: editor, id: material.id, graph: graph)
        }
    }

    private func wires(_ graph: ShaderNodeGraph) -> [NodeBoardWire] {
        graph.links.compactMap { link in
            guard let a = graph.node(link.fromNodeID)?.kind, let b = graph.node(link.toNodeID)?.kind else { return nil }
            let from = a.outputs.first { $0.name == link.fromSocket }?.type ?? .float
            return NodeBoardWire(link: link, colors: [from.wire, (b.inputs.first { $0.name == link.toSocket }?.type ?? from).wire])
        }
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

        var onBoard: NodeBoardCard { layout.card(node.id, at: node.canvasPosition) }
    }

    // MARK: - Cards

    private func view(_ card: Card, _ graph: ShaderNodeGraph, _ material: MaterialResource, listed: Bool) -> some View {
        let id = material.id, node = card.node
        let image = node.texture.flatMap { session.images(for: id)[$0.imageID] }
        return MaterialNodeCard(
            node: node, layout: card.layout, linkedInputs: card.inputs, linkedOutputs: card.outputs, picture: session.pictures[id]?[node.id], isDrawingPicture: session.isDrawing(id),
            showsPicture: pictures, image: image,
            projectImages: node.kind == .imageTexture ? pickable(graph) : [],
            isChosen: board.chosen == node.id && !listed, isInLoop: loop?.cycleNodeIDs.contains(node.id) == true, source: board.wire?.source, isListed: listed,
            actions: .init(
                set: { key, value, phase in session.edit(id, label: "Change \(node.name)", phase: phase) { graph in change(&graph, node.id) { $0.store(value, for: key) } } },
                change: { label, phase, body in session.edit(id, label: label, phase: phase) { change(&$0, node.id, body) } },
                press: { press($0) }, pull: { pull($0, $1, ended: $2) },
                move: { drag, ended in move(card, drag, ended: ended, on: id) },
                choose: { deleteTarget.takeKeyboard(); board.chosen = node.id },
                openImage: { session.openImage(for: node.id, of: id) },
                useImage: { image in session.edit(id, label: "Choose Image") { change(&$0, node.id) { $0.texture = TextureBinding(imageID: image) } } },
                duplicate: {
                    let spot = graph.freeSpot(near: CGPoint(x: node.canvasPosition.x + 30, y: node.canvasPosition.y + card.layout.size.height + 24), for: card.layout.size, pictures: pictures)
                    session.edit(id, label: "Duplicate Node") { board.chosen = $0.duplicate(node.id, at: spot) }
                },
                disconnect: { session.edit(id, label: "Disconnect Node") { $0.links.removeAll { $0.fromNodeID == node.id || $0.toNodeID == node.id } } },
                remove: { remove(node, from: id) }))
    }

    private func remove(_ node: ShaderNode, from id: MaterialID) {
        if board.wire?.source.node == node.id { board.wire = nil }
        if board.chosen == node.id { board.chosen = nil }
        session.edit(id, label: "Remove \(node.name)") { $0.remove(node.id) }
    }

    private func removeChosen() -> Bool {
        guard let material, let graph, graph.program == nil, let chosen = board.chosen, let node = graph.node(chosen) else { return false }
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

    private func move(_ card: Card, _ drag: DragGesture.Value, ended: Bool, on id: MaterialID) {
        if board.dragged == nil { deleteTarget.takeKeyboard() }
        guard let place = board.move(card.onBoard, by: drag.translation, ended: ended) else { return }
        session.edit(id, label: "Move Node") { change(&$0, card.node.id) { $0.canvasPosition = place } }
        board.finishMove()
    }

    // MARK: - Wires

    private func start(_ id: NodeSocketID) -> NodeBoardState.Wire? {
        guard let node = graph?.node(id.node), let socket = (id.output ? node.kind.outputs : node.kind.inputs).first(where: { $0.name == id.socket }) else { return nil }
        return .init(source: id, color: socket.type.wire, name: "\(node.name) · \(socket.label)")
    }

    private func press(_ id: NodeSocketID) {
        loop = nil
        guard let graph else { return }
        perform(board.press(id, links: graph.links, start: start))
    }

    private func pull(_ id: NodeSocketID, _ drag: DragGesture.Value, ended: Bool) {
        guard let graph else { return }
        if board.wire?.isDragged != true { loop = nil }
        let cards = ended ? graph.nodes.map { Card(node: $0, graph: graph, pictures: pictures).onBoard } : []
        perform(board.pull(id, to: drag.location, ended: ended, cards: cards, links: graph.links, start: start) { source, node in
            guard let from = graph.node(source.node)?.kind, let to = graph.node(node)?.kind, let type = type(of: source, in: graph) else { return nil }
            return (source.output ? to.mainInput(for: type, from: from) : to.mainOutput(for: type))?.name
        })
    }

    private func type(of id: NodeSocketID, in graph: ShaderNodeGraph) -> NodeSocketType? {
        let kind = graph.node(id.node)?.kind
        return (id.output ? kind?.outputs : kind?.inputs)?.first { $0.name == id.socket }?.type
    }

    private func perform(_ request: NodeBoardState.Request?) {
        guard let material, let graph else { return }
        switch request {
        case .connect(let a, let b, let removing):
            var next = graph
            if let removing { next.links.removeAll { $0.id == removing.id } }
            do {
                try next.connect(a.output ? a : b, to: a.output ? b : a)
                session.apply(next, to: material.id, label: "Connect Nodes")
            } catch let error as NodeGraphCycleError { loop = error } catch { editor.reportTransientError(error.localizedDescription) }
        case .disconnect(let link): session.edit(material.id, label: "Disconnect") { $0.links.removeAll { $0.id == link.id } }
        case nil: break
        }
    }

    private func add(_ kind: ShaderNodeKind, at target: NodeBoardState.Drop? = nil) {
        showsMenu = false
        board.drop = nil
        board.wire = nil
        guard let material, let graph else { return }
        if kind == .principledOutput, let surface = graph.nodes.first(where: { $0.kind == .principledOutput }) {
            board.chosen = surface.id
            editor.statusBannerMessage = "A material has one Surface node. It is chosen now."
            return
        }
        var node = kind.fresh()
        let size = MaterialNodeLayout(node, linked: [], picture: pictures).size
        node.canvasPosition = graph.freeSpot(near: board.wish(for: size, at: target), for: size, pictures: pictures)
        var next = graph
        next.nodes.append(node)
        if let target, let from = graph.node(target.source.node)?.kind, let type = type(of: target.source, in: graph) {
            let socket = target.source.output ? kind.mainInput(for: type, from: from) : kind.mainOutput(for: type)
            if let socket {
                let end = NodeSocketID(node: node.id, socket: socket.name, output: !target.source.output)
                do { try next.connect(target.source.output ? target.source : end, to: target.source.output ? end : target.source) }
                catch let error as NodeGraphCycleError { loop = error } catch {}
            }
        } else { next.connectObviously(node.id) }
        board.chosen = node.id
        session.apply(next, to: material.id, label: "Add \(kind.title)")
        board.reveal(CGRect(x: node.canvasPosition.x, y: node.canvasPosition.y, width: size.width, height: size.height))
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
        let current = nodes.first { $0.id == board.chosen } ?? nodes.first
        return HStack(spacing: 0) {
            List(nodes, id: \.id, selection: Binding(get: { current?.id }, set: { board.chosen = $0 })) { node in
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
                            if board.wire != nil { NodeWireHint(board: board) }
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
