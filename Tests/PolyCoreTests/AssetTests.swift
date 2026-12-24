@testable import PolyCore
import PolyGeometry
import simd
import XCTest

final class AssetTests: XCTestCase {
    private func applied(_ command: DocumentCommand, to snapshot: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
    }

    private func image(_ shade: UInt8) throws -> PolyCore.ImageResource {
        PolyCore.ImageResource(name: "\(shade).png", format: .png, width: 1, height: 1,
                      encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([shade, shade, shade, 255]), width: 1, height: 1).get())
    }

    /// A chair with a seat cushion as its child, oak with a picture, and a lamp that has nothing to do with it.
    private struct Shop {
        var scene = DocumentSnapshot.makeEmpty(name: "Shop")
        let chair = ObjectID(), cushion = ObjectID(), lamp = ObjectID(), oak = MaterialID(), brass = MaterialID(), grain: ImageID
        init(_ picture: PolyCore.ImageResource) {
            grain = picture.id
            scene.images[picture.id] = picture
            scene.materials[oak] = MaterialResource(id: oak, name: "Oak", baseColorTexture: TextureBinding(imageID: picture.id))
            scene.materials[brass] = MaterialResource(id: brass, name: "Brass")
            func add(_ id: ObjectID, _ name: String, _ material: MaterialID, parent: ObjectID? = nil, at place: SIMD3<Double>) {
                let mesh = MeshHandle.cube()
                scene.meshes[mesh.meshID] = mesh
                scene.objects[id] = SceneObject(id: id, name: name, collectionID: scene.rootCollectionID, parentID: parent,
                                                transform: Transform(translation: place), kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material])))
                scene.objectOrder.append(id)
                scene.collections[scene.rootCollectionID]?.objectIDs.append(id)
            }
            add(chair, "Chair", oak, at: SIMD3(5, 1, -3))
            add(cushion, "Cushion", oak, parent: chair, at: SIMD3(0, 2, 0))
            add(lamp, "Lamp", brass, at: SIMD3(-4, 0, 0))
        }
    }

    private func shop() throws -> Shop { Shop(try image(200)) }

    private func world(_ id: ObjectID?, in scene: DocumentSnapshot) throws -> SIMD3<Double> {
        let m = scene.worldMatrix(objectID: try XCTUnwrap(id))
        return SIMD3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
    }

    private func bring(_ target: AssetTarget, _ source: DocumentSnapshot, _ method: AssetMethod, into scene: DocumentSnapshot,
                       at place: SIMD3<Double> = .zero, slot: AssetImport.Slot? = nil) throws -> (scene: DocumentSnapshot, result: AssetImport) {
        var matrix = matrix_identity_double4x4
        matrix.columns.3 = SIMD4(place, 1)
        let result = try AssetImport(target, from: source, path: "Shop.macpoly", method: method, into: scene, placement: matrix, slot: slot)
        return (try applied(result.command, to: scene), result)
    }

    // MARK: - What an asset needs

    /// A node graph names objects and collections as text inside its settings. They have to come along too.
    func testAModelBringsWhatItsNodesRead() throws {
        var shop = try shop()
        let pebbles = CollectionID(), pebble = ObjectID(), mesh = MeshHandle.cube()
        shop.scene.collections[pebbles] = CollectionNode(id: pebbles, name: "Pebbles", parentID: shop.scene.rootCollectionID, objectIDs: [pebble])
        shop.scene.collections[shop.scene.rootCollectionID]?.childCollectionIDs.append(pebbles)
        shop.scene.meshes[mesh.meshID] = mesh
        shop.scene.objects[pebble] = SceneObject(id: pebble, name: "Pebble", collectionID: pebbles, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        shop.scene.objectOrder.append(pebble)
        let output = GeometryNode(name: "Output", kind: .groupOutput)
        let lamp = GeometryNode(name: "Lamp", kind: .objectInfo, parameters: ["object": .string(shop.lamp.uuidString)])
        let stones = GeometryNode(name: "Stones", kind: .collectionInfo, parameters: ["collection": .string(pebbles.uuidString)])
        let graph = GeometryNodeGraph(name: "Reader", nodes: [lamp, stones, output],
                                      links: [NodeLink(fromNodeID: lamp.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
        shop.scene = try applied(.setGeometryGraph(objectID: shop.chair, graph: graph), to: shop.scene)

        let extract = try AssetExtract(.object(shop.chair), from: shop.scene).snapshot
        XCTAssertEqual(Set(extract.objects.values.map(\.name)), ["Chair", "Cushion", "Lamp", "Pebble"])
        XCTAssertEqual(extract.objects[pebble]?.collectionID, pebbles)
        try extract.validateLibraryClosure()

        for method in [AssetMethod.append, .link] {
            let made = try bring(.object(shop.chair), shop.scene, method, into: .makeEmpty(name: "Room"))
            // An empty with the name of the asset holds the chair and what it reads.
            let holder = try XCTUnwrap(made.result.objectID)
            XCTAssertEqual(made.scene.objects[holder]?.name, "Chair")
            let chair = try XCTUnwrap(made.scene.objects.values.first { $0.parentID == holder && $0.name == "Chair" }?.id)
            let read = try XCTUnwrap(made.scene.objects[chair]?.kind.meshData?.geometryGraph)
            let sources = made.scene.geometryDependencies(of: read).compactMap { made.scene.objects[$0]?.name }
            XCTAssertEqual(Set(sources), ["Lamp", "Pebble"], "\(method)")
        }

        // In its own project a second chair reads the same lamp and pebbles.
        let again = try bring(.object(shop.chair), shop.scene, .reuse, into: shop.scene, at: SIMD3(1, 0, 2))
        XCTAssertEqual(again.scene.objects.count, shop.scene.objects.count + 2)
        let place = try world(again.result.objectID, in: again.scene)
        XCTAssertLessThan(simd_distance(place, SIMD3(1, 0, 2)), 1e-9)
    }

    /// Modifiers name other objects, pictures and vertex groups. A copy has to use its own.
    func testAModelBringsWhatItsModifiersNeed() throws {
        var shop = try shop()
        let bumps = try image(90), mask = try image(30), group = VertexGroup(name: "Edge", weights: VertexWeights([1: 0.5, 2: 1]))
        shop.scene.images[bumps.id] = bumps
        shop.scene.images[mask.id] = mask
        var data = try XCTUnwrap(shop.scene.objects[shop.chair]?.kind.meshData)
        data.vertexGroups = [group]
        data.modifiers = [ModifierSpec(kind: .shape(.span(SpanSettings(from: shop.lamp, to: nil))), reach: .init(.group(group.id), inverted: true), hiddenIn: .editMode),
                          ModifierSpec(kind: .shape(.relief(PictureReliefSettings(image: bumps.id))), reach: .init(.near(.init(object: shop.lamp)))),
                          ModifierSpec(kind: .shape(.waves(WaveSettings())), reach: .init(.picture(.init(image: mask.id))))]
        shop.scene.objects[shop.chair]?.kind = .mesh(data)

        for method in [AssetMethod.append, .link] {
            let made = try bring(.object(shop.chair), shop.scene, method, into: .makeEmpty(name: "Room")).scene
            let copy = try XCTUnwrap(made.objects.values.first { $0.name == "Chair" && $0.kind.meshData != nil }?.kind.meshData, "\(method)")
            let lamp = try XCTUnwrap(made.objects.values.first { $0.name == "Lamp" }, "\(method)")
            let own = try XCTUnwrap(copy.vertexGroups.first)
            XCTAssertEqual(own.name, "Edge")
            XCTAssertEqual(own.weights, group.weights)
            XCTAssertEqual(copy.modifiers.count, 3)
            guard copy.modifiers.count == 3, case .span(let span)? = copy.modifiers[0].kind.shaping, case .near(let near) = copy.modifiers[1].reach?.source else { return XCTFail("\(method)") }
            XCTAssertEqual(copy.modifiers[0].reach, .init(.group(own.id), inverted: true))
            XCTAssertEqual(copy.modifiers[0].hiddenIn, .editMode)
            XCTAssertEqual(span.from, lamp.id)
            XCTAssertEqual(near.object, lamp.id)
            let pictures = copy.modifiers.flatMap(\.imageIDs)
            XCTAssertEqual(pictures.count, 2)
            for id in pictures { XCTAssertNotNil(made.images[id], "\(method)") }
        }
    }

    func testAModelKeepsItsRecordedMotion() throws {
        var shop = try shop()
        let mesh = MeshHandle.cube(), rest = mesh.vertices.map { SIMD3(pgVec3d: $0.position) }
        let motion = try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: [rest, rest.map { $0 + SIMD3(0, 1, 0) }])
        shop.scene.meshes[mesh.meshID] = mesh
        shop.scene.objects[shop.lamp]?.kind = .mesh(MeshObjectData(meshID: mesh.meshID))
        shop.scene = try applied(.setMeshCaches([shop.lamp: MeshCache(motion: motion, name: "Swing")]), to: shop.scene)
        XCTAssertTrue(try AssetExtract(.object(shop.chair), from: shop.scene).snapshot.meshCaches.isEmpty)
        for method in AssetMethod.allCases {
            let made = try bring(.object(shop.lamp), shop.scene, method, into: .makeEmpty(name: "Room"))
            XCTAssertEqual(made.scene.meshCaches[try XCTUnwrap(made.result.objectID)]?.name, "Swing", "\(method)")
        }
    }

    /// Smoke arrives with its settings, what feeds it and its frames. Something that only stands in the smoke stays apart.
    func testSmokeBringsItsSettingsItsEmitterAndItsBake() throws {
        var shop = try shop()
        let plume = ObjectID(), bake = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (1, 0, 0) }
        var volume = SceneVolume(kind: .smoke)
        volume.look.density = 7
        volume.simulation!.emitters = [GasEmitter(objectID: shop.lamp)]
        shop.scene = try applied(.addObject(object: SceneObject(id: plume, name: "Plume", collectionID: shop.scene.rootCollectionID, kind: .empty, volume: volume)), to: shop.scene)
        shop.scene = try applied(.setVolumeBake(objectID: plume, bake), to: shop.scene)
        XCTAssertFalse(try AssetExtract(.object(shop.chair), from: shop.scene).snapshot.usesVolumes)
        for method in AssetMethod.allCases {
            let made = try bring(.object(plume), shop.scene, method, into: .makeEmpty(name: "Room"), at: [3, 0, 0])
            let smoke = try XCTUnwrap(made.scene.objects.values.first { $0.volume != nil }, "\(method)")
            XCTAssertEqual(smoke.volume?.look.density, 7)
            XCTAssertEqual(made.scene.volumeBakes, [smoke.id: bake], "\(method)")
            let emitter = try XCTUnwrap(smoke.volume?.sourceIDs.first)
            XCTAssertNotNil(made.scene.objects[emitter], "\(method)")
            let apart = try world(plume, in: shop.scene) - world(shop.lamp, in: shop.scene)
            XCTAssertLessThan(simd_distance(try world(smoke.id, in: made.scene) - world(emitter, in: made.scene), apart), 1e-9, "\(method)")
        }
    }

    func testAPaintedMaterialKeepsItsLayers() throws {
        var fixture = try PaintFixture()
        let stack = try fixture.start(layers: [PaintLayer(name: "Rust"), PaintLayer(name: "Dust")])
        fixture.doc.paintStacks[fixture.material] = stack
        let extract = try AssetExtract(.material(fixture.material), from: fixture.doc).snapshot
        XCTAssertEqual(extract.paintStacks[fixture.material], stack)
        let made = try bring(.material(fixture.material), fixture.doc, .append, into: .makeEmpty(name: "Room"))
        let id = try XCTUnwrap(made.result.materialID)
        XCTAssertEqual(made.scene.paintStacks[id]?.layers.map(\.name), ["Rust", "Dust"])
    }

    // MARK: - Marks

    func testMarksAreTidyUndoableAndLeaveWithTheirItem() throws {
        let shop = try shop(), picture = try image(9)
        var mark = AssetMark(target: .object(shop.chair), catalog: " Furniture / Chairs//", tags: ["oak", " Oak", "", "dining"], author: " Davin ")
        let history = TransactionHistory(initialSnapshot: shop.scene)
        XCTAssertTrue(history.commit(command: try AssetMark.set(mark, preview: picture, in: shop.scene)).isCommitted)
        let marked = history.currentSnapshot, saved = try XCTUnwrap(marked.asset(.object(shop.chair)))
        XCTAssertEqual(saved.catalog, "Furniture/Chairs")
        XCTAssertEqual(saved.tags, ["oak", "dining"])
        XCTAssertEqual(saved.author, "Davin")
        XCTAssertNotNil(marked.images[picture.id])
        XCTAssertNotEqual(marked.semanticHash(), shop.scene.semanticHash())

        // Editing keeps the identity, and the unused old picture goes.
        mark.catalog = "Seats"
        let second = try image(10)
        XCTAssertTrue(history.commit(command: try AssetMark.set(mark, preview: second, in: marked)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.assets.count, 1)
        XCTAssertEqual(history.currentSnapshot.assets[0].id, saved.id)
        XCTAssertNil(history.currentSnapshot.images[picture.id])
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), marked.semanticHash())

        let cleaned = try applied(.removeUnusedResources, to: marked)
        XCTAssertNotNil(cleaned.images[picture.id], "Asset pictures are in use.")
        let deleted = try applied(.deleteObjects(objectIDs: [shop.chair], keepChildren: false), to: marked)
        XCTAssertTrue(deleted.assets.isEmpty)
        XCTAssertNil(deleted.images[picture.id])
        XCTAssertThrowsError(try AssetMark.set(AssetMark(target: .object(ObjectID())), in: shop.scene))
    }

    func testAMaterialThatOnlyTheLibraryUsesSurvivesCleaning() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let gold = MaterialResource(name: "Gold"), spare = MaterialResource(name: "Spare")
        scene.materials = [gold.id: gold, spare.id: spare]
        scene = try applied(AssetMark.set(AssetMark(target: .material(gold.id)), in: scene), to: scene)
        XCTAssertEqual(Set(try applied(.removeUnusedResources, to: scene).materials.keys), [gold.id])
    }

    // MARK: - What comes along

    func testAnObjectBringsItsChildrenMaterialsAndPicturesAndNothingElse() throws {
        let shop = try shop(), extract = try AssetExtract(.object(shop.chair), from: shop.scene)
        XCTAssertEqual(extract.root, shop.chair)
        XCTAssertEqual(Set(extract.snapshot.objects.keys), [shop.chair, shop.cushion])
        XCTAssertEqual(Set(extract.snapshot.materials.keys), [shop.oak])
        XCTAssertEqual(Set(extract.snapshot.images.keys), [shop.grain])
        XCTAssertEqual(try world(shop.chair, in: extract.snapshot), .zero)
        XCTAssertEqual(try world(shop.cushion, in: extract.snapshot), SIMD3(0, 2, 0))
    }

    func testHelpersComeAlongAndKeepTheirDistance() throws {
        var shop = try shop()
        let mirror = ObjectID()
        shop.scene.objects[mirror] = SceneObject(id: mirror, name: "Mirror Point", collectionID: shop.scene.rootCollectionID,
                                                 transform: Transform(translation: SIMD3(6, 1, -3)), kind: .empty)
        shop.scene.objectOrder.append(mirror)
        shop.scene.objects[shop.cushion]?.constraints = [ObjectConstraint(name: "Look", kind: .trackTo(targetObjectID: mirror, trackAxis: .negZ, upAxis: .y))]
        let extract = try AssetExtract(.object(shop.chair), from: shop.scene)
        let top = try XCTUnwrap(extract.root)
        XCTAssertEqual(extract.snapshot.objects[top]?.kind, .empty)
        XCTAssertEqual(extract.snapshot.objects[top]?.name, "Chair")
        XCTAssertEqual(extract.snapshot.objects[mirror]?.parentID, top)
        XCTAssertEqual(try world(mirror, in: extract.snapshot) - world(shop.chair, in: extract.snapshot), SIMD3(1, 0, 0))
        let (scene, result) = try bring(.object(shop.chair), shop.scene, .append, into: .makeEmpty(), at: SIMD3(10, 0, 0))
        XCTAssertEqual(try world(result.objectID, in: scene), SIMD3(10, 0, 0))
    }

    func testACollectionArrivesUnderOneHandle() throws {
        var shop = try shop()
        let set = CollectionID()
        shop.scene.collections[set] = CollectionNode(id: set, name: "Dining Set", parentID: shop.scene.rootCollectionID, objectIDs: [shop.chair, shop.cushion, shop.lamp])
        shop.scene.collections[shop.scene.rootCollectionID]?.childCollectionIDs = [set]
        shop.scene.collections[shop.scene.rootCollectionID]?.objectIDs = []
        for id in [shop.chair, shop.cushion, shop.lamp] { shop.scene.objects[id]?.collectionID = set }
        let start = DocumentSnapshot.makeDefault()
        let (scene, result) = try bring(.collection(set), shop.scene, .link, into: start, at: SIMD3(0, 0, 7))
        let link = try XCTUnwrap(scene.libraryLinks.first)
        XCTAssertEqual(scene.collections[link.localID(set)]?.parentID, scene.rootCollectionID)
        XCTAssertEqual(scene.objects[try XCTUnwrap(result.objectID)]?.name, "Dining Set")
        XCTAssertEqual(try world(link.localID(shop.lamp), in: scene), SIMD3(-4, 0, 7))
        XCTAssertEqual(try world(link.localID(shop.cushion), in: scene), SIMD3(5, 3, 4))
        try scene.validateLibraryClosure()
    }

    func testMotionOfOtherObjectsStaysBehind() throws {
        var shop = try shop()
        func track(_ id: ObjectID) -> AnimationTrack {
            AnimationTrack(target: .objectTranslation(id), keyframes: [Keyframe(tick: 0, value: .vec3(.zero)), Keyframe(tick: 100, value: .vec3(SIMD3(1, 0, 0)))])
        }
        let both = AnimationClip(name: "Both", tracks: [track(shop.cushion), track(shop.lamp)]), other = AnimationClip(name: "Lamp", tracks: [track(shop.lamp)])
        shop.scene.clips = [both.id: both, other.id: other]
        let extract = try AssetExtract(.object(shop.chair), from: shop.scene)
        XCTAssertEqual(extract.snapshot.clips.keys.map { $0 }, [both.id])
        XCTAssertEqual(extract.snapshot.clips[both.id]?.tracks.count, 1)

        // Keys on the chair itself would pull it back from where it was dropped, so an empty carries it.
        let own = track(shop.chair)
        shop.scene.clips[other.id]?.tracks = [own]
        let moving = try AssetExtract(.object(shop.chair), from: shop.scene)
        XCTAssertNotEqual(moving.root, shop.chair)
        XCTAssertEqual(moving.snapshot.objects[shop.chair]?.parentID, moving.root)
    }

    // MARK: - The three ways in

    func testReuseSharesWhatAppendCopies() throws {
        let shop = try shop(), target = AssetTarget.object(shop.chair)
        var (scene, first) = try bring(target, shop.scene, .reuse, into: .makeEmpty())
        let (reused, second) = try bring(target, shop.scene, .reuse, into: scene, at: SIMD3(3, 0, 0))
        XCTAssertNotEqual(first.objectID, second.objectID)
        XCTAssertEqual(reused.objects.count, 4)
        XCTAssertEqual(reused.materials.count, 1)
        XCTAssertEqual(reused.images.count, 1)
        XCTAssertEqual(reused.objects[try XCTUnwrap(second.objectID)]?.name, "Chair.001")
        XCTAssertTrue(reused.libraryLinks.isEmpty)

        let (copied, _) = try bring(target, shop.scene, .append, into: reused)
        XCTAssertEqual(copied.materials.count, 2)

        // The artist repainted the oak here. A new chair must not repaint it back, nor silently use the changed one.
        let oak = try XCTUnwrap(scene.materials.keys.first)
        scene.materials[oak]?.roughnessFactor = 0.9
        let (apart, third) = try bring(target, shop.scene, .reuse, into: scene)
        XCTAssertEqual(apart.materials.count, 2)
        XCTAssertEqual(apart.materials[oak]?.roughnessFactor, 0.9)
        XCTAssertEqual(third.notes.count, 1)
    }

    func testALinkUpdatesInPlaceAndKeepsWhereItWasPut() throws {
        var shop = try shop()
        let target = AssetTarget.object(shop.chair)
        let (scene, result) = try bring(target, shop.scene, .link, into: .makeDefault(), at: SIMD3(2, 0, 0))
        let link = try XCTUnwrap(scene.libraryLinks.first), oak = link.localID(shop.oak)
        XCTAssertEqual(link.asset, target)
        XCTAssertEqual(link.name, "Chair")
        XCTAssertEqual(result.objectID, link.localID(shop.chair))

        // The library moves the chair around its shop, repaints the oak and gains something else.
        shop.scene.generation += 1
        shop.scene.objects[shop.chair]?.transform.translation = SIMD3(90, 0, 0)
        shop.scene.materials[shop.oak]?.roughnessFactor = 0.11
        let extra = MaterialResource(name: "Unrelated")
        shop.scene.materials[extra.id] = extra
        let update = try LibraryService.prepare(.resync(link.id), source: shop.scene, path: "Shop.macpoly", destination: scene)
        XCTAssertTrue(update.conflicts.isEmpty)
        let next = try applied(update.command(), to: scene)
        XCTAssertEqual(next.materials[oak]?.roughnessFactor, 0.11)
        XCTAssertEqual(try world(result.objectID, in: next), SIMD3(2, 0, 0))
        XCTAssertFalse(next.materials.values.contains { $0.name == "Unrelated" })

        // Another one shares mesh and material with the linked one.
        let (two, second) = try bring(target, shop.scene, .link, into: next, at: SIMD3(-2, 0, 0))
        XCTAssertEqual(two.libraryLinks.count, 1)
        XCTAssertEqual(two.meshes.count, next.meshes.count)
        XCTAssertEqual(try world(second.objectID, in: two), SIMD3(-2, 0, 0))
        XCTAssertEqual(two.objects.count, next.objects.count + 2)

        // With the first one deleted, the next drop links again.
        let deleted = try applied(.deleteObjects(objectIDs: [link.localID(shop.chair), link.localID(shop.cushion)], keepChildren: false), to: next)
        let (again, _) = try bring(target, shop.scene, .link, into: deleted)
        XCTAssertEqual(again.libraryLinks.count, 1)
        XCTAssertNotEqual(again.libraryLinks[0].id, link.id)
    }

    func testALinkedModelGetsAFreeNameAndKeepsItWhenItUpdates() throws {
        var shop = try shop()
        let start = try bring(.object(shop.chair), shop.scene, .append, into: .makeEmpty(name: "Room")).scene
        let (scene, result) = try bring(.object(shop.chair), shop.scene, .link, into: start), id = try XCTUnwrap(result.objectID)
        XCTAssertEqual(scene.objects[id]?.name, "Chair.001")
        shop.scene.generation += 1
        shop.scene.materials[shop.oak]?.roughnessFactor = 0.11
        let update = try LibraryService.prepare(.resync(XCTUnwrap(scene.libraryLinks.first).id), source: shop.scene, path: "Shop.macpoly", destination: scene)
        XCTAssertTrue(update.conflicts.isEmpty)
        XCTAssertEqual(try applied(update.command(), to: scene).objects[id]?.name, "Chair.001")
        let third = try bring(.object(shop.chair), shop.scene, .link, into: scene)
        XCTAssertEqual(Set(third.scene.objects.values.map(\.name).filter { $0.hasPrefix("Chair") }).count, 3)
    }

    func testTwoAssetsOfOneProjectLinkSideBySideAndAMissingOneIsReported() throws {
        var shop = try shop()
        var (scene, _) = try bring(.object(shop.chair), shop.scene, .link, into: .makeEmpty())
        (scene, _) = try bring(.object(shop.lamp), shop.scene, .link, into: scene)
        XCTAssertEqual(scene.libraryLinks.count, 2)
        let lamp = try XCTUnwrap(scene.libraryLinks.first { $0.asset == .object(shop.lamp) })
        shop.scene = try applied(.deleteObjects(objectIDs: [shop.lamp], keepChildren: false), to: shop.scene)
        XCTAssertThrowsError(try LibraryService.prepare(.resync(lamp.id), source: shop.scene, path: "Shop.macpoly", destination: scene)) {
            XCTAssertEqual($0.localizedDescription, "This asset is no longer in its project.")
        }
    }

    func testAMaterialLandsOnItsSlotInOneUndoStep() throws {
        let shop = try shop(), start = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(start.objects.values.first { $0.kind.meshData != nil }?.id)
        for method in AssetMethod.allCases {
            let history = TransactionHistory(initialSnapshot: start)
            let result = try AssetImport(.material(shop.oak), from: shop.scene, path: "Shop.macpoly", method: method, into: start, slot: .init(objectID: cube, index: 0))
            XCTAssertTrue(history.commit(command: result.command).isCommitted)
            let scene = history.currentSnapshot, used = try XCTUnwrap(scene.objects[cube]?.kind.meshData?.materialSlots[0])
            XCTAssertEqual(used, result.materialID)
            XCTAssertEqual(scene.materials[used]?.name, "Oak")
            XCTAssertEqual(scene.objects.count, start.objects.count)
            // Using the same one again adds nothing, except when every copy is to be its own.
            let again = try bring(.material(shop.oak), shop.scene, method, into: scene, slot: .init(objectID: cube, index: 0)).scene
            XCTAssertEqual(again.materials.count, scene.materials.count + (method == .append ? 1 : 0))
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        }
    }

    func testAnAssetOfTheOpenProjectIsPlacedAgain() throws {
        let shop = try shop()
        let (scene, result) = try bring(.object(shop.chair), shop.scene, .reuse, into: shop.scene, at: SIMD3(0, 0, 9))
        XCTAssertEqual(scene.objects.count, 5)
        XCTAssertEqual(scene.meshes.count, shop.scene.meshes.count)
        XCTAssertEqual(try world(result.objectID, in: scene), SIMD3(0, 0, 9))
        XCTAssertEqual(try world(shop.chair, in: scene), SIMD3(5, 1, -3))
    }

    func testLibraryMarksStayInTheLibrary() throws {
        var shop = try shop()
        shop.scene = try applied(AssetMark.set(AssetMark(target: .object(shop.chair)), preview: image(3), in: shop.scene), to: shop.scene)
        let (scene, _) = try bring(.object(shop.chair), shop.scene, .append, into: .makeEmpty())
        XCTAssertTrue(scene.assets.isEmpty)
        XCTAssertEqual(scene.images.count, 1)
        let empty = DocumentSnapshot.makeEmpty()
        let whole = try applied(LibraryService.prepare(.append, source: shop.scene, path: "Shop.macpoly", destination: empty).command(), to: empty)
        XCTAssertTrue(whole.assets.isEmpty)
        XCTAssertEqual(whole.images.count, 1)
    }

    func testAWorldBringsItsSkyOnceAndLeavesTheSceneAlone() throws {
        var shop = try shop()
        let sky = try image(120)
        shop.scene.images[sky.id] = sky
        shop.scene.environment.hdriImageID = sky.id
        shop.scene.environment.exposureStops = 1.5
        let start = DocumentSnapshot.makeDefault(), history = TransactionHistory(initialSnapshot: start)
        let result = try AssetImport(.world, from: shop.scene, path: "Shop.macpoly", method: .link, into: start)
        XCTAssertEqual(result.notes.count, 1)
        XCTAssertTrue(history.commit(command: result.command).isCommitted)
        let scene = history.currentSnapshot
        XCTAssertEqual(scene.environment, shop.scene.environment)
        XCTAssertEqual(scene.images.count, start.images.count + 1)
        XCTAssertEqual(scene.objects.keys, start.objects.keys)
        XCTAssertTrue(scene.libraryLinks.isEmpty)
        XCTAssertEqual(try bring(.world, shop.scene, .append, into: scene).scene.images.count, scene.images.count)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash())
        // The mark survives a copy with another identity.
        let marked = try applied(AssetMark.set(AssetMark(target: .world), in: shop.scene), to: shop.scene)
        XCTAssertEqual(marked.assetName(.world), "World")
    }

    // MARK: - Landing

    func testModelsStandOnTheirUnderside() {
        let box = BoundingBox3d(min: SIMD3(-1, 2, -1), max: SIMD3(3, 6, 1))
        func place(_ m: simd_double4x4, _ p: SIMD3<Double>) -> SIMD3<Double> { let v = m * SIMD4(p, 1); return SIMD3(v.x, v.y, v.z) }
        let point = SIMD3<Double>(5, 1, 2), foot = SIMD3<Double>(1, 2, 0), head = SIMD3<Double>(1, 6, 0)
        for normal in [SIMD3<Double>(0, 1, 0), SIMD3(1, 0, 0), SIMD3(0, -1, 0), simd_normalize(SIMD3<Double>(1, 1, 1)), SIMD3(0, 0, -1)] {
            let m = AssetPlacement.matrix(bounds: box, point: point, normal: normal)
            XCTAssertLessThan(simd_distance(place(m, foot), point), 1e-9)
            XCTAssertLessThan(simd_distance(place(m, head), point + normal * 4), 1e-9)
        }
        let straight = AssetPlacement.matrix(bounds: box, point: point, normal: SIMD3(1, 0, 0), upright: true)
        XCTAssertLessThan(simd_distance(place(straight, head), point + SIMD3(0, 4, 0)), 1e-9)
    }

    func testTheGroundIsOnlyFoundWhereItIsInView() {
        XCTAssertEqual(AssetPlacement.ground(origin: SIMD3(0, 2, 0), direction: SIMD3(0, -1, 1)), SIMD3(0, 0, 2))
        XCTAssertNil(AssetPlacement.ground(origin: SIMD3(0, 2, 0), direction: SIMD3(0, 1, 1)))
        XCTAssertNil(AssetPlacement.ground(origin: SIMD3(0, 2, 0), direction: SIMD3(0, 0, 1)))
        XCTAssertNil(AssetPlacement.ground(origin: SIMD3(0, 2, 0), direction: SIMD3(0, -1e-6, 1)))
    }
}

final class ModelLookTests: XCTestCase {
    /// Every part of a model has a finish, and no two parts look alike by accident.
    func testAModelArrivesDressed() throws {
        let chair = DocumentSnapshot.model("MidCenturyChair", mesh: try ProductDesignGenerators.midCenturyChair())
        let data = try XCTUnwrap(chair.objects.values.first?.kind.meshData), mesh = try XCTUnwrap(chair.meshes[data.meshID])
        XCTAssertFalse(data.materialSlots.contains(nil))
        XCTAssertLessThan(Int(mesh.faces.map(\.materialSlot).max() ?? 0), data.materialSlots.count)
        XCTAssertEqual(chair.materials.values.map(\.name).filter { $0 != "Walnut" }, ["Upholstery"] )
        // A material that is already there stays.
        var own = chair
        let before = own.materials
        own.dressModels()
        XCTAssertEqual(own.materials, before)
    }

    /// The models of the Library's Models page. Each part that has faces needs a finish of its own.
    func testEveryLibraryModelHasAFinishForEachPart() async throws {
        let models: [(String, @Sendable () throws -> MeshHandle)] = [
            ("ConcertGrandPiano", { try AcousticInstrumentGenerators.concertGrandPiano() }),
            ("BrilliantDiamond", { try PrecisionStructuralGenerators.facetedGemstone(cut: .brilliant, radius: 0.45, restOnY0: true) }),
            ("GothicArch", { try PrecisionStructuralGenerators.archway(style: .gothic) }),
            ("GeodesicDome", { try PrecisionStructuralGenerators.geodesicDome(radius: 1.1, subdivisions: 2, hemisphere: true) }),
            ("VenetianBridge", { try ArchitecturalBridgeGenerator.archedBridge() }),
            ("MidCenturyChair", { try ProductDesignGenerators.midCenturyChair() }),
            ("BrassPendant", { try ProductDesignGenerators.pendantLamp() }),
            ("CoastalLighthouse", { try CoastalLighthouseGenerator.lighthouseTower() }),
            ("TieredFountain", { try BotanicalConservatoryGenerators.tieredFountain() }),
            ("OrnatePlanter", { try BotanicalConservatoryGenerators.ornatePlanter() }),
            ("PagodaRoof", { try JapaneseArchitectureGenerators.pagodaRoof() }),
            ("ToriiGate", { try JapaneseArchitectureGenerators.toriiGate() }),
            ("CeramicTeapot", { try SculpturalAtelierGenerators.ceramicTeapot() }),
            ("PillarCandle", { try SculpturalAtelierGenerators.pillarCandle() }),
            ("ConceptSupercar", { try AutomotiveDesignGenerators.conceptSupercar() }),
            ("AlloyWheel", { try AutomotiveDesignGenerators.alloyWheel() }),
            ("CastleTower", { try MedievalArchitectureGenerators.castleTower() }),
            ("BattlementWall", { try MedievalArchitectureGenerators.battlementWall() }),
            ("RangefinderCamera", { try OpticalEquipmentGenerators.vintageCamera() }),
            ("PrimeCinemaLens", { try OpticalEquipmentGenerators.cameraLens() }),
            ("StradivariusViolin", { try StringInstrumentGenerators.classicalViolin() }),
            ("ViolinBow", { try StringInstrumentGenerators.violinBow() }),
            ("SailingYacht", { try MaritimeVesselGenerators.sailingYacht() }),
            ("HarborPier", { try MaritimeVesselGenerators.harborPier() }),
            ("ArtDecoTower", { try ArtDecoMetropolisGenerators.artDecoSkyscraper() }),
            ("RetroRocket", { try ArtDecoMetropolisGenerators.retroRocketShip() }),
            ("SteamLocomotive", { try RailwayHeritageGenerators.steamLocomotive() }),
            ("StoneViaduct", { try RailwayHeritageGenerators.stoneViaduct() }),
            ("GreatPyramid", { try AncientMonumentGenerators.steppedPyramid() }),
            ("AncientObelisk", { try AncientMonumentGenerators.ancientObelisk() }),
            ("HotAirBalloon", { try SteampunkAviationGenerators.hotAirBalloon() }),
            ("CrystalChandelier", { try SteampunkAviationGenerators.ornateChandelier() }),
            ("GrandBookshelf", { try PalaceAtelierGenerators.grandBookshelf() }),
            ("OrnateFireplace", { try PalaceAtelierGenerators.ornateFireplace() }),
            ("DeepSeaSubmersible", { try DeepSeaExplorationGenerators.bathysphereSubmersible() }),
            ("CoralReefCluster", { try DeepSeaExplorationGenerators.coralReefCluster() }),
            ("DamascusKatana", { try MasterCraftGenerators.katanaSword() }),
            ("AntiqueGlobe", { try MasterCraftGenerators.antiqueGlobe() }),
            ("OrbitalSatellite", { try OrbitalAerospaceGenerators.orbitalSatellite() }),
            ("LunarRover", { try OrbitalAerospaceGenerators.lunarRover() }),
            ("GrandClockTower", { try VictorianHeritageGenerators.clockTower() }),
            ("VintageStreetcar", { try VictorianHeritageGenerators.vintageStreetcar() }),
            ("VintageBiplane", { try GoldenAgeAtelierGenerators.vintageBiplane() }),
            ("TiffanyLamp", { try GoldenAgeAtelierGenerators.tiffanyLamp() }),
            ("ConcertGrandHarp", { try SymphonyAtelierGenerators.concertHarp() }),
            ("ObservatoryDome", { try SymphonyAtelierGenerators.observatoryDome() }),
            ("SteampunkAirship", { try MaritimeFantasyGenerators.steampunkAirship() }),
            ("TreasureGalleon", { try MaritimeFantasyGenerators.medievalGalleon() }),
            ("GrandPipeOrgan", { try CathedralHeritageGenerators.grandPipeOrgan() }),
            ("GothicRoseWindow", { try CathedralHeritageGenerators.gothicRoseWindow() }),
            ("ArtNouveauGazebo", { try RoyalPavilionGenerators.artNouveauGazebo() }),
            ("ImperialMoonBridge", { try RoyalPavilionGenerators.japanesePagodaBridge() }),
            ("MayanTemplePyramid", { try AncientCivilizationsGenerators.mayanTemplePyramid() }),
            ("VintageGramophone", { try AncientCivilizationsGenerators.vintageGramophone() }),
            ("WurlitzerJukebox", { try JazzAgeAtelierGenerators.vintageJukebox() }),
            ("ItalianEspressoMachine", { try JazzAgeAtelierGenerators.classicEspressoMachine() }),
            ("CyberHoverBike", { try CyberpunkMetropolisGenerators.hoverBike() }),
            ("NeoTokyoKiosk", { try CyberpunkMetropolisGenerators.cyberKiosk() }),
            ("MarsHabitatDome", { try MarsFrontierGenerators.marsHabitatDome() }),
            ("ExoMechWalker", { try MarsFrontierGenerators.mechWalker() }),
            ("VikingLongship", { try NordicFantasyGenerators.vikingLongship() }),
            ("NordicMeadHall", { try NordicFantasyGenerators.nordicMeadHall() }),
            ("CelestialAstrolabe", { try MythicRelicGenerators.celestialAstrolabe() }),
            ("ParisianCarousel", { try MythicRelicGenerators.victorianCarousel() }),
            ("SantoriniVilla", { try MediterraneanHeritageGenerators.mediterraneanVilla() }),
            ("BaroqueCarriage", { try MediterraneanHeritageGenerators.baroqueCarriage() }),
            ("AtlantisTemple", { try AtlantisSanctuaryGenerators.atlantisTridentTemple() }),
            ("GuardianDragon", { try AtlantisSanctuaryGenerators.guardianDragonStatue() }),
            ("VintageMotorcycle", { try GoldenAgeTransportGenerators.vintageMotorcycle() }),
            ("SwissChalet", { try GoldenAgeTransportGenerators.swissChalet() }),
            ("TajMahalPavilion", { try GrandWondersGenerators.tajMahalPavilion() }),
            ("SuspensionBridge", { try GrandWondersGenerators.suspensionBridge() }),
            ("ImperialGate", { try GrandWondersGenerators.imperialLanternGate() }),
            ("RoyalCrown", { try GrandWondersGenerators.royalCrownJewel() }),
            ("DutchWindmill", { try MonumentalEngineeringGenerators.dutchWindmill() }),
            ("CrystalFountain", { try MonumentalEngineeringGenerators.crystalFountain() }),
            ("TulipFlowerBed", { try PastoralWondersGenerators.tulipFlowerBed() }),
            ("RomanAqueduct", { try PastoralWondersGenerators.romanAqueduct() }),
            ("CyberMonorail", { try CyberMetropolisGenerators.cyberMonorailTrain() }),
            ("HoloBillboardTower", { try CyberMetropolisGenerators.holoBillboardTower() }),
            ("VenetianPalazzo", { try VenetianHeritageGenerators.venetianPalazzoFacade() }),
            ("BellCampanile", { try VenetianHeritageGenerators.grandBellCampanile() }),
            ("EiffelIronTower", { try MythicLandmarkGenerators.eiffelIronTower() }),
            ("AstralPortal", { try MythicLandmarkGenerators.crystalAstralPortal() }),
            ("IncaSunTemple", { try AndeanSanctuaryGenerators.incaSunTemple() }),
            ("SuspensionRopeBridge", { try AndeanSanctuaryGenerators.suspensionRopeBridge() }),
            ("PetraTreasury", { try DesertWondersGenerators.petraTreasuryFacade() }),
            ("DesertCaravanTent", { try DesertWondersGenerators.desertCaravanTent() }),
            ("JapaneseTeaHouse", { try JapaneseGardenGenerators.japaneseTeaHouse() }),
            ("SakuraCherryTree", { try JapaneseGardenGenerators.sakuraCherryTree() }),
        ]
        let problems = await withTaskGroup(of: String?.self) { group in
            for (name, make) in models {
                group.addTask {
                    guard ModelLooks.covers(name) else { return "\(name) has no finishes" }
                    guard let mesh = try? make() else { return "\(name) cannot be made" }
                    let parts = Set(mesh.faces.map { Int($0.materialSlot) }), looks = ModelLooks.materials(for: name).count
                    return parts == Set(0..<looks) ? nil : "\(name) has parts \(parts.sorted()) and \(looks) finishes"
                }
            }
            return await group.reduce(into: [String]()) { if let problem = $1 { $0.append(problem) } }
        }
        XCTAssertEqual(problems.sorted(), [])
    }
}
