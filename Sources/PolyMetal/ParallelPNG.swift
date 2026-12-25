import Foundation
import Synchronization
import zlib

/// Independent deflate blocks in one PNG zlib stream. Band boundaries are
/// fixed, so scheduling and the number of CPU cores cannot change the file.
enum ParallelPNG {
    private struct Band: Sendable {
        let bytes: Data
        let checksum: uLong
        let rawCount: Int
    }

    /// Much smaller files than the fastest level, for a few milliseconds a frame.
    static let level: Int32 = 4

    /// The PNG filter Sub: every byte becomes the difference to the pixel on its left.
    static func subtractLeft(_ row: UnsafeMutablePointer<UInt8>, count: Int, channels: Int) {
        var j = count - 1
        while j >= channels { row[j] &-= row[j - channels]; j -= 1 }
    }

    static func encode(_ rgba: [UInt8], width: Int, height: Int, alpha: Bool) -> Data? {
        // Use ImageIO for thumbnails and unusually large composites. Keep
        // each worker's temporary scanlines near 512 KiB for normal frames.
        guard (262144...16777216).contains(rgba.count / 4), width <= 16384 else { return nil }
        let channels = alpha ? 4 : 3
        let stride = 1 + channels * width
        let rows = max(1, 524288 / stride)
        let count = (height + rows - 1) / rows
        let bands = Mutex(Array<Band?>(repeating: nil, count: count))
        DispatchQueue.concurrentPerform(iterations: count) { i in
            let first = i * rows
            let last = min(first + rows, height)
            let result = rgba.withUnsafeBufferPointer { source in
                compress(source.baseAddress! + first * width * 4, width: width, height: last - first,
                         channels: channels, final: last == height)
            }
            bands.withLock { $0[i] = result }
        }
        let parts = bands.withLock { $0.compactMap { $0 } }
        guard parts.count == count else { return nil }

        var png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        png.reserveCapacity(parts.reduce(100) { $0 + $1.bytes.count + 12 })
        func append(_ value: UInt32) {
            withUnsafeBytes(of: value.bigEndian) { png.append(contentsOf: $0) }
        }
        func chunk(_ name: String, _ data: Data) {
            append(UInt32(data.count))
            let start = png.count
            png.append(contentsOf: name.utf8)
            png.append(data)
            let checksum = png.withUnsafeBytes { raw in
                crc32(0, raw.bindMemory(to: UInt8.self).baseAddress! + start, UInt32(data.count + 4))
            }
            append(UInt32(checksum))
        }
        var header = Data()
        for n in [width, height] { withUnsafeBytes(of: UInt32(n).bigEndian) { header.append(contentsOf: $0) } }
        header.append(contentsOf: [8, alpha ? 6 : 2, 0, 0, 0])
        chunk("IHDR", header)
        chunk("sRGB", Data([0]))
        // 32 KiB deflate window, no dictionary. IDAT
        // boundaries are independent of the contents of the zlib stream.
        chunk("IDAT", Data([0x78, 0x01]))
        var checksum: uLong = 1
        for part in parts {
            chunk("IDAT", part.bytes)
            checksum = adler32_combine(checksum, part.checksum, part.rawCount)
        }
        chunk("IDAT", withUnsafeBytes(of: UInt32(checksum).bigEndian) { Data($0) })
        chunk("IEND", Data())
        return png
    }

    private static func compress(_ source: UnsafePointer<UInt8>, width: Int, height: Int,
                                 channels: Int, final: Bool) -> Band? {
        let stride = 1 + width * channels
        let size = height * stride
        let scan = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { scan.deallocate() }
        for y in 0..<height {
            let input = source + y * width * 4
            let row = scan + y * stride
            row[0] = 1
            if channels == 4 {
                (row + 1).initialize(from: input, count: width * 4)
            } else {
                for x in 0..<width {
                    row[1 + 3*x] = input[4*x]
                    row[2 + 3*x] = input[4*x + 1]
                    row[3 + 3*x] = input[4*x + 2]
                }
            }
        }
        // Filter Sub, backwards so the pixel to the left is still unfiltered. No row needs another one. With the fine dither of
        // finished pictures this makes smaller files than Up, because the dither repeats along the row.
        for y in 0..<height { subtractLeft(scan + y * stride + 1, count: stride - 1, channels: channels) }
        var stream = z_stream()
        guard deflateInit2_(&stream, level, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                            ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { deflateEnd(&stream) }
        // Non-final streams end on a byte-aligned, nonterminal empty block.
        // No band refers to earlier history. Allow space for the flush marker.
        var bytes = Data(count: Int(deflateBound(&stream, uLong(size))) + 64)
        stream.next_in = scan
        stream.avail_in = UInt32(size)
        let status = bytes.withUnsafeMutableBytes { raw in
            stream.next_out = raw.bindMemory(to: UInt8.self).baseAddress
            stream.avail_out = UInt32(raw.count)
            return deflate(&stream, final ? Z_FINISH : Z_SYNC_FLUSH)
        }
        guard status == (final ? Z_STREAM_END : Z_OK), stream.avail_in == 0, stream.avail_out > 0 else { return nil }
        bytes.count = Int(stream.total_out)
        return Band(bytes: bytes, checksum: adler32(1, scan, UInt32(size)), rawCount: size)
    }
}
