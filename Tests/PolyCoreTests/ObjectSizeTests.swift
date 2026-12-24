import PolyCore
import XCTest

final class ObjectSizeTests: XCTestCase {
    /// Edits copy whole objects many times. At 928 bytes, building the windmill overflowed the 544 KB stack of a background thread
    /// in debug builds. Put larger settings behind a reference instead of raising this limit.
    func testCamerasDoNotMakeEveryObjectLarger() {
        XCTAssertLessThanOrEqual(MemoryLayout<ObjectKind>.stride, max(MemoryLayout<MeshObjectData>.stride, MemoryLayout<LightData>.stride))
        XCTAssertLessThanOrEqual(MemoryLayout<SceneObject>.stride, 896)
    }
}
