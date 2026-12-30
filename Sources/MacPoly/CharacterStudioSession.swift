import AppKit
import Observation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import PolyMetal
import Metal
import SwiftUI
import simd
import UniformTypeIdentifiers
import Vision

extension MacPolyDocumentController {
    @objc func openCharacterStudio(_ sender: Any?) {
        if let studio = NSApp.keyWindow?.windowController as? CharacterStudioWindow {
            studio.showWindow(nil)
            return
        }
        let doc: MacPolyDocument
        if let current = currentDocument as? MacPolyDocument {
            doc = current
        } else {
            doc = MacPolyDocument(template: .emptyScene)
            addDocument(doc)
            presentDocument(doc, forceNewWindow: true)
        }
        guard let owner = doc.windowControllers.first as? StudioWindowController else { return }
        if let studio = owner.characterStudio { studio.showWindow(nil); return }
        let studio = CharacterStudioWindow(owner: owner, choosePortrait: StudioScenePortrait.target(in: owner.state) == nil)
        owner.characterStudio = studio
        studio.showWindow(nil)
    }
}

@MainActor final class CharacterStudioWindow: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let session = CharacterStudioSession()
    weak var host: StudioWindowController?

    init(owner: StudioWindowController, portrait: StudioScenePortrait? = nil, choosePortrait: Bool = false) {
        host = owner
        let panel = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
        super.init(window: panel)
        session.owner = owner
        session.choosingPortrait = choosePortrait && portrait == nil && session.hasStarters
        panel.title = "Character Studio"
        panel.tabbingMode = .disallowed
        panel.isReleasedWhenClosed = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentViewController = NSHostingController(rootView: CharacterStudioView(session: session, initialPortrait: portrait))
        panel.contentMinSize = NSSize(width: 940, height: 630)
        let available = owner.window?.screen?.visibleFrame.size ?? NSSize(width: 1400, height: 900)
        panel.setContentSize(NSSize(width: min(1300, available.width - 52), height: min(840, available.height - 76)))
        panel.center()
        panel.delegate = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !session.busy && session.mayDiscard() }

    @objc func saveDocument(_ sender: Any?) { session.save() }
    @objc func saveDocumentAs(_ sender: Any?) { session.save(asCopy: true) }
    @objc func performStudioUndo(_ sender: Any?) { session.undo() }
    @objc func performStudioRedo(_ sender: Any?) { session.redo() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard !session.busy, !session.choosingPortrait else { return false }
        if item.action == #selector(saveDocument(_:)) || item.action == #selector(saveDocumentAs(_:)) {
            return !session.reviewingFit && !session.previewingKey && !session.draggingMarker
        }
        if item.action == #selector(performStudioUndo(_:)) { item.title = "Undo Studio Edit"; return session.canUndo }
        if item.action == #selector(performStudioRedo(_:)) { item.title = "Redo Studio Edit"; return session.canRedo }
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        session.endBend(cancel: true)
        session.finishBody(cancel: true)
        session.finishComb(cancel: true)
    }

    func windowWillClose(_ notification: Notification) {
        session.stop()
        host?.characterStudio = nil
    }

    #if DEBUG
    static func checkWorkspace(_ controller: StudioWindowController) async throws {
        let studio = CharacterStudioWindow(owner: controller)
        guard let window = studio.window, let folder = InterfaceSnapshots.folder else { throw CocoaError(.fileWriteUnknown) }
        controller.characterStudio = studio
        window.setFrame(NSRect(origin: InterfaceSnapshots.origin, size: NSSize(width: 1300, height: 850)), display: true)
        studio.showWindow(nil)
        let session = studio.session
        func settle() async throws {
            let limit = ContinuousClock.now + .seconds(120)
            while (session.image == nil || session.updating || session.busy) && session.error.isEmpty && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard session.image != nil, !session.updating, !session.busy, session.error.isEmpty else {
                throw PolyCoreError.invalidOperation("Studio preview failed or timed out. \(session.error)")
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_CONTROLS"] == "1" {
            try await studio.checkControls(in: window, editor: controller.state, folder: folder, settle: settle)
            InterfaceSnapshots.subject = window
            InterfaceSnapshots.isReady = { session.image != nil && !session.updating && session.error.isEmpty }
            return
        }
        session.select(.body)
        session.field(\.height).wrappedValue = 1.79
        try await settle()
        try InterfaceSnapshots.save(window, as: "character-studio-body")
        session.select(.face)
        try await settle()
        let initial = session.image?.dataProvider?.data
        var face = session.recipe.face
        face[.jaw] = -0.15
        face[.eyeSpacing] = 0.12
        session.field(\.face).wrappedValue = face
        try await settle()
        guard let initial, let changed = session.image?.dataProvider?.data,
              !CFEqual(initial, changed), session.recipe.face == face else {
            throw PolyCoreError.invalidOperation("The face edit did not refresh.")
        }
        try InterfaceSnapshots.save(window, as: "character-studio-face")
        let url = folder.appendingPathComponent("Mira.mpcharacter")
        try session.recipe.encoded().write(to: url, options: .atomic)
        guard try StudioCharacter.read(Data(contentsOf: url)) == session.recipe else {
            throw PolyCoreError.invalidOperation("Studio recipe changed on disk.")
        }
        session.select(.pose)
        session.field(\.motion).wrappedValue = .wave
        session.step = 10
        try await settle()
        guard session.frameCount > 0 else { throw PolyCoreError.invalidOperation("No motion frames.") }
        try InterfaceSnapshots.save(window, as: "character-studio-wave")
        print("STUDIO height \(session.recipe.height) jaw \(face[.jaw]) joints \(session.joints) morphs \(session.keys) vertices \(session.vertices) wave frames \(session.frameCount)")
        session.insert()
        try await settle()
        guard controller.state.snapshot.objects.values.contains(where: { $0.figure?.face == face }) else {
            throw PolyCoreError.invalidOperation("Studio character missing from scene.")
        }
        studio.showWindow(nil)
        session.select(.face)
        try await settle()
        InterfaceSnapshots.subject = window
        InterfaceSnapshots.isReady = { session.image != nil && !session.updating && session.error.isEmpty }
    }

    private func checkRange(_ tag: String, prior: StudioCharacter, folder: URL, invalidate: Bool,
                            press: @MainActor (String, Bool, Bool) async throws -> Void,
                            picture: @MainActor (String) async throws -> Void,
                            settle: @MainActor () async throws -> Void) async throws {
        func expect(_ ok: Bool, _ note: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Motion review failed at \(note).") }
        }
        func act(_ id: String) async throws { try await press(id, false, false) }
        try await act("clothRange")
        guard let review = session.activeRange, let expected = session.clothing?.replacement else {
            throw PolyCoreError.invalidOperation("Missing frame comparison.")
        }
        let last = session.frameCount
        try expect(review.table.rows.count == 1 && !review.running && review.current.number == 36, "on demand")
        func waitFor(_ target: Int) async throws {
            let start = ContinuousClock.now
            while review.running && review.table.rows.count < target && ContinuousClock.now - start < .seconds(180) {
                try await Task.sleep(for: .milliseconds(30))
            }
            try expect(review.failure.isEmpty && review.table.rows.count >= target, "progress \(review.failure)")
        }
        func finish() async throws {
            let started = ContinuousClock.now
            let pending = review.pending.count
            try await act("scanRun")
            while review.running && ContinuousClock.now - started < .seconds(180) {
                try await Task.sleep(for: .milliseconds(60))
            }
            try expect(!review.running && review.failure.isEmpty && review.pending.isEmpty, "completion \(review.failure)")
            print("STUDIO RANGE \(tag) \(review.coverage.rawValue) +\(pending) rows \(review.table.rows.count)/\(last + 1) \(ContinuousClock.now - started)")
        }
        if invalidate {
            try await act("scan.All frames")
            try await act("scanRun")
            try await waitFor(2)
            try expect(!session.canReviewFit && review.running, "apply during check")
            session.closeClothing(apply: true)
            try expect(session.recipe == prior && session.activeRange === review, "apply guarded")
            let before = review.table.rows.count, start = ContinuousClock.now
            try await act("clothSource")
            try await picture(tag + "-scanning")
            try expect(review.running && !session.showingFit && session.recipe == prior, "redraw during scan")
            print("STUDIO RANGE \(tag) redraw with capture \(ContinuousClock.now - start), rows \(before) -> \(review.table.rows.count)")
            let abort = ContinuousClock.now
            try await act("scanStop")
            let n = review.table.rows.count
            try expect(review.stopped && !review.running && review.unseen > 0, "stop")
            print("STUDIO RANGE \(tag) stop with control dispatch \(ContinuousClock.now - abort) at \(n)")
            try await Task.sleep(for: .milliseconds(350))
            try expect(review.table.rows.count == n, "no stale result")
            try await act("scanRun")
            try await waitFor(n + 1)
            try await act("scanBack")
            try expect(!review.running && session.activeRange == nil && session.clothingFrame == 36, "back")
            try await press("clothShift", true, false)
            try expect(session.rangeReview == nil && !session.attemptedFit && session.shiftMM > 6, "edit invalidation")
            try await press("clothShift", false, true)
            try expect(session.shiftMM == 6 && session.recipe == prior && !session.canUndo, "edit rollback")
            return
        }
        try await finish()
        try expect(review.table.rows.map(\.number) == [12,18,36,48], "distinct pose keys")
        try await act("scan.Sample")
        try await finish()
        try expect(review.unseen > 0 && review.table.rows.first?.number == 0 && review.table.rows.last?.number == last, "sample endpoints")
        try await picture(tag + "-sample")
        try await act("scan.All frames")
        try await finish()
        let table = review.table, worse = table.worse(.crossed)
        try expect(table.rows.map(\.number) == Array(0...last), "complete coverage")
        guard let first = worse.first, let peak = table.peak(.crossed, adjusted: true) else {
            throw PolyCoreError.invalidOperation("Expected a visible trade-off.")
        }
        var csv = "frame,fabric,trim,adjustedFabric,adjustedTrim,sourceMM,adjustedMM,inside,adjustedInside,near,adjustedNear\n"
        for row in table.rows {
            guard let b = row.adjusted else { throw PolyCoreError.invalidOperation("Unpaired range result.") }
            let a = row.source
            csv += "\(row.number),\(a.fabric.crossed),\(a.trim.crossed),\(b.fabric.crossed),\(b.trim.crossed),\(a.lengthMM),\(b.lengthMM),"
            csv += "\(a.fabric.inside + a.trim.inside),\(b.fabric.inside + b.trim.inside),\(a.fabric.near + a.trim.near),\(b.fabric.near + b.trim.near)\n"
        }
        try csv.write(to: folder.appendingPathComponent(tag + "-range.csv"), atomically: true, encoding: .utf8)
        try await act("scanPeak")
        try await picture(tag + "-peak")
        try expect(session.clothingFrame == peak.number && session.timelineFrame == 36, "trial peak")
        try await act("scanWorse")
        try await picture(tag + "-worse")
        try expect(review.current.number == first.number && first.change(.crossed) > 0, "worst regression")
        let after = session.image?.dataProvider?.data
        try await act("clothSource")
        try await picture(tag + "-original")
        try expect(session.clothingFrame == first.number && !session.canReviewFit, "source frame")
        try await act("scanPeak")
        try await settle()
        try expect(session.clothingFrame == table.peak(.crossed, adjusted: false)?.number, "source peak")
        try await act("clothAdjusted")
        try await settle()
        try await act("scanApply")
        try await picture(tag + "-warning")
        try expect(session.confirmingFit && session.recipe == prior && !session.canUndo, "before apply")
        try await act("scanInspect")
        try await settle()
        guard let after, let comparison = session.image?.dataProvider?.data, CFEqual(after, comparison) else {
            throw PolyCoreError.invalidOperation("Jump back changed the adjusted frame.")
        }
        try expect(session.clothingFrame == first.number && session.clothing?.replacement == expected, "warning jump")
        try await act("scanWorse")
        try await settle()
        try expect(session.clothingFrame == worse[1 % worse.count].number, "next increase")
        try await act("scanApply")
        try await settle()
        print("STUDIO RANGE \(tag) peak \(peak.number) worst \(first.number) regressions \(worse.map(\.number))")
    }

    private func checkGarmentPose(_ tag: String, prior: StudioCharacter, folder: URL,
                                  press: @MainActor (String, Bool, Bool) async throws -> Void,
                                  picture: @MainActor (String) async throws -> Void,
                                  settle: @MainActor () async throws -> Void) async throws {
        func expect(_ result: Bool, _ message: String) throws {
            if !result { throw PolyCoreError.invalidOperation("Clothing check failed at \(message)") }
        }
        func act(_ name: String) async throws { try await press(name, false, false) }
        func measured(_ name: String) async throws {
            let start = ContinuousClock.now
            try await act(name)
            while session.checkingFit && ContinuousClock.now - start < .seconds(90) {
                try await Task.sleep(for: .milliseconds(80))
            }
            try expect(!session.checkingFit && session.error.isEmpty, name + " " + session.error)
            try await settle()
            print("STUDIO CLOTHING \(tag) \(name) \(ContinuousClock.now - start)")
        }
        let left = tag == "Mira"
        if !session.poseRegion.lowerBody { try await act("posePage.Legs & feet") }
        try await act(left ? "region.leftLeg" : "region.rightLeg")
        try await settle()
        session.angle = left ? 48 : -48
        session.portrait = false
        session.seekTimeline(36)
        try await settle()
        try expect(session.poseKeys.map(\.frame) == [12,36,48] && abs(session.poseSample[.stride] - 18) < 0.00001
                   && abs((session.footFrame?.delta.y ?? 0) - 0.18) < 0.00001, "original forward lift")
        try await picture(tag + "-keyed")
        try await measured("clothCheck")
        try await act("clothZone.Hip / hem")
        try await act("clothLocal")
        try expect(session.fitLocal && session.fitRegion == .hem, "local adjustment")
        try await measured("clothPreview")
        if let trial = session.clothing?.trial, let source = session.sourcePiece {
            try expect((trial.regions[.hem]?.count ?? 0) < (source.regions[.hem]?.count ?? 0), "targeted improvement")
            print("STUDIO CLOTHING \(tag) local hem \(source.crossed) -> \(trial.crossed)")
        } else {
            try expect(session.attemptedFit && !session.showingFit, "no unsafe trial")
            print("STUDIO CLOTHING \(tag) local hem withheld")
        }
        try await act("clothCancel")
        try await settle()
        try expect(session.recipe == prior && !session.canUndo && session.timelineFrame == 36, "cancel")
        try await measured("clothCheck")
        try await act(left ? "clothZone.Hip / hem" : "clothZone.Left sleeve")
        try await picture(tag + "-source")
        let before = session.image?.dataProvider?.data
        try await measured("clothPreview")
        guard let check = session.clothing, let a = session.sourcePiece, let b = check.trial,
              b.crossed < a.crossed, b.lengthMM < a.lengthMM, a.trim.crossed >= b.trim.crossed,
              (b.regions[.hem]?.count ?? 0) < (a.regions[.hem]?.count ?? 0) else {
            throw PolyCoreError.invalidOperation("No verified improvement on \(tag).")
        }
        print("STUDIO CLOTHING \(tag) F\(check.frame) fabric \(a.fabric) -> \(b.fabric) trim \(a.trim) -> \(b.trim) moved \(check.moved) max \(check.maximumMM) mm")
        try await picture(tag + "-adjusted")
        guard let before, let after = session.image?.dataProvider?.data, !CFEqual(before, after) else {
            throw PolyCoreError.invalidOperation("No visible change to the garment.")
        }
        try expect(!session.save() && session.recipe == prior && !session.canUndo, "isolated preview")
        try await act("clothSource")
        try await settle()
        guard let source = session.image?.dataProvider?.data, CFEqual(before, source) else {
            throw PolyCoreError.invalidOperation("Source pixels changed.")
        }
        try await act("clothAdjusted")
        try await settle()
        try await checkRange(tag, prior: prior, folder: folder, invalidate: true, press: press, picture: picture, settle: settle)
        try await act("clothCancel")
        try await settle()
        try expect(!session.canUndo && session.recipe == prior && session.timelineFrame == 36, "discard trial")
        try await measured("clothCheck")
        try await measured("clothPreview")
        try await checkRange(tag, prior: prior, folder: folder, invalidate: false, press: press, picture: picture, settle: settle)
        try await act("clothApply")
        let applied = session.recipe
        var reset = applied
        reset.motionFit = prior.motionFit
        try expect(reset == prior && applied != prior && applied.motionFit == check.replacement, "only selected fit changed")
        try await act("undo")
        try expect(session.recipe == prior && !session.canUndo, "single undo")
        try await act("redo")
        try expect(session.recipe == applied, "redo")
        try await act("save")
        try await act("undo")
        try await act("open")
        try await settle()
        try expect(session.recipe == applied && !session.isEdited && !session.canUndo, "reopen")
        session.seekTimeline(36)
        try await settle()
        try await measured("clothCheck")
        try expect(session.sourcePiece?.fabric == b.fabric && session.sourcePiece?.trim == b.trim, "reopened surfaces")
        try await act("clothFull")
        try await picture(tag + "-reopened")
        try await act("clothCancel")
        try await settle()
    }

    private func checkStep(_ tag: String, prior: StudioCharacter,
                           press: @MainActor (String, Bool, Bool) async throws -> Void,
                           picture: @MainActor (String) async throws -> Void,
                           settle: @MainActor () async throws -> Void) async throws {
        func expect(_ result: Bool, _ message: String) throws {
            if !result { throw PolyCoreError.invalidOperation("Leg check failed at \(message)") }
        }
        func act(_ name: String) async throws { try await press(name, false, false) }
        func adjust(_ name: String, _ amount: Int) async throws {
            for _ in 0..<abs(amount) { try await press("control." + name, amount > 0, amount < 0) }
        }
        func pin(_ time: Int) async throws {
            session.seekTimeline(time)
            try await act("poseEdit")
            try await act("poseZero")
            try await act("poseApply")
            try expect(session.poseKey?.cue.isSource == true, "source anchor")
        }
        let left = tag == "Mira", leg = left ? "leftLeg" : "rightLeg", foot = left ? "leftFoot" : "rightFoot"
        if !session.poseRegion.lowerBody { try await act("posePage.Legs & feet") }
        try await act("region." + leg)
        try await settle()
        let last = session.frameCount
        try expect(session.poseKeys.isEmpty && prior.poseKeys(.rightWrist, last: last).count == 3
                   && prior.poseKeys(.head, last: last).count == 2, "prior performance")
        session.angle = left ? 48 : -48
        session.seekTimeline(36)
        try await picture(tag + "-before")
        let source = session.image?.dataProvider?.data
        try await act("poseEdit")
        try await adjust("Step height", 3)
        try await act("posePrev")
        try expect(!session.save() && session.recipe == prior, "isolated trial")
        try await act("poseCancel")
        try expect(session.timelineFrame == 36 && !session.canUndo, "cancel")
        try await pin(12)
        try await pin(48)
        session.seekTimeline(35)
        try await act("poseEdit")
        try await adjust("Step height", 6)
        try await adjust("Forward", 3)
        try await adjust("Outward", 2)
        try await act("poseApply")
        let early = session.recipe
        try await act("poseEdit")
        session.seekTimeline(48)
        try expect(session.poseDestinationTaken, "collision")
        session.applyPoseKey()
        try expect(session.poseTrial != nil && session.recipe == early, "occupied destination")
        try await act("poseCancel")
        try await act("poseEdit")
        try await act("poseNext")
        try await picture(tag + "-step")
        try expect(abs((session.footFrame?.delta.y ?? 0) - 0.18) < 0.00001, "preview travel")
        try await act("poseApply")
        let moved = session.recipe
        try expect(session.poseKeys.map(\.frame) == [12,36,48], "retime")
        try await act("undo")
        try expect(session.recipe == early, "one retime undo")
        try await act("redo")
        try expect(session.recipe == moved, "redo")
        try await settle()
        guard let source, let after = session.image?.dataProvider?.data, !CFEqual(source, after) else {
            throw PolyCoreError.invalidOperation("Leg did not change the displayed image.")
        }
        try await act("poseSource")
        try await picture(tag + "-compare")
        guard let image = session.image?.dataProvider?.data, CFEqual(source, image) else {
            throw PolyCoreError.invalidOperation("Leg source comparison changed pixels.")
        }
        try await act("poseClear")
        try expect(session.recipe == prior, "clear")
        try await act("undo")
        try await act("poseDelete")
        try expect(session.poseKeys.map(\.frame) == [12,48], "delete")
        try await act("undo")
        try expect(session.recipe == moved, "restore")
        try await act("region." + foot)
        try await pin(12)
        try await pin(48)
        session.seekTimeline(36)
        try await act("poseEdit")
        try await adjust("Heel up", left ? -3 : 3)
        try await adjust("Turn out", 2)
        try await picture(tag + "-foot")
        try await act("poseApply")
        let both = session.recipe
        var cleared = both
        for region in StudioCharacter.PoseRegion.allCases where region.lowerBody {
            try cleared.editPose(.clear, region: region, frame: 0, last: last)
        }
        try expect(cleared == prior, "clothing, pose, hands and face")
        session.portrait = false
        session.angle = left ? 28 : -28
        session.refresh()
        try await picture(tag + "-full")
        try await act("clip")
        try await act("motion.walk")
        try await act("poseKeys")
        try await act("region." + leg)
        try await settle()
        let track = session.footTrack
        guard let free = track.lastIndex(where: { $0.influence == 1 }),
              let held = track.firstIndex(where: { $0.protected && $0.influence == 0 }) else {
            throw PolyCoreError.invalidOperation("Walk has no plant or swing.")
        }
        session.seekTimeline(free)
        try await act("poseEdit")
        try await adjust("Step height", 4)
        try await act("poseApply")
        try await picture(tag + "-swing")
        try expect((session.footFrame?.delta.y ?? 0) > 0.119, "swing")
        session.seekTimeline(held)
        try await picture(tag + "-plant")
        try expect(session.footFrame?.protected == true && session.footFrame?.delta == .zero, "plant")
        print("STUDIO LEG \(tag) Walk swing F\(free) protected F\(held) count \(track.filter(\.protected).count)/\(track.count)")
        try await act("undo")
        try await act("undo")
        try await settle()
        try expect(session.recipe == both, "Wave restored")
        try await act("save")
        try await act("poseClear")
        try await act("open")
        try await settle()
        try expect(session.recipe == both && !session.isEdited && !session.canUndo, "save and reopen")
        print("STUDIO LEG \(tag) Wave 0...\(last), \(leg) and \(foot) F12/36/48")
    }

    private func replayShapeDrag(_ part: StudioCharacter.BodyFeature, _ points: CGFloat, side: CGFloat = 1,
                                 cancel: Bool = false, pause: Bool = false, returnToStart: Bool = false,
                                 fine: Bool = false, pictureName: String? = nil,
                                 picture: @MainActor (String) async throws -> Void) async throws {
        func findCanvas(_ view: NSView) -> StudioBodyCanvas? {
            if let pad = view as? StudioBodyCanvas { return pad }
            for child in view.subviews {
                if let pad = findCanvas(child) { return pad }
            }
            return nil
        }
        // Send events to the actual AppKit receiver. No system input or
        // window activation. A cancelled mouse-up must be harmless.
        guard let window, let content = window.contentView, let canvas = findCanvas(content) else {
            throw PolyCoreError.invalidOperation("Missing native shape map.")
        }
        let p = canvas.convert(canvas.marker(part, side: side), to: nil)
        if session.editingFigure {
            guard let mark = canvas.projected?[part], session.widthMarkers[part] == mark,
                  session.angle == 0, session.portrait, !session.animated,
                  content.hitTest(content.convert(p, from: nil)) === canvas else {
                throw PolyCoreError.invalidOperation("Missing projected body hit target.")
            }
        }
        func event(_ type: NSEvent.EventType, _ travel: CGFloat) throws -> NSEvent {
            let x = p.x + (part.horizontal ? travel * side : 0)
            let y = p.y + (part.horizontal ? 0 : (part == .knee ? travel : -travel))
            guard let e = NSEvent.mouseEvent(with: type, location: .init(x: x, y: y), modifierFlags: fine ? [.shift] : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else {
                throw PolyCoreError.invalidOperation("Missing mouse event.")
            }
            return e
        }
        canvas.mouseDown(with: try event(.leftMouseDown, 0))
        guard session.bodyPart == part else {
            throw PolyCoreError.invalidOperation("Shape handle missed " + part.rawValue)
        }
        canvas.mouseDragged(with: try event(.leftMouseDragged, points * 0.4))
        if pause { try await Task.sleep(for: .milliseconds(560)) }
        canvas.mouseDragged(with: try event(.leftMouseDragged, points))
        if let pictureName { try await picture(pictureName) }
        if cancel {
            guard let escape = NSEvent.keyEvent(with: .keyDown, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) else {
                throw PolyCoreError.invalidOperation("Missing Escape event.")
            }
            canvas.keyDown(with: escape)
        }
        canvas.mouseUp(with: try event(.leftMouseUp, returnToStart ? 0 : points))
        guard session.draggingBody == nil else {
            throw PolyCoreError.invalidOperation("Shape gesture did not finish.")
        }
        // End the event turn before dispatching another action.
        // SwiftUI publishes the new Undo/Redo button states after mouse-up.
        try await Task.sleep(for: .milliseconds(140))
        print("STUDIO BODY drag \(part.rawValue) side \(side) points \(points) cancel \(cancel) value \(session.recipe[shape: part])")
    }

    private func checkArm(_ tag: String, prior: StudioCharacter, folder: URL,
                          press: @MainActor (String, Bool, Bool) async throws -> Void,
                          picture: @MainActor (String) async throws -> Void,
                          settle: @MainActor () async throws -> Void) async throws {
        func act(_ name: String) async throws { try await press(name, false, false) }
        func expect(_ ok: Bool, _ message: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Arm review failed at \(message). " + session.error) }
        }
        try expect(prior.motionFit?.clip == .wave, "dressed Wave input")
        try await act("Wardrobe")
        try await act("armStart")
        try await settle()
        try expect(session.armTrial?.unchanged == true && !session.showingFit, "no automatic pose")
        try await act("armSide.Right arm")
        try await press("control.Wrist bend", true, false)
        try await settle()
        try expect(session.armTrial?.left == false && session.armTrial?.bend != 0 && session.recipe == prior, "right wrist")
        try await act("armReset")
        try expect(session.armTrial?.unchanged == true, "reset")
        try await act("armFour")
        try await settle()
        try await act("armCheck")
        try await act("wearStop")
        try expect(!session.checkingFit && !session.reviewingFit && session.recipe == prior, "cancel scan")
        try await act("armStart")
        try await settle()
        try await act("armFour")
        try await act("armCancel")
        try expect(!session.reviewingFit && session.recipe == prior && !session.canUndo, "cancel trial")
        try await act("armStart")
        try await settle()
        let last = session.frameCount
        try expect(session.inspectionFrame == 36 && session.armStops.contains(36), "key frame")
        try await act("armEight")
        try await picture(tag + "-trial")
        guard let trial = session.armTrial, trial.left, trial.lift == 8, trial.bend == 0 else {
            throw PolyCoreError.invalidOperation("Missing lift.")
        }
        let adjusted = try prior.adjustingArm(trial, last: last)
        let start = ContinuousClock.now
        try await act("armCheck")
        while session.checkingFit && ContinuousClock.now - start < .seconds(240) {
            try await Task.sleep(for: .milliseconds(120))
        }
        guard let review = session.wearReview else { throw PolyCoreError.invalidOperation("Missing arm comparison. " + session.error) }
        print("STUDIO ARM \(tag) \(review.rows.count) frames in \(ContinuousClock.now - start)")
        try expect(review.rows.map(\.number) == Array(0...last) && session.recipe == prior, "coverage")
        try expect(review.rows[35...37].allSatisfy { $0.after.arm == 0 && $0.before.arm > 0 && !$0.worse },
                   "clear selected forearm and hand without new increases")
        var csv = ["frame,poseOrHandKey,arm0,arm1,fabric0,fabric1,trim0,trim1,exposed0,exposed1,near0,near1,x0,y0,z0,x1,y1,z1,worse"]
        for row in review.rows {
            let a = row.before, b = row.after
            guard let u = a.focus, let v = b.focus else { throw PolyCoreError.invalidOperation("Missing wrist point.") }
            csv.append("\(row.number),\(session.armStops.contains(row.number)),\(a.arm),\(b.arm),\(a.fabric),\(b.fabric),\(a.trim),\(b.trim),\(a.exposed),\(b.exposed),\(a.near),\(b.near),\(u.x),\(u.y),\(u.z),\(v.x),\(v.y),\(v.z),\(row.worse)")
        }
        try csv.joined(separator: "\n").write(to: folder.appendingPathComponent(tag + "-arm.csv"), atomically: true, encoding: .utf8)
        if !review.warnings.isEmpty {
            try await act("armWarning")
            try expect(session.wearFrame?.worse == true, "warning jump")
            session.seekArm(36)
        }
        try await act("armPrev")
        for f in 35...37 {
            if f != 35 { try await act("armNext") }
            try await act("arm.Before")
            let focus = session.focusPoint, angle = session.angle
            try await picture(tag + "-f\(f)-before")
            session.applyArm()
            try expect(session.recipe == prior, "before blocks apply")
            try await act("arm.After")
            try await picture(tag + "-f\(f)-after")
            try expect(session.focusPoint == focus && session.angle == angle && session.inspectionFrame == f &&
                       session.showingFit && session.recipe == prior && !session.canUndo, "fixed frame \(f)")
        }
        try expect(!session.save(), "trial cannot save")
        try await act("armApply")
        try expect(session.recipe == adjusted && !session.reviewingFit && session.recipe.motionFit == prior.motionFit, "apply")
        try await act("undo")
        try expect(session.recipe == prior && !session.canUndo, "one undo")
        try await act("redo")
        try expect(session.recipe == adjusted, "redo")
        try await act("save")
        try await act("undo")
        try await act("open")
        try await picture(tag + "-reopened")
        try expect(session.recipe == adjusted && !session.isEdited && !session.canUndo, "reopen")
    }

    private func checkWear(_ tag: String, prior: StudioCharacter, folder: URL,
                           press: @MainActor (String, Bool, Bool) async throws -> Void,
                           picture: @MainActor (String) async throws -> Void,
                           settle: @MainActor () async throws -> Void) async throws {
        func act(_ name: String) async throws { try await press(name, false, false) }
        func expect(_ ok: Bool, _ message: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Dressed fit failed at \(message). " + session.error) }
        }
        func run(_ button: String) async throws -> StudioCharacter.WearReview {
            let start = ContinuousClock.now
            try await act(button)
            while session.checkingFit && ContinuousClock.now - start < .seconds(220) {
                try await Task.sleep(for: .milliseconds(120))
            }
            guard let review = session.wearReview else {
                throw PolyCoreError.invalidOperation("No dressed review. " + session.error)
            }
            try await settle()
            print("STUDIO WEAR \(tag) \(review.rows.count) of \(review.last + 1) in \(ContinuousClock.now - start), moved \(review.moved) max \(review.maximumMM) trim \(review.trimMM)")
            return review
        }
        try expect(prior.hasBodyProfile && prior.hasContours, "shaped source")
        try await act("Wardrobe")
        try await picture(tag + "-start")
        try await act("wearStart")
        try await act("wearStop")
        try expect(session.recipe == prior && !session.checkingFit && !session.reviewingFit, "cancel scan")
        let sample = try await run("wearStart")
        try expect(sample.rows.count < sample.last + 1 && !session.save(), "sample coverage and preview isolation")
        let review = try await run("wearAll")
        try expect(review.rows.count == review.last + 1 && session.recipe == prior && !session.canUndo, "all frames")
        var csv = ["frame,training,fabric0,fabric1,trim0,trim1,exposed0,exposed1,near0,near1,length0MM,length1MM,angle,worse"]
        for row in review.rows {
            let a = row.before, b = row.after
            csv.append("\(row.number),\(review.training.contains(row.number)),\(a.fabric),\(b.fabric),\(a.trim),\(b.trim),\(a.exposed),\(b.exposed),\(a.near),\(b.near),\(a.lengthMM),\(b.lengthMM),\(a.angle),\(row.worse)")
        }
        try csv.joined(separator: "\n").write(to: folder.appendingPathComponent(tag + "-wear.csv"), atomically: true, encoding: .utf8)
        guard let fit = review.fit, sample.fit == fit else { throw PolyCoreError.invalidOperation("No consistent clip correction.") }
        try await act("wearPeak")
        try expect(session.inspectionFrame == review.peak.number, "peak")
        if !review.warnings.isEmpty {
            try await act("wearWarning")
            try expect(session.wearFrame?.worse == true, "regression jump")
        }
        try await act("wearExposed")
        try expect(session.inspectionFrame == review.exposedPeak.number, "exposure")
        for (label, row) in [("exposed", review.exposedPeak), ("wave36", review.rows[36])] {
            session.inspectWear(row)
            try await act("wear.Before")
            let focus = session.focusPoint, angle = session.angle
            try await picture(tag + "-" + label + "-before")
            try await act("wear.After")
            try await picture(tag + "-" + label + "-after")
            try expect(session.showingFit && session.focusPoint == focus && session.angle == angle
                       && session.inspectionFrame == row.number && session.recipe == prior, "fixed comparison")
        }
        try await act("wearApply")
        var applied = prior
        applied.motionFit = fit
        try expect(session.recipe == applied && !session.reviewingFit && session.isEdited, "explicit apply")
        try await act("undo")
        try expect(session.recipe == prior && !session.canUndo, "one undo")
        try await act("redo")
        try expect(session.recipe == applied, "redo")
        try await act("Body")
        try await act("shapeView.Profile")
        try await settle()
        try await replayShapeDrag(.hipDepth, -9, cancel: true, picture: picture)
        try expect(session.recipe == applied, "cancel restores fit")
        try await replayShapeDrag(.hipDepth, -9, picture: picture)
        try expect(session.recipe.motionFit == nil && session.recipe != prior, "changed body invalidates")
        try await act("undo")
        try expect(session.recipe == applied, "undo shape")
        session.field(\.speed).wrappedValue = prior.speed == 1 ? 1.1 : 1
        try expect(session.recipe.motionFit == nil, "motion invalidation")
        try await act("undo")
        try expect(session.recipe == applied, "undo timing")
        try await act("save")
        try await act("Wardrobe")
        try await act("wearReset")
        try expect(session.recipe == prior, "reset")
        try await act("open")
        try await picture(tag + "-reopened")
        try expect(session.recipe == applied && !session.isEdited && !session.canUndo, "reopen")
    }

    private func checkFigure(_ tag: String, prior: StudioCharacter, folder: URL,
                             press: @MainActor (String, Bool, Bool) async throws -> Void,
                             picture: @MainActor (String) async throws -> Void,
                             settle: @MainActor () async throws -> Void) async throws {
        typealias Part = StudioCharacter.BodyFeature
        func act(_ name: String) async throws { try await press(name, false, false) }
        func expect(_ ok: Bool, _ why: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("\(tag) on-figure check failed at \(why).") }
        }
        func drag(_ part: Part, _ points: CGFloat, side: CGFloat, cancel: Bool = false, back: Bool = false,
                  fine: Bool = false, capture: Bool = false) async throws {
            try await settle()
            let before = session.widthMarkers[part]
            let start = ContinuousClock.now
            try await replayShapeDrag(part, points, side: side, cancel: cancel, returnToStart: back,
                                      fine: fine, pictureName: capture ? tag + "-draft" : nil, picture: picture)
            try await settle()
            guard let a = before, let b = session.widthMarkers[part] else {
                throw PolyCoreError.invalidOperation("No projected width.")
            }
            let dx = (b.positive.x - a.positive.x) - (b.negative.x - a.negative.x)
            print("STUDIO WIDTH \(tag) \(part) \(a) → \(b) span dx \(dx), replay \(ContinuousClock.now - start)")
            if back || cancel || session.bodyLocks.contains(part) {
                try expect(a == b, "unchanged \(part)")
            } else {
                try expect(dx * Double(points) > 0, "projected direction \(part)")
            }
        }
        try await act("Body")
        try await act("shapeView.Front")
        session.angle = 45
        session.refresh()
        try await act("figureEdit")
        try await picture(tag + "-before")
        try expect(session.widthMarkers.count == 3 && !session.canUndo && session.recipe == prior, "initial figure")
        let initial = session.bodyDimensions
        try await act("figureMarkers")
        try await picture(tag + "-clean-before")
        try await act("figureMarkers")
        try await drag(.waist, 18, side: -1, cancel: true, capture: true)
        try expect(session.recipe == prior && !session.canUndo && prior.hasGarmentFit, "cancel restores fit")
        try await drag(.shoulders, -60, side: 1)
        let shoulders = session.recipe
        try expect(!shoulders.hasGarmentFit && !shoulders.sameCut(as: prior), "invalidate previous correction")
        try await act("undo")
        try await settle()
        try expect(session.recipe == prior && !session.canUndo, "one undo restores fit")
        try await drag(.shoulders, 9, side: -1, back: true)
        try expect(session.canRedo && session.recipe == prior, "return to origin preserves redo")
        try await act("redo")
        try await settle()
        try expect(session.recipe == shoulders, "redo width")
        try await act("width.Waist")
        try await act("bodyLock")
        try await drag(.waist, 13, side: 1)
        try expect(session.recipe == shoulders && session.bodyLocks.contains(.waist), "locked width")
        try await act("bodyLock")
        try await drag(.waist, 24, side: 1, fine: true)
        try expect(abs(session.recipe[shape: .waist] - prior[shape: .waist] - 0.125) < 1e-8, "fine input")
        try await act("undo")
        try await drag(.waist, 60, side: -1)
        try await drag(.hips, -60, side: -1)
        var edited = session.recipe
        var expected = prior
        expected.clearGarmentFits()
        var rows = ["feature,prior_cm,edited_cm,setting"]
        for part in Part.figure {
            expected[shape: part] += part == .waist ? 1.25 : -1.25
            guard let a = initial[part], let b = session.bodyDimensions[part] else {
                throw PolyCoreError.invalidOperation("Missing measurement.")
            }
            try expect((b - a) * (part == .waist ? 1 : -1) > 0, "rest width \(part)")
            rows.append("\(part.rawValue),\(a*100),\(b*100),\(edited[shape: part])")
        }
        try expect(edited == expected, "only chosen widths and fits changed")
        try await drag(.hips, 12, side: 1, cancel: true)
        try await act("resetPart")
        var reset = edited
        reset[shape: .hips] = 0
        try expect(session.recipe == reset, "reset selected width")
        try await act("undo")
        try await picture(tag + "-after")
        try expect(session.recipe == edited, "undo reset")
        try await act("figureMarkers")
        try await picture(tag + "-clean-after")
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_HEM"] == "1" {
            try await act("hemReview")
            try await settle()
            try expect(session.hemTrial != nil && !session.save() && session.recipe == edited, "preview isolation")
            try await act("hemLess")
            try await act("hemCancel")
            try await settle()
            try expect(session.hemTrial == nil && session.recipe == edited && !session.animated, "cancel hem")
            try await act("hemReview")
            try await settle()
            if tag == "Mira" {
                try await act("hemReset")
                try await act("hemMore")
                try await act("hemMore")
                try await act("hemAngle.Left")
            }
            try await act("hemView.Current")
            try await picture(tag + "-hem-before")
            try expect(session.recipe == edited && session.hemSample?.number == 36, "current hem frame")
            try await act("hemView.Adjusted")
            try await picture(tag + "-hem-after")
            for frame in [35, 37, 36] {
                session.updateHem(frame: frame)
                try await settle()
                guard let row = session.hemSample, row.number == frame, row.after.fabric == 0,
                      row.after.trim < row.before.trim, !row.worse else {
                    throw PolyCoreError.invalidOperation("Unexpected hem counts at frame \(frame)")
                }
                print("STUDIO HEM \(tag) F\(frame) trim \(row.before.trim) → \(row.after.trim), exposure \(row.before.exposed) → \(row.after.exposed)")
            }
            let original = edited
            edited.hemRoomMM = tag == "Mira" ? 2 : 6
            try await act("hemApply")
            try await settle()
            try expect(session.recipe == edited && session.hemTrial == nil, "only hem changed")
            try await act("undo")
            try expect(session.recipe == original, "undo hem")
            try await act("redo")
            try await settle()
            try expect(session.recipe == edited, "redo hem")
        }
        try await act("figureDone")
        try expect(!session.editingFigure && session.angle == 45 && session.widthMarkers.isEmpty, "restore orbit")
        try await act("save")
        try await act("undo")
        try await act("open")
        try await settle()
        try expect(session.recipe == edited && !session.canUndo && !session.isEdited, "save and reopen")
        try await act("figureEdit")
        try await picture(tag + "-reopened")
        try await act("shapeView.Profile")
        try await picture(tag + "-profile")
        try expect(!session.editingFigure && session.showingDepth, "profile diagram")
        try await act("profilePreview.Wave")
        try await settle()
        session.scrubProfile(36)
        try await picture(tag + "-wave36")
        try expect(session.bodySample == 36 && session.recipe == edited && !session.isEdited, "scrub Wave")
        try await act("profilePreview.Neutral")
        try await act("shapeView.Front")
        try await picture(tag + "-map")
        try rows.joined(separator: "\n").write(to: folder.appendingPathComponent(tag + "-widths.csv"),
                                               atomically: true, encoding: .utf8)
        print("STUDIO FIGURE \(tag) both sides, history, reset, lock, fitted garment, reopen and Wave passed")
    }

    private func checkBodyProfile(_ tag: String, prior: StudioCharacter, folder: URL,
                                  press: @MainActor (String, Bool, Bool) async throws -> Void,
                                  picture: @MainActor (String) async throws -> Void,
                                  settle: @MainActor () async throws -> Void) async throws {
        typealias Part = StudioCharacter.BodyFeature
        func act(_ name: String) async throws { try await press(name, false, false) }
        func expect(_ ok: Bool, _ label: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Body profile failed at \(label).") }
        }
        try await act("Body")
        try await act("shapeView.Profile")
        try await picture(tag + "-before")
        try expect(prior.hasContours && !prior.hasBodyProfile && session.recipe == prior, "source")
        let before = session.bodyDimensions
        try await replayShapeDrag(.chestDepth, 32, cancel: true, picture: picture)
        try expect(session.recipe == prior && !session.canUndo, "cancel restores motion fit")
        try await replayShapeDrag(.chestDepth, 36, side: -1, pause: true, picture: picture)
        let chest = session.recipe
        try expect(!chest.hasGarmentFit && chest[shape: .chestDepth] == 0.75, "back handle")
        try await picture(tag + "-chest")
        for part in [Part.waistDepth, .hipDepth] {
            try expect(before[part] == session.bodyDimensions[part], "isolated chest edit")
        }
        try await act("undo")
        try expect(session.recipe == prior && !session.canUndo, "one undo restores fit")
        try await replayShapeDrag(.waistDepth, -21, returnToStart: true, picture: picture)
        try expect(session.recipe == prior && session.canRedo, "no motion keeps redo")
        try await act("redo")
        try expect(session.recipe == chest, "redo")
        try await act("bodyLock")
        try await replayShapeDrag(.waistDepth, 22, picture: picture)
        try expect(session.recipe == chest && session.bodyLocks.contains(.waistDepth), "lock")
        try await act("bodyLock")
        try await replayShapeDrag(.waistDepth, -27, picture: picture)
        try await act("resetPart")
        try expect(session.recipe == chest, "reset one band")
        try await act("undo")
        try await replayShapeDrag(.hipDepth, 30, picture: picture)
        let edited = session.recipe
        try expect(edited[shape: .hipDepth] == 0.625 && edited[shape: .waistDepth] == -0.5625, "front handles")
        try await picture(tag + "-profile")
        var report = ["feature,prior_cm,edited_cm,setting"]
        for part in Part.allCases {
            guard let a = before[part], let b = session.bodyDimensions[part] else {
                throw PolyCoreError.invalidOperation("No measured \(part.rawValue).")
            }
            report.append("\(part.rawValue),\(a*100),\(b*100),\(edited[shape: part])")
            if part.isDepth { try expect((b-a) * edited[shape: part] > 0, "direction") }
            else { try expect(abs(a-b) < 1e-9, "preserve " + part.rawValue) }
        }
        try report.joined(separator: "\n").write(to: folder.appendingPathComponent(tag + "-profile.csv"),
                                                 atomically: true, encoding: .utf8)
        var clean = prior
        clean.clearGarmentFits()
        var cleared = edited
        for part in Part.profile { cleared[shape: part] = 0 }
        try expect(cleared == clean, "pose, expression, contours and hands")
        try await act("save")
        try await act("resetPart")
        try await act("shapeView.Front")
        try await act("open")
        try await settle()
        try expect(session.recipe == edited && !session.isEdited && !session.canUndo, "reopen")
        try await picture(tag + "-front")
        try await act("shapeView.Profile")
        try await picture(tag + "-reopened")
        try await act("profilePreview." + edited.motion.title)
        try await settle()
        for frame in [15, 36] {
            session.scrubProfile(frame)
            try await picture(tag + "-wave" + String(frame))
            try expect(session.animated && session.bodySample == frame && session.recipe == edited, "scrub frame")
        }
        try await act("profilePreview.Neutral")
        try await settle()
        try expect(!session.animated && session.recipe == edited && !session.isEdited, "neutral leaves pose intact")
        print("STUDIO PROFILE \(tag) native profile handles, measurements, lock, reset, history, reopen, neutral and motion passed")
    }

    private func checkPortrait(_ tag: String, prior: StudioCharacter,
                               press: @MainActor (String, Bool, Bool) async throws -> Void,
                               picture: @MainActor (String) async throws -> Void,
                               settle: @MainActor () async throws -> Void) async throws {
        typealias Pin = StudioCharacter.FacePin
        func act(_ id: String) async throws { try await press(id, false, false) }
        func expect(_ ok: Bool, _ why: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("\(tag) face sculpt failed at \(why). " + session.error) }
        }
        func find(_ v: NSView) -> StudioContourCanvas? {
            if let canvas = v as? StudioContourCanvas, canvas.projected != nil { return canvas }
            for item in v.subviews { if let canvas = find(item) { return canvas } }
            return nil
        }
        func drag(_ pin: Pin, _ dx: CGFloat, escape: Bool = false, back: Bool = false, fine: Bool = false) async throws {
            try await settle()
            guard let window, let content = window.contentView, let canvas = find(content),
                  let mark = session.portraitMarks[pin], canvas.projected?[pin.rawValue] != nil else {
                throw PolyCoreError.invalidOperation("Missing \(pin) on \(tag). \(session.portraitMarks.keys)")
            }
            let p = canvas.convert(canvas.marker(pin.rawValue), to: nil)
            let w = canvas.bounds.width
            try expect(abs(p.x - canvas.convert(NSPoint.zero, to: nil).x - mark.point.x * w) < 0.01, "projection")
            try expect((mark.point.x > 0.5) == (pin.profile || pin.left), "anatomical side")
            try expect(content.hitTest(content.convert(p, from: nil)) === canvas, "portrait handle hit test")
            func event(_ type: NSEvent.EventType, _ t: CGFloat) throws -> NSEvent {
                guard let e = NSEvent.mouseEvent(with: type, location: .init(x: p.x + t*dx, y: p.y),
                    modifierFlags: fine ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                else { throw PolyCoreError.invalidOperation("Missing portrait input.") }
                return e
            }
            canvas.mouseDown(with: try event(.leftMouseDown, 0))
            canvas.mouseDragged(with: try event(.leftMouseDragged, 0.4))
            try expect(session.sculpting && session.activePin == pin, "selected pin")
            try await Task.sleep(for: .milliseconds(175))
            canvas.mouseDragged(with: try event(.leftMouseDragged, 1))
            if escape {
                guard let key = NSEvent.keyEvent(with: .keyDown, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
                else { throw PolyCoreError.invalidOperation("Missing Escape.") }
                canvas.keyDown(with: key)
            }
            canvas.mouseUp(with: try event(.leftMouseUp, back ? 0 : 1))
            try await settle()
            try expect(!session.sculpting && session.portraitLocked, "portrait camera lock")
            guard let after = session.portraitMarks[pin] else { throw PolyCoreError.invalidOperation("Lost landmark.") }
            let mm = 1000 * simd_distance(mark.position, after.position)
            print("STUDIO PIN \(tag) \(pin) dx \(dx) fine \(fine) vertex \(mark.vertexID) → \(after.vertexID) uv \(mark.point) → \(after.point), travel \(mm) mm")
            if escape || back { try expect(mm < 0.001, "restored handle") }
            else if pin.profile {
                try expect(mark.vertexID == after.vertexID && (after.point.x - mark.point.x) * dx > 0
                           && (after.position.z - mark.position.z) * dx > 0 && mm > 0.2, "anchored profile movement")
                print("STUDIO PROFILE \(tag) \(pin) pixels \((after.point.x - mark.point.x) * w), same vertex \(mark.vertexID == after.vertexID)")
            } else if session.contourSide != "Linked" {
                try expect(mark.vertexID == after.vertexID && (after.point.x - mark.point.x) * dx > 0 && mm > 0.2, "handle follows skin")
            }
        }
        try await act("Face")
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_STUDY"] == "1" {
            try await act("portraitStudy")
            try await settle()
            let original = session.recipe
            try expect(original.version == 9 && original.portraitStudy == true, "opt in")
            try await act("portraitEdit")
            try await settle()
            session.depthDrag = true
            session.heldCheek = "Right"
            try await drag(.leftCheek, 17, escape: true)
            try expect(original == session.recipe, "cancel depth")
            try await drag(.leftCheek, 17)
            let moved = session.recipe
            try expect(moved[contour: true].cheekDepth > 0 && moved[contour: false] == original[contour: false], "protected cheek")
            try await act("undo")
            try await settle()
            try expect(session.recipe == original, "single undo")
            try await act("redo")
            try await settle()
            try expect(session.recipe == moved, "redo")
            session.turnPortrait(35)
            try await settle()
            try expect(session.portraitMarks[.leftCheek] != nil, "oblique landmark")
            try await act("portraitDone")
            try await act("save")
            try await act("undo")
            try await act("open")
            try await settle()
            try expect(session.recipe == moved, "reopen sculpt")
            return
        }
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_SIDE"] == "1" {
            try await act("facePage.Profile")
            session.zoom = 1.45
            session.refresh()
            try await picture(tag + "-clean-before")
            try await act("portraitEdit")
            try await picture(tag + "-before")
            try expect(session.editingProfile && session.angle == -90 && session.recipe == prior, "locked original")
            let side = session.contourSide
            try await drag(.nose, 24)
            let first = session.recipe
            try expect(first.faceDepth.nose > 0.6 && first.faceDepth.chin == 0, "nose in isolation")
            try await act("undo")
            try expect(session.recipe == prior && !session.canUndo, "one drag, one undo")
            try await drag(.chin, -15, escape: true)
            try await drag(.nose, -13, back: true)
            try await act("portraitHair")
            try await picture(tag + "-exposed")
            try expect(session.hidePortraitHair && session.portraitMarks.count == 2, "exposed profile")
            try expect(session.recipe == prior && session.canRedo && !session.canUndo, "cancel and hair preserve redo")
            try await act("redo")
            try expect(session.recipe == first, "redo nose")
            try await drag(.chin, -22, fine: true)
            let fine = session.recipe.faceDepth.chin
            try await act("undo")
            try await act("portraitHair")
            try await drag(.chin, -22)
            let saved = session.recipe
            try expect(saved.faceDepth.nose == first.faceDepth.nose && saved.faceDepth.chin < -0.5
                       && abs(saved.faceDepth.chin - fine * 4) < 0.0001, "chin and Shift")
            try expect(session.contourSide == side && !session.hidePortraitHair, "front selection and hair")
            try await picture(tag + "-after")
            try await act("profileReset")
            try expect(session.recipe == prior, "only profile changed")
            try await act("undo")
            try expect(session.recipe == saved, "undo profile reset")
            try await act("portraitDone")
            try await picture(tag + "-clean-after")
            try await act("save")
            try await act("undo")
            try await act("open")
            try await settle()
            try expect(session.recipe == saved && !session.canUndo && !session.isEdited, "saved depth")
            session.angle = 45
            session.refresh()
            try await act("portraitEdit")
            try await picture(tag + "-reopened")
            try expect(session.portraitLocked && session.editingProfile && session.portraitMarks.count == 2, "side from orbit")
            try await act("portraitHair")
            try await act("portraitDone")
            try await settle()
            try expect(session.angle == 45 && !session.hidePortraitHair && session.portraitMarks.isEmpty, "restore camera and hair")
            try await act("facePage.Front")
            try await act("portraitEdit")
            try await settle()
            try expect(!session.editingProfile && session.portraitMarks.count == 4 && session.recipe == saved, "front preserved")
            try await act("portraitDone")
            print("STUDIO SIDE \(tag) nose, chin, hair, Escape, history, reset, save, reopen and return to front passed")
            return
        }
        try await act("facePage.Front")
        session.zoom = 1.45
        session.refresh()
        try await picture(tag + "-clean-before")
        try await act("portraitEdit")
        try await act("contourSide.Left")
        try await picture(tag + "-before")
        let original = session.portraitMarks
        try expect(original.count == 4 && session.recipe == prior, "unmodified preset")
        try await drag(.leftCheek, 24)
        let first = session.recipe
        try expect(first[contour: true].cheek > 0.6 && first[contour: false] == .init(), "one cheek")
        try expect(session.portraitMarks[.rightCheek] == original[.rightCheek], "opposite cheek")
        try await act("undo")
        try expect(session.recipe == prior && !session.canUndo, "single undo")
        try await drag(.rightJaw, 18, escape: true)
        try await drag(.leftCheek, 12, back: true)
        try expect(session.recipe == prior && session.canRedo && !session.canUndo, "cancel preserves redo")
        try await act("redo")
        try expect(session.recipe == first, "redo")
        try await drag(.leftJaw, 20)
        let left = session.recipe
        try await drag(.rightCheek, 20, fine: true)
        let fine = session.recipe[contour: false].cheek
        try expect(fine < 0 && fine > -0.3, "fine adjustment")
        try await act("undo")
        try await drag(.rightCheek, 20)
        try await drag(.rightJaw, 19)
        let saved = session.recipe
        try expect(saved[contour: true] == left[contour: true] && saved[contour: false].jaw < -0.5, "right only")
        try expect(abs(saved[contour: false].cheek - 4 * fine) < 0.0001, "Shift gain")
        var restored = saved
        restored[contour: true] = .init()
        restored[contour: false] = .init()
        try expect(restored == prior, "original expression, shape and hair")
        try await picture(tag + "-after")
        try await act("contourSide.Linked")
        try await drag(.leftJaw, 7)
        try expect(session.recipe.face != prior.face && session.recipe[contour: false] == saved[contour: false]
                   && session.recipe[contour: true] == saved[contour: true], "link retains asymmetry")
        try await act("undo")
        try expect(session.recipe == saved, "undo link")
        try await act("portraitDone")
        try await picture(tag + "-clean-after")
        try expect(!session.editingPortrait && session.portraitMarks.isEmpty, "unlocked")
        try await act("save")
        try await act("undo")
        try await act("open")
        try await settle()
        try expect(session.recipe == saved && !session.canUndo && !session.isEdited, "saved contours")
        session.angle = -45
        session.refresh()
        try await act("portraitEdit")
        try await picture(tag + "-reopened")
        try expect(session.portraitLocked && session.portraitMarks.count == 4, "front from orbit")
        try await act("portraitDone")
        try await settle()
        try expect(session.angle == -45 && session.portraitMarks.isEmpty, "orbit restored")
        print("STUDIO PORTRAIT \(tag) front handles, fine drag, cancel, undo, redo, link, save and reopen passed")
    }

    private func checkContour(_ tag: String, prior: StudioCharacter,
                           press: @MainActor (String, Bool, Bool) async throws -> Void,
                           picture: @MainActor (String) async throws -> Void,
                           settle: @MainActor () async throws -> Void) async throws {
        func act(_ id: String) async throws { try await press(id, false, false) }
        func expect(_ ok: Bool, _ label: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Contour check failed at \(label).") }
        }
        func find(_ v: NSView) -> StudioContourCanvas? {
            if let map = v as? StudioContourCanvas { return map }
            for item in v.subviews { if let found = find(item) { return found } }
            return nil
        }
        func drag(_ tip: Int, _ dx: CGFloat, cancel: Bool = false,
                  pause: Bool = false, back: Bool = false) async throws {
            guard let window, let content = window.contentView, let canvas = find(content),
                  canvas.pins.count == 4 else { throw PolyCoreError.invalidOperation("Missing rest-face map.") }
            let start = canvas.marker(tip)
            let p = canvas.convert(start, to: nil)
            func event(_ type: NSEvent.EventType, _ t: CGFloat) throws -> NSEvent {
                guard let e = NSEvent.mouseEvent(with: type, location: .init(x: p.x + t*dx, y: p.y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else {
                    throw PolyCoreError.invalidOperation("Missing contour input.")
                }
                return e
            }
            canvas.mouseDown(with: try event(.leftMouseDown, 0))
            canvas.mouseDragged(with: try event(.leftMouseDragged, 0.4))
            try expect(session.sculpting, "map received drag")
            if pause { try await Task.sleep(for: .milliseconds(550)) }
            canvas.mouseDragged(with: try event(.leftMouseDragged, 1))
            if cancel {
                guard let escape = NSEvent.keyEvent(with: .keyDown, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
                else { throw PolyCoreError.invalidOperation("Missing contour cancel event.") }
                canvas.keyDown(with: escape)
            }
            canvas.mouseUp(with: try event(.leftMouseUp, back ? 0 : 1))
            try expect(!session.sculpting, "finished gesture")
            try await Task.sleep(for: .milliseconds(180))
        }

        try await act("Face")
        try await act("facePage.Front")
        session.zoom = 1.25
        session.refresh()
        try await settle()
        try expect(!prior.hasContours && session.contourSide == "Linked", "legacy default")
        try await act("contourSide.Left")
        try await picture(tag + "-base")
        try await drag(0, 56, pause: true)
        let first = session.recipe
        try expect(first[contour: true].cheek == 0.875 && first[contour: false] == .init(), "left cheek")
        try await act("undo")
        try expect(session.recipe == prior && !session.canUndo, "single undo")
        try await drag(1, -38, cancel: true)
        try await drag(0, 35, back: true)
        try expect(session.recipe == prior && session.canRedo && !session.canUndo, "Escape and return preserve redo")
        try await act("redo")
        try expect(session.recipe == first, "redo")
        try await drag(1, 48)
        let left = session.recipe
        try expect(left[contour: true].jaw == 0.75, "left jaw")
        try await picture(tag + "-left")
        try await act("contourReset")
        try expect(session.recipe == prior, "reset left")
        try await act("undo")
        try await drag(2, 52)
        try expect(session.contourSide == "Right", "map picked right side")
        try await act("contourSide.Right")
        try await drag(3, 56)
        let saved = session.recipe
        try expect(saved[contour: false].cheek == -0.8125 && saved[contour: false].jaw == -0.875
                   && saved[contour: true] == left[contour: true], "right contour")
        try await picture(tag + "-right")
        try await act("contourReset")
        try expect(session.recipe == left, "reset right only")
        try await act("undo")
        try await act("contourSide.Linked")
        try expect(session.recipe == saved, "non-destructive link")
        try await picture(tag + "-linked")
        try await act("contourClear")
        try expect(session.recipe == prior, "clear restores every original setting")
        try await act("undo")
        try await act("save")
        try await act("contourClear")
        try await act("open")
        try await settle()
        try expect(session.recipe == saved && !session.canUndo && !session.isEdited, "reopen")
        try await act("contourSide.Left")
        try await picture(tag + "-reopened")
        try await act("Expression")
        try await act("faceMode.Performance")
        try await settle()
        session.seekTimeline(15)
        try await picture(tag + "-smile")
        try expect(session.recipe == saved && session.timelineFrame == 15, "performance")
        print("STUDIO CONTOUR \(tag) native sides, drag, cancel, undo/redo, relink, reset, reopen and Wave 15 passed")
    }

    private func checkComb(_ tag: String, prior: StudioCharacter, folder: URL,
                           press: @MainActor (String, Bool, Bool) async throws -> Void,
                           picture: @MainActor (String) async throws -> Void,
                           settle: @MainActor () async throws -> Void) async throws {
        func act(_ id: String) async throws { try await press(id, false, false) }
        func expect(_ ok: Bool, _ label: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Comb check failed at \(label).") }
        }
        func find(_ v: NSView) -> StudioCombCanvas? {
            if let map = v as? StudioCombCanvas { return map }
            for item in v.subviews { if let found = find(item) { return found } }
            return nil
        }
        func drag(_ dx: CGFloat, _ dy: CGFloat, tip: Int? = nil, cancel: Bool = false,
                  pause: Bool = false, back: Bool = false) async throws {
            guard let window, let content = window.contentView, let canvas = find(content),
                  canvas.lines.count == 3 else { throw PolyCoreError.invalidOperation("Missing fitted hair map.") }
            let start = tip.map { canvas.tip($0) } ?? NSPoint(x: 35, y: 105)
            let p = canvas.convert(start, to: nil)
            func event(_ type: NSEvent.EventType, _ t: CGFloat) throws -> NSEvent {
                guard let e = NSEvent.mouseEvent(with: type, location: .init(x: p.x + t*dx, y: p.y + t*dy),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else {
                    throw PolyCoreError.invalidOperation("Missing comb input.")
                }
                return e
            }
            canvas.mouseDown(with: try event(.leftMouseDown, 0))
            canvas.mouseDragged(with: try event(.leftMouseDragged, 0.4))
            if pause { try await Task.sleep(for: .milliseconds(550)) }
            canvas.mouseDragged(with: try event(.leftMouseDragged, 1))
            if cancel {
                guard let escape = NSEvent.keyEvent(with: .keyDown, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
                else { throw PolyCoreError.invalidOperation("Missing comb cancel event.") }
                canvas.keyDown(with: escape)
            }
            canvas.mouseUp(with: try event(.leftMouseUp, back ? 0 : 1))
            try expect(!session.combing, "finished gesture")
            try await Task.sleep(for: .milliseconds(180))
        }

        try await act("Hair")
        try await settle()
        if prior.layers == nil {
            try await act("combLayered")
            try await settle()
            try await act("undo")
            try expect(session.recipe == prior, "return to sculpted hair")
            try await settle()
            try await act("redo")
        } else { try await act("hairPage.Comb") }
        let name = "Side Locks"
        var base = prior
        base.layers = .layered
        try expect(session.recipe == base, "selecting comb does not edit")
        // Start with intentionally different, existing handle edits.
        base[groom: name][guide: 0, side: .right, bend: false] = [-0.055,-0.04,0.025]
        base[groom: name][guide: 1, side: .left, bend: true] = [0.04,0.01,0.02]
        try base.encoded().write(to: folder.appendingPathComponent(tag + "-base.mpcharacter"))
        session.angle = 0
        session.zoom = 1.12
        session.edit(base)
        try await settle()
        try await act("combView.Front")
        try await act("combTool.Sweep")
        try await act("combNone")
        try await drag(0, 0, tip: 0)
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_GUIDE_LOCK"] == "1" {
            try await picture(tag + "-before")
            try await act("combMirror")
            try await drag(50, -18, tip: 0)
            let styled = session.recipe
            guard let layer = session.combTarget else { throw PolyCoreError.invalidOperation("Missing side locks.") }
            for side in [StudioCharacter.Groom.Side.left, .right] {
                try expect(styled[groom: name].lines(in: layer, side: side)[0] != base[groom: name].lines(in: layer, side: side)[0],
                           "mirrored stroke on \(side)")
            }
            try await act("combLock")
            let locked = session.recipe
            try expect(locked.version == 6 && locked[groom: name].lockedGuides == [0], "single guide lock")
            try await picture(tag + "-locked")
            try await act("undo")
            try expect(session.recipe == styled, "undo lock")
            try await act("redo")
            try await act("combAll")
            try await drag(24, -8)
            try expect(session.recipe == locked, "mixed selection refused")
            try await act("combNone")
            try await act("combGuide.1")
            try await act("combLonger")
            try expect(session.recipe[groom: name].lengthScale(1, side: .left) > 1, "unlocked neighbor")
            try await act("undo")
            try expect(session.recipe == locked, "protected stroke created no undo step")
            session.field(\.head).wrappedValue = 0.185
            let fitted = session.recipe
            try expect(fitted.head == 0.185 && fitted[groom: name] == locked[groom: name], "head refit")
            try await act("save")
            try await act("combNone")
            try await act("combGuide.0")
            try await act("combLock")
            try expect(session.recipe.version == base.version, "last unlock")
            try await act("open")
            try await settle()
            try expect(session.recipe == fitted && !session.canUndo && !session.isEdited, "reopened protected guide")
            try await picture(tag + "-refitted")
            return
        }
        try await act("combGuide.1")
        try expect(session.combSelection == [0,1] && !session.combMirror && !session.combRight, "map tip and second guide")
        try await picture(tag + "-base")
        let pixels = session.image?.dataProvider?.data
        try await drag(43, -8, tip: 0, pause: true)
        let swept = session.recipe
        var expected = base
        expected[groom: name] = swept[groom: name]
        try expect(expected == swept && base != swept, "only hair edited")
        guard let layer = session.combTarget else { throw PolyCoreError.invalidOperation("Missing side locks.") }
        let a = base[groom: name], b = swept[groom: name]
        let before = a.lines(in: layer, side: .left), after = b.lines(in: layer, side: .left)
        try expect(before[0] != after[0] && before[1] != after[1] && before[2] == after[2] &&
                   a.lines(in: layer, side: .right) == b.lines(in: layer, side: .right), "protected guides")
        try await picture(tag + "-sweep")
        guard let pixels, let moved = session.image?.dataProvider?.data, !CFEqual(pixels, moved) else {
            throw PolyCoreError.invalidOperation("No visible comb result.")
        }
        try await act("undo")
        try expect(session.recipe == base, "one undo after pause")
        try await drag(-35, 6, cancel: true)
        try expect(session.recipe == base && session.canRedo, "escape")
        try await drag(26, 2, back: true)
        try expect(session.recipe == base && session.canRedo, "return to origin")
        try await act("redo")
        try expect(session.recipe == swept, "redo")
        try await act("combTool.Length")
        try await drag(0, 32)
        let grown = session.recipe
        try expect(grown[groom: name].lengthScale(0, side: .left) == 1.2 &&
                   grown[groom: name].lengthScale(1, side: .left) == 1.2, "grow selected")
        try await picture(tag + "-length")
        try await act("combReset")
        try expect(session.recipe == base, "reset preserves old handles")
        try await act("undo")
        try await act("combSide.Right")
        try await act("combAll")
        try await act("combTool.Sweep")
        try await act("combView.Profile")
        try await drag(17, -4)
        let right = session.recipe
        try expect(right[groom: name].lines(in: layer, side: .left) == grown[groom: name].lines(in: layer, side: .left)
                   && right != grown, "right profile")
        try await picture(tag + "-profile")
        try await act("combMirror")
        try expect(session.combMirror && session.recipe == right, "mirror opt in")
        try await act("combShorter")
        let both = session.recipe[groom: name]
        try expect(abs(both.lengthScale(0, side: .left) - 1.15) < 1e-8 && both.lengthScale(0, side: .right) == 0.95,
                   "mirror preserves independent lengths")
        try await act("combView.Front")
        try await drag(-12, -3)
        let saved = session.recipe
        try expect(saved[groom: name].lines(in: layer, side: .left) != both.lines(in: layer, side: .left)
                   && saved[groom: name].lines(in: layer, side: .right) != both.lines(in: layer, side: .right), "mirror drag")
        try await picture(tag + "-mirror")
        // These three tips nearly coincide in front projection. Check that
        // each visible label has its own target and is selection-only.
        for i in 0...2 {
            try await drag(0, 0, tip: i)
            try expect(session.combSelection == Set(0...2).subtracting([i]), "distinct tip \(i)")
            try await drag(0, 0, tip: i)
        }
        try expect(session.combSelection == [0,1,2] && session.recipe == saved, "selection only")
        try await act("save")
        try await act("combReset")
        try expect(session.recipe == base, "both sides reset")
        try await act("open")
        try await settle()
        try expect(session.recipe == saved && !session.combMirror && !session.canUndo && !session.isEdited, "reopen")
        try await act("combAll")
        try await picture(tag + "-reopened")
        var clear = saved
        clear[groom: name].comb([0,1,2], side: .left, mirror: true, reset: true)
        try expect(clear == base, "all non-comb settings")
        print("STUDIO COMB \(tag) native multi-selection, sweep, Esc, undo/redo, length, profile, mirror, reset and reopen passed")
    }

    private func checkEyeKeys(_ tag: String, prior: StudioCharacter,
                              press: @MainActor (String, Bool, Bool) async throws -> Void,
                              picture: @MainActor (String) async throws -> Void,
                              settle: @MainActor () async throws -> Void) async throws {
        func act(_ id: String) async throws { try await press(id, false, false) }
        func expect(_ ok: Bool, _ label: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Eye key check failed at \(label).") }
        }
        try await act("Expression")
        session.angle = 0
        session.zoom = 1.43
        try await act("faceMode.Eye keys")
        try await act("keyEye.Left")
        try await settle()
        let last = session.frameCount
        try expect(session.timelineReady && prior.keyedEyes.isEmpty && last >= 72, "starting recipe")
        let size = CGSize(width: 292, height: 105)
        let pad = CharacterStudioSession.GazePad(size)
        try expect(pad.gaze(CGPoint(x: 14, y: 14)) == [-1, 1] && pad.gaze(CGPoint(x: 278, y: 91)) == [1, -1] &&
                   pad.gaze(CGPoint(x: 146, y: 52.5)) == .zero && pad.gaze(CGPoint(x: -6, y: 120)) == [-1, -1], "axes, inset, clamp")
        func drag(_ x: Double, _ y: Double) throws {
            let target = CGPoint(x: 146 + 132*x, y: 52.5 - 38.5*y)
            let left = session.eyeLeft
            let other = session.eyeSample(left: !left)
            for p in [CGPoint(x: 14, y: 91), CGPoint(x: 146, y: 52.5), target] {
                session.dragEye(p, in: size, left: left)
            }
            session.editing(false)
            let actual = session.eyeSample(left: left)
            try expect(simd_distance(actual.gaze, [x,y]) < 1e-10 && session.eyeSample(left: !left) == other,
                       "drag side and value")
            let mapped = pad.point(actual.gaze)
            try expect(abs(mapped.x - target.x) < 1e-10 && abs(mapped.y - target.y) < 1e-10, "inverse mapping")
        }
        session.seekTimeline(9)
        try await settle()
        try await act("eyeAdd")
        let added = session.recipe
        try drag(0.72, 0.78)
        try await act("undo")
        try expect(session.recipe == added, "one pad gesture undo")
        try await act("redo")
        try await press("eyeSlider2", false, true)
        let high = session.eyeSample(left: true)
        try expect(high.gaze.y > 0.7 && high.squint < prior.baseEye(left: true).squint, "high glance")
        try await act("eyeLink")
        try expect(session.eyeSample(left: false) == high, "one frame link")
        try await act("undo")
        try expect(session.recipe.eyeKeys(left: false, last: last).isEmpty, "undo link")
        try await act("redo")
        try await act("eyeCopy")
        try await picture(tag + "-high")
        try await act("keyEye.Right")
        try await act("eyeMinus0")
        try expect(session.eyeSample(left: true) == high, "unlinked edit")
        session.seekTimeline(21)
        try await settle()
        try await act("eyePaste")
        try expect(session.eyeSample(left: false) == high, "paste across eyes")
        try drag(-0.64, -0.81)
        try await press("eyeSlider2", true, false)
        let low = session.eyeSample(left: false)
        try await act("eyePaste")
        try expect(session.eyeSample(left: false) == high, "replace")
        try await act("undo")
        try await act("eyeBase")
        try expect(session.eyeSample(left: false) == prior.baseEye(left: false), "base")
        try await act("undo")
        try expect(session.eyeSample(left: false) == low, "undo base")
        try await act("keyEye.Left")
        try await act("eyeAdd")
        try drag(-0.67, -0.76)
        session.seekTimeline(15)
        try await settle()
        try await act("eyeAdd")
        try drag(0.04, -0.15)
        for _ in 0..<6 { try await press("eyeSlider2", true, false) }
        try expect(session.eyeSample(left: true).squint > 0.99 && session.faceSample.lidL == 1, "closed lid")
        let saved = session.recipe
        try await picture(tag + "-closed")
        try await act("eyeRemove")
        try expect(session.eyeKeys.map(\.frame) == [9,21], "delete")
        try await act("undo")
        try await act("eyeClear")
        try expect(session.eyeKeys.isEmpty && session.recipe.eyeKeys(left: false, last: last).count == 2, "clear one side")
        try await act("keyEye.Right")
        try await act("eyeClear")
        try expect(session.recipe == prior, "recover all non-eye values and tracks")
        try await act("undo")
        try await act("undo")
        try expect(session.recipe == saved, "undo clear")
        try await act("eyeKey.21")
        try await picture(tag + "-low")
        session.seekTimeline(12)
        try await picture(tag + "-between")
        try expect(!session.eyeSelected && session.faceSample == prior.facePose(frame: 12, last: last), "intermediate")
        try await act("faceMode.Performance")
        try await picture(tag + "-face")
        try expect(session.timelineFrame == 12 && session.faceSample.lidL == 0.5, "shared cursor")
        try await act("faceMode.Eye keys")
        try await act("eyesStart")
        try await settle()
        try await act("eyesPlay")
        let deadline = ContinuousClock.now + .seconds(8)
        while session.timelineFrame == 0 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(60)) }
        try await act("eyesPlay")
        try expect(session.timelineFrame > 0 && !session.playing, "playback")
        try await act("save")
        try await act("eyeClear")
        try await act("open")
        try await settle()
        try expect(session.recipe == saved && !session.isEdited && !session.canUndo && session.copiedEye == nil, "reopen")
        try await act("faceMode.Eye keys")
        try await act("keyEye.Left")
        try await act("eyeKey.9")
        try await picture(tag + "-reopened")
        print("STUDIO EYE KEYS \(tag) Wave F0–\(last), left [9,15,21], right [9,21], high \(high.gaze) low \(low.gaze). Pad corners, clamp, drag, undo, link, copy, reset, clear and reopen passed")
    }

    private func checkEyes(_ tag: String, prior: StudioCharacter,
                           press: @MainActor (String, Bool, Bool) async throws -> Void,
                           picture: @MainActor (String) async throws -> Void,
                           settle: @MainActor () async throws -> Void) async throws {
        func expect(_ ok: Bool, _ label: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Eye review failed at \(label).") }
        }
        func act(_ id: String) async throws { try await press(id, false, false) }
        let start = ContinuousClock.now
        try await act("Expression")
        session.angle = 0
        session.zoom = 1.43
        try await act("faceMode.Eyes")
        try await act("eyeSide.Linked")
        try await picture(tag + "-front")
        let base = session.image?.dataProvider?.data
        try await act("eyeGlanceR")
        try await picture(tag + "-linked")
        let both = session.recipe
        try expect(both.look(left: false) == [0.70,0.42] && both.look(left: true) == both.look(left: false), "linked gaze")
        guard let base, let turned = session.image?.dataProvider?.data, !CFEqual(base, turned) else {
            throw PolyCoreError.invalidOperation("No gaze change in the software preview.")
        }
        try await act("undo")
        try await settle()
        guard let original = session.image?.dataProvider?.data, CFEqual(base, original), session.recipe == prior else {
            throw PolyCoreError.invalidOperation("Undo failed to restore the original eyes.")
        }
        try await act("redo")
        try expect(both == session.recipe, "redo")
        try await act("eyeSide.Left")
        for _ in 0..<6 { try await press("eyeSlider2", true, false) }
        try await act("eyePlus2")
        let tight = session.recipe
        try expect(tight[.squint, left: true] > 0.5 && tight[.squint, left: false] == 0, "left squint")
        try await picture(tag + "-squint")
        try await act("eyeSide.Right")
        for _ in 0..<2 { try await press("eyeSlider2", true, false) }
        try await act("eyeMinus0")
        try await act("eyeMinus1")
        for _ in 0..<3 { try await press("eyeSlider1", false, true) }
        let split = session.recipe
        try expect(split.look(left: true) == both.look(left: true) &&
                   abs(split.look(left: false).x - 0.69) < 1e-8 && split.look(left: false).y < 0.41 &&
                   split[.squint, left: true] == tight[.squint, left: true] && split[.squint, left: false] > 0, "fine edit")
        try await picture(tag + "-split")
        try await act("eyeReset")
        var expected = split
        expected.resetEyes(left: false)
        try expect(session.recipe == expected, "reset one")
        try await act("undo")
        try await act("eyeSide.Linked")
        try expect(session.recipe.look(left: true) == split.look(left: false) &&
                   session.recipe[.squint, left: true] == split[.squint, left: false], "copy right")
        try await act("eyeReset")
        try expect(session.recipe == prior, "reset both")
        try await act("undo")
        try await act("undo")
        try expect(session.recipe == split && split.baseFacePose == prior.baseFacePose, "restore independent settings")
        try await act("save")
        try await act("undo")
        try await act("open")
        try await settle()
        try expect(session.recipe == split && !session.isEdited && !session.canUndo, "reopen")
        try await act("faceMode.Performance")
        try await settle()
        try expect(session.performing && session.timelineReady, "performance")
        for f in [9,12,15,21] {
            session.seekTimeline(f)
            try await picture(tag + "-wave-\(f)")
            try expect(session.timelineFrame == f && session.faceSample == prior.facePose(frame: f, last: session.frameCount), "frame \(f)")
        }
        try await act("faceMode.Eyes")
        try await act("eyeSide.Left")
        try await picture(tag + "-reopened")
        try expect(session.recipe == split, "preview did not edit")
        print("STUDIO EYES \(tag) left \(split.look(left: true)) right \(split.look(left: false)) squint \(split[.squint, left: true]) / \(split[.squint, left: false]) controls \(ContinuousClock.now - start)")
    }

    private func checkTimedPoses(_ input: String, folder: URL, editor: DocumentEditorState, lower: Bool, clothing: Bool,
                                 eyes: Bool, eyeKeys: Bool, comb: Bool, contour: Bool, profile: Bool, wear: Bool,
                                 press: @MainActor (String, Bool, Bool) async throws -> Void,
                                 picture: @MainActor (String) async throws -> Void,
                                 settle: @MainActor () async throws -> Void) async throws {
        let root = URL(fileURLWithPath: input)
        let started = ContinuousClock.now
        func expect(_ result: Bool, _ message: String) throws {
            if !result { throw PolyCoreError.invalidOperation("Pose check failed at \(message)") }
        }
        func act(_ button: String) async throws { try await press(button, false, false) }
        func adjust(_ name: String, by steps: Int) async throws {
            for _ in 0..<abs(steps) { try await press("control." + name, steps > 0, steps < 0) }
        }
        let armReview = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_ARM_INPUT"] != nil
        let portrait = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_PORTRAIT"] == "1"
        func source(_ time: Int) async throws {
            session.seekTimeline(time)
            try await act("poseEdit")
            try await act("poseZero")
            try await act("poseApply")
            try expect(session.poseKey?.cue.isSource == true, "source frame")
        }
        for tag in ["Mira", "Theo"] {
            let mira = tag == "Mira"
            let url = root.appendingPathComponent(tag + ".mpcharacter")
            let original = try Data(contentsOf: url)
            try session.open(from: url)
            session.testURL = folder.appendingPathComponent(tag + ".mpcharacter")
            let prior = session.recipe
            if portrait {
                try expect(prior == StudioCharacter(mira ? .mira : .theo), "original preset")
            } else {
                try expect(prior.motion == .wave && (wear && !armReview ? prior.motionFit == nil : prior.motionFit != nil)
                           && prior.posture != nil && prior.keyedMotions.contains(.wave)
                           && prior.keyedHands(left: false).contains(.wave), "Wave input")
            }
            if !eyes && !eyeKeys && !comb && !contour && !profile && !wear {
                session.angle = -24
                try await act("Motion")
                try await act("poseKeys")
            }
            if portrait {
                try await checkPortrait(tag, prior: prior, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "unchanged preset")
            } else if armReview {
                try await checkArm(tag, prior: prior, folder: folder, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "unchanged arm input")
            } else if wear {
                try await checkWear(tag, prior: prior, folder: folder, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "unchanged dressed input")
            } else if profile {
                if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_FIGURE"] == "1" {
                    try await checkFigure(tag, prior: prior, folder: folder, press: press, picture: picture, settle: settle)
                } else {
                    try await checkBodyProfile(tag, prior: prior, folder: folder, press: press, picture: picture, settle: settle)
                }
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "unchanged profile input")
            } else if contour {
                try await checkContour(tag, prior: prior, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "unchanged contour input")
            } else if comb {
                try await checkComb(tag, prior: prior, folder: folder, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "unchanged input")
            } else if eyeKeys {
                try await checkEyeKeys(tag, prior: prior, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "preserve saved eyes")
            } else if eyes {
                try await checkEyes(tag, prior: prior, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "preserve Wave input")
            } else if clothing {
                try await checkGarmentPose(tag, prior: prior, folder: folder, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "unchanged keyed recipe")
            } else if lower {
                try await checkStep(tag, prior: prior, press: press, picture: picture, settle: settle)
                let unchanged = try Data(contentsOf: url) == original
                try expect(unchanged, "preserve input recipe")
            } else {
                try await act("region.rightWrist")
                try await settle()
                let end = session.frameCount
                try expect(session.poseTimeline && end >= 48 && session.timelineReady && session.poseKeys.isEmpty, "ready")
                try await act("poseEnd")
                try expect(session.timelineFrame == end, "playable endpoint")
                try await act("poseStart")
                try await press("poseScrub", true, false)
                try expect(session.timelineFrame > 0, "scrub")
                session.seekTimeline(36)
                try await picture(tag + "-before")
                let beforeImage = session.image?.dataProvider?.data
                try await act("poseEdit")
                try await adjust("Wrist roll", by: 2)
                try await act("posePrev")
                try expect(session.previewingKey && !session.save() && session.recipe == prior, "draft isolation")
                try await act("poseCancel")
                try expect(session.timelineFrame == 36 && session.recipe == prior && !session.canUndo, "cancel")
                try await source(12)
                try await source(48)
                session.seekTimeline(35)
                try await act("poseEdit")
                try await adjust("Wrist roll", by: 2)
                try await adjust("Wrist bend", by: 2)
                try await act("poseApply")
                let early = session.recipe
                try await act("poseEdit")
                session.seekTimeline(48)
                try expect(session.poseDestinationTaken, "collision")
                session.applyPoseKey()
                try expect(session.poseTrial != nil && session.recipe == early, "protect occupied key")
                try await act("poseCancel")
                try await act("poseEdit")
                try await act("poseNext")
                try await picture(tag + "-retime")
                try await act("poseApply")
                let wrist = session.recipe
                try expect(session.poseKeys.map(\.frame) == [12, 36, 48] && session.poseSample[.roll] > 30, "wrist move")
                try await act("undo")
                try expect(session.recipe == early, "one step retime undo")
                try await act("redo")
                try expect(session.recipe == wrist, "retime redo")
                try await picture(tag + "-wrist")
                guard let beforeImage, let afterImage = session.image?.dataProvider?.data, !CFEqual(beforeImage, afterImage) else {
                    throw PolyCoreError.invalidOperation("Wrist did not change the rendered frame.")
                }
                try await act("poseSource")
                try await settle()
                guard let comparing = session.image?.dataProvider?.data, CFEqual(beforeImage, comparing) else {
                    throw PolyCoreError.invalidOperation("Wrist comparison did not restore the source image.")
                }
                try await act("poseClear")
                try expect(session.recipe == prior && !session.showingPoseSource, "restore region")
                try await act("undo")
                try await act("poseDelete")
                try expect(session.poseKeys.map(\.frame) == [12, 48], "delete one")
                try await act("undo")
                try expect(session.recipe == wrist, "recover deleted key")
                session.seekTimeline(24)
                try expect(abs(session.poseSample[.roll] - 17) < 0.01, "halfway roll")
                try await act("region.leftArm")
                try await act("poseEdit")
                try await adjust("Arm lift", by: 3)
                try await adjust("Elbow bend", by: 2)
                try await picture(tag + "-arm")
                try await act("poseApply")
                try await act("region.spine")
                try await act("poseEdit")
                try await adjust("Turn", by: 2)
                try await act("poseApply")
                try await settle()
                try await act("undo")
                try await act("undo")
                try expect(session.recipe == wrist, "independent spine and arm")
                try await act("region.head")
                session.angle = 0
                for (frame, steps) in [(18, 3), (36, -3)] {
                    session.seekTimeline(frame)
                    try await act("poseEdit")
                    try await act("poseZero")
                    try await adjust("Turn", by: steps)
                    try await act("poseApply")
                    try expect(abs(session.poseSample[.turn] - Double(steps) * 13) < 0.01, "opposite turns")
                    try await picture(tag + "-head-\(frame)")
                }
                let both = session.recipe
                try await act("poseCue.18")
                try await act("posePlay")
                let deadline = ContinuousClock.now + .seconds(8)
                while session.timelineFrame == 18 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
                try await act("posePlay")
                try expect(session.timelineFrame != 18 && !session.playing, "exact playback")
                session.seekTimeline(17)
                try await act("Hands")
                try await act("handPage.Keys")
                try await settle()
                try expect(session.timelineFrame == 17 && session.handTimeline, "hand cursor")
                try await act("Expression")
                try await settle()
                try expect(session.timelineFrame == 17 && session.performing, "face cursor")
                try await act("Motion")
                try await settle()
                try expect(session.timelineFrame == 17 && session.poseTimeline, "pose cursor")
                try await act("clip")
                try await act("motion.idle")
                try await act("poseKeys")
                try await settle()
                try expect(session.poseKeys.isEmpty && session.omittedPerformances != nil, "idle isolation")
                try await act("clip")
                try await act("motion.wave")
                try await act("poseKeys")
                try await settle()
                try expect(session.recipe == both && session.poseKeys.map(\.frame) == [18, 36], "switch back")
                var cleared = both
                for region in StudioCharacter.PoseRegion.allCases {
                    try cleared.editPose(.clear, region: region, frame: 0, last: end)
                }
                try expect(cleared == prior, "untouched hand, face, fit, posture")
                try await act("save")
                try await act("poseClear")
                try await act("open")
                try await settle()
                let unchanged = try Data(contentsOf: url) == original
                try expect(session.recipe == both && unchanged && !session.isEdited && !session.canUndo, "save and reopen")
                print("STUDIO POSE \(tag) Wave 0...\(end), right wrist 12/36/48, head 18/36")
            }
            let before = editor.committedSnapshot
            let adding = ContinuousClock.now
            try await act("insert")
            try await settle()
            let inserted = editor.committedSnapshot
            guard let id = editor.selection.activeObjectID, before.objects[id] == nil,
                  (portrait || !inserted.garments(on: id).isEmpty),
                  inserted.clips.count == before.clips.count + (portrait ? 1 : 3) else {
                throw PolyCoreError.invalidOperation("Missing garment, Wave, Idle or standing pose.")
            }
            let removed = try editor.performUndoThrowing().snapshot
            try expect(removed.semanticHash() == before.semanticHash(), "undo pose insertion")
            let restored = try editor.performRedoThrowing().snapshot
            try expect(restored.semanticHash() == inserted.semanticHash(), "redo pose insertion")
            if profile || wear || portrait {
                let package = folder.appendingPathComponent(tag + ".macpoly")
                try await Task.detached {
                    _ = try PackageWriter().write(snapshot: restored, to: package)
                    let check = try PackageReader().read(at: package).snapshot
                    guard check.semanticHash() == restored.semanticHash() else {
                        throw PolyCoreError.invalidOperation("Profile scene changed on disk.")
                    }
                }.value
            }
            let exporting = ContinuousClock.now
            let output = try await Task.detached { try StudioDelivery.export(restored, bodyID: id) }.value
            try output.data.write(to: folder.appendingPathComponent(tag + ".glb"), options: .atomic)
            try output.report.write(to: folder.appendingPathComponent(tag + "-audit.txt"), atomically: true, encoding: .utf8)
            print("STUDIO POSE \(tag) insertion and history \(exporting - adding), GLB round trip \(ContinuousClock.now - exporting)")
            if mira { _ = try editor.performUndoThrowing() }
        }
        if portrait {
            print("STUDIO PASS landmark handles, preset history, package, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if armReview {
            print("STUDIO PASS arm review, native history, package, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if wear {
            print("STUDIO PASS dressed review, clip fit, package, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if profile {
            print("STUDIO PASS body depth, native controls, package, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if contour {
            print("STUDIO PASS rest contours, native landmarks, reopen, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if comb {
            print("STUDIO PASS multi-guide hair, native map events, reopen, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if eyeKeys {
            print("STUDIO PASS timed eyes, pad coordinates, editing, playback, reopen, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if eyes {
            print("STUDIO PASS eyes, undo, reset, link, reopen, Wave, scene, GLB \(ContinuousClock.now - started)")
            return
        }
        if clothing {
            print("STUDIO PASS clothing source, adjustment, cancel, undo/redo, reopen, scene and GLB \(ContinuousClock.now - started)")
            return
        }
        print("STUDIO PASS \(lower ? "leg and foot" : "pose") keys, source, collision, cancel, retime, undo/redo, clip switch, reopen, scene and GLB \(ContinuousClock.now - started)")
    }

    /// Dispatch to this process's native controls, with no system clicks or
    /// file panels. The receiving document is the snapshot runner's scratch scene.
    private func checkFingerDrags(in window: NSWindow, editor: DocumentEditorState, folder: URL,
                                  press: @MainActor (String, Bool, Bool) async throws -> Void,
                                  picture: @MainActor (String) async throws -> Void,
                                  settle: @MainActor () async throws -> Void) async throws {
        func act(_ id: String) async throws { try await press(id, false, false) }
        func expect(_ ok: Bool, _ why: String) throws {
            if !ok { throw PolyCoreError.invalidOperation("Finger check failed at \(why). " + session.error) }
        }
        func find(_ v: NSView) -> StudioFingerCanvas? {
            if let c = v as? StudioFingerCanvas { return c }
            for sub in v.subviews { if let c = find(sub) { return c } }
            return nil
        }
        func drag(_ finger: HandModel.Finger, _ segment: Int, _ dx: CGFloat,
                  cancel: Bool = false, fine: Bool = false, expected: Double? = nil) async throws {
            try await settle()
            guard let content = window.contentView, let canvas = find(content),
                  let hit = canvas.handles.first(where: { $0.digit == finger && $0.segment == segment }) else {
                throw PolyCoreError.invalidOperation("Missing \(finger) handle \(segment).")
            }
            let p = canvas.convert(hit.center, to: nil)
            try expect(content.hitTest(content.convert(p, from: nil)) === canvas, "handle hit test \(p)")
            func event(_ type: NSEvent.EventType, _ t: CGFloat) throws -> NSEvent {
                guard let e = NSEvent.mouseEvent(with: type, location: .init(x: p.x + t*dx, y: p.y),
                    modifierFlags: fine ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                else { throw PolyCoreError.invalidOperation("Missing finger input.") }
                return e
            }
            canvas.mouseDown(with: try event(.leftMouseDown, 0))
            try expect(session.draggingMarker && session.digit == finger && session.segment == segment, "selection")
            canvas.mouseDragged(with: try event(.leftMouseDragged, 0.4))
            try await Task.sleep(for: .milliseconds(160))
            canvas.mouseDragged(with: try event(.leftMouseDragged, 1))
            if let expected {
                let actual = session.fingerSettings.wrappedValue[finger, axis: session.bendAxis] ?? -999
                try expect(abs(actual - expected) < 0.001, "\(finger) \(segment) expected \(expected) got \(actual)")
            }
            if cancel {
                guard let escape = NSEvent.keyEvent(with: .keyDown, location: p, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
                else { throw PolyCoreError.invalidOperation("Missing Escape.") }
                canvas.keyDown(with: escape)
            }
            canvas.mouseUp(with: try event(.leftMouseUp, 1))
            try expect(!session.draggingMarker, "released")
        }
        for preset: StudioCharacter.Preset in [.mira, .theo] {
            let tag = preset.rawValue, left = preset == .mira
            var initial = StudioCharacter(preset)
            initial.motion = .wave
            initial.fittings.leftHand = left ? .fist : .point
            initial.fittings.rightHand = left ? .point : .fist
            initial.controls.left[.ring, axis: 2] = 42
            initial.controls.right[.little, axis: 1] = 63
            try initial.editHand(.add(.init(.open, only: .thumb)), left: !left, frame: 24, last: 72)
            let url = folder.appendingPathComponent(tag + "-source.mpcharacter")
            try initial.encoded().write(to: url, options: .atomic)
            try session.open(from: url)
            session.testURL = folder.appendingPathComponent(tag + "-static.mpcharacter")
            try await act("Hands")
            try await act(left ? "left" : "right")
            try await act("handPage.Fingers")
            try await settle()
            try await act("standing")
            try await act("editFingers")
            try await act("fingerView.Oblique")
            try await act("digit.Index")
            try await act("segment.0")
            try await picture(tag + "-before")
            try await drag(.index, 0, -80, expected: 8)
            var bent = initial
            if left { bent.controls.left[.index, axis: 0] = 8 }
            else { bent.controls.right[.index, axis: 0] = 8 }
            try expect(session.recipe == bent, "single static joint")
            try await picture(tag + "-after")
            print("STUDIO FINGER \(tag) static index 88 → 8 degrees. Other digits and opposite hand unchanged.")
            try await act("focusDigit")
            try await settle()
            try expect(window.contentView.flatMap(find)?.handles.count == 3 && session.recipe == bent, "focus only changes overlay")
            try await act("focusDigit")
            try await act("undo")
            try expect(session.recipe == initial && !session.canUndo, "one undo")
            try await act("fingerView.Side")
            try await picture(tag + "-overlap")
            guard let content = window.contentView, let canvas = find(content) else { throw CocoaError(.fileReadUnknown) }
            let handles = canvas.handles
            func gap(_ key: KeyPath<StudioFingerCanvas.Handle, NSPoint>) -> CGFloat {
                var separation = CGFloat.infinity
                for i in handles.indices {
                    for other in handles.prefix(i) {
                        let a = handles[i][keyPath: key], b = other[keyPath: key]
                        separation = min(separation, hypot(a.x - b.x, a.y - b.y))
                    }
                }
                return separation
            }
            let displaced = handles.filter { $0.joint != $0.center }
            print("STUDIO FINGER \(tag) side view closest \(gap(\.joint)) pt, targets \(gap(\.center)) pt, \(displaced.count) displaced")
            try expect(handles.count == 15 && !displaced.isEmpty && gap(\.center) >= 32, "crowded handles")
            for dot in handles {
                try await drag(dot.digit, dot.segment, -8, cancel: true)
                try expect(session.recipe == initial && session.canRedo, "cancel \(dot.digit) \(dot.segment)")
            }
            try await drag(.index, 0, 150, cancel: true, expected: 95)
            try await drag(.index, 0, -160, cancel: true, expected: -10)
            try await drag(.thumb, 2, -12, cancel: true, fine: true, expected: 49)
            try await settle() // Allow SwiftUI to re-enable the toolbar after Escape.
            try expect(session.recipe == initial && session.canRedo, "redo available after Escape")
            try await act("redo")
            try expect(session.recipe == bent, "redo after cancellation")
            try await act("segment.0")
            try await act("digit.Index")
            try await settle()
            try await act("resetJoint")
            try expect(session.recipe == initial, "reset selected joint")
            try await act("undo")
            try await act("doneFingers")
            try await act("save")
            try await act("undo")
            try await act("open")
            try expect(session.recipe == bent && !session.isEdited, "static reopen")
            session.testURL = folder.appendingPathComponent(tag + ".mpcharacter")
            try await act("handPage.Keys")
            try await settle()
            session.seekTimeline(36)
            try await act("editKey")
            try await act("oneFinger")
            try await settle()
            try await act("editFingers")
            try await act("fingerView.Oblique")
            try await act("segment.1")
            try await picture(tag + "-key-before")
            try expect(find(content)?.handles.count == 3 && !session.beginBend(.ring, segment: 1), "scope lock")
            try await drag(.index, 1, -96, cancel: true, expected: 12)
            try expect(session.handTrial?.cue.fingers[.index, axis: 1] == nil, "cancel key drag")
            try await drag(.index, 1, -96, expected: 12)
            try await picture(tag + "-key-after")
            try expect(session.recipe == bent && session.handTrial?.cue.only == .index, "draft isolation")
            try await act("doneFingers")
            try await settle()
            try await act("applyKey")
            var keyed = bent
            var fingers = left ? bent.controls.left : bent.controls.right
            fingers[.index, axis: 1] = 12
            try keyed.editHand(.add(.init(.fist, fingers: fingers, only: .index)), left: left, frame: 36, last: session.frameCount)
            try expect(session.recipe == keyed, "index scoped key")
            try await act("undo")
            try expect(session.recipe == bent && !session.canUndo, "undo scoped edit")
            try await act("redo")
            try expect(session.recipe == keyed, "redo scoped edit")
            try await settle()
            try await act("editKey")
            try await act("editFingers")
            try await drag(.index, 1, 48, expected: 60)
            try await settle()
            try await act("doneFingers")
            try await act("cancelKey")
            try expect(session.recipe == keyed && session.handTrial == nil, "discard scoped replacement")
            try await act("save")
            try await act("clearKeys")
            try await act("open")
            try await settle()
            try expect(session.recipe == keyed && !session.isEdited, "key reopen")
            print("STUDIO FINGER \(tag) Wave 0...\(session.frameCount) scoped index at \(session.handKeys.map(\.frame))")
            let before = editor.committedSnapshot
            try await act("insert")
            try await settle()
            let inserted = editor.committedSnapshot
            guard let id = editor.selection.activeObjectID, before.objects[id] == nil else {
                throw PolyCoreError.invalidOperation("Missing inserted \(tag).")
            }
            let removed = try editor.performUndoThrowing().snapshot
            try expect(removed.semanticHash() == before.semanticHash(), "undo insertion")
            let restored = try editor.performRedoThrowing().snapshot
            try expect(restored.semanticHash() == inserted.semanticHash(), "redo insertion")
            let output = try await Task.detached { try StudioDelivery.export(restored, bodyID: id) }.value
            try output.data.write(to: folder.appendingPathComponent(tag + ".glb"), options: .atomic)
            try output.report.write(to: folder.appendingPathComponent(tag + "-audit.txt"), atomically: true, encoding: .utf8)
            print("STUDIO FINGER \(tag) 15 targets, limits, fine, cancel, reset, static and scoped history, Wave F36 108 → 12, reopened, inserted, GLB")
            if left { _ = try editor.performUndoThrowing() }
        }
        print("STUDIO PASS direct finger joints")
    }

    private func checkControls(in window: NSWindow, editor: DocumentEditorState, folder: URL,
                               settle: @MainActor () async throws -> Void) async throws {
        let listening = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApp.accessibilitySetValue(true, forAttribute: listening)
        defer { NSApp.accessibilitySetValue(false, forAttribute: listening) }
        session.testURL = folder.appendingPathComponent("Controls.mpcharacter")
        func expect(_ result: Bool, _ message: String) throws {
            if !result { throw PolyCoreError.invalidOperation("Studio check failed at \(message)") }
        }
        func controls() -> [String: AnyObject] {
            var result = [String: AnyObject](), seen = Set<ObjectIdentifier>()
            var open: [AnyObject] = window.contentView.map { [$0] } ?? []
            while let node = open.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if let id = node.accessibilityIdentifier?(), id.hasPrefix("studio.") { result[id] = node }
                open += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                open += (node as? NSView)?.subviews ?? []
            }
            return result
        }
        func act(_ id: String, increment: Bool = false, decrement: Bool = false) async throws {
            var element: AnyObject?
            for _ in 0..<25 {
                element = controls()["studio." + id]
                if element != nil { break }
                try await Task.sleep(for: .milliseconds(80))
            }
            guard let element else {
                throw PolyCoreError.invalidOperation("Studio missing \(id). Found \(controls().keys.sorted())")
            }
            let done = increment ? element.accessibilityPerformIncrement?()
                : decrement ? element.accessibilityPerformDecrement?() : element.accessibilityPerformPress?()
            try expect(done == true, id + " dispatch")
            try await Task.sleep(for: .milliseconds(100))
            print("STUDIO ACTION \(id)")
        }
        var lastPanel: Data?
        func picture(_ label: String) async throws {
            try await settle()
            let name = "controls-" + label
            for attempt in 1...6 {
                window.contentView?.needsDisplay = true
                window.display()
                try await Task.sleep(for: .milliseconds(150 * attempt))
                var light = 0, dark = 0, bands = Set<Int>()
                let accepted = try InterfaceSnapshots.save(window, as: name, inspectorWidth: 326) { png in
                    // Consecutive steps show different controls. Reject stale
                    // frames, solid fills and a title above an empty inspector.
                    guard png != lastPanel, let bitmap = NSBitmapImageRep(data: png) else { return false }
                    for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                        for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                                  color.alphaComponent > 0.8 else { continue }
                            if color.greenComponent > 0.6 {
                                light += 1
                                bands.insert(10 * y / bitmap.pixelsHigh)
                            }
                            if color.greenComponent < 0.3 { dark += 1 }
                        }
                    }
                    guard light >= 35, dark >= 35, bands.count >= 3 else { return false }
                    lastPanel = png
                    return true
                }
                if accepted {
                    print("STUDIO PANEL \(label) visible attempt \(attempt) light \(light) dark \(dark) bands \(bands.count)")
                    return
                }
                print("STUDIO PANEL \(label) rejected attempt \(attempt)")
            }
            throw PolyCoreError.invalidOperation("No visible inspector in \(name).")
        }
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_STUDY"] == "1" {
            var draft = StudioCharacter(.kai)
            draft.wearsHair = false
            session.edit(draft)
            try await settle()
            try await checkPortrait("Study", prior: draft, press: act, picture: picture, settle: settle)
            print("STUDIO PASS portrait study, protected depth, cancel, undo, redo, turn, save, reopen")
            return
        }
        if let path = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_PORTRAIT_INPUT"] {
            try session.open(from: URL(fileURLWithPath: path))
            let plain = session.recipe
            try expect(plain.supportsPortraitMaterials && plain.portraitMaterials == nil, "original recipe")
            try await act("Surface")
            session.showClip(true)
            session.step = 5
            session.angle = 0
            session.refresh()
            try await picture("plain")
            try await act("savePortraitMaterials")
            let enhanced = session.recipe
            try expect(enhanced.version == 7 && enhanced.portraitMaterials == true, "saved appearance")
            try await picture("portrait")
            try await act("undo")
            try expect(session.recipe == plain, "undo appearance")
            try await act("redo")
            try expect(session.recipe == enhanced, "redo appearance")
            try await act("save")
            try await act("savePortraitMaterials")
            try expect(session.recipe == plain, "clear appearance")
            try await act("open")
            try await settle()
            try expect(session.recipe == enhanced && !session.isEdited, "reopen appearance")
            let prior = editor.committedSnapshot.semanticHash()
            try await act("insert")
            try await settle()
            let scene = editor.committedSnapshot
            try expect(scene.images.values.contains { $0.name == "Optical iris" }, "insert portrait eyes")
            let undone = try editor.performUndoThrowing().snapshot
            try expect(undone.semanticHash() == prior, "undo portrait insertion")
            print("STUDIO PASS portrait toggle, motion, undo, redo, reopen, insert and undo")
            return
        }
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_GUIDE_LOCK"] == "1" {
            try await checkComb("Mira", prior: session.recipe, folder: folder, press: act, picture: picture, settle: settle)
            print("STUDIO PASS locked guide, mirrored drag, undo/redo, protected selection, head refit and reopen")
            return
        }
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_FINGER_DRAG"] == "1" {
            try await checkFingerDrags(in: window, editor: editor, folder: folder, press: act, picture: picture, settle: settle)
            return
        }
        let legs = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_LEG_INPUT"]
        let cloth = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_CLOTH_INPUT"]
        let eyes = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_EYES_INPUT"]
        let eyeKeys = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_EYE_KEYS_INPUT"]
        let wearInput = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_ARM_INPUT"]
            ?? ProcessInfo.processInfo.environment["MACPOLY_STUDIO_WEAR_INPUT"]
        let profileInput = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_PROFILE_INPUT"]
        var contour = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_CONTOUR_INPUT"]
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_PORTRAIT"] == "1" {
            let originals = folder.appendingPathComponent("Presets")
            try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
            for preset: StudioCharacter.Preset in [.mira, .theo] {
                let url = originals.appendingPathComponent(preset.rawValue + ".mpcharacter")
                try StudioCharacter(preset).encoded().write(to: url, options: .atomic)
            }
            contour = originals.path
        }
        let comb = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_COMB_INPUT"]
        let poseInput = cloth ?? legs ?? ProcessInfo.processInfo.environment["MACPOLY_STUDIO_POSE_INPUT"]
        let shaped = wearInput ?? profileInput ?? contour
        let performance = eyeKeys ?? eyes ?? poseInput
        if let input = shaped ?? comb ?? performance {
            try await checkTimedPoses(input, folder: folder, editor: editor, lower: legs != nil, clothing: cloth != nil, eyes: eyes != nil, eyeKeys: eyeKeys != nil, comb: comb != nil, contour: contour != nil, profile: profileInput != nil, wear: wearInput != nil,
                                      press: act, picture: picture, settle: settle)
            return
        }
        if let input = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_HAND_INPUT"] {
            let root = URL(fileURLWithPath: input)
            let started = ContinuousClock.now
            func key(_ action: String, at time: Int) async throws {
                session.seekTimeline(time)
                try await act("editKey")
                try await act(action)
                try await act("applyKey")
                try expect(session.handKey?.frame == time && session.handTrial == nil, "apply hand key F\(time)")
            }
            for tag in ["Mira", "Theo"] {
                let mira = tag == "Mira"
                let source = root.appendingPathComponent(tag + ".mpcharacter")
                let original = try Data(contentsOf: source)
                try session.open(from: source)
                let prior = session.recipe
                try expect(prior.motionFit != nil && prior.motion == .wave && prior.posture != nil &&
                           prior.keyedMotions.contains(.wave), "saved Wave with facial performance")
                session.testURL = folder.appendingPathComponent(tag + ".mpcharacter")
                try await act("Hands")
                try await act("handPage.Keys")
                try await act("left")
                try await settle()
                let end = session.frameCount
                try expect(session.handTimeline && session.timelineReady && end >= 48, "hand timeline ready")
                try await act("handEnd")
                try expect(session.timelineFrame == end, "last playable frame")
                try await act("handStart")
                try await act("handScrub", increment: true)
                try expect(session.timelineFrame > 0, "native scrub")
                try await act("handStart")
                try await act("editKey")
                try await act("key.fist")
                try await act("handNext")
                try expect(session.recipe == prior && !session.save() && !session.isEdited, "trial isolation")
                try await act("cancelKey")
                try expect(!session.canUndo && session.timelineFrame == 0 && session.recipe == prior, "cancel trial")
                try await key("key.fist", at: 0)
                session.angle = 45
                session.refresh()
                try await picture(tag + "-fist")
                try await key("key.open", at: 23)
                let early = session.recipe
                try await act("editKey")
                try await act("handStart")
                try expect(session.destinationTaken, "occupied destination")
                session.applyHandKey()
                try expect(session.handTrial != nil && session.recipe == early, "refuse collision")
                try await act("cancelKey")
                try expect(session.timelineFrame == 23, "cancel retime")
                try await act("editKey")
                try await act("handNext")
                try await picture(tag + "-retime")
                try await act("applyKey")
                try expect(session.handKeys.map(\.frame) == [0, 24], "retime")
                try await act("undo")
                try expect(session.recipe == early, "undo only retime")
                try await act("redo")
                try await key("keySource", at: 48)
                let left = session.recipe
                try await act("right")
                try expect(session.handKeys.isEmpty, "independent sides")
                try await key("key.point", at: 24)
                try await key("keySource", at: 48)
                session.seekTimeline(36)
                session.angle = -45
                try await act("editKey")
                try await act("key.point")
                try await act("keyPage.Fingers")
                try await act("digit.Index")
                try await act("oneFinger")
                try await act("control.Middle bend", increment: true)
                guard let first = session.handTrial?.cue.fingers[.index, axis: 1], first > 0 else {
                    throw PolyCoreError.invalidOperation("Missing keyed index bend.")
                }
                for _ in 0..<5 { try await act("control.Middle bend", increment: true) }
                let bend = session.handTrial?.cue.fingers[.index, axis: 1] ?? 0
                try expect(abs(bend - 71) < 0.01, "native index bend")
                try await picture(tag + "-digit")
                try await act("applyKey")
                let both = session.recipe
                try expect(session.handKey?.cue.only == .index && session.handKey?.cue.fingers[.index, axis: 1] == bend,
                           "one finger keyed")
                try await act("deleteKey")
                try expect(session.handKeys.map(\.frame) == [24, 48], "delete one")
                try await act("undo")
                try await act("clearKeys")
                try expect(session.recipe == left, "clear this side only")
                try await act("undo")
                try expect(session.recipe == both, "restore all right keys")
                try await act("cue.24")
                try await picture(tag + "-right")
                try await act("left")
                session.angle = 45
                session.refresh()
                try await picture(tag + "-left")
                try await act("handSource")
                try expect(session.showingHandSource && session.recipe == both, "inspect raw hand")
                try await picture(tag + "-source")
                try await act("handSource")
                try expect(!session.showingHandSource && session.recipe == both, "leave comparison untouched")
                try await act("handSource")
                try await act("useSource")
                try expect(session.handKeys.map(\.frame) == [0, end] && session.handKeys.allSatisfy { $0.cue.gesture == nil }
                           && session.recipe.fittings == both.fittings, "return this side to the clip")
                try await act("undo")
                try expect(session.recipe == both, "undo complete source return")
                session.seekTimeline(12)
                try await picture(tag + "-middle")
                try await act("handPlay")
                let deadline = ContinuousClock.now + .seconds(10)
                while session.timelineFrame == 12 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
                try await act("handPlay")
                try expect(!session.playing && session.timelineFrame != 12, "playback")
                session.seekTimeline(17)
                try await act("Motion")
                try await settle()
                try expect(session.bodySample == 17, "off-grid hand to motion")
                try await act("Hands")
                try await settle()
                try expect(session.timelineFrame == 17, "motion to hand")
                try await act("Expression")
                try await settle()
                try expect(session.timelineFrame == 17 && session.performing, "hand to face")
                try await act("Hands")
                try await settle()
                try expect(session.timelineFrame == 17 && session.handTimeline, "face to hand")
                session.field(\.motion).wrappedValue = .idle
                try await settle()
                try expect(session.handKeys.isEmpty && session.omittedPerformances != nil, "switch to Idle")
                session.field(\.motion).wrappedValue = .wave
                try await settle()
                try expect(session.recipe == both && session.handKeys.map(\.frame) == [0, 24, 48], "return to Wave")
                var cleared = both
                for side in [true, false] { try cleared.editHand(.clear, left: side, frame: 0, last: end) }
                try expect(cleared == prior, "preserve both static hands, fit, posture and expression")
                try await act("save")
                try await act("clearKeys")
                try await act("open")
                try await settle()
                let unchanged = try Data(contentsOf: source) == original
                try expect(unchanged && session.recipe == both && !session.isEdited && !session.canUndo, "save and reopen")
                print("STUDIO HANDS \(tag) Wave 0...\(end), L 0/24/48 R 24/36/48, index AX \(first)° → \(bend)°")
                let before = editor.committedSnapshot
                let adding = ContinuousClock.now
                try await act("insert")
                try await settle()
                let inserted = editor.committedSnapshot
                guard let id = editor.selection.activeObjectID, before.objects[id] == nil, !inserted.garments(on: id).isEmpty,
                      inserted.clips.count == before.clips.count + 3 else {
                    throw PolyCoreError.invalidOperation("Missing garment, Wave, Idle or standing pose.")
                }
                let removed = try editor.performUndoThrowing().snapshot
                try expect(removed.semanticHash() == before.semanticHash(), "undo fitted insertion")
                let restored = try editor.performRedoThrowing().snapshot
                try expect(restored.semanticHash() == inserted.semanticHash(), "redo fitted insertion")
                let exporting = ContinuousClock.now
                let output = try await Task.detached { try StudioDelivery.export(restored, bodyID: id) }.value
                try output.data.write(to: folder.appendingPathComponent(tag + ".glb"), options: .atomic)
                try output.report.write(to: folder.appendingPathComponent(tag + "-audit.txt"), atomically: true, encoding: .utf8)
                print("STUDIO HANDS \(tag) insertion and history \(exporting - adding), GLB round trip \(ContinuousClock.now - exporting)")
                if mira { _ = try editor.performUndoThrowing() }
            }
            print("STUDIO PASS hand keys, retime, cancel, isolated digit, playback, source, switching, undo/redo, reopen, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if let input = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_REFINE_INPUT"] {
            let root = URL(fileURLWithPath: input)
            let started = ContinuousClock.now
            func trial() async throws -> StudioCharacter.MotionReview {
                let then = ContinuousClock.now
                try await act("refineFit")
                let deadline = then + .seconds(180)
                while session.checkingFit && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
                guard let review = session.motionReview, review.sourceFit == session.recipe.motionFit, review.fit != nil else {
                    throw PolyCoreError.invalidOperation("No replacement approved. \(session.error)")
                }
                print("STUDIO REFINE solved \(ContinuousClock.now - then)")
                return review
            }
            for tag in ["Mira", "Theo"] {
                let mira = tag == "Mira"
                let source = root.appendingPathComponent(tag + "-refit.mpcharacter")
                let original = try Data(contentsOf: source)
                try session.open(from: source)
                let prior = session.recipe
                try expect(prior.motionFit?.limitMM == 14 && prior.motion == .wave && prior.posture != nil, "saved Wave input")
                session.testURL = folder.appendingPathComponent(tag + ".mpcharacter")
                try await act("Wardrobe")
                try await picture(tag + "-wardrobe")
                if mira {
                    let discarded = try await trial()
                    try await act("review.After")
                    try await settle()
                    try await act("leaveMotionFit")
                    try expect(session.motionReview == nil && session.recipe == prior && !session.canUndo && !session.isEdited,
                               "cancel leaves history and saved fit untouched")
                    try await settle()
                    print("STUDIO REFINE cancelled \(discarded.after.inside)")
                }
                let review = try await trial()
                let a = review.before, b = review.after
                try expect(a.inside == (mira ? 2219 : 1843) && abs(a.minimum - (mira ? -21.125617 : -21.492024)) < 0.001,
                           "saved contact baseline")
                try expect(b.inside < a.inside && b.minimum > a.minimum && b.trimInside <= a.trimInside
                           && b.betweenInside < a.betweenInside && b.betweenFrames >= 58
                           && b.bind?.inside == 0 && b.bind?.trimInside == 0, "clip, intervening frames and rest")
                var rows = ["frame,training,fabric_before,fabric_after,gap_before_mm,gap_after_mm,trim_before,trim_after,trim_gap_before_mm,trim_gap_after_mm"]
                func record(_ label: String, _ old: StudioCharacter.Clearance.Frame, _ new: StudioCharacter.Clearance.Frame) {
                    rows.append("\(label),\(old.usedForFit),\(old.inside),\(new.inside),\(old.minimum),\(new.minimum),\(old.trimInside),\(new.trimInside),\(old.trimMinimum),\(new.trimMinimum)")
                }
                for (old, new) in zip(a.timeline, b.timeline) { record(String(old.number), old, new) }
                if let x = a.bind, let y = b.bind { record("bind", x, y) }
                if let x = a.standing, let y = b.standing { record("pose", x, y) }
                try rows.joined(separator: "\n").write(to: folder.appendingPathComponent(tag + "-fit.csv"), atomically: true, encoding: .utf8)
                print("STUDIO REFINE \(tag) \(a.inside) → \(b.inside), trim \(a.trimInside) → \(b.trimInside), mean \(review.averageMM), max \(review.largestMM)")
                let region: StudioCharacter.Clearance.Region = mira ? .left : .right
                try await act("fitRegion." + region.rawValue)
                try await picture(tag + "-before")
                let anchor = session.focusPoint
                let first = session.image?.dataProvider?.data
                try expect(anchor != nil && session.fitRegion == region && session.inspectionFrame == a.worstFrame, "jump to sleeve")
                try await act("review.After")
                try await picture(tag + "-after")
                guard let first, let last = session.image?.dataProvider?.data, !CFEqual(first, last) else {
                    throw PolyCoreError.invalidOperation("The actual garment preview did not change.")
                }
                try expect(session.showingFit && session.focusPoint == anchor && session.inspectionFrame == a.worstFrame
                           && session.recipe == prior && !session.isEdited && !session.save(asCopy: true), "fixed camera, draft unchanged")
                try await act("fitOverview")
                try await act("fitWorst")
                try expect(session.inspectionFrame == b.worstFrame, "new full clip peak")
                try await picture(tag + "-peak")
                try await act("fitSurface.Trim")
                try await act("fitWorst")
                try expect(b.timeline[session.inspectionFrame ?? 0].trimMinimum == b.trimMinimum, "independent trim peak")
                try await picture(tag + "-trim")
                for trim in [false, true] {
                    let worse = zip(a.timeline, b.timeline).filter { trim ? $0.trimInside < $1.trimInside : $0.inside < $1.inside }
                    if !worse.isEmpty {
                        try await act(trim ? "trimIncrease" : "fabricIncrease")
                        try expect(worse.contains { $0.0.number == session.inspectionFrame }, "jump to a local regression")
                    }
                }
                try await act("acceptMotionFit")
                var revised = prior
                revised.motionFit = review.fit
                try expect(session.recipe == revised && session.motionReview == nil && session.isEdited, "replace only offsets")
                try await act("undo")
                try expect(session.recipe == prior && !session.canUndo && !session.isEdited, "undo to saved correction")
                try await act("redo")
                try expect(session.recipe == revised, "redo correction")
                try await act("save")
                try await act("resetMotionFit")
                try expect(session.recipe.motionFit == nil, "reset")
                try await act("open")
                try await settle()
                let originalNow = try Data(contentsOf: source)
                try expect(originalNow == original && session.recipe == revised && !session.canUndo && !session.isEdited,
                           "reopen saved fit, untouched source, hands and face keys")
                let before = editor.committedSnapshot
                let adding = ContinuousClock.now
                try await act("insert")
                try await settle()
                let inserted = editor.committedSnapshot
                guard let id = editor.selection.activeObjectID, before.objects[id] == nil, !inserted.garments(on: id).isEmpty,
                      inserted.clips.count == before.clips.count + 3 else {
                    throw PolyCoreError.invalidOperation("Missing garment, Wave, Idle or standing pose.")
                }
                let removed = try editor.performUndoThrowing().snapshot
                try expect(removed.semanticHash() == before.semanticHash(), "undo fitted insertion")
                let restored = try editor.performRedoThrowing().snapshot
                try expect(restored.semanticHash() == inserted.semanticHash(), "redo fitted insertion")
                let exporting = ContinuousClock.now
                let output = try await Task.detached { try StudioDelivery.export(restored, bodyID: id) }.value
                try output.data.write(to: folder.appendingPathComponent(tag + ".glb"), options: .atomic)
                try output.report.write(to: folder.appendingPathComponent(tag + "-audit.txt"), atomically: true, encoding: .utf8)
                print("STUDIO REFINE \(tag) insertion and history \(exporting - adding), GLB round trip \(ContinuousClock.now - exporting)")
                if mira { _ = try editor.performUndoThrowing() }
            }
            print("STUDIO PASS contact regions, actual fit preview, cancel, replace, history, reopen, insertion and GLB \(ContinuousClock.now - started)")
            return
        }
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_BODY"] == "1" {
            typealias Part = StudioCharacter.BodyFeature
            let started = ContinuousClock.now
            func drag(_ part: Part, _ points: CGFloat, side: CGFloat = 1, cancel: Bool = false,
                      pause: Bool = false, returnToStart: Bool = false, pictureName: String? = nil) async throws {
                try await replayShapeDrag(part, points, side: side, cancel: cancel, pause: pause,
                                          returnToStart: returnToStart, pictureName: pictureName, picture: picture)
            }
            for preset in [StudioCharacter.Preset.mira, .theo] {
                let illustrated = preset == .mira
                let tag = illustrated ? "shape" : "natural"
                let prefix = illustrated ? "Controls" : "Natural"
                var source = StudioCharacter(preset)
                if illustrated, let file = ProcessInfo.processInfo.environment["MACPOLY_STUDIO_BODY_FIT"] {
                    source = try StudioCharacter.read(Data(contentsOf: URL(fileURLWithPath: file)))
                    try expect(source.motionFit != nil, "existing fitted recipe")
                } else {
                    source.fittings.outerwear = illustrated ? .shirt : .jacket
                }
                source.posture = nil
                source.stance.leftArm = 20
                source.stance.rightArm = 20
                source.stance.leftForearm = 17
                source.stance.rightForearm = 17
                source.motion = .wave
                source.speed = 1.1
                source.teeth = true
                source.fittings.leftHand = .point
                source.fittings.rightHand = .fist
                source.controls.left[.index, axis: 0] = 24
                source.controls.right[.thumb, axis: 0] = 40
                var grin = source.baseFacePose
                grin.smileL = 1; grin.smileR = 0.45; grin.lidL = 1; grin.lidR = 0.9
                grin.jaw = 0.65; grin.browL = 0.2; grin.browR = -0.2
                for f in [9, 15, 21] {
                    try source.editFace(.add(f == 15 ? grin : source.baseFacePose), frame: f, last: 72)
                }
                let old = folder.appendingPathComponent(tag + "-before.mpcharacter")
                try source.encoded().write(to: old, options: .atomic)
                try session.open(from: old)
                session.testURL = folder.appendingPathComponent(prefix + ".mpcharacter")
                session.angle = 0
                session.bodyPart = .waist
                try await act("Body")
                try await picture(tag + "-before")
                let prior = session.bodyDimensions
                try expect(prior.count == 7 && session.recipe == source, "measured starting figure")
                try await drag(.waist, -36, side: -1, cancel: true)
                try expect(session.recipe == source && !session.canUndo, "Escape restores fit and clean history")
                try await drag(.waist, -36, side: -1, pause: true)
                let narrow = session.recipe
                try expect(narrow.motionFit == nil && narrow.fittings.waist < source.fittings.waist, "narrow waist and release motion fit")
                if source.motionFit != nil {
                    try expect(session.notice.contains("Cut changed"), "flag fit invalidation")
                    print("STUDIO BODY real fitted offsets cleared, Escape and undo restore the original")
                }
                try expect(session.canUndo, "finished drag recorded in history")
                try await act("undo")
                try expect(session.recipe == source && !session.canUndo && session.canRedo, "one undo for a long drag")
                try await drag(.hips, 26, returnToStart: true)
                try expect(session.recipe == source && session.canRedo, "return to start keeps redo")
                try await act("redo")
                try expect(session.recipe == narrow, "redo waist")
                try await act("bodyLock")
                try await drag(.hips, 30)
                try expect(session.bodyLocks.contains(.hips) && session.recipe == narrow, "locked handles")
                try await act("bodyLock")
                try await drag(.hips, 28)
                try await drag(.chest, 23, side: -1)
                try await drag(.upperArm, 30)
                try await drag(.forearm, -38, side: -1)
                try await drag(.knee, 30)
                try await drag(.shoulders, 34, pictureName: illustrated ? "shape-drag" : nil)
                try await act("shapePlus")
                try await act("bodyMode.Sliders")
                try await act("control.Shoulders", decrement: true)
                try await act("undo")
                try await act("bodyMode.Shape")
                try await act("bodyLock")
                try await drag(.waist, 0)
                try await picture(tag + "-after")
                let revised = session.recipe
                try expect(revised.controls.left == source.controls.left && revised.controls.right == source.controls.right
                    && revised.posture == source.posture && revised.faceKeys(last: 72) == source.faceKeys(last: 72)
                    && revised.fittings.outerwear == source.fittings.outerwear, "preserve fingers, face poses and garment")
                var table = ["feature,before_cm,after_cm,before_setting,after_setting"]
                for part in Part.front {
                    guard let a = prior[part], let b = session.bodyDimensions[part] else {
                        throw PolyCoreError.invalidOperation("Missing dimension " + part.rawValue)
                    }
                    table.append("\(part.rawValue),\(a*100),\(b*100),\(source[shape: part]),\(revised[shape: part])")
                    try expect((b - a) * (revised[shape: part] - source[shape: part]) > 0,
                               "\(part.rawValue) moves in the drag direction, \(a) → \(b)")
                }
                try table.joined(separator: "\n").write(to: folder.appendingPathComponent(tag + "-dimensions.csv"),
                                                        atomically: true, encoding: .utf8)
                try await act("save")
                try await drag(.waist, 18)
                try expect(session.isEdited, "dirty after shape change")
                try await act("open")
                try await settle()
                try expect(session.recipe == revised && !session.isEdited && !session.canUndo && session.bodyLocks.isEmpty,
                           "reopened shape with fresh history and locks")
                try await act("Motion")
                try await settle()
                let end = session.frameCount
                let projection = revised.faceKeys(last: end)
                try expect(end > 0 && projection.count == 3, "Wave and all three expression poses")
                let peak = projection[1].frame
                print("STUDIO BODY \(tag) Wave end \(end) blink peak \(peak)")
                try await act("Expression")
                try await settle()
                try await act("faceKey.\(peak)")
                try await settle()
                try expect(session.faceSample == grin, "authored facial peak after shaping")
                try await act("Motion")
                try await picture(tag + "-wave")
                let before = editor.committedSnapshot
                let adding = ContinuousClock.now
                try await act("insert")
                try await settle()
                let inserted = editor.committedSnapshot
                guard let id = editor.selection.activeObjectID, before.objects[id] == nil,
                      let data = inserted.objects[id]?.kind.meshData, let binding = data.skinBinding,
                      let rig = inserted.skeletons[binding.skeletonID],
                      let clip = inserted.clips.values.first(where: { $0.name.hasSuffix(" Wave") }),
                      let lid = data.shapeKeys.first(where: { $0.name == "eyeBlinkLeft" }),
                      let jaw = data.shapeKeys.first(where: { $0.name == "jawOpen" }) else {
                    throw PolyCoreError.invalidOperation("Missing inserted body, rig or expressions.")
                }
                try expect(clip.endFrame == end, "inserted and preview durations match")
                let mid = (projection[0].frame + peak) / 2
                let expected = revised.facePose(frame: mid, last: end)
                let half = AnimationEvaluator.evaluate(snapshot: inserted, clipID: clip.id, frame: mid)
                try expect(expected.lidL > 0 && expected.lidL < 1 &&
                    abs((half.shapeKeyWeights[lid.id] ?? -1) - expected.lidL) < 1e-6 &&
                    abs((half.shapeKeyWeights[jaw.id] ?? -1) - expected.jaw) < 1e-6, "facial motion on inserted figure")
                let bones = try HumanBones(rig)
                guard let left = bones.left.fullHand, let right = bones.right.fullHand else {
                    throw PolyCoreError.invalidOperation("Missing finger controls.")
                }
                for finger in [left.digits[1][0], right.digits[0][0]] {
                    for motion in inserted.clips.values where motion.moves(rig.id, in: inserted) {
                        try expect(motion.tracks.contains { $0.target == .jointRotation(rig.id, finger) }, "animated finger")
                    }
                }
                try expect(inserted.clips.count == before.clips.count + 3, "Wave, Idle and Picture Pose")
                let removed = try editor.performUndoThrowing().snapshot
                try expect(removed.semanticHash() == before.semanticHash(), "undo insertion")
                let restored = try editor.performRedoThrowing().snapshot
                try expect(restored.semanticHash() == inserted.semanticHash(), "redo insertion")
                let exporting = ContinuousClock.now
                let output = try await Task.detached { try StudioDelivery.export(restored, bodyID: id) }.value
                try output.data.write(to: folder.appendingPathComponent(prefix + ".glb"), options: .atomic)
                try output.report.write(to: folder.appendingPathComponent(tag + "-audit.txt"), atomically: true, encoding: .utf8)
                print("STUDIO BODY \(tag) insertion with undo/redo \(exporting - adding) export/reimport \(ContinuousClock.now - exporting)")
                if illustrated { _ = try editor.performUndoThrowing() }
            }
            print("STUDIO PASS body shapes, cancel, locks, grouped history, fingers, facial keys, save/reopen, scene undo and GLB \(ContinuousClock.now - started)")
            return
        }
        if ProcessInfo.processInfo.environment["MACPOLY_STUDIO_PERFORMANCE"] == "1" {
            let started = ContinuousClock.now
            // Start from a real legacy recipe. It has no face timeline.
            var legacy = StudioCharacter()
            legacy.motion = .wave
            legacy.speed = 1.1
            legacy.fittings.leftHand = .point
            legacy.fittings.rightHand = .fist
            legacy.controls.left[.index, axis: 0] = 24
            legacy.stance.joints.headTurn = -8
            legacy.stance.joints.left.wristRoll = 15
            let old = folder.appendingPathComponent("Before.mpcharacter")
            try legacy.encoded().write(to: old, options: .atomic)
            try session.open(from: old)
            session.angle = 0
            try await act("Expression")
            try await act("faceMode.Performance")
            try await act("faceTeeth")
            try await settle()
            try expect(session.timelineReady && session.frameCount == 72, "exact Wave range")
            try expect(session.recipe.teeth, "live fitted teeth")
            try await act("faceEnd")
            try expect(session.timelineFrame == 72, "playable endpoint")
            try await act("faceStart")
            try await act("faceScrub", increment: true)
            try expect(session.timelineFrame > 0, "scrub forward")
            session.seekTimeline(14)
            try await act("faceNext")
            try expect(session.timelineFrame == 15, "exact face step, got \(session.timelineFrame)")
            try await picture("performance-before")
            let baseImage = session.image?.dataProvider?.data
            try await act("faceAdd")
            try await act("faceGrin")
            try await act("faceBlink")
            try await act("control.Eyelid R", decrement: true)
            try await act("control.Brow L", increment: true)
            try await act("control.Brow R", decrement: true)
            try await act("control.Jaw", increment: true)
            let first = session.recipe
            session.editing(true)
            session.faceField(\.smileR).wrappedValue = 0.62
            try await Task.sleep(for: .milliseconds(550))
            session.faceField(\.smileR).wrappedValue = 0.45
            session.editing(false)
            let peak = session.recipe
            try await act("undo")
            try expect(session.recipe == first, "one undo for paused facial gesture")
            try await act("redo")
            let pose = session.faceSample
            try expect(session.recipe == peak && pose.lidL == 1 && pose.lidR < 1 && pose.browL > 0 && pose.browR < 0
                       && pose.jaw > 0.55 && pose.smileR == 0.45, "independent keyed features")
            session.seekTimeline(17)
            try await act("Motion")
            try await settle()
            try expect(session.bodySample == 17 && (0...24).contains(session.step), "off-grid motion handoff")
            try await act("Hands")
            try await act("Expression")
            try await settle()
            try expect(session.timelineFrame == 17 && session.performing, "exact cursor through hands")
            try await act("faceKey.15")
            try await act("facePrev")
            print("STUDIO PERFORMANCE stepped to frame \(session.timelineFrame)")
            try expect(session.timelineFrame == 14 && session.faceKey == nil, "previous exact frame")
            session.seekTimeline(9)
            try await act("faceAdd")
            try await act("faceBase")
            try await act("faceCopy")
            session.seekTimeline(21)
            try await act("facePaste")
            let three = session.recipe
            try expect(session.faceSample == legacy.baseFacePose && session.faceKeys.map(\.frame) == [9, 15, 21], "add and paste")
            try await act("faceKey.15")
            try await act("faceCopy")
            try await act("faceKey.21")
            try await act("faceReplace")
            try expect(session.faceSample == pose && session.faceKeys.count == 3, "replace only the selected pose")
            try await act("undo")
            try expect(session.recipe == three, "undo replace")
            try await act("faceDelete")
            try expect(session.faceKey == nil && session.faceKeys.count == 2, "delete one pose")
            try await act("undo")
            try expect(session.recipe == three, "undo delete")
            try await act("faceKey.15")
            try await picture("performance-peak")
            guard let baseImage, let changed = session.image?.dataProvider?.data, !CFEqual(baseImage, changed) else {
                throw PolyCoreError.invalidOperation("The authored face did not change on frame 15.")
            }
            session.seekTimeline(12)
            try await picture("performance-between")
            try expect(session.faceSample.lidL == 0.5 && session.faceKey == nil, "intermediate blink")
            try await act("facePlay")
            let deadline = ContinuousClock.now + .seconds(60)
            while session.timelineFrame == 12 && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(60))
            }
            try await act("facePlay")
            try expect(!session.playing && session.timelineFrame != 12 && session.recipe == three, "play, pause without edits")
            try await act("faceMode.Base")
            try await settle()
            try expect(!session.animated && session.recipe.baseFacePose == legacy.baseFacePose, "standing base unchanged")
            try await act("faceMode.Performance")
            try await settle()
            try await act("faceKey.15")
            try await act("save")
            try await act("faceDelete")
            try expect(session.isEdited, "dirty after deleting saved key")
            try await act("open")
            try await settle()
            try expect(session.recipe == three && !session.canUndo && !session.isEdited && session.copiedFace == nil,
                       "performance survives reopen with fresh history")
            try await act("faceKey.15")
            try await picture("performance-reopened")
            try expect(session.faceSample == pose && session.recipe.posture == legacy.posture
                       && session.recipe.controls.left == legacy.controls.left
                       && session.recipe.fittings == legacy.fittings, "pose and hand edits survived")
            print("STUDIO PERFORMANCE controls \(ContinuousClock.now - started)")
            let before = editor.committedSnapshot
            let adding = ContinuousClock.now
            try await act("insert")
            try await settle()
            let inserted = editor.committedSnapshot
            guard let id = editor.selection.activeObjectID, before.objects[id] == nil,
                  let data = inserted.objects[id]?.kind.meshData,
                  let clip = inserted.clips.values.first(where: { $0.name.hasSuffix(" Wave") }),
                  let lid = data.shapeKeys.first(where: { $0.name == "eyeBlinkLeft" }) else {
                throw PolyCoreError.invalidOperation("Missing keyed figure.")
            }
            let half = AnimationEvaluator.evaluate(snapshot: inserted, clipID: clip.id, frame: 12)
            try expect(abs((half.shapeKeyWeights[lid.id] ?? -1) - 0.5) < 1e-6 && inserted.clips.count == before.clips.count + 3,
                       "inserted blink and pose")
            let removed = try editor.performUndoThrowing().snapshot
            try expect(removed.semanticHash() == before.semanticHash(), "undo facial performance insertion")
            let restored = try editor.performRedoThrowing().snapshot
            try expect(restored.semanticHash() == inserted.semanticHash(), "redo facial performance insertion")
            let exporting = ContinuousClock.now
            print("STUDIO PERFORMANCE insertion with undo/redo \(exporting - adding)")
            let output = try await Task.detached { try StudioDelivery.export(restored, bodyID: id) }.value
            try output.data.write(to: folder.appendingPathComponent("Controls.glb"), options: .atomic)
            try output.report.write(to: folder.appendingPathComponent("Reimport.txt"), atomically: true, encoding: .utf8)
            print("STUDIO PERFORMANCE export and reimport \(ContinuousClock.now - exporting)")
            print("STUDIO PASS face poses 9, 15, 21, exact scrub, manual blink, grin, jaw, brows, teeth, gesture history, reopen and insertion")
            return
        }
        try await settle()
        let first = session.recipe
        try await act("Body")
        try await act("bodyMode.Sliders")
        try await act("control.Upper arm length", increment: true)
        let arm = session.recipe
        try expect(arm.controls.upperArm > 1, "upper arm")
        try await act("control.Forearm length", increment: true)
        try await act("control.Knee height", increment: true)
        let limbs = session.recipe
        try expect(limbs.controls.knee > 0.5 && limbs.controls.forearm > 1, "limb lengths")
        try await act("resetLimbs")
        try expect(session.recipe == first, "reset limbs")
        try await act("undo")
        try expect(session.recipe == limbs, "undo reset")
        try await act("redo")
        try expect(session.recipe == first, "redo reset")
        try await act("undo")
        // Include a pause longer than the old time-based grouping window.
        session.editing(true)
        session.field(\.fittings.chest).wrappedValue = 0.16
        try await Task.sleep(for: .milliseconds(530))
        session.field(\.fittings.chest).wrappedValue = 0.32
        session.editing(false)
        try await act("undo")
        try expect(session.recipe == limbs, "one undo per drag")
        session.editing(true)
        session.field(\.fittings.waist).wrappedValue = -0.2
        session.field(\.fittings.waist).wrappedValue = limbs.fittings.waist
        session.editing(false)
        try expect(session.recipe == limbs && session.canRedo, "return-to-origin preserves redo")
        session.editing(true)
        session.field(\.stance.joints.left.wristRoll).wrappedValue = 17
        session.field(\.stance.joints.left.wristRoll).wrappedValue = 0
        session.editing(false)
        try expect(session.recipe == limbs && session.canRedo, "returning wrist to zero keeps implicit posture")
        try await act("redo")
        try expect(session.recipe.fittings.chest == 0.32, "redo full drag")
        try await act("control.Waist", increment: true)
        try expect(session.recipe.fittings.waist > 0, "torso control")
        try await picture("body")
        try await act("Face")
        try await settle()
        let image = session.image?.dataProvider?.data
        try await act("landmark.Jaw.L", increment: true)
        let jaw = session.recipe.face
        try await act("landmark.Eyes.L", increment: true)
        try expect(jaw[.jaw] > first.face[.jaw] && session.recipe.face[.eyeSpacing] > jaw[.eyeSpacing], "landmarks")
        try await act("undo")
        try expect(session.recipe.face == jaw, "independent landmark undo")
        try await act("redo")
        try await picture("face")
        guard let image, let changed = session.image?.dataProvider?.data, !CFEqual(image, changed) else {
            throw PolyCoreError.invalidOperation("Landmarks failed to change the face preview.")
        }
        try await act("Expression")
        try await act("control.Smile L", increment: true)
        try await act("control.Blink R", increment: true)
        try expect(session.recipe[.smile, left: true] > first.smile && session.recipe[.smile, left: false] == first.smile
                   && session.recipe[.eyelid, left: false] > 0 && session.recipe[.eyelid, left: true] == 0, "expression sides")
        try await picture("expression")
        try await act("Hands")
        try await act("gesture.fist")
        try await act("control.Thumb", increment: true)
        try await picture("left")
        let fist = session.recipe
        let closed = session.image?.dataProvider?.data
        try await act("handPage.Fingers")
        try await act("digit.Index")
        for _ in 0..<4 { try await act("control.Knuckle bend", decrement: true) }
        for _ in 0..<5 { try await act("control.Middle bend", decrement: true) }
        for _ in 0..<4 { try await act("control.Tip bend", decrement: true) }
        try await act("control.Side angle", increment: true)
        let index = session.recipe
        try expect((0..<4).allSatisfy { index.controls.left[.index, axis: $0] != nil }
                   && !index.controls.left.customized(.middle) && index.controls.right == fist.controls.right, "individual finger")
        try await picture("digits")
        guard let closed, let open = session.image?.dataProvider?.data, !CFEqual(closed, open) else {
            throw PolyCoreError.invalidOperation("Index controls did not change the hand preview.")
        }
        try await act("resetDigit")
        try expect(session.recipe == fist, "reset index only")
        try await act("undo")
        try expect(session.recipe == index, "undo finger reset")
        try await act("handPage.Gesture")
        try await act("right")
        try await act("gesture.point")
        try await act("control.Spread", increment: true)
        try expect(session.recipe.fittings.leftHand == .fist && session.recipe.fittings.rightHand == .point
                   && session.recipe.controls.left.thumb > 0 && session.recipe.controls.right.spread > 0, "independent hands")
        try await picture("right")
        try await act("handPage.Fingers")
        try await act("digit.Thumb")
        try await act("control.Opposition", decrement: true)
        try await act("control.Across palm", increment: true)
        try expect(session.recipe.controls.right.customized(.thumb) && session.recipe.controls.left == index.controls.left,
                   "independent thumb")
        try await picture("thumb")
        try await act("Hair")
        try await act("control.Fringe over eyes", increment: true)
        try await act("control.Tip depth", increment: true)
        try expect(session.recipe.fringe > first.fringe && session.recipe[groom: "Fringe"][tip: 0].z > 0, "guide depth")
        try await picture("hair")
        try await act("Wardrobe")
        try await act("outerwear.shirt")
        try await act("control.Ease", increment: true)
        try expect(session.recipe.fittings.outerwear == .shirt && session.recipe.fittings.ease > first.fittings.ease, "shirt fit")
        try await picture("wardrobe")
        try await act("Motion")
        try await act("standing")
        for _ in 0..<3 { try await act("control.Left arm lift", increment: true) }
        for _ in 0..<5 { try await act("control.Left forearm angle", increment: true) }
        try await act("control.Left wrist roll", increment: true)
        try await act("control.Right wrist bend", decrement: true)
        try expect(session.recipe.stance.joints.left.wristRoll > 0 && session.recipe.stance.joints.right.wristBend < 0
                   && session.recipe.stance.joints.right.wristRoll == 0, "wrist isolation")
        try await picture("standing")
        try await act("joints.Spine")
        try await act("control.Head tilt", increment: true)
        try await act("control.Head turn", decrement: true)
        try await act("control.Head nod", increment: true)
        for _ in 0..<2 { try await act("control.Chest turn", increment: true) }
        try await act("control.Forward lean", increment: true)
        try expect(session.recipe.stance.leftArm > 48 && session.recipe.stance.leftForearm > 100
                   && session.recipe.stance.rightArm == 12 && session.recipe.stance.tilt > 0
                   && session.recipe.stance.joints.headTurn < 0 && session.recipe.stance.joints.headNod > 0
                   && session.recipe.stance.joints.chestTurn > 0 && session.recipe.stance.joints.lean > 0, "manual pose")
        try await picture("spine")
        try await act("joints.Legs")
        for _ in 0..<3 {
            try await act("control.Left step", increment: true)
            try await act("control.Left lift", increment: true)
        }
        try await act("control.Left ankle pitch", increment: true)
        try await act("control.Right foot turn", increment: true)
        let raised = session.recipe.stance.joints
        try expect(raised.left.lift > 0 && raised.left.step > 0 && raised.left.pitch > 0 && raised.right.toeOut > 0
                   && raised.right.lift == 0 && raised.left.toeOut == 0, "independent foot")
        try await picture("legs")
        try await act("clip")
        try await act("motion.wave")
        try await act("control.Speed", increment: true)
        try await act("scrub", increment: true)
        try await picture("wave")
        try expect(session.recipe.motion == .wave && session.recipe.speed > 1 && session.step == 11 && session.frameCount > 0, "wave")
        let sample = session.step
        try await act("playback")
        for _ in 0..<200 where session.step == sample && session.playing {
            try await Task.sleep(for: .milliseconds(50))
        }
        try expect(session.playing && session.step != sample, "sample advanced")
        try await act("playback")
        try await settle()
        try expect(!session.playing, "pause")
        let paused = session.step
        try await act("Hands")
        try await settle()
        try expect(session.animated && paused == session.step, "hand preview keeps clip sample")
        try await act("Wardrobe")
        let prior = session.recipe
        try await act("measureFit")
        let limit = ContinuousClock.now + .seconds(120)
        while session.checkingFit && ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(100)) }
        guard let review = session.fitReview else {
            throw PolyCoreError.invalidOperation("Missing fit review. \(session.error)")
        }
        print("STUDIO FIT \(review)")
        try expect(session.recipe == prior && review.current.frames == 14, "read-only motion fit")
        try await act("inspectFit")
        try await picture("fit")
        try expect(session.animated != review.current.worstIsPose && session.step == review.current.worstStep, "inspect fit")
        guard let better = review.proposal else { throw PolyCoreError.invalidOperation("No shirt fit improvement.") }
        try await act("applyFit")
        let fitted = session.recipe
        try expect(fitted.fittings.ease == better.ease && session.fitReview == nil, "apply reviewed fit")
        try await act("undo")
        try expect(session.recipe == prior && session.fitReview == nil, "undo fit")
        try await act("redo")
        try expect(session.recipe == fitted, "redo fit")
        try fitted.encoded().write(to: folder.appendingPathComponent("Wave-before.mpcharacter"), options: .atomic)
        try await act("control.Limit per point (mm)", decrement: true)
        try expect(session.maxShift < 14, "adjust fitting bound")
        try await act("control.Limit per point (mm)", increment: true)
        try await act("fitThroughMotion")
        let deadline = ContinuousClock.now + .seconds(180)
        while session.checkingFit && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
        guard let check = session.motionReview, let fit = check.fit else {
            throw PolyCoreError.invalidOperation("No improved motion fit. \(session.error) \(String(describing: session.motionReview?.after))")
        }
        var rows = ["frame,used_for_fit,fabric_before,fabric_after,under5_before,under5_after,min_mm_before,min_mm_after,trim_before,trim_after,trim_min_mm_before,trim_min_mm_after"]
        for (a, b) in zip(check.before.timeline, check.after.timeline) {
            rows.append("\(a.number),\(a.usedForFit),\(a.inside),\(b.inside),\(a.tight),\(b.tight),\(a.minimum),\(b.minimum),\(a.trimInside),\(b.trimInside),\(a.trimMinimum),\(b.trimMinimum)")
        }
        try rows.joined(separator: "\n").write(to: folder.appendingPathComponent("Motion-clearance.csv"), atomically: true, encoding: .utf8)
        print("STUDIO MOTION \(check.before.frames) frames, inside \(check.before.inside) to \(check.after.inside), trim \(check.before.trimInside) to \(check.after.trimInside)")
        print("STUDIO SHIFT \(check.moved) points, max \(check.largestMM) mm, average \(check.averageMM) mm")
        try expect(session.recipe == fitted && check.before.frames == 73 && check.after.betweenFrames == 60
                   && check.after.inside < check.before.inside && check.after.trimInside <= check.before.trimInside,
                   "independent full motion check")
        try await picture("clearance-before")
        let uncorrected = session.image?.dataProvider?.data
        try await act("review.After")
        try await act("Wardrobe")
        try expect(session.animated && session.showingFit && !session.save(asCopy: true), "review stays on clip and blocks save")
        try await picture("clearance-after")
        guard let uncorrected, let corrected = session.image?.dataProvider?.data,
              !CFEqual(uncorrected, corrected) else { throw PolyCoreError.invalidOperation("No clothing change was visible.") }
        try expect(session.inspectionFrame == check.before.worstFrame && session.recipe == fitted, "same preview frame")
        try await act("fitNext")
        try expect(session.inspectionFrame == check.before.worstFrame + 1, "single frame advance")
        try await act("fitWorst")
        try expect(session.inspectionFrame == check.after.worstFrame, "exact lowest gap frame")
        if zip(check.before.timeline, check.after.timeline).contains(where: { $0.trimInside < $1.trimInside }) {
            try await act("trimIncrease")
            let frame = session.inspectionFrame ?? 0
            try expect(check.after.timeline[frame].trimInside > check.before.timeline[frame].trimInside,
                       "inspect local trim regression")
            try await picture("trim")
        }
        try await act("fitSurface.Trim")
        try await act("fitWorst")
        try expect(check.after.timeline[session.inspectionFrame ?? 0].trimMinimum == check.after.trimMinimum,
                   "inspect trim minimum separately")
        try await act("fitSurface.Fabric")
        try await act("acceptMotionFit")
        let correctedRecipe = session.recipe
        try expect(correctedRecipe.motionFit == fit && session.motionReview == nil, "commit reviewed offsets")
        try await act("undo")
        try expect(session.recipe == fitted, "one undo removes motion adjustment")
        try await act("redo")
        try await act("control.Fit strength", decrement: true)
        try expect((session.recipe.motionFit?.amount ?? 1) < 1, "scale adjustment")
        let partial = session.recipe
        try await picture("strength")
        try await act("checkCurrentFit")
        let recheck = ContinuousClock.now + .seconds(180)
        while session.checkingFit && ContinuousClock.now < recheck { try await Task.sleep(for: .milliseconds(100)) }
        guard let current = session.motionReview, let amount = partial.motionFit?.amount else {
            throw PolyCoreError.invalidOperation("Missing current fit check. \(session.error)")
        }
        try expect(current.fit == partial.motionFit && current.after.frames == 73 && session.showingFit
                   && abs(current.averageMM - check.averageMM * amount) < 1e-5, "recheck actual strength")
        print("STUDIO STRENGTH \(amount), inside \(current.after.inside), trim \(current.after.trimInside), worst \(current.after.minimum)")
        try await act("leaveMotionFit")
        try expect(session.recipe == partial, "recheck leaves draft alone")
        try await act("undo")
        try expect(session.recipe == correctedRecipe, "undo fit amount")
        try await act("control.Sleeves", decrement: true)
        try expect(session.recipe.motionFit == nil, "recut invalidates offsets")
        try await act("undo")
        try expect(session.recipe == correctedRecipe, "undo recut restores offsets")
        try correctedRecipe.encoded().write(to: folder.appendingPathComponent("Wave-after.mpcharacter"), options: .atomic)
        try await act("Face")
        try await act("facePage.Profile")
        try await picture("profile-before")
        let profile = session.image?.dataProvider?.data
        try await act("profile.Chin", increment: true)
        try expect(session.recipe.motionFit == nil, "face edit releases collar")
        try expect(session.recipe.face[.chin] > fitted.face[.chin] && session.recipe.face[.faceLength] == fitted.face[.faceLength],
                   "chin projection")
        try await act("undo")
        try expect(session.recipe == correctedRecipe, "undo chin projection")
        try await act("redo")
        for _ in 0..<6 {
            try await act("profile.Chin", increment: true)
            try await act("profile.Nose", increment: true)
        }
        try await act("profile.Mouth", decrement: true)
        try await picture("profile-after")
        guard let profile, let faceResult = session.image?.dataProvider?.data,
              !CFEqual(profile, faceResult) else { throw PolyCoreError.invalidOperation("No profile change was visible.") }
        try await act("facePage.Front")
        try await act("Hair")
        try await act("layer.Side Locks")
        try await act("lockSide.Left")
        try await picture("locks-before")
        let hair = session.image?.dataProvider?.data
        for _ in 0..<2 { try await act("guideX", increment: true) }
        try await act("guideY", decrement: true)
        try await act("lockHandle.Bend")
        try await act("control.Bend depth", increment: true)
        let locks = session.recipe
        let side = locks[groom: "Side Locks"]
        try expect(side[guide: 0, side: .left, bend: false].x > 0 && side[guide: 0, side: .left, bend: true].z > 0
                   && side[guide: 0, side: .right, bend: false] == .zero, "left lock")
        try await picture("locks-after")
        guard let hair, let groomed = session.image?.dataProvider?.data,
              !CFEqual(hair, groomed) else { throw PolyCoreError.invalidOperation("No changed locks in the preview.") }
        try await act("lockSide.Right")
        try await act("control.Bend depth", decrement: true)
        try expect(session.recipe[groom: "Side Locks"][guide: 0, side: .right, bend: true].z < 0, "right bend")
        try await act("resetHandle")
        try expect(session.recipe == locks, "reset only right bend")
        try await act("undo")
        try expect(session.recipe[groom: "Side Locks"][guide: 0, side: .right, bend: true].z < 0, "undo right reset")
        // Fit the new collar so that save, scene and GLB checks exercise
        // the corrected mesh together with the edited face and locks.
        try await act("Wardrobe")
        try await act("fitThroughMotion")
        let refit = ContinuousClock.now + .seconds(180)
        while session.checkingFit && ContinuousClock.now < refit { try await Task.sleep(for: .milliseconds(100)) }
        try await act("acceptMotionFit")
        try expect(session.recipe.motionFit != nil, "refit edited collar")
        try await act("Motion")
        let saved = session.recipe
        try await act("save")
        try expect(!session.isEdited, "save")
        try await act("motion.walk")
        try expect(session.isEdited, "unsaved change")
        let replacement = session.recipe
        let invalid = folder.appendingPathComponent("Invalid.mpcharacter")
        try Data("{}".utf8).write(to: invalid, options: .atomic)
        do {
            try session.open(from: invalid)
            throw PolyCoreError.invalidOperation("A malformed recipe replaced the draft.")
        } catch is DecodingError {}
        var stale = saved
        stale.fittings.sleeves = 0.28
        try JSONEncoder().encode(stale).write(to: invalid, options: .atomic)
        var rejected = false
        do { try session.open(from: invalid) } catch { rejected = true }
        try expect(rejected, "reject a mismatched garment patch before replacing the draft")
        try expect(session.recipe == replacement && session.canUndo && session.isEdited, "failed reopen preserves edits")
        try await act("open")
        try await settle()
        try expect(session.recipe == saved && !session.isEdited && !session.canUndo && !session.canRedo, "reopen and clear history")
        let before = editor.committedSnapshot
        try await act("insert")
        try await settle()
        let inserted = editor.committedSnapshot
        guard let id = editor.selection.activeObjectID, before.objects[id] == nil, let figure = inserted.objects[id],
              figure.figure?.face == saved.face, let rig = figure.kind.meshData?.skinBinding?.skeletonID,
              let skeleton = inserted.skeletons[rig] else { throw PolyCoreError.invalidOperation("Missing newly selected rig.") }
        try expect(inserted.clips.count == before.clips.count + 3 && inserted.garments(on: id).count == 1
                   && inserted.objects.values.contains { $0.hair != nil && $0.kind.meshData?.skinBinding?.skeletonID == rig },
                   "hair, garment and clips")
        let bones = try HumanBones(skeleton)
        for side in [bones.left, bones.right] {
            try expect(side.fingers.contains { skeleton.poseOverrides[$0.0] != nil }, "finger pose")
        }
        let removed = try editor.performUndoThrowing().snapshot
        try expect(removed.semanticHash() == before.semanticHash(), "single scene undo")
        let restored = try editor.performRedoThrowing().snapshot
        try expect(restored.semanticHash() == inserted.semanticHash(), "scene redo")
        let output = try await Task.detached { try StudioDelivery.export(restored, bodyID: id) }.value
        try output.data.write(to: folder.appendingPathComponent("Controls.glb"), options: .atomic)
        try output.report.write(to: folder.appendingPathComponent("Reimport.txt"), atomically: true, encoding: .utf8)
        print("STUDIO GLB \(output.report)")
        print("STUDIO PASS draft undo/redo, file reopen, insertion and scene undo/redo. \(session.joints) joints, \(session.keys) morphs, \(session.vertices) vertices, wave end \(session.frameCount)")
        try await act("Hands")
        try await settle()
    }
    #endif
}

/// One review owns one fixed garment, cut, motion and trial. Only the
/// diagram and cursor live on the main actor. The scan has no drawing work.
@MainActor @Observable final class StudioRangeReview {
    typealias Sweep = StudioClothingRange
    typealias Frame = Sweep.Frame
    let recipe: StudioCharacter
    let trial: StudioCharacter.MotionFit?
    let kind: Garment.Kind
    private(set) var table: Sweep.Table
    private(set) var coverage = Sweep.Coverage.keys
    private(set) var running = false
    private(set) var stopped = false
    private(set) var failure = ""
    private(set) var current: Frame
    var metric: Sweep.Metric = .crossed
    var closeUp = true
    var visible = false
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(_ recipe: StudioCharacter, source: Sweep.Piece, comparison: StudioCharacter.PoseClothing,
         useTrial: Bool, last: Int) {
        self.recipe = recipe
        kind = source.kind
        trial = useTrial ? comparison.replacement : nil
        let first = Frame(number: comparison.frame, source: source, adjusted: useTrial ? comparison.trial : nil)
        table = .init(first, last: last)
        current = first
    }

    var frames: [Int] { coverage.frames(in: recipe, anchor: table.anchor, last: table.last) }
    var pending: [Int] { table.pending(frames) }
    var unseen: Int { table.last + 1 - table.rows.count }
    var cursor: Int { table.rows.firstIndex { $0.number == current.number } ?? 0 }
    var worse: [Frame] { table.worse(metric) }
    var region: Sweep.Region? { closeUp ? current.focus(metric) : nil }
    var point: SIMD3<Double>? {
        guard let region else { return nil }
        return current.source.regions[region]?.point ?? current.adjusted?.regions[region]?.point
    }

    func setCoverage(_ requested: Sweep.Coverage) {
        guard !running else { return }
        coverage = requested
        stopped = false
        failure = ""
    }

    // Peak, scrubbing and ordinary frame steps can land on a regression
    // by coincidence. Only a deliberate warning jump starts a cycle.
    @ObservationIgnored private var cycling: Sweep.Metric?

    func select(_ frame: Frame, increase: Bool) {
        current = frame
        cycling = increase ? metric : nil
    }

    func nextIncrease() -> Frame? {
        let warnings = worse
        guard !warnings.isEmpty else { return nil }
        guard cycling == metric, let i = warnings.firstIndex(where: { $0.number == current.number }) else { return warnings.first }
        return warnings[(i + 1) % warnings.count]
    }

    func stop() {
        generation += 1
        job?.cancel()
        job = nil
        if running { stopped = true }
        running = false
    }

    fileprivate func run(_ preview: CharacterStudioPreview) {
        let remaining = pending
        guard !running, !remaining.isEmpty else { return }
        generation += 1
        cycling = nil
        let ticket = generation, value = recipe, garment = kind, fit = trial
        running = true
        stopped = false
        failure = ""
        job = Task.detached(priority: .utility) { [weak self] in
            do {
                let copy = await preview.clothingModel()
                try Task.checkCancellation()
                let scan = try Sweep(model: copy, recipe: value, kind: garment, trial: fit)
                for frame in remaining {
                    let measured = try scan.measure(frame)
                    try Task.checkCancellation()
                    await self?.record(measured, ticket: ticket)
                }
                await self?.finish(ticket, error: "")
            } catch {
                if !Task.isCancelled { await self?.finish(ticket, error: error.localizedDescription) }
            }
        }
    }

    private func record(_ frame: Frame, ticket: Int) {
        guard running, ticket == generation else { return }
        table.record(frame)
    }

    private func finish(_ ticket: Int, error: String) {
        guard ticket == generation else { return }
        running = false
        job = nil
        failure = error
    }
}

/// A renderer belongs to one draft. Frames are bounded and keyed by all settings
/// affecting their appearance. No generated mesh is shared with a live document.
struct StudioHemTrial: Equatable, Sendable {
    let original: Int
    var amount: Int
    var angle = -45
    var after = true
}

private actor CharacterStudioPreview {
    private lazy var artist = PictureArtist()
    private var model = StudioCharacter.Preview()
    func clothingModel() -> StudioCharacter.Preview { model }

    func clothing(_ recipe: StudioCharacter, frame: Int, adjusting: Garment.Kind?,
                  region: StudioCharacter.Clearance.Region?, budgetMM: Double) throws -> StudioCharacter.PoseClothing {
        try model.clothing(recipe, frame: frame, adjusting: adjusting, region: region, budgetMM: budgetMM)
    }

    private var cached: StudioCharacter.Preview.FrameSource?
    // Prepared once per performance. Scrubbing and orbiting share the same copy.
    private var portraitCopy: StudioCharacter.Preview.FrameSource?
    private let useSoftware = ProcessInfo.processInfo.environment["MACPOLY_SIMULATE_NO_METAL"] == "1"
        || MTLCreateSystemDefaultDevice() == nil
    private var previous: StudioCharacter?
    private var images: [Int: CGImage] = [:]
    private var lastView: Viewpoint?
    struct Viewpoint: Equatable, Sendable {
        var azimuth: Int
        var portrait: Bool
        var portraitMaterials: Bool
        var leftHand: Bool?
        var fingerAngle: Double?
        var upperBody: Bool
        var lowerBody: Bool
        var animated: Bool
        var zoom: Double
        var fitting: Bool
        var torso: Bool
        var focus: SIMD3<Double>?
        var reviewLeftArm: Bool?
        var editFace: Bool
        var hidePortraitHair: Bool
        var clayFace: Bool
        var frameStrands: Bool
        var editFigure: Bool
        var draftWidth: Bool
        var hem: StudioHemTrial?
    }
    struct Frame: Sendable {
        let image: CGImage
        let wrist: SIMD3<Double>?
        let fingerPins: [[SIMD2<Double>]]
        let portraitMarks: [StudioCharacter.FacePin: StudioSoftwarePreview.FaceMark]
        let widths: [StudioCharacter.BodyFeature: StudioSoftwarePreview.WidthMarkers]
        let hem: StudioCharacter.WearReview.Frame?
        let layers: [HairLayer]
        let joints: Int, vertices: Int, keys: Int, last: Int
        let arm: Double, leg: Double
        let steps: [Bool: [StudioCharacter.FootFrame]]
        let dimensions: [StudioCharacter.BodyFeature: Double]
    }
    private var measure: BodyMeasure?
    private var dimensions = [StudioCharacter.BodyFeature: Double]()

    func draw(_ recipe: StudioCharacter, view: Viewpoint, step: Int, exactFrame: Int?) async throws -> Frame {
        try Task.checkCancellation()
        var draft: StudioCharacter.Preview.FrameSource?
        if view.draftWidth, let cached, let previous, lastView?.editFigure == true {
            draft = try cached.previewWidths(from: previous, to: recipe)
        } else if previous != recipe || lastView?.animated != view.animated || cached == nil
            || (view.lowerBody && cached?.steps.isEmpty == true) {
            let result = try model.prepare(recipe, animated: view.animated, inspectLegs: view.lowerBody)
            try Task.checkCancellation()
            cached = result
            portraitCopy = nil
            previous = recipe
            images.removeAll()
            if let rig = result.scene.skeletons[result.skeletonID] {
                measure = BodyMeasure(try HumanBones(rig))
                dimensions = recipe.bodyDimensions(in: result.scene, bodyID: result.bodyID)
            }
        }
        if view != lastView {
            images.removeAll()
            lastView = view
        }
        guard let result = draft ?? cached, let rig = result.scene.skeletons[result.skeletonID] else {
            throw PolyCoreError.invalidOperation("No Studio skeleton.")
        }
        let scene: DocumentSnapshot
        if view.portraitMaterials {
            if let portraitCopy {
                scene = portraitCopy.scene
            } else {
                let colored = try result.withPortraitMaterials()
                portraitCopy = colored
                scene = colored.scene
            }
        } else {
            scene = result.scene
        }
        let end = result.clipID.flatMap { scene.clips[$0]?.endFrame } ?? 0
        let sample = min(end, exactFrame ?? step * end / 24)
        var wrist: SIMD3<Double>?
        let hem = try view.hem.map {
            try recipe.compareHem(in: result, model: model, frame: sample, original: $0.original, adjusted: $0.amount)
        }
        var marks = [StudioCharacter.FacePin: StudioSoftwarePreview.FaceMark]()
        var widths = [StudioCharacter.BodyFeature: StudioSoftwarePreview.WidthMarkers]()
        let image: CGImage
        var pins = [[SIMD2<Double>]]()
        if let left = view.leftHand, let angle = view.fingerAngle {
            (image, pins) = try StudioSoftwarePreview.hand(result, frame: sample, left: left, angle: angle, side: 768)
        } else if let existing = images[sample] {
            image = existing
        } else {
            let h = recipe.height, u = recipe.head * h
            var middle = SIMD3<Double>(0, h * 0.51, 0)
            var radius = SIMD3(0.36, 0.51, 0.18) * h
            if let hem = view.hem {
                let side = Double(hem.angle) / 45
                middle = SIMD3(side * 0.066, recipe.legs - 0.016, 0.03) * h
                radius = SIMD3(repeating: h * (hem.angle == 0 ? 0.147 : 0.104))
            } else if view.editFigure {
                middle.y = h * (recipe.legs + 0.42 * (1 - recipe.head - 0.022 - recipe.legs))
                radius = SIMD3(0.285, 0.285, 0.17) * h
            } else if view.torso && view.portrait {
                middle.y = h * (recipe.legs + 0.29 * (1 - recipe.head - recipe.legs))
                radius = SIMD3(0.29, 0.29, 0.19) * h
            } else if let focus = view.focus, view.fitting && !view.portrait {
                middle = focus
                radius = SIMD3(repeating: h * 0.106)
            } else if let left = view.reviewLeftArm {
                let hand = try HumanBones(rig).side(isLeft: left).hand
                let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: result.clipID, frame: sample)
                let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
                guard let joint = solved.jointWorldMatrices[hand] else {
                    throw PolyCoreError.invalidOperation("Missing wrist.")
                }
                middle = joint.transformPoint(.zero)
                wrist = middle
                radius = SIMD3(repeating: h * 0.106)
            } else if view.fitting && !view.portrait {
                middle.y = h * (recipe.legs + (1 - recipe.head - recipe.legs) * 0.48)
                radius = SIMD3(0.29, 0.265, 0.12) * h
            } else if view.lowerBody && view.portrait {
                middle.y = h * recipe.legs * 0.51
                radius = SIMD3(0.26, max(0.27, recipe.legs * 0.56), 0.23) * h
            } else if view.upperBody && view.portrait {
                middle.y = h * 0.74
                radius = SIMD3(0.315, 0.31, 0.17) * h
            } else if let left = view.leftHand {
                let arm = try HumanBones(rig).side(isLeft: left)
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: result.clipID, frame: sample).pose
                let joints = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true).jointWorldMatrices
                let points = ([arm.hand] + arm.fingers.map(\.0)).compactMap { joints[$0]?.transformPoint(.zero) }
                if !points.isEmpty { middle = points.reduce(.zero, +) / Double(points.count) }
                let reach = points.map { simd_distance($0, middle) }.max() ?? 0
                radius = SIMD3(repeating: max(reach * 1.45, h * 0.074 * recipe.hand.size))
            } else if view.portrait {
                middle.y = h - 0.67 * u
                let head = try HumanBones(rig).head
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: result.clipID, frame: sample).pose
                if let rest = rig.restWorldMatrices()[head],
                   let moved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true).jointWorldMatrices[head] {
                    middle = (moved * rest.inverse).transformPoint(middle)
                }
                radius = SIMD3(0.68, 0.81, 0.4) * u
                if view.frameStrands, let style = recipe.strandHair {
                    // Frame the swept ends as well as the scalp when turned to profile.
                    let reach = style.lengthMeters
                    let side = abs(sin(Double(view.azimuth) * .pi / 180))
                    middle.z -= 0.45 * reach * side
                    middle.y -= 0.18 * reach * (1 - style.windResponse)
                    radius.x += 0.63 * reach * side
                    radius.y += (0.42 - 0.18 * style.windResponse) * reach
                    radius.z += 0.5 * reach * (1 - side)
                }
            }
            radius /= view.zoom
            let region = BoundingBox3d(min: middle - radius, max: middle + radius)
            let side = view.animated ? 656 : 1024
            if view.editFigure {
                let sampled = recipe.bodyMeasurements(in: scene, bodyID: result.bodyID)
                let front = try StudioSoftwarePreview.figure(result, measurements: sampled, region: region,
                                                              side: view.draftWidth ? 512 : side)
                image = front.image
                widths = front.widths
            } else if view.editFace {
                let candidates = model.contourVertices(profile: view.azimuth == -90)
                let source = view.portraitMaterials ? (portraitCopy ?? result) : result
                let result = try StudioSoftwarePreview.portrait(source, candidates: candidates, region: region,
                                                               side: side, azimuth: Double(view.azimuth),
                                                               hideHair: view.hidePortraitHair, clay: view.clayFace)
                image = result.image
                marks = result.marks
            } else if useSoftware {
                image = try StudioSoftwarePreview.draw(scene, frame: sample, azimuth: Double(view.azimuth),
                                                       region: region, width: side, height: side)
            } else if let rendered = try await artist.draw(.filling({ scene }, aspect: 1, frame: sample,
                                                                     azimuth: Double(view.azimuth), region: region), side: side) {
                image = rendered
            } else { throw PolyCoreError.invalidOperation("No image was returned by the preview renderer.") }
            try Task.checkCancellation()
            if !view.fitting, !view.editFace, !view.editFigure, lastView == view, previous == recipe {
                if images.count >= 25, let old = images.keys.first { images.removeValue(forKey: old) }
                images[sample] = image
            }
        }
        return Frame(image: image, wrist: wrist, fingerPins: pins, portraitMarks: marks, widths: widths, hem: hem, layers: result.fittedLayers, joints: rig.joints.count, vertices: scene.meshes.values.reduce(0) { $0 + $1.vertexCount },
                     keys: scene.objects[result.bodyID]?.kind.meshData?.shapeKeys.count ?? 0, last: end,
                     arm: measure?.arm ?? 0, leg: measure?.leg ?? 0, steps: result.steps, dimensions: dimensions)
    }
}

@MainActor @Observable final class CharacterStudioSession {
    let hasStarters = StudioStarter.featured.contains { $0.project != nil }
    var choosingPortrait = false
    private(set) var loadingPortrait: StudioStarter?
    var starterError = ""

    func newPortrait(_ starter: StudioStarter) async {
        guard loadingPortrait == nil, !busy, !reviewingFit, !editingKey,
              let controller = NSDocumentController.shared as? MacPolyDocumentController else { return }
        loadingPortrait = starter
        starterError = ""
        defer { loadingPortrait = nil }
        do {
            // Reading a fully groomed portrait is expensive. Never block the
            // current draft or replace it with the new portrait.
            let scene = try await Task.detached(priority: .userInitiated) {
                try PackageReader().newPortrait(starter)
            }.value
            guard !Task.isCancelled, owner?.characterStudio?.session === self else { return }
            let doc = MacPolyDocument(imported: scene)
            let portrait = try StudioScenePortrait(doc.editorState)
            controller.addDocument(doc)
            controller.presentDocument(doc, forceNewWindow: true)
            guard let owner = doc.windowControllers.first as? StudioWindowController else { return }
            let studio = CharacterStudioWindow(owner: owner, portrait: portrait)
            owner.characterStudio = studio
            studio.showWindow(nil)
        } catch { starterError = error.localizedDescription }
    }

    enum Section: String, CaseIterable, Identifiable {
        case body = "Body", hands = "Hands", face = "Face", expression = "Expression", surface = "Surface"
        case hair = "Hair", outfit = "Wardrobe", pose = "Motion"
        var id: Self { self }
        var icon: String {
            switch self {
            case .body: "figure.stand"
            case .hands: "hand.raised"
            case .face: "face.dashed"
            case .expression: "face.smiling"
            case .surface: "paintpalette"
            case .hair: "comb"
            case .outfit: "tshirt"
            case .pose: "figure.walk.motion"
            }
        }
        var closeUp: Bool { [.face, .expression, .hair, .surface, .hands].contains(self) }
    }

    weak var owner: StudioWindowController?
    var recipe = StudioCharacter() {
        didSet {
            if oldValue.portraitMaterials != recipe.portraitMaterials || !recipe.supportsPortraitMaterials {
                portraitOverride = nil
            }
        }
    }
    var section = Section.face
    var portrait = true
    // Temporary comparison never changes the saved draft.
    var portraitOverride: Bool?
    var portraitMaterials: Bool { portraitOverride ?? (recipe.portraitMaterials == true) }
    func savePortraitMaterials(_ enabled: Bool) {
        var copy = recipe
        copy.portraitMaterials = enabled
        portraitOverride = nil
        edit(copy)
    }
    var allowsPortraitMaterials: Bool {
        recipe.supportsPortraitMaterials && !cameraLocked && hemTrial == nil
    }
    var leftHand = true
    var playing = false
    var animated = false
    var angle = 12
    var step = 0 { didSet { exactBodyFrame = nil } }
    private var exactBodyFrame: Int?
    private var enterFromBody = false
    var bodySample: Int { exactBodyFrame ?? step * frameCount / 24 }
    var zoom = 1.0
    var busy = false
    var updating = false
    var error = ""
    var notice = ""
    var image: CGImage?
    var hairLayers = [HairLayer]()
    var contourSide = "Linked" {
        didSet { if contourSide != oldValue { activePin = nil } }
    }
    private(set) var sculpting = false
    private var contourNotice = ""

    private(set) var editingPortrait = false
    private(set) var portraitMarks = [StudioCharacter.FacePin: StudioSoftwarePreview.FaceMark]()
    private(set) var activePin: StudioCharacter.FacePin?
    private var priorPortrait: (angle: Int, zoom: Double, portrait: Bool)?

    private(set) var editingProfile = false
    private(set) var hidePortraitHair = false
    var clayFace = false
    var depthDrag = false
    var heldCheek: String = "Neither"

    func turnPortrait(_ degrees: Int) {
        guard editingPortrait, !editingProfile, [0, -35, 35].contains(degrees) else { return }
        finishContour(cancel: true)
        portraitMarks.removeAll()
        angle = degrees
        refresh()
    }

    func togglePortraitHair() {
        guard portraitLocked, !sculpting, recipe.wearsHair else { return }
        hidePortraitHair.toggle()
        refresh()
    }

    func editPortrait(_ enable: Bool, profile: Bool = false) {
        guard enable != editingPortrait, section == .face else { return }
        finishContour(cancel: true)
        editing(false)
        portraitMarks.removeAll()
        activePin = nil
        editingPortrait = enable
        editingProfile = enable && profile
        hidePortraitHair = false
        heldCheek = "Neither"
        depthDrag = false
        clayFace = false
        if enable {
            priorPortrait = (angle, zoom, portrait)
            playing = false
            animated = false
            portrait = true
            angle = profile ? -90 : 0
            zoom = 1.45
        } else if let previous = priorPortrait {
            priorPortrait = nil
            angle = previous.angle
            zoom = previous.zoom
            portrait = previous.portrait
        }
        refresh()
    }

    var portraitLocked: Bool {
        editingPortrait && section == .face && (editingProfile ? angle == -90 : [0, -35, 35].contains(angle)) && portrait && !animated
    }

    func startPin(_ pin: StudioCharacter.FacePin) -> Bool {
        guard portraitLocked, pin.profile == editingProfile, !updating, error.isEmpty,
              portraitMarks[pin] != nil, !busy else { return false }
        if recipe.portraitStudy == true && pin.cheek {
            guard heldCheek != (pin.left ? "Left" : "Right") else { return false }
        }
        beginContour(left: pin.left)
        activePin = pin
        return sculpting
    }

    func beginContour(left: Bool) {
        guard !busy, section == .face, contourSide != "Linked" || portraitLocked else { return }
        editing(false)
        if !editingProfile && contourSide != "Linked" { contourSide = left ? "Left" : "Right" }
        contourNotice = notice
        editing(true)
        sculpting = true
    }

    func changeContour(cheek: Bool, by delta: Double) {
        guard sculpting, var copy = dragOrigin else { return }
        if editingPortrait && !portraitLocked { finishContour(cancel: true); return }
        if editingProfile {
            guard let pin = activePin, pin.profile else { return }
            if pin == .nose { copy.faceDepth.nose = max(-1, min(1, copy.faceDepth.nose + delta)) }
            else { copy.faceDepth.chin = max(-1, min(1, copy.faceDepth.chin + delta)) }
            edit(copy)
            return
        }
        if cheek, editingPortrait, copy.portraitStudy == true, let activePin {
            // Each side starts from the gesture origin. A pinned cheek neither
            // receives the mirrored offset nor initiates a drag.
            for left in [true, false] where contourSide == "Linked" || left == activePin.left {
                guard heldCheek != (left ? "Left" : "Right") else { continue }
                var side = copy[contour: left]
                if depthDrag { side.cheekDepth = max(-1, min(1, side.cheekDepth + delta)) }
                else { side.cheek = max(-1, min(1, side.cheek + delta)) }
                copy[contour: left] = side
            }
            edit(copy)
            return
        }
        if contourSide == "Linked" {
            let setting: FaceShape.Setting = cheek ? .cheeks : .jaw
            copy.face[setting] = max(-1, min(1, copy.face[setting] + delta))
            edit(copy)
            return
        }
        let left = contourSide == "Left"
        var side = copy[contour: left]
        if cheek { side.cheek = max(-1, min(1, side.cheek + delta)) }
        else { side.jaw = max(-1, min(1, side.jaw + delta)) }
        copy[contour: left] = side
        edit(copy)
    }

    func finishContour(cancel: Bool) {
        guard sculpting else { return }
        if cancel, let start = dragOrigin {
            dragOrigin = nil
            if recipe != start { restore(start) }
            notice = contourNotice
        }
        editing(false)
    }

    func resetContour() {
        var copy = recipe
        if contourSide != "Right" { copy[contour: true] = .init() }
        if contourSide != "Left" { copy[contour: false] = .init() }
        edit(copy)
    }

    var combLayer = "Side Locks"
    var combSelection: Set<Int> = [0]
    var combRight = false
    var combMirror = false
    var combTool = "Sweep"
    var combView = "Front"
    private(set) var combing = false
    private var combNotice = ""

    var combLayers: [HairLayer] { hairLayers.filter { $0.kind == .locks } }
    var combTarget: HairLayer? { combLayers.first { $0.name == combLayer } ?? combLayers.first }
    func combSide(_ layer: HairLayer) -> StudioCharacter.Groom.Side {
        layer.isMirrored ? (combRight ? .right : .left) : .linked
    }

    func chooseCombLayer(_ name: String = "Side Locks") {
        combLayer = name
        combSelection = [0]
        combRight = false
        combMirror = false
    }

    func toggleGuide(_ index: Int) {
        if !combSelection.insert(index).inserted { combSelection.remove(index) }
    }

    func setGuideLock(_ locked: Bool, layer: HairLayer, indices: Set<Int>) {
        guard !busy, !combing, section == .hair, !indices.isEmpty, indices.allSatisfy(layer.guides.indices.contains) else { return }
        editing(false)
        var copy = recipe
        copy[groom: layer.name].setLocked(locked, guides: indices)
        edit(copy)
    }

    private func canComb(_ layer: HairLayer) -> Bool {
        guard !combSelection.contains(where: recipe[groom: layer.name].isLocked) else {
            notice = "Unlock or deselect protected guides before combing."
            return false
        }
        return true
    }

    func beginComb() {
        guard !busy, section == .hair, !combSelection.isEmpty, let layer = combTarget, canComb(layer) else { return }
        editing(false)
        combNotice = notice
        editing(true)
        combing = true
    }

    func changeComb(sweep: SIMD3<Double> = .zero, length: Double = 0, reset: Bool = false) {
        guard section == .hair, let layer = combTarget, !combSelection.isEmpty, canComb(layer) else { return }
        var copy = (combing ? dragOrigin : nil) ?? recipe
        copy[groom: layer.name].comb(combSelection.intersection(layer.guides.indices), side: combSide(layer),
                                     mirror: layer.isMirrored && combMirror, sweep: sweep, length: length, reset: reset)
        edit(copy)
    }

    func finishComb(cancel: Bool = false) {
        guard combing else { return }
        if cancel, let start = dragOrigin {
            dragOrigin = nil
            if recipe != start { restore(start) }
            notice = combNotice
        }
        editing(false)
    }


    var joints = 0
    var vertices = 0
    var keys = 0
    var frameCount = 0
    // A performance uses a real clip frame. The 24-stop body preview and
    // the separate garment comparison keep their own cursors.
    private(set) var timelineFrame = 0
    private(set) var timelineReady = false
    private(set) var copiedFace: (motion: HumanMove, frame: Int, pose: StudioCharacter.FacePose)?
    var performing: Bool { section == .expression && animated }
    /// Key trials are separate from both the saved recipe and its undo stack.
    /// Only the preview sees the trial until the user commits it.
    struct KeyTrial<Cue> {
        let start: Int
        let replacing: Bool
        var cue: Cue
    }
    var digit = HandModel.Finger.index
    var segment = 1
    private(set) var editingFingers = false
    private(set) var fingerPins = [[SIMD2<Double>]]()
    var fingerView = "Oblique" { didSet { if editingFingers { refresh() } } }
    private var fingerAngle: Double { fingerView == "Back" ? 0 : (fingerView == "Side" ? 90 : 48) * .pi / 180 }
    private struct Bend {
        var recipe: StudioCharacter
        var cue: StudioCharacter.HandCue?
        var digit: HandModel.Finger
        var axis: Int
        var base: Double
        var start: Double
        var oldNotice: String
    }
    private var bending: Bend?
    var fingerPose: HandPose.Ready? {
        if let trial = handTrial { return trial.cue.gesture }
        return leftHand ? recipe.fittings.leftHand : recipe.fittings.rightHand
    }
    var fingerSettings: Binding<StudioCharacter.Fingers> {
        if handTrial != nil { return trialField(\.fingers, fallback: .init()) }
        return field(leftHand ? \.controls.left : \.controls.right)
    }
    var bendAxis: Int { digit == .thumb && segment > 0 ? segment + 1 : segment }

    func editFingers(_ active: Bool) {
        guard active != editingFingers else { return }
        if active {
            guard section == .hands, fingerPose != nil, !destinationTaken,
                  (!animated && handPage == "Fingers") || handTrial != nil else { return }
            playing = false
            digit = handTrial?.cue.only ?? digit
        } else { endBend(cancel: true) }
        editing(false)
        editingFingers = active
        fingerPins = []
        refresh()
    }

    func beginBend(_ finger: HandModel.Finger, segment index: Int) -> Bool {
        guard editingFingers, !busy, !updating, error.isEmpty, bending == nil,
              fingerPins.indices.contains(finger.rawValue), fingerPins[finger.rawValue].indices.contains(index),
              handTrial?.cue.only == nil || handTrial?.cue.only == finger, let pose = fingerPose else { return false }
        digit = finger
        segment = index
        let value = fingerSettings.wrappedValue
        let base = value.defaults(finger, pose: pose)[bendAxis]
        bending = Bend(recipe: recipe, cue: handTrial?.cue, digit: finger, axis: bendAxis,
                       base: base, start: value[finger, axis: bendAxis] ?? base, oldNotice: notice)
        if handTrial == nil { editing(true) }
        return true
    }

    func bend(by delta: Double) {
        guard let b = bending, delta.isFinite else { return }
        let range = StudioCharacter.Fingers.limits(b.digit, axis: b.axis)
        let angle = min(range.upperBound, max(range.lowerBound, b.start + delta))
        var value = b.cue?.fingers ?? (leftHand ? b.recipe.controls.left : b.recipe.controls.right)
        if abs(angle - b.start) > 0.00001 {
            value[b.digit, axis: b.axis] = abs(angle - b.base) < 0.00001 ? nil : angle
        }
        if var trial = handTrial {
            guard trial.cue.fingers != value else { return }
            trial.cue.fingers = value
            handTrial = trial
            refresh(debounce: true)
        } else {
            var copy = b.recipe
            if leftHand { copy.controls.left = value } else { copy.controls.right = value }
            edit(copy)
        }
    }

    func endBend(cancel: Bool) {
        guard let b = bending else { return }
        bending = nil
        if let cue = b.cue {
            if cancel { handTrial?.cue = cue }
            refresh()
        } else {
            if cancel { recipe = b.recipe; refresh() }
            if recipe == b.recipe { notice = b.oldNotice }
            editing(false)
        }
    }

    private(set) var handPage = "Gesture"
    private(set) var handTrial: KeyTrial<StudioCharacter.HandCue>?
    private(set) var showingHandSource = false
    var handTimeline: Bool { section == .hands && handPage == "Keys" }
    var usingTimeline: Bool { performing || handTimeline || poseTimeline }
    var editingKey: Bool { handTrial != nil || poseTrial != nil }
    var previewingKey: Bool { hemTrial != nil || editingKey || showingHandSource || showingPoseSource || checkingPoseClothing }
    var handKeys: [StudioCharacter.HandKey] { timelineReady ? recipe.handKeys(left: leftHand, last: frameCount) : [] }
    var handKey: StudioCharacter.HandKey? { handKeys.first { $0.frame == timelineFrame } }
    var destinationTaken: Bool {
        guard let trial = handTrial else { return false }
        return handKey != nil && (!trial.replacing || trial.start != timelineFrame)
    }

    private var footFrames: [Bool: [StudioCharacter.FootFrame]] = [:]
    var footTrack: [StudioCharacter.FootFrame] {
        guard poseTimeline, poseRegion.lowerBody else { return [] }
        return footFrames[poseRegion.leftLegSide] ?? []
    }
    var footFrame: StudioCharacter.FootFrame? {
        let track = footTrack
        return track.indices.contains(timelineFrame) ? track[timelineFrame] : nil
    }
    private(set) var poseKeysOpen = false
    private(set) var poseRegion = StudioCharacter.PoseRegion.rightWrist
    private(set) var poseTrial: KeyTrial<StudioCharacter.PoseCue>?
    private(set) var showingPoseSource = false
    var poseTimeline: Bool { section == .pose && poseKeysOpen }
    var poseKeys: [StudioCharacter.PoseKey] { timelineReady ? recipe.poseKeys(poseRegion, last: frameCount) : [] }
    var poseKey: StudioCharacter.PoseKey? { poseKeys.first { $0.frame == timelineFrame } }
    var poseSample: StudioCharacter.PoseCue {
        if showingPoseSource { return .init() }
        if let trial = poseTrial, !poseDestinationTaken { return trial.cue }
        return recipe.poseOffset(poseRegion, frame: timelineFrame, last: frameCount)
    }
    var poseDestinationTaken: Bool {
        guard let trial = poseTrial else { return false }
        return poseKey != nil && (!trial.replacing || trial.start != timelineFrame)
    }

    func openPoseKeys() {
        guard section == .pose, !poseTimeline else { return }
        editing(false)
        playing = false
        enterFromBody = animated && exactBodyFrame == nil
        timelineFrame = animated ? (exactBodyFrame ?? 0) : 0
        animated = true
        portrait = true
        zoom = 1
        poseKeysOpen = true
        timelineReady = false
        refresh()
    }

    func chooseRegion(_ region: StudioCharacter.PoseRegion) {
        guard poseTrial == nil else { return }
        playing = false
        showingPoseSource = false
        poseRegion = region
        refresh()
    }

    func comparePoseSource() {
        guard poseTimeline, poseTrial == nil, timelineReady else { return }
        playing = false
        showingPoseSource.toggle()
        refresh()
    }

    func beginPoseKey() {
        guard poseTimeline, timelineReady, !playing, !previewingKey,
              poseKey != nil || poseKeys.count < StudioCharacter.maxPoseKeys else { return }
        poseTrial = .init(start: timelineFrame, replacing: poseKey != nil, cue: poseSample)
        refresh()
    }

    func poseField(_ axis: StudioCharacter.PoseAxis) -> Binding<Double> {
        Binding(get: { self.poseTrial?.cue[axis] ?? 0 }, set: { value in
            guard var trial = self.poseTrial, self.poseRegion.axes.contains(axis) else { return }
            trial.cue[axis] = value
            self.poseTrial = trial
            self.refresh(debounce: self.dragOrigin != nil)
        })
    }

    func zeroPoseKey() {
        guard poseTrial != nil else { return }
        poseTrial?.cue = .init()
        refresh()
    }

    func cancelPoseKey() {
        guard let trial = poseTrial else { return }
        editing(false)
        poseTrial = nil
        timelineFrame = trial.start
        refresh()
    }

    func applyPoseKey() {
        guard poseTrial != nil, !poseDestinationTaken, timelineReady else { return }
        editing(false)
        do {
            let updated = try previewRecipe()
            _ = try updated.encoded()
            poseTrial = nil
            if updated == recipe { refresh() } else { edit(updated) }
        } catch { self.error = error.localizedDescription }
    }

    func removePoseKeys(all: Bool) {
        guard poseTimeline, timelineReady, !playing, poseTrial == nil else { return }
        do {
            var copy = recipe
            try copy.editPose(all ? .clear : .delete, region: poseRegion, frame: timelineFrame, last: frameCount)
            showingPoseSource = false
            edit(copy)
        } catch { self.error = error.localizedDescription }
    }

    func switchHandPage(_ page: String) {
        guard handTrial == nil, handPage != page else { return }
        editing(false)
        playing = false
        showingHandSource = false
        if handTimeline { returnToSamples() }
        if page == "Keys" {
            enterFromBody = animated && exactBodyFrame == nil
            timelineFrame = animated ? (exactBodyFrame ?? 0) : 0
            animated = true
            portrait = true
            zoom = 1
        }
        handPage = page
        timelineReady = false
        refresh()
    }

    func chooseHand(left: Bool) {
        guard handTrial == nil else { return }
        showingHandSource = false
        leftHand = left
        refresh()
    }

    func compareHandSource() {
        guard handTimeline, handTrial == nil, timelineReady else { return }
        playing = false
        showingHandSource.toggle()
        refresh()
    }

    /// Source comparison is temporary. Committing it replaces only this
    /// track, leaving the static pose available on the other motions.
    func useHandSource() {
        guard showingHandSource, handTimeline, timelineReady else { return }
        do {
            var copy = recipe
            try copy.editHand(.clear, left: leftHand, frame: 0, last: frameCount)
            for time in [0, frameCount] {
                try copy.editHand(.add(.init(nil)), left: leftHand, frame: time, last: frameCount)
            }
            _ = try copy.encoded()
            showingHandSource = false
            playing = false
            if copy == recipe { refresh() } else { edit(copy) }
        } catch { self.error = error.localizedDescription }
    }

    func beginHandKey() {
        guard handTimeline, timelineReady, !playing, !previewingKey,
              handKey != nil || handKeys.count < StudioCharacter.maxHandKeys else { return }
        let pose = leftHand ? recipe.fittings.leftHand : recipe.fittings.rightHand
        let tune = leftHand ? recipe.controls.left : recipe.controls.right
        let cue = handKey?.cue ?? StudioCharacter.HandCue(pose ?? .relaxed, fingers: pose == nil ? .init() : tune)
        handTrial = .init(start: timelineFrame, replacing: handKey != nil, cue: cue)
        refresh()
    }

    func trialField<T>(_ path: WritableKeyPath<StudioCharacter.HandCue, T>, fallback: T) -> Binding<T> {
        Binding(get: { self.handTrial?.cue[keyPath: path] ?? fallback }, set: { value in
            guard var trial = self.handTrial else { return }
            trial.cue[keyPath: path] = value
            self.handTrial = trial
            self.refresh(debounce: self.dragOrigin != nil)
        })
    }

    func chooseKeyGesture(_ gesture: HandPose.Ready?) {
        guard var trial = handTrial else { return }
        // Selecting a preset starts from its actual angles. Custom controls
        // then override just the edited axes, like the static hand controls.
        trial.cue = .init(gesture, only: trial.cue.only)
        handTrial = trial
        refresh()
    }

    func cancelHandKey() {
        guard let trial = handTrial else { return }
        editing(false)
        handTrial = nil
        timelineFrame = trial.start
        refresh()
    }

    private func previewRecipe() throws -> StudioCharacter {
        var copy = recipe
        if (showingDepth || editingPortrait || editingFigure) && !animated { copy.posture = nil }
        if let trial = hemTrial, trial.after { copy.hemRoomMM = trial.amount }
        if checkingPoseClothing, showingFit, attemptedFit, let selectedPiece, let fit = clothing?.replacement {
            copy[fit: selectedPiece] = fit
        } else if showingPoseSource {
            try copy.editPose(.clear, region: poseRegion, frame: timelineFrame, last: frameCount)
        } else if let trial = poseTrial, !poseDestinationTaken {
            try copy.editPose(trial.replacing ? .replace(frame: trial.start, with: trial.cue) : .add(trial.cue),
                              region: poseRegion, frame: timelineFrame, last: frameCount)
        } else if showingHandSource {
            try copy.editHand(.clear, left: leftHand, frame: timelineFrame, last: frameCount)
            if leftHand { copy.fittings.leftHand = nil } else { copy.fittings.rightHand = nil }
        } else if let trial = handTrial, !destinationTaken {
            try copy.editHand(trial.replacing ? .replace(frame: trial.start, with: trial.cue) : .add(trial.cue),
                              left: leftHand, frame: timelineFrame, last: frameCount)
        }
        if recipe.motionFit?.clip != nil && !copy.sameFitMotion(as: recipe) { copy.motionFit = nil }
        return copy
    }

    func applyHandKey() {
        guard handTrial != nil, !destinationTaken, timelineReady else { return }
        editing(false)
        do {
            let next = try previewRecipe()
            _ = try next.encoded()
            handTrial = nil
            if next == recipe { refresh() } else { edit(next) }
        } catch { self.error = error.localizedDescription }
    }

    func removeHandKeys(all: Bool) {
        guard handTimeline, timelineReady, !playing, !previewingKey else { return }
        do {
            var copy = recipe
            try copy.editHand(all ? .clear : .delete, left: leftHand, frame: timelineFrame, last: frameCount)
            edit(copy)
        } catch { self.error = error.localizedDescription }
    }

    private func returnToSamples() {
        if !enterFromBody {
            if timelineReady, frameCount > 0 {
                step = min(24, max(0, Int((Double(timelineFrame * 24) / Double(frameCount)).rounded())))
            }
            exactBodyFrame = timelineFrame
        }
        enterFromBody = false
    }

    var omittedPerformances: String? {
        let performance = recipe.keyedMotions + recipe.keyedEyes + recipe.keyedPoses
        let animatedClips = Set(performance + recipe.keyedHands(left: true) + recipe.keyedHands(left: false))
        let names = StudioCharacter.motions.filter { animatedClips.contains($0) && $0 != recipe.motion && $0 != .idle }.map(\.title)
        return names.isEmpty ? nil : "Recipe only · " + names.joined(separator: ", ")
    }
    var faceKeys: [StudioCharacter.FaceKey] { timelineReady ? recipe.faceKeys(last: frameCount) : [] }
    var faceKey: StudioCharacter.FaceKey? { faceKeys.first { $0.frame == timelineFrame } }
    var faceSample: StudioCharacter.FacePose { recipe.facePose(frame: timelineFrame, last: frameCount) }

    func faceMode(_ active: Bool) {
        editing(false)
        playing = false
        guard performing != active else { refresh(); return }
        animated = active
        enterFromBody = false
        timelineReady = false
        refresh()
    }

    func seekTimeline(_ frame: Int) {
        guard usingTimeline, timelineReady, !checkingPoseClothing else { return }
        editing(false)
        playing = false
        timelineFrame = min(frameCount, max(0, frame))
        refresh()
    }

    var eyeLeft = true
    private(set) var copiedEye: (motion: HumanMove, frame: Int, left: Bool, cue: StudioCharacter.EyeCue)?
    var eyeKeys: [StudioCharacter.EyeKey] { timelineReady ? recipe.eyeKeys(left: eyeLeft, last: frameCount) : [] }
    var eyeSelected: Bool { eyeKeys.contains { $0.frame == timelineFrame } }

    func eyeSample(left: Bool) -> StudioCharacter.EyeCue {
        recipe.eyeSample(left: left, frame: timelineFrame, last: frameCount)
    }

    func copyEye() {
        guard performing, timelineReady, !playing else { return }
        copiedEye = (recipe.motion, timelineFrame, eyeLeft, eyeSample(left: eyeLeft))
    }

    func changeEye(_ change: StudioCharacter.EyeEdit, left: Bool) {
        guard performing, timelineReady, !playing else { return }
        do {
            var copy = recipe
            try copy.editEye(change, left: left, frame: timelineFrame, last: frameCount)
            edit(copy)
        } catch { self.error = error.localizedDescription }
    }

    func setEye(_ cue: StudioCharacter.EyeCue, left: Bool) {
        let existing = recipe.eyeKeys(left: left, last: frameCount).contains { $0.frame == timelineFrame }
        changeEye(existing ? .replace(frame: timelineFrame, with: cue) : .add(cue), left: left)
    }

    func aimEye(_ point: SIMD2<Double>, left: Bool?) {
        if performing {
            guard eyeSelected, let left, left == eyeLeft else { return }
            var cue = eyeSample(left: left)
            cue.gaze = point
            setEye(cue, left: left)
        } else {
            var copy = recipe
            copy.look(point, left: left)
            edit(copy)
        }
    }

    // The canvas and the drag handler share the same inset and Y convention.
    // A positive X looks toward the figure's own left in front view.
    struct GazePad {
        let mid: CGPoint
        let rx, ry: Double
        init(_ size: CGSize) {
            mid = .init(x: size.width / 2, y: size.height / 2)
            rx = max(1, mid.x - 14)
            ry = max(1, mid.y - 14)
        }
        func point(_ gaze: SIMD2<Double>) -> CGPoint {
            CGPoint(x: mid.x + rx * gaze.x, y: mid.y - ry * gaze.y)
        }
        func gaze(_ point: CGPoint) -> SIMD2<Double> {
            [min(1, max(-1, (point.x - mid.x) / rx)), min(1, max(-1, (mid.y - point.y) / ry))]
        }
    }

    func dragEye(_ location: CGPoint, in size: CGSize, left: Bool?) {
        editing(true)
        aimEye(GazePad(size).gaze(location), left: left)
    }

    func copyFace() {
        guard performing, timelineReady, !playing else { return }
        copiedFace = (recipe.motion, timelineFrame, faceSample)
    }

    func changeFace(_ change: StudioCharacter.FaceEdit) {
        guard performing, timelineReady, !playing else { return }
        do {
            var copy = recipe
            try copy.editFace(change, frame: timelineFrame, last: frameCount)
            edit(copy)
        } catch { self.error = error.localizedDescription }
    }

    func faceField(_ path: WritableKeyPath<StudioCharacter.FacePose, Double>) -> Binding<Double> {
        Binding(get: { self.faceSample[keyPath: path] }, set: { amount in
            guard var pose = self.faceKey?.pose else { return }
            pose[keyPath: path] = amount
            self.changeFace(.replace(pose))
        })
    }

    private func checkTiming(_ next: StudioCharacter) {
        if next.motion != recipe.motion || next.speed != recipe.speed || next.controls.style != recipe.controls.style {
            showingHandSource = false
            showingPoseSource = false
            timelineReady = false
            exactBodyFrame = nil
            enterFromBody = false
            timelineFrame = 0
        }
    }

    typealias BodyFeature = StudioCharacter.BodyFeature
    var bodyPage = "Shape"
    var bodyPart = BodyFeature.waist
    var showingDepth: Bool { section == .body && bodyPage == "Shape" && bodyPart.isDepth }
    private(set) var editingFigure = false
    private(set) var widthMarkers = [BodyFeature: StudioSoftwarePreview.WidthMarkers]()
    var hideWidthMarkers = false
    private var priorFigure: (angle: Int, zoom: Double, portrait: Bool)?
    var cameraLocked: Bool { editingPortrait || editingFigure || editingFingers }
    var draggingMarker: Bool { bending != nil || sculpting || draggingBody != nil && editingFigure }

    private(set) var hemTrial: StudioHemTrial?
    private(set) var hemSample: StudioCharacter.WearReview.Frame?

    func reviewHem() {
        guard editingFigure, !busy, draggingBody == nil, hemTrial == nil, recipe.motionFit == nil,
              recipe.fittings.outerwear != .none else { return }
        editing(false)
        playing = false
        let current = recipe.hemRoomMM
        hemTrial = StudioHemTrial(original: current, amount: current == 0 ? 6 : current)
        animated = true
        step = 12
        refresh()
    }

    func updateHem(amount: Int? = nil, frame: Int? = nil, after: Bool? = nil, angle: Int? = nil) {
        guard var trial = hemTrial else { return }
        if let amount, StudioCharacter.hemRange.contains(amount) {
            trial.amount = amount
            trial.after = true
        }
        if let frame { exactBodyFrame = min(frameCount, max(0, frame)) }
        if let after { trial.after = after }
        if let angle { trial.angle = angle }
        hemTrial = trial
        refresh(debounce: frame != nil)
    }

    func finishHem(apply: Bool) {
        guard let trial = hemTrial else { return }
        if apply {
            guard trial.after, trial.amount != trial.original, !updating, error.isEmpty,
                  hemSample?.number == bodySample else { return }
        }
        hemTrial = nil
        hemSample = nil
        animated = false
        step = 0
        if apply {
            var value = recipe
            value.hemRoomMM = trial.amount
            edit(value)
            notice = "Inner hem changed. Check other frames in Wardrobe."
        } else { refresh() }
    }

    func editFigure(_ enable: Bool) {
        guard enable != editingFigure, section == .body else { return }
        if hemTrial != nil { finishHem(apply: false) }
        finishBody(cancel: true)
        editing(false)
        editingFigure = enable
        hideWidthMarkers = false
        widthMarkers.removeAll()
        if enable {
            priorFigure = (angle, zoom, portrait)
            if !BodyFeature.figure.contains(bodyPart) { bodyPart = .waist }
            playing = false
            animated = false
            portrait = true
            angle = 0
            zoom = 1
        } else if let previous = priorFigure {
            priorFigure = nil
            angle = previous.angle
            zoom = previous.zoom
            portrait = previous.portrait
        }
        refresh()
    }

    func showBodyMap(profile: Bool) {
        if editingFigure { editFigure(false) }
        finishBody(cancel: true)
        playing = false
        animated = false
        step = 0
        if profile != bodyPart.isDepth {
            switch bodyPart {
            case .chest: bodyPart = .chestDepth
            case .hips: bodyPart = .hipDepth
            case .chestDepth: bodyPart = .chest
            case .hipDepth: bodyPart = .hips
            default: bodyPart = profile ? .waistDepth : .waist
            }
        }
        angle = profile ? -90 : 0
        portrait = profile
        zoom = 1
        refresh()
    }

    func showProfileMotion(_ enabled: Bool) {
        guard showingDepth else { return }
        step = enabled ? 12 : 0
        showClip(enabled)
    }

    func scrubProfile(_ frame: Int) {
        guard showingDepth, animated, frameCount > 0 else { return }
        playing = false
        exactBodyFrame = max(0, min(frameCount, frame))
        refresh()
    }

    private(set) var bodyLocks = Set<BodyFeature>()
    private(set) var bodyDimensions = [BodyFeature: Double]()
    private(set) var draggingBody: BodyFeature?
    private(set) var startAmount: Double?
    @ObservationIgnored private var bodyNotice = ""

    func toggleBodyLock() {
        guard draggingBody == nil, !busy else { return }
        if !bodyLocks.insert(bodyPart).inserted { bodyLocks.remove(bodyPart) }
    }

    func setBody(_ part: BodyFeature, _ value: Double) {
        guard !busy, !bodyLocks.contains(part) else { return }
        var copy = recipe
        copy[shape: part] = value
        edit(copy)
    }

    func bodyField(_ part: BodyFeature) -> Binding<Double> {
        Binding(get: { self.recipe[shape: part] }, set: { self.setBody(part, $0) })
    }

    func beginBody(_ part: BodyFeature) {
        guard section == .body, !busy else { return }
        if editingFigure && (updating || !error.isEmpty || hideWidthMarkers || widthMarkers[part] == nil) { return }
        editing(false)
        bodyPart = part
        guard !bodyLocks.contains(part) else { return }
        bodyNotice = notice
        editing(true)
        startAmount = recipe[shape: part]
        draggingBody = part
    }

    /// Displacement is relative to mouse-down, not to the moving marker.
    func dragBody(by points: Double) {
        guard let part = draggingBody, let start = dragOrigin, points.isFinite else { return }
        var copy = start
        let travel = part.horizontal ? 48.0 : 58.0
        copy[shape: part] = start[shape: part] + points / travel * (part.range.upperBound - part.neutral)
        edit(copy)
        if copy == start { notice = bodyNotice }
    }

    func finishBody(cancel: Bool = false) {
        guard draggingBody != nil else { return }
        if cancel, let start = dragOrigin {
            dragOrigin = nil
            if recipe != start { restore(start) }
            else if editingFigure { refresh() }
            notice = bodyNotice
        }
        editing(false)
    }

    var arm = 0.0
    var leg = 0.0
    private(set) var fitReview: StudioCharacter.FitReview?
    private(set) var wearReview: StudioCharacter.WearReview?
    private(set) var wearProgress: (done: Int, total: Int)?
    private var wearTicket = 0
    private(set) var armTrial: StudioCharacter.ArmAdjustment?

    func startArmReview() {
        guard !busy, !checkingFit, section == .outfit, recipe.fittings.outerwear != .none else { return }
        editing(false)
        clearFit()
        armTrial = .init()
        playing = false
        animated = true
        angle = 0
        portrait = false
        zoom = 1
        step = 12
        frameCount = 0
        notice = ""
        refresh()
    }

    func adjustArm(_ value: StudioCharacter.ArmAdjustment) {
        guard let previous = armTrial, value != previous, !checkingFit else { return }
        if previous.left != value.left { focusPoint = nil }
        armTrial = value
        showingFit = !value.unchanged
        wearReview = nil
        refresh(debounce: true)
    }

    func seekArm(_ number: Int) {
        guard armTrial != nil, !checkingFit, (0...frameCount).contains(number) else { return }
        if let row = wearReview?.rows.first(where: { $0.number == number }) {
            inspectWear(row)
        } else {
            inspectionFrame = number
            focusPoint = nil
            refresh(debounce: true)
        }
    }

    var armStops: [Int] {
        guard inspectionFrame != nil else { return [] }
        var keys = StudioClothingRange.Coverage.keys.frames(in: recipe, anchor: 0, last: frameCount)
        for left in [true, false] {
            keys += recipe.handKeys(left: left, last: frameCount).map(\.frame)
        }
        return Set(keys + [frameCount]).filter { $0 >= 0 && $0 <= frameCount }.sorted()
    }

    func applyArm() {
        guard !busy, !checkingFit, !updating, error.isEmpty, showingFit, let trial = armTrial,
              !trial.unchanged, let review = wearReview, review.last == frameCount,
              review.rows.count == frameCount + 1,
              let checked = try? recipe.adjustingArm(trial, last: frameCount) else { return }
        // Only this transaction can retain a clip fit over a pose edit.
        // Both sides of the complete review included its exact offsets.
        let frame = inspectionFrame
        editing(false)
        remember(recipe)
        exactBodyFrame = frame
        portrait = false
        zoom = 1
        restore(checked)
        notice = "Applied " + (trial.left ? "left" : "right") + " arm keys to " + recipe.motion.title + ". Undo restores the prior pose."
    }

    var reviewingFit: Bool { motionReview != nil || wearReview != nil || wearProgress != nil || armTrial != nil }
    var wearFrame: StudioCharacter.WearReview.Frame? {
        wearReview?.rows.first { $0.number == inspectionFrame }
    }

    func reviewWear(allFrames: Bool) {
        guard !busy, !checkingFit, section == .outfit, armTrial != nil || recipe.motionFit == nil else { return }
        let adjustment = armTrial, lastFrame = frameCount
        if let adjustment {
            guard !adjustment.unchanged, !updating, error.isEmpty, lastFrame > 0 else { return }
            wearTicket += 1
        } else {
            editing(false)
            clearFit()
        }
        let value = recipe, limit = maxShift, ticket = wearTicket
        playing = false
        checkingFit = true
        wearProgress = (0, 0)
        error = ""
        notice = "Checking " + value.motion.title + " against dressed skin…"
        let report: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.wearTicket == ticket, let last = self.wearProgress, done >= last.done else { return }
                self.wearProgress = (done, total)
            }
        }
        fitting = Task { [weak self, preview] in
            let model = await preview.clothingModel()
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .utility) {
                if let adjustment {
                    return try value.reviewArm(model: model, adjustment: adjustment, last: lastFrame, progress: report)
                }
                return try value.reviewWear(model: model, limitMM: limit, allFrames: allFrames, progress: report)
            }
            do {
                let review = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, let self, wearTicket == ticket, recipe == value else { return }
                checkingFit = false
                wearProgress = nil
                notice = ""
                wearReview = review
                if adjustment != nil, let row = wearFrame {
                    inspectWear(row)
                } else {
                    inspectWear(review.exposedPeak.before.exposed > 0 ? review.exposedPeak : review.peak)
                }
            } catch {
                guard !Task.isCancelled, let self, wearTicket == ticket else { return }
                cancelFit()
                self.error = error.localizedDescription
            }
        }
    }

    func inspectWear(_ frame: StudioCharacter.WearReview.Frame) {
        guard wearReview != nil else { return }
        inspectionFrame = frame.number
        animated = true
        playing = false
        zoom = 1
        portrait = false
        if armTrial != nil, let a = frame.before.focus, let b = frame.after.focus {
            focusPoint = (a + b) / 2
            zoom = min(1, recipe.height * 0.106 / (recipe.height * 0.085 + simd_distance(a, b) / 2))
            refresh()
            return
        }
        let sample = frame.before.focus == nil ? frame.after : frame.before
        focusPoint = sample.focus
        angle = sample.angle
        refresh()
    }

    func compareWear(_ after: Bool) {
        guard armTrial != nil || wearReview != nil else { return }
        showingFit = after && (wearReview?.fit != nil || armTrial?.unchanged == false)
        refresh()
    }

    func applyWear() {
        guard !updating, error.isEmpty, let review = wearReview, let fit = review.fit, showingFit,
              recipe.motionFit == nil, fit.clip == recipe.motion else { return }
        var copy = recipe
        copy.motionFit = fit
        edit(copy)
        notice = "Applied to " + copy.motion.title + " only. Undo restores the original cut."
    }

    private(set) var motionReview: StudioCharacter.MotionReview?
    private(set) var showingFit = false
    private(set) var inspectionFrame: Int?
    private(set) var fitRegion: StudioCharacter.Clearance.Region?
    private(set) var focusPoint: SIMD3<Double>?
    var maxShift = 14.0
    private(set) var checkingFit = false
    private var saved = StudioCharacter()
    private var recipeURL: URL?
    #if DEBUG
    var testURL: URL?
    #endif
    var isEdited: Bool { recipe != saved }
    private var previous = [StudioCharacter]()
    private var next = [StudioCharacter]()
    private var lastChange = Date.distantPast
    @ObservationIgnored private var continuousField: AnyKeyPath?
    @ObservationIgnored private var dragOrigin: StudioCharacter?
    private let preview = CharacterStudioPreview()
    @ObservationIgnored private var drawing: Task<Void, Never>?
    @ObservationIgnored private var delivery: Task<Void, Never>?
    @ObservationIgnored private var fitting: Task<Void, Never>?
    var canUndo: Bool { armTrial == nil && !previewingKey && !previous.isEmpty }
    var canRedo: Bool { armTrial == nil && !previewingKey && !next.isEmpty }

    func choosePreset(_ preset: StudioCharacter.Preset) {
        if editingFingers { editFingers(false) }
        if editingFigure { editFigure(false) }
        if editingPortrait { editPortrait(false) }
        editing(false)
        bodyLocks.removeAll()
        edit(StudioCharacter(preset))
    }

    func select(_ target: Section) {
        guard !editingKey, !checkingPoseClothing else { return }
        if editingPortrait && section != target { editPortrait(false) }
        if editingFingers && section != target { editFingers(false) }
        if editingFigure && section != target { editFigure(false) }
        editing(false)
        if section == target && (usingTimeline || reviewingFit || cameraLocked) { return }
        if showingDepth && target != .body { angle = 0 }
        if section == .outfit && target != .outfit { clearFit() }
        showingHandSource = false
        showingPoseSource = false
        let fromTimeline = usingTimeline
        let intoHands = target == .hands && handPage == "Keys"
        let intoFace = target == .expression && animated && (section == .pose || section == .hands)
        let intoPose = target == .pose && poseKeysOpen
        let intoTimeline = intoHands || intoFace || intoPose
        let leaveTimeline = fromTimeline && !intoTimeline && (target == .pose || target == .hands)
        if leaveTimeline { returnToSamples() }
        if intoTimeline && !fromTimeline {
            enterFromBody = animated && exactBodyFrame == nil && (section == .pose || section == .hands)
            timelineFrame = animated ? (exactBodyFrame ?? 0) : 0
        }
        if !intoTimeline { enterFromBody = false }
        timelineReady = false
        let keepSample = intoTimeline || leaveTimeline || (target == .hands && section == .pose)
            || (target == .pose && section == .hands && animated)
        section = target
        portrait = target.closeUp || intoPose || showingDepth
        if showingDepth { angle = -90 }
        zoom = 1
        playing = false
        if intoTimeline { animated = true }
        if !keepSample {
            animated = target == .pose
            step = animated && recipe.motion != .idle ? 10 : 0
        }
        refresh()
    }

    func showClip(_ useClip: Bool) {
        guard !editingKey else { return }
        if poseTimeline {
            returnToSamples()
            showingPoseSource = false
            poseKeysOpen = false
            timelineReady = false
            portrait = false
            zoom = 1
        }
        playing = false
        if !useClip { exactBodyFrame = nil }
        animated = useClip
        refresh()
    }

    func field<T>(_ path: WritableKeyPath<StudioCharacter, T>) -> Binding<T> {
        Binding(get: { self.recipe[keyPath: path] }, set: { value in
            var copy = self.recipe
            copy[keyPath: path] = value
            self.edit(copy, key: path)
        })
    }

    // A gesture can pause or return to its origin. Commit it to history only
    // once, and preserve Redo if the user never made a net change.
    func editing(_ active: Bool) {
        if !active { draggingBody = nil; startAmount = nil; combing = false; sculpting = false }
        if active {
            if dragOrigin == nil { dragOrigin = recipe }
        } else if let start = dragOrigin {
            dragOrigin = nil
            if start.posture == nil, recipe.posture == StudioCharacter.Posture() {
                recipe.posture = nil
                refresh()
            }
            if start != recipe { remember(start) }
            // Replace even a zero-travel draft with the exact cut. A late
            // approximate frame must never supersede a released gesture.
            if editingFigure || start.strandHair != recipe.strandHair { refresh() }
        }
        lastChange = .distantPast
        continuousField = nil
    }

    /// Returning one field to its starting value does not restore a fit
    /// invalidated during the drag. Restore the whole cut without a history step.
    func cancelDynamicsGesture() {
        guard let start = dragOrigin else { return }
        continuousField = nil
        restore(start)
    }

    private func remember(_ start: StudioCharacter) {
        previous.append(start)
        if previous.count > 80 { previous.removeFirst() }
        next.removeAll()
    }

    func edit(_ value: StudioCharacter, key: AnyKeyPath? = nil) {
        guard !busy, !previewingKey, value != recipe else { return }
        var value = value
        // Diagram displacements are absolute from mouse-down. A later event
        // can still carry the old offsets even after the first event cleared
        // them. Compare every sample with the cut that owns those offsets.
        if !value.supportsPortraitMaterials { value.portraitMaterials = nil; value.portraitStudy = nil }
        let cut = dragOrigin ?? recipe
        let changedCut = cut.hasGarmentFit && !value.sameCut(as: cut)
        let changedMotion = cut.motionFit?.clip != nil && !value.sameFitMotion(as: cut)
        if value.fittings.outerwear != cut.fittings.outerwear { value.hemRoomMM = 0 }
        if changedCut {
            var sameBase = cut
            sameBase.hemRoomMM = value.hemRoomMM
            if sameBase.sameCut(as: value) { value.motionFit = nil }
            else { value.clearGarmentFits() }
        }
        else if changedMotion { value.motionFit = nil }
        else if let origin = dragOrigin {
            for kind in [Garment.Kind.shirt, .boots, .gloves] where value[fit: kind] == nil {
                value[fit: kind] = origin[fit: kind]
            }
        }
        guard value != recipe else { return }
        clearFit()
        let now = Date()
        // A shared color panel and the name editor stream values without
        // Slider's editing callbacks. Never combine different fields.
        let continuous = key == \StudioCharacter.name || key == \StudioCharacter.skin || key == \StudioCharacter.eyes
            || key == \StudioCharacter.hair || key == \StudioCharacter.top || key == \StudioCharacter.bottom
            || key == \StudioCharacter.shoes || key == \StudioCharacter.fittings.trim || key == \StudioCharacter.skirt.trim
        if dragOrigin == nil && (!continuous || key != continuousField || now.timeIntervalSince(lastChange) > 0.5) {
            remember(recipe)
        }
        continuousField = continuous ? key : nil
        lastChange = now
        checkTiming(value)
        if recipe.layers != value.layers || (recipe.strandHair == nil) != (value.strandHair == nil) { hairLayers.removeAll() }
        if animated && recipe.motion != value.motion { step = value.motion == .idle ? 0 : 10 }
        recipe = value
        notice = changedCut ? "Cut changed. Review the new garment in Wardrobe."
            : changedMotion ? "Motion changed. Review clip fit again in Wardrobe." : ""
        playing = false
        // While dragging, finish the in-flight image and then draw the
        // newest setting. Cancelling on every event can starve the preview.
        // Rebuild the strand mesh once at release. Slider labels update throughout.
        if dragOrigin != nil && (updating || key == \StudioCharacter.strandHair) { return }
        refresh(debounce: dragOrigin == nil && continuous)
    }

    func undo() {
        if bending != nil { endBend(cancel: true); return }
        if sculpting { finishContour(cancel: true); return }
        if draggingBody != nil { finishBody(cancel: true); return }
        guard armTrial == nil, !previewingKey, !busy else { return }
        editing(false)
        guard let old = previous.popLast() else { return }
        next.append(recipe)
        restore(old)
    }

    func redo() {
        if bending != nil { endBend(cancel: true); return }
        if draggingBody != nil { finishBody(cancel: true); return }
        if sculpting { finishContour(cancel: true); return }
        guard armTrial == nil, !previewingKey, !busy else { return }
        editing(false)
        guard let new = next.popLast() else { return }
        previous.append(recipe)
        restore(new)
    }

    private func restore(_ value: StudioCharacter) {
        showingHandSource = false
        showingPoseSource = false
        clearFit()
        dragOrigin = nil
        draggingBody = nil
        startAmount = nil
        lastChange = .distantPast
        checkTiming(value)
        if recipe.layers != value.layers || (recipe.strandHair == nil) != (value.strandHair == nil) { hairLayers.removeAll() }
        if animated && recipe.motion != value.motion { step = value.motion == .idle ? 0 : 10 }
        recipe = value
        if editingFingers && fingerPose == nil { editFingers(false) }
        playing = false
        notice = ""
        refresh()
    }

    func refresh(debounce: Bool = false) {
        drawing?.cancel()
        let focus = activeRange == nil ? focusPoint : activeRange?.point
        let reviewingArm = armTrial != nil
        let view = CharacterStudioPreview.Viewpoint(azimuth: hemTrial?.angle ?? angle, portrait: portrait && !reviewingArm,
                                                    portraitMaterials: portraitMaterials && (allowsPortraitMaterials || (portraitLocked && recipe.portraitStudy == true)),
                                                    leftHand: section == .hands && (portrait || editingFingers) ? leftHand : nil,
                                                    fingerAngle: editingFingers ? fingerAngle : nil,
                                                    upperBody: poseTimeline, lowerBody: poseTimeline && poseRegion.lowerBody,
                                                    animated: animated, zoom: zoom,
                                                    fitting: reviewingArm ? !portrait : inspectionFrame != nil || focus != nil,
                                                    torso: showingDepth, focus: focus,
                                                    reviewLeftArm: portrait ? nil : armTrial?.left, editFace: portraitLocked,
                                                    hidePortraitHair: hidePortraitHair,
                                                    clayFace: clayFace && portraitLocked,
                                                    frameStrands: section == .hair && recipe.wearsHair && recipe.strandHair != nil,
                                                    editFigure: editingFigure && hemTrial == nil,
                                                    draftWidth: editingFigure && dragOrigin != nil, hem: hemTrial)
        updating = true
        error = ""
        drawing = Task { [weak self, preview] in
            var attempted: StudioCharacter?
            var nextFrame: Int?
            do {
                if debounce { try await Task.sleep(for: .milliseconds(140)) }
                repeat {
                    let start = ContinuousClock.now
                    guard let value = self?.recipe else { return }
                    attempted = value
                    let index = self?.step ?? 0
                    var previewValue = try self?.previewRecipe() ?? value
                    if let review = self?.motionReview {
                        previewValue.motionFit = self?.showingFit == true ? review.fit : review.sourceFit
                    }
                    if let trial = self?.armTrial, self?.showingFit == true {
                        previewValue = try value.adjustingArm(trial, last: self?.frameCount ?? 0)
                    } else if let review = self?.wearReview, self?.showingFit == true {
                        previewValue.motionFit = review.fit
                    }
                    let exact: Int?
                    if let review = self?.activeRange {
                        exact = review.current.number
                    } else if self?.usingTimeline == true {
                        exact = self?.enterFromBody == true ? nil : (nextFrame ?? self?.timelineFrame)
                    } else {
                        exact = self?.inspectionFrame ?? (view.animated ? self?.exactBodyFrame : nil)
                    }
                    // The preview actor caches the underlying performance separately from its comparison view.
                    previewValue.portraitMaterials = nil
                    let frame = try await preview.draw(previewValue, view: view, step: index, exactFrame: exact)
                    try Task.checkCancellation()
                    guard let self else { return }
                    image = frame.image
                    fingerPins = frame.fingerPins
                    portraitMarks = frame.portraitMarks
                    widthMarkers = frame.widths
                    hemSample = frame.hem
                    joints = frame.joints; vertices = frame.vertices; keys = frame.keys; frameCount = frame.last
                    arm = frame.arm; leg = frame.leg
                    if armTrial != nil && inspectionFrame == nil { inspectionFrame = frame.last / 2 }
                    if let wrist = frame.wrist { focusPoint = wrist }
                    if footFrames != frame.steps { footFrames = frame.steps }
                    if recipe != value { continue }
                    if hairLayers != frame.layers { hairLayers = frame.layers }
                    if bodyDimensions != frame.dimensions { bodyDimensions = frame.dimensions }
                    if usingTimeline {
                        timelineReady = frame.last > 0
                        if activeRange == nil {
                            timelineFrame = min(exact ?? (index * frame.last / 24), frame.last)
                        }
                        enterFromBody = false
                    }
                    updating = false
                    guard playing else { return }
                    if usingTimeline {
                        try await Task.sleep(until: start + .milliseconds(33), clock: .continuous)
                        nextFrame = (timelineFrame + 1) % (frame.last + 1)
                    } else {
                        try await Task.sleep(until: start + .milliseconds(max(42, frame.last * 1000 / (30 * 24))), clock: .continuous)
                        step = (index + 1) % 24
                    }
                } while !Task.isCancelled
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                if let self, recipe != attempted { refresh(); return }
                self?.error = error.localizedDescription
                self?.updating = false
                self?.playing = false
            }
        }
    }

    func stop() {
        clearFit()
        drawing?.cancel()
        delivery?.cancel()
        playing = false
        owner = nil
    }

    private(set) var rangeReview: StudioRangeReview?
    var activeRange: StudioRangeReview? { rangeReview?.visible == true ? rangeReview : nil }
    var clothingFrame: Int { activeRange?.current.number ?? timelineFrame }
    var confirmingFit = false
    private var rangeCamera: (portrait: Bool, zoom: Double, angle: Int)?

    private func discardRange() {
        rangeReview?.stop()
        rangeReview = nil
        rangeCamera = nil
        confirmingFit = false
    }

    func reviewRange() {
        guard !checkingFit, let report = clothing, let source = sourcePiece else { return }
        if rangeReview == nil {
            rangeReview = StudioRangeReview(recipe, source: source, comparison: report,
                                            useTrial: attemptedFit && report.trial != nil, last: frameCount)
        }
        guard let review = rangeReview else { return }
        confirmingFit = false
        if !review.visible { rangeCamera = (portrait, zoom, angle) }
        review.visible = true
        portrait = false
        zoom = 1
        refresh()
    }

    func scanClothing() {
        guard let review = activeRange, !confirmingFit, matchesReview(review) else { return }
        review.run(preview)
    }

    private func matchesReview(_ review: StudioRangeReview) -> Bool {
        review.recipe == recipe && review.kind == selectedPiece && review.table.anchor == timelineFrame
            && review.trial == (attemptedFit ? clothing?.replacement : nil)
    }

    func seekClothing(_ frame: StudioClothingRange.Frame?, debounce: Bool = false, increase: Bool = false) {
        guard let frame, let review = activeRange else { return }
        review.select(frame, increase: increase)
        portrait = false
        refresh(debounce: debounce)
    }

    func leaveRange() {
        rangeReview?.stop()
        rangeReview?.visible = false
        if let camera = rangeCamera {
            portrait = camera.portrait
            zoom = camera.zoom
            angle = camera.angle
        }
        rangeCamera = nil
        refresh()
    }

    func fitHere() {
        guard let review = activeRange, review.trial == nil else { return }
        let frame = review.current.number, piece = review.kind
        closeClothing()
        seekTimeline(frame)
        checkClothing(preferred: piece)
    }

    var canReviewFit: Bool {
        guard !checkingFit, !updating, error.isEmpty, showingFit, attemptedFit,
              selectedPiece == clothing?.trial?.kind, clothing?.replacement != nil,
              timelineFrame == clothing?.frame else { return false }
        if let review = rangeReview { return !review.running && review.failure.isEmpty && matchesReview(review) }
        return true
    }

    func reviewApply() {
        guard canReviewFit else { return }
        if rangeReview == nil { reviewRange() }
        confirmingFit = true
    }

    private var clothingView: (portrait: Bool, zoom: Double, angle: Int)?
    var checkingPoseClothing: Bool { clothingView != nil }
    private(set) var clothing: StudioCharacter.PoseClothing?
    private(set) var selectedPiece: Garment.Kind?
    private(set) var shiftMM = 6.0
    private(set) var attemptedFit = false
    private(set) var fitLocal = false
    var sourcePiece: StudioCharacter.PoseClothing.Piece? {
        clothing?.pieces.first { $0.kind == selectedPiece }
    }

    func checkClothing(adjust: Bool = false, preferred: Garment.Kind? = nil) {
        guard poseTimeline, timelineReady, !playing, !busy, !checkingFit,
              !editingKey, !showingPoseSource, adjust == checkingPoseClothing else { return }
        if !adjust {
            clearFit()
            clothingView = (portrait, zoom, angle)
            portrait = false
            zoom = 1
            refresh()
        }
        discardRange()
        let value = recipe, frame = timelineFrame, piece = adjust ? selectedPiece : nil
        let region = fitLocal ? fitRegion : nil, budget = shiftMM
        checkingFit = true
        notice = ""
        fitting = Task { [weak self, preview] in
            do {
                let report = try await preview.clothing(value, frame: frame, adjusting: piece, region: region, budgetMM: budget)
                try Task.checkCancellation()
                guard let self, checkingPoseClothing, recipe == value, timelineFrame == frame else { return }
                checkingFit = false
                clothing = report
                attemptedFit = adjust
                if let kind = piece {
                    selectedPiece = kind
                    showingFit = report.replacement != nil
                    refresh()
                } else {
                    let first = report.pieces.max { $0.crossed < $1.crossed }
                    choosePiece(report.pieces.first { $0.kind == preferred }?.kind ?? first?.kind)
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                checkingFit = false
                self.error = error.localizedDescription
            }
        }
    }

    func choosePiece(_ kind: Garment.Kind?) {
        guard !checkingFit else { return }
        discardRange()
        selectedPiece = kind
        fitLocal = false
        let region = StudioCharacter.Clearance.Region.allCases.max {
            (sourcePiece?.regions[$0]?.count ?? 0) < (sourcePiece?.regions[$1]?.count ?? 0)
        }
        focusClothing(region)
        changeShift(shiftMM, local: false)
    }

    func focusClothing(_ region: StudioCharacter.Clearance.Region?) {
        if fitLocal { changeShift(shiftMM, local: region != nil) }
        // Keep the source location locked for both sides of the comparison.
        focusPoint = region.flatMap { sourcePiece?.regions[$0]?.point }
        fitRegion = focusPoint == nil ? nil : region
        portrait = false
        zoom = 1
        refresh()
    }

    func changeShift(_ amount: Double, local: Bool) {
        guard !checkingFit else { return }
        discardRange()
        shiftMM = amount
        fitLocal = local && fitRegion != nil
        attemptedFit = false
        if showingFit { compareClothing(false) }
    }

    func compareClothing(_ adjusted: Bool) {
        guard !checkingFit, !adjusted || (attemptedFit && clothing?.trial != nil) else { return }
        showingFit = adjusted
        refresh()
    }

    func closeClothing(apply: Bool = false) {
        guard let old = clothingView else { return }
        var copy = recipe
        if apply {
            guard confirmingFit, canReviewFit, let fit = clothing?.replacement,
                  let kind = selectedPiece else { return }
            copy[fit: kind] = fit
        }
        clearFit()
        portrait = old.portrait
        angle = old.angle
        zoom = old.zoom
        if apply {
            edit(copy)
            notice = "Fit applied across the motion. Undo restores the source garment."
        } else { refresh() }
    }

    func clearFit() {
        discardRange()
        clothingView = nil
        clothing = nil
        selectedPiece = nil
        attemptedFit = false
        fitLocal = false
        if checkingFit { notice = "" }
        fitting?.cancel()
        fitting = nil
        fitReview = nil
        wearTicket += 1
        armTrial = nil
        wearReview = nil
        wearProgress = nil
        motionReview = nil
        fitRegion = nil
        focusPoint = nil
        showingFit = false
        inspectionFrame = nil
        checkingFit = false
    }

    func fitThroughMotion(refine: Bool = false) {
        guard !busy, !checkingFit, recipe.fittings.outerwear != .none else { return }
        editing(false)
        clearFit()
        let value = recipe, limit = recipe.motionFit?.limitMM ?? maxShift
        checkingFit = true
        playing = false
        error = ""
        notice = refine ? "Refining the saved fit and checking every frame…"
            : (value.motionFit == nil ? "Fitting local contact areas and checking every frame…" : "Checking fit at this strength…")
        fitting = Task { [weak self] in
            let task = Task.detached(priority: .utility) {
                try refine ? value.refineMotion() : value.reviewMotion(limitMM: limit)
            }
            defer {
                if !Task.isCancelled { self?.checkingFit = false; self?.notice = "" }
            }
            do {
                let check = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                guard !Task.isCancelled, let self, recipe == value else { return }
                motionReview = check
                portrait = false
                zoom = 1
                let applied = value.motionFit != nil && !refine
                compareFit(applied, frame: applied ? check.after.worstFrame : check.before.worstFrame)
            } catch {
                if !Task.isCancelled { self?.error = error.localizedDescription }
            }
        }
    }

    func focusFit(_ region: StudioCharacter.Clearance.Region?, trim: Bool) {
        guard let review = motionReview else { return }
        let result = showingFit ? review.after : review.before
        guard let region, let hit = result.lowest(region, trim: trim) else {
            focusPoint = nil
            fitRegion = nil
            refresh()
            return
        }
        portrait = false
        zoom = 1
        angle = hit.point.z < 0 ? 180 : 0
        compareFit(showingFit, frame: hit.frame, region: region, point: hit.point)
    }

    func compareFit(_ after: Bool, frame: Int? = nil, region: StudioCharacter.Clearance.Region? = nil,
                    point: SIMD3<Double>? = nil) {
        guard let review = motionReview else { return }
        // A/B must use exactly the same camera even if the peak moved.
        if frame != nil {
            fitRegion = region
            focusPoint = point
        }
        showingFit = after && review.fit != nil
        animated = true
        playing = false
        inspectionFrame = min(review.before.frames - 1, max(0, frame ?? inspectionFrame ?? 0))
        if let inspectionFrame {
            step = Int((Double(inspectionFrame * 24) / Double(max(1, review.before.frames - 1))).rounded())
        }
        refresh()
    }

    func cancelFit() {
        clearFit()
        notice = ""
        refresh()
    }

    func acceptMotionFit() {
        guard let review = motionReview, recipe.motionFit == review.sourceFit, let fit = review.fit else { return }
        var next = recipe
        next.motionFit = fit
        edit(next)
        notice = "Applied motion fit. Adjust its strength or undo."
    }

    func measureFit() {
        guard !busy, !checkingFit, recipe.fittings.outerwear != .none else { return }
        editing(false)
        playing = false
        let value = recipe
        notice = ""
        error = ""
        checkingFit = true
        fitting = Task { [weak self] in
            let task = Task.detached(priority: .utility) { try value.reviewFit() }
            defer {
                if !Task.isCancelled { self?.checkingFit = false }
            }
            do {
                let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                guard !Task.isCancelled, let self, recipe == value else { return }
                fitReview = result
            } catch {
                if !Task.isCancelled { self?.error = error.localizedDescription }
            }
        }
    }

    func inspectFit() {
        guard let fit = fitReview?.current else { return }
        animated = !fit.worstIsPose
        playing = false
        step = fit.worstStep
        portrait = false
        zoom = 1
        refresh()
    }

    func applyFit() {
        guard !busy, let proposed = fitReview?.proposal else { return }
        var value = recipe
        value.fittings.ease = proposed.ease
        edit(value)
        notice = "Applied ease " + String(format: "%.2f", proposed.ease) + ". Undo to restore the previous fit."
    }

    func mayDiscard() -> Bool {
        guard !editingKey else { return false }
        guard isEdited else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(recipe.name)?"
        alert.informativeText = "A Studio file keeps all editable settings. Characters already added to scenes are separate."
        for button in ["Save…", "Cancel", "Discard"] { alert.addButton(withTitle: button) }
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    @discardableResult func save(asCopy: Bool = false) -> Bool {
        guard !previewingKey, bending == nil else { return false }
        guard !reviewingFit else {
            notice = "Close the fit comparison before saving."
            return false
        }
        #if DEBUG
        if InterfaceSnapshots.isRunning, let testURL {
            do { try save(to: testURL); return true } catch { self.error = error.localizedDescription; return false }
        }
        #endif
        let url: URL
        if !asCopy, let recipeURL, FileManager.default.fileExists(atPath: recipeURL.path) {
            url = recipeURL
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "mpcharacter") ?? .json]
            panel.nameFieldStringValue = recipe.name + ".mpcharacter"
            guard panel.runModal() == .OK, let destination = panel.url else { return false }
            url = destination
        }
        do {
            try save(to: url)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func save(to url: URL) throws {
        editing(false)
        try recipe.encoded().write(to: url, options: .atomic)
        recipeURL = url
        saved = recipe
        error = ""
        notice = "Saved \(url.lastPathComponent)"
    }

    func open() {
        guard !previewingKey else { return }
        #if DEBUG
        if InterfaceSnapshots.isRunning, let testURL {
            do { try open(from: testURL) } catch { self.error = error.localizedDescription }
            return
        }
        #endif
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mpcharacter") ?? .json, .json]
        guard panel.runModal() == .OK, let url = panel.url, mayDiscard() else { return }
        do { try open(from: url) } catch { self.error = error.localizedDescription }
    }

    func open(from url: URL) throws {
        let value = try StudioCharacter.read(Data(contentsOf: url, options: .mappedIfSafe))
        if editingFingers { editFingers(false) }
        if editingFigure { editFigure(false) }
        if editingPortrait { editPortrait(false) }
        previous.removeAll(); next.removeAll()
        bodyLocks.removeAll()
        timelineFrame = 0
        enterFromBody = false
        exactBodyFrame = nil
        copiedFace = nil
        copiedEye = nil
        chooseCombLayer()
        contourSide = "Linked"
        timelineReady = false
        if handTimeline || poseTimeline { animated = true }
        if section == .expression { animated = value.keyedMotions.contains(value.motion) || value.keyedEyes.contains(value.motion) }
        portraitOverride = nil
        restore(value)
        recipeURL = url.pathExtension.lowercased() == "mpcharacter" ? url : nil
        saved = value
        notice = "Opened \(url.lastPathComponent)"
    }

    func exportGLB() {
        guard !previewingKey else { return }
        guard !busy, !reviewingFit else { return }
        let value = recipe
        busy = true
        playing = false
        error = ""
        notice = "Preparing and reopening the GLB…"
        delivery = Task { [weak self] in
            defer { self?.busy = false }
            do {
                let task = Task.detached(priority: .userInitiated) {
                    let graph = try value.make()
                    return try StudioDelivery.export(graph.scene, bodyID: graph.bodyID)
                }
                let output = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                try Task.checkCancellation()
                guard let self else { return }
                notice = ""
                let alert = NSAlert()
                alert.messageText = "Review GLB delivery"
                alert.informativeText = [output.report, omittedPerformances].compactMap { $0 }.joined(separator: "\n")
                alert.addButton(withTitle: "Save GLB…")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                let panel = NSSavePanel()
                panel.nameFieldStringValue = value.name + ".glb"
                panel.allowedContentTypes = [UTType(filenameExtension: "glb") ?? .data]
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try output.data.write(to: url, options: .atomic)
                notice = "Saved and verified \(url.lastPathComponent)"
            } catch { self?.notice = ""; self?.error = error.localizedDescription }
        }
    }

    func insert() {
        guard !previewingKey else { return }
        guard !reviewingFit else { return }
        guard !busy, let editor = owner?.state, editor.personMayEdit(), !editor.hasActivePreview else {
            error = "Finish the current scene edit before adding a character."
            return
        }
        var value = recipe
        let base = editor.committedSnapshot
        value.name = value.sceneName(in: base)
        let place = editor.freePlace(height: value.height)
        busy = true
        playing = false
        notice = "Fitting to the scene…"
        delivery = Task { [weak self, weak editor, value] in
            defer { self?.busy = false }
            do {
                let task = Task.detached(priority: .userInitiated) { try value.make(in: base, at: place).command }
                let command = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                try Task.checkCancellation()
                guard let self, let editor, owner?.state === editor, editor.personMayEdit(),
                      !editor.hasActivePreview, editor.commit(command) else {
                    throw PolyCoreError.invalidOperation("The scene changed. Review it and try again.")
                }
                editor.references.deselect()
                if editor.shadingMode == .solid { editor.shadingMode = .materialPreview; editor.reevaluateScene() }
                editor.frameSelection()
                notice = "Added \(value.name) to the scene" + (omittedPerformances.map { ". \($0)" } ?? "")
                #if DEBUG
                if InterfaceSnapshots.isRunning { return }
                #endif
                owner?.window?.makeKeyAndOrderFront(nil)
            } catch { self?.notice = ""; self?.error = error.localizedDescription }
        }
    }
}

// Photo review is a display transform only. Never change the camera or the
// fitted mesh to line up a reference. Coordinates here are in eye-to-chin units.
struct StudioPhotoAlignment: Sendable {
    struct Face: Sendable {
        let eye: CGPoint
        let roll: CGFloat
        let height: CGFloat
        let facingRight: Bool
        let size: CGSize

        // Keep Vision off the main actor. Only move the small set of measured
        // values across the task boundary, never the Vision observations.
        static func measure(_ image: CGImage, profile: Bool) async -> Self? {
            let request = VNDetectFaceLandmarksRequest()
            guard !Task.isCancelled,
                  (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
                  let faces = request.results, faces.count == 1, let face = faces.first,
                  let landmarks = face.landmarks, let yaw = face.yaw?.doubleValue,
                  profile ? abs(yaw) >= 1 : abs(yaw) <= 0.35 else { return nil }
            let size = CGSize(width: image.width, height: image.height)
            func points(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
                region?.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: size.height - $0.y) } ?? []
            }
            func center(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
                let ring = points(region)
                guard ring.count >= 4 else { return nil }
                return CGPoint(x: ring.map(\.x).reduce(0, +) / CGFloat(ring.count),
                               y: ring.map(\.y).reduce(0, +) / CGFloat(ring.count))
            }
            guard let left = center(landmarks.leftEye), let right = center(landmarks.rightEye),
                  right.x > left.x else { return nil }
            let eye: CGPoint, roll: CGFloat
            let facingRight = profile && yaw > 0
            if profile {
                // Only one eye is visible. Vision's far eye is inferred and its
                // roll estimate can be 30° even on an upright profile.
                eye = facingRight ? left : right
                roll = 0
                guard let nose = center(landmarks.noseCrest), nose.y > eye.y,
                      facingRight ? nose.x > eye.x : nose.x < eye.x else { return nil }
            } else {
                guard right.x - left.x > 24 else { return nil }
                eye = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
                roll = atan2(right.y - left.y, right.x - left.x)
            }
            let contour = points(landmarks.faceContour)
            guard contour.count >= 10,
                  let height = contour.map({ ($0.y - eye.y) * cos(roll) - ($0.x - eye.x) * sin(roll) }).max(),
                  height > 45 else { return nil }
            return Self(eye: eye, roll: roll, height: height, facingRight: facingRight, size: size)
        }

        // Conservatively trim corners exposed when leveling the eyes. The
        // comparison crop reaches at most 1.8 units from the eye in either axis.
        func bounds(mirrored: Bool) -> CGRect {
            let inset = abs(sin(roll)) * 1.8
            let origin = mirrored ? size.width - eye.x : eye.x
            return CGRect(x: -origin / height + inset, y: -eye.y / height + inset,
                          width: size.width / height - 2 * inset, height: size.height / height - 2 * inset)
        }
    }

    let photo, portrait: Face
    let mirror: Bool
    let crop: CGRect

    init?(photo: Face, portrait: Face, profile: Bool) {
        let mirror = photo.facingRight != portrait.facingRight
        let common = photo.bounds(mirrored: mirror).intersection(portrait.bounds(mirrored: false))
        guard !common.isNull else { return nil }
        let left, right: CGFloat
        if profile {
            left = min(-common.minX, portrait.facingRight ? 1.8 : 0.65)
            right = min(common.maxX, portrait.facingRight ? 0.65 : 1.8)
        } else {
            left = min(-common.minX, common.maxX, 1.17)
            right = left
        }
        let above = min(-common.minY, 1.18), below = min(common.maxY, 1.43)
        guard above > 0.65, below > 1.03, min(left, right) > (profile ? 0.4 : 0.8),
              left + right > 1.6 else { return nil }
        self.photo = photo
        self.portrait = portrait
        self.mirror = mirror
        crop = CGRect(x: -left, y: -above, width: left + right, height: above + below)
    }
}

// A scene portrait is a review of existing portrait geometry and shape weights. It never regenerates
// the figure, writes a recipe, or touches the open Studio draft.
@MainActor @Observable final class StudioScenePortrait: Identifiable {
    struct View: Equatable, Sendable {
        var camera: ObjectID
        var frame: Int
        var weights: [Double]
        var appearance: StudioPortraitAppearance
        var skin: MaterialResource?
        var skinLightMode: PortraitSkinLight.Mode?
        var eyes: EyeFinish?
        var proportions: PortraitProportions?
        var complexion: PortraitComplexion?
        var acting: PortraitActing
        var fittedHair: PortraitHair?
        var breeze: Double
        var refined = false
        var quick = StudioPortraitFilm.Preview.scene
        var finish: PortraitFinish?
        var fullSize = false
        var fitRevision = 0
        var angles: [ObjectID] = []
        var hideHair = false
        var clay = false
        var lighting: StudioPortraitLighting?
        var orbit: StudioPortraitOrbit?
        var poses: [Int: [UUID: SIMD2<Double>]] = [:]

        // A new frame, camera or inspection overlay changes the image but
        // must not create new key IDs or regenerate the same material maps.
        func sameEdit(as other: Self) -> Bool {
            weights == other.weights && fitRevision == other.fitRevision &&
            proportions == other.proportions && complexion == other.complexion && acting == other.acting &&
            fittedHair == other.fittedHair && breeze == other.breeze &&
            appearance == other.appearance && skin == other.skin && skinLightMode == other.skinLightMode &&
            eyes == other.eyes && poses == other.poses
        }

        func focusing(_ id: ObjectID) -> View {
            var copy = self
            copy.camera = id
            return copy
        }
    }

    private static let labels = StudioPortraitFoundation.required
    let id = UUID()
    let original: DocumentSnapshot
    let person: ObjectID
    let name: String
    struct Control {
        let id: ShapeKeyID?
        let name: String
        let range: ClosedRange<Double>
        let weight: Double
    }
    private(set) var keys: [Control]
    private let depth: StudioCranialDepth?
    let cameras: [ObjectID]
    let angleCameras: [ObjectID]
    var hideHair = false
    var clay = false
    var orbit: StudioPortraitOrbit?
    let canOrbit: Bool
    private var cameraBeforeOrbit: ObjectID?

    func toggleOrbit() {
        if orbit != nil {
            orbit = nil
            if let cameraBeforeOrbit { camera = cameraBeforeOrbit }
            cameraBeforeOrbit = nil
        } else if canOrbit, let front = angleCameras.first {
            cameraBeforeOrbit = camera
            threeViews = false
            camera = front
            orbit = StudioPortraitOrbit()
        }
    }

    func orbitDrag(_ delta: CGSize) {
        guard var target = orbit, delta.width.isFinite, delta.height.isFinite else { return }
        target.yaw = max(-180, min(180, target.yaw - (delta.width * 0.5).rounded()))
        target.pitch = max(-50, min(50, target.pitch + (delta.height * 0.4).rounded()))
        orbit = target
    }

    let hasStudyLights: Bool
    var lighting: StudioPortraitLighting?
    var threeViews = false {
        didSet {
            if threeViews { orbit = nil; cameraBeforeOrbit = nil }
            if threeViews, let first = angleCameras.first, !angleCameras.contains(camera) { camera = first }
        }
    }

    // A complete, unambiguous set of authored cameras. Never guess a profile from the scene order.
    static func portraitAngles(in scene: DocumentSnapshot, shots: [ObjectID]) -> [ObjectID] {
        let rigs = [["11   Gaze front", "12   Gaze three-quarter", "13   Gaze profile"],
                    ["01   Face", "02   Three quarter", "03   Profile"],
                    ["Front", "Three-quarter", "Profile"]]
        for names in rigs {
            let ids = names.compactMap { name -> ObjectID? in
                let matches = shots.filter { scene.objects[$0]?.name == name }
                return matches.count == 1 ? matches.first : nil
            }
            if ids.count == names.count { return ids }
        }
        return []
    }
    let span: ClosedRange<Int>
    private let request: HistoryRequest
    private weak var editor: DocumentEditorState?
    private let painter = StudioPortraitPainter()
    var camera: ObjectID
    var frame: Int
    var locked = Set<Int>() {
        didSet { if let numberIndex, locked.contains(numberIndex) { self.numberIndex = nil } }
    }
    var comparing = false { didSet { if comparing { numberIndex = nil } } }
    var refined = false
    var finish: PortraitFinish?
    var fullSize = false
    private(set) var values: [Double]
    struct SurfacePin: Identifiable, Sendable, Equatable {
        let name: String
        let side: Int
        let x, y: Double
        var id: String { name + "." + String(side) }
    }

    struct Preview: Sendable {
        let image: CGImage
        let pins: [SurfacePin]
        let pose: [UUID: SIMD2<Double>]
    }

    var showPins = false
    var activePin: String?
    var pins: [SurfacePin] {
        guard showPins, page == .sculpt, !comparing, !loading, !stale, displayed == view else { return [] }
        return frames[camera]?.pins ?? []
    }

    func select(_ pin: SurfacePin, translation: Double = 0) {
        guard translation.isFinite, pins.contains(pin),
              let index = keys.firstIndex(where: { $0.name == pin.name }) else { return }
        region = Region.of(pin.name)
        activePin = pin.name
        if translation != 0 { set(index, min(1, max(0, values[index] + translation / 120))) }
    }

    private(set) var frames: [ObjectID: Preview] = [:]
    var images: [ObjectID: CGImage] { frames.mapValues(\.image) }
    var image: CGImage? { displayed.flatMap { frames[$0.camera]?.image } }
    private(set) var displayed: View?
    // Each entry owns the exact command that produced its reviewed pixels.
    // Bound the total by image count, including the large path-traced view
    // and secondary angles. Commands share copy-on-write payloads for a take.
    private struct Review {
        let sample: View
        let frames: [ObjectID: Preview]
        let command: DocumentCommand
        func matches(_ next: View) -> Bool {
            sample == next || (!next.refined && frames[next.camera] != nil && sample.focusing(next.camera) == next)
        }
    }

    @ObservationIgnored private var reviews: [Review] = []
    @ObservationIgnored private var reviewed: DocumentCommand?

    var reviewFrames: [Int] {
        guard let current = displayed, current == view, !stale else { return [] }
        return reviews.compactMap { entry in
            var sample = current
            sample.frame = entry.sample.frame
            return entry.matches(sample) ? sample.frame : nil
        }.sorted()
    }

    func visit(_ f: Int) {
        guard reviewFrames.contains(f) else { return }
        frame = f
    }

    var problem: String?

    typealias Region = StudioPortraitFoundation.Region
    var region: Region = .all { didSet { if region != oldValue { numberIndex = nil } } }
    var regions: [Region] {
        Region.allCases.filter { area in
            area == .all || keys.prefix(baseCount).contains { Region.of($0.name) == area }
        }
    }
    var sculptIndices: [Int] {
        (0..<baseCount).filter { region == .all || Region.of(keys[$0].name) == region }
    }
    var canRestoreSculpt: Bool {
        !comparing && sculptIndices.contains { !locked.contains($0) && values[$0] != keys[$0].weight }
    }

    enum Page { case sculpt, photos, appearance, hair, expression, gaze, skin, eyes, body, acting }

    var expressions: [FaceControl] {
        guard let clip = original.shownClip, original.keyEditRefusal(clipID: clip.id) == nil, clip.action?.layers.isEmpty != false,
              let data = original.objects[person]?.kind.meshData else { return [] }
        let driven = original.propertyAnimation?.drivers.filter {
            $0.target.owner == person.rawValue && $0.target.channel.isFaceControl
        } ?? []
        return data.faceControls.filter { control in
            !control.links.isEmpty && !driven.contains(where: { $0.target.element == control.id })
        }
    }
    private(set) var stagedPoses = [Int: [UUID: SIMD2<Double>]]()
    var poseCount: Int { stagedPoses.values.reduce(0) { $0 + $1.count } }

    func poseValue(_ control: FaceControl) -> SIMD2<Double>? {
        guard displayed?.frame == frame else { return nil }
        if !comparing, let value = stagedPoses[frame]?[control.id] { return value }
        return frames[camera]?.pose[control.id]
    }

    func pose(_ id: UUID, value: SIMD2<Double>) {
        guard !comparing, !loading, !stale, displayed?.frame == frame, value.x.isFinite, value.y.isFinite,
              let control = expressions.first(where: { $0.id == id }),
              control.limited(value) == value, poseValue(control) != value else { return }
        stagedPoses[frame, default: [:]][id] = value
        refined = false
        problem = nil
    }

    var gazeControl: FaceControl? {
        let eyes = expressions.filter {
            $0.name == "Look" && $0.reach.x == (-1.0...1.0) && $0.reach.y == (-1.0...1.0)
        }
        return eyes.count == 1 ? eyes.first : nil
    }

    func dragGaze(_ location: CGPoint, in size: CGSize) {
        guard let eyes = gazeControl, location.x.isFinite, location.y.isFinite else { return }
        let point = CharacterStudioSession.GazePad(size).gaze(location)
        pose(eyes.id, value: (point * 100).rounded(.toNearestOrAwayFromZero) / 100)
    }

    typealias Glance = [(frame: Int, value: SIMD2<Double>)]
    func proposedGlance() throws -> Glance {
        guard let eyes = gazeControl, let point = stagedPoses[frame]?[eyes.id],
              let clip = original.shownClip else {
            throw PolyCoreError.invalidOperation("Aim the eyes to set an arrival point.")
        }
        guard !stagedPoses.contains(where: { $0.key != frame && $0.value[eyes.id] != nil }) else {
            throw PolyCoreError.invalidOperation("Jump to a staged gaze key to fine-tune it.")
        }
        return try original.faceGlance(eyes.id, of: person, to: point, clipID: clip.id, frame: frame)
    }

    func stageGlance() {
        guard !loading, !stale, !comparing, displayed?.frame == frame,
              let eyes = gazeControl, let glance = try? proposedGlance() else { return }
        for point in glance { stagedPoses[point.frame, default: [:]][eyes.id] = point.value }
        problem = nil
        refined = false
    }

    func discardGaze() {
        guard !loading, !comparing, let eyes = gazeControl else { return }
        for f in Array(stagedPoses.keys) {
            stagedPoses[f]?[eyes.id] = nil
            if stagedPoses[f]?.isEmpty == true { stagedPoses[f] = nil }
        }
        problem = nil
        refined = false
    }

    func discardPose(_ id: UUID? = nil) {
        guard !comparing, !loading else { return }
        if let id {
            stagedPoses[frame]?[id] = nil
            if stagedPoses[frame]?.isEmpty == true { stagedPoses[frame] = nil }
        } else {
            stagedPoses = [:]
        }
        problem = nil
        refined = false
    }


    func styleHair(_ style: StudioPortraitAppearance.Strands) {
        guard !comparing, !loading, let prior = appearance.strands,
              style.guideCount == prior.guideCount, style.maxChildren == prior.maxChildren,
              (0...prior.maxChildren).contains(style.children), (0...1).contains(style.clump),
              (0...1).contains(style.flyaways), (-1...1).contains(style.luster), style != prior else { return }
        appearance.strands = style
        refined = false
        problem = nil
    }
    var page: Page = .sculpt { didSet { if page != oldValue { numberIndex = nil } } }
    var photoPage: Bool {
        get { page == .photos }
        set { page = newValue ? .photos : .sculpt }
    }
    // Studies use the scene material itself. Keep map bindings, artist colors
    // and scattering distances intact when changing individual multipliers.
    /// A single optical surface spans two paint slots. Keep the highlight
    /// continuous across the pupil, including in a staged comparison.
    struct EyeFinish: Equatable, Sendable {
        // Keep the large material records out of each preview value.
        var materials: [MaterialResource]
        var iris: MaterialResource {
            get { materials[0] }
            set { materials[0] = newValue }
        }
        var pupil: MaterialResource {
            get { materials[1] }
            set { materials[1] = newValue }
        }
        var sclera: MaterialResource {
            get { materials[2] }
            set { materials[2] = newValue }
        }

        // Phase XX uses a shared normal field across two opaque materials.
        // XXI separates the transmitting cap from both pigment slots.
        var hasCornea: Bool { materials.count == 4 }
        var optics: MaterialResource { materials[hasCornea ? 3 : 0] }

        init?(in scene: DocumentSnapshot, person: ObjectID) {
            // Earlier heads used the enamel slot for both teeth and sclera.
            guard let body = scene.objects[person]?.kind.meshData,
                  !StudioPortraitFoundation.studyControls(in: body.shapeKeys).isEmpty,
                  body.materialSlots.count >= 12 else { return nil }
            var slots = [2, 3, 11].compactMap { body.materialSlots[$0] }
            guard slots.count == 3 else { return nil }
            if scene.materials[slots[0]]?.normalTexture == nil {
                guard body.materialSlots.indices.contains(12), let cap = body.materialSlots[12],
                      let surface = scene.materials[cap], surface.transmissionFactor == 1,
                      surface.normalTexture == nil, surface.baseColorTexture == nil else { return nil }
                slots.append(cap)
            }
            let ids = Set(slots)
            guard ids.count == slots.count else { return nil }
            let selected = slots.compactMap { scene.materials[$0] }
            guard selected.count == slots.count, selected.allSatisfy({ $0.shaderGraph == nil }) else { return nil }
            guard Self.mapped(selected) else { return nil }
            for object in scene.objects.values {
                guard let data = object.kind.meshData else { continue }
                let uses = data.materialSlots.compactMap { $0 }.filter(ids.contains)
                if uses.count != (object.id == person ? slots.count : 0) { return nil }
            }
            if let animation = scene.propertyAnimation {
                let owners = Set(ids.map(\.rawValue))
                if animation.curves.contains(where: { owners.contains($0.target.owner) }) ||
                    animation.drivers.contains(where: { owners.contains($0.target.owner) }) { return nil }
            }
            materials = selected
        }

        private static func mapped(_ group: [MaterialResource]) -> Bool {
            guard group[0].normalTexture == group[1].normalTexture,
                  group[0].baseColorTexture != nil, group[1].baseColorTexture == nil else { return false }
            let white = group[2]
            let multiplier = white.baseColorFactor
            return white.baseColorTexture != nil && white.metallicRoughnessTexture != nil &&
                white.normalTexture != nil && multiplier.x == multiplier.y && multiplier.x == multiplier.z
        }
    }

    let initialEyes: EyeFinish?
    private(set) var eyes: EyeFinish?

    enum EyeControl: String, CaseIterable {
        case index = "Corneal IOR"
        case roughness = "Corneal roughness"
        case whites = "Sclera brightness"

        var range: ClosedRange<Double> { self == .index ? 1...5 : 0...1 }

        func read(_ finish: EyeFinish) -> Double {
            switch self {
            case .index: finish.optics.ior
            case .roughness: finish.optics.roughnessFactor
            case .whites: finish.sclera.baseColorFactor.x
            }
        }
    }

    func setEye(_ field: EyeControl, _ value: Double) {
        guard !stale, !comparing, !loading, var finish = eyes, field.range.contains(value) else { return }
        switch field {
        case .index where finish.hasCornea:
            finish.materials[3].ior = value
        case .roughness where finish.hasCornea:
            finish.materials[3].roughnessFactor = value
        case .index:
            finish.iris.ior = value
            finish.pupil.ior = value
        case .roughness:
            finish.iris.roughnessFactor = value
            finish.pupil.roughnessFactor = value
        case .whites:
            finish.sclera.baseColorFactor = SIMD4(value, value, value, finish.sclera.baseColorFactor.w)
        }
        eyes = finish
        problem = nil
    }

    func resetEyes() {
        guard !stale, !comparing, !loading else { return }
        eyes = initialEyes
        problem = nil
    }

    let canTracePreview: Bool
    var quick = StudioPortraitFilm.Preview.scene
    let initialProportions: PortraitProportions?
    private(set) var proportions: PortraitProportions?
    let initialComplexion: PortraitComplexion?
    private(set) var complexion: PortraitComplexion?
    let initialHair: PortraitHair?
    private(set) var fittedHair: PortraitHair?
    private(set) var breeze = 0.0

    func updateHair(_ edit: (inout PortraitHair) -> Void) {
        guard !stale, !comparing, !loading, var hair = fittedHair else { return }
        edit(&hair)
        guard hair != fittedHair else { return }
        fittedHair = hair
        refined = false
        problem = nil
    }

    func setBreeze(_ value: Double) {
        guard offersActing, fittedHair != nil, !stale, !comparing, !loading,
              (-1...1).contains(value), value != breeze else { return }
        breeze = value
        refined = false
        problem = nil
    }

    let offersActing: Bool
    private(set) var acting = PortraitActing()

    func updateActing(_ change: (inout PortraitActing) -> Void) {
        guard offersActing, !stale, !comparing, !loading else { return }
        var draft = acting
        change(&draft)
        guard draft != acting, (-1...1).contains(draft.glance),
              [draft.blink, draft.smile, draft.breath].allSatisfy({ (0...1).contains($0) }) else { return }
        acting = draft
        refined = false
        problem = nil
    }

    func setProportion(_ field: WritableKeyPath<PortraitProportions, Double>, _ value: Double) {
        guard !stale, !comparing, !loading, (-1.0...1.0).contains(value),
              var result = proportions, result[keyPath: field] != value else { return }
        result[keyPath: field] = value
        proportions = result
        refined = false
        problem = nil
    }

    func setComplexion(_ field: WritableKeyPath<PortraitComplexion, Double>, _ value: Double) {
        guard !stale, !comparing, !loading, (-1.0...1.0).contains(value),
              var result = complexion, result[keyPath: field] != value else { return }
        result[keyPath: field] = value
        complexion = result
        refined = false
        problem = nil
    }

    func resetProportions() {
        guard !stale, !comparing, !loading else { return }
        proportions = initialProportions
        problem = nil
    }

    let initialSkinLightMode: PortraitSkinLight.Mode?
    private(set) var skinLightMode: PortraitSkinLight.Mode?

    func setSkinLightMode(_ mode: PortraitSkinLight.Mode) {
        guard !stale, !comparing, !loading, initialSkinLightMode != nil else { return }
        skinLightMode = mode
        problem = nil
    }

    let initialSkin: MaterialResource?
    private(set) var skin: MaterialResource?

    enum SkinControl: String, CaseIterable {
        case subsurface = "Subsurface"
        case roughness = "Roughness"
        case skinDetail = "Pore detail"

        var range: ClosedRange<Double> { 0...(self == .skinDetail ? 2 : 1) }

        func read(_ material: MaterialResource) -> Double {
            switch self {
            case .subsurface: material.subsurfaceFactor
            case .roughness: material.roughnessFactor
            case .skinDetail: material.skinProfile?.detail ?? 1
            }
        }
    }

    func setSkin(_ field: SkinControl, _ value: Double) {
        guard !stale, !comparing, !loading, var material = skin,
              field.range.contains(value), field.read(material) != value else { return }
        switch field {
        case .subsurface: material.subsurfaceFactor = value
        case .roughness: material.roughnessFactor = value
        case .skinDetail:
            do { try material.setSkin(radiusMM: nil, mask: nil, detail: value) }
            catch { problem = error.localizedDescription; return }
        }
        skin = material
        problem = nil
    }

    func resetSkin() {
        guard !stale, !comparing, !loading else { return }
        skin = initialSkin
        skinLightMode = initialSkinLightMode
        complexion = initialComplexion
        problem = nil
    }

    let initialAppearance: StudioPortraitAppearance
    private(set) var appearance: StudioPortraitAppearance
    enum Attribute: String, CaseIterable {
        case age = "Age", tone = "Skin Tone", tint = "Lip tint", gloss = "Lip gloss"
        var path: WritableKeyPath<StudioPortraitAppearance, Double> {
            switch self {
            case .age: \.age
            case .tone: \.skinTone
            case .tint: \.lipTint
            case .gloss: \.lipGloss
            }
        }
        var labels: (key: String, low: String, high: String) {
            switch self {
            case .age: ("age", "Younger", "Older")
            case .tone: ("skinTone", "Deeper", "Lighter")
            case .tint: ("lipTint", "Pale", "Rose")
            case .gloss: ("lipGloss", "Matte", "Glossy")
            }
        }
    }
    var attributes: [Attribute] {
        appearance.hasLipFinish ? Attribute.allCases : [.age, .tone]
    }
    var protectedAttributes = Set<Attribute>()
    var irisLocked = false

    func tintIris(_ rgb: SIMD3<Double>) {
        guard usesIonaControls, !comparing, !irisLocked, appearance.irisColor != nil,
              appearance.irisColor != rgb, (0..<3).allSatisfy({ (0...1).contains(rgb[$0]) }) else { return }
        appearance.irisColor = rgb
        refined = false
        problem = nil
    }

    func adjust(_ attribute: Attribute, to value: Double) {
        guard usesIonaControls, !comparing, attributes.contains(attribute), !protectedAttributes.contains(attribute),
              StudioPortraitAppearance.range.contains(value), appearance[keyPath: attribute.path] != value else { return }
        appearance[keyPath: attribute.path] = value
        refined = false
        problem = nil
    }
    private(set) var frontPhoto: CGImage?
    private(set) var sidePhoto: CGImage?
    private(set) var loading = false
    private(set) var photoError: String?
    private var staged: [ShapeKey]?
    private var fitRevision = 0
    private(set) var pendingPhotos = false
    let isStudy: Bool
    let photoConflict: String?
    var usesIonaControls: Bool { depth != nil }
    var supportsPhotos: Bool { isStudy || usesIonaControls }
    var canChoosePhoto: Bool {
        supportsPhotos && photoConflict == nil && !stale && !attachingBody &&
            !loading && !comparing && numberIndex == nil
    }
    var photoIndices: Range<Int> { baseCount..<keys.count }
    let baseCount: Int
    var canFit: Bool {
        canChoosePhoto && frontPhoto != nil && sidePhoto != nil
            && locked.isDisjoint(with: photoIndices)
    }

    // The same URL boundary is used by the file chooser and the offscreen check.
    func choosePhoto(side: Bool) {
        guard canChoosePhoto else { return }
        let panel = NSOpenPanel()
        panel.message = side ? "Choose a full profile, facing left or right." : "Choose a straight-on face photo."
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await loadPhoto(url, side: side) }
    }

    func loadPhoto(_ url: URL, side: Bool) async {
        guard canChoosePhoto else { return }
        // A rejected replacement must never leave the previous file live for a refit.
        if side { sidePhoto = nil } else { frontPhoto = nil }
        pendingPhotos = true
        loading = true
        photoError = nil
        defer { loading = false }
        do {
            let photo = try await Task.detached(priority: .userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let resource = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard url.isFileURL, resource.isRegularFile == true, let size = resource.fileSize,
                      size <= StudioPhotoFit.maxBytes else {
                    throw PolyCoreError.invalidOperation("Choose a local image file up to 32 MB.")
                }
                return try StudioPhotoFit.read(Data(contentsOf: url, options: [.mappedIfSafe]))
            }.value
            guard !stale else { return }
            if side { sidePhoto = photo } else { frontPhoto = photo }
        } catch { photoError = error.localizedDescription }
    }

    func discardPhotos() {
        guard !loading else { return }
        frontPhoto = nil
        sidePhoto = nil
        photoError = nil
        pendingPhotos = false
    }

    func fitPhotos() async {
        guard canFit, let frontPhoto, let sidePhoto else { return }
        loading = true
        photoError = nil
        defer { loading = false }
        do {
            let fit = try await Task.detached(priority: .userInitiated) { [original, person] in
                try StudioPhotoFit.fit(in: original, person: person, front: frontPhoto, profile: sidePhoto)
            }.value
            guard !stale, !comparing, locked.isDisjoint(with: photoIndices) else { return }
            if photoIndices.isEmpty {
                keys.append(contentsOf: fit.map { Control(id: $0.id, name: $0.name, range: $0.range, weight: 0) })
            }
            numberIndex = nil
            staged = fit
            values = Array(values.prefix(baseCount)) + fit.map(\.weight)
            fitRevision += 1
            refined = false
            pendingPhotos = false
            problem = nil
        } catch { photoError = error.localizedDescription }
    }

    static func target(in editor: DocumentEditorState) -> ObjectID? {
        let scene = editor.committedSnapshot
        let people = scene.objectOrder.filter { id in
            guard let data = scene.objects[id]?.kind.meshData else { return false }
            if !StudioPortraitFoundation.studyControls(in: data.shapeKeys).isEmpty { return true }
            if data.shapeKeys.contains(where: { $0.name.hasPrefix(StudioPortraitFoundation.sculptPrefix) }),
               !StudioPortraitFoundation.authoredSculpts(in: scene, person: id).isEmpty { return true }
            guard let binding = data.skinBinding else { return false }
            guard scene.skeletons[binding.skeletonID]?.carrier?.objectID == id else { return false }
            return labels.allSatisfy { label in data.shapeKeys.filter { $0.name == label }.count == 1 }
        }
        if let selected = editor.selection.activeObjectID, people.contains(selected) { return selected }
        return people.count == 1 ? people.first : nil
    }

    init(_ editor: DocumentEditorState) throws {
        let scene = editor.committedSnapshot
        guard let id = Self.target(in: editor), let actor = scene.objects[id],
              let body = actor.kind.meshData, !scene.isReadOnly, !scene.effectiveLocked(objectID: id),
              !editor.hasActivePreview, editor.personMayEdit() else {
            throw PolyCoreError.invalidOperation("Select an unlocked portrait in an editable scene and finish any current edit.")
        }
        let study = !StudioPortraitFoundation.studyControls(in: body.shapeKeys).isEmpty
        let authored = StudioPortraitFoundation.authoredSculpts(in: scene, person: id)
        let shapes: [ShapeKey]
        if study {
            shapes = StudioPortraitFoundation.studyControls(in: body.shapeKeys)
                + StudioPortraitFoundation.studyFinishControls(in: scene, person: id)
        } else {
            shapes = authored.isEmpty ? StudioPortraitFoundation.controls(in: body.shapeKeys) : authored
        }
        isStudy = study
        // An artist key with a reserved name must not get sliders or prevent
        // an otherwise independent sculpt, material or body edit.
        let photoKeys: [ShapeKey]
        do {
            photoKeys = try StudioPhotoFit.validatedKeys(in: scene, person: id)
            photoConflict = nil
        } catch {
            photoKeys = []
            photoConflict = error.localizedDescription
        }
        let ids = Set(shapes.map(\.id))
        let animated = scene.clips.values.contains { clip in
            clip.tracks.contains { track in
                if case let .shapeKeyWeight(owner, key) = track.target { return owner == id && ids.contains(key) }
                return false
            }
        }
        let animatedProperties = (scene.propertyAnimation?.curves.map(\.target) ?? []) +
            (scene.propertyAnimation?.drivers.map(\.target) ?? [])
        guard !animated, !body.shapeKeys.contains(where: \.isSolo),
              shapes.allSatisfy({ !$0.isMuted && (study || !authored.isEmpty || $0.range == 0...1) }),
              !body.faceControls.contains(where: { pad in pad.links.contains { ids.contains($0.shapeKeyID) } }),
              !animatedProperties.contains(where: { path in
                  path.owner == id.rawValue && path.channel == .shapeWeight &&
                      ids.contains { $0.rawValue == path.element }
              }) else {
            throw PolyCoreError.invalidOperation("Use independent, unmuted portrait shapes with their original ranges. Check solo mode and animation.")
        }
        let shots = scene.objectOrder.filter { scene.objects[$0]?.kind.cameraData != nil }
        guard let first = shots.first else { throw PolyCoreError.invalidOperation("Add a portrait camera to the scene first.") }
        cameras = shots
        angleCameras = Self.portraitAngles(in: scene, shots: shots)
        camera = shots.first { $0 == scene.renderSettings.activeCameraID }
            ?? shots.first { scene.objects[$0]?.name.hasSuffix("Silhouette") == true } ?? first
        let clip = editor.activeClip
        let frames = (clip?.startFrame ?? 0)...(clip?.endFrame ?? 0)
        if let clip, let front = Self.portraitAngles(in: scene, shots: shots).first {
            canOrbit = (try? StudioPortraitOrbit().preview(in: scene, camera: front, clipID: clip.id)) != nil
        } else {
            canOrbit = false
        }
        hasStudyLights = clip.map { StudioPortraitLighting.available(in: scene, clip: $0) } ?? false
        span = frames
        frame = min(frames.upperBound, max(frames.lowerBound, editor.currentFrame))
        request = editor.history.request
        self.editor = editor
        original = scene
        person = id
        initialAppearance = StudioPortraitAppearance(in: scene, person: id)
        appearance = initialAppearance
        // Only a private mapped complexion is safe to edit as part of this
        // portrait. Shared materials and keyed roughness stay in their editors.
        if study, let slot = body.materialSlots.first, let materialID = slot,
           let material = scene.materials[materialID], material.skinProfile != nil,
           material.shaderGraph == nil, material.baseColorTexture != nil,
           material.normalTexture != nil, material.metallicRoughnessTexture != nil,
           !scene.objects.values.contains(where: {
               $0.id != id && $0.kind.meshData?.materialSlots.contains(materialID) == true
           }), !animatedProperties.contains(where: {
               $0.owner == materialID.rawValue && $0.channel == .roughness
           }) {
            initialSkin = material
        } else {
            initialSkin = nil
        }
        skin = initialSkin
        let relight = initialSkin == nil ? nil : PortraitSkinLight(in: scene, portrait: id)?.mode
        initialSkinLightMode = relight
        skinLightMode = relight
        initialHair = study ? PortraitHair(in: scene, portrait: id) : nil
        fittedHair = initialHair
        offersActing = study && clip?.id == scene.shownClip?.id && PortraitActing.supports(in: scene, portrait: id)
        initialProportions = study ? PortraitProportions(in: scene, portrait: id) : nil
        // A custom display transform takes precedence until the artist opts in.
        let tracing = study && MTLCreateSystemDefaultDevice()?.supportsRaytracing == true
        canTracePreview = tracing && scene.compositeGraph?.isActive != true
        quick = study ? StudioPortraitFilm.initialPreview(in: scene, supportsTracing: tracing) : .scene
        proportions = initialProportions
        initialComplexion = study ? PortraitComplexion(in: scene, portrait: id) : nil
        complexion = initialComplexion
        initialEyes = study ? EyeFinish(in: scene, person: id) : nil
        eyes = initialEyes
        name = actor.name
        var controls = shapes.map { key in
            let label = authored.isEmpty ? key.name : String(key.name.dropFirst(StudioPortraitFoundation.sculptPrefix.count))
            return Control(id: key.id, name: label, range: key.range, weight: key.weight)
        }
        depth = StudioCranialDepth(in: scene, person: id)
        if let depth {
            controls.append(Control(id: nil, name: "Cranial depth", range: StudioCranialDepth.range,
                                    weight: depth.millimeters))
        }
        baseCount = controls.count
        if (study || depth != nil) && !photoKeys.isEmpty {
            controls += photoKeys.map { Control(id: $0.id, name: $0.name, range: $0.range, weight: $0.weight) }
            page = .photos
        }
        keys = controls
        values = controls.map(\.weight)
    }

    var view: View {
        View(camera: camera, frame: frame, weights: comparing ? keys.map(\.weight) : values,
             appearance: comparing ? initialAppearance : appearance, skin: comparing ? initialSkin : skin,
             skinLightMode: comparing ? initialSkinLightMode : skinLightMode,
             eyes: comparing ? initialEyes : eyes,
             proportions: comparing ? initialProportions : proportions,
             complexion: comparing ? initialComplexion : complexion,
             acting: comparing ? PortraitActing() : acting,
             fittedHair: comparing ? initialHair : fittedHair, breeze: comparing ? 0 : breeze,
             refined: refined, quick: refined ? .scene : quick, finish: refined ? finish : nil,
             fullSize: refined && fullSize, fitRevision: comparing ? 0 : fitRevision,
             angles: threeViews ? angleCameras : [], hideHair: hideHair, clay: clay, lighting: lighting, orbit: orbit, poses: comparing ? [:] : stagedPoses)
    }
    var changed: Bool {
        fittedHair != initialHair || breeze != 0 || acting != PortraitActing() ||
        proportions != initialProportions || complexion != initialComplexion || eyes != initialEyes ||
        skin != initialSkin || skinLightMode != initialSkinLightMode || !stagedPoses.isEmpty || appearance != initialAppearance ||
        staged != nil || values != keys.map(\.weight)
    }
    var stale: Bool { editor?.history.request != request || editor?.hasActivePreview != false }
    var ready: Bool { numberIndex == nil && !loading && !pendingPhotos && !stale && !comparing && changed && displayed == view && problem == nil }

    var numberIndex: Int?
    var numberText = ""
    private var initialNumberText = ""

    func enterNumber(_ index: Int) {
        guard keys.indices.contains(index), !comparing, !loading, !stale, !locked.contains(index) else { return }
        let displayed = values[index] * (keys[index].id == nil ? 1 : 100)
        numberText = displayed.formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
        initialNumberText = numberText
        numberIndex = index
    }

    // Percent for blend weights, millimeters for depth. Never let a partial
    // input update the scene, or clip an out-of-range number to the endpoint.
    var parsedNumber: Double? {
        guard let i = numberIndex, keys.indices.contains(i), !comparing, !loading, !stale, !locked.contains(i) else { return nil }
        let raw = numberText.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw == initialNumberText { return values[i] }
        let normalized = raw.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        let unsigned = keys[i].range.lowerBound < 0 && normalized.hasPrefix("-") ? normalized.dropFirst() : normalized[...]
        guard !unsigned.isEmpty, unsigned.allSatisfy({ $0.isNumber || $0 == "." }),
              let shown = Double(normalized), shown.isFinite else { return nil }
        let value = keys[i].id == nil ? shown : shown / 100
        guard keys[i].range.contains(value) else { return nil }
        return value
    }

    func acceptNumber(_ index: Int) {
        guard numberIndex == index, let amount = parsedNumber else { return }
        numberIndex = nil
        set(index, amount)
    }

    func set(_ index: Int, _ value: Double) {
        guard !comparing, !stale, !loading, values.indices.contains(index), !locked.contains(index),
              keys[index].range.contains(value), values[index] != value else { return }
        refined = false
        problem = nil
        if numberIndex == index { numberIndex = nil }
        values[index] = value
    }

    func reset() {
        numberIndex = nil
        let indices = photoPage ? Array(photoIndices) : sculptIndices
        for i in indices { set(i, keys[i].weight) }
    }

    private func command(_ sample: View) -> DocumentCommand {
        let weights = sample.weights
        var changes: [DocumentCommand] = [.requireRevision(documentID: original.documentID, revision: original.revision)]
        if let material = sample.skin, material != initialSkin {
            changes.append(.updateMaterial(material: material))
        }
        if let eyes = sample.eyes, let initialEyes {
            for (new, old) in zip(eyes.materials, initialEyes.materials) where new != old {
                changes.append(.updateMaterial(material: new))
            }
        }
        let importing = sample.fitRevision != 0
        if importing, var fit = staged, let body = original.objects[person]?.kind.meshData {
            for i in fit.indices { fit[i].weight = weights[baseCount + i] }
            changes.append(StudioPhotoFit.command(fit, for: person, existing: body.shapeKeys))
        }
        for i in keys.indices where keys[i].weight != weights[i] && (!importing || i < baseCount) {
            if let key = keys[i].id {
                changes.append(.setShapeKeyWeight(objectID: person, shapeKeyID: key, weight: weights[i]))
            }
        }
        return .batch(commands: changes, label: "Edit portrait of \(name)")
    }

    func preview(_ sample: View) async {
        guard sample == view else { return }
        problem = nil
        if displayed == sample { return }
        if let index = reviews.firstIndex(where: { $0.matches(sample) }) {
            let hit = reviews.remove(at: index)
            show(hit.frames, command: hit.command, for: sample)
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(120))
            try Task.checkCancellation()
            let edit: DocumentCommand
            if let hit = reviews.first(where: { $0.sample.sameEdit(as: sample) }) {
                edit = hit.command
            } else {
                edit = try await prepare(sample)
            }
            try Task.checkCancellation()
            let result = try await painter.draw(original, person: person, command: edit, sample: sample)
            try Task.checkCancellation()
            guard view == sample else { return }
            show(result, command: edit, for: sample)
        } catch {
            if !Task.isCancelled && view == sample { problem = error.localizedDescription }
        }
    }

    private func prepare(_ sample: View) async throws -> DocumentCommand {
        var edit = command(sample)
        if sample.appearance != initialAppearance {
            let look = try await painter.appearance(original, person: person, target: sample.appearance)
            edit = .batch(commands: [edit, look], label: "Edit portrait of \(name)")
        }
        if let depth, sample.weights[baseCount - 1] != depth.millimeters {
            let target = sample.weights[baseCount - 1]
            let change = try await painter.reshape(original, depth: depth, target: target)
            edit = .batch(commands: [edit, change], label: "Edit portrait of \(name)")
        }
        if sample.proportions != initialProportions || sample.complexion != initialComplexion {
            edit = try await painter.customize(original, person: person, command: edit,
                proportions: sample.proportions == initialProportions ? nil : sample.proportions,
                complexion: sample.complexion == initialComplexion ? nil : sample.complexion)
        }
        if let mode = sample.skinLightMode, mode != initialSkinLightMode {
            edit = try await painter.relight(original, person: person, command: edit, mode: mode)
        }
        if sample.fittedHair != initialHair || sample.breeze != 0 {
            guard sample.breeze == 0 || sample.acting == PortraitActing() else {
                throw PolyCoreError.invalidOperation("Apply the acting take first, then add a breeze to that take.")
            }
            edit = try await painter.style(original, person: person, command: edit,
                                           hair: sample.fittedHair == initialHair ? nil : sample.fittedHair,
                                           breeze: sample.breeze)
        }
        if sample.acting != PortraitActing() {
            edit = try await painter.perform(original, person: person, command: edit, acting: sample.acting)
        }
        if !sample.poses.isEmpty {
            edit = try await painter.keyPoses(original, person: person, command: edit, sample: sample)
        }
        return edit
    }

    private func show(_ result: [ObjectID: Preview], command: DocumentCommand, for sample: View) {
        reviews.insert(Review(sample: sample, frames: result, command: command), at: 0)
        // Material textures, full refits and reshaped hair can dwarf their previews.
        // Retain at most two distinct commands that can own those payloads.
        var expensive: [View] = []
        var count = 0
        for (i, entry) in reviews.enumerated() {
            let state = entry.sample
            count += entry.frames.count
            if state.fittedHair != initialHair || state.breeze != 0 || state.skinLightMode != initialSkinLightMode ||
                state.acting != PortraitActing() || state.proportions != initialProportions || state.complexion != initialComplexion ||
                state.fitRevision != 0 || state.appearance != initialAppearance ||
                (depth != nil && state.weights[baseCount - 1] != keys[baseCount - 1].weight) {
                if !expensive.contains(where: { $0.sameEdit(as: state) }) { expensive.append(state) }
            }
            if count > 12 || expensive.count > 2 {
                reviews.removeSubrange(i...)
                break
            }
        }
        reviewed = command
        frames = result
        displayed = sample
    }

    var offersBody: Bool {
        guard let data = original.objects[person]?.kind.meshData else { return false }
        return data.skinBinding == nil && !StudioPortraitFoundation.studyControls(in: data.shapeKeys).isEmpty
    }
    private(set) var attachingBody = false
    var canAttachBody: Bool {
        offersBody && !attachingBody && !changed && !pendingPhotos && !stale &&
        !loading && !comparing && numberIndex == nil
    }

    func addBody() async -> Bool {
        guard canAttachBody, let editor, editor.personMayEdit() else { return false }
        attachingBody = true
        defer { attachingBody = false }
        do {
            let task = Task.detached(priority: .userInitiated) { [original, person] in
                try StudioCharacter.makePortraitBody(person, in: original).command
            }
            let command = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            try Task.checkCancellation()
            guard !stale, !changed, editor.personMayEdit(), editor.commit(command) else {
                throw PolyCoreError.invalidOperation("The scene changed. Reopen the portrait before adding a body.")
            }
            editor.references.deselect()
            if editor.shadingMode == .solid { editor.shadingMode = .materialPreview; editor.reevaluateScene() }
            editor.frameSelection()
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }

    @discardableResult func apply() -> Bool {
        guard ready, let editor, let reviewed, editor.commit(reviewed) else {
            problem = "The portrait could not be applied. Check the scene and reopen the portrait."
            return false
        }
        return true
    }
}

private actor StudioPortraitPainter {
    private let evaluator = SceneEvaluator()
    private var raster: OffscreenRenderer?
    private var tracer: MetalPathTracer?

    func appearance(_ base: DocumentSnapshot, person: ObjectID, target: StudioPortraitAppearance) throws -> DocumentCommand {
        try target.edit(in: base, person: person)
    }

    func reshape(_ base: DocumentSnapshot, depth: StudioCranialDepth, target: Double) throws -> DocumentCommand {
        try depth.edit(in: base, to: target)
    }

    func style(_ base: DocumentSnapshot, person: ObjectID, command: DocumentCommand,
               hair: PortraitHair?, breeze: Double) throws -> DocumentCommand {
        var edits = [command]
        if let hair { edits.append(try hair.command(in: base, portrait: person)) }
        if breeze != 0 {
            let staged = try DocumentReducer.apply(command: .batch(commands: edits, label: "Style hair"),
                to: base, selection: .init(), nextRevision: base.revision).get().snapshot
            try Task.checkCancellation()
            edits.append(try PortraitBreeze.command(in: staged, portrait: person, strength: breeze).command)
        }
        return .batch(commands: edits, label: "Style portrait hair")
    }

    func perform(_ base: DocumentSnapshot, person: ObjectID, command: DocumentCommand,
                 acting: PortraitActing) throws -> DocumentCommand {
        // Breathing must follow the proportions and clothing in the reviewed pose.
        let scene = try DocumentReducer.apply(command: command, to: base, selection: .init(),
                                              nextRevision: base.revision).get().snapshot
        try Task.checkCancellation()
        let take = try acting.command(in: scene, portrait: person)
        return .batch(commands: [command, take.command], label: "Create portrait performance")
    }

    func relight(_ base: DocumentSnapshot, person: ObjectID, command: DocumentCommand,
                 mode: PortraitSkinLight.Mode) throws -> DocumentCommand {
        // Apply the binding to the reviewed material so concurrent skin tone,
        // age and finish adjustments all survive the texture change.
        let scene = try DocumentReducer.apply(command: command, to: base, selection: .init(),
                                              nextRevision: base.revision).get().snapshot
        try Task.checkCancellation()
        guard let light = PortraitSkinLight(in: scene, portrait: person) else {
            throw PolyCoreError.invalidOperation("Restore the original Head II skin maps before relighting.")
        }
        let edit = try light.command(in: scene, portrait: person, mode: mode)
        return .batch(commands: [command, edit], label: "Customize portrait lighting")
    }

    func customize(_ base: DocumentSnapshot, person: ObjectID, command: DocumentCommand,
                   proportions: PortraitProportions?, complexion: PortraitComplexion?) throws -> DocumentCommand {
        var edits = [command]
        if let proportions { edits.append(try proportions.command(in: base, portrait: person)) }
        if let complexion {
            // Combine with the reviewed material, including the skin finish sliders.
            let staged = try DocumentReducer.apply(command: command, to: base, selection: .init(),
                                                   nextRevision: base.revision).get().snapshot
            try Task.checkCancellation()
            edits.append(try complexion.command(in: staged, portrait: person))
        }
        return .batch(commands: edits, label: "Customize portrait")
    }

    func keyPoses(_ base: DocumentSnapshot, person: ObjectID, command: DocumentCommand,
                  sample: StudioScenePortrait.View) throws -> DocumentCommand {
        // Skin, hair and expression controls share the animation collection.
        // Start with all earlier staged edits, then compose the keys in time order.
        var scene = try DocumentReducer.apply(command: command, to: base, selection: .init(),
                                              nextRevision: base.revision).get().snapshot
        guard let clip = scene.shownClip else { throw PolyCoreError.invalidOperation("Choose a clip first.") }
        for frame in sample.poses.keys.sorted() {
            try Task.checkCancellation()
            guard let edits = sample.poses[frame] else { continue }
            for id in edits.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
                guard let value = edits[id] else { continue }
                let change = try scene.movingFaceControl(id, of: person, to: value,
                    key: (clip.id, clip.tick(atFrame: frame)), keyOnly: true)
                guard case .setPropertyAnimation(let animation) = change else {
                    throw PolyCoreError.invalidOperation("Could not stage this expression.")
                }
                scene.propertyAnimation = animation
            }
        }
        return .batch(commands: [command, .setPropertyAnimation(scene.propertyAnimation)], label: "Edit portrait and expression")
    }

    func draw(_ base: DocumentSnapshot, person: ObjectID, command: DocumentCommand, sample: StudioScenePortrait.View) throws -> [ObjectID: StudioScenePortrait.Preview] {
        try Task.checkCancellation()
        var scene = try DocumentReducer.apply(command: command, to: base, selection: .init(),
                                              nextRevision: base.revision).get().snapshot
        scene = try StudioCranialDepth.inspection(in: scene, person: person, hideHair: sample.hideHair, clay: sample.clay)
        if sample.quick != .scene {
            scene = try StudioPortraitFilm.preview(in: scene, portrait: person)
        }
        if let light = sample.lighting, let take = scene.shownClip {
            scene = try light.preview(in: scene, clipID: take.id)
        }
        if let orbit = sample.orbit, let clip = scene.shownClip {
            scene = try orbit.preview(in: scene, camera: sample.camera, clipID: clip.id)
        }
        var images: [ObjectID: StudioScenePortrait.Preview] = [:]
        // Apply the staged commands once. Evaluate the individual cameras so camera-dependent
        // modifiers and animated transforms see the right view, even in the small previews.
        for camera in [sample.camera] + sample.angles.filter({ $0 != sample.camera }) {
            try Task.checkCancellation()
            scene.renderSettings.activeCameraID = camera
            var angle = sample.focusing(camera)
            angle.refined = sample.refined && camera == sample.camera
            images[camera] = try render(scene, angle, person: person)
        }
        return images
    }

    /// Choose a landmark on the calibrated rest mesh, then project that same
    /// vertex from the *evaluated* mesh. A cropped or replaced vertex has no pin.
    private func projectPins(_ scene: DocumentSnapshot, person: ObjectID,
                             packet: RenderPacket) -> [StudioScenePortrait.SurfacePin] {
        guard let body = scene.objects[person]?.kind.meshData, let rest = scene.meshes[body.meshID],
              let part = packet.instances.first(where: { $0.objectID == person && $0.renderVisible }),
              let posed = packet.meshes[part.contentKey]?.meshHandle else { return [] }
        let keys = body.shapeKeys
        typealias V = SIMD3<Double>
        let targets: [(String, V)] = [
            ("Jaw contour", [0, 22, 85]), ("Nose projection", [0, 84, 106]),
            ("Lip projection", [0, 54, 96]), ("Cheek contour", [32, 90, 88]),
            ("Iris scale", [32, 119, 88]), ("Orbital support", [31, 136, 86])
        ]
        let cam = packet.activeCamera
        let source = rest.vertices, output = posed.vertices
        var result: [StudioScenePortrait.SurfacePin] = []
        for (name, target) in targets {
            guard let shape = keys.first(where: { $0.name == name }) else { continue }
            var candidates: [(StudioScenePortrait.SurfacePin, Double)] = []
            for side in target.x == 0 ? [0] : [-1, 1] {
                let anchor = V(target.x * Double(side), target.y, target.z) / 1000 + V(0, 1.4792, 0)
                var radius = 0.012 * 0.012
                var best: Int?
                for j in source.indices {
                    let p = V(pgVec3d: source[j].position)
                    let d = simd_distance_squared(p, anchor)
                    if d < radius, shape.vertexDeltas[source[j].id] != nil { radius = d; best = j }
                }
                guard let best else { continue }
                let vertex = source[best].id
                let index = output.indices.contains(best) && output[best].id == vertex
                    ? best : output.firstIndex(where: { $0.id == vertex })
                guard let index else { continue }
                let point = part.worldMatrix.transformPoint(V(pgVec3d: output[index].position))
                guard let uv = CameraMath.project(worldPoint: point, viewProjection: cam.viewProjMatrix, viewportSize: [1,1]),
                      (0...1).contains(uv.z) else { continue }
                candidates.append((.init(name: name, side: side, x: uv.x, y: uv.y), simd_dot(point - cam.position, cam.forward)))
            }
            // Omit the far-side twin when the head turns away.
            guard let nearest = candidates.map({ $0.1 }).min() else { continue }
            for (item, depth) in candidates where depth - nearest < 0.025
                && (0.025...0.975).contains(item.x) && (0.025...0.975).contains(item.y) {
                result.append(item)
            }
        }
        return result
    }

    private func render(_ scene: DocumentSnapshot, _ sample: StudioScenePortrait.View,
                        person: ObjectID) throws -> StudioScenePortrait.Preview {
        let packet = evaluator.evaluate(snapshot: scene, clipID: scene.shownClip?.id,
                                        frame: sample.frame, quality: .full,
                                        cameraObjectID: sample.camera, aspectRatio: 0.8)
        try Task.checkCancellation()
        guard !packet.hasBlockingErrors, packet.activeCamera.objectID == sample.camera else {
            throw PolyCoreError.invalidOperation("Could not evaluate this portrait view.")
        }
        let bytes: Data
        if sample.refined || sample.quick == .traced {
            guard let device = MTLCreateSystemDefaultDevice() else { throw PolyMetalError.noMetalDevice }
            let artist = try tracer ?? MetalPathTracer(device: device)
            tracer = artist
            let width = sample.fullSize ? 1024 : 640, height = sample.fullSize ? 1280 : 800
            let settings = PathTracerSettings(samplesPerPixel: 32, maxBounces: 3, enableDenoiser: true)
            if sample.quick == .traced {
                bytes = try artist.renderFrame(packet: packet, width: StudioPortraitFilm.width,
                    height: StudioPortraitFilm.height, settings: StudioPortraitFilm.traceSettings,
                    isCancelled: { Task.isCancelled }).pngData
            } else if let finish = sample.finish {
                bytes = try artist.renderPortrait(packet: packet, width: width, height: height, settings: settings,
                                                  finish: finish, isCancelled: { Task.isCancelled }).pngData
            } else {
                bytes = try artist.renderFrame(packet: packet, width: width, height: height, settings: settings,
                                               isCancelled: { Task.isCancelled }).pngData
            }
        } else {
            let artist = try raster ?? OffscreenRenderer()
            raster = artist
            bytes = try artist.renderFrame(packet: packet,
                settings: RenderSettings(width: StudioPortraitFilm.width, height: StudioPortraitFilm.height, samplesPerPixel: 4)).pngData
        }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PolyCoreError.invalidOperation("Could not read the portrait preview.")
        }
        var pose: [UUID: SIMD2<Double>] = [:]
        for control in scene.objects[person]?.kind.meshData?.faceControls ?? [] {
            pose[control.id] = packet.evaluatedPose.value(of: control, on: person)
        }
        return .init(image: image, pins: projectPins(scene, person: person, packet: packet), pose: pose)
    }
}
