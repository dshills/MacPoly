import XCTest
import AVFoundation
import CoreGraphics
import CoreMedia
import ImageIO
import Metal
import os
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry
import PolyMetal
import PolyStorage
@testable import PolyJobs

final class PolyJobsTests: XCTestCase {

    // MARK: - Temporary Workspace Management

    private func makeTempDirectory(name: String = #function) throws -> URL {
        let sanitized = name
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: " ", with: "_")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPolyJobsTests-\(sanitized)-\(UUID().uuidString.lowercased())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private func tempFilesInDirectory(_ dir: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        let items = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: []
        )
        return items.filter { $0.lastPathComponent.contains(".tmp.") }
    }

    private func decodePNGMetadata(_ data: Data) throws -> (width: Int, height: Int, colorSpaceName: String?, hasAlpha: Bool) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw XCTSkip("Failed to decode PNG data")
        }
        let csName = cg.colorSpace?.name as String?
        let hasAlpha: Bool = {
            switch cg.alphaInfo {
            case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
                return true
            default:
                return false
            }
        }()
        return (cg.width, cg.height, csName, hasAlpha)
    }

    // MARK: - Reference Animated Windmill Scene Builder (ACCEPTANCE.md T16)

    private struct WindmillFixture {
        var snapshot: DocumentSnapshot
        let towerID: ObjectID
        let rotorID: ObjectID
        let cameraID: ObjectID
        let clipID: ClipID
        let bladeMaterialID: MaterialID
    }

    private func makeWindmillFixture(
        width: Int = 160,
        height: Int = 90,
        samplesPerPixel: Int = 1,
        transparentBackground: Bool = false
    ) -> WindmillFixture {
        let rootCollectionID = CollectionID()
        let towerID = ObjectID()
        let rotorID = ObjectID()
        let tipID = ObjectID()
        let cameraID = ObjectID()
        let keyLightID = ObjectID()
        let fillLightID = ObjectID()
        let clipID = ClipID()

        let towerMeshID = MeshID()
        let bladeMeshID = MeshID()
        let tipMeshID = MeshID()

        let towerMesh = MeshHandle.cube(id: towerMeshID, size: SIMD3<Double>(2.0, 4.0, 2.0))
        let bladeMesh = MeshHandle.cube(id: bladeMeshID, size: SIMD3<Double>(0.35, 2.0, 0.08))
        let tipMesh = MeshHandle.cube(id: tipMeshID, size: SIMD3<Double>(0.18, 0.18, 0.18))

        let towerMat = MaterialResource(
            name: "StoneTower",
            baseColorFactor: SIMD4<Double>(0.72, 0.68, 0.62, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.75
        )
        let bladeMat = MaterialResource(
            name: "WindmillBlade",
            baseColorFactor: SIMD4<Double>(0.85, 0.55, 0.25, 1.0),
            metallicFactor: 0.05,
            roughnessFactor: 0.45
        )
        let tipMat = MaterialResource(
            name: "RedTip",
            baseColorFactor: SIMD4<Double>(0.9, 0.1, 0.1, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: 0.4
        )

        var objects: [ObjectID: SceneObject] = [:]
        var objectOrder: [ObjectID] = []

        // Tower centered on Y axis resting on Y = 0
        objects[towerID] = SceneObject(
            id: towerID,
            name: "Tower",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 0,
            transform: Transform(translation: SIMD3<Double>(0, 2.0, 0)),
            kind: .mesh(MeshObjectData(meshID: towerMeshID, materialSlots: [towerMat.id]))
        )
        objectOrder.append(towerID)

        // Rotor empty at (0, 3, 1.25)
        objects[rotorID] = SceneObject(
            id: rotorID,
            name: "Rotor",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 1,
            transform: Transform(translation: SIMD3<Double>(0, 3.0, 1.25)),
            kind: .empty
        )
        objectOrder.append(rotorID)

        // 4 linked blades at 0, 90, 180, 270 degrees around local +Z
        let angles: [Double] = [0, 90, 180, 270]
        for (idx, deg) in angles.enumerated() {
            let bladeID = ObjectID()
            let rad = deg * .pi / 180.0
            let offset = SIMD3<Double>(-sin(rad) * 1.25, cos(rad) * 1.25, 0)
            let rot = Quatd(axis: SIMD3<Double>(0, 0, 1), angleRadians: rad)
            objects[bladeID] = SceneObject(
                id: bladeID,
                name: "Blade_\(idx)",
                collectionID: rootCollectionID,
                parentID: rotorID,
                childOrder: idx,
                transform: Transform(translation: offset, rotation: rot),
                kind: .mesh(MeshObjectData(meshID: bladeMeshID, materialSlots: [bladeMat.id]))
            )
            objectOrder.append(bladeID)
        }

        // Red tip marker at rotor-local (0, 2.25, 0)
        objects[tipID] = SceneObject(
            id: tipID,
            name: "Tip",
            collectionID: rootCollectionID,
            parentID: rotorID,
            childOrder: 4,
            transform: Transform(translation: SIMD3<Double>(0, 2.25, 0)),
            kind: .mesh(MeshObjectData(meshID: tipMeshID, materialSlots: [tipMat.id]))
        )
        objectOrder.append(tipID)

        // Shot camera at (0, 3, 11) looking at (0, 3, 0), 28mm focal length
        let camTransform = CameraMath.cameraWorldTransform(
            eye: SIMD3<Double>(0, 3.0, 11.0),
            target: SIMD3<Double>(0, 3.0, 0)
        )
        objects[cameraID] = SceneObject(
            id: cameraID,
            name: "ShotCamera",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 5,
            transform: camTransform,
            kind: .camera(CameraData(
                projection: .perspective(focalLengthMM: 28.0),
                nearClip: 0.05,
                farClip: 500.0
            ))
        )
        objectOrder.append(cameraID)

        // Directional key light + fill light
        objects[keyLightID] = SceneObject(
            id: keyLightID,
            name: "KeyLight",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 6,
            transform: Transform(
                translation: SIMD3<Double>(6, 10, 8),
                rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-45, 30, 0))
            ),
            kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1.0, 0.97, 0.92), intensity: 6.0, castsShadows: true))
        )
        objectOrder.append(keyLightID)

        objects[fillLightID] = SceneObject(
            id: fillLightID,
            name: "FillLight",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 7,
            transform: Transform(translation: SIMD3<Double>(-5, 4, 6)),
            kind: .light(LightData(kind: .point, color: SIMD3<Double>(0.75, 0.85, 1.0), intensity: 35.0, range: 30.0, castsShadows: false))
        )
        objectOrder.append(fillLightID)

        // Turn clip at 24 fps, frames 0..47 with terminal key at 48 (0, 90, 180, 270, 360 deg around +Z)
        let keyFramesAndAngles: [(Int, Double)] = [
            (0, 0.0),
            (12, .pi * 0.5),
            (24, .pi),
            (36, .pi * 1.5),
            (48, .pi * 2.0)
        ]
        var rotKeys: [Keyframe] = []
        var prevQuat: Quatd? = nil
        for (frame, angle) in keyFramesAndAngles {
            var q = Quatd(axis: SIMD3<Double>(0, 0, 1), angleRadians: angle)
            if let prev = prevQuat {
                q = q.ensuredSignContinuity(relativeTo: prev)
            }
            prevQuat = q
            rotKeys.append(Keyframe(
                tick: TimeClock.frameToTicks(frame: frame, fps: 24),
                value: .quat(q),
                interpolation: .linear
            ))
        }

        let turnClip = AnimationClip(
            id: clipID,
            name: "Turn",
            fps: 24,
            startFrame: 0,
            endFrame: 47,
            terminalKeyFrame: 48,
            tracks: [
                AnimationTrack(target: .objectRotation(rotorID), keyframes: rotKeys)
            ]
        )

        let rootCollection = CollectionNode(
            id: rootCollectionID,
            name: "Scene",
            objectIDs: objectOrder
        )

        let settings = RenderSettings(
            width: width,
            height: height,
            samplesPerPixel: samplesPerPixel,
            transparentBackground: transparentBackground,
            activeCameraID: cameraID,
            activeClipID: clipID
        )

        let snapshot = DocumentSnapshot(
            generation: 1,
            revision: 1,
            name: "Windmill",
            displayUnit: .meters,
            rootCollectionID: rootCollectionID,
            collections: [rootCollectionID: rootCollection],
            objects: objects,
            objectOrder: objectOrder,
            meshes: [
                towerMeshID: towerMesh,
                bladeMeshID: bladeMesh,
                tipMeshID: tipMesh
            ],
            meshNames: [
                towerMeshID: "Tower",
                bladeMeshID: "Blade",
                tipMeshID: "Tip"
            ],
            materials: [
                towerMat.id: towerMat,
                bladeMat.id: bladeMat,
                tipMat.id: tipMat
            ],
            images: [:],
            clips: [clipID: turnClip],
            environment: EnvironmentSettings(preset: .daylight),
            renderSettings: settings
        )

        return WindmillFixture(
            snapshot: snapshot,
            towerID: towerID,
            rotorID: rotorID,
            cameraID: cameraID,
            clipID: clipID,
            bladeMaterialID: bladeMat.id
        )
    }

    // MARK: - 1. Module Version

    func testModuleVersion() {
        XCTAssertEqual(PolyJobsModule.version, PolyCoreModule.version)
    }

    // MARK: - 2. T16 Full Lifecycle: 48-Frame Windmill Clean, Cancel @12, Verified Resume, Corrupt Frame Repair

    func testT16Windmill48FramesCancelResumeAndCorruptFrameDetection() async throws {
        let rootDir = try makeTempDirectory()
        let baselineDir = rootDir.appendingPathComponent("Baseline", isDirectory: true)
        let resumedDir = rootDir.appendingPathComponent("Resumed", isDirectory: true)

        let fixture = makeWindmillFixture(width: 128, height: 72, samplesPerPixel: 4)
        let settings = fixture.snapshot.renderSettings

        // Step A: Clean uninterrupted 48-frame render baseline
        let baselineBackend = MockFrameRenderBackend()
        let baselineQueue = RenderJobQueue(backend: baselineBackend)
        let baselineReq = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 47, outputDirectory: baselineDir, filenamePrefix: "Turn")
        )
        let baselineJobID = try await baselineQueue.submit(baselineReq)
        let baselineProgress = await baselineQueue.waitForJob(baselineJobID)

        XCTAssertEqual(baselineProgress.state, .completed)
        XCTAssertEqual(baselineProgress.completedFrames, 48)
        XCTAssertEqual(baselineProgress.totalFrames, 48)
        XCTAssertEqual(baselineProgress.skippedVerifiedFrames, 0)
        XCTAssertEqual(baselineProgress.writtenFiles.count, 48)
        XCTAssertEqual(baselineBackend.renderedCallCount, 48)
        XCTAssertTrue(try tempFilesInDirectory(baselineDir).isEmpty)

        // Verify deterministic 4-digit naming & collect SHA-256 digests
        var baselineDigests: [Int: String] = [:]
        for frame in 0...47 {
            let expectedName = String(format: "Turn-%04d.png", frame)
            let url = baselineDir.appendingPathComponent(expectedName, isDirectory: false)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing \(expectedName)")
            let data = try Data(contentsOf: url)
            baselineDigests[frame] = RenderSequenceManifest.sha256Hex(data)
        }
        // Distinct animated frames produce distinct outputs
        XCTAssertNotEqual(baselineDigests[0], baselineDigests[12])
        XCTAssertNotEqual(baselineDigests[12], baselineDigests[24])

        // Verify sRGB PNG header on frame 0
        let frame0Meta = try decodePNGMetadata(try Data(contentsOf: baselineDir.appendingPathComponent("Turn-0000.png")))
        XCTAssertEqual(frame0Meta.width, 128)
        XCTAssertEqual(frame0Meta.height, 72)
        XCTAssertEqual(frame0Meta.colorSpaceName, CGColorSpace.sRGB as String)

        // Step B: Submit 48-frame job and cancel right after frame 11 completes (12 frames: 0..11)
        let cancelRequestedTime = OSAllocatedUnfairLock<CFAbsoluteTime?>(initialState: nil)
        let cancelAckTime = OSAllocatedUnfairLock<CFAbsoluteTime?>(initialState: nil)

        let slowBackend = MockFrameRenderBackend(perFrameDelayMilliseconds: 25)
        let cancelQueue = RenderJobQueue(backend: slowBackend)
        let stream = cancelQueue.progressStream()

        let cancelReq = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 47, outputDirectory: resumedDir, filenamePrefix: "Turn")
        )
        let cancelJobID = try await cancelQueue.submit(cancelReq)
        let isUnfinished = await cancelQueue.hasUnfinishedJobs()
        XCTAssertTrue(isUnfinished)

        let observerTask = Task {
            var didRequestCancel = false
            for await update in stream {
                guard update.id == cancelJobID else { continue }
                if !didRequestCancel && update.completedFrames >= 12 {
                    didRequestCancel = true
                    cancelRequestedTime.withLock { $0 = CFAbsoluteTimeGetCurrent() }
                    await cancelQueue.cancel(jobID: cancelJobID)
                }
                if didRequestCancel && (update.state == .cancelling || update.state == .cancelled) {
                    cancelAckTime.withLock { current in
                        if current == nil {
                            current = CFAbsoluteTimeGetCurrent()
                        }
                    }
                }
                if update.state.isTerminal {
                    break
                }
            }
        }

        let cancelledProgress = await cancelQueue.waitForJob(cancelJobID)
        await observerTask.value

        XCTAssertEqual(cancelledProgress.state, .cancelled)
        XCTAssertEqual(cancelledProgress.completedFrames, 12, "Frames 0..11 (12 frames) should be preserved")
        XCTAssertEqual(cancelledProgress.writtenFiles.count, 12)
        let stillUnfinishedAfterCancel = await cancelQueue.hasUnfinishedJobs()
        XCTAssertFalse(stillUnfinishedAfterCancel)

        // Verify visible cancellation acknowledgement <= 250ms (PERF-01 / REND-03)
        let reqTime = try XCTUnwrap(cancelRequestedTime.withLock { $0 })
        let ackTime = try XCTUnwrap(cancelAckTime.withLock { $0 })
        let ackMs = (ackTime - reqTime) * 1000.0
        XCTAssertLessThanOrEqual(ackMs, 250.0, "Cancellation acknowledgement took \(ackMs) ms (limit 250 ms)")

        // Zero .tmp. partial files remaining
        XCTAssertTrue(try tempFilesInDirectory(resumedDir).isEmpty, "No .tmp. partial files may remain after cancellation")

        // Verify frames 0..11 exist and frame 12 was NOT published
        for frame in 0..<12 {
            let url = resumedDir.appendingPathComponent(String(format: "Turn-%04d.png", frame))
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: resumedDir.appendingPathComponent("Turn-0012.png").path))

        // Verify manifest status is "cancelled" with 12 verified entries
        let manifestURL = resumedDir.appendingPathComponent(RenderSequenceManifest.defaultFilename)
        let cancelledManifest = try RenderSequenceManifest.parseCanonicalJSON(from: try Data(contentsOf: manifestURL))
        XCTAssertEqual(cancelledManifest.status, "cancelled")
        XCTAssertEqual(cancelledManifest.frames.count, 12)

        // Step C: Resume the cancelled job -> frames 0..11 skipped, frames 12..47 rendered
        let resumeBackend = MockFrameRenderBackend()
        let resumeQueue = RenderJobQueue(backend: resumeBackend)
        let resumeReq = RenderJobRequest(
            snapshot: fixture.snapshot,
            settings: settings,
            target: .sequence(startFrame: 0, endFrame: 47, outputDirectory: resumedDir, filenamePrefix: "Turn"),
            collisionPolicy: .resume
        )
        let resumeJobID = try await resumeQueue.submit(resumeReq)
        let resumedProgress = await resumeQueue.waitForJob(resumeJobID)

        XCTAssertEqual(resumedProgress.state, .completed)
        XCTAssertEqual(resumedProgress.completedFrames, 48)
        XCTAssertEqual(resumedProgress.skippedVerifiedFrames, 12)
        XCTAssertEqual(resumeBackend.renderedCallCount, 36)
        XCTAssertEqual(resumeBackend.renderedFrames, Array(12...47))
        XCTAssertTrue(try tempFilesInDirectory(resumedDir).isEmpty)

        // Verify all 48 frames match baseline SHA-256 digests identically
        for frame in 0...47 {
            let url = resumedDir.appendingPathComponent(String(format: "Turn-%04d.png", frame))
            let actualSHA = RenderSequenceManifest.sha256Hex(try Data(contentsOf: url))
            XCTAssertEqual(actualSHA, baselineDigests[frame], "Digest mismatch at frame \(frame)")
        }

        let completedManifest = try RenderSequenceManifest.parseCanonicalJSON(from: try Data(contentsOf: manifestURL))
        XCTAssertEqual(completedManifest.status, "completed")
        XCTAssertEqual(completedManifest.frames.count, 48)

        // Step D: Corrupt frame 5 with bad bytes & resume -> only frame 5 re-rendered!
        let frame5URL = resumedDir.appendingPathComponent("Turn-0005.png")
        try Data("CORRUPTED_PNG_BYTES_FOR_T16".utf8).write(to: frame5URL)

        let repairBackend = MockFrameRenderBackend()
        let repairQueue = RenderJobQueue(backend: repairBackend)
        let repairJobID = try await repairQueue.submit(resumeReq)
        let repairProgress = await repairQueue.waitForJob(repairJobID)

        XCTAssertEqual(repairProgress.state, .completed)
        XCTAssertEqual(repairProgress.completedFrames, 48)
        XCTAssertEqual(repairProgress.skippedVerifiedFrames, 47)
        XCTAssertEqual(repairBackend.renderedCallCount, 1)
        XCTAssertEqual(repairBackend.renderedFrames, [5])

        let repairedSHA = RenderSequenceManifest.sha256Hex(try Data(contentsOf: frame5URL))
        XCTAssertEqual(repairedSHA, baselineDigests[5], "Corrupt frame 5 must be repaired to exact baseline digest")

        // Step E: Delete frame 20 on disk & resume -> only frame 20 re-rendered!
        let frame20URL = resumedDir.appendingPathComponent("Turn-0020.png")
        try FileManager.default.removeItem(at: frame20URL)

        let missingRepairBackend = MockFrameRenderBackend()
        let missingRepairQueue = RenderJobQueue(backend: missingRepairBackend)
        let missingJobID = try await missingRepairQueue.submit(resumeReq)
        let missingProgress = await missingRepairQueue.waitForJob(missingJobID)

        XCTAssertEqual(missingProgress.state, .completed)
        XCTAssertEqual(missingProgress.skippedVerifiedFrames, 47)
        XCTAssertEqual(missingRepairBackend.renderedFrames, [20])
        XCTAssertEqual(RenderSequenceManifest.sha256Hex(try Data(contentsOf: frame20URL)), baselineDigests[20])
    }

    // MARK: - 3. Frozen Snapshot Isolation Against Post-Submission Document Mutation

    func testFrozenSnapshotSurvivesPostSubmissionDocumentEdits() async throws {
        let rootDir = try makeTempDirectory()
        let frozenOutDir = rootDir.appendingPathComponent("FrozenOut", isDirectory: true)
        let rev1RefDir = rootDir.appendingPathComponent("Rev1Ref", isDirectory: true)
        let rev2RefDir = rootDir.appendingPathComponent("Rev2Ref", isDirectory: true)

        var fixture = makeWindmillFixture(width: 96, height: 64)
        let rev1Snapshot = fixture.snapshot

        // Submit job using rev1 with a small per-frame delay so we mutate while it runs
        let slowBackend = MockFrameRenderBackend(perFrameDelayMilliseconds: 15)
        let queue = RenderJobQueue(backend: slowBackend)
        let jobID = try await queue.submit(RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 7, outputDirectory: frozenOutDir, filenamePrefix: "Shot")
        ))

        // Immediately mutate the live document snapshot after submission (simulating continued editing)
        fixture.snapshot.revision += 1
        fixture.snapshot.objects[fixture.towerID]?.transform.translation.x = 5.5
        fixture.snapshot.materials[fixture.bladeMaterialID]?.baseColorFactor = SIMD4<Double>(0.1, 0.9, 0.2, 1.0)
        let rev2Snapshot = fixture.snapshot

        let frozenProgress = await queue.waitForJob(jobID)
        XCTAssertEqual(frozenProgress.state, .completed)
        XCTAssertTrue(slowBackend.renderedRevisions.allSatisfy { $0 == 1 })

        // Render clean references for rev1 and rev2
        let refQueue = RenderJobQueue(backend: MockFrameRenderBackend())
        let rev1ID = try await refQueue.submit(RenderJobRequest(
            snapshot: rev1Snapshot,
            target: .sequence(startFrame: 0, endFrame: 7, outputDirectory: rev1RefDir, filenamePrefix: "Shot")
        ))
        let rev2ID = try await refQueue.submit(RenderJobRequest(
            snapshot: rev2Snapshot,
            target: .sequence(startFrame: 0, endFrame: 7, outputDirectory: rev2RefDir, filenamePrefix: "Shot")
        ))
        let rev1Prog = await refQueue.waitForJob(rev1ID)
        let rev2Prog = await refQueue.waitForJob(rev2ID)
        XCTAssertEqual(rev1Prog.state, .completed)
        XCTAssertEqual(rev2Prog.state, .completed)

        for frame in 0...7 {
            let name = String(format: "Shot-%04d.png", frame)
            let frozenSHA = RenderSequenceManifest.sha256Hex(try Data(contentsOf: frozenOutDir.appendingPathComponent(name)))
            let rev1SHA = RenderSequenceManifest.sha256Hex(try Data(contentsOf: rev1RefDir.appendingPathComponent(name)))
            let rev2SHA = RenderSequenceManifest.sha256Hex(try Data(contentsOf: rev2RefDir.appendingPathComponent(name)))
            XCTAssertEqual(frozenSHA, rev1SHA, "Queued job must match frozen revision 1 at frame \(frame)")
            XCTAssertNotEqual(frozenSHA, rev2SHA, "Queued job must ignore post-submission edits from revision 2")
        }
    }

    // MARK: - 4. Stale Resume Manifest Refusal (Source, Setting, Renderer Build, Range, Corrupt Manifest)

    func testStaleResumeManifestRefusal() async throws {
        let outDir = try makeTempDirectory()
        let fixture = makeWindmillFixture(width: 96, height: 64, samplesPerPixel: 1)

        let queue = RenderJobQueue(backend: MockFrameRenderBackend())
        let initialID = try await queue.submit(RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 5, outputDirectory: outDir, filenamePrefix: "Turn")
        ))
        let initialProg = await queue.waitForJob(initialID)
        XCTAssertEqual(initialProg.state, .completed)

        // (a) Changed source document -> .staleResumeManifest
        var mutatedSnapshot = fixture.snapshot
        mutatedSnapshot.objects[fixture.towerID]?.transform.translation.y = 3.5
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: mutatedSnapshot,
                target: .sequence(startFrame: 0, endFrame: 5, outputDirectory: outDir, filenamePrefix: "Turn"),
                collisionPolicy: .resume
            ))
            XCTFail("Expected .staleResumeManifest when source document changed")
        } catch let err as RenderJobError {
            guard case .staleResumeManifest = err else {
                XCTFail("Expected .staleResumeManifest, got \(err)")
                return
            }
        }

        // (b) Changed render setting (samples 1 -> 4) -> .staleResumeManifest
        var changedSettings = fixture.snapshot.renderSettings
        changedSettings.samplesPerPixel = 4
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                settings: changedSettings,
                target: .sequence(startFrame: 0, endFrame: 5, outputDirectory: outDir, filenamePrefix: "Turn"),
                collisionPolicy: .resume
            ))
            XCTFail("Expected .staleResumeManifest when samples changed")
        } catch let err as RenderJobError {
            guard case .staleResumeManifest = err else {
                XCTFail("Expected .staleResumeManifest, got \(err)")
                return
            }
        }

        // (c) Changed rendererBuild -> .staleResumeManifest
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                target: .sequence(startFrame: 0, endFrame: 5, outputDirectory: outDir, filenamePrefix: "Turn"),
                collisionPolicy: .resume,
                rendererBuild: "MacPoly-1.1.0"
            ))
            XCTFail("Expected .staleResumeManifest when rendererBuild changed")
        } catch let err as RenderJobError {
            guard case .staleResumeManifest = err else {
                XCTFail("Expected .staleResumeManifest, got \(err)")
                return
            }
        }

        // (d) Changed frame range -> .staleResumeManifest
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                target: .sequence(startFrame: 0, endFrame: 9, outputDirectory: outDir, filenamePrefix: "Turn"),
                collisionPolicy: .resume
            ))
            XCTFail("Expected .staleResumeManifest when frame range changed")
        } catch let err as RenderJobError {
            guard case .staleResumeManifest = err else {
                XCTFail("Expected .staleResumeManifest, got \(err)")
                return
            }
        }

        // (e) Corrupt manifest JSON -> .staleResumeManifest
        let manifestURL = outDir.appendingPathComponent(RenderSequenceManifest.defaultFilename)
        try Data("{not valid json".utf8).write(to: manifestURL)
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                target: .sequence(startFrame: 0, endFrame: 5, outputDirectory: outDir, filenamePrefix: "Turn"),
                collisionPolicy: .resume
            ))
            XCTFail("Expected .staleResumeManifest when manifest is corrupt")
        } catch let err as RenderJobError {
            guard case .staleResumeManifest = err else {
                XCTFail("Expected .staleResumeManifest, got \(err)")
                return
            }
        }
    }

    // MARK: - Direct execution must use the request that passed preflight

    private func assertPlanRefused(_ plan: RenderPreflightSummary, for request: RenderJobRequest,
                                   cancelled: Bool = false, file: StaticString = #filePath, line: UInt = #line) throws {
        let folder = request.target.outputDirectory
        func contents() throws -> [String: Data]? {
            guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
        let before = try contents()
        let backend = MockFrameRenderBackend(rendererBuild: request.rendererBuild)
        let writes = FaultInjectingFileSystem(faults: [.delayWrite(milliseconds: 0)])
        let token = RenderCancellationToken()
        if cancelled { token.cancel() }
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan,
            backend: backend, fileSystem: writes, cancellationToken: token)
        XCTAssertEqual(backend.renderedCallCount, 0, file: file, line: line)
        XCTAssertTrue(writes.recordedTriggeredFaults.isEmpty, file: file, line: line)
        XCTAssertEqual(try contents(), before, file: file, line: line)
        XCTAssertEqual(result.completedFrames, 0, file: file, line: line)
        XCTAssertTrue(result.writtenFiles.isEmpty, file: file, line: line)
        XCTAssertNil(result.manifestURL, file: file, line: line)
        guard case .failed(let reason) = result.state else {
            return XCTFail("Unexpected result for a different request: \(result.state)", file: file, line: line)
        }
        XCTAssertTrue(reason.localizedCaseInsensitiveContains("preflight"), reason, file: file, line: line)
    }

    func testDirectResumeRejectsDifferentRequestBeforeWriting() throws {
        var fixture = makeWindmillFixture(width: 64, height: 48, samplesPerPixel: 1)
        let secondCamera = ObjectID(), otherClip = ClipID()
        let camera = try XCTUnwrap(fixture.snapshot.objects[fixture.cameraID])
        fixture.snapshot.objects[secondCamera] = SceneObject(id: secondCamera, name: "Side", collectionID: camera.collectionID,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(8, 3, 0), target: .zero), kind: camera.kind)
        fixture.snapshot.objectOrder.append(secondCamera)
        fixture.snapshot.collections[camera.collectionID]?.objectIDs.append(secondCamera)
        fixture.snapshot.clips[otherClip] = AnimationClip(id: otherClip, name: "Still", fps: 24, startFrame: 0, endFrame: 47)
        let folder = try makeTempDirectory()
        let other = try makeTempDirectory()
        let target = RenderOutputTarget.sequence(startFrame: 11, endFrame: 14, outputDirectory: folder, filenamePrefix: "Turn")
        func request(source: DocumentSnapshot? = nil, settings: RenderSettings? = nil, camera: ObjectID? = nil,
                     clip: ClipID? = nil, output: RenderOutputTarget? = nil) -> RenderJobRequest {
            RenderJobRequest(snapshot: source ?? fixture.snapshot, cameraID: camera, clipID: clip, settings: settings,
                             target: output ?? target, collisionPolicy: .resume)
        }
        let seed = request()
        let stop = RenderCancellationToken()
        let images = MockFrameRenderBackend()
        let partial = RenderJobRunner.execute(jobID: RenderJobID(), request: seed,
            preflight: try RenderJobRunner.preflight(request: seed), backend: images, cancellationToken: stop,
            onProgress: { if $0.completedFrames == 2 { stop.cancel() } })
        XCTAssertEqual(partial.state, .cancelled)
        XCTAssertEqual(images.renderedFrames, [11, 12])
        let plan = try RenderJobRunner.preflight(request: seed)
        XCTAssertEqual(plan.verifiedFramesToSkip.keys.sorted(), [11, 12])
        XCTAssertEqual(plan.framesToRender, [13, 14])
        let originals = try partial.writtenFiles.map { try Data(contentsOf: $0) }

        var wider = seed.settings
        wider.width = 80
        try assertPlanRefused(plan, for: request(settings: wider))
        var sampled = seed.settings
        sampled.samplesPerPixel = 4
        try assertPlanRefused(plan, for: request(settings: sampled))
        var changed = fixture.snapshot
        changed.objects[fixture.towerID]?.transform.translation.y = 3.5
        try assertPlanRefused(plan, for: request(source: changed))
        try assertPlanRefused(plan, for: request(source: changed), cancelled: true)
        // A fixed camera and following the clip can begin with the very same camera.
        try assertPlanRefused(plan, for: request(camera: fixture.cameraID))
        try assertPlanRefused(plan, for: request(camera: secondCamera))
        try assertPlanRefused(plan, for: request(clip: otherClip))
        try assertPlanRefused(plan, for: request(output: .sequence(startFrame: 11, endFrame: 14,
            outputDirectory: other, filenamePrefix: "Turn")))
        try assertPlanRefused(plan, for: request(output: .sequence(startFrame: 11, endFrame: 14,
            outputDirectory: other.appendingPathComponent("Missing"), filenamePrefix: "Turn")))
        try assertPlanRefused(plan, for: request(output: .sequence(startFrame: 11, endFrame: 14,
            outputDirectory: folder, filenamePrefix: "Other")))
        try assertPlanRefused(plan, for: request(output: .sequence(startFrame: 12, endFrame: 15,
            outputDirectory: folder, filenamePrefix: "Turn")))
        try assertPlanRefused(plan, for: request(output: .sequence(startFrame: 14, endFrame: 11,
            outputDirectory: folder, filenamePrefix: "Turn")))
        try assertPlanRefused(plan, for: request(output: .singleFrame(frame: 11, outputURL: target.frameURL(for: 11))))
        var cropped = request()
        cropped.region = FilmRegion(x: 0, y: 0, width: 32, height: 24)
        try assertPlanRefused(plan, for: cropped)

        // A separately constructed equivalent request may complete this plan.
        let finished = RenderJobRunner.execute(jobID: RenderJobID(), request: request(), preflight: plan, backend: images)
        XCTAssertEqual(finished.state, .completed)
        XCTAssertEqual(finished.skippedVerifiedFrames, 2)
        XCTAssertEqual(try partial.writtenFiles.map { try Data(contentsOf: $0) }, originals)
        let complete = try RenderJobRunner.preflight(request: seed)
        try assertPlanRefused(complete, for: request(source: changed))
        for _ in 0..<2 {
            let repeated = RenderJobRunner.execute(jobID: RenderJobID(), request: seed, preflight: complete, backend: images)
            XCTAssertEqual(repeated.state, .completed)
            XCTAssertEqual(repeated.skippedVerifiedFrames, 4)
        }
        XCTAssertEqual(images.renderedFrames, [11, 12, 13, 14])
    }

    func testDirectPreflightBindsFreshTargetAndCollisionPolicy() throws {
        let snapshot = makeWindmillFixture(width: 64, height: 48).snapshot
        let dir = try makeTempDirectory()
        let target = RenderOutputTarget.sequence(startFrame: 11, endFrame: 11, outputDirectory: dir, filenamePrefix: "Turn")
        let keep = RenderJobRequest(snapshot: snapshot, target: target)
        let replace = RenderJobRequest(snapshot: snapshot, target: target, collisionPolicy: .overwrite)
        let still = RenderJobRequest(snapshot: snapshot, target: .singleFrame(frame: 11, outputURL: target.frameURL(for: 11)))
        let plan = try RenderJobRunner.preflight(request: keep)
        var edited = snapshot
        edited.environment.postProcess.bloomEnabled.toggle()
        try assertPlanRefused(plan, for: RenderJobRequest(snapshot: edited, target: target))
        try assertPlanRefused(plan, for: replace)
        try assertPlanRefused(plan, for: still)
        try assertPlanRefused(try RenderJobRunner.preflight(request: still), for: keep)
        let images = MockFrameRenderBackend()
        for request in [keep, replace] {
            let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request,
                preflight: try RenderJobRunner.preflight(request: request), backend: images)
            XCTAssertEqual(result.state, .completed)
            XCTAssertEqual(result.skippedVerifiedFrames, 0)
        }
        XCTAssertEqual(images.renderedFrames, [11, 11])
    }

    // MARK: - 5. Default .refuseExisting vs Explicit .overwrite

    func testDefaultRefuseExistingCollisionAndOverwrite() async throws {
        let dir = try makeTempDirectory()
        let singleURL = dir.appendingPathComponent("Frame0.png", isDirectory: false)
        let seqDir = dir.appendingPathComponent("Seq", isDirectory: true)
        let fixture = makeWindmillFixture(width: 64, height: 64)
        let queue = RenderJobQueue(backend: MockFrameRenderBackend())

        // Single-frame default render succeeds
        let req1 = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .singleFrame(frame: 0, outputURL: singleURL)
        )
        XCTAssertEqual(req1.collisionPolicy, .refuseExisting, "Default policy must be .refuseExisting per REND-03")
        let id1 = try await queue.submit(req1)
        let prog1 = await queue.waitForJob(id1)
        XCTAssertEqual(prog1.state, .completed)
        let originalBytes = try Data(contentsOf: singleURL)

        // Repeat with default .refuseExisting throws .targetCollision without altering file
        do {
            _ = try await queue.submit(req1)
            XCTFail("Expected .targetCollision for existing single frame")
        } catch let err as RenderJobError {
            XCTAssertEqual(err, .targetCollision(singleURL))
        }
        XCTAssertEqual(try Data(contentsOf: singleURL), originalBytes)

        // Explicit .overwrite succeeds
        let overwriteReq = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .singleFrame(frame: 0, outputURL: singleURL),
            collisionPolicy: .overwrite
        )
        let id2 = try await queue.submit(overwriteReq)
        let prog2 = await queue.waitForJob(id2)
        XCTAssertEqual(prog2.state, .completed)

        // Sequence collision refusal
        let seqReq = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 2, outputDirectory: seqDir, filenamePrefix: "Turn")
        )
        let seqID = try await queue.submit(seqReq)
        let seqProg = await queue.waitForJob(seqID)
        XCTAssertEqual(seqProg.state, .completed)

        do {
            _ = try await queue.submit(seqReq)
            XCTFail("Expected .targetCollision for existing sequence")
        } catch let err as RenderJobError {
            guard case .targetCollision = err else {
                XCTFail("Expected .targetCollision, got \(err)")
                return
            }
        }
    }

    func testRefuseExistingKeepsFrameRestoredDuringRender() throws {
        try checkFrameRestoredDuringRender(.refuseExisting)
    }

    func testOverwriteReplacesFrameRestoredDuringRender() throws {
        try checkFrameRestoredDuringRender(.overwrite)
    }

    private func checkFrameRestoredDuringRender(_ policy: RenderCollisionPolicy) throws {
        let dir = try makeTempDirectory()
        let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1, outputDirectory: dir, filenamePrefix: "Turn")
        let request = RenderJobRequest(snapshot: makeWindmillFixture(width: 64, height: 64).snapshot,
                                       target: target, collisionPolicy: policy)
        let first = target.frameURL(for: 0)
        let second = target.frameURL(for: 1)
        let plan = try RenderJobRunner.preflight(request: request)
        XCTAssertEqual(plan.framesToRender, [0, 1])
        // The mock calls back after producing the PNG but before the runner publishes it.
        // Restore a different, valid PNG with the same dimensions at that exact boundary.
        let restored = OSAllocatedUnfairLock<Data?>(initialState: nil)
        let backend = MockFrameRenderBackend(onFrameRendered: { frame, _ in
            guard frame == 1 else { return }
            do {
                let png = try Data(contentsOf: first)
                try png.write(to: second, options: .withoutOverwriting)
                restored.withLock { $0 = png }
            } catch {
                XCTFail("Could not restore the second frame: \(error)")
            }
        })
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan, backend: backend)
        let original = try XCTUnwrap(restored.withLock { $0 })
        XCTAssertEqual(backend.renderedFrames, [0, 1])
        XCTAssertEqual(try Data(contentsOf: first), original)
        XCTAssertTrue(try tempFilesInDirectory(dir).isEmpty)
        let bytes = try Data(contentsOf: second)
        let manifest = try RenderSequenceManifest.parseCanonicalJSON(from: Data(contentsOf: XCTUnwrap(target.manifestURL)))
        let verified = manifest.frames.filter { $0.status == "verified" }
        XCTAssertEqual(verified.first?.sha256, RenderSequenceManifest.sha256Hex(original))
        if policy == .overwrite {
            XCTAssertEqual(result.state, .completed)
            XCTAssertNotEqual(bytes, original)
            XCTAssertEqual(verified.map(\.frame), [0, 1])
            XCTAssertEqual(verified.last?.sha256, RenderSequenceManifest.sha256Hex(bytes))
        } else {
            XCTAssertEqual(bytes, original)
            XCTAssertEqual(verified.map(\.frame), [0])
            XCTAssertEqual(result.failedFrame, 1)
            XCTAssertEqual(result.completedFrames, 1)
            XCTAssertEqual(result.writtenFiles, [first])
            guard case .failed(let reason) = result.state else {
                return XCTFail("Expected a collision at frame 1, got \(result.state)")
            }
            XCTAssertTrue(reason.contains(second.lastPathComponent), reason)
        }
    }

    func testRefuseExistingKeepsPreexistingManifest() throws {
        let dir = try makeTempDirectory()
        let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1, outputDirectory: dir, filenamePrefix: "Turn")
        let request = RenderJobRequest(snapshot: makeWindmillFixture().snapshot, target: target)
        let manifest = try XCTUnwrap(target.manifestURL)
        let original = Data("existing artist manifest".utf8)
        try original.write(to: manifest)
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request)) { error in
            XCTAssertEqual(error as? RenderJobError, .targetCollision(manifest))
        }
        XCTAssertEqual(try Data(contentsOf: manifest), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [manifest.lastPathComponent])
    }

    func testRefuseExistingKeepsManifestRestoredAfterPreflight() throws {
        let dir = try makeTempDirectory()
        let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1, outputDirectory: dir, filenamePrefix: "Turn")
        let request = RenderJobRequest(snapshot: makeWindmillFixture().snapshot, target: target)
        let plan = try RenderJobRunner.preflight(request: request)
        let manifest = try XCTUnwrap(target.manifestURL)
        let original = Data("restored artist manifest".utf8)
        try original.write(to: manifest)
        let backend = MockFrameRenderBackend()
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan, backend: backend)
        XCTAssertEqual(backend.renderedCallCount, 0)
        XCTAssertNil(result.manifestURL, "A late arrival must not be advertised as this job's manifest")
        XCTAssertEqual(try Data(contentsOf: manifest), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [manifest.lastPathComponent])
        guard case .failed(let reason) = result.state else {
            return XCTFail("Expected a manifest collision, got \(result.state)")
        }
        XCTAssertTrue(reason.contains(manifest.lastPathComponent), reason)
    }

    func testRefuseExistingKeepsRestoredManifestDuringCheckpointFailureAndCancellation() throws {
        enum Outcome: Sendable { case checkpoint, frameCollision, cancel }
        for outcome in [Outcome.checkpoint, .frameCollision, .cancel] {
            let dir = try makeTempDirectory()
            let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1, outputDirectory: dir, filenamePrefix: "Turn")
            let request = RenderJobRequest(snapshot: makeWindmillFixture(width: 64, height: 64).snapshot, target: target)
            let manifest = try XCTUnwrap(target.manifestURL)
            let restored = Data("artist's replacement manifest".utf8)
            let first = target.frameURL(for: 0)
            let second = target.frameURL(for: 1)
            let token = RenderCancellationToken()
            let backend = MockFrameRenderBackend(onFrameRendered: { frame, _ in
                guard frame == 1 else { return }
                do {
                    let previous = try RenderSequenceManifest.parseCanonicalJSON(from: Data(contentsOf: manifest))
                    XCTAssertEqual(previous.frames.map(\.frame), [0])
                    try restored.write(to: manifest, options: .atomic)
                    switch outcome {
                    case .checkpoint: break
                    case .frameCollision: try FileManager.default.copyItem(at: first, to: second)
                    case .cancel: token.cancel()
                    }
                } catch {
                    XCTFail("Failed to restore files during rendering: \(error)")
                }
            })
            let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request,
                preflight: try RenderJobRunner.preflight(request: request), backend: backend, cancellationToken: token)
            XCTAssertEqual(backend.renderedFrames, [0, 1])
            XCTAssertEqual(try Data(contentsOf: manifest), restored)
            XCTAssertNil(result.manifestURL)
            XCTAssertTrue(try tempFilesInDirectory(dir).isEmpty)
            let original = try Data(contentsOf: first)
            switch outcome {
            case .checkpoint:
                guard case .failed(let reason) = result.state else { return XCTFail("Expected a manifest conflict") }
                XCTAssertTrue(reason.contains(manifest.lastPathComponent), reason)
                XCTAssertTrue(result.diagnostics.contains {
                    $0.code == "RENDER_IO_FAILURE" && $0.targetEntity == manifest.lastPathComponent
                })
            case .frameCollision:
                guard case .failed(let reason) = result.state else { return XCTFail("Expected a frame conflict") }
                XCTAssertTrue(reason.contains(second.lastPathComponent), reason)
                XCTAssertEqual(try Data(contentsOf: second), original)
                XCTAssertEqual(result.writtenFiles, [first])
            case .cancel:
                XCTAssertEqual(result.state, .cancelled)
                XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
                XCTAssertEqual(result.writtenFiles, [first])
            }
        }
    }

    func testRefuseExistingKeepsStillRestoredDuringRender() throws {
        let dir = try makeTempDirectory()
        let file = dir.appendingPathComponent("Picture.png")
        let request = RenderJobRequest(snapshot: makeWindmillFixture(width: 64, height: 64).snapshot,
                                       target: .singleFrame(frame: 0, outputURL: file))
        let restored = Data("restored picture".utf8)
        let backend = MockFrameRenderBackend(onFrameRendered: { _, _ in
            do { try restored.write(to: file, options: .withoutOverwriting) }
            catch { XCTFail("Failed to restore picture: \(error)") }
        })
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request,
            preflight: try RenderJobRunner.preflight(request: request), backend: backend)
        guard case .failed(let reason) = result.state else { return XCTFail("Expected a still collision") }
        XCTAssertTrue(reason.contains(file.lastPathComponent), reason)
        XCTAssertTrue(result.writtenFiles.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), restored)
        XCTAssertTrue(try tempFilesInDirectory(dir).isEmpty)
    }

    // MARK: - 6. Full Disk Simulation via FaultInjectingFileSystem

    func testDiskFullPreflightAndMidRenderCleanup() async throws {
        let dir = try makeTempDirectory()
        let fixture = makeWindmillFixture(width: 128, height: 128)

        // (a) Preflight catches full disk before writing anything
        let fullFS = FaultInjectingFileSystem(faults: [.diskFull])
        let fullQueue = RenderJobQueue(backend: MockFrameRenderBackend(), fileSystem: fullFS)
        let preflightDir = dir.appendingPathComponent("PreflightFull", isDirectory: true)
        do {
            _ = try await fullQueue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                target: .sequence(startFrame: 0, endFrame: 9, outputDirectory: preflightDir, filenamePrefix: "Turn")
            ))
            XCTFail("Expected .insufficientDiskSpace")
        } catch let err as RenderJobError {
            guard case .insufficientDiskSpace(let req, let avail) = err else {
                XCTFail("Expected .insufficientDiskSpace, got \(err)")
                return
            }
            XCTAssertGreaterThan(req, 0)
            XCTAssertEqual(avail, 0)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: preflightDir.path))

        // (b) Disk fills mid-render after frame 2 -> fails cleanly with zero .tmp. files left behind
        struct FallbackSpaceFS: StorageFileSystem {
            let base = LocalFileSystem()
            func readData(at url: URL) throws -> Data { try base.readData(at: url) }
            func writeData(_ data: Data, to url: URL) throws { try base.writeData(data, to: url) }
            func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws { try base.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories) }
            func removeItem(at url: URL) throws { try base.removeItem(at: url) }
            func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws { try base.replaceItem(at: destinationURL, withItemAt: sourceURL) }
            func publishNewPackage(at destinationURL: URL, from stagingURL: URL) throws {
                try base.publishNewPackage(at: destinationURL, from: stagingURL)
            }
            func itemExists(at url: URL) -> Bool { base.itemExists(at: url) }
            func attributes(at url: URL) throws -> FileAttributes { try base.attributes(at: url) }
            func fileIdentity(at url: URL) throws -> FileIdentity { try base.fileIdentity(at: url) }
            func fsync(at url: URL) throws { try base.fsync(at: url) }
            func isSymlink(at url: URL) throws -> Bool { try base.isSymlink(at: url) }
            func contentsOfDirectory(at url: URL) throws -> [URL] { try base.contentsOfDirectory(at: url) }
            func availableSpaceBytes(at url: URL) throws -> UInt64 {
                let raw = try base.availableSpaceBytes(at: url)
                if raw > 0 { return raw }
                var probe = url
                while !FileManager.default.fileExists(atPath: probe.path) {
                    let parent = probe.deletingLastPathComponent()
                    if parent.path == probe.path { break }
                    probe = parent
                }
                if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: probe.path),
                   let freeNum = attrs[.systemFreeSize] as? NSNumber,
                   freeNum.int64Value > 0 {
                    return freeNum.uint64Value
                }
                return raw
            }
        }
        let midFS = FaultInjectingFileSystem(base: FallbackSpaceFS())
        let midDir = dir.appendingPathComponent("MidFull", isDirectory: true)
        let backend = MockFrameRenderBackend(onFrameRendered: { frame, _ in
            if frame == 3 {
                // Inject diskFull right before frame 3 is written to disk!
                midFS.addFault(.diskFull)
            }
        })
        let midQueue = RenderJobQueue(backend: backend, fileSystem: midFS)
        let jobID = try await midQueue.submit(RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 9, outputDirectory: midDir, filenamePrefix: "Turn")
        ))
        let result = await midQueue.waitForJob(jobID)

        guard case .failed(let message) = result.state else {
            XCTFail("Expected .failed state on mid-render disk full, got \(result.state)")
            return
        }
        XCTAssertTrue(message.localizedCaseInsensitiveContains("disk space") || message.localizedCaseInsensitiveContains("insufficient"))
        XCTAssertEqual(result.failedFrame, 3)
        XCTAssertEqual(result.completedFrames, 3) // frames 0, 1, 2 intact
        XCTAssertTrue(try tempFilesInDirectory(midDir).isEmpty, "Zero .tmp. partial files may remain on disk-full error")
        XCTAssertTrue(FileManager.default.fileExists(atPath: midDir.appendingPathComponent("Turn-0002.png").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: midDir.appendingPathComponent("Turn-0003.png").path))
    }

    // MARK: - 7. GPU Failure at Frame 7 Reported Against Exact Frame + Resume Recovery

    func testGPUFailureReportedAgainstExactFrameAndResumable() async throws {
        let dir = try makeTempDirectory()
        let fixture = makeWindmillFixture(width: 96, height: 64)

        let faultyBackend = MockFrameRenderBackend(
            failAtFrame: 7,
            failMessage: "Simulated MTLCommandBuffer GPU timeout"
        )
        let queue = RenderJobQueue(backend: faultyBackend)
        let req = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 11, outputDirectory: dir, filenamePrefix: "Turn")
        )
        let jobID = try await queue.submit(req)
        let failedProgress = await queue.waitForJob(jobID)

        guard case .failed(let errMsg) = failedProgress.state else {
            XCTFail("Expected .failed state, got \(failedProgress.state)")
            return
        }
        XCTAssertEqual(failedProgress.failedFrame, 7)
        XCTAssertTrue(errMsg.contains("frame 7"), "Error message should identify frame 7: \(errMsg)")
        XCTAssertEqual(failedProgress.completedFrames, 7) // frames 0..6
        XCTAssertTrue(try tempFilesInDirectory(dir).isEmpty)

        // Frames 0..6 intact, frame 7 not published
        for f in 0..<7 {
            XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(String(format: "Turn-%04d.png", f)).path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Turn-0007.png").path))

        // Manifest records failed status and failed frame 7 entry
        let manifestURL = dir.appendingPathComponent(RenderSequenceManifest.defaultFilename)
        let failedManifest = try RenderSequenceManifest.parseCanonicalJSON(from: try Data(contentsOf: manifestURL))
        XCTAssertEqual(failedManifest.status, "failed")
        let frame7Entry = try XCTUnwrap(failedManifest.frames.first { $0.frame == 7 })
        XCTAssertEqual(frame7Entry.status, "failed")
        XCTAssertTrue(frame7Entry.sha256.isEmpty)

        // Resume with healthy backend -> skips verified 0..6 and completes 7..11!
        let healthyBackend = MockFrameRenderBackend()
        let recoveryQueue = RenderJobQueue(backend: healthyBackend)
        let recoveryReq = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 11, outputDirectory: dir, filenamePrefix: "Turn"),
            collisionPolicy: .resume
        )
        let recID = try await recoveryQueue.submit(recoveryReq)
        let recProgress = await recoveryQueue.waitForJob(recID)

        XCTAssertEqual(recProgress.state, .completed)
        XCTAssertEqual(recProgress.skippedVerifiedFrames, 7)
        XCTAssertEqual(recProgress.completedFrames, 12)
        XCTAssertEqual(healthyBackend.renderedFrames, [7, 8, 9, 10, 11])
    }

    // MARK: - 8. Preflight Validation Errors

    func testPreflightValidationRejectsInvalidInputsAndCorruptAssets() async throws {
        let dir = try makeTempDirectory()
        let fixture = makeWindmillFixture(width: 128, height: 128)
        let queue = RenderJobQueue(backend: MockFrameRenderBackend())

        // Invalid dimensions
        var badSettings = fixture.snapshot.renderSettings
        badSettings.width = 8
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                settings: badSettings,
                target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("a.png"))
            ))
            XCTFail("Expected .invalidDimensions")
        } catch let err as RenderJobError {
            guard case .invalidDimensions = err else { return XCTFail("Unexpected \(err)") }
        }

        // Invalid samples
        badSettings = fixture.snapshot.renderSettings
        badSettings.samplesPerPixel = 2
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                settings: badSettings,
                target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("b.png"))
            ))
            XCTFail("Expected .invalidDimensions for invalid samples")
        } catch let err as RenderJobError {
            guard case .invalidDimensions = err else { return XCTFail("Unexpected \(err)") }
        }

        // Invalid frame range (start > end)
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                target: .sequence(startFrame: 10, endFrame: 5, outputDirectory: dir.appendingPathComponent("r1"), filenamePrefix: "Turn")
            ))
            XCTFail("Expected .invalidFrameRange")
        } catch let err as RenderJobError {
            guard case .invalidFrameRange = err else { return XCTFail("Unexpected \(err)") }
        }

        // Missing camera in empty scene
        let emptyDoc = DocumentSnapshot.makeEmpty(name: "NoCam")
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: emptyDoc,
                target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("c.png"))
            ))
            XCTFail("Expected .invalidCamera")
        } catch let err as RenderJobError {
            guard case .invalidCamera = err else { return XCTFail("Unexpected \(err)") }
        }

        // Invalid clip ID
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: fixture.snapshot,
                clipID: ClipID(),
                target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("d.png"))
            ))
            XCTFail("Expected .invalidClip")
        } catch let err as RenderJobError {
            guard case .invalidClip = err else { return XCTFail("Unexpected \(err)") }
        }

        // Corrupt image asset
        var corruptImgDoc = fixture.snapshot
        let badImg = ImageResource(
            name: "missing_albedo.png",
            format: .png,
            width: 0,
            height: 0,
            encodedBytes: Data(),
            isMissingOrCorrupt: true
        )
        corruptImgDoc.images[badImg.id] = badImg
        corruptImgDoc.materials[fixture.bladeMaterialID]?.baseColorTexture = TextureBinding(imageID: badImg.id)
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: corruptImgDoc,
                target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("e.png"))
            ))
            XCTFail("Expected .missingOrCorruptAsset")
        } catch let err as RenderJobError {
            guard case .missingOrCorruptAsset = err else { return XCTFail("Unexpected \(err)") }
        }

        // Unresolved repairIssues on snapshot
        var repairDoc = fixture.snapshot
        repairDoc.repairIssues = [
            DiagnosticItem(code: "DOC_REPAIR", severity: .error, message: "Broken texture link")
        ]
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: repairDoc,
                target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("f.png"))
            ))
            XCTFail("Expected .missingOrCorruptAsset for repairIssues")
        } catch let err as RenderJobError {
            guard case .missingOrCorruptAsset = err else { return XCTFail("Unexpected \(err)") }
        }

        // Blocking modifier evaluation error (Array expansion over host triangle budget)
        var brokenModDoc = fixture.snapshot
        if case .mesh(var meshData) = brokenModDoc.objects[fixture.towerID]?.kind {
            meshData.modifiers.append(ModifierSpec(
                name: "OverLimitArray",
                enabled: true,
                kind: .array(count: 2_000_000, offset: SIMD3<Double>(1, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1))
            ))
            brokenModDoc.objects[fixture.towerID]?.kind = .mesh(meshData)
        }
        do {
            _ = try await queue.submit(RenderJobRequest(
                snapshot: brokenModDoc,
                target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("g.png"))
            ))
            XCTFail("Expected .blockingEvaluationError")
        } catch let err as RenderJobError {
            guard case .blockingEvaluationError(let diags) = err else {
                return XCTFail("Expected .blockingEvaluationError, got \(err)")
            }
            XCTAssertFalse(diags.isEmpty)
        }
    }

    // MARK: - 9. Serial Queue Execution, Queued Job Cancellation, and hasUnfinishedJobs()

    func testFinishedJobsReleaseTheirInputs() async throws {
        let queue = RenderJobQueue(backend: MockFrameRenderBackend())
        let fixture = makeWindmillFixture(width: 32, height: 32, samplesPerPixel: 1)
        var backend: MockFrameRenderBackend? = MockFrameRenderBackend()
        weak var released = backend
        let request = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 1, outputDirectory: try makeTempDirectory(), filenamePrefix: "Turn"))
        let job = try await queue.submit(request, backend: backend)
        backend = nil
        let state = await queue.waitForJob(job).state
        XCTAssertEqual(state, .completed)
        // The worker lets go just after it reports the result.
        for _ in 0..<200 where released != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(released, "A finished job must not keep its backend or snapshot alive")
        let kept = await queue.progress(for: job)
        XCTAssertEqual(kept?.completedFrames, 2)
    }

    func testQueueSerialExecutionAndHasUnfinishedJobs() async throws {
        let dir = try makeTempDirectory()
        let fixture = makeWindmillFixture(width: 64, height: 64)

        let activeConcurrency = OSAllocatedUnfairLock<(current: Int, maxObserved: Int)>(initialState: (0, 0))
        let backend = MockFrameRenderBackend(
            config: .init(
                perFrameDelayMilliseconds: 15,
                customFault: { _, _, _ in
                    activeConcurrency.withLock { s in
                        s.current += 1
                        s.maxObserved = max(s.maxObserved, s.current)
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                    activeConcurrency.withLock { s in
                        s.current -= 1
                    }
                    return nil
                }
            )
        )

        let queue = RenderJobQueue(backend: backend)
        let initiallyUnfinished = await queue.hasUnfinishedJobs()
        XCTAssertFalse(initiallyUnfinished)

        let job1 = try await queue.submit(RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 3, outputDirectory: dir.appendingPathComponent("J1"), filenamePrefix: "A")
        ))
        let job2 = try await queue.submit(RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 3, outputDirectory: dir.appendingPathComponent("J2"), filenamePrefix: "B")
        ))
        let job3 = try await queue.submit(RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 3, outputDirectory: dir.appendingPathComponent("J3"), filenamePrefix: "C")
        ))

        let unfinishedNow = await queue.hasUnfinishedJobs()
        XCTAssertTrue(unfinishedNow)

        // Cancel job3 while it is still queued
        await queue.cancel(jobID: job3)
        let p3 = await queue.waitForJob(job3)
        XCTAssertEqual(p3.state, .cancelled)
        XCTAssertEqual(p3.completedFrames, 0)

        let p1 = await queue.waitForJob(job1)
        let p2 = await queue.waitForJob(job2)
        XCTAssertEqual(p1.state, .completed)
        XCTAssertEqual(p2.state, .completed)

        let unfinishedEnd = await queue.hasUnfinishedJobs()
        XCTAssertFalse(unfinishedEnd)

        let maxConcurrent = activeConcurrency.withLock { $0.maxObserved }
        XCTAssertEqual(maxConcurrent, 1, "Queue must run at most 1 full-resolution render job at a time by default (ARCH-02)")

        let all = await queue.allJobs()
        XCTAssertEqual(all.map(\.id), [job1, job2, job3])
    }

    // MARK: - 10. Manifest Schema Compliance & Strict Rejection of Unsafe Inputs

    func testManifestSchemaSerializationAndStrictValidation() throws {
        let docID = DocumentID()
        let camID = ObjectID()
        let clipID = ClipID()
        let fakeHash = String(repeating: "a", count: 64)
        let frameHash = String(repeating: "b", count: 64)

        let manifest = RenderSequenceManifest(
            contentHash: fakeHash,
            rendererBuild: "MacPoly-1.0.0",
            documentUUID: docID,
            generation: 3,
            documentName: "Windmill",
            cameraID: camID,
            cameraName: "ShotCamera",
            clipID: clipID,
            clipName: "Turn",
            width: 1920,
            height: 1080,
            samplesPerPixel: 4,
            transparentBackground: false,
            startFrame: 0,
            endFrame: 47,
            status: "completed",
            frames: [
                RenderManifestFrame(
                    frame: 0,
                    filename: "Turn-0000.png",
                    bytes: 42_000,
                    sha256: frameHash,
                    width: 1920,
                    height: 1080,
                    status: "verified",
                    renderDurationSeconds: 0.125
                )
            ]
        )

        let data = try manifest.encodeCanonicalJSON()
        let parsed = try RenderSequenceManifest.parseCanonicalJSON(from: data)
        XCTAssertEqual(parsed, manifest)

        // Verify required schema JSON keys exist
        let rawObj = try CanonicalJSONParser.parseObject(data: data, memberName: "manifest.render.json")
        for key in ["schemaVersion", "contentHash", "rendererBuild", "documentUUID", "cameraID", "clipID", "width", "height", "samples", "transparentBackground", "startFrame", "endFrame", "status", "createdAt", "updatedAt", "frames"] {
            XCTAssertNotNil(rawObj[key], "Missing required schema key '\(key)'")
        }

        // Reject unsafe traversal filename
        let traversalJSON = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "Turn-0000.png", with: "../evil.png")
        XCTAssertThrowsError(try RenderSequenceManifest.parseCanonicalJSON(from: Data(traversalJSON.utf8))) { err in
            guard case RenderJobError.staleResumeManifest = err else {
                XCTFail("Expected .staleResumeManifest for traversal filename, got \(err)")
                return
            }
        }

        // Reject duplicate JSON keys
        let dupKeyJSON = #"{"schemaVersion":"1.0","schemaVersion":"1.0"}"#
        XCTAssertThrowsError(try RenderSequenceManifest.parseCanonicalJSON(from: Data(dupKeyJSON.utf8)))
    }

    // MARK: - 11. Real Metal GPU Backend: Odd Dimensions, Transparent Alpha, and 48-Frame Windmill Resume (T16)

    func testRealMetalBackendOddDimensionsTransparentAndWindmillResume() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU device available on this host")
        }

        let dir = try makeTempDirectory()
        let backend = try MetalFrameRenderBackend()

        // (a) Single frame at odd dimensions (127 x 93), 4x sampling, transparent background
        let oddFixture = makeWindmillFixture(width: 127, height: 93, samplesPerPixel: 4, transparentBackground: true)
        let oddURL = dir.appendingPathComponent("OddTransparent.png", isDirectory: false)
        let queue = RenderJobQueue(backend: backend)

        let oddJobID = try await queue.submit(RenderJobRequest(
            snapshot: oddFixture.snapshot,
            target: .singleFrame(frame: 12, outputURL: oddURL)
        ))
        let oddProg = await queue.waitForJob(oddJobID)
        XCTAssertEqual(oddProg.state, .completed)

        let oddData = try Data(contentsOf: oddURL)
        let oddMeta = try decodePNGMetadata(oddData)
        XCTAssertEqual(oddMeta.width, 127)
        XCTAssertEqual(oddMeta.height, 93)
        XCTAssertEqual(oddMeta.colorSpaceName, CGColorSpace.sRGB as String)
        XCTAssertTrue(oddMeta.hasAlpha, "Transparent render PNG must carry alpha channel")

        // (b) 48-frame Windmill sequence on real Metal GPU: baseline vs interrupted+resumed digest parity
        let seqFixture = makeWindmillFixture(width: 128, height: 72, samplesPerPixel: 1, transparentBackground: false)
        let cleanDir = dir.appendingPathComponent("GPUClean", isDirectory: true)
        let resumeDir = dir.appendingPathComponent("GPUResume", isDirectory: true)

        let cleanID = try await queue.submit(RenderJobRequest(
            snapshot: seqFixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 47, outputDirectory: cleanDir, filenamePrefix: "Turn")
        ))
        let cleanProg = await queue.waitForJob(cleanID)
        XCTAssertEqual(cleanProg.state, .completed)
        XCTAssertEqual(cleanProg.completedFrames, 48)

        // Render first 12 frames (0..11) cleanly then simulate resuming the full 0..47 range from manifest
        let partialToken = RenderCancellationToken()
        let fullReq = RenderJobRequest(
            snapshot: seqFixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 47, outputDirectory: resumeDir, filenamePrefix: "Turn")
        )
        let preflight = try RenderJobRunner.preflight(request: fullReq)
        let cancelledProg = RenderJobRunner.execute(
            jobID: RenderJobID(),
            request: fullReq,
            preflight: preflight,
            backend: backend,
            cancellationToken: partialToken,
            onProgress: { prog in
                if prog.completedFrames >= 12 {
                    partialToken.cancel()
                }
            }
        )
        XCTAssertEqual(cancelledProg.state, .cancelled)
        XCTAssertEqual(cancelledProg.completedFrames, 12)
        XCTAssertTrue(try tempFilesInDirectory(resumeDir).isEmpty)

        // Resume remaining 36 frames on real Metal GPU
        let resumeReq = RenderJobRequest(
            snapshot: seqFixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: 47, outputDirectory: resumeDir, filenamePrefix: "Turn"),
            collisionPolicy: .resume
        )
        let resID = try await queue.submit(resumeReq)
        let resProg = await queue.waitForJob(resID)
        XCTAssertEqual(resProg.state, .completed)
        XCTAssertEqual(resProg.skippedVerifiedFrames, 12)
        XCTAssertEqual(resProg.completedFrames, 48)

        // Verify all 48 GPU-rendered frames match clean baseline SHA-256 identically
        for frame in 0...47 {
            let name = String(format: "Turn-%04d.png", frame)
            let cleanSHA = RenderSequenceManifest.sha256Hex(try Data(contentsOf: cleanDir.appendingPathComponent(name)))
            let resumedSHA = RenderSequenceManifest.sha256Hex(try Data(contentsOf: resumeDir.appendingPathComponent(name)))
            XCTAssertEqual(resumedSHA, cleanSHA, "Real Metal GPU resumed frame \(frame) must match clean render digest")
        }
    }

    // MARK: - 12. V1.1 Native AVAssetWriter Movie Encoder (MP4 H.264 & ProRes 4444 + Alpha)

    func testMovieProtectsLateArrivalsAndRejectsUnsafeDestinations() throws {
        let dir = try makeTempDirectory()
        let output = dir.appendingPathComponent("final.mp4")
        let staged = dir.appendingPathComponent("temp.mp4")
        var request = MovieExportRequest(outputURL: output, format: .mp4H264, width: 160, height: 90)
        try MovieEncoder.validateRequest(request, frameCount: 1)
        let original = Data("first job".utf8)
        try original.write(to: output)
        try Data("second job".utf8).write(to: staged)
        XCTAssertThrowsError(try MovieEncoder.publish(staged, request: request)) { error in
            guard case RenderJobError.targetCollision(let url) = error else { return XCTFail("Expected collision") }
            XCTAssertEqual(url, output)
        }
        XCTAssertEqual(try Data(contentsOf: output), original)
        request.overwrite = true
        let token = RenderCancellationToken()
        token.cancel()
        XCTAssertThrowsError(try MovieEncoder.encodeFrames([staged], request: request, cancellation: token)) { error in
            guard case RenderJobError.cancelled = error else { return XCTFail("Expected cancellation") }
        }
        XCTAssertEqual(try Data(contentsOf: output), original)
        request.width = 161
        XCTAssertThrowsError(try MovieEncoder.validateRequest(request, frameCount: 1))
        request.width = 160
        request.outputURL = dir.appendingPathComponent("link.mp4")
        try FileManager.default.createSymbolicLink(at: request.outputURL, withDestinationURL: output)
        XCTAssertThrowsError(try MovieEncoder.validateRequest(request, frameCount: 1))
        request.outputURL = dir
        XCTAssertThrowsError(try MovieEncoder.validateRequest(request, frameCount: 1))
    }

    func testClipMovieKeepsRationalTimingAndPlateOverride() async throws {
        let output = try makeTempDirectory().appendingPathComponent("Clock.mov")
        let rate = try RationalRate(24_000, 1_001)
        let clip = AnimationClip(name: "Clock", fps: 24, action: .init(frameRate: rate))
        func request(_ source: AnimationClip?, plate: RationalRate? = nil) -> MovieExportRequest {
            MovieExportRequest(outputURL: output, format: .proRes422, width: 160, height: 90,
                               clip: source, matchingRate: plate)
        }
        let movie = request(clip)
        XCTAssertEqual(movie.frameRate, rate)
        let plate = try RationalRate(30_000, 1_001)
        XCTAssertEqual(request(clip, plate: plate).frameRate, plate)
        XCTAssertEqual(request(nil, plate: plate).frameRate, plate)
        XCTAssertEqual(request(nil).fps, 24)
        let plain = request(AnimationClip(name: "Plain", fps: 25))
        XCTAssertNil(plain.frameRate)
        XCTAssertEqual(plain.fps, 25)

        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0)
        let png = try MockFrameRenderBackend().renderFrame(packet: packet, width: movie.width, height: movie.height,
                                                           samplesPerPixel: 1, transparentBackground: false)
        let result = try await MovieEncoder.encodeSequence(framePNGs: Array(repeating: png, count: 6), request: movie)
        let expected = 6 * 1001 / 24000.0
        XCTAssertEqual(result.durationSeconds, expected, accuracy: 1e-10)
        let duration = try await AVURLAsset(url: output).load(.duration)
        XCTAssertEqual(CMTimeGetSeconds(duration), expected, accuracy: 0.0001)
    }

    func testMovieEncoderMP4AndProRes4444() async throws {
        let dir = try makeTempDirectory()
        let width = 160
        let height = 90
        let fps = 24
        let frameCount = 12

        let fixture = makeWindmillFixture(
            width: width,
            height: height,
            samplesPerPixel: 1,
            transparentBackground: true
        )

        let backend: any FrameRenderBackend
        if MTLCreateSystemDefaultDevice() != nil {
            backend = try MetalFrameRenderBackend()
        } else {
            backend = MockFrameRenderBackend(fps: fps)
        }

        // Render 12 real PNG frames into a sequence directory via RenderJobRunner
        let seqDir = dir.appendingPathComponent("Frames", isDirectory: true)
        let seqRequest = RenderJobRequest(
            snapshot: fixture.snapshot,
            target: .sequence(startFrame: 0, endFrame: frameCount - 1, outputDirectory: seqDir, filenamePrefix: "Windmill")
        )
        let preflight = try RenderJobRunner.preflight(request: seqRequest)
        let progress = RenderJobRunner.execute(
            jobID: RenderJobID(),
            request: seqRequest,
            preflight: preflight,
            backend: backend
        )
        XCTAssertEqual(progress.state, .completed)
        XCTAssertEqual(progress.completedFrames, frameCount)

        var framePNGs: [Data] = []
        framePNGs.reserveCapacity(frameCount)
        for frame in 0..<frameCount {
            let frameURL = seqRequest.target.frameURL(for: frame)
            framePNGs.append(try Data(contentsOf: frameURL))
        }

        // 1. Encode MP4 (H.264) via encodeSequence
        let mp4URL = dir.appendingPathComponent("windmill.mp4", isDirectory: false)
        let mp4Request = MovieExportRequest(
            outputURL: mp4URL,
            format: .mp4H264,
            width: width,
            height: height,
            fps: fps,
            overwrite: false
        )
        let mp4Result = try await MovieEncoder.encodeSequence(framePNGs: framePNGs, request: mp4Request)
        XCTAssertEqual(mp4Result.outputURL, mp4URL)
        XCTAssertEqual(mp4Result.format, .mp4H264)
        XCTAssertEqual(mp4Result.frameCount, frameCount)
        XCTAssertEqual(mp4Result.durationSeconds, 0.5, accuracy: 1e-4)
        XCTAssertGreaterThan(mp4Result.bytes, 0)
        XCTAssertEqual(mp4Result.sha256.count, 64)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mp4URL.path))
        let mp4Temps = try tempFilesInDirectory(dir)
        XCTAssertTrue(mp4Temps.isEmpty, "No .tmp. sibling files should remain after MP4 encode, found: \(mp4Temps.map(\.lastPathComponent))")

        // Inspect written MP4 with AVURLAsset
        let mp4Asset = AVURLAsset(url: mp4URL)
        let mp4Tracks = try await mp4Asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(mp4Tracks.count, 1)
        let mp4Track = try XCTUnwrap(mp4Tracks.first)
        let mp4Size = try await mp4Track.load(.naturalSize)
        XCTAssertEqual(Int(mp4Size.width.rounded()), width)
        XCTAssertEqual(Int(mp4Size.height.rounded()), height)
        let mp4Duration = try await mp4Asset.load(.duration)
        XCTAssertEqual(CMTimeGetSeconds(mp4Duration), 0.5, accuracy: 0.02)

        // 2. Verify collision refusal when overwrite == false
        do {
            _ = try await MovieEncoder.encodeSequence(framePNGs: framePNGs, request: mp4Request)
            XCTFail("Expected RenderJobError.targetCollision when overwrite == false")
        } catch let err as RenderJobError {
            XCTAssertEqual(err, .targetCollision(mp4URL))
        }
        // Original MP4 must remain intact
        let mp4BytesAfterCollision = try Data(contentsOf: mp4URL)
        XCTAssertEqual(RenderSequenceManifest.sha256Hex(mp4BytesAfterCollision), mp4Result.sha256)

        // 3. Encode QuickTime ProRes 4444 (with alpha) via encodeFromDirectory
        let movURL = dir.appendingPathComponent("windmill_alpha.mov", isDirectory: false)
        let manifestURL = try XCTUnwrap(seqRequest.target.manifestURL)
        let movRequest = MovieExportRequest(
            outputURL: movURL,
            format: .proRes4444,
            width: width,
            height: height,
            fps: fps,
            overwrite: false
        )
        let movResult = try await MovieEncoder.encodeFromDirectory(manifestURL: manifestURL, request: movRequest)
        XCTAssertEqual(movResult.outputURL, movURL)
        XCTAssertEqual(movResult.format, .proRes4444)
        XCTAssertEqual(movResult.frameCount, frameCount)
        XCTAssertEqual(movResult.durationSeconds, 0.5, accuracy: 1e-4)
        XCTAssertGreaterThan(movResult.bytes, 0)
        XCTAssertEqual(movResult.sha256.count, 64)
        XCTAssertTrue(FileManager.default.fileExists(atPath: movURL.path))
        XCTAssertTrue(try tempFilesInDirectory(dir).isEmpty, "No .tmp. sibling files should remain after ProRes 4444 encode")

        // Inspect written ProRes 4444 MOV with AVURLAsset
        let movAsset = AVURLAsset(url: movURL)
        let movTracks = try await movAsset.loadTracks(withMediaType: .video)
        XCTAssertEqual(movTracks.count, 1)
        let movTrack = try XCTUnwrap(movTracks.first)
        let movSize = try await movTrack.load(.naturalSize)
        XCTAssertEqual(Int(movSize.width.rounded()), width)
        XCTAssertEqual(Int(movSize.height.rounded()), height)
        let movDuration = try await movAsset.load(.duration)
        XCTAssertEqual(CMTimeGetSeconds(movDuration), 0.5, accuracy: 0.02)

        let formatDescs = try await movTrack.load(.formatDescriptions)
        XCTAssertFalse(formatDescs.isEmpty)
        if let desc = formatDescs.first {
            let subType = CMFormatDescriptionGetMediaSubType(desc)
            XCTAssertEqual(subType, kCMVideoCodecType_AppleProRes4444, "Expected Apple ProRes 4444 codec subtype")
        }

        // Verify overwrite == true succeeds cleanly
        var overwriteReq = movRequest
        overwriteReq.overwrite = true
        let overwritten = try await MovieEncoder.encodeSequence(framePNGs: framePNGs, request: overwriteReq)
        XCTAssertGreaterThan(overwritten.bytes, 0)
        XCTAssertTrue(try tempFilesInDirectory(dir).isEmpty)
    }
}

extension PolyJobsTests {
    func testBudgetRefusesBeforeRenderAndRechecksBeforePublishing() throws {
        let dir = try makeTempDirectory()
        let output = dir.appendingPathComponent("existing.png")
        let marker = Data("keep me".utf8)
        try marker.write(to: output)
        let fixture = makeWindmillFixture(width: 64, height: 64)
        let request = RenderJobRequest(snapshot: fixture.snapshot,
                                       target: .singleFrame(frame: 0, outputURL: output),
                                       collisionPolicy: .overwrite)
        let backend = MockFrameRenderBackend()
        var limits = ResourceRequest.systemLimits
        limits.gpuResidencyBytes = 1
        let small = SceneEvaluator(resourceBroker: ResourceBroker(limits: limits), priority: .background)
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request, evaluator: small)) { error in
            guard case RenderJobError.blockingEvaluationError(let diagnostics) = error else {
                return XCTFail("Expected a resource error. Got \(error)")
            }
            XCTAssertEqual(diagnostics.first?.code, "RENDER_RESOURCE_LIMIT")
        }
        let broker = ResourceBroker()
        let evaluator = SceneEvaluator(resourceBroker: broker, priority: .background)
        let plan = try RenderJobRunner.preflight(request: request, evaluator: evaluator)
        broker.setPressure(.critical)
        let failed = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan,
                                             backend: backend, evaluator: evaluator)
        XCTAssertEqual(failed.diagnostics.last?.code, "RENDER_RESOURCE_LIMIT")
        XCTAssertEqual(try Data(contentsOf: output), marker)
        XCTAssertEqual(backend.renderedCallCount, 0)
        XCTAssertEqual(broker.snapshot.usage.backgroundJobs, 0)
    }

    func testQueueHoldsGPUAndStagingLeasesOnlyWhileRunning() async throws {
        let dir = try makeTempDirectory()
        let fixture = makeWindmillFixture(width: 64, height: 64)
        let request = RenderJobRequest(snapshot: fixture.snapshot,
                                       target: .singleFrame(frame: 0, outputURL: dir.appendingPathComponent("ok.png")))
        let broker = ResourceBroker()
        let expected = try RenderJobRunner.resources(for: request, frames: 1)
        let backend = MockFrameRenderBackend(onFrameRendered: { _, _ in
            let active = broker.usage(for: fixture.snapshot.documentID)
            XCTAssertEqual(active.backgroundJobs, 1)
            XCTAssertEqual(active.gpuResidencyBytes, expected.gpuResidencyBytes)
            XCTAssertEqual(active.cacheFileBytes, expected.cacheFileBytes)
            XCTAssertEqual(active.cpuScratchBytes, expected.cpuScratchBytes)
        })
        let evaluator = SceneEvaluator(resourceBroker: broker, priority: .background)
        let queue = RenderJobQueue(backend: backend, evaluator: evaluator)
        let job = try await queue.submit(request)
        let final = await queue.waitForJob(job)
        XCTAssertEqual(final.state, .completed)
        XCTAssertEqual(backend.renderedCallCount, 1)
        XCTAssertEqual(broker.snapshot.highWater.backgroundJobs, 1)
        let usage = broker.snapshot.usage
        XCTAssertEqual(usage.backgroundJobs, 0)
        XCTAssertEqual(usage.gpuResidencyBytes, 0)
        XCTAssertEqual(usage.cacheFileBytes, 0)
        XCTAssertEqual(usage.cpuScratchBytes, 0)
    }

    func testImpossibleFramePlanRejectedBeforeExpansion() throws {
        let dir = try makeTempDirectory()
        let fixture = makeWindmillFixture(width: 64, height: 64)
        for last in [Int.max, Int.max - 1, 1_000_000_000] {
            let request = RenderJobRequest(snapshot: fixture.snapshot,
                                           target: .sequence(startFrame: 0, endFrame: last,
                                                             outputDirectory: dir, filenamePrefix: "Frame"))
            let broker = ResourceBroker(limits: .init(cpuScratchBytes: 1_000_000, backgroundJobs: 1))
            let evaluator = SceneEvaluator(resourceBroker: broker, priority: .background)
            XCTAssertThrowsError(try RenderJobRunner.preflight(request: request, evaluator: evaluator))
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }
}

extension PolyJobsTests {
    func testLayerPreflightRejectsSharedFilesAndFolderAliases() throws {
        let root = try makeTempDirectory()
        let alias = root.appendingPathComponent("Alias", isDirectory: true)
        let real = root.appendingPathComponent("Real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let layers = real.appendingPathComponent("Layers", isDirectory: true)
        let linked = alias.appendingPathComponent("Layers", isDirectory: true)
        for name in ["albedo.png", "normal.png", "depth.png", "beauty-linear.tiff"] {
            XCTAssertThrowsError(try PathTracedFrameRenderBackend.validateLayerDestinations(
                still: layers.appendingPathComponent(name), directory: linked))
        }
        XCTAssertThrowsError(try PathTracedFrameRenderBackend.validateLayerDestinations(still: layers, directory: linked))
        XCTAssertNoThrow(try PathTracedFrameRenderBackend.validateLayerDestinations(
            still: layers.appendingPathComponent("beauty.png"), directory: linked))
        XCTAssertNoThrow(try PathTracedFrameRenderBackend.validateLayerDestinations(
            still: real.appendingPathComponent("depth.png"), directory: linked))
        XCTAssertFalse(FileManager.default.fileExists(atPath: layers.path))
    }

    func testRequestedLayersRequireRenderPasses() throws {
        let folder = try makeTempDirectory().appendingPathComponent("Picture-Layers", isDirectory: true)
        let output = PathTraceOutput(width: 1, height: 1, samplesRendered: 1, pngData: Data(),
                                     rgba8SRGBBytes: [], aovs: nil, renderTimeMilliseconds: 0,
                                     usedHardwareRayTracing: false)
        XCTAssertThrowsError(try PathTracedFrameRenderBackend.layerWriter(to: folder)(output)) { error in
            guard case RenderJobError.ioError(let reason) = error else { return XCTFail("Unexpected error \(error)") }
            XCTAssertTrue(reason.contains(folder.lastPathComponent))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testBlockedLayerFolderFailsStillAsIOAndAllowsRetry() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else {
            throw XCTSkip("Hardware path tracing unavailable")
        }
        let dir = try makeTempDirectory()
        let file = dir.appendingPathComponent("Picture.png")
        let blocker = dir.appendingPathComponent("Picture-Layers")
        let folder = dir.appendingPathComponent("Picture-Layers", isDirectory: true)
        let original = Data("existing file".utf8)
        try original.write(to: blocker)
        let backend = try PathTracedFrameRenderBackend(
            settings: .init(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true),
            onOutput: PathTracedFrameRenderBackend.layerWriter(to: folder))
        let request = RenderJobRequest(snapshot: makeWindmillFixture(width: 64, height: 64).snapshot,
                                       target: .singleFrame(frame: 0, outputURL: file),
                                       rendererBuild: backend.rendererBuild)
        let failed = RenderJobRunner.execute(jobID: RenderJobID(), request: request,
            preflight: try RenderJobRunner.preflight(request: request), backend: backend)
        guard case .failed(let reason) = failed.state else { return XCTFail("Expected a layer failure") }
        XCTAssertTrue(reason.contains(folder.lastPathComponent), reason)
        XCTAssertEqual(failed.diagnostics.last?.code, "RENDER_IO_FAILURE")
        XCTAssertTrue(failed.writtenFiles.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: blocker), original)

        try FileManager.default.removeItem(at: blocker)
        let retry = RenderJobRunner.execute(jobID: RenderJobID(), request: request,
            preflight: try RenderJobRunner.preflight(request: request), backend: backend)
        XCTAssertEqual(retry.writtenFiles, [file])
        for name in ["albedo.png", "normal.png", "depth.png", "beauty-linear.tiff"] {
            XCTAssertFalse(try Data(contentsOf: folder.appendingPathComponent(name)).isEmpty)
        }
    }

    func testQ10CancelBetweenPathTraceBatchesAndReuseDevice() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else {
            throw XCTSkip("Hardware path tracing unavailable")
        }
        let tracer = try MetalPathTracer(device: device)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), frame: 0, quality: .full)
        let checks = OSAllocatedUnfairLock(initialState: 0)
        XCTAssertThrowsError(try tracer.renderFrame(packet: packet, width: 256, height: 144,
            settings: .init(samplesPerPixel: 128), isCancelled: {
                checks.withLock { count in count += 1; return count == 3 }
            })) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(checks.withLock { $0 }, 3)
        let callbacks = OSAllocatedUnfairLock(initialState: 0)
        let backend: any FrameRenderBackend = try PathTracedFrameRenderBackend(
            pathTracer: tracer, settings: .init(samplesPerPixel: 4),
            onOutput: { _ in callbacks.withLock { $0 += 1 } })
        let stopped = RenderCancellationToken()
        stopped.cancel()
        XCTAssertThrowsError(try backend.renderFrame(packet: packet, width: 256, height: 144, samplesPerPixel: 4,
            transparentBackground: false, cancellationToken: stopped)) { error in
            guard case RenderJobError.cancelled = error else { return XCTFail("Unexpected error \(error)") }
        }
        XCTAssertEqual(callbacks.withLock { $0 }, 0)
        let png = try backend.renderFrame(packet: packet, width: 256, height: 144, samplesPerPixel: 4,
            transparentBackground: false, cancellationToken: RenderCancellationToken())
        XCTAssertEqual(Array(png.prefix(4)), [137, 80, 78, 71])
        XCTAssertEqual(callbacks.withLock { $0 }, 1)
    }
}

// MARK: - Sequence preflight and publication

extension PolyJobsTests {
    /// Same document, revision, clip, camera, settings and renderer. The tower's transform changes the pixels.
    private func sequenceSources() -> (a: DocumentSnapshot, b: DocumentSnapshot) {
        let fixture = makeWindmillFixture(width: 96, height: 64)
        var changed = fixture.snapshot
        changed.objects[fixture.towerID]?.transform.translation.y = 3.5
        return (fixture.snapshot, changed)
    }

    private func twoFrames(_ scene: DocumentSnapshot, in directory: URL, _ policy: RenderCollisionPolicy) -> RenderJobRequest {
        RenderJobRequest(snapshot: scene, target: .sequence(startFrame: 0, endFrame: 1, outputDirectory: directory, filenamePrefix: "Turn"),
                         collisionPolicy: policy)
    }

    private func seedSequence(_ scene: DocumentSnapshot, in directory: URL, frames: Int) throws {
        guard frames > 0 else { return }
        let request = twoFrames(scene, in: directory, .overwrite)
        let stop = RenderCancellationToken(), images = MockFrameRenderBackend()
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request,
            preflight: try RenderJobRunner.preflight(request: request), backend: images, cancellationToken: stop,
            onProgress: { if frames == 1 && $0.completedFrames == 1 { stop.cancel() } })
        XCTAssertEqual(result.state, frames == 1 ? .cancelled : .completed)
        XCTAssertEqual(images.renderedFrames, Array(0..<frames))
    }

    private func checkRejectedPlan(_ request: RenderJobRequest, _ plan: RenderPreflightSummary, _ label: String,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
        func contents() throws -> [String: Data] {
            let files = try FileManager.default.contentsOfDirectory(at: request.target.outputDirectory, includingPropertiesForKeys: nil)
            return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
        }
        let before = try contents(), images = MockFrameRenderBackend()
        // A byte-identical manifest rewrite counts as a write, too.
        let writes = FaultInjectingFileSystem(faults: [.delayWrite(milliseconds: 0)])
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: plan, backend: images, fileSystem: writes)
        XCTAssertEqual(images.renderedCallCount, 0, label, file: file, line: line)
        XCTAssertTrue(writes.recordedTriggeredFaults.isEmpty, label, file: file, line: line)
        XCTAssertEqual(try contents(), before, label, file: file, line: line)
        guard case .failed = result.state else {
            return XCTFail("\(label) accepted a stale plan as \(result.state)", file: file, line: line)
        }
    }

    func testDirectSequenceRejectsSameBuildForeignPlan() throws {
        let (a, b) = sequenceSources()
        for count in 0...2 {
            let folder = try makeTempDirectory()
            try seedSequence(a, in: folder, frames: count)
            let policy: RenderCollisionPolicy = count == 0 ? .overwrite : .resume
            let original = twoFrames(a, in: folder, policy), changed = twoFrames(b, in: folder, policy)
            let plan = try RenderJobRunner.preflight(request: original)
            XCTAssertEqual(original.rendererBuild, changed.rendererBuild)
            XCTAssertEqual(plan.verifiedFramesToSkip.count, count)
            XCTAssertEqual(plan.framesToRender, Array(count..<2))
            if count == 0 {
                XCTAssertNotEqual(try RenderJobRunner.preflight(request: changed).contentHash, plan.contentHash)
            } else {
                XCTAssertThrowsError(try RenderJobRunner.preflight(request: changed)) { error in
                    guard case RenderJobError.staleResumeManifest = error else { return XCTFail("Unexpected error \(error)") }
                }
            }
            try checkRejectedPlan(changed, plan, "A's plan for B with \(count) verified frames")
        }
    }

    func testResumeProgressFillsHolesInOrderAndKeepsEarlierSnapshots() throws {
        let scene = sequenceSources().a
        let folder = try makeTempDirectory()
        let target = RenderOutputTarget.sequence(startFrame: 7, endFrame: 13, outputDirectory: folder, filenamePrefix: "Take")
        let request = RenderJobRequest(snapshot: scene, target: target)
        let seed = RenderJobRunner.execute(jobID: RenderJobID(), request: request,
            preflight: try RenderJobRunner.preflight(request: request), backend: MockFrameRenderBackend())
        XCTAssertEqual(seed.state, .completed)
        for frame in [7, 9, 12] {
            try FileManager.default.removeItem(at: target.frameURL(for: frame))
        }

        let resume = RenderJobRequest(snapshot: scene, target: target, collisionPolicy: .resume)
        let plan = try RenderJobRunner.preflight(request: resume)
        XCTAssertEqual(plan.framesToRender, [7, 9, 12])
        let updates = OSAllocatedUnfairLock(initialState: [RenderJobProgress]())
        let token = RenderCancellationToken()
        let stopped = RenderJobRunner.execute(jobID: RenderJobID(), request: resume,
            preflight: plan, backend: MockFrameRenderBackend(), cancellationToken: token) { update in
            updates.withLock { $0.append(update) }
            if update.completedFrames == 6 { token.cancel() }
        }
        XCTAssertEqual(stopped.state, .cancelled)
        XCTAssertEqual(stopped.writtenFiles, [7, 8, 9, 10, 11, 13].map { target.frameURL(for: $0) })
        let backend = MockFrameRenderBackend()
        let final = RenderJobRunner.execute(jobID: RenderJobID(), request: resume, preflight: plan, backend: backend)
        XCTAssertEqual(final.state, .completed)
        XCTAssertEqual(final.writtenFiles, seed.writtenFiles)
        XCTAssertEqual(final.skippedVerifiedFrames, 6)
        XCTAssertEqual(backend.renderedFrames, [12])

        // Retain all snapshots until the second job finishes. They must keep
        // the files that were verified at the time of each callback.
        let history = updates.withLock { $0 }
        XCTAssertEqual(Set(history.map(\.completedFrames)), [4, 5, 6])
        for update in history {
            let completed = [8, 10, 11, 13] + [7, 9].prefix(max(0, update.completedFrames - 4))
            XCTAssertEqual(update.writtenFiles, completed.sorted().map { target.frameURL(for: $0) })
            XCTAssertEqual(update.skippedVerifiedFrames, 4)
        }
    }

    func testDirectResumeRechecksFilesAndManifest() throws {
        let (a, b) = sequenceSources(), folder = try makeTempDirectory()
        try seedSequence(a, in: folder, frames: 2)
        let resume = twoFrames(a, in: folder, .resume), images = MockFrameRenderBackend()
        let plan = try RenderJobRunner.preflight(request: resume)
        XCTAssertEqual(plan.verifiedFramesToSkip.count, 2)
        let manifest = try XCTUnwrap(resume.target.manifestURL)
        let identity = try LocalFileSystem().fileIdentity(at: manifest)
        for _ in 0..<2 {
            let same = RenderJobRunner.execute(jobID: RenderJobID(), request: resume, preflight: plan, backend: images)
            XCTAssertEqual(same.state, .completed)
            XCTAssertEqual(same.skippedVerifiedFrames, 2)
            XCTAssertEqual(try LocalFileSystem().fileIdentity(at: manifest), identity)
        }
        XCTAssertEqual(images.renderedCallCount, 0)

        // Only the PNG changes after verification. A fresh resume would repair just this frame.
        let file = resume.target.frameURL(for: 1), original = try Data(contentsOf: file)
        try Data(original.prefix(8)).write(to: file)
        XCTAssertEqual(try RenderJobRunner.preflight(request: resume).framesToRender, [1])
        let repaired = RenderJobRunner.execute(jobID: RenderJobID(), request: resume, preflight: plan, backend: images)
        XCTAssertEqual(repaired.state, .completed)
        XCTAssertEqual(repaired.skippedVerifiedFrames, 1)
        XCTAssertEqual(images.renderedFrames, [1])
        XCTAssertEqual(try Data(contentsOf: file), original)

        // The plan and request still agree with each other, but the destination now holds B.
        try seedSequence(b, in: folder, frames: 2)
        try checkRejectedPlan(resume, plan, "B replaced A on disk")
    }

    func testDirectResumeRejectsDifferentPrefixPublishedWhileWaiting() throws {
        let scene = sequenceSources().a, folder = try makeTempDirectory()
        let resume = twoFrames(scene, in: folder, .resume)
        let plan = try RenderJobRunner.preflight(request: resume)
        let winner = RenderJobRequest(snapshot: scene, target: .sequence(startFrame: 0, endFrame: 1,
            outputDirectory: folder, filenamePrefix: "Other"), collisionPolicy: .overwrite)
        let checked = try RenderJobRunner.preflight(request: winner)
        XCTAssertEqual(plan.contentHash, checked.contentHash)
        let done = RenderJobRunner.execute(jobID: RenderJobID(), request: winner,
                                           preflight: checked, backend: MockFrameRenderBackend())
        XCTAssertEqual(done.state, .completed)
        try checkRejectedPlan(resume, plan, "A different prefix now owns the manifest")
    }

    /// Hold the only worker until both requests have inspected the same directory.
    private func checkQueuedPair(seed: Int, policy: RenderCollisionPolicy, repeatJob: Bool = false) async throws {
        let root = try makeTempDirectory(), folder = root.appendingPathComponent("Shared"), other = root.appendingPathComponent("Independent")
        let (a, b) = sequenceSources(), label = "\(policy), \(seed) verified, repeat \(repeatJob)"
        try seedSequence(a, in: folder, frames: seed)
        let later = twoFrames(a, in: folder, policy)
        let earlier = repeatJob ? later : twoFrames(b, in: folder, .overwrite)
        let reference = twoFrames(earlier.snapshot, in: other, .refuseExisting)
        let entered = expectation(description: "worker entered mock"), release = DispatchSemaphore(value: 0)
        let blocker = MockFrameRenderBackend(config: .init(customFault: { _, _, _ in
            entered.fulfill()
            return release.wait(timeout: .now() + 30) == .success ? nil : "Queue gate timed out"
        }))
        let writer = MockFrameRenderBackend(), follower = MockFrameRenderBackend()
        let queue = RenderJobQueue(backend: writer, maxConcurrentJobs: 1)
        let gate = try await queue.submit(RenderJobRequest(snapshot: a,
            target: .singleFrame(frame: 0, outputURL: root.appendingPathComponent("Gate.png"))), backend: blocker)
        let first, second, control: RenderJobID
        do {
            defer { release.signal() }
            await fulfillment(of: [entered], timeout: 10)
            first = try await queue.submit(earlier)
            second = try await queue.submit(later, backend: follower)
            if repeatJob {
                let dropped = try await queue.submit(reference, backend: follower)
                await queue.cancel(jobID: dropped)
                let cancelled = await queue.progress(for: dropped)
                XCTAssertEqual(cancelled?.state, .cancelled, label)
            }
            control = try await queue.submit(reference, backend: MockFrameRenderBackend())
            let waiting = await queue.allJobs()
            XCTAssertEqual(waiting.filter { !$0.state.isTerminal }.map(\.state), [.running, .queued, .queued, .queued], label)
            XCTAssertEqual(writer.renderedCallCount, 0, label)
            XCTAssertEqual(follower.renderedCallCount, 0, label)
        }
        let held = await queue.waitForJob(gate), winner = await queue.waitForJob(first)
        let result = await queue.waitForJob(second), independent = await queue.waitForJob(control)
        XCTAssertEqual(held.state, .completed, label)
        XCTAssertEqual(winner.state, .completed, label)
        XCTAssertEqual(writer.renderedFrames, repeatJob ? Array(seed..<2) : [0, 1], label)
        XCTAssertEqual(independent.state, .completed, label)
        XCTAssertEqual(independent.skippedVerifiedFrames, 0, label)
        XCTAssertEqual(follower.renderedCallCount, 0, label)
        if repeatJob {
            XCTAssertEqual(result.state, .completed, label)
            XCTAssertEqual(result.skippedVerifiedFrames, 2, label)
        } else if case .failed = result.state {
            XCTAssertTrue(result.writtenFiles.isEmpty, label)
        } else {
            XCTFail("The second job should have refused the changed destination, got \(result.state), \(label)")
        }

        // Even a fully skipped stale resume can replace the winner's manifest without calling the renderer.
        let expected = try RenderJobRunner.preflight(request: twoFrames(earlier.snapshot, in: other, .resume))
        let url = try XCTUnwrap(earlier.target.manifestURL)
        let saved = try RenderSequenceManifest.parseCanonicalJSON(from: Data(contentsOf: url))
        XCTAssertEqual(saved.contentHash, expected.contentHash, label)
        XCTAssertEqual(saved.status, "completed", label)
        XCTAssertEqual(saved.verifyExistingFrames(in: folder, target: earlier.target, fileSystem: LocalFileSystem()).verified.count, 2, label)
        for frame in 0...1 {
            XCTAssertEqual(try Data(contentsOf: earlier.target.frameURL(for: frame)), try Data(contentsOf: reference.target.frameURL(for: frame)), label)
        }
    }

    func testQueuedSequenceRechecksInitiallyEmptyDestination() async throws {
        try await checkQueuedPair(seed: 0, policy: .refuseExisting)
        try await checkQueuedPair(seed: 0, policy: .resume)
    }

    func testQueuedResumeRejectsReplacedSequence() async throws {
        try await checkQueuedPair(seed: 1, policy: .resume)
        try await checkQueuedPair(seed: 2, policy: .resume)
    }

    func testQueuedRepeatReusesFramesCompletedWhileWaiting() async throws {
        try await checkQueuedPair(seed: 1, policy: .resume, repeatJob: true)
    }

    func testParallelQueueSerializesOnlyOverlappingOutputs() async throws {
        let folder = try makeTempDirectory(), scene = sequenceSources().a
        let entered = expectation(description: "first frame rendering")
        let release = DispatchSemaphore(value: 0)
        let writer = MockFrameRenderBackend(config: .init(customFault: { call, _, _ in
            guard call == 0 else { return nil }
            entered.fulfill()
            return release.wait(timeout: .now() + 30) == .success ? nil : "Queue gate timed out"
        }))
        var limits = ResourceRequest.systemLimits
        limits.backgroundJobs = 2
        let evaluator = SceneEvaluator(resourceBroker: ResourceBroker(limits: limits), priority: .background)
        let follower = MockFrameRenderBackend()
        let queue = RenderJobQueue(backend: follower, evaluator: evaluator, maxConcurrentJobs: 2)
        let first = try await queue.submit(twoFrames(scene, in: folder, .refuseExisting), backend: writer)
        let repeatID: RenderJobID
        do {
            defer { release.signal() }
            await fulfillment(of: [entered], timeout: 10)
            repeatID = try await queue.submit(twoFrames(scene, in: folder, .resume))
            // A different prefix still shares the manifest. A still can also name a pending PNG.
            let shared = try await queue.submit(RenderJobRequest(snapshot: scene,
                target: .sequence(startFrame: 8, endFrame: 9, outputDirectory: folder, filenamePrefix: "Other"),
                collisionPolicy: .overwrite))
            func still(_ name: String) -> RenderJobRequest {
                RenderJobRequest(snapshot: scene, target: .singleFrame(frame: 0, outputURL: folder.appendingPathComponent(name)),
                                 collisionPolicy: .overwrite)
            }
            let overlap = try await queue.submit(still("Turn-0001.png"))
            let independent = try await queue.submit(still("Poster.png"), backend: MockFrameRenderBackend())
            let poster = await queue.waitForJob(independent)
            XCTAssertEqual(poster.state, .completed)
            let active = await queue.progress(for: first)
            XCTAssertEqual(active?.state, .running)
            for id in [repeatID, shared, overlap] {
                let pending = await queue.progress(for: id)
                XCTAssertEqual(pending?.state, .queued)
            }
            for id in [shared, overlap] {
                await queue.cancel(jobID: id)
                let cancelled = await queue.waitForJob(id)
                XCTAssertEqual(cancelled.state, .cancelled)
            }
            XCTAssertEqual(follower.renderedCallCount, 0)
        }
        let completed = await queue.waitForJob(first)
        let repeated = await queue.waitForJob(repeatID)
        XCTAssertEqual(completed.state, .completed)
        XCTAssertEqual(repeated.state, .completed)
        XCTAssertEqual(repeated.skippedVerifiedFrames, 2)
        XCTAssertEqual(writer.renderedFrames, [0, 1])
        XCTAssertEqual(follower.renderedCallCount, 0)
        XCTAssertEqual(evaluator.resourceBroker.snapshot.highWater.backgroundJobs, 2)
    }
}

extension PolyJobsTests {
    private enum ReservationCase: Equatable {
        case unblock, cancelBatch, retarget, wideFrame(ClosedRange<Int>), manifest
    }

    private func checkQueueReservation(_ scenario: ReservationCase) async throws {
        let root = try makeTempDirectory(), scene = sequenceSources().a
        let fm = FileManager.default
        let home = root.appendingPathComponent("A/out", isDirectory: true)
        let other = root.appendingPathComponent("B/out", isDirectory: true)
        for dir in [home, other] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: home.deletingLastPathComponent())
        let dir = alias.appendingPathComponent("out", isDirectory: true)
        let entered = expectation(description: "writer started"), release = DispatchSemaphore(value: 0)
        let gate = MockFrameRenderBackend(config: .init(customFault: { _, _, _ in
            entered.fulfill()
            return release.wait(timeout: .now() + 30) == .success ? nil : "Gate timed out"
        }))
        let follower = MockFrameRenderBackend()
        var limits = ResourceRequest.systemLimits
        limits.backgroundJobs = 2
        let evaluator = SceneEvaluator(resourceBroker: ResourceBroker(limits: limits), priority: .background)
        let queue = RenderJobQueue(backend: follower, evaluator: evaluator, maxConcurrentJobs: 2)
        let stream = queue.progressStream()
        func still(_ name: String) -> RenderJobRequest {
            RenderJobRequest(snapshot: scene, target: .singleFrame(frame: 0, outputURL: home.appendingPathComponent(name)),
                             collisionPolicy: .overwrite)
        }
        let request: RenderJobRequest
        let heldName: String
        if case .wideFrame(let frames) = scenario {
            request = RenderJobRequest(snapshot: scene,
                target: .sequence(startFrame: frames.lowerBound, endFrame: frames.upperBound,
                                  outputDirectory: dir, filenamePrefix: "Turn"), collisionPolicy: .overwrite)
            heldName = request.target.frameFilename(for: frames.upperBound)
        } else {
            request = twoFrames(scene, in: dir, .overwrite)
            heldName = scenario == .manifest ? "MANIFEST.RENDER.JSON" : "Turn-0000.png"
        }
        let first = try await queue.submit(still(heldName), backend: gate)
        let middle: RenderJobID
        do {
            defer { release.signal() }
            await fulfillment(of: [entered], timeout: 10)
            middle = try await queue.submit(request)
            let waiting = await queue.progress(for: middle)
            XCTAssertEqual(waiting?.state, .queued)
            switch scenario {
            case .unblock, .cancelBatch:
                let last = try await queue.submit(still("Turn-0001.png"))
                let state = await queue.progress(for: last)
                XCTAssertEqual(state?.state, .queued)
                if scenario == .cancelBatch {
                    await queue.cancelAll()
                    let done = await queue.waitForJob(last)
                    XCTAssertEqual(done.state, .cancelled)
                    for await event in stream where event.id == last {
                        XCTAssertNotEqual(event.state, .running)
                        if event.state.isTerminal { break }
                    }
                } else {
                    await queue.cancel(jobID: middle)
                    let done = await queue.waitForJob(last)
                    XCTAssertEqual(done.state, .completed)
                    let held = await queue.progress(for: first)
                    XCTAssertEqual(held?.state, .running)
                }
            case .retarget:
                try fm.removeItem(at: alias)
                try fm.createSymbolicLink(at: alias, withDestinationURL: other.deletingLastPathComponent())
            case .wideFrame, .manifest:
                await queue.cancel(jobID: middle)
            }
        }
        _ = await queue.waitForJob(first)
        let result = await queue.waitForJob(middle)
        if scenario == .retarget {
            guard case .failed = result.state else { return XCTFail("Unexpected state: \(result.state)") }
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: other.path).isEmpty)
        } else {
            XCTAssertEqual(result.state, .cancelled)
        }
        XCTAssertEqual(follower.renderedCallCount, scenario == .unblock ? 1 : 0)
    }

    func testCancellingOneWaiterDispatchesIndependentStill() async throws { try await checkQueueReservation(.unblock) }
    func testCancelAllNeverStartsAnotherWaiter() async throws { try await checkQueueReservation(.cancelBatch) }
    func testQueuedParentSymlinkRetargetRefusesBeforeRendering() async throws { try await checkQueueReservation(.retarget) }
    func testQueueReservesActualWideFrameFilename() async throws {
        let last = Int(Int64.max / TimeClock.ticksPerSecond)
        try await checkQueueReservation(.wideFrame(4_294_967_295...4_294_967_295))
        try await checkQueueReservation(.wideFrame(4_294_967_295...4_294_967_296))
        try await checkQueueReservation(.wideFrame((last - 1)...last))
    }

    func testQueueRejectsFramesBeyondTickLimit() async throws {
        let folder = try makeTempDirectory(), scene = sequenceSources().a
        let backend = MockFrameRenderBackend()
        let queue = RenderJobQueue(backend: backend)
        let last = Int(Int64.max / TimeClock.ticksPerSecond)
        for frame in [-1, last + 1, Int.max - 1, Int.max] {
            let request = RenderJobRequest(snapshot: scene, target: .sequence(startFrame: frame, endFrame: frame,
                outputDirectory: folder, filenamePrefix: "Turn"))
            do {
                _ = try await queue.submit(request)
                XCTFail("Accepted frame \(frame)")
            } catch RenderJobError.invalidFrameRange { }
        }
        let jobs = await queue.allJobs()
        XCTAssertTrue(jobs.isEmpty)
        XCTAssertEqual(backend.renderedCallCount, 0)
    }

    func testQueueReservesManifestAgainstCaseVariantStill() async throws { try await checkQueueReservation(.manifest) }
}

extension PolyJobsTests {
    private struct PreflightGateFS: StorageFileSystem {
        let directory: URL
        let pause: @Sendable () -> Void
        private let base = LocalFileSystem()

        func contentsOfDirectory(at url: URL) throws -> [URL] {
            let entries = try base.contentsOfDirectory(at: url)
            if url == directory { pause() }
            return entries
        }

        func readData(at url: URL) throws -> Data { try base.readData(at: url) }
        func writeData(_ data: Data, to url: URL) throws { try base.writeData(data, to: url) }
        func createDirectory(at url: URL, withIntermediateDirectories parents: Bool) throws {
            try base.createDirectory(at: url, withIntermediateDirectories: parents)
        }
        func removeItem(at url: URL) throws { try base.removeItem(at: url) }
        func replaceItem(at url: URL, withItemAt source: URL) throws { try base.replaceItem(at: url, withItemAt: source) }
        func publishNewPackage(at url: URL, from stage: URL) throws { try base.publishNewPackage(at: url, from: stage) }
        func itemExists(at url: URL) -> Bool { base.itemExists(at: url) }
        func attributes(at url: URL) throws -> FileAttributes { try base.attributes(at: url) }
        func fileIdentity(at url: URL) throws -> FileIdentity { try base.fileIdentity(at: url) }
        func fsync(at url: URL) throws { try base.fsync(at: url) }
        func isSymlink(at url: URL) throws -> Bool { try base.isSymlink(at: url) }
        func availableSpaceBytes(at url: URL) throws -> UInt64 { try base.availableSpaceBytes(at: url) }
    }

    private func checkCancelDuringSubmission(slots: Int, duringProvider: Bool) async throws {
        let folder = try makeTempDirectory(), freshFolder = try makeTempDirectory()
        let scene = sequenceSources().a
        let request = twoFrames(scene, in: folder, .refuseExisting)
        let old = MockFrameRenderBackend(), fresh = MockFrameRenderBackend()
        let entered = expectation(description: "submission suspended with \(slots) slots")
        let release = DispatchSemaphore(value: 0)
        let didPause = OSAllocatedUnfairLock(initialState: false)
        let pause: @Sendable () -> Void = {
            guard didPause.withLock({ paused in
                if paused { return false }
                paused = true
                return true
            }) else { return }
            entered.fulfill()
            XCTAssertEqual(release.wait(timeout: .now() + 30), .success)
            XCTAssertTrue(Task.isCancelled, "The detached step must observe cancellation too")
        }
        let fs = PreflightGateFS(directory: folder, pause: { if !duringProvider { pause() } })
        let queue = RenderJobQueue(backendProvider: {
            if duringProvider { pause() }
            return old
        }, fileSystem: fs, maxConcurrentJobs: slots)

        let pending = Task { try await queue.submit(request) }
        let freshID: RenderJobID
        do {
            defer { release.signal() }
            await fulfillment(of: [entered], timeout: 10)
            let before = await queue.allJobs()
            XCTAssertTrue(before.isEmpty)
            await queue.cancelAll()

            // New submissions can run while a cancelled backend or filesystem call unwinds.
            freshID = try await queue.submit(twoFrames(scene, in: freshFolder, .refuseExisting), backend: fresh)
            let completed = await queue.waitForJob(freshID)
            XCTAssertEqual(completed.state, .completed)
            XCTAssertEqual(fresh.renderedFrames, [0, 1])
            let draining = await queue.hasUnfinishedJobs()
            XCTAssertTrue(draining)
        }
        do {
            let unexpected = try await pending.value
            _ = await queue.waitForJob(unexpected)
            XCTFail("Cancelled submission became job \(unexpected)")
        } catch RenderJobError.cancelled { }

        let jobs = await queue.allJobs()
        let unfinished = await queue.hasUnfinishedJobs()
        XCTAssertEqual(jobs.map(\.id), [freshID])
        XCTAssertFalse(unfinished)
        XCTAssertEqual(old.renderedCallCount, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testCancelAllDuringBackendCreation() async throws {
        for slots in [1, 2] { try await checkCancelDuringSubmission(slots: slots, duringProvider: true) }
    }

    func testCancelAllDuringFilesystemPreflight() async throws {
        for slots in [1, 2] { try await checkCancelDuringSubmission(slots: slots, duringProvider: false) }
    }
}
