import PolyCore
import PolyEvaluation
import SwiftUI

/// Authors the detail levels and collision shapes that travel with a game asset.
struct GameAssetSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    @State private var busy = false
    @State private var isOutdated = false
    @State private var isPictureOutdated = false
    @State private var budget = TextureBudget()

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
        if !copy.hasFittedHulls { copy.hullsFittedTo = nil }
        if copy.levels.isEmpty { copy.cullCoverage = 0 }
        guard copy != spec else { return }
        _ = editor.commit(.setGameAsset(objectID: object.id, spec: copy.isEmpty ? nil : copy))
    }

    var body: some View {
        Group {
            StudioSection("Game Asset", systemImage: "gamecontroller", count: spec.levels.count + spec.collisions.count,
                          identifier: "macpoly.inspector.gameAsset") {
                VStack(alignment: .leading, spacing: 10) {
                    if isInsideOut { insideOut }
                    levels
                    if !budget.images.isEmpty {
                        Divider()
                        textures
                    }
                    Divider()
                    collisions
                    StudioHint("Simpler copies and collision shapes go into GLB, glTF and FBX files for a game engine. They never change what you see here.")
                }
                .disabled(busy || object.locked)
                .task(id: Moment(object: object.id, revision: editor.snapshot.revision)) { await measureTextures() }
            }
        }
    }

    // MARK: - Inside out

    private var family: [ObjectID] { [object.id] + InsideOutCheck.levels(of: object.id, in: editor.snapshot) }
    private var isInsideOut: Bool { !InsideOutCheck.findings(for: family, in: editor.snapshot, waits: false).isEmpty }

    private var insideOut: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Inside out", systemImage: "exclamationmark.triangle.fill").fontWeight(.semibold).foregroundStyle(.orange)
            Text("Games don't draw the parts that face the wrong way.").font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Turn Right Side Out") { editor.turnRightSideOut([object.id]) }
                .controlSize(.small)
                .accessibilityIdentifier("macpoly.inspector.gameAsset.turnRightSideOut")
        }
        .font(.caption)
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
                    if !spec.hasFarPicture {
                        Divider()
                        Button("Far-Away Picture") { drawFarPicture() }
                            .accessibilityIdentifier("macpoly.inspector.gameAsset.farPicture")
                    }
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
                    if let picture = level.picture { farPicture(index, level, picture) } else { HStack {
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
                        } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("LOD\(index + 1) actions") }
                        .menuStyle(.borderlessButton).fixedSize()
                    } }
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
        // Far-away pictures stay behind the levels that have a shape.
        let place = spec.levels.firstIndex { $0.picture != nil } ?? spec.levels.count
        let before = place > 0 ? spec.levels[place - 1].screenCoverage : 1
        let after = place < spec.levels.count ? spec.levels[place].screenCoverage : spec.cullCoverage
        var ratio = 1.0
        for case .reduced(let value, _) in spec.levels.map(\.source) { ratio = min(ratio, value) }
        // Stay between the previous level and the next, or the size at which the object disappears.
        let coverage = max(before / 2, (before + after) / 2)
        let level = DetailLevel(source: source(ratio / 2), screenCoverage: coverage)
        edit { $0.levels.insert(level, at: place) }
    }

    // MARK: - Far-away picture

    private func farPicture(_ index: Int, _ level: DetailLevel, _ picture: FarPicture) -> some View {
        HStack(alignment: .center, spacing: 8) {
            if let sheet = cardImage(level) {
                Image(nsImage: sheet).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .padding(4).frame(width: 54, height: 44)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Far-Away Picture").lineLimit(1).minimumScaleFactor(0.85)
                if isPictureOutdated {
                    Label("Out of date", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(1)
                        .help("The object looks different now, or appears larger than its cards were drawn for")
                } else {
                    let count = picture.cards + (picture.fromAbove ? 1 : 0)
                    Text("LOD\(index + 1), \(count) \(count == 1 ? "card" : "cards")").monospacedDigit()
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Button { drawFarPicture() } label: { Image(systemName: "arrow.clockwise").font(.caption2) }
                .buttonStyle(.plain).foregroundStyle(isPictureOutdated ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .help("Draw the cards again from the object as it is now").accessibilityLabel("Draw the far-away picture again")
            Menu {
                Picker("Upright Cards", selection: Binding(get: { picture.cards }, set: { drawFarPicture(cards: $0) })) {
                    ForEach(Array(FarPicture.cardRange), id: \.self) { Text($0 == 1 ? "1 Card" : "\($0) Cards").tag($0) }
                }
                Toggle("Card From Above", isOn: Binding(get: { picture.fromAbove }, set: { drawFarPicture(fromAbove: $0) }))
                Divider()
                Button("Remove", role: .destructive) { removeFarPicture(level) }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Far-away picture actions") }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .help("Flat cards that show the object from several sides. They cost a game almost nothing.")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.gameAsset.farPictureRow")
        .task(id: Moment(object: object.id, revision: editor.snapshot.revision)) { await lookForNewLook() }
    }

    private func cardImage(_ level: DetailLevel) -> NSImage? {
        guard let id = level.source.objectID, let slots = editor.snapshot.objects[id]?.kind.meshData?.materialSlots, let material = slots.first.flatMap({ $0 }),
              let binding = editor.snapshot.materials[material]?.baseColorTexture else { return nil }
        return editor.snapshot.images[binding.imageID].flatMap { NSImage(data: $0.encodedBytes) }
    }

    private func drawFarPicture(cards: Int? = nil, fromAbove: Bool? = nil) {
        run { snapshot, owner in try FarPictureMaker.command(for: owner, cards: cards, fromAbove: fromAbove, in: snapshot) }
    }

    private func removeFarPicture(_ level: DetailLevel) {
        var copy = spec
        copy.levels.removeAll { $0.id == level.id }
        if copy.levels.isEmpty { copy.cullCoverage = 0 }
        var commands = [DocumentCommand.setGameAsset(objectID: object.id, spec: copy.isEmpty ? nil : copy)]
        if let cards = level.source.objectID, editor.snapshot.objects[cards] != nil { commands.append(.deleteObjects(objectIDs: [cards], keepChildren: true)) }
        _ = editor.commit(.batch(commands: commands, label: "Remove Far-Away Picture"))
    }

    /// Waits for a pause, because looking evaluates the mesh.
    private func lookForNewLook() async {
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let snapshot = editor.snapshot, owner = object.id
        let found = await Task.detached(priority: .utility) { FarPictureMaker.isOutdated(owner, in: snapshot) }.value
        if !Task.isCancelled { isPictureOutdated = found }
    }

    private func makeEditable(_ id: UUID) {
        run { snapshot, owner in try GameAssetRealization.editableLevel(id, of: owner, in: snapshot) }
    }

    // MARK: - Textures

    private var textures: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Textures").foregroundStyle(.secondary)
                Spacer()
                Text(Self.memory(budget.memory)).monospacedDigit().foregroundStyle(.secondary)
                    .help("What the images take in a game's graphics memory, compressed and with their smaller copies")
            }
            HStack(spacing: 3) {
                Text("Closest on screen").foregroundStyle(.secondary).fixedSize()
                TextField("Closest on screen", value: Binding(get: { spec.screenPixels ?? GameAssetSpec.usualScreenPixels }, set: { value in
                    let range = GameAssetSpec.screenPixelRange, value = min(max(value, range.lowerBound), range.upperBound)
                    guard value != spec.screenPixels ?? GameAssetSpec.usualScreenPixels else { return }
                    edit { $0.screenPixels = value == GameAssetSpec.usualScreenPixels ? nil : value }
                }), format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).controlSize(.mini).frame(width: 52)
                    .multilineTextAlignment(.trailing).labelsHidden().accessibilityLabel("Closest on screen, in pixels")
                    .accessibilityIdentifier("macpoly.inspector.gameAsset.screenPixels")
                Text("pixels").foregroundStyle(.secondary)
            }
            .help("How many pixels the longest side of the object covers when the player is closest to it")
            if budget.oversized.isEmpty {
                Text("The images fit this size.").font(.caption2).foregroundStyle(.secondary)
            } else {
                tooBig
            }
        }
        .font(.caption)
    }

    private var tooBig: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Too big for its size on screen", systemImage: "exclamationmark.triangle.fill").fontWeight(.semibold).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(budget.oversized.prefix(4), id: \.id) { image in
                HStack(spacing: 6) {
                    Text(image.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text("\(Self.size(image.width, image.height)), needs \(Self.size(image.enoughWidth, image.enoughHeight))")
                        .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
            }
            if budget.oversized.count > 4 { Text("and \(budget.oversized.count - 4) more").foregroundStyle(.secondary) }
            HStack {
                Button("Fit to Size", systemImage: "arrow.down.right.and.arrow.up.left") { fitTextures() }
                    .controlSize(.small)
                    .help("Makes these images smaller. Objects that share them stay sharp too. One Undo brings them back.")
                    .accessibilityIdentifier("macpoly.inspector.gameAsset.fitTextures")
                Spacer(minLength: 0)
                Text("Saves \(Self.memory(budget.saving))").monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.gameAsset.tooBig")
    }

    private static func memory(_ bytes: Int) -> String { Int64(bytes).formatted(.byteCount(style: .memory)) }
    private static func size(_ width: Int, _ height: Int) -> String { width == height ? "\(width)" : "\(width) × \(height)" }

    /// Waits for a pause, because measuring evaluates every mesh that shows the images.
    private func measureTextures() async {
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let snapshot = editor.snapshot, owner = object.id
        let found = await Task.detached(priority: .utility) { TextureBudget.find([owner], in: snapshot)[owner] ?? TextureBudget() }.value
        if !Task.isCancelled { budget = found }
    }

    private func fitTextures() {
        run { snapshot, owner in
            guard let command = try TextureBudget.fitting([owner], in: snapshot) else {
                throw PolyCoreError.invalidOperation("The images fit the size on screen already.")
            }
            return command
        }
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
                        if shape.followsMesh { Text("Follows the mesh").foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        if shape.followsMesh {
                            Button("Set by Hand") { fit(shape.id, follows: false) }
                                .controlSize(.mini).help("Keep the present size and type your own")
                        } else if canFollow(shape) {
                            Button { fit(shape.id, follows: true) } label: { Image(systemName: "arrow.clockwise").font(.caption2) }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                                .help("Fit to the mesh, and follow it from now on")
                                .accessibilityLabel("Fit \(shape.geometry.displayName) to the mesh")
                        }
                        Button { edit { $0.collisions.remove(at: index) } } label: { Image(systemName: "trash").font(.caption2) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityLabel("Remove \(shape.geometry.displayName) collision")
                    }
                    if !shape.followsMesh { dimensions(index, shape) }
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
            if isOutdated {
                Label("Out of date", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(1)
                    .help("The mesh changed after these hulls were fitted")
            } else {
                Text(count == 1 ? "1 hull" : "\(count) hulls").foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            Button { keepOpeningsFree() } label: { Image(systemName: "arrow.clockwise").font(.caption2) }
                .buttonStyle(.plain).foregroundStyle(isOutdated ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                .help(isOutdated ? "Fit the hulls to the mesh as it is now" : "Fit the hulls again").accessibilityLabel("Fit the hulls again")
            Button { edit { $0.collisions.removeAll { $0.geometry.isFittedHull } } } label: { Image(systemName: "trash").font(.caption2) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel("Remove the fitted hulls")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.gameAsset.fittedHulls")
        .task(id: Moment(object: object.id, revision: editor.snapshot.revision)) { await lookForChanges() }
    }

    private struct Moment: Hashable {
        let object: ObjectID, revision: UInt64
    }

    /// Waits for a pause, because looking evaluates the mesh.
    private func lookForChanges() async {
        guard spec.hullsFittedTo != nil else { isOutdated = false; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let snapshot = editor.snapshot, owner = object.id
        let found = await Task.detached(priority: .utility) { GameAssetRealization.hasOutdatedHulls(owner, in: snapshot) }.value
        if !Task.isCancelled { isOutdated = found }
    }

    private func keepOpeningsFree() {
        run { snapshot, owner in
            let made = try GameAssetRealization.hollowCollision(of: owner, in: snapshot)
            var spec = snapshot.objects[owner]?.gameAsset ?? GameAssetSpec()
            // Any shape around the whole object would close the openings again. A second fit leaves shapes added since.
            spec.collisions = (spec.hasFittedHulls ? spec.collisions.filter { !$0.geometry.isFittedHull } : []) + made.shapes
            spec.hullsFittedTo = made.mesh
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

    private func canFollow(_ shape: CollisionShape) -> Bool {
        switch shape.geometry {
        case .box, .sphere, .capsule: true
        case .convexHull, .mesh, .fittedHull: false
        }
    }

    /// Fits a shape to the mesh as it is now. Then it follows the mesh, or keeps that size for editing.
    private func fit(_ id: UUID, follows: Bool) {
        run { snapshot, owner in
            guard var spec = snapshot.objects[owner]?.gameAsset, let index = spec.collisions.firstIndex(where: { $0.id == id }) else {
                throw PolyCoreError.objectNotFound(owner)
            }
            let points = try GameAssetRealization.restPoints(of: owner, in: snapshot)
            spec.collisions[index].followsMesh = true
            spec.collisions[index] = spec.collisions[index].refitted(to: points)
            spec.collisions[index].followsMesh = follows
            return .setGameAsset(objectID: owner, spec: spec)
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
