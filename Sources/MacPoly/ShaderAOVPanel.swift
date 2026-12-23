import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyMetal

struct ShaderAOVPanel: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ShaderAOV(name: "Paint", kind: .color, source: .baseColor)
    @State private var editing: String?
    @State private var message = ""
    @State private var worker: Task<Void,Error>?

    private var outputs: [ShaderAOV] { editor.committedSnapshot.shaderAOVs }
    private var materials: [MaterialResource] {
        editor.committedSnapshot.materials.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Shader AOVs", systemImage: "square.3.layers.3d").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("Name up to four extra EXR passes. A material filter writes zero elsewhere. Use color or mask inputs to read them in the compositor.")
                .foregroundStyle(.secondary)
            ForEach(outputs, id: \.name) { output in
                HStack {
                    Text(output.name).bold()
                    Text(output.kind == .color ? "RGBA" : "X").font(.caption.monospaced())
                    Text(output.nodeID ?? output.source.rawValue)
                    if let id = output.materialID { Text(materials.first { $0.id == id }?.name ?? "") }
                    Spacer()
                    Button("Edit") { draft = output; editing = output.name; message = "" }
                    Button("Remove") { apply(outputs.filter { $0.name != output.name }) }
                }
            }
            Divider()
            editForm
            if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
            Divider()
            HStack {
                Text("Current frame · CPU · \(editor.pathTracerSettings.samplesPerPixel) samples").font(.caption)
                Spacer()
                if let worker {
                    ProgressView().controlSize(.small)
                    Button("Cancel Render") { worker.cancel() }
                } else {
                    Button("Render Multilayer EXR…") { render() }
                        .disabled(outputs.isEmpty || editor.hasActivePreview || editor.requiresRepair)
                        .help("Render the saved passes at the selected frame size.")
                }
            }
        }
        .padding(20).frame(width: 600)
        .onDisappear { worker?.cancel() }
    }

    private var editForm: some View {
        Form {
            TextField("Name", text: $draft.name)
            Picker("Source", selection: $draft.source) {
                Text("Base color").tag(ShaderAOV.Source.baseColor)
                Text("Emission").tag(ShaderAOV.Source.emission)
                Text("Metallic").tag(ShaderAOV.Source.metallic)
                Text("Roughness").tag(ShaderAOV.Source.roughness)
                Text("Shader node").tag(ShaderAOV.Source.shaderNode)
            }
            Picker("Material", selection: $draft.materialID) {
                Text("All surfaces").tag(MaterialID?.none)
                ForEach(materials) { material in Text(material.name).tag(Optional(material.id)) }
            }
            if draft.source == .shaderNode {
                if let id = draft.materialID, let program = editor.committedSnapshot.materials[id]?.shaderGraph?.program {
                    Picker("Node", selection: $draft.nodeID) {
                        Text("Choose an output").tag(String?.none)
                        ForEach(program.nodes) { node in
                            Text("\(node.id) · \(node.op.rawValue)").tag(Optional(node.id))
                        }
                    }
                    Picker("Type", selection: $draft.kind) {
                        Text("Color").tag(ShaderAOV.Kind.color)
                        Text("Value").tag(ShaderAOV.Kind.value)
                    }.pickerStyle(.segmented)
                } else {
                    Text("Choose a material with a typed shader graph.").foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(editing == nil ? "Add Pass" : "Update Pass") {
                    var updated = outputs
                    var pass = draft
                    if pass.source != .shaderNode {
                        pass.kind = pass.source == .baseColor || pass.source == .emission ? .color : .value
                        pass.nodeID = nil
                    }
                    if let editing {
                        guard let i = updated.firstIndex(where: { $0.name == editing }) else {
                            message = "That pass was removed. Choose another pass."
                            return
                        }
                        updated[i] = pass
                    } else { updated.append(pass) }
                    apply(updated)
                }
                .buttonStyle(.studioPrimary)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("macpoly.shaderAOV.apply")
                .disabled(editing == nil && outputs.count >= ShaderAOV.limit)
                if editing != nil { Button("Cancel Edit") { reset() } }
                Button("Undo") { editor.performUndo(); reset() }.disabled(!editor.canUndo)
                Button("Redo") { editor.performRedo(); reset() }.disabled(!editor.canRedo)
            }
        }
        .disabled(worker != nil || editor.hasActivePreview || editor.requiresRepair)
    }

    private func reset() {
        editing = nil
        draft = ShaderAOV(name: "", kind: .color, source: .baseColor)
        message = ""
    }

    private func apply(_ list: [ShaderAOV]) {
        guard worker == nil else { return }
        guard editor.commit(.setShaderAOVs(list)) else {
            message = editor.statusBannerMessage ?? "Check pass name, type and material output."
            return
        }
        reset()
    }

    private func render() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "frame-\(editor.currentFrame).exr"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.pathExtension.lowercased() == "exr" else { message = "Use the .exr extension."; return }
        let saved = editor.committedSnapshot, frame = editor.currentFrame
        let clip = saved.renderSettings.activeClipID ?? editor.activeClip?.id
        let snapshot = saved.holdingCamera(saved.shotCamera(clipID: clip, frame: frame), clipID: clip)
        var request = editor.pathTracerSettings
        request.enableAOVExport = true
        let settings = request
        let task = Task.detached(priority: .userInitiated) {
            let plan = PathTraceTilePlan(width: snapshot.renderSettings.width, height: snapshot.renderSettings.height,
                                         tileSize: 128, transparentBackground: snapshot.environment.preset == .transparent)
            let packet = SceneEvaluator().evaluate(snapshot: snapshot, clipID: clip, frame: frame, quality: .full,
                                                   aspectRatio: Double(plan.width)/Double(plan.height))
            let writer = try EXRFilmWriter(url: url, width: plan.width, height: plan.height,
                                           metadata: packet.filmColor?.metadata ?? [:])
            let labels = FilmMatteManifest(packet: packet)
            let cpu = CPUPathTracer()
            let stop: @Sendable () -> Bool = { Task.isCancelled }
            func append(_ tile: PathTraceTile) throws {
                try writer.append(x: tile.x, y: tile.y, tile: tile.film(mattes: labels))
            }
            if settings.motionBlurShutter > 0 {
                _ = try TemporalTransport.render(snapshot: snapshot, clipID: clip, frame: frame, settings: settings,
                    plan: plan, backend: "cpu", isCancelled: stop, consume: append) { scene, batch, crop, deliver in
                    _ = try cpu.renderTiles(packet: scene, settings: batch, plan: crop, isCancelled: stop, consume: deliver)
                }
            } else {
                _ = try cpu.renderTiles(packet: packet, settings: settings, plan: plan, isCancelled: stop, consume: append)
            }
            try Task.checkCancellation()
            try writer.finish()
        }
        message = "Rendering saved passes for frame \(frame)…"
        worker = task
        Task {
            defer { worker = nil }
            do { try await task.value; message = "Saved \(url.lastPathComponent)." }
            catch is CancellationError { message = "Render canceled." }
            catch { message = error.localizedDescription }
        }
    }
}
