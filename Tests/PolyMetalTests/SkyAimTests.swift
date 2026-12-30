import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// Rays aimed at the bright parts of a sky: less grain, the same picture.
final class SkyAimTests: XCTestCase {
    func testCheckpointTracksSkyRotationVisibilityBlurAndReplacement() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder where scene.objects[id]?.kind.cameraData == nil {
            scene.objects[id]?.renderVisible = false
        }
        let id = ImageID()
        func gradient(level: Float) throws -> PolyCore.ImageResource {
            var cells: [Float] = []
            for x in 0..<128 { cells += [Float(x % 16) / 4, level, 0.078, 1] }
            let hdr = try HDRILoader.encodeRadianceHDR(width: 16, height: 8, float32RGBA: cells)
            return PolyCore.ImageResource(id: id, name: "Sky", format: .hdr, width: 16, height: 8, encodedBytes: hdr)
        }
        scene.images[id] = try gradient(level: 0.25)
        scene.environment.hdriImageID = id
        scene.environment.backgroundColor = .zero
        scene.environment.hdriVisibleInBackground = true
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false)
        let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16, transparentBackground: false, sourceIdentity: "shot")
        func check(reused: Int = 0, line: UInt = #line) throws -> [SIMD4<Float>] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
            var cached = [SIMD4<Float>](), fresh = [SIMD4<Float>]()
            let metrics = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan,
                                                           checkpointDirectory: directory) { cached += $0.beauty }
            _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { fresh += $0.beauty }
            XCTAssertEqual(metrics.resumedTiles, reused, line: line)
            XCTAssertEqual(cached.count, 256, line: line)
            XCTAssertTrue(cached == fresh, "Resumed pixels differ from a fresh render", line: line)
            return fresh
        }
        let original = try check()
        XCTAssertTrue(try check(reused: 1) == original)
        scene.environment.hdriRotationDegrees = 90
        XCTAssertFalse(try check() == original)
        scene.environment.hdriRotationDegrees = 0
        scene.environment.hdriVisibleInBackground = false
        XCTAssertFalse(try check() == original)
        scene.environment.hdriVisibleInBackground = true
        XCTAssertTrue(try check(reused: 1) == original)
        scene.environment.hdriBackgroundBlur = 0.75
        let blurred = try check()
        scene.images[id] = try gradient(level: 1)
        XCTAssertFalse(try check() == blurred)
    }

    private static let sun = simd_normalize(SIMD3<Float>(0.5, 0.7, 0.35))

    /// A gray sky with a round sun, all of it `level` times as bright.
    private func sky(sun strength: Float, degrees: Float, width: Int = 256, level: Float = 1) throws -> PolyCore.ImageResource {
        let height = width / 2
        var cells = [Float](repeating: level, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let theta = (Float(y) + 0.5) / Float(height) * .pi, phi = ((Float(x) + 0.5) / Float(width) - 0.5) * 2 * .pi
                let way = SIMD3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
                guard simd_dot(way, Self.sun) > cos(degrees * .pi / 180) else { continue }
                for c in 0..<3 { cells[(y * width + x) * 4 + c] = strength * level }
            }
        }
        return PolyCore.ImageResource(name: "Sun.hdr", format: .hdr, width: width, height: height, encodedBytes: try HDRILoader.encodeRadianceHDR(width: width, height: height, float32RGBA: cells))
    }

    private func packet(_ image: PolyCore.ImageResource, turn: Double = 0, realistic: Bool) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder {
            if scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false } else {
                scene.objects[id]?.transform = CameraMath.cameraWorldTransform(eye: [0, 1.6, 3.2], target: [0, 0.3, 0])
            }
        }
        scene.realisticSurfaces = realistic
        scene.images[image.id] = image
        scene.environment.hdriImageID = image.id
        scene.environment.hdriVisibleInBackground = true
        scene.environment.hdriRotationDegrees = turn
        scene.environment.ambientIntensity = 1
        scene.environment.fullSkyLight = true
        let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 1)
        let metal = MaterialResource(name: "Metal", baseColorFactor: [0.8, 0.6, 0.4, 1], metallicFactor: 1, roughnessFactor: 0.35)
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.6, 0.1, 0.1, 1], roughnessFactor: 0.5, clearcoatFactor: 1)
        var commands: [DocumentCommand] = [chalk, metal, paint].map { .createMaterial(material: $0) }
        let floor = MeshHandle.plane(width: 8, depth: 8), ball = MeshHandle.uvSphere(radius: 0.4, segments: 32, rings: 16)
        for (name, mesh, material, place) in [("Floor", floor, chalk, SIMD3<Double>(0, 0, 0)), ("Metal", ball, metal, [-0.6, 0.4, 0]), ("Paint", ball, paint, [0.6, 0.4, 0])] {
            commands.append(.addObject(object: SceneObject(name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: place),
                                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh))
        }
        scene = try DocumentReducer.apply(command: .batch(commands: commands, label: "Balls"), to: scene, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    /// The average of blocks of 16 samples. In longer runs a pixel stops once its samples look alike. That happens early
    /// where none has met the sun yet, and leaves the pixel too dark.
    private func renderInBlocks(_ packet: RenderPacket, aims: Bool, samples: Int, side: Int = 48, start: Int = 0) throws -> [SIMD3<Double>] {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device)
        tracer.aimsAtSky = aims
        let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 4, enableDenoiser: false), blocks = samples / 16
        var sum = [SIMD3<Double>](repeating: .zero, count: side * side)
        for block in 0..<blocks {
            let plan = PathTraceTilePlan(width: side, height: side, tileSize: side, sampleStart: start + block * 16, calibrated: false)
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { tile in
                for (i, c) in tile.beauty.enumerated() { sum[i] += SIMD3(Double(c.x), Double(c.y), Double(c.z)) }
            }
        }
        return sum.map { $0 / Double(blocks) }
    }

    private func render(_ packet: RenderPacket, aims: Bool, samples: Int, side: Int = 48) throws -> [SIMD3<Double>] {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device)
        tracer.aimsAtSky = aims
        let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 4, enableDenoiser: false)
        var result: PathTraceTile?
        _ = try tracer.renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: side, height: side, tileSize: side, calibrated: false)) { result = $0 }
        return try XCTUnwrap(result).beauty.map { SIMD3(Double($0.x), Double($0.y), Double($0.z)) }
    }

    private func mean(_ picture: ArraySlice<SIMD3<Double>>) -> Double { picture.reduce(0) { $0 + $1.sum() / 3 } / Double(picture.count) }

    /// A wide sun that chance finds often enough, in a sky so dim that no hit reaches the limit for bright samples. That limit would darken the picture made by chance more than the other.
    func testBrightnessStaysTheSame() throws {
        let image = try sky(sun: 8, degrees: 25, level: 0.05)
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Requires Metal.") }
        XCTAssertNotNil(try SkyAim(XCTUnwrap(GPUResourceCache(device: device).hdriTexture(for: image)), device: device), "Without it both pictures would be made by chance")
        for (turn, realistic) in [(0.0, true), (0, false), (70, true), (70, false)] {
            let scene = try packet(image, turn: turn, realistic: realistic)
            let aimed = try renderInBlocks(scene, aims: true, samples: 2048), chance = try renderInBlocks(scene, aims: false, samples: 2048)
            // The metal ball, the painted ball, and the floor in front of them.
            for (name, rows, columns) in [("metal", 14..<26, 8..<22), ("paint", 14..<26, 27..<41), ("floor", 34..<48, 0..<48)] {
                func part(_ picture: [SIMD3<Double>]) -> Double { mean(rows.flatMap { y in columns.map { picture[y * 48 + $0] } }[...]) }
                print("brightness, \(name), turned \(turn), realistic \(realistic): \(part(aimed) / part(chance))")
                XCTAssertEqual(part(aimed) / part(chance), 1, accuracy: 0.005, "\(name), turned \(turn), realistic \(realistic)")
            }
        }
    }

    /// A small, strong sun, as in photographs of a clear day.
    func testGrainFalls() throws {
        for realistic in [true, false] {
            let scene = try packet(sky(sun: 4000, degrees: 1.5, width: 512), realistic: realistic)
            let right = try renderInBlocks(scene, aims: true, samples: 2048)
            func grain(_ aims: Bool) throws -> Double {
                let picture = try render(scene, aims: aims, samples: 32)
                return (zip(picture, right).reduce(0) { sum, pair in let d = pair.0 - pair.1; return sum + (d * d).sum() } / Double(right.count)).squareRoot()
            }
            let aimed = try grain(true), chance = try grain(false)
            print("grain, realistic \(realistic): aimed \(aimed), by chance \(chance)")
            XCTAssertLessThan(aimed * 3, chance)
        }
    }

    /// Without lamps and other things a floor gets brighter in step with its color. Rays toward a small sun count for little, and dark
    /// floors make that even less. They were once taken for useless and dropped, so that grass lost a fifth of its light.
    func testDarkSurfacesKeepTheirSunlight() throws {
        let image = try sky(sun: 4000, degrees: 1.5, width: 512)
        let floors = try [0.01, 0.3, 0.6].map { shade in
            mean(try renderInBlocks(floor(shade, image), aims: true, samples: 1024)[(34 * 48)...])
        }
        let straight = floors[1] - (floors[2] - floors[1]) * (0.29 / 0.3)
        print("dark floor: \(floors[0]), expected \(straight)")
        XCTAssertEqual(floors[0] / straight, 1, accuracy: 0.03)
    }

    private func floor(_ shade: Double, _ image: PolyCore.ImageResource, full: Bool = true) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeDefault()
        for id in scene.objectOrder where scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false }
        for id in scene.objectOrder where scene.objects[id]?.kind.cameraData != nil {
            scene.objects[id]?.transform = CameraMath.cameraWorldTransform(eye: [0, 1.6, 3.2], target: [0, 0.3, 0])
        }
        scene.realisticSurfaces = true
        scene.images[image.id] = image
        scene.environment.hdriImageID = image.id
        scene.environment.ambientIntensity = 1
        scene.environment.fullSkyLight = full
        let paint = MaterialResource(name: "Floor", baseColorFactor: [shade, shade, shade, 1], roughnessFactor: 1), mesh = MeshHandle.plane(width: 8, depth: 8)
        scene = try DocumentReducer.apply(command: .batch(commands: [
            .createMaterial(material: paint),
            .addObject(object: SceneObject(name: "Floor", collectionID: scene.rootCollectionID, transform: .identity,
                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [paint.id]))), mesh: mesh)
        ], label: "Floor"), to: scene, selection: SelectionState()).get().snapshot
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    /// Projects from before the repair are rendered the way they were.
    func testSavedProjectsAreNotAimed() throws {
        let image = try sky(sun: 4000, degrees: 1.5, width: 512)
        let old = try floor(0.5, image, full: false), new = try floor(0.5, image)
        XCTAssertEqual(try render(old, aims: true, samples: 16), try render(old, aims: false, samples: 16))
        XCTAssertNotEqual(try render(new, aims: true, samples: 16), try render(new, aims: false, samples: 16))
    }

    func testOnlySkiesWithBrightPartsAreAimedAt() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Requires Metal.") }
        let cache = try GPUResourceCache(device: device)
        func aim(_ image: PolyCore.ImageResource) throws -> SkyAim? { try SkyAim(XCTUnwrap(cache.hdriTexture(for: image)), device: device) }
        XCTAssertNil(try aim(sky(sun: 1, degrees: 5)))
        let made = try XCTUnwrap(aim(sky(sun: 4000, degrees: 1.5)))
        // The sun gives 8.6 of 21.1, and what lies above four times the average is a little less than all of it.
        XCTAssertEqual(made.share, 0.38, accuracy: 0.02)
        // The table points at the sun.
        let words = made.buffer.contents().bindMemory(to: Float.self, capacity: 8)
        XCTAssertGreaterThan(simd_dot(simd_normalize(SIMD3(words[4], words[5], words[6])), Self.sun), 0.999)
    }

    /// A dim sky with some bright points, written straight into shared memory. The table is made on the CPU, nothing is sent to the GPU.
    private func aim(_ width: Int, _ height: Int, dim: Float16 = 1 / 512, peak: Float16 = 64, columns: Range<Int> = 0..<0, rows: Range<Int> = 0..<0) throws -> SkyAim? {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Requires Metal.") }
        let format = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        format.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: format))
        let plain = [Float16](repeating: dim, count: width * 4)
        var lit = plain
        for i in (columns.lowerBound * 4)..<(columns.upperBound * 4) { lit[i] = peak }
        for y in 0..<height {
            texture.replace(region: MTLRegionMake2D(0, y, width, 1), mipmapLevel: 0, withBytes: rows.contains(y) ? lit : plain, bytesPerRow: width * 8)
        }
        return SkyAim(texture, device: device)
    }

    private func words(_ aim: SkyAim) -> [Float] {
        Array(UnsafeBufferPointer(start: aim.buffer.contents().bindMemory(to: Float.self, capacity: aim.buffer.length / 4), count: aim.buffer.length / 4))
    }

    /// The chance of each cell, the way `ptSkyDensity` reads it.
    private func chances(_ aim: SkyAim) -> [Float] {
        let table = words(aim), w = aim.width, h = aim.height
        return (0..<(w * h)).map { i in
            let x = i % w, y = i / w, row = 8 + h + y * w
            return (table[8 + y] - (y > 0 ? table[7 + y] : 0)) * (table[row + x] - (x > 0 ? table[row + x - 1] : 0))
        }
    }

    /// Both running sums rise to exactly 1, so every draw finds a cell and all chances together are 1.
    private func checkSums(_ aim: SkyAim, _ name: String) {
        let table = words(aim), w = aim.width, h = aim.height
        XCTAssertEqual(table.count, 8 + h + w * h, name)
        XCTAssertTrue(table.allSatisfy(\.isFinite), name)
        for (start, count) in [(8, h)] + (0..<h).map({ (8 + h + $0 * w, w) }) {
            XCTAssertEqual(table[start + count - 1], 1, name)
            XCTAssertTrue((1..<max(1, count)).allSatisfy { table[start + $0 - 1] <= table[start + $0] + 1e-6 }, name)
        }
        XCTAssertEqual(chances(aim).reduce(0, +), 1, accuracy: 1e-3, name)
    }

    /// The cell in which the shader looks up the middle of a point of the picture.
    private func cell(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ aim: SkyAim) -> (x: Int, y: Int) {
        ((2 * x + 1) * aim.width / (2 * width), (2 * y + 1) * aim.height / (2 * height))
    }

    /// 2050 by 1025 points are read in steps of 3, which leaves one column and two rows over. A lamp there was once left to chance.
    func testLastColumnAtTheSeamIsAimedAtLikeAnyOther() throws {
        let rows = 465..<560
        let edge = try XCTUnwrap(aim(2050, 1025, columns: 2049..<2050, rows: rows), "The last column was not read")
        let inside = try XCTUnwrap(aim(2050, 1025, columns: 1024..<1025, rows: rows))
        checkSums(edge, "edge"); checkSums(inside, "inside")
        // The same light, wherever it is.
        let a = words(edge), b = words(inside)
        XCTAssertEqual(a[2] / b[2], 1, accuracy: 0.01)
        XCTAssertEqual(a[3] / b[3], 1, accuracy: 0.01)
        XCTAssertEqual(edge.share / inside.share, 1, accuracy: 0.05)
        // It is found where it is, to half a cell.
        for (table, column) in [(a, 2049), (b, 1024)] {
            let phi = ((Float(column) + 0.5) / 2050 - 0.5) * 2 * .pi
            let found = atan2(table[6], table[4]), off = atan2(sin(found - phi), cos(found - phi))
            XCTAssertEqual(off, 0, accuracy: 1.001 * .pi / Float(edge.width), "column \(column)")
        }
        // A smooth reading blends the last column into the first, so the first cell gets some rays as well.
        let part = chances(edge), middle = edge.height / 2 * edge.width
        XCTAssertGreaterThan(part[middle + edge.width - 1], part[middle])
        XCTAssertGreaterThan(part[middle], 10 * part[middle + edge.width / 2])
    }

    func testLastRowIsAimedAtLikeTheFirst() throws {
        let top = try XCTUnwrap(aim(2050, 1025, peak: 60000, columns: 0..<2050, rows: 0..<1))
        let bottom = try XCTUnwrap(aim(2050, 1025, peak: 60000, columns: 0..<2050, rows: 1024..<1025), "The last row was not read")
        checkSums(top, "top"); checkSums(bottom, "bottom")
        XCTAssertEqual(bottom.share, top.share, accuracy: 1e-3)
        XCTAssertEqual(words(bottom)[2] / words(top)[2], 1, accuracy: 1e-3)
        XCTAssertGreaterThan(words(top)[5], 0.99)
        XCTAssertLessThan(words(bottom)[5], -0.99)
    }

    /// Every size of the rest, for steps of 1 to 4, and pictures with fewer rows than a step.
    func testNoColumnOrRowIsLeftOut() throws {
        for (width, height) in [(5, 3), (1024, 7), (1025, 7), (2047, 6), (2049, 7), (2050, 8), (2051, 2), (3073, 9), (3074, 10), (3075, 11)] {
            for (x, y) in [(width - 1, height / 2), (width - 2, height / 2), (width / 2, height - 1), (width / 2, height - 2), (0, 0), (width - 1, height - 1)] {
                let name = "\(width) by \(height), point \(x), \(y)"
                guard let made = try aim(width, height, peak: 8192, columns: x..<(x + 1), rows: y..<(y + 1)) else { XCTFail("Not aimed at: \(name)"); continue }
                XCTAssertLessThanOrEqual(made.width, 1024, name)
                checkSums(made, name)
                let part = chances(made), at = cell(x, y, width, height, made)
                XCTAssertEqual(part[at.y * made.width + at.x], try XCTUnwrap(part.max()), accuracy: 1e-3, name)
            }
        }
    }

    /// Cells that share a point must not make an even sky look uneven.
    func testEvenSkiesOfAnySizeAreLeftToChance() throws {
        for (width, height) in [(2, 2), (5, 3), (1025, 513), (2050, 1025), (2051, 2), (3075, 11)] {
            XCTAssertNil(try aim(width, height, dim: 1), "\(width) by \(height)")
            XCTAssertNil(try aim(width, height, dim: 1, peak: 2, columns: (width - 1)..<width, rows: 0..<height), "\(width) by \(height), little contrast")
        }
    }

    /// The camera looks at a matte wall. A small glazed opening *behind* the camera
    /// is the room's only light. Compare independent blocks so no dark pixel exits early.
    private func windowRoom(metallic: Double, roughness: Double, uniformSky: Float? = nil, fullSky: Bool = true, paneDepth: Double = 2.02) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        scene.calibratedLighting = true
        let image: PolyCore.ImageResource
        if let uniformSky {
            image = try sky(sun: 1, degrees: 10, level: uniformSky)
            let decoded = try HDRILoader.decodeRadianceHDR(data: image.encodedBytes)
            XCTAssertTrue(decoded.float32RGBA.enumerated().allSatisfy { $0.offset % 4 == 3 || $0.element == uniformSky })
        } else {
            image = try sky(sun: 0, degrees: 10, level: 0.4)
        }
        scene.images[image.id] = image
        scene.environment = EnvironmentSettings(ambientIntensity: 1, hdriImageID: image.id, fullSkyLight: fullSky)
        let root = scene.rootCollectionID
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0, 0, 1], target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 0.5))))
        scene.renderSettings.activeCameraID = camera.id
        let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.45, 0.45, 0.45, 1], metallicFactor: metallic, roughnessFactor: roughness)
        let black = MaterialResource(name: "Dark", baseColorFactor: [0, 0, 0, 1], metallicFactor: 0, roughnessFactor: 1)
        var glass = MaterialResource(name: "Window", baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0.02)
        glass.transmissionFactor = 1
        var objects = [camera]
        func box(_ size: SIMD3<Double>, _ place: SIMD3<Double>, _ surface: MaterialResource) {
            let shape = MeshHandle.cube(size: size)
            scene.meshes[shape.meshID] = shape
            scene.materials[surface.id] = surface
            objects.append(SceneObject(name: surface.name, collectionID: root, transform: Transform(translation: place),
                                      kind: .mesh(.init(meshID: shape.meshID, materialSlots: [surface.id]))))
        }
        box([2, 2, 0.1], [0, 0, -0.05], chalk)
        for sign: Double in [-1, 1] {
            box([2, 0.1, 2], [0, 1.05 * sign, 1], black)
            box([0.1, 2, 2], [1.05 * sign, 0, 1], black)
            box([0.7, 2, 0.04], [0.65 * sign, 0, 2.02], black)
            box([0.6, 0.7, 0.04], [0, 0.65 * sign, 2.02], black)
        }
        box([0.6, 0.6, 0.01], [0, 0, paneDepth], glass)
        scene.objects = Dictionary(uniqueKeysWithValues: objects.map { ($0.id, $0) })
        scene.objectOrder = objects.map(\.id)
        scene.collections[root]?.objectIDs = objects.map(\.id)
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    func testGlossThroughGlassKeepsEnergyAndLowersGrain() throws {
        let scene = try windowRoom(metallic: 1, roughness: 0.65)
        // Compare the same view and filter. The unassisted distribution hits
        // the pane rarely, so check the mean separately from high-frequency noise.
        func measure(_ useWindow: Bool) throws -> (light: Double, grain: Double) {
            let start = Date()
            let picture = try renderInBlocks(scene, aims: useWindow, samples: 64)
            let pixels = picture.map { $0.sum() / 3 }
            var differences = 0.0
            for i in pixels.indices where i % 48 > 0 {
                let step = pixels[i] - pixels[i - 1]
                differences += step * step
            }
            let light = mean(picture[...]), grain = sqrt(differences / (2 * 47 * 48))
            print("GLOSS_WINDOW aimed=\(useWindow) mean=\(light) grain=\(grain) seconds=\(Date().timeIntervalSince(start))")
            return (light, grain)
        }
        let reference = try measure(false), window = try measure(true)
        XCTAssertGreaterThan(reference.light, 0.001)
        XCTAssertEqual(window.light, reference.light, accuracy: reference.light * 0.08)
        // Compare to unfiltered Cycles at 768 samples (see PARITY_TRANSPORT).
        // The original 50/50 proposal produced ~0.00087 grain in this room.
        XCTAssertEqual(window.light, 0.00664636, accuracy: 0.00030)
        XCTAssertLessThan(window.grain, reference.grain * 0.28)
        if ProcessInfo.processInfo.environment["MACPOLY_WINDOW_BENCH"] == "1" { try benchmarkWindow(scene) }
        if let path = ProcessInfo.processInfo.environment["MACPOLY_WINDOW_CAPTURE"] {
            try captureWindow(to: URL(fileURLWithPath: path))
        }
    }

    /// Keep the historical comparison above. This separate room matches the
    /// Cycles camera response and uses a sky exactly representable in RGBE.
    private func captureWindow(to url: URL) throws {
        let light: Float = 204.0 / 512.0
        let room = try windowRoom(metallic: 1, roughness: 0.65, uniformSky: light)
        let side = 48
        var rows = [[String: Any]]()
        for (aimed, spp) in [(false, 64), (true, 64), (true, 768)] {
            for i in 0..<3 {
                let start = (spp == 64 ? 0 : 192) + i * spp
                let pixels = try renderInBlocks(room, aims: aimed, samples: spp, side: side, start: start)
                rows.append(["aimed": aimed, "spp": spp, "start": start, "pixels": pixels.map { $0.sum() / 3 }])
            }
        }
        let report: [String: Any] = ["sky": light, "side": side, "maxBounces": 4, "block": 16,
                                    "device": try XCTUnwrap(MTLCreateSystemDefaultDevice()).name, "rows": rows]
        try JSONSerialization.data(withJSONObject: report).write(to: url, options: .withoutOverwriting)
    }

    #if DEBUG
    func testWindowRoughnessAfterGlossyAndDiffuseBounces() throws {
        let settings = PathTracerSettings(samplesPerPixel: 4096, maxBounces: 4, enableDenoiser: false)
        let plan = PathTraceTilePlan(width: 48, height: 48)
        for metallic: Double in [1, 0] {
            let room = try windowRoom(metallic: metallic, roughness: 0.65, uniformSky: 204.0 / 512.0)
            // Restrict to paths from the wall directly to the pane. A dielectric
            // wall can give both diffuse and specular paths, a conductor only specular.
            let events = try CPUPathTracer().inspectGlass(packet: room, settings: settings, plan: plan,
                                                          x: 24, y: 24)
            let hits = events.filter { $0.bounce == 1 }
            XCTAssertFalse(hits.isEmpty)
            XCTAssertTrue(hits.allSatisfy { $0.material == 0.035 && $0.effective >= $0.material })
            let broadened = hits.filter { $0.effective > $0.material }.count
            print("GLOSS_WINDOW_CPU metallic=\(metallic) paneHits=\(hits.count) broadened=\(broadened)")
            if metallic == 1 {
                XCTAssertEqual(broadened, 0)
                checkParallelPane(events)
            } else {
                XCTAssertGreaterThan(broadened, 0)
            }
        }
    }

    private func checkParallelPane(_ events: [CPUPathTracer.GlassEvent]) {
        var count = 0
        for (entry, exit) in zip(events, events.dropFirst()) {
            guard entry.sample == exit.sample, entry.bounce == 1, exit.bounce == 2,
                  entry.transmitted, exit.transmitted, abs(entry.normal.z) > 0.9999,
                  abs(exit.normal.z) > 0.9999 else { continue }
            count += 1
            // For a smooth, untinted air/glass/air slab Snell refraction
            // reverses at exit. Radiance's two index-squared factors cancel.
            let n = 1.5, ci = Double(entry.incoming.z)
            let ct = sqrt(1 - (1 - ci * ci) / (n * n))
            XCTAssertEqual(Double(entry.outgoing.z), ct, accuracy: 1e-6)
            XCTAssertLessThan(simd_distance(entry.incoming, exit.outgoing), 1e-5)
            XCTAssertLessThan(simd_distance(entry.before, exit.after), 1e-5)
            // Selection probability carries Fresnel loss on this delta path.
            let s = (ci - n * ct) / (ci + n * ct)
            let p = (n * ci - ct) / (n * ci + ct)
            let reflection = (s * s + p * p) / 2
            XCTAssertEqual(Double(entry.reflectionProbability), reflection, accuracy: 1e-6)
            XCTAssertEqual(Double(exit.reflectionProbability), reflection, accuracy: 1e-6)
        }
        print("GLOSS_WINDOW_CPU parallelTransmissions=\(count)")
        XCTAssertGreaterThan(count, 0)
    }
    #endif

    func testPaneDensityAndSharpReflectionExclusion() {
        // 2 x 1 pane in the YZ plane, four units from the origin.
        let pane = WindowTarget(center: [4,0,0], x: [0,-2,0], y: [0,0,1], area: 2)
        func density(_ d: SIMD3<Float>) -> Float {
            pane.density(from: .zero, along: simd_normalize(d), sampledPane: false)
        }
        XCTAssertEqual(density([1,0,0]), 8, accuracy: 1e-5)
        XCTAssertEqual(density([4,0.75,0]), pow(16.5625, 1.5)/8, accuracy: 1e-5)
        XCTAssertEqual(density([4,1.1,0]), 0)
        XCTAssertEqual(density([4,0,0.6]), 0)
        XCTAssertEqual(density([-1,0,0]), 0)
        XCTAssertEqual(density([0,1,0]), 0)
        XCTAssertEqual(pane.glossShare(at: .zero, normal: [1,0,0], alpha: 0.04), 0)
        XCTAssertEqual(pane.glossShare(at: .zero, normal: [-1,0,0], alpha: 1), 0)
        XCTAssertEqual(pane.glossShare(at: pane.center, normal: [1,0,0], alpha: 1), 0)
    }

    #if DEBUG
    func testDistantWindowRaysReachBothFacesDespiteSmallWeights() throws {
        // At 100 m a 0.36 m² target has density ≥ 27,777 per steradian.
        // Weight per aimed ray falls below the ordinary termination cutoff.
        let room = try windowRoom(metallic: 1, roughness: 1, uniformSky: 204.0/512, paneDepth: 100)
        let settings = PathTracerSettings(samplesPerPixel: 256, maxBounces: 4, enableDenoiser: false)
        let events = try CPUPathTracer().inspectGlass(packet: room, settings: settings,
            plan: PathTraceTilePlan(width: 48, height: 48), x: 24, y: 24)
        let transmitted = events.filter { $0.bounce == 2 && $0.transmitted }
        XCTAssertGreaterThan(transmitted.count, 100)
        XCTAssertTrue(transmitted.allSatisfy { $0.after.x > 0 && $0.after.x < 1e-4 })
    }

    #endif

    func testCPUWindowProposalPreservesLightAndReducesGrain() throws {
        let plan = PathTraceTilePlan(width: 48, height: 48, tileSize: 48, cropY: 23, cropHeight: 2)
        let settings = PathTracerSettings(samplesPerPixel: 256, maxBounces: 4, enableDenoiser: false)
        func measure(_ fullSky: Bool) throws -> (mean: Double, grain: Double) {
            let room = try windowRoom(metallic: 1, roughness: 0.65, uniformSky: 204.0/512, fullSky: fullSky)
            let target = try XCTUnwrap(WindowTarget.largest(in: room, forRender: true, cameraRelative: false))
            XCTAssertEqual(target.center.z, 2.02, accuracy: 1e-5)
            var pixels = [Double]()
            try CPUPathTracer().renderTiles(packet: room, settings: settings, plan: plan) { tile in
                pixels += tile.beauty.map { Double($0.x) }
            }
            XCTAssertEqual(pixels.count, 96)
            let mean = pixels.reduce(0,+) / Double(pixels.count)
            var squared = 0.0
            for i in pixels.indices where i % 48 != 0 {
                let delta = pixels[i] - pixels[i-1]
                squared += delta * delta
            }
            return (mean, sqrt(squared / 188))
        }
        let plain = try measure(false), aimed = try measure(true)
        XCTAssertEqual(aimed.mean, plain.mean, accuracy: plain.mean * 0.08)
        XCTAssertLessThan(aimed.grain, plain.grain * 0.28)
    }

    /// An opt-in timing run. Only entire 48 x 48 passes finished before the
    /// deadline count. Both versions use the same first sample and two rows
    /// in flight. Record the next pass too so the verifier can check the cutoff.
    private func timedWindow(_ room: RenderPacket, output: URL) throws {
        let env = ProcessInfo.processInfo.environment
        let budget = try XCTUnwrap(Double(env["MACPOLY_WINDOW_SECONDS"] ?? "10"))
        let start = try XCTUnwrap(Int(env["MACPOLY_WINDOW_START"] ?? "0"))
        guard budget.isFinite, budget > 0, budget <= 600, (0...1_000_000).contains(start) else {
            return XCTFail("Invalid CPU window trial settings")
        }
        let tracer = CPUPathTracer(), side = 48, batch = 8
        let settings = PathTracerSettings(samplesPerPixel: batch, maxBounces: 4, enableDenoiser: false)
        func draw(_ first: Int) throws -> [Float] {
            var pixels = [Float]()
            pixels.reserveCapacity(side * side)
            for y in stride(from: 0, to: side, by: 2) {
                let plan = PathTraceTilePlan(width: side, height: side, tileSize: side,
                                             cropY: y, cropHeight: 2, sampleStart: first)
                try tracer.renderTiles(packet: room, settings: settings, plan: plan) { tile in
                    pixels.append(contentsOf: tile.beauty.map { ($0.x + $0.y + $0.z) / 3 })
                }
            }
            return pixels
        }
        _ = try draw(start)
        var frames = [[Float]](), ends = [Double]()
        let clock = ProcessInfo.processInfo
        let begin = clock.systemUptime
        repeat {
            frames.append(try draw(start + frames.count * batch))
            ends.append(clock.systemUptime - begin)
        } while ends.last! <= budget
        XCTAssertGreaterThan(frames.count, 1)
        XCTAssertTrue(frames.allSatisfy { $0.count == side * side && $0.allSatisfy { $0.isFinite && $0 >= 0 } })
        let result: [String: Any] = ["seconds": budget, "start": start, "batch": batch,
                                     "ends": ends, "frames": frames, "side": side]
        try JSONSerialization.data(withJSONObject: result).write(to: output, options: .withoutOverwriting)
    }

    /// CPU reference with the glossy window proposal. The CPU integrator
    /// always evaluates the full sample count, so no 16-sample blocks are needed.
    func testGlossThroughGlassCPUReference() throws {
        guard let path = ProcessInfo.processInfo.environment["MACPOLY_WINDOW_CPU_CAPTURE"] else {
            throw XCTSkip("Set MACPOLY_WINDOW_CPU_CAPTURE to save the six CPU reference frames.")
        }
        let light: Float = 204.0 / 512.0
        let room = try windowRoom(metallic: 1, roughness: 0.65, uniformSky: light)
        if ProcessInfo.processInfo.environment["MACPOLY_WINDOW_SECONDS"] != nil {
            return try timedWindow(room, output: URL(fileURLWithPath: path))
        }
        let tracer = CPUPathTracer(), side = 48
        var rows = [[String: Any]]()
        for spp in [64, 768] {
            let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 4, enableDenoiser: false)
            for i in 0..<3 {
                let start = (spp == 64 ? 0 : 192) + i * spp
                var pixels = [Double]()
                // The CPU tracer runs one worker per row. Limit this long capture to two.
                for y in stride(from: 0, to: side, by: 2) {
                    let plan = PathTraceTilePlan(width: side, height: side, tileSize: side,
                                                 cropY: y, cropHeight: 2, sampleStart: start)
                    try tracer.renderTiles(packet: room, settings: settings, plan: plan) { tile in
                        pixels += tile.beauty.map { (Double($0.x) + Double($0.y) + Double($0.z)) / 3 }
                    }
                }
                XCTAssertEqual(pixels.count, side * side)
                let mean = pixels.reduce(0, +) / Double(pixels.count)
                print("GLOSS_WINDOW_CPU spp=\(spp) start=\(start) mean=\(mean)")
                rows.append(["aimed": true, "spp": spp, "start": start, "pixels": pixels])
            }
        }
        let report: [String: Any] = ["sky": light, "side": side, "maxBounces": 4,
                                    "device": "MacPoly CPU", "windowProposal": true, "calibrated": room.calibratedLighting,
                                    "denoise": false, "adaptive": false, "rows": rows]
        try JSONSerialization.data(withJSONObject: report).write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
    }

    /// Optional warm render comparison with Scripts/Parity/window_gloss_blender.py.
    private func benchmarkWindow(_ scene: RenderPacket) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let tracer = try MetalPathTracer(device: device)
        // Keep blocks small to avoid biasing the comparison with early stopping.
        func run(side: Int, blocks: Int, start: Int) throws -> Double {
            let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 4, enableDenoiser: false)
            var pixels = [Double](repeating: 0, count: side * side)
            let begin = ProcessInfo.processInfo.systemUptime
            for b in 0..<blocks {
                let plan = PathTraceTilePlan(width: side, height: side, tileSize: side, sampleStart: start + b * 16, calibrated: false)
                _ = try tracer.renderTiles(packet: scene, settings: settings, plan: plan) { tile in
                    for (i, color) in tile.beauty.enumerated() {
                        pixels[i] += Double(color.x + color.y + color.z) / Double(3 * blocks)
                    }
                }
            }
            let seconds = ProcessInfo.processInfo.systemUptime - begin
            let light = pixels.reduce(0, +) / Double(pixels.count)
            var total = 0.0
            for i in pixels.indices where i % side != 0 {
                let delta = pixels[i] - pixels[i - 1]
                total += delta * delta
            }
            let grain = sqrt(total / Double(2 * side * (side - 1)))
            print("WINDOW_BENCH device=\(device.name) size=\(side) spp=\(blocks * 16) start=\(start) seconds=\(seconds) mean=\(light) grain=\(grain)")
            return seconds
        }
        _ = try run(side: 48, blocks: 1, start: 0)
        for i in 0..<3 { _ = try run(side: 48, blocks: 4, start: i * 64) }
        var blocks = 2
        for _ in 0..<3 {
            let elapsed = try run(side: 256, blocks: blocks, start: 0)
            if abs(1 - elapsed) < 0.05 { break }
            blocks = min(256, max(1, Int((Double(blocks) / max(elapsed, 0.001)).rounded())))
        }
        for i in 0..<3 { _ = try run(side: 256, blocks: blocks, start: i * 16 * blocks) }
    }

    func testWindowProposalReducesNoiseWithoutAddingLight() throws {
        let packet = try windowRoom(metallic: 0, roughness: 1)
        let chance = try renderInBlocks(packet, aims: false, samples: 64)
        let aimed = try renderInBlocks(packet, aims: true, samples: 64)
        let target = mean(chance[...])
        XCTAssertGreaterThan(target, 0.0001)
        XCTAssertEqual(mean(aimed[...]), target, accuracy: target * 0.10)
        func error(_ colors: [SIMD3<Double>]) -> Double {
            colors.reduce(0) { $0 + pow($1.sum() / 3 - target, 2) }
        }
        XCTAssertLessThan(error(aimed), 0.5 * error(chance))
    }
}
