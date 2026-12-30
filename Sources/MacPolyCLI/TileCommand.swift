import Foundation
import Darwin
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal

struct TileOptions: Equatable, Sendable {
    static let help = """
    Usage: macpoly render-tiles <package.macpoly> --output <image.exr|image.png>
           [--engine metal|cpu] [--frame N] [--camera name|uuid] [--clip name|uuid]
           [--width W --height H] [--crop x,y,w,h] [--overscan pixels] [--tile-size N]
           [--spp N] [--sample-start N] [--clamp-indirect N] [--bounces N] [--passes] [--transparent]
           [--calibrated] [--panoramic] [--eye mono|left|right] [--interocular-distance M]
           [--convergence-distance M] [--links links.json] [--shutter 0...1] [--strata N]
           [--no-denoise] [--checkpoint-dir path] [--memory-mib N] [--overwrite] [--json]

    Render one frame to linear EXR or sRGB PNG. Crop coordinates refer to the original
    film, from top left. Overscan extends every edge without changing the camera.
    --clamp-indirect limits the mean absolute RGB of each indirect contribution
    in calibrated renders. Zero disables clamping and preserves unrestricted HDR.
    Give the same checkpoint directory on restart to reuse verified complete tiles.
    --passes includes transport passes in EXR. --sample-start selects the first
    absolute random sample. The glow of the scene is left out, since a tile does not
    see the whole picture. Use render --engine pathtracer for it. The memory limit applies to tile buffers, not the scene.
    """
    let package: String
    let output: String
    let engine: String
    let frame: Int
    let width, height: Int?
    let overscan, tileSize, sampleStart, samples, bounces, memory: Int
    let clip, camera, checkpoint: String?
    let crop: [Int]?
    let transparent, denoise, passes, overwrite, json: Bool
    let calibrated, panoramic: Bool
    let indirectClamp: Float
    let eye: StereoEye
    let interocularDistance, convergenceDistance, shutter: Double
    let strata: Int
    let links: String?

    init(_ args: [String]) throws {
        let flags: Set<String> = ["--calibrated", "--panoramic", "--transparent", "--no-denoise", "--passes", "--overwrite", "--json"]
        let valued: Set<String> = ["--output", "--engine", "--frame", "--width", "--height", "--overscan",
            "--tile-size", "--sample-start", "--spp", "--bounces", "--memory-mib", "--clip", "--camera",
            "--eye", "--interocular-distance", "--convergence-distance", "--links", "--shutter", "--strata",
            "--checkpoint-dir", "--crop", "--clamp-indirect"]
        let invalid = CLIUsageError(command: .render, code: "cli.invalid_tile_options",
            message: "Invalid or duplicate tile arguments.", suggestedAction: Self.help,
            jsonRequested: args.contains("--json"))
        var values = [String: String]()
        var source: String?
        var parser = args.makeIterator()
        while let token = parser.next() {
            guard values[token] == nil else { throw invalid }
            if flags.contains(token) { values[token] = "true" }
            else if valued.contains(token) {
                guard let next = parser.next(), !next.isEmpty, !next.hasPrefix("--") else { throw invalid }
                values[token] = next
            } else if source == nil, !token.hasPrefix("-") { source = token }
            else { throw invalid }
        }
        func integer(_ key: String, _ range: ClosedRange<Int>, _ fallback: Int) throws -> Int {
            guard let value = values[key] else { return fallback }
            guard let n = Int(value), range.contains(n) else { throw invalid }
            return n
        }
        guard let source, let destination = values["--output"],
              ["exr","png"].contains(URL(fileURLWithPath: destination).pathExtension.lowercased()),
              ["metal","cpu"].contains(values["--engine"] ?? "metal") else { throw invalid }
        func number(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) throws -> Double {
            guard let value = values[key] else { return fallback }
            guard let n = Double(value), range.contains(n) else { throw invalid }
            return n
        }
        guard let selected = StereoEye(rawValue: values["--eye"] ?? "mono") else { throw invalid }
        eye = selected
        calibrated = values["--calibrated"] != nil
        let limit = try number("--clamp-indirect", 0...Double(Float.greatestFiniteMagnitude / 3), 0)
        indirectClamp = Float(limit)
        guard limit == 0 || indirectClamp > 0 else { throw invalid }
        panoramic = values["--panoramic"] != nil
        interocularDistance = try number("--interocular-distance", 0...10, 0.064)
        convergenceDistance = try number("--convergence-distance", 0.001...1_000_000, 10)
        shutter = try number("--shutter", 0...1, 0)
        strata = try integer("--strata", 1...64, 8)
        links = values["--links"]
        package = source
        output = destination
        engine = values["--engine"] ?? "metal"
        frame = try integer("--frame", -1_000_000_000...1_000_000_000, 0)
        width = try values["--width"].map { _ in try integer("--width", 1...32768, 0) }
        height = try values["--height"].map { _ in try integer("--height", 1...32768, 0) }
        overscan = try integer("--overscan", 0...4096, 0)
        tileSize = try integer("--tile-size", 16...2048, 256)
        sampleStart = try integer("--sample-start", 0...16_777_215, 0)
        samples = try integer("--spp", 1...4096, 32)
        bounces = try integer("--bounces", 1...16, 6)
        memory = try integer("--memory-mib", 1...16384, 256) * 1_048_576
        camera = values["--camera"]
        clip = values["--clip"]
        checkpoint = values["--checkpoint-dir"]
        if let value = values["--crop"] {
            let parts = value.split(separator: ",", omittingEmptySubsequences: false)
            let nums = parts.compactMap { Int($0) }
            guard parts.count == 4, nums.count == 4, nums[2] > 0, nums[3] > 0 else { throw invalid }
            crop = nums
        } else { crop = nil }
        transparent = values["--transparent"] != nil
        denoise = values["--no-denoise"] == nil
        passes = values["--passes"] != nil
        overwrite = values["--overwrite"] != nil
        json = values["--json"] != nil
        guard !passes || destination.lowercased().hasSuffix(".exr") else { throw invalid }
    }
}

struct TileResult: Sendable, Equatable, Encodable {
    let width, height: Int
    let engine: String
    let sampleStart, samplesPerPixel: Int
    let indirectClamp: Float?
    let metrics: PathTraceTileMetrics
    let encodingMilliseconds: Double
}

enum TileCommand {
    static func run(_ options: TileOptions) -> CLIExitCode {
        let token = RenderCancellationToken()
        let signals = RenderCommand.SignalController(token: token)
        defer { signals.stop() }
        var hash: String?
        var failure: CLIExitCode = .invalidInput
        do {
            let (loaded, digest) = try PackageLoader.load(packagePath: options.package, command: .render)
            hash = digest
            let doc = loaded.snapshot
            if doc.compositeGraph?.isActive == true {
                CLIIO.writeStderr("Tiles are raw renders. The project's compositing graph is not applied. Use 'macpoly render' for composited pictures.\n")
            }
            let clip = try options.clip.map {
                try EntityResolver.resolveClip(query: $0, in: doc, command: .render, documentHash: digest).id
            } ?? doc.renderSettings.activeClipID
            let camera = try options.camera.map {
                try EntityResolver.resolveCamera(query: $0, in: doc, command: .render, documentHash: digest).id
            } ?? doc.shotCamera(clipID: clip, frame: options.frame)
            let links = try options.links.map { path -> [LightLink] in
                let source = URL(fileURLWithPath: path)
                let info = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard info.isRegularFile == true, let bytes = info.fileSize, bytes <= 8_388_608 else {
                    throw PolyCoreError.invalidOperation("Use a light link JSON file up to 8 MiB.")
                }
                return try JSONDecoder().decode([LightLink].self, from: Data(contentsOf: source))
            } ?? []
            let transport = TransportOptions(panoramic: options.panoramic, eye: options.eye,
                interocularDistance: options.interocularDistance, convergenceDistance: options.convergenceDistance,
                links: links)
            let settings = PathTracerSettings(samplesPerPixel: options.samples, maxBounces: options.bounces,
                enableDenoiser: options.denoise, enableAOVExport: options.passes, motionBlurShutter: options.shutter)
            // Keep the public document hash stable, but key persisted tiles on
            // the same appearance and constraint inputs as sequence renders.
            let tileSource = options.checkpoint == nil ? digest : doc.comparisonHash()
            let plan = PathTraceTilePlan(width: options.width ?? doc.renderSettings.width,
                height: options.height ?? doc.renderSettings.height, tileSize: options.tileSize,
                overscan: options.overscan, cropX: options.crop?[0], cropY: options.crop?[1],
                cropWidth: options.crop?[2], cropHeight: options.crop?[3], sampleStart: options.sampleStart,
                transparentBackground: options.transparent || doc.renderSettings.transparentBackground,
                calibrated: options.calibrated, memoryLimitBytes: options.memory, sourceIdentity: tileSource, transport: transport,
                indirectClamp: options.indirectClamp)
            try plan.validate(settings: settings)
            let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip, frame: options.frame, quality: .full,
                cameraObjectID: camera, aspectRatio: Double(plan.width) / Double(plan.height))
            try transport.validate(packet: packet)
            guard !packet.hasBlockingErrors else {
                throw PolyCoreError.invalidOperation(packet.diagnostics.map(\.message).joined(separator: " "))
            }
            failure = .ioOrPermission
            let destination = URL(fileURLWithPath: options.output).standardizedFileURL
            let root = URL(fileURLWithPath: options.package).resolvingSymlinksInPath().standardizedFileURL.path + "/"
            let checkpoint = options.checkpoint.map { URL(fileURLWithPath: $0).standardizedFileURL }
            for path in [destination, checkpoint].compactMap({ $0 }) {
                guard !(path.resolvingSymlinksInPath().path + "/").hasPrefix(root) else {
                    throw PolyCoreError.invalidOperation("Keep tile output and checkpoints outside the source package.")
                }
            }
            let folder = destination.deletingLastPathComponent()
            guard options.overwrite || !FileManager.default.fileExists(atPath: destination.path) else {
                throw PolyCoreError.invalidOperation("Output exists. Choose a different name or specify --overwrite.")
            }
            // An interrupted render must not leave partial frames in the artist's
            // output folder. Request a private temporary directory on that volume
            // so publication remains a single, exclusive rename. Volumes without
            // replacement directories retain the sibling staging path.
            let parent = folder.resolvingSymlinksInPath()
            guard Darwin.access(parent.path, W_OK | X_OK) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EACCES)
            }
            guard try parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw POSIXError(.ENOTDIR)
            }
            let scratch = try? FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                       appropriateFor: parent, create: true)
            let stage = (scratch ?? folder).appendingPathComponent(".tile-" + UUID().uuidString + ".tmp")
            defer {
                // Remove only our stage and the directory if empty. Other jobs
                // may be running in parallel or resuming the same checkpoints.
                _ = Darwin.unlink(stage.path)
                if let scratch { _ = Darwin.rmdir(scratch.path) }
            }
            let exr = destination.pathExtension.lowercased() == "exr"
            let metricsSource = packet.filmColor?.metadata ?? [:]
            let writer = exr ? try EXRFilmWriter(url: stage, width: plan.cropWidth,
                height: plan.cropHeight, metadata: metricsSource) : nil
            let png = !exr ? try TilePNG(url: stage, width: plan.cropWidth, height: plan.cropHeight) : nil
            let mattes = options.passes ? FilmMatteManifest(packet: packet) : nil
            let cancelled: @Sendable () -> Bool = { token.isCancelled }
            func consume(_ tile: PathTraceTile) throws {
                if let writer { try writer.append(x: tile.x, y: tile.y, tile: tile.film(mattes: mattes)) }
                if let png { try png.append(tile, rgba: tile.displayRGBA8(using: packet.filmColor)) }
            }
            func progress(_ m: PathTraceTileMetrics) {
                if m.completedTiles == 1 || m.completedTiles.isMultiple(of: max(1, m.totalTiles / 10)) {
                    CLIIO.writeStderr("Tiles \(m.completedTiles)/\(m.totalTiles), resumed \(m.resumedTiles)\n")
                }
            }
            failure = .deviceOrRenderFailure
            let metrics: PathTraceTileMetrics
            if options.shutter > 0, options.engine == "cpu" {
                let cpu = CPUPathTracer()
                metrics = try TemporalTransport.render(snapshot: doc, clipID: clip, frame: options.frame,
                    cameraObjectID: camera, settings: settings, plan: plan, backend: "cpu", strata: options.strata,
                    checkpointDirectory: checkpoint, isCancelled: cancelled, progress: progress, consume: consume) {
                        packet, batch, crop, deliver in
                    _ = try cpu.renderTiles(packet: packet, settings: batch, plan: crop,
                                            isCancelled: cancelled, consume: deliver)
                }
            } else if options.shutter > 0 {
                metrics = try MetalPathTracer().renderTemporalTiles(snapshot: doc, clipID: clip, frame: options.frame,
                    cameraObjectID: camera, settings: settings, plan: plan, strata: options.strata, checkpointDirectory: checkpoint,
                    isCancelled: cancelled, progress: progress, consume: consume)
            } else if options.engine == "cpu" {
                metrics = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan,
                    checkpointDirectory: checkpoint, isCancelled: cancelled, progress: progress, consume: consume)
            } else if let png {
                metrics = try MetalPathTracer().renderPNGTiles(packet: packet, settings: settings, plan: plan, to: png,
                    checkpointDirectory: checkpoint, isCancelled: cancelled, progress: progress)
            } else {
                metrics = try MetalPathTracer().renderTiles(packet: packet, settings: settings, plan: plan,
                    checkpointDirectory: checkpoint, isCancelled: cancelled, progress: progress, consume: consume)
            }
            if token.isCancelled { throw CancellationError() }
            failure = .ioOrPermission
            let start = ProcessInfo.processInfo.systemUptime
            try writer?.finish()
            try png?.finish()
            if token.isCancelled { throw CancellationError() }
            let flags = options.overwrite ? 0 : UInt32(RENAME_EXCL)
            guard renamex_np(stage.path, destination.path, flags) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let result = TileResult(width: plan.cropWidth, height: plan.cropHeight, engine: options.engine,
                sampleStart: plan.sampleStart, samplesPerPixel: settings.samplesPerPixel, indirectClamp: plan.indirectClamp, metrics: metrics,
                encodingMilliseconds: metrics.outputMilliseconds + (ProcessInfo.processInfo.systemUptime - start) * 1000)
            let size = try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize
            let output = CLIOutputRecord(path: destination.path, kind: exr ? .exr : .png, bytes: size, frame: options.frame)
            let notice = CPUPathTracer.skinNotice(in: doc, usedHardwareRayTracing: options.engine == "metal")
            CLIIO.emitEnvelope(.init(command: .render, status: .ok, exitCode: .ok, documentHash: digest,
                outputs: [output], warnings: CLIDiagnostic.skinWarnings(notice), result: .tiles(result)), jsonMode: options.json) {
                "Rendered \(result.width)×\(result.height) with \(metrics.totalTiles) tiles to \(destination.path)"
            }
            return .ok
        } catch let error as CLIFailure {
            CLIIO.emitEnvelope(error.envelope, jsonMode: options.json)
            return error.exitCode
        } catch {
            if error is CancellationError { failure = .interrupted }
            if error is POSIXError || error is CocoaError { failure = .ioOrPermission }
            let diagnostic = CLIDiagnostic(code: "cli.tiles", severity: .error, message: error.localizedDescription)
            CLIIO.emitEnvelope(.init(command: .render, status: failure == .interrupted ? .cancelled : .error,
                exitCode: failure, documentHash: hash, errors: [diagnostic]), jsonMode: options.json)
            return failure
        }
    }
}
