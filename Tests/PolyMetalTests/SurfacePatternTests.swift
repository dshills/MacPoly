import Metal
import PolyCore
import PolyGeometry
import PolyMetal
import XCTest

/// Texture sets draw surface patterns on the processor. They have to match what the graphics chip draws.
final class SurfacePatternTests: XCTestCase {
    /// The center and its adjacent Float positions are enamel. The ring and the narrow and wide parts of the outline are gold.
    private var enamelSamples: [(point: SIMD3<Float>, wire: Bool)] {
        let c = Float(1) / 6
        let samples: [(SIMD3<Float>, Bool)] = [
            ([c, c, 0], false), ([c.nextDown, c, 0], false), ([c.nextUp, c, 0], false),
            ([c, c.nextDown, 0], false), ([c, c.nextUp, 0], false),
            ([c + 0.13 / 3, c, 0], true), ([c + 0.41 / 3, c, 0], true), ([c, c + 0.19 / 3, 0], true)
        ]
        // Undo the pattern's translation so the first sample lands exactly at fract(3p) = (0.5, 0.5).
        return samples.map { ($0.0 - SIMD3<Float>(0.0017, 0.0031, 0.0023), $0.1) }
    }

    private func checkEnamel(_ value: SIMD4<Float>, wire: Bool, label: String) {
        let expected: SIMD4<Float> = wire ? [1, 0.82, 0.28, 0.12] : [0.91533625, 0.67445832, 0.17343214, 0.08]
        for i in 0..<4 { XCTAssertEqual(value[i], expected[i], accuracy: 0.0001, "\(label), channel \(i)") }
    }

    func testEnamelCenterOnCPU() {
        for (point, wire) in enamelSamples {
            var color: [Float] = [0.6, 0.45, 0.3], glow: [Float] = [0, 0, 0], roughness: Float = 0.5
            pg_surface_pattern_color(ProceduralSurfacePattern.cloisonneEnamel.shaderCode, 1, [point.x, point.y, point.z],
                                     &color, &roughness, &glow)
            checkEnamel([color[0], color[1], color[2], roughness], wire: wire, label: "CPU \(point)")
        }
    }

    func testEnamelCenterInLiveAndFinalShaders() throws {
        let samples = enamelSamples
        try checkSamples(.cloisonneEnamel, points: samples.map(\.point)) { name, results in
            for (i, sample) in samples.enumerated() {
                let label = "\(name) \(sample.point)", value = results[i]
                let x = value.point.x * 3, y = value.point.y * 3
                XCTAssertEqual(x - floor(x) == 0.5 && y - floor(y) == 0.5 && value.point.z == 0, i == 0, label)
                XCTAssertEqual(value.height, sample.wire ? 1 : 0, accuracy: 1e-5, label)
                checkEnamel(value.base, wire: sample.wire, label: label)
            }
        }
    }

    func testEmissiveAxesInLiveAndFinalShaders() throws {
        // At the axis the CPU uses angle zero (+X). Include the nearest +X neighbor
        // for height and a transverse neighbor whose angle must not be reset.
        let shift = SIMD3<Float>(0.0017, 0.0031, 0.0023)
        for pattern in [ProceduralSurfacePattern.auroraPlasmaCore, .bioluminescentJellyfish] {
            let plasma = pattern == .auroraPlasmaCore
            var points = [SIMD3<Float>]()
            for t: Float in [0, 0.25, 0.5] {
                let center = (plasma ? SIMD3<Float>(0, 0, t) : SIMD3<Float>(0, t, 0)) - shift
                points.append(center)
                points.append([center.x.nextUp, center.y, center.z])
                points.append(center + (plasma ? [0, 1e-6, 0] : [0, 0, 1e-6]))
            }
            try checkSamples(pattern, points: points) { name, results in
                for (i, value) in results.enumerated() {
                    let p = points[i], label = "\(name) \(pattern) \(p)"
                    var color: [Float] = [0.6, 0.45, 0.3], glow: [Float] = [0, 0, 0], roughness: Float = 0.5
                    pg_surface_pattern_color(pattern.shaderCode, 1, [p.x, p.y, p.z], &color, &roughness, &glow)
                    for j in 0..<3 {
                        XCTAssertEqual(value.glow[j], glow[j], accuracy: 1e-4, label)
                        XCTAssertEqual(value.base[j], color[j], accuracy: 1e-4, label)
                    }
                    XCTAssertEqual(value.base.w, roughness, accuracy: 1e-4, label)
                    if i % 3 == 0 {
                        XCTAssertEqual(value.point.x, 0, label)
                        XCTAssertEqual(plasma ? value.point.y : value.point.z, 0, label)
                        XCTAssertEqual(value.height, results[i+1].height, accuracy: 1e-5, label)
                    }
                }
            }
        }
    }

    private typealias Sample = (base: SIMD4<Float>, glow: SIMD3<Float>, height: Float, point: SIMD3<Float>)

    private func checkSamples(_ pattern: ProceduralSurfacePattern, points: [SIMD3<Float>],
                              check: (String, [Sample]) -> Void) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("Metal unavailable.") }
        let input = try XCTUnwrap(device.makeBuffer(bytes: points, length: points.count * MemoryLayout<SIMD3<Float>>.stride))
        let options = MTLCompileOptions()
        options.mathMode = .safe
        for (name, source, version, color, height) in [
            ("live", ShaderSources.macPolyShadersMSL, MTLLanguageVersion.version2_4, "applyProceduralSurfacePattern", "procPatternHeight"),
            ("final", PathTracerShaderSources.pathTracerMSL, MTLLanguageVersion.version3_1, "ptApplyProceduralSurfacePattern", "ptProcPatternHeight")
        ] {
            options.languageVersion = version
            let library = try device.makeLibrary(source: source + """

            kernel void patternSamples(device const float3* points [[buffer(0)]], device float4* result [[buffer(1)]],
                                     uint i [[thread_position_in_grid]]) {
                float3 base = float3(0.6f, 0.45f, 0.3f);
                float rough = 0.5f;
                float3 glow = \(color)(\(pattern.shaderCode)u, 1.0f, points[i], base, rough);
                float3 p = points[i] + float3(0.0017f, 0.0031f, 0.0023f);
                result[3*i] = float4(base, rough);
                result[3*i+1] = float4(glow, \(height)(\(pattern.shaderCode)u, p));
                result[3*i+2] = float4(p, 0.0f);
            }
            """, options: options)
            let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "patternSamples")))
            let output = try XCTUnwrap(device.makeBuffer(length: 3 * points.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared))
            let command = try XCTUnwrap(queue.makeCommandBuffer()), encoder = try XCTUnwrap(command.makeComputeCommandEncoder())
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(input, offset: 0, index: 0)
            encoder.setBuffer(output, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: points.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed, name)
            let values = output.contents().bindMemory(to: SIMD4<Float>.self, capacity: 3 * points.count)
            check(name, points.indices.map { i in
                let glow = values[3*i+1], p = values[3*i+2]
                return (values[3*i], SIMD3(glow.x, glow.y, glow.z), glow.w, SIMD3(p.x, p.y, p.z))
            })
        }
    }

    func testProcessorAndGraphicsAgreeOnEveryPattern() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("Metal unavailable.") }
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/PolyGeometry/src/pg_surface_pattern_shader.hpp")
        guard let code = try? String(contentsOf: file, encoding: .utf8) else { throw XCTSkip("The source is not on this Mac.") }
        let library = try device.makeLibrary(source: """
        #include <metal_stdlib>
        using namespace metal;
        \(code)
        kernel void look(device const packed_float3 *points [[buffer(0)]], constant uint2 &size [[buffer(1)]], device float *out [[buffer(2)]],
                         uint2 at [[thread_position_in_grid]]) {
            const float3 p = points[at.x];
            const float4x4 still = float4x4(1.0f);
            float3 color = float3(0.6f, 0.45f, 0.3f);
            float roughness = 0.5f;
            const float3 glow = applyProceduralSurfacePattern(at.y + 1, 2.5f, p, color, roughness);
            const float3 n = applyProceduralSurfaceBump(at.y + 1, 2.5f, p, still, float3(0, 1, 0), float3(0, 1, 0));
            device float *o = out + (at.y * size.x + at.x) * 10;
            const float all[10] = {color.x, color.y, color.z, roughness, glow.x, glow.y, glow.z, n.x, n.y, n.z};
            for (int i = 0; i < 10; i++) o[i] = all[i];
        }
        """, options: nil)
        let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "look")))
        let patterns = ProceduralSurfacePattern.allCases.filter { $0 != .none }, count = 4000
        XCTAssertEqual(patterns.map(\.shaderCode).sorted(), Array(1...UInt32(patterns.count)))
        var state: UInt32 = 7
        let points = (0..<(count * 3)).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state >> 8) / Float(1 << 24) * 4 - 2
        }
        var size = SIMD2<UInt32>(UInt32(count), UInt32(patterns.count))
        let input = try XCTUnwrap(device.makeBuffer(bytes: points, length: points.count * 4)), length = count * patterns.count * 40
        let output = try XCTUnwrap(device.makeBuffer(length: length))
        let commands = try XCTUnwrap(queue.makeCommandBuffer()), encoder = try XCTUnwrap(commands.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(input, offset: 0, index: 0)
        encoder.setBytes(&size, length: 8, index: 1)
        encoder.setBuffer(output, offset: 0, index: 2)
        encoder.dispatchThreads(MTLSize(width: count, height: patterns.count, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertNil(commands.error)
        let drawn = output.contents().bindMemory(to: Float.self, capacity: length / 4)
        for pattern in patterns {
            var wrong = 0
            for i in 0..<count {
                let p = Array(points[(i * 3)..<(i * 3 + 3)])
                var color: [Float] = [0.6, 0.45, 0.3], glow: [Float] = [0, 0, 0], normal: [Float] = [0, 1, 0], roughness: Float = 0.5
                pg_surface_pattern_color(pattern.shaderCode, 2.5, p, &color, &roughness, &glow)
                pg_surface_pattern_bump(pattern.shaderCode, 2.5, p, [0, 1, 0], &normal)
                let mine = color + [roughness] + glow + normal, theirs = drawn + (Int(pattern.shaderCode - 1) * count + i) * 10
                if zip(mine, 0..<10).contains(where: { !(abs($0 - theirs[$1]) <= 0.05 * max(1, abs($0))) }) { wrong += 1 }
            }
            // The two round differently, which the noise in some patterns makes larger at a few points.
            XCTAssertLessThan(wrong, count / 100, pattern.rawValue)
        }
    }
}
