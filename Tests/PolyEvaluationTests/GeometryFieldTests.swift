import XCTest
import Foundation
import simd
import PolyCore
@testable import PolyEvaluation

final class GeometryFieldTests: XCTestCase {
    private typealias Program = GeometryFieldProgram

    func testLongFieldOnWorkerStackSkipsUnusedBranches() {
        let completed = expectation(description: "Field evaluated on a worker stack")
        let thread = Thread {
            defer { completed.fulfill() }
            var nodes: [GeometryFieldNode] = [
                .init("one", .constant, value: .float(1)),
                .init("zero", .constant, value: .float(0)),
                .init("bad", .divide, inputs: ["a": "one", "b": "zero"]),
                .init("yes", .constant, value: .bool(true)),
                .init("choice", .select, inputs: ["condition": "yes", "a": "one", "b": "bad"]),
                .init("start", .add, inputs: ["a": "choice", "b": "bad"], muted: true)
            ]
            var last = "start"
            for index in 1...90 {
                let next = "step\(index)"
                nodes.append(.init(next, .add, inputs: ["a": last, "b": "one"]))
                last = next
            }
            do {
                let result = try GeometryFieldInterpreter.evaluate(
                    Program(nodes: nodes, outputs: ["density": last]), positions: [.zero], ids: [1])
                XCTAssertEqual(result.density, [91])

                var groups: [GeometryFieldGroup] = []
                for i in 0..<12 {
                    let source: GeometryFieldNode = i == 0
                        ? .init("input", .constant, value: .float(1))
                        : .init("input", .group, key: "group\(i-1)")
                    groups.append(.init(id: "group\(i)", name: "Group", sockets: [], nodes: [
                        source, .init("double", .add, inputs: ["a": "input", "b": "input"])
                    ], output: "double"))
                }
                let nested = Program(nodes: [.init("rootNode", .group, key: "group11")],
                                     groups: groups, outputs: ["density": "rootNode"])
                let doubled = try GeometryFieldInterpreter.evaluate(nested, positions: [.zero], ids: [1])
                XCTAssertEqual(doubled.density, [4096])
            } catch {
                XCTFail("Valid field evaluation failed with \(error)")
            }
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [completed], timeout: 10)
    }

    func testQ13SeededScatterAcrossPermutationAndRenamedSocket() throws {
        var program = Program.scatter(seed: 778, coverage: 0.42, density: 2.5)
        let ids = (0..<512).map { UInt64(17 + $0 * 11) }
        let positions = ids.map { SIMD3<Double>(Double($0), 0, 0) }
        let original = try GeometryFieldInterpreter.evaluate(program, positions: positions, ids: ids)
        let selected = try XCTUnwrap(original.selection)
        let colors = try XCTUnwrap(original.color)
        XCTAssertTrue((165...260).contains(selected.filter { $0 }.count))
        XCTAssertEqual(original.density, Array(repeating: 2.5, count: ids.count))
        XCTAssertEqual(original.domain, .instance)
        program.sockets.reverse()
        program.groups[0].sockets[0].name = "Localized"
        program.groups[0].sockets.reverse()
        let permuted = try GeometryFieldInterpreter.evaluate(program, positions: positions.reversed(), ids: ids.reversed())
        XCTAssertEqual(permuted.selection?.reversed().map { $0 }, selected)
        XCTAssertEqual(permuted.color?.reversed().map { $0 }, colors)
        XCTAssertEqual(permuted.sortedIndices.map { permuted.ids[$0] }, ids)
        let index = try XCTUnwrap(program.sockets.firstIndex { $0.id == "coverage" })
        program.sockets[index].value = .float(1)
        let changed = try GeometryFieldInterpreter.evaluate(program, positions: positions, ids: ids)
        XCTAssertEqual(changed.selection, Array(repeating: true, count: ids.count))
        XCTAssertEqual(changed.color, colors)
        XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(program, positions: [.zero, .zero], ids: [7, 7]))
    }

    func testQ13CaptureAndDomainAdaptation() throws {
        let plane = MeshHandle.plane(width: 4, depth: 2, segX: 2)
        let p = Program(nodes: [
            .init("points", .position), .init("other", .position),
            .init("captured", .capture, inputs: ["value": "points"], key: "original", domain: .vertex),
            .init("read", .attribute, key: "original"),
            .init("x", .x, inputs: ["vector": "read"]),
            .init("zero", .constant, value: .float(0)),
            .init("positive", .greaterThan, inputs: ["a": "x", "b": "zero"]),
            .init("left", .lessThan, inputs: ["a": "x", "b": "zero"]),
            .init("anonymous", .capture, inputs: ["value": "left"], domain: .vertex),
            .init("area", .faceArea), .init("length", .edgeLength), .init("uv", .uv)
        ], outputs: ["selection": "positive", "stored": "read", "direct": "points", "alias": "other",
                     "density": "area", "span": "length", "uv": "uv", "allNegative": "anonymous"])
        let result = try GeometryFieldInterpreter.evaluate(p, mesh: plane)
        XCTAssertEqual(result.ids.count, 2)
        XCTAssertEqual(result.density, [4, 4])
        XCTAssertEqual(result.selection?.filter { $0 }.count, 1)
        XCTAssertGreaterThan(result.reusedExpressions, 0)
        for i in result.ids.indices {
            XCTAssertEqual(result.value("stored", at: i), result.value("direct", at: i))
            XCTAssertEqual(result.value("allNegative", at: i), .bool(false))
            XCTAssertEqual(result.value("span", at: i), .float(2))
        }
        for domain in [GeometryFieldDomain.vertex, .edge, .face, .corner] {
            let view = try GeometryFieldInterpreter.evaluate(p, mesh: plane, domain: domain)
            XCTAssertEqual(Set(view.ids).count, view.ids.count)
            XCTAssertTrue(view.ids.indices.allSatisfy { view.value("span", at: $0) == .float(2) })
        }
        XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(p, mesh: plane, domain: .point))
    }

    func testQ13RepeatSimulationCheckpointOfflineResumeAndCacheRejection() throws {
        let step = GeometryFieldGroup(id: "advance", name: "Advance", sockets: [
            .init(id: "state", name: "Last", value: .float(0)), .init(id: "step", name: "Step", value: .int(0))
        ], nodes: [
            .init("state", .input, key: "state"), .init("iteration", .input, key: "step"),
            .init("next", .add, inputs: ["a": "state", "b": "iteration"])
        ], output: "next")
        var program = Program(nodes: [
            .init("seed", .constant, value: .int(12)),
            .init("initial", .random, inputs: ["seed": "seed"]),
            .init("repeat", .repeatZone, inputs: ["initial": "initial"], key: "advance", iterations: 3),
            .init("simulate", .simulationZone, inputs: ["initial": "repeat"], key: "advance")
        ], groups: [step], outputs: ["random": "initial", "scale": "simulate"])
        let mesh = MeshHandle.cube()
        let at5 = try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 5)
        let bytes = try JSONEncoder().encode(at5.checkpoint)
        let restored = try JSONDecoder().decode(GeometryFieldCheckpoint.self, from: bytes)
        let resumed = try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 10, resume: restored)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for invalid in [Int.min, -1, 4, 10_000_001, Int.max] {
            raw["frame"] = invalid
            let altered = try JSONSerialization.data(withJSONObject: raw)
            XCTAssertThrowsError(try JSONDecoder().decode(GeometryFieldCheckpoint.self, from: altered))
        }
        for state in [FieldColumn.ints([1]), .floats([1]), .bools(Array(repeating: false, count: 6)), .uniform(.string("bad"))] {
            let wrong = GeometryFieldCheckpoint(frame: 5, signature: restored.signature, states: ["face/simulate": state])
            XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 6, resume: wrong))
        }
        let negative = GeometryFieldCheckpoint(frame: Int.min, signature: restored.signature, states: restored.states)
        XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 5, resume: negative))
        XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 4097))
        let full = try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 10)
        XCTAssertEqual(full.scale, resumed.scale)
        XCTAssertLessThan(resumed.evaluatedNodes, full.evaluatedNodes)
        let scales = try XCTUnwrap(full.scale)
        for i in full.ids.indices {
            let initial = try XCTUnwrap(full.value("random", at: i)?.floatValue)
            XCTAssertEqual(scales[i], initial + 3 + 45, accuracy: 1e-12)
        }
        XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 4, resume: restored))
        XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(program, mesh: .plane(), frame: 10, resume: restored))
        program.nodes[0].value = .int(13)
        XCTAssertThrowsError(try GeometryFieldInterpreter.evaluate(program, mesh: mesh, frame: 10, resume: restored))
    }

    func testQ13RejectInvalidPortsCyclesAndVersionSmuggling() throws {
        var graph = GeometryNodeGraph.makeScatterPreset()
        XCTAssertEqual(graph.formatVersion, 1)
        graph.nodes[1].fields = .scatter()
        XCTAssertThrowsError(try graph.validateForEvaluation())
        graph.formatVersion = 2
        try graph.validateForEvaluation()
        graph.links[0].toSocket = "Points"
        XCTAssertThrowsError(try graph.validateForEvaluation()) { error in
            XCTAssertTrue(error.localizedDescription.contains("Distribute Points.Points"))
        }
        graph.nodes.append(graph.nodes[0])
        XCTAssertThrowsError(try graph.validateForEvaluation())
        let bad = Program(nodes: [.init("a", .not, inputs: ["value": "b"]),
                                  .init("b", .not, inputs: ["value": "a"])], outputs: ["selection": "a"])
        XCTAssertThrowsError(try bad.validate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("a.value"))
            XCTAssertTrue(error.localizedDescription.contains("b.value"))
        }
        var duplicate = Program.scatter()
        duplicate.sockets.append(duplicate.sockets[0])
        XCTAssertThrowsError(try duplicate.validate())
        var nested = Program.scatter()
        nested.groups[0].nodes.append(.init("call", .group, key: "threshold"))
        XCTAssertThrowsError(try nested.validate())
        let lazy = Program(nodes: [
            .init("one", .constant, value: .float(1)), .init("zero", .constant, value: .float(0)),
            .init("bad", .divide, inputs: ["a":"one", "b":"zero"]),
            .init("muted", .divide, inputs: ["a":"one", "b":"zero"], muted: true)
        ], outputs: ["scale":"muted"])
        XCTAssertEqual(try GeometryFieldInterpreter.evaluate(lazy, mesh: .plane()).scale, [1])
    }
}
