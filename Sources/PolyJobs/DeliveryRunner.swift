import Foundation
import ImageIO
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

public struct DeliveryResult: Codable, Sendable, Equatable {
    public let generation: String
    public let sourceHash: String
    public let frames: Int
    public let reused: Int
    public let movies: Int
}

public enum DeliveryBoundary: String, CaseIterable, Sendable {
    case beforeManifest, afterManifest, beforeFrame, afterFrame, beforeReceipt, afterReceipt
    case beforeMovie, afterMovie, beforeSeal, afterSeal, beforePublish, afterPublish
}

private struct FrozenDelivery: Codable, Equatable {
    let plan: DeliveryPlan
    let renderer: String
    let source: String
    let packageInventory: String
    let dependencies: [String: String]
    let tasks: [DeliveryTaskID]
}

private struct DeliveryManifest: Codable {
    let source: FrozenDelivery
    let complete: Bool
    let outputs: [String: String]
}

private struct DeliveryReceipt: Codable {
    let identity: String
    let digest: String
}

/// A generation is a single directory transaction. Receipts are committed after
/// the image/movie. An interrupted output with no matching receipt is expendable.
/// No worker edits a published generation, even on a failed integrity check.
public enum DeliveryRunner {
    static func rendererIdentity(_ plan: DeliveryPlan, backend: any FrameRenderBackend, glow: String,
                                 graph: CompositeGraph? = nil) -> String {
        let base = "\(backend.rendererBuild)/\(backend.engineName)/delivery-1" + glow
        // Source EXRs use the tracer even when the PNG backend is Quick.
        if plan.shots.contains(where: { $0.image == .exr && $0.graph == nil }) {
            return base + "/exr-" + PathTracedFrameRenderBackend.visibilityRevision(plan.traceSettings())
        }
        // Traced backends already version visibility in their build. Keep plain Quick resumable.
        guard backend.engineKind == .raster,
              let revision = CompositedFrameBackend.maskRevision(graph, width: plan.width, height: plan.height),
              plan.shots.contains(where: plan.usesProjectGraph) else { return base }
        return base + "/mask-" + revision
    }

    public static func run(_ plan: DeliveryPlan, root: URL, resume: Bool = false,
                           backend: any FrameRenderBackend, cancellation: RenderCancellationToken = .init(),
                           progress: (_ task: DeliveryTaskID, _ done: Int, _ total: Int, _ reused: Bool) -> Void = { _,_,_,_ in },
                           boundary: (DeliveryBoundary) throws -> Void = { _ in }) throws -> DeliveryResult {
        try plan.validate()
        let backend = backend as? CompositedFrameBackend ?? CompositedFrameBackend(wrapping: backend)
        guard plan.engine == nil || backend.engineKind == plan.engine else {
            throw DeliveryError("This plan asks for \(plan.engine == .pathTracer ? "Realistic" : "Quick") pictures, but another renderer was started.")
        }
        return try execute(plan, root: root, resume: resume, input: .local(backend),
                           cancellation: cancellation, progress: progress, boundary: boundary)
    }

    enum Input {
        case local(CompositedFrameBackend)
        case distributed(DistributedDelivery)
    }

    static func execute(_ plan: DeliveryPlan, root: URL, resume: Bool, input: Input,
                        cancellation: RenderCancellationToken, progress: (DeliveryTaskID, Int, Int, Bool) -> Void,
                        boundary: (DeliveryBoundary) throws -> Void) throws -> DeliveryResult {
        let files = DeliveryFiles(root: root, plan: plan)
        let fs = LocalFileSystem()
        let manager = FileManager.default
        func check() throws {
            if cancellation.isCancelled || Task.isCancelled { throw RenderJobError.cancelled }
        }
        func point(_ value: DeliveryBoundary) throws {
            try check()
            try boundary(value)
            try check()
        }
        try check()
        return try files.locked {
            let published = try DeliveryFiles.directory(files.final)
            let pending = try DeliveryFiles.directory(files.stage)
            guard (!published && !pending) || (resume && published != pending) else {
                throw RenderJobError.targetCollision(published ? files.final : files.stage)
            }
            let package = try files.input(plan.package)
            let inventory = package.appendingPathComponent("manifest.json")
            let packageHash = try DeliveryFiles.digest(inventory)
            let snapshot = try PackageReader().read(at: package).snapshot
            guard !snapshot.isReadOnly && snapshot.repairIssues.isEmpty else {
                throw DeliveryError("Repair missing or unsupported source data before delivery.")
            }
            let identity: String
            let delivery: DistributedDelivery?
            switch input {
            case .local(let backend):
                let look = snapshot.environment.postProcess
                let glow = backend.engineKind == .pathTracer && look.bloomEnabled && look.bloomIntensity > 0 ? "/glow-1" : ""
                identity = rendererIdentity(plan, backend: backend, glow: glow, graph: snapshot.compositeGraph)
                delivery = nil
            case .distributed(let remote):
                identity = remote.identity
                delivery = remote
            }
            let composite = try DeliveryCompositing(files: files, filmColor: snapshot.filmColor, planningOnly: delivery != nil)
            let exporter = delivery.map { _ in DistributedExport(snapshot: snapshot, preparation: composite) }
            let schedule = composite.schedule
            let shots = Dictionary(uniqueKeysWithValues: plan.shots.map { ($0.name, $0) })
            let documentHash = snapshot.semanticHash()
            let frozen = FrozenDelivery(plan: plan, renderer: identity,
                source: documentHash, packageInventory: packageHash, dependencies: composite.dependencies,
                tasks: schedule.tasks)
            let directory = published ? files.final : files.stage
            let metadata = directory.appendingPathComponent("delivery.json")
            let seed = try DeliveryFiles.identity([DeliveryFiles.encode(frozen).base64EncodedString()])
            func url(_ task: DeliveryTaskID) -> URL {
                let shot = shots[task.shot]!
                return directory.appendingPathComponent(plan.stem(shot, task.frame) + "." + (shot.image ?? .png).rawValue)
            }
            for shot in plan.shots where shot.graph == nil { _ = try selected(snapshot, shot, rate: plan.rate) }
            for shot in plan.shots where shot.includeDrawing == true {
                guard let drawing = snapshot.drawing, drawing.width == plan.width,
                      drawing.height == plan.height else {
                    throw DeliveryError("Create a document drawing matching the delivery dimensions.")
                }
                if drawing.requiresMatte && snapshot.tracking?.masks.isEmpty != false {
                    throw DeliveryError("Drawing layers require a tracked mask saved in the same document.")
                }
                if drawing.hasWorldStrokes && (shot.image != .exr || shot.passes != true) {
                    throw DeliveryError("World drawing needs the EXR depth pass. Select EXR and enable passes.")
                }
            }
            var old: DeliveryManifest?
            if published || pending {
                let previous = try DeliveryFiles.decode(DeliveryManifest.self, at: metadata, limit: 128 << 20)
                // Receipt keys include the renderer's exact bytes, even for canonically equivalent names.
                guard previous.source.renderer.utf8.elementsEqual(frozen.renderer.utf8),
                      previous.source == frozen, !published || previous.complete else {
                    throw DeliveryError("Stale delivery. Package, dependency, renderer or settings changed. The finished files are untouched. Choose a new generation.")
                }
                old = previous
            } else {
                try point(.beforeManifest)
                // Avoid leaving a recognized but empty partial directory if the
                // process dies between creating the directory and its manifest.
                let setup = files.root.appendingPathComponent(".initial-\(UUID().uuidString)", isDirectory: true)
                try manager.createDirectory(at: setup, withIntermediateDirectories: false)
                defer { try? manager.removeItem(at: setup) }
                try DeliveryFiles.write(DeliveryManifest(source: frozen, complete: false, outputs: [:]),
                                        at: setup.appendingPathComponent("delivery.json"))
                try DeliveryFiles.publish(setup, at: directory, exclusive: true)
                try point(.afterManifest)
            }
            var outputs = [String: String]()
            var reuse = 0
            var movies = 0
            func deliver(_ target: URL, inputs: [String], movie: Bool, produce: (URL) throws -> Void) throws -> Bool {
                try check()
                let name = target.lastPathComponent
                let receipt = target.appendingPathExtension("receipt")
                let key = try DeliveryFiles.identity([seed, name] + inputs)
                if let recorded = try? DeliveryFiles.decode(DeliveryReceipt.self, at: receipt),
                   recorded.identity == key, let hash = try? DeliveryFiles.digest(target), hash == recorded.digest {
                    outputs[name] = hash
                    return true
                }
                guard !published else { throw DeliveryError("Published delivery failed verification at \(name).") }
                let temporary = files.root.appendingPathComponent(".task-\(UUID().uuidString).\(target.pathExtension)")
                defer { try? manager.removeItem(at: temporary) }
                try produce(temporary)
                let digest = try DeliveryFiles.digest(temporary)
                try fs.fsync(at: temporary)
                try point(movie ? .beforeMovie : .beforeFrame)
                try DeliveryFiles.publish(temporary, at: target)
                try point(movie ? .afterMovie : .afterFrame)
                try point(.beforeReceipt)
                try DeliveryFiles.write(DeliveryReceipt(identity: key, digest: digest), at: receipt)
                try point(.afterReceipt)
                outputs[name] = digest
                return false
            }

            let evaluator = SceneEvaluator()
            for (index, task) in schedule.tasks.enumerated() {
                let shot = shots[task.shot]!
                try check()
                var upstream = (schedule.dependencies[task] ?? []).map { outputs[url($0).lastPathComponent]! }
                // Bind the local receipt to the exact task the coordinator requested. Reusing a
                // verified output requires no callback, worker connection or access to remote state.
                let prepared = try autoreleasepool { try shot.graph == nil ? exporter?.prepare(task) : nil }
                if let prepared {
                    upstream.append(DistributedPackage.digest(try DistributedPackage.manifest(prepared.package.scene)))
                }
                let skipped = try deliver(url(task), inputs: upstream, movie: false) { target in
                    try autoreleasepool {
                        if shot.graph != nil {
                            try composite.composite(shot: shot, frame: task.frame, target: target,
                                                    cancellation: cancellation, sourceURL: url)
                        } else if let delivery, let prepared {
                            try delivery.finish(prepared, shot: shot, target: target, cancellation: cancellation)
                        } else {
                            guard case .local(let backend) = input else {
                                throw DeliveryError("Missing distributed source for \(task).")
                            }
                            var source = try selected(snapshot, shot, rate: plan.rate)
                            if !plan.usesProjectGraph(shot) { source.compositeGraph?.isActive = nil }
                            if let simulation = composite.simulations[shot.name] {
                                source = try simulation.apply(frame: task.frame, to: source, files: files,
                                                              dependencies: composite.dependencies)
                            }
                            let packet = evaluator.evaluate(snapshot: source,
                                clipID: shot.clip ?? source.renderSettings.activeClipID,
                                tick: plan.rate.ticks(at: Int64(task.frame)), quality: .full,
                                cameraObjectID: shot.camera(at: task.frame),
                                aspectRatio: Double(plan.width) / Double(plan.height))
                            guard !packet.hasBlockingErrors else { throw RenderJobError.blockingEvaluationError(packet.diagnostics) }
                            var request = FrameFilmRequest(snapshot: source, clip: shot.clip ?? source.renderSettings.activeClipID,
                                tick: plan.rate.ticks(at: Int64(task.frame)),
                                camera: shot.camera(at: task.frame),
                                width: plan.width, height: plan.height, engine: .pathTracer, tracing: plan.traceSettings(),
                                isTransparent: plan.transparent == true)
                            request.rate = plan.rate
                            request.packet = packet
                            if shot.image == .exr, source.compositeGraph?.isActive == true {
                                try CompositeIO.write(backend.film(request, cancellationToken: cancellation), to: target)
                            } else if shot.image == .exr {
                                try composite.renderEXR(request, packet: packet, shot: shot, at: target, evaluator: evaluator, cancellation: cancellation)
                            } else {
                                let png = try backend.renderFrame(request: request, packet: packet, samplesPerPixel: plan.samples ?? 1,
                                    cancellationToken: cancellation)
                                guard let reader = CGImageSourceCreateWithData(png as CFData, nil),
                                      CGImageSourceGetType(reader) as String? == "public.png",
                                      let image = CGImageSourceCreateImageAtIndex(reader, 0, nil),
                                      image.width == plan.width && image.height == plan.height else {
                                    throw DeliveryError("Renderer emitted invalid PNG for \(task).")
                                }
                                try png.write(to: target, options: .withoutOverwriting)
                            }
                            if shot.includeDrawing == true, let drawing = snapshot.drawing {
                                try composite.overlay(drawing, packet: packet, at: task.frame, image: target,
                                                      tracking: snapshot.tracking)
                            }
                        }
                    }
                }
                if skipped { reuse += 1 }
                progress(task, index + 1, schedule.tasks.count, skipped)
            }
            for shot in plan.shots {
                guard let format = shot.movie else { continue }
                let frames = (shot.start...shot.end).map { url(.init(shot: shot.name, frame: $0)) }
                let target = directory.appendingPathComponent("\(shot.name).\(format.fileExtension)")
                _ = try deliver(target, inputs: frames.map { outputs[$0.lastPathComponent]! }, movie: true) { temp in
                    var request = MovieExportRequest(outputURL: temp, format: format, width: plan.width,
                                                     height: plan.height, fps: Int(plan.rate.value.rounded()))
                    request.frameRate = plan.rate
                    request.timecodeStart = shot.timecodeStart
                    request.audioURL = try shot.audio.map(files.input)
                    request.transfer = shot.transfer ?? .rec709
                    _ = try MovieEncoder.encodeFrames(frames, request: request, cancellation: cancellation)
                }
                movies += 1
            }
            let result = DeliveryResult(generation: files.final.path, sourceHash: documentHash,
                                        frames: schedule.tasks.count, reused: reuse, movies: movies)
            if published {
                guard old?.outputs == outputs else { throw DeliveryError("Published outputs disagree with the manifest.") }
                return result
            }
            try point(.beforeSeal)
            guard try DeliveryFiles.digest(inventory) == packageHash else {
                throw DeliveryError("Source package changed during delivery.")
            }
            for (path, digest) in frozen.dependencies {
                try check()
                guard try DeliveryFiles.digest(files.input(path)) == digest else {
                    throw DeliveryError("Dependency changed during delivery: \(path).")
                }
            }
            for (path, digest) in outputs {
                try check()
                guard try DeliveryFiles.digest(directory.appendingPathComponent(path)) == digest else {
                    throw DeliveryError("Output changed while rendering: \(path).")
                }
            }
            try DeliveryFiles.write(DeliveryManifest(source: frozen, complete: true, outputs: outputs), at: metadata)
            try point(.afterSeal)
            try point(.beforePublish)
            try DeliveryFiles.publish(directory, at: files.final, exclusive: true)
            try boundary(.afterPublish)
            return result
        }
    }

    /// The renderer that a plan asks for.
    public static func backend(for plan: DeliveryPlan) throws -> any FrameRenderBackend {
        plan.engine == .pathTracer ? try PathTracedFrameRenderBackend(settings: plan.traceSettings()) : try MetalFrameRenderBackend()
    }

    static func selected(_ snapshot: DocumentSnapshot, _ shot: DeliveryShot, rate: RationalRate) throws -> DocumentSnapshot {
        var source = snapshot
        if let scene = shot.scene { source.sceneLayout?.activeSceneID = scene }
        if let layer = shot.layer { source.sceneLayout?.updateScene { $0.activeLayerID = layer } }
        if shot.scene != nil || shot.layer != nil {
            guard source.sceneLayout?.activeScene?.activeLayer != nil else {
                throw DeliveryError("Unknown scene or view layer in \(shot.name).")
            }
        }
        if let clip = shot.clip ?? source.renderSettings.activeClipID, source.clips[clip] == nil {
            throw DeliveryError("Unknown animation in \(shot.name).")
        }
        let clip = shot.clip ?? source.renderSettings.activeClipID
        let first = shot.camera(at: shot.start) ?? source.shotCamera(clipID: clip, tick: rate.ticks(at: Int64(shot.start)))
        guard let first, source.objects[first]?.kind.cameraData != nil,
              (shot.cuts ?? []).allSatisfy({ source.objects[$0.camera]?.kind.cameraData != nil }) else {
            throw DeliveryError("Missing camera in \(shot.name).")
        }
        return source
    }
}
