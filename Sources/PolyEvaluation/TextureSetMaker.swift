import Foundation
import PolyCore
import PolyGeometry
import simd

/// Makes one material with one set of images for several objects, from their own materials or from detailed models.
/// Everything here is plain computation on a snapshot, so callers run it on a background task.
public enum TextureSetMaker {
    /// Packs the UV maps of several objects into one and draws what they show now into shared images.
    /// Objects whose materials cannot be one, such as those with another clear coat, get a set of their own in the same step.
    /// - Parameter progress: From 0 to 1, on the calling thread.
    public static func combine(_ ids: [ObjectID], settings: TextureSetSettings, in snapshot: DocumentSnapshot,
                               progress: (Double) -> Void = { _ in }) throws -> TextureSetResult {
        try settings.validate()
        var notes = [String]()
        // One obstacle is explained in full below. Several are named together, so nobody meets them one after the other.
        let misfits = misfits(ids, in: snapshot)
        if misfits.count > 1 { throw refusal(misfits) }
        let found = try TextureSetLayout.parts(ids, in: snapshot, moves: true)
        try check(found, moves: true, splits: true, in: snapshot)

        let all = try TextureSetLayout.pieces(found, settings: settings, in: snapshot, notes: &notes)
        let cut = try groups(found, all, images: snapshot.images), groups = cut.map { $0.map(\.part) }, names = names(groups, settings.name, in: snapshot)
        let sets = try arrange(cut, names, settings: settings, images: snapshot.images, notes: &notes) { progress(0.2 * $0) }

        let library = SurfaceImages(snapshot.images)
        var drawn = [DrawnSet]()
        for (number, set) in sets.enumerated() {
            let start = 0.2 + 0.7 * Double(number) / Double(sets.count), share = 0.7 / Double(sets.count)
            var canvas = SetCanvas(size: set.settings.size)
            let targets = try set.layout.parts.map { part in
                try SetTarget(part, shape: SurfaceShape(part.drawn), size: set.settings.size, own: true, detail: nil, library: library, images: snapshot.images)
            }
            try canvas.prepare(targets, maps: [])
            for (i, target) in targets.enumerated() {
                try canvas.paint(target, number: i, maps: [])
                progress(start + share * 0.9 * Double(i + 1) / Double(targets.count))
            }
            drawn.append(try finish(&canvas, layout: set.layout, targets: targets, settings: set.settings, maps: [], moves: true, label: "Make Texture Set", in: snapshot))
        }
        let result = try put(drawn, keepsMaps: settings.keepsMaps, label: "Make Texture Set", notes: notes, weighs: true, in: snapshot)
        progress(1)
        return result
    }

    /// Packs every group into images of its own, all about equally sharp, and puts meshes that went into several groups together again.
    private static func arrange(_ cut: [[(part: TextureSetPart, uv: [SIMD2<Float>])]], _ names: [String], settings: TextureSetSettings, images: [ImageID: ImageResource], notes: inout [String],
                                progress: (Double) -> Void) throws -> [(settings: TextureSetSettings, layout: TextureSetLayout.Arranged)] {
        var sets = [(settings: TextureSetSettings, pieces: [[SIMD2<Float>]], layout: TextureSetLayout.Arranged)]()
        for (i, name) in names.enumerated() {
            var own = settings
            own.name = name
            let parts = cut[i].map(\.part), pieces = cut[i].map(\.uv)
            if own.fitsPictures, let (layout, size) = try TextureSetLayout.fitted(parts, pieces, settings: own, shares: own.sharesPlaces, images: images) {
                own.size = size
                sets.append((own, pieces, layout))
            } else {
                own.fitsPictures = false
                sets.append((own, pieces, try TextureSetLayout.arrange(parts, pieces, settings: own, shares: own.sharesPlaces)))
            }
            progress(Double(sets.count) / Double(names.count))
        }
        // The fullest set decides how sharp everything is. The others do not need images of the same size for that.
        if settings.detail == .even, !sets.contains(where: \.settings.fitsPictures), let least = sets.map(\.layout.density).min(), least > 0 {
            for (i, set) in sets.enumerated() {
                var size = set.settings.size
                while size / 2 >= max(TextureSetSettings.sizes.lowerBound, settings.padding * 8),
                      set.layout.density * Double(size / 2) / Double(settings.size) >= least * 0.97 { size /= 2 }
                while size < settings.size {
                    var smaller = set.settings
                    smaller.size = size
                    // The gaps between the pieces weigh more in a small image.
                    if let layout = try? TextureSetLayout.arrange(cut[i].map(\.part), set.pieces, settings: smaller, shares: smaller.sharesPlaces), layout.density >= least * 0.9 {
                        sets[i].settings = smaller
                        sets[i].layout = layout
                        break
                    }
                    try Task.checkCancellation()
                    size *= 2
                }
            }
        }
        let cuts = sets.reduce(0) { $0 + $1.layout.cuts }
        if cuts > 0 { notes.append(seams(cuts)) }

        var layouts = sets.map(\.layout)
        try TextureSetLayout.join(&layouts, name: settings.name)
        for i in sets.indices { sets[i].layout = layouts[i] }
        return sets.map { ($0.settings, $0.layout) }
    }

    /// A name for each set. A set that these objects alone already show keeps its name, so it is updated and not made twice.
    /// - Parameter renews: Also updates sets of an earlier detail bake that have another name by now.
    private static func names(_ groups: [[TextureSetPart]], _ name: String, renews: Bool = false, in snapshot: DocumentSnapshot) -> [String] {
        guard groups.count > 1 else { return [name] }
        // After "Crates 2" comes "Crates 3".
        let words = name.split(separator: " "), number = words.count > 1 ? words.last.flatMap { Int($0) } : nil
        let base = number == nil ? name : words.dropLast().joined(separator: " ")
        let own = groups.map { ownMaterial($0, in: snapshot) }
        var taken = Set(snapshot.materials.values.map(\.name)).union([name]), next = (number ?? 1) + 1
        return own.enumerated().map { i, present in
            if i == 0 { return name }
            if let present, present.name != name, present.name == base || present.name.hasPrefix(base + " ") || renews && present.detailBake != nil { return present.name }
            while taken.contains("\(base) \(next)") { next += 1 }
            taken.insert("\(base) \(next)")
            return "\(base) \(next)"
        }
    }

    /// The only material of `parts`, when no other object shows it.
    private static func ownMaterial(_ parts: [TextureSetPart], in snapshot: DocumentSnapshot) -> MaterialResource? {
        let used = Set(parts.flatMap { part in part.slots.map { part.look($0) } })
        guard used.count == 1, let id = used.first ?? nil, let present = snapshot.materials[id], snapshot.paintStacks[id] == nil,
              Set(snapshot.objectsUsingMaterial(id)).isSubset(of: Set(parts.flatMap(\.ids))) else { return nil }
        return present
    }

    private static func seams(_ cuts: Int) -> String {
        "\(cuts == 1 ? "1 ring-shaped or curved piece" : "\(cuts) ring-shaped or curved pieces") of the new UV map got extra seams, which fills the images better."
    }

    /// Draws what detailed models show into the images of their low-poly copies. Whatever is not baked keeps its present look.
    /// Low-poly materials that cannot be one, such as the glass and the metal of a lantern, get a set each in the same step.
    public static func bake(_ pairs: [DetailPair], settings: DetailBakeSettings, in snapshot: DocumentSnapshot,
                            evaluator: SceneEvaluator = SceneEvaluator(), progress: (Double) -> Void = { _ in }) throws -> TextureSetResult {
        try settings.validate()
        guard !pairs.isEmpty, Set(pairs.map(\.low)).count == pairs.count, pairs.allSatisfy({ !$0.high.isEmpty && Set($0.high).count == $0.high.count }) else {
            throw PolyCoreError.invalidOperation("Give each low-poly object once, with at least one detailed object.")
        }
        let lows = Set(pairs.map(\.low))
        for id in pairs.flatMap(\.high) {
            guard let object = snapshot.objects[id] else { throw PolyCoreError.objectNotFound(id) }
            guard object.kind.meshData != nil, !lows.contains(id) else {
                throw PolyCoreError.invalidOperation("‘\(object.name)’ cannot be a detailed model here. Choose another mesh object.")
            }
        }
        var notes = [String](), set = settings.set
        set.sharesPlaces = false
        let found = try TextureSetLayout.parts(pairs.map(\.low), in: snapshot, moves: settings.packs)
        let own = !settings.maps.isSuperset(of: [.color, .roughness, .metal, .glow, .normal, .occlusion])
        if own { try check(found, moves: settings.packs, splits: true, in: snapshot) }
        if found.count < pairs.count { notes.append("Objects with the same mesh show the detail found for the first of them.") }
        let sources = Dictionary(uniqueKeysWithValues: pairs.map { ($0.low, $0.high) })
        let pieces = settings.packs ? try TextureSetLayout.pieces(found, settings: set, strict: true, in: snapshot, notes: &notes) : found.map { _ in [] }
        let cut = try groups(found, pieces, moves: settings.packs, images: snapshot.images) { part in
            // Opacity comes with the color, from the detailed models.
            guard settings.maps.contains(.color) else { return nil }
            return part.ids.first.flatMap { sources[$0] }?.contains { id in
                snapshot.objects[id]?.kind.meshData?.materialSlots.contains { $0.flatMap { snapshot.materials[$0] }?.alphaMode == .blend } == true
            }
        }
        let names = names(cut.map { $0.map(\.part) }, settings.name, renews: true, in: snapshot)
        var working = snapshot, sets = zip(cut, names).map { group, name in
            var own = set
            own.name = name
            return (settings: own, layout: TextureSetLayout.Arranged(parts: group.map(\.part), height: 1, cuts: 0, density: 0, size: settings.size))
        }
        if settings.packs {
            sets = try arrange(cut, names, settings: set, images: snapshot.images, notes: &notes) { progress(0.1 * $0) }
            for part in sets.flatMap(\.layout.parts) {
                working.meshes[part.meshID] = part.drawn
                for id in part.ids {
                    guard part.isCopy, var data = working.objects[id]?.kind.meshData else { continue }
                    data.meshID = part.meshID
                    working.objects[id]?.kind = .mesh(data)
                }
            }
        }
        progress(0.1)

        let library = SurfaceImages(snapshot.images)
        var shapes = [ObjectID: SurfaceShape](), finished = [DrawnSet]()
        func surface(_ id: ObjectID) throws -> SurfaceShape {
            if let known = shapes[id] { return known }
            let made = try SurfaceShape(SurfaceWearBaker.surface(of: id, in: working, evaluator: evaluator))
            shapes[id] = made
            return made
        }
        for (number, set) in sets.enumerated() {
            let start = 0.1 + 0.8 * Double(number) / Double(sets.count), portion = 0.8 / Double(sets.count)
            var canvas = SetCanvas(size: set.settings.size), targets = [SetTarget]()
            for part in set.layout.parts {
                try Task.checkCancellation()
                guard let low = part.ids.first, let high = sources[low] else { continue }
                let shape = try surface(low), bounds = shape.mesh.bounds, world = snapshot.worldMatrix(objectID: low)
                let reach = settings.distance ?? max(1e-5, simd_length(bounds.max - bounds.min) * 0.05)
                let models = try high.map { id in (object: snapshot.objects[id], shape: try surface(id), world: snapshot.worldMatrix(objectID: id)) }
                var target = try SetTarget(part, shape: shape, size: set.settings.size, own: own, detail: nil, library: library, images: snapshot.images)
                target.detail = try SetDetail(sources: models, low: world, reach: reach, spacing: target.spacing, snapshot: snapshot, library: library)
                targets.append(target)
            }
            try canvas.prepare(targets, maps: settings.maps)
            for (i, target) in targets.enumerated() {
                try canvas.paint(target, number: i, maps: settings.maps)
                progress(start + portion * (Double(i) + 0.6) / Double(targets.count))
                for map in DetailMap.allCases where settings.maps.contains(map) {
                    try canvas.addGeometry(map, target, number: i, samples: settings.occlusionSamples)
                }
                progress(start + portion * Double(i + 1) / Double(targets.count))
            }
            guard canvas.shared <= canvas.drawn / 50 else {
                throw PolyCoreError.invalidOperation("The low-poly objects lie on top of each other in the UV map. Give them one shared map first, by turning on packing.")
            }
            guard canvas.drawn > 0 else {
                throw PolyCoreError.invalidOperation("No detailed surface was found near \(sets.count == 1 ? "the low-poly objects" : "the surfaces of ‘\(set.settings.name)’"). Put them in the same place, or raise the distance.")
            }
            finished.append(try finish(&canvas, layout: set.layout, targets: targets, settings: set.settings, maps: settings.maps, moves: settings.packs, label: "Bake Detail", in: snapshot))
        }
        let missed = Double(finished.reduce(0) { $0 + $1.missed }) / Double(max(1, finished.reduce(0) { $0 + $1.missed + $1.drawn }))
        if missed > 0.005 {
            notes.append("\(Int((missed * 100).rounded(.up)))% of the surface had no detailed model near it and was filled in from its surroundings. Check the pairs, or raise the distance.")
        }
        var overlapping = [ObjectID]()
        for part in sets.flatMap(\.layout.parts) {
            try Task.checkCancellation()
            // Mirrored halves share their place on purpose, so this is a note and not a refusal.
            let mesh = try part.own(part.drawn)
            guard let count = try? mesh.activatingUVLayer(part.newLayer).uvAnalyze().get().overlappingFaces.count, count > 0 else { continue }
            overlapping += part.ids.filter { !overlapping.contains($0) }
            notes.append("\(count) of \(mesh.faceCount) faces of ‘\(part.name)’ lie on each other in its UV map, so they show the same part of the images. "
                + (settings.packs ? "Mark cuts and unfold it if that is not wanted." : "If that is not wanted, bake again with a new shared UV map (pack)."))
        }
        var result = try put(finished, keepsMaps: set.keepsMaps, label: "Bake Detail", notes: notes, in: snapshot) { after in
            // Every set remembers the whole bake, because its sets are made again together.
            let materials = finished.compactMap { after.materials[$0.made.materialID] }
            guard let material = materials.first else { return [] }
            var marks = BakeMarks(after, evaluator: evaluator)
            let made = pairs.compactMap { marks.detail($0.low, high: $0.high, material: material) }
            guard made.count == pairs.count else { return [] }
            let record = BakeRecord(parts: made, recipe: .detail(settings))
            return materials.map { material in
                var material = material
                material.detailBake = record
                return .updateMaterial(material: material)
            }
        }
        result.overlapping = overlapping
        progress(1)
        return result
    }

    // MARK: - Checks

    /// Refuses materials that would look different afterwards, before any long work.
    private static func check(_ parts: [TextureSetPart], moves: Bool, splits: Bool, in snapshot: DocumentSnapshot) throws {
        let misfits = misfits(parts.flatMap(\.ids), moves: moves, splits: splits, in: snapshot)
        guard !misfits.isEmpty else { return }
        // A single broken material has advice of its own.
        if misfits.count == 1 {
            for part in parts {
                for slot in part.slots { _ = try SurfaceSource.check(part.materials[slot], images: snapshot.images, purpose: "add it to the texture set", patterns: true) }
            }
        }
        throw refusal(misfits)
    }

    // MARK: - Result

    /// One finished set, before it goes into the document.
    private struct DrawnSet {
        let made: TextureSetResult.Made
        let parts: [TextureSetPart]
        let used: Set<MaterialID?>
        /// Images and the material, meshes that become copies, new meshes, and who shows the material.
        var resources = [DocumentCommand](), copies = [DocumentCommand](), replace = [DocumentCommand](), assign = [DocumentCommand]()
        let drawn: Int
        let missed: Int
        let notes: [String]
    }

    private static func finish(_ canvas: inout SetCanvas, layout: TextureSetLayout.Arranged, targets: [SetTarget], settings: TextureSetSettings,
                               maps: Set<DetailMap>, moves: Bool, label: String, in snapshot: DocumentSnapshot) throws -> DrawnSet {
        try Task.checkCancellation()
        let parts = layout.parts
        let present = parts.flatMap { part in part.slots.compactMap { part.materials[$0] } }
        // Opacity comes with the color, from the detailed models or from the objects themselves. A detailed lantern has glass and metal,
        // so when those go to different sets, the simple model tells which of them this is.
        var opacity = AlphaMode.opaque
        let detailed = targets.filter { $0.part.piece == nil }.flatMap { $0.detail?.looks.flatMap { $0.values.map(\.material) } ?? [] }
        for source in maps.contains(.color) ? detailed + parts.filter({ $0.piece != nil }).flatMap({ $0.materials.values }) : present {
            if case .blend = source.alphaMode { opacity = .blend } else if case .mask = source.alphaMode, opacity == .opaque { opacity = .mask(cutoff: 0.5) }
        }
        let rows = Int((Double(settings.size) * layout.height).rounded())
        let made = try canvas.images(name: settings.name, rows: rows, padding: settings.padding, alpha: opacity != .opaque)
        let looks = targets.flatMap { $0.looks.values }
        var notes = [String](), seen = Set<String>()
        for note in targets.flatMap({ $0.looks.values.flatMap(\.notes) + ($0.detail?.notes ?? []) }) where seen.insert(note).inserted { notes.append(note) }

        // The material keeps its identity when these objects alone already show it, so making the set again does not pile up copies.
        let used = Set(parts.flatMap { part in part.slots.map { part.look($0) } }), own = ownMaterial(parts, in: snapshot)
        let kept = own?.name == settings.name ? own : nil
        var material = kept ?? MaterialResource(name: settings.name)
        if let model = looks.first?.material ?? parts.lazy.compactMap({ part in part.slots.lazy.compactMap { part.materials[$0] }.first }).first {
            material.clearcoatFactor = model.clearcoatFactor
            material.clearcoatRoughness = model.clearcoatRoughness
            material.sheenColor = model.sheenColor
            material.sheenRoughness = model.sheenRoughness
            material.transmissionFactor = model.transmissionFactor
            material.ior = model.ior
            material.tintDepth = model.tintDepth
            material.dispersion = model.dispersion
            material.iridescenceFactor = model.iridescenceFactor
            material.iridescenceThicknessNM = model.iridescenceThicknessNM
            material.subsurfaceFactor = model.subsurfaceFactor
            material.subsurfaceColor = model.subsurfaceColor
            material.skinProfile = model.skinProfile
            if model.skinProfile?.mask == true {
                // This set reserves red for occlusion. It cannot store both.
                material.skinProfile?.mask = false
                notes.append("The texture set uses red for occlusion. Its skin strength is uniform. Keep the source for the painted mask.")
            }
            material.anisotropy = model.anisotropy
            material.volumeDensity = model.volumeDensity
            material.hairRoughness = model.hairRoughness
            material.softEdges = model.softEdges
        }
        // The normal map holds them now.
        if made.images["normal"] != nil { material.softEdges = 0 }
        material.shaderGraph = nil
        // A bake writes its own afterwards.
        material.detailBake = nil
        material.surfacePattern = .none
        material.doubleSided = present.contains(where: \.doubleSided)
        if material.doubleSided, present.contains(where: { !$0.doubleSided }) { notes.append("The shared material shows both sides of every face, because one of the materials did.") }
        material.alphaMode = opacity
        func binding(_ key: String) -> TextureBinding? {
            made.images[key].map { TextureBinding(imageID: $0.id, wrapS: .clampToEdge, wrapT: .clampToEdge) }
        }
        material.baseColorFactor = .one
        material.baseColorTexture = binding("color")
        (material.metallicFactor, material.roughnessFactor) = (1, 1)
        material.metallicRoughnessTexture = binding("surface")
        material.occlusionTexture = canvas.hasOcclusion ? binding("surface") : nil
        material.occlusionStrength = 1
        material.normalTexture = binding("normal")
        material.normalScale = 1
        material.emissiveTexture = binding("glow")
        material.emissiveFactor = SIMD3(repeating: made.glow)

        // Without a map of its own, a layer that no longer belongs to the render map must not decide where the images go.
        var resources = made.images.sorted { $0.key < $1.key }.map { DocumentCommand.addImage(image: $0.value) }
        resources.append(kept == nil ? .createMaterial(material: material) : .updateMaterial(material: material))
        var assign = [DocumentCommand](), replace = [DocumentCommand](), copies = [DocumentCommand]()
        for part in parts {
            // One material needs one slot. Fewer slots mean fewer draw calls in a game.
            var mesh = part.placed
            let single = moves && part.slots != [0] && part.piece == nil
            // The first of several sets on one mesh changes it for all of them.
            let leads = part.piece.map { $0.number == 0 } ?? true
            if single { mesh = try mesh.setFaceAttributes(faceIDs: withExtendedLifetime(mesh) { mesh.faces.map(\.id) }, materialSlot: 0).get().mesh }
            if moves, !settings.keepsMaps { for layer in mesh.uvLayers where layer.id != part.newLayer { mesh = try mesh.removingLayer(layer.id) } }
            // Baked color holds the painted point colors too. Colors left on the simple model would count twice.
            let painted = maps.contains(.color) && mesh.cornerColors()?.contains { $0 != .one } == true
            if painted, let layer = mesh.renderColorLayerID {
                mesh = try mesh.replacingColorLayer(layer, colors: [SIMD4<Float>](repeating: .one, count: mesh.cornerCount))
                notes.append("Painted point colors of the low-poly objects are part of the image now, so their points turned white.")
            }
            if leads, moves || painted {
                if part.isCopy, let first = part.ids.first {
                    copies.append(.makeMeshUnique(objectID: first, newMeshID: part.meshID, sharedWith: Array(part.ids.dropFirst())))
                }
                replace.append(.replaceMesh(meshID: part.meshID, newMesh: mesh, label: label))
            }
            for id in part.ids {
                let count = snapshot.objects[id]?.kind.meshData?.materialSlots.count ?? 0
                let slots = (moves ? part.piece : nil).map { piece in Set([piece.number]).union(leads ? Set(min(piece.count, count)..<count) : []) }
                for slot in (slots ?? Set(part.slots).union(moves ? Set(0..<max(1, count)) : [])).sorted() {
                    assign.append(.assignMaterial(objectID: id, slotIndex: slot, materialID: material.id))
                }
            }
        }
        let spacing = targets.map(\.spacing).filter { $0.isFinite && $0 > 0 }.max() ?? 0
        let result = TextureSetResult.Made(materialID: material.id, name: material.name, images: made.images.mapValues(\.id), objectIDs: parts.flatMap(\.ids),
                                           width: settings.size, height: rows, coverage: Double(canvas.drawn) / Double(settings.size * rows),
                                           pointsPerMeter: spacing > 0 ? 1 / spacing : 0)
        return DrawnSet(made: result, parts: parts, used: used, resources: resources, copies: copies, replace: replace, assign: assign,
                        drawn: canvas.drawn, missed: canvas.missed, notes: notes)
    }

    /// Everything as one undo step.
    private static func put(_ sets: [DrawnSet], keepsMaps: Bool, label: String, notes: [String], weighs: Bool = false, in snapshot: DocumentSnapshot,
                            then: (DocumentSnapshot) throws -> [DocumentCommand] = { _ in [] }) throws -> TextureSetResult {
        // A mesh can go to one set and its copy to another, so copies are made while the mesh is still the old one.
        // Old materials may name a map that goes away, so they leave first.
        let replace = sets.flatMap(\.replace), assign = sets.flatMap(\.assign)
        let commands = sets.flatMap(\.resources) + sets.flatMap(\.copies) + (keepsMaps ? replace + assign : assign + replace)
        let after = try DocumentReducer.apply(command: .batch(commands: commands, label: label), to: snapshot, selection: SelectionState()).get().snapshot
        let command = DocumentCommand.batch(commands: commands + (try then(after)), label: label)

        var notes = notes, seen = Set(notes)
        for note in sets.flatMap(\.notes) where seen.insert(note).inserted { notes.append(note) }
        if let animation = snapshot.propertyAnimation {
            let owners = Set(sets.flatMap(\.used).compactMap { $0?.rawValue })
            if animation.curves.contains(where: { owners.contains($0.target.owner) }) || animation.drivers.contains(where: { owners.contains($0.target.owner) }) {
                notes.append("An animated material was drawn with the values it has at rest.")
            }
        }
        if sets.contains(where: { !$0.copies.isEmpty }) {
            notes.append("Objects with the same mesh but another look got meshes of their own, because each look needs its own place in the images.")
        }
        let drawn = sets.reduce(0) { $0 + $1.drawn }, missed = sets.reduce(0) { $0 + $1.missed }
        var old: TextureSetResult.Pictures?, new: TextureSetResult.Pictures?
        if weighs {
            let shown = Set(sets.flatMap(\.used).compactMap { $0.flatMap { snapshot.materials[$0] } }.flatMap { material in
                [material.baseColorTexture, material.normalTexture, material.metallicRoughnessTexture, material.occlusionTexture, material.emissiveTexture].compactMap { $0?.imageID }
            })
            let before = TextureSetResult.Pictures(shown.compactMap { snapshot.images[$0] })
            let now = TextureSetResult.Pictures(Set(sets.flatMap(\.made.images.values)).compactMap { after.images[$0] })
            (old, new) = (before, now)
            if let note = TextureSetResult.note(before, now) { notes.append(note) }
        }
        var result = TextureSetResult(command: command, sets: sets.map(\.made), materialsBefore: Set(sets.flatMap(\.used)).count,
                                      missed: Double(missed) / Double(max(1, missed + drawn)), notes: notes)
        (result.before, result.after) = (old, new)
        return result
    }
}

// MARK: - What is drawn

/// Detailed models around one low-poly object.
struct SetDetail: @unchecked Sendable {
    let shapes: [SurfaceShape]
    let looks: [[Int: SurfaceLook]]
    /// From the space of each model to that of the low-poly object, for directions.
    let turns: [simd_double3x3]
    let reach: Double
    let notes: [String]
    /// The models as one plain mesh in the space of the low-poly object.
    let joined: MeshHandle
    let trace: SurfaceTrace

    init(sources: [(object: SceneObject?, shape: SurfaceShape, world: simd_double4x4)], low: simd_double4x4, reach: Double, spacing: Double,
         snapshot: DocumentSnapshot, library: SurfaceImages) throws {
        guard abs(simd_determinant(low)) > 1e-18 else { throw PolyCoreError.invalidOperation("A low-poly object is scaled to nothing.") }
        let inverse = low.inverse, toLow = sources.map { inverse * $0.world }
        shapes = sources.map(\.shape)
        turns = toLow.map { m in
            simd_double3x3(SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z), SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                           SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)).inverse.transpose
        }
        looks = try sources.map { source in
            let slots = source.object?.kind.meshData?.materialSlots ?? []
            return Dictionary(uniqueKeysWithValues: try source.shape.usedSlots.map { slot in
                let material = (slots.indices.contains(slot) ? slots[slot] : nil).flatMap { snapshot.materials[$0] }
                return (slot, try SurfaceLook(material, slot: slot, shape: source.shape, layer: source.shape.mesh.renderUVLayerID, world: source.world,
                                              spacing: spacing, library: library, images: snapshot.images, purpose: "bake it"))
            })
        }
        notes = looks.flatMap { $0.values.flatMap(\.notes) }
        self.reach = reach
        joined = try TextureSetLayout.Flat(zip(shapes, toLow).map { ($0.mesh, $1, nil) }).mesh
        trace = try SurfaceTrace(shapes.map(\.mesh), toTarget: toLow)
    }
}

final class SurfaceTrace: @unchecked Sendable {
    private let ref: PGSurfaceTraceRef

    init(_ meshes: [MeshHandle], toTarget: [simd_double4x4]) throws {
        var made: PGSurfaceTraceRef?
        let refs: [PGMeshRef?] = meshes.map(\.rawRef), matrices = toTarget.map(\.pgMat4d)
        let status = withExtendedLifetime(meshes) { pg_surface_trace_begin(refs, matrices, refs.count, &made) }
        guard status == PG_OK, let made else { throw PolyCoreError.invalidOperation("The detailed models could not be read.") }
        ref = made
    }

    deinit { pg_surface_trace_end(ref) }

    func find(_ points: [PGVec3d], _ normals: [PGVec3d], reach: Double, into hits: inout [PGTraceHit]) {
        _ = pg_surface_trace_find(ref, points, normals, points.count, reach, reach * 2, &hits)
    }
}

struct SetTarget: @unchecked Sendable {
    let part: TextureSetPart
    let shape: SurfaceShape
    let looks: [Int: SurfaceLook]
    let tangents: [SIMD4<Float>]
    /// World meters between two image points.
    let spacing: Double
    var detail: SetDetail?

    /// - Parameter own: Whether the present materials of the object are needed.
    init(_ part: TextureSetPart, shape: SurfaceShape, size: Int, own: Bool, detail: SetDetail?, library: SurfaceImages,
         images: [ImageID: ImageResource]) throws {
        self.part = part
        self.shape = shape
        self.detail = detail
        // Other faces of the mesh can belong to another set.
        var areas = (surface: 0.0, map: 0.0)
        for slot in part.passes {
            let some = try shape.areas(slot: slot, layer: part.newLayer, world: part.world)
            areas = (areas.surface + some.surface, areas.map + some.map)
        }
        guard areas.map > 0 else { throw PolyCoreError.invalidOperation("‘\(part.name)’ has no UV map. Unwrap it, or turn on packing.") }
        let spacing = (areas.surface / areas.map).squareRoot() / Double(size)
        self.spacing = spacing
        tangents = try shape.tangents(part.newLayer)
        looks = own ? Dictionary(uniqueKeysWithValues: try (part.piece == nil ? shape.usedSlots : part.slots).map { slot in
            (slot, try SurfaceLook(part.materials[slot], slot: slot, shape: shape, layer: part.layer, world: part.world, spacing: spacing,
                                   library: library, images: images, purpose: "add it to the texture set"))
        }) : [:]
    }
}

// MARK: - Canvas

struct SetCanvas {
    let size: Int
    private(set) var drawn = 0
    private(set) var missed = 0
    /// Points that two objects claim.
    private(set) var shared = 0
    private(set) var hasOcclusion = false
    private let color: NodePixels
    /// Red is occlusion, green roughness and blue metal.
    private let surface: NodePixels
    /// One more than the number of the target that owns a point. Zero is free.
    private var owner: [UInt16]
    private var normal: NodePixels?
    private var glow: [SIMD3<Float>]?
    private var extra = [DetailMap: NodePixels]()
    private var lease: ResourceLease?

    init(size: Int) {
        self.size = size
        color = NodePixels(count: size * size * 4, repeating: 255)
        surface = NodePixels(count: size * size * 4, repeating: 255)
        owner = [UInt16](repeating: 0, count: size * size)
    }

    mutating func prepare(_ targets: [SetTarget], maps: Set<DetailMap>) throws {
        let looks = targets.flatMap { $0.looks.values }, details = targets.flatMap { $0.detail?.looks.flatMap(\.values) ?? [] }
        let count = size * size
        lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: count * 40), priority: .foreground)
        hasOcclusion = maps.contains(.occlusion) || looks.contains(where: \.hasOcclusion)
        if maps.contains(.normal) || looks.contains(where: \.hasBumps) {
            let flat = NodePixels(count: count * 4)
            for i in 0..<count { flat.set(i, 128, 128, 255, 255) }
            normal = flat
        }
        if (maps.contains(.glow) ? details : looks).contains(where: \.glows) { glow = [SIMD3<Float>](repeating: .zero, count: count) }
        for map in maps where !map.isShown {
            let gray = NodePixels(count: count * 4, repeating: 128)
            for i in 0..<count { gray.set(i, 128, 128, 128, 255) }
            extra[map] = gray
        }
    }

    /// Draws one object. A point belongs to the first object that covers it.
    mutating func paint(_ target: SetTarget, number: Int, maps: Set<DetailMap>) throws {
        let size = size, band = max(8, 65_536 / size), mark = UInt16(number + 1)
        let sampler = try SurfaceWearSampler(mesh: target.shape.mesh.settingRenderUVLayer(target.part.newLayer))
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * band)
        defer { texels.deallocate() }
        let stretch = surfaceStretch(target.part.world)
        let shape = target.shape, tangents = target.tangents, looks = target.looks, detail = target.detail
        let color = color, surface = surface, normal = normal, glows = glow != nil
        var glow = glow ?? [], counts = [SIMD3<Int>](repeating: .zero, count: size)
        self.glow = nil
        try owner.withUnsafeMutableBufferPointer { owner in
            try glow.withUnsafeMutableBufferPointer { glow in
                try counts.withUnsafeMutableBufferPointer { counts in
                    for slot in target.part.passes { for start in stride(from: 0, to: size, by: band) {
                        try Task.checkCancellation()
                        let rows = start..<min(size, start + band)
                        guard try sampler.read(slot: slot, size: size, rows: rows, masks: false, into: texels).covered > 0 else { continue }
                        // Every iteration writes only its own row.
                        nonisolated(unsafe) let owner = owner, glow = glow, counts = counts, texels = texels
                        DispatchQueue.concurrentPerform(iterations: rows.count) { row in
                            let y = start + row
                            var registers = [MaterialIR.Register](), xs = [Int](), tally = SIMD3<Int>.zero
                            for x in 0..<size where texels[row * size + x].corner.0 != .max {
                                if owner[y * size + x] == 0 { xs.append(x) } else if owner[y * size + x] != mark { tally.z += 1 }
                            }
                            guard !xs.isEmpty else { counts[y] &+= tally; return }
                            var hits = [PGTraceHit]()
                            if let detail {
                                hits = [PGTraceHit](repeating: PGTraceHit(), count: xs.count)
                                let places = xs.map { SurfacePoint(texels[row * size + $0]) }
                                detail.trace.find(places.map { p in let v = p.mix(shape.positions); return PGVec3d(x: v.x, y: v.y, z: v.z) },
                                                  places.map { p in let v = shape.normal(p); return PGVec3d(x: v.x, y: v.y, z: v.z) },
                                                  reach: detail.reach, into: &hits)
                            }
                            for (i, x) in xs.enumerated() {
                                let p = SurfacePoint(texels[row * size + x]), pixel = y * size + x
                                let look = looks[shape.slots[p.corner.0]]
                                var v = look?.value(p, registers: &registers) ?? SurfaceLook.Value()
                                var direction = normal == nil ? SIMD3<Double>.zero : look?.normal(p) ?? shape.normal(p)
                                if let detail {
                                    let hit = hits[i], source = Int(hit.source)
                                    guard hit.source != .max, let from = detail.looks[source][detail.shapes[source].slots[Int(hit.corner.0)]] else {
                                        tally.y += 1
                                        continue
                                    }
                                    let q = SurfacePoint(hit)
                                    let there = from.value(q, registers: &registers)
                                    if maps.contains(.color) {
                                        v.color = there.color
                                        v.alpha = there.alpha
                                        if let tint = detail.shapes[source].tint {
                                            let t = q.mix(tint)
                                            v.color = simd_clamp(v.color * SIMD3(t.x, t.y, t.z), .zero, .one)
                                        }
                                    }
                                    if maps.contains(.roughness) { v.roughness = there.roughness }
                                    if maps.contains(.metal) { v.metal = there.metal }
                                    if maps.contains(.glow) { v.glow = there.glow }
                                    if maps.contains(.normal) { direction = surfaceUnit(detail.turns[source] * from.normal(q), or: direction) }
                                }
                                owner[pixel] = mark
                                tally.x += 1
                                color.set(pixel, ColorService.linearToSRGB8(Float(v.color.x)), ColorService.linearToSRGB8(Float(v.color.y)),
                                          ColorService.linearToSRGB8(Float(v.color.z)), ColorService.linearToUInt8(Float(v.alpha)))
                                surface.set(pixel, ColorService.linearToUInt8(Float(v.occlusion)), ColorService.linearToUInt8(Float(v.roughness)),
                                            ColorService.linearToUInt8(Float(v.metal)), 255)
                                if glows { glow[pixel] = SIMD3<Float>(simd_min(v.glow, SIMD3(repeating: 1e6))) }
                                if let normal {
                                    let n = SurfaceFrame(normal: shape.normal(p), tangent: p.mix(tangents), stretch: stretch).local(direction / stretch)
                                    normal.set(pixel, ColorService.linearToUInt8(Float(n.x * 0.5 + 0.5)), ColorService.linearToUInt8(Float(n.y * 0.5 + 0.5)),
                                               ColorService.linearToUInt8(Float(n.z * 0.5 + 0.5)), 255)
                                }
                            }
                            counts[y] &+= tally
                        }
                    } }
                }
            }
        }
        if glows { self.glow = glow }
        let total = counts.reduce(.zero, &+)
        drawn += total.x
        missed += total.y
        shared += total.z
    }

    /// Occlusion, curvature and height come from the shape of the detailed models alone.
    mutating func addGeometry(_ map: DetailMap, _ target: SetTarget, number: Int, samples: Int) throws {
        let kind: BakeMapType
        switch map {
        case .occlusion: kind = .ambientOcclusion
        case .curvature: kind = .curvature
        case .height: kind = .height
        default: return
        }
        guard let detail = target.detail else { return }
        try Task.checkCancellation()
        let made = try target.part.own(target.shape.mesh).bakeTile(from: detail.joined, mapType: kind, width: size, height: size, uvLayerID: target.part.newLayer,
                                                  cageDistance: detail.reach, aoSamples: samples, margin: 2, closestFallback: true)
        let mark = UInt16(number + 1), surface = surface, other = extra[map]
        made.rgba8.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for i in owner.indices where owner[i] == mark {
                let value = bytes[i * 4]
                if map == .occlusion { surface.bytes[i * 4] = value } else { other?.set(i, value, value, value, 255) }
            }
        }
    }

    /// Fills the space around the pieces and packs the first rows, which hold all of them, into images.
    func images(name: String, rows: Int, padding: Int, alpha: Bool) throws -> (images: [String: ImageResource], glow: Double) {
        let covered = owner.map { $0 == 0 ? UInt8(0) : 1 }, size = size
        var jobs: [(key: String, title: String, pixels: NodePixels, srgb: Bool, alpha: Bool, mean: Bool)] = [
            ("color", "Color", color, true, alpha, true), ("surface", "Surface", surface, false, false, true)]
        if let normal { jobs.append(("normal", "Normal", normal, false, false, false)) }
        var peak: Float = 0
        if let glow {
            peak = glow.reduce(0) { max($0, $1.max()) }
            if peak > 0 {
                let pixels = NodePixels(count: size * size * 4)
                for i in glow.indices {
                    let c = glow[i] / peak
                    pixels.set(i, ColorService.linearToSRGB8(c.x), ColorService.linearToSRGB8(c.y), ColorService.linearToSRGB8(c.z), 255)
                }
                jobs.append(("glow", "Glow", pixels, true, false, true))
            }
        }
        for (map, pixels) in extra { jobs.append((map.rawValue, map.displayName, pixels, false, false, false)) }
        var images = [String: ImageResource]()
        for job in jobs {
            try Task.checkCancellation()
            let bytes = job.pixels.bytes
            if job.mean {
                // Small versions of an image average all of it, so the empty part takes the mean of the painted part.
                var sum = SIMD4<Int>.zero, count = 0
                for i in covered.indices where covered[i] != 0 {
                    sum &+= SIMD4(Int(bytes[i * 4]), Int(bytes[i * 4 + 1]), Int(bytes[i * 4 + 2]), Int(bytes[i * 4 + 3]))
                    count += 1
                }
                if count > 0 {
                    let mean = (0..<4).map { UInt8((sum[$0] + count / 2) / count) }
                    for i in covered.indices where covered[i] == 0 { job.pixels.set(i, mean[0], mean[1], mean[2], mean[3]) }
                }
            }
            var pixels = Array(bytes)
            SurfaceWearSampler.dilate(&pixels, covered: covered, size: size, steps: padding)
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels.prefix(size * rows * 4)), width: size, height: rows, isSRGB: job.srgb, preserveAlpha: job.alpha).get()
            images[job.key] = ImageResource(name: "\(name) \(job.title).png", format: .png, width: size, height: rows, encodedBytes: png)
        }
        return (images, Double(min(peak, 1e6)))
    }
}
