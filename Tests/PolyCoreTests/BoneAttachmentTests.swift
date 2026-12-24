import XCTest
import simd
@testable import PolyCore

final class BoneAttachmentTests: XCTestCase {
    private func scene() -> (doc: DocumentSnapshot, hero: ObjectID, sword: ObjectID, rig: SkeletonResource) {
        var doc = DocumentSnapshot.makeEmpty()
        var rig = SkeletonResource(name: "Rig", joints: [JointNode(name: "Hand")])
        rig.recomputeInverseBindMatrices()
        let mesh = MeshHandle.cube(size: .one), meshID = mesh.meshID
        let hero = SceneObject(name: "Hero", collectionID: doc.rootCollectionID, kind: .mesh(MeshObjectData(meshID: meshID, skinBinding: MeshSkinBinding(skeletonID: rig.id))))
        let link = BoneLink(skeletonID: rig.id, jointID: rig.joints[0].id, characterID: hero.id)
        let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: Transform(translation: [1, 2, 3]), kind: .mesh(MeshObjectData(meshID: meshID)),
                                constraints: [.init(name: "Hand", kind: .attachToBone(.init(bone: link)))])
        doc.meshes[meshID] = mesh
        doc.skeletons[rig.id] = rig
        doc.objects = [hero.id: hero, sword.id: sword]
        doc.objectOrder = [hero.id, sword.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        return (doc, hero.id, sword.id, rig)
    }

    func testReducerRefusesDanglingLinksAndUnknownObjects() throws {
        let (doc, hero, sword, rig) = scene()
        XCTAssertNoThrow(try doc.validateBoneAttachments())
        func run(_ command: DocumentCommand) -> Result<Void, PolyCoreError> {
            DocumentReducer.apply(command: command, to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).map { _ in }
        }
        XCTAssertThrowsError(try run(.deleteObjects(objectIDs: [hero], keepChildren: false)).get()) { XCTAssertTrue($0.localizedDescription.contains("‘Sword’")) }
        XCTAssertThrowsError(try run(.updateSkeleton(skeleton: SkeletonResource(id: rig.id, name: rig.name))).get())
        XCTAssertNoThrow(try run(.deleteObjects(objectIDs: [sword], keepChildren: false)).get())
        XCTAssertNoThrow(try run(.deleteObjects(objectIDs: [hero, sword], keepChildren: false)).get())
        var change = BoneAttachmentChange(label: "Attach to Bone", placements: [.init(doc.objects[sword]!)], in: doc)
        change.placements[0].constraints.append(.init(name: "Self", kind: .attachToBone(.init(bone: .init(skeletonID: rig.id, jointID: rig.joints[0].id, characterID: sword)))))
        XCTAssertThrowsError(try run(.changeAttachments(change)).get())
        change = BoneAttachmentChange(label: "Attach to Bone", placements: [.init(doc.objects[sword]!)], in: doc)
        change.influence = [PropertyCurve(clipID: ClipID(), target: AnimatedPath(hero.rawValue, .constraintInfluence, element: UUID()), keys: [])]
        XCTAssertThrowsError(try run(.changeAttachments(change)).get(), "Only its own objects.")
    }

    private func skin(_ name: String, _ rig: SkeletonResource, on bone: BoneLink? = nil, in doc: inout DocumentSnapshot) throws -> ObjectID {
        let mesh = try XCTUnwrap(doc.meshes.keys.first)
        let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh, skinBinding: MeshSkinBinding(skeletonID: rig.id))),
                                 constraints: bone.map { [.init(name: "Bone", kind: .attachToBone(.init(bone: $0)))] } ?? [])
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    /// A pose shows the characters on its armature. What they hold on to outside of it stays behind.
    func testAPoseAssetLetsGoOfOtherCharacters() throws {
        var (doc, hero, sword, rig) = scene()
        rig.poseOverrides[rig.joints[0].id] = Transform(translation: [0, 1, 0])
        let pose = try rig.capturePose(name: "Ride")
        doc.skeletons[rig.id] = rig
        var other = SkeletonResource(name: "Horse Rig", joints: [JointNode(name: "Saddle")])
        other.recomputeInverseBindMatrices()
        doc.skeletons[other.id] = other
        let horse = try skin("Horse", other, in: &doc)
        doc.objects[hero]?.constraints = [.init(name: "Saddle", kind: .attachToBone(.init(bone: .init(skeletonID: other.id, jointID: other.joints[0].id, characterID: horse))))]
        let helmet = try skin("Helmet", rig, on: .init(skeletonID: rig.id, jointID: rig.joints[0].id, characterID: hero), in: &doc)
        let shown = try AssetExtract(.pose(pose), from: doc).snapshot
        let figures = Set(shown.objects.values.filter { $0.kind.meshData != nil }.map(\.id))
        XCTAssertEqual(figures, [hero, helmet], "Neither the horse nor the sword “\(sword)” wears the armature.")
        // Two figures share an empty, which the picture does not show.
        let rest = shown.objects.values.filter { !figures.contains($0.id) }
        XCTAssertEqual(rest.map(\.kind), [.empty])
        XCTAssertEqual(shown.objects[hero]?.followsBone, false)
        XCTAssertEqual(shown.objects[helmet]?.followsBone, true)
        XCTAssertEqual(Set(shown.skeletons.keys), [rig.id])
        XCTAssertNoThrow(try shown.validateBoneAttachments())
    }

    /// The object that wears the nodes is only a stand-in. What the nodes read arrives without it.
    func testNodesAssetBringsAHeldObjectWithoutTheCharacter() throws {
        let (doc, hero, sword, _) = scene()
        let read = GeometryNode(name: "Reader", kind: .objectInfo, parameters: ["object": .string(sword.uuidString)]), output = GeometryNode(name: "Output", kind: .groupOutput)
        let graph = GeometryNodeGraph(name: "Pattern", nodes: [read, output], links: [NodeLink(fromNodeID: read.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
        // First the character that holds the sword wears the nodes, then a wall that has nothing to do with either.
        for onHero in [true, false] {
            var shop = doc
            let mesh = try XCTUnwrap(shop.meshes.keys.first), wall = SceneObject(name: "Wall", collectionID: shop.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh)))
            shop.objects[wall.id] = wall
            shop.objectOrder.append(wall.id)
            shop.collections[shop.rootCollectionID]?.objectIDs.append(wall.id)
            let host = onHero ? hero : wall.id
            guard var data = shop.objects[host]?.kind.meshData else { return XCTFail("No mesh") }
            data.geometryGraph = graph
            shop.objects[host]?.kind = .mesh(data)
            var room = DocumentSnapshot.makeEmpty(name: "Room")
            let own = MeshHandle.cube(), fence = SceneObject(name: "Fence", collectionID: room.rootCollectionID, kind: .mesh(MeshObjectData(meshID: own.meshID)))
            room.meshes[own.meshID] = own
            room.objects[fence.id] = fence
            room.objectOrder = [fence.id]
            room.collections[room.rootCollectionID]?.objectIDs = [fence.id]
            let brought = try AssetImport(.nodes(graph.id), from: shop, path: "", method: .reuse, into: room, slot: .init(objectID: fence.id, index: 0))
            let after = try DocumentReducer.apply(command: brought.command, to: room, selection: .init()).get().snapshot
            XCTAssertTrue(after.objects.values.contains { $0.name == "Sword" }, "\(onHero)")
            XCTAssertFalse(after.objects.values.contains { $0.name == "Hero" || $0.name == "Wall" }, "\(onHero)")
            XCTAssertFalse(after.usesBoneAttachments)
            XCTAssertTrue(after.skeletons.isEmpty)
            XCTAssertTrue(brought.notes.contains { $0.contains("“Sword” comes without its character") }, "\(brought.notes)")
        }
    }

    func testAssetsWithAndWithoutTheirCharacter() throws {
        let (doc, _, sword, _) = scene()
        let alone = try AssetExtract(AssetTarget(kind: .object, id: sword.rawValue), from: doc)
        XCTAssertFalse(alone.snapshot.usesBoneAttachments)
        XCTAssertTrue(alone.snapshot.skeletons.isEmpty)
        XCTAssertTrue(alone.notes.contains { $0.contains("without its character") })
        XCTAssertNoThrow(try alone.snapshot.validateLibraryClosure())
        var set = doc
        let box = CollectionNode(name: "Knight", parentID: doc.rootCollectionID, objectIDs: doc.objectOrder)
        set.collections[box.id] = box
        set.collections[doc.rootCollectionID]?.objectIDs = []
        set.collections[doc.rootCollectionID]?.childCollectionIDs.append(box.id)
        for id in doc.objectOrder { set.objects[id]?.collectionID = box.id }
        let both = try AssetExtract(AssetTarget(kind: .collection, id: box.id.rawValue), from: set)
        XCTAssertTrue(both.snapshot.usesBoneAttachments)
        XCTAssertNoThrow(try both.snapshot.validateBoneAttachments())
        XCTAssertTrue(both.notes.isEmpty)
    }
}
