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
    init(_ scene: DocumentSnapshot, _ id: ImageID, _ srgb: Bool, allowFullSize: Bool = false) throws {
        guard let img = scene.images[id],
              let raw = ColorService.decodeRGBA8(data:img.encodedBytes,isSRGB:srgb),
              raw.width == raw.height, raw.width == 1024 || (allowFullSize && raw.width == size) else {
            throw error(allowFullSize ? "Expected a 1024 or 2048 square fitted map." : "Expected a 1024 square fitted map.")
        }
        n = raw.width
        pixels = raw.bytes
    }
    func at(_ i: Int, _ j: Int) -> V {
        let q = (max(0,min(j,n-1))*n+max(0,min(i,n-1)))*4
        return V(Double(pixels[q]),Double(pixels[q+1]),Double(pixels[q+2]))
    }
    func up(_ i: Int, _ j: Int) -> V {
        if n == size { return at(i,j) }
        let u = 0.5*Double(i)-0.25, v = 0.5*Double(j)-0.25
        let x = Int(floor(u)), y = Int(floor(v)), t = u-Double(x)
        return mix(mix(at(x,y),at(x+1,y),t),mix(at(x,y+1),at(x+1,y+1),t),v-Double(y))
    }
}
