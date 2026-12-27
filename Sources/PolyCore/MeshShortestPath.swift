import PolyGeometry
import simd

/// Selection in mesh-local coordinates. A fill is a topology corridor,
/// independent of metric weights, face stepping and checker intervals.
public struct MeshPathOptions: Sendable, Hashable {
    public enum Route: Int, Sendable, Hashable { case distance, fewestSteps, fill }
    public var route: Route
    public var faceStep: Bool
    public var selected, skipped, offset: Int

    public init(route: Route = .distance, faceStep: Bool = false,
                selected: Int = 1, skipped: Int = 0, offset: Int = 0) {
        self.route = route
        self.faceStep = faceStep
        self.selected = selected
        self.skipped = skipped
        self.offset = offset
    }
}

public extension MeshHandle {
    /// IDs follow the route starting at `from`. Fill produces sorted stable IDs.
    /// Both original endpoints stay selected under every checker pattern.
    func shortestPath(in domain: ComponentDomain, from start: UInt64, to end: UInt64,
                      options: MeshPathOptions = .init(), broker: ResourceBroker = .shared,
                      documentID: DocumentID? = nil) throws -> [UInt64] {
        try pathIDs(in: domain, from: start, to: end, options: options, broker: broker,
                    documentID: documentID, togglePair: false)
    }

    fileprivate func pathIDs(in domain: ComponentDomain, from start: UInt64, to end: UInt64,
                             options: MeshPathOptions, broker: ResourceBroker,
                             documentID: DocumentID?, togglePair: Bool) throws -> [UInt64] {
        guard options.route == .fill || ((1...1_000_000).contains(options.selected) &&
              (0...1_000_000).contains(options.skipped)) else {
            throw PolyCoreError.invalidOperation("Select 1–1000000 elements and skip 0–1000000 per repeat.")
        }
        let states: Int
        switch domain {
        case .vertex: states = vertexCount
        case .face: states = faceCount
        case .edge: states = options.route == .fill ? vertexCount : edgeCount * (options.faceStep ? 1 : 2)
        }
        let centers = options.route == .distance && (domain == .face || (domain == .edge && options.faceStep))
        let scratch = states * (options.route == .fill ? 16 : 112) + (centers ? faceCount * 24 : 0)
        let capacity = domain == .vertex ? vertexCount : (domain == .edge ? edgeCount : faceCount)
        let lease = try broker.acquire(.init(cpuScratchBytes: scratch + capacity * 24), documentID: documentID)
        defer { lease.release() }
        var result = PGIDList(ids: nil, count: 0)
        defer { pg_id_list_free(&result) }
        let status = pg_mesh_shortest_path(rawRef, MeshDomain(componentDomain: domain).pgDomain, start, end,
            options.route == .fewestSteps, options.faceStep, options.route == .fill, &result)
        switch status {
        case PG_OK: break
        case PG_ERR_EMPTY_RESULT:
            throw PolyCoreError.invalidOperation("The endpoints are disconnected. Select two elements in one island.")
        case PG_ERR_INVALID_ARGUMENT:
            throw PolyCoreError.invalidOperation("Choose two different endpoints from the current mesh domain.")
        default: throw PolyCoreError.invalidOperation("Shortest path failed (geometry error \(status.rawValue)).")
        }
        let ids = UnsafeBufferPointer(start: result.ids, count: result.count)
        // Toggle only a complete two-element route. Checker filtering can
        // leave two endpoints on a much longer route, which must stay selected.
        let pair = togglePair && ids.count == 2
        if options.route == .fill || options.skipped == 0 { return pair ? [] : Array(ids) }
        let period = options.selected + options.skipped
        let shift = (options.offset % period + period) % period
        if pair {
            if shift < options.skipped { return [start, end] }
            return shift == options.skipped ? [start] : []
        }
        return ids.enumerated().compactMap { index, id in
            // The first interior step starts with the skip interval.
            id == start || id == end || (index - 1 + shift) % period >= options.skipped ? id : nil
        }
    }
}

public extension SelectionState {
    /// Ignore empty cages. Reject ambiguous cages before publishing any change.
    mutating func selectShortestPath(in snapshot: DocumentSnapshot, options: MeshPathOptions = .init()) throws {
        guard mode == .edit, !selectedObjectIDs.isEmpty, totalComponentCount > 0 else {
            throw PolyCoreError.invalidOperation("In Edit Mode, select two vertices, two edges or two faces.")
        }
        var next = self
        for object in selectedObjectIDs {
            let group = components(for: object)
            let pair = group[domain]
            guard !pair.isEmpty else { continue }
            guard pair.count == 2,
                  let first = group.active.flatMap({ pair.contains($0) ? $0 : nil }) ?? pair.min(),
                  let last = pair.first(where: { $0 != first }),
                  let meshID = snapshot.objects[object]?.kind.meshData?.meshID,
                  let mesh = snapshot.meshes[meshID], snapshot.effectiveViewportVisible(objectID: object),
                  !snapshot.effectiveLocked(objectID: object) else {
                throw PolyCoreError.invalidOperation("Select exactly two endpoints per visible, unlocked mesh.")
            }
            let ids = try mesh.pathIDs(in: domain, from: first, to: last, options: options,
                                       broker: .shared, documentID: snapshot.documentID, togglePair: true)
            var result = MeshComponentSelection()
            result[domain] = Set(ids)
            result.active = ids.isEmpty ? nil : first
            next.setComponents(result, for: object)
        }
        self = next
    }
}

public enum SimilarityComparison: String, CaseIterable, Sendable {
    case equal, greater, less
}

/// Similarity uses the authored cage, before object transforms and modifiers.
public enum MeshSimilarity: String, CaseIterable, Sendable {
    case vertexValence, vertexFaces, vertexMask, edgeLength, edgeLengthSquared, edgeSeam, edgeSharp, edgeFaces
    case faceArea, facePerimeter, faceSides, faceMaterial, faceSmooth

    public var domain: ComponentDomain {
        switch self {
        case .vertexValence, .vertexFaces, .vertexMask: .vertex
        case .edgeLength, .edgeLengthSquared, .edgeSeam, .edgeSharp, .edgeFaces: .edge
        case .faceArea, .facePerimeter, .faceSides, .faceMaterial, .faceSmooth: .face
        }
    }

    public var title: String {
        switch self {
        case .vertexValence: "Connected Edge Count"
        case .vertexMask: "Sculpt Mask"
        case .edgeLength: "Edge Length"
        case .edgeLengthSquared: "Squared Edge Length (Blender)"
        case .edgeSeam: "UV Seam"
        case .edgeSharp: "Sharp Mark"
        case .vertexFaces, .edgeFaces: "Adjacent Face Count"
        case .faceArea: "Face Area"
        case .facePerimeter: "Face Perimeter"
        case .faceSides: "Side Count"
        case .faceMaterial: "Material Slot"
        case .faceSmooth: "Smooth Shading"
        }
    }

    public var supportsOrdering: Bool {
        switch self {
        case .edgeSeam, .edgeSharp, .faceMaterial, .faceSmooth: false
        default: true
        }
    }

    public var toleranceLabel: String? {
        switch self {
        case .edgeLength, .facePerimeter: "Tolerance (m)"
        case .faceArea, .edgeLengthSquared: "Tolerance (m²)"
        case .vertexMask: "Mask tolerance"
        default: nil
        }
    }
}

public extension MeshHandle {
    /// Return the union of matches for all seeds. Newly matched values are
    /// never used as additional references, so tolerance cannot drift.
    func similarComponents(to seeds: Set<UInt64>, by criterion: MeshSimilarity, tolerance: Double = 0,
                           comparison: SimilarityComparison = .equal,
                           broker: ResourceBroker = .shared, documentID: DocumentID? = nil) throws -> Set<UInt64> {
        guard comparison == .equal || criterion.supportsOrdering else {
            throw PolyCoreError.invalidOperation("Use Equal to match a mark or material slot.")
        }
        guard tolerance.isFinite, tolerance >= 0, criterion != .vertexMask || tolerance <= 1 else {
            throw PolyCoreError.invalidOperation("Use a finite, nonnegative tolerance. Mask tolerance cannot exceed 1.")
        }
        let capacity = switch criterion.domain {
        case .vertex: vertexCount
        case .edge: edgeCount
        case .face: faceCount
        }
        guard !seeds.isEmpty, seeds.count <= capacity else {
            throw PolyCoreError.invalidOperation("Select reference components on this mesh.")
        }
        let usesPositions = criterion == .edgeLength || criterion == .edgeLengthSquared ||
            criterion == .faceArea || criterion == .facePerimeter
        let counts = criterion == .vertexValence || criterion == .vertexFaces || criterion == .edgeFaces
        let scratch = capacity * 64 + seeds.count * 48 +
            (usesPositions ? vertexCount * 128 : (counts ? capacity * 48 : 0))
        let lease = try broker.acquire(.init(cpuScratchBytes: scratch), documentID: documentID)
        defer { lease.release() }

        var positions = [UInt64: SIMD3<Double>]()
        // New meshes generally have consecutive vertex IDs. Read those
        // positions directly and retain the lookup for sparse edited cages.
        let points = vertices, first = points.first?.id ?? 0
        let packed = usesPositions && points.enumerated().allSatisfy { $1.id &- first == UInt64($0) }
        if usesPositions && !packed {
            positions.reserveCapacity(vertexCount)
            for v in points { positions[v.id] = SIMD3(v.position.x, v.position.y, v.position.z) }
        }
        func point(_ id: UInt64) throws -> SIMD3<Double> {
            if packed && id &- first < UInt64(points.count) {
                let p = points[Int(id &- first)].position
                return SIMD3(p.x, p.y, p.z)
            }
            guard let p = positions[id] else { throw PolyCoreError.invalidOperation("Missing cage vertex.") }
            return p
        }
        var values = [(UInt64, Double)]()
        values.reserveCapacity(capacity)
        switch criterion {
        case .vertexValence:
            var count = [UInt64: Int]()
            count.reserveCapacity(vertexCount)
            for e in edges {
                count[e.v0, default: 0] += 1
                count[e.v1, default: 0] += 1
            }
            for v in vertices { values.append((v.id, Double(count[v.id, default: 0]))) }
        case .vertexFaces, .edgeFaces:
            var count = [UInt64: Int]()
            count.reserveCapacity(capacity)
            if criterion == .vertexFaces {
                for c in corners { count[c.vertexID, default: 0] += 1 }
                for v in vertices { values.append((v.id, Double(count[v.id, default: 0]))) }
            } else {
                for c in corners { count[c.edgeID, default: 0] += 1 }
                for e in edges { values.append((e.id, Double(count[e.id, default: 0]))) }
            }
        case .vertexMask:
            for v in vertices { values.append((v.id, Double(v.mask))) }
        case .edgeLength, .edgeLengthSquared:
            for e in edges {
                let delta = try point(e.v0) - point(e.v1)
                values.append((e.id, criterion == .edgeLength ? simd_length(delta) : simd_length_squared(delta)))
            }
        case .edgeSeam, .edgeSharp:
            let flag = UInt32(criterion == .edgeSeam ? PG_EDGE_SEAM.rawValue : PG_EDGE_SHARP.rawValue)
            for e in edges { values.append((e.id, Double(e.flags & flag))) }
        case .facePerimeter:
            let loops = corners
            for f in faces {
                let start = Int(f.cornerStart), end = start + Int(f.cornerCount)
                var previous = try point(loops[end - 1].vertexID)
                var perimeter = 0.0
                for i in start..<end {
                    let current = try point(loops[i].vertexID)
                    perimeter += simd_distance(previous, current)
                    previous = current
                }
                values.append((f.id, perimeter))
            }
        case .faceArea:
            // Vector area handles concave polygons. Center coordinates on the
            // first corner for stability when the mesh lies far from the origin.
            let loops = corners
            for f in faces {
                let start = Int(f.cornerStart)
                let origin = try point(loops[start].vertexID)
                var area = SIMD3<Double>.zero
                var previous = try point(loops[start + 1].vertexID) - origin
                for i in 2..<Int(f.cornerCount) {
                    let current = try point(loops[start + i].vertexID) - origin
                    area += simd_cross(previous, current)
                    previous = current
                }
                values.append((f.id, simd_length(area) * 0.5))
            }
        case .faceSides:
            for f in faces { values.append((f.id, Double(f.cornerCount))) }
        case .faceMaterial:
            for f in faces { values.append((f.id, Double(f.materialSlot))) }
        case .faceSmooth:
            for f in faces { values.append((f.id, Double(f.flags & UInt32(PG_FACE_SMOOTH.rawValue)))) }
        }

        var references = Set<Double>()
        var found = 0
        for (id, value) in values {
            guard value.isFinite else { throw PolyCoreError.invalidOperation("Nonfinite component measurement.") }
            if seeds.contains(id) { references.insert(value); found += 1 }
        }
        guard found == seeds.count else { throw PolyCoreError.invalidOperation("The reference selection changed.") }
        if comparison != .equal {
            // Matching ANY seed reduces to a single limit. Keep the seeds even
            // for count comparisons, which strictly exclude other equal counts.
            guard let limit = comparison == .greater ? references.min() : references.max() else {
                throw PolyCoreError.invalidOperation("Select a reference component.")
            }
            let continuous = criterion.toleranceLabel != nil
            var result = seeds
            result.reserveCapacity(capacity)
            for (id, value) in values {
                let delta = comparison == .greater ? value - limit : limit - value
                if continuous ? delta >= -tolerance : delta > 0 { result.insert(id) }
            }
            return result
        }
        var matches = Set<UInt64>()
        if tolerance == 0 || criterion.toleranceLabel == nil {
            for (id, value) in values where references.contains(value) { matches.insert(id) }
        } else {
            // Test only the two nearest seed values, even for large selections.
            let sorted = references.sorted()
            for (id, value) in values {
                var lo = 0, hi = sorted.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if sorted[mid] < value { lo = mid + 1 } else { hi = mid }
                }
                if (lo < sorted.count && sorted[lo] - value <= tolerance) ||
                   (lo > 0 && value - sorted[lo - 1] <= tolerance) { matches.insert(id) }
            }
        }
        return matches
    }
}

public extension SelectionState {
    /// Each edited object contributes its own references and local material slots.
    mutating func selectSimilar(in snapshot: DocumentSnapshot, by criterion: MeshSimilarity,
                                tolerance: Double = 0, comparison: SimilarityComparison = .equal) throws {
        guard mode == .edit, domain == criterion.domain, !selectedObjectIDs.isEmpty, totalComponentCount > 0 else {
            throw PolyCoreError.invalidOperation("Select reference components in the matching Edit mode domain.")
        }
        var next = self
        for object in selectedObjectIDs {
            let group = components(for: object)
            let seeds = group[domain]
            guard !seeds.isEmpty else { continue }
            guard let meshID = snapshot.objects[object]?.kind.meshData?.meshID, let mesh = snapshot.meshes[meshID],
                  snapshot.effectiveViewportVisible(objectID: object), !snapshot.effectiveLocked(objectID: object) else {
                throw PolyCoreError.invalidOperation("Select visible, unlocked meshes.")
            }
            var result = MeshComponentSelection()
            result[domain] = try mesh.similarComponents(to: seeds, by: criterion, tolerance: tolerance,
                                                       comparison: comparison, documentID: snapshot.documentID)
            result.active = group.active.flatMap { seeds.contains($0) ? $0 : nil } ?? seeds.min()
            next.setComponents(result, for: object)
        }
        next.dropHiddenComponents(in: snapshot)
        self = next
    }
}

public extension MeshHandle {
    /// Count topological steps within the selected island containing the active element.
    /// Unlike a path pattern, this can drop either endpoint and visit a branching region.
    func checkerDeselect(in domain: ComponentDomain, selected: Set<UInt64>, active: UInt64?,
                         keep: Int = 1, skip: Int = 1, offset: Int = 0,
                         broker: ResourceBroker = .shared) throws -> Set<UInt64> {
        guard (1...1_000_000).contains(keep), (1...1_000_000).contains(skip),
              let seed = active.flatMap({ selected.contains($0) ? $0 : nil }) ?? selected.min() else {
            throw PolyCoreError.invalidOperation("Select components and set Keep and Skip to 1–1,000,000.")
        }
        let scratch = selected.count * 384 + (domain == .face ? cornerCount : edgeCount) * 96
        let lease = try broker.acquire(.init(cpuScratchBytes: scratch))
        defer { lease.release() }
        let visible = visibleComponents()
        guard domain == .face || selected.allSatisfy({ containsComponent($0, in: domain) }),
              visible?[domain].isSuperset(of: selected) != false else {
            throw PolyCoreError.invalidOperation("Select visible elements of the current mesh.")
        }

        let period = keep + skip, shift = (offset % period + period) % period
        if domain == .face {
            // Index incident faces once. Sparse IDs from long edit histories
            // must never determine the size of an unbounded allocation.
            let dense = nextElementID <= UInt64(cornerCount * 4) ? Int(nextElementID) : 0
            let faces = self.faces, loops = corners
            var heads = Array(repeating: -1, count: dense)
            var sparse = [UInt64:Int]()
            var previous = Array(repeating: -1, count: loops.count)
            var owner = Array(repeating: -1, count: loops.count)
            var visited = Array(repeating: false, count: faces.count)
            var queue = [Int](), matched = 0
            for (index, f) in faces.enumerated() where selected.contains(f.id) {
                matched += 1
                if f.id == seed { queue.append(index); visited[index] = true }
                for i in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                    let edge = loops[i].edgeID
                    owner[i] = index
                    if edge < UInt64(dense) {
                        previous[i] = heads[Int(edge)]
                        heads[Int(edge)] = i
                    } else {
                        previous[i] = sparse.updateValue(i, forKey: edge) ?? -1
                    }
                }
            }
            guard matched == selected.count else { throw PolyCoreError.invalidOperation("Select current faces.") }
            var result = selected, start = 0, depth = 0
            while start < queue.count {
                let end = queue.count
                let drop = (depth + shift) % period < skip
                for j in start..<end {
                    let f = faces[queue[j]]
                    if drop { result.remove(f.id) }
                    for i in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                        let edge = loops[i].edgeID
                        var corner: Int
                        if edge < UInt64(dense) {
                            corner = heads[Int(edge)]
                            heads[Int(edge)] = -1
                        } else {
                            corner = sparse.removeValue(forKey: edge) ?? -1
                        }
                        while corner >= 0 {
                            let index = owner[corner]
                            if !visited[index] { visited[index] = true; queue.append(index) }
                            corner = previous[corner]
                        }
                    }
                }
                start = end
                depth += 1
            }
            return result
        }

        var neighbors = [UInt64:[UInt64]]()
        neighbors.reserveCapacity(selected.count)
        func connect(_ a: UInt64, _ b: UInt64) {
            neighbors[a, default: []].append(b)
            neighbors[b, default: []].append(a)
        }
        // Each vertex fan is consumed once, even at high-valence poles.
        var fans = [UInt64:[UInt64]]()
        let loops = corners
        if domain == .vertex {
            for e in edges where selected.contains(e.v0) && selected.contains(e.v1) && visible?.edges.contains(e.id) != false {
                connect(e.v0, e.v1)
            }
        } else {
            for e in edges where selected.contains(e.id) {
                fans[e.v0, default: []].append(e.id)
                fans[e.v1, default: []].append(e.id)
            }
            if let edge = findEdge(id: seed), fans[edge.v0]?.count == 1, fans[edge.v1]?.count == 1 {
                // A seed without a selected neighbor can start a parallel ring.
                fans.removeAll()
                for f in faces where f.cornerCount == 4 && f.flags & Self.hiddenBit == 0 {
                    for i in Int(f.cornerStart)..<(Int(f.cornerStart)+2) {
                        let a = loops[i].edgeID, b = loops[i+2].edgeID
                        if selected.contains(a), selected.contains(b) { connect(a,b) }
                    }
                }
            }
        }

        var result = selected, visited: Set<UInt64> = [seed], queue = [seed]
        var start = 0, depth = 0
        while start < queue.count {
            let end = queue.count
            let drop = (depth + shift) % period < skip
            for i in start..<end {
                let id = queue[i]
                if drop { result.remove(id) }
                if !fans.isEmpty, let edge = findEdge(id: id) {
                    for vertex in [edge.v0, edge.v1] {
                        for next in fans.removeValue(forKey: vertex) ?? [] where visited.insert(next).inserted {
                            queue.append(next)
                        }
                    }
                } else {
                    for next in neighbors[id] ?? [] where visited.insert(next).inserted { queue.append(next) }
                }
            }
            start = end
            depth += 1
        }
        return result
    }
}

public extension SelectionState {
    mutating func checkerDeselect(in scene: DocumentSnapshot, keep: Int = 1,
                                  skip: Int = 1, offset: Int = 0) throws {
        guard mode == .edit, componentCount(in: domain) > 0 else {
            throw PolyCoreError.invalidOperation("Select vertices, edges or faces in Edit mode.")
        }
        var next = self
        for object in selectedObjectIDs {
            let group = components(for: object)
            guard !group[domain].isEmpty else { continue }
            guard let id = scene.objects[object]?.kind.meshData?.meshID, let mesh = scene.meshes[id],
                  scene.geometrySources[id] == nil, !scene.effectiveLocked(objectID: object),
                  scene.effectiveViewportVisible(objectID: object) else {
                throw PolyCoreError.invalidOperation("Select visible, unlocked mesh objects.")
            }
            var picked = MeshComponentSelection()
            picked[domain] = try mesh.checkerDeselect(in: domain, selected: group[domain], active: group.active,
                                                     keep: keep, skip: skip, offset: offset)
            picked.active = group.active.flatMap { picked[domain].contains($0) ? $0 : nil }
            next.setComponents(picked, for: object)
        }
        self = next
    }
}

public extension MeshHandle {
    /// Grow across visible, manifold edges, testing the bend at each crossing.
    /// Seams and sharp marks do not change the geometric face normals.
    func linkedFlatFaces(from seeds: Set<UInt64>, angleDegrees: Double = 5,
                         broker: ResourceBroker = .shared) throws -> Set<UInt64> {
        guard !seeds.isEmpty, (0...180).contains(angleDegrees) else {
            throw PolyCoreError.invalidOperation("Select faces and enter an angle from 0 to 180 degrees.")
        }
        guard faceCount <= Int(Int32.max) else { throw PolyCoreError.invalidOperation("Reduce the face count.") }
        let dense = nextElementID <= UInt64(cornerCount * 4) ? Int(nextElementID) : 0
        let scratch = (dense == 0 ? edgeCount * 96 : dense * 8) + faceCount * 112
        let lease = try broker.acquire(.init(cpuScratchBytes: scratch))
        defer { lease.release() }
        let polygons = faces, loops = corners, points = vertices
        // Sparse IDs can be large following repeated edits. Bound the table by
        // current topology and use a dictionary on those cages.
        typealias Pair = SIMD2<Int32>
        let empty = Pair(repeating: -1)
        var table = Array(repeating: empty, count: dense)
        var sparse = [UInt64:Pair]()
        var queued = Array(repeating: false, count: polygons.count)
        var queue = [Int]()
        let hidden = UInt32(PG_FACE_SCULPT_HIDDEN.rawValue)
        for (i,f) in polygons.enumerated() {
            if queue.count < seeds.count, f.flags & hidden == 0, seeds.contains(f.id) {
                queue.append(i)
                queued[i] = true
            }
            for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                let edge = loops[j].edgeID
                var pair = edge < UInt64(dense) ? table[Int(edge)] : sparse[edge] ?? empty
                if pair.x == -1 { pair.x = Int32(i) }
                else if pair.y == -1 { pair.y = Int32(i) }
                else { pair.y = -2 } // Non-manifold
                if edge < UInt64(dense) { table[Int(edge)] = pair }
                else { sparse[edge] = pair }
            }
        }
        guard queue.count == seeds.count else {
            throw PolyCoreError.invalidOperation("Select visible faces of the current mesh.")
        }
        if angleDegrees == 0 { return seeds }
        let first = points.first?.id ?? 0
        let packed = points.enumerated().allSatisfy { $1.id &- first == UInt64($0) }
        func vertex(_ corner: Int) -> SIMD3<Double> {
            let id = loops[corner].vertexID
            let index = packed ? Int(id - first) : Int(pg_mesh_vertex_index(rawRef, id))
            let v = points[index].position
            return [v.x, v.y, v.z]
        }
        var normals = Array(repeating: SIMD3<Float>.zero, count: polygons.count)
        func normal(_ index: Int) -> SIMD3<Float> {
            if normals[index] != .zero { return normals[index] }
            let f = polygons[index]
            let start = Int(f.cornerStart)
            let origin = vertex(start)
            var previous = vertex(start + 1) - origin, area = SIMD3<Double>.zero
            for j in (start + 2)..<(start + Int(f.cornerCount)) {
                let current = vertex(j) - origin
                area += simd_cross(previous, current)
                previous = current
            }
            let length = simd_length(area)
            guard length > 0, length.isFinite else { return .zero }
            normals[index] = SIMD3<Float>(area / length)
            return normals[index]
        }
        // Blender compares with the cosine of the user angle stored in radians as a float.
        let limit = cos(Float(angleDegrees * .pi / 180))
        var cursor = 0
        while cursor < queue.count {
            let i = queue[cursor], f = polygons[i], a = normal(i)
            cursor += 1
            if a == .zero { continue }
            for j in Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount) {
                let edge = loops[j].edgeID
                let pair = edge < UInt64(dense) ? table[Int(edge)] : sparse[edge] ?? empty
                guard pair.y >= 0 else { continue }
                let other = Int(pair.x == Int32(i) ? pair.y : pair.x)
                guard !queued[other], polygons[other].flags & hidden == 0 else { continue }
                let b = normal(other)
                if b != .zero && simd_dot(a, b) > limit {
                    queued[other] = true
                    queue.append(other)
                }
            }
        }
        var result = Set<UInt64>(minimumCapacity: queue.count)
        for index in queue { result.insert(polygons[index].id) }
        return result
    }
}

public extension SelectionState {
    mutating func selectLinkedFlatFaces(in scene: DocumentSnapshot, angleDegrees: Double = 5) throws {
        guard mode == .edit, domain == .face, componentCount(in: .face) > 0 else {
            throw PolyCoreError.invalidOperation("Select faces in Edit mode.")
        }
        var next = self
        for object in selectedObjectIDs {
            var group = components(for: object)
            guard !group.faces.isEmpty else { continue }
            guard let id = scene.objects[object]?.kind.meshData?.meshID, let mesh = scene.meshes[id],
                  scene.geometrySources[id] == nil, !scene.effectiveLocked(objectID: object),
                  scene.effectiveViewportVisible(objectID: object) else {
                throw PolyCoreError.invalidOperation("Select visible, unlocked mesh objects.")
            }
            group.faces = try mesh.linkedFlatFaces(from: group.faces, angleDegrees: angleDegrees)
            group.active = group.active.flatMap { group.faces.contains($0) ? $0 : nil } ?? group.faces.min()
            next.setComponents(group, for: object)
        }
        self = next
    }
}

public enum VertexSide: String, CaseIterable, Sendable {
    case positive = "POS", negative = "NEG", aligned = "ALIGN"
}

public extension SelectionState {
    /// Blender's local Side of Active. Extend using each participating cage's
    /// active vertex, independent of transforms and of other cages' ID spaces.
    mutating func selectSideOfActive(in scene: DocumentSnapshot, axis: Int, side: VertexSide,
                                     threshold: Double = 0.0001, broker: ResourceBroker = .shared) throws {
        guard mode == .edit, domain == .vertex, componentCount(in: .vertex) > 0,
              (0...2).contains(axis), (0.000001...50).contains(threshold) else {
            throw PolyCoreError.invalidOperation("Select an active vertex and use a threshold from 0.000001 to 50.")
        }
        var next = self
        for object in selectedObjectIDs {
            var group = components(for: object)
            guard !group.vertices.isEmpty else { continue }
            guard let active = group.active, group.vertices.contains(active),
                  let id = scene.objects[object]?.kind.meshData?.meshID, let mesh = scene.meshes[id],
                  scene.geometrySources[id] == nil, !scene.effectiveLocked(objectID: object),
                  scene.effectiveViewportVisible(objectID: object),
                  let origin = mesh.vertices.first(where: { $0.id == active }) else {
                throw PolyCoreError.invalidOperation("Pick an active vertex on each visible, unlocked mesh.")
            }
            let scratch = mesh.vertexCount * 64 + (mesh.hasHiddenFaces ? mesh.cornerCount * 96 : 0)
            let lease = try broker.acquire(.init(cpuScratchBytes: scratch), documentID: scene.documentID)
            defer { lease.release() }
            let shown = scene.sculpts[id] == nil ? mesh.visibleComponents()?.vertices : nil
            let reference = SIMD3<Double>(pgVec3d: origin.position)[axis]
            let seeds = group.vertices
            var found = 0
            for vertex in mesh.vertices where shown?.contains(vertex.id) != false {
                if seeds.contains(vertex.id) { found += 1; continue }
                let delta = SIMD3<Double>(pgVec3d: vertex.position)[axis] - reference
                let include = switch side {
                case .positive: delta > -threshold
                case .negative: delta < threshold
                case .aligned: abs(delta) < threshold
                }
                if include { group.vertices.insert(vertex.id) }
            }
            guard found == seeds.count else {
                throw PolyCoreError.invalidOperation("Select visible vertices of the current mesh.")
            }
            next.setComponents(group, for: object)
        }
        self = next
    }
}
