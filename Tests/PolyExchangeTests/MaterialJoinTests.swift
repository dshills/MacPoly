import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

/// Plain colors share one material in the file, and every corner still looks as before.
final class MaterialJoinTests: XCTestCase {
    /// Where a corner is and what it looks like there.
    private struct Corner: Hashable {
        var place: SIMD3<Int>, color: SIMD4<Int>, surface: SIMD2<Int>, glow: SIMD3<Int>
    }

    /// Pixels of a picture as stored, optionally as a smaller copy that averages blocks as a game engine does.
    private struct Pixels {
        var side: Int, bytes: [Double]
        init(_ image: PolyCore.ImageResource, side small: Int? = nil) throws {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(image.encodedBytes as CFData, nil))
            let picture = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)), full = picture.width, stride = picture.bitsPerPixel / 8
            let data = try XCTUnwrap(picture.dataProvider?.data as Data?)
            side = small ?? full
            let block = full / side
            bytes = []
            for y in 0..<side { for x in 0..<side { for c in 0..<3 {
                var sum = 0.0
                for v in 0..<block { for u in 0..<block { sum += Double(data[(y * block + v) * picture.bytesPerRow + (x * block + u) * stride + c]) } }
                bytes.append(sum / Double(block * block))
            } } }
        }
        func at(_ uv: SIMD2<Float>) -> SIMD3<Int> {
            let x = min(side - 1, max(0, Int(uv.x * Float(side)))), y = min(side - 1, max(0, Int(uv.y * Float(side)))), i = (y * side + x) * 3
            return SIMD3(Int(bytes[i].rounded()), Int(bytes[i + 1].rounded()), Int(bytes[i + 2].rounded()))
        }
    }

    private func corners(_ doc: DocumentSnapshot, smallCopy: Int? = nil) throws -> [Corner: Int] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0)
        var pictures = [ImageID: Pixels](), result = [Corner: Int]()
        func pixels(_ binding: TextureBinding) throws -> Pixels {
            if let known = pictures[binding.imageID] { return known }
            let image = try XCTUnwrap(doc.images[binding.imageID])
            let made = try Pixels(image, side: image.width == PaletteSheet.pixels ? smallCopy : nil)
            pictures[binding.imageID] = made
            return made
        }
        for instance in packet.instances {
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh, world = instance.worldMatrix
            for part in mesh.submeshes {
                let material = PlacementExport.material(instance, slot: Int(part.materialSlot)).flatMap { doc.materials[$0] } ?? MaterialResource()
                let plain = PaletteSheet.Swatch(material)
                for i in mesh.indices[Int(part.indexOffset)..<Int(part.indexOffset + part.indexCount)] {
                    let v = mesh.vertices[Int(i)], uv = SIMD2<Float>(v.uv.x, v.uv.y)
                    let p = world * SIMD4(Double(v.position.x), Double(v.position.y), Double(v.position.z), 1) * 1000
                    var color = SIMD3(Int(plain.red), Int(plain.green), Int(plain.blue)), surface = SIMD2(Int(plain.roughness), Int(plain.metallic))
                    if let binding = material.baseColorTexture { color = try pixels(binding).at(uv) }
                    if let binding = material.metallicRoughnessTexture { let s = try pixels(binding).at(uv); surface = [s.y, s.z] }
                    let glow = material.emissiveFactor * 255
                    result[Corner(place: SIMD3(Int(p.x.rounded()), Int(p.y.rounded()), Int(p.z.rounded())),
                                  color: SIMD4(color, Int((material.baseColorFactor.w * 255).rounded())), surface: surface,
                                  glow: SIMD3(Int(glow.x.rounded()), Int(glow.y.rounded()), Int(glow.z.rounded()))), default: 0] += 1
                }
            }
        }
        return result
    }

    private struct Written { var doc: DocumentSnapshot, join: MaterialJoinReport }

    private func write(_ format: ExchangeFormat, _ doc: DocumentSnapshot, joined: Bool) throws -> Written {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true), url = folder.appendingPathComponent("Scene.\(format.rawValue)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = doc.semanticHash()
        let report = try ExchangeRegistry.write(format, snapshot: doc, to: url, approved: Set(ExchangeLossCode.allCases), joinsColors: joined)
        XCTAssertEqual(doc.semanticHash(), before, "the project stays as it is")
        return Written(doc: try ExchangeRegistry.read(format, from: url, authorizedRoot: folder).snapshot, join: try XCTUnwrap(report.materialJoin))
    }

    /// Writes the scene both ways, reads both files back and compares every corner.
    @discardableResult
    private func same(_ format: ExchangeFormat, _ doc: DocumentSnapshot, file: StaticString = #filePath, line: UInt = #line) throws -> (apart: Written, joined: Written) {
        let apart = try write(format, doc, joined: false), joined = try write(format, doc, joined: true)
        let a = try corners(apart.doc), b = try corners(joined.doc)
        XCTAssertFalse(a.isEmpty, file: file, line: line)
        XCTAssertEqual(a.values.reduce(0, +), b.values.reduce(0, +), file: file, line: line)
        XCTAssertTrue(a == b, "\(a.filter { b[$0.key] != $0.value }.prefix(3)) became \(b.filter { a[$0.key] != $0.value }.prefix(3))", file: file, line: line)
        XCTAssertEqual(joined.doc.materials.count, joined.join.joinedMaterials, file: file, line: line)
        XCTAssertEqual([apart.join.joinedMaterials, apart.join.joinedDraws], [joined.join.joinedMaterials, joined.join.joinedDraws], "the hint keeps its promise", file: file, line: line)
        return (apart, joined)
    }

    private func color(_ i: Int, roughness: Double = 0.5, metal: Double = 0) -> MaterialResource {
        MaterialResource(name: "Color \(i)", baseColorFactor: [Double(i * 37 % 101) / 100, Double(i * 53 % 97) / 96, Double(i * 71 % 89) / 88, 1], metallicFactor: metal, roughnessFactor: roughness)
    }

    /// A strip of squares, each with a material of its own.
    private func strip(_ materials: [MaterialResource]) throws -> (DocumentSnapshot, ObjectID) {
        var doc = GameAssetFixtures.empty("Strip")
        let n = materials.count
        let mesh = try MeshHandle.buildFromRaw(
            positions: (0...n).flatMap { [SIMD3(Double($0) * 0.1, 0, 0), SIMD3(Double($0) * 0.1, 0.1, 0)] }, faceCornerCounts: Array(repeating: 4, count: n),
            faceVertexIndices: (0..<n).flatMap { i in [2 * i, 2 * i + 2, 2 * i + 3, 2 * i + 1].map(UInt32.init) },
            cornerUVs: (0..<n).flatMap { _ in [SIMD2<Float>(0, 1), [1, 1], [1, 0], [0, 0]] }, faceMaterialSlots: (0..<n).map(UInt32.init)).get().mesh
        for material in materials { doc.materials[material.id] = material }
        let id = GameAssetFixtures.add(mesh, name: "Strip", to: &doc, slots: materials.map(\.id))
        return (doc, id)
    }

    func testNineColorsBecomeOneMaterial() throws {
        let (doc, _) = try strip((0..<9).map { color($0) })
        for format in [ExchangeFormat.glb, .gltf, .fbx] {
            let made = try same(format, doc)
            XCTAssertEqual([made.joined.join.materials, made.joined.join.joinedMaterials, made.joined.join.draws, made.joined.join.joinedDraws], [9, 1, 9, 1], format.rawValue)
            XCTAssertEqual(made.joined.join.sentence, "9 materials become 1, and 9 draw calls become 1.")
            XCTAssertEqual(made.apart.join.sentence, "9 materials could become 1, and 9 draw calls could become 1.")
            XCTAssertEqual(made.joined.doc.images.count, 1, "equal roughness needs no second picture")
        }
    }

    func testRoughnessAndMetalJoinOnlyWhereTheFileCarriesThem() throws {
        let (doc, _) = try strip([color(1, roughness: 0.2), color(2, roughness: 0.2), color(3, roughness: 0.9, metal: 1), color(4, roughness: 0.9, metal: 1), color(5, roughness: 0.6)])
        XCTAssertEqual(try same(.glb, doc).joined.join.joinedMaterials, 1)
        let fbx = try same(.fbx, doc).joined.join
        XCTAssertEqual(fbx.joinedMaterials, 3)
        XCTAssertTrue(fbx.kept.contains { $0.contains("Color 5") })
    }

    /// Clothes join the same picture as the body that wears them.
    func testADressedCharacterJoinsItsClothes() throws {
        func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [.walk])).command, empty)
        let worn = try run(bare.dressCommand(Outfit.explorer.pieces, on: hero).command, bare)
        for format in [ExchangeFormat.glb, .fbx] {
            let made = try same(format, worn).joined
            print("JOIN", format, made.join.sentence, made.join.kept)
            XCTAssertLessThan(made.join.joinedMaterials, made.join.materials, format.rawValue)
            XCTAssertLessThan(made.join.joinedDraws, made.join.draws, format.rawValue)
            XCTAssertEqual(made.doc.skeletons.count, 1, format.rawValue)
            XCTAssertEqual(made.doc.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.count, 6, format.rawValue)
        }
    }

    func testGlassGlowTexturesAndBackSidesStayApart() throws {
        var glass = color(3), glow = color(4), leaf = color(5), textured = color(6), leaf2 = color(7)
        glass.alphaMode = .blend
        glass.baseColorFactor.w = 0.4
        glow.emissiveFactor = [1, 0.5, 0]
        (leaf.doubleSided, leaf2.doubleSided) = (true, true)
        let painted = try GameAssetFixtures.materials()
        textured.baseColorTexture = painted.materials.values.compactMap(\.baseColorTexture).first
        var (doc, _) = try strip([color(1), color(2), glass, glow, leaf, textured, leaf2])
        doc.images = painted.images
        for format in [ExchangeFormat.glb, .fbx] {
            let join = try same(format, doc).joined.join
            XCTAssertEqual(join.joinedMaterials, 5, "one sheet, one for back sides, and three of their own")
            XCTAssertEqual(join.kept.count, 3)
        }
    }

    func testPaintedFacesKeepTheirMaterial() throws {
        var (doc, id) = try strip((0..<4).map { color($0) })
        let mesh = try XCTUnwrap(doc.objects[id]?.kind.meshData.flatMap { doc.meshes[$0.meshID] })
        let first = try XCTUnwrap(mesh.faces.first { $0.materialSlot == 0 }?.id), painted = try mesh.fillingColor([1, 0, 0], faces: [first])
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        data.meshID = painted.meshID
        doc.meshes = [painted.meshID: painted]
        doc.objects[id]?.kind = .mesh(data)
        for format in [ExchangeFormat.glb, .fbx] {
            let join = try same(format, doc).joined.join
            XCTAssertEqual(join.joinedMaterials, 2)
            XCTAssertEqual(join.kept, ["‘Color 0’ is on a painted shape."])
        }
    }

    func testMoreColorsThanOneSheetHolds() throws {
        let many = (0..<300).map { MaterialResource(name: "M\($0)", baseColorFactor: [Double($0 % 20) / 19, Double($0 / 20) / 19, 0.5, 1]) }
        XCTAssertEqual(try same(.glb, try strip(many).0).joined.join.joinedMaterials, 2)
    }

    /// Bones, weights, face shapes, clips and detail levels all stay.
    func testCharacterKeepsBonesShapesAndLevels() throws {
        var doc = GameAssetFixtures.empty("Hero")
        let hero = ObjectID()
        doc = try DocumentReducer.apply(command: doc.characterCommand(.init(), name: "Hero", objectID: hero, moves: .init(moves: [.walk])).command, to: doc, selection: .init()).get().snapshot
        var data = try XCTUnwrap(doc.objects[hero]?.kind.meshData)
        let mesh = try XCTUnwrap(doc.meshes[data.meshID]), top = mesh.vertices.map(\.position.y).max() ?? 0
        data.shapeKeys = [ShapeKey(name: "Smile", weight: 0, vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.filter { $0.position.y > top * 0.85 }.map { ($0.id, SIMD3(0.02, 0, 0.01)) }))]
        doc.objects[hero]?.kind = .mesh(data)
        doc.objects[hero]?.gameAsset = GameAssetSpec(levels: [.init(source: .reduced(ratio: 0.5), screenCoverage: 0.3)], collisions: [.init(geometry: .convexHull(source: nil))])
        for format in [ExchangeFormat.glb, .fbx] {
            let made = try same(format, doc)
            XCTAssertGreaterThan(made.joined.join.materials, 4)
            // The eyes shine more than the rest, which only GLB can put in a picture.
            XCTAssertEqual(made.joined.join.joinedMaterials, format == .glb ? 1 : 2, "\(made.joined.join.kept)")
            func facts(_ doc: DocumentSnapshot) throws -> [[Int]] {
                try doc.objects.values.compactMap { object -> [Int]? in
                    guard let data = object.kind.meshData, let mesh = doc.meshes[data.meshID] else { return nil }
                    let weights = data.skinBinding?.vertexWeights.values.reduce(0.0) { $0 + Double($1.weights.x) * Double($1.jointIndices.x + 1) } ?? 0
                    let moved = data.shapeKeys.flatMap(\.vertexDeltas.values).filter { simd_length($0) > 1e-6 }.count
                    return [mesh.faceCount, mesh.vertexCount, Int((weights * 10).rounded()), data.shapeKeys.count, moved]
                }.sorted { $0.lexicographicallyPrecedes($1) }
            }
            XCTAssertEqual(try facts(made.apart.doc), try facts(made.joined.doc), format.rawValue)
            XCTAssertTrue(try facts(made.joined.doc).contains { $0[2] > 0 && $0[4] > 0 }, "bones and a face shape arrived")
            XCTAssertEqual(made.apart.doc.clips.count, made.joined.doc.clips.count)
            XCTAssertEqual(made.apart.doc.skeletons.values.map(\.joints.count), made.joined.doc.skeletons.values.map(\.joints.count))
        }
    }

    /// Objects and placed copies from geometry nodes share one material and stay separate.
    func testStreetSharesOneMaterial() throws {
        var (doc, first) = try strip((0..<4).map { color($0) })
        let data = try XCTUnwrap(doc.objects[first]?.kind.meshData)
        for i in 1..<5 {
            let house = SceneObject(name: "House \(i)", collectionID: doc.rootCollectionID, transform: Transform(translation: [Double(i), 0, 0]), kind: .mesh(data))
            doc.objects[house.id] = house
            doc.objectOrder.append(house.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(house.id)
        }
        let ground = MeshHandle.plane(width: 10, depth: 10, segX: 4, segZ: 4), grass = color(9)
        doc.materials[grass.id] = grass
        let forest = GameAssetFixtures.add(ground, name: "Forest", to: &doc, slots: [grass.id])
        doc.objects[forest]?.kind = .mesh(MeshObjectData(meshID: ground.meshID, materialSlots: [grass.id], geometryGraph: .makeForestPreset(count: 8, coverage: 1)))
        for format in [ExchangeFormat.glb, .fbx] {
            let made = try same(format, doc)
            XCTAssertLessThan(made.joined.join.joinedDraws, made.joined.join.draws)
            XCTAssertEqual(made.joined.join.joinedMaterials, 1, "trees in many tints share it too")
            XCTAssertGreaterThan(made.joined.join.materials, format == .glb ? 8 : 4)
            XCTAssertEqual(made.apart.doc.objects.count, made.joined.doc.objects.count)
        }
    }

    /// A game samples smaller copies of a picture from far away. No swatch may take color from its neighbor there.
    func testSmallCopiesKeepEveryColorPure() throws {
        for (count, small) in [(9, 4), (60, 8), (200, 16)] {
            let materials = (0..<count).map { MaterialResource(name: "M\($0)", baseColorFactor: [Double($0 % 15) / 14, Double($0 / 15) / 14, Double($0 % 7) / 6, 1], roughnessFactor: Double($0 % 5) / 4) }
            let made = try write(.glb, try strip(materials).0, joined: true)
            let full = try corners(made.doc)
            XCTAssertGreaterThan(Set(full.keys.map(\.color)).count, min(count, 100) - 1)
            XCTAssertEqual(full, try corners(made.doc, smallCopy: small), "\(count) colors at \(small) pixels")
            for binding in made.doc.materials.values.flatMap(\.allTextureBindings) { XCTAssertEqual([binding.minFilter, binding.magFilter], [.nearest, .nearest]) }
        }
    }

    func testASceneWithoutPlainColorsStaysTheSame() throws {
        let (doc, _) = try strip([color(1)])
        let join = try same(.glb, doc).joined.join
        XCTAssertFalse(join.saves)
        XCTAssertEqual(join.sentence, "There are no plain colors to join here.")
        XCTAssertEqual(try write(.glb, doc, joined: true).doc.images.count, 0)
    }
}
