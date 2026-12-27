import XCTest
import Foundation
import zlib
import PolyMetal

final class FilmTests: XCTestCase {
    private func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("layers.exr")
    }

    func testTiledFilmChannelPrecisionAndBoundedCrop() throws {
        let url = try temporary()
        let output = try EXRFilmWriter(url: url, width: 5, height: 3, metadata: ["artist": "Δ"])
        let name = "AdditionalLayer.LongDottedLayerIdentifier.Combined.R"
        let values: [Float] = [-0.0, Float.leastNonzeroMagnitude, -1.25, Float(1).nextUp, 1024.5]
        for y in [0,2] {
            for x in [0,3] {
                let w = min(3,5-x), h = min(2,3-y)
                var tile = FilmTile(width: w, height: h)
                var rgba = [Float](), ids = [UInt32]()
                for row in y..<(y+h) {
                    for column in x..<(x+w) {
                        rgba.append(values[column])
                        ids.append(UInt32.max - UInt32(5 * row + column))
                    }
                }
                tile.channels["Layer.Depth.Z"] = .float(rgba)
                tile.channels[name] = .half(rgba.map { Float16($0) })
                tile.channels["Layer.ObjectID.ID"] = .uint(ids)
                try output.append(x: x, y: y, tile: tile)
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try output.finish()
        let film = try EXRFilmReader.read(from: url)
        XCTAssertEqual(film.metadata["artist"], "Δ")
        guard case .float(let floats) = film.channels["Layer.Depth.Z"],
              case .half(let halves) = film.channels[name] else { return XCTFail("Channel precision changed") }
        for i in 0..<15 {
            XCTAssertEqual(floats[i].bitPattern, values[i % 5].bitPattern)
            XCTAssertEqual(halves[i].bitPattern, Float16(values[i % 5]).bitPattern)
        }
        let crop = try EXRFilmReader.read(from: url, channels: ["Layer.ObjectID.ID"],
                                          region: .init(x: 3, y: 1, width: 2, height: 2), maxBytes: 16)
        let expected: [UInt32] = [8,9,13,14].map { UInt32.max - UInt32($0) }
        XCTAssertEqual(crop.channels["Layer.ObjectID.ID"], FilmPlane.uint(expected))
        XCTAssertThrowsError(try EXRFilmReader.read(from: url, maxBytes: 16))
        XCTAssertThrowsError(try EXRFilmReader.read(from: url, channels: ["Unknown"]))
        XCTAssertThrowsError(try EXRFilmReader.read(from: url, region: .init(x: .max, y: 0, width: 2, height: 2)))
    }

    func testOddStrideAndMixedBandsMatchWholeFilmBytes() throws {
        let url = try temporary()
        let width = 1025, height = 211
        // Ten bytes per pixel forces unaligned scanline headers. Include
        // noncanonical NaN payloads and signed zeros in the raw bit patterns.
        func tile(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> FilmTile {
            let ids = (0..<(w * h)).map { UInt32((y + $0 / w) * width + x + $0 % w) }
            return FilmTile(width: w, height: h, channels: [
                "A": .half(ids.map { Float16(bitPattern: UInt16(truncatingIfNeeded: $0)) }),
                "ID": .uint(ids),
                "Z": .float(ids.map { Float(bitPattern: 0x7fc00000 | $0) })
            ])
        }
        try EXRFilmWriter.write(tile(0, 0, width, height), to: url)
        let expected = try Data(contentsOf: url)
        let writer = try EXRFilmWriter(url: url, width: width, height: height)
        for (y, rows) in [(0, 56), (56, 52)] {
            try writer.append(x: 0, y: y, tile: tile(0, y, 512, rows))
            try writer.append(x: 512, y: y, tile: tile(512, y, width - 512, rows))
        }
        // This band crosses the 1 MiB rolling buffer boundary.
        try writer.append(x: 0, y: 108, tile: tile(0, 108, width, height - 108))
        try writer.finish()
        XCTAssertEqual(try Data(contentsOf: url), expected)
        let film = try EXRFilmReader.read(from: url)
        guard case .float(let depth) = film.channels["Z"],
              case .half(let alpha) = film.channels["A"] else { return XCTFail("Missing channels") }
        XCTAssertEqual(depth.last?.bitPattern, 0x7fc00000 | UInt32(width * height - 1))
        XCTAssertEqual(alpha[32768].bitPattern, 0x8000)
    }

    func testOversizedBandFallsBackToDirectOutputThenResumesBatching() throws {
        let url = try temporary()
        let width = 32768, rows = 512
        let writer = try EXRFilmWriter(url: url, width: width, height: rows + 1)
        // The scanline headers push this band just beyond the scratch limit.
        for x in stride(from: 0, to: width, by: 1024) {
            let tile = FilmTile(width: 1024, height: rows, channels: [
                "ID": .uint(Array(repeating: UInt32(x), count: 1024 * rows))
            ])
            try writer.append(x: x, y: 0, tile: tile)
        }
        let last = FilmTile(width: width, height: 1, channels: ["ID": .uint(Array(repeating: .max, count: width))])
        try writer.append(x: 0, y: rows, tile: last)
        try writer.finish()
        let crop = try EXRFilmReader.read(from: url, region: .init(x: 1023, y: rows - 1, width: 2, height: 2),
                                          maxBytes: 16)
        XCTAssertEqual(crop.channels["ID"], .uint([0, 1024, .max, .max]))
    }

    func testGapsPrecisionChangesAndCancellationNeverPublishPartialFilm() throws {
        let url = try temporary()
        let original = Data([0,1,2,3,4])
        try original.write(to: url)
        for action in 0..<4 {
            let output = try EXRFilmWriter(url: url, width: 2, height: 1)
            var tile = FilmTile(width: 1, height: 1, channels: ["R": .half([1])])
            try output.append(x: 0, y: 0, tile: tile)
            switch action {
            case 0: output.cancel()
            case 1: XCTAssertThrowsError(try output.finish())
            case 2: XCTAssertThrowsError(try output.append(x: 0, y: 0, tile: tile))
            default:
                tile.channels["R"] = .float([1])
                XCTAssertThrowsError(try output.append(x: 1, y: 0, tile: tile))
            }
            XCTAssertThrowsError(try output.finish())
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertEqual(files, ["layers.exr"])
    }

    func testMalformedOffsetsTruncatedRecordsAndInvalidMetadata() throws {
        let url = try temporary()
        let film = FilmTile(width: 2, height: 1, channels: ["R": .float([1,2])])
        try EXRFilmWriter.write(film, to: url)
        let bytes = try Data(contentsOf: url)
        for length in [0, 1, 4, 12, bytes.count-8, bytes.count-1] {
            try bytes.prefix(length).write(to: url, options: .atomic)
            XCTAssertThrowsError(try EXRFilmReader.read(from: url))
        }
        var bad = bytes
        bad.replaceSubrange(bytes.count-24..<bytes.count-16, with: Data(repeating: 255, count: 8))
        try bad.write(to: url)
        XCTAssertThrowsError(try EXRFilmReader.read(from: url))
        var invalid = film
        invalid.metadata["channels"] = "conflict"
        XCTAssertThrowsError(try EXRFilmWriter.write(invalid, to: url))
        invalid = film
        invalid.channels["broken\u{0}name"] = .float([1,2])
        XCTAssertThrowsError(try EXRFilmWriter.write(invalid, to: url))
    }

    func testMatteManifestUsesExactUIntAndStandardObjectHash() throws {
        let codes: [UInt32] = [0,0xffffffff]
        let values = [SIMD4<Float>](repeating: .one, count: codes.count)
        let tile = PathTraceTile(x: 0, y: 0, width: 2, height: 1, beauty: values, albedo: values,
            normal: values, depth: [0,1], rgba8: [], passes: ["ObjectID": codes.map { SIMD4(Float(bitPattern: $0),0,0,0) }])
        let names = FilmMatteManifest(objects: [.max: "Cube"], materials: [:])
        let film = tile.film(layer: "Front", mattes: names)
        XCTAssertEqual(film.channels["Front.ObjectID.ID"], .uint(codes))
        guard case .float(let mist) = film.channels["Front.Mist.Z"] else { return XCTFail("Missing mist pass") }
        XCTAssertEqual(mist[0], 0)
        XCTAssertEqual(mist[1], 0.03921056, accuracy: 1e-6)
        XCTAssertEqual(film.metadata["cryptomatte/cf3329c/manifest"], "{\"Cube\":\"a8fce865\"}")
        XCTAssertEqual(film.channels["Front.CryptoObject00.R"], .float([0,Float(bitPattern: 0xa8fce865)]))
        XCTAssertEqual(film.channels["Front.CryptoObject00.G"], .float([0,1]))
    }

    func testConcurrentZIPAndZIPSReadWithCropAndTightBudget() throws {
        // Encode multi-block OpenEXR scanline files using both ZIPS (2, 1 row/block) and ZIP (3, 16 rows/block),
        // then verify full reads, cropped reads, and tight maxBytes scratch budget enforcement.
        func deflateEXR(_ raw: [UInt8]) throws -> Data {
            let n = raw.count
            var shuffled = [UInt8](repeating: 0, count: n)
            let mid = (n + 1) / 2
            for i in 0..<n {
                if i & 1 == 0 { shuffled[i >> 1] = raw[i] }
                else { shuffled[mid + (i >> 1)] = raw[i] }
            }
            var delta = shuffled
            for i in stride(from: n - 1, through: 1, by: -1) {
                delta[i] = shuffled[i] &- shuffled[i - 1] &+ 128
            }
            var outLen = compressBound(uLong(n))
            var out = [UInt8](repeating: 0, count: Int(outLen))
            let rc = out.withUnsafeMutableBufferPointer { dst in
                delta.withUnsafeBufferPointer { src in
                    compress2(dst.baseAddress, &outLen, src.baseAddress, uLong(n), Z_DEFAULT_COMPRESSION)
                }
            }
            XCTAssertEqual(rc, Z_OK)
            return Data(out.prefix(Int(outLen)))
        }

        func appendLE<T: FixedWidthInteger>(_ v: T, to data: inout Data) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        func appendAttr(_ name: String, _ type: String, _ payload: Data, to data: inout Data) {
            data.append(contentsOf: name.utf8); data.append(0)
            data.append(contentsOf: type.utf8); data.append(0)
            appendLE(UInt32(payload.count), to: &data)
            data.append(payload)
        }

        let width = 37, height = 70 // 5 ZIP blocks (16 rows each) / 70 ZIPS blocks (1 row each)
        var rFloats = [Float](), gHalves = [Float16](), idUInts = [UInt32]()
        rFloats.reserveCapacity(width * height)
        gHalves.reserveCapacity(width * height)
        idUInts.reserveCapacity(width * height)
        for y in 0..<height {
            for x in 0..<width {
                rFloats.append(Float(y * 100 + x) * 0.25)
                gHalves.append(Float16(Float((x + y * 3) % 251) * 0.5))
                idUInts.append(UInt32(y * 1000 + x))
            }
        }

        for compression: UInt8 in [2, 3] {
            let blockRows = compression == 3 ? 16 : 1
            let url = try temporary()
            var header = Data()
            appendLE(UInt32(20000630), to: &header)
            appendLE(UInt32(2), to: &header)
            // Channels sorted alphabetically: G (half=1), ID (uint=0), R (float=2)
            var chlist = Data()
            for (cname, code) in [("G", UInt32(1)), ("ID", UInt32(0)), ("R", UInt32(2))] {
                chlist.append(contentsOf: cname.utf8); chlist.append(0)
                appendLE(code, to: &chlist)
                chlist.append(contentsOf: [0, 0, 0, 0])
                appendLE(UInt32(1), to: &chlist)
                appendLE(UInt32(1), to: &chlist)
            }
            chlist.append(0)
            appendAttr("channels", "chlist", chlist, to: &header)
            appendAttr("compression", "compression", Data([compression]), to: &header)
            var box = Data()
            for v: Int32 in [0, 0, Int32(width - 1), Int32(height - 1)] { appendLE(v, to: &box) }
            appendAttr("dataWindow", "box2i", box, to: &header)
            appendAttr("displayWindow", "box2i", box, to: &header)
            appendAttr("lineOrder", "lineOrder", Data([0]), to: &header)
            header.append(0)

            let numBlocks = (height + blockRows - 1) / blockRows
            var payloads = [Data]()
            let rowBytes = width * (2 + 4 + 4)
            for b in 0..<numBlocks {
                let y0 = b * blockRows
                let lines = min(blockRows, height - y0)
                var raw = [UInt8]()
                raw.reserveCapacity(lines * rowBytes)
                for y in y0..<(y0 + lines) {
                    let rowStart = y * width
                    for x in 0..<width {
                        var h = gHalves[rowStart + x].bitPattern.littleEndian
                        withUnsafeBytes(of: &h) { raw.append(contentsOf: $0) }
                    }
                    for x in 0..<width {
                        var u = idUInts[rowStart + x].littleEndian
                        withUnsafeBytes(of: &u) { raw.append(contentsOf: $0) }
                    }
                    for x in 0..<width {
                        var f = rFloats[rowStart + x].bitPattern.littleEndian
                        withUnsafeBytes(of: &f) { raw.append(contentsOf: $0) }
                    }
                }
                let compressed = try deflateEXR(raw)
                let chosen = compressed.count < raw.count ? compressed : Data(raw)
                var rec = Data()
                appendLE(Int32(y0), to: &rec)
                appendLE(UInt32(chosen.count), to: &rec)
                rec.append(chosen)
                payloads.append(rec)
            }
            var offset = UInt64(header.count + numBlocks * 8)
            var fileData = header
            for p in payloads {
                appendLE(offset, to: &fileData)
                offset += UInt64(p.count)
            }
            for p in payloads { fileData.append(p) }
            try fileData.write(to: url, options: .atomic)

            // 1. Full concurrent read
            let full = try EXRFilmReader.read(from: url)
            XCTAssertEqual(full.channels["R"], .float(rFloats))
            XCTAssertEqual(full.channels["G"], .half(gHalves))
            XCTAssertEqual(full.channels["ID"], .uint(idUInts))

            // 2. Cropped read spanning multiple blocks under tight maxBytes (fits only 1 worker scratch pair)
            let crop = FilmRegion(x: 5, y: 12, width: 19, height: 41)
            let cropAlloc = crop.width * crop.height * (2 + 4 + 4)
            let singleScratch = 2 * blockRows * rowBytes
            XCTAssertThrowsError(try EXRFilmReader.read(from: url, region: crop, maxBytes: cropAlloc + singleScratch - 1))
            let parallel = try EXRFilmReader.read(from: url, region: crop, maxBytes: cropAlloc + 2 * singleScratch)
            let tight = try EXRFilmReader.read(from: url, region: crop, maxBytes: cropAlloc + singleScratch)
            var expR = [Float](), expG = [Float16](), expID = [UInt32]()
            for y in crop.y..<(crop.y + crop.height) {
                for x in crop.x..<(crop.x + crop.width) {
                    let i = y * width + x
                    expR.append(rFloats[i]); expG.append(gHalves[i]); expID.append(idUInts[i])
                }
            }
            XCTAssertEqual(parallel, tight)
            XCTAssertEqual(tight.channels["R"], .float(expR))
            XCTAssertEqual(tight.channels["G"], .half(expG))
            XCTAssertEqual(tight.channels["ID"], .uint(expID))
        }
    }
}
