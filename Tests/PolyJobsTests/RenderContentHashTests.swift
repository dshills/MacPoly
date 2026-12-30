import PolyCore
@testable import PolyJobs
import XCTest

/// A stopped sequence goes on only while the picture would still be the same.
final class RenderContentHashTests: XCTestCase {
    private func hash(_ change: (inout EnvironmentSettings) -> Void = { _ in }) -> String {
        var scene = Self.scene
        change(&scene.environment)
        return RenderSequenceManifest.computeContentHash(snapshot: scene, cameraID: nil, clipID: nil, settings: scene.renderSettings, startFrame: 0, endFrame: 10)
    }
    private static let scene = DocumentSnapshot.makeDefault()

    func testQuickSequenceRejectsLegacyMaskCoverageOnlyForLiveMasks() throws {
        var scene = DocumentSnapshot.makeDefault()
        var effect = CompositeEffect(.materialMask, ["source": .string("Other"), "offset": .int(2)])
        effect.targets = [try XCTUnwrap(scene.materials.keys.first).rawValue]
        let node = CompositeNode(.effect(effect)), camera = try XCTUnwrap(scene.renderSettings.activeCameraID)
        var graph = CompositeGraph(canvas: .init(width: 64, height: 64), nodes: [node], links: [],
                                   outputs: [.init("Output", node: node.id)])
        graph.sources = ["Other": .render(scene: nil, layer: nil, camera: camera)]
        graph.isActive = true
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = RenderOutputTarget.sequence(startFrame: 0, endFrame: 1, outputDirectory: folder, filenamePrefix: "Turn")
        let file = try XCTUnwrap(target.manifestURL)
        let settings = scene.renderSettings

        // Encode independently, without the mask revision. v1 must always
        // expire, even for a default scene that *now* has an opaque surface.
        func resume(_ version: String = "v2") throws {
            scene.compositeGraph = graph
            var bytes = Data()
            func number(_ value: Int) {
                withUnsafeBytes(of: Int64(value).littleEndian) { bytes.append(contentsOf: $0) }
            }
            let hash = version == "v1" ? scene.semanticHash() : scene.comparisonHash()
            for field in ["macpoly.render.content." + version, hash, camera.uuidString, "null"] {
                number(field.utf8.count)
                bytes.append(contentsOf: field.utf8)
            }
            number(settings.width); number(settings.height); number(settings.samplesPerPixel)
            bytes.append(settings.transparentBackground ? 1 : 0)
            number(0); number(1)
            let request = RenderJobRequest(snapshot: scene, target: target, collisionPolicy: .resume)
            let legacy = RenderSequenceManifest(contentHash: RenderSequenceManifest.sha256Hex(bytes),
                rendererBuild: request.rendererBuild, documentName: scene.name, cameraID: camera,
                width: settings.width, height: settings.height, samplesPerPixel: settings.samplesPerPixel,
                transparentBackground: settings.transparentBackground, startFrame: 0, endFrame: 1)
            try legacy.encodeCanonicalJSON().write(to: file)
            _ = try RenderJobRunner.preflight(request: request)
        }
        XCTAssertThrowsError(try resume()) { error in
            guard case RenderJobError.staleResumeManifest(let reason) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(reason.contains("contentHash"), reason)
        }
        graph.muted = [node.id]
        XCTAssertThrowsError(try resume("v1")) { error in
            guard case RenderJobError.staleResumeManifest = error else { return XCTFail("\(error)") }
        }
        try resume()
        graph.muted = nil
        graph.isActive = false
        try resume()
    }

    func testResumeChecksExtendedMaterialsInBothDirections() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = Self.scene
        let id = try XCTUnwrap(original.materials.keys.first)
        let build = try PathTracedFrameRenderBackend.sequenceBuild(PathTracedFrameRenderBackend.defaultRendererBuild,
                                                                  settings: .init(samplesPerPixel: 8, maxBounces: 3))
        func request(_ scene: DocumentSnapshot, _ name: String, _ policy: RenderCollisionPolicy) -> RenderJobRequest {
            RenderJobRequest(snapshot: scene, settings: .init(width: 64, height: 48),
                             target: .sequence(startFrame: 40, endFrame: 41, outputDirectory: folder.appendingPathComponent(name),
                                               filenamePrefix: "Frame"), collisionPolicy: policy, rendererBuild: build)
        }
        func publish(_ scene: DocumentSnapshot, _ name: String) throws {
            let job = request(scene, name, .refuseExisting)
            let plan = try RenderJobRunner.preflight(request: job)
            let result = RenderJobRunner.execute(jobID: RenderJobID(), request: job, preflight: plan,
                                                  backend: MockFrameRenderBackend(rendererBuild: build))
            XCTAssertEqual(result.state, .completed)
            XCTAssertEqual(result.completedFrames, 2)
            var later = scene
            later.revision += 1
            XCTAssertEqual(try RenderJobRunner.preflight(request: request(later, name, .resume)).framesToRender, [])
        }
        func refuse(_ scene: DocumentSnapshot, _ name: String, _ edit: String) {
            XCTAssertThrowsError(try RenderJobRunner.preflight(request: request(scene, name, .resume)), edit) { error in
                guard case RenderJobError.staleResumeManifest(let reason) = error else { return XCTFail("\(error)") }
                XCTAssertTrue(reason.contains("contentHash"), reason)
            }
        }

        try publish(original, "opaque")
        let changes: [String: (inout MaterialResource) -> Void] = [
            "coat": { $0.clearcoatFactor = 1 }, "coat roughness": { $0.clearcoatRoughness = 0.3 },
            "sheen": { $0.sheenColor = [0.4, 0.1, 0.3] }, "sheen roughness": { $0.sheenRoughness = 0.9 },
            "glass": { $0.transmissionFactor = 1 }, "index": { $0.ior = 1.7 }, "dispersion": { $0.dispersion = 0.7 },
            "film": { $0.iridescenceFactor = 0.8 }, "thickness": { $0.iridescenceThicknessNM = 700 },
            "pattern": { $0.surfacePattern = .marble }, "frequency": { $0.patternScale = 8 },
            "scattering": { $0.subsurfaceFactor = 0.6 }
        ]
        for (label, change) in changes {
            var edited = original
            change(&edited.materials[id]!)
            refuse(edited, "opaque", label)
        }
        var glass = original
        glass.materials[id]?.transmissionFactor = 1
        try publish(glass, "glass")
        refuse(original, "glass", "revert glass to opaque")
    }

    func testTransformConstraintParametersCountEvenWhenTheKindIsUnchanged() throws {
        let base = DocumentSnapshot.makeDefault()
        let subject = try XCTUnwrap(base.defaultInitialSelection.activeObjectID)
        let target = try XCTUnwrap(base.renderSettings.activeCameraID)
        let changes: [(ObjectConstraintKind, ObjectConstraintKind)] = [
            (.trackTo(targetObjectID: target, trackAxis: .negZ, upAxis: .y),
             .trackTo(targetObjectID: target, trackAxis: .posZ, upAxis: .y)),
            (.copyLocation(targetObjectID: target, useX: true, useY: true, useZ: true, offset: .zero),
             .copyLocation(targetObjectID: target, useX: true, useY: true, useZ: true, offset: [3, 0, 0])),
            (.copyRotation(targetObjectID: target, useX: true, useY: false, useZ: true),
             .copyRotation(targetObjectID: target, useX: true, useY: true, useZ: true)),
            (.copyScale(targetObjectID: target, useX: true, useY: true, useZ: true),
             .copyScale(targetObjectID: nil, useX: true, useY: true, useZ: true)),
            (.limitLocation(min: .zero, max: nil), .limitLocation(min: nil, max: .zero)),
            (.limitRotation(minDegrees: nil, maxDegrees: [45, 60, 90]),
             .limitRotation(minDegrees: nil, maxDegrees: [45, 60, 180])),
            (.orbitAround(targetObjectID: target, radius: 2, speedDegreesPerSecond: 30, axis: .y, phaseDegrees: 0),
             .orbitAround(targetObjectID: target, radius: 2, speedDegreesPerSecond: 30, axis: .y, phaseDegrees: 45)),
            (.followPath(controlPoints: [.zero, [1, 0, 0]], cyclic: false, speed: 1, phase: 0, alignToTangent: false),
             .followPath(controlPoints: [.zero, [2, 0, 0]], cyclic: false, speed: 1, phase: 0, alignToTangent: false))
        ]
        func content(_ scene: DocumentSnapshot) -> String {
            RenderSequenceManifest.computeContentHash(snapshot: scene, cameraID: target, clipID: nil,
                settings: scene.renderSettings, startFrame: 0, endFrame: 1)
        }
        for (before, after) in changes {
            var scene = base
            scene.objects[subject]?.constraints = [ObjectConstraint(kind: before)]
            let original = content(scene), legacy = scene.semanticHash()
            scene.revision += 1
            XCTAssertEqual(content(scene), original, before.schemaName)
            scene.objects[subject]?.constraints[0].kind = after
            XCTAssertNotEqual(content(scene), original, before.schemaName)
            XCTAssertEqual(scene.semanticHash(), legacy, "Stored library fingerprint for \(before.schemaName)")
            scene.objects[subject]?.constraints[0].kind = before
            XCTAssertEqual(content(scene), original, before.schemaName)
        }
    }

    func testMovingAConstrainedObjectRefusesCompletedFrames() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let goal = SceneObject(name: "Goal", collectionID: scene.rootCollectionID, kind: .empty)
        func apply(_ command: DocumentCommand) throws {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init(), nextRevision: scene.revision + 1).get().snapshot
        }
        try apply(.addObject(object: goal, mesh: nil))
        var rule = ObjectConstraint(kind: .copyLocation(targetObjectID: goal.id, useX: true, useY: true, useZ: true, offset: .zero))
        try apply(.addConstraint(objectID: cube, constraint: rule))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func request(_ policy: RenderCollisionPolicy) -> RenderJobRequest {
            RenderJobRequest(snapshot: scene, settings: .init(width: 64, height: 48),
                             target: .sequence(startFrame: 0, endFrame: 1, outputDirectory: folder, filenamePrefix: "Move"),
                             collisionPolicy: policy)
        }
        let job = request(.refuseExisting)
        let plan = try RenderJobRunner.preflight(request: job)
        let result = RenderJobRunner.execute(jobID: RenderJobID(), request: job, preflight: plan,
                                             backend: MockFrameRenderBackend(rendererBuild: job.rendererBuild))
        XCTAssertEqual(result.state, .completed)
        XCTAssertEqual(try RenderJobRunner.preflight(request: request(.resume)).framesToRender, [])
        rule.kind = .copyLocation(targetObjectID: goal.id, useX: true, useY: true, useZ: true, offset: [3, 0, 0])
        try apply(.updateConstraint(objectID: cube, constraint: rule))
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: request(.resume))) { error in
            guard case RenderJobError.staleResumeManifest = error else { return XCTFail("\(error)") }
        }
    }

    func testEveryPartOfTheLookAndTheSkyCounts() {
        let changes: [String: (inout EnvironmentSettings) -> Void] = [
            "tone": { $0.postProcess.toneMapper = ToneMapperMode.allCases.first { $0 != .aces }! },
            "color look": { $0.postProcess.colorLook = .goldenHour }, "glare": { $0.postProcess.anamorphicGlare = 0.3 },
            "color fringes": { $0.postProcess.chromaticAberration = 0.3 }, "grain": { $0.postProcess.filmGrain = 0.3 },
            "sky shown": { $0.hdriVisibleInBackground = true }, "haze": { $0.atmosphere = .goldenMist }
        ]
        for (name, change) in changes { XCTAssertNotEqual(hash(change), hash(), name) }
        XCTAssertEqual(Set(changes.values.map { hash($0) }).count, changes.count)
        let turned = hash { $0.hdriVisibleInBackground = true; $0.hdriRotationDegrees = 90 }
        let blurred = hash { $0.hdriVisibleInBackground = true; $0.hdriBackgroundBlur = 0.9 }
        XCTAssertEqual(Set([turned, blurred, hash { $0.hdriVisibleInBackground = true }]).count, 3)
        XCTAssertEqual(hash(), hash())
    }
}
