import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// Images that have more points than the screen can show.
final class TextureBudgetTests: XCTestCase {
    private typealias Image = PolyCore.ImageResource
    private var doc = DocumentSnapshot.makeEmpty(name: "Budget")

    private func image(_ name: String, _ width: Int, _ height: Int? = nil, srgb: Bool = false, _ pixel: (Int, Int) -> SIMD4<UInt8> = { _, _ in [120, 90, 60, 255] }) throws -> Image {
        let height = height ?? width
        var data = Data(capacity: width * height * 4)
        for y in 0..<height { for x in 0..<width { let p = pixel(x, y); data.append(contentsOf: [p.x, p.y, p.z, p.w]) } }
        let image = Image(name: name, format: .png, width: width, height: height,
                          encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: data, width: width, height: height, isSRGB: srgb, preserveAlpha: true).get())
        doc.images[image.id] = image
        return image
    }

    /// A square of one meter that shows its whole image once, or `tiles` times along each side.
    private func square(_ name: String, _ material: MaterialResource, pixels: Int?, tiles: Float = 1, scale: Double = 1) throws -> ObjectID {
        let mesh = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                               cornerUVs: [[0, 0], [tiles, 0], [tiles, tiles], [0, tiles]]).get().mesh
        doc.meshes[mesh.meshID] = mesh
        doc.materials[material.id] = material
        var object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        object.transform.scale = SIMD3(repeating: scale)
        object.gameAsset = pixels.map { GameAssetSpec(screenPixels: $0) }
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    private func sides(_ id: ObjectID) -> [Int] {
        (TextureBudget.find([id], in: doc)[id]?.oversized ?? []).map(\.enoughWidth)
    }

    func testAnImageIsBroughtDownToWhatTheScreenShowsAndNoFurther() throws {
        let bark = try image("Bark", 1024)
        let id = try square("Sign", MaterialResource(name: "Wood", baseColorTexture: TextureBinding(imageID: bark.id)), pixels: 256)
        let budget = try XCTUnwrap(TextureBudget.find([id], in: doc)[id])
        XCTAssertEqual(budget.memory, 1024 * 1024 * 4 / 3)
        XCTAssertEqual(budget.oversized.map(\.enoughWidth), [256])
        XCTAssertEqual(budget.saving, 1024 * 1024 * 4 / 3 - 256 * 256 * 4 / 3)
        // One more pixel, and the smaller image would blur.
        doc.objects[id]?.gameAsset?.screenPixels = 257
        XCTAssertEqual(sides(id), [512])
        // A Full HD screen by default.
        doc.objects[id]?.gameAsset = nil
        XCTAssertEqual(sides(id), [])
        XCTAssertNil(try TextureBudget.fitting([id], in: doc))
        // How large the object is in the world does not matter, only how large it gets on screen.
        doc.objects[id]?.gameAsset = GameAssetSpec(screenPixels: 256)
        doc.objects[id]?.transform.scale = [7, 7, 7]
        XCTAssertEqual(sides(id), [256])
    }

    func testRepeatsNeedFewerPoints() throws {
        let brick = try image("Brick", 1024)
        let id = try square("Wall", MaterialResource(name: "Brick", baseColorTexture: TextureBinding(imageID: brick.id)), pixels: 1024, tiles: 4)
        XCTAssertEqual(sides(id), [256])
    }

    func testAnImageStaysAsLargeAsItsMostDemandingUserNeeds() throws {
        let atlas = try image("Atlas", 1024), material = MaterialResource(name: "Set", baseColorTexture: TextureBinding(imageID: atlas.id))
        let small = try square("Mug", material, pixels: 64)
        XCTAssertEqual(sides(small), [64])
        _ = try square("Table", material, pixels: 512)
        XCTAssertEqual(sides(small), [512])
        _ = try square("Poster", material, pixels: 1024)
        XCTAssertEqual(sides(small), [])
    }

    func testOneStepShrinksAndKeepsColorDirectionAndCutouts() throws {
        // Black and white points mix to the gray that the eye sees from afar, not to the middle of the numbers.
        let color = try image("Checks", 64, srgb: true) { x, y in (x + y) % 2 == 0 ? [255, 255, 255, 255] : [0, 0, 0, 255] }
        let bumps = try image("Bumps", 64) { x, _ in x % 2 == 0 ? [218, 128, 218, 255] : [38, 128, 218, 255] }
        let material = MaterialResource(name: "Cloth", baseColorTexture: TextureBinding(imageID: color.id), normalTexture: TextureBinding(imageID: bumps.id))
        let id = try square("Flag", material, pixels: 32)
        let command = try XCTUnwrap(TextureBudget.fitting([id], in: doc))
        let after = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
        for old in [color, bumps] {
            let new = try XCTUnwrap(after.images[old.id])
            XCTAssertEqual([new.width, new.height], [32, 32])
            XCTAssertEqual(new.name, old.name)
            XCTAssertNotEqual(new.sha256, old.sha256)
        }
        let gray = try XCTUnwrap(ColorService.decodeRGBA8(data: XCTUnwrap(after.images[color.id]).encodedBytes, isSRGB: true)).bytes
        XCTAssertEqual(Double(gray[0]), 188, accuracy: 2)
        let up = try XCTUnwrap(ColorService.decodeRGBA8(data: XCTUnwrap(after.images[bumps.id]).encodedBytes, isSRGB: false)).bytes
        XCTAssertEqual(Double(up[2]), 255, accuracy: 1, "directions keep their length")
        XCTAssertEqual(Double(up[0]), 128, accuracy: 2)
        // Nothing is left to do.
        doc = after
        XCTAssertNil(try TextureBudget.fitting([id], in: doc))

        let leaf = try image("Leaf", 64) { x, _ in x < 32 ? [40, 160, 40, 255] : [40, 160, 40, 0] }
        let tree = try square("Leaf", MaterialResource(name: "Leaf", baseColorTexture: TextureBinding(imageID: leaf.id)), pixels: 32)
        let cut = try DocumentReducer.apply(command: XCTUnwrap(TextureBudget.fitting([tree], in: doc)), to: doc, selection: SelectionState()).get().snapshot
        let bytes = try XCTUnwrap(ColorService.decodeRGBA8(data: XCTUnwrap(cut.images[leaf.id]).encodedBytes, isSRGB: true)).bytes
        XCTAssertEqual([bytes[3], bytes[31 * 4 + 3]], [255, 0])
    }

    func testImagesWithASizeOfTheirOwnStayAsTheyAre() throws {
        func keeps(_ name: String, line: UInt = #line, _ change: (inout MaterialResource, Image) throws -> Void) throws {
            let picture = try image(name, 512)
            var material = MaterialResource(name: name, baseColorTexture: TextureBinding(imageID: picture.id))
            let id = try square(name, material, pixels: 32)
            XCTAssertEqual(sides(id), [32], line: line)
            try change(&material, picture)
            doc.materials[material.id] = material
            XCTAssertEqual(sides(id), [], name, line: line)
            XCTAssertNil(try TextureBudget.fitting([id], in: doc), line: line)
        }
        try keeps("Real size") { material, _ in material.realSize = RealSize(meters: 1) }
        try keeps("Tiles") { material, picture in material.baseColorTexture?.udimTiles = [1002: picture.id] }
        try keeps("Two jobs") { material, picture in material.normalTexture = TextureBinding(imageID: picture.id) }
        try keeps("Sky") { [self] _, picture in doc.environment.hdriImageID = picture.id }
    }

    func testTheSettingIsCheckedAndNeedsNoOtherPart() throws {
        let id = try square("Sign", MaterialResource(name: "Plain"), pixels: 512)
        XCTAssertFalse(try XCTUnwrap(doc.objects[id]?.gameAsset).isEmpty)
        XCTAssertFalse(try XCTUnwrap(doc.objects[id]?.gameAsset).hasParts)
        for wrong in [15, 8193, -1] {
            guard case .failure = DocumentReducer.apply(command: .setGameAsset(objectID: id, spec: GameAssetSpec(screenPixels: wrong)), to: doc, selection: SelectionState()) else {
                return XCTFail("\(wrong) pixels were taken")
            }
        }
    }
}
