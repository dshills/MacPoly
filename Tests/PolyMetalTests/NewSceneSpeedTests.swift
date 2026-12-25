import MetalKit
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// What the start of a new project costs in the live view, on a small and a large scene. MACPOLY_START_TIMES=1 measures.
/// MACPOLY_START_PICTURES=folder also keeps pictures, before and after.
@MainActor
final class NewSceneSpeedTests: XCTestCase {
    private func scene(large: Bool) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        func add(_ name: String, _ mesh: MeshHandle, _ color: SIMD4<Double>, _ places: [SIMD3<Double>], glow: SIMD3<Double> = .zero) {
            let material = MaterialResource(name: name, baseColorFactor: color, roughnessFactor: 0.6, emissiveFactor: glow)
            scene.materials[material.id] = material
            scene.meshes[mesh.meshID] = mesh
            for place in places {
                let object = SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                         kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
                scene.objects[object.id] = object
                scene.objectOrder.append(object.id)
                scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            }
        }
        add("Ground", .cube(size: [large ? 60 : 9, 0.2, large ? 60 : 9]), [0.5, 0.42, 0.33, 1], [[0, -1.1, 0]])
        add("Ball", .uvSphere(radius: 0.6, segments: 32, rings: 16), [0.7, 0.25, 0.12, 1], [[1.7, -0.4, 0.8]])
        add("Lamp", .uvSphere(radius: 0.25, segments: 24, rings: 12), [1, 0.8, 0.5, 1], [[-1.5, -0.75, 1.4]], glow: [6, 3.6, 1.4])
        if large {
            add("Stone", .uvSphere(radius: 0.4, segments: 48, rings: 24), [0.45, 0.47, 0.5, 1],
                (0..<1_600).map { [Double($0 % 40) * 1.4 - 27, -0.7, Double($0 / 40) * 1.4 - 27] })
        }
        return scene
    }

    /// Each effect of a new project alone on top of the old start, then all together. "before" and "after" are the two ends.
    func testWhatEachEffectOfTheStartCosts() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_START_TIMES"] == "1" else { throw XCTSkip("Set MACPOLY_START_TIMES=1 to measure.") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var old = scene(large: false)
        old.realisticSurfaces = true
        let start = old.asNewScene()
        let new = PostProcessSettings.newScene
        func with(_ name: String, _ change: (inout PostProcessSettings) -> Void) -> (String, DocumentSnapshot) {
            var scene = old
            change(&scene.environment.postProcess)
            return (name, scene)
        }
        var softLights = start
        softLights.environment.postProcess = old.environment.postProcess
        let scenes = [
            ("before", old),
            with("dark corners") { $0.ssaoEnabled = true },
            with("narrow glow") { $0.bloomEnabled = new.bloomEnabled; $0.bloomThreshold = new.bloomThreshold; $0.bloomIntensity = new.bloomIntensity },
            with("wide glow") {
                $0.bloomEnabled = new.bloomEnabled; $0.bloomThreshold = new.bloomThreshold
                $0.bloomIntensity = new.bloomIntensity; $0.bloomSpread = 0.03
            },
            ("soft lights", softLights),
            with("corners and glow") { $0 = new; $0.ssaoEnabled = true },
            ("after", start)
        ]
        let packets = scenes.map { ($0.0, SceneEvaluator().evaluate(snapshot: $0.1, frame: 0, quality: .full, aspectRatio: 16.0 / 9)) }
        var times = [String: [Double]]()
        // By turns, so that other work on this Mac meets all alike.
        for _ in 0..<5 {
            for (name, packet) in packets {
                let renderer = MetalViewportRenderer(device: device)
                let view = MTKView(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), device: device)
                renderer.attach(to: view)
                view.autoResizeDrawable = false
                view.drawableSize = view.bounds.size
                renderer.shadingMode = .sceneLit
                renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
                renderer.currentPacket = packet
                for n in 0..<25 {
                    renderer.backingPropertiesChanged()
                    view.draw()
                    let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer())
                    commands.commit()
                    commands.waitUntilCompleted()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.004))
                    if n > 4 { times[name, default: []].append(renderer.lastGPUDurationMs) }
                }
            }
        }
        let middle = times.mapValues { $0.sorted()[$0.count / 2] }
        for (name, _) in packets {
            print(String(format: "START EFFECT %@: %.2f ms, %+.2f ms", name, middle[name] ?? 0, (middle[name] ?? 0) - (middle["before"] ?? 0)))
        }
    }

    func testWhatTheStartOfANewProjectCosts() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["MACPOLY_START_TIMES"] == "1" else { throw XCTSkip("Set MACPOLY_START_TIMES=1 to measure.") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let folder = environment["MACPOLY_START_PICTURES"].map { URL(fileURLWithPath: $0) }
        for large in [false, true] {
            var before = scene(large: large)
            before.realisticSurfaces = true
            let after = before.asNewScene()
            for stage in [false, true] {
                var packets = [(String, RenderPacket)]()
                for (name, scene) in [("before", before), ("after", after)] {
                    packets.append((name, SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 16.0 / 9)))
                }
                var times = ["before": [Double](), "after": [Double]()]
                // By turns, so that other work on this Mac meets both alike.
                for _ in 0..<3 {
                    for (name, packet) in packets {
                        let renderer = MetalViewportRenderer(device: device)
                        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), device: device)
                        renderer.attach(to: view)
                        view.autoResizeDrawable = false
                        view.drawableSize = view.bounds.size
                        // A new project opens in Material, the only view with a stage.
                        renderer.shadingMode = stage ? .materialPreview : .sceneLit
                        renderer.stage = stage ? ViewStage(look: .goldenHour, isDark: false) : nil
                        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
                        renderer.currentPacket = packet
                        if stage { XCTAssertTrue(ViewStage.suits(packet), "\(name) must open on the stage") }
                        for n in 0..<25 {
                            renderer.backingPropertiesChanged()
                            view.draw()
                            let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer())
                            commands.commit()
                            commands.waitUntilCompleted()
                            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.004))
                            if n > 4 { times[name]?.append(renderer.lastGPUDurationMs) }
                        }
                    }
                }
                let middle = times.mapValues { $0.sorted()[$0.count / 2] }
                print(String(format: "START %@ %@: before %.2f ms, after %.2f ms", large ? "large" : "small", stage ? "golden hour" : "scene light",
                             middle["before"] ?? 0, middle["after"] ?? 0))
            }
            if let folder {
                for (name, own) in [("before", before), ("after", after)] {
                    // As the window shows it. Without the light of the view, a new project's lamp alone is much too bright.
                    let scene = ViewLight.lit(own, by: .goldenHour, dark: false)
                    let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 16.0 / 9)
                    let picture = try OffscreenRenderer(device: device).renderFrame(packet: packet, settings: RenderSettings(width: 960, height: 540))
                    try picture.pngData.write(to: folder.appendingPathComponent("start-\(large ? "large" : "small")-\(name).png"))
                }
            }
        }
    }
}
