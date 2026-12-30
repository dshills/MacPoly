import SwiftUI
import AppKit
import PolyCore
import PolyStorage
import PolyEvaluation
@testable import MacPoly

@main @MainActor struct SkinLightProof {
 static func main() async throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let args=CommandLine.arguments
    let url=URL(fileURLWithPath:args[1])
    let folder=URL(fileURLWithPath:args[2])
    let label=args[3]
    let model=try PackageReader().read(at:url)
    let s=model.snapshot
    let editor=DocumentEditorState(initialSnapshot:s)
    guard let id = StudioScenePortrait.target(in: editor) else { fatalError("Missing head") }
    let pane = try StudioScenePortrait(editor)
    let output = folder.appendingPathComponent(label + ".macpoly")
    precondition(!FileManager.default.fileExists(atPath: output.path))
    let original = s.semanticHash()
    pane.page = .skin
    let start = pane.initialSkinLightMode
    let choice: PortraitSkinLight.Mode = start == .detail ? .softLids : .detail
    precondition((start == .source || start == .detail) && !pane.changed)
    pane.setSkinLightMode(choice)
    let modified = pane.view
    precondition(modified.skinLightMode == choice && pane.changed)
    pane.setSkinLightMode(.even)
    precondition(!modified.sameEdit(as: pane.view) && pane.view.skinLightMode == .even)
    pane.setSkinLightMode(choice)
    pane.comparing = true
    pane.setSkinLightMode(.even)
    precondition(pane.view.skinLightMode == start && !modified.sameEdit(as: pane.view))
    pane.comparing = false
    precondition(pane.changed && modified == pane.view)
    pane.resetSkin()
    precondition(!pane.changed)
    pane.setSkinLightMode(choice)
    let triple = pane.angleCameras.count == 3
    if triple { pane.camera = pane.angleCameras[0] }
    pane.frame = 0
    pane.threeViews = triple
    await pane.preview(pane.view)
    if let issue=pane.problem {print(issue);exit(1)}
    guard pane.ready && pane.frames.count == (triple ? 3 : 1) else {print("preview not ready",pane.frames.count);exit(1)}
    if args.count>4 {
        let host=NSHostingView(rootView:StudioScenePortraitView(portrait:pane).environment(\.colorScheme,.dark))
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:810,height:608),styleMask:[.borderless],backing:.buffered,defer:false)
        win.appearance=NSAppearance(named:.darkAqua)
        win.contentView=host
        win.setFrameOrigin(NSPoint(x:-5000,y:-5000))
        win.orderFrontRegardless()
        try await Task.sleep(for:.milliseconds(650))
        host.layoutSubtreeIfNeeded()
        win.display()
        let bounds=host.bounds
        let buffer=host.bitmapImageRepForCachingDisplay(in:bounds)!
        host.cacheDisplay(in:bounds,to:buffer)
        try buffer.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(label+"-Studio.png"))
        win.orderOut(nil)
    }
    precondition(original==editor.committedSnapshot.semanticHash() && pane.apply())
    let edited=editor.committedSnapshot
    _ = try PackageWriter().write(snapshot: edited, to: output)
    let copy = try PackageReader().read(at: output)
    precondition(!copy.requiresRepair && copy.snapshot.semanticHash() == edited.semanticHash())
    precondition(edited.clips == s.clips)
    if args.count > 5 {
        let expected = try PackageReader().read(at: URL(fileURLWithPath:args[5])).snapshot
        precondition(edited.semanticHash() == expected.semanticHash())
    }
    precondition(edited.objects[id]==s.objects[id] && edited.grooms==s.grooms)
    print("Native base",edited.semanticHash());fflush(stdout)
    editor.performUndo();precondition(editor.committedSnapshot.semanticHash()==original)
    editor.performRedo();precondition(editor.committedSnapshot.semanticHash()==edited.semanticHash())
    let reopened = try StudioScenePortrait(DocumentEditorState(initialSnapshot: copy.snapshot))
    precondition(reopened.initialSkinLightMode == choice && !reopened.changed)
    print(label, pane.frames.count, "camera previews, reset, comparison, Apply, undo, redo passed")
 }
}
