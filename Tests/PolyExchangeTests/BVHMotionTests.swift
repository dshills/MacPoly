import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import XCTest
import simd

final class BVHMotionTests: XCTestCase {
    typealias V = SIMD3<Double>
    let y = BVHCoordinates(up:.y,unit:.centimetres)
    let z = BVHCoordinates(up:.z,unit:.metres)
    let fixture = """
    HIERARCHY
    ROOT Hip
    {
        OFFSET 5 80 -12
        CHANNELS 6 Xposition Yposition Zposition Zrotation Xrotation Yrotation
        JOINT Hand
        {
            OFFSET 0 30 0
            CHANNELS 6 Zposition Xposition Yposition Xrotation Yrotation Zrotation
            End Site { OFFSET 10 0 0 }
        }
    }
    MOTION
    Frames: 3
    Frame Time: 0.04
    20 100 35 0 0 0 3 10 25 0 0 0
    21 100 35 90 0 0 3 10 25 0 0 90
    22 100 35 0 0 -90 3 20 25 90 20 0
    """

    func load(_ text:String, _ axes:BVHCoordinates? = nil) throws -> BVHImport {
        try BVHMotion.decode(Data(text.utf8),name:"Take",coordinates:axes ?? y)
    }

    func scene(_ take:BVHImport) throws -> DocumentSnapshot {
        let empty = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot:empty)
        XCTAssertTrue(history.commit(command:take.command(in:empty)).isCommitted)
        let doc = history.committedSnapshot
        XCTAssertEqual(doc.renderSettings.activeClipID,take.clip.id)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(),empty.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(),doc.semanticHash())
        return doc
    }

    func export(_ doc:DocumentSnapshot, _ axes:BVHCoordinates) throws -> BVHExport {
        try BVHMotion.encode(doc,skeletonID:XCTUnwrap(doc.skeletons.keys.first),
                             clipID:XCTUnwrap(doc.clips.keys.first),coordinates:axes)
    }

    func joints(_ doc:DocumentSnapshot, _ frame:Int) throws -> [String:simd_double4x4] {
        let packet = SceneEvaluator().evaluate(snapshot:doc,clipID:doc.renderSettings.activeClipID,frame:frame)
        XCTAssertFalse(packet.hasBlockingErrors)
        let matrices = try XCTUnwrap(packet.skeletons.first?.jointWorldMatrices)
        return try Dictionary(uniqueKeysWithValues: XCTUnwrap(doc.skeletons.values.first).joints.map {
            ($0.name,try XCTUnwrap(matrices[$0.id]))
        })
    }

    func assertPoint(_ point:SIMD4<Double>, _ target:V, file:StaticString = #filePath,line:UInt = #line) {
        XCTAssertLessThan(simd_distance(V(point.x,point.y,point.z),target),1e-9,file:file,line:line)
    }

    func testOrderAbsolutePositionsNonRootTranslationAndEndSite() throws {
        let take = try load(fixture)
        let doc = try scene(take)
        XCTAssertEqual(take.clip.tracks.map { $0.keyframes.count },[3,3,3,3])
        let p = try joints(doc,1)
        assertPoint(p["Hip"]![3],V(0.2,1,0.35))
        assertPoint(p["Hand"]![3],V(0.3,1.25,0.38))
        assertPoint(p["Hand"]! * SIMD4(0,0.1,0,1),V(0.4,1.25,0.38))
        let q = try joints(doc,2)
        assertPoint(q["Hand"]![3],V(-0.04,1.1,0.38))
        assertPoint(q["Hand"]! * SIMD4(0,0.1,0,1),V(-0.14,1.1,0.38))
    }

    func testRelativePositionProfileAndAxisConversion() throws {
        let relative = BVHCoordinates(up:.y,unit:.centimetres,positions:.relative)
        let doc = try scene(load(fixture,relative))
        let p = try joints(doc,1)
        assertPoint(p["Hip"]![3],V(0.25,1.8,0.23))
        assertPoint(p["Hand"]![3],V(0.35,2.35,0.26))
        let vertical = try scene(load(fixture,z))
        assertPoint(try joints(vertical,1)["Hip"]![3],V(20,35,-100))
        for coordinates in [y,z,relative,BVHCoordinates(up:.z,unit:.inches),BVHCoordinates(up:.y,unit:.millimetres)] {
            let file = try export(doc,coordinates)
            let restored = try scene(BVHMotion.decode(file.data,name:"Cycle",coordinates:coordinates))
            for f in 1...3 {
                let a = try joints(doc,f), b = try joints(restored,f)
                for name in ["Hip","Hand"] {
                    for i in 0...3 {
                        XCTAssertLessThan(simd_distance(a[name]![i],b[name]![i]),1e-8)
                    }
                }
            }
        }
    }

    func testRationalTimeAndShortTailDisclosure() throws {
        let text = fixture.replacingOccurrences(of:"0.04",with:"0.03336666666666667")
            .replacingOccurrences(of:"OFFSET 10 0 0",with:"OFFSET 0 0 0")
            .replacingOccurrences(of:"\n",with:"\r\n")
        let take = try load(text)
        XCTAssertEqual(take.clip.action?.frameRate,try RationalRate(30000,1001))
        XCTAssertTrue(take.notes.contains { $0.contains("Hand") && $0.contains("1 cm") })
        let file = try export(scene(take),y)
        let round = try BVHMotion.decode(file.data,name:"NTSC",coordinates:y)
        XCTAssertEqual(round.clip.tick(atFrame:3),take.clip.tick(atFrame:3))
    }

    func testBadInputCannotShiftFieldsAcrossFrames() {
        let faults = [("Frames: 3","Frames: 2"), ("Frames: 3","Frames: 500001"),
                      ("Frame Time: 0.04","Frame Time: 0"), ("0.04","nan"), ("0.04","0.00001"),
                      ("Yrotation","Xrotation"), ("Zrotation","Xscale"), ("Hip","Hand"),
                      ("Zposition","Xrotation"), ("Xposition","Xrotation"),
                      ("Hand","Space Here"), ("20 100","1e999 100"),
                      ("20 100","20\n100"), ("\n21 100"," 21 100"),
                      ("End Site { OFFSET 10 0 0 }",""), ("JOINT","ROOT"), ("OFFSET","offset")]
        for (old,new) in faults {
            XCTAssertThrowsError(try load(fixture.replacingOccurrences(of:old,with:new)),old+" → "+new)
        }
        XCTAssertThrowsError(try load(fixture+"\n0 0"))
        XCTAssertThrowsError(try load(String(fixture.dropLast(2))))
        XCTAssertThrowsError(try load(fixture.replacingOccurrences(of:"Hip",with:String(repeating:"A",count:500))))
        XCTAssertThrowsError(try BVHMotion.decode(Data([0xff]),name:"Bad",coordinates:y))
    }

    func testNoUnreportedKeysOrScaleLoss() throws {
        let capture = try load(fixture)
        let doc = try scene(capture)
        let id = capture.clip.id
        let rig = capture.skeleton.id
        let changes: [(inout DocumentSnapshot)->Void] = [
            { $0.clips[id]!.tracks[0].keyframes[1].tick += 1 },
            { $0.clips[id]!.endFrame -= 1 },
            { $0.clips[id]!.tracks[0].target = .objectTranslation(ObjectID()) },
            { $0.clips[id]!.tracks[1].keyframes[0].value = .vec3(.zero) },
            { $0.clips[id]!.tracks.append(capture.clip.tracks[0]) },
            { $0.clips[id]!.tracks[1].keyframes.removeAll() },
            { $0.skeletons[rig]!.joints[0].restLocalTransform.scale.x = 2 },
            { $0.skeletons[rig]!.joints[1].parentJointID = nil },
            { $0.skeletons[rig]!.joints[1].name = "Hip" },
            { $0.clips[id]!.action = ActionSettings(markers:[ActionMarker(name:"start",tick:0)]) }
        ]
        for change in changes {
            var altered = doc
            change(&altered)
            XCTAssertThrowsError(try export(altered,y))
        }
    }

    func testNativeSparseClipIncludesTerminalAndProtectsDestination() throws {
        let rig = SkeletonResource.makeTwoBoneRig()
        let keys = [2,5].map { f in
            Keyframe(tick:TimeClock.frameToTicks(frame:f,fps:24),
                     value:.quat(Quatd(axis:V(0,0,1),angleDegrees:f==2 ? 0 : 90)),interpolation:.linear)
        }
        let clip = AnimationClip(name:"First",fps:24,startFrame:2,endFrame:4,terminalKeyFrame:5,
                                 tracks:[AnimationTrack(target:.jointRotation(rig.id,rig.joints[0].id),keyframes:keys)])
        var doc = DocumentSnapshot.makeEmpty()
        doc.skeletons[rig.id] = rig
        doc.clips[clip.id] = clip
        let file = try export(doc,y)
        XCTAssertEqual(file.sampleCount,4)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        let url = dir.appendingPathComponent("capture.bvh")
        let sentinel = Data("Prior".utf8)
        try sentinel.write(to:url)
        XCTAssertThrowsError(try file.write(to:url))
        XCTAssertEqual(try Data(contentsOf:url),sentinel)
        try file.write(to:url,overwrite:true)
        let loaded = try scene(BVHMotion.read(url,coordinates:y))
        assertPoint(try joints(loaded,2)["Lower"]![3],V(-0.5,sqrt(3)/2,0))
        assertPoint(try joints(loaded,4)["Lower"]![3],V(-1,0,0))
    }
}
