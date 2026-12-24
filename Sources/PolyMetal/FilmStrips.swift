import Foundation
import simd

/// Denoises a picture of any height from rows that arrive from top to bottom.
///
/// Only the rows that later ones still need stay in memory. The result is the same as denoising the whole picture at once.
public final class FilmStrips {
    /// Finished rows: the first row, and the pixels from left to right and top to bottom.
    public typealias Output = (_ row: Int, _ pixels: [SIMD4<Float>]) throws -> Void

    public let width, height: Int
    private let denoiser: FilmDenoiser
    private let settings: FilmDenoiserSettings
    private let scale: FilmScale
    private let output: Output
    private var first = FilmHalf(color: [], albedo: [], normal: [], depth: [])
    private var second = FilmHalf(color: [], albedo: [], normal: [], depth: [])
    /// The picture row where the kept rows start, and the next row to hand out.
    private var kept = 0, next = 0

    /// The scale has to come from the whole picture, for example from a small version of it.
    public init(denoiser: FilmDenoiser, width: Int, height: Int, scale: FilmScale,
                settings: FilmDenoiserSettings = .init(), output: @escaping Output) throws {
        guard (1...16384).contains(width), (1...16384).contains(height) else {
            throw FilmDenoiserError("A picture can have up to 16,384 pixels a side.")
        }
        self.denoiser = denoiser
        self.width = width
        self.height = height
        self.scale = scale
        self.settings = settings
        self.output = output
    }

    /// Whether every row has been handed out.
    public var isFinished: Bool { next == height }

    /// Adds the next full rows of both halves, and hands out all rows that are ready.
    public func append(_ a: FilmHalf, _ b: FilmHalf, isCancelled: () -> Bool = { false }) throws {
        let count = a.color.count
        guard count > 0, count % width == 0, kept * width + first.color.count + count <= width * height,
              [a, b].allSatisfy({ $0.color.count == count && $0.albedo.count == count
                  && $0.normal.count == count && $0.depth.count == count }) else {
            throw FilmDenoiserError("Add full rows of both halves, from top to bottom.")
        }
        first.append(a)
        second.append(b)
        let rows = first.color.count / width
        let end = kept + rows
        let ready = end == height ? height : end - settings.reach
        guard ready > next else { return }
        let clean = try denoiser.denoise(first, second, width: width, height: rows, settings: settings,
                                         scale: scale, isCancelled: isCancelled)
        try output(next, Array(clean[(next - kept) * width..<(ready - kept) * width]))
        next = ready
        let start = end == height ? end : max(kept, next - settings.reach)
        first.removeFirst((start - kept) * width)
        second.removeFirst((start - kept) * width)
        kept = start
    }
}

private extension FilmHalf {
    mutating func append(_ other: FilmHalf) {
        color += other.color
        albedo += other.albedo
        normal += other.normal
        depth += other.depth
    }

    mutating func removeFirst(_ count: Int) {
        color.removeFirst(count)
        albedo.removeFirst(count)
        normal.removeFirst(count)
        depth.removeFirst(count)
    }
}
