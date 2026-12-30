import XCTest
import PolyCore
import PolyStorage
import simd

final class LibraryArchiveTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:url) }
        return url
    }

    func testGenerationIdentityAndArchiveClosure() throws {
        let root = try temp()
        let source = root.appending(path:"Source.macpoly")
        let destination = DocumentSnapshot.makeEmpty()
        _ = try PackageWriter().write(snapshot:.makeDefault(),to:source)
        let review = try LibraryReview(url:source,mode:.link,destination:destination)
        let shot = try DocumentReducer.apply(command:review.command(),to:destination,selection:.init()).get().snapshot
        let id = shot.libraryLinks[0].id
        let archive = root.appending(path:"Bundle")
        try LibraryArchive.archive(shot,sources:[id:source],to:archive)
        var changed = review.assets
        changed.name = "Changed upstream"
        _ = try PackageWriter().write(snapshot:changed,to:source)
        XCTAssertThrowsError(try review.command())
        XCTAssertThrowsError(try LibraryArchive.archive(shot,sources:[id:source],to:root.appending(path:"Stale")))
        let moved = root.appending(path:"Moved")
        try FileManager.default.moveItem(at:archive,to:moved)
        try FileManager.default.removeItem(at:source)
        let packed = try LibraryArchive.verify(at:moved)
        XCTAssertTrue(packed.libraryLinks[0].packed)
        XCTAssertThrowsError(try LibraryArchive.locate(packed.libraryLinks[0],relativeTo:nil))
        let editable = root.appending(path:"Editable.macpoly")
        let unpacked = try LibraryArchive.unpack(at:moved,to:editable)
        let relative = try LibraryArchive.locate(unpacked.libraryLinks[0],relativeTo:editable)
        XCTAssertEqual(try LibraryArchive.read(relative).documentID,review.assets.documentID)
        XCTAssertThrowsError(try LibraryArchive.pack(packed,to:editable))
        try FileManager.default.removeItem(at:relative)
        XCTAssertThrowsError(try LibraryArchive.verify(at:moved))
        XCTAssertNoThrow(try LibraryArchive.read(moved.appending(path:"Shot.macpoly")))
    }

    func testRepeatedSavesPreserveSkinWeightBitsAndDigest() throws {
        let root = try temp()
        var source = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig()
        source.skeletons[rig.id] = rig
        let mesh = MeshHandle.cube()
        let binding = MeshSkinBinding.computeAutomaticWeights(mesh:mesh,meshWorldMatrix:matrix_identity_double4x4,skeleton:rig)
        let data = MeshObjectData(meshID:mesh.meshID,skinBinding:binding)
        let object = SceneObject(name:"Proxy",collectionID:source.rootCollectionID,kind:.mesh(data))
        source = try DocumentReducer.apply(command:.addObject(object:object,mesh:mesh,meshName:"Proxy"),
                                           to:source,selection:.init()).get().snapshot
        let hash = source.semanticHash()
        for index in 0..<4 {
            source = try LibraryArchive.pack(source,to:root.appending(path:"Rig-\(index).macpoly"))
            XCTAssertEqual(source.objects[object.id]?.kind.meshData?.skinBinding,binding)
            XCTAssertEqual(source.semanticHash(),hash)
        }
    }
}

extension LibraryArchiveTests {
    func testClosingEitherVariantOnlyRetiresItsOwnCheckpoint() async throws {
        let root = try temp()
        let writer = PackageWriter(), reader = PackageReader()
        let a = root.appending(path: "A.macpoly"), b = root.appending(path: "B.macpoly")
        _ = try writer.write(snapshot: .makeDefault(), to: a)
        let first = try reader.read(at: a).snapshot
        _ = try writer.write(snapshot: first, to: b)
        let second = try reader.read(at: b).snapshot
        XCTAssertEqual(first.documentID, second.documentID)
        for order in [[first, second], [second, first]] {
            let left = RecoverySession(), right = RecoverySession()
            let manager = RecoveryManager(baseDirectory: root.appending(path: UUID().uuidString))
            var edited = order[1]
            edited.revision += 1
            edited.name = "Still open"
            _ = try await manager.writeCheckpoint(for: left.checkpoint(order[0]))
            _ = try await manager.writeCheckpoint(for: right.checkpoint(edited))
            try await manager.retireCheckpoints(for: left.id)
            let records = try await manager.discoverRecoverableDocuments()
            XCTAssertEqual(records.map(\.documentID), [right.id])
            let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(records.first))
            XCTAssertEqual(recovered.snapshot.name, edited.name)
            XCTAssertEqual(recovered.snapshot.objectOrder, edited.objectOrder)
            XCTAssertEqual(edited.documentID, first.documentID)
        }
    }

    func testUntitledSequenceKeepsImportedMediaOnFirstSave() throws {
        let root = try temp()
        let source = root.appending(path: "Source", directoryHint: .isDirectory)
        let shot = root.appending(path: "Shot", directoryHint: .isDirectory)
        for directory in [source, shot] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let asset = SequenceAsset("take.wav", kind: .sound)
        let strip = SequenceStrip("Dialogue", source: .asset(asset.id), start: 0, duration: 3)
        let imported = SequenceTimeline(width: 64, height: 64, rate: try RationalRate(30),
            root: SequenceEdit(name: "Cut", duration: 3, strips: [strip]), assets: [asset])
        // The sheet previews relative to its working directory before Apply.
        let working = URL(fileURLWithPath: root.path, isDirectory: false)
        let preview = try imported.rebased(from: source, to: working)
        XCTAssertEqual(try preview.assets.first?.url(root: working).path, source.appending(path: "take.wav").path)
        var scene = DocumentSnapshot.makeEmpty()
        scene.sequenceTimeline = try preview.rebased(from: working, to: nil)
        let target = shot.appending(path: "First.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: target)
        let reopened = try PackageReader().read(at: target).snapshot
        let media = try XCTUnwrap(reopened.sequenceTimeline?.assets.first)
        XCTAssertEqual(try media.url(root: shot).path, source.appending(path: "take.wav").path)
    }

    func testProjectSaveLeavesOtherFilesAndNonemptyFoldersUntouched() throws {
        let root = try temp()
        let writer = PackageWriter(), scene = DocumentSnapshot.makeDefault()
        let folder = root.appending(path: "Drawings.macpoly", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = root.appending(path: "Still.macpoly")
        let original = Data("Keep this take".utf8)
        let hidden = folder.appending(path: ".working")
        try original.write(to: file)
        try original.write(to: hidden)
        for copy in [false, true] {
            for destination in [file, folder] {
                XCTAssertThrowsError(try writer.write(snapshot: scene, to: destination, options: .init(isSaveCopy: copy)))
                XCTAssertEqual(try Data(contentsOf: file), original)
                XCTAssertEqual(try Data(contentsOf: hidden), original)
            }
        }
        let empty = root.appending(path: "New.macpoly", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
        _ = try writer.write(snapshot: scene, to: empty)
        XCTAssertEqual(try PackageReader().read(at: empty).snapshot.documentID, scene.documentID)
    }

    func testStagingChecksTheFinalDestinationBeforeWriting() throws {
        let root = try temp()
        let writer = PackageWriter(), scene = DocumentSnapshot.makeDefault()
        let stage = root.appending(path: "Stage.macpoly")
        let final = root.appending(path: "Final.macpoly", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: final, withIntermediateDirectories: false)
        let original = Data("Keep this take".utf8)
        let hidden = final.appending(path: ".working")
        try original.write(to: hidden)
        for copy in [false, true] {
            XCTAssertThrowsError(try writer.write(snapshot: scene, to: stage, options: .init(isSaveCopy: copy, finalPackageURL: final))) { error in
                guard case StorageError.invalidPath = error else { return XCTFail("Unexpected error \(error)") }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
            XCTAssertEqual(try Data(contentsOf: hidden), original)
        }
        let project = root.appending(path: "Original.macpoly")
        let saved = try writer.write(snapshot: scene, to: project)
        let loaded = try PackageReader().read(at: project).snapshot
        let options = PackageWriteOptions(finalPackageURL: project, expectedGeneration: saved.generation,
                                          expectedFileIdentity: saved.fileIdentity)
        _ = try writer.write(snapshot: loaded, to: stage, options: options)
        XCTAssertEqual(try PackageReader().read(at: stage).snapshot.generation, saved.generation + 1)
        XCTAssertEqual(try PackageReader().read(at: project).snapshot.generation, saved.generation)
        let otherStage = root.appending(path: "Other.macpoly")
        _ = try writer.write(snapshot: loaded, to: project)
        XCTAssertThrowsError(try writer.write(snapshot: loaded, to: otherStage, options: options)) { error in
            guard case StorageError.externalConflict = error else { return XCTFail("Unexpected error \(error)") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: otherStage.path))
    }

    func testSaveCopyProtectsSourceEvenDuringStaging() throws {
        let root = try temp()
        let shot = root.appending(path: "Shot.macpoly"), stage = root.appending(path: "Temp.macpoly")
        let writer = PackageWriter()
        _ = try writer.write(snapshot: .makeDefault(), to: shot)
        let scene = try PackageReader().read(at: shot).snapshot
        let original = try Data(contentsOf: shot.appending(path: "manifest.json"))
        let other = root.appending(path: "Other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let equivalent = other.appending(path: "../Shot.macpoly")
        for (url, final) in [(equivalent, stage), (stage, equivalent)] {
            XCTAssertThrowsError(try writer.write(snapshot: scene, to: url, options: .init(isSaveCopy: true, finalPackageURL: final))) { failure in
                guard let error = failure as? StorageError, case .invalidPath = error else { return XCTFail("Unexpected error \(failure)") }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: stage.path))
            XCTAssertEqual(try Data(contentsOf: shot.appending(path: "manifest.json")), original)
        }
        let copy = try writer.write(snapshot: scene, to: other.appending(path: "Shot.macpoly"), options: .init(isSaveCopy: true))
        XCTAssertNotEqual(copy.documentID, scene.documentID)
    }

    func testStagedScriptAdoptedAfterSaveAsPreservesMediaThroughUndoAndRedo() throws {
        let root = try temp(), source = root.appending(path: "Shot.macpoly")
        let versions = root.appending(path: "Versions", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let target = versions.appending(path: "Shot.macpoly")
        try Data([1]).write(to: root.appending(path: "take.wav"))
        try Data([2]).write(to: versions.appending(path: "take.wav"))
        var scene = DocumentSnapshot.makeDefault()
        let asset = SequenceAsset("take.wav", kind: .sound)
        let strip = SequenceStrip("Dialogue", source: .asset(asset.id), start: 0, duration: 3)
        scene.sequenceTimeline = SequenceTimeline(width: 64, height: 64, rate: try RationalRate(30),
            root: SequenceEdit(name: "Edit", duration: 3, strips: [strip]), assets: [asset])
        let writer = PackageWriter(), reader = PackageReader()
        _ = try writer.write(snapshot: scene, to: source)
        let first = try reader.read(at: source).snapshot
        let history = TransactionHistory(initialSnapshot: first)
        let id = try XCTUnwrap(first.defaultInitialSelection.activeObjectID)
        let staged = try DocumentReducer.apply(command: .renameObject(objectID: id, newName: "Script"),
                                              to: first, selection: .init()).get().snapshot
        let saved = try writer.write(snapshot: first, to: target)
        history.markSaved(revision: saved.writtenRevision, newGeneration: saved.generation, packageURL: saved.url)
        func check(_ changed: Bool) throws {
            let current = history.committedSnapshot
            XCTAssertEqual(current.packageURL?.path, target.path)
            XCTAssertEqual(current.generation, saved.generation)
            XCTAssertEqual(current.objects[id]?.name, changed ? "Script" : first.objects[id]?.name)
            XCTAssertEqual(history.isDirty, changed)
            let media = try XCTUnwrap(current.sequenceTimeline?.assets.first)
            XCTAssertEqual(try Data(contentsOf: media.url(root: versions)), Data([1]))
        }
        try check(false)
        XCTAssertTrue(history.adopt(staged, selection: .init(), from: first.revision, label: "Script").isCommitted)
        try check(true)
        _ = try history.undo().get()
        try check(false)
        _ = try history.redo().get()
        try check(true)
    }

    func testMovedShotRetainsLibrariesAndSequenceMediaAcrossSaveCopyUndoAndPreview() async throws {
        let root = try temp()
        let versions = root.appending(path: "Versions", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        let writer = PackageWriter(), reader = PackageReader()
        let source = root.appending(path: "Props.macpoly"), shot = root.appending(path: "Shot.macpoly")
        _ = try writer.write(snapshot: .makeDefault(), to: source)
        let base = DocumentSnapshot.makeEmpty()
        let review = try LibraryReview(url: source, mode: .link, destination: base, shotURL: shot)
        var scene = try DocumentReducer.apply(command: review.command(), to: base, selection: .init()).get().snapshot
        let media = root.appending(path: "take.wav")
        try Data([1]).write(to: media)
        try Data([2]).write(to: versions.appending(path: "take.wav"))
        let sound = SequenceAsset("take.wav", kind: .sound)
        let strip = SequenceStrip("Take", source: .asset(sound.id), start: 0, duration: 3)
        scene.sequenceTimeline = SequenceTimeline(width: 64, height: 64, rate: try RationalRate(30),
            root: SequenceEdit(name: "Cut", duration: 3, strips: [strip]),
            assets: [sound, SequenceAsset(media.path, kind: .sound)])
        _ = try writer.write(snapshot: scene, to: shot)
        let first = try reader.read(at: shot).snapshot
        func check(_ snapshot: DocumentSnapshot, _ location: URL) throws {
            let library = try LibraryArchive.locate(XCTUnwrap(snapshot.libraryLinks.first), relativeTo: location)
            XCTAssertEqual(library.standardizedFileURL.path, source.standardizedFileURL.path)
            let timeline = try XCTUnwrap(snapshot.sequenceTimeline)
            let file = try timeline.assets[0].url(root: location.deletingLastPathComponent())
            XCTAssertEqual(try Data(contentsOf: file), Data([1]))
            XCTAssertEqual(timeline.assets[1].path, media.path)
        }
        for copy in [true, false] {
            let url = versions.appending(path: copy ? "Copy.macpoly" : "Other.macpoly")
            _ = try writer.write(snapshot: first, to: url, options: .init(isSaveCopy: copy))
            try check(reader.read(at: url).snapshot, url)
            try check(first, shot)
        }
        // Recovery opens an untitled document without a parent folder.
        let manager = RecoveryManager(baseDirectory: root.appending(path: "Recovery"))
        _ = try await manager.writeCheckpoint(for: RecoverySession().checkpoint(first))
        let records = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(records.first)).snapshot
        XCTAssertNil(recovered.packageURL)
        XCTAssertEqual(try LibraryArchive.locate(XCTUnwrap(recovered.libraryLinks.first), relativeTo: nil).path, source.path)
        try check(recovered, versions.appending(path: "Recovered.macpoly"))

        let history = TransactionHistory(initialSnapshot: first)
        var cut = try XCTUnwrap(first.sequenceTimeline)
        cut.root.name = "Recut"
        XCTAssertTrue(history.commit(command: .setSequenceTimeline(cut)).isCommitted)
        let target = versions.appending(path: "Final.macpoly")
        try history.beginPreview(label: "Preview").get()
        _ = try history.updatePreview(command: .setSequenceTimeline(first.sequenceTimeline)).get()
        let result = try writer.write(snapshot: history.committedSnapshot, to: target)
        history.markSaved(revision: result.writtenRevision, newGeneration: result.generation, packageURL: target)
        try check(history.committedSnapshot, target)
        try check(history.effectiveSnapshot, target)
        history.cancelPreview()
        try check(history.committedSnapshot, target)
        _ = try history.undo().get()
        try check(history.committedSnapshot, target)
        _ = try history.redo().get()
        try check(history.committedSnapshot, target)
        XCTAssertFalse(history.isDirty)
    }
}
