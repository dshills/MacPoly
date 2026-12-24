import Metal
import PolyCore
import PolyGeometry
import XCTest

/// Texture sets draw surface patterns on the processor. They have to match what the graphics chip draws.
final class SurfacePatternTests: XCTestCase {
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
