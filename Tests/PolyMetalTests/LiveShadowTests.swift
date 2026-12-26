import Metal
import MetalKit
import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyMetal

/// Shadows of the live view: sharp next to what the camera sees, however wide the scene is, and as light as what throws them.
final class LiveShadowTests: XCTestCase {
    private let evaluator = SceneEvaluator()

    /// Snow of the given width with a small post in the middle and, if asked, a sheet of some material 1 m above it.
    /// The low sun shines along x.
    private func packet(width: Double, sheet: MaterialResource? = nil, eye: SIMD3<Double> = [0, 1.6, 3], height: Double = 25, glow: Double = 0, painted: Float? = nil, sun sunWidth: Double = 0) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        let camera = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.cameraData != nil })
        scene = try DocumentReducer.apply(command: .deleteObjects(objectIDs: scene.objectOrder.filter { $0 != camera }, keepChildren: false),
                                          to: scene, selection: SelectionState()).get().snapshot
        scene.objects[camera]?.transform = CameraMath.cameraWorldTransform(eye: eye, target: .zero)
        scene.environment.ambientIntensity = 0
        let snow = MaterialResource(name: "Snow", baseColorFactor: [0.8, 0.8, 0.8, 1], roughnessFactor: 1, subsurfaceFactor: glow)
        let ground = MeshHandle.plane(width: width, depth: width), post = MeshHandle.cube(size: SIMD3(repeating: 0.1)), pane = MeshHandle.plane(width: 3, depth: 3)
        let sheetMesh = try painted.map { try pane.addingColorLayer(name: "Paint", colors: Array(repeating: SIMD4(1, 1, 1, $0), count: 4)) } ?? pane
        func object(_ name: String, _ mesh: MeshHandle, _ material: MaterialResource, _ place: Transform) -> DocumentCommand {
            .addObject(object: SceneObject(name: name, collectionID: scene.rootCollectionID, transform: place,
                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh)
        }
        let low = height * .pi / 180, sun = Quatd(axis: [0, 1, 0], angleRadians: -.pi / 2) * Quatd(axis: [1, 0, 0], angleRadians: -low)
        var commands: [DocumentCommand] = [.createMaterial(material: snow),
            object("Snow", ground, snow, Transform(translation: .zero)),
            object("Post", post, snow, Transform(translation: [0, 0.2, 0], scale: [1, 4, 1])),
            .addObject(object: SceneObject(name: "Sun", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 5, 0], rotation: sun),
                                           kind: .light(LightData(kind: .directional, intensity: 3, shaping: LightShaping(sunAngleDegrees: sunWidth)))), mesh: nil)]
        if let sheet { commands += [.createMaterial(material: sheet), object("Sheet", sheetMesh, sheet, Transform(translation: [0, 1, 0]))] }
        scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Snow"), to: scene, selection: SelectionState()).get().snapshot
        return evaluator.evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    private func device() throws -> any MTLDevice {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        return device
    }

    private func light(_ packet: RenderPacket, at points: [SIMD3<Double>], side: Int = 256) throws -> [SIMD3<Float>] {
        let picture = try OffscreenRenderer(device: device()).renderDiagnosticLinear(packet: packet, width: side, height: side, mode: .none)
        return points.map { point in
            let clip = packet.activeCamera.viewProjMatrix * SIMD4(point, 1)
            let x = Int((clip.x / clip.w * 0.5 + 0.5) * Double(side)), y = Int((0.5 - clip.y / clip.w * 0.5) * Double(side))
            let found = picture[y * side + x]
            return SIMD3(found.x, found.y, found.z)
        }
    }

    /// The place on the ground in the middle of the pixel that `light` reads for a point.
    private func ground(_ packet: RenderPacket, at point: SIMD3<Double>, side: Int) -> SIMD3<Double> {
        let view = packet.activeCamera.viewProjMatrix, clip = view * SIMD4(point, 1), size = Double(side)
        let x = ((clip.x / clip.w * 0.5 + 0.5) * size).rounded(.down) + 0.5, y = ((0.5 - clip.y / clip.w * 0.5) * size).rounded(.down) + 0.5
        func place(_ depth: Double) -> SIMD3<Double> {
            let p = view.inverse * SIMD4(x / size * 2 - 1, 1 - y / size * 2, depth, 1)
            return SIMD3(p.x, p.y, p.z) / p.w
        }
        let near = place(0.1), far = place(0.9)
        return near + (far - near) * (near.y / (near.y - far.y))
    }

    /// The sunlit side away from the light, so the shadow starts at the foot of the post and runs that way.
    private func away(_ packet: RenderPacket) throws -> Double {
        let sun = try XCTUnwrap(packet.lights.first { $0.castsShadows })
        XCTAssertLessThan(sun.worldDirection.y, -0.1)
        return sun.worldDirection.x > 0 ? 1 : -1
    }

    func testASmallThingKeepsItsShadowInAWideLandscape() throws {
        for width in [4.0, 60, 400] {
            let packet = try packet(width: width), side = try away(packet)
            let seen = try light(packet, at: [[0.12 * side, 0, 0], [0.4 * side, 0, 0], [-0.4 * side, 0, 0], [0.4 * side, 0, 0.3], [0.4 * side, 0, -0.3]])
            XCTAssertGreaterThan(seen[2].y, 0.05, "The snow is lit")
            XCTAssertLessThan(seen[0].y, seen[2].y * 0.1, "Shadow right behind the post, snow \(width) m wide")
            XCTAssertLessThan(seen[1].y, seen[2].y * 0.1, "Shadow farther away, snow \(width) m wide")
            // Flat snow must not shade itself.
            for open in seen[3...] { XCTAssertEqual(open.y, seen[2].y, accuracy: seen[2].y * 0.05, "Open snow, \(width) m wide") }
        }
    }

    func testLightPassesThroughClearThingsAsInRealistic() throws {
        let open = [SIMD3(-0.4, 0, 0), SIMD3(0.4, 0, 0.3)]
        let bare = try light(packet(width: 20, height: 70), at: open)
        func sheet(_ name: String, _ color: SIMD4<Double>, blend: Bool = false, clear: Double = 0) -> MaterialResource {
            MaterialResource(name: name, baseColorFactor: color, metallicFactor: 0, roughnessFactor: 0, doubleSided: true, alphaMode: blend ? .blend : .opaque, transmissionFactor: clear)
        }
        for (material, expected) in [(sheet("Water", [0, 0, 0, 0.01], blend: true), SIMD3<Float>(repeating: 0.99)),
                                     (sheet("Gauze", [1, 1, 1, 0.5], blend: true), SIMD3(repeating: 0.5)),
                                     (sheet("Paint", [1, 1, 1, 1], blend: true), .zero),
                                     (sheet("Wall", [1, 1, 1, 1]), .zero),
                                     (sheet("Clear glass", [1, 1, 1, 1], clear: 1), .one),
                                     (sheet("Red glass", [0.8, 0.2, 0.2, 1], clear: 1), SIMD3(1, sqrt(0.31), sqrt(0.31)))] {
            // Seen from below the sheet, so nothing is in the way of the camera.
            let seen = try light(packet(width: 20, sheet: material, eye: [0, 0.8, 3], height: 70), at: open)
            let plain = try light(packet(width: 20, eye: [0, 0.8, 3], height: 70), at: open)
            for (one, other) in zip(seen, plain) {
                XCTAssertLessThan(simd_reduce_max(abs(one / other - expected)), 0.03, "\(material.name): \(one / other)")
            }
        }
        XCTAssertGreaterThan(bare[0].y, 0.05)
    }

    /// Dust and smoke made of thin sheets often have their transparency painted on, with a solid material below. Each sheet once
    /// threw the shadow of a wall, seen as dark stripes on the ground.
    func testPaintedTransparencyLetsLightPass() throws {
        let open = [SIMD3(-0.4, 0, 0), SIMD3(0.4, 0, 0.3)]
        let dust = MaterialResource(name: "Dust", baseColorFactor: [1, 1, 1, 1], roughnessFactor: 1, doubleSided: true, alphaMode: .blend)
        let plain = try light(packet(width: 20, eye: [0, 0.8, 3], height: 70), at: open)
        for alpha in [Float(0.05), 0.4, 1] {
            let seen = try light(packet(width: 20, sheet: dust, eye: [0, 0.8, 3], height: 70, painted: alpha), at: open)
            for (one, other) in zip(seen, plain) { XCTAssertEqual(one.y / other.y, 1 - alpha, accuracy: 0.03, "painted \(alpha)") }
        }
    }

    /// The edge of a shadow gets softer the farther it falls and the wider the sun is, by as much as the sun's disc is covered.
    func testAWideSunSoftensTheEdgeWithDistance() throws {
        // The part of a disc on one side of a line, from -1 to 1.
        func part(_ at: Double) -> Double {
            let t = min(max(at, -1), 1)
            return 0.5 + (t * (1 - t * t).squareRoot() + asin(t)) / .pi
        }
        let across = [0, 0.03, 0.05, 0.07, 0.1]
        for (width, angle) in [(4.0, 10.0), (4, 3), (60, 10)] {
            let packet = try packet(width: width, eye: [0, 1.2, 1.6], sun: angle), side = try away(packet)
            let open = Double(try light(packet, at: [[-0.4 * side, 0, 0]], side: 512)[0].y)
            for x in [0.3, 0.6] {
                let spread = x / cos(25 * .pi / 180) * tan(angle * .pi / 360)
                for way in [-1.0, 1.0] {
                    for z in across {
                        let points = (-4...4).map { [side * (x + Double($0) * 0.01), 0, way * z] as SIMD3<Double> }
                        let mean = try light(packet, at: points, side: 512).reduce(0) { $0 + Double($1.y) } / 9 / open
                        // A pixel looks up to 2 mm past the place that was asked for, and this edge is only 17 mm wide.
                        let wanted = points.map { point -> Double in
                            let seen = abs(ground(packet, at: point, side: 512).z)
                            return 1 - part((0.05 - seen) / spread) + part((-0.05 - seen) / spread)
                        }.reduce(0, +) / 9
                        XCTAssertEqual(mean, wanted, accuracy: 0.13, "sun \(angle), snow \(width) m, \(x) m behind the post, \(way * z) m aside")
                    }
                }
            }
        }
    }

    /// Snow and skin glow a little under the surface. A shadow on their sunny side must take that light too.
    func testAShadowTakesTheGlowUnderTheSurface() throws {
        let glowing = try packet(width: 20, glow: 1)
        let seen = try light(glowing, at: [[0.4, 0, 0], [-0.4, 0, 0]])
        XCTAssertGreaterThan(seen[1].y, 0.05)
        XCTAssertLessThan(seen[0].y, seen[1].y * 0.02)
    }

    func testSharperPicturesStayWhileTheyServe() throws {
        let first = try packet(width: 60), space = ShadowSpace(direction: [1, -0.4, 0], bounds: first.sceneBounds)
        func needs(_ eye: SIMD3<Double>) -> [ShadowWindows.Need] {
            ShadowWindows.needs(evaluator.reproject(first, cameraOverride: .lookAt(eye: eye, target: .zero)), space: space, forRender: true)
        }
        let old = ShadowWindows.fit(needs([0, 1.6, 3]), kept: [])
        XCTAssertFalse(old.isEmpty)
        XCTAssertLessThan(Float(space.width) / Float(ShaderConstants.shadowMapSize) / old[0].z, 0.006, "Pixels of a few millimeters near the post")
        XCTAssertEqual(ShadowWindows.fit(needs([0.1, 1.6, 3]), kept: old), old, "A small move keeps the pictures")
        XCTAssertNotEqual(ShadowWindows.fit(needs([20, 1.6, 3]), kept: old), old, "A far move does not")
        for window in old {
            let pixels = SIMD2<Double>(Double(window.x), Double(window.y)) * Double(window.z) * Double(ShaderConstants.shadowMapSize)
            XCTAssertLessThan(simd_reduce_max(abs(pixels - pixels.rounded(.toNearestOrAwayFromZero))), 0.02, "On whole pixels")
        }
        XCTAssertTrue(ShadowWindows.needs(try packet(width: 1.5, eye: [0, 4, 8]), space: ShadowSpace(direction: [1, -0.4, 0], bounds: BoundingBox3d(min: [-5, -5, -5], max: [5, 5, 5])), forRender: true).count <= ShadowWindows.most)
    }

    @MainActor
    func testATurningViewDrawsNoShadowsAgain() throws {
        let device = try device(), renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 160, height: 120), device: device)
        renderer.attach(to: view)
        renderer.shadingMode = .sceneLit
        let first = try packet(width: 60)
        for step in 0..<10 {
            renderer.currentPacket = evaluator.reproject(first, cameraOverride: .lookAt(eye: [0.02 * Double(step), 1.6, 3], target: .zero))
            view.draw()
        }
        XCTAssertGreaterThan(renderer.diagnostics().renderedFrameCount, 1)
        XCTAssertEqual(renderer.shadowPassCount, 1)
        renderer.currentPacket = evaluator.reproject(first, cameraOverride: .lookAt(eye: [20, 1.6, 3], target: [20, 0, 0]))
        // A move draws them at most a few times a second. Then the view asks for one more frame by itself.
        view.draw()
        XCTAssertEqual(renderer.shadowPassCount, 1)
        for _ in 0..<100 where renderer.shadowPassCount == 1 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
            if renderer.needsRedrawFlag { view.draw() }
        }
        XCTAssertEqual(renderer.shadowPassCount, 2, "Somewhere else the sharper pictures must follow")
    }
}
