import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

final class GameAssetGLBTests: XCTestCase {
    private func json(_ data: Data) throws -> [String: Any] {
        let length = data.subdata(in: 12..<16).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data.subdata(in: 20..<(20 + length))) as? [String: Any])
    }

    private func nodes(_ root: [String: Any]) throws -> [String: [String: Any]] {
        let all = try XCTUnwrap(root["nodes"] as? [[String: Any]])
        return Dictionary(uniqueKeysWithValues: all.map { ($0["name"] as! String, $0) })
    }

    private func triangles(_ root: [String: Any], mesh: Int) throws -> Int {
        let meshes = try XCTUnwrap(root["meshes"] as? [[String: Any]]), accessors = try XCTUnwrap(root["accessors"] as? [[String: Any]])
        return try XCTUnwrap(meshes[mesh]["primitives"] as? [[String: Any]]).reduce(0) {
            $0 + (accessors[try XCTUnwrap($1["indices"] as? Int)]["count"] as! Int) / 3
        }
    }

    func testLevelsAndPhysicsUseExtensions() throws {
        let (doc, _) = GameAssetFixtures.prop()
        let (data, report) = try GLBExporter.exportGLB(snapshot: doc)
        XCTAssertTrue(report.losses.isEmpty, "\(report.losses)")
        let root = try json(data), byName = try nodes(root), all = try XCTUnwrap(root["nodes"] as? [[String: Any]])
        XCTAssertEqual(root["extensionsUsed"] as? [String], ["MSFT_lod", "OMI_physics_body", "OMI_physics_shape"])
        XCTAssertNil(root["extensionsRequired"])

        let crate = try XCTUnwrap(byName["Crate"]), top = try XCTUnwrap(byName["Crate_LOD0"])
        XCTAssertNil(crate["mesh"])
        XCTAssertEqual(crate["translation"] as? [Double], [1, 2, 3])
        XCTAssertNil(top["translation"])
        let ids = try XCTUnwrap(((top["extensions"] as? [String: Any])?["MSFT_lod"] as? [String: [Int]])?["ids"])
        XCTAssertEqual(ids.map { all[$0]["name"] as? String }, ["Crate_LOD1", "Crate_LOD2"])
        XCTAssertEqual((top["extras"] as? [String: [Double]])?["MSFT_screencoverage"], [0.4, 0.1, 0.02])
        // Lower levels are reachable only through the extension.
        let reachable = Set(all.flatMap { $0["children"] as? [Int] ?? [] } + (try XCTUnwrap((root["scenes"] as? [[String: Any]])?.first?["nodes"] as? [Int])))
        XCTAssertTrue(reachable.isDisjoint(with: ids))
        let counts = try [try XCTUnwrap(top["mesh"] as? Int)].map { try triangles(root, mesh: $0) }
            + ids.map { try triangles(root, mesh: try XCTUnwrap(all[$0]["mesh"] as? Int)) }
        XCTAssertEqual(Double(counts[1]) / Double(counts[0]), 0.5, accuracy: 0.05)
        XCTAssertEqual(Double(counts[2]) / Double(counts[0]), 0.2, accuracy: 0.05)

        let shapes = try XCTUnwrap(((root["extensions"] as? [String: Any])?["OMI_physics_shape"] as? [String: Any])?["shapes"] as? [[String: Any]])
        XCTAssertEqual(shapes.map { $0["type"] as? String }, ["box", "sphere", "convex", "convex", "trimesh"])
        XCTAssertEqual((shapes[0]["box"] as? [String: [Double]])?["size"], [1, 2, 3])
        XCTAssertEqual((shapes[1]["sphere"] as? [String: Double])?["radius"], 0.75)
        let sphere = try XCTUnwrap(byName["Crate_LOD0_Collider_01"])
        XCTAssertEqual(sphere["translation"] as? [Double], [0, 0, 2])
        for index in 0..<5 {
            let node = try XCTUnwrap(byName["Crate_LOD0_Collider_0\(index)"])
            XCTAssertNil(node["mesh"], "Collision must stay invisible.")
            let body = try XCTUnwrap((node["extensions"] as? [String: Any])?["OMI_physics_body"] as? [String: [String: Int]])
            XCTAssertEqual(body["collider"]?["shape"], index)
        }
        // Boxes and spheres need no mesh, and no mesh lies around without a user.
        let meshes = try XCTUnwrap(root["meshes"] as? [[String: Any]])
        let named = all.compactMap { $0["mesh"] as? Int } + shapes.compactMap { (($0["convex"] ?? $0["trimesh"]) as? [String: Int])?["mesh"] }
        XCTAssertEqual(Set(named), Set(meshes.indices))
        // The authored scene is untouched and repeat exports match.
        XCTAssertEqual(doc.objects.count, 1)
        XCTAssertEqual(try GLBExporter.exportGLB(snapshot: doc).0.count, data.count)
    }

    func testEngineNamingConventions() throws {
        let (doc, id) = GameAssetFixtures.prop()
        func names(_ convention: GameAssetConvention) throws -> (Set<String>, ExchangeConversionReport, [String: [String: Any]]) {
            let (data, report) = try GLBExporter.exportGLB(snapshot: doc, options: .init(gameAssets: convention))
            let all = try nodes(json(data))
            return (Set(all.keys), report, all)
        }
        let unreal = try names(.unreal)
        XCTAssertEqual(unreal.0, ["Crate", "Crate_LOD0", "Crate_LOD1", "Crate_LOD2", "UBX_Crate_LOD0_00", "USP_Crate_LOD0_01",
                                  "UCP_Crate_LOD0_02", "UCX_Crate_LOD0_03", "UCX_Crate_LOD0_04"])
        XCTAssertNil(unreal.2["Crate"]?["children"].flatMap { ($0 as? [Int])?.count == 1 ? nil : $0 }, "Collision sits beside the asset.")
        XCTAssertEqual(unreal.2["UBX_Crate_LOD0_00"]?["translation"] as? [Double], [1, 2, 3])
        XCTAssertTrue(unreal.1.warnings.contains { $0.message.contains("convex") })
        let godot = try names(.godot)
        XCTAssertTrue(godot.0.isSuperset(of: ["Crate_LOD0_00-convcolonly", "Crate_LOD0_04-colonly"]))
        XCTAssertNotNil(godot.2["Crate_LOD0_00-convcolonly"]?["mesh"])
        XCTAssertTrue(try names(.unity).1.warnings.contains { $0.message.contains("Unity has no collision naming rule") })

        // Without lower levels, collision matches the object's own name.
        var plain = doc
        plain.objects[id]?.gameAsset?.levels = []
        plain.objects[id]?.gameAsset?.cullCoverage = 0
        let (data, _) = try GLBExporter.exportGLB(snapshot: plain, options: .init(gameAssets: .unreal))
        XCTAssertTrue(try nodes(json(data)).keys.contains("UBX_Crate_00"))
    }

    func testAuthoredSourcesFoldIntoTheirOwner() throws {
        var (doc, id) = GameAssetFixtures.prop(levels: [], collisions: [])
        let low = GameAssetFixtures.add(.cube(size: [2, 2, 2]), name: "Low", to: &doc, transform: Transform(translation: [9, 0, 0]))
        let hull = GameAssetFixtures.add(.cube(size: [1, 1, 1]), name: "Hull", to: &doc, transform: Transform(translation: [1, 3, 3]))
        doc.objects[id]?.gameAsset = GameAssetSpec(levels: [.init(source: .authored(low), screenCoverage: 0.3)],
                                                   collisions: [.init(geometry: .convexHull(source: hull))])
        let realized = GameAssetRealization(doc, owners: [id])
        XCTAssertEqual(realized.errors.map(\.message), [])
        XCTAssertEqual(realized.consumed, [low, hull])
        let asset = try XCTUnwrap(realized.assets[id])
        guard asset.collisions.count == 1, asset.levels.count == 1 else { return XCTFail("Missing realized sources") }
        // The proxy was modelled one unit above the owner. The level ignores its placement.
        let collision = try XCTUnwrap(realized.snapshot.objects[asset.collisions[0].objectID]?.kind.meshData)
        let bounds = try XCTUnwrap(realized.snapshot.meshes[collision.meshID]).bounds
        XCTAssertLessThan(simd_distance((bounds.min + bounds.max) / 2, [0, 1, 0]), 1e-9)
        XCTAssertEqual(realized.snapshot.objects[asset.levels[0].objectID]?.transform, .identity)

        let (data, _) = try GLBExporter.exportGLB(snapshot: doc)
        XCTAssertEqual(Set(try nodes(json(data)).keys), ["Crate", "Crate_LOD0", "Crate_LOD1", "Crate_LOD0_Collider_00"])
        // Exporting only the source treats it as an ordinary object.
        let (alone, _) = try GLBExporter.exportGLB(snapshot: doc, options: .init(selectedObjectIDs: [low]))
        XCTAssertEqual(Set(try nodes(json(alone)).keys), ["Low"])
    }

    func testHiddenSourcesStillCount() throws {
        var (doc, id) = GameAssetFixtures.prop(levels: [], collisions: [])
        let low = GameAssetFixtures.add(.cube(size: [2, 2, 2]), name: "Low", to: &doc)
        let folder = CollectionNode(name: "Stand-ins", parentID: doc.rootCollectionID, objectIDs: [low], viewportVisible: false, renderVisible: false)
        doc.collections[folder.id] = folder
        doc.collections[doc.rootCollectionID]?.objectIDs.removeAll { $0 == low }
        doc.objects[low]?.collectionID = folder.id
        doc.objects[low]?.renderVisible = false
        doc.objects[id]?.gameAsset = GameAssetSpec(levels: [.init(source: .authored(low), screenCoverage: 0.3)])
        XCTAssertEqual(GameAssetRealization(doc, owners: [id]).errors.map(\.message), [])
    }

    func testGeneratedLevelBecomesEditable() throws {
        let arm = GameAssetFixtures.arm(levels: true)
        let level = try XCTUnwrap(arm.doc.objects[arm.object]?.gameAsset?.levels.first)
        let command = try GameAssetRealization.editableLevel(level.id, of: arm.object, in: arm.doc)
        let next = try DocumentReducer.apply(command: command, to: arm.doc, selection: SelectionState()).get().snapshot
        let made = try XCTUnwrap(next.objects.values.first { $0.name == "Arm_LOD1" })
        XCTAssertEqual(next.objects[arm.object]?.gameAsset?.levels.first?.source, .authored(made.id))
        XCTAssertGreaterThan(made.transform.translation.x, 0.4, "The copy stands beside its owner.")
        XCTAssertNotEqual(made.kind.meshData?.shapeKeys.first?.id, arm.shape)
        // The owner's animation still drives the level, because shapes pair by name.
        let (data, report) = try GLBExporter.exportGLB(snapshot: next)
        XCTAssertTrue(report.losses.isEmpty, "\(report.losses)")
        let channels = try XCTUnwrap((try json(data)["animations"] as? [[String: Any]])?.first?["channels"] as? [[String: Any]])
        XCTAssertEqual(channels.filter { ($0["target"] as? [String: Any])?["path"] as? String == "weights" }.count, 2)
    }

    func testLevelsKeepSkinShapesAndAnimation() throws {
        let arm = GameAssetFixtures.arm(levels: true)
        let realized = GameAssetRealization(arm.doc, owners: [arm.object])
        let level = try XCTUnwrap(realized.snapshot.objects[try XCTUnwrap(realized.assets[arm.object]?.levels.first).objectID]?.kind.meshData)
        let mesh = try XCTUnwrap(realized.snapshot.meshes[level.meshID]), binding = try XCTUnwrap(level.skinBinding)
        XCTAssertEqual(binding.vertexWeights.count, mesh.vertexCount)
        for v in mesh.vertices {
            let influence = try XCTUnwrap(binding.vertexWeights[v.id])
            let lower = (0..<4).reduce(Float(0)) { $0 + (influence.jointIndices[$1] == 1 ? influence.weights[$1] : 0) }
            XCTAssertEqual(Double(lower), min(1, max(0, v.position.y - 0.5)), accuracy: 0.12)
            if v.position.y > 1.99 { XCTAssertEqual(level.shapeKeys[0].vertexDeltas[v.id]?.z ?? 0, 0.5, accuracy: 1e-6) }
        }

        let (data, report) = try GLBExporter.exportGLB(snapshot: arm.doc)
        XCTAssertTrue(report.losses.isEmpty, "\(report.losses)")
        let root = try json(data), all = try XCTUnwrap(root["nodes"] as? [[String: Any]])
        XCTAssertNotNil(try nodes(root)["Arm"]?["skin"])
        XCTAssertNotNil(try nodes(root)["Arm_LOD1"]?["skin"])
        let channels = try XCTUnwrap((root["animations"] as? [[String: Any]])?.first?["channels"] as? [[String: Any]])
        let weightTargets = channels.compactMap { $0["target"] as? [String: Any] }.filter { $0["path"] as? String == "weights" }
            .compactMap { all[$0["node"] as! Int]["name"] as? String }
        XCTAssertEqual(Set(weightTargets), ["Arm", "Arm_LOD1"])
    }

    func testOtherFormatsReportTheOmission() throws {
        let (doc, _) = GameAssetFixtures.prop()
        let report = AdditionalExchange.preflight(.stl, snapshot: doc, selection: nil, frame: 0)
        XCTAssertTrue(report.losses.contains { $0.code == .hierarchy && "\($0)".contains("Detail levels") }, "\(report.losses)")
    }

    func testRegistryRejectsUnsupportedConventions() {
        let (doc, _) = GameAssetFixtures.prop()
        XCTAssertTrue(ExchangeRegistry.preflight(.obj, snapshot: doc, gameAssets: .unreal).isBlocked)
        XCTAssertTrue(ExchangeRegistry.preflight(.fbx, snapshot: doc, gameAssets: .gltf).isBlocked)
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: doc, gameAssets: .godot).isBlocked)
    }

    func testFlatHullBlocksExport() throws {
        var (doc, id) = GameAssetFixtures.prop(levels: [], collisions: [])
        let sheet = GameAssetFixtures.add(.plane(), name: "Sheet", to: &doc)
        doc.objects[id]?.gameAsset = GameAssetSpec(collisions: [.init(geometry: .convexHull(source: sheet))])
        XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: doc))
        XCTAssertTrue(GameAssetRealization(doc, owners: [id]).errors.contains { $0.code == "GAME_ASSET_INVALID" })
    }

    func testWritesIndependentReaderFixtures() throws {
        let folder = try GameAssetFixtures.outputFolder()
        let (prop, _) = GameAssetFixtures.prop()
        for convention in GameAssetConvention.allCases {
            try GLBExporter.exportGLB(snapshot: prop, options: .init(gameAssets: convention)).0
                .write(to: folder.appendingPathComponent("prop-\(convention.rawValue).glb"))
        }
        try GLBExporter.exportGLB(snapshot: GameAssetFixtures.arm(levels: true).doc).0.write(to: folder.appendingPathComponent("arm.glb"))
    }
}
