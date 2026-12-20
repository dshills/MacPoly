import Metal
import PolyCore
import PolyMetal
import XCTest

final class CompositeDenoiseTests: XCTestCase {
    private let canvas = CompositeCanvas(width: 39, height: 23)
    private var count: Int { canvas.width * canvas.height }

    // Independent material and normal edges cross at (18,11), with a
    // transparent strip and a partial-coverage strip at the left edge.
    private func fixture(noise: Float = 0.08) -> LinearFilm {
        var film = LinearFilm(width: canvas.width, height: canvas.height)
        var beauty = [SIMD4<Float>](), albedo = beauty, normal = beauty
        for i in 0..<count {
            let x = i % canvas.width, y = i / canvas.width
            let alpha: Float = x < 2 ? 0 : (x < 6 ? 0.375 : 1)
            let delta = i.isMultiple(of: 2) ? noise : -noise
            let r: Float = x < 18 ? 2 : 2.25
            let g: Float = y < 11 ? 6 : 6.25
            beauty.append(SIMD4(r + delta, g - delta, -0.2, 1) * alpha)
            albedo.append(x < 18 ? [1,0,0,1] : [0,1,0,1])
            normal.append(y < 11 ? [0,0,2,1] : [0,-1,0,1])
        }
        film.setRGBA("ViewLayer.Combined", beauty)
        film.setRGB("ViewLayer.Albedo", albedo)
        film.setXYZ("ViewLayer.Normal", normal)
        return film
    }

    private func plane(_ film: LinearFilm, _ key: String) throws -> [Float] {
        let channel = try XCTUnwrap(film.channels["ViewLayer.Combined." + key])
        guard case .float(let values) = channel else { throw CompositeError("Expected a float channel.") }
        return values
    }

    private func render(_ graph: CompositeGraph, _ film: LinearFilm, _ processor: CompositeProcessor,
                        _ size: Int = 256, _ region: FilmRegion? = nil) throws -> LinearFilm {
        let result = try processor.render(graph: graph, frame: 0, inputs: [.init("Render"): film],
                                          tileSize: size, region: region)
        XCTAssertEqual(result["Beauty"], result["Preview"])
        XCTAssertFalse(processor.statistics.fullFrame)
        return try XCTUnwrap(result["Beauty"])
    }

    func testNoiseReductionSignedHDRAndExactCoverage() throws {
        let graph = CompositeGraph.denoising(canvas: canvas, guidance: .both)
        let film = fixture(), cpu = CompositeProcessor(cacheBytes: 0)
        let clean = try render(graph, film, cpu, 7)
        let alpha = try plane(clean, "A")
        XCTAssertEqual(alpha, try plane(film, "A"))
        let truth = fixture(noise: 0)
        for name in ["R", "G", "B"] {
            let target = try plane(truth, name)
            let result = try plane(clean, name)
            var squared: Float = 0
            for i in 0..<count {
                if alpha[i] == 0 { XCTAssertEqual(result[i], 0) }
                let error = result[i] - target[i]
                squared += error * error
            }
            let rms = sqrt(squared / Float(count))
            XCTAssertLessThan(rms, name == "B" ? 0.00001 : 0.02)
        }
        var bypass = graph
        bypass.nodes[1].operation = .denoise(radius: 8, strength: 0, guidance: .both)
        let identity = try render(bypass, film, cpu)
        for name in ["R", "G", "B", "A"] {
            XCTAssertEqual(try plane(identity, name), try plane(film, name))
        }
    }

    func testEachGuideProtectsItsEdgeAndInvalidatesTheCachedTile() throws {
        let cpu = CompositeProcessor()
        let source = fixture(noise: 0)
        let plain = try render(.denoising(canvas: canvas), source, cpu)
        for guidance in [CompositeGuidance.albedo, .normal] {
            let graph = CompositeGraph.denoising(canvas: canvas, guidance: guidance)
            let channel = guidance == .albedo ? "R" : "G"
            let edgeIndex = guidance == .albedo ? 17 : 10 * canvas.width + 25
            let truth = try plane(source, channel)[edgeIndex]
            let protected = try render(graph, source, cpu)
            XCTAssertEqual(try plane(protected, channel)[edgeIndex], truth, accuracy: 0.00001)
            XCTAssertGreaterThan(try abs(plane(plain, channel)[edgeIndex] - truth), 0.03)
            XCTAssertEqual(try render(graph, source, cpu), protected)
            XCTAssertEqual(cpu.statistics.renderedTiles, 0)
            var altered = source
            let constant = [SIMD4<Float>](repeating: .one, count: count)
            if guidance == .albedo { altered.setRGB("ViewLayer.Albedo", constant) }
            else { altered.setXYZ("ViewLayer.Normal", constant) }
            let updated = try render(graph, altered, cpu)
            XCTAssertEqual(try plane(updated, channel)[edgeIndex], try plane(plain, channel)[edgeIndex],
                           accuracy: 0.00001)
            XCTAssertTrue(cpu.statistics.computed.contains(graph.outputs[0].node))
            altered.channels[guidance == .albedo ? "ViewLayer.Albedo.B" : "ViewLayer.Normal.Z"] = nil
            XCTAssertThrowsError(try render(graph, altered, cpu))
            XCTAssertNoThrow(try render(.denoising(canvas: canvas), altered, cpu))
        }
    }

    private func compare(_ actual: LinearFilm, _ whole: LinearFilm, crop: FilmRegion? = nil,
                         tolerance: Float = 0, file: StaticString = #filePath, line: UInt = #line) throws {
        for channel in ["R", "G", "B", "A"] {
            let expected = try plane(whole, channel)
            let values = try plane(actual, channel)
            var worst: Float = 0
            for (i, sample) in values.enumerated() {
                let x = i % actual.width + (crop?.x ?? 0)
                let y = i / actual.width + (crop?.y ?? 0)
                let ref = expected[y * whole.width + x]
                let relative = abs(sample - ref) / max(1, abs(ref))
                guard relative.isFinite else { return XCTFail("Non-finite result", file: file, line: line) }
                worst = max(worst, relative)
            }
            XCTAssertLessThanOrEqual(worst, channel == "A" ? 0 : tolerance, file: file, line: line)
        }
    }

    private func checkPartitions(kernel: MetalCompositeKernel?) throws {
        let input = fixture()
        let processor = CompositeProcessor(cacheBytes: 0, kernel: kernel)
        // The center emitter must not contaminate adjacent translucent shadows.
        // A straight-alpha pixel can also carry arbitrary RGB at zero coverage.
        var hdr = LinearFilm(width: 4, height: 1, metadata: ["macpoly/alpha": "straight"])
        hdr.setRGBA("ViewLayer.Combined", [[1,0,0,0.5], [60000,0,0,1], [1,0,0,1], [8192,0,0,0]])
        let filter = CompositeGraph.denoising(canvas: .init(width: 4, height: 1))
        let clean = try render(filter, hdr, processor)
        XCTAssertEqual(try plane(clean, "A"), [0.5,1,1,0])
        XCTAssertEqual(try plane(clean, "R"), [0.5,60000,1,0])
        let region = FilmRegion(x: 9, y: 2, width: 23, height: 15)
        for mode in CompositeGuidance.allCases {
            var graph = CompositeGraph.denoising(canvas: canvas, guidance: mode)
            graph.nodes[1].operation = .denoise(radius: mode == .both ? 8 : 3, strength: 0.8, guidance: mode)
            let reference = try render(graph, input, CompositeProcessor(cacheBytes: 0))
            let whole = try render(graph, input, processor)
            try compare(whole, reference, tolerance: kernel == nil ? 0 : 0.0001)
            let tiled = try render(graph, input, processor, 7)
            if kernel != nil { XCTAssertEqual(processor.statistics.gpuTiles, 24) }
            try compare(tiled, whole)
            let preview = try render(graph, input, processor, 5, region)
            try compare(preview, whole, crop: region)
        }
        let operation = CompositeOperation.denoise(radius: 2, strength: 1, guidance: .both)
        let full = CompositeTile(region: .init(x: 0, y: 0, width: canvas.width, height: canvas.height),
                                 pixels: .init(repeating: .one, count: count))
        let truncated = CompositeTile(region: region, pixels: .init(repeating: .one, count: region.width * region.height))
        let backend: any CompositeKernel = kernel ?? CompositeCPUKernel()
        for index in 0..<3 {
            var inputs = [full, full, full]
            inputs[index] = truncated
            XCTAssertThrowsError(try backend.process(operation: operation, inputs: inputs, region: region,
                                                       canvas: canvas, frame: 0))
        }
    }

    func testIsolatedBrightSamplesAndConnectedHighlights() throws {
        var image = fixture(noise: 0)
        let isolated = 7 * canvas.width + 7
        let detail = 7 * canvas.width + 13
        let boundary = 7 * canvas.width + 17
        let chan = "ViewLayer.Combined.R"
        guard case .float(var red) = image.channels[chan] else { return XCTFail("Missing red") }
        for i in [isolated, detail, detail+1, boundary] { red[i] = 80 }
        image.channels[chan] = .float(red)
        let standard = CompositeGraph.denoising(canvas:canvas, guidance:.both)
        let cpu = CompositeProcessor(cacheBytes:0)
        XCTAssertEqual(try plane(render(standard, image, cpu), "R")[isolated], 80)
        let graph = CompositeGraph.denoising(canvas:canvas, guidance:.suppressOutliers)
        let output = try render(graph, image, cpu, 7)
        let planeR = try plane(output, "R")
        XCTAssertEqual(planeR[isolated], 2, accuracy:1e-5)
        for i in [detail, detail+1, boundary] { XCTAssertEqual(planeR[i], 80, accuracy:1e-5) }
        XCTAssertEqual(try plane(output,"A"),try plane(image,"A"))
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let kernel = try MetalCompositeKernel(device:device)
        let gpu = try render(graph,image,CompositeProcessor(cacheBytes:0,kernel:kernel),7)
        try compare(gpu,output,tolerance:0.0001)
        XCTAssertEqual(kernel.statistics.fallbacks,0)
    }

    func testCPUPartitionAndCropSeams() throws { try checkPartitions(kernel: nil) }

    func testMetalDispatchAndSeamsAgainstCPURender() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable.") }
        let kernel = try MetalCompositeKernel(device: device)
        try checkPartitions(kernel: kernel)
        XCTAssertEqual(kernel.statistics.operations, 1 + CompositeGuidance.allCases.count * (1 + 24 + 15))
        XCTAssertEqual(kernel.statistics.fallbacks, 0)
    }
}
