import AppKit
import PolyCore
import PolyMetal
import PolyStorage
import SwiftUI
import UniformTypeIdentifiers

extension DocumentEditorState: CompositeHost {
    var compositeGraph: CompositeGraph? { committedSnapshot.compositeGraph }

    var compositeShot: CompositeShot? {
        guard isMetalAvailable, !requiresRepair else { return nil }
        let scene = snapshot, settings = scene.renderSettings, clip = settings.activeClipID.flatMap { scene.clips[$0] }
        func camera(_ id: ObjectID) -> Bool { scene.belongsToSelectedScene(id) && scene.objects[id]?.kind.cameraData != nil }
        let tick = clip?.tick(atFrame: currentFrame) ?? TimeClock.frameToTicks(frame: currentFrame, fps: 24)
        return CompositeShot(snapshot: inViewLight(scene), clip: clip?.id, tick: tick,
                             camera: scene.shotCamera(clipID: clip?.id, tick: tick).flatMap { camera($0) ? $0 : nil } ?? scene.objectOrder.first(where: camera),
                             width: settings.width, height: settings.height, engine: renderEngine, tracing: pathTracerSettings, samples: settings.samplesPerPixel, isTransparent: settings.transparentBackground)
    }

    func store(_ graph: CompositeGraph?) -> Bool { commit(.setCompositeGraph(graph)) }

    /// Everything that a new picture depends on. Edits of the graph itself change the revision too, and are told apart by the session.
    fileprivate struct ShotKey: Equatable {
        let revision, generation: UInt64
        let scene: UUID?
        let frame: Int
        let engine: RenderEngineKind
        let tracing: PathTracerSettings
        /// The light of the view can change without the project.
        let light: String?
    }

    fileprivate var shotKey: ShotKey {
        ShotKey(revision: snapshot.revision, generation: snapshot.generation, scene: hasTransientRenderChanges ? currentPacket?.sceneIdentity : nil, frame: currentFrame,
                engine: renderEngine, tracing: pathTracerSettings, light: viewLightInUse)
    }
}

extension CompositeSession {
    /// Asks for a picture or an EXR file and lets a source read it. Pictures become part of the project, EXR files stay where they are.
    /// - Parameter everywhere: For every card with the same source.
    func openPicture(on id: NodeID, everywhere: Bool = false, editor: DocumentEditorState) {
        let panel = NSOpenPanel()
        panel.title = "Choose an Image or EXR File"
        panel.prompt = "Use File"
        panel.allowedContentTypes = ReferenceImageFile.types + [UTType(filenameExtension: "exr")].compactMap { $0 }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if url.pathExtension.lowercased() == "exr" {
                switch await Task.detached(priority: .userInitiated, operation: { Swift.Result { try CompositeFile.load(from: url) } }).value {
                case .failure(let error): editor.reportTransientError(error.localizedDescription)
                case .success(let file): use(file, on: id, everywhere: everywhere)
                }
                return
            }
            let result = await Task.detached(priority: .userInitiated) { Swift.Result { try ReferenceImageFile.load(from: url) } }.value
            switch result {
            case .failure(let error): editor.reportTransientError(error.localizedDescription)
            case .success(let image): use(image, on: id, everywhere: everywhere, editor: editor)
            }
        }
    }

    /// The new picture and its use are one step to undo. The same picture is stored once.
    func use(_ image: PolyCore.ImageResource, on id: NodeID, everywhere: Bool = false, editor: DocumentEditorState) {
        guard editor.personMayEdit() else { return }
        finish()
        let known = editor.snapshot.images.values.first { $0.sha256 == image.sha256 && !$0.isMissingOrCorrupt }
        guard var next = graph else { return }
        do {
            let source = CompositeSource.picture(known?.id ?? image.id)
            if case .input(let read)? = next.node(id)?.operation, everywhere || next.binding(of: read.source) == nil {
                // Every card that waits for this file gets it.
                guard !next.inputs.contains(where: { $0.source == read.source && ($0.pass != "Combined" || $0.socket != .color) }) else {
                    throw CompositeError("Other cards read more than colors from ‘\(read.source)’. Choose an EXR file that has those parts, or a render.")
                }
                next.sources = (next.sources ?? [:]).merging([read.source: source]) { $1 }
                try next.validateStructure()
            } else { try next.use(source, named: image.name, on: id) }
            _ = editor.commit(.batch(commands: (known == nil ? [.addImage(image: image)] : []) + [.setCompositeGraph(next)], label: "Choose Image"))
            refresh()
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

extension CompositeSession {
    /// Asks where to put the picture that is shown now.
    func savePicture(editor: DocumentEditorState) {
        let panel = NSSavePanel()
        panel.title = "Save Shown Picture"
        panel.message = "PNG looks as on the screen. EXR keeps the full range of light."
        panel.allowedContentTypes = [.png] + [UTType(filenameExtension: "exr")].compactMap { $0 }
        panel.showsContentTypes = true
        panel.nameFieldStringValue = shownTitle
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await save(to: url)
                editor.statusBannerMessage = "Saved \(url.lastPathComponent)."
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }

    var shownTitle: String { peek?.title ?? shown.flatMap { graph?.title(of: $0) } ?? "Finished Picture" }

    func importGraph(editor: DocumentEditorState) {
        let panel = NSOpenPanel()
        panel.title = "Import a Compositing Graph"
        panel.message = "It takes the place of the present cards. Undo brings them back."
        panel.prompt = "Import"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try load(graph: Data(contentsOf: url, options: .mappedIfSafe)) } catch { editor.reportTransientError(error.localizedDescription) }
    }

    func exportGraph(editor: DocumentEditorState) {
        guard let graph else { return }
        let panel = NSSavePanel()
        panel.title = "Export the Compositing Graph"
        panel.message = "Holds the cards and their settings, without pictures or renders."
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Compositing.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try graph.encoded().write(to: url, options: .atomic) } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

/// The compositing canvas: the finished picture above, the cards that make it below.
struct CompositeEditor: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editor: DocumentEditorState
    let close: () -> Void
    @AppStorage("macpoly.compositing.pictures", store: StudioSectionStore.defaults) private var pictures = true
    @State private var isList = false
    @State private var board: NodeBoardState
    @State private var showsMenu = false
    @State private var showsLooks = false
    @State private var share: CGFloat = 0.5
    @State private var held: CGFloat?
    @State private var deleteTarget = MaterialDeleteTarget()

    init(editor: DocumentEditorState, isList: Bool = false, board: NodeBoardState = NodeBoardState(), close: @escaping () -> Void) {
        self.editor = editor
        self.close = close
        _isList = State(initialValue: isList)
        _board = State(initialValue: board)
    }

    private var session: CompositeSession { editor.compositing }
    private var graph: CompositeGraph? { session.graph }
    private var chosenObjects: [ObjectID] { editor.snapshot.objectOrder.filter { editor.selection.selectedObjectIDs.contains($0) && editor.snapshot.objects[$0]?.kind.meshData != nil } }

    var body: some View {
        GeometryReader { room in
            let whole = room.size.height - 9, lower = min(whole - 140, max(200, whole * share))
            VStack(spacing: 0) {
                CompositeResult(editor: editor).frame(height: max(100, whole - lower))
                handle(whole)
                VStack(spacing: 0) {
                    ViewThatFits(in: .horizontal) {
                        bar
                        ScrollView(.horizontal, showsIndicators: false) { bar }
                    }
                    .background(colors.window)
                    Divider()
                    content.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                        .environment(\.materialDeleteTarget, deleteTarget)
                        .background(MaterialDeleteKey(target: deleteTarget) { removeChosen() })
                }
                .frame(height: max(100, lower))
            }
        }
        .background(colors.window)
        .onAppear { session.open(); session.drawLooks(objects: chosenObjects) }
        .onDisappear { session.close() }
        .onChange(of: editor.shotKey) { session.refresh() }
        .onChange(of: graph?.nodes.map(\.id)) {
            // Undo and other tools can take away the card that a wire starts from.
            if let wire = board.wire, wire.source.node != CompositeGraph.outputCard, graph?.node(wire.source.node) == nil { board.wire = nil }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.compositing.editor")
    }

    private func handle(_ whole: CGFloat) -> some View {
        ZStack {
            Color.clear
            Capsule().fill(Color.secondary.opacity(0.55)).frame(width: 38, height: 3)
        }
        .frame(height: 9).frame(maxWidth: .infinity).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { drag in
                if held == nil { held = share }
                share = min(0.8, max(0.2, (held ?? share) - drag.translation.height / max(1, whole)))
            }
            .onEnded { _ in held = nil })
        .help("Drag to give the picture or the cards more room").accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        if let graph {
            if isList { list(graph) } else { canvas(graph) }
        } else {
            CompositeEmptyState(session: session) { use($0) } begin: { board.fitted = nil; session.begin() }
        }
    }

    // MARK: - Bar

    private var bar: some View {
        let hasCards = graph != nil
        return HStack(spacing: 8) {
            Button("Add Step", systemImage: "plus") { showsMenu = true }
                .buttonStyle(.studioPrimary).disabled(!hasCards)
                .help(hasCards ? "Browse or search everything that can be done to the picture" : "Pick a look or the plain picture first")
                .popover(isPresented: $showsMenu, arrowEdge: .bottom) { CompositeAddMenu(canvas: canvasSize) { add($0) } }
                .accessibilityIdentifier("macpoly.compositing.addStep")
            Button("Looks", systemImage: "square.grid.2x2") { session.drawLooks(objects: chosenObjects); showsLooks = true }
                .help("Finished looks, shown on your own shot").disabled(!hasCards)
                .popover(isPresented: $showsLooks, arrowEdge: .bottom) { CompositeLookMenu(session: session) { use($0) } }
                .accessibilityIdentifier("macpoly.compositing.looks")
            StudioHairlineDivider()
            CompositeSwitch(session: session)
            Spacer(minLength: 12)
            Toggle("Pictures", systemImage: "photo", isOn: $pictures).toggleStyle(.button).foregroundStyle(pictures && hasCards ? colors.accent : .primary).disabled(!hasCards)
                .help("Show on every card what it makes").accessibilityIdentifier("macpoly.compositing.pictures")
            Toggle("List", systemImage: "list.bullet", isOn: $isList).toggleStyle(.button).foregroundStyle(isList && hasCards ? colors.accent : .primary).disabled(!hasCards)
                .help("Browse all cards and their connections from the keyboard").accessibilityLabel("Card List").accessibilityIdentifier("macpoly.compositing.list")
            Menu {
                Button("Tidy Up", systemImage: "rectangle.3.group") {
                    session.outputPlace = nil
                    session.edit { $0.tidy(pictures: pictures) }
                    board.fitted = nil
                }
                .disabled(isList || !hasCards)
                Divider()
                Menu("Start From", systemImage: "square.stack.3d.up") {
                    ForEach(CompositeStart.allCases) { start in
                        Button { board.forget(); board.fitted = nil; session.start(start) } label: { Text(start.title); Text(start.help) }
                            .accessibilityIdentifier("macpoly.compositing.start.\(start.rawValue)")
                    }
                }
                Button("Import Graph…", systemImage: "square.and.arrow.down") { board.forget(); board.fitted = nil; session.importGraph(editor: editor) }
                    .accessibilityIdentifier("macpoly.compositing.import")
                Button("Export Graph…", systemImage: "square.and.arrow.up") { session.exportGraph(editor: editor) }.disabled(!hasCards)
                    .accessibilityIdentifier("macpoly.compositing.export")
                Divider()
                Button("Remove Compositing", systemImage: "trash") { board.forget(); session.remove() }.disabled(!hasCards).accessibilityIdentifier("macpoly.compositing.remove")
            } label: { Label("More", systemImage: "ellipsis.circle") }
                .fixedSize().accessibilityIdentifier("macpoly.compositing.more")
            Button("Close Compositing", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Close Compositing").accessibilityIdentifier("macpoly.compositing.close")
        }
        .controlSize(.small).font(.system(size: 12))
        .padding(.horizontal, 12).frame(height: 40)
    }

    private var canvasSize: CompositeCanvas { graph?.canvas ?? editor.compositeShot?.canvas ?? CompositeCanvas(width: 1920, height: 1080) }

    private func use(_ look: CompositeLook) {
        showsLooks = false
        board.forget()
        board.fitted = nil
        let objects = chosenObjects
        session.use(look, objects: objects)
        // Without a choice the look keeps every color, so the next click in the picture makes one.
        if look == .objectInColor, objects.isEmpty {
            session.picking = graph?.nodes.first { if case .effect(let effect) = $0.operation { effect.kind == .objectMask } else { false } }?.id
        }
    }

    // MARK: - Canvas

    private struct Card {
        let node: CompositeNode?
        let layout: CompositeCardLayout
        let onBoard: NodeBoardCard
    }

    private func cards(_ graph: CompositeGraph) -> [Card] {
        let places = graph.places(pictures: pictures, output: session.outputPlace)
        let end = CompositeCardLayout(outputs: graph.outputs.map(\.name), picture: pictures)
        return graph.nodes.map { node in
            let layout = graph.cardLayout(node, pictures: pictures)
            return Card(node: node, layout: layout, onBoard: layout.card(node.id, at: places[node.id] ?? .zero))
        } + [Card(node: nil, layout: end, onBoard: end.card(CompositeGraph.outputCard, at: places[CompositeGraph.outputCard] ?? .zero))]
    }

    private func canvas(_ graph: CompositeGraph) -> some View {
        let cards = cards(graph), known = Dictionary(cards.map { ($0.onBoard.id, $0) }) { a, _ in a }
        let wires = graph.wires().map { link -> NodeBoardWire in
            let from = graph.node(link.fromNodeID)?.operation.socket ?? .color
            let to = graph.node(link.toNodeID)?.operation.ports.first { $0.name == link.toSocket }?.socket ?? .color
            return NodeBoardWire(link: link, colors: [from.wire, to.wire])
        }
        return NodeBoard(board: board, name: CompositeNodeCard.prefix, graph: graph.nodes.first?.id, cards: cards.map(\.onBoard), wires: wires,
                         anchor: CompositeGraph.outputCard, takeKeyboard: { deleteTarget.takeKeyboard() }) { item in
            if let card = known[item.id] { view(card, graph, listed: false) }
        } menu: { drop in
            CompositeAddMenu(canvas: graph.canvas, accepts: { fits($0, drop.source, graph) }) { add($0, at: drop) }
        } notices: {
            EmptyView()
        } status: {
            HStack(spacing: 8) {
                if session.readsFiles {
                    Image(systemName: "doc.badge.clock").foregroundStyle(colors.accent)
                    Text("EXR files stay chosen until the project closes. Renders do not read them, so save the shown picture instead.")
                } else if graph.isActive == true {
                    Image(systemName: "hand.draw").foregroundStyle(.secondary)
                    Text("Drag from dot to dot to connect. Click Show on a card to see its result.").foregroundStyle(.secondary)
                } else {
                    Image(systemName: "info.circle.fill").foregroundStyle(colors.accent)
                    Text("Renders do not use these cards yet.")
                    Button("Use in Renders") { session.setActive(true) }.controlSize(.small).accessibilityIdentifier("macpoly.compositing.activate")
                }
            }
            .font(.system(size: 11.5))
        }
    }

    private func fits(_ operation: CompositeOperation, _ source: NodeSocketID, _ graph: CompositeGraph) -> Bool {
        if source.output { return graph.node(source.node).map { from in operation.ports.contains { from.operation.socket.connects(to: $0.socket) } } ?? false }
        let wanted = graph.node(source.node)?.operation.ports.first { $0.name == source.socket }?.socket ?? .color
        return operation.socket.connects(to: wanted)
    }

    private func view(_ card: Card, _ graph: CompositeGraph, listed: Bool) -> some View {
        let id = card.onBoard.id, end = graph.outputs[0].node
        return CompositeNodeCard(
            id: id, place: card.onBoard.position, node: card.node, title: graph.title(of: id), layout: card.layout, linkedInputs: graph.linkedInputs(of: id), isUsed: graph.isUsed(id),
            picture: session.pictures[card.node == nil ? end : id], showsPicture: pictures, isShown: session.shown == (card.node == nil ? nil : id),
            isMuted: graph.muted?.contains(id) == true, isChosen: board.chosen == id && !listed, source: board.wire?.source, isListed: listed, editor: editor, graph: graph,
            actions: .init(
                set: { key, value, phase in session.edit(phase) { try $0.change(id) { try $0.set(key, value) } } },
                change: { phase, body in
                    session.edit(phase) { try $0.change(id) { operation in
                        guard case .effect(var effect) = operation else { return }
                        body(&effect)
                        operation = .effect(effect)
                    } }
                },
                press: { press($0) }, pull: { pull($0, $1, ended: $2) },
                move: { drag, ended in move(card, drag, ended: ended) },
                choose: { deleteTarget.takeKeyboard(); board.chosen = id },
                show: { session.show(session.shown == id ? nil : id) },
                mute: { session.edit { try $0.setMuted($0.muted?.contains(id) != true, [id]) } },
                duplicate: { duplicate(id) },
                disconnect: { session.edit { $0.disconnectAll(id) } },
                remove: { remove(id) }))
            .equatable()
    }

    private func remove(_ id: NodeID) {
        guard session.edit(.done, { try $0.remove([id]) }) else { return }
        if board.wire?.source.node == id { board.wire = nil }
        if board.chosen == id { board.chosen = nil }
    }

    private func removeChosen() -> Bool {
        guard let chosen = board.chosen, let graph else { return false }
        if chosen == CompositeGraph.outputCard { editor.statusBannerMessage = "The finished picture stays. Remove Compositing is in the More menu." }
        else if graph.node(chosen) != nil { remove(chosen) } else { return false }
        return true
    }

    private func duplicate(_ id: NodeID) {
        session.edit { graph in
            graph.layout = graph.places(pictures: pictures).filter { $0.key != CompositeGraph.outputCard }
            guard let copy = try graph.duplicate([id])[id], let node = graph.node(copy), let place = graph.layout?[id] else { return }
            let frames = graph.nodes.compactMap { other in other.id == copy ? nil : graph.layout?[other.id].map { CGRect(origin: CGPoint(x: $0.x, y: $0.y), size: graph.cardLayout(other, pictures: pictures).size) } }
            let size = graph.cardLayout(node, pictures: pictures).size
            graph.layout?[copy] = NodeBoardPlacement.freeSpot(near: CGPoint(x: place.x + 30, y: place.y + size.height + 24), for: size, among: frames)
            board.chosen = copy
        }
    }

    private func move(_ card: Card, _ drag: DragGesture.Value, ended: Bool) {
        if board.dragged == nil {
            guard card.node == nil || editor.personMayEdit() else { return }
            deleteTarget.takeKeyboard()
        }
        guard let place = board.move(card.onBoard, by: drag.translation, ended: ended) else { return }
        if card.node == nil { session.outputPlace = place } else {
            session.edit { graph in
                graph.layout = graph.places(pictures: pictures).filter { $0.key != CompositeGraph.outputCard }.merging([card.onBoard.id: place]) { $1 }
            }
        }
        board.finishMove()
    }

    // MARK: - Wires

    private func start(_ id: NodeSocketID) -> NodeBoardState.Wire? {
        guard let graph, editor.personMayEdit() else { return nil }
        let node = graph.node(id.node), port = node?.operation.info.ports.first { $0.name == id.socket }
        let color = id.output ? node?.operation.socket.wire : (port?.socket ?? .color).wire
        return .init(source: id, color: color ?? .gray, name: graph.title(of: id.node) + (port.map { " · \($0.label)" } ?? ""))
    }

    private func press(_ id: NodeSocketID) {
        guard let graph else { return }
        // The finished picture never lets go of its wire, so a click on it starts a new one.
        perform(board.press(id, links: graph.links, start: start))
    }

    private func pull(_ id: NodeSocketID, _ drag: DragGesture.Value, ended: Bool) {
        guard let graph else { return }
        perform(board.pull(id, to: drag.location, ended: ended, cards: ended ? cards(graph).map(\.onBoard) : [], links: graph.wires(), start: start) { source, target in
            source.output ? graph.mainPort(from: source.node, on: target) : graph.node(target).map { _ in CompositeCardLayout.resultName }
        })
    }

    private func perform(_ request: NodeBoardState.Request?) {
        switch request {
        case .connect(let a, let b, let removing): session.edit { try $0.join(a, b, removing: removing) }
        case .disconnect(let link): session.edit { try $0.cut(link) }
        case nil: break
        }
    }

    private func add(_ operation: CompositeOperation, at drop: NodeBoardState.Drop? = nil) {
        showsMenu = false
        board.drop = nil
        board.wire = nil
        guard graph != nil else { return }
        let size = CompositeCardLayout(CompositeNode(operation), linked: [], picture: pictures).size, wish = board.wish(for: size, at: drop)
        session.edit { graph in
            board.chosen = try graph.insert(operation, near: wish, after: board.chosen, wire: drop?.source, pictures: pictures)
        }
        guard let graph, let chosen = board.chosen, let card = cards(graph).first(where: { $0.onBoard.id == chosen }) else { return }
        if case .effect(let effect) = operation, effect.kind == .objectMask || effect.kind == .materialMask { session.picking = chosen }
        board.reveal(card.onBoard.frame)
    }

    // MARK: - List

    /// The same cards one at a time, for the keyboard and VoiceOver.
    private func list(_ graph: CompositeGraph) -> some View {
        let cards = cards(graph), current = cards.first { $0.onBoard.id == board.chosen } ?? cards[0], id = current.onBoard.id
        func title(_ id: NodeID) -> String { cards.firstIndex { $0.onBoard.id == id }.map { "\($0 + 1). \(graph.title(of: id))" } ?? "Missing" }
        return HStack(spacing: 0) {
            List(cards, id: \.onBoard.id, selection: Binding(get: { id }, set: { board.chosen = $0 })) { card in
                Label(title(card.onBoard.id), systemImage: card.node?.operation.symbol ?? "photo.artframe").tag(card.onBoard.id)
            }
            .scrollContentBackground(.hidden).frame(width: 220).accessibilityLabel("Cards").accessibilityIdentifier("macpoly.compositing.cards")
            Divider()
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 24) {
                    view(current, graph, listed: true)
                    VStack(alignment: .leading, spacing: 8) {
                        StudioCaption("Connections")
                        let links = graph.wires().filter { $0.fromNodeID == id || $0.toNodeID == id }
                        if links.isEmpty { StudioHint("Nothing is connected yet.") }
                        ForEach(links) { link in
                            let label = graph.node(link.toNodeID)?.operation.info.ports.first { $0.name == link.toSocket }?.label ?? "Picture"
                            Text("\(title(link.fromNodeID)) to \(title(link.toNodeID)), \(label)")
                        }
                        StudioHint("Press an output, choose another card in the list, then press the input it should go to. Pressing a connected input takes its wire away.")
                        if board.wire != nil { NodeWireHint(board: board) }
                    }
                    .font(.system(size: 12)).frame(width: 460, alignment: .leading)
                }
                .padding(20)
            }
            .id(id)
        }
        .background(colors.field)
    }
}

/// Says whether renders use the cards, and changes it.
struct CompositeSwitch: View {
    let session: CompositeSession

    var body: some View {
        Toggle("Use in Renders", isOn: Binding(get: { session.graph?.isActive == true }, set: { session.setActive($0) }))
            .toggleStyle(.switch).controlSize(.mini).disabled(session.graph == nil)
            .help("Pictures and movies go through these cards. Turn it off to render the plain shot.")
            .accessibilityIdentifier("macpoly.compositing.useInRenders")
    }
}

/// What the canvas shows before there are cards.
struct CompositeEmptyState: View {
    let session: CompositeSession
    let choose: (CompositeLook) -> Void
    let begin: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Give Your Render a Finished Look").font(.system(size: 17, weight: .semibold))
                        Text("Pick one, shown here on your own shot, and change anything you like. Or begin with the plain picture and add steps.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button("Start with the Plain Picture", systemImage: "plus", action: begin).controlSize(.large)
                        .accessibilityIdentifier("macpoly.compositing.startPlain")
                }
                CompositeLookGrid(session: session, minimum: 190, choose: choose)
            }
            .frame(maxWidth: 1100).padding(20).frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.compositing.empty")
    }
}

/// The large picture: the finished one, or the result of the card that was chosen.
struct CompositeResult: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    @State private var isBefore = false
    private var session: CompositeSession { editor.compositing }

    var body: some View {
        ZStack {
            Color(white: 0.055)
            if let made = session.picture {
                GeometryReader { room in
                    let size = fitted(made.canvas, in: room.size)
                    Image(decorative: made.image, scale: 1).resizable().interpolation(.high)
                        // A picture can end between two pixels, where a pattern of the same size would shine through.
                        .background(CheckerPattern(square: 8).padding(1))
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { point in
                            guard session.picking != nil else { return }
                            Task { await session.pick(at: [point.x / size.width, point.y / size.height]) }
                        }
                        .onContinuousHover { phase in
                            if session.picking != nil, case .active = phase { NSCursor.crosshair.set() } else { NSCursor.arrow.set() }
                        }
                        .position(x: room.size.width / 2, y: room.size.height / 2)
                }
                .padding(8)
            } else if session.problem == nil { ProgressView().controlSize(.large).colorScheme(.dark) }
        }
        .clipped()
        .overlay(alignment: .topLeading) { heading.padding(10) }
        .overlay(alignment: .topTrailing) { HStack(spacing: 8) { view; if session.graph != nil { before }; save }.padding(10) }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 6) {
                if session.resetNotice.isShown {
                    GraphicsResetLine(notice: session.resetNotice).padding(.horizontal, 11).padding(.vertical, 6).studioGlassPanel(cornerRadius: 9)
                }
                status
            }
            .padding(10)
        }
        .overlay { if let problem = session.problem { trouble(problem) } }
        .accessibilityElement(children: .contain).accessibilityLabel("Finished picture").accessibilityIdentifier("macpoly.compositing.picture")
    }

    private func fitted(_ canvas: CompositeCanvas, in room: CGSize) -> CGSize {
        let scale = min(room.width / CGFloat(canvas.width), room.height / CGFloat(canvas.height))
        return CGSize(width: max(1, CGFloat(canvas.width) * scale), height: max(1, CGFloat(canvas.height) * scale))
    }

    @ViewBuilder private var heading: some View {
        if session.picking != nil {
            HStack(spacing: 8) {
                Image(systemName: "cursorarrow.click.2").foregroundStyle(colors.accent)
                Text("Click what the mask should hold. Click it again to take it out.")
                Button("Done") { session.picking = nil }.controlSize(.small).keyboardShortcut(.cancelAction).accessibilityIdentifier("macpoly.compositing.pickDone")
            }
            .modifier(Chip())
        } else if session.shown != nil || session.peek != nil {
            HStack(spacing: 8) {
                Image(systemName: "eye").foregroundStyle(colors.accent)
                Text("Showing \(session.shownTitle)").fontWeight(.semibold)
                Button("Show Finished Picture") { session.show(nil) }.controlSize(.small).accessibilityIdentifier("macpoly.compositing.showFinished")
            }
            .modifier(Chip())
        }
    }

    private struct Chip: ViewModifier {
        func body(content: Content) -> some View { content.font(.system(size: 11.5)).padding(.horizontal, 12).frame(height: 32).studioGlassCapsule() }
    }

    /// What the large picture shows.
    private var view: some View {
        let original = session.graph?.original
        return Menu {
            Toggle("Finished Picture", isOn: choice(session.shown == nil && session.peek == nil) { session.show(nil) })
            if session.graph != nil { Toggle("Before", isOn: choice(original != nil && session.shown == original) { session.show(original) }).disabled(original == nil) }
            Section("From the Plain Shot") {
                ForEach(CompositePeek.allCases) { part in
                    Toggle(isOn: choice(session.peek == part) { session.show(part) }) {
                        Text(part.title)
                        if part != .depth, editor.renderEngine != .pathTracer { Text("Needs Realistic") }
                    }
                }
            }
        } label: { Label("View", systemImage: "eye").font(.system(size: 11.5, weight: .medium)) }
            .menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 10).frame(height: 28).studioGlassPanel(cornerRadius: 9)
            .help("Look at the finished picture, the shot before any steps, or only its colors, directions or depth")
            .accessibilityIdentifier("macpoly.compositing.view")
    }

    private func choice(_ isOn: Bool, _ choose: @escaping () -> Void) -> Binding<Bool> { Binding(get: { isOn }, set: { _ in choose() }) }

    private var save: some View {
        StudioDirectorPillButton("Save…", systemImage: "square.and.arrow.down", isActive: false) { session.savePicture(editor: editor) }
            .studioGlassPanel(cornerRadius: 9).disabled(session.picture == nil || session.problem != nil || session.isSaving)
            .help("Save the shown picture as PNG or EXR, in full size").accessibilityIdentifier("macpoly.compositing.save")
    }

    private var before: some View {
        let original = session.graph?.original, isOn = original != nil && session.shown == original
        return StudioDirectorPillButton("Before", systemImage: "square.split.2x1", isActive: isOn) { session.show(isOn ? nil : original) }
            .studioGlassPanel(cornerRadius: 9).disabled(original == nil).help("Compare with the picture as it was rendered").accessibilityIdentifier("macpoly.compositing.before")
    }

    private var status: some View {
        HStack(spacing: 6) {
            if session.isWorking || session.isSaving { ProgressView().controlSize(.mini) }
            if let canvas = session.picture?.canvas {
                Text(session.isSaving ? "Saving…" : session.isWorking && !session.isSharp ? "Making the full picture…" : "\(String(canvas.width)) × \(String(canvas.height))").monospacedDigit()
                Text(editor.renderEngine == .pathTracer ? "Realistic" : "Quick").foregroundStyle(.secondary)
            } else { Text("Rendering the shot…") }
        }
        .font(.system(size: 11.5, weight: .medium)).padding(.horizontal, 11).frame(height: 28).studioGlassPanel(cornerRadius: 9)
        .opacity(session.problem == nil ? 1 : 0)
    }

    private func trouble(_ problem: CompositeSession.Problem) -> some View {
        VStack(spacing: 10) {
            Label("No picture yet", systemImage: "exclamationmark.triangle.fill").font(.system(size: 13, weight: .semibold))
            Text(problem.message).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack {
                if problem.needsRealistic {
                    Button("Use Realistic") { editor.renderEngine = .pathTracer; editor.reevaluateScene() }
                        .buttonStyle(.studioPrimary).accessibilityIdentifier("macpoly.compositing.useRealistic")
                }
                Button("Try Again") { session.refresh(again: true) }
            }
        }
        .padding(16).frame(maxWidth: 380).studioGlassPanel()
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.compositing.problem")
    }
}
