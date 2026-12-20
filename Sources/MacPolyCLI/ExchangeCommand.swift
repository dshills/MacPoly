import Foundation
import PolyCore
import PolyExchange
import PolyStorage

struct ExchangeOptions: Sendable, Equatable {
    static let help = """
    Usage: macpoly exchange profiles [--json]
           macpoly exchange preflight <scene.macpoly> --format <extension> [--frame N] [--sidecars] [--json]
           macpoly exchange export <scene.macpoly> --format <extension> --output <file>
                   [--frame N] [--sidecars] [--allow-loss code,code] [--overwrite] [--json]
           macpoly exchange import <file> --output <new.macpoly> [--root <directory>] [--json]

    Use --sidecars for OBJ material libraries and --root to authorize referenced assets.
    Import always creates a verified new package. Export requires explicit loss codes.
    """
    enum Operation: String, Sendable { case profiles, preflight, export, `import` }
    let operation: Operation
    var input: URL?
    var output: URL?
    var root: URL?
    var format: ExchangeFormat?
    var frame: Int?
    var approved = Set<ExchangeLossCode>()
    var sidecars = false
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
            if token == "--overwrite", op == .export { overwrite = true; continue }
            guard let value = tokens.next(), !value.isEmpty, !value.hasPrefix("--") else { throw invalid }
            switch (op,token) {
            case (.import,"--root"): root = URL(fileURLWithPath: value, isDirectory: true)
            case (.import,"--output"),(.export,"--output"): output = URL(fileURLWithPath: value)
            case (.preflight,"--format"),(.export,"--format"): format = ExchangeFormat(rawValue: value.lowercased())
            case (.preflight,"--frame"),(.export,"--frame"):
                guard let n = Int(value) else { throw invalid }
                frame = n
            case (.export,"--allow-loss"):
                for item in value.components(separatedBy: ",") {
                    guard let code = ExchangeLossCode(rawValue: item), approved.insert(code).inserted else { throw invalid }
                }
            default: throw invalid
            }
        }
        if op == .profiles { return }
        if op == .import {
            guard let input, output?.pathExtension.lowercased() == "macpoly" else { throw invalid }
            format = ExchangeFormat(rawValue: input.pathExtension.lowercased())
        }
        guard let format, !sidecars || format == .obj,
              op != .export || output?.pathExtension.lowercased() == format.rawValue else { throw invalid }
    }
}

struct ExchangeCommandResult: Sendable, Encodable, Equatable {
    let kind = "exchange"
    let operation: String
    let profiles: [ExchangeProfile]
    let report: ExchangeConversionReport?
}

enum ExchangeCommand {
    static func run(_ options: ExchangeOptions) -> CLIExitCode {
        var profiles = [ExchangeProfile]()
        var report: ExchangeConversionReport?
        var outputs = [CLIOutputRecord]()
        var hash: String?
        func finish(_ status: CLIExitCode, _ diagnostics: [CLIDiagnostic] = []) -> CLIExitCode {
            let payload = ExchangeCommandResult(operation: options.operation.rawValue, profiles: profiles, report: report)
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
            guard let input = options.input, let format = options.format else { return finish(.usage) }
            profiles = [ExchangeRegistry.profile(format, direction: options.operation == .import ? .read : .write)]
            if options.operation == .import, let dest = options.output {
                let imported = try ExchangeRegistry.read(format, from: input, authorizedRoot: options.root)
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
                let check = ExchangeRegistry.preflight(format, snapshot: doc.snapshot, frame: options.frame, sidecars: options.sidecars)
                report = check
                if check.isBlocked { throw ExchangeError.blocked(check) }
                if options.operation == .export, let dest = options.output, let kind = CLIOutputKind(rawValue: format.rawValue) {
                    report = try ExchangeRegistry.write(format, snapshot: doc.snapshot, to: dest, frame: options.frame,
                        approved: options.approved, sidecars: options.sidecars, overwrite: options.overwrite)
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
