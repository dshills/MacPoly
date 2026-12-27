import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

final class SurfaceWearBakeTests: XCTestCase {
    private func document(_ mesh: MeshHandle, _ materials: [MaterialResource?], images: [PolyCore.ImageResource] = [], modifiers: [ModifierSpec] = [],
                          copies: Int = 1) -> (doc: DocumentSnapshot, ids: [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty(name: "Wear"), ids = [ObjectID]()
        doc.meshes[mesh.meshID] = mesh
        for material in materials { if let material { doc.materials[material.id] = material } }
        for image in images { doc.images[image.id] = image }
        for i in 0..<copies {
            let object = SceneObject(name: "Object \(i)", collectionID: doc.rootCollectionID,
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: materials.map { $0?.id }, modifiers: modifiers)))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            ids.append(object.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = ids
        return (doc, ids)
    }

    private func cube() throws -> MeshHandle { try MeshHandle.cube().uvSmartUnwrap().get().mesh }

    private func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private var recipe: SurfaceWear.Recipe {
        .init(edges: .init(amount: 1, width: 0.2, breakup: 0, color: [1, 1, 1]), wornRoughness: 0.2, wornMetalness: 1, resolution: 256)
    }

    private struct Maps { let color: [UInt8], finish: [UInt8], material: MaterialResource }

    private func maps(_ doc: DocumentSnapshot, _ id: ObjectID, slot: Int = 0) throws -> Maps {
        let entry = try XCTUnwrap(doc.objects[id]?.surfaceWear?.slots.first { $0.index == slot })
        let material = try XCTUnwrap(entry.worn.flatMap { doc.materials[$0] })
        func pixels(_ binding: TextureBinding?, _ srgb: Bool) throws -> [UInt8] {
            let image = try XCTUnwrap(binding.flatMap { doc.images[$0.imageID] })
            return try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: srgb)).bytes
        }
        return Maps(color: try pixels(material.baseColorTexture, true), finish: try pixels(material.metallicRoughnessTexture, false), material: material)
    }

    private func has(_ pixels: [UInt8], _ wanted: [Int], within: Int = 3) -> Bool {
        stride(from: 0, to: pixels.count, by: 4).contains { i in wanted.indices.allSatisfy { wanted[$0] < 0 || abs(Int(pixels[i + $0]) - wanted[$0]) <= within } }
    }

    func testFlatMaterialBecomesOrdinaryMaps() throws {
        let paint = MaterialResource(name: "Paint", baseColorFactor: [1, 0, 0, 1], roughnessFactor: 0.6, clearcoatFactor: 0.4)
        let (doc, ids) = document(try cube(), [paint], copies: 2)
        var steps = [Double]()
        let result = try SurfaceWearBaker.bake(objects: [ids[0]], recipe: recipe, in: doc) { steps.append($0) }
        let worn = try apply(result.command, doc), found = try maps(worn, ids[0])
        XCTAssertTrue(has(found.color, [255, 0, 0, 255]) && has(found.color, [255, 255, 255, 255]))
        XCTAssertTrue(has(found.finish, [255, 153, 0]) && has(found.finish, [255, 51, 255]))
        XCTAssertEqual(found.material.baseColorFactor, .one)
        XCTAssertEqual(found.material.metallicFactor, 1)
        XCTAssertEqual(found.material.clearcoatFactor, 0.4, "Other properties stay.")
        XCTAssertNil(found.material.shaderGraph)
        XCTAssertEqual(worn.objects[ids[1]], doc.objects[ids[1]])
        XCTAssertEqual(worn.materials[paint.id], paint)
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertEqual(steps.last ?? 0, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(result.wornShare, 0.2)
        XCTAssertEqual(result.dirtyShare, 0)
        XCTAssertEqual(try apply(SurfaceWearBaker.removal(of: [ids[0]]), worn).semanticHash(), doc.semanticHash())
    }

    func testSameInputGivesSameBytesAndReapplyingStartsFromTheOriginal() throws {
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.2, 0.3, 0.4, 1])
        let (doc, ids) = document(try cube(), [paint])
        var heavy = SurfaceWearPreset.paintedMetal.recipe(size: 2, resolution: 256)
        func hashes(_ d: DocumentSnapshot) -> [String] { (d.objects[ids[0]]?.surfaceWear?.slots[0].images ?? []).compactMap { d.images[$0]?.sha256 } }
        let first = try apply(SurfaceWearBaker.bake(objects: ids, recipe: heavy, in: doc).command, doc)
        let second = try apply(SurfaceWearBaker.bake(objects: ids, recipe: heavy, in: doc).command, doc)
        XCTAssertEqual(hashes(first).count, 2)
        XCTAssertEqual(hashes(first), hashes(second))
        heavy.seed = 9
        let changed = try apply(SurfaceWearBaker.bake(objects: ids, recipe: heavy, in: first).command, first)
        XCTAssertNotEqual(hashes(changed), hashes(first))
        XCTAssertEqual(changed.images.count, 2, "Old maps leave with the old result.")
        XCTAssertEqual(changed.objects[ids[0]]?.kind.meshData?.materialSlots, first.objects[ids[0]]?.kind.meshData?.materialSlots)
        heavy.seed = 1
        XCTAssertEqual(hashes(try apply(SurfaceWearBaker.bake(objects: ids, recipe: heavy, in: changed).command, changed)), hashes(first))
    }

    func testWearPreservesPaintedSkinMaskWithoutChangingFinishOrOriginal() throws {
        let pixels = Data([32, 180, 20, 255, 210, 100, 80, 255])
        let image = PolyCore.ImageResource(name: "Finish", format: .png, width: 2, height: 1,
            encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: 2, height: 1, isSRGB: false, preserveAlpha: false).get())
        let mesh = try cube()
        var material = MaterialResource(name: "Painted")
        material.metallicRoughnessTexture = TextureBinding(imageID: image.id, minFilter: .nearest, magFilter: .nearest)
        func baked(_ material: MaterialResource) throws -> Maps {
            let (doc, ids) = document(mesh, [material], images: [image])
            let worn = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc).command, doc)
            XCTAssertEqual(worn.materials[material.id], material)
            XCTAssertEqual(worn.images[image.id], image)
            XCTAssertEqual(try apply(SurfaceWearBaker.removal(of: ids), worn).semanticHash(), doc.semanticHash())
            let found = try maps(worn, ids[0])
            XCTAssertEqual(found.material.skinProfile, material.skinProfile)
            return found
        }
        let legacy = try baked(material)
        XCTAssertTrue(stride(from: 0, to: legacy.finish.count, by: 4).allSatisfy { legacy.finish[$0] == 255 })
        try material.setSkin(radiusMM: [2.8, 1, 0.5], mask: false, detail: 0.75)
        XCTAssertEqual(try baked(material).finish, legacy.finish)
        try material.setSkin(radiusMM: nil, mask: true, detail: nil)
        let painted = try baked(material)
        XCTAssertEqual(painted.color, legacy.color)
        var finish = painted.finish
        for i in stride(from: 0, to: finish.count, by: 4) { finish[i] = 255 }
        XCTAssertEqual(finish, legacy.finish)
        material.subsurfaceFactor = 0.65
        material.shaderGraph = MaterialPreset.metal.graph()
        let nodes = try baked(material)
        for red in [32, 210] {
            XCTAssertTrue(has(nodes.finish, [red, 51, 255], within: 1), "Resolving nodes keeps the painted mask.")
            XCTAssertTrue(has(painted.finish, [red, 51, 255], within: 1), "Even worn edges keep mask value \(red).")
        }
    }

    func testImageMapsAndSeveralSlots() throws {
        let pixels = Data([0, 0, 255, 255, 0, 255, 0, 255])
        let image = PolyCore.ImageResource(name: "Halves", format: .png, width: 2, height: 1,
                                  encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: 2, height: 1).get())
        let mapped = MaterialResource(name: "Mapped", baseColorFactor: .one, baseColorTexture: TextureBinding(imageID: image.id, minFilter: .nearest, magFilter: .nearest))
        let base = try cube()
        let index = Dictionary(uniqueKeysWithValues: base.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let split = try MeshHandle.buildFromRaw(
            positions: base.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, faceCornerCounts: base.faces.map { UInt32($0.cornerCount) },
            faceVertexIndices: base.corners.map { index[$0.vertexID]! }, cornerUVs: base.uvCoordinates(),
            faceMaterialSlots: (0..<6).map { $0 < 2 ? 1 : 0 }).get().mesh
        let (doc, ids) = document(split, [mapped, nil], images: [image])
        let worn = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc).command, doc)
        XCTAssertEqual(worn.objects[ids[0]]?.surfaceWear?.slots.count, 2)
        let first = try maps(worn, ids[0]), second = try maps(worn, ids[0], slot: 1)
        XCTAssertTrue(has(first.color, [0, 0, 255]) && has(first.color, [0, 255, 0]) && has(first.color, [255, 255, 255]))
        XCTAssertTrue(has(second.color, [188, 188, 188]), "An empty slot wears the default surface.")
        XCTAssertFalse(has(second.color, [0, 0, 255]))
        XCTAssertEqual(try apply(SurfaceWearBaker.removal(of: ids), worn).semanticHash(), doc.semanticHash())
    }

    func testNodeMaterialsAreBakedAndUnbakableOnesExplainWhy() throws {
        let graph = MaterialPreset.metal.graph()
        let nodes = MaterialResource(name: "Nodes", shaderGraph: graph)
        let (doc, ids) = document(try cube(), [nodes])
        let result = try SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc)
        XCTAssertTrue(result.notes.contains { $0.contains("Nodes") })
        let worn = try apply(result.command, doc)
        XCTAssertNil(try maps(worn, ids[0]).material.shaderGraph)
        XCTAssertEqual(worn.materials[nodes.id]?.shaderGraph, graph)
        let sample = try MaterialIR.compile(material: nodes).evaluate(uv: [0.5, 0.5])
        XCTAssertTrue(has(try maps(worn, ids[0]).finish, [255, Int((sample.roughness * 255).rounded()), Int((sample.metallic * 255).rounded())], within: 4))

        let pattern = MaterialResource(name: "Pattern", surfacePattern: try XCTUnwrap(ProceduralSurfacePattern.allCases.first { $0 != .none }))
        let portal = MaterialResource(name: "Portal", shaderGraph: MaterialPreset.rayPortal.graph())
        let missing = MaterialResource(name: "Missing", baseColorTexture: TextureBinding(imageID: ImageID()))
        for bad in [pattern, portal, missing] {
            let (doc, ids) = document(try cube(), [bad])
            XCTAssertThrowsError(try SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc)) {
                XCTAssertTrue($0.localizedDescription.contains(bad.name), $0.localizedDescription)
            }
            guard case .blocked = try SurfaceWearBaker.inspect(objectID: ids[0], in: doc).readiness else { return XCTFail(bad.name) }
        }
    }

    func testOverlappingUVsOfferAnUnwrap() throws {
        let (doc, ids) = document(.cube(), [MaterialResource(name: "Paint")])
        guard case .needsUnwrap = try SurfaceWearBaker.inspect(objectID: ids[0], in: doc).readiness else { return XCTFail() }
        XCTAssertThrowsError(try SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc))
        let worn = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc, unwrap: true).command, doc)
        let state = try SurfaceWearBaker.inspect(objectID: ids[0], in: worn)
        XCTAssertEqual(state.readiness, .ready)
        XCTAssertTrue(state.isCurrent)
        XCTAssertEqual(worn.meshes.values.first?.uvLayers.count, doc.meshes.values.first?.uvLayers.count)
    }

    func testTubesUnwrapWithoutOverlap() throws {
        for mesh in [MeshHandle.cylinder(segments: 48), .cylinder(segments: 200, capEnds: false), .uvSphere(segments: 48, rings: 24), .torus()] {
            let (doc, ids) = document(mesh, [MaterialResource(name: "Paint")])
            let worn = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc, unwrap: true).command, doc)
            XCTAssertEqual(try SurfaceWearBaker.inspect(objectID: ids[0], in: worn).readiness, .ready)
        }
    }

    func testUnwrapKeepsUVsThatImagesRelyOn() throws {
        let image = PolyCore.ImageResource(name: "One", format: .png, width: 1, height: 1,
                                  encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([0, 128, 255, 255]), width: 1, height: 1).get())
        let mapped = MaterialResource(name: "Mapped", baseColorFactor: .one, baseColorTexture: TextureBinding(imageID: image.id))
        let mesh = MeshHandle.cube(), (doc, ids) = document(mesh, [mapped], images: [image])
        let worn = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc, unwrap: true).command, doc)
        let after = try XCTUnwrap(worn.meshes.values.first)
        XCTAssertEqual(after.renderUVLayerID, mesh.renderUVLayerID)
        XCTAssertEqual(after.uvCoordinates(layerID: mesh.renderUVLayerID), mesh.uvCoordinates(layerID: mesh.renderUVLayerID))
        XCTAssertEqual(after.uvLayers.count, mesh.uvLayers.count + 1)
        let found = try maps(worn, ids[0])
        XCTAssertEqual(found.material.baseColorTexture?.uvLayerID, worn.objects[ids[0]]?.surfaceWear?.uvLayerID)
        XCTAssertTrue(has(found.color, [0, 128, 255]))
        XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: ids[0], in: worn).isCurrent)
    }

    func testChangedShapeOrOriginalIsOutOfDate() throws {
        let paint = MaterialResource(name: "Paint")
        let (doc, ids) = document(try cube(), [paint], modifiers: [.init(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false))])
        let result = try SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc)
        XCTAssertFalse(result.notes.isEmpty, "Mirrored halves share one UV layout.")
        let worn = try apply(result.command, doc)
        func current(_ d: DocumentSnapshot) throws -> Bool { try SurfaceWearBaker.inspect(objectID: ids[0], in: d).isCurrent }
        XCTAssertTrue(try current(worn))
        var moved = worn
        moved.objects[ids[0]]?.transform.translation = [4, 5, 6]
        XCTAssertTrue(try current(moved), "Moving the object keeps its shape.")
        var bevelled = worn
        guard case .mesh(var data)? = bevelled.objects[ids[0]]?.kind else { return XCTFail() }
        data.modifiers.append(.init(kind: .bevel(width: 0.1, segments: 2, filter: .angle, angleDegrees: 30)))
        bevelled.objects[ids[0]]?.kind = .mesh(data)
        XCTAssertFalse(try current(bevelled))
        var recolored = worn
        recolored.materials[paint.id]?.baseColorFactor = [0, 1, 0, 1]
        XCTAssertFalse(try current(recolored))
    }

    func testCancelAndLockChangeNothing() async throws {
        let (doc, ids) = document(try cube(), [MaterialResource(name: "Paint")])
        let recipe = recipe
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled bake must not return.")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        var locked = doc
        locked.objects[ids[0]]?.locked = true
        XCTAssertThrowsError(try SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: locked))
        XCTAssertThrowsError(try SurfaceWearBaker.bake(objects: [], recipe: recipe, in: doc))
    }

    func testSharedObjectsWearTogetherOnlyWhenChosen() throws {
        let (doc, ids) = document(try cube(), [MaterialResource(name: "Paint")], copies: 3)
        XCTAssertEqual(try SurfaceWearBaker.inspect(objectID: ids[0], in: doc).sharing, [ids[1], ids[2]])
        let worn = try apply(SurfaceWearBaker.bake(objects: [ids[0], ids[1]], recipe: recipe, in: doc).command, doc)
        XCTAssertNotNil(worn.objects[ids[1]]?.surfaceWear)
        XCTAssertEqual(worn.objects[ids[2]], doc.objects[ids[2]])
        XCTAssertEqual(try apply(SurfaceWearBaker.removal(of: [ids[0], ids[1]]), worn).semanticHash(), doc.semanticHash())
    }

    func testWearLiesOverAMaterialWithARealSize() throws {
        let made = try XCTUnwrap(RealMaterial.all.first { $0.id == "steel-brushed" }).make(pixels: 128)
        let (doc, ids) = document(try cube(), [made.material], images: made.images)
        let recipe = SurfaceWear.Recipe(edges: .init(amount: 1, width: 0.2, breakup: 0, color: [1, 0, 0]), dust: 0.9, drips: 0.5, fingerprints: 0.5, wetness: 0.3,
                                        wornRoughness: 0.2, wornMetalness: 1, resolution: 256)
        let worn = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc).command, doc)
        let id = try XCTUnwrap(worn.objects[ids[0]]?.surfaceWear?.slots.first?.worn), material = try XCTUnwrap(worn.materials[id])
        XCTAssertEqual(material.realSize?.covered, true)
        XCTAssertEqual(material.baseColorTexture, made.material.baseColorTexture, "The pattern stays as sharp as it was.")
        XCTAssertEqual(material.normalTexture, made.material.normalTexture)
        XCTAssertEqual(material.emissiveFactor, .zero)
        let film = try XCTUnwrap(material.occlusionTexture.flatMap { worn.images[$0.imageID] }), tint = try XCTUnwrap(material.emissiveTexture.flatMap { worn.images[$0.imageID] })
        let shine = try XCTUnwrap(ColorService.decodeRGBA8(data: film.encodedBytes, isSRGB: false)).bytes, color = try XCTUnwrap(ColorService.decodeRGBA8(data: tint.encodedBytes, isSRGB: true)).bytes
        XCTAssertTrue(has(shine, [-1, 255, 255], within: 4), "Bare edges hide everything.")
        XCTAssertTrue(stride(from: 3, to: color.count, by: 4).contains { color[$0] < 140 }, "Bare edges are metal.")
        XCTAssertEqual(try apply(SurfaceWearBaker.removal(of: ids), worn).semanticHash(), doc.semanticHash())
        // Wearing it again starts from the clean original.
        let again = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: worn).command, worn)
        XCTAssertEqual(again.objects[ids[0]]?.surfaceWear?.slots.first?.original, made.material.id)
        XCTAssertEqual(again.materials.count, 2)
    }

    func testDustFollowsTheWayTheObjectStands() throws {
        var (doc, ids) = document(try cube(), [MaterialResource(name: "Paint", baseColorFactor: [0, 0, 0.2, 1])], copies: 2)
        doc.objects[ids[1]]?.transform = Transform(translation: .zero, rotation: .fromEulerXYZDegrees([180, 0, 0]), scale: .one)
        let recipe = SurfaceWear.Recipe(dust: 1, resolution: 256)
        let worn = try apply(SurfaceWearBaker.bake(objects: ids, recipe: recipe, in: doc).command, doc)
        XCTAssertNotEqual(try maps(worn, ids[0]).color, try maps(worn, ids[1]).color)
        XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: ids[0], in: worn).isCurrent)
        for (turn, stays) in [(SIMD3(0.0, 70, 0), true), (SIMD3(90.0, 0, 0), false)] {
            var turned = worn
            turned.objects[ids[0]]?.transform.rotation = .fromEulerXYZDegrees(turn)
            XCTAssertEqual(try SurfaceWearBaker.inspect(objectID: ids[0], in: turned).isCurrent, stays)
        }
        XCTAssertTrue(worn.materials.values.allSatisfy { $0.realSize == nil })
    }
}
