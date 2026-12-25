import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import PolyGeometry
@testable import PolyExchange
import XCTest
import simd

/// A dome must stay a dome in every format. MacPoly reads green as pointing down the picture, most files point it up.
final class ReliefDirectionTests: XCTestCase {
    private static let side = 64

    /// The direction of a dome in the middle of the picture, x to the right and y up.
    private static func dome(_ column: Int, _ row: Int) -> SIMD3<Double> {
        let x = (Double(column) + 0.5) / Double(side) * 2 - 1, y = 1 - (Double(row) + 0.5) / Double(side) * 2, r = (x * x + y * y).squareRoot()
        return r < 0.7 ? simd_normalize([x, y, (1 - r * r).squareRoot()]) : [0, 0, 1]
    }

    private static func pixels(greenUp: Bool, _ way: (Int, Int) -> SIMD3<Double> = dome) -> [UInt8] {
        (0..<side * side).flatMap { i -> [UInt8] in
            let d = way(i % side, i / side)
            return [d.x, greenUp ? d.y : -d.y, d.z].map { UInt8((($0 + 1) / 2 * 255).rounded()) } + [255]
        }
    }

    private static func picture(greenUp: Bool, name: String = "Dome") throws -> PolyCore.ImageResource {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels(greenUp: greenUp)), width: side, height: side, isSRGB: false, preserveAlpha: false).get()
        return .init(name: name, format: .png, width: side, height: side, encodedBytes: png)
    }

    /// An upright square with the dome in MacPoly's direction.
    private func scene(strength: Double = 0.5, alsoColor: Bool = false) throws -> DocumentSnapshot {
        var doc = GameAssetFixtures.empty("Relief")
        let image = try Self.picture(greenUp: false)
        doc.images[image.id] = image
        var material = MaterialResource(name: "Relief", normalScale: strength, normalTexture: TextureBinding(imageID: image.id))
        if alsoColor { material.baseColorTexture = TextureBinding(imageID: image.id) }
        doc.materials[material.id] = material
        let mesh = try MeshHandle.buildFromRaw(positions: [[-1, -1, 0], [1, -1, 0], [1, 1, 0], [-1, 1, 0]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                               cornerUVs: [[0, 1], [1, 1], [1, 0], [0, 0]], faceMaterialSlots: [0]).get().mesh
        GameAssetFixtures.add(mesh, name: "Square", to: &doc, slots: [material.id])
        return doc
    }

    /// Checks the slope that light sees at the upper edge of the dome: it faces up. The UV map decides which way down the picture is.
    private func expectDome(_ doc: DocumentSnapshot, strength: Double? = 0.5, _ what: String, line: UInt = #line) throws {
        let material = try XCTUnwrap(doc.materials.values.first { $0.normalTexture != nil }, what, line: line)
        let image = try XCTUnwrap(material.normalTexture.flatMap { doc.images[$0.imageID] }, what, line: line)
        let mesh = try XCTUnwrap(doc.meshes.values.first, what, line: line), display = try mesh.triangulateDisplay().get().displayMesh
        let found = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false), what, line: line)
        let corner = withExtendedLifetime(display) { display.vertices[0] }
        let n = SIMD3<Double>(Double(corner.normal.x), Double(corner.normal.y), Double(corner.normal.z)), t = SIMD3<Double>(Double(corner.tangent.x), Double(corner.tangent.y), Double(corner.tangent.z))
        let second = simd_cross(n, t) * Double(corner.tangent.w)
        let i = (Self.side / 4 * Self.side + Self.side / 2) * 4, green = Double(found.bytes[i + 1]) / 255 * 2 - 1
        XCTAssertGreaterThan((second * green).y, 0.3, "\(what): the upper slope of the dome faces up", line: line)
        if let strength { XCTAssertEqual(material.normalScale, strength, accuracy: 1e-5, what, line: line) }
        // Nothing left over from turning the picture.
        XCTAssertEqual(Set(doc.images.keys), Set(doc.materials.values.flatMap(\.referencedImageIDs)), what, line: line)
    }

    private let every = Set(ExchangeLossCode.allCases)

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheFixtureItselfIsADome() throws { try expectDome(scene(), "Fixture") }

    func testGLBPointsUpInTheFileAndComesBackTheSame() throws {
        for alsoColor in [false, true] {
            let doc = try scene(alsoColor: alsoColor), data = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: every)).data
            let chunks = try GLBTestFile(data)
            let index = try XCTUnwrap((chunks.json["materials"] as? [[String: Any]])?.first?["normalTexture"] as? [String: Any])["index"] as? Int
            let picture = try chunks.picture(texture: XCTUnwrap(index))
            XCTAssertEqual(ReliefDirection.shown(by: PolyCore.ImageResource(name: "", format: .png, width: Self.side, height: Self.side, encodedBytes: picture)), .up)
            // An upright map without mirroring has the sign that every glTF tool computes itself.
            XCTAssertEqual(Set(try chunks.tangentSigns()), [1])
            let back = try GLBImporter.importGLB(data: data, name: "Back").snapshot
            try expectDome(back, "GLB")
            XCTAssertEqual(back.images.count, alsoColor ? 2 : 1, "The color keeps its own picture.")
        }
    }

    func testGLBFromOtherProgramsAndFromEarlierVersions() throws {
        let data = try GLBExporter.exportGLB(snapshot: scene(), options: .init(approvedLosses: every)).data
        // Most programs leave tangents out.
        var plain = try GLBTestFile(data)
        plain.removeTangents()
        try expectDome(GLBImporter.importGLB(data: plain.data(), name: "Plain").snapshot, "GLB without tangents")
        // Earlier versions of MacPoly wrote their own direction and said so in the sign of the tangents.
        var old = try GLBTestFile(data)
        try old.turnTangents()
        try old.replacePicture(with: Self.picture(greenUp: false).encodedBytes)
        try expectDome(GLBImporter.importGLB(data: old.data(), name: "Old").snapshot, "GLB of an earlier version")
    }

    func testUSDInBothDirections() throws {
        let root = try folder()
        for format in [ExchangeFormat.usda, .usdc, .usdz] {
            let url = root.appendingPathComponent("Relief.\(format.rawValue)")
            _ = try ExchangeRegistry.write(format, snapshot: scene(), to: url, approved: every)
            try expectDome(ExchangeRegistry.read(format, from: url, authorizedRoot: root).snapshot, "\(format)")
        }
        // Earlier versions kept the picture and turned it with a negative scale. Other programs do that too.
        let text = try USDExporter.exportUSDA(snapshot: scene(), options: .init(approvedLosses: every))
        XCTAssertTrue(text.usdaString.contains("float4 inputs:scale = (1, 1, 2, 1)"), "The common form, at half strength")
        let old = text.usdaString.replacingOccurrences(of: "scale = (1, 1, 2, 1)", with: "scale = (1, -1, 2, 1)").replacingOccurrences(of: "bias = (-0.5, -0.5, -1, 0)", with: "bias = (-0.5, 0.5, -1, 0)")
        XCTAssertNotEqual(old, text.usdaString)
        let place = root.appendingPathComponent("old"), file = place.appendingPathComponent("Old.usda")
        for path in text.textures.keys {
            let target = place.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.picture(greenUp: false).encodedBytes.write(to: target)
        }
        try Data(old.utf8).write(to: file)
        try expectDome(ExchangeRegistry.read(.usda, from: file, authorizedRoot: place).snapshot, "USD with a turned scale")
    }

    func testFBXFollowsItsEngineAndComesBackTheSame() throws {
        for engine in GameAssetConvention.supported(by: .fbx) {
            let root = try folder(), url = root.appendingPathComponent("Relief.fbx")
            _ = try ExchangeRegistry.write(.fbx, snapshot: scene(), to: url, approved: every, gameAssets: engine)
            let file = try FBXDocument(Data(contentsOf: url)), video = try XCTUnwrap(file.objects.values.first { $0.kind == "Video" })
            guard case .raw(let bytes)? = video.node["Content"]?.properties.first else { return XCTFail("\(engine): no picture inside") }
            let shown = ReliefDirection.shown(by: PolyCore.ImageResource(name: "", format: .png, width: Self.side, height: Self.side, encodedBytes: bytes))
            XCTAssertEqual(shown, engine == .unreal ? .down : .up, "\(engine)")
            try expectDome(ExchangeRegistry.read(.fbx, from: url, authorizedRoot: root).snapshot, strength: nil, "FBX for \(engine)")
        }
    }

    func testFBXSaysWhichEnginesItKnows() throws {
        let error = try XCTUnwrap(ExchangeRegistry.preflight(.fbx, snapshot: scene(), gameAssets: .gltf).errors.first)
        XCTAssertEqual(error.suggestedAction, "Choose Unreal Engine, Unity, or Godot, or export GLB or glTF.")
        let other = try XCTUnwrap(ExchangeRegistry.preflight(.obj, snapshot: scene(), gameAssets: .gltf).errors.first)
        XCTAssertEqual(other.suggestedAction, "Use GLB, glTF or FBX.")
    }

    /// One broken picture must not hold back a whole scene. It travels as it is, and the report names it.
    func testAnUnreadablePictureTravelsUnchangedWithAWarning() throws {
        var doc = try scene()
        let id = try XCTUnwrap(doc.images.keys.first)
        // The header is whole, so only someone who looks at the contents notices.
        let broken = try XCTUnwrap(doc.images[id]).encodedBytes.prefix(33) + Data(repeating: 7, count: 64)
        doc.images[id] = PolyCore.ImageResource(id: id, name: "Torn", format: .png, width: Self.side, height: Self.side, encodedBytes: broken)
        func check(_ report: ExchangeConversionReport, _ what: String) {
            XCTAssertEqual(report.warnings.filter { $0.code == "exchange.relief" && $0.message.contains("Torn") }.count, 1, what)
        }
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: every))
        check(glb.report, "GLB")
        XCTAssertNotNil(glb.data.range(of: broken))
        let usd = try USDExporter.exportUSDA(snapshot: doc, options: .init(approvedLosses: every))
        check(usd.report, "USD")
        XCTAssertTrue(usd.textures.values.contains(broken))
        for engine in GameAssetConvention.supported(by: .fbx) {
            let url = try folder().appendingPathComponent("Torn.fbx"), report = try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: every, gameAssets: engine)
            // Unreal reads green as MacPoly does, so nothing had to be turned.
            if engine != .unreal { check(report, "FBX for \(engine)") } else { XCTAssertFalse(report.warnings.contains { $0.code == "exchange.relief" }) }
            XCTAssertNotNil(try Data(contentsOf: url).range(of: broken))
        }
        let whole = try GLBExporter.exportGLB(snapshot: scene(), options: .init(approvedLosses: every)).report
        XCTAssertFalse(whole.warnings.contains { $0.code == "exchange.relief" })
    }

    func testAPictureShowsItsOwnDirection() throws {
        for up in [false, true] {
            XCTAssertEqual(ReliefDirection.shown(by: Self.pixels(greenUp: up), width: Self.side, height: Self.side), up ? .up : .down)
            // Waves that run at an angle, as in cloth.
            let waves = Self.pixels(greenUp: up) { x, y in simd_normalize([0.4 * cos(Double(x) * 0.5 + Double(y) * 0.3), 0.3 * cos(Double(x) * 0.2 - Double(y) * 0.6), 1]) }
            XCTAssertNil(ReliefDirection.shown(by: waves, width: Self.side, height: Self.side), "These two waves belong to no surface.")
            let real = Self.pixels(greenUp: up) { x, y in
                let s = 0.8 * cos(Double(x) * 0.5 - Double(y) * 0.3)
                return simd_normalize([-0.5 * s, -0.3 * s, 1])
            }
            XCTAssertEqual(ReliefDirection.shown(by: real, width: Self.side, height: Self.side), up ? .up : .down)
        }
        let flat = Self.pixels(greenUp: true) { _, _ in [0, 0, 1] }, grooves = Self.pixels(greenUp: true) { x, _ in simd_normalize([0.5 * sin(Double(x)), 0, 1]) }
        XCTAssertNil(ReliefDirection.shown(by: flat, width: Self.side, height: Self.side))
        XCTAssertNil(ReliefDirection.shown(by: grooves, width: Self.side, height: Self.side))
    }

    func testTurningTwiceGivesTheSamePixels() throws {
        let picture = try Self.picture(greenUp: true), twice = try picture.turningRelief().turningRelief()
        XCTAssertEqual(ColorService.decodeRGBA8(data: twice.encodedBytes, isSRGB: false)?.bytes, Self.pixels(greenUp: true))
        XCTAssertEqual(twice.name, "Dome")
        for (isSRGB, alpha) in [(true, true), (true, false), (false, true), (false, false)] {
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(Self.pixels(greenUp: true)), width: Self.side, height: Self.side, isSRGB: isSRGB, preserveAlpha: alpha).get()
            let own = PolyCore.ImageResource(name: "Own", format: .png, width: Self.side, height: Self.side, encodedBytes: png), once = try own.turningRelief()
            XCTAssertNotEqual(once.encodedBytes, png)
            XCTAssertEqual(try once.turningRelief().encodedBytes, png, "Our own pictures come back as the same files.")
        }
    }

    /// Reads or writes a picture with 16 bits per color, without going through 8.
    private static func finePicture(_ values: [UInt16], alpha: Bool) throws -> PolyCore.ImageResource {
        let info = CGBitmapInfo(rawValue: (alpha ? CGImageAlphaInfo.last : .noneSkipLast).rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        let provider = try XCTUnwrap(CGDataProvider(data: values.withUnsafeBytes { Data($0) } as CFData))
        let image = try XCTUnwrap(CGImage(width: side, height: side, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: side * 8, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.linearSRGB)),
                                          bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let out = NSMutableData(), writer = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        return .init(name: "Fine", format: .png, width: side, height: side, encodedBytes: out as Data)
    }

    private static func fineValues(_ picture: PolyCore.ImageResource) throws -> [[Int]] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(picture.encodedBytes as CFData, nil)), image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 16)
        let data = try XCTUnwrap(image.dataProvider?.data as Data?), channels = image.bitsPerPixel / 16, little = image.bitmapInfo.contains(.byteOrder16Little)
        return (0..<side * side).map { i in
            (0..<3).map { c in
                let at = i / side * image.bytesPerRow + (i % side * channels + c) * 2
                return little ? Int(data[at]) | Int(data[at + 1]) << 8 : Int(data[at]) << 8 | Int(data[at + 1])
            }
        }
    }

    func testFinePicturesStayFine() throws {
        // Slopes that differ by less than one step of 8 bits.
        let values = (0..<Self.side * Self.side).flatMap { i -> [UInt16] in [UInt16(32768 + i), UInt16(30000 + i * 3), 65000, .max] }
        for alpha in [false, true] {
            let turned = try Self.fineValues(Self.finePicture(values, alpha: alpha).turningRelief())
            for i in stride(from: 0, to: turned.count, by: 37) {
                XCTAssertEqual(turned[i], [32768 + i, 65535 - (30000 + i * 3), 65000], "alpha \(alpha), pixel \(i)")
            }
        }
    }

    func testTurningAProjectsBumpsAround() throws {
        for alsoColor in [false, true] {
            var doc = try scene(alsoColor: alsoColor)
            let id = try XCTUnwrap(doc.materials.keys.first), old = try XCTUnwrap(doc.images.keys.first)
            XCTAssertFalse(doc.reliefInsideOut(try XCTUnwrap(doc.materials[id])))
            // As an earlier version brought it in.
            doc.images[old] = PolyCore.ImageResource(id: old, name: "Dome", format: .png, width: Self.side, height: Self.side, encodedBytes: try Self.picture(greenUp: true).encodedBytes)
            var second = MaterialResource(name: "Same picture", normalTexture: TextureBinding(imageID: old))
            second.roughnessFactor = 0.2
            doc.materials[second.id] = second
            XCTAssertTrue(doc.reliefInsideOut(second))

            let turned = try DocumentReducer.apply(command: doc.turningRelief(of: id), to: doc, selection: .init()).get().snapshot
            for material in turned.materials.values {
                XCTAssertFalse(turned.reliefInsideOut(material), "\(material.name) is right, too")
            }
            XCTAssertEqual(turned.materials[id]?.normalScale, 0.5)
            XCTAssertEqual(turned.images.count, alsoColor ? 2 : 1)
            if alsoColor {
                XCTAssertEqual(turned.materials[id]?.baseColorTexture?.imageID, old)
                XCTAssertEqual(turned.images[old], doc.images[old], "The color keeps its picture.")
            }
        }
    }

    func testMaterialsWithoutTheirOwnPictureAreLeftAlone() throws {
        var doc = try scene()
        let plain = MaterialResource(name: "Plain")
        doc.materials[plain.id] = plain
        XCTAssertFalse(doc.reliefInsideOut(plain))
        XCTAssertThrowsError(try doc.turningRelief(of: plain.id))
        XCTAssertThrowsError(try doc.turningRelief(of: MaterialID()))
    }
}

/// The two parts of a GLB, open for small changes.
private struct GLBTestFile {
    var json: [String: Any], binary: Data

    init(_ data: Data) throws {
        func number(_ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 | Int(data[at + 2]) << 16 | Int(data[at + 3]) << 24 }
        let length = number(12)
        json = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<20 + length]) as? [String: Any])
        binary = Data(data[(28 + length)..<(28 + length + number(20 + length))])
    }

    private func range(view: Int) throws -> Range<Int> {
        let item = try XCTUnwrap((json["bufferViews"] as? [[String: Any]])?[view]), start = item["byteOffset"] as? Int ?? 0
        return try start..<start + XCTUnwrap(item["byteLength"] as? Int)
    }

    func picture(texture: Int) throws -> Data {
        let source = try XCTUnwrap((json["textures"] as? [[String: Any]])?[texture]["source"] as? Int)
        return try binary[range(view: XCTUnwrap((json["images"] as? [[String: Any]])?[source]["bufferView"] as? Int))]
    }

    private func tangents() throws -> (start: Int, count: Int) {
        let mesh = try XCTUnwrap((json["meshes"] as? [[String: Any]])?.first), primitive = try XCTUnwrap((mesh["primitives"] as? [[String: Any]])?.first)
        let accessor = try XCTUnwrap((primitive["attributes"] as? [String: Int])?["TANGENT"]), item = try XCTUnwrap((json["accessors"] as? [[String: Any]])?[accessor])
        return (try range(view: XCTUnwrap(item["bufferView"] as? Int)).lowerBound + (item["byteOffset"] as? Int ?? 0), try XCTUnwrap(item["count"] as? Int))
    }

    func tangentSigns() throws -> [Float] {
        let (start, count) = try tangents()
        return (0..<count).map { i in Float(bitPattern: (0..<4).reduce(0) { $0 | UInt32(binary[start + i * 16 + 12 + $1]) << (8 * UInt32($1)) }) }
    }

    mutating func turnTangents() throws {
        let (start, count) = try tangents()
        for i in 0..<count { binary[start + i * 16 + 15] ^= 0x80 }
    }

    mutating func removeTangents() {
        json["meshes"] = (json["meshes"] as? [[String: Any]])?.map { mesh in
            var mesh = mesh
            mesh["primitives"] = (mesh["primitives"] as? [[String: Any]])?.map { primitive in
                var primitive = primitive, attributes = primitive["attributes"] as? [String: Int]
                attributes?["TANGENT"] = nil
                primitive["attributes"] = attributes
                return primitive
            }
            return mesh
        }
    }

    mutating func replacePicture(with bytes: Data) throws {
        var views = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
        let view = try XCTUnwrap((json["images"] as? [[String: Any]])?.first?["bufferView"] as? Int)
        while binary.count % 4 != 0 { binary.append(0) }
        views[view]["byteOffset"] = binary.count
        views[view]["byteLength"] = bytes.count
        binary += bytes
        json["bufferViews"] = views
    }

    func data() throws -> Data {
        var json = json, binary = binary
        while binary.count % 4 != 0 { binary.append(0) }
        json["buffers"] = [["byteLength": binary.count]]
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        func word(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        return word(0x4654_6C67) + word(2) + word(28 + text.count + binary.count) + word(text.count) + word(0x4E4F_534A) + text + word(binary.count) + word(0x004E_4942) + binary
    }
}
