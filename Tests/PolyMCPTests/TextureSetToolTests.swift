import PolyCore
import PolyEvaluation
import PolyExchange
@testable import PolyMCP
import XCTest

final class TextureSetToolTests: XCTestCase {
    private func scene() throws -> (DocumentSnapshot, [ObjectID]) {
        var scene = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for (i, name) in ["Crate_low", "Crate_high", "Barrel_low", "Barrel_high"].enumerated() {
            let mesh = try MeshHandle.cube().uvSmartUnwrap().get().mesh
            let paint = MaterialResource(name: "\(name) paint", baseColorFactor: [Double(i) / 4, 0.5, 1, 1], metallicFactor: Double(i % 2))
            var object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id])))
            object.transform.translation = [Double(i / 2) * 5, 0, 0]
            scene.meshes[mesh.meshID] = mesh
            scene.materials[paint.id] = paint
            scene.objects[object.id] = object
            ids.append(object.id)
        }
        scene.objectOrder = ids
        scene.collections[scene.rootCollectionID]?.objectIDs = ids
        return (scene, ids)
    }

    private func report(_ result: MCPToolCallResult) -> [String: JSONValue]? {
        result.content.lazy.compactMap { item -> [String: JSONValue]? in
            guard let text = item.jsonValue.objectValue?["text"]?.stringValue else { return nil }
            return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))?.objectValue
        }.first
    }

    private func names(_ list: [String]) -> JSONValue { .array(list.map { .string($0) }) }
    private func material(_ scene: DocumentSnapshot, _ id: ObjectID) -> MaterialResource? {
        scene.objects[id]?.kind.meshData?.materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0] }
    }

    func testTextureSetIsOneUndoStep() async throws {
        let (scene, ids) = try scene(), host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let made = await registry.callTool(name: "texture_set", arguments: ["objects": names(["Crate_low", "Barrel_low"]), "name": .string("Props"), "size": .int(256), "padding": .int(4),
                                                                            "detail": .string("asBefore")])
        XCTAssertFalse(made.isError, "\(made)")
        XCTAssertEqual(report(made)?["materialsBefore"]?.intValue, 2)
        XCTAssertEqual(report(made)?["sets"]?.arrayValue?.count, 1)
        let after = await host.readSnapshot()
        XCTAssertEqual(material(after, ids[0])?.name, "Props")
        XCTAssertEqual(material(after, ids[0]), material(after, ids[2]))
        _ = await registry.callTool(name: "scene_undo", arguments: [:])
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), scene.semanticHash())
        for bad in [["objects": names(["Nobody"])], ["objects": names(["Crate_low"]), "size": .int(7)], ["objects": names(["Crate_low"]), "detail": .string("best")]] as [[String: JSONValue]] {
            let refused = await registry.callTool(name: "texture_set", arguments: bad)
            XCTAssertTrue(refused.isError, "\(bad)")
        }
    }

    /// Both unwrap tools leave no face on another, a bake names an object whose faces do, and `pack` takes them apart.
    func testBarrelsUnwrapWithoutOverlapsAndABakeNamesThem() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        for name in ["Barrel_low", "Barrel_high"] {
            let mesh = MeshHandle.cylinder(radius: 0.3, height: 0.9, segments: 12)
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        let registry = MCPToolRegistry(host: InMemoryMCPDocumentHost(initialSnapshot: scene), renderEngine: MCPRenderEngine())
        func bake(pack: Bool) async -> [String: JSONValue]? {
            report(await registry.callTool(name: "detail_bake", arguments: ["matchNames": names(["Barrel_low"]), "size": .int(256), "padding": .int(4), "maps": names(["color"]), "pack": .bool(pack)]))
        }
        for tool in ["uv_smart_unwrap", "uv_unwrap_and_pack"] {
            let made = await registry.callTool(name: tool, arguments: ["object": .string("Barrel_low")])
            XCTAssertEqual(report(made)?["overlappingFaceCount"]?.intValue, 0, "\(tool): \(made)")
            XCTAssertEqual(report(made)?["islandCount"]?.intValue, 3, tool)
        }
        let clean = await bake(pack: false)
        XCTAssertEqual(clean?["overlappingObjects"]?.arrayValue, [])
        // Seen from the front, the back of the barrel lies behind the front.
        _ = await registry.callTool(name: "uv_project", arguments: ["object": .string("Barrel_low"), "method": .string("planar"), "axis": .string("z"), "scale": .double(0.5)])
        let folded = await bake(pack: false)
        XCTAssertEqual(folded?["overlappingObjects"]?.arrayValue, [.string("Barrel_low")], "\(String(describing: folded))")
        XCTAssertEqual(folded?["notes"]?.arrayValue?.contains { $0.stringValue?.contains("pack") == true }, true)
        let apart = await bake(pack: true)
        XCTAssertEqual(apart?["overlappingObjects"]?.arrayValue, [], "\(String(describing: apart))")
    }

    func testLightBakeAndItsRemoval() async throws {
        let (scene, ids) = try scene(), host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let made = await registry.callTool(name: "light_bake", arguments: ["objects": names(["Crate_low", "Barrel_low"]), "size": .int(64), "samples": .int(4), "bounces": .int(1), "padding": .int(2)])
        XCTAssertFalse(made.isError, "\(made)")
        XCTAssertEqual(report(made)?["width"]?.intValue, 64)
        XCTAssertEqual(report(made)?["objects"]?.arrayValue?.count, 2)
        let after = await host.readSnapshot(), light = try XCTUnwrap(material(after, ids[0])?.bakedLight)
        XCTAssertEqual(light.texture.imageID, material(after, ids[2])?.bakedLight?.texture.imageID)
        XCTAssertNil(material(after, ids[1])?.bakedLight)
        _ = await registry.callTool(name: "scene_undo", arguments: [:])
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), scene.semanticHash())

        _ = await registry.callTool(name: "light_bake", arguments: ["objects": names(["Crate_low"]), "size": .int(64), "samples": .int(1), "padding": .int(2)])
        let removed = await registry.callTool(name: "light_bake", arguments: ["objects": names(["Crate_low"]), "remove": .bool(true)])
        XCTAssertFalse(removed.isError, "\(removed)")
        let plain = await host.readSnapshot()
        XCTAssertNil(material(plain, ids[0])?.bakedLight)
        for bad in [["objects": names(["Nobody"])], ["objects": names(["Crate_low"]), "size": .int(7)], ["objects": names(["Crate_low"]), "remove": .bool(true)]] as [[String: JSONValue]] {
            let refused = await registry.callTool(name: "light_bake", arguments: bad)
            XCTAssertTrue(refused.isError, "\(bad)")
        }

        // Scripts and build steps offer the same.
        let steps: JSONValue = .array([.object(["op": .string("textures.bakeLight"), "ids": .array([.string(ids[0].uuidString)]),
                                                "settings": .object(["size": .int(64), "samples": .int(1), "padding": .int(2)])])])
        let built = await registry.callTool(name: "build_steps", arguments: ["label": .string("Light"), "steps": steps])
        XCTAssertFalse(built.isError, "\(built)")
        let lit = await host.readSnapshot()
        XCTAssertNotNil(material(lit, ids[0])?.bakedLight)
    }

    func testLightGoesIntoPoints() async throws {
        let (scene, ids) = try scene(), host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ arguments: [String: JSONValue]) async -> MCPToolCallResult { await registry.callTool(name: "light_bake", arguments: arguments) }
        func isLit() async -> Bool {
            let doc = await host.readSnapshot()
            return doc.objects[ids[0]]?.kind.meshData.flatMap { doc.meshes[$0.meshID] }?.hasPointLight == true
        }
        let made = await call(["objects": names(["Crate_low"]), "into": .string("points"), "samples": .int(4), "bounces": .int(1)])
        XCTAssertFalse(made.isError, "\(made)")
        XCTAssertGreaterThan(report(made)?["points"]?.intValue ?? 0, 7)
        var lit = await isLit()
        XCTAssertTrue(lit)
        let again = await call(["objects": names(["Crate_low"]), "again": .bool(true)])
        XCTAssertFalse(again.isError, "\(again)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for unlit in [false, true] {
            let sent = await registry.callTool(name: "game_asset_export", arguments: [
                "objects": names(["Crate_low"]), "engine": .string("godot"), "outputPath": .string(folder.appendingPathComponent("\(unlit).glb").path), "unlit": .bool(unlit),
                "allowLoss": .array(ExchangeLossCode.allCases.map { .string($0.rawValue) })])
            XCTAssertFalse(sent.isError, "\(sent)")
            let notes = report(sent)?["notes"]?.arrayValue?.compactMap(\.stringValue) ?? []
            XCTAssertTrue(notes.contains { $0.contains("vertex colors") && $0.contains("KHR_materials_unlit") == unlit }, "\(notes)")
        }
        for bad in [["into": .string("air")], ["into": .string("points"), "size": .int(64)]] as [[String: JSONValue]] {
            let refused = await call(bad.merging(["objects": names(["Crate_low"])]) { a, _ in a })
            XCTAssertTrue(refused.isError, "\(bad)")
        }
        let removed = await call(["objects": names(["Crate_low"]), "remove": .bool(true)])
        XCTAssertFalse(removed.isError, "\(removed)")
        lit = await isLit()
        XCTAssertFalse(lit)
        let steps: JSONValue = .array([.object(["op": .string("textures.bakePointLight"), "ids": .array([.string(ids[0].uuidString)]),
                                                "settings": .object(["samples": .int(1), "bounces": .int(0)])])])
        let built = await registry.callTool(name: "build_steps", arguments: ["label": .string("Light"), "steps": steps])
        XCTAssertFalse(built.isError, "\(built)")
        lit = await isLit()
        XCTAssertTrue(lit)
    }

    func testDetailBakePairsByName() async throws {
        let (scene, ids) = try scene(), host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let made = await registry.callTool(name: "detail_bake", arguments: ["matchNames": .array([]), "size": .int(256), "padding": .int(4), "maps": names(["color", "metal", "curvature"])])
        XCTAssertFalse(made.isError, "\(made)")
        XCTAssertEqual(report(made)?["objects"]?.arrayValue?.count, 2)
        let after = await host.readSnapshot(), one = try XCTUnwrap(material(after, ids[0]))
        XCTAssertEqual(one, material(after, ids[2]))
        XCTAssertEqual(after.objects[ids[1]], scene.objects[ids[1]])
        let curvature = report(made)?["images"]?.objectValue?["curvature"]?.stringValue.flatMap(ImageID.init(uuidString:))
        XCTAssertNotNil(curvature.flatMap { after.images[$0] })
        XCTAssertFalse(one.allTextureBindings.contains { $0.imageID == curvature })
        for bad in [[:], ["pairs": .array([.object(["low": .string("Crate_low")])])], ["matchNames": names(["Crate_low"]), "maps": names(["smell"])]] as [[String: JSONValue]] {
            let refused = await registry.callTool(name: "detail_bake", arguments: bad)
            XCTAssertTrue(refused.isError, "\(bad)")
        }
    }

    /// The check tells an agent that a bake is old and which call renews it, and that call needs no other settings.
    func testTheCheckNamesOldBakesAndTheCallThatRenewsThem() async throws {
        let (scene, ids) = try scene(), host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ name: String, _ arguments: [String: JSONValue], line: UInt = #line) async -> [String: JSONValue] {
            let result = await registry.callTool(name: name, arguments: arguments)
            XCTAssertFalse(result.isError, "\(name): \(result)", line: line)
            return report(result) ?? [:]
        }
        func late(_ check: [String: JSONValue]) -> [String] {
            (check["assets"]?.arrayValue ?? []).flatMap { $0.objectValue?["outOfDate"]?.arrayValue ?? [] }.compactMap(\.stringValue)
        }
        let first = await call("detail_bake", ["matchNames": names(["Crate_low"]), "size": .int(64), "padding": .int(2), "maps": names(["color"])])
        _ = await call("light_bake", ["objects": names(["Crate_low"]), "size": .int(64), "samples": .int(1), "padding": .int(2)])
        let fresh = await call("game_asset_check", [:])
        XCTAssertEqual(fresh["ready"]?.boolValue, true, "\(fresh)")
        XCTAssertEqual(late(fresh), [])

        let before = await host.readSnapshot(), key = try XCTUnwrap(before.objects[ids[0]]?.kind.meshData?.meshID)
        let taller = try XCTUnwrap(before.meshes[key]).applyTransform(Transform(scale: [1, 1.1, 1]).matrix).get().mesh
        _ = try await host.applyCommand(.replaceMesh(meshID: key, newMesh: taller, label: "Taller"), label: "Taller")
        let old = await call("game_asset_check", [:])
        XCTAssertEqual(old["ready"]?.boolValue, false)
        XCTAssertEqual(late(old), ["textures", "light"])
        let warnings = (old["warnings"]?.arrayValue ?? []).compactMap(\.stringValue)
        XCTAssertTrue(warnings.contains { $0.contains("detail_bake and again \"Crate_low\"") }, "\(warnings)")
        XCTAssertTrue(warnings.contains { $0.contains("light_bake, objects [\"Crate_low\"] and again true") }, "\(warnings)")

        let made = await call("detail_bake", ["again": .string("Crate_low")])
        XCTAssertEqual(made["width"]?.intValue, 64)
        XCTAssertEqual(made["images"]?.objectValue?.keys.sorted(), first["images"]?.objectValue?.keys.sorted())
        _ = await call("light_bake", ["objects": names(["Crate_low"]), "again": .bool(true)])
        let done = await call("game_asset_check", [:])
        XCTAssertEqual(done["ready"]?.boolValue, true, "\(done)")
        for bad in [("detail_bake", ["again": .string("Crate_high")]), ("detail_bake", ["again": .string("Crate_low"), "size": .int(64)]),
                    ("light_bake", ["objects": names(["Crate_high"]), "again": .bool(true)])] as [(String, [String: JSONValue])] {
            let refused = await registry.callTool(name: bad.0, arguments: bad.1)
            XCTAssertTrue(refused.isError, "\(bad)")
        }
    }

    /// They are data for other tools. The tool used to replace the color with them.
    func testCurvatureAndHeightLeaveTheColorAlone() async throws {
        let (scene, ids) = try scene()
        for map in ["curvature", "height"] {
            func bake(_ more: [String: JSONValue]) async -> (MCPToolCallResult, DocumentSnapshot) {
                let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
                let result = await MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()).callTool(name: "bake_maps", arguments: more.merging([
                    "lowPolyObject": .string("Crate_low"), "highPolyObject": .string("Crate_high"), "mapType": .string(map), "width": .int(32), "height": .int(32)]) { a, _ in a })
                return (result, await host.readSnapshot())
            }
            let (result, after) = await bake([:])
            XCTAssertFalse(result.isError, "\(result)")
            XCTAssertEqual(material(after, ids[0]), material(scene, ids[0]))
            XCTAssertEqual(after.images.count, 1, "The image is in the project.")
            let (_, kept) = await bake(["assignToMaterial": .bool(false)])
            XCTAssertTrue(kept.images.isEmpty)
            let (_, asked) = await bake(["assignToMaterial": .bool(true)])
            XCTAssertNotNil(material(asked, ids[0])?.baseColorTexture)
        }
    }
}
