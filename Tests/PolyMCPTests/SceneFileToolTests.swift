import Foundation
import PolyCore
import PolyExchange
import PolyStorage
@testable import PolyMCP
import XCTest

/// Importing scenes and recording motion the way an agent does.
final class SceneFileToolTests: XCTestCase {
    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/Parity")

    /// A project has to come back exactly as it was imported.
    func testEverySampleSavesAndReopens() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["alembic/motion.abc", "usd/motion.usda", "usd/layers.usdz", "fbx/rig.fbx", "fbx/optics.fbx"] {
            let scene = try SceneImportSettings().read(Self.fixtures.appendingPathComponent(path)).snapshot, copy = root.appendingPathComponent(path.replacingOccurrences(of: "/", with: "-") + ".macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: copy)
            let opened = try PackageReader().read(at: copy)
            XCTAssertFalse(opened.requiresRepair, path)
            XCTAssertEqual(opened.snapshot.semanticHash(), scene.semanticHash(), path)
        }
    }

    func testInspectBlendReportsTheSharedInventoryWithoutImportOrPublication() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Scene.blend"), output = root.appendingPathComponent("copy.macpoly")
        try BlendSave.write(snapshot: .makeDefault(), to: file, acceptLosses: true)
        let bytes = try Data(contentsOf: file)
        let broken = root.appendingPathComponent("Broken.blend")
        try bytes.prefix(40).write(to: broken)
        let scene = DocumentSnapshot.makeEmpty(), host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        XCTAssertEqual(MCPToolGuide.search("inspect blender project").first?.name, "inspect_blend")
        XCTAssertEqual(MCPToolGuide.annotations(for: "inspect_blend")["readOnlyHint"], .bool(true))
        let args: [String:JSONValue] = ["path": .string(file.path)]
        let inspected = await registry.callTool(name: "inspect_blend", arguments: args)
        let expected = try JSONEncoder().encode(BlendProject(from: file).inventory)
        XCTAssertFalse(inspected.isError)
        XCTAssertEqual(inspected.answer, try JSONDecoder().decode(JSONValue.self, from: expected))
        for bad: [String:JSONValue] in [[:], ["path": .bool(false)], ["path": .string(broken.path)],
            ["path": .string(file.path), "outputPath": .string(output.path)],
            ["path": .string(file.path), "acceptLosses": .bool(true)]] {
            let rejected = await registry.callTool(name: "inspect_blend", arguments: bad)
            XCTAssertTrue(rejected.isError, "\(bad)")
        }
        let unchanged = await host.readSnapshot()
        XCTAssertEqual(unchanged.semanticHash(), scene.semanticHash())
        XCTAssertEqual(unchanged.revision, scene.revision)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testConvertBlendRequiresReviewAndPublishesOnlyANewCopy() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Source.blend"), copy = folder.appendingPathComponent("Copy.macpoly")
        let original = DocumentSnapshot.makeDefault()
        try BlendSave.write(snapshot: original, to: source, acceptLosses: true)
        let bytes = try Data(contentsOf: source)
        let inventory = try BlendProject(from: source).inventory
        XCTAssertFalse(inventory.conversionLosses.isEmpty)
        let scene = DocumentSnapshot.makeEmpty(), current = folder.appendingPathComponent("Open.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: current)
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene, fileURL: current)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let history = await host.readHistorySummary(), selection = await host.readSelection()
        XCTAssertEqual(MCPToolGuide.search("convert blender project").first?.name, "convert_blend")
        XCTAssertEqual(MCPToolGuide.annotations(for: "convert_blend")["readOnlyHint"], .bool(false))
        XCTAssertTrue(MCPToolGuide.onlyLooks("convert_blend"))
        func convert(_ extra: [String: JSONValue]) async -> MCPToolCallResult {
            var args: [String: JSONValue] = ["path": .string(source.path), "destination": .string(copy.path)]
            args.merge(extra) { _, new in new }
            return await registry.callTool(name: "convert_blend", arguments: args)
        }
        let nested = current.appendingPathComponent("Other.macpoly")
        let malformed = folder.appendingPathComponent("Broken.blend")
        try bytes.prefix(40).write(to: malformed)
        for bad: [String: JSONValue] in [
            [:], ["acceptLosses": .bool(false)], ["acceptLosses": .string("true")],
            ["libraryRoot": .string(folder.path)], ["acceptLosses": .bool(true), "libraryRoot": .string("")],
            ["acceptLosses": .bool(true), "libraryRoot": .string(source.path)],
            ["acceptLosses": .bool(true), "destination": .string(nested.path)],
            ["acceptLosses": .bool(true), "destination": .string(folder.appendingPathComponent("copy.bin").path)],
            ["acceptLosses": .bool(true), "destination": .null], ["acceptLosses": .bool(true), "path": .null],
            ["acceptLosses": .bool(true), "path": .string(malformed.path)]
        ] {
            let result = await convert(bad)
            XCTAssertTrue(result.isError, "\(bad)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: nested.path))
        let approved: [String: JSONValue] = ["acceptLosses": .bool(true), "libraryRoot": .string(folder.path)]
        let saved = await convert(approved)
        XCTAssertFalse(saved.isError, "\(saved.answer ?? .null)")
        XCTAssertEqual(saved.answer, try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(inventory)))
        let reopened = try PackageReader().read(at: copy)
        XCTAssertFalse(reopened.requiresRepair)
        XCTAssertEqual(reopened.snapshot.objects.values.map(\.name).sorted(), original.objects.values.map(\.name).sorted())
        let second = await convert(approved)
        XCTAssertTrue(second.isError)
        XCTAssertEqual(try PackageReader().read(at: copy).snapshot.documentID, reopened.snapshot.documentID)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        let after = await host.readSnapshot(), unchanged = await host.readHistorySummary()
        let stillOpen = await host.readFileURL(), selected = await host.readSelection()
        XCTAssertEqual(stillOpen, current)
        XCTAssertEqual(selected, selection)
        XCTAssertEqual(unchanged, history)
        XCTAssertEqual(after.semanticHash(), scene.semanticHash())
        XCTAssertEqual(after.revision, scene.revision)
    }

    func testLosslessConversionStillNeedsExplicitLibraryAccess() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cube = try DocumentReducer.apply(command: .addPrimitive(name: "Cube", kind: .cube()), to: .makeEmpty(),
                                             selection: SelectionState()).get().snapshot
        let source = folder.appendingPathComponent("Cube.blend"), copy = folder.appendingPathComponent("Cube.macpoly")
        try BlendSave.write(snapshot: cube, to: source, acceptLosses: true)
        XCTAssertTrue(try BlendProject(from: source).inventory.conversionLosses.isEmpty)
        let registry = MCPToolRegistry(host: InMemoryMCPDocumentHost(), renderEngine: MCPRenderEngine())
        var args: [String: JSONValue] = ["path": .string(source.path), "destination": .string(copy.path), "libraryRoot": .string(folder.path)]
        let refused = await registry.callTool(name: "convert_blend", arguments: args)
        XCTAssertTrue(refused.isError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        args["libraryRoot"] = nil
        let done = await registry.callTool(name: "convert_blend", arguments: args)
        XCTAssertFalse(done.isError, "\(done.answer ?? .null)")
        XCTAssertEqual(try PackageReader().read(at: copy).snapshot.objects.values.map(\.name), ["Cube"])
    }

    func testAChangedFileReplacesItsEarlierImport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("Crate.glb")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func save(_ kind: PrimitiveKind) throws {
            let scene = try DocumentReducer.apply(command: .addPrimitive(name: "Crate", kind: kind), to: .makeEmpty(name: "Crate"), selection: SelectionState()).get().snapshot
            try GLBExporter.exportGLB(snapshot: scene, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: scene).requiredLossCodes)).data.write(to: file)
        }
        let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty()), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func call(_ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "import_scene", arguments: more.merging(["paths": .array([.string(file.path)])]) { a, _ in a })
        }
        try save(.cube())
        let early = await call(["earlier": .string("replace")])
        XCTAssertTrue(early.isError, "There is nothing to replace yet.")
        let first = await call()
        XCTAssertFalse(first.isError, "\(first.answer ?? .null)")
        try save(.uvSphere())
        let seen = await call(["action": .string("inspect")])
        XCTAssertEqual(seen.answer?["files"]?.arrayValue?.first?["earlierImport"]?["newShape"]?.arrayValue?.compactMap(\.stringValue), ["Crate"])
        let before = await host.readSnapshot(), done = await call(["earlier": .string("replace")]), after = await host.readSnapshot()
        XCTAssertFalse(done.isError, "\(done.answer ?? .null)")
        XCTAssertEqual(after.objects.count, before.objects.count)
        let id = try XCTUnwrap(before.objects.values.first { $0.kind.meshData != nil }?.id)
        XCTAssertGreaterThan(try XCTUnwrap(after.objects[id]?.kind.meshData.flatMap { after.meshes[$0.meshID] }).vertexCount, 24)
        for bad: [String: JSONValue] in [["earlier": .string("maybe")], ["earlier": .string("replace"), "replaceScene": .bool(true)], ["editedHere": .string("guess")]] {
            let refused = await call(bad)
            XCTAssertTrue(refused.isError, "\(bad)")
        }
    }

    func testInspectImportRecordSaveAndPlay() async throws {
        let empty = DocumentSnapshot.makeEmpty(), host = InMemoryMCPDocumentHost(initialSnapshot: empty)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let paths = JSONValue.array(["usd/motion.usda", "alembic/motion.abc"].map { .string(Self.fixtures.appendingPathComponent($0).path) })

        let seen = await registry.callTool(name: "import_scene", arguments: ["paths": paths, "action": .string("inspect")])
        XCTAssertFalse(seen.isError, "\(seen.answer ?? .null)")
        XCTAssertEqual(seen.answer?["files"]?.arrayValue?.count, 2)
        XCTAssertEqual(seen.answer?["files"]?.arrayValue?.first?["animated"]?.boolValue, true)
        var now = await host.readSnapshot()
        XCTAssertEqual(now.semanticHash(), empty.semanticHash(), "Looking changes nothing.")
        for bad: [String: JSONValue] in [[:], ["paths": .array([.string("/no/such.fbx")])], ["paths": paths, "versions": .object(["/No{one}": .string("x")])], ["paths": paths, "alembicUnit": .string("miles")]] {
            let refused = await registry.callTool(name: "import_scene", arguments: bad)
            XCTAssertTrue(refused.isError, "\(bad)")
        }
        let added = await registry.callTool(name: "import_scene", arguments: ["paths": paths])
        XCTAssertFalse(added.isError, "\(added.answer ?? .null)")
        now = await host.readSnapshot()
        XCTAssertNotNil(now.renderSettings.activeClipID)
        let body = try XCTUnwrap(now.objects.values.first { $0.kind.meshData?.skinBinding != nil })

        func motion(_ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: "motion_cache", arguments: more.merging(["object": .string(body.id.uuidString), "action": .string(action)]) { a, _ in a })
        }
        let file = folder.appendingPathComponent("body.pc2").path
        let missing = await motion("set", ["speed": .double(2)])
        XCTAssertTrue(missing.isError, "There is nothing to change yet.")
        let saved = await motion("save", ["path": .string(file)])
        XCTAssertFalse(saved.isError, "\(saved.answer ?? .null)")
        let twice = await motion("save", ["path": .string(file)])
        XCTAssertTrue(twice.isError, "It does not replace a file.")
        let recorded = await motion("record")
        XCTAssertFalse(recorded.isError, "\(recorded.answer ?? .null)")
        let opened = await motion("open", ["path": .string(file), "speed": .double(2)])
        XCTAssertFalse(opened.isError, "\(opened.answer ?? .null)")
        XCTAssertEqual(opened.answer?["motion"]?["frames"]?.intValue, recorded.answer?["motion"]?["frames"]?.intValue)
        now = await host.readSnapshot()
        XCTAssertEqual(now.meshCaches[body.id]?.speed, 2)
        let removed = await motion("remove")
        XCTAssertFalse(removed.isError)
        now = await host.readSnapshot()
        XCTAssertNil(now.meshCaches[body.id])
    }
}

private extension MCPToolCallResult {
    var answer: JSONValue? {
        content.first?.jsonValue.objectValue?["text"]?.stringValue.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
    }
}
