import Foundation
import PolyCore
import PolyExchange
import XCTest

final class CollectionExportTests: XCTestCase {
    typealias Recipe = CollectionExportRecipe
    typealias Job = CollectionExportRecipe.Job

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func plan() throws -> CollectionExportPlan {
        let doc = DocumentSnapshot.makeDefault()
        let id = doc.rootCollectionID.uuidString
        return try CollectionExportPlan(snapshot: doc, recipe: .init(jobs: [
            .init(collection: id, stem: "Scene", format: .gltf),
            .init(collection: id, stem: "Scene", format: .obj, sidecars: true)
        ]))
    }

    func testRecipesRejectUnsupportedAndUnsafeRequests() throws {
        let valid = Job(collection: "Products", stem: "Desk", format: .glb)
        let original = Recipe(jobs: [valid])
        XCTAssertEqual(try Recipe.decode(original.encoded()), original)
        for bad in ["", "a/b", "/tmp/asset", "..", "../Desk", "a\\b", "a\0b", String(repeating: "a", count: 97)] {
            var job = valid
            job.stem = bad
            XCTAssertThrowsError(try Recipe(jobs: [job]).encoded())
        }
        var copy = valid
        copy.stem = "DESK"
        XCTAssertThrowsError(try Recipe(jobs: [valid, copy]).encoded())
        copy.format = .stl
        XCTAssertThrowsError(try Recipe(jobs: [copy]).encoded())
        copy = valid
        copy.only = []
        XCTAssertThrowsError(try Recipe(jobs: [copy]).encoded())
        copy.only = nil
        copy.sidecars = true
        XCTAssertThrowsError(try Recipe(jobs: [copy]).encoded())
        XCTAssertThrowsError(try Recipe(jobs: []).encoded())
        XCTAssertThrowsError(try Recipe.decode(Data(repeating: 0, count: Recipe.maxBytes + 1)))
        for key in ["approved", "directory", "onyl"] {
            let record = #"{"version":1,"jobs":[{"collection":"Products","stem":"Desk","format":"glb","descendants":true,"\#(key)":[]}]}"#
            XCTAssertThrowsError(try Recipe.decode(Data(record.utf8)))
        }
    }

    func testMissingAmbiguousAndStaleReferences() throws {
        var doc = DocumentSnapshot.makeDefault()
        let root = doc.rootCollectionID
        let cube = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        var job = Job(collection: "Missing", stem: "Cube", format: .glb)
        func make() throws -> CollectionExportPlan { try .init(snapshot: doc, recipe: .init(jobs: [job])) }
        XCTAssertThrowsError(try make())
        job.collection = "Shared"
        let other = CollectionID()
        doc.collections[root]?.name = "Shared"
        doc.collections[other] = .init(id: other, name: "Shared", parentID: root)
        doc.collections[root]?.childCollectionIDs.append(other)
        XCTAssertThrowsError(try make())
        job.collection = root.uuidString
        job.only = [ObjectID()]
        XCTAssertThrowsError(try make())
        job.only = [cube]
        XCTAssertEqual(try make().report.entries.first?.members, [cube])
        doc.objects[cube]?.renderVisible = false
        XCTAssertThrowsError(try make())
        doc.objects[cube]?.renderVisible = true
        doc.objects[cube]?.parentID = ObjectID()
        XCTAssertThrowsError(try make())
    }

    func testConstraintTargetEvaluatesWithoutExportingItsGeometry() throws {
        var doc = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let target = SceneObject(name: "Target", collectionID: doc.rootCollectionID,
            transform: .init(translation: [5, 0, 0]), kind: try XCTUnwrap(doc.objects[cube]?.kind))
        doc = try DocumentReducer.apply(command: .addObject(object: target), to: doc, selection: .init()).get().snapshot
        doc.objects[cube]?.constraints = [.init(kind: .copyLocation(targetObjectID: target.id,
            useX: true, useY: false, useZ: false, offset: .zero))]
        let scene = doc.rootCollectionID.uuidString
        let job = Job(collection: scene, stem: "Moved", format: .glb, only: [cube], frame: 0)
        let plan = try CollectionExportPlan(snapshot: doc, recipe: .init(jobs: [job]))
        XCTAssertEqual(plan.report.entries[0].externalDependencies, [target.id])
        let path = try folder().appendingPathComponent("Constrained")
        try plan.publish(to: path, approved: plan.report.combined.requiredLossCodes)
        let output = try ExchangeRegistry.read(.glb, from: path.appendingPathComponent("Moved.glb")).snapshot
        let payload = output.objects.values.filter { $0.kind.meshData != nil }
        XCTAssertEqual(payload.count, 1)
        XCTAssertEqual(try XCTUnwrap(payload.first).transform.translation.x, 5, accuracy: 1e-6)
        let camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil })
        let invalid = Job(collection: scene, stem: "Camera", format: .obj, only: [camera.id])
        XCTAssertThrowsError(try CollectionExportPlan(snapshot: doc, recipe: .init(jobs: [invalid])))
    }

    func testCollectionScopeDoesNotExpandObjectHierarchy() throws {
        let doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [1,1,1])
        let sub = CollectionID(), nested = CollectionID()
        func object(_ name: String, _ collection: CollectionID, parent: ObjectID? = nil, visible: Bool = true) -> SceneObject {
            .init(name: name, collectionID: collection, parentID: parent, renderVisible: visible,
                  kind: .mesh(.init(meshID: mesh.meshID)))
        }
        let parent = object("External", doc.rootCollectionID)
        let hero = object("Hero", sub, parent: parent.id)
        let outside = object("Outside", doc.rootCollectionID, parent: hero.id)
        let hidden = object("Hidden", sub, visible: false)
        let child = object("Inside", nested)
        let snapshot = try DocumentReducer.apply(command: .batch(commands: [
            .createCollection(name: "Set", id: sub), .createCollection(name: "Parts", parentID: sub, id: nested),
            .addObject(object: parent, mesh: mesh), .addObject(object: hero), .addObject(object: outside),
            .addObject(object: hidden), .addObject(object: child)
        ], label: "Make set"), to: doc, selection: .init()).get().snapshot
        let recipe = Recipe(jobs: [
            .init(collection: "Set", stem: "One", format: .glb, descendants: false),
            .init(collection: "Set", stem: "All", format: .obj),
            .init(collection: "Set", stem: "Part", format: .glb, only: [child.id])
        ])
        let plan = try CollectionExportPlan(snapshot: snapshot, recipe: recipe)
        XCTAssertEqual(plan.report.entries.map(\.members), [[hero.id], [hero.id, child.id], [child.id]])
        XCTAssertEqual(plan.report.entries.map(\.externalDependencies), [[parent.id], [parent.id], []])
        XCTAssertEqual(plan.report.entries.map(\.skippedHidden), [1, 1, 0])
        let root = try folder()
        let output = root.appendingPathComponent("New")
        let approved = plan.report.combined.requiredLossCodes
        try plan.publish(to: output, approved: approved)
        let published = try Data(contentsOf: output.appendingPathComponent("manifest.json"))
        XCTAssertEqual(try JSONDecoder().decode(CollectionExportReport.self, from: published), plan.report)
        let exact = try ExchangeRegistry.read(.glb, from: output.appendingPathComponent("One.glb"))
        XCTAssertEqual(exact.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.name), ["Hero"])
        let obj = try String(contentsOf: output.appendingPathComponent("All.obj"), encoding: .utf8)
        XCTAssertTrue(obj.contains("g Inside"))
        XCTAssertFalse(obj.contains("Outside"))
        let old = root.appendingPathComponent("Normal.obj")
        try ExchangeRegistry.write(.obj, snapshot: snapshot, to: old, selection: .init(selectedObjectIDs: [hero.id]),
                                   approved: Set(ExchangeLossCode.allCases))
        XCTAssertTrue(try String(contentsOf: old, encoding: .utf8).contains("Outside"))
    }

    func testGameAssetsExportOnePerFile() throws {
        var (doc, prop) = GameAssetFixtures.prop(levels: [.init(source: .reduced(ratio: 0.5), screenCoverage: 0.3)], collisions: [])
        let low = GameAssetFixtures.add(.cube(size: [2, 2, 2]), name: "Low", to: &doc)
        doc.objects[prop]?.gameAsset?.levels[0].source = .authored(low)
        let job = Job(collection: doc.rootCollectionID.uuidString, stem: "Prop", format: .fbx, only: [prop])
        let plan = try CollectionExportPlan(snapshot: doc, recipe: .init(jobs: [job]))
        XCTAssertEqual(plan.report.entries[0].externalDependencies, [low])
        let out = try folder().appendingPathComponent("Batch")
        try plan.publish(to: out, approved: plan.report.combined.requiredLossCodes)
        let data = try Data(contentsOf: out.appendingPathComponent("Prop.fbx"))
        XCTAssertNotNil(data.range(of: Data("Crate_LOD1".utf8)))
    }

    func testLossDenialCancellationAndConcurrentDestinationLeaveNoPartialBatch() throws {
        let plan = try plan()
        let root = try folder()
        let dest = root.appendingPathComponent("Run")
        let fm = FileManager.default
        let approved = plan.report.combined.requiredLossCodes
        XCTAssertFalse(approved.isEmpty)
        XCTAssertThrowsError(try plan.publish(to: dest))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
        var completed = 0
        XCTAssertThrowsError(try plan.publish(to: dest, approved: approved) { count in
            completed = count
            XCTAssertFalse(fm.fileExists(atPath: dest.path))
            throw CancellationError()
        })
        XCTAssertEqual(completed, 1)
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
        let sentinel = dest.appendingPathComponent("Keep")
        XCTAssertThrowsError(try plan.publish(to: dest, approved: approved) { count in
            if count == 2 {
                try fm.createDirectory(at: dest, withIntermediateDirectories: false)
                try Data([1,2,3]).write(to: sentinel)
            }
        })
        XCTAssertThrowsError(try plan.publish(to: dest, approved: approved))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["Run"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dest.path), ["Keep"])
        XCTAssertEqual(try Data(contentsOf: sentinel), Data([1,2,3]))
        let link = root.appendingPathComponent("Alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: dest)
        XCTAssertThrowsError(try plan.publish(to: link, approved: approved))
        XCTAssertThrowsError(try plan.publish(to: root.appendingPathComponent("Unsafe.macpoly"), approved: approved))
    }
}
