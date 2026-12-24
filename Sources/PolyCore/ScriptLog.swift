import Foundation

/// The end of what a script prints. Errors and other output have a share of their own,
/// so neither can push the other out, in whatever order they arrive.
public struct ScriptLog: Sendable {
    public struct Piece: Sendable {
        public let stream: ScriptRunner.Stream
        public fileprivate(set) var data: Data
        public var text: String { String(decoding: data, as: UTF8.self) }
    }

    /// In the order they arrived.
    public private(set) var pieces = [Piece]()
    /// True when something was left out.
    public private(set) var isCut = false
    private let limit: Int
    private var errorBytes = 0, outputBytes = 0

    /// Up to a quarter of `limit` is always there for other output, and the rest for errors. Each can use what the other leaves.
    public init(limit: Int) { self.limit = max(0, limit) }

    public mutating func add(_ stream: ScriptRunner.Stream, _ data: Data) {
        guard !data.isEmpty else { return }
        if pieces.last?.stream == stream { pieces[pieces.count - 1].data.append(data) } else { pieces.append(.init(stream: stream, data: data)) }
        if stream == .error { errorBytes += data.count } else { outputBytes += data.count }
        let extra = errorBytes + outputBytes - limit
        guard extra > 0 else { return }
        isCut = true
        let fromOutput = min(extra, max(0, outputBytes - limit / 4))
        outputBytes -= fromOutput
        errorBytes -= extra - fromOutput
        cut(.output, fromOutput)
        cut(.error, extra - fromOutput)
    }

    /// Takes the oldest part of one stream away.
    private mutating func cut(_ stream: ScriptRunner.Stream, _ bytes: Int) {
        guard bytes > 0 else { return }
        var left = bytes
        pieces = pieces.reduce(into: []) { kept, piece in
            var piece = piece
            if piece.stream == stream, left > 0 {
                let gone = min(left, piece.data.count)
                left -= gone
                piece.data = Data(piece.data.dropFirst(gone))
            }
            guard !piece.data.isEmpty else { return }
            if kept.last?.stream == piece.stream { kept[kept.count - 1].data.append(piece.data) } else { kept.append(piece) }
        }
    }

    /// Everything that is left. A cut can fall inside a letter.
    public var text: String { String(decoding: pieces.reduce(into: Data()) { $0 += $1.data }, as: UTF8.self) }
    public var errors: String { String(decoding: pieces.reduce(into: Data()) { if $1.stream == .error { $0 += $1.data } }, as: UTF8.self) }
}
