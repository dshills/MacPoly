import Accelerate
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
    static func panelKey(_ packet: RenderPacket, plan: PathTraceTilePlan) -> String {
        guard !packet.calibratedLighting, !plan.calibrated else { return "" }
        for lamp in packet.lights where lamp.renderVisible && lamp.intensity > 0 {
            if case .area = lamp.kind, lamp.areaWidth < 0.001 || lamp.areaHeight < 0.001 { return "-panel-v1" }
        }
        return ""
    }

    static func sheenKey(_ packet: RenderPacket, plan: PathTraceTilePlan) -> String {
        guard packet.realisticSurfaces || packet.calibratedLighting || plan.calibrated else { return "" }
        return packet.materials.values.contains { $0.sheenColor.max() > 0 } ? "-sheen-v1" : ""
    }

    static func heightFogKey(_ packet: RenderPacket) -> String {
        let air = packet.environment.atmosphere
        return air.isActive && air.fogHeightFalloff > 0 ? "-height-fog-v1" : ""
    }

    static func fiberKey(_ packet: RenderPacket, plan: PathTraceTilePlan) -> String {
        let key = packet.calibratedLighting || plan.calibrated ? "-fiber-v5" : "-fiber-v4"
        for material in packet.materials.values {
            if material.hairRoughness > 0 { return key }
            guard let program = material.shaderGraph?.program else { continue }
            if program.nodes.contains(where: { $0.op == .hair }) ||
                program.groups.contains(where: { $0.nodes.contains(where: { $0.op == .hair }) }) {
                return key
            }
        }
        return ""
    }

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
        guard (-1_000_000_000...1_000_000_000).contains(frame) else {
            throw PolyCoreError.invalidOperation("Invalid shutter interval, frame index or temporal sample count.")
        }
        let id = clipID ?? snapshot.renderSettings.activeClipID
        let clip = id.flatMap { snapshot.clips[$0] }
        if let id, clip == nil { throw PolyCoreError.clipNotFound(id) }
        let start = clip?.tick(atFrame: frame) ?? TimeClock.frameToTicks(frame: frame, fps: 24)
        let end = clip?.tick(atFrame: frame + 1) ?? TimeClock.frameToTicks(frame: frame + 1, fps: 24)
        let aspect = Double(plan.width) / Double(plan.height)
        return try render(start: start, next: end, settings: settings, plan: plan, backend: backend, evaluator: evaluator, documentID: snapshot.documentID,
                          strata: strata, checkpointDirectory: checkpointDirectory, isCancelled: isCancelled, progress: progress, consume: consume, trace: trace) { tick, camera in
            evaluator.evaluate(snapshot: snapshot, clipID: id, tick: tick, quality: .full, cameraObjectID: camera ?? cameraObjectID, aspectRatio: aspect)
        }
    }

    /// The shutter opens at `start` and stays open for `settings.motionBlurShutter` of the time to `next`.
    /// `evaluate` receives the camera that the shutter opened with. A cut in between must not change it.
    /// `splits` also hands out about half of the samples on their own, from every other moment, for a filter that compares both halves.
    /// `motion` holds two times whose positions give the Vector pass of a picture without blur.
    @discardableResult
    static func render(
        start: Int64, next end: Int64, settings: PathTracerSettings, plan: PathTraceTilePlan, backend: String, evaluator: SceneEvaluator,
        documentID: DocumentID?, strata: Int, splits: Bool = false, motion: (before: Int64, after: Int64)? = nil, checkpointDirectory: URL? = nil,
        isCancelled: @Sendable () -> Bool, progress: (PathTraceTileMetrics) -> Void = { _ in }, consume: (PathTraceTile) throws -> Void,
        trace: Trace, evaluate: (_ tick: Int64, _ camera: ObjectID?) throws -> RenderPacket
    ) throws -> PathTraceTileMetrics {
        try plan.validate(settings: settings)
        guard (1...64).contains(strata), (0...1).contains(settings.motionBlurShutter), end >= start else {
            throw PolyCoreError.invalidOperation("Invalid shutter interval, frame index or temporal sample count.")
        }
        let duration = Double(end - start) * settings.motionBlurShutter
        let total = settings.samplesPerPixel
        let steps = duration > 0 ? min(total, strata) : 1
        // Every tile sees the same times, so each one is evaluated once.
        var packets = [Int64: RenderPacket]()
        var camera: ObjectID?
        func packet(at tick: Int64) throws -> RenderPacket {
            guard !isCancelled() else { throw CancellationError() }
            if let known = packets[tick] { return known }
            let value = try evaluate(tick, camera)
            guard !value.hasBlockingErrors else {
                throw PolyCoreError.invalidOperation("Shutter evaluation failed at tick \(tick).")
            }
            packets[tick] = value
            return value
        }
        let opening = try packet(at: start)
        camera = opening.activeCamera.objectID
        let span = settings.enableAOVExport ? (duration > 0 ? (before: start, after: start + Int64(duration.rounded())) : motion) : nil
        let compared = try span.map { (open: try packet(at: $0.before), close: try packet(at: $0.after)) }
        var vectors: TemporalVectors?
        let calibrated = opening.calibratedLighting || plan.calibrated
        // Use the same camera intersection rule for every shutter sample.
        let realistic = calibrated || opening.realisticSurfaces
        let revision = backend == "cpu" ? (realistic ? "v13" : "v6") : (realistic ? "v28" : "v20")
        let surfaces = !calibrated && opening.realisticSurfaces ? "-surfaces" : ""
        // A clear pane can enter the frame after the shutter opens.
        let cpuWindow = (calibrated || opening.realisticSurfaces) && plan.indirectClamp == nil
        let sky = !opening.environment.fullSkyLight ? "" : backend != "cpu" ? "-sky-v2" : cpuWindow ? "-window-v1" : ""
        // Hair, cloth, height fog or a small panel may enter the picture after the shutter opens.
        // Reuse the sample cache and the exact ticks used by the tile loop.
        var fiber = "", fog = "", sheen = "", panel = ""
        if backend != "cpu", checkpointDirectory != nil {
            fiber = fiberKey(opening, plan: plan)
            fog = heightFogKey(opening)
            sheen = sheenKey(opening, plan: plan)
            panel = panelKey(opening, plan: plan)
            for i in 0..<steps where fiber.isEmpty || fog.isEmpty || sheen.isEmpty || (!calibrated && panel.isEmpty) {
                let first = i * total / steps, last = (i+1) * total / steps
                let tick = moment(first..<last, of: total, start: start, duration: duration)
                let sample = try packet(at: tick)
                if fiber.isEmpty { fiber = fiberKey(sample, plan: plan) }
                if fog.isEmpty { fog = heightFogKey(sample) }
                if sheen.isEmpty { sheen = sheenKey(sample, plan: plan) }
                if panel.isEmpty { panel = panelKey(sample, plan: plan) }
            }
        }
        // Cameras can share opening matrices and move apart during the shutter.
        // A new prefix also excludes older checkpoints whose camera is unknown.
        let panorama = backend == "cpu" ? CPUPathTracer.panoramaKey(plan) : ""
        // A stratum with multiple samples can contribute filtered beauty.
        // With exported passes the temporal accumulator uses raw beauty instead.
        let filtered = backend != "cpu" && settings.enableDenoiser && !settings.enableAOVExport && total > steps
        let film = filtered ? FilmDenoiserSource.checkpointSuffix : ""
        let identity = "temporal-camera-v1-\(camera?.uuidString ?? "none")-\(revision)\(surfaces)\(sky)\(fiber)\(fog)\(sheen)\(panel)\(film)-\(backend)-\(steps)-\(opening.calibratedLighting)\(panorama)"
        return try plan.render(packet: opening, settings: settings, engine: identity,
            checkpointDirectory: checkpointDirectory, isCancelled: isCancelled, progress: progress, consume: consume) { work in
            let n = work.width * work.height
            let scratch = n * (settings.enableAOVExport ? 592 + 48*(opening.shaderAOVs.count + LightGroupPasses(packet: opening, enabled: true).passes.count) : 144) + (splits ? n * 104 : 0)
            guard scratch < plan.memoryLimitBytes else {
                throw PolyCoreError.invalidOperation("Temporal accumulation exceeds the tile budget. Reduce the tile size.")
            }
            let lease = try evaluator.resourceBroker.acquire(.init(cpuScratchBytes: scratch), priority: .background,
                                                             documentID: documentID)
            defer { lease.release() }
            var accumulated = Accumulator(count: n, splits: splits && steps > 1)
            for i in 0..<steps {
                guard !isCancelled() else { throw CancellationError() }
                let first = i * total / steps, last = (i+1) * total / steps
                let middle = moment(first..<last, of: total, start: start, duration: duration)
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
                if center, let compared, let ids = tile.passes["ObjectID"], let positions = tile.passes["Position"] {
                    let motion = vectors ?? TemporalVectors(packet: sample, open: compared.open, close: compared.close,
                                                            broker: evaluator.resourceBroker, plan: plan)
                    vectors = motion
                    accumulated.vectors = try motion.vectors(ids: ids, positions: positions, isCancelled: isCancelled)
                }
            }
            return accumulated.finish(work: work, packet: opening)
        }
    }

    /// When the shutter sees these samples.
    static func moment(_ samples: Range<Int>, of total: Int, start: Int64, duration: Double) -> Int64 {
        let fraction = Double(samples.lowerBound + samples.upperBound) / (2 * Double(total))
        return start + Int64((duration * fraction).rounded(.toNearestOrEven))
    }

    private struct Accumulator {
        var beauty, albedo, normal: [SIMD4<Float>]
        var depth: [Float]
        var passes = [String:[SIMD4<Float>]]()
        var vectors: [SIMD4<Float>]?
        var names: Set<String>?
        /// Every other moment on its own, and how much both parts weigh so far.
        var half: FilmHalf?
        var weights = (first: Float(0), second: Float(0))

        init(count: Int, splits: Bool) {
            beauty = .init(repeating: .zero, count: count)
            albedo = .init(repeating: .zero, count: count)
            normal = .init(repeating: .zero, count: count)
            depth = .init(repeating: 0, count: count)
            if splits { half = FilmHalf(color: beauty, albedo: albedo, normal: normal, depth: depth) }
        }

        mutating func add(_ tile: PathTraceTile, weight: Float, center: Bool) throws {
            let n = beauty.count
            let keys = Set(tile.passes.keys)
            guard tile.beauty.count == n, tile.albedo.count == n, tile.normal.count == n, tile.depth.count == n,
                  tile.passes.values.allSatisfy({ $0.count == n }), names == nil || names == keys else {
                throw PolyCoreError.invalidOperation("Inconsistent temporal film planes.")
            }
            names = keys
            var scaled = [Float](repeating: 0, count: n * 4)
            Self.add(tile.beauty, weight, to: &beauty, &scaled)
            Self.add(tile.albedo, weight, to: &albedo, &scaled)
            Self.add(tile.normal, weight, to: &normal, &scaled)
            Self.add(tile.depth, weight, to: &depth, &scaled)
            if half != nil {
                if weights.first <= weights.second {
                    weights.first += weight
                    Self.add(tile.beauty, weight, to: &half!.color, &scaled)
                    Self.add(tile.albedo, weight, to: &half!.albedo, &scaled)
                    Self.add(tile.normal, weight, to: &half!.normal, &scaled)
                    Self.add(tile.depth, weight, to: &half!.depth, &scaled)
                } else {
                    weights.second += weight
                }
            }
            for (name, values) in tile.passes {
                if name == "ObjectID" || name == "MaterialID" || name == "Position" || name == "Vector" {
                    if center { passes[name] = values }
                } else {
                    var plane = passes.removeValue(forKey: name) ?? .init(repeating: .zero, count: n)
                    Self.add(values, weight, to: &plane, &scaled)
                    passes[name] = plane
                }
            }
        }

        /// Multiplies and adds in two rounded steps. A fused step could differ with the place of a pixel in its tile.
        private static func add<T>(_ values: [T], _ weight: Float, to sum: inout [T], _ scaled: inout [Float]) {
            let count = vDSP_Length(values.count * MemoryLayout<T>.stride / MemoryLayout<Float>.stride)
            values.withUnsafeBytes { source in
                sum.withUnsafeMutableBytes { target in
                    guard let from = source.baseAddress?.assumingMemoryBound(to: Float.self),
                          let to = target.baseAddress?.assumingMemoryBound(to: Float.self) else { return }
                    withUnsafePointer(to: weight) { vDSP_vsmul(from, 1, $0, &scaled, 1, count) }
                    vDSP_vadd(to, 1, scaled, 1, to, 1, count)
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
            var tile = PathTraceTile(x: work.x, y: work.y, width: work.width, height: work.height,
                beauty: beauty, albedo: albedo, normal: normal, depth: depth, rgba8: bytes, passes: passes,
                                 shaderAOVs: packet.shaderAOVs.filter { passes[$0.name] != nil })
            tile.firstHalf = half.map { ($0.scaled(by: 1 / weights.first), weights.first / (weights.first + weights.second)) }
            return tile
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
final class TemporalVectors {
    let packet: RenderPacket
    let open: RenderPacket
    let close: RenderPacket
    let broker: ResourceBroker
    let plan: PathTraceTilePlan

    struct Subject {
        let world: simd_double4x4
        let mesh: EvaluatedRenderMesh
    }

    /// Particles bring up to 100,000 copies, so nothing here is searched in a list.
    private struct Index {
        struct Batch {
            let world: simd_double4x4
            let mesh: EvaluatedRenderMesh
            let first: UInt32?
            let placements: [RenderPlacement]
            let positions: [UInt64: Int]
        }
        var batches = [ObjectID: [Batch]]()
        var objects = [ObjectID: Subject]()

        init(_ scene: RenderPacket) {
            for batch in scene.instanceBatches {
                guard let mesh = scene.meshes[batch.prototype.contentKey] else { continue }
                batches[batch.prototype.objectID, default: []].append(Batch(
                    world: batch.prototype.worldMatrix, mesh: mesh, first: batch.placements.first?.pickID, placements: batch.placements,
                    positions: Dictionary(batch.placements.enumerated().map { ($0.element.stableID, $0.offset) }, uniquingKeysWith: { first, _ in first })))
            }
            for instance in scene.instances where objects[instance.objectID] == nil {
                objects[instance.objectID] = scene.meshes[instance.contentKey].map { Subject(world: instance.worldMatrix, mesh: $0) }
            }
        }

        func subject(_ id: ObjectID, _ copy: RenderPlacement?) -> Subject? {
            guard let copy else { return objects[id] }
            for batch in batches[id] ?? [] {
                // The same place in the list wins, because copies may share an identity.
                var found: Int?
                if let first = batch.first, copy.pickID >= first, Int(copy.pickID - first) < batch.placements.count,
                   batch.placements[Int(copy.pickID - first)].stableID == copy.stableID { found = Int(copy.pickID - first) }
                if let i = found ?? batch.positions[copy.stableID] {
                    return Subject(world: batch.world * batch.placements[i].localMatrix.placementMatrix, mesh: batch.mesh)
                }
            }
            return nil
        }
    }

    /// Where the points of a changing mesh are before and after.
    private final class Deformation {
        let surface: MeshSurfaceIndex
        let corners: [UInt64: UInt64]
        let first, last: [UInt64: SIMD3<Double>]
        let lease: ResourceLease

        init(_ mesh: MeshHandle, _ opening: MeshHandle, _ closing: MeshHandle, _ broker: ResourceBroker, _ document: DocumentID?) throws {
            lease = try broker.acquire(.init(cpuScratchBytes: 96 * (mesh.cornerCount + opening.vertexCount + closing.vertexCount)),
                                       priority: .background, documentID: document)
            surface = try mesh.makeSurfaceIndex(resourceBroker: broker, priority: .background, documentID: document).get()
            corners = Dictionary(uniqueKeysWithValues: mesh.corners.map { ($0.id, $0.vertexID) })
            func points(_ handle: MeshHandle) -> [UInt64: SIMD3<Double>] {
                Dictionary(uniqueKeysWithValues: handle.vertices.map { ($0.id, SIMD3<Double>(pgVec3d: $0.position)) })
            }
            first = points(opening)
            last = points(closing)
        }
    }

    private lazy var now = Index(packet)
    private lazy var before = Index(open)
    private lazy var after = Index(close)
    private var deformations = [[String]: Deformation]()

    init(packet: RenderPacket, open: RenderPacket, close: RenderPacket, broker: ResourceBroker, plan: PathTraceTilePlan) {
        self.packet = packet
        self.open = open
        self.close = close
        self.broker = broker
        self.plan = plan
    }

    private func deformation(_ middle: EvaluatedRenderMesh, _ before: EvaluatedRenderMesh, _ after: EvaluatedRenderMesh) throws -> Deformation? {
        let key = [middle.evaluatedMeshHash, before.evaluatedMeshHash, after.evaluatedMeshHash]
        guard key[0] != key[1] || key[0] != key[2] else { return nil }
        if let known = deformations[key] { return known }
        func make() throws -> Deformation { try Deformation(middle.meshHandle, before.meshHandle, after.meshHandle, broker, packet.documentID) }
        let made: Deformation
        do { made = try make() } catch where !deformations.isEmpty {
            // Kept surfaces hold memory. Without them there may be room for this one.
            deformations.removeAll()
            made = try make()
        }
        deformations[key] = made
        return made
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
            guard let id = packet.objectID(forPickID: pick) else { continue }
            let copy = packet.placement(forPickID: pick)
            guard let middle = now.subject(id, copy), let before = before.subject(id, copy),
                  let after = after.subject(id, copy) else { continue }
            let inverse = middle.world.inverse
            let deformation = try deformation(middle.mesh, before.mesh, after.mesh)
            pixel: for i in pixels {
                let p = positions[i]
                let point = SIMD3<Double>(Double(p.x),Double(p.y),Double(p.z))
                let local = inverse.transformPoint(point)
                var from = local
                var to = local
                if let deformation {
                    guard let hit = deformation.surface.nearest(to: local) else { continue }
                    from = .zero
                    to = .zero
                    for k in 0..<3 {
                        guard let id = deformation.corners[hit.cornerIDs[k]], let a = deformation.first[id], let b = deformation.last[id] else { continue pixel }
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
