import Foundation
import simd

public extension DocumentSnapshot {
    /// The palette that the project shares. Nil until one is made.
    var palette: ProjectPalette? { palettes.first }

    /// Gives the project this palette, and everything that follows it the colors of the active look, in one undo step.
    /// Nil removes the palette. Everything keeps the colors it has.
    func paletteCommand(_ palette: ProjectPalette?, label: String) throws -> DocumentCommand {
        let next = try applying(palette)
        guard next != self else { throw PolyCoreError.invalidOperation("The palette is already like this.") }
        return .applyLibrary(LibraryTransition(before: self, after: next, label: label))
    }

    /// The document with a changed palette. `meshes` are meshes that were tied to colors of the new palette along the way.
    internal func applying(_ palette: ProjectPalette?, meshes tied: [MeshID: MeshHandle] = [:], objects joined: [ObjectID: SceneObject]? = nil) throws -> DocumentSnapshot {
        guard !isReadOnly else { throw PolyCoreError.invalidOperation("This project is read-only.") }
        var next = self
        guard var palette else {
            next.palettes = []
            next.objects = recoloringGraphs { $0.following(nil) }
            for (id, mesh) in meshes where mesh.followsPalette { next.meshes[id] = try mesh.withoutPaletteKeys() }
            return next
        }
        palette.keepLinks { materials[$0] != nil }
        palette.keepSheets { materials[$0] != nil }
        try palette.validate()
        next.palettes = [palette]
        next.meshes.merge(tied) { $1 }
        if let joined { next.objects = joined }
        next.objects = next.recoloringGraphs { $0.following(joined != nil || self.palette?.id == palette.id ? palette : nil) }
        if let old = self.palette, old.id == palette.id {
            for (id, mesh) in meshes where tied[id] == nil && mesh.followsPalette {
                try Task.checkCancellation()
                if let changed = try mesh.following(palette, from: old) { next.meshes[id] = changed }
            }
        }
        for link in palette.links {
            guard let paint = palette.paint(slot: link.slot), var material = materials[link.material] else { continue }
            material.baseColorFactor = SIMD4(paint.color, material.baseColorFactor.w)
            material.roughnessFactor = paint.roughness
            material.metallicFactor = paint.metallic
            next.materials[link.material] = material
        }
        for sheet in palette.sheets {
            guard let material = materials[sheet.material], var picture = PaletteSheet(reading: material, in: self) else { continue }
            let before = picture
            for (index, slot) in sheet.slots.enumerated() where picture.swatches.indices.contains(index) {
                guard let paint = palette.paint(slot: slot) else { continue }
                picture.swatches[index] = .init(color: paint.color, roughness: paint.roughness, metallic: paint.metallic)
            }
            guard picture != before, let images = picture.images() else { continue }
            for (binding, bytes) in [(material.baseColorTexture, images.colors), (material.metallicRoughnessTexture, images.surface)] {
                guard let id = binding?.imageID, let old = next.images[id] else { continue }
                next.images[id] = ImageResource(id: id, name: old.name, format: .png, width: PaletteSheet.pixels, height: PaletteSheet.pixels, encodedBytes: bytes)
            }
        }
        return next
    }

    /// Puts one palette color on whole shapes. They share the material that already follows this color, or get a new one.
    func assigningPaletteColor(_ slot: Int, to ids: [ObjectID]) throws -> DocumentCommand {
        guard var palette, let swatch = palette.colors.first(where: { $0.slot == slot }), let paint = palette.paint(slot: slot) else { throw PolyCoreError.invalidOperation("This color is no longer in the palette.") }
        let shapes = ids.filter { objects[$0]?.kind.meshData != nil }
        guard !shapes.isEmpty else { throw PolyCoreError.invalidOperation("Select a shape first.") }
        var commands = [DocumentCommand](), scene = self
        let material: MaterialID
        if let known = palette.links.first(where: { $0.slot == slot && materials[$0.material]?.reasonNotPlain == nil && materials[$0.material] != nil }) { material = known.material } else {
            let new = MaterialResource(name: swatch.name, baseColorFactor: SIMD4(paint.color, 1), metallicFactor: paint.metallic, roughnessFactor: paint.roughness)
            commands.append(.createMaterial(material: new))
            scene = try DocumentReducer.apply(command: commands[0], to: self, selection: .init()).get().snapshot
            scene.revision = revision
            palette.link(new.id, to: slot)
            commands.append(try scene.paletteCommand(palette, label: ""))
            material = new.id
        }
        // On painted shapes a colored material would tint the paint, so they take the color as paint.
        func isPainted(_ id: ObjectID) -> Bool { objects[id]?.kind.meshData.flatMap { meshes[$0.meshID] }?.colorLayers.isEmpty == false }
        commands += shapes.filter { !isPainted($0) }.map { .assignMaterial(objectID: $0, slotIndex: 0, materialID: material) }
        let painted = shapes.filter(isPainted)
        if !painted.isEmpty { commands.append(try ColorPainting.fill(painted, color: paint.color, paletteSlot: slot, in: self)) }
        return .batch(commands: commands, label: "Use \(swatch.name)")
    }

    // MARK: Collecting

    /// What a palette made from the project holds, and what found no place in it.
    struct CollectedPalette: Sendable {
        public let command: DocumentCommand
        public let palette: ProjectPalette
        /// Names of plain materials that did not fit any more.
        public let left: [String]
    }

    /// Makes a palette from the plain materials and painted colors that the project shows, or adds what is new to the one it has.
    /// Nothing changes its look.
    func collectingPalette() throws -> CollectedPalette {
        let made = try collectedPalette()
        guard made.after != self, let next = made.after.palette else { throw PolyCoreError.invalidOperation("The palette already has every color of the project.") }
        let label = palette == nil ? "Make Palette" : "Add to Palette"
        return CollectedPalette(command: .applyLibrary(LibraryTransition(before: self, after: made.after, label: label)), palette: next, left: made.left)
    }

    internal func collectedPalette() throws -> (after: DocumentSnapshot, left: [String]) {
        var next = palette ?? ProjectPalette(), left = [String](), tied = [MeshID: MeshHandle]()
        let ids = objectOrder
        for id in ids {
            guard let object = objects[id], let data = object.kind.meshData else { continue }
            for case let slot? in data.materialSlots {
                guard let material = materials[slot], material.colorLink == nil, next.slot(of: slot) == nil, material.reasonNotPlain == nil else { continue }
                // White under paint only lets the paint show.
                let c = material.baseColorFactor
                let isPainted = meshes[data.meshID]?.renderColorLayerID != nil || data.geometryGraph?.inputs.contains { $0.kind == .color } == true
                if c.x == 1, c.y == 1, c.z == 1, isPainted { continue }
                if !next.join(material, owner: object.name), !left.contains(material.name) { left.append(material.name) }
            }
        }
        linkHair(to: &next)
        var joined = objects
        for id in ids {
            guard let object = objects[id], var data = object.kind.meshData, let graph = data.geometryGraph else { continue }
            data.geometryGraph = try next.join(graph, owner: object.name, left: &left)
            joined[id]?.kind = .mesh(data)
        }
        // Colors that fill whole faces are meant. The shades between them come from soft edges.
        let painted = ids.compactMap { objects[$0]?.kind.meshData?.meshID }.reduce(into: [MeshID]()) { if !$0.contains($1), meshes[$1]?.renderColorLayerID != nil { $0.append($1) } }
        var counts = [SIMD3<UInt8>: (count: Int, color: SIMD3<Double>)]()
        for id in painted {
            guard let mesh = meshes[id], let colors = mesh.cornerColors() else { continue }
            let keys = mesh.renderColorLayerID.flatMap { mesh.paletteKeys(layerID: $0) }
            for face in mesh.faces {
                let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
                guard let first = range.first, colors[first] != .one, keys?[first] ?? PaletteKeys.outside == PaletteKeys.outside,
                      range.allSatisfy({ colors[$0] == colors[first] }) else { continue }
                let c = SIMD3(Double(colors[first].x), Double(colors[first].y), Double(colors[first].z))
                guard c.min() >= 0, c.max() <= 1 else { continue }
                let shade = PaletteSheet.Swatch(color: c, roughness: 0, metallic: 0)
                counts[SIMD3(shade.red, shade.green, shade.blue), default: (0, c)].count += 1
            }
        }
        func isKnown(_ c: SIMD3<Double>) -> Bool { next.colors.contains { swatch in next.paint(slot: swatch.slot).map { simd_abs($0.color - c).max() < 0.003 } == true } }
        for (_, item) in counts.sorted(by: { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : ($0.key.x, $0.key.y, $0.key.z) < ($1.key.x, $1.key.y, $1.key.z) })
            where next.colors.count < ProjectPalette.maximumColors && !isKnown(item.color) {
            try next.add(ProjectPalette.word(for: item.color), .init(color: item.color))
        }
        for id in painted { if let mesh = try meshes[id]?.tyingColors(to: next) { tied[id] = mesh } }
        guard !next.colors.isEmpty else {
            throw PolyCoreError.invalidOperation("There are no plain colors to collect yet. Give an object a material without textures, paint its points, or add a building.")
        }
        return (try applying(next, meshes: tied, objects: joined), left)
    }
}

extension ProjectPalette {
    /// Lets a material follow the color with its name. `adopts` takes the color of the palette, otherwise the material keeps its own look.
    /// False when the palette is full.
    @discardableResult
    mutating func join(_ material: MaterialResource, owner: String, adopts: Bool = false) -> Bool {
        let c = material.baseColorFactor, paint = Paint(color: [c.x, c.y, c.z], roughness: material.roughnessFactor, metallic: material.metallicFactor)
        guard c.min() >= 0, c.max() <= 1 else { return false }
        // ‘Hero Skin’ on Hero is skin, and other figures with the same skin share it.
        var short = material.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if short.count > owner.count, short.lowercased().hasPrefix(owner.lowercased() + " ") { short = String(short.dropFirst(owner.count + 1)) }
        if short.isEmpty || short.utf8.count > 100 { short = Self.word(for: paint.color) }
        func matches(_ slot: Int) -> Bool {
            self.paint(slot: slot).map { simd_abs($0.color - paint.color).max() < 1e-6 && abs($0.roughness - paint.roughness) < 1e-6 && abs($0.metallic - paint.metallic) < 1e-6 } == true
        }
        if let known = swatch(named: short), adopts || matches(known.slot) { link(material.id, to: known.slot); return true }
        let full = swatch(named: short) == nil || material.name.utf8.count > 100 ? short : material.name
        if let known = swatch(named: full), matches(known.slot) { link(material.id, to: known.slot); return true }
        guard let slot = try? add(full, paint) else { return false }
        link(material.id, to: slot)
        return true
    }

    /// An everyday word for a linear color.
    public static func word(for linear: SIMD3<Double>) -> String {
        let s = PaletteSheet.Swatch(color: linear, roughness: 0, metallic: 0), r = Double(s.red) / 255, g = Double(s.green) / 255, b = Double(s.blue) / 255
        let high = max(r, g, b), low = min(r, g, b), spread = high - low, light = (high + low) / 2
        if spread < 0.07 { return light > 0.92 ? "White" : light > 0.68 ? "Light Gray" : light > 0.35 ? "Gray" : light > 0.12 ? "Dark Gray" : "Black" }
        let turn = high == r ? (g - b) / spread : high == g ? 2 + (b - r) / spread : 4 + (r - g) / spread, hue = (turn * 60 + 360).truncatingRemainder(dividingBy: 360)
        let isSoft = spread / high < 0.42
        if hue >= 15, hue < 50 {
            if high < 0.62 { return high < 0.35 ? "Dark Brown" : "Brown" }
            if isSoft { return light > 0.75 ? "Cream" : "Tan" }
        }
        let name = switch hue {
        case ..<15, 345...: "Red"
        case ..<42: "Orange"
        case ..<68: "Yellow"
        case ..<160: "Green"
        case ..<195: "Teal"
        case ..<255: "Blue"
        case ..<290: "Purple"
        default: "Pink"
        }
        return light > 0.72 ? "Light \(name)" : light < 0.26 ? "Dark \(name)" : name
    }
}

extension MeshHandle {
    /// Ties painted colors that look like palette colors, or like a blend of two of them, to the palette. Nil when nothing fits.
    func tyingColors(to palette: ProjectPalette) throws -> MeshHandle? {
        guard let layer = renderColorLayerID else { return nil }
        // The color under the paint follows too, so that erasing fits the look that shows.
        let shown = try tyingColors(of: layer, to: palette), ground = (shown ?? self).groundLayerID
        return try ground.flatMap { try (shown ?? self).tyingColors(of: $0, to: palette) } ?? shown
    }

    private func tyingColors(of layer: UInt32, to palette: ProjectPalette) throws -> MeshHandle? {
        guard let colors = cornerColors(layerID: layer) else { return nil }
        let old = paletteKeys(layerID: layer)
        var keys = old ?? Array(repeating: PaletteKeys.outside, count: colors.count), known = [SIMD4<Float>: SIMD4<Float>]()
        let paints = palette.colors.compactMap { swatch in palette.paint(slot: swatch.slot).map { (slot: swatch.slot, color: $0.color) } }
        func match(_ color: SIMD4<Float>) -> SIMD4<Float>? {
            let c = SIMD3(Double(color.x), Double(color.y), Double(color.z))
            if let same = paints.min(by: { simd_distance_squared($0.color, c) < simd_distance_squared($1.color, c) }), simd_abs(same.color - c).max() < 0.003 { return PaletteKeys.key(slot: same.slot) }
            return nil
        }
        for color in Set(colors) where color != .one { known[color] = match(color) }
        let own = paints.filter { known.values.contains(PaletteKeys.key(slot: $0.slot)) }
        for color in Set(colors) where color != .one && known[color] == nil {
            // Soft edges between two colors of this shape, or between one color and the plain material.
            let c = SIMD3(Double(color.x), Double(color.y), Double(color.z)), ends = own + [(slot: -1, color: .one)]
            var best = 0.003
            for (n, a) in ends.enumerated() { for b in ends[(n + 1)...] {
                let line = b.color - a.color, length = simd_length_squared(line)
                guard length > 1e-8 else { continue }
                let t = simd_dot(c - a.color, line) / length
                guard t > 0, t < 1 else { continue }
                let miss = simd_length(a.color + line * t - c)
                if miss < best { best = miss; known[color] = SIMD4<Float>(PaletteKeys.place(a.slot) + (PaletteKeys.place(b.slot) - PaletteKeys.place(a.slot)) * t) }
            } }
        }
        for i in colors.indices where keys[i] == PaletteKeys.outside { if let key = known[colors[i]] { keys[i] = key } }
        guard keys != old ?? [], keys.contains(where: { $0 != PaletteKeys.outside }) else { return nil }
        return try settingColors(colors, keys: keys, layerID: layer)
    }
}
