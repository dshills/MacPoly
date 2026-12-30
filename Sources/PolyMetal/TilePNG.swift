import Foundation
import PolyCore
import zlib

/// Straight-alpha sRGB PNG. One ordered deflate stream consumes horizontal bands.
public final class TilePNG {
    private let width, height: Int
    private var x = 0, y = 0, rows = 0
    private var band = [UInt8]()
    private let writer: PNGStream
    private let pending = DispatchGroup()

    public init(url: URL, width: Int, height: Int) throws {
        self.width = width
        self.height = height
        writer = try PNGStream(url: url, width: width, height: height) { try $0.write(contentsOf: $1) }
    }

    init(url: URL, width: Int, height: Int, writeChunk: @escaping @Sendable (FileHandle, Data) throws -> Void) throws {
        self.width = width
        self.height = height
        writer = try PNGStream(url: url, width: width, height: height, writeChunk: writeChunk)
    }

    // Cancellation may discard the file without calling finish().
    deinit { pending.wait() }

    private func drain() throws {
        pending.wait()
        if let failure = writer.failure { throw failure }
    }

    public func append(_ tile: PathTraceTile, rgba: [UInt8]) throws {
        try append(x: tile.x, y: tile.y, width: tile.width, height: tile.height, rgba: rgba)
    }

    /// Adds the next tile, from left to right and top to bottom. Tiles side by side have the same height.
    public func append(x left: Int, y top: Int, width tileWidth: Int, height tileHeight: Int, rgba: [UInt8]) throws {
        guard x == left, y == top, tileWidth > 0, tileHeight > 0,
              tileWidth <= width - x, tileHeight <= height - y,
              (x == 0 || rows == tileHeight), rgba.count == tileWidth * tileHeight * 4 else {
            throw PolyCoreError.invalidOperation("PNG tiles must fill complete horizontal bands.")
        }
        let stride = 1 + width * 4
        if x == 0 {
            rows = tileHeight
            band = [UInt8](repeating: 0, count: rows * stride)
        }
        band.withUnsafeMutableBytes { destination in
            rgba.withUnsafeBytes { source in
                for i in 0..<rows {
                    let offset = i * stride + 1 + x * 4
                    destination.baseAddress!.advanced(by: offset).copyMemory(
                        from: source.baseAddress!.advanced(by: i * tileWidth * 4), byteCount: tileWidth * 4)
                }
            }
        }
        x += tileWidth
        if x == width {
            try drain()
            x = 0
            y += rows
            swap(&writer.input, &band)
            let last = y == height
            // Overlap compression with rendering the next band. Allow just
            // one pending band of at most 4 MiB. Full-width strips and the
            // last band keep their synchronous error and memory behavior.
            let pendingRows = (4 * 1024 * 1024) / stride
            if !last, tileWidth < width, pendingRows > 0 {
                if rows > pendingRows {
                    // Compress the overflow now. Copy only the bounded tail so
                    // the next band's allocation can't retain this full one.
                    writer.encodePrefix(rows: rows - pendingRows, stride: stride)
                    try drain()
                }
                DispatchQueue.global(qos: .userInitiated).async(group: pending) { [writer] in
                    writer.encode(stride: stride, last: false)
                }
            } else {
                writer.encode(stride: stride, last: last)
                try drain()
            }
        }
    }

    public func finish() throws {
        try drain()
        guard x == 0, y == height else { throw PolyCoreError.invalidOperation("Incomplete PNG.") }
        try writer.finish()
    }
}

// The group transfers exclusive ownership of the stream to one compression
// job and back. TilePNG waits before touching it again, including on teardown.
private final class PNGStream: @unchecked Sendable {
    private let handle: FileHandle
    private var stream = z_stream()
    private var initialized = false
    var input = [UInt8]()
    var failure: (any Error)?
    private let writeChunk: @Sendable (FileHandle, Data) throws -> Void

    init(url: URL, width: Int, height: Int, writeChunk: @escaping @Sendable (FileHandle, Data) throws -> Void) throws {
        self.writeChunk = writeChunk
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: Data([137, 80, 78, 71, 13, 10, 26, 10]))
        var header = Data()
        for value in [width, height] {
            withUnsafeBytes(of: UInt32(value).bigEndian) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: [8, 6, 0, 0, 0])
        try chunk("IHDR", header)
        try chunk("sRGB", Data([0]))
        guard deflateInit_(&stream, ParallelPNG.level, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw PolyCoreError.invalidOperation("Could not initialize PNG compression.")
        }
        initialized = true
    }

    deinit { if initialized { deflateEnd(&stream) } }

    private func chunk(_ name: String, _ payload: Data) throws {
        var bytes = Data()
        withUnsafeBytes(of: UInt32(payload.count).bigEndian) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: name.utf8)
        bytes.append(payload)
        let crc = bytes.withUnsafeBytes { raw in
            crc32(0, raw.bindMemory(to: UInt8.self).baseAddress! + 4, UInt32(raw.count - 4))
        }
        withUnsafeBytes(of: UInt32(crc).bigEndian) { bytes.append(contentsOf: $0) }
        try writeChunk(handle, bytes)
    }

    // A prefix and its tail share one IDAT buffer. Splitting a band must
    // change neither the deflate stream nor the PNG chunk boundaries.
    private var output = [UInt8](repeating: 0, count: 65_536)
    private var filled = 0

    func encodePrefix(rows: Int, stride: Int) {
        let count = rows * stride
        do {
            try compress(count: count, stride: stride, last: false)
            input = input.withUnsafeBufferPointer { Array($0.dropFirst(count)) }
        } catch {
            input = []
            failure = error
        }
    }

    func encode(stride: Int, last: Bool) {
        defer { input = [] }
        do { try compress(count: input.count, stride: stride, last: last) }
        catch { failure = error }
    }

    private func compress(count: Int, stride: Int, last: Bool) throws {
        let endOfBand = count == input.count
        try input.withUnsafeMutableBytes { bytes in
            let first = bytes.bindMemory(to: UInt8.self).baseAddress!
            for row in 0..<count / stride {
                first[row * stride] = 1
                ParallelPNG.subtractLeft(first + row * stride + 1, count: stride - 1, channels: 4)
            }
            stream.next_in = bytes.bindMemory(to: UInt8.self).baseAddress
            stream.avail_in = UInt32(count)
            defer { stream.next_in = nil; stream.next_out = nil }
            repeat {
                let status = output.withUnsafeMutableBytes { raw -> Int32 in
                    stream.next_out = raw.bindMemory(to: UInt8.self).baseAddress! + filled
                    stream.avail_out = UInt32(raw.count - filled)
                    return deflate(&stream, last ? Z_FINISH : Z_NO_FLUSH)
                }
                guard status == Z_OK || status == Z_STREAM_END else {
                    throw PolyCoreError.invalidOperation("PNG compression failed.")
                }
                filled = output.count - Int(stream.avail_out)
                if filled > 0, endOfBand || filled == output.count {
                    try chunk("IDAT", Data(output.prefix(filled)))
                    filled = 0
                }
                if status == Z_STREAM_END { break }
            } while stream.avail_in > 0 || last
        }
    }

    func finish() throws {
        try chunk("IEND", Data())
        try handle.synchronize()
        try handle.close()
    }
}
