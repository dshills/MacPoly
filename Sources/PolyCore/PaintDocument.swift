import Foundation
import PolyGeometry

// MARK: - Edits of the layer list

public enum PaintMaskEdit: String, CaseIterable, Sendable {
    /// Show everything, hide everything, swap both, or take the mask off.
    case reveal, hide, invert, remove
}

public enum PaintLayerEdit: Sendable {
    /// On top of the given layer, or of all.
    case add(PaintLayer, above: UUID? = nil)
    case remove(UUID)
    case duplicate(UUID, newID: UUID = UUID())
    /// Position counted from the bottom.
    case move(UUID, to: Int)
    case change(UUID, name: String? = nil, isVisible: Bool? = nil, opacity: Double? = nil, blend: PaintBlend? = nil, usesMask: Bool? = nil)
    case mergeDown(UUID)
    case mask(UUID, PaintMaskEdit)
    case clear(UUID)
    case bump(Double)

    public var label: String {
        switch self {
        case .add: "Add Paint Layer"
        case .remove: "Remove Paint Layer"
        case .duplicate: "Duplicate Paint Layer"
        case .move: "Move Paint Layer"
        case .change(_, let name, let visible, let opacity, let blend, _):
            if name != nil { "Rename Paint Layer" } else if let visible { visible ? "Show Paint Layer" : "Hide Paint Layer" }
            else if opacity != nil { "Change Layer Opacity" } else if blend != nil { "Change Layer Blending" } else { "Change Layer Mask" }
        case .mergeDown: "Merge Paint Layers"
        case .mask(_, let edit): edit == .remove ? "Remove Layer Mask" : "Change Layer Mask"
        case .clear: "Clear Paint Layer"
        case .bump: "Change Bump Height"
        }
    }
}

public extension PaintStack {
    /// A stack without layers over the maps of a material. `baked` holds images made from a material that computes its look.
    /// `renderUVLayer` is the UV map that bindings without one follow. `uvLayer` is another one for a material without maps of its own. A given size is used when no map sets it.
    static func start(for material: MaterialResource, images: [ImageID: ImageResource], renderUVLayer: UInt32, tiles: [Int], isTiled: Bool? = nil,
                      size: Int? = nil, baked: (color: ImageID, finish: ImageID)? = nil, look: PaintedLook? = nil, uvLayer: UInt32? = nil) throws -> PaintStack {
        let old = PaintedFields(material)
        let known = old.bindings.contains { $0.udimTiles != nil }
        let tiled = baked == nil && (isTiled ?? known || known)
        let layer: UInt32?
        if let first = old.bindings.first, baked == nil { layer = first.uvLayerID } else { layer = uvLayer }
        func uv(_ binding: TextureBinding?) -> UInt32? { binding.map { $0.uvLayerID ?? renderUVLayer } }
        if baked == nil, let reason = material.paintNeedsImages(renderUVLayer: renderUVLayer) { throw PolyCoreError.invalidOperation(reason) }
        // Other objects can show squares that this one does not reach.
        let knownTiles = old.bindings.flatMap { $0.udimTiles.map { Array($0.keys) } ?? [] }
        let wanted = tiled ? Set(tiles).union([1001]).union(knownTiles).sorted() : [1001]
        func spread(_ binding: TextureBinding?) -> [Int: ImageID] {
            guard let binding else { return [:] }
            guard let map = binding.udimTiles else { return Dictionary(uniqueKeysWithValues: wanted.map { ($0, binding.imageID) }) }
            return map.merging([1001: binding.imageID]) { $1 }.filter { wanted.contains($0.key) }
        }
        var base: [PaintMap: [Int: ImageID]] = [:]
        if let baked { base = [.color: [1001: baked.color], .finish: [1001: baked.finish]] }
        else { base = [.color: spread(old.baseColorTexture), .finish: spread(old.metallicRoughnessTexture)].filter { !$0.value.isEmpty } }
        var problem: String?
        if let normal = old.normalTexture {
            if uv(normal) == (layer ?? renderUVLayer) { base[.normal] = spread(normal) }
            else { problem = "The bumps of this material use another UV map, so height cannot be painted here. Color, roughness and metalness still work." }
        }
        let sizes = base.values.flatMap(\.values).compactMap { images[$0] }.filter { !$0.isMissingOrCorrupt }
        let width: Int, height: Int
        if let size {
            guard PaintStack.sizes.contains(size) else { throw PolyCoreError.invalidOperation("Choose a map size of 256, 512, 1024, 2048 or 4096.") }
            width = size; height = size
        } else {
            width = min(4096, max(16, sizes.map(\.width).max() ?? 2048))
            height = min(4096, max(16, sizes.map(\.height).max() ?? 2048))
        }
        let made = PaintStack(width: width, height: height, uvLayerID: layer, tiles: wanted, isTiled: tiled, original: old, base: base,
                              isBaseMade: baked != nil, originalLook: look == nil ? nil : PaintedLook(material), madeLook: look, heightProblem: problem, bump: defaultBump, maps: [:], layers: [])
        try made.validate()
        return made
    }

    func applying(_ edit: PaintLayerEdit) throws -> PaintStack {
        var made = self
        func find(_ id: UUID) throws -> Int {
            guard let i = index(of: id) else { throw PolyCoreError.invalidOperation("This paint layer no longer exists.") }
            return i
        }
        switch edit {
        case .add(let layer, let above):
            made.layers.insert(layer, at: try above.map { try find($0) + 1 } ?? layers.count)
        case .remove(let id): made.layers.remove(at: try find(id))
        case .duplicate(let id, let newID):
            let i = try find(id)
            let copy = layers[i].copy(name: "\(layers[i].name) Copy")
            var layer = PaintLayer(id: newID, name: copy.name, isVisible: copy.isVisible, opacity: copy.opacity, blend: copy.blend, hasMask: copy.hasMask)
            layer.planes = copy.planes
            made.layers.insert(layer, at: i + 1)
        case .move(let id, let to):
            let layer = made.layers.remove(at: try find(id))
            guard (0...made.layers.count).contains(to) else { throw PolyCoreError.invalidOperation("There is no such place in the layer list.") }
            made.layers.insert(layer, at: to)
        case .change(let id, let name, let visible, let opacity, let blend, let usesMask):
            let i = try find(id)
            if let name { made.layers[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
            if let visible { made.layers[i].isVisible = visible }
            if let opacity { made.layers[i].opacity = opacity }
            if let blend { made.layers[i].blend = blend }
            if let usesMask { made.layers[i].hasMask = usesMask }
        case .mergeDown(let id):
            let i = try find(id)
            guard i > 0 else { throw PolyCoreError.invalidOperation("There is no layer below this one.") }
            guard layers[i].isVisible, layers[i - 1].isVisible else { throw PolyCoreError.invalidOperation("Show both layers before merging them.") }
            made.layers[i - 1] = Self.merged(layers[i], onto: layers[i - 1])
            made.layers.remove(at: i)
        case .mask(let id, let change):
            let i = try find(id)
            switch change {
            case .remove: made.layers[i].hasMask = false; made.layers[i].planes[.mask] = nil
            case .reveal: made.layers[i].hasMask = true; made.layers[i].planes[.mask] = nil
            case .hide:
                let black = PaintBlock(uniform: 0)
                made.layers[i].hasMask = true
                made.layers[i].planes[.mask] = Dictionary(uniqueKeysWithValues: places.map { ($0, black) })
            case .invert:
                guard layers[i].hasMask else { throw PolyCoreError.invalidOperation("This layer has no mask yet.") }
                let old = layers[i].planes[.mask] ?? [:], all = places
                let blocks = paintParallel(all.count) { n -> PaintBlock? in
                    guard let block = old[all[n]] else { return PaintBlock(uniform: 0) }
                    let pixels = block.pixels.copy()
                    for k in 0..<PaintBlock.texels { pixels.bytes[k * 4] = 255 - pixels.bytes[k * 4] }
                    return PaintPlane.mask.block(pixels)
                }
                made.layers[i].planes[.mask] = Dictionary(uniqueKeysWithValues: zip(all, blocks).compactMap { p, b in b.map { (p, $0) } })
            }
        case .clear(let id):
            let i = try find(id)
            for plane in PaintPlane.painted { made.layers[i].planes[plane] = nil }
        case .bump(let value): made.bump = value
        }
        guard made.layers.allSatisfy({ !$0.name.isEmpty && $0.name.utf8.count <= 256 }) else {
            throw PolyCoreError.invalidOperation("Give the paint layer a name of up to 256 letters.")
        }
        guard made.layers.allSatisfy({ $0.opacity.isFinite && (0...1).contains($0.opacity) }) else {
            throw PolyCoreError.invalidOperation("Layer opacity goes from 0 to 1.")
        }
        guard made.bump.isFinite, Self.bumps.contains(made.bump) else { throw PolyCoreError.invalidOperation("Bump height goes from 0 to 0.2.") }
        guard made.layers.count <= Self.maximumLayers else {
            throw PolyCoreError.invalidOperation("A material holds up to \(Self.maximumLayers) paint layers. Merge some of them first.")
        }
        return made
    }

    /// Keeps the look when both layers use Normal. Other modes also depend on what lies further below.
    private static func merged(_ upper: PaintLayer, onto lower: PaintLayer) -> PaintLayer {
        var made = PaintLayer(id: lower.id, name: lower.name, blend: lower.blend)
        for plane in PaintPlane.painted {
            let a = lower.planes[plane] ?? [:], b = upper.planes[plane] ?? [:]
            let places = Set(a.keys).union(b.keys).sorted()
            let empty = PaintBlock(uniform: 0)
            let blocks = paintParallel(places.count) { i -> PaintBlock? in
                let p = places[i], out = PaintPixels()
                let ma = lower.hasMask ? lower.planes[.mask]?[p]?.pixels : nil, mb = upper.hasMask ? upper.planes[.mask]?[p]?.pixels : nil
                // Held here, because the shared budget may let go of unpacked blocks at any time.
                let below = (a[p] ?? empty).pixels, above = (b[p] ?? empty).pixels
                defer { withExtendedLifetime((below, above, ma, mb)) {} }
                pg_paint_merge(below.bytes, Float(lower.opacity), ma?.bytes, above.bytes, Float(upper.opacity),
                               mb?.bytes, plane.kernel, upper.blend.kernel, out.bytes, PaintBlock.texels)
                return plane.block(out)
            }
            let kept = Dictionary(uniqueKeysWithValues: zip(places, blocks).compactMap { p, b in b.map { (p, $0) } })
            if !kept.isEmpty { made.planes[plane] = kept }
        }
        return made
    }

    /// Replaces blocks of one layer. A nil block becomes empty.
    internal func replacing(_ blocks: [PaintPlane: [PaintPlace: PaintBlock?]], in id: UUID) throws -> PaintStack {
        guard let i = index(of: id) else { throw PolyCoreError.invalidOperation("This paint layer no longer exists.") }
        var made = self
        for (plane, list) in blocks {
            for (place, block) in list { made.layers[i].planes[plane, default: [:]][place] = block }
            if made.layers[i].planes[plane]?.isEmpty == true { made.layers[i].planes[plane] = nil }
        }
        return made
    }

    /// Everything that decides the pixels of one map, per block.
    private func recipe(_ map: PaintMap) -> [PaintPlace: [AnyHashable]] {
        var made: [PaintPlace: [AnyHashable]] = [:]
        for layer in layers where layer.isVisible && layer.opacity > 0 {
            for (place, block) in layer.planes[map.plane] ?? [:] {
                made[place, default: []] += [layer.opacity, layer.blend, block, layer.hasMask ? layer.planes[.mask]?[place] : nil]
            }
        }
        return made
    }

    /// Blocks of a map that look different in another version.
    func changedPlaces(_ map: PaintMap, from old: PaintStack) -> Set<PaintPlace> {
        let a = old.recipe(map), b = recipe(map)
        var made = Set(a.keys).union(b.keys)
        if map != .normal || bump == old.bump { made = made.filter { a[$0] != b[$0] } }
        return PaintCompositor.affected(made, map: map, in: self)
    }
}

public extension MaterialResource {
    /// Why this material has to become images before it can be painted. Nil when its maps can be painted as they are.
    func paintNeedsImages(renderUVLayer: UInt32) -> String? {
        if shaderGraph != nil { return "Nodes compute the look of this material. Turn it into images to paint on it." }
        let maps = [baseColorTexture, metallicRoughnessTexture].compactMap { $0.map { $0.uvLayerID ?? renderUVLayer } }
        if Set(maps).count > 1 { return "The maps of this material use different UV maps. Turn them into images to paint on it." }
        return nil
    }
}

// MARK: - Change

/// One finished step: layers, their flattened maps and everything needed to go back.
public struct PaintLayersChange: Sendable {
    public let label: String
    public let materialID: MaterialID
    /// The state this step was made from. The step fails when the document has another one.
    public let before: PaintStack?
    /// Nil takes the layers off.
    public let after: PaintStack?
    /// New or replaced flattened maps, and images made for the base.
    public var images: [ImageResource]
    /// Set with `after` nil to leave the flattened maps on the material.
    public var keepsMaps = false
    /// The object that was painted. It must be unlocked.
    public var objectID: ObjectID?
    /// A material that does not exist yet, for an empty slot of `objectID`.
    public var newMaterial: (material: MaterialResource, slot: Int)?
    /// Differences for the undo history, made beside the interface along with the maps.
    var patches: [ImageID: PaintPNG.Patch] = [:]

    public static func remove(_ stack: PaintStack, from id: MaterialID, keepingMaps: Bool, objectID: ObjectID? = nil) -> PaintLayersChange {
        PaintLayersChange(label: keepingMaps ? "Flatten Paint Layers" : "Remove Paint Layers", materialID: id, before: stack, after: nil,
                          images: [], keepsMaps: keepingMaps, objectID: objectID)
    }
}

public extension PaintCompositor {
    /// Flattens what differs between two versions. Heavy for whole maps, so call it away from the main thread.
    func change(_ label: String, materialID: MaterialID, name: String, from before: PaintStack?, to wanted: PaintStack,
                images: [ImageID: ImageResource], isCancelled: @Sendable () -> Bool = { false }) throws -> PaintLayersChange {
        // Without layers the original material is back, also one that had become images.
        if before != nil, wanted.layers.isEmpty { return PaintLayersChange(label: label, materialID: materialID, before: before, after: nil, images: []) }
        var after = wanted
        var made: [ImageResource] = []
        var patches: [ImageID: PaintPNG.Patch] = [:]
        try Self.checkRoom(adding: PaintMap.allCases.filter { map in before?.maps[map] == nil && (after.isBaseMade && map != .normal || after.layers.contains { $0.holds(map.plane) }) }.count,
                           of: after, to: images)
        for map in PaintMap.allCases {
            let hasPaint = after.layers.contains { $0.holds(map.plane) }
            // A material that computed its look loses the computation, so its maps are needed from the start.
            guard hasPaint || (after.isBaseMade && map != .normal) else { after.maps[map] = nil; continue }
            if map == .normal, let problem = after.heightProblem { throw PolyCoreError.invalidOperation(problem) }
            let old = before?.maps[map]
            let changed = old == nil ? nil : after.changedPlaces(map, from: before!)
            if let old { after.maps[map] = old }
            if changed?.isEmpty == true { continue }
            try prepare(after, map: map, isCancelled: isCancelled)
            for tile in after.tiles {
                if let changed, !changed.contains(where: { $0.tile == tile }) { continue }
                let id = old?[tile] ?? ImageID()
                let title = "\(name) \(map.displayName)" + (after.isTiled ? " \(tile)" : "")
                let image = try image(after, map: map, tile: tile, id: id, name: old.flatMap { images[$0[tile]!]?.name } ?? title,
                                      old: old == nil ? nil : images[id], changed: changed, isCancelled: isCancelled)
                after.maps[map, default: [:]][tile] = id
                if old != nil, let previous = images[id] { patches[id] = PaintPNG.Patch(old: previous, new: image) }
                made.append(image)
            }
        }
        try after.validate()
        var change = PaintLayersChange(label: label, materialID: materialID, before: before, after: after, images: made)
        change.patches = patches
        return change
    }
}

/// Maps that a stroke is about to make. A viewport shows them while nothing is in the document yet.
public struct PaintRehearsal: Sendable {
    public let maps: [PaintMap: [Int: ImageID]]
    public let images: [ImageResource]
    private let stack: PaintStack

    public func shown(_ material: MaterialResource, before: PaintStack?) -> MaterialResource { stack.painted(material, before: before) }

    fileprivate init(stack: PaintStack, images: [ImageResource]) {
        self.stack = stack
        self.images = images
        maps = stack.maps
    }
}

extension PaintCompositor {
    /// Says so before anybody paints what could not be saved.
    static func checkRoom(adding maps: Int, of stack: PaintStack, to images: [ImageID: ImageResource]) throws {
        guard maps > 0, PaintStack.decodedBytes(images.values) + maps * stack.texels * 4 > PaintStack.maximumDocumentBytes else { return }
        throw PaintStack.noRoom
    }
}

extension PaintStack {
    static let noRoom = PolyCoreError.invalidOperation("The painted maps would take the images of this project past 1 GB, and it could not be saved. Use smaller maps or fewer UV squares, or remove images that nothing uses.")

    /// Equal images are stored once.
    static func decodedBytes(_ images: some Sequence<ImageResource>) -> Int {
        var seen = Set<String>(), bytes = 0
        for image in images where seen.insert(image.sha256).inserted { bytes += image.width * image.height * 4 }
        return bytes
    }
}

public extension PaintCompositor {
    /// True while the pictures below the layers are the ones this compositor has read.
    func reads(_ images: [ImageID: ImageResource], below stack: PaintStack) -> Bool {
        stack.base.values.allSatisfy { $0.values.allSatisfy { self.images[$0]?.sha256 == images[$0]?.sha256 } }
    }

    /// Makes the maps that painting these values needs and that do not exist yet. Nil when all are there. Heavy.
    func rehearse(_ stack: PaintStack, values: PaintValues, isCancelled: @Sendable () -> Bool = { false }) throws -> PaintRehearsal? {
        var after = stack, images: [ImageResource] = []
        try Self.checkRoom(adding: PaintMap.allCases.filter { values.planes.contains($0.plane) && stack.maps[$0] == nil && ($0 != .normal || stack.heightProblem == nil) }.count,
                           of: stack, to: self.images)
        for map in PaintMap.allCases where values.planes.contains(map.plane) {
            if map == .normal, stack.heightProblem != nil { continue }
            try prepare(stack, map: map, isCancelled: isCancelled)
            guard stack.maps[map] == nil else { continue }
            for tile in stack.tiles {
                let id = ImageID()
                images.append(try image(stack, map: map, tile: tile, id: id, name: "Paint", isCancelled: isCancelled))
                after.maps[map, default: [:]][tile] = id
            }
        }
        return images.isEmpty ? nil : PaintRehearsal(stack: after, images: images)
    }
}

// MARK: - Document

public extension DocumentSnapshot {
    /// Images that paint layers need besides the ones materials show.
    var paintImageIDs: Set<ImageID> { paintStacks.values.reduce(into: []) { $0.formUnion($1.imageIDs) } }

    @discardableResult
    func validatePaintLayers() throws -> Bool {
        for (id, stack) in paintStacks {
            guard let material = materials[id] else { throw PolyCoreError.invalidOperation("Paint layers belong to a material that does not exist.") }
            try stack.validate()
            guard stack.isShown(by: material) else {
                throw PolyCoreError.invalidOperation("‘\(material.name)’ has paint layers. Flatten or remove them before you change its color, roughness, metalness or bump maps.")
            }
            for image in stack.imageIDs where images[image] == nil {
                throw PolyCoreError.invalidOperation("The paint layers on ‘\(material.name)’ need an image that is missing.")
            }
            for image in stack.generatedImageIDs {
                guard let made = images[image], made.isMissingOrCorrupt || (made.width == stack.width && made.height == stack.height) else {
                    throw PolyCoreError.invalidOperation("A painted map of ‘\(material.name)’ has the wrong size.")
                }
            }
        }
        return !paintStacks.isEmpty
    }
}

extension DocumentSnapshot {
    mutating func applyPaintLayers(_ change: PaintLayersChange) throws {
        let id = change.materialID
        guard paintStacks[id] == change.before else {
            throw PolyCoreError.invalidOperation("The paint layers changed in the meantime. Try this step again.")
        }
        if let (material, slot) = change.newMaterial {
            let stale = PolyCoreError.invalidOperation("The material slot changed in the meantime. Try this step again.")
            guard let object = change.objectID, var target = objects[object], case .mesh(var data) = target.kind, material.id == id,
                  materials[id] == nil, slot >= 0 else { throw stale }
            if let i = target.surfaceWear?.slots.firstIndex(where: { $0.index == slot && $0.worn != nil }) {
                // Paint lies below wear, so the new material becomes what wear covers.
                guard target.surfaceWear?.slots[i].original == nil else { throw stale }
                target.surfaceWear?.slots[i].original = id
            } else {
                guard !data.materialSlots.indices.contains(slot) || data.materialSlots[slot] == nil else { throw stale }
                try data.extendMaterialSlots(toInclude: slot)
                data.materialSlots[slot] = id
                target.kind = .mesh(data)
            }
            objects[object] = target
            materials[id] = material
        }
        let held = PaintStack.decodedBytes(images.values)
        guard var material = materials[id] else { throw PolyCoreError.materialNotFound(id) }
        guard !objects.values.contains(where: { $0.surfaceWear?.slots.contains { $0.worn == id } == true }) else {
            throw PolyCoreError.invalidOperation("‘\(material.name)’ is made by wear and dirt. Paint on the material below it.")
        }
        let mine = change.before.map { $0.generatedImageIDs.union($0.isBaseMade ? Set($0.base.values.flatMap(\.values)) : []) } ?? []
        for image in change.images {
            guard images[image.id] == nil || mine.contains(image.id) else { throw PolyCoreError.duplicateIdentifier("Image \(image.id.uuidString)") }
            images[image.id] = image
            repairIssues.removeAll { $0.targetEntity == image.id.uuidString }
        }
        if let after = change.after {
            if change.before == nil {
                guard PaintedFields(material) == after.original else {
                    throw PolyCoreError.invalidOperation("The material changed in the meantime. Try this step again.")
                }
            }
            material = after.painted(material, before: change.before)
        } else {
            guard let before = change.before else { throw PolyCoreError.invalidOperation("‘\(material.name)’ has no paint layers.") }
            if !change.keepsMaps {
                before.original.put(back: &material)
                before.originalLook?.put(on: &material)
            }
        }
        materials[id] = material
        paintStacks[id] = change.after
        let kept = referencedImages().union(paintImageIDs).union(referencePictureImageIDs)
        for image in mine where !kept.contains(image) { images[image] = nil }
        let now = PaintStack.decodedBytes(images.values)
        if now > PaintStack.maximumDocumentBytes, now > held { throw PaintStack.noRoom }
    }

    /// A new picture below the layers shows through them at once.
    private mutating func flattenReplacedImages(from old: DocumentSnapshot) throws {
        func isReplaced(_ id: ImageID) -> Bool { old.images[id].map { $0.sha256 != images[id]?.sha256 } ?? false }
        for (id, stack) in paintStacks.sorted(by: { $0.key < $1.key }) {
            let name = materials[id]?.name ?? ""
            if stack.isBaseMade {
                guard !stack.original.imageIDs.contains(where: { isReplaced($0) && old.images[$0]?.isMissingOrCorrupt == false }) else {
                    throw PolyCoreError.invalidOperation("‘\(name)’ was turned into images from this picture before it was painted. Remove its paint layers first, then replace the picture.")
                }
                continue
            }
            var compositor: PaintCompositor?
            for (map, ids) in stack.maps {
                for (tile, made) in ids {
                    guard let below = stack.base[map]?[tile], isReplaced(below), let known = images[made] else { continue }
                    let tools = compositor ?? PaintCompositor(images: images)
                    compositor = tools
                    try tools.prepare(stack, map: map)
                    images[made] = try tools.image(stack, map: map, tile: tile, id: made, name: known.name)
                }
            }
        }
    }

    /// Materials and images change through many commands. None of them may leave layers that no longer match.
    mutating func reconcilePaintLayers(from old: DocumentSnapshot, command: DocumentCommand) throws {
        for id in paintStacks.keys where materials[id] == nil { paintStacks[id] = nil }
        guard !paintStacks.isEmpty else { return }
        if case .setPaintLayers = command {} else if images != old.images {
            for (id, stack) in paintStacks where old.paintStacks[id] == stack {
                let made = stack.generatedImageIDs.union(stack.isBaseMade ? stack.base.values.flatMap(\.values) : [])
                for image in made where images[image]?.sha256 != old.images[image]?.sha256 && old.images[image]?.isMissingOrCorrupt == false {
                    throw PolyCoreError.invalidOperation("This image is made from the paint layers of ‘\(materials[id]?.name ?? "")’. Paint on the layers, or flatten them first.")
                }
            }
        }
        if images != old.images { try flattenReplacedImages(from: old) }
        try validatePaintLayers()
    }

    /// Gives a copied material its own layers and maps.
    mutating func duplicatePaintLayers(from source: MaterialID, to copy: MaterialID) {
        guard var stack = paintStacks[source], var material = materials[copy] else { return }
        var renamed: [ImageID: ImageID] = [:]
        for id in stack.generatedImageIDs.sorted() {
            guard let image = images[id] else { continue }
            let made = ImageID()
            renamed[id] = made
            images[made] = ImageResource(id: made, name: image.name, sha256: image.sha256, format: image.format, width: image.width, height: image.height,
                                         encodedBytes: image.encodedBytes, isMissingOrCorrupt: image.isMissingOrCorrupt)
        }
        for (map, ids) in stack.maps { stack.maps[map] = ids.mapValues { renamed[$0] ?? $0 } }
        // Made base images are shared. They never change.
        material = stack.painted(material, before: paintStacks[source])
        materials[copy] = material
        paintStacks[copy] = stack
    }
}

// MARK: - History

/// What one step changed, without the documents around it.
struct PaintLayersDelta: Sendable {
    private struct Side: Sendable {
        var stack: PaintStack?
        var material: MaterialResource?
        var object: SceneObject?
    }
    private enum ImageChange: Sendable {
        case added(ImageResource), removed(ImageResource), changed(PaintPNG.Patch)
    }
    private let materialID: MaterialID
    private let objectID: ObjectID?
    private let old, new: Side
    private let images: [ImageID: ImageChange]
    let estimatedBytes: Int

    init(change: PaintLayersChange, before: DocumentSnapshot, after: DocumentSnapshot) {
        let id = change.materialID
        materialID = id
        objectID = change.newMaterial == nil ? nil : change.objectID
        old = Side(stack: before.paintStacks[id], material: before.materials[id], object: objectID.flatMap { before.objects[$0] })
        new = Side(stack: after.paintStacks[id], material: after.materials[id], object: objectID.flatMap { after.objects[$0] })
        var touched = Set(change.images.map(\.id))
        if let stack = change.before { touched.formUnion(stack.imageIDs) }
        var list: [ImageID: ImageChange] = [:]
        var bytes = 1024
        for image in touched {
            switch (before.images[image], after.images[image]) {
            case (nil, let a?): list[image] = .added(a); bytes += a.encodedBytes.count
            case (let b?, nil): list[image] = .removed(b); bytes += b.encodedBytes.count
            case (let b?, let a?) where a != b:
                let known = change.patches[image], patch = known.flatMap { $0.oldHash == b.sha256 && $0.newHash == a.sha256 ? $0 : nil } ?? PaintPNG.Patch(old: b, new: a)
                list[image] = .changed(patch)
                bytes += patch.estimatedBytes
            default: break
            }
        }
        images = list
        // Blocks that both sides share cost nothing extra.
        func blocks(_ stack: PaintStack?) -> [ObjectIdentifier: Int] {
            var made: [ObjectIdentifier: Int] = [:]
            for layer in stack?.layers ?? [] { for plane in layer.planes.values { for b in plane.values { made[ObjectIdentifier(b)] = b.storedBytes } } }
            return made
        }
        let a = blocks(old.stack), b = blocks(new.stack)
        for (key, size) in a where b[key] == nil { bytes += size }
        for (key, size) in b where a[key] == nil { bytes += size }
        estimatedBytes = bytes + (a.count + b.count) * 32
    }

    func applying(to snapshot: DocumentSnapshot, forward: Bool) throws -> DocumentSnapshot {
        var result = snapshot
        let side = forward ? new : old
        for (id, change) in images {
            switch change {
            case .added(let image): result.images[id] = forward ? image : nil
            case .removed(let image): result.images[id] = forward ? nil : image
            case .changed(let patch):
                guard let image = result.images[id] else { throw PolyCoreError.invalidOperation("A painted map is missing. Nothing was undone.") }
                result.images[id] = try patch.applying(to: image, forward: forward)
            }
        }
        result.paintStacks[materialID] = side.stack
        result.materials[materialID] = side.material
        if let objectID { result.objects[objectID] = side.object }
        return result
    }
}

/// Paint on one UV map of one mesh. Changing the map moves the paint on the surface.
public struct PaintedMap: Hashable, Sendable {
    public let meshID: MeshID
    public let uvLayerID: UInt32
    public let materialID: MaterialID
}

public extension DocumentSnapshot {
    /// The paint that lies on a UV map of a mesh, for every object that uses the mesh. Nil means the map that UV edits change.
    func paintedMaps(on meshID: MeshID, uvLayer: UInt32? = nil) -> Set<PaintedMap> {
        guard !paintStacks.isEmpty, let mesh = meshes[meshID] else { return [] }
        let changed = uvLayer ?? mesh.activeUVLayerID
        var result = Set<PaintedMap>()
        for objectID in objectsUsingMesh(meshID) {
            for slot in (objects[objectID]?.kind.meshData?.materialSlots ?? []).indices {
                guard let id = unwornMaterialID(objectID: objectID, slot: slot), let stack = paintStacks[id], !stack.layers.isEmpty else { continue }
                let layer = stack.uvLayerID ?? materials[id].flatMap { PaintedFields($0).bindings.first?.uvLayerID } ?? mesh.renderUVLayerID
                if layer == changed { result.insert(PaintedMap(meshID: meshID, uvLayerID: layer, materialID: id)) }
            }
        }
        return result
    }

    /// Says which paint moves when `edited` takes the place of the mesh with the same ID, or nil when none does.
    func paintMoveWarning(for edited: MeshHandle) -> DiagnosticItem? {
        guard !paintStacks.isEmpty, let mesh = meshes[edited.meshID] else { return nil }
        let moved = mesh.uvLayers.filter { mesh.uvCoordinates(layerID: $0.id) != edited.uvCoordinates(layerID: $0.id) }
            .reduce(into: Set<PaintedMap>()) { $0.formUnion(paintedMaps(on: mesh.meshID, uvLayer: $1.id)) }
        guard !moved.isEmpty else { return nil }
        let names = paintedNames(moved)
        return DiagnosticItem(code: "PAINT_MOVED", severity: .warning, message: "The UV map changed, so the paint of \(names) moved on the surface.",
                              targetEntity: moved.map(\.materialID).min()?.uuidString,
                              suggestedAction: "Undo to put the paint back. Change the UV map before painting.")
    }

    func paintedNames(_ maps: Set<PaintedMap>) -> String {
        let names = Set(maps.map(\.materialID)).compactMap { materials[$0]?.name }.sorted().map { "‘\($0)’" }
        return names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
    }
}
