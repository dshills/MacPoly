import Foundation
import PolyGeometry
import simd

// Hand-drawn retopology: a light quad cage built on the surface of a dense object.
// All positions are in the cage's local space. Nothing here touches the document
// or the screen, apart from `QuadDrawView`, which knows how points project.

/// One finished edit. Applying it gives the next cage, or throws and changes nothing.
public enum QuadDrawAction: Sendable, Equatable {
    /// The end of an edge that is being pulled out.
    public enum End: Sendable, Equatable {
        case new(SIMD3<Double>)
        case weld(UInt64)
    }

    case place(SIMD3<Double>)
    case fill([UInt64])
    /// A new face on boundary edge `from`-`to`, listed in the new face's winding.
    case extend(from: UInt64, to: UInt64, ends: [End])
    case move(UInt64, to: SIMD3<Double>)
    case weld(UInt64, into: UInt64)
    case deletePoint(UInt64)
    case deleteFace(UInt64)

    public var label: String {
        switch self {
        case .place: "Place Point"
        case .fill: "Fill Quad"
        case .extend: "Extend Edge"
        case .move: "Move Point"
        case .weld: "Weld Point"
        case .deletePoint: "Delete Point"
        case .deleteFace: "Delete Face"
        }
    }

    public func apply(to mesh: MeshHandle) throws -> MeshHandle {
        switch self {
        case .place(let point): return try mesh.addingPolygons(points: [point])
        case .fill(let ids): return try mesh.addingPolygons(faces: [ids])
        case .extend(let from, let to, let ends):
            guard ends.count == 2 else { throw PolyCoreError.invalidOperation("Extending an edge needs two end points.") }
            var points: [SIMD3<Double>] = [], face = [from, to]
            var nextID = mesh.nextElementID
            for end in [ends[1], ends[0]] {
                switch end {
                case .new(let point):
                    // The last usable ID must still leave room for the next-ID counter.
                    guard nextID < UInt64.max else {
                        throw PolyCoreError.invalidOperation("The mesh has no room for another point.")
                    }
                    face.append(nextID)
                    nextID += 1
                    points.append(point)
                case .weld(let id): face.append(id)
                }
            }
            return try mesh.addingPolygons(points: points, faces: [face])
        case .move(let id, let point):
            guard mesh.findVertex(id: id) != nil else { throw PolyCoreError.invalidOperation("The point no longer exists.") }
            return try mesh.rebuildingWithPositions(mesh.vertices.map { $0.id == id ? point : SIMD3(pgVec3d: $0.position) }).get()
        case .weld(let id, let target):
            return try mesh.mergeVertices(vertexIDs: [target, id], toActive: true, activeVertexID: target).get().mesh
        case .deletePoint(let id): return try mesh.deleteElements(domain: .vertex, elementIDs: [id]).get().mesh
        case .deleteFace(let id): return try mesh.deleteElements(domain: .face, elementIDs: [id]).get().mesh
        }
    }
}

public extension MeshHandle {
    /// Add loose points and faces. New points get the IDs `nextElementID`, `nextElementID + 1`...
    func addingPolygons(points: [SIMD3<Double>] = [], faces: [[UInt64]] = []) throws -> MeshHandle {
        var output: PGMeshRef?, diagnostics = PGDiagnosticList()
        defer { pg_diagnostic_list_free(&diagnostics) }
        let status = withExtendedLifetime(self) {
            points.map(\.pgVec3d).withUnsafeBufferPointer { points in
                faces.map { UInt32($0.count) }.withUnsafeBufferPointer { sizes in
                    faces.flatMap { $0 }.withUnsafeBufferPointer { ids in
                        pg_mesh_add_polygons(rawRef, points.baseAddress, points.count, sizes.baseAddress, ids.baseAddress,
                                             sizes.count, &output, &diagnostics)
                    }
                }
            }
        }
        guard status == PG_OK, let output else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics), fallback: "The face does not fit here")
        }
        return MeshHandle(takingOwnership: output)
    }
}

/// Read-only topology of a cage, with the rules for what may join what.
public struct QuadDrawCage: Sendable {
    public struct Edge: Sendable { public let id: UInt64, a: UInt64, b: UInt64 }

    public let mesh: MeshHandle
    public let points: [UInt64: SIMD3<Double>]
    /// Sorted by ID, so equal distances always resolve the same way.
    public let ids: [UInt64]
    /// Edges with one face, listed in that face's winding.
    public let boundary: [Edge]
    public let edges: [Edge]
    public let faces: [UInt64: [UInt64]]
    private let wound: Set<SIMD2<UInt64>>
    private let facesAt: [UInt64: Int]
    private let open: Set<UInt64>

    public init(_ mesh: MeshHandle) {
        self.mesh = mesh
        var points: [UInt64: SIMD3<Double>] = [:], faces: [UInt64: [UInt64]] = [:]
        var wound = Set<SIMD2<UInt64>>(), facesAt: [UInt64: Int] = [:]
        for v in mesh.vertices { points[v.id] = SIMD3(pgVec3d: v.position) }
        let corners = mesh.corners
        for face in mesh.faces {
            let loop = (0..<Int(face.cornerCount)).map { corners[Int(face.cornerStart) + $0].vertexID }
            faces[face.id] = loop
            for (i, v) in loop.enumerated() {
                wound.insert(SIMD2(v, loop[(i + 1) % loop.count]))
                facesAt[v, default: 0] += 1
            }
        }
        var boundary: [Edge] = [], open = Set<UInt64>()
        for edge in mesh.edges {
            let forward = wound.contains(SIMD2(edge.v0, edge.v1)), back = wound.contains(SIMD2(edge.v1, edge.v0))
            guard forward != back else { continue }
            boundary.append(forward ? Edge(id: edge.id, a: edge.v0, b: edge.v1) : Edge(id: edge.id, a: edge.v1, b: edge.v0))
            open.formUnion([edge.v0, edge.v1])
        }
        self.points = points
        ids = points.keys.sorted()
        edges = mesh.edges.map { Edge(id: $0.id, a: $0.v0, b: $0.v1) }
        self.boundary = boundary
        self.faces = faces
        self.wound = wound
        self.facesAt = facesAt
        self.open = open
    }

    /// Loose points and border points can take another face.
    public func canGrow(_ id: UInt64) -> Bool { points[id] != nil && (facesAt[id] == nil || open.contains(id)) }

    /// Would this loop keep the cage manifold? Nil marks a point that is still to be made.
    public func accepts(_ loop: [UInt64?]) -> Bool {
        let known = loop.compactMap { $0 }
        guard loop.count >= 3, Set(known).count == known.count, known.allSatisfy(canGrow) else { return false }
        func side(_ i: Int) -> SIMD2<UInt64>? {
            guard let a = loop[i], let b = loop[(i + 1) % loop.count] else { return nil }
            return SIMD2(a, b)
        }
        for i in loop.indices {
            if let s = side(i), wound.contains(s) { return false }
            // Faces may not touch at a single point, so share a side with those already there.
            guard let v = loop[i], facesAt[v] != nil else { continue }
            let joined = [side(i), side((i + loop.count - 1) % loop.count)].contains {
                $0.map { wound.contains(SIMD2($0.y, $0.x)) } ?? false
            }
            if !joined { return false }
        }
        return true
    }

    func sharedSides(_ loop: [UInt64]) -> Int {
        loop.indices.filter { wound.contains(SIMD2(loop[($0 + 1) % loop.count], loop[$0])) }.count
    }

    func shareFace(_ a: UInt64, _ b: UInt64) -> Bool { faces.values.contains { $0.contains(a) && $0.contains(b) } }
}

/// How cage space appears on screen. Screen points have a top-left origin.
public struct QuadDrawView: Sendable {
    public let viewport: SIMD2<Double>
    private let matrix: simd_double4x4, inverse: simd_double4x4

    public init(viewProjection: simd_double4x4, cageToWorld: simd_double4x4 = matrix_identity_double4x4, viewport: SIMD2<Double>) {
        matrix = viewProjection * cageToWorld
        inverse = matrix.inverse
        self.viewport = viewport
    }

    public func screen(_ point: SIMD3<Double>) -> SIMD2<Double>? {
        CameraMath.project(worldPoint: point, viewProjection: matrix, viewportSize: viewport).map { SIMD2($0.x, $0.y) }
    }

    public func ray(_ point: SIMD2<Double>) -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
        CameraMath.screenRay(screenPoint: point, inverseViewProjection: inverse, viewportSize: viewport)
    }

    /// Lift a point toward the eye so that lines on the surface are not hidden by it.
    public func lifted(_ point: SIMD3<Double>, by distance: Double) -> SIMD3<Double> {
        guard let at = screen(point), let ray = ray(at) else { return point }
        return point - ray.direction * distance
    }
}

/// The dense object being traced, in cage space.
public struct QuadDrawSurface: Sendable {
    public let index: MeshSurfaceIndex
    /// Slack for calling a cage point visible although it sits slightly under the surface.
    public let tolerance: Double

    public init(_ target: MeshHandle, targetToCage: simd_double4x4 = matrix_identity_double4x4) throws {
        guard target.faceCount > 0 else { throw PolyCoreError.invalidOperation("Choose a target object with faces.") }
        index = try target.makeSurfaceIndex(targetToSource: targetToCage).get()
        let size = target.bounds.max - target.bounds.min
        let scale = pow(abs(targetToCage.determinant), 1.0 / 3)
        tolerance = 0.005 * simd_length(size) * (scale > 0 ? scale : 1)
    }

    public func hit(_ screen: SIMD2<Double>, in view: QuadDrawView) -> SurfaceHit? {
        view.ray(screen).flatMap { index.raycast(origin: $0.origin, direction: $0.direction) }
    }

    public func shows(_ point: SIMD3<Double>, in view: QuadDrawView, slack: Double = 1) -> Bool {
        guard let at = view.screen(point), let ray = view.ray(at) else { return false }
        guard let hit = index.raycast(origin: ray.origin, direction: ray.direction) else { return true }
        return simd_dot(point - ray.origin, ray.direction) <= hit.distance + tolerance * slack
    }
}

/// What the tool is about to do, for drawing. Lines are pairs of points.
public struct QuadDrawPreview: Sendable, Equatable {
    public var points: [SIMD3<Double>] = []
    public var lines: [SIMD3<Double>] = []
    /// Convex outline of the face that would be made.
    public var face: [SIMD3<Double>] = []
    public var weldTargets: [SIMD3<Double>] = []
    public var deletes = false
    public init() {}
}

/// Turns pointer phases into actions. Owns no document state: the caller applies
/// a returned action and hands back the resulting cage.
public struct QuadDrawSession: Sendable {
    public enum Intent: Sendable { case draw, fill, delete }

    public enum Target: Sendable, Equatable {
        case point(UInt64)
        case edge(UInt64)
        case face(UInt64)
        case surface
    }

    private enum Gesture: Sendable {
        case placing(SIMD3<Double>)
        case moving(UInt64, to: SIMD3<Double>?, weld: UInt64?)
        case extending(QuadDrawCage.Edge, ends: [QuadDrawAction.End]?)
    }

    /// Distances are in screen points.
    public static let pickRadius = 10.0
    public static let weldRadius = 12.0
    public static let dragThreshold = 3.0
    static let fillReach = 320.0

    public let surface: QuadDrawSurface
    public private(set) var cage: QuadDrawCage
    public private(set) var preview = QuadDrawPreview()
    private var gesture: Gesture?
    private var start = SIMD2<Double>.zero
    private var dragged = false

    public var isDragging: Bool { gesture != nil }

    public init(surface: QuadDrawSurface, cage: MeshHandle) {
        self.surface = surface
        self.cage = QuadDrawCage(cage)
    }

    /// Follow a commit, an undo or an outside edit. Drops a gesture that referred to the old cage.
    public mutating func update(cage mesh: MeshHandle) {
        guard mesh != cage.mesh else { return }
        cage = QuadDrawCage(mesh)
        cancel()
    }

    public mutating func cancel() {
        gesture = nil
        preview = QuadDrawPreview()
    }

    // MARK: Picking

    /// Only open edges can be pulled, so only they are targets. Deleting ignores them.
    public func target(at screen: SIMD2<Double>, in view: QuadDrawView, intent: Intent = .draw) -> Target? {
        if let id = nearestPoint(to: screen, within: Self.pickRadius, in: view, where: { _ in true }) { return .point(id) }
        var best: (id: UInt64, distance: Double)?
        for edge in intent == .delete ? [] : cage.boundary {
            guard let pa = cage.points[edge.a], let pb = cage.points[edge.b],
                  let a = view.screen(pa), let b = view.screen(pb) else { continue }
            let span = b - a, along = simd_length_squared(span)
            guard along > 0 else { continue }
            let t = min(1, max(0, simd_dot(screen - a, span) / along))
            let distance = simd_distance(screen, a + span * t)
            guard distance < min(Self.pickRadius, best?.distance ?? .infinity),
                  surface.shows(pa + (pb - pa) * t, in: view, slack: 4) else { continue }
            best = (edge.id, distance)
        }
        if let best { return .edge(best.id) }
        let hit = surface.hit(screen, in: view)
        if let ray = view.ray(screen), let face = cage.mesh.raycast(origin: ray.origin, direction: ray.direction),
           let loop = cage.faces[face.faceID] {
            // A flat face can sit well under a curved surface, in proportion to its size.
            let corners = loop.compactMap { cage.points[$0] }
            let size = corners.dropFirst().map { simd_distance($0, corners[0]) }.max() ?? 0
            if hit.map({ face.distance <= $0.distance + surface.tolerance + size / 2 }) ?? true { return .face(face.faceID) }
        }
        return hit == nil ? nil : .surface
    }

    private func nearestPoint(to screen: SIMD2<Double>, within radius: Double, in view: QuadDrawView,
                              where allowed: (UInt64) -> Bool) -> UInt64? {
        var near: [(UInt64, Double)] = []
        for id in cage.ids {
            guard let point = cage.points[id], let at = view.screen(point) else { continue }
            let distance = simd_distance(at, screen)
            if distance <= radius { near.append((id, distance)) }
        }
        return near.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.first {
            allowed($0.0) && surface.shows(cage.points[$0.0]!, in: view)
        }?.0
    }

    /// The best quad around the pointer from nearby points that can still take a
    /// face, or a triangle where three existing edges leave exactly that hole.
    public func fillLoop(at screen: SIMD2<Double>, in view: QuadDrawView) -> [UInt64]? {
        guard let hit = surface.hit(screen, in: view) else { return nil }
        if case .face = target(at: screen, in: view) { return nil }
        var near: [(id: UInt64, at: SIMD2<Double>, distance: Double)] = []
        for id in cage.ids where cage.canGrow(id) {
            guard let at = view.screen(cage.points[id]!) else { continue }
            let distance = simd_distance(at, screen)
            if distance < Self.fillReach { near.append((id, at, distance)) }
        }
        near.sort { ($0.distance, $0.id) < ($1.distance, $1.id) }
        var picks: [(id: UInt64, at: SIMD2<Double>)] = []
        for candidate in near where picks.count < 12 && surface.shows(cage.points[candidate.id]!, in: view) {
            picks.append((candidate.id, candidate.at))
        }
        guard picks.count >= 3 else { return nil }
        let place = Dictionary(uniqueKeysWithValues: picks.map { ($0.id, $0.at) })
        let walls = cage.edges.compactMap { edge -> (QuadDrawCage.Edge, SIMD2<Double>, SIMD2<Double>)? in
            guard let a = place[edge.a], let b = place[edge.b] else { return nil }
            return (edge, a, b)
        }
        var best: (loop: [UInt64], score: Double)?
        func consider(_ chosen: [Int]) {
            let center = chosen.reduce(SIMD2<Double>.zero) { $0 + picks[$1].at } / Double(chosen.count)
            let ring = chosen.sorted {
                let a = picks[$0].at - center, b = picks[$1].at - center
                return atan2(a.y, a.x) < atan2(b.y, b.x)
            }
            let corners = ring.map { picks[$0].at }, n = ring.count
            var perimeter = 0.0, worst = 0.0
            for i in 0..<n {
                let a = corners[i], b = corners[(i + 1) % n], c = corners[(i + 2) % n]
                // Convex, and the pointer is inside.
                guard cross(b - a, c - b) > 1e-6, cross(b - a, screen - a) >= 0 else { return }
                perimeter += simd_distance(a, b)
                worst = max(worst, abs(simd_dot(simd_normalize(b - a), simd_normalize(c - b))))
            }
            // A corner that is almost straight or folded makes a face nobody wants.
            guard worst < 0.94 else { return }
            for (i, other) in picks.enumerated() where !ring.contains(i) {
                if (0..<n).allSatisfy({ cross(corners[($0 + 1) % n] - corners[$0], other.at - corners[$0]) > 0 }) { return }
            }
            var loop = ring.map { picks[$0].id }
            if simd_dot(newell(loop.map { cage.points[$0]! }), hit.normal) < 0 { loop.reverse() }
            guard cage.accepts(loop), n == 4 || cage.sharedSides(loop) == 3 else { return }
            for (edge, a, b) in walls where !(loop.contains(edge.a) && loop.contains(edge.b)) {
                for i in 0..<n where crosses(a, b, corners[i], corners[(i + 1) % n]) { return }
            }
            for (edge, _, _) in walls { // an existing edge may be a side, not a diagonal
                guard let i = loop.firstIndex(of: edge.a), let j = loop.firstIndex(of: edge.b) else { continue }
                if abs(i - j) != 1 && abs(i - j) != n - 1 { return }
            }
            let score = perimeter * (1 + 2 * worst) * pow(0.85, Double(cage.sharedSides(loop)))
            if score < (best?.score ?? .infinity) { best = (loop, score) }
        }
        let count = picks.count
        for a in 0..<count { for b in (a + 1)..<max(count, a + 1) { for c in (b + 1)..<max(count, b + 1) {
            consider([a, b, c])
            for d in (c + 1)..<max(count, c + 1) { consider([a, b, c, d]) }
        } } }
        return best?.loop
    }

    // MARK: Pointer

    /// Show what a click here would do.
    public mutating func hover(_ screen: SIMD2<Double>, intent: Intent, in view: QuadDrawView) {
        guard gesture == nil else { return }
        preview = QuadDrawPreview()
        if intent == .fill {
            preview.face = fillLoop(at: screen, in: view)?.compactMap { cage.points[$0] } ?? []
            return
        }
        preview.deletes = intent == .delete
        switch target(at: screen, in: view, intent: intent) {
        case .point(let id): preview.points = [cage.points[id]!]
        case .edge(let id):
            guard intent == .draw, let edge = cage.boundary.first(where: { $0.id == id }) else { return }
            preview.lines = [cage.points[edge.a]!, cage.points[edge.b]!]
        case .face(let id): if intent == .delete { preview.face = cage.faces[id]?.compactMap { cage.points[$0] } ?? [] }
        case .surface: if intent == .draw, let hit = surface.hit(screen, in: view) { preview.points = [hit.point] }
        case nil: break
        }
    }

    /// Fill and delete act on the press. Drawing waits for the release.
    public mutating func press(_ screen: SIMD2<Double>, intent: Intent, in view: QuadDrawView) -> QuadDrawAction? {
        cancel()
        start = screen
        dragged = false
        switch intent {
        case .fill: return fillLoop(at: screen, in: view).map(QuadDrawAction.fill)
        case .delete:
            switch target(at: screen, in: view, intent: .delete) {
            case .point(let id): return .deletePoint(id)
            case .face(let id): return .deleteFace(id)
            default: return nil
            }
        case .draw:
            switch target(at: screen, in: view) {
            case .point(let id): gesture = .moving(id, to: nil, weld: nil)
            case .edge(let id):
                if let edge = cage.boundary.first(where: { $0.id == id }) { gesture = .extending(edge, ends: nil) }
            case .surface: if let hit = surface.hit(screen, in: view) { gesture = .placing(hit.point) }
            case .face, nil: break
            }
            refreshPreview()
            return nil
        }
    }

    public mutating func drag(_ screen: SIMD2<Double>, in view: QuadDrawView) {
        guard let gesture else { return }
        dragged = dragged || simd_distance(screen, start) > Self.dragThreshold
        guard dragged else { return }
        switch gesture {
        case .placing(let last):
            self.gesture = .placing(surface.hit(screen, in: view)?.point ?? last)
        case .moving(let id, let last, _):
            let weld = nearestPoint(to: screen, within: Self.weldRadius, in: view) {
                $0 != id && cage.canGrow(id) && cage.canGrow($0) && !cage.shareFace(id, $0)
            }
            self.gesture = .moving(id, to: surface.hit(screen, in: view)?.point ?? last, weld: weld)
        case .extending(let edge, let last):
            guard let pa = cage.points[edge.a], let pb = cage.points[edge.b],
                  let a = view.screen(pa), let b = view.screen(pb) else { return }
            self.gesture = .extending(edge, ends: ends(of: edge, at: [a + screen - start, b + screen - start], in: view) ?? last)
        }
        refreshPreview()
    }

    /// The far corners of an extended edge: next to `edge.a`, then next to `edge.b`.
    private func ends(of edge: QuadDrawCage.Edge, at places: [SIMD2<Double>], in view: QuadDrawView) -> [QuadDrawAction.End]? {
        var welds: [UInt64?] = [nil, nil]
        for i in 0..<2 {
            welds[i] = nearestPoint(to: places[i], within: Self.weldRadius, in: view) {
                var trial = welds
                trial[i] = $0
                return cage.accepts([edge.b, edge.a, trial[0], trial[1]])
            }
        }
        // The first weld may only have become possible because of the second.
        if welds[0] == nil, welds[1] != nil {
            welds[0] = nearestPoint(to: places[0], within: Self.weldRadius, in: view) {
                cage.accepts([edge.b, edge.a, $0, welds[1]])
            }
        }
        var out: [QuadDrawAction.End] = []
        for i in 0..<2 {
            if let id = welds[i] { out.append(.weld(id)) }
            else if let hit = surface.hit(places[i], in: view) { out.append(.new(hit.point)) }
            else { return nil }
        }
        return out
    }

    public mutating func release(_ screen: SIMD2<Double>, in view: QuadDrawView) -> QuadDrawAction? {
        drag(screen, in: view)
        defer { cancel() }
        switch gesture {
        case .placing(let point): return .place(point)
        case .moving(let id, let point, let weld):
            guard dragged else { return nil }
            if let weld { return .weld(id, into: weld) }
            return point.map { .move(id, to: $0) }
        case .extending(let edge, let ends):
            guard dragged, let ends else { return nil }
            return .extend(from: edge.b, to: edge.a, ends: [ends[1], ends[0]])
        case nil: return nil
        }
    }

    private mutating func refreshPreview() {
        preview = QuadDrawPreview()
        switch gesture {
        case .placing(let point): preview.points = [point]
        case .moving(let id, let moved, let weld):
            let point = weld.flatMap { cage.points[$0] } ?? moved ?? cage.points[id]!
            preview.points = [point]
            if weld != nil { preview.weldTargets = [point] }
            for edge in cage.edges where edge.a == id || edge.b == id {
                preview.lines += [point, cage.points[edge.a == id ? edge.b : edge.a]!]
            }
        case .extending(let edge, let ends):
            let a = cage.points[edge.a]!, b = cage.points[edge.b]!
            guard let ends else { preview.lines = [a, b]; return }
            let far = ends.map { end -> SIMD3<Double> in
                switch end {
                case .new(let point): return point
                case .weld(let id):
                    preview.weldTargets.append(cage.points[id]!)
                    return cage.points[id]!
                }
            }
            preview.face = [b, a, far[0], far[1]]
        case nil: break
        }
    }
}

private func cross(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { a.x * b.y - a.y * b.x }

private func crosses(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>, _ d: SIMD2<Double>) -> Bool {
    if a == c || a == d || b == c || b == d { return false }
    return cross(b - a, c - a) * cross(b - a, d - a) < 0 && cross(d - c, a - c) * cross(d - c, b - c) < 0
}

private func newell(_ points: [SIMD3<Double>]) -> SIMD3<Double> {
    points.indices.reduce(.zero) { $0 + simd_cross(points[$1], points[($1 + 1) % points.count]) }
}

/// Which objects the tool works on, and how an action reaches the document.
/// The cage object is only created by the first action, in the same undo step.
public struct QuadDrawBinding: Sendable, Equatable {
    public let targetID: ObjectID
    public let cageID: ObjectID
    private let newMeshID: MeshID

    /// Continue `cageID`, or start a new cage beside the target.
    public init(targetID: ObjectID, cageID: ObjectID? = nil, in scene: DocumentSnapshot) throws {
        guard let data = scene.objects[targetID]?.kind.meshData, scene.meshes[data.meshID] != nil else {
            throw PolyCoreError.invalidOperation("Select the mesh object to draw on.")
        }
        if let cageID {
            guard cageID != targetID, let cage = scene.objects[cageID]?.kind.meshData, cage.meshID != data.meshID else {
                throw PolyCoreError.invalidOperation("Draw into a different mesh than the one you are tracing.")
            }
            guard !scene.effectiveLocked(objectID: cageID) else { throw PolyCoreError.objectLocked(cageID) }
        }
        self.targetID = targetID
        self.cageID = cageID ?? ObjectID()
        newMeshID = MeshID()
    }

    /// Selection order decides: the active object is the cage when another mesh is selected with it.
    public init(selection: SelectionState, in scene: DocumentSnapshot) throws {
        let meshes = selection.selectedObjectIDs.filter { scene.objects[$0]?.kind.meshData != nil }
        guard let active = selection.activeObjectID, meshes.contains(active) else {
            throw PolyCoreError.invalidOperation("Select the mesh object to draw on.")
        }
        let others = meshes.filter { $0 != active }
        guard others.count <= 1 else {
            throw PolyCoreError.invalidOperation("Select the object to draw on, or that object and then the cage to continue.")
        }
        if let target = others.first { try self.init(targetID: target, cageID: active, in: scene) }
        else { try self.init(targetID: active, in: scene) }
    }

    public func cage(in scene: DocumentSnapshot) -> MeshHandle {
        scene.objects[cageID]?.kind.meshData.flatMap { scene.meshes[$0.meshID] } ?? .empty(id: newMeshID)
    }

    /// A cage that does not exist yet will share the target's placement.
    public func cageToWorld(in scene: DocumentSnapshot) -> simd_double4x4 {
        scene.worldMatrix(objectID: scene.objects[cageID] == nil ? targetID : cageID)
    }

    /// One undo step for one action.
    public func command(for action: QuadDrawAction, in scene: DocumentSnapshot) throws -> DocumentCommand {
        guard let target = scene.objects[targetID] else { throw PolyCoreError.objectNotFound(targetID) }
        let mesh = try action.apply(to: cage(in: scene))
        if let data = scene.objects[cageID]?.kind.meshData {
            return .replaceMesh(meshID: data.meshID, newMesh: mesh, label: action.label)
        }
        let names = Set(scene.objects.values.map(\.name))
        var name = target.name + " Cage", suffix = 1
        while names.contains(name) { name = target.name + String(format: " Cage.%03d", suffix); suffix += 1 }
        let object = SceneObject(id: cageID, name: name, collectionID: target.collectionID, parentID: target.parentID,
            childOrder: scene.objectOrder.count, transform: target.transform, kind: .mesh(MeshObjectData(meshID: newMeshID)))
        return .batch(commands: [.addObject(object: object, mesh: mesh, meshName: name)], label: action.label)
    }
}
