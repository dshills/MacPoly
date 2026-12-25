import Foundation
import PolyCore
import PolyGeometry
import simd

/// A place on a surface whose light is wanted, in world space.
public struct LightBakePoint: Sendable {
    public var position: SIMD3<Float>
    /// The smooth normal, and that of the flat face.
    public var normal, face: SIMD3<Float>
    /// Meters between two image points.
    public var spacing: Float
    /// The object it lies on. Some lamps leave objects out.
    public var object: ObjectID?

    public init(position: SIMD3<Float>, normal: SIMD3<Float>, face: SIMD3<Float>, spacing: Float, object: ObjectID? = nil) {
        self.object = object
        self.position = position
        self.normal = normal
        self.face = face
        self.spacing = spacing
    }
}

/// Gives objects a second UV map without overlaps and draws the light that falls on them into one image.
public enum LightBaker {
    /// Light for every point, as what a white surface there would send back. The fourth value is zero for a point inside another object.
    public typealias Trace = (_ points: [LightBakePoint], _ progress: (Double) -> Void) throws -> [SIMD4<Float>]

    public static func bake(_ ids: [ObjectID], settings: LightBakeSettings, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(),
                            progress: @escaping (Double) -> Void = { _ in }, trace: Trace) throws -> LightBakeResult {
        try settings.validate()
        var notes = [String]()
        let parts = try parts(ids, in: snapshot)
        let set = TextureSetSettings(name: settings.name, size: settings.size, padding: settings.padding, sharesPlaces: false)
        let pieces = try TextureSetLayout.pieces(parts, settings: set, in: snapshot, notes: &notes)
        // The present maps stay as they are, so what was unwrapped here matters to nobody.
        notes = []
        let layout = try TextureSetLayout.arrange(parts, pieces, settings: set, shares: false)
        progress(0.1)

        var working = snapshot
        for part in layout.parts {
            working.meshes[part.meshID] = part.drawn
            for id in part.ids {
                guard var data = working.objects[id]?.kind.meshData else { continue }
                data.meshID = part.meshID
                working.objects[id]?.kind = .mesh(data)
            }
        }
        var sheet = Sheet(size: settings.size)
        for (number, part) in layout.parts.enumerated() {
            try Task.checkCancellation()
            guard let id = part.ids.first else { continue }
            let mesh = try SurfaceWearBaker.surface(of: id, in: working, evaluator: evaluator)
            guard mesh.uvLayers.contains(where: { $0.id == part.newLayer }) else {
                throw PolyCoreError.invalidOperation("The modifiers of ‘\(part.name)’ do not keep UV maps. Apply them first.")
            }
            try sheet.add(SurfaceShape(mesh), layer: part.newLayer, world: snapshot.worldMatrix(objectID: id), number: number, object: id, name: part.name,
                          modified: snapshot.objects[id]?.kind.meshData?.modifiers.contains(where: \.enabled) == true)
        }
        progress(0.15)

        var light = try trace(sheet.points) { progress(0.15 + 0.75 * $0) }
        guard light.count == sheet.points.count else { throw PolyCoreError.invalidOperation("The light could not be traced.") }
        var rim = [Int: SIMD3<Float>]()
        if settings.smooths {
            light = sheet.smoothed(light)
            (light, rim) = sheet.joined(light)
        }
        try Task.checkCancellation()
        let rows = max(1, Int((Double(settings.size) * layout.height).rounded()))
        let (image, strength) = try sheet.image(light, rim: rim, name: settings.name, rows: rows, padding: settings.padding)
        progress(0.95)

        let made = try commands(layout.parts, image: image, strength: strength, in: snapshot)
        let after = try DocumentReducer.apply(command: .batch(commands: made.commands, label: "Bake Light"), to: snapshot, selection: SelectionState()).get().snapshot
        let command = DocumentCommand.batch(commands: made.commands + record(layout.parts, made.materials, settings: settings, in: after, evaluator: evaluator), label: "Bake Light")
        if made.copied { notes.append("Objects with the same mesh got meshes of their own, because the light differs from place to place.") }
        if light.allSatisfy({ $0.x + $0.y + $0.z <= 0 }) { notes.append("No light reaches these objects. Add a lamp, or raise the light of the sky.") }
        progress(1)
        return LightBakeResult(command: command, imageID: image.id, objectIDs: parts.flatMap(\.ids), materialIDs: made.materials, width: settings.size, height: rows,
                               coverage: Double(sheet.points.count) / Double(settings.size * rows), pointsPerMeter: layout.density, notes: notes)
    }

    /// Lets the lit materials remember what they were lit for.
    private static func record(_ parts: [TextureSetPart], _ materials: [MaterialID], settings: LightBakeSettings, in after: DocumentSnapshot,
                               evaluator: SceneEvaluator) -> [DocumentCommand] {
        var marks = BakeMarks(after, evaluator: evaluator)
        let made = parts.flatMap { part in part.ids.compactMap { marks.light($0, layer: part.newLayer) } }.map { BakeRecord.Part(low: $0) }
        guard made.count == parts.reduce(0, { $0 + $1.ids.count }) else { return [] }
        let record = BakeRecord(parts: made, lamps: after.lampMark, recipe: .light(settings))
        return materials.compactMap { id in
            guard var material = after.materials[id] else { return nil }
            material.bakedLight?.record = record
            return .updateMaterial(material: material)
        }
    }

    /// Takes the light off again, from images with their UV map and from points.
    public static func removal(_ ids: [ObjectID], in snapshot: DocumentSnapshot) throws -> DocumentCommand {
        var commands = [DocumentCommand](), meshes = Set<MeshID>(), layers = [MeshID: Set<UInt32>]()
        let used = Set(ids.flatMap { snapshot.objects[$0]?.kind.meshData?.materialSlots.compactMap { $0 } ?? [] })
        for id in used.sorted() {
            guard var material = snapshot.materials[id], let light = material.bakedLight else { continue }
            for object in snapshot.objectsUsingMaterial(id) {
                guard let mesh = snapshot.objects[object]?.kind.meshData?.meshID else { continue }
                meshes.insert(mesh)
                if let layer = light.texture.uvLayerID { layers[mesh, default: []].insert(layer) }
            }
            material.bakedLight = nil
            commands.append(.updateMaterial(material: material))
        }
        let pointed = Set(ids.compactMap { snapshot.objects[$0]?.kind.meshData?.meshID }.filter { snapshot.meshes[$0]?.hasPointLight == true })
        guard !commands.isEmpty || !pointed.isEmpty else { throw PolyCoreError.invalidOperation("These objects have no baked light.") }
        meshes.formUnion(pointed)
        for id in meshes.sorted() {
            guard var mesh = snapshot.meshes[id] else { continue }
            let before = mesh.uvLayers.count
            for layer in layers[id] ?? [] where mesh.renderUVLayerID != layer && mesh.uvLayers.contains(where: { $0.id == layer }) {
                mesh = try mesh.removingLayer(layer)
            }
            if pointed.contains(id) { mesh = try mesh.settingPointLight(nil) }
            if mesh.uvLayers.count != before || pointed.contains(id) { commands.append(.replaceMesh(meshID: id, newMesh: mesh, label: "Remove Baked Light")) }
        }
        return .batch(commands: commands, label: "Remove Baked Light")
    }

    // MARK: - Parts

    /// Every object is a part of its own, because light differs from place to place.
    /// Every object that cannot hold baked light, and why, all at once.
    public static func misfits(_ ids: [ObjectID], in snapshot: DocumentSnapshot) -> [TextureSetMisfit] {
        ids.compactMap { id in
            guard let object = snapshot.objects[id] else { return nil }
            guard let data = object.kind.meshData else { return TextureSetMisfit(id: id, name: object.name, reason: "not a mesh") }
            let reason = TextureSetMaker.obstacle(object, data, faces: (snapshot.meshes[data.meshID]?.faceCount ?? 0) > 0, moves: true, in: snapshot)
                ?? data.modifiers.first { $0.enabled && repeats($0.kind) }.map { "apply ‘\($0.name)’ first" }
            return reason.map { TextureSetMisfit(id: id, name: object.name, reason: $0) }
        }
    }

    /// These show one part of a UV map in several places, where the light is not the same.
    private static func repeats(_ kind: ModifierKind) -> Bool {
        switch kind {
        case .array, .mirror, .solidify: true
        default: false
        }
    }

    private static func parts(_ ids: [ObjectID], in snapshot: DocumentSnapshot) throws -> [TextureSetPart] {
        var seen = Set<ObjectID>(), taken = Set<MeshID>(), parts = [TextureSetPart]()
        let ids = ids.filter { seen.insert($0).inserted }
        guard !ids.isEmpty, ids.count <= TextureSetSettings.maximumObjects else {
            throw PolyCoreError.invalidOperation("Choose 1 to \(TextureSetSettings.maximumObjects) mesh objects.")
        }
        for id in ids where snapshot.objects[id] == nil { throw PolyCoreError.objectNotFound(id) }
        let misfits = misfits(ids, in: snapshot)
        guard misfits.isEmpty else {
            let names = misfits.prefix(12).map { "‘\($0.name)’ (\($0.reason))" }.joined(separator: ", "), more = misfits.count > 12 ? " and \(misfits.count - 12) more" : ""
            throw PolyCoreError.invalidOperation("\(names)\(more) cannot hold baked light. Leave \(misfits.count == 1 ? "it" : "them") out, or change \(misfits.count == 1 ? "it" : "them") first.")
        }
        for id in ids {
            guard let object = snapshot.objects[id], let data = object.kind.meshData, var mesh = snapshot.meshes[data.meshID] else { throw PolyCoreError.objectNotFound(id) }
            let slots = withExtendedLifetime(mesh) { Set(mesh.faces.map { Int($0.materialSlot) }).sorted() }
            var materials = [Int: MaterialResource]()
            for slot in slots {
                if let key = data.materialSlots.indices.contains(slot) ? data.materialSlots[slot] : nil { materials[slot] = snapshot.materials[key] }
            }
            // A new bake takes the place of the earlier one.
            for layer in Set(materials.values.compactMap { $0.bakedLight?.texture.uvLayerID })
            where layer != mesh.renderUVLayerID && mesh.uvLayers.contains(where: { $0.id == layer }) {
                mesh = try mesh.removingLayer(layer)
            }
            if mesh.hasPointLight { mesh = try mesh.settingPointLight(nil) }
            let copy = !taken.insert(data.meshID).inserted || snapshot.objectsUsingMesh(data.meshID).contains { !seen.contains($0) }
            let base = copy ? mesh.clone(withNewID: MeshID()) : mesh
            parts.append(TextureSetPart(ids: [id], name: object.name, meshID: base.meshID, base: base, isCopy: copy, slots: slots, materials: materials,
                                        layer: mesh.renderUVLayerID, world: snapshot.worldMatrix(objectID: id), drawn: base, placed: base,
                                        newLayer: mesh.renderUVLayerID))
        }
        // By size alone, a vase beside a wall would get a few points only. Small objects are seen from nearby, so they get up to four times as many along each side.
        let sizes = parts.map { part in
            withExtendedLifetime(part.base) {
                var low = SIMD3<Double>(repeating: .infinity), high = -low
                for v in part.base.vertices {
                    let p = part.world * SIMD4(v.position.x, v.position.y, v.position.z, 1), q = SIMD3(p.x, p.y, p.z)
                    (low, high) = (simd_min(low, q), simd_max(high, q))
                }
                return simd_length(high - low)
            }
        }
        let largest = sizes.max() ?? 0
        for i in parts.indices where sizes[i] > 0 && largest.isFinite { parts[i].share = min(4, (largest / sizes[i]).squareRoot()) }
        return parts
    }

    private static func commands(_ parts: [TextureSetPart], image: ImageResource, strength: Double,
                                 in snapshot: DocumentSnapshot) throws -> (commands: [DocumentCommand], materials: [MaterialID], copied: Bool) {
        struct Key: Hashable { let material: MaterialID?, layer: UInt32 }
        let chosen = Set(parts.flatMap(\.ids))
        var made = [Key: MaterialID](), order = [MaterialID](), kept = Set<MaterialID>()
        var plain = [DocumentCommand](), lit = [DocumentCommand](), copies = [DocumentCommand](), replace = [DocumentCommand](), assign = [DocumentCommand]()
        for part in parts {
            guard let id = part.ids.first else { continue }
            // Colors keep the map they had.
            let mesh = try part.placed.activatingUVLayer(part.layer).settingRenderUVLayer(part.layer)
            if part.isCopy { copies.append(.makeMeshUnique(objectID: id, newMeshID: part.meshID)) }
            replace.append(.replaceMesh(meshID: part.meshID, newMesh: mesh, label: "Bake Light"))
            for slot in part.slots {
                let key = Key(material: part.look(slot), layer: part.newLayer)
                if made[key] == nil {
                    var material = part.materials[slot] ?? MaterialResource(name: "Surface")
                    // Objects that are not part of this bake keep their look.
                    let own = key.material.map { Set(snapshot.objectsUsingMaterial($0)).isSubset(of: chosen) && kept.insert($0).inserted } ?? false
                    if !own { material = material.copied(id: MaterialID(), name: material.name + " Lit") }
                    material.bakedLight = nil
                    plain.append(own ? .updateMaterial(material: material) : .createMaterial(material: material))
                    material.bakedLight = BakedLight(texture: TextureBinding(imageID: image.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: part.newLayer),
                                                     strength: strength)
                    lit.append(.updateMaterial(material: material))
                    made[key] = material.id
                    order.append(material.id)
                }
                if let new = made[key], new != key.material { assign.append(.assignMaterial(objectID: id, slotIndex: slot, materialID: new)) }
            }
        }
        // No material may name a map that a mesh does not have. So light leaves first, and comes back when the new maps are there.
        return ([.addImage(image: image)] + plain + copies + assign + replace + lit, order, !copies.isEmpty)
    }
}

// MARK: - Image points

/// The covered points of the square image, row by row for each object.
private struct Sheet {
    let size: Int
    private(set) var points = [LightBakePoint]()
    private var pixels = [Int32]()
    /// One more than the number of the point at a pixel. Zero is free.
    private var index: [Int32]
    private var owners = [UInt16]()

    init(size: Int) {
        self.size = size
        index = [Int32](repeating: 0, count: size * size)
    }

    mutating func add(_ shape: SurfaceShape, layer: UInt32, world: simd_double4x4, number: Int, object: ObjectID, name: String, modified: Bool) throws {
        let areas = try shape.areas(slot: nil, layer: layer, world: world)
        guard areas.map > 0 else { throw PolyCoreError.invalidOperation("‘\(name)’ has no surface to light.") }
        let spacing = Float((areas.surface / areas.map).squareRoot() / Double(size))
        let m = simd_double3x3(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z), SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                               SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
        guard abs(simd_determinant(m)) > 1e-18 else { throw PolyCoreError.invalidOperation("‘\(name)’ is scaled to nothing.") }
        let turn = m.inverse.transpose, sampler = try SurfaceWearSampler(mesh: shape.mesh.settingRenderUVLayer(layer))
        let band = max(8, 65_536 / size), first = points.count
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * band)
        defer { texels.deallocate() }
        var folded = 0
        for start in stride(from: 0, to: size, by: band) {
            try Task.checkCancellation()
            let rows = start..<min(size, start + band), read = try sampler.read(slot: nil, size: size, rows: rows, masks: false, into: texels)
            folded += read.overlapping
            guard read.covered > 0 else { continue }
            for i in 0..<(size * rows.count) where texels[i].corner.0 != .max {
                let texel = texels[i], pixel = start * size + i, p = SurfacePoint(texel)
                guard index[pixel] == 0 else { folded += 1; continue }
                let a = SIMD3<Double>(shape.positions[Int(texel.corner.0)]), b = SIMD3<Double>(shape.positions[Int(texel.corner.1)])
                let c = SIMD3<Double>(shape.positions[Int(texel.corner.2)]), local = p.mix(shape.positions), place = world * SIMD4(SIMD3<Double>(local), 1)
                let normal = surfaceUnit(turn * shape.normal(p), or: SIMD3(0, 1, 0))
                var face = surfaceUnit(turn * simd_cross(b - a, c - a), or: normal)
                if simd_dot(face, normal) < 0 { face = -face }
                points.append(LightBakePoint(position: SIMD3<Float>(SIMD3(place.x, place.y, place.z)), normal: SIMD3<Float>(normal), face: SIMD3<Float>(face), spacing: spacing, object: object))
                pixels.append(Int32(pixel))
                owners.append(UInt16(number))
                index[pixel] = Int32(points.count)
            }
        }
        // Without modifiers the packing has already seen to it. Few points say little, because one of them can touch several faces.
        guard !modified || folded * 50 <= points.count - first + 500 else {
            throw PolyCoreError.invalidOperation("The modifiers of ‘\(name)’ repeat its surface, so its parts would have to share one light. Apply them first.")
        }
    }

    /// Averages neighbors on the same smooth surface. A step in brightness, such as the edge of a shadow, stays.
    func smoothed(_ light: [SIMD4<Float>]) -> [SIMD4<Float>] {
        var light = light
        let points = points, index = index, pixels = pixels, owners = owners, size = size
        for (step, tolerance) in [(1, Float(0.5)), (2, 0.25)] {
            let source = light
            light.withUnsafeMutableBufferPointer { out in
                nonisolated(unsafe) let out = out
                let chunk = 4096
                DispatchQueue.concurrentPerform(iterations: (source.count + chunk - 1) / chunk) { part in
                    for i in (part * chunk)..<min(source.count, (part + 1) * chunk) where source[i].w > 0 {
                        let center = source[i], p = points[i], x = Int(pixels[i]) % size, y = Int(pixels[i]) / size
                        let bright = center.x + center.y + center.z
                        var sum = center, total: Float = 1
                        for dy in -2...2 { for dx in -2...2 where dx != 0 || dy != 0 {
                            let u = x + dx * step, v = y + dy * step
                            guard u >= 0, v >= 0, u < size, v < size else { continue }
                            let j = Int(index[v * size + u]) - 1
                            guard j >= 0, owners[j] == owners[i], source[j].w > 0 else { continue }
                            let q = points[j], along = simd_dot(p.normal, q.normal), offset = q.position - p.position
                            // Pieces that only lie side by side in the image are far apart on the surface.
                            guard along > 0.9, simd_length(offset) < p.spacing * Float(step) * 6, abs(simd_dot(offset, p.normal)) < p.spacing * Float(step) else { continue }
                            let other = source[j].x + source[j].y + source[j].z
                            let apart = abs(other - bright) / (tolerance * max(1e-4, max(other, bright)))
                            let weight = exp(-Float(dx * dx + dy * dy) / 4 - apart * apart)
                            sum += source[j] * weight
                            total += weight
                        } }
                        out[i] = SIMD4(sum.x / total, sum.y / total, sum.z / total, 1)
                    }
                }
            }
        }
        return light
    }

    /// Where a piece of the map ends, the surface goes on in another one. Points along such borders, and the free pixels right beside them,
    /// take the light around their place in space, so that both sides show the same.
    func joined(_ light: [SIMD4<Float>]) -> (light: [SIMD4<Float>], rim: [Int: SIMD3<Float>]) {
        struct Cell: Hashable { let owner: UInt16, x: Int32, y: Int32, z: Int32 }
        func cell(_ p: SIMD3<Float>, _ owner: UInt16, _ width: Float) -> Cell {
            let q = simd_clamp(p / width, SIMD3(repeating: -1e9), SIMD3(repeating: 1e9)).rounded(.down)
            return Cell(owner: owner, x: Int32(q.x), y: Int32(q.y), z: Int32(q.z))
        }
        func point(_ x: Int, _ y: Int) -> Int { x < 0 || y < 0 || x >= size || y >= size ? -1 : Int(index[y * size + x]) - 1 }
        // Only what lies within three pixels of a border matters.
        var cells = [Cell: [Int32]](), border = [Int](), free = Set<Int>()
        for i in points.indices {
            let x = Int(pixels[i]) % size, y = Int(pixels[i]) / size
            var reach = 4
            for dy in -3...3 { for dx in -3...3 where max(abs(dx), abs(dy)) < reach {
                let j = point(x + dx, y + dy)
                guard j < 0 || owners[j] != owners[i] else { continue }
                reach = max(abs(dx), abs(dy))
            } }
            if reach == 1 {
                border.append(i)
                for dy in -1...1 { for dx in -1...1 where x + dx >= 0 && y + dy >= 0 && x + dx < size && y + dy < size && point(x + dx, y + dy) < 0 {
                    free.insert((y + dy) * size + x + dx)
                } }
            }
            if reach < 4, light[i].w > 0 { cells[cell(points[i].position, owners[i], points[i].spacing * 2), default: []].append(Int32(i)) }
        }
        func around(_ place: SIMD3<Float>, _ normal: SIMD3<Float>, _ spacing: Float, _ owner: UInt16) -> SIMD3<Float>? {
            let home = cell(place, owner, spacing * 2)
            var sum = SIMD3<Float>.zero, total: Float = 0
            for z in -1...1 { for y in -1...1 { for x in -1...1 {
                for number in cells[Cell(owner: owner, x: home.x + Int32(x), y: home.y + Int32(y), z: home.z + Int32(z))] ?? [] {
                    let q = points[Int(number)], offset = q.position - place, apart = simd_length_squared(offset) / (spacing * spacing)
                    guard apart < 4, simd_dot(q.normal, normal) > 0.9, abs(simd_dot(offset, normal)) < spacing else { continue }
                    // Fades to nothing at the end of its reach, so that no point comes in with a jump.
                    let weight = (1 - apart / 4) * (1 - apart / 4), value = light[Int(number)]
                    sum += SIMD3(value.x, value.y, value.z) * weight
                    total += weight
                }
            } } }
            return total > 1e-4 ? sum / total : nil
        }
        var result = light, rim = [Int: SIMD3<Float>]()
        for i in border where light[i].w > 0 {
            if let value = around(points[i].position, points[i].normal, points[i].spacing, owners[i]) { result[i] = SIMD4(value, 1) }
        }
        for pixel in free {
            let x = pixel % size, y = pixel / size
            var place = SIMD3<Float>.zero, normal = SIMD3<Float>.zero, spacing: Float = 0, owner: UInt16?, count: Float = 0
            for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                // Two points in a row tell where the surface would be one step further.
                let near = point(x + dx, y + dy), far = point(x + dx * 2, y + dy * 2)
                guard near >= 0, far >= 0, owners[near] == owners[far], owner == nil || owner == owners[near] else { continue }
                let step = points[near].position - points[far].position
                guard simd_length(step) < points[near].spacing * 4 else { continue }
                place += points[near].position + step
                normal += points[near].normal
                (spacing, owner, count) = (points[near].spacing, owners[near], count + 1)
            } }
            guard let owner, count > 0, simd_length(normal) > 1e-6 else { continue }
            if let value = around(place / count, simd_normalize(normal), spacing, owner) { rim[pixel] = value }
        }
        return (result, rim)
    }

    func image(_ light: [SIMD4<Float>], rim: [Int: SIMD3<Float>], name: String, rows: Int, padding: Int) throws -> (ImageResource, Double) {
        // A few bright points must not take the shades away from everything else.
        let peaks = light.filter { $0.w > 0 }.map { max($0.x, $0.y, $0.z) }.sorted()
        let peak = peaks.isEmpty ? 1 : peaks[min(peaks.count - 1, Int(Double(peaks.count) * 0.9995))]
        let strength = min(max(Double(peak), 0.01), 1000), scale = 1 / Float(strength)
        var bytes = [UInt8](repeating: 0, count: size * size * 4), covered = [UInt8](repeating: 0, count: size * size), sum = SIMD3<Double>.zero, count = 0.0
        func write(_ pixel: Int, _ c: SIMD3<Float>) {
            bytes[pixel * 4] = ColorService.linearToSRGB8(min(1, c.x))
            bytes[pixel * 4 + 1] = ColorService.linearToSRGB8(min(1, c.y))
            bytes[pixel * 4 + 2] = ColorService.linearToSRGB8(min(1, c.z))
            bytes[pixel * 4 + 3] = 255
        }
        for (i, value) in light.enumerated() where value.w > 0 {
            let c = SIMD3(value.x, value.y, value.z) * scale
            write(Int(pixels[i]), c)
            covered[Int(pixels[i])] = 1
            sum += SIMD3<Double>(c)
            count += 1
        }
        for (pixel, value) in rim where covered[pixel] == 0 {
            write(pixel, value * scale)
            covered[pixel] = 1
        }
        // Small versions of an image average all of it, so the empty part takes the mean.
        let mean = SIMD3<Float>(sum / max(1, count))
        for i in covered.indices where covered[i] == 0 { write(i, mean) }
        // Points inside another object take the light beside them, which keeps dark rims away from where two objects meet.
        SurfaceWearSampler.dilate(&bytes, covered: covered, size: size, steps: max(padding, 16))
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes.prefix(size * rows * 4)), width: size, height: rows, isSRGB: true, preserveAlpha: false).get()
        return (ImageResource(name: "\(name).png", format: .png, width: size, height: rows, encodedBytes: png), strength)
    }
}
