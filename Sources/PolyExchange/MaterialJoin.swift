import Foundation
import PolyCore
import PolyEvaluation
import simd

/// How many materials a file has, and how many it could have when plain colors share one.
public struct MaterialJoinReport: Sendable, Hashable, Codable {
    /// Whether the file is written that way.
    public var isJoined: Bool
    public var materials: Int
    public var joinedMaterials: Int
    /// A game draws each object once for every material on it.
    public var draws: Int
    public var joinedDraws: Int
    /// What keeps a material of its own, and why.
    public var kept: [String]

    public var saves: Bool { joinedMaterials < materials || joinedDraws < draws }

    public var sentence: String {
        guard saves else { return isJoined ? "There are no plain colors to join here." : "" }
        let one = joinedMaterials == 1 ? "1" : "\(joinedMaterials)"
        let counts = "\(materials) material\(materials == 1 ? "" : "s") \(isJoined ? "became" : "could become") \(one)"
        return counts + (joinedDraws < draws ? ", and \(draws) draw calls \(isJoined ? "became" : "could become") \(joinedDraws)." : ".")
    }
}

/// Puts the plain colors of a file into one small picture, so that they can share one material. Only the copy that is written changes.
/// It works on the finished shapes, after modifiers, geometry nodes and detail levels. Points, bones, weights and face shapes stay the same.
struct MaterialJoin {
    /// One new material with its picture.
    struct Sheet {
        var material: MaterialResource
        var images: [ImageResource]
    }

    private(set) var packet: RenderPacket
    private(set) var sheets = [Sheet]()
    private(set) var report: MaterialJoinReport
    /// Tinted colors that found nothing to join.
    private var tinted = [MaterialResource]()

    /// Materials that look the same apart from their color can share one.
    private struct Kind: Hashable {
        var bothSides: Bool, ior: Double
        /// Set when the file has no picture for roughness and metal.
        var roughness: UInt8?, metallic: UInt8?
    }

    private struct Place {
        var sheet: Int, swatch: Int
    }

    private struct Use: Hashable {
        var mesh: String, slots: [MaterialID?]
    }

    /// One material of the file. Placed copies in another tint have a material of their own.
    private struct Entry: Hashable {
        var material: MaterialID?, sheet: Int?, tint = SIMD4<Float>.one
    }

    /// Something that is drawn, how often, and the tints its copies still have.
    private struct Host {
        var instance: RenderInstance, times = 1, tints: Set<SIMD4<Float>> = [.one]
    }

    /// - Parameters:
    ///   - ids: Objects that are drawn. Collision shapes are not among them.
    ///   - surfacePicture: Whether the file can carry roughness and metal in a picture.
    ///   - applies: False only counts what could be saved.
    init(_ packet: RenderPacket, ids: Set<ObjectID>, in snapshot: DocumentSnapshot, surfacePicture: Bool, applies: Bool) throws {
        self.packet = packet
        let animated = Self.animated(snapshot)
        // Copies in different tints become groups with a color of their own. FBX leaves tints out.
        var known = snapshot.materials, batches = packet.instanceBatches
        if surfacePicture { batches = batches.flatMap { ids.contains($0.prototype.objectID) ? Self.untinted($0, packet, &known, animated) : [$0] } }
        let hosts = packet.instances.filter { ids.contains($0.objectID) }.map { Host(instance: $0) }
            + batches.filter { ids.contains($0.prototype.objectID) && !$0.placements.isEmpty }.map {
                Host(instance: $0.prototype, times: $0.placements.count, tints: surfacePicture ? Set($0.placements.map(\.color)) : [.one])
            }

        // What is used, in the order of the scene, so that the same scene always gives the same file.
        var used = [Use: [Int]](), painted = [String: Set<Int>](), order = [MaterialID](), reasons = [MaterialID: String](), kinds = [MaterialID: Kind]()
        for host in hosts.map(\.instance) {
            let use = Use(mesh: host.contentKey, slots: host.materialSlots)
            guard used[use] == nil, let mesh = packet.meshes[host.contentKey], mesh.displayMesh.indexCount > 0 else { continue }
            let slots = PlacementExport.slots(mesh)
            used[use] = slots
            if painted[host.contentKey] == nil { painted[host.contentKey] = Self.painted(mesh.meshHandle) }
            for slot in slots {
                guard let id = PlacementExport.material(host, slot: slot), let material = known[id] else { continue }
                if !order.contains(id) { order.append(id) }
                if let reason = animated.contains(id) ? "changes over time" : Self.obstacle(material) { reasons[id] = reason; continue }
                if painted[host.contentKey]?.contains(slot) == true { reasons[id] = reasons[id] ?? "is on a painted shape"; continue }
                guard kinds[id] == nil else { continue }
                let swatch = PaletteSheet.Swatch(material)
                kinds[id] = Kind(bothSides: material.doubleSided, ior: material.ior,
                                 roughness: surfacePicture ? nil : swatch.roughness, metallic: surfacePicture ? nil : swatch.metallic)
            }
        }

        // A color alone gains nothing from a picture.
        let groups = Dictionary(grouping: order.filter { kinds[$0] != nil }) { kinds[$0]! }
        var places = [MaterialID: Place](), swatches = [[PaletteSheet.Swatch]](), looks = [Kind]()
        for id in order {
            guard let kind = kinds[id], let group = groups[kind], let material = known[id] else { continue }
            guard group.count > 1 else {
                if kinds.count > 1 { reasons[id] = reasons[id] ?? (surfacePicture ? "shows its back sides or bends light in its own way" : "has roughness, metal or back sides of its own") }
                continue
            }
            let swatch = PaletteSheet.Swatch(material)
            if let sheet = swatches.indices.first(where: { looks[$0] == kind && swatches[$0].contains(swatch) }), let index = swatches[sheet].firstIndex(of: swatch) {
                places[id] = Place(sheet: sheet, swatch: index)
            } else if let sheet = swatches.indices.first(where: { looks[$0] == kind && swatches[$0].count < PaletteSheet.capacity }) {
                places[id] = Place(sheet: sheet, swatch: swatches[sheet].count)
                swatches[sheet].append(swatch)
            } else {
                places[id] = Place(sheet: swatches.count, swatch: 0)
                swatches.append([swatch])
                looks.append(kind)
            }
        }

        // Count before anything is made.
        func place(_ use: Use, _ slot: Int) -> Place? {
            guard use.slots.indices.contains(slot), let id = use.slots[slot], painted[use.mesh]?.contains(slot) != true else { return nil }
            return places[id]
        }
        var before = Set<Entry>(), after = Set<Entry>(), draws = 0, joinedDraws = 0
        for host in hosts {
            let use = Use(mesh: host.instance.contentKey, slots: host.instance.materialSlots)
            guard let slots = used[use] else { continue }
            var own = 0, sheets = Set<Int>()
            for slot in slots {
                let id = PlacementExport.material(host.instance, slot: slot), place = place(use, slot)
                if let place { sheets.insert(place.sheet) } else { own += 1 }
                for tint in host.tints where id != nil || tint != .one {
                    before.insert(Entry(material: id, tint: tint))
                    after.insert(place.map { Entry(sheet: $0.sheet, tint: tint) } ?? Entry(material: id, tint: tint))
                }
            }
            draws += slots.count * host.times
            joinedDraws += (own + sheets.count) * host.times
        }
        var kept = [String]()
        for id in order { if let reason = reasons[id], let name = known[id]?.name, !kept.contains("‘\(name)’ \(reason).") { kept.append("‘\(name)’ \(reason).") } }
        report = MaterialJoinReport(isJoined: applies, materials: before.count, joinedMaterials: after.count, draws: draws, joinedDraws: joinedDraws,
                                    kept: kept)
        guard applies, !places.isEmpty else { return }

        for (number, list) in swatches.enumerated() { sheets.append(try Self.sheet(list, looks[number], number: number, surfacePicture: surfacePicture)) }
        var meshes = packet.meshes, changed = [Use: (key: String, slots: [MaterialID?])]()
        for (use, slots) in used {
            try Task.checkCancellation()
            guard let original = packet.meshes[use.mesh] else { continue }
            var moves = [Int: (slot: Int, uv: SIMD2<Float>)](), first = [Int: Int](), result = [MaterialID?](repeating: nil, count: use.slots.count)
            for slot in slots.sorted() {
                guard let place = place(use, slot) else {
                    if use.slots.indices.contains(slot) { result[slot] = use.slots[slot] }
                    continue
                }
                let target = first[place.sheet] ?? slot
                first[place.sheet] = target
                result[target] = sheets[place.sheet].material.id
                moves[slot] = (target, PaletteSheet.uv(place.swatch, side: PaletteSheet.side(for: swatches[place.sheet].count)))
            }
            guard !moves.isEmpty else { changed[use] = (use.mesh, result); continue }
            let key = use.mesh + "|joined:" + moves.sorted { $0.key < $1.key }.map { "\($0.key)>\($0.value.slot)@\($0.value.uv.x),\($0.value.uv.y)" }.joined(separator: ";")
            if meshes[key] == nil { meshes[key] = try Self.moving(moves, of: original, key: key) }
            changed[use] = (key, result)
        }
        tinted = Set(changed.values.flatMap(\.slots).compactMap { $0 }).filter { snapshot.materials[$0] == nil }.compactMap { known[$0] }
        func replaced(_ instance: RenderInstance) -> RenderInstance {
            guard ids.contains(instance.objectID), let new = changed[Use(mesh: instance.contentKey, slots: instance.materialSlots)] else { return instance }
            return instance.showing(new.key, materialSlots: new.slots)
        }
        self.packet = packet.replacing(meshes: meshes, instances: packet.instances.map(replaced), batches: batches.map {
            RenderInstanceBatch(prototype: replaced($0.prototype), placements: $0.placements, generation: $0.generation)
        })
    }

    /// The new materials and pictures join the copy that is written.
    func add(to snapshot: inout DocumentSnapshot) {
        for material in tinted { snapshot.materials[material.id] = material }
        for sheet in sheets {
            snapshot.materials[sheet.material.id] = sheet.material
            for image in sheet.images { snapshot.images[image.id] = image }
        }
    }

    // MARK: - Parts

    private static func animated(_ snapshot: DocumentSnapshot) -> Set<MaterialID> {
        guard let motion = snapshot.propertyAnimation else { return [] }
        let owners = Set(motion.curves.map(\.target.owner) + motion.drivers.map(\.target.owner))
        return Set(snapshot.materials.keys.filter { owners.contains($0.rawValue) })
    }

    /// One group for every tint, with the tint in the color of its materials. Copies of large shapes in many tints stay as they are, because every group carries its own points.
    private static func untinted(_ batch: RenderInstanceBatch, _ packet: RenderPacket, _ known: inout [MaterialID: MaterialResource], _ animated: Set<MaterialID>) -> [RenderInstanceBatch] {
        let host = batch.prototype, groups = Dictionary(grouping: batch.placements, by: \.color)
        guard groups.keys.contains(where: { $0 != .one }), groups.keys.allSatisfy({ $0.w == 1 && $0.min() >= 0 && $0.max() <= 1 }), groups.count <= 1024,
              let mesh = packet.meshes[host.contentKey], mesh.displayMesh.vertexCount * groups.count <= 1_000_000, painted(mesh.meshHandle).isEmpty else { return [batch] }
        let slots = PlacementExport.slots(mesh)
        for slot in slots {
            guard let id = PlacementExport.material(host, slot: slot), let material = known[id], !animated.contains(id), obstacle(material) == nil else { return [batch] }
        }
        // In the order of the scene.
        var seen = Set<SIMD4<Float>>()
        return batch.placements.map(\.color).filter { seen.insert($0).inserted }.map { tint in
            var list = host.materialSlots
            if tint != .one {
                for slot in Set(slots) {
                    guard let id = list[slot], var material = known[id] else { continue }
                    let name = material.name, color = material.baseColorFactor * SIMD4<Double>(tint)
                    material = material.recolored(color, id: tintID(id, tint), name: name)
                    known[material.id] = material
                    list[slot] = material.id
                }
            }
            return RenderInstanceBatch(prototype: host.showing(host.contentKey, materialSlots: list),
                                       placements: groups[tint, default: []].map { RenderPlacement(localMatrix: $0.localMatrix, stableID: $0.stableID) }, generation: batch.generation)
        }
    }

    /// The same material in the same tint is one material, wherever it is used.
    private static func tintID(_ id: MaterialID, _ tint: SIMD4<Float>) -> MaterialID {
        var bytes = withUnsafeBytes(of: id.rawValue.uuid) { Array($0) }
        for (i, channel) in [tint.x, tint.y, tint.z].enumerated() {
            for j in 0..<4 { bytes[i * 4 + j] ^= UInt8(truncatingIfNeeded: channel.bitPattern >> (8 * j)) }
        }
        bytes[15] ^= 0xA5
        return MaterialID(rawValue: NSUUID(uuidBytes: bytes) as UUID)
    }

    private static func obstacle(_ material: MaterialResource) -> String? {
        if let reason = material.reasonNotPlain { return reason }
        let c = material.baseColorFactor, values = [c.x, c.y, c.z, material.roughnessFactor, material.metallicFactor]
        return values.allSatisfy { (0...1).contains($0) } ? nil : "has a value outside 0 to 1"
    }

    /// Slots with a face whose painted color is not plain white.
    private static func painted(_ mesh: MeshHandle) -> Set<Int> {
        let layers = mesh.colorLayers.compactMap { mesh.cornerColors(layerID: $0.id) }
        guard !layers.isEmpty else { return [] }
        var result = Set<Int>()
        for face in mesh.faces where !result.contains(Int(face.materialSlot)) {
            let corners = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
            if layers.contains(where: { layer in corners.contains { layer[$0] != .one } }) { result.insert(Int(face.materialSlot)) }
        }
        return result
    }

    private static func sheet(_ swatches: [PaletteSheet.Swatch], _ kind: Kind, number: Int, surfacePicture: Bool) throws -> Sheet {
        guard let first = swatches.first, let pictures = PaletteSheet(swatches).images(side: PaletteSheet.side(for: swatches.count)) else {
            throw ExchangeError.ioFailure("The picture for the plain colors could not be made.")
        }
        let name = number == 0 ? "Plain Colors" : "Plain Colors \(number + 1)", pixels = PaletteSheet.pixels
        // Without smaller copies and without mixing, wherever the file can ask for it.
        func binding(_ image: ImageResource) -> TextureBinding {
            TextureBinding(imageID: image.id, wrapS: .clampToEdge, wrapT: .clampToEdge, minFilter: .nearest, magFilter: .nearest)
        }
        let colors = ImageResource(name: name, format: .png, width: pixels, height: pixels, encodedBytes: pictures.colors)
        var material = MaterialResource(name: name, baseColorFactor: .one, metallicFactor: Double(first.metallic) / 255, roughnessFactor: Double(first.roughness) / 255,
                                        doubleSided: kind.bothSides, ior: kind.ior)
        material.baseColorTexture = binding(colors)
        var images = [colors]
        if surfacePicture, swatches.contains(where: { $0.roughness != first.roughness || $0.metallic != first.metallic }) {
            let surface = ImageResource(name: name + " Surface", format: .png, width: pixels, height: pixels, encodedBytes: pictures.surface)
            (material.metallicFactor, material.roughnessFactor) = (1, 1)
            material.metallicRoughnessTexture = binding(surface)
            images.append(surface)
        }
        return Sheet(material: material, images: images)
    }

    private static func moving(_ moves: [Int: (slot: Int, uv: SIMD2<Float>)], of original: EvaluatedRenderMesh, key: String) throws -> EvaluatedRenderMesh {
        var mesh = original.meshHandle, faces = [Int: [UInt64]]()
        let map = mesh.renderUVLayerID
        var coordinates = mesh.uvCoordinates(layerID: map) ?? mesh.corners.map { SIMD2($0.uv.x, $0.uv.y) }
        for face in mesh.faces {
            guard let move = moves[Int(face.materialSlot)] else { continue }
            if move.slot != Int(face.materialSlot) { faces[move.slot, default: []].append(face.id) }
            for corner in Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount) { coordinates[corner] = move.uv }
        }
        for (slot, list) in faces.sorted(by: { $0.key < $1.key }) { mesh = try mesh.setFaceAttributes(faceIDs: list, materialSlot: UInt32(slot)).get().mesh }
        mesh = map == mesh.activeUVLayerID ? try mesh.replacingActiveUVs(coordinates) : try mesh.replacingUVLayer(map, coordinates: coordinates)
        let display = try mesh.triangulateDisplay().get().displayMesh
        return EvaluatedRenderMesh(contentKey: key, evaluatedMeshHash: key, meshHandle: mesh, displayMesh: display, localBounds: original.localBounds,
                                   triangleCount: original.triangleCount, vertexCount: original.vertexCount, isReadOnlyPreview: original.isReadOnlyPreview)
    }
}

private extension MaterialResource {
    /// Only for plain colors, which have nothing else to carry over.
    func recolored(_ color: SIMD4<Double>, id: MaterialID, name: String) -> MaterialResource {
        MaterialResource(id: id, name: name, baseColorFactor: color, metallicFactor: metallicFactor, roughnessFactor: roughnessFactor, doubleSided: doubleSided, ior: ior)
    }
}

private extension RenderInstance {
    func showing(_ key: String, materialSlots: [MaterialID?]) -> RenderInstance {
        RenderInstance(objectID: objectID, pickID: pickID, name: name, contentKey: key, worldMatrix: worldMatrix, cameraRelativeModelMatrix: cameraRelativeModelMatrix,
                       normalMatrix: normalMatrix, hasNegativeScale: hasNegativeScale, worldBounds: worldBounds, materialSlots: materialSlots,
                       viewportVisible: viewportVisible, renderVisible: renderVisible, locked: locked, isSelected: isSelected, isActive: isActive,
                       hasInvalidModifier: hasInvalidModifier, firstFailingModifierID: firstFailingModifierID, usedReducedViewportLevel: usedReducedViewportLevel,
                       editCageContentKey: editCageContentKey)
    }
}

private extension RenderPacket {
    func replacing(meshes: [String: EvaluatedRenderMesh], instances: [RenderInstance], batches: [RenderInstanceBatch]) -> RenderPacket {
        RenderPacket(documentID: documentID, documentRevision: documentRevision, packetSerial: packetSerial, evaluatedTick: evaluatedTick, clipID: clipID, quality: quality,
                     cameraPositionWorld: cameraPositionWorld, activeCamera: activeCamera, lights: lights, environment: environment, shaderAOVs: shaderAOVs,
                     filmColor: filmColor, calibratedLighting: calibratedLighting, meshes: meshes, instances: instances, pickIDToObjectID: pickIDToObjectID,
                     materials: materials, images: images, sceneBounds: sceneBounds, hasBlockingErrors: hasBlockingErrors, diagnostics: diagnostics, stats: stats,
                     evaluatedPose: evaluatedPose, worldMatrices: worldMatrices, skeletons: skeletons, instanceBatches: batches, realizedSources: realizedSources, volumes: volumes)
    }
}
