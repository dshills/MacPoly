// Offscreen integration check. Arguments are a read-only Iona project and a scratch directory.
import AppKit
import SwiftUI
import simd
import PolyCore
import PolyStorage
import PolyExchange
import PolyEvaluation
@testable import MacPoly

@main @MainActor struct PortraitCheck {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let listening = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        app.accessibilitySetValue(true, forAttribute: listening)
        defer { app.accessibilitySetValue(false, forAttribute: listening) }
        let input = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let copy = output.appending(path: "native.macpoly")
        precondition(!FileManager.default.fileExists(atPath: copy.path))
        let foundation = CommandLine.arguments.last == "--foundation"
        let scene = try foundation ? PackageReader().newIona() : PackageReader().read(at: input).snapshot
        let editor = DocumentEditorState(initialSnapshot: scene)
        let portrait = try StudioScenePortrait(editor)
        let checkLook = CommandLine.arguments.last == "--appearance"
        let tint = CommandLine.arguments.last == "--tint"
        let hair = CommandLine.arguments.last == "--strands"
        let curves = CommandLine.arguments.last == "--curves"
        let film = CommandLine.arguments.last == "--film" || curves
        let lips = CommandLine.arguments.last == "--lips"
        let irises = CommandLine.arguments.last == "--iris"
        let turn = CommandLine.arguments.last == "--turn"
        let numbers = CommandLine.arguments.last == "--numbers"
        let review = CommandLine.arguments.last == "--review"
        let lighting = CommandLine.arguments.last == "--lighting"
        let gaze = CommandLine.arguments.last == "--gaze"
        let expression = CommandLine.arguments.last == "--expression"
        let pins = CommandLine.arguments.last == "--pins"
        let inspect = CommandLine.arguments.last == "--inspection"
        let angles = CommandLine.arguments.last == "--angles"
        let regions = CommandLine.arguments.last == "--regions"
        let orbit = CommandLine.arguments.last == "--orbit" || regions
        let photos = CommandLine.arguments.count == 5
        if photos {
            // Supply the file URLs at the same boundary used by the two
            // NSOpenPanel completions. No precomputed marks enter the session.
            portrait.photoPage = true
            let front = URL(fileURLWithPath: CommandLine.arguments[3])
            let side = URL(fileURLWithPath: CommandLine.arguments[4])
            await portrait.loadPhoto(input.appending(path: "manifest.json"), side: false)
            precondition(portrait.photoError != nil && !portrait.canFit)
            await portrait.loadPhoto(side, side: false)
            precondition(!portrait.canFit)
            await portrait.loadPhoto(front, side: true)
            await portrait.fitPhotos()
            precondition(!portrait.changed && portrait.photoError != nil && !portrait.ready)
            await portrait.loadPhoto(front, side: false)
            await portrait.loadPhoto(side, side: true)
            precondition(portrait.canFit && !portrait.ready)
        }
        let initial = portrait.values
        precondition((foundation || checkLook || orbit || angles || inspect || pins || expression || gaze || lighting || review || numbers || turn || irises || lips || film || hair || tint || initial.count == 4) && initial.prefix(3).elementsEqual([1.0, 1.0, 0.2]))
        if foundation {
            let body = scene.objects[portrait.person]!.kind.meshData!
            let z = scene.meshes[body.meshID]!.vertices.filter { abs($0.position.y - 1.6192) < 0.01 }.map { $0.position.z }
            let measured = (z.max()! - z.min()!) * 1000
            print("Foundation depth", measured, "controls", portrait.baseCount)
            fflush(nil)
            precondition(abs(initial[portrait.baseCount - 1] - measured) < 1e-8)
        } else {
            precondition(abs(initial[portrait.baseCount - 1] - 189.3791411514164) < 1e-8)
        }
        let proposed = [0.7, 0.9, 0.6, 202.5]
        precondition(portrait.name == "Iona" && portrait.values == initial && !portrait.changed)
        let original = scene.semanticHash()
        let host = NSHostingView(rootView: StudioScenePortraitView(portrait: portrait))
        let panel = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 855, height: 712),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = host
        defer { panel.close() }
        host.layoutSubtreeIfNeeded()
        func capture(_ label: String) async throws {
            let start = Date()
            for _ in 0..<(curves ? 24000 : film ? 6000 : 1200) {
                try await Task.sleep(for: .milliseconds(100))
                if let message = portrait.problem { throw PolyCoreError.invalidOperation(message) }
                if portrait.displayed == portrait.view { break }
            }
            guard portrait.displayed == portrait.view, let image = portrait.image else {
                throw PolyCoreError.invalidOperation("Portrait did not finish.")
            }
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: output.appending(path: label + ".png"))
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                .write(to: output.appending(path: label + "-render.png"))
            print(label, portrait.view, Date().timeIntervalSince(start))
            fflush(nil)
        }
        func press(_ id: String) async throws {
            var seen = Set<ObjectIdentifier>()
            var pending: [AnyObject] = [host]
            while let node = pending.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "studio.profile." + id,
                   node.accessibilityPerformPress?() == true {
                    try await Task.sleep(for: .milliseconds(150))
                    return
                }
                pending += (node.accessibilityChildren?() ?? []).map { $0 as AnyObject }
                pending += (node as? NSView)?.subviews ?? []
            }
            throw PolyCoreError.invalidOperation("Missing control " + id)
        }
        if foundation {
            let names = StudioPortraitFoundation.names
            precondition(names.count == 26 && Set(names).count == names.count)
            precondition(portrait.baseCount == 27 && portrait.keys.prefix(26).map(\.name) == names)
            precondition(scene.generation == 0 && scene.revision == 0)
            precondition(original == "1901f019c8ad4d13f043176ebadc746708c7c1859812336b9814461921c2d344")
            portrait.page = .sculpt
            portrait.region = .cheeks
            portrait.frame = 48
            let index = names.firstIndex(of: "Lower lid to cheek")!
            precondition(portrait.sculptIndices.contains(index))
            portrait.set(index, 1.01)
            precondition(!portrait.changed)
            portrait.set(index, 0.4)
            portrait.set(0, 0.3)
            portrait.reset()
            precondition(portrait.values[index] == 1 && portrait.values[0] == 0.3)
            portrait.set(0, 1)
            for k in 13..<26 { portrait.set(k, 0.75) }
            try await capture("Foundation")
            precondition(portrait.ready && editor.committedSnapshot.semanticHash() == original)
            try await press("apply")
            let edited = editor.committedSnapshot
            let hash = edited.semanticHash()
            precondition(hash != original && edited.clips == scene.clips && edited.grooms == scene.grooms)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: edited, to: copy)
            let saved = try PackageReader().read(at: copy).snapshot
            let reopened = try StudioScenePortrait(DocumentEditorState(initialSnapshot: saved))
            precondition(!saved.isReadOnly && saved.semanticHash() == hash)
            precondition(reopened.values == portrait.values)
            print("PASS Iona starter, regional reset, refusal, 13 edits, undo, redo and reopen", hash)
            return
        }
        if film {
            portrait.hideHair = !curves
            portrait.frame = 48
            portrait.camera = portrait.angleCameras[0]
            precondition(!portrait.refined && portrait.finish == nil)
            try await press("refine")
            try await press("finish.oidnAgx")
            try await capture("Film")
            precondition(portrait.refined && portrait.view.finish == .oidnAgx)
            precondition(portrait.image?.width == 640 && portrait.image?.height == 800)
            try await press("finish.native")
            precondition(portrait.view.finish == nil && portrait.view != portrait.displayed)
            try await press("refine")
            precondition(!portrait.refined && !portrait.changed)
            precondition(!portrait.ready && editor.committedSnapshot.semanticHash() == original)
            print("PASS matched finish, native reset and untouched project")
            return
        }
        if turn {
            precondition(portrait.canOrbit && portrait.orbit == nil)
            let front = portrait.angleCameras[0], flank = portrait.angleCameras[1]
            let clip = scene.shownClip!.id
            let missing = try? StudioPortraitOrbit().preview(in: scene, camera: flank, clipID: clip)
            precondition(missing == nil)
            var skew = scene
            skew.objects[front]!.transform.translation.y += 0.1
            let bad = try? StudioPortraitOrbit().preview(in: skew, camera: front, clipID: clip)
            precondition(bad == nil)
            var driven = scene
            driven.propertyAnimation = PropertyAnimation(drivers: [
                PropertyDriver(target: AnimatedPath(front.rawValue, .locationY), expression: "0.5")])
            let driver = try? StudioPortraitOrbit().preview(in: driven, camera: front, clipID: clip)
            precondition(driver == nil)
            driven.propertyAnimation = PropertyAnimation(curves: [
                PropertyCurve(clipID: clip, target: AnimatedPath(portrait.angleCameras[2].rawValue, .scaleX),
                              keys: [Keyframe(tick: 0, value: .scalar(2))])])
            let scaled = try? StudioPortraitOrbit().preview(in: driven, camera: front, clipID: clip)
            precondition(scaled == nil)
            // The calibrated gaze study has this common target in meters.
            let center = SIMD3<Double>(0.007166010044109911, 1.5641792496525218, 0.06317283444294441)
            for yaw in [-180.0, -120, -90, -34, 0, 65, 90, 135, 180] {
                for pitch in [-50.0, 0, 12, 50] {
                    for zoom in [0.65, 1, 1.28, 2.5] {
                        let orbit = StudioPortraitOrbit(yaw: yaw, pitch: pitch, zoom: zoom)
                        let copy = try orbit.preview(in: scene, camera: front, clipID: clip)
                        let t = copy.objects[front]!.transform
                        let ray = t.rotation.rotate([0, 0, -0.6140442064086266 / zoom])
                        precondition(simd_distance(center, t.translation + ray) < 1e-10)
                    }
                }
            }
            portrait.hideHair = true
            portrait.frame = 48
            portrait.camera = flank
            try await capture("Flank")
            let fromSide = portrait.image!
            try await press("orbit")
            precondition(portrait.camera == front && !portrait.threeViews)
            try await capture("Turn-0")
            let normal = portrait.image!
            portrait.orbitDrag(CGSize(width: 68, height: 30))
            portrait.orbit?.zoom = 1.28
            try await capture("Turn-1")
            precondition(portrait.orbit == StudioPortraitOrbit(yaw: -34, pitch: 12, zoom: 1.28))
            let newView = try portrait.orbit!.preview(in: scene, camera: front, clipID: clip)
            precondition(newView.objects[front]?.transform != scene.objects[front]?.transform)
            var restored = newView
            restored.objects[front] = scene.objects[front]
            precondition(restored.semanticHash() == original && portrait.image !== normal)
            try await press("orbitReset")
            try await capture("Reset")
            precondition(portrait.image === normal)
            portrait.orbitDrag(CGSize(width: -998, height: -999))
            precondition(portrait.orbit == StudioPortraitOrbit(yaw: 180, pitch: -50))
            portrait.orbit = StudioPortraitOrbit(yaw: 65, pitch: -9, zoom: 1.14)
            try await capture("Turn-2")
            precondition(!portrait.changed && !portrait.ready)
            try await press("orbit")
            try await capture("Exit")
            precondition(portrait.camera == flank && portrait.orbit == nil && portrait.image === fromSide)
            try await press("orbit")
            try await press("angles")
            precondition(portrait.orbit == nil && portrait.threeViews)
            precondition(editor.committedSnapshot.semanticHash() == original)
            print("PASS orbit, drag, range, zoom, camera geometry, reset, exit and angles without edits")
            return
        }
        if numbers {
            portrait.region = .cheeks
            portrait.frame = 48
            let cheek = portrait.keys.firstIndex { $0.name == "Cheek contour" }!
            let lip = portrait.keys.firstIndex { $0.name == "Lip projection" }!
            let skull = portrait.baseCount - 1
            precondition(portrait.keys[skull].id == nil)
            portrait.enterNumber(skull)
            portrait.acceptNumber(skull)
            precondition(portrait.values == initial && !portrait.changed)
            portrait.enterNumber(skull)
            for bad in ["", "183.999", "210.01", "1e3", "NaN", "189.2mm", "1.2.3"] {
                portrait.numberText = bad
                portrait.acceptNumber(skull)
                precondition(portrait.parsedNumber == nil && portrait.numberIndex == skull && !portrait.changed)
            }
            portrait.numberText = "195.25"
            precondition(portrait.parsedNumber == 195.25)
            portrait.numberIndex = nil
            try await capture("Initial")
            try await press("number.\(cheek)")
            precondition(portrait.numberIndex == cheek)
            portrait.numberText = "70.125"
            try await capture("Input")
            try await press("cancelNumber")
            precondition(portrait.numberIndex == nil && !portrait.changed)
            try await press("lock.\(cheek)")
            portrait.enterNumber(cheek)
            precondition(portrait.numberIndex == nil)
            try await press("lock.\(cheek)")
            try await press("number.\(cheek)")
            for bad in ["-0.01", "100.00005", "0x5", "33%", "4 2", "Infinity"] {
                portrait.numberText = bad
                portrait.acceptNumber(cheek)
                precondition(portrait.parsedNumber == nil && !portrait.changed)
            }
            portrait.numberText = " 70.125 "
            portrait.acceptNumber(lip)
            precondition(portrait.numberIndex == cheek && !portrait.changed)
            try await Task.sleep(for: .milliseconds(250))
            try await press("setNumber")
            precondition(portrait.values[cheek] == 0.70125 && portrait.numberIndex == nil)
            try await capture("Exact")
            precondition(portrait.ready)
            try await press("number.\(cheek)")
            precondition(!portrait.ready)
            try await press("lock.\(cheek)")
            precondition(portrait.numberIndex == nil && portrait.ready)
            try await press("apply")
            let after = editor.committedSnapshot
            let hash = after.semanticHash()
            precondition(after.clips == scene.clips && after.propertyAnimation == scene.propertyAnimation && hash != original)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(!reopened.isReadOnly && reopened.semanticHash() == hash)
            print("PASS precise percentages, mm, rejected input, lock, undo and reopen", hash)
            return
        }
        if review {
            portrait.hideHair = true
            var saved = [Int: CGImage]()
            let sequence = [45, 48, 58]
            for f in sequence {
                portrait.frame = f
                try await capture("Review-\(f)")
                saved[f] = portrait.image!
            }
            precondition(portrait.reviewFrames == sequence)
            portrait.visit(77)
            precondition(portrait.frame == 58)
            for f in [45, 58, 48] {
                let start = Date()
                try await press("visit." + String(f))
                await portrait.preview(portrait.view)
                precondition(portrait.image === saved[f] && portrait.frame == f && portrait.displayed == portrait.view)
                print("Same image instance in", Date().timeIntervalSince(start), "including accessibility settle")
            }
            let camera = portrait.camera
            portrait.camera = portrait.angleCameras[1]
            precondition(portrait.reviewFrames.isEmpty)
            try await capture("OtherCamera")
            precondition(portrait.reviewFrames == [48] && portrait.image !== saved[48])
            portrait.camera = camera
            try await capture("Front")
            precondition(portrait.image === saved[48] && portrait.reviewFrames == sequence)
            portrait.lighting = .sun
            precondition(portrait.reviewFrames.isEmpty)
            try await capture("Sun")
            precondition(portrait.reviewFrames == [48] && portrait.image !== saved[48])
            try await press("light.scene")
            try await capture("Scene")
            precondition(portrait.reviewFrames == sequence && portrait.image === saved[48])
            let cheek = portrait.keys.firstIndex { $0.name == "Cheek contour" }!
            portrait.set(cheek, 0.72)
            try await capture("Edit")
            let edited = portrait.image
            precondition(portrait.reviewFrames == [48] && portrait.ready && edited !== saved[48])
            try await press("original")
            try await capture("Original")
            precondition(portrait.reviewFrames == sequence && portrait.image === saved[48] && !portrait.ready)
            try await press("original")
            try await capture("Recalled")
            precondition(portrait.ready && edited === portrait.image)
            try await press("apply")
            let after = editor.committedSnapshot
            let hash = after.semanticHash()
            precondition(after.clips == scene.clips && after.propertyAnimation == scene.propertyAnimation && hash != original)
            precondition(portrait.stale && portrait.reviewFrames.isEmpty)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == hash && !reopened.isReadOnly)
            print("PASS frame jumps, light and edit isolation, exact image identity, history and reopen", hash)
            return
        }
        if lighting {
            let clip = scene.shownClip!
            precondition(portrait.hasStudyLights && portrait.lighting == nil && !portrait.changed)
            portrait.frame = 48
            let eyes = portrait.gazeControl!
            var missing = scene
            let sun = scene.clips.values.first { $0.name == "Light • Sun" }!
            missing.clips[sun.id] = nil
            let denied = try? StudioPortraitLighting.sun.preview(in: missing, clipID: clip.id)
            precondition(denied == nil)
            var ambiguous = scene
            ambiguous.clips[sun.id]?.name = "Light • Studio"
            precondition(!StudioPortraitLighting.available(in: ambiguous, clip: clip))
            var dynamic = scene
            let target = sun.tracks.firstIndex { if case .lightIntensity = $0.target { true } else { false } }!
            dynamic.clips[sun.id]?.tracks[target].keyframes.append(.init(tick: clip.tick(atFrame: 4), value: .scalar(3.5)))
            precondition(!StudioPortraitLighting.available(in: dynamic, clip: clip))
            try await capture("Scene")
            let look = portrait.poseValue(eyes)
            precondition(look == SIMD2(0.58, 0.21))
            for (i, light) in StudioPortraitLighting.allCases.enumerated() {
                try await press("light." + light.rawValue)
                try await capture("Light-\(i)")
                precondition(!portrait.changed && !portrait.ready && portrait.lighting == light && portrait.poseValue(eyes) == look)
                let lit = try light.preview(in: scene, clipID: clip.id)
                precondition(lit.objects == scene.objects && lit.propertyAnimation == scene.propertyAnimation)
                let study = scene.clips.values.first { $0.name == "Light • " + light.label }!
                let edited = lit.clips[clip.id]!
                for (a,b) in zip(clip.tracks, edited.tracks) {
                    if case .lightIntensity = a.target {
                        let lamp = study.tracks.first { $0.target == a.target }!
                        precondition(b.keyframes.first?.value == lamp.keyframes.first?.value)
                        precondition(a.keyframes.first?.id == b.keyframes.first?.id)
                    } else { precondition(a == b) }
                }
            }
            try await press("light.scene")
            try await press("hideHair")
            try await capture("Bare")
            try await press("hideHair")
            try await capture("Restored")
            precondition(portrait.lighting == nil && !portrait.changed && !portrait.ready)
            try await press("light.sun")
            portrait.set(2, 0.3)
            try await capture("SunEdit")
            try await press("apply")
            let after = editor.committedSnapshot
            precondition(after.clips == scene.clips && after.propertyAnimation == scene.propertyAnimation)
            let hash = after.semanticHash()
            precondition(hash != original)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == hash && reopened.clips == scene.clips && !reopened.isReadOnly)
            print("PASS light previews, gaze and track identity, incompatible rigs, applied shape, history and reopen", hash)
            return
        }
        if gaze {
            let eyes = portrait.gazeControl!, actor = portrait.person, clip = scene.shownClip!
            let target = SIMD2<Double>(0.58, 0.21)
            let glanceFrames = [45, 48, 54, 58]
            var alternate = scene
            alternate.clips[clip.id]?.fps = 60
            let fast = try alternate.faceGlance(eyes.id, of: actor, to: target, clipID: clip.id, frame: 48)
            precondition(fast.map(\.frame) == [42, 48, 60, 68])
            let size = CGSize(width: 282, height: 144)
            let pad = CharacterStudioSession.GazePad(size)
            for bad in [Int.min, 1, 141, Int.max] {
                let denied = try? scene.faceGlance(eyes.id, of: actor, to: target, clipID: clip.id, frame: bad)
                precondition(denied == nil)
            }
            portrait.page = .gaze
            portrait.hideHair = true
            portrait.frame = 48
            try await capture("Rest")
            portrait.dragGaze(.init(x: 999, y: 999), in: size)
            precondition(portrait.poseValue(eyes) == SIMD2(1, -1))
            portrait.dragGaze(.init(x: Double.nan, y: 0), in: size)
            precondition(portrait.poseValue(eyes) == SIMD2(1, -1))
            portrait.dragGaze(pad.point(target), in: size)
            try await capture("Aim")
            precondition(portrait.poseValue(eyes) == target)
            try await press("centerGaze")
            precondition(portrait.poseValue(eyes) == .zero)
            portrait.dragGaze(pad.point(target), in: size)
            try await capture("Arrival")
            try await press("glance")
            try await capture("Glance")
            precondition(portrait.stagedPoses.keys.sorted() == glanceFrames && portrait.poseCount == 4)
            let again = try? portrait.proposedGlance()
            precondition(again == nil)
            try await press("discardGaze")
            precondition(portrait.poseCount == 0 && !portrait.changed)
            try await capture("Restored")
            portrait.dragGaze(pad.point(target), in: size)
            try await capture("Set")
            try await press("glance")
            try await capture("Hold")
            try await press("gazeFrame.58")
            try await capture("Return")
            precondition(portrait.frame == 58 && portrait.poseValue(eyes) == eyes.value)
            try await press("apply")
            let edited = editor.committedSnapshot
            let hash = edited.semanticHash()
            precondition(hash != original && scene.objects == edited.objects && scene.clips == edited.clips && scene.grooms == edited.grooms)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: edited, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == hash && !reopened.isReadOnly)
            let clash = try? reopened.faceGlance(eyes.id, of: actor, to: -target, clipID: clip.id, frame: 49)
            precondition(clash == nil)
            let curves = reopened.propertyAnimation!.curves
            precondition(curves.count == scene.propertyAnimation!.curves.count + 2)
            for curve in scene.propertyAnimation!.curves { precondition(curves.contains(curve)) }
            for (f, amount) in [(0, 0.0), (45, 0), (46, 1.0/3), (48, 1), (54, 1), (56, 0.5), (58, 0), (143, 0)] {
                let sample = AnimationEvaluator.evaluateWithDiagnostics(snapshot: reopened, clipID: clip.id,
                    tick: clip.tick(atFrame: f)).pose
                precondition(simd_length(sample.value(of: eyes, on: actor) - target * amount) < 1e-8)
            }
            print("PASS gaze pad, center, glance timing, guard, discard, frame jump, undo, redo and reopen", hash)
            return
        }
        if expression {
            let actor = portrait.person
            let clip = scene.shownClip!
            let smile = portrait.expressions.first { $0.name == "Smile" }!
            let point = SIMD2<Double>(0.03, 0.78)
            let tick = clip.tick(atFrame: 61)
            var protected = scene
            protected.objects[actor]?.locked = true
            let denied = try? protected.movingFaceControl(smile.id, of: actor, to: point, key: (clip.id, tick), keyOnly: true)
            precondition(denied == nil)
            let noClip = try? scene.movingFaceControl(smile.id, of: actor, to: point, keyOnly: true)
            precondition(noClip == nil)
            let legacy = try scene.movingFaceControl(smile.id, of: actor, to: point, key: (clip.id, tick))
            let old = try DocumentReducer.apply(command: legacy, to: scene, selection: .init(),
                                                 nextRevision: scene.revision).get().snapshot
            precondition(old.objects[actor]?.kind.meshData?.faceControls.first { $0.id == smile.id }?.value == point)
            portrait.page = .expression
            portrait.frame = 61
            portrait.hideHair = true
            try await capture("Source")
            let baseline = portrait.poseValue(smile)!
            precondition(baseline != point && baseline != smile.value)
            portrait.pose(smile.id, value: [0, 1.5])
            precondition(!portrait.changed)
            portrait.pose(smile.id, value: point)
            try await capture("Smile")
            precondition(portrait.poseValue(smile) == point && portrait.ready)
            try await press("discard.Smile")
            try await capture("Discard")
            precondition(!portrait.changed && portrait.poseValue(smile) == baseline)
            portrait.pose(smile.id, value: point)
            try await capture("Key")
            portrait.frame = 80
            try await capture("Later")
            let later = SIMD2<Double>(-0.11, 0.42)
            portrait.pose(smile.id, value: later)
            try await capture("HalfSmile")
            precondition(portrait.poseCount == 2 && portrait.ready)
            try await press("original")
            try await capture("Original")
            precondition(portrait.poseValue(smile) != later && !portrait.ready)
            try await press("original")
            try await capture("Edited")
            try await press("apply")
            let after = editor.committedSnapshot
            precondition(scene.objects == after.objects && scene.grooms == after.grooms && scene.clips == after.clips)
            let hash = after.semanticHash()
            precondition(hash != original)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == hash && !reopened.isReadOnly)
            let previous = scene.propertyAnimation!.curves
            let edited = reopened.propertyAnimation!.curves
            precondition(previous.count == edited.count)
            for curve in previous {
                let new = edited.first { $0.id == curve.id }!
                if curve.clipID != clip.id || curve.target.element != smile.id {
                    precondition(curve == new)
                } else {
                    precondition(curve.keys.map(\.id) == new.keys.map(\.id))
                    for k in curve.keys where k.tick != tick && k.tick != clip.tick(atFrame: 80) {
                        precondition(new.keys.contains(k))
                    }
                }
            }
            for (f, target) in [(61,point), (80,later)] {
                let sample = AnimationEvaluator.evaluateWithDiagnostics(snapshot: reopened, clipID: clip.id,
                    tick: clip.tick(atFrame: f)).pose
                precondition(sample.value(of: smile, on: actor) == target)
            }
            print("PASS two expression frames, rest pose, unrelated keys, discard, locked body, history and reopen", hash)
            return
        }
        if pins {
            let views = portrait.angleCameras
            portrait.frame = 24
            portrait.hideHair = true
            portrait.threeViews = true
            try await press("pins")
            try await capture("Pins")
            precondition(portrait.pins.count == 9)
            let nose = portrait.pins.first { $0.name == "Nose projection" }!
            precondition((0.40...0.60).contains(nose.x) && (0.52...0.7).contains(nose.y))
            try await press("pin." + nose.id)
            precondition(portrait.region == .nose && !portrait.changed)
            try await press("lock.1")
            portrait.select(nose, translation: -60)
            precondition(portrait.values == initial && portrait.locked.contains(1))
            try await press("angle.2")
            try await capture("Side")
            precondition(portrait.camera == views[2] && portrait.pins.count == 6)
            let side = portrait.pins.first { $0.name == "Nose projection" }!
            precondition(abs(side.x - nose.x) > 0.12)
            try await press("lock.1")
            portrait.select(nose, translation: -60)
            precondition(!portrait.changed)
            try await press("angle.1")
            try await capture("Three")
            let cheek = portrait.pins.first { $0.name == "Cheek contour" }!
            try await press("pin." + cheek.id)
            precondition(portrait.region == .cheeks && !portrait.changed)
            portrait.select(cheek, translation: -60)
            precondition(!portrait.ready && portrait.pins.isEmpty)
            try await capture("Cheek")
            precondition(portrait.ready && portrait.values[1] == 1)
            let i = portrait.keys.firstIndex { $0.name == cheek.name }!
            precondition(portrait.values[i] == 0.5)
            try await press("original")
            try await capture("Compare")
            precondition(portrait.pins.isEmpty && !portrait.ready)
            try await press("original")
            try await capture("Final")
            try await press("apply")
            let after = editor.committedSnapshot
            let hash = after.semanticHash()
            precondition(after.clips == scene.clips && after.grooms == scene.grooms && hash != original)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == hash && !reopened.isReadOnly)
            print("PASS visible anchors, region presses, locked and stale pins, cheek adjustment, compare, undo, redo and reopen", hash)
            return
        }
        if inspect {
            let actor = portrait.person
            let hair = scene.objects.values.first { $0.name == "01   Strand hair" }!
            let invalid = try? StudioCranialDepth.inspection(in: scene, person: hair.id, hideHair: true, clay: true)
            precondition(invalid == nil)
            let bare = try StudioCranialDepth.inspection(in: scene, person: actor, hideHair: true, clay: true)
            precondition(!bare.effectiveRenderVisible(objectID: hair.id) && scene.effectiveRenderVisible(objectID: hair.id))
            precondition(bare.grooms == scene.grooms && bare.clips == scene.clips)
            let slots = bare.objects[actor]!.kind.meshData!.materialSlots
            let saved = scene.objects[actor]!.kind.meshData!.materialSlots
            precondition(slots[0] == slots[6] && slots[0] == slots[1] && slots[0] != saved[0])
            for i in slots.indices where ![0, 1, 6].contains(i) { precondition(slots[i] == saved[i]) }
            portrait.frame = 24
            portrait.region = .nose
            for (index, label) in ["Bare", "BareClay", "Clay"].enumerated() {
                try await press(index == 1 ? "clay" : "hideHair")
                try await capture(label)
                precondition(portrait.hideHair == (index != 2) && portrait.clay == (index != 0))
                precondition(!portrait.changed && !portrait.ready)
                try NSBitmapImageRep(cgImage: portrait.image!).representation(using: .png, properties: [:])!
                    .write(to: output.appending(path: "View-\(index).png"))
            }
            try await press("hideHair")
            portrait.set(1, 0.6)
            try await capture("Sculpt")
            precondition(portrait.ready && portrait.hideHair && portrait.clay)
            try await press("apply")
            let applied = editor.committedSnapshot
            precondition(applied.materials == scene.materials && applied.objects[hair.id] == hair)
            precondition(applied.objects[actor]?.kind.meshData?.materialSlots == saved)
            precondition(applied.objects[actor]?.kind.meshData?.shapeKeys.first { $0.id == portrait.keys[1].id }?.weight == 0.6)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            print("PASS bare and clay previews, independent slots, staged edit, apply and undo")
            return
        }
        if angles {
            let ids = portrait.angleCameras
            precondition(ids.count == 3 && ids[0] == portrait.camera)
            let incomplete = Array(ids.dropLast())
            precondition(StudioScenePortrait.portraitAngles(in: scene, shots: incomplete).isEmpty)
            precondition(StudioScenePortrait.portraitAngles(in: scene, shots: ids + [ids[1]]).isEmpty)
            portrait.frame = 24
            portrait.region = .eyes
            try await press("angles")
            try await capture("Matched")
            precondition(portrait.threeViews && portrait.images.count == 3 && !portrait.ready)
            let saved = portrait.images
            for i in ids.indices {
                let image = saved[ids[i]]!
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                    .write(to: output.appending(path: "View-\(i).png"))
            }
            try await press("angle.2")
            try await capture("Profile")
            precondition(portrait.camera == ids[2] && portrait.image === saved[ids[2]])
            portrait.set(8, 0.15)
            try await capture("Sculpt")
            precondition(portrait.ready && ids.allSatisfy { portrait.images[$0] !== saved[$0] })
            try await press("angle.1")
            try await press("original")
            try await capture("Original")
            precondition(portrait.image === saved[ids[1]] && !portrait.ready)
            try await press("original")
            try await capture("Changed")
            precondition(portrait.ready && portrait.camera == ids[1])
            precondition(editor.committedSnapshot.semanticHash() == original)
            print("PASS matched shots, switching, staged edit and comparison without changing the scene")
            return
        }
        if orbit {
            portrait.page = .sculpt
            var target = [0.7, 0.9, 0.6, 0.35, 0.45, 0.55, 0.65]
            if regions {
                precondition(portrait.camera == scene.renderSettings.activeCameraID)
                precondition(portrait.baseCount == 14 && portrait.regions.count == 5)
                portrait.region = .eyes
                portrait.frame = 24
                precondition(portrait.sculptIndices == Array(3...8))
                try await capture("Eyes")
                portrait.set(1, 0.5)
                portrait.set(3, 0.1)
                portrait.set(4, 0.2)
                try await press("lock.3")
                try await press("reset")
                precondition(portrait.values[3] == 0.1 && portrait.values[4] == 1 && portrait.values[1] == 0.5)
                precondition(!portrait.canRestoreSculpt)
                try await press("lock.3")
                portrait.region = .nose
                precondition(portrait.sculptIndices == [1, 9, 11])
                portrait.reset()
                precondition(portrait.values[1] == 1 && portrait.values[3] == 0.1)
                portrait.region = .cheeks
                precondition(portrait.sculptIndices == [10, 12])
                target += [0.75, 0.85, 0.25, 0.52, 0.48, 0.77]
            } else {
                portrait.camera = portrait.cameras.first { scene.objects[$0]?.name.hasSuffix("Orbit") == true }!
                precondition(portrait.baseCount == 8 && initial[3...6].allSatisfy { $0 == 1 })
                try await capture("Eyes")
            }
            target.append(202.5)
            for i in target.indices { portrait.set(i, target[i]) }
            try await capture("Adjusted")
            precondition(portrait.ready && editor.committedSnapshot.semanticHash() == original)
            try await press("apply")
            let edited = editor.committedSnapshot
            let hash = edited.semanticHash()
            precondition(hash != original && edited.clips == scene.clips)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: edited, to: copy)
            let saved = try PackageReader().read(at: copy).snapshot
            let reopened = try StudioScenePortrait(DocumentEditorState(initialSnapshot: saved))
            precondition(!saved.isReadOnly && saved.semanticHash() == hash)
            precondition(zip(reopened.values, target).allSatisfy { abs($0 - $1) < 1e-7 })
            print("PASS orbit controls, undo, redo, reopen", hash)
            return
        }
        if tint {
            let actor = portrait.person
            let saved = portrait.appearance
            precondition(saved.strands?.tint == StudioPortraitAppearance.Tint())
            portrait.page = .hair
            portrait.frame = 24
            try await capture("Saved")
            try await press("copper")
            try await press("clearTint")
            precondition(!portrait.changed)
            try await press("honey")
            try await capture("Honey")
            let proposed = portrait.appearance
            precondition(proposed.strands?.tint?.roots == SIMD3<UInt8>(177, 147, 124))
            precondition(proposed.strands?.tint?.tips == SIMD3<UInt8>(255, 243, 225))
            precondition(portrait.ready)
            try await press("apply")
            let after = editor.committedSnapshot
            let hash = after.semanticHash()
            let host = scene.objects.values.first { $0.name == "01   Strand hair" }!
            let slots = Set(host.kind.meshData!.materialSlots.compactMap { $0 })
            precondition(hash != original && scene.objects == after.objects && scene.clips == after.clips)
            precondition(scene.propertyAnimation == after.propertyAnimation && scene.grooms == after.grooms)
            let images = Set(after.images.keys).subtracting(scene.images.keys)
            precondition(images.count == 1)
            let map = images.first!
            let resource = after.images[map]!
            let bytes = ColorService.decodeRGBA8(data: resource.encodedBytes, isSRGB: true)!.bytes
            precondition(bytes.prefix(4).elementsEqual([177, 147, 124, 255]))
            precondition(bytes.suffix(4).elementsEqual([255, 243, 225, 255]))
            for (id, m) in scene.materials {
                var check = m
                if slots.contains(id) {
                    check.baseColorTexture = TextureBinding(imageID: map, wrapS: .clampToEdge, wrapT: .clampToEdge)
                }
                precondition(check == after.materials[id])
            }
            var artist = after
            artist.materials[slots.first!]?.baseColorTexture?.wrapT = .repeat
            precondition(StudioPortraitAppearance(in: artist, person: actor).strands?.tint == nil)
            let refused = try? saved.edit(in: artist, person: actor)
            precondition(refused == nil)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(!reopened.isReadOnly && reopened.semanticHash() == hash)
            precondition(StudioPortraitAppearance(in: reopened, person: actor) == proposed)
            let clear = try saved.edit(in: reopened, person: actor)
            let restored = try DocumentReducer.apply(command: clear, to: reopened, selection: .init(),
                                                       nextRevision: reopened.revision).get().snapshot
            precondition(restored.materials == scene.materials && restored.grooms == scene.grooms)
            let again = try proposed.edit(in: restored, person: actor)
            let retinted = try DocumentReducer.apply(command: again, to: restored, selection: .init(),
                                                      nextRevision: restored.revision).get().snapshot
            // Opening a package populates originalRelativePath on each image.
            // Compare the rebind to that same open, then check the saved pixels against the original.
            precondition(retinted.materials == after.materials && retinted.images == reopened.images)
            precondition(retinted.images[map]?.encodedBytes == resource.encodedBytes)
            precondition(retinted.semanticHash() == hash)
            print("PASS root and tip samples, shared ramp, edited binding refusal, history, reopen and reuse", hash)
            return
        }
        if hair {
            let actor = portrait.person
            let initialLook = portrait.appearance
            let style = initialLook.strands!
            precondition(style.children == 1 && style.guideCount == 1420 && style.maxChildren == 10)
            portrait.page = .hair
            portrait.frame = 24
            var huge = style
            huge.children = style.maxChildren + 1
            portrait.styleHair(huge)
            precondition(!portrait.changed)
            var invalid = initialLook
            invalid.strands = huge
            let refused = try? invalid.edit(in: scene, person: actor)
            precondition(refused == nil)
            try await capture("Saved")
            try await press("silky")
            try await press("hairRestore")
            precondition(!portrait.changed)
            try await press("silky")
            try await capture("Silky")
            let proposed = portrait.appearance
            precondition(portrait.ready && proposed.strands?.count == 8520 && proposed.strands?.luster == 0.65)
            try await press("apply")
            let after = editor.committedSnapshot
            let hash = after.semanticHash()
            precondition(original != hash && scene.objects == after.objects && scene.clips == after.clips)
            precondition(scene.propertyAnimation?.curves == after.propertyAnimation?.curves)
            let host = scene.objects.values.first { $0.name == "01   Strand hair" }!
            let old = scene.grooms[host.id]!, next = after.grooms[host.id]!
            precondition(next.guides == old.guides && next.children == 5 && next.clump == 0.625)
            precondition(next.segmentCount == 255600 && next.shape.frizz == 0.06)
            let slots = Set(host.kind.meshData!.materialSlots.compactMap { $0 })
            for (id, m) in scene.materials {
                let updated = after.materials[id]!
                if slots.contains(id) {
                    precondition(m.baseColorFactor == updated.baseColorFactor)
                    precondition(updated.hairRoughness < m.hairRoughness && updated.roughnessFactor < m.roughnessFactor)
                } else { precondition(m == updated) }
            }
            var locked = scene
            locked.objects[host.id]?.locked = true
            let unsafe = try? proposed.edit(in: locked, person: actor)
            precondition(unsafe == nil)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(!reopened.isReadOnly && reopened.semanticHash() == hash)
            let actual = StudioPortraitAppearance(in: reopened, person: actor).strands!
            precondition(actual.count == 8520 && actual.luster == 0.65 && actual.flyaways == Double(Float(0.06)))
            let reset = try initialLook.edit(in: reopened, person: actor)
            let restored = try DocumentReducer.apply(command: reset, to: reopened, selection: .init(),
                                                       nextRevision: reopened.revision).get().snapshot
            precondition(restored.grooms == scene.grooms && restored.propertyAnimation == scene.propertyAnimation)
            for slot in slots {
                let m = scene.materials[slot]!, n = restored.materials[slot]!
                precondition(abs(m.roughnessFactor - n.roughnessFactor) < 1e-12)
                precondition(abs(m.hairRoughness - n.hairRoughness) < 1e-12)
            }
            print("PASS strands, guide identity, budget, locked hair, luster, undo, redo, reopen and restore", hash)
            return
        }
        if lips {
            let actor = portrait.person
            let slot = scene.objects[actor]!.kind.meshData!.materialSlots[6]!
            let originalLip = scene.materials[slot]!
            let saved = portrait.appearance
            precondition(saved.hasLipFinish && saved.lipTint == 0 && saved.lipGloss == 0)
            portrait.page = .appearance
            portrait.frame = 48
            try await capture("Base")
            try await press("lock.lipTint")
            portrait.adjust(.tint, to: 0.8)
            portrait.adjust(.gloss, to: -1.001)
            precondition(!portrait.changed)
            try await press("lock.lipTint")
            portrait.adjust(.tint, to: -0.45)
            portrait.adjust(.gloss, to: -0.6)
            try await capture("Matte")
            try await press("zero.lipTint")
            try await press("zero.lipGloss")
            precondition(portrait.appearance == saved)
            portrait.adjust(.tint, to: 0.68)
            portrait.adjust(.gloss, to: 0.55)
            try await capture("Rose")
            precondition(portrait.ready && editor.committedSnapshot.semanticHash() == original)
            try await press("original")
            try await capture("Compare")
            precondition(portrait.view.appearance == saved && !portrait.ready)
            try await press("original")
            try await capture("Restore")
            try await press("apply")
            let after = editor.committedSnapshot
            let edited = after.semanticHash()
            precondition(original != edited && scene.clips == after.clips && scene.objects == after.objects)
            precondition(scene.images == after.images && scene.grooms == after.grooms)
            let result = after.materials[slot]!
            precondition(result.baseColorFactor.y < originalLip.baseColorFactor.y && result.roughnessFactor < originalLip.roughnessFactor)
            var expected = originalLip
            expected.baseColorFactor = result.baseColorFactor
            expected.roughnessFactor = result.roughnessFactor
            precondition(result == expected && scene.materials.keys.allSatisfy {
                $0 == slot || scene.materials[$0] == after.materials[$0]
            })
            var artist = scene
            var duplicate = scene.objects[actor]!.kind.meshData!
            duplicate.materialSlots[5] = slot
            artist.objects[actor]?.kind = .mesh(duplicate)
            var unsafe = StudioPortraitAppearance(in: artist, person: actor)
            precondition(!unsafe.hasLipFinish)
            unsafe.lipGloss = 0.5
            let denied = try? unsafe.edit(in: artist, person: actor)
            precondition(denied == nil)
            artist = scene
            artist.propertyAnimation = PropertyAnimation(drivers: [
                PropertyDriver(target: AnimatedPath(slot.rawValue, .roughness), expression: "0.4")])
            precondition(!StudioPortraitAppearance(in: artist, person: actor).hasLipFinish)
            let track = PropertyCurve(clipID: scene.renderSettings.activeClipID!,
                                      target: AnimatedPath(slot.rawValue, .baseGreen),
                                      keys: [Keyframe(tick: 0, value: .scalar(0.5))])
            artist.propertyAnimation = PropertyAnimation(curves: [track])
            precondition(!StudioPortraitAppearance(in: artist, person: actor).hasLipFinish)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == edited)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            let look = StudioPortraitAppearance(in: reopened, person: actor)
            precondition(!reopened.isReadOnly && reopened.semanticHash() == edited && look == portrait.appearance)
            let reset = try saved.edit(in: reopened, person: actor)
            let back = try DocumentReducer.apply(command: reset, to: reopened, selection: .init(),
                                                 nextRevision: reopened.revision).get().snapshot
            let restored = back.materials[slot]!
            precondition(simd_length(restored.baseColorFactor - originalLip.baseColorFactor) < 1e-12 &&
                         abs(restored.roughnessFactor - originalLip.roughnessFactor) < 1e-12)
            precondition(back.propertyAnimation == scene.propertyAnimation)
            print("PASS lip pigment and gloss, locks, maps, refusal, isolation, history, reopen and reversal", edited)
            return
        }
        if irises {
            let old = portrait.initialAppearance
            let actor = portrait.person
            let slot = scene.objects[actor]!.kind.meshData!.materialSlots[5]!
            precondition(old.irisColor != nil)
            portrait.page = .appearance
            portrait.frame = 24
            portrait.camera = portrait.angleCameras[0]
            portrait.tintIris([1.01, 0.3, 0])
            precondition(!portrait.changed)
            try await capture("Saved")
            try await press("lock.irisColor")
            portrait.tintIris(.zero)
            precondition(!portrait.changed)
            try await press("lock.irisColor")
            try await press("iris.Umber")
            try await press("restoreIris")
            precondition(!portrait.changed)
            try await press("iris.Hazel")
            precondition(portrait.appearance.irisColor == SIMD3(0.204, 0.144, 0.052))
            try await capture("Hazel")
            precondition(portrait.ready)
            try await press("apply")
            let after = editor.committedSnapshot
            let edited = after.semanticHash()
            precondition(original != edited && scene.clips == after.clips && scene.objects == after.objects)
            precondition(scene.propertyAnimation == after.propertyAnimation && scene.images == after.images)
            let material = after.materials[slot]!
            var expected = scene.materials[slot]!
            expected.baseColorFactor = SIMD4(0.204, 0.144, 0.052, 1)
            expected.emissiveFactor = SIMD3(0.204, 0.144, 0.052) * 0.83 + SIMD3(0.018, 0.018, 0.017)
            precondition(material == expected && scene.materials.keys.allSatisfy {
                $0 == slot || scene.materials[$0] == after.materials[$0]
            })
            var artist = scene
            artist.materials[slot]?.emissiveFactor = .zero
            var unsafe = StudioPortraitAppearance(in: artist, person: actor)
            precondition(unsafe.irisColor == nil)
            unsafe.irisColor = .one
            let refused = try? unsafe.edit(in: artist, person: actor)
            precondition(refused == nil)
            artist = scene
            var duplicate = scene.objects[actor]!.kind.meshData!
            duplicate.materialSlots[6] = slot
            artist.objects[actor]?.kind = .mesh(duplicate)
            precondition(StudioPortraitAppearance(in: artist, person: actor).irisColor == nil)
            artist = scene
            let driven = PropertyDriver(target: AnimatedPath(slot.rawValue, .emissionBlue), expression: "0.1")
            artist.propertyAnimation = PropertyAnimation(drivers: [driven])
            precondition(StudioPortraitAppearance(in: artist, person: actor).irisColor == nil)
            let track = PropertyCurve(clipID: scene.renderSettings.activeClipID!,
                                      target: AnimatedPath(slot.rawValue, .baseRed),
                                      keys: [Keyframe(tick: 0, value: .scalar(0.5))])
            artist.propertyAnimation = PropertyAnimation(curves: [track])
            precondition(StudioPortraitAppearance(in: artist, person: actor).irisColor == nil)
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == edited)
            _ = try PackageWriter().write(snapshot: after, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == edited && !reopened.isReadOnly)
            precondition(StudioPortraitAppearance(in: reopened, person: actor) == portrait.appearance)
            print("PASS iris, locks, restore, artist protection, undo, redo, reopen", edited)
            return
        }
        if checkLook {
            portrait.page = .appearance
            portrait.camera = portrait.cameras.first { scene.objects[$0]?.name.hasSuffix("Face") == true }!
            let id = portrait.person
            let baseline = portrait.appearance
            precondition(baseline.age == 0 && baseline.skinTone == 0)
            portrait.adjust(.age, to: .infinity)
            portrait.adjust(.tone, to: -1.01)
            precondition(!portrait.changed)
            try await capture("Baseline")
            try await press("lock.age")
            portrait.adjust(.age, to: 0.75)
            precondition(!portrait.changed)
            try await press("lock.age")
            portrait.adjust(.age, to: -0.9)
            portrait.adjust(.tone, to: 0.45)
            try await Task.sleep(for: .milliseconds(250))
            try await press("zero.skinTone")
            precondition(portrait.appearance.age == -0.9 && portrait.appearance.skinTone == 0)
            try await press("zero.age")
            precondition(!portrait.changed)
            portrait.adjust(.age, to: 0.75)
            portrait.adjust(.tone, to: -0.2)
            try await Task.sleep(for: .milliseconds(250))
            try await press("original")
            precondition(portrait.view.appearance == baseline && !portrait.ready)
            try await press("original")
            try await press("refine")
            try await capture("Appearance")
            precondition(portrait.ready && editor.committedSnapshot.semanticHash() == original)
            try await press("apply")
            let edited = editor.committedSnapshot
            let fit = StudioPortraitAppearance(in: edited, person: id)
            precondition(fit.age == 0.75 && fit.skinTone == -0.2)
            precondition(edited.clips == scene.clips && edited.skeletons == scene.skeletons && edited.meshes == scene.meshes)
            let prior = scene.objects[id]!.kind.meshData!
            let body = edited.objects[id]!.kind.meshData!
            precondition(body.shapeKeys.dropLast().elementsEqual(prior.shapeKeys) && body.skinBinding == prior.skinBinding)
            precondition(body.shapeKeys.last?.weight == 0.75 && body.shapeKeys.last?.id == StudioPortraitAppearance.reliefID(id))
            let skin = prior.materialSlots[0]!, lips = prior.materialSlots[6]!
            let oldSkin = scene.materials[skin]!.baseColorTexture!.imageID
            let oldLips = scene.materials[lips]!.baseColorTexture!.imageID
            let newSkin = edited.materials[skin]!.baseColorTexture!.imageID
            precondition(newSkin != oldSkin && edited.images[oldSkin] == scene.images[oldSkin])
            precondition(edited.materials[lips]!.baseColorTexture!.imageID == (oldLips == oldSkin ? newSkin : oldLips))
            let hash = edited.semanticHash()
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == hash)
            _ = try PackageWriter().write(snapshot: edited, to: copy)
            let saved = try PackageReader().read(at: copy).snapshot
            let savedEditor = DocumentEditorState(initialSnapshot: saved)
            let reopened = try StudioScenePortrait(savedEditor)
            precondition(!saved.isReadOnly && reopened.appearance == fit && saved.semanticHash() == hash)
            func changed(_ base: DocumentSnapshot, _ next: StudioPortraitAppearance) throws -> DocumentSnapshot {
                let change = try next.edit(in: base, person: id)
                return try DocumentReducer.apply(command: change, to: base, selection: .init()).get().snapshot
            }
            var tone = fit
            tone.skinTone = 1
            let changedTone = try changed(saved, tone)
            precondition(changedTone.images == saved.images && changedTone.objects == saved.objects)
            var younger = tone
            younger.age = -1
            let changedAge = try changed(changedTone, younger)
            precondition(changedAge.images.count == saved.images.count)
            let reset = try changed(changedAge, baseline)
            precondition(StudioPortraitAppearance(in: reset, person: id) == baseline)
            for (key, original) in scene.materials {
                let actual = reset.materials[key]!
                precondition(actual.baseColorTexture == original.baseColorTexture)
                // The input's transparent brows still cache the master color.
                // Every document edit resolves that link against the fitted scalp.
                var expected = original.baseColorFactor
                precondition(actual.colorLink == original.colorLink)
                if let link = original.colorLink {
                    precondition(link.shade == ColorLink.brows && original.baseColorFactor.w == 0)
                    let source = scene.materials[link.material]!
                    for i in 0..<3 { expected[i] = source.baseColorFactor[i] * link.shade }
                }
                for i in 0..<4 {
                    precondition(abs(actual.baseColorFactor[i] - expected[i]) < 1e-10, original.name)
                }
                precondition(abs(actual.roughnessFactor-original.roughnessFactor) < 1e-10)
            }
            var invalid = fit
            invalid.skinTone = .nan
            precondition((try? invalid.edit(in: saved, person: id)) == nil)
            print("PASS appearance, native controls, lock, compare, apply, undo, redo, reopen, independence and reset", hash)
            return
        }
        if photos {
            try await capture("Import")
            try await press("fit")
            for _ in 0..<600 where portrait.loading { try await Task.sleep(for: .milliseconds(100)) }
            if let error = portrait.photoError { throw PolyCoreError.invalidOperation(error) }
            precondition(portrait.photoIndices.count == 4 && portrait.values == initial + [1,1,1,1])
            try await capture("Fit")
            try await press("lock.4")
            try await press("base")
            precondition(!portrait.canFit && portrait.values == initial + [1,0,0,0])
            try await press("lock.4")
            try await press("full")
            try await press("original")
            precondition(!portrait.ready && portrait.view.weights == initial + [0,0,0,0])
            try await press("original")
            portrait.camera = portrait.cameras.first { scene.objects[$0]?.name.hasSuffix("Face") == true }!
            try await press("refine")
            try await capture("Fitted")
            precondition(portrait.ready && editor.committedSnapshot.semanticHash() == original)
            try await press("apply")
            let fitted = editor.committedSnapshot
            let first = scene.objects[portrait.person]!.kind.meshData!
            let current = fitted.objects[portrait.person]!.kind.meshData!
            let extra = current.shapeKeys.suffix(4)
            precondition(extra.map(\.name) == StudioPhotoFit.names)
            precondition(Array(current.shapeKeys.dropLast(4)) == first.shapeKeys)
            precondition(scene.meshes == fitted.meshes && scene.skeletons == fitted.skeletons)
            precondition(first.skinBinding == current.skinBinding && fitted.clips == scene.clips)
            precondition(fitted.images == scene.images && fitted.referencePictures == scene.referencePictures)
            let touched = Set(extra.flatMap { $0.vertexDeltas.keys })
            print("Vertices moved", touched.count, "of", scene.meshes[first.meshID]!.vertexCount)
            let result = fitted.semanticHash()
            editor.performUndo()
            precondition(editor.committedSnapshot.semanticHash() == original)
            editor.performRedo()
            precondition(editor.committedSnapshot.semanticHash() == result)
            _ = try PackageWriter().write(snapshot: fitted, to: copy)
            let reopened = try PackageReader().read(at: copy).snapshot
            precondition(reopened.semanticHash() == result)
            let again = try StudioScenePortrait(DocumentEditorState(initialSnapshot: reopened))
            precondition(again.frontPhoto == nil && again.sidePhoto == nil && again.photoPage)
            precondition(again.values == initial + [1,1,1,1])
            print("PASS • native photo import, comparison, locks, apply, undo, redo and reopen", result)
            fflush(nil)
            // Separate automation fixture. A script can only use pictures
            // the author has already imported into the scene.
            let photos = try zip(["Front", "Side"], CommandLine.arguments.suffix(2)).map { name, path in
                let image = try ReferenceImageFile.load(from: URL(fileURLWithPath: path))
                return (ReferencePicture(name: name, imageID: image.id, size: SIMD2(1,1), isVisible: false), image)
            }
            let add = try ReferencePicture.add(photos, in: scene)
            let fixture = try DocumentReducer.apply(command: add, to: scene, selection: .init()).get().snapshot
            _ = try PackageWriter().write(snapshot: fixture, to: output.appending(path: "references.macpoly"))
            return
        }
        try await capture("Raster")
        try await press("refine")
        precondition(portrait.refined)
        try await capture("Studio")
        portrait.set(3, 183)
        portrait.set(3, 211)
        portrait.set(3, .nan)
        precondition(portrait.values == initial)
        portrait.set(3, 210)
        try await capture("Depth")
        try await press("refine")
        try await capture("Long")
        try await press("lock.3")
        portrait.set(3, 184)
        portrait.set(1, 0.75)
        try await press("lock.1")
        portrait.set(1, 0)
        portrait.set(0, 0)
        try await press("reset")
        precondition(portrait.values == [1, 0.75, initial[2], 210])
        try await press("lock.3")
        try await press("lock.1")
        portrait.reset()
        portrait.set(2, .nan)
        portrait.set(2, 1.2)
        precondition(portrait.values == initial)
        for i in proposed.indices { portrait.set(i, proposed[i]) }
        try await press("original")
        precondition(portrait.view.weights == initial && !portrait.ready)
        try await press("original")
        precondition(portrait.view.weights == proposed)
        try await capture("Edited")
        let raster = portrait.image
        try await press("original")
        try await capture("Before")
        try await press("original")
        // The identical image instance must be available without a render.
        precondition(portrait.image === raster && portrait.displayed == portrait.view)
        try await press("refine")
        try await capture("Sculpt")
        portrait.camera = portrait.cameras.first { scene.objects[$0]?.name.hasSuffix("Face") == true }!
        portrait.frame = 80
        try await capture("Smile")
        precondition(editor.committedSnapshot.semanticHash() == original && portrait.ready)
        let pending = try StudioScenePortrait(editor)
        try await press("apply")
        let edited = editor.committedSnapshot
        let after = try StudioScenePortrait(editor)
        precondition(after.values.count == proposed.count && zip(after.values, proposed).allSatisfy { abs($0 - $1) < 1e-8 } && pending.stale && !pending.apply())
        let result = edited.semanticHash()
        precondition(result != original)
        editor.performUndo()
        precondition(editor.committedSnapshot.semanticHash() == original)
        editor.performRedo()
        precondition(editor.committedSnapshot.semanticHash() == result)
        _ = try PackageWriter().write(snapshot: edited, to: copy)
        let reopened = try PackageReader().read(at: copy).snapshot
        precondition(reopened.semanticHash() == result)
        print("PASS • preview, locks, reset, original, apply, stale edit, undo/redo and reopen", result)
    }
}
