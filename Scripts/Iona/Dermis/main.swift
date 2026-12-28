import Foundation
import PolyCore
import PolyStorage
import PolyEvaluation
import simd

typealias V = SIMD3<Double>
let size = 2048
let step = 192.64 / Double(size) // mm per texel on the neutral Iona face
func unit(_ x: Double) -> Double { max(0, min(x, 1)) }
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let u = unit((x-a)/(b-a))
    return u*u*(3-2*u)
}
func g(_ x: Double) -> Double { exp(-x*x) }
func byte(_ x: Double) -> UInt8 { UInt8(clamping: Int(x.rounded())) }
func mix(_ a: V, _ b: V, _ t: Double) -> V { a+(b-a)*t }
func error(_ s: String) -> PolyCoreError { .invalidOperation(s) }

struct Calibration: Decodable {
    let landmarks, cues: [Double]
}

// Contrast of registered line troughs in three independent areas, plus
// the proportion of silver strands at the temples. No calendar age.
struct Detail {
    let forehead, orbital, smile, maturity, phase: Double
    let seed: UInt64
    init(_ source: URL) throws {
        let fit = try JSONDecoder().decode(Calibration.self, from:Data(contentsOf:source))
        guard fit.cues.count == 7, fit.landmarks.count >= 9 else { throw error("Missing fitted reference cues.") }
        let v = fit.cues
        let silver = ease(0.02,0.14,0.6*v[3]+0.4*v[5])
        let folds = ease(8,13,v[2])
        let eyes = ease(8,14,v[1])
        maturity = unit(0.55*silver+0.32*folds+0.18*eyes)
        forehead = 0.09+0.15*ease(8,13,v[0])+0.85*maturity
        orbital = 0.08+0.21*eyes+0.75*maturity
        smile = 0.12+0.37*folds+0.57*maturity
        phase = fit.landmarks[0].truncatingRemainder(dividingBy: 6.28)
        seed = UInt64(fit.landmarks[2].bitPattern)
    }
}

struct Field {
    let seed: UInt64
    func value(_ x: Int, _ y: Int, _ layer: Int) -> Double {
        var h = UInt64(truncatingIfNeeded:x) &* 0x9e3779b97f4a7c15
        h ^= UInt64(truncatingIfNeeded:y) &* 0xd6e8feb86659fd93
        h ^= UInt64(layer) &* 0x85ebca77c2b2ae63 ^ seed
        h = (h ^ (h >> 30)) &* 0xbf58476d1ce4e5b9
        h = (h ^ (h >> 27)) &* 0x94d049bb133111eb
        return Double((h ^ (h >> 31)) >> 32)/4294967296
    }
    func noise(_ x: Double, _ y: Double, _ layer: Int) -> Double {
        let i = Int(floor(x)), j = Int(floor(y))
        let u = ease(0,1,x-Double(i)), v = ease(0,1,y-Double(j))
        let a = value(i,j,layer)*(1-u) + value(i+1,j,layer)*u
        let b = value(i,j+1,layer)*(1-u) + value(i+1,j+1,layer)*u
        return 2*(a+(b-a)*v)-1
    }
}

// Positive values describe the floor of the crease. Add a shallower
// opposite lobe so that grazing light catches the raised edge.
func creases(_ x: Double, _ y: Double, _ d: Detail, _ grain: Double, _ warp: Double) -> Double {
    let a = abs(x), p = d.phase + (x < 0 ? 0.8 : 0)
    let w = warp*0.30 + grain*0.053
    var depth = 0.0
    func fold(_ v: Double, _ r: Double) -> Double {
        let t = (v+w)/r
        return g(t) - 0.29*g((t-1.78)*0.79)
    }
    if y > 144 && y < 178 {
        let v = y - 0.0034*x*x + 0.57*sin(0.155*x+p) + 0.42*warp
        let l = fold(v-152.3,0.29) * g((x-3)/23)
        let m = fold(v-158.1-0.52*sin(0.27*x),0.33)*g((x+4)/27)
        let h = fold(v-164.5+0.83*cos(0.17*x),0.24)*g(x/24)
        depth += d.forehead*(l+0.81*m+0.52*h)*(0.64+0.36*cos(x*0.31+p))
    }
    if y > 125 && y < 155 && a < 14 {
        let glabella = a-4.2-0.019*pow(y-134,2)
        depth += 0.64*d.forehead*fold(glabella,0.32)*g((y-135)/6.1)
    }
    if y > 90 && y < 131 {
        let u = a-33
        let lid = y-107-0.019*u*u-0.14*u-0.38*sin(0.41*x+p)
        let bag = 0.78*fold(lid,0.37)*g((u-1)/10.1)+0.38*fold(lid+2.1+0.13*u,0.24)*g((u-3)/9)
        depth += d.orbital*bag
        let r = a-46
        if r > -3 && r < 23 {
            let v = y-118+0.6*sin(p+0.38*r)
            let ray = fold(v-0.25*r,0.21) + 0.85*fold(v+0.16*r+0.8,0.22)
            let low = fold(v+0.53*r+1.6,0.24) + 0.54*fold(v+0.92*r+2.8,0.20)
            depth += d.orbital*ease(-3,2,r)*(ray*g((r-5.0)/5.7)+low*g((r-6.5)/7.0))
        }
    }
    if y > 26 && y < 84 {
        let h = (78-y)
        let groove = a-(16+0.73*h-0.0087*h*h+0.36*sin(h*0.29+p))
        depth += d.smile*(fold(groove,0.54)+0.37*fold(groove-2.25,0.26))*g((y-63)/12)
        depth += d.smile*0.69*fold(a-27+0.27*(y-49),0.36)*g((y-47)/6)
    }
    return depth*(0.87+0.18*grain+0.15*warp)
}

// Splat irregular elliptical follicle depressions in neutral skin space.
// The same field drives relief, local albedo and specular breakup.
func follicles(_ f: Field) -> [Float] {
    var values = [Float](repeating:0,count:size*size)
    for k in 0..<118000 {
        let x = (f.value(k,0,11)-0.5)*165
        let y = f.value(k,0,12)*186
        let a = abs(x)
        let nasal = g(a/15)*g((y-86)/21)
        let cheek = g((a-27)/20)*g((y-92)/18)
        let brow = g((y-151)/23)
        let v = f.value(k,0,13)
        let strength = (0.3+0.70*v)*(0.52+0.53*nasal+0.48*cheek+0.12*brow)
        let r = (0.070+0.098*f.value(k,0,14))*(1+0.22*nasal+0.16*cheek)/step
        let b = r*(0.85+0.65*f.value(k,0,15))
        let tilt = (f.value(k,0,16)-0.5)*0.65
        let cx = Double(size)*0.5+x/step-0.5, cy = Double(size)-y/step-0.5
        let radius = Int(max(r,b)*2.8)+1
        for j in max(0,Int(cy)-radius)...min(size-1,Int(cy)+radius) {
            let dv = Double(j)-cy
            for i in (Int(cx)-radius)...(Int(cx)+radius) {
                let du = (Double(i)-cx+tilt*dv)/r
                let dist = du*du+dv*dv/(b*b)
                if dist > 5.5 { continue }
                let profile = (1-dist*0.90)*exp(-dist)
                values[j*size+i] += Float(strength*profile)
            }
        }
    }
    return values
}

struct Raster {
    let pixels: [UInt8], n: Int
    init(_ scene: DocumentSnapshot, _ id: ImageID, _ srgb: Bool) throws {
        guard let img = scene.images[id],
              let raw = ColorService.decodeRGBA8(data:img.encodedBytes,isSRGB:srgb),
              raw.width == raw.height, raw.width == 1024 else { throw error("Expected a 1024 square fitted map.") }
        n = raw.width
        pixels = raw.bytes
    }
    func at(_ i: Int, _ j: Int) -> V {
        let q = (max(0,min(j,n-1))*n+max(0,min(i,n-1)))*4
        return V(Double(pixels[q]),Double(pixels[q+1]),Double(pixels[q+2]))
    }
    func up(_ i: Int, _ j: Int) -> V {
        let u = 0.5*Double(i)-0.25, v = 0.5*Double(j)-0.25
        let x = Int(floor(u)), y = Int(floor(v)), t = u-Double(x)
        return mix(mix(at(x,y),at(x+1,y),t),mix(at(x,y+1),at(x+1,y+1),t),v-Double(y))
    }
}

func build(_ scene: inout DocumentSnapshot, _ body: MeshObjectData, _ d: Detail) throws {
    guard let sid = body.materialSlots[0], let lid = body.materialSlots[6],
          var skin = scene.materials[sid], var lips = scene.materials[lid],
          let base = skin.baseColorTexture, let normal = skin.normalTexture, let mr = skin.metallicRoughnessTexture,
          lips.baseColorTexture?.imageID == base.imageID,
          lips.normalTexture?.imageID == normal.imageID else { throw error("Missing fitted Iona skin maps.") }
    let albedo = try Raster(scene,base.imageID,true)
    let normals = try Raster(scene,normal.imageID,false)
    let packed = try Raster(scene,mr.imageID,false)
    let field = Field(seed:d.seed)
    let pores = follicles(field)
    var pigment = [UInt8](repeating:255,count:size*size*4)
    var sheen = pigment, surface = pigment
    var heights = [Double](repeating:0,count:size*size)
    for j in 0..<size {
        let y = 192.64-(Double(j)+0.5)*step
        for i in 0..<size {
            let x = (Double(i)+0.5)*step-96.32, a = abs(x)
            let idx = j*size+i, k = 4*idx
            let old = albedo.up(i,j)
            let channels = packed.up(i,j)
            let lip = ease(0.88,1.26,hypot(a/26.6,(y-53.5)/10.6))
            let rim = ease(0.76,1.17,hypot((a-32)/18.5,(y-120.4)/10.1))
            let mask = ease(82,63,a)*ease(0,18,y)*ease(185,166,y)*lip*rim
            var color = old, rough = channels.y
            if mask > 0 {
                let pore = max(-0.5,min(1.45,Double(pores[idx])))
                let fine = field.noise(x*4.9,y*5.7,1)
                let skinGrain = field.noise(x*1.95+0.32*fine,y*2.40,2)
                let medium = field.noise(x*0.51,y*0.57,3)
                let flush = field.noise(x*0.091+0.13*medium,y*0.103,4)
                let olive = field.noise(x*0.17,y*0.18,5)
                let broken = field.noise(x*2.3,y*2.4,6)
                let wing = g((a-13)/8)*g((y-82)/7)
                let cheek = g((a-36)/18)*g((y-90)/16)
                let tip = g(a/10)*g((y-85)/11)
                let nose = g(a/12)*g((y-97)/27)
                let brow = g(a/38)*g((y-151)/19)
                let chin = g(a/18)*g((y-26)/13)
                let under = g((a-32)/16)*g((y-106)/9)
                let down = g((a-32)/14)*g((y-57)/18)
                let oil = min(1,0.97*nose+0.30*wing+0.57*brow+0.32*chin+0.40*cheek)
                let wrinkle = creases(x,y,d,skinGrain,medium)
                // The signed height is in millimetres. High frequency remains
                // in the normals even where the diffuse response is softened.
                let fineLines = fine*0.008+skinGrain*0.010+medium*0.007
                let shaft = (0.039+0.014*d.maturity)*pore
                heights[idx] = mask*(fineLines-shaft-0.067*wrinkle)
                let micro = skinGrain*5.2 + fine*5.3 + medium*3.5
                let speck = ease(0.53,0.97,broken*0.26+skinGrain*0.26+medium*0.64+0.16*olive)
                let sun = speck*(5+17*d.maturity)*(0.30+0.70*cheek+0.52*brow)
                let redness = 0.52*flush+0.40*medium+0.14*skinGrain+0.70*cheek+0.59*tip+0.58*wing+0.17*chin
                let blood = V(4.8,-8.2,-6.8)*redness
                let gold = V(1.5,0.1,-5.6)*(olive+0.36*flush)
                // Small clusters of diffuse pigment sit below the specular
                // structure. Keep them independent of the pore floor.
                let island = field.noise(x*0.84+0.25*medium,y*0.76+0.29*flush,7)
                let cluster = ease(0.40,0.86,island*0.78+0.37*olive+0.21*broken)
                let spots = cluster*(1+0.50*medium)*(0.15+0.85*d.maturity)*(0.25+0.80*cheek+0.54*brow)
                let weather = V(11,18,21)*spots
                let philtrum = g((y-70)/10)*g(x/18)
                let local = V(repeating:micro) + blood + gold - weather - V(3,9,9)*philtrum
                let shadows = V(0.80,1.0,1.07)*(22*pore+sun+21*wrinkle)
                let tint = V(4.0,-1.8,0.8)*under + V(2,1,-1)*brow
                let u = i/2, v = j/2
                let nearby = (albedo.at(u-3,v)+albedo.at(u+3,v)+albedo.at(u,v-3)+albedo.at(u,v+3))*0.25
                let pigmentBase = mix(old,nearby,0.10+0.45*under+0.30*down)
                // Keep slight headroom for red and gold on pale atlas texels.
                let skinColor = pigmentBase*V(1.002,0.984,0.975) + local + tint - shadows
                color = mix(old,skinColor,mask)
                let spread = 0.049*skinGrain+0.042*fine+0.053*medium+0.021*flush
                let gloss = 0.448 - 0.122*oil + spread + 0.025*d.maturity + 0.079*pore + 0.04*wrinkle
                rough += mask*(min(0.69,max(0.26,gloss))*255/0.71-rough)
            }
            pigment[k] = byte(color.x)
            pigment[k+1] = byte(color.y)
            pigment[k+2] = byte(color.z)
            sheen[k] = byte(channels.x)
            sheen[k+1] = byte(rough)
            sheen[k+2] = byte(channels.z)
        }
    }
    for j in 0..<size {
        for i in 0..<size {
            let idx = j*size+i, k = 4*idx
            let p = normals.up(i,j)/127.5-V(repeating:1)
            let dx = heights[min(idx+1,heights.count-1)]-heights[max(idx-1,0)]
            let dy = heights[min(idx+size,heights.count-1)]-heights[max(idx-size,0)]
            let slope = V(-dx,dy,0)/(2*step)
            let t = simd_normalize(V(0.46*p.x,0.46*p.y,max(0.3,p.z))+slope)
            surface[k] = byte(127.5*(1+t.x))
            surface[k+1] = byte(127.5*(1+t.y))
            surface[k+2] = byte(127.5*(1+t.z))
        }
    }
    func attach(_ name:String, _ pixels:[UInt8], _ srgb:Bool) throws -> ImageID {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8:Data(pixels),width:size,height:size,isSRGB:srgb).get()
        let map = ImageResource(name:name,format:.png,width:size,height:size,encodedBytes:png)
        scene.images[map.id] = map
        print(name, map.sha256)
        return map.id
    }
    let tone = try attach("Complexion • pigment",pigment,true)
    skin.baseColorTexture?.imageID = tone
    lips.baseColorTexture?.imageID = tone
    skin.normalTexture?.imageID = try attach("Complexion • pores and folds",surface,false)
    skin.metallicRoughnessTexture?.imageID = try attach("Complexion • oil balance",sheen,false)
    skin.roughnessFactor = 0.71
    skin.normalScale = 1
    skin.subsurfaceFactor = 0.20
    scene.materials[sid] = skin
    scene.materials[lid] = lips
}

let args = CommandLine.arguments
guard args.count == 4 else { throw error("dermis SOURCE.macpoly RESULT.macpoly fit.json") }
let original = try PackageReader().read(at:URL(fileURLWithPath:args[1])).snapshot
guard let person = original.objects.values.first(where:{$0.name=="Iona"}),
      let body = person.kind.meshData, body.materialSlots.count == 19,
      StudioCranialDepth(in:original,person:person.id) != nil,
      StudioPortraitAppearance(in:original,person:person.id).age == 0 else {
    throw error("Start from the fitted neutral-age strand project.")
}
let d = try Detail(URL(fileURLWithPath:args[3]))
print("Surface", d)
var scene = original
try build(&scene,body,d)
let url = URL(fileURLWithPath:args[2])
_ = try PackageWriter().write(snapshot:scene,to:url)
let saved = try PackageReader().read(at:url).snapshot
precondition(saved.semanticHash() == scene.semanticHash() && saved.clips == original.clips)
precondition(saved.objects == original.objects && saved.propertyAnimation == original.propertyAnimation)
precondition(StudioCranialDepth(in:saved,person:person.id) != nil)
print("Reopened",url.path)
