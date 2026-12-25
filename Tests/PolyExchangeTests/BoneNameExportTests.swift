import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyExchange

/// Engines match moves by the names of bones, so a file must hold them exactly.
final class BoneNameExportTests: XCTestCase {
    private let bones = ["mixamorig:Hips", "Spine.L", "Arm"]

    private func add(_ title: String, to doc: inout DocumentSnapshot, x: Double = 0, material: MaterialID? = nil) {
        var joints = [JointNode]()
        for (i, name) in bones.enumerated() {
            joints.append(JointNode(name: name, parentJointID: i == 0 ? nil : joints[i - 1].id, restLocalTransform: Transform(translation: [i == 0 ? x : 0, 1, 0]), boneLength: 1))
        }
        var rig = SkeletonResource(name: "\(title) Rig", joints: joints)
        rig.recomputeInverseBindMatrices()
        let mesh = MeshHandle.cube(size: [0.5, 2, 0.5])
        doc.meshes[mesh.meshID] = mesh
        doc.skeletons[rig.id] = rig
        place(SceneObject(name: title, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material],
            skinBinding: .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)))), in: &doc)
    }

    private func place(_ object: SceneObject, in doc: inout DocumentSnapshot) {
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
    }

    /// The names in the file itself and those that come back from it.
    private func fbx(_ doc: DocumentSnapshot) throws -> (bones: [String], others: [String], scene: FBXScene, back: DocumentSnapshot, notes: [String]) {
        let exporter = try FBXExporter(doc, options: .init())
        func isBone(_ node: FBXScene.Node) -> Bool { if case .joint = node.kind { return true } else { return false } }
        return (exporter.scene.nodes.filter(isBone).map(\.name), exporter.scene.nodes.filter { !isBone($0) }.map(\.name), exporter.scene,
                try FBXImporter.importFBX(data: exporter.scene.encoded(), name: "Hero").snapshot, exporter.report.informationalNotes)
    }

    private func glb(_ doc: DocumentSnapshot) throws -> (names: [String], back: DocumentSnapshot, notes: [String]) {
        let report = GLBExporter.preflightGLBExport(snapshot: doc, options: .init())
        XCTAssertFalse(report.isBlocked, "\(report.errors)")
        let (data, _) = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes))
        let length = data[12..<16].enumerated().reduce(0) { $0 + Int($1.element) << (8 * $1.offset) }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<(20 + length)]) as? [String: Any])
        return (try XCTUnwrap(json["nodes"] as? [[String: Any]]).compactMap { $0["name"] as? String }, try GLBImporter.importGLB(data: data).snapshot, report.informationalNotes)
    }

    func testObjectsAndTexturesGiveWayToBones() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Hero")
        let picture = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        let image = ImageResource(name: "Arm.png", format: .png, width: 1, height: 1, encodedBytes: picture)
        var skin = MaterialResource(name: "Skin")
        skin.baseColorTexture = TextureBinding(imageID: image.id)
        doc.images[image.id] = image
        doc.materials[skin.id] = skin
        // The parts come first, as in a character made of pieces.
        let part = MeshHandle.cube(size: .one)
        doc.meshes[part.meshID] = part
        for name in bones { place(SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: part.meshID, materialSlots: [nil]))), in: &doc) }
        add("Hero", to: &doc, material: skin.id)

        let file = try fbx(doc)
        XCTAssertEqual(file.bones, bones)
        XCTAssertEqual(file.others, ["mixamorig:Hips.001", "Spine.L.001", "Arm.001", "Hero"])
        XCTAssertEqual(file.scene.images.map(\.filename), ["Arm.png"])
        XCTAssertEqual(file.back.skeletons.values.first?.joints.map(\.name), bones)
        let packed = try glb(doc)
        for name in bones {
            XCTAssertEqual(packed.names.filter { $0 == name }.count, 1, name)
            for notes in [file.notes, packed.notes] { XCTAssertTrue(notes.contains("The object “\(name)” is called “\(name).001” in the file, because a bone has that name."), "\(notes)") }
        }
        XCTAssertEqual(packed.back.skeletons.values.first?.joints.map(\.name), bones)
    }

    /// Only somebody who hid bones can wonder whether they are in the file.
    func testHiddenBonesAreExportedAndSaidSo() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Hero")
        add("Hero", to: &doc, material: nil)
        let id = try XCTUnwrap(doc.skeletons.keys.first), last = try XCTUnwrap(doc.skeletons[id]?.joints.last?.id), note = "hidden bone groups"
        try doc.skeletons[id]?.addBoneGroup(name: "Arm", joints: [last])
        for notes in [try fbx(doc).notes, try glb(doc).notes] { XCTAssertFalse(notes.contains { $0.contains(note) }, "\(notes)") }
        doc.skeletons[id]?.rigAuthoring?.collections[0].isHidden = true
        let file = try fbx(doc), packed = try glb(doc)
        for notes in [file.notes, packed.notes] { XCTAssertEqual(notes.filter { $0.contains(note) && $0.contains("the hidden ones too") }.count, 1, "\(notes)") }
        XCTAssertEqual(file.bones, bones)
        XCTAssertEqual(packed.back.skeletons.values.first?.joints.map(\.name), bones)
    }

    func testTwoCharactersKeepEqualNames() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Two")
        add("Hero", to: &doc)
        add("Knight", to: &doc, x: 2)
        let file = try fbx(doc), packed = try glb(doc)
        XCTAssertEqual(file.bones, bones + bones)
        XCTAssertEqual(file.others, ["Hero", "Knight", "Knight Rig"], "The second skeleton stands below a node of its own, so no two bones share a path.")
        XCTAssertEqual(packed.names.filter { $0 == "Arm" }.count, 2)
        for back in [file.back, packed.back] {
            XCTAssertEqual(back.skeletons.count, 2)
            for rig in back.skeletons.values { XCTAssertEqual(rig.joints.map(\.name).filter(bones.contains), bones) }
        }
        for notes in [file.notes, packed.notes] { XCTAssertTrue(notes.contains { $0.contains("“Knight Rig” has bone names that an earlier skeleton") }, "\(notes)") }
    }

    func testNothingIsSaidWithoutAClash() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Hero")
        add("Hero", to: &doc)
        let file = try fbx(doc)
        XCTAssertEqual(file.others + file.bones, ["Hero"] + bones)
        XCTAssertFalse((file.notes + (try glb(doc)).notes).contains { $0.contains("bone") })
    }
}
