import XCTest
import simd
import PolyCore
import PolyEvaluation
import PolyExchange

final class PlacementExportTests: XCTestCase {
    private typealias JSON = [String: Any]

    private func scene(_ graph: GeometryNodeGraph, moving: Bool = false) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        let terrain = MeshHandle.plane(width: 10, depth: 10, segX: 4, segZ: 4)
        let bark = MaterialResource(name: "Bark", baseColorFactor: SIMD4(0.5, 0.75, 1, 1))
        let data = MeshObjectData(meshID: terrain.meshID, materialSlots: [bark.id], geometryGraph: graph)
        var host = SceneObject(name: "Pines", collectionID: doc.rootCollectionID,
                               transform: Transform(translation: SIMD3(4, 2, 0)), kind: .mesh(data))
        if moving {
            let clip = AnimationClip(name: "Orbit", fps: 24, startFrame: 0, endFrame: 24)
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
            host.constraints = [ObjectConstraint(kind: .orbitAround(targetObjectID: nil, radius: 4,
                speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))]
        }
        doc.objects[host.id] = host
        doc.objectOrder = [host.id]
        doc.collections[host.collectionID]?.objectIDs = [host.id]
        doc.meshes[terrain.meshID] = terrain
        doc.materials[bark.id] = bark
        return doc
    }

    private func decode(_ data: Data) throws -> JSON {
        let length = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 12, as: UInt32.self).littleEndian) }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<(20 + length)]) as? JSON)
    }

    func testDracoSharedPrototypeWithMaterialVariants() throws {
        let doc = scene(.makeForestPreset(count: 8, coverage: 1), moving: true)
        let options = GLBExportOptions(approvedLosses: [.lighting], dracoBits: 16)
        let data = try exportGLB(snapshot: doc, options: options).data
        let glb = try decode(data)
        let meshes = try XCTUnwrap(glb["meshes"] as? [JSON])
        var views = [Int]()
        for mesh in meshes {
            for primitive in try XCTUnwrap(mesh["primitives"] as? [JSON]) {
                let extensions = try XCTUnwrap(primitive["extensions"] as? JSON)
                let compressed = try XCTUnwrap(extensions["KHR_draco_mesh_compression"] as? JSON)
                views.append(try XCTUnwrap(compressed["bufferView"] as? Int))
            }
        }
        XCTAssertLessThan(Set(views).count, views.count)
        let restored = try importGLB(data: data).snapshot
        XCTAssertEqual(restored.objects.count, 9)
        XCTAssertEqual(restored.clips.count, 1)
    }

    func testSharedPrototypeWithColorsAndHostAnimation() throws {
        let doc = scene(.makeForestPreset(count: 8, coverage: 1), moving: true)
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0)
        let placements = try XCTUnwrap(packet.instanceBatches.first).placements
        XCTAssertEqual(placements.count, 8)
        let data = try exportGLB(snapshot: doc, options: .init(approvedLosses: [.lighting])).data
        let glb = try decode(data)
        let nodes = try XCTUnwrap(glb["nodes"] as? [JSON])
        let meshes = try XCTUnwrap(glb["meshes"] as? [JSON])
        let materials = try XCTUnwrap(glb["materials"] as? [JSON])
        let children = try XCTUnwrap(nodes.first?["children"] as? [Int])
        XCTAssertEqual(children.count, placements.count)
        var positionAccessors = Set<Int>()
        for (index, p) in zip(children, placements) {
            let node = nodes[index]
            let extras = try XCTUnwrap(node["extras"] as? JSON)
            XCTAssertEqual(extras["macpolyStableID"] as? String, String(p.stableID))
            let matrix = try XCTUnwrap(node["matrix"] as? [Double])
            XCTAssertEqual(matrix[12], Double(p.localMatrix.columns.3.x), accuracy: 1e-6)
            let mesh = meshes[try XCTUnwrap(node["mesh"] as? Int)]
            let primitive = try XCTUnwrap((mesh["primitives"] as? [JSON])?.first)
            let attributes = try XCTUnwrap(primitive["attributes"] as? JSON)
            positionAccessors.insert(try XCTUnwrap(attributes["POSITION"] as? Int))
            let material = materials[try XCTUnwrap(primitive["material"] as? Int)]
            let pbr = try XCTUnwrap(material["pbrMetallicRoughness"] as? JSON)
            let base = try XCTUnwrap(pbr["baseColorFactor"] as? [Double])
            XCTAssertEqual(base[0], 0.5 * Double(p.color.x), accuracy: 1e-6)
            XCTAssertEqual(base[1], 0.75 * Double(p.color.y), accuracy: 1e-6)
        }
        XCTAssertEqual(positionAccessors.count, 1)
        let animation = try XCTUnwrap((glb["animations"] as? [JSON])?.first)
        let channels = try XCTUnwrap(animation["channels"] as? [JSON])
        XCTAssertFalse(channels.isEmpty)
        XCTAssertTrue(channels.allSatisfy { ($0["target"] as? JSON)?["node"] as? Int == 0 })
        let usd = try USDExporter.exportUSDA(snapshot: doc).usdaString
        XCTAssertEqual(usd.components(separatedBy: "class Xform").count - 1, 1)
        XCTAssertEqual(usd.components(separatedBy: "instanceable = true").count - 1, 8)
        XCTAssertEqual(usd.components(separatedBy: "prepend references = </MacPolyPrototype_0>").count - 1, 8)
        XCTAssertEqual(usd.components(separatedBy: "color3f[] primvars:displayColor").count - 1, 8)
        XCTAssertTrue(usd.contains("xformOp:translate.timeSamples"))
        for p in placements {
            XCTAssertTrue(usd.contains("macpoly:stableID = \"\(p.stableID)\""))
        }
    }

    func testUnjoinedPlacementsHaveNoExtraMeshAtOrigin() throws {
        var graph = GeometryNodeGraph.makeForestPreset(count: 3, coverage: 1)
        let emitter = try XCTUnwrap(graph.nodes.first { $0.kind == .instanceOnPoints })
        let output = try XCTUnwrap(graph.nodes.first { $0.kind == .groupOutput })
        let index = try XCTUnwrap(graph.links.firstIndex { $0.toNodeID == output.id })
        graph.links[index].fromNodeID = emitter.id
        let doc = scene(graph)
        let glb = try decode(exportGLB(snapshot: doc, options: .init(approvedLosses: [.lighting])).data)
        let nodes = try XCTUnwrap(glb["nodes"] as? [JSON])
        XCTAssertEqual(nodes.count, 4)
        XCTAssertNil(nodes.first?["mesh"])
        let usd = try USDExporter.exportUSDA(snapshot: doc).usdaString
        XCTAssertEqual(usd.components(separatedBy: "def Mesh").count - 1, 1)
    }

    func testStaticFlatteningNeedsApprovalAndPrintingNeedsRealization() throws {
        let doc = scene(.makeForestPreset(count: 4, coverage: 1))
        let report = preflightOBJExport(snapshot: doc)
        XCTAssertTrue(report.requiredLossCodes.isSuperset(of: [.materials, .hierarchy]))
        XCTAssertThrowsError(try exportOBJ(snapshot: doc))
        let data = try exportOBJ(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        XCTAssertEqual(lines.filter { $0.hasPrefix("g ") }.count, 5)
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0)
        let host = try XCTUnwrap(packet.instances.first)
        let batch = try XCTUnwrap(packet.instanceBatches.first)
        let terrain = try XCTUnwrap(packet.meshes[host.contentKey])
        let tree = try XCTUnwrap(packet.meshes[batch.prototype.contentKey])
        XCTAssertEqual(lines.filter { $0.hasPrefix("f ") }.count, terrain.meshHandle.faceCount + 4 * tree.meshHandle.faceCount)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".stl")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try STLExchange.exportSTL(snapshot: doc, to: url))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(STLExchange.analyze3DPrintReadiness(snapshot: doc).isPrintReady)
    }

    func testSimulationRequiresPoseAndColoredRealizationNeedsAssignment() throws {
        var graph = GeometryNodeGraph.makeForestPreset(count: 8, coverage: 1)
        let index = try XCTUnwrap(graph.nodes.firstIndex { $0.kind == .distributePointsOnFaces })
        graph.nodes[index].fields = .growingForest(coverage: 1)
        let doc = scene(graph)
        XCTAssertTrue(preflightGLBExport(snapshot: doc).isBlocked)
        XCTAssertTrue(USDExporter.preflightUSDExport(snapshot: doc).isBlocked)
        XCTAssertTrue(preflightOBJExport(snapshot: doc).isBlocked)
        XCTAssertNoThrow(try exportGLB(snapshot: doc, options: .init(currentPoseFrame: 1, approvedLosses: [.lighting])))
        XCTAssertNoThrow(try USDExporter.exportUSDA(snapshot: doc, options: .init(currentPoseFrame: 1)))
        graph.nodes[index].fields = .scatter(coverage: 1)
        try graph.insertRealization(count: 1)
        let baked = scene(graph)
        for report in [preflightGLBExport(snapshot: baked), USDExporter.preflightUSDExport(snapshot: baked),
                       preflightOBJExport(snapshot: baked)] {
            XCTAssertTrue(report.errors.contains { $0.message.contains("per-face colors") })
        }
    }

    func testOversizedFlatteningAndMaterialExpansionFailInPreflight() throws {
        var graph = GeometryNodeGraph.makeForestPreset(count: 16_000, coverage: 1)
        let index = try XCTUnwrap(graph.nodes.firstIndex { $0.kind == .instanceOnPoints })
        graph.nodes[index].fields = .scatter(coverage: 1)
        let doc = scene(graph)
        let evaluator = SceneEvaluator()
        let glb = preflightGLBExport(snapshot: doc, options: .init(evaluator: evaluator))
        let usd = USDExporter.preflightUSDExport(snapshot: doc, options: .init(evaluator: evaluator))
        let obj = preflightOBJExport(snapshot: doc, options: .init(evaluator: evaluator))
        XCTAssertTrue(glb.errors.contains { $0.message.contains("4,096") })
        XCTAssertTrue(usd.errors.contains { $0.message.contains("4,096") })
        XCTAssertTrue(obj.errors.contains { $0.message.contains("500,000") })
    }
}
