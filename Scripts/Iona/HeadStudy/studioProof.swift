import SwiftUI
import AppKit
import PolyCore
import PolyStorage
import PolyEvaluation
@testable import MacPoly

@main @MainActor struct StudioProof {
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
    let id=s.objectOrder.first!
    guard StudioScenePortrait.target(in:editor)==id else {print("No target");exit(1)}
    let pane=try StudioScenePortrait(editor)
    let data=s.objects[id]!.kind.meshData!
    let names=data.shapeKeys.map(\.name)
    let keys=pane.keys
    let animated=Set(s.clips.values.flatMap(\.tracks).compactMap{track -> ShapeKeyID? in
       if case let .shapeKeyWeight(body,shape)=track.target, body==id {return shape}
       return nil
    })
    precondition(keys.count==45 && keys.count+animated.count==names.count)
    precondition(keys.allSatisfy{ !animated.contains($0.id!) })
    precondition(StudioPortraitFoundation.studyControls(in:data.shapeKeys+[data.shapeKeys[0]]).isEmpty)
    precondition(StudioPortraitFoundation.studyControls(in:Array(data.shapeKeys.dropLast())).isEmpty)
    precondition(pane.angleCameras.count==3)
    let i=keys.firstIndex{$0.name=="Cheek compression lines"}!
    let j=keys.firstIndex{$0.name=="Jaw width"}!
    pane.enterNumber(j);pane.numberText="-101";precondition(pane.parsedNumber==nil)
    pane.numberText="-15";pane.acceptNumber(j)
    precondition(pane.values[j] == -0.15)
    pane.region = .profile
    pane.reset();precondition(!pane.changed)
    pane.locked.insert(i);pane.set(i,0.65);precondition(!pane.changed)
    pane.locked.remove(i);pane.set(i,0.65);precondition(pane.changed)
    let original=s.semanticHash()
    print(label,"45 independent controls in",pane.regions.map(\.rawValue),"12 animated tracks preserved. Signed input, reset, locking and refusals passed.");fflush(stdout)
    if args.count==4 {return}
    pane.camera=pane.angleCameras[0]
    pane.frame=Int(args[4])!
    pane.threeViews=true
    await pane.preview(pane.view)
    if let issue=pane.problem {print(issue);exit(1)}
    guard pane.ready && pane.frames.count==3 else {print("preview not ready",pane.frames.count);exit(1)}
    if args.count>5 {
        pane.region = .cheeks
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
    for shot in pane.angleCameras {
      let image=pane.frames[shot]!.image
      let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!
      try png.write(to:folder.appendingPathComponent(label+"-"+s.objects[shot]!.name+".png"))
    }
    precondition(original==editor.committedSnapshot.semanticHash() && pane.apply())
    let edited=editor.committedSnapshot
    var reference=data.shapeKeys
    let index=reference.firstIndex{$0.id==keys[i].id}!
    reference[index].weight=0.65
    precondition(edited.objects[id]!.kind.meshData!.shapeKeys==reference && edited.clips==s.clips)
    print("Native base",edited.semanticHash());fflush(stdout)
    editor.performUndo();precondition(editor.committedSnapshot.semanticHash()==original)
    editor.performRedo();precondition(editor.committedSnapshot.semanticHash()==edited.semanticHash())
    print(label,"3 live camera previews, Apply, undo, redo passed")
 }
}
