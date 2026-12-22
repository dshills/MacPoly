import XCTest
import CryptoKit
import PolyCore

final class FilmColorTests: XCTestCase {
    private func configuration() throws -> FilmColorConfiguration {
        var values = [Float]()
        for b in 0...16 {
            for g in 0...16 {
                for r in 0...16 {
                    values.append(contentsOf: [Float(r)/16, Float(g)/16, Float(b)/16])
                }
            }
        }
        let bytes = values.withUnsafeBytes { Data($0) }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let json: [String: Any] = [
            "version": 1, "workingSpace": "Linear Rec.709", "display": "sRGB", "view": "Test", "look": "",
            "configDigest": digest, "dependencyDigests": ["test.cube": digest], "dimension": 17,
            "roles": ["scene_linear": "Linear Rec.709", "data": "Non-Color"], "exposure": 0,
            "cubeDigest": digest, "cube": bytes.base64EncodedString()
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(FilmColorConfiguration.self, from: data)
    }

    func testSignedHDRShaperAndUnassociatedOutput() throws {
        var config = try configuration()
        try config.validate()
        let color = SIMD3<Float>(-0.1, 0.25, 10)
        let mapped = config.displayRGB(color)
        for i in 0..<3 {
            XCTAssertEqual(mapped[i], 0.25 + asinhf(color[i] * 100) / 16, accuracy: 1e-6)
        }
        let input = SIMD4(color, 1)
        let reference = config.displayRGBA8([input], premultiplied: false)
        let half = config.displayRGBA8([input * 0.5], premultiplied: true)
        XCTAssertEqual(Array(half.prefix(3)), Array(reference.prefix(3)))
        XCTAssertEqual(half[3], 128)
        config.exposure = 1
        XCTAssertEqual(config.displayRGB(color * 0.5), mapped)
        XCTAssertEqual(config.metadata["macpoly/ocioLUTSHA256"], config.cubeDigest)
        config.exposure = .infinity
        XCTAssertThrowsError(try config.validate())
    }

    func testInvalidDigestCannotReplacePinnedConfiguration() throws {
        let config = try configuration()
        let encoded = try config.encoded()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try encoded.write(to: url)
        XCTAssertEqual(try FilmColorConfiguration.load(from: url), config)
        var invalid = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        invalid["cubeDigest"] = String(repeating: "0", count: 64)
        try JSONSerialization.data(withJSONObject: invalid).write(to: url)
        XCTAssertThrowsError(try FilmColorConfiguration.load(from: url))
    }
}

extension FilmColorTests {
    func testProfileChangeAndExposureAffectIdentity() throws {
        let doc = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot:doc)
        var film = try configuration()
        XCTAssertTrue(history.commit(command:.setFilmColor(film)).isCommitted)
        let first = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(first,doc.semanticHash())
        film.exposure = 1.5
        XCTAssertTrue(history.commit(command:.setFilmColor(film)).isCommitted)
        XCTAssertNotEqual(history.currentSnapshot.semanticHash(), first)
        film.exposure = .infinity
        XCTAssertFalse(history.commit(command:.setFilmColor(film)).isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),first)
    }
}

extension FilmColorTests {
    func testParallelDisplayWithPaddedRowsMatchesScalarSamples() throws {
        var processor = try configuration()
        processor.exposure = -0.75
        let width = 257, height = 137
        let samples: [SIMD4<Float>] = [
            SIMD4(-1, 0.125, 2, 0.5), SIMD4(0, 1, 0.5, 1),
            SIMD4(4, 5, 6, 0), SIMD4(0.015625, -0.125, 0.25, 0.25)
        ]
        let pixels = (0..<(width * height)).map { samples[$0 % samples.count] }
        let reference: [UInt8] = pixels.flatMap { p -> [UInt8] in
            let result = processor.displayRGB(p.w > 0 ? SIMD3(p.x, p.y, p.z) / p.w : .zero)
            return [result.x, result.y, result.z, p.w].map(ColorService.linearToUInt8)
        }
        XCTAssertTrue(processor.displayRGBA8(pixels, premultiplied: true) == reference)
        for half in [true, false] {
            let rowBytes = (width + 3) * (half ? 8 : 16)
            var data = Data()
            for y in 0..<height {
                let row = Array(pixels[(y * width)..<((y+1) * width)])
                if half { row.map { SIMD4<Float16>($0) }.withUnsafeBytes { data.append(contentsOf: $0) } }
                else { row.withUnsafeBytes { data.append(contentsOf: $0) } }
                data.append(Data(repeating: 255, count: 3 * (half ? 8 : 16)))
            }
            let display = data.withUnsafeBytes {
                processor.displayRGBA8(linearRows: $0, width: width, height: height,
                                       rowBytes: rowBytes, halfPrecision: half)
            }
            XCTAssertTrue(display == reference)
            data.removeLast()
            XCTAssertTrue(data.withUnsafeBytes {
                processor.displayRGBA8(linearRows: $0, width: width, height: height,
                                       rowBytes: rowBytes, halfPrecision: half).isEmpty
            })
        }
    }
}
