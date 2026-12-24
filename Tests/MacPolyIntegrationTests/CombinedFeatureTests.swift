import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import XCTest

/// Features that were built apart, used together in one project.
final class CombinedFeatureTests: XCTestCase {
    private func apply(_ commands: [DocumentCommand], _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .batch(commands: commands, label: "Set up"), to: scene, selection: .init()).get().snapshot
    }

    private func reopen(_ scene: DocumentSnapshot) throws -> (DocumentSnapshot, PackageManifest) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        return (try PackageReader().read(at: url).snapshot, manifest)
    }

    private func picture() throws -> PolyCore.ImageResource {
        let pixels = Data([UInt8](repeating: 180, count: 16))
        return PolyCore.ImageResource(name: "Blueprint.png", format: .png, width: 2, height: 2,
                                      encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: 2, height: 2).get())
    }

    private var recipe: SurfaceWear.Recipe { SurfaceWearPreset.paintedMetal.recipe(size: 2, resolution: 256) }

    /// Live nodes and physics in one project: both are saved, both come through a library link, and both keep their own choices.
    func testMaterialNodesAndPhysicsShareAProject() throws {
        func image(_ shade: UInt8) throws -> PolyCore.ImageResource {
            PolyCore.ImageResource(name: "\(shade).png", format: .png, width: 1, height: 1,
                                   encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([shade, shade, shade, 255]), width: 1, height: 1).get())
        }
        func named(_ name: String, _ scene: DocumentSnapshot) throws -> ObjectID {
            try XCTUnwrap(scene.objects.values.first { $0.name == name }?.id, name)
        }
        func painted(_ scene: DocumentSnapshot, _ shade: UInt8) throws -> DocumentCommand {
            let map = try image(shade)
            var material = try XCTUnwrap(scene.materials.values.first { $0.name == "Live" })
            material.shaderGraph = ShaderNodeGraph(nodes: material.shaderGraph?.nodes ?? [ShaderNodeKind.principledOutput.fresh()],
                                                   maps: ShaderNodeMaps(resolution: 256, images: [map.id]))
            material.baseColorTexture = TextureBinding(imageID: map.id)
            return .setMaterialNodes(material: material, images: [map])
        }
        func solved(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try apply([.setPhysicsResult(PhysicsRun.bake(scene))], scene)
        }

        var scene = DocumentSnapshot.makeEmpty()
        let material = MaterialResource(name: "Live")
        scene.materials[material.id] = material
        for (name, height) in [("Crate", 3.0), ("Beam", 5.0)] {
            let mesh = MeshHandle.cube()
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: [0, height, 0]),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            scene = try apply([.addObject(object: object, mesh: mesh)], scene)
        }
        let crate = try named("Crate", scene), beam = try named("Beam", scene)
        scene = try apply([painted(scene, 90),
                           .setObjectPhysics(settings: [crate: ObjectPhysics(mass: 4), beam: ObjectPhysics(kind: .obstacle)]),
                           .setScenePhysics(world: .init(endFrame: 12), joints: [PhysicsJoint(name: "Hinge", kind: .hinge, first: crate, second: beam)])], scene)
        scene = try solved(scene)

        let (opened, manifest) = try reopen(scene)
        XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
        XCTAssertEqual(Set(manifest.requiredFeatures), ["material-nodes.v1", "physics.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.15.0")
        XCTAssertTrue(PhysicsRun.status(of: opened) == .current, "New images must not make the motion out of date.")

        // A linked copy, changed here in its physics and in the library in its nodes, keeps both changes without a question.
        let empty = DocumentSnapshot.makeEmpty()
        var shot = try apply([LibraryService.prepare(.link, source: opened, path: "/library.macpoly", destination: empty).command()], empty)
        let copy = try named("Crate", shot)
        shot = try apply([.setObjectPhysics(settings: [copy: ObjectPhysics(mass: 9)])], shot)
        let next = try apply([painted(opened, 200)], opened)
        let link = try XCTUnwrap(shot.libraryLinks.first)
        let plan = try LibraryService.prepare(.resync(link.id), source: next, path: "/library.macpoly", destination: shot)
        XCTAssertEqual(plan.conflicts.map(\.field), [])
        shot = try apply([plan.command()], shot)
        XCTAssertEqual(shot.objects[copy]?.physics?.mass, 9)
        XCTAssertEqual(shot.physics?.joints.map(\.name), ["Hinge"])
        let live = try XCTUnwrap(shot.materials.values.first { $0.name == "Live" })
        XCTAssertEqual(live.shaderGraph?.maps?.images, [live.baseColorTexture?.imageID].compactMap { $0 })
        XCTAssertEqual(live.baseColorTexture.flatMap { shot.images[$0.imageID] }?.sha256, try image(200).sha256)
        XCTAssertEqual(shot.images.count, 1, "The replaced image is gone.")
        XCTAssertEqual(try reopen(shot).0.semanticHash(), shot.semanticHash())
    }

    func testReferenceCurveArrayAndWearShareAProject() throws {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, renderVisible: false, kind: .mesh(.init(meshID: MeshID())))
        let curve = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [4, 0, 0]), CurvePoint([12, 4, 0], incoming: [8, 4, 0])], basis: .bezier)
        let image = try picture()
        let reference = ReferencePicture(name: "Blueprint", imageID: image.id, size: SIMD2(2, 2))
        let array = ModifierSpec(kind: .surface(.curveArray(.init(target: path.id, spacing: .count, count: 3))))
        let plain = try apply([.addGeometry(object: path, source: .curve(curve)), .addModifier(objectID: host, modifier: array),
                               .addImage(image: image), .setReferencePictures([reference])], start)

        let baked = try SurfaceWearBaker.bake(objects: [host], recipe: recipe, in: plain, unwrap: true)
        let worn = try apply([baked.command], plain)
        let (opened, manifest) = try reopen(worn)
        XCTAssertEqual(opened.semanticHash(), worn.semanticHash())
        XCTAssertTrue(Set(manifest.requiredFeatures).isSuperset(of: ["curve-modifiers.v1", "reference-pictures.v1", "surface-wear.v1"]))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.13.0")
        XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: host, in: opened).isCurrent)

        // The delivered file has the wear and not the blueprint.
        let options = GLBExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        let glb = try GLBExporter.exportGLB(snapshot: opened, options: options).data
        XCTAssertNil(glb.range(of: image.encodedBytes))
        let delivered = try GLBImporter.importGLB(data: glb).snapshot
        XCTAssertTrue(delivered.materials.values.contains { $0.baseColorTexture != nil && $0.metallicRoughnessTexture != nil })

        // Removing the wear and cleaning up leaves the blueprint and the curve array alone.
        let cleaned = try apply([SurfaceWearBaker.removal(of: [host]), .removeUnusedResources], opened)
        XCTAssertEqual(cleaned.referencePictures, [reference])
        XCTAssertNotNil(cleaned.images[image.id])
        XCTAssertEqual(cleaned.objects[host]?.kind.meshData?.modifiers, [array])
        XCTAssertEqual(cleaned.objects[host]?.kind.meshData?.materialSlots, plain.objects[host]?.kind.meshData?.materialSlots)
    }

    func testMovingTheCurveMakesWearOutOfDate() throws {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let path = SceneObject(name: "Path", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        let curve = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [2, 0, 0]), CurvePoint([6, 2, 0], incoming: [4, 2, 0])], basis: .bezier)
        let bend = ModifierSpec(kind: .surface(.curve(.init(target: path.id, stretch: true))))
        let bent = try apply([.addGeometry(object: path, source: .curve(curve)), .addModifier(objectID: host, modifier: bend)], start)
        var worn = try apply([try SurfaceWearBaker.bake(objects: [host], recipe: recipe, in: bent, unwrap: true).command], bent)
        XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: host, in: worn).isCurrent)
        worn.objects[path.id]?.transform.translation.z += 1.5
        XCTAssertFalse(try SurfaceWearBaker.inspect(objectID: host, in: worn).isCurrent)
    }

    func testWearOnAnImportedRigKeepsItsMotion() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let rig = try ExchangeRegistry.read(.fbx, from: root.appendingPathComponent("Fixtures/Parity/fbx/rig.fbx")).snapshot
        let body = try XCTUnwrap(rig.objectOrder.first { rig.objects[$0]?.kind.meshData != nil })
        let worn = try apply([try SurfaceWearBaker.bake(objects: [body], recipe: recipe, in: rig, unwrap: true).command], rig)
        let (opened, _) = try reopen(worn)
        XCTAssertEqual(opened.semanticHash(), worn.semanticHash())
        XCTAssertEqual(opened.clips.count, rig.clips.count)
        XCTAssertGreaterThan(opened.clips.count, 0)
        XCTAssertNotNil(opened.objects[body]?.surfaceWear)
    }

    /// Paint covers live nodes and gives them back. A copy of the material may change its nodes in the meantime.
    func testPaintAndLiveMaterialNodesShareAProject() throws {
        let id = MaterialID(), copy = MaterialID(), mesh = MeshHandle.cube(size: .one)
        let graph = ShaderNodeGraph.makePreset("marble"), start = DocumentSnapshot.makeEmpty(name: "Nodes and paint")
        let object = SceneObject(name: "Crate", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [id])))
        let plain = try apply([.createMaterial(material: MaterialResource(id: id, name: "Marble")), .addObject(object: object, mesh: mesh)], start)
        let live = try apply([MaterialNodeBaker.bake(graph, for: id, in: plain, resolution: 64).command(), .duplicateMaterial(materialID: id, newID: copy)], plain)
        let original = try XCTUnwrap(live.materials[id]), pictures = Set(original.shaderGraph?.maps?.images ?? [])
        XCTAssertFalse(pictures.isEmpty)

        let target = try PaintTarget(objectID: object.id, slot: 0, in: live, size: 1024, unwrap: true), tools = PaintCompositor(images: target.images)
        let layer = PaintLayer(name: "Layer 1"), first = try target.stack.applying(.add(layer))
        let filled = try first.filling(.object, layer: layer.id, values: .init(color: [0, 0, 1]), surface: target.surface(in: live), slot: 0, compositor: tools)
        let painted = try apply([target.command("Fill", to: filled, compositor: tools)], live)
        XCTAssertNil(painted.materials[id]?.shaderGraph, "The paint shows, not the nodes.")

        // Only the paint still needs these pictures once the copy has others.
        var other = ShaderNodeGraph.makePreset("wood")
        other.maps = nil
        let edited = try apply([MaterialNodeBaker.bake(other, for: copy, in: painted, resolution: 64).command()], painted)
        XCTAssertNotEqual(Set(edited.materials[copy]?.shaderGraph?.maps?.images ?? []), pictures)
        XCTAssertTrue(pictures.isSubset(of: edited.images.keys), "The material below the paint keeps its pictures.")

        // Nodes cannot replace the look below the paint without a word.
        XCTAssertThrowsError(try apply([MaterialNodeBaker.bake(other, for: id, in: edited, resolution: 64).command()], edited))

        let (opened, manifest) = try reopen(edited)
        XCTAssertEqual(opened.semanticHash(), edited.semanticHash())
        XCTAssertTrue(Set(manifest.requiredFeatures).isSuperset(of: ["material-nodes.v1", "paint-layers.v1"]))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.14.0")

        func unpainted(_ scene: DocumentSnapshot, _ id: MaterialID) throws -> DocumentSnapshot {
            try apply([.setPaintLayers(.remove(try XCTUnwrap(scene.paintStacks[id]), from: id, keepingMaps: false))], scene)
        }
        let back = try unpainted(opened, id)
        XCTAssertEqual(back.materials[id], original)
        XCTAssertTrue(pictures.isSubset(of: back.images.keys))

        // Another project that links to this one gets both materials whole, and a new version with other pictures too.
        let shot = DocumentSnapshot.makeEmpty(name: "Shot")
        let linked = try apply([LibraryService.prepare(.link, source: opened, path: "Crate.macpoly", destination: shot).command()], shot), paintedID = try XCTUnwrap(linked.paintStacks.keys.first)
        var next = try apply([MaterialNodeBaker.bake(other, for: copy, in: opened, resolution: 32).command()], opened)
        next.generation = max(next.generation, opened.generation + 1)
        let link = try XCTUnwrap(linked.libraryLinks.first)
        let resync = try LibraryService.prepare(.resync(link.id), source: next, path: link.path, destination: linked)
        XCTAssertTrue(resync.conflicts.isEmpty, "\(resync.conflicts)")
        for scene in [linked, try apply([resync.command()], linked)] {
            let (again, _) = try reopen(scene)
            XCTAssertEqual(again.semanticHash(), scene.semanticHash())
            let bare = try unpainted(scene, paintedID), maps = try XCTUnwrap(bare.materials[paintedID]?.shaderGraph?.maps)
            XCTAssertEqual(maps.images.count, pictures.count)
            for image in maps.images { XCTAssertNotNil(bare.images[image]) }
        }
    }

    /// A painted cloth moves by physics while the nodes of another object show it.
    func testPaintedClothThatMovesIsReadByNodes() throws {
        let start = DocumentSnapshot.makeEmpty(name: "Banner"), id = MaterialID(), cloth = MeshHandle.plane(segX: 4, segZ: 4), cube = MeshHandle.cube()
        let flag = SceneObject(name: "Flag", collectionID: start.rootCollectionID, transform: Transform(translation: [0, 3, 0]),
                               kind: .mesh(.init(meshID: cloth.meshID, materialSlots: [id])))
        let reader = SceneObject(name: "Reader", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID)))
        var info = GeometryNode.fresh(.objectInfo)
        info.parameters["object"] = .string(flag.id.uuidString)
        info.parameters["asInstance"] = .bool(false)
        let out = GeometryNode(name: "Out", kind: .groupOutput)
        let graph = GeometryNodeGraph(nodes: [info, out], links: [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")],
                                      formatVersion: 2)
        var scene = try apply([.createMaterial(material: MaterialResource(id: id, name: "Cloth")), .addObject(object: flag, mesh: cloth),
                               .addObject(object: reader, mesh: cube), .setGeometryGraph(objectID: reader.id, graph: graph),
                               .setObjectPhysics(settings: [flag.id: ObjectPhysics(kind: .cloth)]),
                               .setScenePhysics(world: .init(endFrame: 6), joints: [])], start)
        scene = try apply([.setPhysicsResult(PhysicsRun.bake(scene))], scene)
        XCTAssertNotNil(scene.meshMotions[flag.id])

        // Painting afterwards leaves the motion in place, even when it makes a UV map.
        let target = try PaintTarget(objectID: flag.id, slot: 0, in: scene, size: 256, unwrap: true), tools = PaintCompositor(images: target.images)
        let layer = PaintLayer(name: "Red"), stack = try target.stack.applying(.add(layer))
            .filling(.object, layer: layer.id, values: .init(color: [1, 0, 0]), surface: target.surface(in: scene), slot: 0, compositor: tools)
        scene = try apply([target.command("Fill", to: stack, compositor: tools)], scene)
        XCTAssertTrue(PhysicsRun.status(of: scene) == .current, "Paint must not make the motion out of date.")

        let (opened, manifest) = try reopen(scene)
        XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
        XCTAssertEqual(manifest.minimumReaderVersion, "1.15.0")
        XCTAssertTrue(Set(manifest.requiredFeatures).isSuperset(of: ["geometry-scene.v1", "paint-layers.v1", "physics.v1"]), "\(manifest.requiredFeatures)")

        let empty = DocumentSnapshot.makeEmpty(name: "Shot")
        let shot = try apply([LibraryService.prepare(.append, source: opened, path: "Banner.macpoly", destination: empty).command()], empty)
        XCTAssertEqual(shot.paintStacks.count, 1)
        for scene in [opened, shot] {
            let clip = try XCTUnwrap(scene.physics?.result?.clipID), evaluator = SceneEvaluator(mode: .differential)
            let ids = Dictionary(uniqueKeysWithValues: scene.objects.values.map { ($0.name, $0.id) })
            var last = Double.infinity
            for frame in [0, 3, 6] {
                let packet = evaluator.evaluate(snapshot: scene, clipID: clip, frame: frame)
                XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
                func bounds(_ name: String) throws -> BoundingBox3d {
                    let instance = try XCTUnwrap(packet.instances.first { $0.objectID == ids[name] })
                    return try XCTUnwrap(packet.meshes[instance.contentKey]).localBounds
                }
                let low = try bounds("Flag").min.y
                XCTAssertEqual(try bounds("Reader").min.y, low + 3, accuracy: 1e-6, "The nodes see the flag where it stands in the scene.")
                XCTAssertLessThan(low, last)
                last = low
            }
        }
    }
}
