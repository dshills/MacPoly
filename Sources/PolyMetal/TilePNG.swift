import Foundation
import PolyCore
import zlib

/// sRGB, straight-alpha PNG with a single deflate stream. Retain one horizontal
/// band rather than allocating a second full-frame bitmap for ImageIO.
public final class TilePNG {
    private let handle: FileHandle
    private let width, height: Int
    private var stream = z_stream()
    private var initialized = false
    private var x = 0, y = 0, rows = 0
    private var band = [UInt8]()

    public init(url: URL, width: Int, height: Int) throws {
        self.width = width
        self.height = height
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
        try handle.write(contentsOf: bytes)
    }

    public func append(_ tile: PathTraceTile, rgba: [UInt8]) throws {
        try append(x: tile.x, y: tile.y, width: tile.width, height: tile.height, rgba: rgba)
    }

    /// Adds the next tile, from left to right and top to bottom. Tiles side by side have the same height.
    public func append(x left: Int, y top: Int, width tileWidth: Int, height tileHeight: Int, rgba: [UInt8]) throws {
        guard x == left, y == top, x + tileWidth <= width, y + tileHeight <= height,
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
            x = 0
            y += rows
            var input = band
            band = []
            try input.withUnsafeMutableBytes { bytes in
                let first = bytes.bindMemory(to: UInt8.self).baseAddress!
                for row in 0..<bytes.count / stride {
                    first[row * stride] = 1
                    ParallelPNG.subtractLeft(first + row * stride + 1, count: stride - 1, channels: 4)
                }
                stream.next_in = bytes.bindMemory(to: UInt8.self).baseAddress
                stream.avail_in = UInt32(bytes.count)
                defer { stream.next_in = nil; stream.next_out = nil }
                var output = [UInt8](repeating: 0, count: 65_536)
                repeat {
                    let status = output.withUnsafeMutableBytes { raw -> Int32 in
                        stream.next_out = raw.bindMemory(to: UInt8.self).baseAddress
                        stream.avail_out = UInt32(raw.count)
                        return deflate(&stream, y == height ? Z_FINISH : Z_NO_FLUSH)
                    }
                    guard status == Z_OK || status == Z_STREAM_END else {
                        throw PolyCoreError.invalidOperation("PNG compression failed.")
                    }
                    let count = output.count - Int(stream.avail_out)
                    if count > 0 { try chunk("IDAT", Data(output.prefix(count))) }
                    if status == Z_STREAM_END { break }
                } while stream.avail_in > 0 || y == height
            }
        }
    }

    public func finish() throws {
        guard x == 0, y == height else { throw PolyCoreError.invalidOperation("Incomplete PNG.") }
        try chunk("IEND", Data())
        try handle.synchronize()
        try handle.close()
    }
}
