import PolyCore
import XCTest

final class ObjectSizeTests: XCTestCase {
    /// Edits copy whole objects many times. A larger object made a long edit overflow the 544 KB stack of a background thread in debug builds.
    func testCamerasDoNotMakeEveryObjectLarger() {
        XCTAssertLessThanOrEqual(MemoryLayout<ObjectKind>.stride, max(MemoryLayout<MeshObjectData>.stride, MemoryLayout<LightData>.stride))
        XCTAssertLessThanOrEqual(MemoryLayout<SceneObject>.stride, 832)
    }
}
