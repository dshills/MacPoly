import Foundation
import PolyCore
import PolyJobs
import PolyMetal

/// Shot lists, as in the Render panel under "Make a Shot List" and "Render a List".
extension MCPToolRegistry {
    static let deliverySchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "deliver_shots", description: "Collect shots in a list and render them all. create saves the list with a copy of the project in a new folder and returns its job file. run renders a job file; resume continues an interrupted one. Pictures and movies go through the project's compositing graph when it is used in renders.",
                inputSchema: S.object(properties: [
                    "action": S.string("What to do", enumValues: ["create", "run"]),
                    "outputDirectory": S.string("For create: the folder in which the new folder is made."),
                    "path": S.string("For run: path to the job.json file."),
                    "resume": S.boolean("For run: continue earlier work. Default false."),
                    "shots": S.array(items: S.object(properties: [
                        "name": S.string("Unique name of the shot. Default Shot-1, Shot-2 and so on."),
                        "start": S.integer("First frame"), "end": S.integer("Last frame, included"),
                        "scene": S.string("Scene name or UUID. Default is the active one."),
                        "layer": S.string("View layer name or UUID."),
                        "clip": S.string("Animation name or UUID."),
                        "camera": S.string("Camera object name or UUID. Default follows the camera markers of the animation, then the active camera."),
                        "cuts": S.array(items: S.object(properties: ["frame": S.integer("Frame"), "camera": S.string("Camera object name or UUID")], required: ["frame", "camera"]), description: "Camera switches, in order."),
                        "image": S.string("png, or exr for compositing elsewhere. Default png.", enumValues: ["png", "exr"]),
                        "passes": S.boolean("Separate layers in EXR files."),
                        "movie": S.string("Also make a movie of the pictures.", enumValues: MovieOutputFormat.allCases.filter { $0 != .pngSequence }.map(\.rawValue)),
                        "drawing": S.boolean("Include the drawing of the project.")
                    ], required: ["start", "end"]), description: "For create."),
                    "version": S.string("Name of the output folder. Default Review-01."),
                    "filename": S.string("File names with {shot} and {frame}. Default {shot}-{frame}."),
                    "fps": S.integer("Frames per second, or its numerator. Default 24."),
                    "fpsDenominator": S.integer("Such as 1001. Default 1."),
                    "width": S.integer("Default is the render width of the project."),
                    "height": S.integer("Default is the render height of the project."),
                    "transparent": S.boolean("Transparent background. Default is the setting of the project."),
                    "compositing": S.boolean("false leaves the compositing graph out. true also applies it to EXR files."),
                    "engine": S.string("Render engine (default raster).", enumValues: ["raster", "pathtracer"]),
                    "samples": S.integer("Raster samples: 1 or 4.")
                ].merging(tracingProperties) { a, _ in a }, required: ["action"])),
            MCPToolSchema(name: "render_workers", description: "List paired render workers available to this client. Pairing and trust changes require MacPoly.",
                inputSchema: S.object(properties: [
                    "action": S.string("List paired workers.", enumValues: ["list"])
                ], required: ["action"])),
            MCPToolSchema(name: "render_dispatch", description: "Check an authorized shot list for distributed rendering. Review the result before submitting with the same job and workers. Use a clean script session with folder access.",
                inputSchema: S.object(properties: [
                    "action": S.string("Check the job or submit a reviewed job.", enumValues: ["check", "submit"]),
                    "path": S.string("Path to the authorized job.json from deliver_shots."),
                    "mode": S.string("Single requires one worker. Pool assigns whole shots in worker order.", enumValues: ["single", "pool"]),
                    "backend": S.string("Match the selected devices. Mixed assigns separate shots to paired Metal and CUDA/OptiX workers in order.", enumValues: ["metal", "cudaOptix", "mixed"]),
                    "includeLocal": S.boolean("Local tracing is unavailable. Omit or use false."),
                    "workerIDs": S.array(items: S.string("Paired worker ID."), description: "Workers selected from render_workers."),
                    "reviewID": S.string("Required for submit. Use the review ID returned by check."),
                    "submissionID": S.string("Optional submission ID. Reuse it when retrying the same submission.")
                ], required: ["action", "path", "workerIDs", "mode", "backend"])),
            MCPToolSchema(name: "render_jobs", description: "List authorized distributed render jobs or inspect, pause, resume or cancel one. Scripts require a clean session and folder access for individual jobs.",
                inputSchema: S.object(properties: [
                    "action": S.string("Operation on the render queue.", enumValues: ["list", "status", "pause", "resume", "cancel"]),
                    "jobID": S.string("Required for all actions except list."),
                    "path": S.string("Path to the authorized job.json. Required for scripts except when listing jobs.")
                ], required: ["action"]))
        ]
    }()

    func handleDistributed(_ name: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        // Client grants come from the host. Settings cannot select a different client.
        let script = MCPScriptTools.isScriptHost(host)
        var given = args.filter { !$0.value.isNull }
        let action = try requireString("action", in: given)
        let actions = MCPToolGuide.byName[name]?.inputSchema["properties"]?["action"]?["enum"]?.arrayValue
        guard actions?.contains(.string(action)) == true else {
            throw MCPToolError(code: "INVALID_ACTION", message: "Choose a supported action for \(name).")
        }
        if given["path"] != nil || name == "render_dispatch" || (script && name == "render_jobs" && action != "list") {
            let path = try requireString("path", in: given)
            given["path"] = .string(resolvePathURL(path).standardizedFileURL.path)
        }
        do {
            try Task.checkCancellation()
            let reply = try await DistributedStudio.call(tool: name, arguments: JSONEncoder().encode(given),
                                                         client: script ? .script : .mcp)
            return .json(.object(try JSONDecoder().decode([String: JSONValue].self, from: reply)))
        } catch let error as DistributedError {
            let message = error.localizedDescription
            let prefix = message.prefix { $0 != ":" }
            let coded = prefix.count < message.count && prefix.wholeMatch(of: /[A-Z][A-Z0-9_]*/) != nil
            throw MCPToolError(code: coded ? String(prefix) : "DISTRIBUTED_RENDER_ERROR", message: message)
        }
    }

    private func deliveryError(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_DELIVERY", message: message) }

    func handleDelivery(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func place(_ name: String) throws -> URL { resolvePathURL(try requireString(name, in: args)).standardizedFileURL }
        do {
            switch try requireString("action", in: args) {
            case "create": return try await createDelivery(args, in: place("outputDirectory"))
            case "run": return try await runDelivery(place("path"), resume: args["resume"]?.boolValue ?? false)
            default: throw deliveryError("Actions are create and run.")
            }
        } catch let error as DeliveryError { throw deliveryError(error.localizedDescription) }
    }

    private func createDelivery(_ args: [String: JSONValue], in parent: URL) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot(), settings = snapshot.renderSettings
        guard let given = args["shots"]?.arrayValue, !given.isEmpty, given.count <= 1024 else { throw deliveryError("Provide 1 to 1024 shots.") }
        func whole(_ key: String, in item: [String: JSONValue], or standard: Int? = nil) throws -> Int {
            guard let raw = item[key] else { if let standard { return standard }; throw deliveryError("Each shot needs \(key).") }
            guard let value = raw.intValue.flatMap({ Int(exactly: $0) }) else { throw deliveryError("Provide a whole number for \(key).") }
            return value
        }
        func camera(_ text: String) throws -> ObjectID {
            let object = try resolveObject(text, in: snapshot)
            guard object.kind.cameraData != nil else { throw deliveryError("‘\(object.name)’ is not a camera.") }
            return object.id
        }
        var shots = [DeliveryShot]()
        for (i, raw) in given.enumerated() {
            guard let item = raw.objectValue else { throw deliveryError("Each shot is an object with start and end.") }
            let layout = snapshot.sceneLayout
            let scene = try item["scene"]?.stringValue.map { text in
                guard let found = layout?.scenes.first(where: { $0.id.uuidString == text || $0.name == text }) else { throw deliveryError("There is no scene ‘\(text)’.") }
                return found
            } ?? layout?.activeScene
            let layer = try item["layer"]?.stringValue.map { text in
                guard let found = scene?.layers.first(where: { $0.id.uuidString == text || $0.name == text }) else { throw deliveryError("That scene has no view layer ‘\(text)’.") }
                return found.id
            } ?? scene?.activeLayerID
            let cuts = try (item["cuts"]?.arrayValue ?? []).map { raw -> DeliveryCut in
                guard let cut = raw.objectValue, let name = cut["camera"]?.stringValue else { throw deliveryError("Each cut has a frame and a camera.") }
                return DeliveryCut(frame: try whole("frame", in: cut), camera: try camera(name))
            }
            let kind = item["image"]?.stringValue ?? "png"
            guard let image = DeliveryImage(rawValue: kind) else { throw deliveryError("image is png or exr.") }
            let movie = try item["movie"]?.stringValue.map { text in
                guard let found = MovieOutputFormat(rawValue: text) else { throw deliveryError("There is no movie format ‘\(text)’.") }
                return found
            }
            let hasDrawing = item["drawing"]?.boolValue == true
            guard !hasDrawing || snapshot.drawing != nil else { throw deliveryError("The project has no drawing to include.") }
            shots.append(DeliveryShot(name: item["name"]?.stringValue ?? "Shot-\(i + 1)", start: try whole("start", in: item), end: try whole("end", in: item), scene: scene?.id, layer: layer,
                                      clip: try item["clip"]?.stringValue.map { try resolveClip($0, in: snapshot).id } ?? settings.activeClipID,
                                      camera: try item["camera"]?.stringValue.map(camera), cuts: cuts.isEmpty ? nil : cuts, image: image,
                                      passes: item["passes"]?.boolValue ?? false, movie: movie, includeDrawing: hasDrawing))
        }
        let isTraced = try renderEngineKind(args) == .pathTracer
        guard let rate = try? RationalRate(try whole("fps", in: args, or: 24), try whole("fpsDenominator", in: args, or: 1)) else { throw deliveryError("Use 1 to 120 frames per second.") }
        try refuseMotionBlur(args, on: isTraced ? .pathTracer : .raster)
        let plan = DeliveryPlan(package: DeliveryPlan.savedPackage, generation: args["version"]?.stringValue ?? "Review-01", width: try whole("width", in: args, or: settings.width),
                                height: try whole("height", in: args, or: settings.height), shots: shots, rate: rate, transparent: args["transparent"]?.boolValue ?? settings.transparentBackground,
                                samples: try whole("samples", in: args, or: settings.samplesPerPixel), filename: args["filename"]?.stringValue ?? "{shot}-{frame}",
                                engine: isTraced ? .pathTracer : nil, tracing: isTraced ? try tracingSettings(args, in: settings) : nil, compositing: args["compositing"]?.boolValue)
        try plan.validate()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let file = try await Task.detached { try plan.save(snapshot, in: parent) }.value
        return .json(.object(["path": .string(file.path), "shots": .array(shots.map { .string($0.name) }), "frames": .int(Int64(shots.reduce(0) { $0 + $1.end - $1.start + 1 }))]))
    }

    private func runDelivery(_ file: URL, resume: Bool) async throws -> MCPToolCallResult {
        let plan = try DeliveryPlan.load(file), token = RenderCancellationToken()
        try plan.validate()
        let result = try await withTaskCancellationHandler {
            try await Task.detached { try DeliveryRunner.run(plan, root: file.deletingLastPathComponent(), resume: resume, backend: DeliveryRunner.backend(for: plan), cancellation: token) }.value
        } onCancel: { token.cancel() }
        return .json(.object(["generation": .string(result.generation), "frames": .int(Int64(result.frames)), "reused": .int(Int64(result.reused)), "movies": .int(Int64(result.movies))]))
    }
}
