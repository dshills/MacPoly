import XCTest
import Metal
import PolyCore
import PolyMetal
import simd

final class MetalCompositeTests: XCTestCase {
    private let canvas = CompositeCanvas(width: 29, height: 17)
    private var full: FilmRegion { .init(x: 0,y: 0,width: canvas.width,height: canvas.height) }

    private func makeRenderer(_ broker: ResourceBroker = .shared) throws -> MetalCompositeKernel {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable.") }
        return try MetalCompositeKernel(device: device, resourceBroker: broker)
    }

    private func image(_ body: (Int,Int) -> SIMD4<Float>) -> CompositeTile {
        let values = (0..<(canvas.width * canvas.height)).map { body($0 % canvas.width, $0 / canvas.width) }
        return CompositeTile(region: full, pixels: values)
    }

    private func crop(_ image: CompositeTile, _ region: FilmRegion) -> CompositeTile {
        var result = [SIMD4<Float>]()
        for y in region.y..<(region.y + region.height) {
            let start = y * canvas.width + region.x
            result.append(contentsOf: image.pixels[start..<(start + region.width)])
        }
        return CompositeTile(region: region,pixels: result)
    }

    private func compare(_ results: [SIMD4<Float>], _ expected: [SIMD4<Float>],
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(results.count,expected.count,file: file,line: line)
        var worst: Float = 0
        for (result,reference) in zip(results,expected) {
            for i in 0..<4 {
                let norm: Float = (0...1).contains(reference[i]) ? 1 : abs(reference[i])
                let error = abs(result[i] - reference[i]) / norm
                guard error.isFinite else { return XCTFail("Nonfinite output",file: file,line: line) }
                worst = max(worst,error)
            }
        }
        XCTAssertLessThanOrEqual(worst,0.0001,file: file,line: line)
    }

    func testOddRegionHDRDepthAndMask() throws {
        let broker = ResourceBroker()
        let kernel = try makeRenderer(broker)
        let output = FilmRegion(x: 7,y: 3,width: 19,height: 13)
        let a = image { x,y in [Float(x) * 4, Float(y), -0.3, 0.75] }
        let b = image { _,_ in [0.2,0.3,0.4,0.5] }
        let za = image { x,_ in SIMD4(repeating: Float(x)) }
        let zb = image { _,y in SIMD4(repeating: Float(y)) }
        let mixed = try XCTUnwrap(kernel.process(operation: .depthCombine,
            inputs: [a,crop(za,output),crop(b,output),zb], region: output,canvas: canvas,frame: 0))
        let expected = image { x,y in
            let i = y * self.canvas.width + x
            return x <= y ? a.pixels[i] + b.pixels[i] * 0.25 : b.pixels[i] + a.pixels[i] * 0.5
        }
        compare(mixed,crop(expected,output).pixels)
        let ellipse = try XCTUnwrap(kernel.process(operation: .ellipse(center: [3,5], radii: [8,7],
            feather: 0.4, velocity: [1.5,0.5]), inputs: [], region: output, canvas: canvas, frame: 6))
        let mask = image { x,y in
            let dx = (Float(x) + 0.5 - 12) / 8
            let dy = (Float(y) + 0.5 - 8) / 7
            return SIMD4(repeating: min(1,max(0,(1 - sqrt(dx * dx + dy * dy)) / 0.4)))
        }
        compare(ellipse,crop(mask,output).pixels)
        let result = try XCTUnwrap(kernel.process(operation: .mask, inputs: [
            CompositeTile(region: output,pixels: mixed),CompositeTile(region: output,pixels: ellipse)],
            region: output, canvas: canvas, frame: 6))
        compare(result, zip(crop(expected,output).pixels,crop(mask,output).pixels).map { $0 * $1 })
        XCTAssertEqual(kernel.statistics.operations,3)
        XCTAssertEqual(broker.snapshot.activeLeases,0)
    }

    func testSeparableBlurWithHalosAgainstScalarReference() throws {
        let kernel = try makeRenderer()
        let input = image { x,y in [Float(x*y),Float(x-y),Float(x*x),0.5] }
        for edge in [CompositeEdge.clamp,.transparent] {
            var expected = [SIMD4<Float>]()
            for y in 0..<canvas.height {
                for x in 0..<canvas.width {
                    var value = SIMD4<Float>.zero
                    for j in (y-3)...(y+3) {
                        for i in (x-3)...(x+3) {
                            let u = min(canvas.width-1,max(0,i)), v = min(canvas.height-1,max(0,j))
                            if edge == .clamp || (u == i && v == j) { value += input.pixels[v * canvas.width + u] }
                        }
                    }
                    expected.append(value / 49)
                }
            }
            let operation = CompositeOperation.blur(radius: 3, edge: edge)
            let whole = try XCTUnwrap(kernel.process(operation: operation, inputs: [input],
                region: full,canvas: canvas, frame: 0))
            compare(whole,expected)
            let tile = FilmRegion(x: 16,y: 8,width: 13,height: 9)
            let halo = FilmRegion(x: 13,y: 5,width: 16,height: 12)
            let partial = try XCTUnwrap(kernel.process(operation: operation, inputs: [crop(input,halo)],
                region: tile, canvas: canvas, frame: 0))
            compare(partial,crop(CompositeTile(region: full,pixels: expected),tile).pixels)
            XCTAssertThrowsError(try kernel.process(operation: operation, inputs: [crop(input,tile)],
                                                    region: tile, canvas: canvas,frame: 0))
        }
        XCTAssertEqual(kernel.statistics.dispatches,8)
    }

    func testMatteBitsZeroAlphaAndResourceRefusal() throws {
        let renderer = try makeRenderer()
        let raw = image { x,_ in SIMD4(repeating: Float(bitPattern: x % 2 == 0 ? 7 : 0x7fc00033)) }
        for id: UInt32 in [7,0x7fc00033] {
            let matte = try XCTUnwrap(renderer.process(operation: .matte(id: id),inputs: [raw],
                region: full, canvas: canvas,frame: 0))
            compare(matte,raw.pixels.map { SIMD4(repeating: $0.x.bitPattern == id ? 1 : 0) })
        }
        let transparent = image { _,_ in [12,-1,0.4,0] }
        let unassociated = try XCTUnwrap(renderer.process(operation: .unpremultiply,inputs: [transparent],
            region: full,canvas: canvas,frame: 0))
        XCTAssertTrue(unassociated.allSatisfy { $0 == .zero })
        XCTAssertNil(try renderer.process(operation: .toDisplay8,inputs: [transparent],region: full,canvas: canvas,frame: 0))
        XCTAssertEqual(renderer.statistics.fallbacks,1)
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: 1024 * 1024, gpuResidencyBytes: 8))
        let refused = try makeRenderer(broker)
        XCTAssertThrowsError(try refused.process(operation: .exposure(stops: 1),inputs: [transparent],
                                                 region: full,canvas: canvas,frame: 0))
        XCTAssertEqual(broker.snapshot.activeLeases,0)
        XCTAssertEqual(refused.statistics.dispatches,0)
    }
}

extension MetalCompositeTests {
    func testLinearKernelsAgreeWithCPUForFullAndCroppedFrames() throws {
        let gpu = try makeRenderer()
        let cpu = CompositeCPUKernel()
        var shot = canvas
        shot.pixelAspect = 1.4
        let color = image { x,y in
            let alpha = Float((x + y) % 9) / 8
            let rgb = SIMD3(Float(x - 3) / 3, Float(y) / 7, Float(x % 7) / 5)
            return SIMD4(rgb * alpha,alpha)
        }
        let other = image { x,y in [Float(x) / 17,Float(y) / 31,0.25,0.75] }
        let depths = image { x,y in SIMD4(repeating: Float((x + y) % 10)) }
        let vectors = image { x,y in [Float(x - 16),Float(y - 4),0,0] }
        let fastMotion = image { x,y in [Float(x - 14) * 24, Float(y - 8) * 16, 0, 0] }
        let ids = image { x,y in SIMD4(repeating: Float(bitPattern: UInt32((x + y) % 13))) }
        let crypto = image { x,y in
            let cube = Float(bitPattern: 0xa8fce865)
            return [x % 2 == 0 ? cube : 0,0.4,y % 3 == 0 ? cube : 0,0.9]
        }
        let examples: [(CompositeOperation,[CompositeTile])] = [
            (.solid([0.3,0.5,-0.5,0.3]),[]),
            (.ellipse(center: [9,4], radii: [6,3], feather: 0.1, velocity: [0.5,0.25]),[]),
            (.alpha,[color]), (.matte(id: 3),[ids]), (.crypto(name: "Cube"),[crypto]),
            (.mask,[color,other]), (.invert,[other]), (.over,[color,other]),
            (.depthCombine,[color,depths,other,other]), (.mix(factor: 0.37),[color,other]),
            (.exposure(stops: -1.1),[color]),
            (.grade(gain: [1,1.5,0.9], offset: [-1,1,0.6], saturation: 1.2),[color]),
            (.key(color: [0.3,0.5,0.8], tolerance: 0.4, softness: 0.1),[color]),
            (.key(color: [0,1,0], tolerance: 0.6, softness: 0),[color]),
            (.despill(strength: 0.75),[color]),
            (.blur(radius: 7, edge: .transparent),[color]),
            (.glare(radius: 4, threshold: 1.5, intensity: 2.3),[color]),
            (.defocus(focus: 4, aperture: 1.2, radius: 5),[color,depths]),
            (.vectorBlur(samples: 7, shutter: 1.4, radius: 5),[color,vectors]),
            // Maximum supported kernels extend past every edge of this small canvas.
            (.blur(radius: 256, edge: .clamp), [color]),
            (.glare(radius: 256, threshold: 0.1, intensity: 1), [color]),
            (.defocus(focus: 5, aperture: 256, radius: 32), [color, depths]),
            (.vectorBlur(samples: 128, shutter: 1, radius: 256), [color, fastMotion]),
            (.transform(translation: [1.4,-3],rotation: 0.2,scale: 1.3,edge: .transparent),[color]),
            (.transform(translation: [2,1],rotation: -0.5,scale: -0.95,edge: .clamp),[color]),
            (.track(origin: [4,1.2], velocity: [0.1,0.2]),[color]),
            (.distortion(radial: 0.18),[color]), (.unpremultiply,[color]), (.premultiply,[other]),
            (.straightGrade(gain: [1.1,1.2,1.3], offset: [1,2,3]),[other])
        ]
        let tile = FilmRegion(x: 13,y: 4,width: 16,height: 8)
        for (operation,inputs) in examples {
            let reference = try XCTUnwrap(cpu.process(operation: operation, inputs: inputs, region: full,
                                                      canvas: shot, frame: 7))
            let whole = try XCTUnwrap(gpu.process(operation: operation, inputs: inputs, region: full,
                                                  canvas: shot, frame: 7))
            compare(whole,reference)
            let r = operation.halo
            let x = max(0,tile.x-r), y = max(0,tile.y-r)
            let area = FilmRegion(x: x,y: y,width: min(full.width,tile.x+tile.width+r)-x,
                                  height: min(full.height,tile.y+tile.height+r)-y)
            let subset = inputs.enumerated().map { i,image in
                operation.requiresFullFrame ? image : crop(image, i == 0 ? area : tile)
            }
            let part = try XCTUnwrap(gpu.process(operation: operation, inputs: subset, region: tile,
                                                 canvas: shot, frame: 7))
            compare(part,crop(CompositeTile(region: full,pixels: reference),tile).pixels)
            XCTAssertEqual(part,crop(CompositeTile(region: full,pixels: whole),tile).pixels, "\(operation)")
        }
        XCTAssertEqual(gpu.statistics.operations,examples.count * 2)
        XCTAssertEqual(gpu.statistics.fallbacks,0)
    }
}

extension MetalCompositeTests {
    func testTiledMovingDepthCompositeAgainstUntiledCPU() throws {
        func film(_ body: (Int,Int) -> SIMD4<Float>) -> LinearFilm {
            var result = LinearFilm(width: full.width,height: full.height)
            let pixels = image(body).pixels
            result.setRGBA("ViewLayer.Combined", pixels)
            result.channels["ViewLayer.Depth.Z"] = .float(pixels.map { abs($0.y) })
            return result
        }
        let inputs: [CompositeInput: LinearFilm] = [
            .init("SceneA"): film { x,y in [Float(x) * 0.4,Float(y),-0.05,0.8] },
            .init("SceneB"): film { x,y in [Float(y),Float(x),0.4,0.35] },
            .init("Plate"): film { _,_ in [0.125,0.25,0.5,1] }
        ]
        let gpu = try makeRenderer()
        let renderer = CompositeProcessor(kernel: gpu)
        let cpu = CompositeProcessor(cacheBytes: 0)
        let shot = CompositeGraph.shot(canvas: canvas)
        for frame in [0,5] {
            let tiled = try renderer.render(graph: shot,frame: frame,inputs: inputs,tileSize: 11)
            let reference = try cpu.render(graph: shot,frame: frame,inputs: inputs,tileSize: 64)
            XCTAssertEqual(Set(tiled.keys),["Beauty","Preview"])
            XCTAssertFalse(renderer.statistics.fullFrame)
            XCTAssertGreaterThan(renderer.statistics.gpuTiles, 4)
            if frame > 0 { XCTAssertGreaterThan(renderer.statistics.reusedTiles,0) }
            for name in ["Beauty","Preview"] {
                for channel in ["R","G","B","A"] {
                    let key = "ViewLayer.Combined." + channel
                    guard case .float(let actual)? = tiled[name]?.channels[key],
                          case .float(let expected)? = reference[name]?.channels[key] else {
                        return XCTFail("Missing linear output")
                    }
                    XCTAssertEqual(actual.count,expected.count)
                    for (value, target) in zip(actual,expected) {
                        let norm: Float = (0...1).contains(target) ? 1 : abs(target)
                        XCTAssertEqual(value,target,accuracy: 0.0001 * norm)
                    }
                }
            }
        }
        let stats = gpu.statistics
        XCTAssertEqual(stats.fallbacks,0)
        _ = try renderer.render(graph: shot,frame: 5,inputs: inputs,tileSize: 11)
        XCTAssertEqual(gpu.statistics,stats)
    }
}
