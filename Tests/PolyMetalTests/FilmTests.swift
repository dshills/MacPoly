import XCTest
import Foundation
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
}
