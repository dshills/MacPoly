@testable import PolyCore
import simd
import XCTest

/// A group of geometry nodes in the library stays without users, follows edits, and never replaces another version.
final class NodeGroupAssetTests: XCTestCase {
    private let window = GeometryBuildingStarter.windowGroup

    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    @discardableResult
    private func add(_ name: String, to scene: inout DocumentSnapshot, graph: GeometryNodeGraph? = nil) throws -> ObjectID {
        let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        scene = try applied(.addObject(object: object, mesh: mesh), to: scene)
        if let graph { scene = try applied(.setGeometryGraph(objectID: object.id, graph: graph), to: scene) }
        return object.id
    }

    private func graph(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> GeometryNodeGraph { try XCTUnwrap(scene.objects[id]?.kind.meshData?.geometryGraph) }
    private func mark(_ id: NodeGroupID, in scene: DocumentSnapshot) throws -> DocumentSnapshot { try applied(AssetMark.set(AssetMark(target: .group(id)), in: scene), to: scene) }
    private func rename(_ id: NodeGroupID, to name: String, in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try applied(scene.editingGeometryGroup(id, label: "Edit Group") { $0.name = name }, to: scene)
    }

    private func street(_ names: String...) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Street")
        for name in names { try add(name, to: &scene, graph: GeometryStarter.building.graph()) }
        return scene
    }

    /// A post that shows a copy of another object, in a group called Lamp.
    private func shop() throws -> (scene: DocumentSnapshot, group: NodeGroupID, tree: ObjectID, post: ObjectID) {
        var scene = DocumentSnapshot.makeEmpty(name: "Shop")
        let tree = try add("Tree", to: &scene), reader = GeometryNode(name: "Reader", kind: .objectInfo, parameters: ["object": .string(tree.uuidString)])
        let output = GeometryNode(name: "Output", kind: .groupOutput)
        var graph = GeometryNodeGraph(name: "Lamps", nodes: [reader, output],
                                      links: [NodeLink(fromNodeID: reader.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
        try graph.makeGroup(of: [reader.id], name: "Lamp")
        let post = try add("Post", to: &scene, graph: graph), id = try XCTUnwrap(graph.groups.first?.id)
        return (try mark(id, in: scene), id, tree, post)
    }

    // MARK: - In one project

    func testAGroupStaysWithoutUsersAndGoesWithItsMark() throws {
        var scene = try street("Bank")
        let bank = try XCTUnwrap(scene.objectOrder.first), before = scene
        scene = try mark(window, in: scene)
        XCTAssertEqual(scene.nodeGroups.map(\.id), [window])
        XCTAssertEqual(scene.assetName(.group(window)), "Window")
        XCTAssertNotEqual(scene.semanticHash(), before.semanticHash())

        scene = try applied(.deleteObjects(objectIDs: [bank], keepChildren: false), to: scene)
        XCTAssertEqual(scene.geometryGroupsToAdd().project.map(\.id), [window], "Add a Group still offers it.")
        XCTAssertTrue(scene.objects(usingGeometryGroup: window).isEmpty)
        try scene.validateNodeGroups()

        // It can be edited there, and put on an object again.
        scene = try rename(window, to: "Porthole", in: scene)
        XCTAssertEqual(scene.nodeGroups.map(\.name), ["Porthole"])
        XCTAssertEqual(scene.assetName(.group(window)), "Porthole")
        let shed = try add("Shed", to: &scene)
        scene = try applied(.setGeometryGraph(objectID: shed, graph: scene.addingGeometryGroup(window, to: shed)), to: scene)
        XCTAssertEqual(try graph(shed, scene).group(window), scene.nodeGroups.first)

        scene = try applied(.deleteObjects(objectIDs: [shed], keepChildren: false), to: scene)
        scene = try applied(AssetMark.remove([.group(window)], in: scene), to: scene)
        XCTAssertTrue(scene.nodeGroups.isEmpty)
        XCTAssertTrue(scene.geometryGroups.isEmpty)
        XCTAssertThrowsError(try rename(window, to: "Gone", in: scene))
    }

    func testAnEditReachesEveryUserAndTheLibraryInOneStep() throws {
        let scene = try mark(window, in: street("Bank", "School")), history = TransactionHistory(initialSnapshot: scene)
        let ids = scene.objectOrder, old = try graph(ids[0], scene)
        var body = try XCTUnwrap(old.group(window)).body(with: old.groups)
        body.name = "Bay Window"
        // As the node editor does it: from one object.
        XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: ids[0], graph: old.replacing([.init(body: body)]))).isCommitted)
        let after = history.currentSnapshot, new = try XCTUnwrap(after.nodeGroups.first)
        XCTAssertEqual(new.name, "Bay Window")
        for id in ids { XCTAssertEqual(try graph(id, after).group(window), new) }
        XCTAssertEqual(after.standing(of: new), .shared)
        XCTAssertEqual(after.objects(sharing: new), ids)
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "One undo step.")
    }

    func testGroupsInsideComeAlongAndLeaveWithTheLastThatNeedsThem() throws {
        var scene = try street("Bank")
        let bank = scene.objectOrder[0]
        var nodes = try graph(bank, scene)
        let host = try XCTUnwrap(nodes.nodes.first { $0.group == window }?.id)
        try nodes.makeGroup(of: [host], name: "Front")
        scene = try applied(.setGeometryGraph(objectID: bank, graph: nodes), to: scene)
        let front = try XCTUnwrap(nodes.groups.first { $0.name == "Front" }?.id)
        scene = try mark(front, in: scene)
        XCTAssertEqual(Set(scene.nodeGroups.map(\.id)), [front, window])
        XCTAssertEqual(scene.assets.map(\.target), [.group(front)], "Only the marked one is an asset.")

        scene = try applied(.deleteObjects(objectIDs: [bank], keepChildren: false), to: scene)
        XCTAssertEqual(scene.geometryGroupsToAdd().project.map(\.id), [front], "The inner one is not offered by itself.")
        XCTAssertEqual(scene.geometryGroups.count, 2)

        // Marked as well, it stays when the outer one goes.
        scene = try mark(window, in: scene)
        scene = try applied(AssetMark.remove([.group(front)], in: scene), to: scene)
        XCTAssertEqual(scene.nodeGroups.map(\.id), [window])
        scene = try applied(AssetMark.remove([.group(window)], in: scene), to: scene)
        XCTAssertTrue(scene.nodeGroups.isEmpty)
    }

    func testAReadyGroupCanBeKeptBeforeAnyObjectUsesIt() throws {
        let scene = try mark(GeometryReadyGroup.roof.groupID, in: .makeEmpty(name: "Empty"))
        XCTAssertEqual(scene.nodeGroups, [try GeometryReadyGroup.roof.group()])
        XCTAssertFalse(scene.geometryGroupsToAdd().ready.contains(.roof))
    }

    func testDeletingWhatAGroupReadsClearsItEverywhere() throws {
        let shop = try shop()
        XCTAssertEqual(GeometryNodeGraph(using: shop.scene.nodeGroups).referencedObjects, [shop.tree])
        let outcome = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [shop.tree], keepChildren: false), to: shop.scene, selection: .init()).get()
        let kept = try XCTUnwrap(outcome.snapshot.nodeGroups.first)
        XCTAssertTrue(GeometryNodeGraph(using: [kept]).referencedObjects.isEmpty)
        XCTAssertEqual(try graph(shop.post, outcome.snapshot).group(shop.group), kept, "Both are still the same version.")
        XCTAssertTrue(outcome.diagnostics.contains { $0.code == LostObjectLink.code })
    }

    func testDamagedLibrariesAreRefused() throws {
        var scene = try mark(window, in: street("Bank"))
        scene.nodeGroups.append(scene.nodeGroups[0])
        XCTAssertThrowsError(try scene.validateNodeGroups())
        scene.nodeGroups = []
        XCTAssertThrowsError(try scene.validateNodeGroups())
        scene = try street("Bank")
        scene.nodeGroups = [try GeometryReadyGroup.roof.group()]
        XCTAssertThrowsError(try scene.validateNodeGroups(), "Nothing needs it.")
    }

    // MARK: - From another project

    private func bring(_ id: NodeGroupID, from source: DocumentSnapshot, onto object: ObjectID, in room: DocumentSnapshot) throws -> (scene: DocumentSnapshot, notes: [String]) {
        let made = try AssetImport(.group(id), from: source, path: "Source.macpoly", method: .reuse, into: room, slot: .init(objectID: object, index: 0))
        return (try applied(made.command, to: room), made.notes)
    }

    func testTheSameVersionIsSharedAndAnotherGetsItsOwnName() throws {
        let library = try mark(window, in: street("Bank"))
        var room = DocumentSnapshot.makeEmpty(name: "Room")
        let first = try add("First", to: &room), second = try add("Second", to: &room), third = try add("Third", to: &room)
        room = try bring(window, from: library, onto: first, in: room).scene
        let same = try bring(window, from: library, onto: second, in: room)
        XCTAssertTrue(same.notes.isEmpty)
        room = same.scene
        XCTAssertEqual(room.geometryGroups.map(\.id), [window], "Two objects share one group.")
        XCTAssertTrue(room.libraryLinks.isEmpty)
        XCTAssertTrue(room.assets.isEmpty)
        XCTAssertEqual(room.objects.count, 3)

        let edited = try rename(window, to: "Window", in: applied(library.editingGeometryGroup(window, label: "Edit") { $0.inputs[0].name += " New" }, to: library))
        room = try mark(window, in: room)
        let mine = room.nodeGroups, before = try graph(first, room)
        let other = try bring(window, from: edited, onto: third, in: room)
        XCTAssertEqual(other.notes.count, 1)
        XCTAssertTrue(other.notes[0].contains("“Window 2”"), other.notes[0])
        XCTAssertEqual(other.scene.nodeGroups, mine)
        XCTAssertEqual(try graph(first, other.scene), before)
        XCTAssertEqual(Set(other.scene.geometryGroups.map(\.name)), ["Window", "Window 2"])
    }

    func testAGroupThatNoObjectUsesBringsWhatItReadsOnce() throws {
        let shop = try shop()
        let library = try applied(.deleteObjects(objectIDs: [shop.post], keepChildren: false), to: shop.scene)
        var room = DocumentSnapshot.makeEmpty(name: "Room")
        let first = try add("First", to: &room), second = try add("Second", to: &room)
        let start = room
        let made = try AssetImport(.group(shop.group), from: library, path: "Shop.macpoly", method: .link, into: room, slot: .init(objectID: first, index: 0))
        XCTAssertEqual(made.notes, ["Groups of nodes always come in as a copy."])
        room = try applied(made.command, to: room)
        let used = try XCTUnwrap(graph(first, room).group(shop.group)), read = try XCTUnwrap(GeometryNodeGraph(using: [used]).referencedObjects.first)
        XCTAssertEqual(room.objects[read]?.name, "Tree")
        XCTAssertNotEqual(read, shop.tree)
        XCTAssertTrue(room.libraryLinks.isEmpty)
        XCTAssertEqual(room.objects.values.filter { $0.name.hasPrefix("Lamp") && $0.kind.meshData != nil }.count, 0, "The stand-in left again.")
        XCTAssertFalse(room.materials.values.contains { $0.name == "Clay" })
        try room.validateLibraryClosure()

        let count = room.objects.count
        room = try bring(shop.group, from: library, onto: second, in: room).scene
        XCTAssertEqual(room.objects.count, count, "The tree is here already.")
        XCTAssertEqual(try graph(second, room).group(shop.group), used)

        let history = TransactionHistory(initialSnapshot: start)
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        guard case .success = history.undo() else { return XCTFail("Undo") }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash(), "One undo step.")
    }

    func testAGroupOfThisProjectNeedsAnObject() throws {
        var scene = try mark(window, in: street("Bank"))
        XCTAssertThrowsError(try AssetImport(.group(window), from: scene, path: "", method: .reuse, into: scene)) {
            XCTAssertTrue($0.localizedDescription.contains("Choose an object"), $0.localizedDescription)
        }
        let shed = try add("Shed", to: &scene)
        scene = try bring(window, from: scene, onto: shed, in: scene).scene
        XCTAssertEqual(scene.standing(of: try XCTUnwrap(graph(shed, scene).group(window))), .shared)
    }

    func testThePictureShowsTheGroupAloneOnABox() throws {
        let shop = try shop()
        let library = try applied(.deleteObjects(objectIDs: [shop.post], keepChildren: false), to: shop.scene)
        for (scene, id) in [(library, shop.group), (try mark(window, in: street("Bank")), window), (try mark(GeometryReadyGroup.roof.groupID, in: .makeEmpty()), GeometryReadyGroup.roof.groupID),
                            (try mark(GeometryReadyGroup.fence.groupID, in: .makeEmpty()), GeometryReadyGroup.fence.groupID)] {
            let extract = try AssetExtract(.group(id), from: scene)
            let shown = extract.snapshot.objects.values.filter { $0.kind.meshData?.geometryGraph?.group(id) != nil }
            XCTAssertEqual(shown.count, 1, extract.name)
            XCTAssertFalse(extract.snapshot.objects.values.contains { $0.name == "Bank" })
        }
    }

    // MARK: - Linked objects

    /// A house linked from a project whose Window changes, in a project with that Window in its own library.
    func testAnUpdateOfALinkLeavesTheLibraryOfThisProjectAlone() throws {
        var source = try street("Bank")
        let bank = source.objectOrder[0]
        var room = DocumentSnapshot.makeEmpty(name: "Room")
        let linked = try AssetImport(.object(bank), from: source, path: "Street.macpoly", method: .link, into: room)
        room = try applied(linked.command, to: room)
        let here = try XCTUnwrap(linked.objectID), link = try XCTUnwrap(room.libraryLinks.first)
        room = try mark(window, in: room)
        let shed = try add("Shed", to: &room)
        room = try applied(.setGeometryGraph(objectID: shed, graph: room.addingGeometryGroup(window, to: shed)), to: room)
        let mine = room.nodeGroups

        source = try rename(window, to: "Oriel", in: source)
        source.generation += 1
        let plan = try LibraryService.prepare(.resync(link.id), source: source, path: "Street.macpoly", destination: room)
        XCTAssertTrue(plan.conflicts.isEmpty)
        XCTAssertTrue(plan.notes.contains { $0.contains("“Window” in this project's library stays as it is") }, "\(plan.notes)")
        let updated = try applied(plan.command(), to: room)
        XCTAssertEqual(updated.nodeGroups, mine)
        XCTAssertEqual(try graph(shed, updated).group(window), mine[0])
        let theirs = try XCTUnwrap(graph(here, updated).group(window))
        XCTAssertEqual(theirs.name, "Oriel")
        XCTAssertEqual(updated.standing(of: theirs), .separate)
        XCTAssertEqual(updated.geometryGroups.map(\.name), ["Window"], "The library's version is the one that is offered.")

        // Edits stay on their side, and the app can say so.
        let library = try rename(window, to: "Dormer", in: updated)
        XCTAssertEqual(try graph(shed, library).group(window)?.name, "Dormer")
        XCTAssertEqual(try graph(here, library).group(window), theirs)
        var body = theirs.body(with: try graph(here, updated).groups)
        body.name = "Skylight"
        let next = try graph(here, updated).replacing([.init(body: body)])
        XCTAssertEqual(updated.libraryGroupLeftBehind(by: [(here, next)]), "Skylight")
        let own = try applied(.setGeometryGraph(objectID: here, graph: next), to: updated)
        XCTAssertEqual(own.nodeGroups, mine)
        XCTAssertEqual(try graph(shed, own).group(window), mine[0])
        XCTAssertNil(updated.libraryGroupLeftBehind(by: [(shed, next)]), "This one shares the library's version.")
    }

    func testALinkThatArrivesWithAnotherVersionSaysSo() throws {
        let room = try mark(window, in: street("House")), source = try rename(window, to: "Oriel", in: street("Bank"))
        let made = try AssetImport(.object(source.objectOrder[0]), from: source, path: "Street.macpoly", method: .link, into: room)
        XCTAssertTrue(made.notes.contains { $0.contains("stays as it is") }, "\(made.notes)")
        XCTAssertEqual(try applied(made.command, to: room).nodeGroups, room.nodeGroups)
        // A copy gets a name of its own instead.
        let copy = try AssetImport(.object(source.objectOrder[0]), from: source, path: "Street.macpoly", method: .append, into: room)
        let after = try applied(copy.command, to: room)
        XCTAssertEqual(after.nodeGroups, room.nodeGroups)
        XCTAssertEqual(Set(after.geometryGroups.map(\.name)), ["Window", "Oriel"])
    }
}
