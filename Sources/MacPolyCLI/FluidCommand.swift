import Darwin
import Foundation
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal

struct FluidOptions: Equatable, Sendable {
    static let help = """
    Usage: macpoly fluid <tank|plume|settings.json|file.mpvolume> --output <new directory>
           [--resolution 8...64] [--frame 0...10000] [--cache <directory>] [--json]
           [--noise 2...4|noise.json] [--noise-strength 0...2] [--noise-size 1...8]
           [--noise-renewal 0...10] [--noise-seed <uint64>]

    Bake a 24 fps simulation and export a linear preview, settings and sparse grids.
    Reuse a dedicated cache directory to resume or inspect an earlier frame.
    Gas noise uses all cached base frames and a separate noise cache, up to 96³.
    Pass a scale for a new recipe or the saved noise.json for repeatable settings.
    A .mpvolume input renders a preview directly without advancing the solver.
    """
    let input, output: String
    let frame: Int
    let resolution: Int?
    let cache: String?
    let noise: GasDetailSettings?
    let json: Bool

    init(_ args: [String]) throws {
        let invalid = CLIUsageError(command: .render, code: "cli.invalid_fluid",
            message: "Invalid fluid input or option.", suggestedAction: Self.help, jsonRequested: args.contains("--json"))
        guard let first = args.first, !first.isEmpty, !first.hasPrefix("-") else { throw invalid }
        var values = [String: String]()
        var rest = args.dropFirst().makeIterator()
        while let key = rest.next() {
            guard values[key] == nil else { throw invalid }
            if key == "--json" { values[key] = "true"; continue }
            guard ["--frame","--cache","--resolution","--output","--noise","--noise-strength",
                   "--noise-size","--noise-renewal","--noise-seed"].contains(key),
                  let value = rest.next(), !value.isEmpty, !value.hasPrefix("-") else { throw invalid }
            values[key] = value
        }
        guard let out = values["--output"], let end = Int(values["--frame"] ?? "60"),
              (0...10000).contains(end), let n = Int(values["--resolution"] ?? "16"),
              (8...64).contains(n) else { throw invalid }
        let ext = URL(fileURLWithPath: first).pathExtension.lowercased()
        guard ["tank","plume"].contains(first) || ["json","mpvolume"].contains(ext) else { throw invalid }
        if ext == "mpvolume", values.keys.contains(where: { !["--output","--json"].contains($0) }) {
            throw invalid
        }
        if let setting = values["--noise"] {
            guard first != "tank" else { throw invalid }
            if let factor = Int(setting) {
                guard (2...4).contains(factor),
                      let strength = Double(values["--noise-strength"] ?? "0.65"),
                      let size = Double(values["--noise-size"] ?? "2"),
                      let renewal = Double(values["--noise-renewal"] ?? "1.5"),
                      let seed = UInt64(values["--noise-seed"] ?? "1") else { throw invalid }
                noise = GasDetailSettings(factor: factor, strength: strength, wavelength: size, renewal: renewal, seed: seed)
            } else {
                let url = URL(fileURLWithPath: setting)
                guard !values.keys.contains(where: { $0.hasPrefix("--noise-") }),
                      let info = try? url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey]),
                      info.isRegularFile == true, let size = info.fileSize, size <= 4096,
                      let data = try? Data(contentsOf: url),
                      let recipe = try? JSONDecoder().decode(GasDetailSettings.self, from: data) else { throw invalid }
                noise = recipe
            }
        } else {
            guard !values.keys.contains(where: { $0.hasPrefix("--noise-") }) else { throw invalid }
            noise = nil
        }
        input = first
        output = out
        frame = end
        resolution = values["--resolution"] == nil ? nil : n
        cache = values["--cache"]
        json = values["--json"] != nil
    }
}

enum FluidCommand {
    private struct Report: Encodable {
        let frame, resolution: Int
        let cacheBytes, framesComputed, scratchForecastBytes: Int?
        let metrics: FluidMetrics?
        let noise: NoiseReport?
        let units = "m"
        let volume = "fluid.mpvolume"
        let preview = "preview.exr"
    }

    private struct NoiseReport: Encodable {
        let baseResolution, framesComputed, cacheBytes: Int
        let restoredFrame, invalidatedFrom: Int?
        let recipe = "noise.json"
    }

    static func run(_ options: FluidOptions) -> CLIExitCode {
        let token = RenderCancellationToken()
        let signals = RenderCommand.SignalController(token: token)
        defer { signals.stop() }
        let began = ProcessInfo.processInfo.systemUptime
        let fm = FileManager.default
        do {
            let target = URL(fileURLWithPath: options.output, isDirectory: true).standardizedFileURL
            guard !fm.fileExists(atPath: target.path) else { throw POSIXError(.EEXIST) }
            let stage = target.deletingLastPathComponent().appendingPathComponent(".fluid-" + UUID().uuidString)
            try fm.createDirectory(at: stage, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: stage) }
            let input = URL(fileURLWithPath: options.input)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let volume: SparseVolume
            var metrics: FluidMetrics?
            var statistics: SimulationBakeStatistics?
            var estimate: Int?
            var noiseReport: NoiseReport?
            if input.pathExtension.lowercased() == "mpvolume" {
                volume = try SparseVolume.read(from: input)
            } else {
                var settings: FluidSettings
                switch options.input {
                case "tank": settings = .tank()
                case "plume": settings = .plume()
                default:
                    let info = try input.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let length = info.fileSize, length <= 1<<20 else {
                        throw SimulationCacheError("Supply a fluid settings file up to 1 MiB.")
                    }
                    settings = try JSONDecoder().decode(FluidSettings.self, from: Data(contentsOf: input))
                }
                if let resolution = options.resolution { settings.resolution = resolution }
                let solver = try FluidSimulation(settings: settings)
                estimate = solver.estimatedWorkingBytes
                let cacheURL = options.cache.map { URL(fileURLWithPath: $0) } ?? stage.appendingPathComponent("cache")
                let cachePath = cacheURL.standardizedFileURL.path
                guard cachePath != target.path, !cachePath.hasPrefix(target.path + "/") else {
                    throw SimulationCacheError("Keep the reusable cache outside the new output directory.")
                }
                if let noise = options.noise { _ = try noise.resolution(for: settings) }
                let cache = try SimulationCache(directory: cacheURL)
                let baked = try cache.bake(solver, through: options.frame, cancelled: { token.isCancelled })
                if let noise = options.noise {
                    let detail = try GasDetailBake(base: cache, fluid: solver, settings: noise)
                    estimate = detail.estimatedWorkingBytes
                    let output = try detail.bake(through: options.frame, cancelled: { token.isCancelled })
                    volume = try output.state.volume()
                    let stats = output.statistics
                    noiseReport = NoiseReport(baseResolution: settings.resolution, framesComputed: stats.computedFrames,
                                              cacheBytes: stats.diskBytes, restoredFrame: stats.restoredFrame,
                                              invalidatedFrom: stats.invalidatedFrom)
                    try encoder.encode(noise).write(to: stage.appendingPathComponent("noise.json"))
                } else {
                    volume = try baked.state.volume()
                }
                metrics = baked.state.metrics
                statistics = baked.statistics
                try encoder.encode(settings).write(to: stage.appendingPathComponent("settings.json"))
            }
            let report = Report(frame: volume.frame, resolution: volume.resolution, cacheBytes: statistics?.diskBytes,
                                framesComputed: statistics?.computedFrames, scratchForecastBytes: estimate,
                                metrics: metrics, noise: noiseReport)
            try encoder.encode(report).write(to: stage.appendingPathComponent("metrics.json"))
            try volume.write(to: stage.appendingPathComponent(report.volume))
            let film = try volume.preview(width: 512, height: 512)
            try EXRFilmWriter.write(film, to: stage.appendingPathComponent(report.preview))
            if token.isCancelled { throw CancellationError() }
            guard renamex_np(stage.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let manifest = target.appendingPathComponent("metrics.json").path
            let result = RenderResultPayload(mode: "single", engine: "cpu", cameraID: nil, cameraName: nil,
                clipID: nil, clipName: nil, width: film.width, height: film.height, samples: 1,
                transparentBackground: true, framesRendered: 1, framesReused: 0, framesFailed: 0,
                manifestPath: manifest, elapsedSeconds: ProcessInfo.processInfo.systemUptime - began)
            let outputs = [CLIOutputRecord(path: manifest, kind: .renderManifest),
                           CLIOutputRecord(path: target.appendingPathComponent(report.preview).path, kind: .exr,
                                           frame: volume.frame)]
            CLIIO.emitEnvelope(.init(command: .render, status: .ok, exitCode: .ok, outputs: outputs,
                                     result: .render(result)), jsonMode: options.json) {
                "Exported frame \(volume.frame) at \(volume.resolution)³ to \(target.path)"
            }
            return .ok
        } catch {
            var code: CLIExitCode = error is POSIXError || error is CocoaError ? .ioOrPermission : .invalidInput
            if token.isCancelled || error is CancellationError { code = .interrupted }
            let diag = CLIDiagnostic(code: "cli.fluid", severity: .error, message: error.localizedDescription)
            CLIIO.emitEnvelope(.init(command: .render, status: code == .interrupted ? .cancelled : .error,
                                     exitCode: code, errors: [diag]), jsonMode: options.json)
            return code
        }
    }
}
