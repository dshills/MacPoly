import Darwin
import Foundation
import PolyCore
import PolyMetal

public struct SequenceExportResult: Sendable {
    public let movie: URL
    public let audio: URL
    public let frames: Int
    public let samples: Int
    public let uniqueRenders: Int
    public let elapsed: Double
    public let skinNotice: String?
}

/// The export path always resolves original media. The preview proxy store
/// is absent from this interface. Consecutive unchanged frames share one file.
public enum SequenceExporter {
    public static func export(_ timeline: SequenceTimeline, root: URL, directory: URL,
                              format: MovieOutputFormat = .mp4H264, color: FilmColorConfiguration? = nil,
                              cancellation: RenderCancellationToken = .init(),
                              progress: @Sendable (Int, Int) -> Void = { _,_ in }) async throws -> SequenceExportResult {
        try timeline.validate()
        let began = ProcessInfo.processInfo.systemUptime
        let fm = FileManager.default
        guard format != .pngSequence, directory.isFileURL, !fm.fileExists(atPath: directory.path) else {
            throw SequenceError("Choose a new movie output directory.")
        }
        let stage = directory.deletingLastPathComponent().appendingPathComponent(".sequence-\(UUID().uuidString)")
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let frames = stage.appendingPathComponent("frames")
        try fm.createDirectory(at: frames, withIntermediateDirectories: false)
        let renderer = try SequenceRenderer(timeline: timeline, root: root)
        let mix = try SequenceMixer(timeline: timeline,root: root)
        let audio = stage.appendingPathComponent("mix.wav")
        try mix.write(to: audio, cancelled: { cancellation.isCancelled })
        var paths = [URL]()
        var previous: LinearFilm?
        var count = 0
        for index in 0..<timeline.root.duration {
            if cancellation.isCancelled || Task.isCancelled { throw CancellationError() }
            let film = try await renderer.frame(index)
            if let last = paths.last, previous == film { paths.append(last) }
            else {
                let path = frames.appendingPathComponent("\(index).png")
                try CompositeIO.write(film, to: path, color:color)
                paths.append(path)
                count += 1
            }
            previous = film
            progress(index + 1, timeline.root.duration)
        }
        let name = "movie." + format.fileExtension
        var request = MovieExportRequest(outputURL: stage.appendingPathComponent(name), format: format,
            width: timeline.width, height: timeline.height, fps: Int(timeline.rate.value.rounded()))
        request.frameRate = timeline.rate
        request.audioURL = mix.hasSound ? audio : nil
        if format == .proRes422 || format == .proRes4444 { request.timecodeStart = timeline.timecodeStart }
        _ = try MovieEncoder.encodeFrames(paths, request: request, cancellation: cancellation)
        try fm.removeItem(at: frames)
        try timeline.rebased(from: root, to: directory).encoded().write(to: stage.appendingPathComponent("edit.mpsequence"))
        if cancellation.isCancelled || Task.isCancelled { throw CancellationError() }
        guard renamex_np(stage.path,directory.path,UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return SequenceExportResult(movie:directory.appendingPathComponent(name), audio:directory.appendingPathComponent("mix.wav"),
            frames:paths.count,samples:mix.sampleCount,uniqueRenders:count,elapsed:ProcessInfo.processInfo.systemUptime - began,
            skinNotice: await renderer.skinNotice)
    }
}
