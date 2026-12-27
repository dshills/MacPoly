import Foundation
import PolyCore
#if canImport(PolyAutomation)
import PolyAutomation
#endif
import PolyEvaluation
import PolyJobs
import PolyMCP
import PolyStorage
import PolyMetal

struct AutomationOptions: Sendable, Equatable {
    static let help = """
    Usage: macpoly automate <document.macpoly> --request <commands.json|->
                   [--output <new.macpoly> | --preview] [--json]

    Each request is a document-only transaction. Queries require no destination.
    Mutating requests require a new destination or explicit preview. A dash reads stdin.
    """
    let source: URL
    let request: URL?
    let output: URL?
    let preview: Bool
    let json: Bool

    init(_ args: [String]) throws {
        json = args.contains("--json")
        let usage = CLIUsageError(command: .automate,code:"cli.automate.arguments",message:"Invalid automation options.",
                                  suggestedAction:Self.help,jsonRequested:json)
        guard let path = args.first, !path.hasPrefix("-"), !path.isEmpty else { throw usage }
        source = URL(fileURLWithPath: path)
        var it = args.dropFirst().makeIterator(), values = [String:String]()
        while let token = it.next() {
            guard values[token] == nil else { throw usage }
            if ["--preview","--json"].contains(token) { values[token] = ""; continue }
            guard ["--request","--output"].contains(token), let value = it.next(), !value.isEmpty, !value.hasPrefix("--") else { throw usage }
            values[token] = value
        }
        guard let file = values["--request"] else { throw usage }
        request = file == "-" ? nil : URL(fileURLWithPath: file)
        preview = values["--preview"] != nil
        output = values["--output"].map { URL(fileURLWithPath: $0) }
        if let output, preview || output.pathExtension.lowercased() != "macpoly" { throw usage }
    }
}

struct AutomationCommandResult: Sendable, Equatable, Encodable {
    let kind = "automate"
    let reply: JSONValue
    let preview: Bool
}

enum AutomationCommand {
    static func run(_ options: AutomationOptions) -> CLIExitCode {
        let token = RenderCancellationToken()
        let signal = RenderCommand.SignalController(token: token)
        defer { signal.stop() }
        func fail(_ code: CLIExitCode, _ message: String) -> CLIExitCode {
            CLIIO.emitEnvelope(.init(command: .automate, status: code == .interrupted ? .cancelled : .error,
                exitCode: code, errors: [.init(code:"cli.automate",severity:.error,message:message)]),jsonMode: options.json)
            return code
        }
        do {
            let file = try options.request.map { try FileHandle(forReadingFrom: $0) } ?? FileHandle.standardInput
            defer { if options.request != nil { try? file.close() } }
            var data = Data()
            while let chunk = try file.read(upToCount: 65536), !chunk.isEmpty {
                if token.isCancelled { throw CancellationError() }
                guard data.count + chunk.count <= AutomationRegistry.maxBytes else { throw AutomationError("Request exceeds 24 MiB.") }
                data.append(chunk)
            }
            let source = try PackageReader().read(at: options.source)
            let start = source.snapshot.carryingFigures(), history = TransactionHistory(initialSnapshot: start)
            let plan = try AutomationRegistry.prepare(data, snapshot: start,
                selection: history.effectiveSelection, services: .traced(), cancelled: { token.isCancelled })
            let result = AutomationCommandResult(reply: try JSONDecoder().decode(JSONValue.self, from: plan.reply), preview: options.preview)
            var outputs = [CLIOutputRecord]()
            if let command = plan.command {
                guard !source.requiresRepair else { return fail(.invalidInput,"Repair the source package first.") }
                guard options.output != nil || options.preview else { return fail(.usage,"Edits require --output or --preview.") }
                switch history.commit(command: command) {
                case .committed: break
                case .requiresConfirmation(let warning): throw AutomationError(warning.message)
                case .failed(let error): throw error
                }
            } else if options.output != nil { return fail(.usage,"Queries and selection changes do not write a package.") }
            if token.isCancelled { throw CancellationError() }
            // A question tells the hash of the package as it is.
            let snapshot = plan.command == nil ? source.snapshot : history.committedSnapshot
            if let output = options.output {
                guard !FileManager.default.fileExists(atPath: output.path) else { return fail(.ioOrPermission,"Choose a new package path.") }
                try PackageWriter().publishImport(snapshot, to: output)
                outputs = [.init(path:output.path,kind:.macpoly)]
            }
            CLIIO.emitEnvelope(.init(command:.automate,status:.ok,exitCode:.ok,documentHash:snapshot.semanticHash(),
                outputs:outputs,result:.automate(result)),jsonMode: options.json) { result.reply.toPrettyJSONString() }
            return .ok
        } catch is CancellationError { return fail(.interrupted,"Automation cancelled.") }
        catch let error as StorageError {
            let e = CLIErrorMapper.mapStorageError(error, userPackagePath: options.source.path)
            return fail(e.exitCode, e.diagnostic.message)
        } catch {
            return fail(error is CocoaError || error is POSIXError ? .ioOrPermission : .invalidInput,error.localizedDescription)
        }
    }
}
