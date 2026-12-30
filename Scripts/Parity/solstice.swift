// W07. Compact, editable perfume studio and calibrated comparison fixture.
import PolyExchange
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyGeometry

typealias V = SIMD3<Double>
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct Solstice {
    var scene = DocumentSnapshot.makeEmpty(name: "Solstice")
    mutating func finish(_ name: String, _ rgb: V, _ metallic: Double, _ roughness: Double) -> MaterialID {
        let m = MaterialResource(name: name, baseColorFactor: SIMD4(rgb, 1), metallicFactor: metallic,
                                 roughnessFactor: roughness, doubleSided: true)
        scene.materials[m.id] = m
        return m.id
    }

    @discardableResult
    mutating func add(_ name: String, _ kind: ObjectKind, at p: V, _ angles: V = .zero, parent: ObjectID? = nil,
                      id: ObjectID = ObjectID(), hidden: Bool = false, transform: Transform? = nil) -> ObjectID {
        let root = scene.rootCollectionID
        let tr = transform ?? Transform(translation: p, rotation: .fromEulerXYZDegrees(angles))
        scene.objects[id] = SceneObject(id: id, name: name, collectionID: root, parentID: parent,
            childOrder: scene.objectOrder.count, transform: tr, viewportVisible: !hidden, renderVisible: !hidden, kind: kind)
        scene.collections[root]?.objectIDs.append(id)
        scene.objectOrder.append(id)
        return id
    }

    @discardableResult
    mutating func part(_ name: String, _ mesh: MeshHandle, _ material: MaterialID, _ p: V, _ angles: V = .zero,
                       parent: ObjectID? = nil, mods: [ModifierSpec] = [], id: ObjectID = ObjectID(),
                       hidden: Bool = false) -> ObjectID {
        scene.meshes[mesh.meshID] = mesh
        scene.meshNames[mesh.meshID] = name
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [material], modifiers: mods)
        return add(name, .mesh(data), at: p, angles, parent: parent, id: id, hidden: hidden)
    }

    @discardableResult
    mutating func box(_ name: String, _ size: V, _ material: MaterialID, _ p: V,
                      edge: Double = 0, angles: V = .zero, parent: ObjectID? = nil) -> ObjectID {
        let mods = edge > 0 ? [ModifierSpec(kind: .bevel(width: edge, segments: 3, filter: .angle, angleDegrees: 30))] : []
        return part(name, .cube(size: size), material, p, angles, parent: parent, mods: mods)
    }

    mutating func disc(_ name: String, _ r: Double, _ h: Double, _ material: MaterialID, _ p: V,
                       _ angles: V = .zero, parent: ObjectID? = nil) {
        part(name, .cylinder(radius: r, height: h, segments: r > 0.5 ? 112 : 36), material, p, angles, parent: parent)
    }

    func oval(_ axes: V, rings: UInt32 = 20) throws -> MeshHandle {
        let sphere = MeshHandle.uvSphere(segments: 2*rings, rings: rings)
        let mesh = try sphere.rebuildingWithPositions(sphere.vertices.map { V(pgVec3d:$0.position)*axes }).get()
        return try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh
    }

    mutating func shape(_ name: String, _ axes: V, _ color: MaterialID, _ center: V,
                        _ angles: V = .zero, rings: UInt32 = 16) throws {
        part(name, try oval(axes,rings:rings),color,center,angles)
    }

    mutating func lathe(_ name:String, _ profile:[(Double,Double)], _ color:MaterialID, y:Double,
                        flutes:Int = 0, width:Double = 1) throws {
        let segments = 240
        var vertices = [V](), faces = [UInt32]()
        for (row,p) in profile.enumerated() {
            for i in 0..<segments {
                let theta = Double(i)*2*Double.pi/Double(segments)
                let radius = p.0 + (flutes == 0 ? 0 : 0.009*cos(Double(flutes)*theta))
                vertices.append([width*radius*cos(theta),p.1,radius*sin(theta)])
                if row > 0 {
                    let a = UInt32((row-1)*segments+i), b = UInt32((row-1)*segments+(i+1)%segments)
                    let n = UInt32(segments)
                    faces += [a,a+n,b+n,a,b+n,b]
                }
            }
        }
        let base = try MeshHandle.buildFromRaw(positions:vertices,
            faceCornerCounts:[UInt32](repeating:3,count:faces.count/3),faceVertexIndices:faces).get().mesh
        let smooth = try base.setFaceAttributes(faceIDs:base.faces.map(\.id),smooth:true).get().mesh
        part(name,smooth,color,[0,y,0])
    }

    mutating func studio() throws {
        let glass = finish("Baltic glass",[0.038,0.51,0.42],0,0.08)
        scene.materials[glass]?.transmissionFactor = 0.95
        scene.materials[glass]?.ior = 1.51
        let gold = finish("Brushed brass",[0.95,0.56,0.17],0.94,0.26)
        let jade = finish("Enamel",[0.009,0.102,0.103],0.27,0.20)
        let ivory = finish("Porcelain",[0.97,0.8,0.52],0.05,0.30)
        let stone = finish("Travertine",[0.62,0.436,0.282],0,0.63)
        let plaster = finish("Plaster",[0.90,0.61,0.39],0,0.79)
        let rose = finish("Ochre",[0.63,0.22,0.103],0,0.76)
        let sky = finish("Turquoise",[0.055,0.315,0.365],0.03,0.68)
        let leaf = finish("Sage",[0.089,0.235,0.097],0,0.44)
        let stem = finish("Olive",[0.18,0.22,0.04],0,0.62)

        box("Floor",[22,0.14,22],stone,[0,-0.07,0])
        box("Wall",[20,13,0.20],plaster,[0,4,-4.7])
        box("Wing",[5.5,7.5,0.24],rose,[-4.18,2.44,-2.58],edge:0.07,angles:[0,12,0])
        box("Alcove",[2.8,2.9,0.15],sky,[1.78,0.98,-4.45])
        disc("Vault",1.4,0.15,sky,[1.78,2.43,-4.45],[90,0,0])
        for i in 0..<12 {
            let x = Double(i)*0.166 - 3.96
            box("Reed",[0.092,6,0.112],plaster,[x,2.94,-1.4],edge:0.031)
        }
        disc("Stone",1.66,0.305,ivory,[0,0.1525,0])
        disc("Brass",1.675,0.027,gold,[0,0.255,0])
        disc("Dais",1.405,0.09,stone,[0,0.35,0])
        disc("Foot",0.754,0.062,gold,[0,0.425,0])
        try lathe("Crystal",[(0.006,0),(0.535,0),(0.595,0.018),(0.633,0.056),(0.65,0.125),
            (0.65,1.02),(0.645,1.094),(0.62,1.165),(0.571,1.222),(0.46,1.277),(0.27,1.306),
            (0.216,1.35),(0.20,1.48),(0.006,1.48)],glass,y:0.45,width:1.19)
        disc("Collar",0.292,0.141,gold,[0,1.862,0])
        disc("Lip",0.308,0.029,jade,[0,1.92,0])
        try lathe("Fluted brass",[(0.03,0),(0.385,0),(0.411,0.02),(0.411,0.408),
            (0.403,0.421),(0.39,0.432),(0.03,0.432)],gold,y:1.936,flutes:48)
        disc("Seal",0.37,0.027,jade,[0,2.374,0])
        disc("Bezel",0.347,0.052,gold,[0,1.061,0.638],[90,0,0])
        disc("Lacquer",0.313,0.036,jade,[0,1.061,0.68],[90,0,0])
        disc("Sun",0.093,0.014,gold,[0,1.061,0.705],[90,0,0])
        for i in 0..<16 {
            let a = Double(i)*Double.pi/8
            let r = i%2 == 0 ? 0.207 : 0.174
            box("Ray",[0.019,i%2 == 0 ? 0.143 : 0.085,0.012],gold,
                [sin(a)*r,1.061+cos(a)*r,0.705],angles:[0,0,-a*180/Double.pi])
        }
        for side in [-1.0,1.0] {
            let start = V(side*1.82,0.18,-0.61)
            disc("Vessel",0.302,0.22,ivory,[side*1.82,0.11,-0.61])
            disc("Vessel lip",0.312,0.017,gold,[side*1.82,0.21,-0.61])
            let length = side > 0 ? 2.91 : 1.56
            let direction = V(side*0.39,0.9208,0)
            try shape("Branch",[0.032,length/2,0.023],stem,start+direction*(length/2),[0,0,-side*23])
            for i in 0..<9 {
                let k = i%2 == 0 ? side : -side
                let center = start+direction*(Double(i)*length/11+0.4)+V(k*0.24,0.21,0)
                try shape("Leaf",[0.127,0.399,0.045],leaf,center,[22,12,-k*50],rings:11)
            }
        }
        let eye = V(2.3,2.44,8.54), target = V(0,1.275,0)
        let cam = add("Solstice",.camera(.init(projection:.perspective(focalLengthMM:56))),at:.zero,
                      transform:CameraMath.cameraWorldTransform(eye:eye,target:target))
        scene.renderSettings = .init(width:1600,height:1120,activeCameraID:cam)
        scene.environment = .init(backgroundColor:.zero,exposureStops:0,ambientIntensity:0)
        scene.calibratedLighting = true
        func panel(_ name:String,_ position:V,_ dimensions:SIMD2<Double>,_ watts:Double,_ color:V) {
            add(name,.light(.init(kind:.area(width:dimensions.x,height:dimensions.y),color:color,intensity:watts)),
                at:.zero,transform:CameraMath.cameraWorldTransform(eye:position,target:target))
        }
        panel("Window",[-3,4.85,3.4],[1.6,2.9],560,[1,0.885,0.718])
        panel("Cool strip",[3.9,2.55,1.36],[0.67,3.7],146,[0.71,0.91,1])
        panel("Top",[0,4.6,-1.7],[1.85,2.5],209,[1,0.827,0.61])
    }

    /// Matte glaze, brushed metal and a partly metallic blue enamel on three rostrums.
    mutating func swatches() throws {
        scene = DocumentSnapshot.makeEmpty(name: "Swatches")
        let gold = finish("Brushed brass",[0.955,0.54,0.125],1,0.35)
        let stone = finish("Pumice",[0.402,0.312,0.206],0,0.65)
        let enamel = finish("Lapis",[0.013,0.155,0.31],0.56,0.38)
        let teal = finish("Juniper",[0.012,0.155,0.143],0,0.26)
        let blush = finish("Coral",[0.473,0.108,0.072],0,0.53)
        let plaster = finish("Powder",[0.823,0.674,0.505],0,0.62)
        let chalk = finish("Chalk",[0.846,0.699,0.47],0,0.43)
        box("Table",[25,0.1,12],stone,[0,-0.05,0])
        box("Backdrop",[17,8,0.1],teal,[0,3,-2.4])
        box("Screen",[5,7,0.25],plaster,[1.87,2.75,-2.02],edge:0.04,angles:[0,0,-18])
        box("Screen edge",[0.03,7,0.26],gold,[-0.59,3.03,-1.9],edge:0.006,angles:[0,0,-18])
        box("Wing",[1.93,6,0.16],blush,[-3,2,-1.57],edge:0.05)
        let list: [(String,Double,Double,Double,Double,MaterialID,MaterialID)] = [
          ("Amber",-1.36,0.39,0.46,0.6,gold,teal),
          ("Ocean",-0.10,-0.45,1,0.75,enamel,plaster),
          ("Coral",1.42,0.04,0.26,0.67,blush,teal)]
        for (name,x,z,h,r,mat,base) in list {
            disc(name+" foot",r*0.85,h,base,[x,h/2,z])
            disc(name+" lip",r*0.865,0.022,gold,[x,h-0.054,z])
            disc(name+" pad",r*0.76,0.026,chalk,[x,h+0.013,z])
            try shape(name+" sample",[r,r,r],mat,[x,h+0.026+r,z],rings:50)
        }
        let eye = V(1.14,2.87,9.31), target = V(0,1.2,0)
        let cam = add("Object study",.camera(.init(projection:.perspective(focalLengthMM:66))),at:.zero,
                      transform:CameraMath.cameraWorldTransform(eye:eye,target:target))
        scene.renderSettings = .init(width:1600,height:1120,activeCameraID:cam)
        scene.environment = .init(backgroundColor:.zero,exposureStops:0,ambientIntensity:0)
        scene.calibratedLighting = true
        func panel(_ name:String,_ position:V,_ dimensions:SIMD2<Double>,_ watts:Double,_ color:V) {
            add(name,.light(.init(kind:.area(width:dimensions.x,height:dimensions.y),color:color,intensity:watts)),
                at:.zero,transform:CameraMath.cameraWorldTransform(eye:position,target:target))
        }
        panel("Window",[-3.2,4.85,3.4],[1.6,2.9],525,[1,0.897,0.781])
        panel("Cool strip",[3.95,2.25,1.26],[0.54,3.3],132,[0.71,0.91,1])
        panel("Top",[0,4.7,-1.47],[1.86,2.1],200,[1,0.827,0.61])
    }

    /// A holdout for transmission through curved interfaces and a backlit dial.
    mutating func transit() throws {
        scene = DocumentSnapshot.makeEmpty(name: "Transit")
        let bronze = finish("Pale brass", [0.93,0.53,0.19], 0.94, 0.195)
        let inlay = finish("Satin gold", [0.95,0.66,0.23], 0.86, 0.32)
        let dark = finish("Midnight enamel", [0.01,0.046,0.071], 0.32, 0.22)
        let clay = finish("Blue slate", [0.014,0.048,0.064], 0.09, 0.46)
        let wall = finish("Dusk", [0.024,0.083,0.13], 0.04, 0.71)
        let warm = finish("Apricot", [0.95,0.275,0.075], 0.09, 0.46)
        let porcelain = finish("Celadon", [0.33,0.67,0.61], 0.05, 0.32)
        let sea = finish("Beryl", [0.148,0.81,0.74], 0, 0.052)
        let honey = finish("Amber", [1.0,0.36,0.075], 0, 0.067)
        let lilac = finish("Moonstone", [0.66,0.50,0.89], 0, 0.058)
        for (glass,ior) in [(sea,1.51),(honey,1.57),(lilac,1.46)] {
            scene.materials[glass]?.transmissionFactor = 1
            scene.materials[glass]?.ior = ior
        }

        func band(_ name: String, _ r: Double, _ wire: Double, _ position: V, _ rotation: V,
                  _ material: MaterialID) throws {
            let base = MeshHandle.torus(majorRadius:r,minorRadius:wire,majorSegments:128,minorSegments:12)
            let polished = try base.setFaceAttributes(faceIDs:base.faces.map(\.id),smooth:true).get().mesh
            part(name,polished,material,position,rotation)
        }

        box("Table",[22,0.14,18],clay,[0,-0.07,0])
        box("Backdrop",[18,12,0.16],wall,[0,3,-3.6])
        disc("Setting sun",1.86,0.16,warm,[-2.67,2.06,-3.4],[90,0,0])
        for i in 0..<3 {
            try band("Twilight",1.97+Double(i)*0.096,0.009,[-2.67,2.06,-3.24],[90,0,0],inlay)
        }
        for i in 0..<13 {
            let x = 2.82+0.155*Double(i)
            box("Wall fluting",[0.069,8,0.13],clay,[x,3,-3.40],edge:0.015)
        }

        disc("Base",1.72,0.16,dark,[0,0.08,0])
        disc("Inlaid edge",1.73,0.024,bronze,[0,0.14,0])
        disc("Foot",1.44,0.084,inlay,[0,0.201,0])
        disc("Plinth",1.40,0.102,dark,[0,0.29,0])
        try band("Outer orbit",1.29,0.008,[0,0.344,0],.zero,inlay)
        try band("Inner orbit",1.21,0.008,[0,0.344,0],.zero,inlay)
        disc("Stem",0.109,0.41,bronze,[0,0.54,0])
        disc("Stem collar",0.212,0.087,inlay,[0,0.384,0])
        disc("Axis",0.152,0.115,dark,[0,0.663,0])
        let center = V(0,1.67,0)
        try band("Meridian",1.042,0.031,center,[90,0,0],bronze)
        try band("Dial",1.16,0.018,center,[90,0,0],inlay)
        for i in 0..<72 {
            let theta = Double(i) * Double.pi / 36
            let major = i % 6 == 0
            let position = center + 1.107 * V(sin(theta),cos(theta),0)
            box("Graduation", [major ? 0.028:0.012,major ? 0.104:0.041,0.024],
                major ? bronze:inlay,position,angles:[0,0,-Double(i)*5])
        }
        let axle = V(0,0,24)
        let pole = V(-sin(24*Double.pi/180),cos(24*Double.pi/180),0)
        for sign in [-1.0,1.0] {
            disc("Pivot",0.055,0.306,inlay,center+pole*(sign*0.911),axle)
            disc("Cap",0.118,0.051,bronze,center+pole*(sign*0.794),axle)
        }
        try shape("Beryl",V(repeating:0.78),sea,center,rings:64)
        try band("Equator",0.799,0.015,center,axle,bronze)
        try band("Ecliptic",1.566,0.019,center,[-9,0,-19],bronze)
        for (r,offset,color) in [(0.294,-1.0,honey),(0.183,1.0,lilac)] {
            let v = V(1.566*cos(19*Double.pi/180),-1.566*sin(19*Double.pi/180),0)
            try shape("Satellite",V(repeating:r),color,center+offset*v,rings:32)
        }
        try shape("Moon",V(repeating:0.122),porcelain,[-0.904,0.467,0.829],rings:18)
        try shape("Sun",V(repeating:0.077),bronze,[-0.63,0.42,1.072],rings:18)
        let eye = V(0.94,2.36,8.56), target = V(0,1.185,0)
        let camera = add("Transit",.camera(.init(projection:.perspective(focalLengthMM:57))),at:.zero,
                         transform:CameraMath.cameraWorldTransform(eye:eye,target:target))
        scene.renderSettings = .init(width:1600,height:1120,activeCameraID:camera)
        scene.environment = .init(backgroundColor:.zero,exposureStops:0,ambientIntensity:0)
        scene.calibratedLighting = true
        func light(_ name:String, _ p:V, _ w:Double, _ h:Double, _ power:Double, _ rgb:V) {
            add(name,.light(.init(kind:.area(width:w,height:h),color:rgb,intensity:power)),at:.zero,
                transform:CameraMath.cameraWorldTransform(eye:p,target:center))
        }
        light("Softbox",[-3.35,4.8,3.4],2.5,2.8,623,[1,0.82,0.68])
        light("Ribbon",[3.6,2.7,1.52],0.53,3.4,192,[0.66,0.94,1])
        light("Sunlight",[-1.3,2.82,-1.6],0.845,2.2,92,[1,0.54,0.24])
        light("Sky",[1.25,3.5,-1.78],1.57,1.71,170,[0.52,0.94,1])
    }

    mutating func dayroom() throws {
        scene.name = "Dayroom"
        let pale = finish("Lime wash",[0.92,0.83,0.67],0,0.87)
        let linen = finish("Oatmeal",[0.78,0.66,0.47],0,0.83)
        let rust = finish("Terracotta",[0.67,0.149,0.052],0,0.62)
        let ink = finish("Ink",[0.018,0.032,0.031],0.31,0.33)
        let oak = finish("Oak",[0.505,0.286,0.144],0.05,0.53)
        let dark = finish("Walnut",[0.219,0.092,0.036],0.01,0.34)
        let blue = finish("Velvet",[0.013,0.159,0.154],0,0.79)
        let leaf = finish("Olive",[0.119,0.214,0.061],0,0.53)
        let brass = finish("Satin gold",[0.92,0.526,0.094],0.86,0.26)
        let gold = finish("Sunflower",[1,0.512,0.029],0,0.78)
        box("Rear wall",[8.4,4,0.16],pale,[0,1.93,-2.08])
        box("Right wall",[0.12,4,10],pale,[4,1.93,2])
        box("Ceiling",[8,0.1,10],linen,[0,3.7,2])
        box("Subfloor",[8,0.1,10],dark,[0,-0.07,2])
        for j in -15...15 {
            box("Board",[0.257,0.04,10],oak,[Double(j)*0.26,-0.02,2])
        }
        for i in 0...3 {
            box("Mullion",[0.14,3.8,0.07],ink,[-3.96,1.88,Double(i)*1.28-2])
        }
        for i in 0...2 {
            box("Sash",[0.135,0.063,4],ink,[-3.96,Double(i)*1.42+0.325,-0.1])
        }
        box("Side wall",[0.18,3.8,5.5],pale,[-3.96,1.9,4.56])
        box("Window seat",[0.58,0.36,3.99],pale,[-3.82,0.18,-0.05])
        for j in 0..<23 {
            box("Slat",[0.057,3.73,0.053],dark,[1.71+Double(j)*0.1,1.86,-1.953])
        }
        let rug = MeshHandle.cylinder(radius:1,height:0.03,segments:120)
        let flat = try rug.rebuildingWithPositions(rug.vertices.map { V(pgVec3d:$0.position)*V(2.91,1,1.61) }).get()
        part("Wool",flat,linen,[-0.02,0.016,0.303])
        box("Daybed",[3.88,0.16,1.14],dark,[-0.50,0.248,-1.22],edge:0.045)
        for s in [-1.0,1.0] {
            for z in [-0.87,-1.61] {
                disc("Leg",0.065,0.193,ink,[-0.50+s*1.56,0.10,z])
            }
            box("Arm",[0.279,0.584,1.075],blue,[-0.50+s*1.77,0.589,-1.206],edge:0.118)
            box("Seat",[1.58,0.249,1.045],blue,[-0.5+s*0.803,0.45,-1.173],edge:0.101)
            box("Backrest",[1.59,0.784,0.304],blue,[-0.5+s*0.803,0.881,-1.609],edge:0.139,angles:[-9,0,0])
            box("Cushion",[0.591,0.59,0.223],s<0 ? gold:rust,[-0.5+s*1.22,0.876,-1.17],
                edge:0.101,angles:[-17,-13*s,14*s])
        }
        box("Frame",[1.544,1.631,0.056],dark,[-0.37,2.31,-1.93],edge:0.017)
        box("Print",[1.46,1.55,0.018],linen,[-0.37,2.31,-1.893])
        disc("Sun",0.326,0.012,rust,[-0.30,2.558,-1.878],[90,0,0])
        for i in 0..<6 {
            box("Dune",[1.16,0.04,0.012],blue,[-0.37,2.195-Double(i)*0.088,-1.878])
        }
        disc("Base",0.376,0.448,dark,[0.21,0.245,0.47])
        disc("Table",0.885,0.076,oak,[0.21,0.507,0.47])
        for j in 0..<3 {
            box("Book",[0.46,0.049,0.361],[rust,ink,pale][j],[-0.03,0.573+Double(j)*0.051,0.55],
                edge:0.009,angles:[0,Double(j)*6-13,0])
        }
        try shape("Stoneware",[0.163,0.197,0.163],rust,[0.503,0.725,0.324])
        disc("Neck",0.078,0.192,rust,[0.503,0.91,0.324])
        disc("Opening",0.063,0.003,ink,[0.503,1.007,0.324])
        for j in -2...2 {
            let f = Double(j)
            try shape("Frond",[0.068,0.36,0.027],leaf,[0.503+0.109*f,1.26-0.018*f*f,0.324+0.033*f],[7*f,0,-18*f])
        }
        disc("Pedestal",0.339,0.064,ink,[2.164,0.032,-0.942])
        disc("Lamp",0.024,2.28,brass,[2.164,1.162,-0.942])
        let silk = finish("Silk", [0.73,0.51,0.25], 0,0.76)
        scene.materials[silk]?.emissiveFactor = [1.8,0.9,0.25]
        disc("Shade",0.475,0.499,silk,[2.164,2.10,-0.942])
        disc("Rim",0.482,0.014,brass,[2.164,1.857,-0.942])
        for j in 0..<3 {
            let z = Double(j)*0.78-1.3
            disc("Sill pot",0.138,0.215,rust,[-3.69,0.471,z])
            try shape("Sprout",[0.121,0.306,0.153],leaf,[-3.69,0.776,z])
        }
        let target = V(-0.092,1.245,-0.95)
        let cam = add("Living room",.camera(.init(projection:.perspective(focalLengthMM:38))),at:.zero,
            transform:CameraMath.cameraWorldTransform(eye:[1.693,1.73,6.57],target:target))
        scene.renderSettings = .init(width:1600,height:1000,activeCameraID:cam)
        scene.environment = .init(backgroundColor:[0.86,0.942,1],ambientIntensity:0.23)
        scene.calibratedLighting = true
        for (name,pos,w,h,power,color) in [
            ("Daylight",V(-5.82,3.3,1.22),2.2,2.9,243.0,V(1,0.884,0.726)),
            ("Sun",V(-9.2,4.88,2.86),0.20,0.20,2420.0,V(1,0.823,0.603)),
            ("Bounce",V(1.34,3.386,3.56),2.42,2.74,61.0,V(0.77,0.89,1)),
            ("Reading",V(2.164,1.818,-0.942),0.56,0.56,11.8,V(1,0.552,0.21))] {
            add(name,.light(.init(kind:.area(width:w,height:h),color:color,intensity:power)),at:.zero,
                transform:CameraMath.cameraWorldTransform(eye:pos,target:name=="Reading" ? V(2.151,0,-0.94):target))
        }
    }

    static func export(_ scene: DocumentSnapshot, to url: URL) throws {
        let packet = SceneEvaluator().evaluate(snapshot:scene,quality:.full)
        guard !packet.hasBlockingErrors else { throw Failure("\(packet.diagnostics.prefix(3))") }
        let c = packet.activeCamera
        var items = [[String:Any]]()
        func point(_ v: V) -> [Double] { [v.x,v.y,v.z] }
        for obj in packet.instances where obj.renderVisible {
            guard let display = packet.meshes[obj.contentKey]?.displayMesh,let id = obj.materialSlots.first ?? nil,
                  let mat = packet.materials[id] else { throw Failure("Missing geometry or material") }
            let positions = display.vertices.map { v in
                point(obj.worldMatrix.transformPoint(V(Double(v.position.x),Double(v.position.y),Double(v.position.z))))
            }
            let normals = display.vertices.map { v -> [Double] in
                point(V(simd_normalize(obj.normalMatrix * SIMD3(v.normal.x,v.normal.y,v.normal.z))))
            }
            items.append(["name":obj.name,"points":positions,"normals":normals,"indices":Array(display.indices),
                          "material":mat.name,"emission":point(mat.emissiveFactor),"color":point(V(mat.baseColorFactor.x,mat.baseColorFactor.y,mat.baseColorFactor.z)),
                          "metal":mat.metallicFactor,"rough":mat.roughnessFactor,"ior":mat.ior,"glass":mat.transmissionFactor])
        }
        let lights = packet.lights.map { l -> [String:Any] in
            ["name":l.name,"color":point(l.linearColor),"watts":l.intensity,"width":l.areaWidth,"height":l.areaHeight,
             "at":point(l.worldPosition),"forward":point(l.worldDirection),"up":point(l.worldUp)]
        }
        let output:[String:Any] = ["at":point(c.position),"up":point(c.up),"forward":point(c.forward),
                                   "focal":c.focalLengthMM ?? 56,"objects":items,"lights":lights]
        try JSONSerialization.data(withJSONObject:output).write(to:url)
        print("PASS \(items.count) visible meshes, \(packet.stats.visibleTriangleCount) triangles")
    }
}

@main enum Author {
    static func main() throws {
        let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let mode = CommandLine.arguments.dropFirst(2).first ?? "studio"
        let name: String
        var studio = Solstice()
        switch mode {
        case "saved":
            let package = URL(fileURLWithPath: "docs/milestones/P10-Solstice.macpoly")
            let saved = try PackageReader().read(at: package).snapshot
            struct Baseline: Decodable { let documentHash: String }
            let url = URL(fileURLWithPath: "docs/milestones/Calibrated.json")
            let baseline = try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: url))
            guard saved.calibratedLighting, saved.semanticHash() == baseline.documentHash else {
                throw Failure("Solstice no longer matches the calibrated document")
            }
            try Solstice.export(saved, to: folder.appendingPathComponent("Solstice.json"))
            return
        case "room": name = "Dayroom"; try studio.dayroom()
        case "studio": name = "Solstice"; try studio.studio()
        case "swatches": name = "Swatches"; try studio.swatches()
        case "transit": name = "Transit"; try studio.transit()
        default: throw Failure("Select studio, swatches, room, transit or saved")
        }
        let file = folder.appendingPathComponent(name + ".macpoly")
        studio.scene.filmColor = try FilmColorConfiguration.load(from:folder.appendingPathComponent("agx.json"))
        _ = try PackageWriter().write(snapshot:studio.scene,to:file)
        let saved = try PackageReader().read(at:file).snapshot
        guard saved.calibratedLighting, saved.filmColor == studio.scene.filmColor else { throw Failure("Profile changed") }
        try Solstice.export(saved,to:folder.appendingPathComponent(name + ".json"))
    }
}
