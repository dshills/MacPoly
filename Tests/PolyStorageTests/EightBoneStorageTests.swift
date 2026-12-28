import Foundation
import PolyCore
@testable import PolyStorage
import XCTest

final class EightBoneStorageTests: XCTestCase {
    private func scene(_ point: VertexSkinInfluence) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        let mesh = MeshHandle.cube()
        var rig = SkeletonResource(name: "Face", joints: (0..<9).map { JointNode(name: "Bone \($0)", restLocalTransform: Transform(translation: [0.1 * Double($0), 0, 0], rotation: .identity, scale: [1, 1, 1])) })
        rig.recomputeInverseBindMatrices()
        let id = ObjectID()
        doc.skeletons[rig.id] = rig
        doc.meshes[mesh.meshID] = mesh
        doc.objects[id] = SceneObject(id: id, name: "Skin", collectionID: doc.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, point) })))))
        doc.objectOrder = [id]
        return doc
    }

    /// Projects without such points are written as before. The text of a point is compared with what MacPoly has always written.
    func testOnlyPointsWithMoreThanFourBonesNeedTheNewReader() throws {
        let four = VertexSkinInfluence(jointIndices: [2, 1, 0, 0], weights: [0.5, 0.25, 0.25, 0])
        let eight = try XCTUnwrap(VertexSkinInfluence(shares: (0..<8).map { (UInt16($0), Float($0) * 0.37 + 0.1) }, limit: 8))
        let folder = FileManager.default.temporaryDirectory.appending(path: "eight-bones-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let plain = scene(four), old = try PackageWriter().write(snapshot: plain, to: folder.appending(path: "four.macpoly")).manifest
        XCTAssertFalse(old.requiredFeatures.contains("eight-weights.v1"))
        XCTAssertNotEqual(old.minimumReaderVersion, "1.17.0")
        let text = try XCTUnwrap(String(data: PackageCodec.encodeScene(from: plain), encoding: .utf8)).filter { !$0.isWhitespace }
        XCTAssertTrue(text.contains(#"{"jointIndices":[2,1,0,0],"weights":[0.5,0.25,0.25,0"#), "The same text as before.")

        let file = folder.appending(path: "eight.macpoly"), doc = scene(eight), written = try PackageWriter().write(snapshot: doc, to: file).manifest
        XCTAssertTrue(written.requiredFeatures.contains("eight-weights.v1"))
        XCTAssertEqual(written.minimumReaderVersion, "1.17.0")
        let back = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(back.objects.values.first?.kind.meshData?.skinBinding, doc.objects.values.first?.kind.meshData?.skinBinding, "Every share comes back to the last bit.")
        XCTAssertEqual(back.semanticHash(), doc.semanticHash())

        var silent = written
        silent.requiredFeatures.removeAll { $0 == "eight-weights.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: silent, snapshot: doc, limits: .default), "A file that does not name the feature is refused.")
    }
}

extension EightBoneStorageTests {
    func testCompactRigidWeightsRespectTheFeatureGateAndPreserveMixedBindings() async throws {
        let single = VertexSkinInfluence(jointIndices: [4, 0, 0, 0])
        let spare = VertexSkinInfluence(jointIndices: [4, 2, 0, 0])
        let mixed = VertexSkinInfluence(jointIndices: [2, 1, 0, 0], weights: [0.7, 0.3, 0, 0])
        let eight = try XCTUnwrap(VertexSkinInfluence(shares: (0..<8).map { (UInt16($0), Float($0 + 1)) }, limit: 8))
        XCTAssertNil(spare.rigidJointForStorage)
        XCTAssertNil(mixed.rigidJointForStorage)
        XCTAssertNil(eight.rigidJointForStorage)
        var doc = scene(single)
        let id = try XCTUnwrap(doc.objectOrder.first)
        var body = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        var binding = try XCTUnwrap(body.skinBinding)
        let mesh = MeshHandle.plane(id: body.meshID, width: 2, depth: 2, segX: 255, segZ: 255)
        let ids = mesh.vertices.map(\.id)
        XCTAssertEqual(ids.count, 65_536)
        binding.vertexWeights = Dictionary(uniqueKeysWithValues: ids.dropLast().map { ($0, single) })
        XCTAssertFalse(binding.usesCompactWeights)
        binding.vertexWeights[ids[0]] = spare
        binding.vertexWeights[ids[1]] = mixed
        binding.vertexWeights[ids[2]] = eight
        binding.vertexWeights[ids[65_535]] = single
        XCTAssertTrue(binding.usesCompactWeights)
        body.skinBinding = binding
        doc.objects[id]?.kind = .mesh(body)
        doc.meshes[body.meshID] = mesh
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: doc, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("rigid-weights.v1"))
        XCTAssertTrue(manifest.requiredFeatures.contains("eight-weights.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.objects[id]?.kind.meshData?.skinBinding, binding)
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        let recoveryURL = url.deletingPathExtension().appendingPathExtension("recovery")
        defer { try? FileManager.default.removeItem(at: recoveryURL) }
        let manager = RecoveryManager(baseDirectory: recoveryURL)
        _ = try await manager.writeCheckpoint(for: doc, isUntitled: true)
        let candidates = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first))
        XCTAssertFalse(recovered.requiresRepair)
        XCTAssertEqual(recovered.snapshot.objects[id]?.kind.meshData?.skinBinding, binding)
        let json = try Data(contentsOf: url.appending(path: "scene.json"))
        XCTAssertLessThan(json.count, 1_000_000)
        let dict = try CanonicalJSONParser.parseObject(data: json)
        var unknown: [String: Data] = [:]
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: dict, unknownOptionalJSON: &unknown))
        let text = String(decoding: json, as: UTF8.self)
        let token = "\"\(ids[135])\":4"
        XCTAssertTrue(text.contains(token))
        for bad in ["-1", "65536", "1.75", "null"] {
            let edited = text.replacingOccurrences(of: token, with: "\"\(ids[135])\":\(bad)")
            let invalid = try CanonicalJSONParser.parseObject(data: Data(edited.utf8))
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: invalid, unknownOptionalJSON: &unknown, rigidWeightsDeclared: true))
        }
    }
}
