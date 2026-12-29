import SwiftUI
import AppKit
import PolyCore
import PolyStorage
import PolyEvaluation
@testable import MacPoly

@main @MainActor struct EyesProof {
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
    let original=s.semanticHash()
    if args[3]=="legacy" {
        precondition(pane.initialEyes==nil && pane.initialSkin != nil)
        print("Legacy mapped skin remains available without eye controls")
        return
    }
    guard let base=pane.initialEyes else {print("Missing eye controls");exit(1)}
    var shared=s
    let other=s.objectOrder.first(where: { $0 != id && s.objects[$0]?.kind.meshData != nil })!
    var mesh=shared.objects[other]!.kind.meshData!
    mesh.materialSlots.append(base.hasCornea ? base.optics.id : base.pupil.id)
    shared.objects[other]!.kind = .mesh(mesh)
    precondition(StudioScenePortrait.EyeFinish(in:shared,person:id)==nil)
    pane.page = .eyes
    pane.setEye(.index,0.99)
    pane.setEye(.whites,1.01)
    pane.setEye(.roughness,.nan)
    precondition(!pane.changed)
    pane.setEye(.index,1.38)
    precondition(pane.changed)
    pane.resetEyes()
    precondition(!pane.changed)
    pane.setEye(.index,1.32)
    pane.setEye(.roughness,0.12)
    pane.setEye(.whites,0.84)
    let modified=pane.view
    pane.comparing=true
    pane.setEye(.index,1.1)
    precondition(pane.view.eyes==base && !modified.sameEdit(as:pane.view))
    pane.comparing=false
    precondition(pane.changed && modified==pane.view)
    var expected=base
    if data.materialSlots.count >= 13 {
        precondition(base.hasCornea && base.optics.id==data.materialSlots[12])
        precondition(base.optics.transmissionFactor==1 && base.optics.ior==1.376)
        precondition(base.iris.normalTexture==nil && base.pupil.normalTexture==nil)
        precondition(StudioScenePortrait.EyeControl.index.read(modified.eyes!)==1.32)
        precondition(StudioScenePortrait.EyeControl.roughness.read(modified.eyes!)==0.12)
        expected.materials[3].ior=1.32
        expected.materials[3].roughnessFactor=0.12
        var opaque=s
        opaque.materials[base.optics.id]!.transmissionFactor=0
        precondition(StudioScenePortrait.EyeFinish(in:opaque,person:id)==nil)
    } else {
        precondition(!base.hasCornea)
        expected.pupil.ior=1.32
        expected.iris.ior=1.32
        expected.pupil.roughnessFactor=0.12
        expected.iris.roughnessFactor=0.12
    }
    expected.sclera.baseColorFactor=[0.84,0.84,0.84,1]
    precondition(pane.eyes==expected)
    print("Mapped eyes, shared slot guard, invalid edits, reset and comparison passed",label);fflush(stdout)
    if args.count==4 {return}
    pane.camera=pane.angleCameras[0]
    pane.frame=Int(args[4])!
    pane.threeViews=true
    if base.hasCornea {
        pane.refined=true
        pane.finish = .oidnAgx
    }
    await pane.preview(pane.view)
    if let issue=pane.problem {print(issue);exit(1)}
    guard pane.ready && pane.frames.count==3 else {print("preview not ready",pane.frames.count);exit(1)}
    if base.hasCornea {
        precondition(pane.frames[pane.camera]!.image.width==640)
        print("Verified refractive path-traced primary preview")
    }
    if args.count>5 {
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
    precondition(expected.materials.allSatisfy { edited.materials[$0.id]==$0 } && edited.clips==s.clips)
    precondition(edited.objects[id]==s.objects[id] && edited.grooms==s.grooms)
    print("Native base",edited.semanticHash());fflush(stdout)
    editor.performUndo();precondition(editor.committedSnapshot.semanticHash()==original)
    editor.performRedo();precondition(editor.committedSnapshot.semanticHash()==edited.semanticHash())
    print(label,"3 live camera previews, Apply, undo, redo passed")
 }
}
