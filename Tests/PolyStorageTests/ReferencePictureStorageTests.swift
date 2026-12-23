import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import UniformTypeIdentifiers
import XCTest
@testable import PolyStorage

final class ReferencePictureStorageTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Left half red, right half blue, with the top quarter white.
    private func encoded(_ type: UTType, width: Int = 80, height: Int = 40, orientation: Int = 1, alpha: Bool = false) throws -> Data {
        let info = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue))
        let w = CGFloat(width), h = CGFloat(height)
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: alpha ? 0.5 : 1))
        context.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()),
                                   [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pixel(_ image: PolyCore.ImageResource, _ x: Double, _ y: Double) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(image.encodedBytes as CFData, nil))
        let picture = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let w = Double(picture.width), h = Double(picture.height)
        context.interpolationQuality = .none
        context.draw(picture, in: CGRect(x: -x * w, y: -(1 - y) * h, width: w, height: h))
        return bytes
    }

    // MARK: - REF-01: package

    func testRoundTripFeatureGateAndPlainPackagesUnchanged() throws {
        let url = try folder().appending(path: "Shot.macpoly")
        var scene = DocumentSnapshot.makeDefault()
        let plain = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertFalse(plain.manifest.requiredFeatures.contains("reference-pictures.v1"))
        XCTAssertNil(try PackageCodec.encodeScene(from: scene).range(of: Data("referencePictures".utf8)))

        let image = try ReferenceImageFile.load(data: encoded(.png), name: "Side.png")
        let pictures = [
            ReferencePicture(name: "Side é", imageID: image.id, position: SIMD3(0.1, -2, 3e-7),
                             rotation: Quatd(axis: SIMD3(1, 2, 3), angleDegrees: 41), size: SIMD2(1.7, 0.85), opacity: 0.35,
                             flipHorizontal: true, isVisible: false, isLocked: true, depth: .inScene, onlyStraightOn: true),
            ReferencePicture(name: "Top", imageID: image.id, size: SIMD2(2, 1), flipVertical: true)
        ]
        scene.images[image.id] = image
        scene.referencePictures = pictures
        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.13.0")
        XCTAssertTrue(saved.manifest.requiredFeatures.contains("reference-pictures.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.referencePictures, pictures)
        XCTAssertEqual(read.images[image.id]?.encodedBytes, image.encodedBytes)
        XCTAssertEqual(read.semanticHash(), scene.semanticHash())

        var tampered = saved.manifest
        tampered.requiredFeatures.removeAll { $0 == "reference-pictures.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: tampered, snapshot: scene, limits: .default))

        scene.referencePictures = []
        scene.images[image.id] = nil
        let cleared = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(cleared.manifest.requiredFeatures, plain.manifest.requiredFeatures)
        XCTAssertEqual(cleared.manifest.minimumReaderVersion, plain.manifest.minimumReaderVersion)
    }

    func testRecoveryKeepsPictures() async throws {
        let manager = RecoveryManager(baseDirectory: try folder())
        var scene = DocumentSnapshot.makeEmpty()
        let image = try ReferenceImageFile.load(data: encoded(.png), name: "Side.png")
        scene.images[image.id] = image
        scene.referencePictures = [ReferencePicture(name: "Side", imageID: image.id, size: SIMD2(2, 1))]
        _ = try await manager.writeCheckpoint(for: scene, isUntitled: true)
        let copies = try await manager.discoverRecoverableDocuments()
        let copy = try await manager.openRecoveredCopy(from: try XCTUnwrap(copies.first))
        XCTAssertEqual(copy.snapshot.referencePictures, scene.referencePictures)
        XCTAssertEqual(copy.snapshot.images[image.id]?.encodedBytes, image.encodedBytes)
    }

    func testMalformedRecordsAreRefused() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let image = try ReferenceImageFile.load(data: encoded(.png), name: "Side.png")
        scene.images[image.id] = image
        scene.referencePictures = [ReferencePicture(name: "Side", imageID: image.id, size: SIMD2(2, 1))]
        let good = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: scene), memberName: "scene.json")
        let record = try XCTUnwrap(good["referencePictures"]?.arrayValue?.first?.objectValue)
        var unknown = [String: Data]()
        XCTAssertNoThrow(try PackageCodec.decodeScene(from: good, unknownOptionalJSON: &unknown))
        let changes: [(String, CanonicalJSONValue?)] = [
            ("extra", .bool(true)), ("depth", .string("front")), ("size", .array([.double(1)])), ("size", .array([.double(0), .double(1)])),
            ("opacity", .double(2)), ("rotation", .array([.double(0), .double(0), .double(0), .double(0)])),
            ("position", .string("0 0 0")), ("name", .string("")), ("id", .string("x")), ("visible", nil)
        ]
        for (key, value) in changes {
            var bad = record, dict = good
            bad[key] = value
            dict["referencePictures"] = .array([.object(bad)])
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown), key)
        }
        for list in [CanonicalJSONValue.array([]), .bool(true), .array(Array(repeating: .object(record), count: 65))] {
            var dict = good
            dict["referencePictures"] = list
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown))
        }
        // A picture whose file is absent never reaches disk.
        scene.images = [:]
        XCTAssertThrowsError(try PackageWriter().write(snapshot: scene, to: folder().appending(path: "Bad.macpoly")))
    }

    // MARK: - REF-01: picture files

    func testReadsEveryPromisedFormat() throws {
        for (type, format) in [(UTType.png, ImageFormat.png), (.jpeg, .jpeg), (.heic, .jpeg), (.tiff, .png)] {
            let data = try encoded(type), image = try ReferenceImageFile.load(data: data, name: "Side")
            XCTAssertEqual(image.format, format, type.identifier)
            XCTAssertEqual([image.width, image.height], [80, 40])
            if type == .png || type == .jpeg { XCTAssertEqual(image.encodedBytes, data, "Kept as it came") }
            let left = try pixel(image, 0.25, 0.5), right = try pixel(image, 0.75, 0.5)
            XCTAssertGreaterThan(left[0], 200, type.identifier)
            XCTAssertGreaterThan(right[2], 200, type.identifier)
            XCTAssertNoThrow(try ImageHeaderInspector.inspect(data: image.encodedBytes, expectedFormat: format, memberName: "Side"))
        }
        let clear = try ReferenceImageFile.load(data: encoded(.tiff, alpha: true), name: "Clear.tiff")
        XCTAssertEqual(Double(try pixel(clear, 0.75, 0.5)[3]), 128, accuracy: 3)
    }

    func testCameraOrientationIsApplied() throws {
        // 6 means the camera was held on its side: the stored left edge is the top.
        let image = try ReferenceImageFile.load(data: encoded(.jpeg, orientation: 6), name: "Phone.jpg")
        XCTAssertEqual([image.width, image.height], [40, 80])
        XCTAssertGreaterThan(try pixel(image, 0.5, 0.25)[0], 200, "Red is on top")
        XCTAssertGreaterThan(try pixel(image, 0.5, 0.75)[2], 200)
        XCTAssertEqual(try ReferenceImageFile.load(data: image.encodedBytes, name: "Again").width, 40, "Not turned twice")
    }

    func testLargePicturesAreReducedAndHugeOnesRefused() throws {
        let image = try ReferenceImageFile.load(data: encoded(.png, width: 6000, height: 1500), name: "Wide.png")
        XCTAssertEqual([image.width, image.height], [4096, 1024])
        XCTAssertThrowsError(try ReferenceImageFile.load(data: encoded(.png, width: 33_000, height: 2), name: "Strip.png")) {
            XCTAssertTrue($0.localizedDescription.contains("too large"), $0.localizedDescription)
        }
    }

    func testDamagedAndForeignFilesAreRefusedWithAReason() throws {
        let root = try folder(), whole = try encoded(.png, width: 300, height: 300)
        for (data, word) in [(Data("not a picture".utf8), "PNG, JPEG, HEIC or TIFF"), (Data(), "PNG, JPEG, HEIC or TIFF"),
                             (whole.prefix(whole.count / 2), "damaged"), (try encoded(.gif), "PNG, JPEG, HEIC or TIFF")] {
            let url = root.appending(path: "Side.png")
            try Data(data).write(to: url)
            XCTAssertThrowsError(try ReferenceImageFile.load(from: url)) {
                XCTAssertTrue($0.localizedDescription.contains(word), $0.localizedDescription)
                XCTAssertTrue($0.localizedDescription.contains("Side.png"))
            }
        }
        XCTAssertThrowsError(try ReferenceImageFile.load(from: root))
        XCTAssertThrowsError(try ReferenceImageFile.load(from: root.appending(path: "Absent.png")))
    }
}
