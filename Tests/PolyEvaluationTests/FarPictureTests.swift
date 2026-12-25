import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// Flat cards that stand in for a prop far away.
final class FarPictureTests: XCTestCase {
    private var doc = DocumentSnapshot.makeEmpty(name: "Far")

    /// A box with a color for each side: +X red, -X green, +Y blue, -Y white, +Z yellow, -Z black.
    private func box(_ size: SIMD3<Double> = .one, scale: SIMD3<Double> = .one, metal: Double = 0) throws -> ObjectID {
        let h = size / 2
        var points = [SIMD3<Double>](), slots = [UInt32]()
        for axis in 0..<3 { for sign in [1.0, -1] {
            var n = SIMD3<Double>.zero, u = SIMD3<Double>.zero
            n[axis] = sign
            u[(axis + 1) % 3] = 1
            let v = simd_cross(n, u)
            points += [n - u - v, n + u - v, n + u + v, n - u + v].map { $0 * h }
            slots.append(UInt32(slots.count))
        } }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [UInt32](repeating: 4, count: 6), faceVertexIndices: (0..<24).map { $0 }, faceMaterialSlots: slots).get().mesh
        let colors: [SIMD3<Double>] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 1], [1, 1, 0], [0, 0, 0]]
        let materials = colors.map { MaterialResource(name: "Side", baseColorFactor: SIMD4($0, 1), metallicFactor: metal, roughnessFactor: 0.4) }
        for material in materials { doc.materials[material.id] = material }
        return add("Box", mesh, materials.map(\.id), scale: scale)
    }

    private func add(_ name: String, _ mesh: MeshHandle, _ materials: [MaterialID], scale: SIMD3<Double> = .one) -> ObjectID {
        doc.meshes[mesh.meshID] = mesh
        var object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: materials)))
        object.transform.scale = scale
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    private func draw(_ id: ObjectID, cards: Int? = nil, fromAbove: Bool? = nil, coverage: Double? = nil) throws {
        doc = try DocumentReducer.apply(command: FarPictureMaker.command(for: id, cards: cards, fromAbove: fromAbove, coverage: coverage, in: doc), to: doc, selection: SelectionState()).get().snapshot
    }

    private struct Cards {
        let object: SceneObject, data: MeshObjectData, mesh: MeshHandle, material: MaterialResource
        let positions: [SIMD3<Double>], uvs: [SIMD2<Double>]
    }

    private func cards(_ id: ObjectID) throws -> Cards {
        let object = try XCTUnwrap(doc.objects[id]?.gameAsset?.levels.last?.source.objectID.flatMap { doc.objects[$0] }), data = try XCTUnwrap(object.kind.meshData)
        let mesh = try XCTUnwrap(doc.meshes[data.meshID]), shape = try SurfaceShape(mesh)
        return Cards(object: object, data: data, mesh: mesh, material: try XCTUnwrap(data.materialSlots[0].flatMap { doc.materials[$0] }),
                     positions: shape.positions.map { SIMD3<Double>($0) }, uvs: try shape.uv(mesh.renderUVLayerID).map { SIMD2<Double>($0) })
    }

    private func pixel(_ binding: TextureBinding?, _ uv: SIMD2<Double>, srgb: Bool = false) throws -> SIMD4<Double> {
        let image = try XCTUnwrap(binding.flatMap { doc.images[$0.imageID] }), read = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb))
        let i = (min(image.height - 1, Int(uv.y * Double(image.height))) * image.width + min(image.width - 1, Int(uv.x * Double(image.width)))) * 4
        return SIMD4(Double(read.bytes[i]), Double(read.bytes[i + 1]), Double(read.bytes[i + 2]), Double(read.bytes[i + 3])) / 255
    }

    func testEachSideOfTheCardsShowsThatSideOfTheObject() throws {
        let id = try box([1, 2, 1])
        try draw(id, fromAbove: true)
        let made = try cards(id)
        XCTAssertEqual(made.mesh.faceCount, 5)
        XCTAssertFalse(made.object.renderVisible)
        XCTAssertEqual(made.material.alphaMode, .mask(cutoff: 0.5))
        let expected: [(SIMD3<Double>, SIMD3<Double>)] = [([0, 0, 1], [1, 1, 0]), ([0, 0, -1], [0, 0, 0]), ([1, 0, 0], [1, 0, 0]), ([-1, 0, 0], [0, 1, 0]), ([0, 1, 0], [0, 0, 1])]
        for (face, side) in expected.enumerated() {
            let p = (0..<4).map { made.positions[face * 4 + $0] }, uv = (0..<4).map { made.uvs[face * 4 + $0] }
            XCTAssertLessThan(simd_distance(simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0])), side.0), 1e-6, "card \(face)")
            let color = try pixel(made.material.baseColorTexture, (uv[0] + uv[2]) / 2, srgb: true)
            XCTAssertLessThan(simd_distance(SIMD3(color.x, color.y, color.z), side.1), 0.02, "card \(face)")
            XCTAssertEqual(color.w, 1)
            let bump = try pixel(made.material.normalTexture, (uv[0] + uv[2]) / 2)
            XCTAssertLessThan(simd_distance(SIMD3(bump.x, bump.y, bump.z), [0.5, 0.5, 1]), 0.01)
        }
        XCTAssertNil(made.material.metallicRoughnessTexture, "one finish needs no image")
        XCTAssertEqual(made.material.roughnessFactor, 0.4, accuracy: 0.01)
        let bounds = made.mesh.bounds
        XCTAssertLessThan(simd_distance(bounds.max - bounds.min, [1, 2, 1]), 1e-5)
    }

    func testOutlinesShinePicturesAndWayUp() throws {
        // A triangle whose tip points up and that leans to its right, so a mirrored or upturned picture would show.
        let image = PolyCore.ImageResource(name: "Metal", format: .png, width: 1, height: 1,
                                           encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([255, 128, 255, 255]), width: 1, height: 1, isSRGB: false).get())
        doc.images[image.id] = image
        let material = MaterialResource(name: "Sail", baseColorFactor: [1, 1, 1, 1], metallicFactor: 1, roughnessFactor: 1, metallicRoughnessTexture: TextureBinding(imageID: image.id))
        doc.materials[material.id] = material
        let mesh = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [1, 1, 0]], faceCornerCounts: [3], faceVertexIndices: [0, 1, 2], cornerUVs: [[0, 0], [1, 0], [1, 1]]).get().mesh
        let id = add("Sail", mesh, [material.id])
        try draw(id, coverage: 0.2)
        let made = try cards(id)
        XCTAssertEqual(made.mesh.faceCount, 2, "a flat sail has no card from its side")
        let a = made.uvs[0], u = made.uvs[1] - a, v = made.uvs[3] - a
        XCTAssertEqual(try pixel(made.material.baseColorTexture, a + u * 0.75 + v * 0.25).w, 1)
        XCTAssertEqual(try pixel(made.material.baseColorTexture, a + u * 0.25 + v * 0.75).w, 0)
        XCTAssertEqual(made.material.metallicFactor, 1, accuracy: 0.01)
        XCTAssertEqual(made.material.roughnessFactor, 128.0 / 255, accuracy: 0.01)
        // The back faces away and stays clear, since the material hides back sides.
        let back = (made.uvs[4] + made.uvs[6]) / 2
        XCTAssertEqual(try pixel(made.material.baseColorTexture, back).w, 0)
    }

    func testThinPartsKeepTheAreaTheyCover() throws {
        // Bars a third of an image point wide would vanish with an ordinary cut.
        let count = 40, width = 1.0 / 324
        let points = (0..<count).flatMap { i -> [SIMD3<Double>] in
            let x = Double(i) / Double(count)
            return [[x, 0, 0], [x + width, 0, 0], [x + width, 1, 0], [x, 1, 0]]
        }
        let material = MaterialResource(name: "Iron")
        doc.materials[material.id] = material
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [UInt32](repeating: 4, count: count), faceVertexIndices: (0..<UInt32(count * 4)).map { $0 }).get().mesh
        let id = add("Fence", mesh, [material.id])
        try draw(id, cards: 1)
        let made = try cards(id), image = try XCTUnwrap(made.material.baseColorTexture.flatMap { doc.images[$0.imageID] })
        let bytes = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true)).bytes
        let left = Int(made.uvs[0].x * Double(image.width)), right = Int(made.uvs[1].x * Double(image.width)), top = Int(made.uvs[3].y * Double(image.height)), bottom = Int(made.uvs[0].y * Double(image.height))
        var solid = 0
        for y in top..<bottom { for x in left..<right where bytes[(y * image.width + x) * 4 + 3] >= 128 { solid += 1 } }
        let share = Double(solid) / Double((right - left) * (bottom - top)), truth = Double(count) * width
        XCTAssertGreaterThan(share, truth * 0.6)
        XCTAssertLessThan(share, truth * 1.6)
    }

    func testCardsFitAnObjectThatIsStretched() throws {
        let id = try box(scale: [2, 3, 0.5])
        try draw(id)
        let made = try cards(id), size = made.mesh.bounds.max - made.mesh.bounds.min
        XCTAssertLessThan(simd_distance(size, .one), 1e-5, "the cards carry the scale of their object")
        XCTAssertEqual(made.object.transform.scale, [2, 3, 0.5])
        let front = (made.uvs[2] - made.uvs[0]) * SIMD2(Double(try sheet(made).width), Double(try sheet(made).height))
        XCTAssertEqual(abs(front.y / front.x), 1.5, accuracy: 0.05)
    }

    private func sheet(_ made: Cards) throws -> PolyCore.ImageResource { try XCTUnwrap(made.material.baseColorTexture.flatMap { doc.images[$0.imageID] }) }

    func testDrawingAgainKeepsTheSameCardsAndKnowsWhatChanged() throws {
        let id = try box()
        doc.objects[id]?.gameAsset = GameAssetSpec(levels: GameAssetSpec.generatedLevels(), cullCoverage: 0.01)
        let levels = try XCTUnwrap(doc.objects[id]?.gameAsset?.levels.count)
        try draw(id)
        let first = try cards(id), objects = doc.objects.count, materials = doc.materials.count
        let level = try XCTUnwrap(doc.objects[id]?.gameAsset?.levels.last)
        XCTAssertEqual(doc.objects[id]?.gameAsset?.levels.count, levels + 1)
        XCTAssertGreaterThan(level.screenCoverage, 0.01)
        XCTAssertFalse(FarPictureMaker.isOutdated(id, in: doc))

        // Where it stands and what it is called change nothing.
        doc.objects[id]?.transform.translation = [4, 0, 1]
        doc.objects[id]?.name = "Crate"
        XCTAssertFalse(FarPictureMaker.isOutdated(id, in: doc))
        let paint = try XCTUnwrap(doc.objects[id]?.kind.meshData?.materialSlots[4])
        doc.materials[paint]?.baseColorFactor = [0, 1, 1, 1]
        XCTAssertTrue(FarPictureMaker.isOutdated(id, in: doc))
        XCTAssertEqual(GameAssetRealization(doc, owners: [id]).outdatedPictures, [id])

        try draw(id, cards: 3)
        XCTAssertFalse(FarPictureMaker.isOutdated(id, in: doc))
        let second = try cards(id)
        XCTAssertEqual([second.object.id.uuidString, second.data.meshID.uuidString, second.material.id.uuidString],
                       [first.object.id.uuidString, first.data.meshID.uuidString, first.material.id.uuidString])
        XCTAssertEqual(second.mesh.faceCount, 6)
        XCTAssertEqual([doc.objects.count, doc.materials.count], [objects, materials])
        let color = try pixel(second.material.baseColorTexture, (second.uvs[0] + second.uvs[2]) / 2, srgb: true)
        XCTAssertLessThan(simd_distance(color, [0, 1, 1, 1]), 0.02)

        // Cards that take over much earlier need sharper pictures.
        let last = try XCTUnwrap(doc.objects[id]?.gameAsset?.levels.last)
        doc.objects[id]?.gameAsset?.levels = [last]
        doc.objects[id]?.gameAsset?.levels[0].screenCoverage = 0.5
        XCTAssertTrue(FarPictureMaker.isOutdated(id, in: doc))
    }

    func testTheLevelIsBuiltWithoutRemarks() throws {
        let id = try box([1, 0.3, 2])
        try draw(id)
        let made = GameAssetRealization(doc, owners: [id])
        XCTAssertEqual(made.errors.map(\.message), [])
        XCTAssertEqual(made.warnings.map(\.message), [])
        XCTAssertEqual(made.assets[id]?.levels.count, 1)
    }

    func testWrongSettingsAreRefused() throws {
        let id = try box()
        for count in [0, 4] { XCTAssertThrowsError(try FarPictureMaker.command(for: id, cards: count, in: doc)) }
        for coverage in [0, 1, Double.nan] { XCTAssertThrowsError(try FarPictureMaker.command(for: id, coverage: coverage, in: doc)) }
        doc.objects[id]?.locked = true
        XCTAssertThrowsError(try FarPictureMaker.command(for: id, in: doc))
    }
}
