import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal
import simd

typealias V = SIMD3<Double>
typealias UV = SIMD2<Float>
typealias Anchor = [(UInt64,Double)]
let origin = V(0,1.4792,0)
func require(_ valid: Bool, _ reason: String) throws {
    if !valid { throw PolyCoreError.invalidOperation(reason) }
}
func unit(_ t: Double) -> Double { min(1,max(0,t)) }
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = unit((x-a)/(b-a))
    return t*t*(3-2*t)
}
func bell(_ x: Double) -> Double { exp(-x*x) }

// Eye textures use a separate planar UV for each cap. Work in linear light.
func texture(_ label: String, _ pixel: (Double,Double,Double,Double)->V) throws -> ImageResource {
    let n = 512
    var bytes = [UInt8]()
    bytes.reserveCapacity(n*n*4)
    for y in 0..<n {
        let v = (Double(y)+0.5)*2/Double(n)-1
        for x in 0..<n {
            let u = (Double(x)+0.5)*2/Double(n)-1
            let c = pixel(u,v,hypot(u,v),atan2(v,u))
            for k in 0..<3 { bytes.append(ColorService.linearToSRGB8(Float(unit(c[k])),shift:0)) }
            bytes.append(255)
        }
    }
    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:Data(bytes),width:n,height:n).get()
    return ImageResource(name:label,format:.png,width:n,height:n,encodedBytes:png)
}

func iris(_ u:Double,_ v:Double,_ r:Double,_ a:Double) -> V {
    // Irregular collarette, radial stroma, scattered crypts and limbal falloff.
    let q = a + 0.025*sin(8*a+6*r) + 0.014*sin(17*a-5*r) + 0.005*sin(28*a+19*r)
    let collar = 0.555 + 0.051*sin(11*q) + 0.028*sin(21*a) + 0.023*cos(44*a)
    let rays = sin(71*q+2*sin(27*a+5*r)) + 0.75*cos(128*q-3*r) + 0.52*cos(213*q+12*r)
    let bundles = sin(36*q+3*r)*cos(25*q-2*r) + 0.6*sin(13*q-5*r)
    let pits = max(0,cos(29*q+sin(105*q))) * bell((r-collar-0.032*cos(16*a))/0.082)
    let bands = sin(119*r+4*sin(7*a)+cos(23*a)) * ease(0.67,0.82,r)
    let root = ease(0.30,0.41,r)
    let rim = 1-0.89*ease(0.795,0.994,r+0.018*sin(22*a)+0.012*rays)
    let warm = 1-ease(-0.10,0.06,r-collar)
    let structure = 0.56+0.19*rays+0.19*bundles+0.041*bands-0.37*pits+0.19*bell((r-collar)/0.025)
    let shade = (0.44 + 0.56*ease(-0.77,0.36,v))*(0.34+0.66*root)
    return V(1+0.17*warm,1-0.14*warm,1-0.46*warm) * (max(0.07,structure)*rim*shade)
}

func whites(_ u:Double,_ v:Double,_ r:Double,_ a:Double) -> V {
    let corner = ease(0.46,0.99,abs(u))
    let flush = ease(0.42,0.94,r)
    let vessel = sin(21*a+sin(7*a+11*r)+0.25*sin(60*r-3*a))
    let veins = pow(max(0,vessel),30) * flush * (0.3+0.7*corner)
    let limbus = 1-ease(0.418,0.525,r)
    let colour = V(0.93,0.95,1) - V(0.042,0.355,0.37)*flush - V(0.03,0.18,0.17)*veins
    return colour * (1-0.62*limbus) * (1-0.07*corner)
}

// Longitudinal coordinate follows the muscle, not the gaze. Muted
// conjunctival pigment, pale wet edge and a short crease next to the fold.
func margin(_ u:Double,_ v:Double,_ r:Double,_ a:Double) -> V {
    let q=(u+1)*28, s=(1-v)*0.5
    let bay = bell((q-29.2)/3.6)
    let ridge = bell((s-0.89-0.023*sin(3*q))/0.055)
    let fold = bell((s-0.70+0.040*cos(2.2*q))/0.077)
    let vein = pow(max(0,cos(9*q+3*s+sin(8*s))),12)
    let dark = 0.60+0.40*ease(1,0.69,s)
    let colour = V(0.54,0.285,0.25) + V(0.18,-0.033,-0.022)*bay
    let glint = bell((s-0.58)/0.088) * (0.4 + 0.6*pow(sin(0.87*q),4))
    let ambient = 0.11 + 0.77*ease(25,31,q) + 0.09*bell((q-31.5)/2.1)
    return ambient * (colour * (dark - 0.31*fold*bay - 0.085*vein*bay)
        + V(0.12,0.075,0.067)*ridge*bay + V(0.15,0.14,0.12)*glint)
}

// Keep the serialized skin and key data within the native package limit.
// Use short intervals only at the inner fold. Most of the swept ring is
// devoted to the visible half of the surface.
let stations:[Double] = (0..<58).map { i in
    if i <= 11 { return Double(i)*2 }
    if i <= 14 { return Double(i)+11 }
    if i <= 38 { return 25 + Double(i-14)/3 }
    if i <= 41 { return Double(i)-5 }
    return 36 + Double(i-41)*1.25
}
let section = (0..<14).map { i in Double.pi * (i<=10 ? Double(i)/10 : 1+Double(i-10)/4) }
let ringCount = stations.count * section.count
let eyeCount = 865 + ringCount + 2

struct Optics {
    var positions=[V](), indices=[UInt32](), slots=[UInt32](), anchors=[Anchor]()
    mutating func add(_ p:V,_ a:Anchor) {
        positions.append(origin+p/1000)
        anchors.append(a)
    }
    mutating func triangle(_ a:Int,_ b:Int,_ c:Int,_ slot:UInt32) {
        indices += [UInt32(a),UInt32(b),UInt32(c)]
        slots.append(slot)
    }

    // A continuous air-to-aqueous interface. The iris and pupil behind it
    // terminate transmitted rays. Match the moving limbus instead of
    // parenting the cap to a static head socket.
    mutating func lens(_ pole:UInt64,_ rim:[UInt64],_ points:[UInt64:V]) {
        let start=positions.count, around=72
        let top=points[pole]!
        add(top+V(0,0,0.12),[(pole,1)])
        for j in 1...12 {
            let t=Double(j)/12
            let radius=t*1.035
            for k in 0..<around {
                let angle=2*Double.pi*Double(k)/Double(around)
                var a:Anchor=[(pole,1-radius)]
                var edge=V.zero
                // Low Fourier modes smooth the 24-sided cage, including
                // each side's natural tilt and elliptical foreshortening.
                for (i,key) in rim.enumerated() {
                    let phi=2*Double.pi*Double(i)/Double(rim.count)-angle
                    let w=(1+2*cos(phi)+1.5*cos(2*phi))/Double(rim.count)
                    edge += points[key]!*w
                    a.append((key,w*radius))
                }
                var p=top + radius*(edge-top)
                p.z=top.z+0.12+(edge.z-top.z)*radius*radius-0.38*pow(t,12)
                add(p,a)
                let i=start+1+around*(j-1)+k
                let next=i+1-(k==around-1 ? around:0)
                if j==1 { triangle(start,i,next,19) }
                else {
                    triangle(i-around,i,next,19)
                    triangle(i-around,next,next-around,19)
                }
            }
        }
    }
    // The free margins share one continuous surface. In the nasal bay
    // the wet edge widens into the caruncle and a folded return (plica).
    // Register in rest space, then use the same weights for every morph.
    mutating func tears(_ side:Double,_ skin:[UInt64],_ points:[UInt64:V]) throws {
        let marks:[V]=[
            V(45.1,123.6,85.13),V(43.5,124.38,85.6),V(41.4,125.08,86.45),
            V(39.1,125.57,87.16),V(36.6,125.87,87.26),V(33.93,125.95,87.58),
            V(31.22,125.82,88.08),V(28.58,125.82,88.08),V(26.14,125.14,87.8),
            V(23.81,124.76,87.94),V(21.84,123.66,86.85),V(20.24,122.47,86.31),
            V(18.98,121.03,85.29),V(18.15,119.67,85.63),V(17.85,118.16,85.37),
            V(18.23,117.06,85.75),V(19.26,116.25,85.54),V(20.65,115.7,85.97),
            V(22.51,115.5,86.46),V(24.74,115.37,87.4),V(27.16,115.31,88.75),
            V(29.81,115.48,88.98),V(32.51,115.63,89.6),V(35.16,115.96,89.1),
            V(37.74,116.33,89.01),V(40.04,116.99,87.95),V(42.21,117.73,87.39),
            V(44.01,118.64,86.36),V(45.30,119.54,85.08)]
        var path=[UInt64]()
        for var target in marks {
            target.x *= side
            let k = skin.min { simd_distance_squared(target,points[$0]!) < simd_distance_squared(target,points[$1]!) }!
            try require(simd_distance(target,points[k]!)<0.85,"Unsupported eyelid margin")
            path.append(k)
        }
        try require(Set(path).count==marks.count,"Ambiguous eyelid landmarks")
        let start=positions.count
        for (j,q) in stations.enumerated() {
            let i = Int(q/2), t=q/2-Double(i)
            let w = [pow(1-t,3),4-6*t*t+3*t*t*t,1+3*t+3*t*t-3*t*t*t,t*t*t]
            let dw = [-3*(1-t)*(1-t),-12*t+9*t*t,3+6*t-9*t*t,3*t*t]
            var anchor=Anchor(), p=V.zero, tangent=V.zero
            for b in 0..<4 {
                let key=path[max(0,min(28,i+b-1))]
                anchor.append((key,w[b]/6))
                p += points[key]! * (w[b]/6)
                tangent += points[key]! * dw[b]
            }
            let lower=ease(26,31,q)
            let inward=simd_normalize(V(-tangent.y*side,tangent.x*side,0))
            let taper=0.1+0.9*ease(0,5,q)*ease(56,50,q)
            // The outer rail disappears into the skin. Rather than sweeping
            // a large tube around a tight bend, register an independent
            // inner rail along the globe, descending from the upper return.
            let root = p - inward * (0.24*taper) - V(0,0,0.13)
            var lip = p + inward * ((0.10+0.125*lower+0.045*sin(q*0.75)*lower)*taper) - V(0,0,0.24)
            let relief=bell((q-29.3)/3.2)
            if (22...36).contains(q) {
                let rail:[V]=[
                    V(20.65,122.08,85.92),V(20.36,121.44,85.43),V(20.12,120.96,85.23),
                    V(20.07,120.48,85.00),V(20.27,120.10,84.82),V(20.53,119.74,84.68),
                    V(20.84,119.39,84.49),V(21.15,118.96,84.39),V(21.25,118.51,84.39),
                    V(21.31,118.08,84.47),V(21.47,117.61,84.7),V(21.61,117.14,84.95),
                    V(21.78,116.70,85.32),V(22.06,116.23,85.73),V(22.50,115.97,86.02)]
                let h=Int(q)-22, t=q-floor(q)
                let blend = [pow(1-t,3),4-6*t*t+3*t*t*t,1+3*t+3*t*t-3*t*t*t,t*t*t]
                var r=V.zero
                for c in 0..<4 { r += rail[max(0,min(14,h+c-1))]*(blend[c]/6) }
                let a=ease(22,25,q)*ease(36,33,q)
                lip += (V(side*r.x,r.y,r.z)-lip)*a
                let lobe=bell((q-30.3)/2.7)
                // A low, tapered crescent. The nasal end tucks beneath the
                // upper margin while the lower fold meets the tear lake.
                lip.x -= side * (0.31*lobe + 0.65*bell((q-27.4)/2.2))
                lip.y -= 0.38*bell((q-28)/2.12)
                lip.z += 0.56 * lobe
            }
            for (k,angle) in section.enumerated() {
                let a=side*angle
                let s=0.5+0.5*cos(a)
                var v=root + (lip-root)*s
                let depth=(0.19+0.135*lower+0.19*relief)*taper
                v.z += depth*sin(a) + relief*(0.13*bell((s-0.54)/0.22)-0.06*bell((s-0.78)/0.089)+0.105*bell((s-0.92)/0.075))
                // Smooth the transition into the globe over the short fold.
                // Follow a smaller slice of the eyelid arc on the free edge.
                let mix = s*ease(23,27,q)*ease(35,32,q)
                var bind=anchor.map{ ($0.0,$0.1*(1-0.62*mix)) }
                bind.append((path[13],mix*0.10))
                bind.append((path[14],mix*0.22))
                bind.append((path[15],mix*0.30))
                add(v,bind)
                if j>0 {
                    let v=start+j*14+k, next=v+1-(k==13 ? 14:0)
                    triangle(v-14,next-14,v,20)
                    triangle(v,next-14,next,20)
                }
            }
        }
        for end in 0...1 {
            let k=start+end*(ringCount-14), center=positions.count
            add((positions[k]+positions[k+10]-origin*2)*500,anchors[k])
            for i in 0..<14 {
                let v=k+i, next=k+(i+1)%14
                triangle(center,end==0 ? next:v,end==0 ? v:next,20)
            }
        }
    }
}

func refine(_ source:DocumentSnapshot) throws -> DocumentSnapshot {
    var scene=source
    guard var actor=source.objects.values.first(where:{$0.name=="Iona"}),
          var body=actor.kind.meshData,let mesh=source.meshes[body.meshID],
          mesh.vertexCount==56450,body.materialSlots.count==19,var skin=body.skinBinding,
          let eye=body.materialSlots[5],let white=body.materialSlots[8],let pupil=body.materialSlots[9],
          var irisMat=source.materials[eye],var sclera=source.materials[white],var dark=source.materials[pupil]
    else { throw PolyCoreError.invalidOperation("Expected a fitted, strand-brow Iona project") }
    let vv=mesh.vertices, cs=mesh.corners
    var points=Dictionary(uniqueKeysWithValues:vv.map{($0.id,(V(pgVec3d:$0.position)-origin)*1000)})
    var sets=[UInt32:Set<UInt64>]()
    for f in mesh.faces where [0,5,8,9].contains(f.materialSlot) {
        for j in f.cornerStart..<(f.cornerStart+f.cornerCount) {
            sets[f.materialSlot,default:[]].insert(cs[Int(j)].vertexID)
        }
    }
    guard let face=sets[0],let color=sets[5],let center=sets[9],let whiteSet=sets[8] else {
        throw PolyCoreError.invalidOperation("Missing ocular groups")
    }
    var bits=Optics(),uv=cs.map{UV($0.uv.x,$0.uv.y)}
    for sign in [-1.0,1.0] {
        let poles=center.subtracting(color).filter{points[$0]!.x*sign>0}
        let edge=color.intersection(whiteSet).filter{points[$0]!.x*sign>0}
        let inner=color.intersection(center).filter{points[$0]!.x*sign>0}
        try require(poles.count==1 && edge.count==24 && inner.count==24,"Unexpected eye topology")
        let pole=poles.first!,c=points[pole]!
        func angle(_ key:UInt64)->Double {
            let p=points[key]!-c
            return atan2(p.y,p.x)
        }
        let rim=edge.sorted{angle($0)<angle($1)}
        bits.lens(pole,rim,points)
        try bits.tears(sign,face.sorted().filter{points[$0]!.x*sign>10 && points[$0]!.z>78},points)
        // Recess the original pigmented surface below its transparent cap.
        // Preserve all rig keys, including the artist's iris sizing channel.
        points[pole]!.z -= 2.33
        for key in inner { points[key]!.z -= 1.60 }
        for f in mesh.faces where [5,8,9].contains(f.materialSlot) {
            for i in Int(f.cornerStart)..<Int(f.cornerStart+f.cornerCount) {
                let key=cs[i].vertexID, p=points[key]!
                guard p.x*sign>0 else {continue}
                let theta=angle(key)
                var r=edge.contains(key) ? 0.995 : (key==pole ? 0.0:0.345)
                if f.materialSlot==8 { r=edge.contains(key) ? 0.437 : min(0.997,hypot(p.x-c.x,p.y-c.y)/16.0) }
                uv[i]=UV(Float(0.5+0.5*r*cos(theta)),Float(0.5-0.5*r*sin(theta)))
            }
        }
    }
    let changed=center
    let positions=vv.map{changed.contains($0.id) ? origin+points[$0.id]! / 1000 : V(pgVec3d:$0.position)}
    guard let recessed=mesh.deformedKeepingFolds(to:positions) else { throw PolyCoreError.invalidOperation("Invalid iris") }
    let mapped=try recessed.replacingActiveUVs(uv)
    let layer=try MeshHandle.buildFromRaw(positions:bits.positions,faceCornerCounts:Array(repeating:3,count:bits.slots.count),
        faceVertexIndices:bits.indices,faceMaterialSlots:bits.slots).get().mesh
    let joined=try mapped.join(secondary:layer).get().mesh
    try require(joined.vertices.prefix(vv.count).map(\.id)==vv.map(\.id),"Vertex identifiers changed")
    let ids=joined.vertices.dropFirst(vv.count).map(\.id)
    for (i,id) in ids.enumerated() {
        let a=bits.anchors[i]
        guard let weight=skin.vertexWeights[a[0].0], a.allSatisfy({skin.vertexWeights[$0.0]==weight}) else {
            throw PolyCoreError.invalidOperation("Unexpected skin weights")
        }
        skin.vertexWeights[id]=weight
    }
    for index in body.shapeKeys.indices {
        var key=body.shapeKeys[index]
        for (i,id) in ids.enumerated() {
            var delta=V.zero
            for (k,w) in bits.anchors[i] { delta += (key.vertexDeltas[k] ?? .zero)*w }
            if simd_length_squared(delta)>1e-20 { key.vertexDeltas[id]=delta }
        }
        body.shapeKeys[index]=key
    }
    body.skinBinding=skin
    let stroma=try texture("Iona • iris stroma",iris), tint=try texture("Iona • scleral vessels",whites)
    for map in [stroma,tint] {scene.images[map.id]=map}
    func sampler(_ map:ImageResource)->TextureBinding {
        TextureBinding(imageID:map.id,wrapS:.clampToEdge,wrapT:.clampToEdge,uvLayerID:mapped.activeUVLayerID)
    }
    var lens=MaterialResource(name:"Iona • cornea",baseColorFactor:.one,metallicFactor:0,roughnessFactor:0.035,clearcoatFactor:1,clearcoatRoughness:0.046,
        transmissionFactor:1,ior:1.376)
    var coords=joined.corners.map{UV($0.uv.x,$0.uv.y)}
    let index=Dictionary(uniqueKeysWithValues:ids.enumerated().map{ ($1,$0) })
    let corners=joined.corners
    for f in joined.faces where f.materialSlot==19 {
        for i in Int(f.cornerStart)..<Int(f.cornerStart+f.cornerCount) {
            let k=index[corners[i].vertexID]!
            let j=k%eyeCount
            let theta=Double.pi*Double((j-1)%72)/36
            let radius=j==0 ? 0.0 : Double((j-1)/72+1)/12
            let u=Float(0.25 + 0.5*Double(k/eyeCount) + 0.248*radius*cos(theta))
            coords[i]=UV(u, Float(0.5-0.496*radius*sin(theta)))
        }
    }
    for f in joined.faces where f.materialSlot==20 {
        for i in Int(f.cornerStart)..<Int(f.cornerStart+f.cornerCount) {
            let n=index[corners[i].vertexID]!%eyeCount-865
            let j=n<ringCount ? n/14 : (n==ringCount ? 0 : stations.count-1)
            let s=n<ringCount ? 0.5-0.5*cos(section[n%14]) : 0.5
            coords[i]=UV(Float(stations[j])/56,Float(s))
        }
    }
    let black=Data(repeating:0,count:512*256*4)
    let png=try MeshHandle.encodeRGBA8ToPNG(rgba8:black,width:512,height:256,preserveAlpha:false).get()
    let reflection=ImageResource(name:"Iona • studio reflection",format:.png,width:512,height:256,encodedBytes:png)
    scene.images[reflection.id]=reflection
    lens.emissiveTexture=sampler(reflection)
    lens.emissiveFactor=V(1.7,1.75,1.83)
    guard let lamp=scene.objects.values.first(where:{$0.name=="Catch" && $0.kind.lightData != nil}),
          var properties=scene.propertyAnimation else {throw PolyCoreError.invalidOperation("Missing portrait light")}
    properties.custom.append(CustomProperty(objectID:lamp.id,key:"Studio.ReflectionSource",value:1))
    properties.custom.append(CustomProperty(objectID:actor.id,key:"Studio.CornealReflection",value:1))
    scene.propertyAnimation=properties
    let film=try texture("Iona • lid tissue",margin)
    scene.images[film.id]=film
    var wet=MaterialResource(name:"Iona • tear meniscus",baseColorFactor:[0.88,0.85,0.83,1],metallicFactor:0,
        roughnessFactor:0.105,clearcoatFactor:1,clearcoatRoughness:0.07,ior:1.336)
    wet.baseColorTexture=sampler(film)
    wet.emissiveTexture=sampler(film)
    wet.emissiveFactor=V(0.081,0.072,0.067)
    for m in [lens,wet] {scene.materials[m.id]=m;body.materialSlots.append(m.id)}
    let rgb=irisMat.baseColorFactor
    let hue=V(rgb.x,rgb.y,rgb.z)
    irisMat.baseColorTexture=sampler(stroma)
    irisMat.normalTexture=nil
    irisMat.roughnessFactor=0.63
    irisMat.clearcoatFactor=0
    // Diffuse return under the transmitting cap, modulated by the existing eye tint.
    irisMat.emissiveTexture=sampler(stroma)
    irisMat.emissiveFactor=hue*0.83 + V(0.018,0.018,0.017)
    dark.emissiveTexture=nil
    dark.emissiveFactor = .zero
    dark.clearcoatFactor=0
    dark.roughnessFactor=0.61
    sclera.baseColorTexture=sampler(tint)
    sclera.baseColorFactor=[0.57,0.55,0.54,1]
    sclera.emissiveTexture=sampler(tint)
    sclera.emissiveFactor=V(0.029,0.024,0.023)
    sclera.roughnessFactor=0.255
    sclera.clearcoatRoughness=0.15
    for m in [irisMat,dark,sclera] {scene.materials[m.id]=m}
    actor.kind = .mesh(body)
    scene.objects[actor.id]=actor
    scene.meshes[body.meshID]=try joined.replacingActiveUVs(coords)
    print("Optical shell and tear layer",bits.positions.count,bits.slots.count,"original",vv.count)
    return scene
}
let args=CommandLine.arguments
guard (4...5).contains(args.count), args.dropFirst(3).allSatisfy({ $0 == "--save" || $0 == "--test" }) else {
    FileHandle.standardError.write(Data("Usage: opticpass Source.macpoly DestinationFolder [--save] [--test]\n".utf8))
    exit(64)
}
let source=try PackageReader().read(at:URL(fileURLWithPath:args[1])).snapshot
let scene=try refine(source)
let dir=URL(fileURLWithPath:args[2])
if args.contains("--save"){
    let url=dir.appendingPathComponent(dir.lastPathComponent+".macpoly")
    _ = try PackageWriter().write(snapshot:scene,to:url)
    let saved=try PackageReader().read(at:url).snapshot
    try require(saved.semanticHash()==scene.semanticHash() && saved.clips==source.clips,"Reopen mismatch")
    print("PASS reopened",url.path)
}
if args.contains("--test"){
    let evaluator=SceneEvaluator(),tracer=try MetalPathTracer(device:MTLCreateSystemDefaultDevice()!)
    for frame in [24,80] {
        var d=scene
        d.renderSettings.activeCameraID=d.objects.values.first{$0.name==(frame==24 ? "08   Orbit":"04   Eyes")}!.id
        let packet=evaluator.evaluate(snapshot:d,frame:frame,quality:.full,aspectRatio:5/3)
        precondition(!packet.hasBlockingErrors)
        let film=try tracer.renderFrame(packet:packet,width:1000,height:600,settings:.init(samplesPerPixel:64,maxBounces:4,enableDenoiser:true))
        try film.pngData.write(to:dir.appendingPathComponent("probe-\(frame).png"))
        print("Probe",frame,packet.diagnostics.map(\.code))
        fflush(stdout)
    }
}
