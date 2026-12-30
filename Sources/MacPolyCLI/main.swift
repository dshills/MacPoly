import PolyCore
import Foundation
import Darwin
import PolyMetal

// MARK: - Headless MacPoly CLI Entry Point (AUTO-01, ARCH-01)
//
// Strictly headless: zero GUI / zero NSApplication launch required.
// Uses the identical PolyCore, PolyStorage, PolyEvaluation, PolyExchange, PolyMetal,
// and PolyJobs services as the MacPoly desktop app.

private func runCLI() -> CLIExitCode {
    if CommandLine.arguments.dropFirst().first == "distributed" {
        return DistributedCommand.run(Array(CommandLine.arguments.dropFirst(2)))
    }
    if CommandLine.arguments.dropFirst().first == "splats" {
        return SplatCommand.run(Array(CommandLine.arguments.dropFirst(2)))
    }
    if CommandLine.arguments.dropFirst().first == "blend" {
        return BlendCommand.run(Array(CommandLine.arguments.dropFirst(2)))
    }
    if CommandLine.arguments.dropFirst().first == "make-materials" {
        return MaterialsCommand.run(Array(CommandLine.arguments.dropFirst(2)))
    }
    let parsed: ParsedCLICommand
    do {
        parsed = try CLIArgumentParser.parse(CommandLine.arguments)
    } catch let usageErr as CLIUsageError {
        let diag = CLIDiagnostic(
            code: usageErr.code,
            severity: .error,
            message: usageErr.message,
            suggestedAction: usageErr.suggestedAction
        )
        let env = CLIEnvelope(
            command: usageErr.command,
            status: .error,
            exitCode: .usage,
            documentHash: nil,
            outputs: [],
            warnings: [],
            errors: [diag],
            result: nil
        )
        CLIIO.emitEnvelope(env, jsonMode: usageErr.jsonRequested)
        return .usage
    } catch {
        let diag = CLIDiagnostic(
            code: "cli.usage_error",
            severity: .error,
            message: error.localizedDescription,
            suggestedAction: "Run 'macpoly --help' for usage information."
        )
        let env = CLIEnvelope(
            status: .error,
            exitCode: .usage,
            errors: [diag]
        )
        CLIIO.emitEnvelope(env, jsonMode: CommandLine.arguments.contains("--json"))
        return .usage
    }

    switch parsed {
    case .version:
        CLIIO.writeStdout("\(MacPolyCLIVersion.toolName) \(MacPolyCLIVersion.version)\n")
        return .ok

    case .help(let topic):
        CLIIO.writeStdout(CLIArgumentParser.helpText(for: topic) + "\n")
        return .ok

    case .validate(let options):
        return ValidateCommand.run(options)

    case .inspect(let options):
        return InspectCommand.run(options)

    case .script(let options):
        return ScriptCommand.run(options)

    case .automate(let options):
        return AutomationCommand.run(options)

    case .exchange(let options):
        return ExchangeCommand.run(options)

    case .export(let options):
        return ExportCommand.run(options)

    case .deliver(let options):
        return DeliveryCommand.run(options)
    case .renderTiles(let options):
        return GraphicsResetReport.listening({ if let line = GraphicsResetReport.line(for: $0) { CLIIO.writeStderr(line + "\n") } }) {
            TileCommand.run(options)
        }

    case .render(let options):
        return RenderCommand.run(options)

    case .sequence(let options):
        return SequenceCommand.run(options)

    case .benchmark(let options):
        return BenchmarkCommand.run(options)

    case .fluid(let options):
        return FluidCommand.run(options)

    case .physics(let options):
        return PhysicsCommand.run(options)

    case .mcp(let options):
        return MCPCommand.run(options)
    }
}

if CommandLine.arguments.dropFirst().first == "distributed",
   let action = CommandLine.arguments.dropFirst(2).first, ["check", "run", "resume", "serve"].contains(action) {
    Task.detached {
        let status = await DistributedHost.run(Array(CommandLine.arguments.dropFirst(2)))
        Darwin.exit(status.rawValue)
    }
    dispatchMain()
}

let exitCode = runCLI()
fflush(stdout)
fflush(stderr)
Darwin.exit(exitCode.rawValue)
