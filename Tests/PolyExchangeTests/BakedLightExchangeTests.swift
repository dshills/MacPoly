import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class BakedLightExchangeTests: XCTestCase {
    /// A lit cube with three UV maps: one for colors, another one of the person, and the light, made last.
    private func scene() throws -> (doc: DocumentSnapshot, object: ObjectID, image: PolyCore.ImageResource, light: [SIMD2<Float>]) {
        var doc = DocumentSnapshot.makeEmpty(name: "Lit")
        var mesh = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        let count = mesh.cornerCount, light = (0..<count).map { SIMD2(Float($0) / Float(count), 0.25) }
        mesh = try mesh.addingUVLayer(name: "Extra", coordinates: [SIMD2<Float>](repeating: [0.5, 0.5], count: count))
        mesh = try mesh.addingUVLayer(name: "Light", coordinates: light)
        let layer = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Light" }).id
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([255, 128, 0, 255]), width: 1, height: 1, isSRGB: true, preserveAlpha: false).get()
        let image = PolyCore.ImageResource(name: "Light.png", format: .png, width: 1, height: 1, encodedBytes: png)
        var wall = MaterialResource(name: "Wall", baseColorFactor: [0.5, 0.5, 0.5, 1])
        wall.bakedLight = BakedLight(texture: TextureBinding(imageID: image.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: layer), strength: 2.5)
        let object = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [wall.id])))
        doc.images[image.id] = image
        doc.materials[wall.id] = wall
        doc.meshes[mesh.meshID] = mesh
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return (doc, object.id, image, light)
    }

    private let all = Set(ExchangeLossCode.allCases)

    func testGLBCarriesLightInTheSecondMapAndReadsItBack() throws {
        let made = try scene()
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: made.doc).losses.contains { $0.affectedEntities.contains { $0.contains("Baked light") } })
        let data = try GLBExporter.exportGLB(snapshot: made.doc, options: .init(approvedLosses: all)).data
        let length = Int(data[12]) | Int(data[13]) << 8 | Int(data[14]) << 16
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data.subdata(in: 20..<20 + length)) as? [String: Any])
        XCTAssertEqual(json["extensionsUsed"] as? [String], ["MOZ_lightmap"])
        XCTAssertNil(json["extensionsRequired"])
        let material = try XCTUnwrap((json["materials"] as? [[String: Any]])?.first { $0["name"] as? String == "Wall" })
        let light = try XCTUnwrap((material["extensions"] as? [String: Any])?["MOZ_lightmap"] as? [String: Any])
        XCTAssertEqual(light["texCoord"] as? Int, 1)
        XCTAssertEqual(try XCTUnwrap(light["intensity"] as? Double), 2.5, accuracy: 1e-9)

        let back = try GLBImporter.importGLB(data: data).snapshot
        let read = try XCTUnwrap(back.materials.values.first { $0.bakedLight != nil }?.bakedLight)
        XCTAssertEqual(read.strength, 2.5, accuracy: 1e-9)
        XCTAssertEqual(back.images[read.texture.imageID]?.sha256, made.image.sha256)
        let mesh = try XCTUnwrap(back.meshes.values.first), values = try XCTUnwrap(mesh.uvCoordinates(layerID: try XCTUnwrap(read.texture.uvLayerID)))
        XCTAssertEqual(Set(values.map { Int(($0.x * 1000).rounded()) }), Set(made.light.map { Int(($0.x * 1000).rounded()) }))
        XCTAssertTrue(values.allSatisfy { abs($0.y - 0.25) < 1e-6 })
    }

    func testFBXWritesTheSecondMapAndPutsTheImageBesideTheFile() throws {
        let made = try scene(), export = FBXExporter(made.doc, options: .init())
        XCTAssertFalse(export.report.isBlocked, "\(export.report.errors)")
        XCTAssertEqual(try XCTUnwrap(export.scene.geometries.first).maps.dropFirst().map(\.name), ["Light", "Extra"])
        XCTAssertTrue(export.report.informationalNotes.contains { $0.contains("Light.png") && $0.contains("2.5") }, "\(export.report.informationalNotes)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try ExchangeRegistry.write(.fbx, snapshot: made.doc, to: folder.appendingPathComponent("Crate.fbx"), approved: all)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        let image = try XCTUnwrap(files.first { $0.lastPathComponent == "Light.png" }, "\(files)")
        XCTAssertEqual(try Data(contentsOf: image), made.image.encodedBytes)
    }

    func testOtherFormatsSayThatLightStays() throws {
        let made = try scene()
        for format in [ExchangeFormat.obj, .usdc] {
            XCTAssertTrue(ExchangeRegistry.preflight(format, snapshot: made.doc).losses.contains { $0.affectedEntities.contains { $0.contains("Baked light") } }, "\(format)")
        }
        XCTAssertTrue(BlendSave.preflight(snapshot: made.doc).losses.contains { $0.contains("Baked light") })
    }

    /// Reduced levels have no such map, so they show the ordinary material instead of stopping the export.
    func testReducedLevelsGoWithoutLight() throws {
        var made = try scene()
        made.doc.objects[made.object]?.gameAsset = GameAssetSpec(levels: [.init(source: .reduced(ratio: 0.5, preserveBoundaries: false), screenCoverage: 0.3)])
        let result = GameAssetRealization(made.doc, owners: [made.object])
        XCTAssertTrue(result.errors.isEmpty, "\(result.errors)")
        XCTAssertTrue(result.warnings.contains { $0.message.contains("no baked light") }, "\(result.warnings)")
        let level = try XCTUnwrap(result.assets[made.object]?.levels.first?.objectID)
        let slot = try XCTUnwrap(result.snapshot.objects[level]?.kind.meshData?.materialSlots.first ?? nil)
        XCTAssertNil(result.snapshot.materials[slot]?.bakedLight)
        XCTAssertEqual(result.snapshot.materials[slot]?.baseColorFactor, [0.5, 0.5, 0.5, 1])
        XCTAssertNotNil(result.snapshot.objects[made.object]?.kind.meshData?.materialSlots.first?.flatMap { result.snapshot.materials[$0] }?.bakedLight)
    }

    /// Lamps in the engine leave an unlit material alone. The same material on an object without baked light stays as it was.
    func testObjectsWithLightInPointsCanBeUnlit() throws {
        var made = try scene()
        let data = try XCTUnwrap(made.doc.objects[made.object]?.kind.meshData), wall = try XCTUnwrap(data.materialSlots[0])
        made.doc.materials[wall]?.bakedLight = nil
        made.doc.materials[wall]?.metallicFactor = 1
        made.doc.materials[wall]?.clearcoatFactor = 1
        var lamp = MaterialResource(name: "Lamp", baseColorFactor: [1, 1, 1, 1])
        lamp.emissiveFactor = [1, 1, 1]
        made.doc.materials[lamp.id] = lamp
        let cube = MeshHandle.cube(), lit = try cube.settingPointLight([SIMD3<Float>](repeating: [0.5, 0.5, 0.5], count: cube.cornerCount))
        made.doc.meshes[lit.meshID] = lit
        func add(_ name: String, _ mesh: MeshHandle, _ slots: [MaterialID?]) {
            let object = SceneObject(name: name, collectionID: made.doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: slots)))
            made.doc.objects[object.id] = object
            made.doc.objectOrder.append(object.id)
            made.doc.collections[made.doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        add("Lit", lit, [wall])
        add("Bare", lit, [])
        add("Bulb", lit, [lamp.id])

        func materials(_ unlit: Bool) throws -> (byObject: [String: [String: Any]], used: [String], notes: [String]) {
            var options = GLBExportOptions(approvedLosses: all)
            options.unlit = unlit
            let (data, report) = try GLBExporter.exportGLB(snapshot: made.doc, options: options)
            let length = Int(data[12]) | Int(data[13]) << 8 | Int(data[14]) << 16
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data.subdata(in: 20..<20 + length)) as? [String: Any])
            let list = json["materials"] as? [[String: Any]] ?? [], meshes = json["meshes"] as? [[String: Any]] ?? []
            var found = [String: [String: Any]]()
            for node in json["nodes"] as? [[String: Any]] ?? [] {
                guard let index = node["mesh"] as? Int, let name = node["name"] as? String else { continue }
                found[name] = ((meshes[index]["primitives"] as? [[String: Any]])?.first?["material"] as? Int).map { list[$0] } ?? [:]
            }
            XCTAssertNil(json["extensionsRequired"])
            return (found, json["extensionsUsed"] as? [String] ?? [], report.informationalNotes)
        }
        func isUnlit(_ material: [String: Any]?) -> Bool { (material?["extensions"] as? [String: Any])?["KHR_materials_unlit"] != nil }

        let plain = try materials(false)
        XCTAssertFalse(plain.byObject.values.contains(where: isUnlit))
        XCTAssertFalse(plain.used.contains("KHR_materials_unlit"))
        let unlit = try materials(true)
        XCTAssertEqual(Set(unlit.byObject.filter { isUnlit($0.value) }.keys), ["Lit", "Bare"])
        XCTAssertTrue(unlit.used.contains("KHR_materials_unlit"))
        let paint = try XCTUnwrap(unlit.byObject["Lit"]), surface = try XCTUnwrap(paint["pbrMetallicRoughness"] as? [String: Any])
        XCTAssertEqual((paint["extensions"] as? [String: Any])?.count, 1)
        XCTAssertEqual(surface["metallicFactor"] as? Double, 0)
        XCTAssertEqual(try XCTUnwrap(surface["baseColorFactor"] as? [Double])[0], 0.5, accuracy: 1e-6)
        XCTAssertEqual((unlit.byObject["Crate"]?["pbrMetallicRoughness"] as? [String: Any])?["metallicFactor"] as? Double, 1)
        XCTAssertTrue(unlit.notes.contains { $0.contains("KHR_materials_unlit") && $0.contains("Lamp") }, "\(unlit.notes)")

        XCTAssertTrue(ExchangeRegistry.preflight(.fbx, snapshot: made.doc, unlit: true).isBlocked)
        XCTAssertFalse(ExchangeRegistry.preflight(.gltf, snapshot: made.doc, unlit: true).isBlocked)
    }

    /// Light in points is part of the first vertex colors. Everything shares one scale, so that files fit together.
    func testLightInPointsGoesIntoTheVertexColors() throws {
        var made = try scene()
        let meshID = try XCTUnwrap(made.doc.objects[made.object]?.kind.meshData?.meshID), mesh = try XCTUnwrap(made.doc.meshes[meshID]), count = mesh.cornerCount
        for id in made.doc.materials.keys { made.doc.materials[id]?.bakedLight = nil }
        made.doc.meshes[meshID] = try mesh.settingPointLight([SIMD3<Float>](repeating: [2, 1, 0.5], count: count))
            .addingColorLayer(name: "Paint", colors: [SIMD4<Float>](repeating: [0.5, 0.5, 0.5, 1], count: count))
        let result = try GLBExporter.exportGLB(snapshot: made.doc, options: .init(approvedLosses: all))
        XCTAssertTrue(result.report.informationalNotes.contains { $0.contains("unlit") && $0.contains("Multiply by 2.00") }, "\(result.report.informationalNotes)")
        let back = try GLBImporter.importGLB(data: result.data).snapshot, colors = try XCTUnwrap(back.meshes.values.first?.cornerColors())
        for color in colors { for (value, right) in zip([color.x, color.y, color.z], [0.5, 0.25, 0.125] as [Float]) { XCTAssertEqual(value, right, accuracy: 1e-4) } }
        XCTAssertEqual(back.meshes.values.first?.colorLayers.count, 1)

        let export = FBXExporter(made.doc, options: .init())
        XCTAssertFalse(export.report.isBlocked, "\(export.report.errors)")
        XCTAssertEqual(export.scene.geometries.first?.colors.map(\.name), ["Paint"])
        XCTAssertEqual(try XCTUnwrap(export.scene.geometries.first?.colors.first?.values.first).x, 0.5, accuracy: 1e-6)
        XCTAssertTrue(export.report.informationalNotes.contains { $0.contains("unlit") })
        XCTAssertTrue(ExchangeRegistry.preflight(.obj, snapshot: made.doc).losses.contains { $0.affectedEntities.contains { $0.contains("Baked light") } })
        XCTAssertTrue(BlendSave.preflight(snapshot: made.doc).losses.contains { $0.contains("light in points") })
    }
}
