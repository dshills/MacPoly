import Foundation
import os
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

/// Owns a raw pixel buffer so concurrent workers can scatter disjoint rows safely without Swift Array exclusivity races.
private final class EXRDestination: @unchecked Sendable {
    let channel: FilmChannel
    let count: Int
    let byteCount: Int
    private let buffer: UnsafeMutableRawPointer?

    init(_ channel: FilmChannel, count: Int) {
        self.channel = channel
        self.count = count
        self.byteCount = count * channel.size
        if byteCount > 0 {
            let ptr = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: max(4, channel.size))
            ptr.initializeMemory(as: UInt8.self, repeating: 0, count: byteCount)
            self.buffer = ptr
        } else {
            self.buffer = nil
        }
    }

    deinit {
        buffer?.deallocate()
    }

    func copy(from source: UnsafeRawPointer, row: Int, width: Int) {
        guard let buffer else { return }
        let length = width * channel.size
        buffer.advanced(by: row * length).copyMemory(from: source, byteCount: length)
    }

    var plane: FilmPlane {
        switch channel.code {
        case 0:
            guard let buffer, count > 0 else { return .uint([]) }
            let typed = buffer.assumingMemoryBound(to: UInt32.self)
            return .uint(Array(UnsafeBufferPointer(start: typed, count: count)))
        case 1:
            guard let buffer, count > 0 else { return .half([]) }
            let typed = buffer.assumingMemoryBound(to: Float16.self)
            return .half(Array(UnsafeBufferPointer(start: typed, count: count)))
        default:
            guard let buffer, count > 0 else { return .float([]) }
            let typed = buffer.assumingMemoryBound(to: Float.self)
            return .float(Array(UnsafeBufferPointer(start: typed, count: count)))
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
            let activeBlocks = records.filter { $0.y < crop.y + crop.height && $0.y + $0.lines > crop.y }
            let baseAddr = data.baseAddress!

            func scatterBlock(_ source: UnsafeRawPointer, block: (offset: Int, size: Int, y: Int, lines: Int)) {
                let y0 = max(crop.y, block.y)
                let y1 = min(crop.y + crop.height, block.y + block.lines)
                for y in y0..<y1 {
                    let row = source.advanced(by: (y - block.y) * rowBytes)
                    for entry in destinations {
                        let offset = entry.channel.offset + entry.channel.size * crop.x
                        entry.copy(from: row.advanced(by: offset), row: y - crop.y, width: crop.width)
                    }
                }
            }

            let maxCPUWorkers = max(1, ProcessInfo.processInfo.activeProcessorCount)
            let singleScratch = compression == 0 ? 0 : 2 * rows * rowBytes
            let budgetWorkers: Int
            if singleScratch == 0 {
                budgetWorkers = 1
            } else {
                let remainingForScratch = maxBytes - allocation
                budgetWorkers = max(1, remainingForScratch / singleScratch)
            }
            let workers = min(activeBlocks.count, maxCPUWorkers, budgetWorkers)

            if workers >= 2 && activeBlocks.count >= 4 && compression != 0 {
                let maxBlockBytes = rows * rowBytes
                let errorState = OSAllocatedUnfairLock<(any Error)?>(uncheckedState: nil)
                DispatchQueue.concurrentPerform(iterations: workers) { w in
                    let tmpIn = UnsafeMutablePointer<UInt8>.allocate(capacity: maxBlockBytes)
                    let tmpOut = UnsafeMutablePointer<UInt8>.allocate(capacity: maxBlockBytes)
                    defer { tmpIn.deallocate(); tmpOut.deallocate() }
                    var idx = w
                    while idx < activeBlocks.count {
                        if errorState.withLockUnchecked({ $0 != nil }) { return }
                        let block = activeBlocks[idx]
                        idx += workers
                        let start = baseAddr.advanced(by: block.offset)
                        let size = rowBytes * block.lines
                        if block.size == size {
                            scatterBlock(start, block: block)
                        } else {
                            do {
                                try Self.inflateZIP(start, count: block.size, size: size, compressedBuf: tmpIn, outputBuf: tmpOut)
                                scatterBlock(UnsafeRawPointer(tmpOut), block: block)
                            } catch {
                                errorState.withLockUnchecked { if $0 == nil { $0 = error } }
                                return
                            }
                        }
                    }
                }
                if let firstError = errorState.withLockUnchecked({ $0 }) { throw firstError }
            } else {
                let maxBlockBytes = compression == 0 ? 0 : rows * rowBytes
                let tmpIn = maxBlockBytes > 0 ? UnsafeMutablePointer<UInt8>.allocate(capacity: maxBlockBytes) : nil
                let tmpOut = maxBlockBytes > 0 ? UnsafeMutablePointer<UInt8>.allocate(capacity: maxBlockBytes) : nil
                defer { tmpIn?.deallocate(); tmpOut?.deallocate() }
                for block in activeBlocks {
                    let start = baseAddr.advanced(by: block.offset)
                    let size = rowBytes * block.lines
                    if block.size == size {
                        scatterBlock(start, block: block)
                    } else {
                        try Self.inflateZIP(start, count: block.size, size: size, compressedBuf: tmpIn!, outputBuf: tmpOut!)
                        scatterBlock(UnsafeRawPointer(tmpOut!), block: block)
                    }
                }
            }
            let planes = Dictionary(uniqueKeysWithValues: destinations.map { ($0.channel.name, $0.plane) })
            return LinearFilm(width: crop.width, height: crop.height, channels: planes, metadata: attributes)
        }
    }

    /// OpenEXR ZIP stores shuffled even/odd bytes after a biased delta filter.
    private static func inflateZIP(
        _ source: UnsafeRawPointer,
        count: Int,
        size: Int,
        compressedBuf bytes: UnsafeMutablePointer<UInt8>,
        outputBuf output: UnsafeMutablePointer<UInt8>
    ) throws {
        var length = uLongf(size)
        let result = uncompress(bytes, &length, source.assumingMemoryBound(to: UInt8.self), uLong(count))
        guard result == Z_OK, length == size else { throw EXRFilmError("Corrupt ZIP scanline payload.") }
        if size == 0 { return }
        // In-place prefix delta decode then de-interleave even/odd halves directly via raw pointers.
        var prev = bytes[0]
        let mid = (size + 1) >> 1
        output[0] = prev
        for i in 1..<mid {
            prev = prev &+ bytes[i] &- 128
            output[i &<< 1] = prev
        }
        var outIdx = 1
        for i in mid..<size {
            prev = prev &+ bytes[i] &- 128
            output[outIdx] = prev
            outIdx &+= 2
        }
    }
}
