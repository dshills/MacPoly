import PolyCore
@testable import PolyStorage
import XCTest

final class MaterialNodeStorageTests: XCTestCase {
    private func image(_ shade: UInt8) throws -> PolyCore.ImageResource {
        ImageResource(name: "\(shade).png", format: .png, width: 1, height: 1,
                      encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([shade, shade, shade, 255]), width: 1, height: 1).get())
    }

    /// A project with one live material: a picture feeds the color, and the color map was made from it.
    private func live() throws -> (scene: DocumentSnapshot, material: MaterialID, picture: ImageID, map: ImageID) {
        var scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let picture = try image(200), map = try image(90)
        scene.images[picture.id] = picture
        var photo = ShaderNodeKind.imageTexture.fresh(), ramp = ShaderNodeKind.colorRamp.fresh()
        photo.texture = TextureBinding(imageID: picture.id, wrapS: .mirroredRepeat, wrapT: .clampToEdge, minFilter: .nearest, magFilter: .linear)
        ramp.ramp = ShaderColorRamp(stops: (0..<32).map { .init(Double($0) / 31, [Double($0) / 31, 0.5, 0, 1]) })
        let surface = ShaderNodeKind.principledOutput.fresh()
        let graph = ShaderNodeGraph(name: "Live", nodes: [photo, ramp, surface], links: [
            NodeLink(fromNodeID: photo.id, fromSocket: "Color", toNodeID: ramp.id, toSocket: "Fac"),
            NodeLink(fromNodeID: ramp.id, fromSocket: "Color", toNodeID: surface.id, toSocket: "BaseColor")
        ], maps: ShaderNodeMaps(resolution: 512, images: [map.id], surface: .init(objectID: owner, uvLayerID: 0, source: "abc")))
        var material = MaterialResource(name: "Live")
        scene.materials[material.id] = material
        material.shaderGraph = graph
        material.baseColorTexture = TextureBinding(imageID: map.id)
        scene = try DocumentReducer.apply(command: .setMaterialNodes(material: material, images: [map], label: "Nodes"), to: scene,
                                          selection: SelectionState()).get().snapshot
        return (scene, material.id, picture.id, map.id)
    }

    private func write(_ scene: DocumentSnapshot) throws -> (manifest: PackageManifest, scene: DocumentSnapshot) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        return (manifest, try PackageReader().read(at: url).snapshot)
    }

    func testLiveNodesSurviveSaveAndDeclareTheirFeature() throws {
        let (scene, id, _, _) = try live()
        var (manifest, reopened) = try write(scene)
        XCTAssertTrue(manifest.requiredFeatures.contains("material-nodes.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.14.0")
        XCTAssertEqual(reopened.materials[id], scene.materials[id])
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        manifest.requiredFeatures.removeAll { $0 == "material-nodes.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
    }

    func testOnlyNewKindsPicturesAndLiveMapsNeedTheFeature() throws {
        var scene = DocumentSnapshot.makeDefault(), material = MaterialResource(name: "Old")
        func features(_ graph: ShaderNodeGraph) throws -> [String] {
            material.shaderGraph = graph
            scene.materials[material.id] = material
            return try PackageFeature.requirements(for: scene, limits: .default).features
        }
        let old: [ShaderNodeKind] = [.texCoord, .noiseTexture, .voronoiTexture, .checkerTexture, .waveTexture, .colorRamp, .mixColor, .math, .fresnel, .principledOutput]
        var graph = ShaderNodeGraph(nodes: old.map { ShaderNode(name: $0.title, kind: $0) })
        XCTAssertFalse(try features(graph).contains("material-nodes.v1"))
        let text = String(decoding: try PackageCodec.encodeMaterial(material, images: [:]), as: UTF8.self)
        XCTAssertFalse(text.contains("maps") || text.contains("\"texture\""), "Older graphs keep their bytes.")
        graph.maps = ShaderNodeMaps()
        XCTAssertTrue(try features(graph).contains("material-nodes.v1"))
        for kind in ShaderNodeKind.allCases where !old.contains(kind) {
            XCTAssertTrue(try features(ShaderNodeGraph(nodes: [kind.fresh()])).contains("material-nodes.v1"), kind.rawValue)
        }
    }

    func testOnlyBlenderWavesNeedTheNewReader() throws {
        var scene = DocumentSnapshot.makeDefault(), material = MaterialResource(name: "Wave")
        for style in ["native", "blender"] {
            var wave = ShaderNodeKind.waveTexture.fresh()
            wave.parameters["spacing"] = .string(style)
            material.shaderGraph = ShaderNodeGraph(nodes: [wave])
            scene.materials[material.id] = material
            let (manifest, reopened) = try write(scene)
            XCTAssertEqual(manifest.requiredFeatures.contains("blender-wave.v1"), style == "blender")
            XCTAssertEqual(reopened.materials[material.id]?.shaderGraph, material.shaderGraph)
            XCTAssertFalse(reopened.isReadOnly)
        }
    }

    func testOnlyBlenderVoronoiCellsNeedTheNewReader() throws {
        var scene = DocumentSnapshot.makeDefault(), material = MaterialResource(name: "Cell")
        for style in ["native", "blender"] {
            var voronoi = ShaderNodeKind.voronoiTexture.fresh()
            voronoi.parameters["sampling"] = .string(style)
            material.shaderGraph = ShaderNodeGraph(nodes: [voronoi])
            scene.materials[material.id] = material
            let (manifest, reopened) = try write(scene)
            XCTAssertEqual(manifest.requiredFeatures.contains("blender-voronoi.v1"), style == "blender")
            XCTAssertEqual(reopened.materials[material.id]?.shaderGraph, material.shaderGraph)
            XCTAssertFalse(reopened.isReadOnly)
        }
    }

    func testDamagedNodesAreRefusedWithAReason() throws {
        let (scene, id, picture, _) = try live()
        let material = try XCTUnwrap(scene.materials[id])
        let good = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeMaterial(material, images: scene.images))
        let known = Dictionary(uniqueKeysWithValues: scene.images.values.map {
            ($0.id, ImageResourceDescriptor(id: $0.id, sha256: $0.sha256, format: $0.format, displayName: $0.name))
        })
        func decode(_ change: (inout [String: CanonicalJSONValue]) -> Void, images: [ImageID: ImageResourceDescriptor]? = nil) throws -> Bool {
            var item = good, graph = try XCTUnwrap(good["shaderGraph"]?.objectValue)
            change(&graph)
            item["shaderGraph"] = .object(graph)
            let list = images ?? known
            var found = [ImageID: ImageResourceDescriptor](), unknown = [String: Data]()
            return try PackageCodec.decodeMaterial(from: item, expectedID: id, imageDescriptorsByID: list,
                imageDescriptorsByDigestKey: Dictionary(uniqueKeysWithValues: list.values.map { ("\($0.sha256)", $0) }),
                discoveredImages: &found, unknownOptionalJSON: &unknown).losslessUnknowns
        }
        func node(_ graph: inout [String: CanonicalJSONValue], _ i: Int, _ key: String, _ value: CanonicalJSONValue) {
            var nodes = graph["nodes"]?.arrayValue ?? [], item = nodes[i].objectValue ?? [:]
            item[key] = value
            nodes[i] = .object(item)
            graph["nodes"] = .array(nodes)
        }
        func map(_ graph: inout [String: CanonicalJSONValue], _ key: String, _ value: CanonicalJSONValue) {
            var maps = graph["maps"]?.objectValue ?? [:]
            maps[key] = value
            graph["maps"] = .object(maps)
        }
        XCTAssertTrue(try decode { _ in })
        XCTAssertThrowsError(try decode { $0["colorGroup"] = .string("invalid") })
        XCTAssertFalse(try decode { map(&$0, "future", .bool(true)) }, "Something a newer version added must not be dropped on save.")
        let some = CanonicalJSONValue.string(UUID().uuidString)
        let damage: [(String, (inout [String: CanonicalJSONValue]) -> Void)] = [
            ("Unknown shader node kind", { node(&$0, 1, "kind", .string("lavaTexture")) }),
            ("invalid picture", { node(&$0, 0, "texture", .object([:])) }),
            ("Only an Image node", { graph in node(&graph, 1, "texture", graph["nodes"]!.arrayValue![0].objectValue!["texture"]!) }),
            ("image size", { map(&$0, "resolution", .int64(300)) }),
            ("image size", { map(&$0, "resolution", .int64(.max)) }),
            ("missing image", { map(&$0, "images", .array([some])) }),
            ("listed incorrectly", { map(&$0, "images", .array([some, some])) }),
            ("listed incorrectly", { map(&$0, "images", .array((0..<5).map { _ in .string(UUID().uuidString) })) }),
            ("described incorrectly", { map(&$0, "surface", .object(["objectID": .string("box")])) }),
            ("invalid UV map", { map(&$0, "surface", .object(["objectID": some, "source": .string(""), "uvLayerID": .int64(-1)])) }),
            ("described incorrectly", { $0["maps"] = .array([]) }),
            ("cannot also have", { $0["program"] = .object([:]) }),
            ("at most 512", { graph in graph["nodes"] = .array((0..<513).map { _ in
                .object(["id": .string(UUID().uuidString), "name": .string("N"), "kind": .string("value")]) }) }),
            ("does not exist", { $0["links"] = .array([.object(["id": some, "fromNodeID": some, "fromSocket": .string("Fac"), "toNodeID": some, "toSocket": .string("Fac")])]) })
        ]
        for (reason, change) in damage {
            XCTAssertThrowsError(try decode(change), reason) { error in
                XCTAssertTrue(error.localizedDescription.contains(reason) || "\(error)".contains(reason), "Expected “\(reason)”, got \(error)")
            }
        }
        XCTAssertThrowsError(try decode({ _ in }, images: known.filter { $0.key != picture }))
        var broken = scene
        broken.images[picture] = nil
        XCTAssertThrowsError(try write(broken).manifest)
    }

    /// A linked source of an image that a new bake replaces must not block the edit or the next save.
    func testNewMapsReplaceAnImageThatHasALinkedSource() throws {
        let (start, id, _, map) = try live()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try XCTUnwrap(start.images[map]).encodedBytes.write(to: folder.appendingPathComponent("map.png"))
        var linked = start
        try PackageLinks.relink(&linked, imageID: map, path: "map.png", authorizedRoot: folder.resolvingSymlinksInPath())
        XCTAssertTrue(try write(linked).manifest.requiredFeatures.contains("linked-images.v1"))

        let next = try image(30)
        var material = try XCTUnwrap(linked.materials[id])
        material.shaderGraph?.maps?.images = [next.id]
        material.baseColorTexture = TextureBinding(imageID: next.id)
        let baked = try DocumentReducer.apply(command: .setMaterialNodes(material: material, images: [next], label: "Nodes"), to: linked,
                                              selection: SelectionState()).get().snapshot
        XCTAssertNotNil(baked.images[map], "A linked image stays until somebody makes it local.")
        let saved = try write(baked)
        XCTAssertEqual(try PackageLinks.inventory(in: saved.scene).map(\.imageID), [map])
        XCTAssertEqual(saved.scene.materials[id], material)
    }
}

extension MaterialNodeStorageTests {
    func testSharedColorGroupSurvivesReopenAndRequiresReaderSupport() throws {
        var (doc, id, _, _) = try live()
        let group = NodeGraphID()
        doc.materials[id]?.shaderGraph?.colorGroup = group
        let peer = MaterialResource(name: "Second", shaderGraph: doc.materials[id]?.shaderGraph)
        doc.materials[peer.id] = peer
        var (manifest, reopened) = try write(doc)
        XCTAssertTrue(manifest.requiredFeatures.contains("material-color-groups.v1"))
        XCTAssertTrue(manifest.requiredFeatures.contains("material-nodes.v1"))
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.materials[id]?.shaderGraph?.colorGroup, group)
        XCTAssertEqual(reopened.materials[peer.id]?.shaderGraph?.colorGroup, group)
        XCTAssertEqual(reopened.semanticHash(), doc.semanticHash())
        manifest.requiredFeatures.removeAll { $0 == "material-color-groups.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: doc, limits: .default))
    }
}
