import XCTest
import PolyCore
import PolyStorage

final class PropertyAnimationStorageTests: XCTestCase {
    func testStablePropertyPathsSurviveRenameAndReopen() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let path = AnimatedPath(id.rawValue, .locationX)
        let custom = CustomProperty(objectID: id, key: "Distance", value: 2.5)
        let clip = AnimationClip(name: "Action")
        doc.clips[clip.id] = clip
        doc.propertyAnimation = .init(curves: [
            .init(clipID: clip.id, target: custom.path, keys: [.init(tick: 42, value: .scalar(0.75))])
        ], drivers: [.init(target: path, expression: "d + sin(time)", variables: ["d": custom.path])], custom: [custom])
        doc.objects[id]?.name = "Renamed"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.7.0")
        XCTAssertTrue(written.manifest.requiredFeatures.contains("property-animation.v1"))
        let restored = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(restored.isReadOnly)
        XCTAssertEqual(restored.propertyAnimation, doc.propertyAnimation)
        XCTAssertEqual(restored.semanticHash(), doc.semanticHash())
        doc.propertyAnimation?.drivers[0].expression = "bad()"
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: file))
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.semanticHash(), restored.semanticHash())
    }
}

extension PropertyAnimationStorageTests {
    func testCheckpointRestoresLayeredCharacterAsFreshDocument() async throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let meshID = try XCTUnwrap(doc.objects[id]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(doc.meshes[meshID])
        doc.sculpts[meshID] = try MultiresSculpt(cage:mesh,levels:2)
        doc.grooms[id] = try .bind(to:mesh,count:24,length:0.08,radius:0.002)
        doc.sceneLayout = doc.editableSceneLayout()
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.rigAuthoring = RigAuthoring(lockedJoints:[rig.joints[1].id])
        doc.skeletons[rig.id] = rig
        var clip = AnimationClip(name:"Recovery")
        clip.action = ActionSettings(frameRate:try RationalRate(24_000,1001))
        doc.clips[clip.id] = clip
        doc.propertyAnimation = .init(drivers:[.init(target:.init(id.rawValue,.locationY),expression:"sin(time)")])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let manager = RecoveryManager(baseDirectory:folder)
        _ = try await manager.writeCheckpoint(for:doc,isUntitled:true)
        let candidates = try await manager.discoverRecoverableDocuments()
        let restored = try await manager.openRecoveredCopy(from: XCTUnwrap(candidates.first)).snapshot
        XCTAssertNotEqual(restored.documentID,doc.documentID)
        XCTAssertEqual(restored.generation,0)
        XCTAssertEqual(restored.grooms,doc.grooms)
        XCTAssertEqual(restored.sculpts,doc.sculpts)
        XCTAssertEqual(restored.sceneLayout,doc.sceneLayout)
        XCTAssertEqual(restored.propertyAnimation,doc.propertyAnimation)
        XCTAssertEqual(restored.clips,doc.clips)
        XCTAssertEqual(restored.skeletons,doc.skeletons)
    }
}

extension PropertyAnimationStorageTests {
    func testAProjectReopensAfterAnAnimatedObjectIsDeleted() throws {
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }).id
        let light = try XCTUnwrap(doc.objects.values.first { $0.kind.lightData != nil }).id
        var clip = AnimationClip(name: "Shot", tracks: [.init(target: .objectTranslation(box), keyframes: [.init(tick: 0, value: .vec3(.one))])])
        clip.action = .init(channels: [.init(trackID: clip.tracks[0].id, modifiers: [.stepped(ticks: 40)])],
                            markers: [.init(name: "Cut", tick: 0, camera: camera)])
        doc.clips = [clip.id: clip]
        let speed = CustomProperty(objectID: box, key: "Speed", value: 2)
        doc.propertyAnimation = .init(curves: [AnimatedPath(box.rawValue, .scaleX), .init(light.rawValue, .lightIntensity)].map {
            .init(clipID: clip.id, target: $0, keys: [.init(tick: 0, value: .scalar(1), interpolation: .cubicHermite, inTangent: [0.5], outTangent: [0.25])])
        }, drivers: [.init(target: .init(box.rawValue, .locationY), expression: "s", variables: ["s": speed.path])], custom: [speed])
        let made = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [box, camera], keepChildren: false), to: doc, selection: .init()).get().snapshot
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try PackageWriter().write(snapshot: made, to: file)
        let restored = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(restored.isReadOnly)
        XCTAssertEqual(restored.semanticHash(), made.semanticHash())
        XCTAssertEqual(restored.clips, made.clips)
        XCTAssertEqual(restored.propertyAnimation, .init(curves: [doc.propertyAnimation!.curves[1]]))
        XCTAssertEqual(restored.clips[clip.id]?.tracks, [])
        XCTAssertEqual(restored.clips[clip.id]?.action?.channels, [])
        XCTAssertEqual(restored.clips[clip.id]?.action?.markers.map(\.camera), [nil])
    }
}
