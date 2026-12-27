import Foundation
import XCTest
import PolyCore
import PolyGeometry
import PolyStorage
@testable import PolyExchange

final class ExchangeProfileTests: XCTestCase {
    private let approved = Set(ExchangeLossCode.allCases)

    func testLinkedAssetsRequireExplicitLossApprovalAcrossWriters() throws {
        let input = DocumentSnapshot.makeDefault()
        let shot = DocumentSnapshot.makeEmpty()
        let link = try LibraryService.prepare(.link, source: input, path: "Set.macpoly", destination: shot)
        let linked = try DocumentReducer.apply(command: link.command(), to: shot, selection: .init()).get().snapshot
        let root = try sandbox()
        for format in [ExchangeFormat.glb, .gltf, .usdz, .obj, .stl, .ply, .fbx] {
            let preview = ExchangeRegistry.preflight(format, snapshot: linked)
            XCTAssertTrue(preview.losses.contains { $0.affectedEntities.contains("Library links and local overrides") }, format.rawValue)
            XCTAssertTrue(preview.requiredLossCodes.contains(.hierarchy))
            let target = root.appendingPathComponent("Shot." + format.rawValue)
            XCTAssertThrowsError(try ExchangeRegistry.write(format, snapshot: linked, to: target,
                                                           approved: approved.subtracting([.hierarchy])))
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        }
    }

    private func sandbox() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func triangle(_ folder: URL, compressed: Bool, invalid: Bool = false) throws -> URL {
        var accessor: [String: Any] = ["type":"VEC3","componentType":5126, "count":3,
                                      "min":[0,0,0],"max":[1,1,0]]
        var root: [String: Any] = ["asset":["version":"2.0"], "scene":0, "scenes":[["nodes":[0]]],
            "nodes":[["mesh":0]], "meshes":[["primitives":[["attributes":["POSITION":0]]]]]]
        var bytes: Data
        if compressed {
            // EXT v0 encoder, 3 float3s (0,0,0), (1,0,0), (0,1,0).
            bytes = Data(base64Encoded:"oAAAATwAAAD//wE8AAAAfn0AAAEMAAAA/wEMAAAAfgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==")!
            let ext = "EXT_meshopt_compression"
            let desc: [String: Any] = ["buffer":0,"byteLength":bytes.count,"byteStride":12,
                                       "count":invalid ? Int.max : 3, "mode":"ATTRIBUTES","filter":"NONE"]
            root["extensionsUsed"] = [ext]
            root["extensionsRequired"] = [ext]
            root["bufferViews"] = [["buffer":1,"byteLength":36,"extensions":[ext:desc]]]
            root["buffers"] = [["uri":"triangle.bin","byteLength":bytes.count],
                               ["byteLength":36,"extensions":[ext:["fallback":true]]]]
            accessor["bufferView"] = 0
        } else {
            bytes = Data([1,invalid ? 1 : 2,0,0])
            bytes.append([Float](arrayLiteral: 1,0,0,0,1,0).withUnsafeBytes { Data($0) })
            root["bufferViews"] = [["buffer":0,"byteLength":2],["buffer":0,"byteOffset":4,"byteLength":24]]
            root["buffers"] = [["uri":"triangle.bin","byteLength":bytes.count]]
            accessor["sparse"] = ["count":2,"indices":["bufferView":0,"componentType":5121],"values":["bufferView":1]]
        }
        root["accessors"] = [accessor]
        try bytes.write(to: folder.appendingPathComponent("triangle.bin"))
        let file = folder.appendingPathComponent("triangle.gltf")
        try JSONSerialization.data(withJSONObject: root).write(to: file)
        return file
    }

    func testMeshoptimizerAndImplicitZeroSparse() throws {
        for compressed in [true,false] {
            let folder = try sandbox()
            let file = try triangle(folder, compressed: compressed)
            XCTAssertThrowsError(try GLTFExchange.read(from: file))
            let result = try GLTFExchange.read(from: file, authorizedRoot: folder)
            XCTAssertEqual(result.snapshot.meshes.count, 1)
            XCTAssertEqual(result.bounds.max, SIMD3(1,1,0))
            _ = try triangle(folder, compressed: compressed, invalid: true)
            XCTAssertThrowsError(try GLTFExchange.read(from: file, authorizedRoot: folder))
        }
    }

    func testRootRejectsLinksTraversalRemoteAndMissing() throws {
        let folder = try sandbox()
        let file = try triangle(folder, compressed: false)
        let root = try ExchangeRoot(folder)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: file)
        for name in ["link","%2e%2e/other.bin","file:///etc/hosts","https://example.com","missing.bin","/etc/hosts"] {
            XCTAssertThrowsError(try root.read(name, relativeTo: file))
        }
        XCTAssertThrowsError(try root.read("triangle.bin", relativeTo: file, maximumBytes: 1))
    }

    func testOBJReportsOnlyTheMaterialLibraryPolicyActuallyUsed() throws {
        let folder = try sandbox(), file = folder.appendingPathComponent("Pair.obj")
        let bytes = Data("""
        mtllib colors.mtl
        v 0 0 0
        v 1 0 0
        v 0 1 0
        v 1 1 0
        usemtl Red
        f 1 2 3
        usemtl Blue
        f 2 4 3
        """.utf8)
        try bytes.write(to: file)
        XCTAssertThrowsError(try OBJMaterials.read(from: file, authorizedRoot: folder))
        let library = folder.appendingPathComponent("colors.mtl")
        try Data("newmtl Red\nmap_Kd red.png\nnewmtl Blue\nmap_Kd blue.png\n".utf8).write(to: library)
        XCTAssertThrowsError(try OBJMaterials.read(from: file, authorizedRoot: folder))
        for (name, color) in [("red", [255, 0, 0, 255] as [UInt8]), ("blue", [0, 0, 255, 255])] {
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(color), width: 1, height: 1).get()
            try png.write(to: folder.appendingPathComponent(name + ".png"))
        }
        let plain = try OBJExchange.importOBJ(from: file)
        XCTAssertTrue(plain.snapshot.images.isEmpty)
        XCTAssertEqual(plain.report.warnings.map(\.code), ["OBJ_MTLLIB_IGNORED"])
        let omitted = "Omitted external material libraries (colors.mtl)."
        XCTAssertTrue(plain.report.informationalNotes.contains(omitted))
        let loaded = try OBJMaterials.read(from: file, authorizedRoot: folder)
        XCTAssertEqual(Set(loaded.snapshot.materials.values.compactMap { $0.baseColorTexture?.imageID }).count, 2)
        XCTAssertTrue(loaded.report.warnings.isEmpty)
        let shared = plain.report.informationalNotes.filter { $0 != omitted }
        XCTAssertEqual(loaded.report.informationalNotes, shared + ["Loaded 1 authorized MTL library."])

        try Data("newmtl Red\nNs 25\n".utf8).write(to: library)
        let partial = try OBJMaterials.read(from: file, authorizedRoot: folder)
        XCTAssertEqual(Set(partial.report.warnings.map(\.code)), ["OBJ_MATERIAL_MISSING", "OBJ_MTL_PARTIAL"])
        XCTAssertEqual(partial.report.informationalNotes, loaded.report.informationalNotes)

        try Data("newmtl Blue\nKd 0 0 1\n".utf8).write(to: folder.appendingPathComponent("extra.mtl"))
        try (Data("mtllib extra.mtl\nmtllib colors.mtl\n".utf8) + bytes).write(to: file)
        let both = try ExchangeRegistry.read(.obj, from: file, authorizedRoot: folder)
        XCTAssertEqual(both.report.warnings.map(\.code), ["OBJ_MTL_PARTIAL"])
        XCTAssertEqual(both.report.informationalNotes, shared + ["Loaded 2 authorized MTL libraries."])
    }

    func testOBJMaterialIdentityUsesExactUTF8OnEachFace() throws {
        let folder = try sandbox(), file = folder.appendingPathComponent("Pair.obj")
        let library = folder.appendingPathComponent("colors.mtl")
        let gray = SIMD4<Double>(0.5, 0.5, 0.5, 1), red = SIMD4<Double>(1, 0, 0, 1), blue = SIMD4<Double>(0, 0, 1, 1)
        let header = """
        mtllib colors.mtl
        v 0 0 0
        v 1 0 0
        v 0 1 0
        v 10 0 0
        v 12 0 0
        v 10 1 0
        o Pair
        """
        for (a, b) in [("Caf\u{E9}", "Cafe\u{301}"), ("Red", "Blue")] {
            let first = "usemtl \(a)\nf 1 2 3", second = "usemtl \(b)\nf 4 5 6"
            let aDef = "newmtl \(a)\nKd 1 0 0\n", bDef = "newmtl \(b)\nKd 0 0 1\n"
            func check(_ result: ExchangeImportResult, _ left: SIMD4<Double>, _ right: SIMD4<Double>) throws {
                let doc = result.snapshot
                let data = try XCTUnwrap(doc.objects.values.first?.kind.meshData)
                let mesh = try XCTUnwrap(doc.meshes[data.meshID])
                XCTAssertEqual(mesh.faceCount, 2)
                XCTAssertEqual(doc.materials.count, 2)
                XCTAssertEqual(data.materialSlots.count, 2)
                XCTAssertEqual(Set(data.materialSlots.compactMap { $0 }).count, 2)
                for face in mesh.faces {
                    let corner = mesh.corners[Int(face.cornerStart)]
                    let x = try XCTUnwrap(mesh.findVertex(id: corner.vertexID)).position.x
                    let id = try XCTUnwrap(data.materialSlots[Int(face.materialSlot)])
                    let material = try XCTUnwrap(doc.materials[id])
                    XCTAssertEqual(Data(material.name.utf8), Data((x < 10 ? a : b).utf8))
                    XCTAssertEqual(material.baseColorFactor, x < 10 ? left : right)
                }
            }
            for faces in [[first, second], [second, first]] {
                let bytes = Data(([header] + faces).joined(separator: "\n").utf8)
                try bytes.write(to: file)
                let plain = try OBJExchange.importOBJ(data: bytes)
                try check(plain, gray, gray)
                XCTAssertEqual(plain.report.warnings.map(\.code), ["OBJ_MTLLIB_IGNORED"])
                let cases: [(String, SIMD4<Double>, SIMD4<Double>, [String])] = [
                    (aDef + bDef, red, blue, []), (bDef + aDef, red, blue, []),
                    (aDef, red, gray, [b]), (bDef, gray, blue, [a]), ("newmtl Other\n", gray, gray, [a, b])
                ]
                for (definitions, left, right, missing) in cases {
                    try Data(definitions.utf8).write(to: library)
                    let loaded = try OBJMaterials.read(from: file, authorizedRoot: folder)
                    try check(loaded, left, right)
                    XCTAssertEqual(loaded.report.warnings.map(\.code), Array(repeating: "OBJ_MATERIAL_MISSING", count: missing.count))
                    XCTAssertEqual(Set(loaded.report.warnings.map { Data($0.message.utf8) }),
                                   Set(missing.map { Data("No MTL definition for \($0). Used a default material.".utf8) }))
                }
            }
            try Data((aDef + aDef).utf8).write(to: library)
            XCTAssertThrowsError(try OBJMaterials.read(from: file, authorizedRoot: folder)) {
                XCTAssertTrue($0.localizedDescription.contains("repeated MTL material name"))
            }
        }
    }

    func testOBJSectionNamesSurviveDisplaySuffixesReopenAndReordering() throws {
        let folder = try sandbox(), file = folder.appendingPathComponent("Sections.obj")
        let a = "Caf\u{E9}", b = "Cafe\u{301}"
        try Data("newmtl \(a)\nKd 1 0 0\nnewmtl \(b)\nKd 0 0 1\n".utf8).write(to: folder.appendingPathComponent("colors.mtl"))
        for directive in ["o", "g"] {
            func read(reversed: Bool, paired: Bool) throws -> ExchangeImportResult {
                let left = "\(directive) \(a)\nusemtl \(a)\nf 1 2 3"
                let right = "\(directive) \(b)\nusemtl \(b)\nf 4 5 6"
                let text = """
                mtllib colors.mtl
                v 0 0 0
                v 1 0 0
                v 0 1 0
                v 10 0 0
                v \(reversed ? 13 : 12) 0 0
                v 10 1 0
                v 20 0 0
                v \(reversed ? 24 : 23) 0 0
                v 20 1 0
                \(reversed ? right : left)
                \(reversed ? left : right)
                \(directive == "o" ? "g" : "o") \(a)
                usemtl \(b)
                f 7 8 9
                """
                try Data(text.utf8).write(to: file)
                return try SceneImportSettings().read(file, folder: paired ? folder : nil)
            }
            for paired in [false, true] {
                let original = try read(reversed: false, paired: paired).snapshot
                XCTAssertEqual(original.objects.count, 2)
                XCTAssertEqual(Set(original.objects.values.map(\.name)).count, 2)
                let url = folder.appendingPathComponent(UUID().uuidString + ".macpoly")
                _ = try PackageWriter().write(snapshot: original, to: url)
                let saved = try PackageReader().read(at: url).snapshot
                XCTAssertEqual(saved.semanticHash(), original.semanticHash())
                func object(_ name: String) throws -> SceneObject {
                    try XCTUnwrap(saved.objects.values.first { $0.importSource?.part.utf8.elementsEqual(name.utf8) == true })
                }
                let left = try object(a), right = try object(b)
                let one = try XCTUnwrap(left.kind.meshData), two = try XCTUnwrap(right.kind.meshData)
                XCTAssertEqual(saved.meshes[one.meshID]?.faceCount, 2)
                XCTAssertEqual(saved.meshes[two.meshID]?.faceCount, 1)
                XCTAssertEqual(saved.materials.count, 2)
                let shared = try XCTUnwrap(two.materialSlots.compactMap { $0 }.first)
                XCTAssertEqual(one.materialSlots.compactMap { $0 }.last, shared)
                let incoming = try read(reversed: true, paired: paired)
                let plan = try XCTUnwrap(incoming.replacement(in: saved))
                XCTAssertTrue(plan.missing.isEmpty && plan.added.isEmpty)
                let applied = try DocumentReducer.apply(command: plan.command(), to: saved, selection: .init()).get().snapshot
                for scene in [plan.snapshot, applied] {
                    let leftID = try XCTUnwrap(scene.objects[left.id]?.kind.meshData?.meshID)
                    let rightID = try XCTUnwrap(scene.objects[right.id]?.kind.meshData?.meshID)
                    XCTAssertEqual(scene.meshes[leftID]?.bounds.extents.x, 24)
                    XCTAssertEqual(scene.meshes[rightID]?.bounds.extents.x, 3)
                }
            }
        }
    }

    func testOBJSectionCollisionsOnSingleAndPairedReexport() throws {
        let folder = try sandbox(), source = folder.appendingPathComponent("Input.obj")
        let a = "Caf\u{E9}", b = "Cafe\u{301}"
        let library = folder.appendingPathComponent("Colors.mtl")
        try Data("newmtl \(a)\nKd 1 0 0\nnewmtl \(b)\nKd 0 0 1\n".utf8).write(to: library)
        for (first, second, rename) in [(a, b, false), ("A B", "A_B", false), ("East", "West", true)] {
            let label = rename ? "Box#1 and Box#2" : "\(first) and \(second)"
            let contents = """
            mtllib Colors.mtl
            v 0 0 0
            v 1 0 0
            v 0 1 0
            v 10 0 0
            v 11 0 0
            v 10 1 0
            o \(first)
            usemtl \(a)
            f 1 2 3
            g \(second)
            usemtl \(b)
            f 4 5 6
            """
            try Data(contents.utf8).write(to: source)
            var scene = try SceneImportSettings().read(source, folder: folder).snapshot
            XCTAssertEqual(scene.objects.count, 2)
            if rename {
                for (index, id) in scene.objectOrder.enumerated() {
                    let command = DocumentCommand.renameObject(objectID: id, newName: "Box#\(index + 1)")
                    scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
                }
            }
            let plain = try OBJExchange.exportOBJ(snapshot: scene, options: .init(approvedLosses: approved))
            let single = try OBJExchange.importOBJ(data: plain.data).snapshot
            XCTAssertEqual(single.objects.count, 2, label)
            let target = folder.appendingPathComponent(UUID().uuidString + ".obj")
            _ = try OBJExchange.exportWithMaterials(snapshot: scene, to: target, options: .init(approvedLosses: approved))
            let pair = try OBJMaterials.read(from: target, authorizedRoot: folder).snapshot
            XCTAssertEqual(pair.objects.count, 2, label)
            for output in [single, pair] {
                XCTAssertEqual(output.meshes.count, 2, label)
                XCTAssertTrue(output.meshes.values.allSatisfy { $0.vertexCount == 3 && $0.faceCount == 1 }, label)
            }
            XCTAssertEqual(pair.materials.count, 2, label)
            for object in pair.objects.values {
                let data = try XCTUnwrap(object.kind.meshData)
                let mesh = try XCTUnwrap(pair.meshes[data.meshID])
                for face in mesh.faces {
                    let corner = mesh.corners[Int(face.cornerStart)]
                    let x = try XCTUnwrap(mesh.findVertex(id: corner.vertexID)).position.x
                    let id = try XCTUnwrap(data.materialSlots[Int(face.materialSlot)])
                    let expected: SIMD4<Double> = x < 10 ? [1, 0, 0, 1] : [0, 0, 1, 1]
                    XCTAssertEqual(pair.materials[id]?.baseColorFactor, expected, label)
                }
            }
        }
    }

    func testOBJGroupNamesReserveLiteralSuffixesAndEscapeControlsInEitherOrder() throws {
        let names = ["A B", "A_B", "A_B.001", "A_B.002", "A B", "A#B", "A\tB", "A\nB", "A\rB",
                     "A\0B", "A\u{1F}B", "A\u{7F}B", "A\u{85}B", "A\u{2028}B", "A\u{2029}B", "Plain", "Red Coat"]
        let parts = names.indices.map { "o Part\($0)\nf 1 2 3" }.joined(separator: "\n")
        let bytes = Data(("v 0 0 0\nv 1 0 0\nv 0 1 0\n" + parts).utf8)
        let original = try OBJExchange.importOBJ(data: bytes).snapshot
        for order in [names, Array(names.reversed())] {
            var scene = original
            for (id, name) in zip(scene.objectOrder, order) { scene.objects[id]?.name = name }
            let options = OBJExportOptions(approvedLosses: approved)
            let output = try OBJExchange.exportOBJ(snapshot: scene, options: options).data
            XCTAssertEqual(try OBJExchange.exportOBJ(snapshot: scene, options: options).data, output)
            let groups = String(decoding: output, as: UTF8.self).split(separator: "\n")
                .filter { $0.hasPrefix("g ") }.map { String($0.dropFirst(2)) }
            var suffix = 3
            let expected = order.map { name -> String in
                switch name {
                case "A_B", "A_B.001", "A_B.002", "Plain": return name
                case "Red Coat": return "Red_Coat"
                default:
                    defer { suffix += 1 }
                    return String(format: "A_B.%03d", suffix)
                }
            }
            XCTAssertEqual(groups, expected)
            XCTAssertEqual(scene.objectOrder.compactMap { scene.objects[$0]?.name }, order)
            let reloaded = try OBJExchange.importOBJ(data: output).snapshot
            XCTAssertEqual(reloaded.meshes.count, names.count)
            XCTAssertTrue(reloaded.meshes.values.allSatisfy { $0.vertexCount == 3 && $0.faceCount == 1 })
        }
    }

    func testSidecarsAndAtomicCommit() throws {
        let folder = try sandbox()
        let scene = DocumentSnapshot.makeDefault()
        let file = folder.appendingPathComponent("model.gltf")
        _ = try GLTFExchange.write(scene, to: file, options: .init(approvedLosses: approved))
        let first = try Data(contentsOf: file)
        let list = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertThrowsError(try GLTFExchange.write(scene, to: file, options: .init(approvedLosses: approved)))
        XCTAssertEqual(try Data(contentsOf: file), first)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), list)
        let roundtrip = try GLTFExchange.read(from: file, authorizedRoot: folder)
        XCTAssertEqual(roundtrip.snapshot.meshes.count, scene.meshes.count)
        let obj = folder.appendingPathComponent("scene.obj")
        _ = try OBJExchange.exportWithMaterials(snapshot: scene, to: obj, options: .init(approvedLosses: approved))
        let loaded = try OBJMaterials.read(from: obj, authorizedRoot: folder)
        XCTAssertFalse(loaded.snapshot.meshes.isEmpty)
        XCTAssertFalse(loaded.snapshot.materials.isEmpty)
    }
}

extension ExchangeProfileTests {
    func testComposedStageVariantsAndCrate() throws {
        let folder = try sandbox()
        let scene = DocumentSnapshot.makeDefault()
        for ext in ["usda","usdc","usdz","usd"] {
            let url = folder.appendingPathComponent("Stage." + ext)
            _ = try USDLayerExchange.write(scene, to: url, options: .init(approvedLosses: approved))
            if ext == "usd" { XCTAssertThrowsError(try USDLayerExchange.read(from: url)) }
            let result = try USDLayerExchange.read(from: url, authorizedRoot: folder)
            XCTAssertEqual(result.importedMeshCount, scene.meshes.count, ext)
            if ext == "usdz" {
                var bytes = try Data(contentsOf: url)
                bytes[72] ^= 1
                XCTAssertThrowsError(try USDImporter.importUSDZ(data: bytes))
            }
        }
        let variants = [USDVariant(name: "A", snapshot: scene), USDVariant(name: "B", snapshot: scene)]
        let stage = folder.appendingPathComponent("Review.usda")
        let reports = try USDLayerExchange.writeVariants(variants, selected: "B", to: stage,
                                                         options: .init(approvedLosses: approved))
        XCTAssertEqual(reports.count, 2)
        let selected = try USDLayerExchange.read(from: stage, authorizedRoot: folder)
        XCTAssertEqual(selected.importedMeshCount, scene.meshes.count)
        XCTAssertThrowsError(try USDLayerExchange.writeVariants(variants, selected: "Bad", to: stage))
    }

    func testUSDLayersMustBeAcyclicAndLocal() throws {
        let folder = try sandbox(), file = folder.appendingPathComponent("stage.usda")
        for ref in ["stage.usda","missing.usda","../sibling.usda","https://example.com/Layer.usda"] {
            let stage = "#usda 1.0\n(\n    subLayers = [@\(ref)@]\n)\n"
            try Data(stage.utf8).write(to: file)
            XCTAssertThrowsError(try USDLayerExchange.read(from: file, authorizedRoot: folder))
        }
    }
}

extension ExchangeProfileTests {
    func testRegistryCoversEveryChannelAndRequiresExplicitLosses() throws {
        let profiles = ExchangeRegistry.profiles
        XCTAssertEqual(Set(profiles.map(\.id)).count, ExchangeFormat.allCases.count * 2)
        for profile in profiles {
            XCTAssertEqual(profile.capabilities.count, ExchangeCapability.allCases.count)
            XCTAssertFalse(profile.notes.isEmpty)
            XCTAssertTrue(try JSONDecoder().decode(ExchangeProfile.self, from: JSONEncoder().encode(profile)) == profile)
        }
        let folder = try sandbox(), scene = DocumentSnapshot.makeDefault()
        let output = folder.appendingPathComponent("Test.obj")
        let report = ExchangeRegistry.preflight(.obj, snapshot: scene, sidecars: true)
        XCTAssertFalse(report.isBlocked)
        XCTAssertFalse(report.requiredLossCodes.isEmpty)
        try Data("old".utf8).write(to: output)
        XCTAssertThrowsError(try ExchangeRegistry.write(.obj, snapshot: scene, to: output,
                                                        sidecars: true, overwrite: true)) { error in
            guard case ExchangeError.unapprovedLosses(let missing, _) = error else { return XCTFail(error.localizedDescription) }
            XCTAssertEqual(missing, report.requiredLossCodes)
        }
        XCTAssertEqual(try Data(contentsOf: output), Data("old".utf8))
        let actual = try ExchangeRegistry.write(.obj, snapshot: scene, to: output,
            approved: report.requiredLossCodes, sidecars: true, overwrite: true)
        XCTAssertEqual(actual.requiredLossCodes, report.requiredLossCodes)
        XCTAssertTrue(ExchangeRegistry.preflight(.glb, snapshot: scene, sidecars: true).isBlocked)
        XCTAssertTrue(ExchangeRegistry.preflight(.gltf, snapshot: scene, frame: Int.max).isBlocked)
    }
}
