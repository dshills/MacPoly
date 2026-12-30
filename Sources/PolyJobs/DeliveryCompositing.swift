import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal

/// Resolve graph references once. In particular the offset of a file sequence
/// or source shot always means frames in the delivery time base.
struct DeliveryCompositing {
    let graphs: [String: CompositeGraph]
    let schedule: DeliverySchedule
    let simulations: [String: SimulationDelivery]
    let dependencies: [String: String]
    let files: DeliveryFiles
    private let processor: CompositeProcessor
    private let tracer: MetalPathTracer?

    private let filmColor: FilmColorConfiguration?

    init(files: DeliveryFiles, filmColor: FilmColorConfiguration? = nil, planningOnly: Bool = false) throws {
        self.filmColor = filmColor
        self.files = files
        let plan = files.plan
        var graphs = [String: CompositeGraph]()
        var bindingsByShot = [String: SimulationDelivery]()
        var hashes = [String: String]()
        var links = [String: [DeliverySchedule.Link]]()
        var requests = 0
        func include(_ path: String) throws -> URL {
            let url = try files.input(path)
            if hashes[path] == nil { hashes[path] = try DeliveryFiles.digest(url) }
            return url
        }
        for shot in plan.shots {
            if shot.useFilmColor == true && filmColor == nil {
                throw DeliveryError("The source package needs an embedded film display transform for \(shot.name).")
            }
            if let path = shot.simulation {
                let source = try DeliveryFiles.decode(SimulationDelivery.self, at: include(path), limit: 4 << 20)
                try source.register(shot: shot, rate: plan.rate, include: include)
                bindingsByShot[shot.name] = source
            }
            if let audio = shot.audio { _ = try include(audio) }
            guard let path = shot.graph else { continue }
            let url = try include(path)
            let graph = try DeliveryFiles.decode(CompositeGraph.self, at: url, limit: 4 << 20)
            try graph.validate()
            let bindings = shot.inputs ?? [:]
            let external = shot.files ?? [:]
            guard Set(bindings.keys).isDisjoint(with: external.keys),
                  Set(bindings.keys).union(external.keys) == Set(graph.inputs.map(\.source)),
                  graph.canvas.width == plan.width, graph.canvas.height == plan.height,
                  let output = graph.outputs.first(where: { $0.name == shot.output }),
                  output.format == .viewer || output.format.rawValue == (shot.image ?? .png).rawValue else {
                throw DeliveryError("Check bindings, size and output format for graph '\(shot.name)'.")
            }
            graphs[shot.name] = graph
            var seen = Set<CompositeInput>()
            for item in graph.inputs {
                guard item.frameOffset.magnitude <= 100_000 else {
                    throw DeliveryError("Invalid temporal offset at \(shot.name).")
                }
                if !seen.insert(.init(item.source, frameOffset: item.frameOffset)).inserted { continue }
                requests += shot.end - shot.start + 1
                guard requests <= 1_000_000 else { throw DeliveryError("Too many delivery input dependencies.") }
                if let source = bindings[item.source] {
                    links[shot.name, default: []].append(.init(source: source, offset: item.frameOffset))
                } else if let template = external[item.source] {
                    for frame in shot.start...shot.end {
                        _ = try include(Self.filename(template, frame + item.frameOffset))
                    }
                }
            }
        }
        simulations = bindingsByShot
        dependencies = hashes
        self.graphs = graphs
        schedule = try .init(plan: plan, links: links)
        // Reuse compiled kernels, tile cache and resident geometry across the whole job.
        processor = try CompositeProcessor(kernel: planningOnly || graphs.isEmpty ? nil : MetalCompositeKernel())
        tracer = try !planningOnly && plan.shots.contains { $0.image == .exr && $0.graph == nil } ? MetalPathTracer() : nil
    }

    private static func filename(_ template: String, _ frame: Int) -> String {
        template.replacingOccurrences(of: "{frame}", with: String(format: "%04d", frame))
    }

    func composite(shot: DeliveryShot, frame: Int, target: URL, cancellation: RenderCancellationToken,
                   sourceURL: (DeliveryTaskID) -> URL) throws {
        guard let graph = graphs[shot.name], let name = shot.output else {
            throw DeliveryError("Missing graph output for \(shot.name).")
        }
        var inputs = [CompositeInput: LinearFilm]()
        for reference in graph.inputs {
            guard !cancellation.isCancelled else { throw RenderJobError.cancelled }
            let key = CompositeInput(reference.source, frameOffset: reference.frameOffset)
            if inputs[key] != nil { continue }
            let at = frame + reference.frameOffset
            let url: URL
            if let source = shot.inputs?[reference.source] {
                url = sourceURL(.init(shot: source, frame: at))
            } else if let external = shot.files?[reference.source] {
                let path = Self.filename(external, at)
                url = try files.input(path)
                guard try DeliveryFiles.digest(url) == dependencies[path] else {
                    throw DeliveryError("External file changed during delivery: \(path).")
                }
            } else { throw DeliveryError("Unbound source \(reference.source).") }
            if url.pathExtension.lowercased() == "mpdraw" {
                let drawing = try DrawingProject.load(url)
                let frame = files.plan.rate.convert(Int64(at), to: drawing.rate)
                inputs[key] = try DrawingRenderer.render(drawing, frame: Int(frame))
            } else {
                inputs[key] = try CompositeIO.read(from: url)
            }
        }
        let outputs = try processor.render(graph: graph, frame: frame, inputs: inputs,
                                                       cancelled: { cancellation.isCancelled })
        guard let output = outputs[name] else { throw DeliveryError("Missing composite result '\(name)'.") }
        try CompositeIO.write(output, to: target, color: shot.useFilmColor == true ? filmColor : nil)
    }

    func overlay(_ drawing: DrawingProject, packet: RenderPacket, at frame: Int, image: URL,
                 tracking: TrackingProject?) throws {
        let camera = DrawingCamera(packet.activeCamera, width: drawing.width, height: drawing.height)
        let source = try CompositeIO.read(from: image)
        let key = files.plan.rate.convert(Int64(frame), to: drawing.rate)
        var matte: LinearFilm?
        if drawing.requiresMatte, let tracking {
            let sample = files.plan.rate.convert(Int64(frame), to: tracking.rate)
            matte = try TrackingFilm.matte(tracking, frame: Int(sample))
        }
        let film = try DrawingRenderer.render(drawing, frame: Int(key), plate: source, matte: matte,
            depth: drawing.hasWorldStrokes ? source : nil, project: camera.project)
        let next = image.deletingLastPathComponent().appendingPathComponent(".ink-\(UUID().uuidString).\(image.pathExtension)")
        defer { try? FileManager.default.removeItem(at: next) }
        try CompositeIO.write(film, to: next)
        try DeliveryFiles.publish(next, at: image)
    }

    func renderEXR(_ request: FrameFilmRequest, packet: RenderPacket, shot: DeliveryShot, at url: URL,
                   evaluator: SceneEvaluator, cancellation: RenderCancellationToken) throws {
        let plan = files.plan
        let passes = shot.passes == true
        var settings = plan.traceSettings()
        settings.enableAOVExport = passes
        let tiles = PathTraceTilePlan(width: plan.width, height: plan.height,
                                      transparentBackground: plan.transparent == true)
        let writer = try EXRFilmWriter(url: url, width: plan.width, height: plan.height,
                                       metadata: packet.filmColor?.metadata ?? [:])
        let mattes = passes ? FilmMatteManifest(packet: packet) : nil
        guard let tracer else { throw DeliveryError("No EXR renderer was prepared for this source.") }
        try tracer.renderTiles(request, settings: settings, plan: tiles, evaluator: evaluator,
            cancelled: { cancellation.isCancelled }, consume: { tile in
                try writer.append(x: tile.x, y: tile.y, tile: tile.film(mattes: mattes))
            })
        try writer.finish()
    }
}
