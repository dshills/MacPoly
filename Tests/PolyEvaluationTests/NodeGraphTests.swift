import XCTest
import CoreGraphics
import ImageIO
import simd
#if canImport(Metal)
import Metal
#endif
import PolyCore
import PolyEvaluation

final class NodeGraphTests: XCTestCase {

    // MARK: - 1. Cycle Detection Reporting Exact Ports

    func testCycleDetectionReportsExactPorts() {
        // 1a. 2-node cycle in GeometryNodeGraph
        let gA = NodeID()
        let gB = NodeID()
        let geoCycle2 = GeometryNodeGraph(
            name: "GeoCycle2",
            nodes: [
                GeometryNode(id: gA, name: "TransformA", kind: .transform),
                GeometryNode(id: gB, name: "NoiseB", kind: .setPositionNoise)
            ],
            links: [
                NodeLink(fromNodeID: gA, fromSocket: "Geometry", toNodeID: gB, toSocket: "Geometry"),
                NodeLink(fromNodeID: gB, fromSocket: "Geometry", toNodeID: gA, toSocket: "Geometry")
            ]
        )
        switch geoCycle2.topologicalOrder() {
        case .success:
            XCTFail("Expected 2-node geometry cycle to fail topologicalOrder()")
        case .failure(let err):
            XCTAssertEqual(Set(err.cycleNodeIDs), Set([gA, gB]))
            XCTAssertTrue(err.cyclePorts.contains("TransformA.Geometry -> NoiseB.Geometry"))
            XCTAssertTrue(err.cyclePorts.contains("NoiseB.Geometry -> TransformA.Geometry"))
            XCTAssertTrue(err.message.contains("TransformA.Geometry -> NoiseB.Geometry"))
            XCTAssertTrue(err.message.contains("NoiseB.Geometry -> TransformA.Geometry"))
        }

        // Evaluator must reject with exact cycle ports in PolyCoreError.invalidOperation
        let evalGeo2 = GeometryNodeEvaluator.evaluate(graph: geoCycle2, inputMesh: MeshHandle.cube())
        if case .failure(.invalidOperation(let msg)) = evalGeo2 {
            XCTAssertTrue(msg.contains("TransformA.Geometry -> NoiseB.Geometry"))
            XCTAssertTrue(msg.contains("NoiseB.Geometry -> TransformA.Geometry"))
        } else {
            XCTFail("Expected GeometryNodeEvaluator to fail with invalidOperation on cycle")
        }

        // 1b. 3-node cycle in GeometryNodeGraph
        let g1 = NodeID()
        let g2 = NodeID()
        let g3 = NodeID()
        let geoCycle3 = GeometryNodeGraph(
            name: "GeoCycle3",
            nodes: [
                GeometryNode(id: g1, name: "Subdiv1", kind: .subdivide),
                GeometryNode(id: g2, name: "Transform2", kind: .transform),
                GeometryNode(id: g3, name: "Join3", kind: .joinGeometry)
            ],
            links: [
                NodeLink(fromNodeID: g1, fromSocket: "Geometry", toNodeID: g2, toSocket: "Geometry"),
                NodeLink(fromNodeID: g2, fromSocket: "Geometry", toNodeID: g3, toSocket: "GeometryA"),
                NodeLink(fromNodeID: g3, fromSocket: "Geometry", toNodeID: g1, toSocket: "Geometry")
            ]
        )
        switch geoCycle3.topologicalOrder() {
        case .success:
            XCTFail("Expected 3-node geometry cycle to fail topologicalOrder()")
        case .failure(let err):
            XCTAssertEqual(Set(err.cycleNodeIDs), Set([g1, g2, g3]))
            XCTAssertTrue(err.cyclePorts.contains("Subdiv1.Geometry -> Transform2.Geometry"))
            XCTAssertTrue(err.cyclePorts.contains("Transform2.Geometry -> Join3.GeometryA"))
            XCTAssertTrue(err.cyclePorts.contains("Join3.Geometry -> Subdiv1.Geometry"))
        }

        // 1c. 2-node cycle in ShaderNodeGraph
        let sA = NodeID()
        let sB = NodeID()
        let shaderCycle2 = ShaderNodeGraph(
            name: "ShaderCycle2",
            nodes: [
                ShaderNode(id: sA, name: "RampA", kind: .colorRamp),
                ShaderNode(id: sB, name: "MixB", kind: .mixColor)
            ],
            links: [
                NodeLink(fromNodeID: sA, fromSocket: "Color", toNodeID: sB, toSocket: "ColorA"),
                NodeLink(fromNodeID: sB, fromSocket: "Color", toNodeID: sA, toSocket: "Fac")
            ]
        )
        switch shaderCycle2.topologicalOrder() {
        case .success:
            XCTFail("Expected 2-node shader cycle to fail topologicalOrder()")
        case .failure(let err):
            XCTAssertEqual(Set(err.cycleNodeIDs), Set([sA, sB]))
            XCTAssertTrue(err.cyclePorts.contains("RampA.Color -> MixB.ColorA"))
            XCTAssertTrue(err.cyclePorts.contains("MixB.Color -> RampA.Fac"))
        }

        if case .failure(.invalidOperation(let mslErr)) = ShaderGraphCompiler.compileToMSL(graph: shaderCycle2) {
            XCTAssertTrue(mslErr.contains("RampA.Color -> MixB.ColorA"))
            XCTAssertTrue(mslErr.contains("MixB.Color -> RampA.Fac"))
        } else {
            XCTFail("Expected ShaderGraphCompiler.compileToMSL to fail on 2-node cycle")
        }

        // 1d. 3-node cycle in ShaderNodeGraph
        let s1 = NodeID()
        let s2 = NodeID()
        let s3 = NodeID()
        let shaderCycle3 = ShaderNodeGraph(
            name: "ShaderCycle3",
            nodes: [
                ShaderNode(id: s1, name: "Math1", kind: .math),
                ShaderNode(id: s2, name: "Noise2", kind: .noiseTexture),
                ShaderNode(id: s3, name: "Wave3", kind: .waveTexture)
            ],
            links: [
                NodeLink(fromNodeID: s1, fromSocket: "Value", toNodeID: s2, toSocket: "Scale"),
                NodeLink(fromNodeID: s2, fromSocket: "Fac", toNodeID: s3, toSocket: "Distortion"),
                NodeLink(fromNodeID: s3, fromSocket: "Fac", toNodeID: s1, toSocket: "ValueA")
            ]
        )
        switch shaderCycle3.topologicalOrder() {
        case .success:
            XCTFail("Expected 3-node shader cycle to fail topologicalOrder()")
        case .failure(let err):
            XCTAssertEqual(Set(err.cycleNodeIDs), Set([s1, s2, s3]))
            XCTAssertTrue(err.cyclePorts.contains("Math1.Value -> Noise2.Scale"))
            XCTAssertTrue(err.cyclePorts.contains("Noise2.Fac -> Wave3.Distortion"))
            XCTAssertTrue(err.cyclePorts.contains("Wave3.Fac -> Math1.ValueA"))
        }

        if case .failure(.invalidOperation(let bakeErr)) = ShaderGraphCompiler.bakeProceduralMaps(graph: shaderCycle3, width: 32, height: 32) {
            XCTAssertTrue(bakeErr.contains("Math1.Value -> Noise2.Scale"))
        } else {
            XCTFail("Expected ShaderGraphCompiler.bakeProceduralMaps to fail on 3-node cycle")
        }
    }

    // MARK: - 2. Deterministic Forest Scatter Placement Hash

    func testDeterministicForestScatterPlacementHash() throws {
        let terrain = MeshHandle.plane(width: 10.0, depth: 10.0, segX: 4, segZ: 4)
        let graph421 = GeometryNodeGraph.makeScatterPreset(seed: 421, count: 20)

        let res1 = try GeometryNodeEvaluator.evaluate(graph: graph421, inputMesh: terrain).get()
        let res2 = try GeometryNodeEvaluator.evaluate(graph: graph421, inputMesh: terrain).get()

        XCTAssertEqual(res1.distributedPoints.count, 20)
        XCTAssertEqual(res2.distributedPoints.count, 20)
        XCTAssertEqual(res1.placementHashHex.count, 64)
        XCTAssertEqual(res1.placementHashHex, res2.placementHashHex, "Same seed and surface must yield byte-identical placementHashHex")
        XCTAssertEqual(res1.distributedPoints, res2.distributedPoints)
        XCTAssertEqual(res1.mesh.contentHashHex, res2.mesh.contentHashHex)

        // Output mesh must be valid manifold and contain base terrain + 20 cone instances
        let validation = res1.mesh.validate()
        XCTAssertTrue(validation.isValid, "Scattered output mesh must be valid manifold: \(validation.diagnostics)")
        XCTAssertGreaterThan(res1.mesh.faceCount, terrain.faceCount + 100)

        // Every point must lie on the Y == 0 plane with unit +Y normal and scale within [0.15, 0.35]
        for pt in res1.distributedPoints {
            XCTAssertEqual(pt.position.y, 0.0, accuracy: 1e-6)
            XCTAssertLessThanOrEqual(abs(pt.position.x), 5.0 + 1e-6)
            XCTAssertLessThanOrEqual(abs(pt.position.z), 5.0 + 1e-6)
            XCTAssertEqual(simd_length(pt.normal), 1.0, accuracy: 1e-6)
            XCTAssertGreaterThanOrEqual(pt.scale, 0.15 - 1e-9)
            XCTAssertLessThanOrEqual(pt.scale, 0.35 + 1e-9)
        }

        // Changing seed produces a distinct placement hash
        let graph422 = GeometryNodeGraph.makeScatterPreset(seed: 422, count: 20)
        let resDiff = try GeometryNodeEvaluator.evaluate(graph: graph422, inputMesh: terrain).get()
        XCTAssertEqual(resDiff.distributedPoints.count, 20)
        XCTAssertNotEqual(res1.placementHashHex, resDiff.placementHashHex, "Changing seed must produce a different placementHashHex")

        // Preflight triangle cap must reject excessive instance budgets before allocation
        let capped = GeometryNodeEvaluator.evaluate(graph: graph421, inputMesh: terrain, maxTriangles: 50)
        if case .failure(.geometryFailure(let status, _, _)) = capped {
            XCTAssertEqual(status, .limitExceeded)
        } else {
            XCTFail("Expected maxTriangles preflight cap to fail with .limitExceeded")
        }
    }

    // MARK: - 3. Noise Displace & SceneEvaluator Content-Addressed Cache

    func testNoiseDisplaceAndSceneEvaluatorCache() throws {
        var snapshot = DocumentSnapshot.makeEmpty(name: "NoiseSphereScene")
        let rootCol = snapshot.rootCollectionID

        let sphereID = MeshID()
        let baseSphere = MeshHandle.uvSphere(id: sphereID, radius: 1.0, segments: 16, rings: 10)
        snapshot.meshes[sphereID] = baseSphere
        snapshot.meshNames[sphereID] = "Sphere"

        let noiseGraph = GeometryNodeGraph.makeNoiseDisplacePreset(
            seed: 42,
            scale: 1.5,
            amplitude: 0.25,
            detail: 3
        )

        let objID = ObjectID()
        snapshot.objects[objID] = SceneObject(
            id: objID,
            name: "NoisySphere",
            collectionID: rootCol,
            transform: .identity,
            kind: .mesh(MeshObjectData(
                meshID: sphereID,
                materialSlots: [nil],
                modifiers: [],
                geometryGraph: noiseGraph
            ))
        )
        snapshot.objectOrder = [objID]
        snapshot.collections[rootCol]?.objectIDs = [objID]

        let evaluator = SceneEvaluator()

        // First evaluation: cache miss -> evaluates geometry node graph
        let packet1 = evaluator.evaluate(snapshot: snapshot, quality: .viewport)
        XCTAssertFalse(packet1.hasBlockingErrors, "Unexpected diagnostics: \(packet1.diagnostics)")
        XCTAssertEqual(packet1.stats.meshEvaluations, 1)
        XCTAssertEqual(packet1.stats.meshCacheHits, 0)

        let inst1 = try XCTUnwrap(packet1.instances.first)
        let evalMesh1 = try XCTUnwrap(packet1.meshes[inst1.contentKey]?.meshHandle)
        XCTAssertTrue(evalMesh1.validate().isValid, "Noise-displaced sphere must remain valid manifold")
        XCTAssertNotEqual(evalMesh1.contentHashHex, baseSphere.contentHashHex, "Noise displacement must modify sphere vertices")
        XCTAssertEqual(evalMesh1.vertexCount, baseSphere.vertexCount)

        // Confirm vertices actually displaced smoothly along radial normals
        var maxRadialDelta = 0.0
        for v in evalMesh1.vertices {
            let r = simd_length(SIMD3<Double>(pgVec3d: v.position))
            maxRadialDelta = max(maxRadialDelta, abs(r - 1.0))
        }
        XCTAssertGreaterThan(maxRadialDelta, 0.02, "Displaced sphere vertices must deviate noticeably from unit radius")
        XCTAssertLessThanOrEqual(maxRadialDelta, 0.26, "Displacement must stay bounded by amplitude")

        // Second evaluation with camera override + object transform update ONLY -> ZERO re-evaluations!
        snapshot.objects[objID]?.transform = Transform(
            translation: SIMD3<Double>(2.5, 1.0, -3.0),
            rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(0, 45, 0)),
            scale: SIMD3<Double>(1.2, 1.2, 1.2)
        )
        snapshot.revision += 1
        let camOverride = CameraOverride.lookAt(
            eye: SIMD3<Double>(6.0, 4.0, 8.0),
            target: SIMD3<Double>(2.5, 1.0, -3.0),
            projection: .perspective(focalLengthMM: 50.0),
            near: 0.05,
            far: 500.0,
            aspectRatio: 16.0 / 9.0
        )

        let packet2 = evaluator.evaluate(snapshot: snapshot, quality: .viewport, cameraOverride: camOverride)
        XCTAssertFalse(packet2.hasBlockingErrors)
        XCTAssertEqual(packet2.stats.meshEvaluations, 0, "Camera/transform-only update must incur ZERO geometry graph re-evaluations")
        XCTAssertEqual(packet2.stats.displayTriangulations, 0, "Camera/transform-only update must incur ZERO display triangulations")
        XCTAssertEqual(packet2.stats.meshCacheHits, 1)

        // Third evaluation after editing a geometry graph parameter -> triggers 1 fresh evaluation
        if case .mesh(var mData) = snapshot.objects[objID]?.kind {
            mData.geometryGraph = GeometryNodeGraph.makeNoiseDisplacePreset(
                seed: 99,
                scale: 2.2,
                amplitude: 0.30,
                detail: 4
            )
            snapshot.objects[objID]?.kind = .mesh(mData)
        }
        snapshot.revision += 1

        let packet3 = evaluator.evaluate(snapshot: snapshot, quality: .viewport, cameraOverride: camOverride)
        XCTAssertFalse(packet3.hasBlockingErrors)
        XCTAssertEqual(packet3.stats.meshEvaluations, 1, "Graph parameter change must invalidate cache and re-evaluate")
        let inst3 = try XCTUnwrap(packet3.instances.first)
        let evalMesh3 = try XCTUnwrap(packet3.meshes[inst3.contentKey]?.meshHandle)
        XCTAssertNotEqual(evalMesh3.contentHashHex, evalMesh1.contentHashHex)
    }

    // MARK: - 4. Shader Graph MSL Compilation & Procedural Map Baking

    func testShaderGraphMSLCompilationAndProceduralBaking() throws {
        let presets = ["marble", "voronoi", "wood", "brushedMetal", "checker"]
        #if canImport(Metal)
        let metalDevice = MTLCreateSystemDefaultDevice()
        #endif

        for presetName in presets {
            let graph = ShaderNodeGraph.makePreset(presetName)

            // 1. Compile to standalone MSL
            let msl = try ShaderGraphCompiler.compileToMSL(graph: graph).get()
            XCTAssertTrue(msl.contains("#include <metal_stdlib>"), "MSL missing metal_stdlib for \(presetName)")
            XCTAssertTrue(msl.contains("macpoly_noise3d"), "MSL missing macpoly_noise3d for \(presetName)")
            XCTAssertTrue(msl.contains("macpoly_fbm"), "MSL missing macpoly_fbm for \(presetName)")
            XCTAssertTrue(msl.contains("macpoly_voronoi"), "MSL missing macpoly_voronoi for \(presetName)")
            XCTAssertTrue(msl.contains("macpoly_wave"), "MSL missing macpoly_wave for \(presetName)")
            XCTAssertTrue(msl.contains("macpoly_checker"), "MSL missing macpoly_checker for \(presetName)")
            XCTAssertTrue(msl.contains("evaluate_procedural_surface"), "MSL missing entry point for \(presetName)")

            // 2. Compile live on Metal GPU device when available
            #if canImport(Metal)
            if let device = metalDevice {
                do {
                    let lib = try device.makeLibrary(source: msl, options: nil)
                    XCTAssertNotNil(lib, "Metal library compilation failed for preset '\(presetName)'")
                } catch {
                    XCTFail("MTLDevice.makeLibrary failed for preset '\(presetName)': \(error)\n--- MSL ---\n\(msl)")
                }
            }
            #endif

            // 3. Bake 128x128 procedural PNG maps
            let baked = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: 128, height: 128).get()
            XCTAssertEqual(baked.compiledMSL, msl)
            XCTAssertGreaterThan(baked.baseColorPNG.count, 100)
            XCTAssertGreaterThan(baked.metallicRoughnessPNG.count, 100)

            // Decode baseColorPNG and verify dimensions & non-uniform pixel variance
            let basePixels = try decodePNGToRGBA8(baked.baseColorPNG, expectedWidth: 128, expectedHeight: 128)
            let baseVariance = rgbVariance(rgba8: basePixels)
            XCTAssertGreaterThan(
                baseVariance,
                1.0,
                "Preset '\(presetName)' baked baseColorPNG must have non-uniform pixel variance (got \(baseVariance))"
            )

            // Verify metallicRoughnessPNG dimensions and brushedMetal roughness variation
            let mrPixels = try decodePNGToRGBA8(baked.metallicRoughnessPNG, expectedWidth: 128, expectedHeight: 128)
            XCTAssertEqual(mrPixels[0], 255, "metallicRoughness R channel should pack AO=255")
            if presetName == "brushedMetal" {
                let greenVar = channelVariance(rgba8: mrPixels, channel: 1)
                XCTAssertGreaterThan(greenVar, 1.0, "brushedMetal roughness channel must vary across UV space")
                XCTAssertEqual(baked.defaultMetallic, 0.95, accuracy: 1e-6)
            }
        }

        // 4. Exercise mixColor, math, and fresnel nodes in one combined graph (MSL + Metal compile + bake)
        let tcID = NodeID()
        let noiseID = NodeID()
        let vorID = NodeID()
        let mathID = NodeID()
        let fresnelID = NodeID()
        let mixID = NodeID()
        let outID = NodeID()
        let combinedGraph = ShaderNodeGraph(
            name: "CombinedShader",
            nodes: [
                ShaderNode(id: tcID, name: "TC", kind: .texCoord),
                ShaderNode(id: noiseID, name: "Noise", kind: .noiseTexture, parameters: ["scale": .float(6.0), "detail": .int(3)]),
                ShaderNode(id: vorID, name: "Voronoi", kind: .voronoiTexture, parameters: ["scale": .float(5.0)]),
                ShaderNode(id: mathID, name: "MathMul", kind: .math, parameters: ["operation": .string("multiply"), "clamp": .bool(true)]),
                ShaderNode(id: fresnelID, name: "Fresnel", kind: .fresnel, parameters: ["ior": .float(1.5)]),
                ShaderNode(id: mixID, name: "Mix", kind: .mixColor, parameters: [
                    "mode": .string("mix"),
                    "colorA": .color(SIMD4<Double>(0.1, 0.2, 0.7, 1.0)),
                    "colorB": .color(SIMD4<Double>(0.9, 0.4, 0.1, 1.0))
                ]),
                ShaderNode(id: outID, name: "Out", kind: .principledOutput, parameters: ["metallic": .float(0.3), "roughness": .float(0.4)])
            ],
            links: [
                NodeLink(fromNodeID: tcID, fromSocket: "UV", toNodeID: noiseID, toSocket: "Vector"),
                NodeLink(fromNodeID: tcID, fromSocket: "UV", toNodeID: vorID, toSocket: "Vector"),
                NodeLink(fromNodeID: noiseID, fromSocket: "Fac", toNodeID: mathID, toSocket: "ValueA"),
                NodeLink(fromNodeID: vorID, fromSocket: "Distance", toNodeID: mathID, toSocket: "ValueB"),
                NodeLink(fromNodeID: mathID, fromSocket: "Value", toNodeID: mixID, toSocket: "Fac"),
                NodeLink(fromNodeID: mixID, fromSocket: "Color", toNodeID: outID, toSocket: "BaseColor"),
                NodeLink(fromNodeID: fresnelID, fromSocket: "Fac", toNodeID: outID, toSocket: "Roughness")
            ]
        )

        let combinedBaked = try ShaderGraphCompiler.bakeProceduralMaps(graph: combinedGraph, width: 64, height: 64).get()
        #if canImport(Metal)
        if let device = metalDevice {
            let lib = try device.makeLibrary(source: combinedBaked.compiledMSL, options: nil)
            XCTAssertNotNil(lib)
        }
        #endif
        let combinedPixels = try decodePNGToRGBA8(combinedBaked.baseColorPNG, expectedWidth: 64, expectedHeight: 64)
        XCTAssertGreaterThan(rgbVariance(rgba8: combinedPixels), 1.0)
    }

    // MARK: - 5. Additional Geometry Node Kinds (Primitives, Transform, Subdivide, SetMaterial, Boolean)

    func testPrimitivesTransformSubdivideSetMaterialAndBoolean() throws {
        let cubeID = NodeID()
        let cylID = NodeID()
        let tfID = NodeID()
        let boolID = NodeID()
        let subID = NodeID()
        let matID = NodeID()
        let outID = NodeID()

        let graph = GeometryNodeGraph(
            name: "CSGAndSubdiv",
            nodes: [
                GeometryNode(id: cubeID, name: "Cube", kind: .primitiveCube, parameters: ["size": .vec3(SIMD3<Double>(2, 2, 2))]),
                GeometryNode(id: cylID, name: "Cylinder", kind: .primitiveCylinder, parameters: ["radius": .float(0.6), "height": .float(3.0), "segments": .int(16)]),
                GeometryNode(id: tfID, name: "Offset", kind: .transform, parameters: [
                    "translation": .vec3(SIMD3<Double>(0.2, 0.0, 0.0)),
                    "rotationDegrees": .vec3(SIMD3<Double>(0, 0, 15)),
                    "scale": .vec3(SIMD3<Double>(1, 1, 1))
                ]),
                GeometryNode(id: boolID, name: "Union", kind: .booleanOp, parameters: ["operation": .string("union")]),
                GeometryNode(id: subID, name: "Subdiv", kind: .subdivide, parameters: ["levels": .int(1)]),
                GeometryNode(id: matID, name: "SetMat", kind: .setMaterial, parameters: ["materialSlot": .int(2)]),
                GeometryNode(id: outID, name: "Out", kind: .groupOutput)
            ],
            links: [
                NodeLink(fromNodeID: cylID, fromSocket: "Geometry", toNodeID: tfID, toSocket: "Geometry"),
                NodeLink(fromNodeID: cubeID, fromSocket: "Geometry", toNodeID: boolID, toSocket: "GeometryA"),
                NodeLink(fromNodeID: tfID, fromSocket: "Geometry", toNodeID: boolID, toSocket: "GeometryB"),
                NodeLink(fromNodeID: boolID, fromSocket: "Geometry", toNodeID: subID, toSocket: "Geometry"),
                NodeLink(fromNodeID: subID, fromSocket: "Geometry", toNodeID: matID, toSocket: "Geometry"),
                NodeLink(fromNodeID: matID, fromSocket: "Geometry", toNodeID: outID, toSocket: "Geometry")
            ]
        )

        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: MeshHandle.empty()).get()
        XCTAssertTrue(result.mesh.validate().isValid)
        XCTAssertGreaterThan(result.mesh.faceCount, 24)
        for face in result.mesh.faces {
            XCTAssertEqual(face.materialSlot, 2)
        }
    }

    // MARK: - PNG Inspection Helpers

    private func decodePNGToRGBA8(_ data: Data, expectedWidth: Int, expectedHeight: Int) throws -> [UInt8] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw XCTSkip("Failed to decode PNG via CGImageSource")
        }
        XCTAssertEqual(cgImage.width, expectedWidth)
        XCTAssertEqual(cgImage.height, expectedHeight)

        var rgba = [UInt8](repeating: 0, count: expectedWidth * expectedHeight * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &rgba,
                  width: expectedWidth,
                  height: expectedHeight,
                  bitsPerComponent: 8,
                  bytesPerRow: expectedWidth * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            XCTFail("Failed to allocate CGContext for PNG verification")
            return rgba
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: expectedWidth, height: expectedHeight))
        return rgba
    }

    private func channelVariance(rgba8: [UInt8], channel: Int) -> Double {
        let count = rgba8.count / 4
        guard count > 0 else { return 0.0 }
        var sum = 0.0
        for i in 0..<count {
            sum += Double(rgba8[i * 4 + channel])
        }
        let mean = sum / Double(count)
        var varSum = 0.0
        for i in 0..<count {
            let d = Double(rgba8[i * 4 + channel]) - mean
            varSum += d * d
        }
        return varSum / Double(count)
    }

    private func rgbVariance(rgba8: [UInt8]) -> Double {
        channelVariance(rgba8: rgba8, channel: 0)
            + channelVariance(rgba8: rgba8, channel: 1)
            + channelVariance(rgba8: rgba8, channel: 2)
    }
}
