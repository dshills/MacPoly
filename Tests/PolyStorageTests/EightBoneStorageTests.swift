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
