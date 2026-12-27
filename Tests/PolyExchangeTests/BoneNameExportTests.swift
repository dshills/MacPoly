import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyExchange

/// Engines match moves by the names of bones, so a file must hold them exactly.
final class BoneNameExportTests: XCTestCase {
    private let bones = ["mixamorig:Hips", "Spine.L", "Arm"]

    private func makeRig(_ title: String, bones: [String], x: Double) -> SkeletonResource {
        var joints = [JointNode]()
        for (i, name) in bones.enumerated() {
            joints.append(JointNode(name: name, parentJointID: i == 0 ? nil : joints[i - 1].id, restLocalTransform: Transform(translation: [i == 0 ? x : 0, 1, 0]), boneLength: 1))
        }
        var rig = SkeletonResource(name: "\(title) Rig", joints: joints)
        rig.recomputeInverseBindMatrices()
        return rig
    }

    private func add(_ title: String, to doc: inout DocumentSnapshot, x: Double = 0, material: MaterialID? = nil) {
        let rig = makeRig(title, bones: bones, x: x)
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
        let (data, made) = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes))
        XCTAssertEqual(made.informationalNotes.filter { $0.hasPrefix("The object “") },
                       report.informationalNotes.filter { $0.hasPrefix("The object “") })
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

    private func checkSkin(in scene: DocumentSnapshot, objectName: String, rigName: String,
                           joints: [String], weights: SIMD4<Float>, context: String) throws {
        let object = try XCTUnwrap(scene.objects.values.first { $0.name == objectName }, context)
        let data = try XCTUnwrap(object.kind.meshData)
        let skin = try XCTUnwrap(data.skinBinding)
        let rig = try XCTUnwrap(scene.skeletons[skin.skeletonID])
        XCTAssertEqual(rig.name, rigName, context)
        XCTAssertEqual(rig.joints.map(\.name), joints, context)
        for (index, joint) in rig.joints.enumerated() {
            XCTAssertEqual(joint.parentJointID, index == 0 ? nil : rig.joints[index - 1].id, context)
        }
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        XCTAssertGreaterThan(mesh.vertexCount, 0)
        for vertex in mesh.vertices {
            for index in joints.indices {
                XCTAssertEqual(skin.weight(forVertexID: vertex.id, jointIndex: index), weights[index], accuracy: 1e-6, context)
            }
        }
    }

    func testObjectRenameNoticesFollowNumberedNamesInBothOrders() throws {
        let joints = ["Hand", "Hand.001", "Hand.002"]
        let names = joints + ["Hand.003", "Hand.001.001"]
        // In reverse order the two literal suffixes are already taken when the
        // conflicting objects arrive. They keep their names without a notice.
        let forward = ["Hand.003", "Hand.001.001", "Hand.002.001", "Hand.003.001", "Hand.001.001.001"]
        let backward = ["Hand.004", "Hand.001.002", "Hand.002.001", "Hand.003", "Hand.001.001"]
        for rigCount in [1, 2] {
            for reverse in [false, true] {
                let final = reverse ? backward : forward
                let order = reverse ? Array(names.indices.reversed()) : Array(names.indices)
                let context = "\(rigCount) rigs, reverse \(reverse)"
                var doc = DocumentSnapshot.makeEmpty(name: "Hands")
                var expected = [String]()
                var skins = [String: (rig: String, weights: SIMD4<Float>)]()
                for i in order {
                    let mesh = MeshHandle.cube(size: .one)
                    doc.meshes[mesh.meshID] = mesh
                    var data = MeshObjectData(meshID: mesh.meshID)
                    if i == 3 || (i == 0 && rigCount == 2) {
                        let rig = makeRig(names[i], bones: joints, x: Double(i))
                        doc.skeletons[rig.id] = rig
                        let shares: SIMD4<Float> = i == 3 ? [0.5, 0.375, 0.125, 0] : [0.25, 0.125, 0.625, 0]
                        let influence = VertexSkinInfluence(jointIndices: [0, 1, 2, 0], weights: shares)
                        data.skinBinding = MeshSkinBinding(skeletonID: rig.id, vertexWeights:
                            Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, influence) }))
                        skins[final[i]] = (rig.name, shares)
                    }
                    let object = SceneObject(name: names[i], collectionID: doc.rootCollectionID, kind: .mesh(data))
                    place(object, in: &doc)
                    if i == 4 {
                        place(SceneObject(name: "Tag", collectionID: doc.rootCollectionID, parentID: object.id, kind: .empty), in: &doc)
                    }
                    if names[i] != final[i] {
                        let reason = i < joints.count ? "a bone has that name" : "its original name is already in use"
                        expected.append("The object “\(names[i])” is called “\(final[i])” in the file, because \(reason).")
                    }
                }
                let file = try fbx(doc), packed = try glb(doc)
                for (format, nodes, notes, back) in [("FBX", file.others + file.bones, file.notes, file.back),
                                                     ("GLB", packed.names, packed.notes, packed.back)] {
                    let detail = "\(format), \(context)"
                    XCTAssertEqual(notes.filter { $0.hasPrefix("The object “") }, expected, detail)
                    for name in final { XCTAssertEqual(nodes.filter { $0 == name }.count, 1, detail) }
                    for name in joints { XCTAssertEqual(nodes.filter { $0 == name }.count, rigCount, detail) }
                    let meshes = back.objects.values.filter { $0.kind.meshData != nil }
                    XCTAssertEqual(meshes.map(\.name).sorted(), final.sorted(), detail)
                    let tag = try XCTUnwrap(back.objects.values.first { $0.name == "Tag" }, detail)
                    XCTAssertEqual(tag.parentID.flatMap { back.objects[$0]?.name }, final[4], detail)
                    XCTAssertEqual(back.skeletons.count, rigCount, detail)
                    for (name, skin) in skins {
                        try checkSkin(in: back, objectName: name, rigName: skin.rig,
                                      joints: joints, weights: skin.weights, context: detail)
                    }
                }
            }
        }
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
        let notes = file.notes + (try glb(doc)).notes
        XCTAssertFalse(notes.contains { $0.contains("bone") || $0.hasPrefix("The object “") })
    }
}
