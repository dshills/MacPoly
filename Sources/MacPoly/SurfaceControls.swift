import PolyCore
import SwiftUI
import simd

/// Shapes a smooth surface by its control points. Drag points in the picture or type exact values.
struct SurfaceControls: View {
    @Binding var surface: SurfaceSource
    let unit: LengthUnit
    @State private var chosen: Set<Int> = []
    @State private var axis = SurfaceDirection.u
    @State private var message: String?

    var body: some View {
        Section {
            SurfacePicture(surface: $surface, chosen: $chosen)
                .frame(height: 230)
                .listRowInsets(EdgeInsets())
            Text(chosen.isEmpty ? "Drag a point to shape the surface. Drag beside the points to look around."
                 : "\(chosen.count) of \(surface.points.count) points. Shift-click adds more.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section(chosen.count == 1 ? "Point" : "Points") {
            if chosen.isEmpty {
                Button("Select All Points") { chosen = Set(surface.points.indices) }
            } else {
                coordinate("X", \.x); coordinate("Y", \.y); coordinate("Z", \.z)
                TypedValueField(title: "Pull", suffix: "", value: shared { surface.points[$0].weight }, identifier: "macpoly.surface.weight",
                                help: "Above 1 draws the surface closer to these points. Below 1 lets it go.") { value in
                    change { for i in chosen { $0.points[i].weight = value } }
                }
            }
        }
        Section("Rows") {
            Picker("Direction", selection: $axis) {
                Text("Across (\(surface.u.count))").tag(SurfaceDirection.u)
                Text("Along (\(surface.v.count))").tag(SurfaceDirection.v)
            }
            .pickerStyle(.segmented)
            HStack {
                Button("Select Row") { chosen = Set(surface.row(row, along: axis)) }
                    .help("Select every point in the row of the selected point.")
                Spacer()
                Button("Add Row") {
                    attempt {
                        let made = try surface.insertingRow(after: row, along: axis)
                        surface = made.surface
                        chosen = Set(made.surface.row(made.row, along: axis))
                    }
                }
                .help("Add points after this row. The shape stays the same.")
                .accessibilityIdentifier("macpoly.surface.addRow")
                Button("Remove Row") {
                    attempt { surface = try surface.removingRow(row, along: axis); chosen = [] }
                }
                .accessibilityIdentifier("macpoly.surface.removeRow")
            }
            Stepper("Smoothness   \(surface[axis].degree)", value: Binding(get: { surface[axis].degree }, set: { degree in
                attempt { surface = try surface.smoothness(degree, along: axis) }
            }), in: 1...8)
            .help("1 is straight between points. Higher values flow more softly.")
            if let message { Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        Section("Mesh") {
            Stepper("Detail   \(surface.detail)", value: $surface.detail, in: 1...64)
                .help("Faces between two rows of points.")
            Toggle("Turn Inside Out", isOn: $surface.flipped)
        }
    }

    /// The row of the lowest selected point.
    private var row: Int {
        guard let first = chosen.min() else { return 0 }
        return axis == .u ? first % surface.u.count : first / surface.u.count
    }

    private func shared(_ value: (Int) -> Double) -> Double? {
        guard let first = chosen.first.map(value) else { return nil }
        return chosen.allSatisfy { abs(value($0) - first) < 1e-9 } ? first : nil
    }

    private func coordinate(_ title: String, _ path: WritableKeyPath<SIMD3<Double>, Double>) -> some View {
        TypedValueField(title: title, suffix: unit.symbol, value: shared { surface.points[$0].position[keyPath: path] }.map(unit.fromMeters),
                        identifier: "macpoly.surface.\(title.lowercased())", help: "Puts all selected points at this \(title).") { value in
            change { for i in chosen { $0.points[i].position[keyPath: path] = unit.toMeters(value) } }
        }
    }

    private func change(_ edit: (inout SurfaceSource) -> Void) {
        attempt {
            var next = surface
            edit(&next)
            try next.validate()
            surface = next
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work(); message = nil } catch { message = error.localizedDescription }
    }
}

/// The surface with its control points, seen from any side.
private struct SurfacePicture: View {
    @Binding var surface: SurfaceSource
    @Binding var chosen: Set<Int>
    @State private var turn = SIMD2(-0.6, 0.45)
    @State private var frame: (center: SIMD3<Double>, size: Double)?
    @State private var drag: Drag?
    @Environment(\.studioColors) private var colors

    private enum Drag { case points([Int: SIMD3<Double>]), view(SIMD2<Double>) }

    var body: some View {
        GeometryReader { space in
            let view = projection(space.size)
            Canvas { context, _ in draw(&context, view) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { move($0, view) }.onEnded { end($0, view) })
        }
        .background(Color.primary.opacity(0.05))
        .onAppear { if frame == nil { frame = bounds } }
        .accessibilityElement()
        .accessibilityLabel("Surface with \(surface.points.count) control points")
        .accessibilityIdentifier("macpoly.surface.picture")
    }

    private struct Projection {
        let rotation: simd_double3x3, center: SIMD3<Double>, scale: Double, middle: SIMD2<Double>
        func callAsFunction(_ p: SIMD3<Double>) -> CGPoint {
            let q = rotation * (p - center)
            return CGPoint(x: middle.x + q.x * scale, y: middle.y - q.y * scale)
        }
    }

    private var bounds: (center: SIMD3<Double>, size: Double) {
        let all = surface.points.map(\.position), low = all.reduce(all[0], simd_min), high = all.reduce(all[0], simd_max)
        return ((low + high) / 2, max(simd_length(high - low), 1e-6))
    }

    private func projection(_ size: CGSize) -> Projection {
        let (center, extent) = frame ?? bounds
        let around = simd_double3x3(simd_quatd(angle: turn.x, axis: [0, 1, 0])), over = simd_double3x3(simd_quatd(angle: turn.y, axis: [1, 0, 0]))
        return Projection(rotation: over * around, center: center, scale: min(size.width, size.height) * 0.9 / extent, middle: SIMD2(size.width, size.height) / 2)
    }

    private func draw(_ context: inout GraphicsContext, _ view: Projection) {
        if (try? surface.validate()) != nil {
            // Lines along the surface, in proportion to its rows.
            func line(_ places: [SIMD3<Double>]) { var path = Path(); path.addLines(places.map { view($0) }); context.stroke(path, with: .color(.primary.opacity(0.32)), lineWidth: 0.8) }
            func values(_ axis: SurfaceSource.Axis, _ count: Int) -> [Double] { let a = axis.knots[axis.degree], b = axis.knots[axis.count + axis.wrap]; return (0...count).map { a + (b - a) * Double($0) / Double(count) } }
            let u = values(surface.u, 32), v = values(surface.v, 32)
            for s in stride(from: 0, through: 32, by: 4) {
                line(v.map { surface.position(u: u[s], v: $0) })
                line(u.map { surface.position(u: $0, v: v[s]) })
            }
        }
        var cage = Path()
        for j in 0..<surface.v.count { for i in 0..<surface.u.count {
            let here = view(surface.points[surface.index(i, j)].position)
            if i + 1 < surface.u.count + min(surface.u.wrap, 1) { cage.move(to: here); cage.addLine(to: view(surface.points[surface.index(i + 1, j)].position)) }
            if j + 1 < surface.v.count + min(surface.v.wrap, 1) { cage.move(to: here); cage.addLine(to: view(surface.points[surface.index(i, j + 1)].position)) }
        } }
        context.stroke(cage, with: .color(colors.accent.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        for (i, point) in surface.points.enumerated() {
            let at = view(point.position), size: CGFloat = chosen.contains(i) ? 9 : 7
            let dot = Path(ellipseIn: CGRect(x: at.x - size / 2, y: at.y - size / 2, width: size, height: size))
            context.fill(dot, with: .color(chosen.contains(i) ? .orange : colors.accent))
            context.stroke(dot, with: .color(.primary.opacity(0.5)), lineWidth: 0.5)
        }
    }

    private func move(_ value: DragGesture.Value, _ view: Projection) {
        if drag == nil {
            let hit = surface.points.indices.map { i -> (Int, Double, Double) in
                let at = view(surface.points[i].position)
                return (i, hypot(at.x - value.startLocation.x, at.y - value.startLocation.y), -(view.rotation * surface.points[i].position).z)
            }.filter { $0.1 < 11 }.min { ($0.1.rounded(), $0.2) < ($1.1.rounded(), $1.2) }?.0
            if let hit {
                if NSEvent.modifierFlags.contains(.shift) { chosen.formSymmetricDifference([hit]) } else if !chosen.contains(hit) { chosen = [hit] }
                drag = .points(Dictionary(uniqueKeysWithValues: chosen.map { ($0, surface.points[$0].position) }))
            } else { drag = .view(turn) }
        }
        let step = SIMD2(Double(value.translation.width), Double(value.translation.height))
        switch drag {
        case .points(let start) where simd_length(step) > 2:
            // Points move in the plane of the picture.
            let delta = view.rotation.transpose * SIMD3(step.x, -step.y, 0) / view.scale
            for (i, position) in start { surface.points[i].position = position + delta }
        case .view(let start): turn = SIMD2(start.x + step.x * 0.01, min(1.57, max(-1.57, start.y + step.y * 0.01)))
        default: break
        }
    }

    private func end(_ value: DragGesture.Value, _ view: Projection) {
        // A click on nothing clears the selection.
        if case .view = drag, hypot(value.translation.width, value.translation.height) < 3 { chosen = [] }
        drag = nil
    }
}

extension DocumentEditorState {
    @discardableResult
    func addSurface(_ start: SurfaceSource.Start) -> Bool {
        do {
            let surface = SurfaceSource(start), place = try restingPlace(for: surface.generateMesh().bounds)
            // A chosen look brings the finish.
            let finish = BeautifulView.shared.look == nil ? ShapeFinish.next(in: snapshot) : nil
            let object = SceneObject(name: uniqueObjectName(start.title), collectionID: snapshot.sceneLayout?.activeScene?.placements.keys.sorted().first ?? snapshot.rootCollectionID,
                                     transform: Transform(translation: place), kind: .mesh(MeshObjectData(meshID: MeshID(), materialSlots: [finish?.material.id])))
            let add = DocumentCommand.addGeometry(object: object, source: .surface(surface))
            guard let finish, finish.isNew else { return commit(add) }
            return commit(.batch(commands: [.createMaterial(material: finish.material), add], label: "Add \(start.title)"))
        } catch {
            reportTransientError("The surface could not be made: \(error.localizedDescription)")
            return false
        }
    }
}
