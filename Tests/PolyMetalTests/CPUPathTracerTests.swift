import Foundation
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class CPUPathTracerTests: XCTestCase {
    func testPortableCropDeterminismAndAOVs() throws {
        let packet = SceneEvaluator().evaluate(snapshot:.makeDefault(),quality:.full)
        let config = PathTracerSettings(samplesPerPixel:3,maxBounces:3,enableDenoiser:true,enableAOVExport:true)
        let renderer = CPUPathTracer()
        var reference: PathTraceTile?
        try renderer.renderTiles(packet:packet,settings:config,plan:.init(width:61,height:41,tileSize:64)) {
            reference = $0
        }
        let whole = try XCTUnwrap(reference)
        XCTAssertTrue(whole.depth.contains { $0 > 0 })
        XCTAssertTrue(whole.beauty.contains { $0.x > 0 })
        let plan = PathTraceTilePlan(width:61,height:41,tileSize:17,cropX:5,cropY:3,cropWidth:47,cropHeight:31)
        var covered = 0
        try renderer.renderTiles(packet:packet,settings:config,plan:plan) { tile in
            let direct = try XCTUnwrap(tile.passes["Direct"])
            let indirect = try XCTUnwrap(tile.passes["Indirect"])
            let emission = try XCTUnwrap(tile.passes["Emission"])
            let diffuse = try XCTUnwrap(tile.passes["Diffuse"])
            let glossy = try XCTUnwrap(tile.passes["Glossy"])
            let transmission = try XCTUnwrap(tile.passes["Transmission"])
            for i in tile.beauty.indices {
                let j = (tile.y+3+i/tile.width)*61 + tile.x+5+i%tile.width
                XCTAssertEqual(tile.beauty[i],whole.beauty[j])
                XCTAssertEqual(tile.rgba8[i*4..<(i+1)*4],whole.rgba8[j*4..<(j+1)*4])
                let sum = direct[i] + indirect[i] + emission[i]
                let lobes = diffuse[i] + glossy[i] + transmission[i] + emission[i]
                for k in 0..<3 {
                    XCTAssertEqual(sum[k],whole.beauty[j][k],accuracy:1e-5)
                    XCTAssertEqual(lobes[k],whole.beauty[j][k],accuracy:1e-5)
                }
                covered += 1
            }
        }
        XCTAssertEqual(covered,47*31)
        XCTAssertThrowsError(try renderer.renderTiles(packet:packet,settings:config,plan:plan,
            isCancelled:{ true },consume:{ _ in XCTFail("Cancelled tile published") })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}
