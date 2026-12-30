import AppKit
import PolyCore
import PolyEvaluation
import PolyStorage
import SwiftUI

@testable import MacPoly

@main @MainActor struct StudioProof {
  static func main() async throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let args = CommandLine.arguments
    let url = URL(fileURLWithPath: args[1])
    let folder = URL(fileURLWithPath: args[2])
    let label = args[3]
    let model = try PackageReader().read(at: url)
    let s = model.snapshot
    let editor = DocumentEditorState(initialSnapshot: s)
    let id = s.objectOrder.first!
    guard StudioScenePortrait.target(in: editor) == id else {
      print("No target")
      exit(1)
    }
    let pane = try StudioScenePortrait(editor)
    let data = s.objects[id]!.kind.meshData!
    let names = data.shapeKeys.map(\.name)
    let keys = pane.keys
    let animated = Set(
      s.clips.values.flatMap(\.tracks).compactMap { track -> ShapeKeyID? in
        if case .shapeKeyWeight(let body, let shape) = track.target, body == id { return shape }
        return nil
      })
    precondition(!pane.isStudy && !pane.usesIonaControls && !pane.supportsPhotos)
    let expected = [
      "Jaw width", "Chin projection", "Chin breadth", "Malar volume",
      "Nose projection", "Alar width", "Mouth width", "Lip fullness",
    ]
    precondition(keys.map(\.name) == expected && keys.allSatisfy { !animated.contains($0.id!) })
    precondition(pane.angleCameras.count == 3 && animated.count == 5 && names.count == 14)
    precondition(pane.photoIndices.isEmpty && s.shownClip?.tracks.count == 21)
    func check(_ visible: [String], _ change: (inout [ShapeKey]) -> Void) {
      var scene = s
      var sample = data
      change(&sample.shapeKeys)
      scene.objects[id]!.kind = .mesh(sample)
      let matched = StudioPortraitFoundation.authoredSculpts(in: scene, person: id)
      precondition(matched.map(\.name) == visible.map { "Portrait • " + $0 })
    }
    let rest = Array(expected.dropFirst())
    check(rest) { $0[0].isMuted = true }
    check(rest) { $0[0].basis = $0[1].id }
    check(rest) { $0[0].name = "Portrait • " }
    check(rest) { $0[0].name = "Jaw width" }
    check(rest) { $0[0].vertexDeltas.removeAll() }
    check(rest) { $0[0].range = -2...2 }
    check(rest) { $0.append(ShapeKey(name: $0[0].name)) }
    check([]) { $0[1].isSolo = true }
    check(expected) { $0[0].range = 0...1 }
    check(expected) { k in
      let track = k.firstIndex { animated.contains($0.id) }!
      k[track].name = "Portrait • Blink"
    }
    let target = "Jaw width"
    pane.region = .profile
    pane.refined = true
    let i = keys.firstIndex { $0.name == target }!
    let j = i
    pane.enterNumber(j)
    pane.numberText = "-101"
    precondition(pane.parsedNumber == nil)
    pane.numberText = "-15"
    pane.acceptNumber(j)
    precondition(pane.values[j] == -0.15)
    pane.region = .profile
    pane.reset()
    precondition(!pane.changed)
    pane.region = .profile
    precondition(pane.sculptIndices.contains(i))
    pane.set(i, 1.01)
    precondition(!pane.changed)
    pane.locked.insert(i)
    pane.set(i, 0.65)
    precondition(!pane.changed)
    pane.locked.remove(i)
    pane.set(i, 0.65)
    precondition(pane.changed)
    let original = s.semanticHash()
    print(
      label, keys.count, "independent controls in", pane.regions.map(\.rawValue),
      "21 tracks preserved. Signed input, reset, locking and refusals passed.")
    fflush(stdout)
    if args.count == 4 { return }
    pane.camera = pane.angleCameras[0]
    pane.frame = Int(args[4])!
    pane.threeViews = true
    await pane.preview(pane.view)
    if let issue = pane.problem {
      print(issue)
      exit(1)
    }
    guard pane.ready && pane.frames.count == 3 else {
      print("preview not ready", pane.frames.count)
      exit(1)
    }
    if args.count > 5 {
      pane.region = .profile
      let host = NSHostingView(
        rootView: StudioScenePortraitView(portrait: pane).environment(\.colorScheme, .dark))
      let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 810, height: 608), styleMask: [.borderless],
        backing: .buffered, defer: false)
      win.appearance = NSAppearance(named: .darkAqua)
      win.contentView = host
      win.setFrameOrigin(NSPoint(x: -5000, y: -5000))
      win.orderFrontRegardless()
      try await Task.sleep(for: .milliseconds(650))
      host.layoutSubtreeIfNeeded()
      win.display()
      let bounds = host.bounds
      let buffer = host.bitmapImageRepForCachingDisplay(in: bounds)!
      host.cacheDisplay(in: bounds, to: buffer)
      try buffer.representation(using: .png, properties: [:])!.write(
        to: folder.appendingPathComponent(label + "-Studio.png"))
      win.orderOut(nil)
    }
    for shot in pane.angleCameras {
      let image = pane.frames[shot]!.image
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
      try png.write(to: folder.appendingPathComponent(label + "-" + s.objects[shot]!.name + ".png"))
    }
    precondition(original == editor.committedSnapshot.semanticHash() && pane.apply())
    let edited = editor.committedSnapshot
    var reference = data.shapeKeys
    let index = reference.firstIndex { $0.id == keys[i].id }!
    reference[index].weight = 0.65
    precondition(
      edited.objects[id]!.kind.meshData!.shapeKeys == reference && edited.clips == s.clips)
    precondition(edited.propertyAnimation == s.propertyAnimation && edited.grooms == s.grooms)
    let copy = folder.appendingPathComponent("Saved.macpoly")
    _ = try PackageWriter().write(snapshot: edited, to: copy)
    let back = try PackageReader().read(at: copy)
    precondition(!back.requiresRepair && back.snapshot.semanticHash() == edited.semanticHash())
    print("Native base", edited.semanticHash())
    fflush(stdout)
    editor.performUndo()
    precondition(editor.committedSnapshot.semanticHash() == original)
    editor.performRedo()
    precondition(editor.committedSnapshot.semanticHash() == edited.semanticHash())
    print(label, "3 live camera previews, Apply, undo, redo passed")
  }
}
