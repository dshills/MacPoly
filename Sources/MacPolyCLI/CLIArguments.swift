import Foundation
import PolyCore
import PolyMetal
import PolyExchange
import PolyJobs

// MARK: - Parsed CLI Commands

internal enum ExportFormat: String, Sendable, Equatable {
    case glb
    case obj
    case usdz
    case usda
}

internal enum CLIRenderFormat: String, Sendable, Equatable {
    case png
    case mp4
    case hevc
    case prores
    case prores4444

    var isMovie: Bool {
        self != .png
    }

    init(_ format: MovieOutputFormat) {
        switch format {
        case .pngSequence: self = .png
        case .mp4H264: self = .mp4
        case .mp4HEVC: self = .hevc
        case .proRes422: self = .prores
        case .proRes4444: self = .prores4444
        }
    }

    var movieOutputFormat: MovieOutputFormat {
        switch self {
        case .png: return .pngSequence
        case .mp4: return .mp4H264
        case .hevc: return .mp4HEVC
        case .prores: return .proRes422
        case .prores4444: return .proRes4444
        }
    }
}

internal enum RenderFrameSelection: Sendable, Equatable {
    case single(frame: Int)
    case range(start: Int, end: Int)
}

internal struct ValidateOptions: Sendable, Equatable {
    let packagePath: String
    let json: Bool
}

internal struct InspectOptions: Sendable, Equatable {
    let clipQuery: String?
    let frame: Int?
    let packagePath: String
    let json: Bool
}

internal struct ExportOptions: Sendable, Equatable {
    let packagePath: String
    let format: ExportFormat
    let outputPath: String
    let cameraQuery: String?
    let objectQueries: [String]
    let currentPoseFrame: Int?
    let clipQuery: String?
    let allowedLosses: Set<ExchangeLossCode>
    let overwrite: Bool
    let json: Bool
    var useMotionPivots = false
}

internal struct RenderOptions: Sendable, Equatable {
    let packagePath: String
    let clipQuery: String?
    let frameSelection: RenderFrameSelection
    let outputPath: String
    let format: CLIRenderFormat
    let cameraQuery: String?
    let width: Int?
    let height: Int?
    let samples: Int?
    let transparent: Bool
    let viewLight: String?
    let resume: Bool
    let overwrite: Bool
    let prefix: String?
    let engine: RenderEngineKind
    let pathTracerSPP: Int?
    let pathTracerBounces: Int?
    let pathTracerDenoise: Bool?
    let pathTracerBounceLimit: Double?
    let pathTracerGlow: Bool?
    let pathTracerShutter: Double?
    /// Left, top, width and height of the part to render, from 0 to 1.
    var region: [Double]? = nil
    let pathTracerApertureFStop: Double?
    let pathTracerFocusDistance: Double?
    let aovDirectoryPath: String?
    let json: Bool
    /// Only tells how long a large picture takes.
    var estimateOnly = false
}

internal struct BenchmarkOptions: Sendable, Equatable {
    let outputPath: String?
    let seed: UInt32
    let quick: Bool
    let json: Bool
    var scenePath: String? = nil
    var waits: WaitBenchmark.Part? = nil
    var referencePath: String? = nil
}

internal struct MCPOptions: Sendable, Equatable {
    let filePath: String?
    let live: Bool
    let socketPath: String?
    var allTools = false
}

internal enum ParsedCLICommand: Sendable, Equatable {
    case version
    case help(topic: String?)
    case validate(ValidateOptions)
    case inspect(InspectOptions)
    case automate(AutomationOptions)
    case script(ScriptOptions)
    case exchange(ExchangeOptions)
    case export(ExportOptions)
    case render(RenderOptions)
    case deliver(DeliveryOptions)
    case renderTiles(TileOptions)
    case sequence(SequenceOptions)
    case benchmark(BenchmarkOptions)
    case fluid(FluidOptions)
    case physics(PhysicsOptions)
    case mcp(MCPOptions)
}

internal struct CLIUsageError: Error, Sendable {
    let command: CLICommandName?
    let code: String
    let message: String
    let suggestedAction: String
    let jsonRequested: Bool
}

// MARK: - Strict Zero-Dependency Argument Parser (AUTO-01)

internal enum CLIArgumentParser {
    static func parse(_ arguments: [String]) throws -> ParsedCLICommand {
        // arguments[0] is executable path
        let args = Array(arguments.dropFirst())
        let jsonRequested = args.contains("--json")

        guard let first = args.first else {
            throw CLIUsageError(
                command: nil,
                code: "cli.missing_command",
                message: "No command specified.",
                suggestedAction: "Run 'macpoly --help' to see available commands.",
                jsonRequested: jsonRequested
            )
        }

        switch first {
        case "--version", "-v", "version":
            return .version
        case "--help", "-h":
            return .help(topic: nil)
        case "help":
            let topic = args.count >= 2 ? args[1] : nil
            return .help(topic: topic)
        case "validate":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "validate") }
            return try .validate(parseValidate(Array(args.dropFirst())))
        case "inspect":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "inspect") }
            return try .inspect(parseInspect(Array(args.dropFirst())))
        case "script":
            // Help after "--" belongs to the script.
            if hasHelpFlag(Array(args.dropFirst().prefix { $0 != "--" })) { return .help(topic: "script") }
            return try .script(ScriptOptions(Array(args.dropFirst())))
        case "automate":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "automate") }
            return try .automate(AutomationOptions(Array(args.dropFirst())))
        case "exchange":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "exchange") }
            return try .exchange(ExchangeOptions(Array(args.dropFirst())))
        case "export":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "export") }
            return try .export(parseExport(Array(args.dropFirst())))
        case "deliver":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "deliver") }
            return try .deliver(DeliveryOptions(Array(args.dropFirst())))
        case "render-tiles":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "render-tiles") }
            return try .renderTiles(TileOptions(Array(args.dropFirst())))
        case "render":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "render") }
            return try .render(parseRender(Array(args.dropFirst())))
        case "sequence":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "sequence") }
            return try .sequence(SequenceOptions(Array(args.dropFirst())))
        case "benchmark":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "benchmark") }
            return try .benchmark(parseBenchmark(Array(args.dropFirst())))
        case "fluid":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "fluid") }
            return try .fluid(FluidOptions(Array(args.dropFirst())))
        case "physics":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "physics") }
            return try .physics(PhysicsOptions(Array(args.dropFirst())))
        case "mcp":
            if hasHelpFlag(Array(args.dropFirst())) { return .help(topic: "mcp") }
            return try .mcp(parseMCP(Array(args.dropFirst())))
        default:
            throw CLIUsageError(
                command: nil,
                code: "cli.unknown_command",
                message: "Unknown command or option '\(first)'.",
                suggestedAction: "Run 'macpoly --help' to see every command.",
                jsonRequested: jsonRequested
            )
        }
    }

    private static func hasHelpFlag(_ args: [String]) -> Bool {
        for arg in args {
            if arg == "--" { break }
            if arg == "--help" || arg == "-h" { return true }
        }
        return false
    }

    /// Splits `--flag=value` into `("--flag", "value")`, leaving other tokens intact.
    private static func splitFlagToken(_ token: String) -> (flag: String, inlineValue: String?) {
        guard token.hasPrefix("--"), let eqIdx = token.firstIndex(of: "=") else {
            return (token, nil)
        }
        let flag = String(token[..<eqIdx])
        let value = String(token[token.index(after: eqIdx)...])
        return (flag, value)
    }

    private static func nextValue(
        flag: String,
        inlineValue: String?,
        args: [String],
        index: inout Int,
        command: CLICommandName?,
        jsonRequested: Bool
    ) throws -> String {
        if let inlineValue {
            if inlineValue.isEmpty {
                throw CLIUsageError(
                    command: command,
                    code: "cli.missing_value",
                    message: "Option '\(flag)' requires a non-empty value.",
                    suggestedAction: "Provide a value after '\(flag)'.",
                    jsonRequested: jsonRequested
                )
            }
            return inlineValue
        }
        let nextIdx = index + 1
        guard nextIdx < args.count else {
            throw CLIUsageError(
                command: command,
                code: "cli.missing_value",
                message: "Option '\(flag)' requires a value.",
                suggestedAction: "Provide a value after '\(flag)'.",
                jsonRequested: jsonRequested
            )
        }
        index = nextIdx
        return args[nextIdx]
    }

    // MARK: - validate

    private static func parseValidate(_ args: [String]) throws -> ValidateOptions {
        let jsonHint = args.contains("--json")
        var json = false
        var positional: [String] = []
        var stopFlags = false
        var i = 0
        while i < args.count {
            let token = args[i]
            if !stopFlags && token == "--" {
                stopFlags = true
                i += 1
                continue
            }
            if !stopFlags && token.hasPrefix("-") {
                switch token {
                case "--json":
                    json = true
                default:
                    throw CLIUsageError(
                        command: .validate,
                        code: "cli.unknown_option",
                        message: "Unknown option '\(token)' for 'validate'.",
                        suggestedAction: "Usage: macpoly validate <package.macpoly> [--json]",
                        jsonRequested: jsonHint
                    )
                }
            } else {
                positional.append(token)
            }
            i += 1
        }
        guard positional.count == 1 else {
            throw CLIUsageError(
                command: .validate,
                code: positional.isEmpty ? "cli.missing_package" : "cli.unexpected_arguments",
                message: positional.isEmpty
                    ? "Missing required <package.macpoly> argument for 'validate'."
                    : "Unexpected extra positional arguments for 'validate'.",
                suggestedAction: "Usage: macpoly validate <package.macpoly> [--json]",
                jsonRequested: json || jsonHint
            )
        }
        return ValidateOptions(packagePath: positional[0], json: json)
    }

    // MARK: - inspect

    private static func parseInspect(_ args: [String]) throws -> InspectOptions {
        let jsonHint = args.contains("--json")
        var clip: String?
        var frame: Int?
        var json = false
        var positional: [String] = []
        var stopFlags = false
        var i = 0
        while i < args.count {
            let token = args[i]
            if !stopFlags && token == "--" {
                stopFlags = true
                i += 1
                continue
            }
            if !stopFlags && token.hasPrefix("-") {
                switch token {
                case "--frame", "--clip":
                    i += 1
                    let invalid = CLIUsageError(command: .inspect, code: "cli.invalid_pose",
                        message: "Missing, duplicate or invalid value for '\(token)'.",
                        suggestedAction: "Use --clip <name or UUID> --frame <index>.", jsonRequested: jsonHint)
                    guard i < args.count else { throw invalid }
                    if token == "--clip" {
                        guard clip == nil, !args[i].isEmpty else { throw invalid }
                        clip = args[i]
                    } else {
                        guard frame == nil, let index = Int(args[i]),
                              index.magnitude <= UInt(Int64.max / TimeClock.ticksPerSecond) else { throw invalid }
                        frame = index
                    }
                case "--json":
                    json = true
                default:
                    throw CLIUsageError(
                        command: .inspect,
                        code: "cli.unknown_option",
                        message: "Unknown option '\(token)' for 'inspect'.",
                        suggestedAction: "Usage: macpoly inspect <package.macpoly> [--clip <name|uuid>] [--frame <index>] [--json]",
                        jsonRequested: jsonHint
                    )
                }
            } else {
                positional.append(token)
            }
            i += 1
        }
        guard positional.count == 1 else {
            throw CLIUsageError(
                command: .inspect,
                code: positional.isEmpty ? "cli.missing_package" : "cli.unexpected_arguments",
                message: positional.isEmpty
                    ? "Missing required <package.macpoly> argument for 'inspect'."
                    : "Unexpected extra positional arguments for 'inspect'.",
                suggestedAction: "Usage: macpoly inspect <package.macpoly> [--clip <name|uuid>] [--frame <index>] [--json]",
                jsonRequested: json || jsonHint
            )
        }
        return InspectOptions(clipQuery: clip, frame: frame, packagePath: positional[0], json: json)
    }

    // MARK: - export

    private static func parseExport(_ args: [String]) throws -> ExportOptions {
        let jsonHint = args.contains("--json")
        var positional: [String] = []
        var format: ExportFormat?
        var outputPath: String?
        var cameraQuery: String?
        var objectQueries: [String] = []
        var currentPoseFrame: Int?
        var clipQuery: String?
        var allowedLosses = Set<ExchangeLossCode>()
        var overwrite = false
        var pivots = false
        var json = false
        var stopFlags = false

        var i = 0
        while i < args.count {
            let token = args[i]
            if !stopFlags && token == "--" {
                stopFlags = true
                i += 1
                continue
            }
            if !stopFlags && token.hasPrefix("-") {
                let (flag, inlineValue) = splitFlagToken(token)
                switch flag {
                case "--format":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .export, jsonRequested: jsonHint)
                    guard let parsed = ExportFormat(rawValue: val.lowercased()) else {
                        throw CLIUsageError(
                            command: .export,
                            code: "cli.invalid_format",
                            message: "Unsupported export format '\(val)'. Expected 'glb', 'obj', 'usdz', or 'usda'.",
                            suggestedAction: "Pass '--format glb', '--format obj', '--format usdz', or '--format usda'.",
                            jsonRequested: jsonHint
                        )
                    }
                    format = parsed

                case "--output", "-o":
                    outputPath = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .export, jsonRequested: jsonHint)

                case "--camera":
                    cameraQuery = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .export, jsonRequested: jsonHint)

                case "--object":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .export, jsonRequested: jsonHint)
                    objectQueries.append(val)

                case "--motion-pivots":
                    guard inlineValue == nil else {
                        throw CLIUsageError(command: .export, code: "cli.unexpected_value",
                            message: "'--motion-pivots' does not take a value.", suggestedAction: "Remove the assigned value.", jsonRequested: jsonHint)
                    }
                    pivots = true

                case "--current-pose":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .export, jsonRequested: jsonHint)
                    guard let frame = Int(val) else {
                        throw CLIUsageError(
                            command: .export,
                            code: "cli.invalid_frame",
                            message: "Invalid integer frame '\(val)' for '--current-pose'.",
                            suggestedAction: "Provide a non-negative integer frame index for '--current-pose'.",
                            jsonRequested: jsonHint
                        )
                    }
                    currentPoseFrame = frame

                case "--clip":
                    clipQuery = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .export, jsonRequested: jsonHint)

                case "--allow-loss":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .export, jsonRequested: jsonHint)
                    guard let lossCode = ExchangeLossCode(rawValue: val) else {
                        let validList = ExchangeLossCode.allCases.map(\.rawValue).joined(separator: ", ")
                        throw CLIUsageError(
                            command: .export,
                            code: "cli.invalid_loss_code",
                            message: "Unknown loss code '\(val)'. Valid loss codes are: \(validList).",
                            suggestedAction: "Pass one or more of: \(ExchangeLossCode.allCases.map { "--allow-loss \($0.rawValue)" }.joined(separator: " ")).",
                            jsonRequested: jsonHint
                        )
                    }
                    allowedLosses.insert(lossCode)

                case "--overwrite":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .export,
                            code: "cli.unexpected_value",
                            message: "Flag '--overwrite' does not take a value.",
                            suggestedAction: "Remove '=...' from '--overwrite'.",
                            jsonRequested: jsonHint
                        )
                    }
                    overwrite = true

                case "--json":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .export,
                            code: "cli.unexpected_value",
                            message: "Flag '--json' does not take a value.",
                            suggestedAction: "Remove '=...' from '--json'.",
                            jsonRequested: jsonHint
                        )
                    }
                    json = true

                default:
                    throw CLIUsageError(
                        command: .export,
                        code: "cli.unknown_option",
                        message: "Unknown option '\(flag)' for 'export'.",
                        suggestedAction: "Run 'macpoly export --help' for valid options.",
                        jsonRequested: jsonHint
                    )
                }
            } else {
                positional.append(token)
            }
            i += 1
        }

        guard positional.count == 1 else {
            throw CLIUsageError(
                command: .export,
                code: positional.isEmpty ? "cli.missing_package" : "cli.unexpected_arguments",
                message: positional.isEmpty
                    ? "Missing required <package.macpoly> argument for 'export'."
                    : "Unexpected extra positional arguments for 'export'.",
                suggestedAction: "Usage: macpoly export <package.macpoly> --format <glb|obj|usda|usdz> --output <path> [...]",
                jsonRequested: json || jsonHint
            )
        }
        guard let format else {
            throw CLIUsageError(
                command: .export,
                code: "cli.missing_format",
                message: "Missing required '--format <glb|obj>' option.",
                suggestedAction: "Specify '--format glb' or '--format obj'.",
                jsonRequested: json || jsonHint
            )
        }
        guard let outputPath, !outputPath.isEmpty else {
            throw CLIUsageError(
                command: .export,
                code: "cli.missing_output",
                message: "Missing required '--output <path>' option.",
                suggestedAction: "Specify '--output <path>' for the exported file.",
                jsonRequested: json || jsonHint
            )
        }

        if pivots && (format != .glb || currentPoseFrame != nil) {
            throw CLIUsageError(command: .export, code: "cli.invalid_motion_pivots",
                message: "Use '--motion-pivots' only with animated GLB export.", suggestedAction: "Remove the pivot flag or select GLB animation.", jsonRequested: jsonHint)
        }
        return ExportOptions(
            packagePath: positional[0],
            format: format,
            outputPath: outputPath,
            cameraQuery: cameraQuery,
            objectQueries: objectQueries,
            currentPoseFrame: currentPoseFrame,
            clipQuery: clipQuery,
            allowedLosses: allowedLosses,
            overwrite: overwrite,
            json: json,
            useMotionPivots: pivots
        )
    }

    // MARK: - render

    private static func parseRender(_ args: [String]) throws -> RenderOptions {
        let jsonHint = args.contains("--json")
        var positional: [String] = []
        var clipQuery: String?
        var singleFrame: Int?
        var frameRange: (start: Int, end: Int)?
        var outputPath: String?
        var askedFormat: CLIRenderFormat?
        var size: PictureSize?
        var estimateOnly = false
        var cameraQuery: String?
        var width: Int?
        var height: Int?
        var samples: Int?
        var transparent = false
        var viewLight: String?
        var resume = false
        var overwrite = false
        var prefix: String?
        var engine: RenderEngineKind = .raster
        var pathTracerSPP: Int?
        var pathTracerBounces: Int?
        var pathTracerDenoise: Bool?
        var pathTracerBounceLimit: Double?
        var pathTracerGlow: Bool?
        var pathTracerShutter: Double?
        var region: [Double]?
        var pathTracerApertureFStop: Double?
        var pathTracerFocusDistance: Double?
        var aovDirectoryPath: String?
        var json = false
        var stopFlags = false

        var i = 0
        while i < args.count {
            let token = args[i]
            if !stopFlags && token == "--" {
                stopFlags = true
                i += 1
                continue
            }
            if !stopFlags && token.hasPrefix("-") {
                let (flag, inlineValue) = splitFlagToken(token)
                switch flag {
                case "--clip":
                    clipQuery = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)

                case "--frame":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Int(val) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_frame",
                            message: "Invalid integer frame '\(val)' for '--frame'.",
                            suggestedAction: "Provide an integer frame number, e.g. '--frame 12'.",
                            jsonRequested: jsonHint
                        )
                    }
                    singleFrame = parsed

                case "--range":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    let parts = val.split(separator: ":", omittingEmptySubsequences: false)
                    guard parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_range_syntax",
                            message: "Invalid range syntax '\(val)'. Expected '<start>:<end>' with integer endpoints.",
                            suggestedAction: "Pass an inclusive integer range such as '--range 0:47'.",
                            jsonRequested: jsonHint
                        )
                    }
                    frameRange = (start, end)

                case "--output", "-o":
                    outputPath = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)

                case "--format":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = CLIRenderFormat(rawValue: val.lowercased()) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_format",
                            message: "Unsupported render format '\(val)'. Expected 'png', 'mp4', 'hevc', 'prores', or 'prores4444'.",
                            suggestedAction: "Pass '--format png', '--format mp4', '--format hevc', '--format prores', or '--format prores4444'.",
                            jsonRequested: jsonHint
                        )
                    }
                    askedFormat = parsed

                case "--camera":
                    cameraQuery = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)

                case "--width":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Int(val) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_width",
                            message: "Invalid integer width '\(val)'.",
                            suggestedAction: "Provide an integer width between 16 and 16384.",
                            jsonRequested: jsonHint
                        )
                    }
                    width = parsed

                case "--height":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Int(val) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_height",
                            message: "Invalid integer height '\(val)'.",
                            suggestedAction: "Provide an integer height between 16 and 16384.",
                            jsonRequested: jsonHint
                        )
                    }
                    height = parsed

                case "--size":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let named = PictureSize(name: val) else {
                        throw CLIUsageError(command: .render, code: "cli.invalid_size", message: "Unknown size '\(val)'.",
                                            suggestedAction: "Use HD, 4K, 8K or 16K.", jsonRequested: jsonHint)
                    }
                    size = named

                case "--estimate":
                    estimateOnly = true

                case "--samples":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Int(val), (parsed == 1 || parsed == 4) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_samples",
                            message: "Invalid '--samples' value '\(val)'. Expected 1 or 4.",
                            suggestedAction: "Specify '--samples 1' or '--samples 4'.",
                            jsonRequested: jsonHint
                        )
                    }
                    samples = parsed

                case "--transparent":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.unexpected_value",
                            message: "Flag '--transparent' does not take a value.",
                            suggestedAction: "Pass '--transparent' without a value.",
                            jsonRequested: jsonHint
                        )
                    }
                    transparent = true

                case "--resume":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.unexpected_value",
                            message: "Flag '--resume' does not take a value.",
                            suggestedAction: "Pass '--resume' without a value.",
                            jsonRequested: jsonHint
                        )
                    }
                    resume = true

                case "--overwrite":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.unexpected_value",
                            message: "Flag '--overwrite' does not take a value.",
                            suggestedAction: "Pass '--overwrite' without a value.",
                            jsonRequested: jsonHint
                        )
                    }
                    overwrite = true

                case "--prefix":
                    prefix = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)

                case "--view-light":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard ViewLight.names.contains(val) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_view_light",
                            message: "Unknown light '\(val)'.",
                            suggestedAction: "Use one of: \(ViewLight.names.joined(separator: ", ")).",
                            jsonRequested: jsonHint
                        )
                    }
                    viewLight = val

                case "--engine":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    switch val.lowercased() {
                    case "raster":
                        engine = .raster
                    case "pathtracer", "path_tracer", "path-tracer":
                        engine = .pathTracer
                    default:
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_engine",
                            message: "Unsupported render engine '\(val)'. Expected 'raster' or 'pathtracer'.",
                            suggestedAction: "Pass '--engine raster' or '--engine pathtracer'.",
                            jsonRequested: jsonHint
                        )
                    }

                case "--spp":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Int(val), (1...4096).contains(parsed) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_spp",
                            message: "Invalid '--spp' value '\(val)'. Expected integer in 1...4096.",
                            suggestedAction: "Specify '--spp' between 1 and 4096 (e.g. '--spp 32').",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerSPP = parsed

                case "--bounces":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Int(val), (1...16).contains(parsed) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_bounces",
                            message: "Invalid '--bounces' value '\(val)'. Expected integer in 1...16.",
                            suggestedAction: "Specify '--bounces' between 1 and 16 (e.g. '--bounces 6').",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerBounces = parsed

                case "--no-denoise":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.unexpected_value",
                            message: "Flag '--no-denoise' does not take a value.",
                            suggestedAction: "Pass '--no-denoise' without a value.",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerDenoise = false

                case "--no-glow":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.unexpected_value",
                            message: "Flag '--no-glow' does not take a value.",
                            suggestedAction: "Pass '--no-glow' without a value.",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerGlow = false

                case "--shutter":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Double(val), parsed == 0 || (0.1...1).contains(parsed) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_shutter",
                            message: "Invalid '--shutter' value '\(val)'. Expected 0 for no motion blur, or 0.1...1.",
                            suggestedAction: "Specify the part of a frame that the shutter stays open, such as '--shutter 0.5'.",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerShutter = parsed

                case "--region":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    let parts = val.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) ?? .nan }
                    do { _ = try FilmRegion.part(typed: parts, width: 100, height: 100) } catch {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_region",
                            message: "Invalid '--region' value '\(val)'. \(error.localizedDescription)",
                            suggestedAction: "Specify a part of the picture, such as '--region 0.25,0.25,0.5,0.5'.",
                            jsonRequested: jsonHint
                        )
                    }
                    region = parts

                case "--tame-dots":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Double(val), (0...PathTracerSettings.maxBounceLimit).contains(parsed) else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_tame_dots",
                            message: "Invalid '--tame-dots' value '\(val)'. Expected a number in 0...1000 (0 = no limit).",
                            suggestedAction: "Specify how many times white one bounce of light may add, such as '--tame-dots 2'.",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerBounceLimit = parsed

                case "--dof-fstop":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Double(val), parsed.isFinite, parsed >= 0.0 else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_dof_fstop",
                            message: "Invalid '--dof-fstop' value '\(val)'. Expected a non-negative number (0 = pinhole).",
                            suggestedAction: "Specify a non-negative f-stop such as '--dof-fstop 2.8' or '0'.",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerApertureFStop = parsed

                case "--focus-distance":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)
                    guard let parsed = Double(val), parsed.isFinite, parsed > 0.0 else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.invalid_focus_distance",
                            message: "Invalid '--focus-distance' value '\(val)'. Expected a positive distance in meters.",
                            suggestedAction: "Specify a positive focus distance in meters such as '--focus-distance 6.0'.",
                            jsonRequested: jsonHint
                        )
                    }
                    pathTracerFocusDistance = max(0.05, parsed)

                case "--aov-dir":
                    aovDirectoryPath = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: .render, jsonRequested: jsonHint)

                case "--json":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: .render,
                            code: "cli.unexpected_value",
                            message: "Flag '--json' does not take a value.",
                            suggestedAction: "Pass '--json' without a value.",
                            jsonRequested: jsonHint
                        )
                    }
                    json = true

                default:
                    throw CLIUsageError(
                        command: .render,
                        code: "cli.unknown_option",
                        message: "Unknown option '\(flag)' for 'render'.",
                        suggestedAction: "Run 'macpoly render --help' for valid options.",
                        jsonRequested: jsonHint
                    )
                }
            } else {
                positional.append(token)
            }
            i += 1
        }

        guard positional.count == 1 else {
            throw CLIUsageError(
                command: .render,
                code: positional.isEmpty ? "cli.missing_package" : "cli.unexpected_arguments",
                message: positional.isEmpty
                    ? "Missing required <package.macpoly> argument for 'render'."
                    : "Unexpected extra positional arguments for 'render'.",
                suggestedAction: "Usage: macpoly render <package.macpoly> (--frame <N> | --range <start:end>) --output <path> [...]",
                jsonRequested: json || jsonHint
            )
        }

        // AUTO-01: --resume and --overwrite are strictly mutually exclusive -> exit 2!
        if resume && overwrite {
            throw CLIUsageError(
                command: .render,
                code: "cli.mutually_exclusive_flags",
                message: "Options '--resume' and '--overwrite' are mutually exclusive.",
                suggestedAction: "Specify either '--resume' to continue a verified sequence or '--overwrite' to replace outputs, not both.",
                jsonRequested: json || jsonHint
            )
        }

        // Exactly one of --frame or --range must be supplied -> exit 2!
        let frameSelection: RenderFrameSelection
        switch (singleFrame, frameRange) {
        case (.some(let f), .none):
            frameSelection = .single(frame: f)
        case (.none, .some(let r)):
            frameSelection = .range(start: r.start, end: r.end)
        case (.some, .some):
            throw CLIUsageError(
                command: .render,
                code: "cli.mutually_exclusive_flags",
                message: "Options '--frame' and '--range' are mutually exclusive.",
                suggestedAction: "Specify either '--frame <N>' for a single image or '--range <start:end>' for a sequence.",
                jsonRequested: json || jsonHint
            )
        case (.none, .none):
            throw CLIUsageError(
                command: .render,
                code: "cli.missing_frame_or_range",
                message: "Missing required '--frame <N>' or '--range <start:end>' option.",
                suggestedAction: "Pass '--frame 0' for a single PNG or '--range 0:47' for a PNG sequence.",
                jsonRequested: json || jsonHint
            )
        }

        guard let outputPath, !outputPath.isEmpty else {
            throw CLIUsageError(
                command: .render,
                code: "cli.missing_output",
                message: "Missing required '--output <path>' option.",
                suggestedAction: "Specify '--output <path>' for the rendered PNG or sequence folder.",
                jsonRequested: json || jsonHint
            )
        }

        // Without --format, the name of the file says what it is.
        let format: CLIRenderFormat
        do {
            format = try MovieOutputFormat.chosen(askedFormat?.movieOutputFormat, for: outputPath).map(CLIRenderFormat.init) ?? .png
        } catch {
            throw CLIUsageError(command: .render, code: "cli.format_mismatch", message: error.message, suggestedAction: error.suggestion, jsonRequested: json || jsonHint)
        }
        if case .range = frameSelection, format == .png, (outputPath as NSString).pathExtension.lowercased() == "png" {
            throw CLIUsageError(command: .render, code: "cli.sequence_needs_folder", message: "'--range' makes one PNG for each frame, and they do not fit in one .png file.",
                                suggestedAction: "Give '--output' the name of a folder, or end it in .mp4 or .mov for a movie.", jsonRequested: json || jsonHint)
        }

        if (pathTracerShutter ?? 0) > 0, let reason = engine.motionBlurRefusal {
            throw CLIUsageError(
                command: .render,
                code: "cli.shutter_requires_pathtracer",
                message: reason,
                suggestedAction: "Pass '--engine pathtracer' with '--shutter', or remove '--shutter'.",
                jsonRequested: json || jsonHint
            )
        }

        let isSingle = if case .single = frameSelection { true } else { false }
        if let aovDirectoryPath {
            guard engine == .pathTracer, isSingle, format == .png, !estimateOnly, !aovDirectoryPath.isEmpty else {
                throw CLIUsageError(command: .render, code: "cli.invalid_aov",
                                    message: "'--aov-dir' requires a folder and a single path-traced PNG render.",
                                    suggestedAction: "Use '--engine pathtracer --frame N' without '--estimate', or remove '--aov-dir'.",
                                    jsonRequested: json || jsonHint)
            }
            do {
                try PathTracedFrameRenderBackend.validateLayerDestinations(
                    still: URL(fileURLWithPath: outputPath, isDirectory: false),
                    directory: URL(fileURLWithPath: aovDirectoryPath, isDirectory: true))
            } catch {
                throw CLIUsageError(command: .render, code: "cli.invalid_aov", message: error.localizedDescription,
                                    suggestedAction: "Choose a distinct '--output' and '--aov-dir'.", jsonRequested: json || jsonHint)
            }
        }
        if region != nil, !isSingle || format.isMovie {
            throw CLIUsageError(
                command: .render,
                code: "cli.region_requires_frame",
                message: "A render region works for single pictures only.",
                suggestedAction: "Use '--region' with '--frame', or remove '--region'.",
                jsonRequested: json || jsonHint
            )
        }

        if format.isMovie {
            if resume {
                throw CLIUsageError(
                    command: .render,
                    code: "cli.mutually_exclusive_flags",
                    message: "'--resume' does not work for a movie (\(format.movieOutputFormat.displayName)).",
                    suggestedAction: "Leave out '--resume', or give '--output' a folder name for a PNG sequence that can be resumed.",
                    jsonRequested: json || jsonHint
                )
            }
            if case .single = frameSelection {
                throw CLIUsageError(
                    command: .render,
                    code: "cli.movie_requires_range",
                    message: "A movie (\(format.movieOutputFormat.displayName)) requires '--range <start:end>'.",
                    suggestedAction: "Pass '--range <start:end>' for a movie, or end '--output' in .png for a single picture.",
                    jsonRequested: json || jsonHint
                )
            }
        }

        if let size {
            guard width == nil, height == nil else {
                throw CLIUsageError(command: .render, code: "cli.conflicting_size", message: "'--size' cannot be combined with '--width' or '--height'.",
                                    suggestedAction: "Give a size by name, or its width and height.", jsonRequested: jsonHint)
            }
            width = size.width
            height = size.height
        }
        if estimateOnly, engine != .pathTracer || format != .png {
            throw CLIUsageError(command: .render, code: "cli.invalid_estimate", message: "'--estimate' is for large realistic pictures.",
                                suggestedAction: "Add '--engine pathtracer --frame N' and a size of more than 4096 pixels, such as '--size 8K'.", jsonRequested: jsonHint)
        }

        return RenderOptions(
            packagePath: positional[0],
            clipQuery: clipQuery,
            frameSelection: frameSelection,
            outputPath: outputPath,
            format: format,
            cameraQuery: cameraQuery,
            width: width,
            height: height,
            samples: samples,
            transparent: transparent,
            viewLight: viewLight,
            resume: resume,
            overwrite: overwrite,
            prefix: prefix,
            engine: engine,
            pathTracerSPP: pathTracerSPP,
            pathTracerBounces: pathTracerBounces,
            pathTracerDenoise: pathTracerDenoise,
            pathTracerBounceLimit: pathTracerBounceLimit,
            pathTracerGlow: pathTracerGlow,
            pathTracerShutter: pathTracerShutter,
            region: region,
            pathTracerApertureFStop: pathTracerApertureFStop,
            pathTracerFocusDistance: pathTracerFocusDistance,
            aovDirectoryPath: aovDirectoryPath,
            json: json,
            estimateOnly: estimateOnly
        )
    }

    // MARK: - benchmark

    private static func parseBenchmark(_ args: [String]) throws -> BenchmarkOptions {
        let jsonHint = args.contains("--json")
        var outputPath: String?
        var scenePath: String?
        var waits: WaitBenchmark.Part?
        var referencePath: String?
        var seed: UInt32 = 421
        var quick = false
        var json = false
        var stopFlags = false

        var i = 0
        while i < args.count {
            let token = args[i]
            if !stopFlags && token == "--" {
                stopFlags = true
                i += 1
                continue
            }
            if !stopFlags && token.hasPrefix("-") {
                let (flag, inlineValue) = splitFlagToken(token)
                switch flag {
                case "--output", "-o":
                    outputPath = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: nil, jsonRequested: jsonHint)
                case "--scene":
                    scenePath = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: nil, jsonRequested: jsonHint)
                case "--references":
                    referencePath = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: nil, jsonRequested: jsonHint)
                case "--waits":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: nil, jsonRequested: jsonHint)
                    guard let part = WaitBenchmark.Part(rawValue: val) else {
                        throw CLIUsageError(
                            command: nil,
                            code: "cli.invalid_part",
                            message: "Unknown part '\(val)' for '--waits'.",
                            suggestedAction: "Use live, traced, reference or final.",
                            jsonRequested: jsonHint
                        )
                    }
                    waits = part
                case "--seed":
                    let val = try nextValue(flag: flag, inlineValue: inlineValue, args: args, index: &i, command: nil, jsonRequested: jsonHint)
                    guard let parsed = UInt32(val) else {
                        throw CLIUsageError(
                            command: nil,
                            code: "cli.invalid_seed",
                            message: "Invalid unsigned 32-bit integer '\(val)' for '--seed'.",
                            suggestedAction: "Pass a valid seed such as '--seed 421'.",
                            jsonRequested: jsonHint
                        )
                    }
                    seed = parsed
                case "--quick":
                    quick = true
                case "--json":
                    json = true
                default:
                    throw CLIUsageError(
                        command: nil,
                        code: "cli.unknown_option",
                        message: "Unknown option '\(flag)' for 'benchmark'.",
                        suggestedAction: "Usage: macpoly benchmark [--scene <package.macpoly>] [--output <jsonPath>] [--seed <N>] [--quick] [--json]",
                        jsonRequested: jsonHint
                    )
                }
            } else {
                throw CLIUsageError(
                    command: nil,
                    code: "cli.unexpected_arguments",
                    message: "Unexpected positional argument '\(token)' for 'benchmark'.",
                    suggestedAction: "Usage: macpoly benchmark [--scene <package.macpoly>] [--output <jsonPath>] [--seed <N>] [--quick] [--json]",
                    jsonRequested: jsonHint
                )
            }
            i += 1
        }

        if waits != nil, scenePath == nil {
            throw CLIUsageError(
                command: nil,
                code: "cli.missing_scene",
                message: "'--waits' needs a scene.",
                suggestedAction: "Add --scene <package.macpoly>.",
                jsonRequested: jsonHint
            )
        }
        return BenchmarkOptions(outputPath: outputPath, seed: seed, quick: quick, json: json, scenePath: scenePath,
                                waits: waits, referencePath: referencePath)
    }

    // MARK: - mcp

    private static func parseMCP(_ args: [String]) throws -> MCPOptions {
        let jsonHint = args.contains("--json")
        var filePath: String?
        var live = false
        var socketPath: String?
        var allTools = false
        var stopFlags = false

        var i = 0
        while i < args.count {
            let token = args[i]
            if !stopFlags && token == "--" {
                stopFlags = true
                i += 1
                continue
            }
            if !stopFlags && token.hasPrefix("-") {
                let (flag, inlineValue) = splitFlagToken(token)
                switch flag {
                case "--file":
                    filePath = try nextValue(
                        flag: flag,
                        inlineValue: inlineValue,
                        args: args,
                        index: &i,
                        command: nil,
                        jsonRequested: jsonHint
                    )
                case "--live", "--all-tools":
                    guard inlineValue == nil else {
                        throw CLIUsageError(
                            command: nil,
                            code: "cli.unexpected_value",
                            message: "Flag '\(flag)' does not take a value.",
                            suggestedAction: "Pass '\(flag)' without a value.",
                            jsonRequested: jsonHint
                        )
                    }
                    if flag == "--live" { live = true } else { allTools = true }
                case "--socket":
                    socketPath = try nextValue(
                        flag: flag,
                        inlineValue: inlineValue,
                        args: args,
                        index: &i,
                        command: nil,
                        jsonRequested: jsonHint
                    )
                default:
                    throw CLIUsageError(
                        command: nil,
                        code: "cli.unknown_option",
                        message: "Unknown option '\(flag)' for 'mcp'.",
                        suggestedAction: "Usage: macpoly mcp [--file <package.macpoly>] [--live] [--socket <path>] [--all-tools]",
                        jsonRequested: jsonHint
                    )
                }
            } else {
                throw CLIUsageError(
                    command: nil,
                    code: "cli.unexpected_arguments",
                    message: "Unexpected positional argument '\(token)' for 'mcp'.",
                    suggestedAction: "Usage: macpoly mcp [--file <package.macpoly>] [--live] [--socket <path>] [--all-tools]",
                    jsonRequested: jsonHint
                )
            }
            i += 1
        }

        return MCPOptions(filePath: filePath, live: live, socketPath: socketPath, allTools: allTools)
    }

    // MARK: - Help Text

    static func helpText(for topic: String?) -> String {
        switch topic {
        case "validate":
            return """
            Usage: macpoly validate <package.macpoly> [--json]

            Checks full package structure, SHA-256 inventory, security limits, scene graph,
            resource health (missing/corrupt images), and full-quality evaluation of every
            object modifier stack and animation clip. Does not require a Metal GPU device. Supplying a clip or frame includes object origins,
            world matrices and evaluated mesh bounds. The default frame is zero.

            Options:
              --json      Emit a single UTF-8 JSON object conforming to cli-result.schema.json.
              -h, --help  Show this help message.
            """
        case "inspect":
            return """
            Usage: macpoly inspect <package.macpoly> [--clip <name|uuid>] [--frame <index>] [--json]

            Reports package format version, entity counts, evaluated world bounds, clips,
            cameras, resource health, and canonical SHA-256 semantic hash. Does not require
            a Metal GPU device. Supplying a clip or frame includes object origins,
            world matrices and evaluated mesh bounds. The default frame is zero.

            Options:
              --json      Emit a single UTF-8 JSON object conforming to cli-result.schema.json.
              -h, --help  Show this help message.
            """
        case "export":
            return """
            Usage: macpoly export <package.macpoly> --format <glb|obj|usda|usdz> --output <path>
                   [--camera <name|uuid>] [--object <name|uuid>]... [--current-pose <frame>]
                   [--clip <name|uuid>] [--allow-loss <code>]... [--overwrite] [--json]

            Exports a saved .macpoly package to self-contained glTF 2.0 binary (.glb) or
            single-file Wavefront OBJ (.obj) without mutating the source package.

            Options:
              --format <glb|obj>      Target interchange format (required).
              --output <path>         Destination file path (required).
              --camera <name|uuid>    Validate/select camera by unique name or UUID.
              --object <name|uuid>    Export specific object subtree(s) (repeatable).
              --motion-pivots          Add rigid parent nodes for eligible 30 Hz GLB motion.
              --current-pose <frame>  Freeze scene at frame instead of exporting clips.
              --clip <name|uuid>      Select one GLB animation (default all), or the clip for --current-pose.
              --allow-loss <code>     Approve conversion loss (repeatable):
                                      lighting, optics, materials, animation, hierarchy.
              --overwrite             Explicitly replace an existing output file.
              --json                  Emit structured JSON envelope on stdout.
              -h, --help              Show this help message.
            """
        case "deliver": return DeliveryOptions.help
        case "render-tiles": return TileOptions.help
        case "make-materials": return MaterialsCommand.help
        case "render":
            return """
            Usage: macpoly render <package.macpoly> [--clip <name|uuid>]
                   (--frame <N> | --range <start:end>) --output <path>
                   [--engine <raster|pathtracer>] [--format <png|mp4|hevc|prores|prores4444>]
                   [--camera <name|uuid>] [--size <HD|4K|8K|16K> | --width <W> --height <H>]
                   [--samples <1|4>] [--estimate] [--spp <N>] [--bounces <N>] [--no-denoise] [--no-glow] [--shutter <F>]
                   [--region <x,y,w,h>] [--tame-dots <N>]
                   [--dof-fstop <F>] [--focus-distance <meters>] [--aov-dir <dir>]
                   [--transparent] [--view-light <name>] [--resume | --overwrite] [--prefix <name>] [--json]

            Renders a single color-tagged 8-bit sRGB PNG, numbered PNG sequence, or native
            MP4 (H.264/HEVC) / QuickTime ProRes (.mov) movie using the Metal raster PBR
            pipeline or the hardware-accelerated Metal Path Tracer.

            Options:
              --clip <name|uuid>        Animation clip by unique name or UUID.
              --frame <N>               Render single frame N to --output PNG file.
              --range <start:end>       Render inclusive frame range to PNG directory or movie file.
              --output <path>           Output PNG file (--frame), PNG directory, or movie file (.mp4/.mov).
              --engine <engine>         Render engine: raster (default) or pathtracer.
              --format <fmt>            png, mp4, hevc, prores or prores4444. Without it the ending of --output decides:
                                        .mp4 is H.264, .mov is ProRes 422, .png and folders are PNG.
              --camera <name|uuid>      Shot camera by unique name or UUID (default: active camera).
              --size <name>             HD, 4K (3840x2160), 8K (7680x4320) or 16K (15360x8640).
              --width <W>               Output width in pixels (16...4096, or 16384 for --frame with pathtracer).
              --height <H>              Output height in pixels (16...4096, or 16384 for --frame with pathtracer).
              --estimate                Only tell how long a picture of more than 4096 pixels a side takes, and its memory.
              --samples <1|4>           Raster spatial sampling count (1 or 4).
              --spp <N>                 Path tracer samples per pixel (1...4096, default: the project's, or 32).
              --bounces <N>             Path tracer maximum light bounces (1...16, default: the project's, or 6).
              --no-denoise              Path tracer: keep the noise instead of cleaning the picture.
              --no-glow                 Path tracer: leave out the glow of the scene's look.
              --shutter <F>             Path tracer motion blur: part of a frame that the shutter is open
                                        (0.1...1, 0 = off, default: the project's). Blurs moving objects and cameras.
              --region <x,y,w,h>        Render only a part of a single picture: left, top, width and height,
                                        each from 0 to 1.
              --tame-dots <N>           Path tracer: let one bounce of light add at most N times white (0...1000).
                                        Removes most stray bright dots with --no-denoise. The noise filter alone is better.
                                        0 = no limit (default: the project's).
              --dof-fstop <F>           Thin-lens aperture f-stop (0 = sharp pinhole, default: the camera's).
              --focus-distance <m>      Thin-lens focus distance in meters (default: the camera's).
              --aov-dir <dir>           Write single-frame path tracer AOV passes (albedo.png,
                                        normal.png, depth.png, beauty-linear.tiff) into <dir>.
              --transparent             Render with straight-alpha transparent background.
              --view-light <name>       Light a scene that has no lights or sky of its own: gallery, goldenHour or showroom,
                                        each also with Night at the end, such as goldenHourNight.
              --resume                  Skip manifest-verified frames (mutually exclusive with --overwrite).
              --overwrite               Replace existing outputs (mutually exclusive with --resume).
              --prefix <name>           Filename prefix for sequence frames.
              --json                    Emit structured JSON envelope on stdout (progress goes to stderr).
              -h, --help                Show this help message.
            """
        case "automate": return AutomationOptions.help
        case "script": return ScriptOptions.help
        case "exchange": return ExchangeOptions.help
        case "sequence": return SequenceOptions.help
        case "benchmark":
            return """
            Usage: macpoly benchmark [--scene <package.macpoly>] [--output <jsonPath>] [--seed <N>] [--quick] [--json]

            Runs deterministic seed-421 geometry, evaluation, Metal offscreen rendering,
            100 MiB package storage, and cancellation latency benchmarks (T20 / PERF-01).

            Options:
              --scene <package>       Time opening, playback, orbiting and frame drawing of a real scene instead.
              --waits <part>          With --scene, time what a person waits for: live, traced, reference or final.
                                      Run reference once before final. Scripts/Performance/speed.py runs them all.
              --references <folder>   Where --waits keeps its pictures (default: .build/speed/references).
              --output <jsonPath>     Write benchmark JSON report to file path.
              --seed <N>              Deterministic RNG seed (default: 421).
              --quick                 Reduced sample counts for fast smoke verification.
              --json                  Emit benchmark JSON report on stdout.
              -h, --help              Show this help message.
            """
        case "fluid": return FluidOptions.help
        case "physics": return PhysicsOptions.help
        case "mcp":
            return """
            Usage: macpoly mcp [--file <package.macpoly>] [--live] [--socket <path>] [--all-tools]

            Starts the native MacPoly Model Context Protocol (MCP) JSON-RPC 2.0 server
            over stdin/stdout. Runs strictly headless by default, or connects to a live
            running MacPoly.app studio session when '--live' is specified.

            Options:
              --file <package.macpoly>  Initial .macpoly package to open in headless mode.
              --live                    Work in the MacPoly app. It opens when an agent first needs it.
              --all-tools               List every tool. Without it, agents find most tools by searching.
              --socket <path>           Override the Unix domain socket path for '--live' mode.
              -h, --help                Show this help message.
            """
        default:
            return """
            macpoly \(MacPolyCLIVersion.version) — Headless automation CLI for MacPoly (AUTO-01)

            Usage:
              macpoly validate <package.macpoly> [--json]
              macpoly inspect <package.macpoly> [--clip <name|uuid>] [--frame <index>] [--json]
              macpoly export <package.macpoly> --format <glb|obj|usda|usdz> --output <path> [options]
              macpoly deliver <job.json> [--resume] [--json]
              macpoly distributed check|run|resume|inspect|export|replay|resolve ...
              macpoly render-tiles <package.macpoly> --output <image.exr|image.png> [options]
              macpoly render <package.macpoly> (--frame <N> | --range <start:end>) --output <path> [options]
              macpoly automate <package.macpoly> --request <file.json|-> [--output <copy.macpoly>] [--json]
              macpoly script run <script> [--project <package.macpoly> | --template <portrait>] (--output <new.macpoly> | --preview) [options]
              macpoly script describe
              macpoly exchange profiles|preflight|export|import|collection-preflight|collection-export|game-asset [options]
              macpoly splats <source.spz|scene.macpoly> <image.png|original.spz> [options]
              macpoly sequence <edit.mpsequence> --output <directory> [options]
              macpoly benchmark [--scene <package.macpoly>] [--output <jsonPath>] [--seed <N>] [--quick] [--json]
              macpoly fluid <tank|plume|settings.json|file.mpvolume> --output <directory> [options]
              macpoly physics <package.macpoly> run|status|remove [--output <new.macpoly>] [options]
              macpoly mcp [--file <package.macpoly>] [--live] [--socket <path>] [--all-tools]
              macpoly --version
              macpoly --help

            Exit codes:
              0    Success
              2    Usage or argument syntax error
              3    Invalid input, corrupt package, or ambiguous identifier
              4    Unsupported operation, schema version, failing modifier, or unapproved loss
              5    I/O, permission, disk full, or target collision error
              6    Missing Metal device or GPU render failure
              130  Interrupted (SIGINT / SIGTERM)

            Run 'macpoly <command> --help' for detailed command options.
            """
        }
    }
}
