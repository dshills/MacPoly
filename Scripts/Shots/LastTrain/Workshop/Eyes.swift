import Foundation
import PolyCore
import PolyStorage
for who in ["Priya","Amara","Kenji","Evan"]{
 let d=try PackageReader().read(at:URL(fileURLWithPath:"Cast-"+who+".macpoly")).snapshot
 let o=d.objects.values.first{$0.name=="Head II"}!
 guard case .mesh(let m)=o.kind else{continue}
 let h=d.meshes[m.meshID]!,c=h.corners
 let verts=Dictionary(uniqueKeysWithValues:h.vertices.map{ ($0.id,SIMD3<Double>($0.position.x,$0.position.y,$0.position.z)) })
 var points=[String:[SIMD3<Double>]]()
 let names=m.materialSlots.map{d.materials[$0!]!.name}
 for f in h.faces {
    let key=names[Int(f.materialSlot)]
    if !["Pupil","Iris","Cornea","Sclera","Lash","Tear film","Complexion"].contains(key){continue}
    for j in f.cornerStart..<(f.cornerStart+f.cornerCount) {
       let p=verts[c[Int(j)].vertexID]!
       if key != "Complexion" || (abs(p.x)>0.014 && abs(p.x)<0.061 && abs(p.y)<0.024 && p.z>0.046){ points[key,default:[]].append(p) }
    }
 }
 // Selection along the lid uses nearest x. Resolve ties before taking a sample.
 let ordered = points.mapValues { samples in
    Set(samples).sorted { a, b in (a.x, a.y, a.z) < (b.x, b.y, b.z) }
 }
 let encoder = JSONEncoder()
 encoder.outputFormatting = [.sortedKeys]
 try encoder.encode(ordered).write(to:URL(fileURLWithPath:who+"-eyes.json"))
}
