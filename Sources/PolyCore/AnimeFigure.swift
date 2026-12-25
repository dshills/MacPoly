import Foundation

/// Draws a whole character as in a hand-drawn film. Skin, eyes, hair, clothes and gear each get the look that fits them.
public struct AnimeFigure: Sendable {
    public struct Part: Sendable, Equatable {
        public let material: MaterialID
        public let preset: AnimeLook.Preset
        /// It has a look already, which stays as somebody tuned it.
        public let isDrawn: Bool
        /// It is on a figure whose eyes have their lights and tones painted in.
        public let hasDrawnFace: Bool

        public var look: AnimeLook {
            var look = AnimeLook(preset)
            guard hasDrawnFace, preset == .skin || preset == .face else { return look }
            // Small shapes make up this face. Around them the skin stays clean: a breath of shadow from the hair, no grain and no edge light.
            look.shadow = SIMD3(0.93, 0.76, 0.71)
            (look.rim, look.bounce, look.paper, look.gradient, look.receivedShadow, look.frame) = (0, 0, 0, 0.4, 0.35, 0.6)
            return look
        }
    }

    public let objects: [ObjectID]
    public let parts: [Part]
    /// Materials that things outside the character use as well. Those change along with it.
    public let shared: Set<MaterialID>

    /// Finds everything that belongs to the chosen characters: what is parented to them, moves with their bones or is attached to one.
    public init(of chosen: [ObjectID], in scene: DocumentSnapshot) {
        var whole = scene.objectSubtrees(rootedAt: Set(chosen)), rigs = Set<SkeletonID>()
        // A sword on a bone can carry a tassel, and so on.
        while true {
            let before = (whole.count, rigs.count)
            for id in whole { if let rig = scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID { rigs.insert(rig) } }
            for (id, rig) in scene.skeletons { if let carrier = rig.carrier?.objectID, whole.contains(carrier) { rigs.insert(id) } }
            for object in scene.objects.values where !whole.contains(object.id) {
                if let rig = object.kind.meshData?.skinBinding?.skeletonID, rigs.contains(rig) { whole.insert(object.id) }
                else if object.constraints.contains(where: { $0.enabled && Self.follows($0, whole, rigs) }) { whole.insert(object.id) }
            }
            whole = scene.objectSubtrees(rootedAt: whole)
            if before == (whole.count, rigs.count) { break }
        }
        objects = scene.objectOrder.filter(whole.contains)
        var parts = [Part](), seen = Set<MaterialID>()
        for id in objects {
            guard let object = scene.objects[id], let slots = object.kind.meshData?.materialSlots else { continue }
            let hasDrawnFace = slots.contains { $0.flatMap { scene.materials[$0] }.map { !Self.paintedLights.isDisjoint(with: Self.spelled($0.name)) } ?? false }
            for case let slot? in slots where !seen.contains(slot) {
                guard let material = scene.materials[slot] else { continue }
                seen.insert(slot)
                guard var preset = Self.preset(for: material, on: object) else { continue }
                if hasDrawnFace, !Self.faceShapes.isDisjoint(with: Self.spelled(material.name)) { preset = .flat }
                parts.append(Part(material: slot, preset: preset, isDrawn: material.anime != nil, hasDrawnFace: hasDrawnFace))
            }
        }
        self.parts = parts
        var elsewhere = Set<MaterialID>()
        for object in scene.objects.values where !whole.contains(object.id) { elsewhere.formUnion((object.kind.meshData?.materialSlots ?? []).compactMap { $0 }) }
        shared = elsewhere.intersection(seen)
    }

    /// One line about what drawing the character changed.
    public var summary: String {
        let kinds = AnimeLook.Preset.allCases.filter { kind in parts.contains { !$0.isDrawn && $0.preset == kind } }
        guard !kinds.isEmpty else { return "Everything here is drawn already." }
        let names = kinds.map { $0 == .flat ? "painted details" : $0.title.lowercased() }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        let changed = parts.filter { !$0.isDrawn && shared.contains($0.material) }.count
        let others = changed == 0 ? "" : " Other objects that share \(changed == 1 ? "a material" : "materials") with it changed too."
        return "Drew \(names).\(others) Command-Z takes it back."
    }

    private static func follows(_ constraint: ObjectConstraint, _ whole: Set<ObjectID>, _ rigs: Set<SkeletonID>) -> Bool {
        switch constraint.kind {
        case .attachToBone(let bone): rigs.contains(bone.bone.skeletonID)
        case .childOf(let target, _): whole.contains(target)
        default: false
        }
    }

    /// The look that a new anime figure starts with, the same that drawing the whole character gives it.
    static func newLook(of part: CharacterBody.Part) -> AnimeLook {
        let preset: AnimeLook.Preset = switch part {
        case .skin, .nails: .skin
        case .hair: .hair
        case .top, .bottom: .cloth
        case .shoes, .belt: .leather
        default: .flat
        }
        return Part(material: MaterialID(), preset: preset, isDrawn: false, hasDrawnFace: true).look
    }

    /// Whether the skin of a figure is drawn. Of a figure without skin, any part counts.
    static func isDrawn(_ figure: SceneObject, in scene: DocumentSnapshot) -> Bool {
        let all = (figure.kind.meshData?.materialSlots ?? []).compactMap { $0.flatMap { scene.materials[$0] } }
        let skin = all.filter { [.skin, .face].contains(preset(for: $0, on: figure)) }
        return (skin.isEmpty ? all : skin).contains { $0.anime != nil }
    }

    /// Which kind of surface a material is. Its name says it best, then the object, then how it shines. Nil for clear glass, which stays clear.
    static func preset(for material: MaterialResource, on object: SceneObject) -> AnimeLook.Preset? {
        if material.transmissionFactor > 0.3 { return nil }
        if let known = named(material.name) { return known }
        if material.emissiveFactor.max() > 0.5 { return .flat }
        if material.metallicFactor > 0.5 { return .metal }
        if object.hair != nil { return .hair }
        if object.garment != nil { return .cloth }
        if material.subsurfaceFactor > 0.05 { return .skin }
        return named(object.name) ?? .cloth
    }

    /// Only an eye that is drawn by hand has these.
    private static let paintedLights: Set = ["glint", "glints", "rims"]
    private static let faceShapes: Set = ["eye", "eyes", "whites", "iris", "pupil", "pupils", "rims", "glint", "glints", "brow", "brows", "lash", "lashes", "lines", "lip", "lips", "mouth"]

    private static let words: [(AnimeLook.Preset, Set<String>)] = [
        (.eyes, ["eye", "eyes", "iris", "irises", "pupil", "pupils", "eyeball", "eyeballs", "eyewhites", "sclera", "whites"]),
        (.cloth, ["tie", "ties", "ribbon", "ribbons", "bow", "bows", "hairband", "headband"]),
        (.face, ["face", "head", "lips", "lip", "mouth"]),
        // Brows and lashes are strokes of one color. A band of shine would cut through them.
        (.flat, ["brow", "brows", "eyebrow", "eyebrows", "lash", "lashes", "eyelash", "eyelashes"]),
        (.hair, ["hair", "beard", "mustache", "braid", "braids", "fur"]),
        (.leather, ["leather", "boot", "boots", "shoe", "shoes", "belt", "belts", "strap", "straps", "glove", "gloves", "bag", "pouch", "holster"]),
        (.wood, ["wood", "wooden", "timber", "plank", "planks", "oak", "walnut", "pine", "bark"]),
        (.metal, ["metal", "steel", "iron", "gold", "silver", "brass", "bronze", "copper", "chrome", "armor", "armour", "blade", "buckle", "buckles", "chain"]),
        (.skin, ["skin", "body", "hand", "hands", "ear", "ears", "nail", "nails"]),
        (.cloth, ["cloth", "clothes", "shirt", "top", "bottom", "pants", "trousers", "skirt", "dress", "coat", "cape", "jacket", "sock", "socks", "sleeve", "corset", "hat"]),
    ]

    /// Whole words, so that a chair is no hair and a cape no cap.
    private static func spelled(_ name: String) -> [String] {
        var spaced = ""
        for letter in name {
            if letter.isUppercase, let last = spaced.last, last.isLowercase { spaced.append(" ") }
            spaced.append(letter)
        }
        return spaced.lowercased().split { !$0.isLetter }.map(String.init)
    }

    private static func named(_ name: String) -> AnimeLook.Preset? {
        // The last word says what a thing is: a leather belt buckle is a buckle, hair ties are ties.
        for word in spelled(name).reversed() { if let hit = words.first(where: { $0.1.contains(word) }) { return hit.0 } }
        return nil
    }
}

public extension DocumentSnapshot {
    /// Lace, stitches and other trim on ruffles whose cloth is one of these materials, as long as it has no drawn look of its own.
    /// Each comes with the cloth it belongs to. Drawing the cloth alone would leave them gray beside it.
    func undrawnTrim(of cloths: [MaterialID]) -> [(trim: MaterialID, cloth: MaterialID)] {
        var found: [(trim: MaterialID, cloth: MaterialID)] = [], seen = Set(cloths)
        for id in objectOrder {
            guard let object = objects[id], object.ruffle != nil, let slots = object.kind.meshData?.materialSlots, let first = slots.first, let cloth = first, cloths.contains(cloth) else { continue }
            for case let trim? in slots.dropFirst() {
                guard let material = materials[trim], material.anime == nil, material.transmissionFactor <= 0.3, seen.insert(trim).inserted else { continue }
                found.append((trim, cloth))
            }
        }
        return found
    }

    /// One change that draws the chosen characters, or takes them back to realistic light. Colors and pictures stay. With `again`,
    /// parts that are drawn already start afresh as well. Nil when nothing would change.
    func animeFigureCommand(_ figure: AnimeFigure, remove: Bool = false, again: Bool = false) throws -> DocumentCommand? {
        let changed: [DocumentCommand] = figure.parts.compactMap { part in
            guard var material = materials[part.material] else { return nil }
            if remove { guard material.anime != nil else { return nil } } else { guard again || material.anime == nil else { return nil } }
            material.anime = remove ? nil : part.look
            return .updateMaterial(material: material)
        }
        guard !figure.parts.isEmpty else { throw PolyCoreError.invalidOperation("Nothing here has a material that can be drawn. Choose a character or an object with materials.") }
        return changed.isEmpty ? nil : .batch(commands: changed, label: remove ? "Remove Anime Look from Character" : "Draw Whole Character")
    }
}
