import PolyCore
import PolyEvaluation
import XCTest
import simd

/// What setting up paint does to materials: other objects that share them, looks made by nodes, and transparency.
final class PaintMaterialTests: XCTestCase {
    private func solid(_ rgba: [UInt8], size: Int = 16) throws -> PolyCore.ImageResource {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data((0..<size * size).flatMap { _ in rgba }), width: size, height: size, preserveAlpha: true).get()
        return PolyCore.ImageResource(name: "Solid", format: .png, width: size, height: size, encodedBytes: png)
    }
    /// A square with its own UV square, moved by `tile` squares to the right.
    private func square(tile: Float = 0) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: [[-1, -1, 0], [1, -1, 0], [1, 1, 0], [-1, 1, 0]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                    cornerUVs: [[tile + 0.1, 0.9], [tile + 0.9, 0.9], [tile + 0.9, 0.1], [tile + 0.1, 0.1]]).get().mesh
    }
    private func scene(_ meshes: [MeshHandle], _ material: MaterialResource, images: [PolyCore.ImageResource] = []) -> (doc: DocumentSnapshot, ids: [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty(name: "Paint"), ids = [ObjectID]()
        doc.materials[material.id] = material
        for image in images { doc.images[image.id] = image }
        for (i, mesh) in meshes.enumerated() {
            let object = SceneObject(name: "Part \(i)", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            ids.append(object.id)
        }
        doc.objectOrder = ids
        doc.collections[doc.rootCollectionID]?.objectIDs = ids
        return (doc, ids)
    }
    private func setUp(_ target: PaintTarget, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        let command = try target.command("Set Up", to: target.stack.applying(.add(PaintLayer(name: "Paint"))), compositor: PaintCompositor(images: target.images))
        return try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
    }

    func testPaintingOneObjectKeepsTheTilesOfTheOthers() throws {
        let a = try solid([200, 0, 0, 255]), b = try solid([0, 200, 0, 255]), c = try solid([0, 0, 200, 255])
        let shared = MaterialResource(name: "Tiles", baseColorFactor: .one, baseColorTexture: TextureBinding(imageID: a.id, udimTiles: [1002: b.id, 1003: c.id]))
        let (doc, ids) = scene([try square(), try square(tile: 2)], shared, images: [a, b, c])
        let target = try PaintTarget(objectID: ids[0], slot: 0, in: doc), layer = PaintLayer(name: "Paint"), compositor = PaintCompositor(images: target.images)
        let stack = try target.stack.applying(.add(layer)).filling(.faces(Set(doc.meshes.values.flatMap { $0.faces.map { UInt64($0.id) } })), layer: layer.id, values: .init(color: [1, 1, 0]), surface: target.surface(in: doc), slot: 0, compositor: compositor)
        let now = try DocumentReducer.apply(command: target.command("Fill", to: stack, compositor: compositor), to: doc, selection: .init()).get().snapshot
        let binding = try XCTUnwrap(now.materials[shared.id]?.baseColorTexture)
        XCTAssertEqual(Set(binding.udimTiles?.keys.map { $0 } ?? []), [1002, 1003])
        let other = try XCTUnwrap(binding.udimTiles?[1003].flatMap { now.images[$0] })
        XCTAssertEqual(Array(try XCTUnwrap(ColorService.decodeRGBA8(data: other.encodedBytes, isSRGB: true)).bytes[..<3]), [0, 0, 200])
    }

    func testSharedMaterialIsNotUnwrappedOrBakedForOneObject() throws {
        let a = try solid([200, 0, 0, 255]), pictured = MaterialResource(name: "Pictured", baseColorTexture: TextureBinding(imageID: a.id))
        var (doc, ids) = scene([.cube(), try square()], pictured, images: [a])
        XCTAssertThrowsError(try PaintTarget(objectID: ids[0], slot: 0, in: doc, size: 256, unwrap: true)) { XCTAssertTrue($0.localizedDescription.contains("Make Its Own"), $0.localizedDescription) }
        var noded = MaterialResource(name: "Nodes")
        noded.shaderGraph = MaterialPreset.metal.graph()
        (doc, ids) = scene([try square(), try square()], noded)
        XCTAssertThrowsError(try PaintTarget(objectID: ids[0], slot: 0, in: doc, size: 256))
        // A material of its own is fine.
        doc.objects[ids[1]] = nil
        doc.objectOrder = [ids[0]]
        XCTAssertNoThrow(try PaintTarget(objectID: ids[0], slot: 0, in: doc, size: 256))
    }

    func testNodesKeepTheirGlowGlassAndSheen() throws {
        for kind in [MaterialPreset.emission, .glass, .anisotropy, .volume, .subsurface] {
            var material = MaterialResource(name: "Nodes", alphaMode: kind.alphaMode)
            material.shaderGraph = kind.graph()
            material.shaderGraph?.program?.baked = false
            let wanted = try MaterialIR.compile(material: material).resolvedMaterial(from: material)
            let (doc, ids) = scene([try square()], material)
            let target = try PaintTarget(objectID: ids[0], slot: 0, in: doc, size: 256)
            let now = try setUp(target, doc), made = try XCTUnwrap(now.materials[material.id])
            XCTAssertNil(made.shaderGraph)
            XCTAssertEqual(made.emissiveFactor, wanted.emissiveFactor, "\(kind)")
            XCTAssertEqual(made.transmissionFactor, wanted.transmissionFactor, "\(kind)")
            XCTAssertEqual(made.ior, wanted.ior, "\(kind)")
            XCTAssertEqual(made.anisotropy, wanted.anisotropy, "\(kind)")
            XCTAssertEqual(made.volumeDensity, wanted.volumeDensity, "\(kind)")
            XCTAssertEqual(made.subsurfaceFactor, wanted.subsurfaceFactor, "\(kind)")
            let stack = try XCTUnwrap(now.paintStacks[material.id])
            let back = try DocumentReducer.apply(command: .setPaintLayers(.remove(stack, from: material.id, keepingMaps: false)), to: now, selection: .init()).get().snapshot
            XCTAssertEqual(back.materials, doc.materials, "\(kind) comes back exactly.")
        }
    }

    func testBakedTransparencyCountsOnce() throws {
        let a = try solid([200, 0, 0, 255]), b = try solid([0, 128, 0, 255])
        let mesh = try square().addingUVLayer(name: "Second", coordinates: [[0.1, 0.9], [0.9, 0.9], [0.9, 0.1], [0.1, 0.1]])
        let second = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Second" }).id
        var material = MaterialResource(name: "Film", baseColorFactor: [1, 1, 1, 0.5], baseColorTexture: TextureBinding(imageID: a.id),
                                        metallicRoughnessTexture: TextureBinding(imageID: b.id, uvLayerID: second))
        material.alphaMode = .blend
        let (doc, ids) = scene([mesh], material, images: [a, b])
        let target = try PaintTarget(objectID: ids[0], slot: 0, in: doc, size: 256)
        XCTAssertTrue(target.stack.isBaseMade)
        let now = try setUp(target, doc), made = try XCTUnwrap(now.materials[material.id])
        let image = try XCTUnwrap(made.baseColorTexture.flatMap { now.images[$0.imageID] })
        let alpha = Double(try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true)).bytes[(128 * 256 + 128) * 4 + 3]) / 255
        XCTAssertEqual(alpha * made.baseColorFactor.w, 0.5, accuracy: 0.01)
    }

    func testRemovingTheLastLayerRestoresNodes() throws {
        var material = MaterialResource(name: "Nodes")
        material.shaderGraph = MaterialPreset.metal.graph()
        let (doc, ids) = scene([try square()], material)
        let now = try setUp(PaintTarget(objectID: ids[0], slot: 0, in: doc, size: 256), doc)
        let target = try PaintTarget(objectID: ids[0], slot: 0, in: now), last = try XCTUnwrap(target.stack.layers.first).id
        let command = try target.command("Remove", to: target.stack.applying(.remove(last)), compositor: PaintCompositor(images: target.images))
        let back = try DocumentReducer.apply(command: command, to: now, selection: .init()).get().snapshot
        XCTAssertEqual(back.materials, doc.materials)
        XCTAssertTrue(back.images.isEmpty)
        XCTAssertTrue(back.paintStacks.isEmpty)
    }
}
