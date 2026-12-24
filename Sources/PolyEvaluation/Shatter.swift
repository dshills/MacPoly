import Foundation
import PolyCore
import PolyGeometry
import simd

/// How an object breaks.
public struct ShatterSettings: Hashable, Sendable {
    /// From 2 to 500.
    public var pieces: Int
    public var seed: UInt64
    /// World space. Pieces get smaller toward this point. Nil breaks evenly.
    public var focus: SIMD3<Double>?
    /// From 0, even, to 1, most of the pieces at the focus.
    public var focusStrength: Double
    /// For the broken faces. Nil makes a new material.
    public var insideMaterial: MaterialID?
    /// Holds the pieces together until something hits them.
    public var holds: Bool
    /// N/m². See `ShatterGroup.strength`. A block a metre high presses on its foot with about 10,000.
    public var strength: Double
    /// Kilograms of all pieces together. Nil keeps a mass that someone gave the object, or else weighs it by its size.
    public var mass: Double?

    public init(pieces: Int = 20, seed: UInt64 = 1, focus: SIMD3<Double>? = nil, focusStrength: Double = 0.7, insideMaterial: MaterialID? = nil,
                holds: Bool = true, strength: Double = ShatterGroup.defaultStrength, mass: Double? = nil) {
        self.pieces = pieces
        self.seed = seed
        self.focus = focus
        self.focusStrength = focusStrength
        self.insideMaterial = insideMaterial
        self.holds = holds
        self.strength = strength
        self.mass = mass
    }
}

public enum Shatter {
    /// Everything `DocumentCommand.shatter` needs. Runs synchronously and stops when its task is cancelled.
    ///
    /// The object breaks as it looks at the first physics frame, with its modifiers applied. Loose parts of a cell become
    /// pieces of their own, so that there may be a few more pieces than asked for.
    public static func result(_ snapshot: DocumentSnapshot, object id: ObjectID, settings: ShatterSettings = .init()) throws -> ShatterResult {
        guard let object = snapshot.objects[id] else { throw PolyCoreError.objectNotFound(id) }
        func fail(_ message: String) -> PolyCoreError { .invalidOperation("‘\(object.name)’ " + message) }
        guard let data = object.kind.meshData, let base = snapshot.meshes[data.meshID] else { throw fail("has no mesh. Choose a mesh object to shatter.") }
        guard !snapshot.effectiveLocked(objectID: id) else { throw fail("is locked. Unlock it, then shatter it.") }
        guard ShatterGroup.pieceRange.contains(settings.pieces) else { throw PolyCoreError.invalidOperation("Choose from 2 to 500 pieces.") }
        guard settings.focus?.isFinite ?? true, (0...1).contains(settings.focusStrength) else {
            throw PolyCoreError.invalidOperation("Pick a point on the object, and a focus from 0 to 1.")
        }
        guard ShatterGroup.strengthRange.contains(settings.strength) else {
            throw PolyCoreError.invalidOperation("Strength must be from 0 to 1,000,000,000,000 N/m².")
        }
        if let mass = settings.mass, !ObjectPhysics.massRange.contains(mass) { throw PolyCoreError.invalidOperation("Mass must be from 0.0001 to 1,000,000,000 kg.") }
        if let material = settings.insideMaterial, snapshot.materials[material] == nil { throw PolyCoreError.materialNotFound(material) }

        // Where it is and what it looks like when physics starts.
        let setup = PhysicsSetup(snapshot, sourceClipID: PhysicsSetup.sourceClipID(nil, in: snapshot)), tick = setup.tick(setup.world.startFrame)
        var sampler = PhysicsSampler(setup.trimmed(to: setup.closure([id], following: setup.holders)), clipID: setup.source?.id)
        guard let world = try sampler.sample(tick).worlds[id], world.isFinite else { throw fail("has no valid place. Reset its transform.") }
        var mesh = base
        if !PhysicsShapeReader.isPlain(object, in: snapshot) {
            let clipID = setup.source?.id
            guard let shown = try abandonable({ PhysicsShapeReader.evaluated([id], in: snapshot, clipID: clipID, tick: tick)[id] }) else {
                throw fail("has no mesh after its modifiers. Repair them, or realize its copies.")
            }
            mesh = shown
        }
        try Task.checkCancellation()
        // Areas, volumes and the way pieces are spread all count in metres, so the cuts are made in the world.
        let local = mesh
        guard let placed = try abandonable({ try? local.applyTransform(world).get().mesh }) else {
            throw fail("cannot be shattered with its scale. Reset the scale, or repair the mesh.")
        }
        mesh = placed
        let slots = max(data.materialSlots.count, (mesh.faces.map(\.materialSlot).max().map(Int.init) ?? 0) + 1)
        let seeds: [SIMD3<Double>]
        var hasInside = true
        do {
            seeds = try ShatterSeeds(mesh).seeds(settings)
        } catch is ShatterSeeds.NoInside {
            // The kernel knows the reason. Any two points inside the bounds make it tell.
            let bounds = mesh.bounds, middle = (bounds.min + bounds.max) / 2
            seeds = [middle, middle + (bounds.max - middle) * 0.5]
            hasInside = false
        }
        let (cut, bonds) = try pieces(of: mesh, seeds: seeds, insideSlot: UInt32(slots))
        guard hasInside else { throw fail("has almost no inside to break. Give it a thickness with the Solidify modifier.") }
        try Task.checkCancellation()

        let placement = snapshot.placementTransform(for: object.collectionID)?.matrix ?? matrix_identity_double4x4
        let inverse = placement.inverse
        guard inverse.isFinite else { throw fail("is in a collection without size. Reset the placement of the collection.") }
        var turn = inverse
        turn.columns.3 = SIMD4(0, 0, 0, 1)
        // Every piece turns about its own middle. Volumes are measured there too, or a small object far away gets them wrong.
        var centers = [SIMD3<Double>](), moved = [MeshHandle](), volumes = [Double]()
        let growth = abs(simd_determinant(turn))
        for piece in cut {
            try Task.checkCancellation()
            let center = Self.middle(of: piece)
            var move = matrix_identity_double4x4
            move.columns.3 = SIMD4(-center, 1)
            guard case .success(let own) = piece.applyTransform(turn * move) else { throw fail("broke into a piece too small to keep. Use fewer pieces.") }
            centers.append(center)
            moved.append(own.mesh)
            volumes.append(abs(own.mesh.signedVolume) / growth)
        }
        let total = volumes.reduce(0, +)
        guard total > 0, total.isFinite else { throw fail("is too small to shatter. Scale it up.") }
        let old = object.physics.flatMap { $0.isEnabled && $0.kind != .obstacle ? $0 : nil }
        let mass = settings.mass ?? ShatterWeight.given(object) ?? ShatterWeight.mass(volume: total), middle = Self.middle(of: mesh)
        var inside: MaterialResource?
        if settings.insideMaterial == nil {
            let outside = data.materialSlots.lazy.compactMap { $0 }.first.flatMap { snapshot.materials[$0] }
            var color = outside?.baseColorFactor ?? SIMD4(0.5, 0.5, 0.5, 1)
            color = SIMD4(color.x * 0.8, color.y * 0.8, color.z * 0.8, 1)
            inside = MaterialResource(name: object.name + " Inside", baseColorFactor: color, roughnessFactor: 0.9)
        }
        let materials = data.materialSlots + Array(repeating: nil, count: slots - data.materialSlots.count) + [settings.insideMaterial ?? inside?.id]

        var objects = [SceneObject](), meshes = [MeshHandle]()
        for (index, center) in centers.enumerated() {
            try Task.checkCancellation()
            let own = moved[index].clone(withNewID: MeshID())
            var physics = ObjectPhysics(kind: .rigid, mass: simd_clamp(mass * volumes[index] / total, ObjectPhysics.massRange.lowerBound, ObjectPhysics.massRange.upperBound))
            if let old = object.physics {
                (physics.friction, physics.bounce, physics.collisionGroups) = (old.friction, old.bounce, old.collisionGroups)
            }
            if let old {
                (physics.linearDamping, physics.angularDamping, physics.releaseFrame) = (old.linearDamping, old.angularDamping, old.releaseFrame)
                (physics.velocity, physics.angularVelocity) = (old.velocity + simd_cross(old.angularVelocity, center - middle), old.angularVelocity)
            }
            // What stood still waits for a touch. What was about to fall falls as one, and breaks where it lands.
            physics.startsAsleep = settings.holds && old?.startsAsleep ?? true
            let place = inverse * SIMD4(center, 1)
            meshes.append(own)
            objects.append(SceneObject(name: "\(object.name) Piece \(index + 1)", collectionID: object.collectionID,
                                       transform: Transform(translation: SIMD3(place.x, place.y, place.z), rotation: .identity, scale: .one),
                                       kind: .mesh(MeshObjectData(meshID: own.meshID, materialSlots: materials)), physics: physics))
        }
        let group = settings.holds && !bonds.isEmpty ? ShatterGroup(original: id, bonds: bonds.map {
            .init(a: objects[$0.0].id, b: objects[$0.1].id, area: $0.2)
        }, strength: settings.strength, sizeFactor: ShatterWeight.sizeFactor(mass: mass, volume: total)) : nil
        return ShatterResult(original: id, pieces: objects, meshes: meshes, group: group, insideMaterial: inside)
    }

    /// The semaphore orders the write before the read.
    private final class Outcome<Value>: @unchecked Sendable { var value: Result<Value, any Error>? }

    /// Runs work that cannot be stopped on a thread of its own. When the task is cancelled, nobody waits for it any longer.
    private static func abandonable<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) throws -> Value {
        let outcome = Outcome<Value>(), done = DispatchSemaphore(value: 0)
        let thread = Thread {
            outcome.value = Result { try work() }
            done.signal()
        }
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
        while done.wait(timeout: .now() + .milliseconds(20)) == .timedOut { try Task.checkCancellation() }
        return try outcome.value!.get()
    }

    /// The centre of mass of a closed mesh.
    private static func middle(of mesh: MeshHandle) -> SIMD3<Double> {
        defer { withExtendedLifetime(mesh) {} }
        let bounds = mesh.bounds, origin = (bounds.min + bounds.max) / 2, corners = mesh.corners
        var places = [UInt64: SIMD3<Double>](minimumCapacity: mesh.vertexCount)
        for vertex in mesh.vertices { places[vertex.id] = SIMD3(pgVec3d: vertex.position) - origin }
        var volume = 0.0, sum = SIMD3<Double>.zero
        for face in mesh.faces where face.cornerCount > 2 {
            let start = Int(face.cornerStart), a = places[corners[start].vertexID] ?? .zero
            for k in 1..<Int(face.cornerCount) - 1 {
                let b = places[corners[start + k].vertexID] ?? .zero, c = places[corners[start + k + 1].vertexID] ?? .zero
                let part = simd_dot(a, simd_cross(b, c))
                volume += part
                sum += (a + b + c) * (part / 4)
            }
        }
        guard volume > 0 else { return origin }
        let middle = sum / volume, half = (bounds.max - bounds.min) / 2
        return origin + simd_clamp(middle, -half, half)
    }

    /// Cuts a closed mesh into the cells around `seeds`, in its local space. Cells that miss the mesh give no piece, and cells
    /// that cut off several loose parts give several. hold two indices into `meshes` and the area the two pieces share.
    public static func pieces(of mesh: MeshHandle, seeds: [SIMD3<Double>], insideSlot: UInt32) throws
        -> (meshes: [MeshHandle], bonds: [(Int, Int, Double)]) {
        guard ShatterGroup.pieceRange.contains(seeds.count), seeds.allSatisfy(\.isFinite) else {
            throw PolyCoreError.invalidOperation("Choose from 2 to 500 pieces.")
        }
        var pieces = PGShatterPieceList(items: nil, count: 0), bonds = PGShatterBondList(items: nil, count: 0)
        var diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagnostics); pg_shatter_bonds_free(&bonds); pg_shatter_pieces_free(&pieces) }
        let points = seeds.map { PGVec3d(x: $0.x, y: $0.y, z: $0.z) }
        let status = pg_mesh_shatter(mesh.rawRef, points, points.count, insideSlot, { _ in !Task.isCancelled }, nil, &pieces, &bonds, &diagnostics)
        if status == PG_ERR_CANCELLED { throw CancellationError() }
        guard status == PG_OK else {
            var message = "This mesh could not be shattered. Repair it, or use another number of pieces."
            if diagnostics.count > 0, let first = diagnostics.items?.pointee {
                message = withUnsafeBytes(of: first.message) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            }
            throw PolyCoreError.invalidOperation(message)
        }
        let meshes = UnsafeBufferPointer(start: pieces.items, count: pieces.count).compactMap { ref -> MeshHandle? in
            guard let ref else { return nil }
            // The list keeps its own claim until it is freed.
            pg_mesh_retain(ref)
            return MeshHandle(takingOwnership: ref)
        }
        return (meshes, UnsafeBufferPointer(start: bonds.items, count: bonds.count).map { (Int($0.a), Int($0.b), $0.area) })
    }
}

// MARK: - Where pieces go

/// Spreads the middles of pieces through the inside of a mesh. The same settings always give the same places.
struct ShatterSeeds {
    struct NoInside: Error {}

    private var triangles = [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)]()
    /// Shares of the shadow up to and including each triangle, along the axis with the largest shadow.
    private var shadow = [Double]()
    private var cells = [[Int32]]()
    private var side = 1
    private var lower = SIMD3<Double>.zero
    private var size = SIMD3<Double>.one
    /// Turns the axis of the columns to Z.
    private let axis: Int

    private static func turned(_ p: SIMD3<Double>, _ axis: Int) -> SIMD3<Double> { axis == 2 ? p : axis == 0 ? [p.y, p.z, p.x] : [p.z, p.x, p.y] }
    private static func back(_ p: SIMD3<Double>, _ axis: Int) -> SIMD3<Double> { axis == 2 ? p : axis == 0 ? [p.z, p.x, p.y] : [p.y, p.z, p.x] }

    init(_ mesh: MeshHandle) throws {
        defer { withExtendedLifetime(mesh) {} }
        var indices = [UInt64: Int](minimumCapacity: mesh.vertexCount)
        for (index, vertex) in mesh.vertices.enumerated() { indices[vertex.id] = index }
        let points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }, corners = mesh.corners
        var all = [(Int, Int, Int)](), reach = SIMD3<Double>.zero
        for (index, face) in mesh.faces.enumerated() where face.cornerCount > 2 {
            if index % 1024 == 0 { try Task.checkCancellation() }
            let ring = (0..<Int(face.cornerCount)).compactMap { indices[corners[Int(face.cornerStart) + $0].vertexID] }
            guard ring.count > 2 else { continue }
            for k in 1..<ring.count - 1 {
                all.append((ring[0], ring[k], ring[k + 1]))
                reach += simd_abs(simd_cross(points[ring[k]] - points[ring[0]], points[ring[k + 1]] - points[ring[0]]))
            }
        }
        // Where two are as good as equal, as on a ball, rounding must not decide.
        axis = reach.x > 1.0001 * max(reach.y, reach.z) ? 0 : reach.y > 1.0001 * reach.z ? 1 : 2
        guard !all.isEmpty, all.count <= ShatterGroup.maximumTriangles else { throw NoInside() }
        let places = points.map { Self.turned($0, axis) }
        lower = places.reduce(places[0], simd_min)
        size = simd_max(places.reduce(places[0], simd_max) - lower, .init(repeating: 1e-12))
        side = min(256, max(1, Int(Double(all.count).squareRoot())))
        cells = Array(repeating: [], count: side * side)
        var sum = 0.0
        for (index, (a, b, c)) in all.enumerated() {
            if index % 1024 == 0 { try Task.checkCancellation() }
            let (a, b, c) = (places[a], places[b], places[c])
            let area = abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x))
            sum += area
            triangles.append((a, b, c))
            shadow.append(sum)
            guard area > 0 else { continue }
            let from = cell(simd_min(simd_min(a, b), c)), to = cell(simd_max(simd_max(a, b), c))
            for y in from.1...to.1 { for x in from.0...to.0 { cells[y * side + x].append(Int32(triangles.count - 1)) } }
        }
        guard sum > 0 else { throw NoInside() }
    }

    private func cell(_ p: SIMD3<Double>) -> (Int, Int) {
        func index(_ x: Double) -> Int { min(max(Int(x * Double(side)), 0), side - 1) }
        return (index((p.x - lower.x) / size.x), index((p.y - lower.y) / size.y))
    }

    /// Stretches of a column that lie inside. Shells that overlap count once.
    private func inside(_ x: Double, _ y: Double) -> (stretches: [(Double, Double)], count: Int)? {
        let (column, row) = cell([x, y, 0])
        var hits = [(Double, Int)]()
        for index in cells[row * side + column] {
            let (a, b, c) = triangles[Int(index)]
            let u = (b.x - x) * (c.y - y) - (b.y - y) * (c.x - x), v = (c.x - x) * (a.y - y) - (c.y - y) * (a.x - x)
            let w = (a.x - x) * (b.y - y) - (a.y - y) * (b.x - x)
            guard (u > 0) == (v > 0), (u > 0) == (w > 0), u + v + w != 0 else { continue }
            // Seen from above, the top of the solid runs counterclockwise.
            hits.append(((a.z * u + b.z * v + c.z * w) / (u + v + w), u + v + w > 0 ? -1 : 1))
        }
        hits.sort { $0.0 < $1.0 }
        var depth = 0, start = 0.0, result = [(Double, Double)]()
        for (z, step) in hits {
            if depth == 0, step > 0 { start = z }
            depth += step
            if depth == 0, step < 0 { result.append((start, z)) }
        }
        return depth == 0 && !result.isEmpty ? (result, hits.count) : nil
    }

    func seeds(_ settings: ShatterSettings) throws -> [SIMD3<Double>] {
        var random = Random(state: settings.seed &* 0x9e37_79b9_7f4a_7c15 ^ 0x5bf0_3635)
        let wanted = settings.pieces, focus = settings.focus.map { Self.turned($0, axis) }, near = 0.12 * simd_length(size)
        // Many points spread evenly through the inside. Each has the share of the volume it stands for.
        var points = [SIMD3<Double>](), weights = [Double]()
        let count = min(max(40 * wanted, 2000), 16_000)
        for attempt in 0..<4 * count where points.count < count {
            if attempt % 256 == 0 { try Task.checkCancellation() }
            let place = random.next() * shadow.last!
            var low = 0, high = shadow.count - 1
            while low < high { let mid = (low + high) / 2; if shadow[mid] > place { high = mid } else { low = mid + 1 } }
            let (a, b, c) = triangles[low]
            var u = random.next(), v = random.next(), w = random.next()
            if u + v > 1 { (u, v) = (1 - u, 1 - v) }
            let p = a + (b - a) * u + (c - a) * v
            guard let found = inside(p.x, p.y) else { continue }
            let length = found.stretches.reduce(0) { $0 + $1.1 - $1.0 }
            guard length > 0 else { continue }
            w *= length
            var z = found.stretches.last!.1
            for (from, to) in found.stretches { if w <= to - from { z = from + w; break } else { w -= to - from } }
            var weight = length / Double(found.count)
            if let focus { weight *= pow(1 + simd_distance([p.x, p.y, z], focus) / near, -6 * settings.focusStrength) }
            points.append([p.x, p.y, z])
            weights.append(weight)
        }
        guard points.count >= wanted, weights.contains(where: { $0 > 0 }) else { throw NoInside() }

        // Pick by weight, never the same point twice, then move each to the middle of what is closest to it.
        var chosen = [SIMD3<Double>](), left = weights
        for _ in 0..<wanted {
            var place = random.next() * left.reduce(0, +), pick = left.lastIndex { $0 > 0 }
            for index in left.indices where left[index] > 0 { place -= left[index]; if place <= 0 { pick = index; break } }
            guard let pick else { break }
            left[pick] = 0
            chosen.append(points[pick])
        }
        for _ in 0..<2 {
            try Task.checkCancellation()
            var sums = [SIMD4<Double>](repeating: .zero, count: chosen.count)
            for (index, point) in points.enumerated() {
                if index % 256 == 0 { try Task.checkCancellation() }
                var best = 0, least = Double.infinity
                for (k, seed) in chosen.enumerated() {
                    let distance = simd_distance_squared(point, seed)
                    if distance < least { (best, least) = (k, distance) }
                }
                sums[best] += SIMD4(point, 1) * weights[index]
            }
            for k in chosen.indices where sums[k].w > 0 { chosen[k] = SIMD3(sums[k].x, sums[k].y, sums[k].z) / sums[k].w }
        }
        return chosen.map { Self.back($0, axis) }
    }

    private struct Random {
        var state: UInt64
        /// From 0 up to 1.
        mutating func next() -> Double {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
            z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return Double((z ^ (z >> 31)) >> 11) * 0x1p-53
        }
    }
}
