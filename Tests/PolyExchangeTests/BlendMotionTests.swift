import Foundation
import simd
import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class BlendMotionTests: XCTestCase {
    func testAxisAngleRetainsATurnAndRejectsMovingAxis() throws {
        var budget = 1000
        func keys(_ axis:Int) throws -> [Keyframe] {
            let lane = BlendCurve(path:"rotation_axis_angle",axis:axis,
                                  keys:[.init(1,0,.linear),.init(25,2 * .pi,.linear)])
            return try BlendRecord.rotations(lanes:[lane],fps:24,rest:[0,0,1,0],order:-1,budget:&budget) { $0 }
        }
        let result = try keys(0)
        XCTAssertGreaterThan(result.count, 4)
        guard case .quat(let q) = result[result.count/2].value else { return XCTFail() }
        XCTAssertEqual(abs(q.y),1,accuracy:1e-6)
        XCTAssertThrowsError(try keys(1))
    }

    func testStaggeredEulerKeepsKeysAndHoldsOutsideEachLane() throws {
        var budget = 100_000
        let x = BlendCurve(path:"rotation_euler", axis:0, keys:[.init(3,0.2,.linear), .init(9,0.5,.linear)])
        let y = BlendCurve(path:"rotation_euler", axis:1, keys:[.init(1,0.0,.linear), .init(6,0.4,.linear), .init(11,0.8,.linear)])
        let keys = try BlendRecord.rotations(lanes:[x,y],fps:24,rest:.zero,order:1,budget:&budget) { $0 }
        for frame in [1.0,3,6,9,11] {
            let key = try XCTUnwrap(keys.first { $0.tick == TimeClock.secondsToTicks(frame/24) })
            guard case .quat(let q) = key.value else { return XCTFail() }
            let expected = try BlendRecord.angularRotation(order:1,values:[x.value(at:frame),y.value(at:frame),0,0])
            XCTAssertLessThan(q.angularDistanceRadians(to:expected),1e-6)
        }
        var jumps = x
        jumps.keys[0].mode = .step
        XCTAssertThrowsError(try BlendRecord.rotations(lanes:[jumps,y],fps:24,rest:.zero,budget:&budget) { $0 })
        budget = 4
        XCTAssertThrowsError(try BlendRecord.rotations(lanes:[x,y],fps:24,rest:.zero,budget:&budget) { $0 })
    }

    private func source() -> (DocumentSnapshot,AnimationClip) {
        var doc = DocumentSnapshot.makeEmpty(name:"Swing")
        let collection = doc.rootCollectionID
        let parent = SceneObject(name:"Parent",collectionID:collection,kind:.empty)
        let child = SceneObject(name:"Child",collectionID:collection,parentID:parent.id,
                                transform:.init(translation:[0,-2,0]),kind:.empty)
        let camera = SceneObject(name:"Lens",collectionID:collection,parentID:child.id,
                                 kind:.camera(CameraData(projection:.perspective(focalLengthMM:36))))
        for object in [child,camera,parent] {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[collection]?.objectIDs.append(object.id)
        }
        var c = AnimationClip(name:"Swing",fps:30,startFrame:0,endFrame:30)
        let a = Quatd.fromEulerXYZDegrees([10,20,-45]), b = Quatd.fromEulerXYZDegrees([-5,30,42])
        let rotation = [Keyframe(tick:0,value:.quat(a)),Keyframe(tick:c.endTick,value:.quat(b.negated))]
        let movement = [
            Keyframe(tick:0,value:.vec3([0,-2,0]),interpolation:.cubicHermite,outTangent:[0,-1,0.25]),
            Keyframe(tick:c.endTick,value:.vec3([0,-3,0.25]),inTangent:[0,0,0])]
        let scale = [
            Keyframe(tick:0,value:.vec3([1,1,1]),interpolation:.step),
            Keyframe(tick:c.tick(atFrame:12),value:.vec3([1,2,1])),
            Keyframe(tick:c.endTick,value:.vec3([1,1,1]))]
        c.tracks = [.init(target:.objectRotation(parent.id),keyframes:rotation),
                    .init(target:.objectTranslation(child.id),keyframes:movement),
                    .init(target:.objectScale(child.id),keyframes:scale),
                    .init(target:.objectRotation(camera.id),keyframes:rotation)]
        doc.clips[c.id] = c
        doc.renderSettings.activeClipID = c.id
        return (doc,c)
    }

    private func convert(_ bytes:Data) throws -> DocumentSnapshot {
        let project = try BlendProject(source:URL(fileURLWithPath:"Swing.blend"),data:bytes)
        return try project.convert(acceptLosses:true)
    }

    private func stretch(_ original:Data, old:Int, new:Int, start:Int = 4, rate:Double? = nil,
                         fpsBase:Double = 1) throws -> BlendProject {
        let archive = try BlendArchive(original)
        let render = try XCTUnwrap(archive.sceneList()).active.nested("r")
        var data = original
        for (name,value) in [("framapto",old),("images",new),("sfra",start)] {
            var bytes = Data()
            bytes.blendInt(value,4)
            let offset = try render.field(name,size:4)
            data.replaceSubrange(offset..<(offset+4),with:bytes)
        }
        for (name,value) in [("framelen",rate ?? Double(old)/Double(new)),("frs_sec_base",fpsBase)] {
            var bytes = Data()
            try bytes.blendFloat(value)
            let offset = try render.field(name,size:4)
            data.replaceSubrange(offset..<(offset+4),with:bytes)
        }
        return try BlendProject(source:URL(fileURLWithPath:"Stretch.blend"),data:data)
    }

    func testSceneTimeStretchPreservesDisplayRangeAndFractionalWorldMotion() throws {
        var (doc,clip) = source()
        let lens = try XCTUnwrap(doc.objects.values.first { $0.name == "Lens" }?.id)
        clip.tracks.append(.init(target:.cameraFocalLength(lens),keyframes:[
            .init(tick:0,value:.scalar(24)),.init(tick:clip.endTick,value:.scalar(54))]))
        doc.clips[clip.id] = clip
        let bytes = try BlendWriter(plan:.init(doc)).encode()
        let original = try convert(bytes)
        for (old,new) in [(50,50),(100,200),(200,100)] {
            let project = try stretch(bytes,old:old,new:new)
            XCTAssertEqual(project.inventory.conversionLosses.contains { $0.contains("Time Stretching") },old != new)
            let copy = try project.convert(acceptLosses:true)
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            let clock = try XCTUnwrap(copy.clips[active])
            XCTAssertEqual([clock.startFrame,clock.endFrame,clock.fps],[4,30,30])
            func evaluate(_ input:DocumentSnapshot,_ frame:Double) throws -> ([String:simd_double4x4],Double) {
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:input,clipID:input.renderSettings.activeClipID,
                    tick:TimeClock.secondsToTicks(frame/30))
                XCTAssertFalse(result.hasErrors)
                let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:input,pose:result.pose)
                let camera = try XCTUnwrap(input.objects.values.first { $0.name == "Lens" }?.id)
                let matrices = try Dictionary(uniqueKeysWithValues:input.objects.values.map { ($0.name,try XCTUnwrap(world[$0.id])) })
                return (matrices,try XCTUnwrap(result.pose.cameraFocalLengths[camera]))
            }
            for frame in [4.0,5.75,6,7.25,11.875,12,12.125,14.5] {
                let expected = try evaluate(original,frame*Double(old)/Double(new))
                let actual = try evaluate(copy,frame)
                XCTAssertEqual(actual.1,expected.1,accuracy:1e-5)
                for (name,matrix) in expected.0 {
                    let value = try XCTUnwrap(actual.0[name])
                    for i in 0..<4 { XCTAssertLessThan(simd_distance(value[i],matrix[i]),1e-5,"\(name) at \(frame)") }
                }
            }
        }
    }

    func testStretchedNothingUsesDisplayBoundsAndKeepsActionLocalTime() throws {
        let bytes = try BlendWriter(plan:.init(source().0)).encode()
        let curve = BlendCurve(path:"location",axis:0,keys:[
            .init(1,1,.linear),.init(3,3,.linear),.init(7,7,.linear),.init(9,9,.linear)])
        let cases: [(old:Int,start:Double,scale:Double,first:Double,last:Double)] = [
            (50,3.5,1.5,7,79), (200,5,1,2.5,14.5), (150,6,1.5,4,28)
        ]
        for c in cases {
            let project = try stretch(bytes,old:c.old,new:100)
            let timing = try XCTUnwrap(project.archive.timeStretch())
            XCTAssertFalse(timing.blocked)
            let bounds = try timing.stripBounds(start:c.start,end:c.start+24*c.scale,first:1,last:9,
                                                 scale:c.scale,count:3)
            XCTAssertEqual(bounds.start,c.first)
            XCTAssertEqual(bounds.end,c.last)
            try timing.checkStripCurve(curve,first:1,last:9,scale:c.scale)
        }
    }

    func testStretchedNothingRejectsLossyTimingAndUnsupportedCurves() throws {
        let bytes = try BlendWriter(plan:.init(source().0)).encode()
        let timing = try XCTUnwrap(stretch(bytes,old:200,new:100).archive.timeStretch())
        XCTAssertThrowsError(try timing.stripBounds(start:3,end:28,first:1,last:9,scale:1,count:3))
        XCTAssertThrowsError(try timing.stripBounds(start:3,end:23,first:1,last:9,scale:1,count:2.5))
        let slow = try XCTUnwrap(stretch(bytes,old:50,new:100).archive.timeStretch())
        XCTAssertThrowsError(try slow.stripBounds(start:600_000,end:600_024,first:1,last:9,scale:1,count:3))
        // At 30 fps this key is exactly 952875 ticks in the action.
        // Playing twice as fast puts it halfway between display ticks.
        let curve = BlendCurve(path:"location",axis:0,keys:[
            .init(1,1,.linear),.init(1.03125,2,.linear),.init(9,9,.linear)])
        XCTAssertThrowsError(try timing.checkStripCurve(curve,first:1,last:9,scale:1))
        XCTAssertNoThrow(try slow.checkStripCurve(curve,first:1,last:9,scale:1))
        XCTAssertThrowsError(try slow.checkStripCurve(curve,first:0,last:9,scale:1))
        var held = curve
        held.keys[0].mode = .step
        XCTAssertThrowsError(try slow.checkStripCurve(held,first:1,last:9,scale:1))
    }

    func testStretchedStripBoundsTheHalfTickErrorAcrossAllAxes() throws {
        let bytes = try BlendWriter(plan:.init(source().0)).encode()
        let timing = try XCTUnwrap(stretch(bytes,old:100,new:200).archive.timeStretch())
        func check(_ distance:SIMD3<Double>) throws {
            try timing.checkStripSpeed([
                .init(tick:0,value:.vec3(.zero)),
                .init(tick:100_000,value:.vec3(.zero)),
                .init(tick:200_000,value:.vec3(distance))])
        }
        // A 2 m segment in 100,000 ticks reaches the 1e-5 m limit.
        XCTAssertNoThrow(try check([1.99,0,0]))
        XCTAssertThrowsError(try check([2,0,0]))
        XCTAssertThrowsError(try check([1.5,1.5,0]))
        XCTAssertThrowsError(try check([-1.5,0,-1.5]))
    }

    func testUnrepresentableSceneTimeIsNamedAndCannotBeApproved() throws {
        let bytes = try BlendWriter(plan:.init(source().0)).encode()
        for project in try [stretch(bytes,old:100,new:200,start:-1),stretch(bytes,old:100,new:200,fpsBase:1.001),
                            stretch(bytes,old:100,new:300),stretch(bytes,old:100,new:200,rate:1),
                            stretch(bytes,old:131,new:128),stretch(bytes,old:0,new:100)] {
            let warning = try XCTUnwrap(project.inventory.conversionLosses.first { $0.contains("Time Stretching") })
            XCTAssertTrue(warning.contains("Swing"))
            XCTAssertThrowsError(try project.convert(acceptLosses:true)) { error in
                XCTAssertTrue(error.localizedDescription.contains(warning),error.localizedDescription)
            }
        }
    }

    func testRepeatUsesOneJoinKeyWithDistinctHandlesAndChargesTheBudget() throws {
        var a = BlendCurve.Key(4, 1, .cubicHermite)
        a.right = [4.25, 2]
        var b = BlendCurve.Key(12, 1, .step)
        b.left = [10, 4]
        var curve = BlendCurve(path: "location", axis: 0, keys: [a, .init(8, 3, .cubicHermite), b])
        var remaining = 4
        XCTAssertThrowsError(try curve.repeatCycle(4, keysLeft: &remaining))
        XCTAssertEqual(remaining, 4)
        XCTAssertEqual(curve.keys.count, 3)
        try curve.repeatCycle(3, keysLeft: &remaining)
        try curve.validate()
        XCTAssertEqual(remaining, 0)
        XCTAssertEqual(curve.keys.map(\.frame), [4,8,12,16,20,24,28])
        XCTAssertEqual(curve.keys[2].left, [10,4])
        XCTAssertEqual(curve.keys[2].right, [12.25,2])
        XCTAssertEqual(curve.keys[4].left, [18,4])
        XCTAssertEqual(curve.keys[4].right, [20.25,2])
        XCTAssertEqual(curve.keys[2].mode, .cubicHermite)
    }

    func testFractionalStripSplitsWeightedHandlesAndHoldsTheCut() throws {
        var a = BlendCurve.Key(1,2,.cubicHermite), b = BlendCurve.Key(13,7,.linear)
        a.right = [5,9]
        b.left = [12,-2]
        let full = BlendCurve(path:"location",axis:0,keys:[a,b,.init(25,1,.step)])
        for end in [1.0, 7.25, 13, 17.5] {
            var clipped = full
            try clipped.holdAfter(end)
            try clipped.validate()
            for t in stride(from:1.0,through:26.0,by:0.125) {
                XCTAssertEqual(clipped.value(at:t),full.value(at:min(t,end)),accuracy:1e-8)
            }
        }
    }

    func testFractionalEvaluatedHierarchyAndSecondSave() throws {
        let (doc,c) = source()
        XCTAssertFalse(BlendSave.preflight(snapshot:doc).isBlocked)
        let bytes = try BlendWriter(plan:.init(doc)).encode()
        let first = try convert(bytes)
        XCTAssertEqual(first.clips.count,1)
        XCTAssertEqual(first.clips.values.first?.fps,30)
        XCTAssertEqual(first.clips.values.first?.tracks.count,2)
        XCTAssertEqual(first.propertyAnimation?.curves.count,6)
        let plan = BlendSavePlan(first)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        let again = try convert(BlendWriter(plan:plan).encode())
        for frame in [0,0.5,1.125,7.5,11.875,12,12.125,19.75,25.25,30] {
            let tick = TimeClock.secondsToTicks(frame/Double(c.fps))
            func sample(_ input:DocumentSnapshot) throws -> [String:[Double]] {
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:input,
                    clipID:input.renderSettings.activeClipID,tick:tick)
                XCTAssertFalse(result.diagnostics.contains { $0.severity == .error })
                let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:input,pose:result.pose)
                return try Dictionary(uniqueKeysWithValues:input.objects.values.map { object in
                    let m = try XCTUnwrap(world[object.id])
                    return (object.name,(0..<16).map { m[$0/4][$0%4] })
                })
            }
            let original = try sample(doc)
            for reopened in [first,again] {
                let actual = try sample(reopened)
                for (name,entries) in original {
                    let received = try XCTUnwrap(actual[name])
                    for i in entries.indices {
                        XCTAssertEqual(entries[i],received[i],accuracy:1e-5,"\(name) at \(frame)")
                    }
                }
            }
        }
    }

    /// Motion that Blender cannot interpolate is sampled at every frame. The
    /// report names the object and the reopened file evaluates the same.
    func testMotionWithoutBlenderInterpolationIsSampledAndNamed() throws {
        let (source,clip) = source()
        func sampled(_ name:String, line:UInt = #line, _ update:(inout AnimationClip)->Void) throws {
            var changed = source, c = clip
            update(&c)
            changed.clips[c.id] = c
            let plan = BlendSavePlan(changed)
            XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description,line:line)
            XCTAssertTrue(plan.report.losses.contains { $0.contains("Object \(name)") && $0.contains("sampled at every frame") },
                          plan.report.losses.description,line:line)
            let copy = try convert(BlendWriter(plan:plan).encode())
            XCTAssertNoThrow(try plan.verifyCharacters(source:changed,reopened:copy),line:line)
        }
        try sampled("Parent") { $0.tracks[0].extrapolation = .cycle }
        try sampled("Parent") { $0.tracks[0].keyframes[1].tick = 1 }
        try sampled("Child") { $0.action = .init() }
        // A sign change passes through zero scale, which has no safe file form.
        var mirrored = source, c = clip
        c.tracks[2].keyframes[1].value = .vec3([1,-1,1])
        mirrored.clips[c.id] = c
        XCTAssertTrue(BlendSave.preflight(snapshot:mirrored).isBlocked)
        // The same rule holds for motion that has to be sampled.
        c = clip
        c.tracks[0].extrapolation = .cycle
        mirrored = source
        mirrored.clips[c.id] = c
        let parent = try XCTUnwrap(source.objects.values.first { $0.name == "Parent" })
        mirrored.objects[parent.id]?.transform.scale = [-1,1,1]
        XCTAssertTrue(BlendSave.preflight(snapshot:mirrored).errors.contains { $0.contains("negative scale") })
        mirrored = source
        // MacPoly's own evaluator reports eased quaternion keys as an error.
        c = clip
        c.tracks[0].keyframes[0].interpolation = .cubicHermite
        mirrored.clips[c.id] = c
        XCTAssertTrue(BlendSave.preflight(snapshot:mirrored).isBlocked)
    }

    func testLightEnergyIncludesFixedExposureAndOffKeys() throws {
        var (doc,clip) = source()
        var light = LightData(kind:.point,intensity:0)
        light.shaping.exposureStops = 2
        let obj = SceneObject(name:"Glow",collectionID:doc.rootCollectionID,kind:.light(light))
        doc.objects[obj.id] = obj
        doc.objectOrder.append(obj.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
        clip.tracks.append(.init(target:.lightIntensity(obj.id), keyframes:[
            .init(tick:0,value:.scalar(0)), .init(tick:clip.endTick,value:.scalar(48))
        ]))
        doc.clips[clip.id] = clip
        let first = try convert(BlendWriter(plan:.init(doc)).encode())
        let second = try convert(BlendWriter(plan:.init(first)).encode())
        for scene in [first,second] {
            let id = try XCTUnwrap(scene.objects.values.first { $0.name == "Glow" }?.id)
            for frame in [0,15,30] {
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:scene,clipID:scene.renderSettings.activeClipID,frame:frame)
                XCTAssertEqual(try XCTUnwrap(result.pose.lightIntensities[id]),Double(frame)*6.4,accuracy:1e-5)
            }
        }
    }

    func testParentOffsetsPreserveInverseOrderAndRejectShear() throws {
        let pose = Transform(translation:[3,-2,1], rotation:.fromEulerXYZDegrees([21,47,32]),scale:[1,2,3])
        let inverse = pose.matrix.inverse
        let split = try BlendRecord.splitParentOffset(inverse)
        XCTAssertEqual(split.count,2)
        let product = split[0].matrix * split[1].matrix
        for i in 0..<4 { for j in 0..<4 { XCTAssertEqual(product[i][j],inverse[i][j],accuracy:1e-9) } }
        XCTAssertEqual(try BlendRecord.splitParentOffset(pose.matrix).count,1)
        var shear = Transform.identity.matrix
        shear[1][0] = 0.25
        XCTAssertThrowsError(try BlendRecord.splitParentOffset(shear))
    }

    func testAnimatedLensAndObjectHaveSeparateActionsAndEquivalentFraming() throws {
        var (doc, clip) = source()
        let id = try XCTUnwrap(doc.objects.values.first { $0.name == "Lens" }?.id)
        var camera = try XCTUnwrap(doc.objects[id]?.kind.cameraData)
        camera.optics = .init(sensorWidthMM: 24)
        doc.objects[id]?.kind = .camera(camera)
        clip.tracks.append(.init(target: .cameraFocalLength(id), keyframes: [
            .init(tick: 0, value: .scalar(24)), .init(tick: clip.endTick, value: .scalar(64))
        ]))
        doc.clips[clip.id] = clip
        let bytes = try BlendWriter(plan:.init(doc)).encode()
        let first = try convert(bytes)
        let second = try convert(BlendWriter(plan:.init(first)).encode())
        for scene in [first, second] {
            let lens = try XCTUnwrap(scene.objects.values.first { $0.name == "Lens" }?.id)
            let active = try XCTUnwrap(scene.renderSettings.activeClipID)
            XCTAssertTrue(scene.clips[active]?.tracks.contains { $0.target == .objectRotation(lens) } == true)
            for (frame, expected) in [(0,36.0),(15,66.0),(30,96.0)] {
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:scene,clipID:active,frame:frame)
                XCTAssertFalse(result.hasErrors)
                XCTAssertEqual(try XCTUnwrap(result.pose.cameraFocalLengths[lens]), expected, accuracy: 1e-5)
            }
        }
    }

    func testOtherClipsBecomeSpareActions() throws {
        var (doc,clip) = source()
        var other = AnimationClip(name:"Rest",fps:24,startFrame:0,endFrame:8)
        other.tracks = [clip.tracks[1]]
        other.tracks[0].keyframes[1].tick = other.endTick
        doc.clips[other.id] = other
        let plan = BlendSavePlan(doc)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        XCTAssertTrue(plan.report.losses.contains { $0.contains("Clip Rest is saved as separate unassigned actions") && $0.contains("24 fps") })
        let archive = try BlendArchive(BlendWriter(plan:plan).encode())
        let names = try archive.blocks.filter { $0.code == "AC" }.map { try archive.record($0).nested("id").string("name") }
        XCTAssertEqual(names.filter { $0.hasPrefix("ACRest ") },["ACRest Child"])
        clip.name = "unused"
    }

    func testKeyedDeltasIdentifyOnlyAssignedObjectChannelsAtANeutralFrame() throws {
        let plan = BlendSavePlan(source().0)
        for (path,label) in [("delta_location","location"),("delta_scale","scale"),
                             ("delta_rotation_euler","Euler rotation"),("delta_rotation_quaternion","quaternion rotation")] {
            let writer = BlendWriter(plan:plan)
            let neutral = path == "delta_scale" ? 1.0 : 0.0
            let curve = BlendCurve(path:path,axis:1,keys:[.init(0,neutral,.linear),.init(30,2,.linear)])
            // Every action in the compact writer reuses the same DATA addresses.
            // Nothing about this spare action should affect another slot.
            try writer.action(name:"Unused",address:9_200_001,curves:[curve],spare:true)
            let bytes = try writer.encode()
            let source = URL(fileURLWithPath:"Swing.blend")
            let spare = try BlendProject(source:source,data:bytes)
            XCTAssertFalse(spare.inventory.conversionLosses.contains { $0.contains("keyed delta") })
            XCTAssertNoThrow(try spare.convert(acceptLosses:true))

            let archive = spare.archive
            let block = try XCTUnwrap(archive.blocks.first { block in
                block.code == "OB" && (try? archive.record(block).nested("id").string("name")) == "OBChild"
            })
            let animation = try archive.record(archive.record(block).target("adt"))
            let start = try animation.field("action",size:8)
            var assigned = bytes, address = Data()
            address.blendInt(9_200_001,8)
            assigned.replaceSubrange(start..<(start+8),with:address)
            let project = try BlendProject(source:source,data:assigned)
            let warning = "Object “Child” has keyed delta \(label) (\(path)). Bake delta transforms in Blender before conversion."
            XCTAssertEqual(project.inventory.conversionLosses.filter { $0.contains("keyed delta") },[warning])
            // Unsupported multi-strip layouts remain inspectable without
            // attributing any one strip's keys to this object.
            let action = try archive.record(archive.target(9_200_001,scope:-1))
            var unsupported = assigned
            unsupported[try action.field("strip_keyframe_data_array_num")] = 2
            let multi = try BlendProject(source:source,data:unsupported)
            XCTAssertFalse(multi.inventory.conversionLosses.contains { $0.contains("keyed delta") })
            XCTAssertTrue(multi.inventory.conversionLosses.contains { $0.contains("Object transform actions") })
            XCTAssertThrowsError(try multi.convert(acceptLosses:true))

            XCTAssertThrowsError(try project.convert()) { XCTAssertTrue($0.localizedDescription.contains(warning)) }
            XCTAssertThrowsError(try project.convert(acceptLosses:true)) { error in
                guard case ExchangeError.unsupportedFeature(let reason) = error else { return XCTFail("Expected bake refusal") }
                XCTAssertEqual(reason,warning)
            }
        }
    }

    func testRepeatGridUsesBlenderScalePrecisionWithoutSnappingNearMisses() {
        func matches(_ scale:Float, start:Double = 1, end:Double = 9) -> Bool {
            BlendArchive.matchesRepeatGrid(start:start,end:end,first:1,last:6,scale:Double(scale),count:2)
        }
        let scale:Float = 0.8
        XCTAssertNotEqual(Double(scale)*5,4)
        XCTAssertTrue(matches(scale))
        XCTAssertTrue(matches(0.75,start:1.25,end:8.75))
        XCTAssertFalse(matches(scale.nextDown))
        XCTAssertFalse(matches(scale.nextUp))
        XCTAssertFalse(matches(scale,end:Double(Float(9).nextUp)))
        XCTAssertFalse(matches(scale,start:1.125,end:9.125))
        XCTAssertFalse(matches(0.775,start:1.25,end:9))
    }

    func testQuarterFrameRepeatSurvivesCompactExportAndReopening() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Quarter")
        let actor = SceneObject(name:"Actor",collectionID:doc.rootCollectionID,kind:.empty)
        doc.objects[actor.id] = actor
        doc.objectOrder = [actor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        func at(_ frame:Double) -> Int64 { TimeClock.secondsToTicks(frame/29) }
        let motion = AnimationClip(name:"Move",fps:29,startFrame:1,endFrame:6,tracks:[
            .init(target:.objectTranslation(actor.id),keyframes:[
                .init(tick:at(1),value:.vec3([1,0,0])),.init(tick:at(6),value:.vec3([6,0,0]))])])
        for reversed in [false,true] {
            var strip = ActionStrip(clip:motion,start:at(1.25),end:at(8.75),repeats:2,reversed:reversed)
            strip.repeatFrameRate = 29
            let take = AnimationClip(name:"Take",fps:29,endFrame:12,action:.init(layers:[
                .init(name:"Travel",strips:[strip])]))
            doc.clips = [motion.id:motion,take.id:take]
            doc.renderSettings.activeClipID = take.id
            let plan = BlendSavePlan(doc,editableMotion:true)
            XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
            let copy = try convert(BlendWriter(plan:plan).encode())
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            let reopened = try XCTUnwrap(copy.clips[active])
            XCTAssertEqual(reopened.actionSamples(at:at(5)).map(\.tick),[reversed ? at(6) : at(1)])
            for t in [strip.start,at(5)-1,at(5)+1,strip.end] {
                XCTAssertEqual(reopened.actionSamples(at:t).map(\.tick),[strip.sourceTick(at:t)])
            }
        }
    }

    func testRepeatClockAccountsForFractionalTicksWithinIntegerFrames() {
        for fps in [32,64,96] {
            XCTAssertTrue(BlendArchive.needsRepeatClock(fps:fps,start:1,end:10.75,count:3))
            XCTAssertTrue(BlendArchive.needsRepeatClock(fps:fps,start:1.75,end:13.75,count:3))
            XCTAssertFalse(BlendArchive.needsRepeatClock(fps:fps,start:1,end:13,count:3))
        }
        XCTAssertFalse(BlendArchive.needsRepeatClock(fps:24,start:1.75,end:11.5,count:3))
        XCTAssertFalse(BlendArchive.needsRepeatClock(fps:32,start:1.5,end:12,count:3))
        XCTAssertTrue(BlendArchive.needsRepeatClock(fps:64,start:1.5,end:12,count:3))
    }

    func testTrimToNearestCyclePreservesTheRestartAcrossCompactReopening() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Trim")
        let actor = SceneObject(name:"Actor",collectionID:doc.rootCollectionID,kind:.empty)
        doc.objects[actor.id] = actor
        doc.objectOrder = [actor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        func at(_ frame:Int) -> Int64 { TimeClock.frameToTicks(frame:frame,fps:64) }
        let motion = AnimationClip(name:"Move",fps:64,startFrame:1,endFrame:5,tracks:[
            .init(target:.objectTranslation(actor.id),keyframes:[
                .init(tick:at(1),value:.vec3([1,0,0])),.init(tick:at(5),value:.vec3([5,0,0]))])])
        for reversed in [false,true] {
            var strip = ActionStrip(clip:motion,start:at(1),end:4_980_938,repeats:3,reversed:reversed)
            strip.repeatFrameRate = 64
            let take = AnimationClip(name:"Take",fps:64,endFrame:12,action:.init(layers:[
                .init(name:"Travel",strips:[strip])]))
            doc.clips = [motion.id:motion,take.id:take]
            doc.renderSettings.activeClipID = take.id
            let edit = try doc.applying(.trim(strip.id,.start,to:at(4)),clipID:take.id)
            doc.clips[take.id]?.action = edit.settings
            let plan = BlendSavePlan(doc,editableMotion:true)
            XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
            let copy = try convert(BlendWriter(plan:plan).encode())
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            let reopened = try XCTUnwrap(copy.clips[active])
            let trimmed = try XCTUnwrap(reopened.action?.layers.first?.strips.first)
            XCTAssertEqual(trimmed.start,1_949_062) // 4.5 frames, rounded to even
            XCTAssertEqual(trimmed.end,strip.end)
            XCTAssertEqual(trimmed.repeats,2)
            XCTAssertEqual(trimmed.repeatFrameRate,64)
            XCTAssertEqual(reopened.actionSamples(at:at(8)).map(\.tick),[reversed ? at(5) : at(1)])
            XCTAssertEqual(reopened.actionSamples(at:strip.end).map(\.tick),[reversed ? at(1) : at(5)])
        }
    }

    func testCompactRepeatAndNeighbourKeepTheSameHalfTickBoundary() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Half tick")
        let actor = SceneObject(name:"Actor",collectionID:doc.rootCollectionID,kind:.empty)
        doc.objects[actor.id] = actor
        doc.objectOrder = [actor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        let motion = AnimationClip(name:"Move",fps:96,startFrame:1,endFrame:5,tracks:[
            .init(target:.objectTranslation(actor.id),keyframes:[
                .init(tick:288_750,value:.vec3([1,0,0])),.init(tick:1_443_750,value:.vec3([5,0,0]))])])
        // 1.75 × 288750 = 505312.5. Both strips must use 505312.
        let prior = ActionStrip(clip:motion,start:0,end:505_312)
        var repeating = ActionStrip(clip:motion,start:505_312,end:2_382_188,repeats:2)
        repeating.repeatFrameRate = 96
        var track = ActionLayer(name:"Travel",strips:[prior,repeating])
        track.preferEndingStrip = true
        let take = AnimationClip(name:"Take",fps:96,endFrame:12,action:.init(layers:[track]))
        doc.clips = [motion.id:motion,take.id:take]
        doc.renderSettings.activeClipID = take.id
        let plan = BlendSavePlan(doc,editableMotion:true)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        let bytes = try BlendWriter(plan:plan).encode()
        let archive = try BlendArchive(bytes)
        let strips = try archive.blocks.filter { archive.layouts[$0.schema].name == "NlaStrip" }.map { try archive.record($0) }
        XCTAssertEqual(try strips.map { try $0.float("start") },[0,1.75])
        XCTAssertEqual(try strips.map { try $0.float("end") },[1.75,8.25])
        let copy = try convert(bytes)
        let active = try XCTUnwrap(copy.renderSettings.activeClipID)
        let reopened = try XCTUnwrap(copy.clips[active])
        XCTAssertEqual(reopened.actionSamples(at:505_312).map(\.tick),[motion.endTick])
        XCTAssertEqual(reopened.actionSamples(at:1_443_750).map(\.tick),[motion.startTick])
        XCTAssertEqual(reopened.actionSamples(at:2_382_188).map(\.tick),[motion.endTick])
        XCTAssertTrue(reopened.actionSamples(at:2_382_189).isEmpty)
    }

    func testCompactRepeatClockSurvivesEditableRoundTripOnlyWhenAuthored() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Repeat")
        let actor = SceneObject(name:"Actor",collectionID:doc.rootCollectionID,kind:.empty)
        doc.objects[actor.id] = actor
        doc.objectOrder = [actor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        func at(_ frame:Int) -> Int64 { TimeClock.frameToTicks(frame:frame,fps:29) }
        let motion = AnimationClip(name:"Move",fps:29,startFrame:1,endFrame:5,tracks:[
            .init(target:.objectTranslation(actor.id),keyframes:[
                .init(tick:at(1),value:.vec3([1,0,0])),.init(tick:at(5),value:.vec3([5,0,0]))])])
        var strip = ActionStrip(clip:motion,start:at(1),end:at(9),repeats:2)
        for imported in [false,true] {
            strip.repeatFrameRate = imported ? 29 : nil
            let take = AnimationClip(name:"Take",fps:29,endFrame:12,action:.init(layers:[
                .init(name:"Travel",strips:[strip])]))
            doc.clips = [motion.id:motion,take.id:take]
            doc.renderSettings.activeClipID = take.id
            let plan = BlendSavePlan(doc,editableMotion:true)
            XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
            let copy = try convert(BlendWriter(plan:plan).encode())
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            let reopened = try XCTUnwrap(copy.clips[active])
            XCTAssertEqual(reopened.action?.layers.first?.strips.first?.repeatFrameRate,strip.repeatFrameRate)
            XCTAssertEqual(reopened.actionSamples(at:at(5)).map(\.tick),[imported ? at(1) : at(5)])
        }
    }

    func testTouchingNLAStripsPreserveTheLayerEndpointRule() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Join")
        let actor = SceneObject(name:"Actor",collectionID:doc.rootCollectionID,kind:.empty)
        doc.objects[actor.id] = actor
        doc.objectOrder = [actor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        func tick(_ frame:Int) -> Int64 { TimeClock.frameToTicks(frame:frame,fps:24) }
        let motion = AnimationClip(name:"Move",endFrame:4,tracks:[
            .init(target:.objectTranslation(actor.id),keyframes:[
                .init(tick:0,value:.vec3([1,0,0])),.init(tick:tick(4),value:.vec3([5,0,0]))])])
        let join = tick(7)
        var layer = ActionLayer(name:"Travel",strips:[
            .init(clip:motion,start:tick(3),end:join),.init(clip:motion,start:join,end:tick(11))])
        let legacy = try JSONEncoder().encode(layer)
        XCTAssertFalse(String(decoding:legacy,as:UTF8.self).contains("preferEndingStrip"))
        XCTAssertNil(try JSONDecoder().decode(ActionLayer.self,from:legacy).preferEndingStrip)
        for imported in [false,true] {
            layer.preferEndingStrip = imported ? true : nil
            let stored = try JSONDecoder().decode(ActionLayer.self,from:JSONEncoder().encode(layer))
            XCTAssertEqual(stored,layer)
            var take = AnimationClip(name:"Take",endFrame:16,action:.init(layers:[stored]))
            doc.clips = [motion.id:motion,take.id:take]
            doc.renderSettings.activeClipID = take.id
            let plan = BlendSavePlan(doc,editableMotion:true)
            XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
            let copy = try convert(BlendWriter(plan:plan).encode())
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            let reopened = try XCTUnwrap(copy.clips[active])
            XCTAssertEqual(reopened.action?.layers.first?.preferEndingStrip,layer.preferEndingStrip)
            for scene in [take,reopened] {
                XCTAssertEqual(scene.actionSamples(at:join-1).map(\.tick),[tick(4)-1])
                XCTAssertEqual(scene.actionSamples(at:join).map(\.tick),[imported ? tick(4) : 0])
                XCTAssertEqual(scene.actionSamples(at:join+1).map(\.tick),[1])
            }
            // A true overlap still mixes in native playback. The exchange
            // writer must continue refusing it on a single NLA track.
            take.action?.layers[0].strips[1].start -= tick(1)
            XCTAssertEqual(take.actionSamples(at:join-1).count,2)
            doc.clips[take.id] = take
            XCTAssertTrue(BlendSavePlan(doc,editableMotion:true).report.isBlocked)
            take.action?.layers[0].strips[1].start = join
            take.action?.layers[0].strips[0].muted = true
            XCTAssertEqual(take.actionSamples(at:join).map(\.tick),[0])
        }
    }

    func testCompactPositionAndMultiplyStripsCanShareNativeValues() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Squared")
        let actor = SceneObject(name:"Actor",collectionID:doc.rootCollectionID,kind:.empty)
        doc.objects[actor.id] = actor
        doc.objectOrder = [actor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        func tick(_ frame:Int) -> Int64 { TimeClock.frameToTicks(frame:frame,fps:24) }
        let motion = AnimationClip(name:"Move",endFrame:8,tracks:[
            .init(target:.objectTranslation(actor.id),keyframes:[
                .init(tick:0,value:.vec3([1,-2,-3])),.init(tick:tick(8),value:.vec3([9,6,5]))])])
        let sequence = AnimationClip(name:"Take",endFrame:8,action:.init(layers:[
            .init(name:"Travel",strips:[ActionStrip(clip:motion)]),
            .init(name:"Factor",strips:[ActionStrip(clip:motion,mix:.multiply)])]))
        doc.clips = [motion.id:motion,sequence.id:sequence]
        doc.renderSettings.activeClipID = sequence.id
        let plan = BlendSavePlan(doc,editableMotion:true)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        let copy = try convert(BlendWriter(plan:plan).encode())
        let item = try XCTUnwrap(copy.objects.values.first { $0.name == "Actor" })
        let active = try XCTUnwrap(copy.renderSettings.activeClipID)
        let layers = try XCTUnwrap(copy.clips[active]?.action?.layers)
        XCTAssertEqual(layers.flatMap(\.strips).map(\.mix),[.replace,.multiply])
        XCTAssertEqual(Set(layers.flatMap(\.strips).map(\.clipID)).count,1)
        for frame in 0...8 {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:copy,clipID:active,tick:tick(frame))
            XCTAssertFalse(result.hasErrors)
            let x = Double(frame), value = SIMD3(x+1,x-2,x-3)
            XCTAssertEqual(result.pose.objectTransforms[item.id]?.translation,value * value)
        }
    }

    func testCompactNothingStripKeepsAuthoredTranslationOutsideTheAction() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Rest")
        let rest = Transform(translation:[7.25,9,-4],scale:[1.5,2,3])
        let actor = SceneObject(name:"Actor",collectionID:doc.rootCollectionID,transform:rest,kind:.empty)
        doc.objects[actor.id] = actor
        doc.objectOrder = [actor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        func tick(_ frame:Int) -> Int64 { TimeClock.frameToTicks(frame:frame,fps:24) }
        let motion = AnimationClip(name:"Move",endFrame:8,tracks:[
            .init(target:.objectTranslation(actor.id),keyframes:[
                .init(tick:0,value:.vec3([1,2,-1])),.init(tick:tick(8),value:.vec3([9,18,-9]))])])
        let sequence = AnimationClip(name:"Take",endFrame:16,action:.init(layers:[
            .init(name:"Travel",strips:[ActionStrip(clip:motion,start:tick(3),end:tick(15))])]))
        doc.clips = [motion.id:motion,sequence.id:sequence]
        doc.renderSettings.activeClipID = sequence.id
        let plan = BlendSavePlan(doc,editableMotion:true)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        let copy = try convert(BlendWriter(plan:plan).encode())
        let item = try XCTUnwrap(copy.objects.values.first { $0.name == "Actor" })
        XCTAssertEqual(item.transform,rest)
        let active = try XCTUnwrap(copy.renderSettings.activeClipID)
        XCTAssertEqual(copy.clips[active]?.action?.layers.count,1)
        for frame in [1,3,9,15,16] {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:copy,clipID:active,tick:tick(frame))
            XCTAssertFalse(result.hasErrors)
            let transform = try XCTUnwrap(result.pose.objectTransforms[item.id])
            let x = 1 + Double(frame-3)*2/3
            let expected = (3...15).contains(frame) ? SIMD3(x,2*x,-x) : rest.translation
            XCTAssertEqual(transform.translation,expected)
            XCTAssertEqual(transform.scale,rest.scale)
        }
    }

    func testDeltaReviewFollowsAnEnabledReplaceStripAndItsCurveMuteFlags() throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Strip")
        let anchor = SceneObject(name:"Anchor",collectionID:doc.rootCollectionID,kind:.empty)
        doc.objects[anchor.id] = anchor
        doc.objectOrder = [anchor.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        let end = TimeClock.frameToTicks(frame:8,fps:24)
        let motion = AnimationClip(name:"Move",endFrame:8,tracks:[
            .init(target:.objectTranslation(anchor.id),keyframes:[
                .init(tick:0,value:.vec3(.zero)),.init(tick:end,value:.vec3([1,0,0]))])])
        let sequence = AnimationClip(name:"One strip",endFrame:8,action:.init(layers:[
            .init(name:"Take",strips:[ActionStrip(clip:motion,start:0,end:end)])]))
        doc.clips = [motion.id:motion,sequence.id:sequence]
        doc.renderSettings.activeClipID = sequence.id
        let plan = BlendSavePlan(doc,editableMotion:true)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        let writer = BlendWriter(plan:plan)
        let curves = (0..<4).map { axis in
            BlendCurve(path:"delta_rotation_quaternion",axis:axis,keys:[
                .init(0,axis == 0 ? 1 : 0,.linear),.init(8,axis == 3 ? 1 : 0,.linear)])
        }
        try writer.action(name:"Turn",address:9_200_001,curves:curves,spare:true)
        var bytes = try writer.encode()
        XCTAssertNoThrow(try convert(bytes))
        let stretched = try stretch(bytes,old:200,new:100)
        let issue = try XCTUnwrap(stretched.inventory.conversionLosses.first { $0.contains("Nothing strips can change") })
        XCTAssertThrowsError(try stretched.convert(acceptLosses:true)) { error in
            XCTAssertTrue(error.localizedDescription.contains(issue))
        }
        let archive = try BlendArchive(bytes)
        let strip = try archive.record(XCTUnwrap(archive.blocks.first { archive.layouts[$0.schema].name == "NlaStrip" }))
        let action = try archive.target(9_200_001,scope:-1)
        let channels = try archive.blocks.filter {
            $0.scope == action.scope && archive.layouts[$0.schema].name == "FCurve"
        }.map { try archive.record($0).field("flag") }
        XCTAssertEqual(channels.count,4)
        let start = try strip.field("act",size:8)
        var address = Data()
        address.blendInt(9_200_001,8)
        bytes.replaceSubrange(start..<(start+8),with:address)

        let active = "Object “Anchor” has keyed delta quaternion rotation (delta_rotation_quaternion). Bake delta transforms in Blender before conversion."
        let muted = "Object “Anchor” has muted curves for delta quaternion rotation (delta_rotation_quaternion). Remove those curves in a Blender copy to keep them disabled."
        func check(_ data:Data, _ expected:Set<String>) throws {
            let project = try BlendProject(source:URL(fileURLWithPath:"Strip.blend"),data:data)
            let named = project.inventory.conversionLosses.filter { $0.contains("delta_rotation_quaternion") }
            XCTAssertEqual(Set(named),expected)
            XCTAssertThrowsError(try project.convert(acceptLosses:true)) { error in
                if !expected.isEmpty {
                    guard case ExchangeError.unsupportedFeature(let reason) = error else { return XCTFail("Unexpected refusal: \(error)") }
                    XCTAssertTrue(expected.contains(reason),reason)
                }
            }
        }
        for mode in [UInt8(2),0] {
            var variant = bytes
            variant[try strip.field("extendmode")] = mode
            try check(variant,[active])
            variant[try XCTUnwrap(channels.first)] |= 16
            try check(variant,[active,muted])
            for offset in channels { variant[offset] |= 16 }
            try check(variant,[muted])
        }
        bytes[try strip.field("blendmode")] = 1
        try check(bytes,[])
    }

    func testDamagedActionArraysAndUnsupportedEffectsAreRefused() throws {
        let bytes = try BlendWriter(plan:.init(source().0)).encode()
        let archive = try BlendArchive(bytes)
        for (type,field,byte) in [("ActionChannelBag","fcurve_array_num",255),("bAction","layer_array_num",2),
                                  ("ActionSlot","handle",2),("ActionStrip","frame_offset",255),
                                  ("FCurve","extend",1),("BezTriple","ipo",99),("FCurve","array_index",7),
                                  ("ActionChannelBag","fcurve_array",0)] {
            let block = try XCTUnwrap(archive.blocks.first { archive.layouts[$0.schema].name == type })
            var bad = bytes
            bad[try archive.record(block).field(field)] = UInt8(byte)
            XCTAssertThrowsError(try convert(bad),field)
        }
    }

    func testMixedSharedMeshSlotsOverrideOnlyDifferentBindings() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(base.kind.meshData)
        let shared = try XCTUnwrap(data.materialSlots.first ?? nil)
        let copper = MaterialResource(name:"Copper")
        doc.materials[copper.id] = copper
        data.materialSlots = [shared,shared,nil,shared]
        doc.objects[base.id]?.kind = .mesh(data)
        data.materialSlots = [shared,copper.id,nil,nil]
        let twin = SceneObject(name:"Twin",collectionID:doc.rootCollectionID,kind:.mesh(data))
        doc.objectOrder.append(twin.id)
        doc.objects[twin.id] = twin
        doc.collections[twin.collectionID]?.objectIDs.append(twin.id)

        let plan = BlendSavePlan(doc)
        XCTAssertFalse(plan.report.isBlocked)
        let bytes = try BlendWriter(plan:plan).encode()
        let project = try BlendProject(source:URL(fileURLWithPath:"Mixed.blend"),data:bytes)
        let archive = project.archive
        let address = try XCTUnwrap(plan.addresses[twin.id])
        let block = try XCTUnwrap(archive.blocks.first { $0.code == "OB" && $0.address == UInt64(address) })
        let object = try archive.record(block)
        let flags = try object.target("matbits"), pointers = try object.target("mat")
        XCTAssertEqual(Array(archive.data[flags.start..<(flags.start+4)]),[0,1,0,1])
        let copperAddress = try XCTUnwrap(plan.materialAddresses[copper.id])
        XCTAssertEqual(try (0..<4).map { try archive.value(pointers.start+8*$0,UInt64.self) },
                       [0,UInt64(copperAddress),0,0])
        let result = try project.convert(acceptLosses:true)
        let copy = try XCTUnwrap(result.objects.values.first { $0.name == twin.name }?.kind.meshData)
        XCTAssertEqual(copy.materialSlots.map { $0.flatMap { result.materials[$0]?.name } },
                       [doc.materials[shared]?.name,"Copper",nil,nil])
    }

    func testBrokenMaterialLinksStayInspectableButNeverConvert() throws {
        let plan = BlendSavePlan(DocumentSnapshot.makeDefault())
        var bytes = try BlendWriter(plan:plan).encode()
        let archive = try BlendArchive(bytes)
        let block = try XCTUnwrap(archive.blocks.first { $0.code == "OB" })
        let record = try archive.record(block)
        XCTAssertEqual(try record.short("type"),1)
        bytes[try record.field("totcol")] = 2
        let damaged = try BlendProject(source:URL(fileURLWithPath:"Broken.blend"),data:bytes)
        XCTAssertTrue(damaged.inventory.conversionLosses.contains { $0.contains("Cube has unreadable material links") })
        XCTAssertThrowsError(try damaged.convert(acceptLosses:true))
    }

    func testNegativeMaterialCountWithoutObjectFlagsIsRejected() throws {
        var bytes = try BlendWriter(plan:.init(DocumentSnapshot.makeDefault())).encode()
        let archive = try BlendArchive(bytes)
        let mesh = try archive.record(XCTUnwrap(archive.blocks.first { $0.code == "ME" }))
        let object = try archive.record(XCTUnwrap(archive.blocks.first { $0.code == "OB" }))
        let count = try mesh.field("totcol"), flags = try object.field("matbits")
        bytes.replaceSubrange(count..<(count+2),with:[255,255])
        bytes.replaceSubrange(flags..<(flags+8),with:Data(count:8))
        let project = try BlendProject(source:URL(fileURLWithPath:"Negative.blend"),data:bytes)
        XCTAssertTrue(project.inventory.conversionLosses.contains { $0.contains("Invalid mesh material slot count") })
        XCTAssertThrowsError(try project.convert(acceptLosses:true))
    }

    func testStaticLibrarySurfaceReadsCompactPrincipledAndRejectsDisconnectedOutput() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.materials.keys.first)
        doc.materials[id]?.baseColorFactor = [0.125,0.5,0.875,1]
        doc.materials[id]?.metallicFactor = 0.625
        doc.materials[id]?.roughnessFactor = 0.25
        var bytes = try BlendWriter(plan:.init(doc)).encode()
        let a = try BlendArchive(bytes)
        let block = try XCTUnwrap(a.blocks.first { $0.code == "MA" })
        let record = try a.record(block)
        let material = try record.linkedMaterial()
        XCTAssertEqual(material.baseColorFactor,[0.125,0.5,0.875,1])
        XCTAssertEqual(material.metallicFactor,0.625)
        XCTAssertEqual(material.roughnessFactor,0.25)
        let tree = try a.record(record.target("nodetree"))
        let first = try tree.nested("links").field("first")
        bytes.replaceSubrange(first..<(first+8),with:Data(count:8))
        let damaged = try BlendArchive(bytes)
        XCTAssertThrowsError(try damaged.record(block).linkedMaterial()) { error in
            guard case ExchangeError.unsupportedFeature = error else { return XCTFail("Expected an unsupported shader") }
        }
    }

    func testExcludedMaterialsCompareAsEmptyBindings() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(base.kind.meshData)
        let material = try XCTUnwrap(data.materialSlots.first ?? nil)
        data.materialSlots = [nil]
        let twin = SceneObject(name:"Twin",collectionID:doc.rootCollectionID,kind:.mesh(data))
        doc.objects[twin.id] = twin
        doc.objectOrder.append(twin.id)
        doc.collections[twin.collectionID]?.objectIDs.append(twin.id)
        let plan = BlendSavePlan(doc)
        let original = try BlendWriter(plan:plan).encode()
        let archive = try BlendArchive(original)
        let address = try XCTUnwrap(plan.materialAddresses[material])
        let block = try archive.target(UInt64(address),scope:-1)
        let id = try archive.record(block).nested("id")
        for field in ["lib","override_library"] {
            var bytes = original
            bytes[try id.field(field)] = 1
            let project = try BlendProject(source:URL(fileURLWithPath:"Excluded.blend"),data:bytes)
            let losses = project.inventory.conversionLosses
            let missing = losses.filter { $0.contains("unavailable materials become empty") }
            XCTAssertEqual(missing.count,1)
            XCTAssertTrue(missing.first?.contains("slot 1 (DATA) “Default Material”") == true)
            XCTAssertFalse(missing.first?.contains("Twin") == true)
            XCTAssertFalse(losses.contains { $0.contains("defaults hidden") })
            XCTAssertFalse(losses.contains { $0.contains("OBJECT to DATA") })
            let converted = try project.convert(acceptLosses:true)
            XCTAssertTrue(converted.materials.isEmpty)
            let saved = BlendSavePlan(converted)
            XCTAssertFalse(saved.report.isBlocked)
            let copy = try XCTUnwrap(converted.objects.values.first { $0.name == "Twin" })
            XCTAssertEqual(saved.slotOverrides[copy.id],Data([1]))
            XCTAssertEqual(saved.meshes.first?.slots,[nil])
        }
    }

    func testHiddenUnavailableDefaultsNeedApprovalAndStayEmptyWithoutLibraryAccess() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(base.kind.meshData)
        let material = try XCTUnwrap(data.materialSlots.first ?? nil)
        data.materialSlots = Array(repeating:nil,count:12)
        doc.objects[base.id]?.kind = .mesh(data)
        doc.meshNames[data.meshID] = "Panel"
        let twin = SceneObject(name:"Twin",collectionID:doc.rootCollectionID,kind:.mesh(data))
        doc.objects[twin.id] = twin
        doc.objectOrder.append(twin.id)
        doc.collections[twin.collectionID]?.objectIDs.append(twin.id)
        var plan = BlendSavePlan(doc)
        XCTAssertFalse(plan.report.isBlocked)
        plan.meshes[0].slots = [nil] + Array(repeating:material,count:10) + [nil]
        let flags = Data(repeating:1,count:12)
        plan.slotOverrides = [base.id:flags,twin.id:flags]
        var bytes = try BlendWriter(plan:plan).encode()
        let archive = try BlendArchive(bytes)
        let block = try archive.target(UInt64(XCTUnwrap(plan.materialAddresses[material])),scope:-1)
        bytes[try archive.record(block).nested("id").field("lib")] = 1
        let project = try BlendProject(source:URL(fileURLWithPath:"Hidden.blend"),data:bytes)
        let losses = project.inventory.conversionLosses
        let hidden = losses.filter { $0.contains("defaults hidden") }
        let warning = try XCTUnwrap(hidden.first)
        XCTAssertEqual(hidden.count,1)
        XCTAssertTrue(warning.hasPrefix("Mesh Panel "))
        let listed = (2...9).map { "slot \($0) (DATA) “Default Material”" }.joined(separator:", ")
        XCTAssertTrue(warning.hasSuffix(listed + " and 2 more."))
        XCTAssertFalse(warning.contains("slot 1 (DATA)"))
        XCTAssertFalse(losses.contains { $0.contains("unavailable materials become empty") })
        XCTAssertThrowsError(try project.convert())
        let copy = try project.convert(acceptLosses:true)
        XCTAssertTrue(copy.materials.isEmpty)
        let saved = BlendSavePlan(copy)
        XCTAssertFalse(saved.report.isBlocked)
        XCTAssertEqual(saved.meshes.first?.slots,Array(repeating:nil,count:12))
        XCTAssertEqual(saved.slotOverrides.count,2)
        XCTAssertTrue(saved.slotOverrides.values.allSatisfy { $0 == flags })
    }

    func testUnknownMaterialSlotsAreCountedWithoutFlaggingExplicitEmpties() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(base.kind.meshData)
        let material = try XCTUnwrap(data.materialSlots.first ?? nil)
        data.materialSlots = [nil] + Array(repeating:material,count:10) + [nil]
        doc.objects[base.id]?.kind = .mesh(data)
        var bytes = try BlendWriter(plan:.init(doc)).encode()
        let archive = try BlendArchive(bytes)
        let mesh = try archive.record(XCTUnwrap(archive.blocks.first { $0.code == "ME" }))
        let array = try mesh.target("mat")
        bytes.replaceSubrange((array.start+8)..<(array.start+88),with:Data(repeating:255,count:80))
        let project = try BlendProject(source:URL(fileURLWithPath:"Unknown.blend"),data:bytes)
        let warning = try XCTUnwrap(project.inventory.conversionLosses.first { $0.contains("unavailable materials") })
        let listed = (2...9).map { "slot \($0) (DATA) unknown material" }.joined(separator:", ")
        XCTAssertTrue(warning.hasSuffix(listed + " and 2 more."))
        XCTAssertFalse(warning.contains("slot 1 (DATA)"))
        XCTAssertThrowsError(try project.convert())
        let converted = try project.convert(acceptLosses:true)
        let copy = try XCTUnwrap(converted.objects.values.first { $0.name == base.name }?.kind.meshData)
        XCTAssertEqual(copy.materialSlots,Array(repeating:nil,count:12))
    }

    func testSharedMeshLinksSurviveShapeAndSkinCopies() throws {
        for skin in [false,true] {
            var doc = DocumentSnapshot.makeDefault()
            let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
            var data = try XCTUnwrap(base.kind.meshData)
            let shared = try XCTUnwrap(data.materialSlots.first ?? nil)
            let mesh = try XCTUnwrap(doc.meshes[data.meshID])
            let copper = MaterialResource(name:"Copper")
            doc.materials[copper.id] = copper
            data.materialSlots = [copper.id,shared]
            if skin {
                let rig = SkeletonResource.makeTwoBoneRig()
                doc.skeletons[rig.id] = rig
                data.skinBinding = .init(skeletonID:rig.id,vertexWeights:[
                    mesh.vertices[0].id:.init(jointIndices:[0,0,0,0],weights:[1,0,0,0])
                ])
            } else {
                data.shapeKeys = [.init(name:"Lift",vertexDeltas:[mesh.vertices[0].id:[0,0.1,0]])]
            }
            doc.objects[base.id]?.kind = .mesh(data)
            // Add the second user after export planning so the source still shares the mesh.
            var plan = BlendSavePlan(doc)
            XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
            data.materialSlots = [shared,copper.id]
            let twin = SceneObject(name:"Twin",collectionID:doc.rootCollectionID,kind:.mesh(data))
            plan.addresses[twin.id] = 100_000+plan.objects.count*64
            plan.objects.append(twin)
            plan.meshes[0].slots = [shared,shared]
            plan.slotOverrides[base.id] = Data([1,0])
            plan.slotOverrides[twin.id] = Data([0,1])
            let project = try BlendProject(source:URL(fileURLWithPath:"Split.blend"),data:BlendWriter(plan:plan).encode())
            let losses = project.inventory.conversionLosses.filter { $0.contains("separate mesh cop") }
            XCTAssertEqual(losses.count,1,"\(losses)")
            XCTAssertTrue(losses.first?.contains(skin ? "skin weights" : "shape keys") == true)
            func verify(_ saved:BlendSavePlan) throws {
                let a = try XCTUnwrap(saved.objects.first { $0.name == base.name })
                let b = try XCTUnwrap(saved.objects.first { $0.name == "Twin" })
                XCTAssertEqual(saved.slotOverrides[a.id],Data([1,0]))
                XCTAssertEqual(saved.slotOverrides[b.id],Data([0,1]))
                for mesh in saved.meshes {
                    XCTAssertEqual(mesh.slots.map { $0.flatMap { saved.doc.materials[$0]?.name } },
                                   ["Default Material","Default Material"])
                }
            }
            let converted = try project.convert(acceptLosses:true)
            XCTAssertEqual(converted.meshes.count,1)
            let saved = BlendSavePlan(converted)
            XCTAssertFalse(saved.report.isBlocked,saved.report.errors.description)
            XCTAssertEqual(saved.meshes.count,2)
            try verify(saved)

            // Dormant armature modifiers and absolute keys do not split the mesh.
            let archive = project.archive
            var dormant = archive.data
            for block in archive.blocks {
                if skin && archive.layouts[block.schema].name == "ArmatureModifierData" {
                    dormant[try archive.record(block).nested("modifier").field("mode")] = 0
                } else if !skin && block.code == "KE" {
                    dormant[try archive.record(block).field("type")] = 0
                }
            }
            let plain = try BlendProject(source:project.source,data:dormant)
            XCTAssertFalse(plain.inventory.conversionLosses.contains { $0.contains("separate mesh cop") })
            let plainPlan = try BlendSavePlan(plain.convert(acceptLosses:true))
            XCTAssertFalse(plainPlan.report.isBlocked)
            XCTAssertEqual(plainPlan.meshes.count,1)
            try verify(plainPlan)
        }
    }

    func testMaterialLinksPreserveExplicitOverridesDefaultsAndOrder() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(base.kind.meshData)
        let shared = try XCTUnwrap(data.materialSlots.first ?? nil)
        let copper = MaterialResource(name:"Copper")
        doc.materials[copper.id] = copper
        doc.meshNames[data.meshID] = "Panel"
        doc.objects = [base.id:base]
        doc.renderSettings.activeCameraID = nil
        data.materialSlots = [copper.id,shared,nil,nil]
        doc.objects[base.id]?.kind = .mesh(data)
        data.materialSlots = [shared,shared,nil,copper.id]
        let twin = SceneObject(name:"A Twin",collectionID:doc.rootCollectionID,kind:.mesh(data))
        doc.objects[twin.id] = twin
        doc.objectOrder = [base.id,twin.id]
        doc.collections[twin.collectionID]?.objectIDs = doc.objectOrder

        // Construct a Blender source with links the native model cannot encode.
        // The second and third slots are explicit overrides matching DATA, even
        // when both are empty. Slot four is an ordinary distinct override.
        var plan = BlendSavePlan(doc)
        XCTAssertFalse(plan.report.isBlocked)
        let source = URL(fileURLWithPath:"Links.blend")
        let clean = try BlendProject(source:source,data:BlendWriter(plan:plan).encode())
        XCTAssertTrue(clean.inventory.conversionLosses.isEmpty)
        _ = try clean.convert()
        XCTAssertEqual(plan.meshes.count,1)
        plan.meshes[0].slots[0] = shared
        plan.slotOverrides[base.id] = Data([1,0,0,0])
        plan.slotOverrides[twin.id] = Data([0,1,1,1])
        let project = try BlendProject(source:source,data:BlendWriter(plan:plan).encode())
        XCTAssertTrue(project.inventory.conversionLosses.isEmpty)
        let converted = try project.convert()
        let objects = converted.objectOrder.compactMap { converted.objects[$0] }
        XCTAssertEqual(objects.map(\.name), ["Cube","A Twin"])
        let first = try XCTUnwrap(objects.first?.kind.meshData)
        let second = try XCTUnwrap(objects.last?.kind.meshData)
        XCTAssertEqual(first.meshID,second.meshID)
        XCTAssertEqual(converted.meshNames[first.meshID],"Panel")
        XCTAssertEqual(first.materialSlots.map { $0.flatMap { converted.materials[$0]?.name } },
                       ["Copper","Default Material",nil,nil])
        XCTAssertEqual(second.materialSlots.map { $0.flatMap { converted.materials[$0]?.name } },
                       ["Default Material","Default Material",nil,"Copper"])
        let saved = BlendSavePlan(converted)
        XCTAssertFalse(saved.report.isBlocked)
        XCTAssertEqual(saved.meshes.first?.slots,[second.materialSlots[0],first.materialSlots[1],nil,nil])
        XCTAssertEqual(saved.slotOverrides[try XCTUnwrap(objects.first).id],Data([1,0,0,0]))
        XCTAssertEqual(saved.slotOverrides[try XCTUnwrap(objects.last).id],Data([0,1,1,1]))
    }

    func testHiddenDefaultsAndExplicitEmptiesAfterNativeEdits() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(base.kind.meshData)
        let hidden = try XCTUnwrap(data.materialSlots.first ?? nil)
        data.materialSlots = [nil,nil]
        doc.objects[base.id]?.kind = .mesh(data)
        var source = BlendSavePlan(doc)
        source.meshes[0].slots = [hidden,nil]
        source.slotOverrides[base.id] = Data([1,0])
        let project = try BlendProject(source:URL(fileURLWithPath:"Hidden.blend"),data:BlendWriter(plan:source).encode())
        let converted = try project.convert(acceptLosses:true)
        let object = try XCTUnwrap(converted.objects.values.first { $0.name == base.name })
        let material = try XCTUnwrap(converted.materials.keys.first)
        let current = try XCTUnwrap(object.kind.meshData)
        XCTAssertEqual(current.materialSlots,[nil,nil])
        let unchanged = BlendSavePlan(converted)
        XCTAssertFalse(unchanged.report.isBlocked)
        XCTAssertEqual(unchanged.meshes.first?.slots,[material,nil])
        XCTAssertEqual(unchanged.slotOverrides[object.id],Data([1,0]))

        var edited = converted, updated = current
        updated.materialSlots = [material,material]
        edited.objects[object.id]?.kind = .mesh(updated)
        let reassigned = BlendSavePlan(edited)
        XCTAssertFalse(reassigned.report.isBlocked)
        XCTAssertEqual(reassigned.slotOverrides[object.id],Data([1,1]))
        let reloaded = try BlendProject(source:project.source,data:BlendWriter(plan:reassigned).encode()).convert(acceptLosses:true)
        let result = try XCTUnwrap(reloaded.objects.values.first { $0.name == base.name }?.kind.meshData)
        XCTAssertEqual(result.materialSlots.map { $0.flatMap { reloaded.materials[$0]?.name } },
                       ["Default Material","Default Material"])

        edited = converted
        edited.materials[material] = nil
        let removed = BlendSavePlan(edited)
        XCTAssertFalse(removed.report.isBlocked)
        XCTAssertTrue(removed.report.losses.contains { $0.contains("mesh default was removed") })
        XCTAssertEqual(removed.meshes.first?.slots,[nil,nil])
        XCTAssertEqual(removed.slotOverrides[object.id],Data([1,0]))

        for resize in [true,false] {
            edited = converted
            updated = current
            if resize {
                updated.materialSlots.append(material)
            } else {
                let replacement = MeshHandle.cube()
                edited.meshes[updated.meshID] = nil
                edited.meshes[replacement.meshID] = replacement
                updated.meshID = replacement.meshID
            }
            edited.objects[object.id]?.kind = .mesh(updated)
            let changed = BlendSavePlan(edited)
            XCTAssertFalse(changed.report.isBlocked,changed.report.errors.description)
            XCTAssertTrue(changed.report.losses.contains { $0.contains("mesh or slot count") })
            XCTAssertEqual(changed.meshes.first?.slots,updated.materialSlots)
            XCTAssertTrue(changed.slotOverrides.isEmpty)
        }

        edited = converted
        edited.unknownOptionalJSON["scene:future"] = Data("true".utf8)
        XCTAssertTrue(BlendSavePlan(edited).report.isBlocked)
        let raw = try XCTUnwrap(converted.unknownOptionalJSON[BlendSlotLinks.key])
        let valid = String(decoding:raw,as:UTF8.self)
        let user = BlendSlotLinks.User(id:object.id,flags:"10")
        for invalid in [Data("[]".utf8),
                        Data(valid.replacingOccurrences(of:"\"10\"",with:"\"12\"").utf8),
                        Data(valid.replacingOccurrences(of:"\"10\"",with:"\"1\"").utf8),
                        Data(valid.replacingOccurrences(of:"\"flags\":",with:"\"extra\":1,\"flags\":").utf8),
                        try BlendSlotLinks.encode([.init(mesh:current.meshID,defaults:[nil,nil],users:[user,user])])] {
            edited = converted
            edited.unknownOptionalJSON[BlendSlotLinks.key] = invalid
            XCTAssertTrue(BlendSavePlan(edited).report.isBlocked)
        }
    }

    func testDistinctSharedMeshSlotOverrides() throws {
        var doc = DocumentSnapshot.makeDefault()
        let base = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(base.kind.meshData)
        let original = data.materialSlots
        let copper = MaterialResource(name:"Copper")
        doc.materials[copper.id] = copper
        data.materialSlots = [copper.id]
        let twin = SceneObject(name:"Twin",collectionID:doc.rootCollectionID,kind:.mesh(data))
        doc.objectOrder.append(twin.id)
        doc.objects[twin.id] = twin
        doc.collections[twin.collectionID]?.objectIDs.append(twin.id)
        let plan = BlendSavePlan(doc)
        XCTAssertFalse(plan.report.isBlocked)
        let result = try convert(BlendWriter(plan:plan).encode())
        let a = try XCTUnwrap(result.objects.values.first { $0.name == base.name }?.kind.meshData)
        let b = try XCTUnwrap(result.objects.values.first { $0.name == twin.name }?.kind.meshData)
        XCTAssertEqual(a.meshID,b.meshID)
        XCTAssertEqual(a.materialSlots.compactMap { $0.flatMap { result.materials[$0]?.name } },
                       original.compactMap { $0.flatMap { doc.materials[$0]?.name } })
        XCTAssertEqual(b.materialSlots.compactMap { $0.flatMap { result.materials[$0]?.name } },["Copper"])
        data.materialSlots = []
        doc.objects[twin.id]?.kind = .mesh(data)
        XCTAssertTrue(BlendSave.preflight(snapshot:doc).isBlocked)
    }
}
