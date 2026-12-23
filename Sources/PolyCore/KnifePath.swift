import Foundation
import PolyGeometry
import simd

// Cutting along clicked points. All positions are in the mesh's local space.
// Nothing here touches the document or the screen, apart from `QuadDrawView`,
// which knows how points project.

/// A place on a mesh where a cut starts, turns or ends.
public enum KnifePoint: Sendable, Equatable {
    case vertex(UInt64)
    /// The fraction runs from the edge's v0 to its v1.
    case edge(UInt64, fraction: Double)
    case face(UInt64, SIMD3<Double>)

    fileprivate var record: PGCutPoint {
        switch self {
        case .vertex(let id): PGCutPoint(domain: PG_DOMAIN_VERTEX, elementID: id, fraction: 0, position: PGVec3d(x: 0, y: 0, z: 0))
        case .edge(let id, let t): PGCutPoint(domain: PG_DOMAIN_EDGE, elementID: id, fraction: t, position: PGVec3d(x: 0, y: 0, z: 0))
        case .face(let id, let p): PGCutPoint(domain: PG_DOMAIN_FACE, elementID: id, fraction: 0, position: p.pgVec3d)
        }
    }

    fileprivate init(_ record: PGCutPoint) {
        switch record.domain {
        case PG_DOMAIN_VERTEX: self = .vertex(record.elementID)
        case PG_DOMAIN_EDGE: self = .edge(record.elementID, fraction: record.fraction)
        default: self = .face(record.elementID, SIMD3(pgVec3d: record.position))
        }
    }

    public func position(in mesh: MeshHandle) -> SIMD3<Double>? {
        switch self {
        case .vertex(let id): return mesh.findVertex(id: id).map { SIMD3(pgVec3d: $0.position) }
        case .edge(let id, let t):
            guard let edge = mesh.findEdge(id: id), let a = mesh.findVertex(id: edge.v0), let b = mesh.findVertex(id: edge.v1) else { return nil }
            return simd_mix(SIMD3(pgVec3d: a.position), SIMD3(pgVec3d: b.position), SIMD3(repeating: t))
        case .face(let id, let p): return mesh.findFace(id: id) == nil ? nil : p
        }
    }
}

/// A straight cut across one face, or along an existing edge when `faceID` is nil.
public struct KnifeSegment: Sendable, Equatable {
    public let from: KnifePoint, to: KnifePoint
    public let faceID: UInt64?
    public let start: SIMD3<Double>, end: SIMD3<Double>
}

/// Where the cut is seen from. The line between two points follows this view.
public enum KnifeEye: Sendable, Equatable {
    case position(SIMD3<Double>)
    /// The direction of sight in a view without perspective.
    case direction(SIMD3<Double>)
}

public extension QuadDrawView {
    var eye: KnifeEye? {
        guard let ray = ray(viewport / 2) else { return nil }
        // Lines of sight meet at the eye, unless they are parallel.
        guard let side = self.ray(SIMD2(0, viewport.y / 2)) else { return nil }
        let across = simd_cross(ray.direction, side.direction), size = simd_length_squared(across)
        guard size > 1e-14 else { return .direction(ray.direction) }
        let t = simd_dot(simd_cross(side.origin - ray.origin, side.direction), across) / size
        return .position(ray.origin + ray.direction * t)
    }
}

public extension MeshHandle {
    /// Every face crossed by the line between two points, as seen from `eye`.
    func traceCut(from: KnifePoint, to: KnifePoint, eye: KnifeEye, through: Bool = false) throws -> [KnifeSegment] {
        var list = PGCutSegmentList(items: nil, count: 0), diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_cut_segment_list_free(&list)
            pg_diagnostic_list_free(&diagnostics)
        }
        let status: PGStatus
        switch eye {
        case .position(let p): status = pg_mesh_trace_cut(rawRef, from.record, to.record, p.pgVec3d, true, through, &list, &diagnostics)
        case .direction(let d): status = pg_mesh_trace_cut(rawRef, from.record, to.record, d.pgVec3d, false, through, &list, &diagnostics)
        }
        guard status == PG_OK else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics), fallback: "The line cannot be cut")
        }
        return UnsafeBufferPointer(start: list.items, count: list.count).map {
            KnifeSegment(from: KnifePoint($0.from), to: KnifePoint($0.to), faceID: $0.faceID == 0 ? nil : $0.faceID,
                         start: SIMD3(pgVec3d: $0.from.position), end: SIMD3(pgVec3d: $0.to.position))
        }
    }

    /// Cut all segments in one edit. The result selects the edges along the cut.
    func cut(along segments: [KnifeSegment]) -> Result<MeshEditResult, PolyCoreError> {
        var output: PGMeshRef?, remap = makeEmptyRemapTable(), diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer {
            pg_remap_table_free(&remap)
            pg_diagnostic_list_free(&diagnostics)
        }
        let status = segments.map { PGCutSegment(from: $0.from.record, to: $0.to.record, faceID: $0.faceID ?? 0) }
            .withUnsafeBufferPointer { pg_mesh_cut_segments(rawRef, $0.baseAddress, $0.count, &output, &remap, &diagnostics) }
        let issues = extractDiagnostics(diagnostics)
        guard status == PG_OK, let output else {
            return .failure(makeGeometryError(status, diagnostics: issues, fallback: "The cut failed"))
        }
        return .success(MeshEditResult(mesh: MeshHandle(takingOwnership: output), remap: extractRemap(remap), diagnostics: issues))
    }

    /// Segments for a list of points without a camera. Points on one face or edge are
    /// joined there. Others are joined looking straight at the surface between them,
    /// unless an eye is given.
    func knifePath(_ points: [KnifePoint], closed: Bool = false, eye: KnifeEye? = nil, through: Bool = false) throws -> [KnifeSegment] {
        guard points.count >= (closed ? 3 : 2) else {
            throw PolyCoreError.invalidOperation(closed ? "A closed cut needs at least three points." : "A cut needs at least two points.")
        }
        guard points.count <= KnifeSession.maximumPoints else {
            throw PolyCoreError.invalidOperation("A cut can have at most \(KnifeSession.maximumPoints) points.")
        }
        let places = try points.enumerated().map { i, point in
            guard let p = point.position(in: self), p.isFinite else {
                throw PolyCoreError.invalidOperation("Cut point \(i + 1) is not on this mesh.")
            }
            return p
        }
        let around = facesAround(points)
        var out: [KnifeSegment] = []
        for i in 0..<(closed ? points.count : points.count - 1) {
            try Task.checkCancellation()
            let j = (i + 1) % points.count
            let shared = around[i].filter(around[j].contains)
            if shared.count == 1 && !through {
                out.append(KnifeSegment(from: points[i], to: points[j], faceID: shared[0], start: places[i], end: places[j]))
                continue
            }
            let normal = ((shared.isEmpty ? around[i] + around[j] : shared).reduce(SIMD3<Double>.zero) { $0 + faceNormal(faceID: $1) }).normalized()
            guard let sight = eye ?? normal.map({ .direction(-$0) }) else {
                throw PolyCoreError.invalidOperation("Cut points \(i + 1) and \(j + 1) face opposite ways. Give the view to cut from.")
            }
            out += try traceCut(from: points[i], to: points[j], eye: sight, through: through)
        }
        return out
    }

    private func facesAround(_ points: [KnifePoint]) -> [[UInt64]] {
        var vertices: [UInt64: [Int]] = [:], edges: [UInt64: [Int]] = [:]
        var out = [[UInt64]](repeating: [], count: points.count)
        for (i, point) in points.enumerated() {
            switch point {
            case .vertex(let id): vertices[id, default: []].append(i)
            case .edge(let id, _): edges[id, default: []].append(i)
            case .face(let id, _): out[i] = [id]
            }
        }
        guard !vertices.isEmpty || !edges.isEmpty else { return out }
        let corners = corners
        for face in faces {
            for corner in corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)] {
                for i in vertices[corner.vertexID] ?? [] { out[i].append(face.id) }
                for i in edges[corner.edgeID] ?? [] { out[i].append(face.id) }
            }
        }
        return out
    }
}

/// Turns clicks into a path of cuts. Owns no document state: the caller applies
/// `segments` and starts again on the resulting mesh.
public struct KnifeSession: Sendable {
    public struct Options: Sendable, Equatable {
        public var snapsToMidpoints = true
        public var cutsThrough = false
        public init(snapsToMidpoints: Bool = true, cutsThrough: Bool = false) {
            self.snapsToMidpoints = snapsToMidpoints
            self.cutsThrough = cutsThrough
        }
    }

    public enum Snap: Sendable, Equatable { case vertex, midpoint, edge, face, start }

    public struct Target: Sendable, Equatable {
        public let point: KnifePoint
        public let position: SIMD3<Double>
        public let snap: Snap
    }

    /// Distances are in screen points.
    public static let snapRadius = 10.0
    public static let edgeRadius = 7.0
    public static let maximumPoints = 1000

    public let mesh: MeshHandle
    /// How far to lift lines off the surface when they are drawn.
    public let lift: Double
    public private(set) var points: [Target] = []
    public private(set) var isClosed = false
    /// The segments up to each point after the first, traced in the view of that click.
    private var legs: [[KnifeSegment]] = []
    public private(set) var hovered: Target?
    /// The segments from the last point to the pointer.
    public private(set) var live: [KnifeSegment] = []
    /// Why the pointer's place cannot be cut to.
    public private(set) var problem: String?

    private let places: [UInt64: SIMD3<Double>]
    private let edges: [(id: UInt64, a: SIMD3<Double>, b: SIMD3<Double>)]
    private let order: [UInt64]

    public init(mesh: MeshHandle) {
        self.mesh = mesh
        var places: [UInt64: SIMD3<Double>] = [:]
        for v in mesh.vertices { places[v.id] = SIMD3(pgVec3d: v.position) }
        self.places = places
        order = places.keys.sorted()
        edges = mesh.edges.map { ($0.id, places[$0.v0]!, places[$0.v1]!) }
        lift = 0.002 * simd_length(mesh.bounds.max - mesh.bounds.min)
    }

    public var segments: [KnifeSegment] { legs.flatMap { $0 } }
    public var canApply: Bool { !legs.isEmpty }

    private func shows(_ point: SIMD3<Double>, in view: QuadDrawView) -> Bool {
        guard let at = view.screen(point), let ray = view.ray(at) else { return false }
        guard let hit = mesh.raycast(origin: ray.origin, direction: ray.direction) else { return true }
        return simd_dot(point - ray.origin, ray.direction) <= hit.distance + lift
    }

    /// The nearest visible vertex, then midpoint, then edge, then the face under the pointer.
    public func target(at screen: SIMD2<Double>, in view: QuadDrawView, options: Options = Options()) -> Target? {
        if points.count >= 3, let first = points.first, let at = view.screen(first.position),
           simd_distance(at, screen) <= Self.snapRadius, shows(first.position, in: view) {
            return Target(point: first.point, position: first.position, snap: .start)
        }
        var near: [(distance: Double, id: UInt64)] = []
        for id in order {
            guard let at = view.screen(places[id]!) else { continue }
            let distance = simd_distance(at, screen)
            if distance <= Self.snapRadius { near.append((distance, id)) }
        }
        for (_, id) in near.sorted(by: { ($0.distance, $0.id) < ($1.distance, $1.id) }) where shows(places[id]!, in: view) {
            return Target(point: .vertex(id), position: places[id]!, snap: .vertex)
        }
        var middle: (distance: Double, Target)?, side: (distance: Double, Target)?
        for edge in edges {
            guard let a = view.screen(edge.a), let b = view.screen(edge.b) else { continue }
            if options.snapsToMidpoints {
                let centre = (edge.a + edge.b) / 2
                if let at = view.screen(centre) {
                    let distance = simd_distance(at, screen)
                    if distance <= Self.snapRadius, distance < middle?.distance ?? .infinity, shows(centre, in: view) {
                        middle = (distance, Target(point: .edge(edge.id, fraction: 0.5), position: centre, snap: .midpoint))
                    }
                }
            }
            let span = b - a, size = simd_length_squared(span)
            guard size > 0 else { continue }
            let s = simd_dot(screen - a, span) / size
            let distance = simd_distance(screen, a + span * min(1, max(0, s)))
            guard distance <= Self.edgeRadius, distance < side?.distance ?? .infinity,
                  let t = Self.fraction(from: edge.a, to: edge.b, at: a + span * min(1, max(0, s)), in: view) else { continue }
            let place = simd_mix(edge.a, edge.b, SIMD3(repeating: t))
            guard shows(place, in: view) else { continue }
            side = (distance, Target(point: .edge(edge.id, fraction: t), position: place, snap: .edge))
        }
        if let middle { return middle.1 }
        if let side { return side.1 }
        guard let ray = view.ray(screen), let hit = mesh.raycast(origin: ray.origin, direction: ray.direction) else { return nil }
        return Target(point: .face(hit.faceID, hit.point), position: hit.point, snap: .face)
    }

    /// Perspective spreads fractions unevenly on screen, so meet the line of sight in space.
    private static func fraction(from a: SIMD3<Double>, to b: SIMD3<Double>, at screen: SIMD2<Double>, in view: QuadDrawView) -> Double? {
        guard let ray = view.ray(screen) else { return nil }
        let span = b - a, d = ray.direction, w = a - ray.origin
        let ss = simd_dot(span, span), sd = simd_dot(span, d), bottom = ss - sd * sd
        guard bottom > 1e-12 * ss else { return nil }
        return min(1, max(0, (sd * simd_dot(w, d) - simd_dot(w, span)) / bottom))
    }

    private func leg(to target: Target, in view: QuadDrawView, options: Options) throws -> [KnifeSegment] {
        guard let last = points.last else { return [] }
        guard let eye = view.eye else { throw PolyCoreError.invalidOperation("The view cannot be cut from.") }
        return try mesh.traceCut(from: last.point, to: target.point, eye: eye, through: options.cutsThrough)
    }

    public mutating func hover(_ screen: SIMD2<Double>, in view: QuadDrawView, options: Options = Options()) {
        problem = nil
        live = []
        hovered = isClosed ? nil : target(at: screen, in: view, options: options)
        guard let hovered, let last = points.last, hovered.point != last.point else { return }
        do { live = try leg(to: hovered, in: view, options: options) } catch { problem = error.localizedDescription }
    }

    /// Add the point under the pointer. Clicking the first point closes the loop.
    public mutating func click(_ screen: SIMD2<Double>, in view: QuadDrawView, options: Options = Options()) throws {
        guard !isClosed else { throw PolyCoreError.invalidOperation("The loop is closed. Apply it, or remove the last point to change it.") }
        guard points.count < Self.maximumPoints else { throw PolyCoreError.invalidOperation("A cut can have at most \(Self.maximumPoints) points. Apply it first.") }
        guard let target = target(at: screen, in: view, options: options) else { throw PolyCoreError.invalidOperation("Click on the mesh to place a cut point.") }
        guard target.point != points.last?.point else { return }
        if !points.isEmpty { legs.append(try leg(to: target, in: view, options: options)) }
        if target.snap == .start { isClosed = true } else { points.append(target) }
        hovered = nil
        live = []
        problem = nil
    }

    /// Join the last point to the first one.
    public mutating func close(in view: QuadDrawView, options: Options = Options()) throws {
        guard points.count >= 3, let first = points.first else { throw PolyCoreError.invalidOperation("A closed cut needs at least three points.") }
        guard !isClosed else { return }
        legs.append(try leg(to: first, in: view, options: options))
        isClosed = true
        leave()
    }

    /// Returns false when there was nothing to remove.
    @discardableResult
    public mutating func removeLast() -> Bool {
        leave()
        if isClosed { isClosed = false; legs.removeLast(); return true }
        guard !points.isEmpty else { return false }
        points.removeLast()
        if !legs.isEmpty { legs.removeLast() }
        return true
    }

    public mutating func leave() {
        hovered = nil
        live = []
        problem = nil
    }
}

public extension MeshHandle {
    /// The vertex, edge or face nearest to a point, or nil when it is further than 1% of the mesh size.
    func knifePoint(near place: SIMD3<Double>) throws -> KnifePoint? {
        let size = simd_length(bounds.max - bounds.min)
        guard place.isFinite, faceCount > 0,
              let hit = try makeSurfaceIndex().get().nearest(to: place, maxDistance: 0.01 * size), let face = findFace(id: hit.faceID) else { return nil }
        let loop = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)], snap = 1e-5 * size
        for corner in loop {
            guard let p = KnifePoint.vertex(corner.vertexID).position(in: self) else { continue }
            if simd_distance(p, hit.point) <= snap { return .vertex(corner.vertexID) }
        }
        for corner in loop {
            guard let a = KnifePoint.edge(corner.edgeID, fraction: 0).position(in: self),
                  let b = KnifePoint.edge(corner.edgeID, fraction: 1).position(in: self) else { continue }
            let span = b - a, t = simd_dot(hit.point - a, span) / simd_length_squared(span)
            if (0...1).contains(t), simd_distance(a + span * t, hit.point) <= snap { return .edge(corner.edgeID, fraction: t) }
        }
        return .face(hit.faceID, hit.point)
    }
}
