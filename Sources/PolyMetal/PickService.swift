import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

// MARK: - Viewport Geometry & Coordinate Space (UI-03)

public enum ViewportOriginConvention: Sendable, Hashable {
    /// Origin `(0, 0)` at top-left, `+Y` downward (Metal / `CameraMath.project`).
    case topLeft
    /// Origin `(0, 0)` at bottom-left, `+Y` upward (AppKit `NSView` default).
    case bottomLeft
}

public struct ViewportMetrics: Sendable, Equatable, Hashable {
    public var boundsWidth: Double
    public var boundsHeight: Double
    public var drawableWidth: Int
    public var drawableHeight: Int
    public var origin: ViewportOriginConvention
    /// Changes on attachment, display migration, drawable resize or backing scale change.
    public var surfaceID: UUID?

    public init(
        boundsWidth: Double,
        boundsHeight: Double,
        drawableWidth: Int,
        drawableHeight: Int,
        origin: ViewportOriginConvention = .topLeft,
        surfaceID: UUID? = nil
    ) {
        self.boundsWidth = max(boundsWidth, 1.0)
        self.boundsHeight = max(boundsHeight, 1.0)
        self.drawableWidth = max(drawableWidth, 1)
        self.drawableHeight = max(drawableHeight, 1)
        self.origin = origin
        self.surfaceID = surfaceID
    }

    public var backingScaleX: Double { Double(drawableWidth) / boundsWidth }
    public var backingScaleY: Double { Double(drawableHeight) / boundsHeight }
    public var logicalSize: SIMD2<Double> { SIMD2<Double>(boundsWidth, boundsHeight) }

    /// Converts a view point in `origin` convention to top-left logical points.
    public func toTopLeftLogical(_ point: SIMD2<Double>) -> SIMD2<Double> {
        switch origin {
        case .topLeft:
            return point
        case .bottomLeft:
            return SIMD2<Double>(point.x, boundsHeight - point.y)
        }
    }

    /// Converts a logical view point into exact clamped drawable pixel coordinates `(px, py)` (top-left origin).
    public func toDrawablePixel(_ point: SIMD2<Double>) -> (x: Int, y: Int)? {
        let tl = toTopLeftLogical(point)
        guard tl.x >= 0.0, tl.y >= 0.0, tl.x <= boundsWidth, tl.y <= boundsHeight else {
            return nil
        }
        let px = Int(floor(tl.x * backingScaleX))
        let py = Int(floor(tl.y * backingScaleY))
        let clampedX = min(max(px, 0), drawableWidth - 1)
        let clampedY = min(max(py, 0), drawableHeight - 1)
        return (clampedX, clampedY)
    }

    /// Converts a logical rect `(minX, minY, width, height)` in `origin` convention to top-left normalized bounds.
    public func normalizeTopLeftRect(_ rect: CGRect) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        let p0 = toTopLeftLogical(SIMD2<Double>(Double(rect.minX), Double(rect.minY)))
        let p1 = toTopLeftLogical(SIMD2<Double>(Double(rect.maxX), Double(rect.maxY)))
        return (
            minX: min(p0.x, p1.x),
            minY: min(p0.y, p1.y),
            maxX: max(p0.x, p1.x),
            maxY: max(p0.y, p1.y)
        )
    }
}

// MARK: - Stale Pick Guard Token (REND-01 / T04)

/// Snapshot identity of the viewport state when a pick query was initiated.
/// If the packet, camera, or viewport dimensions changed before resolution, the pick is rejected as stale.
public struct PickContextToken: Sendable, Equatable, Hashable {
    public let packetIdentity: UUID?
    public let documentID: DocumentID?
    public let revision: UInt64?
    public let viewport: ViewportMetrics?
    public let packetSerial: UInt64
    public let cameraSignature: UInt64
    public let drawableWidth: Int
    public let drawableHeight: Int

    public init(packet: RenderPacket, viewport: ViewportMetrics) {
        self.packetIdentity = packet.packetIdentity
        self.documentID = packet.documentID
        self.revision = packet.documentRevision
        self.viewport = viewport
        self.packetSerial = packet.packetSerial
        self.cameraSignature = Self.hashCamera(packet.activeCamera)
        self.drawableWidth = viewport.drawableWidth
        self.drawableHeight = viewport.drawableHeight
    }

    public init(packetSerial: UInt64, cameraSignature: UInt64, drawableWidth: Int, drawableHeight: Int) {
        self.packetIdentity = nil
        self.documentID = nil
        self.revision = nil
        self.viewport = nil
        self.packetSerial = packetSerial
        self.cameraSignature = cameraSignature
        self.drawableWidth = drawableWidth
        self.drawableHeight = drawableHeight
    }

    public static func hashCamera(_ camera: EvaluatedCamera) -> UInt64 {
        var h: UInt64 = 14695981039346656037
        let vp = camera.viewProjMatrix
        let values: [Double] = [
            vp.columns.0.x, vp.columns.0.y, vp.columns.0.z, vp.columns.0.w,
            vp.columns.1.x, vp.columns.1.y, vp.columns.1.z, vp.columns.1.w,
            vp.columns.2.x, vp.columns.2.y, vp.columns.2.z, vp.columns.2.w,
            vp.columns.3.x, vp.columns.3.y, vp.columns.3.z, vp.columns.3.w,
            camera.position.x, camera.position.y, camera.position.z
        ]
        for v in values {
            // A single multiply per Double cancels pairs of sign changes
            // in reflected camera poses. Mix the bytes in a fixed order.
            var bits = v.bitPattern
            for _ in 0..<8 {
                h ^= bits & 0xff
                h &*= 1099511628211
                bits >>= 8
            }
        }
        return h
    }
}

/// Optional GPU `R32Uint` ID buffer snapshot paired with the `PickContextToken` that rendered it.
public struct GPUPickBufferSnapshot: Sendable {
    public let width: Int
    public let height: Int
    public let context: PickContextToken
    public let ids: [UInt32]

    private let packetIDs: [UInt32: UInt32]?
    private let storageLease: ResourceLease?
    private let sample: SIMD2<Int>?

    init(sample: SIMD2<Int>, context: PickContextToken, id: UInt32) {
        self.width = context.drawableWidth
        self.height = context.drawableHeight
        self.context = context
        self.ids = [id]
        self.sample = sample
        self.packetIDs = nil
        self.storageLease = nil
    }

    fileprivate func covers(_ pixel: (x: Int, y: Int)) -> Bool {
        sample == SIMD2(pixel.x, pixel.y) || isComplete
    }

    public init(width: Int, height: Int, context: PickContextToken, ids: [UInt32],
                packetIDs: [UInt32: UInt32]? = nil, storageLease: ResourceLease? = nil) {
        self.sample = nil
        self.packetIDs = packetIDs
        self.storageLease = storageLease
        self.width = width
        self.height = height
        self.context = context
        self.ids = ids
    }

    fileprivate var isComplete: Bool {
        sample == nil && width > 0 && height > 0 && width == context.drawableWidth && height == context.drawableHeight &&
        width <= Int.max / height && ids.count == width * height
    }

    fileprivate func packetID(_ rawID: UInt32) -> UInt32 {
        guard let packetIDs else { return rawID }
        return packetIDs[rawID] ?? 0
    }

    public func readID(pixelX: Int, pixelY: Int) -> UInt32 {
        if let sample { return sample == SIMD2(pixelX, pixelY) ? ids[0] : 0 }
        guard isComplete, pixelX >= 0, pixelX < width, pixelY >= 0, pixelY < height else { return 0 }
        let idx = pixelY * width + pixelX
        guard idx >= 0 && idx < ids.count else { return 0 }
        return packetID(ids[idx])
    }
}

// MARK: - Pick Results

public struct VisibleObjectSelection: Sendable, Equatable {
    public let objectID: ObjectID
    public let pickID: UInt32
    /// Stable nested placement identity. Nil for ordinary object hits.
    public let stableID: UInt64?
}

public struct ObjectPickHit: Sendable, Equatable {
    public let stableID: UInt64?
    public let objectID: ObjectID
    public let pickID: UInt32
    public let worldPoint: SIMD3<Double>
    public let worldNormal: SIMD3<Double>
    public let distance: Double
    public let faceID: UInt64?

    public init(
        objectID: ObjectID,
        pickID: UInt32,
        worldPoint: SIMD3<Double>,
        worldNormal: SIMD3<Double>,
        distance: Double,
        faceID: UInt64? = nil,
        stableID: UInt64? = nil
    ) {
        self.stableID = stableID
        self.objectID = objectID
        self.pickID = pickID
        self.worldPoint = worldPoint
        self.worldNormal = worldNormal
        self.distance = distance
        self.faceID = faceID
    }
}

public struct ComponentPickHit: Sendable, Equatable {
    public let objectID: ObjectID
    public let domain: ComponentDomain
    public let elementID: UInt64
    public let screenDistancePoints: Double
    public let ndcDepth: Double
    public let worldPoint: SIMD3<Double>

    public init(
        objectID: ObjectID,
        domain: ComponentDomain,
        elementID: UInt64,
        screenDistancePoints: Double,
        ndcDepth: Double,
        worldPoint: SIMD3<Double>
    ) {
        self.objectID = objectID
        self.domain = domain
        self.elementID = elementID
        self.screenDistancePoints = screenDistancePoints
        self.ndcDepth = ndcDepth
        self.worldPoint = worldPoint
    }
}

public enum PickOutcome<T: Sendable>: Sendable {
    case hit(T)
    case empty
    case stale
}

// MARK: - PickService (Hybrid GPU ID Buffer + CPU BVH / Screen Projection)

public enum PickService {
    /// Default hit tolerance in logical points per `UI-03`.
    public static let defaultHitRadiusPoints: Double = 6.0

    // MARK: - Object Picking

    /// Object selection needs only the visible ID. Preserve the separate
    /// geometry query for callers that consume a surface point or normal.
    static func visibleObjectID(at point: SIMD2<Double>, viewport: ViewportMetrics,
                                packet: RenderPacket, buffer: GPUPickBufferSnapshot) -> PickOutcome<ObjectID> {
        switch visibleObjectSelection(at: point, viewport: viewport, packet: packet, buffer: buffer) {
        case .hit(let hit): return .hit(hit.objectID)
        case .empty: return .empty
        case .stale: return .stale
        }
    }

    public static func visibleObjectSelection(
        at point: SIMD2<Double>, viewport: ViewportMetrics,
        packet: RenderPacket, buffer: GPUPickBufferSnapshot
    ) -> PickOutcome<VisibleObjectSelection> {
        guard buffer.context == PickContextToken(packet: packet, viewport: viewport) else { return .stale }
        guard let pixel = viewport.toDrawablePixel(point) else { return .empty }
        guard buffer.covers(pixel) else { return .stale }
        let id = buffer.readID(pixelX: pixel.x, pixelY: pixel.y)
        guard id != 0 else { return .empty }
        guard let object = packet.objectID(forPickID: id) else { return .stale }
        if let placement = packet.placement(forPickID: id) {
            guard let host = batchPrototype(for: id, in: packet), host.objectID == object,
                  host.viewportVisible, !host.locked else { return .stale }
            return .hit(.init(objectID: object, pickID: id, stableID: placement.stableID))
        }
        guard packet.instances.contains(where: {
            $0.pickID == id && $0.objectID == object && $0.viewportVisible && !$0.locked
        }) else { return .stale }
        return .hit(.init(objectID: object, pickID: id, stableID: nil))
    }

    private static func batchPrototype(for id: UInt32, in packet: RenderPacket) -> RenderInstance? {
        packet.batch(forPickID: id)?.prototype
    }

    public static func pickObject(
        at viewPoint: SIMD2<Double>,
        viewport: ViewportMetrics,
        packet: RenderPacket,
        gpuPickBuffer: GPUPickBufferSnapshot? = nil,
        expectedContext: PickContextToken? = nil,
        includeLocked: Bool = false
    ) -> PickOutcome<ObjectPickHit> {
        let currentContext = PickContextToken(packet: packet, viewport: viewport)
        if let expected = expectedContext, expected != currentContext {
            return .stale
        }

        let topLeftPt = viewport.toTopLeftLogical(viewPoint)
        guard topLeftPt.x >= 0, topLeftPt.y >= 0,
              topLeftPt.x <= viewport.boundsWidth, topLeftPt.y <= viewport.boundsHeight else {
            return .empty
        }

        let invVP = packet.activeCamera.viewProjMatrix.inverse
        let ray = CameraMath.screenRay(
            screenPoint: topLeftPt,
            inverseViewProjection: invVP,
            viewportSize: viewport.logicalSize
        )

        // 1. Fast GPU ID pass lookup if buffer matches the current context token
        if let gpuBuf = gpuPickBuffer,
           gpuBuf.context == currentContext, !includeLocked,
           let px = viewport.toDrawablePixel(viewPoint), gpuBuf.covers(px) {
            let pid = gpuBuf.readID(pixelX: px.x, pixelY: px.y)
            // Background and alpha-discarded pixels are authoritative in a valid
            // GPU readback. A geometric hit here could select an invisible object.
            guard pid != 0 else { return .empty }
            if let placement = packet.placement(forPickID: pid) {
                guard let host = batchPrototype(for: pid, in: packet), host.viewportVisible,
                      !host.locked, let mesh = packet.meshes[host.contentKey] else { return .stale }
                let world = host.worldMatrix * placement.localMatrix.placementMatrix
                if let ray, let hit = raycastPlacement(placement, host: host, mesh: mesh.meshHandle, world: world,
                                                       origin: ray.origin, direction: ray.direction) {
                    return .hit(hit)
                }
                let center = world.transformPoint(mesh.localBounds.center)
                return .hit(.init(objectID: host.objectID, pickID: pid, worldPoint: center,
                                  worldNormal: -packet.activeCamera.forward,
                                  distance: simd_distance(center, packet.cameraPositionWorld), stableID: placement.stableID))
            }
            if let oid = packet.objectID(forPickID: pid),
               let inst = packet.instances.first(where: { $0.pickID == pid && $0.objectID == oid }),
               inst.viewportVisible,
               (includeLocked || !inst.locked) {
                if let ray, let hit = raycastInstance(inst, in: packet, rayOrigin: ray.origin, rayDir: ray.direction) {
                    return .hit(hit)
                }
                // Even if grazing edge missed CPU ray epsilon, GPU pixel confirmed hit
                let fallbackPos = SIMD3<Double>(inst.worldMatrix.columns.3.x, inst.worldMatrix.columns.3.y, inst.worldMatrix.columns.3.z)
                let dist = simd_length(fallbackPos - packet.cameraPositionWorld)
                return .hit(ObjectPickHit(
                    objectID: oid,
                    pickID: pid,
                    worldPoint: fallbackPos,
                    worldNormal: -packet.activeCamera.forward,
                    distance: dist,
                    faceID: nil
                ))
            }
        }

        // 2. CPU BVH raycast across all visible unlocked instances
        guard let ray else { return .empty }
        var bestHit: ObjectPickHit? = nil

        for inst in packet.instances {
            guard inst.viewportVisible else { continue }
            if !includeLocked && inst.locked { continue }
            guard let hit = raycastInstance(inst, in: packet, rayOrigin: ray.origin, rayDir: ray.direction) else {
                continue
            }
            if let current = bestHit {
                if hit.distance < current.distance - 1e-6 ||
                   (abs(hit.distance - current.distance) <= 1e-6 && hit.pickID < current.pickID) {
                    bestHit = hit
                }
            } else {
                bestHit = hit
            }
        }

        // Slab tests in host space avoid inverting a matrix or traversing
        // prototype triangles for placements that the ray cannot reach.
        for batch in packet.instanceBatches {
            let host = batch.prototype
            guard host.viewportVisible, includeLocked || !host.locked,
                  let mesh = packet.meshes[host.contentKey] else { continue }
            let inverse = host.worldMatrix.inverse
            guard inverse.isFinite else { continue }
            let origin = inverse.transformPoint(ray.origin)
            let direction = inverse.transformDirection(ray.direction)
            let bounds = mesh.localBounds
            var bestInBatch: Int?
            for index in batch.placements.indices {
                let placement = batch.placements[index]
                let local = placement.localMatrix.placementMatrix
                guard intersects(bounds: bounds, transform: local, origin: origin, direction: direction,
                                 limit: bestHit.map { $0.distance + 1e-6 } ?? .infinity) else { continue }
                guard let hit = raycastPlacement(placement, host: host, mesh: mesh.meshHandle,
                                                  world: host.worldMatrix * local, origin: ray.origin,
                                                  direction: ray.direction) else { continue }
                if let previous = bestHit, hit.distance >= previous.distance - 1e-6 {
                    guard abs(hit.distance - previous.distance) <= 1e-6 else { continue }
                    var winsTie = hit.pickID < previous.pickID
                    // The strict less-depth ID pass draws positive local determinants
                    // first within each batch. Keep the usual tolerance for distinct depths.
                    if hit.distance == previous.distance, let bestInBatch {
                        let mirrored = simd_determinant(placement.localMatrix) < 0
                        let priorMirrored = simd_determinant(batch.placements[bestInBatch].localMatrix) < 0
                        if mirrored != priorMirrored { winsTie = !mirrored }
                    }
                    guard winsTie else { continue }
                }
                bestHit = hit
                bestInBatch = index
            }
        }
        return bestHit.map { .hit($0) } ?? .empty
    }

    private static func intersects(bounds: BoundingBox3d, transform: simd_double4x4,
                                   origin: SIMD3<Double>, direction: SIMD3<Double>, limit: Double) -> Bool {
        let center = transform.transformPoint(bounds.center)
        let extent = (bounds.max - bounds.min) * 0.5
        let e = simd_abs(transform.columns.0) * extent.x + simd_abs(transform.columns.1) * extent.y
            + simd_abs(transform.columns.2) * extent.z
        var near = 0.0, far = limit
        for i in 0..<3 {
            let delta = center[i] - origin[i]
            let radius = e[i] + 1e-7
            if direction[i] == 0 {
                if abs(delta) > radius { return false }
                continue
            }
            let a = (delta - radius) / direction[i], b = (delta + radius) / direction[i]
            near = max(near, min(a, b))
            far = min(far, max(a, b))
            if near > far { return false }
        }
        return true
    }

    private static func raycastPlacement(
        _ placement: RenderPlacement, host: RenderInstance, mesh: MeshHandle,
        world: simd_double4x4, origin: SIMD3<Double>, direction: SIMD3<Double>
    ) -> ObjectPickHit? {
        let inverse = world.inverse
        guard inverse.isFinite, let hit = raycastMeshLocal(mesh: mesh, worldMatrix: world, invWorld: inverse,
                                                          rayOrigin: origin, rayDir: direction) else { return nil }
        return .init(objectID: host.objectID, pickID: placement.pickID, worldPoint: hit.worldPoint,
                     worldNormal: hit.worldNormal, distance: hit.worldDistance,
                     faceID: hit.faceID, stableID: placement.stableID)
    }

    // MARK: - Component Picking (Vertex / Edge / Face, 6-pt tolerance, X-ray, tie-breaking)

    public static func pickComponent(
        at viewPoint: SIMD2<Double>,
        viewport: ViewportMetrics,
        packet: RenderPacket,
        activeObjectID: ObjectID,
        domain: ComponentDomain,
        xRay: Bool = false,
        hitRadiusPoints: Double = defaultHitRadiusPoints,
        expectedContext: PickContextToken? = nil
    ) -> PickOutcome<ComponentPickHit> {
        let currentContext = PickContextToken(packet: packet, viewport: viewport)
        if let expected = expectedContext, expected != currentContext {
            return .stale
        }

        guard let inst = packet.instances.first(where: { $0.objectID == activeObjectID }),
              inst.viewportVisible,
              !inst.locked else {
            return .empty
        }

        let meshKey = inst.editCageContentKey ?? inst.contentKey
        guard let evalMesh = packet.meshes[meshKey] else { return .empty }
        let mesh = evalMesh.meshHandle

        let topLeftPt = viewport.toTopLeftLogical(viewPoint)
        guard topLeftPt.x >= 0, topLeftPt.y >= 0,
              topLeftPt.x <= viewport.boundsWidth, topLeftPt.y <= viewport.boundsHeight else {
            return .empty
        }

        let vp = packet.activeCamera.viewProjMatrix
        let invVP = vp.inverse
        let invWorld = inst.worldMatrix.inverse
        let occlEps = max(2e-3, evalMesh.localBounds.diagonal * 5e-3)
        let others = !xRay && inst.isSelected ? otherCages(than: activeObjectID, packet: packet) : []

        switch domain {
        case .face:
            guard let ray = CameraMath.screenRay(
                screenPoint: topLeftPt,
                inverseViewProjection: invVP,
                viewportSize: viewport.logicalSize
            ) else {
                return .empty
            }
            if let hit = raycastMeshLocal(mesh: mesh, worldMatrix: inst.worldMatrix, invWorld: invWorld, rayOrigin: ray.origin, rayDir: ray.direction) {
                let proj = CameraMath.project(worldPoint: hit.worldPoint, viewProjection: vp, viewportSize: viewport.logicalSize)
                return .hit(ComponentPickHit(
                    objectID: activeObjectID,
                    domain: .face,
                    elementID: hit.faceID,
                    screenDistancePoints: 0.0,
                    ndcDepth: proj?.z ?? 0.5,
                    worldPoint: hit.worldPoint
                ))
            }
            return .empty

        case .vertex:
            var best: ComponentPickHit? = nil
            for v in mesh.vertices {
                let worldPos = inst.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position))
                guard let proj = CameraMath.project(worldPoint: worldPos, viewProjection: vp, viewportSize: viewport.logicalSize),
                      proj.z >= 0.0, proj.z <= 1.0 else {
                    continue
                }
                let screenDist = hypot(proj.x - topLeftPt.x, proj.y - topLeftPt.y)
                guard screenDist <= hitRadiusPoints else { continue }

                if !xRay && isPointOccluded(
                    worldPoint: worldPos,
                    screenPoint: SIMD2<Double>(proj.x, proj.y),
                    vp: vp,
                    invVP: invVP,
                    viewportSize: viewport.logicalSize,
                    mesh: mesh,
                    meshCenterWorld: inst.worldMatrix.transformPoint(evalMesh.localBounds.center),
                    worldMatrix: inst.worldMatrix,
                    invWorld: invWorld,
                    others: others, epsilon: occlEps
                ) {
                    continue
                }

                let cand = ComponentPickHit(
                    objectID: activeObjectID,
                    domain: .vertex,
                    elementID: v.id,
                    screenDistancePoints: screenDist,
                    ndcDepth: proj.z,
                    worldPoint: worldPos
                )
                if isBetterComponentHit(cand, than: best) {
                    best = cand
                }
            }
            return best.map { .hit($0) } ?? .empty

        case .edge:
            var vertWorld: [UInt64: SIMD3<Double>] = [:]
            let vBuf = mesh.vertices
            vertWorld.reserveCapacity(vBuf.count)
            for v in vBuf {
                vertWorld[v.id] = inst.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position))
            }

            var best: ComponentPickHit? = nil
            for e in mesh.edges {
                guard let w0 = vertWorld[e.v0], let w1 = vertWorld[e.v1],
                      let p0 = CameraMath.project(worldPoint: w0, viewProjection: vp, viewportSize: viewport.logicalSize),
                      let p1 = CameraMath.project(worldPoint: w1, viewProjection: vp, viewportSize: viewport.logicalSize) else {
                    continue
                }
                if (p0.z < 0.0 && p1.z < 0.0) || (p0.z > 1.0 && p1.z > 1.0) {
                    continue
                }

                let a = SIMD2<Double>(p0.x, p0.y)
                let b = SIMD2<Double>(p1.x, p1.y)
                let (dist, t) = pointToSegmentDistance(point: topLeftPt, a: a, b: b)
                guard dist <= hitRadiusPoints else { continue }

                let interpDepth = p0.z + (p1.z - p0.z) * t
                guard interpDepth >= 0.0, interpDepth <= 1.0 else { continue }
                // The share of the edge on screen is not the share in the world: perspective shortens the far end.
                let near = (vp * SIMD4<Double>(w0, 1)).w, far = (vp * SIMD4<Double>(w1, 1)).w
                let worldClosest = w0 + (w1 - w0) * (t * near / (t * near + (1 - t) * far))
                let screenClosest = a + (b - a) * t

                if !xRay && isPointOccluded(
                    worldPoint: worldClosest,
                    screenPoint: screenClosest,
                    vp: vp,
                    invVP: invVP,
                    viewportSize: viewport.logicalSize,
                    mesh: mesh,
                    meshCenterWorld: inst.worldMatrix.transformPoint(evalMesh.localBounds.center),
                    worldMatrix: inst.worldMatrix,
                    invWorld: invWorld,
                    others: others, epsilon: occlEps
                ) {
                    continue
                }

                let cand = ComponentPickHit(
                    objectID: activeObjectID,
                    domain: .edge,
                    elementID: e.id,
                    screenDistancePoints: dist,
                    ndcDepth: interpDepth,
                    worldPoint: worldClosest
                )
                if isBetterComponentHit(cand, than: best) {
                    best = cand
                }
            }
            return best.map { .hit($0) } ?? .empty
        }
    }

    // MARK: - Box Selection (UI-03)

    /// Selects all visible, unlocked objects whose visible silhouette intersects `rect` (in logical points).
    public static func boxSelectObjects(
        rect: CGRect,
        region: ScreenRegion? = nil,
        viewport: ViewportMetrics,
        packet: RenderPacket,
        gpuPickBuffer: GPUPickBufferSnapshot? = nil,
        expectedContext: PickContextToken? = nil,
        includeLocked: Bool = false
    ) -> PickOutcome<[ObjectID]> {
        let currentContext = PickContextToken(packet: packet, viewport: viewport)
        if let expected = expectedContext, expected != currentContext {
            return .stale
        }

        let norm = viewport.normalizeTopLeftRect(region?.bounds ?? rect)
        let minX = max(0.0, norm.minX)
        let minY = max(0.0, norm.minY)
        let maxX = min(viewport.boundsWidth, norm.maxX)
        let maxY = min(viewport.boundsHeight, norm.maxY)
        guard maxX >= minX, maxY >= minY else { return .empty }

        // Fast exact visible-silhouette path using GPU ID buffer when valid
        if let gpuBuf = gpuPickBuffer, gpuBuf.context == currentContext, !includeLocked, gpuBuf.isComplete {
            let px0 = max(0, min(viewport.drawableWidth - 1, Int(floor(minX * viewport.backingScaleX))))
            let py0 = max(0, min(viewport.drawableHeight - 1, Int(floor(minY * viewport.backingScaleY))))
            let px1 = max(0, min(viewport.drawableWidth - 1, Int(ceil(maxX * viewport.backingScaleX))))
            let py1 = max(0, min(viewport.drawableHeight - 1, Int(ceil(maxY * viewport.backingScaleY))))

            var hitPickIDs = Set<UInt32>()
            for py in py0...py1 {
                let rowStart = py * gpuBuf.width
                func collect(_ row: ClosedRange<Int>) {
                    for px in row {
                        let pid = gpuBuf.ids[rowStart + px]
                        if pid != 0 {
                            hitPickIDs.insert(pid)
                        }
                    }
                }
                guard let region else { collect(px0...px1); continue }
                // Pixels count by their centers.
                for span in region.spans(y: (Double(py) + 0.5) / viewport.backingScaleY) {
                    let first = max(px0, Int(ceil(span.lowerBound * viewport.backingScaleX - 0.5)))
                    let last = min(px1, Int(floor(span.upperBound * viewport.backingScaleX - 0.5)))
                    if first <= last { collect(first...last) }
                }
            }

            let packetIDs = Set(hitPickIDs.map(gpuBuf.packetID))
            var ordered = packet.instances.compactMap { inst -> ObjectID? in
                guard inst.viewportVisible, (includeLocked || !inst.locked) else { return nil }
                return packetIDs.contains(inst.pickID) ? inst.objectID : nil
            }
            let hosts = Set(packetIDs.compactMap { id -> ObjectID? in
                guard let instance = batchPrototype(for: id, in: packet),
                      instance.viewportVisible, includeLocked || !instance.locked else { return nil }
                return instance.objectID
            })
            var seen = Set(ordered)
            for batch in packet.instanceBatches where hosts.contains(batch.prototype.objectID) {
                if seen.insert(batch.prototype.objectID).inserted { ordered.append(batch.prototype.objectID) }
            }
            return ordered.isEmpty ? .empty : .hit(ordered)
        }

        // CPU silhouette intersection fallback: checks projected triangles against box rect
        let vp = packet.activeCamera.viewProjMatrix
        var selected: [ObjectID] = []

        func intersectsBox(_ evalMesh: EvaluatedRenderMesh, world: simd_double4x4) -> Bool {
            let dm = evalMesh.displayMesh
            let verts = dm.vertices
            let indices = dm.indices
            var intersects = false

            var i = 0
            while i + 2 < indices.count {
                let v0 = verts[Int(indices[i])]
                let v1 = verts[Int(indices[i + 1])]
                let v2 = verts[Int(indices[i + 2])]
                let w0 = world.transformPoint(SIMD3<Double>(Double(v0.position.x), Double(v0.position.y), Double(v0.position.z)))
                let w1 = world.transformPoint(SIMD3<Double>(Double(v1.position.x), Double(v1.position.y), Double(v1.position.z)))
                let w2 = world.transformPoint(SIMD3<Double>(Double(v2.position.x), Double(v2.position.y), Double(v2.position.z)))

                if let p0 = CameraMath.project(worldPoint: w0, viewProjection: vp, viewportSize: viewport.logicalSize),
                   let p1 = CameraMath.project(worldPoint: w1, viewProjection: vp, viewportSize: viewport.logicalSize),
                   let p2 = CameraMath.project(worldPoint: w2, viewProjection: vp, viewportSize: viewport.logicalSize) {
                    let a = SIMD2(p0.x, p0.y), b = SIMD2(p1.x, p1.y), c = SIMD2(p2.x, p2.y)
                    if triangleIntersectsRect(a, b, c, minX: minX, minY: minY, maxX: maxX, maxY: maxY),
                       region?.intersects(triangle: a, b, c) != false {
                        intersects = true
                        break
                    }
                }
                i += 3
            }

            return intersects
        }
        for inst in packet.instances where inst.viewportVisible && (includeLocked || !inst.locked) {
            guard let mesh = packet.meshes[inst.contentKey] else { continue }
            if intersectsBox(mesh, world: inst.worldMatrix) { selected.append(inst.objectID) }
        }
        var seen = Set(selected)
        for batch in packet.instanceBatches {
            let host = batch.prototype
            guard host.viewportVisible, includeLocked || !host.locked, !seen.contains(host.objectID),
                  let mesh = packet.meshes[host.contentKey] else { continue }
            // Pull the box sides into host space once. A projected placement
            // outside any plane needs no prototype triangle tests.
            let rows = (vp * host.worldMatrix).transpose.columns
            let left = rows.0 - rows.3 * (2 * minX / viewport.boundsWidth - 1)
            let right = rows.3 * (2 * maxX / viewport.boundsWidth - 1) - rows.0
            let bottom = rows.1 - rows.3 * (1 - 2 * maxY / viewport.boundsHeight)
            let top = rows.3 * (1 - 2 * minY / viewport.boundsHeight) - rows.1
            let planes = [left, right, top, bottom]
            let center = SIMD4<Double>(mesh.localBounds.center, 1)
            let radius = SIMD4<Double>(mesh.localBounds.extents * 0.5, 0)
            if batch.placements.contains(where: { placement in
                let transform = placement.localMatrix.placementMatrix
                for plane in planes {
                    let local = transform.transpose * plane
                    if simd_dot(local, center) + simd_dot(simd_abs(local), radius) < -1e-7 { return false }
                }
                return intersectsBox(mesh, world: host.worldMatrix * transform)
            }) {
                selected.append(host.objectID)
                seen.insert(host.objectID)
            }
        }

        return selected.isEmpty ? .empty : .hit(selected)
    }

    /// Selects components inside `rect` in Edit mode using projected vertex positions,
    /// edge midpoints, or face centers (`UI-03`), respecting `xRay` occlusion.
    public static func boxSelectComponents(
        rect: CGRect,
        region: ScreenRegion? = nil,
        viewport: ViewportMetrics,
        packet: RenderPacket,
        activeObjectID: ObjectID,
        domain: ComponentDomain,
        xRay: Bool = false,
        expectedContext: PickContextToken? = nil
    ) -> PickOutcome<[UInt64]> {
        let currentContext = PickContextToken(packet: packet, viewport: viewport)
        if let expected = expectedContext, expected != currentContext {
            return .stale
        }

        guard let inst = packet.instances.first(where: { $0.objectID == activeObjectID }),
              inst.viewportVisible,
              !inst.locked else {
            return .empty
        }

        let meshKey = inst.editCageContentKey ?? inst.contentKey
        guard let evalMesh = packet.meshes[meshKey] else { return .empty }
        let mesh = evalMesh.meshHandle

        let norm = viewport.normalizeTopLeftRect(region?.bounds ?? rect)
        let vp = packet.activeCamera.viewProjMatrix
        let invVP = vp.inverse
        let invWorld = inst.worldMatrix.inverse
        let occlEps = max(2e-3, evalMesh.localBounds.diagonal * 5e-3)
        let others = !xRay && inst.isSelected ? otherCages(than: activeObjectID, packet: packet) : []

        func inside(_ p: SIMD3<Double>) -> Bool {
            p.z >= 0.0 && p.z <= 1.0 &&
            p.x >= norm.minX && p.x <= norm.maxX &&
            p.y >= norm.minY && p.y <= norm.maxY &&
            region?.contains(SIMD2(p.x, p.y)) != false
        }

        var result: [UInt64] = []

        switch domain {
        case .vertex:
            for v in mesh.vertices {
                let wp = inst.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position))
                guard let proj = CameraMath.project(worldPoint: wp, viewProjection: vp, viewportSize: viewport.logicalSize),
                      inside(proj) else { continue }
                if !xRay && isPointOccluded(
                    worldPoint: wp,
                    screenPoint: SIMD2<Double>(proj.x, proj.y),
                    vp: vp,
                    invVP: invVP,
                    viewportSize: viewport.logicalSize,
                    mesh: mesh,
                    meshCenterWorld: inst.worldMatrix.transformPoint(evalMesh.localBounds.center),
                    worldMatrix: inst.worldMatrix,
                    invWorld: invWorld,
                    others: others, epsilon: occlEps
                ) { continue }
                result.append(v.id)
            }

        case .edge:
            var vertWorld: [UInt64: SIMD3<Double>] = [:]
            for v in mesh.vertices {
                vertWorld[v.id] = inst.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position))
            }
            for e in mesh.edges {
                guard let w0 = vertWorld[e.v0], let w1 = vertWorld[e.v1] else { continue }
                let mid = (w0 + w1) * 0.5
                guard let proj = CameraMath.project(worldPoint: mid, viewProjection: vp, viewportSize: viewport.logicalSize),
                      inside(proj) else { continue }
                if !xRay && isPointOccluded(
                    worldPoint: mid,
                    screenPoint: SIMD2<Double>(proj.x, proj.y),
                    vp: vp,
                    invVP: invVP,
                    viewportSize: viewport.logicalSize,
                    mesh: mesh,
                    meshCenterWorld: inst.worldMatrix.transformPoint(evalMesh.localBounds.center),
                    worldMatrix: inst.worldMatrix,
                    invWorld: invWorld,
                    others: others, epsilon: occlEps
                ) { continue }
                result.append(e.id)
            }

        case .face:
            for f in mesh.faces {
                let fcLocal = mesh.faceCenter(faceID: f.id)
                let wp = inst.worldMatrix.transformPoint(fcLocal)
                guard let proj = CameraMath.project(worldPoint: wp, viewProjection: vp, viewportSize: viewport.logicalSize),
                      inside(proj) else { continue }
                if !xRay && isPointOccluded(
                    worldPoint: wp,
                    screenPoint: SIMD2<Double>(proj.x, proj.y),
                    vp: vp,
                    invVP: invVP,
                    viewportSize: viewport.logicalSize,
                    mesh: mesh,
                    meshCenterWorld: inst.worldMatrix.transformPoint(evalMesh.localBounds.center),
                    worldMatrix: inst.worldMatrix,
                    invWorld: invWorld,
                    others: others, epsilon: occlEps
                ) { continue }
                result.append(f.id)
            }
        }

        result.sort()
        return result.isEmpty ? .empty : .hit(result)
    }

    // MARK: - Internal Geometry Helpers

    /// Deterministic `UI-03` tie-breaker: nearest screen distance -> nearest depth -> lowest persistent ID.
    public static func isBetterComponentHit(_ candidate: ComponentPickHit, than current: ComponentPickHit?) -> Bool {
        guard let current else { return true }
        let screenEps = 1e-4
        if candidate.screenDistancePoints < current.screenDistancePoints - screenEps {
            return true
        }
        if abs(candidate.screenDistancePoints - current.screenDistancePoints) <= screenEps {
            let depthEps = 1e-5
            if candidate.ndcDepth < current.ndcDepth - depthEps {
                return true
            }
            if abs(candidate.ndcDepth - current.ndcDepth) <= depthEps {
                return candidate.elementID < current.elementID
            }
        }
        return false
    }

    private static func raycastInstance(
        _ instance: RenderInstance,
        in packet: RenderPacket,
        rayOrigin: SIMD3<Double>,
        rayDir: SIMD3<Double>
    ) -> ObjectPickHit? {
        guard let evalMesh = packet.meshes[instance.contentKey] else { return nil }
        let invWorld = instance.worldMatrix.inverse
        guard invWorld.isFinite else { return nil }
        guard let hit = raycastMeshLocal(
            mesh: evalMesh.meshHandle,
            worldMatrix: instance.worldMatrix,
            invWorld: invWorld,
            rayOrigin: rayOrigin,
            rayDir: rayDir
        ) else {
            return nil
        }
        return ObjectPickHit(
            objectID: instance.objectID,
            pickID: instance.pickID,
            worldPoint: hit.worldPoint,
            worldNormal: hit.worldNormal,
            distance: hit.worldDistance,
            faceID: hit.faceID
        )
    }

    private static func raycastMeshLocal(
        mesh: MeshHandle,
        worldMatrix: simd_double4x4,
        invWorld: simd_double4x4,
        rayOrigin: SIMD3<Double>,
        rayDir: SIMD3<Double>
    ) -> (worldPoint: SIMD3<Double>, worldNormal: SIMD3<Double>, worldDistance: Double, faceID: UInt64)? {
        let localOrigin = invWorld.transformPoint(rayOrigin)
        let localDirRaw = invWorld.transformDirection(rayDir)
        guard let localDir = localDirRaw.normalized() else { return nil }
        guard let hit = mesh.raycast(origin: localOrigin, direction: localDir) else { return nil }
        let worldPt = worldMatrix.transformPoint(hit.point)
        let worldNorm = worldMatrix.transformNormal(hit.normal)
        let worldDist = simd_dot(worldPt - rayOrigin, rayDir)
        guard worldDist >= 0.0 else { return nil }
        return (worldPt, worldNorm, worldDist, hit.faceID)
    }

    private struct Cage {
        let mesh: MeshHandle
        let world: simd_double4x4
        let inverse: simd_double4x4
    }

    private static func otherCages(than active: ObjectID, packet: RenderPacket) -> [Cage] {
        packet.instances.compactMap { instance in
            guard instance.viewportVisible, instance.isSelected, instance.objectID != active,
                  let mesh = packet.meshes[instance.editCageContentKey ?? instance.contentKey]?.meshHandle,
                  instance.worldMatrix.inverse.isFinite else { return nil }
            return Cage(mesh: mesh, world: instance.worldMatrix, inverse: instance.worldMatrix.inverse)
        }
    }

    private static func isPointOccluded(
        worldPoint: SIMD3<Double>,
        screenPoint: SIMD2<Double>,
        vp: simd_double4x4,
        invVP: simd_double4x4,
        viewportSize: SIMD2<Double>,
        mesh: MeshHandle,
        meshCenterWorld: SIMD3<Double>,
        worldMatrix: simd_double4x4,
        invWorld: simd_double4x4,
        others: [Cage], epsilon: Double
    ) -> Bool {
        func testAtScreen(_ sPt: SIMD2<Double>, targetWorld: SIMD3<Double>) -> Bool? {
            guard let ray = CameraMath.screenRay(
                screenPoint: sPt,
                inverseViewProjection: invVP,
                viewportSize: viewportSize
            ) else {
                return nil
            }
            let targetDist = simd_dot(targetWorld - ray.origin, ray.direction)
            guard targetDist > epsilon else { return false }
            for other in others {
                if let hit = raycastMeshLocal(mesh: other.mesh, worldMatrix: other.world, invWorld: other.inverse,
                                              rayOrigin: ray.origin, rayDir: ray.direction),
                   hit.worldDistance < targetDist - epsilon { return true }
            }
            guard let hit = raycastMeshLocal(
                mesh: mesh,
                worldMatrix: worldMatrix,
                invWorld: invWorld,
                rayOrigin: ray.origin,
                rayDir: ray.direction
            ) else {
                return nil
            }
            return hit.worldDistance < (targetDist - epsilon)
        }

        if let direct = testAtScreen(screenPoint, targetWorld: worldPoint) {
            return direct
        }

        // Exact silhouette edge/corner fallback: nudge minimally toward mesh center so
        // ray-triangle boundary precision never leaks occluded back corners.
        let toCenter = meshCenterWorld - worldPoint
        if let dir = toCenter.normalized() {
            let nudgedWorld = worldPoint + dir * (epsilon * 0.25)
            if let nudgedProj = CameraMath.project(worldPoint: nudgedWorld, viewProjection: vp, viewportSize: viewportSize) {
                if let nudgedResult = testAtScreen(SIMD2<Double>(nudgedProj.x, nudgedProj.y), targetWorld: worldPoint) {
                    return nudgedResult
                }
            }
        }
        return false
    }

    private static func pointToSegmentDistance(
        point p: SIMD2<Double>,
        a: SIMD2<Double>,
        b: SIMD2<Double>
    ) -> (distance: Double, t: Double) {
        let ab = b - a
        let lenSq = ab.x * ab.x + ab.y * ab.y
        if lenSq < 1e-12 {
            return (hypot(p.x - a.x, p.y - a.y), 0.0)
        }
        let rawT = ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / lenSq
        let t = min(max(rawT, 0.0), 1.0)
        let closest = a + ab * t
        return (hypot(p.x - closest.x, p.y - closest.y), t)
    }

    private static func triangleIntersectsRect(
        _ p0: SIMD2<Double>,
        _ p1: SIMD2<Double>,
        _ p2: SIMD2<Double>,
        minX: Double, minY: Double, maxX: Double, maxY: Double
    ) -> Bool {
        // Quick AABB rejection
        let tMinX = min(p0.x, min(p1.x, p2.x))
        let tMaxX = max(p0.x, max(p1.x, p2.x))
        let tMinY = min(p0.y, min(p1.y, p2.y))
        let tMaxY = max(p0.y, max(p1.y, p2.y))
        if tMaxX < minX || tMinX > maxX || tMaxY < minY || tMinY > maxY {
            return false
        }

        // 1. Any triangle vertex inside rect
        func ptInRect(_ p: SIMD2<Double>) -> Bool {
            p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
        }
        if ptInRect(p0) || ptInRect(p1) || ptInRect(p2) { return true }

        // 2. Any rect corner inside triangle
        let corners = [
            SIMD2<Double>(minX, minY),
            SIMD2<Double>(maxX, minY),
            SIMD2<Double>(maxX, maxY),
            SIMD2<Double>(minX, maxY)
        ]
        for c in corners where pointInTriangle2D(c, p0, p1, p2) {
            return true
        }

        // 3. Any triangle edge intersects any rect edge
        let triEdges = [(p0, p1), (p1, p2), (p2, p0)]
        let rectEdges = [
            (corners[0], corners[1]),
            (corners[1], corners[2]),
            (corners[2], corners[3]),
            (corners[3], corners[0])
        ]
        for (a, b) in triEdges {
            for (c, d) in rectEdges {
                if segmentsIntersect2D(a, b, c, d) {
                    return true
                }
            }
        }
        return false
    }

    private static func pointInTriangle2D(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Bool {
        func cross2(_ u: SIMD2<Double>, _ v: SIMD2<Double>) -> Double { u.x * v.y - u.y * v.x }
        let d1 = cross2(b - a, p - a)
        let d2 = cross2(c - b, p - b)
        let d3 = cross2(a - c, p - c)
        let hasNeg = (d1 < 0) || (d2 < 0) || (d3 < 0)
        let hasPos = (d1 > 0) || (d2 > 0) || (d3 > 0)
        return !(hasNeg && hasPos)
    }

    private static func segmentsIntersect2D(_ p1: SIMD2<Double>, _ p2: SIMD2<Double>, _ p3: SIMD2<Double>, _ p4: SIMD2<Double>) -> Bool {
        func orient(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let o1 = orient(p1, p2, p3)
        let o2 = orient(p1, p2, p4)
        let o3 = orient(p3, p4, p1)
        let o4 = orient(p3, p4, p2)
        return (o1 * o2 <= 0.0) && (o3 * o4 <= 0.0)
    }
}
