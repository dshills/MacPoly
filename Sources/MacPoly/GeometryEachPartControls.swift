import PolyCore
import SwiftUI

/// Chooses what a group runs for, on its card: everything together, or once for every copy, face or piece.
struct GeometryEachPartControls: View {
    let node: GeometryNode
    let graph: GeometryNodeGraph
    /// Values stored anywhere in the graph, to pick from.
    let names: [String]
    let apply: @MainActor (GeometryNodeGraph) -> Void
    let fail: @MainActor (String) -> Void
    @State private var showsSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("Run Once For").font(.system(size: 11)).frame(width: 78, alignment: .leading)
                Picker("Run Once For", selection: Binding(get: { node.each?.part }, set: choose)) {
                    Text("Everything Together").tag(GeometryEachPart.Part?.none)
                    Divider()
                    ForEach(GeometryEachPart.Part.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .labelsHidden().accessibilityIdentifier("macpoly.nodeEditor.each.part")
            }
            .help(node.each?.part.help ?? "Give every copy, face or piece a result of its own.")
            if let each = node.each {
                if each.part == .value {
                    StoredValueNameField(title: "Value", name: each.name ?? "", names: names) { name in change { $0.name = name } }
                }
                if each.part == .face {
                    Toggle("Set Results onto the Faces", isOn: Binding(get: { each.placed }, set: { on in change { $0.placed = on } }))
                        .toggleStyle(.checkbox).foregroundStyle(.white)
                        .help("Build the result in the middle of the scene, with Z pointing out of the face. It is then set onto every face, and equal results share one mesh.")
                        .accessibilityIdentifier("macpoly.nodeEditor.each.placed")
                }
                Button(each.settings.isEmpty ? "Make Settings Differ…" : "Settings That Differ: \(each.settings.count)…") { showsSettings = true }
                    .help("Let a setting follow the number of the part, a random number, its size or a stored value.")
                    .popover(isPresented: $showsSettings, arrowEdge: .trailing) {
                        GeometryPartSources(node: node, graph: graph, names: names) { settings in change { $0.settings = settings } }
                    }
                    .accessibilityIdentifier("macpoly.nodeEditor.each.settings")
            }
        }
        .controlSize(.mini).environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }

    private func choose(_ part: GeometryEachPart.Part?) {
        guard part != node.each?.part else { return }
        guard let part else { return set(nil) }
        var each = node.each ?? .init(part)
        each.part = part
        each.name = part == .value ? names.first ?? "Value" : nil
        if part != .face {
            each.placed = false
            each.settings = each.settings.filter { $0.value.kind != .turn }
        }
        set(each)
    }

    private func change(_ edit: (inout GeometryEachPart) -> Void) {
        guard var each = node.each else { return }
        edit(&each)
        if each != node.each { set(each) }
    }

    private func set(_ each: GeometryEachPart?) {
        var draft = graph
        do {
            try draft.setParts(each, of: node.id)
            apply(draft)
        } catch { fail(error.localizedDescription) }
    }
}

/// Where each setting of the group gets its value for one part.
struct GeometryPartSources: View {
    let node: GeometryNode
    let graph: GeometryNodeGraph
    let names: [String]
    let change: @MainActor ([String: GeometryEachPart.Source]) -> Void

    var body: some View {
        let each = node.each ?? .init(.piece)
        let inputs = (graph.group(of: node)?.inputs ?? []).filter { !GeometryEachPart.Source.choices(for: $0.kind, part: each.part).isEmpty }
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings That Differ").font(.system(size: 13, weight: .semibold))
            if inputs.isEmpty {
                StudioHint("This group has no settings yet. Open it and choose Show on Group on a node inside. The setting can then differ from part to part.")
            } else {
                StudioHint("Choose where a setting gets its value for each part. The others stay the same for all.")
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) { ForEach(inputs) { row($0, each) } }
                }
                .frame(maxHeight: 360)
            }
        }
        .padding(14).frame(width: 360)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.nodeEditor.each.sources")
    }

    private func row(_ input: GeometryGraphInput, _ each: GeometryEachPart) -> some View {
        let source = each.settings[input.id]
        func update(_ edit: (inout GeometryEachPart.Source) -> Void) {
            guard var next = source else { return }
            edit(&next)
            var all = each.settings
            all[input.id] = next
            if all != each.settings { change(all) }
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(input.name).font(.system(size: 12)).lineLimit(1).frame(width: 120, alignment: .leading)
                Picker(input.name, selection: Binding(get: { source?.kind }, set: { kind in
                    var all = each.settings
                    all[input.id] = kind.map { .fresh($0, names: names) }
                    change(all)
                })) {
                    Text("Same for All").tag(GeometryEachPart.Source.Kind?.none)
                    Divider()
                    ForEach(GeometryEachPart.Source.choices(for: input.kind, part: each.part), id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .labelsHidden().accessibilityIdentifier("macpoly.nodeEditor.each.source.\(input.name)")
            }
            if let source {
                switch source.kind {
                case .number:
                    HStack { number("Starts At", source.low ?? 0) { x in update { $0.low = x } } }.padding(.leading, 128)
                case .random where input.kind != .bool:
                    HStack {
                        number("Lowest", source.low ?? 0) { x in update { $0.low = x; $0.high = max(x, $0.high ?? 1) } }
                        number("Highest", source.high ?? 1) { x in update { $0.high = x; $0.low = min(x, $0.low ?? 0) } }
                        number("Seed", Double(source.seed ?? 0)) { x in update { $0.seed = Int(max(-1e9, min(1e9, x)).rounded()) } }
                    }.padding(.leading, 20)
                case .stored:
                    StoredValueNameField(title: "", name: source.name ?? "", names: names) { name in update { $0.name = name } }.padding(.leading, 128)
                default: EmptyView()
                }
            }
        }
    }

    private func number(_ title: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            TextField(title, value: Binding(get: { value }, set: { if $0 != value, $0.isFinite { set($0) } }), format: .number.precision(.fractionLength(0...4)).grouping(.never))
                .textFieldStyle(.roundedBorder).labelsHidden().frame(width: 52).accessibilityLabel(title)
        }
    }
}

/// The name of a stored value: typed, or picked from those the graph stores.
struct StoredValueNameField: View {
    let title: String
    let name: String
    let names: [String]
    let change: @MainActor (String) -> Void
    @State private var draft: String?
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 4) {
            if !title.isEmpty { Text(title).font(.system(size: 11)).lineLimit(1).frame(width: 62, alignment: .leading) }
            TextField("Name", text: Binding(get: { draft ?? name }, set: { draft = $0 }))
                .textFieldStyle(.roundedBorder).focused($editing).onSubmit(commit)
                .onChange(of: editing) { _, now in if !now { commit() } }
                .accessibilityLabel(title.isEmpty ? "Stored value" : title).accessibilityIdentifier("macpoly.nodeEditor.storedName")
            if names.contains(where: { $0 != name }) {
                Menu {
                    ForEach(names, id: \.self) { item in Button(item) { draft = nil; change(item) } }
                } label: { Image(systemName: "chevron.down") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Values stored in this graph").accessibilityLabel("Stored values")
            }
        }
        .help("Up to \(GeometryStoredValue.nameLimit) characters. Later nodes read the value by this name.")
    }

    private func commit() {
        let text = (draft ?? name).trimmingCharacters(in: .whitespacesAndNewlines)
        draft = nil
        if text != name, GeometryStoredValue.validName(text) { change(text) }
    }
}

extension DocumentEditorState {
    /// Adds a group that runs once for each part to the active object, and shows it in the node editor.
    func addForEachPart() {
        guard let id = selection.activeObjectID, let object = snapshot.objects[id], let data = object.kind.meshData else {
            return reportTransientError("Select an object with geometry first.")
        }
        let start = NodeID(), end = NodeID()
        var graph = data.geometryGraph ?? GeometryNodeGraph(name: "\(object.name) Nodes", nodes: [
            GeometryNode(id: start, name: "Group Input", kind: .groupInput, canvasPosition: SIMD2(40, 120)),
            GeometryNode(id: end, name: "Group Output", kind: .groupOutput, canvasPosition: SIMD2(700, 120))
        ], links: [NodeLink(fromNodeID: start, fromSocket: "Geometry", toNodeID: end, toSocket: "Geometry")])
        do {
            try graph.addForEachPart(at: SIMD2((graph.nodes.map(\.canvasPosition.x).max() ?? 400) - 330, 120))
            if commitGeometryGraphs([(id, graph)], label: "Add For Each Part") { openNodeEditor(mode: .geometry) }
        } catch { reportTransientError(error.localizedDescription) }
    }

    /// Names that the graph of an object stores, for menus.
    func storedValueNames(on id: ObjectID) -> [String] { snapshot.objects[id]?.kind.meshData?.geometryGraph?.storedValueNames ?? [] }
}
