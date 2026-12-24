import PolyCore
import SwiftUI
import simd

/// Live previews for the mesh tools. Values can be dragged in the canvas, typed,
/// or set in the inspector, and Tab moves on to the next value.
extension DocumentEditorState {
    public func beginMeshTool(_ tool: MeshTool, values: MeshToolValues? = nil) {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        if let reason = tool.refusal(selection) { reportTransientError(reason); return }
        guard personMayEdit(), tool.keepsFaces || mayChangeFaces(), case .success = history.beginPreview(label: tool.title) else { return }
        var values = values ?? snapshot.startingValues(tool, for: selection)
        if tool == .rip, let pointer = hoverPoint {
            prepareRipSides()
            values = ripValues(values, toward: pointer, by: nil)
        }
        modalSession = .tool(tool, values: values, field: 0)
        updateMeshTool(values)
    }

    public func updateMeshTool(_ values: MeshToolValues) {
        guard case .tool(let tool, _, let field) = modalSession else { return }
        bevelInput = ""
        modalSession = .tool(tool, values: values, field: field)
        previewMeshEdit(.tool(tool, values))
    }

    public func setMeshToolValue(_ parameter: MeshToolParameter, _ value: Double) {
        guard case .tool(let tool, var values, _) = modalSession else { return }
        values[parameter] = isRipDistance(tool, parameter) ? ripDistance(value, side: values[parameter] < 0 ? -1 : 1) : value
        updateMeshTool(values)
    }

    /// The value that dragging and typing change.
    public var meshToolField: MeshToolParameter? {
        guard case .tool(let tool, _, let field) = modalSession else { return nil }
        let fields = tool.parameters.filter(\.isContinuous)
        return fields.isEmpty ? nil : fields[field % fields.count]
    }

    public func dragMeshTool(from start: MeshToolValues, pixels: Double, down: Double = 0, fine: Bool) {
        guard let parameter = meshToolField else { return }
        if case .tool(.rip, _, _) = modalSession, !ripSides.isEmpty {
            // The gap follows the pointer in any direction.
            guard hypot(pixels, down) > 3 else { return }
            updateMeshTool(ripValues(start, along: SIMD2(pixels, down), by: hypot(pixels, down) * editorCamera.distance * (fine ? 0.0001 : 0.001)))
            return
        }
        let step: Double
        switch parameter.kind {
        case .length: step = editorCamera.distance * 0.0005
        case .degrees: step = 0.25
        default: step = 0.004
        }
        var values = start
        values[parameter] = start[parameter] + pixels * step * (fine ? 0.1 : 1)
        updateMeshTool(values)
    }

    /// Returns true when the key belongs to the tool.
    public func meshToolKey(_ characters: String, isDelete: Bool, isTab: Bool) -> Bool {
        guard case .tool(let tool, let values, let field) = modalSession else { return false }
        if isTab {
            bevelInput = ""
            modalSession = .tool(tool, values: values, field: field + 1)
            return true
        }
        if characters == "[" || characters == "]" {
            if let count = tool.parameters.first(where: { if case .count = $0.kind { true } else { false } }) {
                setMeshToolValue(count, values[count] + (characters == "]" ? 1 : -1))
            }
            return true
        }
        guard let parameter = meshToolField else { return true }
        var text = bevelInput
        if isDelete { text = String(text.dropLast()) }
        else if let next = characters.first, "0123456789.-cm".contains(next), text.count < 32 { text.append(next) }
        else { return true }
        // The side stays the same from the first key on, also after a minus sign.
        if bevelInput.isEmpty { typingSide = values[parameter] < 0 ? -1 : 1 }
        let typed: Double?
        if case .length = parameter.kind { typed = LengthUnit.parse(text, defaultUnit: snapshot.displayUnit) } else { typed = Double(text) }
        guard let typed, typed.isFinite, parameter.clamped(typed) == typed else {
            bevelInput = text
            editPreviewError = typed == nil ? "Type a number for \(parameter.title), or drag to adjust it." : "\(parameter.title) cannot be \(text)."
            statusBannerMessage = editPreviewError
            history.invalidatePreviewResult(for: history.request)
            reevaluateScene()
            return true
        }
        if isRipDistance(tool, parameter) {
            var next = values
            next[parameter] = ripDistance(typed, side: typingSide)
            updateMeshTool(next)
        } else { setMeshToolValue(parameter, typed) }
        bevelInput = text
        return true
    }

    func meshToolSummary(_ tool: MeshTool, _ values: MeshToolValues) -> String {
        let shown = shownParameters(tool).filter { $0.kind != .flag }.map { parameter in
            let typing = parameter == meshToolField && !bevelInput.isEmpty
            return "\(parameter.title) \(typing ? bevelInput : parameter.text(shownValue(tool, parameter, values), unit: snapshot.displayUnit))"
        }
        return shown.isEmpty ? tool.summary : shown.joined(separator: " · ")
    }

    /// A rip can open to either side. The sign only says which, so people see the plain distance.
    func shownValue(_ tool: MeshTool, _ parameter: MeshToolParameter, _ values: MeshToolValues) -> Double {
        isRipDistance(tool, parameter) ? abs(values[parameter]) : values[parameter]
    }

    private func isRipDistance(_ tool: MeshTool, _ parameter: MeshToolParameter) -> Bool { tool == .rip && parameter.id == "distance" }

    /// A distance on the side the rip is on, or on the other one below zero. It is never quite zero, which would forget the side.
    private func ripDistance(_ value: Double, side: Double) -> Double { side * (value < 0 ? min(value, -1e-6) : max(value, 1e-6)) }

    /// The values that change something for this selection. A line of edges can only open one way.
    func shownParameters(_ tool: MeshTool) -> [MeshToolParameter] {
        tool.parameters.filter { tool != .rip || $0.id != "direction" || history.currentSelection.domain == .vertex }
    }
}

/// A way to open the surface, and where on screen it moves the torn side.
struct RipSide {
    let direction: Int, sign: Double
    let toward: SIMD2<Double>
}

extension DocumentEditorState {
    private func screenPoint(_ place: SIMD3<Double>) -> SIMD2<Double>? {
        guard let camera = currentPacket?.activeCamera else { return nil }
        let clip = camera.viewProjMatrix * SIMD4(place, 1)
        guard clip.w > 1e-9 else { return nil }
        return SIMD2((clip.x / clip.w + 1) / 2 * Double(viewportSizePoints.width), (1 - clip.y / clip.w) / 2 * Double(viewportSizePoints.height))
    }

    /// The selection as it was before the preview.
    private var ripSource: (mesh: MeshHandle, domain: ComponentDomain, ids: [UInt64], world: simd_double4x4)? {
        let base = history.currentSelection, scene = history.committedSnapshot
        guard base.mode == .edit, let id = base.activeObjectID, let data = scene.objects[id]?.kind.meshData, let mesh = scene.meshes[data.meshID] else { return nil }
        let ids = base.components(for: id)[base.domain].sorted()
        return ids.isEmpty ? nil : (mesh, base.domain, ids, scene.worldMatrix(objectID: id))
    }

    /// Tries every way to open the selection once, before a drag chooses between them.
    func prepareRipSides() {
        ripSides = []
        guard case .tool(.rip, _, _)? = modalSession ?? .tool(.rip, values: .init(), field: 0),
              let (mesh, domain, ids, world) = ripSource, mesh.vertexCount < 200_000 else { return }
        let nudge = max(1e-4, simd_length(mesh.bounds.max - mesh.bounds.min) * 1e-3)
        let before = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) })
        let places = Set(before.values)
        for direction in 0..<(domain == .vertex ? 6 : 1) { for sign in [1.0, -1.0] {
            let values = MeshToolValues(["distance": sign * nudge, "direction": Double(direction)])
            guard let torn = try? MeshTool.rip.run(on: mesh, domain: domain, ids: ids, values: values).result.mesh else { continue }
            let moved = torn.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }.filter { !places.contains($0) }
            guard !moved.isEmpty else { continue }
            let still = moved.compactMap { place in places.min { simd_distance_squared($0, place) < simd_distance_squared($1, place) } }
            let a = still.reduce(.zero, +) / Double(still.count), b = moved.reduce(.zero, +) / Double(moved.count)
            guard let from = screenPoint(world.transformPoint(a)), let to = screenPoint(world.transformPoint(a + (b - a) * 100)), simd_distance(from, to) > 1e-6 else { continue }
            ripSides.append(RipSide(direction: direction, sign: sign, toward: simd_normalize(to - from)))
        } }
    }

    /// Opens the side that the pointer is on.
    func ripValues(_ values: MeshToolValues, toward pointer: CGPoint, by amount: Double?) -> MeshToolValues {
        guard let (mesh, domain, ids, world) = ripSource, let vertices = try? mesh.convertSelection(from: MeshDomain(componentDomain: domain), ids: ids, to: .vertex).get() else { return values }
        let places = vertices.compactMap { mesh.findVertex(id: $0)?.position }.map { SIMD3($0.x, $0.y, $0.z) }
        guard !places.isEmpty, let center = screenPoint(world.transformPoint(places.reduce(.zero, +) / Double(places.count))) else { return values }
        return ripValues(values, along: SIMD2(Double(pointer.x), Double(pointer.y)) - center, by: amount)
    }

    func ripValues(_ values: MeshToolValues, along way: SIMD2<Double>, by amount: Double?) -> MeshToolValues {
        guard simd_length(way) > 1e-6, let distance = MeshTool.rip.parameter("distance"), let direction = MeshTool.rip.parameter("direction") else { return values }
        // Between ways that fit about as well, the straightest line wins.
        func fit(_ side: RipSide) -> Double { simd_dot(side.toward, simd_normalize(way)) - 0.05 * Double(side.direction) }
        guard let best = ripSides.max(by: { fit($0) < fit($1) }) else { return values }
        var next = values
        next[direction] = Double(best.direction)
        next[distance] = best.sign * max(1e-6, amount ?? abs(values[distance]))
        return next
    }
}

/// Inspector controls for the values of one tool.
struct MeshToolControls: View {
    let editor: DocumentEditorState
    let tool: MeshTool
    let values: MeshToolValues

    var body: some View {
        Text(tool.summary).font(.caption).foregroundStyle(.secondary)
        ForEach(editor.shownParameters(tool)) { control($0).help($0.help).accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.meshTool.\($0.id)") }
        if tool.parameters.contains(where: \.isContinuous) {
            Text("Drag in the canvas or type a value. Tab moves to the next value.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func binding(_ parameter: MeshToolParameter) -> Binding<Double> {
        Binding(get: { editor.shownValue(tool, parameter, values) }, set: { editor.setMeshToolValue(parameter, $0) })
    }

    @ViewBuilder
    private func control(_ parameter: MeshToolParameter) -> some View {
        let value = binding(parameter)
        switch parameter.kind {
        case .length(let range):
            let unit = editor.snapshot.displayUnit, reach = max(0.5, abs(values[parameter]))
            slider("\(parameter.title) (\(unit.symbol))",
                   Binding(get: { unit.fromMeters(value.wrappedValue) }, set: { value.wrappedValue = unit.toMeters($0) }),
                   in: unit.fromMeters(tool == .rip ? 0 : max(range.lowerBound, -reach))...unit.fromMeters(reach), id: parameter.id)
        case .degrees(let range): slider("\(parameter.title) (°)", value, in: range, id: parameter.id)
        case .fraction: slider(parameter.title, value, in: 0...1, id: parameter.id)
        case .count(let range):
            Stepper("\(parameter.title): \(Int(values[parameter]))", value: value, in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
        case .flag:
            Toggle(parameter.title, isOn: Binding(get: { value.wrappedValue != 0 }, set: { value.wrappedValue = $0 ? 1 : 0 }))
        case .choice(let names):
            Picker(parameter.title, selection: value) {
                ForEach(Array(names.enumerated()), id: \.offset) { Text($0.element).tag(Double($0.offset)) }
            }
        }
    }

    private func slider(_ title: String, _ value: Binding<Double>, in range: ClosedRange<Double>, id: String) -> some View {
        HStack {
            Text(title).lineLimit(1).fixedSize()
            Slider(value: value, in: range).accessibilityLabel(title)
            TextField(title, value: value, format: .number.precision(.fractionLength(0...5)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 72)
                .accessibilityLabel(title)
                .accessibilityIdentifier("macpoly.meshTool.\(id).value")
        }
    }
}

extension DocumentEditorState {
    /// The one value that the drag changes, or nil to show them all.
    func pointerReadout(_ session: ModalToolSession) -> String? {
        switch session {
        case .tool(let tool, let values, _): return meshToolField.map { "\($0.title) \($0.text(shownValue(tool, $0, values), unit: snapshot.displayUnit))" }
        case .bevel(_, _, let width, _): return "Width \(snapshot.displayUnit.format(width))"
        default: return nil
        }
    }
}

/// The dragged value beside the pointer. It moves to the other side near the edge of the view.
struct ToolPointerReadout: View {
    let text: String
    let pointer: CGPoint
    let area: CGSize

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .padding(.horizontal, 9).padding(.vertical, 5)
            .studioGlassPanel(cornerRadius: 8)
            .fixedSize()
            .frame(width: 0, height: 0, alignment: pointer.x > area.width - 220 ? .trailing : .leading)
            .position(x: pointer.x + (pointer.x > area.width - 220 ? -18 : 18), y: max(20, pointer.y - 24))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
