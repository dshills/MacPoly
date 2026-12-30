import XCTest
import CryptoKit
import simd
import PolyCore
import PolyStorage
@testable import PolyEvaluation
@testable import PolyExchange

// OLD PROJECT BEGIN. Everything up to END compiles against the baseline as well.
/// A rigged and constrained project with only what 19aabc83 could store, and the files it gives.
enum OldRigProject {
    private static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }

    static func make() throws -> DocumentSnapshot {
        let root = CollectionNode(id: CollectionID(rawValue: id(2)), name: "Scene")
        var doc = DocumentSnapshot(documentID: DocumentID(rawValue: id(1)), name: "Old", displayUnit: .meters,
                                   rootCollectionID: root.id, collections: [root.id: root])
        var joints = [JointNode]()
        for i in 0..<6 {
            let bent = Quatd(axis: [0, 0, 1], angleDegrees: i == 2 ? 12 : 0)
            joints.append(JointNode(id: JointID(rawValue: id(10 + i)), name: "Bone\(i)", parentJointID: joints.last?.id,
                                    restLocalTransform: Transform(translation: i == 0 ? .zero : [0, 0.4, 0], rotation: bent), boneLength: 0.4))
        }
        var rig = SkeletonResource(id: SkeletonID(rawValue: id(20)), name: "Rig", joints: joints)
        rig.recomputeInverseBindMatrices()
        rig.poseOverrides[joints[1].id] = Transform(translation: [0, 0.4, 0], rotation: .init(axis: [1, 0, 0], angleDegrees: 15))
        rig.ikConstraints = [IKConstraint(id: id(21), name: "Reach", endEffectorJointID: joints[5].id, chainLength: 2, targetWorldPosition: [0.5, 1.6, 0.3])]
        let turn = Transform(translation: [0, 0.4, 0], rotation: .init(axis: [0, 1, 0], angleDegrees: 35))
        rig.rigAuthoring = RigAuthoring(mode: .pose, constraints: [
            BoneConstraint(id: id(30), jointID: joints[1].id, channel: .transform, space: .parent, target: turn, influence: 0.6),
            BoneConstraint(id: id(31), jointID: joints[2].id, channel: .transform, space: .local, target: .init(rotation: .init(axis: [0, 0, 1], angleDegrees: 20)), influence: 1),
            BoneConstraint(id: id(32), jointID: joints[3].id, channel: .scale, space: .parent, target: .identity, influence: 1),
            BoneConstraint(id: id(33), jointID: joints[3].id, channel: .rotation, space: .world, target: .identity, influence: 0.3)])
        rig.rigAuthoring?.connectedJoints = [joints[4].id]
        doc.skeletons[rig.id] = rig
        let mesh = MeshHandle.cube(id: MeshID(rawValue: id(40)), size: [0.4, 4, 0.4])
        doc.meshes[mesh.meshID] = mesh
        let skin = SceneObject(id: ObjectID(rawValue: id(41)), name: "Skin", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil],
            skinBinding: .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig))))
        doc.objects[skin.id] = skin
        doc.objectOrder = [skin.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [skin.id]
        var clip = AnimationClip(id: ClipID(rawValue: id(50)), name: "Wave", fps: 24, startFrame: 0, endFrame: 12)
        let last = clip.tick(atFrame: 12)
        clip.tracks = [
            .init(id: TrackID(rawValue: id(51)), target: .jointRotation(rig.id, joints[0].id), keyframes: [.init(id: KeyID(rawValue: id(61)), tick: 0, value: .quat(.identity)), .init(id: KeyID(rawValue: id(62)), tick: last, value: .quat(.init(axis: [0, 0, 1], angleDegrees: 50)))]),
            .init(id: TrackID(rawValue: id(52)), target: .jointTranslation(rig.id, joints[0].id), keyframes: [.init(id: KeyID(rawValue: id(63)), tick: 0, value: .vec3(.zero)), .init(id: KeyID(rawValue: id(64)), tick: last, value: .vec3([0.2, 0.1, 0]))])]
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        return doc
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// Check today's metadata before reconstructing just the two JSON fields
    /// that differ from the 9.6.0 fixture. Keep the original bytes everywhere else.
    static func withBaselineMetadata(_ glb: Data) throws -> Data {
        let bytes = Data(glb), old = bytes.dropFirst(12).prefix(4).enumerated().reduce(0) { $0 + Int($1.element) << (8 * $1.offset) }
        var json = Data(bytes[20..<20 + old])
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let asset = try XCTUnwrap(root["asset"] as? [String: Any])
        let generator = "MacPoly PolyExchange \(PolyCoreModule.version)"
        XCTAssertEqual(asset["generator"] as? String, generator)
        let field = try XCTUnwrap(json.range(of: Data("\"generator\":\"\(generator)\"".utf8)))
        json.replaceSubrange(field, with: Data(#""generator":"MacPoly PolyExchange 9.6.0""#.utf8))
        let note = try XCTUnwrap(json.range(of: Data(#""extras":{"macpolyFramesPerSecond":24},"#.utf8)), "The clip notes its rate.")
        json.removeSubrange(note)
        while json.last == 0x20 { json.removeLast() }
        while json.count % 4 != 0 { json.append(0x20) }
        func word(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        return bytes[0..<8] + word(bytes.count - old + json.count) + word(json.count) + bytes[16..<20] + json + bytes[(20 + old)...]
    }

    /// The file as it was before tangents took the sign that glTF asks for, so that the baseline still covers everything else.
    static func withFormerTangents(_ glb: Data) throws -> Data {
        var bytes = Data(glb)
        let length = (0..<4).reduce(0) { $0 | Int(bytes[12 + $1]) << (8 * $1) }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes[20..<20 + length]) as? [String: Any])
        let accessors = try XCTUnwrap(json["accessors"] as? [[String: Any]]), views = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
        let primitives = try XCTUnwrap(json["meshes"] as? [[String: Any]]).flatMap { $0["primitives"] as? [[String: Any]] ?? [] }
        for index in Set(primitives.compactMap { ($0["attributes"] as? [String: Int])?["TANGENT"] }) {
            let accessor = accessors[index], view = views[try XCTUnwrap(accessor["bufferView"] as? Int)], stride = view["byteStride"] as? Int ?? 16
            let start = 20 + length + 8 + (view["byteOffset"] as? Int ?? 0) + (accessor["byteOffset"] as? Int ?? 0)
            // The sign is the highest bit of the fourth number.
            for i in 0..<(try XCTUnwrap(accessor["count"] as? Int)) { bytes[start + i * stride + 15] ^= 0x80 }
        }
        return bytes
    }

    /// Name and hash of each exported file and each member of the saved package.
    static func digests(_ doc: DocumentSnapshot) throws -> [(name: String, hash: String)] {
        var result = [(name: String, hash: String)]()
        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data
        result.append(("glb", hash(try withBaselineMetadata(withFormerTangents(glb)))))
        result.append(("fbx", hash(try FBXExporter(doc, options: .init()).scene.encoded())))
        let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: place) }
        _ = try PackageWriter().write(snapshot: doc, to: place, options: .init(appVersion: "test"))
        for path in try FileManager.default.subpathsOfDirectory(atPath: place.path).sorted() where !path.hasPrefix(".") {
            let file = place.appendingPathComponent(path)
            if (try file.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true { result.append((path, hash(try Data(contentsOf: file)))) }
        }
        return result
    }
}
// OLD PROJECT END

final class RigFixExchangeTests: XCTestCase {
    /// Taken from a build of 19aabc83 with the same code.
    private static let baseline: [String: String] = [
        "glb": "5e02ca7fece5e9a57a5abdc83d2d3ce47f0e78fd5e4fe353328bd992d8361b19",
        "fbx": "dc70a01cfc85c0e91f025dbe6c90ff0132c79f1386b162b00f2e4274ba202128",
        "clips/00000000-0000-4000-8000-000000000050.json": "f2142aafe565f43df9bfb5d68991cfb381384dce4fbc6437d57a5dcdaef81640",
        "manifest.json": "8d0ec68418cd5238107264f555ad04b19d90dff3b52e5b5017c410a255d485a8",
        "meshes/00000000-0000-4000-8000-000000000040.mpmesh": "42348b3a9cea0bc523512bcc0d9c77ecbc21fa1dc6be2f0193fef7942ae5e737",
        "render.json": "d85ae4eb366f4833b06910017692f6afbe71db551666f940568bc1ffb1e0c45f",
        "scene.json": "eac00f284cb7c5dde583f3a53523cbda4fd8d2af37d4ca872eedf85ee40a4d1b",
        "skeletons/00000000-0000-4000-8000-000000000020.json": "1688c2791e08381c0a3f17e908b4e7245614c6260dc155fe2c8422ce88eb4929"
    ]

    func testAnOlderConstrainedProjectGivesTheSameFilesAsTheBaseline() throws {
        let doc = try OldRigProject.make(), found = try OldRigProject.digests(doc)
        for item in found { XCTAssertEqual(item.hash, Self.baseline[item.name], item.name) }
        XCTAssertEqual(found.count, Self.baseline.count)
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes)).data
        XCTAssertNil(glb.range(of: Data("\"path\":\"scale\"".utf8)))
    }

    func testBakeActionOfAnOlderProjectNeedsNoNewerReader() throws {
        var doc = try OldRigProject.make()
        let clip = try AnimationEvaluator.bakedAction(snapshot: doc, clipID: XCTUnwrap(doc.renderSettings.activeClipID))
        func manifest() throws -> PackageManifest {
            let place = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
            defer { try? FileManager.default.removeItem(at: place) }
            return try PackageWriter().write(snapshot: doc, to: place).manifest
        }
        let before = try manifest()
        doc.clips[clip.id] = clip
        let after = try manifest()
        XCTAssertEqual(after.requiredFeatures, before.requiredFeatures)
        XCTAssertEqual(after.minimumReaderVersion, before.minimumReaderVersion)
    }
}
