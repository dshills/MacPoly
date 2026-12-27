import Foundation
import os
import PolyCore
import PolyJobs
import PolyMetal

struct SequenceOptions: Equatable, Sendable {
    static let help = """
    Usage: macpoly sequence <edit.mpsequence> --output <new directory>
           [--format h264|prores] [--json]

    Resolve original media, mix 48 kHz stereo sound and write a movie and
    lossless WAV. Relative media paths resolve beside the edit.
    """
    let source: URL
    let directory: URL
    let format: MovieOutputFormat
    let json: Bool

    init(_ args: [String]) throws {
        let invalid = CLIUsageError(command:.render,code:"cli.invalid_sequence",message:"Invalid sequence arguments.",
            suggestedAction:Self.help,jsonRequested:args.contains("--json"))
        guard let path = args.first, !path.isEmpty, !path.hasPrefix("-") else { throw invalid }
        var values = [String:String]()
        var tokens = args.dropFirst().makeIterator()
        while let token = tokens.next() {
            guard values[token] == nil else { throw invalid }
            if token == "--json" { values[token] = "true"; continue }
            guard ["--format","--output"].contains(token), let value = tokens.next(),
                  !value.hasPrefix("-"), !value.isEmpty else { throw invalid }
            values[token] = value
        }
        guard let out = values["--output"], ["h264","prores"].contains(values["--format"] ?? "h264") else {
            throw invalid
        }
        if ["mp4","mov","m4v","wav"].contains((out as NSString).pathExtension.lowercased()) {
            throw CLIUsageError(command:.render,code:"cli.sequence_needs_folder",message:"This makes a folder with a movie and its sound, not a single file.",
                suggestedAction:"Give '--output' the name of a new folder.",jsonRequested:args.contains("--json"))
        }
        source = URL(fileURLWithPath:path)
        directory = URL(fileURLWithPath:out,isDirectory:true)
        format = values["--format"] == "prores" ? .proRes422 : .mp4H264
        json = values["--json"] != nil
    }
}

enum SequenceCommand {
    static func run(_ options: SequenceOptions) -> CLIExitCode {
        let token = RenderCancellationToken()
        let signals = RenderCommand.SignalController(token:token)
        defer { signals.stop() }
        do {
            let timeline = try SequenceTimeline.load(options.source)
            guard !FileManager.default.fileExists(atPath: options.directory.path) else { throw POSIXError(.EEXIST) }
            let box = OSAllocatedUnfairLock<Result<SequenceExportResult,Error>?>(initialState:nil)
            let semaphore = DispatchSemaphore(value:0)
            Task.detached {
                do {
                    let movie = try await SequenceExporter.export(timeline,root:options.source.deletingLastPathComponent(),
                        directory:options.directory,format:options.format,cancellation:token)
                    box.withLock { $0 = .success(movie) }
                } catch { box.withLock { $0 = .failure(error) } }
                semaphore.signal()
            }
            semaphore.wait()
            guard let result = try box.withLock({ $0 })?.get() else { throw SequenceError("No movie was produced.") }
            let summary = RenderResultPayload(mode:"sequence",engine:"cpu",cameraID:nil,cameraName:nil,clipID:nil,
                clipName:nil,width:timeline.width,height:timeline.height,samples:1,
                aovPaths:["mix":result.audio.path],transparentBackground:false,
                framesRendered:result.uniqueRenders,framesReused:result.frames-result.uniqueRenders,framesFailed:0,
                manifestPath:nil,elapsedSeconds:result.elapsed)
            let movie = CLIOutputRecord(path:result.movie.path,kind:options.format == .proRes422 ? .mov : .mp4)
            CLIIO.emitEnvelope(.init(command:.render,status:.ok,exitCode:.ok,outputs:[movie],
                warnings:CLIDiagnostic.skinWarnings(result.skinNotice),result:.render(summary)),jsonMode:options.json) {
                "Delivered \(result.frames) frames and \(result.samples) stereo samples to \(options.directory.path)"
            }
            return .ok
        } catch {
            var code: CLIExitCode = error is CocoaError || error is POSIXError ? .ioOrPermission : .invalidInput
            if token.isCancelled || error is CancellationError { code = .interrupted }
            CLIIO.emitEnvelope(.init(command:.render,status:code == .interrupted ? .cancelled : .error,exitCode:code,
                errors:[.init(code:"cli.sequence",severity:.error,message:error.localizedDescription)]),jsonMode:options.json)
            return code
        }
    }
}
