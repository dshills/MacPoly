import Observation
import PolyCore
import PolyEvaluation
import SwiftUI

/// Bakes wear beside the interface. It belongs to the document, so it goes on while the artist looks at another panel.
@MainActor
@Observable
final class SurfaceWearSession {
    private(set) var progress: Double?
    private(set) var objectID: ObjectID?
    /// What the last bake wants the artist to know.
    private(set) var notes = [String]()
    @ObservationIgnored private var job: Task<SurfaceWearBaker.Result, any Error>?
    @ObservationIgnored private var serial = 0

    var isRunning: Bool { progress != nil }

    func cancel() {
        serial += 1
        job?.cancel()
        job = nil
        progress = nil
    }

    func bake(_ ids: [ObjectID], recipe: SurfaceWear.Recipe, unwrap: Bool, in editor: DocumentEditorState) {
        guard !editor.hasActivePreview, editor.activePaintStroke == nil else {
            editor.reportTransientError("Apply or cancel the active preview first.")
            return
        }
        cancel()
        let serial = serial, snapshot = editor.snapshot, token = editor.history.request
        objectID = ids.first
        notes = []
        progress = 0
        let report: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in
                guard let self, self.serial == serial, self.progress != nil else { return }
                self.progress = max(self.progress ?? 0, value)
            }
        }
        let job = Task.detached(priority: .userInitiated) {
            try SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: snapshot, unwrap: unwrap, progress: report)
        }
        self.job = job
        Task { [weak self, weak editor] in
            let result = await job.result
            guard let self, let editor, self.serial == serial else { return }
            self.job = nil
            self.progress = nil
            guard editor.history.accepts(token), !editor.hasActivePreview, editor.activePaintStroke == nil else {
                editor.reportTransientError("The document changed while wear was being made. Nothing was applied. Try again.")
                return
            }
            do {
                let made = try result.get()
                guard editor.commit(made.command) else { return }
                self.notes = made.notes
                if editor.shadingMode == .solid || editor.shadingMode == .wireframe {
                    editor.shadingMode = .materialPreview
                    editor.reevaluateScene()
                }
                editor.statusBannerMessage = ids.count == 1 ? "Wear and dirt added." : "Wear and dirt added to \(ids.count) objects."
            } catch is CancellationError {
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }
}

/// Worn edges and crevice dirt for the active object.
struct WearSection: View {
    let editor: DocumentEditorState
    /// Shows another material in the editor above.
    let showMaterial: (MaterialID) -> Void
    @State private var draft: SurfaceWear.Recipe?
    @State private var preset: SurfaceWearPreset?
    @State private var state: SurfaceWearBaker.Inspection?
    @State private var checked: CheckKey?
    @State private var problem: String?
    @State private var includesSharing = false

    private struct CheckKey: Hashable { let object: ObjectID?, revision: UInt64 }

    private var session: SurfaceWearSession { editor.wear }
    private var object: SceneObject? { editor.activeObject.flatMap { $0.kind.meshData == nil ? nil : $0 } }
    private var wear: SurfaceWear? { object?.surfaceWear }
    private var checkKey: CheckKey { CheckKey(object: object?.id, revision: editor.snapshot.revision) }

    private var recipe: SurfaceWear.Recipe {
        draft ?? wear?.recipe ?? SurfaceWear.Recipe()
    }

    /// Why nothing can be made right now, in the order the artist can fix it.
    private var obstacle: String? {
        guard let object else { return "Select a shape to wear it down." }
        if editor.snapshot.effectiveLocked(objectID: object.id) { return "‘\(object.name)’ is locked. Unlock it in the scene panel first." }
        if let problem { return problem }
        if case .blocked(let reason)? = state?.readiness { return reason }
        return nil
    }

    private var needsUnwrap: String? {
        if case .needsUnwrap(let reason)? = state?.readiness { return reason }
        return nil
    }

    private var isOutdated: Bool { wear != nil && checked == checkKey && state?.isCurrent == false }
    private var isChanged: Bool { wear == nil || (draft != nil && draft != wear?.recipe) }

    var body: some View {
        StudioSection("Wear and Dirt", systemImage: "circle.hexagongrid", identifier: "macpoly.materials.wear") {
            Group {
                if let obstacle {
                    StudioHint(obstacle)
                } else if wear == nil {
                    StudioHint("Ages \(object?.name ?? "the object") along its own shape: bare edges, dirt, dust, drips, fingerprints and water. Pick a starting point or move a slider.")
                }
                if object != nil {
                    if isOutdated && obstacle == nil && !session.isRunning { outdated }
                    if let needsUnwrap, obstacle == nil { unwrapOffer(needsUnwrap) }
                    Group {
                        presets
                        weather
                        layers
                        options
                    }
                    .disabled(obstacle != nil || session.isRunning || state == nil)
                    actions
                    ForEach(Array(Set(session.objectID == object?.id ? session.notes : []).sorted()), id: \.self) { StudioHint($0) }
                }
            }
            .task(id: checkKey) { await check() }
            .onChange(of: object?.id) { _, _ in reset() }
            .onChange(of: wear?.recipe) { _, _ in draft = nil }
        }
    }

    private func reset() {
        draft = nil
        preset = nil
        state = nil
        problem = nil
        includesSharing = false
    }

    /// Reading a dense shape takes a moment, so it waits for a pause in editing and runs beside the interface.
    private func check() async {
        let key = checkKey
        guard let id = key.object else { return reset() }
        if state != nil { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        let snapshot = editor.snapshot
        let found = await Task.detached(priority: .utility) { Swift.Result { try SurfaceWearBaker.inspect(objectID: id, in: snapshot) } }.value
        guard !Task.isCancelled, key == checkKey else { return }
        switch found {
        case .success(let inspection): (state, problem) = (inspection, nil)
        case .failure(let error): (state, problem) = (nil, error.localizedDescription)
        }
        checked = key
    }

    private func edit(_ change: (inout SurfaceWear.Recipe) -> Void) {
        var copy = recipe
        change(&copy)
        draft = copy
    }

    private func apply(_ recipe: SurfaceWear.Recipe, unwrap: Bool = false) {
        guard let object else { return }
        draft = recipe
        session.bake([object.id] + (includesSharing ? state?.sharing ?? [] : []), recipe: recipe, unwrap: unwrap, in: editor)
    }

    // MARK: - Parts

    private var outdated: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Wear is out of date", systemImage: "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
            StudioHint("The shape or its original material changed after the wear was made.")
            if needsUnwrap == nil {
                Button("Update Wear") { apply(recipe) }
                    .help("Makes the wear again for the present shape")
                    .accessibilityIdentifier("macpoly.materials.wear.refresh")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func unwrapOffer(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Unwrap needed", systemImage: "square.grid.3x3.square").font(.system(size: 12, weight: .semibold))
            StudioHint("\(reason) Wear is stored in images, so each part needs its own place. Images already on the object stay where they are.")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var presets: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(SurfaceWearPreset.allCases, id: \.self) { item in
                StudioTile(title: item.displayName, key: "wear.\(item.rawValue)", symbol: "cube", height: 62, chosen: preset == item,
                           help: needsUnwrap == nil ? "Puts \(item.displayName.lowercased()) wear on the object" : "Sets the sliders for \(item.displayName.lowercased())") {
                    .scene { try WearSample.scene(item) }
                } action: {
                    preset = item
                    var new = item.recipe(size: state?.size ?? 1, seed: recipe.seed, resolution: recipe.resolution)
                    // A tile picks what lies under the wear. Dust and weather stay as the sliders show them.
                    if wear != nil || draft != nil { (new.dust, new.drips, new.fingerprints, new.wetness) = (recipe.dust, recipe.drips, recipe.fingerprints, recipe.wetness) }
                    if needsUnwrap == nil { apply(new) } else { draft = new }
                }
                .accessibilityIdentifier("macpoly.materials.wear.preset.\(item.rawValue)")
            }
        }
    }

    /// One slider each. The shape decides where it goes.
    @ViewBuilder
    private var weather: some View {
        let kinds: [(String, WritableKeyPath<SurfaceWear.Recipe, Double?>, String, String)] = [
            ("Dust", \.dust, "dust", "Settles on top, where nothing is above it"),
            ("Drips", \.drips, "drips", "Runs down from ledges and round tops. Takes the color of the dirt when that is on."),
            ("Fingerprints", \.fingerprints, "fingerprints", "Finger-size marks that dull the shine. Best seen on smooth surfaces."),
            ("Wetness", \.wetness, "wetness", "Pools on top first, then covers everything that rain can reach")
        ]
        ForEach(kinds, id: \.2) { title, path, name, help in
            percent(title, recipe[keyPath: path] ?? 0, name) { value in edit { $0[keyPath: path] = value > 0 ? value : nil } }.help(help)
        }
        Divider()
    }

    @ViewBuilder
    private var layers: some View {
        let usual = (preset ?? .paintedMetal).recipe(size: state?.size ?? 1)
        Toggle("Worn Edges", isOn: Binding(get: { recipe.edges != nil }, set: { on in edit { $0.edges = on ? usual.edges : nil } }))
            .toggleStyle(.switch).controlSize(.small)
            .accessibilityIdentifier("macpoly.materials.wear.edges")
        if let layer = recipe.edges {
            controls(layer, "edges", breakup: "0 is an even band. 100 leaves scattered chips.") { change in edit { if var l = $0.edges { change(&l); $0.edges = l } } }
            percent("Metal", recipe.wornMetalness, "metal") { value in edit { $0.wornMetalness = value } }
                .help("100 shows bare metal below the paint. Use 0 for wood, stone and plastic.")
            percent("Roughness", recipe.wornRoughness, "roughness") { value in edit { $0.wornRoughness = value } }
                .help("0 is polished by handling. 100 is raw.")
        }
        Divider()
        Toggle("Dirt in Corners", isOn: Binding(get: { recipe.dirt != nil }, set: { on in edit { $0.dirt = on ? usual.dirt : nil } }))
            .toggleStyle(.switch).controlSize(.small)
            .accessibilityIdentifier("macpoly.materials.wear.dirt")
        if let layer = recipe.dirt {
            controls(layer, "dirt", breakup: "0 is even. 100 is blotchy.") { change in edit { if var l = $0.dirt { change(&l); $0.dirt = l } } }
        }
        Divider()
    }

    @ViewBuilder
    private func controls(_ layer: SurfaceWear.Layer, _ name: String, breakup: String,
                          change: @escaping (((inout SurfaceWear.Layer) -> Void)) -> Void) -> some View {
        percent("Amount", layer.amount, "\(name).amount") { value in change { $0.amount = value } }
        let size = state?.size ?? 1
        let low = max(size * 0.001, SurfaceWear.widths.lowerBound), high = min(max(size * 0.3, low * 2), SurfaceWear.widths.upperBound)
        // Small widths need the most precision, so the slider moves in equal ratios.
        StudioSlider(title: "Width", value: log(min(max(layer.width, low), high) / low) / log(high / low), range: 0...1, format: { _ in Self.length(layer.width) }) { value in
            change { $0.width = low * pow(high / low, value) }
        }
        .help("How far it reaches from the \(name == "edges" ? "edge" : "corner"), before the object's scale")
        .accessibilityIdentifier("macpoly.materials.wear.\(name).width")
        percent("Breakup", layer.breakup, "\(name).breakup") { value in change { $0.breakup = value } }.help(breakup)
        ColorPicker("Color", selection: Binding(get: { Color(linear: layer.color) }, set: { color in
            let rgb = color.linearRGB
            change { $0.color = SIMD3(min(max(rgb.x, 0), 1), min(max(rgb.y, 0), 1), min(max(rgb.z, 0), 1)) }
        }), supportsOpacity: false)
        .accessibilityIdentifier("macpoly.materials.wear.\(name).color")
    }

    private func percent(_ title: String, _ value: Double, _ name: String, change: @escaping @MainActor (Double) -> Void) -> some View {
        StudioSlider(title: title, value: value, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }, change: change)
            .accessibilityIdentifier("macpoly.materials.wear.\(name)")
    }

    /// Short enough for the narrow value column.
    static func length(_ meters: Double) -> String {
        let (value, unit) = meters < 0.01 ? (meters * 1000, "mm") : meters < 1 ? (meters * 100, "cm") : (meters, "m")
        return "\(value.formatted(.number.precision(.significantDigits(1...2)))) \(unit)"
    }

    @ViewBuilder
    private var options: some View {
        HStack {
            Picker("Image size", selection: Binding(get: { recipe.resolution }, set: { size in edit { $0.resolution = size } })) {
                ForEach(SurfaceWear.resolutions, id: \.self) { Text("\(String($0)) px").tag($0) }
            }
            .help("Larger images show finer chips and take longer")
            .accessibilityIdentifier("macpoly.materials.wear.resolution")
            Button("Shuffle", systemImage: "shuffle") { edit { $0.seed = UInt32.random(in: 0 ... .max) } }
                .help("Try another arrangement of chips and blotches")
                .accessibilityIdentifier("macpoly.materials.wear.shuffle")
        }
        .controlSize(.small)
        if let count = state?.sharing.count, count > 0 {
            Toggle(count == 1 ? "Also on 1 other object with this material" : "Also on \(count) other objects with this material", isOn: $includesSharing)
                .help("Off, only this object changes")
                .accessibilityIdentifier("macpoly.materials.wear.sharing")
        }
    }

    @ViewBuilder
    private var actions: some View {
        if let progress = session.progress {
            HStack(spacing: 8) {
                ProgressView(value: progress).accessibilityLabel("Making wear")
                Text("\(Int((progress * 100).rounded()))%").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                Button("Cancel") { session.cancel() }
                    .controlSize(.small)
                    .help("Stops and changes nothing")
                    .accessibilityIdentifier("macpoly.materials.wear.cancel")
            }
        } else {
            let empty = recipe.isEmpty
            HStack(spacing: 8) {
                Button(needsUnwrap != nil ? "Unwrap and Add Wear" : wear == nil ? "Add Wear" : "Apply Changes") { apply(recipe, unwrap: needsUnwrap != nil) }
                    .buttonStyle(.studioPrimary)
                    .disabled(obstacle != nil || state == nil || empty || (!isChanged && needsUnwrap == nil && !includesSharing))
                    .help(empty ? "Turn on worn edges or dirt, or move a slider" : !isChanged && !includesSharing ? "Change a setting first" : "Makes the images. One Undo takes them off again.")
                    .accessibilityIdentifier("macpoly.materials.wear.apply")
                if wear != nil, let object {
                    Button("Remove") {
                        let others = includesSharing ? (state?.sharing ?? []).filter { editor.snapshot.objects[$0]?.surfaceWear != nil } : []
                        if editor.commit(SurfaceWearBaker.removal(of: [object.id] + others)) { reset() }
                    }
                    .disabled(editor.snapshot.effectiveLocked(objectID: object.id))
                    .help("Puts the original material back exactly as it was")
                    .accessibilityIdentifier("macpoly.materials.wear.remove")
                }
            }
            if let original = wear?.slots.first(where: { $0.worn != nil && $0.original != nil })?.original {
                Button("Edit Original Material") { showMaterial(original) }
                    .controlSize(.small)
                    .help("Change the material below the wear, then update the wear")
                    .accessibilityIdentifier("macpoly.materials.wear.original")
            }
        }
    }
}

/// The small worn block on the preset tiles.
enum WearSample {
    static func scene(_ preset: SurfaceWearPreset) throws -> DocumentSnapshot {
        let look: MaterialResource = switch preset {
        case .paintedMetal: .init(name: "Paint", baseColorFactor: [0.05, 0.2, 0.42, 1], roughnessFactor: 0.4)
        case .bareMetal: .init(name: "Metal", baseColorFactor: [0.33, 0.34, 0.36, 1], metallicFactor: 1, roughnessFactor: 0.45)
        case .wood: .init(name: "Wood", baseColorFactor: [0.2, 0.09, 0.035, 1], roughnessFactor: 0.6)
        case .stone: .init(name: "Stone", baseColorFactor: [0.2, 0.19, 0.175, 1], roughnessFactor: 0.9)
        case .plastic: .init(name: "Plastic", baseColorFactor: [0.55, 0.06, 0.04, 1], roughnessFactor: 0.35)
        }
        var positions = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32]()
        for (size, y) in [(SIMD3(2.0, 0.7, 2.0), 0.35), (SIMD3(1.1, 1.0, 1.1), 1.2)] {
            let cube = MeshHandle.cube(size: size), first = UInt32(positions.count)
            let index = Dictionary(uniqueKeysWithValues: cube.vertices.enumerated().map { ($1.id, first + UInt32($0)) })
            positions += cube.vertices.map { SIMD3($0.position.x, $0.position.y + y, $0.position.z) }
            counts += cube.faces.map(\.cornerCount)
            indices += cube.corners.compactMap { index[$0.vertexID] }
        }
        let mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
        var scene = DocumentSnapshot.makeEmpty(name: "Picture")
        let block = SceneObject(name: "Block", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [look.id])))
        scene.meshes[mesh.meshID] = mesh
        scene.materials[look.id] = look
        scene.objects[block.id] = block
        scene.objectOrder = [block.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [block.id]
        // Wider than on a real object, so that it shows at this size.
        let made = try SurfaceWearBaker.bake(objects: [block.id], recipe: preset.recipe(size: 5, resolution: 512), in: scene, unwrap: true)
        return try DocumentReducer.apply(command: made.command, to: scene, selection: SelectionState()).get().snapshot
    }
}
