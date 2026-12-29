import CryptoKit
import MetalKit
import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyMetal

/// The live view has to reflect as much of the sky as the ray traced picture, whatever the roughness and the angle.
/// Set MACPOLY_ROUGH_PICTURES to a folder to keep the pictures.
final class RoughReflectionTests: XCTestCase {
    private static let width = 960, height = 480, tile = 128
    private static let roughness = [0.2, 0.4, 0.6, 0.8, 1.0]

    private typealias Look = @Sendable (MaterialResource, Double) -> MaterialResource

    private final class Canvas: MTKView {
        var shown: (any CAMetalDrawable)?
        override var currentDrawable: (any CAMetalDrawable)? {
            let next = super.currentDrawable
            if let next { shown = next }
            return next
        }
    }

    private func sky(_ light: (SIMD3<Float>) -> SIMD3<Float>) -> PolyCore.ImageResource {
        let w = 256, h = 128
        var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(h) +X \(w)\n".utf8)
        for y in 0..<h {
            let a = (Float(y) + 0.5) / Float(h) * .pi
            for x in 0..<w {
                let b = ((Float(x) + 0.5) / Float(w) - 0.5) * 2 * .pi
                let c = light(SIMD3(sin(a) * cos(b), cos(a), sin(a) * sin(b))), top = max(c.x, c.y, c.z)
                let e = top.exponent + 1, k = 256 * scalbn(Float(1), -Int(e))
                data.append(contentsOf: [UInt8(c.x * k), UInt8(c.y * k), UInt8(c.z * k), UInt8(Int(e) + 128)])
            }
        }
        return PolyCore.ImageResource(name: "Sky", format: .hdr, width: w, height: h, encodedBytes: data)
    }

    /// One ball that fills most of a small square picture. Nothing else is there to be reflected.
    private func ball(_ look: @escaping Look, _ roughness: Double, under sky: PolyCore.ImageResource, lamp: LightData? = nil, from sun: SIMD3<Double> = [0, 0, 1],
                      ambient: Double = 1, calibrated: Bool = true, surfaces: Bool = false) -> RenderPacket {
        packet([look], under: sky, columns: [roughness], camera: .lookAt(eye: SIMD3(0, 0, 9), target: .zero, projection: .perspective(focalLengthMM: 294), aspectRatio: 1),
               lamp: lamp, from: sun, ambient: ambient, calibrated: calibrated, surfaces: surfaces)
    }

    /// Three rows of balls, the first at the top, from smooth on the left to rough on the right. Without a lamp, only the sky lights them.
    private func packet(_ rows: [Look], under sky: PolyCore.ImageResource, columns: [Double] = roughness,
                        camera: CameraOverride = .lookAt(eye: SIMD3(0, 0, 9), target: .zero, aspectRatio: 2),
                        lamp: LightData? = nil, from sun: SIMD3<Double> = [0, 0, 1], ambient: Double = 1, calibrated: Bool = true, surfaces: Bool = false) -> RenderPacket {
        var doc = DocumentSnapshot.makeEmpty(name: "Rough")
        doc.images[sky.id] = sky
        doc.environment.hdriImageID = sky.id
        doc.environment.hdriVisibleInBackground = true
        doc.environment.ambientIntensity = ambient
        doc.calibratedLighting = calibrated
        doc.realisticSurfaces = surfaces
        doc.environment.postProcess = PostProcessSettings()
        for (row, look) in rows.enumerated() { for (column, roughness) in columns.enumerated() {
            let material = look(MaterialResource(name: "\(row) \(column)"), roughness)
            doc.materials[material.id] = material
            let mesh = MeshID()
            doc.meshes[mesh] = .uvSphere(id: mesh, radius: 0.45, segments: 96, rings: 48)
            let object = SceneObject(name: material.name, collectionID: doc.rootCollectionID,
                                     transform: Transform(translation: columns.count == 1 ? .zero : [Double(column - 2) * 1.6, Double(1 - row) * 1.4, 0], rotation: .identity, scale: .one),
                                     kind: .mesh(.init(meshID: mesh, materialSlots: [material.id])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        } }
        if let lamp {
            let turn = simd_quatd(from: [0, 0, -1], to: -simd_normalize(sun)).vector
            let object = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID,
                                     transform: Transform(translation: sun * 4, rotation: Quatd(x: turn.x, y: turn.y, z: turn.z, w: turn.w), scale: .one), kind: .light(lamp))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        return SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride: camera)
    }

    /// RGBA, rows from the top.
    @MainActor
    private func live(_ packet: RenderPacket, _ device: any MTLDevice, _ w: Int = width, _ h: Int = height) throws -> [UInt8] {
        let renderer = MetalViewportRenderer(device: device)
        let view = Canvas(frame: CGRect(x: 0, y: 0, width: w / 2, height: h / 2), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: w, height: h)
        renderer.shadingMode = .sceneLit
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        renderer.currentPacket = packet
        view.draw()
        let target = try XCTUnwrap(view.shown?.texture)
        let buffer = try XCTUnwrap(device.makeBuffer(length: w * h * 4, options: .storageModeShared))
        let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: w * 4, destinationBytesPerImage: buffer.length)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length))
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }
        return bytes
    }

    private func save(_ bytes: [UInt8], _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["MACPOLY_ROUGH_PICTURES"] else { return }
        try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: Self.width, height: Self.height, transparentBackground: false)
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    private func trace(_ tracer: MetalPathTracer, _ packet: RenderPacket, samples: Int = 512, bounces: Int = 4) throws -> [UInt8] {
        try tracer.renderFrame(packet: packet, width: Self.tile, height: Self.tile,
                               settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: bounces, enableDenoiser: false)).rgba8SRGBBytes
    }

    /// Mean of a square of 6 pixels, `x` and `y` ball radii right of and above the middle.
    private func level(_ bytes: [UInt8], _ x: Double, _ y: Double = 0) -> Double {
        let radius = 0.45 / 9 * 294 / 36 * Double(Self.tile)
        let left = Int(Double(Self.tile) / 2 + x * radius) - 3, top = Int(Double(Self.tile) / 2 - y * radius) - 3
        var sum = 0
        for v in top..<(top + 6) { for u in left..<(left + 6) { for c in 0..<3 { sum += Int(bytes[(v * Self.tile + u) * 4 + c]) } } }
        return Double(sum) / 108
    }

    private static let plain: [(name: String, look: Look)] = [
        ("black", { var m = $0; m.baseColorFactor = [0, 0, 0, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; return m }),
        ("gray", { var m = $0; m.baseColorFactor = [0.18, 0.18, 0.18, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; return m }),
        ("metal", { var m = $0; m.baseColorFactor = [0.6, 0.6, 0.6, 1]; m.metallicFactor = 1; m.roughnessFactor = $1; return m })
    ]
    /// On black, so that nothing hides the layer. The columns change the roughness of the layer.
    private static let layered: [(name: String, look: Look)] = [
        ("coat", { var m = $0; m.baseColorFactor = [0, 0, 0, 1]; m.metallicFactor = 0; m.roughnessFactor = 1; m.clearcoatFactor = 1; m.clearcoatRoughness = $1; return m }),
        ("sheen", { var m = $0; m.baseColorFactor = [0, 0, 0, 1]; m.metallicFactor = 0; m.roughnessFactor = 1; m.sheenColor = [0.4, 0.4, 0.4]; m.sheenRoughness = $1; return m }),
        ("satin", { var m = $0; m.baseColorFactor = [0.05, 0.01, 0.01, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; m.sheenColor = [0.1, 0.1, 0.1]; m.sheenRoughness = 0.4; return m })
    ]

    private static func cloth(_ base: Double, _ sheen: Double) -> Look {
        { var m = $0; m.baseColorFactor = [base, base, base, 1]; m.metallicFactor = 0; m.roughnessFactor = 1; m.sheenColor = [sheen, sheen, sheen]; m.sheenRoughness = $1; return m }
    }

    /// A visible sky is reflected at full strength by polished metal under
    /// simple lighting. Rough surfaces approach the scene's ambient strength.
    @MainActor
    func testDimAmbientDoesNotDimPolishedSkyReflections() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), even = sky { _ in SIMD3(repeating: 0.5) }
        let metal = try XCTUnwrap(Self.plain.first { $0.name == "metal" }).look
        for (ambient, rough, calibrated) in [(0.55, 0.2, false), (0.55, 0.5, false), (0.55, 0.8, false),
                                            (0, 0.2, false), (0.55, 0.2, true), (1.4, 0.2, false)] {
            let shot = ball(metal, rough, under: even, ambient: ambient, calibrated: calibrated, surfaces: true)
            let canvas = try live(shot, device, Self.tile, Self.tile)
            let traced = try trace(tracer, shot)
            for out in [0.0, 0.7] {
                let a = level(canvas, out), b = level(traced, out)
                print("METAL ambient=\(ambient) rough=\(rough) calibrated=\(calibrated) radius=\(out) live=\(a) traced=\(b)")
                XCTAssertEqual(a, b, accuracy: 7, "ambient \(ambient), roughness \(rough), calibrated \(calibrated)")
            }
        }
    }


    @MainActor
    func testLiveReflectsAsMuchOfAnEvenSkyAsTheTracer() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), even = sky { _ in SIMD3(repeating: 0.5) }
        for (look, allowed) in Self.plain.map({ ($0, 7.0) }) + Self.layered.map({ ($0, 10.0) }) {
            for roughness in Self.roughness {
                let shot = ball(look.look, roughness, under: even), canvas = try live(shot, device, Self.tile, Self.tile), traced = try trace(tracer, shot)
                // Simple light with realistic surfaces, as in new scenes.
                let simple = try trace(tracer, ball(look.look, roughness, under: even, calibrated: false, surfaces: true))
                for out in [0.0, 0.7, 0.88] {
                    let a = level(canvas, out), b = level(traced, out), c = level(simple, out)
                    print("ROUGH \(look.name) \(roughness) at \(out): live \(Int(a.rounded())), traced \(Int(b.rounded())), with simple light \(Int(c.rounded()))")
                    XCTAssertEqual(a, b, accuracy: allowed, "\(look.name), roughness \(roughness), \(out) from the middle")
                    XCTAssertEqual(c, b, accuracy: 3, "\(look.name), roughness \(roughness), \(out) from the middle, simple light")
                }
            }
        }
    }

    /// Rough surfaces favor light from straight above them over the mirror direction. A sky that is bright behind the camera shows it best:
    /// the rim of a mirror looks away from the camera, but the rim of a rough ball still faces it a little.
    @MainActor
    func testRoughSurfacesLookAtTheSamePartOfTheSkyAsTheTracer() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), behind = sky { SIMD3(repeating: 0.05 + 0.6 * (0.5 + 0.5 * $0.z)) }
        for look in [Self.plain[2], Self.layered[0]] {
            for roughness in Self.roughness {
                let shot = ball(look.look, roughness, under: behind), canvas = try live(shot, device, Self.tile, Self.tile), traced = try trace(tracer, shot)
                for out in [0.0, 0.5, 0.7, 0.88] {
                    let a = level(canvas, out), b = level(traced, out)
                    print("ROUGH lean \(look.name) \(roughness) at \(out): live \(Int(a.rounded())), traced \(Int(b.rounded()))")
                    XCTAssertEqual(a, b, accuracy: 9, "\(look.name), roughness \(roughness), \(out) from the middle")
                }
            }
        }
    }

    /// A lamp behind a ball lights its rim. What hardly bends light hardly mirrors there either, such as thin glass or the scalp under hair.
    @MainActor
    func testLampsLeaveNoWhiteRimOnWhatHardlyBendsLight() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), dark = sky { _ in SIMD3(repeating: 1e-6) }
        for ior in [1.05, 1.2, 1.5] {
            let look: Look = { var m = $0; m.baseColorFactor = [0, 0, 0, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; m.ior = ior; return m }
            let shot = ball(look, 0.3, under: dark, lamp: LightData(kind: .directional, intensity: 1), from: [1, 0, -1], calibrated: false, surfaces: true)
            let a = level(try live(shot, device, Self.tile, Self.tile), 0.92), b = level(try trace(tracer, shot), 0.92)
            print("ROUGH rim with refraction \(ior): live \(Int(a.rounded())), traced \(Int(b.rounded()))")
            // The live view shades facets from each other a little more, so its rim may be darker, but never much brighter.
            XCTAssertLessThan(a, b + 10, "refraction \(ior)")
            XCTAssertGreaterThan(a, b * 0.5, "refraction \(ior)")
        }
    }

    /// Clear glass under an even sky all but vanishes, even when hardly any bounces are chosen.
    @MainActor
    func testGlassStaysClearWithFewBounces() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), even = sky { _ in SIMD3(repeating: 0.5) }
        let glass: Look = { var m = $0; m.baseColorFactor = [1, 1, 1, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; m.transmissionFactor = 1; m.ior = 1.5; return m }
        for calibrated in [true, false] { for bounces in [1, 2, 16] {
            let picture = try trace(tracer, ball(glass, 0, under: even, calibrated: calibrated, surfaces: true), bounces: bounces)
            let sky = (0..<3).map { Double(picture[$0]) }.reduce(0, +) / 3
            for x in [0, 0.5, 0.8] { XCTAssertEqual(level(picture, x), sky, accuracy: 6, "\(bounces) bounces, \(x) from the middle") }
        } }
    }

    /// Colored stripes behind a pane, a thick block, a ball and a frosted pane. The live view has to show the stripes where the ray tracer does.
    @MainActor
    func testGlassShowsWhatIsBehindItInTheLiveView() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        var doc = DocumentSnapshot.makeEmpty(name: "Glass")
        let light = sky { _ in SIMD3(repeating: 0.8) }
        doc.images[light.id] = light
        doc.environment.hdriImageID = light.id
        doc.environment.hdriVisibleInBackground = true
        doc.environment.ambientIntensity = 1
        doc.environment.postProcess = PostProcessSettings()
        func add(_ name: String, _ mesh: (MeshID) -> MeshHandle, _ place: SIMD3<Double>, _ size: SIMD3<Double>, _ change: (inout MaterialResource) -> Void) {
            var material = MaterialResource(name: name)
            material.metallicFactor = 0
            material.roughnessFactor = 0.9
            change(&material)
            doc.materials[material.id] = material
            let id = MeshID()
            doc.meshes[id] = mesh(id)
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place, rotation: .identity, scale: size),
                                     kind: .mesh(.init(meshID: id, materialSlots: [material.id])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        for i in 0..<12 {
            add("Stripe \(i)", { .cube(id: $0, size: .one) }, [Double(i) * 0.4 - 2.2, 0, -1.5], [0.4, 3, 0.1]) {
                $0.baseColorFactor = i % 2 == 0 ? [0.8, 0.1, 0.05, 1] : [0.05, 0.15, 0.7, 1]
            }
        }
        func clear(_ roughness: Double) -> (inout MaterialResource) -> Void {
            { $0.baseColorFactor = [1, 1, 1, 1]; $0.roughnessFactor = roughness; $0.transmissionFactor = 1; $0.ior = 1.5 }
        }
        add("Pane", { .cube(id: $0, size: .one) }, [-0.6, 0.6, 0], [0.9, 0.9, 0.05], clear(0))
        add("Block", { .cube(id: $0, size: .one) }, [0.6, 0.6, 0], [0.9, 0.9, 0.9], clear(0))
        add("Ball", { .uvSphere(id: $0, radius: 0.45, segments: 96, rings: 48) }, [-0.6, -0.6, 0], .one, clear(0))
        add("Frosted", { .cube(id: $0, size: .one) }, [0.6, -0.6, 0], [0.9, 0.9, 0.05], clear(0.45))
        let shot = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
            .lookAt(eye: [0.3, 0.2, 9], target: .zero, projection: .perspective(focalLengthMM: 60), aspectRatio: 2))
        let tracer = try MetalPathTracer(device: device), w = 480, h = 240
        let real = try tracer.renderFrame(packet: shot, width: w, height: h,
                                          settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 8, enableDenoiser: false)).rgba8SRGBBytes
        let seen = try live(shot, device, w, h)
        if let folder = ProcessInfo.processInfo.environment["MACPOLY_ROUGH_PICTURES"] {
            for (name, bytes) in [("see-through-live", seen), ("see-through-traced", real)] {
                try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: w, height: h, transparentBackground: false)
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
            }
        }
        // Red minus blue follows the stripes, whatever the brightness.
        func stripes(_ bytes: [UInt8], _ x: Double, _ y: Double) -> [Double] {
            let project = shot.activeCamera.cameraRelativeViewProjMatrix, origin = shot.cameraPositionWorld
            return stride(from: -0.3, through: 0.3, by: 0.02).map { step in
                let p = project * SIMD4<Float>(SIMD3<Float>(SIMD3<Double>(x + step, y, 0) - origin), 1)
                let i = (Int((0.5 - p.y / p.w * 0.5) * Float(h)) * w + Int((p.x / p.w * 0.5 + 0.5) * Float(w))) * 4
                return Double(bytes[i]) - Double(bytes[i + 2])
            }
        }
        for (name, x, y, most) in [("pane", -0.6, 0.6, 35.0), ("block", 0.6, 0.6, 50), ("ball", -0.6, -0.6, 60), ("frosted", 0.6, -0.6, 45)] {
            let a = stripes(seen, x, y), b = stripes(real, x, y)
            let off = zip(a, b).map { abs($0 - $1) }.reduce(0, +) / Double(a.count)
            print("ROUGH through the \(name): off by \(Int(off)), live \(a.map { Int($0) }), traced \(b.map { Int($0) })")
            XCTAssertLessThan(off, most, name)
        }
    }

    /// Skin glows softly past the edge of the light. No dark line may stay between the lit side and the glow.
    @MainActor
    func testSkinHasNoDarkLineAtTheEdgeOfTheLight() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), dark = sky { _ in SIMD3(repeating: 1e-6) }
        let skin: Look = { var m = $0; m.baseColorFactor = [0.6, 0.4, 0.3, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; m.subsurfaceFactor = 0.6; m.subsurfaceColor = [0.8, 0.3, 0.2]; return m }
        let shot = ball(skin, 0.6, under: dark, lamp: LightData(kind: .directional, intensity: 2), from: [1, 0, 0], calibrated: false, surfaces: true)
        let picture = try trace(tracer, shot, samples: 1024)
        let row = stride(from: -0.3, through: 0.3, by: 0.06).map { level(picture, $0) }
        print("ROUGH skin across the edge of the light:", row.map { Int($0.rounded()) })
        for (dim, bright) in zip(row, row.dropFirst()) { XCTAssertGreaterThan(bright, dim - 3) }
    }

    /// A tiny change in a sampled microfacet can send a reflected ray past a wheel rim.
    /// Check the actual tracer function against the conventional disk lift in Double.
    func testGGXVisibleNormalsNearDiskRim() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        func reference(_ view: SIMD4<Float>, _ draw: SIMD2<Float>) -> SIMD3<Double> {
            let alpha = Double(view.w)
            let v = simd_normalize(SIMD3(alpha * Double(view.x), alpha * Double(view.y), Double(view.z)))
            let tangent = v.z == 1 ? SIMD3<Double>(1, 0, 0) : simd_normalize(SIMD3(-v.y, v.x, 0))
            let radius = sqrt(Double(draw.x)), phi = 2 * Double.pi * Double(draw.y)
            let x = radius * cos(phi), y = radius * sin(phi)
            let height = y + (1 - v.z) * 0.5 * (sqrt(max(0, 1 - x * x)) - y)
            let z = sqrt(max(0, 1 - x * x - height * height))
            let n = x * tangent + height * simd_cross(v, tangent) + z * v
            return simd_normalize(SIMD3(alpha * n.x, alpha * n.y, max(0, n.z)))
        }

        // First case approximates the Hypercar 4K brake reflection at (1880, 1439).
        let camera = SIMD4<Float>(0.62017102, 0.21088694, 0.75558891, 0.09)
        var cases: [(SIMD4<Float>, SIMD2<Float>)] = [(camera, [0.98260647, 0.42830348])]
        // The clearcoat floor can lose the tilt even when the sampled reflection exits.
        let coat = SIMD4<Float>(camera.x, camera.y, camera.z, 0.0025)
        cases.append((coat, [0.9999847412109375, 0.7497938871383667]))
        let views: [SIMD4<Float>] = [[0, 0, 1, 0.09], camera, coat, [-0.59997, 0.79996, 0.01, 0.25]]
        for view in views {
            for u in [0, 0.5, 0.9999, Float(1).nextDown] {
                for i in 0..<8 { cases.append((view, [u, Float(i) / 8])) }
            }
        }
        let options = MTLCompileOptions()
        options.mathMode = .safe
        options.languageVersion = .version3_1
        let library = try device.makeLibrary(source: PathTracerShaderSources.pathTracerMSL + """

        kernel void probeGGX(constant float4* views [[buffer(0)]], constant float2* draws [[buffer(1)]],
                             device float3* normals [[buffer(2)]], uint i [[thread_position_in_grid]]) {
            normals[i] = sampleGGXVNDF(views[i].xyz, views[i].w, draws[i].x, draws[i].y);
        }
        """, options: options)
        let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "probeGGX")))
        let output = try XCTUnwrap(device.makeBuffer(length: cases.count * MemoryLayout<SIMD3<Float>>.stride, options: .storageModeShared))
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        cases.map(\.0).withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        cases.map(\.1).withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 1) }
        encoder.setBuffer(output, offset: 0, index: 2)
        encoder.dispatchThreads(MTLSize(width: cases.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { return XCTFail("GGX probe failed: \(String(describing: command.error))") }
        let normals = output.contents().bindMemory(to: SIMD3<Float>.self, capacity: cases.count)
        for (i, (view, draw)) in cases.enumerated() {
            let error = simd_distance(SIMD3<Double>(normals[i]), reference(view, draw))
            XCTAssertLessThan(error, i == 0 ? 1e-6 : 1e-5, "View and alpha \(view), draw \(draw)")
        }
    }

    /// The cap on the sky share alone cannot correct a poor fit. The traced lobe uses
    /// the reciprocal too, so integrate the light that actually gets through both layers.
    func testClothBalanceAgainstHemisphere() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        func reference(_ nv: Double, _ roughness: Double) -> Double {
            // Midpoints in cos(theta) = x² and azimuth = pi*(1-y²) concentrate samples
            // near the grazing, opposite direction. The second half is symmetric.
            let n = 128, k = 1 / (roughness * roughness)
            let view = SIMD3(sqrt(1 - nv * nv), 0, nv)
            var sum = 0.0
            for i in 0..<n {
                let x = (Double(i) + 0.5) / Double(n), nl = x * x
                let radius = sqrt(1 - nl * nl)
                let visibility = 0.25 / (nl + nv - nl * nv)
                for j in 0..<n {
                    let y = (Double(j) + 0.5) / Double(n), phi = Double.pi * (1 - y * y)
                    let h = simd_normalize(view + SIMD3(radius * cos(phi), radius * sin(phi), nl))
                    let charlie = (2 + k) * pow(max(1 - h.z * h.z, 1.0 / 128), k * 0.5)
                    sum += charlie * visibility * nl * 4 * x * y
                }
            }
            return sum / Double(n * n)
        }
        let pairs: [SIMD2<Float>] = [
            [0.0001, 0.22], [0.0001, 0.2], [0.0085, 0.415], [0.05, 0.225],
            [0.07735, 0.24], [0.07735, 0.245], [0.1, 0.245], [0.131, 0.668],
            [0.451, 0.891], [0.722, 0.372], [1, 0.445], [1, 1], [1, 0.2]
        ]
        func helpers(_ source: String, _ prefix: String) throws -> Substring {
            let start = try XCTUnwrap(source.range(of: "inline float \(prefix)Reach(")).lowerBound
            let balance = try XCTUnwrap(source.range(of: "inline float3 \(prefix)Balance(")).lowerBound
            let end = try XCTUnwrap(source[balance...].range(of: "\n}")).upperBound
            return source[start..<end]
        }
        let options = MTLCompileOptions()
        options.mathMode = .safe
        let library = try device.makeLibrary(source: """
        #include <metal_stdlib>
        using namespace metal;
        \(try helpers(ShaderSources.macPolyShadersMSL, "sheen"))
        \(try helpers(PathTracerShaderSources.pathTracerMSL, "ptSheen"))
        kernel void cloth(uint i [[thread_position_in_grid]], constant float2 *pairs [[buffer(0)]],
                          device float4 *out [[buffer(1)]]) {
            float v = pairs[i].x, r = pairs[i].y;
            out[2*i] = float4(sheenReach(v, r), sheenBalance(v, r, 1.0f));
            out[2*i+1] = float4(ptSheenReach(v, r), ptSheenBalance(v, r, 1.0f));
        }
        """, options: options)
        let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "cloth")))
        let out = try XCTUnwrap(device.makeBuffer(length: 2 * pairs.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared))
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        pairs.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 0) }
        encoder.setBuffer(out, offset: 0, index: 1)
        encoder.dispatchThreads(MTLSize(width: pairs.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertNil(command.error)
        let values = out.contents().bindMemory(to: SIMD4<Float>.self, capacity: 2 * pairs.count)
        for (i, pair) in pairs.enumerated() {
            let energy = Float(reference(Double(pair.x), Double(pair.y)))
            let live = values[2*i]
            XCTAssertEqual(live, values[2*i+1], "Live vs traced at \(pair)")
            XCTAssertEqual(live.x, energy, accuracy: 0.005, "Raw lobe at \(pair)")
            XCTAssertEqual(live.w, min(energy, 1), accuracy: 0.005, "Sky share at \(pair)")
            XCTAssertEqual(energy * live.y + live.z, 1, accuracy: 0.005, "White cloth at \(pair)")
        }
    }

    /// White cloth and a white metal under an even sky send back what they get and never more, so they all but vanish against the sky.
    @MainActor
    func testNoSurfaceReturnsMoreLightThanItGets() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), even = sky { _ in SIMD3(repeating: 0.5) }
        let mirror: Look = { var m = $0; m.baseColorFactor = [1, 1, 1, 1]; m.metallicFactor = 1; m.roughnessFactor = $1; return m }
        for (name, look, least) in [("white cloth", Self.cloth(1, 1), 8.0), ("white metal", mirror, 8.0)] {
            for roughness in [0.05, 0.2, 0.3, 0.45, 0.6, 0.8, 1.0] {
                let packet = ball(look, roughness, under: even)
                for (kind, picture) in [("live", try live(packet, device, Self.tile, Self.tile)), ("traced", try trace(tracer, packet))] {
                    let whole = level(picture, 1.1, 1.1)
                    for out in [0.0, 0.5, 0.8, 0.92] {
                        let seen = level(picture, out)
                        print("ROUGH \(name) \(roughness) at \(out), \(kind): \(Int(seen.rounded())) of \(Int(whole.rounded()))")
                        XCTAssertLessThan(seen, whole + 2, "\(name), roughness \(roughness), \(out) from the middle, \(kind)")
                        XCTAssertGreaterThan(seen, whole - least, "\(name), roughness \(roughness), \(out) from the middle, \(kind)")
                    }
                }
            }
        }
    }

    /// The same light from a lamp and from a bright patch of sky looks the same on cloth.
    @MainActor
    func testClothTreatsLampsAndSkyAlike() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), sun = simd_normalize(SIMD3<Float>(0.5, 0.45, 0.74)), edge = cosf(12 * .pi / 180)
        // Light that arrives on a surface facing the patch: pi times its radiance times the squared sine of its half angle.
        let power = Float(1.5), glow = power / (.pi * (1 - edge * edge))
        let patch = sky { SIMD3(repeating: simd_dot($0, sun) > edge ? glow : 1e-6) }, dark = sky { _ in SIMD3(repeating: 1e-6) }
        for (name, look) in [("black cloth", Self.cloth(0, 0.6)), ("gray cloth", Self.cloth(0.3, 0.3))] {
            for roughness in [0.3, 0.6, 1.0] {
                let bySky = try trace(tracer, ball(look, roughness, under: patch), samples: 4096)
                let byLamp = try trace(tracer, ball(look, roughness, under: dark, lamp: LightData(kind: .directional, intensity: Double(power)), from: SIMD3<Double>(sun)))
                for (x, y) in [(0.0, 0.0), (0.45, 0.4), (0.7, 0.3), (-0.45, 0.3)] {
                    let a = level(bySky, x, y), b = level(byLamp, x, y)
                    print("ROUGH \(name) \(roughness) at \(x) \(y): sky \(Int(a.rounded())), lamp \(Int(b.rounded()))")
                    XCTAssertEqual(a, b, accuracy: 8, "\(name), roughness \(roughness), at \(x) \(y)")
                }
            }
        }
    }

    /// Realistic surfaces leave the brightness of lamps with simple light alone: chalk looks the same with and without them.
    @MainActor
    func testRealisticSurfacesKeepTheBrightnessOfLamps() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), dark = sky { _ in SIMD3(repeating: 1e-6) }
        let chalk: Look = { var m = $0; m.baseColorFactor = [0.5, 0.5, 0.5, 1]; m.metallicFactor = 0; m.roughnessFactor = $1; return m }
        for (name, kind, power) in [("sun", LightKind.directional, 1.5), ("softbox", .area(width: 2, height: 2), 6), ("bulb", .point, 20),
                                    ("spot", .spot(innerConeDegrees: 20, outerConeDegrees: 30), 20)] {
            let lamp = LightData(kind: kind, intensity: power)
            let old = try trace(tracer, ball(chalk, 1, under: dark, lamp: lamp, from: [0.3, 0.3, 1], calibrated: false))
            let new = try trace(tracer, ball(chalk, 1, under: dark, lamp: lamp, from: [0.3, 0.3, 1], calibrated: false, surfaces: true))
            let a = level(old, 0.1, 0.1), b = level(new, 0.1, 0.1)
            print("ROUGH chalk under a \(name): simple \(Int(a.rounded())), realistic \(Int(b.rounded()))")
            XCTAssertGreaterThan(a, 40, name)
            XCTAssertEqual(a, b, accuracy: 5, name)
        }
    }

    /// Prints a fingerprint of cloth, coat and metal in a scene without real-world light units. On one Mac it has to stay the same from commit to commit.
    @MainActor
    func testFingerprintOfScenesWithSimpleLight() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device), sun = simd_normalize(SIMD3<Float>(-0.6, 0.4, 0.7))
        let evening = sky { d in SIMD3(0.3, 0.4, 0.6) + SIMD3(8, 5, 3) * (simd_dot(d, sun) > 0.97 ? 1 : 0) }
        for (name, rows) in [("plain", Self.plain), ("layered", Self.layered)] {
            for lamp in [LightData(kind: .directional, intensity: 2), LightData(kind: .area(width: 2, height: 2), intensity: 5)] {
                let shot = packet(rows.map(\.look), under: evening, lamp: lamp, from: [0.3, 0.5, 1], calibrated: false)
                let bytes = try tracer.renderFrame(packet: shot, width: 480, height: 240, settings: PathTracerSettings(samplesPerPixel: 32, maxBounces: 4, enableDenoiser: false)).rgba8SRGBBytes
                XCTAssertGreaterThan(Set(bytes).count, 30)
                print("ROUGH fingerprint \(name) \(lamp.kind): \(SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined())")
            }
        }
    }

    /// For people to look at: the same balls under a low sun and a blue sky.
    @MainActor
    func testPicturesUnderAnEveningSky() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ROUGH_PICTURES"] != nil else { throw XCTSkip("Set MACPOLY_ROUGH_PICTURES to a folder.") }
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let sun = simd_normalize(SIMD3<Float>(-0.6, 0.4, 0.7)), tracer = try MetalPathTracer(device: device)
        let evening = sky { d in
            let low = powf(1 - max(d.y, 0), 5)
            guard d.y > 0 else { return SIMD3(0.23, 0.18, 0.14) }
            return simd_mix(SIMD3(0.24, 0.40, 0.66), SIMD3(0.92, 0.66, 0.46), SIMD3(repeating: low)) + SIMD3(18, 11, 5.5) * (simd_dot(d, sun) > 0.985 ? 1 : 0)
        }
        for (set, rows) in [("plain", Self.plain), ("layered", Self.layered)] {
            let packet = packet(rows.map(\.look), under: evening)
            try save(try live(packet, device), "evening-\(set)-live")
            try save(try tracer.renderFrame(packet: packet, width: Self.width, height: Self.height,
                                            settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 4, enableDenoiser: false)).rgba8SRGBBytes, "evening-\(set)-traced")
        }
    }

    /// Its setting for both sides is off, as it is for new materials.
    @MainActor
    func testAOneSidedLeafLooksAlikeFromBothSides() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device), light = sky { d in d.y > 0 ? SIMD3(repeating: 0.6) : [0.1, 0.2, 0.6] }
        for (negative, lamp, coat) in [(false, false, false), (true, false, false), (false, true, false), (false, true, true)] {
            var doc = DocumentSnapshot.makeEmpty(name: "Leaf")
            doc.images[light.id] = light
            doc.environment.hdriImageID = light.id
            doc.environment.hdriVisibleInBackground = true
            doc.environment.ambientIntensity = 1
            doc.environment.postProcess = PostProcessSettings()
            var material = MaterialResource(name: "Leaf", baseColorFactor: [0.8, 0.5, 0.1, 1], roughnessFactor: 0.9)
            material.metallicFactor = 0
            material.doubleSided = false
            if coat { material.clearcoatFactor = 1; material.clearcoatRoughness = 0.4 }
            let mesh = MeshHandle.plane(width: 1, depth: 1)
            doc.materials[material.id] = material
            doc.meshes[mesh.meshID] = mesh
            let leaf = SceneObject(name: "Leaf", collectionID: doc.rootCollectionID, transform: Transform(translation: .zero, rotation: .identity, scale: [negative ? -1 : 1, 1, 1]),
                                   kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            doc.objects[leaf.id] = leaf
            doc.objectOrder.append(leaf.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(leaf.id)
            if lamp {
                // One above and one below, each a little to the side.
                for height in [2.0, -2.0] {
                    let bulb = SceneObject(name: "Bulb", collectionID: doc.rootCollectionID, transform: Transform(translation: [0.5, height, -1]), kind: .light(LightData(kind: .point, intensity: 25)))
                    doc.objects[bulb.id] = bulb
                    doc.objectOrder.append(bulb.id)
                    doc.collections[doc.rootCollectionID]?.objectIDs.append(bulb.id)
                }
            }
            for (side, height) in [("top", 3.0), ("bottom", -3.0)] {
                let shot = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
                    .lookAt(eye: [0, height, 3], target: .zero, projection: .perspective(focalLengthMM: 90), aspectRatio: 1))
                let real = try trace(tracer, shot, samples: 256), seen = try live(shot, device, Self.tile, Self.tile), middle = (Self.tile / 2 * Self.tile + Self.tile / 2) * 4
                func color(_ bytes: [UInt8]) -> [Int] {
                    (0..<3).map { c in (-3...3).flatMap { y in (-3...3).map { x in Int(bytes[middle + (y * Self.tile + x) * 4 + c]) } }.reduce(0, +) / 49 }
                }
                let (a, b) = (color(seen), color(real))
                print("ROUGH leaf \(side)\(negative ? ", mirrored" : "")\(lamp ? ", with lamps" : "")\(coat ? " and a coat" : ""): live \(a), traced \(b)")
                for c in 0..<3 { XCTAssertLessThan(abs(a[c] - b[c]), 8, "\(side): live \(a), traced \(b)") }
            }
        }
    }

    /// Many faded or cut-out sheets in a row let the camera and the lamp see the wall, and no pixel stops at one sheet.
    func testManySheetsLetTheWallShow() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device), light = sky { _ in SIMD3(repeating: 0.01) }
        func picture(sheets: Int, opacity: Double, cut: Bool = false, glow: Bool = false) throws -> [Double] {
            var doc = DocumentSnapshot.makeEmpty(name: "Sheets")
            doc.images[light.id] = light
            doc.environment.hdriImageID = light.id
            doc.environment.hdriVisibleInBackground = true
            doc.environment.ambientIntensity = 0
            doc.environment.postProcess = PostProcessSettings()
            doc.calibratedLighting = false
            func add(_ object: SceneObject) {
                doc.objects[object.id] = object
                doc.objectOrder.append(object.id)
                doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            }
            func plane(_ height: Double, _ size: Double, _ material: MaterialResource) {
                let mesh = MeshHandle.plane(width: size, depth: size)
                doc.materials[material.id] = material
                doc.meshes[mesh.meshID] = mesh
                add(SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0, height, 0]), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
            }
            var wall = MaterialResource(name: "Wall", baseColorFactor: [0.8, 0.8, 0.8, 1], roughnessFactor: 1)
            wall.metallicFactor = 0
            if glow { wall.emissiveFactor = [1, 1, 1] }
            plane(0, 6, wall)
            for i in 0..<sheets {
                var sheet = MaterialResource(name: "Sheet", baseColorFactor: [0, 0, 0, opacity], roughnessFactor: 1)
                sheet.metallicFactor = 0
                sheet.doubleSided = true
                sheet.alphaMode = cut ? .mask(cutoff: 0.5) : .blend
                plane(0.2 + Double(i) * 0.05, 5, sheet)
            }
            if !glow { add(SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 4, 0]), kind: .light(LightData(kind: .point, intensity: 60)))) }
            let shot = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride: .lookAt(eye: [0, 5, 0.5], target: .zero, projection: .perspective(focalLengthMM: 100), aspectRatio: 1))
            let bytes = try trace(tracer, shot, samples: 1024)
            return stride(from: 0, to: bytes.count, by: 4).map { Double(bytes[$0]) }
        }
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
        let bare = mean(try picture(sheets: 0, opacity: 0)), cut = mean(try picture(sheets: 24, opacity: 0.1, cut: true)), few = mean(try picture(sheets: 1, opacity: 0.38)), many = mean(try picture(sheets: 24, opacity: 0.02))
        print("ROUGH sheets: bare wall \(bare), 24 cut out \(cut), one of 38% \(few), 24 of 2% \(many)")
        XCTAssertGreaterThan(bare, 60)
        XCTAssertEqual(cut, bare, accuracy: 2)
        // 0.98 to the power of 24 is 0.62.
        XCTAssertEqual(many, few, accuracy: 6)
        // One sheet that hides 90%. A pixel whose first 16 samples all met it used to stop there and never show the wall.
        let faded = try picture(sheets: 1, opacity: 0.9, glow: true), middle = mean(faded), black = faded.filter { $0 < middle * 0.4 }.count
        print("ROUGH sheets: \(black) of \(faded.count) pixels far darker than \(middle)")
        XCTAssertLessThan(black, faded.count / 200)
    }
}
