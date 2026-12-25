import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Clean tones and ink lines. MACPOLY_ANIME_PICTURES keeps pictures of a small scene in that folder, and MACPOLY_ANIME_TRACE=1 also traces it.
final class AnimeLookTests: XCTestCase {
    private func scene(_ parts: [(MeshHandle, Transform, MaterialResource)], sun: SIMD3<Double>) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Anime")
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        for (mesh, transform, material) in parts {
            doc.meshes[mesh.meshID] = mesh
            doc.materials[material.id] = material
            add(SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: transform,
                            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
        }
        add(SceneObject(name: "Sun", collectionID: doc.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: sun, target: .zero),
                        kind: .light(LightData(kind: .directional, color: [1, 0.9, 0.75], intensity: 3))))
        return doc
    }

    private func packet(_ doc: DocumentSnapshot, from eye: SIMD3<Double>, to target: SIMD3<Double>, lens: Double, aspect: Double) -> RenderPacket {
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x)
        let view = simd_double4x4(columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
                                            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
        let camera = CameraOverride(position: eye, viewMatrix: view, projection: .perspective(focalLengthMM: lens), near: 0.05, far: 100, aspectRatio: aspect)
        return SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: aspect)
    }

    private func drawn(_ name: String, _ color: SIMD3<Double>, _ preset: AnimeLook.Preset, _ edit: (inout AnimeLook) -> Void = { _ in }) -> MaterialResource {
        var material = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1), roughnessFactor: 0.8), look = AnimeLook(preset)
        edit(&look)
        material.anime = look
        return material
    }

    /// A ball in front of a wall: a light side, a dark side with the chosen color, and a line around it, alike in both views.
    func testBothViewsShowTheSameTonesAndLines() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let ball = drawn("Ball", [0.5, 0.5, 0.5], .cloth) { ($0.tones, $0.rim, $0.gradient, $0.paper, $0.shadow, $0.ink) = (2, 0, 0, 0, [0.2, 0.2, 0.9], [1, 0, 0]) }
        let wall = MaterialResource(name: "Wall", baseColorFactor: [0, 0, 0, 1], roughnessFactor: 1, emissiveFactor: [0.4, 0.4, 0.4])
        let shot = packet(scene([(.uvSphere(radius: 1, segments: 96, rings: 48), .identity, ball),
                                 (.cube(size: [12, 12, 0.1]), Transform(translation: [0, 0, -3]), wall)], sun: [6, 1, 2]),
                          from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
        let size = 240
        let live = try OffscreenRenderer(device: device).renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
        let final = try MetalPathTracer(device: device).renderFrame(packet: shot, width: size, height: size,
            settings: .init(samplesPerPixel: 16, maxBounces: 3, enableDenoiser: false)).rgba8SRGBBytes
        func pixel(_ bytes: [UInt8], _ x: Int, _ y: Int) -> SIMD3<Int> { SIMD3((0..<3).map { Int(bytes[(y * size + x) * 4 + $0]) }) }
        for (name, bytes) in [("live", live), ("final", final)] {
            let light = pixel(bytes, 150, 120), dark = pixel(bytes, 80, 120)
            print("ANIME \(name): light \(light) dark \(dark)")
            XCTAssertGreaterThan(light.x, dark.x + 60, "\(name) has a light and a dark side")
            XCTAssertGreaterThan(dark.z, dark.x + 60, "\(name) has the chosen shadow color")
            let red = (0..<size).filter { let p = pixel(bytes, $0, 120); return p.x > p.y + 50 && p.x > p.z + 50 }
            XCTAssertGreaterThanOrEqual(red.count, 2, "\(name) has a line on both sides")
            XCTAssertLessThanOrEqual(red.count, 12, "\(name) has no lines across the ball")
        }
        for x in [80, 100, 140, 150] { for c in 0..<3 { XCTAssertEqual(pixel(live, x, 120)[c], pixel(final, x, 120)[c], accuracy: 6, "x \(x)") } }
    }

    /// The fourth value of a painted color moves the shadow, not the color. Contact shading and tiles leave the drawing as it is.
    func testPaintedShadeContactShadingAndTiles() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 192
        let look = drawn("Card", [0.5, 0.5, 0.5], .cloth) { ($0.tones, $0.rim, $0.gradient, $0.paper, $0.shadow, $0.ink) = (2, 0, 0, 0, [0.1, 0.1, 1], [1, 0, 0]) }
        let plain = MeshHandle.cube(size: [2, 2, 0.2])
        let corners = plain.cornerCount
        func shot(_ shade: Float, shading: Bool = false) throws -> RenderPacket {
            let mesh = try plain.addingColorLayer(name: "Color", colors: Array(repeating: SIMD4(1, 1, 1, shade), count: corners))
            var doc = scene([(mesh, .identity, look), (.cube(size: [0.6, 0.6, 0.6]), Transform(translation: [0.5, 0.5, 0.3]), look)], sun: [1, 1, 6])
            doc.environment.postProcess.ssaoEnabled = shading
            doc.environment.postProcess.ssaoIntensity = 2
            return packet(doc, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
        }
        func bytes(_ packet: RenderPacket) throws -> [UInt8] {
            try live.renderFrame(packet: packet, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
        }
        let config = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false), at = (120 * size + 70) * 4
        for (shade, dark) in [(Float(1), false), (0.4, true)] {
            let shot = try shot(shade)
            for picture in [try bytes(shot), try tracer.renderFrame(packet: shot, width: size, height: size, settings: config).rgba8SRGBBytes] {
                XCTAssertEqual(Int(picture[at + 2]) > Int(picture[at]) + 60, dark, "Shade \(shade)")
            }
        }
        let without = try bytes(shot(1)), with = try bytes(shot(1, shading: true))
        let changed = zip(without, with).filter { abs(Int($0) - Int($1)) > 6 }.count
        print("ANIME contact shading changes \(changed) values, by at most \(zip(without, with).map { abs(Int($0) - Int($1)) }.max() ?? 0)")
        XCTAssertLessThan(changed, 60, "Contact shading leaves drawn surfaces alone")

        let whole = try shot(1), picture = try tracer.renderFrame(packet: whole, width: size, height: size, settings: config).rgba8SRGBBytes
        var worst = 0
        _ = try tracer.renderTiles(packet: whole, settings: config, plan: PathTraceTilePlan(width: size, height: size, tileSize: 64)) { tile in
            for y in 0..<tile.height { for x in 0..<tile.width { for c in 0..<3 {
                worst = max(worst, abs(Int(tile.rgba8[(y * tile.width + x) * 4 + c]) - Int(picture[((tile.y + y) * size + tile.x + x) * 4 + c])))
            } } }
        }
        print("ANIME tiles differ by \(worst)")
        XCTAssertLessThanOrEqual(worst, 40, "Lines run on across tiles")
    }

    /// A tiny face with a nose: calm shading leaves no shadow beside the nose.
    func testPictures() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["MACPOLY_ANIME_PICTURES"].map(URL.init(fileURLWithPath:)) else { throw XCTSkip("Only draws pictures") }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let ball = MeshHandle.uvSphere(radius: 0.5, segments: 128, rings: 64), box = MeshHandle.cube(size: [1, 1, 1])
        func at(_ x: Double, _ y: Double, _ z: Double, _ s: SIMD3<Double> = .one) -> Transform { Transform(translation: [x, y, z], scale: s) }
        let skin = drawn("Face", [0.82, 0.50, 0.36], .face), hair = drawn("Hair", [0.80, 0.48, 0.13], .hair)
        let cloth = drawn("Cloth", [0.10, 0.26, 0.55], .cloth), white = drawn("White", [0.85, 0.80, 0.72], .cloth)
        let brass = drawn("Brass", [0.72, 0.42, 0.12], .metal), leather = drawn("Leather", [0.24, 0.10, 0.05], .leather)
        let ground = drawn("Ground", [0.42, 0.34, 0.20], .scenery)
        let doc = scene([(ball, at(0, 1.55, 0, [0.9, 1, 0.9]), skin), (ball, at(0, 1.5, 0.45, [0.1, 0.16, 0.14]), skin),
                         (ball, at(0, 1.72, -0.10, [1.12, 1.0, 1.05]), hair), (ball, at(0.62, 1.2, -0.05, [0.3, 0.9, 0.3]), hair),
                         (ball, at(0, 0.45, 0, [0.85, 1.3, 0.7]), cloth), (ball, at(0, 0.35, 0.18, [0.6, 1.0, 0.5]), white),
                         (box, at(0, 0.45, 0, [0.9, 0.1, 0.75]), leather), (box, at(1.35, 0.55, 0.1, [0.8, 0.5, 0.5]), brass),
                         (box, at(1.35, 0.55, 0.1, [0.3, 0.56, 0.56]), leather), (ball, at(-1.25, 0.32, 0.3, [0.64, 0.64, 0.64]), brass),
                         (ball, at(-1.7, 0.4, -0.5, [0.8, 0.8, 0.8]), leather), (box, at(0, -0.25, 0, [9, 0.1, 9]), ground)], sun: [-3, 4, 2.5])
        let shot = packet(doc, from: [0.3, 1.3, 6.5], to: [0, 0.85, 0], lens: 62, aspect: 1.6)
        try OffscreenRenderer(device: device).renderFrame(packet: shot, settings: RenderSettings(width: 1440, height: 900, samplesPerPixel: 4))
            .pngData.write(to: folder.appendingPathComponent("shapes-live.png"))
        guard environment["MACPOLY_ANIME_TRACE"] == "1" else { return }
        try MetalPathTracer(device: device).renderFrame(packet: shot, width: 480, height: 300, settings: .init(samplesPerPixel: 64, maxBounces: 4, enableDenoiser: true))
            .pngData.write(to: folder.appendingPathComponent("shapes-final.png"))
    }
}
