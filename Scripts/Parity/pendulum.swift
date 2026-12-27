// Run the cross-application modeling script, then author the native shot.
import Foundation
import simd
import PolyCore
import PolyAutomation
import PolyStorage
import PolyEvaluation

typealias V = SIMD3<Double>

@main struct Pendulum {
    static func main() throws {
        let out = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
        let source = try String(contentsOfFile:"docs/milestones/Pendulum.py", encoding:.utf8)
        let reference = try JSONDecoder().decode([String:[Double]].self, from:Data(contentsOf:out.appendingPathComponent("bounds.json")))
        let blank = DocumentSnapshot.makeEmpty(name:"Pendulum")
        let draft = try PythonConsole.prepare(source,snapshot:blank)
        let history = TransactionHistory(initialSnapshot:blank)
        try draft.validate(source:source,snapshot:history.currentSnapshot,selection:history.effectiveSelection)
        guard let command = draft.automation.command, history.commit(command:command).isCommitted else {
            throw AutomationError("Console must commit this demonstration in a single step.")
        }
        var scene = history.currentSnapshot
        _ = try history.undo().get()
        precondition(history.currentSnapshot.semanticHash() == blank.semanticHash())
        _ = try history.redo().get()
        precondition(history.currentSnapshot.semanticHash() == scene.semanticHash())
        precondition(reference.count == 21 && scene.objects.count == 21)
        var error = 0.0
        for obj in scene.objects.values {
            guard let expected = reference[obj.name], let key = obj.kind.meshData?.meshID,
                  let mesh = scene.meshes[key] else { throw AutomationError("Missing object "+obj.name) }
            scene.meshNames[key] = "Geometry · "+obj.name
            let box = mesh.bounds.transformed(by:scene.worldMatrix(objectID:obj.id))
            let actual = [box.min.x,box.min.y,box.min.z,box.max.x,box.max.y,box.max.z]
            error = max(error,zip(expected,actual).map { abs($0-$1) }.max()!)
        }
        guard error < 1e-6 else { throw AutomationError("Cross-application bounds differ by \(error) m.") }
        print("Model",scene.objects.count,"objects",draft.edits.count,"edits, max error",error)
        _ = try PackageWriter().write(snapshot:scene,to:out.appendingPathComponent("Model.macpoly"))
        scene.textBlocks = [.init(name:"Pendulum.py",language:.python,body:source)]
        let root = scene.rootCollectionID
        func finish(_ name:String, _ color:V, _ roughness:Double, metal:Double = 0) -> MaterialID {
            let m = MaterialResource(name:name,baseColorFactor:SIMD4(color,1),metallicFactor:metal,
                                     roughnessFactor:roughness,doubleSided:true)
            scene.materials[m.id] = m
            return m.id
        }
        let frame = finish("Ink enamel",[0.009,0.023,0.043],0.23,metal:0.44)
        let brass = finish("Satin brass",[0.9,0.49,0.15],0.27,metal:0.89)
        let felt = finish("Midnight",[0.006,0.028,0.036],0.83)
        let paper = finish("Cyclorama",[0.26,0.13,0.08],0.69)
        let colors:[V] = [[0.025,0.12,0.33],[0.01,0.29,0.48],[0.008,0.48,0.56],[0.012,0.54,0.42],
            [0.27,0.62,0.34],[0.86,0.84,0.4],[1,0.61,0.059],[1,0.34,0.012],
            [0.97,0.13,0.02],[0.75,0.025,0.035],[0.51,0.012,0.066],[0.25,0.019,0.105]]
        @discardableResult func add(_ name:String,_ kind:ObjectKind,_ pose:Transform,parent:ObjectID? = nil) -> ObjectID {
            let obj = SceneObject(name:name,collectionID:root,parentID:parent,childOrder:scene.objectOrder.count,
                                  transform:pose,kind:kind)
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[root]?.objectIDs.append(obj.id)
            return obj.id
        }
        func item(_ name:String) -> SceneObject { scene.objects.values.first { $0.name == name }! }
        let rod = item("Column left 0").kind.meshData!.meshID
        let box = item("Soundboard").kind.meshData!.meshID
        func geometry(_ key:MeshID,_ color:MaterialID) -> ObjectKind {
            .mesh(.init(meshID:key,materialSlots:[color]))
        }
        for id in scene.objectOrder {
            let obj = scene.objects[id]!
            let material:MaterialID = obj.name == "Felt" ? felt : obj.name == "Waist" || obj.name.hasPrefix("Column") ? brass : frame
            let key = obj.kind.meshData!.meshID
            scene.objects[id]?.kind = geometry(key,material)
            if obj.name.hasPrefix("Bob"), let m = scene.meshes[key] {
                scene.meshes[key] = try m.setFaceAttributes(faceIDs:m.faces.map(\.id),smooth:true).get().mesh
            }
        }
        add("Stage",geometry(box,paper),.init(translation:[0,-0.06,0],scale:[48,0.06,48]))
        add("Axle",geometry(rod,brass),.init(translation:[0,3.04,0],
            rotation:.init(axis:[0,0,1],angleDegrees:90),scale:[0.037,2.94,0.037]))
        for side in [-1.0,1.0] {
            let x = side*2.88
            add(side < 0 ? "Port" : "Starboard",geometry(box,frame),
                .init(translation:[x,3.04,0],scale:[0.062,0.051,0.564]))
            for sign in [-1.0,1.0] {
                let name = "\(Int(side)) · \(Int(sign))"
                add("Foot "+name,geometry(rod,brass),
                    .init(translation:[x,0.371,0.52*sign],scale:[0.098,0.08,0.098]))
                add("Cap "+name,geometry(rod,brass),
                    .init(translation:[x,3.118,0.52*sign],scale:[0.071,0.028,0.071]))
            }
        }

        // Independent fixed-length pendulums with no damping. Each hinge axis
        // lies on X. Symplectic velocity Verlet with 40 substeps per picture.
        var clip = AnimationClip(name:"Phase",fps:24,startFrame:0,endFrame:143)
        var checks = [(ObjectID,V,Double)]()
        var maxEnergyDrift = 0.0
        for i in 0..<12 {
            let obj = item("Bob \(i)")
            let x = obj.transform.translation.x
            let length = 3.04-obj.transform.translation.y
            let pivot = V(x,3.04,0)
            let hinge = add("Hinge \(i)",.empty,.init(translation:pivot))
            checks.append((obj.id,pivot,length))
            let color = finish("Lacquer \(i)",colors[i],0.23,metal:0.16)
            scene.objects[obj.id]?.kind = geometry(obj.kind.meshData!.meshID,color)
            scene.objects[obj.id]?.parentID = hinge
            scene.objects[obj.id]?.transform.translation = [0,-length,0]
            for sign in [-1.0,1.0] {
                let w = 0.135*sign
                add("Thread \(i) · \(Int(sign))",geometry(rod,brass),
                    .init(translation:[w/2,-length/2,0],rotation:.init(axis:[0,0,1],angleRadians:-atan2(w,length)),
                          scale:[0.0048,hypot(length,w)/2,0.0048]),parent:hinge)
                add("Eye \(i) · \(Int(sign))",geometry(rod,frame),.init(translation:[w,0,0],
                    rotation:.init(axis:[0,0,1],angleDegrees:90),scale:[0.055,0.024,0.055]),parent:hinge)
            }
            add("Neck \(i)",geometry(rod,brass),.init(translation:[0,0.20-length,0],
                scale:[0.054,0.024,0.054]),parent:hinge)
            var angle = 0.56, speed = 0.0
            let dt = 1.0/960, g = 9.80665
            let initial = g*length*(1-cos(angle))
            var keys = [Keyframe]()
            for step in 0...143*40 {
                if step.isMultiple(of:40) {
                    let q = Quatd(axis:[1,0,0],angleRadians:angle)
                    keys.append(.init(tick:clip.tick(atFrame:step/40),value:.quat(q),interpolation:.linear))
                }
                speed -= dt*g*sin(angle)/(2*length)
                angle += dt*speed
                speed -= dt*g*sin(angle)/(2*length)
                let e = g*length*(1-cos(angle))+0.5*length*length*speed*speed
                maxEnergyDrift = max(maxEnergyDrift,abs(e-initial)/initial)
            }
            clip.tracks.append(.init(target:.objectRotation(hinge),keyframes:keys))
        }
        scene.clips[clip.id] = clip
        let camera = add("Study",.camera(.init(projection:.perspective(focalLengthMM:45))),
            CameraMath.cameraWorldTransform(eye:[5.8,5.05,8.37],target:[0,1.32,0]))
        scene.renderSettings = .init(width:1600,height:1040,activeCameraID:camera,activeClipID:clip.id)
        scene.environment = .init(backgroundColor:[0.16,0.194,0.235],exposureStops:0,ambientIntensity:0.25)
        scene.calibratedLighting = true
        scene.filmColor = try PackageReader().read(at:URL(fileURLWithPath:"docs/milestones/Transit.macpoly")).snapshot.filmColor
        func light(_ name:String,_ eye:V,_ power:Double,_ size:SIMD2<Double>,_ tint:V) {
            add(name,.light(.init(kind:.area(width:size.x,height:size.y),color:tint,intensity:power)),
                CameraMath.cameraWorldTransform(eye:eye,target:[0,1.25,0]))
        }
        light("Key",[-3,6,3.5],950,[3.2,3.6],[1,0.87,0.69])
        light("Strip",[5,4,2],410,[0.92,3.5],[0.62,0.85,1])
        light("Rim",[0,4.6,-3],675,[4,1],[1,0.63,0.37])
        let url = out.appendingPathComponent("Pendulum.macpoly")
        _ = try PackageWriter().write(snapshot:scene,to:url)
        let loaded = try PackageReader().read(at:url).snapshot
        precondition(loaded.textBlocks == scene.textBlocks && !loaded.isReadOnly)
        var drift = 0.0
        for frame in 0...143 {
            let evaluated = AnimationEvaluator.evaluateWithDiagnostics(snapshot:loaded,clipID:clip.id,frame:frame)
            precondition(!evaluated.hasErrors)
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:loaded,pose:evaluated.pose)
            for (id,pivot,length) in checks {
                let center = world[id]![3]
                let r = simd_distance(pivot,V(center.x,center.y,center.z))
                drift = max(drift,abs(r-length))
            }
        }
        print("Maximum length drift",drift,"m, relative energy drift",maxEnergyDrift)
        precondition(drift < 1e-9 && maxEnergyDrift < 0.00001)
    }
}
