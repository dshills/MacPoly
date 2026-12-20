// Original rangefinder still life. No external geometry, fonts or textures.
import Foundation
import simd
import PolyCore
import PolyStorage

typealias V = SIMD3<Double>
typealias P = SIMD2<Double>
let tau = 2.0 * Double.pi

// Counterclockwise contours in XY, progressing from -Z to +Z.
func loft(_ rings:[[V]], smooth:Bool = false) throws -> MeshHandle {
    let n = rings[0].count
    var counts = [UInt32(n)]
    var indices = Array((0..<UInt32(n)).reversed())
    for j in 1..<rings.count {
        precondition(rings[j].count == n)
        for i in 0..<n {
            let a = (j-1)*n+i, b = (j-1)*n+(i+1)%n
            counts.append(4)
            indices += [a,b,b+n,a+n].map(UInt32.init)
        }
    }
    counts.append(UInt32(n))
    indices += (0..<n).map { UInt32(n*(rings.count-1)+$0) }
    let m = try MeshHandle.buildFromRaw(positions:rings.flatMap{$0},faceCornerCounts:counts,
                                        faceVertexIndices:indices).get().mesh
    return smooth ? try m.setFaceAttributes(faceIDs:m.faces.map(\.id),smooth:true).get().mesh : m
}

func disk(_ r:Double, _ length:Double, _ bevel:Double, _ sides:Int = 96) throws -> MeshHandle {
    let d = length/2, b = min(min(bevel,d*0.8),r*0.8)
    let path = b == 0 ? [P(r,-d),P(r,d)] : [P(r-b,-d),P(r,-d+b),P(r,d-b),P(r-b,d)]
    return try loft(path.map { p in
        (0..<sides).map { i in
            let a = tau*Double(i)/Double(sides)
            return V(cos(a)*p.x,sin(a)*p.x,p.y)
        }
    })
}

func casing(_ size:V, _ radius:Double, _ bevel:Double) throws -> MeshHandle {
    let d = size.z/2, b = bevel
    let path = [P(radius-b,-d),P(radius,-d+b),P(radius,d-b),P(radius-b,d)]
    return try loft(path.map { p in
        var points = [V]()
        for k in 0..<4 {
            let x = (size.x/2-radius)*(k == 0 || k == 3 ? 1 : -1)
            let y = (size.y/2-radius)*(k < 2 ? 1 : -1)
            for i in 0...8 {
                let a = tau*(Double(k)+Double(i)/8)/4
                points.append(V(x+p.x*cos(a),y+p.x*sin(a),p.y))
            }
        }
        return points
    })
}

@main struct Iris {
    static func main() throws {
        var scene = DocumentSnapshot.makeEmpty(name:"Iris")
        let root = scene.rootCollectionID
        func finish(_ name:String,_ rgb:V,_ rough:Double,_ metal:Double = 0) -> MaterialID {
            let m = MaterialResource(name:name,baseColorFactor:SIMD4(rgb,1),metallicFactor:metal,
                                     roughnessFactor:rough,doubleSided:true)
            scene.materials[m.id] = m
            return m.id
        }
        let black = finish("Graphite",[0.012,0.017,0.021],0.34,0.6)
        let ink = finish("Vulcanite",[0.005,0.008,0.011],0.52)
        let teal = finish("Petrol",[0.012,0.15,0.154],0.51,0.16)
        let gold = finish("Honey brass",[0.91,0.52,0.16],0.24,0.91)
        let chrome = finish("Brushed nickel",[0.66,0.74,0.77],0.25,0.84)
        let ivory = finish("Bone enamel",[0.92,0.86,0.65],0.27,0.14)
        let red = finish("Vermilion",[0.92,0.038,0.009],0.3,0.17)
        let plum = finish("Anti-reflection coating",[0.069,0.013,0.083],0.09,0.69)
        let glass = finish("Optical blue",[0.008,0.056,0.103],0.052,0.64)
        let stage = finish("Seamless blue",[0.071,0.129,0.19],0.82)
        let up = Quatd(axis:[1,0,0],angleDegrees:-90)
        @discardableResult func add(_ name:String,_ kind:ObjectKind,_ pose:Transform) -> ObjectID {
            let item = SceneObject(name:name,collectionID:root,childOrder:scene.objectOrder.count,
                                   transform:pose,kind:kind)
            scene.objects[item.id] = item
            scene.objectOrder.append(item.id)
            scene.collections[root]?.objectIDs.append(item.id)
            return item.id
        }
        func put(_ name:String,_ mesh:MeshHandle,_ material:MaterialID,_ center:V,
                 _ rotation:Quatd = .identity,_ scale:V = [1,1,1]) {
            if scene.meshes[mesh.meshID] == nil {
                scene.meshes[mesh.meshID] = mesh
                scene.meshNames[mesh.meshID] = name
            }
            add(name,.mesh(.init(meshID:mesh.meshID,materialSlots:[material])),
                .init(translation:center,rotation:rotation,scale:scale))
        }
        put("Ground",.cube(size:[600,0.1,600]),stage,[0,-0.05,0])
        put("Chassis",try casing([4.36,1.29,2.46],0.32,0.045),black,[0,1.27,0],up)
        put("Sole",try casing([4.4,1.33,0.19],0.34,0.023),chrome,[0,0.095,0],up)
        put("Cover",try casing([4.39,1.33,1.64],0.34,0.017),teal,[0,1.04,0],up)
        put("Upper",try casing([4.4,1.34,0.64],0.34,0.038),chrome,[0,2.213,0],up)
        put("Gilt rim",try casing([4.41,1.35,0.037],0.34,0.01),gold,[0,1.877,0],up)
        let ribs = MeshHandle.cube(size:[0.019,1.51,0.022])
        for i in 0..<16 {
            put("Grip \(i)",ribs,black,[-1.81+0.046*Double(i),1.045,0.667])
        }
        for (i,x) in [-1.61,1.62].enumerated() {
            let r = i == 0 ? 0.34 : 0.4
            put("Dial \(i)",try disk(r,0.21,0.018),black,[x,2.637,0],up)
            let tooth = MeshHandle.cube(size:[0.02,0.137,0.021])
            for j in 0..<64 {
                let a = tau*Double(j)/64
                put("Knurl \(i)-\(j)",tooth,chrome,[x+r*sin(a),2.64,r*cos(a)],.init(axis:[0,1,0],angleRadians:a))
            }
            put("Dial cap \(i)",try disk(r+0.01,0.045,0.01),chrome,[x,2.754,0],up)
            put("Dial inset \(i)",try disk(r*0.68,0.017,0.004),black,[x,2.782,0],up)
            put("Dial hub \(i)",try disk(0.079,0.02,0.006),gold,[x,2.799,0],up)
        }
        put("Release",try disk(0.184,0.099,0.015),gold,[-0.923,2.581,0.09],up)
        put("Trigger",try disk(0.14,0.066,0.02),red,[-0.923,2.657,0.09],up)
        put("Shoe",try casing([0.77,0.53,0.073],0.055,0.019),black,[0,2.566,-0.11],up)
        put("Shoe plate",try casing([0.54,0.46,0.041],0.046,0.016),chrome,[0,2.622,-0.11],up)
        put("Finder surround",try casing([0.78,0.475,0.096],0.093,0.027),black,[1.375,2.212,0.7])
        put("Prism trim",try casing([0.66,0.36,0.045],0.067,0.013),gold,[1.375,2.212,0.754])
        put("Prism",try casing([0.6,0.303,0.03],0.055,0.008),glass,[1.375,2.212,0.786])
        put("Meter",try casing([0.36,0.35,0.06],0.044,0.011),black,[-0.613,2.223,0.686])
        put("Meter filter",try casing([0.277,0.267,0.042],0.037,0.009),plum,[-0.613,2.223,0.731])
        put("Badge",try disk(0.172,0.058,0.014),gold,[-1.59,2.218,0.69])
        put("Seal",try disk(0.146,0.023,0.009),red,[-1.59,2.218,0.73])
        let star = MeshHandle.cube(size:[0.023,0.21,0.012])
        for i in 0..<4 {
            put("Spark \(i)",star,ivory,[-1.59,2.218,0.748],.init(axis:[0,0,1],angleDegrees:45*Double(i)))
        }
        // Small raised lettering drawn from line segments.
        let stamp = MeshHandle.cube(size:[1,1,1])
        let letters:[[P]] = [
            [[0,0],[0,1]],
            [[0,0],[0,1],[0.51,1],[0.68,0.87],[0.68,0.61],[0.51,0.49],[0,0.49]],
            [[0.27,0.49],[0.7,0]],
            [[0,0],[0,1]],
            [[0,0.09],[0.16,0],[0.54,0],[0.68,0.13],[0.68,0.38],[0.55,0.49],[0.14,0.49],[0,0.61],[0,0.85],[0.16,1],[0.52,1],[0.68,0.9]]
        ]
        for (i,path) in letters.enumerated() {
            for j in 1..<path.count {
                let a = path[j-1], b = path[j], d = b-a
                let x = -0.055 + 0.153*([0.0,0.59,0.59,1.94,2.53][i]+0.5*(a.x+b.x))
                put("Letter \(i) \(j)",stamp,black,[x,2.298+0.0765*(a.y+b.y),0.673],
                    .init(axis:[0,0,1],angleRadians:atan2(d.y,d.x)),[simd_length(d)*0.153+0.008,0.019,0.009])
            }
        }
        let c = V(0.18,1.177,0)
        let barrel:[(String,Double,Double,Double,MaterialID)] = [
            ("Mount",1.057,0.166,0.741,black),("Flange",1.004,0.058,0.847,chrome),
            ("Coupling",0.948,0.187,0.952,black),("Stop",0.96,0.043,1.067,gold),
            ("Helicoid",0.904,0.354,1.252,ink),("Index",0.922,0.052,1.447,chrome),
            ("Front ring",0.914,0.094,1.513,black),("Faceplate",0.884,0.055,1.58,ink),
            ("Gold thread",0.698,0.022,1.61,gold),("Inner",0.679,0.018,1.631,black),
            ("Lens edge",0.618,0.021,1.645,plum),("Stop down",0.561,0.022,1.664,ink),
            ("Coating",0.529,0.019,1.681,glass),("Optic",0.46,0.013,1.696,plum)]
        for (name,r,h,z,m) in barrel {
            put(name,try disk(r,h,min(0.019,h*0.28),128),m,c+V(0,0,z))
        }
        let grip = MeshHandle.cube(size:[0.026,0.031,0.284])
        let tick = MeshHandle.cube(size:[0.013,0.072,0.006])
        let heavy = MeshHandle.cube(size:[0.018,0.109,0.006])
        let ruby = MeshHandle.cube(size:[0.039,0.103,0.006])
        for i in 0..<120 {
            let a = tau*Double(i)/120, q = Quatd(axis:[0,0,1],angleRadians:a)
            func ring(_ r:Double,_ z:Double) -> V { c+V(-sin(a)*r,cos(a)*r,z) }
            put("Focus grip \(i)",grip,black,ring(0.91,1.252),q)
            if i == 0 { put("Center index",ruby,red,ring(0.795,1.61),q) }
            else if i%10 == 0 { put("Major \(i)",heavy,gold,ring(0.792,1.61),q) }
            else if i%2 == 0 { put("Minor \(i)",tick,ivory,ring(0.808,1.61),q) }
        }
        let optic = try loft([P(0.439,1.698),P(0.436,1.708),P(0.395,1.74),P(0.32,1.772),P(0.218,1.805),P(0.115,1.82),P(0.042,1.824)].map { p in
            (0..<96).map { i in
                let a = tau*Double(i)/96
                return V(cos(a)*p.x,sin(a)*p.x,p.y)
            }
        },smooth:true)
        put("Objective",optic,glass,c)
        put("Timer",try disk(0.16,0.106,0.021),gold,[1.625,1.474,0.711])
        put("Timer button",try disk(0.106,0.048,0.007),black,[1.625,1.474,0.781])
        put("Timer arm",try casing([0.1,0.467,0.051],0.048,0.014),chrome,[1.564,1.294,0.832],
            .init(axis:[0,0,1],angleDegrees:-18))
        let camera = add("Portrait",.camera(.init(projection:.perspective(focalLengthMM:56))),
            CameraMath.cameraWorldTransform(eye:[4.3,3.86,8.56],target:[0,1.32,0.31]))
        scene.renderSettings = .init(width:1600,height:1120,activeCameraID:camera)
        scene.calibratedLighting = true
        scene.environment = .init(backgroundColor:[0.083,0.118,0.16],exposureStops:0,ambientIntensity:0.32)
        scene.filmColor = try PackageReader().read(at:URL(fileURLWithPath:"docs/milestones/Transit.macpoly")).snapshot.filmColor
        func light(_ name:String,_ eye:V,_ power:Double,_ size:P,_ tint:V) {
            add(name,.light(.init(kind:.area(width:size.x,height:size.y),color:tint,intensity:power)),
                CameraMath.cameraWorldTransform(eye:eye,target:[0,1.25,0.5]))
        }
        light("Softbox",[-3.1,5,4],610,[3.2,3.6],[1,0.857,0.65])
        light("Vertical strip",[4,3.7,1.4],410,[0.64,3.5],[0.53,0.79,1])
        light("Backlight",[-1.8,4.6,-3],990,[4,1.2],[0.71,0.94,1])
        light("Catchlight",[-3.6,2.1,4.4],60,[0.43,2.32],[1,0.53,0.26])
        let out = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
        if CommandLine.arguments.count > 2 {
            let resaved = CommandLine.arguments[2] == "resaved"
            var returned = try PackageReader().read(at:out.appendingPathComponent(resaved ? "FromBlender.macpoly" : "Converted.macpoly")).snapshot
            // Native display and world settings are not represented by the scene-only format.
            returned.calibratedLighting = true
            returned.filmColor = scene.filmColor
            returned.environment = scene.environment
            precondition(returned.objects.count == scene.objects.count && returned.renderSettings.width == 1600)
            _ = try PackageWriter().write(snapshot:returned,to:out.appendingPathComponent(resaved ? "RoundTrip.macpoly" : "Replay.macpoly"))
        } else {
            _ = try PackageWriter().write(snapshot:scene,to:out.appendingPathComponent("Iris.macpoly"))
            print(scene.objects.count,"objects",scene.meshes.count,"meshes")
        }
    }
}
