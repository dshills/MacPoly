import PolyCore
@testable import PolyStorage
import XCTest

/// A figure that takes its bones along needs a newer reader. Armatures without a carrier are written as before.
final class CarriedRigStorageTests: XCTestCase {
    func testAMovedFigureComesBackAsItWas() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let made = try empty.characterCommand(.init(), name: "Hero", objectID: id, at: [1, 0, 0], turn: 30, moves: .init(moves: [.walk, .backFlip]))
        let spot = Transform(translation: [0.1, 0.2, 0.3], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 77), scale: SIMD3(repeating: 1.3))
        var doc = empty
        for command in [made.command, .setTransform(objectID: id, transform: spot)] { doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertTrue(written.manifest.requiredFeatures.contains("carried-rigs.v1"))
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.17.0")
        let read = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(read.skeletons, doc.skeletons)
        XCTAssertEqual(read.skeletons.values.first?.carrier?.objectID, id)
        XCTAssertEqual(read.skeletons.values.first?.carrier?.clipID, made.moves[0].clipID)
        XCTAssertTrue(written.manifest.requiredFeatures.contains("own-clips.v1"))
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        var old = written.manifest
        old.requiredFeatures.removeAll { $0 == "carried-rigs.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: old, snapshot: doc, limits: .default))
    }

    func testOtherArmaturesKeepTheirBytes() throws {
        var doc = DocumentSnapshot.makeEmpty(), rig = SkeletonResource.makeTwoBoneRig()
        let host = SceneObject(name: "Host", collectionID: doc.rootCollectionID, kind: .empty)
        doc.objects[host.id] = host
        doc.objectOrder = [host.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [host.id]
        doc.skeletons[rig.id] = rig
        let plain = try PackageCodec.encodeSkeleton(rig), hash = doc.semanticHash()
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("carrier"))
        XCTAssertFalse(try PackageFeature.requirements(for: doc, limits: .default).features.contains("carried-rigs.v1"))
        rig.carrier = RigCarrier(objectID: host.id)
        doc.skeletons[rig.id] = rig
        XCTAssertNotEqual(doc.semanticHash(), hash, "Undo and autosave have to notice a new carrier.")
        rig.carrier = nil
        XCTAssertEqual(try PackageCodec.encodeSkeleton(rig), plain)
    }
}
