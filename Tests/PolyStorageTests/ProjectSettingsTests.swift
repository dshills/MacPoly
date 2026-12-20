import Foundation
import PolyCore
import PolyStorage
import XCTest

final class ProjectSettingsTests: XCTestCase {
    private let files = FileManager.default

    private func workspace() throws -> URL {
        let root = files.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString,isDirectory:true)
        try files.createDirectory(at:root.appending(path:"Assets"),withIntermediateDirectories:true)
        addTeardownBlock { try FileManager.default.removeItem(at:root) }
        return root
    }

    private func project(in root: URL, method: ProjectSettings.Method = .pack, relative: Bool = true) throws -> ProjectFile {
        let library = ProjectSettings.Library(name:"Props",folder:"{project_root}/Assets",method:method,relativeLinks:relative)
        return try .create(.init(name:"Harbor",libraries:[library]),at:root.appending(path:"Harbor.macproject"))
    }

    func testExplicitSaveRelocationAndStaleEditor() throws {
        let root = try workspace(), project = try project(in:root)
        XCTAssertEqual(try project.reference(for:root.appending(path:"Assets")),"{project_root}/Assets")
        var draft = project.settings
        XCTAssertEqual(draft.libraries[0].method,.pack)
        draft.libraries[0].method = .link
        draft.libraries[0].enabled = false
        draft.libraries[0].relativeLinks = false
        draft.name = "Harbor II"
        draft.libraries.append(.init(name:"Characters",folder:"Cast/Rigs",method:.append))
        let current = try project.saving(draft)
        XCTAssertThrowsError(try project.saving(project.settings))
        XCTAssertThrowsError(try ProjectFile.create(draft,at:project.url))
        XCTAssertThrowsError(try project.packages(in:project.settings.libraries[0].id))
        XCTAssertThrowsError(try current.packages(in:draft.libraries[0].id))
        XCTAssertThrowsError(try current.packages(in:draft.libraries[1].id))
        let moved = try workspace()
        let folder = moved.appending(path:"Relocated")
        try files.copyItem(at:root,to:folder)
        let reopened = try ProjectFile.open(folder.appending(path:"Harbor.macproject"))
        XCTAssertEqual(reopened.settings,draft)
        XCTAssertEqual(try reopened.check(draft).map(\.resolved),[nil,nil])
        try files.createDirectory(at:folder.appending(path:"Cast/Rigs"),withIntermediateDirectories:true)
        XCTAssertEqual(try reopened.check(draft)[1].resolved?.path,folder.appending(path:"Cast/Rigs").path)
        XCTAssertTrue(try reopened.packages(in:draft.libraries[1].id).isEmpty)
    }

    func testRejectTraversalRedirectsAndAmbiguousSettings() throws {
        let root = try workspace(), outside = try workspace()
        let file = try project(in:root)
        for path in ["","/etc","//host","a/..","../outside","a//b","./x","~me","a\\b","http:x","a/\u{0}x","%2e","{unknown}/a",
                     "{project_root}/../a","{project_root}/.metadata","foo.macpoly/Assets","a/","assets/ "] {
            var draft = file.settings
            draft.libraries[0].folder = path
            XCTAssertThrowsError(try file.saving(draft),path)
        }
        var draft = file.settings
        draft.libraries.append(.init(name:"Other",folder:"assets"))
        XCTAssertThrowsError(try draft.validate())
        draft.libraries[1].folder = "Other"
        draft.libraries[1].name = "pRoPs"
        XCTAssertThrowsError(try draft.validate())
        XCTAssertThrowsError(try file.reference(for:outside))
        let link = root.appending(path:"Alias")
        try files.createSymbolicLink(at:link,withDestinationURL:outside)
        XCTAssertThrowsError(try file.reference(for:link))
        draft = file.settings
        draft.libraries[0].folder = "Alias/Assets"
        XCTAssertNil(try file.check(draft)[0].resolved)
        let redirected = root.appending(path:"Assets/Redirect.macpoly")
        try files.createSymbolicLink(at:redirected,withDestinationURL:outside)
        XCTAssertThrowsError(try file.packages(in:draft.libraries[0].id))
        let config = root.appending(path:"Alias.macproject")
        try files.createSymbolicLink(at:config,withDestinationURL:file.url)
        XCTAssertThrowsError(try ProjectFile.open(config))
        let package = root.appending(path:"Shot.macpoly")
        try files.createDirectory(at:package,withIntermediateDirectories:false)
        XCTAssertThrowsError(try ProjectFile.create(draft,at:package.appending(path:"Inside.macproject")))
    }

    func testUnsupportedOrAmbiguousFieldsAndSize() throws {
        let root = try workspace(), file = try project(in:root)
        let original = try String(contentsOf:file.url,encoding:.utf8)
        for body in [String(repeating:" ",count:(256 << 10) + 1),
                     original.replacingOccurrences(of:"\"version\"",with:"\"version\":1,\"version\""),
                     original.replacingOccurrences(of:"\"version\"",with:"\"trust\":true,\"version\""),
                     original.replacingOccurrences(of:"\"enabled\"",with:"\"onLoad\":true,\"enabled\""),
                     original.replacingOccurrences(of:"\"version\" : 1",with:"\"version\" : 2")] {
            XCTAssertNotEqual(body,original)
            try Data(body.utf8).write(to:file.url)
            XCTAssertThrowsError(try ProjectFile.open(file.url))
            XCTAssertThrowsError(try file.saving(file.settings))
        }
    }

    func testRelativeLinkReopenAndReviewedSourceChanges() throws {
        let root = try workspace(), file = try project(in:root,method:.link)
        let id = file.settings.libraries[0].id, shot = root.appending(path:"Shot.macpoly")
        let source = root.appending(path:"Assets/One.macpoly"), initial = DocumentSnapshot.makeEmpty()
        _ = try PackageWriter().write(snapshot:.makeDefault(),to:source)
        try files.createDirectory(at:root.appending(path:"Assets/Nested/Two.macpoly"),withIntermediateDirectories:true)
        XCTAssertEqual(try file.packages(in:id),["One.macpoly"])
        func review(_ name: String = "One.macpoly", _ url: URL?) throws -> ProjectAssetReview {
            try .init(project:file,libraryID:id,package:name,destination:initial,shotURL:url)
        }
        XCTAssertThrowsError(try review("One.macpoly",nil))
        XCTAssertThrowsError(try review("Nested/Two.macpoly",shot))
        let plan = try review("One.macpoly",shot)
        XCTAssertEqual(plan.reference,"Assets/One.macpoly")
        XCTAssertThrowsError(try plan.command(active:nil,shotURL:shot))
        XCTAssertThrowsError(try plan.command(active:file,shotURL:root.appending(path:"Other.macpoly")))
        let next = try DocumentReducer.apply(command:plan.command(active:file,shotURL:shot),to:initial,selection:.init()).get().snapshot
        _ = try PackageWriter().write(snapshot:next,to:shot)
        let alternate = try workspace(), moved = alternate.appending(path:"Moved")
        try files.copyItem(at:root,to:moved)
        let movedShot = moved.appending(path:"Shot.macpoly")
        let reopened = try LibraryArchive.read(movedShot)
        let link = try XCTUnwrap(reopened.libraryLinks.first)
        let located = try LibraryArchive.locate(link,relativeTo:movedShot)
        XCTAssertEqual(located.path,moved.appending(path:"Assets/One.macpoly").path)
        XCTAssertEqual(try LibraryArchive.read(located).documentID,plan.item.assets.documentID)
        var change = plan.item.assets
        change.name = "New generation"
        _ = try PackageWriter().write(snapshot:change,to:source)
        XCTAssertThrowsError(try plan.command(active:file,shotURL:shot))
        let fresh = try review("One.macpoly",shot)
        try files.moveItem(at:source,to:root.appending(path:"Retired.macpoly"))
        try files.createSymbolicLink(at:source,withDestinationURL:located)
        XCTAssertThrowsError(try fresh.command(active:file,shotURL:shot))
    }

    func testPackOnlyCurrentLibraryAndAppendUndo() throws {
        let root = try workspace(), first = try project(in:root,method:.link,relative:false)
        let history = TransactionHistory(initialSnapshot:.makeEmpty())
        func prepare(_ file: ProjectFile, _ name: String) throws -> ProjectAssetReview {
            let source = root.appending(path:"Assets").appending(path:name)
            _ = try PackageWriter().write(snapshot:.makeDefault(),to:source)
            return try ProjectAssetReview(project:file,libraryID:file.settings.libraries[0].id,package:name,
                                          destination:history.currentSnapshot,shotURL:nil)
        }
        let a = try prepare(first,"A.macpoly")
        XCTAssertEqual(a.reference,root.appending(path:"Assets/A.macpoly").path)
        _ = history.commit(command:try a.command(active:first,shotURL:nil))
        let link = try XCTUnwrap(history.currentSnapshot.libraryLinks.first)
        var draft = first.settings
        draft.libraries[0].method = .pack
        let second = try first.saving(draft)
        XCTAssertThrowsError(try a.command(active:first,shotURL:nil))
        let b = try prepare(second,"B.macpoly")
        XCTAssertNil(b.reference)
        _ = history.commit(command:try b.command(active:second,shotURL:nil))
        let links = history.currentSnapshot.libraryLinks
        XCTAssertTrue(links.contains(link))
        let packed = try XCTUnwrap(links.first(where:\.packed))
        XCTAssertEqual(packed.path,"B.macpoly")
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.libraryLinks,[link])
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.libraryLinks,links)
        draft.libraries[0].method = .append
        let third = try second.saving(draft), c = try prepare(third,"C.macpoly")
        let count = history.currentSnapshot.objects.count
        _ = history.commit(command:try c.command(active:third,shotURL:nil))
        XCTAssertEqual(history.currentSnapshot.libraryLinks,links)
        XCTAssertGreaterThan(history.currentSnapshot.objects.count,count)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.objects.count,count)
    }
}

extension ProjectSettingsTests {
    func testReuseSharesOnlyDependenciesAndSurvivesReopen() throws {
        let root = try workspace()
        let created = try project(in: root, method: .appendReuse)
        let file = try ProjectFile.open(created.url)
        let library = file.settings.libraries[0]
        XCTAssertEqual(library.method, .appendReuse)
        let asset = root.appending(path: "Assets/Cube.macpoly")
        let shot = root.appending(path: "Shot.macpoly")
        let source = DocumentSnapshot.makeDefault()
        _ = try PackageWriter().write(snapshot: source, to: asset)
        func review(_ doc: DocumentSnapshot) throws -> ProjectAssetReview {
            try ProjectAssetReview(project: file, libraryID: library.id, package: "Cube.macpoly",
                                   destination: doc, shotURL: nil)
        }
        let history = TransactionHistory(initialSnapshot: .makeEmpty())
        for count in 0..<2 {
            let plan = try review(history.currentSnapshot)
            XCTAssertEqual(plan.item.plan.changes.reused, count == 0 ? 0 : 2)
            XCTAssertTrue(history.commit(command: try plan.command(active: file,shotURL: nil)).isCommitted)
        }
        let second = history.currentSnapshot
        XCTAssertEqual(second.objects.count, source.objects.count*2)
        XCTAssertEqual(second.meshes.count, 1)
        XCTAssertEqual(second.materials.count, 1)
        XCTAssertTrue(second.libraryLinks.isEmpty)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.objects.count,source.objects.count)
        XCTAssertEqual(history.currentSnapshot.meshes.count,1)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.objects.count,second.objects.count)
        _ = try PackageWriter().write(snapshot: second, to: shot)
        let saved = try LibraryArchive.read(shot)
        let plan = try review(saved)
        XCTAssertEqual(plan.item.plan.changes.reused, 2)
        let third = try DocumentReducer.apply(command:plan.command(active:file,shotURL:nil),
                                               to:saved,selection:.init()).get().snapshot
        let users = third.objects.values.compactMap { $0.kind.meshData }
        XCTAssertEqual(users.count,3)
        XCTAssertEqual(Set(users.map(\.meshID)).count,1)
        XCTAssertEqual(Set(users.flatMap(\.materialSlots)).count,1)
        XCTAssertEqual(try ProjectFile.open(file.url),file)
        let plain = try LibraryReview(url:asset,mode:.append,destination:third)
        let fourth = try DocumentReducer.apply(command:plain.command(),to:third,selection:.init()).get().snapshot
        XCTAssertEqual(fourth.materials.count,2)
        XCTAssertEqual(fourth.meshes.count,2)
    }

    func testReuseRejectsDivergentDependenciesWithoutMutatingExistingUsers() throws {
        let source = DocumentSnapshot.makeDefault()
        func append(_ asset: DocumentSnapshot,_ target: DocumentSnapshot) throws -> DocumentSnapshot {
            let plan = try LibraryService.prepare(.appendReuse,source:asset,path:"Asset.macpoly",destination:target)
            return try DocumentReducer.apply(command:plan.command(),to:target,selection:.init()).get().snapshot
        }
        let initial = try append(source,.makeEmpty())
        var edited = initial
        let id = try XCTUnwrap(edited.materials.keys.first)
        edited.materials[id]?.roughnessFactor = 0.173
        XCTAssertThrowsError(try append(source,edited))
        XCTAssertEqual(edited.materials[id]?.roughnessFactor,0.173)
        var modified = source
        let mesh = try XCTUnwrap(modified.meshes.keys.first)
        modified.meshes[mesh] = MeshHandle.cube(id:mesh,size:.init(repeating:0.6))
        XCTAssertThrowsError(try append(modified,initial))
        let independent = try append(.makeDefault(),initial)
        XCTAssertEqual(independent.meshes.count,2)
        XCTAssertEqual(independent.materials.count,2)
    }
}
