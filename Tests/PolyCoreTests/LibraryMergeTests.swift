import XCTest
import simd
@testable import PolyCore

final class LibraryMergeTests: XCTestCase {
    func testLibraryTransitionsDoNotInlineSnapshotsInEveryCommand() {
        XCTAssertLessThan(MemoryLayout<DocumentCommand>.stride, MemoryLayout<LibraryTransition>.stride)
    }

    private func applied(_ command: DocumentCommand,to snapshot: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command:command,to:snapshot,selection:.init()).get().snapshot
    }

    private func transfer(_ mode: LibraryImport,_ source: DocumentSnapshot,_ destination: DocumentSnapshot,
                          choices: [String:LibraryResolution] = [:]) throws -> LibraryPlan {
        try LibraryService.prepare(mode,source:source,path:"Library.macpoly",destination:destination,resolutions:choices)
    }

    private func imported(_ source: DocumentSnapshot,into destination: DocumentSnapshot = .makeEmpty()) throws -> DocumentSnapshot {
        try applied(transfer(.link,source,destination).command(),to:destination)
    }

    func testIndependentAndOverlappingOverridesAndUndo() throws {
        var source = DocumentSnapshot.makeEmpty()
        let material = MaterialResource(name:"Anodized",metallicFactor:0.2,roughnessFactor:0.25)
        source.materials[material.id] = material
        var shot = try imported(source)
        let link = try XCTUnwrap(shot.libraryLinks.first)
        let id = link.localID(material.id)
        shot.materials[id]?.roughnessFactor = 0.85
        source.materials[material.id]?.metallicFactor = 0.7
        let update = LibraryImport.resync(link.id)
        let first = try transfer(update,source,shot)
        XCTAssertTrue(first.conflicts.isEmpty)
        shot = try applied(first.command(),to:shot)
        XCTAssertEqual(shot.materials[id]?.metallicFactor,0.7)
        XCTAssertEqual(shot.materials[id]?.roughnessFactor,0.85)
        source.materials[material.id]?.roughnessFactor = 0.16
        let blocked = try transfer(update,source,shot)
        XCTAssertThrowsError(try blocked.command())
        let conflict = try XCTUnwrap(blocked.conflicts.first)
        XCTAssertEqual(conflict.field,"roughnessFactor")
        let accepted = try transfer(update,source,shot,choices:[conflict.id:.upstream])
        let history = TransactionHistory(initialSnapshot:shot)
        XCTAssertTrue(try history.commit(command:accepted.command()).isCommitted)
        XCTAssertEqual(history.currentSnapshot.materials[id]?.roughnessFactor,0.16)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),shot.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.materials[id]?.roughnessFactor,0.16)
        let retained = try applied(transfer(update,source,shot,choices:[conflict.id:.local]).command(),to:shot)
        XCTAssertEqual(retained.materials[id]?.roughnessFactor,0.85)
        XCTAssertTrue(try transfer(update,source,retained).conflicts.isEmpty)
        source.materials[material.id]?.roughnessFactor = 0.1
        XCTAssertThrowsError(try transfer(update,source,shot,choices:[conflict.id:.local]).command())
    }

    func testRemovedMaterialWithLocalConsumersRequiresExplicitRepair() throws {
        var source = DocumentSnapshot.makeEmpty()
        let material = MaterialResource(name:"Fabric")
        source.materials[material.id] = material
        var shot = try imported(source)
        let link = shot.libraryLinks[0]
        let mesh = MeshHandle.cube()
        let data = MeshObjectData(meshID:mesh.meshID,materialSlots:[link.localID(material.id)])
        let prop = SceneObject(name:"Chair",collectionID:shot.rootCollectionID,kind:.mesh(data))
        shot = try applied(.addObject(object:prop,mesh:mesh,meshName:"Seat"),to:shot)
        source.materials.removeAll()
        let update = LibraryImport.resync(link.id)
        let conflict = try XCTUnwrap(transfer(update,source,shot).conflicts.first)
        XCTAssertThrowsError(try transfer(update,source,shot,choices:[conflict.id:.upstream]).command())
        let retained = try applied(transfer(update,source,shot,choices:[conflict.id:.local]).command(),to:shot)
        XCTAssertEqual(retained.materials[link.localID(material.id)]?.name,"Fabric")
        XCTAssertTrue(try transfer(update,source,retained).conflicts.isEmpty)
    }

    func testLinkedSceneRemapsHierarchyDriversAndGeometryGraph() throws {
        var source = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let data = MeshObjectData(meshID:mesh.meshID,geometryGraph:.makeNoiseDisplacePreset())
        let prop = SceneObject(name:"Terrain",collectionID:source.rootCollectionID,kind:.mesh(data))
        source = try applied(.addObject(object:prop,mesh:mesh,meshName:"Terrain"),to:source)
        source.sceneLayout = source.editableSceneLayout()
        let path = AnimatedPath(prop.id.rawValue,.locationZ)
        source.propertyAnimation = .init(drivers:[PropertyDriver(target:path,expression:"sin(time)")])
        var shot = try imported(source)
        let link = shot.libraryLinks[0]
        let id = link.localID(prop.id)
        XCTAssertEqual(shot.propertyAnimation?.drivers.first?.target.owner,id.rawValue)
        XCTAssertEqual(shot.objects[id]?.collectionID,link.localID(source.rootCollectionID))
        XCTAssertEqual(shot.objects[id]?.kind.meshData?.meshID,link.localID(mesh.meshID))
        XCTAssertEqual(shot.sceneLayout?.scenes.count,2)
        XCTAssertNoThrow(try transfer(.resync(link.id),source,shot).command())
        let pristine = shot
        var local = try XCTUnwrap(shot.objects[id]?.kind.meshData)
        local.geometryGraph = .makeScatterPreset()
        shot.objects[id]?.kind = .mesh(local)
        var incoming = data
        incoming.geometryGraph = nil
        source.objects[prop.id]?.kind = .mesh(incoming)
        let removed = try transfer(.resync(link.id),source,pristine)
        XCTAssertEqual(removed.conflicts.map(\.reason),["Graph nodes removed upstream"])
        XCTAssertThrowsError(try removed.command())
        let plan = try transfer(.resync(link.id),source,shot)
        XCTAssertEqual(plan.conflicts.map(\.field),["data"])
        XCTAssertThrowsError(try plan.command())
    }

    func testReorderedSkeletonCannotSilentlyReassignWeights() throws {
        var source = DocumentSnapshot.makeEmpty()
        var skeleton = SkeletonResource.makeTwoBoneRig()
        skeleton.joints[2].parentJointID = skeleton.joints[0].id
        source.skeletons[skeleton.id] = skeleton
        let mesh = MeshHandle.cube()
        let skin = MeshSkinBinding.computeAutomaticWeights(mesh:mesh,meshWorldMatrix:matrix_identity_double4x4,skeleton:skeleton)
        let data = MeshObjectData(meshID:mesh.meshID,skinBinding:skin)
        let obj = SceneObject(name:"Rig",collectionID:source.rootCollectionID,kind:.mesh(data))
        source = try applied(.addObject(object:obj,mesh:mesh,meshName:"Rig"),to:source)
        let shot = try imported(source)
        source.skeletons[skeleton.id]?.joints.swapAt(1,2)
        XCTAssertNoThrow(try source.validateLibraryClosure())
        XCTAssertThrowsError(try transfer(.resync(shot.libraryLinks[0].id),source,shot).command())
    }

    func testDeduplicationMakeLocalPinAndStaleReview() throws {
        var source = DocumentSnapshot.makeEmpty()
        let shot = try imported(source)
        let id = shot.libraryLinks[0].id
        XCTAssertThrowsError(try imported(source,into:shot))
        XCTAssertThrowsError(try imported(source,into:source))
        let copy = try applied(transfer(.append,source,shot).command(),to:shot)
        XCTAssertEqual(copy.collections.count,3)
        XCTAssertEqual(copy.libraryLinks.count,1)
        let local = try LibraryService.makeLocal(id,in:shot)
        let pinned = try applied(LibraryService.pin(id,enabled:true,in:shot),to:shot)
        XCTAssertThrowsError(try applied(local,to:pinned))
        source.generation += 1
        XCTAssertThrowsError(try transfer(.resync(id),source,pinned))
        let detached = try applied(local,to:shot)
        XCTAssertTrue(detached.libraryLinks.isEmpty)
        XCTAssertEqual(detached.collections,shot.collections)
        var forged = shot
        let record = forged.libraryLinks[0].records[0]
        forged.libraryLinks[0].records = [.init(remoteID:record.remoteID,kind:record.kind,
                                                localID:UUID(),fields:record.fields)]
        XCTAssertThrowsError(try forged.validateLibraryClosure())
    }
}
