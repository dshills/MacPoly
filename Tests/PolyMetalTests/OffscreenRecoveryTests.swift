import Foundation
import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

final class OffscreenRecoveryTests: XCTestCase {
    private func failure(_ code: MTLCommandBufferError.Code) -> TraceBatchFailure {
        TraceBatchFailure(cause: NSError(domain: MTLCommandBufferErrorDomain, code: Int(code.rawValue)),
                          message: "Discarded")
    }

    func testColdReplayMatchesFirstFrameAndRebuildsInputs() throws {
        let renderer = try OffscreenRenderer()
        let packet = SceneEvaluator().evaluate(snapshot:.makeDefault(), frame:0, quality:.full)
        let settings = RenderSettings(width:128,height:80,samplesPerPixel:4)
        var expected: [UInt8]?
        var attempts = 0
        let recovered = try renderer.recoverFrame(forRender:true,isCancelled:{ false }) {
            attempts += 1
            let output = try renderer.renderFrame(packet:packet,settings:settings)
            if attempts == 1 {
                expected = output.rgba8SRGBBytes
                throw failure(.internal)
            }
            return output
        }
        XCTAssertEqual(attempts,2)
        XCTAssertEqual(expected,recovered.rgba8SRGBBytes)
    }

    func testNeverPublishOrLoopOnFailure() throws {
        let renderer = try OffscreenRenderer()
        for (code,expected) in [(MTLCommandBufferError.Code.timeout,2),(.internal,2),(.pageFault,1),
                                (.outOfMemory,1),(.invalidResource,1),(.accessRevoked,1)] {
            var attempts = 0
            XCTAssertThrowsError(try renderer.recoverFrame(forRender:true,isCancelled:{ false }) { () -> Data in
                attempts += 1
                throw failure(code)
            }) { XCTAssertEqual($0 as? PolyMetalError,.commandExecutionFailed("Discarded")) }
            XCTAssertEqual(attempts,expected)
        }
        var ran = false
        XCTAssertThrowsError(try renderer.recoverFrame(forRender:true,isCancelled:{ ran }) { () -> Data in
            XCTAssertFalse(ran)
            ran = true
            throw failure(.timeout)
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(ran)
        var previews = 0
        XCTAssertThrowsError(try renderer.recoverFrame(forRender:false,isCancelled:{ false }) { () -> Data in
            previews += 1
            throw failure(.timeout)
        })
        XCTAssertEqual(previews,1)
    }
}
