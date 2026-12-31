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

struct ScriptOptions: Sendable, Equatable {
    static let help = """
    Usage: macpoly script run <script> [--project <package.macpoly> | --example <title> | --template <portrait>] (--output <new.macpoly> | --preview)
                   [--allow <permission,...>] [--files <folder>] [--python <program>] [--libraries <folder>] [--json] [-- <arguments for the script>]
           macpoly script describe [--tools]

    Runs a script in any language against a copy of a project. The result is saved
    as a new project only if the script finishes without an error.

    Options:
      --example <title>      Start from an installed gallery project.
      --project <package>    Project to work on. It is never changed.
      --template <portrait>  Start from kenji, evan, amara or priya in the local app.
                             Legacy kits also support iona. With no starting project
                             the script starts with an empty project.
      --output <package>     New project to write.
      --preview              Run the script without saving anything.
      --allow <list>         What the script may do, separated by commas: document.read,
                             document.edit, mesh.read, mesh.edit, material.read, material.edit,
                             modifier.read, modifier.edit, or tools.run for every tool
                             that agents have. Nothing is allowed by default.
      --files <folder>       Folder where those tools may read and write files. None by default.
      --python <program>     Python that runs a .py script. The first one found on this Mac by default.
      --libraries <folder>   Folder with the client code of each language.
      --json                 Print one JSON result. What the script prints goes to stderr.

    These permissions cover the project only. A script is a normal program that can
    read and change your files, so run only scripts you trust.

    'describe' prints every command, its fields and its permission as JSON. With --tools
    it prints the tools and their settings instead.
    """
    enum Action: Sendable, Equatable { case describe, run }
    let action: Action
    var script = URL(filePath: "/")
    /// Nil for a new project.
    var project: URL?
    var portrait: StudioStarter?
    var output: URL?
    var files: URL?
    var describesTools = false
    var allowed = Set<ExtensionPermission>()
    var libraries: URL?
    var python: URL?
    var arguments = [String]()
    let json: Bool

    init(_ args: [String]) throws {
        let split = args.firstIndex(of: "--") ?? args.endIndex
        let own = args[..<split]
        let json = own.contains("--json")
        self.json = json
        func usage(_ message: String) -> CLIUsageError {
            .init(command: .script, code: "cli.script.arguments", message: message,
                  suggestedAction: "Run 'macpoly script --help' for usage information.", jsonRequested: json)
        }
        switch own.first {
        case "describe":
            describesTools = own.contains("--tools")
            guard own.count == (describesTools ? 2 : 1), split == args.endIndex else { throw usage("'describe' has only the option --tools.") }
            action = .describe
            return
        case "run": action = .run
        default: throw usage("Use 'macpoly script run' or 'macpoly script describe'.")
        }
        var values = [String: String](), files = [String]()
        var rest = own.dropFirst().makeIterator()
        while let token = rest.next() {
            guard token.hasPrefix("--") else { files.append(token); continue }
            guard values[token] == nil else { throw usage("\(token) is given twice.") }
            if ["--json", "--preview"].contains(token) { values[token] = ""; continue }
            guard ["--project", "--example", "--template", "--output", "--allow", "--files", "--python", "--libraries"].contains(token) else { throw usage("Unknown option \(token).") }
            guard let value = rest.next(), !value.isEmpty, !value.hasPrefix("--") else { throw usage("\(token) needs a value.") }
            values[token] = value
        }
        guard files.count == 1 else { throw usage("Name one script. Put arguments for the script after '--'.") }
        guard (values["--output"] != nil) != (values["--preview"] != nil) else { throw usage("Use either --output or --preview.") }
        script = URL(fileURLWithPath: files[0])
        project = values["--project"].map { URL(fileURLWithPath: $0) }
        if let title = values["--example"] {
            guard project == nil, values["--template"] == nil else {
                throw usage("Choose one of --example, --project and --template.")
            }
            let matches = ExampleDescriptions.names(for: title)
            guard matches.count == 1,
                  let package = ExampleGallery.localPackage(named: matches[0])
                    ?? ExampleGallery.entries().first(where: { $0.id == matches[0] })?.packageURL else {
                throw usage("Use the full title of an installed gallery project.")
            }
            project = package
        }
        if let template = values["--template"] {
            guard project == nil, let starter = StudioStarter(rawValue: template.lowercased()) else {
                throw usage("Use one local portrait template (kenji, evan, amara, priya) or --project, separately.")
            }
            portrait = starter
        }
        output = values["--output"].map { URL(fileURLWithPath: $0) }
        if let output, output.pathExtension.lowercased() != "macpoly" { throw usage("--output must end in .macpoly.") }
        libraries = values["--libraries"].map { URL(fileURLWithPath: $0) }
        self.files = values["--files"].map { URL(fileURLWithPath: $0) }
        python = values["--python"].map { URL(fileURLWithPath: $0) }
        for name in (values["--allow"] ?? "").split(separator: ",") {
            guard let permission = ExtensionPermission(rawValue: String(name)), ScriptingAPI.permissions.contains(permission) else {
                throw usage("Scripts cannot have the permission '\(name)'.")
            }
            allowed.insert(permission)
        }
        arguments = Array(args[split...].dropFirst())
    }
}

struct ScriptCommandResult: Sendable, Equatable, Encodable {
    let kind = "script"
    let label: String
    let changed: Bool
    let preview: Bool
}

enum ScriptCommand {
    static func run(_ options: ScriptOptions) -> CLIExitCode {
        if options.action == .describe {
            CLIIO.writeStdout(String(decoding: options.describesTools ? MCPScriptTools.description() : ScriptingAPI.description(), as: UTF8.self))
            return .ok
        }
        func fail(_ code: CLIExitCode, _ message: String, advice: String? = nil) -> CLIExitCode {
            CLIIO.emitEnvelope(.init(command: .script, status: code == .interrupted ? .cancelled : .error, exitCode: code,
                errors: [.init(code: "cli.script", severity: .error, message: message, suggestedAction: advice)]), jsonMode: options.json)
            return code
        }
        let token = RenderCancellationToken()
        let signal = RenderCommand.SignalController(token: token)
        defer { signal.stop() }
        do {
            if let output = options.output, FileManager.default.fileExists(atPath: output.path) {
                return fail(.ioOrPermission, "Choose a new project path. \(output.path) already exists.")
            }
            let start: DocumentSnapshot
            if let portrait = options.portrait {
                start = try PackageReader().newPortrait(portrait)
            } else if let project = options.project {
                let source = try PackageReader().read(at: project)
                guard !source.requiresRepair else { return fail(.invalidInput, "Repair the project first.") }
                start = source.snapshot.carryingFigures()
            } else { start = DocumentSnapshot.makeEmpty().asNewScene() }
            let history = TransactionHistory(initialSnapshot: start)
            var refused = [String]()
            let program = try ScriptProgram(script: options.script, arguments: options.arguments,
                                            libraries: options.libraries ?? bundledLibraries, python: options.python)
            // Asked for before the script does anything, so that nothing turns up one by one.
            let needs = ScriptLanguage(rawValue: options.script.pathExtension.lowercased()).flatMap { language in
                (try? String(contentsOf: options.script, encoding: .utf8)).map { ScriptNeeds(text: $0, language: language) }
            }
            if let needs, needs.isCertain, !Set(needs.permissions).isSubset(of: options.allowed) {
                let lines = needs.list.filter { !options.allowed.contains($0.permission) }.map { "\($0.permission.rawValue) (line \($0.line))" }
                return fail(.invalidInput, "The script is not allowed to use \(lines.joined(separator: ", ")). It was not run.",
                            advice: "If you trust the script, allow this with: --allow \(needs.permissions.map(\.rawValue).joined(separator: ","))")
            }
            let result = try ScriptRunner.run(program, snapshot: start, selection: history.effectiveSelection,
                label: options.script.deletingPathExtension().lastPathComponent, services: .traced(),
                tools: MCPScriptTools(folder: options.script.deletingLastPathComponent(), preview: options.output == nil),
                needs: needs,
                approve: { request in
                    switch request {
                    case .permissions(let names):
                        if Set(names).isSubset(of: options.allowed) { return true }
                        refused.append("--allow \(names.map(\.rawValue).joined(separator: ","))")
                    case .folder(let folder):
                        if options.files.map({ ScriptSession.holds($0, folder) }) ?? false { return true }
                        refused.append("--files '\(folder.path)'")
                    }
                    return false
                },
                output: { stream, data in
                    // With --json, standard output holds only the result.
                    let handle = stream == .output && !options.json ? FileHandle.standardOutput : FileHandle.standardError
                    try? handle.write(contentsOf: data)
                }, cancelled: { token.isCancelled })
            let outcome: ScriptOutcome
            switch result {
            case .finished(let value): outcome = value
            case .nothing: return fail(.invalidInput, "The script ended without finishing its session. Nothing was changed.")
            case .failed(let status):
                return fail(.invalidInput, "The script failed with exit code \(status). Nothing was changed.",
                            advice: refused.last.map { "If you trust the script, allow this with: \($0)" })
            case .stopped, .outOfTime, .outOfMemory, .outOfSpace: return fail(.interrupted, "The script was stopped. Nothing was changed.")
            }
            if let result = outcome.apply(to: history) {
                switch result {
                case .committed: break
                case .requiresConfirmation(let warning): return fail(.invalidInput, warning.message)
                case .failed(let error): throw error
                }
            }
            let snapshot = history.committedSnapshot
            var outputs = [CLIOutputRecord]()
            if let output = options.output {
                try PackageWriter().publishImport(snapshot, to: output)
                outputs = [.init(path: output.path, kind: .macpoly)]
            }
            let summary = ScriptCommandResult(label: outcome.label, changed: outcome.changesProject, preview: options.output == nil)
            CLIIO.emitEnvelope(.init(command: .script, status: .ok, exitCode: .ok, documentHash: snapshot.semanticHash(),
                outputs: outputs, result: .script(summary)), jsonMode: options.json) {
                options.output.map { "\(outcome.label): saved \($0.path)" } ?? "\(outcome.label): finished without saving"
            }
            return .ok
        } catch let error as StorageError {
            let mapped = CLIErrorMapper.mapStorageError(error, userPackagePath: options.project?.path ?? "")
            return fail(mapped.exitCode, mapped.diagnostic.message)
        } catch {
            return fail(error is CocoaError || error is POSIXError ? .ioOrPermission : .invalidInput, error.localizedDescription)
        }
    }

    /// The client code inside the app, or in a source checkout beside a local build.
    private static var bundledLibraries: URL? {
        guard let tool = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        let bundled = tool.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources/Scripting")
        return FileManager.default.fileExists(atPath: bundled.path) ? bundled : nil
    }
}
