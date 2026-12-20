import PolyCore
import XCTest

final class CompositeGraphTests: XCTestCase {
    private let canvas = CompositeCanvas(width: 61, height: 37)

    func testTypedLinksAndCommands() throws {
        let graph = CompositeGraph.shot(canvas: canvas)
        XCTAssertEqual(try JSONDecoder().decode(CompositeGraph.self, from: graph.encoded()), graph)
        let doc = DocumentSnapshot.makeDefault()
        let outcome = try DocumentReducer.apply(command: .setCompositeGraph(graph), to: doc,
            selection: doc.defaultInitialSelection).get()
        XCTAssertEqual(outcome.snapshot.compositeGraph, graph)
        XCTAssertNotEqual(doc.semanticHash(), outcome.snapshot.semanticHash())
        XCTAssertNil(outcome.inversePatch.previousSnapshot.compositeGraph)
        var bad = graph
        bad.nodes[0].portVersion += 1
        XCTAssertThrowsError(try bad.schedule())
        bad = graph
        bad.links[0].fromSocket = "Missing"
        XCTAssertThrowsError(try bad.schedule())
        bad = graph
        bad.nodes[0].operation = .input(.init("Wrong", pass: "Depth", socket: .depth))
        XCTAssertThrowsError(try bad.schedule())
        bad = graph
        bad.outputs[0].name = "../Test"
        XCTAssertThrowsError(try bad.schedule())
        bad = graph
        bad.nodes.append(bad.nodes[0])
        XCTAssertThrowsError(try DocumentReducer.apply(command: .setCompositeGraph(bad), to: doc,
            selection: doc.defaultInitialSelection).get())
    }

    func testCyclesAndInvalidEffectParametersFailBeforeAllocating() throws {
        let a = CompositeNode(.exposure(stops: 1))
        let b = CompositeNode(.unpremultiply)
        let c = CompositeNode(.premultiply)
        var graph = CompositeGraph(canvas: canvas, nodes: [a,b,c], links: [a.link(to:b),b.link(to:c),c.link(to:a)],
                                   outputs: [.init("Output", node: a.id)])
        XCTAssertThrowsError(try graph.validate())
        graph.links.removeLast()
        graph.nodes[0].operation = .solid(SIMD4(1,0,0,1))
        XCTAssertNoThrow(try graph.validate())
        graph.nodes[0].operation = .solid(SIMD4(.nan,0,0,1))
        XCTAssertThrowsError(try graph.validate())
        graph.nodes[0].operation = .group(name: "Repeated", operations: [.group(name: "Invalid", operations: [.alpha])])
        XCTAssertThrowsError(try graph.validate())
        graph.nodes[0].operation = .blur(radius: .max, edge: .clamp)
        XCTAssertThrowsError(try graph.validate())
    }
}

extension CompositeGraphTests {
    func testDenoiseGuidePortsAreTypedAndEditAtomically() throws {
        let original = CompositeGraph.denoising(canvas: canvas)
        var graph = original
        let id = graph.outputs[0].node
        let reference = CompositeReference("Render", layer: "Plate", frameOffset: -1)
        try graph.setDenoiseGuidance(.both, on: id, source: reference)
        XCTAssertEqual(graph.inputs.filter { $0.frameOffset == -1 && $0.layer == "Plate" }.map(\.socket),
                       [.albedo, .normal])
        XCTAssertEqual(try graph.schedule().sources[id]?.count, 3)
        XCTAssertEqual(try JSONDecoder().decode(CompositeGraph.self, from: graph.encoded()), graph)
        var invalid = graph
        invalid.links[1].toSocket = "Normal"
        invalid.links[2].toSocket = "Albedo"
        XCTAssertThrowsError(try invalid.validate())
        invalid = graph
        invalid.links.removeLast()
        XCTAssertThrowsError(try invalid.validate())
        invalid = graph
        XCTAssertThrowsError(try invalid.setDenoiseGuidance(.normal, on: id, source: .init("")))
        XCTAssertEqual(invalid, graph)

        let history = TransactionHistory(initialSnapshot: .makeDefault())
        _ = history.commit(command: .setCompositeGraph(original))
        _ = history.commit(command: .setCompositeGraph(graph))
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.compositeGraph, original)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.compositeGraph, graph)

        let second = CompositeNode(.denoise(radius: 4, strength: 0.5, guidance: .image))
        graph.nodes.append(second)
        graph.links.append(graph.nodes[0].link(to: second))
        try graph.setDenoiseGuidance(.normal, on: second.id, source: reference)
        XCTAssertEqual(graph.inputs.count, 3)
        try graph.setDenoiseGuidance(.image, on: id, source: reference)
        XCTAssertEqual(graph.inputs.map(\.socket), [.color, .normal])
        try graph.setDenoiseGuidance(.image, on: second.id, source: reference)
        XCTAssertEqual(graph.inputs, original.inputs)
    }

    func testDenoiseInvalidRadiusStrengthAndGroupedGuideRejection() {
        for r in [Int.min, 0, 9, Int.max] {
            XCTAssertThrowsError(try CompositeOperation.denoise(radius: r, strength: 1, guidance: .both).validate())
        }
        for s in [Float.nan, -.infinity, -0.1, 1.1, .infinity] {
            XCTAssertThrowsError(try CompositeOperation.denoise(radius: 2, strength: s, guidance: .image).validate())
        }
        XCTAssertThrowsError(try CompositeOperation.group(name: "Guided", operations: [
            .denoise(radius: 2, strength: 1, guidance: .normal)
        ]).validate())
    }
}
