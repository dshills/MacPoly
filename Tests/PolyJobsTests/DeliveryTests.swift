import AVFoundation
import Foundation
import ImageIO
import PolyCore
import PolyStorage
import XCTest
@testable import PolyJobs

final class DeliveryTests: XCTestCase {
    private func fixture(count: Int = 48) throws -> (URL, DeliveryPlan) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: root.appendingPathComponent("Turn.macpoly"))
        return (root, .init(package: "Turn.macpoly", generation: "Review", width: 64, height: 64,
                          shots: [.init(name: "Turn", start: 0, end: count - 1)], rate: try .init(24)))
    }

    func testPathTracedSourceSampleRangeIsIndependentOfGraphOutputFormat() throws {
        var (_, plan) = try fixture(count: 1)
        plan.samples = 32
        XCTAssertThrowsError(try plan.validate())
        plan.shots[0].image = .exr
        plan.shots.append(.init(name: "Grade", start: 0, end: 0, graph: "grade.json", output: "Result"))
        XCTAssertNoThrow(try plan.validate())
        plan.samples = 4097
        XCTAssertThrowsError(try plan.validate())
    }

    func testOnlySourceEXRAddsTracingToQuickDeliveryIdentity() throws {
        var plan = DeliveryPlan(package: "Turn.macpoly", generation: "Review", width: 64, height: 64,
                                shots: [.init(name: "Turn", start: 0, end: 0)], rate: try .init(24))
        let backend = MockFrameRenderBackend()
        let previous = "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v11/\(backend.engineName)/delivery-1"
        func identity() -> String { DeliveryRunner.rendererIdentity(plan, backend: backend, glow: "") }
        XCTAssertEqual(identity(), previous)
        plan.shots.append(.init(name: "Grade", start: 0, end: 0, image: .exr, graph: "grade.json", output: "Result"))
        XCTAssertEqual(identity(), previous)
        plan.shots[0].image = .exr
        XCTAssertEqual(identity(), previous + "/exr-vn")
        plan.version = 3
        plan.engine = .raster
        plan.tracing = .init(enableDenoiser: true, motionBlurShutter: 0.5)
        let current = identity()
        XCTAssertEqual(current, previous + "/exr-do")
        let restored = try JSONDecoder().decode(DeliveryPlan.self, from: JSONEncoder().encode(plan))
        try restored.validate()
        XCTAssertEqual(DeliveryRunner.rendererIdentity(restored, backend: MockFrameRenderBackend(), glow: ""), current)
    }

    func testResumeRejectsEarlierRendererInStagedAndPublishedDeliveries() throws {
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v2",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v3",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v4",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v5",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v6",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v7",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v8",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v9",
                                current: RenderJobRequest.defaultRendererBuild)
        try checkDeliveryResume(previous: "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v10",
                                current: RenderJobRequest.defaultRendererBuild)
        // Neither parent's lighting results are interchangeable with the combined renderer.
        let base = PathTracedFrameRenderBackend.defaultRendererBuild
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for denoise in [false, true] {
            let settings = PathTracerSettings(enableDenoiser: denoise)
            let digest = RenderSequenceManifest.sha256Hex(try encoder.encode(settings))
            let current = try PathTracedFrameRenderBackend.sequenceBuild(base, settings: settings)
            for tag in denoise ? ["df", "dg", "dm", "dn"] : ["vf", "vg", "vl", "vm"] {
                let previous = "\(base)-metal-visibility-\(tag)-\(digest)"
                try checkDeliveryResume(previous: previous, current: current)
            }
        }
    }

    func testDeliveryRequiresByteExactRendererBuild() throws {
        try checkDeliveryResume(previous: "Caf\u{e9}", current: "Cafe\u{301}")
    }

    private func checkDeliveryResume(previous: String, current build: String) throws {
        let (root, plan) = try fixture(count: 2)
        let files = DeliveryFiles(root: root, plan: plan)
        func contents(_ folder: URL) throws -> [String: Data] {
            let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            return try Dictionary(uniqueKeysWithValues: entries.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
        func refuse(_ folder: URL) throws {
            let original = try contents(folder)
            let current = MockFrameRenderBackend(rendererBuild: build)
            XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, resume: true, backend: current)) { error in
                XCTAssertTrue((error as? DeliveryError)?.errorDescription?.contains("Stale delivery") == true)
            }
            XCTAssertEqual(current.renderedCallCount, 0)
            XCTAssertEqual(try contents(folder), original)
        }

        // Use the writer and a valid receipt. Editing delivery.json would invalidate the receipt seed.
        let old = MockFrameRenderBackend(rendererBuild: previous)
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, backend: old, boundary: { point in
            if point == .afterReceipt { throw CancellationError() }
        })) { XCTAssertTrue($0 is CancellationError) }
        try refuse(files.stage)
        let completed = try DeliveryRunner.run(plan, root: root, resume: true, backend: old)
        XCTAssertEqual(completed.reused, 1)
        try refuse(files.final)
        let verified = try DeliveryRunner.run(plan, root: root, resume: true, backend: old)
        XCTAssertEqual(verified.reused, 2)
        XCTAssertEqual(old.renderedCallCount, 2)

        var fresh = plan
        fresh.generation = "Current"
        let current = MockFrameRenderBackend(rendererBuild: build)
        XCTAssertThrowsError(try DeliveryRunner.run(fresh, root: root, backend: current, boundary: { point in
            if point == .afterReceipt { throw CancellationError() }
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try DeliveryRunner.run(fresh, root: root, resume: true, backend: current).reused, 1)
        let resumed = try DeliveryRunner.run(fresh, root: root, resume: true, backend: current)
        XCTAssertEqual(resumed.reused, 2)
        XCTAssertEqual(current.renderedCallCount, 2)
    }

    func testTurn48InterruptAndResumeAtEveryFrameBoundary() throws {
        let (root, initial) = try fixture()
        let reference = try DeliveryRunner.run(initial, root: root, backend: MockFrameRenderBackend())
        XCTAssertEqual(reference.frames, 48)
        let cuts: [DeliveryBoundary] = [.beforeManifest, .afterManifest, .beforeFrame, .afterFrame, .beforeReceipt,
                                        .afterReceipt, .beforeSeal, .afterSeal, .beforePublish, .afterPublish]
        for cut in cuts {
            var plan = initial
            plan.generation = cut.rawValue
            let token = RenderCancellationToken()
            var completed = 0
            XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, backend: MockFrameRenderBackend(),
                cancellation: token, progress: { _, done, _, _ in completed = done }, boundary: { event in
                    if event == cut && (completed == 16 ||
                        ![DeliveryBoundary.beforeFrame, .afterFrame, .beforeReceipt, .afterReceipt].contains(event)) {
                        token.cancel()
                        if event == .afterPublish { throw CancellationError() }
                    }
                }))
            let published = root.appendingPathComponent(plan.generation)
            XCTAssertEqual(FileManager.default.fileExists(atPath: published.path), cut == .afterPublish)
            let retry = MockFrameRenderBackend()
            let result = try DeliveryRunner.run(plan, root: root, resume: true, backend: retry)
            XCTAssertEqual(result.reused + retry.renderedCallCount, 48)
            if cut == .afterReceipt { XCTAssertEqual(result.reused, 17) }
            if cut == .afterFrame { XCTAssertEqual(result.reused, 16) }
            for frame in 0..<48 {
                let file = String(format: "Turn-%04d.png", frame)
                let expected = try Data(contentsOf: root.appendingPathComponent("Review/" + file))
                XCTAssertEqual(try Data(contentsOf: published.appendingPathComponent(file)), expected)
            }
        }
    }

    func testRejectsStaleInputsCollisionsAndUnsafePathsAndRepairsPartialFrames() throws {
        let (root, initial) = try fixture(count: 5)
        var invalid = initial
        invalid.filename = "frame"
        XCTAssertThrowsError(try invalid.validate())
        invalid.filename = "../shot-{frame}"
        XCTAssertThrowsError(try invalid.validate())
        let token = RenderCancellationToken()
        XCTAssertThrowsError(try DeliveryRunner.run(initial, root: root, backend: MockFrameRenderBackend(),
            cancellation: token, progress: { _, done, _, _ in if done == 4 { token.cancel() } }))
        var changed = initial
        changed.width *= 2
        XCTAssertThrowsError(try DeliveryRunner.run(changed, root: root, resume: true, backend: MockFrameRenderBackend()))
        XCTAssertThrowsError(try DeliveryRunner.run(initial, root: root, backend: MockFrameRenderBackend()))
        let damaged = root.appendingPathComponent(".Review.partial/Turn-0001.png")
        try Data([1, 2, 3]).write(to: damaged)
        let retry = MockFrameRenderBackend()
        let result = try DeliveryRunner.run(initial, root: root, resume: true, backend: retry)
        XCTAssertEqual(result.reused, 3)
        XCTAssertEqual(retry.renderedFrames, [1, 4])
        XCTAssertThrowsError(try DeliveryRunner.run(initial, root: root, backend: retry))
        _ = try PackageWriter().write(snapshot: .makeDefault(name: "Revision"), to: root.appendingPathComponent(initial.package))
        XCTAssertThrowsError(try DeliveryRunner.run(initial, root: root, resume: true, backend: retry))
    }

    func testQuickProjectMaskRevisionsFollowLiveRenderRequirements() throws {
        var (root, plan) = try fixture(count: 1)
        var snapshot = DocumentSnapshot.makeDefault()
        var effect = CompositeEffect(.objectMask, ["offset": .int(1)])
        effect.targets = [try XCTUnwrap(snapshot.objects.values.first { $0.name == "Cube" }).id.rawValue]
        let mask = CompositeNode(.effect(effect))
        var graph = CompositeGraph(canvas: .init(width: 64, height: 64), nodes: [mask], links: [],
                                   outputs: [.init("Output", node: mask.id)])
        graph.isActive = true
        snapshot.compositeGraph = graph
        plan.package = "Masked.macpoly"
        _ = try PackageWriter().write(snapshot: snapshot, to: root.appendingPathComponent(plan.package))

        // Interrupt before any rendering. A plain Quick identity here would accept old coverage.
        let backend = MockFrameRenderBackend()
        let plain = DeliveryRunner.rendererIdentity(plan, backend: backend, glow: "")
        let revision = PathTracedFrameRenderBackend.visibilityRevision(.init(enableDenoiser: false))
        let metadata = DeliveryFiles(root: root, plan: plan).stage.appendingPathComponent("delivery.json")
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, backend: backend, boundary: { point in
            if point == .afterManifest { throw CancellationError() }
        })) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        let json = try String(contentsOf: metadata, encoding: .utf8)
        let live = plain + "/mask-" + revision
        XCTAssertTrue(json.contains(live))
        // No receipts yet. Restore just the old identity, leaving the input and shot plan intact.
        let legacy = Data(json.replacingOccurrences(of: live, with: plain).utf8)
        try legacy.write(to: metadata)
        let untouched = CompositeFixture.Untouched()
        let checked = CompositedFrameBackend(wrapping: backend, films: untouched, resolve: untouched)
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, resume: true, backend: checked)) { error in
            XCTAssertTrue((error as? DeliveryError)?.errorDescription?.contains("Stale delivery") == true, "\(error)")
        }
        XCTAssertEqual(try Data(contentsOf: metadata), legacy)

        func identity() -> String { DeliveryRunner.rendererIdentity(plan, backend: backend, glow: "", graph: graph) }
        plan.version = 3
        plan.tracing = .init(enableDenoiser: true)
        XCTAssertEqual(identity(), live)
        plan.compositing = false
        XCTAssertEqual(identity(), plain)
        plan.compositing = true
        plan.shots.append(.init(name: "Grade", start: 0, end: 0, graph: "grade.json", output: "Result",
                                inputs: ["Plate": "Turn"]))
        XCTAssertEqual(identity(), plain) // A shot feeding another graph stays raw.
        plan.shots.removeLast()
        graph.nodes[0].operation = .effect(CompositeEffect(.objectMask))
        XCTAssertEqual(identity(), plain)
        graph.nodes[0] = mask
        let other = CompositeNode(.input(.init("Render")))
        graph.nodes.append(other)
        graph.outputs = [.init("Output", node: other.id)]
        XCTAssertEqual(identity(), plain)
    }

    func testTemporalDependenciesCyclesMissingFramesAndSourceCuts() throws {
        let (_, initial) = try fixture(count: 3)
        var plan = initial
        plan.shots.insert(.init(name: "Grade", start: 1, end: 2), at: 0)
        let inputs = [DeliverySchedule.Link(source: "Turn", offset: -1), .init(source: "Turn", offset: 0)]
        let schedule = try DeliverySchedule(plan: plan, links: ["Grade": inputs])
        XCTAssertEqual(schedule.tasks.last, .init(shot: "Grade", frame: 2))
        XCTAssertEqual(schedule.dependencies[.init(shot: "Grade", frame: 1)]?.map(\.frame), [0, 1])
        XCTAssertThrowsError(try DeliverySchedule(plan: plan, links: ["Grade": [.init(source: "Turn", offset: 1)]]))
        XCTAssertThrowsError(try DeliverySchedule(plan: plan, links: ["Grade": [.init(source: "Grade", offset: 0)]]))
        let first = ObjectID(), second = ObjectID()
        plan.shots[1].camera = first
        plan.shots[1].cuts = [.init(frame: 1, camera: second)]
        XCTAssertEqual(plan.shots[1].camera(at: 0), first)
        XCTAssertEqual(plan.shots[1].camera(at: 1), second)
    }

    func testCompositeShotWithNeighborFrameRejectsChangedGraph() throws {
        let (root, initial) = try fixture(count: 4)
        var plan = initial
        let source = CompositeNode(.input(.init("Base", frameOffset: -1)))
        let grade = CompositeNode(.exposure(stops: -0.5))
        let graph = CompositeGraph(canvas: .init(width: 64, height: 64), nodes: [source, grade],
            links: [source.link(to: grade)], outputs: [.init("Review", node: grade.id, format: .png)])
        let path = root.appendingPathComponent("graph.json")
        try graph.encoded().write(to: path)
        plan.shots.insert(.init(name: "Grade", start: 1, end: 4, graph: "graph.json",
                                output: "Review", inputs: ["Base": "Turn"]), at: 0)
        let result = try DeliveryRunner.run(plan, root: root, backend: MockFrameRenderBackend())
        XCTAssertEqual(result.frames, 8)
        let image = root.appendingPathComponent("Review/Grade-0004.png")
        XCTAssertNotNil(CGImageSourceCreateWithURL(image as CFURL, nil))
        var changed = graph
        changed.nodes[1].operation = .exposure(stops: 0.5)
        try changed.encoded().write(to: path)
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, resume: true, backend: MockFrameRenderBackend()))
    }
}

extension DeliveryTests {
    func testMovieBoundaryRecoveryAndRationalTimecode() async throws {
        let (root, initial) = try fixture(count: 6)
        var plan = initial
        plan.width = 192
        plan.height = 128
        plan.rate = try .init(24000, 1001)
        plan.transparent = true
        plan.shots[0].movie = .proRes4444
        plan.shots[0].timecodeStart = 86400
        for stage in [DeliveryBoundary.beforeMovie, .afterMovie] {
            plan.generation = stage.rawValue
            var reached = false
            XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, backend: MockFrameRenderBackend(),
                boundary: { if $0 == stage { reached = true; throw CancellationError() } }))
            XCTAssertTrue(reached)
            let retry = try DeliveryRunner.run(plan, root: root, resume: true, backend: MockFrameRenderBackend())
            XCTAssertEqual(retry.reused, 6)
            let movie = root.appendingPathComponent(stage.rawValue + "/Turn.mov")
            let asset = AVURLAsset(url: movie)
            let timing = try await asset.loadTracks(withMediaType: .timecode)
            XCTAssertEqual(timing.count, 1)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(CMTimeGetSeconds(duration), 6 * 1001 / 24000.0, accuracy: 0.0001)
            let video = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(video.first)
            let desc = try await track.load(.formatDescriptions)
            let subtype = CMFormatDescriptionGetMediaSubType(try XCTUnwrap(desc.first))
            XCTAssertEqual(subtype, kCMVideoCodecType_AppleProRes4444)
        }
    }
}

extension DeliveryTests {
    func testAssetPublicationCancelsOrFailsWithoutLeavingPartialFiles() throws {
        let parent = try fixture(count: 1).0
        let snapshot = DocumentSnapshot.makeDefault(name: "Model")
        let review = try AssetDelivery.Review(snapshot: snapshot)
        let fm = FileManager.default
        let expected = try fm.contentsOfDirectory(atPath: parent.path).sorted()
        for stop in [AssetDelivery.Step.glb, .usdz, .obj, .verify, .publish] {
            XCTAssertThrowsError(try AssetDelivery.publish(snapshot: snapshot, approved: review, in: parent) {
                if $0 == stop { throw CancellationError() }
            }) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: parent.path).sorted(), expected)
        }
        XCTAssertThrowsError(try AssetDelivery.publish(snapshot: snapshot, approved: review, in: parent) { step in
            if step == .verify {
                let stage = try XCTUnwrap(fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
                    .first { $0.lastPathComponent.hasPrefix(".macpoly-") })
                try Data([0]).write(to: stage.appendingPathComponent("Model.glb"))
            }
        })
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: parent.path).sorted(), expected)
        let target = try AssetDelivery.publish(snapshot: snapshot, approved: review, in: parent)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.path).sorted(),
                       ["Model-delivery.json", "Model.glb", "Model.obj", "Model.usdz"])
        let manifest = try Data(contentsOf: target.appendingPathComponent("Model-delivery.json"))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: manifest) as? [String:String])
        for ext in ["glb", "obj", "usdz"] {
            XCTAssertEqual(fields[ext + "SHA256"], try DeliveryFiles.digest(target.appendingPathComponent("Model." + ext)))
        }
        XCTAssertThrowsError(try AssetDelivery.publish(snapshot: snapshot, approved: review, in: parent))
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Model-delivery.json")), manifest)
    }

    func testAssetDeliveryRejectsUnsafeNameAndLateDestinationCollision() throws {
        let parent = try fixture(count: 1).0
        var snapshot = DocumentSnapshot.makeDefault(name: "../Escaped")
        let review = try AssetDelivery.Review(snapshot: snapshot)
        XCTAssertThrowsError(try AssetDelivery.publish(snapshot: snapshot, approved: review, in: parent))
        snapshot.name = "Chair"
        let final = parent.appendingPathComponent("Chair_Delivery")
        let sentinel = Data([1, 2, 3])
        XCTAssertThrowsError(try AssetDelivery.publish(snapshot: snapshot, approved: review, in: parent) { step in
            if step == .publish { try sentinel.write(to: final, options: .withoutOverwriting) }
        })
        XCTAssertEqual(try Data(contentsOf: final), sentinel)
    }
}
