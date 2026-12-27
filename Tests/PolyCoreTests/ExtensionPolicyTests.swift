import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import PolyCore
@testable import PolyAutomation

final class ExtensionPolicyTests: XCTestCase {
    private typealias Command = [String: Any]
    private static let everything: [ExtensionPermission] = [.read, .edit, .meshRead, .meshEdit, .materialRead, .materialEdit,
                                                            .modifierRead, .modifierEdit, .export]

    private func manifest(_ permissions: [ExtensionPermission] = everything, version: Int = 2, kind: String = "operation") throws -> ExtensionManifest {
        try .decode(JSONSerialization.data(withJSONObject: ["version": version, "id": "org.macpoly.test", "title": "Test", "kind": kind,
            "permissions": permissions.map(\.rawValue), "controls": [], "timeoutMS": 1000, "script": "return null;"]))
    }

    private func review(_ commands: [Command], _ manifest: ExtensionManifest, _ offer: ExtensionOffer) throws -> ExtensionProposal {
        try ExtensionPolicy.review(JSONSerialization.data(withJSONObject: ["version": manifest.version, "commands": commands]),
                                   manifest: manifest, offer: offer)
    }

    private func assertRejected(_ failure: ExtensionFailure, _ work: @autoclosure () throws -> Any,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try work(), file: file, line: line) {
            XCTAssertEqual(($0 as? ExtensionRejection)?.failure ?? $0 as? ExtensionFailure, failure, file: file, line: line)
        }
    }

    private func offer(_ snapshot: DocumentSnapshot, _ manifest: ExtensionManifest) throws -> ExtensionOffer {
        try ExtensionDisclosure.input(manifest, snapshot: snapshot, selection: snapshot.defaultInitialSelection,
                                      controls: [:], file: nil, images: []).offer
    }

    func testManifestPermissionsDependOnVersion() throws {
        XCTAssertNoThrow(try manifest())
        XCTAssertNoThrow(try manifest([.export]))
        XCTAssertThrowsError(try manifest(version: 3))
        // API 1 cannot name a new permission, and still needs document.edit.
        for permission in ExtensionPermission.allCases where !ExtensionPermission.firstVersion.contains(permission) {
            XCTAssertThrowsError(try manifest([.read, .edit, permission], version: 1), permission.rawValue)
        }
        XCTAssertThrowsError(try manifest([.read], version: 1))
        XCTAssertThrowsError(try manifest([.read, .meshRead]), "Nothing to do")
        XCTAssertThrowsError(try manifest([.edit, .meshRead]), "Geometry names objects")
        XCTAssertThrowsError(try manifest([.edit, .file]), "Only importers read files")
    }

    func testEveryOperationNeedsItsOwnPermission() throws {
        XCTAssertEqual(ExtensionPolicy.operations(for: try manifest([.read, .edit], version: 1)),
                       ["object.add", "object.rename", "object.transform", "selection.set"])
        let groups: [(ExtensionPermission, String)] = [(.edit, "object.rename"), (.meshEdit, "mesh.edit"),
            (.materialEdit, "material.set"), (.modifierEdit, "modifier.apply"), (.export, "document.export")]
        for (permission, operation) in groups {
            for (other, _) in groups {
                let allowed = ExtensionPolicy.operations(for: try manifest([.read, other]))
                XCTAssertEqual(allowed.contains(operation), other == permission, "\(other) \(operation)")
            }
        }
        // Reads that could not reach the script, and operations outside the API.
        let all = try manifest()
        for op in ["mesh.read", "materials.list", "object.remove", "capabilities", "file.open"] {
            assertRejected(.unsupported, try review([["op": op]], all, .init(fresh: [])))
        }
        let scene = DocumentSnapshot.makeDefault()
        let limited = try manifest([.read, .edit])
        XCTAssertThrowsError(try review([["op": "mesh.edit", "id": scene.objectOrder[0].uuidString]], limited, offer(scene, limited))) {
            XCTAssertEqual(($0 as? ExtensionRejection)?.detail, "Command 0: 'mesh.edit' needs the mesh.edit permission.")
        }
    }

    func testReferencesMustBeDisclosedOrAllocated() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = scene.objectOrder[0].uuidString, material = try XCTUnwrap(scene.materials.keys.first).uuidString
        let all = try manifest(), known = try offer(scene, all)
        XCTAssertNoThrow(try review([["op": "material.assign", "id": object, "materialID": material]], all, known))

        // The same material without material.read is not addressable.
        let blind = try manifest([.read, .materialEdit])
        assertRejected(.denied, try review([["op": "material.assign", "id": object, "materialID": material]], blind, offer(scene, blind)))
        // Nor is any object without document.read.
        let hidden = try manifest([.meshEdit, .export]), none = try offer(scene, hidden)
        assertRejected(.denied, try review([["op": "mesh.edit", "id": object]], hidden, none))
        assertRejected(.denied, try review([["op": "document.export", "stem": "a", "format": "glb", "ids": [object]]], hidden, none))

        let fresh = known.fresh
        assertRejected(.denied, try review([["op": "material.add", "materialID": UUID().uuidString]], all, known))
        assertRejected(.denied, try review([["op": "material.add", "materialID": fresh[0]], ["op": "material.add", "materialID": fresh[0]]], all, known))
        // An ID allocated as a mesh is not an object.
        assertRejected(.denied, try review([["op": "mesh.add", "id": fresh[0], "meshID": fresh[1]], ["op": "mesh.edit", "id": fresh[1]]], all, known))
        // A target hidden in settings is a reference too.
        assertRejected(.denied, try review([["op": "modifier.add", "id": object, "modifierID": fresh[0], "kind": "boolean",
                                             "settings": ["targetObject": UUID().uuidString]]], all, known))
        assertRejected(.denied, try review([["op": "material.texture", "materialID": material, "imageID": UUID().uuidString]], all, known))
    }

    func testExportRequestsCannotNameAPath() throws {
        let all = try manifest(), scene = DocumentSnapshot.makeDefault(), known = try offer(scene, all)
        func export(_ fields: Command) -> Command { ["op": "document.export", "stem": "prop", "format": "glb"].merging(fields) { $1 } }
        for stem in ["", "../prop", "a/b", "/tmp/a", "..", ".hidden", "a.glb", "a\\b", "~", "naïve", "a\u{0}b", String(repeating: "a", count: 97)] {
            assertRejected(.invalidReply, try review([export(["stem": stem])], all, known))
        }
        for bad: Command in [["format": "exe"], ["format": "../glb"], ["path": "/tmp/x"], ["outputDirectory": "/tmp"], ["allowLoss": ["materials"]],
                             ["overwrite": true], ["ids": [String]()], ["sidecars": true], ["frame": 1e9], ["frame": NSNull()]] {
            assertRejected(.invalidReply, try review([export(bad)], all, known))
        }
        assertRejected(.invalidReply, try review([export([:]), export(["stem": "PROP"])], all, known))
        assertRejected(.invalidReply, try review((0..<17).map { export(["stem": "a\($0)"]) }, all, known))
        let good = try review([export(["ids": [scene.objectOrder[0].uuidString]]), export(["stem": "scene", "format": "obj", "sidecars": true])], all, known)
        XCTAssertNil(good.request)
        XCTAssertEqual(good.exports.map(\.filename), ["prop.glb", "scene.obj"])
        XCTAssertEqual(good.exports[0].objects, [scene.objectOrder[0]])
    }

    func testMalformedRepliesAreRefused() throws {
        let all = try manifest(), first = try manifest([.edit], version: 1)
        let known = ExtensionOffer(fresh: [], objects: [UUID()])
        let id = try XCTUnwrap(known.objects.first).uuidString
        for text in ["", "null", "[]", "\"text\"", "{}", "{\"version\":2,\"commands\":[]}", "{\"version\":2,\"commands\":[1]}",
                     "{\"version\":1,\"commands\":[{\"op\":\"selection.set\",\"ids\":[]}]}",
                     "{\"version\":2,\"documentID\":\"\(id)\",\"commands\":[{\"op\":\"selection.set\",\"ids\":[]}]}"] {
            assertRejected(.invalidReply, try ExtensionPolicy.review(Data(text.utf8), manifest: all, offer: known))
        }
        for version in ["", "\"version\":2,"] {
            let text = "{\(version)\"commands\":[{\"op\":\"object.rename\",\"id\":\"\(id)\",\"name\":\"A\"}]}"
            assertRejected(.invalidReply, try ExtensionPolicy.review(Data(text.utf8), manifest: first, offer: known))
        }
        // The system parser reads this as infinity and its writer would raise.
        for (package, version) in [(all, 2), (first, 1)] {
            let text = "{\"version\":\(version),\"commands\":[{\"op\":\"object.transform\",\"id\":\"\(id)\",\"translation\":[-1e999,0,0]}]}"
            assertRejected(.invalidReply, try ExtensionPolicy.review(Data(text.utf8), manifest: package, offer: known))
        }
        assertRejected(.invalidReply, try review(Array(repeating: ["op": "selection.set", "ids": [String]()], count: 513), all, known))
        let long = ExtensionRejection(failure: .invalid, detail: "a\n\u{202E}b" + String(repeating: "c", count: 1000))
        XCTAssertTrue(long.safeDetail.hasPrefix("abc"))
        XCTAssertLessThanOrEqual(long.safeDetail.count, 400)
    }

    func testInputHoldsOnlyWhatWasGranted() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = scene.objectOrder[0]
        let spec = ModifierSpec(kind: .smooth(factor: 0.5, iterations: 2))
        scene = try DocumentReducer.apply(command: .addModifier(objectID: id, modifier: spec), to: scene, selection: .init()).get().snapshot
        func input(_ permissions: [ExtensionPermission], selected: Bool = true) throws -> Command {
            let text = try ExtensionDisclosure.input(manifest(permissions), snapshot: scene,
                selection: selected ? .init(selectedObjectIDs: [id], activeObjectID: id) : .init(), controls: [:], file: nil, images: []).json
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? Command)
        }
        XCTAssertEqual(Set(try input([.export]).keys), ["version", "operations", "controls", "ids"])
        let basic = try input([.read, .edit])
        XCTAssertNil(basic["meshes"]); XCTAssertNil(basic["materials"]); XCTAssertNil(basic["images"])
        let item = try XCTUnwrap((basic["objects"] as? [Command])?.first)
        XCTAssertNil(item["materials"]); XCTAssertNil(item["modifiers"])
        let full = try input(Self.everything)
        let mesh = try XCTUnwrap((full["meshes"] as? [String: Command])?[id.uuidString])
        XCTAssertEqual(Data(base64Encoded: try XCTUnwrap(mesh["uvs"] as? String))?.count, 24 * 8)
        XCTAssertEqual(Data(base64Encoded: try XCTUnwrap(mesh["edges"] as? String))?.count, 12 * 8)
        XCTAssertEqual((full["materials"] as? [Command])?.count, scene.materials.count)
        XCTAssertEqual((((full["objects"] as? [Command])?.first?["modifiers"] as? [Command])?.first)?["kind"] as? String, "smooth")
        XCTAssertEqual((try input(Self.everything, selected: false)["meshes"] as? Command)?.count, 0, "Only selected meshes are read")
        // Over the per-run read limit.
        let dense = MeshHandle.plane(id: MeshID(), segX: 250, segZ: 250)
        let object = SceneObject(name: "Dense", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: dense.meshID)))
        let large = try DocumentReducer.apply(command: .addObject(object: object, mesh: dense), to: scene, selection: .init()).get().snapshot
        assertRejected(.invalid, try ExtensionDisclosure.input(manifest(), snapshot: large,
            selection: .init(selectedObjectIDs: [object.id], activeObjectID: object.id), controls: [:], file: nil, images: []))
    }

    func testImagesAreCheckedBeforeUse() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        func image(_ name: String, side: Int, type: String = "public.png") throws -> URL {
            let context = try XCTUnwrap(CGContext(data: nil, width: side, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let url = folder.appending(path: name)
            let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
            CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(output))
            return url
        }
        let good = try image("grain.png", side: 4)
        let read = try ExtensionImages.read([good, image("photo.jpg", side: 4, type: "public.jpeg")])
        XCTAssertEqual(read.map(\.format), [.png, .jpeg])
        XCTAssertEqual(read[0].name, "grain.png")
        XCTAssertEqual(read[0].width, 4)
        XCTAssertNil(read[0].originalRelativePath)

        let link = folder.appending(path: "link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: good)
        let cut = folder.appending(path: "cut.png")
        try Data(contentsOf: good).prefix(40).write(to: cut)
        let text = folder.appending(path: "text.png")
        try Data("secret".utf8).write(to: text)
        let bad = [link, cut, text, folder, folder.appending(path: "missing.png"), try image("wide.png", side: 8193),
                   try image("old.gif", side: 4, type: "com.compuserve.gif")]
        for url in bad { assertRejected(.image, try ExtensionImages.read([url])) }
        assertRejected(.image, try ExtensionImages.read(Array(repeating: good, count: 9)))
    }

    func testSchemaListsEveryOperation() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: "Schemas/automation-v1.schema.json"))) as? Command)
        let action = try XCTUnwrap((schema["$defs"] as? Command)?["action"] as? Command)
        let listed = try XCTUnwrap(action["oneOf"] as? [Command]).flatMap { form -> [String] in
            let op = (form["properties"] as? Command)?["op"] as? Command
            return op?["enum"] as? [String] ?? [op?["const"] as? String ?? ""]
        }
        XCTAssertEqual(listed.sorted(), AutomationRegistry.operations.sorted())
    }
}
