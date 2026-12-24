import Foundation
import PolyJobs
import PolyMetal

struct DeliveryOptions: Equatable, Sendable {
    static let help = """
    Usage: macpoly deliver <job.json> [--resume] [--json]

    Render a versioned delivery plan. All dependencies are relative to the
    plan. --resume verifies an existing generation or retries unfinished work.
    """
    let path: String
    let resume: Bool
    let json: Bool

    init(_ args: [String]) throws {
        let inputs = args.filter { !$0.hasPrefix("-") }
        guard inputs.count == 1, !inputs[0].isEmpty, Set(args).count == args.count,
              Set(args).subtracting(inputs).isSubset(of: ["--resume", "--json"]) else {
            throw CLIUsageError(command: .render, code: "cli.invalid_delivery",
                message: "Invalid or duplicate delivery options.", suggestedAction: Self.help,
                jsonRequested: args.contains("--json"))
        }
        path = inputs[0]
        resume = args.contains("--resume")
        json = args.contains("--json")
    }
}

enum DeliveryCommand {
    static func run(_ options: DeliveryOptions) -> CLIExitCode {
        let token = RenderCancellationToken()
        let signals = RenderCommand.SignalController(token: token)
        defer { signals.stop() }
        do {
            let file = URL(fileURLWithPath: options.path).standardizedFileURL
            let plan = try DeliveryPlan.load(file)
            try plan.validate()
            let count = GraphicsResetCount()
            let result = try GraphicsResetReport.listening({ event in
                count.hear(event)
                if event == .repeating { CLIIO.writeStderr(GraphicsResetReport.note + "\n") }
            }, {
                try DeliveryRunner.run(plan, root: file.deletingLastPathComponent(),
                    resume: options.resume, backend: MetalFrameRenderBackend(), cancellation: token,
                    progress: { task, done, total, reused in
                        CLIIO.writeStderr("\(done)/\(total) \(task) \(reused ? "verified" : "rendered")\n")
                    })
            })
            let warnings = count.resets == 0 ? [] : [CLIDiagnostic(code: "RENDER_GRAPHICS_RESET", severity: .warning,
                message: GraphicsResetReport.summary(resets: count.resets, of: "this delivery"))]
            let output = CLIOutputRecord(path: result.generation + "/delivery.json", kind: .renderManifest)
            CLIIO.emitEnvelope(.init(command: .render, status: .ok, exitCode: .ok,
                documentHash: result.sourceHash, outputs: [output], warnings: warnings, result: .delivery(result)),
                jsonMode: options.json) {
                    "Delivered \(result.frames) frames (\(result.reused) reused) and \(result.movies) movies to \(result.generation)"
                }
            return .ok
        } catch {
            var failure: CLIExitCode = .invalidInput
            if error is CocoaError || error is POSIXError { failure = .ioOrPermission }
            if let job = error as? RenderJobError {
                switch job {
                case .targetCollision, .ioError: failure = .ioOrPermission
                case .cancelled: failure = .interrupted
                default: failure = .deviceOrRenderFailure
                }
            }
            if token.isCancelled || error is CancellationError { failure = .interrupted }
            let diagnostic = CLIDiagnostic(code: "cli.delivery", severity: .error, message: error.localizedDescription)
            CLIIO.emitEnvelope(.init(command: .render, status: failure == .interrupted ? .cancelled : .error,
                exitCode: failure, documentHash: nil, errors: [diagnostic]), jsonMode: options.json)
            return failure
        }
    }
}
