import Foundation
import PolyCore
import simd

/// Gives plain materials the surface of what they are made of: grain, relief, uneven shine, soft light inside and worn
/// edges. Shapes and colors stay as they are, so a low-poly scene still looks like itself.
public enum RealisticTouch {
    /// What it adds. Each can be left out.
    public enum Part: String, CaseIterable, Sendable {
        case grain, relief, shine, inside, edges

        public var name: String {
            switch self {
            case .grain: "Grain"
            case .relief: "Relief"
            case .shine: "Uneven Shine"
            case .inside: "Light Inside"
            case .edges: "Worn Edges"
            }
        }

        public var explanation: String {
            switch self {
            case .grain: "Fine texture in the color, such as wood grain or specks in stone."
            case .relief: "Small bumps, joints and scratches that catch the light."
            case .shine: "Some places reflect more than others, as on real things."
            case .inside: "Light shines a little way into skin, leaves and wax."
            case .edges: "Edges rubbed bare and dirt in the corners of wood, metal and stone."
            }
        }
    }

    public struct Change: Sendable, Equatable {
        /// Stays the same when the same scene is asked again, so that a correction finds its way back.
        public let key: String
        public let material: MaterialID
        public let name: String
        /// The drawn surface that lies under the color now.
        public let surface: RealMaterial.ID
        public let surfaceName: String
        /// False where no name says what it is. Color, shine and shape made the guess then.
        public let isNamed: Bool
    }

    public struct Result: Sendable {
        /// One undo step. Nothing changes until it is committed. Nil when nothing is left to improve.
        public let command: DocumentCommand?
        public let changes: [Change]
        /// The parts that have something to do here, also those that were left out.
        public let offered: Set<Part>
        public let wornObjects: Int
        public let notes: [String]
        public var stage = Stage.done
    }

    /// How far a result is. Everything after the sketch is good enough to keep.
    public enum Stage: Int, Sendable, Comparable {
        /// Small pictures, to see it at once.
        case sketch
        /// Full pictures. Worn edges are still coming.
        case surfaces
        case done

        public static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    /// Where the person looks from. What is large in view gets its worn edges first, and larger pictures.
    public struct Viewer: Sendable {
        let eye, ahead: SIMD3<Double>

        public init(eye: SIMD3<Double>, target: SIMD3<Double>) {
            let way = target - eye, length = simd_length(way)
            (self.eye, ahead) = (eye, length > 0 ? way / length : [0, 0, -1])
        }

        /// Its size over its distance. Things behind the person count for little.
        func apparentSize(of id: ObjectID, in snapshot: DocumentSnapshot) -> Double {
            guard let bounds = (snapshot.objects[id]?.kind.meshData).flatMap({ snapshot.meshes[$0.meshID]?.bounds }), bounds.isValid else { return 0 }
            let place = snapshot.worldMatrix(objectID: id), center = place * SIMD4((bounds.min + bounds.max) / 2, 1)
            let size = simd_length(bounds.max - bounds.min) * cbrt(abs(simd_determinant(place.upperLeft3x3)))
            let way = SIMD3(center.x, center.y, center.z) - eye, distance = max(simd_length(way), size / 2, 1e-6)
            return size / distance * (simd_dot(way, ahead) > -size / 2 ? 1 : 0.05)
        }
    }

    /// Keeps the worn edges between previews of the same scene, so that switching a part or correcting a guess is quick.
    public final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private var scene: DocumentSnapshot?
        private var kept = SurfaceWearBaker.Kept()
        public init() {}

        /// Starts over when the scene is another one.
        func edges(for snapshot: DocumentSnapshot) -> SurfaceWearBaker.Kept {
            lock.withLock {
                if scene != snapshot { (scene, kept) = (snapshot, SurfaceWearBaker.Kept()) }
                return kept
            }
        }
    }

    public static let label = "Make It Realistic"
    /// What a person can pick instead of a guess.
    public static let choices: [(name: String, surface: RealMaterial.ID)] = [
        ("Wood", "oak-natural"), ("Metal", "silver-worn"), ("Stone", "limestone"), ("Cloth", "linen"), ("Skin", "skin-light"), ("Leaf", "leaf-green"),
        ("Fine Grain", quiet)]
    /// For everything nobody can tell. It only takes the plastic look away.
    static let quiet: RealMaterial.ID = "plaster-smooth"
    /// Wear needs pictures of its own for every shape, and every object with it is drawn by itself. So a big scene gets it only on some.
    public static let maximumWornShapes = 24, maximumWornObjects = 96
    /// Width of the drawn pictures. They only lie under a plain color, and a street full of larger ones would fill the graphics memory.
    static let detail = 1024, sketchDetail = 128

    /// What the words in names say, from what tells most to what tells least. A "Slate Board" is slate and a "Canvas Terracotta" is
    /// cloth. Among equals the last one wins: a "Stone Oak Door" is made of oak.
    static let tellings: [[String: RealMaterial.ID]] = {
        func words(_ lines: [(RealMaterial.ID, String)]) -> [String: RealMaterial.ID] {
            var words = [String: RealMaterial.ID]()
            for (id, list) in lines { for word in list.split(separator: " ") { words[String(word)] = id } }
            return words
        }
        return [
            // Materials.
            words([("oak-natural", "wood wooden oak timber"), ("walnut", "walnut"), ("cherry", "cherrywood"), ("maple", "maple"), ("mahogany", "mahogany"),
                   ("ebony", "ebony"), ("pine-knotty", "pine"), ("teak-deck", "teak"), ("barn-wood", "driftwood"), ("bark-oak", "bark"), ("bark-birch", "birch"),
                   ("limestone", "stone limestone"), ("granite-rough", "granite"), ("sandstone", "sandstone"), ("marble-white", "marble"),
                   ("brick-old", "brick bricks"), ("plaster-old", "plaster"), ("stucco", "stucco"), ("concrete-rough", "concrete cement"), ("asphalt", "asphalt tarmac"),
                   ("silver-worn", "metal"), ("steel-brushed", "steel"), ("iron-cast", "iron"), ("aluminum-blasted", "aluminum aluminium tin"), ("titanium", "titanium"),
                   ("brass-satin", "brass"), ("linen", "fabric cloth linen cotton textile canvas"), ("denim", "denim"), ("wool-knit", "wool"),
                   ("velvet", "velvet"), ("silk", "silk satin"), ("leather-brown", "leather"), ("porcelain", "porcelain china"), ("stoneware", "ceramic pottery stoneware"),
                   ("plastic-textured", "plastic"), ("rubber", "rubber"), ("skin-light", "skin"), ("wax", "wax"), ("honey-creamy", "honey"), ("paper", "paper"), ("cardboard", "cardboard"),
                   ("cork", "cork"), ("burlap", "burlap")]),
            // Materials that are also names of colors, or lie on top of something else.
            words([("tile-terracotta", "terracotta"), ("slate", "slate"), ("gold-polished", "gold golden"), ("silver-worn", "silver"), ("brass-satin", "bronze"),
                   ("copper-hammered", "copper"), ("chrome", "chrome"), ("iron-rusty", "rust rusty"), ("moss", "moss mossy"), ("snow", "snow snowy"),
                   ("mud-cracked", "mud clay"), ("sand-beach", "sand"), ("soil", "soil dirt earth"), ("porcelain", "glaze glazed")]),
            // Things that are usually made of it.
            words([("oak-natural", "plank board lumber beam crate barrel furniture fence log"), ("teak-deck", "deck"), ("barn-wood", "barn"), ("bark-oak", "trunk branch twig stump"),
                   ("leaf-green", "leaf leaves foliage petal petals fern ivy"), ("grass-short", "grass lawn meadow turf"), ("soil", "ground"), ("sand-beach", "beach"),
                   ("sand-rippled", "dune desert"), ("granite-rough", "rock boulder cliff mountain"), ("cobblestone", "cobble cobblestone cobbles"),
                   ("pebbles", "pebble pebbles"), ("gravel", "gravel"), ("asphalt", "road"),
                   ("linen", "shirt pants trousers dress skirt coat jacket vest cape cloak hoodie apron glove gloves curtain sail awning laundry washing"),
                   ("denim", "jeans"), ("wool-knit", "knit knitted sweater scarf sock socks"), ("leather-brown", "boot boots shoe shoes belt"),
                   ("burlap", "rope sack"), ("rubber", "tire tires tyre tyres"), ("wax", "candle")])
        ]
    }()

    /// Things that look wrong with a rough skin. They stay as they are.
    static let untouched: Set<String> = ["eye", "eyes", "iris", "pupil", "tooth", "teeth", "hair", "fur", "feather", "feathers", "lash", "lashes", "brow", "brows",
                                         "glow", "sky", "screen"]
    /// The same, unless another word says what it is made of: a "Water Barrel" is wood.
    static let clear: Set<String> = ["glass", "water", "puddle", "lace", "mirror", "ice", "liquid"]

    static func parts(of name: String) -> [String] {
        var parts = [String](), current = "", wasLower = false
        for letter in name {
            if !letter.isLetter || (letter.isUppercase && wasLower) {
                if !current.isEmpty { parts.append(current.lowercased()) }
                current = ""
            }
            if letter.isLetter { current.append(letter) }
            wasLower = letter.isLowercase
        }
        if !current.isEmpty { parts.append(current.lowercased()) }
        return parts
    }

    static func surface(named name: String) -> RealMaterial.ID? {
        let parts = Array(parts(of: name).reversed())
        for words in tellings {
            for part in parts {
                if let id = words[part] { return id }
                if part.hasSuffix("s"), let id = words[String(part.dropLast())] { return id }
            }
        }
        return nil
    }

    private static let plants: Set<String> = ["tree", "trees", "bush", "bushes", "shrub", "hedge", "plant", "plants", "flower", "flowers", "palm", "vine", "vines"]

    /// What color and shape say where no name does. Nil when they say nothing either.
    /// - Parameter words: The parts of the material's name.
    static func guess(color: SIMD3<Double>, words: [String] = [], objects: [SceneObject], in snapshot: DocumentSnapshot) -> RealMaterial.ID? {
        let green = color.y > color.x * 1.15 && color.y > color.z * 1.3, brown = color.x > color.y * 1.15 && color.y > color.z * 1.1 && color.x < 0.45
        // On a person, these are clothes.
        if objects.contains(where: { $0.kind.meshData?.skinBinding != nil }), !["top", "bottom", "outfit", "clothes"].allSatisfy({ !words.contains($0) }) { return "linen" }
        guard green || brown else { return nil }
        if objects.contains(where: { !plants.isDisjoint(with: parts(of: $0.name)) }) { return green ? "leaf-green" : "bark-oak" }
        guard green, let object = objects.first, let data = object.kind.meshData, let bounds = snapshot.meshes[data.meshID]?.bounds, bounds.isValid else { return nil }
        let size = (bounds.max - bounds.min) * simd_abs(object.transform.scale), longest = simd_reduce_max(size)
        guard longest > 0, simd_reduce_min(size) < longest * 0.06 else { return nil }
        // Thin and green is a lawn when it lies flat and is large, and a leaf otherwise.
        return size.y == simd_reduce_min(size) && longest > 2 ? "grass-short" : "leaf-green"
    }

    /// Why a material is left alone, or nil when it is plain.
    static func reasonToSkip(_ material: MaterialResource) -> String? {
        if material.anime != nil { return "is drawn in the anime look" }
        if material.shaderGraph != nil { return "has nodes" }
        if !material.referencedImageIDs.isEmpty || material.realSize != nil { return "already has pictures" }
        if material.surfacePattern != .none { return "already has a pattern" }
        if simd_reduce_max(material.emissiveFactor) > 0.05 { return "glows" }
        if material.alphaMode != .opaque || material.transmissionFactor > 0.05 || material.volumeDensity > 0 { return "is see-through" }
        if material.hairRoughness > 0 || !untouched.isDisjoint(with: parts(of: material.name)) { return "is a detail that should stay smooth" }
        let isNamed = surface(named: material.name) != nil
        if !isNamed, !clear.isDisjoint(with: parts(of: material.name)) || material.roughnessFactor < 0.2 && material.metallicFactor < 0.5 {
            return "is smooth, like glass or water"
        }
        return nil
    }

    /// Says beforehand when little or nothing will look different, so that nobody waits for more. Nil when much will.
    static func expectation(changing: Int, of count: Int, unsure: Int, steps: Int) -> String? {
        if changing == 0 { return "Nothing here will change." }
        if changing * 4 <= count { return "Only \(changing) of \(count) objects will change." }
        if unsure * 4 >= steps * 3 { return "This will be subtle, because names and colors don’t say what most of it is made of. Pick a surface to see more." }
        return nil
    }

    private static func wearPreset(_ kind: RealMaterial) -> SurfaceWearPreset? {
        switch kind.family {
        case "Wood": .wood
        case "Metal": .bareMetal
        case "Stone", "Walls": .stone
        default: nil
        }
    }

    // A water surface is an optical material. Never paint grain over it, or infer
    // water from something like "Water Barrel" or from a blue color alone.
    private static func waterName(_ name: String) -> Bool {
        ["water", "calm water", "pond water", "lake water", "pool water", "ocean water", "puddle"].contains(parts(of: name).joined(separator: " "))
    }

    private static func plainWater(_ material: MaterialResource) -> Bool {
        guard waterName(material.name),
              material.colorLink == nil, material.transmissionFactor == 0, material.metallicFactor == 0,
              material.ior == 1.5, material.roughnessFactor == 0.5 else { return false }
        var plain = material
        plain.name = "Plain"
        return reasonToSkip(plain) == nil
    }

    // Only finished pictures use traced reflections. The viewport finds a flat
    // mirror when it can and otherwise uses the visible part of the scene.
    private static func studio(_ scene: DocumentSnapshot, water: Bool, weather: WeatherSettings.Kind?,
                               notes: inout [String]) -> [DocumentCommand] {
        var commands = [DocumentCommand]()
        var env = scene.environment
        var existing = false, luminous = false, daylight = env.sunSky != nil
        var visible = [ObjectID](), softened = 0
        for id in scene.objectOrder {
            guard let object = scene.objects[id], scene.effectiveRenderVisible(objectID: id) else { continue }
            if let mesh = object.kind.meshData {
                visible.append(id)
                if mesh.materialSlots.contains(where: { slot in
                    guard let slot, let material = scene.materials[slot] else { return false }
                    return simd_reduce_max(material.emissiveFactor) > 0.05
                }) { luminous = true }
            }
            if (object.volume?.look.firelight ?? 0) > 0 { existing = true; luminous = true }
            guard var light = object.kind.lightData, light.intensity > 0 else { continue }
            existing = true
            guard light.castsShadows else { continue }
            if case .directional = light.kind { daylight = true }
            guard !scene.effectiveLocked(objectID: id), light.shaping == .standard else { continue }
            switch light.kind {
            case .directional: light.shaping.sunAngleDegrees = LightShaping.newSunAngle
            case .point, .spot: light.shaping.sourceRadius = LightShaping.newLampRadius
            case .area: continue
            }
            commands.append(.updateLight(objectID: id, light: light))
            softened += 1
        }
        if softened > 0 { notes.append("Softened hard shadows without changing light positions or power.") }
        if !scene.realisticSurfaces { commands.append(.setRealisticSurfaces(true)) }
        let box = MeasurementTools.worldBounds(objectIDs: visible, in: scene)
        let span = simd_length(box.max - box.min)
        if daylight && env.atmosphere == .clear && box.isValid && span.isFinite && span > 0.001 {
            // A small optical depth across the scene, independent of its size.
            env.atmosphere = AtmosphereSettings(fogDensity: min(0.045 / span, 0.03), fogHeightFalloff: 0,
                                                fogStartDistance: span * 0.1, fogMaxOpacity: 0.14)
            notes.append("Added light haze to reveal the sunbeams.")
        }
        if daylight && env.atmosphere.isActive && env.sunShafts == 0 { env.sunShafts = 0.65 }
        if water && env.waterLight == 0 {
            env.waterLight = 0.7
            notes.append("Enabled moving light patterns below the water.")
        }
        env.postProcess.toneMapper = .aces
        if !existing && !luminous && env.preset == .studio && env.sunSky == nil && env.hdriImageID == nil {
            if box.isValid && span.isFinite && (0.001...1000).contains(span) {
                let target = (box.max + box.min) / 2
                let eye = target + SIMD3<Double>(-0.55, 0.88, 0.56) * span
                let lamp = LightData(kind: .area(width: span * 0.8, height: span * 0.65),
                                     color: [1, 0.94, 0.85], intensity: 3.0 * span * span, castsShadows: true)
                let key = SceneObject(name: "Soft key", collectionID: scene.rootCollectionID,
                                      transform: CameraMath.cameraWorldTransform(eye: eye, target: target), kind: .light(lamp))
                commands.append(.addObject(object: key))
                notes.append("Added a broad key light sized to the visible scene.")
            }
        } else {
            notes.append("Kept the existing lights and camera.")
        }
        if !env.postProcess.ssaoEnabled {
            env.postProcess.ssaoEnabled = true
            env.postProcess.ssaoSurroundingsOnly = true
        }
        if luminous && !env.postProcess.bloomEnabled {
            env.postProcess.bloomEnabled = true
            env.postProcess.bloomIntensity = 0.08
        }
        if let weather { env.weather = WeatherSettings(kind: weather) }
        if env != scene.environment { commands.append(.updateEnvironment(env)) }
        if scene.renderSettings.realistic == nil {
            var output = scene.renderSettings
            output.realistic = PathTracerSettings(samplesPerPixel: 64, maxBounces: 8, enableDenoiser: true)
            commands.append(.updateRenderSettings(output))
        }
        return commands
    }

    /// - Parameters:
    ///   - ids: The objects to improve. Materials they share with other objects are copied first, so those stay as they are.
    ///   - surface: One surface for everything, instead of what the names say.
    ///   - corrections: Surfaces for single changes, by their `key`.
    ///   - without: Parts to leave out.
    ///   - pixels: Width of the drawn pictures. Leave it out for full detail.
    ///   - memory: Pass the same one again to try variations of one scene quickly.
    ///   - viewer: Leave it out to go by the order of the objects.
    ///   - progress: From 0 to 1, on the calling thread.
    ///   - show: Gets everything there is so far, on the calling thread: a sketch at once, then the full surfaces, then worn edges as they
    ///     come. Each result stands for itself and replaces the one before.
    public static func make(objects ids: [ObjectID], in snapshot: DocumentSnapshot, surface wanted: RealMaterial.ID? = nil,
                            corrections: [String: RealMaterial.ID] = [:], without: Set<Part> = [],
                            sceneLook: Bool = false, weather: WeatherSettings.Kind? = nil, pixels: Int? = nil, evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden), memory: Memory = Memory(), viewer: Viewer? = nil,
                            progress: (Double) -> Void = { _ in }, show: ((Result) -> Void)? = nil) throws -> Result {
        let kinds = Dictionary(RealMaterial.all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in (wanted.map { [$0] } ?? []) + Array(corrections.values) where kinds[id] == nil {
            throw PolyCoreError.invalidOperation("There is no surface called ‘\(id)’.")
        }
        let wear = !without.contains(.edges)
        var seen = Set<ObjectID>(), notes = [String](), locked = 0, offered = Set<Part>()
        let ids = ids.filter { id in
            guard seen.insert(id).inserted, snapshot.objects[id]?.kind.meshData != nil else { return false }
            if snapshot.effectiveLocked(objectID: id) { locked += 1; return false }
            return true
        }
        guard !ids.isEmpty else { throw PolyCoreError.invalidOperation(locked > 0 ? "Everything here is locked. Unlock it first." : "Select a shape first.") }
        if locked > 0 { notes.append("\(locked) locked \(locked == 1 ? "object stays" : "objects stay") as before.") }

        // Every use of a material in reach. An empty slot is the plain gray surface.
        struct Use { let object: ObjectID, slot: Int }
        var uses = [MaterialID?: [Use]](), order = [MaterialID?]()
        for id in ids {
            guard let data = snapshot.objects[id]?.kind.meshData else { continue }
            for (slot, material) in (data.materialSlots.isEmpty ? [nil] : data.materialSlots).enumerated() {
                if uses[material] == nil { order.append(material) }
                uses[material, default: []].append(Use(object: id, slot: slot))
            }
        }
        // Colors that follow another one would change along with it, or stop following.
        let linked = Set(snapshot.materials.values.compactMap { $0.colorLink?.material })
        let reach = Set(ids)
        var skipped = [String: [String]](), surfaces = [ObjectID: Set<RealMaterial.ID>]()
        /// What one material, or the empty slots of one kind, turns into.
        struct Step {
            let key: String, original: MaterialResource?, uses: [Use], kind: RealMaterial, isNamed: Bool
            /// The material to change, or a new one.
            let start: MaterialResource
            let bends: Double?, keepsColor: Bool
        }
        var steps = [Step]()
        var water = false, optics = [DocumentCommand]()
        for materialID in order {
            try Task.checkCancellation()
            guard var places = uses[materialID] else { continue }
            if sceneLook, materialID == nil, wanted == nil, !without.contains(.shine) {
                let ponds = places.filter { waterName(snapshot.objects[$0.object]?.name ?? "") }
                if !ponds.isEmpty {
                    let surface = MaterialResource(name: "Water", roughnessFactor: 0.055, transmissionFactor: 0.92, ior: 1.333)
                    optics.append(.createMaterial(material: surface))
                    for pond in ponds {
                        optics.append(.assignMaterial(objectID: pond.object, slotIndex: pond.slot, materialID: surface.id))
                        if snapshot.effectiveRenderVisible(objectID: pond.object) { water = true }
                    }
                    places.removeAll { waterName(snapshot.objects[$0.object]?.name ?? "") }
                    notes.append("Added a clear water surface to the unpainted water.")
                    if places.isEmpty { continue }
                }
            }
            let original = materialID.flatMap { snapshot.materials[$0] }
            if sceneLook, var liquid = original, places.contains(where: { snapshot.effectiveRenderVisible(objectID: $0.object) }) {
                if liquid.isWater { water = true }
                // Only convert a plain placeholder used entirely within this operation.
                if !without.contains(.shine), plainWater(liquid), !linked.contains(liquid.id),
                   snapshot.objectsUsingMaterial(liquid.id).allSatisfy({ reach.contains($0) }) {
                    liquid.transmissionFactor = 0.92
                    liquid.ior = 1.333
                    liquid.roughnessFactor = 0.055
                    optics.append(.updateMaterial(material: liquid))
                    water = true
                    notes.append("Gave ‘\(liquid.name)’ the transmission, reflections and refraction of water.")
                    continue
                }
            }
            if let original, let reason = reasonToSkip(original) {
                skipped[reason, default: []].append(original.name)
                continue
            }
            // Empty slots have no name of their own, so each object speaks for itself.
            let groups: [(uses: [Use], name: RealMaterial.ID?)]
            if let original {
                let name = surface(named: original.name) ?? places.lazy.compactMap { snapshot.objects[$0.object].flatMap { surface(named: $0.name) } }.first
                groups = [(places, name)]
            } else {
                groups = Dictionary(grouping: places) { snapshot.objects[$0.object].flatMap { surface(named: $0.name) } }
                    .sorted { ($0.key ?? "") < ($1.key ?? "") }.map { ($0.value, $0.key) }
            }
            for group in groups {
                let key = materialID?.uuidString ?? "empty \(group.name ?? "")", chosen = corrections[key] ?? wanted
                var id = chosen ?? group.name
                // A shiny metal stays one, whatever its name says.
                if chosen == nil, let original {
                    if original.metallicFactor > 0.5 {
                        if id.flatMap({ kinds[$0]?.family }) != "Metal" { id = "silver-worn" }
                    } else if id == nil {
                        id = guess(color: SIMD3(original.baseColorFactor.x, original.baseColorFactor.y, original.baseColorFactor.z), words: parts(of: original.name),
                                   objects: group.uses.compactMap { snapshot.objects[$0.object] }, in: snapshot)
                    }
                }
                guard let kind = kinds[id ?? quiet] else { continue }
                var material = original ?? MaterialResource(name: kind.name)
                let isShared = materialID.map { id in snapshot.objectsUsingMaterial(id).contains { !reach.contains($0) } } ?? false
                if isShared { material = material.copied(id: MaterialID(), name: "\(material.name) Realistic") }
                let bends = group.uses.compactMap { use -> Double? in
                    guard let object = snapshot.objects[use.object], let data = object.kind.meshData, data.skinBinding != nil || !data.shapeKeys.isEmpty,
                          let mesh = snapshot.meshes[data.meshID] else { return nil }
                    return width(of: mesh, scale: object.transform.scale)
                }.max()
                for use in group.uses { surfaces[use.object, default: []].insert(kind.id) }
                steps.append(Step(key: key, original: original, uses: group.uses, kind: kind, isNamed: chosen != nil || group.name != nil, start: material, bends: bends,
                                  keepsColor: original.map { $0.colorLink != nil || linked.contains($0.id) } ?? false))
            }
        }
        for (reason, names) in skipped.sorted(by: { $0.key < $1.key }) {
            let shown = names.sorted().prefix(3).map { "‘\($0)’" }.joined(separator: ", ")
            notes.append("\(shown)\(names.count > 3 ? " and \(names.count - 3) more" : "") left alone: \(reason).")
        }

        if let sentence = expectation(changing: surfaces.count, of: ids.count, unsure: steps.filter { !$0.isNamed && $0.kind.id == quiet }.count, steps: steps.count) {
            notes.insert(sentence, at: 0)
        }

        let lighting = sceneLook ? optics + studio(snapshot, water: water, weather: weather, notes: &notes) : []
        if !lighting.isEmpty { notes.removeAll { $0 == "Nothing here will change." } }
        /// All materials with pictures of one width.
        func dressed(_ pixels: Int, progress: (Double) -> Void) throws -> (commands: [DocumentCommand], changes: [Change]) {
            try drawn.prepare(steps.map(\.kind), pixels: pixels, progress: progress)
            var commands = [DocumentCommand](), changes = [Change](), added = Set<ImageID>()
            for step in steps {
                try Task.checkCancellation()
                var material = step.start
                let images = try apply(step.kind, to: &material, isPlain: step.original == nil, bends: step.bends, keepsColor: step.keepsColor,
                                       pixels: pixels, without: without, offered: &offered)
                if !without.contains(.edges), material.softEdges == 0, wearPreset(step.kind) != nil {
                    let sizes = step.uses.compactMap { use -> Double? in
                        guard let object = snapshot.objects[use.object], let mesh = object.kind.meshData,
                              mesh.skinBinding == nil, let bounds = snapshot.meshes[mesh.meshID]?.bounds, bounds.isValid else { return nil }
                        return simd_reduce_max((bounds.max - bounds.min) * simd_abs(object.transform.scale))
                    }
                    if let size = sizes.min() { material.softEdges = min(0.004, size * 0.0025) }
                }
                if !without.contains(.shine) {
                    let finishes: Set<String> = ["polished", "marble", "lacquer", "wet"]
                    let polished = !finishes.isDisjoint(with: parts(of: step.start.name))
                    let polishedObjects = sceneLook && step.uses.allSatisfy {
                        !finishes.isDisjoint(with: parts(of: snapshot.objects[$0.object]?.name ?? ""))
                    }
                    if polished || polishedObjects {
                        material.roughnessFactor = min(material.roughnessFactor, step.start.roughnessFactor, 0.21)
                    }
                }
                let changed = material != step.start
                // Everything it would have got may be left out. The guess stays in the list, so that it can still be corrected.
                let shown = changed ? material : step.original ?? material
                changes.append(Change(key: step.key, material: shown.id, name: shown.name, surface: step.kind.id, surfaceName: step.kind.id == quiet ? "Fine Grain" : step.kind.name, isNamed: step.isNamed))
                guard changed else { continue }
                for image in images where snapshot.images[image.id] == nil && added.insert(image.id).inserted { commands.append(.addImage(image: image)) }
                if snapshot.materials[material.id] == nil {
                    commands.append(.createMaterial(material: material))
                    for use in step.uses { commands.append(.assignMaterial(objectID: use.object, slotIndex: use.slot, materialID: material.id)) }
                } else {
                    commands.append(.updateMaterial(material: material))
                }
            }
            return (commands, changes)
        }
        func batch(_ commands: [DocumentCommand]) -> DocumentCommand? { commands.isEmpty && lighting.isEmpty ? nil : .batch(commands: lighting + commands, label: label) }

        // Splitting and packing UV islands on a detailed assembly can dwarf the
        // actual render. Automatic wear is for simple props. Keep the original
        // UVs on dense meshes and allow a deliberate selection to opt into baking.
        let largeScene = sceneLook && ids.count > 24
        let wearable = ids.compactMap { id -> (ObjectID, SurfaceWearPreset)? in
            guard let object = snapshot.objects[id], object.surfaceWear == nil, let data = object.kind.meshData,
                  data.skinBinding == nil, data.shapeKeys.isEmpty,
                  !largeScene || (snapshot.meshes[data.meshID]?.cornerCount ?? 0) <= 2048,
                  let preset = surfaces[id]?.sorted().lazy.compactMap({ kinds[$0].flatMap(wearPreset) }).first else { return nil }
            return (id, preset)
        }
        if largeScene && wear {
            notes.append("Dense meshes keep their UVs. Select individual objects to bake additional edge wear.")
        }
        if !wearable.isEmpty { offered.insert(.edges) }

        let full = pixels ?? (largeScene ? 512 : detail), share = wear && !wearable.isEmpty ? 0.5 : 0.95
        if let show, full > sketchDetail, !drawn.has(steps.map(\.kind), pixels: full) {
            let sketch = try dressed(sketchDetail) { _ in }
            show(Result(command: batch(sketch.commands), changes: sketch.changes, offered: offered, wornObjects: 0, notes: notes, stage: .sketch))
        }
        let surfaced = try dressed(full) { progress($0 * share) }, changes = surfaced.changes
        var commands = surfaced.commands
        var worn = 0
        if wear, !wearable.isEmpty {
            show?(Result(command: batch(commands), changes: changes, offered: offered, wornObjects: 0, notes: notes, stage: .surfaces))
            let sizes = viewer.map { viewer in Dictionary(uniqueKeysWithValues: wearable.map { ($0.0, viewer.apparentSize(of: $0.0, in: snapshot)) }) }
            // Everything of one material wears or nothing does. One old shutter between new ones looks like a mistake.
            var groups = [(objects: [(ObjectID, SurfaceWearPreset)], size: Double)](), places = [MaterialID?: Int]()
            for object in wearable {
                let material = snapshot.objects[object.0]?.kind.meshData?.materialSlots.first ?? nil, size = sizes?[object.0] ?? 0
                if let place = places[material] {
                    groups[place].objects.append(object)
                    groups[place].size = max(groups[place].size, size)
                } else {
                    places[material] = groups.count
                    groups.append(([object], size))
                }
            }
            var chosen = [(ObjectID, SurfaceWearPreset)](), shapes = Set<MeshID>()
            for group in groups.enumerated().sorted(by: { a, b in (a.element.size, b.offset) > (b.element.size, a.offset) }).map(\.element) {
                let more = shapes.union(group.objects.compactMap { snapshot.objects[$0.0]?.kind.meshData?.meshID })
                guard more.count <= maximumWornShapes, chosen.count + group.objects.count <= maximumWornObjects else { continue }
                shapes = more
                chosen += group.objects.enumerated().sorted { a, b in (sizes?[a.element.0] ?? 0, b.offset) > (sizes?[b.element.0] ?? 0, a.offset) }.map(\.element)
            }
            if chosen.count < wearable.count {
                notes.append("Worn edges are on \(chosen.count) of \(wearable.count) objects, always on all of one material. Select others to give them some too.")
            }
            let kept = memory.edges(for: snapshot), clock = ContinuousClock()
            // One recipe for all copies of a shape in the same materials, so that they share its pictures.
            struct Shape: Hashable { let mesh: MeshID, slots: [MaterialID?], preset: SurfaceWearPreset }
            var recipes = [Shape: SurfaceWear.Recipe](), smooth = 0, last = clock.now
            var working = try batch(commands).map { try DocumentReducer.apply(command: $0, to: snapshot, selection: SelectionState()).get().snapshot } ?? snapshot
            for (index, (id, preset)) in chosen.enumerated() {
                try Task.checkCancellation()
                defer { progress(0.5 + Double(index + 1) / Double(max(chosen.count, 1)) * 0.5) }
                guard let data = snapshot.objects[id]?.kind.meshData else { continue }
                do {
                    let shape = Shape(mesh: data.meshID, slots: data.materialSlots, preset: preset)
                    let isPlain = data.modifiers.allSatisfy { !$0.enabled } && data.geometryGraph == nil
                    let recipe: SurfaceWear.Recipe
                    if isPlain, let known = recipes[shape] {
                        recipe = known
                    } else {
                        // Small things in view need small pictures.
                        let apparent = sizes?[id] ?? 1
                        let resolution = largeScene ? 256 : chosen.count > 6 ? (apparent < 0.1 ? 256 : 512) : (apparent < 0.25 ? 512 : 1024)
                        recipe = Self.recipe(preset, size: try SurfaceWearBaker.size(of: id, in: working, evaluator: evaluator, kept: kept), seed: UInt32(index + 1),
                                             resolution: resolution, color: color(of: id, in: snapshot))
                        if isPlain { recipes[shape] = recipe }
                    }
                    let baked = try SurfaceWearBaker.bake(objects: [id], recipe: recipe, in: working, unwrap: true, evaluator: evaluator, kept: kept)
                    working = try DocumentReducer.apply(command: baked.command, to: working, selection: SelectionState()).get().snapshot
                    commands.append(baked.command)
                    worn += 1
                } catch is CancellationError { throw CancellationError() } catch { smooth += 1 }
                // Every step on show is applied to the whole scene again, so not too often.
                if let show, index < chosen.count - 1, last.duration(to: clock.now) > .seconds(1.5) {
                    show(Result(command: batch(commands), changes: changes, offered: offered, wornObjects: worn, notes: notes, stage: .surfaces))
                    last = clock.now
                }
            }
            if smooth > 0 { notes.append("\(smooth) \(smooth == 1 ? "object keeps its" : "objects keep their") clean edges, because worn edges need a shape that can be unfolded.") }
        }
        progress(1)
        return Result(command: batch(commands), changes: changes, offered: offered, wornObjects: worn, notes: notes)
    }

    /// Keeps the latest surfaces, so that correcting one guess does not draw all the others again.
    private final class Drawn: @unchecked Sendable {
        typealias Surface = (material: MaterialResource, images: [ImageResource], gain: Double, roughness: Double)
        private let lock = NSLock()
        private var latest = [(key: String, surface: Surface)]()

        func has(_ kinds: [RealMaterial], pixels: Int) -> Bool {
            let keys = Set(kinds.map { "\($0.id) \(pixels)" })
            return lock.withLock { keys.isSubset(of: latest.map(\.key)) }
        }

        /// Draws what is missing, several at a time.
        func prepare(_ kinds: [RealMaterial], pixels: Int, progress: (Double) -> Void) throws {
            var seen = Set<RealMaterial.ID>()
            let missing = kinds.filter { seen.insert($0.id).inserted && !has([$0], pixels: pixels) }
            // A few at once keep the processor busy, and more would only need more memory.
            let atOnce = min(max(ProcessInfo.processInfo.activeProcessorCount / 2, 1), 4)
            for start in stride(from: 0, to: missing.count, by: atOnce) {
                try Task.checkCancellation()
                let part = Array(missing[start..<min(start + atOnce, missing.count)])
                // A failure comes up again, with its reason, when the surface is asked for.
                DispatchQueue.concurrentPerform(iterations: part.count) { _ = try? surface(part[$0], pixels: pixels) }
                progress(Double(start + part.count) / Double(missing.count))
            }
        }

        func surface(_ kind: RealMaterial, pixels: Int) throws -> Surface {
            let key = "\(kind.id) \(pixels)"
            if let known = lock.withLock({ latest.first { $0.key == key }?.surface }) { return known }
            let made = try kind.colorless(pixels: min(pixels, kind.pixels))
            lock.withLock {
                latest.append((key, made))
                // There are 99 surfaces. A scene rarely needs half of them, each as a sketch and in full.
                if latest.count > 96 { latest.removeFirst() }
            }
            return made
        }
    }
    private static let drawn = Drawn()

    /// Puts the drawn surface under the material's own color. Returns the pictures it needs.
    private static func apply(_ kind: RealMaterial, to material: inout MaterialResource, isPlain: Bool, bends: Double?, keepsColor: Bool,
                              pixels: Int, without: Set<Part>, offered: inout Set<Part>) throws -> [ImageResource] {
        let made = try drawn.surface(kind, pixels: pixels), source = made.material
        /// Whether a part has something to do and is wanted.
        func adds(_ part: Part, _ hasIt: Bool = true) -> Bool {
            if hasIt { offered.insert(part) }
            return hasIt && !without.contains(part)
        }
        if adds(.relief, source.normalTexture != nil) {
            material.normalTexture = source.normalTexture
            material.normalScale = source.normalScale * (kind.id == quiet ? 0.3 : kind.family == "Stone" ? 0.6 : 1)
        }
        material.realSize = source.realSize
        if let bends { material.realSize?.unwrapped = min(max(bends, RealSize.meterRange.lowerBound), RealSize.meterRange.upperBound) }
        // The grain only darkens. A color that is too bright to make up for that keeps its color and gets relief and shine.
        let color = SIMD3(material.baseColorFactor.x, material.baseColorFactor.y, material.baseColorFactor.z), brightest = simd_reduce_max(color)
        let gain = brightest > 0 ? min(made.gain, max(1, 1 / brightest)) : made.gain
        if adds(.grain, kind.id != quiet && !keepsColor && source.baseColorTexture != nil && made.gain / gain < 1.2) {
            material.baseColorTexture = source.baseColorTexture
            material.baseColorFactor = SIMD4(color * gain, material.baseColorFactor.w)
        }
        if adds(.shine, source.metallicRoughnessTexture != nil) {
            material.metallicRoughnessTexture = source.metallicRoughnessTexture
            // 0.5 is what every new material has. Any other value was somebody's choice, and the average keeps it.
            material.roughnessFactor = isPlain || material.roughnessFactor == 0.5 ? source.roughnessFactor
                : min(max(material.roughnessFactor / max(made.roughness, 0.05), 0), 1)
            material.metallicFactor = source.metallicFactor
            if material.clearcoatFactor == 0 { (material.clearcoatFactor, material.clearcoatRoughness) = (source.clearcoatFactor, source.clearcoatRoughness) }
            if material.sheenColor == .zero { (material.sheenColor, material.sheenRoughness) = (source.sheenColor, source.sheenRoughness) }
            if material.anisotropy == 0 { material.anisotropy = source.anisotropy }
        } else if kind.family == "Metal" {
            material.metallicFactor = 1
        }
        if adds(.inside, material.subsurfaceFactor == 0 && source.subsurfaceFactor > 0) {
            // Light that comes through has the color of the thing itself. Another one would repaint it.
            let strongest = simd_reduce_max(source.subsurfaceColor)
            material.subsurfaceColor = brightest > 0 ? color / brightest * min(strongest, max(brightest * 1.5, 0.05)) : .zero
            material.subsurfaceFactor = source.subsurfaceFactor * 0.6
        }
        // The real size belongs to the pictures.
        if material.referencedImageIDs.isEmpty { material.realSize = nil }
        try material.validateSurface()
        let used = material.referencedImageIDs
        return made.images.filter { used.contains($0.id) }
    }

    /// Lighter than the presets, and in a tone of the object's own color, so that it still looks like itself.
    private static func recipe(_ preset: SurfaceWearPreset, size: Double, seed: UInt32, resolution: Int, color: SIMD3<Double>) -> SurfaceWear.Recipe {
        var recipe = preset.recipe(size: size, seed: seed, resolution: resolution)
        if var edges = recipe.edges {
            edges.amount *= 0.6
            edges.color = simd_clamp((color * 1.6 + edges.color) / 2, SIMD3(repeating: 0), SIMD3(repeating: 1))
            recipe.edges = edges
        }
        if var dirt = recipe.dirt {
            dirt.amount *= 0.55
            dirt.color = simd_clamp(color * 0.15 + dirt.color * 0.5, SIMD3(repeating: 0), SIMD3(repeating: 1))
            recipe.dirt = dirt
        }
        return recipe
    }

    private static func color(of id: ObjectID, in snapshot: DocumentSnapshot) -> SIMD3<Double> {
        let first = snapshot.objects[id]?.kind.meshData?.materialSlots.compactMap { $0 }.first.flatMap { snapshot.materials[$0] }
        let color = first?.baseColorFactor ?? SIMD4(0.5, 0.5, 0.5, 1)
        return SIMD3(color.x, color.y, color.z)
    }

    /// About how many meters the whole UV map of a bending shape covers. Nil without a UV map.
    private static func width(of mesh: MeshHandle, scale: SIMD3<Double>) -> Double? {
        guard mesh.corners.contains(where: { $0.uv.x != 0 || $0.uv.y != 0 }) else { return nil }
        let bounds = mesh.bounds
        guard bounds.isValid else { return nil }
        let size = (bounds.max - bounds.min) * simd_abs(scale)
        // Its box has a little more surface than the shape, and a UV map leaves gaps. The two nearly cancel out.
        return (2 * (size.x * size.y + size.y * size.z + size.z * size.x)).squareRoot()
    }
}
