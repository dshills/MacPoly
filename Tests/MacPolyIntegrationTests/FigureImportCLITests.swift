import PolyCore
import PolyExchange
import PolyStorage
import simd
import XCTest

/// A character that comes in through the command line keeps its clothes, as one that comes in through the app does.
final class FigureImportCLITests: XCTestCase {
    private func run(_ arguments: [String]) throws {
        let process = Process(), output = Pipe()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macpoly")
        process.arguments = arguments + ["--json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
    }

    /// A body and a coat side by side on the same two bones.
    private func dressed() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Hero")
        let hips = JointID(), chest = JointID()
        var rig = SkeletonResource(name: "Bones", joints: [
            JointNode(id: hips, name: "Hips", restLocalTransform: Transform(translation: [0, 1, 0]), boneLength: 0.4),
            JointNode(id: chest, name: "Chest", parentJointID: hips, restLocalTransform: Transform(translation: [0, 0.4, 0]), boneLength: 0.3)])
        rig.recomputeInverseBindMatrices()
        doc.skeletons[rig.id] = rig
        for (name, size) in [("Body", 0.4), ("Coat", 0.5)] {
            let mesh = MeshHandle.cube(size: [size, 1, size])
            let weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { corner in
                (corner.id, name == "Coat" ? VertexSkinInfluence(jointIndices: [1, 0, 0, 0]) : VertexSkinInfluence(jointIndices: [0, 1, 0, 0], weights: [0.5, 0.5, 0, 0]))
            })
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights))))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        return doc
    }

    func testClothesBesideTheBodyBelongToIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Figure-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let doc = try dressed()
        for format in [ExchangeFormat.glb, .fbx] {
            let file = folder.appendingPathComponent("Hero.\(format.rawValue)"), project = folder.appendingPathComponent("\(format.rawValue).macpoly")
            _ = try ExchangeRegistry.write(format, snapshot: doc, to: file, approved: Set(ExchangeLossCode.allCases))
            try run(["exchange", "import", file.path, "--output", project.path])
            let scene = try PackageReader().read(at: project).snapshot, meshes = scene.objects.values.filter { $0.kind.meshData?.skinBinding != nil }
            XCTAssertEqual(meshes.count, 2, format.rawValue)
            let bodies = meshes.filter { object in !meshes.contains { $0.id == object.parentID } }
            XCTAssertEqual(bodies.map(\.name), ["Body"], "\(format.rawValue): the coat hangs below the body.")
            XCTAssertEqual(scene.skeletons.values.first?.carrier?.objectID, bodies.first?.id, "\(format.rawValue): the body takes the bones along.")
            XCTAssertEqual(Set(meshes.map { $0.importSource?.file }), [file.lastPathComponent], format.rawValue)
        }
    }
}
