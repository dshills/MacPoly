import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

/// Files receive the images made from material nodes, never the nodes or the pictures inside them.
final class MaterialNodeExportTests: XCTestCase {
    private let every = Set(ExchangeLossCode.allCases)

    private func image(_ name: String, _ texel: [UInt8]) throws -> PolyCore.ImageResource {
        ImageResource(name: name, format: .png, width: 2, height: 2,
                      encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data((0..<4).flatMap { _ in texel }), width: 2, height: 2).get())
    }

    /// All images use the second UV map, which is not the one that renders.
    private func scene() throws -> (doc: DocumentSnapshot, id: MaterialID, images: [String: PolyCore.ImageResource]) {
        var doc = DocumentSnapshot.makeEmpty(name: "Nodes")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let images = Dictionary(uniqueKeysWithValues: try [("color", [200, 100, 50, 128]), ("metal", [0, 51, 204, 255]), ("bumps", [140, 100, 250, 255]),
                                                           ("glow", [9, 80, 160, 255]), ("source", [1, 2, 3, 255])].map { ($0.0, try image($0.0, $0.1)) })
        for item in images.values { doc.images[item.id] = item }
        let base = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1), first = try XCTUnwrap(base.uvCoordinates())
        let mesh = try base.addingUVLayer(name: "Second", coordinates: first.map { SIMD2($0.y * 0.5, $0.x * 0.25) }).settingRenderUVLayer(0)
        doc.meshes[mesh.meshID] = mesh
        func bound(_ name: String) -> TextureBinding { TextureBinding(imageID: images[name]!.id, wrapS: .clampToEdge, wrapT: .mirroredRepeat, uvLayerID: 1) }
        var photo = ShaderNodeKind.imageTexture.fresh()
        photo.texture = TextureBinding(imageID: images["source"]!.id)
        var material = MaterialResource(name: "Live", baseColorFactor: [1, 1, 1, 1], metallicFactor: 1, roughnessFactor: 1, emissiveFactor: [2, 1, 0.5],
                                        alphaMode: .blend, baseColorTexture: bound("color"), metallicRoughnessTexture: bound("metal"),
                                        normalTexture: bound("bumps"), emissiveTexture: bound("glow"))
        material.shaderGraph = ShaderNodeGraph(nodes: [photo, ShaderNodeKind.principledOutput.fresh()],
            maps: ShaderNodeMaps(images: ["color", "metal", "bumps", "glow"].map { images[$0]!.id }))
        doc.materials[material.id] = material
        let object = SceneObject(name: "Card", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return (doc, material.id, images)
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func expect(_ copy: DocumentSnapshot, _ images: [String: PolyCore.ImageResource], _ slots: [(String, KeyPath<MaterialResource, TextureBinding?>)],
                        line: UInt = #line) throws -> MaterialResource {
        let material = try XCTUnwrap(copy.materials.values.first { $0.name == "Live" } ?? copy.materials.values.first { $0.baseColorTexture != nil }, line: line)
        for (name, path) in slots {
            let binding = try XCTUnwrap(material[keyPath: path], name, line: line)
            XCTAssertEqual(copy.images[binding.imageID]?.sha256, images[name]?.sha256, name, line: line)
        }
        XCTAssertFalse(copy.images.values.contains { $0.sha256 == images["source"]?.sha256 }, "The picture inside a node stays behind.", line: line)
        XCTAssertNil(material.shaderGraph, line: line)
        return material
    }

    private let all: [(String, KeyPath<MaterialResource, TextureBinding?>)] = [
        ("color", \.baseColorTexture), ("metal", \.metallicRoughnessTexture), ("bumps", \.normalTexture), ("glow", \.emissiveTexture)]

    private func mentionsNodes(_ report: ExchangeConversionReport, line: UInt = #line) {
        XCTAssertTrue(report.informationalNotes.contains { $0.hasPrefix("Material nodes stay in MacPoly.") && $0.contains("Live") },
                      "\(report.informationalNotes)", line: line)
    }

    func testGLBCarriesEveryImageOnItsMap() throws {
        let (doc, _, images) = try scene()
        let result = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: every))
        mentionsNodes(result.report)
        let copy = try GLBImporter.importGLB(data: result.data).snapshot, material = try expect(copy, images, all)
        XCTAssertEqual(material.alphaMode, .blend)
        let mesh = try XCTUnwrap(copy.meshes.values.first), layer = try XCTUnwrap(material.baseColorTexture?.uvLayerID)
        let found = try XCTUnwrap(mesh.uvCoordinates(layerID: layer)), wanted = try XCTUnwrap(doc.meshes.values.first?.uvCoordinates(layerID: 1))
        XCTAssertEqual(Set(found.map { [$0.x, $0.y] }), Set(wanted.map { [$0.x, $0.y] }))
    }

    func testUSDCarriesBumpsAndGlow() throws {
        let (doc, _, images) = try scene(), url = try folder().appendingPathComponent("Live.usdz")
        let options = USDExportOptions(approvedLosses: every)
        mentionsNodes(USDExporter.preflightUSDExport(snapshot: doc, options: options))
        _ = try USDLayerExchange.write(doc, to: url, options: options)
        let copy = try USDLayerExchange.read(from: url).snapshot, material = try expect(copy, images, all)
        XCTAssertEqual(material.emissiveFactor, [2, 1, 0.5])
        XCTAssertEqual(material.normalTexture?.wrapS, .clampToEdge)
        XCTAssertEqual(material.emissiveTexture?.wrapT, .mirroredRepeat)
        XCTAssertEqual(material.alphaMode, .blend)
    }

    /// Metal and roughness lie beside the file. A file that travels alone still has their average.
    func testFBXCarriesEveryImageAndTheAverageOfMetalAndRoughness() throws {
        let (doc, _, images) = try scene(), root = try folder(), url = root.appendingPathComponent("Live.fbx")
        mentionsNodes(try ExchangeRegistry.write(.fbx, snapshot: doc, to: url, approved: every))
        let copy = try ExchangeRegistry.read(.fbx, from: url, authorizedRoot: root).snapshot
        let material = try expect(copy, images, all.filter { $0.0 != "metal" })
        let surface = try XCTUnwrap(material.metallicRoughnessTexture.flatMap { copy.images[$0.imageID] })
        func pixel(_ image: PolyCore.ImageResource) throws -> [UInt8] { Array(try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false)).bytes[1...2]) }
        XCTAssertEqual(try pixel(surface), try pixel(try XCTUnwrap(images["metal"])))
        XCTAssertEqual([material.metallicFactor, material.roughnessFactor], [1, 1])
        XCTAssertEqual(material.metallicRoughnessTexture?.uvLayerID, material.baseColorTexture?.uvLayerID)

        let alone = try FBXImporter.importFBX(data: Data(contentsOf: url), name: "Live").snapshot, plain = try expect(alone, images, all.filter { $0.0 != "metal" })
        XCTAssertNil(plain.metallicRoughnessTexture)
        XCTAssertEqual(plain.metallicFactor, 0.8, accuracy: 0.01)
        XCTAssertEqual(plain.roughnessFactor, 0.2, accuracy: 0.01)
    }

    func testOBJWritesTheColorImageOfAnotherMap() throws {
        let (doc, _, images) = try scene(), root = try folder(), url = root.appendingPathComponent("Live.obj")
        mentionsNodes(try OBJExchange.exportWithMaterials(snapshot: doc, to: url, options: .init(approvedLosses: every)))
        let copy = try OBJMaterials.read(from: url, authorizedRoot: root).snapshot
        let material = try expect(copy, images, [all[0]])
        XCTAssertEqual(material.metallicFactor, 0.8, accuracy: 0.01)
        XCTAssertEqual(material.roughnessFactor, 0.2, accuracy: 0.01)
        let found = try XCTUnwrap(copy.meshes.values.first?.uvCoordinates()), wanted = try XCTUnwrap(doc.meshes.values.first?.uvCoordinates(layerID: 1))
        XCTAssertEqual(Set(found.map { [$0.x, $0.y] }), Set(wanted.map { [$0.x, $0.y] }))
    }

    func testBlendCarriesEveryImageAndSaysSo() throws {
        let (doc, _, images) = try scene(), url = try folder().appendingPathComponent("Live.blend")
        let report = try BlendSave.write(snapshot: doc, to: url, acceptLosses: true)
        XCTAssertTrue(report.losses.contains { $0.contains("its nodes stay in MacPoly. The images made from them transfer.") }, "\(report.losses)")
        _ = try expect(BlendProject(from: url).convert(acceptLosses: true), images, all)
    }

    /// Real bakes, from nodes to a file and back.
    func testBakedReadyMaterialsReachGLBAndUSD() throws {
        var (doc, id, _) = try scene()
        for ready in [MaterialNodeStarter.lava, .rust] {
            let baked = try MaterialNodeBaker.bake(ready.graph(), for: id, in: doc, resolution: 256)
            doc = try DocumentReducer.apply(command: baked.command(), to: doc, selection: SelectionState()).get().snapshot
            let live = try XCTUnwrap(doc.materials[id]), url = try folder().appendingPathComponent("Ready.usdz")
            let glb = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: every)).data).snapshot
            _ = try USDLayerExchange.write(doc, to: url, options: USDExportOptions(approvedLosses: every))
            for copy in [glb, try USDLayerExchange.read(from: url).snapshot] {
                let material = try XCTUnwrap(copy.materials.values.first { $0.name == "Live" })
                for (name, path) in all {
                    XCTAssertEqual(material[keyPath: path].flatMap { copy.images[$0.imageID]?.sha256 }, live[keyPath: path].flatMap { doc.images[$0.imageID]?.sha256 }, "\(ready) \(name)")
                }
            }
            XCTAssertNotNil(ready == .lava ? live.emissiveTexture : live.metallicRoughnessTexture)
        }
    }

    /// The picture inside a node never blocks an export, and nodes that are not live are described as such.
    func testMissingSourcePictureAndStillNodes() throws {
        var (doc, id, images) = try scene()
        doc.images[images["source"]!.id] = nil
        XCTAssertNoThrow(try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: every)))
        doc.images[images["source"]!.id] = images["source"]
        doc.materials[id]?.shaderGraph?.maps = nil
        let report = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: every)).report
        XCTAssertTrue(report.informationalNotes.contains { $0.contains("Only the images and values already on the material transfer") })
    }
}
