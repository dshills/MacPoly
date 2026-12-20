import Foundation
import PolyCore
import PolyExchange
import PolyStorage

struct ExchangeOptions: Sendable, Equatable {
    static let help = """
    Usage: macpoly exchange profiles [--json]
           macpoly exchange preflight <scene.macpoly> --format <extension> [--frame N] [--sidecars | --draco-bits N] [--json]
           macpoly exchange export <scene.macpoly> --format <extension> --output <file>
                   [--frame N] [--sidecars | --draco-bits N] [--allow-loss code,code] [--overwrite] [--json]
           macpoly exchange import <file> --output <new.macpoly> [--root <directory> | --svg-curves] [--json]

           macpoly exchange collection-preflight <scene.macpoly> --recipe <jobs.json> [--json]
           macpoly exchange collection-export <scene.macpoly> --recipe <jobs.json>
                   --output <new-directory> [--allow-loss code,code] [--json]

    Use --sidecars for OBJ material libraries and --root to authorize referenced assets.
    Use --draco-bits 8...20 for lossy sequential Draco position and UV0 compression in GLB or glTF.
    Use --svg-curves for editable Bézier models at 90 px/in with the origin at bottom left.
    Import always creates a verified new package. Export requires explicit loss codes.
    """
    enum Operation: String, Sendable {
        case profiles, preflight, export, `import`
        case collectionPreflight = "collection-preflight", collectionExport = "collection-export"
    }
    var recipe: URL?
    let operation: Operation
    var input: URL?
    var output: URL?
    var root: URL?
    var format: ExchangeFormat?
    var frame: Int?
    var approved = Set<ExchangeLossCode>()
    var sidecars = false
    var dracoBits: Int?
    var svgCurves = false
    var overwrite = false
    let json: Bool

    init(_ args: [String]) throws {
        json = args.contains("--json")
        let invalid = CLIUsageError(command: .exchange, code: "cli.exchange.arguments",
            message: "Invalid exchange operation, format or options.", suggestedAction: Self.help, jsonRequested: json)
        guard let name = args.first, let op = Operation(rawValue: name) else { throw invalid }
        operation = op
        var tokens = args.dropFirst().makeIterator()
        if op != .profiles {
            guard let path = tokens.next(), !path.isEmpty, !path.hasPrefix("-") else { throw invalid }
            input = URL(fileURLWithPath: path)
        }
        var seen = Set<String>()
        while let token = tokens.next() {
            guard seen.insert(token).inserted else { throw invalid }
            if token == "--json" { continue }
            if token == "--sidecars", op == .export || op == .preflight { sidecars = true; continue }
            if token == "--svg-curves", op == .import { svgCurves = true; continue }
            if token == "--overwrite", op == .export { overwrite = true; continue }
            guard let value = tokens.next(), !value.isEmpty, !value.hasPrefix("--") else { throw invalid }
            switch (op,token) {
            case (.collectionPreflight, "--recipe"), (.collectionExport, "--recipe"):
                recipe = URL(fileURLWithPath: value)
            case (.collectionExport, "--output"): output = URL(fileURLWithPath: value, isDirectory: true)
            case (.import,"--root"): root = URL(fileURLWithPath: value, isDirectory: true)
            case (.import,"--output"),(.export,"--output"): output = URL(fileURLWithPath: value)
            case (.preflight,"--format"),(.export,"--format"): format = ExchangeFormat(rawValue: value.lowercased())
            case (.preflight,"--draco-bits"),(.export,"--draco-bits"):
                guard let bits = Int(value), (8...20).contains(bits) else { throw invalid }
                dracoBits = bits
            case (.preflight,"--frame"),(.export,"--frame"):
                guard let n = Int(value) else { throw invalid }
                frame = n
            case (.export,"--allow-loss"), (.collectionExport, "--allow-loss"):
                for item in value.components(separatedBy: ",") {
                    guard let code = ExchangeLossCode(rawValue: item), approved.insert(code).inserted else { throw invalid }
                }
            default: throw invalid
            }
        }
        if op == .profiles { return }
        if op == .collectionPreflight || op == .collectionExport {
            guard recipe != nil, op == .collectionPreflight || output != nil else { throw invalid }
            return
        }
        if op == .import {
            guard let input, output?.pathExtension.lowercased() == "macpoly" else { throw invalid }
            format = ExchangeFormat(rawValue: input.pathExtension.lowercased())
        }
        guard let format, dracoBits == nil || format == .glb || format == .gltf,
              !sidecars || format == .obj, !svgCurves || (format == .svg && root == nil),
              op != .export || output?.pathExtension.lowercased() == format.rawValue else { throw invalid }
    }
}

struct ExchangeCommandResult: Sendable, Encodable, Equatable {
    let kind = "exchange"
    let operation: String
    let profiles: [ExchangeProfile]
    let report: ExchangeConversionReport?
    let batch: CollectionExportReport?
}

enum ExchangeCommand {
    static func run(_ options: ExchangeOptions) -> CLIExitCode {
        var profiles = [ExchangeProfile]()
        var batch: CollectionExportReport?
        var report: ExchangeConversionReport?
        var outputs = [CLIOutputRecord]()
        var hash: String?
        func finish(_ status: CLIExitCode, _ diagnostics: [CLIDiagnostic] = []) -> CLIExitCode {
            let payload = ExchangeCommandResult(operation: options.operation.rawValue, profiles: profiles, report: report, batch: batch)
            var warnings = (report?.warnings ?? []).map { CLIDiagnostic(code: $0.code, severity: .warning, message: $0.message) }
            for loss in report?.losses ?? [] {
                warnings.append(.init(code: "exchange.loss", severity: .warning,
                    message: loss.message, lossCode: loss.code.rawValue))
            }
            let envelope = CLIEnvelope(command: .exchange, status: status == .ok ? .ok : .error, exitCode: status,
                documentHash: hash, outputs: outputs, warnings: warnings, errors: diagnostics, result: .exchange(payload))
            CLIIO.emitEnvelope(envelope, jsonMode: options.json) {
                var lines = profiles.map { "v\($0.version) \($0.format.rawValue.uppercased()) \($0.direction.rawValue) · \($0.available ? "available" : "unavailable") · \($0.notes.joined(separator: " "))" }
                for loss in report?.losses ?? [] {
                    lines.append("[\(loss.code.rawValue)] " + loss.message + " " + loss.affectedEntities.joined(separator: ", "))
                }
                for item in batch?.entries ?? [] {
                    lines.append("\(item.filename) · \(item.collectionName) · \(item.members.count) members · \(item.externalDependencies.count) external dependencies · \(item.skippedHidden) hidden")
                }
                lines.append(contentsOf: outputs.map(\.path))
                return lines.joined(separator: "\n")
            }
            return status
        }
        do {
            if options.operation == .profiles {
                profiles = ExchangeRegistry.profiles
                return finish(.ok)
            }
            guard let input = options.input else { return finish(.usage) }
            if let source = options.recipe {
                let recipe = try CollectionExportRecipe.read(source)
                let doc = try PackageReader().read(at: input)
                guard !doc.requiresRepair else { throw ExchangeError.invalidInput("Repair the package before exporting.") }
                let plan = try CollectionExportPlan(snapshot: doc.snapshot, recipe: recipe)
                batch = plan.report
                hash = plan.report.documentHash
                let check = plan.report.combined
                report = check
                if check.isBlocked { throw ExchangeError.blocked(check) }
                if let dest = options.output {
                    try plan.publish(to: dest, approved: options.approved)
                    outputs = recipe.jobs.compactMap { job in
                        guard let kind = CLIOutputKind(rawValue: job.format.rawValue) else { return nil }
                        return .init(path: dest.appendingPathComponent(job.filename).path, kind: kind)
                    }
                }
                return finish(.ok)
            }
            guard let format = options.format else { return finish(.usage) }
            profiles = [ExchangeRegistry.profile(format, direction: options.operation == .import ? .read : .write)]
            if options.operation == .import, let dest = options.output {
                if options.svgCurves { profiles = [SVGCurveImport.profile] }
                let imported = try options.svgCurves
                    ? SVGCurveImport.read(input)
                    : ExchangeRegistry.read(format, from: input, authorizedRoot: options.root)
                report = imported.report
                guard !imported.report.isBlocked, !imported.isPartialPreview else { throw ExchangeError.blocked(imported.report) }
                guard !FileManager.default.fileExists(atPath: dest.path) else { throw POSIXError(.EEXIST) }
                try PackageWriter().publishImport(imported.snapshot, to: dest)
                hash = imported.snapshot.semanticHash()
                outputs = [.init(path: dest.path, kind: .macpoly)]
            } else {
                let doc = try PackageReader().read(at: input)
                guard !doc.requiresRepair else { throw ExchangeError.invalidInput("Repair the package before exporting.") }
                hash = doc.snapshot.semanticHash()
                let check = ExchangeRegistry.preflight(format, snapshot: doc.snapshot, frame: options.frame, sidecars: options.sidecars, dracoBits: options.dracoBits)
                report = check
                if check.isBlocked { throw ExchangeError.blocked(check) }
                if options.operation == .export, let dest = options.output, let kind = CLIOutputKind(rawValue: format.rawValue) {
                    report = try ExchangeRegistry.write(format, snapshot: doc.snapshot, to: dest, frame: options.frame,
                        approved: options.approved, sidecars: options.sidecars, overwrite: options.overwrite, dracoBits: options.dracoBits)
                    outputs = [.init(path: dest.path, kind: kind)]
                }
            }
            return finish(.ok)
        } catch let error as StorageError {
            let result = CLIErrorMapper.mapStorageError(error, userPackagePath: options.input?.path ?? "")
            return finish(result.exitCode, [result.diagnostic])
        } catch {
            let status: CLIExitCode
            switch error {
            case ExchangeError.unapprovedLosses, ExchangeError.unsupportedFeature, ExchangeError.blocked:
                status = .unsupportedOrUnapprovedLoss
            case ExchangeError.ioFailure, is POSIXError, is CocoaError: status = .ioOrPermission
            default: status = .invalidInput
            }
            return finish(status, [.init(code: "cli.exchange", severity: .error, message: error.localizedDescription)])
        }
    }
}
