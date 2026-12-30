import Foundation
import CryptoKit
import os
import Synchronization
import simd
import PolyCore
import PolyGeometry

public enum SceneEvaluationMode: Sendable {
    case incremental
    /// Avoid all inter-evaluation caches and run branches sequentially.
    case reference
    /// Compare each result to a clean solve, discard caches on drift, and return the clean result.
    case differential
}

public extension TransactionHistory {
    /// Capture before dispatching a solve. A selection, an animation frame
    /// or a committed mesh edit alone never opts into transient residency.
    var hasMeshPreview: Bool { previewSession?.latestOutcome?.changes.meshes.isEmpty == false }
}

private final class PreviewCancellation: Sendable {
    private let flag = OSAllocatedUnfairLock(initialState: false)
    var isCancelled: Bool { flag.withLock { $0 } }
    func cancel() { flag.withLock { $0 = true } }
}

/// One session per editor window. Submission and publication use the same executor:
/// a later revision, camera or selection change cancels all older requests.
@MainActor
public final class ScenePreviewSession {
    private let evaluator: SceneEvaluator
    private var pending: PreviewCancellation?
    private var following: PreviewCancellation?
    private var newest: (@MainActor () -> Void)?
    private var closed = false

    public init(evaluator: SceneEvaluator = SceneEvaluator()) { self.evaluator = evaluator }

    public func cancel() {
        pending?.cancel()
        pending = nil
        following?.cancel()
        following = nil
        newest = nil
    }

    /// Shows a value that changes faster than the scene can be solved, such as a dragged bone. Unlike `submit`, a
    /// newer request lets the running one finish and appear, then takes its place in line. Requests in between are
    /// skipped, and the newest always follows. `cancel` drops everything that has not appeared.
    /// - Returns: False when the session is closed, so that the caller evaluates by itself.
    @discardableResult
    public func follow(
        snapshot: DocumentSnapshot, clipID: ClipID? = nil, frame: Int,
        selection: SelectionState = SelectionState(), cameraOverride: CameraOverride? = nil,
        cameraObjectID: ObjectID? = nil, aspectRatio: Double? = nil, quality: EvaluationQuality = .viewport,
        meshPreview: Bool = false,
        publish: @escaping @MainActor (RenderPacket) -> Void
    ) -> Bool {
        guard !closed else { return false }
        pending?.cancel()
        pending = nil
        let start: @MainActor () -> Void = { [weak self] in
            guard let self else { return }
            let token = PreviewCancellation(), evaluator = self.evaluator
            self.following = token
            let clip = clipID ?? snapshot.renderSettings.activeClipID
            let tick = clip.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24)
            Task { [weak self] in
                let packet = await Task.detached(priority: .userInitiated) {
                    evaluator.solve(snapshot: snapshot, clipID: clip, tick: tick, quality: quality,
                        selection: selection, cameraOverride: cameraOverride, cameraObjectID: cameraObjectID,
                        aspectRatio: aspectRatio, maxTriangles: ModifierStackEvaluator.defaultMaxTriangles, meshPreview: meshPreview, cancellation: token)
                }.value
                guard let self, self.following === token else { return }
                self.following = nil
                let next = self.newest
                self.newest = nil
                next?()
                if let packet { publish(packet) }
            }
        }
        if following == nil { start() } else { newest = start }
        return true
    }

    public func close() {
        closed = true
        cancel()
    }

    @discardableResult
    public func submit(
        snapshot: DocumentSnapshot, clipID: ClipID? = nil, frame: Int,
        selection: SelectionState = SelectionState(), cameraOverride: CameraOverride? = nil,
        cameraObjectID: ObjectID? = nil, aspectRatio: Double? = nil,
        history: TransactionHistory? = nil, quality: EvaluationQuality = .viewport,
        publish: @escaping @MainActor (RenderPacket) -> Void
    ) -> Task<Void, Never>? {
        guard !closed else { return nil }
        cancel()
        let request = history?.request
        let meshPreview = history?.hasMeshPreview == true
        // An active preview may have a provisional revision distinct from its base.
        if let history {
            let active = history.effectiveSnapshot
            guard active.documentID == snapshot.documentID, active.revision == snapshot.revision else { return nil }
        }
        let token = PreviewCancellation()
        pending = token
        let clip = clipID ?? snapshot.renderSettings.activeClipID
        let tick = clip.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24)
        return Task { [weak self, weak history, evaluator] in
            guard !token.isCancelled, !Task.isCancelled else { return }
            let packet = await Task.detached(priority: .userInitiated) {
                evaluator.solve(snapshot: snapshot, clipID: clip, tick: tick, quality: quality,
                    selection: selection, cameraOverride: cameraOverride, cameraObjectID: cameraObjectID,
                    aspectRatio: aspectRatio, maxTriangles: ModifierStackEvaluator.defaultMaxTriangles, meshPreview: meshPreview,
                    cancellation: token)
            }.value
            guard let self, self.pending === token, !Task.isCancelled, let packet else { return }
            self.pending = nil
            if let request, history?.accepts(request) != true { return }
            publish(packet)
        }
    }
}

/// Bound worker count across concurrent calls. Keep packet assembly in object order even
/// when independent deformation and geometry jobs complete in another order.
private final class MeshBranchScheduler: Sendable {
    private struct State: Sendable {
        var active = 0
        var interactive: [DispatchSemaphore] = []
        var background: [DispatchSemaphore] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    let width: Int

    init(width: Int) {
        self.width = max(1, min(width, ProcessInfo.processInfo.activeProcessorCount))
    }

    private func enter(interactive: Bool) {
        let ticket = state.withLock { state -> DispatchSemaphore? in
            if state.active < width {
                state.active += 1
                return nil
            }
            let waiter = DispatchSemaphore(value: 0)
            if interactive { state.interactive.append(waiter) } else { state.background.append(waiter) }
            return waiter
        }
        ticket?.wait()
    }

    private func leave() {
        let next = state.withLock { state -> DispatchSemaphore? in
            if !state.interactive.isEmpty { return state.interactive.removeFirst() }
            if !state.background.isEmpty { return state.background.removeFirst() }
            state.active -= 1
            return nil
        }
        next?.signal()
    }

    func map<Output: Sendable>(
        ids: [ObjectID], quality: EvaluationQuality, cancellation: PreviewCancellation?,
        evaluate: @Sendable @escaping (ObjectID) -> Output?
    ) -> (values: [ObjectID: Output], wait: Double) {
        guard !ids.isEmpty else { return ([:], 0) }
        let jobs = min(width, ids.count)
        let result = OSAllocatedUnfairLock(initialState: (values: [ObjectID: Output](), wait: 0.0))
        let start = DispatchTime.now().uptimeNanoseconds
        // Synchronous callers may themselves occupy every Swift cooperative worker.
        // Participate in the work directly instead of waiting for an enqueued operation.
        // Each lane takes the next waiting run of objects, so one costly object cannot hold up
        // others while lanes sit idle. Neighbors are often copies that share a cache entry, so
        // large scenes keep them in one lane. Results are keyed by object, never by timing.
        let run = max(1, ids.count / (jobs * 16))
        let next = Atomic<Int>(0)
        func lane(_: Int) {
            enter(interactive: quality != .full)
            defer { leave() }
            let delay = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            var values: [ObjectID: Output] = [:]
            while cancellation?.isCancelled != true {
                let first = next.wrappingAdd(run, ordering: .relaxed).oldValue
                guard first < ids.count else { break }
                for id in ids[first..<min(first + run, ids.count)] {
                    if cancellation?.isCancelled == true { break }
                    values[id] = evaluate(id)
                }
            }
            result.withLock { [values] in
                $0.wait = max($0.wait, delay)
                $0.values.merge(values, uniquingKeysWith: { _, last in last })
            }
        }
        if jobs == 1 { lane(0) }
        else { DispatchQueue.concurrentPerform(iterations: jobs, execute: lane) }
        return result.withLock { $0 }
    }
}

// MARK: - Scene Evaluator & Content-Addressed Evaluation Cache (ARCH-02 / ARCH-03)

/// Thread-safe dependency-aware scene evaluator with content-addressed LRU caches for
/// modifier stack outputs and triangulated display meshes.
///
/// Invalidation guarantees (`ARCH-03`):
/// - Evaluated stacks use the base mesh, graph, enabled modifiers, relevant time,
///   target matrices and meshes, quality, triangle limit and evaluator version.
/// - Display meshes use the evaluated mesh content hash.
/// - Independent view and selection edits reuse resident geometry.
public final class SceneEvaluator: Sendable {
    private static let geometryTrace = OSSignposter(subsystem: "com.macpoly.geometry", category: "Stack")
    public static let defaultMaxCacheBytes: Int = 512 * 1024 * 1024 // 512 MiB

    // Content keys stay unchanged. A preview serial only governs admission.
    private struct CacheEpoch: Sendable {
        let generation: UInt64
        let previewSerial: UInt64?
    }

    private struct StackCacheEntry: Sendable {
        var previewOwner: DocumentID?
        let result: EvaluatedStackResult
        let evaluatedMeshHash: String
        let localBounds: BoundingBox3d
        let estimatedBytes: Int
        let residency: ResourceLease
        var lastAccess: UInt64
    }

    private struct DisplayCacheEntry: Sendable {
        var previewOwner: DocumentID?
        let displayMesh: DisplayMeshHandle
        let diagnostics: [DiagnosticItem]
        let triangleCount: Int
        let estimatedBytes: Int
        let residency: ResourceLease
        var lastAccess: UInt64
    }

    /// Compare the exact deformation inputs. Collections retain immutable buffers by
    /// value, avoiding per-frame serialization of sparse weights and morph deltas.
    private struct DeformationInput: Sendable, Equatable {
        let documentID: DocumentID
        let meshHash: String
        let directDisplay: Bool
        let keepsFolds: Bool
        let shapeKeys: [ShapeKey]
        /// The keys only name their areas. Painting changes these.
        let shapeAreas: [String]
        let weights: [Double]
        let binding: MeshSkinBinding?
        let joints: [JointNode]?
        var jointMatrices: [JointID: simd_double4x4]?
        let rigPlace: simd_double4x4?
        let world: simd_double4x4?
        var scopedToBinding = false

        // Compare solved world matrices, so a parent or IK change still
        // invalidates its weighted descendants. Corrective weights above
        // remain part of the key even for a driver with no painted vertices.
        mutating func keepWeightedPose(previous: Self?, mesh: MeshHandle) {
            guard let binding, let joints, let matrices = jointMatrices,
                  joints.count > 1, matrices.count == joints.count,
                  binding.vertexWeights.count == mesh.vertexCount else { return }

            // The prior key already names the exact subset for unchanged
            // weights and joint order. Never scan every vertex on a cache hit.
            if let previous, previous.scopedToBinding, previous.meshHash == meshHash, previous.binding == binding,
               previous.joints == joints, let known = previous.jointMatrices {
                if known.count < matrices.count {
                    var subset = [JointID: simd_double4x4](minimumCapacity: known.count)
                    for id in known.keys {
                        guard let matrix = matrices[id] else { return }
                        subset[id] = matrix
                    }
                    jointMatrices = subset
                }
                scopedToBinding = true
                return
            }

            var used = [Bool](repeating: false, count: joints.count)
            for vertex in mesh.vertices {
                guard let row = binding.vertexWeights[vertex.id] else { return }
                var hasWeight = false
                for slot in row.slots {
                    let w = row.share(slot)
                    guard w.isFinite, w >= 0, w <= 1 else { return }
                    if w == 0 { continue }
                    let index = Int(row.joint(slot))
                    guard joints.indices.contains(index) else { return }
                    used[index] = true
                    hasWeight = true
                }
                guard hasWeight else { return }
            }
            var subset = [JointID: simd_double4x4]()
            for i in joints.indices where used[i] {
                let id = joints[i].id
                guard let matrix = matrices[id] else { return }
                subset[id] = matrix
            }
            guard !subset.isEmpty else { return }
            if subset.count < matrices.count { jointMatrices = subset }
            scopedToBinding = true
        }
    }

    private struct DeformationEntry: Sendable {
        let input: DeformationInput
        let positionKey: String?
        let mesh: MeshHandle
        let estimatedBytes: Int
        let residency: ResourceLease
        var lastAccess: UInt64
        // Highest preview serial that produced or reused this exact input.
        var lastPreviewUse: UInt64
    }

    private struct CacheState: Sendable {
        var maxCacheBytes: Int
        var packetSerial: UInt64 = 0
        var accessClock: UInt64 = 0
        var generation: UInt64 = 0
        // Overlapping requests must share a single in-flight computation. The
        // newest solve sweeps the whole batch, then closes admission to late
        // workers. A committed solve closes preview admission immediately.
        struct PreviewBatch: Sendable {
            var first: UInt64
            var newest: UInt64
            // One temporary result per edited object. Dropping the batch releases
            // its leases without displacing the pre-gesture deformation.
            var deformations: [ObjectID: DeformationEntry] = [:]
        }
        var previews: [DocumentID: PreviewBatch] = [:]

        func accepts(_ epoch: CacheEpoch, documentID: DocumentID) -> Bool {
            guard generation == epoch.generation, maxCacheBytes > 0 else { return false }
            guard let serial = epoch.previewSerial else { return true }
            guard let batch = previews[documentID] else { return false }
            return serial >= batch.first
        }

        // Entries that predate the gesture are never marked. Keep only the
        // visible working set across preview packets. The next ordinary solve
        // promotes matching entries (commit) and drops unused ones (cancel).
        mutating func finishPreview(documentID: DocumentID, serial: UInt64, continuing: Bool,
                                    stacks: Set<String>, displays: Set<String>,
                                    deformed: Set<ObjectID> = []) -> Bool {
            guard previews[documentID]?.newest == serial else { return false }
            var retired = false
            let stackKeys = stackCache.compactMap { $0.value.previewOwner == documentID ? $0.key : nil }
            let displayKeys = displayCache.compactMap { $0.value.previewOwner == documentID ? $0.key : nil }
            for key in stackKeys {
                if !stacks.contains(key) {
                    stackCache.removeValue(forKey: key)
                    retired = true
                } else if !continuing { stackCache[key]?.previewOwner = nil }
            }
            for key in displayKeys {
                if !displays.contains(key) {
                    displayCache.removeValue(forKey: key)
                    retired = true
                } else if !continuing { displayCache[key]?.previewOwner = nil }
            }
            if continuing {
                previews[documentID]?.first = serial &+ 1
                // An older worker may have filled an empty slot after the newest
                // solve used the committed mesh or failed to obtain a lease.
                let unused = previews[documentID]?.deformations.compactMap { id, entry in
                    deformed.contains(id) && entry.lastPreviewUse == serial ? nil : id
                } ?? []
                for id in unused {
                    previews[documentID]?.deformations[id] = nil
                    retired = true
                }
            } else { previews[documentID] = nil }
            return retired
        }

        var transforms: (plan: TransformPlan, residency: ResourceLease)?
        var deformations: [ObjectID: DeformationEntry] = [:]
        var inFlight: [String: DispatchGroup] = [:]
        var stackCache: [String: StackCacheEntry] = [:]
        var displayCache: [String: DisplayCacheEntry] = [:]

        var estimatedTotalBytes: Int {
            let stackBytes = stackCache.values.reduce(0) { $0 + $1.estimatedBytes }
            let displayBytes = displayCache.values.reduce(0) { $0 + $1.estimatedBytes }
            let deformBytes = deformations.values.reduce(0) { $0 + $1.estimatedBytes }
            let previewBytes = previews.values.reduce(0) { bytes, batch in
                bytes + batch.deformations.values.reduce(0) { $0 + $1.estimatedBytes }
            }
            return stackBytes + displayBytes + deformBytes + previewBytes + (transforms?.plan.estimatedBytes ?? 0)
        }
    }

    private let state: OSAllocatedUnfairLock<CacheState>

    public let mode: SceneEvaluationMode
    public let resourceBroker: ResourceBroker
    public let priority: ResourcePriority
    public let particles: ParticlePlayback
    private let scheduler: MeshBranchScheduler
    private let portraitCreases = PortraitCreases()
    private let surfaceDiagnostics = SurfaceDiagnosticCache()
    private let meshMotions = MeshMotionPlayback()
    private let roundedMeshes = RoundedMeshes()

    public init(maxCacheBytes: Int = defaultMaxCacheBytes, mode: SceneEvaluationMode = .incremental,
                maxConcurrentBranches: Int = 8, resourceBroker: ResourceBroker = .shared,
                priority: ResourcePriority = .foreground, particles: ParticlePlayback = .waits) {
        self.mode = mode
        self.particles = particles
        self.resourceBroker = resourceBroker
        self.priority = priority
        self.scheduler = MeshBranchScheduler(width: maxConcurrentBranches)
        self.state = OSAllocatedUnfairLock(initialState: CacheState(maxCacheBytes: max(0, maxCacheBytes)))
    }

    /// Current cache memory budget in bytes. Setting a smaller budget immediately evicts unreferenced LRU entries.
    public var maxCacheBytes: Int {
        get { state.withLock { $0.maxCacheBytes } }
        set {
            state.withLock { s in
                s.maxCacheBytes = max(0, newValue)
                Self.evictUnreferencedLRU(state: &s, protectedStackKeys: [], protectedDisplayKeys: [])
            }
        }
    }

    /// Clears all derived stack and display mesh caches.
    public func clearCaches() {
        portraitCreases.clear()
        surfaceDiagnostics.clear()
        meshMotions.clear()
        roundedMeshes.clear()
        state.withLock { s in
            s.generation &+= 1
            s.previews.removeAll()
            s.transforms = nil
            s.deformations.removeAll()
            s.stackCache.removeAll()
            s.displayCache.removeAll()
        }
    }

    /// Current cache residency snapshot.
    public func cacheSummary() -> (cachedStackCount: Int, cachedDisplayCount: Int, estimatedCacheBytes: Int) {
        state.withLock { s in
            (s.stackCache.count, s.displayCache.count, s.estimatedTotalBytes)
        }
    }

    /// Prepares the visible meshes of an armature for posing, so that the first step of a drag is as quick as the next.
    /// Safe to call away from the main thread, and cheap to repeat.
    public static func prepareBending(_ snapshot: DocumentSnapshot, skeletonID: SkeletonID) {
        for id in snapshot.objectOrder where !Task.isCancelled {
            guard let data = snapshot.objects[id]?.kind.meshData, data.skinBinding?.skeletonID == skeletonID,
                  snapshot.effectiveViewportVisible(objectID: id) else { continue }
            (snapshot.sculpts[data.meshID]?.visibleMesh ?? snapshot.meshes[data.meshID])?.prepareForBending()
        }
    }

    // MARK: - Scene Evaluation Entry Points

    /// Evaluates a document snapshot at a specific integer `frame` (using clip FPS or 24 fps default).
    public func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID? = nil,
        frame: Int,
        quality: EvaluationQuality = .viewport,
        selection: SelectionState = SelectionState(),
        cameraOverride: CameraOverride? = nil,
        cameraObjectID: ObjectID? = nil,
        aspectRatio: Double? = nil,
        maxTriangles: Int = ModifierStackEvaluator.defaultMaxTriangles,
        changes: DocumentChangeSet? = nil,
        meshPreview: Bool = false
    ) -> RenderPacket {
        let effectiveClipID = clipID ?? snapshot.renderSettings.activeClipID
        let tick = effectiveClipID.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24)
        return evaluate(
            snapshot: snapshot,
            clipID: effectiveClipID,
            tick: tick,
            quality: quality,
            selection: selection,
            cameraOverride: cameraOverride,
            cameraObjectID: cameraObjectID,
            aspectRatio: aspectRatio,
            maxTriangles: maxTriangles,
            changes: changes,
            meshPreview: meshPreview
        )
    }

    /// Evaluates an immutable `DocumentSnapshot` at `tick` into an immutable `RenderPacket`.
    /// Never holds the cache lock while running geometry evaluation or display triangulation.
    public func evaluate(
        snapshot: DocumentSnapshot,
        clipID: ClipID? = nil,
        tick: Int64 = 0,
        quality: EvaluationQuality = .viewport,
        selection: SelectionState = SelectionState(),
        cameraOverride: CameraOverride? = nil,
        cameraObjectID: ObjectID? = nil,
        aspectRatio: Double? = nil,
        maxTriangles: Int = ModifierStackEvaluator.defaultMaxTriangles,
        changes: DocumentChangeSet? = nil,
        meshPreview: Bool = false
    ) -> RenderPacket {
        // Synchronous requests have no cancellation token and always return a packet.
        var packet = solve(snapshot: snapshot, clipID: clipID, tick: tick, quality: quality,
                           selection: selection, cameraOverride: cameraOverride, cameraObjectID: cameraObjectID,
                           aspectRatio: aspectRatio, maxTriangles: maxTriangles, meshPreview: meshPreview, cancellation: nil)!
        // Hints describe the transaction. Cache validity always uses the actual sampled inputs.
        if let changes, changes.documentID == snapshot.documentID, changes.toRevision == snapshot.revision {
            packet.stats.changeDomains = changes.domains
            packet.stats.changedObjects = changes.objects.count
            packet.stats.changedVertexSpan = changes.meshes.values.reduce(0) { $0 + $1.vertices.count }
        }
        return packet
    }

    /// Change only the editor camera on an already evaluated, immutable scene.
    /// The caller must request a new evaluation for *any* change to the scene,
    /// time, quality or selection. Never infer that from a document revision.
    public func reproject(_ packet: RenderPacket, cameraOverride: CameraOverride) -> RenderPacket {
        reproject(packet, camera: Self.editorCamera(cameraOverride))
    }

    public func reproject(_ packet: RenderPacket, camera: EvaluatedCamera) -> RenderPacket {
        let start = CFAbsoluteTimeGetCurrent()
        let serial = state.withLock { state in
            state.packetSerial &+= 1
            return state.packetSerial
        }
        // Derive relative coordinates from double-precision world matrices on
        // every orbit step. Accumulating Float deltas would drift at large offsets.
        func rebased(_ source: RenderInstance) -> RenderInstance {
            var instance = source
            instance.cameraRelativeModelMatrix = RenderMathHelpers.cameraRelativeModelMatrix(
                worldMatrix: source.worldMatrix, cameraPositionWorld: camera.position)
            return instance
        }
        let instances = packet.instances.map(rebased)
        let batches = packet.instanceBatches.map {
            var result = RenderInstanceBatch(prototype: rebased($0.prototype), placements: $0.placements,
                                             generation: $0.generation, isParticles: $0.isParticles)
            result.sharedPlacements = $0.sharedPlacements
            return result
        }
        let lights = packet.lights.map { light in
            var result = light
            result.cameraRelativePosition = SIMD3<Float>(light.worldPosition - camera.position)
            return result
        }
        let cache = cacheSummary()
        var stats = EvaluationStats(visibleTriangleCount: packet.stats.visibleTriangleCount,
                                    cachedMeshCount: cache.cachedStackCount, estimatedCacheBytes: cache.estimatedCacheBytes)
        stats.placementCount = packet.stats.placementCount
        stats.placementBytes = packet.stats.placementBytes
        stats.prototypeBytes = packet.stats.prototypeBytes
        stats.lastEvaluationMilliseconds = (CFAbsoluteTimeGetCurrent() - start) * 1000
        var result = RenderPacket(
            documentID: packet.documentID, documentRevision: packet.documentRevision, packetSerial: serial,
            evaluatedTick: packet.evaluatedTick, clipID: packet.clipID, quality: packet.quality,
            cameraPositionWorld: camera.position, activeCamera: camera, lights: lights,
            environment: packet.environment, shaderAOVs: packet.shaderAOVs, filmColor: packet.filmColor,
            calibratedLighting: packet.calibratedLighting, realisticSurfaces: packet.realisticSurfaces, meshes: packet.meshes, instances: instances,
            pickIDToObjectID: packet.pickIDToObjectID, materials: packet.materials, images: packet.images,
            sceneBounds: packet.sceneBounds, hasBlockingErrors: packet.hasBlockingErrors,
            diagnostics: packet.diagnostics, stats: stats, evaluatedPose: packet.evaluatedPose,
            worldMatrices: packet.worldMatrices, skeletons: packet.skeletons, instanceBatches: batches,
            realizedSources: packet.realizedSources, volumes: packet.volumes)
        result.sceneIdentity = packet.sceneIdentity
        result.awaitsParticles = packet.awaitsParticles
        return result
    }

    fileprivate func solve(
        snapshot: DocumentSnapshot, clipID: ClipID?, tick: Int64, quality: EvaluationQuality,
        selection: SelectionState, cameraOverride: CameraOverride?, cameraObjectID: ObjectID?,
        aspectRatio: Double?, maxTriangles: Int, meshPreview: Bool, cancellation: PreviewCancellation?
    ) -> RenderPacket? {
        guard cancellation?.isCancelled != true else { return nil }
        if mode != .reference && resourceBroker.snapshot.pressure == .critical { clearCaches() }
        let (serial, epoch) = state.withLock { s in
            s.packetSerial &+= 1
            if mode != .reference, meshPreview || s.previews[snapshot.documentID] != nil {
                let serial = s.packetSerial
                s.previews[snapshot.documentID, default: .init(first: serial, newest: serial)].newest = serial
                if !meshPreview { s.previews[snapshot.documentID]?.first = serial }
            }
            return (s.packetSerial, CacheEpoch(generation: s.generation, previewSerial: meshPreview ? s.packetSerial : nil))
        }
        func run(reference: Bool) -> RenderPacket? {
            buildPacket(snapshot: snapshot, clipID: clipID, tick: tick, quality: quality,
                        selection: selection, cameraOverride: cameraOverride, cameraObjectID: cameraObjectID,
                        aspectRatio: aspectRatio, maxTriangles: maxTriangles, cancellation: cancellation,
                        serial: serial, epoch: epoch, reference: reference)
        }
        guard let packet = run(reference: mode == .reference) else {
            state.withLock {
                _ = $0.finishPreview(documentID: snapshot.documentID, serial: serial, continuing: false, stacks: [], displays: [])
            }
            return nil
        }
        guard mode == .differential, let clean = run(reference: true) else { return packet }
        return verify(packet, against: clean)
    }

    func verify(_ packet: RenderPacket, against reference: RenderPacket) -> RenderPacket {
        let differences = packet.differences(from: reference)
        var clean = reference
        guard !differences.isEmpty else { return packet }
        clearCaches()
        clean.stats.replayDifferences = differences
        return clean
    }

    private func buildPacket(
        snapshot: DocumentSnapshot, clipID: ClipID?, tick: Int64, quality: EvaluationQuality,
        selection: SelectionState, cameraOverride: CameraOverride?, cameraObjectID: ObjectID?,
        aspectRatio: Double?, maxTriangles: Int, cancellation: PreviewCancellation?,
        serial: UInt64, epoch: CacheEpoch, reference: Bool
    ) -> RenderPacket? {
        let startTime = CFAbsoluteTimeGetCurrent()
        let previous: TransformPlan? = reference ? nil : state.withLock {
            $0.transforms?.plan ?? TransformPlan(documentID: snapshot.documentID)
        }

        // 1. Stateless functional pose & world hierarchy evaluation
        let animResult = AnimationEvaluator.evaluateWithDiagnostics(
            snapshot: snapshot,
            clipID: clipID,
            tick: tick
        )
        let pose = animResult.pose
        let document = snapshot
        let moved = meshMotions.playing(pose.projectedSnapshot(from: snapshot), clipID: clipID, tick: tick, reference: reference)
        // Meshes that a simulation moves, as they were modelled.
        let authored = Dictionary(uniqueKeysWithValues: snapshot.meshMotions.keys.compactMap { id in
            snapshot.objects[id]?.kind.meshData.flatMap { snapshot.meshes[$0.meshID] }.map { (id, $0) }
        })
        let snapshot = moved.snapshot.showingModifiers(quality: quality, selection: selection)
        let plan: TransformPlan
        let worldMatrices: [ObjectID: simd_double4x4]
        let timeSeconds = TimeClock.ticksToSeconds(tick)
        let fps = clipID.flatMap { snapshot.clips[$0]?.fps } ?? 24
        let frame = clipID.flatMap { snapshot.clips[$0]?.nearestFrame(atTick: tick) } ?? TimeClock.nearestFrame(forTicks: tick, fps: fps)
        var diagnostics = animResult.diagnostics + moved.diagnostics
        if snapshot.geometrySources.values.contains(where: { if case .splats = $0 { return true }; return false }) {
            diagnostics.append(.init(code: "SPZ_PROXY", severity: .warning, message: SPZSource.proxyMessage))
        }
        let effectiveAspect = aspectRatio ?? snapshot.renderSettings.aspectRatio
        var evaluatedSkeletons: [EvaluatedSkeleton] = []
        var evaluatedSkeletonsByID: [SkeletonID: EvaluatedSkeleton] = [:]
        do {
            plan = try ConstraintEvaluator.resolve(snapshot: snapshot, pose: pose, previous: previous)
            worldMatrices = plan.matrices
            // Object targets must be final before FK and IK solve. Never expose a partially solved rig.
            let curves = snapshot.rigCurves
            for id in snapshot.skeletons.keys.sorted() {
                guard let skeleton = snapshot.skeletons[id] else { continue }
                // One that carries objects was solved between them.
                let result = try plan.skeletons[id] ?? SkinningEvaluator.checkedSkeleton(
                    skeleton, pose: pose, objectWorldMatrices: worldMatrices, curves: curves)
                evaluatedSkeletons.append(result)
                evaluatedSkeletonsByID[id] = result
            }
            diagnostics += plan.missing + evaluatedSkeletons.flatMap(\.missing)
        } catch {
            // World evaluation failed before the normal end-of-packet sweep.
            if !reference {
                state.withLock {
                    _ = $0.finishPreview(documentID: snapshot.documentID, serial: serial, continuing: false, stacks: [], displays: [])
                }
            }
            let diagnostic = (error as? WorldEvaluationError)?.diagnostic ?? DiagnosticItem(
                code: "EVAL_INVALID_CONSTRAINT", severity: .error, message: error.localizedDescription)
            diagnostics.append(diagnostic)
            let camera = Self.resolveActiveCamera(snapshot: snapshot, clipID: clipID, tick: tick, pose: pose, worldMatrices: [:],
                cameraOverride: cameraOverride, cameraObjectID: nil, aspectRatio: effectiveAspect)
            return RenderPacket(
                documentID: snapshot.documentID, documentRevision: snapshot.revision, packetSerial: serial,
                evaluatedTick: tick, clipID: clipID, quality: quality, cameraPositionWorld: camera.position,
                activeCamera: camera, lights: [], environment: snapshot.environment.forRendering, shaderAOVs: snapshot.shaderAOVs, filmColor: snapshot.filmColor, calibratedLighting: snapshot.calibratedLighting, realisticSurfaces: snapshot.realisticSurfaces, meshes: [:],
                instances: [], pickIDToObjectID: [:], materials: snapshot.materials, images: snapshot.images,
                sceneBounds: .empty, hasBlockingErrors: true, diagnostics: diagnostics,
                stats: EvaluationStats(lastEvaluationMilliseconds: (CFAbsoluteTimeGetCurrent() - startTime) * 1000),
                evaluatedPose: pose, worldMatrices: [:])
        }

        var hasBlockingErrors = animResult.hasErrors

        // 2. Resolve active camera (editor override, explicit cameraObjectID, marker camera, renderSettings active camera, or fallback)
        let activeCamera = Self.resolveActiveCamera(
            snapshot: snapshot,
            clipID: clipID,
            tick: tick,
            pose: pose,
            worldMatrices: worldMatrices,
            cameraOverride: cameraOverride,
            cameraObjectID: cameraObjectID,
            aspectRatio: effectiveAspect
        )
        let cameraPosWorld = activeCamera.position

        // 3. Evaluate lights
        let orderedObjectIDs = Self.orderedObjects(in: snapshot)
        let lights = Self.evaluateLights(
            snapshot: snapshot, orderedObjectIDs: orderedObjectIDs,
            pose: pose,
            worldMatrices: worldMatrices,
            cameraPositionWorld: cameraPosWorld
        )

        for host in snapshot.grooms.keys.sorted() where snapshot.objects[host]?.kind.meshData == nil {
            diagnostics.append(.init(code: "GROOM_MISSING_SURFACE", severity: .error,
                message: "A groom references a deleted mesh surface.", targetEntity: host.uuidString,
                suggestedAction: "Restore or rebind the emitter before rendering."))
            hasBlockingErrors = true
        }

        // 4. Evaluate mesh instances using content-addressed stack & display caches
        var reusedModifierStages = 0
        var meshEvaluations = 0
        var meshCacheHits = 0
        var deformations = 0
        var deformationHits = 0
        var allocatedMeshBytes = 0
        var allocatedDisplayBytes = 0
        var displayTriangulations = 0
        var displayCacheHits = 0
        var visibleTriangleCount = 0

        var packetMeshes: [String: EvaluatedRenderMesh] = [:]
        var instances: [RenderInstance] = []
        var instanceBatches: [RenderInstanceBatch] = []
        var realizedSources: [ObjectID: [RealizedGeometry.Source]] = [:]
        var placementCount = 0
        var prototypeBytes = 0
        var pickIDToObjectID: [UInt32: ObjectID] = [:]
        var sceneBounds = BoundingBox3d.empty
        var materials = snapshot.materials

        var protectedStackKeys = Set<String>()
        var protectedDisplayKeys = Set<String>()
        var protectedDeformationIDs = Set<ObjectID>()

        let selectedSet = Set(selection.selectedObjectIDs)
        var nextPickID: UInt32 = 1

        // Unmodified links to the same mesh share their geometry within this
        // snapshot, unless per-object AnimeLook material rounding/sharpness differs.
        var plainSources: [MeshID: ObjectID] = [:]
        var meshIDs: [ObjectID] = []
        var hosts: [(id: ObjectID, source: ObjectID)] = []
        for id in orderedObjectIDs {
            guard let data = snapshot.objects[id]?.kind.meshData else { continue }
            let hasAnimeRounding = data.materialSlots.contains { slot in
                guard let mid = slot, let anime = snapshot.materials[mid]?.anime else { return false }
                return anime.roundFaces || anime.sharpLines
            }
            if !reference, !hasAnimeRounding, data.modifiers.isEmpty, data.geometryGraph == nil,
               data.skinBinding == nil, data.shapeKeys.isEmpty {
                if let source = plainSources[data.meshID] {
                    hosts.append((id, source))
                    continue
                }
                plainSources[data.meshID] = id
            }
            meshIDs.append(id)
            hosts.append((id, id))
        }
        instances.reserveCapacity(hosts.count)
        pickIDToObjectID.reserveCapacity(hosts.count)
        let scope = snapshot.documentID.uuidString + ":"
        let skeletons = evaluatedSkeletonsByID
        let prepare: @Sendable (ObjectID) -> Branch? = { [self] oid in
            prepareBranch(oid: oid, snapshot: snapshot, pose: pose, quality: quality,
                          worldMatrices: worldMatrices, evaluatedSkeletonsByID: skeletons,
                          timeSeconds: timeSeconds, frame: frame, scope: scope, motionKeys: moved.keys,
                          maxTriangles: maxTriangles, epoch: epoch, reference: reference, authored: authored)
        }
        let branches: [ObjectID: Branch]
        let wait: Double
        var retries = PreviewRetries()
        var preBuiltDisplays: [String: PreBuiltDisplay] = [:]
        if reference {
            var computed: [ObjectID: Branch] = [:]
            for id in meshIDs { computed[id] = prepare(id) }
            branches = computed
            wait = 0
        } else {
            (branches, wait) = scheduler.map(ids: meshIDs, quality: quality, cancellation: cancellation, evaluate: prepare)
            // Pre-triangulate unique uncached display meshes in parallel across cores, keeping them locally
            // so host assembly preserves exact build/hit/byte stats and never re-triangulates when cache is denied.
            var seenHashes = Set<String>()
            var uncachedDisplays: [(mesh: MeshHandle, hash: String)] = []
            for id in meshIDs {
                guard let branch = branches[id] else { continue }
                let scopedHash = scope + branch.hash
                guard seenHashes.insert(scopedHash).inserted else { continue }
                let cached = state.withLock { $0.displayCache[scopedHash] != nil }
                if !cached { uncachedDisplays.append((branch.result.mesh, scopedHash)) }
            }
            if uncachedDisplays.count >= 2 && cancellation?.isCancelled != true {
                let items = uncachedDisplays
                let results = ParallelWork.map(count: items.count) { idx -> (String, PreBuiltDisplay)? in
                    let item = items[idx]
                    switch item.mesh.triangulateDisplay() {
                    case .success(let output):
                        let dm = output.displayMesh
                        return (item.hash, PreBuiltDisplay(
                            displayMesh: dm,
                            diagnostics: output.diagnostics,
                            triangleCount: dm.indexCount / 3,
                            bytes: Self.estimateDisplayBytes(dm)
                        ))
                    case .failure:
                        return nil
                    }
                }
                preBuiltDisplays.reserveCapacity(results.count)
                for entry in results {
                    if let (meshHash, built) = entry {
                        preBuiltDisplays[meshHash] = built
                    }
                }
            }
        }
        var collections: [CollectionID: (viewport: Bool, render: Bool, locked: Bool)] = [:]
        for (oid, source) in hosts {
            guard cancellation?.isCancelled != true else { return nil }
            guard let obj = snapshot.objects[oid] else { continue }
            guard case .mesh(let meshData) = obj.kind, let worldMatrix = worldMatrices[oid] else { continue }

            let viewportVisible, renderVisible, locked: Bool
            if reference {
                viewportVisible = snapshot.effectiveViewportVisible(objectID: oid)
                renderVisible = snapshot.effectiveRenderVisible(objectID: oid)
                locked = snapshot.effectiveLocked(objectID: oid)
            } else {
                let collection = obj.collectionID
                let flags: (viewport: Bool, render: Bool, locked: Bool)
                if let known = collections[collection] {
                    flags = known
                } else {
                    flags = (snapshot.collectionChainViewportVisible(collection),
                             snapshot.collectionChainRenderVisible(collection),
                             snapshot.collectionChainLocked(collection))
                    collections[collection] = flags
                }
                viewportVisible = obj.viewportVisible && flags.viewport && snapshot.isolatedObjectIDs?.contains(oid) != false
                renderVisible = obj.renderVisible && flags.render
                locked = obj.locked || flags.locked
            }
            let isSelected = selectedSet.contains(oid)
            let isActive = (selection.activeObjectID == oid)
            let relevantForOutput = (quality == .full) ? renderVisible : (viewportVisible || renderVisible)

            guard let baseMesh = snapshot.meshes[meshData.meshID] else {
                let diag = DiagnosticItem(
                    code: "EVAL_MISSING_MESH",
                    severity: .error,
                    message: "Object '\(obj.name)' references missing mesh \(meshData.meshID.uuidString).",
                    targetEntity: oid.uuidString,
                    suggestedAction: "Reassign a valid mesh or remove the broken object."
                )
                diagnostics.append(diag)
                if relevantForOutput {
                    hasBlockingErrors = true
                }
                continue
            }

            guard let branch = branches[source] else { continue }
            let stackResult = branch.result
            let stackKey = branch.key
            let evaluatedMeshHash = branch.hash
            let localBounds = branch.bounds
            protectedStackKeys.insert(scope + stackKey)
            if let bytes = branch.refusedStackBytes {
                retries.stacks[scope + stackKey] = PendingStack(result: stackResult, hash: evaluatedMeshHash,
                                                               bounds: localBounds, bytes: bytes)
            }
            switch branch.deformation {
            case .computed:
                deformations += 1
                protectedDeformationIDs.insert(source)
            case .reused:
                deformationHits += 1
                protectedDeformationIDs.insert(source)
            case .inactive: break
            }
            reusedModifierStages += branch.reusedStages
            allocatedMeshBytes += branch.allocatedBytes
            if branch.hit || source != oid {
                meshCacheHits += 1
            } else {
                meshEvaluations += 1
            }

            diagnostics += meshData.missingTargetNotes(on: obj, in: snapshot)
            if !stackResult.allDiagnostics.isEmpty {
                diagnostics.append(contentsOf: stackResult.allDiagnostics)
            }
            if !stackResult.isValid && relevantForOutput {
                hasBlockingErrors = true
            }

            // 4b. Retrieve or build DisplayMeshHandle keyed by evaluatedMeshHash
            protectedDisplayKeys.insert(scope + evaluatedMeshHash)
            let renderMesh: EvaluatedRenderMesh
            if let existing = packetMeshes[stackKey] {
                // Linked instance within the same packet: hits display cache too!
                if !reference && touchDisplayCache(meshHash: scope + evaluatedMeshHash) {
                    displayCacheHits += 1
                }
                renderMesh = existing
            } else {
                let scopedDisplayHash = scope + evaluatedMeshHash
                let displayOutcome: (displayMesh: DisplayMeshHandle, triangleCount: Int)
                if let pre = preBuiltDisplays.removeValue(forKey: scopedDisplayHash) {
                    displayTriangulations += 1
                    allocatedDisplayBytes += pre.bytes
                    if !pre.diagnostics.isEmpty {
                        diagnostics.append(contentsOf: pre.diagnostics)
                    }
                    storeDisplay(pre, key: scopedDisplayHash, documentID: snapshot.documentID,
                                 epoch: epoch, retries: &retries)
                    displayOutcome = (pre.displayMesh, pre.triangleCount)
                } else {
                    guard let resolved = resolveDisplayMesh(
                        mesh: stackResult.mesh,
                        meshHash: scopedDisplayHash, documentID: snapshot.documentID,
                        reference: reference, epoch: epoch, retries: &retries, allocatedBytes: &allocatedDisplayBytes,
                        displayTriangulations: &displayTriangulations,
                        displayCacheHits: &displayCacheHits,
                        diagnostics: &diagnostics
                    ) else {
                        if relevantForOutput {
                            hasBlockingErrors = true
                        }
                        continue
                    }
                    displayOutcome = resolved
                }

                var built = EvaluatedRenderMesh(
                    contentKey: stackKey,
                    evaluatedMeshHash: evaluatedMeshHash,
                    meshHandle: stackResult.mesh,
                    displayMesh: displayOutcome.displayMesh,
                    localBounds: localBounds,
                    triangleCount: displayOutcome.triangleCount,
                    vertexCount: stackResult.mesh.vertexCount,
                    isReadOnlyPreview: stackResult.mesh.isReadOnlyPreview
                )
                if evaluatedMeshHash.hasPrefix(EvaluatedRenderMesh.positionNamespace) { built.rest = baseMesh }
                packetMeshes[stackKey] = built
                renderMesh = built
            }

            // 4c. Optional base edit cage in viewport mode when modifiers are active or failing. Detail levels and nodes
            // number their faces anew as well, so tools that pick on their result would change other parts of the shape.
            let hasOtherFaces = meshData.modifiers.contains(where: \.enabled) || meshData.geometryGraph != nil || snapshot.sculpts[meshData.meshID] != nil
            var editCageKey: String? = nil
            if quality != .full && hasOtherFaces && (((isActive || isSelected) && selection.mode == .edit) || !stackResult.isValid) {
                let rawBaseMeshHash = quality.key(of: baseMesh)
                let cageKey = ModifierStackEvaluator.contentKey(
                    baseMeshHash: rawBaseMeshHash,
                    modifiers: [],
                    quality: .viewport
                )
                protectedDisplayKeys.insert(scope + rawBaseMeshHash)
                if packetMeshes[cageKey] == nil {
                    if let cageDisplay = resolveDisplayMesh(
                        mesh: baseMesh,
                        meshHash: scope + rawBaseMeshHash, documentID: snapshot.documentID,
                        reference: reference, epoch: epoch, retries: &retries, allocatedBytes: &allocatedDisplayBytes,
                        displayTriangulations: &displayTriangulations,
                        displayCacheHits: &displayCacheHits,
                        diagnostics: &diagnostics
                    ) {
                        packetMeshes[cageKey] = EvaluatedRenderMesh(
                            contentKey: cageKey,
                            evaluatedMeshHash: rawBaseMeshHash,
                            meshHandle: baseMesh,
                            displayMesh: cageDisplay.displayMesh,
                            localBounds: baseMesh.bounds,
                            triangleCount: cageDisplay.triangleCount,
                            vertexCount: baseMesh.vertexCount,
                            isReadOnlyPreview: baseMesh.isReadOnlyPreview
                        )
                    }
                }
                if packetMeshes[cageKey] != nil {
                    editCageKey = cageKey
                }
            }

            // 4d. Check material & texture resource health for relevant instances
            let materialSlots = stackResult.materialSlots ?? meshData.materialSlots
            for slot in materialSlots {
                guard let matID = slot else { continue }
                guard let mat = snapshot.materials[matID] else {
                    let diag = DiagnosticItem(
                        code: "EVAL_MISSING_MATERIAL",
                        severity: quality == .full ? .error : .warning,
                        message: "Object '\(obj.name)' references missing material \(matID.uuidString).",
                        targetEntity: oid.uuidString,
                        suggestedAction: "Assign a valid material to the material slot."
                    )
                    diagnostics.append(diag)
                    if quality == .full && renderVisible {
                        hasBlockingErrors = true
                    }
                    continue
                }
                for imgID in mat.referencedImageIDs.sorted() {
                    if let img = snapshot.images[imgID] {
                        if img.isMissingOrCorrupt {
                            let diag = DiagnosticItem(
                                code: "EVAL_CORRUPT_IMAGE",
                                severity: quality == .full ? .error : .warning,
                                message: "Material '\(mat.name)' on '\(obj.name)' uses missing or corrupt image '\(img.name)'.",
                                targetEntity: imgID.uuidString,
                                suggestedAction: "Relink or replace the missing image resource before final output."
                            )
                            diagnostics.append(diag)
                            if quality == .full && renderVisible {
                                hasBlockingErrors = true
                            }
                        }
                    } else {
                        let diag = DiagnosticItem(
                            code: "EVAL_MISSING_IMAGE",
                            severity: quality == .full ? .error : .warning,
                            message: "Material '\(mat.name)' on '\(obj.name)' references missing image \(imgID.uuidString).",
                            targetEntity: imgID.uuidString,
                            suggestedAction: "Relink or remove the missing texture binding."
                        )
                        diagnostics.append(diag)
                        if quality == .full && renderVisible {
                            hasBlockingErrors = true
                        }
                    }
                }
            }

            // 4e. Build instance transform data (Double world + Float camera-relative + inverse-transpose normal)
            let cameraRelModel = RenderMathHelpers.cameraRelativeModelMatrix(
                worldMatrix: worldMatrix,
                cameraPositionWorld: cameraPosWorld
            )
            let normalMat = RenderMathHelpers.normalMatrix(worldMatrix: worldMatrix)
            let det = simd_determinant(worldMatrix.upperLeft3x3)
            let hasNegativeScale = det.isFinite && det < 0.0
            let worldBounds = localBounds.transformed(by: worldMatrix)

            let visibleInMode = (quality == .full) ? renderVisible : viewportVisible
            if visibleInMode {
                visibleTriangleCount += renderMesh.triangleCount
                if worldBounds.isValid {
                    sceneBounds = sceneBounds.union(worldBounds)
                }
            }

            if !stackResult.realizedSources.isEmpty { realizedSources[oid] = stackResult.realizedSources }
            var instanceSets = stackResult.instanceSets
            if let groom = snapshot.grooms[oid], stackResult.isValid {
                let limit = quality.usesViewportLimits && groom.segmentCount > LiveHair.pieces ? LiveHair.pieces : nil
                let wind = PortraitBreeze.localWind(on: obj, pose: pose, world: worldMatrix)
                let steady = limit != nil && PortraitBreeze.isMarked(obj, pose: pose)
                let kind = steady ? "live breeze:" : (limit == nil ? "groom:" : "live groom:")
                var key = scope + kind + evaluatedMeshHash + ":" + groom.contentHash
                if wind != .zero { key += ":breeze:\(wind.x.bitPattern):\(wind.y.bitPattern):\(wind.z.bitPattern)" }
                protectedStackKeys.insert(key)
                do {
                    let tube: MeshHandle?
                    if !reference, let cached = lookupStackCache(key: key) {
                        tube = cached.result.mesh
                        meshCacheHits += 1
                    } else {
                        tube = try GroomGeometry.build(groom, on: stackResult.mesh, limit: limit, wind: wind,
                                                       steady: steady, broker: resourceBroker,
                                                       priority: priority, documentID: snapshot.documentID)
                        if let tube {
                            meshEvaluations += 1
                            allocatedMeshBytes += tube.estimatedMemoryBytes
                            if !reference {
                                let result = EvaluatedStackResult(mesh: tube, baseCage: tube, isValid: true,
                                                                  triangleCount: tube.faceCount, contentKey: key)
                                retries.stacks[key] = storeStackCache(key: key, documentID: snapshot.documentID,
                                    result: result, evaluatedMeshHash: tube.contentHashHex, localBounds: tube.bounds, epoch: epoch)
                            }
                        }
                    }
                    if let tube {
                        let placement = RenderPlacement(localMatrix: matrix_identity_float4x4, stableID: UInt64.max)
                        instanceSets.append(try GeometryInstanceSet(prototype: tube, placements: [placement]))
                    }
                } catch {
                    diagnostics.append(.init(code: "GROOM_EVALUATION_FAILED", severity: .error,
                        message: error.localizedDescription, targetEntity: oid.uuidString,
                        suggestedAction: "Check the guide budget or rebind roots on the evaluated surface."))
                    if relevantForOutput { hasBlockingErrors = true }
                }
            }
            for set in instanceSets where !set.placements.isEmpty {
                guard set.placements.count <= GeometryInstanceSet.limit - placementCount else {
                    diagnostics.append(DiagnosticItem(code: "EVAL_PLACEMENT_LIMIT", severity: .error,
                        message: "Document exceeds one million placements.", targetEntity: oid.uuidString))
                    if relevantForOutput { hasBlockingErrors = true }
                    break
                }
                let hash = set.prototype.contentHashHex
                let key = "prototype:" + hash
                protectedDisplayKeys.insert(scope + hash)
                if packetMeshes[key] == nil {
                    guard let display = resolveDisplayMesh(
                        mesh: set.prototype, meshHash: scope + hash, documentID: snapshot.documentID,
                        reference: reference, epoch: epoch, retries: &retries, allocatedBytes: &allocatedDisplayBytes,
                        displayTriangulations: &displayTriangulations, displayCacheHits: &displayCacheHits,
                        diagnostics: &diagnostics) else {
                        if relevantForOutput { hasBlockingErrors = true }
                        continue
                    }
                    packetMeshes[key] = EvaluatedRenderMesh(contentKey: key, evaluatedMeshHash: hash,
                        meshHandle: set.prototype, displayMesh: display.displayMesh, localBounds: set.prototype.bounds,
                        triangleCount: display.triangleCount, vertexCount: set.prototype.vertexCount,
                        isReadOnlyPreview: set.prototype.isReadOnlyPreview)
                    prototypeBytes += set.prototype.estimatedMemoryBytes
                }
                let batchBounds = set.bounds.transformed(by: worldMatrix)
                if visibleInMode {
                    visibleTriangleCount += (packetMeshes[key]?.triangleCount ?? 0) * set.placements.count
                    sceneBounds = sceneBounds.union(batchBounds)
                }
                let selectedID = isActive ? selection.activePlacementID : nil
                let prototype = RenderInstance(
                    objectID: oid, pickID: nextPickID, name: obj.name, contentKey: key, worldMatrix: worldMatrix,
                    cameraRelativeModelMatrix: cameraRelModel, normalMatrix: normalMat, hasNegativeScale: hasNegativeScale,
                    worldBounds: batchBounds, materialSlots: materialSlots, viewportVisible: viewportVisible,
                    renderVisible: renderVisible, locked: locked, isSelected: isSelected && selectedID == nil,
                    isActive: isActive, hasInvalidModifier: false, firstFailingModifierID: nil,
                    usedReducedViewportLevel: false, editCageContentKey: nil)
                var signature = Hasher()
                signature.combine(set.generation)
                signature.combine(nextPickID)
                signature.combine(selectedID)
                signature.combine(isSelected)
                var placed = set.placements
                var focused: Int?
                var multiple = false
                for i in placed.indices {
                    placed[i].pickID = nextPickID
                    let selected = isSelected && (selectedID == nil || selectedID == placed[i].stableID)
                    placed[i].isSelected = selected
                    if selected && selectedID != nil {
                        if focused != nil { multiple = true }
                        focused = i
                    }
                    nextPickID += 1
                }
                var batch = RenderInstanceBatch(prototype: prototype, placements: placed,
                    generation: UInt64(truncatingIfNeeded: signature.finalize()))
                if !multiple {
                    batch.sharedPlacements = .init(generation: set.generation, selectedIndex: focused)
                }
                instanceBatches.append(batch)
                placementCount += placed.count
            }
            if stackResult.mesh.faceCount == 0 && meshData.geometryGraph != nil { continue }
            let pickID = nextPickID
            nextPickID &+= 1
            if viewportVisible { pickIDToObjectID[pickID] = oid }

            let singlePlacement = isActive && selection.mode == .object && selection.activePlacementID != nil &&
                instanceSets.contains { set in set.placements.contains { $0.stableID == selection.activePlacementID } }
            instances.append(RenderInstance(
                objectID: oid,
                pickID: pickID,
                name: obj.name,
                contentKey: stackKey,
                worldMatrix: worldMatrix,
                cameraRelativeModelMatrix: cameraRelModel,
                normalMatrix: normalMat,
                hasNegativeScale: hasNegativeScale,
                worldBounds: worldBounds,
                materialSlots: materialSlots,
                viewportVisible: viewportVisible,
                renderVisible: renderVisible,
                locked: locked,
                isSelected: isSelected && !singlePlacement,
                isActive: isActive && !singlePlacement,
                hasInvalidModifier: !stackResult.isValid,
                firstFailingModifierID: stackResult.firstFailingModifierID,
                usedReducedViewportLevel: stackResult.usedViewportReducedLevel,
                editCageContentKey: editCageKey
            ))
            // Every detail level splits each face into four, in order.
            if editCageKey != nil, snapshot.sculpts[meshData.meshID] != nil, meshData.geometryGraph == nil, !meshData.modifiers.contains(where: \.enabled) {
                let fine = stackResult.mesh.faceCount, coarse = max(1, baseMesh.faceCount)
                if let levels = (1...6).first(where: { coarse << (2 * $0) == fine }) { instances[instances.count - 1].facesPerCageFace = 1 << (2 * levels) }
            }
        }

        var awaitsParticles = false
        // 4f. Particles. They need the evaluated meshes of the objects they look like.
        if particles != .hidden {
            var instanceByID: [ObjectID: RenderInstance] = [:]
            instanceByID.reserveCapacity(instances.count)
            for inst in instances where instanceByID[inst.objectID] == nil {
                instanceByID[inst.objectID] = inst
            }
            var alive = 0
            for id in ParticleInstancing.emitters(in: document, quality: quality) {
                guard let object = snapshot.objects[id], let host = instanceByID[id] else { continue }
                let isOutput = quality == .full ? host.renderVisible : host.viewportVisible
                func report(_ code: String, _ message: String, _ action: String?, isError: Bool = true) {
                    diagnostics.append(.init(code: code, severity: isError ? .error : .warning, message: message, targetEntity: id.uuidString, suggestedAction: action))
                    if isError, isOutput { hasBlockingErrors = true }
                }
                do {
                    let shown = try ParticleStore.shared.frame(document, clipID: clipID, emitter: id, tick: tick, waits: particles == .waits) {
                        cancellation?.isCancelled != true && !Task.isCancelled
                    }
                    if particles == .nearest, let problem = ParticleStore.shared.problem(document.documentID, id, clipID: clipID) {
                        report("PARTICLES_FAILED", problem, nil)
                    }
                    awaitsParticles = awaitsParticles || !shown.isExact
                    alive += shown.count
                    guard alive <= ParticleEmitter.maximumAliveInScene, alive <= GeometryInstanceSet.limit - placementCount else {
                        report("PARTICLES_LIMIT", "The particles of ‘\(object.name)’ are not shown, because the scene has more than 250,000 at once.",
                               "Lower the rate or the life of an emitter.")
                        break
                    }
                    if ParticleStore.shared.dropped(document, clipID: clipID, emitter: id, tick: tick) > 0 {
                        report("PARTICLES_DROPPED", "‘\(object.name)’ can keep 100,000 particles alive at once. More were due, and those were left out.",
                               "Lower the rate or the life.", isError: false)
                    }
                    var place = matrix_identity_double4x4
                    place.columns.3 = SIMD4(shown.anchor, 1)
                    for group in shown.groups {
                        let key: String, mesh: MeshHandle, slots: [MaterialID?], fit: simd_float4x4?
                        switch group.source {
                        case .ball:
                            (mesh, slots, fit) = (ParticleInstancing.ball, [host.materialSlots.first ?? nil], nil)
                            let hash = mesh.contentHashHex
                            key = "prototype:" + hash
                            protectedDisplayKeys.insert(scope + hash)
                            if packetMeshes[key] == nil {
                                guard let display = resolveDisplayMesh(mesh: mesh, meshHash: scope + hash, documentID: snapshot.documentID,
                                    reference: reference, epoch: epoch, retries: &retries, allocatedBytes: &allocatedDisplayBytes, displayTriangulations: &displayTriangulations,
                                    displayCacheHits: &displayCacheHits, diagnostics: &diagnostics) else { continue }
                                packetMeshes[key] = EvaluatedRenderMesh(contentKey: key, evaluatedMeshHash: hash, meshHandle: mesh, displayMesh: display.displayMesh,
                                    localBounds: mesh.bounds, triangleCount: display.triangleCount, vertexCount: mesh.vertexCount, isReadOnlyPreview: false)
                                prototypeBytes += mesh.estimatedMemoryBytes
                            }
                        case .object(let source):
                            guard let look = instances.first(where: { $0.objectID == source }), let found = packetMeshes[look.contentKey],
                                  let matrix = ParticleInstancing.fit(found.meshHandle, world: look.worldMatrix) else {
                                report("PARTICLES_SOURCE", "Particles of ‘\(object.name)’ cannot look like ‘\(snapshot.objects[source]?.name ?? "")’, which has no mesh of its own or no size.",
                                       "Realize its copies, scale it up, or choose another object.")
                                continue
                            }
                            (key, mesh, slots, fit) = (look.contentKey, found.meshHandle, look.materialSlots, matrix)
                        }
                        for batch in ParticleInstancing.split(group, mesh: mesh, slots: slots, fit: fit, tick: tick, materials: &materials) {
                            let bounds = batch.bounds.transformed(by: place)
                            if isOutput {
                                visibleTriangleCount += (packetMeshes[key]?.triangleCount ?? 0) * batch.placements.count
                                sceneBounds = sceneBounds.union(bounds)
                            }
                            let prototype = RenderInstance(objectID: id, pickID: nextPickID, name: object.name, contentKey: key, worldMatrix: place,
                                cameraRelativeModelMatrix: RenderMathHelpers.cameraRelativeModelMatrix(worldMatrix: place, cameraPositionWorld: cameraPosWorld),
                                normalMatrix: matrix_identity_float3x3, hasNegativeScale: false, worldBounds: bounds, materialSlots: batch.slots,
                                viewportVisible: host.viewportVisible, renderVisible: host.renderVisible, locked: host.locked, isSelected: host.isSelected,
                                isActive: host.isActive, hasInvalidModifier: false, firstFailingModifierID: nil, usedReducedViewportLevel: false, editCageContentKey: nil)
                            var placed = batch.placements
                            placed.withUnsafeMutableBufferPointer { placed in
                                for i in placed.indices {
                                    placed[i].pickID = nextPickID &+ UInt32(i)
                                    placed[i].isSelected = host.isSelected
                                }
                            }
                            var signature = Hasher()
                            for value in [batch.generation, UInt64(nextPickID), host.isSelected ? 1 : 0] { signature.combine(value) }
                            nextPickID += UInt32(placed.count)
                            instanceBatches.append(RenderInstanceBatch(prototype: prototype, placements: placed, generation: UInt64(truncatingIfNeeded: signature.finalize()), isParticles: true))
                            placementCount += placed.count
                        }
                    }
                } catch is CancellationError {
                    if cancellation?.isCancelled == true { return nil }
                    report("PARTICLES_CANCELLED", "The particles of ‘\(object.name)’ were not solved, because the work was stopped.", nil)
                } catch { report("PARTICLES_FAILED", error.localizedDescription, nil) }
            }
            instances.removeAll { document.objects[$0.objectID]?.particles.map { $0.isEnabled && !$0.showsEmitter } ?? false }
        }

        // Smoke, fire and fog count for framing and shadows like the objects of this quality.
        let volumes = EvaluatedVolume.all(in: snapshot, worlds: worldMatrices, clipID: clipID, tick: tick)
        for volume in volumes where quality == .full ? volume.renderVisible : volume.viewportVisible {
            sceneBounds = sceneBounds.union(volume.worldBounds)
        }

        guard cancellation?.isCancelled != true else { return nil }
        // 5. Evict unreferenced derived cache entries if budget exceeded and snapshot residency stats
        let finalProtectedStackKeys = protectedStackKeys
        let finalProtectedDisplayKeys = protectedDisplayKeys
        let finalProtectedDeformationIDs = protectedDeformationIDs
        let pending = retries
        let (cachedMeshCount, estimatedCacheBytes) = state.withLock { s -> (Int, Int) in
            guard !reference, s.generation == epoch.generation else { return (0, 0) }
            let retired = s.finishPreview(documentID: snapshot.documentID, serial: serial,
                                         continuing: epoch.previewSerial != nil,
                                         stacks: finalProtectedStackKeys, displays: finalProtectedDisplayKeys,
                                         deformed: finalProtectedDeformationIDs)
            // Only the newest packet can retire leases. Retry its visible outputs
            // once, under the same lock, before another solve can supersede it.
            if retired, epoch.previewSerial != nil, s.maxCacheBytes > 0 {
                for (key, stack) in pending.stacks where finalProtectedStackKeys.contains(key) {
                    _ = admitStack(stack, key: key, documentID: snapshot.documentID, epoch: epoch, state: &s)
                }
                for (key, display) in pending.displays where finalProtectedDisplayKeys.contains(key) {
                    _ = admitDisplay(display, key: key, documentID: snapshot.documentID, epoch: epoch, state: &s)
                }
            }
            if serial == s.packetSerial {
                s.transforms = nil
                if plan.estimatedBytes > 0, plan.estimatedBytes <= s.maxCacheBytes,
                   let lease = retainCache(bytes: plan.estimatedBytes, documentID: snapshot.documentID) {
                    s.transforms = (plan, lease)
                }
            }
            Self.evictUnreferencedLRU(
                state: &s,
                protectedStackKeys: finalProtectedStackKeys,
                protectedDisplayKeys: finalProtectedDisplayKeys,
                protectedDeformationIDs: finalProtectedDeformationIDs
            )
            return (s.stackCache.count, s.estimatedTotalBytes)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        var stats = EvaluationStats(
            meshEvaluations: meshEvaluations,
            meshCacheHits: meshCacheHits,
            displayTriangulations: displayTriangulations,
            displayCacheHits: displayCacheHits,
            lastEvaluationMilliseconds: elapsedMs,
            visibleTriangleCount: visibleTriangleCount,
            cachedMeshCount: cachedMeshCount,
            estimatedCacheBytes: estimatedCacheBytes
        )

        stats.placementCount = placementCount
        stats.placementBytes = placementCount * MemoryLayout<RenderPlacement>.stride
        stats.prototypeBytes = prototypeBytes
        stats.deformationEvaluations = deformations
        stats.deformationCacheHits = deformationHits
        stats.transformEvaluations = plan.recomputed
        stats.transformCacheHits = worldMatrices.count - plan.recomputed
        stats.scheduledBranches = reference ? 0 : meshIDs.count
        stats.queueWaitMilliseconds = wait
        stats.reusedModifierStages = reusedModifierStages
        stats.allocatedMeshBytes = allocatedMeshBytes
        stats.allocatedDisplayBytes = allocatedDisplayBytes

        let surfaceNotes = surfaceDiagnostics.diagnostics(meshes: packetMeshes, instances: instances,
            batches: instanceBatches, snapshot: snapshot, reference: reference)
        diagnostics.append(contentsOf: surfaceNotes)
        if surfaceNotes.contains(where: { $0.severity == .error }) { hasBlockingErrors = true }
        // The live view goes on drawing while a large mesh is looked at. A final picture waits for the answer.
        diagnostics += InsideOutCheck.findings(for: snapshot.objectOrder, in: snapshot, waits: quality == .full)
            .filter { quality == .full ? snapshot.effectiveRenderVisible(objectID: $0.objectID) : snapshot.effectiveViewportVisible(objectID: $0.objectID) }.map(\.diagnostic)

        var packet = RenderPacket(
            documentID: snapshot.documentID,
            documentRevision: snapshot.revision,
            packetSerial: serial,
            evaluatedTick: tick,
            clipID: clipID,
            quality: quality,
            cameraPositionWorld: cameraPosWorld,
            activeCamera: activeCamera,
            lights: lights,
            environment: snapshot.environment.forRendering, shaderAOVs: snapshot.shaderAOVs, filmColor: snapshot.filmColor, calibratedLighting: snapshot.calibratedLighting, realisticSurfaces: snapshot.realisticSurfaces,
            meshes: packetMeshes,
            instances: instances,
            pickIDToObjectID: pickIDToObjectID,
            materials: materials,
            images: PortraitReflection.project(
                portraitCreases.project(snapshot, pose: pose, skeletons: skeletons, reuse: !reference),
                scene: snapshot, pose: pose, instances: instances, meshes: packetMeshes,
                camera: activeCamera, lights: lights, full: quality == .full),
            sceneBounds: sceneBounds,
            hasBlockingErrors: hasBlockingErrors,
            diagnostics: diagnostics,
            stats: stats,
            evaluatedPose: pose,
            worldMatrices: worldMatrices,
            skeletons: evaluatedSkeletons, instanceBatches: instanceBatches, realizedSources: realizedSources,
            volumes: volumes
        )
        packet.awaitsParticles = awaitsParticles
        return packet
    }

    // MARK: - Frustum Culling (REND-01, Metal NDC z in [0, 1])

    /// Returns instances visible for `forRender` (render visibility vs viewport visibility) whose
    /// world-space AABB intersects the frustum defined by `viewProj` (Metal NDC: `x,y in [-1,1], z in [0,1]`).
    public func frustumCulledInstances(
        in packet: RenderPacket,
        viewProj: simd_double4x4,
        forRender: Bool = false
    ) -> [RenderInstance] {
        Self.frustumCulledInstances(in: packet, viewProj: viewProj, forRender: forRender)
    }

    public static func frustumCulledInstances(
        in packet: RenderPacket,
        viewProj: simd_double4x4,
        forRender: Bool = false
    ) -> [RenderInstance] {
        guard viewProj.isFinite else {
            return packet.instances.filter { forRender ? $0.renderVisible : $0.viewportVisible }
        }

        // Extract rows of column-major matrix `viewProj`.
        let r0 = SIMD4<Double>(viewProj.columns.0.x, viewProj.columns.1.x, viewProj.columns.2.x, viewProj.columns.3.x)
        let r1 = SIMD4<Double>(viewProj.columns.0.y, viewProj.columns.1.y, viewProj.columns.2.y, viewProj.columns.3.y)
        let r2 = SIMD4<Double>(viewProj.columns.0.z, viewProj.columns.1.z, viewProj.columns.2.z, viewProj.columns.3.z)
        let r3 = SIMD4<Double>(viewProj.columns.0.w, viewProj.columns.1.w, viewProj.columns.2.w, viewProj.columns.3.w)

        // Inward-pointing frustum half-spaces for Metal clip space:
        // -w <= x <= w, -w <= y <= w, 0 <= z <= w
        let planes: [SIMD4<Double>] = [
            r3 + r0, // Left:   x + w >= 0
            r3 - r0, // Right:  w - x >= 0
            r3 + r1, // Bottom: y + w >= 0
            r3 - r1, // Top:    w - y >= 0
            r2,      // Near:   z >= 0 (Metal NDC)
            r3 - r2  // Far:    w - z >= 0
        ]

        return packet.instances.filter { instance in
            let isVisible = forRender ? instance.renderVisible : instance.viewportVisible
            guard isVisible else { return false }
            let bounds = instance.worldBounds
            guard bounds.isValid else { return false }

            for plane in planes {
                // Positive vertex (corner most aligned with inward plane normal)
                let px = plane.x >= 0.0 ? bounds.max.x : bounds.min.x
                let py = plane.y >= 0.0 ? bounds.max.y : bounds.min.y
                let pz = plane.z >= 0.0 ? bounds.max.z : bounds.min.z
                if plane.x * px + plane.y * py + plane.z * pz + plane.w < 0.0 {
                    return false
                }
            }
            return true
        }
    }

    // Called under the per-object lease. Compare large inputs outside the state
    // lock. Release a superseded preview before requesting its replacement.
    private func cachedDeformation(_ id: ObjectID, input: inout DeformationInput, skinMesh: MeshHandle?,
                                   epoch: CacheEpoch) -> DeformationEntry? {
        let doc = input.documentID
        let (base, preview) = state.withLock { ($0.deformations[id], $0.previews[doc]?.deformations[id]) }
        if let skinMesh { input.keepWeightedPose(previous: preview?.input ?? base?.input, mesh: skinMesh) }
        let useBase = base?.input == input
        let usePreview = !useBase && preview?.input == input
        state.withLock { s in
            guard s.accepts(epoch, documentID: doc) else { return }
            s.accessClock &+= 1
            if useBase { s.deformations[id]?.lastAccess = s.accessClock }
            if usePreview, let preview {
                s.previews[doc]?.deformations[id]?.lastAccess = s.accessClock
                if let serial = epoch.previewSerial {
                    s.previews[doc]?.deformations[id]?.lastPreviewUse = max(serial, preview.lastPreviewUse)
                } else if let entry = s.previews[doc]?.deformations.removeValue(forKey: id) {
                    s.deformations[id] = entry
                }
            } else if let serial = epoch.previewSerial, let preview, serial > preview.lastPreviewUse {
                s.previews[doc]?.deformations[id] = nil
            }
        }
        return useBase ? base : (usePreview ? preview : nil)
    }

    private enum Deformation: Sendable { case inactive, reused, computed }

    private struct Branch: Sendable {
        let deformation: Deformation
        let key: String
        let hash: String
        let result: EvaluatedStackResult
        let bounds: BoundingBox3d
        let hit: Bool
        let refusedStackBytes: Int?
        let allocatedBytes: Int
        let reusedStages: Int
    }

    // The position primitive copies all non-positional state from an immutable
    // mesh whose canonical digest is already needed for deformation reuse. Hash
    // only the ordered ID/position records in fixed-size, padding-free chunks.
    // This key has a disjoint namespace from canonical hexadecimal mesh digests.
    /// The base mesh of an object after shape keys and bones, before its modifiers.
    static func posedMesh(_ id: ObjectID, snapshot: DocumentSnapshot, pose: EvaluatedPose, quality: EvaluationQuality,
                                  matrices: [ObjectID: simd_double4x4], skeletons: [SkeletonID: EvaluatedSkeleton]) -> MeshHandle? {
        guard let data = snapshot.objects[id]?.kind.meshData, let mesh = snapshot.meshes[data.meshID], let world = matrices[id] else { return nil }
        return SkinningEvaluator.deformForEvaluation(
            baseMesh: mesh, meshWorldMatrix: world, shapeKeys: data.shownShapeKeys(), skinBinding: data.skinBinding,
            evaluatedSkeleton: data.skinBinding.flatMap { skeletons[$0.skeletonID] }, pose: pose,
            skeleton: data.skinBinding.flatMap { snapshot.skeletons[$0.skeletonID] }).mesh
    }

    private static func positionKey(source: String, mesh: MeshHandle) -> String {
        var hash = SHA256()
        hash.update(data: Data(source.utf8))
        let vertices = mesh.vertices
        defer { withExtendedLifetime(mesh) {} }
        withUnsafeTemporaryAllocation(of: SIMD4<UInt64>.self, capacity: 512) { chunk in
            for start in stride(from: 0, to: vertices.count, by: chunk.count) {
                let count = min(chunk.count, vertices.count - start)
                for index in 0..<count {
                    let vertex = vertices[start + index]
                    let p = vertex.position
                    chunk[index] = SIMD4(vertex.id, p.x.bitPattern, p.y.bitPattern, p.z.bitPattern)
                }
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: chunk.baseAddress, count: count * MemoryLayout<SIMD4<UInt64>>.stride))
            }
        }
        return EvaluatedRenderMesh.positionNamespace + Data(hash.finalize()).base64EncodedString()
    }

    /// Choose the skin hidden by clothes on the rest cage. Bending can split
    /// folded quads into triangles, changing which side of a group boundary
    /// reaches the Hide Part threshold. An animated glTF uses one rest surface.
    private func visibleSkin(
        _ mesh: MeshHandle, data: MeshObjectData, host: ObjectID, snapshot: DocumentSnapshot,
        world: simd_double4x4, matrices: [ObjectID: simd_double4x4], quality: EvaluationQuality,
        limit: Int, scope: String, epoch: CacheEpoch, reference: Bool
    ) -> MeshHandle? {
        let enabled = data.modifiers.filter(\.enabled)
        guard !enabled.isEmpty, enabled.allSatisfy({ modifier in
            guard case .hide? = modifier.kind.shaping, case .group? = modifier.reach?.source else { return false }
            return true
        }) else { return nil }

        let context = ModifierStackEvaluator.sceneContext(snapshot: snapshot, host: host, data: data,
            world: world, matrices: matrices, seconds: 0)
        let key = ModifierStackEvaluator.contentKey(baseMeshHash: mesh.contentHashHex, modifiers: data.modifiers,
                                                     quality: quality, sceneContext: context)
        let slot = scope + "visibleSkin:" + key + ":limit=" + String(limit)
        if !reference, let cached = lookupStackCache(key: slot) { return cached.result.mesh }
        let result = ModifierStackEvaluator.evaluateStages(baseMesh: mesh, modifiers: data.modifiers, quality: quality,
            maxTriangles: limit, sceneContext: context, resourceBroker: resourceBroker, priority: priority,
            documentID: snapshot.documentID, prefixes: nil)
        // Keep the ordinary stack and its diagnostics for failing masks or
        // cuts that generate new points without matching skin weights.
        guard result.isValid, result.allDiagnostics.isEmpty else { return nil }
        let original = Set(mesh.vertices.map(\.id))
        guard result.mesh.vertices.allSatisfy({ original.contains($0.id) }) else { return nil }
        if !reference {
            storeStackCache(key: slot, documentID: snapshot.documentID, result: result,
                            evaluatedMeshHash: result.mesh.contentHashHex, localBounds: result.mesh.bounds, epoch: epoch)
        }
        return result.mesh
    }

    private func prepareBranch(
        oid: ObjectID, snapshot: DocumentSnapshot, pose: EvaluatedPose, quality: EvaluationQuality,
        worldMatrices: [ObjectID: simd_double4x4], evaluatedSkeletonsByID: [SkeletonID: EvaluatedSkeleton],
        timeSeconds: Double, frame: Int, scope: String, motionKeys: [ObjectID: String], maxTriangles: Int, epoch: CacheEpoch, reference: Bool,
        authored: [ObjectID: MeshHandle] = [:],
        sources: SourceBranches = SourceBranches()
    ) -> Branch? {
        guard let obj = snapshot.objects[oid], let original = obj.kind.meshData?.skippingMissingTargets(in: snapshot),
              let cage = snapshot.meshes[original.meshID], let worldMatrix = worldMatrices[oid] else { return nil }
        let sculpt = snapshot.sculpts[original.meshID]
        let ownMesh = (quality == .full ? sculpt?.surface : sculpt?.visibleSurface) ?? cage
        // Drawn cloth and skin take shadow as round shapes, however few faces they have.
        func slots(_ fits: (AnimeLook) -> Bool) -> Set<UInt32> {
            Set(original.materialSlots.enumerated().compactMap { slot, id in id.flatMap { snapshot.materials[$0]?.anime }.map(fits) == true ? UInt32(slot) : nil })
        }
        let round = slots(\.roundFaces)
        let rounded = round.isEmpty ? ownMesh : roundedMeshes.mesh(ownMesh, slots: round, marked: slots(\.sharpLines))
        let baseMesh: MeshHandle, meshData: MeshObjectData
        if obj.figure != nil, original.skinBinding != nil, !original.modifiers.isEmpty,
           sculpt == nil, original.geometryGraph == nil, snapshot.grooms[oid] == nil,
           let skin = visibleSkin(rounded, data: original, host: oid, snapshot: snapshot, world: worldMatrix,
                                  matrices: worldMatrices, quality: quality, limit: maxTriangles,
                                  scope: scope, epoch: epoch, reference: reference) {
            var filtered = original
            filtered.modifiers = []
            meshData = filtered
            baseMesh = skin
        } else {
            meshData = original
            baseMesh = rounded
        }

        // 4.0 Apply shape keys and skeletal skinning before modifier stack evaluation
        let evalSkeleton = meshData.skinBinding.flatMap { evaluatedSkeletonsByID[$0.skeletonID] }
        let sourceSkeleton = meshData.skinBinding.flatMap { snapshot.skeletons[$0.skeletonID] }
        let weights = SkinningEvaluator.correctedWeights(shapeKeys: meshData.shapeKeys, skeleton: sourceSkeleton,
                                                        evaluated: evalSkeleton, pose: pose)
        let hasActiveShapeKeys = zip(meshData.shapeKeys, weights).contains { key, w in
            return w.isFinite && abs(w) > 1e-9 && !key.vertexDeltas.isEmpty
        }
        let hasActiveSkinning = (meshData.skinBinding != nil && evalSkeleton != nil && !(meshData.skinBinding?.vertexWeights.isEmpty ?? true))
        let effectiveBaseMesh: MeshHandle
        var deformation = Deformation.inactive
        var positionKey: String?
        let canPose = hasActiveSkinning || !meshData.shapeKeys.isEmpty
        let keepsFolds = canPose && meshData.geometryGraph == nil &&
            ModifierStackEvaluator.keepsFoldsUntilSubdivision(meshData.modifiers, quality: quality)
        let movingSplits = keepsFolds && baseMesh.hasQuadSplits
        if hasActiveShapeKeys || hasActiveSkinning || movingSplits {
            var key = DeformationInput(
                documentID: snapshot.documentID, meshHash: quality.key(of: baseMesh),
                directDisplay: meshData.modifiers.isEmpty && meshData.geometryGraph == nil && snapshot.grooms[oid] == nil,
                keepsFolds: keepsFolds,
                shapeKeys: meshData.shapeKeys, shapeAreas: meshData.shapeAreaDigests,
                weights: weights,
                binding: meshData.skinBinding, joints: sourceSkeleton?.joints, jointMatrices: evalSkeleton?.jointWorldMatrices, rigPlace: evalSkeleton?.place,
                world: hasActiveSkinning ? worldMatrix : nil)
            let lease = "deform:" + oid.uuidString
            if !reference { acquire(lease) }
            defer { if !reference { release(lease) } }
            // A sculpt may transfer the weights to different vertices below.
            let canScope = hasActiveSkinning && sculpt == nil && evalSkeleton?.failure == nil && evalSkeleton?.missing.isEmpty == true
            let skinMesh = canScope ? cage : nil
            if !reference, let cached = cachedDeformation(oid, input: &key, skinMesh: skinMesh, epoch: epoch) {
                deformation = .reused
                effectiveBaseMesh = cached.mesh
                positionKey = cached.positionKey
            } else {
                let input = key
                deformation = .computed
                let shownKeys = meshData.shownShapeKeys()
                let deformed = SkinningEvaluator.deformForEvaluation(
                    baseMesh: baseMesh, meshWorldMatrix: worldMatrix,
                    shapeKeys: sculpt?.carrying(shownKeys, cage: cage, onto: baseMesh) ?? shownKeys,
                    skinBinding: meshData.skinBinding.map { sculpt?.carrying($0, cage: cage, onto: baseMesh) ?? $0 }, evaluatedSkeleton: evalSkeleton, pose: pose,
                    skeleton: sourceSkeleton, keepsFolds: input.keepsFolds)
                if movingSplits, deformed.mesh === baseMesh {
                    // At zero weights the skinning pass returns the original. Use the same
                    // rest-selected split list here too, including for replica ID allocation.
                    let rest = baseMesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
                    effectiveBaseMesh = baseMesh.deformedKeepingFolds(to: rest) ?? baseMesh
                } else {
                    effectiveBaseMesh = deformed.mesh
                }
                if input.directDisplay, let source = deformed.source {
                    positionKey = Self.positionKey(source: source === baseMesh ? input.meshHash : quality.key(of: source), mesh: effectiveBaseMesh)
                }
                if !reference {
                    let deltas = input.shapeKeys.reduce(0) { $0 + $1.vertexDeltas.count }
                    let bytes = effectiveBaseMesh.estimatedMemoryBytes + 96 * (deltas + (input.binding?.vertexWeights.count ?? 0))
                        + 768 * (input.joints?.count ?? 0)
                    state.withLock { [positionKey] state in
                        guard state.accepts(epoch, documentID: input.documentID), bytes <= state.maxCacheBytes else { return }
                        // The per-object lease spans lookup through insertion. Any
                        // eligible producer can fill a vacancy for its waiters.
                        if epoch.previewSerial != nil, state.previews[input.documentID]?.deformations[oid] != nil { return }
                        guard let reservation = retainCache(bytes: bytes, documentID: input.documentID) else { return }
                        state.accessClock &+= 1
                        let entry = DeformationEntry(input: input, positionKey: positionKey, mesh: effectiveBaseMesh,
                            estimatedBytes: bytes, residency: reservation, lastAccess: state.accessClock,
                            lastPreviewUse: epoch.previewSerial ?? 0)
                        if epoch.previewSerial != nil {
                            state.previews[input.documentID]?.deformations[oid] = entry
                        } else { state.deformations[oid] = entry }
                    }
                }
            }
        } else {
            effectiveBaseMesh = baseMesh
            if meshData.modifiers.isEmpty, meshData.geometryGraph == nil, snapshot.grooms[oid] == nil { positionKey = motionKeys[oid].map { baseMesh === ownMesh ? $0 : $0 + ":round" } }
        }

        // 4a. Evaluate or retrieve procedural geometry graph + modifier stack from content-addressed cache
        // A static edit can have exactly the posed coordinates and split records,
        // yet choose different parents. The pose policy must also scope prefixes.
        let meshHash = positionKey ?? quality.key(of: effectiveBaseMesh)
        let baseMeshHash = movingSplits ? "pose-splits:" + meshHash : meshHash
        let stackKeyBaseHash: String
        // Other objects come first. Their finished results are part of this
        // object's address, so any change to them is a different address.
        var nodeScene: Result<GeometryNodeScene, PolyCoreError>?
        if let geoGraph = meshData.geometryGraph {
            let graphHash = GeometryNodeEvaluator.graphContentHash(geoGraph)
            let tickKey = geoGraph.usesSimulation ? ":frame=\(frame)" : ""
            var sceneKey = ""
            if geoGraph.readsScene {
                let resolved = resolveScene(geoGraph, host: oid, snapshot: snapshot, matrices: worldMatrices, scope: scope, epoch: epoch,
                                            reference: reference,
                                            sources: sources) { source in
                    sources.branch(source) {
                        prepareBranch(oid: source, snapshot: snapshot, pose: pose, quality: quality, worldMatrices: worldMatrices,
                                      evaluatedSkeletonsByID: evaluatedSkeletonsByID, timeSeconds: timeSeconds, frame: frame, scope: scope, motionKeys: motionKeys,
                                      maxTriangles: maxTriangles, epoch: epoch, reference: reference, authored: authored, sources: sources)
                    }
                }
                nodeScene = resolved
                switch resolved {
                case .success(let scene): sceneKey = ":scene=" + scene.digest
                case .failure(let problem): sceneKey = ":scene=unavailable:" + oid.uuidString + ":" + problem.localizedDescription
                }
            }
            stackKeyBaseHash = "\(baseMeshHash):geograph:\(graphHash)" + tickKey + sceneKey
        } else {
            stackKeyBaseHash = baseMeshHash
        }
        // V9.0/V9.3 Build live ModifierSceneContext if any enabled Boolean or ParticleEmitter modifier needs live targets/time
        let modSceneCtx = ModifierStackEvaluator.sceneContext(snapshot: snapshot, host: oid, data: meshData,
            world: worldMatrix, matrices: worldMatrices, seconds: timeSeconds,
            poses: PosedMeshes(rest: { authored[$0] }, posed: { [quality] target in
                Self.posedMesh(target, snapshot: snapshot, pose: pose, quality: quality, matrices: worldMatrices, skeletons: evaluatedSkeletonsByID)
            }))

        let contentKey = ModifierStackEvaluator.contentKey(
            baseMeshHash: stackKeyBaseHash,
            modifiers: meshData.modifiers,
            quality: quality,
            sceneContext: modSceneCtx
        )
        // A result admitted under a looser work limit cannot bypass a tighter preflight.
        let stackKey = contentKey + ":limit=" + String(maxTriangles)
        let slot = scope + stackKey
        let lease = "stack:" + slot
        // Many objects can share one result, such as hundreds of rock columns. Only the first has to wait for it to be made.
        let ready = reference ? nil : lookupStackCache(key: slot)
        let makes = !reference && ready == nil
        if makes { acquire(lease) }
        defer { if makes { release(lease) } }
        let stackLookup = makes ? lookupStackCache(key: slot) : ready
        let stackResult: EvaluatedStackResult
        let evaluatedMeshHash: String
        let localBounds: BoundingBox3d

        var reusedStages = 0
        var refusedStackBytes: Int?
        if let hit = stackLookup {
            stackResult = hit.result.remapped(for: meshData.modifiers)
            evaluatedMeshHash = hit.evaluatedMeshHash
            localBounds = hit.localBounds
        } else {
            var evaluated: EvaluatedStackResult
            let prefixScope = scope + "prefix:" + String(maxTriangles) + ":"
            let prefixes: ModifierStackEvaluator.PrefixCache? = reference || maxCacheBytes == 0 ? nil : .init(
                lookup: { [self] key in lookupStackCache(key: prefixScope + key)?.result },
                store: { [self] key, result in
                    // Moving the cage changes every prefix. Read existing
                    // prefixes, but don't retain new intermediate surfaces.
                    guard epoch.previewSerial == nil, result.mesh.estimatedMemoryBytes <= maxCacheBytes else { return }
                    // Prefix entries are never displayed directly. The full stack
                    // computes its display hash only after the last stage.
                    storeStackCache(key: prefixScope + key, documentID: snapshot.documentID, result: result,
                                    evaluatedMeshHash: key, localBounds: result.mesh.bounds, epoch: epoch)
                }, reused: { reusedStages = $0 })
            if let geoGraph = meshData.geometryGraph {
                let nodeResult = (nodeScene.map { $0.map(Optional.some) } ?? .success(nil)).flatMap { scene in
                    GeometryNodeEvaluator.evaluate(graph: geoGraph, inputMesh: effectiveBaseMesh,
                        maxTriangles: maxTriangles, frame: frame, scene: scene)
                }
                switch nodeResult.flatMap({ result -> Result<GeometryGraphEvaluationResult, PolyCoreError> in
                    if (!result.instanceSets.isEmpty || !result.realizedSources.isEmpty) && meshData.modifiers.contains(where: \.enabled) {
                        return .failure(.invalidOperation("Apply mesh modifiers to the original prototype before scattering."))
                    }
                    return .success(result)
                }) {
                case .success(let geoResult):
                    let modResult = ModifierStackEvaluator.evaluateStages(
                        baseMesh: geoResult.mesh,
                        modifiers: meshData.modifiers,
                        quality: quality,
                        maxTriangles: maxTriangles,
                        sceneContext: modSceneCtx, resourceBroker: resourceBroker, priority: priority,
                        documentID: snapshot.documentID, prefixes: prefixes
                    )
                    if geoResult.diagnostics.isEmpty && modResult.contentKey == stackKey {
                        evaluated = modResult
                    } else {
                        var combinedDiags = geoResult.diagnostics
                        combinedDiags.append(contentsOf: modResult.allDiagnostics)
                        evaluated = EvaluatedStackResult(
                            mesh: modResult.mesh,
                            baseCage: effectiveBaseMesh,
                            isValid: modResult.isValid,
                            firstFailingModifierID: modResult.firstFailingModifierID,
                            failingEnabledStageIndex: modResult.failingEnabledStageIndex,
                            stageDiagnostics: modResult.stageDiagnostics,
                            allDiagnostics: combinedDiags,
                            usedViewportReducedLevel: modResult.usedViewportReducedLevel,
                            triangleCount: modResult.triangleCount,
                            contentKey: stackKey
                        )
                    }
                    evaluated.instanceSets = geoResult.instanceSets
                    evaluated.realizedSources = geoResult.realizedSources
                    if case .success(let scene) = nodeScene { evaluated.materialSlots = scene.materialSlots }
                case .failure(let problem) where geoGraph.readsMissingSource(in: snapshot) || geoGraph.awaitsSource:
                    // The nodes do nothing. The modifiers below them still run.
                    evaluated = ModifierStackEvaluator.evaluateStages(
                        baseMesh: effectiveBaseMesh, modifiers: meshData.modifiers, quality: quality, maxTriangles: maxTriangles,
                        sceneContext: modSceneCtx, resourceBroker: resourceBroker, priority: priority,
                        documentID: snapshot.documentID, prefixes: prefixes
                    ).noting(MissingTargets.note("The nodes on ‘\(obj.name)’ have no effect. \(problem.localizedDescription)", on: oid,
                                                 advice: "Choose another source on the node, or remove the node."), contentKey: stackKey)
                case .failure(let geoErr):
                    let failDiag = DiagnosticItem(
                        code: "GEONODE_EVAL_FAILED",
                        severity: .error,
                        message: "Geometry node graph '\(geoGraph.name)' on '\(obj.name)' failed: \(geoErr.localizedDescription)",
                        targetEntity: oid.uuidString,
                        suggestedAction: "Inspect geometry node links and parameters to resolve cycles or invalid inputs."
                    )
                    evaluated = EvaluatedStackResult(
                        mesh: effectiveBaseMesh,
                        baseCage: effectiveBaseMesh,
                        isValid: false,
                        allDiagnostics: [failDiag],
                        triangleCount: ModifierStackEvaluator.derivedTriangleCount(of: effectiveBaseMesh),
                        contentKey: stackKey
                    )
                }
            } else if positionKey != nil {
                // Empty modifier stack only. Preserve the original triangle
                // count and the preflight limit in the cache address.
                evaluated = EvaluatedStackResult(mesh: effectiveBaseMesh, baseCage: effectiveBaseMesh, isValid: true,
                    triangleCount: ModifierStackEvaluator.derivedTriangleCount(of: effectiveBaseMesh), contentKey: contentKey)
            } else {
                evaluated = ModifierStackEvaluator.evaluateStages(
                    baseMesh: effectiveBaseMesh,
                    modifiers: meshData.modifiers,
                    quality: quality,
                    maxTriangles: maxTriangles,
                    sceneContext: modSceneCtx, resourceBroker: resourceBroker, priority: priority,
                    documentID: snapshot.documentID, prefixes: prefixes, baseMeshHash: baseMeshHash
                )
            }
            // The stack key already includes the complete immutable source,
            // evaluator version, parameters, quality and triangle limit. On
            // pure stacks reuse this identity for live display buffers only.
            // Keep diagnostics, external dependencies and partial output on
            // the canonical path. Disk and differential checks still request
            // the actual output digest through EvaluatedRenderMesh.
            // With live modifiers, baseMeshHash already hashes the *deformed*
            // cage, including any split folds. A different pose therefore
            // invalidates both the stack and the display without a second
            // full traversal of the much larger output.
            let canDeferDigest = meshData.geometryGraph == nil &&
                snapshot.grooms[oid] == nil && evaluated.isValid && evaluated.allDiagnostics.isEmpty &&
                evaluated.mesh !== effectiveBaseMesh && meshData.modifiers.contains(where: { $0.enabled }) &&
                meshData.modifiers.allSatisfy { stage in
                    guard stage.enabled else { return true }
                    switch stage.kind {
                    case .mirror(_, false, _, false), .array, .subdivide: return true
                    default: return false
                    }
                }
            let evalHash = positionKey ?? (canDeferDigest
                ? EvaluatedRenderMesh.stackNamespace + stackKey
                : quality.key(of: evaluated.mesh))
            let bounds = evaluated.mesh.bounds
            if !reference && evaluated.isValid && evaluated.allDiagnostics.isEmpty {
                refusedStackBytes = storeStackCache(key: slot, documentID: snapshot.documentID, result: evaluated,
                                                    evaluatedMeshHash: evalHash, localBounds: bounds, epoch: epoch)?.bytes
            }
            stackResult = evaluated
            evaluatedMeshHash = evalHash
            localBounds = bounds
        }

        var allocatedBytes = deformation == .computed ? effectiveBaseMesh.estimatedMemoryBytes : 0
        if stackLookup == nil && stackResult.mesh !== effectiveBaseMesh { allocatedBytes += stackResult.mesh.estimatedMemoryBytes }
        return Branch(deformation: deformation, key: stackKey, hash: evaluatedMeshHash, result: stackResult, bounds: localBounds,
                      hit: stackLookup != nil, refusedStackBytes: refusedStackBytes,
                      allocatedBytes: allocatedBytes, reusedStages: reusedStages)
    }

    // MARK: - Other Objects Read by Geometry Nodes

    /// Sources already prepared for one object. A source shared by several
    /// others is then prepared once, however the references branch. Used on
    /// the one thread that prepares that object.
    private final class SourceBranches {
        private var known: [ObjectID: Branch?] = [:]
        var ordered = false

        func branch(_ id: ObjectID, make: () -> Branch?) -> Branch? {
            if let result = known[id] { return result }
            let result = make()
            known[id] = .some(result)
            return result
        }
    }

    /// Runs before the reading object takes its own cache address, so a chain of
    /// objects never holds two addresses at once.
    private func resolveScene(_ graph: GeometryNodeGraph, host: ObjectID, snapshot: DocumentSnapshot,
                              matrices: [ObjectID: simd_double4x4], scope: String, epoch: CacheEpoch, reference: Bool,
                              sources: SourceBranches, branch: (ObjectID) -> Branch?) -> Result<GeometryNodeScene, PolyCoreError> {
        do {
            // The first reader prepares everything below it in order. The readers
            // it prepares then find their own sources ready, however long the chain.
            if !sources.ordered {
                sources.ordered = true
                for id in try GeometryNodeScene.order(graph: graph, host: host, snapshot: snapshot) {
                    try Task.checkCancellation()
                    _ = branch(id)
                }
            }
            return .success(try GeometryNodeScene.resolve(graph: graph, host: host, snapshot: snapshot, matrices: matrices, finished: { id in
                guard let source = branch(id), source.result.isValid, let data = snapshot.objects[id]?.kind.meshData else { return nil }
                return .init(mesh: source.result.mesh.withoutFolds, instanceSets: source.result.instanceSets,
                             slots: source.result.materialSlots ?? data.materialSlots, key: source.key)
            }, remap: { mesh, slots in
                let key = scope + "slots:" + mesh.contentHashHex + ":" + slots.keys.sorted().map { "\($0)=\(slots[$0]!)" }.joined(separator: ",")
                if !reference, let known = lookupStackCache(key: key) { return known.result.mesh }
                var result = mesh
                // Read every slot from the source, so that swapped slots do not run into each other.
                for (slot, target) in slots.sorted(by: { $0.key < $1.key }) {
                    let faces = mesh.faces.filter { Int($0.materialSlot) == slot }.map(\.id)
                    result = try result.setFaceAttributes(faceIDs: faces, materialSlot: target).get().mesh
                }
                if !reference {
                    storeStackCache(key: key, documentID: snapshot.documentID, result: .init(
                        mesh: result, baseCage: result, isValid: true, triangleCount: result.faceCount, contentKey: key),
                        evaluatedMeshHash: result.contentHashHex, localBounds: result.bounds, epoch: epoch)
                }
                return result
            }))
        } catch let error as PolyCoreError { return .failure(error) }
        catch { return .failure(.invalidOperation(error.localizedDescription)) }
    }

    /// What a graph on `host` reads at one frame, for tools that run a graph on
    /// their own. The base mesh includes shape keys and skinning.
    public func geometryScene(for host: ObjectID, graph: GeometryNodeGraph, snapshot: DocumentSnapshot, clipID: ClipID? = nil,
                              frame: Int = 0, quality: EvaluationQuality = .viewport,
                              maxTriangles: Int = ModifierStackEvaluator.defaultMaxTriangles) throws -> GeometryNodeScene? {
        guard graph.readsScene else { return nil }
        let clip = clipID ?? snapshot.renderSettings.activeClipID
        let tick = clip.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24)
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: clip, tick: tick).pose
        // Graphs read solved cloth and soft bodies as they stand at this frame.
        let moved = meshMotions.playing(pose.projectedSnapshot(from: snapshot), clipID: clip, tick: tick, reference: mode == .reference)
        let projected = moved.snapshot
        let plan = try ConstraintEvaluator.resolve(snapshot: projected, pose: pose, previous: nil), matrices = plan.matrices
        var skeletons: [SkeletonID: EvaluatedSkeleton] = [:]
        let curves = projected.rigCurves
        for (id, skeleton) in projected.skeletons {
            skeletons[id] = try plan.skeletons[id] ?? SkinningEvaluator.checkedSkeleton(skeleton, pose: pose, objectWorldMatrices: matrices, curves: curves)
        }
        let epoch = state.withLock { CacheEpoch(generation: $0.generation, previewSerial: nil) }
        let scope = snapshot.documentID.uuidString + ":"
        let reference = mode == .reference
        let sources = SourceBranches()
        return try resolveScene(graph, host: host, snapshot: projected, matrices: matrices, scope: scope, epoch: epoch, reference: reference, sources: sources) { id in
            sources.branch(id) {
                prepareBranch(oid: id, snapshot: projected, pose: pose, quality: quality, worldMatrices: matrices,
                              evaluatedSkeletonsByID: skeletons, timeSeconds: TimeClock.ticksToSeconds(tick), frame: frame, scope: scope, motionKeys: moved.keys,
                              maxTriangles: maxTriangles, epoch: epoch, reference: reference, sources: sources)
            }
        }.get()
    }

    // MARK: - Internal Cache Operations

    /// Acquire exactly one key. The owner performs all native work outside the state
    /// lock. Waiters retry the cache after release, including after a failed producer.
    private func acquire(_ key: String) {
        while let group = state.withLock({ state -> DispatchGroup? in
            if let busy = state.inFlight[key] { return busy }
            let group = DispatchGroup()
            group.enter()
            state.inFlight[key] = group
            return nil
        }) {
            group.wait()
        }
    }

    private func release(_ key: String) {
        state.withLock { $0.inFlight.removeValue(forKey: key) }?.leave()
    }


    private func lookupStackCache(key: String) -> (result: EvaluatedStackResult, evaluatedMeshHash: String, localBounds: BoundingBox3d)? {
        // No signposts here. A scene asks once per object, and writing them took longer than the lookup itself.
        state.withLock { s in
            guard let place = s.stackCache.index(forKey: key) else { return nil }
            s.accessClock &+= 1
            s.stackCache.values[place].lastAccess = s.accessClock
            let entry = s.stackCache.values[place]
            return (entry.result, entry.evaluatedMeshHash, entry.localBounds)
        }
    }

    /// Initial admissions and retries both require a lease under the current policy.
    /// A refusal never invalidates the computed result for the current packet.
    private func retainCache(bytes: Int, documentID: DocumentID) -> ResourceLease? {
        guard resourceBroker.snapshot.pressure != .critical else { return nil }
        return try? resourceBroker.acquire(ResourceRequest(cacheBytes: bytes),
                                           priority: priority, documentID: documentID)
    }

    // Packet-local references to already computed outputs. Never expose a
    // refused result through a cache lookup or retain it past this solve.
    private struct PreviewRetries: Sendable {
        var stacks: [String: PendingStack] = [:]
        var displays: [String: PreBuiltDisplay] = [:]
    }

    private struct PendingStack: Sendable {
        let result: EvaluatedStackResult
        let hash: String
        let bounds: BoundingBox3d
        let bytes: Int
    }

    private struct PreBuiltDisplay: Sendable {
        let displayMesh: DisplayMeshHandle
        let diagnostics: [DiagnosticItem]
        let triangleCount: Int
        let bytes: Int
    }

    @discardableResult
    private func storeStackCache(
        key: String, documentID: DocumentID,
        result: EvaluatedStackResult,
        evaluatedMeshHash: String,
        localBounds: BoundingBox3d, epoch: CacheEpoch
    ) -> PendingStack? {
        let trace = Self.geometryTrace
        let interval = trace.beginInterval("CacheHandoff", id: trace.makeSignpostID())
        defer { trace.endInterval("CacheHandoff", interval) }
        let stack = PendingStack(result: result, hash: evaluatedMeshHash, bounds: localBounds,
                                 bytes: max(64, result.residentBytes))
        let refused = state.withLock { s in
            s.accepts(epoch, documentID: documentID) &&
                !admitStack(stack, key: key, documentID: documentID, epoch: epoch, state: &s)
        }
        return refused && epoch.previewSerial != nil ? stack : nil
    }

    private func admitStack(_ stack: PendingStack, key: String, documentID: DocumentID,
                            epoch: CacheEpoch, state s: inout CacheState) -> Bool {
        if s.stackCache[key] != nil { return true }
        guard let lease = retainCache(bytes: stack.bytes, documentID: documentID) else { return false }
        s.accessClock &+= 1
        s.stackCache[key] = StackCacheEntry(previewOwner: epoch.previewSerial == nil ? nil : documentID,
            result: stack.result, evaluatedMeshHash: stack.hash, localBounds: stack.bounds,
            estimatedBytes: stack.bytes, residency: lease, lastAccess: s.accessClock)
        return true
    }

    private func storeDisplay(_ display: PreBuiltDisplay, key: String, documentID: DocumentID,
                              epoch: CacheEpoch, retries: inout PreviewRetries) {
        let refused = state.withLock { s in
            s.accepts(epoch, documentID: documentID) &&
                !admitDisplay(display, key: key, documentID: documentID, epoch: epoch, state: &s)
        }
        if refused, epoch.previewSerial != nil { retries.displays[key] = display }
    }

    private func admitDisplay(_ display: PreBuiltDisplay, key: String, documentID: DocumentID,
                              epoch: CacheEpoch, state s: inout CacheState) -> Bool {
        if s.displayCache[key] != nil { return true }
        guard let lease = retainCache(bytes: display.bytes, documentID: documentID) else { return false }
        s.accessClock &+= 1
        s.displayCache[key] = DisplayCacheEntry(previewOwner: epoch.previewSerial == nil ? nil : documentID,
            displayMesh: display.displayMesh, diagnostics: display.diagnostics, triangleCount: display.triangleCount,
            estimatedBytes: display.bytes, residency: lease, lastAccess: s.accessClock)
        return true
    }

    private func touchDisplayCache(meshHash: String) -> Bool {
        state.withLock { s in
            guard var entry = s.displayCache[meshHash] else { return false }
            s.accessClock &+= 1
            entry.lastAccess = s.accessClock
            s.displayCache[meshHash] = entry
            return true
        }
    }

    private func resolveDisplayMesh(
        mesh: MeshHandle,
        meshHash: String, documentID: DocumentID,
        reference: Bool, epoch: CacheEpoch, retries: inout PreviewRetries, allocatedBytes: inout Int,
        displayTriangulations: inout Int,
        displayCacheHits: inout Int,
        diagnostics: inout [DiagnosticItem]
    ) -> (displayMesh: DisplayMeshHandle, triangleCount: Int)? {
        func ready() -> DisplayCacheEntry? {
            state.withLock { s in
                guard var entry = s.displayCache[meshHash] else { return nil }
                s.accessClock &+= 1
                entry.lastAccess = s.accessClock
                s.displayCache[meshHash] = entry
                return entry
            }
        }
        // As with stacks, only a missing result is worth waiting for.
        let lease = "display:" + meshHash
        var cached = reference ? nil : ready()
        let makes = !reference && cached == nil
        if makes {
            acquire(lease)
            cached = ready()
        }
        defer { if makes { release(lease) } }
        if let hit = cached {
            displayCacheHits += 1
            diagnostics.append(contentsOf: hit.diagnostics)
            return (hit.displayMesh, hit.triangleCount)
        }

        // Cache miss: triangulate outside the lock!
        displayTriangulations += 1
        switch mesh.triangulateDisplay() {
        case .success(let output):
            if !output.diagnostics.isEmpty {
                diagnostics.append(contentsOf: output.diagnostics)
            }
            let dm = output.displayMesh
            let triCount = dm.indexCount / 3
            let bytes = Self.estimateDisplayBytes(dm)
            allocatedBytes += bytes
            if !reference {
                storeDisplay(.init(displayMesh: dm, diagnostics: output.diagnostics, triangleCount: triCount, bytes: bytes),
                             key: meshHash, documentID: documentID, epoch: epoch, retries: &retries)
            }
            return (dm, triCount)

        case .failure(let err):
            diagnostics.append(DiagnosticItem(
                code: "EVAL_TRIANGULATION_FAILED",
                severity: .error,
                message: "Display triangulation failed: \(err.localizedDescription)",
                suggestedAction: "Inspect and repair degenerate or non-manifold mesh faces."
            ))
            return nil
        }
    }

    private static func estimateDisplayBytes(_ dm: DisplayMeshHandle) -> Int {
        let vBytes = dm.vertexCount * MemoryLayout<PGDisplayVertex>.stride
        let iBytes = (dm.indexCount + dm.wireIndexCount) * MemoryLayout<UInt32>.stride
        let sBytes = dm.submeshCount * MemoryLayout<PGDisplaySubmesh>.stride
        return max(64, vBytes + iBytes + sBytes)
    }

    /// Evicts least-recently-used unreferenced entries until `estimatedTotalBytes <= maxCacheBytes`.
    private static func evictUnreferencedLRU(
        state: inout CacheState,
        protectedStackKeys: Set<String>,
        protectedDisplayKeys: Set<String>,
        protectedDeformationIDs: Set<ObjectID> = []
    ) {
        var totalBytes = state.estimatedTotalBytes
        guard totalBytes > state.maxCacheBytes else { return }

        enum CandidateKind {
            case stack(String)
            case display(String)
            case deformation(ObjectID)
            case previewDeformation(DocumentID, ObjectID)
        }

        // Packet references keep geometry alive even if we decline to cache
        // it. Sacrifice transient residency before evicting committed results.
        var candidates: [(kind: CandidateKind, lastAccess: UInt64, preview: Bool)] = []
        for (key, entry) in state.stackCache where entry.previewOwner != nil || !protectedStackKeys.contains(key) {
            candidates.append((.stack(key), entry.lastAccess, entry.previewOwner != nil))
        }
        for (key, entry) in state.displayCache where entry.previewOwner != nil || !protectedDisplayKeys.contains(key) {
            candidates.append((.display(key), entry.lastAccess, entry.previewOwner != nil))
        }

        for (key, entry) in state.deformations where !protectedDeformationIDs.contains(key) {
            candidates.append((.deformation(key), entry.lastAccess, false))
        }

        for (doc, batch) in state.previews {
            for (id, entry) in batch.deformations {
                candidates.append((.previewDeformation(doc, id), entry.lastAccess, true))
            }
        }

        // Oldest accesses evicted first.
        candidates.sort { $0.preview != $1.preview ? $0.preview : $0.lastAccess < $1.lastAccess }

        for candidate in candidates {
            guard totalBytes > state.maxCacheBytes else { break }
            switch candidate.kind {
            case .previewDeformation(let doc, let id):
                if let removed = state.previews[doc]?.deformations.removeValue(forKey: id) {
                    totalBytes -= removed.estimatedBytes
                }
            case .deformation(let id):
                if let removed = state.deformations.removeValue(forKey: id) {
                    totalBytes -= removed.estimatedBytes
                }
            case .stack(let key):
                if let removed = state.stackCache.removeValue(forKey: key) {
                    totalBytes -= removed.estimatedBytes
                }
            case .display(let key):
                if let removed = state.displayCache.removeValue(forKey: key) {
                    totalBytes -= removed.estimatedBytes
                }
            }
        }
        if totalBytes > state.maxCacheBytes { state.transforms = nil }
    }

    // MARK: - Scene Camera & Light Extraction

    private static func orderedObjects(in snapshot: DocumentSnapshot) -> [ObjectID] {
        var result: [ObjectID] = []
        result.reserveCapacity(snapshot.objects.count)
        var seen = Set<ObjectID>()
        seen.reserveCapacity(snapshot.objects.count)

        for oid in snapshot.objectOrder where snapshot.objects[oid] != nil {
            if seen.insert(oid).inserted {
                result.append(oid)
            }
        }
        if result.count < snapshot.objects.count {
            for oid in snapshot.objects.keys.sorted() {
                if seen.insert(oid).inserted {
                    result.append(oid)
                }
            }
        }
        if snapshot.sceneLayout != nil { result.removeAll { !snapshot.belongsToSelectedScene($0) } }
        return result
    }

    private static func editorCamera(_ override: CameraOverride) -> EvaluatedCamera {
        let v = override.viewMatrix
        let up = SIMD3<Double>(v.columns.0.y, v.columns.1.y, v.columns.2.y).normalized() ?? SIMD3<Double>(0, 1, 0)
        let forward = SIMD3<Double>(-v.columns.0.z, -v.columns.1.z, -v.columns.2.z).normalized() ?? SIMD3<Double>(0, 0, -1)
        let projMatrix: simd_double4x4
        switch override.projection {
        case .perspective(let fl):
            projMatrix = CameraMath.perspective(focalLengthMM: fl, aspectRatio: override.aspectRatio, near: override.near, far: override.far)
        case .orthographic(let width):
            projMatrix = CameraMath.orthographic(width: width, aspectRatio: override.aspectRatio, near: override.near, far: override.far)
        }
        return EvaluatedCamera(
            objectID: nil,
            name: override.name,
            position: override.position,
            forward: forward,
            up: up,
            viewMatrix: v,
            projMatrix: projMatrix,
            projection: override.projection,
            near: override.near,
            far: override.far,
            aspectRatio: override.aspectRatio,
            showSafeFrame: override.showSafeFrame
        )
    }

    private static func resolveActiveCamera(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        tick: Int64,
        pose: EvaluatedPose,
        worldMatrices: [ObjectID: simd_double4x4],
        cameraOverride: CameraOverride?,
        cameraObjectID: ObjectID?,
        aspectRatio: Double
    ) -> EvaluatedCamera {
        let safeAspect = max(aspectRatio, 1e-6)

        if let override = cameraOverride { return editorCamera(override) }

        // Resolve scene camera object
        let resolvedCameraID: ObjectID? = {
            if let explicit = cameraObjectID, snapshot.belongsToSelectedScene(explicit),
               snapshot.objects[explicit]?.kind.cameraData != nil {
                return explicit
            }
            if let active = snapshot.shotCamera(clipID: clipID, tick: tick), snapshot.belongsToSelectedScene(active),
               snapshot.objects[active]?.kind.cameraData != nil {
                return active
            }
            return orderedObjects(in: snapshot).first { snapshot.objects[$0]?.kind.cameraData != nil }
        }()

        if let camID = resolvedCameraID,
           let camObj = snapshot.objects[camID],
           let worldMat = worldMatrices[camID],
           case .camera(let camData) = camObj.kind {
            let pos = SIMD3<Double>(worldMat.columns.3.x, worldMat.columns.3.y, worldMat.columns.3.z)

            let rawRight = SIMD3<Double>(worldMat.columns.0.x, worldMat.columns.0.y, worldMat.columns.0.z).normalized() ?? SIMD3<Double>(1, 0, 0)
            let rawUp = SIMD3<Double>(worldMat.columns.1.x, worldMat.columns.1.y, worldMat.columns.1.z).normalized() ?? SIMD3<Double>(0, 1, 0)
            let back = SIMD3<Double>(worldMat.columns.2.x, worldMat.columns.2.y, worldMat.columns.2.z).normalized() ?? SIMD3<Double>(0, 0, 1)

            let xAxis = simd_cross(rawUp, back).normalized() ?? rawRight
            let yAxis = simd_cross(back, xAxis).normalized() ?? rawUp
            let forward = -back

            let viewMatrix = simd_double4x4(columns: (
                SIMD4<Double>(xAxis.x, yAxis.x, back.x, 0.0),
                SIMD4<Double>(xAxis.y, yAxis.y, back.y, 0.0),
                SIMD4<Double>(xAxis.z, yAxis.z, back.z, 0.0),
                SIMD4<Double>(-simd_dot(xAxis, pos), -simd_dot(yAxis, pos), -simd_dot(back, pos), 1.0)
            ))

            let optics = CameraOptics.evaluated(camData.optics, of: camID, pose: pose, worldMatrices: worldMatrices)

            let evaluatedProjection: CameraProjection
            switch camData.projection {
            case .perspective(let restFL):
                let animatedFL = pose.cameraFocalLengths[camID] ?? restFL
                evaluatedProjection = .perspective(focalLengthMM: animatedFL)
            case .orthographic(let width):
                evaluatedProjection = .orthographic(width: width)
            }

            let projMatrix: simd_double4x4
            switch evaluatedProjection {
            case .perspective(let fl):
                projMatrix = CameraMath.perspective(focalLengthMM: fl, aspectRatio: safeAspect, near: camData.nearClip, far: camData.farClip, optics: optics)
            case .orthographic(let width):
                projMatrix = CameraMath.orthographic(width: width, aspectRatio: safeAspect, near: camData.nearClip, far: camData.farClip, optics: optics)
            }

            return EvaluatedCamera(
                objectID: camID,
                name: camObj.name,
                position: pos,
                forward: forward,
                up: yAxis,
                viewMatrix: viewMatrix,
                projMatrix: projMatrix,
                projection: evaluatedProjection,
                near: camData.nearClip,
                far: camData.farClip,
                aspectRatio: safeAspect,
                showSafeFrame: camData.showSafeFrame,
                optics: optics
            )
        }

        // Fallback default perspective camera when the scene contains no camera object.
        let eye = SIMD3<Double>(4.0, 3.0, 6.0)
        let target = SIMD3<Double>.zero
        let viewMatrix = CameraMath.lookAt(eye: eye, target: target)
        let projMatrix = CameraMath.perspective(focalLengthMM: 36.0, aspectRatio: safeAspect, near: 0.05, far: 1000.0)
        let forward = (target - eye).normalized() ?? SIMD3<Double>(0, 0, -1)
        let up = SIMD3<Double>(viewMatrix.columns.0.y, viewMatrix.columns.1.y, viewMatrix.columns.2.y).normalized() ?? SIMD3<Double>(0, 1, 0)
        return EvaluatedCamera(
            objectID: nil,
            name: "Default Camera",
            position: eye,
            forward: forward,
            up: up,
            viewMatrix: viewMatrix,
            projMatrix: projMatrix,
            projection: .perspective(focalLengthMM: 36.0),
            near: 0.05,
            far: 1000.0,
            aspectRatio: safeAspect,
            showSafeFrame: false
        )
    }

    private static func evaluateLights(
        snapshot: DocumentSnapshot, orderedObjectIDs: [ObjectID],
        pose: EvaluatedPose,
        worldMatrices: [ObjectID: simd_double4x4],
        cameraPositionWorld: SIMD3<Double>
    ) -> [EvaluatedLight] {
        var result: [EvaluatedLight] = []
        for oid in orderedObjectIDs {
            guard let obj = snapshot.objects[oid],
                  case .light(let lightData) = obj.kind,
                  let worldMat = worldMatrices[oid] else { continue }

            let worldPos = SIMD3<Double>(worldMat.columns.3.x, worldMat.columns.3.y, worldMat.columns.3.z)
            let relPos = SIMD3<Float>(
                Float(worldPos.x - cameraPositionWorld.x),
                Float(worldPos.y - cameraPositionWorld.y),
                Float(worldPos.z - cameraPositionWorld.z)
            )
            // Lights shine along local -Z (matching cameras and glTF KHR_lights_punctual).
            var worldDir = worldMat.transformDirection(SIMD3<Double>(0, 0, -1)).normalized() ?? SIMD3<Double>(0, -1, 0)
            let worldRight = worldMat.transformDirection(SIMD3<Double>(1, 0, 0)).normalized() ?? SIMD3<Double>(1, 0, 0)
            let worldUp = worldMat.transformDirection(SIMD3<Double>(0, 1, 0)).normalized() ?? SIMD3<Double>(0, 1, 0)
            let authored = pose.lightIntensities[oid] ?? lightData.intensity
            var intensity = lightData.shaping.exposureStops == 0 ? authored : authored * lightData.shaping.gain
            var color = lightData.effectiveColor
            if let sky = snapshot.environment.sunSky, sky.sunLightID == oid, case .directional = lightData.kind {
                let toSun = sky.directionToSun, sunlight = ScatteredSky.sunlight(toSun: toSun, haze: sky.haze)
                if sunlight == .zero, sky.nightAmount > 0 {
                    // The moon takes over long after the sun is gone.
                    worldDir = -sky.directionToMoon
                    color *= sky.moonlight
                } else {
                    worldDir = -toSun
                    color *= sunlight
                    if sunlight == .zero { intensity = 0 }
                }
            }

            let innerCos: Double
            let outerCos: Double
            var areaW: Double = 0.0
            var areaH: Double = 0.0
            switch lightData.kind {
            case .directional, .point:
                innerCos = 1.0
                outerCos = 0.0
            case .spot(let innerDeg, let outerDeg):
                let clampedInner = min(max(innerDeg, 0.0), 180.0)
                let clampedOuter = min(max(max(outerDeg, clampedInner), 0.0), 180.0)
                innerCos = cos(clampedInner * .pi / 180.0)
                outerCos = cos(clampedOuter * .pi / 180.0)
            case .area(let width, let height):
                innerCos = 1.0
                outerCos = 0.0
                areaW = max(1e-4, width)
                areaH = max(1e-4, height)
            }

            result.append(EvaluatedLight(
                objectID: oid,
                name: obj.name,
                kind: lightData.kind,
                worldPosition: worldPos,
                cameraRelativePosition: relPos,
                worldDirection: worldDir,
                worldRight: worldRight,
                worldUp: worldUp,
                linearColor: color,
                intensity: intensity,
                range: lightData.range,
                innerCosine: innerCos,
                outerCosine: outerCos,
                areaWidth: areaW,
                areaHeight: areaH,
                castsShadows: lightData.castsShadows,
                // The lights of the scene keep shining on isolated objects.
                viewportVisible: snapshot.viewportVisibleIgnoringIsolation(objectID: oid),
                renderVisible: snapshot.effectiveRenderVisible(objectID: oid),
                shaping: lightData.shaping
            ))
        }
        return result
    }
}

// MARK: - Uncached differential verification

public extension RenderPacket {
    /// Ignore transient packet serials, profiling data and diagnostic UUIDs. Compare
    /// evaluated geometry and the actual triangulated buffers consumed by the renderer.
    func differences(from reference: RenderPacket) -> [String] {
        var failures = [String]()
        if documentID != reference.documentID || documentRevision != reference.documentRevision ||
            evaluatedTick != reference.evaluatedTick || clipID != reference.clipID || quality != reference.quality {
            failures.append("request")
        }
        if evaluatedPose != reference.evaluatedPose || worldMatrices != reference.worldMatrices ||
            skeletons != reference.skeletons { failures.append("pose") }
        if activeCamera != reference.activeCamera || cameraPositionWorld != reference.cameraPositionWorld ||
            lights != reference.lights || environment != reference.environment { failures.append("lighting or camera") }
        if materials != reference.materials || images != reference.images { failures.append("materials or images") }
        if realizedSources != reference.realizedSources || instances != reference.instances || instanceBatches != reference.instanceBatches || sceneBounds != reference.sceneBounds ||
            pickIDToObjectID != reference.pickIDToObjectID { failures.append("instances") }
        if volumes != reference.volumes { failures.append("volumes") }
        if hasBlockingErrors != reference.hasBlockingErrors ||
            !diagnostics.elementsEqual(reference.diagnostics, by: {
                $0.code == $1.code && $0.severity == $1.severity && $0.message == $1.message &&
                $0.targetEntity == $1.targetEntity && $0.suggestedAction == $1.suggestedAction && $0.rawDetails == $1.rawDetails
            }) { failures.append("diagnostics") }

        func equal<T>(_ lhs: UnsafeBufferPointer<T>, _ rhs: UnsafeBufferPointer<T>) -> Bool {
            guard lhs.count == rhs.count else { return false }
            guard !lhs.isEmpty, let a = lhs.baseAddress, let b = rhs.baseAddress else { return true }
            return memcmp(a, b, lhs.count * MemoryLayout<T>.stride) == 0
        }

        if meshes.keys != reference.meshes.keys { failures.append("mesh keys") }
        for key in meshes.keys.sorted() {
            guard let lhs = meshes[key], let rhs = reference.meshes[key] else { continue }
            if lhs.evaluatedMeshHash != rhs.evaluatedMeshHash || lhs.localBounds != rhs.localBounds ||
                lhs.isReadOnlyPreview != rhs.isReadOnlyPreview || lhs.triangleCount != rhs.triangleCount ||
                lhs.vertexCount != rhs.vertexCount || lhs.meshHandle.contentHashHex != rhs.meshHandle.contentHashHex ||
                !equal(lhs.displayMesh.indices, rhs.displayMesh.indices) ||
                !equal(lhs.displayMesh.vertices, rhs.displayMesh.vertices) ||
                !equal(lhs.displayMesh.wireIndices, rhs.displayMesh.wireIndices) ||
                !equal(lhs.displayMesh.submeshes, rhs.displayMesh.submeshes) {
                failures.append("mesh " + key)
            }
        }
        return failures
    }
}
