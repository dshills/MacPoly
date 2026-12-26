#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyMetal
import PolyStorage
import SwiftUI
import simd

/// Files dragged over the canvas, on a pasteboard of their own.
@MainActor
final class SnapshotDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingLocation: NSPoint
    let draggingDestinationWindow: NSWindow?
    convenience init(_ files: [URL], at place: NSPoint, in window: NSWindow) { self.init(items: files as [NSURL], at: place, in: window) }
    init(items: [any NSPasteboardWriting], at place: NSPoint, in window: NSWindow) {
        draggingLocation = place
        draggingDestinationWindow = window
        super.init()
        draggingPasteboard.writeObjects(items)
    }
    let draggingSourceOperationMask = NSDragOperation.copy
    var draggedImageLocation: NSPoint { draggingLocation }
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    func resetSpringLoading() {}
}

/// Interface pictures of reference pictures and drops. "reference-check" also drives the real canvas, sheets and drop code
/// with made-up events, so it needs no pointer, focus or visible window. A failed check ends the run with an error.
@MainActor
extension InterfacePicture {
    struct CheckFailure: Error, CustomStringConvertible { let description: String }

    static func check(_ condition: Bool, _ what: String) throws {
        guard condition else { throw CheckFailure(description: "Check failed: \(what)") }
    }

    static func drawing(_ name: String, width: CGFloat = 800, height: CGFloat = 500) throws -> URL {
        let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.08, green: 0.24, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.25))
        for i in stride(from: 0, through: width, by: 50) { context.strokeLineSegments(between: [CGPoint(x: i, y: 0), CGPoint(x: i, y: height)]) }
        for i in stride(from: 0, through: height, by: 50) { context.strokeLineSegments(between: [CGPoint(x: 0, y: i), CGPoint(x: width, y: i)]) }
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.setLineWidth(5)
        context.stroke(CGRect(x: 100, y: 100, width: 600, height: 200))
        context.strokeLineSegments(between: [CGPoint(x: 220, y: 300), CGPoint(x: 300, y: 420), CGPoint(x: 300, y: 420), CGPoint(x: 540, y: 420),
                                             CGPoint(x: 540, y: 420), CGPoint(x: 620, y: 300)])
        for x in [220.0, 580] { context.strokeEllipse(in: CGRect(x: x - 55, y: 45, width: 110, height: 110)) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacPolyReferenceSnapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    static func canvas(_ controller: StudioWindowController) throws -> ViewportMTKView {
        func find(_ view: NSView) -> ViewportMTKView? { (view as? ViewportMTKView) ?? view.subviews.lazy.compactMap(find).first }
        guard let view = controller.window?.contentView.flatMap(find) else { throw CheckFailure(description: "No canvas") }
        return view
    }

    /// The canvas and the window position over a point in the scene, once the canvas shows the current scene.
    static func aim(_ point: SIMD3<Double>, _ controller: StudioWindowController) async throws -> (ViewportMTKView, NSPoint) {
        let view = try canvas(controller), state = controller.macPolyDocument.editorState
        try await Task.sleep(for: .milliseconds(150))
        view.renderer.treatCurrentFrameAsDisplayed()
        guard let camera = state.currentPacket?.activeCamera else { throw CheckFailure(description: "No camera") }
        let clip = camera.viewProjMatrix * SIMD4(point, 1)
        let local = NSPoint(x: (clip.x / clip.w + 1) / 2 * view.bounds.width, y: (1 - clip.y / clip.w) / 2 * view.bounds.height)
        return (view, view.convert(local, to: nil))
    }

    static func click(_ point: SIMD3<Double>, _ controller: StudioWindowController) async throws {
        let (view, place) = try await aim(point, controller)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: 0,
                                                 windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: 1) else { throw CheckFailure(description: "No event") }
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    private static func add(_ names: [String], to controller: StudioWindowController) async throws -> DocumentEditorState {
        let state = controller.macPolyDocument.editorState
        await state.references.add(try names.map { try drawing($0) }, in: state)?.value
        return state
    }

    private static func showcase(_ name: String, _ appearance: StudioAppearance, size: NSSize = NSSize(width: 1728, height: 1080), settle: Int = 1500,
                                 _ more: @escaping @MainActor (StudioWindowController, DocumentEditorState) async throws -> Void) -> InterfacePicture {
        InterfacePicture(name, size: size, appearance: appearance, settle: settle) { controller in
            controller.macPolyDocument.editorState.alignCamera(to: .front)
            let state = try await add(["Side view.png"], to: controller)
            state.frameSelection()
            try await more(controller, state)
        }
    }

    static var references: [InterfacePicture] { [
        showcase("reference", .dark) { _, _ in },
        showcase("reference-light", .light, size: NSSize(width: 1280, height: 900)) { controller, state in
            _ = try await add(["Front view.png", "Top view.png"], to: controller)
            guard let id = state.references.selected(in: state)?.id else { return }
            state.references.edit(id, in: state) { $0.isLocked = true }
        },
        showcase("reference-marking", .dark) { controller, state in
            guard let picture = state.references.selected(in: state) else { return }
            state.references.startMarking(in: state)
            try await Task.sleep(for: .milliseconds(300))
            for point in [SIMD2(0.125, 0.8), SIMD2(0.875, 0.8)] { try await click(picture.worldPoint(point), controller) }
        },
        showcase("reference-drop", .light, settle: 4000) { controller, state in
            guard let id = state.snapshot.objects.first(where: { $0.value.kind.meshData != nil })?.key else { return }
            controller.receiveDrop([try drawing("Side view.png")], on: DropTarget(objectID: id, slot: 0))
        },
        showcase("reference-drop-dark", .dark, settle: 3000) { controller, state in
            guard let id = state.snapshot.objects.first(where: { $0.value.kind.meshData != nil })?.key else { return }
            controller.receiveDrop([try drawing("Side view.png")], on: DropTarget(objectID: id, slot: 0))
        },
        showcase("reference-dragging", .dark) { controller, _ in controller.chrome.isDropTarget = true },
        InterfacePicture("reference-check", settle: 1200) { controller in try await runChecks(controller) }
    ] + figureChecks + veyraChecks }

    /// Explicit opt-in only. A local generation may occupy the GPU for a minute.
    private static var veyraChecks: [InterfacePicture] {
        let env = ProcessInfo.processInfo.environment
        guard env["MACPOLY_VEYRA_OUTPUT_ROOT"] != nil else { return [] }
        if env["MACPOLY_SNAPSHOT_ONLY"] == "figure-veyra-stop" {
            return [InterfacePicture("figure-veyra-stop", size: NSSize(width: 1360, height: 900), settle: 500) { controller in
                let editor = controller.macPolyDocument.editorState
                let before = editor.snapshot
                let session = FigureReferenceSession(source: .veyra)
                guard let draft = session.draft else { throw CheckFailure(description: "Missing draft.") }
                draft.useAlice()
                let model = draft.model
                draft.model = nil
                await session.generate()
                try check(session.error != nil && draft.folder == nil, "Missing model launched a job.")
                draft.model = model
                editor.figureReference = session
                let job = Task { await session.generate() }
                for _ in 0..<100 {
                    if draft.running || draft.folder != nil { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                try check(draft.running && draft.folder != nil, session.error ?? "Veyra did not start.")
                draft.cancel()
                job.cancel()
                await job.value
                try check(session.fit == nil && session.error == nil && !draft.running, "Stop left a draft running.")
                editor.figureReference = nil
                try check(editor.snapshot.semanticHash() == before.semanticHash(), "Stop edited the scene.")
                print("VEYRA missing model and stop verified")
            }]
        }
        guard env["MACPOLY_SNAPSHOT_ONLY"] == "figure-veyra-check" else { return [] }
        return [InterfacePicture("figure-veyra-check", size: NSSize(width: 1360, height: 900), settle: 500) { controller in
            let editor = controller.macPolyDocument.editorState
            let before = editor.snapshot
            let session = FigureReferenceSession(source: .veyra)
            guard let draft = session.draft else { throw CheckFailure(description: "Missing draft.") }
            draft.useAlice()
            try check(draft.isAlice, "No Alice prompt in this build.")
            let seed = draft.seed
            draft.seed = "-1"
            try check(draft.problem != nil, "Invalid seed accepted.")
            draft.seed = seed
            editor.figureReference = session
            @MainActor func save(_ name: String) async throws {
                try await Task.sleep(for: .milliseconds(650))
                guard let sheet = controller.window?.attachedSheet else { throw CheckFailure(description: "Missing Veyra sheet.") }
                try InterfaceSnapshots.save(sheet, as: name)
            }
            try await save("Prompt")
            let start = ContinuousClock.now
            await session.generate()
            try check(session.fit != nil && session.look.carries, session.error ?? "The picture did not produce an Alice rig.")
            print("VEYRA through fit", start.duration(to: .now))
            @MainActor func settle() async throws {
                for _ in 0..<1200 {
                    if session.error != nil || session.showing == session.look { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try check(session.preview != nil && session.showing == session.look, session.error ?? "Preview did not settle.")
            }
            try await settle()
            print("VEYRA through preview", start.duration(to: .now))
            try await save("Fit")
            let still = session.preview
            session.look.pose = .walk
            try await settle()
            try check(session.preview !== still, "Walk repeated the still.")
            try await save("Motion")
            try check(editor.snapshot.revision == before.revision, "Preview modified the project.")
            await session.add(to: editor)
            editor.stopPlayback()
            let result = editor.committedSnapshot
            try check(editor.figureReference == nil && result.referencePictures.count == before.referencePictures.count + 1,
                      session.error ?? "Lost source image.")
            let active = result.renderSettings.activeClipID.flatMap { result.clips[$0]?.name }
            try check(result.clips.count == before.clips.count + 8 && active?.hasSuffix(" Carry Walk") == true, "Missing motion.")
            guard let folder = draft.folder else { throw CheckFailure(description: "Missing generation folder.") }
            let url = folder.appending(path: "Alice.macpoly")
            _ = try PackageWriter().write(snapshot: result, to: url)
            let loaded = try PackageReader().read(at: url, recoveryAvailable: false).snapshot
            try check(loaded.semanticHash() == result.semanticHash(), "Reopening changed the rig.")
            editor.performUndo()
            try await Task.sleep(for: .milliseconds(500))
            try check(editor.snapshot.semanticHash() == before.semanticHash(), "Undo left part of the character behind.")
            print("VEYRA generation, pose, save, reopen, undo", start.duration(to: .now))
        }]
    }


    /// Opt in with a local standing figure. No user image ships with the checks.
    private static var figureChecks: [InterfacePicture] {
        guard let file = ProcessInfo.processInfo.environment["MACPOLY_FIGURE_REFERENCE"] else { return [] }
        return ["figure-picture", "figure-walk", "figure-alice", "figure-alice-walk", "figure-alice-face", "figure-alice-expression", "figure-alice-sample", "figure-alice-check", "figure-match", "figure-match-check", "figure-match-hands", "figure-match-hands-check", "figure-match-storybook", "figure-match-storybook-check", "figure-match-storybook-face", "figure-match-storybook-face-check", "figure-palette", "figure-palette-natural", "figure-picture-check"].map { name in
            InterfacePicture(name, size: NSSize(width: 1360, height: 900), settle: 700) { controller in
                let editor = controller.macPolyDocument.editorState
                let session = FigureReferenceSession(source: .file(URL(fileURLWithPath: file)))
                let before = editor.snapshot
                let start = ContinuousClock.now
                editor.figureReference = session
                for _ in 0..<600 {
                    if session.error != nil || (session.preview != nil && session.showing == session.look) { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try check(session.preview != nil, session.error ?? "The native character preview never appeared.")
                try check(editor.snapshot.revision == before.revision, "Preview edited the project.")
                print("FIGURE initial", start.duration(to: .now))
                let change = ContinuousClock.now
                if name.hasPrefix("figure-alice") {
                    @MainActor func settle() async throws {
                        for _ in 0..<900 {
                            if session.error != nil || session.showing == session.look { break }
                            try await Task.sleep(for: .milliseconds(100))
                        }
                        try check(session.showing == session.look, session.error ?? "Alice preview did not settle.")
                    }
                    let original = session.look
                    session.toggleAlice()
                    try await settle()
                    print("FIGURE Alice", change.duration(to: .now))
                    try check(session.look.carries && session.look.head == 0.124 && session.look.legs == 0.60 &&
                              session.look.colors[.skin] == original.colors[.skin], "Missing Alice proportions or changed complexion.")
                    try check(editor.snapshot.revision == before.revision, "Trying Alice edited the document.")
                    try check(session.look.preset == .atelier && session.look.expression == .smirk, "Missing Alice face.")
                    if name == "figure-alice-walk" {
                        session.look.pose = .walk
                        session.look.step = 7
                        try await settle()
                    }
                    if ["figure-alice-face", "figure-alice-sample", "figure-alice-expression"].contains(name) {
                        session.look.portrait = true
                        if name == "figure-alice-expression" {
                            session.look.expression = .fierce
                            session.look.intensity = 0.8
                        }
                        try await settle()
                        if name == "figure-alice-sample" { session.picking = .lips }
                    }
                    if !name.hasSuffix("-check") {
                        guard let sheet = controller.window?.attachedSheet else { throw CheckFailure(description: "Missing Alice sheet.") }
                        InterfaceSnapshots.subject = sheet
                        return
                    }
                    let carried = session.preview
                    session.look.mallet = false
                    try await settle()
                    try check(session.preview !== carried, "Removing the mallet left the carry preview on screen.")
                    session.look.mallet = true
                    try await settle()
                    try check(session.preview === carried, "The carry pose was not cached.")
                    session.toggleAlice()
                    try check(session.look == original, "Restore lost the previous look.")
                    session.look.skirt = .storybook
                    session.look.bareLegs = false
                    session.toggleAlice()
                    session.look.skirt = nil
                    await Task.yield()
                    session.toggleAlice()
                    try await Task.sleep(for: .milliseconds(50))
                    try check(session.look.skirt == .storybook && !session.look.bareLegs, "Restore changed the leg setting.")
                    session.toggleAlice()
                    session.look.pose = .walk
                    let walk = ContinuousClock.now
                    try await settle()
                    print("FIGURE Alice walk", walk.duration(to: .now))
                    guard let still = carried?.dataProvider?.data, let step = session.preview?.dataProvider?.data else {
                        throw CheckFailure(description: "No carry walk preview.")
                    }
                    try check(!CFEqual(still, step), "The walk repeated the still.")
                    let tint = ContinuousClock.now
                    let old = session.look
                    session.picking = .lips
                    session.pickColor(at: [-0.1, 0])
                    try check(session.look == old && session.picking == .lips, "Outside the image should change nothing.")
                    guard let nose = session.fit?.marks[.nose], let color = session.fit?.color(at: nose) else {
                        throw CheckFailure(description: "Missing sample from the face.")
                    }
                    session.pickColor(at: nose)
                    try await settle()
                    try check(session.look.colors[.lips] == color && session.picking == nil, "Sample did not reach the chosen swatch.")
                    try check(editor.snapshot.revision == before.revision, "Sampling edited the document.")
                    print("FIGURE eyedropper", tint.duration(to: .now))
                    session.look = old
                    session.look.portrait = true
                    try await settle()
                    guard let smirk = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing portrait.") }
                    let expression = ContinuousClock.now
                    session.look.expression = .fierce
                    try await settle()
                    print("FIGURE change expression", expression.duration(to: .now))
                    guard let fierce = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing Fierce.") }
                    try check(!CFEqual(fierce, smirk), "Expression did not change the walk portrait.")
                    let adjust = ContinuousClock.now
                    session.look.intensity = 0.8
                    try await settle()
                    print("FIGURE adjust strength", adjust.duration(to: .now))
                    guard let stronger = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing stronger expression.") }
                    try check(!CFEqual(fierce, stronger), "Strength had no effect.")
                    try check(editor.snapshot.revision == before.revision, "Changing expression edited the document.")
                    session.look.portrait = false
                    try await settle()
                    let add = ContinuousClock.now
                    await session.add(to: editor)
                    editor.stopPlayback()
                    print("FIGURE Alice inserted", add.duration(to: .now))
                    try check(editor.figureReference == nil, session.error ?? "Alice insert failed.")
                    let result = editor.snapshot
                    let figure = result.objects.values.first { $0.figure?.face == FaceShape.Preset.atelier.face }
                    try check(figure?.figure?.head == 0.124 && figure?.figure?.legs == 0.60, "Inserted proportions differed from preview.")
                    let sliders = figure?.kind.meshData?.faceControls
                    try check(sliders?.first { $0.name == "Fierce" }?.value.y == 0.8, "Inserted expression differed from preview.")
                    try check(sliders?.first { $0.name == "Smirk" }?.value == .zero, "The old expression was still active.")
                    try check(result.objects.values.contains { $0.name.hasSuffix(" Mallet") }, "Missing editable mallet.")
                    try check(result.clips.count == before.clips.count + 8, "Missing picture pose or moves.")
                    let active = result.renderSettings.activeClipID.flatMap { result.clips[$0]?.name }
                    try check(active?.hasSuffix(" Carry Walk") == true, "Carry Walk was not selected.")
                    try await Task.sleep(for: .milliseconds(500))
                    editor.performUndo()
                    try await Task.sleep(for: .milliseconds(500))
                    try check(editor.snapshot.semanticHash() == before.semanticHash(), "Undo left part of Alice behind.")
                    return
                }
                if name == "figure-palette-natural" { session.look.preset = nil }
                let story = name.hasPrefix("figure-match-storybook")
                let portrait = name.hasPrefix("figure-match-storybook-face")
                session.look.hair = portrait ? .ribbonBraids : .twinBraids
                session.look.bareLegs = true
                session.look.skirt = story ? .storybook : .cardSkirt
                for _ in 0..<600 {
                    if session.error != nil || session.showing == session.look { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try check(session.showing == session.look, session.error ?? "Changing the hair failed.")
                print("FIGURE updated", change.duration(to: .now))
                let match = name.hasPrefix("figure-match")
                @MainActor func waitForImage() async throws {
                    for _ in 0..<900 {
                        if session.error != nil || session.showing == session.look { break }
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    try check(session.showing == session.look, session.error ?? "The preview stopped updating.")
                }
                let standing = session.preview
                if match {
                    try check(session.fit?.pose != nil, "Both arms must be clear for this check.")
                    let startPose = ContinuousClock.now
                    session.look.pose = .picture
                    try await waitForImage()
                    print("FIGURE matched", startPose.duration(to: .now))
                    guard let old = standing?.dataProvider?.data, let posed = session.preview?.dataProvider?.data else {
                        throw CheckFailure(description: "Could not read both poses.")
                    }
                    try check(!CFEqual(old, posed), "Picture pose kept the standing image.")
                    session.look.pose = .stand
                    try await waitForImage()
                    try check(session.preview === standing, "Matching lost the standing pose.")
                    session.look.pose = .picture
                    try await waitForImage()
                    guard let again = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing cached pose.") }
                    try check(CFEqual(posed, again), "Switching poses lost the picture match.")
                    let tweak = ContinuousClock.now
                    guard let wrist = session.fit?.marks[.leftWrist] else { throw CheckFailure(description: "Missing wrist.") }
                    session.move(.leftWrist, to: [-1, 0])
                    try check(session.look.corrections.isEmpty, "Accepted a point outside the image.")
                    // Nudge the wrist toward the middle of the body.
                    session.move(.leftWrist, to: [wrist.x - 0.045, wrist.y + 0.04])
                    try await waitForImage()
                    guard let moved = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing corrected pose.") }
                    try check(!CFEqual(posed, moved), "Moving the wrist did not move the arm.")
                    print("FIGURE adjusted", tweak.duration(to: .now))
                    session.look.corrections = [:]
                    try await waitForImage()
                    guard let reset = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing reset pose.") }
                    try check(CFEqual(posed, reset), "Reset lost the original pose.")
                    session.move(.leftWrist, to: [wrist.x - 0.045, wrist.y + 0.04])
                    session.look.angle = 0
                    try await waitForImage()
                    if story {
                        let dye = ContinuousClock.now
                        let shades = session.look.colors
                        session.look.colors[.top] = [0.15, 0.009, 0.02]
                        session.look.colors[.bottom] = [0.87, 0.64, 0.43]
                        session.look.colors[.shoes] = [0.085, 0.024, 0.016]
                        try await waitForImage()
                        print("FIGURE outfit colors", dye.duration(to: .now))
                        session.look.colors = shades
                        session.look.hands = .init(left: .hip, right: .hold)
                        try await waitForImage()
                        if portrait {
                            let zoom = ContinuousClock.now
                            session.look.portrait = true
                            try await waitForImage()
                            print("FIGURE close-up", zoom.duration(to: .now))
                            guard let plain = session.preview?.dataProvider?.data else { throw CheckFailure(description: "No portrait.") }
                            let face = ContinuousClock.now
                            session.look.preset = .resolute
                            try await waitForImage()
                            print("FIGURE reshape", face.duration(to: .now))
                            guard let shaped = session.preview?.dataProvider?.data else { throw CheckFailure(description: "No shaped portrait.") }
                            try check(!CFEqual(plain, shaped), "The preset left the face unchanged.")
                            let paint = ContinuousClock.now
                            session.look.colors[.eyes] = [0.055, 0.14, 0.25]
                            session.look.colors[.lips] = [0.38, 0.01, 0.027]
                            try await waitForImage()
                            print("FIGURE eyes and lips", paint.duration(to: .now))
                            guard let tinted = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing portrait colors.") }
                            try check(!CFEqual(shaped, tinted), "Changing lips and eyes left the portrait unchanged.")
                            session.look.portrait = false
                            try await waitForImage()
                            guard let full = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing full view.") }
                            try check(!CFEqual(full, tinted), "Portrait was shown as the full view.")
                            session.look.portrait = true
                            try await waitForImage()
                            try check(editor.snapshot.revision == before.revision, "Previewing the face edited the scene.")
                        }
                        if name.hasSuffix("-check") {
                            let walk = ContinuousClock.now
                            session.look.pose = .walk
                            try await waitForImage()
                            print("FIGURE outfit walk", walk.duration(to: .now))
                            session.look.pose = .picture
                            try await waitForImage()
                        }
                    } else if name.hasPrefix("figure-match-hands") {
                        guard let original = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing arm pose.") }
                        let startHands = ContinuousClock.now
                        session.look.hands = .init(left: .hip, right: .hold)
                        try await waitForImage()
                        guard let held = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing hand preview.") }
                        try check(!CFEqual(original, held), "Hand settings left the preview unchanged.")
                        print("FIGURE hands", startHands.duration(to: .now))
                        session.move(.leftWrist, to: wrist)
                        try check(session.look.hands == .init(right: .hold), "A wrist drag should only release its own hip.")
                        try await waitForImage()
                        session.look.hands.left = .hip
                        try await waitForImage()
                        session.look.pose = .stand
                        try await waitForImage()
                        session.look.pose = .picture
                        try await waitForImage()
                        try check(session.look.hands == .init(left: .hip, right: .hold), "Changing poses cleared the hands.")
                    }
                    try check(editor.snapshot.revision == before.revision, "Matching edited the document.")
                } else if name != "figure-picture" {
                    let pose = ContinuousClock.now
                    session.look.pose = .walk
                    session.look.angle = 90
                    try await waitForImage()
                    let first = session.preview
                    print("FIGURE walk", pose.duration(to: .now))
                    let scrub = ContinuousClock.now
                    session.look.step = 12
                    try await waitForImage()
                    print("FIGURE scrub", scrub.duration(to: .now))
                    guard let still = first?.dataProvider?.data, let stride = session.preview?.dataProvider?.data else {
                        throw CheckFailure(description: "Could not read the preview images.")
                    }
                    try check(!CFEqual(still, stride), "Changing the stride did not change the rendered pixels.")
                    let repeatFrame = ContinuousClock.now
                    session.look.step = 3
                    try await waitForImage()
                    try check(session.preview === first, "Revisiting a frame rebuilt the preview.")
                    print("FIGURE cached", repeatFrame.duration(to: .now))
                    session.playing = true
                    for _ in 0..<300 {
                        if session.look.step != 3 { break }
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    session.playing = false
                    try check(session.look.step != 3, "The walk did not advance.")
                    session.look.step = 0
                    session.look.angle = 30
                    try await waitForImage()
                    if name.hasPrefix("figure-palette") {
                        let saved = session.look.colors
                        guard let original = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing original picture.") }
                        let change = ContinuousClock.now
                        session.look.colors[.bottom] = [0.012, 0.17, 0.22]
                        session.look.colors[.top] = [0.83, 0.78, 0.64]
                        session.look.colors[.hair] = [0.14, 0.032, 0.016]
                        session.look.colors[.shoes] = [0.07, 0.02, 0.01]
                        session.look.colors[.skin] = [0.68, 0.30, 0.18]
                        try await waitForImage()
                        print("FIGURE recolor", change.duration(to: .now))
                        guard let painted = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing recolored picture.") }
                        try check(!CFEqual(original, painted), "Changing the swatches did not update the walk.")
                        let changed = session.look.colors
                        let reset = ContinuousClock.now
                        session.look.colors = saved
                        try await waitForImage()
                        print("FIGURE reset", reset.duration(to: .now))
                        guard let restored = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing reset picture.") }
                        try check(CFEqual(original, restored), "Reset did not restore the original frame.")
                        session.look.colors = changed
                        session.look.pose = .stand
                        try await waitForImage()
                        guard let before = standing?.dataProvider?.data, let after = session.preview?.dataProvider?.data else {
                            throw CheckFailure(description: "Missing standing comparison.")
                        }
                        try check(!CFEqual(before, after), "Standing character kept the old colors.")
                        session.look.pose = .walk
                        try await waitForImage()
                        guard let again = session.preview?.dataProvider?.data else { throw CheckFailure(description: "Missing walk comparison.") }
                        try check(CFEqual(painted, again), "Switching back to the walk lost the chosen colors.")
                    }
                    try check(editor.snapshot.revision == before.revision, "Scrubbing the walk edited the document.")
                }
                if !name.hasSuffix("-check") {
                    guard let sheet = controller.window?.attachedSheet else { throw CheckFailure(description: "Missing character sheet") }
                    InterfaceSnapshots.subject = sheet
                    return
                }
                let add = ContinuousClock.now
                await session.add(to: editor)
                print("FIGURE inserted", add.duration(to: .now))
                try check(editor.figureReference == nil, session.error ?? "Add did not finish.")
                if match { try check(!editor.isPlaying, "The still should not start playback.") }
                editor.stopPlayback()
                try check(editor.snapshot.skeletons.count == before.skeletons.count+1, "Missing figure.")
                try check(editor.snapshot.referencePictures.count == before.referencePictures.count+1, "Missing source image.")
                try check(editor.snapshot.objects.values.contains { $0.ruffle?.print == .cardSuits }, "Missing card skirt.")
                if portrait {
                    try check(editor.snapshot.objects.values.contains { $0.hair?.drawn == .ribbonBraids }, "Missing ribbon braids.")
                    try check(editor.snapshot.objects.values.contains { $0.figure?.face == FaceShape.Preset.resolute.face }, "Inserted face differed from preview.")
                }
                if story {
                    try check(editor.snapshot.objects.values.contains { $0.garment?.bootShape == .heeled }, "Missing fitted boots.")
                    guard let dress = session.look.colors[.bottom],
                          let blouse = editor.snapshot.objects.values.first(where: { $0.garment?.shirtShape == .blouse })?.garment else {
                        throw CheckFailure(description: "Missing fitted blouse.")
                    }
                    let expected = NewFigure.storybookBlouse(dressColor: dress)
                    try check(blouse.color == expected.color && blouse.trim == expected.trim, "The blouse lost the dress colors.")
                    try check(editor.snapshot.objects.values.contains { $0.strap?.form == .corset }, "Missing bodice.")
                }
                try check(editor.snapshot.clips.count >= 5, "Moves missing.")
                let playing = editor.snapshot.renderSettings.activeClipID.flatMap { editor.snapshot.clips[$0]?.name }
                try check(playing?.hasSuffix(match ? " Picture Pose" : " Walk") == true, "The selected clip was not active.")
                if match { try check(editor.snapshot.clips.count == before.clips.count + 6, "Lost a basic move.") }
                try await Task.sleep(for: .milliseconds(500))
                editor.performUndo()
                try await Task.sleep(for: .milliseconds(500))
                try check(editor.snapshot.skeletons.count == before.skeletons.count && editor.snapshot.referencePictures == before.referencePictures &&
                          editor.snapshot.images == before.images && editor.snapshot.objects == before.objects, "Undo did not remove the entire import.")
            }
        }
    }

    private static func runChecks(_ controller: StudioWindowController) async throws {
        let state = controller.macPolyDocument.editorState, tool = state.references
        // The undo manager gathers the changes of one event, so each pause sends the app an empty one.
        func pause() async throws {
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                              context: nil, subtype: 0, data1: 0, data2: 0) { NSApp.postEvent(event, atStart: false) }
            try await Task.sleep(for: .milliseconds(400))
        }
        func undo() async throws {
            try await pause()
            state.performUndo()
            try await pause()
        }
        func picture() -> ReferencePicture? { state.snapshot.referencePictures.first }
        state.alignCamera(to: .front)
        let bounds = state.currentPacket?.sceneBounds

        // Adding several files, one of them unusable, is one undo step.
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("Bad-\(UUID().uuidString).png")
        try Data("not a picture".utf8).write(to: bad)
        await tool.add([try drawing("Side.png"), bad, try drawing("Plan.png")], in: state)?.value
        try check(state.snapshot.referencePictures.map(\.name) == ["Side", "Plan"], "good files are added")
        try check(state.statusBannerMessage?.contains(bad.lastPathComponent) == true, "the bad file is named")
        try check(state.currentPacket?.sceneBounds == bounds, "scene bounds stay the same")
        let two = state.snapshot.referencePictures
        try check(!two[0].corners.contains { two[1].corners[0].x < $0.x && $0.x < two[1].corners[1].x }, "side by side")
        try await undo()
        try check(state.snapshot.referencePictures.isEmpty && state.snapshot.images.isEmpty, "one undo step")
        try? FileManager.default.removeItem(at: bad)
        try await pause()

        // Picking on the canvas.
        await tool.add([try drawing("Side.png")], in: state)?.value
        let id = try picture().map(\.id) ?? { throw CheckFailure(description: "No picture") }()
        try check(tool.selected(in: state)?.id == id, "a new picture is selected")
        state.activeGizmoTool = .select
        state.editorCamera.frame(bounds: BoundingBox3d(points: picture()!.corners).union(bounds ?? .empty), marginFraction: 0.6)
        state.reevaluateScene()
        try await pause()
        let corner = picture()!.worldPoint(SIMD2(0.03, 0.04)), outside = picture()!.position + picture()!.frame.columns.1 * picture()!.size.y * 0.8
        try await click(outside, controller)
        try check(tool.selected(in: state) == nil, "a click on nothing clears the selection")
        try await click(corner, controller)
        try check(tool.selected(in: state)?.id == id, "a click selects a picture behind the model")
        tool.edit(id, in: state) { $0.isLocked = true }
        tool.deselect()
        try await click(corner, controller)
        try check(tool.selected(in: state) == nil, "a locked picture cannot be clicked")
        tool.select(id, in: state)
        try check(tool.selected(in: state)?.id == id && state.computeCurrentPivotWorld() == nil, "it can be chosen in the list, without handles")
        try check(!tool.edit(id, in: state) { $0.opacity = 0.1 }, "and not changed")
        tool.edit(id, in: state) { $0.isLocked = false }
        state.selectAll()
        try check(!state.selection.selectedObjectIDs.isEmpty && tool.selected(in: state) == nil, "objects replace the picture")
        try await click(corner, controller)
        try check(state.selection.selectedObjectIDs.isEmpty && tool.selected(in: state)?.id == id, "a picture replaces objects")

        // Handles: one step for a drag, none for a cancelled one.
        state.activeGizmoTool = .translate
        try await pause()
        func session(_ tool: GizmoToolKind) -> GizmoDragSession {
            GizmoDragSession(tool: tool, handle: .xAxis, space: .world, pivotWorld: picture()!.position, axisFrame: matrix_identity_double3x3,
                             startRayOrigin: .zero, startRayDirection: SIMD3(0, 0, -1), startHitPoint: .zero, startScreenPoint: .zero)
        }
        let start = picture()!, revision = state.snapshot.revision
        try check(state.computeCurrentPivotWorld() == start.position, "handles sit on the picture")
        try check(state.beginGizmoPreview(session: session(.translate)), "a drag starts")
        for step in 1...3 { state.updateGizmoPreview(delta: GizmoDragDelta(translationDelta: SIMD3(Double(step), 0, 0))) }
        try check(tool.selected(in: state)?.position.x == start.position.x + 3 && picture() == start, "a drag is only shown")
        state.cancelGizmoPreview()
        try check(picture() == start && tool.selected(in: state) == start && state.snapshot.revision == revision, "Escape restores it")
        _ = state.beginGizmoPreview(session: session(.translate))
        state.updateGizmoPreview(delta: GizmoDragDelta(translationDelta: SIMD3(2, 0, 0)))
        try check(state.commitGizmoPreview() && picture()?.position.x == start.position.x + 2, "a drag moves it")
        try await undo()
        try check(picture() == start, "in one undo step")
        _ = state.beginGizmoPreview(session: session(.scale))
        state.updateGizmoPreview(delta: GizmoDragDelta(scaleFactor: SIMD3(1.5, 1, 1)))
        try check(state.commitGizmoPreview() && picture()?.size == start.size * 1.5, "scaling keeps the shape")
        try await undo()
        for value in [0.2, 0.3, 0.9] { tool.preview(id, in: state) { $0.opacity = value } }
        try check(picture() == start && tool.applyPreview(in: state) && picture()?.opacity == 0.9, "a slider applies once")
        try await undo()
        try check(picture() == start, "in one undo step too")

        // Two marked points and a real distance.
        tool.startMarking(in: state)
        try await pause()
        for x in [0.1, 0.6] { try await click(picture()!.worldPoint(SIMD2(x, 0.05)), controller) }
        try check(tool.points?.count == 2, "two clicks mark two points")
        tool.setDistance(3, in: state)
        try check(abs((picture()?.size.x ?? 0) - 6) < 0.05 && tool.points == nil, "the distance sets the size")
        try await undo()

        // The current view, duplicate and delete.
        state.editorCamera.yaw = 0.7
        state.editorCamera.pitch = 0.3
        state.reevaluateScene()
        tool.matchView(id, in: state)
        try check(picture()?.isStraightOn(forward: state.currentPacket!.activeCamera.forward) == true, "it takes the current view")
        tool.edit(id, in: state) { $0.rotation = ReferencePicture.Facing.top.rotation }
        tool.lookStraightAt(picture()!, in: state)
        try check(picture()?.isStraightOn(forward: state.currentPacket!.activeCamera.forward) == true, "the view turns to it")
        try check(tool.duplicateSelected(in: state) && state.snapshot.referencePictures.count == 2, "duplicate")
        state.deleteSelection()
        try check(state.snapshot.referencePictures.map(\.id) == [id] && !state.snapshot.objects.isEmpty, "Delete removes only the picture")

        // Drops: refused files, then one window for all scenes, then a window for each other model.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = folder.appendingPathComponent("Notes.txt"), obj = folder.appendingPathComponent("Part.obj")
        let ply = folder.appendingPathComponent("Scan.ply"), stl = folder.appendingPathComponent("Print.stl")
        let svg = folder.appendingPathComponent("Logo.svg")
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><path d="M0 0L10 0L10 10Z"/></svg>"#.utf8).write(to: svg)
        try Data("x".utf8).write(to: note)
        try Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8).write(to: obj)
        try Data("ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n3 0 1 2\n".utf8).write(to: ply)
        try Data("solid a\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 10 0 0\nvertex 0 10 0\nendloop\nendfacet\nendsolid a\n".utf8).write(to: stl)
        try check(!controller.receiveDrop([note], on: nil) && state.statusBannerMessage?.contains("Notes.txt") == true, "a text file is refused with a reason")
        let count = state.snapshot.objects.count
        try check(controller.receiveDrop([svg, obj, note, ply, stl], on: nil), "a mixed drop is accepted")
        try await pause()
        guard let window = controller.window, let first = window.attachedSheet else { throw CheckFailure(description: "No review sheet") }
        try check(first.title == "Exchange Preflight" && state.snapshot.objects.count == count, "scenes open the same window as the menu command")
        let shown = (first.contentViewController as? NSHostingController<ExchangeSheetContainerView>)?.rootView.files ?? []
        try check(shown.map(\.lastPathComponent) == ["Part.obj", "Scan.ply", "Print.stl"], "OBJ, PLY and STL share it")
        try check(!controller.receiveDrop([stl], on: nil), "a second drop waits its turn")
        window.endSheet(first)
        try await Task.sleep(for: .milliseconds(1200))
        guard let second = window.attachedSheet else { throw CheckFailure(description: "No second sheet") }
        try check(second.title == "Exchange Profiles", "SVG opens Exchange Profiles after it")
        window.endSheet(second)
        try await Task.sleep(for: .milliseconds(1200))
        try check(window.attachedSheet == nil && state.snapshot.objects.count == count, "that was the last one, and closing adds nothing")

        // One picture dropped on a mesh asks what it is for.
        guard let mesh = state.snapshot.objects.first(where: { $0.value.kind.meshData != nil }) else { throw CheckFailure(description: "No mesh") }
        let painting = DropTarget(objectID: mesh.key, slot: 0)
        state.alignCamera(to: .front)
        state.frameVisibleScene()
        let (view, place) = try await aim(state.evaluatedBounds([mesh.key]).center, controller)
        let drag = SnapshotDrag([try drawing("Paint.png")], at: place, in: window)
        defer { drag.draggingPasteboard.releaseGlobally() }
        try check(view.draggingEntered(drag) == .copy && controller.chrome.isDropTarget, "the canvas accepts files")
        try check(view.performDragOperation(drag) && !controller.chrome.isDropTarget, "and takes the drop")
        try await pause()
        guard let question = window.attachedSheet else { throw CheckFailure(description: "No question") }
        try check(question.title == "Use This Picture" && state.snapshot.referencePictures.count == 1, "a picture on a mesh asks first")
        window.endSheet(question)
        try await Task.sleep(for: .milliseconds(1200))
        await controller.applyBaseColor(try drawing("Paint.png"), to: painting).value
        let material = state.snapshot.objects[mesh.key]?.kind.meshData?.materialSlots.first.flatMap { $0 }.flatMap { state.snapshot.materials[$0] }
        try check(material?.baseColorTexture.flatMap { state.snapshot.images[$0.imageID]?.name } == "Paint.png", "a picture becomes the base color")
        tool.select(id, in: state)
        state.frameVisibleScene()
        print("REFERENCE CHECKS PASSED")
    }
}
#endif
