import ImageIO
import Metal
import MetalKit
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// Set MACPOLY_REAL_PICTURES to a folder to keep pictures. MACPOLY_REAL_NAMES picks materials,
/// MACPOLY_REAL_VIEWS picks from still, wall, close and stage (the canvas in Golden Hour), MACPOLY_REAL_SIZE sets their width and MACPOLY_REAL_TRACE=1 also traces them, with MACPOLY_REAL_BOUNCES light bounces. MACPOLY_REAL_SURFACES=0 traces them as in older projects.
/// MACPOLY_REAL_WEAR, such as "dust=0.6,drips=0.4;wetness=1", wears the still first, once for each part between semicolons. The name "paint" is a plain material without a real size.
final class RealSizeRenderTests: XCTestCase {
    /// Low sun, warm horizon and blue sky, as in Golden Hour.
    private func sky() -> PolyCore.ImageResource {
        let w = 256, h = 128, key = simd_normalize(SIMD3<Float>(-0.80, 0.34, 0.30))
        var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y \(h) +X \(w)\n".utf8)
        func light(_ d: SIMD3<Float>) -> SIMD3<Float> {
            func sky(_ y: Float) -> SIMD3<Float> {
                let low = powf(1 - max(y, 0), 5), flat = simd_length(SIMD2(d.x, d.z))
                let facing = max((d.x * key.x + d.z * key.z) / max(flat * simd_length(SIMD2(key.x, key.z)), 1e-5), 0)
                return simd_mix(SIMD3(0.24, 0.40, 0.66), SIMD3(0.92, 0.66, 0.46), SIMD3(repeating: low)) + SIMD3(0.95, 0.42, 0.12) * low * facing * facing
            }
            if d.y < 0 {
                let t = min(-d.y / 0.25, 1)
                return simd_mix(sky(0), SIMD3(0.46, 0.34, 0.24), SIMD3(repeating: t * t * (3 - 2 * t)))
            }
            return sky(d.y) + SIMD3(18, 11, 5.5) * (simd_dot(d, key) > 0.99 ? 1 : 0)
        }
        for y in 0..<h {
            let a = (Float(y) + 0.5) / Float(h) * .pi
            for x in 0..<w {
                let b = ((Float(x) + 0.5) / Float(w) - 0.5) * 2 * .pi
                let c = light(SIMD3(sin(a) * cos(b), cos(a), sin(a) * sin(b))), top = max(c.x, c.y, c.z)
                let e = top.exponent + 1, k = 256 * scalbn(Float(1), -Int(e))
                data.append(contentsOf: [UInt8(c.x * k), UInt8(c.y * k), UInt8(c.z * k), UInt8(Int(e) + 128)])
            }
        }
        return PolyCore.ImageResource(name: "Golden Hour", format: .hdr, width: w, height: h, encodedBytes: data)
    }

    private func scene(_ parts: [(MeshHandle, Transform)], _ made: (material: MaterialResource, images: [PolyCore.ImageResource]), lit: Bool = true) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Real size")
        doc.realisticSurfaces = ProcessInfo.processInfo.environment["MACPOLY_REAL_SURFACES"] != "0"
        doc.materials[made.material.id] = made.material
        for image in made.images { doc.images[image.id] = image }
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        for (mesh, transform) in parts {
            doc.meshes[mesh.meshID] = mesh
            add(SceneObject(name: "Part", collectionID: doc.rootCollectionID, transform: transform,
                            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [made.material.id]))))
        }
        guard lit else { return doc }
        let sky = sky()
        doc.images[sky.id] = sky
        doc.environment.hdriImageID = sky.id
        doc.environment.hdriVisibleInBackground = true
        doc.environment.ambientIntensity = 0.55
        add(SceneObject(name: "Sun", collectionID: doc.rootCollectionID,
                        transform: Transform(translation: [-4, 2, 2], rotation: .fromEulerXYZDegrees([-21.7, -69.4, 0]), scale: .one),
                        kind: .light(LightData(kind: .directional, color: [1, 0.70, 0.42], intensity: 4.6))))
        return doc
    }

    private func packet(_ doc: DocumentSnapshot, from eye: SIMD3<Double>, to target: SIMD3<Double>, lens: Double, aspect: Double = 1) -> RenderPacket {
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x)
        let view = simd_double4x4(columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
                                            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
        let camera = CameraOverride(position: eye, viewMatrix: view, projection: .perspective(focalLengthMM: lens), near: 0.01, far: 100, aspectRatio: aspect)
        return SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: aspect)
    }

    private func at(_ x: Double, _ y: Double, _ z: Double, turn: Double = 0, scale: SIMD3<Double> = .one) -> Transform {
        Transform(translation: [x, y, z], rotation: .fromEulerXYZDegrees([0, turn, 0]), scale: scale)
    }

    private func recipe(_ text: String) -> SurfaceWear.Recipe {
        var recipe = SurfaceWear.Recipe(resolution: 1024)
        for part in text.split(separator: ",") {
            let pair = part.split(separator: "="), value = pair.count == 2 ? Double(pair[1]) : nil
            switch pair.first {
            case "dust": recipe.dust = value
            case "drips": recipe.drips = value
            case "fingerprints": recipe.fingerprints = value
            case "wetness": recipe.wetness = value
            case "edges": recipe.edges = SurfaceWearPreset.stone.recipe(size: 0.5).edges
            case "dirt": recipe.dirt = SurfaceWearPreset.stone.recipe(size: 0.5).dirt
            default: XCTFail("\(part)")
            }
        }
        return recipe
    }

    private func still(_ made: (material: MaterialResource, images: [PolyCore.ImageResource]), wear: SurfaceWear.Recipe? = nil, lit: Bool = true) throws -> RenderPacket {
        var doc = scene([(.uvSphere(radius: 0.32, segments: 96, rings: 48), at(-0.30, 0.32, 0.1)), (.cube(size: [0.5, 0.5, 0.5]), at(0.42, 0.25, -0.1, turn: 28)),
                      (.cube(size: [3, 0.1, 3]), at(0, -0.05, 0)), (.cylinder(radius: 0.09, height: 0.3, segments: 48), at(0.12, 0.15, 0.48))], made, lit: lit)
        if let wear {
            let ids = doc.objectOrder.filter { doc.objects[$0]?.kind.meshData != nil }
            let start = Date(), result = try SurfaceWearBaker.bake(objects: ids, recipe: wear, in: doc, unwrap: true)
            doc = try DocumentReducer.apply(command: result.command, to: doc, selection: SelectionState()).get().snapshot
            print("REAL wear made in \(Date().timeIntervalSince(start)) s \(Set(result.notes))")
        }
        return packet(doc, from: [0.35, 0.85, 1.9], to: [0.05, 0.2, 0], lens: 50)
    }

    /// The canvas as people see it, with the stage's own light.
    @MainActor
    private func canvas(_ packet: RenderPacket, side: Int, device: any MTLDevice) throws -> CGImage {
        let renderer = MetalViewportRenderer(device: device)
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: side, height: side), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: side, height: side)
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        renderer.shadingMode = .materialPreview
        renderer.stage = ViewStage(look: .goldenHour, isDark: false, grid: 0)
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        renderer.currentPacket = packet
        view.draw()
        let target = try XCTUnwrap(view.currentDrawable?.texture)
        view.draw()
        let row = (side * 4 + 255) / 256 * 256
        let buffer = try XCTUnwrap(device.makeBuffer(length: row * side, options: .storageModeShared))
        let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: side, height: side, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * side)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = try XCTUnwrap(CGContext(data: buffer.contents(), width: side, height: side, bitsPerComponent: 8, bytesPerRow: row,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info))
        return try XCTUnwrap(context.makeImage())
    }

    /// Needs MACPOLY_REAL_PICTURES. Also says how long one frame takes.
    @MainActor
    func testMaterialsOnTheGoldenHourCanvas() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MACPOLY_REAL_PICTURES"], environment["MACPOLY_REAL_VIEWS"]?.contains("stage") == true else { throw XCTSkip("Only draws pictures") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let side = environment["MACPOLY_REAL_SIZE"].flatMap(Int.init) ?? 512
        for id in environment["MACPOLY_REAL_NAMES"]?.split(separator: ",").map(String.init) ?? ["oak-natural"] {
            let made = try XCTUnwrap(RealMaterial.all.first { $0.id == id }, id).make(pixels: environment["MACPOLY_REAL_PIXELS"].flatMap(Int.init))
            for wear in environment["MACPOLY_REAL_WEAR"]?.split(separator: ";").map(String.init) ?? [""] {
                let image = try canvas(still(made, wear: wear.isEmpty ? nil : recipe(wear), lit: false), side: side, device: device)
                let rep = NSBitmapImageRep(cgImage: image)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path).appendingPathComponent("\(id)-stage\(wear).png"))
            }
        }
    }

    /// Prints how long the graphics chip works on a 2560 x 1440 frame. Runs only with MACPOLY_REAL_TIMES=1.
    @MainActor
    func testFrameTimes() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_REAL_TIMES"] == "1" else { throw XCTSkip("Set MACPOLY_REAL_TIMES=1") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let plain = MaterialResource(name: "Paint", baseColorFactor: [0.05, 0.2, 0.42, 1], roughnessFactor: 0.3)
        func real(_ id: String) throws -> (material: MaterialResource, images: [PolyCore.ImageResource]) { try XCTUnwrap(RealMaterial.all.first { $0.id == id }).make() }
        var flat = try real("concrete-smooth")
        flat.material.realSize = nil
        for (name, made) in [("plain", (plain, [])), ("pictures by UV", flat), ("stone in patches", try real("concrete-smooth")), ("boards", try real("oak-natural")), ("bricks", try real("brick-old"))] {
            let before = device.currentAllocatedSize, renderer = MetalViewportRenderer(device: device)
            let view = MTKView(frame: CGRect(x: 0, y: 0, width: 2560, height: 1440), device: device)
            renderer.attach(to: view)
            view.autoResizeDrawable = false
            view.drawableSize = view.bounds.size
            renderer.shadingMode = .materialPreview
            renderer.stage = ViewStage(look: .goldenHour, isDark: false)
            renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
            renderer.currentPacket = try still(made, lit: false)
            var times = [Double]()
            for _ in 0..<40 {
                renderer.backingPropertiesChanged() // Starts the refinement over, as a moving camera does.
                view.draw()
                let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer())
                commands.commit()
                commands.waitUntilCompleted()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
                times.append(renderer.lastGPUDurationMs)
            }
            let sorted = times.dropFirst(5).sorted()
            print("REAL \(name): median \(String(format: "%.2f", sorted[sorted.count / 2])) ms, best \(String(format: "%.2f", sorted[0])) ms, memory \((device.currentAllocatedSize - min(before, device.currentAllocatedSize)) >> 20) MB")
        }
    }

    func testLiveViewAndFinalPicturesShowEveryChosenMaterial() throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = environment["MACPOLY_REAL_PICTURES"].map { URL(fileURLWithPath: $0) }
        let names = environment["MACPOLY_REAL_NAMES"]?.split(separator: ",").map(String.init) ?? ["oak-planks-worn", "brick-old", "granite-rough"]
        let views = environment["MACPOLY_REAL_VIEWS"]?.split(separator: ",").map(String.init) ?? ["still"]
        let size = environment["MACPOLY_REAL_SIZE"].flatMap(Int.init) ?? 128
        let trace = folder == nil || environment["MACPOLY_REAL_TRACE"] == "1"
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let raster = try OffscreenRenderer(device: device)
        let tracer = trace && device.supportsRaytracing ? try MetalPathTracer(device: device) : nil
        for id in names {
            var start = Date()
            let paint = MaterialResource(name: "Paint", baseColorFactor: [0.05, 0.2, 0.42, 1], roughnessFactor: 0.3)
            let made = id == "paint" ? (paint, []) : try XCTUnwrap(RealMaterial.all.first { $0.id == id }, id)
                .make(pixels: folder == nil ? 256 : environment["MACPOLY_REAL_PIXELS"].flatMap(Int.init))
            let drawn = Date().timeIntervalSince(start)
            let wears = environment["MACPOLY_REAL_WEAR"]?.split(separator: ";").map(String.init) ?? [""]
            for (view, wear) in views.flatMap({ view in wears.map { (view, $0) } }) {
                let shot: RenderPacket = switch view {
                case "wall": packet(scene([(.cube(size: [4, 4, 0.1]), at(0, 2, 0))], made), from: [0, 2, 7], to: [0, 2, 0], lens: 58)
                case "close": packet(scene([(.cube(size: [4, 4, 0.1]), at(0, 2, 0))], made), from: [0.35, 1.9, 0.62], to: [0.1, 2, 0.05], lens: 50, aspect: 16.0 / 9)
                default: try still(made, wear: wear.isEmpty ? nil : recipe(wear))
                }
                let height = view == "close" ? size * 9 / 16 : size
                start = Date()
                let live = try raster.renderFrame(packet: shot, settings: RenderSettings(width: size, height: height))
                let liveTime = Date().timeIntervalSince(start)
                XCTAssertEqual(raster.cache.surfaceDiagnostics, [], id)
                XCTAssertGreaterThan(spread(live.rgba8SRGBBytes), 4, "\(id) \(view) looks flat")
                if let folder { try live.pngData.write(to: folder.appendingPathComponent("\(id)-\(view)\(wear)-live.png")) }
                start = Date()
                if let tracer {
                    let final = try tracer.renderFrame(packet: shot, width: size, height: height,
                                                       settings: PathTracerSettings(samplesPerPixel: folder == nil ? 16 : 128, maxBounces: environment["MACPOLY_REAL_BOUNCES"].flatMap(Int.init) ?? 4, enableDenoiser: false))
                    XCTAssertGreaterThan(spread(final.rgba8SRGBBytes), 4, "\(id) \(view) looks flat")
                    if let folder { try final.pngData.write(to: folder.appendingPathComponent("\(id)-\(view)\(wear)-final.png")) }
                }
                print("REAL \(id) \(view) drawn \(drawn) s, live \(liveTime) s, final \(Date().timeIntervalSince(start)) s")
            }
        }
    }

    private func spread(_ rgba: [UInt8]) -> Double {
        let green = stride(from: 1, to: rgba.count, by: 4).map { Double(rgba[$0]) }
        let mean = green.reduce(0, +) / Double(green.count)
        return (green.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(green.count)).squareRoot()
    }

    func testAScaledObjectShowsTheSamePatternAsALargerMesh() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let raster = try OffscreenRenderer(device: device)
        let made = try XCTUnwrap(RealMaterial.all.first { $0.id == "brick-old" }).make(pixels: 256)
        func picture(_ mesh: MeshHandle, _ scale: SIMD3<Double>, _ change: (inout MaterialResource) -> Void = { _ in }) throws -> [UInt8] {
            var material = made.material
            change(&material)
            let shot = packet(scene([(mesh, at(0, 1, 0, turn: 20, scale: scale))], (material, made.images)), from: [0, 1.6, 5], to: [0, 1, 0], lens: 50)
            return try raster.renderFrame(packet: shot, settings: RenderSettings(width: 128, height: 128)).rgba8SRGBBytes
        }
        func differs(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).filter { abs(Int($0) - Int($1)) > 6 }.count }
        let large = try picture(.cube(size: [3, 2, 1]), .one)
        XCTAssertLessThan(try differs(large, picture(.cube(size: .one), [3, 2, 1])), 200)
        XCTAssertGreaterThan(try differs(large, picture(.cube(size: [3, 2, 1]), .one) { $0.realSize?.meters = 0.9 }), 4_000)
        XCTAssertGreaterThan(try differs(large, picture(.cube(size: [3, 2, 1]), .one) { $0.realSize = nil }), 4_000)
    }

    /// Lava keeps glowing under a black glow image, because the image colors only the material's own glow. Final pictures always did this.
    func testAGlowImageLeavesTheGlowOfAPatternAlone() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let raster = try OffscreenRenderer(device: device)
        let pixels = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        pixels.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        pixels.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let bytes = NSMutableData(), file = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(file, try XCTUnwrap(pixels.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        let black = PolyCore.ImageResource(name: "Black", format: .png, width: 4, height: 4, encodedBytes: bytes as Data)
        func picture(_ pattern: ProceduralSurfacePattern, own: Double = 0, image: Bool) throws -> [UInt8] {
            var lava = MaterialResource(name: "Lava", baseColorFactor: [0.1, 0.1, 0.1, 1], roughnessFactor: 0.6, emissiveFactor: .init(repeating: own))
            lava.surfacePattern = pattern
            if image { lava.emissiveTexture = TextureBinding(imageID: black.id) }
            let shot = packet(scene([(.cube(size: [2, 2, 2]), at(0, 1, 0, turn: 20))], (lava, [black]), lit: false), from: [0, 1.6, 5], to: [0, 1, 0], lens: 50)
            return try raster.renderFrame(packet: shot, settings: RenderSettings(width: 128, height: 128)).rgba8SRGBBytes
        }
        func differs(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).filter { abs(Int($0) - Int($1)) > 2 }.count }
        let glowing = try picture(.obsidianLava, image: false)
        XCTAssertGreaterThan(try differs(glowing, picture(.none, image: false)), 2_000)
        XCTAssertEqual(try differs(glowing, picture(.obsidianLava, image: true)), 0)
        // The material's own glow does follow the image.
        XCTAssertEqual(try differs(glowing, picture(.obsidianLava, own: 1, image: true)), 0)
        XCTAssertGreaterThan(try differs(glowing, picture(.obsidianLava, own: 1, image: false)), 2_000)
    }
}
