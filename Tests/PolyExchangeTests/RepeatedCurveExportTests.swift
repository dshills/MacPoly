import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyExchange
import simd
import XCTest

/// Keys in the first second, a clip of three seconds, and curves that go on by themselves.
final class RepeatedCurveExportTests: XCTestCase {
    private let second = TimeClock.ticksPerSecond

    private func scene(_ mode: TrackExtrapolation) throws -> (doc: DocumentSnapshot, clip: AnimationClip, box: ObjectID) {
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        doc.objects[box]?.name = "Crate"
        let clip = AnimationClip(name: "Loop", endFrame: 72, tracks: [.init(target: .objectTranslation(box), keyframes: [
            .init(tick: 0, value: .vec3(.zero)), .init(tick: second, value: .vec3([4, 0, 0]))], extrapolation: mode)])
        doc.clips = [clip.id: clip]
        doc.renderSettings.activeClipID = clip.id
        return (doc, clip, box)
    }

    private func x(_ doc: DocumentSnapshot, _ time: Double) throws -> Double {
        let clip = try XCTUnwrap(doc.clips.values.first), box = try XCTUnwrap(doc.objects.values.first { $0.name.hasPrefix("Crate") })
        let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, tick: TimeClock.secondsToTicks(time))
        return try XCTUnwrap(pose.objectTransforms[box.id]).translation.x
    }

    private let modes: [TrackExtrapolation] = [.cycle, .pingPong, .continueSlope, .cycleOffset]

    func testGLBKeepsWhatFollowsTheKeys() throws {
        for mode in modes {
            let (doc, _, _) = try scene(mode)
            let report = GLBExporter.preflightGLBExport(snapshot: doc)
            XCTAssertTrue(report.requiredLossCodes.contains(.animation), "Sampling must be named for \(mode).")
            let data = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data
            let back = try GLBImporter.importGLB(data: data).snapshot
            for time in [0.5, 1.25, 1.75, 2.25, 2.75] { XCTAssertEqual(try x(back, time), try x(doc, time), accuracy: 1e-4, "\(mode) at \(time)") }
        }
    }

    func testFBXSamplesWhatFollowsTheKeys() throws {
        for mode in modes {
            let (doc, clip, box) = try scene(mode)
            let written = FBXExporter(doc, options: .init(convention: .unreal))
            XCTAssertFalse(written.report.isBlocked)
            let out = try XCTUnwrap(written.scene.clips.first)
            XCTAssertEqual(out.times.count, 73)
            let node = try XCTUnwrap(written.scene.nodes.firstIndex { $0.name == "Crate" })
            let moved = try XCTUnwrap(out.transforms.first { $0.node == node && $0.channel == .translation }).values
            let unit = moved[24] - moved[0]
            XCTAssertGreaterThan(simd_length(unit), 0.1)
            for frame in [30, 42, 54, 66] {
                let expected = try XCTUnwrap(AnimationEvaluator.evaluate(snapshot: doc, clipID: clip.id, frame: frame).objectTransforms[box]).translation.x / 4
                XCTAssertEqual(simd_dot(moved[frame] - moved[0], unit) / simd_length_squared(unit), expected, accuracy: 1e-5, "\(mode) at \(frame)")
            }
        }
    }

    func testUSDSamplesWhatFollowsTheKeys() throws {
        for mode in modes {
            let (doc, clip, box) = try scene(mode)
            let samples = try XCTUnwrap(ConstrainedMotion.sample(snapshot: doc, clip: clip, objectIDs: [box])[box])
            for frame in [12, 30, 42, 54, 66] {
                let sample = try XCTUnwrap(samples.last { $0.tick <= clip.tick(atFrame: frame) })
                let next = samples.first { $0.tick >= clip.tick(atFrame: frame) } ?? sample
                let share = next.tick == sample.tick ? 0 : Double(clip.tick(atFrame: frame) - sample.tick) / Double(next.tick - sample.tick)
                let value = sample.transform.translation.x + (next.transform.translation.x - sample.transform.translation.x) * share
                XCTAssertEqual(value, try x(doc, Double(frame) / 24), accuracy: 1e-4, "\(mode) at \(frame)")
            }
        }
    }

    func testUSDKeepsTheJumpOfACycle() throws {
        for joined in [true, false] {
            var (doc, clip, box) = try scene(.cycle)
            if joined { clip.tracks[0].keyframes.append(.init(tick: 2 * second, value: .vec3(.zero))) }
            doc.clips[clip.id] = clip
            var options = USDExportOptions(selectedObjectIDs: [box], clipID: clip.id)
            options.approvedLosses = USDExporter.preflightUSDExport(snapshot: doc, options: options).requiredLossCodes
            let text = try USDExporter.exportUSDA(snapshot: doc, options: options).0
            XCTAssertTrue(text.contains("60: (2, 0, 0)"), "Frame 60 is half way into a run.")
        }
    }

    /// A jump lasts one tick in the samples, wherever it comes from.
    func testJumpsOfRepeatedCurvesAreSampledExactly() throws {
        func assertExact(_ doc: DocumentSnapshot, _ clip: AnimationClip, _ box: ObjectID, line: UInt = #line) throws {
            let samples = try XCTUnwrap(ConstrainedMotion.sample(snapshot: doc, clip: clip, objectIDs: [box])[box])
            XCTAssertLessThan(samples.count, 400, line: line)
            for step in 0...(72 * 4) {
                let at = Int64(step) * second / 96
                let i = try XCTUnwrap(samples.lastIndex { $0.tick <= at }), a = samples[i], b = samples[min(i + 1, samples.count - 1)]
                let u = b.tick > a.tick ? Double(at - a.tick) / Double(b.tick - a.tick) : 0
                let value = a.transform.translation.x + (b.transform.translation.x - a.transform.translation.x) * u
                XCTAssertEqual(value, try x(doc, Double(step) / 96), accuracy: 1e-4, "Quarter \(step)", line: line)
            }
        }
        for mode in modes {
            var (doc, clip, box) = try scene(mode)
            clip.tracks[0].keyframes.insert(.init(tick: second / 3, value: .vec3([1, 0, 0]), interpolation: .step), at: 1)
            clip.tracks[0].keyframes.insert(.init(tick: second * 2 / 3, value: .vec3([3, 0, 0])), at: 2)
            // The keys start later, so that runs before them count too.
            for i in clip.tracks[0].keyframes.indices { clip.tracks[0].keyframes[i].tick += second * 5 / 4 }
            doc.clips = [clip.id: clip]
            try assertExact(doc, clip, box)
            // The same curve inside a strip at double speed.
            var strip = ActionStrip(clip: clip)
            strip.repeats = 2
            clip.action = ActionSettings(layers: [ActionLayer(name: "Base", strips: [strip])])
            doc.clips = [clip.id: clip]
            try assertExact(doc, clip, box)
        }
    }

    /// Runs that are shorter than any frame can show are refused, not sampled forever.
    func testCountlessJumpsAreRefused() throws {
        var (doc, clip, box) = try scene(.cycle)
        clip.tracks[0].keyframes[1].tick = 3
        doc.clips = [clip.id: clip]
        XCTAssertThrowsError(try ConstrainedMotion.sample(snapshot: doc, clip: clip, objectIDs: [box])) {
            XCTAssertTrue("\($0)".contains("Motion sampling limit"), "\($0)")
        }
    }

    func testBlenderFileKeepsWhatFollowsTheKeys() throws {
        for mode in modes {
            let (doc, _, _) = try scene(mode)
            let plan = BlendSavePlan(doc)
            XCTAssertFalse(plan.report.isBlocked, plan.report.errors.description)
            let project = try BlendProject(source: URL(fileURLWithPath: "Loop.blend"), data: BlendWriter(plan: plan).encode())
            let back = try project.convert(acceptLosses: true)
            for time in [0.5, 1.25, 1.75, 2.25, 2.75] { XCTAssertEqual(try x(back, time), try x(doc, time), accuracy: 1e-4, "\(mode) at \(time)") }
        }
    }

    func testBVHSamplesWhatFollowsTheKeys() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let hip = JointNode(name: "Hip"), rig = SkeletonResource(name: "Rig", joints: [hip])
        let target = Quatd(axis: [0, 0, 1], angleDegrees: 60)
        let clip = AnimationClip(name: "Loop", endFrame: 72, tracks: [.init(target: .jointRotation(rig.id, hip.id), keyframes: [
            .init(tick: 0, value: .quat(.identity)), .init(tick: second, value: .quat(target))], extrapolation: .cycle)])
        doc.skeletons[rig.id] = rig
        doc.clips[clip.id] = clip
        let out = try BVHMotion.encode(doc, skeletonID: rig.id, clipID: clip.id, coordinates: .init(up: .y, unit: .metres))
        XCTAssertEqual(out.sampleCount, 73)
        let rows = String(decoding: out.data, as: UTF8.self).split(separator: "\n").suffix(73).map { $0.split(separator: " ").compactMap { Double($0) } }
        XCTAssertEqual(rows[36], rows[12])
        XCTAssertNotEqual(rows[36], rows[24])
    }
}
