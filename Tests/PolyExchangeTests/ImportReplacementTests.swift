import Foundation
import PolyCore
import PolyStorage
import simd
import XCTest
@testable import PolyExchange

/// A file that changed takes the place of its earlier import, and nothing that was done in the scene is lost.
final class ImportReplacementTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: SelectionState()).get().snapshot
    }

    private func box(_ size: SIMD3<Double>) throws -> MeshHandle {
        let cube = MeshHandle.cube()
        return try cube.rebuildingWithPositions(cube.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) * size }).get()
    }

    /// Writes a cart: a body, two wheels that share a mesh and, when asked, a lamp on the body and a sign beside it.
    private func cart(_ name: String = "Cart.glb", length: Double = 1, wheels: Double = 0.8, extras: Bool = false, hasSecondWheel: Bool = true, wood: String = "Wood") throws -> URL {
        var doc = DocumentSnapshot.makeEmpty(name: "Cart")
        var materials = [String: MaterialID]()
        for name in [wood, "Iron"] + (extras ? ["Glass"] : []) {
            let material = MaterialResource(name: name)
            doc.materials[material.id] = material
            materials[name] = material.id
        }
        @discardableResult
        func add(_ name: String, _ mesh: MeshHandle, _ material: String, _ place: SIMD3<Double>, on parent: ObjectID? = nil) -> ObjectID {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent, transform: Transform(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [materials[material]])))
            doc.meshes[mesh.meshID] = mesh
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }
        let body = add("Body", try box([length, 1, 1]), wood, [0, 1, 0]), wheel = try box([0.3, 0.3, 0.1])
        add("Wheel A", wheel, "Iron", [wheels, -1, 0], on: body)
        if hasSecondWheel { add("Wheel B", wheel, "Iron", [-wheels, -1, 0], on: body) }
        if extras {
            add("Lamp", try box([0.1, 0.1, 0.1]), "Glass", [0, 1, 0], on: body)
            add("Sign", try box([0.2, 0.1, 0.1]), wood, [3, 1, 0])
        }
        let losses = GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes, file = folder.appendingPathComponent(name)
        try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses)).data.write(to: file)
        return file
    }

    private func read(_ file: URL) throws -> ExchangeImportResult { try SceneImportSettings().read(file) }
    private func object(_ name: String, _ scene: DocumentSnapshot) throws -> SceneObject { try XCTUnwrap(scene.objects.values.first { $0.name == name }, name) }
    private func points(_ name: String, _ scene: DocumentSnapshot) throws -> [SIMD3<Double>] {
        try XCTUnwrap(object(name, scene).kind.meshData.flatMap { scene.meshes[$0.meshID] }).vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
    }
    private func width(_ name: String, _ scene: DocumentSnapshot) throws -> Double {
        let x = try points(name, scene).map(\.x)
        return try XCTUnwrap(x.max()) - XCTUnwrap(x.min())
    }

    private func parts(_ names: [String], order: [Int], change: Double = 0, parents: [Int: Int] = [:]) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Pieces")
        let ids = names.map { _ in ObjectID() }
        for i in order {
            let mesh = MeshHandle.cube(size: [Double(i + 1) + change, 1, 1])
            let object = SceneObject(id: ids[i], name: names[i], collectionID: scene.rootCollectionID, parentID: parents[i].map { ids[$0] },
                                     kind: .mesh(.init(meshID: mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        return scene
    }

    private func reopen(_ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        let url = folder.appendingPathComponent("\(UUID()).macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let saved = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(saved.isReadOnly)
        XCTAssertEqual(saved.semanticHash(), scene.semanticHash())
        return saved
    }

    private func checkReplacement(_ preview: ImportReplacement, command: DocumentCommand, in scene: DocumentSnapshot) throws {
        let ids = scene.objectOrder.filter { scene.objects[$0]?.kind.meshData != nil }
        XCTAssertEqual(preview.replaced, ids)
        XCTAssertTrue(preview.added.isEmpty, "\(preview.added.count) spurious additions")
        XCTAssertTrue(preview.missing.isEmpty)
        func widths(_ snapshot: DocumentSnapshot) throws -> [Double] {
            try ids.map { id in
                let mesh = try XCTUnwrap(snapshot.objects[id]?.kind.meshData.flatMap { snapshot.meshes[$0.meshID] })
                let x = mesh.vertices.map { Double($0.position.x) }
                return try XCTUnwrap(x.max()) - XCTUnwrap(x.min())
            }
        }
        let expected = try widths(scene).map { $0 + 0.5 }
        XCTAssertEqual(try widths(preview.snapshot), expected)
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        XCTAssertEqual(try widths(history.currentSnapshot), expected)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), preview.snapshot.semanticHash())
        XCTAssertEqual(history.currentSnapshot.objects.count, scene.objects.count)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    // Pack authored node names directly. The exporter allocates unique names too.
    private func boltGLB(_ roots: [Int], names: [String], change: Float = 0, deleting: Set<Int> = [], sameParent: Bool = false) throws -> Data {
        var nodes = [[String: Any]](), meshes = [[String: Any]](), views = [[String: Any]](), accessors = [[String: Any]]()
        var bytes = Data()
        for i in names.indices { nodes.append(["name": ["A", "B", "C"][i]]) }
        for i in names.indices where !deleting.contains(i) {
            let width = Float(i + 1) + change
            let parent = sameParent ? 0 : i
            nodes[parent]["children"] = (nodes[parent]["children"] as? [Int] ?? []) + [nodes.count]
            nodes.append(["name": names[i], "mesh": meshes.count])
            meshes.append(["primitives": [["attributes": ["POSITION": accessors.count]]]])
            accessors.append(["bufferView": views.count, "componentType": 5126, "count": 3, "type": "VEC3",
                              "min": [0, 0, 0], "max": [width, 1, 0]])
            views.append(["buffer": 0, "byteOffset": bytes.count, "byteLength": 36])
            for value: Float in [0, 0, 0, width, 0, 0, 0, 1, 0] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
            }
        }
        return try GLTFExchange.pack(root: [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": roots]], "nodes": nodes,
            "meshes": meshes, "accessors": accessors, "bufferViews": views, "buffers": [["byteLength": bytes.count]]
        ], bytes: bytes)
    }

    private func materialGLB(_ names: [String], order: [Int], changed: Bool) throws -> Data {
        var primitives = [[String: Any]](), views = [[String: Any]](), accessors = [[String: Any]](), bytes = Data()
        let colors = [[1, 0, 0, 1], [0, 0, 1, 1]]
        let materials: [[String: Any]] = names.enumerated().map { i, name in
            ["name": name, "pbrMetallicRoughness": ["baseColorFactor": colors[i % 2]]]
        }
        for (i, index) in order.enumerated() {
            let x = Float(i * 10), end = x + (changed ? 2 : 1)
            primitives.append(["attributes": ["POSITION": i], "material": index])
            accessors.append(["bufferView": i, "componentType": 5126, "count": 3, "type": "VEC3",
                              "min": [x, 0, 0], "max": [end, 1, 0]])
            views.append(["buffer": 0, "byteOffset": bytes.count, "byteLength": 36])
            for value: Float in [x, 0, 0, end, 0, 0, x, 1, 0] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
            }
        }
        return try GLTFExchange.pack(root: [
            "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]], "nodes": [["name": "Body", "mesh": 0]],
            "materials": materials, "meshes": [["primitives": primitives]], "accessors": accessors,
            "bufferViews": views, "buffers": [["byteLength": bytes.count]]
        ], bytes: bytes)
    }

    func testGLBCappedMaterialSlotsAfterReopen() throws {
        let url = folder.appendingPathComponent("Body.glb")
        func load(_ names: [String], _ order: [Int], changed: Bool) throws -> ExchangeImportResult {
            try materialGLB(names, order: order, changed: changed).write(to: url)
            let result = try read(url)
            let body = try object("Body", result.snapshot)
            let ids = try XCTUnwrap(body.kind.meshData).materialSlots
            var seen = Set<Int>()
            let expected = order.filter { seen.insert($0).inserted }.map { names[$0] }
            let actual = try ids.map { id in try XCTUnwrap(id.flatMap { result.snapshot.materials[$0]?.name }) }
            XCTAssertEqual(actual.map { Data($0.utf8) }, expected.map { Data($0.utf8) })
            let note = try XCTUnwrap(body.importSource)
            XCTAssertEqual(note.materials.map { Data($0.utf8) }, expected.map { Data($0.prefix(ImportSource.maximumText).utf8) })
            return result
        }
        let head = String(repeating: "Q", count: ImportSource.maximumText - 1)
        let nfc = head + "é", nfd = head + "e\u{301}"
        for (p, q) in [(nfc, nfd), (nfd, nfc)] {
            let long = p + "x"
            let cases: [(String, [String], [Int], [String], [Int], [Int]?)] = [
                ("add short", [long], [0], ["Blue", "Red"], [0, 1], nil),
                ("delete short", ["Blue", long], [0, 1], ["Red"], [0], nil),
                ("insert alias", [long], [0], ["Red", p], [0, 1], nil),
                ("delete alias", ["Blue", long], [0, 1], [p], [0], nil),
                ("insert alternate", [long], [0], ["Red", q], [0, 1], nil),
                ("delete alternate", ["Blue", long], [0, 1], [q], [0], nil),
                ("literal", [p], [0], ["Red", p], [0, 1], nil),
                ("reorder", [p, q], [0, 1], [p, q], [1, 0], [1, 0]),
                ("shorten", [long, "Blue"], [0, 1], ["Red", "Blue"], [0, 1], [0, 1]),
                ("same", [long, "Blue"], [0, 1], [long, "Blue"], [0, 1], [0, 1]),
                ("ambiguous duplicate", ["Blue", long], [0, 1], ["Blue", "Blue"], [0, 1], nil),
                ("duplicate cap", [p, p], [0, 1], [p, p], [0, 1], nil),
                ("duplicate index", [long], [0, 0], [long], [0, 0], [0]),
                ("equal names", ["A", "A", "B"], [0, 1, 2], ["A", "A", "B"], [0, 2, 1], [0, 2, 1]),
                ("cross", [p + "a", p + "b"], [0, 1], [p + "a", p + "b"], [1, 0], nil)
            ]
            for (label, before, order, after, nextOrder, expected) in cases {
                var scene = try load(before, order, changed: false).snapshot
                let body = try object("Body", scene)
                let initial = try XCTUnwrap(body.kind.meshData).materialSlots
                for i in initial.indices {
                    let paint = MaterialResource(name: "Edited \(i)")
                    scene = try run(.createMaterial(material: paint), scene)
                    scene = try run(.assignMaterial(objectID: body.id, slotIndex: i, materialID: paint.id), scene)
                }
                let saved = try reopen(scene)
                let slots = try XCTUnwrap(saved.objects[body.id]?.kind.meshData).materialSlots
                let incoming = try load(after, nextOrder, changed: true)
                let prior = saved.semanticHash(), input = incoming.snapshot.semanticHash()
                if let expected {
                    let preview = try XCTUnwrap(incoming.replacement(in: saved))
                    let mapped = expected.map { slots[$0] }
                    XCTAssertEqual(preview.snapshot.objects[body.id]?.kind.meshData?.materialSlots, mapped, label)
                    let history = TransactionHistory(initialSnapshot: saved)
                    let command = try preview.command()
                    XCTAssertTrue(history.commit(command: command).isCommitted, label)
                    XCTAssertEqual(history.currentSnapshot.objects[body.id]?.kind.meshData?.materialSlots, mapped, label)
                    _ = try history.undo().get()
                    XCTAssertEqual(history.currentSnapshot.semanticHash(), prior, label)
                } else {
                    XCTAssertThrowsError(try incoming.replacement(in: saved), label) {
                        XCTAssertTrue($0.localizedDescription.contains("different filename"), "\(label) \($0)")
                    }
                    XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: saved, replacing: [.init(edited: .replace)]), label)
                }
                XCTAssertEqual(saved.semanticHash(), prior, label)
                XCTAssertEqual(incoming.snapshot.semanticHash(), input, label)
            }
        }
    }

    func testGLBReplacementUsesAuthoredNamesAcrossParents() throws {
        let file = folder.appendingPathComponent("Bolts.glb")
        for names in [["Bolt", "Bolt"], ["Bolt", "Bolt", "Bolt.001"], ["\u{e9}", "e\u{301}"]] {
            let order = Array(names.indices)
            for roots in [order, Array(order.reversed())] {
                try boltGLB(roots, names: names).write(to: file)
                let initial = try read(file)
                let scene = try reopen(SceneImportPlan.add([initial], to: .makeEmpty(name: "Stage")).snapshot)
                let meshes = scene.objects.values.filter { $0.kind.meshData != nil }
                XCTAssertEqual(Set(meshes.map(\.name)).count, names.count, "Display names stay unique.")
                let reverse = Array(roots.reversed())
                try boltGLB(reverse, names: names, change: 0.5).write(to: file)
                let changed = try read(file)
                let preview = try XCTUnwrap(changed.replacement(in: scene))
                let plan = try SceneImportPlan.add([changed], to: scene, replacing: [.init()])
                try checkReplacement(preview, command: plan.command, in: scene)

                for deleted in [0, 1] {
                    try boltGLB(reverse, names: names, change: 0.5, deleting: [deleted]).write(to: file)
                    let fewer = try XCTUnwrap(read(file).replacement(in: scene))
                    let parent = try object(["A", "B"][deleted], scene)
                    let missing = try XCTUnwrap(meshes.first { $0.parentID == parent.id })
                    XCTAssertEqual(fewer.missing, [missing.id])
                    XCTAssertTrue(fewer.added.isEmpty)
                    let committed = try run(fewer.command(), scene)
                    for mesh in meshes {
                        let original = try width(mesh.name, scene)
                        XCTAssertEqual(try width(mesh.name, committed), original + (mesh.id == missing.id ? 0 : 0.5))
                    }
                }
            }
        }
    }

    func testGLBReparentWithOneAuthoredLeafStillMatches() throws {
        let file = folder.appendingPathComponent("Bolts.glb")
        let names = ["Bolt", "Bolt"]
        try boltGLB([0, 1], names: names, deleting: [0]).write(to: file)
        let scene = try reopen(read(file).snapshot)
        let bolt = try object("Bolt", scene)
        try boltGLB([1, 0], names: names, change: 0.5, deleting: [0], sameParent: true).write(to: file)
        let preview = try XCTUnwrap(read(file).replacement(in: scene))
        XCTAssertEqual(preview.replaced, [bolt.id])
        XCTAssertTrue(preview.missing.isEmpty)
        XCTAssertTrue(preview.added.isEmpty)
        XCTAssertEqual(try width("Bolt", preview.snapshot), 2.5)
    }

    func testGLBRefusesOldDisplaySuffixAndIndistinguishableSiblings() throws {
        let file = folder.appendingPathComponent("Bolts.glb")
        let names = ["Bolt", "Bolt"]
        let raw = try GLBImporter.importGLB(data: boltGLB([0, 1], names: names))
        // Simulate a note from an earlier reader, which kept the allocated display names.
        let legacy = try reopen(raw.snapshot.rememberingImport(of: file))
        try boltGLB([1, 0], names: names, change: 0.5, deleting: [0]).write(to: file)
        let incoming = try read(file)
        XCTAssertThrowsError(try incoming.replacement(in: legacy)) { error in
            XCTAssertTrue(error.localizedDescription.contains("ambiguous"), "\(error)")
        }
        XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: legacy, replacing: [.init(edited: .replace)]))

        // Without distinct parents, occurrence order is the only difference.
        try boltGLB([0, 1], names: names, sameParent: true).write(to: file)
        let siblings = try read(file)
        let old = try reopen(siblings.snapshot)
        XCTAssertThrowsError(try siblings.replacement(in: old))
        XCTAssertThrowsError(try incoming.replacement(in: old))
    }

    func testReorderedSlashNamesThroughGLBAndPackage() throws {
        let file = folder.appendingPathComponent("Pieces.glb")
        func glb(_ order: [Int], _ change: Double) throws -> ExchangeImportResult {
            let doc = parts(["A/B", "A∕B", "C"], order: order, change: change)
            let losses = GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes
            try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses)).data.write(to: file)
            return try read(file)
        }
        for (before, after) in [([0, 1, 2], [1, 0, 2]), ([1, 0, 2], [0, 1, 2])] {
            let scene = try reopen(SceneImportPlan.add([glb(before, 0)], to: .makeEmpty(name: "Stage")).snapshot)
            XCTAssertEqual(try width("A/B", scene), 1)
            XCTAssertEqual(try width("A∕B", scene), 2)
            let changed = try glb(after, 0.5)
            let preview = try XCTUnwrap(changed.replacement(in: scene))
            let plan = try SceneImportPlan.add([changed], to: scene, replacing: [.init()])
            try checkReplacement(preview, command: plan.command, in: scene)
        }
    }

    func testLiteralSuffixAndDuplicateNamesInCore() throws {
        let file = folder.appendingPathComponent("Pieces.glb")
        let names = ["Bolt", "Bolt", "Bolt (2)"]
        let scene = try reopen(parts(names, order: [0, 1, 2]).rememberingImport(of: file))
        let changed = parts(names, order: [2, 0, 1], change: 0.5).rememberingImport(of: file)
        let preview = try XCTUnwrap(scene.replacingImport(with: changed))
        try checkReplacement(preview, command: preview.command(), in: scene)
    }

    func testPathsUseParentIdentityAndLocalOccurrence() throws {
        let file = folder.appendingPathComponent("Parts.glb")
        let cases: [([String], [Int: Int], [Int])] = [
            (["A/B", "A∕B", "Nut", "Nut"], [2: 0, 3: 1], [3, 2, 1, 0]),
            (["Set", "Set", "Bolt", "Bolt"], [2: 0, 3: 1], [3, 2, 0, 1]),
            (["Set", "Bolt", "Set/Bolt", "Set∕Bolt", "Set\\/Bolt"], [1: 0], [4, 3, 2, 1, 0]),
            (["Bolt", "Bolt", "Bolt"], [:], [0, 1, 2]),
            (["A" + String(repeating: "x", count: 1024), "B" + String(repeating: "x", count: 1024)], [:], [1, 0])
        ]
        for (names, parents, order) in cases {
            let stored = parts(names, order: Array(names.indices), parents: parents).rememberingImport(of: file)
            let scene = try reopen(stored)
            let changed = parts(names, order: order, change: 0.5, parents: parents).rememberingImport(of: file)
            let preview = try XCTUnwrap(scene.replacingImport(with: changed))
            try checkReplacement(preview, command: preview.command(), in: scene)
        }
    }

    func testDeletingOppositeBoltSiblingsCannotRetargetTheSurvivor() throws {
        let file = folder.appendingPathComponent("Pieces.glb")
        let names = ["Bolt", "Bolt", "C"]
        let original = parts(names, order: [0, 1, 2]).rememberingImport(of: file)
        let first = original.objectOrder[0], second = original.objectOrder[1], stable = original.objectOrder[2]
        let scene = try reopen(run(.deleteObjects(objectIDs: [first], keepChildren: false), original))
        let changed = parts(names, order: [0, 2], change: 0.5).rememberingImport(of: file)
        let preview = try XCTUnwrap(scene.replacingImport(with: changed))
        XCTAssertEqual(preview.matched, [stable])
        XCTAssertEqual(preview.missing, [second])
        XCTAssertEqual(preview.added.count, 1)
        let committed = try run(preview.command(), scene)
        func span(_ id: ObjectID) throws -> Double {
            let mesh = try XCTUnwrap(committed.objects[id]?.kind.meshData.flatMap { committed.meshes[$0.meshID] })
            let x = mesh.vertices.map { Double($0.position.x) }
            return try XCTUnwrap(x.max()) - XCTUnwrap(x.min())
        }
        XCTAssertEqual(try span(second), 2)
        XCTAssertEqual(try span(XCTUnwrap(preview.added.first)), 1.5)
        XCTAssertEqual(try span(stable), 3.5)
        XCTAssertEqual(committed.objects[second]?.importSource, scene.objects[second]?.importSource)

        // A deletion on only one side still allows every remaining exact match.
        let fewer = try XCTUnwrap(original.replacingImport(with: changed))
        XCTAssertEqual(fewer.replaced, [first, stable])
        XCTAssertEqual(fewer.missing, [second])
        XCTAssertTrue(fewer.added.isEmpty)
        let both = parts(names, order: [0, 1, 2], change: 0.5).rememberingImport(of: file)
        let more = try XCTUnwrap(scene.replacingImport(with: both))
        XCTAssertEqual(more.replaced, [second, stable])
        XCTAssertTrue(more.missing.isEmpty)
        XCTAssertEqual(more.added.count, 1)
    }

    func testLeafFallbackRejectsNumberedParentsOnEitherSide() throws {
        let file = folder.appendingPathComponent("Pieces.glb")
        let names = ["Set", "Set", "Bolt", "Bolt", "C"], parents = [2: 0, 3: 1]
        let original = parts(names, order: [0, 1, 2, 3, 4], parents: parents).rememberingImport(of: file)
        let ids = original.objectOrder
        let scene = try reopen(run(.deleteObjects(objectIDs: [ids[0]], keepChildren: false), original))
        let changed = parts(names, order: [0, 2, 4], change: 0.5, parents: parents).rememberingImport(of: file)
        let preview = try XCTUnwrap(scene.replacingImport(with: changed))
        XCTAssertEqual(preview.matched, [ids[4]])
        XCTAssertEqual(preview.missing, [ids[1], ids[3]])
        XCTAssertEqual(preview.added.count, 2)
        let fewer = try XCTUnwrap(original.replacingImport(with: changed))
        XCTAssertEqual(fewer.replaced, [ids[0], ids[2], ids[4]])
        XCTAssertEqual(fewer.missing, [ids[1], ids[3]])
        XCTAssertTrue(fewer.added.isEmpty)

        // Keep both parents, with a single Bolt under a different Set in the file.
        for (old, new) in [(2, 3), (3, 2)] {
            let mine = parts(names, order: [0, 1, old, 4], parents: parents).rememberingImport(of: file)
            let theirs = parts(names, order: [0, 1, new, 4], change: 0.5, parents: parents).rememberingImport(of: file)
            let plan = try XCTUnwrap(mine.replacingImport(with: theirs, addsNew: false))
            XCTAssertEqual(plan.missing, [mine.objectOrder[2]])
            XCTAssertEqual(plan.replaced, [mine.objectOrder[0], mine.objectOrder[1], mine.objectOrder[3]])
        }
    }

    func testCanonicallyEquivalentPartNamesKeepDistinctIdentity() throws {
        let names = ["\u{e9}", "e\u{301}"], file = folder.appendingPathComponent("Pieces.glb")
        let composed = ImportSource(file: file.lastPathComponent, place: "here", part: names[0])
        let decomposed = ImportSource(file: file.lastPathComponent, place: "here", part: names[1])
        XCTAssertEqual(composed.part, decomposed.part)
        XCTAssertNotEqual(composed, decomposed)
        XCTAssertEqual(Set([composed, decomposed]).count, 2)
        let scene = try reopen(parts(names, order: [0, 1]).rememberingImport(of: file))
        let changed = parts(names, order: [1, 0], change: 0.5).rememberingImport(of: file)
        let preview = try XCTUnwrap(scene.replacingImport(with: changed))
        try checkReplacement(preview, command: preview.command(), in: scene)
    }

    func testRenamedCopiesShareOnePartAfterReopening() throws {
        let file = folder.appendingPathComponent("Pieces.glb")
        let names = ["A/B", "A∕B", "C"]
        let original = parts(names, order: [0, 1, 2]).rememberingImport(of: file)
        let first = original.objectOrder[0]
        var copies = try run(.duplicateObjects(objectIDs: [first], linked: true, offset: [0, 0, 4]), original)
        copies = try run(.renameObject(objectID: first, newName: "My copy"), copies)
        let scene = try reopen(copies)
        let changed = parts(names, order: [1, 0, 2], change: 0.5).rememberingImport(of: file)
        let preview = try XCTUnwrap(scene.replacingImport(with: changed))
        XCTAssertEqual(preview.snapshot.objects[first]?.name, "My copy")
        try checkReplacement(preview, command: preview.command(), in: scene)
    }

    func testAmbiguousLegacyPathsRefusePreviewAndPlan() throws {
        let file = folder.appendingPathComponent("Pieces.glb")
        for (names, labels) in [(["A/B", "A∕B", "C"], ["A∕B", "A∕B (2)", "C"]),
                                (["Bolt", "Bolt", "Bolt (2)"], ["Bolt", "Bolt (2)", "Bolt (2)"])] {
            var old = parts(names, order: [0, 1, 2]).rememberingImport(of: file)
            for (id, part) in zip(old.objectOrder, labels) {
                let source = try XCTUnwrap(old.objects[id]?.importSource)
                old.objects[id]?.importSource = ImportSource(file: source.file, place: source.place, part: part, mesh: source.mesh)
            }
            let scene = try reopen(old), before = scene.semanticHash()
            let fresh = parts(names, order: [1, 0, 2], change: 0.5)
            let losses = GLBExporter.preflightGLBExport(snapshot: fresh).requiredLossCodes
            try GLBExporter.exportGLB(snapshot: fresh, options: .init(approvedLosses: losses)).data.write(to: file)
            let changed = try read(file)
            XCTAssertThrowsError(try changed.replacement(in: scene)) { error in
                XCTAssertTrue(error.localizedDescription.contains("ambiguous"), "\(error)")
            }
            XCTAssertThrowsError(try SceneImportPlan.add([changed], to: scene, replacing: [.init(edited: .replace)]))
            XCTAssertEqual(scene.semanticHash(), before)
        }
    }

    func testReparentedSlashNameAndDuplicateIncomingIdentity() throws {
        let file = folder.appendingPathComponent("Pieces.glb")
        let names = ["Old", "New", "A/B", "A∕B"]
        let scene = parts(names, order: [0, 1, 2, 3], parents: [2: 0, 3: 0]).rememberingImport(of: file)
        var changed = parts(names, order: [0, 1, 3, 2], change: 0.5, parents: [2: 1, 3: 1]).rememberingImport(of: file)
        let preview = try XCTUnwrap(scene.replacingImport(with: changed))
        try checkReplacement(preview, command: preview.command(), in: scene)
        let duplicate = changed.objects[changed.objectOrder[2]]?.importSource
        changed.objects[changed.objectOrder[3]]?.importSource = duplicate
        XCTAssertThrowsError(try scene.replacingImport(with: changed))
    }

    // Keep object declaration order fixed. Only the root connections dictate
    // which Bolt gets the first display name. Every revision can renumber models.
    private func boltFBX(_ roots: [Int], names: [String], change: Double = 0, deleting: Set<Int> = [],
                         nested: Bool = false, sameParent: Bool = false) throws -> Data {
        var fbx = FBXFixture()
        let base: Int64 = change == 0 ? 0 : 1000
        for i in 0..<2 {
            let parent = base + Int64(i + 1)
            fbx.add("Model", parent, ["A", "B"][i], "Null")
            if nested {
                fbx.add("Model", parent + 2, "Set", "Null")
                fbx.link(parent + 2, parent)
            }
        }
        for i in names.indices where !deleting.contains(i) {
            let model = base + Int64(i + 10), geometry = model + 20
            fbx.add("Model", model, names[i], "Mesh")
            var points = FBXFixture.corner
            points[1].x = 100 * (Double(i + 1) + change)
            fbx.addMesh(geometry, points: points)
            fbx.link(geometry, model)
            if i < 2 {
                let parent = (sameParent ? 0 : i) + (nested ? 3 : 1)
                fbx.link(model, base + Int64(parent))
            }
        }
        for i in roots { fbx.link(base + Int64(i + 1), 0) }
        for i in names.indices where i >= 2 && !deleting.contains(i) { fbx.link(base + Int64(i + 10), 0) }
        return try fbx.encoded()
    }

    func testFBXReplacementFollowsModelsAcrossReorderedConnections() throws {
        let url = folder.appendingPathComponent("Bolts.fbx")
        let cases = [(["Bolt", "Bolt", "Rod"], false), (["Bolt", "Bolt", "Rod", "Bolt.001"], true),
                     (["Nut", "Bolt", "Rod"], false), (["\u{e9}", "e\u{301}", "Rod"], false)]
        for (names, nested) in cases {
            for roots in [[0, 1], [1, 0]] {
                let reverse = Array(roots.reversed())
                try boltFBX(roots, names: names, nested: nested).write(to: url)
                let scene = try reopen(SceneImportPlan.add([read(url)], to: .makeEmpty(name: "Stage")).snapshot)
                let meshes = scene.objects.values.filter { $0.kind.meshData != nil }
                XCTAssertEqual(Set(meshes.map(\.name)).count, names.count)
                try boltFBX(reverse, names: names, nested: nested).write(to: url)
                let reordered = try XCTUnwrap(read(url).replacement(in: scene))
                XCTAssertFalse(reordered.changesAnything)
                XCTAssertTrue(reordered.missing.isEmpty)

                try boltFBX(reverse, names: names, change: 0.5, nested: nested).write(to: url)
                let incoming = try read(url)
                let preview = try XCTUnwrap(incoming.replacement(in: scene))
                let plan = try SceneImportPlan.add([incoming], to: scene, replacing: [.init()])
                try checkReplacement(preview, command: plan.command, in: scene)

                for deleted in [0, 1] {
                    try boltFBX(reverse, names: names, change: 0.5, deleting: [deleted], nested: nested).write(to: url)
                    let fewer = try XCTUnwrap(read(url).replacement(in: scene))
                    let missing = try XCTUnwrap(meshes.first { try width($0.name, scene) == Double(deleted + 1) })
                    XCTAssertEqual(fewer.missing, [missing.id])
                    XCTAssertTrue(fewer.added.isEmpty)
                    let applied = try run(fewer.command(), scene)
                    for mesh in meshes {
                        let original = try width(mesh.name, scene)
                        XCTAssertEqual(try width(mesh.name, applied), original + (mesh.id == missing.id ? 0 : 0.5))
                    }
                }
            }
        }
    }

    func testFBXRefusesAllocatedLegacyNamesAndIndistinguishableSiblings() throws {
        let url = folder.appendingPathComponent("Bolts.fbx"), names = ["Bolt", "Bolt", "Rod"]
        try boltFBX([0, 1], names: names).write(to: url)
        var legacy = try read(url).snapshot
        let renamed = try object("Bolt.001", legacy)
        let source = try XCTUnwrap(renamed.importSource)
        XCTAssertEqual(source.part, "B/Bolt")
        legacy.objects[renamed.id]?.importSource = ImportSource(file: source.file, place: source.place, part: "B/Bolt.001", mesh: source.mesh)
        let saved = try reopen(legacy)
        try boltFBX([1, 0], names: names, change: 0.5, deleting: [0]).write(to: url)
        let incoming = try read(url)
        XCTAssertThrowsError(try incoming.replacement(in: saved)) { error in
            XCTAssertTrue(error.localizedDescription.contains("ambiguous"), "\(error)")
        }
        XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: saved, replacing: [.init(edited: .replace)]))

        try boltFBX([0, 1], names: names, sameParent: true).write(to: url)
        let siblings = try read(url)
        let old = try reopen(siblings.snapshot)
        XCTAssertThrowsError(try siblings.replacement(in: old))
        XCTAssertThrowsError(try incoming.replacement(in: old))
    }

    private func riggedFBX(drive: Bool) throws -> Data {
        var file = FBXFixture()
        file.add("Model", 1, "Rig", "Null", [FBXFixture.property("Lcl Scaling", [2, 2, 2])])
        file.link(1, 0)
        file.add("Model", 10, "Skin", "Mesh", [FBXFixture.property("Lcl Translation", [5, 6, 7])])
        file.link(10, 1)
        file.addMesh(20)
        file.link(20, 10)
        file.add("Deformer", 30, "Skin", "Skin")
        file.link(30, 20)
        let bind = simd_double4x4(translation: [10, 0, 0])
        for bone in 0..<2 {
            let id = Int64(100 + bone)
            file.add("Model", id, "Bone\(bone)", "LimbNode", [
                FBXFixture.property("Lcl Translation", [0, 25, 0]), FBXFixture.property("Lcl Rotation", [0, 0, 15]),
                FBXFixture.property("PreRotation", [10, 0, 0])])
            file.link(id, bone == 0 ? 1 : 100)
            let link = simd_double4x4(translation: [0, 40 * Double(bone), 0]) * simd_double4x4(diagonal: [2, 2, 2, 1])
            file.add("Deformer", id + 100, "Bone\(bone)", "Cluster", [], [
                .init("Indexes", [.ints(bone == 0 ? [0, 1, 2, 3] : [2])]),
                .init("Weights", [.reals(bone == 0 ? [1, 1, 0.5, 1] : [0.5])]),
                .init("Transform", [FBXFixture.matrix(link.inverse * bind)]), .init("TransformLink", [FBXFixture.matrix(link)])])
            file.link(id + 100, 30)
            file.link(id, id + 100)
        }
        if drive {
            file.addTake(50, "Drive", stop: FBXFixture.second)
            file.animate(60, layer: 51, 1, "Lcl Translation", ["X": [0, 300]])
        }
        return try file.encoded()
    }

    func testFBXSkinCannotSwitchBetweenParentAndWorldSpaceOnReplacement() throws {
        let url = folder.appendingPathComponent("Drive.fbx")
        for drive in [false, true] {
            try riggedFBX(drive: drive).write(to: url)
            let scene = try reopen(SceneImportPlan.add([read(url)], to: .makeEmpty()).snapshot)
            let skin = try object("Skin", scene)
            XCTAssertEqual(skin.importSource?.part, "Rig/Skin")
            XCTAssertEqual(skin.parentID == nil, drive)
            XCTAssertEqual(simd_length(scene.worldMatrix(objectID: skin.id).columns.0), 2, accuracy: 1e-6)

            // Re-reading in the same space preserves placement and evaluated motion.
            let same = try read(url)
            let after = try SceneImportPlan.add([same], to: scene, replacing: [.init()]).snapshot
            XCTAssertEqual(after.worldMatrix(objectID: skin.id), scene.worldMatrix(objectID: skin.id))
            let clip = scene.clips.values.first { $0.name == "Drive" }?.id
            XCTAssertEqual(clip != nil, drive)
            for frame in [0, 15, 30] {
                let before = try XCTUnwrap(FBXFixture.points(scene, clip: clip, frame: frame)["Skin"])
                let now = try XCTUnwrap(FBXFixture.points(after, clip: clip, frame: frame)["Skin"])
                XCTAssertLessThan(FBXFixture.distance(before, now), 1e-5)
            }

            var place = skin.transform
            place.translation.x += 3
            let moved = try run(.setTransform(objectID: skin.id, transform: place), scene)
            let copies = try run(.duplicateObjects(objectIDs: [skin.id], linked: false, offset: [2, 0, 0]), moved)
            let copy = try XCTUnwrap(copies.objectOrder.first { scene.objects[$0] == nil && copies.objects[$0]?.kind.meshData != nil })
            let preview = try XCTUnwrap(same.replacement(in: copies))
            XCTAssertTrue(preview.matched.contains(copy))
            let kept = try run(preview.command(), copies)
            XCTAssertEqual(kept.objects[skin.id]?.transform, place)
            XCTAssertEqual(kept.objects[copy]?.transform, copies.objects[copy]?.transform)

            try riggedFBX(drive: !drive).write(to: url)
            let changed = try read(url)
            XCTAssertEqual(try object("Skin", changed.snapshot).importSource?.part, skin.importSource?.part)
            for original in [scene, copies] {
                let hash = original.semanticHash()
                XCTAssertThrowsError(try changed.replacement(in: original)) { error in
                    for detail in ["Drive.fbx", "Skin", "world space", "parent", "new copy"] {
                        XCTAssertTrue(error.localizedDescription.contains(detail), "\(error)")
                    }
                }
                XCTAssertThrowsError(try SceneImportPlan.add([changed], to: original, replacing: [.init(edited: .replace)]))
                XCTAssertEqual(original.semanticHash(), hash)
            }
        }
    }

    func testGLBSkinKeepsItsSpaceAcrossNormalAndStaticOnlyReads() throws {
        try checkSkinSpace(.glb)
    }

    func testGLTFSkinKeepsItsSpaceAcrossNormalAndStaticOnlyReads() throws {
        try checkSkinSpace(.gltf)
    }

    private func checkSkinSpace(_ format: ExchangeFormat) throws {
        // The joint holds the triangle at scale two. Both motion and a scale
        // that disagrees with the bind pose detach Body before stripping skins.
        enum Variant: CaseIterable { case parented, moving, rescaled }
        let url = folder.appendingPathComponent("Bind").appendingPathExtension(format.rawValue)
        func readSkin(_ variant: Variant, staticOnly: Bool) throws -> ExchangeImportResult {
            var bytes = Data()
            for value: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
            }
            bytes.append(Data(count: 12))
            for _ in 0..<3 { bytes.append(contentsOf: [255, 0, 0, 0]) }
            // Two time samples and a translation of one metre for the moving variant.
            for value: Float in [0, 1, 0, 0, 0, 1, 0, 0] {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
            }
            let scale = variant == .rescaled ? 1.5 : 1.0
            var root: [String: Any] = [
                "asset": ["version": "2.0"], "scene": 0, "scenes": [["nodes": [0]]],
                "nodes": [["name": "Rig", "scale": [2, 2, 2], "children": [1]],
                          ["name": "Body", "mesh": 0, "skin": 0, "scale": [scale, scale, scale]]],
                "skins": [["joints": [0]]],
                "meshes": [["primitives": [["attributes": ["POSITION": 0, "JOINTS_0": 1, "WEIGHTS_0": 2]]]]],
                "accessors": [
                    ["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3", "min": [0, 0, 0], "max": [1, 1, 0]],
                    ["bufferView": 1, "componentType": 5121, "count": 3, "type": "VEC4"],
                    ["bufferView": 2, "componentType": 5121, "count": 3, "type": "VEC4", "normalized": true],
                    ["bufferView": 3, "componentType": 5126, "count": 2, "type": "SCALAR", "min": [0], "max": [1]],
                    ["bufferView": 4, "componentType": 5126, "count": 2, "type": "VEC3"]
                ],
                "bufferViews": [["buffer": 0, "byteLength": 36], ["buffer": 0, "byteOffset": 36, "byteLength": 12],
                                ["buffer": 0, "byteOffset": 48, "byteLength": 12], ["buffer": 0, "byteOffset": 60, "byteLength": 8],
                                ["buffer": 0, "byteOffset": 68, "byteLength": 24]],
                "buffers": [["byteLength": bytes.count]]
            ]
            if variant == .moving {
                root["animations"] = [["name": "Drive", "samplers": [["input": 3, "output": 4]],
                                       "channels": [["sampler": 0, "target": ["node": 0, "path": "translation"]]]]]
            }
            if format == .glb {
                try GLTFExchange.pack(root: root, bytes: bytes).write(to: url)
            } else {
                root["buffers"] = [["byteLength": bytes.count, "uri": "data:application/octet-stream;base64," + bytes.base64EncodedString()]]
                try JSONSerialization.data(withJSONObject: root).write(to: url)
            }
            let raw = try ExchangeRegistry.read(format, from: url, options: .init(staticOnly: staticOnly))
            XCTAssertNil(try object("Body", raw.snapshot).importSource)
            var settings = SceneImportSettings()
            settings.staticOnly = staticOnly
            let result = try settings.read(url)
            for read in [raw.remembering(url), result] {
                let scene = read.snapshot
                let body = try object("Body", scene)
                XCTAssertEqual(body.importSource?.part, "Rig/Body")
                XCTAssertEqual(body.parentID == nil, variant != .parented)
                XCTAssertEqual(body.kind.meshData?.skinBinding == nil, staticOnly)
                XCTAssertEqual(scene.skeletons.isEmpty, staticOnly)
                XCTAssertEqual(scene.clips.isEmpty, staticOnly || variant != .moving)
                XCTAssertEqual(scene.renderSettings.activeClipID == nil, scene.clips.isEmpty)
                XCTAssertEqual(simd_length(scene.worldMatrix(objectID: body.id).columns.0), 2, accuracy: 1e-6)
            }
            return result
        }
        var reads = [ExchangeImportResult]()
        for still in [false, true] {
            for variant in Variant.allCases {
                reads.append(try readSkin(variant, staticOnly: still))
            }
        }
        for first in reads {
            let saved = try reopen(first.snapshot)
            let body = try object("Body", saved)
            for second in reads {
                let next = try object("Body", second.snapshot)
                if (body.parentID == nil) == (next.parentID == nil) {
                    let preview = try XCTUnwrap(second.replacement(in: saved))
                    XCTAssertTrue(preview.matched.contains(body.id))
                    let after = try SceneImportPlan.add([second], to: saved, replacing: [.init(edited: .replace)]).snapshot
                    XCTAssertEqual(after.worldMatrix(objectID: body.id), saved.worldMatrix(objectID: body.id))
                } else {
                    let hash = saved.semanticHash()
                    XCTAssertThrowsError(try second.replacement(in: saved)) { error in
                        XCTAssertTrue(error.localizedDescription.contains("world space"), "\(error)")
                    }
                    XCTAssertThrowsError(try SceneImportPlan.add([second], to: saved, replacing: [.init(edited: .replace)]))
                    XCTAssertEqual(saved.semanticHash(), hash)
                }
            }
        }
    }

    func testAnAuthoredReparentToOrFromTheRootStillMatches() throws {
        let url = folder.appendingPathComponent("Parts.glb")
        for startedAtRoot in [false, true] {
            let original = parts(["Rig", "Body"], order: [0, 1], parents: startedAtRoot ? [:] : [1: 0])
            let changed = parts(["Rig", "Body"], order: [0, 1], change: 0.5, parents: startedAtRoot ? [1: 0] : [:])
            let scene = try reopen(original.rememberingImport(of: url))
            let body = try object("Body", scene)
            let result = try XCTUnwrap(scene.replacingImport(with: changed.rememberingImport(of: url)))
            XCTAssertTrue(result.replaced.contains(body.id))
            XCTAssertEqual(result.snapshot.objects[body.id]?.parentID, body.parentID)
            XCTAssertEqual(try width("Body", result.snapshot), 2.5)
        }
    }

    func testTheSameFileChangesNothing() throws {
        let scene = try SceneImportPlan.add([read(cart())], to: .makeEmpty(name: "Stage")).snapshot
        let source = try XCTUnwrap(object("Wheel A", scene).importSource)
        XCTAssertEqual(source.file, "Cart.glb")
        XCTAssertTrue(source.part.hasSuffix("Body/Wheel A"), source.part)
        XCTAssertEqual(source.materials, ["Iron"])
        XCTAssertFalse(try String(decoding: JSONEncoder().encode(source), as: UTF8.self).contains(folder.lastPathComponent), "Folders are nobody's business.")
        let again = try XCTUnwrap(read(cart()).replacement(in: scene))
        XCTAssertTrue(again.isSameFile)
        XCTAssertFalse(again.changesAnything)
        XCTAssertEqual(again.lines.map(\.text), ["Nothing has changed in this file since you imported it."])
        XCTAssertNil(try read(cart()).replacement(in: .makeEmpty(name: "Other")))
    }

    private func assertMaterialRefused(_ incoming: ExchangeImportResult, in scene: DocumentSnapshot, _ label: String) {
        let before = scene.semanticHash(), input = incoming.snapshot.semanticHash()
        func checkError(_ error: Error) {
            guard case PolyCoreError.invalidOperation(let message) = error else {
                return XCTFail("\(label) unexpected error \(error)")
            }
            for text in ["material", "Body", "Pair.obj", "different filename", "new copy"] {
                XCTAssertTrue(message.contains(text), "\(label) missing \(text) in \(message)")
            }
        }
        for choice in [SceneImportReplace(), .init(edited: .replace, addsNew: false)] {
            XCTAssertThrowsError(try incoming.replacement(in: scene, choice), label, checkError)
            XCTAssertThrowsError(try SceneImportPlan.add([incoming], to: scene, replacing: [choice]), label, checkError)
            XCTAssertEqual(scene.semanticHash(), before, label)
            XCTAssertEqual(incoming.snapshot.semanticHash(), input, label)
        }
    }

    func testPairedOBJLongMaterialIdentityAtSourceNoteBoundary() throws {
        let file = folder.appendingPathComponent("Pair.obj"), mtl = folder.appendingPathComponent("Pair.mtl")
        let red = SIMD4<Double>(1, 0, 0, 1), blue = SIMD4<Double>(0, 0, 1, 1)
        func readPair(_ a: String, _ b: String, reversed: Bool, changed: Bool, duplicate: Bool = false) throws -> ExchangeImportResult {
            let left = "usemtl \(a)\nf 1 2 3", right = "usemtl \(b)\nf 4 5 6"
            let text = """
            mtllib Pair.mtl
            o Body
            v 0 0 0
            v 1 0 0
            v 0 1 0
            v 10 0 0
            v \(changed ? 12 : 11) 0 0
            v 10 1 0
            v 20 0 0
            v 21 0 0
            v 20 1 0
            \(reversed ? right : left)
            \(reversed ? left : right)
            usemtl \(a)
            f 7 8 9
            """
            let first = "newmtl \(a)\nKd 1 0 0\n", second = "newmtl \(b)\nKd 0 0 1\n"
            try Data(text.utf8).write(to: file)
            try Data(((reversed ? first + second : second + first) + (duplicate ? first : "")).utf8).write(to: mtl)
            return try SceneImportSettings().read(file, folder: folder)
        }
        func check(_ scene: DocumentSnapshot, _ id: ObjectID, _ ids: [MaterialID], _ label: String) throws {
            let data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
            let mesh = try XCTUnwrap(scene.meshes[data.meshID])
            XCTAssertEqual(mesh.faceCount, 3, label)
            XCTAssertEqual(data.materialSlots.count, 2, label)
            XCTAssertEqual(Set(data.materialSlots.compactMap { $0 }), Set(ids), label)
            var seen = Set<Int>()
            for face in mesh.faces {
                let corner = mesh.corners[Int(face.cornerStart)]
                let x = try XCTUnwrap(mesh.findVertex(id: corner.vertexID)).position.x
                let index = Int(x / 10)
                seen.insert(index)
                let material = try XCTUnwrap(data.materialSlots[Int(face.materialSlot)])
                XCTAssertEqual(material, ids[index == 1 ? 1 : 0], label)
                XCTAssertEqual(scene.materials[material]?.baseColorFactor, index == 1 ? blue : red, label)
            }
            XCTAssertEqual(seen, [0, 1, 2], label)
        }
        for length in [1023, 1024, 1025] {
            let prefix = String(repeating: "Q", count: length - 1)
            for (left, right) in [("A", "B"), ("\u{E9}", "e\u{301}")] {
                let a = prefix + left, b = prefix + right
                for reverse in [false, true] {
                    let label = "\(length) chars, \(b.utf8.count) bytes, reversed \(reverse)"
                    let original = try readPair(a, b, reversed: reverse, changed: false).snapshot
                    let body = try object("Body", original)
                    let slots = try XCTUnwrap(body.kind.meshData).materialSlots
                    let ids = [try XCTUnwrap(slots[reverse ? 1 : 0]), try XCTUnwrap(slots[reverse ? 0 : 1])]
                    XCTAssertNotEqual(ids[0], ids[1], label)
                    try check(original, body.id, ids, label)
                    // A current material name is editable. It cannot prove the original slot identity.
                    let edited = try run(.renameMaterial(materialID: ids[0], newName: "My paint"), original)
                    let scene = try reopen(edited)
                    try check(scene, body.id, ids, label)
                    let incoming = try readPair(a, b, reversed: !reverse, changed: true)
                    let before = scene.semanticHash(), input = incoming.snapshot.semanticHash()
                    if length > ImportSource.maximumText {
                        assertMaterialRefused(incoming, in: scene, label)
                        try check(scene, body.id, ids, label + " unchanged")
                        if reverse { continue }
                        // Recreate the legacy note without any future long-name metadata.
                        var legacy = try run(.renameMaterial(materialID: ids[1], newName: "Other paint"), scene)
                        let note = try XCTUnwrap(legacy.objects[body.id]?.importSource)
                        let legacyKeys = ["file", "place", "part", "mesh", "transform"]
                        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(note)) as? [String: Any])
                        var raw = json.filter { legacyKeys.contains($0.key) }
                        raw["materials"] = [prefix, prefix]
                        legacy.objects[body.id]?.importSource = try JSONDecoder().decode(
                            ImportSource.self, from: JSONSerialization.data(withJSONObject: raw))
                        let old = try reopen(legacy)
                        assertMaterialRefused(incoming, in: old, label + " legacy")
                        try check(old, body.id, ids, label + " legacy")
                        continue
                    }
                    let plan = try XCTUnwrap(incoming.replacement(in: scene))
                    XCTAssertEqual(plan.replaced, [body.id], label)
                    try check(plan.snapshot, body.id, ids, label + " preview")
                    let history = TransactionHistory(initialSnapshot: scene)
                    let command = try plan.command()
                    XCTAssertTrue(history.commit(command: command).isCommitted, label)
                    try check(history.currentSnapshot, body.id, ids, label + " commit")
                    let saved = try reopen(history.currentSnapshot)
                    try check(saved, body.id, ids, label + " reopened")
                    XCTAssertEqual(saved.materials[ids[0]]?.name, "My paint")
                    XCTAssertEqual(saved.semanticHash(), plan.snapshot.semanticHash())
                    _ = try history.undo().get()
                    XCTAssertEqual(history.currentSnapshot.semanticHash(), before)
                    XCTAssertEqual(incoming.snapshot.semanticHash(), input)
                }
                XCTAssertThrowsError(try readPair(a, b, reversed: false, changed: false, duplicate: true)) {
                    XCTAssertTrue($0.localizedDescription.contains("repeated MTL material name"))
                }
            }
        }

        // The prefix is unique, but the full name no longer matches the saved label.
        // It can stay in place. Moving it would lose the artist's material.
        let cap = String(repeating: "漢", count: ImportSource.maximumText)
        let original = try readPair(cap + "A", "Blue", reversed: false, changed: false).snapshot
        let body = try object("Body", original)
        let slots = try XCTUnwrap(body.kind.meshData).materialSlots
        let ids = try slots.map { try XCTUnwrap($0) }
        let scene = try reopen(run(.renameMaterial(materialID: ids[0], newName: "My paint"), original))
        let stable = try readPair(cap + "A", "Blue", reversed: false, changed: true)
        let plan = try XCTUnwrap(stable.replacement(in: scene))
        XCTAssertEqual(plan.replaced, [body.id])
        try check(run(plan.command(), scene), body.id, ids, "stationary extension")
        assertMaterialRefused(try readPair(cap + "A", "Blue", reversed: true, changed: true), in: scene, "moved extension")

        let ordinary = try readPair("Red", "Blue", reversed: false, changed: false).snapshot
        assertMaterialRefused(try readPair(cap, cap + "B", reversed: false, changed: true), in: ordinary, "incoming collision")
    }

    func testPairedOBJReplacementRefusesAmbiguousCappedSlotChanges() throws {
        // The first component identifies a triangle by its position even if the slots move.
        func readSlots(_ slots: [(Int, String)], changed: Bool = true, file: String = "Pair.obj") throws -> ExchangeImportResult {
            let url = folder.appendingPathComponent(file)
            var obj = "mtllib Pair.mtl\no Body\n", mtl = ""
            for (i, slot) in slots.enumerated() {
                let x = slot.0 * 10, first = 3 * i + 1
                obj += "v \(x) 0 0\nv \(x + (changed ? 2 : 1)) 0 0\nv \(x) 1 0\n"
                obj += "usemtl \(slot.1)\nf \(first) \(first + 1) \(first + 2)\n"
                mtl += "newmtl \(slot.1)\nKd " + (slot.0 == 0 ? "1 0 0\n" : "0 0 1\n")
            }
            try Data(obj.utf8).write(to: url)
            try Data(mtl.utf8).write(to: folder.appendingPathComponent("Pair.mtl"))
            return try SceneImportSettings().read(url, folder: folder)
        }
        let paint = MaterialResource(name: "Artist paint")
        func painted(_ slots: [(Int, String)], at slot: Int) throws -> DocumentSnapshot {
            let original = try readSlots(slots, changed: false).snapshot
            let body = try object("Body", original)
            let scene = try run(.createMaterial(material: paint), original)
            return try reopen(run(.assignMaterial(objectID: body.id, slotIndex: slot, materialID: paint.id), scene))
        }

        let prefix = String(repeating: "Q", count: ImportSource.maximumText - 1)
        let nfc = prefix + "\u{E9}", nfd = prefix + "e\u{301}"
        for (cap, alternate) in [(nfc, nfd), (nfd, nfc)] {
            let long = cap + "x"
            let single = try painted([(0, long)], at: 0)
            let pair = try painted([(1, "Blue"), (0, long)], at: 1)
            assertMaterialRefused(try readSlots([(1, "Blue"), (0, "Red")]), in: single, "insert and shorten")
            assertMaterialRefused(try readSlots([(0, "Red")]), in: pair, "delete and shorten")
            for alias in [cap, alternate] {
                assertMaterialRefused(try readSlots([(0, "Red"), (1, alias)]), in: single, "insert alias")
                assertMaterialRefused(try readSlots([(1, alias)]), in: pair, "delete and reuse prefix")
                assertMaterialRefused(try readSlots([(1, alias), (0, "Red")]), in: pair, "reuse prefix without changing count")
            }
            let both = try painted([(0, long), (1, alternate + "y")], at: 0)
            assertMaterialRefused(try readSlots([(1, "Blue"), (0, "Red")]), in: both, "shorten and reorder both")

            // A literal can have the same saved bytes as a clipped name.
            let literal = try painted([(1, cap)], at: 0)
            let literalPair = try painted([(0, "Red"), (1, cap)], at: 1)
            assertMaterialRefused(try readSlots([(0, "Red"), (1, cap)]), in: literal, "literal insertion")
            assertMaterialRefused(try readSlots([(1, cap)]), in: literalPair, "literal deletion")
            let same = try readSlots([(0, "Red"), (1, cap)], changed: false)
            XCTAssertFalse(try XCTUnwrap(same.replacement(in: literalPair)).changesAnything)

            // Removing the long material leaves an exact short match.
            let blue = try readSlots([(1, "Blue")])
            let bluePlan = try XCTUnwrap(blue.replacement(in: pair))
            let oldBlue = try XCTUnwrap(object("Body", pair).kind.meshData).materialSlots[0]
            let retained = try object("Body", run(bluePlan.command(), pair))
            XCTAssertEqual(retained.kind.meshData?.materialSlots, [oldBlue])

            // Blue still accounts for the other slot, so one shortening in place is safe.
            let renamed = try readSlots([(1, "Blue"), (0, "Red")])
            let plan = try XCTUnwrap(renamed.replacement(in: pair))
            let after = try run(plan.command(), pair)
            let body = try object("Body", after)
            XCTAssertEqual(try XCTUnwrap(body.kind.meshData).materialSlots[1], paint.id)
        }

        // A fresh filename keeps later updates separate from the painted original.
        let original = try painted([(0, nfc + "x")], at: 0)
        let oldID = try object("Body", original).id
        let fresh = try readSlots([(0, "Red"), (1, "Blue")], file: "Recovered.obj")
        let combined = try reopen(SceneImportPlan.add([fresh], to: original).snapshot)
        let newID = try XCTUnwrap(combined.objectOrder.first { combined.objects[$0]?.importSource?.file == "Recovered.obj" })
        let slots = try XCTUnwrap(combined.objects[newID]?.kind.meshData).materialSlots
        let update = try readSlots([(1, "Blue"), (0, "Red")], changed: false, file: "Recovered.obj")
        let preview = try XCTUnwrap(update.replacement(in: combined))
        XCTAssertEqual(preview.matched, [newID])
        let after = try run(preview.command(), combined)
        XCTAssertEqual(after.objects[newID]?.kind.meshData?.materialSlots, [slots[1], slots[0]])
        XCTAssertEqual(after.objects[oldID]?.kind.meshData?.materialSlots, [paint.id])
    }

    func testOBJSectionTailMarkersAtSourceNoteBoundary() throws {
        let url = folder.appendingPathComponent("Names.obj")
        for length in [1023, 1024, 1025] {
            let tail = String(repeating: "X", count: length - 1)
            let names = ["A" + tail, "B" + tail]
            func readSections(_ reversed: Bool) throws -> ExchangeImportResult {
                let first = "o \(names[0])\nf 1 2 3", second = "g \(names[1])\nf 4 5 6"
                let text = """
                v 0 0 0
                v \(reversed ? 3 : 1) 0 0
                v 0 1 0
                v 10 0 0
                v \(reversed ? 14 : 12) 0 0
                v 10 1 0
                \(reversed ? second : first)
                \(reversed ? first : second)
                """
                try Data(text.utf8).write(to: url)
                return try SceneImportSettings().read(url)
            }
            let saved = try reopen(readSections(false).snapshot)
            let incoming = try readSections(true)
            let plan = try XCTUnwrap(incoming.replacement(in: saved))
            let applied = try run(plan.command(), saved)
            if length >= 1024 {
                // A legacy tail without its full component cannot prove source identity.
                var legacy = saved
                let id = try XCTUnwrap(saved.objectOrder.first)
                let note = try XCTUnwrap(saved.objects[id]?.importSource)
                var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(note)) as? [String: Any])
                json.removeValue(forKey: "components")
                legacy.objects[id]?.importSource = try JSONDecoder().decode(
                    ImportSource.self, from: JSONSerialization.data(withJSONObject: json))
                XCTAssertThrowsError(try incoming.replacement(in: legacy))
            }
            XCTAssertTrue(plan.added.isEmpty && plan.missing.isEmpty)
            for (i, name) in names.enumerated() {
                let item = try object(name, saved)
                let note = try XCTUnwrap(item.importSource)
                XCTAssertEqual(note.part, String(name.suffix(1024)))
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(note)) as? [String: Any])
                let components = json["components"] as? [[String: Any]]
                if length < 1024 { XCTAssertNil(components) }
                else {
                    XCTAssertEqual(components?.first?["name"] as? String, Data(name.utf8).base64EncodedString())
                    XCTAssertEqual(components?.first?["occurrence"] as? Int, 1)
                }
                for result in [plan.snapshot, applied] {
                    let data = try XCTUnwrap(result.objects[item.id]?.kind.meshData)
                    XCTAssertEqual(result.meshes[data.meshID]?.bounds.extents.x, Double(i + 3))
                }
            }
        }
    }

    func testPairedOBJReordersExactMaterialSpellingsAfterReopen() throws {
        let file = folder.appendingPathComponent("Pair.obj"), library = folder.appendingPathComponent("Pair.mtl")
        let a = "Caf\u{E9}", b = "Cafe\u{301}"
        func readPair(reversed: Bool, third: String) throws -> ExchangeImportResult {
            let vertices = [0, 10, 20, 30].map { x in "v \(x) 0 0\nv \(x + 1) 0 0\nv \(x) 1 0" }
            let left = "usemtl \(a)\nf 1 2 3", right = "usemtl \(b)\nf 4 5 6"
            let faces = (reversed ? [right, left] : [left, right]) + ["usemtl \(a)\nf 7 8 9", "usemtl \(third)\nf 10 11 12"]
            let obj = (["mtllib Pair.mtl", "o Pair"] + vertices + faces).joined(separator: "\n")
            try Data(obj.utf8).write(to: file)
            try Data("newmtl \(b)\nKd 0 0 1\nnewmtl \(a)\nKd 1 0 0\nnewmtl \(third)\nKd 0 1 0\n".utf8).write(to: library)
            return try SceneImportSettings().read(file, folder: folder)
        }
        for reversed in [false, true] {
            for edited in [false, true] {
                var scene = try readPair(reversed: reversed, third: "Green").snapshot
                let id = try object("Pair", scene).id
                let first = try XCTUnwrap(scene.objects[id]?.kind.meshData).materialSlots
                let left = reversed ? 1 : 0, right = 1 - left
                let red = try XCTUnwrap(first[left]), blue = try XCTUnwrap(first[right])
                XCTAssertNotEqual(red, blue)
                XCTAssertEqual(scene.materials[red]?.baseColorFactor, [1, 0, 0, 1])
                XCTAssertEqual(scene.materials[blue]?.baseColorFactor, [0, 0, 1, 1])
                if edited {
                    scene = try run(.renameMaterial(materialID: red, newName: "My paint"), scene)
                    let custom = MaterialResource(name: "My glaze")
                    scene = try run(.createMaterial(material: custom), scene)
                    scene = try run(.assignMaterial(objectID: id, slotIndex: right, materialID: custom.id), scene)
                }
                scene = try reopen(scene)
                let old = try XCTUnwrap(scene.objects[id]?.kind.meshData).materialSlots
                let expected = [old[left], old[right], old[left], old[2]]
                let incoming = try readPair(reversed: !reversed, third: edited ? "Jade" : "Green")
                let preview = try XCTUnwrap(incoming.replacement(in: scene))
                XCTAssertEqual(preview.replaced, [id])
                let history = TransactionHistory(initialSnapshot: scene)
                let command = try preview.command()
                XCTAssertTrue(history.commit(command: command).isCommitted)
                for result in [preview.snapshot, history.currentSnapshot, try reopen(history.currentSnapshot)] {
                    let data = try XCTUnwrap(result.objects[id]?.kind.meshData)
                    XCTAssertEqual(data.materialSlots, [old[1], old[0], old[2]])
                    XCTAssertEqual(result.materials, scene.materials)
                    let mesh = try XCTUnwrap(result.meshes[data.meshID])
                    XCTAssertEqual(mesh.faceCount, 4)
                    for face in mesh.faces {
                        let corner = mesh.corners[Int(face.cornerStart)]
                        let x = try XCTUnwrap(mesh.findVertex(id: corner.vertexID)).position.x
                        XCTAssertEqual(data.materialSlots[Int(face.materialSlot)], expected[Int(x / 10)])
                    }
                }
                _ = try history.undo().get()
                XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
                XCTAssertEqual(history.currentSnapshot.objects[id]?.kind.meshData?.materialSlots, old)
            }
        }
    }

    func testRepeatedSourceMaterialNamesReserveUnchangedSlotsBeforeMatchingMoves() throws {
        let file = folder.appendingPathComponent("Parts.glb")
        func model(_ names: [String], change: Double) throws -> DocumentSnapshot {
            var scene = parts(["Body"], order: [0], change: change)
            let body = try object("Body", scene)
            var data = try XCTUnwrap(body.kind.meshData)
            data.materialSlots = names.map { name in
                let material = MaterialResource(name: name)
                scene.materials[material.id] = material
                return material.id
            }
            scene.objects[body.id]?.kind = .mesh(data)
            return scene.rememberingImport(of: file)
        }
        for repeated in ["A", String(repeating: "漢", count: ImportSource.maximumText - 1)] {
            let names = [repeated, repeated, "C"]
            let scene = try model(names, change: 0)
            let body = try object("Body", scene), old = try XCTUnwrap(body.kind.meshData).materialSlots
            for order in [[0, 2, 1], [2, 1, 0], [0, 1, 2]] {
                let incoming = try model(order.map { names[$0] }, change: 0.5)
                let plan = try XCTUnwrap(scene.replacingImport(with: incoming))
                let after = try run(plan.command(), scene)
                XCTAssertEqual(after.objects[body.id]?.kind.meshData?.materialSlots, order.map { old[$0] })
            }
        }

        // A new second A is not a unique rename of the clipped slot.
        let long = String(repeating: "A", count: ImportSource.maximumText + 1)
        for names in [["A", long], [long, "A"]] {
            let scene = try model(names, change: 0)
            let incoming = try model(["A", "A"], change: 0.5)
            XCTAssertThrowsError(try scene.replacingImport(with: incoming)) {
                XCTAssertTrue($0.localizedDescription.contains("material"))
            }
        }
    }

    func testGLBMaterialRenameKeepsAnArtistAssignmentOnTheBodyAndNewSign() throws {
        var scene = try read(cart()).snapshot
        let body = try object("Body", scene).id, paint = MaterialResource(name: "My paint")
        scene = try run(.createMaterial(material: paint), scene)
        scene = try run(.assignMaterial(objectID: body, slotIndex: 0, materialID: paint.id), scene)
        let incoming = try read(cart(length: 2, extras: true, wood: "Oak"))
        let plan = try XCTUnwrap(incoming.replacement(in: scene))
        let after = try run(plan.command(), scene)
        XCTAssertTrue(plan.replaced.contains(body))
        XCTAssertEqual(after.objects[body]?.kind.meshData?.materialSlots, [paint.id])
        XCTAssertEqual(try object("Sign", after).kind.meshData?.materialSlots, [paint.id])
    }

    func testAChangedFileKeepsEverythingThatWasDoneInTheScene() throws {
        var scene = try SceneImportPlan.add([read(cart())], to: .makeEmpty(name: "Stage")).snapshot
        let body = try object("Body", scene).id, wheel = try object("Wheel A", scene).id, red = MaterialResource(name: "Red")
        scene = try run(.setTransform(objectID: body, transform: Transform(translation: [5, 1, 0])), scene)
        scene = try run(.renameObject(objectID: body, newName: "My Cart"), scene)
        scene = try run(.createMaterial(material: red), scene)
        scene = try run(.assignMaterial(objectID: body, slotIndex: 0, materialID: red.id), scene)
        scene = try run(.setGameAsset(objectID: body, spec: GameAssetSpec(collisions: [.init(geometry: .box(size: [1, 1, 1]))])), scene)
        scene = try run(.addModifier(objectID: body, modifier: ModifierSpec(name: "Bevel", kind: .bevel(width: 0.05, segments: 1, filter: .all, angleDegrees: 30))), scene)

        let plan = try SceneImportPlan.add([read(cart(length: 2, wheels: 1.8, extras: true))], to: scene, replacing: [.init()])
        let after = try run(plan.command, scene), made = try XCTUnwrap(plan.replacements.first), cart = try XCTUnwrap(after.objects[body])
        XCTAssertEqual(after.semanticHash(), plan.snapshot.semanticHash(), "One command does all of it.")
        XCTAssertEqual(try width("My Cart", after), try 2 * width("My Cart", scene), accuracy: 1e-5)
        XCTAssertEqual(cart.transform.translation, [5, 1, 0])
        XCTAssertEqual(cart.kind.meshData?.materialSlots, [red.id])
        XCTAssertEqual(cart.kind.meshData?.modifiers.count, 1)
        XCTAssertEqual(cart.gameAsset?.collisions.count, 1)
        // Wheels that nobody touched go where the file has them, and still share one mesh.
        XCTAssertEqual(made.moved.count, 2)
        XCTAssertEqual(try XCTUnwrap(after.objects[wheel]).transform.translation.x, 1.8, accuracy: 1e-6)
        XCTAssertEqual(try object("Wheel A", after).kind.meshData?.meshID, try object("Wheel B", after).kind.meshData?.meshID)
        // New parts join the others, with the material that stands for theirs.
        XCTAssertEqual(made.added.count, 2)
        XCTAssertEqual(try object("Lamp", after).parentID, body)
        XCTAssertEqual(try object("Sign", after).kind.meshData?.materialSlots, [red.id])
        XCTAssertEqual(after.collections.count, scene.collections.count)
        XCTAssertEqual(after.materials.count, scene.materials.count + 1)
        XCTAssertNoThrow(try read(self.cart(length: 2, wheels: 1.8, extras: true)).replacement(in: after)?.command())

        let without = try XCTUnwrap(read(self.cart(length: 2, wheels: 1.8, extras: true)).replacement(in: scene, .init(addsNew: false)))
        XCTAssertEqual(without.added, [])
        // Parts that went away stay, and the plan names them.
        let fewer = try XCTUnwrap(read(self.cart(hasSecondWheel: false)).replacement(in: after))
        XCTAssertTrue(fewer.lines.contains { $0.text.hasPrefix("No longer in the file") && $0.text.contains("Wheel B") }, "\(fewer.lines)")
        XCTAssertNotNil(fewer.snapshot.objects.values.first { $0.name == "Wheel B" })
    }

    func testWorkOnTheShapeIsNeverLostWithoutAQuestion() throws {
        var scene = try SceneImportPlan.add([read(cart())], to: .makeEmpty(name: "Stage")).snapshot
        let mesh = try XCTUnwrap(object("Body", scene).kind.meshData?.meshID), old = try XCTUnwrap(scene.meshes[mesh])
        let taller = try old.rebuildingWithPositions(old.vertices.map { SIMD3($0.position.x, $0.position.y * 3, $0.position.z) }).get().clone(withNewID: mesh)
        scene = try run(.replaceMesh(meshID: mesh, newMesh: taller, label: "Taller"), scene)
        XCTAssertEqual(try read(cart()).replacement(in: scene)?.edited, [], "The file did not change, so there is nothing to ask.")
        let file = try read(cart(length: 2)), asked = try XCTUnwrap(file.replacement(in: scene))
        XCTAssertEqual(asked.edited, [try object("Body", scene).id])
        XCTAssertNotNil(asked.question)
        XCTAssertThrowsError(try SceneImportPlan.add([file], to: scene, replacing: [.init()]))
        let mine = try SceneImportPlan.add([file], to: scene, replacing: [.init(edited: .keep)]).snapshot
        XCTAssertEqual(try points("Body", mine), try points("Body", scene))
        XCTAssertEqual(try file.replacement(in: mine)?.edited.count, 1, "It asks again next time.")
        let theirs = try SceneImportPlan.add([file], to: scene, replacing: [.init(edited: .replace)]).snapshot
        XCTAssertEqual(try points("Body", theirs), try points("Body", file.snapshot))
        XCTAssertEqual(try file.replacement(in: theirs)?.changesAnything, false)
    }

    func testCopiesAndLockedObjects() throws {
        var scene = try SceneImportPlan.add([read(cart())], to: .makeEmpty(name: "Stage")).snapshot
        let body = try object("Body", scene).id
        scene = try run(.duplicateObjects(objectIDs: [body], linked: false, offset: [0, 0, 4]), scene)
        let file = try read(cart(length: 2)), both = try XCTUnwrap(file.replacement(in: scene))
        XCTAssertEqual(both.replaced.count, 2, "Copies remember the file too.")
        scene = try run(.setLocked(objectIDs: [body], locked: true), scene)
        let one = try XCTUnwrap(file.replacement(in: scene))
        XCTAssertEqual(one.left.map(\.id), [body])
        XCTAssertEqual(one.replaced.count, 1)
        XCTAssertNoThrow(try run(one.command(), scene))
    }

    private func bodyFile(_ directory: String, width: Double) throws -> ExchangeImportResult {
        let location = folder.appendingPathComponent(directory)
        try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
        let url = location.appendingPathComponent("Model.glb")
        let doc = parts(["Body"], order: [0], change: width - 1)
        let losses = GLBExporter.preflightGLBExport(snapshot: doc).requiredLossCodes
        try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses)).data.write(to: url)
        return try read(url)
    }

    func testAppendingAnotherLocationCannotExpandAReplacementPreview() throws {
        let a = try bodyFile("A", width: 1), b = try bodyFile("B", width: 2), c = try bodyFile("C", width: 3)
        let scene = try reopen(SceneImportPlan.add([a], to: .makeEmpty(name: "Stage")).snapshot)
        let body = try object("Body", scene).id
        let preview = try XCTUnwrap(c.replacement(in: scene))
        XCTAssertFalse(preview.isSameFile)
        XCTAssertEqual(preview.replaced, [body])
        XCTAssertEqual(try width("Body", preview.snapshot), 3)

        // The second step sees the first append, even though the preview did not.
        let before = scene.semanticHash()
        XCTAssertThrowsError(try SceneImportPlan.add([b, c], to: scene, replacing: [nil, .init()])) { error in
            XCTAssertTrue(error.localizedDescription.contains("Model.glb"), "\(error)")
            XCTAssertTrue(error.localizedDescription.contains("more than one location"), "\(error)")
        }
        XCTAssertEqual(scene.semanticHash(), before)
        XCTAssertEqual(try width("Body", scene), 1)
        let both = try reopen(SceneImportPlan.add([b], to: scene).snapshot)
        XCTAssertThrowsError(try c.replacement(in: both, .init(edited: .replace, addsNew: false)))
        XCTAssertEqual(try SceneImportPlan.add([c], to: both).objects.count, 1)
    }

    func testExactLocationWinsAndCopiesShareOneFallbackLocation() throws {
        let a = try bodyFile("A", width: 1), b = try bodyFile("B", width: 2), c = try bodyFile("C", width: 1.5)
        let scene = try SceneImportPlan.add([a], to: .makeEmpty(name: "Stage")).snapshot
        let body = try object("Body", scene).id
        let copies = try reopen(run(.duplicateObjects(objectIDs: [body], linked: true, offset: [0, 0, 4]), scene))
        let fallback = try XCTUnwrap(c.replacement(in: copies))
        XCTAssertFalse(fallback.isSameFile)
        XCTAssertEqual(fallback.replaced.count, 2)
        try checkReplacement(fallback, command: fallback.command(), in: copies)

        // In the same batch an exact source still wins over a newly added namesake.
        let updated = try bodyFile("A", width: 4)
        let batch = try SceneImportPlan.add([b, updated], to: copies, replacing: [nil, .init()])
        let exact = try XCTUnwrap(batch.replacements.first)
        XCTAssertTrue(exact.isSameFile)
        XCTAssertEqual(exact.replaced, fallback.replaced)
        let applied = try run(batch.command, copies)
        let other = try XCTUnwrap(batch.objects.first { applied.objects[$0]?.kind.meshData != nil })
        for id in fallback.replaced + [other] {
            let mesh = try XCTUnwrap(applied.objects[id]?.kind.meshData.flatMap { applied.meshes[$0.meshID] })
            let x = mesh.vertices.map { Double($0.position.x) }
            XCTAssertEqual(try XCTUnwrap(x.max()) - XCTUnwrap(x.min()), id == other ? 2 : 4)
        }
        let updatedB = try bodyFile("B", width: 5)
        XCTAssertEqual(try updatedB.replacement(in: applied)?.replaced, [other])
    }

    func testOlderImportsAndOtherFilesOfTheSameName() throws {
        var old = try SceneImportPlan.add([read(cart())], to: .makeEmpty(name: "Stage")).snapshot
        // A second file of this name somewhere else is offered, but never taken for the same one.
        let other = folder.appendingPathComponent("Elsewhere")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let far = other.appendingPathComponent("Cart.glb")
        try FileManager.default.copyItem(at: cart(length: 2), to: far)
        XCTAssertEqual(try read(far).replacement(in: old)?.isSameFile, false)
        for id in old.objects.keys { old.objects[id]?.importSource = nil }
        let found = try XCTUnwrap(read(cart(length: 2)).replacement(in: old))
        XCTAssertFalse(found.isSameFile)
        XCTAssertEqual(found.edited, [try object("Body", old).id], "Nobody knows whether it was changed, so it asks.")
        var apart = old
        for id in apart.materials.keys { apart.materials[id]?.name += " of mine" }
        XCTAssertNil(try read(cart(length: 2)).replacement(in: apart), "Names alone are not clear enough.")
        XCTAssertThrowsError(try SceneImportPlan.add([read(cart())], to: .makeEmpty(name: "Empty"), replacing: [.init()]))
    }

    /// A file with a character among other things. FigureReplacementTests looks at what happens to its bones, moves and faces.
    func testCharactersAreOfferedToo() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/usd/motion.usda")
        let text = try String(contentsOf: fixture, encoding: .utf8), file = folder.appendingPathComponent("Motion.usda")
        func read(_ changes: [(String, String)]) throws -> ExchangeImportResult {
            var new = text
            for (old, now) in changes {
                XCTAssertTrue(new.contains(old), old)
                new = new.replacingOccurrences(of: old, with: now)
            }
            try new.write(to: file, atomically: true, encoding: .utf8)
            return try self.read(file)
        }
        let scene = try SceneImportPlan.add([read([])], to: .makeEmpty(name: "Stage")).snapshot, skin = try object("Skin", scene)
        let same = try XCTUnwrap(read([]).replacement(in: scene))
        XCTAssertTrue(same.isSameFile)
        XCTAssertFalse(same.changesAnything)

        let wider = try XCTUnwrap(read([("points = [(4, 0, 0), (2.828427, 2.828427, 0)", "points = [(6, 0, 0), (2.828427, 2.828427, 0)")]).replacement(in: scene))
        XCTAssertTrue(wider.replaced.contains(skin.id))
        let hero = try XCTUnwrap(wider.figures.first { $0.hasNewBody })
        XCTAssertEqual(hero.bones, 4)
        XCTAssertEqual(hero.matched, 4)
        let next = try run(wider.command(), scene)
        XCTAssertEqual(try object("Skin", next).id, skin.id)
        XCTAssertEqual(Set(next.skeletons.keys), Set(scene.skeletons.keys))
        XCTAssertNotEqual(next.meshes[try XCTUnwrap(next.objects[skin.id]?.kind.meshData).meshID]?.contentHashHex, scene.meshes[try XCTUnwrap(skin.kind.meshData).meshID]?.contentHashHex)

        // Bones with other names in the same places are the same character. FigureReplacementTests has one whose bones do not match, which is refused.
        let renamed = try XCTUnwrap(read([("\"Hip", "\"Pelvis"), ("/Spine", "/Back"), ("/Head", "/Skull"), ("/Arm", "/Wing")]).replacement(in: scene))
        XCTAssertTrue(renamed.left.isEmpty)
        XCTAssertFalse(renamed.figures.isEmpty)
        XCTAssertTrue(renamed.figures.allSatisfy { $0.matched == $0.bones && !$0.hasNewBody })
    }
}
