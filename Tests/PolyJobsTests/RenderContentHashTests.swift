import PolyCore
import PolyJobs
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

        // Encode the old v1 content bytes independently for this default scene and range.
        func resume() throws {
            scene.compositeGraph = graph
            var bytes = Data()
            func number(_ value: Int) {
                withUnsafeBytes(of: Int64(value).littleEndian) { bytes.append(contentsOf: $0) }
            }
            for field in ["macpoly.render.content.v1", scene.semanticHash(), camera.uuidString, "null"] {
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
        try resume()
        graph.muted = nil
        graph.isActive = false
        try resume()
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
