import PolyCore
import PolyStorage
import Foundation
struct Part: Decodable {var name:String;var slots:[String];var n:Int;var f:Int;var c:Int}
let args = CommandLine.arguments
func file(_ s:String) -> URL {URL(fileURLWithPath:s)}
var d = try PackageReader().read(at:file(args[1])).snapshot
func photo(_ path:String) throws -> TextureBinding {
    let img=ImageResource(name:path, format:path.hasSuffix(".png") ? .png : .jpeg, width:2048,height:2048,encodedBytes:try Data(contentsOf:file(path)))
    d.images[img.id]=img
    return TextureBinding(imageID:img.id)
}
let road=try photo("asphalt_track_diff.jpg"), grain=try photo("asphalt_track_nor_gl.jpg")
let wall=try photo("concrete_wall_005_diff.jpg"), bump=try photo("concrete_wall_005_nor_gl.jpg")
let atlas=try photo("Lettering.png")
let weather=try photo("Wear.png"), film=try photo("Film.png")
let serge=try photo("Serge.png"), sergeN=try photo("SergeNormal.png")
let knit=try photo("Knit.png"), knitN=try photo("KnitNormal.png")
let baseMeshes=d.meshes.count
for (id,var mat) in d.materials {
    if mat.name.hasPrefix("Tarmac") {
        mat.baseColorTexture=road
        mat.normalTexture=grain
        mat.normalScale=mat.name=="Tarmac dry" ? 0.47 : (mat.name=="Tarmac pool" ? 0.028 : 0.239)
        mat.metallicRoughnessTexture=film
        mat.roughnessFactor=0.435
        mat.metallicFactor=0.234
        mat.clearcoatFactor=0.295
        mat.clearcoatRoughness=0.11
        if mat.name=="Tarmac pool" {
            mat.clearcoatRoughness=0.064
            mat.clearcoatFactor=0.7
            mat.roughnessFactor=0.153
        }
    } else if mat.name=="Shopfront" {
        mat.transmissionFactor=0.969
        mat.ior=1.463
        mat.roughnessFactor=0.037
    } else if ["Skin","Palm","Chestnut","Knuckles","Nail"].contains(mat.name) {
        mat.subsurfaceFactor=0.21
        mat.subsurfaceColor=SIMD3(1.0,0.71,0.53)
        mat.normalTexture=sergeN
        mat.normalScale=0.103
        mat.clearcoatFactor=mat.name=="Nail" ? 0.42 : 0.12
        mat.clearcoatRoughness=0.27
    } else if mat.name=="Rain bead" {
        mat.transmissionFactor=0.9
        mat.ior=1.333
    } else if ["Gabardine","Twill","Denim","Apron","Indigo cloth","Taisho dye","Facing","Wool","Merino","Hem","Sleeving"].contains(mat.name) {
        let rib = ["Wool","Merino","Hem"].contains(mat.name)
        mat.baseColorTexture = rib ? knit : serge
        mat.normalTexture = rib ? knitN : sergeN
        mat.normalScale = rib ? 0.81 : 0.54
        mat.roughnessFactor = rib ? 0.86 : 0.57
        mat.metallicFactor = 0
        mat.sheenColor = rib ? SIMD3(0.21,0.09,0.08) : SIMD3(0.075,0.092,0.107)
        if mat.name=="Twill" || mat.name=="Gabardine" {mat.clearcoatFactor=0.12;mat.clearcoatRoughness=0.33}
    } else if ["Gabardine","Insulator","Taisho dye","Indigo cloth","Denim","Luggage","Waxed canvas","Apron","Twill","Wool"].contains(mat.name) {
        mat.baseColorTexture=weather
        mat.normalTexture=bump
        mat.normalScale=0.166
        mat.roughnessFactor = mat.name=="Luggage" ? 0.39 : 0.614
        mat.metallicFactor=0
        mat.sheenColor=SIMD3(0.049,0.047,0.043)
    } else if ["Enamel","Zinc","Anodized","Vermilion","Traffic","Smoked glass","Oxide","Rust","Thermoplastic","Luggage","Gabardine","Oil silk","Oil silk shadow","Carbon","Insulator","Waxed canvas","Indigo cloth","Taisho dye"].contains(mat.name) || mat.name.hasPrefix("Cedar") {
        mat.baseColorTexture=weather
        mat.metallicRoughnessTexture=film
        mat.roughnessFactor=min(1.0,mat.roughnessFactor*1.663)
        mat.normalTexture=bump
        mat.normalScale=mat.name=="Gabardine" ? 0.33 : 0.078
        if mat.name=="Oil silk" || mat.name=="Oil silk shadow" {mat.clearcoatFactor=0.52;mat.clearcoatRoughness=0.139}

    } else if mat.name.hasPrefix("Cement") {
        mat.baseColorTexture=wall
        mat.normalTexture=bump
        mat.normalScale=0.63
    } else if mat.name.hasPrefix("Print") {
        mat.baseColorTexture=atlas
        mat.emissiveTexture=atlas
    }
    d.materials[id]=mat
}
let parts = try JSONDecoder().decode([Part].self, from:Data(contentsOf:file("parts.json")))
let data = try Data(contentsOf:file("parts.bin"))
var offset=0
func read<T>(_ t:T.Type, _ n:Int) -> [T] {
    let stop=offset+MemoryLayout<T>.size*n
    defer {offset=stop}
    return data.withUnsafeBytes { Array($0[offset..<stop].bindMemory(to:T.self)) }
}
d.renderSettings.width=3200
d.renderSettings.height=4000
d.renderSettings.realistic=PathTracerSettings(samplesPerPixel:88,maxBounces:4,enableDenoiser:true,apertureFStop:6.3,focusDistance:9.13,overridesCameraFStop:true,overridesCameraFocusDistance:true)
let root = d.rootCollectionID
let folders = ["Noodle bar","Arcade","Transit","Street","Midnight"].map { CollectionNode(name:$0,parentID:root) }
for group in folders {
    d.collections[group.id] = group
    d.collections[root]!.childCollectionIDs.append(group.id)
}
for p in parts {
    let group = (folders.first(where:{ p.name.hasPrefix($0.name+" - ") }) ?? folders.last!).id
    let v=read(Float.self,3*p.n)
    let xyz=stride(from:0,to:v.count,by:3).map { SIMD3<Double>(Double(v[$0]),Double(v[$0+1]),Double(v[$0+2])) }
    let count=read(UInt32.self,p.f), index=read(UInt32.self,p.c), mat=read(UInt32.self,p.f), sm=read(UInt32.self,p.f)
    var tex:[SIMD2<Float>]? = nil
    if p.name.hasSuffix("lettering") {
        let uv=read(Float.self,2*p.c)
        tex = stride(from:0,to:uv.count,by:2).map { SIMD2(uv[$0],uv[$0+1]) }
    } else {
        let street=p.slots.contains(where:{$0.hasPrefix("Tarmac")})
        tex=index.map { i in
            let pt=xyz[Int(i)]
            if p.name.hasPrefix("Tailor") || p.name.contains("Night shift") || p.name.contains("Red umbrella") {
                return SIMD2<Float>(Float((pt.x+0.64*pt.z)/0.304), Float((pt.y+0.094*pt.z)/0.304))
            }
            if street {return SIMD2<Float>(Float(pt.x/4.4),Float(-pt.z/4.4))}
            return SIMD2<Float>(Float((pt.z+pt.x+0.018*pt.y)/1.28),Float((pt.y+0.093*pt.x)/1.28))
        }
    }
    var m=try MeshHandle.buildFromRaw(positions:xyz,faceCornerCounts:count,faceVertexIndices:index,cornerUVs:tex,faceMaterialSlots:mat).get().mesh
    let faces=m.faces
    precondition(faces.count==p.f)
    let ids=sm.indices.filter{sm[$0]>0}.map{faces[$0].id}
    if !ids.isEmpty {m=try m.setFaceAttributes(faceIDs:ids,smooth:true).get().mesh}
    let slots:[MaterialID?]=p.slots.map { name in d.materials.values.first{$0.name==name}!.id }
    let id=ObjectID()
    d.meshes[m.meshID]=m
    d.objects[id]=SceneObject(id:id,name:p.name,collectionID:group,parentID:nil,childOrder:d.collections[group]!.objectIDs.count,transform:.identity,kind:.mesh(MeshObjectData(meshID:m.meshID,materialSlots:slots)))
    d.objectOrder.append(id)
    d.collections[group]!.objectIDs.append(id)
    print(p.name,p.f)
}
struct Mark: Decodable { var who:String;var location:SIMD3<Double>;var angles:SIMD3<Double>;var scale:Double }
let marks=try JSONDecoder().decode([Mark].self,from:Data(contentsOf:file("cast.json")))
for mark in marks {
 let a=try PackageReader().read(at:file("Cast-"+mark.who+".macpoly")).snapshot
 let group=CollectionNode(name:mark.who,parentID:root)
 d.collections[group.id]=group
 d.collections[root]!.childCollectionIDs.append(group.id)
 let pivot=ObjectID()
 let rot = Quatd(axis:[0,0,1],angleDegrees:mark.angles.z) * Quatd(axis:[0,1,0],angleDegrees:mark.angles.y) * Quatd(axis:[1,0,0],angleDegrees:mark.angles.x)
 let pose=Transform(translation:mark.location,rotation:rot,scale:SIMD3(repeating:mark.scale))
 d.objects[pivot]=SceneObject(id:pivot,name:mark.who,collectionID:group.id,parentID:nil,childOrder:0,transform:pose,kind:.empty)
 d.objectOrder.append(pivot); d.collections[group.id]!.objectIDs.append(pivot)
 for (id,img) in a.images {precondition(d.images[id]==nil);d.images[id]=img}
 for (id,var mat) in a.materials {precondition(d.materials[id]==nil);
    switch mat.name {
    case "Cornea": mat.roughnessFactor=0.018; mat.clearcoatFactor=0.29; mat.clearcoatRoughness=0.022
    case "Tear film": mat.roughnessFactor=0.065; mat.clearcoatFactor=0.47; mat.clearcoatRoughness=0.048
    case "Iris": mat.emissiveFactor=SIMD3(0.042,0.019,0.006)
    case "Sclera": mat.roughnessFactor=0.71; mat.clearcoatFactor=0.16; mat.clearcoatRoughness=0.108
    case "Complexion": mat.normalScale *= 0.72
    default: break
    }
    mat.name=mark.who+" • "+mat.name;d.materials[id]=mat}
 for id in a.objectOrder {
    var obj=a.objects[id]!
    guard case .mesh(let mesh)=obj.kind, obj.name=="Head II" || obj.name.hasPrefix("Hair") else {continue}
    precondition(d.objects[id]==nil && d.meshes[mesh.meshID]==nil)
    obj.name=mark.who+" • "+obj.name;obj.collectionID=group.id;obj.parentID=pivot
    obj.childOrder=d.collections[group.id]!.objectIDs.count-1
    let source=a.meshes[mesh.meshID]!
    if obj.name.hasSuffix("Head II") {
       let fitted=source.vertices.map { v -> SIMD3<Double> in
           let p=v.position
           let t=min(1.0,max(0.0,(-p.y-0.125)/0.061))
           let f=1.0-0.56*t*t*(3-2*t)
           return SIMD3(p.x*f,p.y,p.z*f)
       }
       let skin=try source.rebuildingWithPositions(fitted).get()
       precondition(skin.meshID==mesh.meshID && skin.vertexCount==source.vertexCount)
       d.meshes[mesh.meshID]=skin
    } else {d.meshes[mesh.meshID]=source}
    d.grooms[id]=a.grooms[id]
    d.objects[id]=obj;d.objectOrder.append(id);d.collections[group.id]!.objectIDs.append(id)
 }
 print(mark.who,d.grooms.count,d.images.count)
}
_ = try PackageWriter().write(snapshot:d,to:file(args[2]))

let copy = try PackageReader().read(at:file(args[2])).snapshot
precondition(copy.volumeBakes.count==2 && copy.meshes.count==d.meshes.count && copy.grooms.count==d.grooms.count && copy.grooms.count>=12 && copy.objectOrder.count==d.objectOrder.count)
precondition(copy.renderSettings.width == 3200 && copy.renderSettings.height == 4000)
print("Reopened", copy.objectOrder.count, "objects in", copy.collections.count,"collections.")
