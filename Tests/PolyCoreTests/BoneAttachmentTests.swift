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
        XCTAssertThrowsError(try run(.deleteObjects(objectIDs: [hero], keepChildren: false)).get()) { XCTAssertTrue($0.localizedDescription.contains("“Sword”")) }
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
