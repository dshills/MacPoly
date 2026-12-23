import XCTest
@testable import PolyCore

/// Pictures, generated images and the followed object keep their meaning when identities change.
final class MaterialNodeLibraryTests: XCTestCase {
    private let empty = DocumentSnapshot.makeEmpty()

    private func image(_ shade: UInt8) throws -> PolyCore.ImageResource {
        ImageResource(name: "\(shade).png", format: .png, width: 1, height: 1,
                      encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([shade, shade, shade, 255]), width: 1, height: 1).get())
    }

    private func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func plan(_ mode: LibraryImport, _ source: DocumentSnapshot, _ target: DocumentSnapshot,
                      _ choices: [String: LibraryResolution] = [:]) throws -> LibraryPlan {
        try LibraryService.prepare(mode, source: source, path: "Library.macpoly", destination: target, resolutions: choices)
    }

    private func live() throws -> (scene: DocumentSnapshot, material: MaterialID, object: ObjectID) {
        var scene = DocumentSnapshot.makeEmpty()
        let picture = try image(200), map = try image(90), mesh = MeshHandle.cube()
        let material = MaterialResource(name: "Live")
        scene.images[picture.id] = picture
        scene.materials[material.id] = material
        let object = SceneObject(name: "Crate", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        scene = try apply(.addObject(object: object, mesh: mesh, meshName: "Crate"), to: scene)
        var photo = ShaderNodeKind.imageTexture.fresh()
        photo.texture = TextureBinding(imageID: picture.id)
        let surface = ShaderNodeKind.principledOutput.fresh()
        var next = material
        next.shaderGraph = ShaderNodeGraph(nodes: [photo, surface],
            links: [NodeLink(fromNodeID: photo.id, fromSocket: "Color", toNodeID: surface.id, toSocket: "BaseColor")],
            maps: ShaderNodeMaps(resolution: 256, images: [map.id], surface: .init(objectID: object.id, source: "shape")))
        next.baseColorTexture = TextureBinding(imageID: map.id)
        return (try apply(.setMaterialNodes(material: next, images: [map]), to: scene), material.id, object.id)
    }

    /// What a new bake does: one new image, one changed setting.
    private func rebaked(_ scene: DocumentSnapshot, _ id: MaterialID, _ shade: UInt8) throws -> DocumentSnapshot {
        let map = try image(shade)
        var material = try XCTUnwrap(scene.materials[id])
        let surface = try XCTUnwrap(material.shaderGraph?.nodes.firstIndex { $0.kind == .principledOutput })
        material.shaderGraph?.nodes[surface].parameters["metallic"] = .float(Double(shade) / 255)
        material.shaderGraph?.maps?.images = [map.id]
        material.baseColorTexture = TextureBinding(imageID: map.id)
        material.metallicFactor = Double(shade) / 255
        return try apply(.setMaterialNodes(material: material, images: [map]), to: scene)
    }

    /// Every identity a live material holds exists, and its color is one of its own images.
    private func check(_ material: MaterialResource, in scene: DocumentSnapshot, line: UInt = #line) throws {
        let graph = try XCTUnwrap(material.shaderGraph, line: line), maps = try XCTUnwrap(graph.maps, line: line)
        for id in graph.nodes.compactMap({ $0.texture?.imageID }) + maps.images { XCTAssertNotNil(scene.images[id], line: line) }
        XCTAssertEqual(maps.images, [material.baseColorTexture?.imageID].compactMap { $0 }, line: line)
        if let object = maps.surface?.objectID { XCTAssertNotNil(scene.objects[object], line: line) }
    }

    func testAppendAndLinkGiveNewIdentitiesToEverything() throws {
        let (source, id, object) = try live()
        for mode in [LibraryImport.append, .link] {
            let target = try apply(plan(mode, source, empty).command(), to: empty)
            let copy = try XCTUnwrap(target.materials.values.first { $0.name == "Live" })
            try check(copy, in: target)
            XCTAssertNotEqual(copy.id, id)
            XCTAssertNotEqual(copy.shaderGraph?.maps?.surface?.objectID, object)
            XCTAssertTrue(Set(copy.shaderGraph!.maps!.images).isDisjoint(with: source.images.keys))
            XCTAssertEqual(copy.shaderGraph?.maps?.surface?.source, "shape", "The copy is as current as the original.")
            XCTAssertEqual(target.images.count, 2)
        }
    }

    func testAppendingTwiceReusesALiveMaterial() throws {
        let (source, _, _) = try live()
        let once = try apply(plan(.appendReuse, source, empty).command(), to: empty)
        let twice = try apply(plan(.appendReuse, source, once).command(), to: once)
        XCTAssertEqual(twice.materials, once.materials, "One material, which still follows the first copy.")
        XCTAssertEqual(twice.images.count, 2)
        XCTAssertEqual(twice.objects.values.filter { $0.name == "Crate" }.count, 2)
        try check(XCTUnwrap(twice.materials.values.first), in: twice)
    }

    func testResyncReplacesNodesAndImagesTogether() throws {
        let (source, id, _) = try live()
        let shot = try apply(plan(.link, source, empty).command(), to: empty)
        let link = try XCTUnwrap(shot.libraryLinks.first), local = link.localID(id)
        let changed = try rebaked(source, id, 40)
        let update = try plan(.resync(link.id), changed, shot)
        XCTAssertEqual(update.conflicts.count, 0)
        let next = try apply(update.command(), to: shot)
        try check(XCTUnwrap(next.materials[local]), in: next)
        XCTAssertEqual(next.materials[local]?.metallicFactor, 40.0 / 255)
        XCTAssertEqual(next.images.count, 2, "The replaced image is gone.")

        // Edited on both sides: one question, and either answer keeps nodes and images together.
        let mine = try rebaked(shot, local, 70), asked = try plan(.resync(link.id), changed, mine)
        XCTAssertEqual(asked.conflicts.map(\.field), ["shaderGraph"])
        let question = try XCTUnwrap(asked.conflicts.first)
        for (answer, shade) in [(LibraryResolution.local, 70.0), (.upstream, 40)] {
            let result = try apply(plan(.resync(link.id), changed, mine, [question.id: answer]).command(), to: mine)
            let material = try XCTUnwrap(result.materials[local])
            try check(material, in: result)
            XCTAssertEqual(material.metallicFactor, shade / 255)
            XCTAssertEqual(result.images.count, 2)
        }
    }

    /// Images that keep their identity but change their pixels go with the nodes that were chosen, without a second question.
    func testImagesFollowTheChosenNodes() throws {
        let (source, id, _) = try live()
        let shot = try apply(plan(.link, source, empty).command(), to: empty)
        let link = try XCTUnwrap(shot.libraryLinks.first), local = link.localID(id)
        func edited(_ scene: DocumentSnapshot, _ id: MaterialID, _ shade: UInt8, repaint: Bool) throws -> DocumentSnapshot {
            var material = try XCTUnwrap(scene.materials[id])
            material.shaderGraph?.nodes[1].parameters["metallic"] = .float(Double(shade) / 255)
            material.metallicFactor = Double(shade) / 255
            let next = try apply(.setMaterialNodes(material: material, images: []), to: scene)
            guard repaint else { return next }
            return try apply(.relinkImage(imageID: XCTUnwrap(material.baseColorTexture?.imageID), newImage: image(shade)), to: next)
        }
        func sha(_ scene: DocumentSnapshot, _ id: MaterialID) -> String? {
            scene.materials[id]?.baseColorTexture.flatMap { scene.images[$0.imageID]?.sha256 }
        }
        let changed = try edited(source, id, 40, repaint: true), factorOnly = try edited(source, id, 40, repaint: false)
        let cases = [("both repainted", changed, try edited(shot, local, 70, repaint: true)),
                     ("repainted upstream", changed, try edited(shot, local, 70, repaint: false)),
                     ("new image here, same image upstream", factorOnly, try rebaked(shot, local, 70)),
                     ("new image here, repainted upstream", changed, try rebaked(shot, local, 70))]
        for (name, upstream, mine) in cases {
            let asked = try plan(.resync(link.id), upstream, mine)
            XCTAssertEqual(asked.conflicts.map(\.field), ["shaderGraph"], name)
            let question = try XCTUnwrap(asked.conflicts.first)
            for answer in [LibraryResolution.local, .upstream] {
                let result = try apply(plan(.resync(link.id), upstream, mine, [question.id: answer]).command(), to: mine)
                try check(XCTUnwrap(result.materials[local]), in: result)
                XCTAssertEqual(result.materials[local]?.metallicFactor, (answer == .local ? 70.0 : 40) / 255, name)
                XCTAssertEqual(sha(result, local), answer == .local ? sha(mine, local) : sha(upstream, id), "\(name) \(answer)")
            }
        }
    }

    func testBringingBackADeletedMaterialBringsItsImages() throws {
        let (source, id, _) = try live()
        let shot = try apply(plan(.link, source, empty).command(), to: empty)
        let link = try XCTUnwrap(shot.libraryLinks.first), local = link.localID(id)
        var mine = shot
        let made = Set(try XCTUnwrap(mine.materials[local]?.shaderGraph?.maps?.images))
        XCTAssertFalse(made.isEmpty)
        for object in mine.objects.keys {
            guard case .mesh(var mesh) = mine.objects[object]?.kind else { continue }
            mesh.materialSlots = mesh.materialSlots.map { $0 == local ? nil : $0 }
            mine.objects[object]?.kind = .mesh(mesh)
        }
        mine.materials[local] = nil
        for image in made { mine.images[image] = nil }
        var changed = source
        changed.materials[id]?.metallicFactor = 0.3
        let asked = try plan(.resync(link.id), changed, mine)
        var answers = [String: LibraryResolution]()
        for question in asked.conflicts { answers[question.id] = .upstream }
        let result = try apply(plan(.resync(link.id), changed, mine, answers).command(), to: mine)
        try check(XCTUnwrap(result.materials[local]), in: result)
    }

    func testDuplicateSharesImagesUntilOneIsEdited() throws {
        let (scene, id, _) = try live(), copyID = MaterialID()
        let both = try apply(.duplicateMaterial(materialID: id, newID: copyID), to: scene)
        let shared = try XCTUnwrap(both.materials[id]?.baseColorTexture?.imageID)
        XCTAssertEqual(both.materials[copyID]?.baseColorTexture?.imageID, shared)
        let edited = try rebaked(both, copyID, 10)
        XCTAssertNotNil(edited.images[shared], "The original still shows it.")
        try check(XCTUnwrap(edited.materials[id]), in: edited)
        try check(XCTUnwrap(edited.materials[copyID]), in: edited)
        XCTAssertNil(try rebaked(edited, id, 20).images[shared], "Nobody uses it any more.")
    }

    func testRelinkingAndRemovingUnusedImagesKeepsNodesWhole() throws {
        let (scene, id, _) = try live()
        let picture = try XCTUnwrap(scene.materials[id]?.shaderGraph?.nodes.compactMap(\.texture).first?.imageID)
        let relinked = try apply(.relinkImage(imageID: picture, newImage: image(5)), to: scene)
        XCTAssertEqual(relinked.materials[id], scene.materials[id])
        XCTAssertNotEqual(relinked.images[picture]?.sha256, scene.images[picture]?.sha256)
        var painted = try XCTUnwrap(relinked.materials[id])
        painted.baseColorTexture = nil
        let tidy = try apply(.removeUnusedResources, to: apply(.updateMaterial(material: painted), to: relinked))
        XCTAssertEqual(Set(tidy.images.keys), Set(scene.images.keys), "The nodes still name both images.")
    }

    /// A deleted shape stays named, so the material can say what is missing. The project stays valid.
    func testDeletedShapeIsKeptByNameAndStillImports() throws {
        let (scene, id, object) = try live()
        let without = try apply(.deleteObjects(objectIDs: [object], keepChildren: false), to: scene)
        XCTAssertEqual(without.materials[id]?.shaderGraph?.maps?.surface?.objectID, object)
        XCTAssertNoThrow(try without.validateLibraryClosure())
        let target = try apply(plan(.append, without, empty).command(), to: empty)
        let copy = try XCTUnwrap(target.materials.values.first)
        XCTAssertNotNil(copy.shaderGraph?.maps?.surface)
        XCTAssertNil(copy.shaderGraph?.maps?.surface.flatMap { target.objects[$0.objectID] })
    }
}
