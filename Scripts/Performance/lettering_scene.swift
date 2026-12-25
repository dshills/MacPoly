// Makes a small print shop counter with lettering of many sizes, to check that denoising keeps it readable.
// Usage: lettering_scene <output.macpoly>
// It has raised letters on a sign, print on a turned label, a glowing screen and a patterned wall under one light.
import AppKit
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

typealias V = SIMD3<Double>

var scene = DocumentSnapshot.makeEmpty(name: "Lettering")

@discardableResult
func add(_ name: String, _ kind: ObjectKind, _ transform: Transform) -> ObjectID {
    let id = ObjectID(), root = scene.rootCollectionID
    scene.objects[id] = SceneObject(id: id, name: name, collectionID: root, childOrder: scene.objectOrder.count,
                                    transform: transform, kind: kind)
    scene.collections[root]?.objectIDs.append(id)
    scene.objectOrder.append(id)
    return id
}

func place(_ p: V, _ angles: V = .zero) -> Transform { Transform(translation: p, rotation: .fromEulerXYZDegrees(angles)) }

func finish(_ name: String, _ color: V, roughness: Double, metallic: Double = 0,
            picture: PolyCore.ImageResource? = nil, glow: Bool = false) -> MaterialID {
    var m = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1), metallicFactor: metallic,
                             roughnessFactor: roughness, doubleSided: true)
    if let picture {
        scene.images[picture.id] = picture
        if glow {
            m.emissiveFactor = V(repeating: 1)
            m.emissiveTexture = TextureBinding(imageID: picture.id)
        } else {
            m.baseColorTexture = TextureBinding(imageID: picture.id)
        }
    }
    scene.materials[m.id] = m
    return m.id
}

func mesh(_ name: String, _ handle: MeshHandle, _ material: MaterialID, _ transform: Transform, edge: Double = 0) {
    scene.meshes[handle.meshID] = handle
    scene.meshNames[handle.meshID] = name
    let bevel = edge > 0 ? [ModifierSpec(kind: .bevel(width: edge, segments: 3, filter: .angle, angleDegrees: 30))] : []
    add(name, .mesh(MeshObjectData(meshID: handle.meshID, materialSlots: [material], modifiers: bevel)), transform)
}

/// A flat sheet that shows a whole picture, top edge up.
func sheet(_ width: Double, _ height: Double) throws -> MeshHandle {
    let x = width / 2, y = height / 2
    return try MeshHandle.buildFromRaw(positions: [V(-x, y, 0), V(-x, -y, 0), V(x, -y, 0), V(x, y, 0)],
        faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
        cornerUVs: [[0, 0], [0, 1], [1, 1], [1, 0]]).get().mesh
}

func picture(_ name: String, _ width: Int, _ height: Int, _ draw: (CGFloat, CGFloat) -> Void) -> PolyCore.ImageResource {
    let map = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: map)
    draw(CGFloat(width), CGFloat(height))
    NSGraphicsContext.restoreGraphicsState()
    let bytes = map.representation(using: .png, properties: [:])!
    return PolyCore.ImageResource(name: name + ".png", format: .png, width: width, height: height, encodedBytes: bytes)
}

func write(_ text: String, _ size: CGFloat, _ x: CGFloat, _ top: CGFloat, _ height: CGFloat, _ color: NSColor,
           font: String = "Helvetica Neue") {
    let face = NSFont(name: font, size: size) ?? .systemFont(ofSize: size)
    let line = NSAttributedString(string: text, attributes: [.font: face, .foregroundColor: color])
    line.draw(at: NSPoint(x: x, y: height - top - line.size().height))
}

let words = "Sphinx of black quartz, judge my vow 0123456789"

// Print from headline size down to a size close to one pixel per stroke.
let label = picture("Label", 2048, 2048) { w, h in
    NSColor(red: 0.95, green: 0.90, blue: 0.79, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    let ink = NSColor(red: 0.08, green: 0.10, blue: 0.16, alpha: 1), red = NSColor(red: 0.72, green: 0.13, blue: 0.09, alpha: 1)
    red.setFill()
    NSRect(x: 80, y: h - 560, width: w - 160, height: 12).fill()
    write("QUARTZ", 380, 90, 60, h, red, font: "Futura-Bold")
    var top: CGFloat = 600
    for size: CGFloat in [170, 130, 100, 80, 64, 52, 42, 34] {
        write(size > 90 ? "Judge my vow" : words, size, 90, top, h, ink, font: size > 90 ? "Georgia-Bold" : "Georgia")
        top += size * 1.35
    }
    for row in 0..<9 { write(words + "  •  " + words, 28, 90, top + CGFloat(row) * 38, h, ink) }
    NSColor(calibratedWhite: 0.1, alpha: 1).setFill()
    var x: CGFloat = 90
    for i in 0..<70 { let bar = CGFloat(4 + (i * 37) % 13); NSRect(x: x, y: 60, width: bar, height: 110).fill(); x += bar + CGFloat(5 + (i * 23) % 11) }
}

let screen = picture("Screen", 2048, 1280) { w, h in
    NSColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    let colors: [NSColor] = [.systemTeal, .systemOrange, .white, .systemGreen, .systemPink]
    write("Orders today", 130, 80, 50, h, .white, font: "HelveticaNeue-Bold")
    for row in 0..<15 {
        write(String(format: "%02d  ", row + 1) + words, 44, 80, 250 + CGFloat(row) * 64, h, colors[row % 5], font: "Menlo-Regular")
    }
}

let wall = picture("Wall", 1024, 1024) { w, h in
    NSColor(red: 0.16, green: 0.33, blue: 0.36, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: w, height: h).fill()
    for i in 0..<16 { for j in 0..<16 {
        (i + j).isMultiple(of: 2) ? NSColor(red: 0.85, green: 0.62, blue: 0.33, alpha: 1).setStroke()
                                  : NSColor(red: 0.30, green: 0.52, blue: 0.54, alpha: 1).setStroke()
        let path = NSBezierPath(ovalIn: NSRect(x: i * 64 + 8, y: j * 64 + 8, width: 48, height: 48))
        path.lineWidth = 5
        path.stroke()
    } }
}

let plain = V(repeating: 1)
mesh("Wall", try sheet(9, 9), finish("Patterned wall", plain, roughness: 0.8, picture: wall), place(V(0, 2.6, -1.6)))
mesh("Counter", .cube(size: V(9, 0.3, 5)), finish("Counter", V(0.42, 0.22, 0.11), roughness: 0.35), place(V(0, -0.15, 0.6)))

let board = finish("Sign board", V(0.03, 0.05, 0.09), roughness: 0.45)
let brass = finish("Brass letters", V(0.88, 0.60, 0.24), roughness: 0.25, metallic: 1)
let cream = finish("Cream letters", V(0.93, 0.86, 0.70), roughness: 0.5)
mesh("Sign", .cube(size: V(4.6, 1.15, 0.12)), board, place(V(0, 2.75, -1.2), V(0, 0, 0)), edge: 0.03)
func letters(_ text: String, _ height: Double, _ depth: Double, _ material: MaterialID, _ p: V, _ font: String) throws {
    let source = TextSource(text: text, fontName: font, heightMeters: height, depth: depth, bevelSize: depth * 0.1)
    mesh(text, try source.generateMesh(id: MeshID()), material, place(p))
}
try letters("Letterpress", 0.62, 0.10, brass, V(0, 2.72, -1.08), "Georgia-Bold")
try letters("CARDS  POSTERS  LABELS  OPEN DAILY 9 TO 5", 0.13, 0.03, cream, V(0, 2.32, -1.12), "HelveticaNeue-Bold")

let frame = finish("Screen frame", V(0.05, 0.05, 0.06), roughness: 0.3)
let paper = finish("Label print", plain, roughness: 0.6, picture: label)
let glow = finish("Screen picture", V(0.01, 0.01, 0.01), roughness: 0.2, picture: screen, glow: true)
func standing(_ name: String, _ w: Double, _ h: Double, _ material: MaterialID, _ p: V, _ angles: V) throws {
    let base = place(p, angles)
    mesh(name + " back", .cube(size: V(w + 0.12, h + 0.12, 0.08)), frame, base, edge: 0.02)
    let front = base.matrix * SIMD4(0, 0, 0.042, 1)
    mesh(name, try sheet(w, h), material, place(V(front.x, front.y, front.z), angles))
}
try standing("Label", 1.75, 1.75, paper, V(-1.15, 1.0, 0.35), V(-8, 14, 0))
try standing("Screen", 2.1, 1.3125, glow, V(1.15, 0.82, 0.35), V(-10, -18, 0))

let camera = add("Camera", .camera(.init(projection: .perspective(focalLengthMM: 50))),
                 CameraMath.cameraWorldTransform(eye: V(0, 1.9, 9.3), target: V(0, 1.68, 0)))
add("Lamp", .light(.init(kind: .directional, color: V(1, 0.92, 0.82), intensity: 3.2)),
    CameraMath.cameraWorldTransform(eye: V(-3, 5, 6), target: .zero))
scene.environment = .init(backgroundColor: V(0.55, 0.62, 0.72), exposureStops: 0, ambientIntensity: 0.4)
scene.renderSettings = .init(width: 1920, height: 1080, activeCameraID: camera)

_ = try PackageWriter().write(snapshot: scene, to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("Saved \(scene.objectOrder.count) objects and \(scene.images.count) pictures")
