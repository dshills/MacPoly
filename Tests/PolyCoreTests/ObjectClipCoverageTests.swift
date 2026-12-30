import XCTest
@testable import PolyCore

/// Copy and paste must not lose what a project stores about an object.
///
/// A new stored property of a project, an object or a mesh fails here until it is named. If it belongs to objects, carry it in `ObjectClip`
/// (both in `copyObjects` and in `paste`), check that in `ObjectClipTests`, and add it to `carried`. Otherwise say in `left` why it stays behind.
final class ObjectClipCoverageTests: XCTestCase {
    private let carried: Set = ["objects", "objectOrder", "meshes", "meshNames", "sculpts", "geometrySources", "materials", "paintStacks", "images", "skeletons",
                                "grooms", "clips", "propertyAnimation", "physics", "volumeBakes", "meshCaches", "shatterGroups"]
    private let left = [
        "packageURL": "The location of the open project.",
        "documentID": "Names the project it came from.", "generation": "Counts states of the project.", "revision": "Counts states of the project.",
        "name": "The project's own.", "displayUnit": "The project's own. Lengths are stored in meters.",
        "rootCollectionID": "A copy goes into a collection of its new project.", "collections": "A copy goes into a collection of its new project.",
        "sceneLayout": "Scenes and view layers belong to the project.", "libraryLinks": "A copy is no longer linked.",
        "cadBinding": "The project owns the assembly link. Copies keep independent geometry and materials.",
        "textBlocks": "Notes of the project.", "referencePictures": "Pictures beside the scene, not part of an object.",
        "palettes": "The project's own. A copy keeps its colors and no longer follows a palette.",
        "keySets": "The project's own. A set names values of certain objects, and a copy does not join it.",
        "nodeGroups": "Groups the project offers in its library. An object's own nodes carry every group they use.",
        "assets": "Marks what the project offers to others. A copy is not offered twice.", "drawing": "Drawings lie beside the objects.",
        "shaderAOVs": "Passes of the render settings.", "filmColor": "The look of the whole picture.", "calibratedLighting": "Light units of the project.",
        "realisticSurfaces": "How the whole project draws final pictures.",
        "compositeGraph": "Works on the whole picture.", "tracking": "Belongs to a filmed clip.",
        "meshMotions": "A solved run of the whole scene. Physics settings come along and can be run again.",
        "environment": "Light of the whole scene.", "renderSettings": "Settings of the whole picture. Paste only chooses a clip when there is none.",
        "sequenceTimeline": "The cut of the project.", "unknownOptionalJSON": "Nobody here knows what it belongs to.",
        "isReadOnly": "State of the open project.", "repairIssues": "State of the open project.", "isolatedObjectIDs": "What the person looks at now."
    ]

    func testEveryStoredPartOfAProjectIsCopiedOrLeftOnPurpose() {
        let stored = Set(Mirror(reflecting: DocumentSnapshot.makeEmpty()).children.compactMap(\.label))
        XCTAssertGreaterThan(stored.count, 30)
        XCTAssertEqual(stored.subtracting(carried).subtracting(left.keys).sorted(), [],
                       "New in DocumentSnapshot. If it is stored for each object, copy and paste loses it: carry it in ObjectClip.swift. Then name it in this test.")
        XCTAssertEqual(carried.union(left.keys).subtracting(stored).sorted(), [], "No longer in DocumentSnapshot. Remove it from this test.")
        XCTAssertEqual(carried.intersection(left.keys).sorted(), [])
    }

    func testOmittedAnimatedAncestorAboveAnUnkeyedRootIsRefused() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let parent = SceneObject(name: "Parent", collectionID: doc.rootCollectionID, transform: .init(translation: [10, 0, 0]), kind: .empty)
        let middle = SceneObject(name: "Middle", collectionID: doc.rootCollectionID, parentID: parent.id, kind: .empty)
        let leaf = SceneObject(name: "Leaf", collectionID: doc.rootCollectionID, parentID: middle.id, kind: .empty)
        for object in [parent, middle, leaf] {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        func track(_ id: ObjectID, _ start: Double, _ end: Double) -> AnimationTrack {
            .init(target: .objectTranslation(id), keyframes: [
                .init(tick: 0, value: .vec3([start, 0, 0])), .init(tick: 480, value: .vec3([end, 0, 0]))])
        }
        let take = AnimationClip(name: "Move", tracks: [track(parent.id, 10, 20), track(leaf.id, 0, 2)])
        doc.clips[take.id] = take
        let other = DocumentSnapshot.makeEmpty()
        let subtree = try doc.copyObjects([middle.id])
        XCTAssertThrowsError(try other.paste(subtree))
        XCTAssertNoThrow(try doc.paste(subtree))
        XCTAssertNoThrow(try other.paste(doc.copyObjects([parent.id])))
        doc.clips[take.id]?.tracks[0].keyframes.removeLast()
        XCTAssertNoThrow(try other.paste(doc.copyObjects([middle.id])), "A single rest key is stationary")
        doc.clips[take.id]?.tracks.removeFirst()
        let rest = PropertyCurve(clipID: take.id, target: .init(parent.id.rawValue, .locationX), keys: [.init(tick: 0, value: .scalar(10))])
        doc.propertyAnimation = .init(curves: [rest])
        XCTAssertNoThrow(try other.paste(doc.copyObjects([middle.id])), "The same rest key on a property is also stationary")
        doc.propertyAnimation?.curves[0].keys.append(.init(tick: 480, value: .scalar(20)))
        XCTAssertThrowsError(try other.paste(doc.copyObjects([middle.id])))
    }

    func testPasteRefusesChangingADrivenAxisButAllowsAnIndependentMove() throws {
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let driver = PropertyDriver(target: .init(box.rawValue, .locationX), expression: "1 + time")
        doc.propertyAnimation = PropertyAnimation(drivers: [driver])
        try doc.validateLibraryClosure()
        let copy = try doc.copyObjects([box])
        XCTAssertThrowsError(try doc.paste(copy, offset: [0.5, 0, 0]))
        XCTAssertNoThrow(try doc.paste(copy, offset: [0, 0, 1]))
        XCTAssertNoThrow(try doc.paste(copy))
    }

    func testPasteRefusesASecondShiftInRelativeActionLayers() throws {
        for scalar in [false, true] {
            var doc = DocumentSnapshot.makeDefault()
            let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
            var take = AnimationClip(name: "Relative Move")
            if scalar {
                let curve = PropertyCurve(clipID: take.id, target: .init(box.rawValue, .locationX), keys: [.init(tick: 0, value: .scalar(2))])
                doc.propertyAnimation = .init(curves: [curve])
            } else {
                take.tracks = [.init(target: .objectTranslation(box), keyframes: [.init(tick: 0, value: .vec3([2, 0, 0]))])]
            }
            for mix in [ActionMix.add, .subtract, .multiply, .replace] {
                let strip = ActionStrip(clip: take, mix: mix)
                take.action = .init(layers: [.init(name: "Layer", strips: [strip])])
                doc.clips[take.id] = take
                let copy = try doc.copyObjects([box])
                XCTAssertNoThrow(try doc.paste(copy))
                if mix == .replace {
                    XCTAssertNoThrow(try doc.paste(copy, offset: [0.5, 0, 0]))
                } else {
                    XCTAssertThrowsError(try doc.paste(copy, offset: [0.5, 0, 0]))
                }
            }
        }
    }

    /// `paste` rebuilds a few fields of an object. All others come along with the whole value.
    func testAPastedObjectDiffersOnlyInItsPlaceInTheProject() throws {
        var document = DocumentSnapshot.makeEmpty()
        let id = ObjectID()
        var object = SceneObject(id: id, name: "Plume", collectionID: document.rootCollectionID, viewportVisible: false, renderVisible: false, kind: .empty,
                                 constraints: [ObjectConstraint(name: "Limit", kind: .limitLocation(min: [0, 0, 0], max: [1, 1, 1]))])
        object.volume = SceneVolume(kind: .fog)
        document.objects[id] = object
        document.objectOrder = [id]
        document.collections[document.rootCollectionID]?.objectIDs = [id]
        let paste = try document.paste(document.copyObjects([id]))
        let after = try DocumentReducer.apply(command: paste.command, to: document, selection: SelectionState()).get().snapshot
        let copy = try XCTUnwrap(paste.objects.first.flatMap { after.objects[$0] })
        func fields(_ object: SceneObject) throws -> [String: ValueTree] {
            guard case .fields(let all) = try ValueTree(object) else { return [:] }
            return all
        }
        let old = try fields(object), new = try fields(copy)
        XCTAssertEqual(Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.subtracting(["id", "name", "childOrder"]).sorted(), [])
    }
}
