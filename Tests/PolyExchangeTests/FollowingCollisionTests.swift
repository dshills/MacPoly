import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
@testable import PolyExchange
import XCTest
import simd

/// Collision after the mesh changed, and files that come back with their collision.
final class FollowingCollisionTests: XCTestCase {
    private func crate(_ collisions: [CollisionShape] = []) throws -> (doc: DocumentSnapshot, id: ObjectID) {
        var doc = GameAssetFixtures.empty("Crate")
        let id = GameAssetFixtures.add(.cube(size: [1.2, 0.8, 0.8]), name: "Crate", to: &doc)
        if !collisions.isEmpty { doc.objects[id]?.gameAsset = GameAssetSpec(collisions: collisions) }
        return (doc, id)
    }

    /// Replaces the mesh with a longer one that reaches further to the right.
    private func lengthen(_ id: ObjectID, in doc: inout DocumentSnapshot) throws {
        guard case .mesh(var data)? = doc.objects[id]?.kind else { return XCTFail("No mesh") }
        let mesh = try MeshHandle.cube(size: [1.6, 0.8, 0.8]).applyTransform(Transform(translation: [0.2, 0, 0]).matrix).get().mesh
        doc.meshes[mesh.meshID] = mesh
        data.meshID = mesh.meshID
        doc.objects[id]?.kind = .mesh(data)
    }

    private func bounds(_ made: GameAssetRealization, _ id: ObjectID, _ index: Int = 0) throws -> BoundingBox3d {
        let shape = try XCTUnwrap(made.assets[id]?.collisions[index])
        return try XCTUnwrap(made.snapshot.objects[shape.objectID]?.kind.meshData.flatMap { made.snapshot.meshes[$0.meshID] }).bounds
    }

    func testFittedShapesFollowTheMeshAndSizesByHandStay() throws {
        var (doc, id) = try crate()
        let points = try GameAssetRealization.restPoints(of: id, in: doc)
        let byHand = CollisionShape(geometry: .box(size: [1, 1, 1]), transform: Transform(translation: [0, 0.5, 0]))
        let fitted = try [CollisionShape.Fit.box, .sphere, .capsule].map { try CollisionShape.fitting($0, to: points) }
        doc.objects[id]?.gameAsset = GameAssetSpec(collisions: fitted + [byHand])
        try lengthen(id, in: &doc)

        let made = GameAssetRealization(doc, owners: [id]), shapes = try XCTUnwrap(made.assets[id]).collisions.map(\.shape)
        XCTAssertEqual(made.errors.count, 0)
        let box = try bounds(made, id)
        XCTAssertEqual(box.min.x, -0.6, accuracy: 1e-9)
        XCTAssertEqual(box.max.x, 1, accuracy: 1e-9)
        XCTAssertEqual(shapes[3], byHand)
        XCTAssertEqual(shapes.map(\.id), (fitted + [byHand]).map(\.id))
        let now = try GameAssetRealization.restPoints(of: id, in: doc)
        for (shape, kind) in zip(shapes, [CollisionShape.Fit.box, .sphere, .capsule]) {
            let fresh = try CollisionShape.fitting(kind, to: now)
            XCTAssertEqual(shape.geometry, fresh.geometry)
            XCTAssertEqual(shape.transform, fresh.transform)
        }
        // The scene itself is not touched by an export.
        XCTAssertEqual(doc.objects[id]?.gameAsset?.collisions, fitted + [byHand])
        // Outlines on the canvas and exports agree.
        let mesh = try XCTUnwrap(doc.objects[id]?.kind.meshData.flatMap { doc.meshes[$0.meshID] })
        let lines = try PhysicsOutline.make(.gameAsset, isObstacle: true, mesh: mesh, gameAsset: [fitted[0]]).segments
        XCTAssertEqual(lines.map(\.x).max() ?? 0, 1, accuracy: 1e-9)
    }

    func testAShapeRemembersThatItFollows() throws {
        let fitted = try CollisionShape.fitting(.box, to: [[0, 0, 0], [1, 2, 3]])
        XCTAssertTrue(fitted.followsMesh)
        XCTAssertEqual(try JSONDecoder().decode(CollisionShape.self, from: JSONEncoder().encode(fitted)), fitted)
        var byHand = fitted
        byHand.followsMesh = false
        let text = String(decoding: try JSONEncoder().encode(byHand), as: UTF8.self)
        XCTAssertFalse(text.contains("followsMesh"), "Older projects are written as before.")
        XCTAssertEqual(try JSONDecoder().decode(CollisionShape.self, from: Data(text.utf8)), byHand)
        XCTAssertEqual(byHand.refitted(to: [[0, 0, 0], [9, 9, 9]]), byHand)
        XCTAssertEqual(fitted.refitted(to: []), fitted, "Nothing to fit to")
    }

    func testHullsAreMarkedWhenTheMeshChanges() throws {
        var (doc, id) = try crate()
        let made = try GameAssetRealization.hollowCollision(of: id, in: doc)
        doc.objects[id]?.gameAsset = GameAssetSpec(collisions: made.shapes, hullsFittedTo: made.mesh)
        XCTAssertEqual(GameAssetRealization(doc, owners: [id]).outdated, [])
        XCTAssertFalse(GameAssetRealization.hasOutdatedHulls(id, in: doc))
        // Moving the object changes nothing about its shape.
        doc.objects[id]?.transform.translation = [5, 0, 0]
        XCTAssertFalse(GameAssetRealization.hasOutdatedHulls(id, in: doc))

        try lengthen(id, in: &doc)
        let late = GameAssetRealization(doc, owners: [id])
        XCTAssertEqual(late.outdated, [id])
        XCTAssertTrue(late.warnings.contains { $0.message.contains("changed after its collision was fitted") })
        XCTAssertTrue(late.errors.isEmpty)
        XCTAssertTrue(GameAssetRealization.hasOutdatedHulls(id, in: doc))
        doc.objects[id]?.gameAsset?.hullsFittedTo = nil
        XCTAssertFalse(GameAssetRealization.hasOutdatedHulls(id, in: doc), "Nobody knows for older projects.")
    }

    func testOurOwnGLBComesBackWithoutItsStandIns() throws {
        for engine in [GameAssetConvention.gltf, .godot, .unity, .unreal] {
            let (doc, id) = GameAssetFixtures.prop()
            let report = GLBExporter.preflightGLBExport(snapshot: doc, options: .init(gameAssets: engine))
            let data = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes, gameAssets: engine)).data
            let back = try GLBImporter.importGLB(data: data, name: "Crate")
            let meshes = back.snapshot.objects.values.filter { $0.kind.meshData != nil }
            XCTAssertEqual(meshes.count, 1, "\(engine): \(back.snapshot.objects.values.map(\.name).sorted())")
            XCTAssertEqual(back.snapshot.meshes.count, 1, "\(engine)")
            XCTAssertFalse(back.snapshot.objects.values.contains { $0.name.contains("Collider") || $0.name.contains("colonly") || $0.name.hasPrefix("U") }, "\(engine)")
            XCTAssertTrue(back.report.warnings.contains { $0.code == "GLB_STAND_INS_SKIPPED" }, "\(engine)")
            let faces = try XCTUnwrap(meshes.first?.kind.meshData.flatMap { back.snapshot.meshes[$0.meshID] }).faceCount
            let source = try XCTUnwrap(doc.objects[id]?.kind.meshData.flatMap { doc.meshes[$0.meshID] })
            XCTAssertEqual(faces, source.cornerCount - 2 * source.faceCount, "\(engine) brings the most detailed mesh")
        }
    }

    /// Other programs may use one mesh for both what is seen and what collides.
    func testAMeshThatIsAlsoSeenStays() throws {
        let (doc, _) = GameAssetFixtures.prop(), options = GLBExportOptions(gameAssets: .gltf)
        let report = GLBExporter.preflightGLBExport(snapshot: doc, options: options)
        let data = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes, gameAssets: .gltf)).data
        var file = try GLBParts(data)
        let nodes = try XCTUnwrap(file.json["nodes"] as? [[String: Any]])
        let seen = try XCTUnwrap(nodes.lazy.compactMap { $0["mesh"] as? Int }.first)
        var extensions = try XCTUnwrap(file.json["extensions"] as? [String: Any])
        let shapes = try XCTUnwrap((extensions[OMIPhysics.shapeExtension] as? [String: Any])?["shapes"] as? [[String: Any]])
        XCTAssertTrue(shapes.contains { $0["convex"] != nil || $0["trimesh"] != nil }, "The file has shapes made of meshes.")
        extensions[OMIPhysics.shapeExtension] = ["shapes": shapes.map { _ in ["type": "trimesh", "trimesh": ["mesh": seen]] as [String: Any] }]
        file.json["extensions"] = extensions

        let back = try GLBImporter.importGLB(data: file.data(), name: "Crate").snapshot
        XCTAssertTrue(back.objects.values.contains { $0.kind.meshData != nil })
        for object in back.objects.values {
            guard let mesh = object.kind.meshData?.meshID else { continue }
            XCTAssertNotNil(back.meshes[mesh], "\(object.name) keeps its mesh")
        }

        // Shapes that point nowhere are no reason to refuse the file.
        extensions[OMIPhysics.shapeExtension] = ["shapes": [["type": "trimesh", "trimesh": ["mesh": 999]] as [String: Any]]]
        file.json["extensions"] = extensions
        XCTAssertNoThrow(try GLBImporter.importGLB(data: file.data(), name: "Crate"))
    }

    func testNamesAloneDoNotEmptyAFile() throws {
        var doc = GameAssetFixtures.empty("Colliders")
        GameAssetFixtures.add(.cube(), name: "Wall-colonly", to: &doc)
        let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc).data, name: "Colliders")
        XCTAssertEqual(back.snapshot.objects.values.filter { $0.kind.meshData != nil }.count, 1, "The only mesh stays.")
        XCTAssertFalse(back.report.warnings.contains { $0.code == "GLB_STAND_INS_SKIPPED" })
    }
}

/// The JSON part of a GLB, open for changes.
private struct GLBParts {
    var json: [String: Any]
    private let rest: Data

    init(_ data: Data) throws {
        let length = (0..<4).reduce(0) { $0 | Int(data[data.startIndex + 12 + $1]) << (8 * $1) }
        json = try XCTUnwrap(JSONSerialization.jsonObject(with: data.dropFirst(20).prefix(length)) as? [String: Any])
        rest = Data(data.dropFirst(20 + length))
    }

    func data() throws -> Data {
        var text = try JSONSerialization.data(withJSONObject: json)
        while !text.count.isMultiple(of: 4) { text.append(0x20) }
        func word(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        return Data("glTF".utf8) + word(2) + word(20 + text.count + rest.count) + word(text.count) + Data("JSON".utf8) + text + rest
    }
}
