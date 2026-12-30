import XCTest
import Foundation
import simd
import PolyCore
@testable import PolyEvaluation

final class GeometryFieldTests: XCTestCase {
    private typealias Program = GeometryFieldProgram

    func testUniformFloatsFollowIncidenceAtIsolatedVertices() throws {
        let loose = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]],
                                                faceCornerCounts: [], faceVertexIndices: []).get().mesh
        let triangle = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [2, 2, 0]],
                                                   faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        let constant = FieldColumn.uniform(.float(7))
        for mesh in [loose, triangle] {
            let context = GeometryFieldContext(mesh: mesh)
            let expected: [Double] = mesh === loose ? [0, 0, 0] : [7, 7, 7, 0]
            for domain in [GeometryFieldDomain.face, .corner, .edge] {
                let count = try context.ids(domain).count
                for input in [constant, .floats(Array(repeating: 7, count: count))] {
                    let output = try context.adapt(input, from: domain, to: .vertex)
                    XCTAssertEqual(expected.indices.map { output[$0].floatValue }, expected, domain.rawValue)
                }
            }
        }
        let two = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0], [2, 2, 0]],
                                              faceCornerCounts: [3, 3], faceVertexIndices: [0, 1, 2, 2, 1, 3]).get().mesh
        let context = GeometryFieldContext(mesh: two)
        XCTAssertEqual(try context.adapt(constant, from: .face, to: .vertex), .floats([7, 7, 7, 7, 0]))
        XCTAssertEqual(try context.adapt(.floats([7, 8]), from: .face, to: .vertex), .floats([7, 7.5, 7.5, 8, 0]))
    }

    func testIntegerTransfersRoundExactMeansAwayFromZeroAtTies() throws {
        let mesh = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0], [2, 2, 0]],
                                               faceCornerCounts: [3, 3], faceVertexIndices: [0, 1, 2, 2, 1, 3]).get().mesh
        let context = GeometryFieldContext(mesh: mesh)
        // Each input fits a Double exactly, but the sum 2^53 + 1 does not.
        let m = 1 << 52
        for sign in [1, -1] {
            let a = sign * m, b = sign * (m + 1)
            for pair in [[a, b], [b, a]] {
                let actual = try context.adapt(.ints(pair), from: .face, to: .vertex)
                XCTAssertEqual(actual, .ints([pair[0], b, b, pair[1], 0]))
            }
            // Two of three contributors favour b on the first face, a on the second.
            let vertices = FieldColumn.ints([b, a, b, a, Int.max])
            XCTAssertEqual(try context.adapt(vertices, from: .vertex, to: .face), .ints([b, a]))
        }
        let extremes = FieldColumn.ints([Int.min, Int.max])
        XCTAssertEqual(try context.adapt(extremes, from: .face, to: .vertex), .ints([Int.min, -1, -1, Int.max, 0]))
        XCTAssertEqual(try context.adapt(extremes, from: .face, to: .corner), .ints([Int.min, Int.min, Int.min, Int.max, Int.max, Int.max]))
        for bound in [Int.min, Int.max] {
            let repeated = FieldColumn.ints([bound, bound])
            XCTAssertEqual(try context.adapt(repeated, from: .face, to: .vertex), .ints([bound, bound, bound, bound, 0]))
        }
    }

    func testConstantFieldsMatchDenseAtVerticesWithNoContributors() throws {
        let loose = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]],
                                                faceCornerCounts: [], faceVertexIndices: []).get().mesh
        let triangle = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [2, 2, 0]],
                                                   faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        let values: [(NodeValue, NodeValue)] = [
            (.int(-7), .int(0)), (.bool(true), .bool(false)),
            (.vec3([2, -1, 0.5]), .vec3(.zero)), (.color([2, -1, 0.5, 0.625]), .color(.zero))
        ]
        for mesh in [loose, triangle, MeshHandle.cube()] {
            let context = GeometryFieldContext(mesh: mesh)
            for source in [GeometryFieldDomain.face, .corner, .edge] {
                let count = try context.ids(source).count
                for (value, zero) in values {
                    let uniform = try context.adapt(.uniform(value), from: source, to: .vertex)
                    let column = try FieldColumn.make(XCTUnwrap(value.fieldType), count: count) { _ in value }
                    let dense = try context.adapt(column, from: source, to: .vertex)
                    let expected = (0..<mesh.vertexCount).map { mesh === loose || (mesh === triangle && $0 == 3) ? zero : value }
                    XCTAssertEqual(expected.indices.map { dense[$0] }, expected, source.rawValue)
                    XCTAssertEqual(expected.indices.map { uniform[$0] }, expected, source.rawValue)
                    XCTAssertEqual(uniform.isUniform, mesh !== triangle)
                }
            }
        }
    }

    func testFaceAndEdgeSupportAreDistinctOnAWire() throws {
        // As in ModifierResourceTests, keep a valid wire in a v1 mesh directory.
        // Leave the third vertex isolated and validate the fixture on decode.
        let triangle = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]],
                                                   faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        var bytes = try triangle.encodeMPMesh().get()
        for (index, count) in [3, 1, 0, 0].enumerated() {
            let entry = 40 + 32 * index
            bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                let stride = raw.loadUnaligned(fromByteOffset: entry + 4, as: UInt32.self).littleEndian
                raw.storeBytes(of: UInt64(count).littleEndian, toByteOffset: entry + 16, as: UInt64.self)
                raw.storeBytes(of: (UInt64(count) * UInt64(stride)).littleEndian, toByteOffset: entry + 24, as: UInt64.self)
            }
        }
        let wire = try MeshHandle.decodeMPMesh(data: bytes).get().mesh
        XCTAssertEqual(wire.vertexCount, 3)
        XCTAssertEqual(wire.edgeCount, 1)
        XCTAssertEqual(wire.faceCount, 0)
        let mixed = try triangle.join(secondary: wire).get().mesh
        let context = GeometryFieldContext(mesh: mixed)
        let constant = FieldColumn.uniform(.float(7))
        for domain in [GeometryFieldDomain.face, .corner] {
            XCTAssertEqual(try context.adapt(constant, from: domain, to: .vertex), .floats([7, 7, 7, 0, 0, 0]))
            XCTAssertEqual(try context.adapt(constant, from: domain, to: .edge), .floats([7, 7, 7, 0]))
        }
        XCTAssertEqual(try context.adapt(constant, from: .edge, to: .vertex), .floats([7, 7, 7, 7, 7, 0]))
        XCTAssertEqual(try context.adapt(constant, from: .vertex, to: .edge), constant)
        let tint = SIMD4<Double>(0.25, 0.5, 0.75, 1)
        XCTAssertEqual(try context.adapt(.uniform(.color(tint)), from: .corner, to: .edge), .colors([tint, tint, tint, .zero]))
        XCTAssertEqual(try context.adapt(.uniform(.bool(true)), from: .face, to: .edge), .bools([true, true, true, false]))
        XCTAssertEqual(try context.adapt(.uniform(.int(-2)), from: .edge, to: .vertex), .ints([-2, -2, -2, -2, -2, 0]))
        XCTAssertEqual(try context.adapt(.ints([Int.max]), from: .face, to: .edge), .ints([Int.max, Int.max, Int.max, 0]))
        let endpoints = FieldColumn.ints([0, 0, 0, Int.min, Int.max, Int.max])
        XCTAssertEqual(try context.adapt(endpoints, from: .vertex, to: .edge), .ints([0, 0, 0, -1]))
    }

    func testUniformFloatsStayCompactWithCompleteSupport() throws {
        let context = GeometryFieldContext(mesh: .cube())
        let constant = FieldColumn.uniform(.float(7))
        let domains: [GeometryFieldDomain] = [.face, .edge, .vertex, .corner]
        for source in domains {
            for target in domains {
                XCTAssertEqual(try context.adapt(constant, from: source, to: target), constant)
            }
        }
    }

    func testUniformTransfersChargeSupportChecksToTheFieldBudget() throws {
        let context = GeometryFieldContext(mesh: .cube())
        let constant = FieldColumn.uniform(.float(7))
        let idBytes = try context.ids(.edge).count * MemoryLayout<UInt64>.stride
        // Reserve the remaining 512 MiB budget without allocating a large mesh.
        try context.reserve(1, stride: 512 * 1024 * 1024 - idBytes)
        XCTAssertEqual(try context.adapt(constant, from: .vertex, to: .edge), constant)
        XCTAssertThrowsError(try context.adapt(constant, from: .face, to: .edge)) { error in
            XCTAssertTrue(error.localizedDescription.contains("budget"))
        }
    }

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
