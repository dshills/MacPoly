import Foundation
import zlib

/// PNG files whose rows are compressed in bands that do not depend on each other. A brush stroke then
/// compresses only the bands it touched, and history keeps only those. Other readers see an ordinary PNG.
enum PaintPNG {
    struct Band: Equatable, Sendable {
        let bytes: Data
        let checksum: UInt32
    }
    struct Layout: Equatable, Sendable {
        let width, height: Int
        var bands: Int { (height + PaintBlock.side - 1) / PaintBlock.side }
        func rows(_ band: Int) -> Int { min(PaintBlock.side, height - band * PaintBlock.side) }
        func rawBytes(_ band: Int) -> Int { rows(band) * (1 + width * 4) }
    }

    /// Tightly packed RGBA8 rows of one band.
    static func band(_ rgba: UnsafePointer<UInt8>, width: Int, rows: Int) -> Band {
        let stride = 1 + width * 4, size = rows * stride
        let scan = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { scan.deallocate() }
        for y in 0..<rows {
            let input = rgba + y * width * 4, row = scan + y * stride
            // The first row stands alone, so that no band needs another one.
            row[0] = y == 0 ? 0 : 2
            if y == 0 { (row + 1).initialize(from: input, count: width * 4); continue }
            let above = input - width * 4
            for i in 0..<width * 4 { row[1 + i] = input[i] &- above[i] }
        }
        var stream = z_stream()
        var status = deflateInit2_(&stream, Z_BEST_SPEED, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                                   Int32(MemoryLayout<z_stream>.size))
        precondition(status == Z_OK, "The settings are fixed and valid.")
        defer { deflateEnd(&stream) }
        var bytes = Data(count: Int(deflateBound(&stream, uLong(size))) + 64)
        stream.next_in = scan
        stream.avail_in = UInt32(size)
        status = bytes.withUnsafeMutableBytes { raw in
            stream.next_out = raw.bindMemory(to: UInt8.self).baseAddress
            stream.avail_out = UInt32(raw.count)
            return deflate(&stream, Z_SYNC_FLUSH)
        }
        precondition(status == Z_OK && stream.avail_in == 0, "The buffer has the size that zlib asks for.")
        return Band(bytes: Data(bytes.prefix(Int(stream.total_out))), checksum: UInt32(adler32(1, scan, UInt32(size))))
    }

    private static let signature = Data([137, 80, 78, 71, 13, 10, 26, 10])
    /// Private, ancillary and unsafe to copy: checksums of the bands.
    private static let table = "mpTB"

    static func file(_ layout: Layout, bands: [Band]) -> Data {
        var png = signature
        png.reserveCapacity(bands.reduce(256) { $0 + $1.bytes.count + 16 })
        func number(_ n: UInt32) -> Data { withUnsafeBytes(of: n.bigEndian) { Data($0) } }
        func chunk(_ name: String, _ data: Data) {
            png.append(number(UInt32(data.count)))
            let start = png.count
            png.append(contentsOf: name.utf8)
            png.append(data)
            let checksum = png.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress! + start, UInt32(data.count + 4)) }
            png.append(number(UInt32(checksum)))
        }
        chunk("IHDR", number(UInt32(layout.width)) + number(UInt32(layout.height)) + Data([8, 6, 0, 0, 0]))
        chunk("sRGB", Data([0]))
        chunk(table, bands.reduce(into: Data()) { $0.append(number($1.checksum)) })
        chunk("IDAT", Data([0x78, 0x01]))
        var checksum: uLong = 1
        for (i, band) in bands.enumerated() {
            chunk("IDAT", band.bytes)
            checksum = adler32_combine(checksum, uLong(band.checksum), layout.rawBytes(i))
        }
        chunk("IDAT", Data([3, 0]) + number(UInt32(checksum)))
        chunk("IEND", Data())
        return png
    }

    /// Nil for a file that this encoder did not write.
    static func parse(_ png: Data) -> (layout: Layout, bands: [Band])? {
        let data = png.startIndex == 0 ? png : Data(png)
        guard data.prefix(8) == signature else { return nil }
        func number(_ i: Int) -> Int { Int(data.withUnsafeBytes { UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: i, as: UInt32.self)) }) }
        var layout: Layout?, sums: [UInt32]?, parts: [Data] = []
        var at = 8
        while at + 12 <= data.count {
            let size = number(at)
            guard at + 12 + size <= data.count else { return nil }
            let body = at + 8..<at + 8 + size
            switch String(decoding: data[at + 4..<at + 8], as: UTF8.self) {
            case "IHDR": guard size == 13 else { return nil }; layout = Layout(width: number(at + 8), height: number(at + 12))
            case table: guard size % 4 == 0 else { return nil }; sums = stride(from: at + 8, to: at + 8 + size, by: 4).map { UInt32(number($0)) }
            case "IDAT": parts.append(data.subdata(in: body))
            default: break
            }
            at += 12 + size
        }
        guard let layout, let sums, layout.height > 0, layout.width > 0, sums.count == layout.bands, parts.count == sums.count + 2 else { return nil }
        return (layout, zip(parts.dropFirst().dropLast(), sums).map { Band(bytes: $0, checksum: $1) })
    }

    /// The difference between two versions of one image. Holds changed bands when it can.
    struct Patch: Sendable {
        private enum Content: Sendable {
            case bands([Int: (old: Band, new: Band)])
            case whole(old: Data, new: Data)
        }
        private let content: Content
        let oldHash, newHash: String

        init(old: ImageResource, new: ImageResource) {
            oldHash = old.sha256
            newHash = new.sha256
            if let a = PaintPNG.parse(old.encodedBytes), let b = PaintPNG.parse(new.encodedBytes), a.layout == b.layout,
               // Another program can write the same chunks around other bytes. Such a file is kept whole.
               PaintPNG.file(a.layout, bands: a.bands) == old.encodedBytes, PaintPNG.file(b.layout, bands: b.bands) == new.encodedBytes {
                var changed: [Int: (old: Band, new: Band)] = [:]
                for i in a.bands.indices where a.bands[i] != b.bands[i] { changed[i] = (a.bands[i], b.bands[i]) }
                content = .bands(changed)
            } else {
                content = .whole(old: old.encodedBytes, new: new.encodedBytes)
            }
        }

        var estimatedBytes: Int {
            switch content {
            case .bands(let changed): changed.values.reduce(256) { $0 + 64 + $1.old.bytes.count + $1.new.bytes.count }
            case .whole(let old, let new): 256 + old.count + new.count
            }
        }

        func applying(to image: ImageResource, forward: Bool) throws -> ImageResource {
            let changed = PolyCoreError.invalidOperation("The painted map changed since this step. Nothing was undone.")
            guard image.sha256 == (forward ? oldHash : newHash) else { throw changed }
            var made = image
            switch content {
            case .whole(let old, let new): made.encodedBytes = forward ? new : old
            case .bands(let list):
                guard var (layout, bands) = PaintPNG.parse(image.encodedBytes) else { throw changed }
                for (i, pair) in list { bands[i] = forward ? pair.new : pair.old }
                made.encodedBytes = PaintPNG.file(layout, bands: bands)
            }
            made.sha256 = ImageResource.computeSHA256Hex(made.encodedBytes)
            guard made.sha256 == (forward ? newHash : oldHash) else { throw changed }
            return made
        }
    }
}
