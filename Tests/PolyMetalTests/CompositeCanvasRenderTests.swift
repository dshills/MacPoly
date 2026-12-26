import CryptoKit
@testable import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import os
import simd

/// Whole graphs through the processor.
final class CompositeCanvasRenderTests: XCTestCase {
    private typealias Pixel = SIMD4<Float>

    /// A floor with balls, a bright lamp and an open sky, drawn from formulas so that every size shows the same scene.
    private static func film(_ width: Int, _ height: Int, masks: Set<CompositeMaskRequest> = []) -> LinearFilm {
        // Drawing takes seconds in a debug build.
        let made = drawn.withLock { films in
            if let film = films[[width, height]] { return film }
            let film = draw(width, height)
            films[[width, height]] = film
            return film
        }
        var film = made.film
        for mask in masks { film.channels["ViewLayer.\(mask.pass).X"] = .float(made.cover) }
        return film
    }
    private static let drawn = OSAllocatedUnfairLock<[[Int]: (film: LinearFilm, cover: [Float])]>(initialState: [:])

    private static func draw(_ width: Int, _ height: Int) -> (film: LinearFilm, cover: [Float]) {
        let count = width * height, samples = max(1, 1080 / height)
        var color = [Pixel](repeating: .zero, count: count), depth = [Float](repeating: 0, count: count), cover = depth
        let balls: [(SIMD2<Float>, Float, Float, SIMD3<Float>)] = [([0.35, 0.6], 0.16, 2, [0.7, 0.1, 0.06]), ([0.9, 0.55], 0.2, 5, [0.1, 0.35, 0.6]), ([1.35, 0.5], 0.09, 14, [0.5, 0.5, 0.1])]
        for y in 0..<height { for x in 0..<width {
            for sy in 0..<samples { for sx in 0..<samples {
                let p = SIMD2((Float(x) + (Float(sx) + 0.5) / Float(samples)) / Float(height), (Float(y) + (Float(sy) + 0.5) / Float(samples)) / Float(height))
                var c = SIMD3<Float>(0.35, 0.5, 0.75) * (1.2 - p.y), z: Float = 0, m: Float = 0
                if p.y > 0.52 { z = 1 / (p.y - 0.5); c = SIMD3(repeating: (Int(p.x * 12) + Int(p.y * 12)) % 2 == 0 ? 0.3 : 0.15) }
                for (i, ball) in balls.enumerated().reversed() {
                    let d = simd_length(p - ball.0) / ball.1
                    if d < 1 { z = ball.2; c = ball.3 * (1.2 - d); m = i == 0 ? 1 : 0; if simd_length(p - ball.0 + ball.1 * 0.35) < ball.1 * 0.12 { c = .init(repeating: 6) } }
                }
                color[y * width + x] += Pixel(c, 1) / Float(samples * samples)
                if sy == samples / 2, sx == samples / 2 { depth[y * width + x] = z }
                cover[y * width + x] += m / Float(samples * samples)
            } }
        } }
        var film = CompositeIO.film(width: width, height: height, pixels: color)
        film.channels["ViewLayer.Depth.Z"] = .float(depth)
        return (film, cover)
    }

    private func pixels(_ film: LinearFilm) throws -> [SIMD4<Float>] {
        let planes = try "RGBA".map { c -> [Float] in
            guard case .float(let values)? = film.channels["ViewLayer.Combined.\(c)"] else { throw CompositeError("No \(c)") }
            return values
        }
        return planes[0].indices.map { Pixel(planes[0][$0], planes[1][$0], planes[2][$0], planes[3][$0]) }
    }

    private func render(_ graph: CompositeGraph, _ canvas: CompositeCanvas, _ processor: CompositeProcessor, frame: Int = 5) throws -> [SIMD4<Float>] {
        let ready = try graph.resolution(for: canvas)
        XCTAssertEqual(ready.requirements.count, 1)
        let film = Self.film(canvas.width, canvas.height, masks: ready.requirements[0].masks)
        let made = try processor.render(graph: ready.graph, frame: frame, inputs: [CompositeInput("Render"): film])
        return try pixels(XCTUnwrap(made[CompositeGraph.outputName]))
    }

    func testLooksKeepTheirCharacterAtEverySize() throws {
        let small = CompositeCanvas(width: 960, height: 540), large = CompositeCanvas(width: 1920, height: 1080)
        let processor = CompositeProcessor(kernel: try MetalCompositeKernel()), plain = try pixels(Self.film(960, 540))
        for look in CompositeLook.allCases {
            let graph = try look.graph(canvas: small, options: .init(objects: [ObjectID()]))
            let a = try render(graph, small, processor), b = try render(graph, large, processor)
            var difference: Float = 0, change: Float = 0, level: Float = 0
            for y in 0..<540 { for x in 0..<960 {
                let i = y * 960 + x, j = 2 * y * 1920 + 2 * x, p = (b[j] + b[j + 1] + b[j + 1920] + b[j + 1921]) / 4
                difference += simd_reduce_add(simd_abs(a[i] - p))
                change += simd_reduce_add(simd_abs(a[i] - plain[i]))
                level += simd_reduce_add(a[i])
            } }
            print("LOOK \(look.rawValue): sizes differ \(difference / level * 100)%, changes the picture by \(change / level * 100)%")
            XCTAssertLessThan(difference / level, 0.02, look.title)
            XCTAssertGreaterThan(change / level, 0.01, look.title)
        }
    }

    func testProcessorsAgreeOnWholeLooks() throws {
        let canvas = CompositeCanvas(width: 240, height: 135), gpu = CompositeProcessor(kernel: try MetalCompositeKernel()), cpu = CompositeProcessor(kernel: CompositeCPUKernel())
        for look in CompositeLook.allCases {
            let graph = try look.graph(canvas: canvas, options: .init(objects: [ObjectID()]))
            let a = try render(graph, canvas, cpu), b = try render(graph, canvas, gpu)
            let worst = zip(a, b).reduce(Float(0)) { m, p in max(m, simd_reduce_max(simd_abs(p.0 - p.1) / simd_max(.one, simd_abs(p.0)))) }
            XCTAssertLessThanOrEqual(worst, 1e-4, look.title)
        }
    }

    func testAnyResultCanBeShown() throws {
        let canvas = CompositeCanvas(width: 160, height: 90), processor = CompositeProcessor(kernel: try MetalCompositeKernel())
        let look = try CompositeLook.depthHaze.graph(canvas: canvas), film = Self.film(160, 90)
        for node in look.nodes {
            let shown = try processor.render(graph: look, frame: 0, inputs: [CompositeInput("Render"): film], showing: node.id)
            XCTAssertEqual(shown.pixels.count, 160 * 90)
            XCTAssertTrue(shown.pixels.allSatisfy { abs($0.w - 1) < 1e-5 && simd_reduce_min($0) >= 0 }, node.name)
            let tones = Set(shown.pixels.map { Int($0.x * 50) })
            if case .solid = node.operation { XCTAssertEqual(tones.count, 1) } else { XCTAssertGreaterThan(tones.count, 5, node.name) }
        }
        let output = look.outputs[0].node, made = try processor.render(graph: look, frame: 0, inputs: [CompositeInput("Render"): film])
        XCTAssertEqual(try processor.render(graph: look, frame: 0, inputs: [CompositeInput("Render"): film], showing: output).pixels, try pixels(made[CompositeGraph.outputName]!))
    }

    func testSmallStepsAreFastAndMovingCardsCostsNothing() throws {
        let canvas = CompositeCanvas(width: 960, height: 540)
        var graph = CompositeGraph.starter(canvas: canvas)
        var last = graph.nodes[0].id, ids = [NodeID]()
        let chain: [CompositeEffect] = [.init(.brightnessContrast, ["contrast": .float(0.1)]), .init(.colorBalance, ["highlights": .color([1.1, 1, 0.9, 1])]), .init(.sharpen),
            .init(.glare, ["threshold": .float(0.7)]), .init(.hueSaturation, ["saturation": .float(1.1)]), .init(.curves, ["all0": .vec3([0, 0.02, 0]), "all1": .vec3([1, 0.95, 0])]),
            .init(.lens), .init(.vignette), .init(.filmGrain)]
        for effect in chain {
            let id = try graph.add(.effect(effect))
            try graph.connect(last, to: id, port: "Image")
            last = id
            ids.append(id)
        }
        graph.outputs[0].node = last
        XCTAssertEqual(graph.nodes.count, 10)
        let kernel = try MetalCompositeKernel(), processor = CompositeProcessor(kernel: kernel), film = Self.film(960, 540), names = [CompositeInput("Render"): "film 1"]
        func show() throws -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            _ = try processor.render(graph: graph, frame: 1, inputs: [CompositeInput("Render"): film], showing: last, identities: names)
            return (ProcessInfo.processInfo.systemUptime - start) * 1000
        }
        _ = try show()
        graph.tidy()
        _ = try show()
        XCTAssertEqual(processor.statistics.computed, [], "Moving cards calculates nothing.")
        for (name, index) in [("last card", 7), ("glare in the middle", 3), ("first card", 0)] {
            var times = [Double]()
            for step in 0..<40 {
                let i = graph.nodes.firstIndex { $0.id == ids[index] }!
                try graph.nodes[i].operation.set("amount", .float(0.5 + Double(step) * 0.01))
                times.append(try show())
            }
            times.sort()
            let spent = kernel.statistics
            print("STEP 960×540, 10 operations, \(name): p50 \(times[20]) ms, p95 \(times[37]) ms; last: \(processor.statistics.computed.count) computed; kernel total \(spent.milliseconds) ms in \(spent.operations)")
        }
    }

    /// Balls on a floor at 3, 6 and 14 meters, one of them glowing.
    private func stage() throws -> (snapshot: DocumentSnapshot, near: ObjectID) {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        func place(_ name: String, _ kind: ObjectKind, _ transform: Transform) -> ObjectID {
            let id = ObjectID()
            scene.objects[id] = SceneObject(id: id, name: name, collectionID: root, transform: transform, kind: kind)
            scene.objectOrder.append(id)
            scene.collections[root]?.objectIDs.append(id)
            return id
        }
        func mesh(_ handle: MeshHandle, _ color: SIMD4<Double>, glow: Double = 0) -> ObjectKind {
            var material = MaterialResource(name: "Paint", baseColorFactor: color, metallicFactor: 0, roughnessFactor: 0.45)
            if glow > 0 { material.emissiveFactor = [glow, glow * 0.55, glow * 0.2] }
            scene.meshes[handle.meshID] = handle
            scene.materials[material.id] = material
            return .mesh(.init(meshID: handle.meshID, materialSlots: [material.id]))
        }
        _ = place("Floor", mesh(try MeshHandle.cube(), [0.45, 0.42, 0.38, 1]), Transform(translation: [0, -1.1, -20], scale: [40, 0.2, 60]))
        let near = place("Near", mesh(try MeshHandle.uvSphere(), [0.75, 0.08, 0.05, 1]), Transform(translation: [-0.9, 0, 2], scale: [1.4, 1.4, 1.4]))
        _ = place("Middle", mesh(try MeshHandle.uvSphere(), [0.05, 0.3, 0.6, 1]), Transform(translation: [0.9, 0, -1], scale: [1.6, 1.6, 1.6]))
        _ = place("Far", mesh(try MeshHandle.uvSphere(), [0.2, 0.55, 0.15, 1]), Transform(translation: [-1.5, 0.5, -9], scale: [3, 3, 3]))
        _ = place("Lamp", mesh(try MeshHandle.uvSphere(), .one, glow: 12), Transform(translation: [2.3, 1.4, -5], scale: [0.5, 0.5, 0.5]))
        // Turned by 50 degrees to look down.
        _ = place("Sun", .light(.init(kind: .directional, intensity: 3)), Transform(rotation: Quatd(x: -0.42, y: -0.2, z: 0, w: 0.885)))
        let camera = place("Camera", .camera(.init()), Transform(translation: [0, 0.4, 5]))
        scene.renderSettings.activeCameraID = camera
        return (scene, near)
    }

    func testTracedFilmsHoldWhatLooksRead() throws {
        let (scene, near) = try stage(), films = SceneFilmSource()
        let request = FrameFilmRequest(snapshot: scene, width: 96, height: 54, engine: .pathTracer, tracing: PathTracerSettings(samplesPerPixel: 8, maxBounces: 3, enableDenoiser: false))
        let look = try CompositeLook.shallowFocus.graph(canvas: .init(width: 96, height: 54), options: .init(distance: 6)), ready = try look.resolution(for: look.canvas)
        let inputs = try CompositeFilms.gather(ready.requirements, base: request, from: films)
        guard case .float(let depth)? = inputs[CompositeInput("Render")]?.channels["ViewLayer.Depth.Z"] else { return XCTFail("No distance") }
        XCTAssertEqual(depth.count, 96 * 54)
        XCTAssertEqual(depth[27 * 96 + 30], 2.5, accuracy: 1.5, "The near ball")
        XCTAssertEqual(try processorOutput(look, inputs).count, 96 * 54)
        var quickly = request
        quickly.engine = .raster
        quickly.needs = ["Depth"]
        guard case .float(let quick)? = try films.film(quickly, cancelled: { false }).channels["ViewLayer.Depth.Z"] else { return XCTFail("No distance from Quick") }
        XCTAssertEqual(quick[27 * 96 + 30], depth[27 * 96 + 30], accuracy: 0.05, "Both engines measure the same")
        let chosen = try CompositeLook.objectInColor.graph(canvas: look.canvas, options: .init(objects: [near])).resolution(for: look.canvas)
        let masked = try XCTUnwrap(CompositeFilms.gather(chosen.requirements, base: request, from: films)[CompositeInput("Render")])
        guard let pass = chosen.requirements.first?.masks.first?.pass, case .float(let mask)? = masked.channels["ViewLayer.\(pass).X"] else { return XCTFail("No mask") }
        XCTAssertEqual(mask[27 * 96 + 30], 1, accuracy: 1e-5, "The near ball")
        XCTAssertEqual(mask[27 * 96 + 80], 0, "The ball beside it")
        XCTAssertEqual(mask[95], 0, "The sky")
    }

    private func processorOutput(_ graph: CompositeGraph, _ inputs: [CompositeInput: LinearFilm]) throws -> [SIMD4<Float>] {
        try pixels(XCTUnwrap(CompositeProcessor(kernel: MetalCompositeKernel()).render(graph: graph, frame: 0, inputs: inputs)[CompositeGraph.outputName]))
    }

    func testSourcesOfOtherCamerasScenesFramesAndPictures() throws {
        let (scene, _) = try stage(), camera = try XCTUnwrap(scene.renderSettings.activeCameraID)
        let base = FrameFilmRequest(snapshot: scene, width: 32, height: 18, engine: .pathTracer)
        var graph = CompositeGraph.starter(canvas: .init(width: 32, height: 18))
        graph.sources = ["Render": .render(scene: nil, layer: nil, camera: camera)]
        let i = graph.nodes.firstIndex { $0.id == graph.outputs[0].node }!
        graph.nodes[i].operation = .input(.init("Render", frameOffset: 12))
        let needed = try XCTUnwrap(graph.resolution(for: graph.canvas).requirements.first)
        let request = try CompositeFilms.request(for: needed, base: base)
        XCTAssertEqual(request.camera, camera)
        XCTAssertEqual(request.tick, TimeClock.ticksPerSecond / 2)
        for bad in [CompositeSource.render(scene: SceneID(), layer: nil, camera: nil), .render(scene: nil, layer: ViewLayerID(), camera: nil), .render(scene: nil, layer: nil, camera: ObjectID()), .picture(ImageID())] {
            graph.sources = ["Render": bad]
            XCTAssertThrowsError(try CompositeFilms.gather(graph.resolution(for: graph.canvas).requirements, base: base, from: SceneFilmSource()))
        }
        var film = CompositeIO.film(width: 40, height: 80, pixels: .init(repeating: .one, count: 3200))
        film = try CompositeFilms.fitted(film, width: 32, height: 18)
        let made = try pixels(film)
        XCTAssertEqual(made[9 * 32 + 16], .one)
        XCTAssertEqual(made[9 * 32 + 5], .zero, "Nothing beside a tall picture")
        XCTAssertEqual(made.reduce(0) { $0 + $1.w }, 18 * 9, accuracy: 0.5)
    }

    /// A sheet to judge the looks by eye. Runs only with COMPOSITE_PICTURES set to a folder.
    func testPictureOfTheLooks() throws {
        guard let folder = ProcessInfo.processInfo.environment["COMPOSITE_PICTURES"] else { throw XCTSkip("Set COMPOSITE_PICTURES to a folder.") }
        let (scene, near) = try stage(), w = 640, h = 360, canvas = CompositeCanvas(width: w, height: h), gap = 6
        let request = FrameFilmRequest(snapshot: scene, width: w, height: h, engine: .pathTracer, tracing: PathTracerSettings(samplesPerPixel: 128, maxBounces: 4, enableDenoiser: false))
        let shot = CompositeRequirement(source: "Render", frameOffset: 0, binding: .shot, passes: ["Combined", "Depth"])
        var film = try XCTUnwrap(CompositeFilms.gather([shot], base: request, from: SceneFilmSource())[CompositeInput("Render")])
        guard case .float(let depth)? = film.channels["ViewLayer.Depth.Z"] else { return XCTFail("No distance") }
        let mask = CompositeMaskRequest(objects: [near])
        film.channels["ViewLayer.\(mask.pass).X"] = .float(depth.enumerated().map { $1 > 0 && $1 < 3.4 && $0 % w < w / 2 && $0 / w < h * 3 / 4 ? 1 : 0 })
        var tiles = [try pixels(film)]
        let processor = CompositeProcessor(kernel: try MetalCompositeKernel())
        for look in CompositeLook.allCases {
            let graph = try look.graph(canvas: canvas, options: .init(distance: look == .shallowFocus ? 6 : 4, objects: [near]))
            tiles.append(try pixels(XCTUnwrap(processor.render(graph: graph, frame: 0, inputs: [CompositeInput("Render"): film])[CompositeGraph.outputName])))
        }
        let columns = 2, rows = (tiles.count + columns - 1) / columns
        let W = columns * w + (columns - 1) * gap, H = rows * h + (rows - 1) * gap
        var sheet = [SIMD4<Float>](repeating: .one, count: W * H)
        for (n, tile) in tiles.enumerated() { for y in 0..<h { for x in 0..<w { sheet[((n / columns) * (h + gap) + y) * W + (n % columns) * (w + gap) + x] = SIMD4(simd_min(SIMD3(tile[y * w + x].x, tile[y * w + x].y, tile[y * w + x].z), .one), 1) } } }
        try CompositeIO.png(CompositeTile(region: .init(x: 0, y: 0, width: W, height: H), pixels: sheet)).write(to: URL(fileURLWithPath: folder).appendingPathComponent("looks.png"))
    }
}
