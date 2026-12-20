// Q27–28. Track a star field, draw on the moving plate and mix a short satellite pass.
import PolyMetal
import PolyJobs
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

struct Signal {
    var scene = DocumentSnapshot.makeEmpty(name: "Signal")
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

    let width = 960, height = 600
    let focal = 816.0
    let tau = Double.pi*2

    mutating func satellite() throws {
        let gold = finish("Foil",[0.96,0.47,0.085],0.67,0.28)
        let teal = finish("Thermal cover",[0.034,0.48,0.57],0.4,0.28)
        let silver = finish("White ceramic",[0.89,0.955,1],0.18,0.33)
        let ink = finish("Carbon",[0.013,0.022,0.047],0.34,0.28)
        let cell = finish("Photovoltaic",[0.032,0.079,0.422],0.46,0.28)
        let cell2 = finish("Photovoltaic B",[0.036,0.137,0.47],0.46,0.26)
        let lamp = finish("Beacon",[1,0.207,0.02],0.11,0.2)
        scene.materials[lamp]?.emissiveFactor = [1,0.197,0.021]
        let pivot = add("Orbiter",.empty,at:[0.235,0.246,-6.89],[14,-25,18])
        box("Bus",[1.10,1.12,1.024],gold,.zero,edge:0.11,parent:pivot)
        for side in [-1.0,1.0] {
            box("Brace",[0.528,0.126,0.156],silver,[side*0.65,0,0],edge:0.04,parent:pivot)
            box("Solar frame",[1.79,0.92,0.071],silver,[1.80*side,0,0],edge:0.015,parent:pivot)
            for i in 0..<8 {
                for j in 0..<4 {
                    let pos = V((1.047+0.216*Double(i))*side,0.214*Double(j)-0.321,0.052)
                    box("Cell",[0.203,0.202,0.034],(i+j)%3==0 ? cell : cell2,pos,parent:pivot)
                }
            }
            disc("Antenna",0.02,0.75,silver,[side*0.32,0.845,-0.173],parent:pivot)
            part("Beacon",try oval([0.052,0.052,0.052]),lamp,[side*0.32,1.236,-0.173],parent:pivot)
        }
        for (i,(r,z,mat)) in [(0.47,0.525,silver),(0.391,0.591,ink),(0.314,0.657,teal),
                               (0.281,0.725,ink),(0.19,0.788,cell)].enumerated() {
            disc("Optics \(i)",r,0.079,mat,[0,0,z],[90,0,0],parent:pivot)
        }
        part("Lens glint",try oval([0.063,0.048,0.019]),silver,[-0.085,0.08,0.836],parent:pivot)
        box("Radiator",[0.74,0.12,0.683],ink,[0,-0.59,0],edge:0.027,parent:pivot)
        scene.environment = .init(backgroundColor:[0.119,0.188,0.33],ambientIntensity:0.33)
        for (eye,color,energy) in [(V(-4,5,2),V(1,0.87,0.662),3.42),(V(3,0.5,2),V(0.626,0.79,1),2.19),
                                   (V(0,-4,-9),V(0.254,0.745,1),4.6)] {
            add("Sun",.light(.init(kind:.directional,color:color,intensity:energy)),at:.zero,
                transform:CameraMath.cameraWorldTransform(eye:eye,target:[0,0,-5.6]))
        }
    }

    func screen(_ point: V, _ frame: Int, _ n: Int) -> SIMD2<Double> {
        let t = Double(frame)/Double(n)
        let x = point.x - 0.14*sin(t*tau)
        let y = point.y - 0.095*sin(2*t*tau)
        let z = -point.z + 0.074*sin(3*t*tau)
        return [480+focal*x/z,300-focal*y/z]
    }

    func stars(_ landmarks: [V], _ frame: Int, _ n: Int, _ url: URL) throws -> TrackingImage {
        var pixels = [SIMD4<Float>](repeating: .zero,count:width*height)
        let t = Double(frame)/Double(n)
        let offset = 14*sin(t*tau)
        for y in 0..<height {
            for x in 0..<width {
                let a = Double(x)-470+offset
                let b = Double(y)-1420+6*sin(2*t*tau)
                let r = hypot(a,b)-992
                let glow = exp(-abs(r)/23)
                var rgb = V(0.003,0.005,0.023)+V(0.015,0.027,0.10)*Double(y)/600
                if r < 0 {
                    let u = a/224
                    let v = sqrt(-r)*0.648
                    let f = sin(2*u+0.5*sin(v))+0.46*cos(2.1*v+u)+0.13*sin(11*v+7*u)+0.06*cos(31*v-14*u)
                    let clouds = pow(max(0,min(1,0.4+0.4*f)),4)
                    rgb = (V(0.009,0.131,0.275)+V(0.53,0.691,0.721)*clouds)*exp(r/129)
                }
                rgb += V(0.075,0.459,0.902)*glow + V(0.75,0.71,0.55)*exp(-abs(r)/3)
                pixels[y*width+x] = SIMD4(SIMD3<Float>(rgb),1)
            }
        }
        for i in 1...367 {
            let x = (i*37+i*i*563)%956
            let y = (i*967+i*i*79)%452
            let f = Float((i%10)+1)/70
            pixels[y*width+x] += SIMD4(f,f,f*1.6,0)
        }
        for point in landmarks {
            let p = screen(point,frame,n)
            for y in Int(p.y)-9...Int(p.y)+9 {
                for x in Int(p.x)-9...Int(p.x)+9 {
                    let d = hypot(p.x-Double(x)-0.5,p.y-Double(y)-0.5)
                    let a = Float(0.85*exp(-d*d/4.5)+0.15*exp(-d*d/33))
                    pixels[y*width+x] += SIMD4(a,a,a,0)
                }
            }
        }
        let film = SequenceMedia.film(width:width,height:height,pixels:pixels)
        try CompositeIO.write(film,to:url)
        return try TrackingImage(film: CompositeIO.read(from:url))
    }

    mutating func build(_ folder: URL, count: Int) throws {
        let points: [SIMD2<Double>] = [
            [93,148],[164,171],[198,120],[274,143],[303,79],[216,57],[198,120],
            [75,342],[276,290],[449,105],[490,372],[533,198],[642,66],[778,106],
            [888,179],[804,283],[675,352],[894,383],[423,209],[379,327]
        ]
        let reference = Array(points.prefix(6)) + Array(points.dropFirst(7))
        let rate = try RationalRate(24)
        let lens = TrackingCamera(width:width,height:height,focal:focal)
        var tracking = TrackingProject(camera:lens,rate:rate,sourceName:"Orbit-0000.png")
        var landmarks = [V]()
        for (i,p) in reference.enumerated() {
            let z = i < 6 ? 8.0 : 6.8+Double(i%5)
            let pt = V((p.x-480)*z/focal,(300-p.y)*z/focal,-z)
            landmarks.append(pt)
            tracking.markers.append(.init(name:"Star \(i+1)",position:pt,heldOut:[6,8,13,16].contains(i),
                                          samples:[.init(frame:0,pixel:p)]))
        }
        var first: TrackingImage?
        for frame in 0..<count {
            try autoreleasepool {
                let path = folder.appendingPathComponent(String(format:"Orbit-%04d.png",frame))
                let image = try stars(landmarks,frame,count,path)
                if let first {
                    _ = try image.track(&tracking,template:first,reference:0,frame:frame,radius:5,search:6)
                } else { first = image }
            }
        }
        let shape: [SIMD2<Double>] = [[64,32],[336,32],[336,202],[64,202]]
        tracking.masks = [.init(name:"Northern arc",reference:0,markerIDs:tracking.markers.prefix(6).map(\.id),
                               shapes:[.init(frame:0,vertices:shape,feather:6,opacity:0.3),
                                       .init(frame:count/3,vertices:shape,feather:10,opacity:1)])]
        let poses = try TrackingSolver.solve(tracking,frames:0...(count-1))
        try satellite()
        let attach = try TrackingSolver.command(tracking,solution:poses,snapshot:scene)
        scene = try DocumentReducer.apply(command:attach,to:scene,selection:.init()).get().snapshot
        let errors = poses.flatMap(\.heldOutErrors).sorted()
        guard !errors.isEmpty, errors[errors.count/2] <= 0.5, errors[errors.count*95/100] <= 1.5 else {
            throw Failure("The satellite solve missed the held-out reprojection target.")
        }
        print("Held out",errors.count,errors[errors.count/2],errors[errors.count*95/100])
        let cyan = DrawingMaterial(name:"Navigation",color:[0.171,0.76,1,0.89],width:2.1)
        let orange = DrawingMaterial(name:"Pulse",color:[1,0.64,0.14,0.94],width:2.3)
        var line = DrawingLayer(name:"Northern arc")
        line.mask = .inside
        var pulse = DrawingLayer(name:"Telemetry")
        for index in 0..<count {
            let samples = try tracking.markers.prefix(6).map { marker -> SIMD2<Double> in
                guard let sample = marker.sample(at:index) else { throw Failure("Missing tracked star") }
                return sample.pixel
            }
            let route = samples+[samples[2]]
            let stop = min(6,1+index*8/count)
            let path = Array(route.prefix(stop+1)).enumerated().map { i,p in
                DrawingPoint(V(p.x,p.y,0),pressure:i == stop ? 0.51:0.96)
            }
            line.exposures.append(.init(frame:index,strokes:[.init(material:cyan.id,points:path)]))
            let phase = Double((index*8)%count)/Double(count)
            let center = route[stop]
            let ring = (0..<24).map { i -> DrawingPoint in
                let angle = tau*Double(i)/24
                let point = center+SIMD2<Double>(cos(angle),sin(angle))*(6+phase*13)
                return DrawingPoint([point.x,point.y,0],pressure:1.0-0.9*phase)
            }
            pulse.exposures.append(.init(frame:index,strokes:[.init(material:orange.id,points:ring,closed:true)]))
        }
        scene.drawing = DrawingProject(width:width,height:height,rate:rate,end:count-1,
                                       layers:[line,pulse],materials:[cyan,orange])
        let plate = SequenceAsset("Orbit-{frame}.png",kind:.imageSequence,rate:rate)
        let object = SequenceAsset("Take/Orbiter-{frame}.png",kind:.imageSequence,rate:rate)
        let notes = SequenceAsset("Chimes.wav",kind:.sound)
        let bed = SequenceEdit(name:"Orbit",duration:count,strips:[
            .init("Sky",source:.asset(plate.id),start:0,duration:count),
            .init("Satellite and ink",source:.asset(object.id),start:0,duration:count,channel:2)])
        var sound = SequenceStrip("Chimes",source:.asset(notes.id),start:0,duration:count,channel:2)
        sound.fadeOut = 5
        let root = SequenceEdit(name:"Signal",duration:count,strips:[
            .init("Orbit",source:.nested(bed.id),start:0,duration:count),sound])
        let timeline = SequenceTimeline(width:width,height:height,rate:rate,root:root,assets:[plate,object,notes],nested:[bed])
        scene.sequenceTimeline = timeline
        let file = folder.appendingPathComponent("Signal.macpoly")
        _ = try PackageWriter().write(snapshot:scene,to:file)
        let saved = try PackageReader().read(at:file).snapshot
        guard saved.sequenceTimeline == timeline, saved.tracking == tracking, saved.drawing == scene.drawing else {
            throw Failure("The finishing resources changed on disk.")
        }
        try timeline.encoded().write(to:folder.appendingPathComponent("Signal.mpsequence"))
        var shot = DeliveryShot(name:"Orbiter",start:0,end:count-1)
        shot.includeDrawing = true
        let job = DeliveryPlan(package:"Signal.macpoly",generation:"Take",width:width,height:height,shots:[shot],
                               rate:rate,transparent:true,samples:4)
        try JSONEncoder().encode(job).write(to:folder.appendingPathComponent("job.json"))
    }
}

@main enum Author {
    static func main() async throws {
        let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        if CommandLine.arguments[2] == "revise" {
            // Activate the satellite's amber optics on the last two notes.
            var doc = try PackageReader().read(at:folder.appendingPathComponent("Signal.macpoly")).snapshot
            guard var timeline = doc.sequenceTimeline, let edit = timeline.nested.first,
                  let strip = edit.strips.last,
                  let rim = doc.materials.first(where: { $0.value.name == "Thermal cover" })?.key,
                  let diode = doc.materials.first(where: { $0.value.name == "Beacon" })?.key else {
                throw Failure("Missing original orbiter or timing.")
            }
            let count = timeline.root.duration
            let cut = 3*count/4
            doc.materials[rim]?.baseColorFactor = [1,0.38,0.036,1]
            doc.materials[rim]?.emissiveFactor = [1.2,0.384,0.006]
            doc.materials[diode]?.emissiveFactor = [0.105,2.04,0.87]
            try timeline.replaceFrames(of:strip.id,in:cut..<count,from:"Contact/Orbiter-{frame}.png")
            doc.sequenceTimeline = timeline
            _ = try PackageWriter().write(snapshot:doc,to:folder.appendingPathComponent("Contact.macpoly"))
            try timeline.encoded().write(to:folder.appendingPathComponent("Contact.mpsequence"))
            let job = try Data(contentsOf:folder.appendingPathComponent("job.json"))
            var plan = try JSONDecoder().decode(DeliveryPlan.self,from:job)
            plan.package = "Contact.macpoly"
            plan.shots[0].start = cut
            plan.generation = "Contact"
            try JSONEncoder().encode(plan).write(to:folder.appendingPathComponent("contact.json"))
            print("New take",cut,count-1)
            return
        }
        if CommandLine.arguments[2] == "export" {
            let timeline = try SequenceTimeline.load(folder.appendingPathComponent("Contact.mpsequence"))
            let renderer = try SequenceRenderer(timeline:timeline,root:folder)
            let frame = timeline.root.duration*13/16
            let picture = try await renderer.frame(frame)
            try CompositeIO.write(picture,to:folder.appendingPathComponent("Print.png"))
            let initial = try SequenceTimeline.load(folder.appendingPathComponent("Signal.mpsequence"))
            let original = try SequenceRenderer(timeline:initial,root:folder)
            let before = try await original.frame(frame)
            let early = try await renderer.frame(4)
            let first = try await original.frame(4)
            guard before != picture, early == first else {
                throw Failure("Unexpected change outside the revision or no visible update to the satellite.")
            }
            let result = try await SequenceExporter.export(timeline,root:folder,directory:folder.appendingPathComponent("Final"))
            print(result.movie.path,result.frames,result.samples,result.elapsed)
            return
        }
        guard let frames = Int(CommandLine.arguments[2]), (24...240).contains(frames),
              !FileManager.default.fileExists(atPath:folder.path) else { throw Failure("Use a new folder and 24…240 frames.") }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var maker = Signal()
        try maker.build(folder,count:frames)
    }
}
