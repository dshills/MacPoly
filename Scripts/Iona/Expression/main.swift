import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal

// Keep the neutral skin project and its animation intact. Opt in only on a
// compatible strand portrait with the corresponding registered skin maps.
struct Calibration: Decodable {
    let landmarks, cues: [Double]
}
func unit(_ x: Double) -> Double { min(1, max(0,x)) }
func ease(_ a: Double, _ b: Double, _ x: Double) -> Double {
    let t = unit((x-a)/(b-a))
    return t*t*(3-2*t)
}
func enable(_ input: DocumentSnapshot, _ id: ObjectID, _ fit: Calibration) throws -> DocumentSnapshot {
    guard let body = input.objects[id]?.kind.meshData, body.materialSlots.count == 19,
          let skin = body.materialSlots[0], let material = input.materials[skin],
          let color = material.baseColorTexture, let normal = material.normalTexture,
          input.images[color.imageID]?.width == 2048, input.images[normal.imageID]?.width == 2048,
          input.objectsUsingMaterial(skin) == [id],
          fit.landmarks.count >= 9, fit.cues.count == 7 else {
        throw PolyCoreError.invalidOperation("Expected a registered 2048 Iona skin project and matching face fit.")
    }
    var doc = input
    var properties = doc.propertyAnimation ?? PropertyAnimation()
    let v = fit.cues
    let silver = ease(0.02,0.14,0.6*v[3]+0.4*v[5])
    let folds = ease(8,13,v[2])
    let eyes = ease(8,14,v[1])
    let maturity = unit(0.55*silver+0.32*folds+0.18*eyes)
    let phase = fit.landmarks[0].truncatingRemainder(dividingBy:6.28)
    for (key, value) in [("Studio.ExpressionWrinkles",1.0), ("Studio.CreaseDetail",maturity), ("Studio.CreasePhase",phase)] {
        let setting = CustomProperty(objectID:id,key:key,value:value)
        guard !properties.custom.contains(where: { $0.path == setting.path }) else {
            throw PolyCoreError.invalidOperation("This portrait already has expression relief.")
        }
        properties.custom.append(setting)
    }
    doc.propertyAnimation = properties
    print("Strength 1, detail", maturity, "phase", phase)
    return doc
}

func verify(_ doc: DocumentSnapshot, _ id: ObjectID) throws {
    let data = doc.objects[id]!.kind.meshData!
    let mat = doc.materials[data.materialSlots[0]!]!
    let pigment = mat.baseColorTexture!.imageID
    let normal = mat.normalTexture!.imageID
    let eval = SceneEvaluator()
    var hashes: [Int:[String]] = [:]
    for frame in [80,36,0,80] {
        let time = Date()
        let packet = eval.evaluate(snapshot: doc, frame: frame, quality: .full, aspectRatio: 1.2)
        let values = [pigment,normal].map {packet.images[$0]!.sha256}
        print("Frame", frame, values.map { String($0.prefix(10)) }, "elapsed", Date().timeIntervalSince(time))
        fflush(stdout)
        precondition(!packet.hasBlockingErrors)
        if let prior = hashes[frame] { precondition(prior == values) }
        hashes[frame] = values
    }
    for i in 0..<2 { precondition(Set(hashes.values.map { $0[i] }).count == 3) }
    var off = doc
    let index = off.propertyAnimation!.custom.firstIndex { $0.path.key == "Studio.ExpressionWrinkles" }!
    off.propertyAnimation!.custom[index].value = 0
    let flat = eval.evaluate(snapshot:off, frame:80, quality:.full, aspectRatio:1.2)
    precondition(flat.images == doc.images)
    print("PASS reverse seeks, distinct expressions and disabled restoration")
}

func verifyDrives(_ snapshot: DocumentSnapshot, _ id: ObjectID) {
    // Test isolated inputs on a detached in-memory copy, without the clip.
    var neutral = snapshot
    neutral.renderSettings.activeClipID = nil
    neutral.clips = [:]
    neutral.propertyAnimation?.curves = []
    neutral.propertyAnimation?.drivers = []
    let evaluator = SceneEvaluator()
    let actor = neutral.objects[id]!
    let skin = neutral.materials[actor.kind.meshData!.materialSlots[0]!]!
    let color = skin.baseColorTexture!.imageID
    let normal = skin.normalTexture!.imageID
    func pixels(_ map: ImageResource) -> [UInt8] {
        ColorService.decodeRGBA8(data:map.encodedBytes, isSRGB:true)!.bytes
    }
    let reference = pixels(neutral.images[color]!)
    func measure(_ name: String, _ value: Double) -> Int {
        var d = neutral, a = actor, mesh = a.kind.meshData!
        for i in mesh.faceControls.indices { mesh.faceControls[i].value = .zero }
        let key = mesh.shapeKeys.firstIndex { $0.name == name }!
        mesh.shapeKeys[key].weight = value
        a.kind = .mesh(mesh)
        d.objects[id] = a
        let frame = evaluator.evaluate(snapshot:d,frame:0,quality:.full)
        print("Probe",name,value,frame.hasBlockingErrors,frame.images == neutral.images,frame.diagnostics.map(\.code))
        fflush(stdout)
        precondition(!frame.hasBlockingErrors)
        if value == 0 {
            precondition(frame.images == neutral.images)
            return 0
        }
        precondition(frame.images[normal] != neutral.images[normal])
        let test = pixels(frame.images[color]!)
        var delta = [0,0]
        for i in stride(from:0,to:reference.count,by:4) {
            delta[(i / 4096) % 2] += abs(Int(test[i+1])-Int(reference[i+1]))
        }
        let side = name.hasSuffix("Left") ? 1 : 0
        print(name, value, delta)
        fflush(stdout)
        precondition(delta[side] > 0 && delta[1-side] == 0)
        return delta[side]
    }
    _ = measure("eyeBlinkLeft",0)
    for (i,key) in ["browOuterUp","browDown","eyeBlink","eyeSquint","mouthSmile"].enumerated() {
        let which = key + (i % 2 == 0 ? "Left" : "Right")
        let light = measure(which,0.18)
        let deep = measure(which,0.86)
        precondition(deep > light)
    }
    _ = measure("mouthSmileRight",0)
    print("PASS isolated sides, monotone deepening, neutral restoration")
}


let args = CommandLine.arguments
if args.count == 3 && args[1] == "--drives" {
    let snapshot = try PackageReader().read(at:URL(fileURLWithPath:args[2])).snapshot
    verifyDrives(snapshot, snapshot.objects.values.first { $0.name == "Iona" }!.id)
    exit(0)
}
if args.count == 5 && args[1] == "--verify" {
    let snapshot = try PackageReader().read(at:URL(fileURLWithPath:args[2])).snapshot
    let source = try PackageReader().read(at:URL(fileURLWithPath:args[3])).snapshot
    let id = source.objects.values.first { $0.name == "Iona" }!.id
    let fit = try JSONDecoder().decode(Calibration.self, from:Data(contentsOf:URL(fileURLWithPath:args[4])))
    let expected = try enable(source,id,fit)
    precondition(expected.semanticHash() == snapshot.semanticHash())
    try verify(snapshot,id)
    exit(0)
}
guard args.count >= 4 else { throw PolyCoreError.invalidOperation("wrinklepass INPUT.macpoly OUTPUT.macpoly fit.json") }
let url = URL(fileURLWithPath:args[2])
let source = try PackageReader().read(at:URL(fileURLWithPath:args[1])).snapshot
guard let id = source.objects.values.first(where: { $0.name=="Iona" })?.id else {
    throw PolyCoreError.invalidOperation("Missing Iona")
}
let fit = try JSONDecoder().decode(Calibration.self, from: Data(contentsOf:URL(fileURLWithPath:args[3])))
let doc = try enable(source,id,fit)
_ = try PackageWriter().write(snapshot:doc,to:url)
let reopened = try PackageReader().read(at:url).snapshot
precondition(reopened.semanticHash()==doc.semanticHash())
precondition(reopened.objects==source.objects && reopened.clips==source.clips)
precondition(reopened.materials==source.materials && reopened.images==source.images)
precondition(reopened.propertyAnimation?.curves==source.propertyAnimation?.curves)
print("Reopened",url.path)
fflush(stdout)
try verify(reopened,id)
