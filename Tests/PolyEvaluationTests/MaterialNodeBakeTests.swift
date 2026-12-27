import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

final class MaterialNodeBakeTests: XCTestCase {
    // MARK: Helpers

    private func pixels(_ png: Data, srgb: Bool) throws -> [UInt8] { try XCTUnwrap(ColorService.decodeRGBA8(data: png, isSRGB: srgb)).bytes }

    private func scene(_ graph: ShaderNodeGraph, mesh: MeshHandle? = nil) throws -> (DocumentSnapshot, MaterialID, ObjectID) {
        let material = MaterialResource(name: "Test", shaderGraph: graph), mesh = mesh ?? MeshHandle.cube(size: .one)
        var snapshot = DocumentSnapshot.makeEmpty(name: "Nodes")
        let object = SceneObject(name: "Thing", collectionID: snapshot.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
        for command in [DocumentCommand.createMaterial(material: material), .addObject(object: object, mesh: mesh)] {
            snapshot = try apply(command, snapshot)
        }
        return (snapshot, material.id, object.id)
    }

    private func apply(_ command: DocumentCommand, _ snapshot: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: snapshot, selection: SelectionState()).get().snapshot
    }

    private func node(_ kind: ShaderNodeKind, _ changes: [String: NodeValue] = [:]) -> ShaderNode {
        var node = kind.fresh()
        node.parameters.merge(changes) { $1 }
        return node
    }

    private func wire(_ a: ShaderNode, _ output: String, _ b: ShaderNode, _ input: String) -> NodeLink {
        NodeLink(fromNodeID: a.id, fromSocket: output, toNodeID: b.id, toSocket: input)
    }

    /// What one node gives at the middle of a flat map.
    private func result(_ node: ShaderNode, output: Int = 0) throws -> SIMD4<Float> {
        let program = try MaterialNodeProgram(ShaderNodeGraph(name: "One", nodes: [node], links: []), roots: [.output(node.id)])
        return try XCTUnwrap(try XCTUnwrap(program.roots[.output(node.id)]).constant)
    }

    // MARK: Older projects

    func testOlderGraphsKeepTheirImages() throws {
        for (name, graph) in MaterialNodeBaselineGraphs.all {
            let maps = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: 12, height: 12).get()
            let color = try pixels(maps.baseColorPNG, srgb: true), finish = try pixels(maps.metallicRoughnessPNG, srgb: false)
            let expected = [UInt8](try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(MaterialNodeBaselineImages.all[name]))))
            var worst = 0
            for i in 0..<144 {
                let now = [color[i * 4], color[i * 4 + 1], color[i * 4 + 2], finish[i * 4 + 1], finish[i * 4 + 2]]
                for k in 0..<5 { worst = max(worst, abs(Int(now[k]) - Int(expected[i * 5 + k]))) }
            }
            XCTAssertLessThanOrEqual(worst, 1, name)
        }
    }

    func testLiveImagesMatchTheOlderBake() throws {
        let graph = ShaderNodeGraph.makePreset("marble")
        let (snapshot, id, _) = try scene(graph)
        let live = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 64)
        let plain = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: 64, height: 64).get()
        XCTAssertEqual(live.images.count, 1, "Constant metal and roughness need no image.")
        XCTAssertEqual(try pixels(live.images[0].encodedBytes, srgb: true), try pixels(plain.baseColorPNG, srgb: true))
        XCTAssertEqual(live.material.roughnessFactor, 0.18, accuracy: 1e-6)
        XCTAssertNil(live.material.metallicRoughnessTexture)
    }

    // MARK: Every node

    func testEveryNodeAndChoiceGivesFiniteVaryingResults() throws {
        for kind in ShaderNodeKind.allCases where !kind.outputs.isEmpty {
            let choices = kind.settings.first { !$0.choices.isEmpty }
            for choice in choices?.choices.map(\.value) ?? [""] {
                var tested = node(kind)
                if let choices { tested.parameters[choices.key] = .string(choice) }
                let place = node(.texCoord), noise = node(.noiseTexture, ["scale": .float(5)])
                var links = [wire(place, "UV", noise, "Vector")]
                for input in kind.inputs { links.append(input.name == "Vector" ? wire(place, "Object", tested, "Vector") : wire(noise, input.type == .float ? "Fac" : "Color", tested, input.name)) }
                for output in kind.outputs {
                    let surface = node(.principledOutput)
                    let graph = ShaderNodeGraph(name: "All", nodes: [place, noise, tested, surface], links: links + [wire(tested, output.name, surface, "BaseColor")])
                    let program = try MaterialNodeProgram(graph, roots: [.input(surface.id, "BaseColor")])
                    let register = try XCTUnwrap(program.roots[.input(surface.id, "BaseColor")]).register
                    let good = NodePixels(count: 256)
                    try NodeCanvas(width: 16, height: 16).run(program) { pixels, frame in
                        for i in 0..<frame.count { let c = frame[register][i]; good.bytes[pixels[i]] = c.x.isFinite && c.y.isFinite && c.z.isFinite ? 1 : 0 }
                    }
                    XCTAssertTrue(good.bytes.allSatisfy { $0 == 1 }, "\(kind) \(choice) \(output.name)")
                }
            }
        }
    }

    // Blender 5.3.0 (02f0899d78e3), CPU Noise Texture, Color Ramp and Mix
    // measured on Geometry Nodes fields. All goldens are in scene-linear space.
    func testBlenderNoiseFacSignedVectorsAndCellEdges() throws {
        let samples: [(scale: Float, roughness: Float, point: SIMD3<Float>, fac: Float)] = [
            (3.25, 0.375, [-0.125, 0.375, -0.625], 0.436695844),
            (3.25, 0.375, [-0.3, -0.7, -0.9], 0.394422144),
            (3.25, 0.375, [-1.5, -1.75, 0], 0.353441864),
            (9.5, 0.6875, [0, 0, -0.001], 0.50920856),
            (9.5, 0.6875, [0, 0, 0.001], 0.490857065),
            (17.625, 0.4375, [-3.17483115, 1.83899283, -1.40449893], 0.556254506),
            (1.125, 0, [-0.125, 0.375, -0.625], 0.682640195),
            (0, 0.5, [-0.125, 0.375, -0.625], 0.5),
            // Either side of the x = -3 lattice plane, and on it.
            (1000, 1, [-0.00300002983, -0.2142, 0.5555], 0.433124602),
            (1000, 1, [-0.003, -0.2142, 0.5555], 0.433128506),
            (1000, 1, [-0.00299997022, -0.2142, 0.5555], 0.43313238),
            (1000, 1, [-3.94938517, 1.55432153, 3.46869922], 0.493793488)
        ]
        for sample in samples {
            let field = try NodePattern.BlenderNoiseFac(scale: sample.scale, roughness: sample.roughness)
            XCTAssertEqual(try field.sample(at: sample.point), sample.fac, accuracy: 1e-6, "\(sample)")
        }
    }

    func testBlenderNoiseFacRejectsUnsupportedInputs() throws {
        typealias Field = NodePattern.BlenderNoiseFac
        func reject<T>(_ reason: Field.Failure, _ value: @autoclosure () throws -> T, line: UInt = #line) {
            XCTAssertThrowsError(try value(), line: line) { XCTAssertEqual($0 as? Field.Failure, reason, line: line) }
        }
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, detail: 1.5))
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, detail: 3))
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, lacunarity: 2.02))
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, distortion: 0.01))
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, dimensions: 4))
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, normalized: false))
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, mode: "RIDGED_MULTIFRACTAL"))
        reject(.unsupportedSettings, try Field(scale: 1, roughness: 0.5, output: "Color"))
        for scale: Float in [-1, Float(1000).nextUp, .nan, .infinity] {
            reject(.invalidScale, try Field(scale: scale, roughness: 0.5))
        }
        for roughness: Float in [-0.01, Float(1).nextUp, .nan, .infinity] {
            reject(.invalidRoughness, try Field(scale: 1, roughness: roughness))
        }
        let field = try Field(scale: 2, roughness: 1)
        XCTAssertEqual(try field.sample(at: [2048, -2048, 2048]), 0.5)
        for axis in 0..<3 {
            for bad: Float in [Float(2048).nextUp, -Float(2048).nextUp, .nan, .infinity, .greatestFiniteMagnitude] {
                var p = SIMD3<Float>.zero
                p[axis] = bad
                reject(.invalidCoordinate, try field.sample(at: p))
            }
        }
    }

    func testBlenderNoiseFacSharedMaterialBeforeAndAfterEdit() throws {
        // Left and Right gave identical readings at all 12 UVs in each file.
        // Keep one copy per state and interleave the two fields to check isolation.
        let shared = try NodePattern.BlenderNoiseFac(scale: 3.25, roughness: 0.375)
        let edited = try NodePattern.BlenderNoiseFac(scale: 9.5, roughness: 0.6875)
        let readings: [(Float, Float, Float, Float)] = [
            (0, 0, 0.5, 0.5), (1, 0, 0.464408815, 0.5),
            (1, 1, 0.557574272, 0.471587718), (0, 1, 0.482916236, 0.613649189),
            (0.125, 0.25, 0.541768074, 0.602634013), (0.125, 0.75, 0.437167674, 0.605117917),
            (0.5, 0.5, 0.538564861, 0.389128506), (0.6875, 0.1875, 0.384722888, 0.463199615),
            (0.03125, 0.84375, 0.513813794, 0.619509041), (0.03125, 0.15625, 0.450120896, 0.516127288),
            (0.25, 0.375, 0.425041795, 0.303894818), (0.25, 0.625, 0.500480473, 0.526965618)
        ]
        for (u, v, before, after) in readings {
            let point = SIMD3<Float>(u, v, 0)
            XCTAssertEqual(try shared.sample(at: point), before, accuracy: 1e-6, "\(point)")
            XCTAssertEqual(try edited.sample(at: point), after, accuracy: 1e-6, "\(point)")
        }
        // Existing procedural nodes still use value noise even at matching settings.
        XCTAssertEqual(NodePattern.clouds(.zero, detail: 2, roughness: 0.375, lacunarity: 2), 0)
    }

    func testBlenderNoiseFacDrivesRoughnessLinearRampAndMix() throws {
        // Feed the measured profile's Fac into the existing CPU nodes at UV (0.125, 0.25).
        // Noise Roughness controls octave weights. The surface Roughness wire carries Fac.
        func check(_ field: NodePattern.BlenderNoiseFac, end: ShaderColorRamp.Stop, tint: SIMD4<Double>, factor: Double,
                   roughness: Float, palette: SIMD4<Float>, mixed: SIMD4<Float>) throws {
            let fac = try field.sample(at: [0.125, 0.25, 0])
            let value = node(.value, ["value": .float(Double(fac))]), surface = node(.principledOutput)
            var ramp = node(.colorRamp, ["interpolation": .string("linear")])
            ramp.ramp = ShaderColorRamp(stops: [.init(0.125, [0.03125, 0.125, 0.25, 1]), end])
            let mix = node(.mixColor, ["mode": .string("mix"), "fac": .float(factor), "colorB": .color(tint)])
            let graph = ShaderNodeGraph(name: "Shared", nodes: [value, ramp, mix, surface], links: [
                wire(value, "Value", ramp, "Fac"), wire(value, "Value", surface, "Roughness"),
                wire(ramp, "Color", mix, "ColorA"), wire(mix, "Color", surface, "BaseColor")
            ])
            let program = try MaterialNodeProgram(graph, roots: [
                .input(surface.id, "Roughness"), .output(ramp.id), .input(surface.id, "BaseColor")
            ])
            let finish = try XCTUnwrap(program.roots[.input(surface.id, "Roughness")]?.constant)
            let colors = try XCTUnwrap(program.roots[.output(ramp.id)]?.constant)
            let base = try XCTUnwrap(program.roots[.input(surface.id, "BaseColor")]?.constant)
            XCTAssertEqual(finish.x, roughness, accuracy: 1e-6)
            for i in 0..<4 {
                XCTAssertEqual(colors[i], palette[i], accuracy: 1e-6)
                XCTAssertEqual(base[i], mixed[i], accuracy: 1e-6)
            }
        }
        try check(.init(scale: 3.25, roughness: 0.375), end: .init(0.75, [0.875, 0.5, 0.125, 1]),
                  tint: [0.75, 0.5, 0.25, 1], factor: 0.25, roughness: 0.541768074,
                  palette: [0.593886912, 0.375060856, 0.166646391, 1], mixed: [0.632915199, 0.406295657, 0.187484801, 1])
        try check(.init(scale: 9.5, roughness: 0.6875), end: .init(0.875, [0.25, 0.75, 0.375, 1]),
                  tint: [0.125, 0.5, 0.875, 1], factor: 0.625, roughness: 0.602634013,
                  palette: [0.170559913, 0.523028374, 0.329605669, 1], mixed: [0.142084971, 0.50863564, 0.670477152, 1])
    }

    func testBlenderNoiseFacDistinguishesFloat32UVLoss() throws {
        // Blender measured both inputs independently. Storage can lose one bit
        // of V in 1 - V. An exact import would need the original UV or a refusal.
        let field = try NodePattern.BlenderNoiseFac(scale: 1000, roughness: 1)
        let source = SIMD3<Float>(0.538826108, 0.264856726, 0)
        let nativeV = 1 - source.y
        let recovered = SIMD3<Float>(source.x, 1 - nativeV, 0)
        XCTAssertEqual(recovered.y, source.y.nextDown)
        let direct = try field.sample(at: source)
        let rounded = try field.sample(at: recovered)
        XCTAssertEqual(direct, 0.488012016, accuracy: 1e-6)
        XCTAssertEqual(rounded, 0.487969816, accuracy: 1e-6)
        XCTAssertGreaterThan(abs(direct - rounded), 1e-6)
    }

    // MARK: Isolated Blender Noise graph

    private func grainGraph() -> ShaderNodeGraph {
        let uv = node(.texCoord)
        let grain = node(.noiseTexture, ["sampling": .string("blender"), "scale": .float(3.25),
                                         "roughness": .float(0.375), "detail": .int(2), "lacunarity": .float(2)])
        var ramp = node(.colorRamp)
        ramp.ramp = ShaderColorRamp(stops: [.init(0.125, [0.03125, 0.125, 0.25, 1]), .init(0.75, [0.875, 0.5, 0.125, 1])])
        let mix = node(.mixColor, ["fac": .float(0.25), "colorB": .color([0.75, 0.5, 0.25, 1])])
        let surface = node(.principledOutput, ["metallic": .float(0.25)])
        return ShaderNodeGraph(name: "Shared Grain", nodes: [uv, grain, ramp, mix, surface], links: [
            wire(uv, "UV", grain, "Vector"), wire(grain, "Fac", ramp, "Fac"), wire(grain, "Fac", surface, "Roughness"),
            wire(ramp, "Color", mix, "ColorA"), wire(mix, "Color", surface, "BaseColor")
        ])
    }

    func testBlenderNoiseGraphSharedEdits() throws {
        // Reopened Blender 5.3 CPU readings for Left and Right in blend_shared_materials.py.
        // The first edit moves both stops past the old high stop in one transaction.
        var graph = grainGraph()
        let uv: [SIMD2<Float>] = [[0.125, 0.25], [0.125, 0.75]]
        func check(_ finish: SIMD2<Float>, _ palette: SIMD4<Float>, _ mixed: SIMD4<Float>, line: UInt = #line) throws {
            let compiled = try BlenderNoiseProgram(graph)
            let left = try compiled.samples(at: uv)
            let right = try compiled.samples(at: Array(uv.reversed()))
            XCTAssertEqual(left, Array(right.reversed()), line: line)
            XCTAssertEqual(left[0].roughness, finish.x, accuracy: 1e-6, line: line)
            XCTAssertEqual(left[1].roughness, finish.y, accuracy: 1e-6, line: line)
            for i in 0..<4 {
                XCTAssertEqual(left[0].palette[i], palette[i], accuracy: 1e-6, line: line)
                XCTAssertEqual(left[0].baseColor[i], mixed[i], accuracy: 1e-6, line: line)
            }
        }
        try check([0.541768074, 0.437167674], [0.593886912, 0.375060856, 0.166646391, 1], [0.632915199, 0.406295657, 0.187484801, 1])
        graph.nodes[1].parameters["scale"] = .float(9.5)
        graph.nodes[1].parameters["roughness"] = .float(0.6875)
        graph.nodes[2].ramp = ShaderColorRamp(stops: [.init(0.8125, [0.125, 0.25, 0.375, 1]), .init(0.875, [0.25, 0.75, 0.375, 1])])
        graph.nodes[3].parameters["fac"] = .float(0.625)
        graph.nodes[3].parameters["colorB"] = .color([0.125, 0.375, 0.875, 1])
        try check([0.602634013, 0.605117917], [0.125, 0.25, 0.375, 1], [0.125, 0.328125, 0.6875, 1])
        // Also exercise an edited gradient between the stops, beyond the flat left edge above.
        let edited = graph
        graph.nodes[2].ramp = ShaderColorRamp(stops: [.init(0.125, [0.03125, 0.125, 0.25, 1]), .init(0.875, [0.25, 0.75, 0.375, 1])])
        graph.nodes[3].parameters["colorB"] = .color([0.125, 0.5, 0.875, 1])
        try check([0.602634013, 0.605117917], [0.170559913, 0.523028374, 0.329605669, 1], [0.142084971, 0.50863564, 0.670477152, 1])
        graph = edited
        graph.nodes[1].name = "Renamed by artist"
        graph.nodes[1].parameters["scale"] = .float(6.25)
        graph.nodes[2].parameters["stop1"] = .color([0.875, 0.25, 0.75, 1])
        graph.nodes[3].parameters["fac"] = .float(0.5)
        try check([0.473115921, 0.435295165], [0.125, 0.25, 0.375, 1], [0.125, 0.3125, 0.625, 1])
        graph.nodes[1].parameters["roughness"] = .float(0.5)
        graph.nodes.reverse()
        graph.links.reverse()
        try check([0.431713581, 0.43566829], [0.125, 0.25, 0.375, 1], [0.125, 0.3125, 0.625, 1])
    }

    private func grainGraphWithMidpoint() -> ShaderNodeGraph {
        var graph = grainGraph()
        var stops = graph.nodes[2].ramp.stops
        stops.insert(.init(0.4375, [0.25, 0.75, 0.5, 1]), at: 1)
        graph.nodes[2].ramp = ShaderColorRamp(stops: stops)
        return graph
    }

    func testBlenderNoiseGraphMatchesThreeStopBlenderReadings() throws {
        // Blender 5.3.0 (02f0899d78e3), blend_shared_materials.py midpoint readings.
        // Both meshes share three corners. Corner 2 is above the moved stop on Left and below it on Right.
        let corners: [(uv: SIMD2<Float>, fac: Float)] = [
            ([0, 0], 0.5), ([1, 0], 0.464408815), ([0.125, 0.25], 0.541768074),
            ([0, 1], 0.482916236), ([0.125, 0.75], 0.437167674)
        ]
        typealias Colors = (ramp: SIMD4<Float>, mix: SIMD4<Float>)
        var graph = grainGraphWithMidpoint()
        func check(_ colors: [Colors], line: UInt = #line) throws {
            let program = try BlenderNoiseProgram(graph)
            for indices in [[0, 1, 2, 3], [0, 1, 4, 3]] {
                let samples = try program.samples(at: indices.map { corners[$0].uv })
                XCTAssertEqual(samples.count, indices.count, line: line)
                for (sample, i) in zip(samples, indices) {
                    XCTAssertEqual(sample.roughness, corners[i].fac, accuracy: 1e-6, line: line)
                    for k in 0..<4 {
                        XCTAssertEqual(sample.palette[k], colors[i].ramp[k], accuracy: 1e-6, line: line)
                        XCTAssertEqual(sample.baseColor[k], colors[i].mix[k], accuracy: 1e-6, line: line)
                    }
                }
            }
        }

        try check([
            ([0.375, 0.700000048, 0.425000012, 1], [0.46875, 0.650000036, 0.381250024, 1]),
            ([0.303817630, 0.728472948, 0.467709422, 1], [0.415363222, 0.671354711, 0.413282067, 1]),
            ([0.458536178, 0.666585565, 0.374878287, 1], [0.531402111, 0.624939203, 0.343658715, 1]),
            ([0.340832472, 0.713666975, 0.445500493, 1], [0.443124354, 0.660250247, 0.396625370, 1]),
            ([0.249767363, 0.749335289, 0.499734133, 1], [0.374825537, 0.687001467, 0.437300593, 1])
        ])
        // Moving the midpoint puts (0, 0) on the knot and switches segments at (1, 0).
        graph.nodes[2].parameters["at1"] = .float(0.5)
        graph.nodes[2].parameters["stop1"] = .color([0.125, 0.875, 0.625, 1])
        var moved: [Colors] = [
            ([0.125, 0.875, 0.625, 1], [0.28125, 0.78125, 0.53125, 1]),
            ([0.116102204, 0.803817570, 0.589408815, 1], [0.274576664, 0.727863193, 0.504556596, 1]),
            ([0.250304222, 0.812347889, 0.541463852, 1], [0.375228167, 0.734260917, 0.468597889, 1]),
            ([0.120729059, 0.840832412, 0.607916236, 1], [0.278046787, 0.755624294, 0.518437147, 1]),
            ([0.109291919, 0.749335349, 0.562167704, 1], [0.269468933, 0.687001526, 0.484125793, 1])
        ]
        try check(moved)

        // Only the blue channel at Left corner 2 changed on either subsequent reopen.
        graph.nodes[1].name = "Renamed Noise"
        graph.nodes[2].parameters["stop2"] = .color([0.875, 0.5, 0.5, 1])
        moved[2].ramp.z = 0.604115963
        moved[2].mix.z = 0.515586972
        try check(moved)
        graph.nodes[2].parameters["stop2"] = .color([0.875, 0.5, 0.375, 1])
        moved[2].ramp.z = 0.583231926
        moved[2].mix.z = 0.499923944
        try check(moved)
    }

    func testBlenderNoiseGraphChecksRawStopsBeforeSorting() throws {
        let graph = grainGraphWithMidpoint()
        func reject(_ key: String, _ value: NodeValue?, line: UInt = #line) {
            var bad = graph
            bad.nodes[2].parameters[key] = value
            XCTAssertThrowsError(try BlenderNoiseProgram(bad), line: line)
        }
        reject("stopCount", .int(2))
        reject("stopCount", .float(3))
        reject("interpolation", .string("constant"))
        reject("at2", nil)
        reject("stop1", nil)
        reject("at2", .int(1))
        reject("at2", .float(.nan))
        reject("at2", .float(Double(1).nextUp))
        reject("stop1", .color([0, 0, 0, 0.5]))
        reject("stop2", .color([0, .infinity, 0, 1]))
        reject("stop2", .vec3([0, 0, 0]))
        reject("at3", .float(1))
        reject("at1", .float(0.0625))
        reject("at1", .float(0.875))
        reject("at1", .float(Double(0.125).nextUp))
        reject("at1", .float(Double(0.75).nextDown))

        var four = graph
        four.nodes[2].ramp = ShaderColorRamp(stops: graph.nodes[2].ramp.stops + [.init(1, [1, 1, 1, 1])])
        XCTAssertThrowsError(try BlenderNoiseProgram(four))

        // Distinct Float positions can still be closer than the ramp kernel's minimum span.
        var narrow = graph
        narrow.nodes[2].parameters["at0"] = .float(0)
        narrow.nodes[2].parameters["at1"] = .float(1e-9)
        narrow.nodes[2].parameters["at2"] = .float(2e-9)
        XCTAssertNoThrow(try BlenderNoiseProgram(narrow))
        narrow.nodes[2].parameters["at1"] = .float(0.5e-9)
        XCTAssertThrowsError(try BlenderNoiseProgram(narrow))
        narrow.nodes[2].parameters["at1"] = .float(1.5e-9)
        XCTAssertThrowsError(try BlenderNoiseProgram(narrow))
    }

    func testBlenderNoiseGraphNarrowRampOnTwoMeshes() throws {
        // Blender 5.3 CPU corner readings on two different UV maps. Across this 1/256
        // interval, the red slope of 216 makes even one ULP of Fac rounding significant.
        var graph = grainGraph()
        graph.nodes[2].parameters["at0"] = .float(0.498046875)
        graph.nodes[2].parameters["at1"] = .float(0.501953125)
        let program = try BlenderNoiseProgram(graph)
        let readings: [(uv: SIMD2<Float>, fac: Float, rampRed: Float, mixRed: Float)] = [
            ([0.169385567, 0.817186654], 0.500144899, 0.484423161, 0.550817370),
            ([0.862873912, 0.191439033], 0.499112636, 0.261454344, 0.383590758)
        ]
        let samples = try program.samples(at: readings.map(\.uv))
        XCTAssertEqual(samples.count, readings.count)
        for (sample, expected) in zip(samples, readings) {
            XCTAssertEqual(sample.roughness, expected.fac, accuracy: 1e-6)
            XCTAssertEqual(sample.palette.x, expected.rampRed, accuracy: 1e-6)
            XCTAssertEqual(sample.baseColor.x, expected.mixRed, accuracy: 1e-6)
        }
    }

    func testBlenderNoiseGraphChecksSourceUVsBeforeEvaluation() throws {
        var graph = grainGraph()
        graph.nodes[1].parameters["scale"] = .float(1000)
        graph.nodes[1].parameters["roughness"] = .float(1)
        let program = try BlenderNoiseProgram(graph)
        let corners: [SIMD2<Float>] = [[0, 0], [0.03125, 0.84375], [1, 1]]
        let batch = (0...NodeFrame.width).map { corners[$0 % corners.count] }
        let result = try program.samples(at: batch)
        XCTAssertEqual(result.count, batch.count)
        XCTAssertEqual(result.last, result[NodeFrame.width % corners.count])
        XCTAssertNotEqual(result.first, result.last)
        XCTAssertEqual(try program.samples(at: []), [])
        for bad: SIMD2<Float> in [[0.538826108, 0.264856726], [-0.25, 0], [0, 1.25], [.nan, 1], [0, .infinity]] {
            XCTAssertThrowsError(try program.samples(at: batch + [bad]))
        }
    }

    func testBlenderNoiseGraphRefusesUnsupportedProfilesBeforeDefaults() throws {
        func reject(_ edit: (inout ShaderNodeGraph) -> Void, line: UInt = #line) {
            var graph = grainGraph()
            edit(&graph)
            XCTAssertThrowsError(try BlenderNoiseProgram(graph), line: line)
        }
        reject { $0.nodes[1].parameters["sampling"] = nil }
        reject { $0.nodes[1].parameters["sampling"] = .string("native") }
        reject { $0.nodes[1].parameters["type"] = .string("ridged") }
        reject { $0.nodes[1].parameters["detail"] = .float(2.25) }
        reject { $0.nodes[1].parameters["lacunarity"] = .float(2.02) }
        reject { $0.nodes[1].parameters["distortion"] = .float(0.01) }
        reject { $0.nodes[1].parameters["scale"] = .float(Double(1000).nextUp) }
        reject { $0.nodes[1].parameters["roughness"] = .float(.nan) }
        reject { $0.nodes[1].parameters["roughness"] = .float(Double(1).nextUp) }
        reject { $0.nodes[1].parameters["normalize"] = .bool(false) }
        reject { $0.nodes[1].parameters["dimensions"] = .int(4) }
        reject { $0.nodes[1].parameters["scale"] = nil }
        reject { $0.nodes[2].parameters["interpolation"] = .string("ease") }
        reject { $0.nodes[2].parameters["stopCount"] = .int(3) }
        reject { $0.nodes[2].parameters["at0"] = .float(0.875) }
        reject { $0.nodes[2].parameters["at0"] = .float(Double(0.75).nextDown) }
        reject { $0.nodes[2].parameters["stop0"] = .color([0, 0, 0, 0.5]) }
        reject { $0.nodes[3].parameters["colorB"] = .color([0, 1, 2, 1]) }
        reject { $0.nodes[3].parameters["fac"] = .float(1.1) }
        reject { $0.nodes[3].parameters["mode"] = .string("multiply") }
        reject { $0.nodes[3].parameters["clamp"] = .bool(true) }
        reject { $0.nodes[4].parameters["alpha"] = .float(0.75) }
        reject { $0.nodes[4].parameters["emissionStrength"] = .float(1) }
        reject { $0.nodes[4].parameters["roughness"] = .float(.infinity) }
        reject { $0.nodes[3].parameters["colorA"] = .color([.nan, 0, 0, 1]) }
        reject { $0.nodes[2].parameters["fac"] = .string("0.5") }
        reject { $0.links[0].fromSocket = "Object" }
        reject { $0.links[1].fromSocket = "Color" }
        reject { $0.links[1].fromSocket = "Unknown" }
        reject { $0.links[2].toSocket = "Metallic" }
        reject { $0.links[2] = $0.links[1] }
        reject { $0.links.append(wire($0.nodes[0], "UV", $0.nodes[1], "Scale")) }
        reject { $0.nodes.append(node(.value)) }
        reject { $0.maps = ShaderNodeMaps() }
        reject { $0.colorGroup = NodeGraphID() }
    }

    func testBlenderNoiseGraphCannotLeakIntoLegacyPaths() throws {
        for graph in [grainGraph(), grainGraphWithMidpoint()] {
            XCTAssertTrue(graph.needsMaterialNodes)
            XCTAssertThrowsError(try graph.validateNodes())
            XCTAssertThrowsError(try MaterialNodeProgram(graph, roots: [.output(graph.nodes[1].id)]))
            XCTAssertThrowsError(try ShaderGraphCompiler.compileToMSL(graph: graph).get())
            XCTAssertThrowsError(try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: 8, height: 8).get())
        }
        // Check compilation with no ramp or nonstandard numeric settings to block it incidentally.
        let noise = node(.noiseTexture)
        XCTAssertNil(noise.parameters["sampling"])
        XCTAssertEqual(noise.parameters["detail"], .int(4))
        XCTAssertEqual(noise.parameters["scale"], .float(8))
        let surface = node(.principledOutput)
        var simple = ShaderNodeGraph(nodes: [noise, surface], links: [wire(noise, "Fac", surface, "Roughness")])
        let old = try ShaderGraphCompiler.compileToMSL(graph: simple).get()
        simple.nodes[0].parameters["sampling"] = .string("native")
        XCTAssertEqual(try ShaderGraphCompiler.compileToMSL(graph: simple).get(), old)
        XCTAssertFalse(simple.needsMaterialNodes)
        for bad: NodeValue in [.string("blender"), .string("unknown"), .bool(true)] {
            simple.nodes[0].parameters["sampling"] = bad
            XCTAssertThrowsError(try simple.validateNodes())
            XCTAssertThrowsError(try ShaderGraphCompiler.compileToMSL(graph: simple).get())
        }
    }

    private func sharedGrain(_ left: MeshHandle, _ right: MeshHandle) -> (DocumentSnapshot, MaterialID) {
        var doc = DocumentSnapshot.makeEmpty()
        let material = MaterialResource(name: "Shared Grain")
        doc.materials[material.id] = material
        for (name, mesh) in [("Left", left), ("Right", right)] {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID,
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
        }
        return (doc, material.id)
    }

    func testBlenderNoisePreflightResolvesEveryNamedMap() throws {
        // Both named maps have ID 1, in different list positions. Neither is the edit map.
        func plane(_ v: Float) throws -> MeshHandle {
            try MeshHandle.plane().addingUVLayer(name: "Grain", coordinates: [[0.125, v], [1, 0], [1, 1], [0, 1]])
        }
        let left = try plane(0.75), right = try plane(0.25).movingLayer(1, to: 0)
        var (doc, id) = sharedGrain(left, right)
        let graph = grainGraph()
        let plan = try BlenderNoisePreflight(graph, uvMap: "Grain", for: id, in: doc)
        XCTAssertEqual(plan.uvLayerID, 1)
        var native = graph
        native.nodes[1].parameters["sampling"] = nil
        XCTAssertThrowsError(try BlenderNoisePreflight(native, uvMap: "Grain", for: id, in: doc))
        XCTAssertEqual(plan.layers, [left.meshID: 1, right.meshID: 1])
        let inputs = try [left, right].map { mesh -> SIMD2<Float> in
            let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: plan.uvLayerID)?.first)
            return [uv.x, 1 - uv.y]
        }
        let samples = try plan.program.samples(at: inputs)
        XCTAssertEqual(samples[0].roughness, 0.541768074, accuracy: 1e-6)
        XCTAssertEqual(samples[1].roughness, 0.437167674, accuracy: 1e-6)
        doc.objectOrder.reverse()
        doc.revision += 1
        try plan.validate(graph, uvMap: "Grain", for: id, in: doc)
        XCTAssertNil(doc.materials[id]?.shaderGraph)
        XCTAssertTrue(doc.images.isEmpty)
    }

    func testBlenderNoisePreflightRequiresCompatibleRenderMapsWhenNumbersDiffer() throws {
        let left = MeshHandle.plane()
        let right = try MeshHandle.plane().renamingLayer(0, name: "Other").addingUVLayer(name: "UVMap")
        var (doc, id) = sharedGrain(left, right)
        let graph = grainGraph()
        func resolve() throws -> BlenderNoisePreflight {
            try BlenderNoisePreflight(graph, uvMap: "UVMap", for: id, in: doc)
        }
        XCTAssertThrowsError(try resolve())
        doc.meshes[right.meshID] = try right.settingRenderUVLayer(1)
        let plan = try resolve()
        XCTAssertNil(plan.uvLayerID)
        XCTAssertEqual(plan.layers, [left.meshID: 0, right.meshID: 1])
        doc.meshes[right.meshID] = right
        XCTAssertThrowsError(try plan.validate(graph, uvMap: "UVMap", for: id, in: doc))
        doc.meshes[right.meshID] = try right.renamingLayer(1, name: "Wrong")
        XCTAssertThrowsError(try resolve())
        doc.meshes[right.meshID] = nil
        XCTAssertThrowsError(try resolve())
        doc.meshes[right.meshID] = MeshHandle.empty(id: right.meshID)
        XCTAssertThrowsError(try resolve())
        doc.meshes[right.meshID] = try right.settingRenderUVLayer(1).replacingUVLayer(1, coordinates: [[0, 0], [1, 0], [1, 1], [0, 1.5]])
        XCTAssertThrowsError(try resolve())
        doc.objects.removeAll()
        XCTAssertThrowsError(try resolve())
    }

    func testBlenderNoisePreflightChecksUnmappedCornersOnTheSelectedLayerOnly() throws {
        // Missing imported UV data still supplies a full array of zero coordinates.
        let bare = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]],
                                               faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        let right = try bare.addingUVLayer(name: "Detail", coordinates: [[0, 0], [1, 0], [0, 1]])
        let left = try MeshHandle.plane().addingUVLayer(name: "Detail")
        var (doc, id) = sharedGrain(left, right)
        let graph = grainGraph()
        XCTAssertThrowsError(try BlenderNoisePreflight(graph, uvMap: "UVMap", for: id, in: doc))
        XCTAssertNoThrow(try BlenderNoisePreflight(graph, uvMap: "Detail", for: id, in: doc))
        doc.meshes[right.meshID] = try right.activatingUVLayer(1)
        XCTAssertThrowsError(try BlenderNoisePreflight(graph, uvMap: "UVMap", for: id, in: doc))
        XCTAssertNoThrow(try BlenderNoisePreflight(graph, uvMap: "Detail", for: id, in: doc))
    }

    func testBlenderNoisePreflightChecksBothBindingsAndTheirImages() throws {
        let left = try MeshHandle.plane().addingUVLayer(name: "Other")
        var (doc, id) = sharedGrain(left, try MeshHandle.plane().addingUVLayer(name: "Other"))
        let graph = grainGraph()
        func packed(_ red: UInt8, id: ImageID = ImageID()) throws -> PolyCore.ImageResource {
            let bytes = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([red, 0, 0, 255]), width: 1, height: 1).get()
            return ImageResource(id: id, name: "Packed.png", format: .png, width: 1, height: 1, encodedBytes: bytes)
        }
        let image = try packed(32)
        func resolve() throws -> BlenderNoisePreflight {
            try BlenderNoisePreflight(graph, uvMap: "UVMap", for: id, in: doc)
        }
        doc.materials[id]?.baseColorTexture = TextureBinding(imageID: image.id)
        XCTAssertThrowsError(try resolve())
        doc.images[image.id] = image
        doc.materials[id]?.metallicRoughnessTexture = TextureBinding(imageID: image.id, uvLayerID: 1)
        XCTAssertThrowsError(try resolve())
        doc.materials[id]?.metallicRoughnessTexture?.uvLayerID = 0
        let plan = try resolve()
        XCTAssertEqual(plan.uvLayerID, 0)
        XCTAssertEqual(doc.images[image.id], image)
        doc.materials[id]?.baseColorTexture?.udimTiles = [1001: image.id]
        XCTAssertThrowsError(try resolve())
        doc.materials[id]?.baseColorTexture?.udimTiles = nil
        // A valid replacement under the old image ID is a new dependency.
        doc.images[image.id] = try packed(128, id: image.id)
        XCTAssertNoThrow(try resolve())
        XCTAssertThrowsError(try plan.validate(graph, uvMap: "UVMap", for: id, in: doc))
        doc.images[image.id] = image
        try plan.validate(graph, uvMap: "UVMap", for: id, in: doc)
        doc.images[image.id]?.isMissingOrCorrupt = true
        XCTAssertThrowsError(try resolve())
        XCTAssertThrowsError(try plan.validate(graph, uvMap: "UVMap", for: id, in: doc))
    }

    func testBlenderNoisePreflightRejectsStaleInputsAtTheSameRevision() throws {
        let left = MeshHandle.plane(), right = MeshHandle.plane()
        let (doc, id) = sharedGrain(left, right)
        let graph = grainGraph(), plan = try BlenderNoisePreflight(graph, uvMap: "UVMap", for: id, in: doc)
        var edit = graph
        edit.nodes[1].parameters["scale"] = .float(9.5)
        XCTAssertThrowsError(try plan.validate(edit, uvMap: "UVMap", for: id, in: doc))
        XCTAssertThrowsError(try plan.validate(graph, uvMap: "Other", for: id, in: doc))
        func stale(_ change: (inout DocumentSnapshot) throws -> Void, line: UInt = #line) throws {
            var next = doc
            try change(&next)
            XCTAssertThrowsError(try plan.validate(graph, uvMap: "UVMap", for: id, in: next), line: line)
        }
        try stale { $0.documentID = DocumentID() }
        try stale { $0.materials[id]?.metallicFactor = 0.75 }
        try stale { $0.objects[doc.objectOrder[1]] = nil }
        try stale { next in
            let copy = SceneObject(name: "Instance", collectionID: next.rootCollectionID,
                                   kind: .mesh(.init(meshID: right.meshID, materialSlots: [id])))
            next.objects[copy.id] = copy
            next.objectOrder.append(copy.id)
        }
        try stale { $0.objects[doc.objectOrder[0]]?.kind = .mesh(.init(meshID: right.meshID, materialSlots: [id])) }
        try stale { $0.meshes[left.meshID] = try left.replacingUVLayer(0, coordinates: [[0.125, 0.75], [1, 0], [1, 1], [0, 1]]) }
        try plan.validate(graph, uvMap: "UVMap", for: id, in: doc)
    }

    func testBlenderNoiseGraphCannotBecomeLiveBeforeStorageSupport() throws {
        let (doc, id, _) = try scene(ShaderNodeGraph())
        for graph in [grainGraph(), grainGraphWithMidpoint()] {
            var material = try XCTUnwrap(doc.materials[id])
            material.shaderGraph = graph
            XCTAssertThrowsError(try apply(.setShaderGraph(materialID: id, graph: graph), doc))
            XCTAssertThrowsError(try apply(.createMaterial(material: MaterialResource(shaderGraph: graph)), doc))
            XCTAssertThrowsError(try apply(.updateMaterial(material: material), doc))
            XCTAssertThrowsError(try apply(.setMaterialNodes(material: material, images: []), doc))
            XCTAssertThrowsError(try MaterialNodeBaker.bake(graph, for: id, in: doc, resolution: 8))
            XCTAssertTrue(MaterialNodeBaker.pictures(of: graph, images: [:]).isEmpty)
        }
    }

    func testBlenderVoronoiMatchesCycles() throws {
        // First texel in the 128² Cycles references in Scripts/Parity/voronoi_blender.py.
        let p = SIMD3<Float>(-0.49609375, -0.49609375, 0.17) * 3.7
        let cases: [(NodePattern.Feature, NodePattern.Metric, Float, Float)] = [
            (.f1, .euclidean, 1, 0.72640651), (.f1, .manhattan, 1, 1.03829396),
            (.f2, .chebychev, 0.65, 0.58798641), (.f2, .euclidean, 1, 0.73275644),
            (.edge, .euclidean, 1, 0.00416211), (.edge, .euclidean, 0.65, 0.17020646),
            (.smooth, .euclidean, 1, 0.66529685), (.smooth, .manhattan, 0.65, 0.80924708)
        ]
        for (feature, metric, amount, expected) in cases {
            let sample = NodePattern.blenderCells(p, feature: feature, metric: metric, randomness: amount, softness: 0.5)
            XCTAssertEqual(sample.distance, expected, accuracy: 0.000005)
        }
        let nearest = NodePattern.blenderCells(p, feature: .f1, metric: .euclidean, randomness: 1, softness: 0)
        XCTAssertLessThan(simd_distance(nearest.color, [0.49246633, 0.28048876, 0.87927157]), 0.000005)
        XCTAssertEqual(simd_distance(nearest.position, p), nearest.distance, accuracy: 0.000005)
        let sharp = NodePattern.blenderCells(p, feature: .smooth, metric: .euclidean, randomness: 1, softness: 0)
        XCTAssertEqual(sharp.position, nearest.position)
        let lattice = NodePattern.blenderCells([0.1, 0.1, 0.1], feature: .f1, metric: .euclidean, randomness: 0, softness: 0)
        XCTAssertEqual(lattice.position, .zero)
    }

    func testVoronoiSamplingUsesBakedMetalMaps() throws {
        func graph(_ style: String) -> ShaderNodeGraph {
            let cells = node(.voronoiTexture, ["sampling": .string(style)]), surface = node(.principledOutput)
            return ShaderNodeGraph(name: "Cells", nodes: [cells, surface], links: [wire(cells, "Color", surface, "BaseColor")])
        }
        let blender = graph("blender")
        XCTAssertThrowsError(try ShaderGraphCompiler.compileToMSL(graph: blender).get())
        let baked = try ShaderGraphCompiler.bakeProceduralMaps(graph: blender, width: 16, height: 16).get()
        let other = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph("native"), width: 16, height: 16).get()
        XCTAssertTrue(baked.compiledMSL.isEmpty)
        XCTAssertNotEqual(baked.baseColorPNG, other.baseColorPNG)
    }

    func testBlenderWaveSpacingMatchesCycles() throws {
        // First texel of the independent 128² Cycles sheets in Scripts/Parity/waves_blender.py.
        let cases: [(String, String, String, Float)] = [
            ("bands", "x", "sine", 0.08128461), ("bands", "diagonal", "triangle", 0.1862278),
            ("bands", "z", "saw", 0.93691683), ("rings", "x", "triangle", 0.22198868),
            ("rings", "z", "sine", 0.33833021), ("rings", "diagonal", "saw", 0.43671036)
        ]
        for (kind, direction, profile, expected) in cases {
            let wave = node(.waveTexture, ["spacing": .string("blender"), "type": .string(kind), "direction": .string(direction),
                                          "profile": .string(profile), "scale": .float(3.7), "phase": .float(-0.41), "distortion": .float(0)])
            let uv = node(.texCoord)
            let graph = ShaderNodeGraph(name: "Wave", nodes: [uv, wave], links: [wire(uv, "UV", wave, "Vector")])
            let program = try MaterialNodeProgram(graph, roots: [.output(wave.id)])
            let register = try XCTUnwrap(program.roots[.output(wave.id)]).register
            program.withFrame { frame in
                frame.count = 1
                frame[NodeInput.uv][0] = [-0.49609375, -0.49609375, 0.17, 1]
                program.run(frame)
                XCTAssertEqual(frame[register][0].x, expected, accuracy: 0.000005, "Wave \(kind) \(direction) \(profile)")
            }
        }
    }

    func testBlenderSpacingUsesTheBakedMapAndNeverTheOlderMetalWave() throws {
        let wave = node(.waveTexture, ["spacing": .string("blender"), "distortion": .float(0)])
        let surface = node(.principledOutput)
        let graph = ShaderNodeGraph(name: "New spacing", nodes: [wave, surface], links: [wire(wave, "Color", surface, "BaseColor")])
        XCTAssertThrowsError(try ShaderGraphCompiler.compileToMSL(graph: graph).get())
        let baked = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: 16, height: 16).get()
        XCTAssertTrue(baked.compiledMSL.isEmpty)
        XCTAssertFalse(baked.baseColorPNG.isEmpty)
    }

    func testMathVectorAndColorResults() throws {
        func math(_ op: String, _ a: Double, _ b: Double = 0, _ c: Double = 0) throws -> Float {
            try result(node(.math, ["operation": .string(op), "valueA": .float(a), "valueB": .float(b), "valueC": .float(c)])).x
        }
        let cases: [(String, Double, Double, Double, Float)] = [
            ("add", 2, 3, 0, 5), ("divide", 1, 0, 0, 0), ("multiplyAdd", 2, 3, 4, 10), ("logarithm", 8, 2, 0, 3), ("sqrt", 9, 0, 0, 3), ("inverseSqrt", 4, 0, 0, 0.5),
            ("lessThan", 1, 2, 0, 1), ("greaterThan", 1, 2, 0, 0), ("sign", -3, 0, 0, -1), ("compare", 1, 1.05, 0.1, 1), ("smoothMin", 1, 5, 0.5, 1),
            ("smoothMax", 1, 5, 0.5, 5), ("round", 1.5, 0, 0, 2), ("truncate", -1.5, 0, 0, -1), ("fraction", -0.25, 0, 0, 0.75), ("modulo", -5, 3, 0, -2),
            ("flooredModulo", -5, 3, 0, 1), ("wrap", 5.5, 2, 0, 1.5), ("snap", 7, 2, 0, 6), ("pingpong", 3, 2, 0, 1), ("arctan2", 1, 1, 0, .pi / 4),
            ("radians", 180, 0, 0, .pi), ("degrees", .pi, 0, 0, 180), ("invert", 0.25, 0, 0, 0.75), ("exponent", 200, 0, 0, 0)
        ]
        for (op, a, b, c, expected) in cases { XCTAssertEqual(try math(op, a, b, c), expected, accuracy: 1e-4, op) }
        for operation in ShaderNodeKind.mathOperations { XCTAssertNotNil(NodePattern.Sum(rawValue: operation.value.lowercased()), operation.value) }
        for operation in ShaderNodeKind.vectorOperations { XCTAssertNotNil(NodePattern.VectorSum(rawValue: operation.value), operation.value) }
        for mode in ShaderNodeKind.mixModes { XCTAssertNotNil(NodePattern.Blend(rawValue: mode.0), mode.0) }

        let cross = try result(node(.vectorMath, ["operation": .string("cross"), "vectorA": .vec3([1, 0, 0]), "vectorB": .vec3([0, 1, 0])]))
        XCTAssertEqual(cross, SIMD4(0, 0, 1, 1))
        func mixed(_ mode: String) throws -> SIMD4<Float> {
            try result(node(.mixColor, ["mode": .string(mode), "fac": .float(1), "colorA": .color([0.2, 0.6, 1, 1]), "colorB": .color([0.5, 0.5, 0.25, 1])]))
        }
        for (mode, expected) in [("overlay", SIMD3<Float>(0.2, 0.6, 1)), ("difference", [0.3, 0.1, 0.75]), ("darken", [0.2, 0.5, 0.25]), ("subtract", [-0.3, 0.1, 0.75]),
                                 ("divide", [0.4, 1.2, 4]), ("burn", [0, 0.2, 1]), ("dodge", [0.4, 1, 1]), ("linearLight", [0.2, 0.6, 0.5])] {
            let c = try mixed(mode)
            XCTAssertLessThan(simd_length(SIMD3(c.x, c.y, c.z) - expected), 1e-4, "\(mode) \(c)")
            XCTAssertEqual(c.w, 1, accuracy: 1e-6)
        }
        for c in [SIMD3<Float>(0.2, 0.6, 1), [1, 0, 0], [0.3, 0.3, 0.3], [0.9, 0.1, 0.8]] {
            XCTAssertLessThan(simd_length(NodePattern.rgb(NodePattern.hsv(c)) - c), 1e-5)
        }
        let red = try result(node(.hueSaturation, ["hue": .float(0.5 + 1.0 / 3), "color": .color([1, 0, 0, 1])]))
        XCTAssertLessThan(simd_length(red - SIMD4(0, 1, 0, 1)), 1e-4, "A third of the circle turns red into green.")
        let turned = try result(node(.mapRange, ["value": .float(5), "fromMin": .float(0), "fromMax": .float(10), "toMin": .float(1), "toMax": .float(3)]))
        XCTAssertEqual(turned.x, 2, accuracy: 1e-5)
        var curved = node(.colorCurves, ["color": .color([0.5, 0.5, 0.5, 1])])
        curved.curves[.red] = [[0, 0], [0.5, 0.8], [1, 1]]
        let bent = try result(curved)
        XCTAssertEqual(bent.x, 0.8, accuracy: 1e-3)
        XCTAssertEqual(bent.y, 0.5, accuracy: 1e-3)
    }

    func testRampsWithManyStops() throws {
        func at(_ x: Double, _ blend: String) throws -> Float {
            var ramp = node(.colorRamp, ["fac": .float(x), "interpolation": .string(blend)])
            ramp.ramp = ShaderColorRamp(stops: [.init(0, [0, 0, 0, 1]), .init(0.5, [1, 1, 1, 1]), .init(1, [0.2, 0.2, 0.2, 1])])
            return try result(ramp).x
        }
        XCTAssertEqual(try at(0.25, "linear"), 0.5, accuracy: 1e-5)
        XCTAssertEqual(try at(0.75, "linear"), 0.6, accuracy: 1e-5)
        XCTAssertEqual(try at(0.49, "constant"), 0)
        XCTAssertEqual(try at(0.5, "constant"), 1)
        XCTAssertEqual(try at(0.125, "ease"), 0.15625, accuracy: 1e-5)
    }

    // MARK: Surface

    func testConstantsNeedNoImages() throws {
        let surface = node(.principledOutput, ["baseColor": .color([0.2, 0.4, 0.6, 1]), "metallic": .float(1), "alpha": .float(0.5),
                                               "emission": .color([1, 0.5, 0, 1]), "emissionStrength": .float(3)])
        let gray = node(.value, ["value": .float(0.25)])
        let graph = ShaderNodeGraph(name: "Plain", nodes: [surface, gray], links: [wire(gray, "Value", surface, "Roughness")])
        let (snapshot, id, _) = try scene(graph)
        let result = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 32)
        XCTAssertTrue(result.images.isEmpty)
        XCTAssertLessThan(simd_length(result.material.baseColorFactor - SIMD4(0.2, 0.4, 0.6, 0.5)), 1e-6)
        XCTAssertEqual(result.material.roughnessFactor, 0.25, accuracy: 1e-6)
        XCTAssertEqual(result.material.metallicFactor, 1)
        XCTAssertLessThan(simd_length(result.material.emissiveFactor - SIMD3(3, 1.5, 0)), 1e-6)
        XCTAssertEqual(result.material.alphaMode, .blend)
    }

    func testGlowColorsAboveOneAreNotClipped() throws {
        let ramp = node(.gradientTexture), power = node(.math, ["operation": .string("multiply"), "valueB": .float(8)])
        let surface = node(.principledOutput, ["emissionStrength": .float(2)])
        let graph = ShaderNodeGraph(name: "Bright", nodes: [ramp, power, surface], links: [
            wire(ramp, "Fac", power, "ValueA"), wire(power, "Value", surface, "Emission")])
        let (snapshot, id, _) = try scene(graph)
        let result = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 64)
        XCTAssertEqual(result.material.emissiveFactor.x, 16 * 63.5 / 64, accuracy: 1e-3)
    }

    func testGlowOpacityAndTakingThemBack() throws {
        let ramp = node(.gradientTexture), power = node(.math, ["operation": .string("multiply"), "valueB": .float(8)]), surface = node(.principledOutput)
        let graph = ShaderNodeGraph(name: "Glow", nodes: [ramp, power, surface], links: [
            wire(ramp, "Fac", power, "ValueA"), wire(power, "Value", surface, "EmissionStrength"), wire(ramp, "Fac", surface, "Alpha")])
        var (snapshot, id, _) = try scene(graph)
        let result = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 64)
        XCTAssertEqual(result.material.emissiveFactor.x, 8 * 63.5 / 64, accuracy: 1e-3, "The brightest point sets the factor.")
        XCTAssertNotNil(result.material.emissiveTexture)
        XCTAssertEqual(result.material.alphaMode, .blend)
        let color = try XCTUnwrap(result.images.first { $0.id == result.material.baseColorTexture?.imageID })
        let bytes = try pixels(color.encodedBytes, srgb: true)
        XCTAssertLessThan(bytes[3], 5)
        XCTAssertGreaterThan(bytes[63 * 4 + 3], 250)
        snapshot = try apply(result.command(), snapshot)
        let bare = ShaderNodeGraph(name: "Bare", nodes: [surface], links: [])
        let cleared = try MaterialNodeBaker.bake(bare, for: id, in: snapshot, resolution: 64)
        XCTAssertNil(cleared.material.emissiveTexture)
        XCTAssertEqual(cleared.material.emissiveFactor, .zero)
        XCTAssertEqual(cleared.material.alphaMode, .opaque)
        snapshot = try apply(cleared.command(), snapshot)
        XCTAssertTrue(snapshot.images.isEmpty, "Images that nothing shows are gone.")
    }

    func testBumpsLeanAwayFromRisingGround() throws {
        // Height grows to the right by one, times 0.1 m, over one meter.
        let ramp = node(.gradientTexture), bump = node(.bump, ["strength": .float(1), "distance": .float(0.1)]), surface = node(.principledOutput)
        let graph = ShaderNodeGraph(name: "Slope", nodes: [ramp, bump, surface], links: [wire(ramp, "Fac", bump, "Height"), wire(bump, "Normal", surface, "Normal")])
        let (snapshot, id, _) = try scene(graph)
        let result = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 32)
        let bytes = try pixels(try XCTUnwrap(result.images.first { $0.id == result.material.normalTexture?.imageID }).encodedBytes, srgb: false)
        let i = (16 * 32 + 10) * 4, expected = -0.1 / (1.01 as Double).squareRoot()
        XCTAssertEqual(Double(bytes[i]) / 255 * 2 - 1, expected, accuracy: 0.01)
        XCTAssertEqual(Double(bytes[i + 1]) / 255 * 2 - 1, 0, accuracy: 0.01)
    }

    func testCancelledWorkStops() async throws {
        let graph = MaterialNodeStarter.rust.graph()
        let (snapshot, id, _) = try scene(graph)
        let task = Task.detached { try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 2048) }
        task.cancel()
        do { _ = try await task.value; XCTFail("The bake went on.") } catch is CancellationError {}
    }

    func testUnchangedImagesKeepTheirIdentity() throws {
        var graph = MaterialNodeStarter.bricks.graph()
        var (snapshot, id, _) = try scene(graph)
        let first = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 64)
        XCTAssertEqual(first.images.count, 2)
        snapshot = try apply(first.command(), snapshot)
        graph = try XCTUnwrap(snapshot.materials[id]?.shaderGraph)
        let i = try XCTUnwrap(graph.nodes.firstIndex { $0.kind == .principledOutput })
        graph.nodes[i].parameters["roughness"] = .float(0.3)
        let second = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 64)
        XCTAssertTrue(second.images.isEmpty)
        XCTAssertEqual(second.material.baseColorTexture, first.material.baseColorTexture)
        XCTAssertEqual(second.material.roughnessFactor, 0.3, accuracy: 1e-6)
        // Taking the nodes off keeps the images.
        snapshot = try apply(try MaterialNodeBaker.detach(id, in: snapshot), snapshot)
        XCTAssertNil(snapshot.materials[id]?.shaderGraph)
        XCTAssertEqual(snapshot.images.count, 2)
    }

    func testPicturesOfImagesAndMissingPictures() throws {
        var bytes = [UInt8]()
        for y in 0..<8 { for x in 0..<8 { bytes += x < 4 ? [255, 0, 0, 255] : [0, 0, UInt8(y * 30), 128] } }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: 8, height: 8, isSRGB: true, preserveAlpha: true).get()
        let image = ImageResource(name: "Half.png", format: .png, width: 8, height: 8, encodedBytes: png)
        var picture = node(.imageTexture)
        let surface = node(.principledOutput)
        func graph() -> ShaderNodeGraph { ShaderNodeGraph(name: "Picture", nodes: [picture, surface], links: [wire(picture, "Color", surface, "BaseColor")]) }
        var (snapshot, id, _) = try scene(graph())
        XCTAssertEqual(try MaterialNodeBaker.bake(graph(), for: id, in: snapshot, resolution: 32).notes.count, 1)
        snapshot = try apply(.addImage(image: image), snapshot)
        picture.texture = TextureBinding(imageID: image.id)
        let result = try MaterialNodeBaker.bake(graph(), for: id, in: snapshot, resolution: 8)
        XCTAssertEqual(result.notes, [])
        let out = try pixels(result.images[0].encodedBytes, srgb: true)
        XCTAssertEqual(Array(out[4..<7]), [255, 0, 0])
        XCTAssertEqual(Int(out[(7 * 8 + 5) * 4 + 2]), 210, accuracy: 2, "Rows keep their order.")
        let shown = MaterialNodeBaker.pictures(of: graph(), images: snapshot.images, side: 16)
        XCTAssertEqual(shown.count, 2)
        XCTAssertEqual(shown[picture.id]?.count, 16 * 16 * 4)
    }

    // MARK: Following a shape

    func testPatternsCrossSeamsOnACube() throws {
        var graph = MaterialNodeStarter.marble.graph()
        var (snapshot, id, object) = try scene(graph)
        graph.maps = ShaderNodeMaps(resolution: 1024, surface: .init(objectID: object))
        let result = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, unwrap: true)
        snapshot = try apply(result.command(), snapshot)
        XCTAssertEqual(MaterialNodeBaker.surfaceState(of: id, in: snapshot), .current)
        let live = try XCTUnwrap(snapshot.materials[id]), binding = try XCTUnwrap(live.baseColorTexture)
        let map = try XCTUnwrap(snapshot.images[binding.imageID]), rgba = try XCTUnwrap(ColorService.decodeRGBA8(data: map.encodedBytes, isSRGB: true))
        let picture = MaterialMap(width: rgba.width, height: rgba.height, pixels: rgba.bytes, srgb: true)
        let mesh = try XCTUnwrap(snapshot.meshes[try XCTUnwrap(snapshot.objects[object]?.kind.meshData).meshID])
        let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: binding.uvLayerID))
        // The same place on an edge looks the same from both faces.
        var sides = [UInt64: [(UInt64, SIMD4<Double>)]]()
        let corners = mesh.corners
        for face in mesh.faces {
            let first = Int(face.cornerStart), count = Int(face.cornerCount)
            for k in 0..<count {
                let a = first + k, b = first + (k + 1) % count, middle = (uv[a] + uv[b]) / 2
                sides[corners[a].edgeID, default: []].append((corners[a].vertexID, picture.sample(SIMD2(Double(middle.x), Double(middle.y)), binding)))
            }
        }
        XCTAssertEqual(sides.count, 12)
        for pair in sides.values { XCTAssertLessThan(simd_length(pair[0].1 - pair[1].1), 0.08) }

        // A changed shape asks for an update, and a removed one says so.
        let meshID = try XCTUnwrap(snapshot.objects[object]?.kind.meshData).meshID
        let old = try XCTUnwrap(snapshot.meshes[meshID])
        let moved = try old.transformVertices(vertexIDs: [try XCTUnwrap(old.vertices.first).id], transform: simd_double4x4(diagonal: [2, 2, 2, 1]), pivot: .zero).get().mesh
        let changed = try apply(.replaceMesh(meshID: meshID, newMesh: moved, label: "Move"), snapshot)
        XCTAssertEqual(MaterialNodeBaker.surfaceState(of: id, in: changed), .outOfDate)
        guard case .missing = MaterialNodeBaker.surfaceState(of: id, in: try apply(.deleteObjects(objectIDs: [object], keepChildren: false), snapshot)) else { return XCTFail("The object is gone.") }
    }

    func testAnObjectWithoutUVsAsksFirst() throws {
        var graph = MaterialNodeStarter.oak.graph()
        let (snapshot, id, object) = try scene(graph)
        graph.maps = ShaderNodeMaps(resolution: 256, surface: .init(objectID: object))
        do {
            _ = try MaterialNodeBaker.bake(graph, for: id, in: snapshot)
            XCTFail("The faces of a new cube share one place in its UV map.")
        } catch let error as MaterialNodeBaker.NeedsUnwrap {
            XCTAssertEqual(error.objectID, object)
            XCTAssertNotNil(try MaterialNodeBaker.bake(graph, for: id, in: snapshot, unwrap: true).unwrap)
        }
    }

    func testReadyMaterialsFollowOnlyAShapeThatIsReady() throws {
        let graph = MaterialNodeStarter.marble.graph(), ready = MeshHandle.uvSphere(radius: 1, segments: 16, rings: 8)
        var (snapshot, id, object) = try scene(graph, mesh: ready)
        XCTAssertEqual(MaterialNodeBaker.startingSurface(object, material: id, in: snapshot)?.objectID, object)
        let other = SceneObject(name: "Other", collectionID: snapshot.rootCollectionID, kind: .mesh(.init(meshID: ready.meshID, materialSlots: [id])))
        snapshot = try apply(.addObject(object: other, mesh: nil), snapshot)
        XCTAssertNil(MaterialNodeBaker.startingSurface(object, material: id, in: snapshot), "Two objects share the material.")
        (snapshot, id, object) = try scene(graph)
        XCTAssertNil(MaterialNodeBaker.startingSurface(object, material: id, in: snapshot), "A new cube would first need a UV map.")
    }

    func testStartersBakeAndDiffer() throws {
        var seen = Set<Data>()
        for starter in MaterialNodeStarter.allCases {
            let graph = starter.graph()
            XCTAssertNoThrow(try graph.validateNodes())
            let (snapshot, id, _) = try scene(graph)
            let result = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: 64)
            XCTAssertEqual(result.notes, [], starter.title)
            let color = try XCTUnwrap(result.images.first { $0.id == result.material.baseColorTexture?.imageID }, starter.title)
            seen.insert(color.encodedBytes)
            for a in graph.nodes { for b in graph.nodes where a.id != b.id { XCTAssertNotEqual(a.canvasPosition, b.canvasPosition, starter.title) } }
        }
        XCTAssertEqual(seen.count, MaterialNodeStarter.allCases.count)
    }

    /// The half of a ball that faces the viewer, seen straight on by its UV map, and a speck at the back so that it measures as a whole ball.
    private func frontOfABall() throws -> MeshHandle {
        let n = 48, side = n + 1
        var points = [SIMD3<Double>](), places = [SIMD2<Float>](), faces = [UInt32]()
        for y in 0..<side {
            for x in 0..<side {
                let square = SIMD2(Float(x), Float(y)) / Float(n) * 2 - 1
                let p = SIMD2(square.x * (1 - square.y * square.y / 2).squareRoot(), square.y * (1 - square.x * square.x / 2).squareRoot())
                points.append(SIMD3(Double(p.x), Double(p.y), Double(max(0, 1 - simd_length_squared(p)).squareRoot())))
                places.append(SIMD2(0.5 + 0.49 * p.x, 0.5 - 0.49 * p.y))
            }
        }
        for y in 0..<n {
            for x in 0..<n { faces += [y * side + x, y * side + x + 1, (y + 1) * side + x + 1, (y + 1) * side + x].map(UInt32.init) }
        }
        let back = UInt32(points.count)
        points += [SIMD3(0, 0, -1), SIMD3(0.01, 0, -1), SIMD3(0, 0.01, -1)]
        places += [SIMD2(0.001, 0.001), SIMD2(0.01, 0.001), SIMD2(0.001, 0.01)]
        faces += [back, back + 1, back + 2]
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: n * n) + [3], faceVertexIndices: faces,
                                           cornerUVs: faces.map { places[Int($0)] }).get().mesh
    }

    /// Prints speeds and draws the ready materials in one picture, lit from the upper left, when NODE_SHEET names a file.
    func testSheetOfReadyMaterials() throws {
        guard let file = ProcessInfo.processInfo.environment["NODE_SHEET"] else { throw XCTSkip("Only for looking.") }
        let size = 256, columns = 4, rows = (MaterialNodeStarter.allCases.count + 3) / 4, light = simd_normalize(SIMD3<Double>(-0.5, -0.6, 0.65))
        var sheet = [UInt8](repeating: 255, count: columns * rows * size * size * 4)
        let round = ProcessInfo.processInfo.environment["NODE_BALL"] != nil, ball = try frontOfABall()
        for (k, starter) in MaterialNodeStarter.allCases.enumerated() {
            var graph = starter.graph()
            let (snapshot, id, object) = try scene(graph, mesh: round ? ball : nil), start = Date()
            if round { graph.maps = ShaderNodeMaps(surface: .init(objectID: object)) }
            let result = try MaterialNodeBaker.bake(graph, for: id, in: snapshot, resolution: size)
            print("PRINT \(starter.rawValue) \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            func part(_ binding: TextureBinding?, srgb: Bool) throws -> [UInt8]? {
                try result.images.first { $0.id == binding?.imageID }.map { try pixels($0.encodedBytes, srgb: srgb) }
            }
            let color = try XCTUnwrap(try part(result.material.baseColorTexture, srgb: true))
            let bumps = try part(result.material.normalTexture, srgb: false), glow = try part(result.material.emissiveTexture, srgb: true)
            for y in 0..<size {
                for x in 0..<size {
                    let i = (y * size + x) * 4, o = ((k / columns * size + y) * columns * size + k % columns * size + x) * 4
                    let n = bumps.map { b in SIMD3(Double(b[i]), Double(b[i + 1]), Double(b[i + 2])) / 127.5 - 1 } ?? SIMD3(0, 0, 1)
                    let shade = 0.25 + 1.1 * max(0, simd_dot(n, light))
                    for c in 0..<3 {
                        let lit = MaterialMap.linear[Int(color[i + c])] * shade + (glow.map { MaterialMap.linear[Int($0[i + c])] * result.material.emissiveFactor[c] } ?? 0)
                        sheet[o + c] = ColorService.linearToSRGB8(Float(min(1, lit)))
                    }
                }
            }
        }
        try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(sheet), width: columns * size, height: rows * size, isSRGB: true, preserveAlpha: false).get().write(to: URL(fileURLWithPath: file))
    }
}

extension MaterialNodeBakeTests {
    private func group() throws -> (DocumentSnapshot, MaterialID, MaterialID) {
        let graph = ShaderNodeGraph.makePreset("marble")
        var (doc, id, _) = try scene(graph)
        doc = try apply(MaterialNodeBaker.bake(graph, for: id, in: doc, resolution: 32).command(), doc)
        var local = ShaderNodeKind.principledOutput.fresh()
        local.parameters["roughness"] = .float(0.75)
        let peer = MaterialResource(name: "Matte", shaderGraph: ShaderNodeGraph(nodes: [local]))
        doc = try apply(.createMaterial(material: peer), doc)
        let linked = try MaterialNodeBaker.linkColor(from: id, to: peer.id, in: doc, resolution: 32)
        return (try apply(linked, doc), id, peer.id)
    }

    func testColorGroupPreviewsAndUndoesAllPeersFromEitherMaterial() throws {
        let (doc, source, peer) = try group()
        let history = TransactionHistory(initialSnapshot: doc)
        var graph = try XCTUnwrap(doc.materials[peer]?.shaderGraph)
        XCTAssertNotNil(graph.colorGroup)
        XCTAssertEqual(graph.colorGroup, doc.materials[source]?.shaderGraph?.colorGroup)
        let finish = ShaderNodeGraph.EdgeFinish(tint: [0.1, 0.9, 0.35, 1])
        graph.addEdgeFinish(finish)
        let preview = try MaterialNodeBaker.bake(graph, for: peer, in: doc, resolution: 32)
        XCTAssertEqual(preview.linked.map(\.material.id), [source])
        let linked = try XCTUnwrap(preview.linked.first)
        XCTAssertEqual(linked.material.shaderGraph?.edgeFinish, finish)
        XCTAssertEqual(try XCTUnwrap(linked.material.baseColorTexture), preview.material.baseColorTexture)
        XCTAssertTrue(linked.images.isEmpty, "One map for a drag across matching flat UVs.")
        XCTAssertEqual(linked.material.roughnessFactor, 0.18, accuracy: 0.001)
        XCTAssertEqual(preview.material.roughnessFactor, 0.75, accuracy: 0.001)
        XCTAssertTrue(history.commit(command: preview.command()).isCommitted)
        let result = history.committedSnapshot
        XCTAssertEqual(result.materials[source]?.shaderGraph?.edgeFinish, finish)
        XCTAssertEqual(result.materials[peer]?.shaderGraph?.edgeFinish, finish)
        _ = history.undo()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), doc.semanticHash())
        _ = history.redo()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), result.semanticHash())
        var reverse = try XCTUnwrap(result.materials[source]?.shaderGraph)
        let ramp = try XCTUnwrap(reverse.nodes.firstIndex { $0.kind == .colorRamp })
        reverse.nodes[ramp].parameters["colorA"] = .color([0.2, 0.4, 0.6, 1])
        let update = try MaterialNodeBaker.bake(reverse, for: source, in: result, resolution: 32)
        XCTAssertEqual(update.linked.map(\.material.id), [peer])
        let updated = try apply(update.command(), result)
        XCTAssertEqual(updated.materials[peer]?.baseColorTexture, updated.materials[source]?.baseColorTexture)
        XCTAssertNotEqual(result.materials[peer]?.baseColorTexture, updated.materials[peer]?.baseColorTexture)
    }

    func testColorGroupUnlinkAndReuseKeepIndependentCopies() throws {
        let (doc, source, peer) = try group()
        let local = try apply(MaterialNodeBaker.unlinkColor(peer, in: doc), doc)
        XCTAssertNil(local.materials[peer]?.shaderGraph?.colorGroup)
        XCTAssertEqual(local.materials[peer]?.baseColorTexture, doc.materials[peer]?.baseColorTexture)
        let from = try XCTUnwrap(doc.materials[source]?.shaderGraph)
        var copy = try XCTUnwrap(doc.materials[peer]?.shaderGraph)
        try copy.reuseColorNodes(from: from)
        XCTAssertNil(copy.colorGroup)
        XCTAssertTrue(try MaterialNodeBaker.bake(copy, for: peer, in: doc, resolution: 32).linked.isEmpty)
        XCTAssertTrue(try MaterialNodeBaker.bake(from, for: source, in: local, resolution: 32).linked.isEmpty)
    }

    func testGroupRejectsSelfLinksAndCyclesAndRespectsLocalOpacity() throws {
        let (doc, source, peer) = try group()
        XCTAssertThrowsError(try MaterialNodeBaker.linkColor(from: source, to: source, in: doc))
        var cycle = try XCTUnwrap(doc.materials[source]?.shaderGraph)
        let node = try XCTUnwrap(cycle.nodes.first { $0.kind == .colorRamp })
        cycle.links.append(wire(node, "Color", node, "Fac"))
        XCTAssertThrowsError(try MaterialNodeBaker.bake(cycle, for: source, in: doc, resolution: 32))
        var target = try XCTUnwrap(doc.materials[peer]?.shaderGraph)
        let surface = try XCTUnwrap(target.nodes.firstIndex { $0.kind == .principledOutput })
        target.nodes[surface].parameters["alpha"] = .float(0.3)
        let translucent = try apply(MaterialNodeBaker.bake(target, for: peer, in: doc, resolution: 32).command(), doc)
        var color = try XCTUnwrap(translucent.materials[source]?.shaderGraph)
        color.addEdgeFinish(.init(tint: [1,0,0,1]))
        let made = try MaterialNodeBaker.bake(color, for: source, in: translucent, resolution: 32)
        let other = try XCTUnwrap(made.linked.first)
        XCTAssertEqual(other.material.baseColorFactor.w, 0.3, accuracy: 0.001)
        XCTAssertNotEqual(other.material.baseColorTexture, made.material.baseColorTexture)
    }
}
