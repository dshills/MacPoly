import Foundation
import PolyCore
import XCTest
@testable import PolyJobs

final class SketchfabProviderTests: XCTestCase {
    private let uid = "3d89401bfcdc482c990d2b9536dc3c6d"
    private let by = "322a749bcfa841b29dff1e8a1bb74b0b"
    private var hit: [String: Any] {
        ["uid": uid, "name": "Table and Chairs", "publishedAt": "2020-08-08T19:25:55.485296",
         "faceCount": 7320, "vertexCount": 6394, "isAgeRestricted": false, "isDownloadable": true,
         "user": ["uid": "5482267ec9f2400c8f84bbe456c5ffe0", "username": "Graham.Jolliffe"],
         "license": ["uid": by, "label": "CC Attribution"], "archives": ["glb": ["size": 20131540]],
         "tags": [["name": "Victorian"]], "categories": [["name": "furniture-home"]],
         "thumbnails": ["images": [["width": 256, "size": 3127,
            "url": "https://media.sketchfab.com/models/\(uid)/thumbnails/frame/image.jpeg"]]]]
    }

    func testPageAndOfflineModelProvenance() throws {
        let payload = try JSONSerialization.data(withJSONObject: ["results": [hit, hit], "cursors": ["next": "24"],
                                                                  "next": "https://example.org", "extra": "ignored"])
        let page = try SketchfabProvider.parse(payload, category: "Furniture & Home")
        XCTAssertEqual(page.nextCursor, "24")
        XCTAssertEqual(page.catalog.count, 1)
        let asset = try XCTUnwrap(page.catalog.first)
        XCTAssertEqual(asset.license, "CC BY 4.0")
        XCTAssertEqual(asset.author, "Graham.Jolliffe")
        XCTAssertEqual(asset.thumbnail?.host, "media.sketchfab.com")
        XCTAssertTrue(asset.credit.contains("https://sketchfab.com/models/" + uid))
        XCTAssertEqual(asset.bytes, 20131540)
        let index = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: index) }
        page.remember(asset, in: index)
        let local = SketchfabProvider(index: index)
        XCTAssertEqual(local.catalog, [asset])
        XCTAssertNil(local.nextCursor)
        let file = index.appendingPathComponent(uid + ".json")
        var cached = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertNil(cached["extra"])
        cached["thumbnail"] = "https://example.org/bad.jpg"
        try JSONSerialization.data(withJSONObject: cached).write(to: file)
        XCTAssertTrue(SketchfabProvider(index: index).catalog.isEmpty)
    }

    func testRestrictLicenseAndDownloadEligibility() throws {
        var detail = hit
        detail["isProtected"] = false
        var license = ["uri": "https://api.sketchfab.com/v3/licenses/\(by)", "label": "CC Attribution",
                       "slug": "by", "url": "http://creativecommons.org/licenses/by/4.0/"]
        detail["license"] = license
        let verified = try XCTUnwrap(SketchfabModel(detail, detail: true))
        XCTAssertEqual(verified.asset.revision, SketchfabModel(hit)?.asset.revision)
        license["slug"] = "by-nc"
        detail["license"] = license
        XCTAssertNil(SketchfabModel(detail, detail: true))
        let changes: [String: Any] = [
            "uid": "../wrong", "isDownloadable": false, "isAgeRestricted": true,
            "license": ["uid": "b9ddc40b93e34cdca1fc152f39b9f375", "label": "CC Attribution"],
            "archives": ["glb": ["size": 257 << 20]], "name": "Forged\ncredits", "faceCount": 3_000_000
        ]
        for (field, value) in changes {
            var invalid = hit
            invalid[field] = value
            XCTAssertNil(SketchfabModel(invalid), field)
        }
        var cc0 = hit
        cc0["license"] = ["uid": "7c23a1ba438d4306920229c12afcb5f9", "label": "CC0 Public Domain"]
        XCTAssertEqual(SketchfabModel(cc0)?.asset.license, "CC0 1.0")
        XCTAssertNil(SketchfabModel(cc0, category: "People"))
        cc0["isAgeRestricted"] = nil
        XCTAssertNil(SketchfabModel(cc0))
    }

    func testTokenAndTicketBoundaries() async throws {
        let example = String(repeating: "a", count: 32)
        XCTAssertThrowsError(try SketchfabAccount.checked(example + "\nHeader: value"))
        XCTAssertThrowsError(try SketchfabAccount.checked(""))
        do {
            _ = try await SketchfabAPI.get("search", token: example)
            XCTFail("Public endpoints must reject authenticated requests")
        } catch { XCTAssertFalse(error.localizedDescription.contains(example)) }
        for url in ["https://example.org/archives/a.glb?foo=1", "http://media.sketchfab.com/archives/a.glb?foo=1",
                    "https://media.sketchfab.com/archives/a.glb", "https://media.sketchfab.com/other/a.glb?foo=1"] {
            let data = try JSONSerialization.data(withJSONObject: ["glb": ["url": url, "size": 128]])
            XCTAssertThrowsError(try SketchfabArchive(ticket: data, limit: 128))
        }
        let ticket = Data(#"{"glb":{"size":128,"url":"https://sketchfab-prod-media.s3.amazonaws.com/archives/model.glb?signature=example"}}"#.utf8)
        XCTAssertThrowsError(try SketchfabArchive(ticket: ticket, limit: 127))
        let valid = try SketchfabArchive(ticket: ticket, limit: 128)
        XCTAssertThrowsError(try valid.install(Data(count: 128), to: URL.temporaryDirectory))
    }

    func testGLBRequiresEmbeddedResources() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func install(_ json: String) throws -> URL {
            var scene = Data(json.utf8)
            while !scene.count.isMultiple(of: 4) { scene.append(0x20) }
            var glb = Data()
            for value in [0x46546C67, 2, 32 + scene.count, scene.count, 0x4E4F534A] {
                withUnsafeBytes(of: UInt32(value).littleEndian) { glb.append(contentsOf: $0) }
            }
            glb.append(scene)
            glb.append(contentsOf: [4, 0, 0, 0, 66, 73, 78, 0, 1, 2, 3, 4])
            let ticket = try JSONSerialization.data(withJSONObject: [
                "glb": ["url": "https://sketchfab-prod-media.s3.amazonaws.com/archives/model.glb?signature=example", "size": glb.count]
            ])
            return try SketchfabArchive(ticket: ticket, limit: 1024).install(glb, to: folder)
        }
        XCTAssertThrowsError(try install(#"{"buffers":[{"uri":"../external.bin","byteLength":4}]}"#))
        XCTAssertThrowsError(try install(#"{"buffers":[{"byteLength":4}],"images":[{"uri":"https://example.org/x.jpg"}]}"#))
        let file = try install(#"{"asset":{"version":"2.0"},"buffers":[{"byteLength":4}]}"#)
        XCTAssertEqual(file.lastPathComponent, "Model.glb")
    }

    func testZIPSidecarsAreRenamedAndLimitedToReferencedFiles() throws {
        // One nested glTF, one buffer, an image with a space and an unrelated executable.
        let bytes = try XCTUnwrap(Data(base64Encoded: """
            UEsDBBQAAAAIAMlbml0+zTMnbAAAAIIAAAAOAAAAa2l0L3NjZW5lLmdsdGZVi0EKwjAQRa9SBtyVWIorz+ANpIum/sYgjjIz
            ESXk7k6X3X3ee7/SrAqjc1fpA9H8Yt80hoFa31Es6+rU0bVSkbw5XcAIMTNtwc9wASe7uzq1yVF+zgn7i+FrRaDHKHl5HMZBc
            AtvTtSm9gdQSwMEFAAAAAgAyVuaXaPg45sGAAAABAAAAA0AAABraXQvc2NlbmUuYmluMzQyNgEAUEsDBBQAAAAIAMlbml0RzYLt
            BgAAAAQAAAAaAAAAa2l0L3RleHR1cmVzL2JyaWNrIHJlZC5wbmdLTEpOAQBQSwMEFAAAAAgAyVuaXeLWiA0IAAAABgAAAA0AAABr
            aXQvb3RoZXIuZXhly0zPyy9KBQBQSwECFAMUAAAACADJW5pdPs0zJ2wAAACCAAAADgAAAAAAAAAAAAAAgAEAAAAAa2l0L3NjZW5l
            LmdsdGZQSwECFAMUAAAACADJW5pdo+DjmwYAAAAEAAAADQAAAAAAAAAAAAAAgAGYAAAAa2l0L3NjZW5lLmJpblBLAQIUAxQAAAAI
            AMlbml0RzYLtBgAAAAQAAAAaAAAAAAAAAAAAAACAAckAAABraXQvdGV4dHVyZXMvYnJpY2sgcmVkLnBuZ1BLAQIUAxQAAAAIAMlb
            ml3i1ogNCAAAAAYAAAANAAAAAAAAAAAAAACAAQcBAABraXQvb3RoZXIuZXhlUEsFBgAAAAAEAAQA+gAAADoBAAAAAA==
            """, options: .ignoreUnknownCharacters))
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let payload = try JSONSerialization.data(withJSONObject: [
            "gltf": ["url": "https://sketchfab-prod-media.s3.amazonaws.com/archives/scene.zip?signature=example", "size": bytes.count]
        ])
        let ticket = try SketchfabArchive(ticket: payload, limit: Int64(bytes.count))
        let url = try ticket.install(bytes, to: folder)
        XCTAssertEqual(url.pathExtension, "gltf")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       ["Model.gltf", "Resource-0.bin", "Resource-1.png"])
        for path in ["../test.bin", "%2e%2e/test.bin", "/a.bin", "https://example.org/a.bin", "file:///tmp/a.bin", "a.sh"] {
            let scene = try JSONSerialization.data(withJSONObject: ["buffers": [["uri": path]]])
            XCTAssertThrowsError(try SketchfabArchive.localize(scene, parent: "", folder: folder) { _, _ in
                XCTFail("Unexpected external reference")
                return Data()
            })
        }
    }

    func testLivePublicSearchAndResolution() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MACPOLY_SKETCHFAB_LIVE"] == "1",
                          "Set MACPOLY_SKETCHFAB_LIVE=1 to check public search. No account is used.")
        let page = try await SketchfabProvider.search(query: "chair", category: "Furniture & Home")
        XCTAssertFalse(page.catalog.isEmpty)
        XCTAssertNotNil(page.nextCursor)
        XCTAssertTrue(page.catalog.allSatisfy { $0.category == "Furniture & Home" && ["CC0 1.0", "CC BY 4.0"].contains($0.license) })
        let first = try XCTUnwrap(page.catalog.first)
        let resolved = try await SketchfabProvider.resolve(id: first.id)
        XCTAssertEqual(resolved.catalog.first?.revision, first.revision)
        XCTAssertEqual(resolved.catalog.first?.bytes, first.bytes)
    }
}
