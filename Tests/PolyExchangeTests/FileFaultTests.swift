import PolyCore
@testable import PolyExchange
import PolyStorage
import XCTest

/// The reason that the system gave for a refused file is kept, while the sentence for the person stays the same.
final class FileFaultTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileFault-\(UUID().uuidString)").standardizedFileURL.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for name in ["locked", "secret.png"] { chmod(folder.appendingPathComponent(name).path, 0o700) }
        try FileManager.default.removeItem(at: folder)
    }

    private func faults(_ name: String) -> [FileFault] { FileFault.recent.filter { $0.path == folder.appendingPathComponent(name).path } }

    func testAReferenceKeepsTheErrorNumber() throws {
        let locked = folder.appendingPathComponent("secret.png")
        try Data([1]).write(to: locked)
        XCTAssertEqual(chmod(locked.path, 0), 0)
        let root = try ExchangeRoot(folder), source = folder.appendingPathComponent("scene.gltf")
        for (name, code) in [("secret.png", EACCES), ("missing.png", ENOENT)] {
            XCTAssertThrowsError(try root.read(name, relativeTo: source)) {
                XCTAssertEqual($0 as? ExchangeError, .invalidInput("Reference must name a regular local file under the authorized root."))
            }
            XCTAssertEqual(faults(name).map(\.code), [code], name)
            XCTAssertEqual(faults(name).first?.call, "openat")
        }
        XCTAssertThrowsError(try root.read("../outside.png", relativeTo: source))
        XCTAssertTrue(FileFault.recent.allSatisfy { !$0.path.hasSuffix("outside.png") }, "a refusal of our own is no fault of the system")
    }

    func testAFolderKeepsTheErrorNumberBehindFoundation() throws {
        let locked = folder.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
        XCTAssertEqual(chmod(locked.path, 0), 0)
        XCTAssertThrowsError(try LocalFileSystem().contentsOfDirectory(at: locked)) {
            XCTAssertEqual($0 as? StorageError, .permissionDenied(path: locked.path))
        }
        let fault = try XCTUnwrap(faults("locked").first)
        XCTAssertEqual(fault.code, EACCES)
        XCTAssertEqual(fault.call, "contentsOfDirectory")
        XCTAssertTrue(fault.description.contains("errno 13"), fault.description)
    }

    func testAnInterruptedCallCanBeRecognised() {
        let inner = NSError(domain: NSPOSIXErrorDomain, code: Int(EINTR))
        let outer = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [NSUnderlyingErrorKey: inner])
        FileFault.record("contentsOfDirectory", path: folder.appendingPathComponent("busy").path, error: outer)
        FileFault.record("read", path: folder.appendingPathComponent("odd").path, error: NSError(domain: NSCocoaErrorDomain, code: 256))
        XCTAssertEqual(faults("busy").first?.code, EINTR)
        XCTAssertNil(try XCTUnwrap(faults("odd").first).code)
        for i in 0..<200 { FileFault.record("open", path: "/\(i)", code: EIO) }
        XCTAssertEqual(FileFault.recent.count, 64)
    }
}
