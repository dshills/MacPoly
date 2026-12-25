import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

/// Integrate scene-linear subframes through either tiled renderer. Each callback
/// sees one crop and exactly its assigned global sample range. The subject may move,
/// deform or change topology during the shutter. The camera is `cameraObjectID`, or the
/// one of the shot when the shutter opens. Only completed tiles are cached.
public enum TemporalTransport {
    public typealias Trace = (RenderPacket, PathTracerSettings, PathTraceTilePlan,
                              (PathTraceTile) throws -> Void) throws -> Void

    @discardableResult
    public static func render(
        snapshot: DocumentSnapshot, clipID: ClipID? = nil, frame: Int, cameraObjectID: ObjectID? = nil, settings: PathTracerSettings,
        plan: PathTraceTilePlan, backend: String, evaluator: SceneEvaluator = SceneEvaluator(),
        strata: Int = 8, checkpointDirectory: URL? = nil, isCancelled: @Sendable () -> Bool = { false },
        progress: (PathTraceTileMetrics) -> Void = { _ in }, consume: (PathTraceTile) throws -> Void,
        trace: Trace
    ) throws -> PathTraceTileMetrics {
        try plan.validate(settings: settings)
        guard (1...64).contains(strata), (0...1).contains(settings.motionBlurShutter),
              (-1_000_000_000...1_000_000_000).contains(frame) else {
            throw PolyCoreError.invalidOperation("Invalid shutter interval, frame index or temporal sample count.")
        }
        let id = clipID ?? snapshot.renderSettings.activeClipID
        let clip = id.flatMap { snapshot.clips[$0] }
        if let id, clip == nil { throw PolyCoreError.clipNotFound(id) }
        let start = clip?.tick(atFrame: frame) ?? TimeClock.frameToTicks(frame: frame, fps: 24)
        let end = clip?.tick(atFrame: frame + 1) ?? TimeClock.frameToTicks(frame: frame + 1, fps: 24)
        let duration = Double(end - start) * settings.motionBlurShutter
        let total = settings.samplesPerPixel
        let steps = duration > 0 ? min(total, strata) : 1
        // The shutter keeps the camera it opened with, also when a marker changes the camera before it closes.
        let camera = cameraObjectID ?? snapshot.shotCamera(clipID: id, tick: start)
        let aspect = Double(plan.width) / Double(plan.height)
        func packet(at tick: Int64) throws -> RenderPacket {
            guard !isCancelled() else { throw CancellationError() }
            let value = evaluator.evaluate(snapshot: snapshot, clipID: id, tick: tick, quality: .full,
                                           cameraObjectID: camera, aspectRatio: aspect)
            guard !value.hasBlockingErrors else {
                throw PolyCoreError.invalidOperation("Shutter evaluation failed at tick \(tick).")
            }
            return value
        }
        let opening = try packet(at: start)
        let closing = settings.enableAOVExport && duration > 0 ? try packet(at: start + Int64(duration.rounded())) : nil
        let calibrated = opening.calibratedLighting || plan.calibrated
        let revision = backend == "cpu" ? (calibrated ? "v8" : "v3") : (calibrated ? "v8" : "v2")
        let surfaces = !calibrated && opening.realisticSurfaces ? "-surfaces" : ""
        let sky = opening.environment.fullSkyLight && backend != "cpu" ? "-sky-v2" : ""
        let identity = "temporal-\(revision)\(surfaces)\(sky)-\(backend)-\(steps)-\(opening.calibratedLighting)"
        return try plan.render(packet: opening, settings: settings, engine: identity,
            checkpointDirectory: checkpointDirectory, isCancelled: isCancelled, progress: progress, consume: consume) { work in
            let n = work.width * work.height
            let scratch = n * (settings.enableAOVExport ? 592 + 48*(opening.shaderAOVs.count + LightGroupPasses(packet: opening, enabled: true).passes.count) : 144)
            guard scratch < plan.memoryLimitBytes else {
                throw PolyCoreError.invalidOperation("Temporal accumulation exceeds the tile budget. Reduce the tile size.")
            }
            let lease = try evaluator.resourceBroker.acquire(.init(cpuScratchBytes: scratch), priority: .background,
                                                             documentID: snapshot.documentID)
            defer { lease.release() }
            var accumulated = Accumulator(count: n)
            for i in 0..<steps {
                guard !isCancelled() else { throw CancellationError() }
                let first = i * total / steps, last = (i+1) * total / steps
                let fraction = Double(first + last) / (2 * Double(total))
                let middle = start + Int64((duration * fraction).rounded(.toNearestOrEven))
                let sample = middle == start ? opening : try packet(at: middle)
                let subplan = PathTraceTilePlan(width: plan.width, height: plan.height, tileSize: plan.tileSize,
                    overscan: plan.overscan, cropX: work.filmX, cropY: work.filmY, cropWidth: work.width, cropHeight: work.height,
                    sampleStart: plan.sampleStart + first, transparentBackground: plan.transparentBackground,
                    calibrated: plan.calibrated, memoryLimitBytes: plan.memoryLimitBytes - scratch, transport: plan.transport,
                    indirectClamp: plan.indirectClamp)
                var batch = settings
                batch.samplesPerPixel = last - first
                batch.motionBlurShutter = 0 // the camera is already evaluated at the sampled time
                var received: PathTraceTile?
                try trace(sample, batch, subplan) { tile in
                    guard received == nil, tile.width == work.width, tile.height == work.height,
                          tile.x == 0, tile.y == 0 else {
                        throw PolyCoreError.invalidOperation("Temporal renderer returned an unexpected crop.")
                    }
                    received = tile
                }
                guard let tile = received else { throw PolyCoreError.invalidOperation("Temporal renderer did not deliver a tile.") }
                let center = i == steps / 2
                try accumulated.add(tile, weight: Float(last - first) / Float(total), center: center)
                if center, let closing, let ids = tile.passes["ObjectID"], let positions = tile.passes["Position"] {
                    let motion = TemporalVectors(packet: sample, open: opening, close: closing,
                                                 broker: evaluator.resourceBroker, plan: plan)
                    accumulated.vectors = try motion.vectors(ids: ids, positions: positions, isCancelled: isCancelled)
                }
            }
            return accumulated.finish(work: work, packet: opening)
        }
    }

    private struct Accumulator {
        var beauty, albedo, normal: [SIMD4<Float>]
        var depth: [Float]
        var passes = [String:[SIMD4<Float>]]()
        var vectors: [SIMD4<Float>]?
        var names: Set<String>?

        init(count: Int) {
            beauty = .init(repeating: .zero, count: count)
            albedo = .init(repeating: .zero, count: count)
            normal = .init(repeating: .zero, count: count)
            depth = .init(repeating: 0, count: count)
        }

        mutating func add(_ tile: PathTraceTile, weight: Float, center: Bool) throws {
            let n = beauty.count
            let keys = Set(tile.passes.keys)
            guard tile.beauty.count == n, tile.albedo.count == n, tile.normal.count == n, tile.depth.count == n,
                  tile.passes.values.allSatisfy({ $0.count == n }), names == nil || names == keys else {
                throw PolyCoreError.invalidOperation("Inconsistent temporal film planes.")
            }
            names = keys
            for i in 0..<n {
                beauty[i] += tile.beauty[i] * weight
                albedo[i] += tile.albedo[i] * weight
                normal[i] += tile.normal[i] * weight
                depth[i] += tile.depth[i] * weight
            }
            for (name, values) in tile.passes {
                if name == "ObjectID" || name == "MaterialID" || name == "Position" || name == "Vector" {
                    if center { passes[name] = values }
                } else {
                    var plane = passes.removeValue(forKey: name) ?? .init(repeating: .zero, count: n)
                    for i in 0..<n { plane[i] += values[i] * weight }
                    passes[name] = plane
                }
            }
        }

        mutating func finish(work: PathTraceTileWork, packet: RenderPacket) -> PathTraceTile {
            if let vectors { passes["Vector"] = vectors }
            let bytes: [UInt8], dither = FineDither(width: work.width, left: work.filmX, top: work.filmY)
            if let processor = packet.filmColor {
                bytes = processor.displayRGBA8(beauty, premultiplied: true, dither: dither)
            } else {
                let gain = Float(exp2(packet.environment.exposureStops))
                var pixels = [UInt8](repeating: 0, count: beauty.count * 4)
                for (index, rgb) in beauty.enumerated() where rgb.w > 0 {
                    for c in 0..<3 { pixels[index * 4 + c] = ColorService.linearToSRGB8(rgb[c] * gain / rgb.w, shift: dither.shift(index)) }
                    pixels[index * 4 + 3] = ColorService.linearToUInt8(rgb.w)
                }
                bytes = pixels
            }
            return PathTraceTile(x: work.x, y: work.y, width: work.width, height: work.height,
                beauty: beauty, albedo: albedo, normal: normal, depth: depth, rgba8: bytes, passes: passes,
                                 shaderAOVs: packet.shaderAOVs.filter { passes[$0.name] != nil })
        }
    }
}

extension MetalPathTracer {
    @discardableResult
    public func renderTemporalTiles(
        snapshot: DocumentSnapshot, clipID: ClipID? = nil, frame: Int, cameraObjectID: ObjectID? = nil, settings: PathTracerSettings,
        plan: PathTraceTilePlan, evaluator: SceneEvaluator = SceneEvaluator(), strata: Int = 8,
        checkpointDirectory: URL? = nil, isCancelled: @Sendable () -> Bool = { false },
        progress: (PathTraceTileMetrics) -> Void = { _ in }, consume: (PathTraceTile) throws -> Void
    ) throws -> PathTraceTileMetrics {
        try TemporalTransport.render(snapshot: snapshot, clipID: clipID, frame: frame, cameraObjectID: cameraObjectID, settings: settings,
            plan: plan, backend: "metal-\(device.registryID)", evaluator: evaluator, strata: strata,
            checkpointDirectory: checkpointDirectory, isCancelled: isCancelled, progress: progress, consume: consume) {
                packet, batch, crop, deliver in
            _ = try renderTiles(packet: packet, settings: batch, plan: crop, isCancelled: isCancelled, consume: deliver)
        }
    }
}

/// Project the same material point at shutter close and open. XY are forward
/// pixel offsets from the reference sample, ZW are backward offsets. Missing
/// correspondences have no vector, while their radiance is still integrated.
private struct TemporalVectors {
    let packet: RenderPacket
    let open: RenderPacket
    let close: RenderPacket
    let broker: ResourceBroker
    let plan: PathTraceTilePlan

    struct Subject {
        let world: simd_double4x4
        let mesh: EvaluatedRenderMesh
    }

    func subject(_ pick: UInt32, in scene: RenderPacket) -> Subject? {
        guard let id = packet.objectID(forPickID: pick) else { return nil }
        if let selected = packet.placement(forPickID: pick) {
            for batch in scene.instanceBatches where batch.prototype.objectID == id {
                guard let mesh = scene.meshes[batch.prototype.contentKey] else { continue }
                let same = scene.placement(forPickID: pick)
                let match = same?.stableID == selected.stableID && scene.batch(forPickID: pick)?.placements.first?.pickID == batch.placements.first?.pickID
                    ? same : batch.placements.first { $0.stableID == selected.stableID }
                if let match {
                    return Subject(world: batch.prototype.worldMatrix * match.localMatrix.placementMatrix, mesh: mesh)
                }
            }
            return nil
        }
        guard let instance = scene.instances.first(where: { $0.objectID == id }),
              let mesh = scene.meshes[instance.contentKey] else { return nil }
        return Subject(world: instance.worldMatrix, mesh: mesh)
    }

    func project(_ point: SIMD3<Double>, in scene: RenderPacket) -> SIMD2<Double>? {
        let projected = scene.activeCamera.viewProjMatrix * SIMD4<Double>(point, 1)
        guard projected.w > 1e-10 else { return nil }
        let half = SIMD2(Double(plan.width) * 0.5, Double(plan.height) * -0.5)
        let p = SIMD2<Double>(projected.x, projected.y) * half / projected.w
        return p.x.isFinite && p.y.isFinite ? p : nil
    }

    func vectors(ids: [SIMD4<Float>], positions: [SIMD4<Float>],
                 isCancelled: @Sendable () -> Bool) throws -> [SIMD4<Float>] {
        var result = [SIMD4<Float>](repeating: .zero, count: ids.count)
        let groups = Dictionary(grouping: ids.indices, by: { ids[$0].x.bitPattern })
        for (pick, pixels) in groups where pick != 0 {
            guard !isCancelled() else { throw CancellationError() }
            guard let middle = subject(pick, in: packet), let before = subject(pick, in: open),
                  let after = subject(pick, in: close) else { continue }
            let inverse = middle.world.inverse
            let deforming = middle.mesh.evaluatedMeshHash != before.mesh.evaluatedMeshHash ||
                            middle.mesh.evaluatedMeshHash != after.mesh.evaluatedMeshHash
            let mesh = middle.mesh.meshHandle
            let opening = before.mesh.meshHandle
            let closing = after.mesh.meshHandle
            let bytes = deforming ? 96 * (mesh.cornerCount + opening.vertexCount + closing.vertexCount) : 0
            let lease = try broker.acquire(.init(cpuScratchBytes: bytes), priority: .background,
                                           documentID: packet.documentID)
            defer { lease.release() }
            let index = deforming ? try mesh.makeSurfaceIndex(resourceBroker: broker, priority: .background,
                                                               documentID: packet.documentID).get() : nil
            let corners: [UInt64:UInt64] = deforming ? Dictionary(uniqueKeysWithValues: mesh.corners.map { ($0.id,$0.vertexID) }) : [:]
            func points(_ handle: MeshHandle) -> [UInt64:SIMD3<Double>] {
                Dictionary(uniqueKeysWithValues: handle.vertices.map { ($0.id,SIMD3<Double>(pgVec3d: $0.position)) })
            }
            let first = deforming ? points(opening) : [:]
            let last = deforming ? points(closing) : [:]
            pixel: for i in pixels {
                let p = positions[i]
                let point = SIMD3<Double>(Double(p.x),Double(p.y),Double(p.z))
                let local = inverse.transformPoint(point)
                var from = local
                var to = local
                if let index {
                    guard let hit = index.nearest(to: local) else { continue }
                    from = .zero
                    to = .zero
                    for k in 0..<3 {
                        guard let id = corners[hit.cornerIDs[k]], let a = first[id], let b = last[id] else { continue pixel }
                        from += a * hit.barycentric[k]
                        to += b * hit.barycentric[k]
                    }
                }
                guard let current = project(point, in: packet),
                      let prev = project(before.world.transformPoint(from), in: open),
                      let next = project(after.world.transformPoint(to), in: close) else { continue }
                let forward = SIMD2<Float>(next - current)
                let backward = SIMD2<Float>(prev - current)
                result[i] = [forward.x, forward.y, backward.x, backward.y]
            }
        }
        return result
    }
}
