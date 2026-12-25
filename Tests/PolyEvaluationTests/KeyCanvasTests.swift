import AppKit
@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// The document as the key editors see it, without the app.
@MainActor
final class KeyHost: KeyEditHost {
    let history: TransactionHistory
    var messages: [String] = []
    init(_ scene: DocumentSnapshot) { history = TransactionHistory(initialSnapshot: scene) }

    var keyScene: DocumentSnapshot { history.effectiveSnapshot }
    func beginKeyEdit(_ label: String) -> Bool {
        if case .failure(let error) = history.beginPreview(label: label) { messages.append(error.localizedDescription); return false }
        return true
    }
    func previewKeys(_ command: DocumentCommand) -> Result<DocumentSnapshot, PolyCoreError> { history.updatePreview(command: command).map(\.snapshot) }
    func resetKeyEdit(_ label: String) { history.cancelPreview(); _ = history.beginPreview(label: label) }
    func endKeyEdit() -> Bool {
        if history.commitPreview().isCommitted { return true }
        history.cancelPreview()
        return false
    }
    func cancelKeyEdit() { history.cancelPreview() }
    func commitKeys(_ command: DocumentCommand) -> Bool {
        let result = history.commit(command: command)
        if case .failed(let error) = result { messages.append(error.localizedDescription) }
        return result.isCommitted
    }
    func refuseKeyEdit(_ message: String) { messages.append(message) }
}

@MainActor
final class KeyCanvasTests: XCTestCase {
    private struct Setup {
        var scene = DocumentSnapshot.makeDefault()
        let clip = ClipID(), box: ObjectID, light: ObjectID, camera: ObjectID, other = ObjectID()
        let rig = SkeletonID(), jaw = JointID(), arm = JointID(), roughness: TrackID

        static func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }
        static func keys(_ values: [KeyframeValue]) -> [Keyframe] {
            values.enumerated().map { Keyframe(tick: tick($0.offset * 10), value: $0.element) }
        }

        init() throws {
            box = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
            light = try XCTUnwrap(scene.objects.values.first { if case .light = $0.kind { true } else { false } }).id
            camera = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }).id
            let material = MaterialResource()
            scene.materials[material.id] = material
            scene.skeletons[rig] = SkeletonResource(id: rig, name: "Rig", joints: [JointNode(id: jaw, name: "Jaw"), JointNode(id: arm, name: "Arm")])
            let source = scene.objects[box]!
            scene.objects[other] = SceneObject(id: other, name: "Other", collectionID: source.collectionID, kind: source.kind)
            scene.objectOrder.append(other)
            let turn = Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 40)
            let moves: [KeyframeValue] = [.vec3([0, 0, 0]), .vec3([2, 1, 0]), .vec3([4, 2, 1])]
            let turns: [KeyframeValue] = [.quat(.identity), .quat(turn), .quat(turn * turn)]
            scene.clips[clip] = AnimationClip(id: clip, name: "Shot", fps: 24, startFrame: 0, endFrame: 47, tracks: [
                .init(target: .objectTranslation(box), keyframes: Self.keys(moves)),
                .init(target: .objectRotation(box), keyframes: Self.keys(turns)),
                .init(target: .objectScale(box), keyframes: Self.keys([.vec3(.one), .vec3([2, 2, 2]), .vec3(.one)])),
                .init(target: .lightIntensity(light), keyframes: Self.keys([.scalar(1), .scalar(3)])),
                .init(target: .jointRotation(rig, jaw), keyframes: Self.keys(turns)),
                .init(target: .jointRotation(rig, arm), keyframes: Self.keys(turns))
            ])
            scene.renderSettings.activeClipID = clip
            let curve = PropertyCurve(clipID: clip, target: .init(material.id.rawValue, .roughness), keys: Self.keys([.scalar(0.2), .scalar(0.8)]))
            roughness = curve.id
            scene.propertyAnimation = PropertyAnimation(curves: [curve])
        }
    }

    private struct Stage {
        let host: KeyHost, session: KeyEditSession, setup: Setup

        @MainActor init(_ setup: Setup, tab: TimelineViewState.Tab = .keys, _ change: (inout DocumentSnapshot) -> Void = { _ in }) {
            self.setup = setup
            var scene = setup.scene
            change(&scene)
            host = KeyHost(scene)
            session = KeyEditSession()
            session.timeline.tab = tab
            session.timeline.layout(width: 810, clip: setup.clip, frames: scene.shownFrames)
            session.resize(CGSize(width: 1000, height: 400))
            session.sync(scene, clipID: setup.clip)
        }

        @MainActor func curve(_ target: TrackTarget) throws -> AnimationCurve { try XCTUnwrap(session.curves.first { $0.target == .track(target) }) }
        @MainActor func ref(_ target: TrackTarget, _ k: Int) throws -> KeyRef { let c = try curve(target); return KeyRef(curve: c.id, key: c.keys[k].id) }
        @MainActor func row(_ target: TrackTarget) throws -> Int { let id = try curve(target).id; return try XCTUnwrap(session.rows.firstIndex { $0.id == .curve(id) }) }

        /// Where a key is drawn in the keys tab.
        @MainActor func place(_ target: TrackTarget, _ frame: Int) throws -> CGPoint {
            CGPoint(x: session.x(Setup.tick(frame)), y: session.rowTop(try row(target)) + KeyEditSession.rowHeight / 2)
        }
        /// Where a key is drawn in the curve editor.
        @MainActor func point(_ target: TrackTarget, _ k: Int, axis: Int = 0) throws -> CGPoint {
            let curve = try curve(target), i = session.indices[curve.id]!
            return CGPoint(x: session.x(curve.keys[k].tick), y: session.y(session.plot(i).shown(k, axis)))
        }
        @MainActor func frames(_ target: TrackTarget) throws -> [Double] { try curve(target).keys.map { host.keyScene.clips[setup.clip]!.frame(atTick: $0.tick) } }
        /// Points for a number of frames.
        @MainActor var frame: CGFloat { CGFloat(1 / session.timeline.axis.framesPerPoint) }

        @MainActor func click(_ p: CGPoint, _ mods: PointerModifiers = []) {
            session.pointerDown(p, mods, host: host)
            session.pointerUp(host: host)
        }
        @MainActor func drag(_ from: CGPoint, by d: CGPoint, _ mods: PointerModifiers = [], steps: Int = 4, release: Bool = true) {
            session.pointerDown(from, mods, host: host)
            for step in 1...steps {
                let part = CGFloat(step) / CGFloat(steps)
                session.pointerMoved(CGPoint(x: from.x + d.x * part, y: from.y + d.y * part), mods, host: host)
            }
            if release { session.pointerUp(host: host) }
        }
        @MainActor var undoCount: Int { host.history.undoCount }
    }

    private func equal(_ a: [Double], _ b: [Double], _ accuracy: Double = 1e-6, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, line: line) }
    }

    // MARK: Selecting

    func testOnlyAnotherFrameNumberMovesTheTimeline() {
        XCTAssertNil(TimelineAxis.typedFrame(12, shown: 12), "The field writes this back while the animation plays.")
        XCTAssertEqual(TimelineAxis.typedFrame(13, shown: 12), 13)
        XCTAssertEqual(TimelineAxis.typedFrame(.max, shown: 12), 1_000_000_000)
    }

    func testClickShiftClickAndBoxSelectAcrossRows() throws {
        let setup = try Setup(), s = Stage(setup), move = TrackTarget.objectTranslation(setup.box), turn = TrackTarget.objectRotation(setup.box)
        s.click(try s.place(move, 10))
        XCTAssertEqual(s.session.selection, [try s.ref(move, 1)])
        s.click(try s.place(turn, 10), .shift)
        XCTAssertEqual(s.session.selection, [try s.ref(move, 1), try s.ref(turn, 1)])
        s.click(try s.place(move, 10), .shift)
        XCTAssertEqual(s.session.selection, [try s.ref(turn, 1)])

        // From an empty place over two rows and two of the three keys.
        let start = try s.place(move, 5), end = try s.place(turn, 25)
        s.drag(start, by: CGPoint(x: end.x - start.x, y: end.y - start.y))
        XCTAssertEqual(s.session.selection, Set(try [s.ref(move, 1), s.ref(move, 2), s.ref(turn, 1), s.ref(turn, 2)]))
        // Command takes away.
        s.drag(start, by: CGPoint(x: end.x - start.x, y: 0), .command)
        XCTAssertEqual(s.session.selection, Set(try [s.ref(turn, 1), s.ref(turn, 2)]))
        s.click(CGPoint(x: s.session.x(Setup.tick(35)), y: start.y))
        XCTAssertTrue(s.session.selection.isEmpty)
        XCTAssertEqual(s.undoCount, 0, "selecting changes nothing")
    }

    func testABoxTakesOnlyWhatItTouchesWhenZoomedFarIn() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup), key = try s.curve(move).keys[1]
        s.session.timeline.zoom(by: 1e9, around: s.session.x(key.tick) - s.session.labelWidth)
        let y = s.session.rowTop(try s.row(move)), at = s.session.x(key.tick)
        try XCTSkipIf(at < 200 || at > 990, "the key left the canvas")
        XCTAssertTrue(s.session.keys(in: CGRect(x: at + 0.5, y: y, width: 50, height: 24)).isEmpty)
        XCTAssertEqual(s.session.keys(in: CGRect(x: at - 0.5, y: y, width: 50, height: 24)).count, 1)
    }

    /// After several turns the angles are far from those of the first key, also when that key is out of sight.
    func testSampledRotationMeetsItsKeysAfterManyTurns() throws {
        let setup = try Setup(), turn = TrackTarget.objectRotation(setup.box)
        let s = Stage(setup, tab: .curves) { scene in
            let i = scene.clips[setup.clip]!.tracks.firstIndex { $0.target == turn }!
            scene.clips[setup.clip]!.tracks[i].keyframes = Setup.keys((0...12).map { .quat(Quatd(axis: SIMD3(0, 0, 1), angleDegrees: Double($0) * 100)) })
            let id = CurveID.track(scene.clips[setup.clip]!.tracks[i].id)
            scene = try! scene.applying(.modifiers(id, [.stepped(ticks: Setup.tick(1))]), clipID: setup.clip)
        }
        s.session.choose([try s.curve(turn).id])
        s.session.axes = [2]
        s.session.timeline.show(75...112)
        s.session.fitValues()
        let image = try picture(s), p = try s.point(turn, 10, axis: 2), tint = Self.colors.axis(2)
        XCTAssertEqual(s.session.plot(s.session.indices[try s.curve(turn).id]!).values[10].z, 1000, accuracy: 1e-6)
        var found = false
        for dx in -14 ... -8 {
            for dy in -60...60 {
                guard let c = image.colorAt(x: Int(p.x) + dx, y: Int(p.y) + dy) else { continue }
                if c.blueComponent > tint.blueComponent * 0.7, c.redComponent < 0.5 { found = true }
            }
        }
        XCTAssertTrue(found, "the finished motion passes near its key")
    }

    func testOwnerRowHoldsAllItsKeysAndFolds() throws {
        let setup = try Setup(), s = Stage(setup)
        let owner = try XCTUnwrap(s.session.rows.firstIndex { $0.id == .owner(setup.box.rawValue) })
        s.click(CGPoint(x: s.session.x(Setup.tick(10)), y: s.session.rowTop(owner) + 12))
        XCTAssertEqual(s.session.selection.count, 3)
        let before = s.session.rows.count
        s.click(CGPoint(x: 14, y: s.session.rowTop(owner) + 12))
        XCTAssertEqual(s.session.rows.count, before - 3)
        // A folded owner still takes part in a box.
        s.drag(CGPoint(x: s.session.x(Setup.tick(5)), y: s.session.rowTop(owner) + 2), by: CGPoint(x: s.frame * 20, y: 18))
        XCTAssertEqual(s.session.selection.count, 6)
    }

    func testEveryKindOfCurveHasARowAndPoseModeNarrowsThem() throws {
        let setup = try Setup(), s = Stage(setup)
        XCTAssertTrue(s.session.rows.contains { $0.id == .curve(.property(setup.roughness)) })
        XCTAssertEqual(s.session.rows.filter { !$0.isOwner }.count, 7)
        s.session.sync(s.host.keyScene, clipID: setup.clip, filter: KeyFilter(bones: [setup.jaw]))
        XCTAssertEqual(s.session.rows.filter { !$0.isOwner }.map(\.title), ["Jaw Rotation"])
        s.session.selectAll()
        XCTAssertEqual(s.session.selection.count, 3, "hidden rows stay out of Select All")
        s.session.sync(s.host.keyScene, clipID: setup.clip, filter: KeyFilter(owners: [setup.light.rawValue]))
        XCTAssertEqual(s.session.rows.filter { !$0.isOwner }.count, 1)
    }

    // MARK: Moving

    func testDragSnapsToFramesAsOneUndoStep() throws {
        let setup = try Setup(), s = Stage(setup), move = TrackTarget.objectTranslation(setup.box)
        let before = s.host.keyScene.clips[setup.clip]
        s.drag(try s.place(move, 10), by: CGPoint(x: s.frame * 3.3, y: 0), steps: 12)
        equal(try s.frames(move), [0, 13, 20])
        XCTAssertEqual(s.undoCount, 1)
        XCTAssertEqual(s.host.history.undoLabel, "Move Keys")
        _ = s.host.history.undo()
        XCTAssertEqual(s.host.keyScene.clips[setup.clip], before)
        s.session.sync(s.host.keyScene, clipID: setup.clip)
        s.drag(try s.place(move, 10), by: CGPoint(x: s.frame * 3.3, y: 0), .command)
        XCTAssertEqual(try s.frames(move)[1], 13.3, accuracy: 0.01)
    }

    func testEscapeRestoresAndTheRestOfTheDragIsIgnored() throws {
        let setup = try Setup(), s = Stage(setup), move = TrackTarget.objectTranslation(setup.box), before = s.host.keyScene
        let at = try s.place(move, 10)
        s.drag(at, by: CGPoint(x: s.frame * 4, y: 0), release: false)
        equal(try s.frames(move), [0, 14, 20])
        XCTAssertTrue(s.host.history.hasActivePreview)
        XCTAssertTrue(s.session.cancel(host: s.host))
        equal(try s.frames(move), [0, 10, 20])
        s.session.pointerMoved(CGPoint(x: at.x + 90, y: at.y), [], host: s.host)
        s.session.pointerUp(host: s.host)
        XCTAssertEqual(s.host.keyScene.clips, before.clips)
        XCTAssertEqual(s.host.keyScene.revision, before.revision)
        XCTAssertFalse(s.host.history.hasActivePreview)
        XCTAssertEqual(s.undoCount, 0)
        XCTAssertFalse(s.host.history.isDirty)
        // The next drag starts fresh.
        s.drag(try s.place(move, 10), by: CGPoint(x: s.frame, y: 0))
        equal(try s.frames(move), [0, 11, 20])
    }

    func testEscapeDuringABoxGivesTheSelectionBack() throws {
        let setup = try Setup(), s = Stage(setup), move = TrackTarget.objectTranslation(setup.box)
        s.session.select([try s.ref(move, 0)])
        let from = try s.place(move, 5)
        s.drag(from, by: CGPoint(x: s.frame * 18, y: 0), .shift, release: false)
        XCTAssertEqual(s.session.selection.count, 3)
        s.session.cancel(host: s.host)
        XCTAssertEqual(s.session.selection, [try s.ref(move, 0)])
    }

    func testComingBackToTheStartLeavesNothing() throws {
        let setup = try Setup(), s = Stage(setup), move = TrackTarget.objectTranslation(setup.box), at = try s.place(move, 10)
        s.session.pointerDown(at, [], host: s.host)
        s.session.pointerMoved(CGPoint(x: at.x + s.frame * 5, y: at.y), [], host: s.host)
        s.session.pointerMoved(CGPoint(x: at.x + 1, y: at.y), [], host: s.host)
        s.session.pointerUp(host: s.host)
        XCTAssertEqual(s.undoCount, 0)
        equal(try s.frames(move), [0, 10, 20])
    }

    func testCollisionsShowBeforeReleaseAndSpareSelectedKeys() throws {
        let setup = try Setup(), s = Stage(setup), move = TrackTarget.objectTranslation(setup.box)
        let last = try s.curve(move).keys[2], id = try s.curve(move).id
        s.session.select([try s.ref(move, 0), try s.ref(move, 1)])
        let at = try s.place(move, 10)
        s.drag(at, by: CGPoint(x: s.frame * 10, y: 0), release: false)
        XCTAssertEqual(s.session.lost, [id: [last]], "the key at 20 shows as replaced, the selected one at 10 does not")
        // Moving on brings it back.
        s.session.pointerMoved(CGPoint(x: at.x + s.frame * 12, y: at.y), [], host: s.host)
        XCTAssertTrue(s.session.lost.isEmpty)
        equal(try s.frames(move), [12, 20, 22])
        s.session.pointerMoved(CGPoint(x: at.x + s.frame * 10, y: at.y), [], host: s.host)
        s.session.pointerUp(host: s.host)
        equal(try s.frames(move), [10, 20])
        XCTAssertTrue(s.session.lost.isEmpty)
    }

    // MARK: Stretching

    func testDraggingAnEdgeStretchesAboutTheOther() throws {
        let setup = try Setup(), s = Stage(setup), move = TrackTarget.objectTranslation(setup.box)
        s.session.select(Set(try (0..<3).map { try s.ref(move, $0) }))
        var box = try XCTUnwrap(s.session.selectionBox)
        guard case .edge(end: true) = s.session.hit(CGPoint(x: box.maxX, y: box.midY)) else { return XCTFail("the bar at the end") }
        s.drag(CGPoint(x: box.maxX, y: box.midY), by: CGPoint(x: s.frame * 20, y: 0))
        equal(try s.frames(move), [0, 20, 40])
        XCTAssertEqual(s.host.history.undoLabel, "Scale Key Timing")
        box = try XCTUnwrap(s.session.selectionBox)
        s.drag(CGPoint(x: box.minX, y: box.midY), by: CGPoint(x: s.frame * 20, y: 0))
        equal(try s.frames(move), [20, 30, 40])
        // Past the other edge it stops one frame before it, and two keys never share a time.
        box = try XCTUnwrap(s.session.selectionBox)
        s.drag(CGPoint(x: box.maxX, y: box.midY), by: CGPoint(x: -s.frame * 60, y: 0), steps: 30)
        let frames = try s.frames(move)
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames[0], 20, accuracy: 1e-6)
        XCTAssertEqual(frames[2], 21, accuracy: 1e-6)
        XCTAssertLessThan(frames[1], frames[2])
        XCTAssertEqual(s.undoCount, 3)
    }

    func testARefusedStepKeepsTheOneBeforeIt() throws {
        let setup = try Setup(), size = TrackTarget.objectScale(setup.box), s = Stage(setup, tab: .curves)
        s.session.choose([try s.curve(size).id])
        let at = try s.point(size, 0), unit = CGFloat(1 / s.session.value.unitsPerPoint)
        s.session.pointerDown(at, [], host: s.host)
        s.session.pointerMoved(CGPoint(x: at.x, y: at.y + unit * 0.5), [], host: s.host)
        XCTAssertNil(s.session.problem)
        s.session.pointerMoved(CGPoint(x: at.x, y: at.y + unit * 1.5), [], host: s.host)
        XCTAssertNotNil(s.session.problem, "scale would cross zero")
        s.session.pointerUp(host: s.host)
        guard case .vec3(let v) = try s.curve(size).keys[0].value else { return XCTFail() }
        XCTAssertEqual(v.x, 0.5, accuracy: 0.01)
        XCTAssertEqual(v.y, 1)
        XCTAssertNil(s.session.problem)
    }

    // MARK: Curves

    func testDraggingAPointMovesOneAxisAndTime() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup, tab: .curves)
        s.session.choose([try s.curve(move).id])
        let unit = CGFloat(1 / s.session.value.unitsPerPoint)
        s.drag(try s.point(move, 1, axis: 1), by: CGPoint(x: s.frame * 2, y: -unit * 0.5))
        let key = try s.curve(move).keys[1]
        guard case .vec3(let v) = key.value else { return XCTFail() }
        XCTAssertEqual(v.x, 2)
        XCTAssertEqual(v.y, 1.5, accuracy: 1e-6)
        XCTAssertEqual(v.z, 0)
        XCTAssertEqual(try s.frames(move)[1], 12, accuracy: 1e-6)
        XCTAssertEqual(s.undoCount, 1)
        // Shift keeps to the larger direction.
        s.drag(try s.point(move, 1, axis: 1), by: CGPoint(x: s.frame * 1.2, y: -unit * 0.8), .shift)
        XCTAssertEqual(try s.frames(move)[1], 12, accuracy: 1e-6)
        // A hidden axis cannot be grabbed.
        s.session.axes = [0]
        s.session.select([])
        let hidden = try s.point(move, 1, axis: 2)
        if case .keys = s.session.hit(hidden) { XCTFail("Z is hidden") }
    }

    func testHandlesStayAlignedUntilOptionBreaksThem() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup, tab: .curves)
        let id = try s.curve(move).id
        s.session.choose([id])
        s.session.axes = [1]
        s.session.select(Set(try (0..<3).map { try s.ref(move, $0) }))
        s.session.interpolate(.cubicHermite, host: s.host)
        s.session.select([try s.ref(move, 1)])
        let i = s.session.indices[id]!
        func slopes() throws -> (Double, Double) { let k = try s.curve(move).keys[1]; return (k.inTangent![1], k.outTangent![1]) }

        let out = try XCTUnwrap(s.session.handlePlace(i, 1, 1, incoming: false))
        s.drag(out, by: CGPoint(x: 10, y: -30))
        var now = try slopes()
        XCTAssertEqual(now.0, now.1, accuracy: 1e-9)
        let end = try XCTUnwrap(s.session.handlePlace(i, 1, 1, incoming: false))
        XCTAssertEqual(end.x, out.x + 10, accuracy: 0.01, "the handle is where the pointer left it")
        XCTAssertEqual(end.y, out.y - 30, accuracy: 0.01)
        XCTAssertEqual(try s.curve(move).keys[1].outTangent![0], 2 / (10.0 / 24), accuracy: 1e-6, "X keeps its own slope")

        s.drag(try XCTUnwrap(s.session.handlePlace(i, 1, 1, incoming: true)), by: CGPoint(x: 0, y: -40), .option)
        let broken = try slopes()
        XCTAssertEqual(broken.1, now.1, accuracy: 1e-9)
        XCTAssertGreaterThan(abs(broken.0 - broken.1), 0.1)
        // Broken handles stay apart, and Line Up Handles joins them again.
        s.drag(try XCTUnwrap(s.session.handlePlace(i, 1, 1, incoming: false)), by: CGPoint(x: 0, y: 12))
        now = try slopes()
        XCTAssertEqual(now.0, broken.0, accuracy: 1e-9)
        XCTAssertTrue(s.session.canAlignHandles)
        s.session.alignHandles(host: s.host)
        now = try slopes()
        XCTAssertEqual(now.0, now.1, accuracy: 1e-9)
        XCTAssertFalse(s.session.canAlignHandles)
    }

    func testRotationShowsDegreesWithoutHandles() throws {
        let setup = try Setup(), turn = TrackTarget.objectRotation(setup.box), s = Stage(setup, tab: .curves)
        let id = try s.curve(turn).id, i = s.session.indices[id]!
        s.session.choose([id])
        equal(s.session.plot(i).values.map(\.z), [0, 40, 80], 1e-6)
        s.session.select([try s.ref(turn, 1)])
        XCTAssertNil(s.session.handlePlace(i, 1, 2, incoming: false))
        XCTAssertTrue(s.session.selectsOnlyRotation)
        let unit = CGFloat(1 / s.session.value.unitsPerPoint)
        s.drag(try s.point(turn, 1, axis: 2), by: CGPoint(x: 0, y: -unit * 15))
        XCTAssertEqual(s.session.plot(s.session.indices[id]!).values[1].z, 55, accuracy: 1e-6)
        // Smooth is refused in words, easing works.
        s.session.interpolate(.cubicHermite, host: s.host)
        XCTAssertTrue(s.host.messages.last?.contains("no handles") == true)
        s.session.ease(.init(.back), host: s.host)
        XCTAssertEqual(s.session.speed, .eased(.init(.back)))
    }

    func testFullTurnsHaveNoJumps() {
        let quarter = Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 90)
        var turn = Quatd.identity, keys = [Keyframe]()
        for i in 0...8 { keys.append(.init(tick: Int64(i) * 100, value: .quat(turn))); turn = turn * quarter }
        let track = AnimationTrack(target: .objectRotation(ObjectID()), keyframes: keys)
        let curve = AnimationCurve(id: .track(track.id), target: .track(track.target), label: "", keys: keys, extrapolation: .constant, channel: nil)
        equal(CurvePlot(curve).values.map(\.z), (0...8).map { Double($0) * 90 }, 1e-6)
    }

    func testTurningPastAQuarterStaysOnItsAxisAndDragsTheRightWay() throws {
        let setup = try Setup(), turn = TrackTarget.objectRotation(setup.box)
        let s = Stage(setup, tab: .curves) { scene in
            let i = scene.clips[setup.clip]!.tracks.firstIndex { $0.target == turn }!
            scene.clips[setup.clip]!.tracks[i].keyframes = Setup.keys([0, 60, 150, 300].map { .quat(Quatd(axis: SIMD3(0, 1, 0), angleDegrees: $0)) })
        }
        let id = try s.curve(turn).id, i = s.session.indices[id]!
        func degrees() -> [SIMD3<Double>] { s.session.plot(s.session.indices[id]!).values }
        equal(degrees().map(\.y), [0, 60, 150, 300], 1e-6)
        equal(degrees().map(\.x), [0, 0, 0, 0], 1e-6)
        XCTAssertFalse(s.session.plot(i).flipped.isEmpty)
        s.session.choose([id])
        s.session.select(Set(try (1...3).map { try s.ref(turn, $0) }))
        let up = CGFloat(10 / s.session.value.unitsPerPoint)
        s.drag(try s.point(turn, 2, axis: 1), by: CGPoint(x: s.frame * 2, y: -up))
        equal(degrees().map(\.y), [0, 70, 160, 310], 1e-6)
        equal(try s.frames(turn), [0, 12, 22, 32])
        XCTAssertEqual(s.undoCount, 1)
        XCTAssertEqual(s.host.history.undoLabel, "Move Keys")
    }

    func testSameHeightKeepsThePointOnThePointer() throws {
        let setup = try Setup(), s = Stage(setup, tab: .curves), light = TrackTarget.lightIntensity(setup.light)
        s.session.isNormalized = true
        XCTAssertEqual(s.session.plot(s.session.indices[try s.curve(light).id]!).shown(1, 0), 1, accuracy: 1e-9)
        let from = try s.point(light, 1)
        s.session.choose([try s.curve(light).id])
        let at = try s.point(light, 1)
        XCTAssertNotEqual(from.x, 0)
        s.drag(at, by: CGPoint(x: 0, y: 25), release: false)
        let now = try s.point(light, 1)
        XCTAssertEqual(now.y, at.y + 25, accuracy: 0.01)
        s.session.pointerUp(host: s.host)
    }

    func testAtMost64CurvesShowAtOnce() throws {
        let setup = try Setup()
        let s = Stage(setup, tab: .curves) { scene in
            for _ in 0..<80 {
                let id = JointID()
                scene.skeletons[setup.rig]?.joints.append(JointNode(id: id, name: "Bone"))
                scene.clips[setup.clip]?.tracks.append(.init(target: .jointTranslation(setup.rig, id), keyframes: Setup.keys([.vec3(.zero), .vec3(.one)])))
            }
        }
        XCTAssertEqual(s.session.shownCurves.count, 64)
        XCTAssertEqual(s.session.wantedCurves, 87)
        let pick = Set(s.session.curves[70...72].map(\.id))
        s.session.choose(pick)
        XCTAssertEqual(Set(s.session.shownCurves.map { s.session.curves[$0].id }), pick)
    }

    // MARK: Easing and modifiers

    func testEasingShapesTheSegmentsBetweenSelectedKeys() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup)
        s.session.select([try s.ref(move, 0), try s.ref(move, 1)])
        s.session.ease(.init(.elastic, .easeOut), host: s.host)
        XCTAssertEqual(try s.curve(move).channel?.eases, [.init(keyID: try s.curve(move).keys[0].id, curve: .init(.elastic, .easeOut))])
        s.session.select([try s.ref(move, 1)])
        s.session.ease(.init(.bounce), host: s.host)
        XCTAssertEqual(try s.curve(move).channel?.eases?.count, 2)
        s.session.select([try s.ref(move, 0), try s.ref(move, 1), try s.ref(move, 2)])
        XCTAssertEqual(s.session.speed, .mixed)
        s.session.interpolate(.linear, host: s.host)
        XCTAssertNil(try s.curve(move).channel?.eases)
        // The last key starts nothing.
        s.session.select([try s.ref(move, 2)])
        let count = s.undoCount
        s.session.ease(.init(.sine), host: s.host)
        XCTAssertEqual(s.undoCount, count)
        XCTAssertTrue(s.host.messages.last?.contains("another key after it") == true)
    }

    func testModifiersAndExtrapolationReachTheFocusedCurve() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), turn = TrackTarget.objectRotation(setup.box), s = Stage(setup)
        XCTAssertNil(s.session.focusCurve)
        s.session.choose([try s.curve(move).id])
        let curve = try XCTUnwrap(s.session.focusCurve), refs: Set = [try s.ref(move, 0)]
        XCTAssertTrue(s.session.apply(.modifiers(curve.id, [.wave(amplitude: 1, hertz: 1), .limit(minimum: 0, maximum: 1)]), to: refs, host: s.host))
        XCTAssertTrue(s.session.apply(.modifiers(curve.id, [.limit(minimum: 0, maximum: 1), .wave(amplitude: 1, hertz: 1)]), to: refs, host: s.host))
        XCTAssertEqual(s.session.focusCurve?.channel?.modifiers.first, .limit(minimum: 0, maximum: 1))
        XCTAssertTrue(s.session.apply(.extrapolation(curve.id, .cycleOffset), to: refs, host: s.host))
        XCTAssertFalse(s.session.apply(.modifiers(try s.curve(turn).id, [.wave(amplitude: 1, hertz: 1)]), to: [try s.ref(turn, 0)], host: s.host))
        XCTAssertFalse(s.session.apply(.extrapolation(try s.curve(turn).id, .continueSlope), to: [try s.ref(turn, 0)], host: s.host))
        XCTAssertEqual(s.undoCount, 3)
    }

    // MARK: Clipboard

    func testCopyPasteDuplicateAndDelete() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup)
        s.session.select([try s.ref(move, 0), try s.ref(move, 1)])
        let keys = try XCTUnwrap(s.session.copy(host: s.host))
        XCTAssertTrue(s.session.paste(keys, at: Setup.tick(30), host: s.host))
        equal(try s.frames(move), [0, 10, 20, 30, 40])
        XCTAssertEqual(s.session.selection, [try s.ref(move, 3), try s.ref(move, 4)], "what arrived is selected")
        s.session.duplicate(host: s.host)
        equal(try s.frames(move), [0, 10, 20, 30, 40, 41, 51])
        s.session.delete(host: s.host)
        equal(try s.frames(move), [0, 10, 20, 30, 40])
        XCTAssertTrue(s.session.selection.isEmpty)
        XCTAssertEqual(s.undoCount, 3)
    }

    func testPasteFollowsANewlySelectedObject() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup)
        s.session.select([try s.ref(move, 0)])
        let keys = try XCTUnwrap(s.session.copy(host: s.host))
        s.session.copiedWith = [setup.box]
        XCTAssertNil(s.session.pasteTarget(keys, selected: [setup.box]))
        XCTAssertNil(s.session.pasteTarget(keys, selected: []))
        XCTAssertEqual(s.session.pasteTarget(keys, selected: [setup.other]), setup.other)
        XCTAssertNil(s.session.pasteTarget(keys, selected: [setup.other, setup.box]))
        // The keys were copied while something else was selected, so nothing says they should go there.
        s.session.copiedWith = [setup.other]
        XCTAssertNil(s.session.pasteTarget(keys, selected: [setup.other]))
        XCTAssertTrue(s.session.paste(keys, at: 0, onto: setup.other, host: s.host))
        XCTAssertEqual(try s.curve(.objectTranslation(setup.other)).keys.count, 1)
        // A light has no shape keys or bones to take these.
        s.session.select([try s.ref(.jointRotation(setup.rig, setup.jaw), 0)])
        let bone = try XCTUnwrap(s.session.copy(host: s.host))
        XCTAssertFalse(s.session.paste(bone, at: 0, onto: setup.light, host: s.host))
        XCTAssertTrue(s.host.messages.last?.contains("Jaw Rotation") == true, "\(s.host.messages)")
    }

    func testOptionDragCopies() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup), at = try s.place(move, 10)
        s.drag(at, by: CGPoint(x: s.frame * 5, y: 0), .option)
        equal(try s.frames(move), [0, 10, 15, 20])
        XCTAssertEqual(s.session.selection, [try s.ref(move, 2)])
        XCTAssertEqual(s.undoCount, 1)
        // Onto the key at 20, which shows as replaced.
        let from = try s.place(move, 15)
        s.drag(from, by: CGPoint(x: s.frame * 5, y: 0), .option, release: false)
        XCTAssertEqual(s.session.lostCount, 1)
        s.session.pointerUp(host: s.host)
        equal(try s.frames(move), [0, 10, 15, 20])
    }

    // MARK: Refusals

    func testLockedAndReadOnlyRefuseInWords() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box)
        let locked = Stage(setup) { $0.objects[setup.box]?.locked = true }
        locked.drag(try locked.place(move, 10), by: CGPoint(x: 90, y: 0))
        equal(try locked.frames(move), [0, 10, 20])
        XCTAssertTrue(locked.host.messages.last?.hasPrefix("Unlock “") == true)
        XCTAssertFalse(locked.host.history.hasActivePreview)
        XCTAssertTrue(locked.session.rows.first { $0.id == .owner(setup.box.rawValue) }?.isLocked == true)
        locked.session.delete(host: locked.host)
        equal(try locked.frames(move), [0, 10, 20])

        let frozen = Stage(setup) { $0.isReadOnly = true }
        XCTAssertNotNil(frozen.session.refusal)
        frozen.drag(try frozen.place(move, 10), by: CGPoint(x: 90, y: 0))
        equal(try frozen.frames(move), [0, 10, 20])
        XCTAssertFalse(frozen.host.messages.isEmpty)
    }

    func testAnotherPreviewIsLeftAlone() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), s = Stage(setup)
        _ = s.host.history.beginPreview(label: "Other")
        s.drag(try s.place(move, 10), by: CGPoint(x: 90, y: 0))
        XCTAssertEqual(s.host.history.previewSession?.label, "Other")
        equal(try s.frames(move), [0, 10, 20])
    }

    // MARK: Time

    func testZoomKeepsTheFrameUnderThePointer() {
        let timeline = TimelineViewState()
        timeline.layout(width: 800, clip: nil, frames: 0...47)
        XCTAssertEqual(timeline.axis.x(frame: 0), TimelineViewState.margin, accuracy: 1e-6)
        XCTAssertEqual(timeline.axis.x(frame: 47), 800 - TimelineViewState.margin, accuracy: 1e-6)
        let frame = timeline.axis.frame(300)
        timeline.zoom(by: 3, around: 300)
        XCTAssertEqual(timeline.axis.frame(300), frame, accuracy: 1e-9)
        timeline.layout(width: 900, clip: nil, frames: 0...47)
        XCTAssertFalse(timeline.showsWholeClip, "resizing leaves a chosen view alone")
        for factor in [0, -1, .nan, .infinity, 1e300, 1e-300] { timeline.zoom(by: factor, around: 10) }
        for points in [CGFloat.infinity, .nan, 1e300] { timeline.pan(by: points) }
        XCTAssertTrue(timeline.axis.firstFrame.isFinite && timeline.axis.framesPerPoint > 0)
        XCTAssertLessThan(Array(timeline.axis.labelFrames(width: 900)).count, 200)
    }

    /// The starter scene showed "Frame 106 of 47", and its marker ran off to the right.
    func testTheMarkerStaysInSightAndTheTextIsNeverWrong() {
        let timeline = TimelineViewState()
        timeline.layout(width: 800, clip: nil, frames: 0...47)
        timeline.layout(width: 800, clip: nil, frames: 0...119)
        XCTAssertTrue(timeline.showsWholeClip)
        for frame in 0...119 { XCTAssertTrue((0...800).contains(timeline.axis.x(frame: Double(frame)))) }
        timeline.show(0...30)
        for frame in Array(0...119) + [0, 119, -40] {
            timeline.follow(frame)
            XCTAssertTrue((0...800).contains(timeline.axis.x(frame: Double(frame))), "frame \(frame)")
        }
        // Playing starts over: one page back to the start, which then stands still.
        timeline.follow(119)
        timeline.follow(0)
        XCTAssertEqual(timeline.axis.x(frame: 0), TimelineViewState.margin, accuracy: 1e-6, "No empty time before the first frame.")
        let start = timeline.axis
        for frame in 1...29 { timeline.follow(frame) }
        XCTAssertEqual(timeline.axis, start, "No second page.")
        // Stepping back in the middle turns a whole page, with the marker at its end.
        timeline.show(60...90)
        timeline.follow(50)
        XCTAssertEqual(timeline.axis.x(frame: 50), 800 - TimelineViewState.margin, accuracy: 1e-6)
        timeline.follow(-40)
        let axis = timeline.axis
        timeline.follow(-39)
        XCTAssertEqual(timeline.axis, axis, "It stands still while the marker is in sight.")
        XCTAssertEqual(TimelineViewState.rangeText(0...119, at: 106), "of 119")
        XCTAssertEqual(TimelineViewState.rangeText(0...47, at: 106), "outside 0 to 47")
    }

    // MARK: Drawing

    private static let colors = KeyCanvasColors(back: .black, field: .black, ink: .white, accent: .yellow)

    private func bitmap(_ s: Stage, scale: Int = 1) throws -> NSBitmapImageRep {
        let size = s.session.size
        return try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                              // The layout of a window.
                                              bitmapFormat: [.alphaFirst, .thirtyTwoBitLittleEndian], bytesPerRow: 0, bitsPerPixel: 0))
    }

    private func context(_ image: NSBitmapImageRep, _ s: Stage, scale: Int = 1) throws -> CGContext {
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: image)).cgContext
        context.translateBy(x: 0, y: s.session.size.height * CGFloat(scale))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        return context
    }

    private func draw(_ s: Stage, in context: CGContext, playhead: Double = -500) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }
        if s.session.timeline.tab == .curves { CurveGraphPainter(session: s.session, colors: Self.colors, playhead: playhead).paint(context) }
        else { DopeSheetPainter(session: s.session, colors: Self.colors, playhead: playhead).paint(context) }
    }

    @discardableResult private func picture(_ s: Stage) throws -> NSBitmapImageRep {
        let image = try bitmap(s)
        draw(s, in: try context(image, s))
        return image
    }

    /// The drawn line has to pass where the evaluator puts the value, for every way a segment can move.
    func testDrawnCurvesMatchTheEvaluator() throws {
        let setup = try Setup(), move = TrackTarget.objectTranslation(setup.box), turn = TrackTarget.objectRotation(setup.box)
        var cases: [(String, TrackTarget, Int, (inout DocumentSnapshot, AnimationCurve) throws -> Void)] = []
        func edit(_ scene: inout DocumentSnapshot, _ edits: KeyCurveEdit...) throws { for e in edits { scene = try scene.applying(e, clipID: setup.clip) } }
        func refs(_ c: AnimationCurve) -> Set<KeyRef> { Set(c.keys.map { .init(curve: c.id, key: $0.id) }) }
        cases.append(("smooth", move, 0, { scene, c in
            try edit(&scene, .interpolation(refs(c), .cubicHermite),
                     .tangent(.init(curve: c.id, key: c.keys[1].id), axis: 0, incoming: false, slope: -12, weight: 0.7, aligned: false))
        }))
        for ease in [KeyEaseCurve(.back), .init(.bounce, .easeOut), .init(.elastic, .easeIn)] {
            cases.append((ease.displayName, move, 0, { scene, c in try edit(&scene, .ease(refs(c), ease)) }))
            cases.append(("turn " + ease.displayName, turn, 2, { scene, c in try edit(&scene, .ease(refs(c), ease)) }))
        }
        cases.append(("wave", move, 0, { scene, c in try edit(&scene, .modifiers(c.id, [.wave(amplitude: 0.6, hertz: 2)]), .extrapolation(c.id, .cycleOffset)) }))
        cases.append(("slope", move, 0, { scene, c in try edit(&scene, .extrapolation(c.id, .continueSlope)) }))
        for (name, target, axis, change) in cases {
            var scene = setup.scene
            try change(&scene, try XCTUnwrap(scene.animationCurves(clipID: setup.clip).first { $0.target == .track(target) }))
            let s = Stage(setup, tab: .curves) { $0 = scene }
            let curve = try s.curve(target), tint = Self.colors.axis(axis)
            s.session.choose([curve.id])
            s.session.axes = [axis]
            s.session.fitValues()
            s.session.zoomValues(by: 0.6, around: 200)
            let image = try picture(s), track = try XCTUnwrap(scene.clips[setup.clip]?.tracks.first { $0.target == target })
            var checked = 0
            for frame in stride(from: name == "wave" || name == "slope" ? 21.4 : 0.7, to: 38, by: 1.3) {
                // Dashed lines and keys hide the color in places, so look around a little.
                let tick = Int64(frame / 24 * Double(TimeClock.ticksPerSecond))
                let value: Double
                if target == turn { value = AnimationEvaluator.sampleQuaternion(track: track, at: tick, defaultValue: .identity, channel: curve.channel).toEulerXYZDegrees()[axis] }
                else { value = AnimationEvaluator.sampleVec3(track: track, at: tick, defaultValue: .zero, channel: curve.channel)[axis] }
                let x = Int(s.session.x(tick)), y = Int(s.session.y(value).rounded())
                guard (6..<394).contains(y), x > 200, x < 994 else { continue }
                checked += 1
                let found = (-5...5).contains { dx in (-5...5).contains { dy in
                    guard let c = image.colorAt(x: x + dx, y: y + dy) else { return false }
                    return c.redComponent > tint.redComponent * 0.35 && c.greenComponent > tint.greenComponent * 0.35 && c.blueComponent > tint.blueComponent * 0.35 && c.alphaComponent > 0.9
                } }
                XCTAssertTrue(found, "\(name) at frame \(frame): nothing drawn at \(x), \(y)")
            }
            XCTAssertGreaterThan(checked, 5, name)
        }
    }

    /// Names are drawn once and kept, so everything that changes them has to be noticed.
    func testKeptNamesNeverGoStale() throws {
        let setup = try Setup(), s = Stage(setup)
        func check(_ what: String) throws {
            let kept = try picture(s).tiffRepresentation
            s.session.names = nil
            XCTAssertEqual(kept, try picture(s).tiffRepresentation, what)
        }
        try check("first")
        let before = try picture(s).tiffRepresentation
        s.session.toggleOpen(setup.box.rawValue)
        XCTAssertNotEqual(before, try picture(s).tiffRepresentation)
        try check("folded")
        s.session.toggleOpen(setup.box.rawValue)
        s.session.choose([try s.curve(.objectScale(setup.box)).id])
        try check("chosen")
        var scene = s.host.keyScene
        scene.objects[setup.box]?.name = "Renamed"
        scene.objects[setup.box]?.locked = true
        s.session.sync(scene, clipID: setup.clip)
        try check("renamed and locked")
        s.session.resize(CGSize(width: 900, height: 120))
        s.session.scrollRows(by: 30)
        try check("scrolled")
    }

    func testHugeAndEmptyCurvesDraw() throws {
        let setup = try Setup()
        for value in [1e300, -1e300, 1e-300] {
            for tab in [TimelineViewState.Tab.keys, .curves] {
                let s = Stage(setup, tab: tab) { scene in
                    scene.clips[setup.clip]?.tracks = [.init(target: .objectTranslation(setup.box), keyframes: [
                        .init(tick: -(1 << 60), value: .vec3(SIMD3(repeating: value)), interpolation: .cubicHermite, outTangent: [1e300, 0, 0]),
                        .init(tick: 1 << 60, value: .vec3(.zero), inTangent: [0, -1e300, 0])], extrapolation: .cycleOffset)]
                }
                s.session.selectAll()
                s.session.fitSelection()
                _ = try picture(s)
                s.session.isNormalized = true
                _ = try picture(s)
            }
        }
        let empty = Stage(setup) { $0.clips[setup.clip]?.tracks = []; $0.propertyAnimation = nil }
        _ = try picture(empty)
        empty.session.sync(empty.host.keyScene, clipID: nil)
        empty.session.fitSelection()
        _ = try picture(empty)
        empty.click(CGPoint(x: 400, y: 100))
    }

    // MARK: Speed

    private func large(rows: Int, keys: Int, swing: Double = 3) throws -> Stage {
        let setup = try Setup()
        return Stage(setup) { scene in
            var tracks = [AnimationTrack]()
            scene.propertyAnimation = nil
            for row in 0..<rows {
                let id = JointID()
                scene.skeletons[setup.rig]?.joints.append(JointNode(id: id, name: "Bone \(row)"))
                let turns = row % 2 == 1
                let list = (0..<keys).map { k -> Keyframe in
                    let v = sin(Double(k) * swing + Double(row)) * 2
                    return Keyframe(tick: Setup.tick(k * 4), value: turns ? .quat(Quatd(axis: SIMD3(0, 0, 1), angleDegrees: v * 30)) : .vec3([v, v * 0.5, -v]),
                                    interpolation: turns ? .linear : .cubicHermite, inTangent: turns ? nil : [0, 0, 0], outTangent: turns ? nil : [0, 0, 0])
                }
                tracks.append(.init(target: turns ? .jointRotation(setup.rig, id) : .jointTranslation(setup.rig, id), keyframes: list))
            }
            scene.clips[setup.clip]?.tracks = tracks
            scene.clips[setup.clip]?.endFrame = keys * 4
        }
    }

    /// Time on this thread, which has to be free again before the next move of the pointer.
    private func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
    private func everyThread() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e6 }
    private func clock() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 }

    /// Prints the numbers for the report, drawn for a Retina screen. The target of 16 ms is for a Release build.
    private func measure(_ name: String, _ s: Stage, limit: Double? = nil, _ step: (Int) -> Void) throws {
        #if DEBUG
        let count = 5
        #else
        let count = 60
        #endif
        var edits = [Double](), draws = [Double](), whole = [Double](), wall = [Double]()
        // Like a view, which draws into the same memory each time.
        let image = try bitmap(s, scale: 2), context = try context(image, s, scale: 2)
        draw(s, in: context)
        for i in 0..<count {
            let a = cpu(), p = everyThread(), w = clock()
            step(i)
            let b = cpu()
            draw(s, in: context, playhead: 12)
            edits.append(b - a)
            draws.append(cpu() - b)
            whole.append(everyThread() - p)
            wall.append(clock() - w)
        }
        let all = zip(edits, draws).map(+)
        func p95(_ v: [Double]) -> Double { v.sorted()[min(count - 1, count * 95 / 100)] }
        func text(_ v: Double) -> String { String(format: "%.1f", v) }
        print("TIMING \(name): main thread p95 \(text(p95(all))) ms, median \(text(all.sorted()[count / 2])); edit p95 \(text(p95(edits))), draw p95 \(text(p95(draws)));",
              "all threads p95 \(text(p95(whole))); elapsed p95 \(text(p95(wall))); \(s.session.selection.count) keys moved")
        #if !DEBUG
        if let limit { XCTAssertLessThan(p95(all), limit, name) }
        #endif
    }

    /// The whole way through the clipboard, with its data, and one undo step.
    func testClipboardWith20000Keys() throws {
        let s = try large(rows: 200, keys: 100), before = s.host.keyScene.clips[s.setup.clip]
        s.session.selectAll()
        XCTAssertEqual(s.session.selection.count, 20_000)
        let start = clock()
        let copied = try XCTUnwrap(s.session.copy(host: s.host))
        let data = try JSONEncoder().encode(copied)
        let read = try JSONDecoder().decode(KeyClipboard.self, from: data)
        let middle = clock()
        XCTAssertTrue(s.session.paste(read, at: Setup.tick(1000), host: s.host), "\(s.host.messages)")
        print("TIMING clipboard: copy \(Int(middle - start)) ms, paste \(Int(clock() - middle)) ms, \(data.count / 1024) KB")
        XCTAssertEqual(s.session.curves.reduce(0) { $0 + $1.keys.count }, 40_000)
        XCTAssertEqual(s.session.selection.count, 20_000, "what arrived is selected")
        let curve = s.session.curves[0]
        XCTAssertEqual(curve.keys[100].tick, Setup.tick(1000))
        XCTAssertEqual(curve.keys[100].value, curve.keys[0].value)
        XCTAssertEqual(curve.keys[199].value, curve.keys[99].value)
        XCTAssertEqual(s.undoCount, 1)
        s.session.delete(host: s.host)
        XCTAssertEqual(s.host.keyScene.clips[s.setup.clip]?.tracks.map(\.keyframes), before?.tracks.map(\.keyframes))
    }

    func testDragTimingWith200RowsAnd20000Keys() throws {
        for everything in [false, true] {
            let s = try large(rows: 200, keys: 100)
            s.session.resize(CGSize(width: 1500, height: 900))
            XCTAssertEqual(s.session.curves.reduce(0) { $0 + $1.keys.count }, 20_000)
            let curve = s.session.curves[0], at = CGPoint(x: s.session.x(curve.keys[40].tick), y: s.session.rowTop(1) + 12)
            if everything { s.session.selectAll() }
            s.session.pointerDown(at, [], host: s.host)
            try measure(everything ? "keys, all 20,000 selected" : "keys, 1 selected", s, limit: 16) { i in
                s.session.pointerMoved(CGPoint(x: at.x + 10 + CGFloat(i) * 2, y: at.y), [], host: s.host)
            }
            XCTAssertNil(s.session.problem)
            s.session.pointerUp(host: s.host)
            XCTAssertEqual(s.undoCount, 1)
        }
    }

    func testDragTimingWith64Curves() throws {
        // Every key at the other end of the canvas, and a calm motion.
        for (swing, everything) in [(3.0, false), (3, true), (0.3, false), (0.3, true)] {
            let s = try large(rows: 64, keys: 100, swing: swing)
            s.session.timeline.tab = .curves
            s.session.resize(CGSize(width: 1500, height: 700))
            s.session.fitValues()
            let i = 0, at = CGPoint(x: s.session.x(s.session.curves[i].keys[40].tick), y: s.session.y(s.session.plot(i).shown(40, 0)))
            if everything { s.session.selectAll() }
            s.session.pointerDown(at, [], host: s.host)
            try measure(everything ? "64 curves, swing \(swing), all selected" : "64 curves, swing \(swing), 1 selected", s) { n in
                s.session.pointerMoved(CGPoint(x: at.x, y: at.y - 5 - CGFloat(n)), [], host: s.host)
            }
            s.session.pointerUp(host: s.host)
            XCTAssertEqual(s.undoCount, 1)
        }
    }
}
