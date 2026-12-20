import Foundation
import PolyCore
import PolyMetal
import XCTest

final class CompositeProcessorTests: XCTestCase {
    private let canvas = CompositeCanvas(width: 61, height: 37, pixelAspect: 1.1)

    private func fixture() -> [CompositeInput: LinearFilm] {
        func film(_ pixels: [SIMD4<Float>], _ depth: [Float]) -> LinearFilm {
            var film = LinearFilm(width: canvas.width, height: canvas.height)
            film.setRGBA("ViewLayer.Combined", pixels)
            film.channels["ViewLayer.Depth.Z"] = .float(depth)
            return film
        }
        let indices = 0..<(canvas.width * canvas.height)
        let a = indices.map { SIMD4<Float>(Float($0 % 17) / 4, -0.25, 0, 0.75) }
        let b = indices.map { SIMD4<Float>(0.125, Float($0 % 31) / 7, 0.25, 0.5) }
        let plate = [SIMD4<Float>](repeating: SIMD4(0.1,0.2,0.3,1), count: indices.count)
        return [.init("SceneA"): film(a, indices.map { Float($0 % 23) }),
                .init("SceneB"): film(b, indices.map { Float($0 % 9) }),
                .init("Plate"): film(plate, [])]
    }

    func testQ23MovingMatteDepthBlurAndSharedOutputs() throws {
        let graph = CompositeGraph.shot(canvas: canvas)
        let inputs = fixture()
        let cpu = CompositeProcessor(cacheBytes: 0)
        let full = try cpu.render(graph: graph, frame: 7, inputs: inputs, tileSize: 1024)
        let tiled = try cpu.render(graph: graph, frame: 7, inputs: inputs, tileSize: 11)
        XCTAssertEqual(full.keys.sorted(), ["Beauty","Preview"])
        XCTAssertEqual(full["Preview"], full["Beauty"])
        XCTAssertFalse(cpu.statistics.fullFrame)
        let reference = try XCTUnwrap(full["Beauty"])
        let result = try XCTUnwrap(tiled["Beauty"])
        for name in reference.channels.keys {
            guard case .float(let a) = reference.channels[name], case .float(let b) = result.channels[name] else {
                return XCTFail("Missing linear plane")
            }
            for i in a.indices { XCTAssertEqual(a[i], b[i], accuracy: max(1, abs(a[i])) * 0.0001) }
        }
        let preview = FilmRegion(x: 9, y: 4, width: 22, height: 13)
        let cropped = try cpu.render(graph: graph, frame: 7, inputs: inputs, tileSize: 5, region: preview)
        guard case .float(let source) = reference.channels["ViewLayer.Combined.R"],
              case .float(let crop) = cropped["Beauty"]?.channels["ViewLayer.Combined.R"] else {
            return XCTFail("Missing crop")
        }
        for i in crop.indices {
            let index = (preview.y+i/preview.width)*canvas.width + preview.x + (i%preview.width)
            XCTAssertEqual(crop[i], source[index], accuracy: 0.00001)
        }
        let later = try cpu.render(graph: graph, frame: 15, inputs: inputs, tileSize: 8)
        XCTAssertNotEqual(tiled["Beauty"]?.channels, later["Beauty"]?.channels)
        XCTAssertThrowsError(try cpu.render(graph: graph, frame: 0, inputs: inputs, cancelled: { true }))
    }

    func testChangingLeafRetainsIndependentBranchAndLeaseRelease() throws {
        let graph = CompositeGraph.shot(canvas: canvas)
        let broker = ResourceBroker()
        let processor = CompositeProcessor(resourceBroker: broker)
        var inputs = fixture()
        let old = try processor.render(graph: graph, frame: 3, inputs: inputs, tileSize: 19)
        XCTAssertGreaterThan(broker.snapshot.usage.cacheBytes, 0)
        XCTAssertEqual(try processor.render(graph: graph, frame: 3, inputs: inputs, tileSize: 19), old)
        XCTAssertEqual(processor.statistics.renderedTiles, 0)
        inputs[.init("Plate")]?.channels["ViewLayer.Combined.R"] = .float(.init(repeating: 2, count: 61*37))
        let next = try processor.render(graph: graph, frame: 3, inputs: inputs, tileSize: 19)
        XCTAssertNotEqual(old["Beauty"], next["Beauty"])
        let blur = try XCTUnwrap(graph.nodes.first { $0.name == "Soften foreground" })
        XCTAssertTrue(processor.statistics.reused.contains(blur.id))
        XCTAssertFalse(processor.statistics.computed.contains(blur.id))
        XCTAssertEqual(processor.statistics.computed.count, 2)
        processor.clearCache()
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        let refused = CompositeProcessor(resourceBroker: ResourceBroker(limits: .init(cpuScratchBytes: 32)))
        XCTAssertThrowsError(try refused.render(graph: graph, frame: 1, inputs: inputs))
    }

    func testExactIDCryptoMaskAndTemporalSample() throws {
        let size = CompositeCanvas(width: 3, height: 1)
        let shot = CompositeNode(.input(.init("Shot", frameOffset: -1)))
        let codes = CompositeNode(.input(.init("Shot", pass: "ObjectID", socket: .id)))
        let crypto = CompositeNode(.input(.init("Shot", pass: "CryptoObject00", socket: .crypto)))
        let selected = CompositeNode(.matte(id: .max)), named = CompositeNode(.crypto(name: "Cube"))
        let mask = CompositeNode(.mask), namedMask = CompositeNode(.mask)
        let graph = CompositeGraph(canvas: size, nodes: [shot,codes,crypto,selected,named,mask,namedMask],
            links: [codes.link(to: selected, port: "ID"), crypto.link(to: named, port: "Crypto"),
                    shot.link(to: mask), selected.link(to: mask, port: "Mask"),
                    shot.link(to: namedMask), named.link(to: namedMask, port: "Mask")],
            outputs: [.init("ID", node: mask.id), .init("Crypto", node: namedMask.id)])
        var current = LinearFilm(width: 3, height: 1)
        current.channels["ViewLayer.ObjectID.ID"] = .uint([0,.max,1])
        let cube = Float(bitPattern: 0xa8fce865)
        current.setRGBA("ViewLayer.CryptoObject00", [.zero, SIMD4(cube,0.25,0,0), SIMD4(0,0,cube,0.75)])
        var previous = LinearFilm(width: 3, height: 1, metadata: ["macpoly/alpha":"straight"])
        previous.setRGBA("ViewLayer.Combined", Array(repeating: SIMD4(4,-1,0,0.5), count: 3))
        let processor = CompositeProcessor()
        XCTAssertThrowsError(try processor.render(graph: graph, frame: 7, inputs: [.init("Shot"):current]))
        let result = try processor.render(graph: graph, frame: 7,
            inputs: [.init("Shot"):current, .init("Shot", frameOffset: -1):previous])
        XCTAssertEqual(result["ID"]?.channels["ViewLayer.Combined.R"], .float([0,2,0]))
        XCTAssertEqual(result["Crypto"]?.channels["ViewLayer.Combined.G"], .float([0,-0.125,-0.375]))
    }

    func testImageBoundariesAndLegacyPixels() throws {
        let processor = CompositeProcessor()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let src = try XCTUnwrap(fixture()[CompositeInput("SceneB")])
        for ext in ["png", "exr"] {
            let url = directory.appendingPathComponent("Image." + ext)
            try CompositeIO.write(src, to: url)
            let read = try CompositeIO.read(from: url)
            if ext == "exr" {
                XCTAssertEqual(src.channels, read.channels)
            } else {
                guard case .float(let alpha) = read.channels["ViewLayer.Combined.A"] else {
                    return XCTFail("Lost alpha")
                }
                XCTAssertEqual(alpha[0], 0.5, accuracy: 1/255)
            }
        }
        let png = try CompositeIO.png(src)
        let legacy = CompositorPipeline.preset("tealorange")
        let graph = CompositeGraph.legacy(legacy, canvas: canvas)
        let reopened = try JSONDecoder().decode(CompositeGraph.self, from: graph.encoded())
        let original = try CompositorProcessor.process(pngData: png, pipeline: legacy)
        XCTAssertEqual(try CompositeIO.legacyPNG(png, graph: reopened).rgba8, original.rgba8)
        let input = try CompositeIO.image(png)
        let result = try processor.render(graph: reopened, frame: 0, inputs: [.init("Image"):input])
        let converted = try CompositeIO.png(XCTUnwrap(result["Result"]))
        let expected = try CompositeIO.image(original.pngData)
        XCTAssertEqual(try CompositeIO.image(converted).channels, expected.channels)
        XCTAssertTrue(processor.statistics.fullFrame)
    }
}
