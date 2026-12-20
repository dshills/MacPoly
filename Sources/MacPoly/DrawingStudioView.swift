import AppKit
import SwiftUI
import UniformTypeIdentifiers
import PolyCore
import PolyMetal
import PolyExchange

struct DrawingStudioView: View {
    private enum Tool: String, CaseIterable { case pencil, line, move, erase }
    private let project: DrawingProjection?
    private let unproject: DrawingProjection?
    private let editor: DocumentEditorState?
    @Environment(\.dismiss) private var dismiss
    @State private var drawing: DrawingProject
    @State private var plate: LinearFilm?
    @State private var matte: LinearFilm?
    @State private var depth: LinearFilm?
    @State private var frame: Int
    @State private var selectedLayer = 0
    @State private var selectedMaterial = 0
    @State private var pressure = 1.0
    @State private var distance = 2.0
    @State private var world = false
    @State private var onion = false
    @State private var closed = false
    @State private var tool = Tool.pencil
    @State private var preview: NSImage?
    @State private var status = ""
    @State private var history = [DrawingProject]()
    @State private var future = [DrawingProject]()
    @State private var generation = 0

    init(plate: LinearFilm? = nil, matte: LinearFilm? = nil, frame: Int = 0,
         project: DrawingProjection? = nil, unproject: DrawingProjection? = nil,
         editor: DocumentEditorState? = nil) {
        self.editor = editor
        self.project = project
        self.unproject = unproject
        let settings = editor?.snapshot.renderSettings
        let width = plate?.width ?? settings?.width ?? 1920
        let height = plate?.height ?? settings?.height ?? 1080
        let rate = try! RationalRate(min(120,max(1,editor?.activeClip?.fps ?? 24)))
        let source = editor?.snapshot.drawing ?? DrawingProject(width: width,height: height,rate: rate,
            start: min(0,frame),end: max(239,frame))
        _drawing = State(initialValue: source)
        _frame = State(initialValue: min(source.end, max(source.start,frame)))
        _plate = State(initialValue: plate)
        _matte = State(initialValue: matte)
    }

    private var layer: Int { min(selectedLayer,drawing.layers.count-1) }
    private var material: Int { min(selectedMaterial,drawing.materials.count-1) }
    private var current: DrawingLayer { drawing.layers[layer] }
    private var pen: DrawingMaterial { drawing.materials[material] }
    private var size: CGSize { CGSize(width: drawing.width,height: drawing.height) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Drawing Studio").font(.title2.bold())
                Spacer()
                Menu("Open") {
                    Button("Drawing…") { openDrawing() }
                    Button("Add SVG Layers…") { addSVG() }
                        .accessibilityIdentifier("macpoly.drawing.addSVG")
                }
                Button("Save As…") { save() }
                Menu("Export") {
                    Button("SVG Frame…") { vectors(pdf: false) }
                        .accessibilityIdentifier("macpoly.drawing.svg")
                    Button("PDF Frame…") { vectors(pdf: true) }
                    Button("PDF Key Pages…") { vectors(pdf: true, keys: true) }
                        .accessibilityIdentifier("macpoly.drawing.pdf")
                    Divider()
                    Button("PNG…") { export(exr: false) }
                    Button("EXR with drawing pass…") { export(exr: true) }
                }
                if let editor {
                    Button("Apply to Document") {
                        if editor.commit(.setDrawing(drawing)) { dismiss() }
                        else { status = "The drawing could not be committed." }
                    }.keyboardShortcut(.defaultAction)
                }
                Button("Close") { dismiss() }
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading) {
                    HStack {
                        Picker("Tool", selection: $tool) {
                            ForEach(Tool.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden()
                        Button("Undo") { undo() }.disabled(history.isEmpty)
                        Button("Redo") { redo() }.disabled(future.isEmpty)
                    }
                    DrawingInput(size: size, preview: preview, color: nsColor(pen.color),
                                 width: pen.width, pressure: pressure, submit: submit)
                        .aspectRatio(size.width / size.height, contentMode: .fit)
                        .frame(maxWidth: .infinity,maxHeight: .infinity)
                        .background(.black.opacity(0.1))
                        .accessibilityLabel("Drawing canvas")
                    timeline
                    Text(status.isEmpty ? "Draw on the canvas. Move edits the nearest stroke on this exposure." : status)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        layers
                        Divider()
                        ink
                        Divider()
                        controls
                    }
                    .padding(.trailing,5)
                }.frame(width: 274)
            }
        }
        .padding(18)
        .frame(minWidth: 930, idealWidth: 1080, minHeight: 645, idealHeight: 735)
        .controlSize(.small)
        .task(id: generation) { await refresh() }
    }

    private var timeline: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("Frame", value: $frame, format: .number).frame(width: 115)
                    .onChange(of: frame) { _,value in
                        frame = min(drawing.end,max(drawing.start,value))
                        generation += 1
                    }
                if drawing.start < drawing.end {
                    Slider(value: Binding(get: { Double(frame) }, set: { frame = Int($0) }),
                           in: Double(drawing.start)...Double(drawing.end),step: 1)
                }
                Stepper("Frame", value: $frame, in: drawing.start...drawing.end).labelsHidden()
                Toggle("Onion skin",isOn: $onion).onChange(of: onion) { generation += 1 }
            }
            HStack {
                Button("New Key") { editKey { _ in } }
                Button("Blank") { editKey { $0.strokes.removeAll() } }
                Button("Delete Key") { editLayer { $0.exposures.removeAll { $0.frame == frame } } }
                Picker("Transition",selection: Binding(get: {
                    current.exposures.last { $0.frame <= frame }?.interpolation ?? .hold
                },set: { mode in editKey { $0.interpolation = mode } })) {
                    ForEach(DrawingInterpolation.allCases,id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
            }.disabled(current.locked)
            ScrollView(.horizontal) {
                HStack {
                    ForEach(current.exposures) { key in
                        Button("\(key.frame) · \(key.strokes.count)") { frame = key.frame }
                            .foregroundStyle(frame == key.frame ? Color.accentColor : Color.primary)
                    }
                }
            }.frame(height: 28)
        }
    }

    private var layers: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Layers").font(.headline)
            ForEach(drawing.layers.indices.reversed(), id: \.self) { index in
                let item = drawing.layers[index]
                HStack {
                    Button { selectedLayer = index } label: {
                        Label(item.name,systemImage: index == layer ? "circle.inset.filled" : "circle")
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { change { $0.layers[index].visible.toggle() } } label: {
                        Image(systemName: item.visible ? "eye" : "eye.slash")
                    }
                    Button { change { $0.layers[index].locked.toggle() } } label: {
                        Image(systemName: item.locked ? "lock" : "lock.open")
                    }
                }
            }
            HStack {
                Button("Add Layer") {
                    change { $0.layers.append(.init(name: "Layer \($0.layers.count+1)")) }
                    selectedLayer = drawing.layers.count-1
                }
                Button("Raise") {
                    let index = layer
                    change { $0.layers.swapAt(index,index+1) }
                    selectedLayer = index + 1
                }.disabled(layer+1 >= drawing.layers.count || current.locked)
                Button("Remove") {
                    let index = layer
                    change { $0.layers.remove(at: index) }
                    selectedLayer = max(0,index-1)
                }.disabled(drawing.layers.count == 1 || current.locked)
            }
            VStack {
                TextField("Layer name",text: layerValue(\.name))
                Slider(value: layerValue(\.opacity),in: 0...1) { Text("Opacity") }
                Picker("Matte",selection: layerValue(\.mask)) {
                    ForEach(DrawingMask.allCases,id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                Stepper("Smooth · \(current.effects.smoothing)",value: layerValue(\.effects.smoothing),in: 0...12)
                Slider(value: layerValue(\.effects.thickness),in: 0.1...4) { Text("Thickness") }
                Slider(value: layerValue(\.effects.trim),in: 0...1) { Text("Trim") }
            }.disabled(current.locked)
        }
    }

    private var ink: some View {
        VStack(alignment: .leading) {
            HStack {
                Picker("Material",selection: Binding(get: { material },set: { selectedMaterial = $0 })) {
                    ForEach(drawing.materials.indices,id: \.self) { i in Text(drawing.materials[i].name).tag(i) }
                }
                Button("Add") {
                    change { $0.materials.append(.init(name: "Ink \($0.materials.count + 1)")) }
                    selectedMaterial = drawing.materials.count - 1
                }
            }
            HStack {
                ColorPicker("Line",selection: color(fill: false))
                Toggle("Fill",isOn: Binding(get: { pen.fill != nil },set: { enabled in
                    change { $0.materials[material].fill = enabled ? [0.25,0.6,0.9,0.6] : nil }
                    if enabled { closed = true }
                }))
                if pen.fill != nil { ColorPicker("Fill",selection: color(fill: true)).labelsHidden() }
            }
            Toggle("Close pencil paths",isOn: $closed)
            Slider(value: Binding(get: { pen.width },set: { value in change { $0.materials[material].width = value } }),
                   in: 0...100) { Text("Width") }
            Slider(value: $pressure,in: 0.01...1) { Text("Mouse pressure") }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading) {
            Text("Placement").font(.headline)
            Toggle("Draw in world space",isOn: $world)
            TextField("Depth (m)",value: $distance,format: .number)
            Text("World points follow the camera. Load a matching Z pass for occlusion.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Plate…") { loadFilm(0) }
                Button("Matte…") { loadFilm(1) }
                Button("Depth…") { loadFilm(2) }
                Button("Clear") { plate = nil; matte = nil; depth = nil; generation += 1 }
            }
            Text("\(drawing.width) × \(drawing.height) · \(drawing.start)…\(drawing.end)")
                .font(.caption.monospacedDigit())
        }
    }

    private func layerValue<Value>(_ key: WritableKeyPath<DrawingLayer, Value>) -> Binding<Value> {
        Binding(get: { current[keyPath:key] }, set: { value in editLayer { $0[keyPath:key] = value } })
    }

    private var linearSpace: NSColorSpace {
        guard let cg = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let converted = NSColorSpace(cgColorSpace: cg) else { return .sRGB }
        return converted
    }

    private func nsColor(_ rgba: SIMD4<Float>) -> NSColor {
        NSColor(colorSpace: linearSpace, components: [
            CGFloat(rgba.x),CGFloat(rgba.y),CGFloat(rgba.z),CGFloat(rgba.w)
        ], count: 4)
    }

    private func color(fill: Bool) -> Binding<Color> {
        Binding(get: { Color(nsColor: nsColor(fill ? pen.fill ?? .zero : pen.color)) }, set: { value in
            guard let converted = NSColor(value).usingColorSpace(linearSpace) else { return }
            let c = SIMD4<Float>(Float(converted.redComponent), Float(converted.greenComponent),
                                 Float(converted.blueComponent), Float(converted.alphaComponent))
            change {
                if fill { $0.materials[material].fill = c }
                else { $0.materials[material].color = c }
            }
        })
    }

    private func change(_ work: (inout DrawingProject) throws -> Void) {
        do {
            var next = drawing
            try work(&next)
            try next.validate()
            if next == drawing { return }
            history.append(drawing)
            if history.count > 40 { history.removeFirst() }
            future.removeAll()
            drawing = next
            status = ""
            generation += 1
        } catch { status = error.localizedDescription }
    }

    private func undo() {
        if let previous = history.popLast() {
            future.append(drawing)
            drawing = previous
            generation += 1
        }
    }

    private func redo() {
        if let next = future.popLast() {
            history.append(drawing)
            drawing = next
            generation += 1
        }
    }

    private func editLayer(_ work: (inout DrawingLayer) throws -> Void) {
        guard !current.locked else { status = "Unlock this layer to edit."; return }
        change { try work(&$0.layers[layer]) }
    }

    private func editKey(_ work: (inout DrawingExposure) throws -> Void) {
        editLayer { item in
            let key = try item.expose(at: frame)
            try work(&item.exposures[key])
        }
    }

    private func camera(at target: Int? = nil) throws -> DrawingCamera {
        guard let editor else { throw DrawingError("Choose an active or tracked camera.") }
        let snapshot = editor.snapshot
        let tick = drawing.rate.ticks(at: Int64(target ?? frame))
        let packet = editor.evaluator.evaluate(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID,
            tick: tick, cameraObjectID: snapshot.renderSettings.activeCameraID,
            aspectRatio: Double(drawing.width)/Double(drawing.height))
        return DrawingCamera(packet.activeCamera, width: drawing.width, height: drawing.height)
    }

    private func projector(_ world: Bool) throws -> DrawingProjection? {
        guard world else { return nil }
        if let project { return project }
        let scene = try camera()
        return scene.project
    }

    private func unprojector() throws -> DrawingProjection {
        if let unproject { return unproject }
        let scene = try camera()
        return scene.unproject
    }

    private func submit(_ points: [DrawingPoint]) {
        guard let start = points.first, let last = points.last else { return }
        editKey { key in
            if tool == .erase || tool == .move {
                var nearest: Int?
                var shortest = Double.infinity
                let world = key.strokes.contains { $0.space == .world }
                let projection = try projector(world)
                for (i, stroke) in key.strokes.enumerated() {
                    for point in stroke.points {
                        let p = try stroke.space == .world ? projection!(point.position) : point.position
                        let distance = hypot(p.x-start.position.x,p.y-start.position.y)
                        if distance < shortest { nearest = i; shortest = distance }
                    }
                }
                guard let nearest else { throw DrawingError("No strokes on this exposure.") }
                if tool == .erase {
                    key.strokes.remove(at: nearest)
                } else {
                    var selected = key.strokes[nearest]
                    let shift = last.position - start.position
                    if selected.space == .world {
                        let lift = try unprojector()
                        for i in selected.points.indices {
                            let p = try projection!(selected.points[i].position)
                            selected.points[i].position = try lift(p + shift)
                        }
                    } else {
                        for i in selected.points.indices { selected.points[i].position += shift }
                    }
                    key.strokes[nearest] = selected
                }
            } else {
                var path = tool == .line ? [start,last] : points
                if world {
                    let lift = try unprojector()
                    for i in path.indices {
                        path[i].position.z = distance
                        path[i].position = try lift(path[i].position)
                    }
                }
                key.strokes.append(.init(material: pen.id,space: world ? .world : .screen,
                                          points: path,closed: closed && path.count >= 3))
            }
        }
    }

    private func render(_ includeOnion: Bool) throws -> LinearFilm {
        let projection = try projector(drawing.hasWorldStrokes)
        return try DrawingRenderer.render(drawing, frame: frame, plate: plate, matte: matte, depth: depth,
                                          project: projection, onion: includeOnion)
    }

    private func refresh() async {
        do {
            try await Task.sleep(for: .milliseconds(45))
            let film = try render(onion)
            let pixels = try await Task.detached(priority: .userInitiated) { try CompositeIO.png(film) }.value
            guard !Task.isCancelled else { return }
            preview = NSImage(data: pixels)
        } catch {
            guard !Task.isCancelled else { return }
            preview = nil
            status = error.localizedDescription
        }
    }

    private func loadFilm(_ kind: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, UTType(filenameExtension: "exr") ?? .image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let film = try CompositeIO.read(from: url)
            guard film.width == drawing.width, film.height == drawing.height else {
                throw DrawingError("Match this drawing's \(drawing.width) × \(drawing.height) dimensions.")
            }
            if kind == 0 { plate = film }
            if kind == 1 { matte = film }
            if kind == 2 { depth = film }
            status = ""
            generation += 1
        } catch { status = error.localizedDescription }
    }

    private func addSVG() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.svg]
        panel.message = "Fit SVG layers to this canvas as new keys at frame \(frame). Curves become editable points with round joins and caps."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let artwork = try DrawingVectors.readSVG(url)
            let next = try DrawingVectors.adding(artwork, to: drawing, at: frame)
            let firstLayer = drawing.layers.count, firstMaterial = drawing.materials.count
            change { $0 = next }
            selectedLayer = firstLayer
            selectedMaterial = firstMaterial
            status = "Added \(artwork.layers.count) SVG layers at frame \(frame)."
        } catch { status = error.localizedDescription }
    }

    private func vectors(pdf: Bool, keys: Bool = false) {
        let pages = keys ? Set(drawing.layers.filter(\.visible).flatMap { $0.exposures.map(\.frame) }).sorted() : [frame]
        guard (1...240).contains(pages.count) else {
            status = "PDF key pages require 1 to 240 distinct visible key frames."
            return
        }
        let panel = NSSavePanel()
        let stem = keys ? "Drawing-Keys" : "Drawing-\(frame)"
        panel.nameFieldStringValue = stem + (pdf ? ".pdf" : ".svg")
        panel.allowedContentTypes = [pdf ? .pdf : .svg]
        let scope = keys ? "\(pages.count) pages in key order" : "Frame \(frame)"
        panel.message = "\(scope). Visible drawing only. Camera and effects are baked, pressure becomes round segments, colours use 8-bit sRGB. Plates, depth and onion skins are excluded."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var cameraFrame: Int?
            var cached: DrawingProjection?
            let projection: DrawingVectors.Projection = { sample, point in
                if let project { return try project(point) }
                if cameraFrame != sample {
                    cached = try camera(at: sample).project
                    cameraFrame = sample
                }
                guard let cached else { throw DrawingError("Choose a camera for world strokes.") }
                return try cached(point)
            }
            let data = try pdf
                ? DrawingVectors.pdf(drawing, frames: pages, projection: projection)
                : DrawingVectors.svg(drawing, frame: frame, projection: projection)
            try DrawingVectors.publish(data, to: url, overwrite: true)
            status = "Exported \(scope) to \(url.lastPathComponent)"
        } catch { status = error.localizedDescription }
    }

    private func openDrawing() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mpdraw") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let loaded = try DrawingProject.load(url)
            drawing = loaded
            selectedLayer = 0
            selectedMaterial = 0
            frame = loaded.start
            history.removeAll()
            future.removeAll()
            generation += 1
        } catch { status = error.localizedDescription }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Overlay.mpdraw"
        panel.allowedContentTypes = [UTType(filenameExtension: "mpdraw") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try drawing.encoded().write(to: url,options: .atomic)
            status = "Saved \(url.lastPathComponent)"
        } catch { status = error.localizedDescription }
    }

    private func export(exr: Bool) {
        let panel = NSSavePanel()
        let suffix = exr ? "exr" : "png"
        panel.nameFieldStringValue = "Overlay-\(frame).\(suffix)"
        panel.allowedContentTypes = [UTType(filenameExtension: suffix) ?? .image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try CompositeIO.write(render(false), to: url)
            status = "Exported \(url.lastPathComponent)"
        } catch { status = error.localizedDescription }
    }
}

struct DrawingStudioButton: View {
    let editor: DocumentEditorState
    @State private var showing = false

    var body: some View {
        HStack {
            Button("Drawing Studio…") { showing = true }
                .accessibilityIdentifier("macpoly.drawing.studio")
                .sheet(isPresented: $showing) { DrawingStudioView(frame: editor.currentFrame, editor: editor) }
            if let project = editor.snapshot.drawing {
                Text("\(project.layers.count) layers · \(project.width) × \(project.height)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Remove Drawing") { _ = editor.commit(.setDrawing(nil)) }
            }
        }
    }
}
