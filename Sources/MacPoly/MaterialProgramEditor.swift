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
                if program.containsPortal {
                    Text("Ray Portal · Path tracing only · Up to 8 crossings")
                        .font(.headline)
                    Text("Exit = hit × scale + offset in world meters. Zero direction preserves the incoming ray. Tint uses linear RGB.")
                        .foregroundStyle(.secondary)
                }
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
            if program.containsPortal && node.op == .constant {
                if case .vec3(let xyz) = node.value {
                    components(node, xyz, group: group, index: index)
                } else if case .color(let rgba) = node.value {
                    components(node, [rgba.x, rgba.y, rgba.z], alpha: rgba.w, group: group, index: index)
                }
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

    private func components(_ node: MaterialNode, _ value: SIMD3<Double>, alpha: Double? = nil,
                            group: Int?, index: Int) -> some View {
        func set(_ next: SIMD3<Double>) {
            var copy = program
            let updated: NodeValue = alpha.map { .color(SIMD4(next, $0)) } ?? .vec3(next)
            if let g = group { copy.groups[g].nodes[index].value = updated }
            else { copy.nodes[index].value = updated }
            _ = apply(copy)
        }
        return HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                let axis = (alpha == nil ? ["X", "Y", "Z"] : ["R", "G", "B"])[i]
                Text(axis)
                TextField(axis, value: Binding(get: { value[i] }, set: { number in
                    var updated = value
                    updated[i] = number
                    set(updated)
                }), format: .number).frame(width: 64).accessibilityLabel(node.id + " " + axis)
            }
            if node.id == "scale" {
                Button("Fixed") { set(.zero) }
                Button("Relative") { set(.one) }
            } else if node.id == "direction" {
                Button("Keep incoming") { set(.zero) }
            }
        }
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
