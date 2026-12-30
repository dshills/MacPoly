import PolyEvaluation
import Foundation
import PolyCore
import PolyStorage
import simd
for who in CommandLine.arguments.dropFirst() {
 guard let base = ProcessInfo.processInfo.environment["PORTRAITS"] else { fatalError("Set PORTRAITS to the local Studio library") }
 var a = try PackageReader().read(at:URL(fileURLWithPath:base+"/"+who+".macpoly")).snapshot
 print(who,a.grooms.count,a.images.count)
 for (id,var o) in a.objects {
  guard case .mesh(var m)=o.kind else {continue}
  let mesh=a.meshes[m.meshID]!
  if !m.shapeKeys.isEmpty {
    let expression: [String:Double]
    switch who {
      case "Priya": expression=["Corner pull L":0.18,"Corner pull R":0.08,"Cheek lift L":0.11,"Brow lift R":0.15,"Blink":0.043,"Jaw open":0.035,"Look leftward":0.19]
      case "Kenji": expression=["Look down":0.38,"Smile":0.19,"Cheek lift R":0.15,"Jaw open":0.10]
      case "Amara": expression=["Brow lift L":0.19,"Look leftward":0.22,"Smile":0.31,"Cheek lift R":0.12]
      default: expression=["Look down":0.6,"Blink":0.21,"Jaw open":0.16]
    }
    for i in m.shapeKeys.indices {if let val=expression[m.shapeKeys[i].name] { m.shapeKeys[i].weight=m.shapeKeys[i].limited(val) }}
    let result=SkinningEvaluator.deformMesh(baseMesh:mesh,meshWorldMatrix:matrix_identity_double4x4,shapeKeys:m.shownShapeKeys(),skinBinding:nil,evaluatedSkeleton:nil,pose:EvaluatedPose())
    print(who,mesh.faces.count,m.shapeKeys.count,result.meshID==mesh.meshID)
    precondition(result.meshID==mesh.meshID)
    a.meshes[m.meshID]=result
    m.shapeKeys=[];m.faceControls=[];m.blinking=nil
  }
  o.kind = .mesh(m)
  a.objects[id]=o
 }
 a.clips=[:];a.renderSettings.activeClipID=nil
 _ = try PackageWriter().write(snapshot:a,to:URL(fileURLWithPath:"Cast-"+who+".macpoly"))
}
