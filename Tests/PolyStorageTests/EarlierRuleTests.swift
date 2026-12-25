import PolyCore
import PolyStorage
import XCTest

/// Projects with rules between objects and tilting feet, saved by the first version that had them, stay exactly as they are.
final class EarlierRuleTests: XCTestCase {
    private func files(in folder: URL) throws -> [String: Data] {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let walk = try XCTUnwrap(FileManager.default.enumerator(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey]))
        var found = [String: Data]()
        for case let file as URL in walk where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            found[file.standardizedFileURL.path.replacingOccurrences(of: root, with: "")] = try Data(contentsOf: file)
        }
        return found
    }

    func testAnEarlierProjectSavesTheSameBytes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let old = root.appending(path: "Fixtures/ObjectRules/Rules.macpoly"), new = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: new) }
        let read = try PackageReader().read(at: old), scene = read.snapshot
        let rules = scene.objects.values.flatMap(\.constraints)
        XCTAssertEqual(rules.count, 9)
        XCTAssertEqual(rules.filter { $0.kind.rule != nil }.count, 8)
        XCTAssertEqual(rules.filter { $0.targetBone != nil }.count, 2)
        XCTAssertNotNil(scene.skeletons.values.first?.ikConstraints.first?.flatTurn)

        let written = try PackageWriter().write(snapshot: scene, to: new)
        XCTAssertEqual(written.manifest.requiredFeatures.sorted(), read.manifest.requiredFeatures.sorted())
        var before = try files(in: old), after = try files(in: new)
        // The manifest counts the saves and has their time.
        before["manifest.json"] = nil
        after["manifest.json"] = nil
        XCTAssertGreaterThan(before.count, 10)
        XCTAssertEqual(before.keys.sorted(), after.keys.sorted())
        for (name, bytes) in before { XCTAssertEqual(after[name], bytes, "\(name) changed.") }
    }
}
