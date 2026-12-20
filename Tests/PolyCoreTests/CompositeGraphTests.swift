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
