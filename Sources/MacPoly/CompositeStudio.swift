import AppKit
import PolyCore
import PolyMetal
import SwiftUI
import UniformTypeIdentifiers

/// File access stays local to this sheet. The document records logical source labels.
struct CompositeStudio: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var graph: CompositeGraph
    @State private var files: [CompositeInput: URL] = [:]
    @State private var frame = 0
    @State private var output: String
    @State private var preview: NSImage?
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    @State private var processor: CompositeProcessor?
    @State private var selected: NodeID?
    @State private var operation = ""

    init(editor: DocumentEditorState) {
        self.editor = editor
        let s = editor.snapshot.renderSettings
        let value = editor.snapshot.compositeGraph ?? CompositeGraph.shot(canvas: .init(width: s.width, height: s.height))
        _graph = State(initialValue: value)
        _output = State(initialValue: value.outputs.first?.name ?? "")
    }

    private var sources: [CompositeInput] {
        var seen = Set<CompositeInput>()
        return graph.inputs.map { CompositeInput($0.source, frameOffset: $0.frameOffset) }
            .filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Linear compositor").font(.title2.bold())
                Spacer()
                Menu("Graph") {
                    Button("Two scenes and plate") { replace(.shot(canvas: graph.canvas)) }
                    Button("Denoise image") { replace(.denoising(canvas: graph.canvas)) }
                    Button("Denoise with render passes") {
                        replace(.denoising(canvas: graph.canvas, guidance: .both))
                    }
                    Button("Studio grade") { replace(.legacy(.studioDefault, canvas: graph.canvas)) }
                    Divider()
                    Button("Import graph…", action: load)
                    Button("Export graph…", action: save)
                }
                Button("Save to scene") {
                    if editor.commit(.setCompositeGraph(graph)) { status = "Saved to the scene." }
                }
                .disabled(editor.snapshot.isReadOnly || editor.snapshot.compositeGraph == graph)
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Sources · \(graph.canvas.width) × \(graph.canvas.height)").font(.headline)
                        ForEach(sources, id: \.self) { key in
                            VStack(alignment: .leading) {
                                Text(key.source + (key.frameOffset == 0 ? "" : " · offset \(key.frameOffset)"))
                                Button(files[key]?.lastPathComponent ?? "Choose EXR or image…") { choose(key) }
                                    .lineLimit(1).truncationMode(.middle)
                                Text(graph.inputs.filter { $0.source == key.source && $0.frameOffset == key.frameOffset }
                                    .map { "\($0.layer).\($0.pass)" }.joined(separator: ", "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                        Text("Operations").font(.headline)
                        ForEach(graph.nodes) { node in
                            Button {
                                select(node)
                            } label: {
                                HStack {
                                    Image(systemName: node.id == selected ? "circle.inset.filled" : "circle")
                                    Text(node.name.isEmpty ? "Operation" : node.name)
                                }
                            }.buttonStyle(.plain)
                        }
                        if let node = graph.nodes.first(where: { $0.id == selected }) { inspector(node) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }.frame(minWidth: 230, idealWidth: 265, maxWidth: 340)
                VStack {
                    ZStack {
                        Color.black
                        if let preview {
                            Image(nsImage: preview).resizable().aspectRatio(contentMode: .fit)
                        } else {
                            Text("Select source images and preview an output.").foregroundStyle(.white)
                        }
                    }
                    HStack {
                        Stepper("Frame \(frame)", value: $frame, in: -100_000...100_000)
                        Picker("Output", selection: $output) {
                            ForEach(graph.outputs, id: \.name) { Text($0.name).tag($0.name) }
                        }
                        Button("Preview") { render() }.keyboardShortcut(.return)
                        Button("Export…") { export() }
                    }
                }.padding(.leading, 10)
            }.disabled(task != nil)
            HStack {
                Text(status).font(.callout).textSelection(.enabled).lineLimit(3)
                Spacer()
                if task != nil {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { task?.cancel() }
                }
            }
        }.padding(18).frame(minWidth: 880, idealWidth: 1024, minHeight: 630)
            .onDisappear { task?.cancel() }
            .onChange(of: frame) { preview = nil }
            .onChange(of: output) { preview = nil }
    }

    private func select(_ node: CompositeNode) {
        selected = node.id
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        operation = (try? String(decoding: encoder.encode(node.operation), as: UTF8.self)) ?? ""
    }

    @ViewBuilder private func inspector(_ node: CompositeNode) -> some View {
        Divider()
        Text(node.name.isEmpty ? "Parameters" : node.name).font(.headline)
        ForEach(graph.links.filter { $0.toNodeID == node.id }) { link in
            if let current = graph.nodes.first(where: { $0.id == link.fromNodeID }) {
                Picker(link.toSocket, selection: Binding(get: { current.id }, set: { source in
                    var draft = graph
                    guard let index = draft.links.firstIndex(where: { $0.id == link.id }) else { return }
                    draft.links[index].fromNodeID = source
                    apply(draft, selecting: node.id)
                })) {
                    ForEach(graph.nodes.filter { $0.operation.socket == current.operation.socket && $0.id != node.id }) {
                        Text($0.name.isEmpty ? "Unnamed" : $0.name).tag($0.id)
                    }
                }
            }
        }
        switch node.operation {
        case .denoise(let radius, let strength, let guidance):
            denoiseControls(node, radius: radius, strength: strength, guidance: guidance)
        case .blur(let r, let edge):
            Stepper("Blur radius · \(r) px", value: Binding(get: { r }, set: {
                change(node.id, to: .blur(radius: $0, edge: edge))
            }), in: 0...256)
        case .exposure(let ev):
            Stepper("Exposure · \(ev, specifier: "%.2f") EV", value: Binding(get: { ev }, set: {
                change(node.id, to: .exposure(stops: $0))
            }), in: -32...32, step: 0.25)
        case .ellipse(let c, let r, let f, let v):
            Stepper("Feather · \(f, specifier: "%.2f")", value: Binding(get: { f }, set: {
                change(node.id, to: .ellipse(center: c, radii: r, feather: $0, velocity: v))
            }), in: 0...1, step: 0.01)
            Stepper("Drift X · \(v.x, specifier: "%.1f") px/frame", value: Binding(get: { v.x }, set: {
                change(node.id, to: .ellipse(center: c, radii: r, feather: f, velocity: [$0,v.y]))
            }), in: -1024...1024, step: 0.1)
        default: EmptyView()
        }
        if node.operation.socket == .color {
            Menu("Insert after this node") {
                Button("Exposure") { insert(.exposure(stops: 0), "Exposure", after: node) }
                Button("Denoise") {
                    insert(.denoise(radius: 2, strength: 1, guidance: .image), "Denoise", after: node)
                }
                Button("Blur") { insert(.blur(radius: 2, edge: .clamp), "Blur", after: node) }
                Button("Glare") { insert(.glare(radius: 6, threshold: 1, intensity: 0.2), "Glare", after: node) }
                Button("Grade") { insert(.grade(gain: .one, offset: .zero, saturation: 1), "Grade", after: node) }
            }
            if (node.operation.ports.count == 1 || isDenoise(node)), node.operation.ports.first?.socket == .color,
               let source = graph.links.first(where: { $0.toNodeID == node.id && $0.toSocket == "Image" })?.fromNodeID {
                Button("Remove operation") {
                    var draft = graph
                    if isDenoise(node) {
                        do { try draft.setDenoiseGuidance(.image, on: node.id, source: .init("Render")) }
                        catch { status = error.localizedDescription; return }
                    }
                    draft.nodes.removeAll { $0.id == node.id }
                    draft.links.removeAll { $0.toNodeID == node.id }
                    redirect(&draft, from: node.id, to: source)
                    apply(draft, selecting: source)
                }
            }
        }
        DisclosureGroup("All parameters") {
            TextEditor(text: $operation).font(.system(.caption, design: .monospaced))
                .frame(minHeight: 150).border(.secondary.opacity(0.3))
            Button("Validate and update", action: update)
        }
    }

    private func isDenoise(_ node: CompositeNode) -> Bool {
        if case .denoise = node.operation { return true }
        return false
    }

    @ViewBuilder private func denoiseControls(_ node: CompositeNode, radius: Int, strength: Float,
                                             guidance: CompositeGuidance) -> some View {
        Stepper("Radius · \(radius) px", value: Binding(get: { radius }, set: {
            change(node.id, to: .denoise(radius: $0, strength: strength, guidance: guidance))
        }), in: 1...8)
        Stepper("Strength · \(Int((strength * 100).rounded()))%", value: Binding(get: { strength }, set: {
            change(node.id, to: .denoise(radius: radius, strength: $0, guidance: guidance))
        }), in: 0...1, step: 0.05)
        Menu("Guide passes") {
            Button("Image only") { setGuides(.image, on: node, source: .init("Render")) }
            ForEach(graph.nodes) { input in
                if case .input(let ref) = input.operation, ref.socket == .color {
                    Section("\(ref.source) · \(ref.layer) · offset \(ref.frameOffset)") {
                        Button("Albedo") { setGuides(.albedo, on: node, source: ref) }
                        Button("Normal") { setGuides(.normal, on: node, source: ref) }
                        Button("Albedo and normal") { setGuides(.both, on: node, source: ref) }
                        Button("Albedo, normal and isolated highlight removal") {
                            setGuides(.suppressOutliers, on: node, source: ref)
                        }
                    }
                }
            }
        }
        if guidance == .suppressOutliers {
            Text("Isolated highlight removal can soften a bright point on an otherwise uniform surface.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Text(guidance == .image
             ? "Image only. Choose passes from a linear EXR to protect material edges and surface detail."
             : "The selected passes must be present in the source EXR. Choose Image only for ordinary images.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func setGuides(_ guidance: CompositeGuidance, on node: CompositeNode, source: CompositeReference) {
        do {
            var draft = graph
            try draft.setDenoiseGuidance(guidance, on: node.id, source: source)
            apply(draft, selecting: node.id)
        } catch { status = error.localizedDescription }
    }

    private func redirect(_ draft: inout CompositeGraph, from: NodeID, to: NodeID) {
        for i in draft.links.indices where draft.links[i].fromNodeID == from { draft.links[i].fromNodeID = to }
        for i in draft.outputs.indices where draft.outputs[i].node == from { draft.outputs[i].node = to }
    }

    private func insert(_ op: CompositeOperation, _ name: String, after source: CompositeNode) {
        var draft = graph
        let extra = CompositeNode(op, name: name)
        draft.nodes.append(extra)
        redirect(&draft, from: source.id, to: extra.id)
        draft.links.append(source.link(to: extra))
        apply(draft, selecting: extra.id)
    }

    private func change(_ id: NodeID, to value: CompositeOperation) {
        guard let i = graph.nodes.firstIndex(where: { $0.id == id }) else { return }
        var draft = graph
        draft.nodes[i].operation = value
        apply(draft, selecting: id)
    }

    private func apply(_ draft: CompositeGraph, selecting id: NodeID) {
        do {
            try draft.validate()
            graph = draft
            preview = nil
            if let node = graph.nodes.first(where: { $0.id == id }) { select(node) }
            status = "Updated the draft. Save to scene to keep your edits."
        } catch { status = error.localizedDescription }
    }

    private func update() {
        guard let index = graph.nodes.firstIndex(where: { $0.id == selected }) else { return }
        do {
            var next = graph
            next.nodes[index].operation = try JSONDecoder().decode(CompositeOperation.self, from: Data(operation.utf8))
            try next.validate()
            graph = next
            preview = nil
            status = "Updated the draft. Save to scene to keep your edits."
        } catch { status = error.localizedDescription }
    }

    private func replace(_ next: CompositeGraph) {
        graph = next
        selected = nil
        if let denoise = next.nodes.first(where: isDenoise) { select(denoise) }
        output = next.outputs.first?.name ?? ""
        preview = nil
        status = ""
    }

    private func choose(_ key: CompositeInput) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.message = "Select a file for \(key.source)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        files[key] = url
        preview = nil
    }

    private func load() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let next = try JSONDecoder().decode(CompositeGraph.self, from: Data(contentsOf: url))
            try next.validate()
            replace(next)
        } catch { status = error.localizedDescription }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Shot.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try graph.encoded().write(to: url, options: .atomic) }
        catch { status = error.localizedDescription }
    }

    private func export() {
        let panel = NSSavePanel()
        let ext = graph.outputs.first(where: { $0.name == output })?.format == .exr ? "exr" : "png"
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.nameFieldStringValue = "\(output).\(ext)"
        if panel.runModal() == .OK, let url = panel.url { render(to: url) }
    }

    private func render(to url: URL? = nil) {
        guard task == nil else { return }
        if let missing = sources.first(where: { files[$0] == nil }) {
            status = "Choose a file for \(missing.source)."
            return
        }
        let bindings = files.filter { sources.contains($0.key) }
        let color = editor.snapshot.filmColor
        status = "Processing frame \(frame)…"
        let worker = Task.detached(priority: .userInitiated) { [graph, processor, frame, output] in
            let engine = processor ?? CompositeProcessor(kernel: try? MetalCompositeKernel())
            let inputs = try bindings.mapValues { try CompositeIO.read(from: $0) }
            let results = try engine.render(graph: graph, frame: frame, inputs: inputs, cancelled: { Task.isCancelled })
            guard let film = results[output] else { throw CompositeError("Missing output.") }
            try Task.checkCancellation()
            let png = try CompositeIO.png(film, color: color)
            try Task.checkCancellation()
            if let url { try CompositeIO.write(film, to: url, color: color) }
            return (engine, png)
        }
        task = Task {
            defer { task = nil }
            do {
                let (engine, png) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                processor = engine
                preview = NSImage(data: png)
                let s = engine.statistics
                status = "\(url?.lastPathComponent ?? output) · \(s.gpuTiles) Metal tiles · \(s.reusedTiles) reused"
            } catch { status = Task.isCancelled ? "Cancelled." : error.localizedDescription }
        }
    }
}
