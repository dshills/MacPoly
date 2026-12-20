// Derive a geared test stand from the original Windmill without replacing its animation.
import Foundation
import PolyCore
import PolyStorage
import PolyEvaluation
import PolyGeometry
import simd

private typealias V = SIMD3<Double>
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

private func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw Failure(reason) }
}

private func look(from eye: V, to target: V) -> Transform {
    let z = simd_normalize(eye - target)
    let x = simd_normalize(simd_cross(V(0,1,0), z))
    let q = simd_quatd(simd_double3x3(x, simd_cross(z,x), z))
    return Transform(translation: eye, rotation: Quatd(x:q.imag.x, y:q.imag.y, z:q.imag.z, w:q.real))
}

private struct Stand {
    let source: DocumentSnapshot
    var edits: [DocumentCommand] = []
    var index = 0
    let pivot = V(4.28,3,1.25)

    func object(_ name: String) throws -> SceneObject {
        guard let obj = source.objects.values.first(where: { $0.name == name }) else { throw Failure(name) }
        return obj
    }

    mutating func paint(_ name: String, _ color: V, _ metal: Double = 0, _ roughness: Double = 0.42,
                        emission: Double = 0) -> MaterialID {
        let paint = MaterialResource(name: name, baseColorFactor: SIMD4(color,1),
                                     metallicFactor: metal, roughnessFactor: roughness, emissiveFactor: color * emission)
        edits.append(.createMaterial(material: paint))
        return paint.id
    }

    @discardableResult
    mutating func add(_ name: String, _ mesh: MeshHandle, _ color: MaterialID, _ point: V,
                      _ angles: V = .zero, parent: ObjectID? = nil) -> ObjectID {
        let part = SceneObject(name:name, collectionID:source.rootCollectionID, parentID:parent,
                               childOrder:source.objectOrder.count + index,
                               transform:Transform(translation:point,rotation:.fromEulerXYZDegrees(angles)),
                               kind:.mesh(.init(meshID:mesh.meshID, materialSlots:[color])))
        edits.append(.addObject(object:part,mesh:mesh,meshName:name))
        index += 1
        return part.id
    }

    mutating func disc(_ name: String, _ color: MaterialID, at p: V, radius: Double, thickness: Double) {
        add(name,.cylinder(radius:radius,height:thickness,segments:radius > 1 ? 128 : 48),color,p,V(90,0,0))
    }

    mutating func bezel(_ name: String, _ color: MaterialID, at p: V, radius: Double, wire: Double) {
        add(name,.torus(majorRadius:radius,minorRadius:wire,majorSegments:128,minorSegments:12),color,p,V(90,0,0))
    }

    mutating func build() throws -> ObjectID {
        let gilt = paint("SatinGold",V(0.95,0.49,0.12),0.62,0.34)
        let ivory = paint("Ivory",V(1,0.79,0.47),0.12,0.32,emission:0.07)
        let black = paint("BlackenedSteel",V(0.018,0.035,0.04),0.48)
        let green = paint("BottleGreen",V(0.005,0.045,0.058),0.28)
        let blue = paint("Petrol",V(0.003,0.013,0.024),0.12)
        let enamel = paint("Vermilion",V(1,0.042,0.009),0.17,0.30,emission:0.14)
        for (name, rgb, metal) in [
            ("WindmillBlade",V(0.96,0.81,0.56),0.08), ("StoneTower",V(0.11,0.17,0.155),0.20), ("RoofShingles",V(0.49,0.062,0.020),0.22),
            ("HubIron",V(0.74,0.36,0.09),0.56), ("SculptedStone",V(0.068,0.091,0.085),0.24),
            ("RedTipMarker",V(1,0.014,0.004),0.05)] {
            guard var existing = source.materials.values.first(where: { $0.name == name }) else { throw Failure(name) }
            existing.baseColorFactor = SIMD4(rgb,1)
            existing.metallicFactor = metal
            if name == "WindmillBlade" { existing.baseColorTexture = nil }
            if name == "RedTipMarker" { existing.emissiveFactor = V(0.55,0.007,0.001) }
            edits.append(.updateMaterial(material:existing))
        }
        let camera = try object("ShotCamera")
        var view = camera.kind.cameraData!
        view.projection = .perspective(focalLengthMM:61)
        edits.append(.updateCamera(objectID:camera.id,camera:view))
        edits.append(.setTransform(objectID:camera.id,transform:look(from:V(3.25,4.02,21.75),to:V(1.72,2.84,0.55))))
        for (name,tint,brightness,p) in [("KeyLight",V(1,0.86,0.68),3.1,V(-3,7,6)),
                                         ("FillLight",V(0.56,0.85,1),1.27,V(5,1,4))] {
            let obj = try object(name)
            var lamp = obj.kind.lightData!
            lamp.color = tint; lamp.intensity = brightness
            edits.append(.setTransform(objectID:obj.id,transform:look(from:p,to:V(0,2.3,0))))
            edits.append(.updateLight(objectID:obj.id,light:lamp))
        }
        var sky = source.environment
        sky.preset = .studio
        sky.ambientIntensity = 0.17
        sky.backgroundColor = V(0.012,0.029,0.044)
        edits.append(.updateEnvironment(sky))

        // Dark linished cabinet and graduated outer wheel.
        add("Case",.cube(size:V(20,12,0.3)),blue,V(1,3,-1.52))
        add("Bench",.cube(size:V(20,0.32,9)),black,V(1,-0.17,0))
        let center = V(0,3,-1.11)
        disc("ScalePlate",green,at:center,radius:2.97,thickness:0.19)
        for (i,r) in [2.96,2.57,2.37].enumerated() {
            bezel("ScaleLip_\(i)",gilt,at:center+V(0,0,0.12),radius:r,wire:i == 0 ? 0.058 : 0.014)
        }
        for i in 0..<48 {
            let a = Double(i)*Double.pi/24
            let mark = i % 4 == 0
            let length = mark ? 0.26 : 0.125
            let p = center + V(-sin(a),cos(a),0)*(2.86-length/2) + V(0,0,0.127)
            add("Index_\(i)",.cube(size:V(mark ? 0.058 : 0.025,length,0.046)),mark ? ivory : gilt,
                p,V(0,0,Double(i)*7.5))
        }
        // Copper eaves and four framed lancets on the tower.
        for (i,y) in [0.54,3.91,4.09].enumerated() {
            add("Cornice_\(i)",.cube(size:V(2.13,0.11,2.13)),black,V(0,y,0))
            add("Fillet_\(i)",.cube(size:V(2.16,0.036,2.16)),gilt,V(0,y+0.024,0))
        }
        add("Eaves",.cylinder(radius:1.002,height:0.26,segments:48),green,V(0,4.24,0))
        add("EavesBand",.cylinder(radius:1.014,height:0.043,segments:48),gilt,V(0,4.359,0))
        add("Finial",.uvSphere(radius:0.084,segments:24,rings:12),gilt,V(0,5.273,0))
        let glass = paint("Lantern",V(0.94,0.37,0.04),0.07,0.24,emission:0.42)
        for side in [-1,1] {
            let x = Double(side)
            add("Post_\(side)",.cube(size:V(0.106,3.45,0.11)),green,V(0.862*x,2.245,0.997))
            add("Edge_\(side)",.cube(size:V(0.016,3.425,0.028)),gilt,V(0.856*x,2.222,1.062))
            for (i,y) in [1.24,2.1].enumerated() {
                let title = "Lamp_\(side)_\(i)"
                let center = V(x*0.47,y,1.02)
                add(title,.cube(size:V(0.412,0.62,0.054)),black,center)
                add("Glass_"+title,.cube(size:V(0.316,0.522,0.026)),glass,center+V(0,0,0.029))
                add("Mullion_"+title,.cube(size:V(0.039,0.54,0.04)),black,center+V(0,0,0.048))
                for j in [-1,1] {
                    add("Transom_\(j)_"+title,.cube(size:V(0.33,0.033,0.033)),black,center+V(0,Double(j)*0.09,0.044))
                }
                add("Sill_"+title,.cube(size:V(0.48,0.061,0.14)),gilt,center-V(0,0.32,0))
            }
        }
        // Each original sail retains its parent and animation. The outer red sail carries the tracked tip.
        for i in 0..<4 {
            let parent = try object("Blade_\(i)").id
            for j in [-1,1] {
                add("Spar_\(i)_\(j)",.cube(size:V(0.035,2.02,0.067)),gilt,V(Double(j)*0.163,1.25,0.048),parent:parent)
            }
            for j in 0..<6 {
                add("Rib_\(i)_\(j)",.cube(size:V(0.3,0.024,0.02)),green,V(0,0.48+Double(j)*0.28,0.054),parent:parent)
            }
            add("Cap_\(i)",.cube(size:V(0.369,0.25,0.052)),i == 0 ? enamel : green,V(0,2.128,0.074),parent:parent)
            add("Band_\(i)",.cube(size:V(0.361,0.032,0.018)),ivory,V(0,2.045,0.11),parent:parent)
            add("Socket_\(i)",.cube(size:V(0.38,0.165,0.075)),black,V(0,0.316,0.068),parent:parent)
        }
        let target = try object("Tip").id
        add("Tracer",.cylinder(radius:0.126,height:0.056,segments:36),enamel,V(0,0,0.16),V(90,0,0),parent:target)
        add("TracerDot",.cylinder(radius:0.065,height:0.024,segments:32),ivory,V(0,0,0.21),V(90,0,0),parent:target)
        let rotor = try object("Rotor").id
        add("Collet",.cylinder(radius:0.235,height:0.13,segments:64),black,V(0,0,0.31),V(90,0,0),parent:rotor)
        add("Axle",.cylinder(radius:0.135,height:0.088,segments:40),gilt,V(0,0,0.39),V(90,0,0),parent:rotor)
        add("Pin",.cube(size:V(0.165,0.031,0.011)),black,V(0,0,0.44),parent:rotor)
        for i in 0..<4 {
            let a = Double(i)*Double.pi/2
            add("HubRivet_\(i)",.uvSphere(radius:0.031,segments:12,rings:8),ivory,
                V(cos(a)*0.176,sin(a)*0.176,0.38),parent:rotor)
        }
        // A secondary dial, mounted ahead of the panel on turned brass pillars.
        for sign in [-1.0,1.0] {
            let x = pivot.x + 0.55*sign
            add("Pillar_\(sign)",.cylinder(radius:0.078,height:2.0,segments:32),gilt,V(x,1.12,0.64))
            for (i,y) in [0.35,1.57].enumerated() {
                add("Collar_\(i)_\(sign)",.cylinder(radius:0.133,height:0.16,segments:32),black,V(x,y,0.64))
            }
        }
        add("Foot",.cube(size:V(2.7,0.24,1.05)),green,V(pivot.x,0.12,0.64))
        add("Rail",.cube(size:V(2.58,0.057,1.03)),gilt,V(pivot.x,0.26,0.64))
        disc("GaugeBody",black,at:pivot - V(0,0,0.45),radius:1.48,thickness:0.53)
        disc("GaugeFace",green,at:pivot - V(0,0,0.176),radius:1.39,thickness:0.038)
        for (i,r) in [1.44,1.33,1.02,0.42].enumerated() {
            bezel("GaugeLip_\(i)",gilt,at:pivot - V(0,0,0.12),radius:r,wire:i == 0 ? 0.086 : 0.014)
        }
        for i in 0..<60 {
            let a = Double(i)*Double.pi/30
            let major = i%5 == 0
            let p = pivot + V(-sin(a),cos(a),0)*(major ? 1.15 : 1.215) - V(0,0,0.114)
            add("Tick_\(i)",.cube(size:V(major ? 0.043 : 0.021,major ? 0.192 : 0.072,0.026)),
                major ? ivory : gilt,p,V(0,0,Double(i)*6))
        }
        // The pointer's swept sector spans about 64 degrees. An inset enamel arc marks that range.
        for j in -16...16 {
            let a = Double(j)*Double.pi/90
            let p = pivot - V(cos(a),sin(a),0)*0.923 - V(0,0,0.119)
            add("Sector_\(j+16)",.cube(size:V(0.062,0.035,0.028)),abs(j)>13 ? enamel : ivory,
                p,V(0,0,Double(j)*2))
        }
        for j in 0..<3 {
            let a = Double(j - 1)*Double.pi/4
            let p = pivot + V(cos(a),sin(a),0)*0.79 - V(0,0,0.121)
            disc("Screw_\(j)",gilt,at:p,radius:0.073,thickness:0.038)
            add("Slot_\(j)",.cube(size:V(0.106,0.022,0.018)),black,p+V(0,0,0.023),V(0,0,Double(j*33)))
        }
        let hand = MeshHandle.cone(radiusBottom:0.095,radiusTop:0.018,height:1.47,segments:12)
        let shifted = try hand.rebuildingWithPositions(hand.vertices.map { V(pgVec3d:$0.position)+V(0,0.37,0) }).get()
        let id = add("Follower",shifted,enamel,pivot)
        add("Ruby",.uvSphere(radius:0.06,segments:24,rings:12),ivory,V(0,1.105,0),parent:id)
        add("Balance",.cylinder(radius:0.112,height:0.079,segments:40),gilt,V(0,-0.37,0),V(90,0,0),parent:id)
        disc("Pivot",gilt,at:pivot+V(0,0,0.1),radius:0.174,thickness:0.1)
        disc("Jewel",black,at:pivot+V(0,0,0.159),radius:0.088,thickness:0.023)
        return id
    }
}

@main struct Mechanical {
    static func main() {
        do { try author() } catch {
            FileHandle.standardError.write(Data("Mechanical scene: \(error)\n".utf8))
            exit(1)
        }
    }

    static func author() throws {
        let args = CommandLine.arguments
        try require(args.count == 3, "Expected source package and fresh output directory")
        let input = URL(fileURLWithPath:args[1])
        let root = URL(fileURLWithPath:args[2],isDirectory:true)
        let source = try PackageReader().read(at:input).snapshot
        var stand = Stand(source:source)
        let id = try stand.build()
        let history = TransactionHistory(initialSnapshot:source)
        func apply(_ command: DocumentCommand) throws {
            let result = history.commit(command:command)
            try require(result.isCommitted,"Edit refused: \(result)")
        }
        try apply(.batch(commands:stand.edits,label:"Fit the calibration bench"))
        let base = history.committedSnapshot
        let tip = try stand.object("Tip").id
        let aim = ObjectConstraint(name:"Follow sail",kind:.trackTo(targetObjectID:tip,trackAxis:.posY,upAxis:.z))
        try apply(.addConstraint(objectID:id,constraint:aim))
        let aimed = history.committedSnapshot
        let hash = aimed.semanticHash()
        _ = try history.undo().get()
        let undone = history.committedSnapshot
        _ = try history.redo().get()
        let redone = history.committedSnapshot
        let revisions = [source,base,aimed,undone,redone].map(\.revision)
        try require(base.revision == source.revision + 1 && aimed.revision == base.revision + 1
                    && undone.revision == base.revision && redone.revision == aimed.revision, "History revisions differ")
        try require(base.semanticHash() == undone.semanticHash() && hash != base.semanticHash()
                    && redone.semanticHash() == hash, "History failed")
        let staging = root.appendingPathComponent("stand.macpoly")
        try PackageMigration.saveMigratedCopy(snapshot:redone,from:input,to:staging)
        let moved = root.appendingPathComponent("Relocated",isDirectory:true)
        try FileManager.default.createDirectory(at:moved,withIntermediateDirectories:false)
        let package = moved.appendingPathComponent("Bearing.macpoly")
        try FileManager.default.moveItem(at:staging,to:package)
        let copy = try PackageReader().read(at:package).snapshot
        try require(copy.documentID != source.documentID && copy.semanticHash() == hash
            && copy.objects[id]?.constraints == [aim], "Relocation changed the rig")
        let clip = copy.renderSettings.activeClipID
        let evaluator = SceneEvaluator()
        var samples = [[String:Any]]()
        for frame in 0...48 {
            let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:clip,frame:frame)
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:copy,pose:pose)
            let packet = evaluator.evaluate(snapshot:copy,clipID:clip,frame:frame)
            try require(!packet.hasBlockingErrors,"Scene evaluation failed")
            var record: [String:Any] = ["frame":frame]
            for obj in copy.objects.values where ["Rotor","Tip","Follower","Ruby","ShotCamera"].contains(obj.name) {
                let m = world[obj.id]!
                record[obj.name] = (0..<4).flatMap { i in (0..<4).map { m[i][$0] } }
                if obj.name == "Follower" || obj.name == "Ruby" {
                    guard let inst = packet.instances.first(where: { $0.objectID == obj.id }) else { throw Failure("Missing instance") }
                    record["packet"+obj.name] = (0..<4).flatMap { i in (0..<4).map { inst.worldMatrix[i][$0] } }
                }
            }
            samples.append(record)
        }
        let report: [String:Any] = ["sourceHash":source.semanticHash(),"editedHash":hash,"revisions":revisions,"samples":samples]
        try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys]).write(to:root.appendingPathComponent("native.json"))
    }
}
