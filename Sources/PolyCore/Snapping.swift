import Foundation
import simd

// MARK: - Snapping (SCN-04)

public enum SnapTargetKind: String, CaseIterable, Codable, Sendable, Hashable {
    case grid
    case vertex
    case edgeMidpoint
    case faceSurface
    case edge
    case faceCenter
    /// Where a line from the start meets an edge at a right angle.
    case perpendicular

    /// Exact points win over edges, and edges win over the surface under the pointer.
    var rank: Int {
        switch self {
        case .vertex, .edgeMidpoint, .faceCenter, .perpendicular: 0
        case .edge: 1
        case .faceSurface: 2
        case .grid: 3
        }
    }
}

public enum SnapAxisConstraint: Sendable, Hashable, Codable {
    case none
    case axis(Axis3D)
    case plane(normalAxis: Axis3D)
}

public struct SnapSettings: Sendable, Hashable, Codable {
    public var enabled: Bool
    public var targets: Set<SnapTargetKind>
    public var alignToSurfaceNormal: Bool
    public var targetObjectID: ObjectID?
    public var surfaceOffsetMeters: Double?
    /// Default 0.1 m (`SCN-04`).
    public var gridIncrementMeters: Double
    /// Default 5° (`SCN-04`).
    public var rotationIncrementDegrees: Double
    /// Default 0.1 scale (`SCN-04`).
    public var scaleIncrement: Double
    /// Counts grid steps from where the selection started, along the chosen directions. Otherwise it lands on the grid lines.
    public var stepsFromStart = false
    /// Default 10 logical points screen snap radius (`SCN-04`).
    public var screenRadiusPoints: Double

    public init(
        enabled: Bool = false,
        targets: Set<SnapTargetKind> = [.grid],
        alignToSurfaceNormal: Bool = false,
        gridIncrementMeters: Double = 0.1,
        rotationIncrementDegrees: Double = 5.0,
        scaleIncrement: Double = 0.1,
        screenRadiusPoints: Double = 10.0,
        targetObjectID: ObjectID? = nil,
        surfaceOffsetMeters: Double? = nil
    ) {
        self.enabled = enabled
        self.targetObjectID = targetObjectID
        self.surfaceOffsetMeters = surfaceOffsetMeters
        self.targets = targets
        self.alignToSurfaceNormal = alignToSurfaceNormal
        self.gridIncrementMeters = gridIncrementMeters
        self.rotationIncrementDegrees = rotationIncrementDegrees
        self.scaleIncrement = scaleIncrement
        self.screenRadiusPoints = screenRadiusPoints
    }
}

public struct SnapCandidate: Sendable, Hashable {
    public let kind: SnapTargetKind
    public let worldPosition: SIMD3<Double>
    public let worldNormal: SIMD3<Double>?
    public let screenPosition: SIMD2<Double>?
    public let objectID: ObjectID?
    public let elementID: UInt64?

    public init(
        kind: SnapTargetKind,
        worldPosition: SIMD3<Double>,
        worldNormal: SIMD3<Double>? = nil,
        screenPosition: SIMD2<Double>? = nil,
        objectID: ObjectID? = nil,
        elementID: UInt64? = nil
    ) {
        self.kind = kind
        self.worldPosition = worldPosition
        self.worldNormal = worldNormal
        self.screenPosition = screenPosition
        self.objectID = objectID
        self.elementID = elementID
    }
}

public struct SnapResult: Sendable, Hashable {
    public let snappedPosition: SIMD3<Double>
    public let snappedNormal: SIMD3<Double>?
    public let alignmentRotation: Quatd?
    public let targetKind: SnapTargetKind
    public let sourceObjectID: ObjectID?
    public let sourceElementID: UInt64?
    public let screenDistancePoints: Double?

    public init(
        snappedPosition: SIMD3<Double>,
        snappedNormal: SIMD3<Double>? = nil,
        alignmentRotation: Quatd? = nil,
        targetKind: SnapTargetKind,
        sourceObjectID: ObjectID? = nil,
        sourceElementID: UInt64? = nil,
        screenDistancePoints: Double? = nil
    ) {
        self.snappedPosition = snappedPosition
        self.snappedNormal = snappedNormal
        self.alignmentRotation = alignmentRotation
        self.targetKind = targetKind
        self.sourceObjectID = sourceObjectID
        self.sourceElementID = sourceElementID
        self.screenDistancePoints = screenDistancePoints
    }
}

public enum SnapEngine {
    /// Projects `target` onto the allowed motion line/plane passing through `origin` in the given orthonormal `basis`.
    public static func projectOntoConstraint(
        target: SIMD3<Double>,
        origin: SIMD3<Double>,
        constraint: SnapAxisConstraint,
        basis: simd_double3x3 = matrix_identity_double3x3
    ) -> SIMD3<Double> {
        let delta = target - origin
        switch constraint {
        case .none:
            return target
        case .axis(let axis):
            let dir = (basis * axis.unitVector).normalized() ?? axis.unitVector
            return origin + dir * simd_dot(delta, dir)
        case .plane(let normalAxis):
            let n = (basis * normalAxis.unitVector).normalized() ?? normalAxis.unitVector
            return origin + (delta - n * simd_dot(delta, n))
        }
    }

    public static func snapToGrid(
        position: SIMD3<Double>,
        increment: Double,
        constraint: SnapAxisConstraint = .none,
        referenceOrigin: SIMD3<Double> = .zero,
        basis: simd_double3x3 = matrix_identity_double3x3,
        fromStart: Bool = false
    ) -> SIMD3<Double> {
        guard increment.isFinite && increment > 1e-12 else { return position }
        if fromStart {
            let axes = basis.orthonormalAxes
            let way = axes.transpose * (projectOntoConstraint(target: position, origin: referenceOrigin, constraint: constraint, basis: axes) - referenceOrigin)
            return referenceOrigin + axes * ((way / increment).rounded(.toNearestOrEven) * increment)
        }
        let snapped = SIMD3<Double>(
            (position.x / increment).rounded(.toNearestOrEven) * increment,
            (position.y / increment).rounded(.toNearestOrEven) * increment,
            (position.z / increment).rounded(.toNearestOrEven) * increment
        )
        return projectOntoConstraint(target: snapped, origin: referenceOrigin, constraint: constraint, basis: basis)
    }

    public static func snapAngleDegrees(_ degrees: Double, increment: Double) -> Double {
        guard increment.isFinite && increment > 1e-12 else { return degrees }
        return (degrees / increment).rounded(.toNearestOrEven) * increment
    }

    public static func snapScale(_ scale: SIMD3<Double>, increment: Double) -> SIMD3<Double> {
        guard increment.isFinite && increment > 1e-12 else { return scale }
        func snapAxis(_ v: Double) -> Double {
            let s = (v / increment).rounded(.toNearestOrEven) * increment
            if abs(s) < Transform.minScaleMagnitude {
                return v < 0 ? -increment : increment
            }
            return s
        }
        return SIMD3<Double>(snapAxis(scale.x), snapAxis(scale.y), snapAxis(scale.z))
    }

    /// Computes minimal rotation aligning `fromAxis` (default `+Y`) onto `toNormal`.
    public static func alignRotation(
        fromAxis: SIMD3<Double> = SIMD3<Double>(0, 1, 0),
        toNormal: SIMD3<Double>
    ) -> Quatd {
        guard let a = fromAxis.normalized(), let b = toNormal.normalized() else {
            return .identity
        }
        let d = simd_dot(a, b)
        if d > 0.9999999 {
            return .identity
        }
        if d < -0.9999999 {
            // 180-degree rotation around any orthogonal axis
            let fallback = abs(a.x) < 0.9 ? SIMD3<Double>(1, 0, 0) : SIMD3<Double>(0, 0, 1)
            let ortho = simd_cross(a, fallback).normalized() ?? SIMD3<Double>(1, 0, 0)
            return Quatd(axis: ortho, angleRadians: .pi)
        }
        let axis = simd_cross(a, b)
        let angle = acos(min(max(d, -1.0), 1.0))
        return Quatd(axis: axis, angleRadians: angle)
    }

    /// Evaluates the best snap result from geometry candidates (within 10-pt screen radius when screen coords are provided)
    /// and/or grid snapping, applying axis constraints and optional surface-normal alignment.
    public static func findBestSnap(
        rawWorldPosition: SIMD3<Double>,
        referenceOrigin: SIMD3<Double> = .zero,
        cursorScreenPoint: SIMD2<Double>? = nil,
        candidates: [SnapCandidate],
        settings: SnapSettings,
        constraint: SnapAxisConstraint = .none,
        constraintBasis: simd_double3x3 = matrix_identity_double3x3
    ) -> SnapResult? {
        guard settings.enabled && !settings.targets.isEmpty else { return nil }

        // 1. Evaluate geometric snap targets (vertex, edge midpoint, face surface)
        var bestCandidate: SnapCandidate?
        var bestScreenDist = Double.infinity
        var bestWorldDist = Double.infinity

        for candidate in candidates {
            guard candidate.kind != .grid, settings.targets.contains(candidate.kind),
                  settings.targetObjectID == nil || settings.targetObjectID == candidate.objectID else { continue }
            guard candidate.worldPosition.isFinite else { continue }

            if let cursor = cursorScreenPoint, let sp = candidate.screenPosition {
                let sDist = simd_distance(cursor, sp)
                guard sDist <= settings.screenRadiusPoints else { continue }
                let wDist = simd_distance(rawWorldPosition, candidate.worldPosition)
                if sDist < bestScreenDist - 1e-6 || (abs(sDist - bestScreenDist) <= 1e-6 && wDist < bestWorldDist) {
                    bestScreenDist = sDist
                    bestWorldDist = wDist
                    bestCandidate = candidate
                }
            } else if cursorScreenPoint == nil {
                // World-space fallback when no projection is provided
                let wDist = simd_distance(rawWorldPosition, candidate.worldPosition)
                if wDist < bestWorldDist {
                    bestWorldDist = wDist
                    bestCandidate = candidate
                }
            }
        }

        if let best = bestCandidate {
            let offset = settings.surfaceOffsetMeters ?? 0
            guard offset.isFinite else { return nil }
            let normal = best.worldNormal?.normalized() ?? .zero
            let projectedPos = projectOntoConstraint(
                target: best.worldPosition + (best.kind == .faceSurface || best.kind == .faceCenter ? normal * offset : .zero),
                origin: referenceOrigin,
                constraint: constraint,
                basis: constraintBasis
            )
            let alignment: Quatd?
            if settings.alignToSurfaceNormal, let normal = best.worldNormal?.normalized() {
                alignment = alignRotation(toNormal: normal)
            } else {
                alignment = nil
            }
            return SnapResult(
                snappedPosition: projectedPos,
                snappedNormal: best.worldNormal?.normalized(),
                alignmentRotation: alignment,
                targetKind: best.kind,
                sourceObjectID: best.objectID,
                sourceElementID: best.elementID,
                screenDistancePoints: bestScreenDist.isFinite ? bestScreenDist : nil
            )
        }

        // 2. Fall back to grid snap if enabled
        if settings.targets.contains(.grid) {
            let snapped = snapToGrid(
                position: rawWorldPosition,
                increment: settings.gridIncrementMeters,
                constraint: constraint,
                referenceOrigin: referenceOrigin,
                basis: constraintBasis,
                fromStart: settings.stepsFromStart
            )
            return SnapResult(
                snappedPosition: snapped,
                snappedNormal: nil,
                alignmentRotation: nil,
                targetKind: .grid,
                sourceObjectID: nil,
                sourceElementID: nil,
                screenDistancePoints: nil
            )
        }

        return nil
    }

    /// Collects visible mesh snap candidates (vertices, edge midpoints, face surfaces) from a document snapshot.
    public static func collectMeshCandidates(
        from snapshot: DocumentSnapshot,
        excludingObjectIDs: Set<ObjectID> = [],
        viewProjection: simd_double4x4? = nil,
        viewportSize: SIMD2<Double>? = nil,
        settings: SnapSettings
    ) -> [SnapCandidate] {
        let wantVerts = settings.targets.contains(.vertex)
        let wantEdges = settings.targets.contains(.edgeMidpoint)
        let wantFaces = settings.targets.contains(.faceSurface)
        guard wantVerts || wantEdges || wantFaces else { return [] }

        var results: [SnapCandidate] = []
        let project: (SIMD3<Double>) -> SIMD2<Double>? = { pt in
            guard let vp = viewProjection, let size = viewportSize,
                  let proj = CameraMath.project(worldPoint: pt, viewProjection: vp, viewportSize: size),
                  proj.z >= 0.0 && proj.z <= 1.0 else {
                return nil
            }
            return SIMD2<Double>(proj.x, proj.y)
        }

        for oid in snapshot.objectOrder {
            guard !excludingObjectIDs.contains(oid),
                  settings.targetObjectID == nil || settings.targetObjectID == oid,
                  snapshot.effectiveViewportVisible(objectID: oid),
                  let obj = snapshot.objects[oid],
                  case .mesh(let mData) = obj.kind,
                  let mesh = snapshot.meshes[mData.meshID]
            else { continue }

            let worldMat = snapshot.worldMatrix(objectID: oid)
            var vertWorldPos: [UInt64: SIMD3<Double>] = [:]
            if wantVerts || wantEdges {
                for v in mesh.vertices {
                    let wp = worldMat.transformPoint(SIMD3<Double>(pgVec3d: v.position))
                    vertWorldPos[v.id] = wp
                    if wantVerts {
                        results.append(SnapCandidate(
                            kind: .vertex,
                            worldPosition: wp,
                            screenPosition: project(wp),
                            objectID: oid,
                            elementID: v.id
                        ))
                    }
                }
            }

            if wantEdges {
                for e in mesh.edges {
                    guard let p0 = vertWorldPos[e.v0], let p1 = vertWorldPos[e.v1] else { continue }
                    let mid = (p0 + p1) * 0.5
                    results.append(SnapCandidate(
                        kind: .edgeMidpoint,
                        worldPosition: mid,
                        screenPosition: project(mid),
                        objectID: oid,
                        elementID: e.id
                    ))
                }
            }

            if wantFaces {
                for f in mesh.faces {
                    let center = worldMat.transformPoint(mesh.faceCenter(faceID: f.id))
                    let normal = worldMat.transformNormal(mesh.faceNormal(faceID: f.id))
                    results.append(SnapCandidate(
                        kind: .faceSurface,
                        worldPosition: center,
                        worldNormal: normal,
                        screenPosition: project(center),
                        objectID: oid,
                        elementID: f.id
                    ))
                }
            }
        }
        return results
    }
}

// MARK: - Measurement Tools (SCN-04)

public enum MeasurementTools {
    public static func distance(from a: SIMD3<Double>, to b: SIMD3<Double>) -> Double {
        simd_distance(a, b)
    }

    public static func edgeLength(
        mesh: MeshHandle,
        edgeID: UInt64,
        worldMatrix: simd_double4x4 = matrix_identity_double4x4
    ) -> Double? {
        guard let edge = mesh.findEdge(id: edgeID),
              let v0 = mesh.findVertex(id: edge.v0),
              let v1 = mesh.findVertex(id: edge.v1)
        else { return nil }
        let p0 = worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v0.position))
        let p1 = worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v1.position))
        return simd_distance(p0, p1)
    }

    public static func faceArea(
        mesh: MeshHandle,
        faceID: UInt64,
        worldMatrix: simd_double4x4 = matrix_identity_double4x4
    ) -> Double? {
        guard let face = mesh.findFace(id: faceID), face.cornerCount >= 3 else { return nil }
        let corners = mesh.corners
        let start = Int(face.cornerStart)
        let count = Int(face.cornerCount)
        guard start >= 0 && start + count <= corners.count else { return nil }

        var pts: [SIMD3<Double>] = []
        pts.reserveCapacity(count)
        for i in start..<(start + count) {
            guard let v = mesh.findVertex(id: corners[i].vertexID) else { return nil }
            pts.append(worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position)))
        }
        let origin = pts[0]
        var crossSum = SIMD3<Double>.zero
        for i in 1..<(pts.count - 1) {
            crossSum += simd_cross(pts[i] - origin, pts[i + 1] - origin)
        }
        return 0.5 * simd_length(crossSum)
    }

    public static func worldBounds(objectID: ObjectID, in snapshot: DocumentSnapshot) -> BoundingBox3d {
        guard let obj = snapshot.objects[objectID] else { return .empty }
        let worldMat = snapshot.worldMatrix(objectID: objectID)
        switch obj.kind {
        case .mesh(let m):
            guard let mesh = snapshot.meshes[m.meshID] else { return .empty }
            return mesh.bounds.transformed(by: worldMat)
        case .empty, .camera, .light:
            let pos = worldMat.transformPoint(.zero)
            return BoundingBox3d(min: pos, max: pos, isValid: true)
        }
    }

    public static func worldBounds(objectIDs: [ObjectID], in snapshot: DocumentSnapshot) -> BoundingBox3d {
        var box = BoundingBox3d.empty
        for oid in objectIDs {
            box = box.union(worldBounds(objectID: oid, in: snapshot))
        }
        return box
    }
}

/// Frozen target geometry for one drag. Sources and all their linked mesh users
/// are excluded so an intermediate preview cannot attract its own next sample.
public struct SnapScene: Sendable {
    public struct Target: Sendable {
        public let id: ObjectID
        public let mesh: MeshHandle
        public let world: simd_double4x4

        public init(id: ObjectID, mesh: MeshHandle, world: simd_double4x4) {
            self.id = id
            self.mesh = mesh
            self.world = world
        }
    }

    /// World-space geometry of one target, without hidden parts and without the parts that move.
    private struct Prepared: Sendable {
        let id: ObjectID
        var surface: MeshSurfaceIndex?
        var skippedFaces: Set<UInt64> = []
        var points: [(id: UInt64, at: SIMD3<Double>)] = []
        var edges: [(id: UInt64, a: SIMD3<Double>, b: SIMD3<Double>)] = []
        var centers: [(id: UInt64, at: SIMD3<Double>, normal: SIMD3<Double>)] = []

        /// The first surface along the line, looking through hidden and moving faces.
        func hit(from origin: SIMD3<Double>, along direction: SIMD3<Double>) -> (distance: Double, point: SIMD3<Double>, normal: SIMD3<Double>, faceID: UInt64)? {
            guard let surface, let way = direction.normalized() else { return nil }
            var passed = 0.0
            for _ in 0..<64 {
                guard let hit = surface.raycast(origin: origin + way * passed, direction: way) else { return nil }
                if !skippedFaces.contains(hit.faceID) { return (passed + hit.distance, hit.point, hit.normal, hit.faceID) }
                passed += hit.distance + max(1e-7, (passed + hit.distance) * 1e-7)
            }
            return nil
        }
    }

    private let targets: [Prepared]
    public let settings: SnapSettings

    /// `moving` names the points that an edit moves, for each edited mesh. The rest of those meshes attracts them.
    public init(snapshot: DocumentSnapshot, evaluated: [Target]? = nil, excluding: Set<ObjectID>,
                moving: [ObjectID: Set<UInt64>] = [:],
                settings: SnapSettings, resourceBroker: ResourceBroker = .shared) throws {
        self.settings = settings
        let sourceMeshes = Set(excluding.compactMap { snapshot.objects[$0]?.kind.meshData?.meshID })
        let options = evaluated ?? snapshot.objectOrder.compactMap { id -> Target? in
            guard let meshID = snapshot.objects[id]?.kind.meshData?.meshID,
                  let mesh = snapshot.meshes[meshID] else { return nil }
            return Target(id: id, mesh: mesh, world: snapshot.worldMatrix(objectID: id))
        }
        var filtered = options.filter { target in
            guard let data = snapshot.objects[target.id]?.kind.meshData,
                  !excluding.contains(target.id), !sourceMeshes.contains(data.meshID),
                  snapshot.effectiveViewportVisible(objectID: target.id) else { return false }
            return settings.targetObjectID == nil || settings.targetObjectID == target.id
        }
        for id in moving.keys.sorted(by: { $0.uuidString < $1.uuidString }) where settings.targetObjectID == nil || settings.targetObjectID == id {
            guard let meshID = snapshot.objects[id]?.kind.meshData?.meshID, let mesh = snapshot.meshes[meshID] else { continue }
            filtered.append(Target(id: id, mesh: mesh, world: evaluated?.first { $0.id == id }?.world ?? snapshot.worldMatrix(objectID: id)))
        }
        if settings.targetObjectID != nil && filtered.isEmpty {
            throw PolyCoreError.invalidOperation("Choose a visible snap target outside the edited meshes.")
        }
        let wanted = settings.targets
        self.targets = try filtered.map { target in
            let mesh = target.mesh, world = target.world, moved = moving[target.id] ?? [], shown = mesh.visibleComponents()
            var result = Prepared(id: target.id)
            if wanted.contains(.faceSurface) {
                result.surface = try mesh.makeSurfaceIndex(targetToSource: world, resourceBroker: resourceBroker,
                                                           documentID: snapshot.documentID).get()
            }
            let needsEdges = !wanted.isDisjoint(with: [.edge, .edgeMidpoint, .perpendicular])
            if wanted.contains(.vertex) || needsEdges {
                var places: [UInt64: SIMD3<Double>] = [:]
                for vertex in mesh.vertices where !moved.contains(vertex.id) && shown?.vertices.contains(vertex.id) != false {
                    let place = world.transformPoint(SIMD3<Double>(pgVec3d: vertex.position))
                    if needsEdges { places[vertex.id] = place }
                    if wanted.contains(.vertex) { result.points.append((vertex.id, place)) }
                }
                if needsEdges {
                    for edge in mesh.edges where shown?.edges.contains(edge.id) != false {
                        guard let a = places[edge.v0], let b = places[edge.v1] else { continue }
                        result.edges.append((edge.id, a, b))
                    }
                }
            }
            if wanted.contains(.faceCenter) || (wanted.contains(.faceSurface) && (shown != nil || !moved.isEmpty)) {
                let corners = mesh.corners
                for face in mesh.faces {
                    let range = Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)
                    if shown?.faces.contains(face.id) == false || (!moved.isEmpty && range.contains { moved.contains(corners[$0].vertexID) }) {
                        result.skippedFaces.insert(face.id)
                    } else if wanted.contains(.faceCenter) {
                        result.centers.append((face.id, world.transformPoint(mesh.faceCenter(faceID: face.id)),
                                               world.transformNormal(mesh.faceNormal(faceID: face.id))))
                    }
                }
            }
            return result
        }
    }

    public func snap(raw: SIMD3<Double>, pivot: SIMD3<Double>, cursor: SIMD2<Double>,
                     viewProjection: simd_double4x4, viewport: SIMD2<Double>,
                     constraint: SnapAxisConstraint = .none,
                     basis: simd_double3x3 = matrix_identity_double3x3) -> SnapResult? {
        guard settings.enabled, viewport.x > 0, viewport.y > 0 else { return nil }
        let ray = CameraMath.screenRay(screenPoint: cursor, inverseViewProjection: viewProjection.inverse,
                                       viewportSize: viewport)
        var candidates: [SnapCandidate] = []
        var nearest: (distance: Double, hit: SnapCandidate)?
        func screen(_ world: SIMD3<Double>) -> SIMD2<Double>? {
            guard let projection = CameraMath.project(worldPoint: world, viewProjection: viewProjection,
                                                        viewportSize: viewport), (0...1).contains(projection.z) else { return nil }
            let point = SIMD2(projection.x, projection.y)
            return simd_distance(point, cursor) <= settings.screenRadiusPoints ? point : nil
        }
        func offer(_ kind: SnapTargetKind, _ world: SIMD3<Double>, normal: SIMD3<Double>? = nil, _ object: ObjectID, _ element: UInt64) {
            guard let point = screen(world) else { return }
            candidates.append(SnapCandidate(kind: kind, worldPosition: world, worldNormal: normal, screenPosition: point,
                                            objectID: object, elementID: element))
        }
        let wanted = settings.targets
        for target in targets {
            if let ray, let hit = target.hit(from: ray.origin, along: ray.direction),
               hit.distance < (nearest?.distance ?? .infinity), let point = screen(hit.point) {
                nearest = (hit.distance, SnapCandidate(kind: .faceSurface, worldPosition: hit.point,
                    worldNormal: hit.normal, screenPosition: point, objectID: target.id, elementID: hit.faceID))
            }
            for point in target.points { offer(.vertex, point.at, target.id, point.id) }
            for center in target.centers { offer(.faceCenter, center.at, normal: center.normal, target.id, center.id) }
            for edge in target.edges {
                if wanted.contains(.edgeMidpoint) { offer(.edgeMidpoint, (edge.a + edge.b) / 2, target.id, edge.id) }
                let way = edge.b - edge.a, length = simd_length_squared(way)
                guard length > 1e-24 else { continue }
                if wanted.contains(.perpendicular) {
                    let t = simd_dot(pivot - edge.a, way) / length
                    if (0...1).contains(t) { offer(.perpendicular, edge.a + way * t, target.id, edge.id) }
                }
                if wanted.contains(.edge), let ray {
                    // The place on the edge that is closest to the line under the pointer.
                    let direction = simd_normalize(ray.direction), side = way - direction * simd_dot(way, direction)
                    let across = simd_length_squared(side)
                    guard across > 1e-24 else { continue }
                    offer(.edge, edge.a + way * min(max(simd_dot(ray.origin - edge.a, side) / across, 0), 1), target.id, edge.id)
                }
            }
        }
        // Only the nearest surface is eligible.
        if let nearest { candidates.append(nearest.hit) }
        if let best = candidates.map(\.kind.rank).min() { candidates.removeAll { $0.kind.rank != best } }
        return SnapEngine.findBestSnap(rawWorldPosition: raw, referenceOrigin: pivot, cursorScreenPoint: cursor,
            candidates: candidates, settings: settings, constraint: constraint, constraintBasis: basis)
    }
}
