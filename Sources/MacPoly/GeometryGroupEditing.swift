import PolyCore
import PolyEvaluation
import SwiftUI

/// Where the node editor is: in the graph of the object, or inside one of its groups, however deep.
struct GeometryOpenGroup {
    struct Level { let node: NodeID, name: String, group: GeometryNodeGroup }

    let root: GeometryNodeGraph
    private(set) var levels: [Level] = []
    /// What the canvas shows.
    private(set) var graph: GeometryNodeGraph

    /// Follows the path as far as it still leads. Undo can take away a group that is open.
    init(root: GeometryNodeGraph, path: [NodeID]) {
        self.root = root
        graph = root
        for id in path {
            guard let node = graph.nodes.first(where: { $0.id == id }), let group = graph.group(of: node) else { break }
            levels.append(.init(node: id, name: group.name, group: group))
            graph = group.body(with: root.groupsNeeded(by: group.id))
        }
    }

    var path: [NodeID] { levels.map(\.node) }

    /// The object's graph with an edited version of what the canvas shows.
    func rooted(_ edited: GeometryNodeGraph) -> GeometryNodeGraph {
        guard let open = levels.last?.group.id else { return edited }
        var body = edited
        // Objects keep values of their own. In here a setting of the group is where new ones start.
        for i in body.inputs.indices { if let value = body.inputValues[body.inputs[i].id] { body.inputs[i].value = value } }
        body.inputValues = [:]
        body.inputColors = [:]
        return root.replacing(body.groups.filter { $0.id != open } + [.init(body: body)])
    }

    /// The identity a node on the canvas has once every group is taken apart, as the spreadsheet shows it.
    func unfoldedID(_ id: NodeID) -> NodeID { path.reduce(id) { $0.inside($1) } }
}

/// What is chosen and open in the geometry node editor.
@MainActor @Observable final class GeometryNodeSession {
    var path: [NodeID] = []
    var chosen: Set<NodeID> = []
    /// The rectangle drawn around nodes, in the canvas.
    var band: CGRect?
    @ObservationIgnored var heights: [NodeID: CGFloat] = [:]
    @ObservationIgnored var canvas = CGSize.zero
    @ObservationIgnored var bandStart: Set<NodeID>?
    @ObservationIgnored let deleteTarget = MaterialDeleteTarget()

    #if DEBUG
    /// What a picture opens the editor with.
    static var prepared: GeometryNodeSession?
    #endif

    static func first() -> GeometryNodeSession {
        #if DEBUG
        if let prepared { self.prepared = nil; return prepared }
        #endif
        return GeometryNodeSession()
    }

    var isAdding: Bool { !deleteTarget.clickKeys.isDisjoint(with: [.shift, .command]) }

    func choose(_ id: NodeID) {
        deleteTarget.takeKeyboard()
        if !isAdding { chosen = [id] } else if chosen.remove(id) == nil { chosen.insert(id) }
    }

    func reset() { (path, chosen, band) = ([], [], nil) }

    func frame(of node: GeometryNode) -> CGRect {
        CGRect(x: node.canvasPosition.x, y: node.canvasPosition.y, width: 224, height: heights[node.id] ?? 180)
    }

    /// Pan and zoom that show every card, with room for the bars above and below.
    func fit(_ graph: GeometryNodeGraph, zooms: ClosedRange<CGFloat>) -> (pan: CGSize, zoom: CGFloat)? {
        guard canvas.width > 0, let all = graph.nodes.map(frame).reduce(nil, { (sum: CGRect?, next) in sum?.union(next) ?? next }) else { return nil }
        let room = CGSize(width: max(80, canvas.width - 48), height: max(80, canvas.height - 90))
        let zoom = min(1, max(zooms.lowerBound, min(room.width / all.width, room.height / all.height)))
        return (CGSize(width: 24 + max(0, room.width - all.width * zoom) / 2 - all.minX * zoom,
                       height: 24 + max(0, room.height - all.height * zoom) / 2 - all.minY * zoom), zoom)
    }
}

// MARK: - Document edits

extension DocumentEditorState {
    /// Put a group on objects and connect it, so that each shows it at once. One undo step.
    func useGeometryGroup(_ id: NodeGroupID, named name: String, on objects: [ObjectID]) {
        do {
            let graphs = try objects.map { (id: $0, graph: Optional(try snapshot.addingGeometryGroup(id, to: $0))) }
            guard !graphs.isEmpty else { return reportTransientError("Select an object with geometry first.") }
            guard commitGeometryGraphs(graphs, label: "Use “\(name)”") else { return }
            statusBannerMessage = graphs.count == 1 ? "Added “\(name)”. Its settings are in the inspector." : "Added “\(name)” to \(graphs.count) objects. Each has its own settings."
        } catch { reportTransientError(error.localizedDescription) }
    }

    var objectsForGeometryGroup: [ObjectID] {
        snapshot.objectOrder.filter { selection.selectedObjectIDs.contains($0) && snapshot.objects[$0]?.kind.meshData != nil }
    }

    /// Commits a change that also moves keys. Returns false when nothing changed.
    fileprivate func commitGroupChange(_ make: () throws -> DocumentCommand) -> Bool {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return false }
        do { return commit(try make()) } catch { reportTransientError(error.localizedDescription); return false }
    }

    func makeGeometryGroup(of nodes: Set<NodeID>, named name: String, in open: GeometryOpenGroup, on object: ObjectID) -> NodeID? {
        let host = NodeID()
        if open.levels.isEmpty {
            return commitGroupChange { try snapshot.makingGeometryGroup(of: nodes, named: name, on: object, as: host) } ? host : nil
        }
        var body = open.graph
        do { try body.makeGroup(of: nodes, name: name, as: host) } catch { reportTransientError(error.localizedDescription); return nil }
        return commitGeometryGraphs([(object, open.rooted(body))], label: "Make Group") ? host : nil
    }

    /// Returns the nodes that came out.
    func ungroupGeometry(_ node: NodeID, in open: GeometryOpenGroup, on object: ObjectID) -> Set<NodeID> {
        var body = open.graph
        do {
            let freed = Set(try body.ungroup(node))
            let done = open.levels.isEmpty ? commitGroupChange { try snapshot.ungroupingGeometry(node, on: object) }
                : commitGeometryGraphs([(object, open.rooted(body))], label: "Ungroup")
            return done ? freed : []
        } catch { reportTransientError(error.localizedDescription); return [] }
    }
}

// MARK: - Bars

/// Shows which group is open and leads back out.
struct GeometryGroupPathBar: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let open: GeometryOpenGroup
    /// How many levels stay open.
    let back: (Int) -> Void
    let save: @MainActor (GeometryNodeGraph, Bool) -> Void
    @State private var name = ""
    @State private var showsSettings = false

    var body: some View {
        if let level = open.levels.last {
            let users = editor.snapshot.objects(sharing: level.group).count, standing = editor.snapshot.standing(of: level.group)
            HStack(spacing: 6) {
                Button { back(open.levels.count - 1) } label: { Image(systemName: "chevron.left") }
                    .help("Close this group").accessibilityLabel("Close Group")
                    .accessibilityIdentifier("macpoly.nodeEditor.group.close")
                Button(object.name) { back(0) }.buttonStyle(.link).lineLimit(1).help("Go back to all nodes of \(object.name)")
                ForEach(Array(open.levels.dropLast().enumerated()), id: \.element.node) { i, outer in
                    Image(systemName: "chevron.compact.right").foregroundStyle(.secondary)
                    Button(outer.name) { back(i + 1) }.buttonStyle(.link).lineLimit(1)
                }
                Image(systemName: "chevron.compact.right").foregroundStyle(.secondary)
                TextField("Group name", text: $name)
                    .textFieldStyle(.roundedBorder).frame(minWidth: 90, maxWidth: 180)
                    .onSubmit(rename)
                    .help("Press Return to rename the group everywhere").accessibilityLabel("Group name")
                    .accessibilityIdentifier("macpoly.nodeEditor.group.name")
                Button("Settings", systemImage: "slider.horizontal.3") { showsSettings = true }
                    .help("Names, ranges and starting values of the settings this group shows")
                    .accessibilityIdentifier("macpoly.nodeEditor.group.settings")
                    .popover(isPresented: $showsSettings, arrowEdge: .bottom) {
                        GeometryGroupSettings(editor: editor, host: object.id, graph: open.graph, save: save)
                    }
                Spacer(minLength: 4)
                if standing == .separate {
                    Label("Its own version", systemImage: "arrow.triangle.branch").font(.system(size: 11)).foregroundStyle(.orange).lineLimit(1)
                        .help("The library of this project has another version of “\(level.name)”. Changes here do not reach it, and changes there do not reach this object.")
                        .accessibilityIdentifier("macpoly.nodeEditor.group.separate")
                } else {
                    Text((users == 1 ? "Used by 1 object" : "Changes reach all \(users) objects that use it") + (standing == .shared ? " and the library" : ""))
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                AssetMenuButton(editor: editor, target: .group(level.group.id)).lineLimit(1).fixedSize()
                    .help("Keep this group for objects in all your projects").accessibilityIdentifier("macpoly.nodeEditor.group.asset")
            }
            .controlSize(.small).padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color(nsColor: .windowBackgroundColor))
            .onChange(of: level.group.id.rawValue.uuidString + level.name, initial: true) { name = level.name }
            .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.nodeEditor.group.path")
        }
    }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { name = open.levels.last?.name ?? ""; return }
        guard new != open.graph.name else { return }
        var body = open.graph
        body.name = new
        save(body, false)
    }
}

/// What can be done with the chosen nodes.
struct GeometryChoiceBar: View {
    let graph: GeometryNodeGraph
    let chosen: Set<NodeID>
    let make: (String) -> Void
    let open: (NodeID) -> Void
    let ungroup: (NodeID) -> Void
    let remove: () -> Void
    let clear: () -> Void
    @State private var asksName = false
    @State private var name = ""
    @FocusState private var typing: Bool

    var body: some View {
        let nodes = graph.nodes.filter { chosen.contains($0.id) }
        let able = nodes.filter { $0.kind != .groupInput && $0.kind != .groupOutput }
        HStack(spacing: 8) {
            Text(nodes.count == 1 ? String(nodes[0].name.prefix(28)) : "\(nodes.count) nodes").font(.system(size: 12, weight: .semibold)).fixedSize()
            if nodes.count == 1, let group = graph.group(of: nodes[0]) {
                Button("Open") { open(nodes[0].id) }.help("Edit what is inside “\(group.name)”")
                Button("Ungroup") { ungroup(nodes[0].id) }.disabled(nodes[0].muted)
                    .help(nodes[0].muted ? "Turn off Mute first" : "Put the nodes of this group back here")
            }
            Button("Make Group…") {
                name = able.count == 1 ? able[0].name : "New Group"
                asksName = true
            }
            .disabled(able.isEmpty)
            .help(able.isEmpty ? "The input and output stay outside. Choose other nodes." : "Turn the chosen nodes into one node that you can use again on other objects")
            .accessibilityIdentifier("macpoly.nodeEditor.group.make")
            .popover(isPresented: $asksName, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Name", text: $name).textFieldStyle(.roundedBorder).focused($typing).onSubmit(finish)
                        .accessibilityLabel("Name of the group").accessibilityIdentifier("macpoly.nodeEditor.group.newName")
                    StudioHint("Settings you show on the object become settings of the group.")
                    HStack {
                        Spacer()
                        Button("Make Group", action: finish).keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
                    }
                }
                .controlSize(.small).padding(12).frame(width: 230).onAppear { typing = true }
            }
            Button("Delete", systemImage: "trash", action: remove).labelStyle(.iconOnly).disabled(able.isEmpty)
                .help("Delete the chosen nodes").accessibilityLabel("Delete Chosen Nodes")
            Button("Clear", systemImage: "xmark", action: clear).labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("Choose nothing").accessibilityLabel("Clear Choice")
        }
        .controlSize(.small).padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15)))
        .help("Shift-click more nodes, or hold Shift and drag around them.")
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.nodeEditor.choice")
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func finish() {
        guard !trimmed.isEmpty else { return }
        asksName = false
        make(trimmed)
    }
}

// MARK: - Settings and ports

/// The settings a group shows on the outside.
struct GeometryGroupSettings: View {
    let editor: DocumentEditorState
    let host: ObjectID
    let graph: GeometryNodeGraph
    let save: @MainActor (GeometryNodeGraph, Bool) -> Void
    @State private var edited: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Settings of “\(graph.name)”").font(.system(size: 13, weight: .semibold))
            if graph.inputs.isEmpty {
                StudioHint("Use Show on Group on a node, and its setting appears here and on every object that uses the group.")
            } else {
                StudioHint("Here you choose where each setting starts. Objects that already use the group keep their own values.")
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) { GeometryPanelList(panels: graph.settingPanels(), owner: graph.id.rawValue) { row($0) } }
                }
                .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 300)
            }
        }
        .padding(12).frame(width: 340)
    }

    private func row(_ input: GeometryGraphInput) -> some View {
        let known = graph.narrowed(input)
        let low = known.minimum ?? -1e9, high = known.maximum ?? 1e9
        return HStack(spacing: 4) {
            GeometryValueControl(title: input.name, value: input.value, range: known.minimum == nil && known.maximum == nil || low > high ? nil : low...high,
                                 reference: graph.reference(of: input).map { $0 == .object ? .object : $0 == .curve ? .curve : .collection },
                                 help: "Where \(input.name) starts", identifier: "macpoly.nodeEditor.group.setting.\(input.id)", labelWidth: 92,
                                 host: host, editor: editor) { value, moving in
                change(input.id, moving) { $0.value = graph.clamped(value, for: input) }
            }
            Spacer(minLength: 0)
            Menu {
                Button("Name, Range and Heading…") { edited = input.id }
                Button("Stop Showing") {
                    var next = graph
                    next.removeInput(input.id)
                    save(next, false)
                }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("More for \(input.name)") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More for \(input.name)")
        }
        .popover(isPresented: Binding(get: { edited == input.id }, set: { if !$0 { edited = nil } })) {
            GeometryInputForm(input: input, graph: graph) { form in
                edited = nil
                change(input.id, false) { $0 = form; $0.value = graph.clamped(form.value, for: form) }
            }
        }
    }

    private func change(_ id: String, _ moving: Bool, _ edit: (inout GeometryGraphInput) -> Void) {
        var next = graph
        guard let i = next.inputs.firstIndex(where: { $0.id == id }) else { return }
        edit(&next.inputs[i])
        save(next, moving)
    }
}

/// Names of what goes into or comes out of the open group, on its own card.
struct GeometryPortsEditor: View {
    let side: GeometryGroupSide
    let graph: GeometryNodeGraph
    let save: @MainActor (GeometryNodeGraph) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(graph.ports(side)) { port in
                HStack(spacing: 4) {
                    PortName(port: port) { name in change { $0.renamePort(side, port.id, to: name) } }
                    Button { change { $0.removePort(side, port.id) } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).disabled(side == .out && graph.ports(.out).count == 1)
                        .help(side == .out && graph.ports(.out).count == 1 ? "A group needs one result" : "Remove \(port.name)")
                        .accessibilityLabel("Remove \(port.name)")
                }
            }
            Menu(side == .in ? "Add Input" : "Add Output") {
                Button("Geometry") { add("Geometry", .geometry) }
                Button("Curve") { add("Curve", .curve) }
                Button("Points") { add("Points", .points) }
            }
            .fixedSize()
        }
        .font(.system(size: 11)).controlSize(.mini).environment(\.colorScheme, .dark)
    }

    private func add(_ name: String, _ type: NodeSocketType) {
        let taken = Set(graph.ports(side).map(\.name))
        var free = name, n = 2
        while taken.contains(free) { free = "\(name) \(n)"; n += 1 }
        change { $0.addPort(side, name: free, type: type) }
    }

    private func change(_ edit: (inout GeometryNodeGraph) -> Void) {
        var next = graph
        edit(&next)
        save(next)
    }

    private struct PortName: View {
        let port: GeometryGroupPort
        let rename: (String) -> Void
        @State private var text = ""

        var body: some View {
            TextField("Name", text: $text).textFieldStyle(.roundedBorder).accessibilityLabel("Name of \(port.name)")
                .onSubmit {
                    let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if new.isEmpty { text = port.name } else if new != port.name { rename(new) }
                }
                .onChange(of: port.name, initial: true) { text = port.name }
        }
    }
}

// MARK: - Choosing a group

/// Groups of this project and ready ones, as rows for the Add Node menu.
struct GeometryGroupRows: View {
    let snapshot: DocumentSnapshot
    let search: String
    let add: (NodeGroupID, String) -> Void

    struct Item: Identifiable { let id: NodeGroupID, name: String, about: String }

    static func items(_ snapshot: DocumentSnapshot, matching text: String) -> [Item] {
        let words = text.lowercased().split(separator: " "), choices = snapshot.geometryGroupsToAdd()
        let all = choices.project.map { group in
            let users = snapshot.objects(usingGeometryGroup: group.id).count
            return Item(id: group.id, name: group.name, about: users == 0 ? "In the library of this project."
                        : "In this project, used by \(users) \(users == 1 ? "object" : "objects").")
        } + choices.ready.map { Item(id: $0.groupID, name: $0.title, about: $0.summary) }
        return all.filter { item in words.allSatisfy { "\(item.name) \(item.about) group".lowercased().contains($0) } }
    }

    var body: some View {
        let items = Self.items(snapshot, matching: search)
        if !items.isEmpty {
            StudioCaption("Groups").padding(.top, 6)
            ForEach(items) { item in
                GeometryMenuRow(title: item.name, about: item.about, identifier: "macpoly.nodeEditor.addGroup.\(item.name)") { add(item.id, item.name) }
            }
        }
    }
}

/// Puts a group on the selected objects, from the inspector.
struct GeometryGroupMenu: View {
    let editor: DocumentEditorState

    var body: some View {
        let choices = editor.snapshot.geometryGroupsToAdd(), objects = editor.objectsForGeometryGroup
        Menu("Add a Group") {
            if !choices.project.isEmpty {
                Section("This Project") {
                    ForEach(choices.project) { group in
                        Button(group.name) { editor.useGeometryGroup(group.id, named: group.name, on: objects) }
                    }
                }
            }
            if !choices.ready.isEmpty {
                Section("Ready to Use") {
                    ForEach(choices.ready) { ready in
                        Button(ready.title) { editor.useGeometryGroup(ready.groupID, named: ready.title, on: objects) }.help(ready.summary)
                    }
                }
            }
        }
        .controlSize(.small).fixedSize().disabled(objects.isEmpty)
        .help(objects.count > 1 ? "Put a fence, a roof or your own group on all \(objects.count) selected objects. Each keeps its own values."
              : "Put a fence, a roof or your own group on this object. Edit the group once and every object with it follows.")
        .accessibilityIdentifier("macpoly.inspector.geometryNodes.addGroup")
    }
}
