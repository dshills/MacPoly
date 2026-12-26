import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Metal
import os
import PolyCore
import PolyEvaluation
@testable import PolyJobs
@testable import PolyMetal
import simd
import XCTest

/// Scenes, graphs and pictures for tests of composited renders.
enum CompositeFixture {
    static let quick = Result { try MetalFrameRenderBackend() }

    static func graph(_ width: Int = 64, _ height: Int = 48, _ operation: CompositeOperation? = nil, reference: CompositeReference = .init("Render"),
                      source: CompositeSource? = nil) -> CompositeGraph {
        let input = CompositeNode(.input(reference))
        let node = operation.map { CompositeNode($0) }
        var graph = CompositeGraph(canvas: .init(width: width, height: height), nodes: [input] + (node.map { [$0] } ?? []),
                                   links: node.map { [input.link(to: $0)] } ?? [], outputs: [.init("Output", node: node?.id ?? input.id)])
        if let source { graph.sources = [reference.source: source] }
        graph.isActive = true
        return graph
    }

    /// A red panel one meter wide and two high in front of a camera that sees four meters by three.
    static func panel(emission: SIMD3<Double> = [2, 0, 0], moves: Bool = false, cameraMoves: Bool = false) throws -> (scene: DocumentSnapshot, panel: ObjectID, camera: ObjectID, material: MaterialID) {
        let mesh = try MeshHandle.buildFromRaw(positions: [[-0.5, -1, 0], [0.5, -1, 0], [0.5, 1, 0], [-0.5, 1, 0]], faceCornerCounts: [4],
                                               faceVertexIndices: [0, 1, 2, 3], cornerUVs: [[0, 0], [1, 0], [1, 1], [0, 1]]).get().mesh
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let material = MaterialResource(emissiveFactor: emission)
        let panel = SceneObject(name: "Panel", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 0, 5], target: .zero),
                                 kind: .camera(.init(projection: .orthographic(width: 4))))
        scene.objects = [panel.id: panel, camera.id: camera]
        scene.objectOrder = [panel.id, camera.id]
        scene.collections[root]?.objectIDs = [panel.id, camera.id]
        scene.renderSettings.activeCameraID = camera.id
        scene.materials[material.id] = material
        scene.meshes[mesh.meshID] = mesh
        scene.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        var tracks = [AnimationTrack]()
        let end = TimeClock.frameToTicks(frame: 10, fps: 24)
        // One meter for each frame.
        if moves { tracks.append(.init(target: .objectTranslation(panel.id), keyframes: [.init(tick: 0, value: .vec3([-1, 0, 0])), .init(tick: end, value: .vec3([9, 0, 0]))])) }
        if cameraMoves { tracks.append(.init(target: .objectTranslation(camera.id), keyframes: [.init(tick: 0, value: .vec3([1, 0, 5])), .init(tick: end, value: .vec3([-9, 0, 5]))])) }
        if !tracks.isEmpty {
            let clip = AnimationClip(name: "Move", fps: 24, startFrame: 0, endFrame: 10, tracks: tracks)
            scene.clips[clip.id] = clip
            scene.renderSettings.activeClipID = clip.id
        }
        return (scene, panel.id, camera.id, material.id)
    }

    static func filmColor() throws -> FilmColorConfiguration {
        var cube = Data()
        for b in 0..<17 { for g in 0..<17 { for r in 0..<17 { for value in [r, g, b] { withUnsafeBytes(of: Float(value) / 20) { cube.append(contentsOf: $0) } } } } }
        let digest = SHA256.hash(data: cube).map { String(format: "%02x", $0) }.joined()
        let profile: [String: Any] = ["version": 1, "workingSpace": "Linear Rec.709", "display": "sRGB", "view": "Test", "look": "", "configDigest": digest,
                                      "dependencyDigests": ["test": digest], "dimension": 17, "roles": ["scene_linear": "Linear Rec.709", "data": "Non-Color"],
                                      "exposure": 0, "cubeDigest": digest, "cube": cube.base64EncodedString()]
        return try JSONDecoder().decode(FilmColorConfiguration.self, from: JSONSerialization.data(withJSONObject: profile))
    }

    static func render(_ scene: DocumentSnapshot, _ backend: any FrameRenderBackend, tick: Int64 = 0, width: Int = 64, height: Int = 48, samples: Int = 4,
                       transparent: Bool = false, region: FilmRegion? = nil, token: RenderCancellationToken = .init()) throws -> Data {
        let request = FrameFilmRequest(snapshot: scene, tick: tick, camera: scene.renderSettings.activeCameraID, width: width, height: height, region: region, isTransparent: transparent)
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: request.shownClip, tick: tick, quality: .full, cameraObjectID: request.camera, aspectRatio: Double(width) / Double(height))
        return try backend.renderFrame(request: request, packet: packet, samplesPerPixel: samples, cancellationToken: token)
    }

    static func pixels(_ png: Data) throws -> [SIMD4<UInt8>] {
        let decoded = try XCTUnwrap(ColorService.decodeRGBA8(data: png, isSRGB: true))
        return (0..<decoded.width * decoded.height).map { i in SIMD4(decoded.bytes[i * 4], decoded.bytes[i * 4 + 1], decoded.bytes[i * 4 + 2], decoded.bytes[i * 4 + 3]) }
    }

    static func needsTracing() throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
    }

    /// Fails when anything is asked for.
    struct Untouched: FrameFilmSource, FilmResolving {
        func film(_ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm { throw CompositeError("Unexpected film.") }
        func png(_ film: LinearFilm, packet: RenderPacket, transparent: Bool, region: FilmRegion?) throws -> Data { throw CompositeError("Unexpected picture.") }
    }
}

final class CompositedRenderTests: XCTestCase {
    /// The variants whose last steps differ.
    private func scenes() throws -> [(name: String, scene: DocumentSnapshot, transparent: Bool)] {
        var plain = DocumentSnapshot.makeDefault()
        plain.environment.exposureStops = 0.4
        var effects = plain
        effects.environment.postProcess = PostProcessSettings(ssaoEnabled: true, bloomEnabled: true, bloomThreshold: 0.3, fxaaEnabled: true, vignetteIntensity: 0.4,
                                                              toneMapper: .aces, anamorphicGlare: 0.6, chromaticAberration: 0.8, filmGrain: 0.3)
        var glowing = plain
        glowing.environment.postProcess = PostProcessSettings(bloomEnabled: true, bloomThreshold: 0.3, bloomIntensity: 1, bloomSpread: 0.1)
        var glassy = plain
        for id in glassy.materials.keys { glassy.materials[id]?.baseColorFactor.w = 0.5; glassy.materials[id]?.alphaMode = .blend }
        var film = plain
        film.filmColor = try CompositeFixture.filmColor()
        var filmEffects = effects
        filmEffects.filmColor = film.filmColor
        var preset = plain
        preset.environment.preset = .transparent
        return [("plain", plain, false), ("transparent", plain, true), ("effects", effects, false), ("transparent effects", effects, true), ("see-through", glassy, false),
                ("see-through transparent", glassy, true), ("film view", film, false), ("transparent film view", film, true), ("film view effects", filmEffects, false),
                ("transparent backdrop", preset, false), ("glow", glowing, false)]
    }

    func testStraightGraphKeepsTheBytesOfQuickPictures() throws {
        let engine = try CompositeFixture.quick.get()
        let composited = CompositedFrameBackend(wrapping: engine)
        XCTAssertEqual(try Set(scenes().map { try CompositeFixture.render($0.scene, engine, transparent: $0.transparent) }).count, 11, "Every variant must show")
        for (name, scene, transparent) in try scenes() {
            for samples in [1, 4] {
                let expected = try CompositeFixture.render(scene, engine, width: 97, height: 61, samples: samples, transparent: transparent)
                var graphed = scene
                graphed.compositeGraph = CompositeFixture.graph()
                let actual = try CompositeFixture.render(graphed, composited, width: 97, height: 61, samples: samples, transparent: transparent)
                XCTAssertEqual(actual, expected, "\(name), \(samples)")
            }
        }
    }

    func testStraightGraphKeepsTheBytesOfRealisticPictures() throws {
        try CompositeFixture.needsTracing()
        for denoise in [true, false] {
            let engine = try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: 5, maxBounces: 3, enableDenoiser: denoise, apertureFStop: 2.8))
            let composited = CompositedFrameBackend(wrapping: engine)
            for (name, scene, transparent) in try scenes() {
                let expected = try CompositeFixture.render(scene, engine, width: 97, height: 61, transparent: transparent)
                var graphed = scene
                graphed.compositeGraph = CompositeFixture.graph()
                XCTAssertEqual(try CompositeFixture.render(graphed, composited, width: 97, height: 61, transparent: transparent), expected, "\(name), denoised \(denoise)")
            }
        }
    }

    /// Films are traced in tiles of 1024 pixels, or 512 with extra passes, while normal renders are whole.
    func testStraightGraphKeepsTheBytesAcrossTilesAndWithExtraPasses() throws {
        try CompositeFixture.needsTracing()
        let engine = try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: 3, maxBounces: 3))
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.postProcess = PostProcessSettings(vignetteIntensity: 0.3, anamorphicGlare: 0.5, chromaticAberration: 0.5, filmGrain: 0.2)
        let expected = try CompositeFixture.render(scene, engine, width: 1100, height: 70)
        scene.compositeGraph = CompositeFixture.graph()
        XCTAssertEqual(try CompositeFixture.render(scene, CompositedFrameBackend(wrapping: engine), width: 1100, height: 70), expected)

        let films = SceneFilmSource()
        var request = FrameFilmRequest(snapshot: scene, width: 1100, height: 70, engine: .pathTracer, tracing: engine.tracing)
        let packet = SceneEvaluator().evaluate(snapshot: scene, tick: 0, quality: .full, aspectRatio: 1100.0 / 70)
        for needs in [Set(["Normal"]), ["Direct", "ObjectID"], ["Vector"]] {
            request.needs = needs
            let film = try films.film(request) { false }
            for pass in needs { XCTAssertTrue(film.channels.keys.contains { $0.hasPrefix("ViewLayer.\(pass).") }, pass) }
            // Extra passes need the full kernel, and it rounds a little differently from the quick one of the normal render.
            let steps = try zip(CompositeFixture.pixels(films.png(film, packet: packet, transparent: false, region: nil)), CompositeFixture.pixels(expected))
                .flatMap { a, b in (0..<4).map { abs(Int(a[$0]) - Int(b[$0])) } }
            print("QUICK extra passes \(needs.sorted()): most \(steps.max() ?? 0) of 255, \(steps.filter { $0 > 0 }.count) of \(steps.count) values")
            XCTAssertLessThanOrEqual(steps.max() ?? 0, 1, "\(needs)")
        }
    }

    func testGraphThatIsSwitchedOffIsNotTouched() throws {
        let engine = try CompositeFixture.quick.get()
        let untouched = CompositedFrameBackend(wrapping: engine, films: CompositeFixture.Untouched(), resolve: CompositeFixture.Untouched())
        var scene = DocumentSnapshot.makeDefault()
        let expected = try CompositeFixture.render(scene, engine)
        for state in [Bool?.none, false] {
            scene.compositeGraph = CompositeFixture.graph(64, 48, .exposure(stops: -3))
            scene.compositeGraph?.isActive = state
            XCTAssertEqual(try CompositeFixture.render(scene, untouched), expected)
        }
        scene.compositeGraph?.isActive = true
        XCTAssertThrowsError(try CompositeFixture.render(scene, untouched))
        XCTAssertNotEqual(try CompositeFixture.render(scene, CompositedFrameBackend(wrapping: engine)), expected)
    }
}
