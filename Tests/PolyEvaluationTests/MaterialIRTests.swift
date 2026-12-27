import XCTest
import PolyCore
import PolyEvaluation
import simd

final class MaterialIRTests: XCTestCase {
    private func compile(_ kind: MaterialPreset) throws -> MaterialIR {
        try MaterialIR.compile(material: .init(alphaMode: kind.alphaMode, shaderGraph: kind.graph()))
    }

    func testHairAndFogLimits() throws {
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), quality: .viewport)
        let mesh = try XCTUnwrap(packet.meshes.values.first)
        func limits(_ material: MaterialResource) -> [String] {
            let items = SurfacePreflight.diagnostics(mesh: mesh, material: material, slot: 0, images: [:])
            XCTAssertTrue(items.allSatisfy { $0.code == SurfacePreflight.limitCode && $0.severity == .warning })
            return items.map(\.message)
        }
        for hair in [false, true] {
            for fog in [false, true] {
                var mat = MaterialResource(name: "Test")
                mat.hairRoughness = hair ? 0.3 : 0
                mat.volumeDensity = fog ? 0.1 : 0
                let notes = limits(mat)
                XCTAssertEqual(notes.count, (hair ? 1 : 0) + (fog ? 1 : 0))
                XCTAssertEqual(notes.contains { $0.contains("Metal path tracer") }, hair)
                XCTAssertEqual(notes.contains { $0.contains("Fog") }, fog)
            }
        }
        var combined = MaterialResource(shaderGraph: MaterialPreset.hair.graph())
        combined.hairRoughness = 0.4
        let graph = limits(combined)
        XCTAssertEqual(graph.filter { $0.contains("Metal path tracer") }.count, 1)
    }

    func testClosurePatchesAndSharedGroupEdit() throws {
        let uv = SIMD2<Double>(0.25, 0.5)
        for kind in MaterialPreset.allCases {
            let ir = try compile(kind)
            let sample = ir.evaluate(uv: uv)
            XCTAssertEqual(sample.roughness, [.emission, .world, .rayPortal].contains(kind) ? 0.5 : 0.28, accuracy: 1e-9)
            switch kind {
            case .continuous, .cutout: XCTAssertEqual(sample.opacity, 0.25)
            case .rayPortal: XCTAssertEqual(sample.rayPortal?.offset, [2,0,0])
            case .metal: XCTAssertEqual(sample.metallic, 1)
            case .glass:
                XCTAssertEqual(sample.ior, 1.46)
                XCTAssertEqual(sample.transmission, 1)
                XCTAssertEqual(sample.opacity, 1)
            case .anisotropy: XCTAssertEqual(sample.anisotropy, 0.64, accuracy: 1e-9)
            case .volume: XCTAssertEqual(sample.volumeDensity, 0.64, accuracy: 1e-9)
            case .subsurface: XCTAssertEqual(sample.subsurface, 0.64, accuracy: 1e-9)
            case .hair: XCTAssertEqual(sample.hairRoughness, 0.64, accuracy: 1e-9)
            case .layered: XCTAssertEqual(sample.transmission, 0.64, accuracy: 1e-9)
            case .emission, .world: XCTAssertEqual(sample.emission.z, 0.77 * 0.64, accuracy: 1e-9)
            }
        }
        var graph = MaterialPreset.anisotropy.graph()
        graph.program?.groups[0].nodes[1].value = .float(0.5)
        let material = MaterialResource(shaderGraph: graph)
        let ir = try MaterialIR.compile(material: material)
        let projected = ir.resolvedMaterial(from: material)
        XCTAssertEqual(projected.roughnessFactor, 0.175, accuracy: 1e-9)
        XCTAssertEqual(projected.anisotropy, 0.4, accuracy: 1e-9)
        XCTAssertEqual(projected.shaderGraph, graph)
    }

    func testStraightAlphaGradientAndTextureRoles() throws {
        let material = MaterialResource(alphaMode: .blend, shaderGraph: MaterialPreset.continuous.graph())
        let baked = try ShaderGraphCompiler.bakeMaterial(material, images: [:], width: 8, height: 2)
        let rgba = try XCTUnwrap(ColorService.decodeRGBA8(data: baked.baseColorPNG, isSRGB: true))
        let packed = try XCTUnwrap(ColorService.decodeRGBA8(data: baked.metallicRoughnessPNG, isSRGB: false))
        for i in 0..<8 {
            XCTAssertEqual(Int(rgba.bytes[i * 4 + 3]), (2 * i + 1) * 16, accuracy: 1)
            XCTAssertEqual(Int(rgba.bytes[i * 4 + 2]), Int(ColorService.linearToSRGB8(0.77)), accuracy: 1)
            XCTAssertEqual(Int(packed.bytes[i * 4 + 1]), 71, accuracy: 1)
        }
        var graph = MaterialPreset.metal.graph()
        let binding = TextureBinding(imageID: ImageID())
        for op in [MaterialOp.imageColor, .imageData] {
            graph.program?.nodes[0] = .init("base", op, inputs: ["vector": "uv"], texture: binding)
            let ir = try MaterialIR.compile(material: .init(shaderGraph: graph))
            let c = ir.evaluate(uv: .zero) { _, _ in SIMD4(0.5, 0.5, 0.5, 0.33) }
            XCTAssertEqual(c.baseColor.x, op == .imageColor ? 0.214041 : 0.5, accuracy: 1e-5)
            XCTAssertEqual(c.opacity, 0.33)
        }
        XCTAssertThrowsError(try ShaderGraphCompiler.bakeMaterial(.init(shaderGraph: graph), images: [:]))
    }

    func testTypeSafetyCyclesAndWorkBounds() throws {
        let source = try XCTUnwrap(MaterialPreset.metal.graph().program)
        var graph = source
        let i = try XCTUnwrap(graph.nodes.firstIndex { $0.id == "surface" })
        graph.nodes[i].inputs["opacity"] = "base"
        XCTAssertThrowsError(try graph.lower())
        graph = source
        graph.groups[0].nodes[1] = .init("gain", .group, key: "finish")
        XCTAssertThrowsError(try graph.lower())
        graph = source
        graph.nodes.append(graph.nodes[0])
        XCTAssertThrowsError(try graph.lower())
        graph = source
        graph.groups[0].nodes[1].value = .float(.infinity)
        XCTAssertThrowsError(try graph.lower())
        graph = source
        graph.nodes.append(contentsOf: (0..<257).map { .init("v\($0)", .uv) })
        XCTAssertThrowsError(try graph.lower())
        XCTAssertThrowsError(try ShaderGraphCompiler.bakeMaterial(.init(shaderGraph: MaterialPreset.glass.graph()),
                                                                    images: [:], width: Int.max))
    }

    /// What the live view can't show exactly stays in the report, but a scene with glass or fog opens without a warning.
    func testLimitsOfTheLiveViewAreNoWarnings() {
        func check(_ material: MaterialResource) -> [DiagnosticItem] {
            var scene = DocumentSnapshot.makeDefault()
            scene.materials[material.id] = material
            for (id, object) in scene.objects {
                guard case .mesh(var mesh) = object.kind else { continue }
                mesh.materialSlots = [material.id]
                scene.objects[id]?.kind = .mesh(mesh)
            }
            return SceneEvaluator().evaluate(snapshot: scene, aspectRatio: 1).diagnostics
        }
        let glass = MaterialResource(name: "Glass", baseColorFactor: [1, 1, 1, 0.3], alphaMode: .blend)
        var fog = MaterialResource(name: "Fog")
        fog.volumeDensity = 0.5
        for material in [glass, fog] {
            let found = check(material)
            XCTAssertEqual(found.map(\.code), [SurfacePreflight.limitCode], material.name)
            XCTAssertEqual(found.map(\.severity), [.warning], "Reports keep listing it.")
            XCTAssertTrue(SurfacePreflight.sceneWarnings(found).isEmpty, material.name)
        }
        let lost = MaterialResource(alphaMode: .blend, baseColorTexture: .init(imageID: ImageID(), uvLayerID: 77))
        let found = check(lost)
        XCTAssertTrue(found.contains { $0.code == SurfacePreflight.limitCode })
        XCTAssertTrue(SurfacePreflight.sceneWarnings(found).contains { $0.code == "MATERIAL_UV_MISSING" }, "A real mistake still counts.")
    }
}
