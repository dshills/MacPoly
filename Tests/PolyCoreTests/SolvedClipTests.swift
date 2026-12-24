import PolyCore
import XCTest

/// ANIM-09. What physics solved is read-only, its source and copies are not, and markers belong to both.
final class SolvedClipTests: XCTestCase {
    private struct Scene {
        var doc = DocumentSnapshot.makeDefault()
        let box: ObjectID, camera: ObjectID, source: ClipID
        var solved = ClipID()

        init(hasSource: Bool = true, layered: Bool = false) throws {
            box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
            camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }).id
            let walk = AnimationClip(name: "Walk", tracks: [Self.track(box, 1)],
                                     action: ActionSettings(markers: [ActionMarker(name: "Start", tick: 0)]))
            source = walk.id
            try apply(.createClip(clip: walk))
            var result = AnimationClip(name: "Physics", tracks: [Self.track(box, 5)], action: ActionSettings(markers: walk.action!.markers))
            if layered {
                let own = ActionStrip(clip: result, start: 0, end: result.endTick)
                result.action?.layers = [ActionLayer(name: "Walk", strips: [ActionStrip(clip: walk, start: 0, end: walk.endTick)]),
                                         ActionLayer(name: "Physics", strips: [own])]
            }
            solved = result.id
            try apply(.setPhysicsResult(PhysicsBake(clip: result, sourceClipID: hasSource ? walk.id : nil, inputs: "x")))
        }

        static func track(_ id: ObjectID, _ x: Double) -> AnimationTrack {
            .init(target: .objectTranslation(id), keyframes: [.init(tick: 0, value: .vec3(.zero)), .init(tick: TimeClock.ticksPerSecond, value: .vec3([x, 0, 0]))])
        }

        mutating func apply(_ command: DocumentCommand) throws {
            doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
        }

        func refuses(_ command: DocumentCommand, line: UInt = #line) {
            XCTAssertThrowsError(try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get(), line: line) {
                XCTAssertTrue($0.localizedDescription.contains("a new run replaces it"), $0.localizedDescription, line: line)
            }
        }
    }

    func testKeysAndStripsOfASolvedClipAreRefusedWithTheRemedy() throws {
        let scene = try Scene(layered: true), track = scene.doc.clips[scene.solved]!.tracks[0]
        let reason = try XCTUnwrap(scene.doc.keyEditRefusal(clipID: scene.solved))
        XCTAssertTrue(reason.contains("Edit its source ‘Walk’, or make an editable copy."), reason)
        let refs: Set = [KeyRef(curve: .track(track.id), key: track.keyframes[0].id)]
        scene.refuses(.editCurves(clipID: scene.solved, edit: .delete(refs)))
        scene.refuses(.editCurves(clipID: scene.solved, edit: .move(refs, ticks: 5, value: 0, axes: [])))
        scene.refuses(.insertKeyframe(clipID: scene.solved, target: track.target, keyframe: .init(tick: 9, value: .vec3(.one)), replaceExisting: true))
        scene.refuses(.setTrackExtrapolation(clipID: scene.solved, trackID: track.id, extrapolation: .cycle))
        scene.refuses(.setAction(clipID: scene.solved, settings: nil))
        let strip = scene.doc.clips[scene.solved]!.action!.layers[0].strips[0].id
        XCTAssertThrowsError(try scene.doc.command(for: .delete([strip]), clipID: scene.solved))
        let place = AnimatedPath(scene.box.rawValue, .locationX)
        let curve = PropertyCurve(clipID: scene.solved, target: place, keys: [.init(tick: 0, value: .scalar(1))])
        scene.refuses(.setPropertyAnimation(PropertyAnimation(curves: [curve])))

        // The source and every other clip stay as free as before.
        XCTAssertNil(scene.doc.keyEditRefusal(clipID: scene.source))
        var free = scene
        try free.apply(.setAction(clipID: scene.source, settings: ActionSettings(markers: [ActionMarker(name: "Start", tick: 0)])))
        try free.apply(.setPropertyAnimation(PropertyAnimation(curves: [PropertyCurve(clipID: scene.source, target: place, keys: curve.keys)])))
        try free.apply(.setPhysicsResult(nil))
        XCTAssertNil(free.doc.keyEditRefusal(clipID: scene.solved))
    }

    func testWithoutASourceOnlyTheCopyIsOffered() throws {
        let scene = try Scene(hasSource: false)
        XCTAssertNil(scene.doc.sourceClip(ofSolved: scene.solved))
        XCTAssertTrue(try XCTUnwrap(scene.doc.keyEditRefusal(clipID: scene.solved)).contains("Make an editable copy to change it."))
        XCTAssertEqual(scene.doc.clipsSharingMarkers(with: scene.solved), [scene.solved])
    }

    func testMarkersOfTheResultAndItsSourceStayTheSame() throws {
        var scene = try Scene()
        let cut = [ActionMarker(name: "Cut", tick: 480, camera: scene.camera)]
        try scene.apply(.setMarkers(clipID: scene.solved, markers: cut))
        XCTAssertEqual(scene.doc.clips[scene.source]?.action?.markers, cut)
        XCTAssertEqual(scene.doc.clips[scene.solved]?.action?.markers, cut)
        try scene.apply(.setMarkers(clipID: scene.source, markers: []))
        XCTAssertNil(scene.doc.clips[scene.solved]?.action)
        XCTAssertNil(scene.doc.clips[scene.source]?.action)
        // The other way to store markers keeps both together too.
        try scene.apply(.setAction(clipID: scene.solved, settings: ActionSettings(markers: cut)))
        XCTAssertEqual(scene.doc.clips[scene.source]?.action?.markers, cut)
        try scene.apply(.setAction(clipID: scene.source, settings: nil))
        XCTAssertNil(scene.doc.clips[scene.solved]?.action)
        scene.doc.isReadOnly = true
        XCTAssertNotNil(scene.doc.markerEditRefusal)
    }

    func testAnEditableCopyPlaysItsOwnKeysAndIsOneStep() throws {
        for layered in [false, true] {
            var scene = try Scene(layered: layered)
            let original = scene.doc.clips[scene.solved]!, copy = try scene.doc.editableCopyCommand(of: scene.solved)
            try scene.apply(copy.command)
            let clip = try XCTUnwrap(scene.doc.clips[copy.clip.id])
            XCTAssertEqual(clip.name, "Physics Copy")
            XCTAssertEqual(scene.doc.renderSettings.activeClipID, clip.id)
            XCTAssertEqual(scene.doc.clips[scene.solved], original)
            XCTAssertNil(scene.doc.keyEditRefusal(clipID: clip.id))
            if layered { XCTAssertEqual(clip.action?.layers.flatMap(\.strips).map(\.clipID), [scene.source, clip.id]) }
            let track = clip.tracks[0], ref = KeyRef(curve: .track(track.id), key: track.keyframes[1].id)
            try scene.apply(.editCurves(clipID: clip.id, edit: .delete([ref])))
            XCTAssertEqual(scene.doc.clips[clip.id]?.tracks[0].keyframes.count, 1)
            XCTAssertEqual(scene.doc.clips[scene.solved], original)
            // The copy outlives the result.
            try scene.apply(.setPhysicsResult(nil))
            XCTAssertNoThrow(try scene.doc.validateActions())
            XCTAssertNotNil(scene.doc.clips[clip.id])
            XCTAssertEqual(try scene.doc.editableCopy(of: clip.id).name, "Physics Copy Copy")
        }
        XCTAssertThrowsError(try Scene().doc.editableCopy(of: ClipID()))
    }

    /// Files from before results became read-only can hold property curves on them.
    func testAnEditableCopyTakesPropertyCurvesAlong() throws {
        var scene = try Scene()
        let place = AnimatedPath(scene.box.rawValue, .locationY), keys = [Keyframe(tick: 0, value: .scalar(1)), Keyframe(tick: 90, value: .scalar(3))]
        scene.doc.propertyAnimation = PropertyAnimation(curves: [PropertyCurve(clipID: scene.solved, target: place, keys: keys, extrapolation: .cycle)])
        let copy = try scene.doc.editableCopyCommand(of: scene.solved)
        try scene.apply(copy.command)
        let curves = try XCTUnwrap(scene.doc.propertyAnimation?.curves)
        XCTAssertEqual(curves.map(\.clipID), [scene.solved, copy.clip.id])
        XCTAssertEqual(Set(curves.map(\.id)).count, 2)
        XCTAssertEqual(curves[1].keys, keys)
        XCTAssertEqual(curves[1].extrapolation, .cycle)
        // Moving a curve of the result to another clip would change the result too.
        scene.refuses(.setPropertyAnimation(PropertyAnimation(curves: [PropertyCurve(id: curves[0].id, clipID: scene.source, target: place, keys: keys)])))
        try scene.apply(.setPropertyAnimation(nil))
    }
}
