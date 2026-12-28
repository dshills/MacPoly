import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

typealias V = SIMD3<Double>
let origin = V(0, 1.72 - 0.14 * 1.72, 0)
func ease(_ lo: Double, _ hi: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - lo) / (hi - lo)))
    return t * t * (3 - 2 * t)
}
func bell(_ x: Double) -> Double { exp(-x * x) }

struct Reference: Decodable {
    struct Face: Decodable { let lb, rb: [[Double]] }
    let width, height: Int
    let faces: [Face]
}

// Estimate pigment coverage in short vertical cross-sections of the
// brow. Use the shoulder above each section as the local skin reference.
func measurements(_ file:String, _ photo:String) throws -> (Double,Double,Double,Double) {
    let ref = try JSONDecoder().decode(Reference.self,from:Data(contentsOf:URL(fileURLWithPath:file)))
    let f = ref.faces[0]
    guard let img = ColorService.decodeRGBA8(data:try Data(contentsOf:URL(fileURLWithPath:photo)),isSRGB:true),
          img.width == ref.width, img.height == ref.height else {
        throw PolyCoreError.invalidOperation("Reference dimensions do not match brow landmarks.")
    }
    func luminance(_ x: Int, _ y: Int) -> Double {
        let i = 4*(min(img.height-1,max(0,y))*img.width+min(img.width-1,max(0,x)))
        return Double(img.bytes[i])*0.5+Double(img.bytes[i+1])*0.4+Double(img.bytes[i+2])*0.1
    }
    var sections = [V]()
    for (side, values) in [(1.0, f.rb), (-1.0, f.lb)] {
        let p = values.sorted { $0[0]*side < $1[0]*side }
        let width = abs(p[5][0]-p[0][0])
        func center(_ i:Int) -> SIMD2<Double> {
            SIMD2(p[i][0]+p[i+1][0],p[i][1]+p[i+1][1])/2
        }
        for section in 0..<9 {
            let t = 0.1+Double(section)*0.10
            let a = t < 0.5 ? 0 : 2
            let q = center(a)+(center(a+2)-center(a))*(t*2-Double(a/2))
            var rows = [Double]()
            for j in -34...17 {
                let y = Int((q.y + width*Double(j)/100).rounded())
                var sum = 0.0
                for offset in -3...3 { sum += luminance(Int(q.x)+offset,y) }
                rows.append(sum/7)
            }
            let top = max(1,rows.prefix(14).sorted()[8])
            let floor = rows.suffix(29).sorted()[2]
            let contrast = max(1,top-floor)
            var area = 0.0, moment = 0.0
            for j in -14...13 {
                let d = ease(0.45,0.90,(top-rows[j+34])/contrast)
                area += d
                moment += d*Double(j)
            }
            sections.append(V(area,contrast/top,q.y/width*100+moment/max(area,1)))
        }
    }
    func mean(_ a: Range<Int>) -> V {
        a.reduce(V.zero) { $0 + (sections[$1]+sections[$1+9])*0.5 }/Double(a.count)
    }
    let avg = mean(0..<7)
    let arch = mean(0..<2).z-mean(4..<6).z
    print("Sections",sections.prefix(9).map{Int($0.x.rounded())},avg,arch)
    return (avg.x,avg.y,arch,mean(4..<7).x / max(1,mean(0..<3).x))
}

// Work in master-space millimetres. Pool both sides to cancel head roll.
struct Arch {
    let halfWidth, rise, drop, taper, calibre: Double
    let seed: UInt64
    init(_ file: String, _ photo: String) throws {
        let ref = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        let bad = PolyCoreError.invalidOperation("Expected one face with two six-point brow outlines.")
        guard ref.faces.count == 1 else { throw bad }
        let face = ref.faces[0]
        var mean = V.zero
        for (side, values) in [(1.0, face.rb), (-1.0, face.lb)] {
            guard values.count == 6, values.allSatisfy({$0.count == 2}) else { throw bad }
            let p = values.sorted { $0[0]*side < $1[0]*side }
            let width = abs(p[5][0]-p[0][0])
            guard width > 2 else { throw bad }
            func y(_ k: Int) -> Double { (p[k][1]+p[k+1][1])/2 }
            mean += V(abs(p[2][1]-p[3][1]), y(0)-y(2), y(4)-y(2)) * (21 / width)
        }
        let (breadth,contrast,curve,fullness) = try measurements(file,photo)
        halfWidth = min(4.95,max(2.85,mean.x*0.19 + (breadth-6.0)*0.31))
        taper = min(1.14,max(0.62,fullness+0.18))
        calibre = min(1.12,max(0.77,0.93+0.8*(contrast-0.65)))
        seed = UInt64(breadth*1e7)
        rise = min(7.6,max(2.25,1.4 + 0.26*mean.y + 0.35*curve))
        drop = min(10,max(5,2.8 + 0.55*mean.z))
    }
    func center(_ x: Double) -> Double {
        let crown = 135.7 + rise * 0.84
        let t = max(0,min(1,(x-13)/27))
        return crown - rise*0.84*(1-t)*(1-t)*(1+1.18*t) - drop*0.68*pow(max(0,(x-40)/18),1.67)
    }
    func width(_ x: Double) -> Double {
        halfWidth * (1+(taper-1)*ease(19,42,x)) * (0.78 + 0.22*ease(12,22,x)) * (1 - 0.74*ease(31,59,x))
    }
}

func restoreSkin(_ scene: inout DocumentSnapshot, _ body: MeshObjectData, _ arch: Arch) throws {
    guard let material = body.materialSlots[0],
          let key = scene.materials[material]?.baseColorTexture?.imageID,
          let old = scene.images[key], let map = ColorService.decodeRGBA8(data: old.encodedBytes, isSRGB: true)
    else { throw PolyCoreError.invalidOperation("Missing master skin atlas") }
    let w = map.width, h = map.height
    var bytes = map.bytes
    for j in 0..<h {
        let y = 192.64 * (1 - (Double(j) + 0.5) / Double(h))
        guard (126...154).contains(y) else { continue }
        // Sample fresh pore detail along the same meridian of the forehead.
        let source = Int((1 - (154 + (y-126)*0.84) / 192.64)*Double(h))
        for i in 0..<w {
            let x = abs(192.64 * ((Double(i) + 0.5) / Double(w) - 0.5))
            guard (4...80).contains(x) else { continue }
            let t = ease(4,13,x)*ease(78,63,x)*ease(126,131,y)*ease(154,146,y)
            let bed = bell((y-arch.center(x)+0.45)/(0.85+arch.width(x))) * ease(11,19,x)*ease(59,41,x)
            let fold = bell((y-129)/5)*bell((x-34)/20)
            for c in 0..<3 {
                let index = (j*w+i)*4+c
                let a = Double(bytes[index])
                let b = Double(map.bytes[(source*w+i)*4+c])*(1 - 0.28*bed - 0.08*fold)
                bytes[index] = UInt8(clamping: Int((a+(b-a)*t).rounded()))
            }
        }
    }
    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: w, height: h, isSRGB: true).get()
    let atlas = ImageResource(name: "Iona • brow skin", format: .png, width: w, height: h, encodedBytes: png)
    scene.images[atlas.id] = atlas
    for i in [0, 6] {
        if let m = body.materialSlots[i], scene.materials[m]?.baseColorTexture?.imageID == key {
            scene.materials[m]!.baseColorTexture?.imageID = atlas.id
        }
    }
}

struct Anchor {
    let ids: [UInt64], w: V, p: V
}
struct Triangle {
    let ids: [UInt64], a, b, c: V, det: Double
    init(_ ids: [UInt64], _ positions: [UInt64:V]) {
        self.ids = ids
        a = positions[ids[0]]!
        b = positions[ids[1]]! - a
        c = positions[ids[2]]! - a
        det = b.x*c.y-b.y*c.x
    }
    func hit(_ x: Double, _ y: Double) -> Anchor? {
        let u = ((x-a.x)*c.y-(y-a.y)*c.x)/det
        guard u >= 0 && u <= 1 else { return nil }
        let v = ((y-a.y)*b.x-(x-a.x)*b.y)/det
        guard v >= 0 && u+v <= 1 else { return nil }
        return Anchor(ids: ids, w: V(1-u-v,u,v), p: a+b*u+c*v)
    }
}
func skin(_ mesh: MeshHandle) -> [Triangle] {
    let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, (V(pgVec3d:$0.position)-origin)*1000) })
    let cs = mesh.corners
    var triangles = [Triangle]()
    for f in mesh.faces where f.materialSlot == 0 {
        let ids = (f.cornerStart..<(f.cornerStart+f.cornerCount)).map { cs[Int($0)].vertexID }
        guard ids.contains(where:{ let p = points[$0]!;return (120...160).contains(p.y) && p.z > 25 }) else { continue }
        for k in 2..<ids.count {
            let tri = Triangle([ids[0],ids[k-1],ids[k]],points)
            if abs(tri.det) > 1e-10 { triangles.append(tri) }
        }
    }
    return triangles
}

struct Fibres {
    var positions = [V](), indices = [UInt32](), slots = [UInt32](), anchors = [Anchor]()
    var state: UInt64 = 0x3b749d10
    mutating func random() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 32) / 4294967296
    }

    mutating func grow(_ skin: [Triangle], _ arch: Arch) throws {
        state ^= arch.seed
        for sign in [-1.0, 1.0] {
            for k in 0..<480 {
                let t = (Double(k)+random())/480
                let x = 12.0 + 40.3*t*(0.80 + 0.2*t) + (random()-0.5)*2.2
                let fine = random() < 0.11 || x < 12.3
                // Stratify across the bed to avoid accidental bare patches.
                let band = (Double((k*5)%13)+random())/13
                let s = (2*band-1)*(0.78+0.37*random()) + (random()-0.5)*0.16
                let root = arch.width(x)*s
                let sweep = ease(-0.06,0.30,t)
                let length = (fine ? 0.59 : 1.0)*(0.67+0.62*random())
                let dx = (2.5 + 3.65*sweep + 2.6*(random()-0.5))*length
                let lift = 2.35*(1-sweep) + 0.46 - 0.56*t
                let dy = (lift - root*(0.36+0.24*sweep) + (random()-0.5)*1.86)*length
                let bend = 0.18 + 0.46*(random()-0.5) - s*0.14
                let radius = arch.calibre*(0.042 + 0.041*random())*(fine ? 0.53 : 1.0)*(1-0.34*t*t)
                let tone = fine ? 4 : Int(4*pow(random(),1.13))
                let height = 0.19 + random()*0.40
                let phase = random()*2*Double.pi
                let start = anchors.count
                var curve = [V]()
                for ring in 0...5 {
                    let u = Double(ring)/5
                    let px = x+dx*u*(0.76+0.24*u)
                    let py = arch.center(px)+root+dy*u+bend*sin(.pi*u)
                    var best: Anchor?
                    for tri in skin {
                        if let a = tri.hit(sign*px,py), a.p.z > (best?.p.z ?? 0) { best = a }
                    }
                    guard let a = best else { throw PolyCoreError.invalidOperation("No brow skin at \(px), \(py)") }
                    anchors.append(a)
                    curve.append(a.p + V(0,0,0.025 + height*sin(2.48*u)+0.12*u))
                }
                for ring in 0...5 {
                    let axis = simd_normalize(curve[min(5,ring+1)]-curve[max(0,ring-1)])
                    let side = simd_normalize(simd_cross(axis,V(0,0,1)))
                    let normal = simd_cross(axis,side)
                    let r = radius * [0.75,1.0,0.94,0.78,0.47,0.08][ring]
                    let base = UInt32(positions.count)
                    for i in 0..<3 {
                        let angle = phase + Double(i)*2*Double.pi/3
                        let point = curve[ring] + r*(cos(angle)*side + sin(angle)*normal)
                        positions.append(origin+point/1000)
                        if ring == 0 { continue }
                        let l = base+UInt32(i), q = base+UInt32((i+1)%3)
                        indices += [l-3,q-3,q,l-3,q,l]
                        slots += [UInt32(14+tone),UInt32(14+tone)]
                    }
                }
                precondition(anchors.count == start+6)
            }
        }
    }
}

func fit(_ scene: inout DocumentSnapshot, _ id: ObjectID, _ arch: Arch) throws {
    var actor = scene.objects[id]!
    var body = actor.kind.meshData!
    let mesh = scene.meshes[body.meshID]!
    guard mesh.vertexCount == 39170, body.materialSlots.count == 14, var binding = body.skinBinding else {
        throw PolyCoreError.invalidOperation("Use a fitted Iona master without strand brows.")
    }
    var fibres = Fibres()
    try fibres.grow(skin(mesh),arch)
    let tubes = try MeshHandle.buildFromRaw(positions:fibres.positions,
        faceCornerCounts:Array(repeating:3,count:fibres.slots.count),faceVertexIndices:fibres.indices,
        faceMaterialSlots:fibres.slots).get().mesh
    // Retain the legacy brow ribbon's IDs and color link, but tuck it
    // behind the forehead to prevent silhouette lines from its edges.
    let cs = mesh.corners
    var ribbon = Set<UInt64>()
    for f in mesh.faces where f.materialSlot == 10 {
        for j in f.cornerStart..<(f.cornerStart+f.cornerCount) { ribbon.insert(cs[Int(j)].vertexID) }
    }
    guard let m = body.materialSlots[10], scene.materials[m]?.baseColorFactor.w == 0,
          !ribbon.isEmpty else { throw PolyCoreError.invalidOperation("Expected transparent brow strips") }
    let positions = mesh.vertices.map { V(pgVec3d:$0.position) - V(0,0,ribbon.contains($0.id) ? 0.014 : 0) }
    guard let base = mesh.deformedKeepingFolds(to:positions) else { throw PolyCoreError.invalidOperation("Cannot recess brow strip") }
    let joined = try base.join(secondary:tubes).get().mesh
    precondition(joined.vertices.prefix(mesh.vertexCount).elementsEqual(base.vertices, by: { $0.id == $1.id && V(pgVec3d:$0.position) == V(pgVec3d:$1.position) }))
    let ids = Array(joined.vertices.dropFirst(mesh.vertexCount).map(\.id))
    var keys = body.shapeKeys
    for (i,a) in fibres.anchors.enumerated() {
        guard let weight = binding.vertexWeights[a.ids[0]], weight == binding.vertexWeights[a.ids[1]],
              weight == binding.vertexWeights[a.ids[2]] else { throw PolyCoreError.invalidOperation("Mixed brow weights") }
        let ring = ids[(3*i)..<(3*i+3)]
        for v in ring { binding.vertexWeights[v] = weight }
        for k in keys.indices {
            var d = V.zero
            for j in 0..<3 { d += (keys[k].vertexDeltas[a.ids[j]] ?? .zero)*a.w[j] }
            if simd_length_squared(d) > 1e-20 {
                for v in ring { keys[k].vertexDeltas[v] = d }
            }
        }
    }
    try restoreSkin(&scene,body,arch)
    // Preserve neutral dark roots and bring through warm or silver tones
    // from the fitted scalp. Use one palette rule for every reference.
    let hair = scene.objects.values.first { $0.kind.meshData?.skinBinding?.vertexWeights.count == 791996 }
    let baseID = hair?.kind.meshData?.materialSlots.first ?? nil
    let tint = baseID.flatMap { scene.materials[$0]?.baseColorFactor } ?? SIMD4<Double>(0.008,0.006,0.005,1)
    let warm = ease(0.004,0.051,tint.x-tint.z)
    let cool = ease(0.001,0.010,tint.z)*(1-warm)
    let colour = V(1.0+1.30*warm+0.27*cool,1.0+0.21*warm+0.55*cool,1.0+0.92*cool)
    print("Fibre tint",colour)
    for (i,c) in [V(0.018,0.009,0.006),V(0.034,0.018,0.011),V(0.055,0.030,0.018),
                  V(0.085,0.049,0.031),V(0.145,0.086,0.058)].enumerated() {
        let material = MaterialResource(name:"Brow • fibre \(i+1)",baseColorFactor:SIMD4(c*colour,1),metallicFactor:0,roughnessFactor:0.64)
        scene.materials[material.id] = material
        body.materialSlots.append(material.id)
    }
    body.skinBinding = binding
    body.shapeKeys = keys
    actor.kind = .mesh(body)
    scene.objects[id] = actor
    scene.meshes[body.meshID] = joined
    print("Strands",ids.count/18,"triangles",fibres.slots.count,arch)
}
let args = CommandLine.arguments
guard args.count == 5 else { throw PolyCoreError.invalidOperation("browpass original.macpoly output.macpoly Input-Front.json Input-Front.png") }
let original = try PackageReader().read(at: URL(fileURLWithPath:args[1])).snapshot
guard let id = original.objects.values.first(where: { $0.name == "Iona" })?.id,
      StudioCranialDepth(in:original,person:id) != nil else { throw PolyCoreError.invalidOperation("Expected fitted Iona") }
var scene = original
try fit(&scene,id,Arch(args[3],args[4]))
let url = URL(fileURLWithPath:args[2])
_ = try PackageWriter().write(snapshot:scene,to:url)
let saved = try PackageReader().read(at:url).snapshot
precondition(saved.semanticHash() == scene.semanticHash() && saved.clips == original.clips)
precondition(StudioCranialDepth(in:saved,person:id) != nil)
let old = original.objects[id]!.kind.meshData!, new = saved.objects[id]!.kind.meshData!
precondition(old.shapeKeys.count == new.shapeKeys.count)
for (a,b) in zip(old.shapeKeys,new.shapeKeys) {
    precondition(a.id == b.id && a.weight == b.weight && a.vertexDeltas.allSatisfy { b.vertexDeltas[$0.key] == $0.value })
}
precondition(old.skinBinding!.vertexWeights.allSatisfy { new.skinBinding!.vertexWeights[$0.key] == $0.value })
print("Reopened",url.path)
