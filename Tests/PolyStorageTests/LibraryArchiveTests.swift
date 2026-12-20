import XCTest
import PolyCore
import PolyStorage
import simd

final class LibraryArchiveTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:url) }
        return url
    }

    func testGenerationIdentityAndArchiveClosure() throws {
        let root = try temp()
        let source = root.appending(path:"Source.macpoly")
        let destination = DocumentSnapshot.makeEmpty()
        _ = try PackageWriter().write(snapshot:.makeDefault(),to:source)
        let review = try LibraryReview(url:source,mode:.link,destination:destination)
        let shot = try DocumentReducer.apply(command:review.command(),to:destination,selection:.init()).get().snapshot
        let id = shot.libraryLinks[0].id
        let archive = root.appending(path:"Bundle")
        try LibraryArchive.archive(shot,sources:[id:source],to:archive)
        var changed = review.assets
        changed.name = "Changed upstream"
        _ = try PackageWriter().write(snapshot:changed,to:source)
        XCTAssertThrowsError(try review.command())
        XCTAssertThrowsError(try LibraryArchive.archive(shot,sources:[id:source],to:root.appending(path:"Stale")))
        let moved = root.appending(path:"Moved")
        try FileManager.default.moveItem(at:archive,to:moved)
        try FileManager.default.removeItem(at:source)
        let packed = try LibraryArchive.verify(at:moved)
        XCTAssertTrue(packed.libraryLinks[0].packed)
        XCTAssertThrowsError(try LibraryArchive.locate(packed.libraryLinks[0],relativeTo:nil))
        let editable = root.appending(path:"Editable.macpoly")
        let unpacked = try LibraryArchive.unpack(at:moved,to:editable)
        let relative = try LibraryArchive.locate(unpacked.libraryLinks[0],relativeTo:editable)
        XCTAssertEqual(try LibraryArchive.read(relative).documentID,review.assets.documentID)
        XCTAssertThrowsError(try LibraryArchive.pack(packed,to:editable))
        try FileManager.default.removeItem(at:relative)
        XCTAssertThrowsError(try LibraryArchive.verify(at:moved))
        XCTAssertNoThrow(try LibraryArchive.read(moved.appending(path:"Shot.macpoly")))
    }

    func testRepeatedSavesPreserveSkinWeightBitsAndDigest() throws {
        let root = try temp()
        var source = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig()
        source.skeletons[rig.id] = rig
        let mesh = MeshHandle.cube()
        let binding = MeshSkinBinding.computeAutomaticWeights(mesh:mesh,meshWorldMatrix:matrix_identity_double4x4,skeleton:rig)
        let data = MeshObjectData(meshID:mesh.meshID,skinBinding:binding)
        let object = SceneObject(name:"Proxy",collectionID:source.rootCollectionID,kind:.mesh(data))
        source = try DocumentReducer.apply(command:.addObject(object:object,mesh:mesh,meshName:"Proxy"),
                                           to:source,selection:.init()).get().snapshot
        let hash = source.semanticHash()
        for index in 0..<4 {
            source = try LibraryArchive.pack(source,to:root.appending(path:"Rig-\(index).macpoly"))
            XCTAssertEqual(source.objects[object.id]?.kind.meshData?.skinBinding,binding)
            XCTAssertEqual(source.semanticHash(),hash)
        }
    }
}
