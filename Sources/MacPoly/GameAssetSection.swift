import PolyCore
import PolyEvaluation
import SwiftUI

/// Authors the detail levels and collision shapes that travel with a game asset.
struct GameAssetSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @State private var busy = false

    private var spec: GameAssetSpec { object.gameAsset ?? GameAssetSpec() }

    /// Meshes that may stand in for this object.
    private var candidates: [SceneObject] {
        let used = Set(spec.sourceObjectIDs)
        return editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }
            .filter { $0.id != object.id && $0.kind.meshData != nil && $0.gameAsset == nil && !used.contains($0.id) }
    }

    private func edit(_ change: (inout GameAssetSpec) -> Void) {
        var copy = spec
        change(&copy)
        if copy.levels.isEmpty { copy.cullCoverage = 0 }
        guard copy != spec else { return }
        _ = editor.commit(.setGameAsset(objectID: object.id, spec: copy.isEmpty ? nil : copy))
    }

    var body: some View {
        Group {
            StudioSection("Game Asset", systemImage: "gamecontroller", count: spec.levels.count + spec.collisions.count,
                          identifier: "macpoly.inspector.gameAsset") {
                VStack(alignment: .leading, spacing: 10) {
                    levels
                    Divider()
                    collisions
                    StudioHint("Simpler copies and collision shapes for a game engine. They go into GLB, glTF and FBX files and never change what you see here.")
                }
                .disabled(busy || object.locked)
            }
        }
    }

    // MARK: - Detail levels

    private var levels: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Levels of Detail").foregroundStyle(.secondary)
                Spacer()
                Menu {
                    if spec.levels.isEmpty {
                        Button("Generate Three Levels") { edit { $0.levels = GameAssetSpec.generatedLevels() } }
                    }
                    Button("Generated Level") { addLevel { .reduced(ratio: max(0.02, $0)) } }
                    Menu("Level From Object") {
                        ForEach(candidates, id: \.id) { mesh in Button(mesh.name) { addLevel { _ in .authored(mesh.id) } } }
                    }
                    .disabled(candidates.isEmpty)
                } label: { Label("Add", systemImage: "plus") }
                .controlSize(.mini).fixedSize()
                .disabled(spec.levels.count >= GameAssetSpec.maximumLevels)
                .accessibilityIdentifier("macpoly.inspector.gameAsset.addLevel")
            }
            if spec.levels.isEmpty {
                Text("LOD0 is this object. Add levels for smaller sizes on screen.").font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(Array(spec.levels.enumerated()), id: \.element.id) { index, level in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("LOD\(index + 1)").font(.caption.monospacedDigit())
                        switch level.source {
                        case .reduced(let ratio, let preserve):
                            PercentField(title: "Triangles", value: ratio) { value in
                                edit { $0.levels[index].source = .reduced(ratio: value, preserveBoundaries: preserve) }
                            }
                        case .authored(let id):
                            Text(editor.snapshot.objects[id]?.name ?? "Missing").lineLimit(1)
                        }
                        Spacer()
                        Menu {
                            if case .reduced(let ratio, let preserve) = level.source {
                                Toggle("Keep Open Borders", isOn: Binding(get: { preserve }, set: { keep in
                                    edit { $0.levels[index].source = .reduced(ratio: ratio, preserveBoundaries: keep) }
                                }))
                                Button("Make Editable") { makeEditable(level.id) }
                                    .help("Create the generated mesh beside this object and use it as the level")
                            }
                            Button("Remove", role: .destructive) { edit { $0.levels.remove(at: index) } }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityLabel("LOD\(index + 1) actions")
                    }
                    PercentField(title: "Below", value: level.screenCoverage) { value in edit { $0.levels[index].screenCoverage = value } }
                        .help("Shown when the object is smaller than this share of the screen height")
                }
            }
            if !spec.levels.isEmpty {
                PercentField(title: "Hide below", value: spec.cullCoverage) { value in edit { $0.cullCoverage = value } }
                    .help("Zero never hides the object")
            }
        }
        .font(.caption)
    }

    private func addLevel(_ source: (Double) -> DetailLevel.Source) {
        let last = spec.levels.last
        var ratio = 1.0
        for case .reduced(let value, _) in spec.levels.map(\.source) { ratio = min(ratio, value) }
        // Stay between the previous level and the size at which the object disappears.
        let coverage = max((last?.screenCoverage ?? 1) / 2, ((last?.screenCoverage ?? 1) + spec.cullCoverage) / 2)
        let level = DetailLevel(source: source(ratio / 2), screenCoverage: coverage)
        edit { $0.levels.append(level) }
    }

    private func makeEditable(_ id: UUID) {
        run { snapshot, owner in try GameAssetRealization.editableLevel(id, of: owner, in: snapshot) }
    }

    // MARK: - Collision

    private var collisions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Collision").foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("Keep Openings Free") { keepOpeningsFree() }
                        .accessibilityIdentifier("macpoly.inspector.gameAsset.keepOpenings")
                    Divider()
                    ForEach(CollisionShape.Fit.allCases, id: \.self) { fit in Button(fit.displayName) { addCollision(fit) } }
                    Menu("Convex Hull of Object") {
                        ForEach(candidates, id: \.id) { mesh in
                            Button(mesh.name) { edit { $0.collisions.append(.init(geometry: .convexHull(source: mesh.id))) } }
                        }
                    }
                    .disabled(candidates.isEmpty)
                } label: { Label("Add", systemImage: "plus") }
                .controlSize(.mini).fixedSize()
                .disabled(spec.collisions.count >= GameAssetSpec.maximumCollisions)
                .help("Fit a shape to this object")
                .accessibilityIdentifier("macpoly.inspector.gameAsset.addCollision")
            }
            if spec.collisions.isEmpty {
                Text("Keep Openings Free suits arches, huts and chairs. It replaces the other shapes.").font(.caption2).foregroundStyle(.secondary)
            }
            if spec.hasFittedHulls { fittedHulls }
            ForEach(Array(spec.collisions.enumerated()).filter { !$0.element.geometry.isFittedHull }, id: \.element.id) { index, shape in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(shape.geometry.displayName)
                        if let id = shape.geometry.sourceObjectID {
                            Text(editor.snapshot.objects[id]?.name ?? "Missing").foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button { edit { $0.collisions.remove(at: index) } } label: { Image(systemName: "trash").font(.caption2) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityLabel("Remove \(shape.geometry.displayName) collision")
                    }
                    dimensions(index, shape)
                }
            }
        }
        .font(.caption)
    }

    /// Many hulls make one shape, so they share a row.
    private var fittedHulls: some View {
        let count = spec.collisions.filter(\.geometry.isFittedHull).count
        return HStack {
            Text("Openings Free")
            Text(count == 1 ? "1 hull" : "\(count) hulls").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button { keepOpeningsFree() } label: { Image(systemName: "arrow.clockwise").font(.caption2) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Fit again after changing the mesh").accessibilityLabel("Fit the hulls again")
            Button { edit { $0.collisions.removeAll { $0.geometry.isFittedHull } } } label: { Image(systemName: "trash").font(.caption2) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Remove the fitted hulls")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.gameAsset.fittedHulls")
    }

    private func keepOpeningsFree() {
        run { snapshot, owner in
            let made = try GameAssetRealization.hollowCollision(of: owner, in: snapshot)
            var spec = snapshot.objects[owner]?.gameAsset ?? GameAssetSpec()
            // Any shape around the whole object would close the openings again. A second fit leaves shapes added since.
            spec.collisions = (spec.hasFittedHulls ? spec.collisions.filter { !$0.geometry.isFittedHull } : []) + made.shapes
            return .setGameAsset(objectID: owner, spec: spec)
        }
    }

    @ViewBuilder
    private func dimensions(_ index: Int, _ shape: CollisionShape) -> some View {
        switch shape.geometry {
        case .box(let size):
            vector("Size", size) { value in edit { $0.collisions[index].geometry = .box(size: value) } }
            centre(index, shape)
        case .sphere(let radius):
            MeterField(title: "Radius", value: radius) { value in edit { $0.collisions[index].geometry = .sphere(radius: value) } }
            centre(index, shape)
        case .capsule(let radius, let height):
            HStack {
                MeterField(title: "Radius", value: radius) { value in edit { $0.collisions[index].geometry = .capsule(radius: value, height: height) } }
                MeterField(title: "Height", value: height) { value in edit { $0.collisions[index].geometry = .capsule(radius: radius, height: value) } }
            }
            centre(index, shape)
        case .convexHull, .mesh, .fittedHull: EmptyView()
        }
    }

    private func centre(_ index: Int, _ shape: CollisionShape) -> some View {
        vector("Center", shape.transform.translation) { value in edit { $0.collisions[index].transform.translation = value } }
    }

    private func vector(_ title: String, _ value: SIMD3<Double>, set: @escaping (SIMD3<Double>) -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title).frame(width: 44, alignment: .leading).foregroundStyle(.secondary)
            ForEach(0..<3, id: \.self) { axis in
                MeterField(title: ["X", "Y", "Z"][axis], value: value[axis]) { new in
                    var copy = value
                    copy[axis] = new
                    set(copy)
                }
            }
        }
    }

    private func addCollision(_ fit: CollisionShape.Fit) {
        run { snapshot, owner in
            let shape = try CollisionShape.fitting(fit, to: GameAssetRealization.restPoints(of: owner, in: snapshot))
            var spec = snapshot.objects[owner]?.gameAsset ?? GameAssetSpec()
            spec.collisions.append(shape)
            return .setGameAsset(objectID: owner, spec: spec)
        }
    }

    /// Mesh evaluation can take a moment, so it runs beside the interface. An edit made
    /// meanwhile wins, because the command was built from the older document.
    private func run(_ make: @escaping @Sendable (DocumentSnapshot, ObjectID) throws -> DocumentCommand) {
        let snapshot = editor.snapshot, owner = object.id
        busy = true
        Task {
            defer { busy = false }
            do {
                let command = try await Task.detached { try make(snapshot, owner) }.value
                guard editor.snapshot.revision == snapshot.revision else {
                    editor.statusBannerMessage = "The document changed. Try again."
                    return
                }
                _ = editor.commit(command)
            } catch { editor.statusBannerMessage = error.localizedDescription }
        }
    }
}

/// A fraction edited as a percentage. It commits on Return or when focus leaves, and
/// ignores the rounding of a value that was only displayed.
private struct PercentField: View {
    let title: String
    let value: Double
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 3) {
            Text(title).foregroundStyle(.secondary).fixedSize()
            TextField(title, value: Binding(get: { value }, set: { if abs($0 - value) > 0.0005 { set($0) } }), format: .percent.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder).controlSize(.mini).frame(width: 52)
                .multilineTextAlignment(.trailing).labelsHidden().accessibilityLabel(title)
        }
    }
}

private struct MeterField: View {
    let title: String
    let value: Double
    let set: (Double) -> Void

    var body: some View {
        TextField(title, value: Binding(get: { value }, set: { if abs($0 - value) > 0.0005 { set($0) } }), format: .number.precision(.fractionLength(0...3)))
            .textFieldStyle(.roundedBorder).controlSize(.mini).frame(minWidth: 44)
            .help("\(title) in meters").accessibilityLabel(title)
    }
}
