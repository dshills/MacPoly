import Foundation
import os
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyStorage

struct PhysicsOptions: Equatable, Sendable {
    static let help = """
    Usage: macpoly physics <scene.macpoly> run --output <new.macpoly> [--frames <start:end>]
                   [--clip <name|uuid>] [--json]
           macpoly physics <scene.macpoly> status [--json]
           macpoly physics <scene.macpoly> remove --output <new.macpoly> [--json]

    run solves the scene's rigid bodies, joints, cloth and soft bodies and saves the project with
    the result as its active clip. An earlier result is replaced.
    status tells whether the scene has physics and whether its result is up to date.
    remove takes the result out and brings the authored animation back. Settings and joints stay.

    The source project is never changed. The output must not exist yet.

    Options:
      --output <new.macpoly>  Project to write. Required for run and remove.
      --frames <start:end>    First and last frame to solve. Saved with the project.
      --clip <name|uuid>      Clip that animates obstacles and held bodies. The default is the clip
                              the last run started from, or the active clip.
      --json                  Emit a single JSON object conforming to cli-result.schema.json.

    Progress goes to standard error. Interrupting the command writes nothing.
    """
    let job: PhysicsProjectJob
    let json: Bool

    init(_ args: [String]) throws {
        json = args.contains("--json")
        let wantsJSON = json
        func invalid(_ message: String) -> CLIUsageError {
            CLIUsageError(command: .physics, code: "cli.physics.arguments", message: message,
                          suggestedAction: "Run 'macpoly physics --help' for the options.", jsonRequested: wantsJSON)
        }
        guard args.count >= 2, !args[0].isEmpty, !args[0].hasPrefix("-") else { throw invalid("Give a project and one of run, status or remove.") }
        guard let operation = PhysicsProjectJob.Operation(rawValue: args[1]) else {
            throw invalid("‘\(args[1])’ is not a physics operation. Use run, status or remove.")
        }
        var values = [String: String]()
        var rest = args.dropFirst(2).makeIterator()
        while let key = rest.next() {
            guard values[key] == nil else { throw invalid("\(key) is given twice.") }
            if key == "--json" { values[key] = "true"; continue }
            guard key == "--output" && operation != .status || ["--frames", "--clip"].contains(key) && operation == .run else {
                throw invalid("‘\(key)’ is not an option of \(operation.rawValue).")
            }
            guard let value = rest.next(), !value.isEmpty, !value.hasPrefix("--") else { throw invalid("\(key) needs a value.") }
            values[key] = value
        }
        var frames: ClosedRange<Int>?
        if let text = values["--frames"] {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard parts.count == 2, let first = parts[0], let last = parts[1], first < last else {
                throw invalid("Give --frames as start:end, such as 0:119, with the end after the start.")
            }
            frames = first...last
        }
        let output = values["--output"].map { URL(fileURLWithPath: $0) }
        guard operation == .status || output?.pathExtension.lowercased() == "macpoly" else {
            throw invalid("\(operation.rawValue) needs --output with a new .macpoly project.")
        }
        job = PhysicsProjectJob(operation: operation, source: URL(fileURLWithPath: args[0]), output: output, frames: frames, clip: values["--clip"])
    }
}

enum PhysicsCommand {
    static func run(_ options: PhysicsOptions) -> CLIExitCode {
        let token = RenderCancellationToken()
        let signals = RenderCommand.SignalController(token: token, notice: "Stopping. Nothing will be written.\n")
        defer { signals.stop() }
        do {
            let lastShown = OSAllocatedUnfairLock(initialState: -1)
            let job = options.job
            let outcome = try wait(token) {
                try await job.perform { fraction in
                    guard fraction.isFinite else { return }
                    let step = Int(min(max(fraction, 0), 1) * 20) * 5
                    let isNew = lastShown.withLock { last in
                        guard step > last else { return false }
                        last = step
                        return true
                    }
                    if isNew { CLIIO.writeStderr("Simulating \(step)%\n") }
                }
            }
            let report = outcome.report
            let warnings = report.problems.map {
                CLIDiagnostic(code: $0.isWarning ? "physics.warning" : "physics.problem", severity: .warning, message: $0.message, entity: $0.object)
            }
            let outputs = job.output.map { [CLIOutputRecord(path: $0.path, kind: .macpoly)] } ?? []
            CLIIO.emitEnvelope(.init(command: .physics, status: .ok, exitCode: .ok, documentHash: outcome.documentHash,
                                     outputs: outputs, warnings: warnings, result: .physics(report)), jsonMode: options.json) {
                summary(report, output: job.output)
            }
            return .ok
        } catch let error as StorageError {
            let mapped = CLIErrorMapper.mapStorageError(error, userPackagePath: options.job.source.path)
            return fail(mapped.exitCode, [mapped.diagnostic], options)
        } catch let error as PhysicsRefusal {
            return fail(.invalidInput, [.init(code: "physics.problem", severity: .error, message: error.localizedDescription)], options)
        } catch {
            var code: CLIExitCode = error is POSIXError || error is CocoaError ? .ioOrPermission : .invalidInput
            if token.isCancelled || error is CancellationError { code = .interrupted }
            let message = (error as? POSIXError)?.code == .EEXIST ? "The output already exists. Choose a new project path."
                : (error as? POSIXError)?.code == .ENOENT ? "The folder for the output does not exist." : error.localizedDescription
            return fail(code, [.init(code: "cli.physics", severity: .error, message: message)], options)
        }
    }

    private static func fail(_ code: CLIExitCode, _ errors: [CLIDiagnostic], _ options: PhysicsOptions) -> CLIExitCode {
        CLIIO.emitEnvelope(.init(command: .physics, status: code == .interrupted ? .cancelled : .error, exitCode: code,
                                 errors: errors), jsonMode: options.json)
        return code
    }

    private static func summary(_ report: PhysicsProjectJob.Report, output: URL?) -> String {
        let state = switch report.status {
        case "empty": "Nothing in this project can move."
        case "neverRun": "Physics has not been run."
        case "current": "The physics result is up to date."
        default: "The physics result is out of date."
        }
        return [state, "Frames \(report.startFrame) to \(report.endFrame).",
                "\(report.rigid) rigid, \(report.obstacles) obstacles, \(report.cloth) cloth, \(report.soft) soft, \(report.joints) joints.",
                output.map { "Saved \($0.path)" }].compactMap { $0 }.joined(separator: "\n")
    }

    /// Runs async work from this synchronous program and passes an interrupt on as a cancellation.
    private static func wait<T: Sendable>(_ token: RenderCancellationToken, _ work: @escaping @Sendable () async throws -> T) throws -> T {
        let result = OSAllocatedUnfairLock<Result<T, any Error>?>(initialState: nil), done = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let value: Result<T, any Error>
            do { value = .success(try await work()) } catch { value = .failure(error) }
            result.withLock { $0 = value }
            done.signal()
        }
        while done.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            if token.isCancelled { task.cancel() }
        }
        return try result.withLock { $0 }!.get()
    }
}
