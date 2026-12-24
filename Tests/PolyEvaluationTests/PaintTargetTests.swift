@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

final class PaintTargetTests: XCTestCase {
    private func scene(_ mesh: MeshHandle, _ material: MaterialResource?, images: [PolyCore.ImageResource] = []) -> (DocumentSnapshot, ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(name: "Paint")
        let object = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: material.map { [$0.id] } ?? [])))
        doc.meshes[mesh.meshID] = mesh
        for image in images { doc.images[image.id] = image }
        if let material { doc.materials[material.id] = material }
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return (doc, object.id)
    }
    private func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
    }
    /// Fills the face that points up.
    private func painted(_ target: PaintTarget, in doc: DocumentSnapshot, values: PaintValues) throws -> DocumentSnapshot {
        let layer = PaintLayer(name: "Paint"), compositor = PaintCompositor(images: target.images)
        let base = try target.command("Set up", to: target.stack.applying(.add(layer)), compositor: compositor)
        var now = try apply(base, doc)
        let owner = try XCTUnwrap(now.objects[target.objectID]?.kind.meshData)
        let stack = try XCTUnwrap(now.paintStacks[target.materialID])
        let mesh = try stack.uvLayerID.map { try now.meshes[owner.meshID]!.settingRenderUVLayer($0) } ?? now.meshes[owner.meshID]!
        let surface = try PaintSurface(mesh: mesh, transform: matrix_identity_double4x4, width: stack.width, height: stack.height, isTiled: stack.isTiled)
        let hit = try XCTUnwrap(surface.hit(origin: [0, 5, 0], direction: [0, -1, 0]))
        let next = try PaintTarget(objectID: target.objectID, slot: target.slot, in: now), tools = PaintCompositor(images: next.images)
        let filled = try next.stack.filling(.island(hit), layer: layer.id, values: values, surface: surface, slot: 0, compositor: tools)
        now = try apply(try next.command("Paint", to: filled, compositor: tools), now)
        return now
    }

    func testEmptySlotGetsAMaterialInOneStep() throws {
        let (doc, id) = scene(.cube(), nil)
        let look = try PaintTarget.inspect(objectID: id, slot: 0, in: doc)
        guard case .shared = look.layout else { return XCTFail("All sides of the plain cube share one place: \(look)") }
        let target = try PaintTarget(objectID: id, slot: 0, in: doc, size: 256, unwrap: true)
        let command = try target.command("Paint", to: target.stack.applying(.add(PaintLayer(name: "Paint"))), compositor: PaintCompositor(images: target.images))
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(try history.commit(command: command).isCommitted)
        let made = history.currentSnapshot
        XCTAssertEqual(made.objects[id]?.kind.meshData?.materialSlots, [target.materialID])
        XCTAssertEqual(made.paintStacks[target.materialID]?.layers.count, 1)
        XCTAssertEqual(try PaintTarget.inspect(objectID: id, slot: 0, in: made).layout, .good)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), doc.semanticHash())
    }

    func testNodesBecomeImagesAndComeBack() throws {
        var brick = MaterialResource(name: "Brick")
        brick.shaderGraph = .makePreset("voronoi")
        let mesh = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        let (doc, id) = scene(mesh, brick)
        XCTAssertNotNil(try PaintTarget.inspect(objectID: id, slot: 0, in: doc).needsImages)
        let target = try PaintTarget(objectID: id, slot: 0, in: doc, size: 256)
        XCTAssertTrue(target.stack.isBaseMade)
        let now = try painted(target, in: doc, values: .init(color: [1, 0, 0]))
        let material = try XCTUnwrap(now.materials[brick.id]), stack = try XCTUnwrap(now.paintStacks[brick.id])
        XCTAssertNil(material.shaderGraph)
        XCTAssertNotNil(material.baseColorTexture)
        XCTAssertNotNil(material.metallicRoughnessTexture)
        let back = try apply(.setPaintLayers(.remove(stack, from: brick.id, keepingMaps: false)), now)
        XCTAssertEqual(back.semanticHash(), doc.semanticHash())
    }

    /// Unwrapping a shape whose image relies on its layout keeps that image in place and paints through a second map.
    func testUnwrappingKeepsTheImagesOfTheMaterial() throws {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([0, 200, 0, 255]), width: 1, height: 1).get()
        let green = PolyCore.ImageResource(name: "Green", format: .png, width: 1, height: 1, encodedBytes: png)
        var paint = MaterialResource(name: "Green")
        paint.baseColorFactor = .one
        paint.baseColorTexture = TextureBinding(imageID: green.id)
        let cube = MeshHandle.cube(), (doc, id) = scene(cube, paint, images: [green])
        let target = try PaintTarget(objectID: id, slot: 0, in: doc, size: 256, unwrap: true)
        XCTAssertNotNil(target.stack.uvLayerID)
        let now = try painted(target, in: doc, values: .init(color: [1, 0, 0]))
        let material = try XCTUnwrap(now.materials[paint.id])
        XCTAssertEqual(material.baseColorTexture?.uvLayerID, target.stack.uvLayerID)
        XCTAssertEqual(now.meshes[cube.meshID]?.uvCoordinates(), cube.uvCoordinates(), "The first map stays.")
        let image = try XCTUnwrap(now.images[material.baseColorTexture!.imageID])
        let pixels = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true)).bytes
        var red = 0, kept = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            if pixels[i] > 250, pixels[i + 1] < 5 { red += 1 }
            if pixels[i] < 5, abs(Int(pixels[i + 1]) - 200) < 3 { kept += 1 }
        }
        XCTAssertGreaterThan(red, 2000)
        XCTAssertGreaterThan(kept, red, "The other five sides stay green.")
        // Unwrapping again would tear the paint apart.
        XCTAssertThrowsError(try PaintTarget(objectID: id, slot: 0, in: now, unwrap: true))
    }

    func testObstaclesSayWhatToDo() throws {
        var striped = MaterialResource(name: "Striped")
        striped.surfacePattern = .marble
        var (doc, id) = scene(.cube(), striped)
        XCTAssertNotNil(try PaintTarget.inspect(objectID: id, slot: 0, in: doc).obstacle)
        XCTAssertThrowsError(try PaintTarget(objectID: id, slot: 0, in: doc)) { XCTAssertTrue($0.localizedDescription.contains("then paint"), $0.localizedDescription) }
        striped.surfacePattern = .none
        doc.materials[striped.id] = striped
        doc.objects[id]?.locked = true
        XCTAssertThrowsError(try PaintTarget(objectID: id, slot: 0, in: doc))
        XCTAssertThrowsError(try PaintTarget(objectID: ObjectID(), slot: 0, in: doc))
    }

    /// The same scene has to give the same shape every time, or faces could not be followed on it.
    func testTheFinishedShapeIsTheSameEveryTime() throws {
        let cube = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        var (doc, id) = scene(cube, MaterialResource(name: "Clay"))
        guard var data = doc.objects[id]?.kind.meshData else { return XCTFail() }
        data.modifiers = [ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true, pinBoundaryCorners: true))]
        doc.objects[id]?.kind = .mesh(data)
        var counts = [Int](), ids = Set<Set<UInt64>>()
        for _ in 0..<30 {
            let mesh = try SurfaceWearBaker.surface(of: id, in: doc, evaluator: SceneEvaluator())
            counts.append(mesh.faceCount)
            ids.insert(Set(mesh.faces.map(\.id)))
        }
        XCTAssertEqual(Set(counts), [96])
        XCTAssertEqual(ids.count, 1)
        XCTAssertTrue(ids.first?.isDisjoint(with: cube.faces.map(\.id)) ?? false, "\(cube.faces.map(\.id)) \(ids.first?.sorted().prefix(12) ?? [])")
    }

    /// Fills on the finished shape, and tells at which of six sides the paint shows.
    private func sides(_ region: (PaintSurface) throws -> PaintRegion, of id: ObjectID, in doc: DocumentSnapshot, gradient: Bool = false) throws -> [String] {
        let target = try PaintTarget(objectID: id, slot: 0, in: doc, size: 256), surface = try target.surface(in: doc), layer = PaintLayer(name: "Paint")
        let view = PaintView(viewProjection: simd_double4x4(diagonal: [0.5, 0.5, 0.1, 1]), size: [100, 100])
        let stack = try target.stack.applying(.add(layer)).filling(region(surface), layer: layer.id, values: PaintValues(color: [1, 0, 0]),
            gradient: gradient ? PaintGradient(isRadial: false, start: [10, 50], end: [90, 50], endColor: [1, 0, 0]) : nil, view: gradient ? view : nil,
            surface: surface, slot: 0, compositor: PaintCompositor(images: target.images))
        let made = try XCTUnwrap(stack.layers.last), side = PaintBlock.side
        let ways: [(String, SIMD3<Double>)] = [("top", [0, 1, 0]), ("bottom", [0, -1, 0]), ("front", [0, 0, 1]), ("back", [0, 0, -1]), ("right", [1, 0, 0]), ("left", [-1, 0, 0])]
        return try ways.filter { _, way in
            let hit = try XCTUnwrap(surface.hit(origin: way * 5 + [0.11, 0.12, 0.13], direction: -way))
            let block = made.planes[.color]?[PaintPlace(tile: try XCTUnwrap(hit.tile), x: hit.x / side, y: hit.y / side)]
            return (block?.pixels.bytes[((hit.y % side) * side + hit.x % side) * 4 + 3] ?? 0) > 200
        }.map(\.0)
    }

    func testRegionsFollowLevelsAndNodes() throws {
        let cube = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        let top = try XCTUnwrap(withExtendedLifetime(cube) { cube.faces.first { face in
            let corners = cube.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.vertexID)
            return corners.allSatisfy { id in cube.vertices.contains { $0.id == id && $0.position.y > 0 } }
        }?.id })
        let (plain, id) = scene(cube, MaterialResource(name: "Clay"))
        var levels = plain, nodes = plain, split = plain
        levels.sculpts[cube.meshID] = try MultiresSculpt(cage: cube, levels: 2)
        guard var data = plain.objects[id]?.kind.meshData else { return XCTFail() }
        data.modifiers = [ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true, pinBoundaryCorners: true))]
        split.objects[id]?.kind = .mesh(data)
        // The node writes slots, which are also what follows the faces.
        let start = NodeID(), slot = NodeID(), end = NodeID()
        data.geometryGraph = GeometryNodeGraph(nodes: [GeometryNode(id: start, name: "In", kind: .groupInput),
            GeometryNode(id: slot, name: "Slot", kind: .setMaterial, parameters: ["materialSlot": .int(0)]), GeometryNode(id: end, name: "Out", kind: .groupOutput)],
            links: [NodeLink(fromNodeID: start, fromSocket: "Geometry", toNodeID: slot, toSocket: "Geometry"), NodeLink(fromNodeID: slot, fromSocket: "Geometry", toNodeID: end, toSocket: "Geometry")])
        nodes.objects[id]?.kind = .mesh(data)
        for (name, doc) in [("plain", plain), ("levels", levels), ("subdivide", split), ("nodes", nodes)] {
            for gradient in [false, true] {
                func hit(_ surface: PaintSurface) throws -> PaintSurface.Hit { try XCTUnwrap(surface.hit(origin: [0.1, 5, 0.1], direction: [0, -1, 0])) }
                XCTAssertEqual(try sides({ _ in .faces(try PaintTarget.faces([top], of: id, in: doc)) }, of: id, in: doc, gradient: gradient), ["top"], "\(name) faces \(gradient)")
                XCTAssertEqual(try sides({ .island(try hit($0)) }, of: id, in: doc, gradient: gradient).contains("top"), true, "\(name) island \(gradient)")
                XCTAssertEqual(try sides({ .island(try hit($0)) }, of: id, in: doc, gradient: gradient), try sides({ .island(try hit($0)) }, of: id, in: plain, gradient: gradient), "\(name) island \(gradient)")
                XCTAssertEqual(try sides({ .similar(try hit($0), tolerance: 0.1) }, of: id, in: doc, gradient: gradient),
                               try sides({ .similar(try hit($0), tolerance: 0.1) }, of: id, in: plain, gradient: gradient), "\(name) similar \(gradient)")
            }
        }
        XCTAssertThrowsError(try PaintTarget.faces([987_654], of: id, in: levels))
    }

    /// Its pattern does not follow the UV map, so painting it would change how it looks everywhere.
    func testARealSizeAsksToBeTurnedOffFirst() throws {
        var oak = MaterialResource(name: "Oak")
        oak.realSize = RealSize(meters: 1)
        let mesh = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        var (doc, id) = scene(mesh, oak)
        XCTAssertEqual(try PaintTarget.inspect(objectID: id, slot: 0, in: doc).obstacle?.contains("Real Size"), true)
        XCTAssertThrowsError(try PaintTarget(objectID: id, slot: 0, in: doc, size: 256))
        doc.materials[oak.id]?.realSize = nil
        XCTAssertNil(try PaintTarget.inspect(objectID: id, slot: 0, in: doc).obstacle)
        XCTAssertNoThrow(try PaintTarget(objectID: id, slot: 0, in: doc, size: 256))
    }
}
