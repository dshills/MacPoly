import XCTest
import PolyCore
@testable import PolyStorage
final class ExampleTests: XCTestCase {
    func testQ05ExampleCopies() throws {
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("project.yml").path) {
            guard root.pathComponents.count > 1 else { return XCTFail("No project root") }
            root.deleteLastPathComponent()
        }
        let examples = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Examples"),
            includingPropertiesForKeys: nil).filter { $0.pathExtension == "macpoly" }.sorted { $0.path < $1.path }
        XCTAssertFalse(examples.isEmpty)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Four independent lanes. Each package is still read, copied and compared in full.
        let lanes = 4
        DispatchQueue.concurrentPerform(iterations: lanes) { lane in
            for index in stride(from: lane, to: examples.count, by: lanes) {
                let source = examples[index]
                autoreleasepool {
                    let destination = folder.appendingPathComponent(source.lastPathComponent)
                    do {
                        let original = try PackageReader().read(at: source)
                        _ = try PackageMigration.migrateCopy(from: source, to: destination)
                        let copy = try PackageReader().read(at: destination)
                        XCTAssertEqual(copy.snapshot.semanticHash(), original.snapshot.semanticHash(), source.lastPathComponent)
                        XCTAssertNotEqual(copy.snapshot.documentID, original.snapshot.documentID)
                        try FileManager.default.removeItem(at: destination)
                    } catch { XCTFail("\(source.lastPathComponent) failed copy. \(error) \(FileFault.recent)") }
                }
            }
        }
    }
}
