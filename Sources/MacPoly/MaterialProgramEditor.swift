import SwiftUI
import PolyCore
import PolyEvaluation

struct MaterialProgramEditor: View {
    @Bindable var editor: DocumentEditorState
    let material: MaterialResource
    let program: MaterialProgram
    @State private var preview: MaterialIR?
    @State private var message = ""
    @State private var source = ""
    @State private var editingSource = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(material.shaderGraph?.name ?? "Surface").font(.headline)
                    Text(program.baked ? "Maps connected" : "Reference preview").foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit program") { openSource() }
                }
                if let ir = preview {
                    HStack(spacing: 0) {
                        ForEach(0..<48, id: \.self) { i in
                            let sample = ir.evaluate(uv: SIMD2((Double(i) + 0.5) / 48, 0.5))
                            let c = sample.baseColor
                            let a = coverage(c.w)
                            Rectangle().fill(Color(.sRGBLinear, red: c.x, green: c.y, blue: c.z, opacity: a))
                                .background(i % 2 == 0 ? Color.white : Color.gray)
                        }
                    }
                    .frame(height: 32)
                    .accessibilityLabel("Linear base color and opacity at the middle UV row")
                    ForEach(ir.approximations, id: \.self) { Text($0).foregroundStyle(.orange) }
                }
                if !message.isEmpty { Text(message).foregroundStyle(.orange) }
                ForEach(program.groups.indices, id: \.self) { g in
                    GroupBox(program.groups[g].name + " · shared group") {
                        ForEach(program.groups[g].nodes.indices, id: \.self) { i in
                            nodeRow(program.groups[g].nodes[i], group: g, index: i)
                        }
                    }
                }
                GroupBox("Surface nodes") {
                    ForEach(program.nodes.indices, id: \.self) { i in
                        nodeRow(program.nodes[i], group: nil, index: i)
                    }
                }
            }.padding(14)
        }
        .font(.caption)
        .task(id: material) {
            do {
                preview = try await MaterialIR.compileAsync(material: material)
                message = ""
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
        .sheet(isPresented: $editingSource) {
            VStack(alignment: .leading) {
                Text("Typed material program").font(.headline)
                TextEditor(text: $source).font(.system(.body, design: .monospaced))
                Text(message).foregroundStyle(.orange)
                HStack {
                    Button("Cancel") { editingSource = false }
                    Spacer()
                    Button("Validate and apply") {
                        do {
                            let candidate = try JSONDecoder().decode(MaterialProgram.self, from: Data(source.utf8))
                            if apply(candidate) { editingSource = false }
                        } catch { message = error.localizedDescription }
                    }
                }
            }.padding().frame(width: 600, height: 460)
        }
    }

    private func coverage(_ alpha: Double) -> Double {
        switch material.alphaMode {
        case .opaque: 1
        case .mask(let cutoff): alpha >= cutoff ? 1 : 0
        case .blend: alpha
        }
    }

    private func openSource() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(program) {
            source = String(decoding: data, as: UTF8.self)
            editingSource = true
        }
    }

    private func nodeRow(_ node: MaterialNode, group: Int?, index: Int) -> some View {
        HStack {
            Text(node.id).bold().frame(width: 90, alignment: .leading)
            Text(node.op.rawValue).foregroundStyle(.secondary)
            Spacer()
            if case .float(let value) = node.value {
                TextField("Value", value: Binding(get: { value }, set: { number in
                    var copy = program
                    if let g = group { copy.groups[g].nodes[index].value = .float(number) }
                    else { copy.nodes[index].value = .float(number) }
                    _ = apply(copy)
                }), format: .number).frame(width: 78)
            }
            ForEach(node.inputs.keys.sorted(), id: \.self) { socket in
                Menu("\(socket) ← \(node.inputs[socket] ?? "")") {
                    ForEach(group.map { program.groups[$0].nodes } ?? program.nodes) { other in
                        if other.id != node.id {
                            Button(other.id) {
                                var copy = program
                                if let g = group { copy.groups[g].nodes[index].inputs[socket] = other.id }
                                else { copy.nodes[index].inputs[socket] = other.id }
                                _ = apply(copy)
                            }
                        }
                    }
                }
                .fixedSize()
            }
        }.controlSize(.small)
    }

    private func apply(_ candidate: MaterialProgram) -> Bool {
        var copy = candidate
        copy.baked = false
        do { _ = try copy.lower() }
        catch { message = error.localizedDescription; return false }
        var revised = material
        revised.shaderGraph?.program = copy
        return editor.commit(.updateMaterial(material: revised))
    }
}
