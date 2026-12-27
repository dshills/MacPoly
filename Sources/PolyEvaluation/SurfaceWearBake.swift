import Foundation
import PolyCore
import PolyGeometry
import simd

/// Turns an object's own shape into worn edges and crevice dirt, and writes them into ordinary image maps.
/// Everything here is plain computation on a snapshot, so callers run it on a background task.
public enum SurfaceWearBaker {
    public enum Readiness: Sendable, Equatable {
        case ready
        /// The object has no UV map that gives every face its own place.
        case needsUnwrap(String)
        case blocked(String)
    }

    public struct Inspection: Sendable, Equatable {
        public let readiness: Readiness
        /// False when the shape, its UVs or an original material changed after the last bake.
        public let isCurrent: Bool
        /// Longest side of the evaluated shape in its own space.
        public let size: Double
        public let notes: [String]
        /// Other unlocked objects with the same original material.
        public let sharing: [ObjectID]
    }

    public struct Result: Sendable {
        /// One undo step. Nothing changes until it is committed.
        public let command: DocumentCommand
        public let notes: [String]
        public let imageCount: Int
        /// Share of the surface's texels that show wear or dirt.
        public let wornShare: Double
        public let dirtyShare: Double
        /// Object-space meters covered by one image point.
        public let texelSize: Double
    }

    /// What one object needed before, for a caller that bakes the same shapes again under other materials.
    /// Everything but the materials must be the same as the last time.
    final class Kept: @unchecked Sendable {
        /// `object` is nil for a shape that nothing but its mesh decides. All its copies then share one result.
        struct Place: Hashable { let object: ObjectID?, mesh: ObjectIdentifier }
        struct Pictures: Hashable { let place: Place, slot: Int, recipe: SurfaceWear.Recipe }
        struct Painted { let color, finish: ImageResource, worn, dirty, covered: Int, texelSize: Double }
        private let lock = NSLock()
        // Holding on to the mesh keeps its identity from being given to another one.
        private var targets = [Place: (base: MeshHandle, target: Target)]()
        private var unwraps = [Place: (base: MeshHandle, command: DocumentCommand)]()
        private var painted = [Pictures: Painted]()

        static func base(_ id: ObjectID, in snapshot: DocumentSnapshot) -> MeshHandle? {
            (snapshot.objects[id]?.kind.meshData).flatMap { snapshot.meshes[$0.meshID] }
        }

        static func place(_ id: ObjectID, _ base: MeshHandle, in snapshot: DocumentSnapshot) -> Place {
            let data = snapshot.objects[id]?.kind.meshData
            let isPlain = data.map { $0.modifiers.allSatisfy { !$0.enabled } && $0.geometryGraph == nil && snapshot.sculpts[$0.meshID] == nil } ?? false
            return Place(object: isPlain ? nil : id, mesh: ObjectIdentifier(base))
        }

        func target(for id: ObjectID, in snapshot: DocumentSnapshot, _ make: () throws -> Target) throws -> Target {
            guard let base = Self.base(id, in: snapshot) else { return try make() }
            let place = Self.place(id, base, in: snapshot)
            if let known = lock.withLock({ targets[place]?.target }) { return known }
            let made = try make()
            lock.withLock { targets[place] = (base, made) }
            return made
        }

        func unwrap(_ id: ObjectID, in snapshot: DocumentSnapshot, _ make: () throws -> DocumentCommand) throws -> DocumentCommand {
            guard let base = Self.base(id, in: snapshot) else { return try make() }
            let place = Self.place(id, base, in: snapshot)
            if let known = lock.withLock({ unwraps[place]?.command }) { return known }
            let made = try make()
            lock.withLock { unwraps[place] = (base, made) }
            return made
        }

        subscript(_ pictures: Pictures) -> Painted? {
            get { lock.withLock { painted[pictures] } }
            set { lock.withLock { painted[pictures] = newValue } }
        }
    }

    // MARK: - Surface

    /// The full-detail shape at rest, in the object's own space. Poses and shape keys never move wear around.
    static func surface(of id: ObjectID, in source: DocumentSnapshot, evaluator: SceneEvaluator, quality: EvaluationQuality = .full) throws -> MeshHandle {
        guard let object = source.objects[id], let data = object.kind.meshData, let base = source.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Select a mesh object first.")
        }
        if data.modifiers.allSatisfy({ !$0.enabled }) && data.geometryGraph == nil && source.sculpts[data.meshID] == nil { return base }
        var scene = source
        if data.geometryGraph == nil && data.modifiers.allSatisfy(\.targetObjectIDs.isEmpty) {
            // Nothing else can influence this mesh, so leave the rest of the scene out.
            var alone = object
            alone.parentID = nil
            alone.constraints = []
            alone.collectionID = source.rootCollectionID
            scene.objects = [id: alone]
            scene.objectOrder = [id]
            scene.collections = source.collections.filter { $0.key == source.rootCollectionID }
            scene.collections[source.rootCollectionID]?.objectIDs = [id]
            scene.clips = [:]
            scene.grooms = [:]
            scene.skeletons = [:]
        }
        guard let mesh = GameAssetRealization.restMeshes([id], in: scene, evaluator: evaluator, quality: quality)[id], mesh.faceCount > 0 else {
            throw PolyCoreError.invalidOperation("‘\(object.name)’ has no surface of its own to wear. Repair its modifiers, or turn its instances into a mesh.")
        }
        return mesh
    }

    private static func usedSlots(_ mesh: MeshHandle) -> [Int] {
        withExtendedLifetime(mesh) { Set(mesh.faces.map { Int($0.materialSlot) }).sorted() }
    }

    /// Nil when every face has its own place in the map, or what is wrong with it.
    private static func problem(with mesh: MeshHandle, layer: UInt32, slots: [Int]) throws -> String? {
        let sampler = try SurfaceWearSampler(mesh: mesh.settingRenderUVLayer(layer))
        let size = 256, rows = 32
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * rows)
        defer { texels.deallocate() }
        for slot in slots {
            let layout = sampler.layout(slot: slot)
            guard layout.surfaceArea > 0 else { continue }
            if layout.collapsedArea > layout.surfaceArea * 0.01 { return "Some faces have no place in the UV map." }
            if layout.outsideArea > layout.surfaceArea * 0.001 { return "The UV map repeats or reaches outside its square." }
            var covered = 0, overlapping = 0
            for start in stride(from: 0, to: size, by: rows) {
                let part = try sampler.read(slot: slot, size: size, rows: start..<(start + rows), masks: false, into: texels)
                covered += part.covered
                overlapping += part.overlapping
            }
            if covered == 0 { return "The UV map is too small to hold an image." }
            if Double(overlapping) > Double(covered) * 0.02 { return "Several faces share the same place in the UV map." }
        }
        return nil
    }

    struct Target {
        let mesh: MeshHandle
        let slots: [Int]
        let layer: UInt32?
        let problem: String?
        var notes = [String]()
    }

    /// Finds a UV map to bake into: the one used before, then the render map, then any other.
    /// `only` limits the check to the faces of some slots.
    static func target(for id: ObjectID, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator, only: Set<Int>? = nil,
                       prefer: UInt32? = nil) throws -> Target {
        let mesh = try surface(of: id, in: snapshot, evaluator: evaluator)
        let slots = usedSlots(mesh).filter { only?.contains($0) != false }
        guard slots.count <= SurfaceWear.maximumSlots else {
            throw PolyCoreError.invalidOperation("Wear supports up to \(SurfaceWear.maximumSlots) materials on one object.")
        }
        let present = Set(mesh.uvLayers.map(\.id))
        var order = [UInt32]()
        for layer in [prefer ?? snapshot.objects[id]?.surfaceWear?.uvLayerID, mesh.renderUVLayerID] + mesh.uvLayers.map({ Optional($0.id) }) {
            if let layer, present.contains(layer), !order.contains(layer) { order.append(layer) }
        }
        var first: String?
        for layer in order {
            guard let issue = try problem(with: mesh, layer: layer, slots: slots) else {
                return Target(mesh: mesh, slots: slots, layer: layer, problem: nil)
            }
            if first == nil || layer == mesh.renderUVLayerID { first = issue }
        }
        // Mirrored and repeated copies share the UVs of a mesh that is fine by itself.
        if let data = snapshot.objects[id]?.kind.meshData, let base = snapshot.meshes[data.meshID], base.faceCount > 0, base !== mesh {
            let own = Set(base.uvLayers.map(\.id)), baseSlots = usedSlots(base).filter { only?.contains($0) != false }
            for layer in order where own.contains(layer) {
                if try problem(with: base, layer: layer, slots: baseSlots) == nil {
                    return Target(mesh: mesh, slots: slots, layer: layer, problem: nil,
                                  notes: ["Modifiers make parts that share one place in the UV map, so those parts look the same."])
                }
            }
        }
        return Target(mesh: mesh, slots: slots, layer: nil, problem: first ?? "The shape has no UV map.")
    }

    // MARK: - Inspection

    public static func inspect(objectID id: ObjectID, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) throws -> Inspection {
        let target = try target(for: id, in: snapshot, evaluator: evaluator)
        let bounds = target.mesh.bounds
        let extent = bounds.max - bounds.min
        var readiness = Readiness.ready
        if let problem = target.problem {
            readiness = unwrapObstacle(id, in: snapshot).map { .blocked("\(problem) \($0)") } ?? .needsUnwrap(problem)
        } else {
            do {
                for slot in target.slots {
                    _ = try SurfaceSource.check(original(id, slot, in: snapshot), images: snapshot.images)
                }
            } catch { readiness = .blocked(error.localizedDescription) }
        }
        var current = false
        if let wear = snapshot.objects[id]?.surfaceWear, wear.isShown, wear.slots.allSatisfy({ $0.worn != nil }),
           target.layer == wear.uvLayerID {
            current = try digest(target, id: id, in: snapshot, recipe: wear.recipe) == wear.source
        }
        return Inspection(readiness: readiness, isCurrent: current, size: max(extent.x, extent.y, extent.z),
                          notes: target.notes, sharing: sharing(id, slots: target.slots, in: snapshot))
    }

    private static func original(_ id: ObjectID, _ slot: Int, in snapshot: DocumentSnapshot) -> MaterialResource? {
        snapshot.unwornMaterialID(objectID: id, slot: slot).flatMap { snapshot.materials[$0] }
    }

    /// Which way is up for the shape itself, and how much its transform enlarges it. Dust and water depend on both.
    private static func stand(_ id: ObjectID, in snapshot: DocumentSnapshot) -> (up: SIMD3<Double>, scale: Double) {
        let turn = snapshot.worldMatrix(objectID: id).upperLeft3x3, volume = abs(simd_determinant(turn))
        guard volume > 1e-30 else { return ([0, 1, 0], 1) }
        let up = simd_normalize(turn.inverse * SIMD3(0, 1, 0))
        return (up.x.isFinite && up.y.isFinite && up.z.isFinite ? up : [0, 1, 0], cbrt(volume))
    }

    private static func digest(_ target: Target, id: ObjectID, in snapshot: DocumentSnapshot, recipe: SurfaceWear.Recipe) throws -> String {
        let originals = target.slots.map { (slot: $0, material: original(id, $0, in: snapshot)) }
        var layers = Set(originals.flatMap { $0.material?.allTextureBindings.compactMap(\.uvLayerID) ?? [] })
        layers.insert(target.mesh.renderUVLayerID)
        if let layer = target.layer { layers.insert(layer) }
        let source = try SurfaceWear.source(mesh: target.mesh, layers: layers.intersection(target.mesh.uvLayers.map(\.id)),
                                            originals: originals, images: snapshot.images)
        guard recipe.weathers else { return source }
        let stand = stand(id, in: snapshot), up = stand.up * 50
        return source + " \(Int(up.x.rounded())) \(Int(up.y.rounded())) \(Int(up.z.rounded())) \(Int((log2(stand.scale) * 20).rounded()))"
    }

    private static func sharing(_ id: ObjectID, slots: [Int], in snapshot: DocumentSnapshot) -> [ObjectID] {
        let mine = Set(slots.compactMap { snapshot.unwornMaterialID(objectID: id, slot: $0) })
        guard !mine.isEmpty else { return [] }
        return snapshot.objectOrder.filter { other in
            guard other != id, let data = snapshot.objects[other]?.kind.meshData, !snapshot.effectiveLocked(objectID: other) else { return false }
            return data.materialSlots.indices.contains { snapshot.unwornMaterialID(objectID: other, slot: $0).map(mine.contains) ?? false }
        }
    }

    /// Longest side of the shape in its own space.
    static func size(of id: ObjectID, in snapshot: DocumentSnapshot, evaluator: SceneEvaluator, kept: Kept) throws -> Double {
        let bounds = try kept.target(for: id, in: snapshot) { try target(for: id, in: snapshot, evaluator: evaluator) }.mesh.bounds
        return simd_reduce_max(bounds.max - bounds.min)
    }

    // MARK: - Unwrapping

    static func unwrapObstacle(_ id: ObjectID, in snapshot: DocumentSnapshot) -> String? {
        guard let data = snapshot.objects[id]?.kind.meshData else { return "Select a mesh object first." }
        if snapshot.geometrySources[data.meshID] != nil { return "Convert the shape to a mesh first, then unwrap it." }
        if data.geometryGraph != nil { return "Its geometry nodes make the surface. Apply them first, then unwrap it." }
        return nil
    }

    /// Unwraps the object's mesh. A mesh whose materials rely on the present UVs gets a second map instead,
    /// so nothing that is already placed on it moves.
    /// `purpose` names the second map and the undo step.
    static func unwrap(_ id: ObjectID, in snapshot: DocumentSnapshot, resolution: Int, purpose: String = "Wear") throws -> DocumentCommand {
        if let obstacle = unwrapObstacle(id, in: snapshot) { throw PolyCoreError.invalidOperation(obstacle) }
        guard let data = snapshot.objects[id]?.kind.meshData, let base = snapshot.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Select a mesh object first.")
        }
        let relied = snapshot.objectsUsingMesh(data.meshID).contains { user in
            snapshot.objects[user]?.referencedMaterialIDs.contains {
                guard let material = snapshot.materials[$0] else { return false }
                return !material.allTextureBindings.isEmpty || material.shaderGraph != nil
            } == true
        }
        let active = base.activeUVLayerID
        var mesh = base
        if relied {
            let taken = Set(base.uvLayers.map(\.name))
            let name = ([purpose] + (2...9).map { "\(purpose) \($0)" }).first { !taken.contains($0) } ?? purpose
            mesh = try base.addingUVLayer(name: name)
            let old = Set(base.uvLayers.map(\.id))
            guard let made = mesh.uvLayers.first(where: { !old.contains($0.id) }) else {
                throw PolyCoreError.invalidOperation("A second UV map could not be added.")
            }
            mesh = try mesh.activatingUVLayer(made.id)
        } else {
            mesh = try base.activatingUVLayer(base.renderUVLayerID)
        }
        let layer = mesh.activeUVLayerID, slots = usedSlots(mesh)
        let padding = UInt32(max(4, resolution / 128))
        // The usual cuts give the largest islands. Tubes and other closed bends need more of them.
        let attempts: [() throws -> MeshHandle] = [
            { try mesh.uvSmartUnwrap(textureSize: UInt32(resolution), paddingPixels: padding).get().mesh },
            { try unwrapCharts(mesh, spread: 40, resolution: resolution, padding: padding) },
            { try unwrapCharts(mesh, spread: 15, resolution: resolution, padding: padding) }
        ]
        for attempt in attempts {
            try Task.checkCancellation()
            guard let flat = try? attempt(), try problem(with: flat, layer: layer, slots: slots) == nil else { continue }
            return .replaceMesh(meshID: data.meshID, newMesh: try flat.activatingUVLayer(active), label: "Unwrap for \(purpose)")
        }
        throw PolyCoreError.invalidOperation("This shape could not be unwrapped without overlaps. Mark cuts under Unwrap, unfold it, then \(purpose == "Wear" ? "add wear" : purpose == "Paint" ? "paint" : "try again").")
    }

    /// Splits the surface into patches that face within `spread` degrees of their first face. Such a patch
    /// lies flat without folding, whatever it is part of. The artist's own cuts are kept and none are added.
    private static func unwrapCharts(_ mesh: MeshHandle, spread: Double, resolution: Int, padding: UInt32) throws -> MeshHandle {
        let faces = mesh.faces, corners = mesh.corners, edges = mesh.edges, limit = cos(spread * .pi / 180)
        let seam = UInt32(PG_EDGE_SEAM.rawValue), cuts = Set(edges.lazy.filter { $0.flags & seam != 0 }.map(\.id))
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) })
        var users = [UInt64: [Int]](), normals = [SIMD3<Double>]()
        users.reserveCapacity(edges.count)
        for (i, face) in faces.enumerated() {
            let ring = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)]
            var normal = SIMD3<Double>.zero
            let first = points[ring.first?.vertexID ?? 0] ?? .zero
            for (a, b) in zip(ring, ring.dropFirst()) {
                normal += simd_cross((points[a.vertexID] ?? .zero) - first, (points[b.vertexID] ?? .zero) - first)
            }
            for corner in ring { users[corner.edgeID, default: []].append(i) }
            let length = simd_length(normal)
            normals.append(length > 0 ? normal / length : [0, 1, 0])
        }
        var chart = [Int](repeating: -1, count: faces.count)
        for start in faces.indices where chart[start] < 0 {
            if start % 1024 == 0 { try Task.checkCancellation() }
            chart[start] = start
            var queue = [start], next = 0
            while next < queue.count {
                let face = faces[queue[next]]
                next += 1
                for corner in corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)] where !cuts.contains(corner.edgeID) {
                    for other in users[corner.edgeID] ?? [] where chart[other] < 0 && simd_dot(normals[other], normals[start]) >= limit {
                        chart[other] = start
                        queue.append(other)
                    }
                }
            }
        }
        let added = edges.map(\.id).filter { id in !cuts.contains(id) && Set((users[id] ?? []).map { chart[$0] }).count > 1 }
        var result = mesh
        if !added.isEmpty { result = try result.setEdgeFlags(edgeIDs: added, setFlags: seam, clearFlags: 0).get().mesh }
        result = try result.uvUnwrapLSCM(faceIDs: nil).get().mesh
        result = try result.uvEqualizeTexelDensity(targetTexelsPerMeter: 512, textureSize: UInt32(resolution)).get().mesh
        result = try result.uvPackIslands(textureSize: UInt32(resolution), paddingPixels: padding).get().mesh
        if !added.isEmpty { result = try result.setEdgeFlags(edgeIDs: added, setFlags: 0, clearFlags: seam).get().mesh }
        return result
    }

    // MARK: - Baking

    /// - Parameters:
    ///   - unwrap: Allow a new UV layout when the object has none that works.
    ///   - progress: From 0 to 1, on the calling thread.
    public static func bake(objects ids: [ObjectID], recipe: SurfaceWear.Recipe, in snapshot: DocumentSnapshot, unwrap: Bool = false,
                            evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden), progress: (Double) -> Void = { _ in }) throws -> Result {
        try bake(objects: ids, recipe: recipe, in: snapshot, unwrap: unwrap, evaluator: evaluator, kept: nil, progress: progress)
    }

    static func bake(objects ids: [ObjectID], recipe: SurfaceWear.Recipe, in snapshot: DocumentSnapshot, unwrap: Bool,
                     evaluator: SceneEvaluator, kept: Kept?, progress: (Double) -> Void = { _ in }) throws -> Result {
        try recipe.validate()
        var seen = Set<ObjectID>()
        let ids = ids.filter { seen.insert($0).inserted }
        guard !ids.isEmpty, ids.count <= 256 else { throw PolyCoreError.invalidOperation("Choose 1 to 256 mesh objects.") }
        var working = snapshot, commands = [DocumentCommand](), notes = [String]()
        var images = 0, worn = 0, dirty = 0, covered = 0, texelSize = 0.0
        /// Nobody reads the scene after the last object, and the caller applies the command anyway.
        func run(_ command: DocumentCommand, isLast: Bool = false) throws {
            if !isLast || kept == nil {
                working = try DocumentReducer.apply(command: command, to: working, selection: SelectionState()).get().snapshot
            }
            commands.append(command)
        }
        func target(for id: ObjectID) throws -> Target {
            let make = { try self.target(for: id, in: working, evaluator: evaluator) }
            return try kept?.target(for: id, in: working, make) ?? make()
        }
        for (index, id) in ids.enumerated() {
            try Task.checkCancellation()
            guard let object = working.objects[id] else { throw PolyCoreError.objectNotFound(id) }
            if working.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }
            var found = try target(for: id)
            if let problem = found.problem {
                guard unwrap else {
                    let hint = unwrapObstacle(id, in: working) ?? "Unwrap it first, or allow unwrapping."
                    throw PolyCoreError.invalidOperation("‘\(object.name)’: \(problem) \(hint)")
                }
                let make = { try self.unwrap(id, in: working, resolution: recipe.resolution) }
                try run(kept?.unwrap(id, in: working, make) ?? make())
                found = try target(for: id)
                if found.problem != nil { throw PolyCoreError.invalidOperation("‘\(object.name)’ could not be unwrapped with its modifiers. Apply them first.") }
            }
            let part = try bakeOne(id, target: found, recipe: recipe, in: working, kept: kept) {
                progress((Double(index) + $0) / Double(ids.count))
            }
            try run(part.command, isLast: index == ids.count - 1)
            let prefix = ids.count > 1 ? "\(object.name): " : ""
            notes += (found.notes + part.notes).map { prefix + $0 }
            images += part.images
            worn += part.worn
            dirty += part.dirty
            covered += part.covered
            texelSize = max(texelSize, part.texelSize)
        }
        let label = "Wear and Dirt"
        return Result(command: commands.count == 1 ? commands[0] : .batch(commands: commands, label: label), notes: notes, imageCount: images,
                      wornShare: Double(worn) / Double(max(1, covered)), dirtyShare: Double(dirty) / Double(max(1, covered)), texelSize: texelSize)
    }

    /// Takes the wear off. Slots return to the materials they had.
    public static func removal(of ids: [ObjectID]) -> DocumentCommand {
        let commands = ids.map { DocumentCommand.setSurfaceWear(objectID: $0, wear: nil, materials: [], images: []) }
        return commands.count == 1 ? commands[0] : .batch(commands: commands, label: "Remove Wear and Dirt")
    }

    private struct Part {
        let command: DocumentCommand
        var notes = [String]()
        var images = 0, worn = 0, dirty = 0, covered = 0
        var texelSize = 0.0
    }

    private static func bakeOne(_ id: ObjectID, target: Target, recipe: SurfaceWear.Recipe, in snapshot: DocumentSnapshot, kept: Kept?,
                                progress: (Double) -> Void) throws -> Part {
        guard let object = snapshot.objects[id], let data = object.kind.meshData, let layer = target.layer else {
            throw PolyCoreError.invalidOperation("Select a mesh object first.")
        }
        let mesh = target.mesh, size = recipe.resolution, band = max(8, 32_768 / size)
        let lease = try ResourceBroker.shared.acquire(
            .init(cpuScratchBytes: size * size * 10 + size * band * MemoryLayout<PGWearTexel>.stride + mesh.cornerCount * 400), priority: .foreground)
        defer { lease.release() }
        // Prepare every material first, so that a refusal costs no time.
        let sources = try target.slots.map { slot in
            (slot, try SurfaceSource(original(id, slot, in: snapshot), images: snapshot.images, mesh: mesh, size: size, soaks: recipe.wetness ?? 0 > 0))
        }
        var settings = SurfaceWearSampler.Settings()
        settings.edgeWidth = recipe.edges?.width ?? 0
        settings.edgeBreakup = recipe.edges?.breakup ?? 0
        settings.dirtWidth = recipe.dirt?.width ?? 0
        settings.dirtBreakup = recipe.dirt?.breakup ?? 0
        settings.seed = recipe.seed
        // Light dirt under a broken pattern looks the same with half the rays.
        if kept != nil { settings.dirtSamples = 32 }
        settings.dust = recipe.dust ?? 0
        settings.drips = recipe.drips ?? 0
        settings.fingerprints = recipe.fingerprints ?? 0
        settings.wetness = recipe.wetness ?? 0
        if recipe.weathers {
            // Weather needs to know which way is up and how large the object really is.
            let extent = mesh.bounds.max - mesh.bounds.min, stand = stand(id, in: snapshot)
            settings.up = stand.up
            settings.size = max(extent.x, extent.y, extent.z, 1e-9)
            settings.fingertip = 0.017 / stand.scale
        }
        /// Pictures that lie over a real size say nothing about the material below, unless water soaks into it.
        func pictures(_ slot: Int, _ source: SurfaceSource) -> Kept.Pictures? {
            guard kept != nil, source.isCovered, recipe.wetness ?? 0 <= 0, let base = Kept.base(id, in: snapshot) else { return nil }
            return .init(place: Kept.place(id, base, in: snapshot), slot: slot, recipe: recipe)
        }
        var opened: SurfaceWearSampler?
        func openSampler() throws -> SurfaceWearSampler {
            if let opened { return opened }
            let made = try SurfaceWearSampler(mesh: mesh.settingRenderUVLayer(layer), settings: settings)
            opened = made
            return made
        }
        let texels = UnsafeMutableBufferPointer<PGWearTexel>.allocate(capacity: size * band)
        defer { texels.deallocate() }

        let binding = layer == mesh.renderUVLayerID ? nil : layer
        let old = object.surfaceWear
        var materials = [MaterialResource](), images = [ImageResource](), slots = [SurfaceWear.Slot]()
        var worn = 0, dirty = 0, covered = 0, texelSize = 0.0, notes = [String]()
        for (step, (slot, source)) in sources.enumerated() {
            let name = "Worn \(source.material.name.isEmpty ? "Material" : String(source.material.name.prefix(80))) (\(String(object.name.prefix(80))))"
            let key = pictures(slot, source), made: Kept.Painted
            if let known = key.flatMap({ kept?[$0] }) {
                made = known
            } else {
                let sampler = try openSampler(), layout = sampler.layout(slot: slot)
                let texelSize = layout.mapArea > 0 ? (layout.surfaceArea / layout.mapArea).squareRoot() / Double(size) : 0
                var canvas = SurfaceCanvas(size: size), worn = 0, dirty = 0, covered = 0
                for start in stride(from: 0, to: size, by: band) {
                    try Task.checkCancellation()
                    let rows = start..<min(size, start + band)
                    covered += try sampler.read(slot: slot, size: size, rows: rows, into: texels).covered
                    let part = canvas.paint(rows: rows, texels: UnsafeBufferPointer(texels), source: source, recipe: recipe)
                    worn += part.worn
                    dirty += part.dirty
                    progress((Double(step) + 0.95 * Double(rows.upperBound) / Double(size)) / Double(sources.count))
                }
                try Task.checkCancellation()
                canvas.finish(padding: max(4, size / 64))
                func image(_ pixels: [UInt8], _ suffix: String, srgb: Bool, alpha: Bool) throws -> ImageResource {
                    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: size, height: size, isSRGB: srgb, preserveAlpha: alpha).get()
                    return ImageResource(name: "\(name) \(suffix).png", format: .png, width: size, height: size, encodedBytes: png)
                }
                made = Kept.Painted(color: try image(canvas.color, "color", srgb: true, alpha: source.isCovered || !source.material.alphaMode.isOpaque),
                                    finish: try image(canvas.finish, "metal and roughness", srgb: false, alpha: false),
                                    worn: worn, dirty: dirty, covered: covered, texelSize: texelSize)
                if let key { kept?[key] = made }
            }
            var color = made.color, finish = made.finish
            if snapshot.images[color.id] != nil {
                // Another copy of the shape shows them. Each has its own entries, and equal contents take up memory only once.
                func again(_ image: ImageResource) -> ImageResource {
                    ImageResource(name: image.name, sha256: image.sha256, format: image.format, width: image.width, height: image.height, encodedBytes: image.encodedBytes)
                }
                (color, finish) = (again(color), again(finish))
            }
            images += [color, finish]
            worn += made.worn
            dirty += made.dirty
            covered += made.covered
            texelSize = max(texelSize, made.texelSize)
            // Keep the identity while nobody else shows it, so animation and selections stay attached.
            let previous = old?.slots.first { $0.index == slot }?.worn
            let wornID = previous.flatMap { snapshot.objectsUsingMaterial($0) == [id] ? $0 : nil } ?? MaterialID()
            materials.append(source.isCovered
                ? SurfaceWear.coveredMaterial(from: source.material, id: wornID, name: name, tint: color.id, film: finish.id, uvLayerID: binding)
                : SurfaceWear.wornMaterial(from: source.material, id: wornID, name: name, baseColor: color.id,
                                           metallicRoughness: finish.id, uvLayerID: binding))
            let originalID = snapshot.unwornMaterialID(objectID: id, slot: slot)
            slots.append(.init(index: slot, original: originalID, worn: wornID, images: [color.id, finish.id]))
            notes += source.notes
            if let originalID, let animation = snapshot.propertyAnimation,
               animation.curves.contains(where: { $0.target.owner == originalID.rawValue }) || animation.drivers.contains(where: { $0.target.owner == originalID.rawValue }) {
                notes.append("‘\(source.material.name)’ is animated. Its worn copy keeps the values it has at rest.")
            }
            progress(Double(step + 1) / Double(sources.count))
        }
        if let narrow = [recipe.edges?.width, recipe.dirt?.width].compactMap({ $0 }).min(), narrow < texelSize * 2 {
            notes.append("The width is close to one image point. Choose a larger image or a wider band for clean edges.")
        }
        if let groom = snapshot.grooms[id], target.slots.contains(Int(groom.materialSlot)) {
            notes.append("Hair on this object uses a worn material. Give the hair a material slot of its own.")
        }
        let wear = SurfaceWear(recipe: recipe, slots: slots, slotCount: old?.slotCount ?? data.materialSlots.count, uvLayerID: layer,
                               source: try digest(target, id: id, in: snapshot, recipe: recipe))
        return Part(command: .setSurfaceWear(objectID: id, wear: wear, materials: materials, images: images), notes: notes,
                    images: images.count, worn: worn, dirty: dirty, covered: covered, texelSize: texelSize)
    }
}

// MARK: - Compositing

struct SurfaceCanvas {
    let size: Int
    var color: [UInt8]
    var finish: [UInt8]
    private var covered: [UInt8]

    init(size: Int) {
        self.size = size
        color = [UInt8](repeating: 255, count: size * size * 4)
        finish = color
        covered = [UInt8](repeating: 0, count: size * size)
    }

    /// Texels are independent, so rows can be painted in any order with the same result.
    mutating func paint(rows: Range<Int>, texels: UnsafeBufferPointer<PGWearTexel>, source: SurfaceSource,
                        recipe: SurfaceWear.Recipe) -> (worn: Int, dirty: Int) {
        let size = size, first = rows.lowerBound
        var counts = [SIMD2<Int>](repeating: .zero, count: rows.count)
        let edgeColor = recipe.edges?.color ?? .zero, dirtColor = recipe.dirt?.color ?? .zero
        let edgeAmount = recipe.edges?.amount ?? 0, dirtAmount = recipe.dirt?.amount ?? 0
        color.withUnsafeMutableBufferPointer { color in
            finish.withUnsafeMutableBufferPointer { finish in
                covered.withUnsafeMutableBufferPointer { covered in
                    counts.withUnsafeMutableBufferPointer { counts in
                        // Every iteration writes only its own row.
                        nonisolated(unsafe) let color = color, finish = finish, covered = covered, counts = counts, texels = texels
                        DispatchQueue.concurrentPerform(iterations: rows.count) { row in
                            var registers = [MaterialIR.Register]()
                            for x in 0..<size {
                                let texel = texels[row * size + x]
                                guard texel.corner.0 != .max else { continue }
                                let pixel = (first + row) * size + x, i = pixel * 4
                                if source.isCovered {
                                    var film = SurfaceFilm(), surface = source.average
                                    film.add(texel, recipe, over: &surface)
                                    covered[pixel] = 1
                                    for c in 0..<3 { color[i + c] = ColorService.linearToSRGB8(Float(film.color[c])) }
                                    color[i + 3] = ColorService.linearToUInt8(Float(1 - film.metalness / 2))
                                    finish[i] = ColorService.linearToUInt8(Float(film.roughness))
                                    finish[i + 1] = ColorService.linearToUInt8(Float(film.strength))
                                    finish[i + 2] = ColorService.linearToUInt8(Float(film.hiding))
                                    counts[row] &+= film.counts
                                    continue
                                }
                                var look = source.look(at: texel, registers: &registers)
                                let edge = Double(texel.edge) * edgeAmount, dirt = Double(texel.dirt) * dirtAmount
                                if edge > 0 {
                                    look.color += (edgeColor - look.color) * edge
                                    look.roughness += (recipe.wornRoughness - look.roughness) * edge
                                    look.metalness += (recipe.wornMetalness - look.metalness) * edge
                                }
                                if dirt > 0 {
                                    // Dirt is a dull film that hides what is below it.
                                    look.color += (dirtColor - look.color) * dirt
                                    look.roughness += (0.95 - look.roughness) * dirt
                                    look.metalness -= look.metalness * dirt
                                }
                                if recipe.weathers { SurfaceFilm.weather(texel, recipe) { $0.lay(on: &look) } }
                                if edge > 0.02 { counts[row].x += 1 }
                                if dirt > 0.02 { counts[row].y += 1 }
                                covered[pixel] = 1
                                for c in 0..<3 { color[i + c] = ColorService.linearToSRGB8(Float(look.color[c])) }
                                color[i + 3] = ColorService.linearToUInt8(Float(look.alpha))
                                if let mask = source.skinMask(at: texel) {
                                    finish[i] = ColorService.linearToUInt8(Float(mask))
                                }
                                finish[i + 1] = ColorService.linearToUInt8(Float(look.roughness))
                                finish[i + 2] = ColorService.linearToUInt8(Float(look.metalness))
                            }
                        }
                    }
                }
            }
        }
        let total = counts.reduce(.zero, &+)
        return (total.x, total.y)
    }

    /// Small mip levels average the whole image, so the empty part takes the mean of the painted part.
    mutating func finish(padding: Int) {
        let covered = covered, size = size
        func complete(_ pixels: inout [UInt8]) {
            var sum = SIMD4<Int>.zero, count = 0
            pixels.withUnsafeMutableBufferPointer { p in
                covered.withUnsafeBufferPointer { c in
                    for i in c.indices where c[i] != 0 {
                        sum &+= SIMD4(Int(p[i * 4]), Int(p[i * 4 + 1]), Int(p[i * 4 + 2]), Int(p[i * 4 + 3]))
                        count += 1
                    }
                    guard count > 0 else { return }
                    for i in c.indices where c[i] == 0 {
                        for k in 0..<4 { p[i * 4 + k] = UInt8((sum[k] + count / 2) / count) }
                    }
                }
            }
            SurfaceWearSampler.dilate(&pixels, covered: covered, size: size, steps: padding)
        }
        complete(&color)
        complete(&finish)
    }
}

/// One thin layer on a surface, and what a stack of them adds up to.
struct SurfaceFilm {
    /// Already multiplied by `hiding`.
    var color = SIMD3<Double>.zero
    var metalness = 0.0
    var hiding = 0.0
    /// Already multiplied by `strength`.
    var roughness = 0.0
    var strength = 0.0
    var counts = SIMD2<Int>.zero

    struct Layer {
        var color: SIMD3<Double>
        /// How much of the color below it hides.
        var hiding: Double
        var roughness: Double
        /// How much of the shine below it replaces.
        var strength: Double
        var metalness = 0.0
        /// Water darkens what soaks it up. Metal and polished surfaces stay as they are.
        var soaks = false

        func lay(on look: inout SurfaceSource.Look) {
            let hiding = soaks ? hiding * Self.thirst(look) : hiding
            look.color += (color - look.color) * hiding
            if !soaks { look.metalness += (metalness - look.metalness) * hiding }
            look.roughness += (roughness - look.roughness) * strength
        }

        static func thirst(_ look: SurfaceSource.Look) -> Double {
            (1 - look.metalness) * min(1, max(0, (look.roughness - 0.15) / 0.5))
        }
    }

    /// From the lowest to the highest.
    static func weather(_ texel: PGWearTexel, _ recipe: SurfaceWear.Recipe, _ lay: (Layer) -> Void) {
        let wet = Double(texel.wetness)
        if texel.drips > 0 {
            let run = Double(texel.drips)
            lay(Layer(color: recipe.dirt.map { $0.color * 1.3 } ?? SIMD3(0.075, 0.055, 0.036), hiding: 0.72 * run, roughness: 0.75, strength: 0.85 * run))
        }
        if texel.prints > 0 {
            let print = Double(texel.prints)
            lay(Layer(color: SIMD3(0.3, 0.28, 0.25), hiding: 0.09 * print, roughness: 0.52, strength: 0.6 * print))
        }
        if texel.dust > 0 {
            // Water carries dust away.
            let dust = Double(texel.dust) * (1 - 0.9 * wet)
            lay(Layer(color: SIMD3(0.40, 0.35, 0.285), hiding: 0.9 * dust, roughness: 1, strength: 0.95 * dust))
        }
        if wet > 0 { lay(Layer(color: .zero, hiding: 0.55 * wet, roughness: 0.06, strength: 0.94 * wet, soaks: true)) }
    }

    /// `surface` is the average look below, which tells how much water it soaks up.
    mutating func add(_ texel: PGWearTexel, _ recipe: SurfaceWear.Recipe, over surface: inout SurfaceSource.Look) {
        func lay(_ layer: Layer) {
            let hides = layer.soaks ? layer.hiding * Layer.thirst(surface) : layer.hiding
            color = color * (1 - hides) + layer.color * hides
            metalness = metalness * (1 - hides) + layer.metalness * hides
            hiding = 1 - (1 - hiding) * (1 - hides)
            roughness = roughness * (1 - layer.strength) + layer.roughness * layer.strength
            strength = 1 - (1 - strength) * (1 - layer.strength)
            layer.lay(on: &surface)
        }
        if let edges = recipe.edges, texel.edge > 0 {
            let edge = Double(texel.edge) * edges.amount
            lay(Layer(color: edges.color, hiding: edge, roughness: recipe.wornRoughness, strength: edge, metalness: recipe.wornMetalness))
            if edge > 0.02 { counts.x = 1 }
        }
        if let dirt = recipe.dirt, texel.dirt > 0 {
            let amount = Double(texel.dirt) * dirt.amount
            lay(Layer(color: dirt.color, hiding: amount, roughness: 0.95, strength: amount))
            if amount > 0.02 { counts.y = 1 }
        }
        Self.weather(texel, recipe) { lay($0) }
    }
}

/// An original material, ready to be read at any point of the surface.
struct SurfaceSource: Sendable {
    struct Look {
        var color: SIMD3<Double>
        var alpha: Double
        var roughness: Double
        var metalness: Double
    }

    private struct Bound: Sendable {
        let binding: TextureBinding
        let base: MaterialMap
        let tiles: [Int: MaterialMap]
        let coordinates: [SIMD2<Float>]

        func sample(_ texel: PGWearTexel) -> SIMD4<Double> { sample(SurfaceSource.point(texel, coordinates)) }

        func sample(_ uv: SIMD2<Double>) -> SIMD4<Double> {
            guard !tiles.isEmpty else { return base.sample(uv, binding) }
            let u = Int(uv.x.rounded(.down)), v = Int(uv.y.rounded(.down))
            guard (0..<10).contains(u), v >= 0 else { return .one }
            let number = 1001 + u + v * 10
            var local = binding
            local.wrapS = .clampToEdge
            local.wrapT = .clampToEdge
            guard let map = number == 1001 ? base : tiles[number] else { return .one }
            return map.sample(uv - SIMD2(Double(u), Double(v)), local)
        }
    }

    let material: MaterialResource
    /// Laid out by real size, so wear goes over it instead of into its pictures.
    private(set) var isCovered = false
    private(set) var average = Look(color: .one, alpha: 1, roughness: 1, metalness: 0)
    private(set) var notes = [String]()
    private var color: Bound?
    private var finish: Bound?
    private var mask: Bound?
    private var program: MaterialIR?
    private var programMaps = [TextureBinding: Bound]()
    private var coordinates = [SIMD2<Float>]()

    /// Refuses a material that cannot become images. Returns the material that stands in for an empty slot otherwise.
    static func check(_ original: MaterialResource?, images: [ImageID: ImageResource], purpose: String = "add wear",
                      patterns: Bool = false) throws -> MaterialResource {
        guard let original else { return MaterialResource(name: "Plain") }
        guard patterns || original.surfacePattern == .none else {
            throw PolyCoreError.invalidOperation("‘\(original.name)’ uses the \(original.surfacePattern.displayName) pattern, which is drawn only while rendering. Set Pattern to None under Coat, Glass and Pattern, or use an image, then \(purpose).")
        }
        // Wear goes over real size. Everything else puts pictures on the UV map, which such a material does not follow.
        if purpose != "add wear", original.realSize != nil {
            throw PolyCoreError.invalidOperation("‘\(original.name)’ keeps its real size on every object, and \(purpose == "paint" ? "paint follows" : "a texture set follows") the UV map. Turn off Keep the true size under Real Size, then \(purpose).")
        }
        if original.shaderGraph?.program != nil, try MaterialIR.compile(material: original).rayPortal != nil {
            throw PolyCoreError.invalidOperation("‘\(original.name)’ is a ray portal and has no surface to \(purpose == "paint" ? "paint" : "wear").")
        }
        for id in original.referencedImageIDs where images[id].map({ $0.isMissingOrCorrupt || $0.format == .hdr }) ?? true {
            throw PolyCoreError.invalidOperation("‘\(original.name)’ uses a missing, damaged or HDR image. Replace the image, then \(purpose).")
        }
        return original
    }

    /// - Parameter soaks: Water lies on it, which needs to know how rough the surface below is.
    init(_ original: MaterialResource?, images: [ImageID: ImageResource], mesh: MeshHandle, size: Int, purpose: String = "add wear", soaks: Bool = true) throws {
        var material = try Self.check(original, images: images, purpose: purpose)
        var decoded = [String: MaterialMap](), bytes = 0
        func map(_ id: ImageID, srgb: Bool) throws -> MaterialMap {
            let key = "\(id.uuidString) \(srgb)"
            if let known = decoded[key] { return known }
            guard let image = images[id], (1...8192).contains(image.width), (1...8192).contains(image.height),
                  bytes + image.width * image.height * 4 <= 1 << 30,
                  let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb) else {
                throw PolyCoreError.invalidOperation("The images of ‘\(material.name)’ cannot be read or need more than 1 GB.")
            }
            bytes += rgba.bytes.count
            let made = MaterialMap(width: rgba.width, height: rgba.height, pixels: rgba.bytes, srgb: srgb)
            decoded[key] = made
            return made
        }
        func bound(_ binding: TextureBinding, srgb: Bool) throws -> Bound {
            guard let uv = mesh.uvCoordinates(layerID: binding.uvLayerID) else {
                throw PolyCoreError.invalidOperation("‘\(material.name)’ needs a UV map that its modifiers do not keep. Choose another map for its images.")
            }
            return Bound(binding: binding, base: try map(binding.imageID, srgb: srgb),
                         tiles: try (binding.udimTiles ?? [:]).mapValues { try map($0, srgb: srgb) }, coordinates: uv)
        }
        if purpose == "add wear", material.realSize != nil, material.shaderGraph == nil, material.alphaMode.isOpaque {
            isCovered = true
            func mean(_ binding: TextureBinding?, srgb: Bool) -> SIMD3<Double> {
                guard let image = binding.flatMap({ images[$0.imageID] }),
                      let small = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb, width: 32, height: 32) else { return .one }
                var sum = SIMD3<Double>.zero
                for i in stride(from: 0, to: small.bytes.count, by: 4) {
                    sum += SIMD3(Double(small.bytes[i]), Double(small.bytes[i + 1]), Double(small.bytes[i + 2]))
                }
                return sum / Double(max(1, small.bytes.count / 4)) / 255
            }
            if soaks {
                let finish = mean(material.metallicRoughnessTexture, srgb: false)
                average.roughness = material.roughnessFactor * finish.y
                average.metalness = material.metallicFactor * finish.z
            }
            if material.emissiveTexture != nil || material.occlusionTexture != nil {
                notes.append("The glow and shading pictures of ‘\(material.name)’ are left out while it is worn.")
            }
            self.material = material
            return
        }
        // Nodes can replace the finish, but the painted skin mask still uses the original map and UVs.
        if purpose == "add wear", material.skinProfile?.mask == true, let binding = material.metallicRoughnessTexture {
            mask = try bound(binding, srgb: false)
        }
        let graph = material.shaderGraph
        if let program = graph?.program {
            let ir = try MaterialIR.compile(material: material)
            if !program.baked {
                self.program = ir
                coordinates = mesh.uvCoordinates() ?? []
                for binding in program.textures { programMaps[binding] = try bound(binding, srgb: false) }
                notes.append("The nodes of ‘\(material.name)’ were turned into images.")
            }
            material = ir.resolvedMaterial(from: material)
        } else if let graph, graph.maps == nil, material.baseColorTexture == nil {
            let side = min(size, 2048)
            let maps = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: side, height: side).get()
            func plane(_ png: Data, srgb: Bool) throws -> Bound {
                guard let rgba = ColorService.decodeRGBA8(data: png, isSRGB: srgb) else {
                    throw PolyCoreError.invalidOperation("The nodes of ‘\(material.name)’ could not be turned into images.")
                }
                return Bound(binding: TextureBinding(imageID: ImageID()), base: MaterialMap(width: rgba.width, height: rgba.height, pixels: rgba.bytes, srgb: srgb),
                             tiles: [:], coordinates: mesh.uvCoordinates() ?? [])
            }
            color = try plane(maps.baseColorPNG, srgb: true)
            material.baseColorFactor = .one
            if maps.metallicRoughnessPNG.isEmpty {
                material.metallicFactor = min(1, max(0, maps.defaultMetallic))
                material.roughnessFactor = min(1, max(0, maps.defaultRoughness))
            } else {
                finish = try plane(maps.metallicRoughnessPNG, srgb: false)
                material.metallicFactor = maps.defaultMetallic > 0.001 || graph.links.contains { $0.toSocket.lowercased() == "metallic" } ? 1 : 0
                material.roughnessFactor = 1
            }
            notes.append("The nodes of ‘\(material.name)’ were turned into images.")
        }
        if color == nil, let binding = material.baseColorTexture { color = try bound(binding, srgb: true) }
        if finish == nil, let binding = material.metallicRoughnessTexture { finish = try mask ?? bound(binding, srgb: false) }
        self.material = material
    }

    fileprivate static func point(_ texel: PGWearTexel, _ values: [SIMD2<Float>]) -> SIMD2<Double> {
        values.withUnsafeBufferPointer { v in
            let a = v[Int(texel.corner.0)], b = v[Int(texel.corner.1)], c = v[Int(texel.corner.2)]
            let uv = a * texel.weight.0 + b * texel.weight.1 + c * texel.weight.2
            return SIMD2(Double(uv.x), Double(uv.y))
        }
    }

    func skinMask(at texel: PGWearTexel) -> Double? { mask?.sample(texel).x }

    func look(at texel: PGWearTexel, registers: inout [MaterialIR.Register]) -> Look {
        if let program {
            let c = program.evaluate(uv: Self.point(texel, coordinates),
                                     position: SIMD3(Double(texel.position.x), Double(texel.position.y), Double(texel.position.z)),
                                     normal: SIMD3(Double(texel.normal.x), Double(texel.normal.y), Double(texel.normal.z)),
                                     sample: { binding, uv in
                                         guard let map = programMaps[binding] else { return .one }
                                         return binding.uvLayerID == nil ? map.sample(uv) : map.sample(texel)
                                     }, registers: &registers)
            return Look(color: SIMD3(c.baseColor.x, c.baseColor.y, c.baseColor.z), alpha: c.opacity, roughness: c.roughness, metalness: c.metallic)
        }
        let factor = material.baseColorFactor
        var look = Look(color: SIMD3(factor.x, factor.y, factor.z), alpha: factor.w, roughness: material.roughnessFactor,
                        metalness: material.metallicFactor)
        if let color {
            let c = color.sample(texel)
            look.color *= SIMD3(c.x, c.y, c.z)
            look.alpha *= c.w
        }
        if let finish {
            let c = finish.sample(texel)
            look.roughness *= c.y
            look.metalness *= c.z
        }
        look.color = simd_clamp(look.color, .zero, .one)
        return look
    }
}
