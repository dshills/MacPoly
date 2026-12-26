import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// The light of a finished picture in layers that add up to it.
final class LightLayerTests: XCTestCase {
    /// A chalk ball, a glass ball and a glowing ball on a shiny floor, under one lamp.
    private func packet(glow: Bool = false) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        if glow { scene.environment.postProcess = PostProcessSettings(bloomEnabled: true, bloomThreshold: 0.5, bloomIntensity: 1, bloomSpread: 0.1) }
        for id in scene.objectOrder {
            if scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false } else {
                scene.objects[id]?.transform = CameraMath.cameraWorldTransform(eye: [0, 1.5, 3], target: [0, 0.3, 0])
            }
        }
        let shiny = MaterialResource(name: "Shiny", baseColorFactor: [0.8, 0.8, 0.8, 1], metallicFactor: 1, roughnessFactor: 0.2)
        let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.3, 0.2, 1], roughnessFactor: 1)
        let glass = MaterialResource(name: "Glass", baseColorFactor: [1, 1, 1, 1], roughnessFactor: 0.05, transmissionFactor: 1)
        let ember = MaterialResource(name: "Ember", baseColorFactor: [0.1, 0.1, 0.1, 1], roughnessFactor: 1, emissiveFactor: [2, 0.6, 0.1])
        var commands: [DocumentCommand] = [shiny, chalk, glass, ember].map { .createMaterial(material: $0) }
        let floor = MeshHandle.plane(width: 8, depth: 8), ball = MeshHandle.uvSphere(radius: 0.4, segments: 32, rings: 16)
        for (name, mesh, material, place) in [("Floor", floor, shiny, SIMD3<Double>(0, 0, 0)), ("Chalk", ball, chalk, [-0.9, 0.4, 0]),
                                              ("Glass", ball, glass, [0, 0.45, 0.2]), ("Ember", ball, ember, [0.9, 0.4, 0])] {
            commands.append(.addObject(object: SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh))
        }
        commands.append(.addObject(object: SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [-1, 1.8, 1]),
                                                       kind: .light(LightData(kind: .point, intensity: 14))), mesh: nil))
        scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Balls"), to: scene, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    private func worst(_ layers: [LightLayer], _ plane: (LightLayer) -> [SIMD4<Float>], _ beauty: [SIMD4<Float>]) -> Float {
        let parts = layers.map(plane)
        return beauty.indices.reduce(0) { worst, i in
            let sum = parts.reduce(SIMD4<Float>.zero) { $0 + $1[i] }
            return (0..<3).reduce(worst) { max($0, abs(sum[$1] - max(0, beauty[i][$1])) / max(1, abs(beauty[i][$1]))) }
        }
    }

    func testLayersAreFittedToThePicture() throws {
        let beauty: [SIMD4<Float>] = [[4, 2, 1, 1], [0, 0, 0, 1], [0.5, 0, 3, 0.5], [1, 1, 1, 1]]
        let made = LightLayerPicture.fitted([
            .matte: [[1, 1, 0, 1], [1, 0, 0, 1], .zero, .zero],
            .reflections: [[1, 0, 1, 1], .zero, .zero, .zero],
            .glow: [[0, 1, -1, 0], .zero, [1, 0, 1, 0], .zero],
            .direct: [[1, 0.5, 0, 0], .zero, .zero, .zero],
            .shadow: [[-1, 2, 0, 1], .zero, .zero, .zero]
        ], to: beauty, height: 2)
        func plane(_ layer: LightLayer) -> [SIMD4<Float>] { made[layer] ?? .init(repeating: .zero, count: 4) }
        XCTAssertLessThan(worst(LightLayer.whole, plane, beauty), 1e-5)
        XCTAssertLessThan(worst(LightLayer.bySource + [.glow, .fog], plane, beauty), 1e-5)
        XCTAssertEqual(plane(.reflections)[0], [2, 0, 1, 0], "Each keeps its part of the light")
        XCTAssertEqual(plane(.matte)[3], [1, 1, 1, 0], "Light that no layer knows is matte light")
        XCTAssertEqual(plane(.shadow)[0], [0, 2, 0, 0])
        XCTAssertNil(made[.throughGlass])
        XCTAssertTrue(made.values.joined().allSatisfy { $0.min() >= 0 })
    }

    /// The compositing canvas offers every layer, under the same name.
    func testTheCanvasKnowsEveryLayer() throws {
        let passes = CompositeRenderPass.all(custom: [])
        for layer in LightLayer.allCases {
            let pass = try XCTUnwrap(passes.first { $0.pass == layer.pass }, layer.rawValue)
            XCTAssertEqual(pass.title, layer.title)
            XCTAssertEqual(pass.socket, .color)
            XCTAssertTrue(pass.needsRealistic)
        }
    }

    func testNamesAreThoseOfTheTracer() {
        XCTAssertTrue(Set(LightLayer.allCases.map(\.pass)).isSubset(of: PTTransportPasses.names))
        XCTAssertEqual(Set(LightLayer.allCases.map(\.pass)).count, LightLayer.allCases.count)
        XCTAssertEqual(Set(LightLayer.allCases.map(\.title)).count, LightLayer.allCases.count)
    }

    func testLayersOfARealPicture() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device), scene = try packet(), side = 270 // More than one tile
        for clean in [true, false] {
            let settings = PathTracerSettings(samplesPerPixel: 32, maxBounces: 4, enableDenoiser: clean)
            var steps = [Double]()
            let picture = try LightLayerPicture.trace(scene, width: side, height: side, settings: settings, with: tracer, progress: { steps.append($0) })
            XCTAssertEqual(steps, steps.sorted())
            XCTAssertLessThan(worst(LightLayer.whole, picture.plane, picture.beauty), 1e-3, "clean \(clean)")
            XCTAssertLessThan(worst(LightLayer.bySource + [.glow, .fog], picture.plane, picture.beauty), 1e-3, "clean \(clean)")
            XCTAssertEqual(picture.filled, LightLayer.allCases.filter { $0 != .fog })
            for layer in picture.filled where layer != .shadow { XCTAssertGreaterThan(try XCTUnwrap(picture.shares[layer]), 0.002, layer.rawValue) }
            XCTAssertEqual(LightLayer.whole.compactMap { picture.shares[$0] }.reduce(0, +), 1, accuracy: 0.01)

            let shown = try XCTUnwrap(ColorService.decodeRGBA8(data: tracer.finishedPNG(picture, look: scene), isSRGB: true)).bytes
            let rendered = try tracer.renderFrame(packet: scene, width: side, height: side, settings: settings).rgba8SRGBBytes
            let far = zip(shown, rendered).filter { abs(Int($0) - Int($1)) > 6 }.count
            XCTAssertLessThan(Double(far) / Double(rendered.count), 0.02, "The picture is the one that Render saves, clean \(clean)")

            // The glow of the scene belongs to the whole picture and never to a layer.
            let shining = try packet(glow: true)
            func bytes(_ layer: LightLayer?, _ look: RenderPacket, glow: Bool = true) throws -> [UInt8] {
                try XCTUnwrap(ColorService.decodeRGBA8(data: tracer.finishedPNG(picture, layer: layer, look: look, sceneGlow: glow), isSRGB: true)).bytes
            }
            let glowing = try bytes(nil, shining), expected = try tracer.renderFrame(packet: shining, width: side, height: side, settings: settings).rgba8SRGBBytes
            XCTAssertGreaterThan(zip(glowing, shown).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / shown.count, 2)
            XCTAssertLessThan(Double(zip(glowing, expected).filter { abs(Int($0) - Int($1)) > 6 }.count) / Double(expected.count), 0.02, "With glow, clean \(clean)")
            XCTAssertEqual(try bytes(nil, shining, glow: false), try bytes(nil, scene))
            XCTAssertEqual(try bytes(.reflections, shining), try bytes(.reflections, scene))

            let film = picture.film([.reflections, .fog])
            XCTAssertTrue(["Combined.A", "Albedo.R", "Normal.X", "Depth.Z", "Glossy.R", "Volume.B"].allSatisfy { film.channels["ViewLayer." + $0] != nil })
            XCTAssertNil(film.channels["ViewLayer.Diffuse.R"])
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: "light-layers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = try LightLayerPicture.trace(scene, width: 64, height: 64, settings: PathTracerSettings(samplesPerPixel: 8, enableDenoiser: false), with: tracer)
        let files = try tracer.writePictures(small, layers: [.reflections, .fog], to: folder, look: scene)
        XCTAssertEqual(files.map(\.lastPathComponent), ["Picture.png", "Reflections.png"])
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertThrowsError(try LightLayerPicture.trace(scene, width: 4096, height: 4096, settings: PathTracerSettings(samplesPerPixel: 1), with: tracer))
    }
}
