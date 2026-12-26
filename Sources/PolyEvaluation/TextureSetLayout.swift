import Foundation
import PolyCore
import PolyGeometry
import simd

/// One mesh of a texture set, with every chosen object that shows it.
struct TextureSetPart {
    let ids: [ObjectID]
    let name: String
    let meshID: MeshID
    let base: MeshHandle
    /// These objects shared their mesh with others that look different, so they move to a copy of it.
    let isCopy: Bool
    /// Slots that faces use.
    let slots: [Int]
    let materials: [Int: MaterialResource]
    /// The map that images without one of their own use.
    let layer: UInt32
    let world: simd_double4x4
    /// The mesh with its place in the shared image as the render map. Faces keep their slots.
    var drawn: MeshHandle
    /// The same with the map of the finished image, which can be flatter than the square everything is drawn in.
    var placed: MeshHandle
    var newLayer: UInt32
    /// Image points along each side, compared with other parts of the same size.
    var share = 1.0
    /// Set when this is only the faces of some slots, because the others go into another set. Until `TextureSetLayout.join`,
    /// `base`, `drawn` and `placed` hold those faces alone. Afterwards they are the whole mesh again.
    var piece: Piece?

    struct Piece {
        let whole: MeshHandle
        /// The slot of the finished mesh that shows this set, and how many there are.
        var number: Int
        let count: Int
    }

    /// What to read from the mesh: all of it at once, or one slot after the other when some faces belong elsewhere.
    var passes: [Int?] { piece == nil ? [nil] : slots.map { $0 } }

    /// The faces of `mesh`, with the slots from before, that belong to this set. Faces of other sets can lie at the same place of the map.
    func own(_ mesh: MeshHandle) throws -> MeshHandle {
        guard piece != nil else { return mesh }
        let wanted = Set(slots)
        return try mesh.removing(faces: withExtendedLifetime(mesh) { mesh.faces.filter { !wanted.contains(Int($0.materialSlot)) }.map(\.id) })
    }

    func look(_ slot: Int) -> MaterialID? { materials[slot]?.id }
}

/// Gives every piece of several meshes its own place in one square.
enum TextureSetLayout {
    static func determinant(_ m: simd_double4x4) -> Double { simd_determinant(m) }

    /// - Parameter moves: Whether the meshes get a new map. Otherwise only their materials change.
    static func parts(_ ids: [ObjectID], in snapshot: DocumentSnapshot, moves: Bool) throws -> [TextureSetPart] {
        var seen = Set<ObjectID>()
        let ids = ids.filter { seen.insert($0).inserted }
        guard !ids.isEmpty, ids.count <= TextureSetSettings.maximumObjects else {
            throw PolyCoreError.invalidOperation("Choose 1 to \(TextureSetSettings.maximumObjects) mesh objects.")
        }
        struct Look: Hashable { let mesh: MeshID, materials: [MaterialID?], size: SIMD3<Int> }
        var groups = [Look: [ObjectID]](), order = [Look](), slots = [MeshID: [Int]]()
        var parts = [TextureSetPart]()
        func part(_ ids: [ObjectID], _ data: MeshObjectData, copy: Bool = false) throws {
            guard let id = ids.first, let object = snapshot.objects[id], let mesh = snapshot.meshes[data.meshID], mesh.faceCount > 0 else {
                throw PolyCoreError.invalidOperation("An object without faces cannot join a texture set.")
            }
            let slots = withExtendedLifetime(mesh) { Set(mesh.faces.map { Int($0.materialSlot) }).sorted() }
            var materials = [Int: MaterialResource]()
            for slot in slots {
                if let id = data.materialSlots.indices.contains(slot) ? data.materialSlots[slot] : nil { materials[slot] = snapshot.materials[id] }
            }
            let largest = ids.map { snapshot.worldMatrix(objectID: $0) }.max { abs(determinant($0)) < abs(determinant($1)) }
            let base = copy ? mesh.clone(withNewID: MeshID()) : mesh
            parts.append(TextureSetPart(ids: ids, name: object.name, meshID: base.meshID, base: base, isCopy: copy, slots: slots, materials: materials,
                                        layer: mesh.renderUVLayerID, world: largest ?? matrix_identity_double4x4, drawn: base, placed: base,
                                        newLayer: mesh.renderUVLayerID))
        }
        for id in ids {
            guard let object = snapshot.objects[id] else { throw PolyCoreError.objectNotFound(id) }
            if snapshot.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }
            guard let data = object.kind.meshData else { throw PolyCoreError.invalidOperation("‘\(object.name)’ is not a mesh. Choose mesh objects only.") }
            if snapshot.grooms[id] != nil { throw PolyCoreError.invalidOperation("‘\(object.name)’ has hair, which needs a material of its own. Leave it out.") }
            guard moves else { try part([id], data); continue }
            if snapshot.geometrySources[data.meshID] != nil { throw PolyCoreError.invalidOperation("Convert ‘\(object.name)’ to a mesh first.") }
            if data.geometryGraph != nil { throw PolyCoreError.invalidOperation("Geometry nodes make the surface of ‘\(object.name)’. Apply them first.") }
            let used = slots[data.meshID] ?? snapshot.meshes[data.meshID].map { mesh in withExtendedLifetime(mesh) { Set(mesh.faces.map { Int($0.materialSlot) }).sorted() } } ?? []
            slots[data.meshID] = used
            let materials = used.map { data.materialSlots.indices.contains($0) ? data.materialSlots[$0] : nil }
            // A surface pattern keeps its size when an object is resized, so copies of another size show another part of it.
            var size = SIMD3<Int>.zero
            if materials.contains(where: { $0.flatMap { snapshot.materials[$0] }.map { $0.surfacePattern != .none } ?? false }) {
                let s = surfaceStretch(snapshot.worldMatrix(objectID: id))
                size = SIMD3(Int((log(s.x) * 1000).rounded()), Int((log(s.y) * 1000).rounded()), Int((log(s.z) * 1000).rounded()))
            }
            let look = Look(mesh: data.meshID, materials: materials, size: size)
            if groups[look] == nil { order.append(look) }
            groups[look, default: []].append(id)
        }
        let wanted = Set(ids)
        var known = Set<MeshID>()
        for look in order {
            guard let users = groups[look], let first = users.first, let object = snapshot.objects[first], let data = object.kind.meshData else { continue }
            if let other = snapshot.objectsUsingMesh(look.mesh).first(where: { !wanted.contains($0) }) {
                throw PolyCoreError.invalidOperation("‘\(object.name)’ and ‘\(snapshot.objects[other]?.name ?? "")’ use the same mesh. Choose both, or make the mesh unique first.")
            }
            try part(users, data, copy: !known.insert(look.mesh).inserted)
        }
        return parts
    }

    /// The pieces of every part as they are now, or unwrapped when that is not usable.
    /// - Parameter strict: Also unwraps again where a piece lies on itself only a little.
    static func pieces(_ parts: [TextureSetPart], settings: TextureSetSettings, strict: Bool = false, in snapshot: DocumentSnapshot,
                       notes: inout [String]) throws -> [[SIMD2<Float>]] {
        var coordinates = [[SIMD2<Float>]](), unwrapped = [String]()
        for part in parts {
            try Task.checkCancellation()
            coordinates.append(try pieces(part, settings: settings, in: snapshot, strict: strict, unwrapped: &unwrapped))
        }
        if let first = unwrapped.first {
            let names = unwrapped.prefix(3).map { "‘\($0)’" }.joined(separator: ", ") + (unwrapped.count > 3 ? " and \(unwrapped.count - 3) more" : "")
            notes.append(unwrapped.count == 1 ? "‘\(first)’ was unwrapped, because its UV map was missing or folded over itself."
                : "\(unwrapped.count) objects were unwrapped, because their UV maps were missing or folded over themselves: \(names).")
        }
        return coordinates
    }

    /// Parts with their places in one image.
    struct Arranged {
        var parts: [TextureSetPart]
        /// The part of the square, from its first row on, that holds all pieces.
        var height: Double
        /// Pieces that got extra seams.
        var cuts: Int
        /// Image points per meter of surface.
        var density: Double
        var size: Int
    }

    /// Adds the shared map to every part. `shares` allows equal pieces to lie on top of each other.
    static func arrange(_ parts: [TextureSetPart], _ coordinates: [[SIMD2<Float>]], settings: TextureSetSettings, shares: Bool, enough: Double? = nil) throws -> Arranged {
        var shares = shares && parts.allSatisfy { part in
            part.slots.allSatisfy { SurfaceLook.followsOneMap(part.materials[$0], layer: part.layer) }
        }
        var split = Set<Int>()
        while true {
            let (packed, height, cuts) = try fit(parts, coordinates, settings: settings, shares: shares, split: split, enough: enough)
            var made = [TextureSetPart]()
            for (index, part) in parts.enumerated() {
                var part = part
                let taken = Set(part.base.uvLayers.map(\.name)), old = Set(part.base.uvLayers.map(\.id))
                let name = ([settings.name] + (2...99).map { "\(settings.name) \($0)" }).first { !taken.contains($0) } ?? settings.name
                let added = try part.base.addingUVLayer(name: name, coordinates: packed[index])
                guard let layer = added.uvLayers.first(where: { !old.contains($0.id) })?.id else {
                    throw PolyCoreError.invalidOperation("‘\(part.name)’ cannot hold another UV map. Remove one first.")
                }
                part.drawn = try added.activatingUVLayer(layer).settingRenderUVLayer(layer)
                part.placed = part.drawn
                if height < 1 {
                    let flat = packed[index].map { SIMD2($0.x, $0.y / Float(height)) }
                    part.placed = try part.base.addingUVLayer(name: name, coordinates: flat).activatingUVLayer(layer).settingRenderUVLayer(layer)
                }
                part.newLayer = layer
                made.append(part)
            }
            let clashes = shares ? try clashes(made) : []
            if clashes.isEmpty {
                let surface = surface(parts)
                return Arranged(parts: made, height: height, cuts: cuts,
                                density: surface > 0 ? (area(parts, packed) / surface).squareRoot() * Double(settings.size) : 0, size: settings.size)
            }
            // Pieces of different materials lay exactly on top of each other. Tell them apart, or stop sharing.
            if clashes.isSubset(of: split) { shares = false } else { split.formUnion(clashes) }
        }
    }

    // MARK: - Materials in different sets

    /// The faces of `slots` as a part of their own, with their share of `uv`.
    static func cut(_ part: TextureSetPart, uv: [SIMD2<Float>], slots: [Int], number: Int, of count: Int, moves: Bool) throws -> (part: TextureSetPart, uv: [SIMD2<Float>]) {
        let wanted = Set(slots), whole = part.base, materials = part.materials.filter { wanted.contains($0.key) }
        guard moves else {
            return (TextureSetPart(ids: part.ids, name: part.name, meshID: part.meshID, base: whole, isCopy: part.isCopy, slots: slots, materials: materials,
                                   layer: part.layer, world: part.world, drawn: part.drawn, placed: part.placed, newLayer: part.newLayer, share: part.share,
                                   piece: .init(whole: whole, number: number, count: count)), uv)
        }
        let mesh = try whole.removing(faces: withExtendedLifetime(whole) { whole.faces.filter { !wanted.contains(Int($0.materialSlot)) }.map(\.id) })
        var own = [SIMD2<Float>](repeating: .zero, count: mesh.cornerCount)
        try corners(of: mesh, in: whole) { own[$0] = uv[$1] }
        return (TextureSetPart(ids: part.ids, name: part.name, meshID: part.meshID, base: mesh, isCopy: part.isCopy, slots: slots,
                               materials: materials, layer: part.layer, world: part.world, drawn: mesh, placed: mesh,
                               newLayer: part.newLayer, share: part.share, piece: .init(whole: whole, number: number, count: count)), own)
    }

    /// Puts cut meshes together again, with one new map that leads every face into the images of its own set.
    static func join(_ sets: inout [Arranged], name: String) throws {
        var places = [MeshID: [(set: Int, part: Int)]](), order = [MeshID]()
        for (i, set) in sets.enumerated() {
            for (j, part) in set.parts.enumerated() where part.piece != nil {
                if places[part.meshID] == nil { order.append(part.meshID) }
                places[part.meshID, default: []].append((i, j))
            }
        }
        for id in order {
            guard let places = places[id], let whole = places.first.flatMap({ sets[$0.set].parts[$0.part].piece?.whole }) else { continue }
            var square = [SIMD2<Float>](repeating: .zero, count: whole.cornerCount), flat = square, numbers = [Int: Int]()
            for (number, place) in places.enumerated() {
                let part = sets[place.set].parts[place.part]
                guard let a = part.drawn.uvCoordinates(layerID: part.newLayer), let b = part.placed.uvCoordinates(layerID: part.newLayer) else {
                    throw PolyCoreError.invalidOperation("The pieces could not be put together.")
                }
                try corners(of: part.base, in: whole) { square[$1] = a[$0]; flat[$1] = b[$0] }
                for slot in part.slots { numbers[slot] = number }
            }
            let taken = Set(whole.uvLayers.map(\.name)), old = Set(whole.uvLayers.map(\.id))
            let title = ([name] + (2...99).map { "\(name) \($0)" }).first { !taken.contains($0) } ?? name
            let added = try whole.addingUVLayer(name: title, coordinates: square)
            guard let layer = added.uvLayers.first(where: { !old.contains($0.id) })?.id else {
                throw PolyCoreError.invalidOperation("‘\(sets[places[0].set].parts[places[0].part].name)’ cannot hold another UV map. Remove one first.")
            }
            let drawn = try added.activatingUVLayer(layer).settingRenderUVLayer(layer)
            var placed = try whole.addingUVLayer(name: title, coordinates: flat).activatingUVLayer(layer).settingRenderUVLayer(layer)
            let faces = withExtendedLifetime(whole) { Dictionary(grouping: whole.faces, by: { numbers[Int($0.materialSlot)] ?? 0 }).mapValues { $0.map(\.id) } }
            for (number, ids) in faces.sorted(by: { $0.key < $1.key }) { placed = try placed.setFaceAttributes(faceIDs: ids, materialSlot: UInt32(number)).get().mesh }
            for (number, place) in places.enumerated() {
                sets[place.set].parts[place.part].drawn = drawn
                sets[place.set].parts[place.part].placed = placed
                sets[place.set].parts[place.part].newLayer = layer
                sets[place.set].parts[place.part].piece?.number = number
            }
        }
    }

    /// Calls `body` with each corner of `some` and the same corner of `whole`, which has these faces and more.
    private static func corners(of some: MeshHandle, in whole: MeshHandle, _ body: (Int, Int) -> Void) throws {
        try withExtendedLifetime((some, whole)) {
            let all = Dictionary(uniqueKeysWithValues: whole.faces.map { ($0.id, $0) }), a = some.corners, b = whole.corners
            for face in some.faces {
                guard let other = all[face.id], other.cornerCount == face.cornerCount else { throw PolyCoreError.invalidOperation("The pieces could not be put together.") }
                let count = Int(face.cornerCount), i = Int(face.cornerStart), j = Int(other.cornerStart)
                // The same points in the same order. A point where two pieces touched can have another number now.
                let turn = (0..<count).first { turn in (0..<count).filter { a[i + $0].vertexID == b[j + ($0 + turn) % count].vertexID }.count * 2 > count } ?? 0
                for k in 0..<count { body(i + k, j + (k + turn) % count) }
            }
        }
    }

    // MARK: - Pieces

    /// The present map of a part when each of its pieces is usable, or a fresh one. Shaped like the images it reads.
    private static func pieces(_ part: TextureSetPart, settings: TextureSetSettings, in snapshot: DocumentSnapshot,
                               strict: Bool, unwrapped: inout [String]) throws -> [SIMD2<Float>] {
        var uv = part.base.uvCoordinates(layerID: part.layer) ?? [], fresh = false
        let isUsable = try usable(part.base, layer: part.layer, uv: uv)
        if try !isUsable || (strict && folds(part.base, uv)) {
            guard let id = part.ids.first else { return uv }
            let command: DocumentCommand
            do { command = try SurfaceWearBaker.unwrap(id, in: snapshot, resolution: settings.size, purpose: "Set") } catch is CancellationError {
                throw CancellationError()
            } catch {
                if isUsable { return uv }
                throw PolyCoreError.invalidOperation("‘\(part.name)’ has no usable UV map and could not be unwrapped without overlaps. Mark cuts and unfold it first.")
            }
            guard case .replaceMesh(_, let mesh, _, _) = command else { return uv }
            let old = Set(part.base.uvLayers.map(\.id))
            let layer = mesh.uvLayers.first { !old.contains($0.id) }?.id ?? mesh.renderUVLayerID
            uv = mesh.uvCoordinates(layerID: layer) ?? uv
            fresh = true
            unwrapped.append(part.name)
        }
        guard !fresh else { return uv }
        // A square of the map can stand for an image that is not square.
        var scale = [Int: SIMD2<Float>]()
        for slot in part.slots {
            guard let material = part.materials[slot] else { continue }
            let binding = [material.baseColorTexture, material.normalTexture, material.metallicRoughnessTexture, material.emissiveTexture]
                .compactMap { $0 }.first { $0.uvLayerID == nil || $0.uvLayerID == part.layer }
            guard let image = binding.flatMap({ snapshot.images[$0.imageID] }), image.width > 0, image.height > 0 else { continue }
            let size = SIMD2(Float(image.width), Float(image.height))
            scale[slot] = settings.detail == .asBefore ? size / 1024 : SIMD2((size.x / size.y).squareRoot(), (size.y / size.x).squareRoot())
        }
        guard scale.values.contains(where: { $0 != .one }) else { return uv }
        withExtendedLifetime(part.base) {
            for face in part.base.faces {
                guard let factor = scale[Int(face.materialSlot)] else { continue }
                for i in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) { uv[i] *= factor }
            }
        }
        return uv
    }

    /// Repeating and overlapping pieces are fine, because packing takes them apart. Collapsed ones and pieces that fold over themselves are not.
    private static func usable(_ mesh: MeshHandle, layer: UInt32, uv: [SIMD2<Float>]) throws -> Bool {
        guard uv.count == mesh.cornerCount, uv.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) < 1e5 && abs($0.y) < 1e5 }) else { return false }
        let layout = try SurfaceWearSampler(mesh: mesh.settingRenderUVLayer(layer)).layout()
        guard layout.surfaceArea > 0, layout.collapsedArea <= layout.surfaceArea * 0.01 else { return false }
        var pack = UVPackSettings()
        pack.textureSize = 512
        pack.paddingPixels = 1
        pack.rotation = .none
        guard let alone = try? Flat([(mesh, matrix_identity_double4x4, uv)]).mesh.packingUVs(pack, keepGoing: { !Task.isCancelled }) else {
            try Task.checkCancellation()
            return true
        }
        let sampler = try SurfaceWearSampler(mesh: alone), size = 512
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * 64)
        defer { texels.deallocate() }
        var covered = 0, overlapping = 0
        for start in stride(from: 0, to: size, by: 64) {
            let part = try sampler.read(slot: nil, size: size, rows: start..<(start + 64), masks: false, into: texels)
            covered += part.covered
            overlapping += part.overlapping
        }
        return covered > 0 && Double(overlapping) <= Double(covered) * 0.02
    }

    /// Whether a piece lies on itself even a little, once all pieces have places of their own.
    private static func folds(_ mesh: MeshHandle, _ uv: [SIMD2<Float>]) throws -> Bool {
        var pack = UVPackSettings()
        pack.textureSize = 2048
        pack.paddingPixels = 1
        pack.rotation = .none
        guard let alone = try? Flat([(mesh, matrix_identity_double4x4, uv)]).mesh.packingUVs(pack, keepGoing: { !Task.isCancelled }) else {
            try Task.checkCancellation()
            return false
        }
        return try !alone.uvAnalyze().get().overlappingFaces.isEmpty
    }

    // MARK: - Packing

    /// Several meshes as one plain mesh, with a way back to the corners of each.
    struct Flat {
        let mesh: MeshHandle
        private let sources: [MeshHandle]

        init(_ parts: [(mesh: MeshHandle, world: simd_double4x4, uv: [SIMD2<Float>]?)]) throws {
            var positions = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32](), uvs = [SIMD2<Float>]()
            let mapped = parts.allSatisfy { $0.uv != nil }
            for part in parts {
                let first = UInt32(positions.count), turned = simd_determinant(part.world) < 0
                withExtendedLifetime(part.mesh) {
                    var index = [UInt64: UInt32](minimumCapacity: part.mesh.vertexCount)
                    for (i, v) in part.mesh.vertices.enumerated() {
                        index[v.id] = first + UInt32(i)
                        let p = part.world * SIMD4(v.position.x, v.position.y, v.position.z, 1)
                        positions.append(SIMD3(p.x, p.y, p.z))
                    }
                    let corners = part.mesh.corners
                    for face in part.mesh.faces {
                        counts.append(face.cornerCount)
                        let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
                        // Only a mesh without a map has to face the right way. With one, the order leads back to the corners.
                        for i in turned && !mapped ? Array(range.reversed()) : Array(range) {
                            indices.append(index[corners[i].vertexID] ?? 0)
                            if let uv = part.uv { uvs.append(uv[i]) }
                        }
                    }
                }
            }
            mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices,
                                               cornerUVs: mapped ? uvs : nil).get().mesh
            sources = parts.map(\.mesh)
        }

        /// Coordinates of `edited`, a version of this mesh, for the corners of each source.
        func coordinates(_ edited: MeshHandle) throws -> [[SIMD2<Float>]] {
            var next = 0, result = [[SIMD2<Float>]]()
            guard edited.faceCount == sources.reduce(0, { $0 + $1.faceCount }), let all = edited.uvCoordinates(layerID: edited.activeUVLayerID) else {
                throw PolyCoreError.invalidOperation("The pieces could not be put together.")
            }
            try withExtendedLifetime((edited, sources)) {
                let faces = edited.faces
                for source in sources {
                    var uv = [SIMD2<Float>](repeating: .zero, count: source.cornerCount)
                    for face in source.faces {
                        let other = faces[next]
                        next += 1
                        guard other.cornerCount == face.cornerCount else { throw PolyCoreError.invalidOperation("The pieces could not be put together.") }
                        for k in 0..<Int(face.cornerCount) { uv[Int(face.cornerStart) + k] = all[Int(other.cornerStart) + k] }
                    }
                    result.append(uv)
                }
            }
            return result
        }
    }

    /// Packs the pieces, with cuts and into a flatter image when that leaves less of it empty.
    private static func fit(_ parts: [TextureSetPart], _ coordinates: [[SIMD2<Float>]], settings: TextureSetSettings, shares: Bool,
                            split: Set<Int>, enough: Double?) throws -> (coordinates: [[SIMD2<Float>]], height: Double, cuts: Int) {
        let square = try pack(parts, coordinates, settings: settings, shares: shares, split: split)
        let whole = try trim(parts, coordinates, square: square, settings: settings, shares: shares, split: split, enough: enough)
        guard settings.splits, let cuts = TextureSetCuts(parts, packed: square, gap: Double(settings.padding) / Double(settings.size),
                                                              turns: settings.rotation == .any) else {
            return (whole.coordinates, whole.height, 0)
        }
        let loose: (coordinates: [[SIMD2<Float>]], height: Double)
        do {
            let again = try pack(parts, cuts.coordinates, settings: settings, shares: shares, split: split)
            loose = try trim(parts, cuts.coordinates, square: again, settings: settings, shares: shares, split: split, enough: enough)
        } catch is PolyCoreError { return (whole.coordinates, whole.height, 0) }
        guard area(parts, loose.coordinates) / loose.height >= area(parts, whole.coordinates) / whole.height * 1.25 else {
            return (whole.coordinates, whole.height, 0)
        }
        return (loose.coordinates, loose.height, cuts.pieces)
    }

    /// Makes the image flatter for as long as every piece keeps its size. A single long piece can be as wide as the image,
    /// and then the others leave most of a square empty.
    private static func trim(_ parts: [TextureSetPart], _ coordinates: [[SIMD2<Float>]], square: [[SIMD2<Float>]], settings: TextureSetSettings,
                             shares: Bool, split: Set<Int>, enough: Double?) throws -> (coordinates: [[SIMD2<Float>]], height: Double) {
        var best = (coordinates: square, height: 1.0)
        guard settings.trims else { return best }
        let full = area(parts, square)
        while best.height > TextureSetSettings.flattest {
            let height = best.height / 2
            guard Double(settings.size) * height >= Double(max(16, settings.padding * 8)) else { break }
            try Task.checkCancellation()
            let flatter: [[SIMD2<Float>]]
            do { flatter = try pack(parts, coordinates, settings: settings, shares: shares, split: split, height: height) } catch is PolyCoreError { break }
            // Up to 3% less detail along each side is not visible, and half of the memory is worth it.
            // Neither is detail that the pictures never had.
            let left = area(parts, flatter)
            guard left >= full * 0.97 * 0.97 || enough.map({ left * Double(settings.size * settings.size) >= $0 }) == true else { break }
            best = (flatter, height)
        }
        return best
    }

    /// The smallest images that hold as many points as the pictures these parts show now. `settings.size` is the most.
    /// Nil when nobody can say how many points a surface needs, such as for wood grain that is worked out on the spot.
    static func fitted(_ parts: [TextureSetPart], _ coordinates: [[SIMD2<Float>]], settings: TextureSetSettings, shares: Bool,
                       images: [ImageID: ImageResource]) throws -> (layout: Arranged, size: Int)? {
        var shown = 0.0
        for part in parts {
            guard let own = points(part, images: images) else { return nil }
            shown += own
        }
        // A tenth less is not visible.
        let enough = shown * 0.9
        var size = max(TextureSetSettings.sizes.lowerBound, 256)
        // A deeply tiled UV map may request far more texels than any atlas can hold.
        while size < settings.size && (size < settings.padding * 8 || Double(size * size) < enough) { size *= 2 }
        while size < settings.size {
            try Task.checkCancellation()
            var smaller = settings
            smaller.size = size
            // The gaps between many small pieces can be too much for a small image.
            if let layout = try? arrange(parts, coordinates, settings: smaller, shares: shares, enough: enough), placed(layout) >= enough { return (layout, size) }
            size *= 2
        }
        return (try arrange(parts, coordinates, settings: settings, shares: shares, enough: enough), settings.size)
    }

    /// Image points that show a surface.
    private static func placed(_ layout: Arranged) -> Double {
        area(layout.parts, layout.parts.map { $0.drawn.uvCoordinates(layerID: $0.newLayer) ?? [] }) * Double(layout.size * layout.size)
    }

    /// Image points that a part shows now, counted again wherever a picture repeats.
    private static func points(_ part: TextureSetPart, images: [ImageID: ImageResource]) -> Double? {
        var total = 0.0
        for slot in part.slots {
            guard let material = part.materials[slot] else { continue }
            guard material.shaderGraph == nil, material.surfacePattern == .none, material.realSize == nil else { return nil }
            var most = 0.0
            for texture in [material.baseColorTexture, material.normalTexture, material.metallicRoughnessTexture, material.occlusionTexture, material.emissiveTexture].compactMap({ $0 }) {
                guard texture.udimTiles?.isEmpty ?? true, let image = images[texture.imageID], let uv = part.base.uvCoordinates(layerID: texture.uvLayerID ?? part.layer) else { return nil }
                most = max(most, area([part], [uv], slot: slot) * Double(image.width * image.height))
            }
            total += most
        }
        return total
    }

    /// Square meters of all faces, each part once.
    private static func surface(_ parts: [TextureSetPart]) -> Double {
        parts.reduce(0) { total, part in
            withExtendedLifetime(part.base) {
                var place = [UInt64: SIMD3<Double>](minimumCapacity: part.base.vertexCount), sum = total
                for v in part.base.vertices {
                    let p = part.world * SIMD4(v.position.x, v.position.y, v.position.z, 1)
                    place[v.id] = SIMD3(p.x, p.y, p.z)
                }
                let corners = part.base.corners
                for face in part.base.faces {
                    let first = Int(face.cornerStart), count = Int(face.cornerCount)
                    guard count > 2, let a = place[corners[first].vertexID] else { continue }
                    var twice = SIMD3<Double>.zero
                    for i in 1..<(count - 1) {
                        guard let b = place[corners[first + i].vertexID], let c = place[corners[first + i + 1].vertexID] else { continue }
                        twice += simd_cross(b - a, c - a)
                    }
                    sum += simd_length(twice) / 2
                }
                return sum
            }
        }
    }

    private static func area(_ parts: [TextureSetPart], _ coordinates: [[SIMD2<Float>]], slot: Int? = nil) -> Double {
        var total = 0.0
        for (part, uv) in zip(parts, coordinates) {
            withExtendedLifetime(part.base) {
                for face in part.base.faces where slot == nil || Int(face.materialSlot) == slot {
                    let first = Int(face.cornerStart), count = Int(face.cornerCount)
                    var twice = 0.0
                    for i in 0..<count {
                        let a = SIMD2<Double>(uv[first + i]), b = SIMD2<Double>(uv[first + (i + 1) % count])
                        twice += a.x * b.y - a.y * b.x
                    }
                    total += abs(twice) / 2
                }
            }
        }
        return total
    }

    private static func pack(_ parts: [TextureSetPart], _ coordinates: [[SIMD2<Float>]], settings: TextureSetSettings, shares: Bool,
                             split: Set<Int>, height: Double = 1) throws -> [[SIMD2<Float>]] {
        // Pieces share a place only when they lie exactly on top of each other. A small shift for each look keeps the others apart.
        var looks = [[String]: Int]()
        func shift(_ key: [String]) -> Float {
            let number = looks[key] ?? looks.count
            looks[key] = number
            return Float(number) * 0.013671875
        }
        var shifted = coordinates
        if shares {
            for (i, part) in parts.enumerated() {
                func key(_ slot: Int) -> String { part.look(slot)?.uuidString ?? "none" }
                if split.contains(i) {
                    withExtendedLifetime(part.base) {
                        for face in part.base.faces {
                            let by = shift(["slot", key(Int(face.materialSlot))])
                            for c in Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount) { shifted[i][c] += SIMD2(by, by) }
                        }
                    }
                } else {
                    let by = shift(part.slots.map { "\($0) \(key($0))" })
                    for c in shifted[i].indices { shifted[i][c] += SIMD2(by, by) }
                }
            }
        }
        var pack = UVPackSettings()
        pack.rotation = settings.rotation
        pack.max = SIMD2(1, height)
        pack.textureSize = UInt32(settings.size)
        pack.paddingPixels = UInt32(settings.padding)
        pack.equalize = settings.detail == .even
        pack.keepStacks = shares
        let flat = try Flat(parts.indices.map { (parts[$0].base, parts[$0].world * simd_double4x4(diagonal: SIMD4(SIMD3(repeating: parts[$0].share), 1)), shifted[$0]) })
        do {
            return try flat.coordinates(try flat.mesh.packingUVs(pack, keepGoing: { !Task.isCancelled }))
        } catch let error as PolyCoreError {
            guard case .geometryFailure(let status, _, _) = error, status == .insufficientUVRoom else { throw error }
            throw PolyCoreError.invalidOperation("The pieces do not fit with this padding. Choose a larger image, less padding, or fewer objects.")
        }
    }

    /// Parts whose surface lies on another one that shows something else.
    private static func clashes(_ parts: [TextureSetPart]) throws -> Set<Int> {
        let size = 512, rows = 64
        var owner = [(part: Int, look: MaterialID?)?](repeating: nil, count: size * size)
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * rows)
        defer { texels.deallocate() }
        var found = Set<Int>()
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            let sampler = try SurfaceWearSampler(mesh: part.drawn)
            for slot in part.slots {
                var covered = 0, wrong = [Int: Int]()
                for start in stride(from: 0, to: size, by: rows) {
                    covered += try sampler.read(slot: slot, size: size, rows: start..<(start + rows), masks: false, into: texels).covered
                    for i in 0..<(size * rows) where texels[i].corner.0 != .max {
                        let pixel = start * size + i
                        if let other = owner[pixel] {
                            if other.look != part.look(slot) { wrong[other.part, default: 0] += 1 }
                        } else { owner[pixel] = (index, part.look(slot)) }
                    }
                }
                // Neighbors on one piece can both claim a point on their common edge.
                for (other, count) in wrong where count > max(4, covered / 50) { found.formUnion([index, other]) }
            }
        }
        return found
    }
}
