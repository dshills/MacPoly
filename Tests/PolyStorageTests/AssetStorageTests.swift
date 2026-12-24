import PolyCore
import simd
@testable import PolyStorage
import XCTest

final class AssetStorageTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func picture(_ shade: UInt8) throws -> PolyCore.ImageResource {
        PolyCore.ImageResource(name: "\(shade).png", format: .png, width: 1, height: 1,
                               encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([shade, shade, shade, 255]), width: 1, height: 1).get())
    }

    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    /// The default scene with its cube and its material marked.
    private func library() throws -> (scene: DocumentSnapshot, cube: ObjectID, material: MaterialID) {
        var scene = DocumentSnapshot.makeDefault(name: "Shop")
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }), material = try XCTUnwrap(cube.referencedMaterialIDs.first)
        scene = try applied(AssetMark.set(AssetMark(target: .object(cube.id), catalog: "Props/Boxes", tags: ["wood", "small"], author: "Davin", summary: "A crate"),
                                          preview: picture(80), in: scene), to: scene)
        scene = try applied(AssetMark.set(AssetMark(target: .material(material), catalog: "Surfaces"), in: scene), to: scene)
        return (scene, cube.id, material)
    }

    func testMarksSurviveSavingAndOnlyTheyNeedTheNewReader() throws {
        let root = try temp(), (scene, _, _) = try library(), url = root.appending(path: "Shop.macpoly")
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(manifest.requiredFeatures.contains("asset-marks.v1"))
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.assets, scene.assets)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)

        let plain = root.appending(path: "Plain.macpoly")
        let old = try PackageWriter().write(snapshot: .makeDefault(), to: plain).manifest
        XCTAssertFalse(old.requiredFeatures.contains("asset-marks.v1"))
        XCTAssertFalse(String(decoding: try Data(contentsOf: plain.appending(path: "scene.json")), as: UTF8.self).contains("\"assets\""))
        // A link to a whole project is written as before.
        let shot = DocumentSnapshot.makeEmpty()
        let whole = try applied(LibraryReview(url: plain, mode: .link, destination: shot).command(), to: shot)
        XCTAssertFalse(String(decoding: try whole.libraryLinks[0].encoded(), as: UTF8.self).contains("\"asset\""))
        XCTAssertEqual(try PackageFeature.requirements(for: whole, limits: .default).minimumReader, "1.11.0")
    }

    func testAMissingPictureDoesNotLoseTheAsset() throws {
        let root = try temp(), (scene, cube, _) = try library(), url = root.appending(path: "Shop.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        let hash = try XCTUnwrap(scene.asset(.object(cube))?.previewID.flatMap { scene.images[$0]?.sha256 })
        try FileManager.default.removeItem(at: url.appending(path: "images/\(hash).png"))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.assets.count, 2)
        let listed = try AssetCatalog.assets(in: url)
        XCTAssertEqual(listed.count, 2)
        XCTAssertNil(listed[0].picture?.read())
    }

    /// The whole promise: an asset of one project is used in another, which still opens when the first is gone.
    func testAssetsStayWhenTheirProjectIsGone() throws {
        let root = try temp(), (made, cube, material) = try library(), shop = root.appending(path: "Shop.macpoly")
        _ = try PackageWriter().write(snapshot: made, to: shop)
        let entry = try XCTUnwrap(AssetCatalog.assets(in: shop).first { $0.target == .object(cube) })
        for method in AssetMethod.allCases {
            let source = try LibraryArchive.read(try XCTUnwrap(entry.url)), url = root.appending(path: "\(method.rawValue).macpoly")
            var scene = DocumentSnapshot.makeDefault(name: "Room")
            let own = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id), count = scene.objects.count
            let path = LibraryArchive.reference(to: shop, from: url)
            var place = matrix_identity_double4x4
            place.columns.3 = SIMD4(3, 1, 0, 1)
            let object = try AssetImport(entry.target, from: source, path: path, method: method, into: scene, placement: place)
            scene = try applied(object.command, to: scene)
            let paint = try AssetImport(.material(material), from: source, path: path, method: method, into: scene, slot: .init(objectID: own, index: 0))
            scene = try applied(paint.command, to: scene)
            _ = try PackageWriter().write(snapshot: scene, to: url)
            let away = root.appending(path: "Away.macpoly")
            try FileManager.default.moveItem(at: shop, to: away)
            defer { try? FileManager.default.moveItem(at: away, to: shop) }
            let reopened = try PackageReader().read(at: url).snapshot
            XCTAssertEqual(reopened.semanticHash(), scene.semanticHash(), method.rawValue)
            XCTAssertEqual(reopened.objects.count, count + 1)
            XCTAssertFalse(reopened.isReadOnly)
            XCTAssertTrue(reopened.repairIssues.isEmpty)
            let landed = reopened.worldMatrix(objectID: try XCTUnwrap(object.objectID)).columns.3
            XCTAssertEqual(SIMD3(landed.x, landed.y, landed.z), SIMD3(3, 1, 0))
            XCTAssertEqual(reopened.objects[own]?.kind.meshData?.materialSlots[0], paint.materialID)
            XCTAssertEqual(reopened.libraryLinks.count, method == .link ? 2 : 0)
        }
    }

    func testLinkedAssetsOfOneProjectShareItsPackageInAnArchive() throws {
        let root = try temp(), (made, cube, material) = try library(), shop = root.appending(path: "Shop.macpoly")
        _ = try PackageWriter().write(snapshot: made, to: shop)
        let source = try LibraryArchive.read(shop)
        var scene = DocumentSnapshot.makeEmpty()
        for target in [AssetTarget.object(cube), .material(material)] {
            scene = try applied(AssetImport(target, from: source, path: shop.path, method: .link, into: scene).command, to: scene)
        }
        let bundle = root.appending(path: "Bundle")
        try LibraryArchive.archive(scene, sources: Dictionary(uniqueKeysWithValues: scene.libraryLinks.map { ($0.id, shop) }), to: bundle)
        let unpacked = try LibraryArchive.unpack(at: bundle, to: root.appending(path: "Unpacked.macpoly"))
        XCTAssertEqual(unpacked.libraryLinks.count, 2)
        XCTAssertEqual(unpacked.objects.count, scene.objects.count)
    }

    /// A thousand assets have to be there at once. The limits are wide, because other work may share the Mac.
    func testAThousandAssetsAreFoundAndSearchedQuickly() async throws {
        let root = try temp()
        for project in 0..<40 {
            var scene = DocumentSnapshot.makeEmpty(name: "Shelf \(project)")
            var targets = [ObjectID]()
            for number in 0..<25 {
                let object = SceneObject(name: "Chair \(project)-\(number)", collectionID: scene.rootCollectionID, kind: .empty)
                scene.objects[object.id] = object
                scene.objectOrder.append(object.id)
                scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
                targets.append(object.id)
            }
            for (number, id) in targets.enumerated() {
                let mark = AssetMark(target: .object(id), catalog: "Room \(project % 8)/Chairs", tags: ["wood"])
                scene = try applied(AssetMark.set(mark, preview: picture(UInt8(number)), in: scene), to: scene)
            }
            _ = try PackageWriter().write(snapshot: scene, to: root.appending(path: "Shelf \(project).macpoly"))
        }
        var libraries = AssetLibraries()
        libraries.add(root)
        let index = AssetIndex(), clock = ContinuousClock()
        var start = clock.now
        let first = await index.entries(in: libraries.allProjects()), firstTime = clock.now - start
        XCTAssertEqual(first.entries.count, 1000)
        XCTAssertEqual(first.unreadable, [])
        start = clock.now
        let again = await index.entries(in: libraries.allProjects()), againTime = clock.now - start
        XCTAssertEqual(again.entries, first.entries)
        start = clock.now
        XCTAssertEqual(first.entries.filter { $0.matches("wood 7-24") }.count, 4)
        XCTAssertEqual(AssetCatalog.catalogs(of: first.entries).count, 16)
        let searchTime = clock.now - start
        print("ASSETS first \(firstTime), again \(againTime), search \(searchTime)")
        XCTAssertLessThan(firstTime, .seconds(5))
        XCTAssertLessThan(againTime, .seconds(1))
        XCTAssertLessThan(searchTime, .milliseconds(250))
    }

    func testLibrariesOfTheAppShowUpAfterTheArtistsOwn() async throws {
        let root = try temp(), app = root.appending(path: "MacPoly.app/Contents"), (scene, _, _) = try library()
        let shipped = app.appending(path: "Resources/Libraries"), own = root.appending(path: "Mine.macpoly")
        XCTAssertNil(AssetLibraries.shippedFolder(resources: app.appending(path: "Resources"), program: nil))
        try FileManager.default.createDirectory(at: shipped.appending(path: "Wood"), withIntermediateDirectories: true)
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: own)
        // MacPoly saves nothing inside an application, so the library is written outside and copied in.
        let boxes = root.appending(path: "Boxes.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: boxes)
        try FileManager.default.copyItem(at: boxes, to: shipped.appending(path: "Wood/Boxes.macpoly"))
        // The app itself, and the command line tool next to it.
        let folder = try XCTUnwrap(AssetLibraries.shippedFolder(resources: app.appending(path: "Resources"), program: nil))
        let tool = AssetLibraries.shippedFolder(resources: app.appending(path: "Helpers"), program: app.appending(path: "Helpers/macpoly"))
        XCTAssertEqual(tool?.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
        var libraries = AssetLibraries()
        libraries.add(own)
        XCTAssertEqual(libraries.allProjects(shipped: folder).map(\.lastPathComponent), ["Mine.macpoly", "Boxes.macpoly"])
        XCTAssertEqual(libraries.allProjects().count, 1, "The list that is saved holds only the artist's own.")
        let found = await AssetIndex().entries(in: libraries.allProjects(shipped: folder))
        XCTAssertEqual(found.entries.count, 2)
    }

    func testLibrariesListSearchAndForget() async throws {
        let root = try temp(), folder = root.appending(path: "Assets"), deep = folder.appending(path: "2026/Boxes")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let (scene, cube, _) = try library(), shop = deep.appending(path: "Shop.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: shop)
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: folder.appending(path: "Empty.macpoly"))
        try FileManager.default.createDirectory(at: folder.appending(path: "Broken.macpoly"), withIntermediateDirectories: false)
        try Data("{".utf8).write(to: folder.appending(path: "Broken.macpoly/manifest.json"))

        var libraries = AssetLibraries()
        libraries.add(folder)
        libraries.add(shop, asked: false)
        XCTAssertEqual(libraries.allProjects().count, 3, "A project in a folder is not listed twice.")
        let index = AssetIndex(), found = await index.entries(in: libraries.allProjects())
        XCTAssertEqual(found.entries.map(\.name), ["Cube", "Default Material"])
        XCTAssertEqual(found.unreadable.map(\.lastPathComponent), ["Broken.macpoly"])
        let crate = try XCTUnwrap(found.entries.first)
        XCTAssertEqual(crate.projectName, "Shop")
        XCTAssertNotNil(crate.picture?.read())
        XCTAssertTrue(["cube", "wood davin", "boxes", "CRATE", "shop"].allSatisfy(crate.matches))
        XCTAssertFalse(crate.matches("cube metal"))
        XCTAssertTrue(crate.isIn(catalog: "Props") && crate.isIn(catalog: "Props/Boxes") && !crate.isIn(catalog: "Prop"))
        XCTAssertEqual(AssetCatalog.catalogs(of: found.entries), ["Props", "Props/Boxes", "Surfaces"])
        XCTAssertEqual(AssetCatalog.assets(in: scene, url: shop), found.entries, "The open project lists the same assets.")

        // Saving again is noticed.
        var changed = try LibraryArchive.read(shop)
        changed = try applied(.renameObject(objectID: cube, newName: "Crate"), to: changed)
        _ = try PackageWriter().write(snapshot: changed, to: shop)
        let renamed = await index.entries(in: [shop]).entries
        XCTAssertEqual(renamed.first?.name, "Crate")

        // Taken out by hand, it does not come back by being saved.
        libraries.remove(shop)
        libraries.add(shop, asked: false)
        XCTAssertTrue(libraries.projects.isEmpty)
        libraries.add(shop)
        XCTAssertEqual(libraries.projects.count, 1)
        let file = root.appending(path: "Support/AssetLibraries.json")
        try libraries.save(to: file)
        XCTAssertEqual(AssetLibraries.load(from: file), libraries)
        XCTAssertEqual(AssetLibraries.load(from: root.appending(path: "none.json")), AssetLibraries())
    }
}
