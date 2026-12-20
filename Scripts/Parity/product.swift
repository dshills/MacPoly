// The Marée FM-1. A native, re-editable asset built using document commands only.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PolyCore
import PolyEvaluation
import PolyGeometry
import PolyStorage
import simd

private typealias V = SIMD3<Double>
private struct Reject: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}
private func check(_ assertion: Bool, _ message: String) throws {
    if !assertion { throw Reject(message) }
}

private func printPlate(_ rear: Bool) throws -> ImageResource {
    // A drawn dial scale and equipment label. Coordinates are in printer's points.
    let w = 1024, h = 512
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Reject("plate canvas") }
    let ink = 0x09252C, teal = 0x75E1D8, bone = 0xFFECCA, orange = 0xFF7544
    func color(_ rgb: Int) -> CGColor {
        let rgb = [16, 8, 0].map { CGFloat((rgb >> $0) & 255) / 255 }
        return CGColor(colorSpace: space, components: rgb + [1])!
    }
    func box(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ rgb: Int) {
        c.setFillColor(color(rgb))
        c.fill(CGRect(x: x, y: y, width: width, height: height))
    }
    func label(_ s: String, _ x: Int, _ y: Int, _ size: Int, _ rgb: Int, _ spacing: Int = 0) {
        let font = CTFontCreateWithName("AvenirNext-DemiBold" as CFString, CGFloat(size), nil)
        let attr = NSAttributedString(string: s, attributes: [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): color(rgb),
            .init(kCTKernAttributeName as String): spacing])
        let line = CTLineCreateWithAttributedString(attr)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        c.textPosition = CGPoint(x: Double(x) - width / 2, y: Double(y))
        CTLineDraw(line, c)
    }
    box(0, 0, w, h, ink)
    if rear {
        label("M A R É E", 512, 354, 104, bone)
        label("PORTABLE  RECEIVER     /     MODEL  FM–1", 512, 252, 36, teal, 3)
        box(55, 209, 914, 3, bone)
        label("DC 6 V       •       4 × AA       •       88 – 108 MHz", 512, 134, 39, bone)
        label("SERIAL   Nº   000304    /    01", 512, 49, 40, orange, 5)
    } else {
        for i in 0...80 {
            let major = i.isMultiple(of: 8), mid = i.isMultiple(of: 4)
            let x = 72 + 11 * i
            box(x - 2, 94, major ? 6 : 4, major ? 69 : (mid ? 47 : 25), major ? bone : teal)
            if i.isMultiple(of: 16) { label("\(88 + i/4)", x, 188, 58, bone) }
        }
        box(38, 76, 946, 5, orange)
        box(38, 280, 946, 3, teal)
        label("MARÉE", 300, 338, 110, bone, 16)
        label("FM   /   MHz", 806, 347, 51, teal, 5)
    }
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil),
          let image = c.makeImage() else { throw Reject("plate encoder") }
    CGImageDestinationAddImage(dest, image, nil)
    try check(CGImageDestinationFinalize(dest), "plate encoding")
    return ImageResource(name: rear ? "Identification" : "Dials", format: .png,
                         width: w, height: h, encodedBytes: data as Data)
}

private func twill() throws -> ImageResource {
    // Alternating two-over/two-under warp and weft. Reverse every eight threads.
    let w = 1024, h = 896
    var pixels = [UInt8](repeating: 255, count: w*h*4)
    var seed: UInt32 = 3511
    for y in 0..<h {
        for x in 0..<w {
            let a = x/16, b = y/16, phase = (a%16 < 8 ? a%8 : 7-a%8)
            let vertical = ((phase + b) % 4) < 2
            let u = vertical ? x : y, v = vertical ? y : x
            let height = sin(Double(u%16) * .pi/16)
            let twist = sin(Double(u) * 1.46 + Double(v) * 0.47)
            seed = seed &* 1664525 &+ 1013904223
            let gain = 0.25 + height * 0.66 + twist * 0.038 + Double(seed >> 24)/2600
            let tint = vertical ? V(255,222,165) : V(177,116,69)
            let rgb = tint * gain
            for i in 0...2 { pixels[4*(y*w+x)+i] = UInt8(clamping: Int(rgb[i])) }
        }
    }
    let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: w, height: h, isSRGB: true).get()
    return ImageResource(name: "Sisal", format: .png, width: w, height: h, encodedBytes: png)
}

// Sections lie in XY, ordered back to front. Width is a control dimension, not an object scale.
private func shell(_ width: Double, _ height: Double, _ depth: Double, _ radius: Double,
                   _ roll: Double, samples: Int = 144) -> GeometrySource {
    func ring(_ inset: Double, _ z: Double) -> CurveSource {
        let a = width/2-radius, b = height/2-radius, r = radius-inset
        var path = [CurvePoint(V(width/2-inset, 0, z))]
        for (i, corner) in [V(a,b,z), V(-a,b,z), V(-a,-b,z), V(a,-b,z)].enumerated() {
            for j in 0...16 {
                let t = Double(16*i + j) * .pi/32
                path.append(CurvePoint(corner + V(r*cos(t), r*sin(t), 0)))
            }
        }
        return CurveSource(points: path, cyclic: true)
    }
    let edges = depth > 20 ? 9 : 2
    let a = (0...edges).map { i -> CurveSource in
        let t = Double(i) * .pi / (2*Double(edges))
        return ring(roll * (1 - sin(t)), -depth/2 + roll * (1 - cos(t)))
    }
    let b = (0...edges).map { i -> CurveSource in
        let t = Double(i) * .pi / (2*Double(edges))
        return ring(roll * (1 - cos(t)), depth/2 - roll * (1 - sin(t)))
    }
    let rings = a + b
    return .loft(LoftSource(sections: rings, intervals: samples, capEnds: true))
}

private final class Workshop {
    let collection: CollectionID
    var commands: [DocumentCommand] = []
    var revision: [DocumentCommand] = []
    let assembly = ObjectID()
    var cabinet: ObjectID!
    var caseMesh: MeshID!
    let revisedWidth = 304.0, width = 272.0
    let face = V(90,0,0)
    init(_ scene: DocumentSnapshot) { collection = scene.rootCollectionID }

    func finish(_ name: String, _ color: V, _ metal: Double = 0, _ rough: Double = 0.37,
                image: ImageResource? = nil, glow: Double = 0) -> MaterialID {
        if let image { commands.append(.addImage(image: image)) }
        let m = MaterialResource(name: name, baseColorFactor: SIMD4(color,1), metallicFactor: metal,
                                 roughnessFactor: rough, emissiveFactor: color * glow,
                                 doubleSided: image != nil,
                                 baseColorTexture: image.map { TextureBinding(imageID: $0.id) })
        commands.append(.createMaterial(material: m))
        return m.id
    }

    @discardableResult
    func group(_ name: String, _ p: V, widen: Double = 0) -> ObjectID {
        let part = SceneObject(name: name, collectionID: collection, parentID: assembly,
                               childOrder: commands.count, transform: Transform(translation: p), kind: .empty)
        commands.append(.addObject(object: part))
        if widen != 0 {
            let moved = p + V(widen * (revisedWidth - width)/2,0,0)
            revision.append(.setTransform(objectID: part.id, transform: Transform(translation: moved)))
        }
        return part.id
    }

    @discardableResult
    func fit(_ name: String, _ mat: MaterialID, _ p: V, _ angles: V = .zero,
             in parent: ObjectID? = nil, _ source: (Double) -> GeometrySource) -> ObjectID {
        let id = MeshID()
        let item = SceneObject(name: name, collectionID: collection, parentID: parent ?? assembly,
                               childOrder: commands.count,
                               transform: Transform(translation: p, rotation: .fromEulerXYZDegrees(angles)),
                               kind: .mesh(.init(meshID: id, materialSlots: [mat])))
        let base = source(width), revised = source(revisedWidth)
        commands.append(.addGeometry(object: item, source: base))
        if name == "Cabinet" { cabinet = item.id; caseMesh = id }
        if base != revised { revision.append(.reviseGeometry(objectID: item.id, source: revised)) }
        return item.id
    }

    func add(_ name: String, _ mat: MaterialID, _ mesh: MeshHandle, _ p: V, _ angles: V = .zero,
             in parent: ObjectID? = nil, widen: Bool = false) {
        let transform = Transform(translation: p, rotation: .fromEulerXYZDegrees(angles))
        let part = SceneObject(name: name, collectionID: collection, parentID: parent ?? assembly,
                               childOrder: commands.count, transform: transform,
                               kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [mat])))
        commands.append(.addObject(object: part, mesh: mesh, meshName: name))
        if widen {
            var revised = transform
            revised.scale.x = (revisedWidth - 136)/(width - 136)
            revision.append(.setTransform(objectID: part.id, transform: revised))
        }
    }

    func construct() throws {
        // The assembly is modelled in millimetres. Only this root converts to metres.
        let chassis = SceneObject(id: assembly, name: "Radio", collectionID: collection,
                                  transform: Transform(scale: V(repeating: 0.001)), kind: .empty)
        commands.append(.addObject(object: chassis))
        let sea = finish("Marine", V(0.009,0.13,0.135), 0.16, 0.26)
        let dark = finish("DeepGreen", V(0.005,0.037,0.041), 0.16)
        let grip = finish("Saddle", V(0.35,0.08,0.029), 0, 0.63)
        let ivory = finish("Enamel", V(0.96,0.78,0.51), 0.06, 0.32)
        let vermilion = finish("Pilot", V(1,0.067,0.009), 0.08, 0.32, glow: 0.12)
        let brass = finish("Champagne", V(0.95,0.52,0.17), 0.55, 0.32)
        let black = finish("Rubber", V(0.009,0.012,0.013), 0, 0.7)
        let fabric = finish("Basket", V(repeating: 1), 0, 0.93, image: try twill())
        let dial = finish("Scale", V(repeating: 1), image: try printPlate(false))
        let serial = finish("Plate", V(repeating: 1), image: try printPlate(true))

        fit("Cabinet", sea, V(0,98,0)) { shell($0,172,88,21,7, samples: 384) }
        fit("Seam", dark, V(0,98,-27)) { shell($0+0.6,172.6,2.4,21.3,0.6) }
        fit("Inlay", brass, V(0,98,-27)) { shell($0+0.8,172.8,1.1,21.4,0.4) }
        fit("Reveal", dark, V(0,98,43.5)) { shell($0-14,158,3,17,1.1) }
        fit("Flash", brass, V(0,98,45.5)) { shell($0-18,154,3,14,1) }
        fit("Fascia", ivory, V(0,98,47)) { shell($0-22,150,3,12,1) }

        fit("Grille", brass, V(-48,98,49)) { shell($0-129,139,3,4,1) }
        fit("Gasket", dark, V(-48,98,50.5)) { shell($0-133,135,2,3,0.6) }
        add("SisalCloth", fabric, .plane(width: width-136, depth: 132), V(-48,98,51.65), face, widen: true)

        let front = group("ControlPanel", V(width/2-64,98,48), widen: 1)
        fit("Tuner", brass, V(0,33,2), in: front) { _ in shell(92,50,5,5,1.7) }
        fit("Glass", dark, V(0,33,4.6), in: front) { _ in shell(88,46,3,3,1) }
        add("ScaleGlass", dial, .plane(width: 84, depth: 42), V(0,33,6.3), face, in: front)
        add("Needle", vermilion, .cube(size: V(1.2,21,1.5)), V(13,23.5,7.3), in: front)
        for (name,x) in [("Volume",-23.0), ("Tuning",23.0)] {
            let p = groupKnob(name, x: x, in: front)
            func ring(_ id: String, _ material: MaterialID, _ r: Double, _ wire: Double, _ z: Double) {
                add(name+id, material, .torus(majorRadius: r, minorRadius: wire,
                    majorSegments: 64, minorSegments: 12), V(0,0,z), face, in: p)
            }
            func disc(_ id: String, _ material: MaterialID, _ r: Double, _ h: Double, _ z: Double) {
                add(name+id, material, .cylinder(radius: r, height: h, segments: 72), V(0,0,z), face, in: p)
            }
            disc("Socket", dark, 18, 3, 1.7)
            ring("Trim", brass, 17.5, 1.4, 3)
            disc("Knob", sea, 14.6, 15, 11)
            ring("Lip", brass, 13.5, 1.6, 18)
            disc("Cap", ivory, 12.5, 2.2, 18.3)
            ring("Center", brass, 10.4, 0.32, 19.5)
            for i in 0..<22 {
                let a = Double(i) * 2 * .pi / 22
                add(name+"Knurl\(i)", dark, .cylinder(radius: 0.85, height: 13.5, segments: 8),
                    V(14.35*sin(a),14.35*cos(a),10.5), face, in: p)
            }
            let angle = x < 0 ? 38.0 : -53.0, rad = angle * .pi / 180
            add(name+"Mark", vermilion, .cube(size: V(1.5,7,0.7)),
                V(-7*sin(rad),7*cos(rad),19.7), V(0,0,angle), in: p)
        }

        for i in 0...5 {
            let center = V(16*Double(i)-40,186,20)
            fit("Bead\(i)", dark, center, V(-90,0,0)) { _ in shell(16,20,5,3,1, samples: 40) }
            fit("Key\(i)", i == 0 ? vermilion : ivory, center + V(0,i == 2 ? 1 : 4,0),
                V(-90,0,0)) { _ in shell(13,16,10,2.8,1.9, samples: 48) }
        }
        for side in [-1.0,1.0] {
            let tag = side < 0 ? "Left" : "Right"
            let bracket = group(tag, V(side * (width/2-36),0,0), widen: side)
            for z in [-26.0,26.0] {
                let pos = V(0,0,z)
                let suffix = z < 0 ? "Rear" : "Front"
                add(tag+suffix+"Foot", black, .cylinder(radius: 10,height: 7,segments: 40),
                    pos + V(0,3.5,0), in: bracket)
                add(tag+suffix+"Boot", brass, .cylinder(radius: 11,height: 6,segments: 40),
                    pos + V(0,9.5,0), in: bracket)
            }
            add(tag+"Stud", dark, .cylinder(radius: 11,height: 5,segments: 40), V(0,185,-7), in: bracket)
            add(tag+"Hinge", brass, .cylinder(radius: 8,height: 9,segments: 40), V(0,190,-7), in: bracket)
            add(tag+"Pin", ivory, .cylinder(radius: 3,height: 16,segments: 24), V(0,191,-7), face, in: bracket)
        }
        fit("Bail", brass, .zero) { w in
            let a = w/2-36
            let path = [CurvePoint(V(-a,190,-7)),
                        CurvePoint(V(-a,212,-7), outgoing: V(-a,221,-7)),
                        CurvePoint(V(-74,225,-7), incoming: V(-95,225,-7)),
                        CurvePoint(V(74,225,-7), outgoing: V(95,225,-7)),
                        CurvePoint(V(a,212,-7), incoming: V(a,221,-7)),
                        CurvePoint(V(a,190,-7))]
            return .curve(CurveSource(points: path, basis: .bezier, resolution: 16, bevelRadius: 4, profileSides: 18))
        }
        let alongX = V(0,0,90)
        add("Grip", grip, .cylinder(radius: 8.6,height: 145,segments: 48), V(0,225,-7), alongX)
        for x in [-74.0,-69.0,69.0,74.0] {
            add("Ferrule\(Int(x))", brass, .cylinder(radius: 9,height: abs(x) == 74 ? 4 : 1,segments: 40),
                V(x,225,-7), alongX)
        }

        // Service side. These are moulded vent reveals, not through-holes.
        fit("AccessSeal", black, V(0,81,-44.25)) { shell($0-60,108,3,12,1) }
        fit("AccessPanel", dark, V(0,81,-46)) { shell($0-64,104,3,10,1) }
        fit("BatteryDoor", sea, V(0,61,-47.3)) { shell($0-92,47,3,8,1) }
        add("IDPlate", serial, .plane(width: 72,depth: 36), V(0,61,-49), V(90,180,0))
        for i in 0..<15 {
            let p = V((Double(i)-7)*11,108,-47.8)
            fit("Vent\(i)", black, p) { _ in shell(5.5,30,2,2.5,0.6,samples: 36) }
        }
        for x in [-88.0,88.0] {
            let p = V(x,156,-50)
            fit("Clip\(Int(x))", dark, p) { _ in shell(9,21,15,3,2,samples: 40) }
            for y in [44.0,116.0] {
                let tag = "\(Int(x))_\(Int(y))"
                add("Screw"+tag, brass, .cylinder(radius: 3.8,height: 3,segments: 24), V(x,y,-48), face)
                add("Slot"+tag, dark, .cube(size: V(5,1,0.7)), V(x,y,-49.6), V(0,0,x/2))
            }
        }
        add("Aerial", brass, .cylinder(radius: 3, height: 192,segments: 32), V(-10,156,-52), alongX)
        add("Sleeve", ivory, .cylinder(radius: 4.6, height: 60,segments: 40), V(78,156,-52), alongX)
        add("Tip", brass, .cylinder(radius: 5,height: 8,segments: 32), V(-108,156,-52), alongX)

        let keys = (0...8).map { i in
            Keyframe(tick: TimeClock.frameToTicks(frame: i*12, fps: 24),
                     value: .quat(Quatd(axis: V(0,1,0), angleDegrees: Double(i)*45)), interpolation: .linear)
        }
        let clip = AnimationClip(name: "Turn", fps: 24, startFrame: 0, endFrame: 95, terminalKeyFrame: 96,
                                 tracks: [AnimationTrack(target: .objectRotation(assembly), keyframes: keys)])
        commands.append(.createClip(clip: clip))
        commands.append(.updateRenderSettings(RenderSettings(width: 1600, height: 1120, activeClipID: clip.id)))
    }

    private func groupKnob(_ name: String, x: Double, in parent: ObjectID) -> ObjectID {
        let group = SceneObject(name: name, collectionID: collection, parentID: parent,
                                childOrder: commands.count, transform: Transform(translation: V(x,-24,0)), kind: .empty)
        commands.append(.addObject(object: group))
        return group.id
    }

    func studio(_ settings: RenderSettings) {
        commands = []
        let mat = finish("Apricot", V(0.56,0.245,0.163), 0, 0.92)
        let sweep = CurveSource(points: [
            CurvePoint(V(0,0,1.3)), CurvePoint(V(0,0,-0.24), outgoing: V(0,0,-0.47)),
            CurvePoint(V(0,0.4,-0.64), incoming: V(0,0.17,-0.64)), CurvePoint(V(0,1.6,-0.64))
        ], basis: .bezier, resolution: 128)
        let bg = SceneObject(name: "Sweep", collectionID: collection,
                             kind: .mesh(.init(meshID: MeshID(), materialSlots: [mat])))
        let surface = LoftSource(sections: [sweep.translated(by: V(1.6,0,0)),
                                            sweep.translated(by: V(-1.6,0,0))], intervals: 1080)
        commands.append(.addGeometry(object: bg, source: .loft(surface)))
        let look = V(0,0.110,0)
        func lamp(_ name: String, _ p: V, _ strength: Double, _ color: V) {
            let l = LightData(kind: name == "Beam" ? .directional : .area(width: 0.36, height: 0.46), color: color, intensity: strength)
            let item = SceneObject(name: name, collectionID: collection,
                                   transform: CameraMath.cameraWorldTransform(eye: p, target: look), kind: .light(l))
            commands.append(.addObject(object: item))
        }
        lamp("Beam", V(-0.44,1,0.48), 1.7, V(1,0.91,0.83))
        lamp("Sun", V(-0.35,0.64,0.44), 4.9, V(1,0.88,0.75))
        lamp("Sky", V(0.52,0.25,0.34), 2.96, V(0.60,0.88,1))
        lamp("Edge", V(-0.2,0.50,-0.38), 5.2, V(1,0.83,0.58))
        let camera = SceneObject(name: "Hero", collectionID: collection,
                                 transform: CameraMath.cameraWorldTransform(eye: V(0.278,0.285,0.653), target: look),
                                 kind: .camera(.init(projection: .perspective(focalLengthMM: 56))))
        commands.append(.addObject(object: camera))
        var render = settings
        render.activeCameraID = camera.id
        commands.append(.updateRenderSettings(render))
        commands.append(.updateEnvironment(EnvironmentSettings(preset: .studio, backgroundColor: V(0.27,0.31,0.37),
                                                              exposureStops: 0, ambientIntensity: 0.28)))
    }
}

@main
private struct Product {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Marée failed. \(error)\n".utf8))
            exit(1)
        }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let empty = DocumentSnapshot.makeEmpty(name: "Marée FM–1")
        let project = Workshop(empty)
        try project.construct()
        let history = TransactionHistory(initialSnapshot: empty)
        func apply(_ commands: [DocumentCommand], _ name: String) throws {
            let result = history.commit(command: .batch(commands: commands, label: name))
            try check(result.isCommitted, "Rejected \(name) \(result)")
        }
        let evaluator = SceneEvaluator()
        func prove(_ scene: DocumentSnapshot, _ width: Double) throws -> Double {
            guard let mesh = scene.meshes[project.caseMesh],
                  scene.geometrySources[project.caseMesh] == shell(width,172,88,21,7,samples:384)
            else { throw Reject("Cabinet source mismatch") }
            let xs = mesh.vertices.map { $0.position.x }
            let actual = xs.max()! - xs.min()!
            try check(abs(actual-width)<1e-7, "Cabinet width \(actual)")
            let packet = evaluator.evaluate(snapshot: scene, clipID: scene.renderSettings.activeClipID, frame: 0)
            try check(!packet.hasBlockingErrors, "Scene evaluation \(packet.diagnostics)")
            guard let item = packet.instances.first(where: { $0.objectID == project.cabinet }),
                  let evaluated = packet.meshes[item.contentKey] else { throw Reject("No cabinet in render packet") }
            let coords = evaluated.displayMesh.vertices.map { $0.position.x }
            let span = item.worldMatrix[0].x * Double(coords.max()! - coords.min()!)
            try check(abs(span-width/1000) < 1e-6, "Incorrect evaluated width \(span)")
            return span
        }
        try apply(project.commands, "Construct receiver")
        let original = history.committedSnapshot
        let a = try prove(original, project.width)
        let first = root.appendingPathComponent("Original.macpoly")
        _ = try PackageWriter().write(snapshot: original, to: first)
        try apply(project.revision, "Widen enclosure and refit hardware")
        let current = history.committedSnapshot
        let b = try prove(current, project.revisedWidth)
        _ = try history.undo().get()
        let undone = history.committedSnapshot
        let c = try prove(undone, project.width)
        _ = try history.redo().get()
        let redone = history.committedSnapshot
        let d = try prove(redone, project.revisedWidth)
        try check(original.semanticHash() != current.semanticHash() && original.semanticHash() == undone.semanticHash()
                  && current.semanticHash() == redone.semanticHash(), "History semantics")
        let invalid = history.commit(command: .reviseGeometry(objectID: project.cabinet,
            source: .loft(LoftSource(sections: []))))
        try check(!invalid.isCommitted && history.committedSnapshot.semanticHash() == redone.semanticHash(),
                  "Invalid revision mutated history")
        let staging = root.appendingPathComponent("Staging.macpoly")
        try PackageMigration.saveMigratedCopy(snapshot: redone, from: first, to: staging)
        let directory = root.appendingPathComponent("Relocated")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let product = directory.appendingPathComponent("Maree.macpoly")
        try FileManager.default.moveItem(at: staging, to: product)
        let reopened = try PackageReader().read(at: product).snapshot
        try check(reopened.semanticHash() == redone.semanticHash() && reopened.documentID != redone.documentID,
                  "Moved copy changed the design")
        let e = try prove(reopened, project.revisedWidth)
        project.studio(reopened.renderSettings)
        let session = TransactionHistory(initialSnapshot: reopened)
        let result = session.commit(command: .batch(commands: project.commands, label: "Light the studio"))
        try check(result.isCommitted, "Studio failed \(result)")
        let studio = root.appendingPathComponent("Studio.macpoly")
        try PackageMigration.saveMigratedCopy(snapshot: session.committedSnapshot, from: product, to: studio)
        let opened = try PackageReader().read(at: studio).snapshot
        _ = try prove(opened, project.revisedWidth)
        let observations = [empty, original, current, undone, redone, reopened]
        let info: [String: Any] = [
            "widthMeters": [a,b,c,d,e], "partCount": reopened.meshes.count,
            "objects": reopened.objects.count, "sources": reopened.geometrySources.count,
            "revisions": observations.map(\.revision), "hashes": observations.map { $0.semanticHash() },
            "refitCount": project.revision.count,
            "images": Dictionary(uniqueKeysWithValues: reopened.images.values.map { ($0.name, $0.sha256) })]
        try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys, .prettyPrinted])
            .write(to: root.appendingPathComponent("native.json"))
    }
}
