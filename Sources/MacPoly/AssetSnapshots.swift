#if DEBUG
import AppKit
import PolyCore
import PolyStorage
import simd
import SwiftUI

/// Interface pictures of the artist's own assets. "assets-check" drags real assets of one project onto the real canvas of
/// another with made-up events, saves, removes the first project and opens the second one again.
@MainActor
extension InterfacePicture {
    private struct Workshop {
        let folder: URL
        let project: URL
        let stool: ObjectID
        let paint: MaterialID
    }

    /// A saved project with a stool 1 m wide and 2 m high that stands away from the middle, and a red paint, both marked.
    /// Pictures before this one leave their libraries in the list that all windows share.
    private static func forgetLibraries() async {
        for url in AssetShelf.shared.libraries.projects { AssetShelf.shared.remove(url) }
        await AssetShelf.shared.refresh().value
    }

    private static func workshop() async throws -> Workshop {
        await forgetLibraries()
        let folder = FileManager.default.temporaryDirectory.appending(path: "MacPolyAssets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var scene = DocumentSnapshot.makeEmpty(name: "Workshop")
        func apply(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let paint = MaterialResource(name: "Red Paint", baseColorFactor: SIMD4(0.7, 0.05, 0.04, 1), metallicFactor: 0, roughnessFactor: 0.3)
        let oak = MaterialResource(name: "Oak", baseColorFactor: SIMD4(0.55, 0.33, 0.16, 1), metallicFactor: 0, roughnessFactor: 0.6)
        let mesh = MeshHandle.cube(size: SIMD3(1, 2, 1))
        let stool = SceneObject(name: "Stool", collectionID: scene.rootCollectionID, transform: Transform(translation: SIMD3(7, 1, -4)),
                                kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [oak.id])))
        try apply(.batch(commands: [.createMaterial(material: paint), .createMaterial(material: oak), .addObject(object: stool, mesh: mesh)], label: "Set Up"))
        for (target, catalog, tags) in [(AssetTarget.object(stool.id), "Furniture/Seats", ["wood", "small"]), (.material(paint.id), "Surfaces/Paint", ["red"]),
                                        (.material(oak.id), "Surfaces/Wood", ["wood"])] {
            let picture = try await StudioThumbnails.shared.assetPicture(target, in: scene)
            try apply(AssetMark.set(AssetMark(target: target, catalog: catalog, tags: tags, summary: "Made for the picture"), preview: picture, in: scene))
        }
        let url = folder.appending(path: "Workshop.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        AssetShelf.shared.add([url])
        await AssetShelf.shared.refresh().value
        return Workshop(folder: folder, project: url, stool: stool.id, paint: paint.id)
    }

    private static func item(_ target: AssetTarget) throws -> LibraryItem {
        guard let entry = AssetShelf.shared.entries.first(where: { $0.target == target }) else { throw CheckFailure(description: "The library lacks an asset") }
        return LibraryItem(title: entry.name, kind: target.kind, origin: .asset(entry))
    }

    /// Starts a drag as a tile does and moves it over a point in the scene.
    private static func drag(_ item: LibraryItem, over point: SIMD3<Double>, _ controller: StudioWindowController) async throws -> (ViewportMTKView, SnapshotDrag) {
        let source = AssetDragSource(item: item, picture: { nil }, editor: controller.macPolyDocument.editorState, chrome: controller.chrome) {}
        let tile = AssetDragView()
        let dragged = tile.draggingItem(for: source)
        _ = try await AssetDrag.current?.ready.value
        try await Task.sleep(for: .milliseconds(100))
        let (view, place) = try await aim(point, controller)
        guard let window = controller.window, let note = dragged.item as? NSPasteboardWriting else { throw CheckFailure(description: "No drag") }
        let drag = SnapshotDrag(items: [note], at: place, in: window)
        return (view, drag)
    }

    private static func page(_ name: String, light: Bool, page: AssetLibraryView.LibraryTab = .assets, isEmpty: Bool = false, size: NSSize = NSSize(width: 1024, height: 740), settle: Int = 2000, _ prepare: @escaping @MainActor (StudioChrome) -> Void = { _ in }) -> InterfacePicture {
        InterfacePicture(name, size: size, appearance: light ? .light : .dark, settle: settle) { controller in
            if !isEmpty { _ = try await workshop() }
            let state = controller.macPolyDocument.editorState, chrome = StudioChrome(editor: state)
            chrome.libraryPage = page
            let host = NSHostingController(rootView: StudioPanelContent(panel: .library, editor: state, chrome: chrome)
                .background(state.preferences.appearance.palette(scheme: light ? .light : .dark).sidebar))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 860, height: 600), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
        }
    }

    static var assets: [InterfacePicture] { [
        page("assets-empty", light: true, isEmpty: true), page("assets-page", light: false), page("assets-page-light", light: true),
        page("assets-page-large", light: false, size: NSSize(width: 1728, height: 1080)),
        page("assets-online", light: false, page: .online, isEmpty: true, settle: 6000),
        page("assets-models-light", light: true, page: .props, isEmpty: true, settle: 20000),
        InterfacePicture("asset-sheet", size: NSSize(width: 1280, height: 800), appearance: .light, settle: 3000) { controller in
            let state = controller.macPolyDocument.editorState
            guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }) else { return }
            state.editAsset(.object(cube.id))
        },
        InterfacePicture("asset-landing", size: NSSize(width: 1280, height: 800)) { controller in
            let shop = try await workshop(), state = controller.macPolyDocument.editorState
            guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id else { return }
            let box = state.evaluatedBounds([cube])
            let (view, moving) = try await drag(item(.object(shop.stool)), over: SIMD3(box.center.x, box.max.y, box.center.z), controller)
            _ = view.draggingEntered(moving)
        },
        InterfacePicture("assets-check", settle: 500) { try await checkAssets($0) },
        InterfacePicture("assets-poses", size: NSSize(width: 1024, height: 740), settle: 2500) { try await showPage(poseShelf($0), light: false) },
        InterfacePicture("assets-poses-light", size: NSSize(width: 1024, height: 740), appearance: .light, settle: 2500) { try await showPage(poseShelf($0), light: true) },
        InterfacePicture("assets-groups", size: NSSize(width: 1024, height: 740), settle: 2500) { try await showPage(groupShelf($0), light: false) },
        InterfacePicture("assets-groups-light", size: NSSize(width: 1024, height: 740), appearance: .light, settle: 2500) { try await showPage(groupShelf($0), light: true) },
        InterfacePicture("assets-group-check", settle: 1500) { try await checkGroup($0) },
        InterfacePicture("assets-pose-check", settle: 1500) { try await checkPose($0) },
        InterfacePicture("assets-key-check", settle: 500) { try await checkKeyOffer($0) },
        InterfacePicture("assets-pose-key", size: NSSize(width: 1024, height: 700), settle: 800) { try await offerKey($0) },
        InterfacePicture("assets-pose-key-light", size: NSSize(width: 1024, height: 700), appearance: .light, settle: 800) { try await offerKey($0) },
    ] }

    /// A character with a saved pose and a cube with geometry nodes, both marked.
    private static func poseShelf(_ controller: StudioWindowController) async throws -> DocumentEditorState {
        let (state, _) = try await rigged(controller)
        try pose(state)
        state.rig.savePose("Look Aside", editor: state)
        state.rig.resetPose(editor: state)
        let mesh = MeshHandle.cube(size: SIMD3(0.4, 0.4, 0.4)), graph = GeometryStarter.vine.graph(path: .line)
        let vine = SceneObject(name: "Vine", collectionID: state.snapshot.rootCollectionID, transform: Transform(translation: SIMD3(1.5, 0.2, 0)),
                               kind: .mesh(MeshObjectData(meshID: mesh.meshID)))
        _ = state.commit(.batch(commands: [.addObject(object: vine, mesh: mesh), .setGeometryGraph(objectID: vine.id, graph: graph)], label: "Set Up"))
        guard let saved = state.snapshot.skeletons.values.first?.rigAuthoring?.poses.first else { throw CheckFailure(description: "No saved pose") }
        for target in [AssetTarget.pose(saved.id), .nodes(graph.id)] {
            let picture = try await StudioThumbnails.shared.assetPicture(target, in: state.snapshot)
            _ = state.commit(try AssetMark.set(AssetMark(target: target), preview: picture, in: state.snapshot))
        }
        return state
    }

    /// The window of a building, a roof and a fence, kept as groups. No object uses any of them.
    private static func groupShelf(_ controller: StudioWindowController) async throws -> DocumentEditorState {
        await forgetLibraries()
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id else { throw CheckFailure(description: "No cube") }
        let building = GeometryStarter.building.graph()
        guard let window = building.groups.first?.id else { throw CheckFailure(description: "No window") }
        _ = state.commit(.setGeometryGraph(objectID: cube, graph: building))
        for id in [window, GeometryReadyGroup.roof.groupID, GeometryReadyGroup.fence.groupID] {
            let picture = try await StudioThumbnails.shared.assetPicture(.group(id), in: state.snapshot)
            try check(state.commit(try AssetMark.set(AssetMark(target: .group(id), catalog: "Houses"), preview: picture, in: state.snapshot)), "the group goes into the library")
        }
        _ = state.commit(.setGeometryGraph(objectID: cube, graph: nil))
        try check(state.snapshot.objects(usingGeometryGroup: window).isEmpty && state.snapshot.nodeGroups.count == 3, "the groups stay without users")
        return state
    }

    /// Drops a group that no object uses onto a cube, and takes a group out of the library.
    private static func checkGroup(_ controller: StudioWindowController) async throws {
        let state = try await groupShelf(controller), roof = GeometryReadyGroup.roof.groupID
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }), let entry = AssetCatalog.assets(in: state.snapshot, url: nil).first(where: { $0.target == .group(roof) }) else {
            throw CheckFailure(description: "No roof")
        }
        state.frameVisibleScene()
        try await Task.sleep(for: .milliseconds(800))
        let before = state.snapshot, (view, moving) = try await drag(LibraryItem(title: entry.name, kind: .group, origin: .asset(entry)), over: state.evaluatedBounds([cube.id]).center, controller)
        defer { moving.draggingPasteboard.releaseGlobally() }
        try check(view.draggingEntered(moving) == .copy && view.performDragOperation(moving), "the cube takes the group")
        AssetDrag.current = nil
        for _ in 0..<200 where state.snapshot.revision == before.revision { try await Task.sleep(for: .milliseconds(50)) }
        guard let group = state.snapshot.objects[cube.id]?.kind.meshData?.geometryGraph?.group(roof) else { throw CheckFailure(description: "No roof on the cube: \(state.statusBannerMessage ?? "no message")") }
        try check(state.snapshot.standing(of: group) == .shared, "it is the version of the library")
        try await nextEvent()
        state.unmarkAsset(.group(GeometryReadyGroup.fence.groupID))
        try check(state.statusBannerMessage?.contains("the group is gone") == true, "a group without users says that it is gone")
        try await nextEvent()
        state.performUndo()
        try await Task.sleep(for: .milliseconds(500))
        try check(state.snapshot.nodeGroups.count == 3, "undo brings it back")
        print("GROUP CHECKS PASSED")
    }

    /// Drops the saved pose on a character whose bones have keys. The canvas then asks about a key.
    private static func offerKey(_ controller: StudioWindowController) async throws {
        let state = try await poseShelf(controller)
        guard let rig = state.snapshot.skeletons.values.first, let entry = AssetCatalog.assets(in: state.snapshot, url: nil).first(where: { $0.target.kind == .pose }) else {
            throw CheckFailure(description: "No pose")
        }
        let clip = AnimationClip(name: "Still", tracks: rig.joints.map {
            AnimationTrack(target: .jointRotation(rig.id, $0.id), keyframes: [Keyframe(tick: 0, value: .quat($0.restLocalTransform.rotation))])
        })
        var settings = state.snapshot.renderSettings
        settings.activeClipID = clip.id
        try check(state.commit(.batch(commands: [.createClip(clip: clip), .updateRenderSettings(settings)], label: "Set Up")), "the character gets keys")
        state.autoKeyEnabled = false
        state.frameVisibleScene()
        try await Task.sleep(for: .milliseconds(800))
        let before = state.snapshot.revision
        let (view, moving) = try await drag(LibraryItem(title: entry.name, kind: .pose, origin: .asset(entry)), over: SIMD3(0, 1.2, 0.1), controller)
        defer { moving.draggingPasteboard.releaseGlobally() }
        try check(view.draggingEntered(moving) == .copy && view.performDragOperation(moving), "the canvas takes the pose")
        AssetDrag.current = nil
        for _ in 0..<100 where state.rig.keyOffer == nil { try await Task.sleep(for: .milliseconds(50)) }
        try check(state.rig.keyOffer?.place != nil, "the canvas offers a key where the pose was dropped: \(state.statusBannerMessage ?? "no message")")
        try check(state.snapshot.revision == before, "nothing changes before the answer")
    }

    /// The undo manager gathers the changes of one event, as those of a click. This ends the event.
    private static func nextEvent() async throws {
        if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
        try await Task.sleep(for: .milliseconds(500))
    }

    /// A yes puts the pose into the clip as one undo step. Any other edit takes the offer back.
    private static func checkKeyOffer(_ controller: StudioWindowController) async throws {
        try await offerKey(controller)
        try await nextEvent()
        let state = controller.macPolyDocument.editorState, start = state.snapshot
        guard let rig = start.skeletons.values.first, let saved = rig.rigAuthoring?.poses.first, let clip = state.activeClip, let offer = state.rig.keyOffer else {
            throw CheckFailure(description: "No offer")
        }
        let area = CGSize(width: 440, height: 312), half = PoseKeyOffer.size
        for place in [CGPoint(x: 0, y: 0), CGPoint(x: 440, y: 312), nil] {
            let middle = PoseKeyOffer(title: offer.title, pose: offer.pose, names: offer.names, skeleton: offer.skeleton, place: place, revision: 0).center(in: area)
            try check(CGRect(origin: .zero, size: area).contains(CGRect(x: middle.x - half.width / 2, y: middle.y - half.height / 2, width: half.width, height: half.height)),
                      "the card stays inside a small canvas")
        }
        state.rig.acceptKeyOffer(editor: state)
        try check(state.rig.keyOffer == nil && state.snapshot.revision == start.revision + 1, "one edit: \(state.statusBannerMessage ?? "no message")")
        try check(!state.autoKeyEnabled, "Auto Key stays off")
        try check(state.snapshot.skeletons[rig.id]?.poseOverrides == rig.poseOverrides, "the pose without a clip stays")
        try await Task.sleep(for: .milliseconds(500))
        let wanted = try rig.pasting(saved).bones, tick = clip.tick(atFrame: state.currentFrame)
        for (bone, there) in wanted where there.rotation.angularDistanceRadians(to: rig.joints.first { $0.id == bone }!.restLocalTransform.rotation) > 1e-4 {
            let key = state.snapshot.clips[clip.id]?.tracks.first { $0.target == .jointRotation(rig.id, bone) }?.keyframes.first { $0.tick == tick }
            guard case .quat(let turn)? = key?.value else { throw CheckFailure(description: "A posed bone has no key") }
            try check(turn.angularDistanceRadians(to: there.rotation) < 1e-6, "the key holds the pose")
        }
        try await nextEvent()
        state.performUndo()
        try await Task.sleep(for: .milliseconds(500))
        try check(state.snapshot.semanticHash() == start.semanticHash(), "one undo step takes the keys out")
        print("KEY OFFER CHECKS PASSED")
    }

    @discardableResult
    private static func showPage(_ state: DocumentEditorState, light: Bool) -> NSWindow {
        let chrome = StudioChrome(editor: state)
        chrome.libraryPage = .assets
        let host = NSHostingController(rootView: StudioPanelContent(panel: .library, editor: state, chrome: chrome)
            .background(state.preferences.appearance.palette(scheme: light ? .light : .dark).sidebar))
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
        window.setFrame(NSRect(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20, width: 860, height: 600), display: true)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        return window
    }

    /// Drags a saved pose onto the character and geometry nodes onto another object.
    private static func checkPose(_ controller: StudioWindowController) async throws {
        await forgetLibraries()
        let state = try await poseShelf(controller)
        func own(_ kind: AssetTarget.Kind) throws -> LibraryItem {
            guard let entry = AssetCatalog.assets(in: state.snapshot, url: nil).first(where: { $0.target.kind == kind }) else { throw CheckFailure(description: "No \(kind)") }
            return LibraryItem(title: entry.name, kind: kind, origin: .asset(entry))
        }
        func drop(_ item: LibraryItem, on point: SIMD3<Double>) async throws {
            let before = state.snapshot.revision, (view, moving) = try await drag(item, over: point, controller)
            defer { moving.draggingPasteboard.releaseGlobally() }
            try check(view.draggingEntered(moving) == .copy, "the canvas accepts “\(item.title)”")
            try check(view.performDragOperation(moving), "and takes it")
            AssetDrag.current = nil
            for _ in 0..<200 where state.snapshot.revision == before { try await Task.sleep(for: .milliseconds(50)) }
            try await Task.sleep(for: .milliseconds(500))
        }
        guard let rig = state.snapshot.skeletons.values.first, let body = state.snapshot.objects.values.first(where: { $0.name == "Body" }),
              let vine = state.snapshot.objects.values.first(where: { $0.name == "Vine" }) else { throw CheckFailure(description: "No character") }
        let plain = SceneObject(name: "Plain", collectionID: body.collectionID, transform: Transform(translation: SIMD3(-1.4, 0.8, 0)), kind: .mesh(MeshObjectData(meshID: vine.kind.meshData!.meshID)))
        _ = state.commit(.addObject(object: plain, mesh: nil))
        state.frameVisibleScene()
        try await Task.sleep(for: .milliseconds(800))
        // Bones without an override are at rest, so the pose is compared bone by bone.
        func far(_ scene: DocumentSnapshot) -> Int {
            guard let now = scene.skeletons[rig.id], let saved = now.rigAuthoring?.poses.first, let wanted = try? now.pasting(saved).bones else { return -1 }
            return now.joints.filter { bone in
                guard let there = wanted[bone.id] else { return false }
                return (now.poseOverrides[bone.id] ?? bone.restLocalTransform).rotation.angularDistanceRadians(to: there.rotation) > 1e-4
            }.count
        }
        try check(far(state.snapshot) > 0, "the character starts at rest")
        try await drop(own(.pose), on: SIMD3(0, 1.2, 0.1))
        try check(far(state.snapshot) == 0, "the character took the pose")
        try await drop(own(.nodes), on: SIMD3(-1.4, 0.8, 0.2))
        try check(state.snapshot.objects[plain.id]?.kind.meshData?.geometryGraph?.name == vine.kind.meshData?.geometryGraph?.name, "the plain cube got the nodes")
        // Every tile can be reached and pressed without a mouse.
        let page = showPage(state, light: false)
        defer { page.close() }
        try await Task.sleep(for: .milliseconds(1500))
        func tiles(in view: NSView) -> [AssetDragView] { (view as? AssetDragView).map { [$0] } ?? view.subviews.flatMap(tiles) }
        let shown = page.contentView.map(tiles) ?? []
        try check(shown.count == 2, "the page shows both assets, not \(shown.count)")
        for tile in shown {
            let middle = page.convertPoint(toScreen: tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil))
            try check(page.accessibilityHitTest(middle) as? NSView === tile, "“\(tile.accessibilityLabel() ?? "")” is what VoiceOver finds there")
        }
        try check(Set(shown.compactMap { $0.accessibilityLabel() }) == ["Look Aside, pose", "\(vine.kind.meshData?.geometryGraph?.name ?? ""), geometry nodes"], "the tiles say what they are")
        print("POSE CHECKS PASSED")
    }

    private static func checkAssets(_ controller: StudioWindowController) async throws {
        let shop = try await workshop(), state = controller.macPolyDocument.editorState
        defer { try? FileManager.default.removeItem(at: shop.folder) }
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil })?.id else { throw CheckFailure(description: "No cube") }
        let start = state.snapshot, box = state.evaluatedBounds([cube])
        func settled() async throws {
            for _ in 0..<100 where state.snapshot.revision == start.revision || state.selection.activeObjectID == nil { try await Task.sleep(for: .milliseconds(50)) }
            // The undo manager gathers the changes of one event.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(500))
        }
        func drop(_ item: LibraryItem, on point: SIMD3<Double>) async throws -> ObjectID {
            let before = state.snapshot.revision
            let (view, moving) = try await drag(item, over: point, controller)
            defer { moving.draggingPasteboard.releaseGlobally() }
            try check(view.draggingEntered(moving) == .copy, "the canvas accepts “\(item.title)”")
            try check(view.subviews.contains { $0 is AssetLandingView }, "and shows where it lands")
            try check(view.performDragOperation(moving), "and takes it")
            AssetDrag.current = nil
            try check(!view.subviews.contains { $0 is AssetLandingView }, "the landing mark goes away")
            for _ in 0..<200 where state.snapshot.revision == before { try await Task.sleep(for: .milliseconds(50)) }
            try await settled()
            guard let id = state.selection.activeObjectID else { throw CheckFailure(description: "Nothing is selected after the drop") }
            return id
        }
        func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ what: String) throws { try check(simd_distance(a, b) < 0.02, "\(what): \(a), not \(b)") }

        // A model stands on the surface it was dropped on, in one undo step.
        let top = SIMD3(box.center.x, box.max.y, box.center.z)
        let stool = try await drop(item(.object(shop.stool)), on: top)
        let standing = state.evaluatedBounds([stool])
        try check(state.snapshot.objects[stool]?.name == "Stool", "the stool arrived")
        try near(SIMD3(standing.center.x, standing.min.y, standing.center.z), top, "it stands on the cube")
        try near(standing.extents, SIMD3(1, 2, 1), "upright and as large as it was made")
        state.performUndo()
        try await settled()
        try check(state.snapshot.semanticHash() == start.semanticHash(), "one undo step takes it out")

        // On a side it lies along the surface.
        let camera = state.currentPacket!.activeCamera.position - box.center
        let side: SIMD3<Double> = abs(camera.x) > abs(camera.z) ? SIMD3(camera.x > 0 ? 1 : -1, 0, 0) : SIMD3(0, 0, camera.z > 0 ? 1 : -1)
        let leaning = state.evaluatedBounds([try await drop(item(.object(shop.stool)), on: box.center + side * box.extents / 2)])
        try near(leaning.extents, SIMD3(1, 1, 1) + abs(side), "it points away from the side")

        // A material goes on the mesh under the pointer, and nowhere else.
        let away = try await drag(item(.material(shop.paint)), over: SIMD3(box.max.x + 40, 0, box.max.z + 40), controller)
        try check(away.0.draggingEntered(away.1) == [], "a material needs a mesh under it")
        away.0.draggingExited(away.1)
        _ = try await drop(item(.material(shop.paint)), on: top)
        func paint(_ scene: DocumentSnapshot) -> String? {
            scene.objects[cube]?.kind.meshData?.materialSlots.first.flatMap { $0 }.flatMap { scene.materials[$0]?.name }
        }
        try check(paint(state.snapshot) == "Red Paint", "the cube is painted")

        // MacPoly's own models land the same way.
        let spring = try await drop(LibraryItem(title: "Helix Spring", kind: .object, origin: .builtIn { $0.addHelixSpring() }), on: top)
        try check(abs(state.evaluatedBounds([spring]).min.y - top.y) < 0.02, "a built-in model stands on the cube")

        // Linked too. Then the project is saved, its library deleted, and it opens as it was.
        let method = AssetShelf.shared.method
        AssetShelf.shared.method = .link
        defer { AssetShelf.shared.method = method }
        // The same model from a temporary download must survive cache cleanup even in Link mode.
        guard case .asset(let copy) = try item(.object(shop.stool)).origin else { throw CheckFailure(description: "No stool") }
        let downloaded = LibraryItem(title: copy.name, kind: copy.target.kind, origin: .downloaded(copy))
        // Built-in materials stay in the shelf when this test library is removed.
        let otherEntries = Set(AssetShelf.shared.entries.filter { $0.projectID != copy.projectID }.map(\.id))
        let beforeDownload = state.snapshot.semanticHash()
        let local = try await drop(downloaded, on: SIMD3(box.max.x + 1.5, 0, box.max.z + 1.5))
        try check(state.snapshot.libraryLinks.isEmpty && abs(state.evaluatedBounds([local]).min.y) < 0.02, "the downloaded model stands without a cache link")
        state.performUndo()
        try await settled()
        try check(state.snapshot.semanticHash() == beforeDownload, "one undo step takes out the downloaded model")
        let linked = try await drop(item(.object(shop.stool)), on: SIMD3(box.max.x + 1.5, 0, box.max.z + 1.5))
        try check(state.snapshot.libraryLinks.count == 1 && abs(state.evaluatedBounds([linked]).min.y) < 0.02, "a linked one stands on the ground")
        let file = shop.folder.appending(path: "Room.macpoly"), saved = state.snapshot
        try await controller.macPolyDocument.save(to: file, ofType: MacPolyDocument.sceneTypeIdentifier, for: .saveAsOperation)
        try FileManager.default.removeItem(at: shop.project)
        let again = MacPolyDocument(template: .defaultScene)
        try again.read(from: file, ofType: MacPolyDocument.sceneTypeIdentifier)
        try check(again.editorState.snapshot.semanticHash() == saved.semanticHash(), "it opens without the library as it was saved")
        try check(again.editorState.snapshot.objects.count == start.objects.count + 3 && paint(again.editorState.snapshot) == "Red Paint", "with everything that was dropped")
        await AssetShelf.shared.refresh().value
        try check(Set(AssetShelf.shared.entries.map(\.id)) == otherEntries, "only the deleted library disappeared")
        print("ASSET CHECKS PASSED")
    }
}
#endif
