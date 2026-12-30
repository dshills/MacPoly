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
    let scan = args.contains("--scan")
    let contact = scan || args.contains("--contact")
    let finish = contact || args.contains("--finish")
    let target = scan ? "Scan relief" : finish ? "Brow finesse" : "Cheek compression lines"
    precondition(keys.count == (scan ? 54 : finish ? 53 : 45) && keys.count + animated.count + (contact ? 1 : 0) == names.count)
    if contact {
        let lid = data.shapeKeys.first { $0.name == "Lid contact" }!
        let blink = data.shapeKeys.first { $0.name == "Blink" }!
        let path = AnimatedPath(id.rawValue, .shapeWeight, element: lid.id.rawValue)
        let drivers = s.propertyAnimation!.drivers.filter { $0.target == path }
        precondition(drivers.count == 1 && drivers[0].variables["w"] ==
                     AnimatedPath(id.rawValue, .shapeWeight, element: blink.id.rawValue))
        precondition(!animated.contains(lid.id) && !keys.contains { $0.id == lid.id })
        let sample = AnimationEvaluator.evaluate(snapshot: s, clipID: s.shownClip!.id, frame: Int(args[4])!)
        let w = sample.shapeKeyWeights[blink.id] ?? 0
        let actual = sample.shapeKeyWeights[lid.id] ?? 0
        precondition(abs((3 + 5.35*w)*w*w*(1-w) - actual) < 1e-9)
        print("Blink", w, "Lid contact", actual)
    }
    if finish {
        let ordered = ["Brow finesse", "Eye • rest", "Surface • volume", "Surface • contour"] + (scan ? ["Scan relief"] : [])
        precondition(pane.baseCount == 45 + ordered.count && Array(keys[45..<pane.baseCount].map(\.name)) == ordered)
        precondition(pane.photoIndices.count == 4)
        let index = data.shapeKeys.firstIndex { $0.name == target }!
        func withoutTarget(_ alter: (inout MeshObjectData) -> Void) {
            var sample = s, mesh = data
            alter(&mesh)
            sample.objects[id]!.kind = .mesh(mesh)
            let rest = StudioPortraitFoundation.studyFinishControls(in: sample, person: id)
            precondition(rest.map(\.name) == ordered.filter { $0 != target })
        }
        withoutTarget { $0.shapeKeys[index].isMuted = true }
        withoutTarget { $0.shapeKeys[index].basis = data.shapeKeys[0].id }
        withoutTarget { $0.shapeKeys[index].range = -1...1 }
        withoutTarget { $0.shapeKeys.append(ShapeKey(name:target)) }
        withoutTarget { $0.shapeKeys[index].vertexDeltas.removeAll() }
        withoutTarget {
            let linked = $0.shapeKeys.firstIndex { animated.contains($0.id) }!
            $0.shapeKeys[index].name = "Other"
            $0.shapeKeys[linked].name = target
        }
    }
    pane.page = .sculpt
    precondition(keys.allSatisfy{ !animated.contains($0.id!) })
    precondition(StudioPortraitFoundation.studyControls(in:data.shapeKeys+[data.shapeKeys[0]]).isEmpty)
    precondition(StudioPortraitFoundation.studyControls(in:data.shapeKeys.filter { $0.name != "Helix span" }).isEmpty)
    precondition(pane.angleCameras.count==3)
    if scan { precondition(PortraitSkinLight(in: s, portrait: id) != nil) }
    let i=keys.firstIndex{$0.name==target}!
    let j=keys.firstIndex{$0.name=="Jaw width"}!
    pane.enterNumber(j);pane.numberText="-101";precondition(pane.parsedNumber==nil)
    pane.numberText="-15";pane.acceptNumber(j)
    precondition(pane.values[j] == -0.15)
    pane.region = .profile
    pane.reset();precondition(!pane.changed)
    pane.region = finish && !scan ? .eyes : .cheeks
    precondition(pane.sculptIndices.contains(i))
    pane.set(i,1.01); precondition(!pane.changed)
    pane.locked.insert(i);pane.set(i,0.65);precondition(!pane.changed)
    pane.locked.remove(i);pane.set(i,0.65);precondition(pane.changed)
    let original=s.semanticHash()
    print(label,keys.count,"independent controls in",pane.regions.map(\.rawValue),"12 animated tracks preserved. Signed input, reset, locking and refusals passed.");fflush(stdout)
    if args.count==4 {return}
    pane.camera=pane.angleCameras[0]
    pane.frame=Int(args[4])!
    pane.threeViews=true
    await pane.preview(pane.view)
    if let issue=pane.problem {print(issue);exit(1)}
    guard pane.ready && pane.frames.count==3 else {print("preview not ready",pane.frames.count);exit(1)}
    if args.count>5 {
        pane.region = finish && !scan ? .eyes : .cheeks
        let host=NSHostingView(rootView:StudioScenePortraitView(portrait:pane).environment(\.colorScheme,.dark))
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:810,height:608),styleMask:[.borderless],backing:.buffered,defer:false)
        win.appearance=NSAppearance(named:.darkAqua)
        win.contentView=host
        win.setFrameOrigin(NSPoint(x:-5000,y:-5000))
        win.orderFrontRegardless()
        try await Task.sleep(for:.milliseconds(650))
        host.layoutSubtreeIfNeeded()
        if scan {
            func revealEnd(of view: NSView) {
                if let scroll = view as? NSScrollView, let doc = scroll.documentView,
                   doc.bounds.height > scroll.contentSize.height {
                    let end = doc.isFlipped ? doc.bounds.height - scroll.contentSize.height : 0
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: end))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                for subview in view.subviews { revealEnd(of: subview) }
            }
            revealEnd(of: host)
            try await Task.sleep(for: .milliseconds(300))
        }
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
    precondition(edited.propertyAnimation == s.propertyAnimation)
    print("Native base",edited.semanticHash());fflush(stdout)
    editor.performUndo();precondition(editor.committedSnapshot.semanticHash()==original)
    editor.performRedo();precondition(editor.committedSnapshot.semanticHash()==edited.semanticHash())
    print(label,"3 live camera previews, Apply, undo, redo passed")
 }
}
