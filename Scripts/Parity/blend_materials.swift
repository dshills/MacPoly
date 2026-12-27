import Foundation
import PolyCore
import PolyExchange
import simd

/// Authors a prop with every material slot and prints the shading inputs that
/// MacPoly's documented rules give at each texel. Blender bakes the same ones.
@main enum MaterialProbe {
    static let size = 4

    struct Pixels {
        var values: [SIMD4<Double>]
        func at(_ x: Int, _ y: Int) -> SIMD4<Double> { values[y*MaterialProbe.size+x] }
        func resource(_ name: String) throws -> ImageResource {
            var data = Data()
            for v in values { for i in 0..<4 { data.append(UInt8(v[i])) } }
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:data,width:size,height:size).get()
            return .init(name:name,format:.png,width:size,height:size,encodedBytes:png)
        }
    }

    static func pixels(_ seed: Int, alpha: Bool = false) -> Pixels {
        .init(values:(0..<size*size).map { i in
            func byte(_ k: Int) -> Double { Double((seed*37+i*(23+k*14)+k*61) % 216 + 20) }
            return SIMD4(byte(0),byte(1),byte(2),alpha ? byte(3) : 255)
        })
    }

    static func linear(_ v: Double) -> Double { Double(ColorService.sRGBToLinear(Float(v/255))) }

    static func main() throws {
        let arg = CommandLine.arguments
        let command = arg[1], url = URL(fileURLWithPath:arg[2])
        switch command {
        case "author": try author(url)
        case "inventory", "copy":
            do {
                let project = try BlendProject(from:url)
                let inventory: BlendInventory
                if command == "copy" {
                    let edits = try JSONDecoder().decode(BlendChanges.self,from:Data(arg[4].utf8))
                    inventory = try project.writeCopy(edits,to:URL(fileURLWithPath:arg[3]))
                } else { inventory = project.inventory }
                print(String(decoding:try JSONEncoder().encode(inventory),as:UTF8.self))
            } catch {
                print(String(decoding:try JSONEncoder().encode(["error":error.localizedDescription]),as:UTF8.self))
            }
        default: try describe(url,shared:command == "shared")
        }
    }

    /// Convert a .blend and print the native material terms.
    static func describe(_ url: URL, shared: Bool) throws {
        let project = try BlendProject(from:url)
        let doc = try project.convert(acceptLosses:true)
        var result = [String:Any]()
        for mat in doc.materials.values {
            var maps = [String:Any]()
            for (name,binding) in [("base",mat.baseColorTexture),("combined",mat.metallicRoughnessTexture),("normal",mat.normalTexture),
                                   ("occlusion",mat.occlusionTexture),("emission",mat.emissiveTexture)] {
                guard let binding, let image = doc.images[binding.imageID] else { continue }
                let bytes = ColorService.decodeRGBA8(data:image.encodedBytes,isSRGB:false)?.bytes.map(Int.init) ?? []
                maps[name] = ["sha":image.sha256,"uv":binding.uvLayerID.map(Int.init) ?? -1,"wrap":binding.wrapS.rawValue,
                              "filter":binding.magFilter.rawValue,"tiles":(binding.udimTiles ?? [:]).keys.sorted(),"pixels":bytes]
            }
            let alpha = switch mat.alphaMode {
            case .opaque: "opaque"
            case .blend: "blend"
            case .mask(let cutoff): "mask \(Float(cutoff))"
            }
            result[mat.name] = ["maps":maps,"alpha":alpha,"doubleSided":mat.doubleSided,
                "color":(0..<4).map { mat.baseColorFactor[$0] },"emission":(0..<3).map { mat.emissiveFactor[$0] },
                "metallic":mat.metallicFactor,"roughness":mat.roughnessFactor,"normal":mat.normalScale,
                "occlusion":mat.occlusionStrength,"coat":mat.clearcoatFactor,"transmission":mat.transmissionFactor,"ior":mat.ior]
        }
        var report: [String:Any] = ["materials":result,"losses":project.inventory.conversionLosses,"images":doc.images.count]
        if shared {
            guard result.count == doc.materials.count else {
                throw ExchangeError.invalidInput("Ambiguous converted material identity.")
            }
            var users = [String:[String]]()
            for object in doc.objects.values {
                guard case .mesh(let mesh) = object.kind, mesh.materialSlots.count == 1,
                      let id = mesh.materialSlots[0], let mat = doc.materials[id] else {
                    throw ExchangeError.invalidInput("Expected one material per mesh.")
                }
                users[mat.name,default:[]].append(object.name)
            }
            report["users"] = users.mapValues { $0.sorted() }
            report["graphs"] = doc.materials.values.filter { $0.shaderGraph != nil }.map(\.name)
            report["inventory"] = try JSONSerialization.jsonObject(with:JSONEncoder().encode(project.inventory))
            do {
                _ = try project.convert()
                report["strictRefused"] = false
            } catch ExchangeError.unsupportedFeature(let reason) {
                report["strictRefused"] = reason == project.inventory.conversionLosses.joined(separator:" ")
            }
        }
        print(String(decoding:try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys]),as:UTF8.self))
    }

    static func author(_ url: URL) throws {
        var doc = DocumentSnapshot.makeEmpty(name:"Materials")
        let base = pixels(1,alpha:true), orm = pixels(2), glow = pixels(3), tileA = pixels(5), tileB = pixels(6)
        // Slopes stay moderate so tangent-space normals face outward.
        var bumps = pixels(4)
        for i in bumps.values.indices {
            let x = Double((i*29)%100)/100-0.5, y = Double((i*53)%100)/100-0.5
            let n = simd_normalize(SIMD3(x,y,1))
            bumps.values[i] = SIMD4(((n.x+1)*127.5).rounded(),((n.y+1)*127.5).rounded(),((n.z+1)*127.5).rounded(),255)
        }
        func add(_ p: Pixels, _ name: String) throws -> ImageID {
            let image = try p.resource(name)
            doc.images[image.id] = image
            return image.id
        }
        let ids = try (base:add(base,"base"),orm:add(orm,"orm"),glow:add(glow,"glow"),bumps:add(bumps,"bumps"),
                       a:add(tileA,"a"),b:add(tileB,"b"))
        var expected = [String:[String:[[Double]]]]()

        func plane(_ name: String, _ material: MaterialResource, row: Double = 0) throws {
            let points: [SIMD3<Double>] = [[-1,-1,0],[1,-1,0],[1,1,0],[-1,1,0]]
            let uv: [SIMD2<Float>] = [[0,1],[1,1],[1,0],[0,0]]
            let shifted = uv.map { SIMD2($0.x,$0.y+Float(row)) }
            var mesh = try MeshHandle.buildFromRaw(positions:points,faceCornerCounts:[4],faceVertexIndices:[0,1,2,3],
                                                   cornerUVs:shifted).get().mesh
            // The second map mirrors U, so using the wrong map is visible.
            mesh = try mesh.addingUVLayer(name:"Detail",coordinates:uv.map { SIMD2(1-$0.x,$0.y) })
            doc.meshes[mesh.meshID] = mesh
            doc.meshNames[mesh.meshID] = name
            doc.materials[material.id] = material
            let object = SceneObject(name:name,collectionID:doc.rootCollectionID,childOrder:doc.objectOrder.count,
                transform:.init(translation:[Double(doc.objectOrder.count)*3,0,0]),
                kind:.mesh(.init(meshID:mesh.meshID,materialSlots:[material.id])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        func each(_ body: (Int,Int) -> [Double]) -> [[Double]] {
            (0..<size).flatMap { y in (0..<size).map { x in body(x,y) } }
        }
        let detail: UInt32 = 1

        // Every slot, tinted, with one shared ORM image and a second UV map.
        let tint = SIMD4(0.9,0.6,0.3,0.8), light = SIMD3(3,1.5,0.6)
        try plane("Shell",MaterialResource(name:"Shell",baseColorFactor:tint,metallicFactor:0.75,roughnessFactor:0.5,
            occlusionStrength:0.6,emissiveFactor:light,doubleSided:true,alphaMode:.blend,
            baseColorTexture:.init(imageID:ids.base),metallicRoughnessTexture:.init(imageID:ids.orm),
            normalTexture:.init(imageID:ids.bumps,uvLayerID:detail),occlusionTexture:.init(imageID:ids.orm),
            emissiveTexture:.init(imageID:ids.glow,wrapS:.clampToEdge,wrapT:.clampToEdge,minFilter:.nearest,magFilter:.nearest)))
        func shade(_ p: SIMD4<Double>, _ o: Double, _ strength: Double, _ t: SIMD4<Double>) -> [Double] {
            (0..<3).map { linear(p[$0])*t[$0]*(1+(o/255-1)*strength) }
        }
        expected["Shell"] = [
            "Base Color":each { x,y in shade(base.at(x,y),orm.at(x,y).x,0.6,tint) },
            "Metallic":each { x,y in [orm.at(x,y).z/255*0.75] },
            "Roughness":each { x,y in [orm.at(x,y).y/255*0.5] },
            "Alpha":each { x,y in [base.at(x,y).w/255*0.8] },
            "Emission":each { x,y in (0..<3).map { linear(glow.at(x,y)[$0])*light[$0] } },
            // T follows the mirrored Detail U axis. B follows +V, down the image.
            "Normal":each { x,y in
                let p = bumps.at(size-1-x,y)
                let n = simd_normalize(SIMD3(-(p.x/127.5-1),-(p.y/127.5-1),p.z/127.5-1))
                return [n.x,-n.z,n.y]
            }]

        try plane("Cutout",MaterialResource(name:"Cutout",baseColorFactor:[1,1,1,0.9],metallicFactor:0,roughnessFactor:1,
            alphaMode:.mask(cutoff:0.45),baseColorTexture:.init(imageID:ids.base),metallicRoughnessTexture:.init(imageID:ids.orm)))
        expected["Cutout"] = [
            "Base Color":each { x,y in shade(base.at(x,y),255,0,.one) },
            "Alpha":each { x,y in [base.at(x,y).w/255*0.9 < 0.45 ? 0 : 1] },
            "Roughness":each { x,y in [orm.at(x,y).y/255] }]

        // Occlusion without a color image shades the constant tint.
        try plane("Clay",MaterialResource(name:"Clay",baseColorFactor:[0.4,0.5,0.6,1],metallicFactor:0.2,roughnessFactor:0.7,
            occlusionStrength:1,emissiveFactor:[0.25,0.5,0.125],occlusionTexture:.init(imageID:ids.orm,uvLayerID:0),
            clearcoatFactor:0.5,clearcoatRoughness:0.25,transmissionFactor:0.3,ior:1.33))
        expected["Clay"] = [
            "Base Color":each { x,y in (0..<3).map { [0.4,0.5,0.6][$0]*orm.at(x,y).x/255 } },
            "Emission":each { _,_ in [0.25,0.5,0.125] },"Roughness":each { _,_ in [0.7] },"Metallic":each { _,_ in [0.2] }]

        // One quad in tile row 1 (1011). Tile 1001 is a different image.
        try plane("Tiled",MaterialResource(name:"Tiled",baseColorFactor:.one,
            baseColorTexture:.init(imageID:ids.a,udimTiles:[1001:ids.a,1011:ids.b])),row:1)
        expected["Tiled"] = ["Base Color":each { x,y in shade(tileB.at(x,y),255,0,.one) }]

        try? FileManager.default.removeItem(at:url)
        let report = try BlendSave.write(snapshot:doc,to:url,acceptLosses:true)
        let result: [String:Any] = ["expected":expected,"losses":report.losses,"notes":report.notes]
        print(String(decoding:try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys]),as:UTF8.self))
    }
}
