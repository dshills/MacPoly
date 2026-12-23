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
    private func square(tile: Float = 0, inset e: Float = 0.1) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: [[-1, -1, 0], [1, -1, 0], [1, 1, 0], [-1, 1, 0]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                                    cornerUVs: [[tile + e, 1 - e], [tile + 1 - e, 1 - e], [tile + 1 - e, e], [tile + e, e]]).get().mesh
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

    /// The object fills its square up to the border, right beside the square of the other one.
    func testFillAndStrokeLeaveTheSquareOfAnotherObjectAlone() throws {
        let a = try solid([200, 0, 0, 255], size: 64), b = try solid([0, 200, 0, 255], size: 64), c = try solid([0, 0, 200, 255], size: 64)
        let shared = MaterialResource(name: "Tiles", baseColorFactor: .one, baseColorTexture: TextureBinding(imageID: a.id, udimTiles: [1002: b.id, 1003: c.id]))
        var (doc, ids) = scene([try square(inset: 0), try square(tile: 1, inset: 0)], shared, images: [a, b, c])
        func pixels(_ tile: Int) throws -> [UInt8] {
            let binding = try XCTUnwrap(doc.materials[shared.id]?.baseColorTexture), id = tile == 1001 ? binding.imageID : try XCTUnwrap(binding.udimTiles?[tile])
            return Array(try XCTUnwrap(ColorService.decodeRGBA8(data: try XCTUnwrap(doc.images[id]).encodedBytes, isSRGB: true)).bytes)
        }
        let own = try pixels(1001), others = [try pixels(1002), try pixels(1003)], layer = PaintLayer(name: "Paint")
        func paint(_ change: (PaintStack, PaintSurface, PaintCompositor) throws -> PaintStack) throws {
            let target = try PaintTarget(objectID: ids[0], slot: 0, in: doc), compositor = PaintCompositor(images: target.images)
            let stack = target.stack.layers.isEmpty ? try target.stack.applying(.add(layer)) : target.stack
            doc = try DocumentReducer.apply(command: target.command("Paint", to: change(stack, target.surface(in: doc), compositor), compositor: compositor), to: doc, selection: .init()).get().snapshot
        }
        try paint { try $0.filling(.object, layer: layer.id, values: .init(color: [1, 1, 0]), surface: $1, slot: 0, compositor: $2) }
        let filled = try pixels(1001)
        XCTAssertNotEqual(filled, own)
        XCTAssertEqual([try pixels(1002), try pixels(1003)], others, "The fill stays in its own square.")
        let view = try XCTUnwrap(PaintView(viewProjection: simd_double4x4(rows: [[0.5, 0, 0, 0], [0, 0.5, 0, 0], [0, 0, -0.05, 0.5], [0, 0, 0, 1]]), size: [200, 200]))
        try paint { stack, surface, compositor in
            var brush = PaintBrush()
            (brush.radius, brush.values) = (30, PaintValues(color: [1, 0, 1]))
            let stroke = try PaintStroke(stack: stack, layer: layer.id, surface: surface, slot: 0, compositor: compositor, brush: brush, view: view)
            // The square covers 50 to 150. The stroke runs along both of its sides.
            for place in [SIMD2(50.0, 60.0), [148, 60], [148, 145], [55, 145]] { try stroke.move(to: place) }
            return try stroke.result()
        }
        XCTAssertNotEqual(try pixels(1001), filled)
        XCTAssertEqual([try pixels(1002), try pixels(1003)], others, "The stroke stays in its own square.")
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
