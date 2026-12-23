import Foundation
import PolyCore
import PolyGeometry
import simd

/// The material that paint on one slot of an object goes to, with everything a first stroke has to set up:
/// a UV map, images for a material that computes its look, and a material for an empty slot.
/// Making one can be slow, so callers do it on a background task.
public struct PaintTarget: Sendable {
    public enum Layout: Sendable, Equatable {
        case good
        /// Paint works, but one touch shows in several places.
        case shared(String)
        /// Nothing can be painted before the object is unwrapped.
        case needsUnwrap(String)
        case blocked(String)
    }

    public struct Inspection: Sendable, Equatable {
        public var layout: Layout
        /// Why the material becomes images first.
        public var needsImages: String?
        /// Why this material cannot be painted at all.
        public var obstacle: String?
        /// Other objects that show the same material, and so the same paint.
        public var sharing: [ObjectID]
        /// UV squares the slot reaches.
        public var tiles: [Int]
    }

    public let objectID: ObjectID
    public let slot: Int
    public let materialID: MaterialID
    /// The material as it is in the document, or the one an empty slot gets.
    public let material: MaterialResource
    public var name: String { material.name }
    /// Layers in the document. Nil before the first step.
    public let before: PaintStack?
    /// Layers to work on: the ones in the document, or a new empty stack.
    public let stack: PaintStack
    /// All images the layers can need, including ones that are not in the document yet.
    public let images: [ImageID: ImageResource]
    private let unwrapping: DocumentCommand?
    /// The shape after setup. Nil when setup changed nothing.
    private let shape: MeshHandle?
    private let baked: [ImageResource]
    private let newMaterial: MaterialResource?

    // MARK: Inspection

    public static func inspect(objectID: ObjectID, slot: Int, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator()) throws -> Inspection {
        let mesh = try SurfaceWearBaker.surface(of: objectID, in: snapshot, evaluator: evaluator)
        let id = snapshot.unwornMaterialID(objectID: objectID, slot: slot), material = id.flatMap { snapshot.materials[$0] }
        let stack = id.flatMap { snapshot.paintStacks[$0] }
        let layer = stack?.uvLayerID ?? material.flatMap { PaintedFields($0).bindings.first?.uvLayerID } ?? mesh.renderUVLayerID
        let (layout, tiles) = try Self.layout(of: mesh, layer: layer, slot: slot, object: objectID, in: snapshot, isTiled: stack?.isTiled ?? false)
        var obstacle: String?
        if stack == nil, let material {
            do { _ = try SurfaceSource.check(material, images: snapshot.images, purpose: "paint") } catch { obstacle = error.localizedDescription }
        }
        let sharing = id.map { Self.sharing($0, besides: objectID, in: snapshot) } ?? []
        var needsImages = stack == nil ? material?.paintNeedsImages(renderUVLayer: mesh.renderUVLayerID) : nil
        if needsImages != nil, obstacle == nil, let material, let look = try Self.look(of: material), look != PaintedLook(material) {
            needsImages! += " Glow, glass, sheen and depth that nodes make keep one value over the whole surface."
        }
        return Inspection(layout: layout, needsImages: needsImages,
                          obstacle: obstacle, sharing: sharing, tiles: tiles)
    }

    private static func sharing(_ material: MaterialID, besides object: ObjectID, in snapshot: DocumentSnapshot) -> [ObjectID] {
        snapshot.objectOrder.filter { other in
            other != object && snapshot.objects[other]?.kind.meshData?.materialSlots.indices.contains { snapshot.unwornMaterialID(objectID: other, slot: $0) == material } == true
        }
    }

    /// Glow, glass and the like that nodes decide. Nil without nodes.
    private static func look(of material: MaterialResource) throws -> PaintedLook? {
        guard material.shaderGraph?.program != nil else { return nil }
        return PaintedLook(try MaterialIR.compile(material: material).resolvedMaterial(from: material))
    }

    private static func layout(of mesh: MeshHandle, layer: UInt32, slot: Int, object: ObjectID, in snapshot: DocumentSnapshot, isTiled: Bool) throws -> (Layout, [Int]) {
        func missing(_ reason: String) -> Layout {
            SurfaceWearBaker.unwrapObstacle(object, in: snapshot).map { .blocked("\(reason) \($0)") } ?? .needsUnwrap(reason)
        }
        guard let uvs = mesh.uvCoordinates(layerID: layer) else { return (missing("The shape has no UV map."), []) }
        let sampler = try SurfaceWearSampler(mesh: mesh.settingRenderUVLayer(layer)), area = sampler.layout(slot: slot)
        guard area.surfaceArea > 0 else { return (.blocked("No face uses this material slot."), []) }
        if area.collapsedArea > area.surfaceArea * 0.5 { return (missing("The faces have no place in the UV map."), []) }
        // The squares that faces reach.
        var tiles = Set<Int>()
        withExtendedLifetime(mesh) {
            for face in mesh.faces where Int(face.materialSlot) == slot {
                let ring = uvs[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)]
                let middle = ring.reduce(SIMD2<Float>.zero, +) / Float(max(1, ring.count))
                // Corners count a little towards the middle, so that touching a border does not add the next square.
                for corner in [middle] + ring.map({ $0 + (middle - $0) * 0.001 }) where corner.x.isFinite && corner.y.isFinite && abs(corner.x) < 100 && abs(corner.y) < 1000 {
                    let u = Int(corner.x.rounded(.down)), v = Int(corner.y.rounded(.down))
                    if (0..<10).contains(u), (0..<100).contains(v) { tiles.insert(1001 + u + v * 10) }
                }
            }
        }
        var layout = Layout.good
        if !isTiled, area.outsideArea > area.surfaceArea * 0.001 {
            layout = tiles.count > 1 ? .shared("The UV map reaches over \(tiles.count) squares. Without separate images for them, paint repeats in each.")
                : .shared("The UV map repeats, so paint repeats too.")
        } else if !isTiled {
            let size = 256, rows = 32
            let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * rows)
            defer { texels.deallocate() }
            var covered = 0, overlapping = 0
            for start in stride(from: 0, to: size, by: rows) {
                let part = try sampler.read(slot: slot, size: size, rows: start..<(start + rows), masks: false, into: texels)
                covered += part.covered
                overlapping += part.overlapping
            }
            if Double(overlapping) > Double(covered) * 0.02 { layout = .shared("Several faces share the same place in the UV map, so paint on one shows on the others.") }
        }
        if area.collapsedArea > area.surfaceArea * 0.01, layout == .good { layout = .shared("Some faces have no place in the UV map and stay unpainted.") }
        return (layout, tiles.sorted())
    }

    // MARK: Setup

    /// - Parameters:
    ///   - size: Side of new maps. Nil follows the maps the material has, or 2048.
    ///   - unwrap: Give the object a new UV layout first. Images it already shows keep their places.
    ///   - separateTiles: Give each UV square an image of its own.
    public init(objectID: ObjectID, slot: Int, in document: DocumentSnapshot, size: Int? = nil, unwrap: Bool = false, separateTiles: Bool? = nil,
                evaluator: SceneEvaluator = SceneEvaluator()) throws {
        guard let object = document.objects[objectID], let data = object.kind.meshData else { throw PolyCoreError.invalidOperation("Select a mesh object first.") }
        guard !document.effectiveLocked(objectID: objectID) else { throw PolyCoreError.objectLocked(objectID) }
        let known = document.unwornMaterialID(objectID: objectID, slot: slot)
        self.objectID = objectID
        self.slot = slot
        if let known, let stack = document.paintStacks[known], let material = document.materials[known] {
            guard !unwrap else { throw PolyCoreError.invalidOperation("The paint layers of ‘\(material.name)’ depend on the UV map. Flatten or remove them before you unwrap again.") }
            (materialID, self.material, before, self.stack, images) = (known, material, stack, stack, document.images)
            (unwrapping, baked, newMaterial, shape) = (nil, [], nil, nil)
            return
        }
        let title = object.name.isEmpty ? "Paint" : "\(object.name.prefix(100)) Paint"
        let material = known.flatMap { document.materials[$0] } ?? MaterialResource(name: title)
        _ = try SurfaceSource.check(material, images: document.images, purpose: "paint")
        var working = document, command: DocumentCommand?
        if unwrap {
            let made = try SurfaceWearBaker.unwrap(objectID, in: document, resolution: size ?? 2048, purpose: "Paint")
            working = try DocumentReducer.apply(command: made, to: document, selection: SelectionState()).get().snapshot
            command = made
        }
        let mesh = try SurfaceWearBaker.surface(of: objectID, in: working, evaluator: evaluator)
        // A new layout next to one that images rely on is the only map the shape did not have before.
        let old = Set(document.meshes[data.meshID]?.uvLayers.map(\.id) ?? [])
        let added = unwrap ? mesh.uvLayers.map(\.id).first { !old.contains($0) } : nil
        let fields = PaintedFields(material), layer = added ?? fields.bindings.first?.uvLayerID ?? mesh.renderUVLayerID
        let (layout, tiles) = try Self.layout(of: mesh, layer: layer, slot: slot, object: objectID, in: working, isTiled: separateTiles ?? false)
        switch layout {
        case .needsUnwrap(let reason): throw PolyCoreError.invalidOperation("\(reason) Unwrap the object first, or allow unwrapping.")
        case .blocked(let reason): throw PolyCoreError.invalidOperation(reason)
        case .good, .shared: break
        }
        let bakes = material.paintNeedsImages(renderUVLayer: mesh.renderUVLayerID) != nil
        // The other users of the material have shapes of their own. Images made for this one would not fit them.
        if let known {
            let others = Self.sharing(known, besides: objectID, in: document)
            let changesAll = unwrap || bakes || separateTiles == true
            let misses = others.contains { other in
                document.objects[other]?.kind.meshData.flatMap { document.meshes[$0.meshID] }.map { $0.uvCoordinates(layerID: layer == mesh.renderUVLayerID ? nil : layer) == nil } ?? false
            }
            if !others.isEmpty, changesAll || misses {
                throw PolyCoreError.invalidOperation("‘\(material.name)’ is also on ‘\(document.objects[others[0]]?.name ?? "")’\(others.count > 1 ? " and \(others.count - 1) more" : ""), which this step would change. Choose Make Its Own, or give this object a copy of the material, first.")
            }
            if bakes, data.materialSlots.indices.contains(where: { $0 != slot && document.unwornMaterialID(objectID: objectID, slot: $0) == known }) {
                throw PolyCoreError.invalidOperation("‘\(material.name)’ is on another material slot of this object too. Choose Make Its Own, or give this slot a copy of the material, first.")
            }
        }
        // Unwrapping in place moves what the maps of this material show, so they are made again for the new layout.
        let moved = unwrap && !fields.bindings.isEmpty
        var pictures: [ImageResource] = [], ids: (color: ImageID, finish: ImageID)?
        if moved || bakes {
            guard separateTiles != true else { throw PolyCoreError.invalidOperation("Nodes become one image. Paint without separate images per UV square.") }
            let side = size ?? min(4096, max(1024, PaintStack.sizes.first { $0 >= fields.bindings.compactMap { working.images[$0.imageID]?.width }.max() ?? 0 } ?? 4096))
            pictures = try Self.bake(material, mesh: mesh, layer: layer, slot: slot, size: side, images: working.images)
            ids = (pictures[0].id, pictures[1].id)
        }
        let all = working.images.merging(pictures.map { ($0.id, $0) }) { $1 }
        stack = try PaintStack.start(for: material, images: all, renderUVLayer: mesh.renderUVLayerID, tiles: tiles, isTiled: separateTiles,
                                     size: ids == nil && !fields.bindings.isEmpty && size == nil ? nil : pictures.first?.width ?? size,
                                     baked: ids, look: ids == nil ? nil : Self.look(of: material), uvLayer: layer == mesh.renderUVLayerID ? nil : layer)
        (materialID, self.material, before, images) = (material.id, material, nil, all)
        (unwrapping, baked, newMaterial, shape) = (command, pictures, known == nil ? material : nil, mesh)
    }

    /// The look of a material without wear, read at every point of a UV map.
    private static func bake(_ material: MaterialResource, mesh: MeshHandle, layer: UInt32, slot: Int, size: Int, images: [ImageID: ImageResource]) throws -> [ImageResource] {
        let source = try SurfaceSource(material, images: images, mesh: mesh, size: size, purpose: "paint")
        let sampler = try SurfaceWearSampler(mesh: mesh.settingRenderUVLayer(layer)), band = max(8, 32_768 / size)
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: size * size * 10 + size * band * MemoryLayout<PGWearTexel>.stride), priority: .foreground)
        defer { lease.release() }
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * band)
        defer { texels.deallocate() }
        var canvas = SurfaceCanvas(size: size), recipe = SurfaceWearPreset.wood.recipe(size: 1)
        recipe.edges = nil
        recipe.dirt = nil
        for start in stride(from: 0, to: size, by: band) {
            try Task.checkCancellation()
            let rows = start..<min(size, start + band)
            _ = try sampler.read(slot: slot, size: size, rows: rows, masks: false, into: texels)
            _ = canvas.paint(rows: rows, texels: UnsafeBufferPointer(texels), source: source, recipe: recipe)
        }
        canvas.finish(padding: max(4, size / 64))
        return try [(canvas.color, "color", true), (canvas.finish, "metal and roughness", false)].map { pixels, suffix, srgb in
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: size, height: size, isSRGB: srgb, preserveAlpha: srgb && !material.alphaMode.isOpaque).get()
            return ImageResource(name: "\(material.name) \(suffix).png", format: .png, width: size, height: size, encodedBytes: png)
        }
    }

    // MARK: Surface

    private func mesh(in document: DocumentSnapshot, _ evaluator: SceneEvaluator) throws -> MeshHandle {
        try shape ?? SurfaceWearBaker.surface(of: objectID, in: document, evaluator: evaluator)
    }

    /// The shape at rest where it stands in the scene. An editor paints on the shape it shows instead.
    public func surface(in document: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator()) throws -> PaintSurface {
        let mesh = try mesh(in: document, evaluator)
        return try PaintSurface(mesh: stack.uvLayerID.map { try mesh.settingRenderUVLayer($0) } ?? mesh, transform: document.worldMatrix(objectID: objectID),
                                width: stack.width, height: stack.height, isTiled: stack.isTiled)
    }

    public func worldBounds(in document: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator()) throws -> (min: SIMD3<Double>, max: SIMD3<Double>) {
        let mesh = try mesh(in: document, evaluator), matrix = document.worldMatrix(objectID: objectID)
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        withExtendedLifetime(mesh) {
            for v in mesh.vertices {
                let p = matrix * SIMD4(v.position.x, v.position.y, v.position.z, 1)
                low = simd_min(low, SIMD3(p.x, p.y, p.z)); high = simd_max(high, SIMD3(p.x, p.y, p.z))
            }
        }
        guard (0..<3).allSatisfy({ low[$0].isFinite && high[$0].isFinite }) else { throw PolyCoreError.invalidOperation("This shape has no usable points.") }
        return (low, high)
    }

    // MARK: Faces

    /// The faces that faces of the edited shape became on the painted one. Sculpt levels and modifiers make faces with IDs of
    /// their own, which can equal those of other faces. Material slots go through all of them, so the chosen faces get a slot
    /// that nothing else has, and the shape is made once more.
    /// - Parameter painted: The shape that is painted on. Nil takes the one from `surface(in:)`.
    public static func faces(_ ids: Set<UInt64>, of objectID: ObjectID, on painted: MeshHandle? = nil, in document: DocumentSnapshot,
                             evaluator: SceneEvaluator = SceneEvaluator()) throws -> Set<UInt64> {
        guard let object = document.objects[objectID], var data = object.kind.meshData, let cage = document.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Select a mesh object first.")
        }
        let chosen = withExtendedLifetime(cage) { cage.faces.filter { ids.contains($0.id) } }
        guard chosen.count == ids.count else { throw PolyCoreError.invalidOperation("Some of these faces are not on ‘\(object.name)’. Name faces of the shape as it is edited, without its modifiers.") }
        if ids.isEmpty || data.modifiers.allSatisfy({ !$0.enabled }) && data.geometryGraph == nil && document.sculpts[data.meshID] == nil { return ids }
        let shape = try painted ?? SurfaceWearBaker.surface(of: objectID, in: document, evaluator: evaluator)
        func highest(_ mesh: MeshHandle) -> UInt32 { withExtendedLifetime(mesh) { mesh.faces.reduce(0) { max($0, $1.materialSlot) } } }
        let last = max(highest(cage), highest(shape))
        guard last < UInt32.max / 2 else { throw PolyCoreError.invalidOperation("‘\(object.name)’ has damaged material slots.") }
        let first = last + 1
        var tagged = cage
        for (slot, faces) in Dictionary(grouping: chosen, by: \.materialSlot) {
            tagged = try tagged.setFaceAttributes(faceIDs: faces.map(\.id), materialSlot: first + slot).get().mesh
        }
        var scene = document
        scene.meshes[data.meshID] = tagged
        if let sculpt = document.sculpts[data.meshID] { scene.sculpts[data.meshID] = try MultiresSculpt(cage: tagged, record: sculpt.record) }
        // Steps that write slots would take the mark off.
        for i in data.modifiers.indices {
            guard case .surface(.transfer(var settings)) = data.modifiers[i].kind, settings.channels.contains(.materialSlot) else { continue }
            settings.channels.remove(.materialSlot)
            data.modifiers[i].kind = .surface(.transfer(settings))
            if settings.channels.isEmpty { data.modifiers[i].enabled = false }
        }
        if var graph = data.geometryGraph {
            for i in graph.nodes.indices where graph.nodes[i].kind == .setMaterial { graph.nodes[i].muted = true }
            data.geometryGraph = graph
        }
        var copy = object
        copy.kind = .mesh(data)
        scene.objects[objectID] = copy

        // Poses move the points only. Equal IDs alone prove nothing, because some steps number their faces anew.
        func isSame(_ a: MeshHandle, _ b: MeshHandle) -> Bool {
            withExtendedLifetime((a, b)) { a.faceCount == b.faceCount && a.vertexCount == b.vertexCount && a.cornerCount == b.cornerCount
                && zip(a.faces, b.faces).allSatisfy { $0.id == $1.id && $0.cornerStart == $1.cornerStart && $0.cornerCount == $1.cornerCount }
                && zip(a.corners, b.corners).allSatisfy { $0.vertexID == $1.vertexID && $0.uv.x == $1.uv.x && $0.uv.y == $1.uv.y } }
        }
        func marked(_ mesh: MeshHandle) -> Set<UInt64> { withExtendedLifetime(mesh) { Set(mesh.faces.lazy.filter { $0.materialSlot >= first }.map(\.id)) } }
        // The canvas can show a lighter version of the shape than a file gets.
        let qualities: [EvaluationQuality] = [.full, .viewportFull, .viewport, .interactive]
        var found: Set<UInt64>?
        for quality in qualities where found == nil {
            try Task.checkCancellation()
            if let made = try? SurfaceWearBaker.surface(of: objectID, in: scene, evaluator: evaluator, quality: quality), isSame(made, shape) { found = marked(made) }
        }
        // Steps that keep slots apart, like Decimate, cut the marked shape in another way. The nearest place on it tells.
        for quality in qualities where found == nil {
            try Task.checkCancellation()
            guard let plain = try? SurfaceWearBaker.surface(of: objectID, in: document, evaluator: evaluator, quality: quality), isSame(plain, shape),
                  let made = try? SurfaceWearBaker.surface(of: objectID, in: scene, evaluator: evaluator, quality: quality) else { continue }
            found = marked(try plain.transferAttributes(from: made.makeSurfaceIndex().get(), channels: .materialSlot).get().mesh)
        }
        guard let found, !found.isEmpty else {
            throw PolyCoreError.invalidOperation("The modifiers of ‘\(object.name)’ replace the selected faces, so they cannot be found on the finished shape. Fill a UV island or a similar color instead, or apply the modifiers.")
        }
        return found
    }

    // MARK: Command

    /// One undo step that takes the document to these layers, with all setup in it.
    public func command(_ label: String, to stack: PaintStack, compositor: PaintCompositor, isCancelled: @Sendable () -> Bool = { false }) throws -> DocumentCommand {
        var change = try compositor.change(label, materialID: materialID, name: name, from: before, to: stack, images: images, isCancelled: isCancelled)
        change.images += baked
        change.objectID = objectID
        change.newMaterial = newMaterial.map { ($0, slot) }
        guard let unwrapping else { return .setPaintLayers(change) }
        return .batch(commands: [unwrapping, .setPaintLayers(change)], label: label)
    }
}
