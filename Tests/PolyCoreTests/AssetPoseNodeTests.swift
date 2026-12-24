@testable import PolyCore
import simd
import XCTest

/// Poses and geometry nodes change something that is already there.
final class AssetPoseNodeTests: XCTestCase {
    private func applied(_ command: DocumentCommand, to snapshot: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
    }

    @discardableResult
    private func add(_ name: String, to scene: inout DocumentSnapshot, at place: SIMD3<Double> = .zero) -> ObjectID {
        let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    // MARK: - Poses

    private func stage() throws -> (scene: DocumentSnapshot, rig: SkeletonResource, pose: UUID) {
        var scene = DocumentSnapshot.makeEmpty(name: "Stage"), rig = SkeletonResource.makeTwoBoneRig()
        rig.poseOverrides[rig.joints[1].id] = Transform(translation: [0, 1, 0], rotation: .init(axis: [0, 0, 1], angleDegrees: 80))
        let pose = try rig.capturePose(name: "Bent")
        rig.poseOverrides = [:]
        scene.skeletons[rig.id] = rig
        return (scene, rig, pose)
    }

    func testAPoseGoesOntoAnotherArmatureByName() throws {
        let stage = try stage(), other = SkeletonResource.makeTwoBoneRig()
        var room = DocumentSnapshot.makeEmpty(name: "Room")
        room.skeletons[other.id] = other
        let marked = try applied(AssetMark.set(AssetMark(target: .pose(stage.pose)), in: stage.scene), to: stage.scene)
        XCTAssertEqual(marked.assetName(.pose(stage.pose)), "Bent")

        let made = try AssetImport(.pose(stage.pose), from: marked, path: "Stage.macpoly", method: .link, into: room, skeleton: other.id)
        let after = try applied(made.command, to: room), turned = try XCTUnwrap(after.skeletons[other.id]?.poseOverrides[other.joints[1].id])
        XCTAssertLessThan(turned.rotation.angularDistanceRadians(to: .init(axis: [0, 0, 1], angleDegrees: 80)), 1e-9)
        XCTAssertTrue(after.libraryLinks.isEmpty)
        XCTAssertEqual(after.skeletons.count, 1)

        // Its picture shows the pose. The project keeps its own.
        let extract = try AssetExtract(.pose(stage.pose), from: marked)
        XCTAssertNil(extract.root)
        XCTAssertNotNil(extract.snapshot.skeletons[stage.rig.id]?.poseOverrides[stage.rig.joints[1].id])
        XCTAssertTrue(marked.skeletons[stage.rig.id]!.poseOverrides.isEmpty)

        // Without an armature, or with foreign bones, nothing happens.
        XCTAssertThrowsError(try AssetImport(.pose(stage.pose), from: marked, path: "", method: .reuse, into: room)) {
            XCTAssertTrue($0.localizedDescription.contains("Choose a character"), $0.localizedDescription)
        }
        var strange = other
        for i in strange.joints.indices { strange.joints[i].name = "Tentacle \(i)" }
        room.skeletons[other.id] = strange
        XCTAssertThrowsError(try AssetImport(.pose(stage.pose), from: marked, path: "", method: .reuse, into: room, skeleton: other.id)) {
            XCTAssertTrue($0.localizedDescription.contains("no bones named"), $0.localizedDescription)
        }
    }

    func testAMarkLeavesWithItsPose() throws {
        let stage = try stage()
        let marked = try applied(AssetMark.set(AssetMark(target: .pose(stage.pose)), in: stage.scene), to: stage.scene)
        var rig = stage.rig
        rig.rigAuthoring?.poses = []
        XCTAssertTrue(try applied(.updateSkeleton(skeleton: rig), to: marked).assets.isEmpty)
    }

    // MARK: - Geometry nodes

    private func graph(reading id: ObjectID?) -> GeometryNodeGraph {
        let output = GeometryNode(name: "Output", kind: .groupOutput)
        let first = id.map { GeometryNode(name: "Reader", kind: .objectInfo, parameters: ["object": .string($0.uuidString)]) } ?? GeometryNode(name: "Input", kind: .groupInput)
        return GeometryNodeGraph(name: "Pattern", nodes: [first, output],
                                 links: [NodeLink(fromNodeID: first.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
    }

    func testNodesBringWhatTheyReadAndNothingElse() throws {
        var shop = DocumentSnapshot.makeEmpty(name: "Shop")
        let wall = add("Wall", to: &shop, at: SIMD3(5, 0, 0)), brick = add("Brick", to: &shop, at: SIMD3(5, 3, 0))
        let nodes = graph(reading: brick)
        shop = try applied(.setGeometryGraph(objectID: wall, graph: nodes), to: shop)
        shop = try applied(AssetMark.set(AssetMark(target: .nodes(nodes.id)), in: shop), to: shop)
        XCTAssertEqual(shop.assetName(.nodes(nodes.id)), "Pattern")

        var room = DocumentSnapshot.makeEmpty(name: "Room")
        let fence = add("Fence", to: &room, at: SIMD3(-2, 0, 1))
        let made = try AssetImport(.nodes(nodes.id), from: shop, path: "Shop.macpoly", method: .reuse, into: room, slot: .init(objectID: fence, index: 0))
        let after = try applied(made.command, to: room)
        let used = try XCTUnwrap(after.objects[fence]?.kind.meshData?.geometryGraph)
        let read = try XCTUnwrap(used.referencedObjects.first)
        XCTAssertEqual(after.objects[read]?.name, "Brick")
        XCTAssertNotEqual(read, brick)
        let place = after.worldMatrix(objectID: read).columns.3
        XCTAssertLessThan(simd_distance(SIMD3(place.x, place.y, place.z), SIMD3(-2, 3, 1)), 1e-9, "It keeps its place around the object.")
        XCTAssertNil(after.objects.values.first { $0.name.hasPrefix("Wall") })
        XCTAssertEqual(after.meshes.count, 2)
        XCTAssertTrue(after.libraryLinks.isEmpty)
        try after.validateLibraryClosure()

        let history = TransactionHistory(initialSnapshot: room)
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), room.semanticHash(), "One undo step.")
    }

    func testPlainNodesComeAloneAndCirclesAreRefused() throws {
        var shop = DocumentSnapshot.makeEmpty(name: "Shop"), room = DocumentSnapshot.makeEmpty(name: "Room")
        let wall = add("Wall", to: &shop), brick = add("Brick", to: &shop), fence = add("Fence", to: &room)
        let plain = graph(reading: nil)
        shop = try applied(.setGeometryGraph(objectID: wall, graph: plain), to: shop)
        let made = try AssetImport(.nodes(plain.id), from: shop, path: "", method: .link, into: room, slot: .init(objectID: fence, index: 0))
        let after = try applied(made.command, to: room)
        XCTAssertEqual(after.objects.count, 1)
        XCTAssertEqual(after.objects[fence]?.kind.meshData?.geometryGraph, plain)
        XCTAssertEqual(made.notes, ["Geometry nodes always come in as a copy."])

        let reader = graph(reading: brick)
        shop = try applied(.setGeometryGraph(objectID: wall, graph: reader), to: shop)
        XCTAssertThrowsError(try AssetImport(.nodes(reader.id), from: shop, path: "", method: .reuse, into: shop, slot: .init(objectID: brick, index: 0))) {
            XCTAssertTrue($0.localizedDescription.contains("circle"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try AssetImport(.nodes(reader.id), from: shop, path: "", method: .reuse, into: room)) {
            XCTAssertTrue($0.localizedDescription.contains("Choose an object"), $0.localizedDescription)
        }
    }
}
