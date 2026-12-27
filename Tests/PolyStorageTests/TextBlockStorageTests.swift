import Foundation
import PolyCore
import PolyAutomation
import XCTest
@testable import PolyStorage

final class TextBlockStorageTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:url) }
        return url
    }

    private var blocks: [TextBlock] {
        [.init(name:"Inert.py",language:.python,body:"import os\r\nraise RuntimeError()\r\n"),
         .init(name:"空",body:"e\u{301} 📐\n"),.init(name:"Empty"),
         .init(name:"Example.py",language:.python,body:"bpy.ops.mesh.primitive_cube_add()")]
    }

    func testFeatureGateRoundTripAndDeletion() throws {
        let root = try folder(), url = root.appending(path:"Shot.macpoly")
        var source = DocumentSnapshot.makeEmpty()
        let legacy = try PackageWriter().write(snapshot:source,to:url)
        XCTAssertFalse(legacy.manifest.requiredFeatures.contains("text-blocks.v1"))
        XCTAssertTrue(try PackageReader().read(at:url).snapshot.textBlocks.isEmpty)
        source.textBlocks = blocks
        let save = try PackageWriter().write(snapshot:source,to:url)
        XCTAssertEqual(save.manifest.minimumReaderVersion,"1.12.0")
        XCTAssertTrue(save.manifest.requiredFeatures.contains("text-blocks.v1"))
        var tampered = save.manifest
        tampered.minimumReaderVersion = "1.11.0"
        XCTAssertThrowsError(try PackageFeature.validate(manifest:tampered,snapshot:source,limits:.default))
        tampered = save.manifest
        tampered.requiredFeatures = []
        XCTAssertThrowsError(try PackageFeature.validate(manifest:tampered,snapshot:source,limits:.default))
        let read = try PackageReader().read(at:url)
        XCTAssertEqual(read.snapshot.semanticHash(),source.semanticHash())
        XCTAssertEqual(read.snapshot.textBlocks,source.textBlocks)
        XCTAssertTrue(read.snapshot.objects.isEmpty)
        XCTAssertThrowsError(try PythonConsole.prepare(read.snapshot.textBlocks[0].body,snapshot:read.snapshot))
        source.textBlocks.append(source.textBlocks[0])
        XCTAssertThrowsError(try PackageWriter().write(snapshot:source,to:url))
        XCTAssertEqual(try PackageReader().read(at:url).snapshot.textBlocks,read.snapshot.textBlocks)
        source.textBlocks.removeAll()
        let cleared = try PackageWriter().write(snapshot:source,to:url)
        XCTAssertEqual(cleared.manifest.requiredFeatures,legacy.manifest.requiredFeatures)
        XCTAssertEqual(cleared.manifest.minimumReaderVersion,legacy.manifest.minimumReaderVersion)
    }

    func testInertRecovery() async throws {
        let root = try folder()
        let manager = RecoveryManager(baseDirectory:root)
        var source = DocumentSnapshot.makeEmpty()
        source.textBlocks = blocks
        _ = try await manager.writeCheckpoint(for:source,isUntitled:true)
        let copies = try await manager.discoverRecoverableDocuments()
        let info = try XCTUnwrap(copies.first)
        let copy = try await manager.openRecoveredCopy(from:info)
        XCTAssertEqual(copy.snapshot.textBlocks,source.textBlocks)
        XCTAssertTrue(copy.snapshot.objects.isEmpty)
    }

    func testRejectUnknownExecutionMetadata() throws {
        let data = try PackageCodec.encodeScene(from:.makeEmpty())
        var dict = try CanonicalJSONParser.parseObject(data:data,memberName:"scene.json")
        var unknown = [String:Data]()
        let text: [String:CanonicalJSONValue] = ["id":.string(UUID().uuidString),
            "name":.string("x"),"language":.string("python"),"body":.string("import bpy")]
        for extra in ["trusted","autorun","externalPath","enabled"] {
            var record = text
            record[extra] = .bool(true)
            dict["textBlocks"] = .array([.object(record)])
            XCTAssertThrowsError(try PackageCodec.decodeScene(from:dict,unknownOptionalJSON:&unknown))
        }
        dict["textBlocks"] = .array([.object(text),.object(text)])
        XCTAssertThrowsError(try PackageCodec.decodeScene(from:dict,unknownOptionalJSON:&unknown))
    }

    func testExternalFileRevisionSymlinkPackageAndInputLimits() throws {
        let root = try folder(), url = root.appending(path:"Example.py")
        let file = try ExternalTextFile.create("print(1)\r\n",at:url)
        XCTAssertEqual(try ExternalTextFile.read(url).body,"print(1)\r\n")
        XCTAssertThrowsError(try ExternalTextFile.create("",at:url))
        let newer = try file.saving("π\n")
        XCTAssertThrowsError(try file.saving("stale"))
        XCTAssertEqual(try ExternalTextFile.read(url).body,"π\n")
        try Data("updated".utf8).write(to:url)
        XCTAssertThrowsError(try newer.saving("other"))
        let redirected = root.appending(path:"Alias.txt")
        try FileManager.default.createSymbolicLink(at:redirected,withDestinationURL:url)
        XCTAssertThrowsError(try ExternalTextFile.read(redirected))
        XCTAssertThrowsError(try ExternalTextFile.create("x",at:redirected))
        let package = root.appending(path:"Test.macpoly")
        try FileManager.default.createDirectory(at:package,withIntermediateDirectories:false)
        XCTAssertThrowsError(try ExternalTextFile.create("x",at:package.appending(path:"Data.py")))
        for invalid in [Data([0xff]),Data([0]),Data(repeating:65,count:TextBlock.maximumBytes+1)] {
            try invalid.write(to:url)
            XCTAssertThrowsError(try ExternalTextFile.read(url))
        }
    }
}
