import ImageIO
import PolyCore
import PolyGeometry
@testable import PolyStorage
import XCTest

final class RealMaterialStorageTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testRealSizeSurvivesSavingAndOnlyItNeedsTheNewReader() throws {
        let root = try temp()
        for (n, size) in [RealSize(meters: 1, heightToWidth: 2), RealSize(meters: 1.2, spread: .boards, count: 8, along: 3, followsLength: true, turn: 90),
                          RealSize(meters: 0.05, unwrapped: 1.8, covered: true), RealSize(meters: 2, spread: .rows, count: 26, along: 8)].enumerated() {
            var scene = DocumentSnapshot.makeDefault()
            let id = try XCTUnwrap(scene.materials.keys.first)
            scene.materials[id]?.realSize = size
            let url = root.appending(path: "\(n).macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
            XCTAssertTrue(manifest.requiredFeatures.contains("real-size.v1"))
            XCTAssertEqual(manifest.requiredFeatures.contains("rectangular-tiles.v1"), size.heightToWidth != nil)
            let back = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(back.materials[id]?.realSize, size)
            XCTAssertEqual(back.semanticHash(), scene.semanticHash())
            scene.materials[id]?.realSize = nil
            XCTAssertNotEqual(back.semanticHash(), scene.semanticHash())
        }
        let plain = root.appending(path: "Plain.macpoly"), manifest = try PackageWriter().write(snapshot: .makeDefault(), to: plain).manifest
        XCTAssertFalse(manifest.requiredFeatures.contains("real-size.v1"))
        for file in try FileManager.default.contentsOfDirectory(at: plain.appending(path: "materials"), includingPropertiesForKeys: nil) {
            XCTAssertFalse(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("realSize"))
        }
    }

    func testDormantSubsurfaceTintSurvivesSaveAndProfileReset() throws {
        let root = try temp()
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.materials.keys.first)
        let original = try XCTUnwrap(doc.materials[id])
        let plain = root.appending(path: "Plain.macpoly")
        let baseline = try PackageWriter().write(snapshot: doc, to: plain).manifest
        let bytes = try Data(contentsOf: plain.appending(path: "materials/\(id.uuidString).json"))
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("subsurface"))

        let plainHash = doc.semanticHash()
        let tint = SIMD3<Double>(0.123, 0.456, 0.789)
        doc.materials[id]?.subsurfaceColor = tint
        let tintedHash = doc.semanticHash()
        XCTAssertNotEqual(plainHash, tintedHash)
        doc.materials[id]?.subsurfaceColor.z = tint.z.nextDown
        XCTAssertNotEqual(doc.semanticHash(), tintedHash)

        func checkRoundTrip(_ name: String) throws {
            XCTAssertEqual(doc.semanticHash(), tintedHash)
            let url = root.appending(path: name + ".macpoly")
            let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
            XCTAssertEqual(manifest.requiredFeatures, baseline.requiredFeatures)
            XCTAssertEqual(manifest.minimumReaderVersion, baseline.minimumReaderVersion)
            var back = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(back.materials[id], doc.materials[id])
            XCTAssertEqual(back.semanticHash(), tintedHash)
            back.materials[id]?.subsurfaceFactor = 0.55
            XCTAssertEqual(back.materials[id]?.subsurfaceColor, tint)
        }

        doc.materials[id]?.subsurfaceColor = tint
        try checkRoundTrip("NeverProfiled")
        try doc.materials[id]?.setSkin(radiusMM: [2.8, 1, 0.5], mask: true, detail: 0.75)
        try doc.materials[id]?.setSkin(radiusMM: .zero, mask: nil, detail: nil)
        try checkRoundTrip("Reset")
        doc.materials[id]?.subsurfaceColor = original.subsurfaceColor
        XCTAssertEqual(doc.semanticHash(), plainHash)
    }

    func testSkinProfileOnlyWhenPresent() throws {
        let root = try temp()
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.materials.keys.first)
        for preset in ["wax", "jade", "skin-light"] {
            let surface: MaterialResource
            if preset == "jade" {
                surface = MaterialResource(id: id, name: preset, baseColorFactor: [0.08, 0.44, 0.24, 1],
                    roughnessFactor: 0.12, subsurfaceFactor: 0.78, subsurfaceColor: [0.18, 0.92, 0.46])
            } else {
                let item = try XCTUnwrap(RealMaterial.all.first(where: { $0.id == preset }))
                let (m, images) = try item.make(pixels: 128)
                surface = m.copy(id: id, name: m.name)
                for image in images { doc.images[image.id] = image }
            }
            doc.materials[id] = surface
            let url = root.appending(path: preset + ".macpoly")
            XCTAssertFalse(try PackageWriter().write(snapshot: doc, to: url).manifest.requiredFeatures.contains("skin-profile.v1"))
            XCTAssertEqual(try PackageReader().read(at: url).snapshot.materials[id], surface)
        }
        let before = doc.semanticHash()
        try doc.materials[id]?.setSkin(radiusMM: [2.8, 1, 0.5], mask: true, detail: 0.75)
        XCTAssertNotEqual(before, doc.semanticHash())
        let url = root.appending(path: "Profile.macpoly")
        XCTAssertTrue(try PackageWriter().write(snapshot: doc, to: url).manifest.requiredFeatures.contains("skin-profile.v1"))
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.semanticHash(), doc.semanticHash())
        XCTAssertEqual(reopened.materials[id], doc.materials[id])
        XCTAssertThrowsError(try doc.materials[id]?.setSkin(radiusMM: [.nan, 1, 2], mask: nil, detail: nil))
        XCTAssertThrowsError(try doc.materials[id]?.setSkin(radiusMM: .zero, mask: true, detail: nil))
        XCTAssertEqual(doc.materials[id], reopened.materials[id])
        try doc.materials[id]?.setSkin(radiusMM: .zero, mask: nil, detail: nil)
        XCTAssertEqual(doc.semanticHash(), before)
    }

    func testSoftEdgesSurviveSavingAndOnlyTheyNeedTheNewReader() throws {
        let root = try temp(), url = root.appending(path: "Soft.macpoly"), plain = root.appending(path: "Plain.macpoly")
        var scene = DocumentSnapshot.makeDefault()
        XCTAssertFalse(try PackageWriter().write(snapshot: scene, to: plain).manifest.requiredFeatures.contains("soft-edges.v1"))
        let id = try XCTUnwrap(scene.materials.keys.first), before = scene.semanticHash()
        scene.materials[id]?.softEdges = 0.004
        XCTAssertNotEqual(scene.semanticHash(), before)
        XCTAssertTrue(try PackageWriter().write(snapshot: scene, to: url).manifest.requiredFeatures.contains("soft-edges.v1"))
        let back = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(back.materials[id]?.softEdges, 0.004)
        XCTAssertEqual(back.semanticHash(), scene.semanticHash())
    }

    func testImpossibleSizesAreRefused() throws {
        for size in [RealSize(meters: 1, heightToWidth: 0), RealSize(meters: 1, heightToWidth: .nan),
                     RealSize(meters: 0), RealSize(meters: .nan), RealSize(meters: 1, count: 0), RealSize(meters: 1, turn: 400),
                     RealSize(meters: 1, unwrapped: -1), RealSize(meters: 1, spread: .rows, count: 3), RealSize(meters: 1, along: 5000)] {
            XCTAssertThrowsError(try size.validate(), "\(size)")
        }
    }

    func testCopiesThatDifferSurviveSavingAndOnlyTheyNeedTheNewReader() throws {
        let root = try temp(), plain = root.appending(path: "Plain.macpoly")
        XCTAssertFalse(try PackageWriter().write(snapshot: .makeDefault(), to: plain).manifest.requiredFeatures.contains("varied-copies.v1"))
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.materials.keys.first), old = scene.semanticHash()
        for (n, variety) in [CopyVariety.gentle, CopyVariety(shift: true)].enumerated() {
            scene.materials[id]?.copyVariety = variety
            let url = root.appending(path: "\(n).macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
            XCTAssertTrue(manifest.requiredFeatures.contains("varied-copies.v1"))
            let back = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(back.materials[id]?.copyVariety, variety)
            XCTAssertEqual(back.semanticHash(), scene.semanticHash())
            XCTAssertNotEqual(back.semanticHash(), old)
        }
        XCTAssertThrowsError(try CopyVariety(tone: 1.1).validate())
        XCTAssertThrowsError(try CopyVariety(shine: .nan).validate())
    }

    func testAnimeLooksSurviveSavingAndOnlyTheyNeedTheNewReader() throws {
        let root = try temp()
        for preset in AnimeLook.Preset.allCases {
            var scene = DocumentSnapshot.makeDefault(), look = AnimeLook(preset)
            let id = try XCTUnwrap(scene.materials.keys.first)
            (look.softness, look.borders, look.seamLines, look.sharpLines) = (0.35, preset != .hair, preset == .cloth, preset == .metal)
            XCTAssertEqual(look.roundFaces, [.cloth, .skin, .face, .hair, .leather].contains(preset), "\(preset)")
            XCTAssertTrue(look.backLight)
            look.backLight = preset != .skin
            look.illustrated = preset == .hair
            try look.validate()
            scene.materials[id]?.anime = look
            let url = root.appending(path: "\(preset).macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertTrue(manifest.requiredFeatures.contains("anime-look.v1"))
            let back = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(back.materials[id]?.anime, look)
            XCTAssertEqual(back.semanticHash(), scene.semanticHash())
            for setting in AnimeLook.settings {
                var other = scene
                other.materials[id]?.anime?[keyPath: setting.path] += 0.01
                XCTAssertNotEqual(back.semanticHash(), other.semanticHash(), setting.key)
            }
            for mark in AnimeLook.switches {
                var other = scene
                other.materials[id]?.anime?[keyPath: mark.path].toggle()
                XCTAssertNotEqual(back.semanticHash(), other.semanticHash(), mark.key)
            }
        }
        // A material saved before the newer settings existed still opens, with the value that changes nothing.
        var first = try XCTUnwrap(DocumentSnapshot.makeDefault().materials.values.first)
        first.anime = AnimeLook(.stone)
        var saved = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeMaterial(first, images: [:]))
        var fields = try XCTUnwrap(saved["anime"]?.objectValue)
        for key in AnimeLook.later.keys { XCTAssertNotNil(fields.removeValue(forKey: key), key) }
        saved["anime"] = .object(fields)
        var found: [ImageID: ImageResourceDescriptor] = [:], unknown: [String: Data] = [:]
        let old = try PackageCodec.decodeMaterial(from: saved, expectedID: first.id, imageDescriptorsByID: [:], imageDescriptorsByDigestKey: [:],
                                                  discoveredImages: &found, unknownOptionalJSON: &unknown).material.anime
        for setting in AnimeLook.settings {
            XCTAssertEqual(old?[keyPath: setting.path], AnimeLook.later[setting.key] ?? first.anime?[keyPath: setting.path], setting.key)
        }
        let plain = try PackageWriter().write(snapshot: .makeDefault(), to: root.appending(path: "Plain.macpoly")).manifest
        XCTAssertFalse(plain.requiredFeatures.contains("anime-look.v1"))
        var wrong = AnimeLook()
        wrong.tones = 4
        XCTAssertThrowsError(try wrong.validate())
        (wrong.tones, wrong.line) = (2, .nan)
        XCTAssertThrowsError(try wrong.validate())
    }

    func testEveryMaterialHasItsOwnNamePlaceAndSurface() throws {
        let all = RealMaterial.all
        XCTAssertGreaterThanOrEqual(all.count, 60)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        XCTAssertEqual(Set(all.map(\.materialID)).count, all.count)
        var surfaces = Set<String>()
        for index in 0..<pg_synth_count() {
            var info = PGSynthInfo()
            XCTAssertEqual(pg_synth_info(index, &info), PG_OK)
            surfaces.insert(String(cString: info.name))
        }
        XCTAssertEqual(all.map(\.id).filter { !surfaces.contains($0) }, [])
        XCTAssertTrue(all.allSatisfy { !$0.catalog.isEmpty && !$0.tags.isEmpty && !$0.summary.isEmpty })
    }

    func testALibraryIsDrawnTheSameEveryTimeAndOpens() throws {
        let root = try temp()
        XCTAssertThrowsError(try RealMaterialLibrary.project("Cheese"))
        XCTAssertEqual(RealMaterialLibrary.families.count, 14)
        let one = try RealMaterialLibrary.project("Ceramic", pixels: 128), two = try RealMaterialLibrary.project("Ceramic", pixels: 128)
        XCTAssertEqual(one.documentID, two.documentID)
        XCTAssertEqual(one.images.mapValues(\.sha256), two.images.mapValues(\.sha256))
        XCTAssertEqual(one.assets, two.assets)
        let url = root.appending(path: "Ceramic Materials.macpoly")
        _ = try PackageWriter().write(snapshot: one, to: url)
        let back = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(back.assets, one.assets)
        XCTAssertEqual(back.materials.count, RealMaterial.all.filter { $0.family == "Ceramic" }.count)
        XCTAssertTrue(back.materials.values.allSatisfy { $0.realSize != nil })
        XCTAssertTrue(back.assets.allSatisfy { $0.previewID.map { back.images[$0]?.width == 384 } == true })
    }

    func testLibrariesCarrySmallPicturesAndUsedMaterialsGetFullOnes() throws {
        let library = try RealMaterialLibrary.project("Fabric"), velvet = try XCTUnwrap(RealMaterial.all.first { $0.id == "velvet" })
        let used = library.materials.values.reduce(into: Set<ImageID>()) { $0.formUnion($1.referencedImageIDs) }
        XCTAssertTrue(used.allSatisfy { library.images[$0].map { $0.width <= 256 } == true })
        XCTAssertLessThan(library.images.values.reduce(0) { $0 + $1.encodedBytes.count }, 3_000_000)
        let scene = DocumentSnapshot.makeDefault(), box = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        func use(_ method: AssetMethod, in scene: DocumentSnapshot) throws -> (scene: DocumentSnapshot, material: MaterialResource) {
            let made = try AssetImport(.material(velvet.materialID), from: library, path: "Fabric", method: method, into: scene, slot: .init(objectID: box, index: 0))
            let after = try DocumentReducer.apply(command: made.command, to: scene, selection: SelectionState()).get().snapshot
            return (after, try XCTUnwrap(after.materials[XCTUnwrap(made.materialID)]))
        }
        for method in AssetMethod.allCases {
            let got = try use(method, in: scene), images = got.material.referencedImageIDs.compactMap { got.scene.images[$0] }
            XCTAssertEqual(images.map(\.width).sorted(), [1024, 2048, 2048], "\(method)")
        }
        // The same material again brings nothing new.
        let once = try use(.reuse, in: scene).scene, twice = try use(.reuse, in: once).scene
        XCTAssertEqual(once.images.count, twice.images.count)
        XCTAssertEqual(once.materials.count, twice.materials.count)
        // Everything of a library at once has full pictures too.
        var ceramic = try RealMaterialLibrary.project("Ceramic")
        let quickest = try XCTUnwrap(RealMaterial.all.first { $0.id == "porcelain" }).materialID
        ceramic.materials = ceramic.materials.filter { $0.key == quickest }
        ceramic.assets.removeAll { $0.target != .material(quickest) }
        XCTAssertEqual(ceramic.materials.count, 1)
        let command = try LibraryService.prepare(.append, source: ceramic, path: "Ceramic", destination: scene).command()
        let all = try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot
        let sized = all.materials.values.filter { $0.realSize != nil }
        XCTAssertFalse(sized.isEmpty)
        for material in sized {
            for id in material.referencedImageIDs { XCTAssertGreaterThanOrEqual(all.images[id]?.width ?? 0, 512, material.name) }
        }
    }

    /// The system reads what the kernel writes, and every channel stays sharp.
    func testPicturesAreWrittenSharply() throws {
        for (width, height) in [(64, 64), (61, 35), (1, 1), (300, 9)] {
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height { for x in 0..<width {
                let i = (y * width + x) * 4
                // Single columns of red and rows of blue, which files with half the color blur together.
                (pixels[i], pixels[i + 1], pixels[i + 2]) = (x % 2 == 0 ? 160 : 96, 128, y % 2 == 0 ? 160 : 96)
            } }
            var file = PGByteBuffer()
            defer { pg_byte_buffer_free(&file) }
            XCTAssertEqual(pg_jpeg_write(pixels, UInt32(width), UInt32(height), 95, &file), PG_OK)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(Data(bytes: XCTUnwrap(file.data), count: file.size) as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual([image.width, image.height], [width, height])
            var back = [UInt8](repeating: 0, count: pixels.count)
            let context = try XCTUnwrap(CGContext(data: &back, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                                  space: XCTUnwrap(image.colorSpace), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            let worst = zip(pixels, back).enumerated().filter { $0.offset % 4 < 3 }.map { abs(Int($0.element.0) - Int($0.element.1)) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, 14, "\(width) x \(height)")
        }
        var file = PGByteBuffer()
        XCTAssertEqual(pg_jpeg_write([0, 0, 0, 0], 0, 1, 90, &file), PG_ERR_INVALID_ARGUMENT)
        XCTAssertEqual(pg_jpeg_write([0, 0, 0, 0], 1, 1, 0, &file), PG_ERR_INVALID_ARGUMENT)
    }

    func testWeatherIsKeptAndNeedsTheNewReader() throws {
        let root = try temp()
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id), original = scene.objects[id]?.kind.meshData?.materialSlots.first ?? nil
        for (recipe, reader) in [(SurfaceWearPreset.wood.recipe(size: 1), "1.13.0"), (SurfaceWear.Recipe(dust: 0.4, wetness: 0.7), "1.17.0")] {
            scene.objects[id]?.surfaceWear = SurfaceWear(recipe: recipe, slots: [.init(index: 0, original: original, worn: nil)],
                                                         slotCount: 1, uvLayerID: 0, source: "x")
            let url = root.appending(path: "\(reader).macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, reader)
            XCTAssertEqual(manifest.requiredFeatures.contains("surface-aging.v1"), reader == "1.17.0")
            XCTAssertEqual(try PackageReader().read(at: url).snapshot.objects[id]?.surfaceWear?.recipe, recipe)
        }
    }
}
