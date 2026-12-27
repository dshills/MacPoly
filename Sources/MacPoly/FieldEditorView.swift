import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation

/// Keep the full program local until Apply. This lets artists reconnect sockets
/// across several edits without storing an incomplete graph in document history.
struct FieldEditorView: View {
    let editor: DocumentEditorState
    let objectID: ObjectID
    let graph: GeometryNodeGraph
    /// Where the graph is, when it is the inside of a group.
    var open: GeometryOpenGroup?
    let node: GeometryNode
    let mesh: MeshHandle
    private let original: GeometryFieldProgram?
    private let starter: GeometryFieldProgram

    @Environment(\.dismiss) private var dismiss
    @State private var program: GeometryFieldProgram
    @State private var groupID: String?
    @State private var domain: GeometryFieldDomain
    @State private var frame: Int
    @State private var offset = 0
    @State private var stableID = ""
    @State private var page: GeometrySpreadsheet?
    @State private var checkpoint: GeometryFieldCheckpoint?
    @State private var error: String?
    @State private var request = UUID()
    @State private var inspection: Task<Void, Never>?
    @State private var running = false
    @State private var outputName = ""
    private let limit = 64

    init(editor: DocumentEditorState, objectID: ObjectID, graph: GeometryNodeGraph, node: GeometryNode, mesh: MeshHandle, open: GeometryOpenGroup? = nil) {
        self.open = open
        self.editor = editor
        self.objectID = objectID
        self.graph = graph
        self.node = node
        self.mesh = mesh
        // Show the values this object uses, not only the defaults inside the graph.
        let shown = graph.applyingInputs().nodes.first { $0.id == node.id }?.fields
        original = shown
        starter = node.kind == .distributePointsOnFaces || node.kind.fieldStarters.isEmpty
            ? .scatter(seed: node.parameters["seed"]?.intValue ?? 421, coverage: 1) : node.kind.fieldStarters[0].program
        _program = State(initialValue: shown ?? starter)
        _domain = State(initialValue: node.fieldDomain ?? .instance)
        _frame = State(initialValue: max(0, editor.currentFrame))
    }

    private var inspectingOriginal: Bool {
        original == program || (original == nil && node.kind == .distributePointsOnFaces && program == starter)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label(node.name, systemImage: "point.3.connected.trianglepath.dotted").font(.headline)
                Spacer()
                Menu("Presets") {
                    ForEach(node.kind.fieldStarters) { item in
                        Button(item.title) { program = item.program; groupID = nil }
                    }
                    if node.kind == .distributePointsOnFaces {
                        Button("Mask Capture, Repeat & Simulation") { program = .growingForest(); groupID = nil }
                    }
                }.fixedSize().disabled(node.kind.fieldStarters.isEmpty)
                Button("Copy Fields") { copyFields() }
                Button("Paste Fields") { pasteFields() }
            }.padding(14)
            Divider()
            HSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Picker("Scope", selection: $groupID) {
                                Text("Main").tag(String?.none)
                                ForEach(program.groups) { group in Text(group.name).tag(Optional(group.id)) }
                            }
                            Button("New Group", systemImage: "plus") { addGroup() }
                        }
                        if let groupID, let i = program.groups.firstIndex(where: { $0.id == groupID }) {
                            TextField("Name", text: $program.groups[i].name)
                            FieldScopeEditor(sockets: $program.groups[i].sockets, nodes: $program.groups[i].nodes,
                                             program: program, group: groupID, host: objectID, editor: editor)
                            Picker("Returns", selection: $program.groups[i].output) {
                                ForEach(program.groups[i].nodes) { Text($0.id).tag($0.id) }
                            }
                        } else {
                            FieldScopeEditor(sockets: $program.sockets, nodes: $program.nodes, program: program, group: nil,
                                             host: objectID, editor: editor)
                            outputs
                        }
                    }.padding(14)
                }.frame(minWidth: 320, idealWidth: 355)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Spreadsheet", systemImage: "tablecells").font(.headline)
                        Spacer()
                        Picker("Domain", selection: $domain) {
                            ForEach(GeometryFieldDomain.allCases, id: \.self) { item in
                                if domains.contains(item) {
                                    Text(item.rawValue.capitalized).tag(item)
                                }
                            }
                        }.frame(width: 160)
                    }
                    HStack {
                        Text("Frame")
                        TextField("Frame", value: $frame, format: .number).frame(width: 60)
                        Stepper("Frame", value: $frame, in: 0...4096).labelsHidden()
                        Spacer()
                        if program.usesSimulation && (domain != .instance && domain != .point ||
                            domain == .point && node.kind == .instanceOnPoints) {
                            Button("Bake Zone") { inspect(bake: true) }
                                .help("Save or resume simulation frames on disk through the selected frame.")
                                .disabled(running)
                            if running { Button("Stop") { cancelQuery() } }
                        }
                        Button("Evaluate") { inspect() }
                        if let checkpoint {
                            Button("Resume from \(checkpoint.frame)") { inspect(resuming: checkpoint) }
                                .disabled(frame < checkpoint.frame)
                        }
                    }
                    HStack {
                        TextField("Stable ID", text: $stableID)
                            .onSubmit { offset = 0; inspect() }
                        if domain == .instance, let id = editor.selection.activePlacementID {
                            Button("Picked") { stableID = String(id); offset = 0; inspect() }
                        }
                        Button("All") { stableID = ""; offset = 0; inspect() }
                    }
                    if running {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let page {
                        spreadsheet(page)
                    } else {
                        ContentUnavailableView("Evaluate fields", systemImage: "tablecells",
                            description: Text("Review the current draft before applying changes."))
                    }
                }.padding(14).frame(minWidth: 455, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                } else {
                    Text("Changes apply together as one undoable edit.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if node.fields != nil { Button("Remove Fields") { apply(nil) } }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { apply(program) }.keyboardShortcut(.defaultAction)
            }.padding(14)
        }
        .controlSize(.small)
        .frame(minWidth: 880, idealWidth: 1020, minHeight: 510, idealHeight: 660)
        .onAppear { inspect() }
        .onDisappear { cancelQuery() }
        .onChange(of: domain) { _, _ in
            checkpoint = nil; stableID = ""; offset = 0; inspect()
        }
        .onChange(of: program) { _, _ in
            cancelQuery()
            page = nil; checkpoint = nil; error = nil; offset = 0
        }
        .onChange(of: frame) { _, _ in cancelQuery(); page = nil; offset = 0 }
        .accessibilityIdentifier("macpoly.nodeEditor.fields")
    }

    private var domains: Set<GeometryFieldDomain> {
        var result: Set<GeometryFieldDomain> = [.instance]
        if GeometrySpreadsheet.readsMesh(node) { result.formUnion([.vertex, .edge, .face, .corner]) }
        if node.kind == .distributePointsOnFaces || node.kind == .instanceOnPoints || node.kind == .storeOnPoints { result.insert(.point) }
        return result
    }

    private var outputs: some View {
        VStack(alignment: .leading) {
            Text("Outputs").font(.headline)
            if node.kind == .realizeInstances {
                StudioHint("Selection chooses copies within the range. Depth sets how many levels each copy gives up. Zero keeps it shared.")
            } else if node.kind != .distributePointsOnFaces {
                StudioHint("This node uses " + node.kind.fieldOutputs.keys.sorted().map { "“\($0)”" }.formatted(.list(type: .and)) + ".")
            }
            ForEach(program.outputs.keys.sorted(), id: \.self) { key in
                HStack {
                    Picker(key, selection: Binding(get: { program.outputs[key] ?? "" },
                                                    set: { program.outputs[key] = $0 })) {
                        ForEach(program.nodes) { Text($0.id).tag($0.id) }
                    }
                    Button("Remove", systemImage: "minus") { program.outputs.removeValue(forKey: key) }
                        .labelStyle(.iconOnly)
                }
            }
            HStack {
                TextField("Viewer column", text: $outputName)
                Button("Expose") {
                    program.outputs[outputName] = program.nodes.last?.id
                    outputName = ""
                }.disabled(outputName.isEmpty || program.outputs[outputName] != nil || program.nodes.isEmpty)
            }
        }
    }

    private func spreadsheet(_ result: GeometrySpreadsheet) -> some View {
        VStack {
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Stable ID").frame(width: 170, alignment: .leading)
                        ForEach(result.columns, id: \.self) { Text($0).frame(width: 180, alignment: .leading) }
                    }.fontWeight(.semibold).padding(.vertical, 5)
                    ForEach(result.rows) { row in
                        HStack {
                            Button(String(row.id)) {
                                stableID = String(row.id)
                                if domain == .instance, row.values["realized"] != .bool(true),
                                   editor.selection.activeObjectID == objectID,
                                   editor.selection.mode == .object, graph.nodes.contains(node), inspectingOriginal {
                                    editor.updateSelection { $0.activePlacementID = row.id }
                                }
                            }.buttonStyle(.link).frame(width: 170, alignment: .leading)
                            ForEach(result.columns, id: \.self) { column in
                                Text(row.values[column]?.displayText ?? "—")
                                    .lineLimit(1).frame(width: 180, alignment: .leading)
                            }
                        }.padding(.vertical, 3)
                    }
                }.font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            Divider()
            HStack {
                Text("\(result.total) elements").monospacedDigit()
                Spacer()
                Button("Previous") { offset = max(0, offset - limit); inspect() }
                    .disabled(offset == 0 || !stableID.isEmpty)
                Button("Next") { offset += limit; inspect() }
                    .disabled(offset + limit >= result.total || !stableID.isEmpty)
            }
        }
    }

    private func cancelQuery() {
        request = UUID()
        inspection?.cancel()
        running = false
    }

    private func inspect(resuming resume: GeometryFieldCheckpoint? = nil, bake: Bool = false) {
        cancelQuery()
        error = nil
        page = nil
        do {
            let pinned = UInt64(stableID)
            guard stableID.isEmpty || pinned != nil else { throw PolyCoreError.invalidOperation("Enter a decimal stable ID.") }
            var draft = open?.root ?? graph
            if !inspectingOriginal || (domain != .point && domain != .instance) { draft = try replacingFields(with: program) }
            let token = request
            let evaluator = editor.evaluator, snapshot = editor.snapshot
            let directory = URL.cachesDirectory.appending(path: "MacPoly/Simulation/\(editor.snapshot.documentID)/zone-\(node.id)-\(domain.rawValue)")
            let nodeID = open?.unfoldedID(node.id) ?? node.id
            let job = Task.detached(priority: .userInitiated) { [draft, mesh, nodeID, domain, frame, offset, limit, objectID] in
                let cache = bake ? try SimulationCache(directory: directory, diskQuotaBytes: 128 << 20) : nil
                let (graph, scene) = try GeometrySpreadsheet.previewInputs(for: objectID, draft: draft, snapshot: snapshot,
                                                                         frame: frame, evaluator: evaluator)
                return try GeometrySpreadsheet.inspect(graph: graph, input: mesh, nodeID: nodeID, domain: domain,
                    frame: frame, resume: resume, offset: offset, limit: limit, stableID: pinned, simulationCache: cache, scene: scene)
            }
            running = true
            inspection = Task {
                let outcome = await withTaskCancellationHandler(operation: { await job.result }, onCancel: { job.cancel() })
                guard request == token, !Task.isCancelled else { return }
                running = false
                switch outcome {
                case .failure(let failure): error = failure.localizedDescription
                case .success(let result):
                    page = result
                    if program.usesSimulation { checkpoint = result.checkpoint }
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    /// Values that the object offers in the inspector stay the object's own.
    private func replacingFields(with fields: GeometryFieldProgram?) throws -> GeometryNodeGraph {
        let edited = try graph.replacingFields(of: node.id, with: fields), draft = open?.rooted(edited) ?? edited
        try draft.validateForEvaluation()
        return draft
    }

    private func apply(_ fields: GeometryFieldProgram?) {
        do {
            guard editor.snapshot.objects[objectID]?.kind.meshData?.geometryGraph == open?.root ?? graph else {
                throw PolyCoreError.invalidOperation("The graph changed while editing. Reopen this sheet.")
            }
            let draft = try replacingFields(with: fields)
            if editor.commitGeometryGraphs([(objectID, draft)], label: "Edit Geometry Nodes") { dismiss() }
        } catch { self.error = error.localizedDescription }
    }

    private func addGroup() {
        let id = "group_" + UUID().uuidString.prefix(8)
        program.groups.append(.init(id: id, name: "New Group", sockets: [
            .init(id: "state", name: "State", value: .float(0)),
            .init(id: "step", name: "Step", value: .int(0))
        ], nodes: [.init("state", .input, key: "state")], output: "state"))
        groupID = id
    }

    private func copyFields() {
        do {
            try program.validate()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let text = String(decoding: try encoder.encode(program), as: UTF8.self)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } catch { self.error = error.localizedDescription }
    }

    private func pasteFields() {
        do {
            guard let text = NSPasteboard.general.string(forType: .string), text.utf8.count <= 1_048_576 else {
                throw PolyCoreError.invalidOperation("Paste a field program up to 1 MiB.")
            }
            let next = try JSONDecoder().decode(GeometryFieldProgram.self, from: Data(text.utf8))
            try next.validate()
            groupID = nil
            program = next
        } catch { self.error = error.localizedDescription }
    }
}

private extension NodeValue {
    var displayText: String {
        switch self {
        case .float(let d): String(format: "%.6g", d)
        case .int(let n): String(n)
        case .bool(let b): b ? "True" : "False"
        case .vec3(let v): String(format: "%.3f  %.3f  %.3f", v.x, v.y, v.z)
        case .color(let c): String(format: "%.3f  %.3f  %.3f  %.3f", c.x, c.y, c.z, c.w)
        case .string(let s): s
        }
    }
}

private struct FieldScopeEditor: View {
    @Binding var sockets: [GeometryFieldSocket]
    @Binding var nodes: [GeometryFieldNode]
    let program: GeometryFieldProgram
    let group: String?
    let host: ObjectID
    let editor: DocumentEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Interface").font(.headline)
                Spacer()
                Menu("Add Socket") {
                    ForEach(FieldValueEditor.defaults, id: \.self) { value in
                        Button(value.fieldType?.rawValue ?? "Value") {
                            let id = "socket_" + UUID().uuidString.prefix(8)
                            sockets.append(.init(id: id, name: "Input", value: value))
                            nodes.append(.init(id, .input, key: id))
                        }
                    }
                }.fixedSize()
            }
            ForEach($sockets) { $socket in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField("Label", text: $socket.name)
                        Text(socket.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    FieldValueEditor(value: $socket.value)
                }.padding(.vertical, 2)
            }
            Divider()
            HStack {
                Text("Nodes").font(.headline)
                Spacer()
                Menu("Add Operation") {
                    ForEach(GeometryFieldOperation.allCases.filter { $0.category == nil }, id: \.self) { op in
                        Button(op.title) { add(op) }.disabled(group != nil && op == .simulationZone)
                    }
                    Divider()
                    ForEach(GeometryFieldOperation.Category.allCases, id: \.self) { category in
                        Menu(category.rawValue) {
                            ForEach(GeometryFieldOperation.allCases.filter { $0.category == category }, id: \.self) { op in
                                Button(op.title) { add(op) }
                            }
                        }
                    }
                }.fixedSize()
            }
            let types = try? program.nodeTypes(in: group)
            ForEach($nodes) { $item in
                DisclosureGroup {
                    FieldNodeControls(item: $item, program: program, scopeNodes: nodes, sockets: sockets, host: host, editor: editor)
                    Button("Remove Node", role: .destructive) { nodes.removeAll { $0.id == item.id } }
                } label: {
                    HStack {
                        Text(item.id).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(item.op.title).foregroundStyle(.secondary)
                        if let type = types?[item.id] { Text(type.rawValue).foregroundStyle(.tint) }
                    }.font(.caption.monospaced())
                }
                .padding(.vertical, 3)
            }
        }
    }

    private func add(_ op: GeometryFieldOperation) {
        let id = op.rawValue + "_" + UUID().uuidString.prefix(6)
        var node = GeometryFieldNode(id, op)
        switch op {
        case .input: node.key = sockets.first?.id
        case .group, .repeatZone, .simulationZone:
            node.key = program.groups.first(where: { $0.id != group })?.id
            if op == .repeatZone { node.iterations = 1 }
        case .constant: node.value = .float(1)
        case .sampleNearest: node.value = .string(FieldSurfaceAttribute.color.rawValue)
        case .attribute: node.key = nodes.first(where: { $0.op == .capture })?.key
        case .storedValue:
            node.value = .string(editor.storedValueNames(on: host).first ?? "Value")
            node.key = GeometryFieldType.float.rawValue
        default: break
        }
        nodes.append(node)
    }
}

private struct FieldNodeControls: View {
    @Binding var item: GeometryFieldNode
    let program: GeometryFieldProgram
    let scopeNodes: [GeometryFieldNode]
    let sockets: [GeometryFieldSocket]
    let host: ObjectID
    let editor: DocumentEditorState

    var body: some View {
        VStack(alignment: .leading) {
            if item.op.looksUpObject {
                GeometryValueControl(title: "Object", value: .string(item.key ?? ""), reference: .object, help: "The surface to read",
                                     identifier: "macpoly.fields.lookupObject", labelWidth: 70, host: host, editor: editor) { value, _ in
                    item.key = value.stringValue.flatMap { $0.isEmpty ? nil : $0 }
                }
            }
            switch item.op {
            case .mapRange:
                Picker("Steps", selection: Binding(get: { item.key ?? FieldEasing.linear.rawValue },
                                                   set: { item.key = $0 == FieldEasing.linear.rawValue ? nil : $0 })) {
                    Text("Linear").tag(FieldEasing.linear.rawValue)
                    Text("Smooth").tag(FieldEasing.smooth.rawValue)
                    Text("Smoother").tag(FieldEasing.smoother.rawValue)
                }.accessibilityIdentifier("macpoly.fields.easing")
            case .sampleNearest:
                Picker("Read", selection: Binding(get: { item.value?.stringValue ?? "" }, set: { item.value = .string($0) })) {
                    Text("Position").tag(FieldSurfaceAttribute.position.rawValue)
                    Text("Normal").tag(FieldSurfaceAttribute.normal.rawValue)
                    Text("UV").tag(FieldSurfaceAttribute.uv.rawValue)
                    Text("Mask").tag(FieldSurfaceAttribute.mask.rawValue)
                    Text("Color").tag(FieldSurfaceAttribute.color.rawValue)
                    Text("Material Slot").tag(FieldSurfaceAttribute.materialIndex.rawValue)
                }.accessibilityIdentifier("macpoly.fields.attribute")
            case .raycastPosition, .raycastNormal, .raycastDistance, .raycastHit:
                HStack {
                    Text("Longest")
                    TextField("Longest distance", value: Binding(get: { item.value?.floatValue }, set: { item.value = $0.flatMap { $0 > 0 ? .float($0) : nil } }),
                              format: .number, prompt: Text("No limit"))
                        .help("How far the ray reaches in meters. Leave it empty for no limit.")
                }
            case .input:
                Picker("Socket", selection: $item.key) {
                    Text("Choose").tag(String?.none)
                    ForEach(sockets) { socket in Text(socket.name).tag(Optional(socket.id)) }
                }
            case .capture:
                TextField("Attribute name (blank for anonymous)", text: Binding(
                    get: { item.key ?? "" }, set: { item.key = $0.isEmpty ? nil : $0 }))
                Picker("Capture on", selection: $item.domain) {
                    Text("Current domain").tag(GeometryFieldDomain?.none)
                    ForEach(GeometryFieldDomain.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
            case .storedValue:
                StoredValueNameField(title: "Name", name: item.value?.stringValue ?? "", names: editor.storedValueNames(on: host)) { item.value = .string($0) }
                Picker("Read as", selection: Binding(get: { item.key ?? GeometryFieldType.float.rawValue }, set: { item.key = $0 })) {
                    Text("Number").tag(GeometryFieldType.float.rawValue)
                    Text("Whole Number").tag(GeometryFieldType.int.rawValue)
                    Text("Yes or No").tag(GeometryFieldType.bool.rawValue)
                    Text("Vector").tag(GeometryFieldType.vec3.rawValue)
                    Text("Color").tag(GeometryFieldType.color.rawValue)
                }.accessibilityIdentifier("macpoly.fields.storedType")
            case .attribute:
                Picker("Attribute", selection: $item.key) {
                    Text("Choose").tag(String?.none)
                    ForEach(scopeNodes.filter { $0.op == .capture && $0.key != nil }) { source in
                        Text(source.key ?? source.id).tag(source.key)
                    }
                }
            case .constant:
                Menu("Type") {
                    ForEach(FieldValueEditor.defaults, id: \.self) { value in
                        Button(value.fieldType?.rawValue ?? "Value") { item.value = value }
                    }
                }
                FieldValueEditor(value: Binding(get: { item.value ?? .float(0) }, set: { item.value = $0 }))
            case .group, .repeatZone, .simulationZone:
                Picker("Body", selection: Binding(get: { item.key }, set: { key in
                    item.key = key
                    let ports = Set(item.inputSocketIDs(in: program))
                    item.inputs = item.inputs.filter { ports.contains($0.key) }
                })) {
                    Text("Choose").tag(String?.none)
                    ForEach(program.groups) { group in Text(group.name).tag(Optional(group.id)) }
                }
                if item.op == .repeatZone {
                    Stepper("Iterations \(item.iterations ?? 0)", value: Binding(
                        get: { item.iterations ?? 0 }, set: { item.iterations = $0 }), in: 0...4096)
                }
            default: EmptyView()
            }
            ForEach(item.inputSocketIDs(in: program), id: \.self) { port in
                Picker(port, selection: Binding(get: { item.inputs[port] }, set: { item.inputs[port] = $0 })) {
                    Text("Unlinked").tag(String?.none)
                    ForEach(scopeNodes.filter { $0.id != item.id }) { upstream in
                        Text(upstream.id).tag(Optional(upstream.id))
                    }
                }
            }
            if item.inputs.keys.contains(where: { ["a", "value", "initial"].contains($0) }) {
                Toggle("Mute", isOn: $item.muted)
            }
        }.padding(.vertical, 5)
    }
}

private struct FieldValueEditor: View {
    @Binding var value: NodeValue
    static let defaults: [NodeValue] = [.float(0), .int(0), .bool(false), .vec3(.zero), .color(.one)]

    @ViewBuilder
    var body: some View {
        switch value {
        case .bool:
            Toggle("Enabled", isOn: Binding(get: { value.boolValue == true }, set: { value = .bool($0) }))
        case .int:
            TextField("Integer", value: Binding(get: { value.intValue ?? 0 }, set: { value = .int($0) }), format: .number)
        case .float:
            TextField("Value", value: Binding(get: { value.floatValue ?? 0 }, set: { value = .float($0) }),
                      format: .number.precision(.fractionLength(0...8)))
        case .vec3:
            HStack {
                ForEach(0..<3, id: \.self) { index in
                    TextField(["X", "Y", "Z"][index], value: vector(index), format: .number)
                }
            }
        case .color:
            HStack {
                ForEach(0..<4, id: \.self) { index in
                    TextField(["R", "G", "B", "A"][index], value: vector(index), format: .number)
                }
            }
        case .string(let text): Text(text)
        }
    }

    private func vector(_ index: Int) -> Binding<Double> {
        Binding(get: { value.colorValue?[index] ?? (index < 3 ? value.vec3Value?[index] : nil) ?? 0 }, set: { number in
            if var rgba = value.colorValue { rgba[index] = number; value = .color(rgba) }
            if var xyz = value.vec3Value, index < 3 { xyz[index] = number; value = .vec3(xyz) }
        })
    }
}
