import Metal
import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class CalibratedGlossTests: XCTestCase {
    func testEmbeddedMetalAndCPUAgreeOnGGXEnergy() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw XCTSkip("Metal unavailable.")
        }
        let angles: [Float] = [0, 0.00001, 0.00075, 0.001, 0.002, 0.005, 0.01, 0.05, 0.21, 0.5, 0.913, 1]
        let widths: [Float] = [0, 0.035, 0.04, 0.045, 0.04999, 0.05, 0.05001, 0.052, 0.055, 0.058, 0.06, 0.14, 0.4, 0.65, 0.931, 1]
        let pairs = widths.flatMap { r in angles.map { SIMD2<Float>($0, r) } }
        let bytes = pairs.count * MemoryLayout<SIMD2<Float>>.stride
        let input = try XCTUnwrap(device.makeBuffer(bytes: pairs, length: bytes, options: .storageModeShared))
        let variants = [
            ("live", ShaderSources.macPolyShadersMSL, MTLLanguageVersion.version2_4, "facetFit(p.x, p.y).yz"),
            ("final", PathTracerShaderSources.pathTracerMSL, MTLLanguageVersion.version3_1,
             "ptSurfaceEnergy(p.x, p.y, 1.5f, float3(1.0f, 0.45f, 0.0f), 1.0f).xy")
        ]
        for (mode, source, version, expression) in variants {
            let options = MTLCompileOptions()
            options.languageVersion = version
            let library = try device.makeLibrary(source: source + """

            kernel void sampleGGX(device const float2 *input [[buffer(0)]],
                                  device float2 *output [[buffer(1)]], uint i [[thread_position_in_grid]]) {
                float2 p = input[i];
                output[i] = \(expression);
            }
            """, options: options)
            let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "sampleGGX")))
            let output = try XCTUnwrap(device.makeBuffer(length: bytes, options: .storageModeShared))
            let command = try XCTUnwrap(queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(input, offset: 0, index: 0)
            encoder.setBuffer(output, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: pairs.count, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else { return XCTFail("\(mode) GGX probe failed") }
            let values = output.contents().bindMemory(to: SIMD2<Float>.self, capacity: pairs.count)
            for (i, p) in pairs.enumerated() {
                // The opaque Metal lobe has minimum alpha 0.0025.
                let fit = CalibratedGloss.directionalFit(cosine: p.x, roughness: max(0.05, p.y))
                let tint: Float = 0.45 + 0.55 / 21
                let gain = 1 + tint * fit.average * fit.loss / (1 - tint * (1 - fit.average))
                let expected = mode == "live" ? SIMD2(fit.loss, fit.average) : SIMD2(1 + fit.loss, gain)
                XCTAssertEqual(values[i].x, expected.x, accuracy: 0.00001, "\(mode) \(p)")
                XCTAssertEqual(values[i].y, expected.y, accuracy: 0.00001, "\(mode) \(p)")
            }
        }
    }

    func testCalibratedWhiteFurnaceAndWindowGain() {
        // Independent hemisphere integrals from Scripts/Parity/window_energy.py.
        for (roughness, cosine, energy) in [
            (0.04, 0.01, 0.98464261757), (0.045, 0.002, 0.89223148584),
            (0.05, 0.00075, 0.94465475154), (0.05, 0.001, 0.93058257925),
            (0.05, 0.005, 0.91361865187), (0.05, 0.01, 0.96454802333),
            (0.055, 0.01, 0.95185735645), (0.14, 0.01, 0.91758198624),
            (0.4, 0.05, 0.92792375847), (0.65, 1.0, 0.76461258646), (1.0, 1.0, 1 - log(2.0))
        ] {
            let fit = CalibratedGloss.directionalFit(cosine: Float(cosine), roughness: Float(roughness))
            XCTAssertEqual(energy * Double(1 + fit.loss), 1, accuracy: 0.0025)
        }
        let fit = CalibratedGloss.directionalFit(cosine: 1, roughness: 0.65)
        let tint: Float = 0.45 + 0.55 / 21
        let gain = 1 + tint * fit.average * fit.loss / (1 - tint * (1 - fit.average))
        XCTAssertEqual(gain, 1.12546736, accuracy: 0.0003)
    }

    func testDeltaFitAndContinuousGGXLookup() {
        for m: Float in [0, 0.00075, 0.001, 0.01, 0.3, 1] {
            for r: Float in [0, 0.035, Float(0.04).nextDown] {
                let a = r*r, t = m + 1.43*a
                let bias: Float = -0.141 + 0.761*a + 1.87*m + 0.995*m*a - 0.921*m*m - 0.661*a*a
                let fit = CalibratedGloss.directionalFit(cosine: m, roughness: r)
                XCTAssertEqual(fit.loss, a*a*max(0,1.98*m/max(1e-12,t*t*t) + bias))
                XCTAssertEqual(fit.average, 1/(1+1.6*a*a))
            }
            for r: Float in [0.045, 0.05, 0.055, 0.06, 0.08, 1] {
                let left = CalibratedGloss.directionalFit(cosine: m, roughness: r.nextDown)
                let right = CalibratedGloss.directionalFit(cosine: m, roughness: min(1, r.nextUp))
                XCTAssertEqual(left.loss, right.loss, accuracy: 2e-6)
                XCTAssertEqual(left.average, right.average, accuracy: 2e-6)
            }
        }
    }

    func testTintWeightedGlassPreservesFresnelEnergy() {
        let tints: [SIMD3<Float>] = [.zero, [0.001,0,0], [0.12,0.76,0.65], .one]
        for tint in tints {
            for r: Float in [0, 0.04, 0.5, 0.999999, 1] {
                let proposal = CalibratedGloss.glassProposal(reflectance: r, tint: tint)
                XCTAssertTrue((0...1).contains(proposal.probability))
                XCTAssertLessThanOrEqual(proposal.transmission, 20)
                XCTAssertEqual(proposal.probability * proposal.reflection, r, accuracy: 2e-6)
                let transmitted = tint * ((1-proposal.probability) * proposal.transmission)
                XCTAssertLessThan(simd_length(transmitted - tint * (1-r)), 2e-6)
                if tint == .one { XCTAssertEqual(proposal.probability, r, accuracy: 1e-7) }
            }
        }
        // For equal incoming radiance the mean-channel contribution of either
        // branch should be identical, removing the Bernoulli variance.
        let proposal = CalibratedGloss.glassProposal(reflectance: 0.04, tint: [0.4,0.6,0.8])
        XCTAssertGreaterThan(proposal.probability, 0.04)
        XCTAssertEqual(proposal.reflection, 0.6 * proposal.transmission, accuracy: 1e-6)
    }

    func testCameraResponseAndGGXWeights() {
        // Integrate the inverse samples and compare with the analytic second
        // moment of the normalized four-term window on [-1.5, 1.5].
        var moment = 0.0
        let count = 32768
        for i in 0..<count {
            let u = (Float(i) + 0.5) / Float(count)
            let x = CalibratedGloss.camera(u) - 0.5
            XCTAssertLessThan(abs(x), 1.5)
            XCTAssertEqual(x, 0.5 - CalibratedGloss.camera(1-u), accuracy: 0.000002)
            moment += x*x / Double(count)
        }
        let coefficient = -0.48829 + 0.14128/4 - 0.01168/9
        XCTAssertEqual(moment, 9*(1/12 + coefficient/(0.35875*2*Double.pi*Double.pi)), accuracy: 0.00025)
        for a: Float in [1e-20,0.001,1,10,1e20] {
            let sum = CalibratedGloss.power(a, against: 1) + CalibratedGloss.power(1, against: a)
            XCTAssertEqual(sum, 1, accuracy: 0.000001)
        }
    }

    func testCalibratedLightAndScatterSamplesFillProgressiveStrata() {
        for start in [0, 256, 16_777_216 - 256] {
            var samples = (start..<(start + 256)).map { RaySampler(-17, 29, $0, stratified: true) }
            for _ in 0..<4 {
                let points = samples.indices.map { samples[$0].pair() }
                XCTAssertTrue(points.allSatisfy { (0..<1).contains($0.x) && (0..<1).contains($0.y) })
                for k in 1...8 {
                    let count = 1 << k
                    for offset in stride(from: 0, to: 256, by: count) {
                        let run = points[offset..<(offset + count)]
                        for columns in [1, 1 << (k / 2), count] {
                            let rows = count / columns
                            let cells = run.map { Int($0.x * Float(columns)) + columns * Int($0.y * Float(rows)) }
                            XCTAssertEqual(Set(cells).count, count)
                        }
                    }
                }
            }
        }
    }

    func testAbsoluteFilmSamplesRemainStratifiedAcrossTilesAndRestarts() {
        for start in [0, 256, 16_777_216 - 256] {
            var rows = Set<Int>(), columns = Set<Int>(), cells = Set<Int>()
            for sample in start..<(start + 256) {
                let p = CalibratedGloss.filmSample(sample, x: -17, y: 29)
                XCTAssertTrue((0..<1).contains(p.x) && (0..<1).contains(p.y))
                rows.insert(Int(p.y * 256))
                columns.insert(Int(p.x * 256))
                cells.insert(Int(p.x * 16) + 16 * Int(p.y * 16))
            }
            XCTAssertEqual(rows.count, 256)
            XCTAssertEqual(columns.count, 256)
            XCTAssertEqual(cells.count, 256)
        }
    }

    func testMirrorHorizon() {
        let g = SIMD3<Float>(0,0,1)
        let n = simd_normalize(SIMD3<Float>(0.6,0,0.8))
        let safe = CalibratedGloss.adjusted(n, view: g, surface: g)
        XCTAssertEqual(n, safe)
        for z: Float in [0.0001,0.01,0.4,0.75] {
            let view = SIMD3<Float>(-sqrt(1-z*z),0,z)
            XCTAssertLessThan(simd_dot(simd_reflect(-view,n),g), 0)
            let corrected = CalibratedGloss.adjusted(n, view: view, surface: g)
            XCTAssertEqual(simd_length(corrected), 1, accuracy: 0.00001)
            XCTAssertGreaterThan(simd_dot(view,corrected), 0)
            XCTAssertEqual(simd_dot(simd_reflect(-view,corrected),g), min(0.9*z,0.01), accuracy: 0.00001)
        }
    }

    private func panel(metal: Double, rough: Double, offset: Double, width: Double = 0.7, height: Double = 0.45, radius: Double = 1) throws -> RenderPacket {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[-radius,-radius,0],[radius,-radius,0],[radius,radius,0],[-radius,radius,0]],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3]).get().mesh
        let material = MaterialResource(baseColorFactor: [0.8,0.6,0.1,1],
            metallicFactor: metal, roughnessFactor: rough, ior: 1.5)
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let panel = SceneObject(name: "Test panel", collectionID: root,
            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let camera = SceneObject(name: "On-axis camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0,0,3],target: .zero),
            kind: .camera(.init(projection: .orthographic(width: 0.01))))
        let source = SceneObject(name: "Unit radiance", collectionID: root,
            transform: Transform(translation: [offset,0,1.6]),
            kind: .light(.init(kind: .area(width: width,height: height), intensity: width*height*Double.pi)))
        scene.meshes[mesh.meshID] = mesh
        scene.materials[material.id] = material
        scene.objects = [panel.id: panel,camera.id: camera,source.id: source]
        scene.objectOrder = [panel.id,camera.id,source.id]
        scene.collections[root]?.objectIDs = scene.objectOrder
        scene.renderSettings.activeCameraID = camera.id
        scene.environment = EnvironmentSettings(backgroundColor: .zero, ambientIntensity: 0)
        return SceneEvaluator(maxConcurrentBranches: 1).evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    // Independent midpoint quadrature over a unit-radiance rectangle viewed
    // on axis. At normal incidence HdotV² = (1+NdotL)/2, and G2 reduces to G1(L).
    private func integral(metal: Double, rough: Double, offset: Double) -> SIMD2<Double> {
        let n = 256
        let aa = pow(rough,4)
        var result = SIMD2<Double>.zero
        for row in 0..<n {
            let y = ((Double(row)+0.5)/Double(n) - 0.5)*0.45
            for col in 0..<n {
                let x = ((Double(col)+0.5)/Double(n) - 0.5)*0.7 + offset
                let r2 = x*x + y*y + 1.6*1.6
                let nl = 1.6 / sqrt(r2)
                let h2 = (1+nl)*0.5
                let schlick = pow(1-sqrt(h2),5)
                let f = 0.04 + 0.96*schlick
                let d = aa/(Double.pi*pow(1-h2 + h2*aa,2))
                let g = 2*nl/(nl + sqrt(aa + nl*nl*(1-aa)))
                let diffuse = 0.8*(1-metal)*(1-f)*nl/Double.pi
                let specular = ((1-metal)*f + metal*(0.8+0.2*schlick))*d*g/4
                result += SIMD2(diffuse,specular) * (nl/r2)
            }
        }
        return result * (0.7*0.45/Double(n*n))
    }

    func testMetalKeepsSubmillimeterFrontFacesFacingTheLight() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires Metal ray tracing.")
        }
        let tracer = try MetalPathTracer(device: device)
        let plan = PathTraceTilePlan(width: 257, height: 257, tileSize: 32, cropX: 128, cropY: 128,
                                     cropWidth: 1, cropHeight: 1, calibrated: true)
        let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 1, enableDenoiser: false)
        // The center ray hits the same front-facing mirror at both scales.
        // Each triangle on the smaller mirror is only 0.125 square millimeters.
        var red = [Float]()
        for r in [0.00025, 0.025] {
            let packet = try panel(metal: 1, rough: 0.02, offset: 0, radius: r)
            var pixel: SIMD4<Float>?
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { pixel = $0.beauty.first }
            red.append(try XCTUnwrap(pixel).x)
        }
        XCTAssertGreaterThan(red[1], 0.7)
        XCTAssertEqual(red[0], red[1], accuracy: 0.0001)
    }

    func testSubmillimeterAreaRadianceUsesAuthoredDimensions() throws {
        // Each panel fully covers the center ray bundle. The emitted power
        // scales with the area so the radiance and perfect mirror result agree.
        let plan = PathTraceTilePlan(width: 257, height: 257, tileSize: 32, cropX: 128, cropY: 128,
                                     cropWidth: 1, cropHeight: 1, calibrated: true)
        let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 1, enableDenoiser: false)
        for width in [0.0004, 0.004] {
            let packet = try panel(metal: 1, rough: 0.02, offset: 0, width: width, height: 0.0008)
            var color: SIMD4<Float>?
            try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { color = $0.beauty.first }
            XCTAssertEqual(try XCTUnwrap(color).x, 0.8, accuracy: 0.0001)
        }
    }

    func testIndependentRectangleQuadrature() throws {
        for (metal, rough, offset) in [(0.0,0.27,0.0), (0.55,0.26,0.1), (1.0,0.14,0.38)] {
            let packet = try panel(metal: metal, rough: rough, offset: offset)
            let settings = PathTracerSettings(samplesPerPixel: 2048, maxBounces: 1,
                enableDenoiser: false, enableAOVExport: true)
            let plan = PathTraceTilePlan(width: 65, height: 65, tileSize: 32,
                cropX: 24, cropY: 32, cropWidth: 17, cropHeight: 1, calibrated: true)
            var image: PathTraceTile?
            try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { image = $0 }
            let tile = try XCTUnwrap(image)
            let expected = integral(metal: metal, rough: rough, offset: offset)
            for (index, name) in ["Diffuse","Glossy"].enumerated() {
                let pass = try XCTUnwrap(tile.passes[name])
                let red = pass.reduce(0.0) { $0 + Double($1.x) } / Double(pass.count)
                XCTAssertEqual(red, expected[index], accuracy: max(0.0002, 0.025*expected[index]), name)
            }
        }
    }

    func testCropAndTileEdgesAreStableWithCameraResponse() throws {
        let packet = try panel(metal: 1, rough: 0.27, offset: 0.13)
        for denoise in [true,false] {
            let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 1, enableDenoiser: denoise)
            func strip(_ size: Int, _ start: Int, _ count: Int) throws -> ([SIMD4<Float>],[UInt8]) {
                let plan = PathTraceTilePlan(width: 65, height: 65, tileSize: size,
                    cropX: start, cropY: 30, cropWidth: count, cropHeight: 1, sampleStart: 321, calibrated: true)
                var result = [SIMD4<Float>](), display = [UInt8]()
                try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) {
                    result += $0.beauty
                    display += $0.rgba8
                }
                return (result,display)
            }
            let row = try strip(64,0,64)
            let tiles = try strip(16,0,64)
            let crop = try strip(16,14,34)
            XCTAssertEqual(tiles.0, row.0)
            XCTAssertEqual(tiles.1, row.1)
            XCTAssertEqual(crop.0, Array(row.0[14..<48]))
            XCTAssertEqual(crop.1, Array(row.1[56..<192]))
        }
    }
}
