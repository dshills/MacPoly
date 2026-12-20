import Foundation
import zlib

private struct EXRCursor {
    let data: UnsafeRawBufferPointer
    var index = 0

    mutating func take(_ count: Int) throws -> UnsafeRawBufferPointer {
        guard count >= 0, index <= data.count - count else { throw EXRFilmError("Truncated record.") }
        let start = index
        index += count
        return UnsafeRawBufferPointer(rebasing: data[start..<index])
    }

    mutating func word<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let bytes = try take(MemoryLayout<T>.size)
        return T(littleEndian: bytes.loadUnaligned(as: type))
    }

    mutating func label() throws -> String {
        let start = index
        while index < data.count, index-start <= 255, data[index] != 0 { index += 1 }
        guard index < data.count, index-start <= 255,
              let value = String(bytes: data[start..<index], encoding: .utf8) else {
            throw EXRFilmError("Invalid name or missing terminator.")
        }
        index += 1
        return value
    }
}

private final class EXRDestination {
    let channel: FilmChannel
    var ints = [UInt32]()
    var halves = [Float16]()
    var floats = [Float]()

    init(_ channel: FilmChannel, count: Int) {
        self.channel = channel
        switch channel.code {
        case 0: ints = .init(repeating: 0, count: count)
        case 1: halves = .init(repeating: 0, count: count)
        default: floats = .init(repeating: 0, count: count)
        }
    }

    func copy(from source: UnsafeRawPointer, row: Int, width: Int) {
        let length = width * channel.size
        func fill(_ destination: UnsafeMutableRawBufferPointer) {
            destination.baseAddress!.advanced(by: row * length).copyMemory(from: source, byteCount: length)
        }
        switch channel.code {
        case 0: ints.withUnsafeMutableBytes(fill)
        case 1: halves.withUnsafeMutableBytes(fill)
        default: floats.withUnsafeMutableBytes(fill)
        }
    }

    var plane: FilmPlane {
        switch channel.code {
        case 0: .uint(ints)
        case 1: .half(halves)
        default: .float(floats)
        }
    }
}

/// Flat, single-part scanline OpenEXR. Native UINT/HALF/FLOAT support, no
/// display transform. A selected channel crop avoids decoding an entire 8K film.
public enum EXRFilmReader {
    public static func read(from url: URL, channels: Set<String>? = nil, region: FilmRegion? = nil,
                            maxBytes: Int = 2_147_483_648) throws -> LinearFilm {
        guard url.isFileURL, maxBytes > 0,
              let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 65 * 1024 * 1024 * 1024 else { throw EXRFilmError("Invalid or oversized film.") }
        let file = try Data(contentsOf: url, options: .alwaysMapped)
        return try file.withUnsafeBytes { data in
            var cursor = EXRCursor(data: data)
            guard try cursor.word(UInt32.self) == 20000630,
                  try cursor.word(UInt32.self) & ~UInt32(0x400) == 2 else {
                throw EXRFilmError("Expected a flat single-part scanline EXR version 2 file.")
            }
            var attributes = [String: String]()
            var names = Set<String>()
            var descriptors: UnsafeRawBufferPointer?
            var compression: UInt8?
            var width = 0, height = 0, minY = 0
            while true {
                let name = try cursor.label()
                if name.isEmpty { break }
                let type = try cursor.label()
                let count = try Int(cursor.word(UInt32.self))
                let value = try cursor.take(count)
                guard cursor.index <= 33_554_432, names.count < 2048, names.insert(name).inserted else {
                    throw EXRFilmError("Duplicate or oversized attributes.")
                }
                switch (name, type) {
                case ("channels", "chlist"): descriptors = value
                case ("compression", "compression") where count == 1: compression = value[0]
                case ("dataWindow", "box2i") where count == 16:
                    var box = EXRCursor(data: value)
                    let minX = try Int(box.word(Int32.self))
                    minY = try Int(box.word(Int32.self))
                    width = try Int(box.word(Int32.self)) - minX + 1
                    height = try Int(box.word(Int32.self)) - minY + 1
                case (_, "string"):
                    if let text = String(bytes: value, encoding: .utf8) { attributes[name] = text }
                default: break
                }
            }
            guard let descriptors, let compression, [0,2,3].contains(compression),
                  (1...32768).contains(width), (1...32768).contains(height) else {
                throw EXRFilmError("Only uncompressed, ZIPS or ZIP scanline films up to 32768 are supported.")
            }
            let crop = region ?? FilmRegion(x: 0, y: 0, width: width, height: height)
            guard crop.fits(width, height) else { throw EXRFilmError("Crop lies outside the data window.") }

            var list = EXRCursor(data: descriptors)
            var allNames = Set<String>()
            var rowBytes = 0, allocation = 0
            var selected = [FilmChannel]()
            while true {
                let name = try list.label()
                if name.isEmpty { break }
                let code = try list.word(UInt32.self)
                _ = try list.take(4)
                guard allNames.count < 1024, allNames.insert(name).inserted, code <= 2,
                      try list.word(UInt32.self) == 1, try list.word(UInt32.self) == 1 else {
                    throw EXRFilmError("Unsupported channel precision, duplicate name or subsampling.")
                }
                let descriptor = FilmChannel(name: name, code: code, offset: rowBytes)
                rowBytes += descriptor.size * width
                if channels?.contains(name) ?? true {
                    selected.append(descriptor)
                    allocation += descriptor.size * crop.width * crop.height
                }
            }
            guard list.index == descriptors.count, !selected.isEmpty, channels?.count ?? selected.count == selected.count else {
                throw EXRFilmError("Missing or malformed channels.")
            }
            let rows = compression == 3 ? 16 : 1
            let scratch = compression == 0 ? 0 : 2 * rows * rowBytes
            guard allocation + scratch <= maxBytes else {
                throw EXRFilmError("Film exceeds the read budget. Select fewer channels or a smaller crop.")
            }
            let blocks = (height + rows - 1) / rows
            let minimumOffset = cursor.index + 8 * blocks
            var records = [(offset: Int, size: Int, y: Int, lines: Int)]()
            for i in 0..<blocks {
                guard let offset = try Int(exactly: cursor.word(UInt64.self)), offset >= minimumOffset,
                      offset <= data.count - 8 else { throw EXRFilmError("Bad scanline offset.") }
                var info = EXRCursor(data: data, index: offset)
                let y = try Int(info.word(Int32.self)) - minY
                let size = try Int(info.word(UInt32.self))
                let lines = min(rows, height - y)
                guard y == i * rows, size > 0, size <= data.count - info.index,
                      size <= rowBytes * lines, compression != 0 || size == rowBytes * lines else {
                    throw EXRFilmError("Invalid scanline record.")
                }
                records.append((info.index, size, y, lines))
            }
            var previousEnd = minimumOffset
            for record in records.sorted(by: { $0.offset < $1.offset }) {
                guard record.offset - 8 >= previousEnd else { throw EXRFilmError("Overlapping scanline records.") }
                previousEnd = record.offset + record.size
            }
            let destinations = selected.map { EXRDestination($0, count: crop.width * crop.height) }
            for block in records where block.y < crop.y + crop.height && block.y + block.lines > crop.y {
                func scatter(_ source: UnsafeRawPointer) {
                    for y in max(crop.y, block.y)..<min(crop.y + crop.height, block.y + block.lines) {
                        let row = source.advanced(by: (y-block.y) * rowBytes)
                        for entry in destinations {
                            let offset = entry.channel.offset + entry.channel.size * crop.x
                            entry.copy(from: row.advanced(by: offset), row: y - crop.y, width: crop.width)
                        }
                    }
                }
                let start = data.baseAddress!.advanced(by: block.offset)
                let size = rowBytes * block.lines
                if block.size == size { scatter(start) }
                else {
                    let raw = try inflateZIP(start, count: block.size, size: size)
                    raw.withUnsafeBytes { scatter($0.baseAddress!) }
                }
            }
            let planes = Dictionary(uniqueKeysWithValues: destinations.map { ($0.channel.name, $0.plane) })
            return LinearFilm(width: crop.width, height: crop.height, channels: planes, metadata: attributes)
        }
    }

    /// OpenEXR ZIP stores shuffled even/odd bytes after a biased delta filter.
    private static func inflateZIP(_ source: UnsafeRawPointer, count: Int, size: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: size)
        var length = uLongf(size)
        let result = bytes.withUnsafeMutableBufferPointer { output in
            uncompress(output.baseAddress, &length, source.assumingMemoryBound(to: UInt8.self), uLong(count))
        }
        guard result == Z_OK, length == size else { throw EXRFilmError("Corrupt ZIP scanline payload.") }
        var output = [UInt8](repeating: 0, count: size)
        let mid = (size+1) / 2
        for i in bytes.indices {
            if i > 0 { bytes[i] = bytes[i-1] &+ bytes[i] &- 128 }
            output[i < mid ? 2*i : 2*(i-mid)+1] = bytes[i]
        }
        return output
    }
}
