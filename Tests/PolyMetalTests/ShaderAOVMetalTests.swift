import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

final class ShaderAOVMetalTests: XCTestCase {
    func testMetalShaderNodesCoverageAndCrop() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Hardware path tracing is unavailable.")
        }
        let renderer = try MetalPathTracer(device: device)
        let scene = try ShaderPassFixture.scene(background: true)
        let packet = ShaderPassFixture.packet(scene)
        func trace(_ plan: PathTraceTilePlan) throws -> PathTraceTile {
            var result: PathTraceTile?
            _ = try renderer.renderTiles(packet: packet, settings: ShaderPassFixture.settings, plan: plan) { result = $0 }
            return try XCTUnwrap(result)
        }
        let tile = try trace(ShaderPassFixture.plan)
        XCTAssertEqual(tile.passes.count,16)
        let front = try XCTUnwrap(tile.passes["Tint"])
        let back = try XCTUnwrap(tile.passes["Back"])
        let scalar = try XCTUnwrap(tile.passes["Mask"])
        let ink = try XCTUnwrap(tile.passes["Ink"])
        XCTAssertEqual(front[16*32+16], [0.25,0.5,0.75,1])
        XCTAssertTrue(front.indices.contains { front[$0].w > 0 && back[$0].w > 0 })
        XCTAssertTrue(front.indices.allSatisfy { abs(front[$0].w + back[$0].w - 1) < 1e-5 })
        XCTAssertTrue(front.indices.allSatisfy { abs(scalar[$0].x - 0.375*front[$0].w) < 1e-5 })
        XCTAssertTrue(ink.contains { $0.x == 1 })
        XCTAssertNotNil(tile.film().channels["ViewLayer.Mask.X"])
        let crop = try trace(.init(width:32,height:32,tileSize:16,cropX:3,cropY:5,
                                   cropWidth:16,cropHeight:15,transparentBackground:true))
        for pass in scene.shaderAOVs {
            let all = try XCTUnwrap(tile.passes[pass.name])
            let part = try XCTUnwrap(crop.passes[pass.name])
            XCTAssertTrue(part.indices.allSatisfy { part[$0] == all[($0/16+5)*32+3+$0%16] })
        }
    }
}
