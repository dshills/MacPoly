import Metal
import PolyCore
import PolyStorage
import XCTest

/// A saved project with a link to a deleted object opens, renders and exports from the command line.
final class MissingTargetCLITests: XCTestCase {
    private func run(_ arguments: [String]) throws -> [String: Any] {
        let process = Process(), output = Pipe()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("macpoly")
        process.arguments = arguments + ["--json"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: data, as: UTF8.self))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testAnOldProjectShowsItsPictureAndSaysWhatIsMissing() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MissingTarget-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        doc.renderSettings.width = 64
        doc.renderSettings.height = 48
        func save(_ name: String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            _ = try PackageWriter().write(snapshot: doc, to: url)
            return url
        }
        let whole = try save("Whole.macpoly")
        doc.objects[box]?.constraints = [.init(kind: .trackTo(targetObjectID: ObjectID(), trackAxis: .negZ, upAxis: .y))]
        let dangling = try save("Dangling.macpoly")
        let read = try PackageReader().read(at: dangling)
        XCTAssertEqual(read.snapshot.semanticHash(), doc.semanticHash(), "Opening changes nothing")
        XCTAssertTrue(read.snapshot.repairIssues.isEmpty)

        func warnings(_ reply: [String: Any]) -> [String] {
            (reply["warnings"] as? [[String: Any]] ?? []).compactMap { $0["message"] as? String }.filter { $0.contains("‘Track To’") }
        }
        XCTAssertEqual(warnings(try run(["validate", dangling.path])).count, 1)
        var pictures = [Data]()
        for (package, count) in [(whole, 0), (dangling, 1)] {
            let url = folder.appendingPathComponent("\(UUID()).png")
            XCTAssertEqual(warnings(try run(["render", package.path, "--frame", "0", "--output", url.path])).count, count)
            pictures.append(try Data(contentsOf: url))
        }
        XCTAssertEqual(pictures[0], pictures[1], "The object stands where it would without the constraint")
    }
}
