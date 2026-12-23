import Foundation
import PolyGeometry
import XCTest
@testable import PolyCore

final class FastTextTests: XCTestCase {
    func testHexTextMatchesFoundation() {
        let bytes = (0...255).map(UInt8.init)
        XCTAssertEqual(bytes.hexText, bytes.map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual([UInt8]().hexText, "")
    }

    func testNumberTextMatchesPrintf() {
        var rng = SystemRandomNumberGenerator()
        var values: [Double] = [0, -0.0, 1, -1, 0.1, 1e-5, 1e-4, 123456, 1234567, 999999.5, 1e15, 1e16, 1e300, 5e-324]
        for _ in 0..<20_000 {
            let bits = Double(bitPattern: rng.next())
            if bits.isFinite { values.append(bits) }
            values.append(Double.random(in: -1000...1000, using: &rng))
            values.append(Double(Float.random(in: -1...1, using: &rng)))
        }
        for precision in [Int32(6), 15] {
            for value in values {
                var text = [CChar](repeating: 0, count: 64)
                let count = pg_format_general(value, precision, &text, text.count)
                let fast = String(decoding: text[..<count].map(UInt8.init(bitPattern:)), as: UTF8.self)
                XCTAssertEqual(fast, String(format: "%.\(precision)g", value))
            }
        }
    }
}
