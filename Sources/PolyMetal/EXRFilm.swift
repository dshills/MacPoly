import Darwin
import Foundation

public struct EXRFilmError: Error, LocalizedError, Sendable {
    public let errorDescription: String?
    init(_ reason: String) { errorDescription = "OpenEXR. " + reason }
}

struct FilmChannel {
    let name: String
    let code: UInt32
    let offset: Int
    var size: Int { code == 1 ? 2 : 4 }
}

private extension Data {
    mutating func word<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func label(_ text: String) throws {
        guard (1...255).contains(text.utf8.count), !text.utf8.contains(0) else {
            throw EXRFilmError("Names must contain 1–255 nonzero UTF-8 bytes.")
        }
        append(contentsOf: text.utf8)
        append(0)
    }

    mutating func attribute(_ key: String, _ kind: String, _ value: Data) throws {
        guard value.count <= 16_777_216 else { throw EXRFilmError("Oversized attribute \(key).") }
        try label(key)
        try label(kind)
        word(UInt32(value.count))
        append(value)
        guard count <= 33_554_432 else { throw EXRFilmError("Header exceeds 32 MiB.") }
    }
}

/// Single-part scanline output. Arbitrary named layers share one linear film.
/// Tiles arrive in row-major bands, with equal heights within each band.
/// Each channel segment goes directly to its final on-disk scanline offset.
public final class EXRFilmWriter {
    private let destination, staging: URL
    private let width, height: Int
    private let metadata: [String: String]
    private var description: [FilmChannel] = []
    private var tileMetadata: [String: String] = [:]
    private var file: FileHandle?
    private var rowOffset = 0, rowStride = 0, nextX = 0, nextY = 0, bandHeight = 0
    private var finished = false

    public init(url: URL, width: Int, height: Int, metadata: [String: String] = [:]) throws {
        guard url.isFileURL, (1...32768).contains(width), (1...32768).contains(height) else {
            throw EXRFilmError("Supply a local destination and dimensions up to 32768.")
        }
        destination = url
        staging = url.deletingLastPathComponent().appendingPathComponent(".film-" + UUID().uuidString + ".tmp")
        self.width = width
        self.height = height
        self.metadata = metadata
        let descriptor = Darwin.open(staging.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    deinit { if !finished { cancel() } }

    public func cancel() {
        try? file?.close()
        file = nil
        if !finished { try? FileManager.default.removeItem(at: staging) }
    }

    public static func write(_ film: LinearFilm, to url: URL) throws {
        let output = try Self(url: url, width: film.width, height: film.height)
        try output.append(x: 0, y: 0, tile: film)
        try output.finish()
    }

    private func prepare(_ tile: FilmTile, file: FileHandle) throws {
        guard (1...1024).contains(tile.channels.count) else { throw EXRFilmError("Supply 1–1024 channels.") }
        var channels = Data()
        var pixelBytes = 0
        for name in tile.channels.keys.sorted() {
            let code = tile.channels[name]!.code
            let descriptor = FilmChannel(name: name, code: code, offset: pixelBytes * width)
            description.append(descriptor)
            pixelBytes += descriptor.size
            try channels.label(name)
            channels.word(code)
            channels.word(UInt32(0)) // pLinear and reserved bytes
            channels.word(UInt32(1))
            channels.word(UInt32(1))
        }
        channels.append(0)
        rowStride = 8 + width * pixelBytes
        guard rowStride * height <= 64 * 1024 * 1024 * 1024 else {
            throw EXRFilmError("The uncompressed payload exceeds the 64 GiB output budget.")
        }
        tileMetadata = tile.metadata
        var attributes = ["macpoly/workingSpace": "Linear Rec.709", "macpoly/alpha": "premultiplied"]
        attributes.merge(metadata) { _, new in new }
        attributes.merge(tile.metadata) { _, new in new }
        let reserved: Set<String> = ["channels","compression","dataWindow","displayWindow","lineOrder","pixelAspectRatio",
            "screenWindowCenter","screenWindowWidth","chromaticities","tiles","chunkCount","type","name","version"]
        guard attributes.count <= 1024, reserved.isDisjoint(with: attributes.keys) else {
            throw EXRFilmError("Reserved or excessive attributes.")
        }
        let longNames = description.contains { $0.name.utf8.count > 31 } || attributes.keys.contains { $0.utf8.count > 31 }
        var header = Data()
        header.word(UInt32(20000630))
        header.word(UInt32(longNames ? 0x402 : 2))
        try header.attribute("channels", "chlist", channels)
        try header.attribute("compression", "compression", Data([0]))
        var box = Data()
        for value in [0,0,width-1,height-1] { box.word(UInt32(value)) }
        try header.attribute("dataWindow", "box2i", box)
        try header.attribute("displayWindow", "box2i", box)
        try header.attribute("lineOrder", "lineOrder", Data([0]))
        var one = Data()
        one.word(Float(1).bitPattern)
        try header.attribute("pixelAspectRatio", "float", one)
        try header.attribute("screenWindowCenter", "v2f", Data(count: 8))
        try header.attribute("screenWindowWidth", "float", one)
        if attributes["macpoly/workingSpace"] == "Linear Rec.709" {
            var primaries = Data()
            for value: Float in [0.64,0.33,0.30,0.60,0.15,0.06,0.3127,0.3290] { primaries.word(value.bitPattern) }
            try header.attribute("chromaticities", "chromaticities", primaries)
        }
        for key in attributes.keys.sorted() { try header.attribute(key, "string", Data(attributes[key]!.utf8)) }
        header.append(0)
        rowOffset = header.count + height * 8
        for y in 0..<height { header.word(UInt64(rowOffset + rowStride * y)) }
        try file.write(contentsOf: header)
        try file.truncate(atOffset: UInt64(rowOffset + rowStride * height))
        for y in 0..<height {
            var chunk = UInt64(y) | (UInt64(rowStride-8) << 32)
            try withUnsafeBytes(of: &chunk) {
                try writeBytes($0.baseAddress!, count: 8, offset: rowOffset + y * rowStride, file: file)
            }
        }
    }

    private func writeBytes(_ start: UnsafeRawPointer, count: Int, offset: Int, file: FileHandle) throws {
        var cursor = 0
        while cursor < count {
            let written = Darwin.pwrite(file.fileDescriptor, start.advanced(by: cursor), count-cursor, off_t(offset+cursor))
            if written < 0 && errno == EINTR { continue }
            guard written > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            cursor += written
        }
    }

    public func append(x: Int, y: Int, tile: FilmTile) throws {
        guard let file else { throw EXRFilmError("Output already closed.") }
        do {
            let region = FilmRegion(x: x, y: y, width: tile.width, height: tile.height)
            guard region.fits(width, height), x == nextX, y == nextY,
                  x == 0 || tile.height == bandHeight else {
                throw EXRFilmError("Tiles must cover the film exactly in row-major bands.")
            }
            if description.isEmpty { try prepare(tile, file: file) }
            guard description.count == tile.channels.count, tileMetadata == tile.metadata else {
                throw EXRFilmError("Channel set or metadata changed between tiles.")
            }
            for channel in description {
                guard let plane = tile.channels[channel.name], plane.code == channel.code,
                      plane.count == tile.width * tile.height else {
                    throw EXRFilmError("Wrong size or precision for \(channel.name).")
                }
                let length = tile.width * channel.size
                let start = rowOffset + y * rowStride + 8 + channel.offset + x * channel.size
                try plane.bytes { pixels in
                    for row in 0..<tile.height {
                        try writeBytes(pixels.baseAddress!.advanced(by: row * length), count: length,
                                       offset: start + row * rowStride, file: file)
                    }
                }
            }
            bandHeight = tile.height
            nextX += tile.width
            if nextX == width { nextY += bandHeight; nextX = 0 }
        } catch {
            cancel()
            throw error
        }
    }

    public func finish() throws {
        guard let file else { throw EXRFilmError("Output already closed.") }
        guard nextY == height, nextX == 0 else {
            cancel()
            throw EXRFilmError("Incomplete film. The destination was left unchanged.")
        }
        try file.synchronize()
        try file.close()
        self.file = nil
        guard Darwin.rename(staging.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        finished = true
    }
}
