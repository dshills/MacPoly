import Metal
import PolyCore
import XCTest
@testable import PolyMetal

/// Soft backdrops must not show the steps of 8 bits, and nothing else about a finished picture may change.
final class FineDitherTests: XCTestCase {
    private let width = 256, height = 64

    /// Brings a part of a picture to the screen's 8 bits the way final pictures do.
    private func resolve(_ light: [SIMD4<Float>], tracer: MetalPathTracer, rows: Range<Int>, encode: Bool = true) throws -> [UInt8] {
        let source = try tracer.makeTexture(pixelFormat: .rgba32Float, width: width, height: rows.count, usage: .shaderRead,
                                            storage: .shared, label: "Test.Light")
        let target = try tracer.makeTexture(pixelFormat: .rgba8Unorm, width: width, height: rows.count, usage: .shaderWrite,
                                            storage: .shared, label: "Test.Screen")
        let all = MTLRegionMake2D(0, 0, width, rows.count)
        Array(light[rows.lowerBound * width..<rows.upperBound * width]).withUnsafeBytes {
            source.replace(region: all, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 16)
        }
        let commands = try XCTUnwrap(tracer.commandQueue.makeCommandBuffer())
        tracer.encodeResolveSRGB(commandBuffer: commands, linearBeauty: source, outputSRGB: target, exposureStops: 0,
                                 transparentBackground: false, applyToneMap: false, encodeSRGB: encode,
                                 tileInfo: SIMD4(0, UInt32(rows.lowerBound), UInt32(width), UInt32(height)))
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * rows.count * 4)
        bytes.withUnsafeMutableBytes { target.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: all, mipmapLevel: 0) }
        return bytes
    }

    private func gray(_ level: (Int) -> Float) -> [SIMD4<Float>] {
        (0..<width * height).map { i in
            let s = level(i % width) / 255
            let light = s <= 0.04045 ? s / 12.92 : powf((s + 0.055) / 1.055, 2.4)
            return SIMD4(light, light, light, 1)
        }
    }

    func testSoftBackdropsHaveNoSteps() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Needs a ray tracing Mac.") }
        let tracer = try MetalPathTracer(device: device)
        // Four levels over the whole width, so one step is 64 pixels wide.
        let level: (Int) -> Float = { 208 + Float($0) / 64 }
        let light = gray(level)
        let picture = try resolve(light, tracer: tracer, rows: 0..<height)
        var worst: Float = 0, worstPlain: Float = 0
        for x in 0..<width {
            var sum: Float = 0
            for y in 0..<height {
                let p = (y * width + x) * 4
                XCTAssertLessThan(abs(Float(picture[p]) - level(x)), 1.01)
                XCTAssertTrue(picture[p] == picture[p + 1] && picture[p] == picture[p + 2], "Gray must stay gray.")
                XCTAssertEqual(picture[p + 3], 255)
                sum += Float(picture[p])
            }
            worst = max(worst, abs(sum / Float(height) - level(x)))
            worstPlain = max(worstPlain, abs(level(x).rounded() - level(x)))
        }
        XCTAssertLessThan(worst, 0.06, "Each column must keep its true brightness.")
        XCTAssertGreaterThan(worstPlain, 0.45)

        // The same every time, and the same in parts as in one piece.
        XCTAssertEqual(try resolve(light, tracer: tracer, rows: 0..<height), picture)
        XCTAssertEqual(try resolve(light, tracer: tracer, rows: 0..<23) + resolve(light, tracer: tracer, rows: 23..<height), picture)

        // The CPU makes the same picture. A last bit of rounding may differ here and there.
        let dither = FineDither(width: width)
        let differing = light.indices.filter { ColorService.linearToSRGB8(light[$0].x, shift: dither.shift($0)) != picture[$0 * 4] }
        XCTAssertLessThan(differing.count, light.count / 200)
    }

    func testWholeLevelsAndDataStayExact() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Needs a ray tracing Mac.") }
        let tracer = try MetalPathTracer(device: device)
        let picture = try resolve(gray { Float($0) }, tracer: tracer, rows: 0..<height)
        let dither = FineDither(width: width)
        for i in 0..<width * height {
            XCTAssertEqual(Int(picture[i * 4]), i % width)
            XCTAssertEqual(Int(ColorService.linearToUInt8(Float(i % width) / 255, shift: dither.shift(i))), i % width)
        }
        // Without the conversion for the screen it is data, and data is only rounded.
        let data = (0..<width * height).map { SIMD4<Float>(repeating: (Float($0 % width) + 0.3) / 256) }
        let bytes = try resolve(data, tracer: tracer, rows: 0..<height, encode: false)
        for i in data.indices { XCTAssertEqual(Float(bytes[i * 4]), (data[i].x * 255).rounded()) }
    }
}
