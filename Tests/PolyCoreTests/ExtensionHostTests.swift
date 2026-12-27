import Foundation
import XCTest
import PolyCore
import PolyAutomation

final class ExtensionHostTests: XCTestCase {
    private static func review(_ fields: [String:Any] = [:]) throws -> ExtensionReview {
        var base: [String:Any] = ["version":1,"id":"org.macpoly.sample","title":"Sample","kind":"operation",
                                  "permissions":["document.edit"],"controls":[],"timeoutMS":1500,
                                  "script":"throw Error('private-script-marker');"]
        for (key,value) in fields { base[key] = value }
        return try ExtensionReview(bytes:JSONSerialization.data(withJSONObject:base))
    }

    func testStrictManifestBoundsAndPermissions() throws {
        XCTAssertNoThrow(try Self.review())
        for fields: [String:Any] in [["id":"../other"],["title":"Name\nFake"],["version":3],["timeoutMS":0],
            ["timeoutMS":10_001],["extra":1],["script":String(repeating:"a",count:70_000)],
            ["permissions":["document.edit","file.read"]],["kind":"importer"],
            ["permissions":["shell"]],["permissions":["document.edit","document.edit"]],
            ["controls":[["id":"size","title":"Size","minimum":1,"maximum":0,"initial":1]]]] {
            XCTAssertThrowsError(try Self.review(fields))
        }
    }

    @MainActor func testDocumentGrantLifetimeAndDeniedNetwork() async throws {
        let host = ExtensionHost()
        let first = DocumentSnapshot.makeEmpty()
        let second = DocumentSnapshot.makeEmpty()
        let item = try Self.review()
        let denied = try Self.review(["permissions":["document.edit","network"]])
        XCTAssertThrowsError(try host.install(denied))
        try host.install(item)
        XCTAssertThrowsError(try host.install(item))
        XCTAssertThrowsError(try host.grant(item.id,documentID:first.documentID,permissions:[.edit,.file]))
        try host.grant(item.id,documentID:first.documentID,permissions:[.edit])
        XCTAssertTrue(host.authorized(item.id,for:first.documentID))
        XCTAssertFalse(host.authorized(item.id,for:second.documentID))
        do {
            _ = try await host.prepare(item.id,snapshot:second)
            XCTFail("Unexpected cross-document access.")
        } catch { XCTAssertEqual(error as? ExtensionFailure,.denied) }
        host.disable(item.id)
        XCTAssertFalse(host.authorized(item.id,for:first.documentID))
        host.revoke(item.id)
        XCTAssertThrowsError(try host.grant(item.id,documentID:first.documentID,permissions:[.network]))
        XCTAssertTrue(host.events.allSatisfy { !$0.status.contains("private-script-marker") })
    }

    @MainActor func testReviewRejectsReinstalledIDAndMissingWorker() async throws {
        let host = ExtensionHost(workerExecutable:URL(fileURLWithPath:"/dev/null"))
        let initial = DocumentSnapshot.makeDefault()
        let old = try Self.review()
        let new = try Self.review(["script":"return null;"])
        try host.install(old)
        try host.remove(old.id)
        try host.install(new)
        XCTAssertThrowsError(try host.grant(new.id,documentID:initial.documentID,permissions:[.edit],
                                            reviewedDigest:old.digest)) {
            XCTAssertEqual($0 as? ExtensionFailure,.stale)
        }
        try host.grant(new.id,documentID:initial.documentID,permissions:[.edit],reviewedDigest:new.digest)
        do {
            _ = try await host.prepare(new.id,snapshot:initial,reviewedDigest:old.digest)
            XCTFail("A previous package review cannot launch different code.")
        } catch { XCTAssertEqual(error as? ExtensionFailure,.stale) }
        do {
            _ = try await host.prepare(new.id,snapshot:initial,reviewedDigest:new.digest)
            XCTFail("Missing helper should fail closed.")
        } catch { XCTAssertEqual(error as? ExtensionFailure,.isolation) }
    }

    @MainActor func testInstalledSnapshotSafeModeAndSymlinkRefusal() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let source = folder.appending(path:"asset.mpx")
        let link = folder.appending(path:"alias.mpx")
        let manifest = try Self.review().manifest
        try JSONEncoder().encode(manifest).write(to:source)
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:source)
        XCTAssertThrowsError(try ExtensionReview(url:link))
        let reviewed = try ExtensionReview(url:source)
        try Data("changed".utf8).write(to:source)
        let host = ExtensionHost(directory:folder)
        let id = DocumentID()
        try host.install(reviewed)
        try host.grant(manifest.id,documentID:id,permissions:[.edit])
        XCTAssertEqual(host.installed.first?.digest,reviewed.digest)
        let earlier = ExtensionHost(directory:folder)
        XCTAssertFalse(earlier.authorized(manifest.id,for:id))
        try host.setSafeMode(true)
        let reopened = ExtensionHost(directory:folder)
        XCTAssertTrue(reopened.safeMode)
        XCTAssertEqual(reopened.installed.first?.digest,reviewed.digest)
        XCTAssertThrowsError(try reopened.grant(manifest.id,documentID:id,permissions:[.edit]))
        try reopened.setSafeMode(false)
        let forced = ExtensionHost(directory:folder,forceSafeMode:true)
        XCTAssertThrowsError(try forced.setSafeMode(false))
        try Data("bad".utf8).write(to:folder.appending(path:"Installed-v1.json"))
        let damaged = ExtensionHost(directory:folder)
        XCTAssertTrue(damaged.safeMode)
        XCTAssertTrue(damaged.installed.isEmpty)
        XCTAssertThrowsError(try damaged.setSafeMode(false))
    }
}
