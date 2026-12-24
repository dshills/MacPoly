import Metal
import os
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyMetal
import PolyStorage
import XCTest

/// ANIM-03. Each render route is asked which camera it used for each frame.
final class CameraMarkerRenderTests: XCTestCase {
    /// Records cameras instead of drawing.
    private final class CameraLog: FrameRenderBackend {
        let rendererBuild = "camera-log"
        private let mock = MockFrameRenderBackend()
        private let seen = OSAllocatedUnfairLock(initialState: [Int: ObjectID]())
        var cameras: [Int: ObjectID] { seen.withLock { $0 } }

        func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool) throws -> Data {
            let frame = TimeClock.nearestFrame(forTicks: packet.evaluatedTick, fps: 24)
            seen.withLock { $0[frame] = packet.activeCamera.objectID }
            return try mock.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                                        transparentBackground: transparentBackground)
        }
    }

    /// Wide is the active camera. Close takes over at frame 3 and Top at frame 5.
    private struct Shot {
        var doc = DocumentSnapshot.makeDefault()
        let wide: ObjectID, close = ObjectID(), top = ObjectID(), clip = ClipID()

        init() throws {
            let start = doc
            wide = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.cameraData != nil })
            let source = try XCTUnwrap(doc.objects[wide])
            for (id, name, eye) in [(close, "Close", SIMD3<Double>(0, 1, 3)), (top, "Top", SIMD3<Double>(0.1, 6, 0.1))] {
                doc.objects[id] = SceneObject(id: id, name: name, collectionID: source.collectionID,
                                              transform: CameraMath.cameraWorldTransform(eye: eye, target: .zero), kind: source.kind)
                doc.objectOrder.append(id)
                doc.collections[source.collectionID]?.objectIDs.append(id)
            }
            doc.renderSettings = RenderSettings(width: 64, height: 48, samplesPerPixel: 1, activeCameraID: wide, activeClipID: clip)
            doc.clips[clip] = AnimationClip(id: clip, name: "Shot", fps: 24, startFrame: 0, endFrame: 7)
            doc = try mark([(3, close), (5, top)])
        }

        func mark(_ cuts: [(frame: Int, camera: ObjectID?)]) throws -> DocumentSnapshot {
            try apply(.setMarkers(clipID: clip, markers: cuts.map {
                ActionMarker(name: "Cut \($0.frame)", tick: TimeClock.frameToTicks(frame: $0.frame, fps: 24), camera: $0.camera)
            }))
        }

        func apply(_ command: DocumentCommand) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        }
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CameraMarkers-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func render(_ doc: DocumentSnapshot, camera: ObjectID? = nil, settings: RenderSettings? = nil, _ target: RenderOutputTarget,
                        policy: RenderCollisionPolicy = .refuseExisting) throws -> (log: CameraLog, preflight: RenderPreflightSummary) {
        let log = CameraLog()
        let request = RenderJobRequest(snapshot: doc, cameraID: camera, settings: settings, target: target, collisionPolicy: policy,
                                       rendererBuild: log.rendererBuild)
        let preflight = try RenderJobRunner.preflight(request: request)
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: preflight, backend: log)
        XCTAssertEqual(result.state, .completed)
        return (log, preflight)
    }

    func testSequencesChangeCameraAtMarkers() throws {
        let shot = try Shot()
        // The app's movie export renders this same kind of sequence before it encodes.
        let run = try render(shot.doc, .sequence(startFrame: 0, endFrame: 6, outputDirectory: folder(), filenamePrefix: "F"))
        XCTAssertEqual(run.log.cameras, [0: shot.wide, 1: shot.wide, 2: shot.wide, 3: shot.close, 4: shot.close, 5: shot.top, 6: shot.top])
        XCTAssertEqual(run.preflight.resolvedCameraID, shot.wide)
        let late = try render(shot.doc, .sequence(startFrame: 4, endFrame: 5, outputDirectory: folder(), filenamePrefix: "F"))
        XCTAssertEqual(late.log.cameras, [4: shot.close, 5: shot.top])
        XCTAssertEqual(late.preflight.resolvedCameraID, shot.close)
    }

    func testStillsUseTheMarkerCamera() throws {
        let shot = try Shot()
        for (frame, camera) in [(2, shot.wide), (3, shot.close), (7, shot.top)] {
            let run = try render(shot.doc, .singleFrame(frame: frame, outputURL: folder().appendingPathComponent("a.png")))
            XCTAssertEqual(run.log.cameras, [frame: camera])
            XCTAssertEqual(run.preflight.resolvedCameraID, camera)
        }
    }

    func testAnExplicitCameraWins() throws {
        let shot = try Shot()
        let target = try RenderOutputTarget.sequence(startFrame: 2, endFrame: 5, outputDirectory: folder(), filenamePrefix: "F")
        XCTAssertEqual(Set(try render(shot.doc, camera: shot.wide, target).log.cameras.values), [shot.wide])
        // Settings that name another camera than the document are a choice too.
        var settings = shot.doc.renderSettings
        settings.activeCameraID = shot.top
        let other = try RenderOutputTarget.sequence(startFrame: 2, endFrame: 5, outputDirectory: folder(), filenamePrefix: "F")
        XCTAssertEqual(Set(try render(shot.doc, settings: settings, other).log.cameras.values), [shot.top])
        let missing = RenderJobRequest(snapshot: shot.doc, cameraID: ObjectID(), target: other)
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: missing))
    }

    func testResumeRefusesFramesOfAnotherCameraChoice() throws {
        let shot = try Shot()
        let target = try RenderOutputTarget.sequence(startFrame: 0, endFrame: 5, outputDirectory: folder(), filenamePrefix: "F")
        _ = try render(shot.doc, target)
        XCTAssertEqual(try render(shot.doc, target, policy: .resume).log.cameras, [:], "Everything is reused")
        XCTAssertThrowsError(try render(shot.doc, camera: shot.wide, target, policy: .resume))
        XCTAssertThrowsError(try render(shot.mark([(4, shot.close)]), target, policy: .resume))
    }

    func testDeletingACameraReturnsToTheOneBefore() throws {
        let shot = try Shot()
        let doc = try shot.apply(.deleteObjects(objectIDs: [shot.top], keepChildren: false))
        XCTAssertEqual(doc.clips[shot.clip]?.action?.markers.map(\.camera), [shot.close, nil])
        let run = try render(doc, .sequence(startFrame: 2, endFrame: 6, outputDirectory: folder(), filenamePrefix: "F"))
        XCTAssertEqual(run.log.cameras, [2: shot.wide, 3: shot.close, 4: shot.close, 5: shot.close, 6: shot.close])
        let none = try shot.apply(.deleteObjects(objectIDs: [shot.top, shot.close, shot.wide], keepChildren: false))
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: .init(snapshot: none, target: .singleFrame(
            frame: 4, outputURL: folder().appendingPathComponent("a.png")))))
    }

    func testDeliveryCutsWinOverMarkers() throws {
        let shot = try Shot(), root = try folder()
        _ = try PackageWriter().write(snapshot: shot.doc, to: root.appendingPathComponent("Source.macpoly"))
        func deliver(_ item: DeliveryShot) throws -> [Int: ObjectID] {
            let log = CameraLog()
            _ = try DeliveryRunner.run(DeliveryPlan(package: "Source.macpoly", generation: item.name, width: 64, height: 48,
                                                    shots: [item], rate: .init(24)), root: root, backend: log)
            return log.cameras
        }
        XCTAssertEqual(try deliver(.init(name: "Markers", start: 2, end: 5)),
                       [2: shot.wide, 3: shot.close, 4: shot.close, 5: shot.top])
        XCTAssertEqual(try deliver(.init(name: "Cut", start: 2, end: 5, cuts: [.init(frame: 4, camera: shot.wide)])),
                       [2: shot.wide, 3: shot.close, 4: shot.wide, 5: shot.wide])
        XCTAssertEqual(try deliver(.init(name: "Chosen", start: 2, end: 5, camera: shot.top)),
                       [2: shot.top, 3: shot.top, 4: shot.top, 5: shot.top])
    }

    func testAShutterKeepsTheCameraItOpenedWith() throws {
        let shot = try Shot()
        // The marker lies halfway between frames 2 and 3, inside the shutter of frame 2.
        let half = (TimeClock.frameToTicks(frame: 2, fps: 24) + TimeClock.frameToTicks(frame: 3, fps: 24)) / 2
        let doc = try shot.apply(.setMarkers(clipID: shot.clip, markers: [.init(name: "Cut", tick: half, camera: shot.close)]))
        let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16)
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false, motionBlurShutter: 1)
        func cameras(_ doc: DocumentSnapshot, frame: Int) throws -> [ObjectID?] {
            var seen = [ObjectID?]()
            let cpu = CPUPathTracer()
            _ = try TemporalTransport.render(snapshot: doc, clipID: shot.clip, frame: frame, settings: settings, plan: plan,
                                             backend: "cpu", strata: 4, consume: { _ in }) { packet, batch, crop, deliver in
                seen.append(packet.activeCamera.objectID)
                _ = try cpu.renderTiles(packet: packet, settings: batch, plan: crop, consume: deliver)
            }
            return seen
        }
        func held(_ frame: Int) -> DocumentSnapshot { doc.holdingCamera(doc.shotCamera(clipID: shot.clip, frame: frame), clipID: shot.clip) }
        XCTAssertEqual(try cameras(held(2), frame: 2), Array(repeating: shot.wide, count: 4))
        XCTAssertEqual(try cameras(held(3), frame: 3), Array(repeating: shot.close, count: 4))
    }

    func testDenoisingKeepsNothingAcrossACut() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("Metal ray tracing unavailable.") }
        let shot = try Shot(), evaluator = SceneEvaluator()
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: true)
        func packet(_ frame: Int) -> RenderPacket { evaluator.evaluate(snapshot: shot.doc, clipID: shot.clip, frame: frame, quality: .full, aspectRatio: 4 / 3) }
        func picture(_ tracer: MetalPathTracer, _ packet: RenderPacket) throws -> [UInt8] {
            Array(try tracer.renderFrame(packet: packet, width: 128, height: 96, settings: settings).rgba8SRGBBytes)
        }
        let running = try MetalPathTracer(device: device)
        let before = try picture(running, packet(2)), after = try picture(running, packet(3))
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(after, try picture(MetalPathTracer(device: device), packet(3)), "The frame after a cut is the same as one rendered alone")
    }

    func testScenesWithoutCameraMarkersAreUnchanged() throws {
        var shot = try Shot()
        shot.doc = try shot.mark([(3, nil)])
        XCTAssertTrue(shot.doc.cameraCuts(clipID: shot.clip).isEmpty)
        XCTAssertEqual(shot.doc.holdingCamera(shot.wide, clipID: shot.clip), shot.doc)
        let run = try render(shot.doc, .sequence(startFrame: 2, endFrame: 4, outputDirectory: folder(), filenamePrefix: "F"))
        XCTAssertEqual(Set(run.log.cameras.values), [shot.wide])
        shot.doc = try shot.apply(.setActiveCamera(nil))
        let automatic = try render(shot.doc, .singleFrame(frame: 3, outputURL: folder().appendingPathComponent("a.png")))
        XCTAssertEqual(automatic.log.cameras, [3: shot.wide], "Without a choice, the first camera of the scene")
    }
}
